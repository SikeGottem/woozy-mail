// Pure utilities for Compose, Reply, Attachments, Snippets, Contact Autocomplete, Send Later presets, and Forwarding.
import type {
  ComposeFile,
  ComposeNewEmailDraft,
  InboxRow,
  MailAddress,
  MailMessage,
  ReplySnippet,
} from '../../types/models';
import type { PickedAttachment, WoozyPlatformAPI } from '../../../electron/ipcTypes';
import { formatIsoDate, pad2 } from '../../utils/dateParser';

// MARK: - Attachment Thresholds & Formatting

/** Amber warning threshold requested for large attachments (> 15 MB). */
export const ATTACHMENT_WARN_BYTES = 15 * 1024 * 1024;
/** Hard send limit enforced by mail providers / bridge (25 MB). */
export const ATTACHMENT_LIMIT_BYTES = 25_000_000;

/** Formats a byte count into a short human-readable string (e.g. "240 KB", "16.4 MB"). */
export function formatFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
  if (bytes < 1024) return `${Math.round(bytes)} B`;
  const kb = bytes / 1024;
  if (kb < 1024) return `${kb < 10 ? kb.toFixed(1) : Math.round(kb)} KB`;
  const mb = kb / 1024;
  if (mb < 1024) return `${mb.toFixed(mb < 10 ? 1 : 1)} MB`;
  const gb = mb / 1024;
  return `${gb.toFixed(2)} GB`;
}

export function totalAttachmentBytes(files: readonly ComposeFile[]): number {
  let sum = 0;
  for (const file of files) {
    if (Number.isFinite(file.size) && file.size > 0) sum += file.size;
  }
  return sum;
}

/** Extracts the typed Electron platform API when available (narrowing WoozyPreloadApi['platform']). */
export function getElectronPlatformApi(): WoozyPlatformAPI | null {
  if (typeof window === 'undefined') return null;
  const platform = window.woozy?.platform;
  if (platform && typeof platform === 'object' && typeof platform.pickAttachments === 'function') {
    return platform;
  }
  return null;
}

/** Converts Electron picked attachment records into ComposeFile items. */
export function pickedAttachmentsToComposeFiles(picked: readonly PickedAttachment[]): ComposeFile[] {
  return picked.map((item, idx) => ({
    id: `local-${Date.now()}-${idx}-${item.name}`,
    name: item.name,
    size: item.size,
    source: { kind: 'local', path: item.path },
  }));
}

/** Converts browser FileList / File[] (web input fallback or drag-and-drop) into ComposeFile items. */
export function browserFilesToComposeFiles(files: FileList | readonly File[]): ComposeFile[] {
  const list = Array.from(files);
  return list.map((file, idx) => {
    const withPath = file as File & { path?: string };
    const localPath = typeof withPath.path === 'string' && withPath.path.length > 0 ? withPath.path : file.name;
    return {
      id: `local-${Date.now()}-${idx}-${file.name}`,
      name: file.name,
      size: file.size,
      source: { kind: 'local', path: localPath },
    };
  });
}

/** Merges newly picked/dropped files into an existing list without duplicating the same path or name+size. */
export function mergeComposeFiles(
  existing: readonly ComposeFile[],
  added: readonly ComposeFile[]
): ComposeFile[] {
  const result = [...existing];
  for (const next of added) {
    const duplicate = result.some((cur) => {
      if (cur.source.kind === 'local' && next.source.kind === 'local') {
        return cur.source.path === next.source.path && cur.size === next.size;
      }
      return cur.name === next.name && cur.size === next.size;
    });
    if (!duplicate) result.push(next);
  }
  return result;
}

// MARK: - Recipient Parsing & Contact Autocomplete

const SIMPLE_EMAIL_RE = /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/;

/** Extracts an email address from either `alice@example.com` or `Alice <alice@example.com>`. */
function extractEmailToken(token: string): string {
  const trimmed = token.trim();
  const angleMatch = /<([^<>]+)>/.exec(trimmed);
  return (angleMatch ? angleMatch[1] : trimmed).trim();
}

