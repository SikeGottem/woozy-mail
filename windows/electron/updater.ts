/**
 * Windows GitHub Releases update checker for Woozy Mail (matching macOS Updates.swift UX):
 * - Queries `https://api.github.com/repos/SikeGottem/woozy-mail/releases` for newer Windows `.exe` installers
 * - Strictly respects stable vs. prerelease channels and SemVer 2.0.0 precedence
 * - Never touches the network in `--demo`, `--no-updates`, or snapshot runs
 * - Zero unverified auto-download / auto-execution: `openDownload()` strictly validates
 *   GitHub `https:` release/asset URLs and opens them in the user's browser
 */

import type {
  UpdateChannel,
  UpdateCheckResult,
  UpdateReleaseInfo,
  UpdaterCheckOptions,
} from './ipcTypes';
import { openExternalSafe, validateStrictHttpsUrl } from './windowsPlatform';

export const GITHUB_RELEASES_OWNER = 'SikeGottem';
export const GITHUB_RELEASES_REPO = 'woozy-mail';
export const GITHUB_RELEASES_API_URL = `https://api.github.com/repos/${GITHUB_RELEASES_OWNER}/${GITHUB_RELEASES_REPO}/releases`;
export const GITHUB_RELEASES_PAGE_URL = `https://github.com/${GITHUB_RELEASES_OWNER}/${GITHUB_RELEASES_REPO}/releases`;

export const ALLOWED_UPDATE_HOSTS = new Set([
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
]);

const CHECK_TIMEOUT_MS = 10_000;
const DAILY_CHECK_INTERVAL_MS = 24 * 60 * 60 * 1000;
const INITIAL_AUTO_CHECK_DELAY_MS = 12_000;

export interface GitHubReleaseAsset {
  name?: string;
  browser_download_url?: string;
  size?: number;
}

export interface GitHubReleasePayload {
  tag_name?: string;
  name?: string;
  draft?: boolean;
  prerelease?: boolean;
  published_at?: string | null;
  body?: string | null;
  html_url?: string;
  assets?: GitHubReleaseAsset[];
}

export interface ParsedSemver {
  major: number;
  minor: number;
  patch: number;
  prerelease: Array<number | string>;
  normalized: string;
}

/**
 * Parses release tags such as `v0.14.3`, `windows-v0.14.3-beta.1`, or `0.15.0-rc.2`
 * into a comparable SemVer 2.0.0 structure.
 */
export function parseSemver(raw: string): ParsedSemver | null {
  if (typeof raw !== 'string') return null;
  const cleaned = raw
    .trim()
    .replace(/^windows[-_]?/i, '')
    .replace(/^v/i, '')
    .split('+')[0]; // Ignore build metadata per SemVer 2.0.0

  const match = cleaned.match(/^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$/);
  if (!match) return null;

  const major = Number.parseInt(match[1], 10);
  const minor = Number.parseInt(match[2], 10);
  const patch = Number.parseInt(match[3], 10);
  if ([major, minor, patch].some((n) => !Number.isFinite(n) || n < 0)) {
    return null;
  }

  const prereleaseRaw = match[4];
  const prerelease: Array<number | string> = prereleaseRaw
    ? prereleaseRaw
        .split('.')
        .filter((part) => part.length > 0)
        .map((part) => (/^\d+$/.test(part) ? Number.parseInt(part, 10) : part.toLowerCase()))
    : [];

  const normalized =
    prerelease.length > 0
      ? `${major}.${minor}.${patch}-${prerelease.join('.')}`
      : `${major}.${minor}.${patch}`;

  return { major, minor, patch, prerelease, normalized };
}

/**
 * Compares two SemVer strings according to SemVer 2.0.0 precedence:
 * returns `-1` if `a < b`, `0` if equal, `1` if `a > b`.
 */
