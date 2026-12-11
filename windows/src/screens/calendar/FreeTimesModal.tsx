// Interactive Share Free Times modal: date range, duration, working hours, selectable open slots, formatted availability preview, Copy & Insert into reply.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  EmptyState,
  IconButton,
  MailButton,
  MenuWord,
  Segmented,
  SwitchToggle,
  TextButton,
  Tick,
  type MenuOption,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, SPACE, STROKE } from '../../theme/types';
import type { CalendarEvent, FreeSlot, FreeTimesRange } from '../../types/models';
import {
  getLocalTimeZone,
  secondTimeZoneAbbreviation,
} from '../../utils/calendarLayout';
import { addLocalDays, pad2, parseIsoDate, startOfLocalDay } from '../../utils/dateParser';
import {
  computeFreeTimesAccurate,
  formatClock,
  formatFreeTimesSlots,
  getFreeTimesDaysAccurate,
  isSecondTimeZoneActive,
  SHORT_MONTHS,
  SHORT_WEEKDAYS,
} from './calendarHelpers';

export interface FreeTimesModalProps {
  readonly open: boolean;
  readonly now: Date;
  readonly visibleEvents: readonly CalendarEvent[];
  readonly loadedRange?: { readonly from: string | null; readonly to: string | null };
  readonly onEnsureRangeLoaded?: (fromIso: string, toIso: string) => Promise<boolean>;
  readonly onClose: () => void;
}

type DurationChoice = '30' | '60' | '90';

const START_HOURS = [6, 7, 8, 9, 10, 11, 12] as const;
const END_TIMES: ReadonlyArray<{ readonly hour: number; readonly minute: number; readonly value: string }> = [
  { hour: 13, minute: 0, value: '13:00' },
  { hour: 14, minute: 0, value: '14:00' },
  { hour: 15, minute: 0, value: '15:00' },
  { hour: 16, minute: 0, value: '16:00' },
  { hour: 17, minute: 0, value: '17:00' },
  { hour: 17, minute: 30, value: '17:30' },
  { hour: 18, minute: 0, value: '18:00' },
  { hour: 19, minute: 0, value: '19:00' },
  { hour: 20, minute: 0, value: '20:00' },
  { hour: 21, minute: 0, value: '21:00' },
  { hour: 22, minute: 0, value: '22:00' },
];

function slotKey(slot: FreeSlot): string {
  return `${slot.day}|${slot.start}|${slot.end}`;
}

function formatHourMenuLabel(
  hour: number,
  minute: number,
  clock: 'twelveHour' | 'twentyFourHour'
): string {
  if (clock === 'twentyFourHour') return `${pad2(hour)}:${pad2(minute)}`;
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  const mer = hour < 12 ? 'AM' : 'PM';
  return `${h12}:${pad2(minute)} ${mer}`;
}

function formatSlotHumanRange(
  start: Date,
  end: Date,
  clock: 'twelveHour' | 'twentyFourHour',
  timeZone?: string
): string {
  if (timeZone) {
    try {
      const fmt = new Intl.DateTimeFormat('en-US', {
        timeZone,
        hour: clock === 'twentyFourHour' ? '2-digit' : 'numeric',
        minute: '2-digit',
        hour12: clock !== 'twentyFourHour',
      });
      return `${fmt.format(start)} – ${fmt.format(end)}`;
    } catch {
      // Fallback below
    }
  }
  return `${formatClock(start, clock, { uppercase: true })} – ${formatClock(end, clock, { uppercase: true })}`;
}

