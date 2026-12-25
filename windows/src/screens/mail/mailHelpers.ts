// Pure formatting, fresh-brief guard, Smart Auto-Sort labels & Promo Auto-Fold grouping, Cross-Thread matching, date/deadline/snooze, calendar conflict, unsubscribe, and URL safety helpers for the Mail screen.
import type { WoozyPlatformAPI } from '../../../electron/ipcTypes';
import type {
  BriefDeadline,
  BriefEvent,
  CalendarEvent,
  FollowUp,
  InboxRow,
  Invitation,
  MailAccount,
  MailAddress,
  MailFilter,
  Preferences,
} from '../../types/models';
import type { DeadlineTone } from '../../theme/types';
import {
  addLocalDays,
  diffCivilDays,
  formatClock24ToLabel,
  formatIsoDate,
  pad2,
  parseIsoDate,
  startOfLocalDay,
} from '../../utils/dateParser';
import type {
  BriefImportance,
  BriefLabel,
  V14Brief,
  V14InboxRow,
} from '../compose/v14WritingBridge';

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const WEEKDAY_LONG = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
] as const;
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
const MONTH_LONG = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
] as const;

export function is24HourClock(prefs?: Pick<Preferences, 'clock'>): boolean {
  return prefs?.clock === 'twentyFourHour';
}

/** Formats a Date's wall clock time ("2:02 pm" or "14:02"). */
export function formatTimeOfDay(date: Date, is24Hour = false): string {
  const h = date.getHours();
  const m = date.getMinutes();
  if (is24Hour) return `${pad2(h)}:${pad2(m)}`;
  const h12 = h % 12 === 0 ? 12 : h % 12;
  const mer = h < 12 ? 'am' : 'pm';
  return m === 0 ? `${h12} ${mer}` : `${h12}:${pad2(m)} ${mer}`;
}

/** Formats an hour integer ("9 am", "2 pm", "14:00") for timeline gutters. */
export function formatHourLabel(hour: number, is24Hour = false): string {
  if (is24Hour) return `${pad2(hour)}:00`;
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  const mer = hour < 12 ? 'am' : 'pm';
  return `${h12} ${mer}`;
}

/** Short day & month ("11 Dec", or "11 Dec 2027" if another year). */
export function formatDayMonth(date: Date, now: Date = new Date()): string {
  const base = `${date.getDate()} ${MONTH_SHORT[date.getMonth()]}`;
  return date.getFullYear() === now.getFullYear() ? base : `${base} ${date.getFullYear()}`;
}

/** Responsive date strings for the Inbox header ("Friday 11 December" / "Fri 11 Dec" / "11 Dec"). */
export function formatInboxDateHeader(now: Date = new Date()): {
  long: string;
  medium: string;
  short: string;
} {
  const d = now.getDate();
  const m = now.getMonth();
  const wd = now.getDay();
  return {
    long: `${WEEKDAY_LONG[wd]} ${d} ${MONTH_LONG[m]}`,
    medium: `${WEEKDAY_SHORT[wd]} ${d} ${MONTH_SHORT[m]}`,
    short: `${d} ${MONTH_SHORT[m]}`,
  };
}

/** Compact row timestamp: "2:02 pm", "Yesterday", "Mon", or "4 Dec". */
export function formatRowTime(iso: string, now: Date = new Date(), is24Hour = false): string {
  const date = new Date(iso);
  if (!Number.isFinite(date.getTime())) return '';
  const diff = diffCivilDays(formatIsoDate(now), formatIsoDate(date));
  if (diff === 0) return formatTimeOfDay(date, is24Hour);
  if (diff === -1) return 'Yesterday';
  if (diff !== null && diff < 0 && diff > -7) return WEEKDAY_SHORT[date.getDay()];
  return formatDayMonth(date, now);
}

/** Full timestamp for reading pane header and message headers: "2:02 pm", "Yesterday, 4:10 pm", "Mon 24 Nov, 4:10 pm". */
export function formatFullTime(iso: string, now: Date = new Date(), is24Hour = false): string {
  const date = new Date(iso);
  if (!Number.isFinite(date.getTime())) return '';
  const clock = formatTimeOfDay(date, is24Hour);
  const diff = diffCivilDays(formatIsoDate(now), formatIsoDate(date));
  if (diff === 0) return clock;
  if (diff === -1) return `Yesterday, ${clock}`;
  return `${WEEKDAY_SHORT[date.getDay()]} ${formatDayMonth(date, now)}, ${clock}`;
}