export function compareVersions(a: string, b: string): -1 | 0 | 1 {
  const pa = parseSemver(a);
  const pb = parseSemver(b);
  if (!pa && !pb) return 0;
  if (!pa) return -1;
  if (!pb) return 1;

  if (pa.major !== pb.major) return pa.major < pb.major ? -1 : 1;
  if (pa.minor !== pb.minor) return pa.minor < pb.minor ? -1 : 1;
  if (pa.patch !== pb.patch) return pa.patch < pb.patch ? -1 : 1;

  const aPre = pa.prerelease;
  const bPre = pb.prerelease;
  if (aPre.length === 0 && bPre.length === 0) return 0;
  if (aPre.length === 0) return 1; // Release > prerelease
  if (bPre.length === 0) return -1;

  const len = Math.max(aPre.length, bPre.length);
  for (let i = 0; i < len; i += 1) {
    if (i >= aPre.length) return -1;
    if (i >= bPre.length) return 1;
    const ai = aPre[i];
    const bi = bPre[i];
    if (ai === bi) continue;
    const aNum = typeof ai === 'number';
    const bNum = typeof bi === 'number';
    if (aNum && bNum) return (ai as number) < (bi as number) ? -1 : 1;
    if (aNum && !bNum) return -1; // Numeric identifiers have lower precedence than non-numeric
    if (!aNum && bNum) return 1;
    return String(ai) < String(bi) ? -1 : 1;
  }
  return 0;
}

/**
 * Selects the default update channel from the running app version:
 * stable releases only follow stable; prerelease builds follow both prerelease and stable.
 */
export function defaultChannelForVersion(currentVersion: string): UpdateChannel {
  const parsed = parseSemver(currentVersion);
  return parsed && parsed.prerelease.length > 0 ? 'prerelease' : 'stable';
}

/**
 * Strictly validates that an update release or installer download URL is an HTTPS URL
 * hosted by GitHub for `SikeGottem/woozy-mail` (preventing open-redirect or spoofed installers).
 */
export function isAllowedUpdateDownloadUrl(rawUrl: string): boolean {
  const verdict = validateStrictHttpsUrl(rawUrl, ALLOWED_UPDATE_HOSTS);
  if (!verdict.valid || !verdict.normalizedUrl) return false;
  try {
    const parsed = new URL(verdict.normalizedUrl);
    if (parsed.hostname.toLowerCase() === 'github.com') {
      const expectedPrefix = `/${GITHUB_RELEASES_OWNER}/${GITHUB_RELEASES_REPO}/releases`.toLowerCase();
      return parsed.pathname.toLowerCase().startsWith(expectedPrefix);
    }
    return true;
  } catch {
    return false;
  }
}

function selectWindowsExeAsset(
  assets: readonly GitHubReleaseAsset[] | undefined
): { name: string; downloadUrl: string; size: number | null } | null {
  if (!Array.isArray(assets) || assets.length === 0) return null;

  const validExeAssets = assets
    .filter((asset): asset is Required<Pick<GitHubReleaseAsset, 'name' | 'browser_download_url'>> & GitHubReleaseAsset => {
      if (typeof asset.name !== 'string' || typeof asset.browser_download_url !== 'string') {
        return false;
      }
      if (!asset.name.toLowerCase().endsWith('.exe')) return false;
      return isAllowedUpdateDownloadUrl(asset.browser_download_url);
    })
    .map((asset) => ({
      name: asset.name.trim(),
      downloadUrl: asset.browser_download_url.trim(),
      size: typeof asset.size === 'number' && Number.isFinite(asset.size) ? asset.size : null,
    }));

  if (validExeAssets.length === 0) return null;

  // Prefer the canonical WoozyMail-Setup-*-x64.exe NSIS installer
  const canonicalSetup = validExeAssets.find((a) =>
    /^woozymail-setup-.*x64\.exe$/i.test(a.name)
  );
  if (canonicalSetup) return canonicalSetup;

  const anySetup = validExeAssets.find((a) => /setup.*\.exe$/i.test(a.name));
  if (anySetup) return anySetup;

  return validExeAssets[0];
}

