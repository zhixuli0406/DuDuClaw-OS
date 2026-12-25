#!/usr/bin/env bash
# Host-side generator for duduclaw-ai-runtimes-<YYYYMMDD>.tar.zst and its
# companion copyleft corresponding-source archive
# duduclaw-ai-runtimes-<YYYYMMDD>-copyleft-sources.tar.zst (+ .sha256 sidecars).
#
# This file lives next to the .bb (not under files/) so bitbake never runs it.
# Producing the bundle requires live network access to npmjs.org, PyPI,
# GitHub Releases, download.gnome.org, and cairographics.org inside a
# linux/amd64 container.
#
# HOW TO RUN (from the repo root, on any host with Docker):
#
#   docker run --rm --platform linux/amd64 \
#     -e DATE_TAG=20261225 \
#     -v "$PWD/meta-duduclaw/recipes-duduclaw/duduclaw-ai-runtimes:/gen" \
#     -v "$PWD/meta-duduclaw/recipes-duduclaw/duduclaw-ai-runtimes/files:/out" \
#     -w /gen node:22-bookworm \
#     bash /gen/gen-ai-runtimes-bundle.sh 2>&1 | tee gen-ai-runtimes-bundle-$(date +%F).log
#
# `--platform linux/amd64` is required: npm optionalDependencies resolve per
# host platform/arch, OpenCode is fetched for linux-x64, and Python wheels are
# pinned to cp314 / manylinux_2_28_x86_64 to match the appliance's Python 3.14.
#
# WHAT IT PRODUCES:
#   1) duduclaw-ai-runtimes-<YYYYMMDD>.tar.zst (+ .sha256):
#      node_modules/   npm --omit=dev tree for the 3 open-source Node CLIs
#      package.json    + package-lock.json (exact resolution for reproducibility)
#      bin/            opencode linux-x64 release binary
#      python/         `pip install --target` tree for mistral-vibe (cp314 wheels)
#      LICENSES/       top-level and full recursive transitive npm/PyPI LICENSE,
#                      COPYING & NOTICE texts (including vendor/ripgrep/COPYING),
#                      THIRD-PARTY-INDEX.txt, COPYLEFT-NOTICE.txt, copyleft-deps.json
#      MANIFEST.txt    pinned versions, source URLs, sha256 checksums, sizes
#   2) duduclaw-ai-runtimes-<YYYYMMDD>-copyleft-sources.tar.zst (+ .sha256):
#      Complete pinned corresponding source archives and external patches for
#      every LGPL/MPL transitive dependency -- including sharp-libvips build repo,
#      all statically linked LGPL/MPL libraries in sharp-libvips build/posix.sh
#      (glib + glib-without-gregex.patch, libexif, libheif, cairo, fribidi,
#      pango, librsvg, libvips + libvips-cpp-soversion.patch), and certifi
#      (MPL-2.0) -- indexed with machine-verifiable SOURCES-MANIFEST.json,
#      SOURCES-MANIFEST.sha256, and SOURCES-MANIFEST.txt.
#
# Proprietary commercial CLIs are intentionally excluded from the shipping
# bundle and are installed online by the user through Dashboard or CLI under
# each vendor's terms.
set -euo pipefail

DATE_TAG="${DATE_TAG:-$(date +%Y%m%d)}"
OUT_DIR="${OUT_DIR:-/out}"
WORK="${WORK:-/srv/bundle}"
ROOT="$WORK/duduclaw-ai-runtimes"
COPYLEFT_ROOT="$WORK/duduclaw-ai-runtimes-copyleft-sources"
TARBALL_NAME="duduclaw-ai-runtimes-${DATE_TAG}.tar.zst"
COPYLEFT_TARBALL_NAME="duduclaw-ai-runtimes-${DATE_TAG}-copyleft-sources.tar.zst"
TARBALL="$OUT_DIR/$TARBALL_NAME"
COPYLEFT_TARBALL="$OUT_DIR/$COPYLEFT_TARBALL_NAME"
STAGE_DIR=""

cleanup_stage() {
    if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
        rm -rf "$STAGE_DIR"
    fi
}
trap cleanup_stage EXIT

# Pinned open-source CLI versions. Refresh by bumping explicitly and auditing
# the resulting MANIFEST.txt, LICENSES/THIRD-PARTY-INDEX.txt,
# LICENSES/COPYLEFT-NOTICE.txt, and SOURCES-MANIFEST.json.
V_CODEX="${V_CODEX:-0.153.4}"
V_QWEN="${V_QWEN:-0.23.0}"
V_KIMI="${V_KIMI:-0.41.0}"
V_VIBE="${V_VIBE:-2.25.0}"
V_OPENCODE="${V_OPENCODE:-1.18.29}"

MANIFEST="$ROOT/MANIFEST.txt"

log() { printf '\n==> %s\n' "$*"; }
note() { printf '%s\n' "$*" >>"$MANIFEST"; }
sha_of() { sha256sum "$1" | cut -d' ' -f1; }

log "[0/7] tooling"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y --no-install-recommends \
    ca-certificates curl zstd unzip python3 python3-pip python3-venv >/dev/null
node --version
npm --version
python3 --version

