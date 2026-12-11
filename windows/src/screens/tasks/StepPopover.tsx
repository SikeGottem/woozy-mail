// Floating StepPopover (320px) and natural-language StepDateCard (264px) with inline title/label editing, dependency add/remove, status transitions, and mini month calendar.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ChevronLeft,
  ChevronRight,
  FolderMinus,
  MoreHorizontal,
  Plus,
  X,
} from 'lucide-react';
import {
  Chip,
  FloatingCard,
  IconButton,
  LineField,
  MailButton,
  MenuWord,
  TextButton,
} from '../../components/ui';
import {
  boxEdge,
  boxEdgeWidth,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type {
  FlowLayoutResult,
  Preferences,
  ProjectDetail,
  ProjectStep,
  StepStanding,
  StepStatus,
  TaskPriority,
} from '../../types/models';
import { formatIsoDate, parseIsoDate } from '../../utils/dateParser';
import { STEP_LABEL_LIMIT } from '../../utils/flowLayout';
import { StepMarkerFace } from './ProjectIcon';
import {
  buildMonthGrid,
  displayStepTitle,
  formatCardDueWords,
  formatMonthTitle,
  getDueQuickPicks,
  parseNaturalDateInput,
  PRIORITY_LABELS,
  weekStartColumnInitials,
} from './tasksHelpers';

export const STEP_POPOVER_WIDTH = 320;
export const STEP_DATE_CARD_WIDTH = 264;

// MARK: - Reusable Inline Label Editor (40 char limit)

export interface LabelInlineEditorProps {
  readonly initial: string;
  readonly placeholder: string;
  readonly typeStyle?: 'body' | 'note';
  readonly weight?: 400 | 600;
  readonly onCommit: (value: string | null) => void;
  readonly onCancel: () => void;
}

export function LabelInlineEditor({
  initial,
  placeholder,
  typeStyle = 'note',
  weight = 400,
  onCommit,
  onCancel,
}: LabelInlineEditorProps): React.ReactElement {
  const [text, setText] = useState(initial);
  const committedRef = useRef(false);

  const commit = (): void => {
    if (committedRef.current) return;
    committedRef.current = true;
    const trimmed = text.trim().slice(0, STEP_LABEL_LIMIT);
    onCommit(trimmed.length > 0 ? trimmed : null);
  };

  return (
    <LineField
      label={placeholder}
      value={text}
      onChange={(v) => setText(v.slice(0, STEP_LABEL_LIMIT))}
      placeholder={placeholder}
      typeStyle={typeStyle}
      weight={weight}
      autoFocus
      onBlur={commit}
      onKeyDown={(e) => {
        if (e.key === 'Enter') {
          e.preventDefault();
          e.stopPropagation();
          commit();
        } else if (e.key === 'Escape') {
          e.preventDefault();
          e.stopPropagation();
          committedRef.current = true;
          onCancel();
        }
      }}
    />
  );
}

// MARK: - StepDateCard (Floating Natural-Language Due Date Picker)

export interface StepDateCardProps {
  readonly step: Pick<ProjectStep, 'id' | 'title' | 'dueDate'> & {
    readonly dueTime?: string | null;
  };
  readonly weekStart?: Preferences['weekStart'];
  readonly now?: Date;
  readonly onSelectDate: (isoDate: string | null, dueTime?: string | null) => void;
  readonly onSelectDueText?: (rawText: string) => void;
  readonly onClearTime?: () => void;
  readonly onClose: () => void;
}

/** Extract an optional time token ("2pm", "14:30", "9:15am") from natural-language date+time text. */
function extractNaturalDateAndTime(
  raw: string,
  now: Date
): { isoDate: string; dueTime: string | null; displayTime: string | null } | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  const timeMatch = trimmed.match(/(?:^|\s)(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*$/i);
  if (timeMatch) {
    const hRaw = Number(timeMatch[1]);
    const mRaw = timeMatch[2] ? Number(timeMatch[2]) : 0;
    const ampm = timeMatch[3]?.toLowerCase() ?? null;
    const hasExplicitTime = Boolean(ampm || timeMatch[2]);
    if (hasExplicitTime && mRaw >= 0 && mRaw <= 59) {
      let hours = hRaw;
      if (ampm === 'pm' && hours >= 1 && hours <= 11) hours += 12;
      else if (ampm === 'am' && hours === 12) hours = 0;
      if (hours >= 0 && hours <= 23) {
        const datePart = trimmed.slice(0, timeMatch.index).trim();
        const isoDate = datePart ? parseNaturalDateInput(datePart, now) : formatIsoDate(now);
        if (isoDate) {
          const dueTime = `${String(hours).padStart(2, '0')}:${String(mRaw).padStart(2, '0')}`;
          const h12 = hours % 12 === 0 ? 12 : hours % 12;
          const displayTime = `${h12}:${String(mRaw).padStart(2, '0')} ${hours >= 12 ? 'pm' : 'am'}`;
          return { isoDate, dueTime, displayTime };
        }
      }
    }
  }
  const isoOnly = parseNaturalDateInput(trimmed, now);
  return isoOnly ? { isoDate: isoOnly, dueTime: null, displayTime: null } : null;
}

function getNextMondayIso(now: Date): string {
  const day = now.getDay(); // 0=Sun..6=Sat
  const daysUntilMon = day === 1 ? 7 : (8 - day) % 7 || 7;
  const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + daysUntilMon);
  return formatIsoDate(d);
}

