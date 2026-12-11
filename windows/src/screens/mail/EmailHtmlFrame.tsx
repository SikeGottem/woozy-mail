// Sandboxed email HTML iframe viewer (strict CSP, remote images blocked by default, tracker badge, plain-text toggle, and safe link inspection banner).
import React, { useMemo, useState } from 'react';
import { EyeOff, ImageOff, ShieldAlert } from 'lucide-react';
import { InfoCard, TextButton } from '../../components/ui';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, SPACE } from '../../theme/types';
import type { MailMessage, SanitizedMessageHtml } from '../../types/models';
import {
  blockRemoteImages,
  checkLinkSafety,
  enforceSafeAnchorTargets,
  linkHoverLine,
  restoreBlockedImages,
  sanitizeEmailHtml,
  scanHtmlLinks,
  stripDangerousHtmlMarkup,
  stripTrackers,
  TRUSTED_BODY_HTML_PREFIX_RE,
  type HtmlLinkWarning,
  type LinkWarning,
} from '../../utils/htmlSanitizer';
import { openExternalUrlSafely } from './mailHelpers';

export interface EmailHtmlFrameProps {
  readonly threadKey: string;
  readonly message: MailMessage;
  readonly messageHtml?: SanitizedMessageHtml | null;
  readonly plainTextMode: boolean;
  readonly onTogglePlainText: () => void;
  readonly remoteImagesLoaded: boolean;
  readonly onLoadRemoteImages: () => void;
  /** Respect Settings › Mail › Block tracking pixels (defaults to true). */
  readonly blockTrackers?: boolean;
  readonly onInspectLink?: (warning: LinkWarning) => void;
  readonly onHoverLink?: (hoverText: string | null) => void;
}

