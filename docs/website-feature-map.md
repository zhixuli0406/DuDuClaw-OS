# DuDuClaw OS Website Feature Map

This document maps the public website and documentation architecture for
`os.duduclaw.dudustudio.monster`, the assembly and verification workflow, and
the non-negotiable compliance guardrails.

## Routes and sources

| Route | Source | Role |
|---|---|---|
| `/` | `website/index.html` | Design System v3 (Hybrid Kinetic Lab) landing page: obsidian hero stage with monospace core spec strip and QEMU desktop preview, interactive Co-Driving & Emergency Brake Simulator (`duduclaw-shadow-0` freeze on click/`Escape`), staggered multi-page routing cards, and concise honest-boundary FAQ |
| `/architecture.html` | `website/architecture.html` | Interactive 5-layer isolation anatomy (`L5 duduclaw-comp` down to `L1 UEFI Secure Boot`) with SVG `stroke-dashoffset` pulse highlight and live threat/verification inspector, platform `v1.89.0` vs OS `v0.6.0` boundary table, 6-tab QEMU desktop gallery, and pinned minisign public key |
| `/hardware.html` | `website/hardware.html` | Honest `v0.6.0 pre-GA` verification matrix with interactive status filter (`All` / `QEMU Verified` / `Isolated swtpm Candidate` / `Physical Hardware Pending`), target x86-64-v3 hardware requirements table, and desktop vs base edition comparison |
| `/download.html` | `website/download.html` | Immediate download utility workbench for `v0.6.0` (6 primary image assets under 2 GiB), quick-jump anchors, prominent pre-GA notice, connected segmented filter, byte-for-byte preserved QR code SVG, `>= 44px` copy controls with clipboard fallback, pinned minisign public key, SHA-256 verification, and `dd` / `zstd --long=27` flashing instructions |
| `/privacy.html` | `website/privacy.html` | Site-specific privacy and local storage disclosure (zero font CDN, cookieless Plausible transient IP hash and URL/UTM metrics, local-only `duduclaw-os-theme`/`starlight-theme`, local browser-only static docs search, in-memory 5-key UTM pass-through, link to parent privacy policy) |
| `/docs/` | `docs-site/content-src/index.mdx` + synced docs | Traditional Chinese (`zh-TW`, root locale) documentation landing page and Starlight tree |
| `/docs/en/` | `docs-site/content-src/en/index.mdx` + synced docs | English documentation landing page and Starlight tree |
| `/docs/ja/` | `docs-site/content-src/ja/index.mdx` + synced docs | Japanese documentation landing page and Starlight tree |
| `/docs/404.html` | Starlight build + `scripts/404-head-links.mjs` | Static 404 fallback with invalid `/404/` canonical/hreflang/`og:url` metadata stripped and `noindex, nofollow` enforced |
| `/docs/search-index-{zh-TW,en,ja}.json` | `scripts/build-docs-search-index.mjs` | Pure-JS per-locale static search indexes loaded by `docs-site/src/components/Search.astro` (zero WebAssembly) |
| `/robots.txt`, `/sitemap.xml`, `/llms.txt`, `/llms-full.txt` | `website/` | Crawler and GEO metadata; `/sitemap.xml` lists landing routes while `/docs/sitemap-index.xml` lists `/docs/**` without duplicate `/docs/` entries |

## Assembly and deployment pipeline

`scripts/build-site.sh` builds `docs-site/` (via `docs-site/scripts/sync-docs.mjs`
and Astro + Starlight) and assembles `_site/`:

