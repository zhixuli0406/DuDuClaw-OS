# docs-site

The documentation site for DuDuClaw OS and the DuDuClaw platform. It is an
[Astro](https://astro.build) + [Starlight](https://starlight.astro.build) build
that turns Markdown from two repositories into a searchable, three-language
static site, published under the main site — at `/docs/` by default, see
[The base path](#the-base-path).

The site never links to GitHub for content. Every document a reader can reach
lives on our own domain: there is no "edit this page" link, and body-text links
that would leave for a source file are rendered as plain text instead. The
exceptions: a link to a GitHub **Releases** page, which is where release
artifacts genuinely live; a link to the repository's **Security Advisories**
page, which is the private vulnerability-report channel `SECURITY.md` names;
and the header, which (like the main site's header)
links to the OS repository, the DuDuClaw platform site
<https://duduclaw.dudustudio.monster/>, and Vettalon
<https://vettalon.dudustudio.monster/>.

## Run it

Node 20+ (24 is what CI uses) and npm.

```bash
npm install          # first time only
npm run dev          # http://localhost:4321/docs/
npm run build        # static output in dist/
npm run preview      # serve dist/ locally
npm run sync         # regenerate the content tree without building
```

`npm run dev` and `npm run build` both run `scripts/sync-docs.mjs` first, so the
content tree is always rebuilt from the current sources. `npm run build` also
runs `postbuild` (`../scripts/build-docs-search-index.mjs dist`) so
`npm run preview` serves live pure-JS static search indexes under `DOCS_BASE`.
During `npm run dev`, static search indexes are not prebuilt (use `npm run build`
and `npm run preview`, or `../scripts/build-site.sh`, to exercise search).
Nothing under `src/content/docs/` is authored by hand — it is generated and
gitignored.

To assemble the full public site (marketing pages + these docs) into `_site/`:

```bash
../scripts/build-site.sh
python3 -m http.server 8766 --directory ../_site
```

## The base path

The docs are served from a sub-path, and which sub-path depends on how GitHub
Pages is set up. `DOCS_BASE` decides it; `base.mjs` is the only place it is
normalised, and both `astro.config.mjs` (as Astro's `base`) and
`scripts/sync-docs.mjs` (for the links it writes between pages) read it there.

| Deployment | `configure-pages` `base_path` | `DOCS_BASE` | Pages served at |
|---|---|---|---|
| Custom domain or user page | `''` | `/docs` (the default) | `example.com/docs/` |
| Project page | `/DuDuClaw-OS` | `/DuDuClaw-OS/docs` | `user.github.io/DuDuClaw-OS/docs/` |

CI composes it as `${{ steps.pages.outputs.base_path }}/docs`; a `base_path` of
`/` would yield `//docs`, which `base.mjs` collapses, along with a trailing
slash. Locally, `scripts/build-site.sh` exports the same variable and defaults
it to `/docs`.

The base only changes the URLs written into the HTML — the assembled output is
always `_site/docs/`. To check the other shape:

```bash
DOCS_BASE=/DuDuClaw-OS/docs npm run build
grep -roh 'href="/docs/' dist --include=*.html | wc -l              # 0
grep -roh 'href="/DuDuClaw-OS/docs/' dist --include=*.html | wc -l  # many
```

Nothing in the site hard-codes the prefix. Page-to-page links come from
Starlight's routing (base-aware by construction), the landing pages build their
card hrefs from `import.meta.env.BASE_URL`, and the hero buttons use links
relative to the landing page — Starlight writes `hero.actions[].link` to `href`
verbatim, so an absolute path there would bake the base in. The 「回到官網」
header link is the parent of the base (`/docs/` → `/`, `/DuDuClaw-OS/docs/` →
`/DuDuClaw-OS/`), computed in `SiteLink.astro` rather than written as a literal
`../`, which would otherwise resolve wrongly from a deep page.

## Where the content comes from

Two repositories feed one content tree.

**This repo (DuDuClaw-OS)** — everything under `docs/**` plus four files at the
repo root:

| Source | Page |
|---|---|
| `README.zh-TW.md` | `/docs/os/readme/` (zh-TW) |
| `README.md` | `/docs/en/os/readme/` |
| `CHANGELOG.md` | `/docs/os/changelog/` |
| `SECURITY.md` | `/docs/os/security/` |
| `docs/README.md` | `/docs/os/` |
| `docs/guides/*.md` | `/docs/os/guides/…` (zh-TW, or the English original with a notice) |
| `docs/guides/x.md` with a `docs/guides/zh-TW/x.md` twin | English at `/docs/en/os/guides/x/`, the twin at `/docs/os/guides/x/`, `docs/guides/ja-JP/x.md` at `/docs/ja/os/guides/x/` |

**The platform repo (`zhixuli0406/DuDuClaw`)** — only these five directories are
public, and the sync script reads nothing else:

```
docs/features/  docs/guides/  docs/architecture/  docs/spec/  docs/api/
```

Everything else in that repo — `docs/todo/`, `docs/rfc/`, `docs/adr/`, and any
directory not on the list — is deliberately **not** published. Adding a
directory to `SECTIONS` in `scripts/sync-docs.mjs` is the only way to widen the
whitelist, which makes the decision reviewable in a diff.

The platform checkout is found via `DUDUCLAW_PLATFORM_DOCS`, defaulting to
`../DuDuClaw/docs` next to this repo (CI pins `zhixuli0406/DuDuClaw` to the
public `v1.90.0` release, commit `cad23fff211895a627230884c6426ba63133ff74` in
`platform/docs`). By default `scripts/sync-docs.mjs` fails closed if the
directory is missing, if any required whitelisted section is missing or empty,
or if the git commit / section tree hashes do not match the approved `v1.90.0`
public baseline (set `ALLOW_UNPINNED_PLATFORM_DOCS=1` only for local
development against an unpinned checkout).

## Languages

zh-TW is the default locale and lives at the root of the site; English is under
`/docs/en/`, Japanese under `/docs/ja/`.

The platform repo stores English at `docs/<section>/x.md` and translations in
sibling directories, so the mapping is:

| Source | Page |
|---|---|
| `<section>/zh-TW/x.md` | `/docs/<section>/x/` |
| `<section>/x.md` | `/docs/en/<section>/x/` |
| `<section>/ja-JP/x.md` | `/docs/ja/<section>/x/` |

A document with no zh-TW translation is still published at the root slug — the
English original, with a short notice at the top saying so — so the default
sidebar has no holes. Pages missing from `ja` fall back to the zh-TW content
through Starlight's own fallback mechanism, which also labels them.

## What the sync script does

`scripts/sync-docs.mjs` (plain Node, no dependencies) wipes and rebuilds
`src/content/docs/` on every run:

1. Injects frontmatter — `title` from the first H1 (which is then removed, so
   Starlight renders the page title once) and `description` from the first
   paragraph, truncated to 160 characters.
2. Rewrites relative `.md` links to site paths, keeping the reader in their
   current language. Links pointing at files outside the whitelist become plain
   text carrying the original wording — never a GitHub fallback link.
3. Plain-texts `github.com` links (Releases and Security Advisories excepted) and defuses bare GitHub
   URLs that GFM would otherwise auto-link, outside code blocks.
4. Copies images referenced by a page next to that page.
5. Prints a report: pages per locale, links rewritten, links plain-texted,
   images copied, and any warning (missing platform checkout, missing section,
   duplicate slug).

Hand-authored pages live in `content-src/` and are copied over the generated
tree, so they survive the wipe. Today that is the three landing pages
(`index.mdx`, `en/index.mdx`, `ja/index.mdx`).

It also writes `src/start-links.json` — the curated 「入門與安裝」 sidebar group,
filtered down to slugs that actually exist. Starlight refuses to build on a
sidebar slug with no page, so a checkout without the platform docs would
otherwise fail instead of degrading; the list is generated (and gitignored) for
that reason. Edit `START_SLUGS` in the sync script to change the group.

## Adding things

**A new section from the platform repo.** Add its directory name to `SECTIONS`
in `scripts/sync-docs.mjs`, then add a sidebar group in `astro.config.mjs` with
its zh-TW label plus `translations` for `en` and `ja`. Confirm the directory
really is meant to be public before doing either.

**A new language.** Add it to `locales` in `astro.config.mjs` (key = URL prefix,
`lang` = BCP-47 tag), add the prefix to `LOCALE_PREFIX` in the sync script, and
map the source directory in `LOCALE_DIRS` if the platform repo grows one. Add
the label to every sidebar group's `translations` and write the matching
`content-src/<prefix>/index.mdx` landing page.

**A hand-authored page.** Drop it in `content-src/` at the path it should have
under `src/content/docs/`.

**A page in the "getting started" group.** Add its slug to `START_SLUGS` in
`scripts/sync-docs.mjs`; the sidebar picks it up on the next sync.

## Theme

`src/styles/custom.css` maps the main site's design tokens
(`website/assets/css/site.css`, the Dudu C1 identity) onto Starlight's CSS
custom properties, so the docs read as a section of the same site: cream page
`#F5F4F0` with navy text `#102B48` (dark theme: `#0B1E33` page, cream text),
amber `#CC8B2D` for bars, icons and focus rings, `#8A5A10` / `#E0A54F` for
accent-coloured text and links, hairline rules, 8px card radius, and self-hosted
Uncut Sans (SIL OFL-1.1) with system CJK fonts. The active font license is
published at /docs/fonts/UncutSans-LICENSE.txt. The prior Nunito Sans license
remains at /docs/fonts/OFL.txt. No font loads from Google Fonts CDN. Code blocks are navy with cream text in both
themes, so Expressive Code runs a single dark theme with navy overrides in
`astro.config.mjs`. The sidebar marks the current page with the same 4px amber
bar the main site uses. Light, dark and system all work: Starlight stamps
`data-theme` before first paint, the same three-state pattern the main site uses.

The header logo is the C1 cat mark (`src/assets/duduclaw-os-mark.svg`, with a
cream-ink `-reverse` variant for dark), taken verbatim from Codex's C1 output;
the site title next to it carries the "DuDuClaw OS" text. The landing pages use
the same pair as the splash hero image. `public/favicon.svg`,
`public/favicon.ico` and `public/apple-touch-icon.png` are copies of the main
site's files.

Chrome customisations beyond CSS are `src/components/SiteLink.astro`
(which replaces Starlight's social-icon slot with 「回到官網」 back to the main
site, DuDuClaw, Vettalon — remaining visible and wrapping cleanly inside
Starlight's mobile menu footer below 50rem — plus the OS repository GitHub
icon button) and
`src/components/Footer.astro` (which preserves Starlight's pagination and
renders the trilingual Dudu Technology Ltd. parent-brand endorsement, AI
Systems & Security positioning, legal links, and Apache-2.0 notice on every
`/docs/**` page).

Search is a pure-JS static JSON search component (`src/components/Search.astro`)
backed by per-locale indexes (`search-index-{zh-TW,en,ja}.json`) built by
`../scripts/build-docs-search-index.mjs` during `postbuild` and
`../scripts/build-site.sh` — no third-party search service, no WebAssembly, and
fully compatible with strict `script-src 'self' https://plausible.io` CSP.

## Relationship to the main site

`website/` at the repo root stays zero-build: plain HTML, CSS and JS that can be
opened from disk. This directory is the part that needs Node. They are joined
only at assembly time, by `scripts/build-site.sh` locally and by
`.github/workflows/pages.yml` in CI, which copies `website/` to `_site/` and
this build to `_site/docs/`.

Generated and installed state — `node_modules/`, `dist/`, `src/content/docs/`,
`.astro/` and the assembled `_site/` — is gitignored.