/**
 * Picks the highest-version newer Windows installer release matching the requested channel.
 * Ignores draft releases, ignores prereleases on the `stable` channel, and requires a verified
 * HTTPS GitHub `.exe` installer asset.
 */
export function selectLatestWindowsRelease(
  releases: readonly GitHubReleasePayload[],
  currentVersion: string,
  channel: UpdateChannel
): UpdateReleaseInfo | null {
  if (!Array.isArray(releases)) return null;

  let best: UpdateReleaseInfo | null = null;

  for (const rel of releases) {
    if (!rel || rel.draft) continue;
    const tagName = typeof rel.tag_name === 'string' ? rel.tag_name.trim() : '';
    if (!tagName) continue;

    const parsed = parseSemver(tagName);
    if (!parsed) continue;

    const isPrerelease = Boolean(rel.prerelease) || parsed.prerelease.length > 0;
    if (channel === 'stable' && isPrerelease) continue;

    // Must be strictly newer than the running version
    if (compareVersions(parsed.normalized, currentVersion) <= 0) continue;

    const asset = selectWindowsExeAsset(rel.assets);
    if (!asset) continue;

    const releaseUrl =
      typeof rel.html_url === 'string' && isAllowedUpdateDownloadUrl(rel.html_url)
        ? rel.html_url.trim()
        : `${GITHUB_RELEASES_PAGE_URL}/tag/${encodeURIComponent(tagName)}`;

    const candidate: UpdateReleaseInfo = {
      version: parsed.normalized,
      tagName,
      name:
        typeof rel.name === 'string' && rel.name.trim().length > 0
          ? rel.name.trim()
          : `Woozy Mail ${parsed.normalized}`,
      prerelease: isPrerelease,
      publishedAt: typeof rel.published_at === 'string' ? rel.published_at : null,
      releaseNotes: typeof rel.body === 'string' ? rel.body.slice(0, 8_000) : '',
      releaseUrl,
      downloadUrl: asset.downloadUrl,
      assetName: asset.name,
      assetSize: asset.size,
    };

    if (!best || compareVersions(candidate.version, best.version) > 0) {
      best = candidate;
    }
  }

  return best;
}

/**
 * Mirrors macOS `Updates.isWanted`: background auto-checks run ONLY in packaged non-demo builds
 * when the user has `checksForUpdates` enabled.
 */
export function shouldRunAutoUpdateCheck(options: {
  isPackaged: boolean;
  demo: boolean;
  noUpdates?: boolean;
  autoCheckEnabled: boolean;
}): boolean {
  if (options.demo || options.noUpdates) return false;
  if (!options.isPackaged) return false;
  return options.autoCheckEnabled;
}

export interface WindowsUpdaterOptions {
  currentVersion: string;
  isPackaged: boolean;
  demo: boolean;
  noUpdates?: boolean;
  autoCheckEnabled?: boolean;
  channel?: UpdateChannel;
  apiUrl?: string;
  fetchFn?: typeof fetch;
  openExternalFn?: (url: string) => Promise<{ ok: boolean; error?: string }>;
  onStatusChange?: (state: UpdateCheckResult) => void;
}

/**
 * Safe GitHub Releases update checker for Windows Electron shell.
 * Never silently downloads or executes binaries — always opens verified HTTPS GitHub URLs
 * in the user's browser on explicit user action.
 */
export class WindowsUpdater {
  private readonly currentVersion: string;
  private readonly isPackaged: boolean;
  private readonly demo: boolean;
  private readonly noUpdates: boolean;
  private readonly apiUrl: string;
  private readonly fetchFn: typeof fetch;
  private readonly openExternalFn: (url: string) => Promise<{ ok: boolean; error?: string }>;
  private readonly onStatusChange?: (state: UpdateCheckResult) => void;

