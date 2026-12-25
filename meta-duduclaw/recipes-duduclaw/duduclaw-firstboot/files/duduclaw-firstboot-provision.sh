#!/usr/bin/env bash
# First-boot device identity + minimal gateway config, written to /data.
#
# Yocto port of the Debian appliance line's duduclaw-firstboot-provision.sh
# (appliance/mkosi.extra/usr/local/sbin/duduclaw-firstboot-provision.sh) --
# same script contract, same on-disk shape under /data, adapted for two
# real divergences from that line (both called out inline below, not
# silently papered over):
#
#   1. Root is NOT read-only here (duduclaw-image-data.bb's wks partition
#      2 has no ReadOnly= equivalent set -- this Yocto product line has not
#      made that hardening decision yet, unlike the Debian line's
#      appliance/mkosi.repart/20-root-a.conf). /data is still the right
#      place for this content regardless: it is the ONE partition this
#      line already treats as durable device state across a rebuild
#      (nothing about root=LABEL=root or the UKI changes across an image
#      rebuild preserves anything under root), and writing here now means
#      zero migration work whenever this line's root eventually does go
#      read-only.
#   2. SUPERSEDED 2026-10-15 (rootless gateway): the gateway now runs as
#      the fixed uid 1000 `duduclaw` account (duduclaw-cli's useradd), this
#      script refuses to run without it, and every write into the gateway
#      home goes through `as_gateway` (setpriv) below; see the "Gateway
#      account and home ownership" block. Original text, kept as history:
#      This Yocto line has not yet created an unprivileged `duduclaw`
#      service user -- duduclaw-gateway.service
#      (recipes-duduclaw/duduclaw-cli/files/duduclaw-gateway.service) runs
#      as root today (that recipe's own header calls this out as
#      deliberate, deferred product-layer work). `duduclaw-kiosk` DOES
#      exist (recipes-duduclaw/duduclaw-shell's USERADD_PARAM). This script
#      therefore probes for the `duduclaw` account at runtime rather than
#      hardcoding `chown duduclaw:duduclaw` the way the Debian script does
#      -- a hardcoded chown to a nonexistent user would make `useradd`'s
#      own `chown` equivalent fail this whole script (set -e), which would
#      be strictly worse than today's total absence of /data. The moment a
#      future ticket adds that user, this script picks it up with zero
#      changes.
set -euo pipefail

DUDUCLAW_HOME=/data/duduclaw
SYSTEM_DIR=/data/duduclaw/system
# Root-only device state that used to sit in $SYSTEM_DIR (machine-id) lives
# here since 2026-10-15; /data/system is root-owned, the gateway home is not.
SYSTEM_STATE_DIR=/data/system
GATEWAY_USER=duduclaw
HOME_TMPFILES=/usr/share/duduclaw/tmpfiles.d/duduclaw-home.conf
KIOSK_TMPFILES=/usr/share/duduclaw/tmpfiles.d/duduclaw-kiosk-home.conf

# Clean up any temporary files left behind if first-boot provisioning is
# interrupted. Sensitive temporary files (device key / FSS verify key) are
# securely shredded or overwritten before unlinking; gateway-home paths are
# operated on as the gateway user without following symlinks.
ROOT_PLAIN_TMPS=()
GATEWAY_PLAIN_TMPS=()
GATEWAY_SENSITIVE_TMPS=()

