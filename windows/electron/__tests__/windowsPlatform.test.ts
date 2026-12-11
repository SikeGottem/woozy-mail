// @vitest-environment node
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  applyMarkOfTheWeb,
  clearApprovedAttachmentPaths,
  deduplicateDestinationPath,
  detectImageMimeType,
  getDesktopWallpaper,
  isAllowedAppNavigationUrl,
  isDangerousExecutableExtension,
  isWindows11MicaSupported,
  openAttachmentSafe,
  parseRegQueryWallPaperOutput,
  registerApprovedAttachmentPath,
  revealInFolder,
  sanitizeNtfsFilename,
  validateExternalUrl,
} from '../windowsPlatform';

describe('validateExternalUrl (strict protocol allow-list)', () => {
  it('allows https, http, and mailto URLs', () => {
    expect(validateExternalUrl('https://woozy.app/docs?a=1#top')).toEqual({
      valid: true,
      normalizedUrl: 'https://woozy.app/docs?a=1#top',
    });
    expect(validateExternalUrl('http://example.com/path')).toEqual({
      valid: true,
      normalizedUrl: 'http://example.com/path',
    });
    expect(validateExternalUrl('mailto:sam@partner.io?subject=Hello')).toEqual({
      valid: true,
      normalizedUrl: 'mailto:sam@partner.io?subject=Hello',
    });
  });

  it('rejects dangerous schemes (file, javascript, cmd, data, vbscript, ms-msdt)', () => {
    const blocked = [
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