  private channel: UpdateChannel;
  private autoCheckEnabled: boolean;
  private state: UpdateCheckResult;
  private inFlightCheck: Promise<UpdateCheckResult> | null = null;
  private initialTimer: NodeJS.Timeout | null = null;
  private periodicTimer: NodeJS.Timeout | null = null;

  constructor(options: WindowsUpdaterOptions) {
    this.currentVersion = options.currentVersion || '0.14.3';
    this.isPackaged = options.isPackaged;
    this.demo = options.demo;
    this.noUpdates = Boolean(options.noUpdates);
    this.apiUrl = options.apiUrl ?? GITHUB_RELEASES_API_URL;
    this.fetchFn = options.fetchFn ?? fetch;
    this.openExternalFn =
      options.openExternalFn ??
      ((url: string) =>
        openExternalSafe(url, {
          httpsOnly: true,
          allowedHosts: ALLOWED_UPDATE_HOSTS,
        }));
    this.onStatusChange = options.onStatusChange;
    this.channel = options.channel ?? defaultChannelForVersion(this.currentVersion);
    this.autoCheckEnabled = options.autoCheckEnabled ?? true;

    this.state = {
      status: this.demo || this.noUpdates ? 'disabled' : 'idle',
      currentVersion: this.currentVersion,
      channel: this.channel,
      available: false,
      latestVersion: null,
      release: null,
      checkedAt: null,
      autoCheckEnabled: this.autoCheckEnabled,
    };
  }

  getState(): UpdateCheckResult {
    return {
      ...this.state,
      release: this.state.release ? { ...this.state.release } : null,
    };
  }

  setAutoCheck(enabled: boolean): { enabled: boolean } {
    this.autoCheckEnabled = Boolean(enabled);
    this.state = {
      ...this.state,
      autoCheckEnabled: this.autoCheckEnabled,
    };
    if (this.autoCheckEnabled) {
      this.armPeriodicTimer();
    } else {
      this.clearTimers();
    }
    this.notify();
    return { enabled: this.autoCheckEnabled };
  }

  /**
   * Starts the macOS-parity startup + daily background check schedule when permitted.
   */
  startBackgroundChecks(): void {
    this.clearTimers();
    if (
      !shouldRunAutoUpdateCheck({
        isPackaged: this.isPackaged,
        demo: this.demo,
        noUpdates: this.noUpdates,
        autoCheckEnabled: this.autoCheckEnabled,
      })
    ) {
      return;
    }

    this.initialTimer = setTimeout(() => {
      this.initialTimer = null;
      void this.check({ userInitiated: false });
    }, INITIAL_AUTO_CHECK_DELAY_MS);
    if (typeof this.initialTimer.unref === 'function') {
      this.initialTimer.unref();
    }

    this.armPeriodicTimer();
  }

  private armPeriodicTimer(): void {
    if (this.periodicTimer) {
      clearInterval(this.periodicTimer);
      this.periodicTimer = null;
    }
    if (
      !shouldRunAutoUpdateCheck({
        isPackaged: this.isPackaged,
        demo: this.demo,
        noUpdates: this.noUpdates,
        autoCheckEnabled: this.autoCheckEnabled,
      })
    ) {
      return;
    }
    this.periodicTimer = setInterval(() => {
      void this.check({ userInitiated: false });
    }, DAILY_CHECK_INTERVAL_MS);
    if (typeof this.periodicTimer.unref === 'function') {
      this.periodicTimer.unref();
    }
  }

  private clearTimers(): void {
    if (this.initialTimer) {
      clearTimeout(this.initialTimer);
      this.initialTimer = null;
    }
    if (this.periodicTimer) {
      clearInterval(this.periodicTimer);
      this.periodicTimer = null;
    }
  }

  dispose(): void {
    this.clearTimers();
  }

