// Floating 290px Send Later popover with smart presets, custom date & time inputs, timezone label, past-time validation, and missing-attachment guardrail (skips Undo Send hold per CONTRACT.md).
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import {
  FloatingCard,
  IconButton,
  InfoCard,
  MailButton,
  TextButton,
} from '../../components/ui';
import {
  boxEdge,
  boxEdgeWidth,
  HEIGHT,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  STROKE,
  useInk,
} from '../../theme';
import { mentionsAttachment } from '../../utils/dateParser';
import {
  combineLocalDateAndTime,
  computeSendLaterPresets,
  formatLocalDateInput,
  formatLocalTimeInput,
  getLocalTimeZoneLabel,
  type SendLaterPreset,
} from './composeHelpers';

export interface SendLaterPopoverProps {
  /** Called with an ISO-8601 UTC timestamp once the user explicitly picks a future time. */
  readonly onSchedule: (
    sendAtIso: string,
    opts?: { skipAttachmentCheck?: boolean }
  ) => void | Promise<void>;
  readonly onClose: () => void;
  /** Optional body text used to run the missing-attachment check before scheduling. */
  readonly bodyText?: string;
  /** Number of currently attached files. */
  readonly attachmentCount?: number;
  /** Optional handler invoked when the user clicks "Attach file" from the missing-attachment guard. */
  readonly onAttachFiles?: () => void;
  /** Optional initial date/time to prefill the custom picker (e.g. when rescheduling an item). */
  readonly initialDate?: Date | null;
  /** Preferred morning hour from Settings -> Mail (`preferences.snoozeMorningHour`). */
  readonly morningHour?: number;
  /** Preferred "Later today" offset hours (`preferences.snoozeLaterHours`). */
  readonly laterHours?: number;
  /** Render clock in 24-hour format when true. */
  readonly is24Hour?: boolean;
  /** Optional IANA timezone override (defaults to system local timezone). */
  readonly timeZone?: string | null;
  /** Optional current clock injection for deterministic rendering and tests. */
  readonly now?: Date;
  /** Busy flag while the schedule RPC is in flight. */
  readonly busy?: boolean;
  /** Optional trigger anchor ref so clicking the trigger doesn't immediately close+reopen when portalled. */
  readonly anchorRef?: React.RefObject<HTMLElement | null>;
  readonly style?: CSSProperties;
}