rm -rf "$WORK"
mkdir -p "$ROOT/bin" "$ROOT/LICENSES" "$COPYLEFT_ROOT" "$OUT_DIR"
STAGE_DIR="$(mktemp -d "${OUT_DIR}/.duduclaw-ai-runtimes-stage.XXXXXX")"
: >"$MANIFEST"
note "duduclaw-ai-runtimes bundle (open-source 5-CLI set) -- generated $(date -u +%Y-%m-%dT%H:%M:%SZ) by gen-ai-runtimes-bundle.sh"
note "host: $(uname -srm) | node $(node --version) | npm $(npm --version) | python $(python3 --version 2>&1)"
note "install prefix on the appliance: /opt/duduclaw/runtimes"
note "policy: open-source CLIs only (codex, qwen, kimi, opencode, vibe); commercial CLIs install online via Dashboard/CLI"
note ""
note "== Node CLIs (npm install --omit=dev) =="

# --------------------------------------------------------------------------
# 1. Open-source Node CLIs (codex, qwen, kimi)
# --------------------------------------------------------------------------
log "[1/7] npm install (three open-source Node CLIs)"
cd "$ROOT"
cat >package.json <<EOF
{
  "name": "duduclaw-ai-runtimes",
  "version": "0.0.0",
  "private": true,
  "description": "Vendored open-source AI coding CLIs for DuDuClaw OS (/opt/duduclaw/runtimes)",
  "license": "(Apache-2.0 AND MIT AND MPL-2.0 AND (MPL-1.1 OR LGPL-2.1-only) AND LGPL-2.1-or-later AND LGPL-3.0-or-later)"
}
EOF
npm install --omit=dev --no-audit --no-fund --loglevel=warn \
    "@openai/codex@${V_CODEX}" \
    "@qwen-code/qwen-code@${V_QWEN}" \
    "@moonshot-ai/kimi-code@${V_KIMI}"

for spec in \
    "@openai/codex:codex" \
    "@qwen-code/qwen-code:qwen" \
    "@moonshot-ai/kimi-code:kimi"; do
    pkg="${spec%%:*}"
    cli="${spec##*:}"
    pkg_json="$ROOT/node_modules/$pkg/package.json"
    ver="$(node -e 'const p = require(process.argv[1]); process.stdout.write(String(p.version || ""));' "$pkg_json")"
    lic="$(node -e 'const p = require(process.argv[1]); process.stdout.write(String(p.license || "SEE-PACKAGE-LICENSE"));' "$pkg_json")"
    note "npm  $pkg@$ver  cli=$cli  license=$lic  https://registry.npmjs.org/${pkg}/-/$(basename "$pkg")-${ver}.tgz"
    for cand in LICENSE LICENSE.md LICENSE.txt LICENCE License.md license.md COPYING NOTICE NOTICE.md NOTICE.txt; do
        if [ -f "$ROOT/node_modules/$pkg/$cand" ]; then
            cp "$ROOT/node_modules/$pkg/$cand" "$ROOT/LICENSES/npm-${cli}-${cand}"
        fi
    done
done
note ""

# --------------------------------------------------------------------------
# 2. OpenCode (MIT, github.com/anomalyco/opencode)
# --------------------------------------------------------------------------
log "[2/7] OpenCode"
note "== Open-source binaries (bin/) =="
oc_url="https://github.com/anomalyco/opencode/releases/download/v${V_OPENCODE}/opencode-linux-x64.tar.gz"
curl -fsSL -m 900 "$oc_url" -o /tmp/opencode.tgz
rm -rf /tmp/oc
mkdir -p /tmp/oc
tar -xzf /tmp/opencode.tgz -C /tmp/oc
found="$(find /tmp/oc -maxdepth 2 -type f -name opencode | head -1)"
if [ -z "$found" ]; then
    echo "ERROR: no 'opencode' binary found inside $oc_url" >&2
    exit 1
fi
install -m 0755 "$found" "$ROOT/bin/opencode"
note "bin  opencode v${V_OPENCODE}  license=MIT (github.com/anomalyco/opencode)"
note "     url=$oc_url"
note "     sha256(tar.gz)=$(sha_of /tmp/opencode.tgz)  sha256(binary)=$(sha_of "$ROOT/bin/opencode")  size=$(stat -c%s "$ROOT/bin/opencode")"
curl -fsSL -m 60 "https://raw.githubusercontent.com/anomalyco/opencode/v${V_OPENCODE}/LICENSE" \
    -o "$ROOT/LICENSES/opencode-LICENSE"
note ""

# --------------------------------------------------------------------------
# 3. Mistral Vibe (Python, Apache-2.0)
# --------------------------------------------------------------------------
log "[3/7] mistral-vibe (pip --target, cp314/manylinux_2_28_x86_64)"
note "== Python runtime (python/) =="
if pip3 install --break-system-packages --quiet --upgrade pip >/dev/null 2>&1 || true; then :; fi
python3 -m pip install \
    --target "$ROOT/python" \
    --platform manylinux_2_17_x86_64 \
    --platform manylinux2014_x86_64 \
    --platform manylinux_2_28_x86_64 \
    --python-version 3.14 \
    --implementation cp \
    --only-binary=:all: \
    --no-warn-script-location \
    --break-system-packages \
    "mistral-vibe==${V_VIBE}" >/tmp/pip.log 2>&1 || {
    tail -40 /tmp/pip.log >&2 || true
    exit 1
}

