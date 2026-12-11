// @vitest-environment node
/**
 * Unit tests for the Windows GitHub Releases updater (`windows/electron/updater.ts`):
 * - SemVer 2.0.0 comparison including `windows-v*` & prerelease precedence
 * - Stable vs. prerelease channel filtering and Windows `.exe` installer asset selection
 * - Strict HTTPS GitHub host/repo validation (zero unverified auto-exec!)
 * - Demo/disabled zero-network behavior, concurrent check deduplication, and safe browser open
 */

import { describe, expect, it, vi } from 'vitest';
import {
  compareVersions,
  defaultChannelForVersion,
  isAllowedUpdateDownloadUrl,
  parseSemver,
  selectLatestWindowsRelease,
  shouldRunAutoUpdateCheck,
  WindowsUpdater,
  type GitHubReleasePayload,
} from '../updater';

const SAMPLE_RELEASES: GitHubReleasePayload[] = [
  {
    tag_name: 'v0.14.3',
    name: 'Woozy Mail 0.14.3',
    draft: false,
    prerelease: false,
    published_at: '2026-12-10T10:00:00Z',
    body: 'Stable release with Smart Auto-Sort.',
    html_url: 'https://github.com/SikeGottem/woozy-mail/releases/tag/v0.14.3',
    assets: [
      {
        name: 'WoozyMail-Portable-0.14.3-x64.zip',
        browser_download_url:
          'https://github.com/SikeGottem/woozy-mail/releases/download/v0.14.3/WoozyMail-Portable-0.14.3-x64.zip',
        size: 55_000_000,
      },
      {
        name: 'WoozyMail-Setup-0.14.3-x64.exe',
        browser_download_url:
          'https://github.com/SikeGottem/woozy-mail/releases/download/v0.14.3/WoozyMail-Setup-0.14.3-x64.exe',
        size: 62_000_000,
      },
    ],
  },
  {
    tag_name: 'windows-v0.15.0-beta.1',
    name: 'Woozy Mail 0.15.0 Beta 1',
    draft: false,
    prerelease: true,
    published_at: '2026-12-11T12:00:00Z',
    body: 'Windows beta preview.',
    html_url: 'https://github.com/SikeGottem/woozy-mail/releases/tag/windows-v0.15.0-beta.1',
    assets: [
      {
        name: 'WoozyMail-Setup-0.15.0-beta.1-x64.exe',
        browser_download_url:
          'https://github.com/SikeGottem/woozy-mail/releases/download/windows-v0.15.0-beta.1/WoozyMail-Setup-0.15.0-beta.1-x64.exe',
        size: 63_000_000,
      },
    ],
  },
  {
    tag_name: 'v0.16.0',
    name: 'Draft release',
    draft: true,
    prerelease: false,
    html_url: 'https://github.com/SikeGottem/woozy-mail/releases/tag/v0.16.0',
    assets: [
      {
        name: 'WoozyMail-Setup-0.16.0-x64.exe',
        browser_download_url:
          'https://github.com/SikeGottem/woozy-mail/releases/download/v0.16.0/WoozyMail-Setup-0.16.0-x64.exe',
      },
    ],
  },
  {
    tag_name: 'v0.99.0',
    name: 'Spoofed external asset',
    draft: false,
    prerelease: false,
    html_url: 'https://github.com/SikeGottem/woozy-mail/releases/tag/v0.99.0',
    assets: [
      {
        name: 'WoozyMail-Setup-0.99.0-x64.exe',
        browser_download_url: 'https://evil.example/WoozyMail-Setup-0.99.0-x64.exe',
      },
    ],
  },
];

