#!/usr/bin/env bash
# Convert only a pristine factory /data, or unlock the existing LUKS volume.
set -euo pipefail
umask 077

DATA_PARTUUID="@DUDUCLAW_AB_DATA_PARTUUID@"
DATA_DEV="/dev/disk/by-partuuid/${DATA_PARTUUID}"
MAPPER_NAME=duduclaw-data
MAPPER_DEV="/dev/mapper/$MAPPER_NAME"
PUBLIC_KEY=/run/systemd/tpm2-pcr-public-key.pem
SIGNATURE=/run/systemd/tpm2-pcr-signature.json
HANDOFF=/run/duduclaw-data-handoff
STATUS_FILE=/run/duduclaw-tpm-status.json
# TCG TPM 2.0 Owner-defined NV handle range: 0x01800000-0x01BFFFFF.
TPM_SEAL_NV_INDEX="${DUDUCLAW_TPM_SEAL_NV_INDEX:-0x018DC001}"
TPM_SEAL_TOKEN="duduclaw-luks2-sealed"
EFI_SEAL_VAR="${DUDUCLAW_EFI_SEAL_VAR:-/sys/firmware/efi/efivars/DuDuClawLuksSealed-d0d0c1a0-7f01-4a5b-9c2d-e1f000000001}"
RECOVERY_KEY_DIR="${DUDUCLAW_RECOVERY_KEY_DIR:-/data/system}"
RECOVERY_KEY_MAX_AGE_SECS="${DUDUCLAW_RECOVERY_KEY_MAX_AGE_SECS:-86400}"
RECOVERY_KEY_MAX_BOOTS="${DUDUCLAW_RECOVERY_KEY_MAX_BOOTS:-3}"
HANDOFF_FILES=(
    duduclaw-kiosk/shell/oobe_state.json
    duduclaw/pending-account.json
    duduclaw/pending-network.json
)

write_status() {
    # Mode and detail are fixed identifiers, never external error text.
    [[ "$1" =~ ^[a-z0-9-]+$ && "$2" =~ ^[a-z0-9-]+$ ]] || return 1
    local status_tmp=""
    trap 'if [[ -n "${status_tmp:-}" ]]; then rm -f -- "$status_tmp"; fi' RETURN
    status_tmp="$(mktemp "${STATUS_FILE}.XXXXXX")" || return 1
    printf '{"tpm_present":%s,"mode":"%s","detail":"%s"}\n' "$tpm_present" "$1" "$2" \
        > "$status_tmp"
    chmod 0644 "$status_tmp"
    mv -f -- "$status_tmp" "$STATUS_FILE"
    status_tmp=""
}

fail() {
    echo "duduclaw-data-open: $2" >&2
    write_status "$1" "$2"
    exit 1
}

secure_wipe_file() {
    local target="$1" size
    if [[ -L "$target" ]]; then
        echo "duduclaw-data-open: refusing to wipe symlink: $target" >&2
        return 1
    fi
    if [[ ! -e "$target" ]]; then
        return 0
    fi
    if [[ ! -f "$target" ]]; then
        echo "duduclaw-data-open: refusing to wipe non-regular file: $target" >&2
        return 1
    fi
    if command -v shred >/dev/null 2>&1; then
        shred -u -z -n 3 -- "$target" || return 1
    else
        size="$(stat -c %s -- "$target" 2>/dev/null || wc -c < "$target")"
        if [[ "$size" =~ ^[0-9]+$ && "$size" -gt 0 ]]; then
            dd if=/dev/urandom of="$target" bs=1 count="$size" conv=notrunc 2>/dev/null || true
            dd if=/dev/zero of="$target" bs=1 count="$size" conv=notrunc 2>/dev/null || true
            sync || true
        fi
        rm -f -- "$target" || return 1
    fi
    [[ ! -e "$target" && ! -L "$target" ]]
}

tpm_nv_index_defined() {
    [[ "${tpm_present:-false}" == true ]] || return 1
    command -v tpm2_nvreadpublic >/dev/null 2>&1 || return 1
    tpm2_nvreadpublic "$TPM_SEAL_NV_INDEX" >/dev/null 2>&1
}

