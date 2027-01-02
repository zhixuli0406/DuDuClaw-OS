#!/usr/bin/env node
/**
 * sync-docs.mjs — assemble the Starlight content tree from two repos.
 *
 * Sources
 *   1. This repo (DuDuClaw-OS): `docs/**` plus README.md (English) / README.zh-TW.md /
 *      CHANGELOG.md / SECURITY.md at the repo root.
 *   2. The platform repo (DuDuClaw): only the five public sections listed in
 *      SECTIONS below. Everything else in that repo (todo/, rfc/, adr/, …)
 *      is deliberately not public and is never read.
 *
 * Locale layout in the platform repo
 *   <section>/x.md          English      -> en/<section>/x
 *   <section>/zh-TW/x.md    Traditional  -> <section>/x        (root locale)
 *   <section>/ja-JP/x.md    Japanese     -> ja/<section>/x
 *   An English file with no zh-TW twin is also published at the root slug,
 *   carrying a short notice that the page is the English original.
 *
 * The script is idempotent: it wipes and rebuilds src/content/docs/ on every
 * run. It fails closed (exits non-zero) if DUDUCLAW_PLATFORM_DOCS or any
 * required public section is missing or empty, preventing partial deployments.
 *
 * Env
 *   DUDUCLAW_PLATFORM_DOCS  path to the platform repo's docs/ directory
 *                           (default: ../DuDuClaw/docs relative to this repo)
 *   DOCS_BASE               site path prefix, must match astro.config base
 *                           (default: /docs)
 */

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { docsBase, docsBasePrefix } from '../base.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SITE_ROOT = path.resolve(HERE, '..');
const REPO_ROOT = path.resolve(SITE_ROOT, '..');

const PLATFORM_DOCS = path.resolve(
  process.env.DUDUCLAW_PLATFORM_DOCS || path.join(REPO_ROOT, '..', 'DuDuClaw', 'docs'),
);
const OS_DOCS = path.join(REPO_ROOT, 'docs');
const OUT = path.join(SITE_ROOT, 'src', 'content', 'docs');
const CONTENT_SRC = path.join(SITE_ROOT, 'content-src');
/** Written for astro.config.mjs; see START_SLUGS below. */
const START_LINKS_JSON = path.join(SITE_ROOT, 'src', 'start-links.json');
/** Input source metadata read by scripts/build-site.sh during a full sync+build+assemble run. */
export const SOURCE_INFO_JSON = path.join(SITE_ROOT, '.astro', 'platform-source.json');

/**
 * The "入門與安裝" sidebar group, in order. Starlight rejects a sidebar slug
 * that has no page, so the list is filtered against what was actually emitted
 * and handed to astro.config.mjs — that way a build without the platform
 * checkout still succeeds with a shorter group instead of failing.
 */
const START_SLUGS = [
  'os/readme',
  'os/guides/hardware-requirements',
  'os/guides/ai-runtimes',
  'os/guides/app-compat',
  'features/51-os-keyboard-shortcuts',
  'features/53-local-models',
];

/** Concatenation-friendly form of the site's base path; see ../base.mjs. */
const BASE = docsBasePrefix();

/** Public whitelist for the platform repo. Nothing else is ever read. */
const SECTIONS = ['features', 'guides', 'architecture', 'spec', 'api'];

/** Public source pinned to the v1.90.0 release. */
export const PLATFORM_DOCS_VERSION = 'v1.90.0';
export const APPROVED_PLATFORM_COMMITS = new Set([
  'cad23fff211895a627230884c6426ba63133ff74',
]);

export const APPROVED_PLATFORM_SECTION_TREES = {
  features: '96c3b1f2601e093cf2f7293feb7bf8c096c001cd',
  guides: 'dffd8e9839f2361ae7d75c237a65db0040607006',
  architecture: '7aa1336a46b0016e924a513126b12c09c53f3c02',
  spec: '3ebe9b460072d5b3a2e75c6db6347bffe92b538f',
  api: '57134fc8f72648a5d7e64fdace235b51717bb8a3',
};

function gitOutput(cwd, args) {
  return execFileSync('git', ['-C', cwd, ...args], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  }).trim();
}

export function verifyApprovedPlatformSource(
  platformDocsDir = PLATFORM_DOCS,
  { allowUnpinned = process.env.ALLOW_UNPINNED_PLATFORM_DOCS === '1' } = {},
) {
  if (allowUnpinned) {
    return { verified: false, skipped: true, commit: null, sectionTrees: {} };
  }

  let head;
  try {
    head = gitOutput(platformDocsDir, ['rev-parse', 'HEAD']);
  } catch (err) {
    throw new Error(
      `sync-docs: platform docs at ${platformDocsDir} must be a clean git checkout pinned to ${PLATFORM_DOCS_VERSION} ` +
        `(set ALLOW_UNPINNED_PLATFORM_DOCS=1 only for local development): ${err.message}`,
    );
  }

  if (!APPROVED_PLATFORM_COMMITS.has(head)) {
    throw new Error(
      `sync-docs: refusing unapproved platform docs commit ${head} at ${platformDocsDir} ` +
        `(expected ${PLATFORM_DOCS_VERSION} delivery source ${[...APPROVED_PLATFORM_COMMITS].join(' or ')}; ` +
        `set ALLOW_UNPINNED_PLATFORM_DOCS=1 only for local development)`,
    );
  }

  const sectionTrees = {};
  for (const section of SECTIONS) {
    let treeHash;
    try {
      treeHash = gitOutput(platformDocsDir, ['rev-parse', `HEAD:docs/${section}`]);
    } catch (err) {
      throw new Error(
        `sync-docs: unable to read git tree hash for HEAD:docs/${section} at ${platformDocsDir}: ${err.message}`,
      );
    }
    const expected = APPROVED_PLATFORM_SECTION_TREES[section];
    if (treeHash !== expected) {
      throw new Error(
        `sync-docs: git tree hash mismatch for docs/${section} (${treeHash} !== ${expected})`,
      );
    }
    sectionTrees[section] = treeHash;
  }

  const dirty = gitOutput(platformDocsDir, ['status', '--porcelain', '--', ...SECTIONS]);
  if (dirty) {
    throw new Error(
      `sync-docs: refusing dirty working tree in whitelisted platform docs sections at ${platformDocsDir}:\n${dirty}`,
    );
  }

  return { verified: true, commit: head, sectionTrees };
}