export function StepDateCard({
  step,
  weekStart = 'monday',
  now,
  onSelectDate,
  onSelectDueText,
  onClearTime,
  onClose,
}: StepDateCardProps): React.ReactElement {
  const ink = useInk();
  const effectiveNow = useMemo(() => now ?? new Date(), [now]);
  const todayIso = useMemo(() => formatIsoDate(effectiveNow), [effectiveNow]);
  const picks = useMemo(() => getDueQuickPicks(effectiveNow), [effectiveNow]);
  const nextMonIso = useMemo(() => getNextMondayIso(effectiveNow), [effectiveNow]);

  const initialDate = useMemo(
    () => (step.dueDate ? parseIsoDate(step.dueDate) : null) ?? effectiveNow,
    [step.dueDate, effectiveNow]
  );

  const [typed, setTyped] = useState('');
  const [viewYear, setViewYear] = useState(initialDate.getFullYear());
  const [viewMonth, setViewMonth] = useState(initialDate.getMonth());

  const parsedInput = useMemo(
    () => extractNaturalDateAndTime(typed, effectiveNow),
    [typed, effectiveNow]
  );
  const understoodWords = useMemo(() => {
    if (!parsedInput) return null;
    const base = formatCardDueWords(parsedInput.isoDate);
    if (!base) return null;
    return parsedInput.displayTime ? `${base} at ${parsedInput.displayTime}` : base;
  }, [parsedInput]);

  const weeks = useMemo(
    () => buildMonthGrid(viewYear, viewMonth, weekStart),
    [viewYear, viewMonth, weekStart]
  );
  const weekdayHeaders = useMemo(() => weekStartColumnInitials(weekStart), [weekStart]);

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const shiftMonth = (delta: number): void => {
    const next = new Date(viewYear, viewMonth + delta, 1);
    setViewYear(next.getFullYear());
    setViewMonth(next.getMonth());
  };

  const commit = (isoDate: string | null, dueTime?: string | null): void => {
    if (dueTime !== undefined) {
      onSelectDate(isoDate, dueTime);
    } else {
      onSelectDate(isoDate);
    }
    onClose();
  };

  return (
    <FloatingCard
      width={STEP_DATE_CARD_WIDTH}
      role="dialog"
      aria-label={`Due date for ${step.title}`}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
      }}
    >
      {/* Natural-language date (+ optional time) input */}
      <LineField
        label="Due date"
        value={typed}
        onChange={setTyped}
        placeholder="Type a day: fri 2pm, tomorrow, 9 dec"
        typeStyle="note"
        autoFocus
        onKeyDown={(e) => {
          if (e.key === 'Enter') {
            e.preventDefault();
            e.stopPropagation();
            if (parsedInput) {
              if (parsedInput.dueTime && onSelectDueText) {
                onSelectDueText(typed.trim());
                onClose();
              } else if (parsedInput.dueTime) {
                commit(parsedInput.isoDate, parsedInput.dueTime);
              } else {
                commit(parsedInput.isoDate);
              }
            }
          } else if (e.key === 'Escape') {
            e.preventDefault();
            e.stopPropagation();
            onClose();
          }
        }}
      />

      {/* Live parsed preview */}
      {typed.trim().length > 0 && (
        <div
          data-testid="date-card-preview"
          style={{
            fontFamily: understoodWords ? noteSemiTypo.fontFamily : noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            fontWeight: understoodWords ? 600 : 400,
            color: rgbaToCss(understoodWords ? ink.accentText : ink.secondary),
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {understoodWords ? `${understoodWords} · Return to save` : 'Not a date yet'}
        </div>
      )}

      {/* Quick chips: Today, Tomorrow, Next Mon, Next week */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          flexWrap: 'wrap',
          justifyContent: 'space-between',
          gap: SPACE.xs,
        }}
      >
        <Chip
          kind="choice"
          title="Today"
          on={step.dueDate === picks.today}
          onClick={() => commit(picks.today)}
        />
        <Chip
          kind="choice"
          title="Tomorrow"
          on={step.dueDate === picks.tomorrow}
          onClick={() => commit(picks.tomorrow)}
        />
        <Chip
          kind="choice"
          title="Next Mon"
          on={step.dueDate === nextMonIso}
          onClick={() => commit(nextMonIso)}
        />
        <Chip
          kind="choice"
          title="Next week"
          on={step.dueDate === picks.nextWeek}
          onClick={() => commit(picks.nextWeek)}
        />
      </div>

      {/* Accent-tinted mini month calendar */}
      <div
        style={{
          padding: SPACE.s,
          borderRadius: ink.radius.card,
          backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.1 : 0.05)),
          border: `var(--ink-hairline) solid ${rgbaToCss(
            withAlpha(ink.accent, ink.isDark ? 0.24 : 0.16)
          )}`,
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            height: HEIGHT.compact,
            marginBottom: SPACE.xs,
          }}
        >
          <span
            style={{
              fontFamily: noteSemiTypo.fontFamily,
              fontSize: noteSemiTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.primary),
            }}
          >
            {formatMonthTitle(viewYear, viewMonth)}
          </span>
          <div style={{ display: 'inline-flex', alignItems: 'center', gap: 2 }}>
            <button
              type="button"
              aria-label="Previous month"
              title="Previous month"
              onClick={() => shiftMonth(-1)}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                width: HEIGHT.compact,
                height: HEIGHT.compact,
                border: 'none',
                borderRadius: ink.radius.compact,
                background: 'transparent',
                color: rgbaToCss(ink.secondary),
                cursor: 'pointer',
              }}
            >
              <ChevronLeft size={ICON_SIZE.inline} strokeWidth={2.2} />
            </button>
            <button
              type="button"
              aria-label="Next month"
              title="Next month"
              onClick={() => shiftMonth(1)}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                width: HEIGHT.compact,
                height: HEIGHT.compact,
                border: 'none',
                borderRadius: ink.radius.compact,
                background: 'transparent',
                color: rgbaToCss(ink.secondary),
                cursor: 'pointer',
              }}
            >
              <ChevronRight size={ICON_SIZE.inline} strokeWidth={2.2} />
            </button>
          </div>
        </div>

        {/* Weekday initials */}
        <div
          aria-hidden="true"
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(7, 1fr)',
            marginBottom: SPACE.hair,
          }}
        >
          {weekdayHeaders.map((letter, idx) => (
            <span
              key={`${letter}-${idx}`}
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                height: 22,
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {letter}
            </span>
          ))}
        </div>

        {/* Day grid */}
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(7, 1fr)', gap: 2 }}>
          {weeks.flat().map((cell) => {
            const selected = cell.day === step.dueDate;
            const isToday = cell.day === todayIso;
            return (
              <MiniDayCell
                key={cell.day}
                day={cell.day}
                number={cell.number}
                inMonth={cell.inMonth}
                selected={selected}
                isToday={isToday}
                onPick={() => commit(cell.day)}
              />
            );
          })}
        </div>
      </div>

      {/* Clear date / Clear time (P-13) */}
      {(step.dueDate || step.dueTime) && (
        <div style={{ display: 'flex', justifyContent: 'flex-start', gap: SPACE.m }}>
          {step.dueDate && (
            <TextButton
              title="No date"
              tone="accent"
              help="Take the due date away"
              onClick={() => commit(null)}
            />
          )}
          {step.dueTime && (
            <TextButton
              title="Clear time"
              tone="quiet"
              help="Keep the day, remove the time"
              onClick={() => {
                if (onClearTime) {
                  onClearTime();
                  onClose();
                } else {
                  commit(step.dueDate, null);
                }
              }}
            />
          )}
        </div>
      )}
    </FloatingCard>
  );
}

