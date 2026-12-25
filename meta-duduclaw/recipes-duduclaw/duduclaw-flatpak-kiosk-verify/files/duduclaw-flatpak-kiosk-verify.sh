#!/usr/bin/env bash
# duduclaw-flatpak-kiosk-verify.sh — Y3-2 "first light" verification that
# DuDuClaw OS's Yocto-built environment can run Flatpak-packaged apps under a
# plain systemd SYSTEM service (no logind session). This is a standalone
# VERIFICATION script, not the production kiosk launcher: duduclaw-comp/
# duduclaw-shell have no Yocto recipe yet (Y2-3 status table), so there is
# no real compositor to hand Chromium a Wayland socket. It runs Chromium's
# own --headless=new path instead, exactly matching the already-validated
# methodology in research/native-os-2026-08/flatpak-carrier-2026-08.md §2
# (the same flags, the same dbus-run-session wrapper, the same "systemd
# service not manual shell" discipline) — first light for the mechanism,
# not for the pixels.
#
# Ticket: Y3-2. See meta-duduclaw/recipes-duduclaw/duduclaw-flatpak-kiosk-
# verify/duduclaw-flatpak-kiosk-verify.bb for the systemd unit this runs
# under and duduclaw-polkit-flatpak/ for the OS-side permission rule that
# lets this run without an interactive polkit prompt.
#
# Shipping images use online Flathub only (H-03 Option A; no offline Flatpak
# OSTree repository is bundled under /opt/duduclaw-flatpak-offline-repo).
# Both Chromium (org.chromium.Chromium, verified via --headless=new --dump-dom)
# and LibreOffice (org.libreoffice.LibreOffice, verified via --headless --cat)
# are installed on demand from the online Flathub remote (`flathub`) after a
# fail-closed check confirming no offline repository directory is present.

set -uo pipefail

log() { echo "duduclaw-flatpak-kiosk-verify: $*" >&2; }

# Directory comes from the systemd unit's LogsDirectory=, writable by the
# unprivileged User= that unit runs this script as (plain /var/log is
# root:root 0755 and would not be).
RESULT_FILE=/var/log/duduclaw-flatpak-kiosk-verify/duduclaw-flatpak-kiosk-verify.result
INSTALLATION=verify
INSTALL_PATH=/var/lib/duduclaw-flatpak-verify
PROFILE_DIR="$INSTALL_PATH/chromium-profile"
# LIBREOFFICE_PROFILE_DIR is deliberately a SUBDIRECTORY of
# LIBREOFFICE_TEST_DIR, not a sibling under $INSTALL_PATH -- the `flatpak
# run --filesystem=` override further down grants access to exactly ONE
# directory tree, and this script must not depend on org.libreoffice.
# LibreOffice's own Flathub manifest happening to declare broader access
# (e.g. `--filesystem=home`) that may or may not resolve to anything
# writable for this nologin service account's unset/empty $HOME.
LIBREOFFICE_TEST_DIR="$INSTALL_PATH/libreoffice-verify"
LIBREOFFICE_PROFILE_DIR="$LIBREOFFICE_TEST_DIR/profile"
DASHBOARD_URL="http://127.0.0.1:18789/"
CHROMIUM_APP_ID="${DUDUCLAW_VERIFY_APP_ID:-org.chromium.Chromium}"
LIBREOFFICE_APP_ID="${DUDUCLAW_VERIFY_LIBREOFFICE_APP_ID:-org.libreoffice.LibreOffice}"
# Every app this script installs + verifies, in the order they should be
# attempted. Both go through the identical offline/network install loop
# below; each then gets its OWN functional launch check further down (a
# browser and a productivity suite cannot share one check).
APP_IDS=("$CHROMIUM_APP_ID" "$LIBREOFFICE_APP_ID")

# Conservative floor: refuse to attempt a real live-network install below
# this much free space on the partition the named installation lives on.
# Chromium (~2.4 GiB) + LibreOffice (~1.1 GiB, sharing org.freedesktop.Platform)
# require ~3.5 GiB uncompressed OSTree objects plus working headroom. This is
# a disk-safety gate, not a functional requirement of flatpak itself.
MIN_FREE_KB_FOR_APPS=$((5 * 1024 * 1024))

: > "$RESULT_FILE"
record() {
    echo "$1" | tee -a "$RESULT_FILE" >&2
}

mkdir -p "$INSTALL_PATH" "$PROFILE_DIR" "$LIBREOFFICE_PROFILE_DIR" "$LIBREOFFICE_TEST_DIR"

