#!/usr/bin/env node
// Permanent Mac-to-Windows parity engine verifying version lockstep, shared Swift backend Windows portability, 20-theme parity, Bridge RPC parity + safety refusals, zero macOS UI copy leaks, and Mac->Windows UI drift mapping.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { inspectVersionSync } from './sync-version.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..');

const APPLE_ONLY_IMPORTS = [
  'Security',
  'Network',
  'AppKit',
  'SwiftUI',
  'CoreGraphics',
  'Darwin',
  'Carbon',
  'CryptoKit',
  'UniformTypeIdentifiers',
  'CoreServices',
  'FoundationModels',
];

const WINDOWS_EXCLUDING_COND_RE =
  /\b(?:os\s*\(\s*(?:macOS|iOS|tvOS|watchOS|visionOS|Linux)\s*\)|!\s*os\s*\(\s*Windows\s*\)|canImport\s*\(\s*(?:AppKit|SwiftUI|Security|Network|CoreGraphics|Darwin|Carbon|CryptoKit|UniformTypeIdentifiers|CoreServices|FoundationModels|Glibc)\s*\))/;

const WINDOWS_POSITIVE_COND_RE =
  /(?:^|[^!])\b(?:os\s*\(\s*Windows\s*\)|canImport\s*\(\s*WinSDK\s*\)|canImport\s*\(\s*CWinSecurity\s*\))/;

function toPosix(p) {
  return p.split(path.sep).join('/');
}

function walkFiles(dirPath, filterFn = () => true) {
  const results = [];
  if (!fs.existsSync(dirPath)) return results;
  const stack = [dirPath];
  while (stack.length > 0) {
    const current = stack.pop();
    const entries = fs.readdirSync(current, { withFileTypes: true });
    for (const entry of entries) {
      const full = path.join(current, entry.name);
      if (entry.isDirectory()) {
        if (entry.name === 'node_modules' || entry.name === 'dist' || entry.name === '.build') continue;
        stack.push(full);
      } else if (entry.isFile() && filterFn(full)) {
        results.push(full);
      }
    }
  }
  results.sort();
  return results;
}

function loadManifest(repoRoot) {
  const manifestPath = path.join(repoRoot, 'parity', 'manifest.json');
  if (!fs.existsSync(manifestPath)) {
    throw new Error('Missing parity/manifest.json');
  }
  return JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
}

// ---------------------------------------------------------------------------
// Swift Preprocessor & Comment/String Stripper (for Check 2)
// ---------------------------------------------------------------------------

/**
 * Strips Swift line comments, nested block comments, and string literals while preserving line count
 * and `#if` / `#elseif` / `#else` / `#endif` directives.
 */
function stripSwiftCommentsAndStrings(source) {
  const out = [];
  const n = source.length;
  let i = 0;
  let blockDepth = 0;
  let inLineComment = false;
  let inString = false;
  let inMultilineString = false;

  while (i < n) {
    const ch = source[i];
    const next = i + 1 < n ? source[i + 1] : '';
    const next2 = i + 2 < n ? source[i + 2] : '';

    if (inLineComment) {
      if (ch === '\n') {
        inLineComment = false;
        out.push('\n');
      }
      i += 1;
      continue;
    }

    if (blockDepth > 0) {
      if (ch === '/' && next === '*') {
        blockDepth += 1;
        i += 2;
        continue;
      }
      if (ch === '*' && next === '/') {
        blockDepth -= 1;
        i += 2;
        continue;
      }
      if (ch === '\n') out.push('\n');
      i += 1;
      continue;
    }

    if (inMultilineString) {
      if (ch === '\\' && next) {
        i += 2;
        continue;
      }
      if (ch === '"' && next === '"' && next2 === '"') {
        inMultilineString = false;
        out.push('""');
        i += 3;
        continue;
      }
      if (ch === '\n') out.push('\n');
      i += 1;
      continue;
    }

    if (inString) {
      if (ch === '\\' && next) {
        i += 2;
        continue;
      }
      if (ch === '"') {
        inString = false;
        out.push('"');
        i += 1;
        continue;
      }
      if (ch === '\n') {
        inString = false;
        out.push('\n');
      }
      i += 1;
      continue;
    }

    if (ch === '/' && next === '/') {
      inLineComment = true;
      i += 2;
      continue;
    }
    if (ch === '/' && next === '*') {
      blockDepth = 1;
      i += 2;
      continue;
    }
    if (ch === '"' && next === '"' && next2 === '"') {
      inMultilineString = true;
      out.push('""');
      i += 3;
      continue;
    }
    if (ch === '"') {
      inString = true;
      out.push('"');
      i += 1;
      continue;
    }

    out.push(ch);
    i += 1;
  }

  return out.join('');
}

function conditionExcludesWindows(cond) {
  if (!cond) return false;
  // If OR'd with an explicitly Windows-positive branch (`|| os(Windows)`), it does NOT exclude Windows.
  if (/\|\|/.test(cond) && WINDOWS_POSITIVE_COND_RE.test(cond)) {
    return false;
  }
  return WINDOWS_EXCLUDING_COND_RE.test(cond);
}

function conditionMatchesWindows(cond) {
  if (!cond) return false;
  // Exclude negated `!os(Windows)` from matching Windows positively.
  const strippedNeg = cond.replace(/!\s*os\s*\(\s*Windows\s*\)/g, '');
  return WINDOWS_POSITIVE_COND_RE.test(strippedNeg);
}

function isCompiledOnWindows(stack) {
  for (const frame of stack) {
    if (frame.inElse) {
      if (frame.previousConds.some((c) => conditionMatchesWindows(c))) {
        return false;
      }
    } else if (conditionExcludesWindows(frame.currentCond)) {
      return false;
    }
  }
  return true;
}

function isModuleGuarded(stack, moduleName) {
  if (!isCompiledOnWindows(stack)) return true;
  const canImportRe = new RegExp(`\\bcanImport\\s*\\(\\s*${moduleName}\\s*\\)`);
  return stack.some((frame) => !frame.inElse && canImportRe.test(frame.currentCond));
}

