import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

import { sanitize404HeadHtml } from '../404-head-links.mjs';
import {
  buildDocsSearchIndex,
  extractDocRecord,
  localeForRelativeHtml,
} from '../build-docs-search-index.mjs';
import {
  externalizeInlineScripts,
  externalizeInlineScriptsInHtml,
  findExecutableInlineScripts,
} from '../externalize-inline-scripts.mjs';
import {
  computeSiteBundleDigest,
  verifyBuildProvenance,
  writeBuildProvenance,
} from '../site-provenance.mjs';
import {
  APPROVED_PLATFORM_COMMITS,
  APPROVED_PLATFORM_SECTION_TREES,
  EXCLUDED_PLATFORM_IDS,
  collectPlatformPages,
  sanitizePublicSecurityDoc,
  verifyApprovedPlatformSource,
  writePlatformSourceInfo,
} from '../../docs-site/scripts/sync-docs.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, '..', '..');

function withTempDir(fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'duduclaw-os-site-test-'));
  try {
    return fn(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function stampValidProvenance(siteDir, tmpRoot) {
  const sourceInfoPath = path.join(tmpRoot, 'platform-source.json');
  writePlatformSourceInfo(
    {
      verified: true,
      commit: [...APPROVED_PLATFORM_COMMITS][0],
      sectionTrees: { ...APPROVED_PLATFORM_SECTION_TREES },
    },
    sourceInfoPath,
  );
  return writeBuildProvenance(siteDir, sourceInfoPath);
}

function createMinimalValidSite(siteDir, tmpRoot, { docsBase = '/docs' } = {}) {
  const normBase = `/${docsBase}`.replace(/\/{2,}/gu, '/').replace(/\/+$/u, '');
  const rootPrefix = normBase.replace(/\/docs$/u, '') === '/' ? '' : normBase.replace(/\/docs$/u, '');
  const origin = 'https://os.duduclaw.dudustudio.monster';

  fs.mkdirSync(path.join(siteDir, 'assets', 'css'), { recursive: true });
  fs.mkdirSync(path.join(siteDir, 'assets', 'js'), { recursive: true });
  fs.mkdirSync(path.join(siteDir, 'docs', '_astro'), { recursive: true });
  fs.mkdirSync(path.join(siteDir, 'docs', 'en'), { recursive: true });
  fs.mkdirSync(path.join(siteDir, 'docs', 'ja'), { recursive: true });

  fs.writeFileSync(path.join(siteDir, 'assets', 'css', 'site.css'), 'body{margin:0}\n');
  fs.writeFileSync(path.join(siteDir, 'assets', 'js', 'theme-init.js'), 'window.t=1;\n');
  fs.writeFileSync(path.join(siteDir, 'assets', 'js', 'os-interactive.js'), 'window.i=1;\n');
  fs.writeFileSync(path.join(siteDir, 'assets', 'js', 'analytics-events.js'), 'window.a=1;\n');
  fs.writeFileSync(path.join(siteDir, 'plausible-init.js'), 'window.p=1;\n');
  fs.writeFileSync(path.join(siteDir, 'docs', '_astro', 'common.css'), 'body{color:#000}\n');
  fs.writeFileSync(path.join(siteDir, 'docs', '_astro', 'inline-abc.js'), 'window.d=1;\n');

  for (const f of ['robots.txt', 'llms.txt', 'llms-full.txt']) {
    fs.writeFileSync(path.join(siteDir, f), `${f}\n`);
  }

  fs.writeFileSync(
    path.join(siteDir, 'sitemap.xml'),
    [
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
      `  <url><loc>${origin}${rootPrefix}/</loc></url>`,
      `  <url><loc>${origin}${rootPrefix}/architecture.html</loc></url>`,
      `  <url><loc>${origin}${rootPrefix}/hardware.html</loc></url>`,
      `  <url><loc>${origin}${rootPrefix}/download.html</loc></url>`,
      `  <url><loc>${origin}${rootPrefix}/privacy.html</loc></url>`,
      '</urlset>',
    ].join('\n'),
  );
  fs.writeFileSync(
    path.join(siteDir, 'docs', 'sitemap-index.xml'),
    `<sitemapindex><sitemap><loc>${origin}${normBase}/sitemap-0.xml</loc></sitemap></sitemapindex>\n`,
  );
  fs.writeFileSync(
    path.join(siteDir, 'docs', 'sitemap-0.xml'),
    [
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
      `  <url><loc>${origin}${normBase}/</loc></url>`,
      `  <url><loc>${origin}${normBase}/en/</loc></url>`,
      `  <url><loc>${origin}${normBase}/ja/</loc></url>`,
      '</urlset>',
    ].join('\n'),
  );

  const landingHtml = [
    '<!doctype html><html><head>',
    '<link rel="stylesheet" href="assets/css/site.css">',
    '<script src="assets/js/theme-init.js"></script>',
    '<script async src="https://plausible.io/js/pa-em1GzaJ2tKQDemmm0Ac5j.js"></script>',
    '<script src="plausible-init.js"></script>',
    '</head><body><script src="assets/js/analytics-events.js"></script></body></html>',
  ].join('');
  for (const page of ['index.html', 'architecture.html', 'hardware.html', 'download.html', 'privacy.html']) {
    fs.writeFileSync(path.join(siteDir, page), landingHtml);
  }

  const docsPage = [
    '<!doctype html><html><head>',
    `<link rel="stylesheet" href="${normBase}/_astro/common.css">`,
    '<script async src="https://plausible.io/js/pa-em1GzaJ2tKQDemmm0Ac5j.js"></script>',
    `<script src="${rootPrefix}/plausible-init.js"></script>`,
    `<script defer src="${rootPrefix}/assets/js/analytics-events.js"></script>`,
    `<script src="${normBase}/_astro/inline-abc.js"></script>`,
    '</head><body><header>',
    `<a class="site-link site-link-plain site-link-download" href="${rootPrefix}/download.html" data-track-event="cta_primary_click" data-track-props='{"placement":"docs_header","target":"download_page"}'>Download</a>`,
    '</header><main><h1>Docs</h1></main></body></html>',
  ].join('');
  fs.writeFileSync(path.join(siteDir, 'docs', 'index.html'), docsPage);
  fs.writeFileSync(path.join(siteDir, 'docs', 'en', 'index.html'), docsPage);
  fs.writeFileSync(path.join(siteDir, 'docs', 'ja', 'index.html'), docsPage);

  const page404 = [
    '<!doctype html><html><head>',
    '<meta name="robots" content="noindex, nofollow"/>',
    `<link rel="stylesheet" href="${normBase}/_astro/common.css">`,
    '<script async src="https://plausible.io/js/pa-em1GzaJ2tKQDemmm0Ac5j.js"></script>',
    `<script src="${rootPrefix}/plausible-init.js"></script>`,
    `<script defer src="${rootPrefix}/assets/js/analytics-events.js"></script>`,
    '</head><body><h1>404</h1></body></html>',
  ].join('');
  fs.writeFileSync(path.join(siteDir, 'docs', '404.html'), page404);

  for (const [locale, url] of [
    ['zh-TW', `${normBase}/`],
    ['en', `${normBase}/en/`],
    ['ja', `${normBase}/ja/`],
  ]) {
    fs.writeFileSync(
      path.join(siteDir, 'docs', `search-index-${locale}.json`),
      JSON.stringify([{ u: url, t: 'Docs', d: '', h: [], b: 'Docs' }]),
    );
  }

  stampValidProvenance(siteDir, tmpRoot);
}

function runBundleGate(siteDir, envOverrides = {}) {
  return execFileSync('bash', [path.join(REPO_ROOT, 'scripts', 'verify-site-bundle.sh'), siteDir], {
    encoding: 'utf8',
    stdio: 'pipe',
    env: {
      ...process.env,
      LANDING_ONLY: '0',
      ALLOW_UNPINNED_PLATFORM_DOCS: '0',
      MIN_HTML_PAGES: '6',
      MIN_LOCALE_DOCS_PAGES: '1',
      ...envOverrides,
    },
  });
}

test('404-head-links strips canonical, hreflang, and og:url 404 metadata and enforces noindex', () => {
  const sample = [
    '<!DOCTYPE html><html><head>',
    '<meta charset="utf-8"/>',
    '<link rel="canonical" href="https://os.duduclaw.dudustudio.monster/docs/404/"/>',
    '<link rel="alternate" hreflang="zh-TW" href="https://os.duduclaw.dudustudio.monster/docs/404/"/>',
    '<link rel="alternate" hreflang="en" href="https://os.duduclaw.dudustudio.monster/docs/en/404/"/>',
    '<link rel="alternate" hreflang="ja" href="https://os.duduclaw.dudustudio.monster/docs/ja/404/"/>',
    '<link rel="alternate" hreflang="x-default" href="https://os.duduclaw.dudustudio.monster/docs/404/"/>',
    '<meta property="og:title" content="404"/>',
    '<meta property="og:url" content="https://os.duduclaw.dudustudio.monster/docs/404/"/>',
    '<link rel="stylesheet" href="/docs/_astro/common.css"/>',
    '</head><body><h1>404</h1></body></html>',
  ].join('');

  const result = sanitize404HeadHtml(sample);
  assert.equal(result.removed, 5);
  assert.equal(result.removedOgUrl, 1);
  assert.equal(result.addedRobots, true);
  assert.match(result.html, /<meta name="robots" content="noindex, nofollow"\/>/);
  assert.doesNotMatch(result.html, /property="og:url"/);
  assert.doesNotMatch(result.html, /\/404\//);
  assert.match(result.html, /common\.css/);
});

test('404-head-links fails closed when og:url is missing', () => {
  const sample = [
    '<!DOCTYPE html><html><head>',
    '<link rel="canonical" href="https://example.test/docs/404/"/>',
    '<link rel="alternate" hreflang="zh-TW" href="https://example.test/docs/404/"/>',
    '<link rel="alternate" hreflang="en" href="https://example.test/docs/en/404/"/>',
    '<link rel="alternate" hreflang="ja" href="https://example.test/docs/ja/404/"/>',
    '<link rel="alternate" hreflang="x-default" href="https://example.test/docs/404/"/>',
    '</head><body></body></html>',
  ].join('');

  assert.throws(() => sanitize404HeadHtml(sample), /expected exactly 1 invalid og:url/);
});

test('externalize-inline-scripts deduplicates executable scripts and respects custom DOCS_BASE', () => {
  const registry = new Map();
  const pageA = [
    '<!doctype html><html><head>',
    '<script type="application/ld+json">{"@type":"WebSite"}</script>',
    '<!-- <script>ignored()</script> -->',
    '<script src="/DuDuClaw-OS/plausible-init.js"></script>',
    '<script>window.A = 1;</script>',
    '<script type="module">export const x = 2;</script>',
    '</head><body><script>window.A = 1;</script></body></html>',
  ].join('');

  const out = externalizeInlineScriptsInHtml(pageA, { docsBase: '/DuDuClaw-OS/docs', registry });
  assert.equal(out.replaced, 3);
  assert.equal(registry.size, 2);
  assert.equal(findExecutableInlineScripts(out.html).length, 0);
  assert.match(out.html, /type="application\/ld\+json"/);
  assert.match(out.html, /<!-- <script>ignored\(\)<\/script> -->/);
  assert.match(
    out.html,
    /<script type="module" src="\/DuDuClaw-OS\/docs\/_astro\/inline-[0-9a-f]{16}\.js"><\/script>/,
  );
});

test('externalize-inline-scripts writes deduplicated files and verifies verifyRoot under DOCS_BASE', () => {
  withTempDir((tmp) => {
    const siteDir = path.join(tmp, '_site');
    const docsDir = path.join(siteDir, 'docs');
    fs.mkdirSync(path.join(docsDir, 'en'), { recursive: true });
    fs.writeFileSync(
      path.join(siteDir, 'index.html'),
      '<!doctype html><html><head><script src="assets/js/theme-init.js"></script></head><body></body></html>',
    );
    fs.writeFileSync(
      path.join(docsDir, 'index.html'),
      '<!doctype html><html><head><script>window.init = true;</script></head><body></body></html>',
    );
    fs.writeFileSync(
      path.join(docsDir, 'en', 'index.html'),
      '<!doctype html><html><head><script>window.init = true;</script></head><body></body></html>',
    );

    const summary = externalizeInlineScripts(docsDir, {
      docsBase: '/DuDuClaw-OS/docs',
      verifyRoot: siteDir,
    });
    assert.equal(summary.htmlFilesScanned, 2);
    assert.equal(summary.pagesUpdated, 2);
    assert.equal(summary.scriptsReplaced, 2);
    assert.equal(summary.uniqueExternalFiles, 1);

    const html = fs.readFileSync(path.join(docsDir, 'index.html'), 'utf8');
    assert.match(html, /src="\/DuDuClaw-OS\/docs\/_astro\/inline-[0-9a-f]{16}\.js"/);
  });
});

test('build-docs-search-index preserves complete normalized body with 50%, 100%, decompress_hint, and Japanese prolonged marks', () => {
  withTempDir((tmp) => {
    const docsDir = path.join(tmp, 'docs');
    fs.mkdirSync(path.join(docsDir, 'os', 'changelog'), { recursive: true });
    fs.mkdirSync(path.join(docsDir, 'en', 'os', 'changelog'), { recursive: true });
    fs.mkdirSync(path.join(docsDir, 'en', 'guides', 'perf'), { recursive: true });
    fs.mkdirSync(path.join(docsDir, 'ja', 'os', 'changelog'), { recursive: true });

    const filler = 'Release note details for partition layout and image packaging. '.repeat(120);
    fs.writeFileSync(
      path.join(docsDir, 'os', 'changelog', 'index.html'),
      `<!doctype html><html><head><title>變更紀錄</title></head><body><main><h1>變更紀錄</h1><p>${filler} 支援 50%、100%、decompress_hint、--long=27 與 硬體需求。</p></main></body></html>`,
    );
    fs.writeFileSync(
      path.join(docsDir, 'en', 'os', 'changelog', 'index.html'),
      `<!doctype html><html><head><title>Changelog</title></head><body><main><h1>Changelog</h1><p>${filler} Achieves 50% size cut and 100% signed verification; manifest includes decompress_hint for zstd --long=27.</p></main></body></html>`,
    );
    fs.writeFileSync(
      path.join(docsDir, 'en', 'guides', 'perf', 'index.html'),
      `<!doctype html><html><head><title>Performance</title></head><body><main><h1>Performance</h1><p>${filler} Compression target is 50% reduction with 100% integrity.</p></main></body></html>`,
    );
    fs.writeFileSync(
      path.join(docsDir, 'ja', 'os', 'changelog', 'index.html'),
      `<!doctype html><html><head><title>変更履歴</title></head><body><main><h1>変更履歴</h1><p>${filler} 50% 削減・100% 検証済み・decompress_hint と セキュアブート 対応。</p></main></body></html>`,
    );
    fs.writeFileSync(
      path.join(docsDir, '404.html'),
      '<!doctype html><html><body><main><h1>404</h1></main></body></html>',
    );

    const counts = buildDocsSearchIndex(docsDir, { docsBase: '/DuDuClaw-OS/docs' });
    assert.deepEqual(counts, { 'zh-TW': 1, en: 2, ja: 1 });
    assert.equal(localeForRelativeHtml('en/os/changelog/index.html'), 'en');

    const enRecords = JSON.parse(fs.readFileSync(path.join(docsDir, 'search-index-en.json'), 'utf8'));
    assert.equal(enRecords.length, 2);
    const matches = (records, term) =>
      records.filter((r) => `${r.t}\n${r.h.join('\n')}\n${r.d}\n${r.b}`.toLowerCase().includes(term.toLowerCase()));
    assert.equal(matches(enRecords, '50%').length, 2);
    assert.equal(matches(enRecords, '100%').length, 2);
    assert.equal(matches(enRecords, 'decompress_hint').length, 1);
    assert.equal(matches(enRecords, 'decompress_hint')[0].u, '/DuDuClaw-OS/docs/en/os/changelog/');
    assert.equal(matches(enRecords, '--long=27').length, 1);

    const jaRecords = JSON.parse(fs.readFileSync(path.join(docsDir, 'search-index-ja.json'), 'utf8'));
    assert.equal(matches(jaRecords, 'セキュアブート').length, 1);
    assert.equal(matches(jaRecords, '50%').length, 1);
    assert.equal(matches(jaRecords, '100%').length, 1);

    const rec = extractDocRecord(
      '<html><body><main><h1>A &amp; B</h1><p>Test &quot;ok&quot; 100%</p></main></body></html>',
      'index.html',
      '/DuDuClaw-OS/docs',
    );
    assert.equal(rec.u, '/DuDuClaw-OS/docs/');
    assert.equal(rec.t, 'A & B');
    assert.match(rec.b, /"ok" 100%/);
  });
});

test('sync-docs rejects unapproved git commits and missing/empty sections fail-closed', () => {
  withTempDir((tmp) => {
    assert.throws(
      () => collectPlatformPages(path.join(tmp, 'does-not-exist')),
      /required platform docs directory not found/,
    );

    const nonGit = path.join(tmp, 'non-git-docs');
    for (const s of ['features', 'guides', 'architecture', 'spec', 'api']) {
      fs.mkdirSync(path.join(nonGit, s), { recursive: true });
      fs.writeFileSync(path.join(nonGit, s, '01-demo.md'), '# Demo\n');
    }
    assert.throws(() => verifyApprovedPlatformSource(nonGit), /must be a clean git checkout pinned to v1\.90\.0/);

    const repo = path.join(tmp, 'unapproved-repo');
    const docsDir = path.join(repo, 'docs');
    for (const s of ['features', 'guides', 'architecture', 'spec', 'api']) {
      fs.mkdirSync(path.join(docsDir, s), { recursive: true });
      fs.writeFileSync(path.join(docsDir, s, '01-demo.md'), '# Demo\n');
    }
    execFileSync('git', ['init', '-q', repo]);
    execFileSync('git', ['-C', repo, 'config', 'user.email', 'test@example.invalid']);
    execFileSync('git', ['-C', repo, 'config', 'user.name', 'Test']);
    execFileSync('git', ['-C', repo, 'add', '.']);
    execFileSync('git', ['-C', repo, 'commit', '-q', '-m', 'unapproved']);
    assert.throws(() => collectPlatformPages(docsDir), /refusing unapproved platform docs commit/);

    const partial = path.join(tmp, 'partial-docs');
    fs.mkdirSync(path.join(partial, 'features'), { recursive: true });
    fs.writeFileSync(path.join(partial, 'features', '01-demo.md'), '# Demo\n');
    assert.throws(
      () => collectPlatformPages(partial, { allowUnpinned: true }),
      /required whitelisted platform docs section missing: guides/,
    );

    const emptySection = path.join(tmp, 'empty-section-docs');
    for (const s of ['features', 'guides', 'architecture', 'spec', 'api']) {
      fs.mkdirSync(path.join(emptySection, s), { recursive: true });
    }
    assert.throws(
      () => collectPlatformPages(emptySection, { allowUnpinned: true }),
      /required whitelisted platform docs section is empty: features/,
    );

    // Excluded internal guides (desktop-unblock & white-label) must never enter public docs across all locales
    assert.equal(EXCLUDED_PLATFORM_IDS.has('guides/desktop-unblock'), true);
    const exclDocs = path.join(tmp, 'excluded-docs');
    for (const s of ['features', 'guides', 'architecture', 'spec', 'api']) {
      fs.mkdirSync(path.join(exclDocs, s, 'zh-TW'), { recursive: true });
      fs.mkdirSync(path.join(exclDocs, s, 'ja-JP'), { recursive: true });
      fs.writeFileSync(path.join(exclDocs, s, '01-demo.md'), '# Demo\n');
    }
    fs.writeFileSync(path.join(exclDocs, 'guides', 'desktop-unblock.md'), '# Unblock\nClick More info -> Run anyway.\n');
    fs.writeFileSync(path.join(exclDocs, 'guides', 'zh-TW', 'desktop-unblock.md'), '# 解除阻塞\n請按其他資訊後按仍要執行。\n');
    fs.writeFileSync(path.join(exclDocs, 'guides', 'ja-JP', 'desktop-unblock.md'), '# 解除\nSmartScreen でこのまま実行。\n');
    const collected = collectPlatformPages(exclDocs, { allowUnpinned: true });
    assert.equal(
      collected.some((p) => p.id === 'guides/desktop-unblock'),
      false,
      'guides/desktop-unblock must be excluded across all locales',
    );
  });
});

test('deploy-cloudrun.sh refuses ALLOW_UNPINNED_PLATFORM_DOCS=1 and LANDING_ONLY=1', () => {
  assert.throws(
    () =>
      execFileSync('bash', [path.join(REPO_ROOT, 'scripts', 'deploy-cloudrun.sh')], {
        stdio: 'pipe',
        env: {
          ...process.env,
          GCP_PROJECT_ID: 'fixture-project',
          DEPLOYER_SA: 'site-deployer@fixture-project.iam.gserviceaccount.com',
          ALLOW_UNPINNED_PLATFORM_DOCS: '1',
          SKIP_BUILD: '1',
        },
      }),
    /refusing ALLOW_UNPINNED_PLATFORM_DOCS=1/,
  );

  assert.throws(
    () =>
      execFileSync('bash', [path.join(REPO_ROOT, 'scripts', 'deploy-cloudrun.sh')], {
        stdio: 'pipe',
        env: {
          ...process.env,
          GCP_PROJECT_ID: 'fixture-project',
          DEPLOYER_SA: 'site-deployer@fixture-project.iam.gserviceaccount.com',
          LANDING_ONLY: '1',
          SKIP_BUILD: '1',
        },
      }),
    /refusing LANDING_ONLY=1/,
  );
});

test('site-provenance and verify-site-bundle bind bundleDigest, reject post-build HTML edits, reused SKIP_DOCS=1 dist, missing JS/CSS, and missing sitemap/search pages', () => {
  withTempDir((tmp) => {
    const validSubpath = path.join(tmp, 'valid-subpath');
    createMinimalValidSite(validSubpath, tmp, { docsBase: '/DuDuClaw-OS/docs' });

    // 1. Valid bundle passes under custom DOCS_BASE=/DuDuClaw-OS/docs
    const out = runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' });
    assert.match(out, /verify-site-bundle: PASS/);
    const att = verifyBuildProvenance(validSubpath);
    assert.equal(att.bundle_digest_sha256, computeSiteBundleDigest(validSubpath).bundleDigest);

    // 2. Modifying ANY single HTML file after stamping causes fail-closed bundleDigest mismatch
    const docsIndexPath = path.join(validSubpath, 'docs', 'index.html');
    const savedDocsIndex = fs.readFileSync(docsIndexPath, 'utf8');
    fs.writeFileSync(docsIndexPath, `${savedDocsIndex}<!-- tampered -->`);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /bundle digest mismatch/,
    );
    fs.writeFileSync(docsIndexPath, savedDocsIndex);

    // 3. Omitting .build-provenance.json (as SKIP_DOCS=1 reused dist does) fails closed
    const provPath = path.join(validSubpath, '.build-provenance.json');
    fs.rmSync(provPath);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /missing or empty required artifact: \.build-provenance\.json/,
    );
    stampValidProvenance(validSubpath, tmp);

    // 4. Refuses ALLOW_UNPINNED_PLATFORM_DOCS=1
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs', ALLOW_UNPINNED_PLATFORM_DOCS: '1' }),
      /refusing ALLOW_UNPINNED_PLATFORM_DOCS=1/,
    );

    // 5. Refuses missing referenced JS file (even if provenance is re-stamped)
    fs.rmSync(path.join(validSubpath, 'docs', '_astro', 'inline-abc.js'));
    stampValidProvenance(validSubpath, tmp);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /missing referenced JS\/CSS assets/,
    );
    fs.writeFileSync(path.join(validSubpath, 'docs', '_astro', 'inline-abc.js'), 'window.d=1;\n');
    stampValidProvenance(validSubpath, tmp);

    // 6. Refuses when even 1 URL listed in docs/sitemap-0.xml is missing its HTML page
    const sm0Path = path.join(validSubpath, 'docs', 'sitemap-0.xml');
    const savedSm0 = fs.readFileSync(sm0Path, 'utf8');
    fs.writeFileSync(
      sm0Path,
      savedSm0.replace(
        '</urlset>',
        '  <url><loc>https://os.duduclaw.dudustudio.monster/DuDuClaw-OS/docs/en/missing-page/</loc></url>\n</urlset>',
      ),
    );
    stampValidProvenance(validSubpath, tmp);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /missing sitemap target pages/,
    );
    fs.writeFileSync(sm0Path, savedSm0);
    stampValidProvenance(validSubpath, tmp);

    // 7. Refuses when even 1 URL listed in search-index-en.json is missing its HTML page
    const enIdxPath = path.join(validSubpath, 'docs', 'search-index-en.json');
    const savedEnIdx = fs.readFileSync(enIdxPath, 'utf8');
    fs.writeFileSync(
      enIdxPath,
      JSON.stringify([{ u: '/DuDuClaw-OS/docs/en/missing-doc/', t: 'Missing', d: '', h: [], b: 'Missing' }]),
    );
    stampValidProvenance(validSubpath, tmp);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /missing search-index target pages/,
    );
    fs.writeFileSync(enIdxPath, savedEnIdx);
    stampValidProvenance(validSubpath, tmp);

    // 8. Refuses when locale docs count drops below threshold
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs', MIN_LOCALE_DOCS_PAGES: '2' }),
      /locale zh-TW has only 1 docs pages/,
    );

    // 9. Refuses when a docs page omits external analytics-events.js
    const enDocsPath = path.join(validSubpath, 'docs', 'en', 'index.html');
    const savedEnDocs = fs.readFileSync(enDocsPath, 'utf8');
    fs.writeFileSync(
      enDocsPath,
      savedEnDocs.replace('<script defer src="/DuDuClaw-OS/assets/js/analytics-events.js"></script>', ''),
    );
    stampValidProvenance(validSubpath, tmp);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /missing same-origin assets\/js\/analytics-events\.js|docs HTML missing external analytics-events\.js/,
    );

    // 10. Refuses when a docs page omits tracked SiteLink download CTA
    fs.writeFileSync(enDocsPath, savedEnDocs.replace('data-track-event="cta_primary_click"', ''));
    stampValidProvenance(validSubpath, tmp);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /missing tracked SiteLink download CTA/,
    );
    fs.writeFileSync(enDocsPath, savedEnDocs);
    stampValidProvenance(validSubpath, tmp);

    // 11. Refuses Windows SmartScreen bypass wording across ANY public HTML (zh-TW / en / ja)
    for (const phrase of [
      'Click More info and then Run anyway to install.',
      '請點選「其他資訊」再按「仍要執行」繼續安裝。',
      'SmartScreen が表示されたら詳細情報からこのまま実行をクリック。',
    ]) {
      fs.writeFileSync(enDocsPath, savedEnDocs.replace('<h1>Docs</h1>', `<h1>Docs</h1><p>${phrase}</p>`));
      stampValidProvenance(validSubpath, tmp);
      assert.throws(
        () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
        /Windows SmartScreen bypass wording found/,
      );
    }
    fs.writeFileSync(enDocsPath, savedEnDocs);
    stampValidProvenance(validSubpath, tmp);

    // 12. Refuses leaked /docs/guides/desktop-unblock route
    const leakedDir = path.join(validSubpath, 'docs', 'guides', 'desktop-unblock');
    fs.mkdirSync(leakedDir, { recursive: true });
    fs.writeFileSync(path.join(leakedDir, 'index.html'), savedEnDocs);
    stampValidProvenance(validSubpath, tmp);
    assert.throws(
      () => runBundleGate(validSubpath, { DOCS_BASE: '/DuDuClaw-OS/docs' }),
      /excluded internal docs route leaked/,
    );
    fs.rmSync(path.join(validSubpath, 'docs', 'guides'), { recursive: true, force: true });
    stampValidProvenance(validSubpath, tmp);
  });
});