secure_wipe_gateway_tmp() {
    local target="$1"
    id -u "$GATEWAY_USER" >/dev/null 2>&1 || return 0
    setpriv --reuid="$GATEWAY_USER" --regid="$GATEWAY_USER" --clear-groups --no-new-privs -- \
        sh -c '
            f="$1"
            [ -L "$f" ] && exit 0
            [ -f "$f" ] || exit 0
            if command -v shred >/dev/null 2>&1; then
                shred -u -z -n 3 -- "$f" 2>/dev/null && exit 0
            fi
            size=$(stat -c %s -- "$f" 2>/dev/null || wc -c < "$f" 2>/dev/null || echo 0)
            case "$size" in
                ""|*[!0-9]*) size=0 ;;
            esac
            if [ "$size" -gt 0 ]; then
                dd if=/dev/urandom of="$f" bs=1 count="$size" conv=notrunc 2>/dev/null || true
                dd if=/dev/zero of="$f" bs=1 count="$size" conv=notrunc 2>/dev/null || true
                sync || true
            fi
            rm -f -- "$f"
        ' sh "$target" 2>/dev/null || true
}

cleanup_provision_temps() {
    local f
    for f in "${GATEWAY_SENSITIVE_TMPS[@]}"; do
        [[ -n "$f" ]] || continue
        secure_wipe_gateway_tmp "$f"
    done
    for f in "${GATEWAY_PLAIN_TMPS[@]}"; do
        [[ -n "$f" ]] || continue
        id -u "$GATEWAY_USER" >/dev/null 2>&1 || continue
        setpriv --reuid="$GATEWAY_USER" --regid="$GATEWAY_USER" --clear-groups --no-new-privs -- \
            sh -c '[ ! -L "$1" ] && [ -f "$1" ] && rm -f -- "$1" || true' sh "$f" 2>/dev/null || true
    done
    for f in "${ROOT_PLAIN_TMPS[@]}"; do
        [[ -n "$f" && ! -L "$f" && -f "$f" ]] && rm -f -- "$f" 2>/dev/null || true
    done
}
trap cleanup_provision_temps EXIT
trap 'exit 1' HUP INT TERM

# Proactively clean any residual temp files left behind by a hard power loss
# during a previous first-boot provisioning attempt before writing new files.
for stale_root_tmp in "$SYSTEM_STATE_DIR/tpm-hardware-boundary.json.tmp" /boot/loader/loader.conf.tmp; do
    [[ ! -L "$stale_root_tmp" && -f "$stale_root_tmp" ]] && rm -f -- "$stale_root_tmp" || true
done
if id -u "$GATEWAY_USER" >/dev/null 2>&1; then
    for stale_gw_secret in "$SYSTEM_DIR/device.key.tmp" "$DUDUCLAW_HOME/journal-verify.key.tmp"; do
        secure_wipe_gateway_tmp "$stale_gw_secret"
    done
    setpriv --reuid="$GATEWAY_USER" --regid="$GATEWAY_USER" --clear-groups --no-new-privs -- \
        sh -c '[ ! -L "$1" ] && [ -f "$1" ] && rm -f -- "$1" || true' sh "$DUDUCLAW_HOME/config.toml.tmp" 2>/dev/null || true
fi

# Distinguish no-TPM hardware from encrypted and factory volumes. Keep a
# clear hardware-boundary label and state marker so a device that originally
# booted without a TPM can be identified and migrated if a TPM is enabled
# later, without opening a plaintext downgrade path on TPM-sealed devices.
data_source="$(findmnt -n -o SOURCE --mountpoint /data)"
data_probe="$(blkid -p -o export "$data_source")"
data_label="$(sed -n 's/^LABEL=//p' <<< "$data_probe")"
if [[ "$data_label" == duduclaw-new ]]; then
    e2label "$data_source" duduclaw-plain
    mkdir -p "$SYSTEM_STATE_DIR"
    ROOT_PLAIN_TMPS+=("$SYSTEM_STATE_DIR/tpm-hardware-boundary.json.tmp")
    printf '{"tpm_present_at_firstboot":false,"mode":"plain-fail-open","eligible_for_tpm_migration":true}\n' \
        > "$SYSTEM_STATE_DIR/tpm-hardware-boundary.json.tmp"
    chmod 0644 "$SYSTEM_STATE_DIR/tpm-hardware-boundary.json.tmp"
    mv -f -- "$SYSTEM_STATE_DIR/tpm-hardware-boundary.json.tmp" "$SYSTEM_STATE_DIR/tpm-hardware-boundary.json"
    sync