export function writePlatformSourceInfo(provenance, destPath = SOURCE_INFO_JSON) {
  const payload = {
    schema: 'duduclaw-os.platform-docs-source.v1',
    verified: Boolean(provenance.verified),
    platform_release: provenance.verified ? PLATFORM_DOCS_VERSION : null,
    commit: provenance.verified ? provenance.commit : null,
    section_trees: provenance.verified ? provenance.sectionTrees : {},
  };
  fs.mkdirSync(path.dirname(destPath), { recursive: true });
  fs.writeFileSync(destPath, `${JSON.stringify(payload, null, 2)}\n`, 'utf8');
  return payload;
}

/** Platform pages inside SECTIONS that stay off this public site. */
export const EXCLUDED_PLATFORM_IDS = new Set([
  'guides/white-label',
  'guides/desktop-unblock',
]);

/**
 * Platform-repo pages whose OS version statements lag behind DuDuClaw OS v1.0.0 GA
 * (e.g. still citing v0.4.0 / 1.73.4 / Secure Boot disabled). Prepend a
 * localized caution banner directing readers to the authoritative OS-repo docs.
 */
const STALE_OS_PLATFORM_IDS = new Set([
  'guides/hardware-requirements',
  'guides/appliance-build',
  'features/05-security-defense',
  'features/50-duduclaw-os-appliance',
  'features/52-desktop-edition',
]);

function staleOsPlatformNotice(locale) {
  const readmeUrl = urlFor('os/readme', locale);
  const hwUrl = urlFor('os/guides/hardware-requirements', locale);
  if (locale === 'en') {
    return [
      ':::caution[OS release note]',
      `This page is synced from the DuDuClaw platform repository and may still describe earlier OS v0.4.0 (platform 1.73.4) details. The latest published OS release is **v0.6.0** (platform **1.88.0**, QEMU OVMF verified with UEFI Secure Boot + dm-verity on WIC images, nine bundled AI CLIs, desktop-only maintenance SSH \`duduclaw-maint\`, and Vulkan \`llama.cpp\`), while the **v1.0.0 GA candidate** (platform **1.89.0**, TPM2-LUKS PCR 7 + Signed PCR 11, Node Mesh OS primitives; isolated \`swtpm\` verified, in pre-release legal & security convergence) is tracked in the [DuDuClaw OS README](${readmeUrl}) and [Hardware Requirements Guide](${hwUrl}).`,
      ':::',
      '',
    ].join('\n');
  }
  if (locale === 'ja') {
    return [
      ':::caution[OS バージョンに関する注意]',
      `このページは DuDuClaw プラットフォームリポジトリから同期されており、一部の記述は旧版の OS v0.4.0（プラットフォーム 1.73.4）時点のままです。最新の公開リリースは **v0.6.0**（プラットフォーム **1.88.0**、WIC の UEFI Secure Boot＋dm-verity を QEMU OVMF 検証済み、9 種の AI CLI、デスクトップ版専用メンテナンス SSH \`duduclaw-maint\`、Vulkan \`llama.cpp\`）であり、**v1.0.0 GA 候補**（プラットフォーム **1.89.0**、TPM2-LUKS PCR 7 + Signed PCR 11、Node Mesh OS プリミティブ、分離 \`swtpm\` 検証済み・リリース前法務／セキュリティ収束中）の最新仕様は [DuDuClaw OS README](${readmeUrl}) と [ハードウェア要件ガイド](${hwUrl}) を参照してください。`,
      ':::',
      '',
    ].join('\n');
  }
  return [
    ':::caution[OS 版本資訊提示]',
    `此頁同步自 DuDuClaw 平台文件庫，部分 OS 敘述仍停留在較早的 v0.4.0（內嵌平台 1.73.4）時期。目前最新公開發布版為 **v0.6.0**（內嵌平台 **1.88.0**，WIC 已於 QEMU OVMF 驗證 UEFI Secure Boot＋dm-verity、九套 AI CLI、桌面版專屬維護 SSH \`duduclaw-maint\` 與 Vulkan \`llama.cpp\`）；**v1.0.0 GA 候選版**（內嵌平台 **1.89.0**、TPM2-LUKS PCR 7 + Signed PCR 11、Node Mesh OS 原語，已完成隔離 \`swtpm\` 驗收、正進行發版前法務與資安收斂）請以 [DuDuClaw OS README](${readmeUrl}) 與 [硬體需求指南](${hwUrl}) 為準。`,
    ':::',
    '',
  ].join('\n');
}

/** Source subdirectory -> site locale. */
const LOCALE_DIRS = { 'zh-TW': 'root', 'ja-JP': 'ja' };
const LOCALE_PREFIX = { root: '', en: 'en', ja: 'ja' };