# ── D-Bus session bus ────────────────────────────────────────────────────
# Load-bearing, not optional — research spike §1.3/§2.2: a zero-D-Bus
# `flatpak run` fails outright (exit 1, "Cannot autolaunch D-Bus without
# X11 $DISPLAY"), confirmed by a NEGATIVE control in the same spike. This
# unit is a plain systemd SYSTEM service (Type=oneshot, no User= session,
# no logind) — exactly the "無 logind 的 systemd 服務" shape the Y3-2
# ticket calls out. Re-exec the ENTIRE script under dbus-run-session so
# every flatpak call below shares one session bus, mirroring
# appliance/mkosi.extra/usr/local/sbin/duduclaw-kiosk-launch.sh's own
# wrapper (the research doc's explicit recommendation: reuse this exact
# pattern verbatim, not reinvent it).
if [[ -z "${DUDUCLAW_VERIFY_DBUS_ACTIVE:-}" ]]; then
    if ! command -v dbus-run-session >/dev/null 2>&1; then
        record "FAIL dbus-run-session-missing"
        exit 1
    fi
    export DUDUCLAW_VERIFY_DBUS_ACTIVE=1
    log "re-exec under dbus-run-session"
    exec dbus-run-session -- "$0" "$@"
fi
record "PASS dbus-run-session-active DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unset}"

# ── Named installation ───────────────────────────────────────────────────
# /etc/flatpak/installations.d/${INSTALLATION}.conf ships from this
# recipe's do_install (Path=/var/lib/duduclaw-flatpak-verify — deliberately
# NOT /data/flatpak: this Yocto line has no /data persistent partition yet,
# H3-line A/B+/data work is appliance-line-specific and not ported here —
# tracked as follow-up once the Yocto line grows its own atomic-update
# storage layout).
if ! flatpak --installation="$INSTALLATION" remotes >/dev/null 2>&1; then
    record "FAIL named-installation-not-registered ($INSTALLATION)"
    exit 1
fi
record "PASS named-installation-registered"

# ── Online Flathub path (H-03 Option A) ─────────────────────────────────
# Shipping DuDuClaw OS images no longer bundle an offline Flatpak OSTree repo
# under /opt/duduclaw-flatpak-offline-repo. Fail closed if a stale offline
# repo directory is somehow present, then install apps on demand from the
# online Flathub remote.
if [[ -e /opt/duduclaw-flatpak-offline-repo ]]; then
    record "FAIL unexpected-offline-flatpak-repo path=/opt/duduclaw-flatpak-offline-repo"
    exit 1
fi
record "PASS offline-flatpak-repo-absent"

if ! flatpak --installation="$INSTALLATION" remote-list --columns=name 2>/dev/null | grep -qxF "flathub"; then
    log "adding flathub remote"
    if ! flatpak --installation="$INSTALLATION" remote-add --if-not-exists \
        flathub https://flathub.org/repo/flathub.flatpakrepo 2>&1 | tee -a "$RESULT_FILE" >&2; then
        record "FAIL remote-add-flathub"
        exit 1
    fi
fi
if ! flatpak --installation="$INSTALLATION" remote-list --columns=name 2>/dev/null | grep -qxF "flathub"; then
    record "FAIL flathub-remote-missing"
    exit 1
fi
record "PASS flathub-remote-present"

# ── Disk-safety gate before a multi-GB live download ────────────────────
free_kb=$(df -Pk "$INSTALL_PATH" | awk 'NR==2 {print $4}')
if [[ -z "$free_kb" || "$free_kb" -lt "$MIN_FREE_KB_FOR_APPS" ]]; then
    record "SKIP apps-install-disk-budget free_kb=${free_kb:-unknown} floor_kb=$MIN_FREE_KB_FOR_APPS apps=${APP_IDS[*]}"
    record "PARTIAL — see result file: mechanism (D-Bus + named install + remote) verified, live fetch skipped for disk safety"
    exit 0
fi
record "PASS disk-budget free_kb=$free_kb"

# ── Install (or reuse) each app from online Flathub ─────────────────────
for app_id in "${APP_IDS[@]}"; do
    if ! flatpak --installation="$INSTALLATION" info "$app_id" >/dev/null 2>&1; then
        log "installing $app_id (this downloads real content — see disk-budget gate above)"
        if ! flatpak --installation="$INSTALLATION" install -y --noninteractive \
            flathub "$app_id" 2>&1 | tee -a "$RESULT_FILE" >&2; then
            record "FAIL flatpak-install $app_id"
            exit 1
        fi
    fi
    record "PASS flatpak-install $app_id"
done