function MiniDayCell({
  day,
  number,
  inMonth,
  selected,
  isToday,
  onPick,
}: {
  readonly day: string;
  readonly number: number;
  readonly inMonth: boolean;
  readonly selected: boolean;
  readonly isToday: boolean;
  readonly onPick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const smallTypo = resolveRoleTypography(ink, 'small', selected || isToday ? 600 : 400, 'body');

  const fg = selected
    ? rgbaToCss(ink.onAccent)
    : isToday
      ? rgbaToCss(ink.accentText)
      : inMonth
        ? rgbaToCss(ink.primary)
        : rgbaToCss(withAlpha(ink.secondary, 0.5));

  return (
    <button
      type="button"
      onClick={onPick}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      aria-label={formatCardDueWords(day) ?? day}
      aria-pressed={selected}
      className="woozy-focusable woozy-tabular-nums"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        height: HEIGHT.compact,
        width: '100%',
        padding: 0,
        border: 'none',
        borderRadius: ink.style.squareShapes ? 0 : '9999px',
        backgroundColor: selected
          ? rgbaToCss(ink.accent)
          : hover
            ? rgbaToCss(ink.hover)
            : 'transparent',
        color: fg,
        fontFamily: smallTypo.fontFamily,
        fontSize: smallTypo.fontSizePx,
        fontWeight: smallTypo.fontWeight,
        cursor: 'pointer',
      }}
    >
      {number}
    </button>
  );
}