/** Splits a comma/semicolon/newline-separated address field into valid and invalid entries. */
export function parseRecipients(raw: string): { valid: string[]; invalid: string[] } {
  const tokens = raw
    .split(/[,;\n]/)
    .map((s) => s.trim())
    .filter(Boolean);
  const valid: string[] = [];
  const invalid: string[] = [];
  const seen = new Set<string>();

  for (const token of tokens) {
    const email = extractEmailToken(token);
    if (SIMPLE_EMAIL_RE.test(email)) {
      const lower = email.toLowerCase();
      if (!seen.has(lower)) {
        seen.add(lower);
        valid.push(email);
      }
    } else {
      invalid.push(token);
    }
  }
  return { valid, invalid };
}

/** Strips trailing commas and whitespace when leaving an address field. */
export function tidyAddressList(raw: string): string {
  return raw.replace(/[\s,;]+$/, '');
}

/** Returns the active segment being typed after the last comma/semicolon. */
export function activeAddressQuery(raw: string): string {
  const parts = raw.split(/[,;]/);
  return (parts[parts.length - 1] ?? '').trim();
}

/** Matches up to 5 contacts from past mail whose email or name starts with the active query. */
export function filterContactSuggestions(
  fieldText: string,
  allFieldsRaw: readonly string[],
  contacts: readonly MailAddress[]
): MailAddress[] {
  const query = activeAddressQuery(fieldText).toLowerCase();
  if (query.length < 2) return [];

  const already = new Set<string>();
  for (const raw of allFieldsRaw) {
    for (const valid of parseRecipients(raw).valid) {
      already.add(valid.toLowerCase());
    }
  }

  const matches: MailAddress[] = [];
  for (const contact of contacts) {
    const emailLower = contact.email.toLowerCase();
    if (already.has(emailLower)) continue;
    const nameTokens = (contact.name ?? '').toLowerCase().split(/\s+/).filter(Boolean);
    const matchesEmail = emailLower.startsWith(query);
    const matchesName = nameTokens.some((tok) => tok.startsWith(query));
    if (matchesEmail || matchesName) {
      matches.push(contact);
      if (matches.length >= 5) break;
    }
  }
  return matches;
}

/** Replaces the trailing active query with a picked contact address followed by `, `. */
export function applyContactPick(rawField: string, email: string): string {
  const parts = rawField.split(',').map((s) => s.trim());
  if (parts.length > 0) parts.pop();
  parts.push(email);
  return `${parts.filter(Boolean).join(', ')}, `;
}

/** Returns valid addresses in `to` that have not been seen in past contacts (typo guard). */
export function findNewAddresses(toRaw: string, contacts: readonly MailAddress[]): string[] {
  if (contacts.length === 0) return [];
  const known = new Set(contacts.map((c) => c.email.toLowerCase()));
  return parseRecipients(toRaw).valid.filter((email) => !known.has(email.toLowerCase()));
}

