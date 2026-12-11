/**
 * Windows-specific native capabilities for Woozy Mail:
 * - Desktop wallpaper reader via safe `execFile('reg.exe', ...)` (never shell strings)
 * - Native notifications
 * - Safe external URL opener (strictly https:, http:, mailto: only)
 * - Native file dialogs with NTFS filename sanitization & Mark-of-the-Web (Zone.Identifier ADS)
 * - Windows 11 Mica / Acrylic window material helper
 */

import { execFile } from 'node:child_process';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import type { BrowserWindow, NativeImage } from 'electron';
import type {
  DesktopWallpaperResult,
  NativeNotificationOptions,
  OpenAttachmentResult,
  PickedAttachment,
  PickedPictureResult,
  PlatformInfo,
  SaveAllAttachmentsResult,
  SaveAttachmentInput,
  SaveAttachmentOptions,
  SaveAttachmentResult,
  WindowMaterial,
} from './ipcTypes';

const execFileAsync = promisify(execFile);

const MAX_WALLPAPER_BYTES = 25 * 1024 * 1024; // 25 MiB cap
const ALLOWED_EXTERNAL_PROTOCOLS = new Set(['https:', 'http:', 'mailto:']);

const WINDOWS_RESERVED_NAMES = new Set([
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
]);

const DANGEROUS_EXTENSIONS = new Set([
  '.exe',
  '.msi',
  '.msp',
  '.mst',
  '.bat',
  '.cmd',
  '.ps1',
  '.psm1',
  '.psd1',
  '.vbs',
  '.vbe',
  '.js',
  '.jse',
  '.wsf',
  '.wsh',
  '.scr',
  '.com',
  '.pif',
  '.lnk',
  '.hta',
  '.reg',
  '.dll',
  '.cpl',
  '.msc',
  '.jar',
  '.inf',
  '.sct',
]);

const ZONE_IDENTIFIER_PAYLOAD =
  '[ZoneTransfer]\r\nZoneId=3\r\nReferrerUrl=about:internet\r\n';

/**
 * Validates an external URL against the strict protocol allow-list.
 * Only `https:`, `http:`, and `mailto:` are allowed.
 */
export function validateExternalUrl(rawUrl: string): {
  valid: boolean;
  normalizedUrl?: string;
  error?: string;
} {
  if (typeof rawUrl !== 'string') {
    return { valid: false, error: 'URL must be a string.' };
  }
  const trimmed = rawUrl.trim();
  if (!trimmed) {
    return { valid: false, error: 'URL cannot be empty.' };
  }
  // Reject ASCII control characters (CR, LF, NUL, tabs, etc.)
  if (/[\u0000-\u001F\u007F]/.test(trimmed)) {
    return { valid: false, error: 'URL contains disallowed control characters.' };
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return { valid: false, error: 'Malformed URL.' };
  }

  const protocol = parsed.protocol.toLowerCase();
  if (!ALLOWED_EXTERNAL_PROTOCOLS.has(protocol)) {
    return {
      valid: false,
      error: `Blocked disallowed URL scheme "${protocol}". Only https:, http:, and mailto: are permitted.`,
    };
  }

  if (protocol === 'http:' || protocol === 'https:') {
    if (!parsed.hostname) {
      return { valid: false, error: 'HTTP(S) URL must include a host name.' };
    }
  } else if (protocol === 'mailto:') {
    // Ensure there is at least a recipient or query body
    if (!parsed.pathname && !parsed.search) {
      return { valid: false, error: 'mailto: URL is empty.' };
    }
  }

  return { valid: true, normalizedUrl: parsed.toString() };
}

/**
 * Parses stdout from `reg.exe query "HKCU\Control Panel\Desktop" /v WallPaper`.
 * Example line:
 *     WallPaper    REG_SZ    C:\Users\Ethan Wu\Pictures\bg.jpg
 */
export function parseRegQueryWallPaperOutput(stdout: string): string | null {
  const lines = stdout.split(/\r?\n/);
  for (const rawLine of lines) {
    const match = rawLine.match(/^\s*WallPaper\s+REG_(?:EXPAND_)?SZ\s+(.+?)\s*$/i);
    if (match && match[1]) {
      const value = match[1].trim();
      if (value.length > 0) {
        return value;
      }
    }
  }
  return null;
}

