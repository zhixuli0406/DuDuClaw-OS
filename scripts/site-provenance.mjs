#!/usr/bin/env node
/**
 * Build and verify cryptographic bundle provenance for _site/.
 * Binds the approved platform docs commit + five section tree hashes
 * to the deterministic sorted SHA-256 digest of every file in _site/ (excluding
 * .build-provenance.json itself). Fails closed on any post-build tampering,
 * stale reused dist, private path leak, or unapproved source commit.
 */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  APPROVED_PLATFORM_COMMITS,
  APPROVED_PLATFORM_SECTION_TREES,
  PLATFORM_DOCS_VERSION,
} from '../docs-site/scripts/sync-docs.mjs';

export const PROVENANCE_FILENAME = '.build-provenance.json';
export const SOURCE_INFO_SCHEMA = 'duduclaw-os.platform-docs-source.v1';
export const PROVENANCE_SCHEMA = 'duduclaw-os.build-provenance.v2';

function collectRegularFiles(rootDir, currentDir = rootDir, acc = []) {
  for (const entry of fs.readdirSync(currentDir, { withFileTypes: true })) {
    const abs = path.join(currentDir, entry.name);
    const relPosix = path.relative(rootDir, abs).split(path.sep).join('/');
    if (relPosix === PROVENANCE_FILENAME) continue;
    const stat = fs.lstatSync(abs);
    if (stat.isSymbolicLink()) {
      throw new Error(`site-provenance: symbolic link not allowed in bundle: ${relPosix}`);
    }
    if (stat.isDirectory()) {
      collectRegularFiles(rootDir, abs, acc);
    } else if (stat.isFile()) {
      acc.push({ abs, relPosix });
    }
  }
  return acc;
}

export function computeSiteBundleDigest(siteDir) {
  const resolved = path.resolve(siteDir);
  if (!fs.existsSync(resolved) || !fs.statSync(resolved).isDirectory()) {
    throw new Error(`site-provenance: site directory not found: ${resolved}`);
  }
  const files = collectRegularFiles(resolved);
  files.sort((a, b) => (a.relPosix < b.relPosix ? -1 : a.relPosix > b.relPosix ? 1 : 0));

  const bundleHash = crypto.createHash('sha256');
  for (const { abs, relPosix } of files) {
    const fileDigest = crypto.createHash('sha256').update(fs.readFileSync(abs)).digest('hex');
    bundleHash.update(`${relPosix}\0${fileDigest}\n`, 'utf8');
  }

  return {
    fileCount: files.length,
    bundleDigest: bundleHash.digest('hex'),
  };
}

function validateApprovedSourceFields(record, label) {
  if (!record || record.verified !== true || !APPROVED_PLATFORM_COMMITS.has(record.commit)) {
    throw new Error(
      `site-provenance: ${label} is unverified or references unapproved commit (verified=${record?.verified}, commit=${record?.commit})`,
    );
  }
  for (const [section, expectedHash] of Object.entries(APPROVED_PLATFORM_SECTION_TREES)) {
    const actualHash = record.section_trees?.[section];
    if (actualHash !== expectedHash) {
      throw new Error(
        `site-provenance: ${label} section tree hash mismatch for docs/${section} (${actualHash} !== ${expectedHash})`,
      );
    }
  }
}