# ── Chromium: --kiosk launch against the real dashboard ─────────────────
# --headless=new/--disable-gpu/--no-sandbox: this milestone has no
# compositor to hand Chromium a real display (comp/shell not yet built on
# this line) — same headless substitution the research spike used to prove
# the mechanism (dbus wiring, argv passthrough, sandbox/profile behavior)
# independent of GPU/display availability. --kiosk and --user-data-dir=
# are the two flags actually named in the ticket; --dump-dom gives a
# deterministic, scriptable success signal (non-empty rendered DOM) instead
# of just an exit code, which --kiosk alone would not.
log "launching $CHROMIUM_APP_ID --kiosk against $DASHBOARD_URL"
dom_output="$(flatpak --installation="$INSTALLATION" run "$CHROMIUM_APP_ID" \
    --headless=new --disable-gpu --no-sandbox \
    --kiosk \
    --user-data-dir="$PROFILE_DIR" \
    --dump-dom "$DASHBOARD_URL" 2>>"$RESULT_FILE")"
run_rc=$?

if [[ $run_rc -ne 0 ]]; then
    record "FAIL chromium-kiosk-run rc=$run_rc"
    exit 1
fi

if [[ -z "$dom_output" ]]; then
    record "FAIL chromium-kiosk-run empty-dom"
    exit 1
fi

# A dashboard page (even pre-JS-hydration) is expected to at least carry
# its own <html>/<head> skeleton — this is the same "did it actually
# render something, not just exit 0" bar the research spike used for
# about:blank (`<html><head></head><body></body></html>`). We additionally
# require the DOM NOT be that literal empty-page string, since that would
# mean Chromium reached --dump-dom successfully but never actually loaded
# $DASHBOARD_URL (e.g. gateway not listening yet).
if [[ "$dom_output" == "<html><head></head><body></body></html>" ]]; then
    record "FAIL chromium-kiosk-run dashboard-not-loaded (got the empty-page skeleton, same as about:blank)"
    exit 1
fi

record "PASS chromium-kiosk-run dom_bytes=${#dom_output}"

# ── LibreOffice: headless --cat real-document-processing check (Y14-B) ──
# Chromium's functional bar is "rendered a real page's DOM"; LibreOffice
# has no DOM to dump, so the equivalent bar here is "actually processed a
# real document and produced real output" — `--cat` (soffice's own flag,
# per LibreOffice's official start_parameters help page: "Applies filter
# 'txt:Text' ... and dump text content to console (implies --headless)")
# feeds a known input file through LibreOffice's real text-filter pipeline
# and prints the result to stdout, which this script then checks for the
# exact marker string — a stronger signal than `--version` (which would
# only prove the binary starts, not that it can actually process a
# document) or a bare exit-code check (which `--headless --cat` on a
# missing/unreadable file can still return 0 for in some LibreOffice
# versions).
#
# `--filesystem=$LIBREOFFICE_TEST_DIR` on `flatpak run` (documented flatpak
# CLI option, NOT the xdg-desktop-portal path this milestone deliberately
# excludes — see duduclaw-image-flatpak.bb's own comment for why) grants
# the sandbox read/write access to exactly this one host directory so the
# input file is actually visible inside the sandbox without a portal.
# `-env:UserInstallation=file://...` (LibreOffice's own documented
# bootstrap-variable syntax, same start_parameters help page) redirects
# LibreOffice's user profile into that same directory — this service
# account has no real, writable $HOME (`--no-create-home`, `/sbin/nologin`
# in duduclaw-flatpak-kiosk-verify.bb's USERADD_PARAM), and LibreOffice's
# default profile location resolution would otherwise fail or wander into
# an unwritable path.
libreoffice_marker="DUDUCLAW_LIBREOFFICE_VERIFY_MARKER_$$"
libreoffice_input="$LIBREOFFICE_TEST_DIR/verify-input.txt"
printf '%s\n' "$libreoffice_marker" > "$libreoffice_input"

log "launching $LIBREOFFICE_APP_ID --cat against $libreoffice_input"
cat_output="$(flatpak --installation="$INSTALLATION" run \
    --filesystem="$LIBREOFFICE_TEST_DIR" \
    "$LIBREOFFICE_APP_ID" \
    "-env:UserInstallation=file://$LIBREOFFICE_PROFILE_DIR" \
    --cat "$libreoffice_input" 2>>"$RESULT_FILE")"
run_rc=$?

if [[ $run_rc -ne 0 ]]; then
    record "FAIL libreoffice-cat-run rc=$run_rc"
    exit 1
fi

if [[ -z "$cat_output" ]]; then
    record "FAIL libreoffice-cat-run empty-output"
    exit 1
fi

# Require the EXACT marker back out, not just "some non-empty output" —
# the same "did it actually process THIS input, not silently no-op or echo
# a cached/stale result" bar as Chromium's not-the-empty-skeleton check
# above.
if [[ "$cat_output" != *"$libreoffice_marker"* ]]; then
    record "FAIL libreoffice-cat-run marker-not-found output_bytes=${#cat_output}"
    exit 1
fi

record "PASS libreoffice-cat-run output_bytes=${#cat_output}"
record "OVERALL PASS"
exit 0