// ---------------------------------------------------------------------------
// Check 1: Version Lockstep
// ---------------------------------------------------------------------------

function runCheck1VersionLockstep(repoRoot) {
  const report = inspectVersionSync(repoRoot);
  return {
    id: 'version-lockstep',
    number: 1,
    name: 'Version Lockstep',
    status: report.inSync ? 'pass' : 'fail',
    summary: report.inSync
      ? `All version files locked at ${report.canonicalVersion}` +
        (report.build !== null ? ` (build ${report.build})` : '')
      : `${report.mismatches.length} version mismatch(es) against Scripts/version.sh (${report.canonicalVersion})`,
    errors: report.mismatches.map(
      (m) =>
        `${m.file} (${m.field}): expected "${m.expected}", found ${m.actual === null ? 'missing' : `"${m.actual}"`}` +
        (m.reason ? ` (${m.reason})` : '')
    ),
    warnings: [],
    details: report,
  };
}

// ---------------------------------------------------------------------------
// Check 2: Shared Swift Backend Cross-Platform Portability Linter
// ---------------------------------------------------------------------------

function runCheck2SwiftPortability(repoRoot, manifest) {
  const targets = (manifest.sharedBackendTargets || []).filter((t) => t.lintPortability);
  const errors = [];
  const warnings = [];
  let scannedFiles = 0;

  for (const target of targets) {
    const targetDir = path.join(repoRoot, target.path);
    if (!fs.existsSync(targetDir)) {
      errors.push(`Missing shared backend target directory: ${target.path}`);
      continue;
    }
    const swiftFiles = walkFiles(targetDir, (f) => f.endsWith('.swift'));
    for (const filePath of swiftFiles) {
      scannedFiles += 1;
      const rel = toPosix(path.relative(repoRoot, filePath));
      const raw = fs.readFileSync(filePath, 'utf8');
      const cleaned = stripSwiftCommentsAndStrings(raw);
      const lines = cleaned.split(/\r?\n/);

      const stack = [];
      let hasFoundationNetworkingImport = false;
      let firstURLSessionLine = null;

      for (let i = 0; i < lines.length; i += 1) {
        const lineNo = i + 1;
        const trimmed = lines[i].trim();

        const ifMatch = trimmed.match(/^#if\b(.*)$/);
        if (ifMatch) {
          stack.push({ currentCond: ifMatch[1].trim(), previousConds: [], inElse: false });
          continue;
        }
        const elseifMatch = trimmed.match(/^#elseif\b(.*)$/);
        if (elseifMatch) {
          if (stack.length > 0) {
            const top = stack[stack.length - 1];
            top.previousConds.push(top.currentCond);
            top.currentCond = elseifMatch[1].trim();
            top.inElse = false;
          }
          continue;
        }
        if (/^#else\b/.test(trimmed)) {
          if (stack.length > 0) {
            const top = stack[stack.length - 1];
            top.previousConds.push(top.currentCond);
            top.currentCond = '';
            top.inElse = true;
          }
          continue;
        }
        if (/^#endif\b/.test(trimmed)) {
          stack.pop();
          continue;
        }

        if (/^(?:@_exported\s+)?import\s+FoundationNetworking\b/.test(trimmed)) {
          hasFoundationNetworkingImport = true;
          const guardedForMac = stack.some(
            (frame) =>
              !frame.inElse &&
              /\b(?:canImport\s*\(\s*FoundationNetworking\s*\)|os\s*\(\s*Windows\s*\)|os\s*\(\s*Linux\s*\)|!\s*os\s*\(\s*macOS\s*\))/.test(
                frame.currentCond
              )
          );
          if (!guardedForMac) {
            errors.push(
              `${rel}:${lineNo}: unguarded \`import FoundationNetworking\` breaks macOS builds — wrap in \`#if canImport(FoundationNetworking)\``
            );
          }
        }

        const importMatch = trimmed.match(
          /^(?:@_exported\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_][A-Za-z0-9_]*)/
        );
        if (importMatch) {
          const mod = importMatch[1];
          if (APPLE_ONLY_IMPORTS.includes(mod) && !isModuleGuarded(stack, mod)) {
            errors.push(`${rel}:${lineNo}: unguarded Apple-only \`import ${mod}\` compiled on Windows`);
          }
        }

        const onWindows = isCompiledOnWindows(stack);
        if (onWindows) {
          if (
            firstURLSessionLine === null &&
            /\b(?:URLSession|URLRequest|HTTPURLResponse|URLProtocol)\b/.test(trimmed)
          ) {
            firstURLSessionLine = lineNo;
          }

          // Detect both single-line and multi-line `.write(... options: ... .atomic)` in Windows-compiled code.
          const windowSlice = `${trimmed} ${(lines[i + 1] || '').trim()} ${(lines[i + 2] || '').trim()}`;
          if (
            /\.write\s*\(/.test(trimmed) &&
            /options\s*:\s*(?:\[[^\]]*\.atomic[^\]]*\]|\.atomic\b)/.test(windowSlice)
          ) {
            warnings.push(
              `${rel}:${lineNo}: unguarded Data.write(..., options: .atomic) compiled on Windows — use PlatformPaths.writeAtomically / Win32 MoveFileExW`
            );
          }
        }
      }

      if (firstURLSessionLine !== null && !hasFoundationNetworkingImport) {
        errors.push(
          `${rel}:${firstURLSessionLine}: uses URLSession/URLRequest/HTTPURLResponse on Windows without \`#if canImport(FoundationNetworking) import FoundationNetworking #endif\``
        );
      }
    }
  }

  return {
    id: 'swift-portability',
    number: 2,
    name: 'Shared Swift Backend Portability',
    status: errors.length === 0 ? 'pass' : 'fail',
    summary:
      errors.length === 0
        ? `Scanned ${scannedFiles} Swift files across ${targets.length} shared backend targets — 0 portability errors` +
          (warnings.length > 0 ? ` (${warnings.length} warning(s))` : '')
        : `${errors.length} portability error(s) across ${scannedFiles} Swift files`,
    errors,
    warnings,
    details: { targetCount: targets.length, scannedFiles },
  };
}

