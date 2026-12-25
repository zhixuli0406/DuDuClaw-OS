SUMMARY = "Vendored open-source AI coding CLIs (Codex / Qwen / Kimi / OpenCode / Mistral Vibe) under /opt/duduclaw/runtimes"
DESCRIPTION = "${SUMMARY}. Installs the five open-source AI coding CLIs \
into /opt/duduclaw/runtimes/{node_modules,bin,python} along with full \
upstream, embedded-vendor, and transitive npm/PyPI licence and NOTICE texts \
under /opt/duduclaw/runtimes/LICENSES/, and drops five /usr/bin symlinks \
(codex qwen kimi opencode vibe) onto /usr/libexec/duduclaw/duduclaw-runtime-exec. \
\
Proprietary / commercial AI CLIs (Claude Code, GitHub Copilot, Grok Build, \
Cursor agent, and Kiro CLI) are intentionally NOT bundled and receive NO \
/usr/bin stubs so duduclaw's file-existence runtime detection remains \
accurate; users install them online into /data/duduclaw via Dashboard or CLI \
under each vendor's terms. See docs/guides/ai-runtimes.md."
HOMEPAGE = "https://github.com/zhixuli0406/DuDuClaw-OS"

# Composite open-source license covering the five bundled CLIs and their
# transitive npm/PyPI dependencies:
#   Apache-2.0              @openai/codex, @qwen-code/qwen-code (per package LICENSE), mistral-vibe
#   MIT                     @moonshot-ai/kimi-code, opencode, vendor/ripgrep (MIT OR Unlicense)
#   MPL-2.0                 certifi 2026.7.22 (Python)
#   MPL-1.1 | LGPL-2.1-only Cairo 1.18.4 (upstream COPYING / src/cairo.c dual license,
#                           statically linked inside @img/sharp-libvips-linux-x64 1.3.2)
#   LGPL-2.1-or-later       GLib 2.89.1, libexif 0.6.26, FriBidi 1.0.16, Pango 1.58.0,
#                           librsvg 2.62.90, libvips 8.18.3 (statically linked inside
#                           @img/sharp-libvips-linux-x64 1.3.2)
#   LGPL-3.0-or-later       libheif 1.23.1 and @img/sharp-libvips-linux-x64 1.3.2 combined terms
# Full top-level, embedded-vendor, and transitive npm/PyPI LICENSE/COPYING/NOTICE
# files are packaged at /opt/duduclaw/runtimes/LICENSES/ with THIRD-PARTY-INDEX.txt,
# COPYLEFT-NOTICE.txt, and LICENSE-MANIFEST. Complete corresponding sources and
# external patches for all LGPL/MPL transitive dependencies are supplied in the
# companion -copyleft-sources.tar.zst archive (cryptographically bound to the
# main bundle via bundle_sha256 in SOURCES-MANIFEST.json and verified against
# SOURCES-MANIFEST.sha256) and emitted by do_ar_patched as
# ${PF}-corresponding-source.tar.<ext>.
LICENSE = "Apache-2.0 & MIT & MPL-2.0 & (MPL-1.1 | LGPL-2.1-only) & LGPL-2.1-or-later & LGPL-3.0-or-later"
LIC_FILES_CHKSUM = " \
    file://LICENSE-MANIFEST;md5=cb9350ec5e5c50d9748063abdd04ec83 \
    file://${COMMON_LICENSE_DIR}/Apache-2.0;md5=89aea4e17d99a7cacdbeed46a0096b10 \
    file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302 \
    file://${COMMON_LICENSE_DIR}/MPL-2.0;md5=815ca599c9df247a0c7f619bab123dad \
    file://${COMMON_LICENSE_DIR}/MPL-1.1;md5=1d38e87ed8d522c49f04e1efe0fab3ab \
    file://${COMMON_LICENSE_DIR}/LGPL-2.1-only;md5=1a6d268fd218675ffea8be556788b780 \
    file://${COMMON_LICENSE_DIR}/LGPL-2.1-or-later;md5=2a4f4fd2128ea2f65047ee63fbca9f68 \
    file://${COMMON_LICENSE_DIR}/LGPL-3.0-or-later;md5=c51d3eef3be114124d11349ca0d7e117 \
"