const IMAGE_EXT = new Set(['.png', '.jpg', '.jpeg', '.svg', '.gif', '.webp', '.avif']);

const EN_ONLY_NOTICE = [
  ':::note',
  '此頁尚無中文版，以下為英文原文。',
  ':::',
  '',
].join('\n');

const stats = {
  pages: { root: 0, en: 0, ja: 0 },
  bySource: { platform: 0, os: 0 },
  enFallbackPages: 0,
  links: {
    rewritten: 0,
    plaintextOutsideWhitelist: 0,
    plaintextGithub: 0,
    keptGithubReleases: 0,
    bareGithubDefused: 0,
  },
  imagesCopied: 0,
  warnings: [],
};

// ---------------------------------------------------------------- helpers

function walk(dir, filter = () => true, acc = []) {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return acc;
  }
  for (const e of entries) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, filter, acc);
    else if (e.isFile() && filter(p)) acc.push(p);
  }
  return acc;
}

const isMarkdown = (p) => p.toLowerCase().endsWith('.md');

function slugForBasename(file) {
  const base = path.basename(file, path.extname(file));
  return base.toLowerCase() === 'readme' ? 'index' : base;
}

/** Site URL for a logical page id in a given locale. Always ends with `/`. */
function urlFor(id, locale) {
  const prefix = LOCALE_PREFIX[locale];
  const clean = id.replace(/(^|\/)index$/, '$1').replace(/\/$/, '');
  return `${BASE}/${prefix ? `${prefix}/` : ''}${clean ? `${clean}/` : ''}`;
}

/** Content-collection path for a logical page id in a given locale. */
function filePathFor(id, locale) {
  const prefix = LOCALE_PREFIX[locale];
  return path.join(OUT, prefix, `${id}.md`);
}

// ------------------------------------------------- frontmatter extraction

function stripInlineMarkdown(s) {
  return s
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/`([^`]*)`/g, '$1')
    .replace(/\*\*([^*]+)\*\*/g, '$1')
    .replace(/(^|\W)\*([^*]+)\*/g, '$1$2')
    .replace(/<[^>]+>/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

function truncateChars(s, max) {
  const chars = Array.from(s);
  if (chars.length <= max) return s;
  return `${chars.slice(0, max - 1).join('').trimEnd()}…`;
}

/**
 * Pull the title out of the first H1 and drop that line from the body.
 * Returns { title, description, body }.
 */
function extractFrontmatterParts(raw, fallbackTitle) {
  const lines = raw.replace(/\r\n/g, '\n').split('\n');

  let titleIdx = -1;
  let title = '';
  for (let i = 0; i < lines.length; i += 1) {
    const m = /^#\s+(.*\S)\s*$/.exec(lines[i]);
    if (m) {
      titleIdx = i;
      title = stripInlineMarkdown(m[1]);
      break;
    }
    // Stop looking once real prose has started; a doc with no leading H1
    // keeps its filename-derived title.
    if (i > 40) break;
  }

  const body = lines.slice();
  if (titleIdx >= 0) {
    body.splice(titleIdx, 1);
    while (body[titleIdx] !== undefined && body[titleIdx].trim() === '') body.splice(titleIdx, 1);
  }

  const description = firstParagraph(body);
  return {
    title: title || fallbackTitle,
    description,
    body: body.join('\n'),
  };
}

function firstParagraph(lines) {
  let inFence = false;
  const buf = [];
  for (const rawLine of lines) {
    const line = rawLine.trimEnd();
    if (/^\s*(```|~~~)/.test(line)) {
      inFence = !inFence;
      if (buf.length) break;
      continue;
    }
    if (inFence) continue;

    const t = line.trim();
    if (!t) {
      if (buf.length) break;
      continue;
    }
    if (/^#{1,6}\s/.test(t)) {
      if (buf.length) break;
      continue;
    }
    // Skip structural / non-prose openers until prose shows up.
    if (!buf.length && (/^\|/.test(t) || /^[-*+]\s/.test(t) || /^\d+\.\s/.test(t) || /^<\w/.test(t) || /^<\//.test(t) || /^(-{3,}|={3,})$/.test(t))) {
      continue;
    }
    buf.push(t.replace(/^>\s?/, ''));
    if (buf.join(' ').length > 400) break;
  }
  const text = stripInlineMarkdown(buf.join(' '));
  return text ? truncateChars(text, 160) : '';
}

// ---------------------------------------------------------- link rewriting

/** Replace fenced code blocks and inline code with placeholders. */
function maskCode(text) {
  const store = [];
  let out = text.replace(/(^|\n)(\s*)(```|~~~)[^\n]*\n[\s\S]*?\n\s*\3[^\n]*(?=\n|$)/g, (m) => {
    store.push(m);
    return `\u0000FENCE${store.length - 1}\u0000`;
  });
  out = out.replace(/(?<!`)(`+)(?!`)(?:(?!\1)[^\n])+?(?<!`)\1(?!`)/g, (m) => {
    store.push(m);
    return `\u0000CODE${store.length - 1}\u0000`;
  });
  return { text: out, store };
}

function unmaskCode(text, store) {
  return text.replace(/\u0000(?:FENCE|CODE)(\d+)\u0000/g, (_, i) => store[Number(i)]);
}

