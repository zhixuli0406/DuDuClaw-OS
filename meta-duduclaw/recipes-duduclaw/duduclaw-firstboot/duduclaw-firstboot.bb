SUMMARY = "DuDuClaw OS /data first-boot provisioning + H3g migrations (Y9-1)"
DESCRIPTION = "${SUMMARY}. Yocto port of the Debian appliance line's \
duduclaw-firstboot-provision.sh / duduclaw-firstboot-repart.sh / H3g \
/data forward-only settings migrator -- creates the durable device-state \
tree under /data (config.toml, device.key, machine-id, the \
duduclaw-kiosk home directory), grows /data to fill a real disk via \
systemd-repart, and replays baked-in /usr/share/duduclaw/migrations/*.sh \
scripts against it on every later boot. Only meaningful on an image that \
also uses files/wic/duduclaw-data-bootdisk.wks.in (see \
recipes-core/images/duduclaw-image-data.bb) -- installing this recipe \
without that wks would ship units that wait forever on a data.mount that \
never gets generated (Requires=data.mount would simply never resolve; not \
independently verified this round, tracked as an open point for anyone \
reusing this recipe outside that image chain). See \
recipes-duduclaw/duduclaw-firstboot/files/*.service for the boot-ordering \
argument and each script's own header for the line-by-line port rationale \
and the two deliberate divergences from the Debian line (root not yet \
read-only; no unprivileged 'duduclaw' service account on this line yet)."
HOMEPAGE = "https://github.com/zhixuli0406/DuDuClaw-OS"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/Apache-2.0;md5=89aea4e17d99a7cacdbeed46a0096b10"

SRC_URI = " \
    file://duduclaw-firstboot-provision.sh \
    file://duduclaw-firstboot-repart.sh \
    file://duduclaw-firstboot-repart.service \
    file://duduclaw-firstboot-provision.service \
    file://duduclaw-data-migrate.service \
    file://10-data.conf \
    file://20-home.conf \
    file://30-data.conf \
    file://1787540626.sh \
    file://1788591433.sh \
    file://1788717600.sh \
    file://duduclaw-kiosk-home.conf \
    file://duduclaw-factory-reset.sh \
    file://duduclaw-factory-reset.service \
    file://duduclaw-factory-reset-resume.service \
"

inherit systemd allarch duduclaw-ab-partflags

do_install() {
    printf '%s\n' "${DUDUCLAW_AB_DATA_PARTUUID}" |
        grep -Eq '^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$' ||
        bbfatal "DUDUCLAW_AB_DATA_PARTUUID must be a GPT UUID."
    install -d ${D}${sbindir}
    install -m 0755 ${UNPACKDIR}/duduclaw-firstboot-provision.sh ${D}${sbindir}/duduclaw-firstboot-provision.sh
    install -m 0755 ${UNPACKDIR}/duduclaw-firstboot-repart.sh ${D}${sbindir}/duduclaw-firstboot-repart.sh
    # Factory reset, root side (2026-10-15): runs at boot when duduclaw-sysd
    # left /data/system/factory-reset.pending, or resumes an interrupted LUKS2
    # erasure when /boot/duduclaw-factory-reset.in-progress is present.
    install -m 0755 ${UNPACKDIR}/duduclaw-factory-reset.sh ${D}${sbindir}/duduclaw-factory-reset.sh
    sed -i "s|@DUDUCLAW_AB_DATA_PARTUUID@|${DUDUCLAW_AB_DATA_PARTUUID}|" \
        ${D}${sbindir}/duduclaw-factory-reset.sh
    # Kiosk home ownership, applied by the provision script instead of the
    # `chown -R` it used to run (private path, see the file's header).
    install -d ${D}${datadir}/duduclaw/tmpfiles.d
    install -m 0644 ${UNPACKDIR}/duduclaw-kiosk-home.conf ${D}${datadir}/duduclaw/tmpfiles.d/duduclaw-kiosk-home.conf

    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${UNPACKDIR}/duduclaw-firstboot-repart.service ${D}${systemd_system_unitdir}/duduclaw-firstboot-repart.service
    install -m 0644 ${UNPACKDIR}/duduclaw-firstboot-provision.service ${D}${systemd_system_unitdir}/duduclaw-firstboot-provision.service
    install -m 0644 ${UNPACKDIR}/duduclaw-data-migrate.service ${D}${systemd_system_unitdir}/duduclaw-data-migrate.service
    # Must be /usr/lib/systemd/system/duduclaw-factory-reset.service exactly:
    # the platform side refers to it by that path. systemd_system_unitdir is
    # /usr/lib/systemd/system on this distro (usrmerge).
    install -m 0644 ${UNPACKDIR}/duduclaw-factory-reset.service ${D}${systemd_system_unitdir}/duduclaw-factory-reset.service
    install -m 0644 ${UNPACKDIR}/duduclaw-factory-reset-resume.service ${D}${systemd_system_unitdir}/duduclaw-factory-reset-resume.service

    # duduclaw-gateway.service.d/ drop-in -- see 10-data.conf's own header
    # for why this is a drop-in and not an edit to duduclaw-cli's unit, and
    # for why ${systemd_system_unitdir} (not ${sysconfdir}/systemd/system)
    # is the right directory -- matches the precedent Y8-1's own
    # 10-ab-home.conf already set for the identical class of override.
    install -d ${D}${systemd_system_unitdir}/duduclaw-gateway.service.d
    install -m 0644 ${UNPACKDIR}/10-data.conf ${D}${systemd_system_unitdir}/duduclaw-gateway.service.d/10-data.conf
    # 20-home.conf (WP-F, 2026-09-05): Environment=HOME=/data/duduclaw, so
    # the vendor AI CLIs duduclaw-ai-runtimes ships write their credential
    # trees onto the durable partition instead of the read-only, update-
    # overwritten root. See that file's own header for the ten paths this
    # covers and for why it is a separate drop-in from 10-data.conf.
    install -m 0644 ${UNPACKDIR}/20-home.conf ${D}${systemd_system_unitdir}/duduclaw-gateway.service.d/20-home.conf

    # systemd-repart definition -- read by duduclaw-firstboot-repart.sh at
    # first real boot, not by wic at build time (see that .conf file's own
    # header).
    install -d ${D}${nonarch_libdir}/repart.d
    install -m 0644 ${UNPACKDIR}/30-data.conf ${D}${nonarch_libdir}/repart.d/30-data.conf

    # H3g baseline migration script -- byte-for-byte identical to the
    # Debian appliance line's own copy (appliance/mkosi.extra/usr/share/
    # duduclaw/migrations/1787540626.sh), content is pure bash against
    # $DUDUCLAW_HOME with no Debian-specific assumption.
    install -d ${D}${datadir}/duduclaw/migrations
    install -m 0644 ${UNPACKDIR}/1787540626.sh ${D}${datadir}/duduclaw/migrations/1787540626.sh
    install -m 0644 ${UNPACKDIR}/1788591433.sh ${D}${datadir}/duduclaw/migrations/1788591433.sh
    install -m 0644 ${UNPACKDIR}/1788717600.sh ${D}${datadir}/duduclaw/migrations/1788717600.sh
}

