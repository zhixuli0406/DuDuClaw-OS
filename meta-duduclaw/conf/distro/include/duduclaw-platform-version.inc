# Embedded DuDuClaw platform version in this OS checkout.
#
# Since the 2026-09 repo split, OS release artifacts and tags use the
# independent repo-root VERSION file. This value records the platform source
# vendored into the image; it drives DISTRO_VERSION in ../duduclaw-os.conf
# and the PV of the cli and sysd recipes. It need not equal VERSION.
#
# Update with scripts/sync-platform.sh <platform-version>, which checks the
# platform checkout, refreshes the source snapshots, updates this file
# and renames the platform recipes together. See docs/guides/platform-sync.md.
#
# The -y1-bringup suffix remains separately owned in duduclaw-os.conf;
# syncing platform source must not silently change that milestone marker.
DUDUCLAW_PLATFORM_VERSION = "1.88.0"
