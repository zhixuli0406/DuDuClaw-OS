#!/bin/bash
# duduclaw-flatpak-setup.sh -- configure the `data` Flatpak installation on
# every boot: create /data/flatpak, seed the Wayland sandbox override, ensure
# the online Flathub remote (`flathub`) is registered, migrate any legacy
# `flathub-offline` refs (including .Locale/.Debug sub-refs) onto `flathub`,
# and remove the stale offline remote without `--force` only after migration
# leaves zero remaining legacy refs.
#
# Idempotent and fail-closed on Flatpak command failures: distinguishes missing
# installation config from live `flatpak` query errors, never swallows migration
# or remote-delete errors, and never trusts a stamp file over live remote state.
# Never touches the rootfs (exits when /data is not mounted).
set -euo pipefail
INSTALLATION=data
INSTALL_PATH=/data/flatpak
INSTALLATION_CONF="${DUDUCLAW_FLATPAK_INSTALLATION_CONF:-/etc/flatpak/installations.d/10-duduclaw-data.conf}"
LEGACY_OFFLINE_REMOTE=flathub-offline
FLATHUB_URL=https://flathub.org/repo/flathub.flatpakrepo
STAMP="$INSTALL_PATH/.duduclaw-flathub-added"
RETRIES="${DUDUCLAW_FLATPAK_SETUP_RETRIES:-3}"
RETRY_SLEEP="${DUDUCLAW_FLATPAK_SETUP_RETRY_SLEEP:-10}"
log() { echo "duduclaw-flatpak-setup: $*"; }

query_remotes() {
    local out
    if ! out="$(flatpak --installation="$INSTALLATION" remote-list --columns=name)"; then
        log "ERROR: failed to query flatpak remotes for installation '$INSTALLATION'" >&2
        return 1
    fi
    printf '%s\n' "$out"
}

remote_in_list() {
    local list="$1" name="$2"
    printf '%s\n' "$list" | grep -qxF "$name"
}

# Flatpak 1.17.6 `list --columns=ref,origin` emits partial refs without
# `app/` or `runtime/` prefixes and omits .Locale/.Debug sub-refs unless
# `--all` is passed. Query runtimes and apps separately with `--all`.
query_legacy_refs_by_kind() {
    local kind="$1" out
    if ! out="$(flatpak --installation="$INSTALLATION" list "$kind" --all --columns=ref,origin)"; then
        log "ERROR: failed to list installed flatpak $kind refs for installation '$INSTALLATION'" >&2
        return 1
    fi
    printf '%s\n' "$out" | awk -F'\t' -v legacy="$LEGACY_OFFLINE_REMOTE" '$2 == legacy && $1 != "" { print $1 }'
}

query_all_legacy_refs() {
    local out
    if ! out="$(flatpak --installation="$INSTALLATION" list --all --columns=ref,origin)"; then
        log "ERROR: failed to list all installed flatpak refs for installation '$INSTALLATION'" >&2
        return 1
    fi
    printf '%s\n' "$out" | awk -F'\t' -v legacy="$LEGACY_OFFLINE_REMOTE" '$2 == legacy && $1 != "" { print $1 }'
}

if ! command -v flatpak >/dev/null 2>&1; then
    log "flatpak is not installed -- nothing to do"
    exit 0
fi
if ! mountpoint -q /data; then
    log "/data is not mounted -- refusing to create $INSTALL_PATH on the root filesystem"
    exit 0
fi
mkdir -p "$INSTALL_PATH"
chmod 0755 "$INSTALL_PATH"

OVERRIDE_FILE="$INSTALL_PATH/overrides/global"
if [[ ! -e "$OVERRIDE_FILE" ]]; then
    mkdir -p "$INSTALL_PATH/overrides"
    cat > "$OVERRIDE_FILE" <<'EOT'
[Environment]
XDG_SESSION_TYPE=wayland
EOT
    log "wrote default sandbox environment to $OVERRIDE_FILE"
fi

