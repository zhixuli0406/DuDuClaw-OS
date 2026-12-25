import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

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
  collectPlatformPages,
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
  for (const page of ['index.html', 'download.html', 'privacy.html']) {
    fs.writeFileSync(path.join(siteDir, page), landingHtml);
  }

  const docsPage = [
    '<!doctype html><html><head>',
    `<link rel="stylesheet" href="${normBase}/_astro/common.css">`,
    '<script async src="https://plausible.io/js/pa-em1GzaJ2tKQDemmm0Ac5j.js"></script>',
    `<script src="${rootPrefix}/plausible-init.js"></script>`,
    `<script src="${normBase}/_astro/inline-abc.js"></script>`,
    '</head><body><main><h1>Docs</h1></main></body></html>',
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
    assert.throws(() => verifyApprovedPlatformSource(nonGit), /must be a clean git checkout pinned to v1\.89\.0/);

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
  });
});

test('build-site.sh omits .build-provenance.json when SKIP_DOCS=1 reuses existing dist', () => {
  const buildScript = fs.readFileSync(path.join(REPO_ROOT, 'scripts', 'build-site.sh'), 'utf8');
  assert.match(buildScript, /SKIP_DOCS:-0.*!=.*1/);
  assert.match(buildScript, /omitting \.build-provenance\.json/);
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
