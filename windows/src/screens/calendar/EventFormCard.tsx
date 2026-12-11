// Exact 3-group FloatingCard (344px) for creating/editing calendar events and displaying read-only guest/view-only event cards per docs/DESIGN.md.
import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import {
  Chip,
  Dot,
  Dropdown,
  FilledField,
  FilledWord,
  FloatingCard,
  IconButton,
  LineField,
  MailButton,
  MailIcon,
  MenuWord,
  Segmented,
  SwitchToggle,
  TextButton,
  type MenuOption,
} from '../../components/ui';
import { useApp, type EventFormState } from '../../state/AppContext';
import {
  boxEdge,
  boxEdgeWidth,
  calendarMark,
  isSquareMark,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type {
  CalendarEvent,
  CalendarItem,
  CalendarReminder,
  CalendarRepeatRule,
  EventDraft,
  InboxRow,
  InviteAnswer,
  SeriesScope,
} from '../../types/models';
import { firstDayOfWeek } from '../../utils/calendarLayout';
import { addLocalDays, formatIsoDate, startOfLocalDay } from '../../utils/dateParser';
import {
  canEditEvent,
  computeDefaultNewEventTimes,
  EVENT_CARD_LABEL_WIDTH,
  EVENT_CARD_WIDTH,
  formatClock,
  formatDayWell,
  formatDurationWords,
  formatEventTimeWords,
  formatMonthHeading,
  getAllDaySpanDays,
  getCalendarColorRgba,
  getCalendarForEvent,
  getEventSupportedScopes,
  getSafeExternalUrl,
  getWeekdayInitials,
  isSameLocalDay,
  openSafeExternalUrl,
  parseTypedClockInput,
  REMINDER_OPTIONS,
  REPEAT_OPTIONS,
  setLastUsedEventDuration,
} from './calendarHelpers';

type DetailKey = 'place' | 'notes' | 'repeat' | 'alert';
type LengthPreset = '30' | '60' | '120' | 'allDay' | 'custom';

export interface EventFormCardProps {
  /** Active editable form state (create or edit), or null when showing a read-only event card. */
  readonly form: EventFormState | null;
  /** Event being viewed (read-only) or edited. */
  readonly event: CalendarEvent | null;
  readonly now: Date;
  readonly maxHeight?: number;
  readonly shakeKey?: number;
  readonly initialConfirmMode?: 'delete' | 'seriesDelete' | null;
  readonly onDirtyChange?: (dirty: boolean) => void;
  readonly onDeleteEvent?: (event: CalendarEvent, scope: SeriesScope) => Promise<void> | void;
  readonly onSeriesMutated?: () => void;
  readonly onDiscardDirty?: (snapshot: { calendarId: string; draft: EventDraft }) => void;
  readonly onClose: () => void;
}

export function EventFormCard({
  form,
  event,
  now,
  maxHeight,
  shakeKey = 0,
  initialConfirmMode = null,
  onDirtyChange,
  onDeleteEvent,
  onSeriesMutated,
  onDiscardDirty,
  onClose,
}: EventFormCardProps): React.ReactElement | null {
  const { bridge, calendars, mailRows, openThreadInMail, respondToInvite, pushToast, refreshCalendar } =
    useApp();

  // Linked source email (if any thread has this event linked)
  const linkedEmail = useMemo<InboxRow | null>(() => {
    if (!event) return null;
    return (
      mailRows.find(
        (r) =>
          r.event?.created.id === event.eventId ||
          r.event?.created.id === event.id
      ) ?? null
    );
  }, [event, mailRows]);

  // Read-only card when viewing an event with external guests or on a view-only calendar
  if (event && (!form || !canEditEvent(event, calendars))) {
    return (
      <ReadOnlyEventCard
        event={event}
        calendars={calendars}
        now={now}
        maxHeight={maxHeight}
        linkedEmail={linkedEmail}
        onOpenEmail={(key) => void openThreadInMail(key)}
        onRespond={async (answer) => {
          const prevResponse = event.myResponse;
          const wholeSeries = event.isRecurring;
          const ok = await respondToInvite({
            eventId: event.id,
            answer,
            wholeSeries,
          });
          if (ok) {
            if (wholeSeries) {
              void refreshCalendar();
            }
            if (prevResponse && prevResponse !== answer) {
              const label =
                answer === 'accepted'
                  ? 'Accepted'
                  : answer === 'tentative'
                    ? 'Maybe'
                    : 'Declined';
              pushToast({
                text: `${label} "${event.title}"`,
                tone: 'done',
                action: 'Undo',
                durationMs: 6000,
                onAction: () => {
                  void bridge
                    .rpc('calendar.respondInvite', {
                      eventId: event.id,
                      answer: prevResponse,
                      wholeSeries,
                    })
                    .then(() => {
                      if (wholeSeries) void refreshCalendar();
                    })
                    .catch(() => {});
                },
              });
            }
          }
          return ok;
        }}
        onClose={onClose}
      />
    );
  }

  if (!form || !form.open) return null;

  return (
    <EditableEventFormCard
      form={form}
      editingEvent={form.mode === 'edit' ? event : null}
      calendars={calendars}
      now={now}
      maxHeight={maxHeight}
      shakeKey={shakeKey}
      initialConfirmMode={initialConfirmMode}
      linkedEmail={linkedEmail}
      onOpenEmail={(key) => void openThreadInMail(key)}
      onDirtyChange={onDirtyChange}
      onDeleteEvent={onDeleteEvent}
      onSeriesMutated={onSeriesMutated}
      onDiscardDirty={onDiscardDirty}
      onClose={onClose}
    />
  );
}

// MARK: - Read-Only Event Card (guests or view-only calendar)

interface ReadOnlyEventCardProps {
  readonly event: CalendarEvent;
  readonly calendars: readonly CalendarItem[];
  readonly now: Date;
  readonly maxHeight?: number;
  readonly linkedEmail: InboxRow | null;
  readonly onOpenEmail: (threadKey: string) => void;
  readonly onRespond: (answer: InviteAnswer) => Promise<boolean>;
  readonly onClose: () => void;
}

function ReadOnlyEventCard({
  event,
  calendars,
  now,
  maxHeight,
  linkedEmail,
  onOpenEmail,
  onRespond,
  onClose,
}: ReadOnlyEventCardProps): React.ReactElement {
  const { preferences } = useApp();
  const ink = useInk();
  const [rsvpSending, setRsvpSending] = useState<InviteAnswer | null>(null);
  const [localAnswer, setLocalAnswer] = useState<InviteAnswer | null>(
    event.myResponse === 'accepted' ||
      event.myResponse === 'tentative' ||
      event.myResponse === 'declined'
      ? event.myResponse
      : null
  );

  useEffect(() => {
    setLocalAnswer(
      event.myResponse === 'accepted' ||
        event.myResponse === 'tentative' ||
        event.myResponse === 'declined'
        ? event.myResponse
        : null
    );
  }, [event.id, event.myResponse]);

  const cal = getCalendarForEvent(event, calendars);
  const color = getCalendarColorRgba(event.calendarId, calendars);
  const titleTypo = resolveRoleTypography(ink, 'title', 600, 'display');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const hasGuests = event.guestCount > 0;
  // C-12: Only show RSVP chips when the user is an invitee (`myResponse !== null`), never for organizers or view-only shared calendars.
  const canRsvp = hasGuests && event.myResponse !== null;
  const viewOnly = cal ? !cal.canEdit : !event.canChange;
  const safeMeetUrl = getSafeExternalUrl(event.meetingUrl, true);
  const safeWebUrl = getSafeExternalUrl(event.webUrl, false);

  const calMetaParts: string[] = [cal?.title ?? 'Calendar'];
  if (hasGuests) {
    calMetaParts.push(event.guestCount === 1 ? '1 guest' : `${event.guestCount} guests`);
  }
  if (event.isRecurring) calMetaParts.push('repeats');

  const handleRsvp = async (ans: InviteAnswer): Promise<void> => {
    const prev = localAnswer;
    setRsvpSending(ans);
    setLocalAnswer(ans);
    try {
      const ok = await onRespond(ans);
      if (!ok) {
        setLocalAnswer(prev);
      }
    } catch {
      setLocalAnswer(prev);
    } finally {
      setRsvpSending(null);
    }
  };

  return (
    <FloatingCard
      width={EVENT_CARD_WIDTH}
      role="dialog"
      aria-label="Event details"
      style={{
        maxHeight,
        overflowY: 'auto',
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
      }}
    >
      {/* Title + Close Button (read-only card has no commit footer unless Join exists) */}
      <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
        <h3
          style={{
            margin: 0,
            flex: 1,
            minWidth: 0,
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            letterSpacing: titleTypo.letterSpacingPx,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
            display: '-webkit-box',
            WebkitLineClamp: 3,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {event.title}
        </h3>
        <IconButton
          icon="xmark"
          label="Close"
          help="Close, Esc"
          size="compact"
          onClick={onClose}
          style={{ marginRight: -SPACE.xs }}
        />
      </div>

      {/* Plain Text Detail Rows */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
        <div
          style={{
            minHeight: HEIGHT.compact,
            display: 'flex',
            alignItems: 'center',
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            lineHeight: bodyTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          {formatEventTimeWords(event, now, preferences.clock)}
        </div>

        <div
          style={{
            minHeight: HEIGHT.compact,
            display: 'flex',
            alignItems: 'center',
            gap: 6,
          }}
        >
          <Dot color={calendarMark(ink, color)} size={8} />
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {calMetaParts.join(', ')}
          </span>
        </div>

        {event.location && (
          <CardDetailRow label="At">
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.primary),
                userSelect: 'text',
              }}
            >
              {event.location}
            </span>
          </CardDetailRow>
        )}

        {event.notes && (
          <CardDetailRow label="Notes">
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.primary),
                userSelect: 'text',
                display: '-webkit-box',
                WebkitLineClamp: 8,
                WebkitBoxOrient: 'vertical',
                overflow: 'hidden',
                whiteSpace: 'pre-wrap',
              }}
            >
              {event.notes}
            </span>
          </CardDetailRow>
        )}
      </div>

      {/* RSVP Answer Chips for Guest Invites (strictly gated on myResponse !== null per C-12) */}
      {canRsvp && (
        <div
          role="group"
          aria-label="Your answer"
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.xl,
            minHeight: HEIGHT.compact,
          }}
        >
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
              whiteSpace: 'nowrap',
            }}
          >
            Going?
          </span>
          {(
            [
              ['accepted', 'Accept'],
              ['tentative', 'Maybe'],
              ['declined', 'Decline'],
            ] as const
          ).map(([ans, label]) => (
            <Chip
              key={ans}
              kind="choice"
              title={label}
              on={localAnswer === ans}
              busy={rsvpSending === ans}
              disabled={rsvpSending !== null}
              onClick={() => void handleRsvp(ans)}
            />
          ))}
        </div>
      )}

      {/* Link Row & Read-Only Explanation */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
        {safeWebUrl ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.l }}>
            <TextButton
              title={hasGuests ? 'Change in Google Calendar' : 'Open in Google Calendar'}
              tone="accent"
              leaves
              help={
                hasGuests
                  ? 'It has guests, so change it there: they may be emailed about a change.'
                  : viewOnly
                    ? 'This calendar is view only'
                    : undefined
              }
              onClick={() => openSafeExternalUrl(safeWebUrl, false)}
            />
          </div>
        ) : (
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {hasGuests
              ? 'It has guests, so change it in Google Calendar.'
              : 'This calendar is view only.'}
          </span>
        )}

        {linkedEmail && (
          <TextButton
            title={`From an email: ${linkedEmail.thread.subject}`}
            tone="accent"
            cuts
            onClick={() => onOpenEmail(linkedEmail.id)}
          />
        )}
      </div>

      {/* Footer: ONLY when a valid https meeting link can be joined */}
      {safeMeetUrl && (
        <div style={{ display: 'flex', alignItems: 'center', paddingTop: SPACE.xs }}>
          <MailButton
            title="Join"
            role="primary"
            size="compact"
            help={`Join the call: ${new URL(safeMeetUrl).host}`}
            onClick={() => openSafeExternalUrl(safeMeetUrl, true)}
          />
        </div>
      )}
    </FloatingCard>
  );
}

