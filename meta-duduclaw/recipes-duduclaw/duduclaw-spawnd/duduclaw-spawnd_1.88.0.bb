SUMMARY = "DuDuClaw protected employee launch and allocation service"
DESCRIPTION = "Root broker for systemd transient units over the system bus. \
The socket-activated control endpoint is root:duduclaw with mode 0660. \
The daemon owns allocation.sock and retains the v1.88.0 journal schema 3."

require recipes-duduclaw/duduclaw-protected-daemon.inc
require duduclaw-spawnd-crates.inc

SRC_URI += "file://spawnd-state.mount file://duduclaw-spawnd-data.conf file://appliance-state.conf"

CARGO_BUILD_FLAGS:append = " -p duduclaw-spawnd -p duduclaw-isolation -p duduclaw-run \
    --bin duduclaw-spawnd --bin duduclaw-run --bin duduclaw-isolation-probe --bin duduclaw-run-selftest"
RDEPENDS:${PN} += "systemd dbus duduclaw-cli"

# Only the socket has an [Install] section. The service is socket-activated.
SYSTEMD_SERVICE:${PN} = "duduclaw-spawnd.socket"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"
FILES:${PN} += "${nonarch_libdir}/duduclaw/ \
    ${systemd_system_unitdir}/duduclaw-spawnd.service \
    ${systemd_system_unitdir}/duduclaw*.slice \
    ${systemd_system_unitdir}/var-lib-*.mount \
    ${systemd_system_unitdir}/duduclaw-spawnd.service.d/appliance-state.conf \
    ${nonarch_libdir}/tmpfiles.d/duduclaw-spawnd-data.conf \
    ${localstatedir}/lib/duduclaw-spawnd \
    ${sysconfdir}/systemd/system/duduclaw-isolation-*"

do_install() {
    units="${S}/scripts/linux-protected/spawnd"
    binaries="${B}/target/${CARGO_TARGET_SUBDIR}"
    install -d "${D}${nonarch_libdir}/duduclaw" "${D}${systemd_system_unitdir}" \
        "${D}${sysconfdir}/systemd/system"
    for binary in duduclaw-spawnd duduclaw-run duduclaw-isolation-probe duduclaw-run-selftest; do
        install -m 0755 "$binaries/$binary" "${D}${nonarch_libdir}/duduclaw/"
    done
    install -m 0644 "$units"/duduclaw-spawnd.service "$units"/duduclaw-spawnd.socket \
        "$units"/*.slice "${D}${systemd_system_unitdir}/"
    # The upstream daemon verifies these fragments byte for byte and requires
    # PID 1 to load them from /etc/systemd/system without drop-ins.
    install -m 0644 "$units"/duduclaw-isolation-selftest.service \
        "$units"/duduclaw-isolation-probe@.service "${D}${sysconfdir}/systemd/system/"
}

do_install:append() {
    install -d -m 0700 "${D}${localstatedir}/lib/duduclaw-spawnd"
    install -d "${D}${systemd_system_unitdir}/duduclaw-spawnd.service.d" \
        "${D}${nonarch_libdir}/tmpfiles.d"
    install -m 0644 "${UNPACKDIR}/spawnd-state.mount" \
        '${D}${systemd_system_unitdir}/var-lib-duduclaw\x2dspawnd.mount'
    install -m 0644 "${UNPACKDIR}/appliance-state.conf" \
        "${D}${systemd_system_unitdir}/duduclaw-spawnd.service.d/"
    install -m 0644 "${UNPACKDIR}/duduclaw-spawnd-data.conf" \
        "${D}${nonarch_libdir}/tmpfiles.d/"
}