describe('SemVer parsing & channel logic', () => {
  it('parses v-prefixed and windows-v-prefixed tags and compares SemVer 2.0.0 accurately', () => {
    expect(parseSemver('windows-v0.14.3-beta.1')?.normalized).toBe('0.14.3-beta.1');
    expect(parseSemver('v0.14.3')?.normalized).toBe('0.14.3');
    expect(compareVersions('0.14.3-beta.1', '0.14.3-beta.2')).toBe(-1);
    expect(compareVersions('0.14.3-beta.2', '0.14.3-beta.10')).toBe(-1);
    expect(compareVersions('0.14.3-beta.10', '0.14.3')).toBe(-1);
    expect(compareVersions('0.14.3', '0.14.3')).toBe(0);
    expect(compareVersions('0.15.0-alpha.1', '0.14.3')).toBe(1);
    expect(defaultChannelForVersion('0.14.3')).toBe('stable');
    expect(defaultChannelForVersion('0.14.3-beta.1')).toBe('prerelease');
  });

  it('strictly validates HTTPS GitHub Releases URLs for SikeGottem/woozy-mail', () => {
    expect(
      isAllowedUpdateDownloadUrl(
        'https://github.com/SikeGottem/woozy-mail/releases/download/v0.14.3/WoozyMail-Setup-0.14.3-x64.exe'
      )
    ).toBe(true);
    expect(
      isAllowedUpdateDownloadUrl('https://objects.githubusercontent.com/github-production-release-asset/123')
    ).toBe(true);
    expect(
      isAllowedUpdateDownloadUrl(
        'http://github.com/SikeGottem/woozy-mail/releases/download/v0.14.3/WoozyMail-Setup-0.14.3-x64.exe'
      )
    ).toBe(false);
    expect(
      isAllowedUpdateDownloadUrl('https://github.com/other-owner/woozy-mail/releases/download/v1.0.0/setup.exe')
    ).toBe(false);
    expect(isAllowedUpdateDownloadUrl('https://github.com.evil.com/SikeGottem/woozy-mail/releases')).toBe(false);
    expect(isAllowedUpdateDownloadUrl('file:///C:/Users/ethan/setup.exe')).toBe(false);
  });

  it('selects latest stable or prerelease Windows .exe installer while ignoring drafts and unverified hosts', () => {
    const stableUpdate = selectLatestWindowsRelease(SAMPLE_RELEASES, '0.14.2', 'stable');
    expect(stableUpdate?.version).toBe('0.14.3');
    expect(stableUpdate?.assetName).toBe('WoozyMail-Setup-0.14.3-x64.exe');
    expect(stableUpdate?.prerelease).toBe(false);

    // Stable channel ignores 0.15.0-beta.1 when already on 0.14.3
    expect(selectLatestWindowsRelease(SAMPLE_RELEASES, '0.14.3', 'stable')).toBeNull();

    // Prerelease channel offers 0.15.0-beta.1
    const betaUpdate = selectLatestWindowsRelease(SAMPLE_RELEASES, '0.14.3', 'prerelease');
    expect(betaUpdate?.version).toBe('0.15.0-beta.1');
    expect(betaUpdate?.prerelease).toBe(true);
  });

  it('enforces macOS Updates.isWanted rules for background auto-checks', () => {
    expect(
      shouldRunAutoUpdateCheck({ isPackaged: true, demo: false, autoCheckEnabled: true })
    ).toBe(true);
    expect(
      shouldRunAutoUpdateCheck({ isPackaged: true, demo: true, autoCheckEnabled: true })
    ).toBe(false);
    expect(
      shouldRunAutoUpdateCheck({ isPackaged: false, demo: false, autoCheckEnabled: true })
    ).toBe(false);
    expect(
      shouldRunAutoUpdateCheck({ isPackaged: true, demo: false, noUpdates: true, autoCheckEnabled: true })
    ).toBe(false);
    expect(
      shouldRunAutoUpdateCheck({ isPackaged: true, demo: false, autoCheckEnabled: false })
    ).toBe(false);
  });
});

describe('WindowsUpdater lifecycle & safe download handoff', () => {
  it('never touches network in --demo mode', async () => {
    const fetchMock = vi.fn();
    const updater = new WindowsUpdater({
      currentVersion: '0.14.2',
      isPackaged: true,
      demo: true,
      fetchFn: fetchMock as unknown as typeof fetch,
    });
    const res = await updater.check();
    expect(res.status).toBe('disabled');
    expect(res.available).toBe(false);
    expect(fetchMock).not.toHaveBeenCalled();
    updater.dispose();
  });

  it('discovers newer release, deduplicates concurrent checks, and opens only verified HTTPS GitHub URLs', async () => {
    const openedUrls: string[] = [];
    const fetchMock = vi.fn(async () => ({
      ok: true,
      status: 200,
      json: async () => SAMPLE_RELEASES,
    }));

    const statuses: string[] = [];
    const updater = new WindowsUpdater({
      currentVersion: '0.14.2',
      isPackaged: true,
      demo: false,
      fetchFn: fetchMock as unknown as typeof fetch,
      openExternalFn: async (url) => {
        openedUrls.push(url);
        return { ok: true };
      },
      onStatusChange: (s) => statuses.push(s.status),
    });

    const [a, b] = await Promise.all([updater.check(), updater.check()]);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(a.status).toBe('available');
    expect(b.latestVersion).toBe('0.14.3');
    expect(statuses).toContain('checking');
    expect(statuses).toContain('available');

    // Open verified installer URL in browser (never auto-executes)
    const openOk = await updater.openDownload();
    expect(openOk.ok).toBe(true);
    expect(openedUrls).toEqual([
      'https://github.com/SikeGottem/woozy-mail/releases/download/v0.14.3/WoozyMail-Setup-0.14.3-x64.exe',
    ]);

    // Reject unverified URL passed over IPC
    const openBlocked = await updater.openDownload('https://attacker.example/evil.exe');
    expect(openBlocked.ok).toBe(false);
    expect(openBlocked.error).toMatch(/Blocked update download URL/i);
    expect(openedUrls).toHaveLength(1);

    updater.dispose();
  });

  it('handles GitHub API errors gracefully without throwing', async () => {
    const fetchMock = vi.fn(async () => ({
      ok: false,
      status: 503,
      json: async () => ({}),
    }));
    const updater = new WindowsUpdater({
      currentVersion: '0.14.3',
      isPackaged: true,
      demo: false,
      fetchFn: fetchMock as unknown as typeof fetch,
    });
    const res = await updater.check();
    expect(res.status).toBe('error');
    expect(res.error).toContain('503');
    updater.dispose();
  });
});
