// @vitest-environment node
/**
 * Unit tests for native Windows icon assets, icon resolution, CLI flag parsing,
 * CSP construction, taskbar overlay badge PNG encoding, and legacy notification focus bridging.
 */

import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  buildContentSecurityPolicy,
  createBadgeOverlayPngBuffer,
  getIconCandidates,
  isLegacyFocusMainNotification,
  parseAppArgs,
  resolveIconAssetPath,
  WINDOWS_APP_USER_MODEL_ID,
} from '../appIcons';

const WINDOWS_DIR = path.resolve(__dirname, '../..');
const RESOURCES_DIR = path.join(WINDOWS_DIR, 'resources');
const PNG_MAGIC = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

describe('Generated native Windows icon assets (windows/resources/)', () => {
  it('provides a valid multi-size icon.ico with 7 crisp 32bpp frames (16..256px)', () => {
    const icoPath = path.join(RESOURCES_DIR, 'icon.ico');
    const buf = fs.readFileSync(icoPath);

    expect(buf.readUInt16LE(0)).toBe(0); // reserved
    expect(buf.readUInt16LE(2)).toBe(1); // type = ICO
    const count = buf.readUInt16LE(4);
    expect(count).toBe(7);

    const dimensions: number[] = [];
    for (let i = 0; i < count; i += 1) {
      const entryOffset = 6 + i * 16;
      const wRaw = buf[entryOffset];
      const hRaw = buf[entryOffset + 1];
      const w = wRaw === 0 ? 256 : wRaw;
      const h = hRaw === 0 ? 256 : hRaw;
      const bpp = buf.readUInt16LE(entryOffset + 6);
      const byteSize = buf.readUInt32LE(entryOffset + 8);
      const imgOffset = buf.readUInt32LE(entryOffset + 12);

      expect(w).toBe(h);
      expect(bpp).toBe(32);
      expect(byteSize).toBeGreaterThan(0);
      expect(imgOffset + byteSize).toBeLessThanOrEqual(buf.length);
      dimensions.push(w);

      if (w === 256) {
        expect(buf.subarray(imgOffset, imgOffset + 8).equals(PNG_MAGIC)).toBe(true);
      } else {
        // BITMAPINFOHEADER biSize = 40
        expect(buf.readUInt32LE(imgOffset)).toBe(40);
      }
    }

    expect(dimensions).toEqual([16, 24, 32, 48, 64, 128, 256]);
  });

  it('provides crisp 256x256 icon.png and 32x32 tray-icon.png RGBA PNGs', () => {
    const iconPng = fs.readFileSync(path.join(RESOURCES_DIR, 'icon.png'));
    expect(iconPng.subarray(0, 8).equals(PNG_MAGIC)).toBe(true);
    expect(iconPng.readUInt32BE(16)).toBe(256);
    expect(iconPng.readUInt32BE(20)).toBe(256);

    const trayPng = fs.readFileSync(path.join(RESOURCES_DIR, 'tray-icon.png'));
    expect(trayPng.subarray(0, 8).equals(PNG_MAGIC)).toBe(true);
    expect(trayPng.readUInt32BE(16)).toBe(32);
    expect(trayPng.readUInt32BE(20)).toBe(32);
  });
});

describe('resolveIconAssetPath & getIconCandidates', () => {
  it('prefers icon.ico for Windows BrowserWindow and Tray, and icon.png for notifications', () => {
    const winWindow = resolveIconAssetPath('window', {
      appRootDir: WINDOWS_DIR,
      isPackaged: false,
      platform: 'win32',
    });
    expect(winWindow).toBe(path.join(RESOURCES_DIR, 'icon.ico'));

    const winTray = resolveIconAssetPath('tray', {
      appRootDir: WINDOWS_DIR,
      isPackaged: false,
      platform: 'win32',
    });
    expect(winTray).toBe(path.join(RESOURCES_DIR, 'icon.ico'));

    const winNotify = resolveIconAssetPath('notification', {
      appRootDir: WINDOWS_DIR,
      isPackaged: false,
      platform: 'win32',
    });
    expect(winNotify).toBe(path.join(RESOURCES_DIR, 'icon.png'));
  });

  it('prefers tray-icon.png for macOS/Linux Tray and icon.png for BrowserWindow', () => {
    const macWindow = resolveIconAssetPath('window', {
      appRootDir: WINDOWS_DIR,
      isPackaged: false,
      platform: 'darwin',
    });
    expect(macWindow).toBe(path.join(RESOURCES_DIR, 'icon.png'));

    const macTray = resolveIconAssetPath('tray', {
      appRootDir: WINDOWS_DIR,
      isPackaged: false,
      platform: 'darwin',
    });
    expect(macTray).toBe(path.join(RESOURCES_DIR, 'tray-icon.png'));
  });

  it('prioritizes resourcesPath/icons when packaged and omits dead AppIcon-1024.png path', () => {
    const candidates = getIconCandidates('window', {
      appRootDir: WINDOWS_DIR,
      resourcesPath: '/install/resources',
      isPackaged: true,
      platform: 'win32',
    });
    expect(candidates[0]).toBe(path.normalize('/install/resources/icons/icon.ico'));
    expect(candidates.some((c) => c.includes('AppIcon-1024.png'))).toBe(false);
  });
});