/** Refresh button tooltip matching DESIGN.md ("Checked just now", "Checked 4m ago"). */
export function formatCheckedTooltip(
  lastMailSync: string | null,
  now: Date = new Date(),
  is24Hour = false
): string {
  if (!lastMailSync) return 'Checked just now';
  const syncedMs = Date.parse(lastMailSync);
  if (!Number.isFinite(syncedMs)) return 'Checked just now';
  const elapsedSec = Math.max(0, Math.floor((now.getTime() - syncedMs) / 1000));
  if (elapsedSec < 90) return 'Checked just now';
  const mins = Math.floor(elapsedSec / 60);
  if (mins < 60) return `Checked ${mins}m ago`;
  return `Checked at ${formatTimeOfDay(new Date(syncedMs), is24Hour)}`;
}

/** List footer freshness line matching `Words.lastChecked` in Labels.swift:435-444 (amber >15 min stale). */
export function formatLastCheckedFooter(
  lastMailSync: string | null,
  now: Date = new Date(),
  is24Hour = false
): { readonly text: string; readonly isStale: boolean } | null {
  if (!lastMailSync) return null;
  const syncedMs = Date.parse(lastMailSync);
  if (!Number.isFinite(syncedMs)) return null;
  const minutes = Math.max(0, Math.floor((now.getTime() - syncedMs) / 60_000));
  const isStale = minutes > 15;
  if (minutes === 0) return { text: 'Last checked just now', isStale };
  if (minutes < 60) return { text: `Last checked ${minutes} min ago`, isStale };
  if (minutes < 24 * 60) return { text: `Last checked ${Math.floor(minutes / 60)} h ago`, isStale };
  return {
    text: `Last checked ${formatFullTime(lastMailSync, now, is24Hour)}`,
    isStale,
  };
}

// MARK: - Fresh Brief, Smart Auto-Sort Labels & Promo Auto-Fold (v0.14.2)

export interface SmartLabelMeta {
  readonly id: BriefLabel;
  readonly displayName: string;
  readonly symbolName: string;
}

export const SMART_LABEL_CATALOG: Readonly<Record<BriefLabel, SmartLabelMeta>> = {
  action: { id: 'action', displayName: 'Action', symbolName: 'bolt.fill' },
  finance: { id: 'finance', displayName: 'Finance', symbolName: 'creditcard' },
  meeting: { id: 'meeting', displayName: 'Meeting', symbolName: 'calendar' },
  travel: { id: 'travel', displayName: 'Travel', symbolName: 'airplane' },
  shipping: { id: 'shipping', displayName: 'Delivery', symbolName: 'shippingbox' },
  updates: { id: 'updates', displayName: 'Update', symbolName: 'bell' },
  personal: { id: 'personal', displayName: 'Personal', symbolName: 'person' },
  promo: { id: 'promo', displayName: 'Promo', symbolName: 'tag' },
};

/** Returns the thread's newest incoming message (not sent by me), or null. */
export function getLastIncomingMessage(row: InboxRow) {
  const msgs = row.thread.messages;
  for (let i = msgs.length - 1; i >= 0; i -= 1) {
    if (!msgs[i].isFromMe) return msgs[i];
  }
  return null;
}

/**
 * CONTRACT.md fresh-brief guard (`Labels.swift:278-282`):
 * Returns `row.brief` ONLY while `brief.messageId` still matches the thread's newest incoming message.
 * A stale brief is never shown as current.
 */
export function getFreshBrief(row: InboxRow): V14Brief | null {
  const brief = row.brief as V14Brief | null;
  if (!brief) return null;
  const lastIncoming = getLastIncomingMessage(row);
  if (lastIncoming && brief.messageId && brief.messageId !== lastIncoming.id) {
    return null;
  }
  return brief;
}

/** True when a brief exists on the row but belongs to an older incoming message. */
export function isBriefStale(row: InboxRow): boolean {
  return row.brief !== null && getFreshBrief(row) === null;
}

/** Resolves a row's Smart Auto-Sort semantic label metadata (from fresh brief or wire smartLabel). */
export function getSmartLabelMeta(row: InboxRow): SmartLabelMeta | null {
  const v14Row = row as V14InboxRow;
  const brief = getFreshBrief(row);
  const labelId = (brief?.label ?? v14Row.smartLabel ?? null) as BriefLabel | null;
  if (!labelId) return null;
  const catalogEntry = SMART_LABEL_CATALOG[labelId];
  if (!catalogEntry) return null;
  return {
    id: labelId,
    displayName: brief?.labelDisplayName || catalogEntry.displayName,
    symbolName: brief?.labelSymbol || catalogEntry.symbolName,
  };
}

/** Resolves a row's AI importance level (`'high' | 'normal' | 'low' | null`). */
export function getRowImportance(row: InboxRow): BriefImportance | null {
  const v14Row = row as V14InboxRow;
  const brief = getFreshBrief(row);
  return brief?.importance ?? v14Row.importance ?? null;
}