// MARK: - Floating StepPopover (ProjectStepCard.swift)

export interface StepPopoverProps {
  readonly step: ProjectStep;
  readonly standing: StepStanding;
  readonly waitingOn: string | null;
  readonly label: string | null;
  readonly detail: ProjectDetail | null;
  readonly layout: FlowLayoutResult | null;
  readonly datePickerOpen: boolean;
  /** P-10: Only steps completed in this session may be reopened via Reset. */
  readonly canReopen?: boolean;
  readonly onToggleDatePicker: () => void;
  readonly onSelectStep: (stepId: number) => void;
  readonly onRename: (title: string) => void;
  readonly onSetStatus: (status: StepStatus) => void;
  readonly onSetPriority: (priority: TaskPriority) => void;
  readonly onSetLabel: (label: string | null) => void;
  readonly onAddDependency: (afterStepId: number) => void;
  readonly onRemoveDependency: (afterStepId: number) => void;
  readonly onAddAfter: (title: string) => void;
  readonly onAddBeside: (title: string) => void;
  readonly onRemoveFromProject: () => void;
  readonly onDeleteStep?: () => void;
  readonly onClose: () => void;
}

export function StepPopover({
  step,
  standing,
  waitingOn,
  label,
  detail,
  layout,
  datePickerOpen,
  canReopen = true,
  onToggleDatePicker,
  onSelectStep,
  onRename,
  onSetStatus,
  onSetPriority,
  onSetLabel,
  onAddDependency,
  onRemoveDependency,
  onAddAfter,
  onAddBeside,
  onRemoveFromProject,
  onClose,
}: StepPopoverProps): React.ReactElement {
  const ink = useInk();
  const [title, setTitle] = useState(step.title);
  const [editingLabel, setEditingLabel] = useState(false);
  const [addingKind, setAddingKind] = useState<'after' | 'beside' | null>(null);
  const [newStepTitle, setNewStepTitle] = useState('');
  const [depMenuOpen, setDepMenuOpen] = useState(false);
  const [moreMenuOpen, setMoreMenuOpen] = useState(false);

  const depMenuWrapRef = useRef<HTMLDivElement | null>(null);
  const moreMenuWrapRef = useRef<HTMLDivElement | null>(null);
  const cancelledRef = useRef(false);

  const titleRef = useRef(title);
  titleRef.current = title;
  const origTitleRef = useRef(step.title);
  origTitleRef.current = step.title;

  useEffect(() => {
    cancelledRef.current = false;
    setTitle(step.title);
    setEditingLabel(false);
    setAddingKind(null);
    setNewStepTitle('');
    setDepMenuOpen(false);
    setMoreMenuOpen(false);
  }, [step.id, step.title]);

  // Outside-click & capture-phase Esc dismissal for Dependency & More menus (UX-035, UX-022).
  useEffect(() => {
    if (!depMenuOpen && !moreMenuOpen) return;
    const onOutside = (e: MouseEvent): void => {
      const target = e.target as Node;
      if (depMenuOpen && depMenuWrapRef.current && !depMenuWrapRef.current.contains(target)) {
        setDepMenuOpen(false);
      }
      if (moreMenuOpen && moreMenuWrapRef.current && !moreMenuWrapRef.current.contains(target)) {
        setMoreMenuOpen(false);
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        if (depMenuOpen) setDepMenuOpen(false);
        if (moreMenuOpen) setMoreMenuOpen(false);
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [depMenuOpen, moreMenuOpen]);

  const commitTitle = (): void => {
    if (cancelledRef.current) return;
    const clean = titleRef.current.trim();
    if (!clean) {
      setTitle(origTitleRef.current);
      return;
    }
    if (clean !== origTitleRef.current) {
      onRename(clean);
    }
  };

  useEffect(() => {
    return () => {
      commitTitle();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [step.id]);

  // Valid dependency candidates (exclude self, existing deps, and anything that transitively waits on this step)
  const depCandidates = useMemo(() => {
    if (!detail) return [];
    const blocked = new Set<number>([step.id]);
    let grew = true;
    while (grew) {
      grew = false;
      for (const other of detail.steps) {
        if (!blocked.has(other.id) && other.after.some((d) => blocked.has(d))) {
          blocked.add(other.id);
          grew = true;
        }
      }
    }
    return detail.steps
      .filter(
        (s) =>
          s.id > 0 &&
          !s.isIdea &&
          s.status !== 'skipped' &&
          !blocked.has(s.id) &&
          !step.after.includes(s.id)
      )
      .sort((a, b) => (a.sortOrder !== b.sortOrder ? a.sortOrder - b.sortOrder : a.id - b.id));
  }, [detail, step.id, step.after]);

  const unlocks = useMemo(() => {
    if (!detail) return [];
    return detail.steps
      .filter((s) => !s.isIdea && s.status !== 'skipped' && s.after.includes(step.id))
      .sort((a, b) => (a.sortOrder !== b.sortOrder ? a.sortOrder - b.sortOrder : a.id - b.id));
  }, [detail, step.id]);

  const titleOfStep = (id: number): string => {
    const found = detail?.steps.find((s) => s.id === id);
    if (found) return found.title;
    const ext = detail?.external.find((e) => e.id === id);
    if (ext) return ext.title;
    return `Step #${id}`;
  };

  const standingOfStep = (id: number): StepStanding => {
    const node = layout?.nodes.find((n) => n.stepId === id);
    if (node) return node.standing;
    const found = detail?.steps.find((s) => s.id === id);
    const ext = detail?.external.find((e) => e.id === id);
    const st = found?.status ?? ext?.status;
    if (!st || st === 'done' || st === 'skipped') return 'done';
    if (st === 'in_progress') return 'doingNow';
    return 'waiting';
  };

  const canOpenInProject = (id: number): boolean =>
    Boolean(detail?.steps.some((s) => s.id === id && !s.isIdea));

  const dueWords = formatCardDueWords(step.dueDate);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  return (
    <FloatingCard
      width={STEP_POPOVER_WIDTH}
      role="dialog"
      aria-label={`Step: ${step.title}`}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
        position: 'relative',
      }}
    >
      {/* Editable Step Title + Subtle Close Button */}
      <div
        style={{
          display: 'flex',
          alignItems: 'flex-start',
          gap: SPACE.s,
        }}
      >
        <div style={{ flex: 1, minWidth: 0 }}>
          <LineField
            label="Step title"
            value={title}
            onChange={(v) => {
              cancelledRef.current = false;
              setTitle(v);
            }}
            placeholder="Step title"
            typeStyle="title"
            weight={600}
            maxLines={3}
            restLine={false}
            onBlur={commitTitle}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault();
                commitTitle();
              } else if (e.key === 'Escape') {
                e.preventDefault();
                e.stopPropagation();
                cancelledRef.current = true;
                setTitle(origTitleRef.current);
                onClose();
              }
            }}
          />
        </div>
        <IconButton
          icon="xmark"
          label="Close step details"
          help="Close, Esc"
          size="compact"
          onClick={onClose}
        />
      </div>

      {/* After (Dependencies) */}
      <PopoverRow label="After">
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          {step.after.length === 0 ? (
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
                minHeight: HEIGHT.compact,
                display: 'inline-flex',
                alignItems: 'center',
              }}
            >
              Nothing, it can start any time
            </span>
          ) : (
            step.after.map((depId) => (
              <DependencyChipRow
                key={depId}
                title={titleOfStep(depId)}
                standing={standingOfStep(depId)}
                onOpen={canOpenInProject(depId) ? () => onSelectStep(depId) : undefined}
                onRemove={() => onRemoveDependency(depId)}
              />
            ))
          )}

          {depCandidates.length > 0 && (
            <div ref={depMenuWrapRef} style={{ position: 'relative', alignSelf: 'flex-start' }}>
              <Chip
                kind="add"
                title="Add"
                label="Add dependency"
                onClick={() => setDepMenuOpen((o) => !o)}
              />
              {depMenuOpen && (
                <div
                  role="menu"
                  aria-label="Add prerequisite step"
                  style={{
                    position: 'absolute',
                    top: '100%',
                    left: 0,
                    marginTop: SPACE.xs,
                    minWidth: 220,
                    maxHeight: 200,
                    overflowY: 'auto',
                    padding: SPACE.xs,
                    borderRadius: ink.radius.box,
                    backgroundColor: rgbaToCss(ink.raised),
                    border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
                    boxShadow: shadowsToCss(ink.floatingShadows),
                    zIndex: 80,
                    display: 'flex',
                    flexDirection: 'column',
                    gap: SPACE.hair,
                  }}
                >
                  {depCandidates.map((cand) => (
                    <PopoverMenuOption
                      key={cand.id}
                      label={cand.title}
                      onClick={() => {
                        setDepMenuOpen(false);
                        onAddDependency(cand.id);
                      }}
                    />
                  ))}
                </div>
              )}
            </div>
          )}
        </div>
      </PopoverRow>

      {/* Unlocks (Downstream) */}
      <PopoverRow label="Unlocks">
        {unlocks.length === 0 ? (
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
              minHeight: HEIGHT.compact,
              display: 'inline-flex',
              alignItems: 'center',
            }}
          >
            Nothing yet
          </span>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
            {unlocks.map((next) => (
              <DependencyChipRow
                key={next.id}
                title={next.title}
                standing={standingOfStep(next.id)}
                onOpen={() => onSelectStep(next.id)}
              />
            ))}
          </div>
        )}
      </PopoverRow>

      {/* Label */}
      <PopoverRow label="Label">
        {editingLabel ? (
          <LabelInlineEditor
            initial={label ?? ''}
            placeholder="Add a label"
            onCommit={(val) => {
              onSetLabel(val);
              setEditingLabel(false);
            }}
            onCancel={() => setEditingLabel(false)}
          />
        ) : (
          <QuietRowButton
            text={label ?? 'Add a label'}
            filled={Boolean(label)}
            help={label ? 'Rename the label' : 'Name this card or stage, like Visuals or Frontend'}
            onClick={() => setEditingLabel(true)}
          />
        )}
      </PopoverRow>

      {/* Due Date */}
      <PopoverRow label="Due">
        <QuietRowButton
          text={dueWords ?? 'Add a date'}
          filled={Boolean(dueWords)}
          active={datePickerOpen}
          help={dueWords ? 'Change the due date' : 'Set a due date'}
          onClick={onToggleDatePicker}
        />
      </PopoverRow>

      {/* Priority */}
      <PopoverRow label="Priority">
        <MenuWord
          label="Priority"
          value={step.priority}
          options={(['low', 'medium', 'high', 'critical'] as const).map((p) => ({
            value: p,
            label: PRIORITY_LABELS[p],
          }))}
          onChange={(val) => onSetPriority(val as TaskPriority)}
        />
      </PopoverRow>

      {/* Inline Add After / Beside line */}
      {addingKind && (
        <LineField
          label={addingKind === 'after' ? 'A step after this one' : 'A step beside this one'}
          value={newStepTitle}
          onChange={setNewStepTitle}
          placeholder={addingKind === 'after' ? 'A step after this one' : 'A step beside this one'}
          typeStyle="note"
          autoFocus
          onKeyDown={(e) => {
            if (e.key === 'Enter') {
              e.preventDefault();
              const clean = newStepTitle.trim();
              if (clean) {
                if (addingKind === 'after') onAddAfter(clean);
                else onAddBeside(clean);
              }
              setNewStepTitle('');
              setAddingKind(null);
            } else if (e.key === 'Escape') {
              e.preventDefault();
              e.stopPropagation();
              setAddingKind(null);
            }
          }}
        />
      )}

      {/* Waiting explanation */}
      {standing === 'waiting' && waitingOn && (
        <div
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {displayStepTitle(waitingOn)}
        </div>
      )}

      {/* Footer Actions */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          flexWrap: 'wrap',
          gap: SPACE.xl,
          rowGap: SPACE.s,
          paddingTop: SPACE.xs,
          borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        }}
      >
        {standing === 'done' && canReopen && (
          <TextButton
            title="Reset"
            tone="accent"
            help="Put it back to not started"
            onClick={() => onSetStatus('todo')}
          />
        )}

        {standing === 'doingNow' && (
          <>
            <MailButton
              title="Done"
              size="compact"
              help="Mark it done"
              onClick={() => {
                onSetStatus('done');
                onClose();
              }}
            />
            <TextButton
              title="Pause"
              tone="accent"
              help="Back to not started"
              onClick={() => onSetStatus('todo')}
            />
          </>
        )}

        {standing === 'canStart' && (
          <>
            <MailButton
              title="Start"
              size="compact"
              help="Doing it now"
              onClick={() => onSetStatus('in_progress')}
            />
            <TextButton
              title="Done"
              tone="accent"
              help="Mark it done"
              onClick={() => {
                onSetStatus('done');
                onClose();
              }}
            />
          </>
        )}

        {standing === 'waiting' && (
          <>
            <TextButton
              title="Done"
              tone="accent"
              help="Mark it done"
              onClick={() => {
                onSetStatus('done');
                onClose();
              }}
            />
            <TextButton
              title="Start anyway"
              tone="quiet"
              help="Doing it now even though earlier steps are open"
              onClick={() => onSetStatus('in_progress')}
            />
          </>
        )}

        <TextButton
          title="Add after"
          tone="accent"
          help="Add a dependent step after this one"
          onClick={() => setAddingKind('after')}
        />

        <div style={{ flex: 1 }} />

        {/* More actions menu (Add beside, Remove from project, Delete step) */}
        <div ref={moreMenuWrapRef} style={{ position: 'relative' }}>
          <button
            type="button"
            aria-label="More step actions"
            aria-haspopup="menu"
            aria-expanded={moreMenuOpen}
            title="More actions"
            onClick={() => setMoreMenuOpen((o) => !o)}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: HEIGHT.compact,
              height: HEIGHT.compact,
              border: 'none',
              borderRadius: ink.radius.compact,
              backgroundColor: moreMenuOpen ? rgbaToCss(ink.buttonFill) : 'transparent',
              color: rgbaToCss(ink.secondary),
              cursor: 'pointer',
            }}
          >
            <MoreHorizontal size={ICON_SIZE.control} strokeWidth={2} />
          </button>

          {moreMenuOpen && (
            <div
              role="menu"
              aria-label="More step actions"
              style={{
                position: 'absolute',
                bottom: '100%',
                right: 0,
                marginBottom: SPACE.xs,
                minWidth: 188,
                padding: SPACE.xs,
                borderRadius: ink.radius.box,
                backgroundColor: rgbaToCss(ink.raised),
                border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
                boxShadow: shadowsToCss(ink.floatingShadows),
                zIndex: 85,
                display: 'flex',
                flexDirection: 'column',
                gap: SPACE.hair,
              }}
            >
              <PopoverMenuOption
                label="Add beside"
                icon={<Plus size={ICON_SIZE.inline} strokeWidth={2} />}
                onClick={() => {
                  setMoreMenuOpen(false);
                  setAddingKind('beside');
                }}
              />
              {step.projectId !== null && (
                <PopoverMenuOption
                  label="Remove from project"
                  icon={<FolderMinus size={ICON_SIZE.inline} strokeWidth={2} />}
                  onClick={() => {
                    setMoreMenuOpen(false);
                    onRemoveFromProject();
                    onClose();
                  }}
                />
              )}
            </div>
          )}
        </div>
      </div>
    </FloatingCard>
  );
}

