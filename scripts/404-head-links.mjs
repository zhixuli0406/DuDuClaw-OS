#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';

const HEAD_BOUNDS_TOKEN =
  /<!--[\s\S]*?-->|<script\b[^>]*>[\s\S]*?<\/script(?:[\t\n\f\r /][^>]*)?>|<style\b[^>]*>[\s\S]*?<\/style(?:[\t\n\f\r /][^>]*)?>|<head\b[^>]*>|<\/head(?:[\t\n\f\r /][^>]*)?>/giu;
const HEAD_INNER_TOKEN =
  /<!--[\s\S]*?-->|<script\b[^>]*>[\s\S]*?<\/script(?:[\t\n\f\r /][^>]*)?>|<style\b[^>]*>[\s\S]*?<\/style(?:[\t\n\f\r /][^>]*)?>|<link\b[^>]*>|<meta\b[^>]*>/giu;
const NOINDEX_META = '<meta name="robots" content="noindex, nofollow"/>';

function attribute(tag, name) {
  const match = tag.match(
    new RegExp(`(?:^|\\s)${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'=<>\`]+))`, 'iu'),
  );
  return match ? (match[1] ?? match[2] ?? match[3] ?? null) : null;
}

function findHeadBounds(html) {
  let openStart = -1;
  let openEnd = -1;
  for (const match of html.matchAll(HEAD_BOUNDS_TOKEN)) {
    const token = match[0];
    const lower = token.toLowerCase();
    if (lower.startsWith('<!--') || lower.startsWith('<script') || lower.startsWith('<style')) {
      continue;
    }
    if (openStart === -1) {
      if (lower.startsWith('<head')) {
        openStart = match.index;
        openEnd = match.index + token.length;
      }
    } else if (lower.startsWith('</head')) {
      return { openStart, openEnd, closeStart: match.index, closeEnd: match.index + token.length };
    }
  }
  return null;
}

function isInvalid404HeadLink(tag) {
  const rel = attribute(tag, 'rel');
  const href = attribute(tag, 'href');
  if (!rel || !href) {
    return false;
  }
  const tokens = rel.toLowerCase().split(/\s+/u);
  const isCanonical = tokens.includes('canonical');
  const isHreflangAlternate = tokens.includes('alternate') && attribute(tag, 'hreflang') !== null;
  if (!isCanonical && !isHreflangAlternate) {
    return false;
  }
  try {
    const url = new URL(href);
    return ['http:', 'https:'].includes(url.protocol) && /\/404\/$/u.test(url.pathname) && !url.search && !url.hash;
  } catch {
    return false;
  }
}

function isInvalid404OgUrlMeta(tag) {
  const prop = attribute(tag, 'property');
  if (!prop || prop.trim().toLowerCase() !== 'og:url') {
    return false;
  }
  const content = attribute(tag, 'content');
  if (!content) {
    return true;
  }
  try {
    const url = new URL(content);
    return ['http:', 'https:'].includes(url.protocol) && /\/404\/$/u.test(url.pathname) && !url.search && !url.hash;
  } catch {
    return false;
  }
}

export function sanitize404HeadHtml(original) {
  const bounds = findHeadBounds(original);
  if (!bounds) {
    throw new Error('404 page is missing a <head> element');
  }
  let removed = 0;
  let removedOgUrl = 0;
  let robotsHandled = false;
  let replacedRobots = false;
  let headInner = original.slice(bounds.openEnd, bounds.closeStart).replace(HEAD_INNER_TOKEN, (token) => {
    const lower = token.toLowerCase();
    if (lower.startsWith('<!--') || lower.startsWith('<script') || lower.startsWith('<style')) {
      return token;
    }
    if (lower.startsWith('<link')) {
      if (!isInvalid404HeadLink(token)) return token;
      removed += 1;
      return '';
    }
    if (lower.startsWith('<meta')) {
      if (isInvalid404OgUrlMeta(token)) {
        removedOgUrl += 1;
        return '';
      }
      const name = attribute(token, 'name');
      if (name && name.trim().toLowerCase() === 'robots') {
        if (!robotsHandled) {
          robotsHandled = true;
          replacedRobots = true;
          return NOINDEX_META;
        }
        return '';
      }
    }
    return token;
  });
  if (removed !== 5) {
    throw new Error(`expected exactly 5 invalid canonical/hreflang 404 links, found ${removed}`);
  }
  if (removedOgUrl !== 1) {
    throw new Error(`expected exactly 1 invalid og:url 404 meta, found ${removedOgUrl}`);
  }
  let addedRobots = false;
  if (!robotsHandled) {
    headInner = `${NOINDEX_META}${headInner}`;
    addedRobots = true;
  }
  const html = original.slice(0, bounds.openEnd) + headInner + original.slice(bounds.closeStart);
  return { html, removed, removedOgUrl, addedRobots, replacedRobots };
}

/** Remove Starlight's non-existent canonical/hreflang/og:url 404 metadata and enforce noindex in <head>. */
export function sanitize404Head(file) {
  const metadata = fs.lstatSync(file);
  if (!metadata.isFile() || metadata.isSymbolicLink()) {
    throw new Error('404 page must be a regular file');
  }
  const original = fs.readFileSync(file, 'utf8');
  const { html, removed, removedOgUrl, addedRobots, replacedRobots } = sanitize404HeadHtml(original);

  const temporary = path.join(path.dirname(file), `.${path.basename(file)}.${randomUUID()}.tmp`);
  try {
    fs.writeFileSync(temporary, html, {
      encoding: 'utf8',
      flag: 'wx',
      mode: metadata.mode & 0o777,
    });
    fs.renameSync(temporary, file);
  } finally {
    fs.rmSync(temporary, { force: true });
  }
  return { removed, removedOgUrl, addedRobots, replacedRobots };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const file = process.argv[2];
  if (!file || process.argv.length !== 3) {
    console.error('Usage: 404-head-links.mjs <generated-404.html>');
    process.exitCode = 2;
  } else {
    const result = sanitize404Head(path.resolve(file));
    const robotsNote = result.replacedRobots
      ? ', updated robots meta to noindex'
      : result.addedRobots
        ? ', added noindex meta'
        : '';
    console.log(
      `Sanitized 404 head: removed ${result.removed} invalid links and ${result.removedOgUrl} og:url meta${robotsNote}`,
    );
  }
}