/** Formats recipient first names cleanly ("Nadia", "Nadia and Priya", "Nadia, Priya and 2 others"). */
export function formatPeopleWords(names: readonly string[]): string {
  if (names.length === 0) return 'them';
  if (names.length === 1) return names[0];
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names[0]}, ${names[1]} and ${names.length - 2} ${names.length - 2 === 1 ? 'other' : 'others'}`;
}

export function firstNameOf(address: MailAddress): string {
  const source = address.name?.trim() || address.displayName.trim() || address.email;
  if (source.includes('@')) {
    const local = source.split('@')[0]?.replace(/[._-]+/g, ' ').trim();
    if (local) return local.charAt(0).toUpperCase() + local.slice(1).split(' ')[0];
  }
  return source.split(/\s+/)[0] || source;
}

export interface ReplyRecipientsSummary {
  senderName: string;
  senderEmail: string;
  everyoneLabel: string;
  onlySenderLabel: string;
  recipientLine: string;
  hasOthers: boolean;
  otherCount: number;
  latestIncoming: MailMessage | null;
}

/** Computes sender-only vs reply-all recipient summaries for an inbox thread. */
export function getReplyRecipientsSummary(
  row: InboxRow | null | undefined,
  myEmail: string
): ReplyRecipientsSummary {
  if (!row || row.thread.messages.length === 0) {
    return {
      senderName: 'sender',
      senderEmail: '',
      everyoneLabel: 'everyone',
      onlySenderLabel: 'just sender',
      recipientLine: '',
      hasOthers: false,
      otherCount: 0,
      latestIncoming: null,
    };
  }

  const meLower = myEmail.toLowerCase();
  const latestIncoming =
    [...row.thread.messages].reverse().find((m) => !m.isFromMe) ??
    row.thread.messages[row.thread.messages.length - 1];
  const senderAddr = latestIncoming.replyTo[0] ?? latestIncoming.from;
  const senderName = firstNameOf(senderAddr);
  const senderLower = senderAddr.email.toLowerCase();

  const otherMap = new Map<string, MailAddress>();
  for (const addr of [...latestIncoming.to, ...latestIncoming.cc]) {
    const lower = addr.email.toLowerCase();
    if (lower === meLower || lower === senderLower) continue;
    if (!otherMap.has(lower)) otherMap.set(lower, addr);
  }
  const others = Array.from(otherMap.values());
  const allNames = [senderName, ...others.map(firstNameOf)];
  const allEmails = [senderAddr.email, ...others.map((o) => o.email)];

  return {
    senderName,
    senderEmail: senderAddr.email,
    everyoneLabel: others.length > 0 ? formatPeopleWords(allNames) : senderName,
    onlySenderLabel: others.length > 0 ? `just ${senderName}` : senderName,
    recipientLine: allEmails.join(', '),
    hasOthers: others.length > 0,
    otherCount: others.length,
    latestIncoming,
  };
}

// MARK: - Snippet Expansion (`;shortcut`) & Slash Picker (`/query`)

/** Expands a `;shortcut` immediately followed by whitespace at the end of `text`. */
export function expandShortcutInText(
  text: string,
  snippets: readonly ReplySnippet[]
): { expanded: string; matched: ReplySnippet } | null {
  if (!text || snippets.length === 0) return null;
  for (const snippet of snippets) {
    const sc = snippet.shortcut.trim();
    if (!sc) continue;
    const escaped = sc.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const re = new RegExp(`(^|\\s)${escaped}([ \\t\\n])$`);
    const match = re.exec(text);
    if (match) {
      const lead = match[1];
      const suffix = match[2] === '\n' ? '\n' : ' ';
      const prefix = text.slice(0, match.index);
      const expanded = `${prefix}${lead}${snippet.body}${suffix}`;
      return { expanded, matched: snippet };
    }
  }
  return null;
}

export interface SlashSnippetTrigger {
  start: number;
  end: number;
  query: string;
}

/**
 * Detects a `/` trigger right before the caret (at start of text or preceded by whitespace).
 * Returns null if the user typed spaces after `/` or is inside a URL like `https://`.
 */
export function detectSlashSnippetQuery(
  text: string,
  caretIndex: number
): SlashSnippetTrigger | null {
  const safeCaret = Math.max(0, Math.min(caretIndex, text.length));
  const before = text.slice(0, safeCaret);
  const match = /(^|\s)\/([A-Za-z0-9_-]*)$/.exec(before);
  if (!match) return null;
  const slashStart = match.index + match[1].length;
  return {
    start: slashStart,
    end: safeCaret,
    query: match[2],
  };
}

/** Filters snippets by a slash query across name, shortcut, and body. */
export function filterSnippets(
  snippets: readonly ReplySnippet[],
  query: string
): ReplySnippet[] {
  const q = query.trim().toLowerCase();
  if (!q) return [...snippets];
  return snippets.filter(
    (s) =>
      s.name.toLowerCase().includes(q) ||
      s.shortcut.toLowerCase().replace(/^;/, '').includes(q) ||
      s.body.toLowerCase().includes(q)
  );
}

/** Inserts a snippet body either replacing a slash trigger range or appending cleanly. */
export function insertSnippetIntoBody(
  text: string,
  snippetBody: string,
  replaceRange?: { start: number; end: number } | null
): string {
  if (replaceRange && replaceRange.start >= 0 && replaceRange.end <= text.length) {
    const before = text.slice(0, replaceRange.start);
    const after = text.slice(replaceRange.end);
    return `${before}${snippetBody}${after}`;
  }
  if (!text.trim()) return snippetBody;
  const sep = text.endsWith('\n') || text.endsWith(' ') ? '' : '\n\n';
  return `${text}${sep}${snippetBody}`;
}

// MARK: - Forward Prefill Helper

