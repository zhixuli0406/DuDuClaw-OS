#!/usr/bin/env bash
# Refresh the Yocto production workspaces from the pinned stable platform tag.
set -euo pipefail
if [[ $# -ne 1 ]]; then
    echo "Usage: $0 /path/to/DuDuClaw" >&2
    exit 2
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
platform="$(cd "$1" && pwd)"

scratch_base="${TMPDIR:-/tmp}"
if [[ -d /Volumes/Build && -w /Volumes/Build ]]; then
    scratch_base=/Volumes/Build
fi
scratch="$(mktemp -d "${DUDUCLAW_SYNC_TMPDIR:-$scratch_base}/duduclaw-protected-sync.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
export CARGO_TARGET_DIR="$scratch/target" CARGO_BUILD_BUILD_DIR="$scratch/build"
cd "$scratch"
python3 "$root/scripts/sync-protected-daemons.py" "$platform" "$root" "$scratch"