// MARK: - Editable Event Form Card (3-Group FloatingCard)

interface EditableEventFormCardProps {
  readonly form: EventFormState;
  readonly editingEvent: CalendarEvent | null;
  readonly calendars: readonly CalendarItem[];
  readonly now: Date;
  readonly maxHeight?: number;
  readonly shakeKey: number;
  readonly initialConfirmMode?: 'delete' | 'seriesDelete' | null;
  readonly linkedEmail: InboxRow | null;
  readonly onOpenEmail: (threadKey: string) => void;
  readonly onDirtyChange?: (dirty: boolean) => void;
  readonly onDeleteEvent?: (event: CalendarEvent, scope: SeriesScope) => Promise<void> | void;
  readonly onSeriesMutated?: () => void;
  readonly onDiscardDirty?: (snapshot: { calendarId: string; draft: EventDraft }) => void;
  readonly onClose: () => void;
}

function EditableEventFormCard({
  form,
  editingEvent,
  calendars,
  now,
  maxHeight,
  shakeKey,
  initialConfirmMode = null,
  linkedEmail,
  onOpenEmail,
  onDirtyChange,
  onDeleteEvent,
  onSeriesMutated,
  onDiscardDirty,
  onClose,
}: EditableEventFormCardProps): React.ReactElement {
  const {
    preferences,
    hiddenCalendarIds,
    updateEventFormDraft,
    createEvent,
    updateEvent,
    deleteEvent,
  } = useApp();
  const ink = useInk();

  const isCreate = form.mode === 'create';
  const draft = form.draft;
  const editableCalendars = useMemo(() => calendars.filter((c) => c.canEdit), [calendars]);
  const hiddenSet = useMemo(() => new Set(hiddenCalendarIds), [hiddenCalendarIds]);

  const [selectedCalId, setSelectedCalId] = useState(form.calendarId);
  useEffect(() => {
    setSelectedCalId(form.calendarId);
  }, [form.calendarId, form.mode, form.eventId]);

  // Snapshot initial draft to determine dirty state cleanly (C-10):
  // - Keyed on mode + eventId (NOT calendarId) so switching calendar never wipes dirty state.
  // - Prefilled create forms (Quick Add, Duplicate, Mail suggestion, Task drop) start dirty so outside click never silently discards them.
  const initialSnapshotRef = useRef<{
    formKey: string;
    json: string;
    initialCalId: string;
    startedPrefilled: boolean;
  }>({
    formKey: '',
    json: '',
    initialCalId: '',
    startedPrefilled: false,
  });
  const currentFormKey = `${form.mode}:${form.eventId ?? 'new'}`;
  if (initialSnapshotRef.current.formKey !== currentFormKey) {
    const prefilled =
      isCreate &&
      (draft.title.trim().length > 0 ||
        draft.location.trim().length > 0 ||
        draft.notes.trim().length > 0);
    initialSnapshotRef.current = {
      formKey: currentFormKey,
      json: JSON.stringify(draft),
      initialCalId: form.calendarId,
      startedPrefilled: prefilled,
    };
  }
  const isDirty = useMemo(
    () =>
      initialSnapshotRef.current.startedPrefilled ||
      selectedCalId !== initialSnapshotRef.current.initialCalId ||
      JSON.stringify(draft) !== initialSnapshotRef.current.json,
    [draft, selectedCalId]
  );

  useEffect(() => {
    onDirtyChange?.(isDirty);
  }, [isDirty, onDirtyChange]);

  // Time text fields synced with draft.start & draft.end
  const [startText, setStartText] = useState(() =>
    formatClock(new Date(draft.start), preferences.clock)
  );
  const [endText, setEndText] = useState(() =>
    formatClock(new Date(draft.end), preferences.clock)
  );
  const [focusedTimeField, setFocusedTimeField] = useState<'start' | 'end' | null>(null);

  useEffect(() => {
    if (focusedTimeField !== 'start') {
      const d = new Date(draft.start);
      if (Number.isFinite(d.getTime())) setStartText(formatClock(d, preferences.clock));
    }
  }, [draft.start, preferences.clock, focusedTimeField]);

  useEffect(() => {
    if (focusedTimeField !== 'end') {
      const d = new Date(draft.end);
      if (Number.isFinite(d.getTime())) setEndText(formatClock(d, preferences.clock));
    }
  }, [draft.end, preferences.clock, focusedTimeField]);

  const [addedDetails, setAddedDetails] = useState<Set<DetailKey>>(() => new Set());
  const [hoveredDetail, setHoveredDetail] = useState<DetailKey | null>(null);
  const [focusedDetail, setFocusedDetail] = useState<DetailKey | null>(null);
  const [dayPickerOpen, setDayPickerOpen] = useState<'start' | 'end' | null>(null);
  const [quickTimeOpen, setQuickTimeOpen] = useState(false);
  const [chipMenuOpen, setChipMenuOpen] = useState<'repeat' | 'alert' | null>(null);
  const [errorText, setErrorText] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [confirmMode, setConfirmMode] = useState<'delete' | 'seriesSave' | 'seriesDelete' | null>(
    initialConfirmMode
  );
  useEffect(() => {
    if (initialConfirmMode) {
      setConfirmMode(initialConfirmMode);
    }
  }, [initialConfirmMode]);
  const [shaking, setShaking] = useState(false);

  const startDayAnchorRef = useRef<HTMLDivElement | null>(null);
  const endDayAnchorRef = useRef<HTMLDivElement | null>(null);
  const quickTimeAnchorRef = useRef<HTMLDivElement | null>(null);
  const repeatChipAnchorRef = useRef<HTMLDivElement | null>(null);
  const alertChipAnchorRef = useRef<HTMLDivElement | null>(null);

  // Capture-phase Esc closes inline confirmation without dismissing the whole event card (UX-022).
  useEffect(() => {
    if (!confirmMode) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setConfirmMode(null);
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [confirmMode]);

  // Trigger brief horizontal shake when clicking outside a dirty form
  const lastShakeRef = useRef(shakeKey);
  useEffect(() => {
    if (shakeKey !== lastShakeRef.current) {
      lastShakeRef.current = shakeKey;
      setShaking(true);
      const t = setTimeout(() => setShaking(false), 300);
      return () => clearTimeout(t);
    }
    return undefined;
  }, [shakeKey]);

  const startDate = useMemo(() => {
    const d = new Date(draft.start);
    return Number.isFinite(d.getTime()) ? d : new Date();
  }, [draft.start]);

  const endDate = useMemo(() => {
    const d = new Date(draft.end);
    return Number.isFinite(d.getTime()) ? d : new Date(startDate.getTime() + 60 * 60_000);
  }, [draft.end, startDate]);

  const allDaySpan = useMemo(
    () => getAllDaySpanDays({ start: draft.start, end: draft.end }),
    [draft.start, draft.end]
  );

  // Determine active length preset for new events
  const durationMinutes = useMemo(
    () => Math.max(0, Math.round((endDate.getTime() - startDate.getTime()) / 60_000)),
    [startDate, endDate]
  );

  const lengthPreset: LengthPreset = draft.isAllDay
    ? 'allDay'
    : durationMinutes === 30
      ? '30'
      : durationMinutes === 60
        ? '60'
        : durationMinutes === 120
          ? '120'
          : 'custom';

  const startUnreadable =
    !draft.isAllDay &&
    startText.trim().length > 0 &&
    parseTypedClockInput(startText) === null;
  const endUnreadable =
    !draft.isAllDay &&
    endText.trim().length > 0 &&
    parseTypedClockInput(endText, { hour: startDate.getHours(), minute: startDate.getMinutes() }) ===
      null;

  const setTimedStart = (nextStart: Date): void => {
    const keepMs = Math.max(15 * 60_000, endDate.getTime() - startDate.getTime());
    updateEventFormDraft({
      start: nextStart.toISOString(),
      end: new Date(nextStart.getTime() + keepMs).toISOString(),
    });
  };

  const applyStartClock = (raw: string): void => {
    const parsed = parseTypedClockInput(raw);
    if (!parsed) return;
    const nextStart = new Date(
      startDate.getFullYear(),
      startDate.getMonth(),
      startDate.getDate(),
      parsed.hour,
      parsed.minute,
      0,
      0
    );
    setTimedStart(nextStart);
  };

  const applyEndClock = (raw: string): void => {
    const parsed = parseTypedClockInput(raw, {
      hour: startDate.getHours(),
      minute: startDate.getMinutes(),
    });
    if (!parsed) return;
    let nextEnd = new Date(
      startDate.getFullYear(),
      startDate.getMonth(),
      startDate.getDate(),
      parsed.hour,
      parsed.minute,
      0,
      0
    );
    if (nextEnd.getTime() <= startDate.getTime()) {
      nextEnd = addLocalDays(nextEnd, 1);
    }
    updateEventFormDraft({ end: nextEnd.toISOString() });
  };

  const handleSetDay = (targetDay: Date): void => {
    const dayStart = startOfLocalDay(targetDay);
    if (draft.isAllDay) {
      const spanDays = Math.max(
        1,
        Math.round((allDaySpan.exclusiveEndDay.getTime() - allDaySpan.firstDay.getTime()) / 86_400_000)
      );
      updateEventFormDraft({
        start: dayStart.toISOString(),
        end: addLocalDays(dayStart, spanDays).toISOString(),
      });
    } else {
      const nextStart = new Date(
        dayStart.getFullYear(),
        dayStart.getMonth(),
        dayStart.getDate(),
        startDate.getHours(),
        startDate.getMinutes(),
        0,
        0
      );
      const keepMs = Math.max(15 * 60_000, endDate.getTime() - startDate.getTime());
      updateEventFormDraft({
        start: nextStart.toISOString(),
        end: new Date(nextStart.getTime() + keepMs).toISOString(),
      });
    }
    setDayPickerOpen(null);
  };

  const handleSetAllDayLastDay = (targetLastDay: Date): void => {
    const picked = startOfLocalDay(targetLastDay);
    const safeLast =
      picked.getTime() < allDaySpan.firstDay.getTime() ? allDaySpan.firstDay : picked;
    updateEventFormDraft({
      end: addLocalDays(safeLast, 1).toISOString(),
    });
    setDayPickerOpen(null);
  };

  const handleToggleAllDay = (nextAllDay: boolean): void => {
    if (nextAllDay) {
      const dayStart = startOfLocalDay(startDate);
      updateEventFormDraft({
        isAllDay: true,
        start: dayStart.toISOString(),
        end: addLocalDays(dayStart, 1).toISOString(),
      });
    } else {
      const defaults = computeDefaultNewEventTimes(startDate, now, preferences);
      updateEventFormDraft({
        isAllDay: false,
        start: defaults.start.toISOString(),
        end: defaults.end.toISOString(),
      });
    }
  };

  const handleSelectLengthPreset = (preset: LengthPreset): void => {
    if (preset === 'allDay') {
      handleToggleAllDay(true);
      return;
    }
    const mins = Number(preset);
    if (!Number.isFinite(mins) || mins <= 0) return;
    if (draft.isAllDay) {
      const dayStart = startOfLocalDay(startDate);
      const nextStart = new Date(
        dayStart.getFullYear(),
        dayStart.getMonth(),
        dayStart.getDate(),
        preferences.newEventHour || 9,
        0,
        0,
        0
      );
      updateEventFormDraft({
        isAllDay: false,
        start: nextStart.toISOString(),
        end: new Date(nextStart.getTime() + mins * 60_000).toISOString(),
      });
    } else {
      updateEventFormDraft({
        isAllDay: false,
        end: new Date(startDate.getTime() + mins * 60_000).toISOString(),
      });
    }
  };

  const handleCalendarChange = (nextCalId: string): void => {
    // C-10: Update selectedCalId locally without calling openNewEventForm so dirty state is preserved cleanly.
    setSelectedCalId(nextCalId);
  };

  // Detail visibility logic
  const shownDetails = useMemo<DetailKey[]>(() => {
    const out: DetailKey[] = [];
    if (draft.location.length > 0 || addedDetails.has('place')) out.push('place');
    if (draft.notes.length > 0 || addedDetails.has('notes')) out.push('notes');
    if (isCreate && (draft.repeatRule !== null || addedDetails.has('repeat'))) out.push('repeat');
    if (draft.reminder !== null || addedDetails.has('alert')) out.push('alert');
    return out;
  }, [draft.location, draft.notes, draft.repeatRule, draft.reminder, addedDetails, isCreate]);

  const unaddedDetails = useMemo<DetailKey[]>(() => {
    const shownSet = new Set(shownDetails);
    const order: DetailKey[] = isCreate
      ? ['place', 'notes', 'repeat', 'alert']
      : ['place', 'notes', 'alert'];
    return order.filter((k) => !shownSet.has(k));
  }, [shownDetails, isCreate]);

  const removeDetail = (key: DetailKey): void => {
    setAddedDetails((prev) => {
      const next = new Set(prev);
      next.delete(key);
      return next;
    });
    if (key === 'place') updateEventFormDraft({ location: '' });
    if (key === 'notes') updateEventFormDraft({ notes: '' });
    if (key === 'repeat') updateEventFormDraft({ repeatRule: null });
    if (key === 'alert') updateEventFormDraft({ reminder: null });
  };

  const performSubmit = async (scope: SeriesScope = 'single'): Promise<void> => {
    if (!draft.title.trim()) {
      setErrorText('Give this event a name');
      return;
    }
    if (startUnreadable || endUnreadable) {
      setErrorText('Type a time like 3pm, 15:30 or noon');
      return;
    }
    setErrorText(null);

    if (!isCreate && editingEvent?.isRecurring && confirmMode !== 'seriesSave') {
      setConfirmMode('seriesSave');
      return;
    }

    setSaving(true);
    try {
      const cleanDraft: EventDraft = {
        ...draft,
        title: draft.title.trim(),
      };
      if (isCreate) {
        const cal = calendars.find((c) => c.id === selectedCalId) ?? calendars[0];
        const created = await createEvent(
          cal?.id ?? form.calendarId,
          cal?.accountEmail ?? form.accountEmail,
          cleanDraft
        );
        if (created) {
          if (!cleanDraft.isAllDay && durationMinutes >= 15) {
            setLastUsedEventDuration(durationMinutes);
          }
          if (cleanDraft.repeatRule !== null) {
            onSeriesMutated?.();
          }
          onClose();
        }
      } else if (form.eventId) {
        const updated = await updateEvent(form.eventId, cleanDraft, scope);
        if (updated) {
          if (scope !== 'single') {
            onSeriesMutated?.();
          }
          onClose();
        }
      }
    } finally {
      setSaving(false);
      setConfirmMode(null);
    }
  };

  const performDelete = async (scope: SeriesScope = 'single'): Promise<void> => {
    if (!editingEvent) return;
    setSaving(true);
    try {
      if (onDeleteEvent) {
        await onDeleteEvent(editingEvent, scope);
      } else {
        await deleteEvent(editingEvent.id, scope);
      }
      onClose();
    } finally {
      setSaving(false);
      setConfirmMode(null);
    }
  };

  const supportedScopes = useMemo<readonly SeriesScope[]>(
    () => (editingEvent ? getEventSupportedScopes(editingEvent) : ['single', 'all']),
    [editingEvent]
  );

  const activeCalendar =
    calendars.find((c) => c.id === selectedCalId) ??
    calendars.find((c) => c.id === form.calendarId) ??
    calendars[0];
  const calColor = getCalendarColorRgba(activeCalendar?.id ?? form.calendarId, calendars);
  const calTail = `, just you${editingEvent?.isRecurring ? ', repeats' : ''}`;

  const calendarOptions = useMemo<MenuOption[]>(
    () =>
      editableCalendars.map((c) => ({
        value: c.id,
        label: hiddenSet.has(c.id) ? `${c.title}, hidden` : c.title,
        dot: calendarMark(ink, getCalendarColorRgba(c.id, calendars)),
      })),
    [editableCalendars, hiddenSet, ink, calendars]
  );

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const bodySemiTypo = resolveRoleTypography(ink, 'body', 600, 'display');

  const safeMeetUrl = editingEvent ? getSafeExternalUrl(editingEvent.meetingUrl, true) : null;
  const safeWebUrl = editingEvent ? getSafeExternalUrl(editingEvent.webUrl, false) : null;

  const displayError =
    errorText ?? (startUnreadable || endUnreadable ? 'Type a time like 3pm, 15:30 or noon' : null);

  return (
    <FloatingCard
      width={EVENT_CARD_WIDTH}
      role="dialog"
      aria-label={isCreate ? 'New event' : 'Change event'}
      style={{
        maxHeight,
        overflowY: 'auto',
        transform: shaking ? 'translateX(3px)' : undefined,
        transition: 'transform 75ms ease-in-out',
      }}
    >
      <div
        onKeyDown={(e) => {
          if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') {
            e.preventDefault();
            void performSubmit('single');
          }
        }}
      >
        {/* GROUP 1: Title + When + Length + Calendar */}
        <LineField
          label="Title"
          value={draft.title}
          onChange={(v) => {
            if (errorText) setErrorText(null);
            updateEventFormDraft({ title: v.replace(/[\r\n]+/g, ' ') });
          }}
          placeholder="New event"
          typeStyle="title"
          weight={600}
          placeholderWeight={400}
          restLine={false}
          maxLines={3}
          bad={errorText === 'Give this event a name' && !draft.title.trim()}
          autoFocus={isCreate}
          onKeyDown={(e) => {
            if (e.key === 'Enter' && !e.shiftKey) {
              e.preventDefault();
              void performSubmit('single');
            }
          }}
        />

        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.s,
            marginTop: SPACE.m,
          }}
        >
          {/* Row 1: FilledWord Day + Start -> End (or Last Day when All day) */}
          <div
            aria-label="When"
            style={{
              position: 'relative',
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
            }}
          >
            <div ref={startDayAnchorRef} style={{ position: 'relative', flexShrink: 0 }}>
              <FilledWord
                title={formatDayWell(draft.isAllDay ? allDaySpan.firstDay : startDate, now)}
                on={dayPickerOpen === 'start'}
                help="Pick the day"
                onClick={() =>
                  setDayPickerOpen((cur) => (cur === 'start' ? null : 'start'))
                }
              />
              {dayPickerOpen === 'start' && (
                <InlineDatePickerPopover
                  anchorRef={startDayAnchorRef}
                  selected={draft.isAllDay ? allDaySpan.firstDay : startDate}
                  now={now}
                  weekStart={preferences.weekStart}
                  onPick={handleSetDay}
                  onClose={() => setDayPickerOpen(null)}
                />
              )}
            </div>

            {draft.isAllDay ? (
              <>
                <MailIcon
                  icon="arrow.right"
                  size={ICON_SIZE.inline}
                  weight={500}
                  color={rgbaToCss(ink.secondary)}
                />
                <div ref={endDayAnchorRef} style={{ position: 'relative', flex: 1, minWidth: 0 }}>
                  <FilledWord
                    title={formatDayWell(allDaySpan.lastDay, now)}
                    on={dayPickerOpen === 'end'}
                    fills
                    help="Pick the last day"
                    onClick={() =>
                      setDayPickerOpen((cur) => (cur === 'end' ? null : 'end'))
                    }
                  />
                  {dayPickerOpen === 'end' && (
                    <InlineDatePickerPopover
                      anchorRef={endDayAnchorRef}
                      selected={allDaySpan.lastDay}
                      earliest={allDaySpan.firstDay}
                      now={now}
                      weekStart={preferences.weekStart}
                      onPick={handleSetAllDayLastDay}
                      onClose={() => setDayPickerOpen(null)}
                    />
                  )}
                </div>
              </>
            ) : (
              <>
                <div style={{ flex: 1, minWidth: 0 }}>
                  <FilledField
                    label="Starts"
                    value={startText}
                    onChange={(val) => {
                      setStartText(val);
                      applyStartClock(val);
                    }}
                    placeholder="Start"
                    digits
                    bad={startUnreadable}
                    onFocus={() => setFocusedTimeField('start')}
                    onBlur={() => {
                      setFocusedTimeField(null);
                      applyStartClock(startText);
                    }}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') {
                        e.preventDefault();
                        applyStartClock(startText);
                      }
                    }}
                  />
                </div>
                <MailIcon
                  icon="arrow.right"
                  size={ICON_SIZE.inline}
                  weight={500}
                  color={rgbaToCss(ink.secondary)}
                />
                <div style={{ flex: 1, minWidth: 0 }}>
                  <FilledField
                    label="Ends"
                    value={endText}
                    onChange={(val) => {
                      setEndText(val);
                      applyEndClock(val);
                    }}
                    placeholder="End"
                    digits
                    bad={endUnreadable}
                    onFocus={() => setFocusedTimeField('end')}
                    onBlur={() => {
                      setFocusedTimeField(null);
                      applyEndClock(endText);
                    }}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') {
                        e.preventDefault();
                        applyEndClock(endText);
                        void performSubmit('single');
                      }
                    }}
                  />
                </div>
                <div ref={quickTimeAnchorRef} style={{ position: 'relative', flexShrink: 0 }}>
                  <IconButton
                    icon="clock"
                    label="Pick a time"
                    help="Pick a start time or nudge by 15 minutes"
                    size="compact"
                    on={quickTimeOpen}
                    onClick={() => setQuickTimeOpen((v) => !v)}
                  />
                  {quickTimeOpen && (
                    <QuickTimeMenu
                      anchorRef={quickTimeAnchorRef}
                      currentStart={startDate}
                      clock={preferences.clock}
                      onPick={(nextStart) => {
                        setTimedStart(nextStart);
                        setQuickTimeOpen(false);
                      }}
                      onClose={() => setQuickTimeOpen(false)}
                    />
                  )}
                </div>
              </>
            )}
          </div>

          {/* Row 2: Length Presets Segmented (new events only) */}
          {isCreate && (
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
              <Segmented<LengthPreset>
                label="Length"
                size="compact"
                value={lengthPreset}
                options={[
                  { value: '30', title: '30 min', help: '30 min long' },
                  { value: '60', title: '1 h', help: '1 h long' },
                  { value: '120', title: '2 h', help: '2 h long' },
                  { value: 'allDay', title: 'All day', help: 'All day' },
                ]}
                onChange={handleSelectLengthPreset}
              />
              {lengthPreset === 'custom' && (
                <span
                  className="woozy-tabular-nums"
                  style={{
                    marginLeft: 'auto',
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    lineHeight: noteTypo.lineHeightCss,
                    color: rgbaToCss(ink.secondary),
                    whiteSpace: 'nowrap',
                  }}
                >
                  {formatDurationWords(durationMinutes)}
                </span>
              )}
            </div>
          )}

          {/* Row 3: Calendar Dropdown (or plain dot+name when editing / single calendar) */}
          {isCreate && editableCalendars.length > 1 ? (
            <Dropdown
              label="Calendar"
              value={activeCalendar?.id ?? selectedCalId}
              title={activeCalendar?.title ?? 'Calendar'}
              tail={calTail}
              dot={calendarMark(ink, calColor)}
              options={calendarOptions}
              onChange={handleCalendarChange}
            />
          ) : (
            <div
              title="Nobody is invited. Add guests in Google Calendar."
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.s,
                minHeight: HEIGHT.compact,
              }}
            >
              <Dot color={calendarMark(ink, calColor)} size={9} />
              <span
                style={{
                  fontFamily: bodyTypo.fontFamily,
                  fontSize: bodyTypo.fontSizePx,
                  lineHeight: bodyTypo.lineHeightCss,
                }}
              >
                <span style={{ color: rgbaToCss(ink.primary) }}>
                  {activeCalendar?.title ?? 'Calendar'}
                </span>
                <span style={{ color: rgbaToCss(ink.secondary) }}>{calTail}</span>
              </span>
            </div>
          )}
        </div>

        {/* HAIRLINE RULE separating Group 1 and Group 2 */}
        <div
          aria-hidden="true"
          style={{
            height: 'var(--ink-hairline)',
            backgroundColor: rgbaToCss(ink.rule),
            marginTop: SPACE.l,
            marginBottom: SPACE.l,
          }}
        />

        {/* GROUP 2: Extras (Added Detail Rows, Unadded Detail Chips, SwitchToggles) */}
        <div
          aria-label="Details"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.s,
          }}
        >
          {shownDetails.map((detail) => {
            const showRemove = hoveredDetail === detail || focusedDetail === detail;
            const labelMap: Record<DetailKey, string> = {
              place: 'At',
              notes: 'Notes',
              repeat: 'Repeats',
              alert: 'Alert',
            };
            return (
              <div
                key={detail}
                onMouseEnter={() => setHoveredDetail(detail)}
                onMouseLeave={() => setHoveredDetail((cur) => (cur === detail ? null : cur))}
              >
                <CardDetailRow label={labelMap[detail]}>
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: SPACE.s,
                      flex: 1,
                      minWidth: 0,
                    }}
                  >
                    <div style={{ flex: 1, minWidth: 0 }}>
                      {detail === 'place' && (
                        <LineField
                          label="Place"
                          value={draft.location}
                          onChange={(v) => updateEventFormDraft({ location: v })}
                          placeholder="Place"
                          typeStyle="note"
                          autoFocus={addedDetails.has('place') && !draft.location}
                          onFocus={() => setFocusedDetail('place')}
                          onBlur={() => setFocusedDetail((c) => (c === 'place' ? null : c))}
                          onKeyDown={(e) => {
                            if (e.key === 'Enter') {
                              e.preventDefault();
                              void performSubmit('single');
                            }
                          }}
                        />
                      )}
                      {detail === 'notes' && (
                        <LineField
                          label="Notes"
                          value={draft.notes}
                          onChange={(v) => updateEventFormDraft({ notes: v })}
                          placeholder="Anything to remember"
                          typeStyle="note"
                          maxLines={6}
                          autoFocus={addedDetails.has('notes') && !draft.notes}
                          onFocus={() => setFocusedDetail('notes')}
                          onBlur={() => setFocusedDetail((c) => (c === 'notes' ? null : c))}
                        />
                      )}
                      {detail === 'repeat' && (
                        <MenuWord
                          label="Repeat"
                          value={draft.repeatRule ?? 'none'}
                          options={[
                            ...REPEAT_OPTIONS.map((o) => ({ value: o.value, label: o.label })),
                            { value: 'none', label: "Doesn't repeat" },
                          ]}
                          onChange={(val) => {
                            if (val === 'none') {
                              removeDetail('repeat');
                            } else {
                              updateEventFormDraft({ repeatRule: val as CalendarRepeatRule });
                            }
                          }}
                        />
                      )}
                      {detail === 'alert' && (
                        <MenuWord
                          label="Alert"
                          value={draft.reminder ?? 'none'}
                          options={[
                            ...REMINDER_OPTIONS.map((o) => ({ value: o.value, label: o.label })),
                            {
                              value: 'none',
                              label: isCreate ? "Calendar's own alert" : 'Keep its alert',
                            },
                          ]}
                          onChange={(val) => {
                            if (val === 'none') {
                              removeDetail('alert');
                            } else {
                              updateEventFormDraft({ reminder: val as CalendarReminder });
                            }
                          }}
                        />
                      )}
                    </div>

                    <div
                      style={{
                        opacity: showRemove ? 1 : 0,
                        transition: 'opacity 120ms ease-out',
                        flexShrink: 0,
                      }}
                    >
                      <IconButton
                        icon="xmark"
                        label={`Remove ${labelMap[detail].toLowerCase()}`}
                        help="Remove"
                        size="compact"
                        onClick={() => removeDetail(detail)}
                      />
                    </div>
                  </div>
                </CardDetailRow>
              </div>
            );
          })}

          {/* Detail Chips Row (vanishes when none remain) */}
          {unaddedDetails.length > 0 && (
            <div
              style={{
                display: 'flex',
                flexWrap: 'wrap',
                gap: SPACE.s,
                position: 'relative',
              }}
            >
              {unaddedDetails.includes('place') && (
                <Chip
                  kind="detail"
                  title="Place"
                  icon="mappin"
                  onClick={() => {
                    setAddedDetails((prev) => new Set(prev).add('place'));
                    setFocusedDetail('place');
                  }}
                />
              )}
              {unaddedDetails.includes('notes') && (
                <Chip
                  kind="detail"
                  title="Notes"
                  icon="text.alignleft"
                  onClick={() => {
                    setAddedDetails((prev) => new Set(prev).add('notes'));
                    setFocusedDetail('notes');
                  }}
                />
              )}
              {unaddedDetails.includes('repeat') && (
                <div ref={repeatChipAnchorRef} style={{ position: 'relative' }}>
                  <Chip
                    kind="detail"
                    title="Repeat"
                    icon="repeat"
                    onClick={() =>
                      setChipMenuOpen((cur) => (cur === 'repeat' ? null : 'repeat'))
                    }
                  />
                  {chipMenuOpen === 'repeat' && (
                    <DetailChoicePopover
                      anchorRef={repeatChipAnchorRef}
                      label="Repeat"
                      options={REPEAT_OPTIONS}
                      onPick={(val) => {
                        updateEventFormDraft({ repeatRule: val as CalendarRepeatRule });
                        setAddedDetails((prev) => new Set(prev).add('repeat'));
                        setChipMenuOpen(null);
                      }}
                      onClose={() => setChipMenuOpen(null)}
                    />
                  )}
                </div>
              )}
              {unaddedDetails.includes('alert') && (
                <div ref={alertChipAnchorRef} style={{ position: 'relative' }}>
                  <Chip
                    kind="detail"
                    title="Alert"
                    icon="bell"
                    onClick={() =>
                      setChipMenuOpen((cur) => (cur === 'alert' ? null : 'alert'))
                    }
                  />
                  {chipMenuOpen === 'alert' && (
                    <DetailChoicePopover
                      anchorRef={alertChipAnchorRef}
                      label="Alert"
                      options={REMINDER_OPTIONS}
                      onPick={(val) => {
                        updateEventFormDraft({ reminder: val as CalendarReminder });
                        setAddedDetails((prev) => new Set(prev).add('alert'));
                        setChipMenuOpen(null);
                      }}
                      onClose={() => setChipMenuOpen(null)}
                    />
                  )}
                </div>
              )}
            </div>
          )}

          {/* SwitchToggle Row (Space.xl apart per DESIGN.md:113) */}
          <div
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              columnGap: SPACE.xl,
              rowGap: SPACE.xs,
              alignItems: 'center',
            }}
          >
            {!isCreate && (
              <SwitchToggle
                title="All day"
                checked={draft.isAllDay}
                onChange={handleToggleAllDay}
              />
            )}
            {isCreate && (
              <SwitchToggle
                title="Meet link"
                checked={draft.withMeet}
                help="Add a Google Meet link"
                onChange={(checked) => updateEventFormDraft({ withMeet: checked })}
              />
            )}
            <SwitchToggle
              title="Show as free"
              checked={draft.showAsFree}
              help="Others see this time as free"
              onChange={(checked) => updateEventFormDraft({ showAsFree: checked })}
            />
          </div>
        </div>

        {/* Link Row (when editing an existing event that has links) */}
        {(safeMeetUrl || safeWebUrl || linkedEmail) && (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xs,
              marginTop: SPACE.m,
            }}
          >
            {(safeMeetUrl || safeWebUrl) && (
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.l }}>
                {safeMeetUrl && (
                  <TextButton
                    title="Join call"
                    tone="accent"
                    leaves
                    help={`Join the call: ${new URL(safeMeetUrl).host}`}
                    onClick={() => openSafeExternalUrl(safeMeetUrl, true)}
                  />
                )}
                {safeWebUrl && (
                  <TextButton
                    title="Open in Google Calendar"
                    tone="accent"
                    leaves
                    onClick={() => openSafeExternalUrl(safeWebUrl, false)}
                  />
                )}
              </div>
            )}
            {linkedEmail && (
              <TextButton
                title={`From an email: ${linkedEmail.thread.subject}`}
                tone="accent"
                cuts
                onClick={() => onOpenEmail(linkedEmail.id)}
              />
            )}
          </div>
        )}

        {/* Inline Validation Error */}
        {displayError && (
          <div
            role="alert"
            style={{
              marginTop: SPACE.m,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.red),
            }}
          >
            {displayError}
          </div>
        )}

        {/* GROUP 3 / FOOTER (Single unwrapped row, or inline Delete/Series confirmation) */}
        <div style={{ marginTop: SPACE.l }}>
          {confirmMode === 'delete' && editingEvent ? (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.l,
              }}
            >
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Delete this event?
              </span>
              <div style={{ flex: 1 }} />
              <TextButton
                title="Keep"
                tone="quiet"
                onClick={() => setConfirmMode(null)}
              />
              <TextButton
                title="Delete"
                tone="destructive"
                busy={saving}
                onClick={() => void performDelete('single')}
              />
            </div>
          ) : confirmMode === 'seriesSave' || confirmMode === 'seriesDelete' ? (
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <span
                style={{
                  fontFamily: bodySemiTypo.fontFamily,
                  fontSize: bodySemiTypo.fontSizePx,
                  fontWeight: bodySemiTypo.fontWeight,
                  color: rgbaToCss(ink.primary),
                }}
              >
                {confirmMode === 'seriesDelete'
                  ? 'Delete which events?'
                  : 'Change which events?'}
              </span>
              <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-start', gap: SPACE.xs }}>
                {(
                  [
                    ['single', 'Only this event'],
                    ['future', 'This and following events'],
                    ['all', 'All events'],
                  ] as const
                )
                  .filter(([scope]) => supportedScopes.includes(scope))
                  .map(([scope, label]) =>
                  confirmMode === 'seriesSave' && scope === 'single' ? (
                    <MailButton
                      key={scope}
                      title={label}
                      role="primary"
                      size="compact"
                      busy={saving}
                      onClick={() => void performSubmit(scope)}
                    />
                  ) : (
                    <TextButton
                      key={scope}
                      title={label}
                      tone={confirmMode === 'seriesDelete' ? 'destructive' : 'accent'}
                      disabled={saving}
                      onClick={() =>
                        confirmMode === 'seriesDelete'
                          ? void performDelete(scope)
                          : void performSubmit(scope)
                      }
                    />
                  )
                )}
              </div>
              <div>
                <TextButton
                  title="Cancel"
                  tone="quiet"
                  help="Cancel, Esc"
                  onClick={() => setConfirmMode(null)}
                />
              </div>
            </div>
          ) : (
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
              {!isCreate && !isDirty ? (
                <MailButton
                  title="Done"
                  role="primary"
                  size="compact"
                  help="Close, Esc"
                  onClick={onClose}
                />
              ) : (
                <>
                  <MailButton
                    title={
                      saving
                        ? isCreate
                          ? 'Adding…'
                          : 'Saving…'
                        : isCreate
                          ? 'Add'
                          : 'Save'
                    }
                    role="primary"
                    size="compact"
                    busy={saving}
                    help={isCreate ? 'Add, Ctrl+Enter' : 'Save, Ctrl+Enter'}
                    onClick={() => void performSubmit('single')}
                  />
                  <TextButton
                    title={isDirty ? 'Discard' : 'Cancel'}
                    tone="quiet"
                    help="Close, Esc"
                    onClick={() => {
                      if (isDirty && onDiscardDirty) {
                        onDiscardDirty({ calendarId: selectedCalId, draft });
                      }
                      onClose();
                    }}
                    style={{ marginLeft: SPACE.s }}
                  />
                </>
              )}

              <div style={{ flex: 1 }} />

              {editingEvent && (
                <TextButton
                  title={editingEvent.isRecurring ? 'Delete this one' : 'Delete'}
                  tone="destructive"
                  help="Delete, with Undo, Del"
                  onClick={() =>
                    setConfirmMode(editingEvent.isRecurring ? 'seriesDelete' : 'delete')
                  }
                />
              )}
            </div>
          )}
        </div>
      </div>
    </FloatingCard>
  );
}

