#!/usr/bin/env bash
# Fail-closed pre-deploy bundle verification gate for _site/.
# Rejects LANDING_ONLY, ALLOW_UNPINNED_PLATFORM_DOCS, missing/unverified
# platform provenance attestation, incomplete docs trees, missing referenced
# CSS/JS assets, missing sitemap/search-index target pages, missing locale
# docs/search indexes, leaked README.md, invalid 404 metadata, or inline scripts.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SITE_DIR="${1:-$ROOT/_site}"
DOCS_BASE="${DOCS_BASE:-/docs}"
MIN_HTML_PAGES="${MIN_HTML_PAGES:-400}"
MIN_LOCALE_DOCS_PAGES="${MIN_LOCALE_DOCS_PAGES:-150}"

if [[ "${LANDING_ONLY:-0}" == "1" ]]; then
  echo "verify-site-bundle: refusing LANDING_ONLY=1 bundle for deployment" >&2
  exit 1
fi

if [[ "${ALLOW_UNPINNED_PLATFORM_DOCS:-0}" == "1" ]]; then
  echo "verify-site-bundle: refusing ALLOW_UNPINNED_PLATFORM_DOCS=1 bundle for deployment" >&2
  exit 1
fi

if [[ ! -d "$SITE_DIR" ]]; then
  echo "verify-site-bundle: site directory missing: $SITE_DIR" >&2
  exit 1
fi

if [[ -e "$SITE_DIR/README.md" ]]; then
  echo "verify-site-bundle: repository-only README.md leaked into $SITE_DIR" >&2
  exit 1
fi

required_files=(
  ".build-provenance.json"
  "index.html"
  "architecture.html"
  "hardware.html"
  "download.html"
  "privacy.html"
  "robots.txt"
  "sitemap.xml"
  "llms.txt"
  "llms-full.txt"
  "plausible-init.js"
  "assets/js/theme-init.js"
  "assets/js/os-interactive.js"
  "assets/js/analytics-events.js"
  "docs/index.html"
  "docs/en/index.html"
  "docs/ja/index.html"
  "docs/404.html"
  "docs/sitemap-index.xml"
  "docs/sitemap-0.xml"
  "docs/search-index-zh-TW.json"
  "docs/search-index-en.json"
  "docs/search-index-ja.json"
)

for rel in "${required_files[@]}"; do
  if [[ -L "$SITE_DIR/$rel" || ! -s "$SITE_DIR/$rel" ]]; then
    echo "verify-site-bundle: missing or empty required artifact: $rel" >&2
    exit 1
  fi
done

html_count="$(find "$SITE_DIR" -type f -name '*.html' | wc -l | tr -d ' ')"
if (( html_count < MIN_HTML_PAGES )); then
  echo "verify-site-bundle: expected at least $MIN_HTML_PAGES HTML pages (full site + docs), found $html_count" >&2
  exit 1
fi

for page in "index.html" "architecture.html" "hardware.html" "download.html" "privacy.html" "docs/index.html" "docs/en/index.html" "docs/ja/index.html" "docs/404.html"; do
  if ! grep -Fq 'https://plausible.io/js/pa-em1GzaJ2tKQDemmm0Ac5j.js' "$SITE_DIR/$page"; then
    echo "verify-site-bundle: missing Plausible script in $page" >&2
    exit 1
  fi
  if ! grep -Fq 'plausible-init.js' "$SITE_DIR/$page"; then
    echo "verify-site-bundle: missing same-origin plausible-init.js in $page" >&2
    exit 1
  fi
  if ! grep -Fq 'assets/js/analytics-events.js' "$SITE_DIR/$page"; then
    echo "verify-site-bundle: missing same-origin assets/js/analytics-events.js in $page" >&2
    exit 1
  fi
done

for docs_page in "docs/index.html" "docs/en/index.html" "docs/ja/index.html"; do
  if ! grep -Fq 'site-link-download' "$SITE_DIR/$docs_page" || \
     ! grep -Fq 'download.html' "$SITE_DIR/$docs_page" || \
     ! grep -Fq 'data-track-event="cta_primary_click"' "$SITE_DIR/$docs_page"; then
    echo "verify-site-bundle: missing tracked SiteLink download CTA in $docs_page" >&2
    exit 1
  fi
done

for excluded_docs in "docs/guides/desktop-unblock" "docs/en/guides/desktop-unblock" "docs/ja/guides/desktop-unblock"; do
  if [[ -e "$SITE_DIR/$excluded_docs" ]]; then
    echo "verify-site-bundle: excluded internal docs route leaked into $SITE_DIR/$excluded_docs" >&2
    exit 1
  fi
done

