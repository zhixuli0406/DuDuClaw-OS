#!/usr/bin/env bash
# DuDuClaw OS factory reset, root side (rootless gateway, 2026-10-15).
#
# Contract (shared with duduclaw-sysd's FactoryReset verb, which writes the
# marker and reboots):
#   marker   /data/system/factory-reset.pending, exactly one line,
#            `clear_network=0` or `clear_network=1` (one trailing newline
#            allowed, nothing else)
#   when     at boot, before duduclaw-firstboot-provision, duduclaw-home-owner,
#            duduclaw-data-migrate, duduclaw-podman, the gateway and the kiosk
#            (see duduclaw-factory-reset.service)
#   actions  1. empty /data/duduclaw and /data/duduclaw-kiosk (the
#               directories stay, their contents go)
#            2. remove /data/system/containers/duduclaw (rootless image and
#               container store; files there belong to subordinate uids)
#            3. clear_network=1: empty /data/system/iwd (saved Wi-Fi
#               networks and passphrases)
#            3b. empty /data/system/windows-vm (Windows RemoteApp registry,
#               owned by the gateway) and remove /data/system/legacy (root
#               files the rootless migration parked there)
#            3c. remove /data/system/dropbear (the SSH host key, so the
#               next owner's maintenance windows show a new fingerprint) and
#               the maintenance SSH audit log /data/system/maint-ssh-audit.log
#               with its rotated copies .1 to .5 and its .lock file (a new
#               owner does not inherit the previous owner's login records),
#               and /data/system/maint-ssh (duduclaw-sysd's persistent window
#               state, journal cursor and pending audit records)
#            3d. empty /data/system/spawnd (employee registry and allocations)
#            4. remove /data/system/machine-id, so the next boot gets a new
#               machine identity, as it did when machine-id still lived in
#               the gateway home (moved out on 2026-10-15)
#            5. re-enable duduclaw-firstboot-provision.service
#            6. probe /data backing device fail-closed; on LUKS2, persist a
#               non-sensitive /boot/duduclaw-factory-reset.in-progress sentinel
#               before cryptsetup luksErase, erase all keyslots and signatures,
#               reinitialize duduclaw-new ext4, and clear the sentinel and
#               marker only after every step succeeds (if interrupted after
#               luksErase, reboot resumes automatically via --resume)
#   trust    only root may write the marker: it, /data/system and /data
#            must be owned by root and not group- or world-writable (the
#            tmpfiles lines create /data/system 0755 root:root). A marker
#            that fails this check is treated like a malformed one. This
#            keeps uid 1000 (any AI employee) from requesting a wipe by
#            itself; the request has to come through duduclaw-sysd.
#   failure  a malformed or untrusted marker (missing line, extra content,
#            not a regular file, too large, wrong owner or mode) wipes
#            nothing and the marker stays, so the
#            device keeps working on its current data and the failure is in
#            the journal. A wipe that fails part-way also keeps the marker,
#            so the next boot tries again. Either way the unit exits non-zero.
#
# Why this runs at boot and not inside the gateway: the gateway runs as uid
# 1000 and cannot remove the subuid-owned container store or root-owned
# state, and a wipe while the gateway and its containers are running would
# race their writes. At this point in boot no uid-1000 or kiosk process
# exists yet.
#
# Symlinks are never followed:
#   - every target directory must itself be a real directory, not a symlink
#     (refused otherwise);
#   - nothing may be mounted at or below a target (refused otherwise), which
#     is what `rm --one-file-system` would protect; busybox rm (this
#     image's rm, VIRTUAL-RUNTIME_base-utils=busybox) has no such flag;
#   - contents are enumerated with a bash glob (dotglob, nullglob), which
#     lists directory entries without resolving them, then removed with
#     `rm -rf -- <entry>`. Both busybox and GNU rm unlink a symlink entry
#     itself and never descend through a symlink while recursing. A bash
#     glob also keeps a name containing a newline as one word, unlike
#     parsing `find` output (busybox find has no -delete or -print0 users
#     here).
set -uo pipefail
shopt -s dotglob nullglob