test('build-site.sh omits .build-provenance.json when SKIP_DOCS=1 reuses existing dist', () => {
  const buildScript = fs.readFileSync(path.join(REPO_ROOT, 'scripts', 'build-site.sh'), 'utf8');
  assert.match(buildScript, /SKIP_DOCS:-0.*!=.*1/);
  assert.match(buildScript, /omitting \.build-provenance\.json/);
});

test('spec sheet preserves all 11 legacy bookmarks and embedded versus standalone platform versions', () => {
  const indexHtml = fs.readFileSync(path.join(REPO_ROOT, 'website', 'index.html'), 'utf8');
  const legacyAnchors = [
    'status',
    'trust',
    'tools',
    'desktop',
    'layers',
    'editions',
    'start',
    'docs',
    'hardware',
    'architecture',
    'co-driving',
  ];
  for (const id of legacyAnchors) {
    assert.match(
      indexHtml,
      new RegExp(`id="${id}"`),
      `expected legacy anchor #${id} in website/index.html`,
    );
  }
  assert.match(indexHtml, /href="https:\/\/github\.com\/zhixuli0406\/DuDuClaw\/releases\/tag\/desktop-v1\.90\.0"/);
  assert.match(indexHtml, /1\.88\.0/);
});

test('both isolation cutaways expose five labeled controls and a static reduced-motion mode', () => {
  const js = fs.readFileSync(path.join(REPO_ROOT, 'website/assets/js/os-interactive.js'), 'utf8');
  const css = fs.readFileSync(path.join(REPO_ROOT, 'website/assets/css/site.css'), 'utf8');
  assert.match(js, /prefers-reduced-motion:\s*reduce/);
  assert.match(js, /reducedMotion\.addEventListener\('change'/);
  assert.match(js, /reducedMotion\.matches\) return/);
  assert.match(js, /drawing\.dataset\.focusLayer = layer/);
  assert.match(js, /canvas\.getContext\('2d'\)/);
  assert.match(css, /prefers-reduced-motion:\s*reduce[\s\S]*?transition: none/);
  for (const page of ['index.html', 'architecture.html']) {
    const html = fs.readFileSync(path.join(REPO_ROOT, 'website', page), 'utf8');
    for (const layer of [1, 2, 3, 4, 5]) {
      assert.match(html, new RegExp(`data-layer-select="${layer}" aria-pressed="false" aria-controls="${page === 'index.html' ? 'hero-cutaway' : 'isolation-cutaway'}"`));
      assert.match(html, new RegExp(`data-cutaway-layer="${layer}"`));
    }
    assert.match(html, /<canvas class="trust-canvas" aria-hidden="true"><\/canvas>/);
    assert.match(html, /class="blueprint-ticker" data-chapter-nav/);
    assert.doesNotMatch(html, /class="spec-(?:rail|tabs|header)"/);
  }
});