DEPENDS = "zstd-native"

# Prebuilt open-source 5-CLI bundle tarball + companion copyleft corresponding
# source tarball and their .sha256 sidecars (all gitignored; NOT committed to
# git). Generate all four files on a linux/amd64 Docker host via
# `gen-ai-runtimes-bundle.sh` with `DATE_TAG=${DUDUCLAW_AI_RUNTIMES_DATE}` so
# both do_install() and do_ar_patched() verify digests fail-closed.
# Bumped to 20261225 so a legacy 9-CLI tarball (20261222) cannot be reused
# from a shared cache.
DUDUCLAW_AI_RUNTIMES_DATE ?= "20261225"
SRC_URI = "file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}.tar.zst;unpack=0 \
           file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}.tar.zst.sha256 \
           file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}-copyleft-sources.tar.zst;unpack=0 \
           file://duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}-copyleft-sources.tar.zst.sha256 \
           file://duduclaw-runtime-exec \
           file://LICENSE-MANIFEST \
"

S = "${UNPACKDIR}"

# Byte-for-byte passthrough of prebuilt third-party open-source artifacts
# (OpenCode static binary, N-API .node addons, manylinux wheels' .so files).
INHIBIT_PACKAGE_STRIP = "1"
INHIBIT_PACKAGE_DEBUG_SPLIT = "1"
INHIBIT_SYSROOT_STRIP = "1"
INSANE_SKIP:${PN} += "already-stripped arch ldflags textrel build-deps file-rdeps dev-so libdir staticdev split-strip"
SKIP_FILEDEPS:${PN} = "1"
PRIVATE_LIBS:${PN} = "*"

COMPATIBLE_MACHINE = "^duduclaw-qemux86-64$|^duduclaw-genericx86-64$"
PACKAGE_ARCH = "${MACHINE_ARCH}"

AI_RUNTIMES_DIR = "/opt/duduclaw/runtimes"

# Five open-source /usr/bin entry points. Commercial CLIs are installed online
# by the user and deliberately have no symlinks or stubs here.
AI_RUNTIME_CLIS = "codex qwen kimi opencode vibe"

# LGPL/MPL corresponding source archival (H-02 Option A):
# OE-core's default do_ar_patched() archives ${S} (which contains the prebuilt
# binary bundle tarball). Capture ARCHIVER_OUTDIR before do_ar_patched resets
# WORKDIR, verify both the main bundle and companion -copyleft-sources.tar.zst
# against their .sha256 sidecars, enforce cryptographic bundle_sha256 binding
# in SOURCES-MANIFEST.json, validate unique roles/paths, verify per-role file
# types/versions (unified-diff .patch and deep tar inspection for embedded ELF
# binaries, .so/.node libs, and traversal), recursively scan extracted files,
# and emit ${PF}-corresponding-source.tar.<ext> for release-os.sh.
python do_ar_patched:prepend() {
    d.setVar("_DUDUCLAW_AR_OUTDIR", d.getVar("ARCHIVER_OUTDIR"))
}