/**
 * Promo Auto-Fold guardrail (`Labels.swift:314-354` & `BridgeWire.classifyRow`):
 * Promotional noise (`label === 'promo' && importance === 'low'`, or `noiseConfidence >= 0.80`) is
 * cleanly folded out of Needs you into Everything else — EXCEPT starred rows and `senderRule === 'show'`,
 * which are NEVER auto-folded.
 */
export function isPromoAutoFoldedRow(row: InboxRow, promoAutoFold = true): boolean {
  if (!promoAutoFold) return false;
  if (row.thread.isStarred || row.senderRule === 'show') return false;
  const v14Row = row as V14InboxRow;
  if (v14Row.promoAutoFolded) return true;
  const brief = getFreshBrief(row);
  if (!brief) return false;
  if (brief.label === 'promo' && brief.importance === 'low') return true;
  if (typeof brief.noiseConfidence === 'number' && brief.noiseConfidence >= 0.8) {
    return true;
  }
  if (brief.kind === 'fyi' && brief.label === 'promo' && brief.noiseConfidence == null) {
    return true;
  }
  return false;
}

/** True when a row needs the user's attention (`Labels.swift:310-312` with freshBrief & promoAutoFold). */
export function isRowNeedsYou(
  row: InboxRow,
  opts: { promoAutoFold?: boolean } = {}
): boolean {
  const promoAutoFold = opts.promoAutoFold ?? true;
  if (row.thread.isBulk && !row.thread.isStarred) return false;
  if (isPromoAutoFoldedRow(row, promoAutoFold)) return false;
  if (row.isHandled) return false;
  const brief = getFreshBrief(row);
  return brief?.kind === 'needsYou';
}

/** Finds up to `limit` other threads from the same primary sender for the Cross-Thread Context strip. */
export function findCrossThreadRelated(
  row: InboxRow,
  allRows: readonly InboxRow[],
  limit = 4
): InboxRow[] {
  const primaryEmail = rowPrimaryAddress(row).email.trim().toLowerCase();
  if (!primaryEmail) return [];
  const related: InboxRow[] = [];
  for (const candidate of allRows) {
    if (candidate.id === row.id) continue;
    const candEmail = rowPrimaryAddress(candidate).email.trim().toLowerCase();
    if (candEmail === primaryEmail) {
      related.push(candidate);
      if (related.length >= limit) break;
    }
  }
  return related.sort((a, b) => Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate));
}

// MARK: - Deadlines (CONTRACT.md: dates only when quoted in email)

export interface DeadlineInfo {
  readonly short: string;
  readonly full: string;
  readonly tone: DeadlineTone;
  readonly spoken: string;
}

export function formatDeadlineInfo(
  deadline: Pick<BriefDeadline, 'date' | 'time'> | null | undefined,
  now: Date = new Date(),
  is24Hour = false
): DeadlineInfo | null {
  if (!deadline?.date) return null;
  const day = parseIsoDate(deadline.date);
  if (!day) return null;
  const todayIso = formatIsoDate(now);
  const days = diffCivilDays(todayIso, deadline.date);
  if (days === null) return null;

  const timeWord = deadline.time ? formatClock24ToLabel(deadline.time.slice(0, 5), is24Hour) : null;
  const timeSuffix = timeWord ? `, ${timeWord}` : '';
  const named = `${WEEKDAY_SHORT[day.getDay()]} ${formatDayMonth(day, now)}`;

  if (days < 0) {
    return {
      short: 'late',
      full: `${named}${timeSuffix} (late)`,
      tone: 'late',
      spoken: `Overdue, was due ${named}${timeSuffix}`,
    };
  }
  if (days === 0) {
    let isPast = false;
    if (deadline.time) {
      const [hh, mm] = deadline.time.split(':').map(Number);
      if (Number.isFinite(hh) && Number.isFinite(mm)) {
        const moment = new Date(day.getFullYear(), day.getMonth(), day.getDate(), hh, mm);
        if (now.getTime() > moment.getTime()) isPast = true;
      }
    }
    return {
      short: isPast ? 'late' : 'today',
      full: `today${timeSuffix}`,
      tone: isPast ? 'late' : 'soon',
      spoken: isPast ? `Late, due today${timeSuffix}` : `Due today${timeSuffix}`,
    };
  }
  if (days === 1) {
    return {
      short: 'tomorrow',
      full: `tomorrow${timeSuffix}`,
      tone: 'soon',
      spoken: `Due tomorrow${timeSuffix}`,
    };
  }
  if (days <= 6) {
    const wd = WEEKDAY_SHORT[day.getDay()];
    return {
      short: wd,
      full: `${WEEKDAY_LONG[day.getDay()]} ${formatDayMonth(day, now)}${timeSuffix}`,
      tone: 'plain',
      spoken: `Due ${WEEKDAY_LONG[day.getDay()]} ${formatDayMonth(day, now)}${timeSuffix}`,
    };
  }
  const shortDate = formatDayMonth(day, now);
  return {
    short: shortDate,
    full: `${named}${timeSuffix}`,
    tone: 'plain',
    spoken: `Due ${named}${timeSuffix}`,
  };
}