/**
 * Detects image MIME type by magic bytes (handles extensionless Windows
 * TranscodedWallpaper files), with extension fallback.
 */
export function detectImageMimeType(
  bytes: Uint8Array,
  filePath?: string
): string | null {
  if (bytes.length >= 8) {
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (
      bytes[0] === 0x89 &&
      bytes[1] === 0x50 &&
      bytes[2] === 0x4e &&
      bytes[3] === 0x47 &&
      bytes[4] === 0x0d &&
      bytes[5] === 0x0a &&
      bytes[6] === 0x1a &&
      bytes[7] === 0x0a
    ) {
      return 'image/png';
    }
  }
  if (bytes.length >= 3) {
    // JPEG: FF D8 FF
    if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
      return 'image/jpeg';
    }
  }
  if (bytes.length >= 12) {
    // WebP: RIFF....WEBP
    if (
      bytes[0] === 0x52 &&
      bytes[1] === 0x49 &&
      bytes[2] === 0x46 &&
      bytes[3] === 0x46 &&
      bytes[8] === 0x57 &&
      bytes[9] === 0x45 &&
      bytes[10] === 0x42 &&
      bytes[11] === 0x50
    ) {
      return 'image/webp';
    }
  }
  if (bytes.length >= 6) {
    // GIF87a / GIF89a
    if (
      bytes[0] === 0x47 &&
      bytes[1] === 0x49 &&
      bytes[2] === 0x46 &&
      bytes[3] === 0x38 &&
      (bytes[4] === 0x37 || bytes[4] === 0x39) &&
      bytes[5] === 0x61
    ) {
      return 'image/gif';
    }
  }
  if (bytes.length >= 2) {
    // BMP: BM
    if (bytes[0] === 0x42 && bytes[1] === 0x4d) {
      return 'image/bmp';
    }
  }

  if (filePath) {
    const ext = path.extname(filePath).toLowerCase();
    switch (ext) {
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      case '.gif':
        return 'image/gif';
      case '.bmp':
        return 'image/bmp';
      default:
        return null;
    }
  }

  return null;
}

/**
 * Sanitizes an untrusted attachment filename for safe writing on Windows NTFS.
 * Strips directory components, control chars, illegal NTFS characters,
 * trailing spaces/dots (which Windows silently strips), and prefixes DOS device names.
 */
