SUMMARY = "DuDuClaw OS /data TPM2+LUKS2 unlock (trust chain P1 wave TPM)"
HOMEPAGE = "https://github.com/zhixuli0406/DuDuClaw-OS"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/Apache-2.0;md5=89aea4e17d99a7cacdbeed46a0096b10"

SRC_URI = " \
    file://duduclaw-data-open-generator \
    file://duduclaw-data-open.sh \
    file://duduclaw-recovery-key \
    file://30-data-tpm.conf \
    file://duduclaw-data-status.service \
"

inherit systemd allarch
# duduclaw-ab-partflags: the ONLY reason is DUDUCLAW_AB_DATA_PARTUUID.
# TPM round-4 live evidence (rpm2cpio of the actually-shipped package):
# without this inherit the recipe-scope getVar was EMPTY, do_install's
# sed silently substituted @DUDUCLAW_AB_DATA_PARTUUID@ -> "" and both
# the generator and the script probed /dev/disk/by-partuuid/ (a
# DIRECTORY, which [[ -e ]] happily accepts) — the service then died in
# 0.29s with no usable device and took the whole /data chain down.
# bitbake has no "sed with an unset variable" guard; the inherit is what
# makes the constant real in THIS recipe's datastore. A belt-and-braces
# assertion below refuses to install an empty substitution ever again.
inherit duduclaw-ab-partflags

do_install() {
    printf '%s\n' "${DUDUCLAW_AB_DATA_PARTUUID}" |
        grep -Eq '^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$' ||
        bbfatal "DUDUCLAW_AB_DATA_PARTUUID must be a GPT UUID."
    install -d ${D}${nonarch_libdir}/duduclaw/repart-tpm.d
    sed 's/^UUID=.*/UUID=${DUDUCLAW_AB_DATA_PARTUUID}/' ${UNPACKDIR}/30-data-tpm.conf \
        > ${D}${nonarch_libdir}/duduclaw/repart-tpm.d/30-data-tpm.conf
    chmod 0644 ${D}${nonarch_libdir}/duduclaw/repart-tpm.d/30-data-tpm.conf

    # Generator — NOT a systemd unit, installed to the generator
    # directory, not ${systemd_system_unitdir}. ${nonarch_libdir}/systemd/
    # system-generators/ is the exact path systemd's OWN recipe installs
    # its own generators to (systemd_259.5.bb: systemd-gpt-auto-generator
    # lands at literally that path — confirmed by reading that recipe
    # directly, not guessed from a plausible-looking oe-core convention).
    install -d ${D}${nonarch_libdir}/systemd/system-generators
    install -m 0755 ${UNPACKDIR}/duduclaw-data-open-generator \
        ${D}${nonarch_libdir}/systemd/system-generators/duduclaw-data-open-generator

    install -d ${D}${sbindir}
    install -m 0755 ${UNPACKDIR}/duduclaw-data-open.sh ${D}${sbindir}/duduclaw-data-open.sh
    install -m 0755 ${UNPACKDIR}/duduclaw-recovery-key ${D}${sbindir}/duduclaw-recovery-key

    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${UNPACKDIR}/duduclaw-data-status.service \
        ${D}${systemd_system_unitdir}/duduclaw-data-status.service

    # Bake the build-time-constant /data GPT PARTUUID into both shipped
    # scripts (classes/duduclaw-ab-partflags.bbclass's own
    # DUDUCLAW_AB_DATA_PARTUUID — "dedec1a0-...-000f", the SAME constant
    # classes/duduclaw-verity.bbclass's own static-fstab hook already
    # bakes into /etc/fstab). Plain `@TOKEN@` placeholder + sed, not
    # bitbake's own ${VAR} expansion inside the SRC_URI file (SRC_URI
    # files are copied verbatim by the fetcher, never datastore-expanded —
    # this is the standard, simplest mechanism for baking a build-time
    # constant into an installed runtime script this layer's other
    # recipes reach for when they need one; classes/duduclaw-verity
    # .bbclass's own cmdline injection solves the analogous problem a
    # different way — Python string formatting into a bitbake variable at
    # TASK time — because ITS target is a bitbake variable
    # (UKI_CMDLINE/UKI_RESCUE_CMDLINE/UKI_SLOTB_CMDLINE) consumed by a
    # LATER bitbake task, not an installed file read by the running
    # system; the two problems are only superficially similar).
    sed -i "s|@DUDUCLAW_AB_DATA_PARTUUID@|${DUDUCLAW_AB_DATA_PARTUUID}|" \
        ${D}${nonarch_libdir}/systemd/system-generators/duduclaw-data-open-generator \
        ${D}${sbindir}/duduclaw-data-open.sh
}

# duduclaw-data-status.service carries its own [Install] section and is
# reached through the normal enable/wants-symlink mechanism (SYSTEMD_SERVICE/
# SYSTEMD_AUTO_ENABLE), matching recipes-duduclaw/duduclaw-firstboot.bb's
# own convention for its own always-installed units. duduclaw-data-open
# .service and data.mount are DELIBERATELY NOT listed here — they have no
# static unit files at all (this recipe's own generator writes them
# dynamically, only on a boot where they are relevant — see this recipe's
# own DESCRIPTION and the generator script's own header for why a static
# [Install] entry for either would defeat the entire point of this
# design).
SYSTEMD_SERVICE:${PN} = "duduclaw-data-status.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

FILES:${PN} += " \
    ${nonarch_libdir}/duduclaw/repart-tpm.d/30-data-tpm.conf \
    ${nonarch_libdir}/systemd/system-generators/duduclaw-data-open-generator \
    ${sbindir}/duduclaw-data-open.sh \
    ${sbindir}/duduclaw-recovery-key \
    ${systemd_system_unitdir}/duduclaw-data-status.service \
"

RDEPENDS:${PN} += "bash coreutils findutils systemd systemd-crypt systemd-extra-utils tpm2-tools util-linux-blkid util-linux-findmnt util-linux-lsblk e2fsprogs-mke2fs e2fsprogs-tune2fs"