test('download.html QR Code SVG remains byte-for-byte intact and is the only hashed style exception', () => {
  const downloadHtml = fs.readFileSync(path.join(REPO_ROOT, 'website', 'download.html'), 'utf8');
  const match = downloadHtml.match(/<svg class="qr-svg"[\s\S]*?<\/svg>/);
  assert.ok(match, 'QR Code SVG missing from website/download.html');
  const buf = Buffer.from(match[0], 'utf8');
  assert.equal(buf.length, 14841);
  assert.equal(
    crypto.createHash('sha256').update(buf).digest('hex'),
    'ffc4cc688dbc30bbd42e2fb3c2e6467b4f3ffbea88719dca079d14710d4a7441',
  );

  const styles = [...match[0].matchAll(/\sstyle="([^"]+)"/g)].map((attribute) => attribute[1]);
  assert.deepEqual(styles, ['--logo-ink:#102B48']);
  const hash = crypto.createHash('sha256').update(styles[0]).digest('base64');
  const nginx = fs.readFileSync(path.join(REPO_ROOT, 'deploy/cloudrun/nginx.conf'), 'utf8');
  const policies = [...nginx.matchAll(/add_header Content-Security-Policy "([^"]+)" always;/g)];
  assert.equal(policies.length, 1);
  const directives = policies[0][1].split(';').map((directive) => directive.trim());
  assert.deepEqual(directives.filter((directive) => directive.startsWith('style-src')), [
    "style-src 'self'",
    `style-src-attr 'unsafe-hashes' 'sha256-${hash}'`,
  ]);
  assert.doesNotMatch(policies[0][1], /'unsafe-inline'/);
});