export function writeBuildProvenance(siteDir, sourceInfoPath) {
  const resolvedSite = path.resolve(siteDir);
  const resolvedSrc = path.resolve(sourceInfoPath);
  const srcStat = fs.lstatSync(resolvedSrc);
  if (!srcStat.isFile() || srcStat.isSymbolicLink()) {
    throw new Error(`site-provenance: source info must be a regular file: ${resolvedSrc}`);
  }
  const srcRaw = fs.readFileSync(resolvedSrc, 'utf8');
  if (/\/Users\/|\/home\//iu.test(srcRaw)) {
    throw new Error('site-provenance: source info must not contain local private paths');
  }
  const sourceInfo = JSON.parse(srcRaw);
  if (sourceInfo.schema !== SOURCE_INFO_SCHEMA) {
    throw new Error(`site-provenance: unexpected source info schema ${sourceInfo.schema}`);
  }
  validateApprovedSourceFields(sourceInfo, path.basename(resolvedSrc));

  const { fileCount, bundleDigest } = computeSiteBundleDigest(resolvedSite);
  const attestation = {
    schema: PROVENANCE_SCHEMA,
    verified: true,
    platform_release: PLATFORM_DOCS_VERSION,
    commit: sourceInfo.commit,
    section_trees: { ...sourceInfo.section_trees },
    bundle_file_count: fileCount,
    bundle_digest_sha256: bundleDigest,
  };

  const outPath = path.join(resolvedSite, PROVENANCE_FILENAME);
  fs.writeFileSync(outPath, `${JSON.stringify(attestation, null, 2)}\n`, 'utf8');
  return attestation;
}

export function verifyBuildProvenance(siteDir) {
  const resolvedSite = path.resolve(siteDir);
  const provPath = path.join(resolvedSite, PROVENANCE_FILENAME);
  let provStat;
  try {
    provStat = fs.lstatSync(provPath);
  } catch {
    throw new Error(`site-provenance: missing ${PROVENANCE_FILENAME} (build without SKIP_DOCS=1)`);
  }
  if (!provStat.isFile() || provStat.isSymbolicLink() || provStat.size === 0) {
    throw new Error(`site-provenance: invalid or empty ${PROVENANCE_FILENAME}`);
  }

  const raw = fs.readFileSync(provPath, 'utf8');
  if (/\/Users\/|\/home\//iu.test(raw)) {
    throw new Error(`site-provenance: ${PROVENANCE_FILENAME} must not contain local private paths`);
  }

  let provenance;
  try {
    provenance = JSON.parse(raw);
  } catch (err) {
    throw new Error(`site-provenance: invalid JSON in ${PROVENANCE_FILENAME}: ${err.message}`);
  }

  if (provenance.schema !== PROVENANCE_SCHEMA) {
    throw new Error(`site-provenance: unexpected provenance schema ${provenance.schema}`);
  }
  validateApprovedSourceFields(provenance, PROVENANCE_FILENAME);

  if (
    !Number.isInteger(provenance.bundle_file_count) ||
    provenance.bundle_file_count <= 0 ||
    typeof provenance.bundle_digest_sha256 !== 'string' ||
    !/^[0-9a-f]{64}$/u.test(provenance.bundle_digest_sha256)
  ) {
    throw new Error(`site-provenance: malformed bundle digest fields in ${PROVENANCE_FILENAME}`);
  }

  const actual = computeSiteBundleDigest(resolvedSite);
  if (
    actual.fileCount !== provenance.bundle_file_count ||
    actual.bundleDigest !== provenance.bundle_digest_sha256
  ) {
    throw new Error(
      `site-provenance: bundle digest mismatch (recorded ${provenance.bundle_file_count} files ${provenance.bundle_digest_sha256.slice(0, 12)}, actual ${actual.fileCount} files ${actual.bundleDigest.slice(0, 12)})`,
    );
  }

  return provenance;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const [cmd, siteDir, sourceInfoPath] = process.argv.slice(2);
  if (cmd === 'write' && siteDir && sourceInfoPath) {
    const att = writeBuildProvenance(siteDir, sourceInfoPath);
    console.log(
      `Stamped ${PROVENANCE_FILENAME}: commit=${att.commit.slice(0, 12)} files=${att.bundle_file_count} digest=${att.bundle_digest_sha256.slice(0, 16)}`,
    );
  } else if (cmd === 'verify' && siteDir) {
    const att = verifyBuildProvenance(siteDir);
    console.log(
      `Verified ${PROVENANCE_FILENAME}: commit=${att.commit.slice(0, 12)} files=${att.bundle_file_count} digest=${att.bundle_digest_sha256.slice(0, 16)}`,
    );
  } else {
    console.error('Usage: site-provenance.mjs <write <site-dir> <source-info.json> | verify <site-dir>>');
    process.exitCode = 2;
  }
}