/** Builds a clean Forward prefill draft for ComposeModal from an existing thread row. */
export function buildForwardPrefill(
  row: InboxRow,
  targetMessage?: MailMessage
): Partial<ComposeNewEmailDraft> {
  const msg =
    targetMessage ??
    row.thread.messages[row.thread.messages.length - 1];
  const rawSubject = msg?.subject || row.thread.subject || '';
  const subject = /^fwd:/i.test(rawSubject.trim()) ? rawSubject.trim() : `Fwd: ${rawSubject.trim()}`;
  const dateLabel = msg ? new Date(msg.date).toLocaleString() : '';
  const fromLabel = msg
    ? msg.from.name
      ? `${msg.from.name} <${msg.from.email}>`
      : msg.from.email
    : '';
  const toLabel = msg
    ? msg.to.map((a) => (a.name ? `${a.name} <${a.email}>` : a.email)).join(', ')
    : '';

  const forwardedBlock = [
    '',
    '---------- Forwarded message ---------',
    `From: ${fromLabel}`,
    `Date: ${dateLabel}`,
    `Subject: ${rawSubject}`,
    ...(toLabel ? [`To: ${toLabel}`] : []),
    '',
    msg?.bodyText ?? '',
  ].join('\n');

  const files: ComposeFile[] = (msg?.attachments ?? []).map((att) => ({
    id: `fwd-${row.id}-${att.id}`,
    name: att.name,
    size: att.size,
    source: { kind: 'forwarded', threadKey: row.id, attachment: att },
  }));

  return {
    accountId: row.account.id,
    to: '',
    cc: '',
    bcc: '',
    showsCc: false,
    showsBcc: false,
    subject,
    body: forwardedBlock,
    line: '',
    files,
  };
}

// MARK: - Send Later Presets, Time Formatting & Timezone Label

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const MONTH_SHORT = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
] as const;

export function formatClockLabel(date: Date, is24Hour = false): string {
  const h = date.getHours();
  const m = date.getMinutes();
  if (is24Hour) return `${pad2(h)}:${pad2(m)}`;
  const h12 = h % 12 === 0 ? 12 : h % 12;
  const mer = h < 12 ? 'AM' : 'PM';
  return `${h12}:${pad2(m)} ${mer}`;
}

export function formatScheduledExact(
  dateOrIso: Date | string,
  now: Date = new Date(),
  is24Hour = false
): string {
  const date = typeof dateOrIso === 'string' ? new Date(dateOrIso) : dateOrIso;
  if (!Number.isFinite(date.getTime())) return '';

  const clock = formatClockLabel(date, is24Hour);
  const todayIso = formatIsoDate(now);
  const targetIso = formatIsoDate(date);
  const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
  const tomorrowIso = formatIsoDate(tomorrow);

  if (targetIso === todayIso) return `Today, ${clock}`;
  if (targetIso === tomorrowIso) return `Tomorrow, ${clock}`;

  const yearSuffix = date.getFullYear() === now.getFullYear() ? '' : ` ${date.getFullYear()}`;
  return `${WEEKDAY_SHORT[date.getDay()]} ${date.getDate()} ${MONTH_SHORT[date.getMonth()]}${yearSuffix}, ${clock}`;
}

export interface SendLaterPreset {
  readonly id: 'laterToday' | 'tomorrowMorning' | 'tomorrowAfternoon' | 'mondayMorning';
  readonly label: string;
  readonly date: Date;
  readonly detail: string;
}

/**
 * Computes the 4 smart Send Later presets strictly in the future:
 * `Later today`, `Tomorrow 8:00 AM`, `Tomorrow 1:00 PM`, and `Monday 8:00 AM`.
 */