export function sanitizeNtfsFilename(rawName: string): string {
  const input = typeof rawName === 'string' ? rawName : '';
  // Extract basename across both POSIX and Windows separators
  const segments = input.split(/[\\/]+/).filter((s) => s.length > 0);
  let name = segments.length > 0 ? segments[segments.length - 1] : '';

  // Remove control characters (0x00–0x1F, 0x7F)
  name = name.replace(/[\u0000-\u001F\u007F]/g, '');

  // Replace illegal NTFS filename characters: < > : " / \ | ? *
  name = name.replace(/[<>:"/\\|?*]/g, '_');

  // Strip trailing dots and spaces (Windows silently strips them, enabling extension spoofing)
  name = name.replace(/[. ]+$/, '');

  // Trim leading whitespace
  name = name.replace(/^ +/, '');

  if (!name || name === '.' || name === '..') {
    return 'attachment';
  }

  // Guard Windows reserved DOS device names (matching stem before first '.')
  const firstDot = name.indexOf('.');
  const stemBeforeFirstDot = (firstDot >= 0 ? name.slice(0, firstDot) : name).toUpperCase();
  if (WINDOWS_RESERVED_NAMES.has(stemBeforeFirstDot)) {
    name = `_${name}`;
  }

  // Cap filename length safely below MAX_PATH while preserving extension
  const maxFilenameLength = 180;
  if (name.length > maxFilenameLength) {
    const lastDot = name.lastIndexOf('.');
    const hasExt = lastDot > 0 && name.length - lastDot <= 24;
    if (hasExt) {
      const ext = name.slice(lastDot);
      const base = name.slice(0, maxFilenameLength - ext.length).replace(/[. ]+$/, '');
      name = `${base || 'attachment'}${ext}`;
    } else {
      name = name.slice(0, maxFilenameLength).replace(/[. ]+$/, '') || 'attachment';
    }
  }

  return name;
}

/**
 * Returns true if the filename has a Windows executable or script extension.
 */
export function isDangerousExecutableExtension(filePath: string): boolean {
  const ext = path.extname(filePath).toLowerCase();
  return DANGEROUS_EXTENSIONS.has(ext);
}

/**
 * Checks whether the current OS supports Windows 11 Mica/Acrylic backdrop materials
 * (Windows 11 22H2+ is build 22621+).
 */
export function isWindows11MicaSupported(
  platform: string = process.platform,
  release: string = os.release()
): boolean {
  if (platform !== 'win32') return false;
  const parts = release.split('.').map((p) => Number.parseInt(p, 10));
  if (parts.length < 3 || Number.isNaN(parts[0]) || Number.isNaN(parts[2])) {
    return false;
  }
  return parts[0] > 10 || (parts[0] === 10 && parts[2] >= 22621);
}

/**
 * Validates whether a main-frame Electron navigation target is an allowed app page
 * (exact dev-server origin or exact local `file://` path to the expected bundled HTML file).
 */
export function isAllowedAppNavigationUrl(
  rawUrl: string,
  options: { htmlPath: string; devServerUrl?: string; platform?: string }
): boolean {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return false;
  }

  if (options.devServerUrl) {
    try {
      const devOrigin = new URL(options.devServerUrl).origin;
      if (parsed.origin === devOrigin) {
        return true;
      }
    } catch {
      // Ignore malformed devServerUrl
    }
  }

  if (parsed.protocol === 'file:' && parsed.hostname === '') {
    try {
      const targetPath = path.resolve(fileURLToPath(parsed));
      const expectedPath = path.resolve(options.htmlPath);
      const isWin = (options.platform ?? process.platform) === 'win32';
      return isWin
        ? targetPath.toLowerCase() === expectedPath.toLowerCase()
        : targetPath === expectedPath;
    } catch {
      return false;
    }
  }

  return false;
}

/**
 * Tracks attachment paths authorized in the main process (either returned by `mail.attachment`
 * or saved by the user via a native Save dialog) so renderer IPC can never touch arbitrary disk files.
 */
const approvedAttachmentPaths = new Set<string>();

function normalizePathKey(resolvedPath: string, platform: string = process.platform): string {
  const normalized = path.resolve(resolvedPath);
  return platform === 'win32' ? normalized.toLowerCase() : normalized;
}

export async function registerApprovedAttachmentPath(filePath: string): Promise<void> {
  if (!filePath || typeof filePath !== 'string') return;
  const resolved = path.resolve(filePath);
  approvedAttachmentPaths.add(normalizePathKey(resolved));
  try {
    const real = await fs.realpath(resolved);
    approvedAttachmentPaths.add(normalizePathKey(real));
  } catch {
    // Path may not exist yet or be ephemeral; keep resolved registration.
  }
}

export function clearApprovedAttachmentPaths(): void {
  approvedAttachmentPaths.clear();
}

async function isInsideBridgeAttachmentCache(resolvedPath: string): Promise<boolean> {
  let realTarget: string;
  try {
    realTarget = await fs.realpath(resolvedPath);
  } catch {
    return false;
  }
  const tmpRoots = new Set<string>([path.resolve(os.tmpdir())]);
  try {
    tmpRoots.add(await fs.realpath(os.tmpdir()));
  } catch {
    // Keep unresolved tmpdir fallback
  }
  const isWin = process.platform === 'win32';
  const targetCmp = isWin ? realTarget.toLowerCase() : realTarget;
  for (const tmpRoot of tmpRoots) {
    const cacheRoot = path.resolve(tmpRoot, 'woozy-mail-attachments');
    let realCacheRoot = cacheRoot;
    try {
      realCacheRoot = await fs.realpath(cacheRoot);
    } catch {
      // Cache directory might not exist yet
    }
    const baseCmp = isWin ? realCacheRoot.toLowerCase() : realCacheRoot;
    const prefix = baseCmp.endsWith(path.sep) ? baseCmp : `${baseCmp}${path.sep}`;
    if (targetCmp.startsWith(prefix)) {
      return true;
    }
  }
  return false;
}

/**
 * Verifies a renderer-supplied path was either explicitly authorized by the main process
 * (from `mail.attachment` or a native save dialog) or resides strictly inside the
 * bridge's `woozy-mail-attachments` temp cache (after `realpath` symlink resolution).
 */
export async function isApprovedAttachmentPath(filePath: string): Promise<boolean> {
  if (!filePath || typeof filePath !== 'string') return false;
  const resolved = path.resolve(filePath);
  if (approvedAttachmentPaths.has(normalizePathKey(resolved))) {
    try {
      const real = await fs.realpath(resolved);
      if (approvedAttachmentPaths.has(normalizePathKey(real))) {
        return true;
      }
    } catch {
      return false;
    }
  }
  try {
    const real = await fs.realpath(resolved);
    if (approvedAttachmentPaths.has(normalizePathKey(real))) {
      return true;
    }
  } catch {
    return false;
  }
  return isInsideBridgeAttachmentCache(resolved);
}

/**
 * Writes Windows Mark-of-the-Web NTFS Alternate Data Stream (`:Zone.Identifier`)
 * to a downloaded or saved email attachment (SECURITY.md quarantine parity).
 * Rejects paths already containing an NTFS ADS colon (`:`) after the drive letter.
 * On non-Windows platforms this is a no-op returning `false`.
 */
export async function applyMarkOfTheWeb(
  filePath: string,
  platform: string = process.platform
): Promise<boolean> {
  if (!filePath || typeof filePath !== 'string') {
    throw new Error('Invalid attachment path.');
  }
  const tailAfterDrive = /^[A-Za-z]:/.test(filePath) ? filePath.slice(2) : filePath;
  if (tailAfterDrive.includes(':')) {
    throw new Error('Refused NTFS alternate data stream path containing an embedded colon.');
  }
  if (platform !== 'win32') return false;
  const resolved = path.resolve(filePath);
  const resolvedTail = /^[A-Za-z]:/.test(resolved) ? resolved.slice(2) : resolved;
  if (resolvedTail.includes(':')) {
    throw new Error('Refused NTFS alternate data stream path containing an embedded colon.');
  }
  const adsPath = `${resolved}:Zone.Identifier`;
  await fs.writeFile(adsPath, ZONE_IDENTIFIER_PAYLOAD, { encoding: 'utf8' });
  return true;
}

async function readImageAsDataUrl(
  filePath: string
): Promise<{ path: string; dataUrl: string; mimeType: string } | null> {
  try {
    const stat = await fs.stat(filePath);
    if (!stat.isFile() || stat.size === 0 || stat.size > MAX_WALLPAPER_BYTES) {
      return null;
    }
    const bytes = await fs.readFile(filePath);
    const mimeType = detectImageMimeType(bytes, filePath);
    if (!mimeType) {
      return null;
    }
    const dataUrl = `data:${mimeType};base64,${bytes.toString('base64')}`;
    return { path: filePath, dataUrl, mimeType };
  } catch {
    return null;
  }
}

/**
 * Reads the current Windows desktop wallpaper using safe `execFile('reg.exe', ...)`
 * (argument array only — never a shell string), with fallback to Windows'
 * `TranscodedWallpaper` file. Returns `null` gracefully on non-Windows OSes.
 */
export async function getDesktopWallpaper(): Promise<DesktopWallpaperResult | null> {
  if (process.platform !== 'win32') {
    return null;
  }

  const candidatePaths: string[] = [];

  try {
    const { stdout } = await execFileAsync(
      'reg.exe',
      ['query', 'HKCU\\Control Panel\\Desktop', '/v', 'WallPaper'],
      {
        windowsHide: true,
        timeout: 3000,
        maxBuffer: 256 * 1024,
      }
    );
    const parsedPath = parseRegQueryWallPaperOutput(stdout);
    if (parsedPath) {
      candidatePaths.push(parsedPath);
    }
  } catch {
    // Registry key missing or unreadable — fall through to TranscodedWallpaper fallback.
  }

  const appData = process.env.APPDATA;
  if (appData) {
    candidatePaths.push(
      path.join(appData, 'Microsoft', 'Windows', 'Themes', 'TranscodedWallpaper')
    );
  }

  for (const candidate of candidatePaths) {
    const loaded = await readImageAsDataUrl(candidate);
    if (loaded) {
      return loaded;
    }
  }

  return null;
}

/**
 * Opens an external URL in the default browser strictly after protocol validation
 * (allowing ONLY `https:`, `http:`, `mailto:`).
 */
export async function openExternalSafe(
  rawUrl: string
): Promise<{ ok: boolean; error?: string }> {
  const verdict = validateExternalUrl(rawUrl);
  if (!verdict.valid || !verdict.normalizedUrl) {
    return { ok: false, error: verdict.error ?? 'Blocked unsafe URL.' };
  }

  const { shell } = await import('electron');
  try {
    await shell.openExternal(verdict.normalizedUrl);
    return { ok: true };
  } catch (err) {
    return {
      ok: false,
      error: err instanceof Error ? err.message : 'Failed to open URL.',
    };
  }
}

/**
 * Displays a native OS notification using Electron's `Notification` API.
 * Strictly honors CONTRACT.md: zero autonomous mail/task mutation buttons.
 */
export async function showNativeNotification(
  options: NativeNotificationOptions,
  onClick?: (action: NonNullable<NativeNotificationOptions['action']>) => void,
  icon?: string | NativeImage
): Promise<{ shown: boolean }> {
  const { Notification } = await import('electron');
  if (!Notification.isSupported()) {
    return { shown: false };
  }

  const title = (options.title ?? '').trim() || 'Woozy Mail';
  const body = (options.body ?? '').trim();

  const notification = new Notification({
    title,
    body,
    ...(icon ? { icon } : {}),
    ...(process.platform === 'darwin' && options.subtitle
      ? { subtitle: options.subtitle }
      : {}),
    silent: options.silent ?? false,
  });

  notification.on('click', () => {
    if (options.action && onClick) {
      onClick(options.action);
    }
  });

  notification.show();
  return { shown: true };
}

/**
 * Native file picker for attaching one or more files to an email draft.
 */
export async function pickAttachments(
  parentWindow: BrowserWindow | null
): Promise<PickedAttachment[]> {
  const { dialog } = await import('electron');
  const dialogOptions: Electron.OpenDialogOptions = {
    title: 'Attach Files',
    properties: ['openFile', 'multiSelections'],
  };
  const result = parentWindow
    ? await dialog.showOpenDialog(parentWindow, dialogOptions)
    : await dialog.showOpenDialog(dialogOptions);

  if (result.canceled || result.filePaths.length === 0) {
    return [];
  }

  const picked: PickedAttachment[] = [];
  for (const filePath of result.filePaths) {
    try {
      const stat = await fs.stat(filePath);
      if (stat.isFile()) {
        picked.push({
          path: filePath,
          name: path.basename(filePath),
          size: stat.size,
        });
      }
    } catch {
      // Skip unreadable entries gracefully
    }
  }
  return picked;
}

/**
 * Native file picker for selecting a custom Home dashboard background picture.
 */
export async function pickHomePicture(
  parentWindow: BrowserWindow | null
): Promise<PickedPictureResult | null> {
  const { dialog } = await import('electron');
  const dialogOptions: Electron.OpenDialogOptions = {
    title: 'Choose Home Picture',
    properties: ['openFile'],
    filters: [
      {
        name: 'Images',
        extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'],
      },
    ],
  };

  const result = parentWindow
    ? await dialog.showOpenDialog(parentWindow, dialogOptions)
    : await dialog.showOpenDialog(dialogOptions);

  if (result.canceled || result.filePaths.length === 0) {
    return null;
  }

  const filePath = result.filePaths[0];
  const loaded = await readImageAsDataUrl(filePath);
  if (!loaded) {
    return null;
  }
  return {
    path: loaded.path,
    name: path.basename(filePath),
    dataUrl: loaded.dataUrl,
    mimeType: loaded.mimeType,
  };
}

/**
 * Finds a unique destination path inside `dir` by appending ` (2)`, ` (3)`, etc.
 */
export async function deduplicateDestinationPath(
  dir: string,
  sanitizedFilename: string
): Promise<string> {
  const ext = path.extname(sanitizedFilename);
  const base = ext ? sanitizedFilename.slice(0, -ext.length) : sanitizedFilename;

  for (let i = 1; i <= 999; i += 1) {
    const candidateName = i === 1 ? sanitizedFilename : `${base} (${i})${ext}`;
    const candidatePath = path.join(dir, candidateName);
    try {
      await fs.access(candidatePath);
      // Exists — keep trying
    } catch {
      return candidatePath;
    }
  }
  return path.join(dir, `${base}-${Date.now()}${ext}`);
}

/**
 * Saves a single email attachment via native Save dialog, applying NTFS filename
 * sanitization and Mark-of-the-Web (`Zone.Identifier` ADS) on Windows.
 */
export async function saveAttachment(
  parentWindow: BrowserWindow | null,
  options: SaveAttachmentOptions
): Promise<SaveAttachmentResult> {
  const { app, dialog } = await import('electron');
  const safeName = sanitizeNtfsFilename(options.defaultName);

  if (!(await isApprovedAttachmentPath(options.sourcePath))) {
    return {
      ok: false,
      error: 'Blocked save request for a path outside downloaded email attachments.',
    };
  }

  let realSourcePath: string;
  try {
    realSourcePath = await fs.realpath(path.resolve(options.sourcePath));
    const srcStat = await fs.stat(realSourcePath);
    if (!srcStat.isFile()) {
      return { ok: false, error: 'Source attachment file does not exist.' };
    }
  } catch {
    return { ok: false, error: 'Source attachment file could not be read.' };
  }

  const defaultPath = path.join(app.getPath('downloads'), safeName);
  const dialogOptions: Electron.SaveDialogOptions = {
    title: 'Save Attachment',
    defaultPath,
  };
  const result = parentWindow
    ? await dialog.showSaveDialog(parentWindow, dialogOptions)
    : await dialog.showSaveDialog(dialogOptions);

  if (result.canceled || !result.filePath) {
    return { ok: false, cancelled: true };
  }

  try {
    await fs.copyFile(realSourcePath, result.filePath);
    let quarantined = false;
    try {
      quarantined = await applyMarkOfTheWeb(result.filePath);
    } catch {
      // Non-NTFS volume (e.g. FAT32/exFAT USB drive) does not support ADS; file still saved.
      quarantined = false;
    }
    await registerApprovedAttachmentPath(result.filePath);
    return { ok: true, savedPath: result.filePath, quarantined };
  } catch (err) {
    return {
      ok: false,
      error: err instanceof Error ? err.message : 'Failed to save attachment.',
    };
  }
}

/**
 * Saves multiple attachments into a user-chosen folder with NTFS sanitization,
 * collision suffixes, and Mark-of-the-Web quarantine on Windows.
 */
export async function saveAllAttachments(
  parentWindow: BrowserWindow | null,
  files: SaveAttachmentInput[]
): Promise<SaveAllAttachmentsResult> {
  const { app, dialog } = await import('electron');
  if (!Array.isArray(files) || files.length === 0) {
    return { ok: false, savedPaths: [], error: 'No attachments to save.' };
  }

  const verifiedFiles: Array<{ defaultName: string; realSourcePath: string }> = [];
  for (const file of files) {
    if (!(await isApprovedAttachmentPath(file.sourcePath))) {
      return {
        ok: false,
        savedPaths: [],
        error: 'Blocked save request for a path outside downloaded email attachments.',
      };
    }
    try {
      const realSourcePath = await fs.realpath(path.resolve(file.sourcePath));
      const stat = await fs.stat(realSourcePath);
      if (!stat.isFile()) {
        return { ok: false, savedPaths: [], error: 'Source attachment file does not exist.' };
      }
      verifiedFiles.push({ defaultName: file.defaultName, realSourcePath });
    } catch {
      return { ok: false, savedPaths: [], error: 'Source attachment file could not be read.' };
    }
  }

  const dialogOptions: Electron.OpenDialogOptions = {
    title: 'Save All Attachments',
    defaultPath: app.getPath('downloads'),
    properties: ['openDirectory', 'createDirectory'],
  };
  const result = parentWindow
    ? await dialog.showOpenDialog(parentWindow, dialogOptions)
    : await dialog.showOpenDialog(dialogOptions);

  if (result.canceled || result.filePaths.length === 0) {
    return { ok: false, cancelled: true, savedPaths: [] };
  }

  const folderPath = result.filePaths[0];
  const savedPaths: string[] = [];

  try {
    for (const file of verifiedFiles) {
      const safeName = sanitizeNtfsFilename(file.defaultName);
      const destPath = await deduplicateDestinationPath(folderPath, safeName);
      await fs.copyFile(file.realSourcePath, destPath);
      try {
        await applyMarkOfTheWeb(destPath);
      } catch {
        // Non-NTFS volume fallback
      }
      await registerApprovedAttachmentPath(destPath);
      savedPaths.push(destPath);
    }
    return { ok: true, folderPath, savedPaths };
  } catch (err) {
    return {
      ok: false,
      folderPath,
      savedPaths,
      error: err instanceof Error ? err.message : 'Failed to save attachments.',
    };
  }
}

/**
 * Reveals an approved attachment or saved file in Windows Explorer (or macOS Finder).
 */
export async function revealInFolder(
  filePath: string
): Promise<{ ok: boolean; error?: string }> {
  if (!filePath || typeof filePath !== 'string') {
    return { ok: false, error: 'Invalid file path.' };
  }
  if (!(await isApprovedAttachmentPath(filePath))) {
    return {
      ok: false,
      error: 'Blocked reveal request for a path outside downloaded email attachments.',
    };
  }
  const resolved = path.resolve(filePath);
  try {
    await fs.access(resolved);
  } catch {
    return { ok: false, error: 'File does not exist.' };
  }
  const { shell } = await import('electron');
  shell.showItemInFolder(resolved);
  return { ok: true };
}

/**
 * Opens a downloaded attachment safely with the default app:
 * - Enforces main-process containment (path must be an approved downloaded/saved email attachment).
 * - Always blocks executable/script extensions from renderer IPC (no renderer-controlled override);
 *   users must inspect/launch such files via Reveal in Explorer.
 * - Applies Mark-of-the-Web (`Zone.Identifier` ADS) on Windows before launching.
 */
export async function openAttachmentSafe(
  filePath: string
): Promise<OpenAttachmentResult> {
  if (!filePath || typeof filePath !== 'string') {
    return { ok: false, error: 'Invalid file path.' };
  }
  if (!(await isApprovedAttachmentPath(filePath))) {
    return {
      ok: false,
      error: 'Blocked open request for a path outside downloaded email attachments.',
    };
  }

  let resolved: string;
  try {
    resolved = await fs.realpath(path.resolve(filePath));
    const stat = await fs.stat(resolved);
    if (!stat.isFile()) {
      return { ok: false, error: 'Attachment file was not found.' };
    }
  } catch {
    return { ok: false, error: 'Attachment file could not be accessed.' };
  }

  if (isDangerousExecutableExtension(resolved)) {
    return {
      ok: false,
      blockedExecutable: true,
      error:
        'Opening executable or script email attachments is blocked for your safety. Use Reveal in Explorer if you trust this file.',
    };
  }

  // Ensure Mark-of-the-Web is set on Windows before opening (fail closed on NTFS write error)
  if (process.platform === 'win32') {
    try {
      await applyMarkOfTheWeb(resolved);
    } catch {
      return {
        ok: false,
        error:
          'Could not mark attachment with Windows Zone.Identifier quarantine; reveal in Explorer instead.',
      };
    }
  }

  const { shell } = await import('electron');
  const openError = await shell.openPath(resolved);
  if (openError) {
    return { ok: false, error: openError };
  }
  return { ok: true };
}

/**
 * Applies Windows 11 Mica / Acrylic / Tabbed background material cleanly,
 * falling back silently on Windows 10 and non-Windows platforms.
 */
export function applyWindowMaterial(
  win: BrowserWindow | null,
  material: WindowMaterial
): { applied: boolean; material: WindowMaterial } {
  if (!win || win.isDestroyed()) {
    return { applied: false, material: 'none' };
  }
  if (!isWindows11MicaSupported()) {
    return { applied: false, material: 'none' };
  }
  if (typeof win.setBackgroundMaterial !== 'function') {
    return { applied: false, material: 'none' };
  }
  try {
    win.setBackgroundMaterial(material);
    return { applied: true, material };
  } catch {
    return { applied: false, material: 'none' };
  }
}

/**
 * Collects sanitized platform/environment metadata for the renderer.
 */
export async function getPlatformInfo(isDemoFlag: boolean): Promise<PlatformInfo> {
  const { app } = await import('electron');
  return {
    platform: process.platform,
    arch: process.arch,
    osRelease: os.release(),
    electronVersion: process.versions.electron ?? '',
    appVersion: app.getVersion(),
    isPackaged: app.isPackaged,
    isDemoFlag,
    supportsMica: isWindows11MicaSupported(),
  };
}