  /**
   * Checks GitHub Releases for a newer Windows installer matching the channel.
   * Deduplicates concurrent checks and never touches the network in `--demo` or `--no-updates`.
   */
  async check(options: UpdaterCheckOptions = {}): Promise<UpdateCheckResult> {
    const channel: UpdateChannel =
      options.channel === 'stable' || options.channel === 'prerelease'
        ? options.channel
        : this.channel;
    this.channel = channel;

    if (this.demo || this.noUpdates) {
      this.state = {
        status: 'disabled',
        currentVersion: this.currentVersion,
        channel,
        available: false,
        latestVersion: null,
        release: null,
        checkedAt: new Date().toISOString(),
        autoCheckEnabled: this.autoCheckEnabled,
      };
      this.notify();
      return this.getState();
    }

    if (this.inFlightCheck) {
      return this.inFlightCheck;
    }

    this.state = {
      ...this.state,
      status: 'checking',
      channel,
      error: undefined,
    };
    this.notify();

    const run = this.performCheck(channel);
    this.inFlightCheck = run;
    try {
      return await run;
    } finally {
      if (this.inFlightCheck === run) {
        this.inFlightCheck = null;
      }
    }
  }

  private async performCheck(channel: UpdateChannel): Promise<UpdateCheckResult> {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), CHECK_TIMEOUT_MS);

    try {
      const response = await this.fetchFn(this.apiUrl, {
        method: 'GET',
        headers: {
          Accept: 'application/vnd.github+json',
          'User-Agent': `WoozyMail-Windows/${this.currentVersion}`,
          'X-GitHub-Api-Version': '2022-11-28',
        },
        signal: controller.signal,
      });

      if (!response.ok) {
        throw new Error(`GitHub Releases check returned HTTP ${response.status}.`);
      }

      const payload = (await response.json()) as unknown;
      if (!Array.isArray(payload)) {
        throw new Error('Unexpected GitHub Releases response format.');
      }

      const release = selectLatestWindowsRelease(
        payload as GitHubReleasePayload[],
        this.currentVersion,
        channel
      );

      this.state = {
        status: release ? 'available' : 'up-to-date',
        currentVersion: this.currentVersion,
        channel,
        available: Boolean(release),
        latestVersion: release ? release.version : this.currentVersion,
        release,
        checkedAt: new Date().toISOString(),
        autoCheckEnabled: this.autoCheckEnabled,
      };
      this.notify();
      return this.getState();
    } catch (err) {
      const message =
        err instanceof Error
          ? err.name === 'AbortError'
            ? 'Update check timed out.'
            : err.message
          : 'Could not check for updates.';
      this.state = {
        ...this.state,
        status: 'error',
        channel,
        checkedAt: new Date().toISOString(),
        autoCheckEnabled: this.autoCheckEnabled,
        error: message.slice(0, 240),
      };
      this.notify();
      return this.getState();
    } finally {
      clearTimeout(timeout);
    }
  }

  /**
   * Opens the verified HTTPS GitHub release/installer download URL in the user's browser.
   * Never downloads or auto-executes binaries directly.
   */
  async openDownload(requestedUrl?: string): Promise<{ ok: boolean; error?: string }> {
    const targetUrl =
      typeof requestedUrl === 'string' && requestedUrl.trim().length > 0
        ? requestedUrl.trim()
        : this.state.release?.downloadUrl ??
          this.state.release?.releaseUrl ??
          GITHUB_RELEASES_PAGE_URL;

    if (!isAllowedUpdateDownloadUrl(targetUrl)) {
      return {
        ok: false,
        error:
          'Blocked update download URL outside verified HTTPS GitHub Releases for SikeGottem/woozy-mail.',
      };
    }

    return this.openExternalFn(targetUrl);
  }

  private notify(): void {
    if (!this.onStatusChange) return;
    try {
      this.onStatusChange(this.getState());
    } catch {
      // Isolate listener errors
    }
  }
}
