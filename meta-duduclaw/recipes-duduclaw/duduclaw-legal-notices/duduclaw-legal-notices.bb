SUMMARY = "DuDuClaw OS legal notices, written source offer, Secure Boot installation info, and bundled third-party MIT/OFL texts"
DESCRIPTION = "${SUMMARY} — installs NOTICE, WRITTEN-OFFER.txt, \
secure-boot-installation-info.md, LICENSE-Smithay-MIT.txt, OFL-Inter.txt, \
OFL-NotoSansTC.txt, and OFL-GeistMono.txt into /usr/share/licenses/duduclaw-os/ \
on every target and live image."
HOMEPAGE = "https://github.com/zhixuli0406/DuDuClaw-OS"
LICENSE = "Apache-2.0 & MIT & OFL-1.1"
LIC_FILES_CHKSUM = " \
    file://${COMMON_LICENSE_DIR}/Apache-2.0;md5=89aea4e17d99a7cacdbeed46a0096b10 \
    file://NOTICE;md5=d2adffcb394ecd058623f1b061e984d3 \
    file://secure-boot-installation-info.md;md5=0835816e36a4bfe7ca489cd57521d83b \
    file://LICENSE-Smithay-MIT.txt;md5=022c9d8028afa544c5b285f061497949 \
    file://OFL-Inter.txt;md5=082d8cc7db39783f598b7eda8c911f9d \
    file://OFL-NotoSansTC.txt;md5=9e6561baca2756628871baf0c1e23539 \
    file://OFL-GeistMono.txt;md5=6efe721adfe42745dea84bca8783444c \
"

SRC_URI = " \
    file://NOTICE \
    file://WRITTEN-OFFER.txt \
    file://secure-boot-installation-info.md \
    file://LICENSE-Smithay-MIT.txt \
    file://OFL-Inter.txt \
    file://OFL-NotoSansTC.txt \
    file://OFL-GeistMono.txt \
"

S = "${UNPACKDIR}"

inherit allarch

do_install() {
    install -d ${D}${datadir}/licenses/duduclaw-os
    install -m 0644 ${UNPACKDIR}/NOTICE ${D}${datadir}/licenses/duduclaw-os/NOTICE
    install -m 0644 ${UNPACKDIR}/WRITTEN-OFFER.txt ${D}${datadir}/licenses/duduclaw-os/WRITTEN-OFFER.txt
    install -m 0644 ${UNPACKDIR}/secure-boot-installation-info.md ${D}${datadir}/licenses/duduclaw-os/secure-boot-installation-info.md
    install -m 0644 ${UNPACKDIR}/LICENSE-Smithay-MIT.txt ${D}${datadir}/licenses/duduclaw-os/LICENSE-Smithay-MIT.txt
    install -m 0644 ${UNPACKDIR}/OFL-Inter.txt ${D}${datadir}/licenses/duduclaw-os/OFL-Inter.txt
    install -m 0644 ${UNPACKDIR}/OFL-NotoSansTC.txt ${D}${datadir}/licenses/duduclaw-os/OFL-NotoSansTC.txt
    install -m 0644 ${UNPACKDIR}/OFL-GeistMono.txt ${D}${datadir}/licenses/duduclaw-os/OFL-GeistMono.txt
}

FILES:${PN} = "${datadir}/licenses/duduclaw-os"
