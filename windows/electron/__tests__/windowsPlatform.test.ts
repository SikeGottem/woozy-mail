// @vitest-environment node
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  applyMarkOfTheWeb,
  buildLoginItemOptions,
  clampWindowBoundsToDisplays,
  clearApprovedAttachmentPaths,
  deduplicateDestinationPath,
  detectImageMimeType,
  extractMailtoFromArgv,
  getDesktopWallpaper,
  isAllowedAppNavigationUrl,
  isDangerousExecutableExtension,
  isLoopbackHostname,
  isWindows11MicaSupported,
  openAttachmentSafe,
  parseMailtoUrl,
  parseRegQueryWallPaperOutput,
  registerApprovedAttachmentPath,
  resolveTodoBarShortcutFallback,
  revealInFolder,
  sanitizeNtfsFilename,
  validateExternalUrl,
  validateStrictHttpsUrl,
} from '../windowsPlatform';
import type { TodoBarState } from '../ipcTypes';

describe('validateExternalUrl & validateStrictHttpsUrl (strict HTTPS / loopback / mailto allow-list)', () => {
  it('allows https, loopback http (127.0.0.1 / localhost / [::1]), and mailto URLs', () => {
    expect(validateExternalUrl('https://woozy.app/docs?a=1#top')).toEqual({
      valid: true,
      normalizedUrl: 'https://woozy.app/docs?a=1#top',
    });
    expect(validateExternalUrl('http://127.0.0.1:11434/v1')).toEqual({
      valid: true,
      normalizedUrl: 'http://127.0.0.1:11434/v1',
    });
    expect(validateExternalUrl('http://localhost:1234/v1')).toEqual({
      valid: true,
      normalizedUrl: 'http://localhost:1234/v1',
    });
    expect(validateExternalUrl('http://[::1]:8787/health')).toEqual({
      valid: true,
      normalizedUrl: 'http://[::1]:8787/health',
    });
    expect(validateExternalUrl('mailto:sam@partner.io?subject=Hello')).toEqual({
      valid: true,
      normalizedUrl: 'mailto:sam@partner.io?subject=Hello',
    });
    expect(isLoopbackHostname('127.0.0.1')).toBe(true);
    expect(isLoopbackHostname('127.0.0.1.evil.com')).toBe(false);
  });

  it('rejects insecure remote http: and dangerous schemes (file, javascript, cmd, data, vbscript, ms-msdt)', () => {
    const blocked = [
      'http://example.com/path',
      'http://127.0.0.1.evil.com/phish',
      'http://169.254.169.254/latest/meta-data/',
      'file:///C:/Windows/System32/calc.exe',
      'javascript:alert(1)',
      'JAVASCRIPT:void(0)',
      'data:text/html,<script>alert(1)</script>',
      'vbscript:msgbox(1)',
      'cmd:calc.exe',
      'ms-msdt:/id PCWDiagnostic',
      'search-ms:query=passwords',
      'ftp://example.com/file.zip',
      '',
      '   ',
      'https://example.com/\r\nInjected',
      'not-a-url',
    ];
    for (const url of blocked) {
      const res = validateExternalUrl(url);
      expect(res.valid, `expected "${url}" to be rejected`).toBe(false);
    }
  });

  it('enforces strict https-only and optional host allowlist in validateStrictHttpsUrl', () => {
    expect(
      validateStrictHttpsUrl('https://accounts.google.com/o/oauth2/v2/auth', ['accounts.google.com']).valid
    ).toBe(true);
    expect(
      validateStrictHttpsUrl('https://evil.example/o/oauth2/v2/auth', ['accounts.google.com']).valid
    ).toBe(false);
    expect(validateStrictHttpsUrl('http://127.0.0.1:8080/callback').valid).toBe(false);
    expect(validateStrictHttpsUrl('mailto:alex@example.com').valid).toBe(false);
  });
});