tpm_nv_seal_verified() {
    # The NV index is defined with ownerread|ownerwrite, so owner hierarchy
    # (-C o) is required for tpm2_nvread.
    tpm_nv_index_defined || return 1
    command -v tpm2_nvread >/dev/null 2>&1 || return 1
    tpm2_nvread -C o "$TPM_SEAL_NV_INDEX" 2>/dev/null | LC_ALL=C grep -aFq "$TPM_SEAL_TOKEN"
}

tpm_nv_seal_present() {
    # Only treat TPM NV as sealed when the dedicated anti-downgrade NV index
    # is defined (proving LUKS2 was previously sealed on this machine). Once
    # defined, verify via ownerread (-C o) and fail closed on any read error or
    # content tampering so downgrade to plaintext cannot slip through.
    tpm_nv_index_defined || return 1
    if tpm_nv_seal_verified; then
        return 0
    fi
    return 0
}

efi_seal_present() {
    [[ -f "$EFI_SEAL_VAR" && ! -L "$EFI_SEAL_VAR" && -s "$EFI_SEAL_VAR" ]] || return 1
    LC_ALL=C grep -aFq "$TPM_SEAL_TOKEN" "$EFI_SEAL_VAR"
}

luks_policy_sealed() {
    tpm_nv_seal_present || efi_seal_present
}

record_luks_seal_marker() {
    local nv_attempted=false nv_ok=false efi_ok=false
    if [[ "${tpm_present:-false}" == true ]] &&
       command -v tpm2_nvdefine >/dev/null 2>&1 &&
       command -v tpm2_nvwrite >/dev/null 2>&1 &&
       command -v tpm2_nvreadpublic >/dev/null 2>&1 &&
       command -v tpm2_nvread >/dev/null 2>&1; then
        nv_attempted=true
        if tpm_nv_seal_verified; then
            nv_ok=true
        else
            if ! tpm2_nvreadpublic "$TPM_SEAL_NV_INDEX" >/dev/null 2>&1; then
                tpm2_nvdefine "$TPM_SEAL_NV_INDEX" -C o -s 32 -a "ownerread|ownerwrite" >/dev/null 2>&1 || true
            fi
            if printf '%s\n' "$TPM_SEAL_TOKEN" | tpm2_nvwrite "$TPM_SEAL_NV_INDEX" -C o -i - >/dev/null 2>&1 &&
               tpm_nv_seal_verified; then
                nv_ok=true
            else
                echo "duduclaw-data-open: failed to write or read-back verify TPM2 NV anti-downgrade seal at $TPM_SEAL_NV_INDEX" >&2
            fi
        fi
    fi
    local efi_dir
    efi_dir="$(dirname -- "$EFI_SEAL_VAR")"
    if [[ -d "$efi_dir" && ! -L "$efi_dir" && -w "$efi_dir" ]]; then
        if efi_seal_present; then
            efi_ok=true
        else
            if [[ -e "$EFI_SEAL_VAR" && ! -L "$EFI_SEAL_VAR" ]] && command -v chattr >/dev/null 2>&1; then
                chattr -i "$EFI_SEAL_VAR" 2>/dev/null || true
            fi
            if printf '\007\000\000\000%s\n' "$TPM_SEAL_TOKEN" > "$EFI_SEAL_VAR" 2>/dev/null &&
               efi_seal_present; then
                efi_ok=true
            else
                echo "duduclaw-data-open: failed to write or read-back verify EFI anti-downgrade seal at $EFI_SEAL_VAR" >&2
            fi
        fi
    fi
    if [[ "$nv_attempted" == true && "$nv_ok" != true ]]; then
        return 1
    fi
    if [[ "$nv_ok" != true && "$efi_ok" != true ]]; then
        echo "duduclaw-data-open: anti-downgrade seal could not be verified in TPM2 NV or EFI variables" >&2
        return 1
    fi
    return 0
}

