// Gmail-style mail search query parser & local row matcher ported 1:1 from Sources/WoozyMailCore/MailQuery.swift.
import type { InboxRow, MailAddress, MailMessage, MailThread } from '../../types/models';

export type MailQueryBox = 'inbox' | 'sent' | 'archive' | 'drafts' | 'spam' | 'trash';

export interface MailQueryDay {
  readonly year: number;
  readonly month: number;
  readonly day: number;
}

export interface ParsedMailQuery {
  readonly words: string[];
  readonly phrases: string[];
  readonly excluded: string[];
  readonly from: string[];
  readonly to: string[];
  readonly subject: string[];
  readonly hasAttachment: boolean;
  readonly unread: boolean | null;
  readonly starred: boolean;
  readonly important: boolean;
  readonly after: MailQueryDay | null;
  readonly before: MailQueryDay | null;
  readonly newerThanDays: number | null;
  readonly olderThanDays: number | null;
  readonly inBoxes: Set<MailQueryBox>;
  readonly notInBoxes: Set<MailQueryBox>;
  /** `label:work` or `label:"Tax 2026"` — matches label ID or name (case/diacritic insensitive). */
  readonly labels: string[];
  /** `-label:receipts` — excludes threads carrying this label. */
  readonly excludedLabels: string[];
  readonly unsupported: string[];
  readonly hasOperators: boolean;
}

const GMAIL_ONLY_KEYS = new Set([
  'category',
  'filename',
  'cc',
  'bcc',
  'list',
  'larger',
  'smaller',
  'size',
  'deliveredto',
  'rfc822msgid',
  'older',
  'newer',
  'around',
  'has',
  'is',
  'in',
]);

const KNOWN_KEYS = new Set([
  ...GMAIL_ONLY_KEYS,
  'label',
  'from',
  'to',
  'subject',
  'before',
  'after',
  'newer_than',
  'older_than',
]);

const VALID_BOXES = new Set<MailQueryBox>(['inbox', 'sent', 'archive', 'drafts', 'spam', 'trash']);

function parseQueryDay(text: string): MailQueryDay | null {
  const bits = text.split(/[-/]/).map((s) => Number(s));
  if (bits.length !== 3 || bits.some((n) => !Number.isInteger(n))) return null;
  const [year, month, day] = bits;
  if (year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) return null;
  return { year, month, day };
}

function dayToStartMs(d: MailQueryDay): number {
  return new Date(d.year, d.month - 1, d.day, 0, 0, 0, 0).getTime();
}

function parseRelativeDays(text: string): number | null {
  const m = /^(\d+)([dmy])$/i.exec(text.trim());
  if (!m) return null;
  const count = Number(m[1]);
  if (!Number.isFinite(count) || count < 0) return null;
  const unit = m[2].toLowerCase();
  if (unit === 'd') return count;
  if (unit === 'm') return count * 31;
  if (unit === 'y') return count * 366;
  return null;
}

interface QueryToken {
  text: string;
  quoted: boolean;
  negated: boolean;
  key: string | null;
}

function tokenizeMailQuery(raw: string): QueryToken[] {
  const normalized = raw.replace(/[\u201C\u201D]/g, '"');
  const out: QueryToken[] = [];
  let i = 0;
  const n = normalized.length;

  while (i < n) {
    while (i < n && /\s/.test(normalized[i])) i += 1;
    if (i >= n) break;

    let negated = false;
    if (normalized[i] === '-' && i + 1 < n && !/\s/.test(normalized[i + 1])) {
      negated = true;
      i += 1;
    }

    let key: string | null = null;
    let j = i;
    while (j < n && /[A-Za-z_]/.test(normalized[j])) j += 1;
    if (j > i && j < n && normalized[j] === ':' && j + 1 < n && !/\s/.test(normalized[j + 1])) {
      key = normalized.slice(i, j).toLowerCase();
      i = j + 1;
    }

    let text = '';
    let quoted = false;
    if (normalized[i] === '"') {
      quoted = true;
      i += 1;
      while (i < n && normalized[i] !== '"') {
        text += normalized[i];
        i += 1;
      }
      if (i < n && normalized[i] === '"') i += 1;
    } else {
      while (i < n && !/\s/.test(normalized[i])) {
        text += normalized[i];
        i += 1;
      }
    }

    text = text.trim();
    if (!text) continue;
    out.push({ text, quoted, negated, key });
  }

  return out;
}