fi

# --- Gateway account and home ownership (rootless gateway, 2026-10-15) ---
# The gateway runs as `duduclaw` (uid 1000). Without that account nothing
# could own the home this script is about to create and the gateway could
# not start anyway, so stop here instead of provisioning a root-owned tree.
if ! id -u "$GATEWAY_USER" >/dev/null 2>&1; then
    echo "duduclaw-firstboot-provision: no '$GATEWAY_USER' account on this image" \
         "(duduclaw-cli creates it) -- refusing to provision ${DUDUCLAW_HOME}" >&2
    exit 1
fi

# Create the home (0700) and hand it to the gateway account in one step.
# systemd-tmpfiles, not `chown -R`: see that file's header (busybox chown
# follows symlinks). This also picks up anything the graphical installer
# wrote into /data/duduclaw as root before first boot.
systemd-tmpfiles --create "$HOME_TMPFILES"

# Everything below that writes INTO the gateway home runs as the gateway
# account. This unit normally runs once, but it runs again on any boot
# where $SYSTEM_DIR/.provisioned is missing, and uid 1000 (any AI employee)
# can delete that file. Writing as uid 1000 means a symlink planted in the
# home can only ever redirect a write to somewhere uid 1000 could already
# write. --clear-groups: none of these writes needs a supplementary group.
as_gateway() {
    setpriv --reuid="$GATEWAY_USER" --regid="$GATEWAY_USER" --clear-groups --no-new-privs -- "$@"
}

as_gateway mkdir -p "$SYSTEM_DIR"
# $SYSTEM_DIR holds device.key (chmod 600 below) and machine-id -- tighten
# the directory itself so another local account can't even enumerate its
# contents, matching the Debian line's own H3g-motivated fix (that line's
# script comment has the full incident this defends against; the same
# defensive posture applies here even though no local unprivileged account
# other than duduclaw-kiosk exists on this line yet -- cheap to do right
# from the start rather than needing a forward-only migrator of our own
# later).
as_gateway chmod 700 "$SYSTEM_DIR"

# --- machine-id persistence -------------------------------------------
# Same reasoning as the Debian line's script: systemd generates a fresh
# /etc/machine-id whenever the shipped one is empty (machine-id(5)), and
# nothing on this line persists that across a rebuilt image today (root is
# writable here, unlike Debian's line, but a rebuilt image is still a
# FRESH root each time -- there is no in-place upgrade path on this Yocto
# line yet, only "burn a new image"). Copies whatever ID this boot ended up
# with into /data once, on the device's actual first boot.
#
# KNOWN OPEN POINT (carried over verbatim from the Debian line's own script
# -- not independently re-verified on Yocto this round): whether this
# actually achieves cross-reboot STABILITY depends on exactly when
# systemd's own machine-id generation runs relative to this unit; flagged
# there as needing a real-boot check, same status here.
#
# 2026-10-15: the persisted copy lives in /data/system/machine-id, not
# $SYSTEM_DIR. The initramfs persist module bind-mounts that file onto
# /etc/machine-id, so it must not sit in a tree uid 1000 owns. The
# initramfs module itself normally creates it before this script runs;
# this is the fallback for boots where it could not (LUKS /data).
mkdir -p "$SYSTEM_STATE_DIR"
if [[ ! -s "$SYSTEM_STATE_DIR/machine-id" ]]; then
    cp /etc/machine-id "$SYSTEM_STATE_DIR/machine-id"
fi

