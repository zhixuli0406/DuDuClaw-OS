# Keep dropbear off until maintenance mode turns it on (2026-10-15).
#
# ssh-server-dropbear is an IMAGE_FEATURE of duduclaw-image-minimal.bb and
# every image built on it. Upstream enables dropbear.socket by default
# (SYSTEMD_AUTO_ENABLE defaults to "enable"), so until this file every image
# listened on port 22 from first boot: reachable on the LAN in the base
# edition, which had no firewall, and blocked only by the firewall in the
# desktop edition. SSH is now off until an Admin opens a maintenance window
# in the dashboard; duduclaw-sysd then starts dropbear.socket and adds port
# 22 to the firewall's maintenance_tcp_ports set, and takes both back when
# the window closes (platform crates/duduclaw-sysd, from platform v1.73.3).
SYSTEMD_AUTO_ENABLE:${PN} = "disable"

inherit useradd
USERADD_PACKAGES = "${PN}"
GROUPADD_PARAM:${PN} = "--system duduclaw-maintenance"
# Use a nonempty value that cannot be a password hash. Dropbear 2025.89's
# non-PAM public-key path does not test the shadow hash, and -s disables
# password authentication. OE-Core base-files lists /bin/sh in /etc/shells.
USERADD_PARAM:${PN} = "--system --gid duduclaw-maintenance --home-dir / --no-create-home --shell /bin/sh --password '*' duduclaw-maintenance"
RDEPENDS:${PN} += "openssh-keygen"

# Stopping a session unit ends the whole session (see the drop-in's header).
# duduclaw-sysd also kills everything under system-dropbear.slice when a
# maintenance window closes, so images without this drop-in are covered too.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://duduclaw-session-killmode.conf \
            file://duduclaw-maintenance-session.conf \
            file://duduclaw-maintenance-socket.conf \
            file://duduclaw-maintenance-hostkey.conf \
            file://duduclaw-ssh-prepare.sh"

do_install:append() {
	install -d ${D}${systemd_system_unitdir}/dropbear@.service.d \
		${D}${systemd_system_unitdir}/dropbear.socket.d \
		${D}${systemd_system_unitdir}/dropbearkey.service.d ${D}${libexecdir}
	install -m 0644 ${UNPACKDIR}/duduclaw-session-killmode.conf \
		${D}${systemd_system_unitdir}/dropbear@.service.d/duduclaw-session-killmode.conf
	for entry in dropbear@.service:session dropbear.socket:socket dropbearkey.service:hostkey; do
		unit=${entry%:*}
		conf=duduclaw-maintenance-${entry#*:}.conf
		sed -e 's,@LIBEXECDIR@,${libexecdir},g' -e 's,@SBINDIR@,${sbindir},g' \
			"${UNPACKDIR}/$conf" > "${B}/$conf"
		install -m 0644 "${B}/$conf" "${D}${systemd_system_unitdir}/$unit.d/$conf"
	done
	install -m 0755 ${UNPACKDIR}/duduclaw-ssh-prepare.sh \
		${D}${libexecdir}/duduclaw-ssh-prepare
}

FILES:${PN} += "${systemd_system_unitdir}/dropbear@.service.d \
                ${systemd_system_unitdir}/dropbear.socket.d \
                ${systemd_system_unitdir}/dropbearkey.service.d \
                ${libexecdir}/duduclaw-ssh-prepare"
