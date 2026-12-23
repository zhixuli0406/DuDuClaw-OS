require recipes-core/systemd/systemd.inc

inherit meson pkgconfig gettext native

DEPENDS = "gperf-native patchelf-native libcap-native libxcrypt-native util-linux-native openssl-native tpm2-tss-native python3-jinja2-native"

EXTRA_OEMESON += " \
    -Dshared-lib-tag=${PV} -Dmode=release -Dtests=false -Dman=disabled -Dbootloader=disabled \
    -Dauto_features=disabled -Dblkid=enabled -Dlibmount=enabled \
    -Dopenssl=enabled -Dtpm2=enabled \
"
# In the pinned systemd, src/measure/meson.build gates the executable on
# HAVE_BLKID, HAVE_OPENSSL and HAVE_TPM2. There is no measure Meson option.
MESON_TARGET = "systemd-measure"

do_compile:append() {
    ${B}/systemd-measure --version
}

do_install() {
    install -Dm 0755 ${B}/systemd-measure ${D}${bindir}/systemd-measure
    install -Dm 0755 ${B}/src/shared/libsystemd-shared-${PV}.so \
        ${D}${libdir}/systemd/libsystemd-shared-${PV}.so
    patchelf --set-rpath '$ORIGIN/..' ${D}${libdir}/systemd/libsystemd-shared-${PV}.so
    patchelf --set-rpath '$ORIGIN/../lib/systemd:$ORIGIN/../lib' ${D}${bindir}/systemd-measure
}