# --- device key placeholder ---------------------------------------------
# Same placeholder-until-a-real-appliance-identity-command story as the
# Debian line's script -- see that file's own TODO for the follow-up this
# is waiting on (shared across both lines, not duplicated work). Format is
# a 64-char lowercase-hex string, NOT the Debian line's base64 -- a real
# QEMU boot of this exact script (Y9-1, 2026-08-27) caught the Debian
# line's `head -c 32 /dev/urandom | base64 > file` failing outright on
# this image: `head: invalid option -- 'c'` (this image's BusyBox is built
# without CONFIG_FEATURE_FANCY_HEAD, so `-c` isn't recognised) immediately
# followed by `base64: not found` (no base64 applet in this BusyBox build
# at all, confirmed with `busybox --list | grep base64` returning nothing)
# -- under `set -o pipefail` the pipeline's exit status was base64's 127,
# `set -e` killed the script right here, and EVERYTHING after this block
# (gateway home re-chown, /data/duduclaw-kiosk creation, config.toml,
# H3g migrations baseline, the final `.provisioned` stamp) silently never
# ran on the first boot that hit this -- confirmed by the missing files
# matching this exact script line for line, not inferred. `dd`/`sha256sum`/
# `cut` are all confirmed present and working on this same restricted
# BusyBox (unlike `head -c`/`base64`) -- `dd if=... bs=32 count=1` is the
# classic/POSIX dd invocation form, not a GNU-only extension, so this is
# expected to be robust on any busybox/coreutils combination this image
# family ships, not merely patched to work around today's specific build.
if ! as_gateway test -s "$SYSTEM_DIR/device.key"; then
    GATEWAY_SENSITIVE_TMPS+=("$SYSTEM_DIR/device.key.tmp")
    dd if=/dev/urandom bs=32 count=1 2>/dev/null | sha256sum | cut -d' ' -f1 \
        | as_gateway sh -c 'umask 077 && cat > "$1.tmp" && chmod 600 "$1.tmp" && mv -f "$1.tmp" "$1"' sh "$SYSTEM_DIR/device.key"
fi

# --- journald FSS (Forward Secure Sealing) key generation ---------------
# WS-3/B2 (2026-09-01, DESIGN-os-security-line-2026-09.md §2 支柱二 B2).
# `Seal=yes` (recipes-duduclaw/duduclaw-journald/files/duduclaw.conf, same
# wave) makes journald WANT a sealing key, but does not generate one
# itself -- `journalctl --setup-keys` is a separate, one-time, one-shot
# admin action (systemd's own journalctl.xml: "generate a new key pair...
# The sealing key is stored in the journal data directory and shall
# remain on the host. The verification key should be stored externally").
# This is that one-time action, run automatically here because this line
# has no interactive operator at first boot to run it by hand.
#
# Idempotent: guarded by the verification key file's own existence, NOT
# by re-invoking `--setup-keys` and relying on ITS OWN idempotency --
# read journalctl's source directly before writing this
# (src/journal/journalctl-authenticate.c::action_setup_keys(), this
# line's pinned SRCREV): without `--force`, a second invocation after the
# sealing key file already exists on disk returns an EEXIST error and
# prints NOTHING to stdout -- re-running it harmlessly no-ops on the
# SEALING side, but would silently overwrite this script's own verify-key
# file with an EMPTY string if this script blindly captured stdout every
# boot without its own guard. Checking for our own output file first
# avoids ever calling the command a second time at all, which is simpler
# and more obviously correct than depending on that upstream failure mode
# staying empty-stdout-on-EEXIST across future systemd versions.
#
# STDOUT-ONLY KEY CAPTURE: confirmed by reading the same function -- when
# stdout is not a TTY (always true here, run non-interactively from a
# systemd unit) and JSON output is not requested, action_setup_keys()
# takes an early-return branch that ONLY calls `puts(key)` on stdout and
# skips the entire human-readable narrative/QR-code block (which would
# otherwise go to stderr) -- `$(...)` command substitution below captures
# exactly and only the key string, no parsing/stripping needed beyond
# what command substitution already does (trailing newline removal).
# `2>/dev/null` additionally discards the `log_info("Generating
# seed...")`-class progress lines systemd's own logging framework prints
# to stderr by default (not silenced by the stdout/TTY branch above,
# which only affects the narrative block).
#
# GCRYPT PREREQUISITE (verified, not assumed): this command hard-depends
# on systemd having been built with gcrypt support --
# recipes-core/systemd/systemd_%.bbappend now turns that on (same wave;
# it was OFF before this ticket, `journalctl --setup-keys` would have
# printed "Forward-secure sealing not available." and exited non-zero
# every single boot without that fix). If that build-time prerequisite
# ever regresses, the guard below degrades gracefully (empty $key,
# warning logged, script continues) rather than failing the whole
# first-boot provisioning run over a non-essential hardening feature.
FSS_VERIFY_KEY="$DUDUCLAW_HOME/journal-verify.key"
# 2026-10-15: generated as root (journalctl needs it), written as the
# gateway account (the file lives in the gateway home and has always been
# meant for the dashboard to show). Same tmp-then-rename shape as before.
if ! as_gateway test -s "$FSS_VERIFY_KEY"; then
    fss_key="$(journalctl --setup-keys 2>/dev/null || true)"
    if [[ -n "$fss_key" ]]; then
        GATEWAY_SENSITIVE_TMPS+=("$FSS_VERIFY_KEY.tmp")
        printf '%s\n' "$fss_key" \
            | as_gateway sh -c 'umask 077 && cat > "$1.tmp" && mv -f "$1.tmp" "$1"' sh "$FSS_VERIFY_KEY"
    else
        echo "duduclaw-firstboot-provision: journalctl --setup-keys produced no" \
             "key (gcrypt support missing, /var/log/journal not yet initialised," \
             "or a sealing key already exists from an earlier, non-idempotent-" \
             "guarded run) -- journal Seal=yes stays configured but effectively" \
             "unverifiable until this is investigated. Not treated as a fatal" \
             "first-boot error: FSS is defense-in-depth, not core device" \
             "identity." >&2
    fi
