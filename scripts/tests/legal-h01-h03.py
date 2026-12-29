#!/usr/bin/env python3
"""Deterministic regression gate for DuDuClaw OS v1.0.0 legal compliance (H-01, H-02, H-03).

Uses AST inspection and live subprocess execution to verify all repository-level
and behavioral invariants for:
  - H-01 Option A: duduclaw-shell / duduclaw-native-gui GPL-3.0-or-later declaration,
    verified OE-core checksums, Cargo.toml sync, complete GPL corresponding source
    archiving (sibling crates + git deps + crates.io vendor), release-os.sh manifest-
    driven fail-closed enforcement, and NOTICE / WRITTEN-OFFER.txt sync.
  - H-02 Option A: removal of four proprietary AI CLIs (claude, copilot, grok, cursor),
    retention of five open-source AI CLIs, strict literal single-line .sha256 sidecar
    verification before unpack, LGPL-3.0-or-later (@img/sharp-libvips-linux-x64) +
    MPL-2.0 (certifi) + recursive vendor/ripgrep/COPYING licence collection, companion
    -copyleft-sources.tar.zst archival (never substituting binary tarballs as source),
    safe Node argv invocation, executable non-empty entry checks, and runtime dispatcher
    rejection behavior.
  - H-03 Option A: removal of the 3.5 GB offline Flatpak repository, online Flathub
    setup with Flatpak 1.17.6 partial-ref + --all sub-ref origin migration before
    non-forced remote deletion, unified fail-closed remote query error handling,
    removal of flathub-offline preference from apps.rs, CI wiring, and website/docs-site
    alignment.
"""

from __future__ import annotations

import ast
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import textwrap
import unittest

REPO_ROOT = Path(__file__).resolve().parents[2]
LAYER = REPO_ROOT / "meta-duduclaw"
RECIPES = LAYER / "recipes-duduclaw"
IMAGES = LAYER / "recipes-core/images"
DISTRO = LAYER / "conf/distro"
COPYLEFT_CAPTURE = LAYER / "libexec/duduclaw-copyleft-snapshot.py"

# Verified OpenEmbedded-Core (wrynose commit 5d1aa5c806c061a2994f4decb59016610f093213)
# common-licenses MD5 digests.
OE_COMMON_LICENSE_MD5 = {
    "Apache-2.0": "89aea4e17d99a7cacdbeed46a0096b10",
    "GPL-3.0-or-later": "1c76c4cc354acaac30ed4d5eefea7245",
    "LGPL-2.1-only": "1a6d268fd218675ffea8be556788b780",
    "LGPL-2.1-or-later": "2a4f4fd2128ea2f65047ee63fbca9f68",
    "LGPL-3.0-or-later": "c51d3eef3be114124d11349ca0d7e117",
    "MIT": "0835ade698e0bcf8506ecda2f7b4f302",
    "MPL-1.1": "1d38e87ed8d522c49f04e1efe0fab3ab",
    "MPL-2.0": "815ca599c9df247a0c7f619bab123dad",
    "OFL-1.1": "fac3a519e5e9eb96316656e0ca4f2b90",
}

EXPECTED_OPEN_SOURCE_CLIS = ("codex", "qwen", "kimi", "opencode", "vibe")
FORBIDDEN_PROPRIETARY_CLIS = ("claude", "copilot", "grok", "agent", "cursor-agent")
MIN_OPEN_SOURCE_BUNDLE_DATE = "20261225"


def md5_file(path: Path) -> str:
    return hashlib.md5(path.read_bytes()).hexdigest()


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def parse_bb_var(text: str, name: str) -> str:
    """Extract a single-line or backslash-continued BitBake variable value."""
    pattern = re.compile(
        rf'^{re.escape(name)}\s*(?:\?\??=|=)\s*"((?:[^"\\]|\\.)*)"',
        re.MULTILINE | re.DOTALL,
    )
    match = pattern.search(text)
    if match is None:
        raise AssertionError(f"BitBake variable {name!r} not found")
    return re.sub(r"\\\n\s*", " ", match.group(1)).strip()


def parse_lic_chksums(text: str) -> dict[str, str]:
    raw = parse_bb_var(text, "LIC_FILES_CHKSUM")
    entries: dict[str, str] = {}
    for token in raw.split():
        match = re.fullmatch(r"file://([^;]+);md5=([0-9a-f]{32})", token)
        if not match:
            raise AssertionError(f"Unexpected LIC_FILES_CHKSUM token: {token!r}")
        entries[match.group(1)] = match.group(2)
    return entries


def strip_comments(text: str) -> str:
    return "\n".join(
        line for line in text.splitlines() if not line.lstrip().startswith("#")
    )


def extract_bb_python_func(text: str, header: str) -> str:
    """Extract the body of a BitBake `python <header>() { ... }` task block."""
    pattern = re.compile(
        rf"^python\s+{re.escape(header)}\(\)\s*\{{\n(.*?)\n\}}",
        re.MULTILINE | re.DOTALL,
    )
    match = pattern.search(text)
    if match is None:
        raise AssertionError(f"BitBake python task {header!r} not found")
    return textwrap.dedent(match.group(1))


def extract_bb_shell_func(text: str, name: str) -> str:
    """Extract the body of a BitBake `<name>() { ... }` shell task block."""
    pattern = re.compile(
        rf"^{re.escape(name)}\(\)\s*\{{\n(.*?)\n\}}",
        re.MULTILINE | re.DOTALL,
    )
    match = pattern.search(text)
    if match is None:
        raise AssertionError(f"BitBake shell task {name!r} not found")
    return match.group(1)


def extract_heredoc_in_shell_func(script_text: str, func_name: str) -> str:
    """Extract the python3 <<'PYEOF' ... PYEOF block inside a shell function."""
    start_pat = re.compile(rf"^{re.escape(func_name)}\(\)\s*\{{", re.MULTILINE)
    m_start = start_pat.search(script_text)
    if m_start is None:
        raise AssertionError(f"Shell function {func_name!r} not found")
    rest = script_text[m_start.end() :]
    m_py = re.search(r"<<'PYEOF'\n(.*?)\nPYEOF", rest, re.DOTALL)
    if m_py is None:
        raise AssertionError(f"Embedded PYEOF block not found in {func_name!r}")
    return m_py.group(1)


