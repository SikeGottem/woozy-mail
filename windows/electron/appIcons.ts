/**
 * Pure, unit-testable Electron shell helpers:
 * - Native icon asset resolution for Windows (.ico multi-size) & macOS/Linux (.png)
 * - CLI flag parsing (`--demo`, `--demo-scenario`, `--home`, `--todo-db`, `--log-level`)
 * - Strict Content-Security-Policy construction
 * - Zero-dependency 16x16 RGBA PNG badge generator for Windows taskbar `setOverlayIcon`
 */

import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import type { NativeNotificationOptions } from './ipcTypes';

export const WINDOWS_APP_USER_MODEL_ID = 'com.woozy.mail';

export interface ParsedAppArgs {
  demo: boolean;
  demoScenario?: string;
  homeDir?: string;
  todoDbPath?: string;
  logLevel?: string;
  launchedAtLogin?: boolean;
  noUpdates?: boolean;
  initialAction?: 'new-email' | 'new-event' | 'open-settings';
  mailtoUrl?: string;
}

function parseBoolFlagValue(raw: string): boolean {
  const normalized = raw.trim().toLowerCase();
  return normalized === '' || normalized === '1' || normalized === 'true' || normalized === 'yes';
}

/**
 * Parses CLI flags passed to Electron main (`process.argv`), supporting both
 * `--flag value` and `--flag=value` syntax plus `WOOZY_MAIL_DEMO=1` fallback.
 */
export function parseAppArgs(
  argv: string[],
  env: NodeJS.ProcessEnv = process.env
): ParsedAppArgs {
  const result: ParsedAppArgs = { demo: false };

  const envDemo = env.WOOZY_MAIL_DEMO;
  if (typeof envDemo === 'string' && envDemo.trim().length > 0 && parseBoolFlagValue(envDemo)) {
    result.demo = true;
  }

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--demo') {
      result.demo = true;
    } else if (arg.startsWith('--demo=')) {
      result.demo = parseBoolFlagValue(arg.slice('--demo='.length));
    } else if (arg === '--demo-scenario' && i + 1 < argv.length) {
      result.demoScenario = argv[++i];
      result.demo = true;
    } else if (arg.startsWith('--demo-scenario=')) {
      const value = arg.slice('--demo-scenario='.length);
      if (value) {
        result.demoScenario = value;
        result.demo = true;
      }
    } else if (arg === '--home' && i + 1 < argv.length) {
      result.homeDir = argv[++i];
    } else if (arg.startsWith('--home=')) {
      const value = arg.slice('--home='.length);
      if (value) result.homeDir = value;
    } else if (arg === '--todo-db' && i + 1 < argv.length) {
      result.todoDbPath = argv[++i];
    } else if (arg.startsWith('--todo-db=')) {
      const value = arg.slice('--todo-db='.length);
      if (value) result.todoDbPath = value;
    } else if (arg === '--log-level' && i + 1 < argv.length) {
      result.logLevel = argv[++i];
    } else if (arg.startsWith('--log-level=')) {
      const value = arg.slice('--log-level='.length);
      if (value) result.logLevel = value;
    } else if (arg === '--launched-at-login') {
      result.launchedAtLogin = true;
    } else if (arg === '--no-updates' || arg === '--snapshot' || arg === '--liveshot') {
      result.noUpdates = true;
    } else if (arg === '--new-email') {
      result.initialAction = 'new-email';
    } else if (arg === '--new-event') {
      result.initialAction = 'new-event';
    } else if (arg === '--open-settings') {
      result.initialAction = 'open-settings';
    } else if (/^mailto:/i.test(arg.trim()) && !result.mailtoUrl) {
      result.mailtoUrl = arg.trim();
    }
  }

  return result;
}

export type IconAssetKind = 'window' | 'tray' | 'notification';

export interface ResolveIconPathOptions {
  resourcesPath?: string;
  appRootDir: string;
  isPackaged?: boolean;
  platform?: NodeJS.Platform;
  existsSync?: (candidate: string) => boolean;
}

/**
 * Returns the prioritized file candidates for a given Electron UI icon surface.
 * - On Windows (`win32`): prefers multi-size `icon.ico` for BrowserWindow and Tray so
 *   Win32 chooses crisp DPI-appropriate 16/24/32/48/256px frames natively; prefers
 *   256px `icon.png` for Toast Notifications.
 * - On macOS / Linux: prefers `tray-icon.png` (32px) for Tray and `icon.png` (256px)
 *   for BrowserWindow and Notifications.
 */