fi

# --- gateway home + service-account ownership -----------------------------
# 2026-10-15: ownership and the 0700 mode below are now both applied by the
# systemd-tmpfiles call at the top of this script (`d /data/duduclaw 0700
# duduclaw duduclaw` + `Z`), and again on every boot by
# duduclaw-home-owner.service. The former `chown -R` is gone (it followed
# symlinks). The history of the 0700 decision is kept below.
#
# 0700 on the gateway home itself (WP-F, 2026-09-05, docs/todo/
# TODO-ai-runtimes-2026-09.md §3 WP-F item 4). Until this round only
# $SYSTEM_DIR was tightened (chmod 700 near the top of this script) and
# $DUDUCLAW_HOME kept whatever umask gave it -- 0755 in practice. That was
# already loose, and this round makes it actively wrong: the gateway's unit
# now sets HOME=/data/duduclaw (duduclaw-ab-update's 20-home.conf drop-in),
# so EVERY vendor AI CLI the gateway spawns writes its OAuth/refresh tokens
# and API keys straight into this directory -- ~/.claude/.credentials.json,
# ~/.codex/auth.json, ~/.qwen, ~/.kimi,
# ~/.copilot, ~/.config/opencode/auth.json, ~/.grok/auth.json,
# ~/.local/share/cursor-agent. A world-readable parent directory means
# duduclaw-kiosk (the only other real local account on this image) can read
# every one of them. 0700 is the same posture $SYSTEM_DIR already has, for
# the same reason, applied one level up now that the level above holds
# secrets too.
#
# Not `chmod -R`: subdirectories under here are owned by
# their own creators (the CLIs themselves, each with its own idea of the
# right mode -- claude-code already chmod 600's its credentials file) and
# blanket-recursing would fight them on every boot.
#
# The one cross-user read this used to serve -- the kiosk shell reading the
# Windows RemoteApp registry at $DUDUCLAW_HOME/windows-vm/apps.toml -- now
# goes through /data/system/windows-vm instead (DUDUCLAW_WINDOWS_VM_APPS_DIR
# in 20-home.conf; migration 1788717600 moves an existing file). Nothing
# else under here is meant to be readable by another account.
as_gateway chmod 0700 "$DUDUCLAW_HOME"