/** Parses a Gmail-style mail query into structured terms, operators, and date bounds. */
export function parseMailQuery(raw: string): ParsedMailQuery {
  const words: string[] = [];
  const phrases: string[] = [];
  const excluded: string[] = [];
  const from: string[] = [];
  const to: string[] = [];
  const subject: string[] = [];
  let hasAttachment = false;
  let unread: boolean | null = null;
  let starred = false;
  let important = false;
  let after: MailQueryDay | null = null;
  let before: MailQueryDay | null = null;
  let newerThanDays: number | null = null;
  let olderThanDays: number | null = null;
  const inBoxes = new Set<MailQueryBox>();
  const notInBoxes = new Set<MailQueryBox>();
  const labels: string[] = [];
  const excludedLabels: string[] = [];
  const unsupported: string[] = [];
  let hasOperators = false;

  for (const token of tokenizeMailQuery(raw)) {
    const value = token.text;
    const typed =
      (token.negated ? '-' : '') +
      (token.key ? `${token.key}:` : '') +
      (token.quoted ? `"${value}"` : value);

    if (!token.key) {
      // Half-typed operator ("from:") matches nothing yet without failing
      if (!token.quoted && value.endsWith(':') && KNOWN_KEYS.has(value.slice(0, -1).toLowerCase())) {
        hasOperators = true;
        continue;
      }
      if (
        !token.quoted &&
        (value === 'OR' || value === 'AND' || value.startsWith('{') || value.startsWith('('))
      ) {
        hasOperators = true;
        unsupported.push(typed);
        continue;
      }
      if (token.negated) {
        hasOperators = true;
        excluded.push(value);
      } else if (token.quoted) {
        hasOperators = true;
        phrases.push(value);
      } else {
        words.push(value);
      }
      continue;
    }

    hasOperators = true;
    const lower = value.toLowerCase();

    if (token.key === 'label') {
      if (token.negated) excludedLabels.push(value);
      else labels.push(value);
    } else if (token.key === 'from' && !token.negated) {
      from.push(value);
    } else if (token.key === 'to' && !token.negated) {
      to.push(value);
    } else if (token.key === 'subject' && !token.negated) {
      subject.push(value);
    } else if (
      token.key === 'has' &&
      !token.negated &&
      (lower === 'attachment' || lower === 'attachments')
    ) {
      hasAttachment = true;
    } else if (token.key === 'is' && !token.negated && lower === 'unread') {
      unread = true;
    } else if (token.key === 'is' && !token.negated && lower === 'read') {
      unread = false;
    } else if (token.key === 'is' && !token.negated && lower === 'starred') {
      starred = true;
    } else if (token.key === 'is' && !token.negated && lower === 'important') {
      important = true;
    } else if (token.key === 'before' && !token.negated) {
      const day = parseQueryDay(value);
      if (day) before = day;
      else unsupported.push(typed);
    } else if (token.key === 'after' && !token.negated) {
      const day = parseQueryDay(value);
      if (day) after = day;
      else unsupported.push(typed);
    } else if (token.key === 'newer_than' && !token.negated) {
      const days = parseRelativeDays(lower);
      if (days !== null) newerThanDays = days;
      else unsupported.push(typed);
    } else if (token.key === 'older_than' && !token.negated) {
      const days = parseRelativeDays(lower);
      if (days !== null) olderThanDays = days;
      else unsupported.push(typed);
    } else if (token.key === 'in') {
      const box = (lower === 'bin' ? 'trash' : lower) as MailQueryBox;
      if (VALID_BOXES.has(box)) {
        if (token.negated) notInBoxes.add(box);
        else inBoxes.add(box);
      } else {
        unsupported.push(typed);
      }
    } else if (token.negated || KNOWN_KEYS.has(token.key)) {
      unsupported.push(typed);
    } else {
      // Plain colon-containing word like "re:lunch"
      const word = `${token.key}:${value}`;
      if (token.quoted) phrases.push(word);
      else words.push(word);
    }
  }

  return {
    words,
    phrases,
    excluded,
    from,
    to,
    subject,
    hasAttachment,
    unread,
    starred,
    important,
    after,
    before,
    newerThanDays,
    olderThanDays,
    inBoxes,
    notInBoxes,
    labels,
    excludedLabels,
    unsupported,
    hasOperators,
  };
}