describe('parseAppArgs (--demo and CLI flag handling)', () => {
  it('supports --demo, --demo=true/false, --demo-scenario (implying demo), and =value syntax', () => {
    expect(parseAppArgs(['electron', '.', '--demo'], {})).toEqual({ demo: true });
    expect(parseAppArgs(['electron', '.', '--demo=true'], {})).toEqual({ demo: true });
    expect(parseAppArgs(['electron', '.', '--demo=false'], { WOOZY_MAIL_DEMO: '1' })).toEqual({
      demo: false,
    });
    expect(parseAppArgs(['electron', '.', '--demo-scenario', 'invites'], {})).toEqual({
      demo: true,
      demoScenario: 'invites',
    });
    expect(
      parseAppArgs(
        [
          'electron',
          '.',
          '--demo-scenario=signedOut',
          '--home=/tmp/woozy-home',
          '--todo-db=/tmp/woozy.db',
          '--log-level=debug',
        ],
        {}
      )
    ).toEqual({
      demo: true,
      demoScenario: 'signedOut',
      homeDir: '/tmp/woozy-home',
      todoDbPath: '/tmp/woozy.db',
      logLevel: 'debug',
    });
    expect(parseAppArgs(['electron', '.'], { WOOZY_MAIL_DEMO: '1' })).toEqual({ demo: true });
    expect(
      parseAppArgs(
        ['WoozyMail.exe', '--launched-at-login', '--no-updates', '--new-email', 'mailto:alex@example.com'],
        {}
      )
    ).toEqual({
      demo: false,
      launchedAtLogin: true,
      noUpdates: true,
      initialAction: 'new-email',
      mailtoUrl: 'mailto:alex@example.com',
    });
    expect(WINDOWS_APP_USER_MODEL_ID).toBe('com.woozy.mail');
  });
});

describe('buildContentSecurityPolicy & taskbar badge PNG', () => {
  it('enforces strict script-src, object-src, form-action, and frame-ancestors in production', () => {
    const prodCsp = buildContentSecurityPolicy();
    expect(prodCsp).toContain("script-src 'self'");
    expect(prodCsp).not.toContain('unsafe-eval');
    expect(prodCsp).toContain("object-src 'none'");
    expect(prodCsp).toContain("form-action 'none'");
    expect(prodCsp).toContain("frame-ancestors 'none'");

    const devCsp = buildContentSecurityPolicy('http://127.0.0.1:5173');
    expect(devCsp).toContain('http://127.0.0.1:5173');
    expect(devCsp).toContain('ws://127.0.0.1:5173');
  });

  it('encodes valid 16x16 RGBA PNG buffers for Windows taskbar overlay badges', () => {
    for (const count of [1, 9, 42, 150]) {
      const png = createBadgeOverlayPngBuffer(count);
      expect(png.subarray(0, 8).equals(PNG_MAGIC)).toBe(true);
      expect(png.readUInt32BE(16)).toBe(16);
      expect(png.readUInt32BE(20)).toBe(16);
      expect(png[24]).toBe(8); // 8-bit depth
      expect(png[25]).toBe(6); // RGBA
      expect(png.includes(Buffer.from('IEND', 'ascii'))).toBe(true);
    }
  });

  it('identifies legacy silent focus-mail notifications without hijacking real notifications', () => {
    expect(
      isLegacyFocusMainNotification({
        title: 'Woozy Mail',
        body: 'Opening Woozy Mail',
        silent: true,
        action: { type: 'focus-mail' },
      })
    ).toBe(true);
    expect(
      isLegacyFocusMainNotification({
        title: 'New email from Nadia',
        body: 'Can we move Saturday to 2pm?',
        silent: false,
        action: { type: 'open-thread', threadKey: 'a/b' },
      })
    ).toBe(false);
  });
});