MARKER=/data/system/factory-reset.pending
MAX_MARKER_BYTES=64
DATA_PARTUUID="@DUDUCLAW_AB_DATA_PARTUUID@"
DATA_DEV="${DUDUCLAW_FACTORY_RESET_DATA_DEV:-/dev/disk/by-partuuid/${DATA_PARTUUID}}"
RESET_SENTINEL="${DUDUCLAW_FACTORY_RESET_SENTINEL:-/boot/duduclaw-factory-reset.in-progress}"
RESET_SENTINEL_CONTENT="state=luks-erase-in-progress"
RESET_SENTINEL_TMP=""

log() { echo "duduclaw-factory-reset: $*" >&2; }

cleanup_reset_temps() {
    if [[ -n "$RESET_SENTINEL_TMP" && ! -L "$RESET_SENTINEL_TMP" ]]; then
        rm -f -- "$RESET_SENTINEL_TMP" 2>/dev/null || true
    fi
}
trap cleanup_reset_temps EXIT
trap 'exit 1' HUP INT TERM

# mounted_at_or_below DIR -> 0 if anything is mounted at DIR or beneath it.
# Mount points in /proc/self/mountinfo (field 5) escape spaces as \040; the
# targets here have no spaces, and a prefix match on the escaped form is
# still correct for them.
mounted_at_or_below() {
    local dir=$1 mp
    while read -r _ _ _ _ mp _; do
        if [[ $mp == "$dir" || $mp == "$dir"/* ]]; then
            return 0
        fi
    done < /proc/self/mountinfo
    return 1
}

# check_target DIR -> 0 if DIR may be operated on (absent counts as "nothing
# to do", reported through the return code 2).
check_target() {
    local dir=$1
    if [[ -L $dir ]]; then
        log "refusing: $dir is a symlink"
        return 1
    fi
    if [[ ! -e $dir ]]; then
        log "$dir does not exist, nothing to remove"
        return 2
    fi
    if [[ ! -d $dir ]]; then
        log "refusing: $dir is not a directory"
        return 1
    fi
    if mounted_at_or_below "$dir"; then
        log "refusing: something is mounted at or below $dir"
        return 1
    fi
    return 0
}

# wipe_contents DIR: remove everything inside DIR, keep DIR itself.
wipe_contents() {
    local dir=$1 entry rc=0 left
    check_target "$dir"
    case $? in
        0) ;;
        2) return 0 ;;
        *) return 1 ;;
    esac
    for entry in "$dir"/*; do
        if ! rm -rf -- "$entry"; then
            log "failed to remove $entry"
            rc=1
        fi
    done
    left=("$dir"/*)
    if (( ${#left[@]} != 0 )); then
        log "$dir still has ${#left[@]} entries after the wipe"
        rc=1
    fi
    (( rc == 0 )) && log "emptied $dir"
    return "$rc"
}

# remove_tree DIR: remove DIR and everything inside it.
remove_tree() {
    local dir=$1
    check_target "$dir"
    case $? in
        0) ;;
        2) return 0 ;;
        *) return 1 ;;
    esac
    if rm -rf -- "$dir" && [[ ! -e $dir && ! -L $dir ]]; then
        log "removed $dir"
        return 0
    fi
    log "failed to remove $dir"
    return 1
}

# remove_file FILE: remove a single file; refuse a symlink (it is removed by
# nothing and reported) and anything that is not a regular file.
remove_file() {
    local f=$1
    if [[ -L $f ]]; then
        log "refusing: $f is a symlink"
        return 1
    fi
    if [[ ! -e $f ]]; then
        return 0
    fi
    if [[ ! -f $f ]]; then
        log "refusing: $f is not a regular file"
        return 1
    fi
    if rm -f -- "$f" && [[ ! -e $f ]]; then
        log "removed $f"
        return 0
    fi
    log "failed to remove $f"
    return 1
}

# secure_wipe_file FILE: overwrite sensitive key material before unlinking.
secure_wipe_file() {
    local f=$1 size
    if [[ -L $f ]]; then
        log "refusing: $f is a symlink"
        return 1
    fi
    if [[ ! -e $f ]]; then
        return 0
    fi
    if [[ ! -f $f ]]; then
        log "refusing: $f is not a regular file"
        return 1
    fi
    if command -v shred >/dev/null 2>&1; then
        if shred -u -z -n 3 -- "$f" && [[ ! -e $f && ! -L $f ]]; then
            log "securely shredded $f"
            return 0
        fi
        log "failed to shred $f"
        return 1
    fi
    size=$(stat -c %s -- "$f" 2>/dev/null) || size=0
    if [[ $size =~ ^[0-9]+$ && $size -gt 0 ]]; then
        dd if=/dev/urandom of="$f" bs=1 count="$size" conv=notrunc 2>/dev/null || true
        dd if=/dev/zero of="$f" bs=1 count="$size" conv=notrunc 2>/dev/null || true
        sync || true
    fi
    if rm -f -- "$f" && [[ ! -e $f && ! -L $f ]]; then
        log "securely wiped $f"
        return 0
    fi
    log "failed to wipe $f"
    return 1
}

# probe_data_backing: determine whether /data is backed by LUKS2 or plain ext4.
# Fails closed (returns non-zero) on any probe ambiguity or tool failure so
# factory reset never reports success without verifying the backing store.
DATA_MODE=""
LUKS_BACKING=""
LUKS_MAPPER=""
probe_data_backing() {
    local data_source mapper_name backing backing_type source_type
    DATA_MODE=""
    LUKS_BACKING=""
    LUKS_MAPPER=""

    data_source="$(findmnt -n -o SOURCE --mountpoint /data 2>/dev/null)" || data_source=""
    if [[ -z $data_source ]]; then
        log "refusing: cannot determine mount source for /data; marker kept"
        return 1
    fi

    if [[ $data_source == /dev/mapper/* ]]; then
        mapper_name="${data_source#/dev/mapper/}"
        backing="$(lsblk -srnpo NAME,TYPE "$data_source" 2>/dev/null | awk '$2 == "part" {print $1; exit}')"
        if [[ -z $backing ]] && command -v cryptsetup >/dev/null 2>&1; then
            backing="$(cryptsetup status "$mapper_name" 2>/dev/null | awk '$1 == "device:" {print $2; exit}')"
        fi
        if [[ -z $backing || ( ! -b $backing && ! -f $backing ) ]]; then
            log "refusing: cannot resolve LUKS2 backing device for $data_source; marker kept"
            return 1
        fi
        backing_type="$(blkid -p -o value -s TYPE "$backing" 2>/dev/null || true)"
        if [[ $backing_type != crypto_LUKS ]]; then
            log "refusing: backing device $backing for $data_source is not crypto_LUKS (got: ${backing_type:-unknown}); marker kept"
            return 1
        fi
        DATA_MODE=luks
        LUKS_BACKING=$backing
        LUKS_MAPPER=$mapper_name
        return 0
    fi

    source_type="$(blkid -p -o value -s TYPE "$data_source" 2>/dev/null || true)"
    if [[ $source_type != ext4 ]]; then
        log "refusing: unexpected /data filesystem type '${source_type:-unknown}' on $data_source; marker kept"
        return 1
    fi
    DATA_MODE=plain
    return 0
}

# write_reset_sentinel: persist a non-sensitive in-progress sentinel outside
# /data (ESP /boot by default) BEFORE running cryptsetup luksErase so a power
# cut or failure during wipefs/mkfs.ext4 can resume automatically on reboot.
write_reset_sentinel() {
    local sentinel_dir raw_check
    if [[ -L $RESET_SENTINEL ]]; then
        log "refusing: sentinel $RESET_SENTINEL is a symlink"
        return 1
    fi
    if [[ $RESET_SENTINEL == /data || $RESET_SENTINEL == /data/* ]]; then
        log "refusing: sentinel $RESET_SENTINEL must reside outside /data"
        return 1
    fi
    sentinel_dir="$(dirname -- "$RESET_SENTINEL")"
    if [[ -L $sentinel_dir || ! -d $sentinel_dir ]]; then
        log "refusing: sentinel directory $sentinel_dir is unavailable"
        return 1
    fi
    RESET_SENTINEL_TMP="${sentinel_dir}/.factory-reset-sentinel.tmp.$$"
    if [[ -L $RESET_SENTINEL_TMP ]]; then
        log "refusing: sentinel temp path $RESET_SENTINEL_TMP is a symlink"
        RESET_SENTINEL_TMP=""
        return 1
    fi
    printf '%s\n' "$RESET_SENTINEL_CONTENT" > "$RESET_SENTINEL_TMP" || {
        log "failed to write sentinel temp file $RESET_SENTINEL_TMP"
        return 1
    }
    chmod 0600 "$RESET_SENTINEL_TMP" 2>/dev/null || true
    sync || true
    mv -f -- "$RESET_SENTINEL_TMP" "$RESET_SENTINEL" || {
        log "failed to publish reset sentinel $RESET_SENTINEL"
        return 1
    }
    RESET_SENTINEL_TMP=""
    sync || true
    raw_check="$(cat -- "$RESET_SENTINEL" 2>/dev/null || true)"
    if [[ ! -f $RESET_SENTINEL || -L $RESET_SENTINEL || $raw_check != "$RESET_SENTINEL_CONTENT" ]]; then
        log "reset sentinel read-back verification failed at $RESET_SENTINEL"
        return 1
    fi
    log "persisted factory-reset in-progress sentinel at $RESET_SENTINEL"
    return 0
}

valid_reset_sentinel() {
    local size raw
    if [[ -L $RESET_SENTINEL || ! -f $RESET_SENTINEL ]]; then
        log "refusing: sentinel $RESET_SENTINEL is not a regular file"
        return 1
    fi
    size=$(stat -c %s -- "$RESET_SENTINEL" 2>/dev/null) || size=-1
    if (( size < 0 || size > MAX_MARKER_BYTES )); then
        log "refusing: sentinel $RESET_SENTINEL has unexpected size ($size bytes)"
        return 1
    fi
    raw=$(cat -- "$RESET_SENTINEL" && printf x) || {
        log "refusing: cannot read sentinel $RESET_SENTINEL"
        return 1
    }
    raw=${raw%x}
    case $raw in
        "$RESET_SENTINEL_CONTENT" | "${RESET_SENTINEL_CONTENT}"$'\n') return 0 ;;
        *)
            log "refusing: sentinel $RESET_SENTINEL has malformed content"
            return 1
            ;;
    esac
}

clear_reset_sentinel() {
    if [[ ! -e $RESET_SENTINEL && ! -L $RESET_SENTINEL ]]; then
        return 0
    fi
    if [[ -L $RESET_SENTINEL ]]; then
        log "refusing to remove symlink sentinel $RESET_SENTINEL"
        return 1
    fi
    if ! rm -f -- "$RESET_SENTINEL" || [[ -e $RESET_SENTINEL || -L $RESET_SENTINEL ]]; then
        log "failed to remove reset sentinel $RESET_SENTINEL"
        return 1
    fi
    sync || true
    log "cleared factory-reset in-progress sentinel $RESET_SENTINEL"
    return 0
}

# resolve_resume_data_device: locate the fixed /data GPT partition during
# --resume without ever trusting a device path from the unencrypted ESP.
resolve_resume_data_device() {
    if [[ -b $DATA_DEV || -f $DATA_DEV ]]; then
        printf '%s\n' "$DATA_DEV"
        return 0
    fi
    if [[ -z "${DUDUCLAW_FACTORY_RESET_DATA_DEV:-}" && -b /dev/disk/by-partlabel/duduclaw-data ]]; then
        printf '%s\n' /dev/disk/by-partlabel/duduclaw-data
        return 0
    fi
    log "cannot locate /data partition for factory-reset resume ($DATA_DEV)"
    return 1
}

# luks_keyslot_state BACKING_DEV:
#   echoes "active" if any LUKS2/LUKS1 keyslot is active,
#   echoes "empty"  ONLY when cryptsetup luksDump succeeds, parses a valid
#                   LUKS2/LUKS1 header, and confirms ZERO active keyslots,
#   echoes "error"  on any cryptsetup luksDump failure or unrecognized format.
luks_keyslot_state() {
    local backing_dev=$1 dump
    dump="$(LC_ALL=C cryptsetup luksDump "$backing_dev" 2>/dev/null)" || {
        printf 'error\n'
        return 0
    }
    if grep -Eq '^Keyslots:[[:space:]]*$' <<< "$dump"; then
        if awk '
            /^Keyslots:[[:space:]]*$/ { in_ks = 1; next }
            in_ks && /^[A-Za-z]/ { in_ks = 0 }
            in_ks && /^[[:space:]]+[0-9]+:[[:space:]]+/ { found = 1; exit 0 }
            END { exit(found ? 0 : 1) }
        ' <<< "$dump"; then
            printf 'active\n'
        else
            printf 'empty\n'
        fi
        return 0
    fi
    if grep -Eq '^Key Slot [0-9]+:' <<< "$dump"; then
        if grep -Eq '^Key Slot [0-9]+:[[:space:]]+ENABLED' <<< "$dump"; then
            printf 'active\n'
        else
            printf 'empty\n'
        fi
        return 0
    fi
    printf 'error\n'
}

# has_luks_magic BACKING_DEV:
#   returns 0 if primary LUKS magic (LUKS\xba\xbe) or LUKS2 secondary header
#             magic (SKUL\xba\xbe) is detected at offset 0 or any standard
#             LUKS2 secondary header offset;
#   returns 1 ONLY when every offset is read cleanly (exact 6 bytes / 12 hex
#             chars) and contains no LUKS/SKUL magic;
#   returns 2 on any unreadable device, od read error, or short read (callers
#             must fail closed on return code 2).
has_luks_magic() {
    local dev=$1 off hex
    [[ -r $dev ]] || return 2
    for off in 0 16384 32768 65536 131072 262144 524288 1048576 2097152 4194304; do
        hex="$(od -An -tx1 -j "$off" -N 6 "$dev" 2>/dev/null | tr -d ' \n' | tr 'A-F' 'a-f')" || return 2
        [[ $hex =~ ^[0-9a-f]{12}$ ]] || return 2
        case "$hex" in
            4c554b53babe|534b554cbabe) return 0 ;;
        esac
    done
    return 1
}

# wipe_luks_and_reinit_factory_ext4 BACKING_DEV: idempotently finish LUKS2
# keyslot erasure (if LUKS header is still present), wipe all signatures,
# verify no LUKS2 header remains, and initialize a pristine duduclaw-new ext4.
wipe_luks_and_reinit_factory_ext4() {
    local backing_dev=$1 tool cur_type post_type
    for tool in cryptsetup wipefs mkfs.ext4 blkid; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            log "missing required tool for LUKS2 erasure: $tool"
            return 1
        fi
    done

    cur_type="$(blkid -p -o value -s TYPE "$backing_dev" 2>/dev/null || true)"
    if [[ $cur_type == crypto_LUKS ]] || cryptsetup isLuks "$backing_dev" 2>/dev/null; then
        cryptsetup luksErase --batch-mode "$backing_dev" || { log "cryptsetup luksErase failed on $backing_dev"; return 1; }
    fi
    wipefs --all --force "$backing_dev" || { log "wipefs failed on $backing_dev"; return 1; }
    if cryptsetup isLuks "$backing_dev" 2>/dev/null; then
        log "LUKS2 header still detected on $backing_dev after luksErase/wipefs"
        return 1
    fi
    post_type="$(blkid -p -o value -s TYPE "$backing_dev" 2>/dev/null || true)"
    if [[ $post_type == crypto_LUKS ]]; then
        log "blkid still reports crypto_LUKS on $backing_dev after wipefs"
        return 1
    fi
    mkfs.ext4 -F -L duduclaw-new "$backing_dev" || { log "mkfs.ext4 factory reinit failed on $backing_dev"; return 1; }
    sync
    log "LUKS2 keyslots erased and factory duduclaw-new ext4 initialized on $backing_dev"
    return 0
}

# erase_and_reinit_luks_volume BACKING_DEV MAPPER_NAME: unmount /data and its
# early bind mounts, close the LUKS2 mapper, persist an out-of-/data sentinel
# before luksErase, cryptographically erase all LUKS2 keyslots and signatures,
# recreate pristine factory ext4 (duduclaw-new), and clear the sentinel last.
erase_and_reinit_luks_volume() {
    local backing_dev=$1 mapper_name=$2 mp tool
    for tool in cryptsetup wipefs mkfs.ext4 blkid; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            log "missing required tool for LUKS2 erasure: $tool"
            return 1
        fi
    done

    log "erasing LUKS2 volume on $backing_dev (mapper $mapper_name)"
    if command -v systemctl >/dev/null 2>&1; then
        systemctl stop systemd-journald.socket systemd-journald.service 2>/dev/null || true
    fi
    for mp in /var/lib/duduclaw-spawnd /var/lib/iwd /var/lib/waydroid /var/lib/systemd/timesync /var/log; do
        if mounted_at_or_below "$mp"; then
            umount "$mp" || { log "failed to unmount bind mount $mp"; return 1; }
        fi
    done
    if mounted_at_or_below /data; then
        umount /data || { log "failed to unmount /data before LUKS2 erasure"; return 1; }
    fi
    cryptsetup close "$mapper_name" || { log "failed to close LUKS mapper $mapper_name"; return 1; }
    write_reset_sentinel || { log "aborting before luksErase because reset sentinel could not be persisted"; return 1; }
    wipe_luks_and_reinit_factory_ext4 "$backing_dev" || return 1
    clear_reset_sentinel || return 1
    return 0
}

resume_interrupted_luks_reset() {
    local backing_dev mp cur_type cur_label sentinel_dir stale
    local is_luks_rc=0 ks_state blkid_out="" blkid_rc=0 magic_rc=0
    if [[ ! -e $RESET_SENTINEL && ! -L $RESET_SENTINEL ]]; then
        log "no $RESET_SENTINEL, nothing to resume"
        return 0
    fi
    sentinel_dir="$(dirname -- "$RESET_SENTINEL")"
    if [[ -d $sentinel_dir && ! -L $sentinel_dir ]]; then
        for stale in "$sentinel_dir"/.factory-reset-sentinel.tmp.*; do
            [[ -f $stale && ! -L $stale ]] && rm -f -- "$stale" || true
        done
    fi
    if ! valid_reset_sentinel; then
        if [[ -f $RESET_SENTINEL && ! -L $RESET_SENTINEL ]]; then
            clear_reset_sentinel || true
        fi
        return 1
    fi
    backing_dev="$(resolve_resume_data_device)" || return 1

    for tool in cryptsetup blkid; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            log "refusing resume: required probe tool missing: $tool"
            return 1
        fi
    done

    # Never allow an unauthenticated FAT32 ESP sentinel alone to authorize
    # erasing a live /data volume, and NEVER treat probe errors or ambiguous
    # blkid results as "unformatted". Permit resume ONLY when one of two
    # explicit post-erase states is proven:
    #   (a) cryptsetup isLuks == 0 AND luksDump proves 0 active keyslots; OR
    #   (b) blkid -p explicitly exits 2 (no signatures) AND no LUKS/SKUL magic.
    cryptsetup isLuks "$backing_dev" 2>/dev/null || is_luks_rc=$?
    if (( is_luks_rc == 0 )); then
        ks_state="$(luks_keyslot_state "$backing_dev")"
        case "$ks_state" in
            empty)
                log "confirmed $backing_dev has zero active LUKS keyslots (post-luksErase shell); resuming reinit"
                ;;
            active)
                log "refusing resume: $backing_dev still has active LUKS keyslot(s); removing forged/stale sentinel $RESET_SENTINEL"
                clear_reset_sentinel || true
                return 1
                ;;
            *)
                log "refusing resume: cryptsetup luksDump on $backing_dev was unreadable or ambiguous; failing closed"
                return 1
                ;;
        esac
    else
        blkid_out="$(blkid -p -o export "$backing_dev" 2>/dev/null)" || blkid_rc=$?
        if (( blkid_rc == 2 )) && [[ -z $blkid_out ]]; then
            magic_rc=0
            has_luks_magic "$backing_dev" || magic_rc=$?
            if (( magic_rc == 0 )); then
                log "refusing resume: $backing_dev still contains LUKS/SKUL magic despite blkid exit 2; failing closed"
                return 1
            elif (( magic_rc != 1 )); then
                log "refusing resume: LUKS/SKUL header probe failed or short-read on $backing_dev (rc=$magic_rc); failing closed"
                return 1
            fi
            log "confirmed $backing_dev has no filesystem signatures (blkid exit 2) and no LUKS/SKUL magic; resuming factory ext4 reinit"
        elif (( blkid_rc == 0 )); then
            cur_type="$(sed -n 's/^TYPE=//p' <<< "$blkid_out" | head -n 1)"
            cur_label="$(sed -n 's/^LABEL=//p' <<< "$blkid_out" | head -n 1)"
            if [[ $cur_type == ext4 && $cur_label == duduclaw-new ]]; then
                magic_rc=0
                has_luks_magic "$backing_dev" || magic_rc=$?
                if (( magic_rc == 1 )); then
                    log "$backing_dev is already initialized as duduclaw-new ext4; clearing leftover sentinel $RESET_SENTINEL"
                    clear_reset_sentinel || return 1
                    return 0
                fi
                log "refusing resume: LUKS/SKUL verification on duduclaw-new partition $backing_dev failed (rc=$magic_rc); failing closed"
                return 1
            fi
            if [[ -n $cur_type && $cur_type != crypto_LUKS ]]; then
                log "refusing resume: $backing_dev contains intact filesystem ($cur_type, label=${cur_label:-none}); removing forged/stale sentinel $RESET_SENTINEL"
                clear_reset_sentinel || true
                return 1
            fi
            log "refusing resume: blkid -p returned unexpected/ambiguous metadata on $backing_dev (type=${cur_type:-none}); failing closed"
            return 1
        else
            log "refusing resume: blkid -p probe on $backing_dev returned error/ambivalent exit code $blkid_rc; failing closed"
            return 1
        fi
    fi

    for mp in /var/lib/duduclaw-spawnd /var/lib/iwd /var/lib/waydroid /var/lib/systemd/timesync /var/log /data; do
        if mounted_at_or_below "$mp"; then
            umount "$mp" || { log "failed to unmount $mp during reset resume"; return 1; }
        fi
    done
    if [[ -e /dev/mapper/duduclaw-data ]] && command -v cryptsetup >/dev/null 2>&1; then
        cryptsetup close duduclaw-data || { log "failed to close duduclaw-data mapper during reset resume"; return 1; }
    fi
    wipe_luks_and_reinit_factory_ext4 "$backing_dev" || return 1
    clear_reset_sentinel || return 1
    log "resumed factory reset complete (factory duduclaw-new ext4 initialized)"
    if [[ "${DUDUCLAW_FACTORY_RESET_NO_REBOOT:-0}" != 1 ]] && command -v systemctl >/dev/null 2>&1; then
        systemctl reboot --no-block || true
    fi
    return 0
}

# --- 0. explicit --resume mode for post-luksErase crash recovery ----------
if [[ "${1:-}" == "--resume" ]]; then
    resume_interrupted_luks_reset
    exit $?
fi

# --- 1. read and validate the marker -------------------------------------
if [[ ! -e $MARKER && ! -L $MARKER ]]; then
    log "no $MARKER, nothing to do"
    exit 0
fi
if [[ -L $MARKER || ! -f $MARKER ]]; then
    log "refusing: $MARKER is not a regular file; nothing wiped, marker kept"
    exit 1
fi
# root_only PATH -> 0 if PATH is owned by uid 0 and has no group/other
# write bit. `stat -c '%u %a'` works with busybox and GNU stat alike.
root_only() {
    local owner mode
    read -r owner mode < <(stat -c '%u %a' "$1" 2>/dev/null) || return 1
    [[ $owner == 0 && $mode =~ ^[0-7]+$ ]] || return 1
    (( (8#$mode & 8#022) == 0 ))
}
for p in /data /data/system "$MARKER"; do
    if [[ -L $p ]] || ! root_only "$p"; then
        log "refusing: $p must be owned by root and not group/world-writable; nothing wiped, marker kept"
        exit 1
    fi
done
size=$(stat -c %s "$MARKER" 2>/dev/null) || size=-1
if (( size < 0 || size > MAX_MARKER_BYTES )); then
    log "refusing: $MARKER has unexpected size ($size bytes); nothing wiped, marker kept"
    exit 1
fi
# Read raw bytes; the trailing `x` keeps command substitution from
# stripping newlines, so "clear_network=1\n\n" is rejected, not accepted.
raw=$(cat -- "$MARKER" && printf x) || {
    log "refusing: cannot read $MARKER; nothing wiped, marker kept"
    exit 1
}
raw=${raw%x}
case $raw in
    "clear_network=0" | $'clear_network=0\n') clear_network=0 ;;
    "clear_network=1" | $'clear_network=1\n') clear_network=1 ;;
    *)
        log "refusing: $MARKER is malformed (expected one line clear_network=0 or clear_network=1); nothing wiped, marker kept"
        exit 1
        ;;
esac
log "factory reset requested (clear_network=$clear_network)"

# --- 2. wipe ---------------------------------------------------------------
failed=0
wipe_contents /data/duduclaw || failed=1
wipe_contents /data/duduclaw-kiosk || failed=1
remove_tree /data/system/containers/duduclaw || failed=1
if (( clear_network == 1 )); then
    wipe_contents /data/system/iwd || failed=1
else
    log "clear_network=0: keeping saved networks in /data/system/iwd"
fi
wipe_contents /data/system/windows-vm || failed=1
wipe_contents /data/system/spawnd || failed=1
remove_tree /data/system/legacy || failed=1
remove_tree /data/maintenance-ssh || failed=1
remove_tree /data/system/dropbear || failed=1
remove_tree /data/system/maint-ssh || failed=1
for f in /data/system/maint-ssh-audit.log /data/system/maint-ssh-audit.log.{1..5} /data/system/maint-ssh-audit.log.lock; do
    remove_file "$f" || failed=1
done
secure_wipe_file /data/system/recovery-key.pending || failed=1
for f in /data/system/.recovery-key.*; do
    secure_wipe_file "$f" || failed=1
done
for f in /data/system/.recovery-key-meta.* /data/system/.recovery-key-consumed.*; do
    remove_file "$f" || failed=1
done
remove_file /data/system/recovery-key.meta || failed=1
remove_file /data/system/recovery-key.consumed || failed=1
remove_file /data/system/tpm-status.json || failed=1
remove_file /data/system/tpm-hardware-boundary.json || failed=1
if [[ -L /data/system/machine-id ]]; then
    log "refusing: /data/system/machine-id is a symlink"
    failed=1
elif ! rm -f -- /data/system/machine-id; then
    log "failed to remove /data/system/machine-id"
    failed=1
fi

if (( failed != 0 )); then
    log "wipe incomplete; marker kept so the next boot retries"
    exit 1
fi

# --- 3. first-boot provisioning runs again ----------------------------------
# It runs on this very boot anyway: the gateway Requires= it (10-data.conf),
# this unit is ordered before it, and its ConditionPathExists=!.provisioned
# is true now that the home is empty. Enabling it again covers the next
# boots on a writable root, where its own ExecStartPost disabled it. On the
# read-only-root edition the enablement symlink is part of the image and
# was never removed, and `systemctl enable` cannot write /etc; that case is
# reported, not treated as a failure.
if systemctl is-enabled --quiet duduclaw-firstboot-provision.service; then
    log "duduclaw-firstboot-provision.service is already enabled"
elif systemctl enable duduclaw-firstboot-provision.service; then
    log "re-enabled duduclaw-firstboot-provision.service"
else
    log "could not re-enable duduclaw-firstboot-provision.service (read-only /etc?); it still runs this boot through the gateway's Requires="
fi

# --- 4. LUKS2 probe, cryptographic erasure and marker removal ---------------
# Probe and erase LUKS2 BEFORE removing the marker so any probe, unmount,
# luksErase, wipefs or reinit failure aborts non-zero and leaves the marker
# intact for retry on the next boot.
if ! probe_data_backing; then
    log "backing device probe failed; marker kept so the next boot retries"
    exit 1
fi

if [[ $DATA_MODE == luks ]]; then
    if ! erase_and_reinit_luks_volume "$LUKS_BACKING" "$LUKS_MAPPER"; then
        log "LUKS2 cryptographic erasure failed on $LUKS_BACKING; marker kept"
        exit 1
    fi
    # On real hardware /data is now unmounted and its partition was wiped and
    # reformatted as duduclaw-new, so $MARKER no longer exists. Remove it if it
    # still exists in a non-mounting sandbox after LUKS2 erasure succeeded.
    if [[ -e $MARKER || -L $MARKER ]]; then
        if ! rm -f -- "$MARKER"; then
            log "LUKS2 erased but could not delete $MARKER"
            exit 1
        fi
    fi
    sync
    log "factory reset complete (LUKS2 keyslots erased; rebooting to re-enroll fresh volume)"
    if [[ "${DUDUCLAW_FACTORY_RESET_NO_REBOOT:-0}" != 1 ]] && command -v systemctl >/dev/null 2>&1; then
        systemctl reboot --no-block || true
    fi
    exit 0
fi

if ! rm -f -- "$MARKER"; then
    log "wipe done but could not delete $MARKER; the next boot will wipe again"
    exit 1
fi
sync

log "factory reset complete"
exit 0
