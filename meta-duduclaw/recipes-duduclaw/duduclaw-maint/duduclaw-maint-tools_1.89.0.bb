SUMMARY = "Restricted DuDuClaw maintenance menu and root helper"
HOMEPAGE = "https://github.com/zhixuli0406/DuDuClaw-OS"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://LICENSE;md5=661a8281a2824261a4f61e91bc3ebd35"

inherit cargo pkgconfig
DEPENDS += "openssl cmake-native"

# Build the maintenance tools against the matching CLI dependencies in this
# recipe's own unpack tree. The CLI recipe and its snapshot are independent.
FILESEXTRAPATHS:prepend := "${THISDIR}/../duduclaw-cli/files:"
SRC_URI = "file://duduclaw-cli-src \
           file://duduclaw-maint-tools;subdir=duduclaw-cli-src/crates \
           file://maintenance-workspace.patch \
           git://github.com/varunkotte6/ucci;protocol=https;nobranch=1;name=ucci;subpath=rust;destsuffix=ucci"
SRCREV_ucci = "80cd2319cc2b41e3a5c35a64acd6b5dcbf5c217b"
require recipes-duduclaw/duduclaw-cli/duduclaw-cli-crates.inc

S = "${UNPACKDIR}/duduclaw-cli-src"
CARGO_SRC_DIR = "crates/duduclaw-maint-tools"
CARGO_LOCK_PATH = "${S}/Cargo.lock"
CARGO_BUILD_FLAGS:append = " -j 1"
export OPENSSL_NO_VENDOR = "1"
export CMAKE_BUILD_PARALLEL_LEVEL = "1"
export CARGO_PROFILE_RELEASE_STRIP = "none"

do_install() {
    install -d "${D}${libexecdir}/duduclaw"
    install -m 0755 "${B}/target/${CARGO_TARGET_SUBDIR}/duduclaw-maint-shell" \
        "${D}${libexecdir}/duduclaw/maint-shell"
    install -m 0700 "${B}/target/${CARGO_TARGET_SUBDIR}/duduclaw-maint-helper" \
        "${D}${libexecdir}/duduclaw/maint-helper"
}

FILES:${PN} = "${libexecdir}/duduclaw/maint-shell ${libexecdir}/duduclaw/maint-helper"
RDEPENDS:${PN} = "systemd iproute2 procps coreutils"

# Native Cargo dependencies embed paths from WORKDIR outside S and B.
CFLAGS:append = " -ffile-prefix-map=${WORKDIR}=${TARGET_DBGSRC_DIR}"
CXXFLAGS:append = " -ffile-prefix-map=${WORKDIR}=${TARGET_DBGSRC_DIR}"