export function FreeTimesModal({
  open,
  now,
  visibleEvents,
  loadedRange,
  onEnsureRangeLoaded,
  onClose,
}: FreeTimesModalProps): React.ReactElement | null {
  const {
    bridge,
    preferences,
    replyDraft,
    updateReplyDraft,
    composeOpen,
    composeDraft,
    updateComposeDraft,
    openCompose,
    setActivePlace,
    pushToast,
  } = useApp();
  const ink = useInk();

  // macOS FreeTimes.swift defaults: 9:00–17:30, minimum 30m
  const [range, setRange] = useState<FreeTimesRange>('nextThreeWorkdays');
  const [duration, setDuration] = useState<DurationChoice>('30');
  const [workStartHour, setWorkStartHour] = useState<number>(9);
  const [workEndTime, setWorkEndTime] = useState<string>('17:30');
  const [includeWeekends, setIncludeWeekends] = useState<boolean>(false);
  const [addBuffer, setAddBuffer] = useState<boolean>(true);
  const [uncheckedKeys, setUncheckedKeys] = useState<Set<string>>(() => new Set());
  const [copied, setCopied] = useState(false);
  const [loadingRange, setLoadingRange] = useState(false);
  const [rangeLoadFailed, setRangeLoadFailed] = useState(false);
  const [loadedDaysOverride, setLoadedDaysOverride] = useState<{ from: number; to: number } | null>(
    null
  );
  const dialogRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  const [workEndHour, workEndMinute] = useMemo(() => {
    const [h, m] = workEndTime.split(':').map(Number);
    return [Number.isFinite(h) ? h : 17, Number.isFinite(m) ? m : 30] as const;
  }, [workEndTime]);

  // Capture/restore focus cleanly on open/close
  useEffect(() => {
    if (open) {
      if (typeof document !== 'undefined' && document.activeElement instanceof HTMLElement) {
        previousFocusRef.current = document.activeElement;
      }
      const raf = requestAnimationFrame(() => dialogRef.current?.focus());
      return () => cancelAnimationFrame(raf);
    } else if (previousFocusRef.current) {
      const prev = previousFocusRef.current;
      previousFocusRef.current = null;
      if (prev.isConnected && typeof prev.focus === 'function') {
        requestAnimationFrame(() => {
          if (prev.isConnected) prev.focus();
        });
      }
    }
    return undefined;
  }, [open]);

  // Close on Esc
  useEffect(() => {
    if (!open) return;
    const onKeyDown = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', onKeyDown, true);
    return () => window.removeEventListener('keydown', onKeyDown, true);
  }, [open, onClose]);

  const localZone = useMemo(() => getLocalTimeZone(), []);
  const activeSecondZone = useMemo(() => {
    const tz = preferences.secondTimeZone;
    return isSecondTimeZoneActive(tz, localZone) ? tz.trim() : null;
  }, [preferences.secondTimeZone, localZone]);

  const targetDays = useMemo(
    () =>
      getFreeTimesDaysAccurate(range, now, {
        weekStart: preferences.weekStart,
        includeWeekends,
      }),
    [range, now, preferences.weekStart, includeWeekends]
  );

  // Honest-staleness check (C-6): verify targetDays fall inside the loaded calendar window
  const rangeCoverage = useMemo(() => {
    if (targetDays.length === 0) return { covered: true, fromIso: '', toIso: '' };
    const firstDay = startOfLocalDay(targetDays[0]);
    const lastDayEnd = addLocalDays(startOfLocalDay(targetDays[targetDays.length - 1]), 1);
    const fromMs = firstDay.getTime();
    const toMs = lastDayEnd.getTime();
    const fromIso = firstDay.toISOString();
    const toIso = lastDayEnd.toISOString();

    if (
      loadedDaysOverride &&
      loadedDaysOverride.from <= fromMs &&
      loadedDaysOverride.to >= toMs
    ) {
      return { covered: true, fromIso, toIso };
    }

    if (!loadedRange || !loadedRange.from || !loadedRange.to) {
      return { covered: true, fromIso, toIso };
    }
    const loadedFromMs = Date.parse(loadedRange.from);
    const loadedToMs = Date.parse(loadedRange.to);
    if (!Number.isFinite(loadedFromMs) || !Number.isFinite(loadedToMs)) {
      return { covered: true, fromIso, toIso };
    }
    return {
      covered: loadedFromMs <= fromMs && loadedToMs >= toMs,
      fromIso,
      toIso,
    };
  }, [targetDays, loadedRange, loadedDaysOverride]);

  const triggerRangeLoad = async (): Promise<void> => {
    if (!rangeCoverage.fromIso || !rangeCoverage.toIso) return;
    setLoadingRange(true);
    setRangeLoadFailed(false);
    try {
      let ok = false;
      if (onEnsureRangeLoaded) {
        ok = await onEnsureRangeLoaded(rangeCoverage.fromIso, rangeCoverage.toIso);
      } else {
        const res = await bridge.calendar.refresh({
          from: rangeCoverage.fromIso,
          to: rangeCoverage.toIso,
        });
        ok = Boolean(res.refreshed || !res.error);
      }
      if (ok) {
        setLoadedDaysOverride({
          from: Date.parse(rangeCoverage.fromIso),
          to: Date.parse(rangeCoverage.toIso),
        });
      } else {
        setRangeLoadFailed(true);
      }
    } catch {
      setRangeLoadFailed(true);
    } finally {
      setLoadingRange(false);
    }
  };

  useEffect(() => {
    if (!open) {
      setRangeLoadFailed(false);
      return;
    }
    if (!rangeCoverage.covered && !loadingRange && !rangeLoadFailed) {
      void triggerRangeLoad();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, rangeCoverage.covered, rangeCoverage.fromIso, rangeCoverage.toIso]);

  const computed = useMemo(
    () =>
      computeFreeTimesAccurate(visibleEvents, {
        range,
        now,
        workStartHour,
        workEndHour,
        workEndMinute,
        bufferMinutes: addBuffer ? 15 : 0,
        minimumMinutes: Number(duration),
        weekStart: preferences.weekStart,
        includeWeekends,
        localTimeZone: localZone,
        secondTimeZone: activeSecondZone,
        clock: preferences.clock,
      }),
    [
      visibleEvents,
      range,
      now,
      workStartHour,
      workEndHour,
      workEndMinute,
      addBuffer,
      duration,
      preferences.weekStart,
      preferences.clock,
      includeWeekends,
      localZone,
      activeSecondZone,
    ]
  );

  // Reset manual unchecks when filter parameters change
  useEffect(() => {
    setUncheckedKeys(new Set());
    setCopied(false);
  }, [range, duration, workStartHour, workEndTime, includeWeekends, addBuffer, open]);

  // Group slots by day
  const dayGroups = useMemo(() => {
    const map = new Map<string, { day: Date; dayLabel: string; slots: FreeSlot[] }>();
    for (const slot of computed.slots) {
      let group = map.get(slot.day);
      if (!group) {
        const d = parseIsoDate(slot.day) ?? new Date(slot.start);
        const dayLabel = `${SHORT_WEEKDAYS[d.getDay()]} ${d.getDate()} ${SHORT_MONTHS[d.getMonth()]}`;
        group = { day: d, dayLabel, slots: [] };
        map.set(slot.day, group);
      }
      group.slots.push(slot);
    }
    return Array.from(map.entries()).map(([iso, val]) => ({ iso, ...val }));
  }, [computed.slots]);

  const selectedSlots = useMemo(
    () => computed.slots.filter((s) => !uncheckedKeys.has(slotKey(s))),
    [computed.slots, uncheckedKeys]
  );
  const selectedCount = selectedSlots.length;

  // Build macOS FreeTimes.swift formatted text with "I'm free (LOCAL / SECOND):" header and cross-midnight second-zone day label
  const formattedText = useMemo(() => {
    if (!rangeCoverage.covered || selectedSlots.length === 0) return '';
    return formatFreeTimesSlots(selectedSlots, {
      now,
      localTimeZone: localZone,
      secondTimeZone: activeSecondZone,
      clock: preferences.clock,
    });
  }, [rangeCoverage.covered, selectedSlots, now, localZone, activeSecondZone, preferences.clock]);

  if (!open) return null;

  const toggleSlot = (key: string): void => {
    setUncheckedKeys((prev) => {
      const next = new Set(prev);
      if (next.has(key)) next.delete(key);
      else next.add(key);
      return next;
    });
    setCopied(false);
  };

  const selectAllSlots = (): void => {
    setUncheckedKeys(new Set());
    setCopied(false);
  };

  const clearAllSlots = (): void => {
    setUncheckedKeys(new Set(computed.slots.map(slotKey)));
    setCopied(false);
  };

  const handleCopy = async (): Promise<void> => {
    if (!formattedText) return;
    try {
      if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(formattedText);
      }
      setCopied(true);
      pushToast({ text: 'Free times copied to clipboard', tone: 'done' });
    } catch {
      pushToast({ text: 'Could not access clipboard', tone: 'failed' });
    }
  };

  const handleInsertIntoReply = (): void => {
    if (!formattedText) return;
    const block = `Here are a few times that work on my end:\n${formattedText}`;
    if (replyDraft) {
      const sep = replyDraft.text.trim().length > 0 ? '\n\n' : '';
      updateReplyDraft({ text: `${replyDraft.text}${sep}${block}` });
      setActivePlace('mail');
      pushToast({ text: 'Inserted free times into reply', tone: 'done' });
      onClose();
      return;
    }
    if (composeOpen) {
      const sep = composeDraft.body.trim().length > 0 ? '\n\n' : '';
      updateComposeDraft({ body: `${composeDraft.body}${sep}${block}` });
      setActivePlace('mail');
      pushToast({ text: 'Inserted free times into draft', tone: 'done' });
      onClose();
      return;
    }
    openCompose({ body: block });
    setActivePlace('mail');
    pushToast({ text: 'Opened draft with free times', tone: 'done' });
    onClose();
  };

  const startHourOptions: MenuOption[] = START_HOURS.filter(
    (h) => h * 60 < workEndHour * 60 + workEndMinute
  ).map((h) => ({
    value: String(h),
    label: formatHourMenuLabel(h, 0, preferences.clock),
  }));

  const endHourOptions: MenuOption[] = END_TIMES.filter(
    (t) => t.hour * 60 + t.minute > workStartHour * 60
  ).map((t) => ({
    value: t.value,
    label: formatHourMenuLabel(t.hour, t.minute, preferences.clock),
  }));

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const localAbbr = secondTimeZoneAbbreviation(localZone, now);

  return (
    <div
      role="presentation"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 100,
        backgroundColor: rgbaToCss(ink.veil),
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: SPACE.l,
      }}
    >
      <div
        ref={dialogRef}
        tabIndex={-1}
        role="dialog"
        aria-modal="true"
        aria-label="Share free times"
        className="woozy-animate-modal"
        style={{
          outline: 'none',
          width: 540,
          maxWidth: '100%',
          maxHeight: '86vh',
          display: 'flex',
          flexDirection: 'column',
          backgroundColor: rgbaToCss(ink.raised),
          borderRadius: ink.radius.modal,
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: shadowsToCss(ink.modalShadows),
          padding: SPACE.xl,
          gap: SPACE.l,
          overflow: 'hidden',
        }}
      >
        {/* Header */}
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexShrink: 0 }}>
          <h2
            className="woozy-role-display"
            style={{
              margin: 0,
              flex: 1,
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            Share free times
          </h2>
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {activeSecondZone
              ? `${localAbbr} / ${secondTimeZoneAbbreviation(activeSecondZone, now)}`
              : localAbbr}
          </span>
          <IconButton icon="xmark" label="Close" help="Close, Esc" size="compact" onClick={onClose} />
        </div>

        {/* Range & Duration & Working Hours Controls */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m, flexShrink: 0 }}>
          <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: SPACE.m }}>
            <Segmented<FreeTimesRange>
              label="Date range"
              size="compact"
              value={range}
              options={[
                { value: 'nextThreeWorkdays', title: 'Next 3 days' },
                { value: 'thisWeek', title: 'This week' },
                { value: 'nextWeek', title: 'Next week' },
                { value: 'todayAndTomorrow', title: 'Today & tomorrow' },
              ]}
              onChange={setRange}
            />
          </div>

          <div
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              columnGap: SPACE.xl,
              rowGap: SPACE.s,
            }}
          >
            <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Min slot
              </span>
              <Segmented<DurationChoice>
                label="Minimum duration"
                size="compact"
                value={duration}
                options={[
                  { value: '30', title: '30m' },
                  { value: '60', title: '1h' },
                  { value: '90', title: '90m' },
                ]}
                onChange={setDuration}
              />
            </div>

            <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Hours
              </span>
              <MenuWord
                label="Work day starts"
                value={String(workStartHour)}
                options={startHourOptions}
                onChange={(v) => setWorkStartHour(Number(v))}
              />
              <span style={{ color: rgbaToCss(ink.secondary) }}>–</span>
              <MenuWord
                label="Work day ends"
                value={workEndTime}
                options={endHourOptions}
                onChange={setWorkEndTime}
              />
            </div>
          </div>

          <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: SPACE.xl }}>
            <SwitchToggle
              title="15 min buffer"
              checked={addBuffer}
              onChange={setAddBuffer}
            />
            <SwitchToggle
              title="Include weekends"
              checked={includeWeekends}
              onChange={setIncludeWeekends}
            />
          </div>
        </div>

        {/* Hairline */}
        <div
          aria-hidden="true"
          style={{
            height: 'var(--ink-hairline)',
            backgroundColor: rgbaToCss(ink.rule),
            flexShrink: 0,
          }}
        />

        {/* Computed Open Slots Checklist */}
        <div
          style={{
            flex: 1,
            minHeight: 120,
            overflowY: 'auto',
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.m,
          }}
        >
          {!rangeCoverage.covered ? (
            <EmptyState
              title={
                loadingRange
                  ? 'Checking your calendar…'
                  : 'Calendar not loaded for these dates.'
              }
              detail={
                loadingRange
                  ? 'Fetching events for this range before suggesting open times.'
                  : 'Load this range first so you do not offer times you are already busy.'
              }
              busy={loadingRange}
              actionTitle={loadingRange ? undefined : 'Load dates'}
              onAction={loadingRange ? undefined : () => void triggerRangeLoad()}
            />
          ) : dayGroups.length === 0 ? (
            <EmptyState
              title="No open slots match these hours."
              detail="Try widening your working hours, lowering the minimum duration, or switching ranges."
            />
          ) : (
            <>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
                <span
                  style={{
                    fontFamily: noteSemiTypo.fontFamily,
                    fontSize: noteSemiTypo.fontSizePx,
                    fontWeight: noteSemiTypo.fontWeight,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Open slots ({selectedCount} of {computed.slots.length})
                </span>
                <div style={{ flex: 1 }} />
                <TextButton
                  title="Select all"
                  tone="quiet"
                  disabled={selectedCount === computed.slots.length}
                  onClick={selectAllSlots}
                />
                <TextButton
                  title="Clear"
                  tone="quiet"
                  disabled={selectedCount === 0}
                  onClick={clearAllSlots}
                  style={{ marginLeft: SPACE.s }}
                />
              </div>

              {dayGroups.map((group) => (
                <div
                  key={group.iso}
                  style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}
                >
                  <div
                    className="woozy-role-label"
                    style={{
                      fontFamily: noteSemiTypo.fontFamily,
                      fontSize: noteSemiTypo.fontSizePx,
                      fontWeight: noteSemiTypo.fontWeight,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {group.dayLabel}
                  </div>
                  <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
                    {group.slots.map((slot) => {
                      const key = slotKey(slot);
                      const checked = !uncheckedKeys.has(key);
                      const start = new Date(slot.start);
                      const end = new Date(slot.end);
                      const label = formatSlotHumanRange(start, end, preferences.clock);
                      const secondaryLabel = activeSecondZone
                        ? `${formatSlotHumanRange(start, end, preferences.clock, activeSecondZone)} ${secondTimeZoneAbbreviation(activeSecondZone, start)}`
                        : null;

                      return (
                        <SlotCheckboxRow
                          key={key}
                          label={label}
                          secondaryLabel={secondaryLabel}
                          checked={checked}
                          onToggle={() => toggleSlot(key)}
                        />
                      );
                    })}
                  </div>
                </div>
              ))}
            </>
          )}
        </div>

        {/* Live Formatted Human-Readable Preview */}
        {formattedText && (
          <div
            data-testid="free-times-preview"
            style={{
              padding: SPACE.m,
              borderRadius: ink.radius.card,
              backgroundColor: rgbaToCss(ink.wash),
              border: ink.increaseContrast
                ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
                : 'none',
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
              whiteSpace: 'pre-wrap',
              userSelect: 'text',
              maxHeight: 112,
              overflowY: 'auto',
              flexShrink: 0,
            }}
          >
            {formattedText}
          </div>
        )}

        {/* Footer Actions */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            flexShrink: 0,
          }}
        >
          <MailButton
            title={copied ? 'Copied' : 'Copy'}
            role="primary"
            size="regular"
            disabled={!formattedText}
            help="Copy selected free times to clipboard"
            onClick={() => void handleCopy()}
          />
          <TextButton
            title="Insert into reply"
            tone="accent"
            size="regular"
            disabled={!formattedText}
            help="Insert selected free times into active reply or new email"
            onClick={handleInsertIntoReply}
            style={{ marginLeft: SPACE.m }}
          />
          <div style={{ flex: 1 }} />
          <TextButton
            title="Close"
            tone="quiet"
            size="regular"
            help="Close, Esc"
            onClick={onClose}
          />
        </div>
      </div>
    </div>
  );
}

interface SlotCheckboxRowProps {
  readonly label: string;
  readonly secondaryLabel: string | null;
  readonly checked: boolean;
  readonly onToggle: () => void;
}

function SlotCheckboxRow({
  label,
  secondaryLabel,
  checked,
  onToggle,
}: SlotCheckboxRowProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      role="checkbox"
      aria-checked={checked}
      onClick={onToggle}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable woozy-tabular-nums"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        minHeight: HEIGHT.compact,
        padding: `0 ${SPACE.s}px`,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        cursor: 'pointer',
        textAlign: 'left',
        transition: 'background-color 120ms ease-out',
      }}
    >
      <Tick done={checked} size={16} />
      <span
        style={{
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(checked ? ink.primary : ink.secondary),
        }}
      >
        {label}
      </span>
      {secondaryLabel && (
        <span
          style={{
            marginLeft: 'auto',
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {secondaryLabel}
        </span>
      )}
    </button>
  );
}