describe('mailto: protocol handler, multi-monitor bounds clamping, login-item & Alt+Space fallback', () => {
  it('parses RFC 6068 mailto: URIs safely, preserving + tags and stripping header injections', () => {
    const parsed = parseMailtoUrl(
      'mailto:alex+work@example.com,sam@studio.io?cc=cc1@studio.io&bcc=bcc1@studio.io&subject=Q4%20Review&body=Hello%20team%0Aline%202'
    );
    expect(parsed).toEqual({
      to: ['alex+work@example.com', 'sam@studio.io'],
      cc: ['cc1@studio.io'],
      bcc: ['bcc1@studio.io'],
      subject: 'Q4 Review',
      body: 'Hello team\nline 2',
      rawUrl:
        'mailto:alex+work@example.com,sam@studio.io?cc=cc1@studio.io&bcc=bcc1@studio.io&subject=Q4%20Review&body=Hello%20team%0Aline%202',
    });

    // Rejects CRLF injection and non-mailto schemes
    expect(parseMailtoUrl('mailto:bad@example.com\r\nBcc:evil@example.com')).toBeNull();
    expect(parseMailtoUrl('https://example.com')).toBeNull();
    expect(extractMailtoFromArgv(['WoozyMail.exe', '--flag', 'mailto:hi@woozy.app'])).toBe(
      'mailto:hi@woozy.app'
    );
  });

  it('clamps multi-monitor window bounds to visible display work areas after monitor unplug / DPI changes', () => {
    const primary = { workArea: { x: 0, y: 0, width: 1366, height: 728 } };
    const secondary = { workArea: { x: 1366, y: 0, width: 2560, height: 1400 } };

    // Restores onto secondary monitor cleanly when still attached
    const onSecondary = clampWindowBoundsToDisplays(
      { x: 1500, y: 80, width: 1360, height: 860 },
      [primary, secondary],
      { minWidth: 680, minHeight: 520, primaryDisplay: primary }
    );
    expect(onSecondary).toEqual({ x: 1500, y: 80, width: 1360, height: 860 });

    // When secondary monitor is unplugged, recenters & clamps oversized 4K bounds to laptop primary workArea
    const afterUnplug = clampWindowBoundsToDisplays(
      { x: 2000, y: 120, width: 1800, height: 1100 },
      [primary],
      { minWidth: 680, minHeight: 520, primaryDisplay: primary }
    );
    expect(afterUnplug.width).toBe(1366);
    expect(afterUnplug.height).toBe(728);
    expect(afterUnplug.x).toBe(0);
    expect(afterUnplug.y).toBe(0);
  });

  it('builds consistent Windows packaged login-item options to prevent Settings toggle snap-back', () => {
    expect(
      buildLoginItemOptions(true, {
        platform: 'win32',
        isPackaged: true,
        execPath: 'C:\\Users\\ethan\\AppData\\Local\\Programs\\Woozy Mail\\Woozy Mail.exe',
      })
    ).toEqual({
      openAtLogin: true,
      path: 'C:\\Users\\ethan\\AppData\\Local\\Programs\\Woozy Mail\\Woozy Mail.exe',
      args: ['--launched-at-login'],
    });
    expect(buildLoginItemOptions(true, { platform: 'darwin', isPackaged: true })).toEqual({
      openAtLogin: true,
    });
  });

  it('automatically falls back from Alt+Space conflicts to Ctrl+Alt+Space on Windows', async () => {
    const tried: string[] = [];
    const conflictedState: TodoBarState = {
      visible: true,
      expanded: false,
      anchor: 'top-center',
      shortcut: 'Alt+Space',
      shortcutRegistered: false,
      shortcutConflict: true,
      bounds: { x: 0, y: 0, width: 320, height: 48 },
    };

    const res = await resolveTodoBarShortcutFallback(
      conflictedState,
      async (accelerator) => {
        tried.push(accelerator);
        return {
          ...conflictedState,
          shortcut: accelerator,
          shortcutRegistered: accelerator === 'Ctrl+Alt+Space',
          shortcutConflict: accelerator !== 'Ctrl+Alt+Space',
        };
      },
      'win32'
    );

    expect(tried).toEqual(['Ctrl+Alt+Space']);
    expect(res.fellBackTo).toBe('Ctrl+Alt+Space');
    expect(res.state.shortcutRegistered).toBe(true);
    expect(res.state.shortcutConflict).toBe(false);
  });
});