# --- kiosk user home directory --------------------------------------------
# duduclaw-kiosk's passwd entry already points --home-dir at this path
# (duduclaw-shell's USERADD_PARAM), but `useradd --no-create-home` (also
# set there, deliberately, since /data does not exist at package-install
# time) never creates it -- only needs to exist and be owned; duduclaw-comp/
# duduclaw-shell and fcitx5 create their own subdirectories under here on
# first launch. Harmless to run every boot even on a headless box that
# never starts duduclaw-kiosk.service.
#
# `-R` (WP2, 2026-08-29, installer-settings-integration design doc §3.2):
# the installer now pre-populates shell/oobe_state.json under this tree
# BEFORE first boot, as root (it writes directly onto the target disk's
# /data partition from the live environment -- see
# `duduclaw-os-install.sh`'s own §7). Without recursing, that file would
# stay root-owned forever and duduclaw-shell (running as duduclaw-kiosk)
# could not overwrite it on a later real OOBE run. This unit's own
# ConditionPathExists=!.provisioned only lets it fire once, so the
# recursive walk's cost is a non-issue.
#
# 2026-10-15: `chown -R` replaced by systemd-tmpfiles (`d` + `Z` in
# duduclaw-kiosk-home.conf), for the same reason as the gateway home:
# busybox chown follows symlinks. Still first-boot only, as before.
systemd-tmpfiles --create "$KIOSK_TMPFILES"

# --- minimal config.toml ---------------------------------------------
# Same shape `write_minimal_config()` in crates/duduclaw-core/src/config.rs
# writes for a normal first run, with bind=0.0.0.0 for the same
# LAN-reachability reason the Debian line's script states -- this Yocto
# line's duduclaw-gateway.service already forces DUDUCLAW_BIND=0.0.0.0 via
# its own env (Y5-4), so this file's [gateway] bind is redundant-but-
# consistent belt-and-braces, not load-bearing on its own the way it is on
# the Debian line (which has no such env var set). Only written if
# config.toml doesn't already exist, so a later boot after the operator has
# edited it through the dashboard is never clobbered.
CONFIG_PATH="$DUDUCLAW_HOME/config.toml"
if ! as_gateway test -f "$CONFIG_PATH"; then
    GATEWAY_PLAIN_TMPS+=("$CONFIG_PATH.tmp")
    as_gateway sh -c 'cat > "$1.tmp" && mv -f "$1.tmp" "$1"' sh "$CONFIG_PATH" <<'EOF'
# DuDuClaw configuration (auto-created by the OS first-boot provisioning
# service). Finish setup in the dashboard -- no need to edit this by hand.

[general]
log_level = "info"
default_language = "zh-TW"

[gateway]
bind = "0.0.0.0"
port = 18789

# The compositor's co-drive agent-seat socket lives in the kiosk session's
# runtime dir (duduclaw-comp creates both files at every session start);
# the gateway's own runtime dir is a different one (/run/duduclaw-gateway),
# so it must be told explicitly -- see migration 1788591433.sh for the
# retroactive half of this fix.
[codrive]
socket_path = "/run/duduclaw-kiosk/duduclaw-codrive.sock"
token_path = "/run/duduclaw-kiosk/duduclaw-codrive.token"
EOF
fi