export function SendLaterPopover({
  onSchedule,
  onClose,
  bodyText = '',
  attachmentCount = 0,
  onAttachFiles,
  initialDate = null,
  morningHour = 8,
  laterHours = 3,
  is24Hour = false,
  timeZone = null,
  now: injectedNow,
  busy = false,
  anchorRef,
  style,
}: SendLaterPopoverProps): React.ReactElement {
  const ink = useInk();
  const cardRef = useRef<HTMLDivElement | null>(null);
  const nowRef = useMemo(() => injectedNow ?? new Date(), [injectedNow]);

  const presets = useMemo(
    () => computeSendLaterPresets(nowRef, { morningHour, laterHours, is24Hour }),
    [nowRef, morningHour, laterHours, is24Hour]
  );

  const defaultCustomDate = useMemo(() => {
    if (initialDate && Number.isFinite(initialDate.getTime()) && initialDate.getTime() > nowRef.getTime()) {
      return initialDate;
    }
    return presets[1]?.date ?? presets[0]?.date ?? new Date(nowRef.getTime() + 86_400_000);
  }, [initialDate, presets, nowRef]);

  const [selectedIndex, setSelectedIndex] = useState(0);
  const [hoveredIndex, setHoveredIndex] = useState<number | null>(null);
  const [customDate, setCustomDate] = useState<string>(() => formatLocalDateInput(defaultCustomDate));
  const [customTime, setCustomTime] = useState<string>(() => formatLocalTimeInput(defaultCustomDate));
  const [pastError, setPastError] = useState(false);
  const [pendingAttachmentDate, setPendingAttachmentDate] = useState<Date | null>(null);

  const timeZoneLabel = useMemo(
    () => getLocalTimeZoneLabel(nowRef, timeZone),
    [nowRef, timeZone]
  );

  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const bodyTypo = resolveRoleTypography(ink, 'note', 500, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const commitDate = useCallback(
    async (targetDate: Date, skipAttachmentCheck = false): Promise<void> => {
      if (busy) return;
      const checkNow = injectedNow ?? new Date();
      if (!Number.isFinite(targetDate.getTime()) || targetDate.getTime() <= checkNow.getTime()) {
        setPastError(true);
        return;
      }
      setPastError(false);

      if (
        !skipAttachmentCheck &&
        attachmentCount === 0 &&
        bodyText.trim().length > 0 &&
        mentionsAttachment(bodyText)
      ) {
        setPendingAttachmentDate(targetDate);
        return;
      }

      setPendingAttachmentDate(null);
      await onSchedule(targetDate.toISOString(), { skipAttachmentCheck });
    },
    [busy, injectedNow, attachmentCount, bodyText, onSchedule]
  );

  const handlePresetClick = useCallback(
    (preset: SendLaterPreset) => {
      void commitDate(preset.date);
    },
    [commitDate]
  );

  const handleCustomSubmit = useCallback(
    (event?: React.FormEvent) => {
      event?.preventDefault();
      const combined = combineLocalDateAndTime(customDate, customTime);
      if (!combined) {
        setPastError(true);
        return;
      }
      void commitDate(combined);
    },
    [customDate, customTime, commitDate]
  );

  // Close on outside click & keyboard navigation (↑ / ↓ / Enter / Esc)
  useEffect(() => {
    const onMouseDown = (event: MouseEvent): void => {
      const target = event.target as Node;
      if (cardRef.current?.contains(target)) return;
      if (anchorRef?.current?.contains(target)) return;
      onClose();
    };
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        if (pendingAttachmentDate) {
          setPendingAttachmentDate(null);
        } else {
          onClose();
        }
        return;
      }

      // Let native date/time inputs handle arrows & Enter when focused inside them
      const target = event.target as HTMLElement | null;
      if (target && (target.tagName === 'INPUT' || target.tagName === 'SELECT')) {
        return;
      }

      if (pendingAttachmentDate) return;

      if (event.key === 'ArrowDown') {
        event.preventDefault();
        setSelectedIndex((prev) => Math.min(presets.length - 1, prev + 1));
      } else if (event.key === 'ArrowUp') {
        event.preventDefault();
        setSelectedIndex((prev) => Math.max(0, prev - 1));
      } else if (event.key === 'Enter' && !event.ctrlKey && !event.metaKey) {
        const picked = presets[selectedIndex];
        if (picked) {
          event.preventDefault();
          void commitDate(picked.date);
        }
      }
    };

    document.addEventListener('mousedown', onMouseDown);
    document.addEventListener('keydown', onKeyDown, true);
    return () => {
      document.removeEventListener('mousedown', onMouseDown);
      document.removeEventListener('keydown', onKeyDown, true);
    };
  }, [onClose, anchorRef, presets, selectedIndex, commitDate, pendingAttachmentDate]);

  const inputEdge = rgbaToCss(boxEdge(ink, ink.rule));
  const inputEdgeW = boxEdgeWidth(ink, STROKE.outline);
  const inputWellStyle: CSSProperties = {
    width: '100%',
    minWidth: 0,
    height: HEIGHT.compact,
    padding: `0 ${SPACE.s}px`,
    borderRadius: ink.radius.compact,
    border: `${inputEdgeW}px solid ${pastError ? rgbaToCss(ink.red) : inputEdge}`,
    backgroundColor: rgbaToCss(ink.wash),
    color: rgbaToCss(ink.primary),
    fontFamily: noteTypo.fontFamily,
    fontSize: noteTypo.fontSizePx,
    fontVariantNumeric: 'tabular-nums',
    outline: 'none',
  };

  return (
    <div ref={cardRef} style={style}>
      <FloatingCard
        width={290}
        role="dialog"
        aria-label="Send later"
        style={{
          padding: SPACE.m,
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.s,
        }}
      >
        {/* Header */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: SPACE.s,
          }}
        >
          <span
            className="woozy-role-label"
            style={{
              fontFamily: labelTypo.fontFamily,
              fontSize: labelTypo.fontSizePx,
              fontWeight: labelTypo.fontWeight,
              letterSpacing: labelTypo.letterSpacingPx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Send later
          </span>
          <IconButton
            icon="xmark"
            label="Close send later"
            help="Close, Esc"
            onClick={onClose}
          />
        </div>

        {/* Missing-attachment guardrail inside Send Later */}
        {pendingAttachmentDate ? (
          <InfoCard tone="amber" style={{ marginLeft: 0, marginRight: 0, width: '100%' }}>
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  lineHeight: noteTypo.lineHeightCss,
                  color: rgbaToCss(ink.primary),
                }}
              >
                You mention an attachment, but no files are attached.
              </span>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
                {onAttachFiles && (
                  <TextButton
                    title="Attach file"
                    tone="accent"
                    onClick={() => {
                      setPendingAttachmentDate(null);
                      onClose();
                      onAttachFiles();
                    }}
                  />
                )}
                <TextButton
                  title="Schedule anyway"
                  tone="quiet"
                  onClick={() => void commitDate(pendingAttachmentDate, true)}
                />
              </div>
            </div>
          </InfoCard>
        ) : (
          <>
            {/* Smart presets */}
            <div
              role="menu"
              aria-label="Send later presets"
              style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}
            >
              {presets.map((preset, index) => {
                const active = hoveredIndex === index || (hoveredIndex === null && selectedIndex === index);
                return (
                  <button
                    key={preset.id}
                    type="button"
                    role="menuitem"
                    disabled={busy}
                    onClick={() => handlePresetClick(preset)}
                    onMouseEnter={() => {
                      setHoveredIndex(index);
                      setSelectedIndex(index);
                    }}
                    onMouseLeave={() => setHoveredIndex((p) => (p === index ? null : p))}
                    className="woozy-focusable"
                    style={{
                      display: 'flex',
                      alignItems: 'baseline',
                      justifyContent: 'space-between',
                      gap: SPACE.s,
                      minHeight: HEIGHT.regular - 2,
                      padding: `0 ${SPACE.s}px`,
                      border: 'none',
                      borderRadius: ink.radius.compact,
                      backgroundColor: active ? rgbaToCss(ink.wash) : 'transparent',
                      cursor: busy ? 'default' : 'pointer',
                      textAlign: 'left',
                      transition: 'background-color 120ms ease-out',
                    }}
                  >
                    <span
                      style={{
                        fontFamily: bodyTypo.fontFamily,
                        fontSize: bodyTypo.fontSizePx,
                        fontWeight: bodyTypo.fontWeight,
                        lineHeight: bodyTypo.lineHeightCss,
                        color: rgbaToCss(ink.primary),
                        whiteSpace: 'nowrap',
                      }}
                    >
                      {preset.label}
                    </span>
                    <span
                      className="woozy-tabular-nums"
                      style={{
                        fontFamily: smallTypo.fontFamily,
                        fontSize: smallTypo.fontSizePx,
                        lineHeight: smallTypo.lineHeightCss,
                        color: rgbaToCss(ink.secondary),
                        whiteSpace: 'nowrap',
                      }}
                    >
                      {preset.detail}
                    </span>
                  </button>
                );
              })}
            </div>

            {/* Hairline divider */}
            <div
              aria-hidden="true"
              style={{
                height: 'var(--ink-hairline)',
                backgroundColor: rgbaToCss(ink.rule),
                margin: `${SPACE.hair}px 0`,
              }}
            />

            {/* Custom date & time picker */}
            <form
              noValidate
              onSubmit={handleCustomSubmit}
              style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}
            >
              <span
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  fontWeight: 600,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Pick date &amp; time
              </span>
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: '1fr 96px',
                  gap: SPACE.s,
                }}
              >
                <input
                  type="date"
                  aria-label="Send later date"
                  value={customDate}
                  min={formatLocalDateInput(nowRef)}
                  disabled={busy}
                  onChange={(e) => {
                    setCustomDate(e.target.value);
                    setPastError(false);
                  }}
                  className="woozy-focusable"
                  style={inputWellStyle}
                />
                <input
                  type="time"
                  aria-label="Send later time"
                  value={customTime}
                  disabled={busy}
                  onChange={(e) => {
                    setCustomTime(e.target.value);
                    setPastError(false);
                  }}
                  className="woozy-focusable"
                  style={inputWellStyle}
                />
              </div>

              {/* Timezone label */}
              <div
                data-testid="send-later-timezone"
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  lineHeight: smallTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Time zone: {timeZoneLabel}
              </div>

              {pastError && (
                <span
                  role="alert"
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    lineHeight: smallTypo.lineHeightCss,
                    color: rgbaToCss(ink.red),
                  }}
                >
                  That time has passed. Pick a later one.
                </span>
              )}

              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                <MailButton
                  title={busy ? 'Scheduling…' : 'Schedule'}
                  size="compact"
                  type="submit"
                  busy={busy}
                  disabled={busy || !customDate || !customTime}
                />
                <TextButton title="Cancel" tone="quiet" onClick={onClose} />
              </div>
            </form>

            {/* Required calm honesty note per CONTRACT.md (skips Undo Send hold) */}
            <p
              style={{
                margin: 0,
                paddingTop: SPACE.xs,
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                lineHeight: smallTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              Stays in Scheduled until it goes. Edit or cancel any time.
            </p>
          </>
        )}
      </FloatingCard>
    </div>
  );
}