describe('parseRegQueryWallPaperOutput', () => {
  it('extracts wallpaper path including spaces', () => {
    const sample = [
      '',
      'HKEY_CURRENT_USER\\Control Panel\\Desktop',
      '    WallPaper    REG_SZ    C:\\Users\\Ethan Wu\\Pictures\\My Wallpaper 4K.jpg',
      '',
    ].join('\r\n');
    expect(parseRegQueryWallPaperOutput(sample)).toBe(
      'C:\\Users\\Ethan Wu\\Pictures\\My Wallpaper 4K.jpg'
    );
  });

  it('supports REG_EXPAND_SZ and returns null when empty', () => {
    const expand =
      '    WallPaper    REG_EXPAND_SZ    %APPDATA%\\Themes\\bg.png\r\n';
    expect(parseRegQueryWallPaperOutput(expand)).toBe(
      '%APPDATA%\\Themes\\bg.png'
    );
    expect(
      parseRegQueryWallPaperOutput(
        '    WallPaper    REG_SZ    \r\n'
      )
    ).toBeNull();
  });
});

describe('detectImageMimeType', () => {
  it('sniffs PNG, JPEG, WebP, GIF, BMP magic bytes even without file extension', () => {
    expect(
      detectImageMimeType(
        Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
      )
    ).toBe('image/png');
    expect(detectImageMimeType(Uint8Array.from([0xff, 0xd8, 0xff, 0xe0]))).toBe(
      'image/jpeg'
    );
    expect(
      detectImageMimeType(
        Buffer.from('RIFF\x00\x00\x00\x00WEBP', 'binary')
      )
    ).toBe('image/webp');
    expect(detectImageMimeType(Buffer.from('GIF89a', 'ascii'))).toBe(
      'image/gif'
    );
    expect(detectImageMimeType(Buffer.from('BM\x00\x00', 'binary'))).toBe(
      'image/bmp'
    );
    expect(detectImageMimeType(Buffer.from('plain text', 'utf8'))).toBeNull();
  });
});

describe('sanitizeNtfsFilename & executable guard', () => {
  it('strips traversal, control bytes, illegal NTFS chars, and trailing dots/spaces', () => {
    expect(sanitizeNtfsFilename('../../etc/passwd')).toBe('passwd');
    expect(sanitizeNtfsFilename('C:\\Temp\\bad<name>:file?.pdf...  ')).toBe(
      'bad_name__file_.pdf'
    );
    expect(sanitizeNtfsFilename('hello\x00world.txt')).toBe('helloworld.txt');
    expect(sanitizeNtfsFilename('...')).toBe('attachment');
    expect(sanitizeNtfsFilename('')).toBe('attachment');
  });

  it('prefixes Windows reserved DOS device names', () => {
    expect(sanitizeNtfsFilename('CON.pdf')).toBe('_CON.pdf');
    expect(sanitizeNtfsFilename('nul')).toBe('_nul');
    expect(sanitizeNtfsFilename('com1.txt')).toBe('_com1.txt');
    expect(sanitizeNtfsFilename('LPT9.doc')).toBe('_LPT9.doc');
    expect(sanitizeNtfsFilename('control.pdf')).toBe('control.pdf');
  });

  it('preserves file extension when capping overly long filenames', () => {
    const longName = `${'a'.repeat(250)}.pdf`;
    const safe = sanitizeNtfsFilename(longName);
    expect(safe.length).toBeLessThanOrEqual(180);
    expect(safe.endsWith('.pdf')).toBe(true);
  });

  it('flags dangerous executable/script extensions', () => {
    expect(isDangerousExecutableExtension('invoice.pdf.exe')).toBe(true);
    expect(isDangerousExecutableExtension('script.PS1')).toBe(true);
    expect(isDangerousExecutableExtension('shortcut.lnk')).toBe(true);
    expect(isDangerousExecutableExtension('proposal.pdf')).toBe(false);
    expect(isDangerousExecutableExtension('photo.png')).toBe(false);
  });
});

