# Add signed PCR policy to production UKIs (Slot A and Slot B) only.
# Rescue UKI (Entry B) is explicitly excluded so it can never auto-unlock /data.
DUDUCLAW_TPM_ENABLE ??= "0"
DUDUCLAW_PCR_PRIVATE_KEY ?= ""
DUDUCLAW_PCR_PUBLIC_KEY ?= ""

DEPENDS:append = "${@ ' systemd-measure-native openssl-native' if d.getVar('DUDUCLAW_TPM_ENABLE') == '1' else ''}"
IMAGE_INSTALL:append = "${@ ' duduclaw-data-open systemd-crypt tpm2-tools' if d.getVar('DUDUCLAW_TPM_ENABLE') == '1' else ''}"

def duduclaw_uki_pcr_args(d):
    import shlex

    if d.getVar("DUDUCLAW_TPM_ENABLE") != "1":
        return ""
    private = d.getVar("DUDUCLAW_PCR_PRIVATE_KEY")
    public = d.getVar("DUDUCLAW_PCR_PUBLIC_KEY")
    return " --pcr-private-key=%s --pcr-public-key=%s --phases=:" % (
        shlex.quote(private), shlex.quote(public))

UKIFY_CMD:append:task-uki = "${@duduclaw_uki_pcr_args(d)}"
UKIFY_CMD:append:task-uki-slotb = "${@duduclaw_uki_pcr_args(d)}"

do_duduclaw_pcr_keys[nostamp] = "1"
do_duduclaw_pcr_keys() {
    [ "${DUDUCLAW_TPM_ENABLE}" = 1 ] || return 0
    [ "${DUDUCLAW_SB_ENABLE}" = 1 ] && [ "${DUDUCLAW_VERITY_ENABLE}" = 1 ] ||
        bbfatal "Signed PCR 11 requires Secure Boot and dm-verity."

    private="${DUDUCLAW_PCR_PRIVATE_KEY}"
    public="${DUDUCLAW_PCR_PUBLIC_KEY}"
    for path in "$private" "$public"; do
        [ -f "$path" ] && [ ! -L "$path" ] && [ -s "$path" ] && [ -r "$path" ] ||
            bbfatal "Invalid PCR signing key: $path"
        [ "$(stat -f -c %T -- "$path")" = tmpfs ] ||
            bbfatal "PCR signing keys must be on tmpfs."
        dir="$(dirname -- "$path")"
        [ ! -L "$dir" ] || bbfatal "PCR signing key directory must not be a symlink."
        case "$(stat -c %a -- "$dir")" in
            500|700) ;;
            *) bbfatal "PCR signing key directory requires mode 0500 or 0700." ;;
        esac
        for name in PK.key KEK.key db-backup.key offline-backup; do
            if [ -e "$dir/$name" ] || [ -L "$dir/$name" ]; then
                bbfatal "Offline Secure Boot keys must stay out of builder directories."
            fi
        done
    done
    [ "$(stat -c %a -- "$private")" = 400 ] && [ "$(stat -c %a -- "$public")" = 444 ] ||
        bbfatal "PCR signing keys require modes 0400 and 0444."
    derived_public="$(openssl pkey -passin pass: -in "$private" -pubout)" ||
        bbfatal "Unable to derive the PCR signing public key."
    printf '%s\n' "$derived_public" | cmp -s - "$public" ||
        bbfatal "PCR signing keypair does not match."
    description="$(openssl rsa -pubin -in "$public" -text -noout)" ||
        bbfatal "PCR signing requires an RSA-2048 key."
    printf '%s\n' "$description" | grep -Eq '^(RSA )?Public-Key: \(2048 bit\)$' ||
        bbfatal "PCR signing requires an RSA-2048 key."
    install -Dm 0444 "$public" "${DEPLOY_DIR_IMAGE}/duduclaw-sb-keys/pcr-public.pem"
}
addtask duduclaw_pcr_keys after do_deploy_duduclaw_sb_keys do_prepare_recipe_sysroot before do_uki do_uki_slotb