require_root_directory() {
    local dir="$1" owner mode
    [[ -d "$dir" && ! -L "$dir" ]] || return 1
    read -r owner mode < <(stat -c '%u %a' -- "$dir" 2>/dev/null) || return 1
    [[ "$owner" == 0 && "$mode" =~ ^[0-7]+$ ]] || return 1
    (( (8#$mode & 8#022) == 0 ))
}

# Clean up any leftover temporary files from a power loss during prior
# recovery-key enrollment or lifecycle updates. Sensitive key temps are
# shredded/overwritten; symlinks are never followed.
cleanup_residual_recovery_temps() {
    local sysdir="$1" f
    [[ -d "$sysdir" && ! -L "$sysdir" ]] || return 0
    while IFS= read -r -d '' f; do
        [[ -f "$f" && ! -L "$f" ]] || continue
        secure_wipe_file "$f" || return 1
    done < <(find "$sysdir" -maxdepth 1 -type f -name '.recovery-key.*' -print0 2>/dev/null || true)
    while IFS= read -r -d '' f; do
        [[ -f "$f" && ! -L "$f" ]] || continue
        rm -f -- "$f" || return 1
    done < <(find "$sysdir" -maxdepth 1 -type f \( -name '.recovery-key-meta.*' -o -name '.recovery-key-consumed.*' \) -print0 2>/dev/null || true)
}

# Track recovery-key.pending backup state without ever silently destroying an
# unbacked-up recovery key on boot. Plaintext removal occurs only after an
# explicit admin confirmation (duduclaw-recovery-key --ack /
# consume-recovery-key --confirm-backed-up or purge-recovery-key, recorded in
# recovery-key.consumed) or during factory reset.
enforce_recovery_key_lifecycle() {
    local sysdir="$1"
    local key="$sysdir/recovery-key.pending"
    local meta="$sysdir/recovery-key.meta"
    local consumed="$sysdir/recovery-key.consumed"
    local now_epoch created_epoch="" boot_count="" legacy_adopted=0 backup_status age meta_tmp

    cleanup_residual_recovery_temps "$sysdir" || return 1

    if [[ ! -e "$key" && ! -L "$key" ]]; then
        rm -f -- "$meta" 2>/dev/null || true
        return 0
    fi
    if [[ -L "$key" || ! -f "$key" ]]; then
        echo "duduclaw-data-open: unsafe recovery-key.pending entry detected" >&2
        return 1
    fi
    if [[ "$(stat -c %u:%g:%a -- "$key")" != 0:0:600 ]]; then
        echo "duduclaw-data-open: invalid recovery-key.pending ownership or permissions" >&2
        return 1
    fi

    now_epoch="$(date -u +%s)"
    if [[ -f "$consumed" && ! -L "$consumed" ]]; then
        # Admin confirmation receipt already exists (e.g., interrupted cleanup):
        # finish securely wiping the already-confirmed pending key.
        secure_wipe_file "$key" || return 1
        rm -f -- "$meta" || return 1
        sync || true
        return 0
    fi

    if [[ -f "$meta" && ! -L "$meta" && "$(stat -c %u:%g:%a -- "$meta")" == 0:0:600 ]]; then
        created_epoch="$(sed -n 's/^created_epoch=//p' "$meta" | head -n 1)"
        boot_count="$(sed -n 's/^boot_count=//p' "$meta" | head -n 1)"
        legacy_adopted="$(sed -n 's/^legacy_adopted=//p' "$meta" | head -n 1)"
    fi

    if [[ ! "$created_epoch" =~ ^[0-9]+$ || "$created_epoch" -eq 0 ]]; then
        # Legacy upgrade with a pre-existing recovery-key.pending and no valid
        # metadata: adopt it into pending-backup tracking instead of deleting it.
        created_epoch="$now_epoch"
        boot_count=0
        legacy_adopted=1
    fi
    if [[ ! "$boot_count" =~ ^[0-9]+$ ]]; then
        boot_count=0
    fi
    if [[ "$legacy_adopted" != 1 ]]; then
        legacy_adopted=0
    fi

    boot_count=$((boot_count + 1))
    age=$((now_epoch - created_epoch))
    if (( age < 0 )); then
        age=0
    fi

    if (( boot_count > RECOVERY_KEY_MAX_BOOTS || age >= RECOVERY_KEY_MAX_AGE_SECS )); then
        backup_status="overdue-backup-required"
        echo "duduclaw-data-open: WARNING: recovery-key.pending backup is overdue (boots=${boot_count}, age=${age}s); preserving key until admin confirms backup via 'duduclaw-recovery-key --ack'" >&2
    else
        backup_status="pending-backup"
        echo "duduclaw-data-open: recovery key backup pending (boot ${boot_count}/${RECOVERY_KEY_MAX_BOOTS}); run 'duduclaw-recovery-key --show' then 'duduclaw-recovery-key --ack'" >&2
    fi

    meta_tmp=""
    trap 'if [[ -n "${meta_tmp:-}" ]]; then rm -f -- "$meta_tmp"; fi' RETURN
    meta_tmp="$(mktemp "$sysdir/.recovery-key-meta.XXXXXX")" || return 1
    printf 'created_epoch=%s\nboot_count=%s\nlegacy_adopted=%s\nbackup_status=%s\n' \
        "$created_epoch" "$boot_count" "$legacy_adopted" "$backup_status" > "$meta_tmp"
    chmod 0600 "$meta_tmp"
    mv -f -- "$meta_tmp" "$meta" || return 1
    meta_tmp=""
    sync || true
}

cmd_consume_recovery_key() {
    local confirm=false
    if [[ "${1:-}" == "--confirm-backed-up" ]]; then
        confirm=true
    elif [[ -n "${1:-}" ]]; then
        echo "duduclaw-data-open: unknown option: $1" >&2
        return 1
    fi
    if [[ "${EUID:-$(id -u)}" -ne 0 && "${DUDUCLAW_ALLOW_NONROOT_TEST:-0}" != 1 ]]; then
        echo "duduclaw-data-open: consume-recovery-key requires root" >&2
        return 1
    fi
    require_root_directory "$RECOVERY_KEY_DIR" || [[ "${DUDUCLAW_ALLOW_NONROOT_TEST:-0}" == 1 ]] || {
        echo "duduclaw-data-open: untrusted recovery key directory" >&2
        return 1
    }
    local key="$RECOVERY_KEY_DIR/recovery-key.pending"
    local meta="$RECOVERY_KEY_DIR/recovery-key.meta"
    local consumed="$RECOVERY_KEY_DIR/recovery-key.consumed"
    if [[ -L "$key" || ! -f "$key" || ! -s "$key" ]]; then
        echo "duduclaw-data-open: no pending recovery key available" >&2
        return 1
    fi
    if [[ "${DUDUCLAW_ALLOW_NONROOT_TEST:-0}" != 1 && "$(stat -c %u:%g:%a -- "$key")" != 0:0:600 ]]; then
        echo "duduclaw-data-open: invalid recovery-key.pending permissions" >&2
        return 1
    fi
    local fp now_epoch consumed_tmp
    if command -v sha256sum >/dev/null 2>&1; then
        fp="$(sha256sum "$key" | awk '{print $1}')"
    else
        fp="$(shasum -a 256 "$key" | awk '{print $1}')"
    fi
    cat -- "$key"
    if [[ "$confirm" == true ]]; then
        now_epoch="$(date -u +%s)"
        consumed_tmp=""
        trap 'if [[ -n "${consumed_tmp:-}" ]]; then rm -f -- "$consumed_tmp"; fi' RETURN
        consumed_tmp="$(mktemp "$RECOVERY_KEY_DIR/.recovery-key-consumed.XXXXXX")" || return 1
        printf 'status=consumed\nconsumed_epoch=%s\nsha256=%s\n' "$now_epoch" "$fp" > "$consumed_tmp"
        chmod 0600 "$consumed_tmp"
        mv -f -- "$consumed_tmp" "$consumed" || return 1
        consumed_tmp=""
        secure_wipe_file "$key" || return 1
        rm -f -- "$meta" || return 1
        sync || true
    else
        echo "duduclaw-data-open: key not yet destroyed; pass --confirm-backed-up after storing it safely" >&2
    fi
}

cmd_purge_recovery_key() {
    if [[ "${EUID:-$(id -u)}" -ne 0 && "${DUDUCLAW_ALLOW_NONROOT_TEST:-0}" != 1 ]]; then
        echo "duduclaw-data-open: purge-recovery-key requires root" >&2
        return 1
    fi
    local key="$RECOVERY_KEY_DIR/recovery-key.pending"
    local meta="$RECOVERY_KEY_DIR/recovery-key.meta"
    local consumed="$RECOVERY_KEY_DIR/recovery-key.consumed"
    local now_epoch consumed_tmp
    secure_wipe_file "$key" || return 1
    rm -f -- "$meta" || return 1
    now_epoch="$(date -u +%s)"
    consumed_tmp=""
    trap 'if [[ -n "${consumed_tmp:-}" ]]; then rm -f -- "$consumed_tmp"; fi' RETURN
    consumed_tmp="$(mktemp "$RECOVERY_KEY_DIR/.recovery-key-consumed.XXXXXX")" || return 1
    printf 'status=admin-purged\npurged_epoch=%s\n' "$now_epoch" > "$consumed_tmp"
    chmod 0600 "$consumed_tmp"
    mv -f -- "$consumed_tmp" "$consumed" || return 1
    consumed_tmp=""
    sync || true
}

cmd_recovery_key_status() {
    local key="$RECOVERY_KEY_DIR/recovery-key.pending"
    local meta="$RECOVERY_KEY_DIR/recovery-key.meta"
    local consumed="$RECOVERY_KEY_DIR/recovery-key.consumed"
    if [[ -f "$key" && ! -L "$key" && -s "$key" ]]; then
        local backup_status="pending-backup" legacy_adopted="false"
        if [[ -f "$meta" && ! -L "$meta" ]]; then
            local raw_status raw_legacy
            raw_status="$(sed -n 's/^backup_status=//p' "$meta" | head -n 1)"
            if [[ "$raw_status" =~ ^[a-z0-9-]+$ ]]; then
                backup_status="$raw_status"
            fi
            raw_legacy="$(sed -n 's/^legacy_adopted=//p' "$meta" | head -n 1)"
            if [[ "$raw_legacy" == 1 ]]; then
                legacy_adopted="true"
            fi
        fi
        printf '{"state":"pending","backup_status":"%s","legacy_adopted":%s}\n' \
            "$backup_status" "$legacy_adopted"
    elif [[ -f "$consumed" && ! -L "$consumed" ]]; then
        local st
        st="$(sed -n 's/^status=//p' "$consumed" | head -n 1)"
        [[ "$st" =~ ^[a-z0-9-]+$ ]] || st="consumed"
        printf '{"state":"%s"}\n' "$st"
    else
        printf '{"state":"absent"}\n'
    fi
}

stage_installer_files() (
    local source="$1" path relative size inventory total=0
    # Reject any unexpected content, including partially provisioned systems.
    inventory="$(mktemp /run/duduclaw-data-inventory.XXXXXX)" || return 1
    trap 'rm -f -- "$inventory"' EXIT
    find "$source" -mindepth 1 -maxdepth 3 -print0 > "$inventory" || return 1
    while IFS= read -r -d '' path; do
        relative="${path#"$source"/}"
        [[ ! -L "$path" ]] || return 1
        case "$relative" in
            lost+found|duduclaw|duduclaw-kiosk|duduclaw-kiosk/shell)
                [[ -d "$path" ]] || return 1 ;;
            "${HANDOFF_FILES[0]}"|"${HANDOFF_FILES[1]}"|"${HANDOFF_FILES[2]}")
                [[ -f "$path" && "$(stat -c %h -- "$path")" == 1 ]] || return 1
                size="$(stat -c %s -- "$path")" || return 1
                total=$((total + size))
                (( total <= 1048576 )) || return 1
                install -d -m 0755 "$HANDOFF/payload/${relative%/*}" || return 1
                install -m 0600 "$path" "$HANDOFF/payload/$relative" || return 1 ;;
            *) return 1 ;;
        esac
    done < "$inventory"
)