// MARK: - Internal Helper Rows & Popovers

function CardDetailRow({
  label,
  children,
}: {
  readonly label: string;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'baseline',
        gap: SPACE.s,
        minHeight: HEIGHT.compact,
      }}
    >
      <span
        aria-hidden="true"
        style={{
          width: EVENT_CARD_LABEL_WIDTH,
          flexShrink: 0,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
          whiteSpace: 'nowrap',
        }}
      >
        {label}
      </span>
      <div style={{ flex: 1, minWidth: 0 }}>{children}</div>
    </div>
  );
}

function useAnchoredPopoverPosition(
  anchorRef: React.RefObject<HTMLElement | null>,
  width: number,
  estHeight: number,
  align: 'left' | 'right' = 'left'
): { left: number; top: number } {
  const [pos, setPos] = useState<{ left: number; top: number }>({ left: 16, top: 64 });

  useLayoutEffect(() => {
    const compute = (): void => {
      const rect = anchorRef.current?.getBoundingClientRect();
      if (!rect || (rect.width === 0 && rect.height === 0)) return;
      const vw = typeof window !== 'undefined' ? window.innerWidth : 1280;
      const vh = typeof window !== 'undefined' ? window.innerHeight : 800;
      const margin = 8;
      const rawLeft = align === 'right' ? rect.right - width : rect.left;
      const clampedLeft = Math.max(margin, Math.min(rawLeft, vw - width - margin));
      const belowTop = rect.bottom + SPACE.xs;
      const fitsBelow = belowTop + estHeight <= vh - margin;
      const clampedTop = fitsBelow
        ? belowTop
        : Math.max(margin, Math.min(rect.top - estHeight - SPACE.xs, vh - estHeight - margin));
      setPos({ left: clampedLeft, top: clampedTop });
    };
    compute();
    window.addEventListener('resize', compute);
    window.addEventListener('scroll', compute, true);
    return () => {
      window.removeEventListener('resize', compute);
      window.removeEventListener('scroll', compute, true);
    };
  }, [anchorRef, width, estHeight, align]);

  return pos;
}