const URL_TOKEN_RE = /(https?:\/\/[^\s<>()]+[^\s<>().,;:!?"'])/gi;

function estimateIframeHeight(
  html: string,
  isDesigned: boolean,
  remoteImagesLoaded: boolean
): number {
  const plainLen = html.replace(/<style[\s\S]*?<\/style>/gi, '').replace(/<[^>]+>/g, ' ').trim().length;
  const imgMatches = html.match(/<img\b[^>]*>/gi) ?? [];
  let imgHeight = 0;
  for (const tag of imgMatches) {
    // Blocked remote images are hidden via CSS until loaded, so do not reserve void height for them.
    if (!remoteImagesLoaded && /\bdata-blocked-src\s*=/i.test(tag)) {
      continue;
    }
    if (!/\bsrc\s*=/i.test(tag)) {
      continue;
    }
    const hMatch = /\bheight\s*=\s*["']?(\d+)/i.exec(tag);
    imgHeight += hMatch ? Math.min(360, Number(hMatch[1]) || 160) : 140;
  }
  const brCount = (html.match(/<(br|p|tr|div|li|h[1-6])\b/gi) ?? []).length;
  const textLines = Math.ceil(plainLen / 72);
  const estimated = Math.round(
    84 + Math.max(textLines * 22, brCount * 22) + imgHeight + (isDesigned ? 56 : 0)
  );
  return Math.min(720, Math.max(180, estimated));
}

function splitQuotedPlainText(text: string): { main: string; quoted: string | null } {
  const lines = text.split(/\r?\n/);
  const quoteIdx = lines.findIndex((line) => {
    const t = line.trim();
    return (
      t.startsWith('>') ||
      /^On .+ wrote:$/i.test(t) ||
      t.startsWith('-----Original Message-----')
    );
  });
  if (quoteIdx <= 0) return { main: text, quoted: null };
  const main = lines.slice(0, quoteIdx).join('\n').trimEnd();
  const quoted = lines.slice(quoteIdx).join('\n').trim();
  if (!main || !quoted) return { main: text, quoted: null };
  return { main, quoted };
}

function PlainTextBody({
  text,
  quotedText,
  onInspectLink,
  onHoverLink,
}: {
  readonly text: string;
  readonly quotedText: string | null;
  readonly onInspectLink?: (warning: LinkWarning) => void;
  readonly onHoverLink?: (hoverText: string | null) => void;
}): React.ReactElement {
  const ink = useInk();
  const [showQuoted, setShowQuoted] = useState(false);
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const split = useMemo(() => {
    if (quotedText && quotedText.trim().length > 0) {
      return { main: text, quoted: quotedText.trim() };
    }
    return splitQuotedPlainText(text);
  }, [text, quotedText]);

  const renderLineWithLinks = (content: string): React.ReactNode[] => {
    const parts = content.split(URL_TOKEN_RE);
    return parts.map((part, idx) => {
      if (!/^https?:\/\//i.test(part)) {
        return <React.Fragment key={idx}>{part}</React.Fragment>;
      }
      const warning = checkLinkSafety(part, part);
      const hoverLabel = linkHoverLine(part);
      return (
        <a
          key={idx}
          href={part}
          rel="noopener noreferrer"
          title={hoverLabel}
          onMouseEnter={() => onHoverLink?.(hoverLabel)}
          onMouseLeave={() => onHoverLink?.(null)}
          onClick={(e) => {
            e.preventDefault();
            if (warning) {
              onInspectLink?.(warning);
            } else {
              void openExternalUrlSafely(part);
            }
          }}
          style={{
            color: rgbaToCss(warning ? ink.amber : ink.accentText),
            textDecoration: 'underline',
            textUnderlineOffset: 3,
            wordBreak: 'break-all',
          }}
        >
          {part}
        </a>
      );
    });
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
      <div
        style={{
          fontFamily: bodyTypo.fontFamily,
          fontSize: bodyTypo.fontSizePx,
          fontWeight: bodyTypo.fontWeight,
          lineHeight: '1.6',
          color: rgbaToCss(ink.primary),
          whiteSpace: 'pre-wrap',
          overflowWrap: 'break-word',
          userSelect: 'text',
        }}
      >
        {renderLineWithLinks(split.main)}
      </div>

      {split.quoted && (
        <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-start', gap: SPACE.xs }}>
          <TextButton
            title={showQuoted ? 'Hide quoted text' : 'Show quoted text'}
            tone="quiet"
            onClick={() => setShowQuoted((v) => !v)}
          />
          {showQuoted && (
            <div
              style={{
                width: '100%',
                paddingLeft: SPACE.m,
                borderLeft: `2px solid ${rgbaToCss(ink.rule)}`,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
                whiteSpace: 'pre-wrap',
                overflowWrap: 'break-word',
                userSelect: 'text',
              }}
            >
              {split.quoted}
            </div>
          )}
        </div>
      )}
    </div>
  );
}

/**
 * Renders an email message safely:
 * - Strict sandboxed `<iframe sandbox="allow-popups allow-popups-to-escape-sandbox" srcDoc={...}>` with CSP `default-src 'none'`.
 * - Remote images blocked by default with `"Images hidden · Load images"` banner.
 * - Tracker count badge (`"2 trackers blocked"`).
 * - Safe link inspection banner on suspicious/mismatched/punycode/raw-IP/unsafe-scheme links.
 * - Clean `Show plain text` / `Show original` toggle.
 */
export function EmailHtmlFrame({
  threadKey,
  message,
  messageHtml,
  plainTextMode,
  onTogglePlainText,
  remoteImagesLoaded,
  onLoadRemoteImages,
  blockTrackers = true,
  onInspectLink,
  onHoverLink,
}: EmailHtmlFrameProps): React.ReactElement {
  const ink = useInk();
  const [showQuotes, setShowQuotes] = useState(false);
  const [expanded, setExpanded] = useState(false);

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'label');

  const prepared = useMemo(() => {
    if (!messageHtml?.sanitizedHtml) return null;

    const raw = messageHtml.sanitizedHtml;
    const hasTrustedCsp = TRUSTED_BODY_HTML_PREFIX_RE.test(raw);

    let documentHtml: string;
    let trackersBlocked = messageHtml.trackersBlocked ?? 0;
    let blockedImageCount = messageHtml.blockedImageCount ?? 0;
    let hasWebPictures = messageHtml.hasWebPictures;
    let hidesQuotes = messageHtml.hidesQuotes;
    let isDesigned = messageHtml.isDesigned;
    let linkWarnings: HtmlLinkWarning[];

    if (hasTrustedCsp) {
      // Defense-in-depth on Bridge BodyHTML documents: always run tracker-domain stripping,
      // unsafe-URI / unquoted-handler / <noscript> scrubbing, and strict remote-image blocking.
      const bodyOpenMatch = /<body\b[^>]*>/i.exec(raw);
      let hardened: string;
      if (bodyOpenMatch) {
        const splitAt = bodyOpenMatch.index + bodyOpenMatch[0].length;
        const headPart = raw.slice(0, splitAt);
        const bodyPart = raw.slice(splitAt);
        linkWarnings = scanHtmlLinks(bodyPart);
        const cleanedMarkup = stripDangerousHtmlMarkup(bodyPart);
        if (blockTrackers) {
          const trackerResult = stripTrackers(cleanedMarkup);
          trackersBlocked = Math.max(trackersBlocked, trackerResult.count);
          hardened = headPart + trackerResult.html;
        } else {
          trackersBlocked = 0;
          hardened = headPart + cleanedMarkup;
        }
      } else {
        linkWarnings = scanHtmlLinks(raw);
        const cleanedMarkup = stripDangerousHtmlMarkup(raw);
        if (blockTrackers) {
          const trackerResult = stripTrackers(cleanedMarkup);
          trackersBlocked = Math.max(trackersBlocked, trackerResult.count);
          hardened = trackerResult.html;
        } else {
          trackersBlocked = 0;
          hardened = cleanedMarkup;
        }
      }

      if (remoteImagesLoaded) {
        documentHtml = restoreBlockedImages(hardened);
        blockedImageCount = 0;
      } else {
        const blocked = blockRemoteImages(hardened);
        let blockedDoc = blocked.html.replace(/img-src\s+https:\s+data:/gi, 'img-src data:');
        if (!/img\[data-blocked-src\]/i.test(blockedDoc)) {
          const hideRule = '<style>img[data-blocked-src]{display:none !important;}</style>';
          blockedDoc = /<\/head>/i.test(blockedDoc)
            ? blockedDoc.replace(/<\/head>/i, `${hideRule}</head>`)
            : `${hideRule}${blockedDoc}`;
        }
        documentHtml = blockedDoc;
        blockedImageCount = Math.max(blockedImageCount, blocked.blockedCount);
        if (blocked.blockedCount > 0) hasWebPictures = true;
      }
      if (showQuotes) {
        documentHtml = documentHtml.replace(/<html\b([^>]*)>/i, '<html$1 class="wm-quotes">');
      }
    } else {
      const sanitized = sanitizeEmailHtml(raw, {
        blockTrackers,
        loadRemoteImages: remoteImagesLoaded,
        showQuotes,
      });
      documentHtml = sanitized.documentHtml;
      trackersBlocked = blockTrackers ? Math.max(trackersBlocked, sanitized.trackersBlocked) : 0;
      blockedImageCount = sanitized.blockedImageCount;
      hasWebPictures = hasWebPictures || sanitized.hasWebPictures;
      hidesQuotes = hidesQuotes || sanitized.hidesQuotes;
      isDesigned = isDesigned || sanitized.isDesigned;
      linkWarnings = sanitized.linkWarnings;
    }

    // Unconditionally strip sender target=/rel= attributes and force target="_blank" rel="noopener noreferrer"
    const safeSrcDoc = enforceSafeAnchorTargets(documentHtml);

    return {
      documentHtml: safeSrcDoc,
      trackersBlocked,
      blockedImageCount,
      hasWebPictures,
      hidesQuotes,
      isDesigned,
      linkWarnings,
      estimatedHeight: estimateIframeHeight(safeSrcDoc, isDesigned, remoteImagesLoaded),
    };
  }, [messageHtml, remoteImagesLoaded, blockTrackers, showQuotes]);

  // Also check plain text for suspicious links so plain-text mode never drops safety warnings
  const plainTextWarnings = useMemo(() => {
    const found: HtmlLinkWarning[] = [];
    const seen = new Set<string>();
    const matches = message.bodyText.match(URL_TOKEN_RE) ?? [];
    for (const url of matches) {
      if (seen.has(url)) continue;
      seen.add(url);
      const warning = checkLinkSafety(url, url);
      if (warning) found.push({ href: url, text: url, warning });
    }
    return found;
  }, [message.bodyText]);

  const activeWarnings =
    prepared && !plainTextMode ? prepared.linkWarnings : plainTextWarnings;

  const hasHtml = Boolean(prepared);
  const showImagesBanner =
    Boolean(prepared) &&
    !plainTextMode &&
    !remoteImagesLoaded &&
    (prepared!.hasWebPictures || prepared!.blockedImageCount > 0);
  const trackersCount = prepared?.trackersBlocked ?? 0;

  return (
    <div
      data-testid={`email-message-viewer-${message.id}`}
      data-thread-key={threadKey}
      style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}
    >
      {/* Privacy bar: remote images banner, tracker count badge, and plain-text / HTML toggle */}
      {hasHtml && (
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: SPACE.m,
            minHeight: HEIGHT.compact,
          }}
        >
          {showImagesBanner && (
            <div
              role="status"
              data-testid="remote-images-banner"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: SPACE.s,
                paddingLeft: SPACE.s,
                paddingRight: SPACE.m,
                minHeight: HEIGHT.compact,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
                color: rgbaToCss(ink.secondary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
              }}
            >
              <ImageOff size={13} strokeWidth={1.75} aria-hidden="true" />
              <span>Images hidden</span>
              <span aria-hidden="true">·</span>
              <TextButton
                title="Load images"
                tone="accent"
                help="Allow remote images to load for this email"
                onClick={onLoadRemoteImages}
                style={{ marginLeft: 0, marginRight: -SPACE.xs }}
              />
            </div>
          )}

          {trackersCount > 0 && (
            <span
              data-testid="tracker-count-badge"
              title="Open-tracking pixels were stripped before displaying this email"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 5,
                minHeight: 24,
                paddingLeft: SPACE.s,
                paddingRight: SPACE.s,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(withAlpha(ink.green, ink.isDark ? 0.18 : 0.1)),
                color: rgbaToCss(ink.green),
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                fontWeight: 600,
                lineHeight: smallTypo.lineHeightCss,
              }}
            >
              <EyeOff size={12} strokeWidth={1.85} aria-hidden="true" />
              <span>
                {trackersCount === 1 ? '1 tracker blocked' : `${trackersCount} trackers blocked`}
              </span>
            </span>
          )}

          <div style={{ flex: 1 }} />

          {!plainTextMode && prepared?.hidesQuotes && (
            <TextButton
              title={showQuotes ? 'Hide quoted text' : 'Show quoted text'}
              tone="quiet"
              onClick={() => setShowQuotes((q) => !q)}
            />
          )}

          <TextButton
            title={plainTextMode ? 'Show original' : 'Show plain text'}
            tone="quiet"
            help={
              plainTextMode
                ? 'Switch to the formatted HTML version of this email'
                : 'Read this email as plain text without HTML layout'
            }
            onClick={onTogglePlainText}
          />
        </div>
      )}

      {/* Safe Link Inspection Banner for suspicious / mismatched / punycode / raw IP links */}
      {activeWarnings.length > 0 && (
        <InfoCard tone="amber" className="woozy-link-inspection-banner">
          <div
            data-testid="safe-link-banner"
            style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}
          >
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 6,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                fontWeight: 600,
                color: rgbaToCss(ink.amber),
              }}
            >
              <ShieldAlert size={14} strokeWidth={2} aria-hidden="true" />
              <span>
                {activeWarnings.length === 1
                  ? 'Suspicious link detected'
                  : `${activeWarnings.length} suspicious links detected`}
              </span>
            </div>

            {activeWarnings.map((item, idx) => (
              <div
                key={`${item.href}-${idx}`}
                style={{
                  display: 'flex',
                  alignItems: 'baseline',
                  justifyContent: 'space-between',
                  gap: SPACE.m,
                  flexWrap: 'wrap',
                }}
              >
                <span
                  style={{
                    flex: 1,
                    minWidth: 200,
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    lineHeight: noteTypo.lineHeightCss,
                    color: rgbaToCss(ink.primary),
                    userSelect: 'text',
                  }}
                >
                  {item.warning.sentence}
                </span>
                <TextButton
                  title="Inspect link"
                  tone="accent"
                  help="Review destination before opening"
                  onClick={() => onInspectLink?.(item.warning)}
                />
              </div>
            ))}
          </div>
        </InfoCard>
      )}

      {/* Sandboxed HTML iframe OR plain-text body */}
      {hasHtml && !plainTextMode && prepared ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          <div
            style={{
              width: '100%',
              borderRadius: ink.radius.card,
              overflow: 'hidden',
              border: ink.isDark ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}` : 'none',
              backgroundColor: '#FFFFFF',
            }}
          >
            <iframe
              title={`Email message from ${message.from.displayName}`}
              sandbox="allow-popups allow-popups-to-escape-sandbox"
              referrerPolicy="no-referrer"
              srcDoc={prepared.documentHtml}
              style={{
                display: 'block',
                width: '100%',
                height: expanded ? Math.max(prepared.estimatedHeight + 280, 680) : prepared.estimatedHeight,
                border: 'none',
                backgroundColor: '#FFFFFF',
              }}
            />
          </div>
          {prepared.estimatedHeight >= 460 && (
            <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
              <TextButton
                title={expanded ? 'Compact view' : 'Expand message'}
                tone="quiet"
                onClick={() => setExpanded((e) => !e)}
              />
            </div>
          )}
        </div>
      ) : (
        <PlainTextBody
          text={message.bodyText}
          quotedText={message.quotedText}
          onInspectLink={onInspectLink}
          onHoverLink={onHoverLink}
        />
      )}
    </div>
  );
}