if [[ ! -f "$INSTALLATION_CONF" ]]; then
    log "named installation '$INSTALLATION' is not configured (missing $INSTALLATION_CONF) -- giving up"
    exit 0
fi

remotes="$(query_remotes)"
flathub_ready=0
if remote_in_list "$remotes" "flathub"; then
    flathub_ready=1
else
    rm -f "$STAMP"
    for (( attempt = 1; attempt <= RETRIES; attempt++ )); do
        if flatpak --installation="$INSTALLATION" remote-add --if-not-exists flathub "$FLATHUB_URL"; then
            remotes="$(query_remotes)"
            if remote_in_list "$remotes" "flathub"; then
                flathub_ready=1
                log "flathub remote added to the '$INSTALLATION' installation at $INSTALL_PATH"
                break
            fi
        fi
        log "attempt $attempt/$RETRIES to reach $FLATHUB_URL failed"
        if (( attempt < RETRIES )); then
            sleep "$RETRY_SLEEP"
        fi
    done
fi

if remote_in_list "$remotes" "$LEGACY_OFFLINE_REMOTE"; then
    all_legacy_refs="$(query_all_legacy_refs)"
    if [[ -n "$all_legacy_refs" ]]; then
        if (( flathub_ready == 0 )); then
            log "flathub remote unavailable (offline boot); deferring '$LEGACY_OFFLINE_REMOTE' migration and removal until next online boot"
            exit 0
        fi

        # Migrate runtimes (and their .Locale/.Debug sub-refs) before apps so
        # dependent app reinstalls resolve cleanly on Flatpak 1.17.6.
        runtime_refs_raw="$(query_legacy_refs_by_kind --runtime)"
        app_refs_raw="$(query_legacy_refs_by_kind --app)"

        ordered_refs=()
        while IFS= read -r ref; do
            [[ -n "$ref" ]] && ordered_refs+=("$ref")
        done <<< "$runtime_refs_raw"
        while IFS= read -r ref; do
            [[ -n "$ref" ]] && ordered_refs+=("$ref")
        done <<< "$app_refs_raw"

        if (( ${#ordered_refs[@]} == 0 )); then
            log "ERROR: legacy refs detected by --all but neither --runtime nor --app returned them: $all_legacy_refs" >&2
            exit 1
        fi

        for ref in "${ordered_refs[@]}"; do
            log "migrating installed ref '$ref' origin from '$LEGACY_OFFLINE_REMOTE' to 'flathub'"
            if ! flatpak --installation="$INSTALLATION" install --noninteractive --assumeyes --reinstall flathub "$ref"; then
                log "ERROR: failed to migrate ref '$ref' to 'flathub'; keeping '$LEGACY_OFFLINE_REMOTE' intact" >&2
                exit 1
            fi
        done

        remaining_refs="$(query_all_legacy_refs)"
        if [[ -n "$remaining_refs" ]]; then
            log "ERROR: refs still bound to '$LEGACY_OFFLINE_REMOTE' after migration: $remaining_refs" >&2
            exit 1
        fi
    fi

    # Omit --force so Flatpak itself refuses deletion if any hidden ref still depends on it.
    if ! flatpak --installation="$INSTALLATION" remote-delete "$LEGACY_OFFLINE_REMOTE"; then
        log "ERROR: failed to remove stale '$LEGACY_OFFLINE_REMOTE' remote" >&2
        exit 1
    fi
    remotes="$(query_remotes)"
    if remote_in_list "$remotes" "$LEGACY_OFFLINE_REMOTE"; then
        log "ERROR: '$LEGACY_OFFLINE_REMOTE' remote still present after remote-delete" >&2
        exit 1
    fi
    log "removed stale '$LEGACY_OFFLINE_REMOTE' remote (online Flathub only)"
fi

if (( flathub_ready == 1 )); then
    : > "$STAMP"
    log "flathub remote verified on '$INSTALLATION' installation -- done"
    exit 0
fi

log "giving up for this boot -- no flathub remote yet; will retry on the next boot"
exit 0