const EXTERNAL_RE = /^(https?:|mailto:|tel:|data:|#|\/\/)/i;

// Legacy platform section links use headings from different locales or older
// section numbers. Keep the link's section intent while using the destination
// document's actual localized heading. Unlisted fragments are never guessed.
function translatedFragment(hash, id, locale) {
  let key;
  try { key = decodeURIComponent(hash.slice(1)); } catch { return hash; }
  const aliases = {
    'guides/deployment-guide': {
      '1-local-development': ['1-本機開發', '1-local-development', '1-ローカル開発'],
      '3-ngrok-alternative': ['3-ngrok替代方案', '3-ngrok-alternative', '3-ngrok代替手段'],
      '4-cloudflare-tunnel-long-term-stable': ['4-cloudflare-tunnel長期穩定', '4-cloudflare-tunnel-long-term-stable', '4-cloudflare-tunnel長期安定運用向け'],
      '5-reverse-proxy-caddy--nginx': ['5-反向代理caddy--nginx', '5-reverse-proxy-caddy--nginx', '5-リバースプロキシcaddy--nginx'],
      '8-prometheus--grafana-monitoring': ['9-prometheus--grafana-監控', '9-prometheus--grafana-monitoring', '9-prometheus--grafana-モニタリング'],
      'websocket-origin-allowlist-required-reading-for-reverse-proxy-tailnet-setups': ['websocket-origin-白名單反向代理--tailnet-必讀', 'websocket-origin-allowlist-required-reading-for-reverse-proxy--tailnet-setups', 'websocket-origin-許可リストリバースプロキシtailnet-利用者は必読'],
      'websocket-origin-白名單反向代理-tailnet-必讀': ['websocket-origin-白名單反向代理--tailnet-必讀', 'websocket-origin-allowlist-required-reading-for-reverse-proxy--tailnet-setups', 'websocket-origin-許可リストリバースプロキシtailnet-利用者は必読'],
    },
    'guides/google-workspace': { 'troubleshooting': ['疑難排解', 'troubleshooting', 'トラブルシューティング'] },
    'guides/evals': {
      'top-level-verdict-precedence': ['頂層-verdict-優先順序', 'toplevel-verdict-precedence', 'トップレベル-verdict-の優先順位'],
      'capability-matrix---matrix': ['能力矩陣--matrix', 'capability-matrix---matrix', '能力マトリクス--matrix'],
      'red-team-emitted-cases': ['用-soulmd-起步搭建-suiteeval-scaffold', 'red-team-emitted-cases', 'soulmd-から-suite-を組み立てるeval-scaffold'],
      'verifier-cell-には混合した-gold': ['verifier-cell-需要混合的-gold', 'verifier-cells-need-a-mixed-gold', 'verifier-cell-には混合した-gold-が必要'],
    },
    'guides/docker': {
      '11-tailscale-funnel-公開-https-給-webhook': ['11-tailscale-funnel公開-https-給-webhook', '11-tailscale-funnel-public-https-for-webhooks', '11-tailscale-funnel公開httpsをwebhookに提供'],
      '11-tailscale-funnel-公開httpsをwebhookに提供': ['11-tailscale-funnel公開-https-給-webhook', '11-tailscale-funnel-public-https-for-webhooks', '11-tailscale-funnel公開httpsをwebhookに提供'],
      'dashboardがくるくる回り続ける-websocket-403': ['dashboard-一直轉圈-websocket-403', 'dashboard-keeps-spinning-websocket-403', 'dashboardがくるくる回り続けるwebsocket-403'],
    },
  };
  const found = aliases[id]?.[key];
  return found ? '#' + found[{ root: 0, en: 1, ja: 2 }[locale]] : hash;
}

/**
 * Rewrite one link target found in `sourceFile` (locale `locale`).
 * Returns { href } to keep the link, or { plain: true } to drop the link and
 * leave only its text.
 */
function resolveLink(target, sourceFile, locale, pageIndex, currentId) {
  const trimmed = target.trim();
  if (!trimmed) return { plain: true };

  if (/^https?:\/\/(www\.)?github\.com\//i.test(trimmed)) {
    if (/\/(releases|security\/advisories)(\/|$|\?|#)/i.test(trimmed)) {
      stats.links.keptGithubReleases += 1;
      return { href: trimmed };
    }
    stats.links.plaintextGithub += 1;
    return { plain: true };
  }
  if (trimmed.startsWith('#')) return { href: translatedFragment(trimmed, currentId, locale) };
  if (EXTERNAL_RE.test(trimmed)) return { href: trimmed };

  const [pathPart, hash = ''] = splitHash(trimmed);
  if (!pathPart) return { href: trimmed };

  const abs = path.resolve(path.dirname(sourceFile), safeDecode(pathPart));
  const hit = pageIndex.get(abs);
  if (hit) {
    stats.links.rewritten += 1;
    // Same document, different language file (README.md ↔ README.zh-TW.md):
    // honour the language the author pointed at. Everything else stays in the
    // reader's current language.
    const wanted = hit.id === currentId && hit.locale !== locale ? hit.locale : locale;
    return { href: urlFor(hit.id, wanted) + translatedFragment(hash, hit.id, wanted) };
  }
  stats.links.plaintextOutsideWhitelist += 1;
  return { plain: true };
}

function splitHash(s) {
  const i = s.indexOf('#');
  if (i < 0) return [s, ''];
  return [s.slice(0, i), s.slice(i)];
}

/** decodeURI throws on a stray `%`; a malformed link is just an unknown link. */
function safeDecode(s) {
  try {
    return decodeURI(s);
  } catch {
    return s;
  }
}

/** Copy an image referenced by a page and return its new relative href. */
function handleImage(target, sourceFile, outFile) {
  const [pathPart, hash = ''] = splitHash(target.trim());
  if (EXTERNAL_RE.test(pathPart)) return target;
  const abs = path.resolve(path.dirname(sourceFile), safeDecode(pathPart));
  if (!IMAGE_EXT.has(path.extname(abs).toLowerCase()) || !fs.existsSync(abs)) return target;

  const rel = pathPart.includes('..') ? `./${path.basename(abs)}` : `./${pathPart.replace(/^\.\//, '')}`;
  const dest = path.resolve(path.dirname(outFile), rel);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.copyFileSync(abs, dest);
  stats.imagesCopied += 1;
  return rel + hash;
}

function sanitizeSyncedText(text) {
  return text.replace(
    /\/(Users|home)\/([\w.-]+)(?=\/|[\s`'"<>),]|$)/gi,
    (full, root, user) => (root.toLowerCase() === 'home' && user === 'duduclaw') ? full : `/${root}/<user>`,
  );
}

function transformLinks(body, { sourceFile, outFile, locale, pageIndex, currentId }) {
  const masked = maskCode(body);
  let text = masked.text;

  // Replace third-party shields.io badges with plain text so /docs/ never makes
  // external image requests (keeping img-src 'self' data: strict).
  text = text.replace(/!\[([^\]]*)\]\(https?:\/\/img\.shields\.io\/[^)\s]+(?:\s+"[^"]*")?\)/gi, (_m, alt) => alt || '');
  text = text.replace(/<img\b[^>]*\bsrc=(['"])https?:\/\/img\.shields\.io\/[^'"]*\1[^>]*>/gi, '');

  // Images first, so the link pass never sees them.
  text = text.replace(/!\[([^\]]*)\]\(([^)\s]+)(\s+"[^"]*")?\)/g, (_m, alt, target, title) => {
    const next = handleImage(target, sourceFile, outFile);
    return `![${alt}](${next}${title || ''})`;
  });

  // Inline links. The label may itself contain an image (badge links), so one
  // level of `![...]` nesting is allowed inside it.
  const LINK_RE = /(^|[^!])\[((?:[^[\]]|!\[[^\]]*\])*)\]\(([^)\s]+)(\s+"[^"]*")?\)/g;
  text = text.replace(LINK_RE, (_m, lead, label, target, title) => {
    const r = resolveLink(target, sourceFile, locale, pageIndex, currentId);
    if (r.plain) return `${lead}${label}`;
    return `${lead}[${label}](${r.href}${title || ''})`;
  });

  // Raw HTML anchors occur in platform notices as well as Markdown links.
  // Resolve them through the same public whitelist, outside masked code blocks.
  text = text.replace(/<a\b([^>]*?)\bhref=(['"])(.*?)\2([^>]*)>([\s\S]*?)<\/a>/gi, (_m, before, quote, target, after, label) => {
    const r = resolveLink(target, sourceFile, locale, pageIndex, currentId);
    if (r.plain) return label;
    const href = r.href.replaceAll('&', '&amp;').replaceAll(quote, quote === '"' ? '&quot;' : '&#39;');
    return `<a${before}href=${quote}${href}${quote}${after}>${label}</a>`;
  });

  // Bare GitHub URLs would be auto-linked by GFM; defuse them into code spans
  // unless they point at a Releases or Security Advisories page.
  text = text.replace(/(^|[\s(|>])(https:\/\/(?:www\.)?github\.com\/[^\s)|<>\]]+)/g, (m, lead, url) => {
    if (/\/(releases|security\/advisories)(\/|$|\?|#)/i.test(url)) return m;
    stats.links.bareGithubDefused += 1;
    return `${lead}\`${url}\``;
  });

  return unmaskCode(text, masked.store);
}

// -------------------------------------------------------------- page model

/**
 * A page to emit.
 * @typedef {{ id: string, locale: 'root'|'en'|'ja', source: string,
 *             enOnly?: boolean, origin: 'platform'|'os' }} Page
 */

export function collectPlatformPages(platformDocsDir = PLATFORM_DOCS, options = {}) {
  /** @type {Page[]} */
  const pages = [];
  if (!fs.existsSync(platformDocsDir) || !fs.statSync(platformDocsDir).isDirectory()) {
    throw new Error(
      `sync-docs: required platform docs directory not found at ${platformDocsDir} ` +
        `(set DUDUCLAW_PLATFORM_DOCS to the pinned ${PLATFORM_DOCS_VERSION} platform docs checkout)`,
    );
  }

  verifyApprovedPlatformSource(platformDocsDir, options);

  for (const section of SECTIONS) {
    const dir = path.join(platformDocsDir, section);
    if (!fs.existsSync(dir) || !fs.statSync(dir).isDirectory()) {
      throw new Error(
        `sync-docs: required whitelisted platform docs section missing: ${section} (${dir})`,
      );
    }

    const sectionStartCount = pages.length;

    const englishFiles = fs
      .readdirSync(dir, { withFileTypes: true })
      .filter((e) => e.isFile() && isMarkdown(e.name))
      .map((e) => path.join(dir, e.name));

    for (const file of englishFiles) {
      const id = `${section}/${slugForBasename(file)}`;
      if (EXCLUDED_PLATFORM_IDS.has(id)) continue;
      pages.push({ id, locale: 'en', source: file, origin: 'platform' });

      const zh = path.join(dir, 'zh-TW', path.basename(file));
      if (fs.existsSync(zh)) {
        pages.push({ id, locale: 'root', source: zh, origin: 'platform' });
      } else {
        // No Chinese twin: publish the English original at the root slug so
        // the default sidebar has no holes.
        pages.push({ id, locale: 'root', source: file, enOnly: true, origin: 'platform' });
      }

      const ja = path.join(dir, 'ja-JP', path.basename(file));
      if (fs.existsSync(ja)) {
        pages.push({ id, locale: 'ja', source: ja, origin: 'platform' });
      }
    }

    // Translated files with no English original still deserve a page.
    for (const [subdir, locale] of Object.entries(LOCALE_DIRS)) {
      const sub = path.join(dir, subdir);
      if (!fs.existsSync(sub)) continue;
      for (const e of fs.readdirSync(sub, { withFileTypes: true })) {
        if (!e.isFile() || !isMarkdown(e.name)) continue;
        if (fs.existsSync(path.join(dir, e.name))) continue;
        const id = `${section}/${slugForBasename(e.name)}`;
        if (EXCLUDED_PLATFORM_IDS.has(id)) continue;
        pages.push({ id, locale, source: path.join(sub, e.name), origin: 'platform' });
      }
    }

    if (pages.length === sectionStartCount) {
      throw new Error(
        `sync-docs: required whitelisted platform docs section is empty: ${section} (${dir})`,
      );
    }
  }
  return pages;
}

/**
 * Most OS documents have no per-language twin — some are written in Chinese,
 * some in English. A page landing in the zh-TW root locale with essentially no
 * CJK in it is an English original and says so.
 */
function looksEnglish(file) {
  const text = fs.readFileSync(file, 'utf8');
  const cjk = text.match(/[\u3400-\u9FFF\uF900-\uFAFF]/g);
  return (cjk ? cjk.length : 0) < 20;
}

function collectOsPages() {
  /** @type {Page[]} */
  const pages = [];

  const rootFiles = [
    { file: 'README.zh-TW.md', id: 'os/readme', locale: 'root' },
    { file: 'README.md', id: 'os/readme', locale: 'en' },
    { file: 'CHANGELOG.md', id: 'os/changelog', locale: 'root' },
    { file: 'SECURITY.md', id: 'os/security', locale: 'root' },
  ];
  for (const r of rootFiles) {
    const abs = path.join(REPO_ROOT, r.file);
    if (!fs.existsSync(abs)) {
      stats.warnings.push(`OS root file missing: ${r.file}`);
      continue;
    }
    pages.push({
      id: r.id,
      locale: r.locale,
      source: abs,
      origin: 'os',
      enOnly: r.locale === 'root' && looksEnglish(abs),
    });
  }

  // Since 2026-09-29 the OS repo also carries translated guides in the same
  // layout as the platform repo (`<dir>/zh-TW/x.md`, `<dir>/ja-JP/x.md`, the
  // English original at `<dir>/x.md`). Map those directories to locales the
  // same way; without this the translations were published as separate
  // pages at `os/guides/zh-TW/x` in the root locale.
  for (const abs of walk(OS_DOCS, isMarkdown)) {
    const rel = path.relative(OS_DOCS, abs);
    const dir = path.dirname(rel);
    const parts = dir === '.' ? [] : dir.split(path.sep);
    const last = parts[parts.length - 1];
    if (last && Object.prototype.hasOwnProperty.call(LOCALE_DIRS, last)) {
      const id = ['os', ...parts.slice(0, -1), slugForBasename(abs)].join('/');
      pages.push({ id, locale: LOCALE_DIRS[last], source: abs, origin: 'os' });
      continue;
    }
    const id = ['os', ...parts, slugForBasename(abs)].join('/');
    const zhTwin = path.join(path.dirname(abs), 'zh-TW', path.basename(abs));
    if (fs.existsSync(zhTwin)) {
      pages.push({ id, locale: 'en', source: abs, origin: 'os' });
    } else {
      pages.push({ id, locale: 'root', source: abs, origin: 'os', enOnly: looksEnglish(abs) });
    }
  }
  return pages;
}

// -------------------------------------------------------------------- main

function rmrf(dir) {
  fs.rmSync(dir, { recursive: true, force: true });
}

function copyTree(from, to) {
  if (!fs.existsSync(from)) return 0;
  let n = 0;
  for (const abs of walk(from)) {
    const dest = path.join(to, path.relative(from, abs));
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.copyFileSync(abs, dest);
    n += 1;
  }
  return n;
}

export function stripEmptyUnreleasedSection(body) {
  const lines = body.replace(/\r\n/g, '\n').split('\n');
  const out = [];
  let fence = null;

  for (let i = 0; i < lines.length; ) {
    const line = lines[i];

    if (fence) {
      out.push(line);
      const close = /^ {0,3}(`{3,}|~{3,})[ \t]*$/.exec(line);
      if (close && close[1][0] === fence.char && close[1].length >= fence.len) {
        fence = null;
      }
      i += 1;
      continue;
    }

    const open = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    if (open && !(open[1][0] === '`' && open[2].includes('`'))) {
      fence = { char: open[1][0], len: open[1].length };
      out.push(line);
      i += 1;
      continue;
    }

    if (/^ {0,3}##[ \t]+\[Unreleased\](?:[ \t]+#+)?[ \t]*$/.test(line)) {
      let j = i + 1;
      while (j < lines.length && /^[ \t]*$/.test(lines[j])) {
        j += 1;
      }
      if (j === lines.length || /^ {0,3}##(?:[ \t]+|$)/.test(lines[j])) {
        if (j === lines.length) {
          while (out.length > 0 && /^[ \t]*$/.test(out[out.length - 1])) {
            out.pop();
          }
        }
        i = j;
        continue;
      }
    }

    out.push(line);
    i += 1;
  }

  return out.join('\n');
}

/**
 * Strip unpublished changelog sections (`## [Unreleased]` and any
 * `## [...] - 待發布` / `Unreleased` heading plus its body) from the public
 * docs build using a CommonMark fenced-code-block state machine.
 */
export function stripUnreleasedChangelogSections(body) {
  const lines = body.replace(/\r\n/g, '\n').split('\n');
  const out = [];
  let fence = null;
  let skipping = false;

  const isUnpublishedHeading = (line) =>
    /^ {0,3}##[ \t]+\[Unreleased\](?:[ \t]+#+)?[ \t]*$/i.test(line) ||
    /^ {0,3}##[ \t]+.*(?:[-–—][ \t]*(?:待發布|待發佈|Unreleased))(?:[ \t]+#+)?[ \t]*$/i.test(line);

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];

    if (fence) {
      if (!skipping) out.push(line);
      const close = /^ {0,3}(`{3,}|~{3,})[ \t]*$/.exec(line);
      if (close && close[1][0] === fence.char && close[1].length >= fence.len) {
        fence = null;
      }
      continue;
    }

    const open = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line);
    if (open && !(open[1][0] === '`' && open[2].includes('`'))) {
      fence = { char: open[1][0], len: open[1].length };
      if (!skipping) out.push(line);
      continue;
    }

    if (/^ {0,3}##(?:[ \t]+|$)/.test(line)) {
      if (isUnpublishedHeading(line)) {
        skipping = true;
        continue;
      }
      skipping = false;
    }

    if (!skipping) out.push(line);
  }

  return out.join('\n').replace(/\n{3,}/g, '\n\n').trimEnd();
}

/**
 * Remove direct email addresses (`info@dudustudio.monster` / `mailto:`) from
 * the public synced os/security docs pages across all locales while preserving
 * GitHub Private Vulnerability Reporting and the statutory privacy disclosure link.
 */
export function sanitizePublicSecurityDoc(body) {
  let out = body.replace(/\r\n/g, '\n');
  out = out.replace(
    /###\s+Alternative:\s*Email[\s\S]*?(?=\n###\s|\n##\s|$)/i,
    [
      '### Statutory Disclosure Channel',
      '',
      'For statutory privacy or legal compliance notices when GitHub Private Vulnerability Reporting is unavailable, use the official disclosure channels published on the [Dudu Technology Ltd. Privacy Policy](https://www.dudustudio.monster/privacy.html).',
      '',
    ].join('\n'),
  );
  out = out.replace(/mailto:info@dudustudio\.monster/gi, 'https://www.dudustudio.monster/privacy.html');
  out = out.replace(/\*\*info@dudustudio\.monster\*\*/gi, '[Dudu Technology Ltd. Privacy Policy](https://www.dudustudio.monster/privacy.html)');
  out = out.replace(/info@dudustudio\.monster/gi, 'https://www.dudustudio.monster/privacy.html');
  return out;
}

// The pinned v1.90.0 source carries the pre-release RM-247 copy. Keep the
// technical sections and development evidence from the verified source.
const GOOGLE_SETUP_RELEASE_COPY = {
  root: {
    title: 'Google 帳號自動建置與分步卡片引導',
    status: '核心 v1.90.0 與桌面版 desktop-v1.90.0 已正式發布。RM-247 提供外部瀏覽器分步卡片與 OAuth 用戶端 JSON 匯入。預設桌面精靈尚未接上原生瀏覽器自動建置。',
    verification: '下列為功能開發階段的驗證紀錄，紀錄依當時的提交與分支列出。各項未驗證狀態反映當時的測試範圍。',
  },
  en: {
    title: 'Google Account Auto-Setup and Step-Card Guided Onboarding',
    status: 'Core v1.90.0 and desktop-v1.90.0 are available. RM-247 adds browser step cards and OAuth JSON import. The default desktop wizard still lacks native automation.',
    verification: 'These records describe verification during feature development, by commit and branch. The unverified items reflect the scope of those checks.',
  },
  ja: {
    title: 'Google アカウント自動セットアップとステップカード案内',
    status: 'コア v1.90.0 とデスクトップ版 desktop-v1.90.0 は公開済みです。RM-247 は外部ブラウザでのステップカード案内と OAuth クライアント JSON の取り込みを提供します。既定のデスクトップウィザードはネイティブブラウザの自動操作に未対応です。',
    verification: '以下は機能開発時の検証記録です。当時のコミットとブランチを記載し、未検証項目はその時点の検証範囲を示します。',
  },
};

function googleSetupOverviewCopy(raw, locale) {
  const row = /^\| 87 \| \[[^\r\n]+\]\(87-google-auto-setup\.md\) \| [^\r\n]+ \|$/gm;
  const copy = GOOGLE_SETUP_RELEASE_COPY[locale];
  if (!copy || raw.match(row)?.length !== 1) {
    throw new Error('sync-docs: the RM-247 overview row changed; review the release copy');
  }
  return raw.replace(row, `| 87 | [${copy.title}](87-google-auto-setup.md) | ${copy.status} |`);
}

function googleSetupReleaseCopy(raw, locale) {
  const copy = GOOGLE_SETUP_RELEASE_COPY[locale];
  const lines = raw.replace(/\r\n/g, '\n').split('\n');
  const scope = lines.findIndex(line => line.startsWith('## 1. '));
  const design = lines.findIndex(line => line.startsWith('## 2. '));
  const verification = lines.findIndex(line => line.startsWith('## 6. '));
  const firstCheck = lines.findIndex((line, index) => index > verification && line.startsWith('1. **'));
  const signoff = lines.findIndex((line, index) => index > firstCheck && line.startsWith('5. **'));
  if (!copy || scope < 3 || design <= scope || verification <= design ||
      firstCheck <= verification || signoff <= firstCheck ||
      !lines[2].startsWith('> ') || !lines[2].includes(' · [') ||
      !lines[scope - 2].includes('`v1.89.0`') || lines.slice(signoff + 1).some(line => line.trim())) {
    throw new Error('sync-docs: the RM-247 upstream guide changed; review the release copy');
  }

  const languageLinks = lines[2].replace(/^> .*? · /, '> ');
  const setupLinks = lines[scope - 2].replace('`v1.89.0`', '`v1.90.0`');
  return [
    `# ${copy.title}`, '', copy.status, '', languageLinks, '',
    lines[scope], '', setupLinks, '',
    ...lines.slice(design, verification),
    lines[verification], '', copy.verification, '', lines[verification + 2], '',
    ...lines.slice(firstCheck, signoff),
  ].join('\n');
}

function main() {
  const provenance = verifyApprovedPlatformSource(PLATFORM_DOCS);
  writePlatformSourceInfo(provenance, SOURCE_INFO_JSON);
  const pages = [...collectPlatformPages(PLATFORM_DOCS, { allowUnpinned: true }), ...collectOsPages()];

  // Index every source file so links between them can be rewritten.
  const pageIndex = new Map();
  for (const p of pages) {
    if (!pageIndex.has(p.source)) pageIndex.set(p.source, p);
  }

  rmrf(OUT);
  fs.mkdirSync(OUT, { recursive: true });

  const seen = new Set();
  for (const p of pages) {
    const key = `${p.locale}:${p.id}`;
    if (seen.has(key)) {
      stats.warnings.push(`duplicate page id skipped: ${key} (${p.source})`);
      continue;
    }
    seen.add(key);

    const outFile = filePathFor(p.id, p.locale);
    let raw = sanitizeSyncedText(fs.readFileSync(p.source, 'utf8'));
    if (p.origin === 'platform') {
      if (p.id === 'features/87-google-auto-setup') raw = googleSetupReleaseCopy(raw, p.locale);
      if (p.id === 'features/index') raw = googleSetupOverviewCopy(raw, p.locale);
    }
    const fallbackTitle = path.basename(p.source, '.md');
    const { title, description, body } = extractFrontmatterParts(raw, fallbackTitle);

    const effectiveBody =
      p.id === 'os/changelog'
        ? stripUnreleasedChangelogSections(stripEmptyUnreleasedSection(body))
        : p.id === 'os/security'
          ? sanitizePublicSecurityDoc(body)
          : body;
    const transformed = transformLinks(effectiveBody, {
      sourceFile: p.source,
      outFile,
      locale: p.locale,
      pageIndex,
      currentId: p.id,
    });

    const fm = ['---', `title: ${JSON.stringify(title)}`];
    if (description) fm.push(`description: ${JSON.stringify(description)}`);
    fm.push('---', '');

    const notices = [];
    if (p.enOnly) notices.push(EN_ONLY_NOTICE);
    if (p.origin === 'platform' && STALE_OS_PLATFORM_IDS.has(p.id)) {
      notices.push(staleOsPlatformNotice(p.locale));
    }
    fs.mkdirSync(path.dirname(outFile), { recursive: true });
    fs.writeFileSync(outFile, `${fm.join('\n')}${notices.join('\n')}${transformed.replace(/^\n+/, '')}\n`);

    stats.pages[p.locale] += 1;
    stats.bySource[p.origin] += 1;
    if (p.enOnly) stats.enFallbackPages += 1;
  }

  const handAuthored = copyTree(CONTENT_SRC, OUT);

  const startLinks = START_SLUGS.filter((slug) => seen.has(`root:${slug}`));
  fs.writeFileSync(START_LINKS_JSON, `${JSON.stringify(startLinks, null, 2)}\n`);
  for (const slug of START_SLUGS) {
    if (!startLinks.includes(slug)) {
      stats.warnings.push(`start-group slug has no page, dropped from sidebar: ${slug}`);
    }
  }

  // ------------------------------------------------------------- report
  const total = stats.pages.root + stats.pages.en + stats.pages.ja;
  const lines = [
    'sync-docs: content tree rebuilt',
    `  platform docs : ${fs.existsSync(PLATFORM_DOCS) ? PLATFORM_DOCS : `${PLATFORM_DOCS} (MISSING)`}`,
    `  os docs       : ${OS_DOCS}`,
    `  output        : ${path.relative(SITE_ROOT, OUT)}   base=${BASE}`,
    '',
    `  pages          ${total} total  (zh-TW ${stats.pages.root} · en ${stats.pages.en} · ja ${stats.pages.ja})`,
    `  by source      platform ${stats.bySource.platform} · os repo ${stats.bySource.os}`,
    `  hand-authored  ${handAuthored} file(s) from content-src/`,
    `  start group    ${startLinks.length}/${START_SLUGS.length} slug(s) available`,
    `  en-at-root     ${stats.enFallbackPages} page(s) published in zh-TW with the English-original notice`,
    '',
    `  links rewritten to site paths   ${stats.links.rewritten}`,
    `  links plain-texted (not public) ${stats.links.plaintextOutsideWhitelist}`,
    `  links plain-texted (github.com) ${stats.links.plaintextGithub}`,
    `  bare github URLs defused        ${stats.links.bareGithubDefused}`,
    `  github Releases links kept      ${stats.links.keptGithubReleases}`,
    `  images copied                   ${stats.imagesCopied}`,
  ];
  for (const w of stats.warnings) lines.push(`  WARN ${w}`);
  console.log(lines.join('\n'));
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}