export function isMailQueryEmpty(q: ParsedMailQuery): boolean {
  return (
    q.words.length === 0 &&
    q.phrases.length === 0 &&
    q.excluded.length === 0 &&
    q.from.length === 0 &&
    q.to.length === 0 &&
    q.subject.length === 0 &&
    !q.hasAttachment &&
    q.unread === null &&
    !q.starred &&
    !q.important &&
    q.after === null &&
    q.before === null &&
    q.newerThanDays === null &&
    q.olderThanDays === null &&
    q.inBoxes.size === 0 &&
    q.notInBoxes.size === 0 &&
    q.labels.length === 0 &&
    q.excludedLabels.length === 0 &&
    q.unsupported.length === 0
  );
}

/** Case- and diacritic-insensitive substring match ("cafe" finds "Café"). */
function normalizeFold(text: string): string {
  return text
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
}

function foundIn(needle: string, haystack: string): boolean {
  return normalizeFold(haystack).includes(normalizeFold(needle));
}

function addressText(addr: MailAddress): string {
  return `${addr.name ?? ''} ${addr.displayName ?? ''} ${addr.email}`;
}

function messageText(msg: MailMessage, thread: MailThread): string {
  return [
    addressText(msg.from),
    ...[...msg.to, ...msg.cc].map(addressText),
    msg.subject || thread.subject,
    msg.snippet,
    msg.bodyText,
    ...msg.attachments.map((a) => a.name),
  ].join('\n');
}