# duduclaw-firstboot-provision.service/duduclaw-data-migrate.service/
# duduclaw-firstboot-repart.service all carry [Install] sections and are
# reached through the normal enable/wants-symlink mechanism (unlike
# duduclaw-rescue's units, which are only ever pulled in by an explicit
# rescue-target Wants=) -- SYSTEMD_SERVICE/AUTO_ENABLE is the right
# mechanism here, matching duduclaw-cli/duduclaw-shell/duduclaw-sysd's own
# convention.
SYSTEMD_SERVICE:${PN} = "duduclaw-firstboot-repart.service duduclaw-firstboot-provision.service duduclaw-data-migrate.service duduclaw-factory-reset.service duduclaw-factory-reset-resume.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

FILES:${PN} += " \
    ${sbindir}/duduclaw-firstboot-provision.sh \
    ${sbindir}/duduclaw-firstboot-repart.sh \
    ${systemd_system_unitdir}/duduclaw-firstboot-repart.service \
    ${systemd_system_unitdir}/duduclaw-firstboot-provision.service \
    ${systemd_system_unitdir}/duduclaw-data-migrate.service \
    ${systemd_system_unitdir}/duduclaw-factory-reset.service \
    ${systemd_system_unitdir}/duduclaw-factory-reset-resume.service \
    ${sbindir}/duduclaw-factory-reset.sh \
    ${datadir}/duduclaw/tmpfiles.d/duduclaw-kiosk-home.conf \
    ${systemd_system_unitdir}/duduclaw-gateway.service.d/10-data.conf \
    ${systemd_system_unitdir}/duduclaw-gateway.service.d/20-home.conf \
    ${nonarch_libdir}/repart.d/30-data.conf \
    ${datadir}/duduclaw/migrations/1787540626.sh \
    ${datadir}/duduclaw/migrations/1788591433.sh \
    ${datadir}/duduclaw/migrations/1788717600.sh \
"

# bash: every script here uses `set -euo pipefail` / `[[ ]]` (bash-isms,
# not POSIX sh) -- same requirement the Debian line's own scripts state.
#
# util-linux-findmnt / util-linux-lsblk, NOT bare `util-linux`
# (duduclaw-firstboot-repart.sh's only two external tool calls beyond
# systemd-repart itself): read util-linux_2.41.3.bb's own
# `util_linux_binpackages()` directly this round -- it auto-splits EVERY
# binary under bindir/sbindir into its OWN package (`${PN}-<binary>`,
# `extra_depends=''`) and only wires the split packages back to the main
# `util-linux` package via RRECOMMENDS, never RDEPENDS. A bare `util-linux`
# RDEPENDS would likely still pull findmnt/lsblk in on an image that honors
# recommends (the common case), but "likely still works because recommends
# usually aren't disabled" is exactly the kind of implicit dependency this
# layer's own recipes consistently avoid elsewhere (see e.g.
# duduclaw-image.bb's mesa-megadriver/libegl-mesa/vulkan-loader comments,
# each one a real boot failure caused by trusting an implicit pull that
# didn't happen) -- naming the two split packages this script actually
# calls is the same discipline applied here before it becomes a live bug
# instead of a comment.
#
# systemd: systemd-repart itself (Y8-1's systemd_%.bbappend already enables
# PACKAGECONFIG[repart] layer-wide, so this is a version constraint, not a
# new package pull).
#
# coreutils (id/head/base64/chmod/chown/mkdir/cp) is always present on any
# image this recipe targets, not listed explicitly per this layer's
# existing convention (see duduclaw-rescue.bb, which does not list
# coreutils either).
RDEPENDS:${PN} += "bash coreutils cryptsetup util-linux-blkid util-linux-findmnt util-linux-lsblk util-linux-wipefs e2fsprogs-mke2fs e2fsprogs-tune2fs systemd"
# 2026-10-15 (rootless gateway): the provision script refuses to run
# without the `duduclaw` account and uses duduclaw-cli's private tmpfiles
# file (duduclaw-cli), writes into the gateway home through setpriv
# (util-linux-setpriv), and the kiosk tmpfiles line needs duduclaw-kiosk
# (duduclaw-shell, already pulled in by duduclaw-cli).
RDEPENDS:${PN} += "duduclaw-cli util-linux-setpriv"