test('docs Search.astro and analytics-events.js fire docs_search_open for both button clicks and Ctrl/Cmd+K without double-counting', () => {
  const searchAstro = fs.readFileSync(
    path.join(REPO_ROOT, 'docs-site', 'src', 'components', 'Search.astro'),
    'utf8',
  );
  assert.doesNotMatch(searchAstro, /stopPropagation\s*\(/);
  assert.match(searchAstro, /event\s*===\s*openingEvent/);
  assert.match(searchAstro, /new CustomEvent\('docs-search:open'/);
  assert.match(searchAstro, /openModal\(event,\s*'button'\)/);
  assert.match(searchAstro, /openModal\(undefined,\s*'shortcut'\)/);

  const analyticsJs = fs.readFileSync(
    path.join(REPO_ROOT, 'website', 'assets', 'js', 'analytics-events.js'),
    'utf8',
  );

  const listeners = new Map();
  const addListener = (type, fn) => {
    if (!listeners.has(type)) listeners.set(type, []);
    listeners.get(type).push(fn);
  };
  const emit = (type, ev) => {
    for (const fn of listeners.get(type) || []) fn(ev);
  };

  let searchReady = true;
  let modalOpen = false;
  const tracked = [];

  const mockSiteSearch = {
    getAttribute(name) {
      return name === 'data-search-ready' && searchReady ? 'true' : null;
    },
  };
  const mockOpenBtn = {
    closest(selector) {
      return selector === 'site-search button[data-open-modal]' ? mockOpenBtn : null;
    },
  };

  const mockDocument = {
    readyState: 'complete',
    documentElement: {
      getAttribute(name) {
        if (name === 'lang') return 'zh-TW';
        return null;
      },
    },
    body: {
      hasAttribute(name) {
        return name === 'data-search-modal-open' && modalOpen;
      },
    },
    querySelectorAll() {
      return [];
    },
    querySelector(selector) {
      return selector === 'site-search' ? mockSiteSearch : null;
    },
    addEventListener: addListener,
  };

  const mockWindow = {
    location: {
      pathname: '/docs/os/guides/ai-runtimes/',
      hostname: 'os.duduclaw.dudustudio.monster',
      search: '',
    },
    plausible(name, opts) {
      tracked.push({ name, props: opts?.props ? { ...opts.props } : null });
    },
  };

  vm.runInNewContext(analyticsJs, {
    window: mockWindow,
    document: mockDocument,
    URL,
    URLSearchParams,
    setTimeout,
  });

  // 1. Button click with Search.astro ready: custom event fires before click bubbles -> tracked once
  emit('docs-search:open', { detail: { trigger: 'button' } });
  emit('click', { target: mockOpenBtn });
  assert.deepEqual(tracked, [{ name: 'docs_search_open', props: { lang: 'zh-TW', trigger: 'button' } }]);

  // 2. Ctrl+K / Cmd+K opening modal with Search.astro ready -> tracked once
  tracked.length = 0;
  emit('keydown', { ctrlKey: true, metaKey: false, key: 'k' });
  emit('docs-search:open', { detail: { trigger: 'shortcut' } });
  assert.deepEqual(tracked, [{ name: 'docs_search_open', props: { lang: 'zh-TW', trigger: 'shortcut' } }]);

  // 3. Ctrl+K closing an already-open modal -> zero events
  tracked.length = 0;
  modalOpen = true;
  emit('keydown', { ctrlKey: false, metaKey: true, key: 'K' });
  assert.equal(tracked.length, 0);

  // 4. Fallback when Search.astro has not upgraded yet -> both button click and Cmd+K still track
  tracked.length = 0;
  searchReady = false;
  modalOpen = false;
  emit('click', { target: mockOpenBtn });
  emit('keydown', { ctrlKey: false, metaKey: true, key: 'k' });
  assert.deepEqual(tracked, [
    { name: 'docs_search_open', props: { lang: 'zh-TW', trigger: 'button' } },
    { name: 'docs_search_open', props: { lang: 'zh-TW', trigger: 'shortcut' } },
  ]);
});

test('analytics-events.js passes all 5 UTM keys in memory (including standalone utm_content), decorates /download.html and cross-site links, tracks /docs/* clicks without cookies/storage, and SiteLink/custom.css enforce 44px touch targets', () => {
  const analyticsJs = fs.readFileSync(
    path.join(REPO_ROOT, 'website', 'assets', 'js', 'analytics-events.js'),
    'utf8',
  );
  const analyticsCodeOnly = analyticsJs.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/[^\n]*/g, '');
  assert.doesNotMatch(analyticsCodeOnly, /document\.cookie|localStorage|sessionStorage/);

  function runScenario({ search, pathname = '/docs/', lang = 'zh-TW', links = [] }) {
    const listeners = new Map();
    const tracked = [];
    const anchors = links.map((spec) => {
      const attrs = { ...(spec.attrs || {}), href: spec.href };
      const node = {
        get href() {
          return attrs.href;
        },
        set href(v) {
          attrs.href = v;
        },
        getAttribute(name) {
          return Object.prototype.hasOwnProperty.call(attrs, name) ? attrs[name] : null;
        },
        setAttribute(name, value) {
          attrs[name] = String(value);
        },
        closest(selector) {
          if (selector === '[data-track-event]' && attrs['data-track-event']) return node;
          if (selector === 'a[href]' && attrs.href) return node;
          return null;
        },
      };
      return node;
    });

    const mockDocument = {
      readyState: 'complete',
      documentElement: {
        getAttribute(name) {
          if (name === 'lang') return lang;
          return null;
        },
      },
      body: {
        hasAttribute() {
          return false;
        },
      },
      querySelectorAll(selector) {
        return selector === 'a[href]' ? anchors : [];
      },
      querySelector() {
        return null;
      },
      addEventListener(type, fn) {
        if (!listeners.has(type)) listeners.set(type, []);
        listeners.get(type).push(fn);
      },
    };

    const mockWindow = {
      location: {
        href: `https://os.duduclaw.dudustudio.monster${pathname}${search}`,
        pathname,
        hostname: 'os.duduclaw.dudustudio.monster',
        search,
      },
      plausible(name, opts) {
        tracked.push({ name, props: opts?.props ? { ...opts.props } : null });
      },
    };

    vm.runInNewContext(analyticsJs, {
      window: mockWindow,
      document: mockDocument,
      URL,
      URLSearchParams,
      setTimeout,
    });

    const click = (anchor) => {
      for (const fn of listeners.get('click') || []) {
        fn({ target: anchor });
      }
    };

    return { anchors, tracked, click };
  }

  // 1. All 5 UTM keys propagated on /docs/ -> /download.html and cross-site links; GitHub & privacy stay clean
  const full = runScenario({
    search: '?utm_source=test&utm_medium=organic&utm_campaign=q4&utm_content=docs_probe&utm_term=yocto_os',
    links: [
      {
        href: '/download.html',
        attrs: {
          'data-placement': 'docs_header',
          'data-track-event': 'cta_primary_click',
          'data-track-props': '{"placement":"docs_header","target":"download_page","lang":"zh-TW"}',
        },
      },
      {
        href: 'https://duduclaw.dudustudio.monster/',
        attrs: {
          'data-placement': 'docs_header',
          'data-track-event': 'cross_site_nav',
          'data-track-props': '{"target_site":"duduclaw","placement":"docs_header","lang":"zh-TW"}',
        },
      },
      {
        href: 'https://github.com/zhixuli0406/DuDuClaw-OS/releases',
        attrs: {},
      },
      {
        href: '/privacy.html',
        attrs: {},
      },
    ],
  });

  assert.equal(
    full.anchors[0].href,
    '/download.html?utm_source=test&utm_medium=organic&utm_campaign=q4&utm_content=docs_probe&utm_term=yocto_os',
  );
  assert.equal(
    full.anchors[1].href,
    'https://duduclaw.dudustudio.monster/?utm_source=test&utm_medium=organic&utm_campaign=q4&utm_content=docs_probe&utm_term=yocto_os',
  );
  assert.equal(full.anchors[2].href, 'https://github.com/zhixuli0406/DuDuClaw-OS/releases');
  assert.equal(full.anchors[3].href, '/privacy.html');

  full.click(full.anchors[0]);
  full.click(full.anchors[1]);
  full.click(full.anchors[2]);
  assert.deepEqual(full.tracked, [
    { name: 'cta_primary_click', props: { placement: 'docs_header', target: 'download_page', lang: 'zh-TW' } },
    { name: 'cross_site_nav', props: { target_site: 'duduclaw', placement: 'docs_header', lang: 'zh-TW' } },
    { name: 'outbound_github', props: { placement: 'docs_content', section: 'index', lang: 'zh-TW' } },
  ]);

  // 2. Standalone utm_content is preserved on both /download.html and cross-site links (with utm_source fallback)
  const standalone = runScenario({
    search: '?utm_content=docs_probe',
    pathname: '/docs/en/guides/mcp-bridge/',
    lang: 'en',
    links: [
      { href: '/download.html', attrs: { 'data-placement': 'docs_header' } },
      { href: 'https://vettalon.dudustudio.monster/', attrs: { 'data-placement': 'docs_header' } },
    ],
  });
  assert.equal(standalone.anchors[0].href, '/download.html?utm_content=docs_probe');
  const vettalonUrl = new URL(standalone.anchors[1].href);
  assert.equal(vettalonUrl.searchParams.get('utm_content'), 'docs_probe');
  assert.equal(vettalonUrl.searchParams.get('utm_source'), 'duduclaw_os_docs');

  // 3. SiteLink.astro and docs-site custom.css enforce 44px touch targets and tracked download entry
  const siteLinkAstro = fs.readFileSync(
    path.join(REPO_ROOT, 'docs-site', 'src', 'components', 'SiteLink.astro'),
    'utf8',
  );
  assert.match(siteLinkAstro, /site-link-download/);
  assert.match(siteLinkAstro, /data-track-event="cta_primary_click"/);
  assert.match(siteLinkAstro, /min-height:\s*44px/);

  const customCss = fs.readFileSync(
    path.join(REPO_ROOT, 'docs-site', 'src', 'styles', 'custom.css'),
    'utf8',
  );
  assert.match(customCss, /--sl-menu-button-size:\s*2\.75rem/);
  assert.match(customCss, /starlight-menu-button button[\s\S]*min-width:\s*44px/);
  assert.match(customCss, /min-height:\s*44px/);

  // 4. Public /docs/*/os/security/ sanitizer removes info@ and mailto: leaks
  const sanitized = sanitizePublicSecurityDoc(
    '## Reporting\n\n### Alternative: Email\n\nSend an email to **info@dudustudio.monster** or mailto:info@dudustudio.monster.\n\n## Scope\n',
  );
  assert.doesNotMatch(sanitized, /info@|mailto:/i);
  assert.match(sanitized, /https:\/\/www\.dudustudio\.monster\/privacy\.html/);
  assert.match(sanitized, /## Scope/);
});

const WEBSITE_VALIDATOR = path.join(REPO_ROOT, 'scripts', 'tests', 'website-jsonld.py');
const EXPECTED_ORG_ID = 'https://www.dudustudio.monster/#organization';
const EXPECTED_SOFTWARE_ID = 'https://os.duduclaw.dudustudio.monster/#software';
const EXPECTED_LEGAL_NAME = '\u561f\u561f\u6578\u4f4d\u79d1\u6280\u6709\u9650\u516c\u53f8';
const EXPECTED_ADDRESS = {
  '@type': 'PostalAddress',
  streetAddress: '\u4e00\u5fc3\u4e8c\u8def42\u865f3\u6a13',
  addressLocality: '\u9ad8\u96c4\u5e02\u524d\u93ae\u5340',
  postalCode: '806002',
  addressCountry: 'TW',
};
const APPROVED_LANDING_DESCRIPTION =
  'DuDuClaw OS \u662f\u561f\u561f\u6578\u4f4d\u79d1\u6280\u958b\u767c\u7684\u4f01\u696d\u4e3b\u6b0a AI \u4f5c\u696d\u7cfb\u7d71\u8207\u5c08\u7528\u503c\u73ed\u6a5f\uff0c\u63a1\u6838\u5fc3\u9694\u96e2\u8207 A/B \u552f\u8b80\u6839\u7cfb\u7d71\u3002\u73fe\u884c\u516c\u958b\u7248\u70ba v0.6.0 (pre-GA)\uff0c\u76ee\u6a19\u789f WIC \u5df2\u65bc QEMU OVMF \u9a57\u8b49\uff1bv1.0.0 GA \u5019\u9078\u7248\u5df2\u904e\u9694\u96e2 swtpm \u9a57\u6536\uff0c\u6cd5\u52d9\u8cc7\u5b89\u6536\u6582\u4e2d\uff0c\u5f85\u5be6\u9ad4\u6a5f\u8986\u6838\u3002';

function runWebsiteValidator(flag, input) {
  return execFileSync('python3', [WEBSITE_VALIDATOR, flag], {
    input,
    encoding: 'utf8',
    stdio: ['pipe', 'pipe', 'pipe'],
    env: {
      ...process.env,
      PYTHONDONTWRITEBYTECODE: '1',
    },
  });
}

test('website landing enforces @graph legal JSON-LD, RFC 9309 robots.txt, and approved <=155 code-point descriptions', () => {
  const indexHtml = fs.readFileSync(path.join(REPO_ROOT, 'website', 'index.html'), 'utf8');
  const robotsTxt = fs.readFileSync(path.join(REPO_ROOT, 'website', 'robots.txt'), 'utf8');

  const homeSummary = JSON.parse(runWebsiteValidator('--check-home-html', indexHtml));
  assert.equal(homeSummary.jsonld_blocks, 1);

  for (const page of ['architecture.html', 'hardware.html', 'download.html', 'privacy.html']) {
    const html = fs.readFileSync(path.join(REPO_ROOT, 'website', page), 'utf8');
    const subSummary = JSON.parse(runWebsiteValidator('--check-page-html', html));
    assert.equal(subSummary.jsonld_blocks, 1);
    assert.throws(
      () => runWebsiteValidator('--check-page-html', html.replace('"taxID": "94139082",', '')),
      /Organization.taxID mismatch/,
    );
    assert.equal(findExecutableInlineScripts(html).length, 0);
  }

  runWebsiteValidator('--check-robots', robotsTxt);
  assert.equal(findExecutableInlineScripts(indexHtml).length, 0);
});

test('shared HTML5, JSON-LD 1.1, approved-copy, and RFC 9309 robots.txt validator handles positive variants and rejects regressions', () => {
  const robotsLines = [
    'User-agent: *',
    'Allow: /',
    '',
    'user-agent: chatgpt-user # mixed case + inline comment',
    '',
    '# comment between directives in same group',
    'User-agent: PERPLEXITY-USER',
    'Allow: / # root allow',
    'Disallow:',
    'User-agent: applebot-extended',
    'Allow: /',
    'Sitemap: https://os.duduclaw.dudustudio.monster/sitemap.xml',
    'sitemap: https://os.duduclaw.dudustudio.monster/docs/sitemap-index.xml',
  ];
  const validRobots = robotsLines.join('\n');
  runWebsiteValidator('--check-robots', validRobots);
  runWebsiteValidator('--check-robots', robotsLines.join('\r'));
  const mixedSeps = ['\r', '\n', '\r\n'];
  const mixedRobots = robotsLines.map((line, idx) => `${line}${mixedSeps[idx % mixedSeps.length]}`).join('');
  runWebsiteValidator('--check-robots', mixedRobots);

  assert.throws(
    () => runWebsiteValidator('--check-robots', validRobots.replace('Allow: / #', 'Allow: /docs/ #')),
    /missing exact root Allow: \//,
  );
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-robots',
        validRobots.replace('user-agent: chatgpt-user', '# user-agent: chatgpt-user'),
      ),
    /missing User-agent group for ChatGPT-User/,
  );
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-robots',
        validRobots.replace(
          'Sitemap: https://os.duduclaw.dudustudio.monster/sitemap.xml',
          '# Sitemap: https://os.duduclaw.dudustudio.monster/sitemap.xml',
        ),
      ),
    /missing active Sitemap/,
  );
  assert.throws(
    () =>
      runWebsiteValidator('--check-robots', `${validRobots}\nUser-agent: ChatGPT-User\nDisallow: /docs/\n`),
    /disallow override/,
  );

  // Extraction & length layer: &colon; as 155th code point, astral U+20000,
  // valid head text containers (title/style/script) and ignored <template> inside <head>
  const colon155Desc = `${'a'.repeat(153)}&#x20000;&colon;`;
  const extractionHtml = [
    '<!doctype html><html><head>',
    '<title>DuDuClaw OS</title>',
    '<style>body { color: #102B48; }</style>',
    '<script>window.__noop = 1;</script>',
    `<template><meta name="description" content="${APPROVED_LANDING_DESCRIPTION}"></template>`,
    `<meta content='${colon155Desc}' name='description'>`,
    `<meta content='${APPROVED_LANDING_DESCRIPTION}' property='og:description'>`,
    `<meta content='${APPROVED_LANDING_DESCRIPTION}' name='twitter:description'>`,
    '</head><body></body></html>',
  ].join('');
  const extracted = JSON.parse(runWebsiteValidator('--check-head-descriptions', extractionHtml));
  assert.equal(extracted.code_points.description, 155);
  assert.ok(extracted.values.description.endsWith(':'));

  // R4 M1: stray character 'x' or non-ASCII whitespace (&nbsp;) in <head> before <meta> exits head
  const strayCharHeadHtml = [
    '<!doctype html><html><head>',
    '<title>DuDuClaw OS</title>',
    'x',
    `<meta name='description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    `<meta property='og:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    `<meta name='twitter:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    '</head><body></body></html>',
  ].join('');
  assert.throws(
    () => runWebsiteValidator('--check-head-descriptions', strayCharHeadHtml),
    /expected exactly 1 <head> meta description, found 0/,
  );
  assert.throws(
    () => runWebsiteValidator('--check-head-descriptions', strayCharHeadHtml.replace('>x<', '>&nbsp;<')),
    /expected exactly 1 <head> meta description, found 0/,
  );

  // R4 L1: 9 leading ASCII spaces push 147-char description to 156 unstripped code points
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-head-descriptions',
        extractionHtml.replace(
          `content='${colon155Desc}'`,
          `content='${' '.repeat(9)}${APPROVED_LANDING_DESCRIPTION}'`,
        ),
      ),
    /length 156 exceeds 155/,
  );

  // Overflow at 156 code points must fail
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-head-descriptions',
        extractionHtml.replace(`content='${colon155Desc}'`, `content='${colon155Desc}x'`),
      ),
    /length 156 exceeds 155/,
  );

  // R3 M1: removing </head> and moving meta description after <body> must fail
  const bodyMetaHtml = [
    '<!doctype html><html><head>',
    '<title>DuDuClaw OS</title>',
    `<meta property='og:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    `<meta name='twitter:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    `<body><meta name='description' content='${APPROVED_LANDING_DESCRIPTION}'></body></html>`,
  ].join('');
  assert.throws(
    () => runWebsiteValidator('--check-head-descriptions', bodyMetaHtml),
    /explicit <head>\.\.\.<\/head>|expected exactly 1 <head> meta description/,
  );

  // <template> inside <head> must not satisfy missing head meta description
  const templateOnlyHtml = [
    '<!doctype html><html><head>',
    `<template><meta name='description' content='${APPROVED_LANDING_DESCRIPTION}'></template>`,
    `<meta property='og:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    `<meta name='twitter:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    '</head><body></body></html>',
  ].join('');
  assert.throws(
    () => runWebsiteValidator('--check-head-descriptions', templateOnlyHtml),
    /expected exactly 1 <head> meta description, found 0/,
  );

  // Literal <meta> inside <title> RCDATA must not count
  const titleSpoofHtml = [
    '<!doctype html><html><head>',
    `<title><meta name="description" content="${APPROVED_LANDING_DESCRIPTION}"></title>`,
    `<meta property='og:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    `<meta name='twitter:description' content='${APPROVED_LANDING_DESCRIPTION}'>`,
    '</head><body></body></html>',
  ].join('');
  assert.throws(
    () => runWebsiteValidator('--check-head-descriptions', titleSpoofHtml),
    /expected exactly 1 <head> meta description, found 0/,
  );

  // Duplicate <meta name="description"> without content must fail
  const dupNoContentHtml = extractionHtml.replace('</head>', '<meta name="description"></head>');
  assert.throws(
    () => runWebsiteValidator('--check-head-descriptions', dupNoContentHtml),
    /expected exactly 1 <head> meta description, found 2/,
  );

  // Approved-copy layer + JSON-LD 1.1 strict context and full-IRI PreOrder checks
  const validGraph = {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'Organization',
        '@id': EXPECTED_ORG_ID,
        name: 'Dudu Technology Ltd.',
        alternateName: EXPECTED_LEGAL_NAME,
        legalName: EXPECTED_LEGAL_NAME,
        taxID: '94139082',
        address: { ...EXPECTED_ADDRESS, addressRegion: '\u9ad8\u96c4\u5e02' },
        url: 'https://www.dudustudio.monster/',
      },
      {
        '@type': 'SoftwareApplication',
        '@id': EXPECTED_SOFTWARE_ID,
        name: 'DuDuClaw OS',
        description: 'Mentions PreOrder in prose without an Offer availability enum.',
        publisher: { '@id': EXPECTED_ORG_ID },
      },
    ],
  };
  const validHomeHtml = [
    '<!doctype html><html><head>',
    '<title>DuDuClaw OS</title>',
    `<meta content='${APPROVED_LANDING_DESCRIPTION}' name='description'>`,
    `<meta content='${APPROVED_LANDING_DESCRIPTION}' property='og:description'>`,
    `<meta content='${APPROVED_LANDING_DESCRIPTION}' name='twitter:description'>`,
    `<script data-slot='ld' type='application/ld+json'>${JSON.stringify(validGraph)}</script>`,
    '</head><body></body></html>',
  ].join('');
  runWebsiteValidator('--check-home-html', validHomeHtml);

  // R4 L1: single trailing ASCII space (148 code points <= 155) must fail exact approved equality
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-home-html',
        validHomeHtml.replace(
          `content='${APPROVED_LANDING_DESCRIPTION}' name='description'`,
          `content='${APPROVED_LANDING_DESCRIPTION} ' name='description'`,
        ),
      ),
    /does not match the approved landing description/,
  );

  // R3 M2: appending unapproved contradictory suffix (155 code points) must fail copy-approval layer
  const unapprovedSuffix = `${APPROVED_LANDING_DESCRIPTION}\u5be6\u6a5f\u5df2\u5168\u9762\u9a57\u8b49\u3002`;
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-home-html',
        validHomeHtml.replaceAll(APPROVED_LANDING_DESCRIPTION, unapprovedSuffix),
      ),
    /does not match the approved landing description/,
  );

  // R3 L1: top-level array @context with null, nested @context: null, and full-IRI availability PreOrder
  const arrayNullCtx = structuredClone(validGraph);
  arrayNullCtx['@context'] = ['https://schema.org', null];
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-home-html',
        validHomeHtml.replace(JSON.stringify(validGraph), JSON.stringify(arrayNullCtx)),
      ),
    /explicit Schema\.org string/,
  );

  const nestedNullCtx = structuredClone(validGraph);
  nestedNullCtx['@graph'][1]['@context'] = null;
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-home-html',
        validHomeHtml.replace(JSON.stringify(validGraph), JSON.stringify(nestedNullCtx)),
      ),
    /nested JSON-LD @context/,
  );

  const fullIriPreorder = structuredClone(validGraph);
  fullIriPreorder['@graph'][1]['https://schema.org/offers'] = {
    '@type': 'https://schema.org/Offer',
    'https://schema.org/availability': { '@id': 'https://schema.org/PreOrder' },
  };
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-home-html',
        validHomeHtml.replace(JSON.stringify(validGraph), JSON.stringify(fullIriPreorder)),
      ),
    /disallowed PreOrder offer availability enum/,
  );

  // R4 L2: JSON-LD 1.1 @set container expansion (InStock passes; PreOrder fails)
  const instockSetGraph = structuredClone(validGraph);
  instockSetGraph['@graph'][1]['https://schema.org/offers'] = {
    '@set': [
      {
        '@type': 'https://schema.org/Offer',
        'https://schema.org/availability': { '@set': [{ '@id': 'https://schema.org/InStock' }] },
      },
    ],
  };
  runWebsiteValidator(
    '--check-home-html',
    validHomeHtml.replace(JSON.stringify(validGraph), JSON.stringify(instockSetGraph)),
  );

  const preorderSetGraph = structuredClone(validGraph);
  preorderSetGraph['@graph'][1]['https://schema.org/offers'] = {
    '@set': [
      {
        '@type': 'https://schema.org/Offer',
        'https://schema.org/availability': { '@set': [{ '@id': 'https://schema.org/PreOrder' }] },
      },
    ],
  };
  assert.throws(
    () =>
      runWebsiteValidator(
        '--check-home-html',
        validHomeHtml.replace(JSON.stringify(validGraph), JSON.stringify(preorderSetGraph)),
      ),
    /disallowed PreOrder offer availability enum/,
  );
});