// MARK: - Snooze & Follow-Up Presets

export interface TimePreset {
  readonly id: string;
  readonly label: string;
  readonly hint: string;
  readonly iso: string;
}

export function formatSnoozeUntil(
  untilIso: string,
  now: Date = new Date(),
  is24Hour = false
): string {
  const target = new Date(untilIso);
  if (!Number.isFinite(target.getTime())) return '';
  const diff = diffCivilDays(formatIsoDate(now), formatIsoDate(target));
  const clock = formatTimeOfDay(target, is24Hour);
  if (diff === 0) return `${clock} today`;
  if (diff === 1) return `tomorrow ${clock}`;
  if (diff !== null && diff > 1 && diff < 7) return `${WEEKDAY_LONG[target.getDay()]} ${clock}`;
  return `${WEEKDAY_SHORT[target.getDay()]} ${formatDayMonth(target, now)}, ${clock}`;
}

/** The same time as short as it can be said, beside a choice or at a line's end: "5 pm", "Fri 8 am". */
export function shortSnoozeTime(target: Date, now: Date, is24Hour: boolean): string {
  const clock = formatTimeOfDay(target, is24Hour);
  return formatIsoDate(target) === formatIsoDate(now) ? clock : `${WEEKDAY_SHORT[target.getDay()]} ${clock}`;
}

export function computeSnoozePresets(
  now: Date = new Date(),
  prefs?: Pick<Preferences, 'snoozeLaterHours' | 'snoozeMorningHour' | 'snoozeWeekendHour' | 'clock'>
): TimePreset[] {
  const is24 = is24HourClock(prefs);
  const laterHours = prefs?.snoozeLaterHours ?? 3;
  const morningHour = prefs?.snoozeMorningHour ?? 8;
  const weekendHour = prefs?.snoozeWeekendHour ?? 9;

  const later = new Date(now.getTime() + laterHours * 3_600_000);
  later.setMinutes(Math.ceil(later.getMinutes() / 15) * 15, 0, 0);

  const tomorrow = addLocalDays(startOfLocalDay(now), 1);
  tomorrow.setHours(morningHour, 0, 0, 0);

  // This weekend (upcoming Saturday at snoozeWeekendHour; if already Sat/Sun, next Saturday)
  const dayOfWeek = now.getDay(); // 0=Sun..6=Sat
  const daysToSaturday = dayOfWeek === 6 ? 7 : (6 - dayOfWeek + 7) % 7 || 7;
  const thisWeekend = addLocalDays(startOfLocalDay(now), daysToSaturday);
  thisWeekend.setHours(weekendHour, 0, 0, 0);

  // Next Monday at morningHour
  const daysToMonday = dayOfWeek === 0 ? 1 : 8 - dayOfWeek;
  const nextWeek = addLocalDays(startOfLocalDay(now), daysToMonday);
  nextWeek.setHours(morningHour, 0, 0, 0);

  const presets: TimePreset[] = [
    {
      id: 'later-today',
      label: 'Later today',
      hint: shortSnoozeTime(later, now, is24),
      iso: later.toISOString(),
    },
    {
      id: 'tomorrow-morning',
      label: 'Tomorrow morning',
      hint: shortSnoozeTime(tomorrow, now, is24),
      iso: tomorrow.toISOString(),
    },
  ];

  // Include "This weekend" whenever it isn't the same day as tomorrow morning
  if (formatIsoDate(thisWeekend) !== formatIsoDate(tomorrow)) {
    presets.push({
      id: 'this-weekend',
      label: 'This weekend',
      hint: shortSnoozeTime(thisWeekend, now, is24),
      iso: thisWeekend.toISOString(),
    });
  }

  presets.push({
    id: 'next-week',
    label: 'Next week',
    hint: shortSnoozeTime(nextWeek, now, is24),
    iso: nextWeek.toISOString(),
  });

  return presets;
}