python do_ar_patched:append() {
    import hashlib
    import json
    import posixpath
    import re
    import shutil
    import subprocess
    import tarfile
    import tempfile
    from pathlib import PurePosixPath

    outdir = d.getVar("_DUDUCLAW_AR_OUTDIR")
    if not outdir:
        bb.fatal("duduclaw-ai-runtimes: _DUDUCLAW_AR_OUTDIR was not captured before do_ar_patched")

    unpackdir = d.getVar("UNPACKDIR")
    date_tag = d.getVar("DUDUCLAW_AI_RUNTIMES_DATE")
    main_tarball_name = "duduclaw-ai-runtimes-%s.tar.zst" % date_tag
    main_tarball = os.path.join(unpackdir, main_tarball_name)
    main_sha_file = main_tarball + ".sha256"

    src_tarball_name = "duduclaw-ai-runtimes-%s-copyleft-sources.tar.zst" % date_tag
    src_tarball = os.path.join(unpackdir, src_tarball_name)
    src_sha_file = src_tarball + ".sha256"

    def sha256_of_file(path):
        h = hashlib.sha256()
        with open(path, "rb") as fobj:
            for chunk in iter(lambda: fobj.read(1024 * 1024), b""):
                h.update(chunk)
        return h.hexdigest()

    def verify_single_sha256_sidecar(tarball_path, tarball_name, sha_path, label):
        if not os.path.isfile(tarball_path) or os.path.getsize(tarball_path) == 0:
            bb.fatal("duduclaw-ai-runtimes: missing or empty %s: %s" % (label, tarball_path))
        if not os.path.isfile(sha_path) or os.path.getsize(sha_path) == 0:
            bb.fatal("duduclaw-ai-runtimes: missing or empty %s sidecar: %s" % (label, sha_path))
        with open(sha_path, "r", encoding="utf-8") as fh:
            raw_lines = fh.read().splitlines()
        if len(raw_lines) != 1:
            bb.fatal("duduclaw-ai-runtimes: %s must contain exactly 1 line (got %d)" % (sha_path, len(raw_lines)))
        line = raw_lines[0]
        if (len(line) < 67 or not re.fullmatch(r"[0-9a-f]{64}", line[:64])
                or line[64:66] not in ("  ", " *") or line[66:] != tarball_name):
            bb.fatal(
                "duduclaw-ai-runtimes: malformed checksum sidecar %s (expected exact literal filename %s)"
                % (sha_path, tarball_name)
            )
        actual = sha256_of_file(tarball_path)
        if actual != line[:64]:
            bb.fatal(
                "duduclaw-ai-runtimes: SHA-256 mismatch for %s (expected %s, got %s)"
                % (tarball_path, line[:64], actual)
            )
        return actual

    # Verify both the main binary bundle and companion corresponding-source archive
    # against their .sha256 sidecars before unpacking.
    main_sha = verify_single_sha256_sidecar(main_tarball, main_tarball_name, main_sha_file, "main runtime bundle")
    verify_single_sha256_sidecar(src_tarball, src_tarball_name, src_sha_file, "copyleft corresponding source archive")

    stage_root = tempfile.mkdtemp(prefix="duduclaw-ai-runtimes-corresp-")
    try:
        zstd_proc = subprocess.Popen(["zstd", "-dc", src_tarball], stdout=subprocess.PIPE)
        tar_proc = subprocess.Popen(
            ["tar", "-xf", "-", "--no-same-owner", "-C", stage_root],
            stdin=zstd_proc.stdout,
        )
        zstd_proc.stdout.close()
        tar_rc = tar_proc.wait()
        zstd_rc = zstd_proc.wait()
        if zstd_rc != 0 or tar_rc != 0:
            bb.fatal("duduclaw-ai-runtimes: failed to extract %s (zstd=%d, tar=%d)" % (src_tarball, zstd_rc, tar_rc))

        extracted_dir = os.path.join(stage_root, "duduclaw-ai-runtimes-copyleft-sources")
        if not os.path.isdir(extracted_dir):
            bb.fatal("duduclaw-ai-runtimes: expected top-level directory duduclaw-ai-runtimes-copyleft-sources missing in %s" % src_tarball)

        for req_file in ("SOURCES-MANIFEST.json", "SOURCES-MANIFEST.sha256", "SOURCES-MANIFEST.txt", "COPYLEFT-NOTICE.txt"):
            req_path = os.path.join(extracted_dir, req_file)
            if not os.path.isfile(req_path) or os.path.getsize(req_path) == 0:
                bb.fatal("duduclaw-ai-runtimes: corresponding source archive missing %s" % req_file)

        # (a) Validate SOURCES-MANIFEST.json binding (date, filename, main bundle SHA-256)
        #     and required copyleft roles.
        manifest_json_path = os.path.join(extracted_dir, "SOURCES-MANIFEST.json")
        try:
            with open(manifest_json_path, "r", encoding="utf-8") as fh:
                manifest_doc = json.load(fh)
        except Exception as exc:
            bb.fatal("duduclaw-ai-runtimes: invalid SOURCES-MANIFEST.json: %s" % exc)

        if not isinstance(manifest_doc, dict) or manifest_doc.get("schema") != 1:
            bb.fatal("duduclaw-ai-runtimes: unsupported SOURCES-MANIFEST.json schema")
        if manifest_doc.get("recipe") != "duduclaw-ai-runtimes":
            bb.fatal("duduclaw-ai-runtimes: SOURCES-MANIFEST.json recipe mismatch: %r" % (manifest_doc.get("recipe"),))
        if manifest_doc.get("bundle_date") != date_tag:
            bb.fatal(
                "duduclaw-ai-runtimes: SOURCES-MANIFEST.json bundle_date mismatch (expected %s, got %r)"
                % (date_tag, manifest_doc.get("bundle_date"))
            )
        if manifest_doc.get("bundle_filename") != main_tarball_name:
            bb.fatal(
                "duduclaw-ai-runtimes: SOURCES-MANIFEST.json bundle_filename mismatch (expected %s, got %r)"
                % (main_tarball_name, manifest_doc.get("bundle_filename"))
            )
        manifest_bundle_sha = manifest_doc.get("bundle_sha256")
        if not isinstance(manifest_bundle_sha, str) or not re.fullmatch(r"[0-9a-f]{64}", manifest_bundle_sha):
            bb.fatal("duduclaw-ai-runtimes: SOURCES-MANIFEST.json missing valid bundle_sha256")
        if manifest_bundle_sha != main_sha:
            bb.fatal(
                "duduclaw-ai-runtimes: SOURCES-MANIFEST.json bundle_sha256 mismatch against %s (manifest=%s, actual=%s)"
                % (main_tarball_name, manifest_bundle_sha, main_sha)
            )

        entries = manifest_doc.get("entries")
        if not isinstance(entries, list) or not entries:
            bb.fatal("duduclaw-ai-runtimes: SOURCES-MANIFEST.json has empty entries list")

        patch_role_tokens = {
            "glib-patch": "glib",
            "libvips-patch": "libvips",
        }
        archive_role_tokens = {
            "sharp-libvips-build-repo": "sharp-libvips",
            "glib": "glib",
            "libexif": "libexif",
            "libheif": "libheif",
            "cairo": "cairo",
            "fribidi": "fribidi",
            "pango": "pango",
            "librsvg": "librsvg",
            "libvips": "vips",
            "certifi": "certifi",
        }
        required_roles = set(patch_role_tokens) | set(archive_role_tokens)
        seen_roles = set()
        expected_sha_map = {}
        extracted_real = os.path.realpath(extracted_dir)
        so_re = re.compile(r"\.(?:so(?:\.[0-9]+)*|node)$", re.IGNORECASE)

        # (b) Verify every member listed in SOURCES-MANIFEST.json:
        #     - no duplicate rel_path or duplicate role
        #     - stays inside extracted_dir, is a regular non-symlink file, matches size & SHA-256
        #     - matches expected role file type, component/version naming, and content checks
        for entry in entries:
            if not isinstance(entry, dict):
                bb.fatal("duduclaw-ai-runtimes: malformed entry in SOURCES-MANIFEST.json")
            rel_path = entry.get("rel_path")
            role = entry.get("role")
            version = entry.get("version")
            exp_size = entry.get("size")
            exp_sha = entry.get("sha256")
            if (not isinstance(rel_path, str) or not rel_path or rel_path.startswith("/")
                    or posixpath.normpath(rel_path) != rel_path
                    or ".." in PurePosixPath(rel_path).parts
                    or not isinstance(role, str) or not role
                    or not isinstance(version, str) or not re.fullmatch(r"[0-9A-Za-z._+-]+", version)
                    or not isinstance(exp_size, int) or exp_size <= 0
                    or not isinstance(exp_sha, str) or not re.fullmatch(r"[0-9a-f]{64}", exp_sha)):
                bb.fatal("duduclaw-ai-runtimes: invalid entry fields in SOURCES-MANIFEST.json: %r" % (entry,))
            if rel_path in expected_sha_map:
                bb.fatal("duduclaw-ai-runtimes: duplicate rel_path in SOURCES-MANIFEST.json: %s" % rel_path)
            if role in seen_roles:
                bb.fatal("duduclaw-ai-runtimes: duplicate role in SOURCES-MANIFEST.json: %s" % role)

            member_path = os.path.realpath(os.path.join(extracted_dir, rel_path))
            if not (member_path == extracted_real or member_path.startswith(extracted_real + os.sep)):
                bb.fatal("duduclaw-ai-runtimes: manifest rel_path escapes archive root: %s" % rel_path)
            if not os.path.isfile(member_path) or os.path.islink(member_path):
                bb.fatal("duduclaw-ai-runtimes: missing corresponding source member: %s" % rel_path)
            actual_size = os.path.getsize(member_path)
            if actual_size != exp_size:
                bb.fatal(
                    "duduclaw-ai-runtimes: size mismatch for corresponding source member %s (expected %d, got %d)"
                    % (rel_path, exp_size, actual_size)
                )
            member_sha = sha256_of_file(member_path)
            if member_sha != exp_sha:
                bb.fatal(
                    "duduclaw-ai-runtimes: SHA-256 mismatch for corresponding source member %s (expected %s, got %s)"
                    % (rel_path, exp_sha, member_sha)
                )

            fname = os.path.basename(rel_path)
            fname_lower = fname.lower()
            if role in patch_role_tokens:
                if not fname_lower.endswith(".patch") or patch_role_tokens[role] not in fname_lower:
                    bb.fatal(
                        "duduclaw-ai-runtimes: patch role %s requires a .patch filename matching %s (got %s)"
                        % (role, patch_role_tokens[role], fname)
                    )
                with open(member_path, "rb") as pf:
                    patch_bytes = pf.read()
                if b"\x00" in patch_bytes:
                    bb.fatal("duduclaw-ai-runtimes: binary data detected in patch file %s" % rel_path)
                try:
                    patch_text = patch_bytes.decode("utf-8")
                except UnicodeDecodeError as exc:
                    bb.fatal("duduclaw-ai-runtimes: non-UTF-8 patch file %s: %s" % (rel_path, exc))
                patch_lines = patch_text.splitlines()
                has_old_hdr = any(pl.startswith("--- ") for pl in patch_lines)
                has_new_hdr = any(pl.startswith("+++ ") for pl in patch_lines)
                if not (has_old_hdr and has_new_hdr):
                    bb.fatal(
                        "duduclaw-ai-runtimes: patch file %s is not a valid unified diff (missing '--- ' / '+++ ' headers)"
                        % rel_path
                    )
            else:
                allowed_exts = (".tar.gz", ".tar.xz", ".tar.bz2") if role in archive_role_tokens else (".tar.gz", ".tar.xz", ".tar.bz2", ".tgz")
                if not fname_lower.endswith(allowed_exts):
                    bb.fatal(
                        "duduclaw-ai-runtimes: source archive role %s must use %s (got %s)"
                        % (role, "/".join(allowed_exts), fname)
                    )
                if role in archive_role_tokens and archive_role_tokens[role] not in fname_lower:
                    bb.fatal(
                        "duduclaw-ai-runtimes: source archive filename %s does not match role %s (expected token %s)"
                        % (fname, role, archive_role_tokens[role])
                    )
                ver_token = re.sub(r"-[A-Za-z0-9].*$", "", version) if role == "libvips" else version
                if ver_token not in fname:
                    bb.fatal(
                        "duduclaw-ai-runtimes: source archive filename %s does not match declared version %s for role %s"
                        % (fname, version, role)
                    )
                try:
                    with tarfile.open(member_path, "r:*") as tf:
                        regular_nonempty = 0
                        for tm in tf.getmembers():
                            if tm.name.startswith("/") or ".." in PurePosixPath(tm.name).parts:
                                bb.fatal(
                                    "duduclaw-ai-runtimes: path traversal member inside source archive %s: %s"
                                    % (rel_path, tm.name)
                                )
                            if tm.issym() or tm.islnk():
                                if tm.linkname.startswith("/"):
                                    bb.fatal(
                                        "duduclaw-ai-runtimes: absolute link target inside source archive %s: %s -> %s"
                                        % (rel_path, tm.name, tm.linkname)
                                    )
                                base_dir = posixpath.dirname(tm.name) if tm.issym() else ""
                                resolved_link = posixpath.normpath(posixpath.join(base_dir, tm.linkname))
                                if resolved_link == ".." or resolved_link.startswith("../") or resolved_link.startswith("/"):
                                    bb.fatal(
                                        "duduclaw-ai-runtimes: escaping link target inside source archive %s: %s -> %s"
                                        % (rel_path, tm.name, tm.linkname)
                                    )
                            tbase = posixpath.basename(tm.name.rstrip("/"))
                            if so_re.search(tbase):
                                bb.fatal(
                                    "duduclaw-ai-runtimes: embedded shared library detected inside source archive %s: %s"
                                    % (rel_path, tm.name)
                                )
                            if tm.isfile():
                                if tm.size > 0:
                                    regular_nonempty += 1
                                fstream = tf.extractfile(tm)
                                if fstream is not None and fstream.read(4) == b"\x7fELF":
                                    bb.fatal(
                                        "duduclaw-ai-runtimes: embedded ELF binary detected inside source archive %s: %s"
                                        % (rel_path, tm.name)
                                    )
                        if regular_nonempty == 0:
                            bb.fatal(
                                "duduclaw-ai-runtimes: source archive %s contains no non-empty source files"
                                % rel_path
                            )
                except (tarfile.TarError, OSError, EOFError) as exc:
                    bb.fatal(
                        "duduclaw-ai-runtimes: invalid or unreadable source archive %s: %s"
                        % (rel_path, exc)
                    )

            seen_roles.add(role)
            expected_sha_map[rel_path] = exp_sha

        missing_roles = sorted(required_roles - seen_roles)
        if missing_roles:
            bb.fatal(
                "duduclaw-ai-runtimes: SOURCES-MANIFEST.json is missing required LGPL/MPL corresponding source role(s): %s"
                % ", ".join(missing_roles)
            )

        # Cross-check SOURCES-MANIFEST.sha256 matches SOURCES-MANIFEST.json 1:1.
        manifest_sha_path = os.path.join(extracted_dir, "SOURCES-MANIFEST.sha256")
        with open(manifest_sha_path, "r", encoding="utf-8") as fh:
            sha_lines = fh.read().splitlines()
        parsed_sha_map = {}
        for sline in sha_lines:
            if len(sline) < 67 or not re.fullmatch(r"[0-9a-f]{64}", sline[:64]) or sline[64:66] not in ("  ", " *"):
                bb.fatal("duduclaw-ai-runtimes: malformed line in SOURCES-MANIFEST.sha256: %r" % (sline,))
            srel = sline[66:]
            if srel in parsed_sha_map:
                bb.fatal("duduclaw-ai-runtimes: duplicate path in SOURCES-MANIFEST.sha256: %s" % srel)
            parsed_sha_map[srel] = sline[:64]
        if parsed_sha_map != expected_sha_map:
            bb.fatal("duduclaw-ai-runtimes: SOURCES-MANIFEST.sha256 disagrees with SOURCES-MANIFEST.json")

        # (c) Recursively scan the entire extracted tree and fail closed on any
        #     ELF binary, shared library (.so/.node), symlink, or prebuilt runtime artifact.
        forbidden_names = {"node_modules", "python", "opencode", "claude", "copilot", "grok", "cursor-agent"}
        for dirpath, dirnames, filenames in os.walk(extracted_dir):
            for dname in dirnames:
                dpath = os.path.join(dirpath, dname)
                if os.path.islink(dpath):
                    bb.fatal("duduclaw-ai-runtimes: unexpected symlink directory in corresponding source archive: %s" % dpath)
                if dname in forbidden_names:
                    bb.fatal("duduclaw-ai-runtimes: corresponding source archive contains forbidden runtime directory: %s" % dpath)
            for fname in filenames:
                fpath = os.path.join(dirpath, fname)
                if fname in forbidden_names or so_re.search(fname):
                    bb.fatal("duduclaw-ai-runtimes: corresponding source archive contains forbidden binary/runtime file: %s" % fpath)
                if os.path.islink(fpath):
                    bb.fatal("duduclaw-ai-runtimes: unexpected symlink in corresponding source archive: %s" % fpath)
                with open(fpath, "rb") as fobj:
                    magic = fobj.read(4)
                if magic == b"\x7fELF":
                    bb.fatal("duduclaw-ai-runtimes: ELF binary detected inside corresponding source archive: %s" % fpath)

        bb.note("Archiving verified LGPL/MPL corresponding sources (%d members, bundle_sha256=%s) from %s" % (len(entries), main_sha, src_tarball))
        create_tarball(d, extracted_dir, "corresponding-source", outdir)
    finally:
        shutil.rmtree(stage_root, ignore_errors=True)
}