def extract_pyeof_blocks(path: Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    blocks = re.findall(r"<<'PYEOF'[^\n]*\n(.*?)\nPYEOF", text, re.DOTALL)
    if not blocks:
        raise AssertionError(f"No PYEOF blocks found in {path}")
    return blocks


def run_bb_python_func(src: str, filename: str, env: dict[str, object]) -> None:
    """Compile and execute a BitBake python task body inside a real function frame, matching BitBake."""
    wrapped = "def _bb_task(d):\n" + textwrap.indent(src, "    ") + "\n"
    ast.parse(wrapped, filename=filename)
    ns = dict(env)
    exec(compile(wrapped, filename, "exec"), ns)
    ns["_bb_task"](env["d"])


class MockData:
    def __init__(
        self,
        values: dict[str, str],
        flags: dict[tuple[str, str], str] | None = None,
    ) -> None:
        self.values = dict(values)
        self.flags = dict(flags or {})

    def getVar(self, key: str) -> str | None:
        return self.values.get(key)

    def setVar(self, key: str, value: str) -> None:
        self.values[key] = value

    def getVarFlag(self, key: str, flag: str) -> str | None:
        return self.flags.get((key, flag))

    def appendVarFlag(self, key: str, flag: str, value: str) -> None:
        self.flags[(key, flag)] = self.flags.get((key, flag), "") + value


class _MockBBUtils:
    @staticmethod
    def mkdirhier(path: str) -> None:
        os.makedirs(path, exist_ok=True)


class MockBB:
    utils = _MockBBUtils()

    def note(self, msg: str) -> None:
        pass

    def fatal(self, msg: str) -> None:
        raise RuntimeError(msg)


class WicSnapshotTests(unittest.TestCase):
    def test_image_complete_captures_live_dependency_rebuild(self) -> None:
        hook_path = LAYER / "classes/duduclaw-copyleft-snapshot.bbclass"
        hook_text = hook_path.read_text(encoding="utf-8")
        hook = extract_bb_python_func(hook_text, "duduclaw_capture_wic_snapshot")
        self.assertIn('IMAGE_POSTPROCESS_COMMAND:append = " duduclaw_capture_wic_snapshot"', hook_text)
        self.assertIn('do_image_complete[file-checksums]', hook_text)
        self.assertIn("inherit duduclaw-copyleft-snapshot", (IMAGES / "duduclaw-image-minimal.bb").read_text())
        release_sh = (REPO_ROOT / "scripts/release-os.sh").read_text(encoding="utf-8")
        verify_script = extract_heredoc_in_shell_func(release_sh, "verify_existing_copyleft_source_snapshot")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            stage = root / "stage"
            deploy = root / "deploy/images/qemux86-64"
            sources = root / "deploy/sources"
            pkgdata = root / "pkgdata"
            licenses = root / "deploy/licenses"
            arch = "x86_64-duduclaw-linux"
            pkgarch = "qemux86-64"
            link_name = "duduclaw-image-appliance-qemux86-64.rootfs"
            stage.mkdir()
            deploy.mkdir(parents=True)
            (pkgdata / "runtime").mkdir(parents=True)
            (pkgdata / "runtime/busybox").write_text("PN: busybox\nPV: 1.37.0\nPR: r0\n")
            archive = sources / arch / "busybox-1.37.0-r0/busybox-1.37.0-r0-patched.tar.xz"
            archive.parent.mkdir(parents=True)
            archive.write_bytes(b"patched sources")

            def batch(timestamp: str, contents: bytes) -> tuple[str, Path, Path, Path]:
                stem = f"{link_name}-{timestamp}"
                wic = stage / f"{stem}.wic"
                wic.write_bytes(contents)
                manifest = licenses / pkgarch / stem / "license.manifest"
                manifest.parent.mkdir(parents=True)
                snapshot = deploy / f"{stem}.copyleft-snapshot.json"
                return stem, wic, manifest, snapshot

            def write_manifest(path: Path) -> None:
                path.write_text(
                    "PACKAGE NAME: busybox\nRECIPE NAME: busybox\n"
                    "PACKAGE VERSION: 1.37.0\nLICENSE: GPL-2.0-only\n"
                )

            def complete(stem: str) -> None:
                data = MockData({
                    "IMAGE_FSTYPES": "ext4 wic",
                    "IMAGE_NAME": stem,
                    "IMGDEPLOYDIR": str(stage),
                    "DEPLOY_DIR_IMAGE": str(deploy),
                    "LICENSE_DIRECTORY": str(licenses),
                    "SSTATE_PKGARCH": pkgarch,
                    "PKGDATA_DIR": str(pkgdata),
                    "DEPLOY_DIR_SRC": str(sources),
                    "TARGET_SYS": arch,
                    "TARGET_VENDOR": "-duduclaw",
                    "TARGET_OS": "linux",
                    "TUNE_PKGARCH": "x86_64",
                    "MACHINE_ARCH": pkgarch,
                    "DUDUCLAW_COPYLEFT_SNAPSHOT_SCRIPT": str(COPYLEFT_CAPTURE),
                })
                run_bb_python_func(hook, str(hook_path), {"d": data, "bb": MockBB()})

            old_stem, old_wic, old_manifest, old_snapshot = batch("20261225174211", b"first WIC")
            write_manifest(old_manifest)
            complete(old_stem)
            old_snapshot_bytes = old_snapshot.read_bytes()
            old_deployed_wic = deploy / old_wic.name
            shutil.copyfile(old_wic, old_deployed_wic)
            image_link = deploy / f"{link_name}.wic"
            image_link.symlink_to(old_deployed_wic.name)

            stem, wic, manifest, snapshot = batch("20261225175528", b"rebuilt by the Live ISO dependency")
            with self.assertRaisesRegex(RuntimeError, "same-batch license.manifest"):
                complete(stem)
            manifest.symlink_to(old_manifest)
            with self.assertRaisesRegex(RuntimeError, "same-batch license.manifest"):
                complete(stem)
            manifest.unlink()
            write_manifest(manifest)

            # The release verifier must fail when only the older snapshot exists.
            def verify(wic_path: Path, snapshot_path: Path) -> subprocess.CompletedProcess[str]:
                return subprocess.run(
                    ["python3", "-", str(wic_path), stem, str(manifest), str(sources), str(snapshot_path), arch],
                    input=verify_script, capture_output=True, text=True,
                )

            self.assertIn("snapshot missing or invalid", verify(wic, snapshot).stderr)
            self.assertIn("does not match", verify(wic, old_snapshot).stderr)
            self.assertFalse(snapshot.exists())
            archive.unlink()
            with self.assertRaisesRegex(RuntimeError, "copyleft snapshot failed"):
                complete(stem)
            self.assertFalse(snapshot.exists())
            self.assertEqual(list(deploy.glob(".*.tmp.*")), [])
            archive.write_bytes(b"patched sources")

            # do_image_complete sees the staged WIC even while the deploy link is stale.
            complete(stem)
            self.assertEqual(image_link.resolve(), old_deployed_wic)
            self.assertEqual(json.loads(snapshot.read_bytes())["image_sha256"], sha256_file(wic))
            self.assertEqual(snapshot.stat().st_mode & 0o777, 0o444)
            deployed_wic = deploy / wic.name
            shutil.copyfile(wic, deployed_wic)
            image_link.unlink()
            image_link.symlink_to(deployed_wic.name)
            verified = verify(image_link.resolve(), snapshot)
            self.assertEqual(verified.returncode, 0, verified.stderr)

            before = snapshot.read_bytes()
            inode = snapshot.stat().st_ino
            complete(stem)
            self.assertEqual(snapshot.stat().st_ino, inode)
            wic.write_bytes(b"conflicting same-stem rebuild")
            with self.assertRaisesRegex(RuntimeError, "immutable snapshot conflict"):
                complete(stem)
            self.assertEqual(snapshot.read_bytes(), before)
            self.assertEqual(old_snapshot.read_bytes(), old_snapshot_bytes)
            self.assertEqual(list(deploy.glob(".*.tmp.*")), [])


class H01ShellLicenseTests(unittest.TestCase):
    """H-01 Option A: duduclaw-shell / duduclaw-native-gui GPL-3.0-or-later compliance."""

    def test_shell_recipe_license_checksums_and_archiver_ast(self) -> None:
        recipe = RECIPES / "duduclaw-shell/duduclaw-shell_1.65.3.bb"
        text = recipe.read_text(encoding="utf-8")

        self.assertEqual(
            parse_bb_var(text, "HOMEPAGE"),
            "https://github.com/zhixuli0406/DuDuClaw-OS",
        )

        license_tokens = {
            tok.strip() for tok in parse_bb_var(text, "LICENSE").split("&")
        }
        self.assertEqual(
            license_tokens,
            {"GPL-3.0-or-later", "Apache-2.0", "MIT", "OFL-1.1"},
        )

        chksums = parse_lic_chksums(text)
        for lic_name in ("GPL-3.0-or-later", "MIT", "OFL-1.1"):
            key = f"${{COMMON_LICENSE_DIR}}/{lic_name}"
            self.assertIn(key, chksums, f"missing {key} in LIC_FILES_CHKSUM")
            self.assertEqual(chksums[key], OE_COMMON_LICENSE_MD5[lic_name])

        shell_files = RECIPES / "duduclaw-shell/files"
        local_checks = {
            "LICENSE": shell_files / "duduclaw-shell-src/LICENSE",
            "${UNPACKDIR}/duduclaw-native-gui/assets/fonts/OFL-Inter.txt": (
                shell_files / "duduclaw-native-gui/assets/fonts/OFL-Inter.txt"
            ),
            "${UNPACKDIR}/duduclaw-native-gui/assets/fonts/OFL-NotoSansTC.txt": (
                shell_files / "duduclaw-native-gui/assets/fonts/OFL-NotoSansTC.txt"
            ),
        }
        for key, path in local_checks.items():
            self.assertTrue(path.is_file(), f"missing license file: {path}")
            self.assertIn(key, chksums, f"missing {key} in LIC_FILES_CHKSUM")
            self.assertEqual(chksums[key], md5_file(path), f"MD5 mismatch for {path}")

        prepend_src = extract_bb_python_func(text, "do_ar_patched:prepend")
        append_src = extract_bb_python_func(text, "do_ar_patched:append")
        ast.parse(prepend_src)
        ast.parse(append_src)

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            unpackdir = tmp_path / "archiver-work/sources"
            orig_outdir = tmp_path / "archiver-sources/x86_64/duduclaw-shell-1.65.3-r0"
            for rel in (
                "duduclaw-shell-src",
                "duduclaw-native-gui",
                "gpui",
                "ztracing",
                "zlog",
                "ztracing_macro",
                "cargo_home/bitbake",
            ):
                (unpackdir / rel).mkdir(parents=True)

            recorded_calls: list[tuple[str, str, str]] = []

            def mock_create_tarball(_d, srcdir: str, suffix: str, outdir: str) -> None:
                recorded_calls.append((srcdir, suffix, outdir))

            d = MockData(
                {
                    "ARCHIVER_OUTDIR": str(orig_outdir),
                    "UNPACKDIR": str(unpackdir),
                }
            )
            env = {"d": d, "bb": MockBB(), "os": os, "create_tarball": mock_create_tarball}
            exec(compile(prepend_src, "do_ar_patched:prepend", "exec"), env)
            d.setVar("ARCHIVER_OUTDIR", str(tmp_path / "wrong-mutated-outdir"))
            exec(compile(append_src, "do_ar_patched:append", "exec"), env)

            self.assertEqual(
                recorded_calls,
                [(str(unpackdir), "corresponding-source", str(orig_outdir))],
            )

            (unpackdir / "ztracing").rmdir()
            with self.assertRaisesRegex(RuntimeError, "incomplete GPL corresponding source.*ztracing"):
                exec(compile(append_src, "do_ar_patched:append", "exec"), env)

    def test_release_script_manifest_driven_complete_source_enforcement(self) -> None:
        release_sh = (REPO_ROOT / "scripts/release-os.sh").read_text(encoding="utf-8")
        capture_py = COPYLEFT_CAPTURE.read_text(encoding="utf-8")
        verify_py = extract_heredoc_in_shell_func(release_sh, "verify_existing_copyleft_source_snapshot")
        package_py = extract_heredoc_in_shell_func(release_sh, "package_same_batch_copyleft_sources")
        ast.parse(capture_py)
        ast.parse(verify_py)
        ast.parse(package_py)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            image_path = root / "duduclaw-image-appliance-20261225.wic"
            image_path.write_bytes(b"synthetic-wic-image")
            lic_path = root / "license.manifest"
            lic_path.write_text(
                "PACKAGE NAME: duduclaw-shell\n"
                "PACKAGE VERSION: 1.65.3\n"
                "RECIPE NAME: duduclaw-shell\n"
                "LICENSE: GPL-3.0-or-later & Apache-2.0 & MIT & OFL-1.1\n\n"
                "PACKAGE NAME: duduclaw-ai-runtimes\n"
                "PACKAGE VERSION: 1.0\n"
                "RECIPE NAME: duduclaw-ai-runtimes\n"
                "LICENSE: Apache-2.0 & MIT & MPL-2.0 & LGPL-3.0-or-later\n\n"
                "PACKAGE NAME: busybox\n"
                "PACKAGE VERSION: 1.37.0\n"
                "RECIPE NAME: busybox\n"
                "LICENSE: GPL-2.0-only\n\n"
                "PACKAGE NAME: nss\n"
                "PACKAGE VERSION: 3.110\n"
                "RECIPE NAME: nss\n"
                "LICENSE: MPL-2.0\n\n"
                "PACKAGE NAME: example-mit\n"
                "PACKAGE VERSION: 1.0\n"
                "RECIPE NAME: example-mit\n"
                "LICENSE: EXAMPLE & MIT\n\n"
                "PACKAGE NAME: licenseref-mpl\n"
                "PACKAGE VERSION: 1.0\n"
                "RECIPE NAME: licenseref-mpl\n"
                "LICENSE: LicenseRef-vendor-MPL-2.0\n\n"
                "PACKAGE NAME: licenseref-gpl\n"
                "PACKAGE VERSION: 1.0\n"
                "RECIPE NAME: licenseref-gpl\n"
                "LICENSE: LicenseRef-custom-GPL-3.0\n\n"
                "PACKAGE NAME: mpl-custom\n"
                "PACKAGE VERSION: 1.0\n"
                "RECIPE NAME: mpl-custom\n"
                "LICENSE: MPL-custom\n",
                encoding="utf-8",
            )
            pkgdata = root / "pkgdata"
            (pkgdata / "runtime").mkdir(parents=True)
            (pkgdata / "runtime/duduclaw-shell").write_text(
                "PN: duduclaw-shell\nPV: 1.65.3\nPR: r0\n",
                encoding="utf-8",
            )
            (pkgdata / "runtime/duduclaw-ai-runtimes").write_text(
                "PN: duduclaw-ai-runtimes\nPV: 1.0\nPR: r0\n",
                encoding="utf-8",
            )
            (pkgdata / "runtime/busybox").write_text(
                "PN: busybox\nPV: 1.37.0\nPR: r0\n",
                encoding="utf-8",
            )
            (pkgdata / "runtime/nss").write_text(
                "PN: nss\nPV: 3.110\nPR: r0\n",
                encoding="utf-8",
            )
            src_dir = root / "sources"
            arch_dir = src_dir / "x86_64-duduclaw-linux"
            shell_pf = arch_dir / "duduclaw-shell-1.65.3-r0"
            rt_pf = arch_dir / "duduclaw-ai-runtimes-1.0-r0"
            busybox_pf = arch_dir / "busybox-1.37.0-r0"
            nss_pf = arch_dir / "nss-3.110-r0"
            shell_pf.mkdir(parents=True)
            rt_pf.mkdir(parents=True)
            busybox_pf.mkdir(parents=True)
            nss_pf.mkdir(parents=True)
            (shell_pf / "duduclaw-shell-1.65.3-r0-patched.tar.xz").write_bytes(b"shell-S-only")
            (rt_pf / "duduclaw-ai-runtimes-1.0-r0-patched.tar.xz").write_bytes(b"binary-tarball-do-not-ship")
            (busybox_pf / "busybox-1.37.0-r0-patched.tar.xz").write_bytes(b"busybox-patched")
            (nss_pf / "nss-3.110-r0-patched.tar.xz").write_bytes(b"nss-mpl2-patched")

            snapshot_path = root / "duduclaw-image-appliance-20261225.copyleft-snapshot.json"

            # 1) Missing -corresponding-source.tar.xz for shell and ai-runtimes must fail capture.
            res_missing = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(pkgdata),
                    "x86_64-duduclaw-linux", str(snapshot_path),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_missing.returncode, 0)
            self.assertIn("missing required -corresponding-source.tar.*", res_missing.stderr)

            # 2) Adding -corresponding-source.tar.xz for both shell and ai-runtimes succeeds;
            #    ai-runtimes must include ONLY -corresponding-source.tar.xz (never binary -patched.tar.xz).
            (shell_pf / "duduclaw-shell-1.65.3-r0-corresponding-source.tar.xz").write_bytes(
                b"shell-complete-corresponding-source"
            )
            (rt_pf / "duduclaw-ai-runtimes-1.0-r0-corresponding-source.tar.xz").write_bytes(
                b"runtimes-lgpl-mpl-corresponding-source"
            )
            res_ok = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(pkgdata),
                    "x86_64-duduclaw-linux", str(snapshot_path),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("RECIPE_COUNT=4", res_ok.stdout)
            self.assertIn("FILE_COUNT=5", res_ok.stdout)

            orig_snap = json.loads(snapshot_path.read_text(encoding="utf-8"))
            snap_recipe_names = {e["recipe_name"] for e in orig_snap["recipes"]}
            self.assertIn("nss", snap_recipe_names)
            for non_copyleft in ("example-mit", "licenseref-mpl", "licenseref-gpl", "mpl-custom"):
                self.assertNotIn(non_copyleft, snap_recipe_names)
            rt_entries = [e for e in orig_snap["recipes"] if e["recipe_name"] == "duduclaw-ai-runtimes"]
            self.assertEqual(len(rt_entries), 1)
            self.assertEqual(rt_entries[0]["mode"], "corresponding-source")
            self.assertTrue(rt_entries[0]["rel_path"].endswith("-corresponding-source.tar.xz"))

            res_verify = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(snapshot_path),
                    "x86_64-duduclaw-linux",
                ],
                input=verify_py,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("VERIFIED_SNAPSHOT=", res_verify.stdout)

            # 3) Tampering snapshot to substitute ai-runtimes binary -patched.tar.xz must fail.
            rt_bin_path = rt_pf / "duduclaw-ai-runtimes-1.0-r0-patched.tar.xz"
            snap_bad_rt = json.loads(json.dumps(orig_snap))
            for e in snap_bad_rt["recipes"]:
                if e["recipe_name"] == "duduclaw-ai-runtimes":
                    e["mode"] = "patched"
                    e["rel_path"] = "x86_64-duduclaw-linux/duduclaw-ai-runtimes-1.0-r0/duduclaw-ai-runtimes-1.0-r0-patched.tar.xz"
                    e["size"] = rt_bin_path.stat().st_size
                    e["sha256"] = sha256_file(rt_bin_path)
            snapshot_path.chmod(0o644)
            snapshot_path.write_text(json.dumps(snap_bad_rt), encoding="utf-8")
            res_bad_rt = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(snapshot_path),
                    "x86_64-duduclaw-linux",
                ],
                input=verify_py,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_bad_rt.returncode, 0)
            self.assertIn("never prebuilt binary *-patched.tar.*", res_bad_rt.stderr)

            # 4) Tampering snapshot to drop shell -corresponding-source.tar.xz must fail
            #    both verify_existing and capture's existing-snapshot reuse path.
            snap_no_corr = dict(orig_snap)
            snap_no_corr["recipes"] = [
                e for e in orig_snap["recipes"]
                if not (e["recipe_name"] == "duduclaw-shell" and "-corresponding-source.tar." in e["rel_path"])
            ]
            snap_no_corr["file_count"] = 3
            snapshot_path.write_text(json.dumps(snap_no_corr), encoding="utf-8")

            for script_src, argv in (
                (
                    verify_py,
                    [str(image_path), "duduclaw-image-appliance-20261225", str(lic_path), str(src_dir), str(snapshot_path), "x86_64-duduclaw-linux"],
                ),
                (
                    capture_py,
                    [str(image_path), "duduclaw-image-appliance-20261225", str(lic_path), str(src_dir), str(pkgdata), "x86_64-duduclaw-linux", str(snapshot_path)],
                ),
            ):
                res = subprocess.run(
                    ["python3", "-"] + argv,
                    input=script_src,
                    capture_output=True,
                    text=True,
                )
                self.assertNotEqual(res.returncode, 0)
                self.assertIn("must include both *-patched.tar.* and *-corresponding-source.tar.*", res.stderr)

            # 5) Tampering snapshot to drop duduclaw-shell or pure MPL-2.0 nss must fail verify (manifest-driven).
            for drop_target in ("duduclaw-shell", "nss"):
                snap_dropped = dict(orig_snap)
                snap_dropped["recipes"] = [
                    e for e in orig_snap["recipes"] if e["recipe_name"] != drop_target
                ]
                snap_dropped["recipe_count"] = 3
                snap_dropped["file_count"] = len(snap_dropped["recipes"])
                snapshot_path.write_text(json.dumps(snap_dropped), encoding="utf-8")

                res_dropped = subprocess.run(
                    [
                        "python3", "-",
                        str(image_path), "duduclaw-image-appliance-20261225",
                        str(lic_path), str(src_dir), str(snapshot_path),
                        "x86_64-duduclaw-linux",
                    ],
                    input=verify_py,
                    capture_output=True,
                    text=True,
                )
                self.assertNotEqual(res_dropped.returncode, 0)
                self.assertIn("missing 1 GPL/LGPL/MPL recipe(s) required by license.manifest", res_dropped.stderr)

    def test_cargo_manifests_declare_gpl3_and_stay_synced(self) -> None:
        pairs = [
            (
                REPO_ROOT / "crates/duduclaw-shell/Cargo.toml",
                RECIPES / "duduclaw-shell/files/duduclaw-shell-src/Cargo.toml",
            ),
            (
                REPO_ROOT / "crates/duduclaw-native-gui/Cargo.toml",
                RECIPES / "duduclaw-shell/files/duduclaw-native-gui/Cargo.toml",
            ),
        ]
        for upstream, vendored in pairs:
            upstream_text = upstream.read_text(encoding="utf-8")
            vendored_text = vendored.read_text(encoding="utf-8")
            self.assertEqual(
                upstream_text,
                vendored_text,
                f"vendored manifest drifted from source: {vendored}",
            )
            self.assertRegex(
                upstream_text,
                r'(?m)^license\s*=\s*"GPL-3\.0-or-later"\s*$',
                f'{upstream} must declare license = "GPL-3.0-or-later"',
            )

    def test_notice_and_written_offer_sync_and_contents(self) -> None:
        legal_files = RECIPES / "duduclaw-legal-notices/files"

        root_notice = (REPO_ROOT / "NOTICE").read_text(encoding="utf-8")
        recipe_notice = (legal_files / "NOTICE").read_text(encoding="utf-8")
        self.assertEqual(
            root_notice,
            recipe_notice,
            "NOTICE and duduclaw-legal-notices/files/NOTICE must be byte-identical",
        )
        self.assertNotIn("/usr/share/common-licenses/GPL-3.0-or-later", root_notice)
        self.assertNotIn("/usr/share/common-licenses/LGPL-2.1-or-later", root_notice)
        self.assertNotIn("/usr/share/common-licenses/LGPL-3.0-or-later", root_notice)
        for required in (
            "duduclaw-shell",
            "duduclaw-native-gui",
            "GPL-3.0-or-later",
            "/usr/share/common-licenses/generic_GPL-3.0-or-later",
            "/usr/share/common-licenses/generic_LGPL-2.1-or-later",
            "/usr/share/common-licenses/generic_LGPL-3.0-or-later",
            "ztracing",
            "zlog",
            "ztracing_macro",
            "@img/sharp-libvips-linux-x64",
            "MPL-1.1 OR LGPL-2.1-only",
            "generic_MPL-1.1",
            "generic_LGPL-2.1-only",
            "generic_LGPL-2.1-or-later",
            "generic_LGPL-3.0-or-later",
            "LGPL-2.1-or-later",
            "LGPL-3.0-or-later",
            "glib-without-gregex.patch",
            "libvips-cpp-soversion.patch",
            "libexif",
            "libheif",
            "cairo",
            "fribidi",
            "pango",
            "librsvg",
            "https://github.com/lovell/sharp-libvips",
            "https://github.com/libvips/libvips",
            "/opt/duduclaw/runtimes/LICENSES/THIRD-PARTY-INDEX.txt",
            "/opt/duduclaw/runtimes/LICENSES/COPYLEFT-NOTICE.txt",
            "vendor/ripgrep/COPYING",
            "MPL-2.0",
            "Flathub",
            "linux-firmware",
            "/lib/firmware/WHENCE",
            "LICENSE.*",
            "LICENSE.i915",
            "LICENSE.amdgpu",
            "LICENCE.*",
        ):
            self.assertIn(required, root_notice)

        root_offer = (REPO_ROOT / "WRITTEN-OFFER.txt").read_text(encoding="utf-8")
        recipe_offer = (legal_files / "WRITTEN-OFFER.txt").read_text(encoding="utf-8")
        self.assertEqual(
            root_offer,
            recipe_offer,
            "WRITTEN-OFFER.txt and duduclaw-legal-notices/files/WRITTEN-OFFER.txt must be byte-identical",
        )
        for required in (
            "duduclaw-shell",
            "GPL-3.0-or-later",
            "MPL-1.1 OR LGPL-2.1-only",
            "LGPL-2.1-or-later",
            "LGPL-3.0-or-later",
            "@img/sharp-libvips-linux-x64",
            "glib-without-gregex.patch",
            "libvips-cpp-soversion.patch",
            "https://github.com/lovell/sharp-libvips",
            "https://github.com/libvips/libvips",
            "/usr/share/licenses/duduclaw-os/secure-boot-installation-info.md",
        ):
            self.assertIn(required, root_offer)

        root_sb_info = (REPO_ROOT / "docs/compliance/secure-boot-installation-info.md").read_text(
            encoding="utf-8"
        )
        recipe_sb_info = (legal_files / "secure-boot-installation-info.md").read_text(
            encoding="utf-8"
        )
        self.assertEqual(
            root_sb_info,
            recipe_sb_info,
            "docs/compliance/secure-boot-installation-info.md and recipe copy must be byte-identical",
        )

        legal_bb = (RECIPES / "duduclaw-legal-notices/duduclaw-legal-notices.bb").read_text(
            encoding="utf-8"
        )
        self.assertIn("file://secure-boot-installation-info.md", parse_bb_var(legal_bb, "SRC_URI").split())
        self.assertIn(
            "${D}${datadir}/licenses/duduclaw-os/secure-boot-installation-info.md",
            legal_bb,
        )
        chksums = parse_lic_chksums(legal_bb)
        self.assertEqual(
            chksums["${COMMON_LICENSE_DIR}/Apache-2.0"],
            OE_COMMON_LICENSE_MD5["Apache-2.0"],
        )
        for fname in (
            "NOTICE",
            "secure-boot-installation-info.md",
            "LICENSE-Smithay-MIT.txt",
            "OFL-Inter.txt",
            "OFL-NotoSansTC.txt",
            "OFL-GeistMono.txt",
        ):
            self.assertEqual(chksums[fname], md5_file(legal_files / fname))

    def test_readme_license_discloses_gpl3_shell(self) -> None:
        for readme_name in ("README.md", "README.zh-TW.md"):
            text = (REPO_ROOT / readme_name).read_text(encoding="utf-8")
            self.assertIn("GPL-3.0-or-later", text, f"{readme_name} missing GPL-3.0-or-later")
            self.assertIn("duduclaw-shell", text, f"{readme_name} missing duduclaw-shell")
            self.assertIn("WRITTEN-OFFER.txt", text, f"{readme_name} missing WRITTEN-OFFER.txt")