1. Copies `website/` verbatim into `_site/` and removes repository-only `_site/README.md`.
2. Syncs OS docs (`docs/**`, root `README*.md`, `CHANGELOG.md`, `SECURITY.md`) and the five whitelisted public platform sections (`features`, `guides`, `architecture`, `spec`, `api`) from `DUDUCLAW_PLATFORM_DOCS` (pinned in `.github/workflows/pages.yml` to the public `v1.89.0` commit `00aff05cda9aad01a33abf203b67570e73c1ebe0`). `docs-site/scripts/sync-docs.mjs` fails closed if `DUDUCLAW_PLATFORM_DOCS` is missing, if any required public section is missing or empty, or if the git commit / section tree hashes do not match the approved `v1.89.0` baseline (overridable only via `ALLOW_UNPINNED_PLATFORM_DOCS=1` during local development).
3. Strips empty draft headings and any unpublished changelog sections from public `/docs/os/changelog/` via a CommonMark fenced-code-block state machine in `docs-site/scripts/sync-docs.mjs`.
4. `docs-site` runs `postbuild` (`../scripts/build-docs-search-index.mjs dist`) so standalone `npm run build && npm run preview` serves full-document per-locale pure-JS search indexes (`search-index-{zh-TW,en,ja}.json`, retaining complete whitespace-normalized body text with zero truncation and zero symbol stripping). During `scripts/build-site.sh`, `docs-site/dist/` is copied into `_site/docs/`, `scripts/404-head-links.mjs` sanitizes `_site/docs/404.html`, `scripts/build-docs-search-index.mjs` rebuilds indexes using `DOCS_BASE`, and `scripts/externalize-inline-scripts.mjs` extracts all executable Starlight inline `<script>` blocks into SHA-256 deduplicated external files under `_site/docs/_astro/` with `DOCS_BASE`-prefixed `src` URLs (failing closed if any executable inline script remains in `_site/`). Only after a full same-invocation `sync + astro build + post-process` succeeds does `scripts/site-provenance.mjs` compute the deterministic sorted SHA-256 `bundle_digest_sha256` across all files in `_site/` and stamp `_site/.build-provenance.json` (denied publicly by Nginx `location ~ /\.`). `SKIP_DOCS=1`, `LANDING_ONLY=1`, and `ALLOW_UNPINNED_PLATFORM_DOCS=1` never emit `.build-provenance.json`.
5. `scripts/deploy-cloudrun.sh` rejects `LANDING_ONLY=1` and `ALLOW_UNPINNED_PLATFORM_DOCS=1`, and runs `scripts/verify-site-bundle.sh _site` before staging `deploy/cloudrun/_site` to verify `_site/.build-provenance.json` matches the approved `v1.89.0` commit, five section tree hashes, and live recomputed sorted SHA-256 `bundle_digest_sha256` over every file in `_site/` (rejecting stale `SKIP_DOCS=1` or post-build modified bundles even under `SKIP_BUILD=1`), every URL in `sitemap.xml`, `docs/sitemap-0.xml`, and `docs/search-index-{zh-TW,en,ja}.json` resolves to an existing HTML page, every same-origin `<script src>` and `<link rel="stylesheet" href>` across `_site/` exists, every `/docs/**/*.html` page loads external `assets/js/analytics-events.js` with tracked `SiteLink` `/download.html` entry, zero `info@`/`mailto:` leaks on `/docs/*/os/security/`, zero leaked `/docs/{,en/,ja/}guides/desktop-unblock/` routes and zero Windows SmartScreen bypass wording across all public HTML, per-locale docs/search counts meet thresholds, and zero inline scripts remain.

## Reusable build and verification commands

Always cap Node/npm concurrency on 16 GB macOS hosts (`GOMAXPROCS=2 UV_THREADPOOL_SIZE=2 npm_config_maxsockets=4`):

```bash
# 1. Full site assembly (requires DUDUCLAW_PLATFORM_DOCS at a clean v1.89.0 git checkout)
SITE_URL=https://os.duduclaw.dudustudio.monster DOCS_BASE=/docs \
DUDUCLAW_PLATFORM_DOCS="$PLATFORM_DOCS_DIR" \
GOMAXPROCS=2 UV_THREADPOOL_SIZE=2 npm_config_maxsockets=4 \
scripts/build-site.sh

# Optional standalone docs build & preview (postbuild generates dist/search-index-*.json)
(cd docs-site && DUDUCLAW_PLATFORM_DOCS="$PLATFORM_DOCS_DIR" npm run build && npm run preview)

# 2. Pre-deploy bundle gate, unit tests, static syntax, and JSON-LD checks
bash scripts/verify-site-bundle.sh _site
node --test scripts/tests/site-hardening.test.mjs
python3 scripts/tests/website-jsonld.py
bash scripts/tests/shell-syntax.sh

# 3. Local link and anchor integrity (must report 0 errors)
python3 "$CHECK_LOCAL_LINKS" _site https://os.duduclaw.dudustudio.monster

# 4. 4-viewport WCAG pixel-contrast, overflow, mobile CTA, and reduced-motion QA
# Start a temporary local HTTP server on PORT, run QA against the same PORT, then stop it.
PORT="${QA_PORT:-8766}"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory _site >/dev/null 2>&1 &
SRV_PID=$!
trap 'kill "$SRV_PID" 2>/dev/null || true' EXIT
GOMAXPROCS=2 UV_THREADPOOL_SIZE=2 node "$RUN_V3_QA" \
  --url "http://127.0.0.1:$PORT" \
  --routes /,/architecture.html,/hardware.html,/download.html,/privacy.html,/docs/,/docs/en/ \
  --out-dir "$QA_OUT_DIR"
kill "$SRV_PID" 2>/dev/null || true
trap - EXIT
```