export function computeFollowUpPresets(now: Date = new Date()): TimePreset[] {
  const base = startOfLocalDay(now);
  const make = (days: number, label: string): TimePreset => {
    const d = addLocalDays(base, days);
    d.setHours(9, 0, 0, 0);
    return {
      id: `followup-${days}d`,
      label,
      hint: `${WEEKDAY_SHORT[d.getDay()]} ${formatDayMonth(d, now)}`,
      iso: d.toISOString(),
    };
  };
  return [
    make(1, 'In 1 day'),
    make(3, 'In 3 days'),
    make(7, 'In 1 week'),
  ];
}

// MARK: - Calendar Events & Invitations

export interface EventRange {
  readonly start: Date;
  readonly end: Date;
  readonly isAllDay: boolean;
}

export function briefEventToRange(event: BriefEvent | null | undefined): EventRange | null {
  if (!event?.date) return null;
  const day = parseIsoDate(event.date);
  if (!day) return null;
  if (!event.time) {
    return {
      start: day,
      end: addLocalDays(day, 1),
      isAllDay: true,
    };
  }
  const [sh, sm] = event.time.split(':').map(Number);
  if (!Number.isFinite(sh) || !Number.isFinite(sm)) return null;
  const start = new Date(day.getFullYear(), day.getMonth(), day.getDate(), sh, sm, 0, 0);
  let end = new Date(start.getTime() + 60 * 60_000);
  if (event.endTime) {
    const [eh, em] = event.endTime.split(':').map(Number);
    if (Number.isFinite(eh) && Number.isFinite(em)) {
      const candidate = new Date(day.getFullYear(), day.getMonth(), day.getDate(), eh, em, 0, 0);
      if (candidate.getTime() > start.getTime()) end = candidate;
    }
  }
  return { start, end, isAllDay: false };
}

export function formatBriefEventWhen(
  event: BriefEvent,
  now: Date = new Date(),
  is24Hour = false
): string {
  const day = parseIsoDate(event.date);
  const dayLabel = day
    ? `${WEEKDAY_LONG[day.getDay()]} ${formatDayMonth(day, now)}`
    : event.date;
  let out = dayLabel;
  if (event.time) {
    out += `, ${formatClock24ToLabel(event.time.slice(0, 5), is24Hour)}`;
    if (event.endTime) {
      out += ` to ${formatClock24ToLabel(event.endTime.slice(0, 5), is24Hour)}`;
    }
  }
  if (event.place) {
    out += `, ${event.place}`;
  }
  return out;
}

export function formatInvitationWhen(
  invite: Invitation,
  now: Date = new Date(),
  is24Hour = false
): string {
  if (!invite.start) return 'Check the email for the date and time.';
  const start = new Date(invite.start);
  if (!Number.isFinite(start.getTime())) return 'Check the email for the date and time.';
  let out = `${WEEKDAY_LONG[start.getDay()]} ${formatDayMonth(start, now)}`;
  if (!invite.isAllDay) {
    out += `, ${formatTimeOfDay(start, is24Hour)}`;
    if (invite.end) {
      const end = new Date(invite.end);
      if (Number.isFinite(end.getTime())) {
        out += ` to ${formatTimeOfDay(end, is24Hour)}`;
      }
    }
  } else {
    out += ', all day';
  }
  if (invite.repeats) out += ', repeats';
  return out;
}

export interface ConflictCheckResult {
  readonly clash: boolean;
  readonly text: string;
}

export function checkCalendarConflict(
  start: Date,
  end: Date,
  isAllDay: boolean,
  events: readonly CalendarEvent[],
  hiddenCalendarIds: readonly string[],
  excludeUid?: string | null,
  is24Hour = false
): ConflictCheckResult | null {
  if (isAllDay) return null;
  const hidden = new Set(hiddenCalendarIds);
  const startMs = start.getTime();
  const endMs = end.getTime();
  if (!Number.isFinite(startMs) || !Number.isFinite(endMs)) return null;

  for (const ev of events) {
    if (hidden.has(ev.calendarId)) continue;
    if (ev.isAllDay || ev.isFree || ev.myResponse === 'declined') continue;
    if (excludeUid && ev.iCalUid === excludeUid) continue;
    const evStart = Date.parse(ev.start);
    const evEnd = Date.parse(ev.end);
    if (!Number.isFinite(evStart) || !Number.isFinite(evEnd)) continue;
    if (evStart < endMs && evEnd > startMs) {
      return {
        clash: true,
        text: `Clashes with ${ev.title} (${formatTimeOfDay(new Date(evStart), is24Hour)})`,
      };
    }
  }
  return { clash: false, text: "You're free then" };
}

// MARK: - Files, Thread Messages & Safe URLs

