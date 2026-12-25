# DuDuClaw OS — Flatpak/Steam/Chromium app-carriage payload (Y14-A, 2026-08-27).
#
# Extracted verbatim from duduclaw-image-flatpak.bb's own IMAGE_INSTALL:append
# block + IMAGE_ROOTFS_EXTRA_SPACE (Y3-2..Y6-3, unchanged since) so it can be
# shared by BOTH the /data-based single-root flatpak line
# (duduclaw-image-flatpak.bb, ESP+root+data) and the A/B line
# (duduclaw-image-appliance.bb, ESP+root-A+root-B+data) without one
# `require`-ing the other's `.bb` — see
# commercial/docs/DESIGN-image-convergence-2026-08.md §2.2: this is a plain
# `IMAGE_INSTALL`/`IMAGE_ROOTFS_EXTRA_SPACE` data file, no `inherit`/
# `WKS_FILE`, so it carries no partition-layout assumption at all and is
# safe to `require` from either partflags branch.
#
# dbus: flatpak's own SystemHelper D-Bus activation AND the D-Bus session
# bus the kiosk launch wrapper needs (research spike §1.2 point 1 --
# "D-Bus session bus 從錦上添花升級為地基" once the kiosk fallback itself
# is Flatpak Chromium). Not pulled in transitively by core-image-minimal.
#
# flatpak/bubblewrap/ostree: three of the four-piece carriage set, all
# resolved from meta-oe (see kas pin-rationale comment).
#
# xdg-desktop-portal is DELIBERATELY DROPPED from this milestone -- a real
# build-time discovery, not the original plan: `bitbake -e` failed with
# "Nothing PROVIDES 'pipewire'" (xdg-desktop-portal_1.20.4.bb's DEPENDS is
# unconditional -- json-glib/glib-2.0/flatpak/libportal/geoclue/pipewire/
# fuse3, no PACKAGECONFIG gate to drop pipewire). `pipewire` lives in
# meta-multimedia, a DIFFERENT meta-openembedded sublayer than meta-oe (one
# hand-checked via GitHub code search against the pinned commit, same as
# every other version claim in this layer). Pulling in a second sublayer
# just to satisfy a portal-frontend build dependency is not worth it for
# THIS milestone: the research spike (flatpak-carrier-2026-08.md §2.2)
# already proved the kiosk path works with ZERO portal packages installed
# ("全程零 xdg-desktop-portal / xdg-desktop-portal-gtk 安裝"). Tracked as
# follow-up (add meta-multimedia, or find/patch a pipewire-free
# PACKAGECONFIG path) whenever a real desktop-portal consumer (file
# choosers, screen share) actually needs it -- not blocking this
# milestone's own scope (kiosk mechanism + OS permission foundation).
#
# duduclaw-polkit-flatpak: this layer's own OS-side permission rule (item 4
# of the Y3-2 ticket) -- see that recipe for the full reasoning on why it
# does not just reuse flatpak's stock wheel-group rule unchanged.
#
# duduclaw-steam-devices (Y5-2): host-side udev rule Steam's Flatpak
# wrapper's check_device_perms() actually requires (/dev/uinput
# group=input) -- see that recipe for the full one-hand-verified reasoning.
#
# Online-only Flathub installation (H-03 Option A): no offline OSTree repo or
# .codecs-extra extension is pre-bundled in the image. duduclaw-flatpak-setup
# registers the /data/flatpak named installation and the online Flathub remote
# so users install Flatpak apps (Chromium, LibreOffice, Steam, etc.) on demand.
IMAGE_INSTALL:append = " \
    dbus \
    flatpak \
    bubblewrap \
    ostree \
    duduclaw-polkit-flatpak \
    duduclaw-flatpak-kiosk-verify \
    duduclaw-steam-devices \
    duduclaw-flatpak-setup \
"

# Disk headroom for single-root flatpak images (unused to auto-size fixed A/B
# slots, which rely on DUDUCLAW_AB_SLOT_SIZE_MB). Kept at 4 GiB (KB units) as
# working space for Flatpak checkout/staging on single-root verification images.
IMAGE_ROOTFS_EXTRA_SPACE = "4194304"