export function getIconCandidates(
  kind: IconAssetKind,
  options: ResolveIconPathOptions
): string[] {
  const platform = options.platform ?? process.platform;
  const appRoot = options.appRootDir;
  const repoRoot = path.resolve(appRoot, '..');
  const resIconsDir = options.resourcesPath
    ? path.join(options.resourcesPath, 'icons')
    : null;
  const devResourcesDir = path.join(appRoot, 'resources');
  const masterPng = path.join(repoRoot, 'Assets', 'AppIcon-1024.png');

  const orderedFiles: string[] = [];
  if (kind === 'notification') {
    orderedFiles.push('icon.png');
  } else if (kind === 'tray') {
    if (platform === 'win32') {
      orderedFiles.push('icon.ico', 'tray-icon.png', 'icon.png');
    } else {
      orderedFiles.push('tray-icon.png', 'icon.png');
    }
  } else {
    // 'window'
    if (platform === 'win32') {
      orderedFiles.push('icon.ico', 'icon.png');
    } else {
      orderedFiles.push('icon.png');
    }
  }

  const dirs: string[] = [];
  if (options.isPackaged) {
    if (resIconsDir) dirs.push(resIconsDir);
    dirs.push(devResourcesDir);
  } else {
    dirs.push(devResourcesDir);
    if (resIconsDir) dirs.push(resIconsDir);
  }

  const candidates: string[] = [];
  for (const filename of orderedFiles) {
    for (const dir of dirs) {
      candidates.push(path.join(dir, filename));
    }
  }
  if (!options.isPackaged) {
    candidates.push(masterPng);
  }

  // Deduplicate normalized paths while preserving priority order
  const unique: string[] = [];
  const seen = new Set<string>();
  for (const c of candidates) {
    const norm = path.normalize(c);
    if (!seen.has(norm)) {
      seen.add(norm);
      unique.push(norm);
    }
  }
  return unique;
}

/**
 * Resolves the first existing icon asset path on disk for the requested surface.
 */
export function resolveIconAssetPath(
  kind: IconAssetKind,
  options: ResolveIconPathOptions
): string | null {
  const check = options.existsSync ?? fs.existsSync;
  const candidates = getIconCandidates(kind, options);
  for (const candidate of candidates) {
    try {
      if (candidate && check(candidate)) {
        return candidate;
      }
    } catch {
      // Ignore fs access errors and continue to next candidate
    }
  }
  return null;
}

/**
 * Builds the strict Content-Security-Policy header applied to Electron renderer windows.
 */
export function buildContentSecurityPolicy(devServerUrl?: string): string {
  if (devServerUrl) {
    const origin = new URL(devServerUrl).origin;
    const wsOrigin = origin.replace(/^http/, 'ws');
    return [
      `default-src 'self' ${origin}`,
      `script-src 'self' 'unsafe-inline' 'unsafe-eval' ${origin}`,
      `style-src 'self' 'unsafe-inline' ${origin}`,
      `img-src 'self' data: blob: https: ${origin}`,
      `font-src 'self' data: ${origin}`,
      `connect-src 'self' ${origin} ${wsOrigin}`,
      `frame-src 'self' ${origin}`,
      `object-src 'none'`,
      `base-uri 'self'`,
      `form-action 'none'`,
      `frame-ancestors 'none'`,
    ].join('; ');
  }

  // Production strict CSP:
  // - Zero remote scripts, zero objects, zero form submissions, zero external XHR/fetch.
  // - `img-src 'self' data: blob: https:` permits sandboxed email
  //   `<iframe sandbox="allow-popups allow-popups-to-escape-sandbox" srcDoc>`
  //   pages (zero `allow-scripts`, zero `allow-same-origin`) to enforce their own stricter
  //   `<meta http-equiv="Content-Security-Policy">` (`img-src data:` when pictures are
  //   blocked, `img-src https: data:` only after explicit "Show pictures").
  return [
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob: https:",
    "font-src 'self' data:",
    "connect-src 'self'",
    "frame-src 'self'",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'none'",
    "frame-ancestors 'none'",
  ].join('; ');
}

/**
 * Detects legacy Floating To-Do Bar "Open Woozy Mail" calls that passed through
 * `platform.notify` with `{ silent: true, action: { type: 'focus-mail' } }` so main
 * can focus `mainWindow` immediately instead of emitting a silent OS toast.
 */
export function isLegacyFocusMainNotification(
  options: NativeNotificationOptions | undefined
): boolean {
  if (!options || options.action?.type !== 'focus-mail' || options.silent !== true) {
    return false;
  }
  const body = (options.body ?? '').trim();
  return body === '' || body === 'Opening Woozy Mail';
}