export function formatFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
  if (bytes < 1024) return `${bytes} B`;
  const kb = bytes / 1024;
  if (kb < 1024) return `${Math.round(kb)} KB`;
  const mb = kb / 1024;
  return `${mb.toFixed(1)} MB`;
}

/** First non-greeting sentence of a plain-text email body for folded message headers. */
export function firstSentence(text: string): string {
  const flat = text
    .slice(0, 600)
    .replace(/\r?\n+/g, ' ')
    .replace(/\s{2,}/g, ' ')
    .trim();
  const withoutGreeting = flat.replace(
    /^(hi|hey|hello|dear|yo)\b[^,.!?]{0,30}[,.!]?\s*/i,
    ''
  );
  const match = /^(.+?[.!?])(\s|$)/.exec(withoutGreeting);
  return (match ? match[1] : withoutGreeting).trim();
}

function isPrivateOrLocalHost(hostname: string): boolean {
  const h = hostname.toLowerCase();
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h === '::1' ||
    h === '[::1]'
  ) {
    return true;
  }
  if (/^127\./.test(h) || /^10\./.test(h) || /^192\.168\./.test(h) || /^169\.254\./.test(h)) {
    return true;
  }
  const m172 = /^172\.(\d+)\./.exec(h);
  if (m172) {
    const second = Number(m172[1]);
    if (second >= 16 && second <= 31) return true;
  }
  return false;
}

export interface UnsubscribeInfo {
  readonly httpsUrl: string | null;
  readonly mailto: { readonly address: string; readonly subject: string; readonly body: string } | null;
  readonly supportsOneClick: boolean;
}

/** Parses RFC 2369 `List-Unsubscribe` (`https://` and `mailto:`) and RFC 8058 `List-Unsubscribe-Post`. */
export function extractUnsubscribeInfo(
  listUnsubscribe: string | null | undefined,
  listUnsubscribePost?: string | null | undefined
): UnsubscribeInfo | null {
  if (!listUnsubscribe) return null;
  const matches = listUnsubscribe.match(/<([^>]+)>/g);
  if (!matches) return null;

  let httpsUrl: string | null = null;
  let mailto: UnsubscribeInfo['mailto'] = null;

  for (const raw of matches) {
    const candidate = raw.slice(1, -1).trim();
    try {
      const parsed = new URL(candidate);
      if (
        !httpsUrl &&
        parsed.protocol === 'https:' &&
        parsed.hostname &&
        !isPrivateOrLocalHost(parsed.hostname)
      ) {
        httpsUrl = parsed.toString();
      } else if (!mailto && parsed.protocol === 'mailto:') {
        const address = decodeURIComponent(parsed.pathname).trim();
        if (address.includes('@')) {
          mailto = {
            address,
            subject: parsed.searchParams.get('subject') ?? 'Unsubscribe',
            body: parsed.searchParams.get('body') ?? 'Please unsubscribe me from this list.',
          };
        }
      }
    } catch {
      // Ignore malformed header entry
    }
  }

  if (!httpsUrl && !mailto) return null;
  const supportsOneClick =
    Boolean(httpsUrl) &&
    Boolean(listUnsubscribePost && /List-Unsubscribe\s*=\s*One-Click/i.test(listUnsubscribePost));

  return { httpsUrl, mailto, supportsOneClick };
}

/** Extracts a strictly validated public `https://` URL from RFC 2369 `List-Unsubscribe` header. */
export function extractSafeUnsubscribeUrl(header: string | null | undefined): string | null {
  return extractUnsubscribeInfo(header)?.httpsUrl ?? null;
}

export function isSafeExternalUrl(rawUrl: string | null | undefined): boolean {
  if (!rawUrl) return false;
  try {
    const parsed = new URL(rawUrl.trim());
    return parsed.protocol === 'https:' || parsed.protocol === 'http:' || parsed.protocol === 'mailto:';
  } catch {
    return false;
  }
}

export function getWoozyPlatformApi(): WoozyPlatformAPI | null {
  if (typeof window === 'undefined') return null;
  const p = window.woozy?.platform;
  if (p && typeof p === 'object') {
    return p as WoozyPlatformAPI;
  }
  return null;
}

export async function openExternalUrlSafely(rawUrl: string): Promise<boolean> {
  if (!isSafeExternalUrl(rawUrl)) return false;
  const trimmed = rawUrl.trim();
  if (typeof window !== 'undefined') {
    const platform = getWoozyPlatformApi();
    if (platform?.openExternal) {
      const res = await platform.openExternal(trimmed);
      return Boolean(res?.ok);
    }
    if (window.woozy?.openExternal) {
      await window.woozy.openExternal(trimmed);
      return true;
    }
    window.open(trimmed, '_blank', 'noopener,noreferrer');
    return true;
  }
  return false;
}