function threadMatchesLabelNeedle(
  thread: MailThread,
  needle: string,
  labelNamesByID: Record<string, string>
): boolean {
  const ids = thread.labelIds ?? [];
  if (ids.length === 0) return false;
  const foldedNeedle = normalizeFold(needle.trim());
  if (!foldedNeedle) return false;
  const dashNeedle = foldedNeedle.replace(/\s+/g, '-');
  return ids.some((id) => {
    if (normalizeFold(id) === foldedNeedle) return true;
    const rawName = labelNamesByID[`${thread.accountId}/${id}`] ?? labelNamesByID[id] ?? '';
    if (!rawName) return false;
    const foldedName = normalizeFold(rawName);
    return (
      foldedName === foldedNeedle ||
      foldedName.replace(/\s+/g, '-') === dashNeedle ||
      foldedName.replace(/\//g, '-') === dashNeedle
    );
  });
}

/** Evaluates a parsed Gmail-style query against an `InboxRow` matching `MailQuery.matches`. */
export function matchesMailQuery(
  row: InboxRow,
  query: ParsedMailQuery,
  opts: { inInbox?: boolean | null; now?: Date; labelNamesByID?: Record<string, string> } = {}
): boolean {
  if (query.unsupported.length > 0 || isMailQueryEmpty(query)) return false;

  const { thread } = row;
  const now = opts.now ?? new Date();
  const inInbox = opts.inInbox ?? null;
  const labelNamesByID = opts.labelNamesByID ?? {};

  if (query.labels.length > 0) {
    if (!query.labels.every((needle) => threadMatchesLabelNeedle(thread, needle, labelNamesByID))) {
      return false;
    }
  }
  if (query.excludedLabels.length > 0) {
    if (query.excludedLabels.some((needle) => threadMatchesLabelNeedle(thread, needle, labelNamesByID))) {
      return false;
    }
  }

  if (query.unread !== null && thread.isUnread !== query.unread) return false;
  if (query.starred && !thread.isStarred) return false;
  if (query.important && !thread.isImportant) return false;
  if (
    query.hasAttachment &&
    !thread.hasAttachments &&
    !thread.messages.some((m) => m.attachments.length > 0)
  ) {
    return false;
  }

  if (inInbox !== null) {
    if (query.inBoxes.has('inbox') && !inInbox) return false;
    if (query.inBoxes.has('archive') && inInbox) return false;
    if (query.notInBoxes.has('inbox') && inInbox) return false;
    if (query.notInBoxes.has('archive') && !inInbox) return false;
  }

  if (query.inBoxes.has('drafts') || query.inBoxes.has('spam') || query.inBoxes.has('trash')) {
    return false;
  }

  let earliestMs: number | null = null;
  if (query.after) earliestMs = dayToStartMs(query.after);
  if (query.newerThanDays !== null) {
    const since = now.getTime() - query.newerThanDays * 86_400_000;
    earliestMs = earliestMs === null ? since : Math.max(earliestMs, since);
  }

  let latestMs: number | null = query.before ? dayToStartMs(query.before) : null;
  if (query.olderThanDays !== null) {
    const until = now.getTime() - query.olderThanDays * 86_400_000;
    latestMs = latestMs === null ? until : Math.min(latestMs, until);
  }

  const alsoText = [row.brief?.ask ?? '', row.brief?.want ?? '', row.account.label, row.account.email].join(' ');
  const terms = [...query.words, ...query.phrases];

  return thread.messages.some((msg) => {
    if (query.inBoxes.has('sent') && !msg.isFromMe) return false;
    if (query.notInBoxes.has('sent') && msg.isFromMe) return false;

    const msgMs = Date.parse(msg.date);
    if (earliestMs !== null && (!Number.isFinite(msgMs) || msgMs < earliestMs)) return false;
    if (latestMs !== null && (!Number.isFinite(msgMs) || msgMs >= latestMs)) return false;

    const fromStr = addressText(msg.from);
    if (!query.from.every((f) => foundIn(f, fromStr))) return false;

    const recipientsStr = [...msg.to, ...msg.cc].map(addressText).join(' ');
    if (!query.to.every((t) => foundIn(t, recipientsStr))) return false;

    const subjStr = msg.subject || thread.subject;
    if (!query.subject.every((s) => foundIn(s, subjStr))) return false;

    if (terms.length === 0 && query.excluded.length === 0) return true;
    const hay = `${messageText(msg, thread)} ${alsoText}`;
    return (
      terms.every((t) => foundIn(t, hay)) &&
      !query.excluded.some((ex) => foundIn(ex, hay))
    );
  });
}

/** Prefixes a remote search query with the active MailFilter tab context (AppModel+Mail.swift:125). */
export function buildScopedRemoteSearchQuery(rawQuery: string, filter: string): string {
  const trimmed = rawQuery.trim();
  if (!trimmed) return '';
  const lower = trimmed.toLowerCase();
  switch (filter) {
    case 'unread':
      return lower.includes('is:unread') ? trimmed : `is:unread ${trimmed}`;
    case 'starred':
      return lower.includes('is:starred') ? trimmed : `is:starred ${trimmed}`;
    case 'important':
      return lower.includes('is:important') ? trimmed : `is:important ${trimmed}`;
    case 'sent':
      return lower.includes('in:sent') ? trimmed : `in:sent ${trimmed}`;
    default:
      return trimmed;
  }
}
