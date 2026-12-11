// Safe email HTML sanitizer, open-tracker pixel stripper (Trackers.swift), remote image blocker, and phishing LinkSafety checker (LinkSafety.swift).

// MARK: - Tracker Pixel Stripping (Sources/WoozyMail/Trackers.swift)

export interface TrackerStripResult {
  html: string;
  count: number;
}

const IMAGE_TAG_RE = /<img\b(?:[^>"']|"[^"]*"|'[^']*')*>/gi;
const DISPLAY_NONE_RE = /(^|;)\s*display\s*:\s*none\b/i;
const VISIBILITY_HIDDEN_RE = /(^|;)\s*visibility\s*:\s*hidden\b/i;
const OPACITY_ZERO_RE = /(^|;)\s*opacity\s*:\s*0(\.0+)?\s*(;|!|$)/i;
const CSS_WIDTH_RE = /(^|;)\s*width\s*:\s*[^;]+/i;
const CSS_HEIGHT_RE = /(^|;)\s*height\s*:\s*[^;]+/i;
const CSS_PIXEL_VALUE_RE = /^\d+(\.\d+)?(px)?$/i;

const KNOWN_TRACKER_HOSTS: ReadonlyArray<{ host: string; paths: readonly string[] }> = [
  { host: 'sendgrid.net', paths: ['/wf/open', '/trk'] },
  { host: 'list-manage.com', paths: ['/track/open'] },
  { host: 'mandrillapp.com', paths: ['/track/open'] },
  { host: 'mailchimp.com', paths: ['/track/open'] },
  { host: 'hubspotemail.net', paths: ['/e2t/o/', '/e1t/o/'] },
  { host: 'track.hubspot.com', paths: [] },
  { host: 'mailtrack.io', paths: [] },
  { host: 'yesware.com', paths: ['/t/', '/trk'] },
  { host: 'mailfoogae.appspot.com', paths: [] },
  { host: 'track.mixmax.com', paths: [] },
  { host: 'rs6.net', paths: ['/on.jsp'] },
  { host: 'klclick.com', paths: [] },
  { host: 'klaviyomail.com', paths: ['/open'] },
  { host: 'exacttarget.com', paths: ['/open.aspx'] },
  { host: 'pstmrk.it', paths: ['/open'] },
  { host: 'customeriomail.com', paths: ['/e/o/'] },
  { host: 'awstrack.me', paths: [] },
  { host: 'mjt.lu', paths: ['/oo/'] },
  { host: 'emltrk.com', paths: [] },
  { host: 'doubleclick.net', paths: [] },
  { host: 'google-analytics.com', paths: [] },
  { host: 'facebook.com', paths: ['/tr'] },
];

const PIXEL_PATH_RE =
  /(\/(track|tracking|trk|wf)\/open\b|\/open\.(gif|png)$|\/pixel\.gif$|\/openpixel|\/open-tracking)/i;

const ATTR_REGEX_CACHE = new Map<string, RegExp>();

/** Reads an HTML attribute value (quoted, single-quoted, or unquoted), matching whole attribute names only. */
export function readTagAttribute(name: string, tag: string): string | null {
  const key = name.toLowerCase();
  let regex = ATTR_REGEX_CACHE.get(key);
  if (!regex) {
    const escaped = key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    regex = new RegExp(
      `(?:^|[\\s/<])(?:(?<![\\w-])${escaped})\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'>]+))`,
      'i'
    );
    ATTR_REGEX_CACHE.set(key, regex);
  }
  const match = regex.exec(tag);
  if (!match) return null;
  return match[1] ?? match[2] ?? match[3] ?? null;
}

function parseWebUrl(source: string): URL | null {
  const text = source.trim();
  const lower = text.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://') && !lower.startsWith('//')) {
    return null;
  }
  const full = lower.startsWith('//') ? `https:${text}` : text;
  try {
    const url = new URL(full);
    return url.hostname ? url : null;
  } catch {
    return null;
  }
}

function htmlPixels(value: string | null): number | null {
  if (value === null) return null;
  const text = value.trim().toLowerCase();
  if (!text || text.endsWith('%')) return null;
  const cleaned = text.replace(/px$/i, '').trim();
  if (!/^\d+(\.\d+)?$/.test(cleaned)) return null;
  const parsed = Number(cleaned);
  return Number.isFinite(parsed) ? parsed : null;
}

function cssPixels(regex: RegExp, style: string): number | null {
  if (!style) return null;
  const match = regex.exec(style);
  if (!match) return null;
  const chunk = match[0].toLowerCase();
  const colonIdx = chunk.indexOf(':');
  if (colonIdx === -1) return null;
  const rawValue = chunk.slice(colonIdx + 1).trim();
  const cleaned = rawValue.replace(/!important/gi, '').trim();
  if (!CSS_PIXEL_VALUE_RE.test(cleaned)) return null;
  const parsed = Number(cleaned.replace(/px$/i, ''));
  return Number.isFinite(parsed) ? parsed : null;
}

function isHiddenImageTag(tag: string): boolean {
  const style = readTagAttribute('style', tag);
  if (!style) return false;
  return (
    DISPLAY_NONE_RE.test(style) ||
    VISIBILITY_HIDDEN_RE.test(style) ||
    OPACITY_ZERO_RE.test(style)
  );
}

/** True when both sides <= 1px, or either side is 0px. Inline style overrides HTML width/height attributes. */
function isTinyImageTag(tag: string): boolean {
  const style = readTagAttribute('style', tag) ?? '';
  const width = cssPixels(CSS_WIDTH_RE, style) ?? htmlPixels(readTagAttribute('width', tag));
  const height = cssPixels(CSS_HEIGHT_RE, style) ?? htmlPixels(readTagAttribute('height', tag));
  if (width === 0 || height === 0) return true;
  if (width !== null && height !== null) return width <= 1 && height <= 1;
  if (width !== null) return width <= 1;
  if (height !== null) return height <= 1;
  return false;
}

function startsPath(path: string, prefix: string): boolean {
  if (!path.startsWith(prefix)) return false;
  if (prefix.endsWith('/') || path.length === prefix.length) return true;
  const next = path[prefix.length];
  return !/[a-z0-9]/i.test(next);
}

function isKnownTrackerUrl(url: URL): boolean {
  const host = url.hostname.toLowerCase();
  const path = url.pathname.toLowerCase();
  for (const entry of KNOWN_TRACKER_HOSTS) {
    if (host === entry.host || host.endsWith(`.${entry.host}`)) {
      if (entry.paths.length === 0 || entry.paths.some((p) => startsPath(path, p))) {
        return true;
      }
    }
  }
  return PIXEL_PATH_RE.test(path);
}

/** True when an `<img>` tag is an external open-tracking pixel (Trackers.isTracker). */
export function isTrackerTag(tag: string): boolean {
  const source = readTagAttribute('src', tag);
  if (!source) return false;
  const url = parseWebUrl(source);
  if (!url) return false;
  if (isHiddenImageTag(tag) || isTinyImageTag(tag)) return true;
  return isKnownTrackerUrl(url);
}

/** Plain-English note shown in the reading pane privacy bar. */
export function trackerNote(count: number): string | null {
  if (count <= 0) return null;
  return count === 1 ? 'Blocked 1 tracker' : `Blocked ${count} trackers`;
}

/** Removes tracking pixel `<img>` tags and reports how many were stripped. */
export function stripTrackers(html: string): TrackerStripResult {
  if (!/<img\b/i.test(html)) {
    return { html, count: 0 };
  }
  let count = 0;
  const out = html.replace(IMAGE_TAG_RE, (tag) => {
    if (isTrackerTag(tag)) {
      count += 1;
      return '';
    }
    return tag;
  });
  return { html: out, count };
}

// MARK: - HTML Sanitization & Remote Image Blocking (BodyHTML.swift + Windows WebView)

export const MAX_RAW_HTML_BYTES = 1_500_000;

const DANGEROUS_BLOCK_PATTERNS: readonly RegExp[] = [
  /<script\b[\s\S]*?<\/script\s*>/gi,
  /<script\b[^>]*>/gi,
  /<(iframe|object|embed|applet|frame|frameset|noscript)\b[\s\S]*?<\/\1\s*>/gi,
  /<(iframe|object|embed|applet|frame|frameset)\b[^>]*>/gi,
  /<\/?form\b[^>]*>/gi,
  /<base\b[^>]*>/gi,
  /<link\b[^>]*>/gi,
  /<meta\b[^>]*http-equiv\s*=\s*["']?refresh[^>]*>/gi,
  // Strip inline event handlers (double-quoted, single-quoted, or unquoted)
  /\s+on[a-z]+\s*=\s*"[^"]*"/gi,
  /\s+on[a-z]+\s*=\s*'[^']*'/gi,
  /\s+on[a-z]+\s*=\s*[^\s"'=<>`]+/gi,
];

const QUOTE_ELEMENT_RE =
  /<[a-z][^>]*\b(class\s*=\s*["'][^"']*\b(gmail_quote|gmail_extra|yahoo_quoted)\b|type\s*=\s*["']?cite\b)/i;

const WEB_PICTURE_RE =
  /(<(img|source|input)\b[^>]*\b(src|srcset|data-blocked-src)\s*=\s*["']?\s*(https?:|\/\/))|(url\(\s*["']?\s*(https?:|\/\/))|(\sbackground\s*=\s*["']?\s*(https?:|\/\/))/i;

const UNSAFE_URL_ATTR_RE =
  /\b(href|src|action|formaction|xlink:href)\s*=\s*(?:"\s*(?:javascript|vbscript|data\s*:\s*text\/html)[^"]*"|'\s*(?:javascript|vbscript|data\s*:\s*text\/html)[^']*'|(?:javascript|vbscript|data\s*:\s*text\/html)[^\s"'=<>`]+)/gi;

/** Exact trusted CSP document prefix produced by `BodyHTML.document(for:)` and `sanitizeEmailHtml()`. */
export const TRUSTED_BODY_HTML_PREFIX_RE =
  /^<!doctype html><html><head><meta charset="utf-8">\r?\n<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src (?:https: )?data:; style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'">/i;

/** Strips active tags (`<script>`, `<iframe>`, `<noscript>`, etc.), inline `on*` handlers, and unsafe URI schemes. */
export function stripDangerousHtmlMarkup(html: string): string {
  let out = html;
  for (const pattern of DANGEROUS_BLOCK_PATTERNS) {
    out = out.replace(pattern, '');
  }
  return out.replace(UNSAFE_URL_ATTR_RE, '$1="#"');
}

/**
 * Unconditionally strips any sender-supplied `target=` and `rel=` attributes from every `<a ...>`
 * tag and enforces `target="_blank" rel="noopener noreferrer"` so email links can never navigate
 * the reading-pane iframe itself (`target="_self"` / `data:text/html,...`).
 */
export function enforceSafeAnchorTargets(html: string): string {
  return html.replace(/<a\b((?:[^>"']|"[^"]*"|'[^']*')*)>/gi, (_full, attrs: string) => {
    const cleaned = attrs
      .replace(/\s+target\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+)/gi, '')
      .replace(/\s+rel\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+)/gi, '');
    return `<a${cleaned} target="_blank" rel="noopener noreferrer">`;
  });
}

const REMOTE_IMG_SRC_RE =
  /(<img\b(?:[^>"']|"[^"]*"|'[^']*')*?)(\b(?<![\w-])src\s*=\s*)(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/gi;

const REMOTE_IMG_SRCSET_RE =
  /(<(?:img|source)\b(?:[^>"']|"[^"]*"|'[^']*')*?)(\b(?<![\w-])srcset\s*=\s*)(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/gi;

const REMOTE_BG_URL_RE =
  /url\(\s*(?:"((?:https?:|\/\/)[^"]*)"|'((?:https?:|\/\/)[^']*)'|((?:https?:|\/\/)[^)\s]+))\s*\)/gi;

const REMOTE_BG_ATTR_RE =
  /(\sbackground\s*=\s*)(?:"((?:https?:|\/\/)[^"]*)"|'((?:https?:|\/\/)[^']*)'|((?:https?:|\/\/)[^\s"'>]+))/gi;

/** Matches BodyHTML.isDesigned: 3+ layout tables combined with images or background styling. */
export function isDesignedEmailHtml(html: string): boolean {
  const tableMatches = html.match(/<table\b/gi);
  if (!tableMatches || tableMatches.length < 3) return false;
  return /<img\b/i.test(html) || /\bbgcolor\b/i.test(html) || /\bbackground\b/i.test(html);
}

/** True when the email references remote web pictures (after tracker stripping). */
export function hasWebPictures(html: string): boolean {
  const stripped = stripTrackers(html).html;
  return WEB_PICTURE_RE.test(stripped);
}

function isRemoteUrlValue(val: string): boolean {
  const trimmed = val.trim().toLowerCase();
  return trimmed.startsWith('http://') || trimmed.startsWith('https://') || trimmed.startsWith('//');
}

function escapeAttrDouble(val: string): string {
  return val.replace(/&/g, '&amp;').replace(/"/g, '&quot;');
}

/**
 * Rewrites remote image `src` / `srcset` attributes to `data-blocked-src` / `data-blocked-srcset`
 * so zero network requests happen until the user explicitly clicks "Load images".
 */
export function blockRemoteImages(html: string): { html: string; blockedCount: number } {
  let blockedCount = 0;

  let out = html.replace(
    REMOTE_IMG_SRC_RE,
    (full, prefix: string, _attr: string, dq?: string, sq?: string, uq?: string) => {
      const value = dq ?? sq ?? uq ?? '';
      if (!isRemoteUrlValue(value)) return full;
      blockedCount += 1;
      return `${prefix}data-blocked-src="${escapeAttrDouble(value.trim())}"`;
    }
  );

  out = out.replace(
    REMOTE_IMG_SRCSET_RE,
    (full, prefix: string, _attr: string, dq?: string, sq?: string, uq?: string) => {
      const value = dq ?? sq ?? uq ?? '';
      if (!/(https?:|\/\/)/i.test(value)) return full;
      blockedCount += 1;
      return `${prefix}data-blocked-srcset="${escapeAttrDouble(value.trim())}"`;
    }
  );

  out = out.replace(REMOTE_BG_URL_RE, () => {
    blockedCount += 1;
    return 'none';
  });

  out = out.replace(REMOTE_BG_ATTR_RE, (_full, _prefix: string, dq?: string, sq?: string, uq?: string) => {
    const value = dq ?? sq ?? uq ?? '';
    blockedCount += 1;
    return ` data-blocked-background="${escapeAttrDouble(value.trim())}"`;
  });

  return { html: out, blockedCount };
}

/** Restores previously blocked remote images (`data-blocked-src` -> `src`) after explicit user click. */
export function restoreBlockedImages(html: string): string {
  let out = html.replace(/\bdata-blocked-src\s*=\s*"([^"]*)"/gi, 'src="$1"');
  out = out.replace(/\bdata-blocked-srcset\s*=\s*"([^"]*)"/gi, 'srcset="$1"');
  out = out.replace(/\bdata-blocked-background\s*=\s*"([^"]*)"/gi, 'background="$1"');
  out = out.replace("img-src data:", "img-src https: data:");
  return out;
}

export interface SanitizeEmailOptions {
  /** Whether to remove tracking pixels (default true). */
  blockTrackers?: boolean;
  /** Whether remote images may load (default false -> rewrites `src` to `data-blocked-src`). */
  loadRemoteImages?: boolean;
  /** Whether to show quoted reply sections (default false). */
  showQuotes?: boolean;
}

export interface SanitizedEmailResult {
  /** Safe sanitized HTML body fragment (no `<script>`, `<iframe>`, `<form>`, event handlers, or dangerous URLs). */
  sanitizedBody: string;
  /** Complete CSP-locked HTML document suitable for a sandboxed iframe/WebView (`sandbox=""`). */
  documentHtml: string;
  /** Number of open-tracking pixels stripped. */
  trackersBlocked: number;
  /** Human note ("Blocked N trackers") or null. */
  trackerNote: string | null;
  /** Number of remote images rewritten to `data-blocked-src`. */
  blockedImageCount: number;
  /** True when layout tables + images/backgrounds indicate a designed HTML email. */
  isDesigned: boolean;
  /** True when remote web pictures exist in the message. */
  hasWebPictures: boolean;
  /** True when quoted reply content is hidden behind a toggle. */
  hidesQuotes: boolean;
  /** Any suspicious/phishing links detected inside the sanitized HTML. */
  linkWarnings: HtmlLinkWarning[];
}

export const QUOTE_SELECTORS = [
  '.gmail_quote',
  '.gmail_extra',
  '.yahoo_quoted',
  'blockquote[type=cite]',
] as const;

/**
 * Sanitizes untrusted email HTML strictly per SECURITY.md and BodyHTML.swift:
 * 1. Strips active tags (`script`, `iframe`, `object`, `embed`, `form`, `base`, `link`, meta refresh) & inline `on*` handlers.
 * 2. Neutralizes `javascript:`, `vbscript:`, and `data:text/html` URLs.
 * 3. Strips tracking pixels via `stripTrackers` (unless disabled).
 * 4. Rewrites remote image `src` to `data-blocked-src` when `loadRemoteImages` is false.
 * 5. Wraps in a strict CSP-locked document (`default-src 'none'`).
 */
export function sanitizeEmailHtml(
  rawHtml: string,
  options: SanitizeEmailOptions = {}
): SanitizedEmailResult {
  const blockTrackers = options.blockTrackers ?? true;
  const loadRemoteImages = options.loadRemoteImages ?? false;
  const showQuotes = options.showQuotes ?? false;

  const isDesigned = isDesignedEmailHtml(rawHtml);

  let body = stripDangerousHtmlMarkup(rawHtml);

  let trackersBlocked = 0;
  if (blockTrackers) {
    const stripped = stripTrackers(body);
    body = stripped.html;
    trackersBlocked = stripped.count;
  }

  const webPicturesPresent = WEB_PICTURE_RE.test(body);

  let blockedImageCount = 0;
  if (!loadRemoteImages) {
    const blocked = blockRemoteImages(body);
    body = blocked.html;
    blockedImageCount = blocked.blockedCount;
  }

  const isForward = /forwarded message/i.test(body);
  const hidesQuotes = !isForward && !showQuotes && QUOTE_ELEMENT_RE.test(body);
  const quoteRule =
    !isForward && !showQuotes
      ? `html:not(.wm-quotes) :is(${QUOTE_SELECTORS.join(', ')}) { display: none !important; }`
      : '';

  const imgSrcCsp = loadRemoteImages ? 'img-src https: data:' : 'img-src data:';
  const blockedImgRule = !loadRemoteImages
    ? 'img[data-blocked-src] { display: none !important; }'
    : '';
  const documentHtml = [
    '<!doctype html><html><head><meta charset="utf-8">',
    `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; ${imgSrcCsp}; style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'">`,
    '<meta name="color-scheme" content="light only">',
    '<style>',
    'html, body { margin: 0; padding: 0; background: #ffffff; color: #1c1c1e; color-scheme: light only; }',
    'body { padding: 16px; font: 15px/1.5 -apple-system, "SF Pro Text", "Segoe UI", "Helvetica Neue", system-ui, sans-serif; overflow-wrap: break-word; word-wrap: break-word; }',
    'img { max-width: 100% !important; height: auto; }',
    blockedImgRule,
    'table { max-width: 100% !important; }',
    'a { color: #1f5fd1; }',
    quoteRule,
    '</style></head><body>',
    body,
    '</body></html>',
  ].join('\n');

  const linkWarnings = scanHtmlLinks(body);

  return {
    sanitizedBody: body,
    documentHtml,
    trackersBlocked,
    trackerNote: trackerNote(trackersBlocked),
    blockedImageCount,
    isDesigned,
    hasWebPictures: webPicturesPresent,
    hidesQuotes,
    linkWarnings,
  };
}

// MARK: - LinkSafety Phishing Detector (Sources/WoozyMail/LinkSafety.swift)

export type LinkWarningReason = 'mismatch' | 'punycode' | 'rawIp' | 'unsafeScheme';

export interface LinkWarning {
  realHost: string;
  shownHost: string | null;
  url: string;
  reason: LinkWarningReason;
  /** Human-readable warning matching LinkSafety.swift. */
  sentence: string;
}

export interface HtmlLinkWarning {
  href: string;
  text: string;
  warning: LinkWarning;
}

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

const COUNTRY_SECOND_LEVELS = new Set([
  'co',
  'com',
  'org',
  'net',
  'gov',
  'edu',
  'ac',
  'ne',
  'or',
  'go',
  'gv',
  'sch',
]);

function normaliseHost(host: string): string {
  let h = host.toLowerCase();
  while (h.endsWith('.')) {
    h = h.slice(0, -1);
  }
  if (h.startsWith('[')) {
    const close = h.indexOf(']');
    if (close > 0) return h.slice(1, close);
  }
  return h;
}

/**
 * The real host a browser connects to: lowercased, no port, no trailing dot, never userinfo before `@`
 * (so `https://example.com@evil.example.org/` resolves to `evil.example.org`).
 */
export function realHostOfUrl(rawUrl: string): string | null {
  try {
    const parsed = new URL(rawUrl.trim());
    if (!parsed.hostname) return null;
    return normaliseHost(parsed.hostname);
  } catch {
    return null;
  }
}

/**
 * Extracts a domain named by link display text ("example.com", "https://bank.com/login").
 * Ordinary prose ("Click here", "Mr. Smith", "v2.0") and filenames ("report.pdf") return null.
 */
export function shownHostInWords(words: string): string | null {
  let text = words.trim();
  if (!text || text.length > 200 || /\s/.test(text)) return null;
  text = text.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, '');
  const atIdx = text.indexOf('@');
  const slashIdx = text.indexOf('/');
  if (atIdx !== -1 && (slashIdx === -1 || atIdx < slashIdx)) {
    // Only strip userinfo if it looks like a URL with slash, matching LinkSafety.swift:46
    if (slashIdx !== -1 && atIdx < slashIdx) {
      text = text.slice(atIdx + 1);
    } else {
      // Bare email address like "sam@example.com" is not a URL display host
      return null;
    }
  }
  const hostPart = text.split(/[/?#:]/, 1)[0] ?? '';
  const host = normaliseHost(hostPart);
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

/** Registrable domain heuristic (handles ccTLD 2nd-level suffixes like co.uk, com.au, ac.nz). */
export function registrableDomain(host: string): string {
  const labels = normaliseHost(host).split('.').filter(Boolean);
  if (labels.length <= 2) return labels.join('.');
  const last = labels[labels.length - 1];
  const second = labels[labels.length - 2];
  const isCountryEnding = last.length === 2 && COUNTRY_SECOND_LEVELS.has(second);
  return labels.slice(-(isCountryEnding ? 3 : 2)).join('.');
}

export function isPunycodeHost(host: string): boolean {
  return normaliseHost(host)
    .split('.')
    .some((label) => label.startsWith('xn--'));
}

/** Detects dotted IPv4, single-number decimal IP, hex IP (`0x...`), or IPv6 (`:`). */
export function isRawIpHost(host: string): boolean {
  const h = normaliseHost(host);
  if (!h) return false;
  if (h.includes(':')) return true;
  const parts = h.split('.');
  if (parts.length === 4 && parts.every((p) => p.length > 0 && /^\d+$/.test(p))) {
    return true;
  }
  if (/^\d+$/.test(h)) return true;
  if (h.startsWith('0x') && h.length > 2 && /^[0-9a-f]+$/i.test(h.slice(2))) {
    return true;
  }
  return false;
}

/**
 * Checks whether clicking a link should pause and warn the user (LinkSafety.warning).
 * - `mailto:` is never flagged.
 * - Non-`http`/`https` schemes (e.g. `javascript:`, `file:`, `ms-msdt:`) are flagged as unsafe.
 * - Display-text/href registrable-domain mismatch is flagged.
 * - Punycode (`xn--`) and raw IP hosts are flagged.
 */
export function checkLinkSafety(
  shown: string | null | undefined,
  rawUrl: string
): LinkWarning | null {
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.startsWith('#')) return null;

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return null;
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

  const host = normaliseHost(parsed.hostname);
  if (!host) return null;

  const shownHost = shown ? shownHostInWords(shown) : null;
  if (shownHost && registrableDomain(shownHost) !== registrableDomain(host)) {
    return {
      realHost: host,
      shownHost,
      url: trimmed,
      reason: 'mismatch',
      sentence: `This link goes to ${host}, not ${shownHost}.`,
    };
  }

  if (isPunycodeHost(host)) {
    return {
      realHost: host,
      shownHost: null,
      url: trimmed,
      reason: 'punycode',
      sentence: `This link goes to ${host}, an address that is easy to mistake for another.`,
    };
  }

  // Raw IP check also inspects raw hostname before WHATWG URL normalizes decimal/hex IP to dotted IPv4
  if (isRawIpHost(host)) {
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

/** Short hover status line ("example.com/sale/winter…") matching LinkSafety.hoverLine. */
export function linkHoverLine(rawUrl: string, limit = 64): string {
  const trimmed = rawUrl.trim();
  try {
    const parsed = new URL(trimmed);
    const scheme = parsed.protocol.replace(/:$/, '').toLowerCase();
    if (scheme === 'mailto') {
      const addr = trimmed.slice(7).split('?', 1)[0] ?? '';
      return `mailto:${addr}`;
    }
    if (scheme !== 'http' && scheme !== 'https') {
      return trimmed.length <= limit ? trimmed : `${trimmed.slice(0, limit - 1)}…`;
    }
    const host = normaliseHost(parsed.hostname);
    let path = parsed.pathname === '/' ? '' : parsed.pathname;
    try {
      path = decodeURIComponent(path);
    } catch {
      // Keep raw path on malformed percent encoding.
    }
    const line = `${host}${path}${parsed.search ? '?…' : ''}`;
    return line.length <= limit ? line : `${line.slice(0, limit - 1)}…`;
  } catch {
    return trimmed.length <= limit ? trimmed : `${trimmed.slice(0, limit - 1)}…`;
  }
}

const ANCHOR_TAG_RE = /<a\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)<\/a\s*>/gi;

function stripHtmlTags(html: string): string {
  return html
    .replace(/<[^>]+>/g, '')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/\s+/g, ' ')
    .trim();
}

/** Scans sanitized HTML for anchor tags that trigger a LinkSafety warning. */
export function scanHtmlLinks(html: string): HtmlLinkWarning[] {
  const warnings: HtmlLinkWarning[] = [];
  ANCHOR_TAG_RE.lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = ANCHOR_TAG_RE.exec(html)) !== null) {
    const attrs = match[1] ?? '';
    const innerText = stripHtmlTags(match[2] ?? '');
    const href = readTagAttribute('href', `<a ${attrs}>`);
    if (!href) continue;
    const warning = checkLinkSafety(innerText, href);
    if (warning) {
      warnings.push({ href, text: innerText, warning });
    }
  }
  return warnings;
}
