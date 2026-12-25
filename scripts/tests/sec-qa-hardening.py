#!/usr/bin/env python3
"""Deterministic regression tests for v1.0.0 GA security/QA hardening (H-01..H-05)."""

import base64
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import stat
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
LAYER = ROOT / "meta-duduclaw"
RECIPES = LAYER / "recipes-duduclaw"
DATA_OPEN_DIR = RECIPES / "duduclaw-data-open" / "files"
FIRSTBOOT_DIR = RECIPES / "duduclaw-firstboot" / "files"
RESCUE_DIR = RECIPES / "duduclaw-rescue" / "files"
SPAWND_SRC = RECIPES / "duduclaw-spawnd" / "files" / "duduclaw-spawnd-src"


def make_executable(path: Path, content: str) -> Path:
    path.write_text(content)
    path.chmod(0o755)
    return path


class TestH01RecoveryKeyAndFactoryReset(unittest.TestCase):
    def test_recovery_key_cli_consume_and_shred(self):
        script = DATA_OPEN_DIR / "duduclaw-data-open.sh"
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            sysdir = tmp_path / "system"
            sysdir.mkdir(mode=0o700)
            pending = sysdir / "recovery-key.pending"
            meta = sysdir / "recovery-key.meta"
            secret = "aaaa-bbbb-cccc-dddd-eeee-ffff-1111-2222\n"
            pending.write_text(secret)
            pending.chmod(0o600)
            meta.write_text("created_epoch=1700000000\nboot_count=1\n")
            meta.chmod(0o600)

            env = os.environ.copy()
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "sync", "#!/bin/sh\nexit 0\n")
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            env["DUDUCLAW_RECOVERY_KEY_DIR"] = str(sysdir)
            env["DUDUCLAW_ALLOW_NONROOT_TEST"] = "1"

            status = subprocess.run(
                ["bash", str(script), "recovery-key-status"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(
                json.loads(status.stdout),
                {"state": "pending", "backup_status": "pending-backup", "legacy_adopted": False},
            )

            preview = subprocess.run(
                ["bash", str(script), "consume-recovery-key"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(preview.stdout, secret)
            self.assertTrue(pending.exists(), "key must remain until --confirm-backed-up")

            consumed = subprocess.run(
                ["bash", str(script), "consume-recovery-key", "--confirm-backed-up"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(consumed.stdout, secret)
            self.assertFalse(pending.exists(), "recovery-key.pending must be wiped after confirmation")
            self.assertFalse(meta.exists(), "recovery-key.meta must be removed after confirmation")

            receipt = (sysdir / "recovery-key.consumed").read_text()
            self.assertIn("status=consumed", receipt)
            self.assertIn(f"sha256={hashlib.sha256(secret.encode()).hexdigest()}", receipt)
            self.assertNotIn(secret.strip(), receipt)

            status_after = subprocess.run(
                ["bash", str(script), "recovery-key-status"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(json.loads(status_after.stdout), {"state": "consumed"})

            # Also verify dedicated duduclaw-recovery-key CLI (--status / --show / --ack).
            cli = DATA_OPEN_DIR / "duduclaw-recovery-key"
            (sysdir / "recovery-key.consumed").unlink()
            pending.write_text(secret)
            pending.chmod(0o600)
            meta.write_text("created_epoch=1700000000\nboot_count=1\nlegacy_adopted=0\nbackup_status=pending-backup\n")
            meta.chmod(0o600)
            env["DUDUCLAW_DATA_OPEN_SCRIPT"] = str(script)

            cli_status = subprocess.run(
                ["bash", str(cli), "--status"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(
                json.loads(cli_status.stdout),
                {"state": "pending", "backup_status": "pending-backup", "legacy_adopted": False},
            )
            cli_show = subprocess.run(
                ["bash", str(cli), "--show"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(cli_show.stdout, secret)
            self.assertTrue(pending.exists(), "--show must be non-destructive")

            cli_ack = subprocess.run(
                ["bash", str(cli), "--ack"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(cli_ack.stdout, secret)
            self.assertFalse(pending.exists(), "--ack must shred recovery-key.pending")
            self.assertFalse(meta.exists())
            cli_status_after = subprocess.run(
                ["bash", str(cli), "--status"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(json.loads(cli_status_after.stdout), {"state": "consumed"})

            bb_data_open = (RECIPES / "duduclaw-data-open" / "duduclaw-data-open.bb").read_text()
            self.assertIn("file://duduclaw-recovery-key", bb_data_open)
            self.assertIn("${sbindir}/duduclaw-recovery-key", bb_data_open)

    def test_recovery_key_lifecycle_preserves_legacy_and_overdue_until_explicit_confirmation(self):
        script = DATA_OPEN_DIR / "duduclaw-data-open.sh"
        script_text = script.read_text()
        lib_text = re.sub(r'^main "\$@"$', "", script_text, flags=re.M)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            lib = tmp_path / "lib.sh"
            lib.write_text(lib_text)
            sysdir = tmp_path / "system"
            sysdir.mkdir(mode=0o700)
            pending = sysdir / "recovery-key.pending"
            meta = sysdir / "recovery-key.meta"
            consumed = sysdir / "recovery-key.consumed"
            pending.write_text("1111-2222-3333-4444\n")
            pending.chmod(0o600)
            # Legacy upgrade fixture: recovery-key.pending exists without recovery-key.meta,
            # plus residual temp files left behind by a simulated hard power loss.
            stale_key_tmp = sysdir / ".recovery-key.stale1"
            stale_meta_tmp = sysdir / ".recovery-key-meta.stale1"
            stale_key_tmp.write_text("leaked-temp-key\n")
            stale_key_tmp.chmod(0o600)
            stale_meta_tmp.write_text("created_epoch=1\n")
            stale_meta_tmp.chmod(0o600)

            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "sync", "#!/bin/sh\nexit 0\n")
            make_executable(bin_dir / "stat", """#!/bin/sh
if [ "$1" = "-c" ] && [ "$2" = "%u:%g:%a" ]; then echo "0:0:600"; exit 0; fi
if [ "$1" = "-c" ] && [ "$2" = "%s" ]; then
    if [ "$3" = "--" ]; then target="$4"; else target="$3"; fi
    wc -c < "$target" | tr -d ' '
    exit 0
fi
exec /usr/bin/stat "$@"
""")
            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            env["DUDUCLAW_RECOVERY_KEY_DIR"] = str(sysdir)
            env["DUDUCLAW_RECOVERY_KEY_MAX_BOOTS"] = "2"
            env["DUDUCLAW_RECOVERY_KEY_MAX_AGE_SECS"] = "86400"

            # Boot 1: legacy pending key without metadata must be adopted, NOT silently destroyed,
            # and power-loss residual temp files must be swept cleanly.
            subprocess.run(
                ["bash", "-c", f'source "{lib}"; enforce_recovery_key_lifecycle "{sysdir}"'],
                env=env, check=True, capture_output=True, text=True,
            )
            self.assertFalse(stale_key_tmp.exists(), "power-loss residual .recovery-key.* must be shredded on boot")
            self.assertFalse(stale_meta_tmp.exists(), "power-loss residual .recovery-key-meta.* must be removed on boot")
            self.assertTrue(pending.exists(), "legacy recovery-key.pending must never be silently destroyed")
            self.assertFalse(consumed.exists())
            meta_text = meta.read_text()
            self.assertIn("legacy_adopted=1", meta_text)
            self.assertIn("backup_status=pending-backup", meta_text)

            # Boot 2 and Boot 3 (exceeding max boots): must preserve key and record overdue status.
            for _ in (2, 3):
                subprocess.run(
                    ["bash", "-c", f'source "{lib}"; enforce_recovery_key_lifecycle "{sysdir}"'],
                    env=env, check=True, capture_output=True, text=True,
                )
            self.assertTrue(pending.exists(), "unconfirmed pending key must remain intact until admin confirmation")
            self.assertFalse(consumed.exists())
            self.assertIn("backup_status=overdue-backup-required", meta.read_text())

            status = subprocess.run(
                ["bash", str(script), "recovery-key-status"],
                env=env, capture_output=True, text=True, check=True,
            )
            self.assertEqual(
                json.loads(status.stdout),
                {"state": "pending", "backup_status": "overdue-backup-required", "legacy_adopted": True},
            )

            # Once explicit admin confirmation receipt exists, boot lifecycle finishes wiping pending key.
            consumed.write_text("status=consumed\nconsumed_epoch=1700000100\n")
            consumed.chmod(0o600)
            subprocess.run(
                ["bash", "-c", f'source "{lib}"; enforce_recovery_key_lifecycle "{sysdir}"'],
                env=env, check=True, capture_output=True, text=True,
            )
            self.assertFalse(pending.exists(), "pending key should be wiped once recovery-key.consumed exists")
            self.assertFalse(meta.exists())

    def test_factory_reset_wipes_recovery_key_and_erases_luks2_volume(self):
        reset_text = (FIRSTBOOT_DIR / "duduclaw-factory-reset.sh").read_text()

        def run_reset_sandbox(
            *,
            findmnt_out="/dev/mapper/duduclaw-data",
            findmnt_rc=0,
            lsblk_out=None,
            luks_erase_rc=0,
            wipefs_rc=0,
            mkfs_rc=0,
            wipefs_clears_luks=True,
            sentinel_dir_exists=True,
        ):
            with tempfile.TemporaryDirectory() as tmp:
                tmp_path = Path(tmp)
                data_root = tmp_path / "data"
                sysdir = data_root / "system"
                boot_dir = tmp_path / "boot"
                if sentinel_dir_exists:
                    boot_dir.mkdir(parents=True)
                sentinel_path = boot_dir / "duduclaw-factory-reset.in-progress"
                for rel in ("duduclaw", "duduclaw-kiosk", "system/spawnd", "system/windows-vm"):
                    (data_root / rel).mkdir(parents=True)
                (data_root / "duduclaw" / "secret.txt").write_text("old-owner-data")
                (sysdir / "recovery-key.pending").write_text("old-recovery-key\n")
                (sysdir / "recovery-key.meta").write_text("created_epoch=1\nboot_count=1\n")
                (sysdir / "recovery-key.consumed").write_text("status=consumed\n")
                (sysdir / "tpm-status.json").write_text('{"mode":"luks-unlocked"}\n')
                (sysdir / "tpm-hardware-boundary.json").write_text('{"mode":"plain-fail-open"}\n')
                (sysdir / "factory-reset.pending").write_text("clear_network=1\n")
                backing = tmp_path / "data-part.img"
                backing.write_bytes(b"LUKS2-HEADER-FIXTURE")
                wiped_flag = tmp_path / "wiped.flag"

                sandbox_reset = tmp_path / "factory-reset.sh"
                sandbox_text = reset_text.replace("/data", str(data_root))
                sandbox_text = sandbox_text.replace("/proc/self/mountinfo", str(tmp_path / "mountinfo"))
                sandbox_reset.write_text(sandbox_text)
                (tmp_path / "mountinfo").write_text(f"10 1 253:0 / {data_root} rw - ext4 /dev/mapper/duduclaw-data rw\n")

                ops_log = tmp_path / "ops.log"
                bin_dir = tmp_path / "bin"
                bin_dir.mkdir()
                make_executable(bin_dir / "sync", "#!/bin/sh\nexit 0\n")
                make_executable(bin_dir / "stat", """#!/bin/sh
if [ "$1" = "-c" ] && [ "$2" = "%u %a" ]; then echo "0 700"; exit 0; fi
if [ "$1" = "-c" ] && [ "$2" = "%s" ]; then
    if [ "$3" = "--" ]; then target="$4"; else target="$3"; fi
    wc -c < "$target" | tr -d ' '
    exit 0
fi
exec /usr/bin/stat "$@"
""")
                make_executable(
                    bin_dir / "findmnt",
                    f"#!/bin/sh\n[ {findmnt_rc} -eq 0 ] && echo '{findmnt_out}'\nexit {findmnt_rc}\n",
                )
                resolved_lsblk = f"{backing} part" if lsblk_out is None else lsblk_out
                make_executable(bin_dir / "lsblk", f"#!/bin/sh\necho '{resolved_lsblk}'\n")
                make_executable(
                    bin_dir / "blkid",
                    f"#!/bin/sh\nif [ -e '{wiped_flag}' ]; then exit 2; fi\necho crypto_LUKS\n",
                )
                make_executable(
                    bin_dir / "cryptsetup",
                    f"""#!/bin/sh
if [ "$1" = "luksErase" ]; then
    if [ -f "{sentinel_path}" ]; then echo "sentinel-present-before-luksErase" >> "{ops_log}"; fi
fi
echo "cryptsetup $*" >> "{ops_log}"
case "$1" in
    status) exit 1 ;;
    luksErase) exit {luks_erase_rc} ;;
    isLuks)
        if [ -e "{wiped_flag}" ]; then exit 1; fi
        exit 0
        ;;
esac
exit 0
""",
                )
                make_executable(
                    bin_dir / "wipefs",
                    f"""#!/bin/sh
echo "wipefs $*" >> "{ops_log}"
if [ {wipefs_rc} -ne 0 ]; then exit {wipefs_rc}; fi
{"touch '" + str(wiped_flag) + "'" if wipefs_clears_luks else ":"}
exit 0
""",
                )
                make_executable(
                    bin_dir / "mkfs.ext4",
                    f'#!/bin/sh\necho "mkfs.ext4 $*" >> "{ops_log}"\nexit {mkfs_rc}\n',
                )
                for cmd in ("umount", "systemctl"):
                    make_executable(
                        bin_dir / cmd,
                        f'#!/bin/sh\necho "{cmd} $*" >> "{ops_log}"\n'
                        + ('if [ "$1" = "is-enabled" ]; then exit 0; fi\n' if cmd == "systemctl" else ""),
                    )

                env = os.environ.copy()
                env["PATH"] = f"{bin_dir}:{env['PATH']}"
                env["DUDUCLAW_FACTORY_RESET_NO_REBOOT"] = "1"
                env["DUDUCLAW_FACTORY_RESET_SENTINEL"] = str(sentinel_path)
                env["DUDUCLAW_FACTORY_RESET_DATA_DEV"] = str(backing)
                res = subprocess.run(["bash", str(sandbox_reset)], env=env, capture_output=True, text=True)
                ops = ops_log.read_text().splitlines() if ops_log.exists() else []
                marker_kept = (sysdir / "factory-reset.pending").exists()
                sentinel_kept = sentinel_path.exists()
                sentinel_text = sentinel_path.read_text() if sentinel_kept else ""
                remaining = [
                    p.name for p in (
                        sysdir / "recovery-key.pending",
                        sysdir / "recovery-key.meta",
                        sysdir / "recovery-key.consumed",
                        sysdir / "tpm-status.json",
                        sysdir / "tpm-hardware-boundary.json",
                        sysdir / "factory-reset.pending",
                        data_root / "duduclaw" / "secret.txt",
                    ) if p.exists()
                ]
                return res, ops, marker_kept, sentinel_kept, sentinel_text, remaining, data_root, backing

        # Happy path: probe -> umount -> close -> sentinel -> luksErase -> wipefs -> isLuks verify -> mkfs.ext4 -> clear sentinel & marker
        res, ops, marker_kept, sentinel_kept, _, remaining, data_root, backing = run_reset_sandbox()
        self.assertEqual(res.returncode, 0, f"stdout={res.stdout}\nstderr={res.stderr}")
        self.assertFalse(marker_kept)
        self.assertFalse(sentinel_kept, "reset sentinel must be cleared after mkfs.ext4 succeeds")
        self.assertEqual(remaining, [], f"factory reset left behind {remaining}")
        expected_sequence = [
            f"umount {data_root}",
            "cryptsetup close duduclaw-data",
            "sentinel-present-before-luksErase",
            f"cryptsetup luksErase --batch-mode {backing}",
            f"wipefs --all --force {backing}",
            f"cryptsetup isLuks {backing}",
            f"mkfs.ext4 -F -L duduclaw-new {backing}",
        ]
        indices = [ops.index(step) for step in expected_sequence]
        self.assertEqual(indices, sorted(indices), f"unexpected LUKS2 erase order: {ops}")

        # Fail-closed: missing sentinel dir must abort BEFORE luksErase and preserve marker.
        res, ops, marker_kept, sentinel_kept, _, _, _, _ = run_reset_sandbox(sentinel_dir_exists=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertTrue(marker_kept, "marker must be preserved when sentinel cannot be persisted")
        self.assertFalse(any("luksErase" in line for line in ops), "luksErase must not run if sentinel write failed")

        # Fail-closed: findmnt failure must exit non-zero and preserve marker.
        res, _, marker_kept, _, _, _, _, _ = run_reset_sandbox(findmnt_out="", findmnt_rc=1)
        self.assertNotEqual(res.returncode, 0)
        self.assertTrue(marker_kept, "marker must be preserved when /data probe fails")

        # Fail-closed: LUKS backing resolution failure must exit non-zero and preserve marker.
        res, _, marker_kept, _, _, _, _, _ = run_reset_sandbox(lsblk_out="")
        self.assertNotEqual(res.returncode, 0)
        self.assertTrue(marker_kept, "marker must be preserved when LUKS backing lookup fails")

        # Fail-closed: luksErase failure must exit non-zero and preserve marker + sentinel.
        res, _, marker_kept, sentinel_kept, _, _, _, _ = run_reset_sandbox(luks_erase_rc=1)
        self.assertNotEqual(res.returncode, 0)
        self.assertTrue(marker_kept, "marker must be preserved when luksErase fails")
        self.assertTrue(sentinel_kept, "sentinel must remain on disk for resume when luksErase fails")

        # Fail-closed: residual LUKS header after wipefs must exit non-zero and preserve sentinel.
        res, _, marker_kept, sentinel_kept, _, _, _, _ = run_reset_sandbox(wipefs_clears_luks=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertTrue(marker_kept, "marker must be preserved when LUKS2 header remains after wipefs")
        self.assertTrue(sentinel_kept)

        # Resume gate tests: prevent forged ESP sentinel or ambiguous probes from wiping /data,
        # while allowing only proven post-luksErase (0 keyslots) and clean blkid-exit-2 no-magic states.
        def run_resume_case(
            *,
            blkid_type="",
            blkid_label="",
            blkid_rc=None,
            blkid_raw_export=None,
            is_luks_initially=False,
            luks_dump="",
            luks_dump_rc=0,
            backing_bytes=None,
            backing_size=5 * 1024 * 1024,
            od_script=None,
        ):
            with tempfile.TemporaryDirectory() as tmp:
                tmp_path = Path(tmp)
                boot_dir = tmp_path / "boot"
                boot_dir.mkdir()
                sentinel_path = boot_dir / "duduclaw-factory-reset.in-progress"
                backing = tmp_path / "data-part.img"
                with backing.open("wb") as f:
                    if backing_size is not None:
                        f.truncate(backing_size)
                    if backing_bytes is not None:
                        f.seek(0)
                        f.write(backing_bytes)
                wiped_flag = tmp_path / "wiped.flag"
                ops_log = tmp_path / "resume-ops.log"
                sandbox_reset = tmp_path / "factory-reset.sh"
                sandbox_reset.write_text(
                    reset_text.replace("/data", str(tmp_path / "missing-data"))
                              .replace("/proc/self/mountinfo", str(tmp_path / "mountinfo"))
                )
                (tmp_path / "mountinfo").write_text("")
                sentinel_path.write_text("state=luks-erase-in-progress\n")

                bin_dir = tmp_path / "bin"
                bin_dir.mkdir()
                make_executable(bin_dir / "sync", "#!/bin/sh\nexit 0\n")
                if od_script is not None:
                    make_executable(bin_dir / "od", od_script)
                make_executable(bin_dir / "stat", """#!/bin/sh
if [ "$1" = "-c" ] && [ "$2" = "%s" ]; then
    if [ "$3" = "--" ]; then target="$4"; else target="$3"; fi
    wc -c < "$target" | tr -d ' '
    exit 0
fi
exec /usr/bin/stat "$@"
""")
                eff_blkid_rc = blkid_rc if blkid_rc is not None else (0 if blkid_type else 2)
                if blkid_raw_export is not None:
                    export_body = blkid_raw_export
                else:
                    lines = []
                    if blkid_type:
                        lines.append(f"TYPE={blkid_type}")
                    if blkid_label:
                        lines.append(f"LABEL={blkid_label}")
                    export_body = "\n".join(lines) + ("\n" if lines else "")
                export_file = tmp_path / "blkid-export.txt"
                export_file.write_text(export_body)
                make_executable(
                    bin_dir / "blkid",
                    f"""#!/bin/sh
if [ -e '{wiped_flag}' ]; then exit 2; fi
case "$*" in
    *"-o export"*)
        cat '{export_file}'
        exit {eff_blkid_rc}
        ;;
    *"-s TYPE"*)
        [ {eff_blkid_rc} -eq 0 ] && [ -n '{blkid_type}' ] && echo '{blkid_type}' && exit 0
        exit {eff_blkid_rc if eff_blkid_rc != 0 else 2}
        ;;
    *"-s LABEL"*)
        [ {eff_blkid_rc} -eq 0 ] && [ -n '{blkid_label}' ] && echo '{blkid_label}' && exit 0
        exit {eff_blkid_rc if eff_blkid_rc != 0 else 2}
        ;;
esac
""",
                )
                dump_file = tmp_path / "luks-dump.txt"
                dump_file.write_text(luks_dump)
                make_executable(
                    bin_dir / "cryptsetup",
                    f"""#!/bin/sh
echo "cryptsetup $*" >> "{ops_log}"
case "$1" in
    isLuks)
        if [ -e "{wiped_flag}" ]; then exit 1; fi
        exit {0 if is_luks_initially else 1}
        ;;
    luksDump)
        cat "{dump_file}"
        exit {luks_dump_rc}
        ;;
esac
exit 0
""",
                )
                make_executable(
                    bin_dir / "wipefs",
                    f'#!/bin/sh\necho "wipefs $*" >> "{ops_log}"\ntouch "{wiped_flag}"\nexit 0\n',
                )
                make_executable(
                    bin_dir / "mkfs.ext4",
                    f'#!/bin/sh\necho "mkfs.ext4 $*" >> "{ops_log}"\nexit 0\n',
                )
                env = os.environ.copy()
                env["PATH"] = f"{bin_dir}:{env['PATH']}"
                env["DUDUCLAW_FACTORY_RESET_NO_REBOOT"] = "1"
                env["DUDUCLAW_FACTORY_RESET_SENTINEL"] = str(sentinel_path)
                env["DUDUCLAW_FACTORY_RESET_DATA_DEV"] = str(backing)
                res = subprocess.run(["bash", str(sandbox_reset), "--resume"], env=env, capture_output=True, text=True)
                ops = ops_log.read_text().splitlines() if ops_log.exists() else []
                return res, ops, sentinel_path.exists(), backing

        # 1) Forged ESP sentinel against active-keyslot LUKS2 must REFUSE wipe and delete forged sentinel.
        res, ops, sentinel_left, _ = run_resume_case(
            blkid_type="crypto_LUKS",
            is_luks_initially=True,
            luks_dump="LUKS header information\nKeyslots:\n  0: luks2\n\tKey: 512 bits\nTokens:\n",
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertFalse(sentinel_left, "forged sentinel must be removed after refusing erase")
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops),
                         f"forged sentinel triggered destructive op: {ops}")

        # 2) Forged ESP sentinel against intact ext4 (duduclaw-data) must REFUSE wipe and delete sentinel.
        res, ops, sentinel_left, _ = run_resume_case(
            blkid_type="ext4",
            blkid_label="duduclaw-data",
            is_luks_initially=False,
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertFalse(sentinel_left, "forged sentinel must be removed after refusing erase on intact ext4")
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops),
                         f"forged sentinel on intact ext4 triggered destructive ops: {ops}")

        # 3) Ambiguous / error blkid exit codes (e.g. 8 ambivalent, 1 I/O error) or LUKS/SKUL magic must FAIL CLOSED.
        for bad_rc in (1, 4, 8):
            res, ops, _, _ = run_resume_case(blkid_rc=bad_rc, is_luks_initially=False)
            self.assertNotEqual(res.returncode, 0, f"blkid exit {bad_rc} must refuse destructive wipe")
            self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops),
                             f"blkid exit {bad_rc} triggered destructive ops: {ops}")

        # 3b) blkid exit 0 with non-TYPE metadata (e.g. PTTYPE=gpt) must FAIL CLOSED.
        res, ops, _, _ = run_resume_case(blkid_rc=0, blkid_raw_export="PTTYPE=gpt\n", is_luks_initially=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops))

        # 3c) blkid exit 2 but residual LUKS/SKUL magic bytes present must FAIL CLOSED.
        for magic in (b"LUKS\xba\xbe" + b"\x00" * 64, b"\x00" * 16384 + b"SKUL\xba\xbe" + b"\x00" * 64):
            res, ops, _, _ = run_resume_case(blkid_rc=2, is_luks_initially=False, backing_bytes=magic)
            self.assertNotEqual(res.returncode, 0, "residual LUKS/SKUL magic must block wipe")
            self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops))

        # 3d) cryptsetup luksDump error must FAIL CLOSED.
        res, ops, _, _ = run_resume_case(is_luks_initially=True, luks_dump="", luks_dump_rc=1)
        self.assertNotEqual(res.returncode, 0)
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops))

        # 3e) od read failure or short read at primary/secondary header offset must FAIL CLOSED (return 2).
        res, ops, _, _ = run_resume_case(
            blkid_rc=2,
            is_luks_initially=False,
            od_script='#!/bin/sh\ncase "$*" in *"-j 16384"*) exit 1 ;; esac\necho " 00 00 00 00 00 00"\n',
        )
        self.assertNotEqual(res.returncode, 0, "od read failure on secondary offset must fail closed")
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops))

        res, ops, _, _ = run_resume_case(
            blkid_rc=2,
            is_luks_initially=False,
            od_script='#!/bin/sh\ncase "$*" in *"-j 32768"*) echo " 00 00 00"; exit 0 ;; esac\necho " 00 00 00 00 00 00"\n',
        )
        self.assertNotEqual(res.returncode, 0, "od short read (<6 bytes) must fail closed")
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops))

        res, ops, _, _ = run_resume_case(
            blkid_rc=2,
            is_luks_initially=False,
            backing_bytes=b"\x00" * 1024,
            backing_size=None,
        )
        self.assertNotEqual(res.returncode, 0, "truncated device causing short read at secondary offset must fail closed")
        self.assertFalse(any(step.startswith(("wipefs ", "mkfs.ext4 ", "cryptsetup luksErase")) for step in ops))

        # 4) Post-luksErase empty-keyslot LUKS2 shell must resume wipefs + mkfs.ext4 and clear sentinel.
        res, ops, sentinel_left, backing = run_resume_case(
            blkid_type="crypto_LUKS",
            is_luks_initially=True,
            luks_dump="LUKS header information\nKeyslots:\nTokens:\nDigests:\n",
        )
        self.assertEqual(res.returncode, 0, f"stdout={res.stdout}\nstderr={res.stderr}")
        self.assertFalse(sentinel_left, "sentinel must be cleared after --resume reinit succeeds")
        self.assertIn(f"wipefs --all --force {backing}", ops)
        self.assertIn(f"mkfs.ext4 -F -L duduclaw-new {backing}", ops)

        # 5) Half-wiped unformatted partition (blkid exit 2, empty export, full 6B clean reads, no LUKS/SKUL magic) resumes cleanly.
        res, ops, sentinel_left, backing = run_resume_case(
            blkid_rc=2,
            is_luks_initially=False,
            backing_bytes=b"\x00" * 1024,
            backing_size=5 * 1024 * 1024,
        )
        self.assertEqual(res.returncode, 0, f"stdout={res.stdout}\nstderr={res.stderr}")
        self.assertFalse(sentinel_left)
        self.assertIn(f"wipefs --all --force {backing}", ops)
        self.assertIn(f"mkfs.ext4 -F -L duduclaw-new {backing}", ops)

        resume_unit = (FIRSTBOOT_DIR / "duduclaw-factory-reset-resume.service").read_text()
        self.assertIn("DefaultDependencies=no", resume_unit)
        self.assertIn("Before=duduclaw-data-open.service data.mount systemd-repart.service local-fs.target", resume_unit)
        self.assertIn("ConditionPathExists=/boot/duduclaw-factory-reset.in-progress", resume_unit)
        self.assertIn("ExecStart=/usr/sbin/duduclaw-factory-reset.sh --resume", resume_unit)
        gen_src = (DATA_OPEN_DIR / "duduclaw-data-open-generator").read_text()
        self.assertNotIn("Before=local-fs-pre.target", gen_src, "avoid boot.mount <-> resume <-> data-open cycle")
        reset_unit = (FIRSTBOOT_DIR / "duduclaw-factory-reset.service").read_text()
        self.assertIn("RequiresMountsFor=/data /boot", reset_unit)

        bb = (RECIPES / "duduclaw-firstboot" / "duduclaw-firstboot.bb").read_text()
        for pkg in ("cryptsetup", "util-linux-wipefs", "e2fsprogs-mke2fs", "duduclaw-factory-reset-resume.service"):
            self.assertIn(pkg, bb)

    def test_interrupt_trap_cleans_temporary_files_in_enrollment_and_firstboot(self):
        open_text = (DATA_OPEN_DIR / "duduclaw-data-open.sh").read_text()
        self.assertIn('secure_wipe_file "$tmp"', open_text)
        lib_text = re.sub(r'^main "\$@"$', "", open_text, flags=re.M)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            lib = tmp_path / "lib.sh"
            lib.write_text(lib_text.replace("/run/duduclaw-data-init.", str(tmp_path / "init.")))
            fake_sys = tmp_path / "mount-root" / "system"
            fake_sys.mkdir(parents=True)
            (fake_sys / ".enroll-recovery").touch()

            harness = f"""
source "{lib}"
DATA_DEV=/dev/null
MAPPER_DEV=/dev/null
SIGNATURE=/dev/null
mount() {{
    local target="${{!#}}"
    ln -s "{fake_sys}" "$target/system-real"
    mkdir -p "$target/system"
    touch "$target/system/.enroll-recovery"
}}
umount() {{
    find "$1/system" -maxdepth 1 -name '.recovery-key.*' > "{tmp_path}/leftover.txt"
    rm -rf -- "$1/system" "$1/system-real"
}}
stat() {{ echo "0:0:700"; }}
systemd-cryptenroll() {{
    echo "SECRET-RECOVERY-KEY-TEMP"
    return 1
}}
finish_recovery_enrollment
"""
            res = subprocess.run(["bash", "-c", harness], capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0)
            self.assertEqual((tmp_path / "leftover.txt").read_text().strip(), "")

        provision_text = (FIRSTBOOT_DIR / "duduclaw-firstboot-provision.sh").read_text()
        self.assertIn("cleanup_provision_temps()", provision_text)
        self.assertIn("trap cleanup_provision_temps EXIT", provision_text)
        self.assertIn("trap 'exit 1' HUP INT TERM", provision_text)
        self.assertIn("secure_wipe_gateway_tmp", provision_text)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            temp_file = tmp_path / "secret.tmp"
            temp_file.write_text("sensitive-temp-material\n")
            plain_tmp = tmp_path / "plain.tmp"
            plain_tmp.write_text("plain-temp\n")
            fn_start = provision_text.index("ROOT_PLAIN_TMPS=()")
            fn_end = provision_text.index("trap 'exit 1' HUP INT TERM") + len("trap 'exit 1' HUP INT TERM")
            snippet = provision_text[fn_start:fn_end]
            harness = f"""
set -euo pipefail
GATEWAY_USER=root
id() {{ return 0; }}
setpriv() {{
    while [ "$1" != "--" ]; do shift; done
    shift
    "$@"
}}
{snippet}
GATEWAY_SENSITIVE_TMPS+=("{temp_file}")
ROOT_PLAIN_TMPS+=("{plain_tmp}")
exit 1
"""
            res = subprocess.run(["bash", "-c", harness], capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0)
            self.assertFalse(temp_file.exists(), "sensitive temp file must be shredded/removed on interrupt")
            self.assertFalse(plain_tmp.exists(), "plain temp file must be removed on interrupt")


class TestH02RescueUkiIsolation(unittest.TestCase):
    def test_tpm_bbclass_and_rescue_bbclass_exclude_rescue_pcr_signing(self):
        tpm_bbclass = (LAYER / "classes" / "duduclaw-tpm.bbclass").read_text()
        self.assertNotRegex(tpm_bbclass, r"^UKIFY_CMD:append\s*=", "global UKIFY_CMD:append leaks PCR args to rescue UKI")
        self.assertIn('UKIFY_CMD:append:task-uki = "${@duduclaw_uki_pcr_args(d)}"', tpm_bbclass)
        self.assertIn('UKIFY_CMD:append:task-uki-slotb = "${@duduclaw_uki_pcr_args(d)}"', tpm_bbclass)
        self.assertNotIn("task-uki-rescue", tpm_bbclass)
        self.assertNotIn("do_uki_rescue", tpm_bbclass)

        rescue_bbclass = (LAYER / "classes" / "duduclaw-rescue-boot.bbclass").read_text()
        for flag in ("--pcr-private-key", "--pcr-public-key", "--phases"):
            self.assertIn(flag, rescue_bbclass)
        self.assertIn("bb.fatal", rescue_bbclass)
        self.assertIn("duduclaw.rescue=1", rescue_bbclass)

    def test_verify_os_trust_chain_rejects_pcr_sections_in_rescue_uki(self):
        spec = importlib.util.spec_from_file_location("verify", ROOT / "scripts" / "verify-os-trust-chain.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        with tempfile.TemporaryDirectory() as tmp:
            fixture = Path(tmp)
            deploy = fixture / "release"
            keys = deploy / "duduclaw-sb-keys"
            keys.mkdir(parents=True)
            version = "1.0.0"
            prefix = f"duduclaw-os_{version}"
            cert = b"fixture db DER"
            other_cert = b"other DER"
            (keys / "db.crt").write_text(
                "-----BEGIN CERTIFICATE-----\n"
                + base64.b64encode(cert).decode()
                + "\n-----END CERTIFICATE-----\n"
            )

            def make_auth(entry):
                sig = bytes(16) + entry
                hdr = bytes(16) + struct.pack("<IHH16s", 24 + len(b"sig"), 0x0200, 0x0EF1, module.PKCS7_GUID)
                esl = struct.pack("<16sIII", module.X509_GUID, 28 + len(sig), 0, len(sig))
                return hdr + b"sig" + esl + sig

            for name in ("PK.auth", "KEK.auth", "db.auth"):
                (keys / name).write_bytes(make_auth(cert if name == "db.auth" else other_cert))

            priv = fixture / "pcr-private.pem"
            pub = keys / "pcr-public.pem"
            subprocess.run(
                ["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(priv)],
                check=True, stderr=subprocess.DEVNULL,
            )
            subprocess.run(
                ["openssl", "pkey", "-in", str(priv), "-pubout", "-out", str(pub)],
                check=True, stderr=subprocess.DEVNULL,
            )
            pcr_public = pub.read_bytes()
            pcr_der = subprocess.check_output(
                ("openssl", "rsa", "-pubin", "-RSAPublicKey_out", "-outform", "DER"),
                input=pcr_public, stderr=subprocess.DEVNULL,
            )
            fp = hashlib.sha256(pcr_der).hexdigest()
            pcr_sig = {"sha256": [{"pcrs": [11], "pkfp": fp, "pol": "a" * 64, "sig": "QUJD"}]}

            wic = fixture / "fixture.wic"
            wic.write_bytes(bytes(512) + b"root-a".ljust(512, b"\0") + b"tree".ljust(512, b"\0"))
            (deploy / f"{prefix}.root-a-content.ext4").write_bytes(b"root-a")
            (deploy / f"{prefix}.verity-x86-64.raw").write_bytes(b"tree")
            roothash = "b" * 64
            (deploy / f"{prefix}.verity-x86-64.roothash").write_text(roothash)
            part_types = [
                "c12a7328-f81f-11d2-ba4b-00a0c93ec93b",
                "4f68bce3-e8cd-4db1-96e7-fbcaf984b709",
                "2c7357ed-ebd2-46d9-aec1-23d437ec2bf5",
                "4f68bce3-e8cd-4db1-96e7-fbcaf984b709",
                "2c7357ed-ebd2-46d9-aec1-23d437ec2bf5",
                "0fc63daf-8483-4772-8e79-3d69d8477de4",
            ]
            names = ["ESP", prefix, f"duduclaw-verity_{version}", "_empty", "_empty", "duduclaw-data"]
            parts = [
                {"type": kind, "uuid": f"dedec1a0-0000-4000-8000-00000000000{suffix}",
                 "name": name, "attrs": attrs, "start": index, "size": 1}
                for index, (kind, suffix, name, attrs) in enumerate(
                    zip(part_types, "eacbdf", names, ["", "", "", "GUID:60,63", "GUID:60,63", "GUID:59"])
                )
            ]
            sb = bytearray(1024)
            sb[0x38:0x3A] = b"\x53\xef"
            sb[0x78:0x88] = b"duduclaw-new".ljust(16, b"\0")
            with wic.open("r+b") as image:
                image.seek(parts[5]["start"] * 512 + 1024)
                image.write(sb)
            table = {"partitiontable": {"label": "gpt", "sectorsize": 512, "partitions": parts}}
            real_check_output = subprocess.check_output
            rescue_leaked_section = None

            def mock_run(*args):
                if args[0] == "mcopy":
                    name = args[-1].name
                    if name.endswith(".auth"):
                        args[-1].write_bytes((keys / name).read_bytes())
                    elif name == "loader.conf":
                        args[-1].write_bytes(b"secure-boot-enroll force\n")
                    else:
                        args[-1].write_bytes(b"fixture PE")
                elif args[0] == "objcopy":
                    uki_name = args[-2].name
                    if args[2].startswith(".pcrpkey=") and len(args) > 5 and isinstance(args[4], str) and args[4].startswith(".pcrsig="):
                        Path(args[2].split("=", 1)[1]).write_bytes(pcr_public + b"\0")
                        Path(args[4].split("=", 1)[1]).write_text(json.dumps(pcr_sig))
                    elif args[2].startswith((".pcrsig=", ".pcrpkey=")):
                        section, out_path = args[2].split("=", 1)
                        if uki_name == "rescue.efi" and rescue_leaked_section == section:
                            Path(out_path).write_bytes(b"leaked-pcr-data")
                        else:
                            raise subprocess.CalledProcessError(1, args)
                    else:
                        part = 3 if uki_name.endswith(".slot-b.efi") else 1
                        line = (
                            f"root=PARTUUID={parts[part]['uuid']} "
                            f"hashdev=PARTUUID={parts[part + 1]['uuid']} roothash={roothash}"
                        )
                        Path(args[2].split("=", 1)[1]).write_bytes(line.encode() + b"\0")

            def mock_check_output(args, **kwargs):
                if args[0] == "sfdisk":
                    return json.dumps(table)
                return real_check_output(args, **kwargs)

            with patch.object(module, "run", side_effect=mock_run), \
                 patch.object(module.subprocess, "check_output", side_effect=mock_check_output):
                module.verify(wic, deploy, version, tpm=True)
                for leaked in (".pcrsig", ".pcrpkey"):
                    rescue_leaked_section = leaked
                    with self.assertRaisesRegex(ValueError, f"rescue UKI must not embed {re.escape(leaked)}"):
                        module.verify(wic, deploy, version, tpm=True)

    def test_rescue_audit_does_not_force_data_mount_and_generator_masks_data_in_rescue(self):
        audit_unit = (RESCUE_DIR / "duduclaw-rescue-audit.service").read_text()
        self.assertNotIn("RequiresMountsFor=/data", audit_unit)

        audit_sh = (RESCUE_DIR / "duduclaw-rescue-audit.sh").read_text()
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            volatile = tmp_path / "run-rescue"
            fake_data = tmp_path / "unmounted-data"
            sandbox_audit = tmp_path / "rescue-audit.sh"
            sandbox_audit.write_text(
                audit_sh.replace("/data/system/audit/rescue", str(fake_data / "system/audit/rescue"))
                        .replace("/run/duduclaw-rescue", str(volatile))
            )
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "mountpoint", "#!/bin/sh\nexit 1\n")
            make_executable(bin_dir / "logger", "#!/bin/sh\nexit 0\n")
            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            subprocess.run(["sh", str(sandbox_audit)], env=env, check=True)
            self.assertFalse(fake_data.exists(), "rescue audit must not touch unmounted /data")
            log_file = volatile / "rescue-boot-audit.jsonl"
            self.assertTrue(log_file.exists())
            entry = json.loads(log_file.read_text().strip())
            self.assertEqual(entry["event"], "entry_b_rescue_boot")
            self.assertEqual(entry["data_mounted"], 0)

        gen_text = (DATA_OPEN_DIR / "duduclaw-data-open-generator").read_text()
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            data_dev = tmp_path / "data-dev"
            data_dev.touch()
            (tmp_path / "tpm0").touch()
            cmdline = tmp_path / "cmdline"
            cmdline.write_text("quiet systemd.unit=duduclaw-rescue.target\n")
            early = tmp_path / "early"
            normal = tmp_path / "normal"
            early.mkdir()
            normal.mkdir()
            sandbox_gen = tmp_path / "generator"
            sandbox_gen.write_text(
                re.sub(r'^DATA_DEV=.*', f'DATA_DEV="{data_dev}"', gen_text, flags=re.M)
                .replace("/dev/tpm0", str(tmp_path / "tpm0"))
                .replace("/dev/tpmrm0", str(tmp_path / "tpmrm0"))
                .replace("/run/duduclaw-tpm-", str(tmp_path / "duduclaw-tpm-"))
            )
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "blkid", "#!/bin/sh\necho TYPE=crypto_LUKS\n")
            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            env["DUDUCLAW_PROC_CMDLINE"] = str(cmdline)
            for rescue_cmdline in (
                "quiet systemd.unit=duduclaw-rescue.target\n",
                "quiet ro duduclaw.rescue=1\n",
            ):
                for child in early.iterdir():
                    child.unlink()
                cmdline.write_text(rescue_cmdline)
                subprocess.run(["bash", str(sandbox_gen), str(normal), str(early)], env=env, check=True)
                self.assertFalse((early / "duduclaw-data-open.service").exists())
                self.assertTrue((early / "data.mount").is_symlink())
                self.assertEqual(os.readlink(early / "data.mount"), "/dev/null")
                status = json.loads((tmp_path / "duduclaw-tpm-status.json").read_text())
                self.assertEqual(status["mode"], "rescue-locked")

    def test_initramfs_persist_skips_plaintext_data_mount_in_rescue_mode(self):
        persist_src = (
            LAYER / "recipes-core/initrdscripts/initramfs-module-duduclaw-persist/duduclaw-persist"
        ).read_text()
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            data_dev = tmp_path / "data-dev"
            data_dev.touch()
            rootfs = tmp_path / "rootfs"
            rootfs.mkdir()
            mnt_dir = tmp_path / "mnt-persist"
            mount_log = tmp_path / "mount.log"
            persist_script = tmp_path / "duduclaw-persist"
            persist_script.write_text(
                persist_src
                .replace('DUDUCLAW_PERSIST_DATA_DEV="/dev/disk/by-partuuid/${DUDUCLAW_PERSIST_DATA_PARTUUID}"',
                         f'DUDUCLAW_PERSIST_DATA_DEV="{data_dev}"')
                .replace('DUDUCLAW_PERSIST_MNT="/mnt/duduclaw-persist"',
                         f'DUDUCLAW_PERSIST_MNT="{mnt_dir}"')
            )
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "mountpoint", "#!/bin/sh\nexit 0\n")
            make_executable(bin_dir / "blkid", "#!/bin/sh\necho ext4\n")
            make_executable(bin_dir / "mount", f'#!/bin/sh\necho "$*" >> "{mount_log}"\nexit 99\n')

            for token in ("duduclaw.rescue=1", "systemd.unit=duduclaw-rescue.target"):
                cmdline = tmp_path / "cmdline"
                cmdline.write_text(f"quiet ro {token}\n")
                env = os.environ.copy()
                env["PATH"] = f"{bin_dir}:{env['PATH']}"
                env["DUDUCLAW_PERSIST_PROC_CMDLINE"] = str(cmdline)
                harness = f"""
msg() {{ :; }}
debug() {{ :; }}
bootparam_ro=1
ROOTFS_DIR="{rootfs}"
. "{persist_script}"
if duduclaw_persist_enabled; then
    echo "duduclaw_persist_enabled unexpectedly returned 0 in rescue mode" >&2
    exit 1
fi
duduclaw_persist_run
"""
                res = subprocess.run(["sh", "-c", harness], env=env, capture_output=True, text=True)
                self.assertEqual(res.returncode, 0, f"token={token}\nstderr={res.stderr}")
                self.assertFalse(mount_log.exists(), f"initramfs persist mounted /data in rescue mode ({token})")


class TestH03SpawndPeerAuthAndUnitIsolation(unittest.TestCase):
    def test_all_non_gateway_uid1000_units_block_spawnd_socket(self):
        found = []
        for service in sorted(RECIPES.rglob("*.service")):
            if "files/duduclaw-cli-src/" in str(service) or "files/duduclaw-spawnd-src/" in str(service):
                continue
            text = service.read_text()
            if not re.search(r"^User=(?:duduclaw|1000)\s*$", text, re.M):
                continue
            if service.name == "duduclaw-gateway.service":
                continue
            found.append(service.name)
            inaccessible = " ".join(re.findall(r"^InaccessiblePaths=(.*)$", text, re.M)).split()
            self.assertIn(
                "-/run/duduclaw-spawnd",
                inaccessible,
                f"{service} runs as UID 1000 without InaccessiblePaths=-/run/duduclaw-spawnd",
            )
        for expected in (
            "duduclaw-llama-server.service",
            "duduclaw-podman.service",
            "duduclaw-secaudit-scan.service",
            "duduclaw-data-migrate.service",
        ):
            self.assertIn(expected, found)

    def test_spawnd_and_migration_transports_enforce_pidfd_mainpid_and_cgroup_v2(self):
        targets = [
            SPAWND_SRC / "crates/duduclaw-spawnd/src/transport.rs",
            SPAWND_SRC / "crates/duduclaw-migration/src/allocation/transport.rs",
        ]
        for path in targets:
            src = path.read_text()
            self.assertIn("SO_PEERPIDFD", src, f"{path} missing SO_PEERPIDFD check")
            self.assertIn("/proc/self/fdinfo/", src, f"{path} missing pidfd fdinfo check")
            self.assertIn("MainPID", src, f"{path} missing gateway MainPID check")
            self.assertIn("cgroup_is_gateway_unit", src, f"{path} missing cgroup v2 whitelist check")
            self.assertIn("/system.slice/duduclaw-gateway.service", src)
            self.assertIn("/system.slice/duduclaw-gateway.service/gateway", src)

            fn_fdinfo = re.search(r"pub fn fdinfo_pid\(.*?\n\}", src, re.S)
            fn_cgroup = re.search(r"pub fn cgroup_is_gateway_unit\(.*?\n\}", src, re.S)
            self.assertIsNotNone(fn_fdinfo, f"missing pub fn fdinfo_pid in {path}")
            self.assertIsNotNone(fn_cgroup, f"missing pub fn cgroup_is_gateway_unit in {path}")

            harness = "\n".join([
                fn_fdinfo.group(0),
                fn_cgroup.group(0),
                """
fn main() {
    assert!(cgroup_is_gateway_unit("0::/system.slice/duduclaw-gateway.service\\n"));
    assert!(cgroup_is_gateway_unit("0::/system.slice/duduclaw-gateway.service/gateway\\n"));
    assert!(!cgroup_is_gateway_unit("0::/system.slice/duduclaw-gateway.service/gateway/worker\\n"));
    assert!(!cgroup_is_gateway_unit("0::/system.slice/duduclaw-gateway.service/other\\n"));
    assert!(!cgroup_is_gateway_unit("0::/system.slice/duduclaw-llama-server.service\\n"));
    assert!(!cgroup_is_gateway_unit("0::/system.slice/duduclaw-podman.service\\n"));
    assert!(!cgroup_is_gateway_unit("0::/user.slice/duduclaw-gateway.service\\n"));
    assert!(!cgroup_is_gateway_unit("1:name=systemd:/system.slice/duduclaw-gateway.service\\n"));
    assert!(!cgroup_is_gateway_unit(""));
    assert_eq!(fdinfo_pid("pos:\\t0\\nPid:\\t1234\\n"), Some(1234));
    assert_eq!(fdinfo_pid("Pid:\\t-1\\n"), None);
    assert_eq!(fdinfo_pid("Pid:\\t0\\n"), None);
    assert_eq!(fdinfo_pid("pos:\\t0\\n"), None);
}
""",
            ])
            with tempfile.TemporaryDirectory() as tmp:
                rs = Path(tmp) / "check.rs"
                exe = Path(tmp) / "check"
                rs.write_text(harness)
                subprocess.run(
                    [os.environ.get("RUSTC", "rustc"), "--edition=2024", str(rs), "-o", str(exe)],
                    check=True,
                )
                subprocess.run([str(exe)], check=True)


        alloc_src = (SPAWND_SRC / "crates/duduclaw-migration/src/allocation/transport.rs").read_text()
        self.assertIn("SYSTEMCTL_TIMEOUT", alloc_src)
        self.assertIn("run_command_stdout_with_timeout", alloc_src)
        fn_timeout = re.search(r"const SYSTEMCTL_POLL_INTERVAL.*?pub fn run_command_stdout_with_timeout\(.*?\n\}", alloc_src, re.S)
        self.assertIsNotNone(fn_timeout, "missing run_command_stdout_with_timeout in allocation/transport.rs")
        timeout_harness = "\n".join([
            fn_timeout.group(0),
            """
fn main() {
    use std::time::{Duration, Instant};
    let ok = run_command_stdout_with_timeout("sh", &["-c", "echo 4242"], Duration::from_secs(2));
    assert_eq!(ok.as_deref().map(str::trim), Some("4242"));
    let fail = run_command_stdout_with_timeout("sh", &["-c", "exit 1"], Duration::from_secs(2));
    assert_eq!(fail, None);
    let started = Instant::now();
    let slow = run_command_stdout_with_timeout("sh", &["-c", "sleep 5"], Duration::from_millis(120));
    assert_eq!(slow, None);
    assert!(started.elapsed() < Duration::from_secs(2), "timeout did not kill stalled child");
}
""",
        ])
        with tempfile.TemporaryDirectory() as tmp:
            rs = Path(tmp) / "timeout_check.rs"
            exe = Path(tmp) / "timeout_check"
            rs.write_text(timeout_harness)
            subprocess.run(
                [os.environ.get("RUSTC", "rustc"), "--edition=2024", str(rs), "-o", str(exe)],
                check=True,
            )
            subprocess.run([str(exe)], check=True)


class TestH04NftablesEgressAndLanRestriction(unittest.TestCase):
    def test_nftables_enforces_output_drop_and_lan_only_dashboard(self):
        raw = (RECIPES / "duduclaw-firewall/files/nftables.conf").read_text()
        lines = [line.strip() for line in raw.splitlines() if line.strip() and not line.lstrip().startswith("#")]
        config = "\n".join(lines)
        inbound = re.search(r"chain input \{(.*?)^\}", config, re.M | re.S)[1]
        output = re.search(r"chain output \{(.*?)^\}", config, re.M | re.S)[1]

        self.assertIn("policy drop;", inbound)
        self.assertIn('iif "lo" accept', inbound)
        self.assertIn("ip saddr @maintenance_src4 tcp dport $DASHBOARD_PORT accept", inbound)
        self.assertIn("ip6 saddr @admin_src6 tcp dport $DASHBOARD_PORT accept", inbound)
        self.assertIn("ip saddr @maintenance_src4 tcp dport @maintenance_tcp_ports accept", inbound)
        self.assertIn("ip6 saddr @maintenance_src6 tcp dport @maintenance_tcp_ports accept", inbound)
        self.assertRegex(config, r"set admin_src6 \{[^}]+flags interval;[^}]+fc00::/7, fe80::/10")
        self.assertNotRegex(inbound, r"^tcp dport \$DASHBOARD_PORT\b", re.M)

        peers4 = re.search(r"set node_mesh_peers4 \{([^}]+)\}", config)[1]
        self.assertIn("100.64.0.0/10", peers4)
        for forbidden in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16"):
            self.assertNotIn(forbidden, peers4)

        self.assertIn("policy drop;", output)
        self.assertNotIn("policy accept;", output)

        out_rules = [line for line in output.splitlines() if line and not line.startswith("type ")]
        self.assertEqual(out_rules[0], 'oif "lo" jump duduclaw_maint_egress')
        self.assertEqual(out_rules[1], 'oif "lo" jump duduclaw_podman_egress')
        self.assertEqual(out_rules[2], 'oif "lo" accept')
        self.assertIn("ct state established,related accept", out_rules)
        self.assertIn('udp dport 53 accept comment "DNS (UDP)"', out_rules)
        self.assertIn('udp dport 123 accept comment "NTP time sync"', out_rules)

        idx_mesh4 = next(i for i, r in enumerate(out_rules) if "@node_mesh_peers4" in r and "accept" in r)
        idx_priv4 = next(i for i, r in enumerate(out_rules) if "@private_nets4" in r and "reject" in r)
        idx_pub = next(i for i, r in enumerate(out_rules) if "meta skuid 1000 tcp dport { 80, 443 } accept" in r)
        self.assertLess(idx_mesh4, idx_priv4, "Node Mesh allowlist must precede private-net reject")
        self.assertLess(idx_priv4, idx_pub, "private-net reject must precede public HTTP/HTTPS accept")

        idx_mesh6 = next(i for i, r in enumerate(out_rules) if "@node_mesh_peers6" in r and "accept" in r)
        idx_priv6 = next(i for i, r in enumerate(out_rules) if "@private_nets6" in r and "reject" in r)
        self.assertLess(idx_mesh6, idx_priv6)
        self.assertLess(idx_priv6, idx_pub)


class TestH05PlaintextAntiDowngradeLock(unittest.TestCase):
    def _run_generator(self, tmp_path, *, fstype, label, tpm_present, efi_sealed=False, tpm_nv_sealed=False, signed_policy=False):
        gen_text = (DATA_OPEN_DIR / "duduclaw-data-open-generator").read_text()
        data_dev = tmp_path / "data-dev"
        data_dev.touch()
        tpm_dev = tmp_path / "tpm0"
        if tpm_present:
            tpm_dev.touch()
        elif tpm_dev.exists():
            tpm_dev.unlink()
        efi_var = tmp_path / "efi-luks-sealed"
        if efi_sealed:
            efi_var.write_bytes(b"\x07\x00\x00\x00duduclaw-luks2-sealed\n")
        elif efi_var.exists():
            efi_var.unlink()
        pub = tmp_path / "pcr-public.pem"
        sig = tmp_path / "pcr-sig.json"
        if signed_policy:
            pub.write_text("PUBLIC-KEY")
            sig.write_text('{"sha256":[]}')
        else:
            pub.unlink(missing_ok=True)
            sig.unlink(missing_ok=True)
        early = tmp_path / "early"
        normal = tmp_path / "normal"
        if early.exists():
            for child in early.rglob("*"):
                if child.is_file() or child.is_symlink():
                    child.unlink()
        early.mkdir(exist_ok=True)
        normal.mkdir(exist_ok=True)
        status_file = tmp_path / "duduclaw-tpm-status.json"
        status_file.unlink(missing_ok=True)
        managed_file = tmp_path / "duduclaw-tpm-managed-data"
        managed_file.unlink(missing_ok=True)

        sandbox_gen = tmp_path / "generator"
        sandbox_gen.write_text(
            re.sub(r'^DATA_DEV=.*', f'DATA_DEV="{data_dev}"', gen_text, flags=re.M)
            .replace("/dev/tpm0", str(tpm_dev))
            .replace("/dev/tpmrm0", str(tmp_path / "tpmrm0"))
            .replace("/run/duduclaw-tpm-", str(tmp_path / "duduclaw-tpm-"))
        )
        bin_dir = tmp_path / "bin"
        bin_dir.mkdir(exist_ok=True)
        make_executable(bin_dir / "blkid", f"#!/bin/sh\nprintf 'TYPE={fstype}\\nLABEL={label}\\n'\n")
        if tpm_nv_sealed:
            make_executable(bin_dir / "tpm2_nvreadpublic", "#!/bin/sh\nexit 0\n")
            make_executable(
                bin_dir / "tpm2_nvread",
                '#!/bin/sh\nif [ "$1" != "-C" ] || [ "$2" != "o" ]; then exit 99; fi\necho duduclaw-luks2-sealed\n',
            )
        else:
            make_executable(bin_dir / "tpm2_nvreadpublic", "#!/bin/sh\nexit 1\n")
            (bin_dir / "tpm2_nvread").unlink(missing_ok=True)

        cmdline = tmp_path / "cmdline"
        cmdline.write_text("quiet root=PARTUUID=deadbeef\n")
        env = os.environ.copy()
        env["PATH"] = f"{bin_dir}:{env['PATH']}"
        env["DUDUCLAW_PROC_CMDLINE"] = str(cmdline)
        env["DUDUCLAW_EFI_SEAL_VAR"] = str(efi_var)
        env["DUDUCLAW_PCR_PUBLIC_KEY_RUNTIME"] = str(pub)
        env["DUDUCLAW_PCR_SIGNATURE_RUNTIME"] = str(sig)
        subprocess.run(["bash", str(sandbox_gen), str(normal), str(early)], env=env, check=True)
        return early, status_file, managed_file

    def _run_data_open(self, tmp_path, *, fstype, label, tpm_present, efi_sealed=False, tpm_nv_sealed=False, signed_policy=False):
        open_text = (DATA_OPEN_DIR / "duduclaw-data-open.sh").read_text()
        data_dev = tmp_path / "data-dev"
        data_dev.touch()
        tpm_dev = tmp_path / "tpm0"
        if tpm_present:
            tpm_dev.touch()
        elif tpm_dev.exists():
            tpm_dev.unlink()
        efi_var = tmp_path / "efi-luks-sealed"
        if efi_sealed:
            efi_var.write_bytes(b"\x07\x00\x00\x00duduclaw-luks2-sealed\n")
        elif efi_var.exists():
            efi_var.unlink()
        pub = tmp_path / "pcr-public.pem"
        sig = tmp_path / "pcr-sig.json"
        if signed_policy:
            pub.write_text("PUBLIC-KEY")
            sig.write_text('{"sha256":[]}')
        else:
            pub.unlink(missing_ok=True)
            sig.unlink(missing_ok=True)
        status_file = tmp_path / "open-status.json"
        status_file.unlink(missing_ok=True)

        sandbox_open = tmp_path / "data-open.sh"
        sandbox_open.write_text(
            re.sub(r'^DATA_DEV=.*', f'DATA_DEV="{data_dev}"', open_text, flags=re.M)
            .replace("/dev/tpm0", str(tpm_dev))
            .replace("/dev/tpmrm0", str(tmp_path / "tpmrm0"))
            .replace("PUBLIC_KEY=/run/systemd/tpm2-pcr-public-key.pem", f'PUBLIC_KEY="{pub}"')
            .replace("SIGNATURE=/run/systemd/tpm2-pcr-signature.json", f'SIGNATURE="{sig}"')
            .replace("STATUS_FILE=/run/duduclaw-tpm-status.json", f'STATUS_FILE="{status_file}"')
        )
        bin_dir = tmp_path / "bin"
        bin_dir.mkdir(exist_ok=True)
        make_executable(bin_dir / "udevadm", "#!/bin/sh\nexit 0\n")
        make_executable(bin_dir / "blkid", f"#!/bin/sh\nprintf 'TYPE={fstype}\\nLABEL={label}\\n'\n")
        if tpm_nv_sealed:
            make_executable(bin_dir / "tpm2_nvreadpublic", "#!/bin/sh\nexit 0\n")
            make_executable(
                bin_dir / "tpm2_nvread",
                '#!/bin/sh\nif [ "$1" != "-C" ] || [ "$2" != "o" ]; then exit 99; fi\necho duduclaw-luks2-sealed\n',
            )
        else:
            make_executable(bin_dir / "tpm2_nvreadpublic", "#!/bin/sh\nexit 1\n")
            (bin_dir / "tpm2_nvread").unlink(missing_ok=True)

        env = os.environ.copy()
        env["PATH"] = f"{bin_dir}:{env['PATH']}"
        env["DUDUCLAW_EFI_SEAL_VAR"] = str(efi_var)
        res = subprocess.run(["bash", str(sandbox_open)], env=env, capture_output=True, text=True)
        return res, json.loads(status_file.read_text())

    def test_sealed_or_signed_pcr_device_rejects_plaintext_ext4_downgrade(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            # Case 1: EFI seal present + TPM present + rogue plaintext ext4 (duduclaw-data)
            early, _, managed = self._run_generator(
                tmp_path, fstype="ext4", label="duduclaw-data", tpm_present=True, efi_sealed=True
            )
            self.assertTrue((early / "duduclaw-data-open.service").exists())
            self.assertTrue(managed.exists())
            res, status = self._run_data_open(
                tmp_path, fstype="ext4", label="duduclaw-data", tpm_present=True, efi_sealed=True
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertEqual(status["detail"], "downgrade-plaintext-rejected")

            # Case 2: EFI seal present + TPM disabled in BIOS + rogue plaintext ext4
            early, _, managed = self._run_generator(
                tmp_path, fstype="ext4", label="duduclaw-data", tpm_present=False, efi_sealed=True
            )
            self.assertTrue((early / "duduclaw-data-open.service").exists())
            res, status = self._run_data_open(
                tmp_path, fstype="ext4", label="duduclaw-data", tpm_present=False, efi_sealed=True
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertEqual(status["detail"], "downgrade-plaintext-rejected")

            # Case 3: TPM NV seal present + rogue plaintext ext4 (even if labeled duduclaw-plain)
            early, _, managed = self._run_generator(
                tmp_path, fstype="ext4", label="duduclaw-plain", tpm_present=True, tpm_nv_sealed=True
            )
            self.assertTrue((early / "duduclaw-data-open.service").exists())
            res, status = self._run_data_open(
                tmp_path, fstype="ext4", label="duduclaw-plain", tpm_present=True, tpm_nv_sealed=True
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertEqual(status["detail"], "downgrade-plaintext-rejected")

            # Case 4: Legitimate v0.6.0 legacy plaintext ext4 upgrade (TPM + signed PCR policy
            # present, but anti-downgrade NV index NOT defined and EFI seal absent) must enter
            # plain-legacy-upgrade without false rejection.
            early, status_file, managed = self._run_generator(
                tmp_path, fstype="ext4", label="duduclaw-data", tpm_present=True,
                signed_policy=True, tpm_nv_sealed=False, efi_sealed=False,
            )
            self.assertFalse((early / "duduclaw-data-open.service").exists())
            self.assertFalse(managed.exists())
            self.assertEqual(json.loads(status_file.read_text())["mode"], "plain-legacy-upgrade")

    def test_record_luks_seal_marker_uses_owner_hierarchy_and_verifies_readback(self):
        script_text = (DATA_OPEN_DIR / "duduclaw-data-open.sh").read_text()
        lib_text = re.sub(r'^main "\$@"$', "", script_text, flags=re.M)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            lib = tmp_path / "lib.sh"
            lib.write_text(lib_text)
            nv_defined = tmp_path / "nv.defined"
            nv_data = tmp_path / "nv.data"
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "tpm2_nvreadpublic", f'#!/bin/sh\n[ -f "{nv_defined}" ]\n')
            make_executable(
                bin_dir / "tpm2_nvdefine",
                f'#!/bin/sh\ncase " $* " in *" -C o "*) touch "{nv_defined}"; exit 0 ;; *) exit 99 ;; esac\n',
            )
            make_executable(
                bin_dir / "tpm2_nvwrite",
                f'#!/bin/sh\ncase " $* " in *" -C o "*) if [ "${{MOCK_NV_DROP_WRITE:-0}}" = 1 ]; then cat >/dev/null; else cat > "{nv_data}"; fi; exit 0 ;; *) exit 99 ;; esac\n',
            )
            make_executable(
                bin_dir / "tpm2_nvread",
                f'#!/bin/sh\nif [ "$1" != "-C" ] || [ "$2" != "o" ]; then exit 99; fi\n[ -f "{nv_data}" ] && cat "{nv_data}"\n',
            )
            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            env["DUDUCLAW_EFI_SEAL_VAR"] = str(tmp_path / "missing-efi-dir" / "seal")

            # Silent write failure: read-back must detect missing token and return non-zero.
            env["MOCK_NV_DROP_WRITE"] = "1"
            res_bad = subprocess.run(
                ["bash", "-c", f'source "{lib}"; tpm_present=true; record_luks_seal_marker'],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_bad.returncode, 0, "record_luks_seal_marker must fail when read-back verification fails")

            # Normal write: read-back via `tpm2_nvread -C o` succeeds.
            env["MOCK_NV_DROP_WRITE"] = "0"
            res_ok = subprocess.run(
                ["bash", "-c", f'source "{lib}"; tpm_present=true; record_luks_seal_marker'],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_ok.returncode, 0, f"stderr={res_ok.stderr}")
            self.assertIn("duduclaw-luks2-sealed", nv_data.read_text())

    def test_data_open_main_fails_closed_when_anti_downgrade_seal_fails(self):
        open_text = (DATA_OPEN_DIR / "duduclaw-data-open.sh").read_text()
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            data_dev = tmp_path / "data-dev"
            data_dev.touch()
            tpm_dev = tmp_path / "tpm0"
            tpm_dev.touch()
            sig = tmp_path / "sig.json"
            sig.write_text('{"sha256":[]}')
            status_file = tmp_path / "status.json"
            nv_defined = tmp_path / "nv.defined"
            nv_data = tmp_path / "nv.data"
            crypt_ops = tmp_path / "crypt.ops"
            nvread_log = tmp_path / "nvread.log"

            sandbox_open = tmp_path / "data-open.sh"
            sandbox_open.write_text(
                re.sub(r'^DATA_DEV=.*', f'DATA_DEV="{data_dev}"', open_text, flags=re.M)
                .replace("/dev/tpm0", str(tpm_dev))
                .replace("/dev/tpmrm0", str(tmp_path / "tpmrm0"))
                .replace("SIGNATURE=/run/systemd/tpm2-pcr-signature.json", f'SIGNATURE="{sig}"')
                .replace("STATUS_FILE=/run/duduclaw-tpm-status.json", f'STATUS_FILE="{status_file}"')
                .replace("/run/duduclaw-data-init.", str(tmp_path / "init."))
            )
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "udevadm", "#!/bin/sh\nexit 0\n")
            make_executable(bin_dir / "blkid", "#!/bin/sh\nprintf 'TYPE=crypto_LUKS\\nLABEL=\\n'\n")
            make_executable(bin_dir / "systemd-cryptsetup", f'#!/bin/sh\necho "$1" >> "{crypt_ops}"\nexit 0\n')
            make_executable(bin_dir / "mount", "#!/bin/sh\nexit 0\n")
            make_executable(bin_dir / "umount", "#!/bin/sh\nexit 0\n")
            make_executable(bin_dir / "tpm2_nvreadpublic", f'#!/bin/sh\n[ -f "{nv_defined}" ]\n')
            make_executable(
                bin_dir / "tpm2_nvdefine",
                f'#!/bin/sh\ncase " $* " in *" -C o "*) touch "{nv_defined}"; exit 0 ;; *) exit 99 ;; esac\n',
            )
            make_executable(
                bin_dir / "tpm2_nvwrite",
                f'#!/bin/sh\ncase " $* " in *" -C o "*) if [ "${{MOCK_NV_DROP_WRITE:-0}}" = 1 ]; then cat >/dev/null; else cat > "{nv_data}"; fi; exit 0 ;; *) exit 99 ;; esac\n',
            )
            make_executable(
                bin_dir / "tpm2_nvread",
                f'#!/bin/sh\necho "$*" >> "{nvread_log}"\nif [ "$1" != "-C" ] || [ "$2" != "o" ]; then exit 99; fi\n[ -f "{nv_data}" ] && cat "{nv_data}"\n',
            )

            env = os.environ.copy()
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            env["DUDUCLAW_EFI_SEAL_VAR"] = str(tmp_path / "no-efi" / "seal")

            # Case 1: NV seal write/read-back fails -> must fail closed, detach mapper, and record error status.
            env["MOCK_NV_DROP_WRITE"] = "1"
            res_fail = subprocess.run(["bash", str(sandbox_open)], env=env, capture_output=True, text=True)
            self.assertNotEqual(res_fail.returncode, 0)
            st_fail = json.loads(status_file.read_text())
            self.assertEqual(st_fail["mode"], "error")
            self.assertEqual(st_fail["detail"], "anti-downgrade-seal-failed")
            self.assertEqual(crypt_ops.read_text().splitlines(), ["attach", "detach"])
            self.assertIn("-C o 0x018DC001", nvread_log.read_text())

            # Verify default TPM_SEAL_NV_INDEX in both scripts falls in TCG Owner-defined NV range
            # (0x01800000..0x01BFFFFF) and duduclaw-data-open.bb explicitly RDEPENDS on tpm2-tools.
            nv_defaults = {}
            for name in ("duduclaw-data-open.sh", "duduclaw-data-open-generator"):
                src = (DATA_OPEN_DIR / name).read_text()
                m = re.search(r'^TPM_SEAL_NV_INDEX="\$\{DUDUCLAW_TPM_SEAL_NV_INDEX:-(0x[0-9A-Fa-f]+)\}"', src, re.M)
                self.assertIsNotNone(m, f"missing default TPM_SEAL_NV_INDEX in {name}")
                nv_val = int(m.group(1), 16)
                self.assertGreaterEqual(nv_val, 0x01800000, f"{name} NV index below TCG Owner NV range: {m.group(1)}")
                self.assertLessEqual(nv_val, 0x01BFFFFF, f"{name} NV index above TCG Owner NV range: {m.group(1)}")
                nv_defaults[name] = m.group(1)
            self.assertEqual(nv_defaults["duduclaw-data-open.sh"], "0x018DC001")
            self.assertEqual(nv_defaults["duduclaw-data-open-generator"], "0x018DC001")
            bb_data_open = (RECIPES / "duduclaw-data-open" / "duduclaw-data-open.bb").read_text()
            self.assertRegex(
                bb_data_open,
                re.compile(r'^RDEPENDS:\$\{PN\}\s*\+=\s*"[^"]*\btpm2-tools\b', re.M),
                "missing tpm2-tools RDEPENDS",
            )

            # Case 2: NV seal write + owner-hierarchy read-back succeeds -> reports luks-unlocked ok.
            crypt_ops.unlink()
            env["MOCK_NV_DROP_WRITE"] = "0"
            res_ok = subprocess.run(["bash", str(sandbox_open)], env=env, capture_output=True, text=True)
            self.assertEqual(res_ok.returncode, 0, f"stderr={res_ok.stderr}")
            st_ok = json.loads(status_file.read_text())
            self.assertEqual(st_ok["mode"], "luks-unlocked")
            self.assertEqual(st_ok["detail"], "ok")
            self.assertEqual(crypt_ops.read_text().splitlines(), ["attach"])

    def test_ci_workflow_runs_sec_qa_hardening(self):
        ci_yml = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("python3 scripts/tests/sec-qa-hardening.py", ci_yml)

    def test_initramfs_persist_skips_plaintext_data_mount_when_tpm_or_policy_present(self):
        persist_src = (
            LAYER / "recipes-core/initrdscripts/initramfs-module-duduclaw-persist/duduclaw-persist"
        ).read_text()
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            data_dev = tmp_path / "data-dev"
            data_dev.touch()
            mnt_dir = tmp_path / "mnt-persist"
            mount_log = tmp_path / "mount.log"
            cmdline = tmp_path / "cmdline"
            cmdline.write_text("quiet ro root=PARTUUID=deadbeef\n")
            persist_script = tmp_path / "duduclaw-persist"
            persist_script.write_text(
                persist_src
                .replace('DUDUCLAW_PERSIST_DATA_DEV="/dev/disk/by-partuuid/${DUDUCLAW_PERSIST_DATA_PARTUUID}"',
                         f'DUDUCLAW_PERSIST_DATA_DEV="{data_dev}"')
                .replace('DUDUCLAW_PERSIST_MNT="/mnt/duduclaw-persist"',
                         f'DUDUCLAW_PERSIST_MNT="{mnt_dir}"')
            )
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            make_executable(bin_dir / "mountpoint", "#!/bin/sh\nexit 0\n")
            make_executable(bin_dir / "blkid", "#!/bin/sh\necho ext4\n")
            make_executable(bin_dir / "mount", f'#!/bin/sh\necho "$*" >> "{mount_log}"\nexit 99\n')

            scenarios = [
                ("tpm0-device", "tpm0"),
                ("tpmrm0-device", "tpmrm0"),
                ("pcr-pubkey-without-tpm-dev", "pcr_pubkey"),
                ("efi-seal-var-without-tpm-dev", "efi_seal"),
                ("verity-roothash-without-tpm-dev", "roothash"),
                ("rootfs-data-open-without-tpm-dev", "rootfs_data_open"),
            ]
            for name, kind in scenarios:
                case_dir = tmp_path / name
                rootfs = case_dir / "rootfs"
                rootfs.mkdir(parents=True)
                env = os.environ.copy()
                env["PATH"] = f"{bin_dir}:{env['PATH']}"
                env["DUDUCLAW_PERSIST_PROC_CMDLINE"] = str(cmdline)
                env["DUDUCLAW_PERSIST_TPM_DEV"] = str(case_dir / "absent-tpm0")
                env["DUDUCLAW_PERSIST_TPMRM_DEV"] = str(case_dir / "absent-tpmrm0")
                env["DUDUCLAW_PERSIST_PCR_PUBKEY"] = str(case_dir / "absent-pubkey.pem")
                env["DUDUCLAW_PERSIST_PCR_SIG"] = str(case_dir / "absent-sig.json")
                env["DUDUCLAW_PERSIST_EFI_SEAL_VAR"] = str(case_dir / "absent-efi-seal")
                extra_vars = ""
                if kind == "tpm0":
                    (case_dir / "absent-tpm0").touch()
                elif kind == "tpmrm0":
                    (case_dir / "absent-tpmrm0").touch()
                elif kind == "pcr_pubkey":
                    (case_dir / "absent-pubkey.pem").write_text("PUBLIC-KEY\n")
                elif kind == "efi_seal":
                    (case_dir / "absent-efi-seal").write_bytes(b"\x07\x00\x00\x00duduclaw-luks2-sealed\n")
                elif kind == "roothash":
                    extra_vars = "bootparam_roothash=deadbeef"
                elif kind == "rootfs_data_open":
                    (rootfs / "usr/sbin").mkdir(parents=True)
                    (rootfs / "usr/sbin/duduclaw-data-open.sh").touch()

                harness = f"""
msg() {{ :; }}
debug() {{ :; }}
bootparam_ro=1
{extra_vars}
ROOTFS_DIR="{rootfs}"
. "{persist_script}"
duduclaw_persist_enabled || exit 2
duduclaw_persist_run
"""
                res = subprocess.run(["sh", "-c", harness], env=env, capture_output=True, text=True)
                self.assertEqual(res.returncode, 0, f"scenario={name}\nstderr={res.stderr}")
                self.assertFalse(mount_log.exists(), f"initramfs persist must skip plaintext /data mount ({name})")

    def test_no_tpm_hardware_boundary_and_later_tpm_migration_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            # Unsealed hardware with no TPM -> plain-fail-open
            early, status_file, managed = self._run_generator(
                tmp_path, fstype="ext4", label="duduclaw-new", tpm_present=False
            )
            self.assertFalse((early / "duduclaw-data-open.service").exists())
            self.assertFalse(managed.exists())
            self.assertEqual(json.loads(status_file.read_text())["mode"], "plain-fail-open")

            # Unsealed hardware originally provisioned without TPM (duduclaw-plain) now has TPM enabled
            early, status_file, managed = self._run_generator(
                tmp_path, fstype="ext4", label="duduclaw-plain", tpm_present=True, signed_policy=True
            )
            self.assertFalse((early / "duduclaw-data-open.service").exists())
            self.assertEqual(json.loads(status_file.read_text())["mode"], "plain-tpm-migration-available")

        provision = (FIRSTBOOT_DIR / "duduclaw-firstboot-provision.sh").read_text()
        self.assertIn('e2label "$data_source" duduclaw-plain', provision)
        self.assertIn("tpm-hardware-boundary.json", provision)


if __name__ == "__main__":
    unittest.main()
