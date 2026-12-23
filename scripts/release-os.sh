#!/usr/bin/env bash
# DuDuClaw OS (Yocto layer, meta-duduclaw/) — release-time image build,
# artifact collection, and signing.
#
# zstd compression of the .wic (2026-09-09 incident): GitHub Releases
# refuses any single asset >= 2 GiB (GH_ASSET_MAX_BYTES below) with an
# HTTP 422. The v0.2.0 qemux86-64 .wic (7.3 GB of real data) compressed
# with plain `zstd -T0` (level 3 default) landed at 2,383,873,796 bytes —
# over the limit — and `publish` died on the 422 instead of `package`
# catching it up front. `zstd -19 --long=27` on the SAME wic produced
# 1,723,552,098 bytes, comfortably under it. `package` now compresses with
# level/window OS_ZSTD_LEVEL/OS_ZSTD_LONG (default 19/27, override via
# DUDUCLAW_OS_ZSTD_LEVEL / DUDUCLAW_OS_ZSTD_LONG) and refuses to sign an
# oversized result (DUDUCLAW_OS_ALLOW_OVERSIZE=1 to override); `publish`
# re-checks the same limit on every staged file before uploading. A
# `--long=N` artifact needs a decompressor that also passes `--long=N` (or
# a big enough `--memory=`) — see each artifact's manifest.json
# "decompress_hint" field and the release notes `publish` writes.
#
# Usage:
#   In every subcommand below, v<version> is OPTIONAL and defaults to the OS
#   release version in the repo-root VERSION file (see that file's header —
#   it is the OS's own release line, independent of the embedded platform
#   version). Pass an explicit v<version> only to act under a different label.
#
#   ./scripts/release-os.sh audit                   OS-side version detail
#                                                    (OS release version +
#                                                    embedded platform version
#                                                    + DISTRO_VERSION incl.
#                                                    milestone suffix, per-
#                                                    machine recipe status)
#   ./scripts/release-os.sh plan v<version> [--machine <name>] [--image <recipe>]
#                                                    ALWAYS dry — prints the
#                                                    kas/bitbake/docker
#                                                    commands a real build
#                                                    would run, never
#                                                    executes them
#   ./scripts/release-os.sh build v<version> [--machine <name>] [--image <recipe>] [--dry-run]
#                                                    REAL: `kas build` (via
#                                                    KAS_TARGET=<recipe>)
#                                                    inside the already-
#                                                    running builder
#                                                    container. Guard-gated:
#                                                    refuses to run if the
#                                                    container is not up or
#                                                    already has a kas/
#                                                    bitbake process in
#                                                    flight (see "builder
#                                                    concurrency" below).
#                                                    Expensive (minutes with
#                                                    warm sstate, hours
#                                                    cold) — never called
#                                                    automatically by this
#                                                    script or by
#                                                    scripts/release.sh.
#   ./scripts/release-os.sh smoke v<version> [--machine <name>] [--image <recipe>] [--timeout <secs>] [--ovmf-secboot]
#                                                    REAL: headless QEMU
#                                                    boot of an
#                                                    ALREADY-BUILT image,
#                                                    waits for a serial
#                                                    "login:" prompt (or
#                                                    <timeout>s, default
#                                                    300). This is the SAME
#                                                    gate `package` runs
#                                                    automatically before
#                                                    signing — exposed as
#                                                    its own subcommand so
#                                                    it can be run/re-run
#                                                    standalone. It only
#                                                    proves the image boots
#                                                    to a login prompt, NOT
#                                                    a full shell/kiosk
#                                                    regression pass.
#   ./scripts/release-os.sh package v<version> [--machine <name>] [--image <recipe>] [--dry-run] [--skip-smoke-test] [--no-sign] [--live-image <recipe>] [--ovmf-secboot]
#                                                    collect the deploy
#                                                    artifact from an
#                                                    ALREADY-BUILT image,
#                                                    run the smoke-test
#                                                    gate (unless skipped),
#                                                    compress + sha256 +
#                                                    minisign, stage into a
#                                                    versioned output
#                                                    directory. --no-sign
#                                                    stops before minisign
#                                                    (remote builder that
#                                                    must not hold the key;
#                                                    sign later with 'sign')
#   ./scripts/release-os.sh sign v<version> [--machine <name>]
#                                                    sign a set that
#                                                    'package --no-sign'
#                                                    staged on another host
#                                                    and copied here: re-
#                                                    checks .sha256 and the
#                                                    manifest's sha256/size,
#                                                    then minisign -S + -V
#                                                    against the pinned
#                                                    pubkey
#   ./scripts/release-os.sh publish v<version> [--machine <name>] [--dry-run]
#                                                    upload the manifest and
#                                                    signed payloads to a GitHub
#                                                    Release tagged v<version>
#                                                    on zhixuli0406/DuDuClaw-OS.
#                                                    Fail-closed: re-verifies
#                                                    the minisig against the
#                                                    pinned pubkey and the
#                                                    sidecar sha256 before any
#                                                    upload; idempotent
#                                                    (--clobber on re-run).
#                                                    The OS .wic ships from
#                                                    this repo; the platform
#                                                    gateway/desktop ships from
#                                                    the DuDuClaw repo's
#                                                    scripts/release.sh.
#
# What this script is NOT:
#   - `build`/`smoke`/`package`/`publish` are real, but none of them is
#     invoked automatically by this script's own other subcommands. A Yocto
#     image build takes hours and cannot be a routine side effect of a
#     version bump. Since the 2026-09 repo split (wiki/pm/
#     repo-split-runbook-2026-09.md) the OS carries its OWN release version
#     (the VERSION file), independent of the DuDuClaw platform — the
#     platform's scripts/release.sh lives in a SEPARATE repo now and no
#     longer bumps any OS-side metadata. The embedded platform version
#     (duduclaw-platform-version.inc + recipe PVs) is refreshed only when the
#     vendored gateway snapshot is re-synced (refresh-src.sh), on its own
#     cadence. To ship an OS image for a given version, run this script's
#     subcommands by hand, in order: build -> smoke (optional standalone
#     check) -> package -> publish.
#   - `build` never starts a NEW builder container (no `docker run`) — it
#     only execs into one that is already up, per meta-duduclaw/README.md
#     "Usage". Starting/stopping the builder container is a human decision
#     (disk/CPU cost, may be shared across sessions), never automated here.
#
# Builder concurrency (commercial/docs/DESIGN-os-release-pipeline-2026-08.md
# §3.5 — codifying a real incident, not a hypothetical): `build`, `smoke`,
# and `package`'s real paths all refuse to start if the shared builder
# container already has a kas/bitbake (build/package) or qemu-system
# (smoke) process in flight. Fail-closed, no queueing, no retrying — see
# check_builder_idle() below.
#
# Release kas overlay: `build`/`smoke`/`package` chain
# meta-duduclaw/kas/serial1.yml onto every kas config by default (serial
# BB_NUMBER_THREADS/PARALLEL_MAKE for the 8 GB builder VM, and SPDX/SBOM
# generation turned off) — a v0.2.0 release attempt on 2026-09-09 built
# with only the machine kas config and crashed on a pruned-SPDX error the
# overlay exists specifically to avoid. Set DUDUCLAW_OS_KAS_OVERLAY= (empty)
# to disable the overlay, or to another path to swap it; see
# kas_cfg_chain() below for the exact chaining/fail-closed rules. A large
# Linux builder (the GCP n2-standard-16, 2026-10) uses
# DUDUCLAW_OS_KAS_OVERLAY=meta-duduclaw/kas/release-linux-builder.yml —
# SPDX off like serial1.yml, but without the -j1 throttle.
#
# Design: commercial/docs/DESIGN-unified-release-2026-08.md (version
# single-source + release.sh/release-os.sh split) and
# commercial/docs/DESIGN-os-release-pipeline-2026-08.md (this script's own
# end-to-end build->smoke->package design, incl. the manifest.json schema
# documented inline in write_manifest_json() below).
# Version single-source: meta-duduclaw/conf/distro/include/
#   duduclaw-platform-version.inc (see that file's own header comment)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

SEMVER='[0-9]+\.[0-9]+\.[0-9]+'
PLATFORM_VERSION_INC="meta-duduclaw/conf/distro/include/duduclaw-platform-version.inc"
DISTRO_CONF="meta-duduclaw/conf/distro/duduclaw-os.conf"

# Builder container convention, verbatim from meta-duduclaw/README.md
# "Usage" (the only place this is documented — not re-invented here).
BUILDER_CONTAINER="${DUDUCLAW_YOCTO_CONTAINER:-duduclaw-yocto}"

# Machine -> kas config file. Matches meta-duduclaw/kas/*.yml (qemux86-64 is
# the bring-up/QEMU-verifiable target; genericx86-64 is the real-hardware
# target that can only be config-audited, not QEMU-booted, per the Y2-3
# handoff notes in commercial/docs/TODO-agent-first-os-2026-08.md).
kas_config_for_machine() {
    case "$1" in
        duduclaw-qemux86-64) echo "meta-duduclaw/kas/duduclaw-os.yml" ;;
        duduclaw-genericx86-64) echo "meta-duduclaw/kas/duduclaw-os-genericx86-64.yml" ;;
        *) echo "" ;;
    esac
}
DEFAULT_MACHINES=(duduclaw-qemux86-64 duduclaw-genericx86-64)

# Release bake overlay (meta-duduclaw/kas/serial1.yml, added in commit
# 3580dce): BB_NUMBER_THREADS=1 + PARALLEL_MAKE=-j1 for the 8 GB builder
# VM, and `INHERIT:remove = "create-spdx create-spdx-2.2 create-spdx-3.0"`
# because deploy/spdx is pruned at release time. 2026-09-09 incident: the
# v0.2.0 `build` ran with only the machine kas config (no overlay), so
# SPDX generation stayed on and the bake died on
# `do_create_recipe_spdx: Could not find a static SPDX document named
# static-cmake-native` — v0.1.0 had chained the overlay by hand
# (`kas build duduclaw-os.yml:serial1.yml`) but this script never did.
# Note the `-` (not `:-`): an explicitly empty
# DUDUCLAW_OS_KAS_OVERLAY="" disables the overlay on purpose; only an
# UNSET var falls back to the default path.
OS_KAS_OVERLAY="${DUDUCLAW_OS_KAS_OVERLAY-meta-duduclaw/kas/serial1.yml}"

