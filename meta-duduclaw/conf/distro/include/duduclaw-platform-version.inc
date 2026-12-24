# Embedded DuDuClaw platform version in this OS checkout.
#
# Since the 2026-09 repo split, OS release artifacts and tags use the
# independent repo-root VERSION file. This value records the platform source
# vendored into the image; it drives DISTRO_VERSION in ../duduclaw-os.conf
# and the PV of the CLI, sysd, and maintenance tools recipes. It need not
# equal VERSION.
#
# Update with scripts/sync-platform.sh <platform-version>, which checks the
# platform checkout, refreshes the source snapshots, updates this file
# and renames the platform recipes together. See docs/guides/platform-sync.md.
DUDUCLAW_PLATFORM_VERSION = "1.89.0"
