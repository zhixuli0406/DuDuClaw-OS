SUMMARY = "DuDuClaw protected update verifier and slot launcher"
DESCRIPTION = "Verifies signed protected platform releases and supervises \
update slots. The daemon binds its root:gateway-group control socket at \
/run/duduclaw-updated/control.sock with mode 0660."

require recipes-duduclaw/duduclaw-protected-daemon.inc
require duduclaw-updated-crates.inc

CARGO_BUILD_FLAGS:append = " --bin duduclaw-updated"
RDEPENDS:${PN} += "systemd curl ca-certificates duduclaw-cli"

# Supply the independently published root fingerprint via BitBake configuration.
# Empty keeps bootstrap staging disabled in the upstream verifier.
DUDUCLAW_BOOTSTRAP_ROOT_SHA256 ??= ""
export DUDUCLAW_BOOTSTRAP_ROOT_SHA256

python do_validate_bootstrap_pin() {
    import re
    pin = d.getVar("DUDUCLAW_BOOTSTRAP_ROOT_SHA256")
    if pin and (not re.fullmatch(r"[0-9a-f]{64}", pin) or pin == "0" * 64):
        bb.fatal("DUDUCLAW_BOOTSTRAP_ROOT_SHA256 must be a nonzero lowercase SHA-256 fingerprint")
}

addtask validate_bootstrap_pin before do_configure after do_patch

SYSTEMD_SERVICE:${PN} = "duduclaw-updated.service"
FILES:${PN} += "${libexecdir}/duduclaw-updated-launch"

do_install() {
    install -d "${D}${libexecdir}" "${D}${systemd_system_unitdir}"
    install -m 0755 "${B}/target/${CARGO_TARGET_SUBDIR}/duduclaw-updated" \
        "${D}${libexecdir}/duduclaw-updated-launch"
    install -m 0644 "${S}/scripts/linux-protected/updated/duduclaw-updated.service" \
        "${D}${systemd_system_unitdir}/"
}
