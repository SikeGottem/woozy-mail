// Hardened LinkSafety checker matching Sources/WoozyMail/LinkSafety.swift 1:1 (strips Unicode format/bidi scalars, detects non-ASCII IDN & percent-encoded hosts, shorthand/octal IPv4 & IPv6, and resolves clicked HTML anchor URLs).
import {
  checkLinkSafety,
  readTagAttribute,
  registrableDomain,
  type HtmlLinkWarning,
  type LinkWarning,
} from '../../utils/htmlSanitizer';

/** Unicode General Category Cf (format / zero-width / soft-hyphen / bidi override) characters. */
const UNICODE_FORMAT_RE = /[\u00AD\u061C\u180E\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF]/g;

const FILE_ENDINGS = new Set([
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'txt',
  'csv',
  'png',
  'jpg',
  'jpeg',
  'gif',
  'zip',
  'html',
  'htm',
  'md',
]);

function normalizeHost(host: string): string {
  let h = host.toLowerCase();
  while (h.endsWith('.')) h = h.slice(0, -1);
  if (h.startsWith('[')) {
    const close = h.indexOf(']');
    if (close > 0) return h.slice(1, close);
  }
  return h;
}

/**
 * Extracts a host named by visible link text after stripping invisible Unicode format/bidi
 * scalars (`p\u200Baypal.com` -> `paypal.com`), matching `LinkSafety.shownHost(in:)`.
 */
export function hardenedShownHostInWords(words: string): string | null {
  const cleaned = words.replace(UNICODE_FORMAT_RE, '');
  let text = cleaned.trim();
  if (!text || text.length > 200 || /\s/.test(text)) return null;
  text = text.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, '');
  const atIdx = text.indexOf('@');
  const slashIdx = text.indexOf('/');
  if (atIdx !== -1) {
    if (slashIdx !== -1 && atIdx < slashIdx) {
      text = text.slice(atIdx + 1);
    } else {
      return null;
    }
  }
  const hostPart = text.split(/[/?#:]/, 1)[0] ?? '';
  const host = normalizeHost(hostPart);
  const labels = host.split('.');
  if (labels.length < 2 || labels.some((l) => l.length === 0)) return null;
  const ending = labels[labels.length - 1];
  const validEnding =
    ending.length >= 2 &&
    (/^[a-z]+$/i.test(ending) || ending.startsWith('xn--')) &&
    !FILE_ENDINGS.has(ending);
  if (!validEnding) return null;
  const bodyLabels = labels.slice(0, -1);
  if (!bodyLabels.every((l) => /^[a-z0-9-]+$/i.test(l))) return null;
  return host;
}

/**
 * Flags punycode (`xn--`), ANY non-ASCII Unicode IDN character (`/[^\x00-\x7F]/`), or
 * `%`-encoded host bytes (`LinkSafety.swift:81-85`).
 */
export function isSuspiciousIdnOrPunycode(host: string, rawUrl?: string): boolean {
  const h = normalizeHost(host);
  if (h.split('.').some((label) => label.startsWith('xn--'))) return true;
  if (/[^\x00-\x7F]/.test(h) || h.includes('%')) return true;

  // Inspect raw authority segment before WHATWG URL normalization converts IDN or percent-encoding
  if (rawUrl) {
    const authMatch = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\/([^/?#]+)/.exec(rawUrl.trim());
    if (authMatch) {
      const authority = authMatch[1];
      const atIdx = authority.lastIndexOf('@');
      const hostPort = atIdx >= 0 ? authority.slice(atIdx + 1) : authority;
      const rawHost = hostPort.startsWith('[')
        ? hostPort.slice(0, hostPort.indexOf(']') + 1)
        : hostPort.split(':', 1)[0];
      if (/[^\x00-\x7F]/.test(rawHost) || rawHost.includes('%')) return true;
    }
  }
  return false;
}

function isNumericIpv4Label(part: string): boolean {
  if (!part) return false;
  if (/^0x[0-9a-f]+$/i.test(part)) return true;
  if (/^[0-9]+$/.test(part)) return true;
  return false;
}

/**
 * Detects dotted IPv4 (including shorthand `127.1` / `10.1.2` and octal `0177.0.0.1`),
 * single decimal/hex IP, and IPv6 addresses (`LinkSafety.swift:89-100`).
 */
export function isSuspiciousRawIp(host: string, rawUrl?: string): boolean {
  const candidates = [normalizeHost(host)];
  if (rawUrl) {
    const authMatch = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\/([^/?#]+)/.exec(rawUrl.trim());
    if (authMatch) {
      const authority = authMatch[1];
      const atIdx = authority.lastIndexOf('@');
      const hostPort = atIdx >= 0 ? authority.slice(atIdx + 1) : authority;
      const rawHost = hostPort.startsWith('[')
        ? hostPort
        : hostPort.split(':', 1)[0];
      candidates.push(normalizeHost(rawHost));
    }
  }

  for (const h of candidates) {
    if (!h) continue;
    if (h.includes(':')) return true;
    const parts = h.split('.');
    if (parts.length >= 1 && parts.length <= 4 && parts.every(isNumericIpv4Label)) {
      return true;
    }
  }
  return false;
}

/**
 * Full `LinkSafety.swift` parity check:
 * - Zero-width/bidi format scalar stripping on visible text before mismatch check
 * - Punycode (`xn--`), non-ASCII Unicode IDN labels, and `%`-encoded hosts
 * - Shorthand/octal/hex/dotted IPv4 & IPv6 raw IP hosts
 * - Unsafe non-http(s)/mailto schemes
 */
export function checkHardenedLinkSafety(
  shown: string | null | undefined,
  rawUrl: string
): LinkWarning | null {
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.startsWith('#')) return null;

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return checkLinkSafety(shown, rawUrl);
  }

  const scheme = parsed.protocol.replace(/:$/, '').toLowerCase();
  if (scheme === 'mailto') return null;

  if (scheme !== 'http' && scheme !== 'https') {
    return {
      realHost: scheme,
      shownHost: null,
      url: trimmed,
      reason: 'unsafeScheme',
      sentence: `This link uses the unsafe "${scheme}:" scheme and will not be opened automatically.`,
    };
  }

  const host = normalizeHost(parsed.hostname);
  if (!host) return null;

  const shownHost = shown ? hardenedShownHostInWords(shown) : null;
  if (shownHost && registrableDomain(shownHost) !== registrableDomain(host)) {
    return {
      realHost: host,
      shownHost,
      url: trimmed,
      reason: 'mismatch',
      sentence: `This link goes to ${host}, not ${shownHost}.`,
    };
  }

  if (isSuspiciousIdnOrPunycode(host, trimmed)) {
    return {
      realHost: host,
      shownHost: null,
      url: trimmed,
      reason: 'punycode',
      sentence: `This link goes to ${host}, an address that is easy to mistake for another.`,
    };
  }

  if (isSuspiciousRawIp(host, trimmed)) {
    return {
      realHost: host,
      shownHost: null,
      url: trimmed,
      reason: 'rawIp',
      sentence: `This link goes to ${host}, an address that is easy to mistake for another.`,
    };
  }

  return null;
}

const ANCHOR_TAG_RE = /<a\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)<\/a\s*>/gi;

function decodeHtmlText(html: string): string {
  return html
    .replace(/<[^>]+>/g, '')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/&#x([0-9a-f]+);/gi, (_m, hex: string) => {
      const code = parseInt(hex, 16);
      return Number.isFinite(code) ? String.fromCodePoint(code) : '';
    })
    .replace(/&#(\d+);/g, (_m, dec: string) => {
      const code = Number(dec);
      return Number.isFinite(code) ? String.fromCodePoint(code) : '';
    })
    .replace(/\s+/g, ' ')
    .trim();
}

