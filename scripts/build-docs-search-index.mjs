#!/usr/bin/env node
/**
 * Build pure-JS static JSON search indexes per locale from the generated
 * Starlight HTML tree so docs search runs strictly under CSP without
 * WebAssembly or inline scripts. Retains complete whitespace-normalized body
 * text (zero truncation and zero symbol stripping).
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const NAMED_ENTITIES = {
  amp: '&',
  lt: '<',
  gt: '>',
  quot: '"',
  apos: "'",
  nbsp: ' ',
  middot: '·',
  mdash: '—',
  ndash: '–',
  hellip: '…',
};

export function decodeHtmlEntities(text) {
  return text.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/giu, (match, code) => {
    if (code.startsWith('#x') || code.startsWith('#X')) {
      const n = Number.parseInt(code.slice(2), 16);
      return Number.isFinite(n) ? String.fromCodePoint(n) : match;
    }
    if (code.startsWith('#')) {
      const n = Number.parseInt(code.slice(1), 10);
      return Number.isFinite(n) ? String.fromCodePoint(n) : match;
    }
    const lower = code.toLowerCase();
    return Object.prototype.hasOwnProperty.call(NAMED_ENTITIES, lower)
      ? NAMED_ENTITIES[lower]
      : match;
  });
}

function stripTags(html) {
  return decodeHtmlEntities(html.replace(/<[^>]+>/gu, ' '))
    .replace(/\s+/gu, ' ')
    .trim();
}

function normalizeBasePrefix(docsBase) {
  const raw = docsBase ?? '/docs';
  const collapsed = `/${raw}`.replace(/\/{2,}/gu, '/').replace(/\/+$/u, '');
  return collapsed === '' ? '' : collapsed;
}

export function localeForRelativeHtml(relPosix) {
  if (relPosix === 'en/index.html' || relPosix.startsWith('en/')) return 'en';
  if (relPosix === 'ja/index.html' || relPosix.startsWith('ja/')) return 'ja';
  return 'zh-TW';
}

export function urlForRelativeHtml(relPosix, docsBase = '/docs') {
  const prefix = normalizeBasePrefix(docsBase);
  if (relPosix === 'index.html') return `${prefix}/`;
  if (relPosix.endsWith('/index.html')) {
    return `${prefix}/${relPosix.slice(0, -'index.html'.length)}`;
  }
  return `${prefix}/${relPosix}`;
}

export function extractDocRecord(html, relPosix, docsBase = '/docs') {
  const url = urlForRelativeHtml(relPosix, docsBase);

  const h1Match = html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/iu);
  const titleMatch = html.match(/<title\b[^>]*>([\s\S]*?)<\/title>/iu);
  const rawTitle = h1Match
    ? stripTags(h1Match[1])
    : titleMatch
      ? stripTags(titleMatch[1]).replace(/\s*\|\s*DuDuClaw OS.*$/u, '').trim()
      : url;

  const descMatch = html.match(/<meta\b[^>]*\bname=(["'])description\1[^>]*>/iu);
  let description = '';
  if (descMatch) {
    const contentMatch = descMatch[0].match(/\bcontent=(?:"([^"]*)"|'([^']*)')/iu);
    if (contentMatch) {
      description = decodeHtmlEntities(contentMatch[1] ?? contentMatch[2] ?? '').trim();
    }
  }

  const mainMatch = html.match(/<main\b[^>]*>([\s\S]*?)<\/main>/iu);
  let scope = mainMatch ? mainMatch[1] : html;

  scope = scope
    .replace(/<!--[\s\S]*?-->/gu, ' ')
    .replace(/<script\b[^>]*>[\s\S]*?<\/script>/giu, ' ')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/giu, ' ')
    .replace(/<template\b[^>]*>[\s\S]*?<\/template>/giu, ' ')
    .replace(/<svg\b[^>]*>[\s\S]*?<\/svg>/giu, ' ')
    .replace(/<footer\b[^>]*>[\s\S]*?<\/footer>/giu, ' ')
    .replace(/<div\b[^>]*class="[^"]*\bddc-footer\b[^"]*"[\s\S]*$/iu, ' ')
    .replace(/<span\b[^>]*class="[^"]*\bsr-only\b[^"]*"[^>]*>[\s\S]*?<\/span>/giu, ' ');

  const headings = [];
  const seenHeadings = new Set();
  for (const match of scope.matchAll(/<h[23]\b[^>]*>([\s\S]*?)<\/h[23]>/giu)) {
    const text = stripTags(match[1]);
    if (text && !seenHeadings.has(text)) {
      seenHeadings.add(text);
      headings.push(text);
    }
  }

  const body = stripTags(scope);

  return {
    u: url,
    t: rawTitle,
    d: description,
    h: headings,
    b: body,
  };
}

function walkHtml(dir, acc = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const abs = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      walkHtml(abs, acc);
    } else if (entry.isFile() && entry.name.endsWith('.html')) {
      acc.push(abs);
    }
  }
  return acc;
}

export function buildDocsSearchIndex(docsDir, { docsBase = '/docs', requireAllLocales = true } = {}) {
  const resolved = path.resolve(docsDir);
  if (!fs.existsSync(resolved) || !fs.statSync(resolved).isDirectory()) {
    throw new Error(`docs directory not found: ${resolved}`);
  }

  const buckets = {
    'zh-TW': [],
    en: [],
    ja: [],
  };

  const files = walkHtml(resolved).sort();
  for (const file of files) {
    const relPosix = path.relative(resolved, file).split(path.sep).join('/');
    if (relPosix === '404.html' || relPosix.endsWith('/404.html')) continue;
    const html = fs.readFileSync(file, 'utf8');
    const locale = localeForRelativeHtml(relPosix);
    buckets[locale].push(extractDocRecord(html, relPosix, docsBase));
  }

  const counts = {};
  for (const [locale, records] of Object.entries(buckets)) {
    records.sort((a, b) => a.u.localeCompare(b.u));
    if (requireAllLocales && records.length === 0) {
      throw new Error(`search index for locale ${locale} is empty`);
    }
    const outFile = path.join(resolved, `search-index-${locale}.json`);
    fs.writeFileSync(outFile, `${JSON.stringify(records)}\n`, 'utf8');
    counts[locale] = records.length;
  }

  return counts;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const docsDir = process.argv[2];
  const docsBase = process.argv[3] || process.env.DOCS_BASE || '/docs';
  if (!docsDir) {
    console.error('Usage: build-docs-search-index.mjs <docs-dir> [docs-base]');
    process.exitCode = 2;
  } else {
    const counts = buildDocsSearchIndex(docsDir, { docsBase });
    console.log(
      `Built static docs search indexes: zh-TW=${counts['zh-TW']} en=${counts.en} ja=${counts.ja}`,
    );
  }
}
