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
HANDOFF_FILES=(
    duduclaw-kiosk/shell/oobe_state.json
    duduclaw/pending-account.json
    duduclaw/pending-network.json
)

write_status() {
    # Mode and detail are fixed identifiers, never external error text.
    [[ "$1" =~ ^[a-z0-9-]+$ && "$2" =~ ^[a-z0-9-]+$ ]] || return 1
    printf '{"tpm_present":%s,"mode":"%s","detail":"%s"}\n' "$tpm_present" "$1" "$2" \
        > "${STATUS_FILE}.tmp"
    chmod 0644 "${STATUS_FILE}.tmp"
    mv "${STATUS_FILE}.tmp" "$STATUS_FILE"
}

fail() {
    echo "duduclaw-data-open: $2" >&2
    write_status "$1" "$2"
    exit 1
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
        rm -r -- "$HANDOFF"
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
    local mountdir marker key tmp= mounted=false
    mountdir="$(mktemp -d /run/duduclaw-data-init.XXXXXX)" || exit 1
    trap '
        if [[ -n "$tmp" ]]; then rm -f -- "$tmp"; fi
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
        key="$mountdir/system/recovery-key.pending"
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
        sync || exit 1
        rm -f -- "$marker" || exit 1
    fi
    umount "$mountdir" || exit 1
    mounted=false
)

main() {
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
    write_status luks-unlocked ok
}

main "$@"
