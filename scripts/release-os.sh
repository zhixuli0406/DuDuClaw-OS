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
# BB_NUMBER_THREADS/PARALLEL_MAKE for the 8 GB builder VM). Set
# DUDUCLAW_OS_KAS_OVERLAY= (empty) to disable the overlay, or to another path
# to swap it; see kas_cfg_chain() below for the exact chaining/fail-closed
# rules. A large Linux builder (the GCP n2-standard-16, 2026-10) uses
# DUDUCLAW_OS_KAS_OVERLAY=meta-duduclaw/kas/release-linux-builder.yml — four
# parallel jobs without the -j1 throttle. Both overlays retain OE-core's
# default SPDX/SBOM generation for compliance.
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
# VM. OE-core's default SPDX/SBOM generation remains enabled (restored in
# v1.0.0 legal remediation), so deploy/spdx must not be pruned mid-bake.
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

# Variant for commands that consume standard input (e.g. heredoc scripts).
builder_exec_stdin() {
    docker exec -i -u 1000 -w /workspace "$BUILDER_CONTAINER" "$@"
}

image_metadata() {
    local image="$2"
    if [[ ! "$image" =~ ^[a-z0-9][a-z0-9+_.-]*$ ]]; then
        echo "Error: invalid Yocto image recipe: $image" >&2
        return 1
    fi
    builder_exec bash -o pipefail -c '
        kas shell "$1" -c "bitbake -e $2" |
            grep -E "^(export )?(DEPLOY_DIR_IMAGE|DEPLOY_DIR_SRC|TMPDIR|PKGDATA_DIR|IMAGE_LINK_NAME|IMAGE_NAME|LICENSE_DIRECTORY|SSTATE_PKGARCH|TARGET_SYS|TUNE_PKGARCH|MACHINE_ARCH|TARGET_OS|TARGET_VENDOR|INHERIT|DISTRO_VERSION|DUDUCLAW_SB_ENABLE|DUDUCLAW_VERITY_ENABLE|DUDUCLAW_TPM_ENABLE|UKI_SB_KEY|UKI_SB_CERT|DUDUCLAW_SB_ENROLL_KEYDIR|DUDUCLAW_PCR_PRIVATE_KEY|DUDUCLAW_PCR_PUBLIC_KEY|BB_NUMBER_THREADS|PARALLEL_MAKE)="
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
            echo "  DISTRO_VERSION (image and UKI): $distro_v"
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
        echo "  5. Capture immutable build-time copyleft source snapshot(s)"
        echo "     (<stem>.copyleft-snapshot.json) binding image SHA-256, same-batch"
        echo "     pkgdata PN-PV-PR, and deploy/sources archive SHA-256 digests."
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

    local metadata build_deploy_dir build_version_full build_image_link payload iso payload_metadata
    local payload_deploy_dir payload_image_link payload_version_full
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
    build_deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
    build_version_full="$(metadata_value "$metadata" DISTRO_VERSION)"
    build_image_link="$(metadata_value "$metadata" IMAGE_LINK_NAME)"
    if [[ -z "$build_deploy_dir" || -z "$build_image_link" ]]; then
        echo "Error: could not resolve the built image's deploy path." >&2
        return 1
    fi
    echo "  DEPLOY_DIR_IMAGE = $build_deploy_dir"
    if [[ -n "$payload" ]]; then
        iso="$build_deploy_dir/$build_image_link.iso"
        payload_metadata="$(image_metadata "$kas_cfg" "$payload")" || return 1
        payload_deploy_dir="$(metadata_value "$payload_metadata" DEPLOY_DIR_IMAGE)"
        payload_image_link="$(metadata_value "$payload_metadata" IMAGE_LINK_NAME)"
        payload_version_full="$(metadata_value "$payload_metadata" DISTRO_VERSION)"
        if trust_chain_requested "$metadata"; then
            verify_trust_chain "$payload_deploy_dir/$payload_image_link.wic" "$payload_deploy_dir" "$payload_version_full" "$payload_metadata" || return 1
            verify_iso_payload "$iso" "$payload_deploy_dir/$payload_image_link.wic" || return 1
        fi
        if [[ "${DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE:-0}" == 1 ]]; then
            capture_copyleft_source_snapshot "$iso" ".iso" "$metadata" "$machine" ||
                echo "Warning: build-time copyleft source snapshot skipped for $image (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
            verify_existing_copyleft_source_snapshot "$payload_deploy_dir/$payload_image_link.wic" ".wic" "$payload_metadata" ||
                echo "Warning: embedded payload WIC copyleft source snapshot check skipped for $payload (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
        else
            capture_copyleft_source_snapshot "$iso" ".iso" "$metadata" "$machine" || return 1
            verify_existing_copyleft_source_snapshot "$payload_deploy_dir/$payload_image_link.wic" ".wic" "$payload_metadata" || return 1
        fi
    else
        if trust_chain_requested "$metadata"; then
            verify_trust_chain "$build_deploy_dir/$build_image_link.wic" "$build_deploy_dir" "$build_version_full" "$metadata" || return 1
        fi
        if [[ "${DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE:-0}" == 1 ]]; then
            capture_copyleft_source_snapshot "$build_deploy_dir/$build_image_link.wic" ".wic" "$metadata" "$machine" ||
                echo "Warning: build-time copyleft source snapshot skipped for $image (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
        else
            capture_copyleft_source_snapshot "$build_deploy_dir/$build_image_link.wic" ".wic" "$metadata" "$machine" || return 1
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
#     "platform_version": "<embedded CLI>", e.g. "1.89.0" — the vendored
#                                            DuDuClaw gateway/CLI snapshot's
#                                            version (duduclaw-platform-
#                                            version.inc); provenance only
#     "distro_version_full": "<DISTRO_VERSION>", including any suffix,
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
#     "additional_artifacts": [...]          optional ISO, OTA, and compliance
#                                            artifacts with the same fields
#     "compliance_artifacts": {...}          explicit status record for
#                                            spdx_sbom, license_manifest,
#                                            live_spdx_sbom, live_license_manifest,
#                                            written_offer, notice, and
#                                            copyleft_sources (deploy/sources)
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
        echo "     Verify and collect same-batch compliance artifacts (fail-closed by default):"
        echo "       - primary WIC (and live ISO, when paired) SPDX SBOM + license.manifest,"
        echo "       - repo-root WRITTEN-OFFER.txt and NOTICE,"
        echo "       - immutable build-time copyleft source snapshot (<stem>.copyleft-snapshot.json)"
        echo "         re-hashed against the built image, license.manifest, and deploy/sources."
        echo "     Stage ISO/verity/slot-B/compliance inputs with the same 2 GiB guard and signing flow."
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
    local metadata deploy_dir deploy_dir_src image_link image_name license_dir sstate_pkgarch inherit_classes version_full
    metadata="$(image_metadata "$kas_cfg" "$image")" || return 1
    deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
    deploy_dir_src="$(metadata_value "$metadata" DEPLOY_DIR_SRC)"
    image_link="$(metadata_value "$metadata" IMAGE_LINK_NAME)"
    image_name="$(metadata_value "$metadata" IMAGE_NAME)"
    license_dir="$(metadata_value "$metadata" LICENSE_DIRECTORY)"
    sstate_pkgarch="$(metadata_value "$metadata" SSTATE_PKGARCH)"
    inherit_classes="$(metadata_value "$metadata" INHERIT)"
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

    local -a extra_sources=() extra_names=() host_sources=() host_names=() copyleft_archive_names=()
    local spdx_name="" license_manifest_name="" written_offer_name="" notice_name=""
    local live_spdx_name="" live_license_manifest_name="" copyleft_sources_name=""
    local primary_lic_src="" live_lic_src="" iso_real=""
    local live_stem="" live_deploy_dir="" live_image_link="" live_license_dir="" live_sstate_pkgarch="" live_suffix=""
    local allow_missing_compliance="${DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE:-0}"
    if [[ "$allow_missing_compliance" == 1 ]] && ! $no_sign; then
        echo "Error: DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1 is for unsigned local debugging only (pass --no-sign)." >&2
        return 1
    fi
    local wic_stem
    wic_stem="$(basename "$wic_real" .wic)"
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
        live_deploy_dir="$(metadata_value "$live_metadata" DEPLOY_DIR_IMAGE)"
        live_image_link="$(metadata_value "$live_metadata" IMAGE_LINK_NAME)"
        live_license_dir="$(metadata_value "$live_metadata" LICENSE_DIRECTORY)"
        live_sstate_pkgarch="$(metadata_value "$live_metadata" SSTATE_PKGARCH)"
        live_suffix="${live_image#duduclaw-image-}"
        iso="$live_deploy_dir/$live_image_link.iso"
        iso_real="$(docker exec -u 1000 "$BUILDER_CONTAINER" readlink -f "$iso" 2>/dev/null || true)"
        if [[ -z "$iso_real" ]] || ! docker exec -u 1000 "$BUILDER_CONTAINER" test -f "$iso_real" 2>/dev/null; then
            echo "Error: no built .iso found at $iso" >&2
            return 1
        fi
        live_stem="$(basename "$iso_real" .iso)"
        check_builder_asset_size "$iso_real" || return 1
        verify_iso_payload "$iso_real" "$wic_real" || return 1
        extra_sources+=("$iso_real")
        extra_names+=("$artifact_base.$live_suffix.iso")
    fi

    # Compliance artifacts (H-04 / P1-1): require same-batch SPDX SBOM and
    # license.manifest matching the resolved WIC (and live ISO, if paired),
    # plus repo-root WRITTEN-OFFER.txt, NOTICE, and Yocto archiver
    # deploy/sources verification. Fail closed on missing or cross-batch
    # artifacts unless DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1 is set.
    local resolved
    if resolved="$(resolve_same_batch_spdx "$deploy_dir" "$wic_stem" "$image_link")"; then
        if [[ "$resolved" == *.spdx.tar.zst ]]; then
            spdx_name="$artifact_base.spdx.tar.zst"
        else
            spdx_name="$artifact_base.spdx.json"
        fi
        extra_sources+=("$resolved")
        extra_names+=("$spdx_name")
        echo "  Compliance SPDX SBOM (primary): $resolved -> $spdx_name"
    elif [[ "$allow_missing_compliance" == 1 ]]; then
        echo "Warning: same-batch SPDX SBOM missing for $wic_stem (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
    else
        echo "Error: same-batch SPDX SBOM missing or mismatched for $wic_stem in $deploy_dir." >&2
        echo "       Expected $wic_stem.spdx.json (or .spdx.tar.zst). Set DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1 only for local debugging." >&2
        return 1
    fi

    if resolved="$(resolve_same_batch_license_manifest "$deploy_dir" "$license_dir" "$sstate_pkgarch" "$wic_stem" "$image_link")"; then
        primary_lic_src="$resolved"
        license_manifest_name="$artifact_base.license.manifest"
        extra_sources+=("$resolved")
        extra_names+=("$license_manifest_name")
        echo "  Compliance license.manifest (primary): $resolved -> $license_manifest_name"
    elif [[ "$allow_missing_compliance" == 1 ]]; then
        echo "Warning: same-batch license.manifest missing for $wic_stem (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
    else
        echo "Error: same-batch license.manifest missing or mismatched for $wic_stem." >&2
        echo "       Expected license manifest directory matching $wic_stem. Set DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1 only for local debugging." >&2
        return 1
    fi

    if [[ -n "$live_image" ]]; then
        if resolved="$(resolve_same_batch_spdx "$live_deploy_dir" "$live_stem" "$live_image_link")"; then
            if [[ "$resolved" == *.spdx.tar.zst ]]; then
                live_spdx_name="$artifact_base.$live_suffix.spdx.tar.zst"
            else
                live_spdx_name="$artifact_base.$live_suffix.spdx.json"
            fi
            extra_sources+=("$resolved")
            extra_names+=("$live_spdx_name")
            echo "  Compliance SPDX SBOM ($live_suffix): $resolved -> $live_spdx_name"
        elif [[ "$allow_missing_compliance" == 1 ]]; then
            echo "Warning: same-batch SPDX SBOM missing for live image $live_stem (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
        else
            echo "Error: same-batch SPDX SBOM missing or mismatched for live image $live_stem in $live_deploy_dir." >&2
            return 1
        fi

        if resolved="$(resolve_same_batch_license_manifest "$live_deploy_dir" "$live_license_dir" "$live_sstate_pkgarch" "$live_stem" "$live_image_link")"; then
            live_lic_src="$resolved"
            live_license_manifest_name="$artifact_base.$live_suffix.license.manifest"
            extra_sources+=("$resolved")
            extra_names+=("$live_license_manifest_name")
            echo "  Compliance license.manifest ($live_suffix): $resolved -> $live_license_manifest_name"
        elif [[ "$allow_missing_compliance" == 1 ]]; then
            echo "Warning: same-batch license.manifest missing for live image $live_stem (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
        else
            echo "Error: same-batch license.manifest missing or mismatched for live image $live_stem." >&2
            return 1
        fi
    fi

    if [[ -s "$REPO_ROOT/WRITTEN-OFFER.txt" ]]; then
        written_offer_name="$artifact_base.WRITTEN-OFFER.txt"
        host_sources+=("$REPO_ROOT/WRITTEN-OFFER.txt")
        host_names+=("$written_offer_name")
        echo "  Compliance WRITTEN-OFFER.txt: $REPO_ROOT/WRITTEN-OFFER.txt -> $written_offer_name"
    else
        echo "Error: required compliance file missing or empty: $REPO_ROOT/WRITTEN-OFFER.txt" >&2
        return 1
    fi

    if [[ -s "$REPO_ROOT/NOTICE" ]]; then
        notice_name="$artifact_base.NOTICE"
        host_sources+=("$REPO_ROOT/NOTICE")
        host_names+=("$notice_name")
        echo "  Compliance NOTICE: $REPO_ROOT/NOTICE -> $notice_name"
    else
        echo "Error: required compliance file missing or empty: $REPO_ROOT/NOTICE" >&2
        return 1
    fi

    local src_dir src_recipe_count=0 src_count=0 src_size=0 src_status="not_produced"
    local src_part_count=0 src_total_sha256="" src_total_size=0
    local primary_snapshot="$deploy_dir/$wic_stem.copyleft-snapshot.json"
    local live_snapshot=""
    [[ -n "$live_image" ]] && live_snapshot="$live_deploy_dir/$live_stem.copyleft-snapshot.json"
    src_dir="${deploy_dir_src:-$(dirname "$(dirname "$deploy_dir")")/sources}"
    local -a snapshot_triplets=()
    if [[ -n "$primary_lic_src" ]]; then
        snapshot_triplets+=("$primary_snapshot" "$wic_real" "$primary_lic_src")
    fi
    if [[ -n "$live_image" && -n "$live_lic_src" && -n "$iso_real" ]]; then
        snapshot_triplets+=("$live_snapshot" "$iso_real" "$live_lic_src")
    fi
    local missing_snapshot=false
    if [[ ${#snapshot_triplets[@]} -eq 0 ]] ||
       ! docker exec -u 1000 "$BUILDER_CONTAINER" test -d "$src_dir" 2>/dev/null ||
       ! docker exec -u 1000 "$BUILDER_CONTAINER" test -f "$primary_snapshot" 2>/dev/null ||
       { [[ -n "$live_snapshot" ]] && ! docker exec -u 1000 "$BUILDER_CONTAINER" test -f "$live_snapshot" 2>/dev/null; }; then
        missing_snapshot=true
    fi
    if $missing_snapshot; then
        if [[ "$allow_missing_compliance" == 1 ]]; then
            src_status="missing_allowed"
            echo "Warning: immutable build-time copyleft source snapshot or deploy/sources missing (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
        else
            echo "Error: immutable build-time copyleft source snapshot or deploy/sources missing." >&2
            echo "       Expected: $primary_snapshot${live_snapshot:+ and $live_snapshot} + $src_dir" >&2
            echo "       Run 'release-os.sh build' first (package never reads mutable TMPDIR/pkgdata)." >&2
            echo "       Set DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1 --no-sign only for local debugging." >&2
            return 1
        fi
    fi

    local index
    for ((index=0; index<${#extra_sources[@]}; index++)); do
        check_builder_asset_size "${extra_sources[index]}" || return 1
    done
    for ((index=0; index<${#host_sources[@]}; index++)); do
        check_asset_size "${host_sources[index]}" || return 1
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
    for ((index=0; index<${#host_sources[@]}; index++)); do
        cp -- "${host_sources[index]}" "$stage/${host_names[index]}" || return 1
    done
    if [[ "$src_status" != missing_allowed ]]; then
        local src_meta target_arches_csv
        target_arches_csv="$(target_arches_csv_from_metadata "$metadata")"
        if src_meta="$(package_same_batch_copyleft_sources "$src_dir" "/workspace/$stage" "$artifact_base" "$target_arches_csv" "${snapshot_triplets[@]}")"; then
            src_status="included"
            copyleft_sources_name="$artifact_base.copyleft-sources.txt"
            src_recipe_count="$(sed -n 's/^RECIPE_COUNT=//p' <<< "$src_meta")"
            src_count="$(sed -n 's/^FILE_COUNT=//p' <<< "$src_meta")"
            src_size="$(sed -n 's/^TOTAL_BYTES=//p' <<< "$src_meta")"
            src_part_count="$(sed -n 's/^ARCHIVE_PART_COUNT=//p' <<< "$src_meta")"
            src_total_sha256="$(sed -n 's/^ARCHIVE_TOTAL_SHA256=//p' <<< "$src_meta")"
            src_total_size="$(sed -n 's/^ARCHIVE_TOTAL_SIZE=//p' <<< "$src_meta")"
            local arch_name
            while IFS= read -r arch_name; do
                [[ -n "$arch_name" ]] || continue
                copyleft_archive_names+=("$arch_name")
                host_names+=("$arch_name")
            done < <(sed -n 's/^ARCHIVE=//p' <<< "$src_meta")
            if [[ ${#copyleft_archive_names[@]} -eq 0 || ! -s "$stage/$copyleft_sources_name" || \
                  "${src_part_count:-0}" != "${#copyleft_archive_names[@]}" || \
                  ! "$src_total_sha256" =~ ^[0-9a-f]{64}$ || ! "${src_total_size:-0}" =~ ^[1-9][0-9]*$ ]]; then
                echo "Error: copyleft source packager returned incomplete archives, part count, or digest metadata." >&2
                return 1
            fi
            host_names+=("$copyleft_sources_name")
            echo "  Compliance copyleft sources ($src_dir): ${src_recipe_count:-0} recipes, ${src_count:-0} files, ${src_size:-0} bytes -> ${copyleft_archive_names[*]} (${src_part_count} part(s), archive=${src_total_size} bytes, sha256=${src_total_sha256}) + $copyleft_sources_name"
        elif [[ "$allow_missing_compliance" == 1 ]]; then
            src_status="missing_allowed"
            echo "Warning: same-batch copyleft source packaging failed (allowed by DUDUCLAW_OS_ALLOW_MISSING_COMPLIANCE=1)." >&2
        else
            return 1
        fi
    fi

    local -a staged_extras=(
        ${extra_names[@]+"${extra_names[@]}"}
        ${host_names[@]+"${host_names[@]}"}
    )
    local payload
    for payload in "$artifact_wic" ${staged_extras[@]+"${staged_extras[@]}"}; do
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

    local artifact_sha platform_v copyleft_archives_csv=""
    if [[ ${#copyleft_archive_names[@]} -gt 0 ]]; then
        copyleft_archives_csv="$(IFS=,; echo "${copyleft_archive_names[*]}")"
    fi
    artifact_sha="$(shasum -a 256 "$stage/$artifact_wic" | awk '{print $1}')"
    platform_v="$(grep -m1 -E "^DUDUCLAW_PLATFORM_VERSION = \"$SEMVER\"" "$PLATFORM_VERSION_INC" 2>/dev/null | sed -E "s/.*\"($SEMVER)\".*/\1/")"
    python3 - "$stage" "$artifact_base" "$version" "$version_full" "$machine" "$image" "$artifact_wic" "$artifact_sha" "${rpm_count:-0}" "${rpm_size:-0}" "$OS_SIGN_KEY" "${platform_v:-}" "$OS_ZSTD_LONG" "$spdx_name" "$license_manifest_name" "$live_spdx_name" "$live_license_manifest_name" "$written_offer_name" "$notice_name" "$copyleft_sources_name" "$copyleft_archives_csv" "$src_status" "$src_dir" "${src_recipe_count:-0}" "${src_count:-0}" "${src_size:-0}" "${src_part_count:-0}" "$src_total_sha256" "${src_total_size:-0}" "$allow_missing_compliance" "${live_image:-}" ${staged_extras[@]+"${staged_extras[@]}"} <<'PYEOF'
import json, sys, datetime, pathlib
(
    out_dir, artifact_base, version, version_full, machine, image,
    artifact_wic, artifact_sha, rpm_count, rpm_size, sign_key,
    platform_version, zstd_long, spdx_name, license_manifest_name,
    live_spdx_name, live_license_manifest_name, written_offer_name,
    notice_name, copyleft_sources_name, copyleft_archives_csv,
    src_status, src_dir, src_recipe_count, src_count, src_size,
    src_part_count, src_total_sha256, src_total_size,
    allow_missing, live_image,
) = sys.argv[1:32]
wic_path = pathlib.Path(out_dir, artifact_wic)

def artifact_entry(name):
    return {
        "name": name,
        "size": pathlib.Path(out_dir, name).stat().st_size,
        "sha256": pathlib.Path(out_dir, f"{name}.sha256").read_text().split()[0],
    }

def compliance_record(name, required=True):
    if name:
        return {"status": "included", **artifact_entry(name)}
    if not required:
        return {"status": "not_applicable"}
    return {"status": "missing_allowed" if allow_missing == "1" else "not_produced"}

part_count_int = int(src_part_count) if src_part_count.isdigit() and int(src_part_count) > 0 else None
total_size_int = int(src_total_size) if src_total_size.isdigit() and int(src_total_size) > 0 else None
copyleft_record = {
    "status": src_status,
    "deploy_dir_src": src_dir,
    "recipe_count": int(src_recipe_count) if src_recipe_count.isdigit() else None,
    "file_count": int(src_count) if src_count.isdigit() else None,
    "total_bytes": int(src_size) if src_size.isdigit() else None,
    "part_count": part_count_int,
    "total_archive_size": total_size_int,
    "total_archive_sha256": src_total_sha256 or None,
}
if copyleft_archives_csv:
    copyleft_record["archives"] = [artifact_entry(n) for n in copyleft_archives_csv.split(",") if n]
if copyleft_sources_name:
    copyleft_record["inventory"] = artifact_entry(copyleft_sources_name)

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
    "compliance_artifacts": {
        "spdx_sbom": compliance_record(spdx_name, required=True),
        "license_manifest": compliance_record(license_manifest_name, required=True),
        "live_spdx_sbom": compliance_record(live_spdx_name, required=bool(live_image)),
        "live_license_manifest": compliance_record(live_license_manifest_name, required=bool(live_image)),
        "written_offer": compliance_record(written_offer_name, required=True),
        "notice": compliance_record(notice_name, required=True),
        "copyleft_sources": copyleft_record,
        "copyleft_sources_part_count": part_count_int,
        "copyleft_sources_total_size": total_size_int,
        "copyleft_sources_total_sha256": src_total_sha256 or None,
    },
    "rpm_feed": {
        "note": ("auxiliary provenance only -- NOT part of the signed artifact "
                 "set this round, see DESIGN-os-release-pipeline-2026-08.md §5 item 2"),
        "file_count": int(rpm_count) if rpm_count.isdigit() else None,
        "total_bytes": int(rpm_size) if rpm_size.isdigit() else None,
    },
}
if sys.argv[32:]:
    manifest["additional_artifacts"] = [artifact_entry(name) for name in sys.argv[32:]]
pathlib.Path(out_dir, f"{artifact_base}.manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
PYEOF
    # Commit the manifest last so readers never see it describe an incomplete set.
    for payload in "$artifact_wic" ${staged_extras[@]+"${staged_extras[@]}"}; do
        mv -f -- "$stage/$payload" "$stage/$payload.sha256" "$out_dir/" || return 1
        if $no_sign; then
            rm -f -- "$out_dir/$payload.minisig" || return 1
        else
            mv -f -- "$stage/$payload.minisig" "$out_dir/" || return 1
        fi
    done
    mv -f -- "$stage/$artifact_base.manifest.json" "$out_dir/" || return 1
    echo "Packaged: $out_dir"
    printf '  %s\n' "$artifact_wic" ${staged_extras[@]+"${staged_extras[@]}"}
    if $no_sign; then
        echo "Copy the staged set to the key host and run 'release-os.sh sign v$version --machine $machine'."
    fi
)

resolve_same_batch_spdx() {
    local deploy_dir="$1" stem="$2" link="$3" candidate resolved base
    for candidate in \
        "$deploy_dir/$stem.spdx.json" \
        "$deploy_dir/$stem.spdx.tar.zst" \
        "$deploy_dir/$link.spdx.json" \
        "$deploy_dir/$link.spdx.tar.zst"; do
        [[ -n "$candidate" ]] || continue
        resolved="$(docker exec -u 1000 "$BUILDER_CONTAINER" readlink -f "$candidate" 2>/dev/null || true)"
        [[ -n "$resolved" ]] || continue
        base="$(basename "$resolved")"
        if [[ "$base" == "$stem.spdx.json" || "$base" == "$stem.spdx.tar.zst" ]] &&
           docker exec -u 1000 "$BUILDER_CONTAINER" test -s "$resolved" 2>/dev/null; then
            echo "$resolved"
            return 0
        fi
    done
    return 1
}

resolve_same_batch_license_manifest() {
    local deploy_dir="$1" license_dir="$2" sstate_pkgarch="$3" stem="$4" link="$5"
    local default_lic_dir candidate resolved parent_dir
    default_lic_dir="$(dirname "$(dirname "$deploy_dir")")/licenses"
    for candidate in \
        "${license_dir:+$license_dir/$sstate_pkgarch/$stem/license.manifest}" \
        "${license_dir:+$license_dir/$stem/license.manifest}" \
        "$default_lic_dir/$sstate_pkgarch/$stem/license.manifest" \
        "$default_lic_dir/$stem/license.manifest" \
        "${license_dir:+$license_dir/$sstate_pkgarch/$link/license.manifest}" \
        "${license_dir:+$license_dir/$link/license.manifest}" \
        "$default_lic_dir/$sstate_pkgarch/$link/license.manifest" \
        "$default_lic_dir/$link/license.manifest"; do
        [[ -n "$candidate" ]] || continue
        resolved="$(docker exec -u 1000 "$BUILDER_CONTAINER" readlink -f "$candidate" 2>/dev/null || true)"
        [[ -n "$resolved" ]] || continue
        parent_dir="$(basename "$(dirname "$resolved")")"
        if [[ "$parent_dir" == "$stem" ]] &&
           docker exec -u 1000 "$BUILDER_CONTAINER" test -s "$resolved" 2>/dev/null; then
            echo "$resolved"
            return 0
        fi
    done
    return 1
}

target_arches_csv_from_metadata() {
    local metadata="$1" target_sys tune_pkgarch machine_arch target_os target_vendor
    target_sys="$(metadata_value "$metadata" TARGET_SYS)"
    tune_pkgarch="$(metadata_value "$metadata" TUNE_PKGARCH)"
    machine_arch="$(metadata_value "$metadata" MACHINE_ARCH)"
    target_os="$(metadata_value "$metadata" TARGET_OS)"
    target_vendor="$(metadata_value "$metadata" TARGET_VENDOR)"
    # OE-core's allarch.bbclass calls oe.utils.make_arch_independent(), setting
    # TARGET_ARCH="allarch" and TARGET_OS="linux", so archiver.bbclass deploys
    # allarch target recipes under allarch${TARGET_VENDOR}-linux (in addition to
    # bare "allarch" used by gcc-source).
    printf '%s,%s,%s,%s,%s,allarch,%s,%s,%s\n' \
        "$target_sys" \
        "$tune_pkgarch" \
        "$machine_arch" \
        "${tune_pkgarch:+${tune_pkgarch}${target_vendor}-${target_os}}" \
        "${machine_arch:+${machine_arch}${target_vendor}-${target_os}}" \
        "allarch${target_vendor}-linux" \
        "${target_os:+allarch${target_vendor}-${target_os}}" \
        "${target_os:+all${target_vendor}-${target_os}}"
}

# Capture an immutable build-time snapshot (`<stem>.copyleft-snapshot.json`)
# immediately after `kas build` finishes, binding the built image's exact
# SHA-256, same-batch license.manifest SHA-256, BitBake pkgdata `PN-PV-PR`,
# and every target-arch `deploy/sources` archive's exact size and SHA-256.
# `release-os.sh package` later verifies strictly against this immutable
# snapshot instead of reading mutable `TMPDIR/pkgdata/<MACHINE>`.
capture_copyleft_source_snapshot() {
    local image_symlink="$1" image_ext="$2" metadata="$3" machine="$4"
    local deploy_dir deploy_dir_src tmp_dir pkgdata_dir image_link license_dir sstate_pkgarch
    local image_real image_stem lic_src src_dir resolved_pkgdata_dir target_arches_csv snapshot_path snap_out

    deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
    deploy_dir_src="$(metadata_value "$metadata" DEPLOY_DIR_SRC)"
    tmp_dir="$(metadata_value "$metadata" TMPDIR)"
    pkgdata_dir="$(metadata_value "$metadata" PKGDATA_DIR)"
    image_link="$(metadata_value "$metadata" IMAGE_LINK_NAME)"
    license_dir="$(metadata_value "$metadata" LICENSE_DIRECTORY)"
    sstate_pkgarch="$(metadata_value "$metadata" SSTATE_PKGARCH)"
    src_dir="${deploy_dir_src:-$(dirname "$(dirname "$deploy_dir")")/sources}"
    resolved_pkgdata_dir="${pkgdata_dir:-${tmp_dir:+$tmp_dir/pkgdata/$machine}}"
    target_arches_csv="$(target_arches_csv_from_metadata "$metadata")"

    image_real="$(docker exec -u 1000 "$BUILDER_CONTAINER" readlink -f "$image_symlink" 2>/dev/null || true)"
    if [[ -z "$image_real" ]] || ! docker exec -u 1000 "$BUILDER_CONTAINER" test -f "$image_real" 2>/dev/null; then
        echo "Error: cannot capture build-time copyleft snapshot — image not found at $image_symlink" >&2
        return 1
    fi
    image_stem="$(basename "$image_real" "$image_ext")"
    if [[ -z "$image_stem" || "$image_stem" == "$(basename "$image_real")" ]]; then
        echo "Error: built image '$image_real' does not end with expected suffix '$image_ext'" >&2
        return 1
    fi
    if ! lic_src="$(resolve_same_batch_license_manifest "$deploy_dir" "$license_dir" "$sstate_pkgarch" "$image_stem" "$image_link")"; then
        echo "Error: same-batch license.manifest missing for $image_stem during build-time snapshot capture." >&2
        return 1
    fi
    snapshot_path="$deploy_dir/$image_stem.copyleft-snapshot.json"

    if ! snap_out="$(builder_exec_stdin python3 - "$image_real" "$image_stem" "$lic_src" "$src_dir" "$resolved_pkgdata_dir" "$target_arches_csv" "$snapshot_path" <<'PYEOF'
import datetime, hashlib, json, os, pathlib, re, sys

image_path = pathlib.Path(sys.argv[1])
image_stem = sys.argv[2]
lic_path = pathlib.Path(sys.argv[3])
src_dir = pathlib.Path(sys.argv[4])
pkgdata_dir = pathlib.Path(sys.argv[5]) if sys.argv[5].strip() else None
allowed_arches = {a.strip() for a in sys.argv[6].split(",") if a.strip()}
snapshot_path = pathlib.Path(sys.argv[7])

def sha256_and_size(path):
    h = hashlib.sha256()
    size = 0
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size

if not image_path.is_file():
    sys.exit(f"Error: built image not found for snapshot capture: {image_path}")
if not lic_path.is_file():
    sys.exit(f"Error: license manifest not found for snapshot capture: {lic_path}")
if not src_dir.is_dir():
    sys.exit(f"Error: Yocto archiver deploy/sources directory missing at {src_dir}")
if not allowed_arches:
    sys.exit("Error: target architecture list for deploy/sources lookup is empty.")

image_sha256, image_size = sha256_and_size(image_path)
lic_sha256, lic_size = sha256_and_size(lic_path)
if image_size == 0 or lic_size == 0:
    sys.exit("Error: empty image or license.manifest during snapshot capture.")

# Preserve true immutability if an existing snapshot for this exact timestamped
# image_stem already matches the built image, license.manifest, and all
# recorded archives; fail closed if an existing snapshot disagrees.
if snapshot_path.exists():
    try:
        existing = json.loads(snapshot_path.read_text(encoding="utf-8"))
    except Exception as exc:
        sys.exit(f"Error: existing copyleft snapshot is unreadable ({snapshot_path}): {exc}")
    if (existing.get("schema") != 1
            or existing.get("image_file") != image_path.name
            or existing.get("image_stem") != image_stem
            or existing.get("image_size") != image_size
            or existing.get("image_sha256") != image_sha256
            or existing.get("license_manifest_size") != lic_size
            or existing.get("license_manifest_sha256") != lic_sha256):
        sys.exit(
            f"Error: immutable snapshot conflict at {snapshot_path} — existing snapshot "
            f"binds a different image or license.manifest digest for {image_stem}"
        )
    entries = existing.get("recipes")
    if not isinstance(entries, list) or not entries:
        sys.exit(f"Error: existing copyleft snapshot has empty recipes list: {snapshot_path}")
    copyleft_re_existing = re.compile(r"(?:^|[\s&|()])(?:A?L?GPL|MPL)(?:-[0-9]|[\s&|()]|$)")
    manifest_recipes_existing = set()
    blk = {}
    for raw in lic_path.read_text(encoding="utf-8", errors="replace").splitlines() + [""]:
        ln = raw.strip()
        if not ln:
            if blk:
                if blk.get("PACKAGE NAME") and blk.get("RECIPE NAME") and blk.get("PACKAGE VERSION") and copyleft_re_existing.search(blk.get("LICENSE", "")):
                    manifest_recipes_existing.add((blk["RECIPE NAME"], blk["PACKAGE VERSION"]))
                blk = {}
            continue
        if ": " in ln:
            k, v = ln.split(": ", 1)
            blk[k.strip()] = v.strip()
    if not manifest_recipes_existing:
        sys.exit(f"Error: same-batch license.manifest contains no GPL/LGPL/MPL recipes: {lic_path}")

    complete_required_existing = {"duduclaw-shell", "duduclaw-ai-runtimes"}
    corresponding_only_existing = {"duduclaw-ai-runtimes"}
    gcc_shared_existing = {
        "libgcc", "libgcc-initial", "gcc-runtime", "libgfortran",
        "libgomp", "gcc-sanitizers", "libitm", "gcc",
    }
    glibc_shared_existing = {"glibc-locale", "glibc-mtrace", "glibc-scripts"}
    pr_token_re_existing = re.compile(r"^r[0-9]+(?:\.[0-9]+)?$")
    sha256_re_existing = re.compile(r"^[0-9a-f]{64}$")
    patched_re_existing = re.compile(r"^.+-patched\.tar\.(?:xz|gz|bz2|zst)$")
    corresponding_re_existing = re.compile(r"^.+-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$")
    original_re_existing = re.compile(r"-original\.tar\.")
    src_root = src_dir.resolve()
    if src_dir.is_symlink():
        sys.exit(f"Error: symlink forbidden for deploy/sources root: {src_dir}")
    seen_existing_recipes = set()
    existing_recipe_files = {}
    existing_glibc_entries = {}
    existing_glibc_shared_entries = []
    for entry in entries:
        if not isinstance(entry, dict):
            sys.exit(f"Error: malformed entry in existing copyleft snapshot {snapshot_path}")
        rname_e = entry.get("recipe_name")
        ver_e = entry.get("package_version")
        pr_e = entry.get("pr")
        mode_e = entry.get("mode")
        sdir_e = entry.get("source_dir")
        rel = entry.get("rel_path", "")
        expected_sz_e = entry.get("size")
        expected_sha_e = entry.get("sha256")
        if (not isinstance(rname_e, str) or not rname_e
                or not isinstance(ver_e, str) or not ver_e
                or not isinstance(pr_e, str) or not pr_token_re_existing.fullmatch(pr_e)
                or mode_e not in {"patched", "patched-with-corresponding-source", "corresponding-source", "gcc-shared-patched", "gcc-source-shared-unpatched-exception", "glibc-shared-patched"}
                or not isinstance(sdir_e, str) or not sdir_e
                or not isinstance(rel, str) or not rel or rel.startswith("/")
                or not isinstance(expected_sz_e, int) or expected_sz_e <= 0
                or not isinstance(expected_sha_e, str) or not sha256_re_existing.fullmatch(expected_sha_e)):
            sys.exit(f"Error: invalid entry in existing copyleft snapshot {snapshot_path}: {entry}")
        rel_parts = pathlib.PurePosixPath(rel).parts
        if len(rel_parts) != 3 or any(p in {"", ".", ".."} for p in rel_parts):
            sys.exit(f"Error: invalid rel_path structure in existing snapshot {snapshot_path}: {rel}")
        arch_e, pf_dir_e, fname_e = rel_parts
        if arch_e not in allowed_arches:
            sys.exit(f"Error: disallowed arch '{arch_e}' in existing snapshot {snapshot_path}: {rel}")
        if sdir_e != f"{arch_e}/{pf_dir_e}":
            sys.exit(f"Error: existing snapshot source_dir mismatch for {rname_e}: {sdir_e!r} != '{arch_e}/{pf_dir_e}'")
        if original_re_existing.search(fname_e):
            sys.exit(f"Error: forbidden -original source archive in existing snapshot {snapshot_path}: {rel}")
        epoch_m_e = re.match(r"^([0-9]+):(.*)$", ver_e)
        ver_no_epoch_e = epoch_m_e.group(2) if epoch_m_e else ver_e
        if epoch_m_e:
            expected_pf_pat_e = rf"^{re.escape(rname_e)}-{re.escape(epoch_m_e.group(1))}_{re.escape(ver_no_epoch_e)}-{re.escape(pr_e)}$"
        else:
            expected_pf_pat_e = rf"^{re.escape(rname_e)}-(?:[0-9]+_)?{re.escape(ver_e)}-{re.escape(pr_e)}$"
        if mode_e == "patched":
            if (not re.fullmatch(expected_pf_pat_e, pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid patched entry PF/filename in existing snapshot {snapshot_path}: {rname_e}@{ver_e}-{pr_e} -> {rel}")
        elif mode_e == "corresponding-source":
            if (not re.fullmatch(expected_pf_pat_e, pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid corresponding-source entry PF/filename in existing snapshot {snapshot_path}: {rname_e}@{ver_e}-{pr_e} -> {rel}")
        elif mode_e == "patched-with-corresponding-source":
            if (not re.fullmatch(expected_pf_pat_e, pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}-(?:patched|corresponding-source)\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid complete-source entry PF/filename in existing snapshot {snapshot_path}: {rname_e}@{ver_e}-{pr_e} -> {rel}")
        elif mode_e == "gcc-shared-patched":
            s_recipe = entry.get("source_recipe")
            s_pv = entry.get("source_pv")
            s_pr = entry.get("source_pr")
            s_pf = entry.get("source_pf")
            if (rname_e not in gcc_shared_existing
                    or s_recipe != f"gcc-source-{ver_no_epoch_e}"
                    or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch_e
                    or not isinstance(s_pr, str) or not pr_token_re_existing.fullmatch(s_pr) or s_pr != pr_e
                    or not isinstance(s_pf, str) or s_pf != pf_dir_e
                    or not re.fullmatch(rf"^gcc-source-{re.escape(s_pv)}(?:-{re.escape(s_pv)})?-{re.escape(s_pr)}$", s_pf)
                    or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid gcc-shared-patched entry in existing snapshot {snapshot_path}: {rname_e} -> {rel}")
        elif mode_e == "gcc-source-shared-unpatched-exception":
            if (rname_e not in gcc_shared_existing
                    or not re.fullmatch(rf"^gcc-source-{re.escape(ver_no_epoch_e)}(?:-{re.escape(ver_no_epoch_e)})?-{re.escape(pr_e)}$", pf_dir_e)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_e)}\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid gcc-source exception entry in existing snapshot {snapshot_path}: {rname_e} -> {rel}")
        elif mode_e == "glibc-shared-patched":
            s_recipe = entry.get("source_recipe")
            s_pv = entry.get("source_pv")
            s_pr = entry.get("source_pr")
            s_pf = entry.get("source_pf")
            if (rname_e not in glibc_shared_existing
                    or s_recipe != "glibc"
                    or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch_e
                    or not isinstance(s_pr, str) or not pr_token_re_existing.fullmatch(s_pr) or s_pr != pr_e
                    or not isinstance(s_pf, str) or s_pf != pf_dir_e
                    or not re.fullmatch(rf"^glibc-(?:[0-9]+_)?{re.escape(s_pv)}-{re.escape(s_pr)}$", s_pf)
                    or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_e)):
                sys.exit(f"Error: invalid glibc-shared-patched entry in existing snapshot {snapshot_path}: {rname_e} -> {rel}")
            existing_glibc_shared_entries.append((rname_e, ver_e, s_pr, rel))
        cur_e = src_dir
        for part_e in rel_parts:
            cur_e = cur_e / part_e
            if cur_e.is_symlink():
                sys.exit(f"Error: symlink forbidden in existing snapshot rel_path {snapshot_path}: {rel}")
        fpath = cur_e.resolve()
        try:
            fpath.relative_to(src_root)
        except ValueError:
            sys.exit(f"Error: existing snapshot contains out-of-tree rel_path: {rel}")
        if not fpath.is_file():
            sys.exit(f"Error: existing snapshot archive missing: {fpath}")
        f_sha, f_sz = sha256_and_size(fpath)
        if f_sz != expected_sz_e or f_sha != expected_sha_e:
            sys.exit(f"Error: existing snapshot archive digest mismatch for {rel}")
        if rname_e == "glibc":
            existing_glibc_entries[ver_e] = (pr_e, rel)
        seen_existing_recipes.add((rname_e, ver_e))
        existing_recipe_files.setdefault(rname_e, set()).add(fname_e)
    for rname_e, ver_e, s_pr, rel in existing_glibc_shared_entries:
        if ver_e in existing_glibc_entries and existing_glibc_entries[ver_e] != (s_pr, rel):
            sys.exit(
                f"Error: existing snapshot glibc-shared-patched entry for {rname_e} ({ver_e}) "
                f"disagrees with same-batch glibc entry: {existing_glibc_entries[ver_e]} vs {(s_pr, rel)}"
            )
    missing_existing = manifest_recipes_existing - seen_existing_recipes
    if missing_existing:
        sys.exit(
            f"Error: existing copyleft snapshot {snapshot_path} is missing {len(missing_existing)} GPL/LGPL/MPL "
            f"recipe(s) required by license.manifest: {sorted(missing_existing)[:5]}"
        )
    for req_recipe in sorted(complete_required_existing):
        if any(r == req_recipe for r, _ in manifest_recipes_existing):
            fnames = existing_recipe_files.get(req_recipe, set())
            if req_recipe in corresponding_only_existing:
                if not fnames or not all(corresponding_re_existing.fullmatch(f) for f in fnames):
                    sys.exit(
                        f"Error: existing copyleft snapshot {snapshot_path} for '{req_recipe}' must contain "
                        f"only *-corresponding-source.tar.* (never prebuilt binary *-patched.tar.*)"
                    )
            elif not (any(patched_re_existing.fullmatch(f) for f in fnames)
                      and any(corresponding_re_existing.fullmatch(f) for f in fnames)):
                sys.exit(
                    f"Error: existing copyleft snapshot {snapshot_path} for '{req_recipe}' must include "
                    f"both *-patched.tar.* and *-corresponding-source.tar.*"
                )
    print(f"SNAPSHOT={snapshot_path}")
    print(f"IMAGE_SHA256={image_sha256}")
    print(f"RECIPE_COUNT={existing.get('recipe_count', 0)}")
    print(f"FILE_COUNT={existing.get('file_count', 0)}")
    sys.exit(0)

if pkgdata_dir is None or not (pkgdata_dir / "runtime").is_dir():
    sys.exit(f"Error: BitBake pkgdata runtime directory missing at {pkgdata_dir}/runtime (required for exact PN-PV-PR binding).")

copyleft_re = re.compile(r"(?:^|[\s&|()])(?:A?L?GPL|MPL)(?:-[0-9]|[\s&|()]|$)")
recipes = {}
block = {}
for raw in lic_path.read_text(encoding="utf-8", errors="replace").splitlines() + [""]:
    line = raw.strip()
    if not line:
        if block:
            lic = block.get("LICENSE", "")
            pkg = block.get("PACKAGE NAME", "")
            rname = block.get("RECIPE NAME", "")
            ver = block.get("PACKAGE VERSION", "")
            if pkg and rname and ver and copyleft_re.search(lic):
                recipes.setdefault((rname, ver), set()).add(pkg)
            block = {}
        continue
    if ": " in line:
        k, v = line.split(": ", 1)
        block[k.strip()] = v.strip()

if not recipes:
    sys.exit(f"Error: no GPL/LGPL/MPL target recipes parsed from same-batch license.manifest: {lic_path}")

def read_kv_file(path):
    data = {}
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if ": " in line:
            k, v = line.split(": ", 1)
            data[k.strip()] = v.strip()
    return data

runtime_dir = pkgdata_dir / "runtime"
reverse_dir = pkgdata_dir / "runtime-reverse"
pr_token_re = re.compile(r"^(r[0-9]+(?:\.[0-9]+)?)$")

def resolve_pkg_pr(pkg_name, expected_pn, expected_ver):
    pkg_file = runtime_dir / pkg_name
    if not pkg_file.is_file() and reverse_dir.is_dir():
        rev = reverse_dir / pkg_name
        if rev.exists():
            target = rev.resolve()
            if target.is_file():
                pkg_file = target
    if not pkg_file.is_file():
        return None, f"missing pkgdata entry for package '{pkg_name}' ({expected_pn} {expected_ver}) in {runtime_dir}"
    kv = read_kv_file(pkg_file)
    pn = kv.get("PN", "")
    pv = kv.get("PV", "")
    pe = kv.get("PE", "") or kv.get("PKGE", "")
    raw_pr = kv.get("PR", "") or kv.get("PKGR", "")
    if pn != expected_pn:
        return None, f"pkgdata PN mismatch for '{pkg_name}': got '{pn}', expected '{expected_pn}'"
    expected_no_epoch = re.sub(r"^[0-9]+:", "", expected_ver)
    pv_no_epoch = re.sub(r"^[0-9]+:", "", pv)
    pkgv_no_epoch = re.sub(r"^[0-9]+:", "", kv.get("PKGV", ""))
    if expected_no_epoch not in {pv_no_epoch, pkgv_no_epoch}:
        return None, f"pkgdata PV mismatch for '{pkg_name}': got PV='{pv}' PKGV='{kv.get('PKGV', '')}', expected '{expected_ver}'"
    pr_val = raw_pr.split(".", 1)[0] if raw_pr and not pr_token_re.fullmatch(raw_pr) else raw_pr
    if not pr_val or not pr_token_re.fullmatch(pr_val):
        return None, f"missing or invalid PR/PKGR in pkgdata for '{pkg_name}' (got '{raw_pr}')"
    return (pe, pv_no_epoch or expected_no_epoch, pr_val), None

src_root = src_dir.resolve()
if src_dir.is_symlink():
    sys.exit(f"Error: symlink forbidden for deploy/sources root: {src_dir}")

arch_pf_dirs = {}
symlink_pf_dirs = {}
for arch_dir in sorted(src_dir.iterdir()):
    if arch_dir.name not in allowed_arches:
        continue
    if arch_dir.is_symlink():
        sys.exit(f"Error: symlink forbidden in deploy/sources arch directory: {arch_dir}")
    if not arch_dir.is_dir():
        continue
    try:
        arch_dir.resolve().relative_to(src_root)
    except ValueError:
        sys.exit(f"Error: deploy/sources arch directory escapes root: {arch_dir}")
    for pf_dir in sorted(arch_dir.iterdir()):
        if pf_dir.is_symlink():
            symlink_pf_dirs.setdefault(pf_dir.name, []).append(pf_dir)
            continue
        if not pf_dir.is_dir():
            continue
        try:
            pf_dir.resolve().relative_to(src_root)
        except ValueError:
            sys.exit(f"Error: deploy/sources recipe directory escapes root: {pf_dir}")
        arch_pf_dirs.setdefault(pf_dir.name, []).append(pf_dir)

if not arch_pf_dirs:
    sys.exit(f"Error: no target-arch directories found in {src_dir} matching {sorted(allowed_arches)}.")

GCC_SHARED_RECIPES = {
    "libgcc", "libgcc-initial", "gcc-runtime", "libgfortran",
    "libgomp", "gcc-sanitizers", "libitm", "gcc",
}
# OE-core's archiver.bbclass explicitly skips glibc-locale (and glibc-collateral
# recipes delete do_fetch/do_unpack/do_patch, packaging files stashed by glibc).
# Map these exact collateral recipes strictly to glibc's verified -patched archive
# using glibc's own pkgdata (PE, PV, PR).
GLIBC_SHARED_RECIPES = {
    "glibc-locale", "glibc-mtrace", "glibc-scripts",
}
COMPLETE_SOURCE_REQUIRED_RECIPES = {
    "duduclaw-shell",
    "duduclaw-ai-runtimes",
}
CORRESPONDING_SOURCE_ONLY_RECIPES = {
    "duduclaw-ai-runtimes",
}

def resolve_shared_recipe_tuple(shared_pn, expected_ver):
    shared_pkgs = recipes.get((shared_pn, expected_ver), set())
    if shared_pkgs:
        tups = set()
        for spkg in sorted(shared_pkgs):
            stup, serr = resolve_pkg_pr(spkg, shared_pn, expected_ver)
            if serr:
                return None, serr
            tups.add(stup)
        if len(tups) != 1:
            return None, f"conflicting pkgdata (PE,PV,PR) across packages of {shared_pn} ({expected_ver}): {sorted(tups)}"
        return next(iter(tups)), None
    expected_no_epoch = re.sub(r"^[0-9]+:", "", expected_ver)
    tups = set()
    for pfile in sorted(runtime_dir.iterdir()):
        if not pfile.is_file():
            continue
        kv = read_kv_file(pfile)
        if kv.get("PN") != shared_pn:
            continue
        pv = kv.get("PV", "")
        pv_no_epoch = re.sub(r"^[0-9]+:", "", pv)
        pkgv_no_epoch = re.sub(r"^[0-9]+:", "", kv.get("PKGV", ""))
        if expected_no_epoch not in {pv_no_epoch, pkgv_no_epoch}:
            continue
        raw_pr = kv.get("PR", "") or kv.get("PKGR", "")
        pr_val = raw_pr.split(".", 1)[0] if raw_pr and not pr_token_re.fullmatch(raw_pr) else raw_pr
        if not pr_val or not pr_token_re.fullmatch(pr_val):
            return None, f"missing or invalid PR/PKGR in pkgdata for shared recipe '{shared_pn}' ({pfile.name}: '{raw_pr}')"
        pe_val = kv.get("PE", "") or kv.get("PKGE", "")
        tups.add((pe_val, pv_no_epoch or expected_no_epoch, pr_val))
    if not tups:
        return None, f"missing pkgdata entry for shared source recipe '{shared_pn}' ({expected_ver})"
    if len(tups) != 1:
        return None, f"conflicting pkgdata (PE,PV,PR) for shared source recipe '{shared_pn}' ({expected_ver}): {sorted(tups)}"
    return next(iter(tups)), None

def select_archiver_tarballs(pf_dir, recipe_name, allow_gcc_shared_exception=False):
    pf_name = pf_dir.name
    patched_re = re.compile(rf"^{re.escape(pf_name)}-patched\.tar\.(?:xz|gz|bz2|zst)$")
    corresponding_re = re.compile(rf"^{re.escape(pf_name)}-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$")
    shared_re = re.compile(rf"^{re.escape(pf_name)}\.tar\.(?:xz|gz|bz2|zst)$")
    all_entries = sorted(pf_dir.iterdir())
    for cand in all_entries:
        if (patched_re.fullmatch(cand.name)
                or corresponding_re.fullmatch(cand.name)
                or (allow_gcc_shared_exception and pf_name.startswith("gcc-source-") and shared_re.fullmatch(cand.name))):
            if cand.is_symlink():
                sys.exit(f"Error: symlink forbidden for source archive: {cand}")
            try:
                cand.resolve().relative_to(src_root)
            except ValueError:
                sys.exit(f"Error: source archive escapes deploy/sources root: {cand}")
    top_files = [p for p in all_entries if not p.is_symlink() and p.is_file() and p.stat().st_size > 0]
    if recipe_name in CORRESPONDING_SOURCE_ONLY_RECIPES:
        corresponding = [p for p in top_files if corresponding_re.fullmatch(p.name)]
        if not corresponding:
            return [], "missing-corresponding-source"
        return corresponding, "corresponding-source"
    patched = [p for p in top_files if patched_re.fullmatch(p.name)]
    if patched:
        if recipe_name in COMPLETE_SOURCE_REQUIRED_RECIPES:
            corresponding = [p for p in top_files if corresponding_re.fullmatch(p.name)]
            if not corresponding:
                return [], "missing-corresponding-source"
            return patched + corresponding, "patched-with-corresponding-source"
        return patched, "patched"
    if allow_gcc_shared_exception and pf_name.startswith("gcc-source-"):
        shared = [p for p in top_files if shared_re.fullmatch(p.name)]
        if shared:
            return shared, "gcc-source-shared-unpatched-exception"
    return [], None

def resolve_recipe_source(recipe_name, pkg_version, pkg_names):
    resolved_tuples = set()
    for pkg in sorted(pkg_names):
        tup, err = resolve_pkg_pr(pkg, recipe_name, pkg_version)
        if err:
            return None, [], None, None, None, err
        resolved_tuples.add(tup)
    if len(resolved_tuples) != 1:
        return None, [], None, None, None, f"conflicting pkgdata (PE,PV,PR) across packages of {recipe_name} ({pkg_version}): {sorted(resolved_tuples)}"
    pe, pv_no_epoch, pr = next(iter(resolved_tuples))

    epoch_match = re.match(r"^([0-9]+):(.*)$", pkg_version)
    effective_pe = epoch_match.group(1) if epoch_match else pe
    pe_prefix = f"{effective_pe}_" if effective_pe and effective_pe != "0" else ""

    exact_pf = f"{recipe_name}-{pe_prefix}{pv_no_epoch}-{pr}"
    any_pr_pat = re.compile(rf"^{re.escape(recipe_name)}-{re.escape(pe_prefix)}{re.escape(pv_no_epoch)}(?:-r[0-9]+(?:\.[0-9]+)?)?$")

    bad_sym_dirs = sorted({
        d for pf_name, dirs in symlink_pf_dirs.items()
        if any_pr_pat.fullmatch(pf_name) for d in dirs
    })
    if bad_sym_dirs:
        return None, [], None, None, None, (
            f"symlink forbidden in deploy/sources recipe directory for {recipe_name} ({pkg_version}): {bad_sym_dirs[0]}"
        )

    same_pv_dirs = sorted({
        d for pf_name, dirs in arch_pf_dirs.items()
        if any_pr_pat.fullmatch(pf_name) for d in dirs
    })
    if same_pv_dirs:
        if len(same_pv_dirs) > 1:
            rels = ", ".join(d.relative_to(src_dir).as_posix() for d in same_pv_dirs)
            return None, [], None, None, None, (
                f"conflicting PR/arch directories for {recipe_name} ({pkg_version}, expected {exact_pf}): {rels} "
                f"(clean stale PR directories in deploy/sources before building)"
            )
        chosen_dir = same_pv_dirs[0]
        if chosen_dir.name != exact_pf:
            return None, [], None, None, None, (
                f"deploy/sources PR mismatch for {recipe_name} ({pkg_version}): "
                f"found '{chosen_dir.relative_to(src_dir).as_posix()}', expected '{exact_pf}'"
            )
        tarballs, mode = select_archiver_tarballs(chosen_dir, recipe_name, allow_gcc_shared_exception=False)
        if not tarballs:
            if mode == "missing-corresponding-source":
                return None, [], None, None, None, (
                    f"missing required -corresponding-source.tar.* archive in {chosen_dir.relative_to(src_dir).as_posix()} "
                    f"for multi-source GPL recipe '{recipe_name}' (must include sibling crates and Cargo/git vendor sources)"
                )
            return None, [], None, None, None, (
                f"missing required -patched.tar.* archive in {chosen_dir.relative_to(src_dir).as_posix()} "
                f"(ARCHIVER_MODE[src]='patched'; fallback to -original is forbidden)"
            )
        return chosen_dir, tarballs, mode, pr, None, None

    if recipe_name in GCC_SHARED_RECIPES:
        gcc_exact_pfs = {f"gcc-source-{pv_no_epoch}-{pv_no_epoch}-{pr}", f"gcc-source-{pv_no_epoch}-{pr}"}
        gcc_any_pr_pat = re.compile(rf"^gcc-source-{re.escape(pv_no_epoch)}(?:-{re.escape(pv_no_epoch)})?(?:-r[0-9]+(?:\.[0-9]+)?)?$")
        bad_gcc_syms = sorted({
            d for pf_name, dirs in symlink_pf_dirs.items()
            if gcc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if bad_gcc_syms:
            return None, [], None, None, None, (
                f"symlink forbidden in deploy/sources gcc-source directory for {recipe_name}: {bad_gcc_syms[0]}"
            )
        gcc_dirs = sorted({
            d for pf_name, dirs in arch_pf_dirs.items()
            if gcc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if len(gcc_dirs) > 1:
            rels = ", ".join(d.relative_to(src_dir).as_posix() for d in gcc_dirs)
            return None, [], None, None, None, (
                f"conflicting gcc-source PR directories for {recipe_name} ({pkg_version}, expected {pr}): {rels}"
            )
        if len(gcc_dirs) == 1:
            chosen_dir = gcc_dirs[0]
            if chosen_dir.name not in gcc_exact_pfs:
                return None, [], None, None, None, (
                    f"gcc-source PR mismatch for {recipe_name} ({pkg_version}): "
                    f"found '{chosen_dir.relative_to(src_dir).as_posix()}', expected PR '{pr}'"
                )
            tarballs, mode = select_archiver_tarballs(chosen_dir, recipe_name, allow_gcc_shared_exception=True)
            if not tarballs:
                return None, [], None, None, None, (
                    f"missing archiver source tarball in {chosen_dir.relative_to(src_dir).as_posix()}"
                )
            gcc_mode = "gcc-shared-patched" if mode == "patched" else mode
            gcc_shared_meta = {
                "source_recipe": f"gcc-source-{pv_no_epoch}",
                "source_pv": pv_no_epoch,
                "source_pr": pr,
                "source_pf": chosen_dir.name,
            }
            return chosen_dir, tarballs, gcc_mode, pr, gcc_shared_meta, None

    if recipe_name in GLIBC_SHARED_RECIPES:
        glibc_tup, glibc_err = resolve_shared_recipe_tuple("glibc", pkg_version)
        if glibc_err:
            return None, [], None, None, None, (
                f"failed to resolve shared glibc source for {recipe_name} ({pkg_version}): {glibc_err}"
            )
        glibc_pe, glibc_pv, glibc_pr = glibc_tup
        glibc_pe_prefix = f"{glibc_pe}_" if glibc_pe and glibc_pe != "0" else ""
        glibc_exact_pf = f"glibc-{glibc_pe_prefix}{glibc_pv}-{glibc_pr}"
        glibc_any_pr_pat = re.compile(
            rf"^glibc-{re.escape(glibc_pe_prefix)}{re.escape(glibc_pv)}(?:-r[0-9]+(?:\.[0-9]+)?)?$"
        )
        bad_glibc_syms = sorted({
            d for pf_name, dirs in symlink_pf_dirs.items()
            if glibc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if bad_glibc_syms:
            return None, [], None, None, None, (
                f"symlink forbidden in deploy/sources glibc directory for {recipe_name}: {bad_glibc_syms[0]}"
            )
        glibc_dirs = sorted({
            d for pf_name, dirs in arch_pf_dirs.items()
            if glibc_any_pr_pat.fullmatch(pf_name) for d in dirs
        })
        if len(glibc_dirs) > 1:
            rels = ", ".join(d.relative_to(src_dir).as_posix() for d in glibc_dirs)
            return None, [], None, None, None, (
                f"conflicting glibc PR directories for {recipe_name} ({pkg_version}, expected {glibc_exact_pf}): {rels}"
            )
        if len(glibc_dirs) == 1:
            chosen_dir = glibc_dirs[0]
            if chosen_dir.name != glibc_exact_pf:
                return None, [], None, None, None, (
                    f"glibc PR mismatch for {recipe_name} ({pkg_version}): "
                    f"found '{chosen_dir.relative_to(src_dir).as_posix()}', expected '{glibc_exact_pf}'"
                )
            tarballs, _ = select_archiver_tarballs(chosen_dir, "glibc", allow_gcc_shared_exception=False)
            if not tarballs:
                return None, [], None, None, None, (
                    f"missing required -patched.tar.* archive in {chosen_dir.relative_to(src_dir).as_posix()} "
                    f"for shared glibc recipe '{recipe_name}'"
                )
            shared_meta = {
                "source_recipe": "glibc",
                "source_pv": glibc_pv,
                "source_pr": glibc_pr,
                "source_pf": glibc_exact_pf,
            }
            return chosen_dir, tarballs, "glibc-shared-patched", glibc_pr, shared_meta, None
        return None, [], None, None, None, (
            f"no matching shared glibc deploy/sources directory '{glibc_exact_pf}' for {recipe_name} ({pkg_version})"
        )

    return None, [], None, None, None, f"no matching deploy/sources directory '{exact_pf}' for {recipe_name} ({pkg_version})"

selected = []
errors = []
for (rname, ver), pkg_names in sorted(recipes.items()):
    chosen_dir, tarballs, mode, pr, shared_meta, err = resolve_recipe_source(rname, ver, pkg_names)
    if err:
        errors.append(err)
    else:
        for fpath in tarballs:
            selected.append((rname, ver, pr, mode, shared_meta, chosen_dir.relative_to(src_dir).as_posix(), fpath))

if errors:
    sample = "; ".join(errors[:8])
    suffix = f" ... (+{len(errors) - 8} more)" if len(errors) > 8 else ""
    sys.exit(f"Error: build-time copyleft snapshot verification failed ({len(errors)} recipe(s)): {sample}{suffix}")

file_digests = {}
snapshot_entries = []
for rname, ver, pr, mode, shared_meta, source_dir_rel, fpath in selected:
    rel = fpath.relative_to(src_dir).as_posix()
    if rel not in file_digests:
        file_digests[rel] = sha256_and_size(fpath)
    digest, size = file_digests[rel]
    entry_doc = {
        "recipe_name": rname,
        "package_version": ver,
        "pr": pr,
        "mode": mode,
        "source_dir": source_dir_rel,
        "rel_path": rel,
        "size": size,
        "sha256": digest,
    }
    if shared_meta:
        entry_doc.update(shared_meta)
    snapshot_entries.append(entry_doc)

snapshot_doc = {
    "schema": 1,
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "image_file": image_path.name,
    "image_stem": image_stem,
    "image_size": image_size,
    "image_sha256": image_sha256,
    "license_manifest": str(lic_path),
    "license_manifest_size": lic_size,
    "license_manifest_sha256": lic_sha256,
    "deploy_dir_src": str(src_dir),
    "pkgdata_dir": str(pkgdata_dir),
    "allowed_arches": sorted(allowed_arches),
    "recipe_count": len(recipes),
    "file_count": len(file_digests),
    "recipes": snapshot_entries,
}

tmp_path = snapshot_path.with_name(f".{snapshot_path.name}.tmp.{os.getpid()}")
tmp_path.write_text(json.dumps(snapshot_doc, indent=2) + "\n", encoding="utf-8")
os.chmod(tmp_path, 0o444)
os.replace(tmp_path, snapshot_path)

print(f"SNAPSHOT={snapshot_path}")
print(f"IMAGE_SHA256={image_sha256}")
print(f"RECIPE_COUNT={len(recipes)}")
print(f"FILE_COUNT={len(file_digests)}")
PYEOF
)"; then
        return 1
    fi
    if [[ -z "$snap_out" ]] || ! grep -q '^SNAPSHOT=' <<< "$snap_out"; then
        echo "Error: build-time copyleft source snapshot capture produced no output." >&2
        return 1
    fi
    local snap_sha snap_recipes snap_files
    snap_sha="$(sed -n 's/^IMAGE_SHA256=//p' <<< "$snap_out")"
    snap_recipes="$(sed -n 's/^RECIPE_COUNT=//p' <<< "$snap_out")"
    snap_files="$(sed -n 's/^FILE_COUNT=//p' <<< "$snap_out")"
    echo "  Copyleft source snapshot: $snapshot_path (image_sha256=${snap_sha}, recipes=${snap_recipes}, files=${snap_files})"
}

# Read-only verification of an already-captured build-time copyleft source
# snapshot (`<stem>.copyleft-snapshot.json`). Used during Live ISO builds to
# verify the embedded payload WIC without EVER minting a new snapshot for a
# pre-existing WIC against current mutable pkgdata/sources.
verify_existing_copyleft_source_snapshot() {
    local image_symlink="$1" image_ext="$2" metadata="$3"
    local deploy_dir deploy_dir_src image_link license_dir sstate_pkgarch target_arches_csv
    local image_real image_stem lic_src src_dir snapshot_path verify_out

    deploy_dir="$(metadata_value "$metadata" DEPLOY_DIR_IMAGE)"
    deploy_dir_src="$(metadata_value "$metadata" DEPLOY_DIR_SRC)"
    image_link="$(metadata_value "$metadata" IMAGE_LINK_NAME)"
    license_dir="$(metadata_value "$metadata" LICENSE_DIRECTORY)"
    sstate_pkgarch="$(metadata_value "$metadata" SSTATE_PKGARCH)"
    src_dir="${deploy_dir_src:-$(dirname "$(dirname "$deploy_dir")")/sources}"
    target_arches_csv="$(target_arches_csv_from_metadata "$metadata")"

    image_real="$(docker exec -u 1000 "$BUILDER_CONTAINER" readlink -f "$image_symlink" 2>/dev/null || true)"
    if [[ -z "$image_real" ]] || ! docker exec -u 1000 "$BUILDER_CONTAINER" test -f "$image_real" 2>/dev/null; then
        echo "Error: embedded payload image not found for snapshot verification: $image_symlink" >&2
        return 1
    fi
    image_stem="$(basename "$image_real" "$image_ext")"
    if [[ -z "$image_stem" || "$image_stem" == "$(basename "$image_real")" ]]; then
        echo "Error: embedded payload image '$image_real' does not end with expected suffix '$image_ext'" >&2
        return 1
    fi
    if ! lic_src="$(resolve_same_batch_license_manifest "$deploy_dir" "$license_dir" "$sstate_pkgarch" "$image_stem" "$image_link")"; then
        echo "Error: same-batch license.manifest missing for embedded payload '$image_stem'." >&2
        return 1
    fi
    snapshot_path="$deploy_dir/$image_stem.copyleft-snapshot.json"

    if ! verify_out="$(builder_exec_stdin python3 - "$image_real" "$image_stem" "$lic_src" "$src_dir" "$snapshot_path" "$target_arches_csv" <<'PYEOF'
import hashlib, json, pathlib, re, sys

image_path = pathlib.Path(sys.argv[1])
image_stem = sys.argv[2]
lic_path = pathlib.Path(sys.argv[3])
src_dir = pathlib.Path(sys.argv[4])
snapshot_path = pathlib.Path(sys.argv[5])
allowed_arches = {a.strip() for a in sys.argv[6].split(",") if a.strip()} if len(sys.argv) > 6 else set()
if not allowed_arches:
    sys.exit("Error: target architecture list for snapshot verification is empty.")

def sha256_and_size(path):
    h = hashlib.sha256()
    size = 0
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size

if not snapshot_path.is_file():
    sys.exit(
        f"Error: immutable build-time copyleft snapshot missing for embedded payload '{image_stem}' "
        f"({snapshot_path}). Run 'release-os.sh build' for the payload WIC image first; Live ISO "
        f"builds never mint a snapshot for a pre-existing WIC."
    )
if not image_path.is_file():
    sys.exit(f"Error: embedded payload image not found: {image_path}")
if not lic_path.is_file():
    sys.exit(f"Error: embedded payload license.manifest not found: {lic_path}")
if not src_dir.is_dir():
    sys.exit(f"Error: Yocto archiver deploy/sources directory missing at {src_dir}")

try:
    snap = json.loads(snapshot_path.read_text(encoding="utf-8"))
except Exception as exc:
    sys.exit(f"Error: invalid JSON in existing copyleft snapshot {snapshot_path}: {exc}")

if not isinstance(snap, dict) or snap.get("schema") != 1:
    sys.exit(f"Error: unsupported or invalid copyleft snapshot schema in {snapshot_path}")

image_sha256, image_size = sha256_and_size(image_path)
lic_sha256, lic_size = sha256_and_size(lic_path)
if (snap.get("image_file") != image_path.name
        or snap.get("image_stem") != image_stem
        or snap.get("image_size") != image_size
        or snap.get("image_sha256") != image_sha256):
    sys.exit(
        f"Error: embedded payload image '{image_path}' SHA-256/size does not match existing "
        f"immutable snapshot {snapshot_path}; rebuild the payload WIC via 'release-os.sh build'."
    )
if snap.get("license_manifest_size") != lic_size or snap.get("license_manifest_sha256") != lic_sha256:
    sys.exit(
        f"Error: embedded payload license.manifest '{lic_path}' does not match existing "
        f"immutable snapshot {snapshot_path}."
    )

entries = snap.get("recipes")
if not isinstance(entries, list) or not entries:
    sys.exit(f"Error: existing copyleft snapshot has empty recipes list: {snapshot_path}")

copyleft_re = re.compile(r"(?:^|[\s&|()])(?:A?L?GPL|MPL)(?:-[0-9]|[\s&|()]|$)")
manifest_recipes = set()
block = {}
for raw in lic_path.read_text(encoding="utf-8", errors="replace").splitlines() + [""]:
    line = raw.strip()
    if not line:
        if block:
            lic = block.get("LICENSE", "")
            pkg = block.get("PACKAGE NAME", "")
            rname = block.get("RECIPE NAME", "")
            ver = block.get("PACKAGE VERSION", "")
            if pkg and rname and ver and copyleft_re.search(lic):
                manifest_recipes.add((rname, ver))
            block = {}
        continue
    if ": " in line:
        k, v = line.split(": ", 1)
        block[k.strip()] = v.strip()
if not manifest_recipes:
    sys.exit(f"Error: verified license.manifest contains no GPL/LGPL/MPL recipes: {lic_path}")

COMPLETE_SOURCE_REQUIRED_RECIPES = {"duduclaw-shell", "duduclaw-ai-runtimes"}
CORRESPONDING_SOURCE_ONLY_RECIPES = {"duduclaw-ai-runtimes"}
GCC_SHARED_RECIPES = {
    "libgcc", "libgcc-initial", "gcc-runtime", "libgfortran",
    "libgomp", "gcc-sanitizers", "libitm", "gcc",
}
GLIBC_SHARED_RECIPES = {"glibc-locale", "glibc-mtrace", "glibc-scripts"}
pr_token_re = re.compile(r"^r[0-9]+(?:\.[0-9]+)?$")
sha256_re = re.compile(r"^[0-9a-f]{64}$")
patched_name_re = re.compile(r"^.+-patched\.tar\.(?:xz|gz|bz2|zst)$")
corresponding_name_re = re.compile(r"^.+-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$")
original_name_re = re.compile(r"-original\.tar\.")
src_root = src_dir.resolve()
if src_dir.is_symlink():
    sys.exit(f"Error: symlink forbidden for deploy/sources root: {src_dir}")
seen_recipes = set()
seen_rels = set()
recipe_files = {}
checked_digests = {}
verified_glibc_entries = {}
verified_glibc_shared_entries = []
for entry in entries:
    if not isinstance(entry, dict):
        sys.exit(f"Error: malformed entry in existing copyleft snapshot {snapshot_path}")
    rname = entry.get("recipe_name")
    ver = entry.get("package_version")
    pr = entry.get("pr")
    mode = entry.get("mode")
    sdir = entry.get("source_dir")
    rel = entry.get("rel_path")
    expected_size = entry.get("size")
    expected_sha = entry.get("sha256")
    if (not isinstance(rname, str) or not rname
            or not isinstance(ver, str) or not ver
            or not isinstance(pr, str) or not pr_token_re.fullmatch(pr)
            or mode not in {"patched", "patched-with-corresponding-source", "corresponding-source", "gcc-shared-patched", "gcc-source-shared-unpatched-exception", "glibc-shared-patched"}
            or not isinstance(sdir, str) or not sdir
            or not isinstance(rel, str) or not rel or rel.startswith("/")
            or not isinstance(expected_size, int) or expected_size <= 0
            or not isinstance(expected_sha, str) or not sha256_re.fullmatch(expected_sha)):
        sys.exit(f"Error: invalid entry in existing copyleft snapshot {snapshot_path}: {entry}")
    rel_parts = pathlib.PurePosixPath(rel).parts
    if len(rel_parts) != 3 or any(p in {"", ".", ".."} for p in rel_parts):
        sys.exit(f"Error: invalid rel_path structure in existing copyleft snapshot {snapshot_path}: {rel}")
    arch_v, pf_dir_v, fname_v = rel_parts
    if arch_v not in allowed_arches:
        sys.exit(f"Error: disallowed arch '{arch_v}' in existing copyleft snapshot {snapshot_path}: {rel}")
    if sdir != f"{arch_v}/{pf_dir_v}":
        sys.exit(f"Error: existing copyleft snapshot source_dir mismatch for {rname}: {sdir!r} != '{arch_v}/{pf_dir_v}'")
    if original_name_re.search(fname_v):
        sys.exit(f"Error: forbidden -original source archive in existing copyleft snapshot {snapshot_path}: {rel}")
    epoch_m_v = re.match(r"^([0-9]+):(.*)$", ver)
    ver_no_epoch = epoch_m_v.group(2) if epoch_m_v else ver
    if epoch_m_v:
        expected_pf_pat_v = rf"^{re.escape(rname)}-{re.escape(epoch_m_v.group(1))}_{re.escape(ver_no_epoch)}-{re.escape(pr)}$"
    else:
        expected_pf_pat_v = rf"^{re.escape(rname)}-(?:[0-9]+_)?{re.escape(ver)}-{re.escape(pr)}$"
    if mode == "patched":
        if (not re.fullmatch(expected_pf_pat_v, pf_dir_v)
                or not re.fullmatch(rf"^{re.escape(pf_dir_v)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_v)):
            sys.exit(f"Error: invalid patched entry PF/filename in existing copyleft snapshot {snapshot_path}: {rname}@{ver}-{pr} -> {rel}")
    elif mode == "corresponding-source":
        if (not re.fullmatch(expected_pf_pat_v, pf_dir_v)
                or not re.fullmatch(rf"^{re.escape(pf_dir_v)}-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$", fname_v)):
            sys.exit(f"Error: invalid corresponding-source entry PF/filename in existing copyleft snapshot {snapshot_path}: {rname}@{ver}-{pr} -> {rel}")
    elif mode == "patched-with-corresponding-source":
        if (not re.fullmatch(expected_pf_pat_v, pf_dir_v)
                or not re.fullmatch(rf"^{re.escape(pf_dir_v)}-(?:patched|corresponding-source)\.tar\.(?:xz|gz|bz2|zst)$", fname_v)):
            sys.exit(f"Error: invalid complete-source entry PF/filename in existing copyleft snapshot {snapshot_path}: {rname}@{ver}-{pr} -> {rel}")
    elif mode == "gcc-shared-patched":
        s_recipe = entry.get("source_recipe")
        s_pv = entry.get("source_pv")
        s_pr = entry.get("source_pr")
        s_pf = entry.get("source_pf")
        if (rname not in GCC_SHARED_RECIPES
                or s_recipe != f"gcc-source-{ver_no_epoch}"
                or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch
                or not isinstance(s_pr, str) or not pr_token_re.fullmatch(s_pr) or s_pr != pr
                or not isinstance(s_pf, str) or s_pf != pf_dir_v
                or not re.fullmatch(rf"^gcc-source-{re.escape(s_pv)}(?:-{re.escape(s_pv)})?-{re.escape(s_pr)}$", s_pf)
                or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_v)):
            sys.exit(f"Error: invalid gcc-shared-patched entry in existing copyleft snapshot {snapshot_path}: {rname} -> {rel}")
    elif mode == "gcc-source-shared-unpatched-exception":
        if (rname not in GCC_SHARED_RECIPES
                or not re.fullmatch(rf"^gcc-source-{re.escape(ver_no_epoch)}(?:-{re.escape(ver_no_epoch)})?-{re.escape(pr)}$", pf_dir_v)
                or not re.fullmatch(rf"^{re.escape(pf_dir_v)}\.tar\.(?:xz|gz|bz2|zst)$", fname_v)):
            sys.exit(f"Error: invalid gcc-source exception entry in existing copyleft snapshot {snapshot_path}: {rname} -> {rel}")
    elif mode == "glibc-shared-patched":
        s_recipe = entry.get("source_recipe")
        s_pv = entry.get("source_pv")
        s_pr = entry.get("source_pr")
        s_pf = entry.get("source_pf")
        if (rname not in GLIBC_SHARED_RECIPES
                or s_recipe != "glibc"
                or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch
                or not isinstance(s_pr, str) or not pr_token_re.fullmatch(s_pr) or s_pr != pr
                or not isinstance(s_pf, str) or s_pf != pf_dir_v
                or not re.fullmatch(rf"^glibc-(?:[0-9]+_)?{re.escape(s_pv)}-{re.escape(s_pr)}$", s_pf)
                or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname_v)):
            sys.exit(f"Error: invalid glibc-shared-patched entry in existing copyleft snapshot {snapshot_path}: {rname} -> {rel}")
        verified_glibc_shared_entries.append((rname, ver, s_pr, rel))
    if rname == "glibc":
        verified_glibc_entries[ver] = (pr, rel)
    cur_v = src_dir
    for part_v in rel_parts:
        cur_v = cur_v / part_v
        if cur_v.is_symlink():
            sys.exit(f"Error: symlink forbidden in existing copyleft snapshot rel_path {snapshot_path}: {rel}")
    fpath = cur_v.resolve()
    try:
        fpath.relative_to(src_root)
    except ValueError:
        sys.exit(f"Error: existing snapshot contains out-of-tree rel_path: {rel}")
    if not fpath.is_file():
        sys.exit(f"Error: source archive referenced by existing snapshot is missing: {fpath}")
    if rel not in checked_digests:
        actual_sha, actual_size = sha256_and_size(fpath)
        if actual_size != expected_size or actual_sha != expected_sha:
            sys.exit(f"Error: source archive '{rel}' SHA-256/size mismatch against {snapshot_path}")
        checked_digests[rel] = (actual_sha, actual_size)
    seen_recipes.add((rname, ver))
    seen_rels.add(rel)
    recipe_files.setdefault(rname, set()).add(fname_v)

for rname, ver, s_pr, rel in verified_glibc_shared_entries:
    if ver in verified_glibc_entries and verified_glibc_entries[ver] != (s_pr, rel):
        sys.exit(
            f"Error: existing copyleft snapshot glibc-shared-patched entry for {rname} ({ver}) "
            f"disagrees with same-batch glibc entry: {verified_glibc_entries[ver]} vs {(s_pr, rel)}"
        )

missing_from_snap = manifest_recipes - seen_recipes
if missing_from_snap:
    sys.exit(
        f"Error: existing copyleft snapshot {snapshot_path} is missing {len(missing_from_snap)} GPL/LGPL/MPL "
        f"recipe(s) required by license.manifest: {sorted(missing_from_snap)[:5]}"
    )

for req_recipe in sorted(COMPLETE_SOURCE_REQUIRED_RECIPES):
    if any(r == req_recipe for r, _ in manifest_recipes):
        fnames = recipe_files.get(req_recipe, set())
        if req_recipe in CORRESPONDING_SOURCE_ONLY_RECIPES:
            if not fnames or not all(corresponding_name_re.fullmatch(f) for f in fnames):
                sys.exit(
                    f"Error: existing copyleft snapshot {snapshot_path} for '{req_recipe}' must contain "
                    f"only *-corresponding-source.tar.* (never prebuilt binary *-patched.tar.*)"
                )
        elif not (any(patched_name_re.fullmatch(f) for f in fnames)
                  and any(corresponding_name_re.fullmatch(f) for f in fnames)):
            sys.exit(
                f"Error: existing copyleft snapshot {snapshot_path} for '{req_recipe}' must include "
                f"both *-patched.tar.* and *-corresponding-source.tar.*"
            )

if snap.get("recipe_count") != len(seen_recipes) or snap.get("file_count") != len(seen_rels):
    sys.exit(f"Error: existing copyleft snapshot summary counts disagree with entries in {snapshot_path}")

print(f"VERIFIED_SNAPSHOT={snapshot_path}")
print(f"IMAGE_SHA256={image_sha256}")
print(f"RECIPE_COUNT={len(seen_recipes)}")
print(f"FILE_COUNT={len(seen_rels)}")
PYEOF
)"; then
        return 1
    fi
    if [[ -z "$verify_out" ]] || ! grep -q '^VERIFIED_SNAPSHOT=' <<< "$verify_out"; then
        echo "Error: read-only payload snapshot verification produced no output." >&2
        return 1
    fi
    local snap_sha snap_recipes snap_files
    snap_sha="$(sed -n 's/^IMAGE_SHA256=//p' <<< "$verify_out")"
    snap_recipes="$(sed -n 's/^RECIPE_COUNT=//p' <<< "$verify_out")"
    snap_files="$(sed -n 's/^FILE_COUNT=//p' <<< "$verify_out")"
    echo "  Verified existing payload copyleft snapshot (read-only): $snapshot_path (image_sha256=${snap_sha}, recipes=${snap_recipes}, files=${snap_files})"
}

# Package copyleft source archives verified strictly against immutable
# build-time snapshot(s) (`<stem>.copyleft-snapshot.json`). Never reads mutable
# `TMPDIR/pkgdata/<MACHINE>` at package time: re-hashes each built image,
# same-batch license.manifest, and every deploy/sources archive against the
# snapshot digests (failing closed on any mismatch or missing snapshot), then
# archives and splits cleanly below GitHub's 2 GiB asset cap.
package_same_batch_copyleft_sources() {
    local src_dir="$1" stage_in_builder="$2" artifact_base="$3" target_arches_csv="$4"
    shift 4
    builder_exec_stdin python3 - "$src_dir" "$stage_in_builder" "$artifact_base" "$GH_ASSET_MAX_BYTES" "$target_arches_csv" "$@" <<'PYEOF'
import hashlib, json, pathlib, re, subprocess, sys

src_dir = pathlib.Path(sys.argv[1])
stage_dir = pathlib.Path(sys.argv[2])
artifact_base = sys.argv[3]
max_bytes = int(sys.argv[4])
allowed_arches = {a.strip() for a in sys.argv[5].split(",") if a.strip()}
triplet_args = sys.argv[6:]

if not allowed_arches:
    sys.exit("Error: target architecture list for copyleft source packager is empty.")
if not triplet_args or len(triplet_args) % 3 != 0:
    sys.exit("Error: copyleft source packager requires one or more (snapshot, image, license_manifest) triplets.")
if not src_dir.is_dir():
    sys.exit(f"Error: Yocto archiver deploy/sources directory missing at {src_dir}")
if src_dir.is_symlink():
    sys.exit(f"Error: symlink forbidden for deploy/sources root: {src_dir}")

def sha256_and_size(path):
    h = hashlib.sha256()
    size = 0
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size

COMPLETE_SOURCE_REQUIRED_RECIPES = {"duduclaw-shell", "duduclaw-ai-runtimes"}
CORRESPONDING_SOURCE_ONLY_RECIPES = {"duduclaw-ai-runtimes"}
GCC_SHARED_RECIPES = {
    "libgcc", "libgcc-initial", "gcc-runtime", "libgfortran",
    "libgomp", "gcc-sanitizers", "libitm", "gcc",
}
GLIBC_SHARED_RECIPES = {"glibc-locale", "glibc-mtrace", "glibc-scripts"}
copyleft_re = re.compile(r"(?:^|[\s&|()])(?:A?L?GPL|MPL)(?:-[0-9]|[\s&|()]|$)")
pr_token_re = re.compile(r"^r[0-9]+(?:\.[0-9]+)?$")
sha256_re = re.compile(r"^[0-9a-f]{64}$")
patched_name_re = re.compile(r"^.+-patched\.tar\.(?:xz|gz|bz2|zst)$")
corresponding_name_re = re.compile(r"^.+-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$")
gcc_shared_name_re = re.compile(r"^gcc-source-.+\.tar\.(?:xz|gz|bz2|zst)$")
glibc_shared_name_re = re.compile(r"^glibc-.+-patched\.tar\.(?:xz|gz|bz2|zst)$")
original_name_re = re.compile(r"-original\.tar\.")
src_root = src_dir.resolve()

rel_to_path = {}
file_digests = {}
inventory_entries = []
all_recipe_keys = set()

for idx in range(0, len(triplet_args), 3):
    snapshot_path = pathlib.Path(triplet_args[idx])
    image_path = pathlib.Path(triplet_args[idx + 1])
    lic_path = pathlib.Path(triplet_args[idx + 2])

    if not snapshot_path.is_file():
        sys.exit(f"Error: immutable build-time copyleft snapshot missing: {snapshot_path}")
    if not image_path.is_file():
        sys.exit(f"Error: built image missing during snapshot verification: {image_path}")
    if not lic_path.is_file():
        sys.exit(f"Error: same-batch license.manifest missing during snapshot verification: {lic_path}")

    try:
        snap = json.loads(snapshot_path.read_text(encoding="utf-8"))
    except Exception as exc:
        sys.exit(f"Error: invalid JSON in copyleft snapshot {snapshot_path}: {exc}")

    if not isinstance(snap, dict) or snap.get("schema") != 1:
        sys.exit(f"Error: unsupported or invalid copyleft snapshot schema in {snapshot_path}")

    expected_stem = image_path.name
    for ext in (".wic", ".iso"):
        if expected_stem.endswith(ext):
            expected_stem = expected_stem[:-len(ext)]
            break
    if snap.get("image_file") != image_path.name or snap.get("image_stem") != expected_stem:
        sys.exit(
            f"Error: copyleft snapshot {snapshot_path} targets '{snap.get('image_file')}' "
            f"(stem '{snap.get('image_stem')}'), not '{image_path.name}'"
        )

    actual_image_sha256, actual_image_size = sha256_and_size(image_path)
    if actual_image_size != snap.get("image_size") or actual_image_sha256 != snap.get("image_sha256"):
        sys.exit(
            f"Error: built image '{image_path}' SHA-256/size mismatch against immutable build-time snapshot "
            f"{snapshot_path} (expected {snap.get('image_sha256')}/{snap.get('image_size')}, "
            f"got {actual_image_sha256}/{actual_image_size})"
        )

    actual_lic_sha256, actual_lic_size = sha256_and_size(lic_path)
    if actual_lic_size != snap.get("license_manifest_size") or actual_lic_sha256 != snap.get("license_manifest_sha256"):
        sys.exit(
            f"Error: same-batch license.manifest '{lic_path}' SHA-256/size mismatch against immutable "
            f"build-time snapshot {snapshot_path}"
        )

    # Cross-check that every GPL/LGPL/MPL recipe in the verified license.manifest
    # is covered by this snapshot.
    manifest_recipes = set()
    block = {}
    for raw in lic_path.read_text(encoding="utf-8", errors="replace").splitlines() + [""]:
        line = raw.strip()
        if not line:
            if block:
                lic = block.get("LICENSE", "")
                pkg = block.get("PACKAGE NAME", "")
                rname = block.get("RECIPE NAME", "")
                ver = block.get("PACKAGE VERSION", "")
                if pkg and rname and ver and copyleft_re.search(lic):
                    manifest_recipes.add((rname, ver))
                block = {}
            continue
        if ": " in line:
            k, v = line.split(": ", 1)
            block[k.strip()] = v.strip()
    if not manifest_recipes:
        sys.exit(f"Error: verified license.manifest contains no GPL/LGPL/MPL recipes: {lic_path}")

    entries = snap.get("recipes")
    if not isinstance(entries, list) or not entries:
        sys.exit(f"Error: copyleft snapshot {snapshot_path} contains no recipe entries")

    snap_recipes = set()
    snap_rels = set()
    snap_recipe_files = {}
    snap_glibc_entries = {}
    snap_glibc_shared_entries = []
    for entry in entries:
        if not isinstance(entry, dict):
            sys.exit(f"Error: malformed recipe entry in snapshot {snapshot_path}")
        rname = entry.get("recipe_name")
        ver = entry.get("package_version")
        pr = entry.get("pr")
        mode = entry.get("mode")
        source_dir_rel = entry.get("source_dir")
        rel = entry.get("rel_path")
        expected_size = entry.get("size")
        expected_sha = entry.get("sha256")

        if (not isinstance(rname, str) or not rname
                or not isinstance(ver, str) or not ver
                or not isinstance(pr, str) or not pr_token_re.fullmatch(pr)
                or mode not in {"patched", "patched-with-corresponding-source", "corresponding-source", "gcc-shared-patched", "gcc-source-shared-unpatched-exception", "glibc-shared-patched"}
                or not isinstance(source_dir_rel, str) or not source_dir_rel
                or not isinstance(rel, str) or not rel or rel.startswith("/")
                or not isinstance(expected_size, int) or expected_size <= 0
                or not isinstance(expected_sha, str) or not sha256_re.fullmatch(expected_sha)):
            sys.exit(f"Error: invalid snapshot entry fields in {snapshot_path}: {entry}")

        rel_parts = pathlib.PurePosixPath(rel).parts
        if len(rel_parts) != 3 or any(p in {"", ".", ".."} for p in rel_parts):
            sys.exit(f"Error: invalid rel_path structure in snapshot {snapshot_path}: {rel}")
        arch_p, pf_dir_p, fname = rel_parts
        if arch_p not in allowed_arches:
            sys.exit(f"Error: disallowed arch '{arch_p}' in snapshot {snapshot_path}: {rel}")
        if source_dir_rel != f"{arch_p}/{pf_dir_p}":
            sys.exit(f"Error: snapshot source_dir mismatch in {snapshot_path} for {rname}: {source_dir_rel!r} != '{arch_p}/{pf_dir_p}'")
        if original_name_re.search(fname):
            sys.exit(f"Error: forbidden -original source archive in snapshot {snapshot_path}: {rel}")
        epoch_m_p = re.match(r"^([0-9]+):(.*)$", ver)
        ver_no_epoch_p = epoch_m_p.group(2) if epoch_m_p else ver
        if epoch_m_p:
            expected_pf_pat_p = rf"^{re.escape(rname)}-{re.escape(epoch_m_p.group(1))}_{re.escape(ver_no_epoch_p)}-{re.escape(pr)}$"
        else:
            expected_pf_pat_p = rf"^{re.escape(rname)}-(?:[0-9]+_)?{re.escape(ver)}-{re.escape(pr)}$"
        if mode == "patched":
            if (not re.fullmatch(expected_pf_pat_p, pf_dir_p)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_p)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname)):
                sys.exit(f"Error: invalid patched entry PF/filename in snapshot {snapshot_path}: {rname}@{ver}-{pr} -> {rel}")
        elif mode == "corresponding-source":
            if (not re.fullmatch(expected_pf_pat_p, pf_dir_p)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_p)}-corresponding-source\.tar\.(?:xz|gz|bz2|zst)$", fname)):
                sys.exit(f"Error: invalid corresponding-source entry PF/filename in snapshot {snapshot_path}: {rname}@{ver}-{pr} -> {rel}")
        elif mode == "patched-with-corresponding-source":
            if (not re.fullmatch(expected_pf_pat_p, pf_dir_p)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_p)}-(?:patched|corresponding-source)\.tar\.(?:xz|gz|bz2|zst)$", fname)):
                sys.exit(
                    f"Error: invalid complete-source entry PF/filename in snapshot {snapshot_path}: "
                    f"{rname}@{ver}-{pr} -> {rel}"
                )
        elif mode == "gcc-shared-patched":
            s_recipe = entry.get("source_recipe")
            s_pv = entry.get("source_pv")
            s_pr = entry.get("source_pr")
            s_pf = entry.get("source_pf")
            if (rname not in GCC_SHARED_RECIPES
                    or s_recipe != f"gcc-source-{ver_no_epoch_p}"
                    or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch_p
                    or not isinstance(s_pr, str) or not pr_token_re.fullmatch(s_pr) or s_pr != pr
                    or not isinstance(s_pf, str) or s_pf != pf_dir_p
                    or not re.fullmatch(rf"^gcc-source-{re.escape(s_pv)}(?:-{re.escape(s_pv)})?-{re.escape(s_pr)}$", s_pf)
                    or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname)):
                sys.exit(f"Error: snapshot gcc-shared-patched entry is invalid: {rname} -> {rel}")
        elif mode == "gcc-source-shared-unpatched-exception":
            if (rname not in GCC_SHARED_RECIPES
                    or not re.fullmatch(rf"^gcc-source-{re.escape(ver_no_epoch_p)}(?:-{re.escape(ver_no_epoch_p)})?-{re.escape(pr)}$", pf_dir_p)
                    or not re.fullmatch(rf"^{re.escape(pf_dir_p)}\.tar\.(?:xz|gz|bz2|zst)$", fname)):
                sys.exit(f"Error: snapshot gcc-source exception entry has invalid PF/filename: {rname} -> {rel}")
        elif mode == "glibc-shared-patched":
            s_recipe = entry.get("source_recipe")
            s_pv = entry.get("source_pv")
            s_pr = entry.get("source_pr")
            s_pf = entry.get("source_pf")
            if (rname not in GLIBC_SHARED_RECIPES
                    or s_recipe != "glibc"
                    or not isinstance(s_pv, str) or not s_pv or s_pv != ver_no_epoch_p
                    or not isinstance(s_pr, str) or not pr_token_re.fullmatch(s_pr) or s_pr != pr
                    or not isinstance(s_pf, str) or s_pf != pf_dir_p
                    or not re.fullmatch(rf"^glibc-(?:[0-9]+_)?{re.escape(s_pv)}-{re.escape(s_pr)}$", s_pf)
                    or not re.fullmatch(rf"^{re.escape(s_pf)}-patched\.tar\.(?:xz|gz|bz2|zst)$", fname)):
                sys.exit(f"Error: snapshot glibc-shared-patched entry is invalid: {rname} -> {rel}")
            snap_glibc_shared_entries.append((rname, ver, s_pr, rel))
        if rname == "glibc":
            snap_glibc_entries[ver] = (pr, rel)

        cur_p = src_dir
        for part_p in rel_parts:
            cur_p = cur_p / part_p
            if cur_p.is_symlink():
                sys.exit(f"Error: symlink forbidden in snapshot rel_path {snapshot_path}: {rel}")
        fpath = cur_p.resolve()
        try:
            fpath.relative_to(src_root)
        except ValueError:
            sys.exit(f"Error: snapshot rel_path escapes deploy/sources root: {rel}")
        if not fpath.is_file():
            sys.exit(f"Error: source archive referenced by build-time snapshot is missing: {fpath}")

        if rel not in file_digests:
            actual_sha, actual_size = sha256_and_size(fpath)
            if actual_size != expected_size or actual_sha != expected_sha:
                sys.exit(
                    f"Error: source archive '{rel}' SHA-256/size mismatch against immutable build-time "
                    f"snapshot {snapshot_path} (expected {expected_sha}/{expected_size}, "
                    f"got {actual_sha}/{actual_size})"
                )
            file_digests[rel] = (actual_sha, actual_size)
            rel_to_path[rel] = fpath
        else:
            prev_sha, prev_size = file_digests[rel]
            if prev_size != expected_size or prev_sha != expected_sha:
                sys.exit(
                    f"Error: conflicting snapshot digest for shared source archive '{rel}' in {snapshot_path}"
                )

        snap_recipes.add((rname, ver))
        snap_rels.add(rel)
        snap_recipe_files.setdefault(rname, set()).add(fname)
        all_recipe_keys.add((rname, ver))
        inventory_entries.append((rname, ver, pr, mode, source_dir_rel, rel))

    for rname, ver, s_pr, rel in snap_glibc_shared_entries:
        if ver in snap_glibc_entries and snap_glibc_entries[ver] != (s_pr, rel):
            sys.exit(
                f"Error: snapshot {snapshot_path} glibc-shared-patched entry for {rname} ({ver}) "
                f"disagrees with same-batch glibc entry: {snap_glibc_entries[ver]} vs {(s_pr, rel)}"
            )

    for req_recipe in sorted(COMPLETE_SOURCE_REQUIRED_RECIPES):
        if any(r == req_recipe for r, _ in manifest_recipes):
            fnames = snap_recipe_files.get(req_recipe, set())
            if req_recipe in CORRESPONDING_SOURCE_ONLY_RECIPES:
                if not fnames or not all(corresponding_name_re.fullmatch(f) for f in fnames):
                    sys.exit(
                        f"Error: copyleft snapshot {snapshot_path} for '{req_recipe}' must contain "
                        f"only *-corresponding-source.tar.* (never prebuilt binary *-patched.tar.*)"
                    )
            elif not (any(patched_name_re.fullmatch(f) for f in fnames)
                      and any(corresponding_name_re.fullmatch(f) for f in fnames)):
                sys.exit(
                    f"Error: copyleft snapshot {snapshot_path} for '{req_recipe}' is missing "
                    f"required *-corresponding-source.tar.* alongside *-patched.tar.*"
                )

    missing_from_snap = manifest_recipes - snap_recipes
    if missing_from_snap:
        sys.exit(
            f"Error: copyleft snapshot {snapshot_path} is missing {len(missing_from_snap)} GPL/LGPL/MPL "
            f"recipe(s) required by license.manifest: {sorted(missing_from_snap)[:5]}"
        )
    if snap.get("recipe_count") != len(snap_recipes) or snap.get("file_count") != len(snap_rels):
        sys.exit(f"Error: copyleft snapshot summary counts disagree with entries in {snapshot_path}")

ordered_rels = sorted(rel_to_path.keys())
total_bytes = sum(file_digests[rel][1] for rel in ordered_rels)

inventory_lines = []
for rname, ver, pr, mode, source_dir_rel, rel in sorted(set(inventory_entries)):
    digest, size = file_digests[rel]
    inventory_lines.append(f"{digest}  {size:12d}  {rname}@{ver}-{pr}  mode={mode}  {source_dir_rel}  {rel}\n")

inv_path = stage_dir / f"{artifact_base}.copyleft-sources.txt"
inv_path.write_text("".join(inventory_lines), encoding="utf-8")

tar_zst = stage_dir / f"{artifact_base}.copyleft-sources.tar.zst"
file_list = stage_dir / ".copyleft-sources.filelist"
file_list.write_bytes(b"\0".join(rel.encode("utf-8") for rel in ordered_rels) + b"\0")
try:
    tar_proc = subprocess.Popen(
        ["tar", "-C", str(src_dir), "--null", "-T", str(file_list), "-cf", "-"],
        stdout=subprocess.PIPE,
    )
    zstd_proc = subprocess.Popen(
        ["zstd", "-6", "-T4", "-f", "-o", str(tar_zst)],
        stdin=tar_proc.stdout,
    )
    assert tar_proc.stdout is not None
    tar_proc.stdout.close()
    zstd_rc = zstd_proc.wait()
    tar_rc = tar_proc.wait()
    if tar_rc != 0 or zstd_rc != 0:
        sys.exit(f"Error: failed to archive same-batch copyleft sources (tar={tar_rc}, zstd={zstd_rc}).")
finally:
    file_list.unlink(missing_ok=True)

# Record full pre-split archive size & SHA-256 so sign/publish can verify
# completeness and detect any missing trailing split part.
archive_total_size = tar_zst.stat().st_size
archive_total_sha256, _ = sha256_and_size(tar_zst)

archives = []
if archive_total_size < max_bytes:
    archives.append(tar_zst.name)
else:
    prefix = str(stage_dir / f"{artifact_base}.copyleft-sources.tar.zst.part")
    subprocess.run(["split", "-b", "1900M", "-d", "-a", "2", str(tar_zst), prefix], check=True)
    tar_zst.unlink()
    archives = sorted(p.name for p in stage_dir.glob(f"{artifact_base}.copyleft-sources.tar.zst.part[0-9][0-9]"))
    if len(archives) < 2:
        sys.exit("Error: splitting oversized copyleft-sources archive produced fewer than two parts.")

print(f"RECIPE_COUNT={len(all_recipe_keys)}")
print(f"FILE_COUNT={len(ordered_rels)}")
print(f"TOTAL_BYTES={total_bytes}")
print(f"ARCHIVE_PART_COUNT={len(archives)}")
print(f"ARCHIVE_TOTAL_SIZE={archive_total_size}")
print(f"ARCHIVE_TOTAL_SHA256={archive_total_sha256}")
for name in archives:
    print(f"ARCHIVE={name}")
PYEOF
}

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
        "live.iso", "live-desktop.iso", "slot-b.efi", "verity-x86-64.raw",
        "verity-x86-64.roothash", "spdx.json", "spdx.tar.zst",
        "license.manifest", "live.spdx.json", "live.spdx.tar.zst",
        "live.license.manifest", "live-desktop.spdx.json",
        "live-desktop.spdx.tar.zst", "live-desktop.license.manifest",
        "WRITTEN-OFFER.txt", "NOTICE", "copyleft-sources.txt",
        "copyleft-sources.tar.zst"
    )}
    part_re = re.compile(rf"^{re.escape(base)}\.copyleft-sources\.tar\.zst\.part[0-9]{{2}}$")
    entries = [data["artifact"], *data.get("additional_artifacts", [])]
    names = [entry["name"] for entry in entries]
    if (names[0] != wic
            or any(n not in allowed and not part_re.fullmatch(n) for n in names[1:])
            or len(names) != len(set(names))):
        raise ValueError("unexpected or duplicate artifact name")

    # Enforce complete, role-specific compliance artifacts on sign/publish:
    # each role must bind to its own expected filename (no cross-role
    # substitution such as NOTICE standing in for SBOM/sources/inventory),
    # and split source archives must be contiguous starting at .part00.
    compliance = data.get("compliance_artifacts")
    if not isinstance(compliance, dict):
        raise ValueError("manifest missing compliance_artifacts block")
    additional_by_name = {entry["name"]: entry for entry in entries[1:]}
    role_names = []

    def require_role(key, expected_names):
        rec = compliance.get(key)
        if not isinstance(rec, dict) or rec.get("status") != "included":
            raise ValueError(f"incomplete compliance artifact '{key}' (status={rec.get('status') if isinstance(rec, dict) else 'missing'})")
        name = rec.get("name")
        if name not in expected_names:
            raise ValueError(f"compliance artifact '{key}' has unexpected filename '{name}'")
        entry = additional_by_name.get(name)
        if entry is None:
            raise ValueError(f"compliance artifact '{key}' ({name}) not listed in additional_artifacts")
        if rec.get("size") != entry.get("size") or rec.get("sha256") != entry.get("sha256") or not entry.get("size"):
            raise ValueError(f"compliance artifact '{key}' metadata mismatch with additional_artifacts")
        role_names.append(name)

    require_role("spdx_sbom", {f"{base}.spdx.json", f"{base}.spdx.tar.zst"})
    require_role("license_manifest", {f"{base}.license.manifest"})
    require_role("written_offer", {f"{base}.WRITTEN-OFFER.txt"})
    require_role("notice", {f"{base}.NOTICE"})

    live_isos = [n for n in additional_by_name if n.endswith((".live.iso", ".live-desktop.iso"))]
    if len(live_isos) > 1:
        raise ValueError("multiple live ISOs in one release manifest")
    if live_isos:
        live_suffix = "live-desktop" if live_isos[0].endswith(".live-desktop.iso") else "live"
        require_role("live_spdx_sbom", {f"{base}.{live_suffix}.spdx.json", f"{base}.{live_suffix}.spdx.tar.zst"})
        require_role("live_license_manifest", {f"{base}.{live_suffix}.license.manifest"})

    src_rec = compliance.get("copyleft_sources")
    if not isinstance(src_rec, dict) or src_rec.get("status") != "included":
        raise ValueError(f"incomplete compliance artifact 'copyleft_sources' (status={src_rec.get('status') if isinstance(src_rec, dict) else 'missing'})")
    src_archives = src_rec.get("archives")
    src_inventory = src_rec.get("inventory")
    if not isinstance(src_archives, list) or not src_archives or not isinstance(src_inventory, dict):
        raise ValueError("copyleft_sources must include non-empty archives and inventory")

    inv_name = src_inventory.get("name")
    if inv_name != f"{base}.copyleft-sources.txt":
        raise ValueError(f"copyleft_sources inventory has unexpected filename '{inv_name}'")
    inv_entry = additional_by_name.get(inv_name)
    if (inv_entry is None or src_inventory.get("size") != inv_entry.get("size")
            or src_inventory.get("sha256") != inv_entry.get("sha256") or not inv_entry.get("size")):
        raise ValueError("copyleft_sources inventory missing or mismatched in additional_artifacts")
    role_names.append(inv_name)

    archive_names = []
    for arch in src_archives:
        if not isinstance(arch, dict):
            raise ValueError("invalid copyleft_sources archive entry")
        aname = arch.get("name")
        aentry = additional_by_name.get(aname)
        if (aentry is None or arch.get("size") != aentry.get("size")
                or arch.get("sha256") != aentry.get("sha256") or not aentry.get("size")):
            raise ValueError(f"copyleft_sources archive '{aname}' missing or mismatched in additional_artifacts")
        archive_names.append(aname)
    single_archive = f"{base}.copyleft-sources.tar.zst"
    declared_part_count = compliance.get("copyleft_sources_part_count")
    declared_total_size = compliance.get("copyleft_sources_total_size")
    declared_total_sha256 = compliance.get("copyleft_sources_total_sha256")
    if (not isinstance(declared_part_count, int) or isinstance(declared_part_count, bool)
            or declared_part_count < 1):
        raise ValueError("manifest missing valid compliance_artifacts.copyleft_sources_part_count")
    if (not isinstance(declared_total_size, int) or isinstance(declared_total_size, bool)
            or declared_total_size < 1):
        raise ValueError("manifest missing valid compliance_artifacts.copyleft_sources_total_size")
    if not isinstance(declared_total_sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", declared_total_sha256):
        raise ValueError("manifest missing valid compliance_artifacts.copyleft_sources_total_sha256")
    if (src_rec.get("part_count") not in (None, declared_part_count)
            or src_rec.get("total_archive_size") not in (None, declared_total_size)
            or src_rec.get("total_archive_sha256") not in (None, declared_total_sha256)):
        raise ValueError("copyleft_sources summary fields disagree with compliance_artifacts totals")
    if len(archive_names) != declared_part_count:
        raise ValueError(f"copyleft_sources archive count ({len(archive_names)}) != copyleft_sources_part_count ({declared_part_count})")
    if sum(a["size"] for a in src_archives) != declared_total_size:
        raise ValueError("copyleft_sources archive part sizes do not sum to copyleft_sources_total_size")
    if declared_part_count == 1:
        if archive_names != [single_archive] or src_archives[0]["sha256"] != declared_total_sha256:
            raise ValueError("single copyleft_sources archive name or sha256 mismatch")
    else:
        expected_parts = [f"{single_archive}.part{i:02d}" for i in range(declared_part_count)]
        if archive_names != expected_parts:
            raise ValueError(f"split copyleft_sources archives must match exact contiguous .part00..{declared_part_count - 1:02d} (got {archive_names})")
    staged_source_archives = {n for n in additional_by_name if n == single_archive or part_re.fullmatch(n)}
    if staged_source_archives != set(archive_names):
        raise ValueError("staged copyleft_sources archive files do not match manifest declaration")
    role_names.extend(archive_names)
    if len(role_names) != len(set(role_names)):
        raise ValueError("duplicate filename assigned across compliance artifact roles")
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
        # Re-hash concatenated copyleft source archive parts to verify lossless
        # reassembly against copyleft_sources_total_sha256 and total size.
        combined_hash = hashlib.sha256()
        combined_size = 0
        for aname in archive_names:
            with (path.parent / aname).open("rb") as contents:
                for chunk in iter(lambda: contents.read(1024 * 1024), b""):
                    combined_hash.update(chunk)
                    combined_size += len(chunk)
        if combined_size != declared_total_size or combined_hash.hexdigest() != declared_total_sha256:
            raise ValueError("concatenated copyleft_sources archive fails total size/SHA-256 verification")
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
- $artifact_base.spdx.json / $artifact_base.license.manifest / $artifact_base.WRITTEN-OFFER.txt / $artifact_base.NOTICE / $artifact_base.copyleft-sources.tar.zst* / $artifact_base.copyleft-sources.txt — compliance & corresponding source artifacts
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