export interface ParsedHtmlAnchor {
  readonly href: string;
  readonly text: string;
}

export function extractHtmlAnchors(html: string): ParsedHtmlAnchor[] {
  const anchors: ParsedHtmlAnchor[] = [];
  ANCHOR_TAG_RE.lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = ANCHOR_TAG_RE.exec(html)) !== null) {
    const attrs = match[1] ?? '';
    const innerText = decodeHtmlText(match[2] ?? '');
    const href = readTagAttribute('href', `<a ${attrs}>`);
    if (href) {
      anchors.push({ href: href.trim(), text: innerText });
    }
  }
  return anchors;
}

/** Scans email HTML for any link triggering hardened `LinkSafety` warnings. */
export function scanHardenedHtmlLinks(html: string): HtmlLinkWarning[] {
  const warnings: HtmlLinkWarning[] = [];
  const seen = new Set<string>();
  for (const anchor of extractHtmlAnchors(html)) {
    const warning = checkHardenedLinkSafety(anchor.text, anchor.href);
    if (warning) {
      const key = `${anchor.href}|${warning.reason}|${warning.shownHost ?? ''}`;
      if (seen.has(key)) continue;
      seen.add(key);
      warnings.push({ href: anchor.href, text: anchor.text, warning });
    }
  }
  return warnings;
}

/**
 * Resolves a clicked link URL (e.g. from Electron main-process `email-link-click` IPC) against
 * all sanitized HTML fragments in the open thread so anchor display-text mismatches are caught too.
 */
export function findLinkWarningForClickedUrl(
  url: string,
  htmlFragments: readonly string[]
): LinkWarning | null {
  const trimmed = url.trim();
  const normalizedTarget = (() => {
    try {
      return new URL(trimmed).toString();
    } catch {
      return trimmed;
    }
  })();

  for (const html of htmlFragments) {
    for (const anchor of extractHtmlAnchors(html)) {
      let anchorNorm = anchor.href;
      try {
        anchorNorm = new URL(anchor.href).toString();
      } catch {
        // Compare raw string
      }
      if (anchor.href === trimmed || anchorNorm === normalizedTarget) {
        const w = checkHardenedLinkSafety(anchor.text, trimmed);
        if (w) return w;
      }
    }
  }

  return checkHardenedLinkSafety(null, trimmed);
}