interface InlineDatePickerPopoverProps {
  readonly anchorRef: React.RefObject<HTMLElement | null>;
  readonly selected: Date;
  readonly earliest?: Date;
  readonly now: Date;
  readonly weekStart: 'monday' | 'sunday' | 'saturday';
  readonly onPick: (day: Date) => void;
  readonly onClose: () => void;
}

function InlineDatePickerPopover({
  anchorRef,
  selected,
  earliest,
  now,
  weekStart,
  onPick,
  onClose,
}: InlineDatePickerPopoverProps): React.ReactElement {
  const ink = useInk();
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const pos = useAnchoredPopoverPosition(anchorRef, 248, 286, 'left');
  const [viewMonth, setViewMonth] = useState(
    () => new Date(selected.getFullYear(), selected.getMonth(), 1)
  );

  useEffect(() => {
    const onOutside = (e: MouseEvent): void => {
      const target = e.target as Node;
      if (
        wrapRef.current &&
        !wrapRef.current.contains(target) &&
        !(anchorRef.current && anchorRef.current.contains(target))
      ) {
        onClose();
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [onClose, anchorRef]);

  const today = startOfLocalDay(now);
  const tomorrow = addLocalDays(today, 1);
  const nextWeek = addLocalDays(today, 7);
  const gridStart = firstDayOfWeek(viewMonth, weekStart);
  const gridDays = Array.from({ length: 42 }, (_, i) => addLocalDays(gridStart, i));
  const initials = getWeekdayInitials(weekStart);
  const square = isSquareMark(ink);
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'label');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 500, 'label');

  const content = (
    <div
      ref={wrapRef}
      role="dialog"
      aria-label="Pick a day"
      onClick={(e) => e.stopPropagation()}
      onMouseDown={(e) => e.stopPropagation()}
      style={{
        position: 'fixed',
        top: pos.top,
        left: pos.left,
        width: 248,
        padding: SPACE.m,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 115,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
      }}
    >
      {/* Quick jump chips */}
      <div style={{ display: 'flex', gap: SPACE.xs, flexWrap: 'wrap' }}>
        {[
          { label: 'Today', day: today },
          { label: 'Tomorrow', day: tomorrow },
          { label: '+1 week', day: nextWeek },
        ]
          .filter((item) => !earliest || item.day.getTime() >= startOfLocalDay(earliest).getTime())
          .map((item) => (
            <Chip
              key={item.label}
              kind="detail"
              title={item.label}
              onClick={() => onPick(item.day)}
            />
          ))}
      </div>

      {/* Month nav */}
      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.xs }}>
        <span
          style={{
            flex: 1,
            fontFamily: noteSemi.fontFamily,
            fontSize: noteSemi.fontSizePx,
            fontWeight: noteSemi.fontWeight,
            color: rgbaToCss(ink.primary),
          }}
        >
          {formatMonthHeading(viewMonth, now)}
        </span>
        <IconButton
          icon="chevron.left"
          label="Previous month"
          help="Previous month"
          size="compact"
          onClick={() =>
            setViewMonth((d) => new Date(d.getFullYear(), d.getMonth() - 1, 1))
          }
        />
        <IconButton
          icon="chevron.right"
          label="Next month"
          help="Next month"
          size="compact"
          onClick={() =>
            setViewMonth((d) => new Date(d.getFullYear(), d.getMonth() + 1, 1))
          }
        />
      </div>

      {/* Mini grid */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(7, minmax(0, 1fr))', gap: 2 }}>
        {initials.map((l, idx) => (
          <span
            key={`${l}-${idx}`}
            style={{
              textAlign: 'center',
              fontFamily: tinyTypo.fontFamily,
              fontSize: tinyTypo.fontSizePx,
              fontWeight: tinyTypo.fontWeight,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {l}
          </span>
        ))}
        {gridDays.map((d) => {
          const disabled =
            earliest !== undefined &&
            startOfLocalDay(d).getTime() < startOfLocalDay(earliest).getTime();
          const isPicked = isSameLocalDay(d, selected);
          const isToday = isSameLocalDay(d, today);
          const inMonth = d.getMonth() === viewMonth.getMonth();
          return (
            <button
              key={formatIsoDate(d)}
              type="button"
              disabled={disabled}
              onClick={() => onPick(d)}
              className="woozy-focusable woozy-tabular-nums"
              style={{
                width: 28,
                height: 26,
                margin: '0 auto',
                padding: 0,
                border: 'none',
                borderRadius: square ? 0 : '9999px',
                backgroundColor: isPicked
                  ? rgbaToCss(ink.accent)
                  : isToday
                    ? rgbaToCss(ink.wash)
                    : 'transparent',
                color: isPicked
                  ? rgbaToCss(ink.onAccent)
                  : !inMonth
                    ? rgbaToCss(withAlpha(ink.secondary, 0.55))
                    : rgbaToCss(ink.primary),
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                fontWeight: isPicked || isToday ? 600 : 400,
                cursor: disabled ? 'default' : 'pointer',
                opacity: disabled ? 0.35 : 1,
              }}
            >
              {d.getDate()}
            </button>
          );
        })}
      </div>
    </div>
  );

  return typeof document !== 'undefined' ? createPortal(content, document.body) : content;
}

interface QuickTimeMenuProps {
  readonly anchorRef: React.RefObject<HTMLElement | null>;
  readonly currentStart: Date;
  readonly clock: 'twelveHour' | 'twentyFourHour';
  readonly onPick: (nextStart: Date) => void;
  readonly onClose: () => void;
}

function QuickTimeMenu({
  anchorRef,
  currentStart,
  clock,
  onPick,
  onClose,
}: QuickTimeMenuProps): React.ReactElement {
  const ink = useInk();
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const pos = useAnchoredPopoverPosition(anchorRef, 164, 260, 'right');
  const [hovered, setHovered] = useState<string | null>(null);

  useEffect(() => {
    const onOutside = (e: MouseEvent): void => {
      const target = e.target as Node;
      if (
        wrapRef.current &&
        !wrapRef.current.contains(target) &&
        !(anchorRef.current && anchorRef.current.contains(target))
      ) {
        onClose();
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [onClose, anchorRef]);

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const dayStart = startOfLocalDay(currentStart);

  const halfHourSlots = useMemo(() => {
    const list: Date[] = [];
    for (let mins = 7 * 60; mins <= 21 * 60; mins += 30) {
      list.push(
        new Date(
          dayStart.getFullYear(),
          dayStart.getMonth(),
          dayStart.getDate(),
          Math.floor(mins / 60),
          mins % 60
        )
      );
    }
    return list;
  }, [dayStart]);

  const renderBtn = (key: string, label: string, selected: boolean, action: () => void) => (
    <button
      key={key}
      type="button"
      onClick={action}
      onMouseEnter={() => setHovered(key)}
      onMouseLeave={() => setHovered((cur) => (cur === key ? null : cur))}
      className="woozy-focusable woozy-tabular-nums"
      style={{
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        gap: SPACE.s,
        minHeight: HEIGHT.compact,
        padding: `0 ${SPACE.s}px`,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hovered === key ? rgbaToCss(ink.hover) : 'transparent',
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        fontWeight: selected ? 600 : 400,
        color: rgbaToCss(ink.primary),
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
      }}
    >
      <span>{label}</span>
      {selected && (
        <MailIcon icon="checkmark" size={ICON_SIZE.inline} weight={600} color={rgbaToCss(ink.accent)} />
      )}
    </button>
  );

  const content = (
    <div
      ref={wrapRef}
      role="listbox"
      aria-label="Pick a start time"
      onClick={(e) => e.stopPropagation()}
      onMouseDown={(e) => e.stopPropagation()}
      style={{
        position: 'fixed',
        top: pos.top,
        left: pos.left,
        width: 164,
        maxHeight: 260,
        overflowY: 'auto',
        padding: SPACE.xs,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 115,
        display: 'flex',
        flexDirection: 'column',
        gap: 2,
      }}
    >
      {renderBtn('earlier', '15 min earlier', false, () =>
        onPick(new Date(currentStart.getTime() - 15 * 60_000))
      )}
      {renderBtn('later', '15 min later', false, () =>
        onPick(new Date(currentStart.getTime() + 15 * 60_000))
      )}
      <div
        style={{
          height: 'var(--ink-hairline)',
          backgroundColor: rgbaToCss(ink.rule),
          margin: `${SPACE.xs}px 0`,
        }}
      />
      {halfHourSlots.map((slot) =>
        renderBtn(
          slot.toISOString(),
          formatClock(slot, clock),
          Math.abs(slot.getTime() - currentStart.getTime()) < 60_000,
          () => onPick(slot)
        )
      )}
    </div>
  );

  return typeof document !== 'undefined' ? createPortal(content, document.body) : content;
}

interface DetailChoicePopoverProps {
  readonly anchorRef: React.RefObject<HTMLElement | null>;
  readonly label: string;
  readonly options: ReadonlyArray<{ value: string; label: string }>;
  readonly onPick: (value: string) => void;
  readonly onClose: () => void;
}

function DetailChoicePopover({
  anchorRef,
  label,
  options,
  onPick,
  onClose,
}: DetailChoicePopoverProps): React.ReactElement {
  const ink = useInk();
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const estHeight = Math.min(260, options.length * (HEIGHT.compact + 2) + SPACE.xs * 2 + 8);
  const pos = useAnchoredPopoverPosition(anchorRef, 176, estHeight, 'left');
  const [hovered, setHovered] = useState<string | null>(null);

  useEffect(() => {
    const onOutside = (e: MouseEvent): void => {
      const target = e.target as Node;
      if (
        wrapRef.current &&
        !wrapRef.current.contains(target) &&
        !(anchorRef.current && anchorRef.current.contains(target))
      ) {
        onClose();
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [onClose, anchorRef]);

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const content = (
    <div
      ref={wrapRef}
      role="listbox"
      aria-label={label}
      onClick={(e) => e.stopPropagation()}
      onMouseDown={(e) => e.stopPropagation()}
      style={{
        position: 'fixed',
        top: pos.top,
        left: pos.left,
        minWidth: 160,
        maxHeight: 260,
        overflowY: 'auto',
        padding: SPACE.xs,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 115,
        display: 'flex',
        flexDirection: 'column',
        gap: 2,
      }}
    >
      {options.map((opt) => (
        <button
          key={opt.value}
          type="button"
          role="option"
          aria-selected={false}
          onClick={() => onPick(opt.value)}
          onMouseEnter={() => setHovered(opt.value)}
          onMouseLeave={() => setHovered((cur) => (cur === opt.value ? null : cur))}
          className="woozy-focusable"
          style={{
            display: 'flex',
            alignItems: 'center',
            minHeight: HEIGHT.compact,
            padding: `0 ${SPACE.s}px`,
            border: 'none',
            borderRadius: ink.radius.compact,
            backgroundColor: hovered === opt.value ? rgbaToCss(ink.hover) : 'transparent',
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.primary),
            cursor: 'pointer',
            textAlign: 'left',
            whiteSpace: 'nowrap',
          }}
        >
          {opt.label}
        </button>
      ))}
    </div>
  );

  return typeof document !== 'undefined' ? createPortal(content, document.body) : content;
}