export function computeSendLaterPresets(
  now: Date = new Date(),
  opts: { morningHour?: number; laterHours?: number; is24Hour?: boolean } = {}
): SendLaterPreset[] {
  const morningHour = opts.morningHour ?? 8;
  const laterHours = opts.laterHours ?? 3;
  const is24Hour = opts.is24Hour ?? false;

  const atDayHour = (dayOffset: number, hour: number, minute = 0): Date =>
    new Date(now.getFullYear(), now.getMonth(), now.getDate() + dayOffset, hour, minute, 0, 0);

  const presets: SendLaterPreset[] = [];

  // 1. Later today (only when still on today's local calendar date & strictly in the future)
  let laterDate: Date | null = null;
  const candidateHour = now.getHours() + laterHours;
  if (candidateHour <= 23) {
    laterDate = atDayHour(0, candidateHour, 0);
  } else {
    const plusOneHour = new Date(now.getTime() + 60 * 60_000);
    if (formatIsoDate(plusOneHour) === formatIsoDate(now)) {
      laterDate = plusOneHour;
    } else {
      const endOfDay = atDayHour(0, 23, 55);
      if (endOfDay.getTime() > now.getTime() + 60_000) {
        laterDate = endOfDay;
      }
    }
  }
  if (laterDate && laterDate.getTime() > now.getTime()) {
    presets.push({
      id: 'laterToday',
      label: 'Later today',
      date: laterDate,
      detail: formatScheduledExact(laterDate, now, is24Hour),
    });
  }

  // 2. Tomorrow 8:00 AM (or configured morningHour)
  const tomorrowMorning = atDayHour(1, morningHour, 0);
  presets.push({
    id: 'tomorrowMorning',
    label: `Tomorrow ${formatClockLabel(tomorrowMorning, is24Hour)}`,
    date: tomorrowMorning,
    detail: formatScheduledExact(tomorrowMorning, now, is24Hour),
  });

  // 3. Tomorrow 1:00 PM
  const tomorrowAfternoon = atDayHour(1, 13, 0);
  presets.push({
    id: 'tomorrowAfternoon',
    label: `Tomorrow ${formatClockLabel(tomorrowAfternoon, is24Hour)}`,
    date: tomorrowAfternoon,
    detail: formatScheduledExact(tomorrowAfternoon, now, is24Hour),
  });

  // 4. Monday 8:00 AM (next Monday; if tomorrow is already Monday, advance a week so it's distinct)
  const dayOfWeek = now.getDay(); // 0 = Sun, 1 = Mon, ...
  let daysToMonday = (8 - dayOfWeek) % 7;
  if (daysToMonday === 0) daysToMonday = 7;
  let mondayMorning = atDayHour(daysToMonday, morningHour, 0);
  if (mondayMorning.getTime() === tomorrowMorning.getTime()) {
    mondayMorning = atDayHour(daysToMonday + 7, morningHour, 0);
  }
  presets.push({
    id: 'mondayMorning',
    label: `Monday ${formatClockLabel(mondayMorning, is24Hour)}`,
    date: mondayMorning,
    detail: formatScheduledExact(mondayMorning, now, is24Hour),
  });

  return presets.filter((p) => p.date.getTime() > now.getTime());
}

/** Formats local timezone label (e.g. "Australia/Sydney (UTC+11)") for SendLaterPopover. */
export function getLocalTimeZoneLabel(
  now: Date = new Date(),
  overrideTimeZone?: string | null
): string {
  const tz = overrideTimeZone || Intl.DateTimeFormat().resolvedOptions().timeZone || 'Local time';
  const offsetMinutes = -now.getTimezoneOffset();
  const sign = offsetMinutes >= 0 ? '+' : '-';
  const abs = Math.abs(offsetMinutes);
  const h = Math.floor(abs / 60);
  const m = abs % 60;
  const utcStr = m === 0 ? `UTC${sign}${h}` : `UTC${sign}${h}:${pad2(m)}`;
  return `${tz} (${utcStr})`;
}

export function formatLocalDateInput(date: Date): string {
  return formatIsoDate(date);
}

export function formatLocalTimeInput(date: Date): string {
  return `${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
}

export function combineLocalDateAndTime(dateStr: string, timeStr: string): Date | null {
  const dMatch = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateStr.trim());
  const tMatch = /^(\d{2}):(\d{2})$/.exec(timeStr.trim());
  if (!dMatch || !tMatch) return null;
  const year = Number(dMatch[1]);
  const month = Number(dMatch[2]);
  const day = Number(dMatch[3]);
  const hour = Number(tMatch[1]);
  const minute = Number(tMatch[2]);
  const result = new Date(year, month - 1, day, hour, minute, 0, 0);
  if (
    !Number.isFinite(result.getTime()) ||
    result.getFullYear() !== year ||
    result.getMonth() !== month - 1 ||
    result.getDate() !== day
  ) {
    return null;
  }
  return result;
}

/** Produces a clean single-line body snippet for ScheduledListView. */
export function makeBodySnippet(body: string, maxChars = 110): string {
  const flat = body.replace(/\s+/g, ' ').trim();
  if (!flat) return '';
  if (flat.length <= maxChars) return flat;
  return `${flat.slice(0, maxChars - 1).trimEnd()}…`;
}