# --- H3g /data migrations baseline (fresh-machine detection) -------------
# Identical mechanism to the Debian line's script -- see
# crates/duduclaw-core/src/data_migrations.rs (vendored byte-for-byte into
# this recipe's own duduclaw-cli-src/ snapshot) for the full design and
# that script's own comment for why a brand-new device must mark every
# shipped migration already-applied rather than ever replay one.
MIGRATIONS_SRC_DIR="${DUDUCLAW_MIGRATIONS_DIR:-/usr/share/duduclaw/migrations}"
MIGRATIONS_MARKER_DIR="$SYSTEM_DIR/migrations"
# Markers are created by the gateway account (2026-10-15): the runner,
# duduclaw-data-migrate.service, runs as that account too.
as_gateway mkdir -p "$MIGRATIONS_MARKER_DIR"
if [[ -d "$MIGRATIONS_SRC_DIR" ]]; then
    for script in "$MIGRATIONS_SRC_DIR"/*.sh; do
        [[ -e "$script" ]] || continue   # glob didn't match anything: no migrations shipped yet
        as_gateway touch "$MIGRATIONS_MARKER_DIR/$(basename "$script")"
    done
fi

# --- Secure Boot factory-enroll downgrade (WS-3/SB-3, 2026-09-02) --------
# The factory loader.conf (recipes-core/images/duduclaw-image-ab/
# duduclaw-ab-loader.conf) ships `secure-boot-enroll force` UNCONDITIONALLY
# (see that file's own header for why this is provably inert -- not merely
# assumed safe -- on any image built without Secure Boot enrollment keys:
# systemd-boot's own secure_boot_discover_keys() silently no-ops when
# /loader/keys/ does not exist at all). On a device that DOES carry keys
# (classes/duduclaw-secure-boot.bbclass's DUDUCLAW_SB_ENROLL_KEYDIR ->
# /loader/keys/auto/), `force` is a STANDING "auto-enroll whatever I find
# under auto/" instruction -- correct for the very first boot (enrolling
# the factory PK/KEK/db with zero operator interaction), but wrong to leave
# in place forever: a later factory-reset or key-rotation flow that drops a
# DIFFERENT key set into auto/ should never be silently re-enrolled without
# an operator decision. This downgrades `force` to `off` exactly once,
# after this device's own first successful boot.
#
# Self-guarded by the loader.conf's OWN current content (grep, not merely
# this script's outer .provisioned stamp) -- stays correct even if some
# future image ships a loader.conf that never had `force` in it at all
# (a plain no-op), and is safe to re-run to completion if a previous first
# boot was interrupted mid-write (the `mv` below is the atomic commit
# point; a crash before it leaves the original file, matched by grep,
# untouched for the next boot to retry).
#
# ESP mount point is `/boot` on this line, not a guess -- confirmed by
# reading files/wic/duduclaw-ab-bootdisk.wks.in's own p1 line
# (`part /boot --source bootimg_efi ...`), the same convention every other
# image in this require chain (efi-uki-bootdisk.wks.in) already uses.
# duduclaw-firstboot-provision.service carries an explicit
# RequiresMountsFor=/boot (same wave) so this step never races the ESP
# mount, rather than relying on local-fs.target's ordinarily-earlier
# position in the boot sequence going untested.
#
# `grep -q`/`sed s///` (not `head -c`/`base64`, which this image's BusyBox
# build lacks -- see this script's own device-key block above for the
# confirmed-missing-applet incident) are default-enabled BusyBox applets in
# virtually every defconfig; NOT independently re-confirmed against this
# exact image's busybox config the way head -c/base64 were (no live boot
# available during this ticket) -- flagged rather than silently assumed,
# verify alongside the next real QEMU/hardware boot of this script.
ESP_LOADER_CONF=/boot/loader/loader.conf
if [[ -f "$ESP_LOADER_CONF" ]] && grep -q '^secure-boot-enroll force$' "$ESP_LOADER_CONF"; then
    ROOT_PLAIN_TMPS+=("${ESP_LOADER_CONF}.tmp")
    sed 's/^secure-boot-enroll force$/secure-boot-enroll off/' "$ESP_LOADER_CONF" > "${ESP_LOADER_CONF}.tmp"
    mv "${ESP_LOADER_CONF}.tmp" "$ESP_LOADER_CONF"
fi

as_gateway touch "$SYSTEM_DIR/.provisioned"