for sec_page in "docs/os/security/index.html" "docs/en/os/security/index.html" "docs/ja/os/security/index.html"; do
  if [[ -f "$SITE_DIR/$sec_page" ]]; then
    if grep -Eiq 'info@|mailto:' "$SITE_DIR/$sec_page"; then
      echo "verify-site-bundle: email or mailto leak found in $sec_page" >&2
      exit 1
    fi
  fi
done

if ! grep -Fq 'content="noindex, nofollow"' "$SITE_DIR/docs/404.html"; then
  echo "verify-site-bundle: docs/404.html missing noindex, nofollow meta" >&2
  exit 1
fi

if grep -Eq 'rel="(canonical|alternate)"[^>]*\/404\/|property="og:url"' "$SITE_DIR/docs/404.html"; then
  echo "verify-site-bundle: docs/404.html still contains invalid canonical/hreflang/og:url metadata" >&2
  exit 1
fi

node - "$SITE_DIR" "$ROOT/scripts/externalize-inline-scripts.mjs" "$ROOT/scripts/site-provenance.mjs" "$DOCS_BASE" "$MIN_LOCALE_DOCS_PAGES" <<'EOF'
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [siteDirArg, inlineHelperPath, provenanceHelperPath, rawDocsBase, minLocaleArg] = process.argv.slice(2);
const siteDir = path.resolve(siteDirArg);
const minLocalePages = Number.parseInt(minLocaleArg, 10);
const { findExecutableInlineScripts } = await import(pathToFileURL(inlineHelperPath).href);
const { verifyBuildProvenance } = await import(pathToFileURL(provenanceHelperPath).href);

const docsBase = `/${rawDocsBase || '/docs'}`.replace(/\/{2,}/gu, '/').replace(/\/+$/u, '') || '/docs';
const siteRootPrefix = docsBase.replace(/\/docs$/u, '') === '/' ? '' : docsBase.replace(/\/docs$/u, '');

// 1. Validate path-free platform docs provenance attestation AND recompute sorted SHA-256 bundleDigest
let provenance;
try {
  provenance = verifyBuildProvenance(siteDir);
} catch (err) {
  console.error(`verify-site-bundle: ${err.message}`);
  process.exit(1);
}

function walkHtml(dir, acc = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const abs = path.join(dir, entry.name);
    if (entry.isDirectory()) walkHtml(abs, acc);
    else if (entry.isFile() && entry.name.endsWith('.html')) acc.push(abs);
  }
  return acc;
}

const ASSET_TAG_RE =
  /<!--[\s\S]*?-->|<template\b[^>]*>[\s\S]*?<\/template>|<script\b([^>]*)>[\s\S]*?<\/script>|<style\b[^>]*>[\s\S]*?<\/style>|<link\b([^>]*)>/giu;

function readAttr(attrs, name) {
  const m = attrs.match(
    new RegExp(`(?:^|\\s)${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'=<>\`]+))`, 'iu'),
  );
  return m ? (m[1] ?? m[2] ?? m[3] ?? null) : null;
}

function mapUrlPathToSitePath(urlPathname) {
  const decoded = decodeURIComponent(urlPathname);
  let candidate;
  if (decoded === docsBase || decoded.startsWith(`${docsBase}/`)) {
    const rest = decoded.slice(docsBase.length).replace(/^\/+/u, '');
    candidate = path.resolve(siteDir, 'docs', rest);
  } else if (siteRootPrefix && (decoded === siteRootPrefix || decoded.startsWith(`${siteRootPrefix}/`))) {
    const rest = decoded.slice(siteRootPrefix.length).replace(/^\/+/u, '');
    candidate = path.resolve(siteDir, rest);
  } else {
    candidate = path.resolve(siteDir, decoded.replace(/^\/+/u, ''));
  }

  if (candidate !== siteDir && !candidate.startsWith(`${siteDir}${path.sep}`)) {
    return { escaped: true, candidate };
  }
  return { escaped: false, candidate };
}

function resolvePageFileForPathname(urlPathname) {
  const mapped = mapUrlPathToSitePath(urlPathname);
  if (mapped.escaped) return mapped;
  const target =
    urlPathname.endsWith('/') || path.extname(mapped.candidate) === ''
      ? path.join(mapped.candidate, 'index.html')
      : mapped.candidate;
  if (target !== siteDir && !target.startsWith(`${siteDir}${path.sep}`)) {
    return { escaped: true, candidate: target };
  }
  return { escaped: false, candidate: target };
}