# kas_cfg_chain <machine> — the single place that turns a machine name into
# the exact kas config string every `kas build`/`kas shell` invocation in
# this script must use. Wraps kas_config_for_machine() (left unchanged) and
# chains $OS_KAS_OVERLAY onto it with kas's ':' multi-file syntax, unless
# the overlay is empty. Echoes "" (and returns 0) for an unknown machine —
# callers keep their existing "unknown machine" error on an empty result —
# but fails closed with a clear error (return 1, nothing on stdout) if
# OS_KAS_OVERLAY is non-empty and does not exist on disk: a release bake
# must never silently fall back to full-parallel/SPDX-on because of a typo'd
# path. Every build/discovery/smoke/package call site routes through this
# helper so 'build' and deploy-dir discovery can never drift onto different
# configs again (the exact failure mode of the 2026-09-09 incident above).
kas_cfg_chain() {
    local machine="$1" base overlay
    local -a overlays
    base="$(kas_config_for_machine "$machine")"
    if [[ -z "$base" || -z "$OS_KAS_OVERLAY" ]]; then
        echo "$base"
        return 0
    fi
    if [[ "$OS_KAS_OVERLAY" == :* || "$OS_KAS_OVERLAY" == *: || "$OS_KAS_OVERLAY" == *::* ]]; then
        echo "Error: DUDUCLAW_OS_KAS_OVERLAY contains an empty entry." >&2
        return 1
    fi
    if [[ "$OS_KAS_OVERLAY" == *$'\n'* ]]; then
        echo "Error: DUDUCLAW_OS_KAS_OVERLAY must be a single line." >&2
        return 1
    fi
    IFS=: read -r -a overlays <<< "$OS_KAS_OVERLAY"
    for overlay in "${overlays[@]}"; do
        if [[ ! -f "$overlay" ]]; then
            echo "Error: kas overlay does not exist: $overlay" >&2
            return 1
        fi
    done
    printf '%s:%s\n' "$base" "$OS_KAS_OVERLAY"
}

# Pass arguments through Docker unchanged, including spaces in kas paths.
builder_exec() {
    docker exec -u 1000 -w /workspace "$BUILDER_CONTAINER" "$@"
}

image_metadata() {
    local image="$2"
    if [[ ! "$image" =~ ^[a-z0-9][a-z0-9+_.-]*$ ]]; then
        echo "Error: invalid Yocto image recipe: $image" >&2
        return 1
    fi
    builder_exec bash -o pipefail -c '
        kas shell "$1" -c "bitbake -e $2" |
            grep -E "^(export )?(DEPLOY_DIR_IMAGE|IMAGE_LINK_NAME|DISTRO_VERSION|DUDUCLAW_SB_ENABLE|DUDUCLAW_VERITY_ENABLE|DUDUCLAW_TPM_ENABLE|UKI_SB_KEY|UKI_SB_CERT|DUDUCLAW_SB_ENROLL_KEYDIR|DUDUCLAW_PCR_PRIVATE_KEY|DUDUCLAW_PCR_PUBLIC_KEY|BB_NUMBER_THREADS|PARALLEL_MAKE)="
    ' _ "$1" "$image"
}

metadata_value() {
    sed -nE "s/^(export )?$2=\"(.*)\"$/\2/p" <<< "$1"
}

trust_chain_requested() {
    [[ "$(metadata_value "$1" DUDUCLAW_SB_ENABLE)" == 1 ||
       "$(metadata_value "$1" DUDUCLAW_VERITY_ENABLE)" == 1 ||
       "$(metadata_value "$1" DUDUCLAW_TPM_ENABLE)" == 1 ||
       -n "$(metadata_value "$1" UKI_SB_KEY)$(metadata_value "$1" UKI_SB_CERT)$(metadata_value "$1" DUDUCLAW_SB_ENROLL_KEYDIR)" ]]
}

require_option_a_config() {
    if [[ "$(metadata_value "$1" DUDUCLAW_TPM_ENABLE)" == 1 &&
          ( "$(metadata_value "$1" DUDUCLAW_PCR_PRIVATE_KEY)" != /workspace/sb-keys/pcr-private.pem ||
            "$(metadata_value "$1" DUDUCLAW_PCR_PUBLIC_KEY)" != /workspace/sb-keys/pcr-public.pem ) ]]; then
        echo "Error: TPM2 builds require the Option A PCR keypair paths." >&2
        return 1
    fi
    if [[ "$(metadata_value "$1" DUDUCLAW_SB_ENABLE)" != 1 ||
          "$(metadata_value "$1" DUDUCLAW_VERITY_ENABLE)" != 1 ||
          "$(metadata_value "$1" UKI_SB_KEY)" != /workspace/sb-keys/db.key ||
          "$(metadata_value "$1" UKI_SB_CERT)" != /workspace/sb-keys/db.crt ||
          "$(metadata_value "$1" DUDUCLAW_SB_ENROLL_KEYDIR)" != /workspace/sb-keys ]]; then
        echo "Error: release trust-chain builds require the Secure Boot + verity Option A settings." >&2
        return 1
    fi
}

check_option_a_keydir() {
    docker exec -i -u 1000 "$BUILDER_CONTAINER" bash -s -- /workspace/sb-keys "${1:-0}" <<'KEYCHECK'
set -euo pipefail
dir="$1"
tpm="${2:-0}"
if [[ ! -d "$dir" || -L "$dir" || "$(stat -f -c %T -- "$dir")" != tmpfs ]]; then
    echo "Error: $dir must be backed by a short-lived tmpfs." >&2
    exit 1
fi
if [[ ! "$(stat -c %a -- "$dir")" =~ ^[57]00$ ]]; then
    echo "Error: Secure Boot tmpfs directory permissions must be 0500 or 0700." >&2
    exit 1
fi
shopt -s dotglob nullglob
for path in "$dir"/*; do
    case "${path##*/}" in
        db.key|db.crt|PK.auth|KEK.auth|db.auth) ;;
        pcr-private.pem|pcr-public.pem)
            [[ "$tpm" == 1 ]] || { echo "Error: unexpected PCR key on tmpfs." >&2; exit 1; } ;;
        *) echo "Error: Secure Boot key directory contains an unexpected entry." >&2; exit 1 ;;
    esac
done
files=(db.key db.crt PK.auth KEK.auth db.auth)
if [[ "$tpm" == 1 ]]; then
    files+=(pcr-private.pem pcr-public.pem)
fi
for file in "${files[@]}"; do
    path="$dir/$file"
    if [[ -L "$path" || ! -f "$path" || ! -r "$path" || ! -s "$path" ||
          "$(stat -f -c %T -- "$path")" != tmpfs ]]; then
        echo "Error: required Secure Boot file is missing or invalid on tmpfs: $file" >&2
        exit 1
    fi
    mode="$(stat -c %a -- "$path")"
    if [[ "$file" == pcr-private.pem || "$file" == pcr-public.pem ]]; then
        if [[ "$file:$mode" != pcr-private.pem:400 && "$file:$mode" != pcr-public.pem:444 ]]; then
            echo "Error: PCR signing key modes must be 0400 and 0444." >&2
            exit 1
        fi
    elif [[ "$file" == db.key ]]; then
        if [[ ! "$mode" =~ ^[46]00$ ]]; then
            echo "Error: db.key permissions must be 0400 or 0600." >&2
            exit 1
        fi
    elif [[ ! "$mode" =~ ^[0-7]{3,4}$ ]] || (( (8#$mode & 022) != 0 )); then
        echo "Error: $file must not be writable by group or other users." >&2
        exit 1
    fi
done
if [[ "$tpm" == 1 ]] &&
   ! openssl pkey -in "$dir/pcr-private.pem" -pubout | cmp -s - "$dir/pcr-public.pem"; then
    echo "Error: PCR public key does not match the staged private key." >&2
    exit 1
fi
KEYCHECK
}

check_release_jobs() {
    local threads make_jobs
    threads="$(metadata_value "$1" BB_NUMBER_THREADS)"
    make_jobs="$(metadata_value "$1" PARALLEL_MAKE)"
    if [[ ! "$threads" =~ ^[1-4]$ || ! "$make_jobs" =~ ^-j[[:space:]]*[1-4]$ ]]; then
        echo "Error: release builds require BB_NUMBER_THREADS and PARALLEL_MAKE capped at four jobs." >&2
        return 1
    fi
}

verify_trust_chain() {
    local -a options=()
    if [[ "$(metadata_value "${4:-}" DUDUCLAW_TPM_ENABLE)" == 1 ]]; then
        options+=(--tpm)
    fi
    builder_exec python3 scripts/verify-os-trust-chain.py "$1" "$2" "$3" "${options[@]}"
}

live_payload_image() {
    case "$1" in
        duduclaw-image-live) echo duduclaw-image-ab ;;
        duduclaw-image-live-desktop) echo duduclaw-image-appliance ;;
        *) return 1 ;;
    esac
}

verify_iso_payload() {
    builder_exec bash -o pipefail -c '
        bsdtar -xOf "$1" duduclaw-install.wic.zst | zstd -dc --memory=1024MiB | cmp - "$2"
    ' _ "$1" "$2" || {
        echo "Error: $1 does not embed the selected WIC: $2" >&2
        return 1
    }
}

# The Y10-2 image-convergence shipping target (commercial/docs/
# DESIGN-image-convergence-2026-08.md, landed Y14 2026-08-27/28,
# meta-duduclaw/recipes-core/images/duduclaw-image-appliance.bb — A/B
# atomic update + full flatpak desktop payload, IMAGE_FEATURES hardened,
# A/B T2/T6 update+rollback PASS against this exact recipe). This is a
# `KAS_TARGET=` override (same env-var mechanism the Y8-1/Y11-2 sessions
# already used by hand for duduclaw-image-ab), NOT an edit to
# meta-duduclaw/kas/*.yml's own `target:` field — that field still reads
# the Y11-3 interim value (duduclaw-image-flatpak) and is deliberately
# left alone here: it is a shared config other in-flight sessions may be
# relying on, and DESIGN §4's own migration note already earmarks bumping
# it as a separate, explicit follow-up once Y10-2 is fully adopted as the
# default everywhere, not something a release-os.sh edit should do as a
# side effect of one release run.
DEFAULT_IMAGE="${DUDUCLAW_OS_IMAGE:-duduclaw-image-appliance}"