class H02OpenSourceRuntimesTests(unittest.TestCase):
    """H-02 Option A: open-source-only AI CLI bundle, .sha256 checks, and LGPL/MPL corresponding source closure."""

    def test_ai_runtimes_recipe_sha256_literal_lgpl_and_archiver_exec(self) -> None:
        recipe_dir = RECIPES / "duduclaw-ai-runtimes"
        recipe = recipe_dir / "duduclaw-ai-runtimes.bb"
        text = recipe.read_text(encoding="utf-8")
        code_only = strip_comments(text)

        self.assertEqual(
            parse_bb_var(text, "HOMEPAGE"),
            "https://github.com/zhixuli0406/DuDuClaw-OS",
        )
        license_tokens = {
            tok.strip() for tok in parse_bb_var(text, "LICENSE").split("&")
        }
        self.assertEqual(
            license_tokens,
            {
                "Apache-2.0",
                "MIT",
                "MPL-2.0",
                "(MPL-1.1 | LGPL-2.1-only)",
                "LGPL-2.1-or-later",
                "LGPL-3.0-or-later",
            },
        )
        self.assertNotIn("LICENSE_FLAGS", code_only)

        bundle_date = parse_bb_var(text, "DUDUCLAW_AI_RUNTIMES_DATE")
        self.assertRegex(bundle_date, r"^[0-9]{8}$")
        self.assertGreaterEqual(bundle_date, MIN_OPEN_SOURCE_BUNDLE_DATE)

        src_uri = parse_bb_var(text, "SRC_URI").split()
        for expected_uri in (
            "file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}.tar.zst;unpack=0",
            "file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}.tar.zst.sha256",
            "file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}-copyleft-sources.tar.zst;unpack=0",
            "file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}-copyleft-sources.tar.zst.sha256",
        ):
            self.assertIn(expected_uri, src_uri)

        clis = tuple(parse_bb_var(text, "AI_RUNTIME_CLIS").split())
        self.assertEqual(clis, EXPECTED_OPEN_SOURCE_CLIS)
        for forbidden in FORBIDDEN_PROPRIETARY_CLIS:
            self.assertNotIn(forbidden, clis)

        chksums = parse_lic_chksums(text)
        manifest_path = recipe_dir / "files/LICENSE-MANIFEST"
        self.assertEqual(chksums["LICENSE-MANIFEST"], md5_file(manifest_path))
        for lic_name in (
            "Apache-2.0",
            "MIT",
            "MPL-2.0",
            "MPL-1.1",
            "LGPL-2.1-only",
            "LGPL-2.1-or-later",
            "LGPL-3.0-or-later",
        ):
            self.assertEqual(
                chksums[f"${{COMMON_LICENSE_DIR}}/{lic_name}"],
                OE_COMMON_LICENSE_MD5[lic_name],
            )

        # Verify do_install executes strict literal single-line awk .sha256 check
        # and sha256sum -c BEFORE unpacking, and checks -f && -s && -x on all 5 CLIs.
        install_body = extract_bb_shell_func(text, "do_install")
        self.assertNotIn("grep -c '[^[:space:]]'", install_body)
        awk_match = re.search(r"awk -v fname=\"\$\{tarball_name\}\" '(.*?)' \"\$sha_file\"", install_body, re.DOTALL)
        self.assertIsNotNone(awk_match, "strict literal awk check for .sha256 missing in do_install")
        awk_prog = awk_match.group(1)
        sha_pos = install_body.index('sha256sum -c "${tarball_name}.sha256"')
        unpack_pos = install_body.index('zstd -dc "$tarball"')
        self.assertLess(sha_pos, unpack_pos)
        self.assertIn('[ ! -f "$required_entry" ] || [ ! -s "$required_entry" ] || [ ! -x "$required_entry" ]', install_body)

        # Run the actual awk program against valid and adversarial .sha256 sidecars.
        expected_fname = f"duduclaw-ai-runtimes-{bundle_date}.tar.zst"
        valid_hex = "a" * 64
        with tempfile.TemporaryDirectory() as tmp:
            sha_path = Path(tmp) / "test.sha256"

            sha_path.write_text(f"{valid_hex}  {expected_fname}\n", encoding="utf-8")
            ok_proc = subprocess.run(["awk", "-v", f"fname={expected_fname}", awk_prog, str(sha_path)])
            self.assertEqual(ok_proc.returncode, 0)

            for bad_content, desc in (
                (f"{valid_hex}  {expected_fname}\n\n", "trailing blank line"),
                (f"\n{valid_hex}  {expected_fname}\n", "leading blank line"),
                (f"{valid_hex}  {expected_fname.replace('.', 'X')}\n", "unescaped dot wildcard spoofing"),
                (f"{valid_hex}  {expected_fname}\n{valid_hex}  {expected_fname}\n", "two lines"),
                ("", "empty file"),
            ):
                sha_path.write_text(bad_content, encoding="utf-8")
                bad_proc = subprocess.run(["awk", "-v", f"fname={expected_fname}", awk_prog, str(sha_path)])
                self.assertNotEqual(bad_proc.returncode, 0, f"awk must reject {desc}")

        # Parse and execute do_ar_patched:prepend/append against a real synthetic
        # main bundle + companion -copyleft-sources.tar.zst archive containing
        # real mini .tar.gz/.tar.xz source archives, real unified-diff .patch files,
        # cryptographic bundle_sha256 binding, SOURCES-MANIFEST.json, and
        # SOURCES-MANIFEST.sha256.
        prepend_src = extract_bb_python_func(text, "do_ar_patched:prepend")
        append_src = extract_bb_python_func(text, "do_ar_patched:append")
        ast.parse(prepend_src)
        ast.parse(append_src)

        def make_tar_bytes(mode: str, files: list[tuple[str, bytes]]) -> bytes:
            buf = io.BytesIO()
            with tarfile.open(fileobj=buf, mode=mode) as tf:
                for arcname, content in files:
                    info = tarfile.TarInfo(name=arcname)
                    info.size = len(content)
                    tf.addfile(info, io.BytesIO(content))
            return buf.getvalue()

        required_members = [
            (
                "sharp-libvips-build-repo",
                "1.3.2",
                "Apache-2.0",
                "sources/sharp-libvips/sharp-libvips-v1.3.2.tar.gz",
                make_tar_bytes("w:gz", [("sharp-libvips-1.3.2/build/posix.sh", b"#!/bin/sh\necho build\n")]),
            ),
            (
                "glib",
                "2.89.1",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/glib-2.89.1.tar.xz",
                make_tar_bytes("w:xz", [("glib-2.89.1/glib/gmain.c", b"/* glib source */\n")]),
            ),
            (
                "glib-patch",
                "2.89.1",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/glib-without-gregex.patch",
                b"--- a/glib/gregex.c\n+++ b/glib/gregex.c\n@@ -1 +1 @@\n-old\n+new\n",
            ),
            (
                "libexif",
                "0.6.26",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/libexif-0.6.26.tar.xz",
                make_tar_bytes("w:xz", [("libexif-0.6.26/libexif/exif-data.c", b"/* libexif */\n")]),
            ),
            (
                "libheif",
                "1.23.1",
                "LGPL-3.0-or-later",
                "sources/sharp-libvips/libheif-1.23.1.tar.gz",
                make_tar_bytes("w:gz", [("libheif-1.23.1/libheif/heif.cc", b"/* libheif */\n")]),
            ),
            (
                "cairo",
                "1.18.4",
                "MPL-1.1 OR LGPL-2.1-only",
                "sources/sharp-libvips/cairo-1.18.4.tar.xz",
                make_tar_bytes("w:xz", [("cairo-1.18.4/src/cairo.c", b"/* cairo */\n")]),
            ),
            (
                "fribidi",
                "1.0.16",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/fribidi-1.0.16.tar.xz",
                make_tar_bytes("w:xz", [("fribidi-1.0.16/lib/fribidi.c", b"/* fribidi */\n")]),
            ),
            (
                "pango",
                "1.58.0",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/pango-1.58.0.tar.xz",
                make_tar_bytes("w:xz", [("pango-1.58.0/pango/pango-layout.c", b"/* pango */\n")]),
            ),
            (
                "librsvg",
                "2.62.90",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/librsvg-2.62.90.tar.xz",
                make_tar_bytes("w:xz", [("librsvg-2.62.90/rsvg/src/lib.rs", b"// librsvg\n")]),
            ),
            (
                "libvips",
                "8.18.3",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/vips-8.18.3.tar.xz",
                make_tar_bytes("w:xz", [("vips-8.18.3/libvips/iofuncs/init.c", b"/* libvips */\n")]),
            ),
            (
                "libvips-patch",
                "8.18.3",
                "LGPL-2.1-or-later",
                "sources/sharp-libvips/libvips-cpp-soversion.patch",
                b"--- a/cplusplus/meson.build\n+++ b/cplusplus/meson.build\n@@ -1 +1 @@\n-old\n+new\n",
            ),
            (
                "certifi",
                "2026.7.22",
                "MPL-2.0",
                "sources/pip-certifi/certifi-2026.7.22.tar.gz",
                make_tar_bytes("w:gz", [("certifi-2026.7.22/certifi/core.py", b"# certifi\n")]),
            ),
        ]

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            unpackdir = tmp_path / "unpack"
            unpackdir.mkdir()
            orig_outdir = tmp_path / "archiver-out"

            main_name = f"duduclaw-ai-runtimes-{bundle_date}.tar.zst"
            main_tarball = unpackdir / main_name
            main_sha_path = unpackdir / f"{main_name}.sha256"
            main_tarball.write_bytes(b"synthetic-main-runtime-bundle-payload")
            main_digest = sha256_file(main_tarball)
            main_sha_path.write_text(f"{main_digest}  {main_name}\n", encoding="utf-8")

            src_name = f"duduclaw-ai-runtimes-{bundle_date}-copyleft-sources.tar.zst"
            src_tarball = unpackdir / src_name
            src_sha = unpackdir / f"{src_name}.sha256"

            old_path = os.environ.get("PATH", "")
            have_zstd = shutil.which("zstd") is not None

            def pack_corresp_tree(tree_dir: Path) -> str:
                if have_zstd:
                    p1 = subprocess.Popen(["tar", "-C", str(tree_dir.parent), "-cf", "-", tree_dir.name], stdout=subprocess.PIPE)
                    p2 = subprocess.Popen(["zstd", "-1", "-q", "-f", "-o", str(src_tarball)], stdin=p1.stdout)
                    assert p1.stdout is not None
                    p1.stdout.close()
                    self.assertEqual(p2.wait(), 0)
                    self.assertEqual(p1.wait(), 0)
                else:
                    with tarfile.open(src_tarball, "w:gz") as tf:
                        tf.add(tree_dir, arcname=tree_dir.name)
                digest = sha256_file(src_tarball)
                src_sha.write_text(f"{digest}  {src_name}\n", encoding="utf-8")
                return digest

            def build_valid_tree(
                tree_dir: Path,
                bdate: str = bundle_date,
                bname: str = main_name,
                bsha: str = main_digest,
                members=required_members,
                extra_entries: list[dict] | None = None,
            ) -> None:
                if tree_dir.exists():
                    shutil.rmtree(tree_dir)
                tree_dir.mkdir(parents=True)
                manifest_entries = []
                sha_lines = []
                for role, ver, lic, rel, payload in members:
                    fpath = tree_dir / rel
                    fpath.parent.mkdir(parents=True, exist_ok=True)
                    fpath.write_bytes(payload)
                    fsha = sha256_file(fpath)
                    manifest_entries.append(
                        {
                            "component": role,
                            "ecosystem": "pip" if role == "certifi" else "npm",
                            "parent_package": "certifi" if role == "certifi" else "@img/sharp-libvips-linux-x64",
                            "version": ver,
                            "license": lic,
                            "role": role,
                            "url": f"https://example.invalid/{role}",
                            "rel_path": rel,
                            "size": len(payload),
                            "sha256": fsha,
                        }
                    )
                    sha_lines.append(f"{fsha}  {rel}")
                if extra_entries:
                    manifest_entries.extend(extra_entries)
                (tree_dir / "SOURCES-MANIFEST.json").write_text(
                    json.dumps(
                        {
                            "schema": 1,
                            "bundle_date": bdate,
                            "bundle_filename": bname,
                            "bundle_sha256": bsha,
                            "recipe": "duduclaw-ai-runtimes",
                            "entries": manifest_entries,
                        },
                        indent=2,
                    )
                    + "\n",
                    encoding="utf-8",
                )
                (tree_dir / "SOURCES-MANIFEST.sha256").write_text("\n".join(sha_lines) + "\n", encoding="utf-8")
                (tree_dir / "SOURCES-MANIFEST.txt").write_text("manifest summary\n", encoding="utf-8")
                (tree_dir / "COPYLEFT-NOTICE.txt").write_text("MPL-1.1 / LGPL-2.1-only / LGPL-2.1-or-later / LGPL-3.0-or-later / MPL-2.0\n", encoding="utf-8")

            try:
                if not have_zstd:
                    stub_bin = tmp_path / "stub-bin"
                    stub_bin.mkdir()
                    zstd_stub = stub_bin / "zstd"
                    zstd_stub.write_text("#!/bin/sh\nexec gzip -dc \"$2\"\n", encoding="utf-8")
                    zstd_stub.chmod(0o755)
                    os.environ["PATH"] = f"{stub_bin}:{old_path}"

                src_tree = tmp_path / "duduclaw-ai-runtimes-copyleft-sources"
                build_valid_tree(src_tree)
                digest = pack_corresp_tree(src_tree)

                recorded_calls: list[tuple[str, str, str]] = []

                def mock_create_tarball(_d, srcdir: str, suffix: str, outdir: str) -> None:
                    recorded_calls.append((Path(srcdir).name, suffix, outdir))

                d = MockData(
                    {
                        "ARCHIVER_OUTDIR": str(orig_outdir),
                        "UNPACKDIR": str(unpackdir),
                        "DUDUCLAW_AI_RUNTIMES_DATE": bundle_date,
                    }
                )
                env = {"d": d, "bb": MockBB(), "os": os, "create_tarball": mock_create_tarball}
                exec(compile(prepend_src, "do_ar_patched:prepend", "exec"), env)
                d.setVar("ARCHIVER_OUTDIR", str(tmp_path / "wrong-mutated-outdir"))
                exec(compile(append_src, "do_ar_patched:append", "exec"), env)
                self.assertEqual(
                    recorded_calls,
                    [("duduclaw-ai-runtimes-copyleft-sources", "corresponding-source", str(orig_outdir))],
                )

                # Negative control 1: unescaped dot spoofing in .sha256 must fail.
                src_sha.write_text(f"{digest}  {src_name.replace('.', 'X')}\n", encoding="utf-8")
                with self.assertRaisesRegex(RuntimeError, "malformed checksum sidecar"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 2: top-level companion SHA-256 mismatch must fail.
                src_sha.write_text(f"{'0' * 64}  {src_name}\n", encoding="utf-8")
                with self.assertRaisesRegex(RuntimeError, "SHA-256 mismatch"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 3: bundle_sha256 mismatch against main bundle must fail.
                build_valid_tree(src_tree, bsha="f" * 64)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "bundle_sha256 mismatch"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 4: bundle_filename mismatch must fail.
                build_valid_tree(src_tree, bname="duduclaw-ai-runtimes-20261224.tar.zst")
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "bundle_filename mismatch"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 5: bundle_date mismatch must fail.
                build_valid_tree(src_tree, bdate="20261224")
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "bundle_date mismatch"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 6: duplicate rel_path in SOURCES-MANIFEST.json must fail.
                dup_rel_entry = {
                    "component": "dup",
                    "ecosystem": "npm",
                    "parent_package": "@img/sharp-libvips-linux-x64",
                    "version": "2.89.1",
                    "license": "LGPL-2.1-or-later",
                    "role": "extra-role",
                    "url": "https://example.invalid/dup",
                    "rel_path": "sources/sharp-libvips/glib-2.89.1.tar.xz",
                    "size": len(required_members[1][4]),
                    "sha256": hashlib.sha256(required_members[1][4]).hexdigest(),
                }
                build_valid_tree(src_tree, extra_entries=[dup_rel_entry])
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "duplicate rel_path"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 7: duplicate role in SOURCES-MANIFEST.json must fail.
                dup_role_path = "sources/sharp-libvips/glib-2.89.1-copy.tar.xz"
                dup_role_entry = {
                    "component": "glib",
                    "ecosystem": "npm",
                    "parent_package": "@img/sharp-libvips-linux-x64",
                    "version": "2.89.1",
                    "license": "LGPL-2.1-or-later",
                    "role": "glib",
                    "url": "https://example.invalid/glib-copy",
                    "rel_path": dup_role_path,
                    "size": len(required_members[1][4]),
                    "sha256": hashlib.sha256(required_members[1][4]).hexdigest(),
                }
                build_valid_tree(src_tree, extra_entries=[dup_role_entry])
                (src_tree / dup_role_path).write_bytes(required_members[1][4])
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "duplicate role"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 8: missing required LGPL/MPL role (glib-patch) must fail.
                build_valid_tree(src_tree, members=[m for m in required_members if m[0] != "glib-patch"])
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "missing required LGPL/MPL corresponding source role.*glib-patch"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 9: empty entries list must fail.
                build_valid_tree(src_tree, members=[])
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "empty entries list"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 10: tampered source member SHA-256 (same size) must fail.
                build_valid_tree(src_tree)
                glib_file = src_tree / "sources/sharp-libvips/glib-2.89.1.tar.xz"
                orig_bytes = glib_file.read_bytes()
                glib_file.write_bytes(bytes([orig_bytes[0] ^ 0xFF]) + orig_bytes[1:])
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "SHA-256 mismatch for corresponding source member"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 11: plain text masquerading as a .tar.xz source archive must fail.
                fake_tar_members = [
                    (role, ver, lic, rel, b"plain-text-not-a-tarball" if role == "glib" else payload)
                    for role, ver, lic, rel, payload in required_members
                ]
                build_valid_tree(src_tree, members=fake_tar_members)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "invalid or unreadable source archive"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 12: source archive filename version mismatch must fail.
                wrong_ver_members = [
                    (role, "9.9.9" if role == "glib" else ver, lic, rel, payload)
                    for role, ver, lic, rel, payload in required_members
                ]
                build_valid_tree(src_tree, members=wrong_ver_members)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "does not match declared version"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 13: patch file missing unified diff headers must fail.
                bad_patch_members = [
                    (role, ver, lic, rel, b"not a unified diff at all\n" if role == "glib-patch" else payload)
                    for role, ver, lic, rel, payload in required_members
                ]
                build_valid_tree(src_tree, members=bad_patch_members)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "not a valid unified diff"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 14: ELF binary hidden inside a real source tarball must fail.
                elf_in_tar = make_tar_bytes(
                    "w:xz",
                    [
                        ("glib-2.89.1/glib/gmain.c", b"/* glib source */\n"),
                        ("glib-2.89.1/precompiled/hidden_bin", b"\x7fELF\x02\x01\x01\x00" + b"\x00" * 16),
                    ],
                )
                elf_tar_members = [
                    (role, ver, lic, rel, elf_in_tar if role == "glib" else payload)
                    for role, ver, lic, rel, payload in required_members
                ]
                build_valid_tree(src_tree, members=elf_tar_members)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "embedded ELF binary detected inside source archive"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 15: .so shared library hidden inside a real source tarball must fail.
                so_in_tar = make_tar_bytes(
                    "w:xz",
                    [
                        ("glib-2.89.1/glib/gmain.c", b"/* glib source */\n"),
                        ("glib-2.89.1/lib/libglib-2.0.so.0", b"not-elf-still-so"),
                    ],
                )
                so_tar_members = [
                    (role, ver, lic, rel, so_in_tar if role == "glib" else payload)
                    for role, ver, lic, rel, payload in required_members
                ]
                build_valid_tree(src_tree, members=so_tar_members)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "embedded shared library detected inside source archive"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 16: path traversal member inside a source tarball must fail.
                trav_in_tar = make_tar_bytes("w:xz", [("../escape.c", b"/* traversal */\n")])
                trav_tar_members = [
                    (role, ver, lic, rel, trav_in_tar if role == "glib" else payload)
                    for role, ver, lic, rel, payload in required_members
                ]
                build_valid_tree(src_tree, members=trav_tar_members)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "path traversal member inside source archive"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 17: raw nested ELF binary anywhere inside archive tree must fail.
                build_valid_tree(src_tree)
                nested_elf = src_tree / "sources/deep/nested/hidden_payload.dat"
                nested_elf.parent.mkdir(parents=True, exist_ok=True)
                nested_elf.write_bytes(b"\x7fELF\x02\x01\x01\x00" + b"\x00" * 16)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "ELF binary detected inside corresponding source archive"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 18: nested .so shared library must fail.
                build_valid_tree(src_tree)
                nested_so = src_tree / "sources/deep/libvips-cpp.so.42"
                nested_so.parent.mkdir(parents=True, exist_ok=True)
                nested_so.write_bytes(b"not-even-elf-still-forbidden-so")
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "forbidden binary/runtime file"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)

                # Negative control 19: binary node_modules directory disguised in archive must fail.
                build_valid_tree(src_tree)
                (src_tree / "sources/nested/node_modules").mkdir(parents=True)
                pack_corresp_tree(src_tree)
                with self.assertRaisesRegex(RuntimeError, "forbidden runtime directory"):
                    exec(compile(append_src, "do_ar_patched:append", "exec"), env)
            finally:
                os.environ["PATH"] = old_path

        guide_text = (REPO_ROOT / "docs/guides/ai-runtimes.md").read_text(encoding="utf-8")
        self.assertIn(f'DUDUCLAW_AI_RUNTIMES_DATE = "{bundle_date}"', guide_text)
        self.assertIn(f"-e DATE_TAG={bundle_date}", guide_text)
        self.assertIn("-copyleft-sources.tar.zst", guide_text)
        self.assertIn("SOURCES-MANIFEST.json", guide_text)
        self.assertIn("SOURCES-MANIFEST.sha256", guide_text)
        self.assertIn("THIRD-PARTY-INDEX.txt", guide_text)
        self.assertIn("COPYLEFT-NOTICE.txt", guide_text)
        self.assertIn("@img/sharp-libvips-linux-x64", guide_text)
        self.assertIn("MPL-1.1 OR LGPL-2.1-only", guide_text)
        self.assertIn("generic_MPL-1.1", guide_text)
        self.assertIn("generic_LGPL-2.1-only", guide_text)
        self.assertIn("LGPL-2.1-or-later", guide_text)
        self.assertIn("LGPL-3.0-or-later", guide_text)

    def test_distro_conf_removes_vendor_terms_acceptance(self) -> None:
        distro_conf = (DISTRO / "duduclaw-os.conf").read_text(encoding="utf-8")
        self.assertNotIn("duduclaw-ai-runtimes-vendor-terms", distro_conf)
        self.assertNotIn("LICENSE_FLAGS_ACCEPTED", strip_comments(distro_conf))

    def test_runtime_exec_dispatcher_only_supports_open_source_clis(self) -> None:
        dispatcher = RECIPES / "duduclaw-ai-runtimes/files/duduclaw-runtime-exec"
        subprocess.run(["sh", "-n", str(dispatcher)], check=True)

        text = dispatcher.read_text(encoding="utf-8")
        case_block = text[text.index('case "$SELF" in') : text.index("esac")]
        for expected in EXPECTED_OPEN_SOURCE_CLIS:
            self.assertRegex(case_block, rf"(?m)^\s*{re.escape(expected)}\)")
        for forbidden in FORBIDDEN_PROPRIETARY_CLIS:
            self.assertNotRegex(case_block, rf"(?m)^\s*{re.escape(forbidden)}\b")

        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            env = dict(os.environ)
            env["HOME"] = str(tmp_dir)
            for forbidden in FORBIDDEN_PROPRIETARY_CLIS:
                link = tmp_dir / forbidden
                link.symlink_to(dispatcher)
                proc = subprocess.run(
                    [str(link), "--version"],
                    capture_output=True,
                    text=True,
                    env=env,
                )
                self.assertEqual(
                    proc.returncode,
                    2,
                    f"expected exit 2 for {forbidden}, got {proc.returncode}: {proc.stderr}",
                )
                self.assertIn("no runtime registered", proc.stderr)

    def test_bundle_generator_security_sha256_and_recursive_lgpl_mpl_collection(self) -> None:
        gen_script = RECIPES / "duduclaw-ai-runtimes/gen-ai-runtimes-bundle.sh"
        subprocess.run(["bash", "-n", str(gen_script)], check=True)

        text = gen_script.read_text(encoding="utf-8")
        for forbidden in (
            "@anthropic-ai/claude-code",
            "@github/copilot",
            "x.ai/cli",
            "cursor.com/install",
            "cursor-agent-sea",
            "V_CLAUDE",
            "V_COPILOT",
        ):
            self.assertNotIn(forbidden, text)

        self.assertNotRegex(
            text,
            r'node\s+-[pe]\s+"[^"]*\$ROOT',
            "gen-ai-runtimes-bundle.sh must not interpolate $ROOT into inline Node code",
        )
        self.assertIn("process.argv[1]", text)
        self.assertIn('sha256sum -c "${TARBALL_NAME}.sha256"', text)
        self.assertIn('sha256sum -c "${COPYLEFT_TARBALL_NAME}.sha256"', text)
        self.assertIn('STAGE_DIR="$(mktemp -d "${OUT_DIR}/.duduclaw-ai-runtimes-stage.XXXXXX")"', text)
        self.assertIn('mv -f "$STAGED_TARBALL" "$TARBALL"', text)
        self.assertIn('mv -f "$STAGED_COPYLEFT_TARBALL" "$COPYLEFT_TARBALL"', text)
        self.assertLess(
            text.index('BUNDLE_SHA256="$(sha_of "$STAGED_TARBALL")"'),
            text.index('mv -f "$STAGED_TARBALL" "$TARBALL"'),
            "main bundle must be staged and hashed before atomic publication",
        )

        blocks = extract_pyeof_blocks(gen_script)
        self.assertEqual(len(blocks), 2, "expected license collector and copyleft source fetcher PYEOF blocks")
        collector_src, source_fetcher_src = blocks
        ast.parse(collector_src)
        ast.parse(source_fetcher_src)

        # Verify source fetcher covers all sharp-libvips LGPL/MPL statically linked
        # libraries, both external patches, Cairo MPL-1.1 OR LGPL-2.1-only,
        # PyPI sdist SHA-256, bundle_sha256 binding, and machine manifests.
        for required_fetcher_piece in (
            "lovell/sharp-libvips/archive/refs/tags/v",
            "download.gnome.org/sources/glib/",
            "glib-without-gregex.patch",
            "libexif/libexif/releases/download/v",
            "strukturag/libheif/releases/download/v",
            "cairographics.org/releases/cairo-",
            "MPL-1.1 OR LGPL-2.1-only",
            "fribidi/fribidi/releases/download/v",
            "download.gnome.org/sources/pango/",
            "download.gnome.org/sources/librsvg/",
            "libvips/libvips/releases/download/v",
            "libvips-cpp-soversion.patch",
            "pypi.org/pypi/",
            "bundle_filename",
            "bundle_sha256",
            "SOURCES-MANIFEST.json",
            "SOURCES-MANIFEST.sha256",
            "SOURCES-MANIFEST.txt",
        ):
            self.assertIn(required_fetcher_piece, source_fetcher_src)
        self.assertIn("sha256sum -c SOURCES-MANIFEST.sha256", text)

        with tempfile.TemporaryDirectory() as tmp:
            bundle = Path(tmp) / "duduclaw-ai-runtimes"
            qwen_dir = bundle / "node_modules/@qwen-code/qwen-code"
            (qwen_dir / "vendor/ripgrep").mkdir(parents=True)
            (qwen_dir / "package.json").write_text(
                '{"name": "@qwen-code/qwen-code", "version": "0.23.0"}',
                encoding="utf-8",
            )
            (qwen_dir / "LICENSE").write_text("Apache License 2.0\n", encoding="utf-8")
            (qwen_dir / "vendor/ripgrep/COPYING").write_text(
                "Dual-licensed under MIT or Unlicense\n",
                encoding="utf-8",
            )

            libvips_dir = bundle / "node_modules/@img/sharp-libvips-linux-x64"
            libvips_dir.mkdir(parents=True)
            (libvips_dir / "package.json").write_text(
                '{"name": "@img/sharp-libvips-linux-x64", "version": "1.3.2", '
                '"license": "LGPL-3.0-or-later", '
                '"repository": {"type": "git", "url": "https://github.com/lovell/sharp-libvips"}}',
                encoding="utf-8",
            )
            (libvips_dir / "LICENSE").write_text(
                "GNU LESSER GENERAL PUBLIC LICENSE Version 3\n",
                encoding="utf-8",
            )

            certifi_dist = bundle / "python/certifi-2026.7.22.dist-info"
            (certifi_dist / "licenses").mkdir(parents=True)
            (certifi_dist / "METADATA").write_text(
                "Metadata-Version: 2.4\n"
                "Name: certifi\n"
                "Version: 2026.7.22\n"
                "Home-page: https://github.com/certifi/python-certifi\n"
                "License-Expression: MPL-2.0\n",
                encoding="utf-8",
            )
            (certifi_dist / "licenses/LICENSE").write_text(
                "Mozilla Public License Version 2.0\n",
                encoding="utf-8",
            )

            proc = subprocess.run(
                ["python3", "-", str(bundle)],
                input=collector_src,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("weak_copyleft=2", proc.stdout)

            self.assertTrue(
                (bundle / "LICENSES/npm-transitive/__qwen-code__qwen-code@0.23.0/vendor/ripgrep/COPYING").is_file()
            )
            self.assertTrue(
                (bundle / "LICENSES/npm-transitive/__img__sharp-libvips-linux-x64@1.3.2/LICENSE").is_file()
            )
            self.assertTrue(
                (bundle / "LICENSES/python-transitive/certifi@2026.7.22/licenses/LICENSE").is_file()
            )

            deps_json = json.loads((bundle / "LICENSES/copyleft-deps.json").read_text(encoding="utf-8"))
            self.assertEqual(
                {(d["ecosystem"], d["name"], d["version"], d["license"]) for d in deps_json},
                {
                    ("npm", "@img/sharp-libvips-linux-x64", "1.3.2", "LGPL-3.0-or-later"),
                    ("pip", "certifi", "2026.7.22", "MPL-2.0"),
                },
            )

            for bad_name, bad_lic in (
                ("bad-proprietary", "Proprietary"),
                ("bad-unlicensed", "UNLICENSED"),
                ("bad-gpl3", "GPL-3.0-only"),
                ("bad-agpl3", "AGPL-3.0-or-later"),
            ):
                bad_pkg = bundle / "node_modules" / bad_name
                bad_pkg.mkdir(parents=True)
                (bad_pkg / "package.json").write_text(
                    json.dumps({"name": bad_name, "version": "1.0.0", "license": bad_lic}),
                    encoding="utf-8",
                )
                neg = subprocess.run(
                    ["python3", "-", str(bundle)],
                    input=collector_src,
                    capture_output=True,
                    text=True,
                )
                self.assertNotEqual(neg.returncode, 0, f"collector must reject {bad_lic}")
                self.assertIn("disallowed proprietary or strong-copyleft", neg.stderr)
                (bad_pkg / "package.json").unlink()
                bad_pkg.rmdir()

    def test_shipping_qa_and_manifest_enforce_executable_entries_and_lgpl(self) -> None:
        qa_text = (IMAGES / "duduclaw-shipping-qa.inc").read_text(encoding="utf-8")
        for cli in FORBIDDEN_PROPRIETARY_CLIS:
            self.assertIn(cli, qa_text)
        for cli in EXPECTED_OPEN_SOURCE_CLIS:
            self.assertIn(cli, qa_text)
        self.assertIn('[ ! -f "$expected_entry" ] || [ ! -s "$expected_entry" ] || [ ! -x "$expected_entry" ]', qa_text)
        for meta in (
            "MANIFEST.txt",
            "LICENSES/LICENSE-MANIFEST",
            "LICENSES/THIRD-PARTY-INDEX.txt",
            "LICENSES/COPYLEFT-NOTICE.txt",
        ):
            self.assertIn(meta, qa_text)

        manifest_text = (RECIPES / "duduclaw-ai-runtimes/files/LICENSE-MANIFEST").read_text(
            encoding="utf-8"
        )
        self.assertNotIn("Proprietary (Anthropic", manifest_text)
        for token in (
            "@openai/codex",
            "@qwen-code/qwen-code",
            "@moonshot-ai/kimi-code",
            "OpenCode",
            "mistral-vibe",
            "vendor/ripgrep",
            "@img/sharp-libvips-linux-x64",
            "MPL-1.1 OR LGPL-2.1-only",
            "generic_MPL-1.1",
            "generic_LGPL-2.1-only",
            "LGPL-2.1-or-later",
            "LGPL-3.0-or-later",
            "generic_LGPL-2.1-or-later",
            "generic_LGPL-3.0-or-later",
            "bundle_sha256",
            "glib-without-gregex.patch",
            "libvips-cpp-soversion.patch",
            "MPL-2.0",
            "certifi 2026.7.22",
            "SOURCES-MANIFEST.json",
            "SOURCES-MANIFEST.sha256",
            "COPYLEFT-NOTICE.txt",
            "THIRD-PARTY-INDEX.txt",
        ):
            self.assertIn(token, manifest_text)


class H03OnlineFlatpakTests(unittest.TestCase):
    """H-03 Option A: remove 3.5 GB offline Flatpak repo and safely migrate Flatpak 1.17.6 refs."""

    def test_offline_repo_recipe_directory_removed(self) -> None:
        offline_dir = RECIPES / "duduclaw-flatpak-offline-repo"
        if offline_dir.exists():
            leftovers = [p for p in offline_dir.rglob("*") if p.is_file()]
            self.assertEqual(
                leftovers,
                [],
                f"duduclaw-flatpak-offline-repo still has files: {leftovers}",
            )

    def test_no_active_recipe_depends_on_offline_flatpak_repo(self) -> None:
        recipe_suffixes = {".bb", ".bbappend", ".inc", ".conf", ".yml", ".bbclass"}
        qa_path = IMAGES / "duduclaw-shipping-qa.inc"
        for path in LAYER.rglob("*"):
            if not path.is_file() or path.suffix not in recipe_suffixes:
                continue
            code_lines = [
                line for line in path.read_text(encoding="utf-8", errors="replace").splitlines()
                if not line.lstrip().startswith("#")
            ]
            if path == qa_path:
                hits = [ln.strip() for ln in code_lines if "duduclaw-flatpak-offline-repo" in ln]
                self.assertEqual(
                    hits,
                    ['"$root/opt/duduclaw-flatpak-offline-repo"; do'],
                    f"unexpected duduclaw-flatpak-offline-repo reference in {qa_path}: {hits}",
                )
            else:
                self.assertNotIn(
                    "duduclaw-flatpak-offline-repo",
                    "\n".join(code_lines),
                    f"active BitBake/kas reference to duduclaw-flatpak-offline-repo in {path}",
                )

    def test_flatpak_setup_1176_partial_ref_and_all_subref_migration(self) -> None:
        flatpak_inc = (IMAGES / "duduclaw-image-flatpak.inc").read_text(encoding="utf-8")
        for required_pkg in (
            "flatpak",
            "bubblewrap",
            "ostree",
            "duduclaw-polkit-flatpak",
            "duduclaw-flatpak-setup",
        ):
            self.assertIn(required_pkg, flatpak_inc)
        self.assertNotIn("duduclaw-flatpak-offline-repo", flatpak_inc)

        setup_bb = (RECIPES / "duduclaw-flatpak-setup/duduclaw-flatpak-setup.bb").read_text(
            encoding="utf-8"
        )
        self.assertEqual(parse_bb_var(setup_bb, "LICENSE"), "Apache-2.0")
        self.assertEqual(
            parse_bb_var(setup_bb, "HOMEPAGE"),
            "https://github.com/zhixuli0406/DuDuClaw-OS",
        )

        setup_sh = RECIPES / "duduclaw-flatpak-setup/files/duduclaw-flatpak-setup.sh"
        subprocess.run(["bash", "-n", str(setup_sh)], check=True)
        setup_text = setup_sh.read_text(encoding="utf-8")
        self.assertIn("https://flathub.org/repo/flathub.flatpakrepo", setup_text)
        self.assertNotIn("/opt/duduclaw-flatpak-offline-repo", setup_text)
        self.assertNotRegex(setup_text, r"remote-add[^\n]*flathub-offline")
        self.assertNotRegex(setup_text, r"remote-delete[^\n]*--force")
        self.assertNotRegex(setup_text, r"remote-delete[^\n]*\|\|\s*true")
        self.assertNotIn('flatpak --installation="$INSTALLATION" remotes', setup_text)

        # Exercise duduclaw-flatpak-setup.sh with a faithful Flatpak 1.17.6 stub:
        # - emits partial refs WITHOUT `app/` or `runtime/` prefixes;
        # - omits .Locale sub-refs unless `--all` is passed;
        # - rejects `remote-delete --force` and rejects deleting any remote still
        #   referenced by any installed ref (including .Locale sub-refs);
        # - routes all remote queries through `remote-list`.
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            fake_bin = tmp_path / "bin"
            fake_bin.mkdir()
            fake_data = tmp_path / "data"
            fake_install = fake_data / "flatpak"
            fake_install.mkdir(parents=True)
            fake_conf = tmp_path / "10-duduclaw-data.conf"
            fake_conf.write_text("[Installation \"data\"]\nPath=/data/flatpak\n", encoding="utf-8")

            test_script = tmp_path / "setup.sh"
            patched = (
                setup_text.replace("INSTALL_PATH=/data/flatpak", f"INSTALL_PATH={fake_install}")
                .replace("mountpoint -q /data", f"mountpoint -q {fake_data}")
            )
            test_script.write_text(patched, encoding="utf-8")
            test_script.chmod(0o755)

            mountpoint_stub = fake_bin / "mountpoint"
            mountpoint_stub.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            mountpoint_stub.chmod(0o755)

            remotes_file = tmp_path / "remotes.txt"
            # refs.tsv columns: kind(runtime|app) \t partial_ref \t is_subref(0|1) \t origin
            refs_file = tmp_path / "refs.tsv"
            log_file = tmp_path / "flatpak.log"
            flatpak_stub = fake_bin / "flatpak"
            flatpak_stub.write_text(
                f"""#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "{log_file}"
shift # --installation=data
cmd="$1"; shift
case "$cmd" in
  remote-list)
    if [[ "${{FAIL_REMOTE_LIST:-0}}" == "1" ]]; then
      echo "simulated remote-list failure" >&2
      exit 1
    fi
    cat "{remotes_file}"
    ;;
  list)
    kind_filter=""
    include_all=0
    for arg in "$@"; do
      case "$arg" in
        --runtime) kind_filter="runtime" ;;
        --app) kind_filter="app" ;;
        --all) include_all=1 ;;
      esac
    done
    awk -F'\\t' -v kf="$kind_filter" -v all="$include_all" '
      (kf == "" || $1 == kf) && (all == 1 || $3 == "0") {{ printf "%s\\t%s\\n", $2, $4 }}
    ' "{refs_file}"
    ;;
  install)
    # args: --noninteractive --assumeyes --reinstall <remote> <partial_ref>
    if [[ "${{FAIL_MIGRATE:-0}}" == "1" ]]; then
      echo "simulated reinstall failure" >&2
      exit 1
    fi
    new_remote="$4"
    ref="$5"
    awk -F'\\t' -v OFS='\\t' -v target="$ref" -v nr="$new_remote" '{{ if ($2 == target) $4 = nr; print }}' "{refs_file}" > "{refs_file}.tmp"
    mv "{refs_file}.tmp" "{refs_file}"
    ;;
  remote-delete)
    for arg in "$@"; do
      if [[ "$arg" == "--force" ]]; then
        echo "stub error: --force must not be used with remote-delete" >&2
        exit 99
      fi
    done
    if [[ "${{FAIL_DELETE:-0}}" == "1" ]]; then
      echo "simulated remote-delete failure" >&2
      exit 1
    fi
    target="$1"
    if awk -F'\\t' -v t="$target" '$4 == t {{ found=1 }} END {{ exit !found }}' "{refs_file}"; then
      echo "error: Can't delete remote $target: refs still depend on it" >&2
      exit 1
    fi
    grep -vxF "$target" "{remotes_file}" > "{remotes_file}.tmp" || true
    mv "{remotes_file}.tmp" "{remotes_file}"
    ;;
  remote-add)
    if [[ "${{FAIL_REMOTE_ADD:-0}}" == "1" ]]; then
      exit 1
    fi
    echo "$2" >> "{remotes_file}"
    ;;
  *)
    echo "unexpected flatpak subcommand: $cmd" >&2
    exit 2
    ;;
esac
""",
                encoding="utf-8",
            )
            flatpak_stub.chmod(0o755)

            base_env = dict(os.environ)
            base_env["PATH"] = f"{fake_bin}:{base_env.get('PATH', '')}"
            base_env["DUDUCLAW_FLATPAK_INSTALLATION_CONF"] = str(fake_conf)
            base_env["DUDUCLAW_FLATPAK_SETUP_RETRIES"] = "1"
            base_env["DUDUCLAW_FLATPAK_SETUP_RETRY_SLEEP"] = "0"

            # Scenario A: upgraded device with partial refs + .Locale sub-refs, stale stamp,
            # and flathub-beta. Must add flathub, migrate runtimes (.Locale included) BEFORE
            # apps (.Locale included), then delete flathub-offline without --force.
            log_file.write_text("", encoding="utf-8")
            remotes_file.write_text("flathub-offline\nflathub-beta\n", encoding="utf-8")
            refs_file.write_text(
                "app\torg.chromium.Chromium/x86_64/stable\t0\tflathub-offline\n"
                "app\torg.chromium.Chromium.Locale/x86_64/stable\t1\tflathub-offline\n"
                "runtime\torg.freedesktop.Platform/x86_64/25.08\t0\tflathub-offline\n"
                "runtime\torg.freedesktop.Platform.Locale/x86_64/25.08\t1\tflathub-offline\n",
                encoding="utf-8",
            )
            (fake_install / ".duduclaw-flathub-added").write_text("", encoding="utf-8")
            res_a = subprocess.run([str(test_script)], env=base_env, capture_output=True, text=True)
            self.assertEqual(res_a.returncode, 0, res_a.stderr + res_a.stdout)
            final_remotes = set(remotes_file.read_text(encoding="utf-8").splitlines())
            self.assertIn("flathub", final_remotes)
            self.assertNotIn("flathub-offline", final_remotes)
            final_refs = refs_file.read_text(encoding="utf-8")
            self.assertNotIn("flathub-offline", final_refs)
            for ref in (
                "org.freedesktop.Platform/x86_64/25.08",
                "org.freedesktop.Platform.Locale/x86_64/25.08",
                "org.chromium.Chromium/x86_64/stable",
                "org.chromium.Chromium.Locale/x86_64/stable",
            ):
                self.assertIn(f"{ref}\t", final_refs)
            calls = log_file.read_text(encoding="utf-8").splitlines()
            add_idx = next(i for i, c in enumerate(calls) if "remote-add" in c and "flathub" in c)
            rt_idx = next(i for i, c in enumerate(calls) if "install" in c and "org.freedesktop.Platform/x86_64/25.08" in c)
            rt_loc_idx = next(i for i, c in enumerate(calls) if "install" in c and "org.freedesktop.Platform.Locale/x86_64/25.08" in c)
            app_idx = next(i for i, c in enumerate(calls) if "install" in c and "org.chromium.Chromium/x86_64/stable" in c)
            app_loc_idx = next(i for i, c in enumerate(calls) if "install" in c and "org.chromium.Chromium.Locale/x86_64/stable" in c)
            del_idx = next(i for i, c in enumerate(calls) if "remote-delete flathub-offline" in c)
            self.assertTrue(
                add_idx < rt_idx < app_idx < del_idx
                and add_idx < rt_loc_idx < app_idx
                and rt_loc_idx < app_loc_idx < del_idx,
                f"unexpected call order: {calls}",
            )

            # Scenario B: migration failure must fail closed and NEVER delete flathub-offline.
            log_file.write_text("", encoding="utf-8")
            remotes_file.write_text("flathub-offline\nflathub\n", encoding="utf-8")
            refs_file.write_text(
                "app\torg.chromium.Chromium/x86_64/stable\t0\tflathub-offline\n",
                encoding="utf-8",
            )
            res_b = subprocess.run(
                [str(test_script)],
                env=dict(base_env, FAIL_MIGRATE="1"),
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_b.returncode, 0)
            self.assertNotIn("remote-delete", log_file.read_text(encoding="utf-8"))
            self.assertIn("flathub-offline", remotes_file.read_text(encoding="utf-8"))

            # Scenario C: configured installation with failing remote-list MUST fail closed (exit 1).
            log_file.write_text("", encoding="utf-8")
            remotes_file.write_text("flathub\n", encoding="utf-8")
            refs_file.write_text("", encoding="utf-8")
            res_c = subprocess.run(
                [str(test_script)],
                env=dict(base_env, FAIL_REMOTE_LIST="1"),
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_c.returncode, 0)
            self.assertIn("failed to query flatpak remotes", res_c.stderr)

            # Scenario D: missing installation conf exits cleanly without invoking flatpak remote-list.
            log_file.write_text("", encoding="utf-8")
            res_d = subprocess.run(
                [str(test_script)],
                env=dict(base_env, DUDUCLAW_FLATPAK_INSTALLATION_CONF=str(tmp_path / "missing.conf")),
                capture_output=True,
                text=True,
            )
            self.assertEqual(res_d.returncode, 0)
            self.assertEqual(log_file.read_text(encoding="utf-8").strip(), "")

            # Scenario E: remote-delete failure must fail closed.
            log_file.write_text("", encoding="utf-8")
            remotes_file.write_text("flathub-offline\nflathub\n", encoding="utf-8")
            refs_file.write_text("", encoding="utf-8")
            res_e = subprocess.run(
                [str(test_script)],
                env=dict(base_env, FAIL_DELETE="1"),
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_e.returncode, 0)

            # Scenario F: offline boot with legacy refs defers removal instead of breaking refs.
            log_file.write_text("", encoding="utf-8")
            remotes_file.write_text("flathub-offline\n", encoding="utf-8")
            refs_file.write_text(
                "app\torg.chromium.Chromium.Locale/x86_64/stable\t1\tflathub-offline\n",
                encoding="utf-8",
            )
            res_f = subprocess.run(
                [str(test_script)],
                env=dict(base_env, FAIL_REMOTE_ADD="1"),
                capture_output=True,
                text=True,
            )
            self.assertEqual(res_f.returncode, 0)
            self.assertNotIn("remote-delete", log_file.read_text(encoding="utf-8"))
            self.assertIn("flathub-offline", remotes_file.read_text(encoding="utf-8"))

    def test_kiosk_verify_and_shell_apps_use_online_flathub(self) -> None:
        verify_bb = (
            RECIPES / "duduclaw-flatpak-kiosk-verify/duduclaw-flatpak-kiosk-verify.bb"
        ).read_text(encoding="utf-8")
        self.assertNotIn("duduclaw-flatpak-offline-repo", verify_bb)

        verify_sh = (
            RECIPES / "duduclaw-flatpak-kiosk-verify/files/duduclaw-flatpak-kiosk-verify.sh"
        )
        subprocess.run(["bash", "-n", str(verify_sh)], check=True)
        verify_text = verify_sh.read_text(encoding="utf-8")
        self.assertNotIn("flathub-offline", verify_text)
        self.assertNotIn("gen-flatpak-offline-repo.sh", verify_text)
        self.assertNotIn("grep -qw flathub", verify_text)
        self.assertIn('remote-list --columns=name 2>/dev/null | grep -qxF "flathub"', verify_text)
        self.assertIn("https://flathub.org/repo/flathub.flatpakrepo", verify_text)
        self.assertIn("FAIL unexpected-offline-flatpak-repo", verify_text)

        apps_src = REPO_ROOT / "crates/duduclaw-shell/src/apps.rs"
        apps_vendored = RECIPES / "duduclaw-shell/files/duduclaw-shell-src/src/apps.rs"
        apps_text = apps_src.read_text(encoding="utf-8")
        self.assertEqual(
            apps_text,
            apps_vendored.read_text(encoding="utf-8"),
            "vendored apps.rs drifted from crates/duduclaw-shell/src/apps.rs",
        )
        for legacy in ("OFFLINE_REMOTE", "pick_install_remote", "flathub-offline"):
            self.assertNotIn(legacy, apps_text, f"legacy offline Flatpak symbol in apps.rs: {legacy}")

    def test_gitignore_layer_readme_ci_and_public_sites_aligned(self) -> None:
        gitignore = (REPO_ROOT / ".gitignore").read_text(encoding="utf-8")
        self.assertNotIn("duduclaw-flatpak-offline-repo", gitignore)

        layer_readme = (LAYER / "README.md").read_text(encoding="utf-8")
        self.assertNotIn("flatpak-offline-repo", layer_readme)

        ci_yml = (REPO_ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        self.assertIn("python3 scripts/tests/legal-h01-h03.py", ci_yml)

        # Public site and docs-site entry pages must no longer advertise 9 bundled CLIs
        # or a bundled offline Flatpak repository. Non-ASCII phrases are encoded as
        # ASCII Unicode escapes to keep source code pure ASCII English.
        forbidden_claims = (
            "\u4e5d\u5957 AI \u5de5\u5177",
            "\u4e5d\u5957 AI CLI",
            "\u4e5d\u5957\u5ee0\u5546 CLI",
            "nine bundled AI CLIs",
            "9 \u7a2e\u306e AI CLI",
            "\u96e2\u7dda\u4e00\u9375\u5b89\u88dd",
            "\u5167\u9644\u7684\u96e2\u7dda\u5009\u5eab",
            "\u96e2\u7dda Flatpak",
            "offline Flatpak",
            "\u30aa\u30d5\u30e9\u30a4\u30f3 Flatpak",
        )
        site_files = (
            REPO_ROOT / "website/index.html",
            REPO_ROOT / "website/download.html",
            REPO_ROOT / "website/llms.txt",
            REPO_ROOT / "website/llms-full.txt",
            REPO_ROOT / "docs-site/content-src/index.mdx",
            REPO_ROOT / "docs-site/content-src/en/index.mdx",
            REPO_ROOT / "docs-site/content-src/ja/index.mdx",
        )
        for path in site_files:
            text = path.read_text(encoding="utf-8")
            for claim in forbidden_claims:
                self.assertNotIn(
                    claim,
                    text,
                    f"outdated H-02/H-03 claim {claim!r} still present in {path}",
                )


class WaveF1LegalPolishTests(unittest.TestCase):
    """Wave F-1 legal compliance convergence checks (H-01/H-04/H-05/M-03/M-04)."""

    def test_h01_site_and_docs_footers_disclose_gpl3_shell(self) -> None:
        for rel in (
            "website/index.html",
            "website/download.html",
            "website/privacy.html",
            "docs-site/src/components/Footer.astro",
        ):
            text = (REPO_ROOT / rel).read_text(encoding="utf-8")
            self.assertIn("duduclaw-shell", text, f"{rel} missing duduclaw-shell disclosure")
            self.assertIn("GPL-3.0-or-later", text, f"{rel} missing GPL-3.0-or-later disclosure")

    def test_h04_distro_copyleft_include_covers_mpl(self) -> None:
        distro_conf = (DISTRO / "duduclaw-os.conf").read_text(encoding="utf-8")
        tokens = set(parse_bb_var(distro_conf, "COPYLEFT_LICENSE_INCLUDE").split())
        self.assertTrue({"GPL*", "LGPL*", "AGPL*", "MPL*"}.issubset(tokens))

    def test_h05_live_installer_discloses_secure_boot_rights(self) -> None:
        installer = RECIPES / "duduclaw-os-installer/files/duduclaw-os-install.sh"
        text = installer.read_text(encoding="utf-8")
        self.assertIn("Secure Boot", text)
        self.assertIn("Setup Mode", text)
        self.assertIn("/usr/share/licenses/duduclaw-os/secure-boot-installation-info.md", text)
        # Disclose that auto-enrollment applies only to images carrying Secure Boot keys.
        self.assertIn("\u672a\u7c3d\u7ae0\uff0f\u7121\u91d1\u9470\u958b\u767c\u6620\u50cf\u4e0d\u89f8\u767c\u81ea\u52d5\u767b\u9304", text)
        self.assertIn('if [ "${DUDUCLAW_INSTALL_YES:-0}" != "1" ]; then', text)

    def test_m04_privacy_endpoints_and_uncut_sans_alignment(self) -> None:
        privacy = (REPO_ROOT / "website/privacy.html").read_text(encoding="utf-8")
        for token in ("api.duduclaw.dudustudio.monster", "Flathub", "GitHub Releases"):
            self.assertIn(token, privacy, f"website/privacy.html missing {token}")

        for readme_name in ("README.md", "README.zh-TW.md"):
            text = (REPO_ROOT / readme_name).read_text(encoding="utf-8")
            self.assertIn("Uncut Sans", text, f"{readme_name} missing Uncut Sans")
            self.assertNotIn("Nunito Sans", text, f"{readme_name} still mentions Nunito Sans")

        for font_dir in (
            REPO_ROOT / "website/assets/fonts",
            REPO_ROOT / "docs-site/src/assets/fonts",
        ):
            leftovers = list(font_dir.glob("nunito-sans-*.woff2"))
            self.assertEqual(leftovers, [], f"unused Nunito Sans font files left in {font_dir}: {leftovers}")
            self.assertTrue((font_dir / "UncutSans-Variable.woff2").is_file())
            self.assertTrue((font_dir / "UncutSans-LICENSE.txt").is_file())
            self.assertTrue((font_dir / "OFL.txt").is_file())
        self.assertTrue((REPO_ROOT / "docs-site/public/fonts/OFL.txt").is_file())
        self.assertTrue((REPO_ROOT / "docs-site/public/fonts/UncutSans-LICENSE.txt").is_file())


class CopyleftSevenRecipesTests(unittest.TestCase):
    """Regression coverage for the 7 r4 archiver snapshot cases (allarch, glibc-locale, systemd-serialgetty)."""

    def test_target_arches_csv_includes_allarch_vendor_linux_and_excludes_native(self) -> None:
        release_sh = (REPO_ROOT / "scripts/release-os.sh").read_text(encoding="utf-8")
        meta_fn = re.search(
            r"^metadata_value\(\)\s*\{.*?\n\}",
            release_sh,
            re.MULTILINE | re.DOTALL,
        )
        arches_fn = re.search(
            r"^target_arches_csv_from_metadata\(\)\s*\{.*?\n\}",
            release_sh,
            re.MULTILINE | re.DOTALL,
        )
        self.assertIsNotNone(meta_fn)
        self.assertIsNotNone(arches_fn)
        assert meta_fn is not None and arches_fn is not None

        for target_os, expected_extra in (("linux", "allarch-poky-linux"), ("linux-gnu", "allarch-poky-linux-gnu")):
            script = (
                "set -euo pipefail\n"
                f"{meta_fn.group(0)}\n"
                f"{arches_fn.group(0)}\n"
                "meta=$'TARGET_SYS=\"x86_64-poky-linux\"\\n"
                "TUNE_PKGARCH=\"core2-64\"\\n"
                "MACHINE_ARCH=\"duduclaw_qemux86_64\"\\n"
                f"TARGET_OS=\"{target_os}\"\\n"
                "TARGET_VENDOR=\"-poky\"'\n"
                'target_arches_csv_from_metadata "$meta"\n'
            )
            res = subprocess.run(["bash", "-c", script], capture_output=True, text=True, check=True)
            arches = {tok.strip() for tok in res.stdout.strip().split(",") if tok.strip()}
            self.assertIn("x86_64-poky-linux", arches)
            self.assertIn("allarch", arches)
            self.assertIn("allarch-poky-linux", arches)
            self.assertIn(expected_extra, arches)
            self.assertNotIn("x86_64-linux", arches)

    def test_systemd_serialgetty_bbappend_archives_recipe_for_empty_src_uri(self) -> None:
        bbappend = LAYER / "recipes-core/systemd/systemd-serialgetty.bbappend"
        self.assertTrue(bbappend.is_file(), f"missing {bbappend}")
        text = bbappend.read_text(encoding="utf-8")
        self.assertIn('DUDUCLAW_SERIALGETTY_BBAPPEND := "${THISDIR}/systemd-serialgetty.bbappend"', text)
        self.assertIn('do_ar_patched[file-checksums] += "${FILE}:True ${DUDUCLAW_SERIALGETTY_BBAPPEND}:True"', text)
        self.assertNotIn("BBINCLUDED", text)

        prepend_src = extract_bb_python_func(text, "do_ar_patched:prepend")
        append_src = extract_bb_python_func(text, "do_ar_patched:append")

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_bb = root / "meta/recipes-core/systemd/systemd-serialgetty.bb"
            fake_bb.parent.mkdir(parents=True)
            fake_bb.write_text('LICENSE = "GPL-2.0-or-later"\n', encoding="utf-8")
            orig_outdir = root / "archiver-sources/x86_64-poky-linux/systemd-serialgetty-1.0-r0"

            d = MockData(
                {
                    "ARCHIVER_OUTDIR": str(orig_outdir),
                    "PF": "systemd-serialgetty-1.0-r0",
                    "PN": "systemd-serialgetty",
                    "SRC_URI": "",
                    "FILE": str(fake_bb),
                    "DUDUCLAW_SERIALGETTY_BBAPPEND": str(bbappend),
                },
                flags={
                    ("ARCHIVER_MODE", "src"): "patched",
                    ("ARCHIVER_MODE", "compression"): "xz",
                },
            )
            env = {"d": d, "bb": MockBB()}
            run_bb_python_func(prepend_src, "do_ar_patched:prepend", env)
            d.setVar("ARCHIVER_OUTDIR", str(root / "mutated-workdir-outdir"))
            run_bb_python_func(append_src, "do_ar_patched:append", env)

            tarball = orig_outdir / "systemd-serialgetty-1.0-r0-patched.tar.xz"
            self.assertTrue(tarball.is_file() and tarball.stat().st_size > 0)
            with tarfile.open(tarball, "r:xz") as tf:
                members = {m.name: m for m in tf.getmembers()}
            self.assertEqual(
                set(members.keys()),
                {
                    "systemd-serialgetty-1.0-r0/systemd-serialgetty.bb",
                    "systemd-serialgetty-1.0-r0/bbappends/systemd-serialgetty.bbappend",
                },
            )
            for member in members.values():
                self.assertEqual((member.uid, member.gid, member.uname, member.gname), (0, 0, "root", "root"))

            # Non-empty SRC_URI must be a no-op (let OE-core's create_tarball handle it).
            other_outdir = root / "nonempty-src-uri"
            d_nonempty = MockData(
                {
                    "ARCHIVER_OUTDIR": str(other_outdir),
                    "PF": "systemd-serialgetty-1.0-r0",
                    "PN": "systemd-serialgetty",
                    "SRC_URI": "file://serial-getty@.service",
                    "FILE": str(fake_bb),
                },
                flags={("ARCHIVER_MODE", "src"): "patched"},
            )
            env_nonempty = {"d": d_nonempty, "bb": MockBB()}
            run_bb_python_func(prepend_src, "do_ar_patched:prepend", env_nonempty)
            run_bb_python_func(append_src, "do_ar_patched:append", env_nonempty)
            self.assertFalse(other_outdir.exists())

            # Missing _DUDUCLAW_AR_OUTDIR capture must fail closed.
            d_missing_outdir = MockData(
                {
                    "PF": "systemd-serialgetty-1.0-r0",
                    "PN": "systemd-serialgetty",
                    "SRC_URI": "",
                    "FILE": str(fake_bb),
                },
                flags={("ARCHIVER_MODE", "src"): "patched"},
            )
            with self.assertRaisesRegex(RuntimeError, "_DUDUCLAW_AR_OUTDIR was not captured"):
                run_bb_python_func(append_src, "do_ar_patched:append", {"d": d_missing_outdir, "bb": MockBB()})

    def test_all_seven_r4_recipes_capture_verify_package_and_negative_gates(self) -> None:
        release_sh = (REPO_ROOT / "scripts/release-os.sh").read_text(encoding="utf-8")
        capture_py = COPYLEFT_CAPTURE.read_text(encoding="utf-8")
        verify_py = extract_heredoc_in_shell_func(release_sh, "verify_existing_copyleft_source_snapshot")
        package_py = extract_heredoc_in_shell_func(release_sh, "package_same_batch_copyleft_sources")

        bbappend = LAYER / "recipes-core/systemd/systemd-serialgetty.bbappend"
        bbappend_text = bbappend.read_text(encoding="utf-8")
        prepend_src = extract_bb_python_func(bbappend_text, "do_ar_patched:prepend")
        append_src = extract_bb_python_func(bbappend_text, "do_ar_patched:append")

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            image_path = root / "duduclaw-image-appliance-20261225.wic"
            image_path.write_bytes(b"synthetic-r4-appliance-wic")

            lic_blocks = [
                ("adwaita-icon-theme", "49.0", "adwaita-icon-theme", "LGPL-3.0-only | CC-BY-SA-3.0"),
                ("ca-certificates", "20260601", "ca-certificates", "GPL-2.0-or-later & MPL-2.0"),
                ("libc6", "2.43+git", "glibc", "GPL-2.0-only & LGPL-2.1-or-later"),
                ("glibc-gconv-utf-16", "2.43+git", "glibc-locale", "GPL-2.0-only & LGPL-2.1-or-later"),
                ("hicolor-icon-theme", "0.18", "hicolor-icon-theme", "GPL-2.0-only"),
                ("iso-codes", "4.20.1", "iso-codes", "LGPL-2.1-or-later"),
                ("netbase", "6.5", "netbase", "GPL-2.0-only"),
                ("systemd-serialgetty", "1.0", "systemd-serialgetty", "GPL-2.0-or-later"),
                ("libgcc1", "15.3.0", "libgcc", "GPL-3.0-with-GCC-exception"),
            ]
            lic_path = root / "license.manifest"
            lic_path.write_text(
                "\n".join(
                    f"PACKAGE NAME: {pkg}\nPACKAGE VERSION: {ver}\nRECIPE NAME: {rname}\nLICENSE: {lic}\n"
                    for pkg, ver, rname, lic in lic_blocks
                ),
                encoding="utf-8",
            )

            pkgdata = root / "pkgdata"
            rt = pkgdata / "runtime"
            rt.mkdir(parents=True)
            pkgdata_rows = {
                "adwaita-icon-theme": "PN: adwaita-icon-theme\nPV: 49.0\nPR: r0\n",
                "ca-certificates": "PN: ca-certificates\nPV: 20260601\nPR: r0\n",
                "libc6": "PN: glibc\nPV: 2.43+git\nPR: r1\n",
                "glibc-gconv-utf-16": "PN: glibc-locale\nPV: 2.43+git\nPR: r0\n",
                "hicolor-icon-theme": "PN: hicolor-icon-theme\nPV: 0.18\nPR: r0\n",
                "iso-codes": "PN: iso-codes\nPV: 4.20.1\nPR: r0\n",
                "netbase": "PN: netbase\nPE: 1\nPV: 6.5\nPR: r0\n",
                "systemd-serialgetty": "PN: systemd-serialgetty\nPV: 1.0\nPR: r0\n",
                "libgcc1": "PN: libgcc\nPV: 15.3.0\nPR: r0\n",
            }
            for pname, content in pkgdata_rows.items():
                (rt / pname).write_text(content, encoding="utf-8")

            src_dir = root / "sources"
            target_arch_dir = src_dir / "x86_64-poky-linux"
            allarch_vendor_dir = src_dir / "allarch-poky-linux"
            for pf in (
                "adwaita-icon-theme-49.0-r0",
                "ca-certificates-20260601-r0",
                "hicolor-icon-theme-0.18-r0",
                "iso-codes-4.20.1-r0",
                "netbase-1_6.5-r0",
            ):
                pdir = allarch_vendor_dir / pf
                pdir.mkdir(parents=True)
                (pdir / f"{pf}-patched.tar.xz").write_bytes(f"src:{pf}".encode("utf-8"))

            glibc_pf = target_arch_dir / "glibc-2.43+git-r1"
            glibc_pf.mkdir(parents=True)
            (glibc_pf / "glibc-2.43+git-r1-patched.tar.xz").write_bytes(b"src:glibc-2.43+git-r1")

            gcc_src_pf = src_dir / "allarch/gcc-source-15.3.0-15.3.0-r0"
            gcc_src_pf.mkdir(parents=True)
            (gcc_src_pf / "gcc-source-15.3.0-15.3.0-r0-patched.tar.xz").write_bytes(b"src:gcc-source-15.3.0")

            # Generate systemd-serialgetty-1.0-r0-patched.tar.xz using the real bbappend logic.
            fake_sg_bb = root / "systemd-serialgetty.bb"
            fake_sg_bb.write_text('LICENSE = "GPL-2.0-or-later"\n', encoding="utf-8")
            sg_outdir = target_arch_dir / "systemd-serialgetty-1.0-r0"
            d_sg = MockData(
                {
                    "ARCHIVER_OUTDIR": str(sg_outdir),
                    "PF": "systemd-serialgetty-1.0-r0",
                    "PN": "systemd-serialgetty",
                    "SRC_URI": "",
                    "FILE": str(fake_sg_bb),
                    "DUDUCLAW_SERIALGETTY_BBAPPEND": str(bbappend),
                },
                flags={
                    ("ARCHIVER_MODE", "src"): "patched",
                    ("ARCHIVER_MODE", "compression"): "xz",
                },
            )
            env_sg = {"d": d_sg, "bb": MockBB()}
            run_bb_python_func(prepend_src, "do_ar_patched:prepend", env_sg)
            run_bb_python_func(append_src, "do_ar_patched:append", env_sg)

            allowed_csv = "x86_64-poky-linux,core2-64,duduclaw_qemux86_64,core2-64-poky-linux,duduclaw_qemux86_64-poky-linux,allarch,allarch-poky-linux,all-poky-linux"
            snapshot_path = root / "duduclaw-image-appliance-20261225.copyleft-snapshot.json"

            # Positive: capture succeeds for all 9 recipes (7 r4 + glibc + libgcc), deduplicating glibc+glibc-locale to 8 files.
            res_ok = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(pkgdata),
                    allowed_csv, str(snapshot_path),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("RECIPE_COUNT=9", res_ok.stdout)
            self.assertIn("FILE_COUNT=8", res_ok.stdout)

            snap = json.loads(snapshot_path.read_text(encoding="utf-8"))
            by_recipe = {e["recipe_name"]: e for e in snap["recipes"]}
            self.assertEqual(by_recipe["glibc-locale"]["mode"], "glibc-shared-patched")
            self.assertEqual(by_recipe["glibc-locale"]["pr"], "r1")
            self.assertEqual(by_recipe["glibc-locale"]["source_recipe"], "glibc")
            self.assertEqual(by_recipe["glibc-locale"]["source_pv"], "2.43+git")
            self.assertEqual(by_recipe["glibc-locale"]["source_pr"], "r1")
            self.assertEqual(by_recipe["glibc-locale"]["source_pf"], "glibc-2.43+git-r1")
            self.assertEqual(by_recipe["libgcc"]["mode"], "gcc-shared-patched")
            self.assertEqual(by_recipe["libgcc"]["source_recipe"], "gcc-source-15.3.0")
            self.assertEqual(by_recipe["libgcc"]["source_pv"], "15.3.0")
            self.assertEqual(by_recipe["libgcc"]["source_pr"], "r0")
            self.assertEqual(by_recipe["libgcc"]["source_pf"], "gcc-source-15.3.0-15.3.0-r0")
            self.assertEqual(
                by_recipe["libgcc"]["rel_path"],
                "allarch/gcc-source-15.3.0-15.3.0-r0/gcc-source-15.3.0-15.3.0-r0-patched.tar.xz",
            )
            self.assertEqual(
                by_recipe["glibc-locale"]["rel_path"],
                "x86_64-poky-linux/glibc-2.43+git-r1/glibc-2.43+git-r1-patched.tar.xz",
            )
            self.assertEqual(
                by_recipe["netbase"]["rel_path"],
                "allarch-poky-linux/netbase-1_6.5-r0/netbase-1_6.5-r0-patched.tar.xz",
            )
            self.assertEqual(
                by_recipe["systemd-serialgetty"]["rel_path"],
                "x86_64-poky-linux/systemd-serialgetty-1.0-r0/systemd-serialgetty-1.0-r0-patched.tar.xz",
            )

            # Positive: verify_existing AND capture reuse succeed on the generated snapshot (incl. libgcc).
            res_verify = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(snapshot_path),
                    allowed_csv,
                ],
                input=verify_py,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("VERIFIED_SNAPSHOT=", res_verify.stdout)

            res_reuse = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(pkgdata),
                    allowed_csv, str(snapshot_path),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("RECIPE_COUNT=9", res_reuse.stdout)
            self.assertIn("FILE_COUNT=8", res_reuse.stdout)

            # Positive: package_same_batch succeeds when zstd is installed.
            stage_dir = root / "stage"
            stage_dir.mkdir()
            if shutil.which("zstd") is not None:
                res_pkg = subprocess.run(
                    [
                        "python3", "-",
                        str(src_dir), str(stage_dir), "duduclaw-os-test-v1.0.0", "1932735283",
                        allowed_csv,
                        str(snapshot_path), str(image_path), str(lic_path),
                    ],
                    input=package_py,
                    capture_output=True,
                    text=True,
                    check=True,
                )
                self.assertIn("RECIPE_COUNT=9", res_pkg.stdout)
                self.assertIn("FILE_COUNT=8", res_pkg.stdout)
                self.assertIn("ARCHIVE=duduclaw-os-test-v1.0.0.copyleft-sources.tar.zst", res_pkg.stdout)
                inv_text = (stage_dir / "duduclaw-os-test-v1.0.0.copyleft-sources.txt").read_text(encoding="utf-8")
                self.assertIn("glibc-locale@2.43+git-r1  mode=glibc-shared-patched", inv_text)
                self.assertIn("libgcc@15.3.0-r0  mode=gcc-shared-patched", inv_text)
                self.assertIn("systemd-serialgetty@1.0-r0  mode=patched", inv_text)

            def assert_all_three_reject(tampered_snap: dict, expected_err: str, label: str) -> None:
                bad_path = root / f"bad-{label}.copyleft-snapshot.json"
                bad_path.write_text(json.dumps(tampered_snap), encoding="utf-8")
                for script_name, script_src, argv in (
                    (
                        "verify_existing",
                        verify_py,
                        [str(image_path), "duduclaw-image-appliance-20261225", str(lic_path), str(src_dir), str(bad_path), allowed_csv],
                    ),
                    (
                        "capture_reuse",
                        capture_py,
                        [str(image_path), "duduclaw-image-appliance-20261225", str(lic_path), str(src_dir), str(pkgdata), allowed_csv, str(bad_path)],
                    ),
                    (
                        "package_same_batch",
                        package_py,
                        [str(src_dir), str(stage_dir), f"duduclaw-os-{label}-v1.0.0", "1932735283", allowed_csv, str(bad_path), str(image_path), str(lic_path)],
                    ),
                ):
                    res_neg = subprocess.run(["python3", "-"] + argv, input=script_src, capture_output=True, text=True)
                    self.assertNotEqual(res_neg.returncode, 0, f"{script_name} must reject {label}")
                    self.assertIn(expected_err, res_neg.stderr, f"{script_name} stderr for {label}: {res_neg.stderr}")

            # Negative 1a: non-glibc recipe claiming mode=glibc-shared-patched must fail across all 3 paths.
            bad_snap_non_glibc = json.loads(json.dumps(snap))
            for e in bad_snap_non_glibc["recipes"]:
                if e["recipe_name"] == "netbase":
                    e["mode"] = "glibc-shared-patched"
            assert_all_three_reject(bad_snap_non_glibc, "glibc-shared-patched", "non-glibc-mode")

            # Negative 1b: glibc-shared-patched pointing into native arch (x86_64-linux) must fail across all 3 paths.
            native_glibc_dir = src_dir / "x86_64-linux/glibc-2.43+git-r1"
            native_glibc_dir.mkdir(parents=True)
            native_glibc_tar = native_glibc_dir / "glibc-2.43+git-r1-patched.tar.xz"
            native_glibc_tar.write_bytes(b"native-glibc-do-not-accept")
            bad_snap_native_arch = json.loads(json.dumps(snap))
            for e in bad_snap_native_arch["recipes"]:
                if e["recipe_name"] == "glibc-locale":
                    e["source_dir"] = "x86_64-linux/glibc-2.43+git-r1"
                    e["rel_path"] = "x86_64-linux/glibc-2.43+git-r1/glibc-2.43+git-r1-patched.tar.xz"
                    e["size"] = native_glibc_tar.stat().st_size
                    e["sha256"] = sha256_file(native_glibc_tar)
            assert_all_three_reject(bad_snap_native_arch, "disallowed arch 'x86_64-linux'", "glibc-native-arch")

            # Negative 1c: glibc-shared-patched with wrong source_pv (2.42 vs 2.43+git) must fail across all 3 paths.
            stale_pv_dir = target_arch_dir / "glibc-2.42-r1"
            stale_pv_dir.mkdir(parents=True)
            stale_pv_tar = stale_pv_dir / "glibc-2.42-r1-patched.tar.xz"
            stale_pv_tar.write_bytes(b"stale-glibc-2.42")
            bad_snap_wrong_pv = json.loads(json.dumps(snap))
            for e in bad_snap_wrong_pv["recipes"]:
                if e["recipe_name"] == "glibc-locale":
                    e["source_pv"] = "2.42"
                    e["source_pf"] = "glibc-2.42-r1"
                    e["source_dir"] = "x86_64-poky-linux/glibc-2.42-r1"
                    e["rel_path"] = "x86_64-poky-linux/glibc-2.42-r1/glibc-2.42-r1-patched.tar.xz"
                    e["size"] = stale_pv_tar.stat().st_size
                    e["sha256"] = sha256_file(stale_pv_tar)
            assert_all_three_reject(bad_snap_wrong_pv, "glibc-shared-patched", "glibc-wrong-pv")

            # Negative 1d: glibc-shared-patched with stale source_pr (r0 disagreeing with same-batch glibc r1) must fail across all 3 paths.
            stale_pr_dir = target_arch_dir / "glibc-2.43+git-r0"
            stale_pr_dir.mkdir(parents=True)
            stale_pr_tar = stale_pr_dir / "glibc-2.43+git-r0-patched.tar.xz"
            stale_pr_tar.write_bytes(b"stale-glibc-r0")
            bad_snap_wrong_pr = json.loads(json.dumps(snap))
            for e in bad_snap_wrong_pr["recipes"]:
                if e["recipe_name"] == "glibc-locale":
                    e["pr"] = "r0"
                    e["source_pr"] = "r0"
                    e["source_pf"] = "glibc-2.43+git-r0"
                    e["source_dir"] = "x86_64-poky-linux/glibc-2.43+git-r0"
                    e["rel_path"] = "x86_64-poky-linux/glibc-2.43+git-r0/glibc-2.43+git-r0-patched.tar.xz"
                    e["size"] = stale_pr_tar.stat().st_size
                    e["sha256"] = sha256_file(stale_pr_tar)
            assert_all_three_reject(bad_snap_wrong_pr, "disagrees with same-batch glibc entry", "glibc-stale-pr")
            shutil.rmtree(stale_pv_dir)
            shutil.rmtree(stale_pr_dir)

            # Negative 1e: symlinked source archive must be rejected across initial capture AND all 3 verification paths.
            outside_file = root / "outside-secret.tar.xz"
            outside_file.write_bytes(b"outside-tree-payload")
            netbase_tar = allarch_vendor_dir / "netbase-1_6.5-r0/netbase-1_6.5-r0-patched.tar.xz"
            netbase_orig_bytes = netbase_tar.read_bytes()
            netbase_tar.unlink()
            netbase_tar.symlink_to(outside_file)
            try:
                res_sym_cap = subprocess.run(
                    [
                        "python3", "-",
                        str(image_path), "duduclaw-image-appliance-20261225",
                        str(lic_path), str(src_dir), str(pkgdata),
                        allowed_csv, str(root / "sym-capture.copyleft-snapshot.json"),
                    ],
                    input=capture_py,
                    capture_output=True,
                    text=True,
                )
                self.assertNotEqual(res_sym_cap.returncode, 0)
                self.assertIn("symlink forbidden", res_sym_cap.stderr)
                assert_all_three_reject(snap, "symlink forbidden", "symlink-archive")
            finally:
                netbase_tar.unlink()
                netbase_tar.write_bytes(netbase_orig_bytes)

            # Negative 1f: symlinked pf_dir must be rejected during initial capture.
            outside_dir = root / "outside-iso-codes"
            outside_dir.mkdir()
            (outside_dir / "iso-codes-4.20.1-r0-patched.tar.xz").write_bytes(b"outside-iso")
            iso_dir = allarch_vendor_dir / "iso-codes-4.20.1-r0"
            iso_orig_bytes = (iso_dir / "iso-codes-4.20.1-r0-patched.tar.xz").read_bytes()
            shutil.rmtree(iso_dir)
            iso_dir.symlink_to(outside_dir)
            try:
                res_sym_dir = subprocess.run(
                    [
                        "python3", "-",
                        str(image_path), "duduclaw-image-appliance-20261225",
                        str(lic_path), str(src_dir), str(pkgdata),
                        allowed_csv, str(root / "sym-dir.copyleft-snapshot.json"),
                    ],
                    input=capture_py,
                    capture_output=True,
                    text=True,
                )
                self.assertNotEqual(res_sym_dir.returncode, 0)
                self.assertIn("symlink forbidden", res_sym_dir.stderr)
            finally:
                iso_dir.unlink()
                iso_dir.mkdir()
                (iso_dir / "iso-codes-4.20.1-r0-patched.tar.xz").write_bytes(iso_orig_bytes)

            # Negative 1g: regular patched entry pointing at wrong PF (wrong recipe/PV/PR) must fail across all 3 paths.
            hicolor_tar = allarch_vendor_dir / "hicolor-icon-theme-0.18-r0/hicolor-icon-theme-0.18-r0-patched.tar.xz"
            bad_snap_wrong_pf = json.loads(json.dumps(snap))
            for e in bad_snap_wrong_pf["recipes"]:
                if e["recipe_name"] == "iso-codes":
                    e["source_dir"] = "allarch-poky-linux/hicolor-icon-theme-0.18-r0"
                    e["rel_path"] = "allarch-poky-linux/hicolor-icon-theme-0.18-r0/hicolor-icon-theme-0.18-r0-patched.tar.xz"
                    e["size"] = hicolor_tar.stat().st_size
                    e["sha256"] = sha256_file(hicolor_tar)
            assert_all_three_reject(bad_snap_wrong_pf, "invalid patched entry PF/filename", "patched-wrong-pf")

            # Negative 1h: regular patched entry pointing at -original.tar.xz must fail across all 3 paths.
            orig_tar = allarch_vendor_dir / "hicolor-icon-theme-0.18-r0/hicolor-icon-theme-0.18-r0-original.tar.xz"
            orig_tar.write_bytes(b"forbidden-original-archive")
            try:
                bad_snap_orig = json.loads(json.dumps(snap))
                for e in bad_snap_orig["recipes"]:
                    if e["recipe_name"] == "hicolor-icon-theme":
                        e["rel_path"] = "allarch-poky-linux/hicolor-icon-theme-0.18-r0/hicolor-icon-theme-0.18-r0-original.tar.xz"
                        e["size"] = orig_tar.stat().st_size
                        e["sha256"] = sha256_file(orig_tar)
                assert_all_three_reject(bad_snap_orig, "forbidden -original source archive", "patched-original-tarball")
            finally:
                orig_tar.unlink(missing_ok=True)

            # Negative 1i: regular patched entry pointing into native arch (x86_64-linux) must fail across all 3 paths.
            native_nb_dir = src_dir / "x86_64-linux/netbase-1_6.5-r0"
            native_nb_dir.mkdir(parents=True)
            native_nb_tar = native_nb_dir / "netbase-1_6.5-r0-patched.tar.xz"
            native_nb_tar.write_bytes(b"native-netbase")
            bad_snap_nb_native = json.loads(json.dumps(snap))
            for e in bad_snap_nb_native["recipes"]:
                if e["recipe_name"] == "netbase":
                    e["source_dir"] = "x86_64-linux/netbase-1_6.5-r0"
                    e["rel_path"] = "x86_64-linux/netbase-1_6.5-r0/netbase-1_6.5-r0-patched.tar.xz"
                    e["size"] = native_nb_tar.stat().st_size
                    e["sha256"] = sha256_file(native_nb_tar)
            assert_all_three_reject(bad_snap_nb_native, "disallowed arch 'x86_64-linux'", "patched-native-arch")

            # Negative 1j: non-GCC recipe claiming mode=gcc-shared-patched must fail across all 3 paths.
            gcc_tar = gcc_src_pf / "gcc-source-15.3.0-15.3.0-r0-patched.tar.xz"
            bad_snap_non_gcc = json.loads(json.dumps(snap))
            for e in bad_snap_non_gcc["recipes"]:
                if e["recipe_name"] == "netbase":
                    e["mode"] = "gcc-shared-patched"
                    e["source_recipe"] = "gcc-source-6.5"
                    e["source_pv"] = "6.5"
                    e["source_pr"] = "r0"
                    e["source_pf"] = "gcc-source-15.3.0-15.3.0-r0"
                    e["source_dir"] = "allarch/gcc-source-15.3.0-15.3.0-r0"
                    e["rel_path"] = "allarch/gcc-source-15.3.0-15.3.0-r0/gcc-source-15.3.0-15.3.0-r0-patched.tar.xz"
                    e["size"] = gcc_tar.stat().st_size
                    e["sha256"] = sha256_file(gcc_tar)
            assert_all_three_reject(bad_snap_non_gcc, "gcc-shared-patched", "non-gcc-shared-mode")

            # Negative 2: unknown missing GPL recipe must still fail closed.
            lic_unknown = root / "license-unknown.manifest"
            lic_unknown.write_text(
                lic_path.read_text(encoding="utf-8")
                + "\nPACKAGE NAME: mystery-gpl\nPACKAGE VERSION: 1.0\nRECIPE NAME: mystery-gpl\nLICENSE: GPL-3.0-only\n",
                encoding="utf-8",
            )
            (rt / "mystery-gpl").write_text("PN: mystery-gpl\nPV: 1.0\nPR: r0\n", encoding="utf-8")
            res_unknown = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_unknown), str(src_dir), str(pkgdata),
                    allowed_csv, str(root / "unknown.copyleft-snapshot.json"),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_unknown.returncode, 0)
            self.assertIn("no matching deploy/sources directory 'mystery-gpl-1.0-r0'", res_unknown.stderr)

            # Negative 3: archive placed only in native arch dir (x86_64-linux) must NOT be accepted.
            native_dir = src_dir / "x86_64-linux/mystery-gpl-1.0-r0"
            native_dir.mkdir(parents=True)
            (native_dir / "mystery-gpl-1.0-r0-patched.tar.xz").write_bytes(b"native-only-do-not-pick")
            res_native = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_unknown), str(src_dir), str(pkgdata),
                    allowed_csv, str(root / "native.copyleft-snapshot.json"),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_native.returncode, 0)
            self.assertIn("no matching deploy/sources directory 'mystery-gpl-1.0-r0'", res_native.stderr)

            # Negative 4: glibc-locale with missing glibc -patched tarball (only -original present) must fail closed.
            (glibc_pf / "glibc-2.43+git-r1-patched.tar.xz").unlink()
            (glibc_pf / "glibc-2.43+git-r1-original.tar.xz").write_bytes(b"original-forbidden")
            res_no_patched = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(pkgdata),
                    allowed_csv, str(root / "no-glibc-patched.copyleft-snapshot.json"),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_no_patched.returncode, 0)
            self.assertIn("missing required -patched.tar.*", res_no_patched.stderr)

            # Negative 5: glibc-locale when glibc deploy/sources has wrong PR (r0 vs pkgdata r1) must fail closed.
            shutil.rmtree(glibc_pf)
            wrong_glibc_pf = target_arch_dir / "glibc-2.43+git-r0"
            wrong_glibc_pf.mkdir(parents=True)
            (wrong_glibc_pf / "glibc-2.43+git-r0-patched.tar.xz").write_bytes(b"stale-pr-r0")
            res_wrong_pr = subprocess.run(
                [
                    "python3", "-",
                    str(image_path), "duduclaw-image-appliance-20261225",
                    str(lic_path), str(src_dir), str(pkgdata),
                    allowed_csv, str(root / "wrong-glibc-pr.copyleft-snapshot.json"),
                ],
                input=capture_py,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res_wrong_pr.returncode, 0)
            self.assertIn("glibc PR mismatch for glibc-locale", res_wrong_pr.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