// ---------------------------------------------------------------------------
// Check 3: 20-Theme Parity
// ---------------------------------------------------------------------------

function runCheck3ThemeParity(repoRoot, manifest) {
  const errors = [];
  const warnings = [];

  // 1. Parse macOS *Theme.swift files
  const macThemeDir = path.join(repoRoot, 'Sources', 'WoozyMail');
  const macThemeFiles = walkFiles(
    macThemeDir,
    (f) => f.endsWith('Theme.swift') && path.basename(f) !== 'Theme.swift' && path.basename(f) !== 'AppModel+Theme.swift'
  );
  const macThemeIds = new Set();
  for (const f of macThemeFiles) {
    const raw = fs.readFileSync(f, 'utf8');
    const match = raw.match(/Theme\s*\(\s*id:\s*"([^"]+)"/);
    if (match) {
      macThemeIds.add(match[1]);
    } else {
      warnings.push(`${toPosix(path.relative(repoRoot, f))}: could not extract Theme(id: "...")`);
    }
  }

  // Verify Theme.all count in Theme.swift
  const themeSwiftPath = path.join(macThemeDir, 'Theme.swift');
  let themeAllRefs = [];
  if (fs.existsSync(themeSwiftPath)) {
    const raw = fs.readFileSync(themeSwiftPath, 'utf8');
    const allMatch = raw.match(/static\s+let\s+all\s*:\s*\[Theme\]\s*=\s*\[([\s\S]*?)\]/);
    if (allMatch) {
      themeAllRefs = [...allMatch[1].matchAll(/\.([A-Za-z0-9_]+)/g)].map((m) => m[1]);
      if (themeAllRefs.length !== macThemeIds.size) {
        errors.push(
          `Sources/WoozyMail/Theme.swift: Theme.all registers ${themeAllRefs.length} themes, but found ${macThemeIds.size} *Theme.swift definitions`
        );
      }
    } else {
      errors.push('Sources/WoozyMail/Theme.swift: could not parse `static let all: [Theme]`');
    }
  } else {
    errors.push('Missing Sources/WoozyMail/Theme.swift');
  }

  // 2. Parse Windows theme definitions in windows/src/theme/themes{Core,Style,Signature}.ts
  const winThemeFiles = [
    'windows/src/theme/themesCore.ts',
    'windows/src/theme/themesStyle.ts',
    'windows/src/theme/themesSignature.ts',
  ];
  const winThemeIds = new Set();
  for (const rel of winThemeFiles) {
    const full = path.join(repoRoot, rel);
    if (!fs.existsSync(full)) {
      errors.push(`Missing Windows theme file: ${rel}`);
      continue;
    }
    const raw = fs.readFileSync(full, 'utf8');
    // Match top-level exported theme definitions (`export const xxxTheme: Theme = { id: '...', ... }`)
    for (const m of raw.matchAll(/export\s+const\s+\w+Theme\s*:\s*Theme\s*=\s*\{[\s\S]{0,200}?\bid\s*:\s*['"]([^'"]+)['"]/g)) {
      winThemeIds.add(m[1]);
    }
  }

  // Verify THEMES array in windows/src/theme/themes.ts
  const winThemesIndexPath = path.join(repoRoot, 'windows', 'src', 'theme', 'themes.ts');
  let winThemesArrayCount = 0;
  if (fs.existsSync(winThemesIndexPath)) {
    const raw = fs.readFileSync(winThemesIndexPath, 'utf8');
    const arrMatch = raw.match(/export\s+const\s+THEMES\s*:\s*readonly\s+Theme\[\]\s*=\s*\[([\s\S]*?)\]/);
    if (arrMatch) {
      const refs = [...arrMatch[1].matchAll(/\b\w+Theme\b/g)].map((m) => m[0]);
      winThemesArrayCount = refs.length;
      if (winThemesArrayCount !== winThemeIds.size) {
        errors.push(
          `windows/src/theme/themes.ts: THEMES array registers ${winThemesArrayCount} themes, but found ${winThemeIds.size} theme definitions`
        );
      }
    } else {
      errors.push('windows/src/theme/themes.ts: could not parse `export const THEMES`');
    }
  } else {
    errors.push('Missing windows/src/theme/themes.ts');
  }

  // 3. Compare macOS, Windows, and manifest sets
  const manifestThemeIds = new Set((manifest.themes || []).map((t) => t.id));

  for (const id of macThemeIds) {
    if (!winThemeIds.has(id)) {
      errors.push(`Theme "${id}" exists on macOS but is missing in windows/src/theme/`);
    }
    if (!manifestThemeIds.has(id)) {
      errors.push(`Theme "${id}" exists on macOS but is missing in parity/manifest.json`);
    }
  }
  for (const id of winThemeIds) {
    if (!macThemeIds.has(id)) {
      errors.push(`Theme "${id}" exists on Windows but is missing on macOS`);
    }
    if (!manifestThemeIds.has(id)) {
      errors.push(`Theme "${id}" exists on Windows but is missing in parity/manifest.json`);
    }
  }
  for (const id of manifestThemeIds) {
    if (!macThemeIds.has(id)) {
      errors.push(`Manifest theme "${id}" is missing on macOS`);
    }
    if (!winThemeIds.has(id)) {
      errors.push(`Manifest theme "${id}" is missing on Windows`);
    }
  }

  return {
    id: 'theme-parity',
    number: 3,
    name: '20-Theme Parity',
    status: errors.length === 0 ? 'pass' : 'fail',
    summary:
      errors.length === 0
        ? `100% parity across all ${macThemeIds.size} themes (macOS == Windows == parity/manifest.json)`
        : `Theme parity mismatch (macOS=${macThemeIds.size}, Windows=${winThemeIds.size}, manifest=${manifestThemeIds.size})`,
    errors,
    warnings,
    details: {
      macosCount: macThemeIds.size,
      windowsCount: winThemeIds.size,
      manifestCount: manifestThemeIds.size,
      themes: [...manifestThemeIds],
    },
  };
}

// ---------------------------------------------------------------------------
// Check 4: Bridge RPC Parity & Safety Refusals
// ---------------------------------------------------------------------------

function runCheck4BridgeRpcParity(repoRoot, manifest) {
  const errors = [];
  const warnings = [];

  const bridgeServerPath = path.join(repoRoot, 'Sources', 'WoozyMailBridge', 'BridgeServer.swift');
  const protocolPath = path.join(repoRoot, 'Sources', 'WoozyMailBridge', 'Protocol.swift');
  const clientPath = path.join(repoRoot, 'windows', 'src', 'bridge', 'client.ts');

  if (!fs.existsSync(bridgeServerPath)) {
    return {
      id: 'bridge-rpc-parity',
      number: 4,
      name: 'Bridge RPC Parity',
      status: 'fail',
      summary: 'Missing Sources/WoozyMailBridge/BridgeServer.swift',
      errors: ['Missing Sources/WoozyMailBridge/BridgeServer.swift'],
      warnings: [],
      details: {},
    };
  }
  if (!fs.existsSync(clientPath)) {
    return {
      id: 'bridge-rpc-parity',
      number: 4,
      name: 'Bridge RPC Parity',
      status: 'fail',
      summary: 'Missing windows/src/bridge/client.ts',
      errors: ['Missing windows/src/bridge/client.ts'],
      warnings: [],
      details: {},
    };
  }

  // 1. Parse WoozyMailBridge dispatch cases & explicitly refused safety methods
  const bridgeSrc = fs.readFileSync(bridgeServerPath, 'utf8');
  const dispatchIdx = bridgeSrc.indexOf('private func dispatch(');
  if (dispatchIdx === -1) {
    errors.push('Sources/WoozyMailBridge/BridgeServer.swift: could not locate `private func dispatch(`');
  }

  const bridgeMethods = new Set();
  const bridgeRefusedMethods = new Set();

  if (dispatchIdx !== -1) {
    const rest = bridgeSrc.slice(dispatchIdx);
    const defaultIdx = rest.indexOf('default:');
    const dispatchBody = defaultIdx !== -1 ? rest.slice(0, defaultIdx) : rest;
    const lines = dispatchBody.split(/\r?\n/);

    for (let i = 0; i < lines.length; i += 1) {
      const line = lines[i];
      const caseMatch = line.match(/^\s*case\s+(.+):(.*)$/);
      if (!caseMatch) continue;
      const names = [...caseMatch[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]);
      // Inspect this line + up to 3 lines for safetyViolation refusal
      const snippet = [caseMatch[2], lines[i + 1] || '', lines[i + 2] || '', lines[i + 3] || ''].join('\n');
      const isSafetyRefusal = /throw\s+BridgeRPCError\.safetyViolation\s*\(/.test(snippet);

      for (const name of names) {
        bridgeMethods.add(name);
        if (isSafetyRefusal) {
          bridgeRefusedMethods.add(name);
        }
      }
    }
  }

  // Verify safetyViolation error code = -32022 in Protocol.swift
  if (fs.existsSync(protocolPath)) {
    const protoSrc = fs.readFileSync(protocolPath, 'utf8');
    if (!/safetyViolation\s*=\s*-32022\b/.test(protoSrc)) {
      errors.push('Sources/WoozyMailBridge/Protocol.swift: missing `safetyViolation = -32022` constant');
    }
  } else {
    errors.push('Missing Sources/WoozyMailBridge/Protocol.swift');
  }

  // 2. Verify required safety refusals from manifest (`mail.delete`, `mail.trash`)
  const requiredRefusals = (manifest.securityInvariants?.refusedRpcMethods || []).map((r) => r.method);
  for (const method of requiredRefusals) {
    if (!bridgeRefusedMethods.has(method)) {
      errors.push(
        `Safety invariant violated: \`${method}\` is NOT explicitly refused with BridgeRPCError.safetyViolation (-32022) in WoozyMailBridge`
      );
    }
  }

  // 3. Parse every RPC method called in windows/src/bridge/client.ts
  const clientSrc = fs.readFileSync(clientPath, 'utf8');
  const clientCleaned = stripJsTsComments(clientSrc);
  const clientMethods = new Set();

  for (const m of clientCleaned.matchAll(
    /(?:\.rpc|invokePreloadRpc)(?:<[\s\S]*?>)?\s*\(\s*(?:preload\s*,\s*)?['"]([a-zA-Z0-9_.]+)['"]/g
  )) {
    clientMethods.add(m[1]);
  }

  // Check every client method is implemented in WoozyMailBridge
  const danglingClientMethods = [...clientMethods].filter((m) => !bridgeMethods.has(m)).sort();
  for (const method of danglingClientMethods) {
    errors.push(`Dangling RPC call in windows/src/bridge/client.ts: \`${method}\` is not handled by WoozyMailBridge`);
  }

  // Verify defense-in-depth client refusal of mail.delete / mail.trash
  for (const method of requiredRefusals) {
    const guardRe = new RegExp(`method\\s*===\\s*['"]${method.replace('.', '\\.')}['"]`);
    if (!guardRe.test(clientCleaned)) {
      errors.push(
        `Defense-in-depth missing in windows/src/bridge/client.ts: expected explicit refusal guard for \`${method}\``
      );
    }
    if (clientMethods.has(method)) {
      errors.push(`Safety invariant violated: windows/src/bridge/client.ts must never invoke \`${method}\``);
    }
  }

  return {
    id: 'bridge-rpc-parity',
    number: 4,
    name: 'Bridge RPC Parity & Safety Refusals',
    status: errors.length === 0 ? 'pass' : 'fail',
    summary:
      errors.length === 0
        ? `${clientMethods.size}/${clientMethods.size} client RPCs implemented in WoozyMailBridge (${bridgeMethods.size} total handlers); ${requiredRefusals.join(', ')} explicitly refused (-32022)`
        : `${errors.length} RPC parity/safety error(s) (bridge=${bridgeMethods.size}, client=${clientMethods.size})`,
    errors,
    warnings,
    details: {
      bridgeHandledCount: bridgeMethods.size,
      clientCalledCount: clientMethods.size,
      refusedMethods: [...bridgeRefusedMethods].sort(),
      danglingClientMethods,
    },
  };
}

// ---------------------------------------------------------------------------
// Check 5: Windows UI macOS-Copy Leak Check
// ---------------------------------------------------------------------------

/**
 * Strips JS/TS line comments, block comments, and JSX comments
 * while preserving line numbers so real string/JSX copy is scanned cleanly without comment false positives.
 */
function stripJsTsComments(source) {
  const out = [];
  const n = source.length;
  let i = 0;
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  let inLineComment = false;
  let inBlockComment = false;

  while (i < n) {
    const ch = source[i];
    const next = i + 1 < n ? source[i + 1] : '';

    if (inLineComment) {
      if (ch === '\n') {
        inLineComment = false;
        out.push('\n');
      }
      i += 1;
      continue;
    }

    if (inBlockComment) {
      if (ch === '*' && next === '/') {
        inBlockComment = false;
        i += 2;
        continue;
      }
      if (ch === '\n') out.push('\n');
      i += 1;
      continue;
    }

    if (inSingle) {
      out.push(ch);
      if (ch === '\\' && next) {
        out.push(next);
        i += 2;
        continue;
      }
      if (ch === "'" || ch === '\n') inSingle = false;
      i += 1;
      continue;
    }

    if (inDouble) {
      out.push(ch);
      if (ch === '\\' && next) {
        out.push(next);
        i += 2;
        continue;
      }
      if (ch === '"' || ch === '\n') inDouble = false;
      i += 1;
      continue;
    }

    if (inTemplate) {
      out.push(ch);
      if (ch === '\\' && next) {
        out.push(next);
        i += 2;
        continue;
      }
      if (ch === '`') inTemplate = false;
      i += 1;
      continue;
    }

    if (ch === '/' && next === '/') {
      inLineComment = true;
      i += 2;
      continue;
    }
    if (ch === '/' && next === '*') {
      inBlockComment = true;
      i += 2;
      continue;
    }
    if (ch === "'") {
      inSingle = true;
      out.push(ch);
      i += 1;
      continue;
    }
    if (ch === '"') {
      inDouble = true;
      out.push(ch);
      i += 1;
      continue;
    }
    if (ch === '`') {
      inTemplate = true;
      out.push(ch);
      i += 1;
      continue;
    }

    out.push(ch);
    i += 1;
  }

  return out.join('');
}

const MACOS_COPY_PATTERNS = [
  { label: '⌘ (Command symbol)', regex: /⌘/ },
  { label: '⌥ (Option symbol)', regex: /⌥/ },
  { label: 'Applications folder', regex: /Applications folder/i },
  { label: 'Keychain Access', regex: /Keychain Access/i },
  { label: 'Finder', regex: /\bFinder\b/ },
];

function runCheck5WindowsCopyLeaks(repoRoot) {
  const dirs = [
    path.join(repoRoot, 'windows', 'src', 'screens'),
    path.join(repoRoot, 'windows', 'src', 'components'),
  ];
  const files = [];
  for (const dir of dirs) {
    files.push(
      ...walkFiles(dir, (f) => {
        if (!/\.(ts|tsx)$/.test(f)) return false;
        const norm = toPosix(f);
        if (norm.includes('/__tests__/') || /\.test\.(ts|tsx)$/.test(norm)) return false;
        return true;
      })
    );
  }

  const errors = [];
  for (const filePath of files) {
    const rel = toPosix(path.relative(repoRoot, filePath));
    const raw = fs.readFileSync(filePath, 'utf8');
    const rawLines = raw.split(/\r?\n/);
    const strippedLines = stripJsTsComments(raw).split(/\r?\n/);

    for (let i = 0; i < strippedLines.length; i += 1) {
      if (rawLines[i] && rawLines[i].includes('parity-allow-macos-copy')) continue;
      const line = strippedLines[i];
      for (const pat of MACOS_COPY_PATTERNS) {
        if (pat.regex.test(line)) {
          errors.push(`${rel}:${i + 1}: stray macOS copy (${pat.label}) -> ${rawLines[i].trim()}`);
          break;
        }
      }
    }
  }

  return {
    id: 'windows-copy-leaks',
    number: 5,
    name: 'Windows UI macOS-Copy Leak Check',
    status: errors.length === 0 ? 'pass' : 'fail',
    summary:
      errors.length === 0
        ? `Scanned ${files.length} Windows UI files — 0 macOS copy leaks (⌘, ⌥, Applications folder, Keychain Access, Finder)`
        : `${errors.length} macOS copy leak(s) found in Windows UI`,
    errors,
    warnings: [],
    details: { scannedFiles: files.length },
  };
}

// ---------------------------------------------------------------------------
// Check 6: Mac->Windows UI Drift Mapper & Manifest Integrity
// ---------------------------------------------------------------------------

function collectGitDiffFiles(repoRoot, diffBase) {
  const files = new Set();
  let gitNote = null;

  // Guard against GitHub Actions all-zero SHA on initial branch push.
  const isZeroSha = /^0+$/.test(diffBase);
  if (isZeroSha) {
    return {
      files: [],
      gitNote: `Skipped git diff for initial zero-SHA base (${diffBase}).`,
    };
  }

  let diffOut = '';
  try {
    diffOut = execFileSync('git', ['diff', '--name-only', `${diffBase}...HEAD`], {
      cwd: repoRoot,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
  } catch {
    try {
      diffOut = execFileSync('git', ['diff', '--name-only', diffBase], {
        cwd: repoRoot,
        encoding: 'utf8',
        stdio: ['ignore', 'pipe', 'pipe'],
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      throw new Error(`git diff failed for --diff-base "${diffBase}": ${msg}`);
    }
  }

  for (const line of diffOut.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (trimmed) files.add(toPosix(trimmed));
  }

  // Also include local staged/unstaged changes so running locally against `main` or `HEAD` sees uncommitted edits.
  try {
    const statusOut = execFileSync('git', ['status', '--porcelain'], {
      cwd: repoRoot,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    for (const line of statusOut.split(/\r?\n/)) {
      if (line.length < 4) continue;
      let filePart = line.slice(3).trim();
      if (filePart.includes(' -> ')) {
        filePart = filePart.split(' -> ').pop().trim();
      }
      if (filePart.startsWith('"') && filePart.endsWith('"')) {
        filePart = filePart.slice(1, -1);
      }
      if (filePart) files.add(toPosix(filePart));
    }
  } catch {
    // Non-fatal if status fails in unusual CI checkout.
  }

  return { files: [...files].sort(), gitNote };
}

function collectStagedFiles(repoRoot) {
  const files = new Set();
  let diffOut = '';
  try {
    diffOut = execFileSync('git', ['diff', '--cached', '--name-only', '--diff-filter=ACMR'], {
      cwd: repoRoot,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    throw new Error(`git diff --cached failed: ${msg}`);
  }
  for (const line of diffOut.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (trimmed) files.add(toPosix(trimmed));
  }
  return { files: [...files].sort(), gitNote: null };
}

function runCheck6UiDriftMapper(repoRoot, manifest, diffBase, strictDrift, stagedOnly = false) {
  const errors = [];
  const warnings = [];

  // Always verify manifest integrity against actual repo files.
  const surfaceMap = new Map();
  for (const entry of manifest.macToWindowsSurfaces || []) {
    surfaceMap.set(entry.macos, entry);
    if (!fs.existsSync(path.join(repoRoot, entry.macos))) {
      errors.push(`parity/manifest.json references missing macOS file: ${entry.macos}`);
    }
    for (const w of entry.windows || []) {
      if (!fs.existsSync(path.join(repoRoot, w))) {
        errors.push(`parity/manifest.json references missing Windows file: ${w} (mapped from ${entry.macos})`);
      }
    }
    for (const b of entry.bridge || []) {
      if (!fs.existsSync(path.join(repoRoot, b))) {
        errors.push(`parity/manifest.json references missing Bridge file: ${b} (mapped from ${entry.macos})`);
      }
    }
  }

  const allActualMacUiFiles = [
    ...walkFiles(path.join(repoRoot, 'Sources', 'WoozyMail'), (f) => f.endsWith('.swift')),
    ...walkFiles(path.join(repoRoot, 'Sources', 'WoozyTodo'), (f) => f.endsWith('.swift')),
  ].map((f) => toPosix(path.relative(repoRoot, f)));

  const unmappedRepoFiles = allActualMacUiFiles.filter((f) => !surfaceMap.has(f));
  for (const f of unmappedRepoFiles) {
    const msg = `Unmapped macOS UI file (must be registered in parity/manifest.json with Windows counterpart): ${f}`;
    if (strictDrift) {
      errors.push(msg);
    } else {
      warnings.push(msg);
    }
  }

  const effectiveDiffLabel = stagedOnly ? 'staged' : diffBase;
  if (!effectiveDiffLabel) {
    return {
      id: 'ui-drift-mapper',
      number: 6,
      name: 'Mac->Windows UI Drift Mapper',
      status: errors.length > 0 ? 'fail' : unmappedRepoFiles.length > 0 ? 'warn' : 'pass',
      summary:
        errors.length > 0
          ? `${errors.length} parity manifest error(s) (${unmappedRepoFiles.length} unmapped macOS UI file(s))`
          : `Manifest verified (${surfaceMap.size} mapped macOS UI surfaces, ${unmappedRepoFiles.length} unmapped); pass --diff-base <git-ref> or --staged to inspect UI drift`,
      errors,
      warnings,
      details: {
        diffBase: null,
        mappedSurfaceCount: surfaceMap.size,
        unmappedRepoFiles,
        entries: [],
        sharedBackendChanged: [],
        driftCount: 0,
        syncedCount: 0,
        macosOnlyCount: 0,
      },
    };
  }

  const { files: changedFiles, gitNote } = stagedOnly
    ? collectStagedFiles(repoRoot)
    : collectGitDiffFiles(repoRoot, diffBase);
  const changedSet = new Set(changedFiles);

  const sharedPrefixes = (manifest.sharedBackendTargets || []).map((t) => `${t.path}/`);
  const sharedBackendChanged = changedFiles.filter((f) => sharedPrefixes.some((p) => f.startsWith(p)));
  const changedMacUi = changedFiles.filter(
    (f) => (f.startsWith('Sources/WoozyMail/') || f.startsWith('Sources/WoozyTodo/')) && f.endsWith('.swift')
  );

  const entries = [];
  let driftCount = 0;
  let syncedCount = 0;
  let macosOnlyCount = 0;

  for (const macFile of changedMacUi) {
    const mapping = surfaceMap.get(macFile);
    if (!mapping) {
      driftCount += 1;
      entries.push({
        macos: macFile,
        area: 'Unmapped',
        kind: 'unmapped',
        windows: [],
        updatedWindows: [],
        untouchedWindows: [],
        bridge: [],
        updatedBridge: [],
        status: 'unmapped',
        notes: 'New macOS UI file not yet listed in parity/manifest.json',
      });
      const msg = `UI drift (unmapped): ${macFile} changed — register it in parity/manifest.json and build its Windows equivalent under windows/`;
      if (strictDrift) {
        if (!errors.some((e) => e.includes(macFile))) {
          errors.push(msg);
        }
      } else {
        warnings.push(msg);
      }
      continue;
    }

    const winTargets = mapping.windows || [];
    const bridgeTargets = mapping.bridge || [];
    const updatedWindows = winTargets.filter((w) => changedSet.has(w));
    const untouchedWindows = winTargets.filter((w) => !changedSet.has(w));
    const updatedBridge = bridgeTargets.filter((b) => changedSet.has(b));

    if (mapping.kind === 'macos-only' || winTargets.length === 0) {
      macosOnlyCount += 1;
      entries.push({
        macos: macFile,
        area: mapping.area,
        kind: mapping.kind,
        windows: [],
        updatedWindows: [],
        untouchedWindows: [],
        bridge: bridgeTargets,
        updatedBridge,
        status: 'macos-only',
        notes: mapping.notes || 'macOS-only surface',
      });
      continue;
    }

    if (updatedWindows.length > 0) {
      syncedCount += 1;
      entries.push({
        macos: macFile,
        area: mapping.area,
        kind: mapping.kind,
        windows: winTargets,
        updatedWindows,
        untouchedWindows,
        bridge: bridgeTargets,
        updatedBridge,
        status: 'synced',
        notes: mapping.notes || '',
      });
    } else {
      driftCount += 1;
      entries.push({
        macos: macFile,
        area: mapping.area,
        kind: mapping.kind,
        windows: winTargets,
        updatedWindows: [],
        untouchedWindows: winTargets,
        bridge: bridgeTargets,
        updatedBridge,
        status: 'drift',
        notes: mapping.notes || '',
      });
      const msg = `Hard parity rule violation: ${macFile} changed without updating its Windows equivalent: ${winTargets.join(', ')}`;
      if (strictDrift) {
        errors.push(msg);
      } else {
        warnings.push(msg);
      }
    }
  }

  let status = 'pass';
  if (errors.length > 0) status = 'fail';
  else if (driftCount > 0) status = 'warn';

  let summary;
  if (gitNote) {
    summary = gitNote;
  } else if (changedMacUi.length === 0) {
    summary = `0 macOS UI files changed (${effectiveDiffLabel}; ${sharedBackendChanged.length} auto-shared backend file(s) changed)`;
  } else if (driftCount === 0) {
    summary = `${changedMacUi.length} macOS UI file(s) changed (${effectiveDiffLabel}): ${syncedCount} synced to Windows, ${macosOnlyCount} macOS-only, 0 drift`;
  } else {
    summary = `${changedMacUi.length} macOS UI file(s) changed (${effectiveDiffLabel}): ${driftCount} missing Windows equivalent, ${syncedCount} synced, ${macosOnlyCount} macOS-only`;
  }

  return {
    id: 'ui-drift-mapper',
    number: 6,
    name: 'Mac->Windows UI Drift Mapper',
    status,
    summary,
    errors,
    warnings,
    details: {
      diffBase: effectiveDiffLabel,
      totalChangedFiles: changedFiles.length,
      changedMacUiCount: changedMacUi.length,
      sharedBackendChanged,
      mappedSurfaceCount: surfaceMap.size,
      unmappedRepoFiles,
      driftCount,
      syncedCount,
      macosOnlyCount,
      entries,
    },
  };
}

// ---------------------------------------------------------------------------
// Output Formatters (Text, JSON, GitHub-Flavored Markdown)
// ---------------------------------------------------------------------------

function iconForStatus(status) {
  if (status === 'pass') return 'PASS';
  if (status === 'warn') return 'WARN';
  return 'FAIL';
}

function emojiForStatus(status) {
  if (status === 'pass') return '✅';
  if (status === 'warn') return '⚠️';
  return '❌';
}

function formatText(report) {
  const lines = [];
  lines.push('=== Woozy Mail Mac-to-Windows Parity Check ===');
  lines.push('');
  for (const check of report.checks) {
    lines.push(`[${iconForStatus(check.status)}] Check ${check.number}: ${check.name} — ${check.summary}`);
    for (const err of check.errors) {
      lines.push(`    ERROR: ${err}`);
    }
    for (const warn of check.warnings) {
      lines.push(`    WARN:  ${warn}`);
    }
  }

  const driftCheck = report.checks.find((c) => c.id === 'ui-drift-mapper');
  if (driftCheck && driftCheck.details.diffBase && driftCheck.details.entries.length > 0) {
    lines.push('');
    lines.push(`--- Mac->Windows UI Drift Map (diff base: ${driftCheck.details.diffBase}) ---`);
    for (const e of driftCheck.details.entries) {
      const badge =
        e.status === 'synced'
          ? 'SYNCED'
          : e.status === 'macos-only'
            ? 'MACOS-ONLY'
            : e.status === 'unmapped'
              ? 'UNMAPPED'
              : 'DRIFT';
      const targets = e.windows.length > 0 ? e.windows.join(', ') : '(macOS-only)';
      lines.push(`  [${badge}] ${e.macos} -> ${targets}`);
    }
  }

  lines.push('');
  lines.push(
    `Result: ${report.ok ? 'PASS' : 'FAIL'} (${report.passedCount}/${report.checks.length} passed, ${report.warningCount} warning(s), ${report.failedCount} failed)`
  );
  return lines.join('\n');
}

function formatMarkdown(report) {
  const lines = [];
  lines.push('## Woozy Mail — Mac-to-Windows Parity Report');
  lines.push('');
  lines.push(
    `**Overall:** ${report.ok ? '✅ PASS' : '❌ FAIL'} · ` +
      `Checks: ${report.passedCount}/${report.checks.length} clean` +
      (report.warningCount > 0 ? ` · ${report.warningCount} warning(s)` : '') +
      (report.failedCount > 0 ? ` · ${report.failedCount} failed` : '')
  );
  lines.push('');
  lines.push('| # | Check | Status | Summary |');
  lines.push('|---:|---|---|---|');
  for (const check of report.checks) {
    lines.push(
      `| ${check.number} | ${check.name} | ${emojiForStatus(check.status)} ${iconForStatus(check.status)} | ${check.summary.replace(/\|/g, '\\|')} |`
    );
  }

  const allErrors = report.checks.flatMap((c) => c.errors.map((e) => `**[Check ${c.number}: ${c.name}]** ${e}`));
  if (allErrors.length > 0) {
    lines.push('');
    lines.push('### Failures');
    for (const err of allErrors) {
      lines.push(`- ${err}`);
    }
  }

  const driftCheck = report.checks.find((c) => c.id === 'ui-drift-mapper');
  if (driftCheck && driftCheck.details.diffBase) {
    const { diffBase, entries, sharedBackendChanged, driftCount } = driftCheck.details;
    lines.push('');
    lines.push(`### Mac → Windows UI Drift Map (\`${diffBase}\`)`);
    if (sharedBackendChanged.length > 0) {
      lines.push('');
      lines.push(
        `> **Auto-synced Swift backend changes (${sharedBackendChanged.length} file(s)):** ` +
          sharedBackendChanged
            .slice(0, 12)
            .map((f) => `\`${f}\``)
            .join(', ') +
          (sharedBackendChanged.length > 12 ? `, +${sharedBackendChanged.length - 12} more` : '')
      );
    }
    if (entries.length === 0) {
      lines.push('');
      lines.push('No macOS UI files (`Sources/WoozyMail/*.swift` or `Sources/WoozyTodo/*.swift`) changed in this diff.');
    } else {
      lines.push('');
      lines.push(`Mac UI files changed without Windows updates: **${driftCount}**`);
      lines.push('');
      lines.push('| macOS File | Area | Mapped Windows Counterpart(s) | Status |');
      lines.push('|---|---|---|---|');
      for (const e of entries) {
        const winCol =
          e.windows.length > 0
            ? e.windows
                .map((w) => (e.updatedWindows.includes(w) ? `\`${w}\` ✅` : `\`${w}\``))
                .join('<br>')
            : '_macOS-only_';
        const statusCol =
          e.status === 'synced'
            ? '✅ Updated in diff'
            : e.status === 'macos-only'
              ? '➖ macOS-only'
              : e.status === 'unmapped'
                ? '⚠️ Unmapped — add to `parity/manifest.json`'
                : '⚠️ Drift — Windows counterpart untouched';
        lines.push(`| \`${e.macos}\` | ${e.area} | ${winCol} | ${statusCol} |`);
      }
    }
  }

  const nonDriftWarnings = report.checks
    .filter((c) => c.id !== 'ui-drift-mapper')
    .flatMap((c) => c.warnings.map((w) => `**[Check ${c.number}: ${c.name}]** ${w}`));
  if (nonDriftWarnings.length > 0) {
    lines.push('');
    lines.push('### Portability Warnings');
    for (const w of nonDriftWarnings) {
      lines.push(`- ${w}`);
    }
  }

  return lines.join('\n');
}

// ---------------------------------------------------------------------------
// CLI Entry Point
// ---------------------------------------------------------------------------

function parseArgs(argv) {
  const opts = {
    diffBase: null,
    stagedOnly: false,
    format: 'text',
    strictDrift: false,
    help: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') {
      opts.help = true;
    } else if (arg === '--json') {
      opts.format = 'json';
    } else if (arg === '--markdown' || arg === '--md') {
      opts.format = 'markdown';
    } else if (arg === '--strict-drift') {
      opts.strictDrift = true;
    } else if (arg === '--staged') {
      opts.stagedOnly = true;
    } else if (arg === '--diff-base') {
      const next = argv[i + 1];
      if (!next || next.startsWith('--')) {
        throw new Error('--diff-base requires a git ref argument (e.g. --diff-base origin/main)');
      }
      opts.diffBase = next;
      i += 1;
    } else if (arg.startsWith('--diff-base=')) {
      const val = arg.slice('--diff-base='.length).trim();
      if (!val) throw new Error('--diff-base= requires a non-empty git ref');
      opts.diffBase = val;
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return opts;
}

function printUsage() {
  console.log(`Usage: node Scripts/check-parity.mjs [options]

Runs all 6 Mac-to-Windows parity & cross-platform portability gates:
  1. Version Lockstep (Scripts/version.sh == windows/package.json == windows/package-lock.json)
  2. Shared Swift Backend Cross-Platform Portability Linter
  3. 20-Theme Parity (macOS vs Windows vs parity/manifest.json)
  4. Bridge RPC Parity & Safety Refusals (mail.delete / mail.trash -> -32022)
  5. Windows UI macOS-Copy Leak Check (⌘, ⌥, Applications folder, Keychain Access, Finder)
  6. Mac->Windows UI Drift Mapper (with --diff-base <git-ref> or --staged)

Options:
  --diff-base <ref>  Compare changed Mac UI files against <git-ref> using parity/manifest.json
  --staged           Inspect only git-staged changes (ideal for pre-commit hooks)
  --json             Output structured JSON
  --markdown         Output GitHub-Flavored Markdown (ideal for $GITHUB_STEP_SUMMARY & PR comments)
  --strict-drift     Fail exit code (1) if Check 6 detects un-ported or unmapped Mac UI files
  -h, --help         Show this help text`);
}

function main() {
  let opts;
  try {
    opts = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error(`[check-parity] ERROR: ${err instanceof Error ? err.message : String(err)}`);
    process.exit(2);
  }

  if (opts.help) {
    printUsage();
    process.exit(0);
  }

  try {
    const manifest = loadManifest(REPO_ROOT);
    const checks = [
      runCheck1VersionLockstep(REPO_ROOT),
      runCheck2SwiftPortability(REPO_ROOT, manifest),
      runCheck3ThemeParity(REPO_ROOT, manifest),
      runCheck4BridgeRpcParity(REPO_ROOT, manifest),
      runCheck5WindowsCopyLeaks(REPO_ROOT),
      runCheck6UiDriftMapper(REPO_ROOT, manifest, opts.diffBase, opts.strictDrift, opts.stagedOnly),
    ];

    const failedCount = checks.filter((c) => c.status === 'fail').length;
    const warningCount = checks.filter((c) => c.status === 'warn').length;
    const passedCount = checks.filter((c) => c.status === 'pass').length;
    const ok = failedCount === 0;

    const report = {
      ok,
      timestamp: new Date().toISOString(),
      diffBase: opts.diffBase,
      strictDrift: opts.strictDrift,
      passedCount,
      warningCount,
      failedCount,
      checks,
    };

    if (opts.format === 'json') {
      console.log(JSON.stringify(report, null, 2));
    } else if (opts.format === 'markdown') {
      console.log(formatMarkdown(report));
    } else {
      console.log(formatText(report));
    }

    process.exit(ok ? 0 : 1);
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    if (opts.format === 'json') {
      console.error(JSON.stringify({ ok: false, error: message }, null, 2));
    } else {
      console.error(`[check-parity] ERROR: ${message}`);
    }
    process.exit(1);
  }
}

main();
