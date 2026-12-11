#!/usr/bin/env node
// Synchronizes or verifies that windows/package.json and windows/package-lock.json match the canonical VERSION in Scripts/version.sh.

import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
export const REPO_ROOT = path.resolve(__dirname, '..');

const SEMVER_RE = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/;

/**
 * Reads `VERSION=` (and optional `BUILD=`) from `Scripts/version.sh`.
 */
export function readCanonicalVersion(repoRoot = REPO_ROOT) {
  const versionShPath = path.join(repoRoot, 'Scripts', 'version.sh');
  if (!fs.existsSync(versionShPath)) {
    throw new Error(`Missing canonical version file: ${path.relative(repoRoot, versionShPath)}`);
  }
  const raw = fs.readFileSync(versionShPath, 'utf8');
  const versionMatch = raw.match(/^\s*VERSION\s*=\s*["']?([^"'\r\n#]+?)["']?\s*(?:#.*)?$/m);
  if (!versionMatch) {
    throw new Error(`Could not find VERSION=... in ${path.relative(repoRoot, versionShPath)}`);
  }
  const version = versionMatch[1].trim();
  if (!SEMVER_RE.test(version)) {
    throw new Error(`Invalid SemVer VERSION="${version}" in ${path.relative(repoRoot, versionShPath)}`);
  }
  const buildMatch = raw.match(/^\s*BUILD\s*=\s*["']?(\d+)["']?\s*(?:#.*)?$/m);
  const build = buildMatch ? Number.parseInt(buildMatch[1], 10) : null;
  return { version, build, versionShPath };
}

/**
 * Writes UTF-8 text atomically using a sibling temp file + fsync + rename with brief Windows lock retry.
 */
function writeFileAtomically(targetPath, content) {
  const dir = path.dirname(targetPath);
  const base = path.basename(targetPath);
  const tmpPath = path.join(dir, `.${base}.${process.pid}.${randomBytes(4).toString('hex')}.tmp`);

  let fd = null;
  try {
    fd = fs.openSync(tmpPath, 'wx', 0o644);
    fs.writeFileSync(fd, content, 'utf8');
    fs.fsyncSync(fd);
    fs.closeSync(fd);
    fd = null;

    let lastErr = null;
    for (let attempt = 0; attempt < 6; attempt += 1) {
      try {
        fs.renameSync(tmpPath, targetPath);
        return;
      } catch (err) {
        lastErr = err;
        const code = err && typeof err === 'object' ? err.code : '';
        if ((code === 'EPERM' || code === 'EBUSY' || code === 'EACCES') && attempt < 5) {
          const until = Date.now() + 25 * (attempt + 1);
          while (Date.now() < until) {
            // Brief synchronous backoff for transient Windows AV/indexer file handles.
          }
          continue;
        }
        throw err;
      }
    }
    throw lastErr;
  } catch (err) {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch {
        // Ignore close error during cleanup.
      }
    }
    try {
      if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
    } catch {
      // Ignore unlink error during cleanup.
    }
    throw err;
  }
}

function readJsonWithStyle(filePath) {
  const raw = fs.readFileSync(filePath, 'utf8');
  const eol = raw.includes('\r\n') ? '\r\n' : '\n';
  const trailingNewline = raw.endsWith('\n');
  const data = JSON.parse(raw);
  return { raw, data, eol, trailingNewline };
}

function serializeJsonWithStyle(data, style) {
  let out = JSON.stringify(data, null, 2);
  if (style.eol === '\r\n') {
    out = out.replace(/\n/g, '\r\n');
  }
  if (style.trailingNewline) {
    out += style.eol;
  }
  return out;
}

/**
 * Inspects version lockstep across `Scripts/version.sh`, `windows/package.json`, and `windows/package-lock.json`.
 */
export function inspectVersionSync(repoRoot = REPO_ROOT) {
  const { version: canonical, build } = readCanonicalVersion(repoRoot);
  const pkgPath = path.join(repoRoot, 'windows', 'package.json');
  const lockPath = path.join(repoRoot, 'windows', 'package-lock.json');

  const mismatches = [];
  let pkgVersion = null;
  let lockRootVersion = null;
  let lockRootPackageVersion = null;

  if (!fs.existsSync(pkgPath)) {
    mismatches.push({
      file: 'windows/package.json',
      field: 'version',
      expected: canonical,
      actual: null,
      reason: 'file missing',
    });
  } else {
    const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'));
    pkgVersion = typeof pkg.version === 'string' ? pkg.version : null;
    if (pkgVersion !== canonical) {
      mismatches.push({
        file: 'windows/package.json',
        field: 'version',
        expected: canonical,
        actual: pkgVersion,
      });
    }
  }

  if (!fs.existsSync(lockPath)) {
    mismatches.push({
      file: 'windows/package-lock.json',
      field: 'version',
      expected: canonical,
      actual: null,
      reason: 'file missing',
    });
  } else {
    const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'));
    lockRootVersion = typeof lock.version === 'string' ? lock.version : null;
    if (lockRootVersion !== canonical) {
      mismatches.push({
        file: 'windows/package-lock.json',
        field: 'version',
        expected: canonical,
        actual: lockRootVersion,
      });
    }
    const rootPkg = lock.packages && typeof lock.packages === 'object' ? lock.packages[''] : null;
    lockRootPackageVersion = rootPkg && typeof rootPkg.version === 'string' ? rootPkg.version : null;
    if (lockRootPackageVersion !== canonical) {
      mismatches.push({
        file: 'windows/package-lock.json',
        field: 'packages[""].version',
        expected: canonical,
        actual: lockRootPackageVersion,
      });
    }
  }

  return {
    inSync: mismatches.length === 0,
    canonicalVersion: canonical,
    build,
    windowsPackageVersion: pkgVersion,
    windowsLockRootVersion: lockRootVersion,
    windowsLockRootPackageVersion: lockRootPackageVersion,
    mismatches,
  };
}

/**
 * Updates `windows/package.json` and `windows/package-lock.json` (`version` & `packages[""].version`) atomically.
 */
export function syncVersions(repoRoot = REPO_ROOT) {
  const { version: canonical, build } = readCanonicalVersion(repoRoot);
  const pkgPath = path.join(repoRoot, 'windows', 'package.json');
  const lockPath = path.join(repoRoot, 'windows', 'package-lock.json');

  if (!fs.existsSync(pkgPath)) {
    throw new Error('Missing windows/package.json');
  }
  if (!fs.existsSync(lockPath)) {
    throw new Error('Missing windows/package-lock.json');
  }

  const updatedFiles = [];

  const pkgDoc = readJsonWithStyle(pkgPath);
  if (pkgDoc.data.version !== canonical) {
    pkgDoc.data.version = canonical;
    writeFileAtomically(pkgPath, serializeJsonWithStyle(pkgDoc.data, pkgDoc));
    updatedFiles.push('windows/package.json');
  }

  const lockDoc = readJsonWithStyle(lockPath);
  let lockChanged = false;
  if (lockDoc.data.version !== canonical) {
    lockDoc.data.version = canonical;
    lockChanged = true;
  }
  if (!lockDoc.data.packages || typeof lockDoc.data.packages !== 'object') {
    throw new Error('windows/package-lock.json is missing a "packages" map (expected lockfileVersion 3).');
  }
  if (!lockDoc.data.packages[''] || typeof lockDoc.data.packages[''] !== 'object') {
    throw new Error('windows/package-lock.json is missing packages[""] root entry.');
  }
  if (lockDoc.data.packages[''].version !== canonical) {
    lockDoc.data.packages[''].version = canonical;
    lockChanged = true;
  }
  if (lockChanged) {
    writeFileAtomically(lockPath, serializeJsonWithStyle(lockDoc.data, lockDoc));
    updatedFiles.push('windows/package-lock.json');
  }

  return {
    canonicalVersion: canonical,
    build,
    updatedFiles,
    inSync: true,
  };
}

function printUsage() {
  console.log(`Usage: node Scripts/sync-version.mjs [--check] [--json] [--quiet]

Reads VERSION from Scripts/version.sh and syncs (or checks) windows/package.json
and windows/package-lock.json (root version + packages[""].version).

Options:
  --check   Verify lockstep without writing any files (exits 1 on drift)
  --json    Output machine-readable JSON
  --quiet   Suppress non-error output
  -h,--help Show this help text`);
}

function main() {
  const args = new Set(process.argv.slice(2));
  if (args.has('--help') || args.has('-h')) {
    printUsage();
    process.exit(0);
  }
  const checkOnly = args.has('--check');
  const asJson = args.has('--json');
  const quiet = args.has('--quiet');

  try {
    if (checkOnly) {
      const report = inspectVersionSync(REPO_ROOT);
      if (asJson) {
        console.log(JSON.stringify(report, null, 2));
      } else if (!quiet || !report.inSync) {
        if (report.inSync) {
          console.log(
            `[sync-version] OK: Scripts/version.sh, windows/package.json, and windows/package-lock.json are all at ${report.canonicalVersion}` +
              (report.build !== null ? ` (build ${report.build})` : '')
          );
        } else {
          console.error(`[sync-version] DRIFT DETECTED (canonical Scripts/version.sh = ${report.canonicalVersion}):`);
          for (const m of report.mismatches) {
            console.error(
              `  - ${m.file} (${m.field}): expected "${m.expected}", found ${m.actual === null ? 'missing' : `"${m.actual}"`}` +
                (m.reason ? ` (${m.reason})` : '')
            );
          }
          console.error('  Fix: run `node Scripts/sync-version.mjs`');
        }
      }
      process.exit(report.inSync ? 0 : 1);
    }

    const result = syncVersions(REPO_ROOT);
    if (asJson) {
      console.log(JSON.stringify(result, null, 2));
    } else if (!quiet) {
      if (result.updatedFiles.length === 0) {
        console.log(`[sync-version] Already in sync at ${result.canonicalVersion}.`);
      } else {
        console.log(
          `[sync-version] Synced ${result.updatedFiles.join(', ')} -> ${result.canonicalVersion}.`
        );
      }
    }
    process.exit(0);
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    if (asJson) {
      console.error(JSON.stringify({ ok: false, error: message }, null, 2));
    } else {
      console.error(`[sync-version] ERROR: ${message}`);
    }
    process.exit(1);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main();
}