describe('platform helpers', () => {
  it('checks Windows 11 22H2+ build threshold for Mica support', () => {
    expect(isWindows11MicaSupported('win32', '10.0.22621')).toBe(true);
    expect(isWindows11MicaSupported('win32', '10.0.26100')).toBe(true);
    expect(isWindows11MicaSupported('win32', '10.0.19045')).toBe(false);
    expect(isWindows11MicaSupported('darwin', '24.1.0')).toBe(false);
  });

  it('deduplicates colliding destination paths cleanly', async () => {
    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'woozy-save-'));
    try {
      const first = await deduplicateDestinationPath(tmpDir, 'report.pdf');
      expect(path.basename(first)).toBe('report.pdf');
      await fs.writeFile(first, 'v1');

      const second = await deduplicateDestinationPath(tmpDir, 'report.pdf');
      expect(path.basename(second)).toBe('report (2).pdf');
    } finally {
      await fs.rm(tmpDir, { recursive: true, force: true });
    }
  });

  it('returns null gracefully for getDesktopWallpaper on non-Windows OS', async () => {
    if (process.platform !== 'win32') {
      const result = await getDesktopWallpaper();
      expect(result).toBeNull();
    }
  });

  it('enforces exact file path and exact devServer origin in isAllowedAppNavigationUrl', () => {
    const htmlPath = path.resolve('/app/dist/index.html');
    expect(
      isAllowedAppNavigationUrl(`file://${htmlPath}`, {
        htmlPath,
        devServerUrl: 'http://127.0.0.1:5173',
        platform: 'darwin',
      })
    ).toBe(true);
    expect(
      isAllowedAppNavigationUrl('http://127.0.0.1:5173/index.html', {
        htmlPath,
        devServerUrl: 'http://127.0.0.1:5173',
        platform: 'darwin',
      })
    ).toBe(true);
    // Reject spoofed prefix domain and arbitrary/SMB file:// paths
    expect(
      isAllowedAppNavigationUrl('http://127.0.0.1:5173.evil.com/index.html', {
        htmlPath,
        devServerUrl: 'http://127.0.0.1:5173',
        platform: 'darwin',
      })
    ).toBe(false);
    expect(
      isAllowedAppNavigationUrl('file://attacker/share/index.html', {
        htmlPath,
        platform: 'darwin',
      })
    ).toBe(false);
    expect(
      isAllowedAppNavigationUrl('file:///tmp/evil/index.html', {
        htmlPath,
        platform: 'darwin',
      })
    ).toBe(false);
  });

  it('rejects NTFS alternate data stream colons in applyMarkOfTheWeb and enforces attachment containment', async () => {
    await expect(
      applyMarkOfTheWeb('C:\\Users\\ethan\\Downloads\\invoice.pdf:evil', 'win32')
    ).rejects.toThrow(/embedded colon/i);

    clearApprovedAttachmentPaths();
    const outsideDir = await fs.mkdtemp(path.join(os.tmpdir(), 'woozy-outside-'));
    try {
      const outsidePdf = path.join(outsideDir, 'secret.pdf');
      await fs.writeFile(outsidePdf, 'secret');
      const openOutside = await openAttachmentSafe(outsidePdf);
      expect(openOutside.ok).toBe(false);
      expect(openOutside.error).toMatch(/outside downloaded email attachments/i);

      const revealOutside = await revealInFolder(outsidePdf);
      expect(revealOutside.ok).toBe(false);
      expect(revealOutside.error).toMatch(/outside downloaded email attachments/i);

      // Even when registered as an approved attachment, executable extensions are strictly blocked.
      const exePath = path.join(outsideDir, 'payload.ps1');
      await fs.writeFile(exePath, 'Write-Host hi');
      await registerApprovedAttachmentPath(exePath);
      const blockedExe = await openAttachmentSafe(exePath);
      expect(blockedExe.ok).toBe(false);
      expect(blockedExe.blockedExecutable).toBe(true);
    } finally {
      clearApprovedAttachmentPaths();
      await fs.rm(outsideDir, { recursive: true, force: true });
    }
  });
});