// MARK: - Sub-Components

function PopoverRow({
  label,
  children,
}: {
  readonly label: string;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
      <span
        style={{
          width: 64,
          flexShrink: 0,
          minHeight: HEIGHT.compact,
          display: 'inline-flex',
          alignItems: 'center',
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </span>
      <div style={{ flex: 1, minWidth: 0 }}>{children}</div>
    </div>
  );
}

function QuietRowButton({
  text,
  filled,
  active = false,
  help,
  onClick,
}: {
  readonly text: string;
  readonly filled: boolean;
  readonly active?: boolean;
  readonly help: string;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      title={help}
      onClick={onClick}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      className="woozy-focusable"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        minHeight: HEIGHT.compact,
        maxWidth: '100%',
        padding: `0 ${EDGE.word}px`,
        marginLeft: -EDGE.word,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: active
          ? rgbaToCss(ink.selection)
          : hover
            ? rgbaToCss(ink.hover)
            : 'transparent',
        color: rgbaToCss(filled ? ink.primary : ink.secondary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        cursor: 'pointer',
        textAlign: 'left',
        overflow: 'hidden',
        textOverflow: 'ellipsis',
        whiteSpace: 'nowrap',
      }}
    >
      {text}
    </button>
  );
}

function DependencyChipRow({
  title,
  standing,
  onOpen,
  onRemove,
}: {
  readonly title: string;
  readonly standing: StepStanding;
  readonly onOpen?: () => void;
  readonly onRemove?: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      style={{
        display: 'flex',
        alignItems: 'flex-start',
        gap: SPACE.s,
        padding: `${SPACE.xs}px ${EDGE.word}px`,
        marginLeft: -EDGE.word,
        marginRight: -EDGE.word,
        borderRadius: ink.radius.compact,
        backgroundColor: hover ? rgbaToCss(ink.hover) : 'transparent',
        transition: 'background-color 120ms ease-out',
      }}
    >
      {onRemove ? (
        <button
          type="button"
          aria-label={`Stop waiting on ${title}`}
          title="Stop waiting on this"
          onClick={onRemove}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 18,
            height: 20,
            padding: 0,
            border: 'none',
            borderRadius: ink.radius.compact,
            background: 'transparent',
            color: rgbaToCss(ink.secondary),
            cursor: 'pointer',
            flexShrink: 0,
          }}
        >
          {hover ? (
            <X size={11} strokeWidth={2.4} />
          ) : (
            <StepMarkerFace standing={standing} size={12} />
          )}
        </button>
      ) : (
        <span
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 18,
            height: 20,
            flexShrink: 0,
          }}
        >
          <StepMarkerFace standing={standing} size={12} />
        </span>
      )}

      <button
        type="button"
        disabled={!onOpen}
        onClick={onOpen}
        title={title}
        className="woozy-focusable"
        style={{
          flex: 1,
          minWidth: 0,
          padding: 0,
          border: 'none',
          background: 'transparent',
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.primary),
          textAlign: 'left',
          cursor: onOpen ? 'pointer' : 'default',
          display: '-webkit-box',
          WebkitLineClamp: 2,
          WebkitBoxOrient: 'vertical',
          overflow: 'hidden',
        }}
      >
        {displayStepTitle(title)}
      </button>
    </div>
  );
}

function PopoverMenuOption({
  label,
  icon,
  destructive = false,
  onClick,
}: {
  readonly label: string;
  readonly icon?: React.ReactNode;
  readonly destructive?: boolean;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      role="menuitem"
      onClick={onClick}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        minHeight: HEIGHT.compact,
        padding: `0 ${SPACE.s}px`,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hover ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(destructive ? ink.red : ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
        overflow: 'hidden',
        textOverflow: 'ellipsis',
      }}
    >
      {icon && <span style={{ display: 'inline-flex', flexShrink: 0 }}>{icon}</span>}
      <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{label}</span>
    </button>
  );
}