// MARK: - Inbox Row Helpers & Smart Auto-Sort Section Grouping

export function rowPrimaryAddress(row: InboxRow): MailAddress {
  const lastIncoming = getLastIncomingMessage(row);
  return (
    lastIncoming?.from ??
    row.thread.messages[0]?.from ?? {
      name: null,
      email: row.account.email,
      displayName: row.account.email,
    }
  );
}

export function rowSenderDisplay(row: InboxRow, filter: MailFilter): string {
  const allFromMe =
    row.thread.messages.length > 0 && row.thread.messages.every((m) => m.isFromMe);
  if (filter === 'sent' || allFromMe) {
    const to = row.thread.messages[row.thread.messages.length - 1]?.to[0];
    if (to) return `To ${to.displayName}`;
  }
  return rowPrimaryAddress(row).displayName;
}

/** "No reply in 3 days.", counted from when he wrote (Core FollowingUp.words). */
export function noReplyWords(followUp: { readonly since: string } | null, now: Date): string {
  const days = followUp ? Math.floor((now.getTime() - Date.parse(followUp.since)) / 86_400_000) : 0;
  if (!(days >= 1)) return 'No reply yet.';
  if (days === 1) return 'No reply in a day.';
  return days < 14 ? `No reply in ${days} days.` : `No reply in ${Math.floor(days / 7)} weeks.`;
}

/** "Anything left?" rows in the order they are drawn: who is waiting on him, then who hasn't answered (Labels.swift InboxGroups.owed / silent). */
export function groupLeftRows(
  rows: readonly InboxRow[],
  owedKeys: ReadonlySet<string>
): { readonly owed: InboxRow[]; readonly silent: InboxRow[] } {
  return {
    owed: rows.filter((r) => owedKeys.has(r.id)),
    silent: rows.filter((r) => !owedKeys.has(r.id)),
  };
}

export interface GroupedInboxSections {
  /** Active follow-up reminders ("Remind me if no reply"): always first. */
  readonly noReply: InboxRow[];
  /** Non-bulk, unhandled, unreplied emails needing action (high-importance floated first). */
  readonly needsYou: InboxRow[];
  /** Replied non-bulk threads awaiting a reply (without an explicit follow-up reminder). */
  readonly waiting: InboxRow[];
  /** Non-bulk FYI emails. */
  readonly reading: InboxRow[];
  /** Unbriefed / stale-brief non-bulk threads awaiting AI triage. */
  readonly notSortedYet: InboxRow[];
  /** Collapsible fold: bulk receipts/newsletters + promo-auto-folded noise (starred NEVER folded!). */
  readonly everythingElse: InboxRow[];
  /** Threads explicitly marked as handled by the user. */
  readonly handled: InboxRow[];
}

export interface GroupInboxOptions {
  readonly smartAutoSort?: boolean;
  readonly promoAutoFold?: boolean;
}

/**
 * Groups inbox rows matching macOS v0.14.2 `Labels.swift:groupRows` with Smart Auto-Sort & Promo Auto-Fold:
 * 1. `noReply`: threads with an active `followUp` reminder lead the inbox.
 * 2. `everythingElse`: bulk mail AND promo-auto-folded rows — EXCEPT starred rows (`row.thread.isStarred`)
 *    and `senderRule === 'show'`, which are NEVER folded away!
 * 3. `needsYou`: fresh-briefed `needsYou` rows; when `smartAutoSort` is enabled, `importance === 'high'`
 *    floats cleanly to the top while preserving newest-first order within each tier.
 * 4. `notSortedYet`: non-bulk rows with no fresh brief yet (unbriefed or stale brief) — never falsely
 *    inflating `needsYou` before AI finishes scanning.
 * 5. `waiting`: replied non-bulk threads; `reading`: non-bulk FYI threads; `handled`: user-handled threads.
 */
