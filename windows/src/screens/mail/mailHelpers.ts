// Pure formatting, date/deadline/snooze, calendar conflict, URL safety, and inbox grouping helpers for the Mail screen.
import type { WoozyPlatformAPI } from '../../../electron/ipcTypes';
import type {
  BriefDeadline,
  BriefEvent,
  CalendarEvent,
  FollowUp,
  InboxRow,
  Invitation,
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
  if (diff === 0) return `Today, ${clock}`;
  if (diff === 1) return `Tomorrow, ${clock}`;
  return `${WEEKDAY_SHORT[target.getDay()]} ${formatDayMonth(target, now)}, ${clock}`;
}

export function computeSnoozePresets(
  now: Date = new Date(),
  prefs?: Pick<Preferences, 'snoozeLaterHours' | 'snoozeMorningHour' | 'clock'>
): TimePreset[] {
  const is24 = is24HourClock(prefs);
  const laterHours = prefs?.snoozeLaterHours ?? 3;
  const morningHour = prefs?.snoozeMorningHour ?? 8;

  const later = new Date(now.getTime() + laterHours * 3_600_000);
  later.setMinutes(Math.ceil(later.getMinutes() / 15) * 15, 0, 0);

  const tomorrow = addLocalDays(startOfLocalDay(now), 1);
  tomorrow.setHours(morningHour, 0, 0, 0);

  // Next Monday at morningHour
  const dayOfWeek = now.getDay(); // 0=Sun..6=Sat
  const daysToMonday = dayOfWeek === 0 ? 1 : 8 - dayOfWeek;
  const nextWeek = addLocalDays(startOfLocalDay(now), daysToMonday);
  nextWeek.setHours(morningHour, 0, 0, 0);

  return [
    {
      id: 'later-today',
      label: 'Later today',
      hint: formatSnoozeUntil(later.toISOString(), now, is24),
      iso: later.toISOString(),
    },
    {
      id: 'tomorrow-morning',
      label: 'Tomorrow morning',
      hint: formatSnoozeUntil(tomorrow.toISOString(), now, is24),
      iso: tomorrow.toISOString(),
    },
    {
      id: 'next-week',
      label: 'Next week',
      hint: formatSnoozeUntil(nextWeek.toISOString(), now, is24),
      iso: nextWeek.toISOString(),
    },
  ];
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

/** Extracts a strictly validated public `https://` URL from RFC 2369 `List-Unsubscribe` header. */
export function extractSafeUnsubscribeUrl(header: string | null | undefined): string | null {
  if (!header) return null;
  const matches = header.match(/<([^>]+)>/g);
  if (!matches) return null;
  for (const raw of matches) {
    const candidate = raw.slice(1, -1).trim();
    try {
      const parsed = new URL(candidate);
      if (parsed.protocol === 'https:' && parsed.hostname && !isPrivateOrLocalHost(parsed.hostname)) {
        return parsed.toString();
      }
    } catch {
      // Ignore malformed header entry.
    }
  }
  return null;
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

// MARK: - Inbox Row Helpers & Section Grouping

export function rowPrimaryAddress(row: InboxRow): MailAddress {
  const lastIncoming = [...row.thread.messages].reverse().find((m) => !m.isFromMe);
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

export interface GroupedInboxSections {
  readonly needsYou: InboxRow[];
  readonly waiting: InboxRow[];
  readonly reading: InboxRow[];
  readonly everythingElse: InboxRow[];
  readonly handled: InboxRow[];
}

/**
 * Splits inbox rows into clean non-overlapping sections:
 * - `needsYou`: active non-bulk, unhandled, unreplied emails needing action (or unsorted unread)
 * - `waiting`: threads with a follow-up reminder or replied threads awaiting a reply
 * - `reading`: non-bulk FYI threads
 * - `everythingElse`: collapsible bulk fold (receipts & newsletters) with `Archive all`
 * - `handled`: threads explicitly marked as handled by the user
 */
export function groupInboxRows(
  rows: readonly InboxRow[],
  followUps: Record<string, FollowUp>
): GroupedInboxSections {
  const needsYou: InboxRow[] = [];
  const waiting: InboxRow[] = [];
  const reading: InboxRow[] = [];
  const everythingElse: InboxRow[] = [];
  const handled: InboxRow[] = [];

  for (const row of rows) {
    if (row.isHandled) {
      handled.push(row);
      continue;
    }
    const hasFollowUp = Boolean(row.followUp || followUps[row.id]);
    if (hasFollowUp || (!row.thread.isBulk && row.thread.isReplied)) {
      waiting.push(row);
      continue;
    }
    if (row.thread.isBulk) {
      everythingElse.push(row);
      continue;
    }
    if (row.brief?.kind === 'needsYou' || (!row.brief && row.thread.isUnread)) {
      needsYou.push(row);
      continue;
    }
    reading.push(row);
  }

  return { needsYou, waiting, reading, everythingElse, handled };
}