if [ -d "$ROOT/python/bin" ]; then
    for f in "$ROOT/python/bin"/*; do
        [ -f "$f" ] || continue
        head -c2 "$f" | grep -q '#!' && sed -i '1s|^#!.*$|#!/usr/bin/python3|' "$f" && chmod 0755 "$f"
    done
fi
vibe_entry="$(ls "$ROOT/python/bin" 2>/dev/null | tr '\n' ' ')"
note "pip  mistral-vibe==${V_VIBE}  license=Apache-2.0  https://pypi.org/project/mistral-vibe/${V_VIBE}/"
note "     target=/opt/duduclaw/runtimes/python  console-scripts: ${vibe_entry:-<none>}"
note "     packages=$(find "$ROOT/python" -maxdepth 1 -name '*.dist-info' | wc -l)  size=$(du -sb "$ROOT/python" | cut -f1) bytes"
for d in "$ROOT/python"/mistral_vibe-*.dist-info; do
    [ -d "$d" ] || continue
    for lf in "$d"/LICENSE* "$d"/NOTICE* "$d"/licenses/*; do
        [ -f "$lf" ] && cp "$lf" "$ROOT/LICENSES/mistral-vibe-$(basename "$lf")"
    done
done
note ""

# --------------------------------------------------------------------------
# 4. Prune non-executable fallback payload
# --------------------------------------------------------------------------
# @img/sharp-wasm32 is a WASM fallback unused when @img/sharp-linux-x64 is
# present.
log "[4/7] prune non-executable payload"
note "== Pruned =="
for victim in "node_modules/@img/sharp-wasm32"; do
    if [ -e "$ROOT/$victim" ]; then
        sz="$(du -sb "$ROOT/$victim" | cut -f1)"
        rm -rf "$ROOT/$victim"
        note "pruned: $victim ($sz bytes)"
    fi
done
note ""

# --------------------------------------------------------------------------
# 5. Collect transitive npm and PyPI LICENSE / COPYING / NOTICE files
# --------------------------------------------------------------------------
log "[5/7] collect recursive transitive npm and PyPI LICENSE / COPYING / NOTICE texts"
note "== Transitive dependency licenses (LICENSES/THIRD-PARTY-INDEX.txt) =="
python3 - "$ROOT" <<'PYEOF' >>"$MANIFEST"
import email
import json
import os
import re
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1])
licenses_root = root / "LICENSES"
npm_out = licenses_root / "npm-transitive"
py_out = licenses_root / "python-transitive"
npm_out.mkdir(parents=True, exist_ok=True)
py_out.mkdir(parents=True, exist_ok=True)

NOTICE_RE = re.compile(
    r"^(license|licence|copying|notice|patents|unlicense|third[_-]?party[_-]?notices?)([._-].*)?$",
    re.IGNORECASE,
)
DISALLOWED_LICENSE_RE = re.compile(
    r"(?<![A-Za-z0-9])(proprietary|unlicensed|(?:a?gpl)(?:-[0-9]|[^A-Za-z0-9]|$))",
    re.IGNORECASE,
)
WEAK_COPYLEFT_RE = re.compile(
    r"(?<![A-Za-z0-9])(lgpl(?:-[0-9][^,\s)]*)?|lesser general public license|mpl[- ]?2(?:\.0)?|mozilla public license|epl|cddl)",
    re.IGNORECASE,
)


def sanitize(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9._+-]+", "__", name.strip())


def format_npm_license(pkg_json: dict) -> str:
    lic = pkg_json.get("license")
    if isinstance(lic, str) and lic.strip():
        return lic.strip()
    if isinstance(lic, dict) and lic.get("type"):
        return str(lic["type"]).strip()
    lics = pkg_json.get("licenses")
    if isinstance(lics, list):
        parts = []
        for item in lics:
            if isinstance(item, dict) and item.get("type"):
                parts.append(str(item["type"]).strip())
            elif isinstance(item, str) and item.strip():
                parts.append(item.strip())
        if parts:
            return " OR ".join(parts)
    return "UNSPECIFIED"


def extract_npm_source_url(pkg_json: dict, name: str, version: str) -> str:
    repo = pkg_json.get("repository")
    if isinstance(repo, str) and repo.strip():
        return repo.strip()
    if isinstance(repo, dict) and repo.get("url"):
        return str(repo["url"]).strip()
    homepage = pkg_json.get("homepage")
    if isinstance(homepage, str) and homepage.strip():
        return homepage.strip()
    return f"https://www.npmjs.com/package/{name}/v/{version}"


def collect_package_notice_files(pkg_dir: Path, dest_dir: Path) -> set[str]:
    """Recursively collect license/copying/notice files inside pkg_dir, skipping nested node_modules."""
    collected: set[str] = set()
    for dirpath, dirnames, filenames in os.walk(pkg_dir):
        dirnames[:] = sorted(
            d for d in dirnames if d != "node_modules" and not d.startswith(".")
        )
        cur = Path(dirpath)
        for fname in sorted(filenames):
            if not NOTICE_RE.match(fname):
                continue
            src = cur / fname
            if not src.is_file():
                continue
            rel = src.relative_to(pkg_dir)
            target = dest_dir / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            if not target.exists():
                shutil.copy2(src, target)
            collected.add(str(target.relative_to(licenses_root)))
    return collected


def walk_node_modules(nm_dir: Path, records: dict) -> None:
    if not nm_dir.is_dir():
        return
    for entry in sorted(nm_dir.iterdir()):
        if entry.name.startswith(".") or not entry.is_dir():
            continue
        pkg_dirs = []
        if entry.name.startswith("@"):
            pkg_dirs.extend(sorted(p for p in entry.iterdir() if p.is_dir()))
        else:
            pkg_dirs.append(entry)
        for pkg_dir in pkg_dirs:
            pkg_json_path = pkg_dir / "package.json"
            if pkg_json_path.is_file():
                try:
                    data = json.loads(pkg_json_path.read_text(encoding="utf-8", errors="replace"))
                except Exception:
                    data = {}
                name = str(data.get("name") or pkg_dir.relative_to(nm_dir))
                version = str(data.get("version") or "0.0.0")
                lic_expr = format_npm_license(data)
                src_url = extract_npm_source_url(data, name, version)
                key = (name, version)
                dest_dir = npm_out / f"{sanitize(name)}@{sanitize(version)}"
                copied = records.get(
                    key,
                    {
                        "license": lic_expr,
                        "url": src_url,
                        "pkg_dir": str(pkg_dir),
                        "files": set(),
                    },
                )
                copied["files"].update(collect_package_notice_files(pkg_dir, dest_dir))
                records[key] = copied
            nested_nm = pkg_dir / "node_modules"
            if nested_nm.is_dir():
                walk_node_modules(nested_nm, records)


def extract_python_source_url(msg, name: str, version: str) -> str:
    home = (msg.get("Home-page") or "").strip()
    if home and home.upper() != "UNKNOWN":
        return home
    for pu in msg.get_all("Project-URL", []):
        if "," in pu:
            _, url = pu.split(",", 1)
            url = url.strip()
            if url:
                return url
    return f"https://pypi.org/project/{name}/{version}/"


def collect_python(py_dir: Path) -> dict:
    records = {}
    if not py_dir.is_dir():
        return records
    for dist in sorted(py_dir.glob("*.dist-info")):
        if not dist.is_dir():
            continue
        meta_path = dist / "METADATA"
        name = dist.name[:-len(".dist-info")]
        version = "0.0.0"
        lic_expr = "UNSPECIFIED"
        src_url = f"https://pypi.org/project/{name}/"
        embedded_lic_text = ""
        if meta_path.is_file():
            msg = email.message_from_string(meta_path.read_text(encoding="utf-8", errors="replace"))
            name = (msg.get("Name") or name).strip()
            version = (msg.get("Version") or version).strip()
            src_url = extract_python_source_url(msg, name, version)
            expr = (msg.get("License-Expression") or "").strip()
            raw_lic = (msg.get("License") or "").strip()
            classifiers = [
                c.split("License ::", 1)[1].strip()
                for c in msg.get_all("Classifier", [])
                if "License ::" in c
            ]
            if raw_lic and ("\n" in raw_lic or len(raw_lic) > 120):
                embedded_lic_text = raw_lic
            if expr:
                lic_expr = expr
            elif raw_lic and "\n" not in raw_lic and len(raw_lic) <= 120 and raw_lic.upper() != "UNKNOWN":
                lic_expr = raw_lic
            elif classifiers:
                lic_expr = "; ".join(classifiers)
        dest_dir = py_out / f"{sanitize(name)}@{sanitize(version)}"
        files: set[str] = set()
        for subfile in sorted(dist.rglob("*")):
            if not subfile.is_file():
                continue
            rel = subfile.relative_to(dist)
            in_licenses_dir = any(part.lower() == "licenses" for part in rel.parts[:-1])
            if in_licenses_dir or NOTICE_RE.match(subfile.name):
                target = dest_dir / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(subfile, target)
                files.add(str(target.relative_to(licenses_root)))
        if embedded_lic_text and not files:
            dest_dir.mkdir(parents=True, exist_ok=True)
            target = dest_dir / "METADATA-LICENSE.txt"
            target.write_text(embedded_lic_text + "\n", encoding="utf-8")
            files.add(str(target.relative_to(licenses_root)))
        records[(name, version)] = {
            "license": lic_expr,
            "url": src_url,
            "pkg_dir": str(dist),
            "files": files,
        }
    return records


npm_records = {}
walk_node_modules(root / "node_modules", npm_records)
py_records = collect_python(root / "python")

disallowed = []
weak_copyleft = []

for ecosystem, recs in (("npm", npm_records), ("pip", py_records)):
    for (name, ver), info in sorted(recs.items()):
        lic = info["license"]
        if DISALLOWED_LICENSE_RE.search(lic):
            disallowed.append(f"{ecosystem} {name}@{ver} license={lic}")
        if WEAK_COPYLEFT_RE.search(lic):
            weak_copyleft.append(
                {
                    "ecosystem": ecosystem,
                    "name": name,
                    "version": ver,
                    "license": lic,
                    "url": info["url"],
                    "pkg_dir": info["pkg_dir"],
                    "files": sorted(info["files"]),
                }
            )

if disallowed:
    sys.exit(
        "ERROR: disallowed proprietary or strong-copyleft dependency detected in open-source bundle: "
        + "; ".join(disallowed)
    )

index_lines = [
    "duduclaw-ai-runtimes -- Third-Party Transitive Dependency License & Notice Index",
    "================================================================================",
    "",
    "== npm transitive dependencies ==",
]
npm_files = 0
for (name, ver), info in sorted(npm_records.items()):
    flist = sorted(info["files"])
    npm_files += len(flist)
    files_str = ", ".join(flist) if flist else "(no standalone license/notice file in package)"
    index_lines.append(f"npm  {name}@{ver}  license={info['license']}  files={files_str}")

index_lines.extend(["", "== Python transitive dependencies =="])
py_files = 0
for (name, ver), info in sorted(py_records.items()):
    flist = sorted(info["files"])
    py_files += len(flist)
    files_str = ", ".join(flist) if flist else "(no standalone license/notice file in dist-info)"
    index_lines.append(f"pip  {name}=={ver}  license={info['license']}  files={files_str}")

(licenses_root / "THIRD-PARTY-INDEX.txt").write_text("\n".join(index_lines) + "\n", encoding="utf-8")

copyleft_lines = [
    "duduclaw-ai-runtimes -- Weak-Copyleft Transitive Dependency Notice (MPL-1.1/2.0 & LGPL-2.1/3.0)",
    "==============================================================================================",
    "",
    "Components listed below are redistributed unmodified in their original open-source form.",
    "Corresponding source code and external build patches for every LGPL/MPL component --",
    "including all LGPL/MPL libraries statically linked into @img/sharp-libvips-linux-x64",
    "(glib + glib-without-gregex.patch, libexif, libheif, cairo under MPL-1.1 OR LGPL-2.1-only,",
    "fribidi, pango, librsvg, and libvips + libvips-cpp-soversion.patch) as well as certifi",
    "(MPL-2.0) -- are packaged in duduclaw-ai-runtimes-<YYYYMMDD>-copyleft-sources.tar.zst,",
    "cryptographically bound to the runtime bundle via bundle_sha256 in SOURCES-MANIFEST.json",
    "and SOURCES-MANIFEST.sha256, and covered by /usr/share/licenses/duduclaw-os/WRITTEN-OFFER.txt.",
    "Full license texts on the image: /usr/share/common-licenses/generic_MPL-1.1,",
    "/usr/share/common-licenses/generic_LGPL-2.1-only,",
    "/usr/share/common-licenses/generic_LGPL-2.1-or-later, and",
    "/usr/share/common-licenses/generic_LGPL-3.0-or-later.",
    "",
]
if weak_copyleft:
    for item in weak_copyleft:
        files_str = ", ".join(item["files"]) if item["files"] else "(see METADATA in dist-info)"
        copyleft_lines.append(
            f"{item['ecosystem']}  {item['name']}@{item['version']}  "
            f"license={item['license']}  source={item['url']}  files={files_str}"
        )
else:
    copyleft_lines.append("(none detected in this bundle)")
(licenses_root / "COPYLEFT-NOTICE.txt").write_text("\n".join(copyleft_lines) + "\n", encoding="utf-8")
(licenses_root / "copyleft-deps.json").write_text(
    json.dumps(weak_copyleft, indent=2) + "\n",
    encoding="utf-8",
)

print(
    f"collected transitive notices: npm_packages={len(npm_records)} npm_files={npm_files} "
    f"python_packages={len(py_records)} python_files={py_files} "
    f"weak_copyleft={len(weak_copyleft)}"
)
PYEOF
note ""

# --------------------------------------------------------------------------
# 6. Measure and stage main runtime bundle (packed first so its real SHA-256
#    is cryptographically bound inside companion SOURCES-MANIFEST.json)
# --------------------------------------------------------------------------
log "[6/7] measure + stage main runtime bundle"
note "== Sizes =="
for d in node_modules bin python LICENSES; do
    [ -e "$ROOT/$d" ] || continue
    note "$(du -sh "$ROOT/$d" | sed "s|$ROOT/||")"
done
note "total uncompressed: $(du -sh "$ROOT" | cut -f1)"
du -sh "$ROOT"/* || true

STAGED_TARBALL="$STAGE_DIR/$TARBALL_NAME"
STAGED_TARBALL_SHA="$STAGE_DIR/${TARBALL_NAME}.sha256"
STAGED_COPYLEFT_TARBALL="$STAGE_DIR/$COPYLEFT_TARBALL_NAME"
STAGED_COPYLEFT_SHA="$STAGE_DIR/${COPYLEFT_TARBALL_NAME}.sha256"

cd "$WORK"
tar --no-xattrs -cf - duduclaw-ai-runtimes | zstd -12 -T0 -f -o "$STAGED_TARBALL"
(
    cd "$STAGE_DIR"
    sha256sum "$TARBALL_NAME" >"${TARBALL_NAME}.sha256"
    sha256sum -c "${TARBALL_NAME}.sha256"
)
BUNDLE_SHA256="$(sha_of "$STAGED_TARBALL")"

# --------------------------------------------------------------------------
# 7. Fetch, verify, and stage complete LGPL/MPL corresponding source code
#    and external patches, bound to BUNDLE_SHA256, then atomically publish
#    all four output files into OUT_DIR
# --------------------------------------------------------------------------
log "[7/7] fetch, verify, and stage complete LGPL/MPL corresponding sources and patches"
python3 - "$ROOT" "$COPYLEFT_ROOT" "$DATE_TAG" "$TARBALL_NAME" "$BUNDLE_SHA256" <<'PYEOF'
import base64
import hashlib
import json
import re
import shutil
import sys
import tarfile
import urllib.parse
import urllib.request
from pathlib import Path

root = Path(sys.argv[1])
out_root = Path(sys.argv[2])
bundle_date = sys.argv[3]
bundle_filename = sys.argv[4]
bundle_sha256 = sys.argv[5]
if not re.fullmatch(r"[0-9a-f]{64}", bundle_sha256):
    sys.exit(f"ERROR: invalid bundle_sha256 argument: {bundle_sha256!r}")
deps_file = root / "LICENSES/copyleft-deps.json"
if not deps_file.is_file():
    sys.exit(f"ERROR: missing {deps_file}")

deps = json.loads(deps_file.read_text(encoding="utf-8"))
sources_dir = out_root / "sources"
sources_dir.mkdir(parents=True, exist_ok=True)


def sanitize(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9._+-]+", "__", name.strip())


def without_patch(ver: str) -> str:
    return re.sub(r"\.[0-9]+$", "", ver.strip())


def without_prerelease(ver: str) -> str:
    return re.sub(r"-[A-Za-z0-9].*$", "", ver.strip())


def fetch_json(url: str) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": "duduclaw-os-compliance-archiver/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_file(url: str, dest: Path) -> tuple[str, int]:
    req = urllib.request.Request(url, headers={"User-Agent": "duduclaw-os-compliance-archiver/1.0"})
    h = hashlib.sha256()
    size = 0
    with urllib.request.urlopen(req, timeout=300) as resp, dest.open("wb") as fh:
        while True:
            chunk = resp.read(1024 * 1024)
            if not chunk:
                break
            fh.write(chunk)
            h.update(chunk)
            size += len(chunk)
    if size == 0:
        sys.exit(f"ERROR: downloaded empty corresponding source archive from {url}")
    return h.hexdigest(), size


def read_sharp_libvips_metadata(sharp_libvips_tgz: Path) -> tuple[dict[str, str], str]:
    versions: dict[str, str] = {}
    posix_sh = ""
    with tarfile.open(sharp_libvips_tgz, "r:*") as tf:
        for member in tf.getmembers():
            if not member.isfile():
                continue
            if member.name.endswith("/versions.properties") or member.name == "versions.properties":
                fobj = tf.extractfile(member)
                if fobj is not None:
                    for raw in fobj.read().decode("utf-8", errors="replace").splitlines():
                        line = raw.strip()
                        if "=" in line and not line.startswith("#"):
                            k, v = line.split("=", 1)
                            versions[k.strip()] = v.strip()
            elif member.name.endswith("/build/posix.sh") or member.name == "build/posix.sh":
                fobj = tf.extractfile(member)
                if fobj is not None:
                    posix_sh = fobj.read().decode("utf-8", errors="replace")
    if not versions or not posix_sh:
        sys.exit(f"ERROR: failed to read versions.properties or build/posix.sh from {sharp_libvips_tgz}")
    return versions, posix_sh


def extract_patch_url(posix_sh: str, patch_filename: str) -> str:
    pattern = re.compile(rf"(https://[^\s\"']+{re.escape(patch_filename)})")
    match = pattern.search(posix_sh)
    if not match:
        sys.exit(f"ERROR: external patch URL for {patch_filename} not found in sharp-libvips build/posix.sh")
    return match.group(1)


entries = []


def record_entry(
    component: str,
    ecosystem: str,
    parent_package: str,
    version: str,
    license_expr: str,
    role: str,
    url: str,
    dest: Path,
    sha256_hex: str,
    size: int,
) -> None:
    entries.append(
        {
            "component": component,
            "ecosystem": ecosystem,
            "parent_package": parent_package,
            "version": version,
            "license": license_expr,
            "role": role,
            "url": url,
            "rel_path": dest.relative_to(out_root).as_posix(),
            "size": size,
            "sha256": sha256_hex,
        }
    )


for item in deps:
    eco = item["ecosystem"]
    name = item["name"]
    ver = item["version"]
    lic = item["license"]
    pkg_out = sources_dir / f"{eco}-{sanitize(name)}@{sanitize(ver)}"
    pkg_out.mkdir(parents=True, exist_ok=True)

    if eco == "npm" and name.startswith("@img/sharp-libvips-"):
        # 1) Fetch pinned lovell/sharp-libvips build repo (scripts + versions.properties + notices).
        slv_url = f"https://github.com/lovell/sharp-libvips/archive/refs/tags/v{ver}.tar.gz"
        slv_dest = pkg_out / f"sharp-libvips-v{ver}.tar.gz"
        slv_sha, slv_sz = download_file(slv_url, slv_dest)
        record_entry(
            "sharp-libvips", eco, name, ver, "Apache-2.0",
            "sharp-libvips-build-repo", slv_url, slv_dest, slv_sha, slv_sz,
        )

        versions, posix_sh = read_sharp_libvips_metadata(slv_dest)
        required_ver_keys = (
            "VERSION_GLIB",
            "VERSION_EXIF",
            "VERSION_HEIF",
            "VERSION_CAIRO",
            "VERSION_FRIBIDI",
            "VERSION_PANGO",
            "VERSION_RSVG",
            "VERSION_VIPS",
        )
        missing_keys = [k for k in required_ver_keys if not versions.get(k)]
        if missing_keys:
            sys.exit(f"ERROR: missing version keys in sharp-libvips versions.properties: {missing_keys}")

        # 2) Fetch every LGPL/MPL library statically linked into libvips-cpp.so
        #    on linux-x64 per sharp-libvips build/posix.sh and upstream COPYING texts.
        v_glib = versions["VERSION_GLIB"]
        v_exif = versions["VERSION_EXIF"]
        v_heif = versions["VERSION_HEIF"]
        v_cairo = versions["VERSION_CAIRO"]
        v_fribidi = versions["VERSION_FRIBIDI"]
        v_pango = versions["VERSION_PANGO"]
        v_rsvg = versions["VERSION_RSVG"]
        v_vips = versions["VERSION_VIPS"]

        sharp_copyleft_components = [
            (
                "glib", v_glib, "LGPL-2.1-or-later", "glib",
                f"https://download.gnome.org/sources/glib/{without_patch(v_glib)}/glib-{v_glib}.tar.xz",
                f"glib-{v_glib}.tar.xz",
            ),
            (
                "libexif", v_exif, "LGPL-2.1-or-later", "libexif",
                f"https://github.com/libexif/libexif/releases/download/v{v_exif}/libexif-{v_exif}.tar.xz",
                f"libexif-{v_exif}.tar.xz",
            ),
            (
                "libheif", v_heif, "LGPL-3.0-or-later", "libheif",
                f"https://github.com/strukturag/libheif/releases/download/v{v_heif}/libheif-{v_heif}.tar.gz",
                f"libheif-{v_heif}.tar.gz",
            ),
            (
                "cairo", v_cairo, "MPL-1.1 OR LGPL-2.1-only", "cairo",
                f"https://cairographics.org/releases/cairo-{v_cairo}.tar.xz",
                f"cairo-{v_cairo}.tar.xz",
            ),
            (
                "fribidi", v_fribidi, "LGPL-2.1-or-later", "fribidi",
                f"https://github.com/fribidi/fribidi/releases/download/v{v_fribidi}/fribidi-{v_fribidi}.tar.xz",
                f"fribidi-{v_fribidi}.tar.xz",
            ),
            (
                "pango", v_pango, "LGPL-2.1-or-later", "pango",
                f"https://download.gnome.org/sources/pango/{without_patch(v_pango)}/pango-{v_pango}.tar.xz",
                f"pango-{v_pango}.tar.xz",
            ),
            (
                "librsvg", v_rsvg, "LGPL-2.1-or-later", "librsvg",
                f"https://download.gnome.org/sources/librsvg/{without_patch(v_rsvg)}/librsvg-{v_rsvg}.tar.xz",
                f"librsvg-{v_rsvg}.tar.xz",
            ),
            (
                "libvips", v_vips, "LGPL-2.1-or-later", "libvips",
                f"https://github.com/libvips/libvips/releases/download/v{v_vips}/vips-{without_prerelease(v_vips)}.tar.xz",
                f"vips-{without_prerelease(v_vips)}.tar.xz",
            ),
        ]
        for comp, cver, clic, role, url, fname in sharp_copyleft_components:
            dest = pkg_out / fname
            sha, sz = download_file(url, dest)
            record_entry(comp, eco, name, cver, clic, role, url, dest, sha, sz)

        # 3) Fetch external out-of-repo patches applied to GLib and libvips in build/posix.sh.
        external_patches = [
            ("glib-without-gregex.patch", "glib", v_glib, "LGPL-2.1-or-later", "glib-patch"),
            ("libvips-cpp-soversion.patch", "libvips", v_vips, "LGPL-2.1-or-later", "libvips-patch"),
        ]
        for patch_name, comp, cver, clic, role in external_patches:
            patch_url = extract_patch_url(posix_sh, patch_name)
            patch_dest = pkg_out / patch_name
            psha, psz = download_file(patch_url, patch_dest)
            record_entry(comp, eco, name, cver, clic, role, patch_url, patch_dest, psha, psz)

    elif eco == "pip":
        meta = fetch_json(f"https://pypi.org/pypi/{urllib.parse.quote(name)}/{urllib.parse.quote(ver)}/json")
        sdists = [u for u in meta.get("urls", []) if u.get("packagetype") == "sdist"]
        if not sdists:
            sys.exit(f"ERROR: no sdist corresponding source published on PyPI for {name}=={ver} ({lic})")
        sdist = sdists[0]
        sdist_url = sdist["url"]
        expected_sha = (sdist.get("digests") or {}).get("sha256", "")
        if not re.fullmatch(r"[0-9a-f]{64}", expected_sha):
            sys.exit(f"ERROR: missing PyPI sha256 digest for {name}=={ver} sdist")
        fname = Path(urllib.parse.urlparse(sdist_url).path).name or f"{sanitize(name)}-{ver}.tar.gz"
        dest = pkg_out / fname
        actual_sha, actual_sz = download_file(sdist_url, dest)
        if actual_sha != expected_sha:
            sys.exit(f"ERROR: PyPI sdist SHA-256 mismatch for {name}=={ver}: expected {expected_sha}, got {actual_sha}")
        role = "certifi" if name.lower() == "certifi" else f"pypi-{sanitize(name)}"
        record_entry(name, eco, name, ver, lic, role, sdist_url, dest, actual_sha, actual_sz)

    elif eco == "npm":
        meta = fetch_json(f"https://registry.npmjs.org/{urllib.parse.quote(name, safe='@/')}/{urllib.parse.quote(ver)}")
        dist = meta.get("dist") or {}
        tb_url = dist.get("tarball", "")
        if not tb_url:
            sys.exit(f"ERROR: missing npm dist.tarball for {name}@{ver} ({lic})")
        fname = Path(urllib.parse.urlparse(tb_url).path).name or f"{sanitize(name)}-{ver}.tgz"
        dest = pkg_out / fname
        actual_sha, actual_sz = download_file(tb_url, dest)
        integrity = dist.get("integrity", "")
        if integrity.startswith("sha512-"):
            expected_b64 = integrity.split("-", 1)[1]
            actual_b64 = base64.b64encode(hashlib.sha512(dest.read_bytes()).digest()).decode("ascii")
            if actual_b64 != expected_b64:
                sys.exit(f"ERROR: npm integrity mismatch for {name}@{ver}")
        record_entry(name, eco, name, ver, lic, f"npm-{sanitize(name)}", tb_url, dest, actual_sha, actual_sz)

    else:
        sys.exit(f"ERROR: unsupported ecosystem {eco!r} for copyleft corresponding source: {name}@{ver}")

if not entries:
    sys.exit("ERROR: no copyleft corresponding source entries collected")

shutil.copy2(root / "LICENSES/COPYLEFT-NOTICE.txt", out_root / "COPYLEFT-NOTICE.txt")
shutil.copy2(root / "LICENSES/THIRD-PARTY-INDEX.txt", out_root / "THIRD-PARTY-INDEX.txt")
shutil.copy2(root / "MANIFEST.txt", out_root / "BUNDLE-MANIFEST.txt")

manifest_json = {
    "schema": 1,
    "bundle_date": bundle_date,
    "bundle_filename": bundle_filename,
    "bundle_sha256": bundle_sha256,
    "recipe": "duduclaw-ai-runtimes",
    "entries": entries,
}
(out_root / "SOURCES-MANIFEST.json").write_text(
    json.dumps(manifest_json, indent=2) + "\n",
    encoding="utf-8",
)

sha_lines = [f"{e['sha256']}  {e['rel_path']}" for e in entries]
(out_root / "SOURCES-MANIFEST.sha256").write_text("\n".join(sha_lines) + "\n", encoding="utf-8")

manifest_lines = [
    f"duduclaw-ai-runtimes -- Copyleft Corresponding Source Manifest (bundle_date={bundle_date})",
    "========================================================================================",
    f"bundle_filename: {bundle_filename}",
    f"bundle_sha256:   {bundle_sha256}",
    "",
]
for e in entries:
    manifest_lines.append(
        f"{e['sha256']}  {e['size']:12d}  {e['ecosystem']}  {e['component']}@{e['version']}  "
        f"license={e['license']}  role={e['role']}  url={e['url']}  file={e['rel_path']}"
    )
(out_root / "SOURCES-MANIFEST.txt").write_text("\n".join(manifest_lines) + "\n", encoding="utf-8")
print(f"archived copyleft corresponding sources: count={len(entries)} bundle_sha256={bundle_sha256}")
PYEOF

( cd "$COPYLEFT_ROOT" && sha256sum -c SOURCES-MANIFEST.sha256 )
cd "$WORK"
tar --no-xattrs -cf - duduclaw-ai-runtimes-copyleft-sources | zstd -12 -T0 -f -o "$STAGED_COPYLEFT_TARBALL"
(
    cd "$STAGE_DIR"
    sha256sum "$COPYLEFT_TARBALL_NAME" >"${COPYLEFT_TARBALL_NAME}.sha256"
    sha256sum -c "${TARBALL_NAME}.sha256"
    sha256sum -c "${COPYLEFT_TARBALL_NAME}.sha256"
)

# Atomically publish all four verified files into OUT_DIR on the same filesystem.
mv -f "$STAGED_TARBALL" "$TARBALL"
mv -f "$STAGED_TARBALL_SHA" "${TARBALL}.sha256"
mv -f "$STAGED_COPYLEFT_TARBALL" "$COPYLEFT_TARBALL"
mv -f "$STAGED_COPYLEFT_SHA" "${COPYLEFT_TARBALL}.sha256"

(
    cd "$OUT_DIR"
    sha256sum -c "${TARBALL_NAME}.sha256"
    sha256sum -c "${COPYLEFT_TARBALL_NAME}.sha256"
)

log "done"
cat "$MANIFEST"
ls -la "$TARBALL" "$COPYLEFT_TARBALL"
cat "${TARBALL}.sha256" "${COPYLEFT_TARBALL}.sha256"