do_install() {
    tarball_name="duduclaw-ai-runtimes-${DUDUCLAW_AI_RUNTIMES_DATE}.tar.zst"
    tarball="${UNPACKDIR}/${tarball_name}"
    sha_file="${UNPACKDIR}/${tarball_name}.sha256"

    if [ ! -s "$tarball" ]; then
        bbfatal "duduclaw-ai-runtimes: missing bundle tarball $tarball (run gen-ai-runtimes-bundle.sh with DATE_TAG=${DUDUCLAW_AI_RUNTIMES_DATE})"
    fi
    if [ ! -s "$sha_file" ]; then
        bbfatal "duduclaw-ai-runtimes: missing or empty checksum sidecar $sha_file (run gen-ai-runtimes-bundle.sh with DATE_TAG=${DUDUCLAW_AI_RUNTIMES_DATE})"
    fi
    # Require exactly 1 line (no blank or extra lines) and an exact literal
    # filename match after the 64-hex SHA-256 digest and two-char separator.
    awk -v fname="${tarball_name}" '
        {
            if (NR > 1) exit 1
            if ($0 !~ /^[0-9a-f]{64} [ *]/) exit 1
            if (substr($0, 67) != fname) exit 1
        }
        END { if (NR != 1) exit 1 }
    ' "$sha_file" || \
        bbfatal "duduclaw-ai-runtimes: malformed checksum sidecar $sha_file (expected exact single sha256sum line for ${tarball_name})"
    ( cd "${UNPACKDIR}" && sha256sum -c "${tarball_name}.sha256" ) || \
        bbfatal "duduclaw-ai-runtimes: SHA-256 verification failed for $tarball against $sha_file"

    install -d ${D}${AI_RUNTIMES_DIR}
    zstd -dc "$tarball" | \
        tar -xf - --no-same-owner -C ${D}${AI_RUNTIMES_DIR} --strip-components=1

    # Fail closed if a stale tarball containing proprietary CLIs is supplied.
    for forbidden in \
        "${D}${AI_RUNTIMES_DIR}/cursor-agent" \
        "${D}${AI_RUNTIMES_DIR}/bin/cursor-agent" \
        "${D}${AI_RUNTIMES_DIR}/bin/grok" \
        "${D}${AI_RUNTIMES_DIR}/node_modules/@anthropic-ai/claude-code" \
        "${D}${AI_RUNTIMES_DIR}/node_modules/@github/copilot" \
        "${D}${AI_RUNTIMES_DIR}/node_modules/.bin/claude" \
        "${D}${AI_RUNTIMES_DIR}/node_modules/.bin/copilot"; do
        if [ -e "$forbidden" ] || [ -L "$forbidden" ]; then
            bbfatal "duduclaw-ai-runtimes: forbidden proprietary runtime artifact found in bundle: $forbidden"
        fi
    done

    # Fail closed if any of the five open-source CLI entry points is missing,
    # empty, a broken symlink, or not executable.
    for required_entry in \
        "${D}${AI_RUNTIMES_DIR}/node_modules/.bin/codex" \
        "${D}${AI_RUNTIMES_DIR}/node_modules/.bin/qwen" \
        "${D}${AI_RUNTIMES_DIR}/node_modules/.bin/kimi" \
        "${D}${AI_RUNTIMES_DIR}/bin/opencode" \
        "${D}${AI_RUNTIMES_DIR}/python/bin/vibe"; do
        if [ ! -f "$required_entry" ] || [ ! -s "$required_entry" ] || [ ! -x "$required_entry" ]; then
            bbfatal "duduclaw-ai-runtimes: missing, empty, or non-executable open-source CLI entry point in bundle: $required_entry"
        fi
    done

    # Fail closed if manifest or transitive/copyleft license sidecars are missing.
    for required_meta in \
        "${D}${AI_RUNTIMES_DIR}/MANIFEST.txt" \
        "${D}${AI_RUNTIMES_DIR}/LICENSES/THIRD-PARTY-INDEX.txt" \
        "${D}${AI_RUNTIMES_DIR}/LICENSES/COPYLEFT-NOTICE.txt" \
        "${D}${AI_RUNTIMES_DIR}/LICENSES/opencode-LICENSE"; do
        if [ ! -s "$required_meta" ]; then
            bbfatal "duduclaw-ai-runtimes: missing or empty required compliance file: $required_meta (regenerate bundle with updated gen-ai-runtimes-bundle.sh)"
        fi
    done
    for required_dir in \
        "${D}${AI_RUNTIMES_DIR}/LICENSES/npm-transitive" \
        "${D}${AI_RUNTIMES_DIR}/LICENSES/python-transitive"; do
        if [ ! -d "$required_dir" ] || [ -z "$(ls -A "$required_dir" 2>/dev/null)" ]; then
            bbfatal "duduclaw-ai-runtimes: missing or empty transitive license directory: $required_dir"
        fi
    done

    # Install recipe-level LICENSE-MANIFEST inside /opt/duduclaw/runtimes/LICENSES/.
    install -m 0644 ${UNPACKDIR}/LICENSE-MANIFEST ${D}${AI_RUNTIMES_DIR}/LICENSES/LICENSE-MANIFEST

    install -d ${D}${libexecdir}/duduclaw
    install -m 0755 ${UNPACKDIR}/duduclaw-runtime-exec ${D}${libexecdir}/duduclaw/duduclaw-runtime-exec

    # Prebuilt Linux x86-64 ELF binaries in the bundle (e.g. opencode) carry
    # PT_INTERP /lib64/ld-linux-x86-64.so.2 while this non-usrmerge glibc
    # installs the dynamic loader at /lib/ld-linux-x86-64.so.2.
    install -d ${D}/lib64
    ln -sf ../lib/ld-linux-x86-64.so.2 ${D}/lib64/ld-linux-x86-64.so.2

    install -d ${D}${bindir}
    for cli in ${AI_RUNTIME_CLIS}; do
        ln -sf ../libexec/duduclaw/duduclaw-runtime-exec ${D}${bindir}/$cli
    done
}

FILES:${PN} += " \
    ${AI_RUNTIMES_DIR} \
    ${libexecdir}/duduclaw/duduclaw-runtime-exec \
    /lib64 \
"

RDEPENDS:${PN} += "nodejs python3-core python3-modules bash ca-certificates curl"
RDEPENDS:${PN} += "util-linux-setpriv util-linux-setsid"