# Same minisign keypair convention as appliance/tools/make-payload.py (the
# Debian line's H3d payload signer) — "沿用 OS 金鑰 minisign 慣例" means the
# SAME KEY namespace, kept independent from duduclaw-release.key (CE binary)
# and duduclaw-pro-release.key (Pro binary) per that script's own key-
# isolation comment. Public half copied verbatim from that script's
# RELEASE_PUBKEY constant (not re-derived/guessed) so a signature this
# script produces verifies against the exact same trust anchor an
# appliance-line payload would.
OS_SIGN_KEY="${DUDUCLAW_OS_SIGN_KEY:-$HOME/.minisign/duduclaw-os-release.key}"
OS_RELEASE_PUBKEY="RWQyI00ugZ/+WVisQ2ZnKeTqFs8Ze8h2X11FO9Z8le0YubFMXYTwQD7n"

# OS release version single-source (independent of the embedded platform
# version — see the VERSION file's own header). Every subcommand's version
# argument is OPTIONAL and defaults to this file; pass an explicit v<version>
# only to package/publish under a label other than the current release line.
OS_VERSION_FILE="VERSION"

# Where 'publish' pushes GitHub Releases. Its own repo since the 2026-09
# split (wiki/pm/repo-split-runbook-2026-09.md) — the OS .wic ships here, the
# platform gateway/desktop ships from the DuDuClaw repo's scripts/release.sh.
OS_GH_REPO="${DUDUCLAW_OS_GH_REPO:-zhixuli0406/DuDuClaw-OS}"

# zstd compression level / long-distance-matching window for the .wic
# artifact (see the top-of-file header for the 2026-09-09 incident this
# fixes). -19 --long=27 shrank the measured qemux86-64 v0.2.0 wic from
# 2,383,873,796 bytes (old -T0 default level 3) to 1,723,552,098 bytes.
# Override per-run if a future image needs a different size/time trade-off.
# NOTE: --long=N requires the DECOMPRESSOR to also pass --long=N (or a
# large enough --memory=) — surfaced in the manifest's "decompress_hint"
# and in publish's release notes so this isn't a silent gotcha downstream.
OS_ZSTD_LEVEL="${DUDUCLAW_OS_ZSTD_LEVEL:-19}"
OS_ZSTD_LONG="${DUDUCLAW_OS_ZSTD_LONG:-27}"

# GitHub's hard per-release-asset size limit (2 GiB; HTTP 422 past this) —
# the 2026-09-09 incident's root cause. 'package' checks the compressed
# .wic against this BEFORE signing (fail-fast); 'publish' re-checks every
# staged file before upload, so a hand-copied oversized artifact is
# refused locally instead of surfacing as a GitHub 422.
GH_ASSET_MAX_BYTES=2147483648

# Read the OS release version from VERSION: first non-comment, non-blank line,
# whitespace-stripped, optional leading 'v' removed, validated as bare semver.
# Fails closed (empty stdout + non-zero) so a caller's `$(read_os_version)`
# never silently proceeds with a blank/garbage version.
read_os_version() {
    if [[ ! -f "$OS_VERSION_FILE" ]]; then
        echo "Error: OS version file not found at $OS_VERSION_FILE" >&2
        return 1
    fi
    local v
    v="$(grep -vE '^[[:space:]]*(#|$)' "$OS_VERSION_FILE" | head -1 | tr -d '[:space:]' | sed 's/^v//')"
    if [[ ! "$v" =~ ^${SEMVER}$ ]]; then
        echo "Error: $OS_VERSION_FILE does not contain a valid semver (got '${v:-<empty>}')" >&2
        return 1
    fi
    echo "$v"
}

usage() {
    # Print the "# Usage:" block up to (not including) "# What this script is
    # NOT:" — matched by content so it survives edits to the block's length.
    sed -n '/^# Usage:/,/^# What this script is NOT:/p' "${BASH_SOURCE[0]}" \
        | sed '$d' | sed 's/^# \{0,1\}//'
}