export function groupInboxRows(
  rows: readonly InboxRow[],
  followUps: Record<string, FollowUp>,
  opts: GroupInboxOptions = {}
): GroupedInboxSections {
  const smartAutoSort = opts.smartAutoSort ?? true;
  const promoAutoFold = opts.promoAutoFold ?? true;

  const noReply: InboxRow[] = [];
  const needsYou: InboxRow[] = [];
  const waiting: InboxRow[] = [];
  const reading: InboxRow[] = [];
  const notSortedYet: InboxRow[] = [];
  const everythingElse: InboxRow[] = [];
  const handled: InboxRow[] = [];

  for (const row of rows) {
    const hasFollowUp = Boolean(row.followUp || followUps[row.id]);
    if (hasFollowUp) {
      noReply.push(row);
      continue;
    }

    if (row.isHandled) {
      handled.push(row);
      continue;
    }

    // Starred threads and `show` sender rules are NEVER folded into Everything else (Labels.swift:319)
    const isProtected = row.thread.isStarred || row.senderRule === 'show';

    if (row.thread.isBulk && !isProtected) {
      everythingElse.push(row);
      continue;
    }

    if (smartAutoSort && isPromoAutoFoldedRow(row, promoAutoFold)) {
      everythingElse.push(row);
      continue;
    }

    if (!row.thread.isBulk && row.thread.isReplied) {
      waiting.push(row);
      continue;
    }

    const brief = getFreshBrief(row);
    if (!brief) {
      notSortedYet.push(row);
      continue;
    }

    if (brief.kind === 'needsYou') {
      needsYou.push(row);
      continue;
    }

    reading.push(row);
  }

  // Float high-importance rows to the top of Needs you when Smart Auto-Sort is enabled
  const orderedNeedsYou =
    smartAutoSort && needsYou.length > 1
      ? [
          ...needsYou.filter((r) => getRowImportance(r) === 'high'),
          ...needsYou.filter((r) => getRowImportance(r) !== 'high'),
        ]
      : needsYou;

  return {
    noReply,
    needsYou: orderedNeedsYou,
    waiting,
    reading,
    notSortedYet,
    everythingElse,
    handled,
  };
}

// MARK: - Account Status & No-Account Banners (Labels.swift / InboxView.swift parity)

export const NO_ACCOUNTS_ERROR_KEY = 'accounts';
export const DEFAULT_NO_ACCOUNTS_MESSAGE =
  'No mail account is connected yet. Open Settings → Accounts to continue with Google or add another account.';

export interface AccountStatusBannerItem {
  readonly key: string;
  readonly tone: 'amber' | 'red';
  readonly text: string;
  readonly actionTitle: string;
}

/**
 * Builds the top-level account status / error banner list for InboxPane matching macOS `Labels.swift`:
 * (a) Special-cases `accId === 'accounts'` with amber tone, clean message without an `"accounts: "` prefix,
 *     and `actionTitle: 'Add account'`.
 * (b) Formats other `accountErrors` using each account's human-readable `label` (disambiguating duplicate
 *     labels with `(accId)`) instead of raw `accId`.
 * (c) Emits the amber no-account banner whenever `!isBootstrapping && statusMode === 'live' && accounts.length === 0
 *     && !accountErrors['accounts']` so it stays visible across all filter tabs (not just `'all'`).
 */
export function buildAccountStatusBanners(params: {
  accountErrors: Readonly<Record<string, string>>;
  accounts: readonly Pick<MailAccount, 'id' | 'label'>[];
  isBootstrapping: boolean;
  statusMode: 'live' | 'demo' | 'fallback';
}): AccountStatusBannerItem[] {
  const { accountErrors, accounts, isBootstrapping, statusMode } = params;
  const items: AccountStatusBannerItem[] = [];
  const labelById = new Map<string, string>();
  for (const acc of accounts) {
    const trimmedLabel = acc.label?.trim();
    if (trimmedLabel) {
      labelById.set(acc.id, trimmedLabel);
    }
  }

  const entries = Object.entries(accountErrors);
  const failingIds = entries
    .map(([id]) => id)
    .filter((id) => id !== NO_ACCOUNTS_ERROR_KEY);

  for (const [accId, rawMsg] of entries) {
    const trimmed = (rawMsg ?? '').trim();
    if (accId === NO_ACCOUNTS_ERROR_KEY) {
      items.push({
        key: accId,
        tone: 'amber',
        text: trimmed || DEFAULT_NO_ACCOUNTS_MESSAGE,
        actionTitle: 'Add account',
      });
      continue;
    }

    const label = labelById.get(accId);
    let displayName: string;
    if (label) {
      const shared = failingIds.filter((id) => labelById.get(id) === label).length > 1;
      displayName = shared ? `${label} (${accId})` : label;
    } else {
      displayName = accId;
    }

    items.push({
      key: accId,
      tone: 'red',
      text: trimmed ? `${displayName}: ${trimmed}` : `Couldn't get new ${displayName} mail.`,
      actionTitle: 'Accounts',
    });
  }

  if (
    !isBootstrapping &&
    statusMode === 'live' &&
    accounts.length === 0 &&
    !accountErrors[NO_ACCOUNTS_ERROR_KEY]
  ) {
    items.push({
      key: NO_ACCOUNTS_ERROR_KEY,
      tone: 'amber',
      text: DEFAULT_NO_ACCOUNTS_MESSAGE,
      actionTitle: 'Add account',
    });
  }

  return items;
}