parent_disk() {
    lsblk -srnpo NAME,TYPE "$1" | awk '$2 == "disk" {print $1}' | sort -u
}

probe_signed_policy() {
    # Pinned systemd maps this key type to its TPM2 public-key format.
    # The plain "tpm2" key type does not load the supplied PCR public key.
    systemd-creds --with-key=tpm2-with-public-key --name=duduclaw-probe "$@" encrypt /dev/null - |
        systemd-creds --name=duduclaw-probe "--tpm2-signature=$SIGNATURE" decrypt - - >/dev/null
}

convert_to_luks() (
    local root_source root_disk data_node layout ext4_info
    local mountdir= mounted=false
    local generic=0fc63daf-8483-4772-8e79-3d69d8477de4
    root_source="$(findmnt -n -o SOURCE /)"
    root_disk="$(parent_disk "$root_source")"
    data_node="$(readlink -f "$DATA_DEV")"
    [[ "$root_disk" == /dev/* && "$root_disk" != *$'\n'* &&
       "$(parent_disk "$data_node")" == "$root_disk" ]] ||
        fail error unsafe-data-parent

    # Repart matches existing partitions by type. Require exactly one
    # linux-generic partition on the boot disk, and require it to be /data.
    layout="$(lsblk -lnpo NAME,PARTTYPE "$root_disk")"
    [[ "$(awk -v type="$generic" 'tolower($2) == type {print $1}' <<< "$layout")" == "$data_node" ]] ||
        fail error ambiguous-repart-target

    # A journal replay may expose files outside the whitelist. Require a
    # clean unmounted ext4 before inspecting it without journal replay.
    ext4_info="$(LC_ALL=C tune2fs -l "$DATA_DEV")" || fail error unreadable-factory-superblock
    if ! grep -Eq '^Filesystem state:[[:space:]]+clean$' <<< "$ext4_info" ||
       grep -Eq '^Filesystem features:.*[[:space:]]needs_recovery([[:space:]]|$)' <<< "$ext4_info"; then
        fail error factory-filesystem-not-clean
    fi

    # Prove the current PCR policy can seal and unseal before removing GPT
    # entries. The probe contains no user or recovery secrets.
    local secure_boot=/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c
    [[ -r "$secure_boot" && "$(od -An -tu1 -j4 -N1 "$secure_boot" | tr -d '[:space:]')" == 1 ]] ||
        fail error secure-boot-disabled
    [[ -s "$PUBLIC_KEY" && -s "$SIGNATURE" ]] || fail error missing-signed-pcr-policy
    local -a pcr_args=(--tpm2-device=auto --tpm2-pcrs=7
        "--tpm2-public-key=$PUBLIC_KEY" --tpm2-public-key-pcrs=11)
    probe_signed_policy "${pcr_args[@]}" || fail error signed-pcr-preflight-failed

    # Only remove the private workspace acquired by this invocation.
    # Repart copies the payload into encrypted ext4 before publishing it.
    mkdir -m 0700 "$HANDOFF" || fail error handoff-unavailable
    trap '
        if [[ "$mounted" == true ]]; then umount "$mountdir" || true; fi
        if [[ -n "$mountdir" ]]; then rmdir "$mountdir" || true; fi
        if [[ -d "$HANDOFF" && ! -L "$HANDOFF" ]]; then
            while IFS= read -r -d "" f; do
                secure_wipe_file "$f" || rm -f -- "$f" || true
            done < <(find "$HANDOFF" -type f -print0 2>/dev/null || true)
            rm -rf -- "$HANDOFF"
        fi
    ' EXIT
    trap 'exit 1' HUP INT TERM
    install -d -m 0755 "$HANDOFF/payload"
    mountdir="$(mktemp -d /run/duduclaw-data-source.XXXXXX)"
    mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$DATA_DEV" "$mountdir" ||
        fail error factory-data-mount-failed
    mounted=true
    stage_installer_files "$mountdir" || fail error factory-data-contains-unsafe-or-existing-content
    umount "$mountdir" || fail error factory-data-unmount-failed
    mounted=false
    rmdir "$mountdir"
    mountdir=
    install -d -m 0700 "$HANDOFF/payload/system"
    touch "$HANDOFF/payload/system/.enroll-recovery"

    udevadm settle --timeout=30
    systemd-repart --dry-run=no --factory-reset=yes \
        --definitions=/usr/lib/duduclaw/repart-tpm.d "${pcr_args[@]}" "$root_disk" ||
        fail error repart-failed
    udevadm settle --timeout=30
    [[ "$(blkid -p -o value -s TYPE "$DATA_DEV")" == crypto_LUKS ]] ||
        fail error repart-did-not-publish-luks
)

finish_recovery_enrollment() (
    local mountdir marker key meta tmp= meta_tmp= mounted=false
    mountdir="$(mktemp -d /run/duduclaw-data-init.XXXXXX)" || exit 1
    trap '
        if [[ -n "$tmp" ]]; then secure_wipe_file "$tmp" || rm -f -- "$tmp" || true; fi
        if [[ -n "$meta_tmp" ]]; then rm -f -- "$meta_tmp" || true; fi
        if [[ "$mounted" == true ]]; then umount "$mountdir" || true; fi
        rmdir "$mountdir" || true
    ' EXIT
    trap 'exit 1' HUP INT TERM
    mount -t ext4 -o nosuid,nodev,noexec "$MAPPER_DEV" "$mountdir" || exit 1
    mounted=true
    [[ ! -L "$mountdir/system" ]] || exit 1
    marker="$mountdir/system/.enroll-recovery"
    if [[ -e "$marker" || -L "$marker" ]]; then
        [[ -f "$marker" && ! -L "$marker" ]] || exit 1
        [[ "$(stat -c %u:%g:%a -- "$mountdir/system")" == 0:0:700 ]] || exit 1
        cleanup_residual_recovery_temps "$mountdir/system" || exit 1
        key="$mountdir/system/recovery-key.pending"
        meta="$mountdir/system/recovery-key.meta"
        if [[ ! -s "$key" || ! -f "$key" || -L "$key" ]]; then
            tmp="$(mktemp "$mountdir/system/.recovery-key.XXXXXX")" || exit 1
            # cryptenroll renders a recovery QR code on stderr.
            systemd-cryptenroll "$DATA_DEV" --unlock-tpm2-device=auto \
                "--tpm2-signature=$SIGNATURE" --recovery-key --wipe-slot=recovery \
                > "$tmp" 2>/dev/null && [[ -s "$tmp" ]] || exit 1
            mv -Tf -- "$tmp" "$key" || exit 1
            tmp=
        fi
        [[ "$(stat -c %u:%g:%a -- "$key")" == 0:0:600 ]] || exit 1
        meta_tmp="$(mktemp "$mountdir/system/.recovery-key-meta.XXXXXX")" || exit 1
        printf 'created_epoch=%s\nboot_count=0\nlegacy_adopted=0\nbackup_status=pending-backup\n' "$(date -u +%s)" > "$meta_tmp"
        chmod 0600 "$meta_tmp"
        mv -Tf -- "$meta_tmp" "$meta" || exit 1
        meta_tmp=
        rm -f -- "$mountdir/system/recovery-key.consumed" || exit 1
        sync || exit 1
        rm -f -- "$marker" || exit 1
    elif [[ -d "$mountdir/system" ]]; then
        enforce_recovery_key_lifecycle "$mountdir/system" || exit 1
    fi
    umount "$mountdir" || exit 1
    mounted=false
)

main() {
    if (( $# > 0 )); then
        case "$1" in
            consume-recovery-key)
                shift
                cmd_consume_recovery_key "$@"
                return
                ;;
            purge-recovery-key)
                shift
                cmd_purge_recovery_key "$@"
                return
                ;;
            recovery-key-status)
                shift
                cmd_recovery_key_status "$@"
                return
                ;;
            *)
                echo "duduclaw-data-open: unknown command: $1" >&2
                exit 1
                ;;
        esac
    fi

    udevadm settle --timeout=30
    tpm_present=false
    if [[ -e /dev/tpm0 || -e /dev/tpmrm0 ]]; then
        tpm_present=true
    fi
    local probe fstype label
    probe="$(blkid -p -o export "$DATA_DEV")" || fail error unknown-data-device
    fstype="$(sed -n 's/^TYPE=//p' <<< "$probe")"
    label="$(sed -n 's/^LABEL=//p' <<< "$probe")"
    if [[ "$fstype" == crypto_LUKS ]]; then
        [[ "$tpm_present" == true ]] || fail needs-recovery luks-present-tpm-absent
    elif [[ "$fstype" == ext4 && "$label" == duduclaw-new && "$tpm_present" == true ]]; then
        convert_to_luks
    elif [[ "$fstype" == ext4 ]] && luks_policy_sealed; then
        fail error downgrade-plaintext-rejected
    else
        fail error conversion-not-permitted
    fi

    [[ -s "$SIGNATURE" ]] || fail needs-recovery missing-signed-pcr-policy
    systemd-cryptsetup attach "$MAPPER_NAME" "$DATA_DEV" none \
        "tpm2-device=auto,tpm2-signature=$SIGNATURE,headless=yes,tries=1" ||
        fail needs-recovery tpm2-unlock-failed
    if ! finish_recovery_enrollment; then
        systemd-cryptsetup detach "$MAPPER_NAME" ||
            echo "duduclaw-data-open: could not detach the data mapper." >&2
        fail error recovery-enrollment-failed
    fi
    if ! record_luks_seal_marker; then
        systemd-cryptsetup detach "$MAPPER_NAME" ||
            echo "duduclaw-data-open: could not detach the data mapper." >&2
        fail error anti-downgrade-seal-failed
    fi
    write_status luks-unlocked ok
}

main "$@"