### External verification tool provenance and snapshots

`CHECK_LOCAL_LINKS` and `RUN_V3_QA` are external release-verification harnesses supplied by environment variable so this public repository carries no private host paths:

| Env var | Tool origin & schema | Verified runtime / dependencies | Verified script SHA-256 |
|---|---|---|---|
| `CHECK_LOCAL_LINKS` | `check-local-links.py` from the DuDuClaw release-delivery sites verification bundle (`duduclaw.local-link-check.v1`) | Python 3.15.2 (standard library only; Python 3.10+ compatible) | `035f4dff1704d20b65982971d58a12caff7e8e8891088764ec533a5d0af9c0fe` |
| `RUN_V3_QA` | `run-v3-qa.mjs` from the DemoLab v3 website QA toolkit (paired with `layer_pipeline.mjs`) | Node.js `v24.15.0`, `playwright` `^1.52.0`, `sharp` `^0.35.6` | `debdcde2d268365f7a144db850bed6bedbb5280522a8e6fb473ba6dbf0ca85ca` |

## Guardrails

- **Visual identity (Design System v3 — Hybrid Kinetic Lab, `.theme-duduclaw-os`)**: Full-bleed obsidian hero/subpage stages (`#090A0D` / `#111318`, `24×24px` dot grid + `1px` crosshairs) transitioning into Surgical White interior pages (`#FFFFFF` / `#F6F8FA`, `#0A0D12` ink) with `[data-theme="dark"]` obsidian reading toggle. Accent uses Kernel Emerald (`#34D399` dark / `#047857` light) with `0px` hardware-instrument card corners. Self-hosted `Uncut Sans` (`website/assets/fonts/UncutSans-Variable.woff2` and `docs-site/src/assets/fonts/UncutSans-Variable.woff2`) with native CJK stacks and zero external Google Fonts CDN requests.
- **Interactive modules and zero inline scripts**: All interactive behaviors (Co-Driving & Emergency Brake Simulator, 5-layer isolation anatomy inspector, and hardware verification matrix filter) live in external `website/assets/js/os-interactive.js` under strict CSP with `prefers-reduced-motion: reduce` static fallbacks.
- **Honest version and evidence boundaries**: Clearly separate the standalone DuDuClaw platform release (`v1.89.0`, source of synced `/docs/` platform pages) from the current DuDuClaw OS `v0.6.0` pre-GA preview (2026-12-23, embedding platform `1.88.0`). Never claim real-hardware acceptance (N305 / 8845HS), `v1.0.0 GA`, or `TPM2-LUKS` as shipped or verified on physical hardware until real-hardware evidence is published.
- **Analytics, 5-key UTM pass-through, mobile touch targets, and unified strict CSP**: 100% of generated HTML pages (including all trilingual `/docs/*` pages) retain cookieless Plausible (`pa-em1GzaJ2tKQDemmm0Ac5j.js` + `plausible-init.js` with `{formSubmissions:false,fileDownloads:false,outboundLinks:false}`) and load the single-source-of-truth external `website/assets/js/analytics-events.js` (`defer`, zero inline scripts, zero cookies, zero `localStorage`/`sessionStorage` attribution). `analytics-events.js` delegates cookieless custom events (`cta_primary_click`, `docs_nav_site`, `docs_search_open`, `docs_code_copy`, `os_download_asset`, `os_copy_asset_url`, `os_copy_verify_cmd`, `os_filter_select`, `outbound_docs`, `outbound_github`, `outbound_reseller`, `cross_site_nav`) across both landing pages and `/docs/*` (`SiteLink.astro`, `Footer.astro`, splash `.back-to-site`, and markdown body fallback links) and propagates all 5 UTM keys (`utm_source`, `utm_medium`, `utm_campaign`, `utm_content`, `utm_term`, preserving standalone `utm_content`) in memory across same-origin `/download.html` & internal nav links and cross-site ecosystem/reseller links (excluding `github.com` and legal pages). Starlight mobile menu (`--sl-menu-button-size: 2.75rem`), header download entry (`.site-link-download`), search button, and Expressive Code copy controls enforce `>= 44px` touch targets. Theme initialization is externalized in `website/assets/js/theme-init.js`. All Starlight inline scripts are externalized into SHA-256 hashed files under `/docs/_astro/`, and docs search uses pure-JS static JSON indexes (`docs-site/src/components/Search.astro` + `/docs/search-index-{zh-TW,en,ja}.json`). `deploy/cloudrun/nginx.conf` enforces one unified strict CSP across `/`, `/docs/`, dotfiles, and all `404` responses (`script-src 'self' https://plausible.io` with zero `'unsafe-inline'` and zero `'wasm-unsafe-eval'`), blocks dotfiles (`location ~ /\.`) ahead of all `/docs/` asset locations, and applies tiered `Cache-Control` headers (`365d` for `/docs/_astro/`, `30d` for images/fonts, `1d` for non-fingerprinted CSS/JS/JSON).
- **Sanitization**: `_site/README.md` must never exist in build output; public changelog pages must contain zero unpublished headings; all generated HTML and static search indexes must contain zero private local paths or internal infrastructure project identifiers.
- **SEO, Schema, and GEO contract**: `website/index.html` declares a single explicit Schema.org string `@context` `@graph` (rejecting array/null context resets at top-level or nested nodes) and all marketing subpages repeat the same legal entity alongside BreadcrumbList. The homepage pairs the unique `Organization` legal entity (`@id: https://www.dudustudio.monster/#organization`, `legalName`, `taxID: "94139082"`, and required `PostalAddress` fields aligned with `https://www.dudustudio.monster/`) with `SoftwareApplication` (`@id: https://os.duduclaw.dudustudio.monster/#software`) via `publisher` reference and zero `PreOrder` offer availability enums (normalizing short keys, full Schema.org property IRIs, string values, `@id`/`@value` nodes, arrays, and JSON-LD 1.1 `@set`/`@list` containers); `<head>` enforces strict explicit `<head>...</head>` boundaries (closing head on `<body>`, non-head elements, or non-ASCII-whitespace character data outside head text containers `title`/`style`/`script`/`noscript`/`noframes` and `<template>`), with an extraction/length layer validating exactly one `meta[name="description"]`, one `meta[property="og:description"]`, and one `meta[name="twitter:description"]` (counting missing-`content` duplicates), full WHATWG HTML5 entity decoding, and `<= 155` unstripped decoded Unicode code points, paired with a copy-approval layer enforcing exact unstripped equality against the single approved landing description (disallowing unapproved prefixes, suffixes, or surrounding whitespace); `website/robots.txt` satisfies RFC 9309 root `Allow: /` (across CR, LF, and CRLF line endings) with zero non-empty `Disallow` overrides for `*`, `ChatGPT-User`, `Perplexity-User`, and `Applebot-Extended` (AI service user-agents and content-usage directives) plus both canonical `Sitemap:` URLs. `scripts/tests/website-jsonld.py` is the single-source-of-truth validator invoked directly by CI and by `scripts/tests/site-hardening.test.mjs` with positive and negative regression fixtures.
- **OEM vs. distributor boundary**: Header, hero, and CTA surfaces remain clean under the AI Systems & Security product line (`DuDuClaw`, `Vettalon`), with Dudu Technology Ltd. (Tax ID `94139082`) endorsement in the footer and distributor referral limited to FAQ and `llms-full.txt`.