// ---------------------------------------------------------------------------
// Zero-dependency 16x16 RGBA PNG generator for Windows Taskbar Overlay Badge
// ---------------------------------------------------------------------------

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i += 1) {
    let c = i;
    for (let k = 0; k < 8; k += 1) {
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[i] = c >>> 0;
  }
  return table;
})();

function crc32(buf: Buffer): number {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makePngChunk(type: string, data: Buffer): Buffer {
  const typeBuf = Buffer.from(type, 'ascii');
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(data.length, 0);
  const crcInput = Buffer.concat([typeBuf, data]);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(crcInput), 0);
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf]);
}

// Tiny 3x5 pixel bitmap font for crisp 16x16 taskbar badge digits (0-9 and '+')
const DIGIT_GLYPHS: Record<string, string[]> = {
  '0': ['111', '101', '101', '101', '111'],
  '1': ['010', '110', '010', '010', '111'],
  '2': ['111', '001', '111', '100', '111'],
  '3': ['111', '001', '111', '001', '111'],
  '4': ['101', '101', '111', '001', '001'],
  '5': ['111', '100', '111', '001', '111'],
  '6': ['111', '100', '111', '101', '111'],
  '7': ['111', '001', '001', '010', '010'],
  '8': ['111', '101', '111', '101', '111'],
  '9': ['111', '101', '111', '001', '111'],
  '+': ['000', '010', '111', '010', '000'],
};

/**
 * Renders a crisp 16x16 RGBA PNG unread badge suitable for Windows
 * `BrowserWindow.setOverlayIcon(nativeImage.createFromBuffer(...), desc)`.
 */
export function createBadgeOverlayPngBuffer(count: number): Buffer {
  const size = 16;
  const clamped = Math.max(1, Math.floor(count));
  const label = clamped > 99 ? '99+' : String(clamped);

  // RGBA pixel buffer
  const pixels = Buffer.alloc(size * size * 4, 0);
  const cx = 7.5;
  const cy = 7.5;
  const radius = 7.2;

  // Draw anti-aliased crimson badge circle with crisp subtle dark rim
  for (let y = 0; y < size; y += 1) {
    for (let x = 0; x < size; x += 1) {
      const dx = x - cx;
      const dy = y - cy;
      const dist = Math.sqrt(dx * dx + dy * dy);
      if (dist <= radius + 0.5) {
        const idx = (y * size + x) * 4;
        const alpha =
          dist <= radius - 0.5
            ? 255
            : Math.max(0, Math.min(255, Math.round((radius + 0.5 - dist) * 255)));
        const isBorder = dist >= radius - 1.25;
        pixels[idx] = isBorder ? 176 : 220; // R
        pixels[idx + 1] = isBorder ? 32 : 46; // G
        pixels[idx + 2] = isBorder ? 42 : 56; // B
        pixels[idx + 3] = alpha; // A
      }
    }
  }

  // Draw centered crisp white digits
  const glyphWidth = 3;
  const glyphHeight = 5;
  const gap = label.length >= 3 ? 1 : 2;
  const totalWidth = label.length * glyphWidth + Math.max(0, label.length - 1) * gap;
  let startX = Math.floor((size - totalWidth) / 2);
  const startY = Math.floor((size - glyphHeight) / 2);

  for (const ch of label) {
    const rows = DIGIT_GLYPHS[ch];
    if (rows) {
      for (let ry = 0; ry < glyphHeight; ry += 1) {
        const row = rows[ry];
        for (let rx = 0; rx < glyphWidth; rx += 1) {
          if (row[rx] === '1') {
            const px = startX + rx;
            const py = startY + ry;
            if (px >= 0 && px < size && py >= 0 && py < size) {
              const idx = (py * size + px) * 4;
              pixels[idx] = 255;
              pixels[idx + 1] = 255;
              pixels[idx + 2] = 255;
              pixels[idx + 3] = 255;
            }
          }
        }
      }
    }
    startX += glyphWidth + gap;
  }

  // Build PNG scanlines (filter byte 0 per row)
  const rawScanlines = Buffer.alloc(size * (1 + size * 4));
  for (let y = 0; y < size; y += 1) {
    const rowStart = y * (1 + size * 4);
    rawScanlines[rowStart] = 0;
    pixels.copy(rawScanlines, rowStart + 1, y * size * 4, (y + 1) * size * 4);
  }

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // color type RGBA
  ihdr[10] = 0; // compression
  ihdr[11] = 0; // filter
  ihdr[12] = 0; // interlace

  const idat = zlib.deflateSync(rawScanlines);
  const signature = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

  return Buffer.concat([
    signature,
    makePngChunk('IHDR', ihdr),
    makePngChunk('IDAT', idat),
    makePngChunk('IEND', Buffer.alloc(0)),
  ]);
}
