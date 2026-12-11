// Standalone clean light-mode Printable Email HTML builder & hidden-iframe print / PDF exporter mirroring Sources/WoozyMail/PrintEmail.swift.
import type { InboxRow, MailAddress, SanitizedMessageHtml } from '../../types/models';
import { QUOTE_SELECTORS, sanitizeEmailHtml } from '../../utils/htmlSanitizer';
import { formatFullTime, getWoozyPlatformApi } from './mailHelpers';

export interface PrintableEmailOptions {
  readonly plainText: boolean;
  readonly showQuotedByMsgId: Readonly<Record<string, boolean>> | ReadonlySet<string>;
  readonly allowWebPictures: boolean;
  readonly is24Hour: boolean;
  readonly now?: Date;
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function formatPerson(addr: MailAddress): string {
  const name = addr.name?.trim();
  return name ? `${name} <${addr.email}>` : addr.email;
}

function extractBodyContent(docHtml: string): string {
  const open = /<body\b[^>]*>/i.exec(docHtml);
  const closeIdx = docHtml.toLowerCase().lastIndexOf('</body>');
  if (open && closeIdx >= open.index + open[0].length) {
    return docHtml.slice(open.index + open[0].length, closeIdx);
  }
  return docHtml;
}

function isQuotedOpen(
  source: Readonly<Record<string, boolean>> | ReadonlySet<string>,
  messageId: string
): boolean {
  if (source instanceof Set) return source.has(messageId);
  return Boolean((source as Readonly<Record<string, boolean>>)[messageId]);
}

/**
 * Generates a safe, NTFS-friendly PDF filename capped at 80 characters, matching `PrintEmail.pdfName(for:)`.
 */
export function safePdfFilename(subject: string): string {
  const cleaned = subject
    .replace(/[<>:"/\\|?*\x00-\x1f\r\n\t]/g, ' ')
    .replace(/\s{2,}/g, ' ')
    .replace(/^[\s.]+|[\s.]+$/g, '')
    .slice(0, 80)
    .trim();
  return `${cleaned || 'Email'}.pdf`;
}

/**
 * Builds a clean standalone light-mode HTML document containing ONLY the open email thread
 * (subject header + every message oldest-first with From / To / Cc / Date), strict CSP, and `@media print` CSS.
 * Matches `Sources/WoozyMail/PrintEmail.swift:PrintPage.document`.
 */
export function buildPrintableEmailHtml(
  row: InboxRow,
  messagesHtml: Readonly<Record<string, SanitizedMessageHtml>>,
  opts: PrintableEmailOptions
): string {
  const now = opts.now ?? new Date();
  const imgSrc = opts.allowWebPictures ? 'https: data:' : 'data:';
  const csp = `default-src 'none'; img-src ${imgSrc}; style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'`;
  const quoteSelectors = QUOTE_SELECTORS.join(', ');
  const subject = row.thread.subject.trim() || '(no subject)';

  const messageBlocks: string[] = [];

  for (const msg of row.thread.messages) {
    const fromStr = msg.isFromMe ? 'You' : formatPerson(msg.from);
    const toStr = msg.to.map(formatPerson).join(', ');
    const ccStr = msg.cc.map(formatPerson).join(', ');
    const dateStr = formatFullTime(msg.date, now, opts.is24Hour);
    const showQuoted = isQuotedOpen(opts.showQuotedByMsgId, msg.id);

    const headLines = [
      `<div><b>From:</b> ${escapeHtml(fromStr)}</div>`,
      ...(toStr ? [`<div><b>To:</b> ${escapeHtml(toStr)}</div>`] : []),
      ...(ccStr ? [`<div><b>Cc:</b> ${escapeHtml(ccStr)}</div>`] : []),
      `<div><b>Date:</b> ${escapeHtml(dateStr)}</div>`,
    ].join('');

    const htmlRec = messagesHtml[msg.id];
    let bodyHtml: string;
    if (!opts.plainText && htmlRec?.sanitizedHtml) {
      const sanitized = sanitizeEmailHtml(htmlRec.sanitizedHtml, {
        blockTrackers: true,
        loadRemoteImages: opts.allowWebPictures,
        showQuotes: showQuoted,
      });
      const hidesQuotes = sanitized.hidesQuotes && !showQuoted;
      bodyHtml = `<div class="page${hidesQuotes ? ' hq' : ''}">${extractBodyContent(sanitized.documentHtml)}</div>`;
    } else {
      const quotedBlock =
        showQuoted && msg.quotedText
          ? `<div class="quoted">${escapeHtml(msg.quotedText)}</div>`
          : '';
      bodyHtml = `<div class="text">${escapeHtml(msg.bodyText)}</div>${quotedBlock}`;
    }

    messageBlocks.push(`<div class="msg"><div class="head">${headLines}</div>${bodyHtml}</div>`);
  }

  return [
    '<!doctype html><html><head><meta charset="utf-8">',
    `<title>${escapeHtml(subject)}</title>`,
    `<meta http-equiv="Content-Security-Policy" content="${csp}">`,
    '<meta name="color-scheme" content="light only">',
    '<style>',
    '@page { margin: 18mm; }',
    'html, body { margin: 0; padding: 0; background: #ffffff; color: #1c1c1e; color-scheme: light only; }',
    'body { padding: 20px; font: 12.5px/1.55 "Segoe UI", -apple-system, "Helvetica Neue", system-ui, sans-serif; word-wrap: break-word; }',
    'h1 { font-size: 18px; line-height: 1.3; margin: 0 0 16px; color: #1c1c1e; }',
    '.msg { margin: 0 0 22px; page-break-inside: avoid; }',
    '.msg + .msg { border-top: 1px solid #c8c8cc; padding-top: 16px; }',
    '.head { margin: 0 0 12px; color: #48484a; font-size: 12px; }',
    '.head b { color: #1c1c1e; font-weight: 600; }',
    '.text { white-space: pre-wrap; margin: 0; }',
    '.quoted { white-space: pre-wrap; margin: 12px 0 0; padding-left: 10px; border-left: 2px solid #c8c8cc; color: #636366; }',
    `.hq :is(${quoteSelectors}) { display: none !important; }`,
    'img { max-width: 100% !important; height: auto; }',
    'img[data-blocked-src] { display: none !important; }',
    'table { max-width: 100% !important; }',
    'a { color: #1f5fd1; }',
    '@media print { body { padding: 0; } }',
    '</style></head><body>',
    `<h1>${escapeHtml(subject)}</h1>`,
    messageBlocks.join('\n'),
    '</body></html>',
  ].join('\n');
}

/**
 * Prints ONLY the clean standalone email HTML document (NEVER the dark-mode app shell / NavRail / InboxPane).
 * Prefers a future Electron `printPage({ html, title })` signature if available, otherwise uses a clean
 * hidden print iframe whose `contentWindow.print()` prints solely the email document.
 */
export async function printEmailDocument(html: string, title: string): Promise<boolean> {
  if (typeof document === 'undefined') return false;

  const platform = getWoozyPlatformApi() as
    | (ReturnType<typeof getWoozyPlatformApi> & {
        printEmailHtml?: (opts: { html: string; title: string }) => Promise<{ ok: boolean }>;
      })
    | null;

  if (platform?.printEmailHtml) {
    try {
      const res = await platform.printEmailHtml({ html, title });
      return Boolean(res?.ok);
    } catch {
      // Fall through to clean hidden iframe print
    }
  }

  return new Promise<boolean>((resolve) => {
    const iframe = document.createElement('iframe');
    iframe.setAttribute('aria-hidden', 'true');
    iframe.setAttribute('title', `Print: ${title}`);
    iframe.style.position = 'fixed';
    iframe.style.right = '0';
    iframe.style.bottom = '0';
    iframe.style.width = '0';
    iframe.style.height = '0';
    iframe.style.border = '0';
    iframe.style.opacity = '0';
    iframe.style.pointerEvents = 'none';

    const cleanup = (): void => {
      if (iframe.parentNode) {
        iframe.parentNode.removeChild(iframe);
      }
    };

    iframe.onload = () => {
      try {
        const win = iframe.contentWindow;
        if (win && typeof win.print === 'function') {
          win.focus();
          win.print();
          setTimeout(cleanup, 1000);
          resolve(true);
          return;
        }
      } catch {
        // Fall through to cleanup
      }
      cleanup();
      resolve(false);
    };

    iframe.srcdoc = html;
    document.body.appendChild(iframe);

    // Fallback in environments (e.g. jsdom) where iframe.onload does not fire for srcdoc
    setTimeout(() => {
      if (iframe.isConnected && typeof iframe.contentWindow?.print !== 'function') {
        cleanup();
        if (typeof window.print === 'function') {
          window.print();
          resolve(true);
        } else {
          resolve(false);
        }
      }
    }, 300);
  });
}

/**
 * Exports the clean email document as PDF via Electron IPC (with sanitized NTFS filename) when available.
 */
export async function saveEmailAsPdfDocument(
  html: string,
  subject: string
): Promise<{ ok: boolean; cancelled?: boolean; error?: string; fallbackPrinted?: boolean }> {
  const defaultName = safePdfFilename(subject);
  const platform = getWoozyPlatformApi() as
    | (ReturnType<typeof getWoozyPlatformApi> & {
        saveEmailPdf?: (opts: { html: string; defaultName: string }) => Promise<{
          ok: boolean;
          cancelled?: boolean;
          error?: string;
        }>;
      })
    | null;

  if (platform?.saveEmailPdf) {
    return platform.saveEmailPdf({ html, defaultName });
  }
  if (platform?.saveAsPdf) {
    // Pass sanitized filename; Electron main handles save dialog
    return platform.saveAsPdf(defaultName);
  }
  return {
    ok: false,
    error: 'PDF export is available in the desktop app.',
  };
}