# --- host disk guard ---------------------------------------------------------
# Docker Desktop keeps the builder's volumes inside a SPARSE Docker.raw on the
# Mac's own APFS volume. When that volume fills up, the VM's writes fail and
# the Docker engine crashes ("docker ps" → EOF) — it happened three times on
# 2026-09-06, every time while an image's do_image_ext4 / do_image_wic was
# writing several GB. An appliance bake needs ~25 GB of NEW host space at its
# peak (rootfs + ext4 + sparse wic + wic.zst, twice for image + ISO), so this
# fails closed below DUDUCLAW_MIN_HOST_FREE_GB (default 30). Override only
# when you know the bake is incremental and small.
: "${DUDUCLAW_MIN_HOST_FREE_GB:=30}"
check_host_disk_free() {
    local free_kb free_gb
    free_kb=$(df -Pk "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')
    if [[ -z "$free_kb" ]]; then
        echo "Error: could not read free space of the volume holding \$HOME" >&2
        echo "       (df failed) — failing closed, not assuming there is room." >&2
        return 1
    fi
    free_gb=$(( free_kb / 1024 / 1024 ))
    if (( free_gb < DUDUCLAW_MIN_HOST_FREE_GB )); then
        echo "Error: only ${free_gb} GB free on the host volume holding \$HOME;" >&2
        echo "       a bake needs at least ${DUDUCLAW_MIN_HOST_FREE_GB} GB of headroom or" >&2
        echo "       Docker Desktop's VM disk runs out mid-image and the engine" >&2
        echo "       crashes (2026-09-06). Free space (old artifacts/demo/*.iso," >&2
        echo "       *.wic.zst, scratch qcow2s) or set DUDUCLAW_MIN_HOST_FREE_GB." >&2
        return 1
    fi
    echo "Host disk: ${free_gb} GB free (minimum ${DUDUCLAW_MIN_HOST_FREE_GB} GB) — OK"
    return 0
}

# --- concurrency guard (DESIGN §3.5) ----------------------------------------
# Fails CLOSED: a detection error (pgrep exit code other than "found" (0) or
# "no match" (1) — e.g. docker exec itself failing) is treated as "cannot
# prove idle", never as "assume idle". Never queues, never retries — the
# caller must re-run once the other process is done.
check_builder_idle() {
    # `|| rc=$?` — NOT a bare `cmd; rc=$?`: this script runs under `set -e`,
    # and pgrep exits 1 when nothing matches (the NORMAL, idle case), which a
    # bare call turns into an immediate script exit before `rc` is even read.
    # Measured 2026-09-08: `smoke` died silently right after its banner every
    # time no QEMU was running. Same fix at both pgrep sites.
    local rc=0
    docker exec "$BUILDER_CONTAINER" pgrep -f 'bitbake|kas ' >/dev/null 2>&1 || rc=$?
    if [[ $rc -eq 0 ]]; then
        echo "Error: builder container '$BUILDER_CONTAINER' has an in-flight" >&2
        echo "       kas/bitbake process. Refusing to start a concurrent" >&2
        echo "       build/package — not queueing, not retrying. See" >&2
        echo "       commercial/docs/DESIGN-os-release-pipeline-2026-08.md §3.5" >&2
        echo "       for the real incident this check exists to prevent." >&2
        return 1
    elif [[ $rc -eq 1 ]]; then
        return 0
    else
        echo "Error: could not determine whether $BUILDER_CONTAINER is idle" >&2
        echo "       (docker exec/pgrep exited $rc) — failing closed, not" >&2
        echo "       assuming idle." >&2
        return 1
    fi
}

# --- audit: OS-side version detail, read-only -------------------------------
run_os_audit() {
    local os_v platform_v distro_line distro_expr distro_v failed=0
    # OS release version — this repo's own line (VERSION). Independent of the
    # embedded platform version below since the 2026-09 split; there is no
    # top-level Cargo.toml in the OS repo to read anymore.
    os_v="$(read_os_version || echo '?')"
    if [[ "$os_v" == '?' ]]; then failed=1; fi
    # Embedded platform/CLI version. Post-split, duduclaw-platform-version.inc
    # IS the source of truth for the vendored gateway snapshot's version (it
    # used to be cross-checked against the workspace Cargo.toml, which lives
    # in the separate DuDuClaw repo now) — so the recipe-PV drift check below
    # measures against this file, not a Cargo.toml.
    platform_v="$(grep -m1 -E "^DUDUCLAW_PLATFORM_VERSION = \"$SEMVER\"" "$PLATFORM_VERSION_INC" 2>/dev/null \
        | sed -E "s/.*\"($SEMVER)\".*/\1/" || true)"
    if [[ -z "$platform_v" ]]; then failed=1; fi
    echo "DuDuClaw OS version audit"
    echo "------------------------------------------------------------------"
    printf "  %-60s %-12s\n" "OS release version (VERSION)" "$os_v"
    if [[ -f "$PLATFORM_VERSION_INC" ]]; then
        printf "  %-60s %-12s (embedded platform SoT)\n" "$PLATFORM_VERSION_INC" "${platform_v:-?}"
    else
        echo "  $PLATFORM_VERSION_INC: MISSING"
    fi

    if [[ -f "$DISTRO_CONF" ]]; then
        distro_line="$(grep -m1 '^DISTRO_VERSION = ' "$DISTRO_CONF" || true)"
        distro_expr="$(echo "$distro_line" | sed -E 's/^DISTRO_VERSION = "(.*)"$/\1/')"
        if [[ "$distro_expr" == "\${DUDUCLAW_PLATFORM_VERSION}"* && -n "$platform_v" ]]; then
            distro_v="$platform_v${distro_expr#'${DUDUCLAW_PLATFORM_VERSION}'}"
            echo "  DISTRO_VERSION (full, incl. milestone suffix): $distro_v"
        else
            echo "  DISTRO_VERSION: ${distro_expr:-?} (cannot resolve embedded platform version)"
            echo "    NOTE: the include or the distro expression needs attention."
            failed=1
        fi
    else
        echo "  $DISTRO_CONF: MISSING"
        failed=1
    fi

    # The PLATFORM-vendored recipes track the embedded platform
    # version. duduclaw-comp / duduclaw-shell are built from this repo's own
    # crates/ since 2026-09-29 (platform feature audit S16-B) and keep their
    # own PV — see the crates block below.
    local pn recipe_dir bb_path bb_v
    local -a recipes
    for pn in duduclaw-cli duduclaw-sysd duduclaw-maint-tools; do
        recipe_dir="$pn"
        if [[ "$pn" == duduclaw-maint-tools ]]; then recipe_dir=duduclaw-maint; fi
        recipes=(meta-duduclaw/recipes-duduclaw/"$recipe_dir"/"${pn}_"*.bb)
        if [[ ${#recipes[@]} -ne 1 || ! -f ${recipes[0]} ]]; then
            printf "  %-60s %-12s DRIFT (expected exactly one versioned recipe)\n" "$pn" "-"
            failed=1
            continue
        fi
        bb_path="${recipes[0]}"
        bb_v="$(basename "$bb_path" .bb | sed -E "s/^${pn}_($SEMVER)\$/\1/")"
        if [[ "$bb_v" == "$platform_v" ]]; then
            printf "  %-60s %-12s OK\n" "$bb_path" "$bb_v"
        else
            printf "  %-60s %-12s DRIFT (expected %s)\n" "$bb_path" "${bb_v:-?}" "$platform_v"
            failed=1
        fi
    done

    local maint_patch="meta-duduclaw/recipes-duduclaw/duduclaw-maint/files/maintenance-workspace.patch"
    local cli_snapshot="meta-duduclaw/recipes-duduclaw/duduclaw-cli/files/duduclaw-cli-src"
    if grep -Fxq "+version = \"$platform_v\"" "$maint_patch" &&
        git apply --check --directory="$cli_snapshot" "$maint_patch"; then
        echo "  Maintenance workspace patch matches platform $platform_v"
    else
        echo "  Maintenance workspace patch: DRIFT (run sync-platform.sh)"
        failed=1
    fi

    # OS-owned Rust crates (crates/, moved in from the platform repo on
    # 2026-09-29). Policy: they keep their OWN version line, bumped by hand
    # when their code actually changes — this script never bumps anything
    # (same doctrine as the VERSION file). Check the recipe filename and
    # detached Cargo.lock entries against their respective Cargo manifests.
    # `cargo build --frozen` cannot resync a detached lockfile whose versions
    # drifted from its manifests.
    echo "  OS-owned crates (crates/, own version line — hand-bumped, never by this script):"
    local crate lock manifest_v lock_v entry sibling_v crate_status
    for crate in duduclaw-comp duduclaw-shell duduclaw-native-gui; do
        if [[ ! -f "crates/$crate/Cargo.toml" ]]; then
            printf "    %-58s %-12s MISSING (crates/%s not found)\n" "$crate" "-" "$crate"
            failed=1
            continue
        fi
        manifest_v="$(awk '/^\[/{s=$0} (s=="[package]") && /^version = "/{gsub(/"/,"",$3); print $3; exit}' "crates/$crate/Cargo.toml")"
        if [[ ! "$manifest_v" =~ ^$SEMVER$ ]]; then
            printf "    %-58s %-12s DRIFT (invalid manifest version)\n" "crates/$crate" "${manifest_v:-?}"
            failed=1
            continue
        fi
        case "$crate" in
            duduclaw-comp|duduclaw-shell)
                recipes=(meta-duduclaw/recipes-duduclaw/"$crate"/"${crate}_"*.bb)
                bb_path="meta-duduclaw/recipes-duduclaw/$crate/${crate}_$manifest_v.bb"
                if [[ ${#recipes[@]} -eq 1 && ${recipes[0]} == "$bb_path" && -f "$bb_path" ]]; then
                    printf "    %-58s %-12s OK\n" "$bb_path" "$manifest_v"
                else
                    printf "    %-58s %-12s DRIFT (expected exactly this recipe)\n" "$bb_path" "$manifest_v"
                    failed=1
                fi
                ;;
        esac
        crate_status="OK"
        lock="crates/$crate/Cargo.lock"
        if [[ -f "$lock" ]]; then
            for entry in duduclaw-comp duduclaw-shell duduclaw-native-gui; do
                lock_v="$(awk -v n="$entry" '$0 == "name = \"" n "\"" { getline; sub(/^version = "/, ""); sub(/"$/, ""); print; exit }' "$lock")"
                [[ -n "$lock_v" ]] || continue
                sibling_v="$(awk '/^\[/{s=$0} (s=="[package]") && /^version = "/{gsub(/"/,"",$3); print $3; exit}' "crates/$entry/Cargo.toml" 2>/dev/null)"
                if [[ "$lock_v" != "$sibling_v" ]]; then
                    crate_status="LOCK DRIFT ($entry $lock_v vs manifest ${sibling_v:-?}; run: cd crates/$crate && cargo metadata --offline --format-version 1 >/dev/null)"
                    failed=1
                fi
            done
        elif [[ "$crate" == duduclaw-native-gui ]]; then
            crate_status="no Cargo.lock (resolved through duduclaw-shell's lock)"
        else
            crate_status="MISSING Cargo.lock"
            failed=1
        fi
        printf "    %-58s %-12s %s\n" "crates/$crate" "${manifest_v:-?}" "$crate_status"
    done

    echo "------------------------------------------------------------------"
    echo ""
    echo "Kernel version (linux-yocto_6.18.bbappend) tracks Yocto LTS"
    echo "independently of the platform version — NOT part of this audit by"
    echo "design (see kernel-self-maintain-2026-08.md research doc)."
    return "$failed"
}

# --- plan: print, never execute ----------------------------------------------
run_plan() {
    local version="$1" machine="$2" image="$3" kas_cfg
    if ! kas_cfg="$(kas_cfg_chain "$machine")"; then
        return 1
    fi
    if [[ -z "$kas_cfg" ]]; then
        echo "Error: unknown machine '$machine' (known: ${DEFAULT_MACHINES[*]})" >&2
        return 1
    fi
    echo "[PLAN, not executed] DuDuClaw OS image build for $version / $machine / $image"
    echo "------------------------------------------------------------------"
    echo "1. OS release version is $version (from the VERSION file — edit that"
    echo "   file to bump the OS line; run 'release-os.sh audit' to confirm the"
    echo "   embedded platform version + recipe PVs). This script never bumps"
    echo "   versions itself."
    echo ""
    echo "2. Build (real command — or just run './scripts/release-os.sh"
    echo "   build v$version --machine $machine --image $image'):"
    printf '   docker exec -u 1000 -w /workspace %q env KAS_TARGET=%q kas build %q\n' \
        "$BUILDER_CONTAINER" "$image" "$kas_cfg"
    echo ""
    echo "3. Read deploy metadata and verify the image when Option A is enabled:"
    printf '   docker exec -u 1000 -w /workspace %q kas shell %q -c %q\n' \
        "$BUILDER_CONTAINER" "$kas_cfg" "bitbake -e $image | grep ^DEPLOY_DIR_IMAGE="
    echo ""
    echo "4. Smoke-test gate (or let 'package' run it automatically):"
    echo "   ./scripts/release-os.sh smoke v$version --machine $machine --image $image"
    echo ""
    echo "5. Once built (and, ideally, smoke-tested), collect + sign artifacts:"
    echo "   ./scripts/release-os.sh package v$version --machine $machine --image $image"
    echo "------------------------------------------------------------------"
    echo "This subcommand never touches the builder container or the"
    echo "network — it only prints the above."
}

# --- build: REAL kas build inside the already-running builder container ----
run_build() {
    local version="$1" machine="$2" image="$3" dry_run="$4" kas_cfg
    if ! kas_cfg="$(kas_cfg_chain "$machine")"; then
        return 1
    fi
    if [[ -z "$kas_cfg" ]]; then
        echo "Error: unknown machine '$machine' (known: ${DEFAULT_MACHINES[*]})" >&2
        return 1
    fi

    echo "Building DuDuClaw OS image: v$version / $machine / $image"
    echo "  kas config: $kas_cfg"

    if $dry_run; then
        echo ""
        echo "[DRY RUN] Would:"
        echo "  1. Check builder container '$BUILDER_CONTAINER' is running AND"
        echo "     idle (no in-flight kas/bitbake process — DESIGN §3.5)."
        echo "  2. Read effective BitBake metadata. Require complete tmpfs keys for Option A."
        printf '  3. docker exec -u 1000 -w /workspace %q env KAS_TARGET=%q kas build %q\n' \
            "$BUILDER_CONTAINER" "$image" "$kas_cfg"
        echo "  4. Verify the deployed trust-chain artifacts for an Option A build."
        echo ""
        echo "No docker/network calls were made."
        return 0
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo "Error: docker not found — cannot reach the Yocto builder container." >&2
        return 1
    fi
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$BUILDER_CONTAINER"; then
        echo "Error: builder container '$BUILDER_CONTAINER' is not running." >&2
        echo "       Start it per meta-duduclaw/README.md \"Usage\" first (this" >&2
        echo "       script never starts one itself)." >&2
        return 1
    fi
    if ! check_builder_idle; then
        return 1
    fi
    if ! check_host_disk_free; then
        return 1
    fi

    local metadata deploy_dir version_full image_link payload iso payload_metadata
    local next_image="$image"
    if payload="$(live_payload_image "$image")"; then
        next_image="$payload"
    fi
    metadata="$(image_metadata "$kas_cfg" "$image")" || return 1
    check_release_jobs "$metadata" || return 1
    if trust_chain_requested "$metadata"; then
        require_option_a_config "$metadata" && check_option_a_keydir "$(metadata_value "$metadata" DUDUCLAW_TPM_ENABLE)" || return 1
    fi

    echo "Starting real build inside $BUILDER_CONTAINER (KAS_TARGET=$image)..."
    if ! builder_exec env "KAS_TARGET=$image" kas build "$kas_cfg"; then
        echo "Error: kas build failed for target '$image' / $machine." >&2
        return 1
    fi
    deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
    version_full="$(metadata_value "$metadata" DISTRO_VERSION)"
    image_link="$(metadata_value "$metadata" IMAGE_LINK_NAME)"
    if [[ -z "$deploy_dir" || -z "$image_link" ]]; then
        echo "Error: could not resolve the built image's deploy path." >&2
        return 1
    fi
    echo "  DEPLOY_DIR_IMAGE = $deploy_dir"
    if trust_chain_requested "$metadata"; then
        if [[ -n "$payload" ]]; then
            iso="$deploy_dir/$image_link.iso"
            payload_metadata="$(image_metadata "$kas_cfg" "$payload")" || return 1
            deploy_dir="$(metadata_value "$payload_metadata" DEPLOY_DIR_IMAGE)"
            image_link="$(metadata_value "$payload_metadata" IMAGE_LINK_NAME)"
            version_full="$(metadata_value "$payload_metadata" DISTRO_VERSION)"
        fi
        verify_trust_chain "$deploy_dir/$image_link.wic" "$deploy_dir" "$version_full" "${payload_metadata:-$metadata}" || return 1
        if [[ -n "${iso:-}" ]]; then
            verify_iso_payload "$iso" "$deploy_dir/$image_link.wic" || return 1
        fi
    fi
    echo ""
    echo "Next: ./scripts/release-os.sh smoke v$version --machine $machine --image $next_image"
    echo "  (or skip straight to package, which runs the same gate automatically)"
    echo "      ./scripts/release-os.sh package v$version --machine $machine --image $next_image"
}

# --- smoke: REAL headless QEMU boot, gate on a serial login prompt ---------
# DESIGN §3.2: this is deliberately a LOW bar — "does this image reach a
# login prompt at all" — not a full shell/kiosk regression pass (which
# needs a human watching NRestarts for several minutes and would make every
# `package` run fail today on the known QEMU/TCG shell-crash limitation).
# Reused verbatim invocation shape from the Y1-1/Y4-0 README-documented
# command: `runqemu <image> nographic serial wic ovmf slirp` — slirp because
# the builder container is unprivileged (no /dev/net/tun for tap
# networking), exactly as meta-duduclaw/README.md's own "Usage" section
# explains.
#
# Log matchers (grep -E, run inside the builder against the combined
# kas + runqemu + serial-console log). scripts/tests/smoke-patterns.sh
# checks both against fixtures; keep each assignment on one line, the test
# reads them from this file.
#
# SMOKE_DIED_RE fails the loop early when the launcher itself has given up,
# instead of sitting out the full timeout on a QEMU that never started
# (2026-09-08). It must only match the launcher's own error lines:
#   - runqemu's logger:  "runqemu - ERROR - <message>"
#   - kas's logger:      "<date> <time> - ERROR    - Shell returned non-zero exit status"
#                        "<date> <time> - ERROR    - Command \"...\" failed with error <n>"
#                        "<date> <time> - ERROR    - Command \"...\" failed:"
#     (both Command forms are in wiki/reports/bring-up-evidence/y2-3-*.log)
# It used to accept a bare `failed with error`, which the guest kernel also
# prints when cfg80211 cannot find its regulatory database (the firmware
# loader's "Direct firmware load for regulatory.db failed with error -2",
# harmless). On 2026-10-14 that kernel line ended a healthy v0.3.0 ISO boot
# test early under the same matcher (wiki/impl/gcp-builder-2026-10.md); the
# wic reached login before the kernel printed it, so release-os.sh itself was
# never hit. Narrowing this cannot let a broken image pass: a death the
# pattern misses still ends in the timeout branch below, which fails the
# same way (only slower). Guest-side systemd unit
# failures are deliberately not matched either — DESIGN §3.2 keeps this gate
# at "reaches a login prompt".
SMOKE_LOGIN_RE='(^| )login:'
SMOKE_DIED_RE='runqemu - ERROR|- ERROR +- (Shell returned non-zero exit status|Command ".*" failed( with error -?[0-9]+|:))'
run_smoke_test() {
    local machine="$1" image="$2" timeout_s="${3:-300}" firmware="${4:-ovmf}" kas_cfg
    if ! kas_cfg="$(kas_cfg_chain "$machine")"; then
        return 1
    fi
    if [[ -z "$kas_cfg" ]]; then
        echo "Error: unknown machine '$machine' (known: ${DEFAULT_MACHINES[*]})" >&2
        return 1
    fi

    if [[ "$firmware" == ovmf.secboot && "$machine" != duduclaw-qemux86-64 ]]; then
        echo "Error: --ovmf-secboot requires duduclaw-qemux86-64." >&2
        return 1
    fi
    local metadata
    metadata="$(image_metadata "$kas_cfg" "$image")" || return 1
    check_release_jobs "$metadata" || return 1

    local poll_interval=5 elapsed=0
    local log_path="/workspace/.release-os-smoke-$$-$(date +%s).log"

    echo "Smoke test: booting $image / $machine under headless QEMU" \
         "(waiting up to ${timeout_s}s for a serial login prompt)..."

    # Never touch a qemu-system process we didn't start ourselves — could
    # belong to another session's own test. Fail closed on detection error
    # too (same discipline as check_builder_idle).
    local rc=0   # see the builder-concurrency check above for why `|| rc=$?`
    docker exec "$BUILDER_CONTAINER" pgrep -f 'qemu-system' >/dev/null 2>&1 || rc=$?
    if [[ $rc -eq 0 ]]; then
        echo "Error: a qemu-system process is already running inside" >&2
        echo "       $BUILDER_CONTAINER — not touching it (may belong to" >&2
        echo "       another session). Refusing to start a second QEMU" >&2
        echo "       instance concurrently." >&2
        return 1
    elif [[ $rc -ne 1 ]]; then
        echo "Error: could not check for an existing qemu-system process" >&2
        echo "       (docker exec/pgrep exited $rc) — failing closed." >&2
        return 1
    fi

    echo "  Ensuring OVMF firmware is built (sstate-cached, idempotent, separate"
    echo "  host tool per meta-duduclaw/README.md \"Usage\")..."
    if ! builder_exec kas shell "$kas_cfg" -c "bitbake ovmf" >/dev/null 2>&1; then
        echo "Error: 'bitbake ovmf' failed — cannot smoke-test without UEFI firmware." >&2
        return 1
    fi
    # runqemu needs qemu-helper-native's recipe sysroot (tunctl/qemu-oe-bridge-helper
    # and the qemu-system binary lookup). With rm_work enabled (local.conf) that
    # work dir is deleted the moment the recipe finishes building, so a smoke run
    # on a freshly baked tree died with "Native sysroot directory ... qemu-helper-
    # native/1.0/recipe-sysroot-native/usr/bin doesn't exist" (2026-09-08).
    # addto_recipe_sysroot is the documented way to bring it back — FORCED with
    # `-C` (invalidate that task's stamp): a plain `-c addto_recipe_sysroot`
    # is a no-op once its stamp exists, and the stamp survives rm_work while
    # the directory does not (measured: "Attempted 1 tasks ... didn't need to
    # be rerun", directory still absent). Cheap and idempotent either way.
    # duduclaw-os.yml also lists the recipe in RM_WORK_EXCLUDE so the sysroot
    # stays put once populated.
    echo "  Ensuring qemu-helper-native's sysroot is populated (rm_work removes it)..."
    if ! builder_exec kas shell "$kas_cfg" -c "bitbake -C addto_recipe_sysroot qemu-helper-native" >/dev/null 2>&1; then
        echo "Error: 'bitbake -C addto_recipe_sysroot qemu-helper-native' failed — runqemu cannot start." >&2
        return 1
    fi

    if [[ "$firmware" == ovmf.secboot ]]; then
        local deploy_dir
        deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
        if ! builder_exec test -s "$deploy_dir/ovmf.secboot.qcow2" ||
           ! builder_exec test -s "$deploy_dir/OvmfPkKek1.pem"; then
            echo "Error: OVMF Secure Boot firmware is missing; build with sb-signing.yml." >&2
            return 1
        fi
    fi

    echo "  Launching runqemu ($firmware, serial console -> $log_path inside container)..."
    docker exec -u 1000 -w /workspace -d "$BUILDER_CONTAINER" bash -c '
        exec kas shell "$1" -c "runqemu $2 nographic serial wic $3 slirp snapshot" > "$4" 2>&1
    ' _ "$kas_cfg" "$image" "$firmware" "$log_path" || return 1

    local seen_login=false died=false
    while (( elapsed < timeout_s )); do
        if docker exec "$BUILDER_CONTAINER" grep -qE "$SMOKE_LOGIN_RE" "$log_path" 2>/dev/null; then
            seen_login=true
            break
        fi
        # Fail fast when runqemu / kas itself has given up (see SMOKE_DIED_RE).
        if docker exec "$BUILDER_CONTAINER" grep -qE "$SMOKE_DIED_RE" "$log_path" 2>/dev/null; then
            died=true
            break
        fi
        sleep "$poll_interval"
        elapsed=$((elapsed + poll_interval))
    done

    # Terminate our own QEMU regardless of outcome. Safe to assume it's
    # "ours": the pre-flight pgrep above already returned "no match" (rc=1)
    # before we launched anything, so any qemu-system process found now was
    # started by this call.
    docker exec "$BUILDER_CONTAINER" pkill -f 'qemu-system' >/dev/null 2>&1 || true
    docker exec "$BUILDER_CONTAINER" pkill -f 'bin/runqemu' >/dev/null 2>&1 || true

    if ! $seen_login; then
        if $died; then
            echo "Error: runqemu exited before a login prompt (~${elapsed}s)." >&2
        else
            echo "Error: smoke test timed out after ${timeout_s}s without a login prompt." >&2
        fi
        echo "       Last 40 lines of $log_path (inside $BUILDER_CONTAINER):" >&2
        docker exec "$BUILDER_CONTAINER" tail -n 40 "$log_path" >&2 2>/dev/null || true
        return 1
    fi

    echo "Smoke test PASS: login prompt reached (~${elapsed}s)."
    docker exec "$BUILDER_CONTAINER" rm -f "$log_path" >/dev/null 2>&1 || true
    return 0
}

# --- package: collect + smoke-test gate + compress + sha256 + minisign -----
#
# manifest.json SCHEMA (DESIGN §3.3/§3.4 — documented here, not just in the
# design doc, so the next reader finds it next to the code that writes it):
#   {
#     "schema": 2,                          this schema's own version
#     "version": "<OS release version>",    e.g. "0.1.0" — the DuDuClaw OS's
#                                            own release line (VERSION file),
#                                            independent of the embedded
#                                            platform version since the
#                                            2026-09 split
#     "platform_version": "<embedded CLI>", e.g. "1.88.0" — the vendored
#                                            DuDuClaw gateway/CLI snapshot's
#                                            version (duduclaw-platform-
#                                            version.inc); provenance only
#     "distro_version_full": "<DISTRO_VERSION>", numeric + milestone suffix,
#                                            read from duduclaw-os.conf —
#                                            the ground truth for "what did
#                                            the image actually report at
#                                            build time" (still composed from
#                                            the embedded platform version,
#                                            NOT the OS release version, until
#                                            the A/B-chain re-bake follow-up)
#     "machine": "<duduclaw-qemux86-64|duduclaw-genericx86-64>",
#     "image": "<bitbake recipe name>",     e.g. "duduclaw-image-appliance"
#     "generated_at": "<ISO-8601 UTC>",
#     "artifact": {"name","size","sha256"}, the primary WIC payload
#     "additional_artifacts": [...]          optional ISO and OTA payloads
#                                            with the same fields
#     "signed_with": "<pubkey file basename>",
#     "rpm_feed": {"note","file_count","total_bytes"}
#                                            AUXILIARY ONLY — the RPM feed
#                                            (tmp/deploy/rpm/, a SIBLING of
#                                            DEPLOY_DIR_IMAGE, not nested
#                                            inside it — the pre-WP-c
#                                            version of this function
#                                            looked in the wrong place and
#                                            would have found nothing) is
#                                            counted/sized here but NOT
#                                            packaged as a separate signed
#                                            artifact this round — see
#                                            DESIGN §5 item 2. A future
#                                            ticket that wants to ship a
#                                            local package mirror /
#                                            incremental-update
#                                            infrastructure would build on
#                                            this field, not invent a new
#                                            lookup.
#   }
# manifest.json is convenience provenance, same discipline as
# make-payload.py's own manifest: NOT part of the trust chain. The
# artifact's own .sha256 + .minisig are what an installer must verify.
#
# This is a DIFFERENT schema from make-payload.py's manifest.json (that one
# lists "files": [...] for a root.raw + .efi PAIR, because it packages an
# OTA delta payload, not a bootable whole-disk image) — DESIGN §3.4
# deliberately does not unify the two; both are documented on their own
# terms so a future consumer doesn't have to reverse-engineer either.
run_package() (
    local version="$1" machine="$2" image="$3" dry_run="$4" skip_smoke="$5" no_sign="${6:-false}"
    local kas_cfg out_dir artifact_base artifact_wic live_image="${7:-}" firmware="${8:-ovmf}"
    if ! kas_cfg="$(kas_cfg_chain "$machine")"; then
        return 1
    fi
    if [[ -z "$kas_cfg" ]]; then
        echo "Error: unknown machine '$machine' (known: ${DEFAULT_MACHINES[*]})" >&2
        return 1
    fi
    out_dir="artifacts/os/v${version}/${machine}"
    artifact_base="duduclaw-os-${machine}-v${version}"
    artifact_wic="${artifact_base}.wic.zst"
    if [[ -n "$live_image" && "$(live_payload_image "$live_image")" != "$image" ]]; then
        echo "Error: --live-image must embed the selected --image." >&2
        return 1
    fi

    echo "Packaging DuDuClaw OS artifacts: v$version / $machine / $image"
    echo "  Output directory: $out_dir"
    echo "  Artifact base:    $artifact_base"
    if $no_sign; then
        echo "  Signing:          SKIPPED (--no-sign) — run 'release-os.sh sign' on the key host"
    else
        echo "  Signing key:      $OS_SIGN_KEY"
    fi

    if $dry_run; then
        echo ""
        echo "[DRY RUN] Would:"
        echo "  1. Resolve the built '$image' wic for $machine via the 'latest'"
        echo "     Yocto convenience symlink (must already exist — this"
        echo "     subcommand never triggers a build; run 'release-os.sh build'"
        echo "     first)."
        echo "  2. Run the headless-QEMU smoke-test gate (see 'smoke' subcommand"
        echo "     / DESIGN §3.2) unless --skip-smoke-test is passed — fails"
        echo "     closed if no serial login prompt within its timeout."
        echo "  3. Compress the resolved .wic with zstd INSIDE the builder"
        echo "     container, writing straight into the bind-mounted \$out_dir"
        echo "     (avoids docker-cp'ing the full sparse .wic — its apparent"
        echo "     size can be far larger than its real content) as:"
        echo "       $out_dir/$artifact_wic"
        echo "     exact flags: zstd -${OS_ZSTD_LEVEL} --long=${OS_ZSTD_LONG} -T4 -f -o ..."
        echo "     then refuse (exit before signing) if the result is >="
        echo "     $GH_ASSET_MAX_BYTES bytes (GitHub's per-asset limit) unless"
        echo "     DUDUCLAW_OS_ALLOW_OVERSIZE=1 is set."
        echo "  4. If trust-chain metadata enables Option A, verify GPT, ESP, signatures and verity."
        echo "     For stock release images, require the matching built ISO and confirm its WIC."
        echo "     Stage ISO/verity/slot-B inputs with the same 2 GiB guard and signing flow."
        echo "     shasum -a 256 -> $out_dir/$artifact_wic.sha256"
        echo "  5. minisign -S -s $OS_SIGN_KEY -m $out_dir/$artifact_wic"
        echo "     -> $out_dir/$artifact_wic.minisig"
        echo "  6. minisign -V self-verify against the pinned OS_RELEASE_PUBKEY"
        echo "     (a payload that can't prove its own integrity on the build"
        echo "     host must never reach a machine — make-payload.py's own"
        echo "     discipline)"
        echo "  7. Write $out_dir/$artifact_base.manifest.json — schema"
        echo "     documented in this script's run_package() header comment"
        echo "     and in DESIGN §3.3/§3.4. NOT part of the trust chain."
        echo "  8. Count (not package) the RPM feed at tmp/deploy/rpm/ as"
        echo "     auxiliary manifest metadata (DESIGN §5 item 2)."
        echo ""
        echo "No files were read or written by this dry run."
        return 0
    fi

    # Real path. Fails closed at every step — never fabricates an artifact
    # list, never signs an empty/partial/unbooted image silently.
    if ! command -v docker >/dev/null 2>&1; then
        echo "Error: docker not found — cannot reach the Yocto builder container." >&2
        return 1
    fi
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$BUILDER_CONTAINER"; then
        echo "Error: builder container '$BUILDER_CONTAINER' is not running." >&2
        echo "       Start it per meta-duduclaw/README.md \"Usage\" first." >&2
        return 1
    fi
    if ! $no_sign; then
        if [[ ! -f "$OS_SIGN_KEY" ]]; then
            echo "Error: OS signing key not found at $OS_SIGN_KEY" >&2
            echo "       (set DUDUCLAW_OS_SIGN_KEY to override the path, or pass" >&2
            echo "       --no-sign on a builder that must not hold the key)." >&2
            return 1
        fi
        if ! command -v minisign >/dev/null 2>&1; then
            echo "Error: minisign not found in PATH." >&2
            return 1
        fi
    fi
    if ! check_builder_idle; then
        return 1
    fi

    echo ""
    echo "Resolving deploy metadata inside $BUILDER_CONTAINER..."
    local metadata deploy_dir image_link version_full
    metadata="$(image_metadata "$kas_cfg" "$image")" || return 1
    deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
    image_link="$(metadata_value "$metadata" IMAGE_LINK_NAME)"
    version_full="$(metadata_value "$metadata" DISTRO_VERSION)"
    if [[ -z "$deploy_dir" || -z "$image_link" || -z "$version_full" ]]; then
        echo "Error: could not resolve deploy metadata for $image." >&2
        return 1
    fi
    local wic_symlink="$deploy_dir/$image_link.wic"
    local wic_real
    wic_real="$(docker exec -u 1000 "$BUILDER_CONTAINER" readlink -f "$wic_symlink" 2>/dev/null || true)"
    if [[ -z "$wic_real" ]] || ! docker exec -u 1000 "$BUILDER_CONTAINER" test -f "$wic_real" 2>/dev/null; then
        echo "Error: no built .wic found at $wic_symlink" >&2
        echo "       (expected the 'latest' convenience symlink Yocto writes" >&2
        echo "       for image '$image' — has that EXACT image (not just any" >&2
        echo "       recipe in its require chain) been built for $machine?)" >&2
        return 1
    fi
    echo "  Resolved wic: $wic_real"

    local -a extra_sources=() extra_names=()
    if trust_chain_requested "$metadata"; then
        require_option_a_config "$metadata" || return 1
        verify_trust_chain "$wic_real" "$deploy_dir" "$version_full" "$metadata" || return 1
        if [[ "$machine" == duduclaw-qemux86-64 ]]; then
            firmware=ovmf.secboot
        fi
        local suffix
        for suffix in slot-b.efi verity-x86-64.raw verity-x86-64.roothash; do
            extra_sources+=("$deploy_dir/duduclaw-os_${version_full}.$suffix")
            extra_names+=("$artifact_base.$suffix")
        done
        if [[ -z "$live_image" ]]; then
            case "$image" in
                duduclaw-image-ab) live_image=duduclaw-image-live ;;
                duduclaw-image-appliance) live_image=duduclaw-image-live-desktop ;;
            esac
        fi
    fi
    if [[ -n "$live_image" ]]; then
        local live_metadata iso
        live_metadata="$(image_metadata "$kas_cfg" "$live_image")" || return 1
        iso="$(metadata_value "$live_metadata" DEPLOY_DIR_IMAGE)/$(metadata_value "$live_metadata" IMAGE_LINK_NAME).iso"
        check_builder_asset_size "$iso" || return 1
        verify_iso_payload "$iso" "$wic_real" || return 1
        extra_sources+=("$iso")
        extra_names+=("$artifact_base.${live_image#duduclaw-image-}.iso")
    fi
    local index
    for ((index=0; index<${#extra_sources[@]}; index++)); do
        check_builder_asset_size "${extra_sources[index]}" || return 1
    done

    if ! $skip_smoke; then
        echo ""
        if ! run_smoke_test "$machine" "$image" 300 "$firmware"; then
            echo "Error: smoke-test gate failed — refusing to sign an image that" >&2
            echo "       did not prove it can boot to a login prompt." >&2
            return 1
        fi
    else
        echo "" >&2
        echo "WARNING: --skip-smoke-test passed — packaging an image that was" >&2
        echo "         NOT verified to boot this run. Debugging use only, never" >&2
        echo "         for a real release." >&2
    fi

    mkdir -p "$out_dir"
    local stage
    stage="$(mktemp -d "$out_dir/.package.XXXXXX")"
    trap 'rm -r -- "$stage" </dev/null' EXIT
    echo "Compressing WIC inside $BUILDER_CONTAINER..."
    builder_exec zstd "-${OS_ZSTD_LEVEL}" "--long=${OS_ZSTD_LONG}" -T4 -f \
        -o "/workspace/$stage/$artifact_wic" "$wic_real" || return 1
    for ((index=0; index<${#extra_sources[@]}; index++)); do
        builder_exec cp -- "${extra_sources[index]}" "/workspace/$stage/${extra_names[index]}" || return 1
    done

    local payload
    for payload in "$artifact_wic" ${extra_names[@]+"${extra_names[@]}"}; do
        check_asset_size "$stage/$payload" || return 1
        ( cd "$stage" && shasum -a 256 "$payload" > "$payload.sha256" ) || return 1
        if ! $no_sign; then
            sign_artifact "$stage/$payload" "DuDuClaw OS v$version ($machine, $image)" || return 1
        fi
    done

    # RPM feed: auxiliary metadata only this round (see run_package()'s own
    # header comment + DESIGN §5 item 2). Sibling of deploy/images/, NOT
    # nested inside DEPLOY_DIR_IMAGE — the pre-WP-c version of this
    # function searched only inside DEPLOY_DIR_IMAGE itself and would have
    # silently found nothing; fixed here, and its output is actually read
    # (not just "path looks right") before being trusted.
    local rpm_dir rpm_count rpm_size
    rpm_dir="$(dirname "$(dirname "$deploy_dir")")/rpm"
    rpm_count="$(docker exec -u 1000 "$BUILDER_CONTAINER" bash -c "find '$rpm_dir' -type f 2>/dev/null | wc -l" 2>/dev/null | tr -d ' ')"
    rpm_size="$(docker exec -u 1000 "$BUILDER_CONTAINER" bash -c "du -sb '$rpm_dir' 2>/dev/null | cut -f1" 2>/dev/null | tr -d ' ')"
    echo "  RPM feed ($rpm_dir): ${rpm_count:-0} files, ${rpm_size:-0} bytes (auxiliary, not shipped as a signed artifact this round)"

    local artifact_sha platform_v
    artifact_sha="$(shasum -a 256 "$stage/$artifact_wic" | awk '{print $1}')"
    platform_v="$(grep -m1 -E "^DUDUCLAW_PLATFORM_VERSION = \"$SEMVER\"" "$PLATFORM_VERSION_INC" 2>/dev/null | sed -E "s/.*\"($SEMVER)\".*/\1/")"
    python3 - "$stage" "$artifact_base" "$version" "$version_full" "$machine" "$image" "$artifact_wic" "$artifact_sha" "${rpm_count:-0}" "${rpm_size:-0}" "$OS_SIGN_KEY" "${platform_v:-}" "$OS_ZSTD_LONG" ${extra_names[@]+"${extra_names[@]}"} <<'PYEOF'
import json, sys, datetime, pathlib
out_dir, artifact_base, version, version_full, machine, image, artifact_wic, artifact_sha, rpm_count, rpm_size, sign_key, platform_version, zstd_long = sys.argv[1:14]
wic_path = pathlib.Path(out_dir, artifact_wic)
manifest = {
    "schema": 2,
    "version": version,
    "platform_version": platform_version or None,
    "distro_version_full": version_full,
    "machine": machine,
    "image": image,
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "artifact": {
        "name": artifact_wic,
        "size": wic_path.stat().st_size,
        "sha256": artifact_sha,
    },
    # zstd was run with --long=<N> (2026-09-09 incident, see this script's
    # top-of-file header) -- the decompressor must pass the SAME --long=<N>
    # (or a big enough --memory=) or it will refuse the frame.
    "decompress_hint": f"zstd -d --long={zstd_long} <file>",
    "signed_with": pathlib.Path(sign_key).name.replace(".key", ".pub"),
    "rpm_feed": {
        "note": ("auxiliary provenance only -- NOT part of the signed artifact "
                 "set this round, see DESIGN-os-release-pipeline-2026-08.md §5 item 2"),
        "file_count": int(rpm_count) if rpm_count.isdigit() else None,
        "total_bytes": int(rpm_size) if rpm_size.isdigit() else None,
    },
}
if sys.argv[14:]:
    manifest["additional_artifacts"] = [
        {"name": name, "size": pathlib.Path(out_dir, name).stat().st_size,
         "sha256": pathlib.Path(out_dir, f"{name}.sha256").read_text().split()[0]}
        for name in sys.argv[14:]
    ]
pathlib.Path(out_dir, f"{artifact_base}.manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
PYEOF
    # Commit the manifest last so readers never see it describe an incomplete set.
    for payload in "$artifact_wic" ${extra_names[@]+"${extra_names[@]}"}; do
        mv -f -- "$stage/$payload" "$stage/$payload.sha256" "$out_dir/" || return 1
        if $no_sign; then
            rm -f -- "$out_dir/$payload.minisig" || return 1
        else
            mv -f -- "$stage/$payload.minisig" "$out_dir/" || return 1
        fi
    done
    mv -f -- "$stage/$artifact_base.manifest.json" "$out_dir/" || return 1
    echo "Packaged: $out_dir"
    printf '  %s\n' "$artifact_wic" ${extra_names[@]+"${extra_names[@]}"}
    if $no_sign; then
        echo "Copy the staged set to the key host and run 'release-os.sh sign v$version --machine $machine'."
    fi
)

check_builder_asset_size() {
    local bytes
    bytes="$(builder_exec stat -Lc %s -- "$1")" || return 1
    check_asset_bytes "$1" "$bytes"
}

check_asset_size() {
    local bytes
    bytes="$(stat -f%z "$1" 2>/dev/null || stat -c%s -- "$1" 2>/dev/null)" || return 1
    check_asset_bytes "$1" "$bytes"
}

check_asset_bytes() {
    local file="$1" bytes="$2"
    if [[ ! "$bytes" =~ ^[0-9]+$ || "$bytes" == 0 ]]; then
        echo "Error: empty or unreadable release asset: $file" >&2
        return 1
    fi
    if (( bytes >= GH_ASSET_MAX_BYTES )); then
        if [[ "${DUDUCLAW_OS_ALLOW_OVERSIZE:-0}" != 1 ]]; then
            echo "Error: $file is $bytes bytes, at or above the 2 GiB per-asset limit." >&2
            return 1
        fi
        echo "Warning: $file exceeds the 2 GiB limit; DUDUCLAW_OS_ALLOW_OVERSIZE=1." >&2
    fi
}

# sign_artifact <file> <trusted comment> — minisign -S with the OS key, then
# minisign -V against the pinned OS_RELEASE_PUBKEY. Shared by 'package' and
# 'sign' so the two paths cannot drift.
sign_artifact() {
    local file="$1" comment="$2"
    if ! minisign -S -s "$OS_SIGN_KEY" -m "$file" -t "$comment"; then
        echo "Error: minisign signing failed." >&2
        return 1
    fi
    if ! minisign -V -m "$file" -P "$OS_RELEASE_PUBKEY" >/dev/null; then
        echo "Error: self-verification against OS_RELEASE_PUBKEY failed — a" >&2
        echo "       payload that cannot verify itself must never ship." >&2
        return 1
    fi
}

# Emit a validated image name followed by the staged payload basenames.
# The shape check also keeps the manifest from selecting arbitrary paths.
manifest_payloads() {
    python3 - "$@" <<'PYEOF'
import hashlib
import json
import pathlib
import re
import sys

manifest, base, version, machine, verify = sys.argv[1:]
path = pathlib.Path(manifest)
try:
    data = json.loads(path.read_text())
    image = data["image"]
    if data["version"] != version or data["machine"] != machine:
        raise ValueError("release version or machine mismatch")
    if not re.fullmatch(r"[a-z0-9][a-z0-9+_.-]*", image):
        raise ValueError("invalid image recipe")

    wic = f"{base}.wic.zst"
    allowed = {f"{base}.{suffix}" for suffix in (
        "live.iso", "live-desktop.iso", "slot-b.efi", "verity-x86-64.raw", "verity-x86-64.roothash"
    )}
    entries = [data["artifact"], *data.get("additional_artifacts", [])]
    names = [entry["name"] for entry in entries]
    if names[0] != wic or not set(names[1:]) <= allowed or len(names) != len(set(names)):
        raise ValueError("unexpected or duplicate artifact name")
    if verify == "true":
        for entry in entries:
            name = entry["name"]
            payload = path.parent / name
            checksum = path.parent / f"{name}.sha256"
            if payload.stat().st_size != entry["size"]:
                raise ValueError(f"{name}: size mismatch")
            with payload.open("rb") as contents:
                digest = hashlib.sha256()
                for chunk in iter(lambda: contents.read(1024 * 1024), b""):
                    digest.update(chunk)
            actual = digest.hexdigest()
            if actual != entry["sha256"] or checksum.read_text().split() != [actual, name]:
                raise ValueError(f"{name}: SHA-256 mismatch")
except (OSError, ValueError, TypeError, KeyError) as error:
    sys.exit(f"Error: invalid release manifest or artifacts: {error}")
print(image, *names, sep="\n")
PYEOF
}

# Sign the same staged set when the build host used package --no-sign.
run_sign() {
    local version="$1" machine="$2" out_dir artifact_base payload_list image payload
    out_dir="artifacts/os/v${version}/${machine}"
    artifact_base="duduclaw-os-${machine}-v${version}"

    if [[ ! -f "$OS_SIGN_KEY" ]]; then
        echo "Error: OS signing key not found at $OS_SIGN_KEY" >&2
        return 1
    fi
    if ! command -v minisign >/dev/null 2>&1; then
        echo "Error: minisign not found in PATH." >&2
        return 1
    fi
    payload_list="$(manifest_payloads "$out_dir/$artifact_base.manifest.json" "$artifact_base" \
        "$version" "$machine" true)" || return 1
    image="${payload_list%%$'\n'*}"
    payload_list="${payload_list#*$'\n'}"
    while IFS= read -r payload; do
        check_asset_size "$out_dir/$payload" || return 1
    done <<< "$payload_list"
    while IFS= read -r payload; do
        sign_artifact "$out_dir/$payload" "DuDuClaw OS v$version ($machine, $image)" || return 1
        echo "Signed: $out_dir/$payload.minisig"
    done <<< "$payload_list"
    echo "Next: ./scripts/release-os.sh publish v$version --machine $machine"
}

# --- publish: upload the packaged artifact set as a GitHub Release ----------
# Consumes what run_package() staged locally (never rebuilds/re-signs).
# Fail-closed integrity gate first: re-verify the minisig against the pinned
# OS_RELEASE_PUBKEY and re-check the sidecar .sha256 before anything leaves
# this machine — an artifact that cannot prove its own integrity on the build
# host must never reach a download page. Idempotent: creates the release if
# absent, else uploads with --clobber so a re-run replaces same-named assets.
run_publish() {
    local version="$1" machine="$2" dry_run="$3"
    local out_dir artifact_base artifact_wic tag
    out_dir="artifacts/os/v${version}/${machine}"
    artifact_base="duduclaw-os-${machine}-v${version}"
    artifact_wic="${artifact_base}.wic.zst"
    tag="v${version}"

    echo "Publishing DuDuClaw OS release: $tag / $machine -> $OS_GH_REPO"
    echo "  Local artifact dir: $out_dir"

    local manifest="$out_dir/$artifact_base.manifest.json" payload_list payload
    local files=("$manifest")
    payload_list="$(manifest_payloads "$manifest" "$artifact_base" "$version" "$machine" false)" || return 1
    payload_list="${payload_list#*$'\n'}"
    while IFS= read -r payload; do
        files+=("$out_dir/$payload" "$out_dir/$payload.sha256" "$out_dir/$payload.minisig")
    done <<< "$payload_list"
    local f missing=false
    for f in "${files[@]}"; do
        if [[ ! -s "$f" ]]; then
            echo "Error: missing/empty artifact: $f" >&2
            missing=true
        fi
    done
    if $missing; then
        echo "       Run 'release-os.sh package $tag --machine $machine' first." >&2
        return 1
    fi

    if $dry_run; then
        echo ""
        echo "[DRY RUN] Would:"
        echo "  1. Verify every payload against the pinned OS_RELEASE_PUBKEY"
        echo "     and check its manifest digest and .sha256 sidecar"
        echo "     (fail-closed — never publish an unverifiable set)."
        echo "  2. gh release create/edit $tag --repo $OS_GH_REPO and upload:"
        for f in "${files[@]}"; do echo "       $(basename "$f")"; done
        echo ""
        echo "No gh/network calls were made."
        return 0
    fi

    if ! command -v gh >/dev/null 2>&1; then
        echo "Error: gh (GitHub CLI) not found in PATH." >&2
        return 1
    fi
    if ! command -v minisign >/dev/null 2>&1; then
        echo "Error: minisign not found in PATH." >&2
        return 1
    fi

    for f in "${files[@]}"; do
        check_asset_size "$f" || return 1
    done
    manifest_payloads "$manifest" "$artifact_base" "$version" "$machine" true >/dev/null || return 1
    while IFS= read -r payload; do
        if ! minisign -V -m "$out_dir/$payload" -P "$OS_RELEASE_PUBKEY" >/dev/null; then
            echo "Error: signature verification failed for $payload." >&2
            return 1
        fi
    done <<< "$payload_list"

    # Honesty gate: a PRIVATE repo's release assets are NOT publicly
    # downloadable. Warn (don't block) — flipping repo visibility is the
    # operator's call, not a release-script side effect.
    local is_private
    is_private="$(gh repo view "$OS_GH_REPO" --json isPrivate -q .isPrivate 2>/dev/null || echo unknown)"
    if [[ "$is_private" == "true" ]]; then
        echo "" >&2
        echo "NOTE: $OS_GH_REPO is PRIVATE — this release and its assets will NOT be" >&2
        echo "      publicly downloadable until you make the repo public" >&2
        echo "      (gh repo edit $OS_GH_REPO --visibility public). Uploading anyway." >&2
    fi

    if gh release view "$tag" --repo "$OS_GH_REPO" >/dev/null 2>&1; then
        echo "  Release $tag already exists — uploading assets with --clobber."
        if ! gh release upload "$tag" "${files[@]}" --repo "$OS_GH_REPO" --clobber; then
            echo "Error: gh release upload failed." >&2
            return 1
        fi
    else
        echo "  Creating release $tag."
        if ! gh release create "$tag" "${files[@]}" \
            --repo "$OS_GH_REPO" \
            --title "DuDuClaw OS $tag" \
            --notes "DuDuClaw OS $tag — $machine image.

Verify before flashing:
    minisign -V -P $OS_RELEASE_PUBKEY -m $artifact_wic
    shasum -a 256 -c $artifact_wic.sha256

Artifacts:
- $artifact_wic — zstd-compressed whole-disk image (decompress with zstd -d --long=$OS_ZSTD_LONG, then flash with bmaptool/dd; --long=$OS_ZSTD_LONG on the decompressor is REQUIRED, or use --memory=128MiB)
- $artifact_wic.sha256, $artifact_wic.minisig — integrity
- $artifact_base.manifest.json — build provenance (NOT part of the trust chain)"; then
            echo "Error: gh release create failed." >&2
            return 1
        fi
    fi

    echo ""
    echo "Published: https://github.com/$OS_GH_REPO/releases/tag/$tag"
    for f in "${files[@]}"; do echo "  $(basename "$f")"; done
}

# --- arg parsing --------------------------------------------------------
if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi

case "$1" in
    audit)
        run_os_audit
        exit 0
        ;;
    plan)
        shift
        VERSION=""
        MACHINE="${DEFAULT_MACHINES[0]}"
        IMAGE="$DEFAULT_IMAGE"
        if [[ $# -gt 0 && "$1" != --* ]]; then VERSION="$1"; shift; fi
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --machine) shift; MACHINE="${1:-}" ;;
                --image) shift; IMAGE="${1:-}" ;;
                *) echo "Error: unknown option '$1'" >&2; exit 1 ;;
            esac
            shift
        done
        if [[ -z "$VERSION" ]]; then VERSION="$(read_os_version)" || exit 1; fi
        run_plan "${VERSION#v}" "$MACHINE" "$IMAGE"
        exit $?
        ;;
    build)
        shift
        VERSION=""
        MACHINE="${DEFAULT_MACHINES[0]}"
        IMAGE="$DEFAULT_IMAGE"
        DRY_RUN=false
        if [[ $# -gt 0 && "$1" != --* ]]; then VERSION="$1"; shift; fi
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --machine) shift; MACHINE="${1:-}" ;;
                --image) shift; IMAGE="${1:-}" ;;
                --dry-run) DRY_RUN=true ;;
                *) echo "Error: unknown option '$1'" >&2; exit 1 ;;
            esac
            shift
        done
        if [[ -z "$VERSION" ]]; then VERSION="$(read_os_version)" || exit 1; fi
        run_build "${VERSION#v}" "$MACHINE" "$IMAGE" "$DRY_RUN"
        exit $?
        ;;
    smoke)
        shift
        VERSION=""
        MACHINE="${DEFAULT_MACHINES[0]}"
        IMAGE="$DEFAULT_IMAGE"
        TIMEOUT=300
        FIRMWARE=ovmf
        if [[ $# -gt 0 && "$1" != --* ]]; then VERSION="$1"; shift; fi
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --machine) shift; MACHINE="${1:-}" ;;
                --image) shift; IMAGE="${1:-}" ;;
                --timeout) shift; TIMEOUT="${1:-}" ;;
                --ovmf-secboot) FIRMWARE=ovmf.secboot ;;
                *) echo "Error: unknown option '$1'" >&2; exit 1 ;;
            esac
            shift
        done
        # VERSION is used only for log messages here (the actual boot target
        # is --image/--machine), but default it for a consistent CLI surface.
        if [[ -z "$VERSION" ]]; then VERSION="$(read_os_version)" || exit 1; fi
        if ! command -v docker >/dev/null 2>&1; then
            echo "Error: docker not found — cannot reach the Yocto builder container." >&2
            exit 1
        fi
        if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$BUILDER_CONTAINER"; then
            echo "Error: builder container '$BUILDER_CONTAINER' is not running." >&2
            exit 1
        fi
        run_smoke_test "$MACHINE" "$IMAGE" "$TIMEOUT" "$FIRMWARE"
        exit $?
        ;;
    package)
        shift
        VERSION=""
        MACHINE="${DEFAULT_MACHINES[0]}"
        IMAGE="$DEFAULT_IMAGE"
        DRY_RUN=false
        SKIP_SMOKE=false
        NO_SIGN=false
        LIVE_IMAGE=""
        FIRMWARE=ovmf
        if [[ $# -gt 0 && "$1" != --* ]]; then VERSION="$1"; shift; fi
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --machine) shift; MACHINE="${1:-}" ;;
                --image) shift; IMAGE="${1:-}" ;;
                --dry-run) DRY_RUN=true ;;
                --skip-smoke-test) SKIP_SMOKE=true ;;
                --no-sign) NO_SIGN=true ;;
                --live-image) shift; LIVE_IMAGE="${1:?missing live image recipe}" ;;
                --ovmf-secboot) FIRMWARE=ovmf.secboot ;;
                *) echo "Error: unknown option '$1'" >&2; exit 1 ;;
            esac
            shift
        done
        if [[ -z "$VERSION" ]]; then VERSION="$(read_os_version)" || exit 1; fi
        run_package "${VERSION#v}" "$MACHINE" "$IMAGE" "$DRY_RUN" "$SKIP_SMOKE" "$NO_SIGN" "$LIVE_IMAGE" "$FIRMWARE"
        exit $?
        ;;
    sign)
        shift
        VERSION=""
        MACHINE="${DEFAULT_MACHINES[0]}"
        if [[ $# -gt 0 && "$1" != --* ]]; then VERSION="$1"; shift; fi
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --machine) shift; MACHINE="${1:-}" ;;
                *) echo "Error: unknown option '$1'" >&2; exit 1 ;;
            esac
            shift
        done
        if [[ -z "$VERSION" ]]; then VERSION="$(read_os_version)" || exit 1; fi
        run_sign "${VERSION#v}" "$MACHINE"
        exit $?
        ;;
    publish)
        shift
        VERSION=""
        MACHINE="${DEFAULT_MACHINES[0]}"
        DRY_RUN=false
        if [[ $# -gt 0 && "$1" != --* ]]; then VERSION="$1"; shift; fi
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --machine) shift; MACHINE="${1:-}" ;;
                --dry-run) DRY_RUN=true ;;
                *) echo "Error: unknown option '$1'" >&2; exit 1 ;;
            esac
            shift
        done
        if [[ -z "$VERSION" ]]; then VERSION="$(read_os_version)" || exit 1; fi
        run_publish "${VERSION#v}" "$MACHINE" "$DRY_RUN"
        exit $?
        ;;
    *)
        usage
        exit 1
        ;;
esac
