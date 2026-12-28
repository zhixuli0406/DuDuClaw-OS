#!/usr/bin/env bash
# Assemble the full public site into _site/ at the repo root.
#
#   _site/            <- website/            (zero-build static marketing site)
#   _site/docs/       <- docs-site/dist/     (Astro + Starlight documentation)
#
# The same layout is produced by .github/workflows/pages.yml; this script is
# the local equivalent so the assembly can be inspected before it is deployed.
#
# Usage:
#   scripts/build-site.sh                 # build the docs, then assemble
#   SKIP_DOCS=1 scripts/build-site.sh     # reuse an existing docs-site/dist
#   LANDING_ONLY=1 scripts/build-site.sh  # assemble the marketing site only
#
# Env:
#   DUDUCLAW_PLATFORM_DOCS  path to the platform repo's docs/ directory.
#                           Defaults to ../DuDuClaw/docs next to this repo;
#                           sync-docs.mjs fails closed if it or any required
#                           public section is missing.
#   SITE_URL                canonical site origin baked into sitemap/canonical
#                           tags. Defaults to a placeholder.
#   DOCS_BASE               URL prefix the docs are served from. Defaults to
#                           /docs (custom domain or user page); a GitHub
#                           project page needs /<repo>/docs. This only changes
#                           the URLs written into the generated HTML — the
#                           assembly below always lands in _site/docs/.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SITE_OUT="$REPO_ROOT/_site"
DOCS_DIR="$REPO_ROOT/docs-site"

if [[ ! -d "$REPO_ROOT/website" ]]; then
  echo "build-site: website/ not found at $REPO_ROOT/website" >&2
  exit 1
fi

# Exported so the docs build (and its sync step) see the same value; the two
# read it through docs-site/base.mjs, which normalises `//docs` and a trailing
# slash. Kept as one variable so the local build and CI cannot drift.
export DOCS_BASE="${DOCS_BASE:-/docs}"
echo "==> DOCS_BASE=$DOCS_BASE  (output always assembles into _site/docs/)"

if [[ "${LANDING_ONLY:-0}" != "1" ]]; then
  if [[ "${SKIP_DOCS:-0}" != "1" ]]; then
    if ! command -v npm >/dev/null 2>&1; then
      echo "build-site: npm not found — the docs site needs Node 22.23.4+ / npm." >&2
      echo "            Re-run with LANDING_ONLY=1 to assemble the marketing site only." >&2
      exit 1
    fi
    echo "==> building docs-site (npm)"
    rm -f "$DOCS_DIR/.astro/platform-source.json" "$DOCS_DIR/.astro/platform-provenance.json"
    if [[ -d "$DOCS_DIR/node_modules" ]]; then
      ( cd "$DOCS_DIR" && npm run build )
    else
      ( cd "$DOCS_DIR" && npm ci && npm run build )
    fi
  fi

  if [[ ! -d "$DOCS_DIR/dist" ]]; then
    echo "build-site: $DOCS_DIR/dist missing (run without SKIP_DOCS=1 first)" >&2
    exit 1
  fi
  if ! command -v node >/dev/null 2>&1; then
    echo "build-site: node not found — required to sanitize docs/404.html" >&2
    exit 1
  fi
  if [[ -L "$DOCS_DIR/dist/404.html" || ! -f "$DOCS_DIR/dist/404.html" ]]; then
    echo "build-site: $DOCS_DIR/dist/404.html must be a regular file" >&2
    exit 1
  fi
fi

echo "==> assembling $SITE_OUT"
rm -rf "$SITE_OUT"
mkdir -p "$SITE_OUT"

# 1. the marketing site, verbatim (website/ is never modified); omit repo-only README.md
cp -R "$REPO_ROOT/website/." "$SITE_OUT/"
rm -f "$SITE_OUT/README.md"

# 2. the docs build under /docs/ (omitted when LANDING_ONLY=1)
if [[ "${LANDING_ONLY:-0}" != "1" ]]; then
  mkdir -p "$SITE_OUT/docs"
  cp -R "$DOCS_DIR/dist/." "$SITE_OUT/docs/"

  # Starlight emits canonical, hreflang, and og:url tags pointing at non-existent
  # /docs/{,en/,ja/}404/ directories in 404.html; strip them and enforce noindex.
  node "$REPO_ROOT/scripts/404-head-links.mjs" "$SITE_OUT/docs/404.html"

  # Build pure-JS per-locale static search indexes (no WebAssembly needed).
  node "$REPO_ROOT/scripts/build-docs-search-index.mjs" "$SITE_OUT/docs" "$DOCS_BASE"

  # Extract Starlight inline scripts into SHA-256 deduplicated external files under
  # _site/docs/_astro/ and fail closed if any executable inline script remains in _site/.
  node "$REPO_ROOT/scripts/externalize-inline-scripts.mjs" "$SITE_OUT/docs" "$DOCS_BASE" "$SITE_OUT"
  python3 "$REPO_ROOT/scripts/externalize-docs-styles.py" "$SITE_OUT/docs" "$DOCS_BASE"
fi

# Multi-page landing routes and crawler-facing files live in website/ and are
# copied verbatim above. Fail loudly if any expected page or metadata file goes missing.
for f in index.html architecture.html hardware.html download.html privacy.html robots.txt sitemap.xml llms.txt llms-full.txt; do
  if [[ ! -s "$SITE_OUT/$f" ]]; then
    echo "build-site: $f missing from $SITE_OUT (expected website/$f)" >&2
    exit 1
  fi
done

# GitHub Pages must not run Jekyll over the output (Starlight emits
# directories such as _astro/ that Jekyll would drop).
touch "$SITE_OUT/.nojekyll"

# Stamp bundle-bound provenance attestation ONLY after a full sync + astro build +
# post-process run in this invocation. SKIP_DOCS=1 (reused dist) and LANDING_ONLY=1
# never emit .build-provenance.json, so verify-site-bundle.sh rejects them fail-closed.
rm -f "$SITE_OUT/.build-provenance.json"
if [[ "${LANDING_ONLY:-0}" != "1" && "${SKIP_DOCS:-0}" != "1" ]]; then
  SOURCE_INFO="$DOCS_DIR/.astro/platform-source.json"
  if [[ -L "$SOURCE_INFO" || ! -s "$SOURCE_INFO" ]]; then
    echo "build-site: missing platform source metadata at $SOURCE_INFO" >&2
    exit 1
  fi
  if [[ "${ALLOW_UNPINNED_PLATFORM_DOCS:-0}" != "1" ]]; then
    node "$REPO_ROOT/scripts/site-provenance.mjs" write "$SITE_OUT" "$SOURCE_INFO"
  else
    echo "build-site: ALLOW_UNPINNED_PLATFORM_DOCS=1 set; omitting .build-provenance.json (not deployable)"
  fi
elif [[ "${SKIP_DOCS:-0}" == "1" ]]; then
  echo "build-site: SKIP_DOCS=1 reused existing dist; omitting .build-provenance.json (not deployable)"
fi

echo "==> done"
echo "    pages : $(find "$SITE_OUT" -name '*.html' | wc -l | tr -d ' ')"
echo "    size  : $(du -sh "$SITE_OUT" | cut -f1)"
echo
echo "    preview with:  python3 -m http.server 8766 --directory $SITE_OUT"