function resolveSameOriginAsset(rawRef, htmlFile) {
  const trimmed = rawRef.trim();
  if (!trimmed || /^(https?:|\/\/|data:|blob:|mailto:|tel:|#)/iu.test(trimmed)) {
    return null;
  }
  const clean = trimmed.split(/[?#]/u, 1)[0];
  if (!clean) return null;

  if (clean.startsWith('/')) {
    return mapUrlPathToSitePath(clean);
  }
  const candidate = path.resolve(path.dirname(htmlFile), clean);
  if (candidate !== siteDir && !candidate.startsWith(`${siteDir}${path.sep}`)) {
    return { escaped: true, candidate };
  }
  return { escaped: false, candidate };
}

function assertRegularNonEmptyFile(filePath) {
  let stat;
  try {
    stat = fs.lstatSync(filePath);
  } catch {
    return false;
  }
  return stat.isFile() && !stat.isSymbolicLink() && stat.size > 0;
}

// 2. Scan all HTML files for inline scripts, SmartScreen bypass phrasing, docs analytics script injection, locale page counts, and JS/CSS asset references
const SMARTSCREEN_BYPASS_RE =
  /(?:\brun\s+anyway\b|仍要執行|仍要执行|其他資訊[\s\S]{0,40}(?:仍要)?執行|詳細資訊[\s\S]{0,40}仍要執行|詳細情報[\s\S]{0,40}(?:このまま|そのまま)?実行|smartscreen[\s\S]{0,240}(?:more\s+info|run\s+anyway|其他資訊|仍要執行|仍要执行|詳細情報|このまま実行))/iu;
const htmlFiles = walkHtml(siteDir).sort();
const inlineViolations = [];
const smartscreenViolations = [];
const missingDocsAnalytics = [];
const missingAssets = [];
const localeCounts = { 'zh-TW': 0, en: 0, ja: 0 };
let checkedAssetRefs = 0;

for (const file of htmlFiles) {
  const relPosix = path.relative(siteDir, file).split(path.sep).join('/');
  const html = fs.readFileSync(file, 'utf8');

  const foundInline = findExecutableInlineScripts(html);
  if (foundInline.length > 0) {
    inlineViolations.push(`${relPosix} (${foundInline.length})`);
  }

  const bypassMatch = html.match(SMARTSCREEN_BYPASS_RE);
  if (bypassMatch) {
    smartscreenViolations.push(`${relPosix} (${bypassMatch[0].replace(/\s+/gu, ' ').slice(0, 60)})`);
  }

  if (relPosix.startsWith('docs/') && relPosix !== 'docs/404.html') {
    const docsRel = relPosix.slice('docs/'.length);
    if (docsRel === 'en/index.html' || docsRel.startsWith('en/')) localeCounts.en += 1;
    else if (docsRel === 'ja/index.html' || docsRel.startsWith('ja/')) localeCounts.ja += 1;
    else localeCounts['zh-TW'] += 1;
  }

  let hasAnalyticsScript = false;
  for (const match of html.matchAll(ASSET_TAG_RE)) {
    const token = match[0];
    const lower = token.toLowerCase();
    let ref = null;
    if (lower.startsWith('<script')) {
      ref = readAttr(match[1] || '', 'src');
      if (ref && /(?:^|\/)assets\/js\/analytics-events\.js(?:[?#]|$)/u.test(ref)) {
        hasAnalyticsScript = true;
      }
    } else if (lower.startsWith('<link')) {
      const attrs = match[2] || '';
      const rel = (readAttr(attrs, 'rel') || '').toLowerCase().split(/\s+/u);
      if (rel.includes('stylesheet')) {
        ref = readAttr(attrs, 'href');
      }
    }
    if (!ref) continue;
    const resolved = resolveSameOriginAsset(ref, file);
    if (!resolved) continue;
    checkedAssetRefs += 1;
    if (resolved.escaped) {
      missingAssets.push(`${relPosix} -> ${ref} (escapes site root)`);
      continue;
    }
    if (!assertRegularNonEmptyFile(resolved.candidate)) {
      missingAssets.push(`${relPosix} -> ${ref} (missing ${path.relative(siteDir, resolved.candidate)})`);
    }
  }

  if (relPosix.startsWith('docs/') && !hasAnalyticsScript) {
    missingDocsAnalytics.push(relPosix);
  }
}

if (inlineViolations.length > 0) {
  console.error(`verify-site-bundle: executable inline scripts found: ${inlineViolations.slice(0, 10).join(', ')}`);
  process.exit(1);
}

if (smartscreenViolations.length > 0) {
  console.error(
    `verify-site-bundle: Windows SmartScreen bypass wording found (${smartscreenViolations.length}): ${smartscreenViolations.slice(0, 10).join('; ')}`,
  );
  process.exit(1);
}

if (missingDocsAnalytics.length > 0) {
  console.error(
    `verify-site-bundle: docs HTML missing external analytics-events.js (${missingDocsAnalytics.length}): ${missingDocsAnalytics.slice(0, 10).join(', ')}`,
  );
  process.exit(1);
}

if (missingAssets.length > 0) {
  console.error(`verify-site-bundle: missing referenced JS/CSS assets (${missingAssets.length}): ${missingAssets.slice(0, 10).join('; ')}`);
  process.exit(1);
}

// 3. Verify every URL in sitemap.xml and docs/sitemap-0.xml resolves to an existing HTML page
function extractLocUrls(xmlPath) {
  const xml = fs.readFileSync(xmlPath, 'utf8');
  return [...xml.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/giu)].map((m) => m[1].trim());
}

const missingSitemapPages = [];
let checkedSitemapUrls = 0;

for (const sitemapRel of ['sitemap.xml', 'docs/sitemap-0.xml']) {
  const locs = extractLocUrls(path.join(siteDir, sitemapRel));
  if (locs.length === 0) {
    console.error(`verify-site-bundle: ${sitemapRel} contains zero <loc> entries`);
    process.exit(1);
  }
  for (const loc of locs) {
    let pathname;
    try {
      pathname = new URL(loc).pathname;
    } catch {
      missingSitemapPages.push(`${sitemapRel} -> invalid URL ${loc}`);
      continue;
    }
    checkedSitemapUrls += 1;
    const resolved = resolvePageFileForPathname(pathname);
    if (resolved.escaped || !assertRegularNonEmptyFile(resolved.candidate)) {
      missingSitemapPages.push(`${sitemapRel} -> ${loc} (missing ${path.relative(siteDir, resolved.candidate)})`);
    }
  }
}

const sitemapIndexLocs = extractLocUrls(path.join(siteDir, 'docs', 'sitemap-index.xml'));
for (const loc of sitemapIndexLocs) {
  let pathname;
  try {
    pathname = new URL(loc).pathname;
  } catch {
    missingSitemapPages.push(`docs/sitemap-index.xml -> invalid URL ${loc}`);
    continue;
  }
  const resolved = mapUrlPathToSitePath(pathname);
  if (resolved.escaped || !assertRegularNonEmptyFile(resolved.candidate)) {
    missingSitemapPages.push(`docs/sitemap-index.xml -> ${loc} (missing ${path.relative(siteDir, resolved.candidate)})`);
  }
}

if (missingSitemapPages.length > 0) {
  console.error(
    `verify-site-bundle: missing sitemap target pages (${missingSitemapPages.length}): ${missingSitemapPages.slice(0, 10).join('; ')}`,
  );
  process.exit(1);
}

// 4. Verify per-locale docs counts and every single URL in all three search index JSON files
const missingSearchPages = [];
let checkedSearchUrls = 0;

for (const locale of ['zh-TW', 'en', 'ja']) {
  if (localeCounts[locale] < minLocalePages) {
    console.error(
      `verify-site-bundle: locale ${locale} has only ${localeCounts[locale]} docs pages (expected >= ${minLocalePages})`,
    );
    process.exit(1);
  }
  const indexRel = `docs/search-index-${locale}.json`;
  const parsed = JSON.parse(fs.readFileSync(path.join(siteDir, indexRel), 'utf8'));
  if (!Array.isArray(parsed) || parsed.length < minLocalePages) {
    console.error(
      `verify-site-bundle: search index ${indexRel} has ${Array.isArray(parsed) ? parsed.length : 'invalid'} entries (expected >= ${minLocalePages})`,
    );
    process.exit(1);
  }
  if (parsed.length !== localeCounts[locale]) {
    console.error(
      `verify-site-bundle: search index ${indexRel} count (${parsed.length}) does not match locale HTML count (${localeCounts[locale]})`,
    );
    process.exit(1);
  }
  for (const entry of parsed) {
    if (!entry || typeof entry.u !== 'string' || !entry.u.startsWith('/')) {
      missingSearchPages.push(`${indexRel} -> invalid entry URL ${JSON.stringify(entry?.u)}`);
      continue;
    }
    checkedSearchUrls += 1;
    const resolved = resolvePageFileForPathname(entry.u);
    if (resolved.escaped || !assertRegularNonEmptyFile(resolved.candidate)) {
      missingSearchPages.push(`${indexRel} -> ${entry.u} (missing ${path.relative(siteDir, resolved.candidate)})`);
    }
  }
}

if (missingSearchPages.length > 0) {
  console.error(
    `verify-site-bundle: missing search-index target pages (${missingSearchPages.length}): ${missingSearchPages.slice(0, 10).join('; ')}`,
  );
  process.exit(1);
}

console.log(
  `verify-site-bundle: provenance=${provenance.commit.slice(0, 12)} (${provenance.platform_release}); checked ${checkedAssetRefs} JS/CSS refs, ${checkedSitemapUrls} sitemap URLs, ${checkedSearchUrls} search-index URLs; locale docs zh-TW=${localeCounts['zh-TW']} en=${localeCounts.en} ja=${localeCounts.ja}`,
);
EOF

echo "verify-site-bundle: PASS ($html_count HTML pages, 0 inline scripts, provenance/sitemap/search/JS/CSS/analytics verified)"
