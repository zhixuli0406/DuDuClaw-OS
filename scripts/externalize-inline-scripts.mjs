#!/usr/bin/env node
/**
 * Extract all executable inline <script> blocks from generated HTML files into
 * deduplicated SHA-256 content-addressed external .js files under _astro/.
 * Preserves non-executable data scripts (e.g. application/ld+json) and fails
 * closed if any executable inline script remains.
 */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HTML_TOKEN_RE =
  /<!--[\s\S]*?-->|<style\b[^>]*>[\s\S]*?<\/style(?:[\t\n\f\r /][^>]*)?>|<script\b([^>]*)>([\s\S]*?)<\/script(?:[\t\n\f\r /][^>]*)?>/giu;

const NON_EXECUTABLE_SCRIPT_TYPES = new Set([
  'application/ld+json',
  'application/json',
  'importmap',
  'speculationrules',
  'text/plain',
  'text/template',
  'text/html',
]);

function readAttribute(attrs, name) {
  const match = attrs.match(
    new RegExp(`(?:^|\\s)${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'=<>\`]+))`, 'iu'),
  );
  return match ? (match[1] ?? match[2] ?? match[3] ?? null) : null;
}

function hasSrcAttribute(attrs) {
  return /(?:^|\s)src(?:\s*=|\s|$)/iu.test(attrs);
}

function isExecutableScriptType(attrs) {
  const rawType = readAttribute(attrs, 'type');
  if (!rawType) return true;
  const normalized = rawType.split(';')[0].trim().toLowerCase();
  if (!normalized) return true;
  return !NON_EXECUTABLE_SCRIPT_TYPES.has(normalized);
}

function normalizeBasePrefix(docsBase) {
  const raw = docsBase ?? '/docs';
  const collapsed = `/${raw}`.replace(/\/{2,}/gu, '/').replace(/\/+$/u, '');
  return collapsed === '' ? '' : collapsed;
}

export function findExecutableInlineScripts(html) {
  const found = [];
  for (const match of html.matchAll(HTML_TOKEN_RE)) {
    const token = match[0];
    if (!token.toLowerCase().startsWith('<script')) continue;
    const attrs = match[1] ?? '';
    const body = match[2] ?? '';
    if (hasSrcAttribute(attrs)) continue;
    if (!isExecutableScriptType(attrs)) continue;
    if (!body.trim()) continue;
    found.push({ attrs: attrs.trim(), body });
  }
  return found;
}

export function externalizeInlineScriptsInHtml(html, { docsBase = '/docs', assetSubdir = '_astro', registry = new Map() } = {}) {
  const basePrefix = normalizeBasePrefix(docsBase);
  let replaced = 0;

  const output = html.replace(HTML_TOKEN_RE, (token, attrs = '', body = '') => {
    if (!token.toLowerCase().startsWith('<script')) return token;
    if (hasSrcAttribute(attrs)) return token;
    if (!isExecutableScriptType(attrs)) return token;
    const normalizedBody = body.trim();
    if (!normalizedBody) return token;

    const digest = crypto.createHash('sha256').update(normalizedBody, 'utf8').digest('hex').slice(0, 16);
    const filename = `inline-${digest}.js`;
    if (!registry.has(filename)) {
      registry.set(filename, `${normalizedBody}\n`);
    }

    const cleanAttrs = attrs.trim();
    const attrPrefix = cleanAttrs ? ` ${cleanAttrs}` : '';
    const src = `${basePrefix}/${assetSubdir}/${filename}`;
    replaced += 1;
    return `<script${attrPrefix} src="${src}"></script>`;
  });

  return { html: output, replaced };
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

export function externalizeInlineScripts(docsDir, { docsBase = '/docs', assetSubdir = '_astro', verifyRoot = null } = {}) {
  const resolvedDocs = path.resolve(docsDir);
  if (!fs.existsSync(resolvedDocs) || !fs.statSync(resolvedDocs).isDirectory()) {
    throw new Error(`docs directory not found: ${resolvedDocs}`);
  }

  const registry = new Map();
  const htmlFiles = walkHtml(resolvedDocs).sort();
  let pagesUpdated = 0;
  let scriptsReplaced = 0;

  for (const file of htmlFiles) {
    const original = fs.readFileSync(file, 'utf8');
    const { html, replaced } = externalizeInlineScriptsInHtml(original, {
      docsBase,
      assetSubdir,
      registry,
    });
    if (replaced > 0) {
      fs.writeFileSync(file, html, 'utf8');
      pagesUpdated += 1;
      scriptsReplaced += replaced;
    }
  }

  const assetDir = path.join(resolvedDocs, assetSubdir);
  fs.mkdirSync(assetDir, { recursive: true });
  for (const [filename, content] of registry.entries()) {
    fs.writeFileSync(path.join(assetDir, filename), content, 'utf8');
  }

  const checkDir = path.resolve(verifyRoot || resolvedDocs);
  const violations = [];
  for (const file of walkHtml(checkDir).sort()) {
    const content = fs.readFileSync(file, 'utf8');
    const remaining = findExecutableInlineScripts(content);
    if (remaining.length > 0) {
      violations.push(`${path.relative(checkDir, file)} (${remaining.length})`);
    }
  }
  if (violations.length > 0) {
    throw new Error(`executable inline scripts remain: ${violations.slice(0, 10).join(', ')}`);
  }

  return {
    htmlFilesScanned: htmlFiles.length,
    pagesUpdated,
    scriptsReplaced,
    uniqueExternalFiles: registry.size,
  };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const docsDir = process.argv[2];
  const docsBase = process.argv[3] || process.env.DOCS_BASE || '/docs';
  const verifyRoot = process.argv[4] || null;
  if (!docsDir) {
    console.error('Usage: externalize-inline-scripts.mjs <docs-dir> [docs-base] [verify-root]');
    process.exitCode = 2;
  } else {
    const summary = externalizeInlineScripts(docsDir, { docsBase, verifyRoot });
    console.log(
      `Externalized ${summary.scriptsReplaced} inline scripts across ${summary.pagesUpdated}/${summary.htmlFilesScanned} pages into ${summary.uniqueExternalFiles} deduplicated files`,
    );
  }
}
