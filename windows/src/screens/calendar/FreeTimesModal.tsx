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
  computeFreeTimes,
  getLocalTimeZone,
  isValidTimeZone,
  secondTimeZoneAbbreviation,
} from '../../utils/calendarLayout';
import { pad2, parseIsoDate } from '../../utils/dateParser';
import {
  formatClock,
  SHORT_MONTHS,
  SHORT_WEEKDAYS,
} from './calendarHelpers';

export interface FreeTimesModalProps {
  readonly open: boolean;
  readonly now: Date;
  readonly visibleEvents: readonly CalendarEvent[];
  readonly onClose: () => void;
}

type DurationChoice = '30' | '60' | '90';

const START_HOURS = [6, 7, 8, 9, 10, 11, 12] as const;
const END_HOURS = [13, 14, 15, 16, 17, 18, 19, 20, 21, 22] as const;

function slotKey(slot: FreeSlot): string {
  return `${slot.day}|${slot.start}|${slot.end}`;
}

function formatHourMenuLabel(hour: number, clock: 'twelveHour' | 'twentyFourHour'): string {
  if (clock === 'twentyFourHour') return `${pad2(hour)}:00`;
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  const mer = hour < 12 ? 'AM' : 'PM';
  return `${h12}:00 ${mer}`;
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
  onClose,
}: FreeTimesModalProps): React.ReactElement | null {
  const {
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

  const [range, setRange] = useState<FreeTimesRange>('nextThreeWorkdays');
  const [duration, setDuration] = useState<DurationChoice>('60');
  const [workStartHour, setWorkStartHour] = useState<number>(9);
  const [workEndHour, setWorkEndHour] = useState<number>(17);
  const [includeWeekends, setIncludeWeekends] = useState<boolean>(false);
  const [addBuffer, setAddBuffer] = useState<boolean>(true);
  const [uncheckedKeys, setUncheckedKeys] = useState<Set<string>>(() => new Set());
  const [copied, setCopied] = useState(false);
  const dialogRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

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
    if (!tz || tz === 'off' || !isValidTimeZone(tz) || tz === localZone) return null;
    return tz;
  }, [preferences.secondTimeZone, localZone]);

  const computed = useMemo(
    () =>
      computeFreeTimes([...visibleEvents], {
        range,
        now,
        workStartHour,
        workEndHour,
        workEndMinute: 0,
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
  }, [range, duration, workStartHour, workEndHour, includeWeekends, addBuffer, open]);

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

  const selectedCount = useMemo(
    () => computed.slots.filter((s) => !uncheckedKeys.has(slotKey(s))).length,
    [computed.slots, uncheckedKeys]
  );

  // Build crisp human-readable availability string matching "Thu 12 Dec: 10:00 AM – 12:30 PM, 2:00 PM – 4:00 PM"
  const formattedText = useMemo(() => {
    const lines: string[] = [];
    for (const group of dayGroups) {
      const picked = group.slots.filter((s) => !uncheckedKeys.has(slotKey(s)));
      if (picked.length === 0) continue;
      const parts = picked.map((s) => {
        const start = new Date(s.start);
        const end = new Date(s.end);
        const localStr = formatSlotHumanRange(start, end, preferences.clock);
        if (activeSecondZone) {
          const otherStr = formatSlotHumanRange(start, end, preferences.clock, activeSecondZone);
          const otherAbbr = secondTimeZoneAbbreviation(activeSecondZone, start);
          return `${localStr} (${otherStr} ${otherAbbr})`;
        }
        return localStr;
      });
      lines.push(`${group.dayLabel}: ${parts.join(', ')}`);
    }
    return lines.join('\n');
  }, [dayGroups, uncheckedKeys, preferences.clock, activeSecondZone]);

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

  const startHourOptions: MenuOption[] = START_HOURS.filter((h) => h < workEndHour).map((h) => ({
    value: String(h),
    label: formatHourMenuLabel(h, preferences.clock),
  }));

  const endHourOptions: MenuOption[] = END_HOURS.filter((h) => h > workStartHour).map((h) => ({
    value: String(h),
    label: formatHourMenuLabel(h, preferences.clock),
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
                value={String(workEndHour)}
                options={endHourOptions}
                onChange={(v) => setWorkEndHour(Number(v))}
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
          {dayGroups.length === 0 ? (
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
