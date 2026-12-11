// Dedicated React root for the separate frameless transparent Woozy To-Do Bar floating window (todobar.html): compact pill, smart capture with live chips, Today & Later lanes, 1-level drag subtask nesting, Undo banner, and collapsible Daily Sticky Journal.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Pin } from 'lucide-react';
import type { TodoBarState } from '../../../electron/ipcTypes';
import type { BridgeClient } from '../../bridge/client';
import {
  Dot,
  IconButton,
  MailButton,
  MailIcon,
  SectionHeader,
  TextButton,
  Tick,
} from '../../components/ui';
import { AppProvider, useApp } from '../../state/AppContext';
import {
  boxEdge,
  boxEdgeWidth,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import '../../theme/global.css';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { STORAGE_KEYS, ThemeProvider, useInk, useTheme } from '../../theme/ThemeProvider';
import {
  HEIGHT,
  ICON_SIZE,
  SPACE,
  STROKE,
  type LookSettings,
  type ThemeColoursMap,
} from '../../theme/types';
import type { Project, TodoTask } from '../../types/models';
import {
  addLocalDays,
  diffCivilDays,
  formatClock24ToLabel,
  formatIsoDate,
  parseIsoDate,
  parseTaskQuickAdd,
} from '../../utils/dateParser';

// ---------------------------------------------------------------------------
// Storage Keys & Pure Helpers
// ---------------------------------------------------------------------------

const SUBTASKS_STORAGE_KEY = 'woozy.todobar.subtasks';
const LANE_OVERRIDE_KEY = 'woozy.todobar.laneOverrides';
const STEP_ASIDE_KEY = 'woozy.todobar.stepAside';
const PINNED_KEY = 'woozy.todobar.pinned';

const WEEKDAYS_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const MONTHS_SHORT = [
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

function readJsonMap<T>(key: string): Record<string, T> {
  try {
    if (typeof window === 'undefined') return {};
    const raw = window.localStorage.getItem(key);
    if (!raw) return {};
    const parsed = JSON.parse(raw) as unknown;
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? (parsed as Record<string, T>)
      : {};
  } catch {
    return {};
  }
}

function writeJsonMap(key: string, value: Record<string, unknown>): void {
  try {
    if (typeof window !== 'undefined') {
      window.localStorage.setItem(key, JSON.stringify(value));
    }
  } catch {
    // Ignore storage quota issues
  }
}

function readBoolPref(key: string, fallback: boolean): boolean {
  try {
    if (typeof window === 'undefined') return fallback;
    const raw = window.localStorage.getItem(key);
    if (raw === 'true') return true;
    if (raw === 'false') return false;
    return fallback;
  } catch {
    return fallback;
  }
}

function writeBoolPref(key: string, value: boolean): void {
  try {
    if (typeof window !== 'undefined') window.localStorage.setItem(key, String(value));
  } catch {
    // Ignore
  }
}

/** FNV-1a hash of project name mod 8 matching docs/THEMES.md:35. */
export function projectDotIndex(name: string): number {
  let hash = 0x811c9dc5;
  for (let i = 0; i < name.length; i += 1) {
    hash ^= name.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash % 8;
}

/** 4:00 am logical day rollover for the Daily Sticky Journal (docs/TODO-PANEL.md:138). */
export function getLogicalStickyDay(now: Date = new Date()): string {
  const shifted = new Date(now.getTime());
  if (shifted.getHours() < 4) {
    shifted.setDate(shifted.getDate() - 1);
  }
  return formatIsoDate(shifted);
}

function formatStickyDayLabel(isoDay: string, logicalToday: string): string {
  const d = parseIsoDate(isoDay);
  if (!d) return isoDay;
  const formatted = `${WEEKDAYS_SHORT[d.getDay()]} ${d.getDate()} ${MONTHS_SHORT[d.getMonth()]}`;
  if (isoDay === logicalToday) return `Today · ${formatted}`;
  const diff = diffCivilDays(isoDay, logicalToday);
  if (diff === 1) return `Yesterday · ${formatted}`;
  return formatted;
}

function normalizeForDuplicate(title: string): string {
  return title
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export interface DueChipInfo {
  readonly label: string;
  readonly tone: 'late' | 'today' | 'soon' | 'plain';
}

export function formatTaskDueChip(
  task: Pick<TodoTask, 'dueDate' | 'dueTime' | 'minutesLate'>,
  now: Date,
  is24Hour: boolean
): DueChipInfo | null {
  if (task.minutesLate !== null && task.minutesLate > 0) {
    const mins = Math.round(task.minutesLate);
    const label =
      mins >= 1440
        ? `${Math.floor(mins / 1440)}d late`
        : mins >= 60
          ? `${Math.floor(mins / 60)}h late`
          : `${mins}m late`;
    return { label, tone: 'late' };
  }
  if (!task.dueDate) return null;
  const dueDay = parseIsoDate(task.dueDate);
  if (!dueDay) return null;

  const todayIso = formatIsoDate(now);
  const diff = diffCivilDays(todayIso, task.dueDate);
  if (diff === null) return null;

  if (diff < 0) {
    const daysLate = Math.abs(diff);
    return { label: `${daysLate}d late`, tone: 'late' };
  }

  if (diff === 0) {
    if (task.dueTime) {
      const [hh, mm] = task.dueTime.split(':').map(Number);
      const dueMoment = new Date(
        dueDay.getFullYear(),
        dueDay.getMonth(),
        dueDay.getDate(),
        hh || 0,
        mm || 0,
        0,
        0
      );
      const lateMins = Math.floor((now.getTime() - dueMoment.getTime()) / 60_000);
      if (lateMins > 0) {
        const label =
          lateMins >= 60 ? `${Math.floor(lateMins / 60)}h late` : `${lateMins}m late`;
        return { label, tone: 'late' };
      }
      return { label: formatClock24ToLabel(task.dueTime, is24Hour), tone: 'today' };
    }
    return { label: 'Today', tone: 'today' };
  }

  if (diff === 1) {
    return {
      label: task.dueTime
        ? `Tmrw ${formatClock24ToLabel(task.dueTime, is24Hour)}`
        : 'Tomorrow',
      tone: 'soon',
    };
  }

  if (diff <= 6) {
    return {
      label: WEEKDAYS_SHORT[dueDay.getDay()],
      tone: 'plain',
    };
  }

  return {
    label: `${dueDay.getDate()} ${MONTHS_SHORT[dueDay.getMonth()]}`,
    tone: 'plain',
  };
}

// ---------------------------------------------------------------------------
// Cross-Window Theme Synchronization Hook
// ---------------------------------------------------------------------------

function useCrossWindowThemeSync(): void {
  const {
    setThemeId,
    setCustomAccent,
    setLook,
    resetLook,
    setThemeColours,
    resetThemeColours,
  } = useTheme();

  useEffect(() => {
    const onStorage = (event: StorageEvent): void => {
      if (event.key === STORAGE_KEYS.theme) {
        setThemeId(event.newValue || 'classic');
      } else if (event.key === STORAGE_KEYS.accent) {
        setCustomAccent(event.newValue);
      } else if (event.key === STORAGE_KEYS.look) {
        if (event.newValue === null) {
          resetLook();
        } else {
          try {
            const parsed = JSON.parse(event.newValue) as LookSettings;
            setLook(parsed);
          } catch {
            // Ignore invalid JSON
          }
        }
      } else if (event.key === STORAGE_KEYS.themeColours) {
        if (event.newValue === null) {
          resetThemeColours();
        } else {
          try {
            const parsed = JSON.parse(event.newValue) as ThemeColoursMap;
            setThemeColours(parsed);
          } catch {
            // Ignore invalid JSON
          }
        }
      }
    };
    window.addEventListener('storage', onStorage);
    return () => window.removeEventListener('storage', onStorage);
  }, [setThemeId, setCustomAccent, setLook, resetLook, setThemeColours, resetThemeColours]);
}

// ---------------------------------------------------------------------------
// Compact Pill Progress Ring SVG
// ---------------------------------------------------------------------------

function PillProgressRing({
  done,
  total,
  hasInProgress,
}: {
  readonly done: number;
  readonly total: number;
  readonly hasInProgress: boolean;
}): React.ReactElement {
  const ink = useInk();
  const size = 20;
  const strokeW = 2;
  const r = (size - strokeW) / 2;
  const circ = 2 * Math.PI * r;
  const fraction = total > 0 ? Math.min(1, Math.max(0, done / total)) : 0;
  const allDone = total > 0 && done >= total;

  return (
    <span
      aria-hidden="true"
      style={{
        position: 'relative',
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: size,
        height: size,
        flexShrink: 0,
      }}
    >
      <svg
        width={size}
        height={size}
        viewBox={`0 0 ${size} ${size}`}
        style={{ transform: 'rotate(-90deg)' }}
      >
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={rgbaToCss(ink.rule)}
          strokeWidth={strokeW}
        />
        {fraction > 0 && (
          <circle
            cx={size / 2}
            cy={size / 2}
            r={r}
            fill="none"
            stroke={rgbaToCss(ink.green)}
            strokeWidth={strokeW}
            strokeLinecap="round"
            strokeDasharray={circ}
            strokeDashoffset={circ * (1 - fraction)}
            style={{ transition: 'stroke-dashoffset 260ms cubic-bezier(0.22, 1, 0.36, 1)' }}
          />
        )}
      </svg>
      {allDone ? (
        <span style={{ position: 'absolute', display: 'inline-flex' }}>
          <MailIcon icon="checkmark" size={9} weight={700} color={rgbaToCss(ink.green)} />
        </span>
      ) : hasInProgress ? (
        <span
          className="woozy-progress-dot"
          style={{
            position: 'absolute',
            width: 6,
            height: 6,
            backgroundColor: rgbaToCss(ink.green),
          }}
        />
      ) : null}
    </span>
  );
}

// ---------------------------------------------------------------------------
// Daily Sticky Journal View (Date Navigation + Auto-Save + Make Task)
// ---------------------------------------------------------------------------

interface StickyJournalProps {
  readonly logicalToday: string;
  readonly onMakeTaskFromLine: (line: string) => Promise<void>;
  readonly compact?: boolean;
  readonly keyboardNavActive?: boolean;
  readonly onError?: (msg: string) => void;
}

function StickyJournalView({
  logicalToday,
  onMakeTaskFromLine,
  compact = false,
  keyboardNavActive = true,
  onError,
}: StickyJournalProps): React.ReactElement {
  const ink = useInk();
  const { loadStickyNote, saveStickyNote } = useApp();

  const [shownDate, setShownDate] = useState<string>(logicalToday);
  const [text, setText] = useState<string>('');
  const [loadedDate, setLoadedDate] = useState<string | null>(null);
  const [saveState, setSaveState] = useState<'idle' | 'saving' | 'saved'>('idle');
  const [activeLineText, setActiveLineText] = useState<string>('');

  const saveTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const dirtyRef = useRef(false);
  const latestTextRef = useRef('');
  const latestBaseRef = useRef('');
  const shownDateRef = useRef(shownDate);
  shownDateRef.current = shownDate;
  const isTodayRef = useRef(shownDate === logicalToday);
  isTodayRef.current = shownDate === logicalToday;
  const saveStickyNoteRef = useRef(saveStickyNote);
  saveStickyNoteRef.current = saveStickyNote;
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);

  const isToday = shownDate === logicalToday;

  const flushSave = useCallback(async () => {
    if (saveTimerRef.current !== null) {
      clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    if (!dirtyRef.current || !isTodayRef.current) return;
    dirtyRef.current = false;
    setSaveState('saving');
    try {
      await saveStickyNoteRef.current(latestTextRef.current, {
        date: shownDateRef.current,
        base: latestBaseRef.current,
      });
      latestBaseRef.current = latestTextRef.current;
      setSaveState('saved');
    } catch (err) {
      setSaveState('idle');
      onError?.(err instanceof Error ? err.message : 'Could not save sticky note.');
    }
  }, [onError]);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const note = await loadStickyNote({ date: shownDate });
      if (cancelled) return;
      const content = note?.content ?? '';
      setText(content);
      latestTextRef.current = content;
      latestBaseRef.current = note?.base ?? content;
      dirtyRef.current = false;
      setLoadedDate(shownDate);
      setSaveState('idle');
    })();
    return () => {
      cancelled = true;
    };
  }, [shownDate, loadStickyNote]);

  // Flush dirty journal edits on unmount / collapse / tab switch so notes are never lost (UX-041).
  useEffect(() => {
    return () => {
      if (saveTimerRef.current !== null) {
        clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      if (dirtyRef.current && isTodayRef.current) {
        dirtyRef.current = false;
        void saveStickyNoteRef.current(latestTextRef.current, {
          date: shownDateRef.current,
          base: latestBaseRef.current,
        });
      }
    };
  }, []);

  const stepDay = useCallback(
    async (delta: -1 | 1) => {
      if (dirtyRef.current) {
        await flushSave();
      }
      const base = parseIsoDate(shownDate) ?? new Date();
      const next = formatIsoDate(addLocalDays(base, delta));
      if (next > logicalToday) return;
      setShownDate(next);
    },
    [flushSave, logicalToday, shownDate]
  );

  // Ctrl+[ / Ctrl+] navigate journal days ONLY when Journal tab is active or sticky textarea has focus (UX-029).
  useEffect(() => {
    const onKey = (event: KeyboardEvent): void => {
      if (event.isComposing) return;
      const active = document.activeElement;
      const focusedInsideSticky = active === textareaRef.current;
      if (!keyboardNavActive && !focusedInsideSticky) return;
      if (
        active &&
        !focusedInsideSticky &&
        (active.tagName === 'INPUT' ||
          active.tagName === 'TEXTAREA' ||
          (active as HTMLElement).isContentEditable)
      ) {
        return;
      }
      if ((event.ctrlKey || event.metaKey) && event.key === '[') {
        event.preventDefault();
        void stepDay(-1);
      } else if ((event.ctrlKey || event.metaKey) && event.key === ']') {
        event.preventDefault();
        void stepDay(1);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [stepDay, keyboardNavActive]);

  const handleChange = (nextVal: string): void => {
    if (!isToday) return;
    setText(nextVal);
    latestTextRef.current = nextVal;
    dirtyRef.current = true;
    setSaveState('saving');
    if (saveTimerRef.current !== null) clearTimeout(saveTimerRef.current);
    saveTimerRef.current = setTimeout(() => {
      void flushSave();
    }, 550);
  };

  const updateCursorLine = (): void => {
    const el = textareaRef.current;
    if (!el || !isToday) {
      setActiveLineText('');
      return;
    }
    const pos = el.selectionStart ?? 0;
    const before = el.value.slice(0, pos);
    const lineStart = before.lastIndexOf('\n') + 1;
    const nextBreak = el.value.indexOf('\n', pos);
    const lineEnd = nextBreak === -1 ? el.value.length : nextBreak;
    const rawLine = el.value.slice(lineStart, lineEnd).replace(/^[\s\-*•\[\]xX]+/, '').trim();
    setActiveLineText(rawLine.length >= 2 ? rawLine : '');
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'body');
  const stickyFill = ink.increaseContrast
    ? rgbaToCss(ink.surface)
    : rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.11 : 0.09));
  const stickyEdge = ink.increaseContrast
    ? rgbaToCss(withAlpha(ink.primary, 0.75))
    : rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.28 : 0.32));

  return (
    <div
      data-testid="todobar-sticky-journal"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        padding: SPACE.m,
        borderRadius: ink.radius.card,
        backgroundColor: stickyFill,
        border: `1px solid ${stickyEdge}`,
        flex: compact ? undefined : 1,
        minHeight: compact ? 132 : 240,
      }}
    >
      {/* Journal date header */}
      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.xs }}>
        <IconButton
          icon="chevron.left"
          label="Previous day"
          help="Earlier note, Ctrl+["
          onClick={() => void stepDay(-1)}
        />
        <span
          data-testid="sticky-date-label"
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(ink.primary),
          }}
        >
          {formatStickyDayLabel(shownDate, logicalToday)}
        </span>
        <IconButton
          icon="chevron.right"
          label="Next day"
          help="Later note, Ctrl+]"
          disabled={isToday}
          onClick={() => void stepDay(1)}
        />
        {!isToday && (
          <TextButton
            title="Today"
            tone="accent"
            help="Return to today's note"
            onClick={() => setShownDate(logicalToday)}
          />
        )}
        <div style={{ flex: 1 }} />
        <span
          data-testid="sticky-save-state"
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: 11,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {!isToday
            ? 'Read-only'
            : saveState === 'saving'
              ? 'Saving…'
              : saveState === 'saved'
                ? 'Saved'
                : loadedDate === shownDate
                  ? 'Auto-save'
                  : 'Loading…'}
        </span>
      </div>

      {/* Editable (today) or read-only (past days) note body */}
      <textarea
        ref={textareaRef}
        aria-label={`Daily sticky journal for ${shownDate}`}
        readOnly={!isToday}
        value={text}
        placeholder={
          isToday
            ? "Jot down quick thoughts for today… (Ctrl+Enter promotes a line to a task)"
            : 'No note recorded for this day.'
        }
        onChange={(e) => handleChange(e.target.value)}
        onBlur={() => void flushSave()}
        onKeyUp={updateCursorLine}
        onClick={updateCursorLine}
        onKeyDown={(e) => {
          if ((e.ctrlKey || e.metaKey) && e.key === 'Enter' && isToday && activeLineText) {
            e.preventDefault();
            void onMakeTaskFromLine(activeLineText);
          }
        }}
        style={{
          flex: 1,
          width: '100%',
          minHeight: compact ? 74 : 168,
          border: 'none',
          outline: 'none',
          resize: 'none',
          background: 'transparent',
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: 1.5,
          color: rgbaToCss(isToday ? ink.primary : ink.secondary),
          userSelect: 'text',
        }}
      />

      {/* Explicit Make Task promotion bar on today's note */}
      {isToday && activeLineText && (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: SPACE.s,
            paddingTop: SPACE.xs,
            borderTop: `var(--ink-hairline) solid ${stickyEdge}`,
          }}
        >
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: 11.5,
              color: rgbaToCss(ink.secondary),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            Line: {activeLineText}
          </span>
          <TextButton
            title="Make task"
            tone="accent"
            help="Create a task from this note line, Ctrl+Enter"
            onClick={() => void onMakeTaskFromLine(activeLineText)}
          />
        </div>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Task Row with 1-Click Tick, Due Chips, Project Dot & Drag Subtask Nesting
// ---------------------------------------------------------------------------

interface TodoRowProps {
  readonly task: TodoTask;
  readonly projects: readonly Project[];
  readonly isSubtask: boolean;
  readonly isTodayLane: boolean;
  readonly isStruck: boolean;
  readonly isFocused: boolean;
  readonly isDragTarget: boolean;
  readonly dropBlockedReason: string | null;
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly onTick: (task: TodoTask) => void;
  readonly onMoveLane: (task: TodoTask, target: 'today' | 'later') => void;
  readonly onUnnest?: (taskId: number) => void;
  readonly onDragStartTask: (taskId: number) => void;
  readonly onDragOverTask: (targetId: number) => void;
  readonly onDragEndTask: () => void;
  readonly onDropOnTask: (targetId: number) => void;
  readonly onFocusRow: (taskId: number) => void;
}

function TodoRow({
  task,
  projects,
  isSubtask,
  isTodayLane,
  isStruck,
  isFocused,
  isDragTarget,
  dropBlockedReason,
  now,
  is24Hour,
  onTick,
  onMoveLane,
  onUnnest,
  onDragStartTask,
  onDragOverTask,
  onDragEndTask,
  onDropOnTask,
  onFocusRow,
}: TodoRowProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'body');
  const dueChip = useMemo(() => formatTaskDueChip(task, now, is24Hour), [task, now, is24Hour]);

  const projectColor = useMemo(() => {
    if (!task.project && task.projectId === null) return null;
    if (ink.style.dots === 'ink') {
      return ink.secondary;
    }
    const match = projects.find((p) => p.id === task.projectId || p.name === task.project);
    if (match?.color) return match.color;
    const idx = projectDotIndex(task.project ?? String(task.projectId));
    return ink.dots[idx] ?? ink.accent;
  }, [task.project, task.projectId, projects, ink.dots, ink.accent, ink.style.dots, ink.secondary]);

  const dueChipColors = useMemo(() => {
    if (!dueChip) return null;
    if (dueChip.tone === 'late') {
      return {
        bg: rgbaToCss(withAlpha(ink.red, ink.isDark ? 0.22 : 0.12)),
        fg: rgbaToCss(ink.red),
      };
    }
    if (dueChip.tone === 'today') {
      return {
        bg: rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.2 : 0.12)),
        fg: rgbaToCss(ink.amber),
      };
    }
    return {
      bg: rgbaToCss(ink.wash),
      fg: rgbaToCss(ink.secondary),
    };
  }, [dueChip, ink]);

  return (
    <div
      data-testid={`todobar-task-${task.id}`}
      data-subtask={isSubtask ? 'true' : 'false'}
      draggable={!isStruck}
      onDragStart={(e) => {
        e.dataTransfer.effectAllowed = 'move';
        e.dataTransfer.setData('text/plain', String(task.id));
        onDragStartTask(task.id);
      }}
      onDragOver={(e) => {
        e.preventDefault();
        e.dataTransfer.dropEffect = dropBlockedReason ? 'none' : 'move';
        onDragOverTask(task.id);
      }}
      onDragEnd={onDragEndTask}
      onDrop={(e) => {
        e.preventDefault();
        onDropOnTask(task.id);
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      onClick={() => onFocusRow(task.id)}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        minHeight: 34,
        paddingLeft: isSubtask ? 28 : SPACE.s,
        paddingRight: SPACE.s,
        paddingTop: 5,
        paddingBottom: 5,
        borderRadius: ink.radius.control,
        backgroundColor: isDragTarget
          ? rgbaToCss(
              dropBlockedReason
                ? withAlpha(ink.red, 0.1)
                : withAlpha(ink.accent, 0.12)
            )
          : isFocused
            ? rgbaToCss(ink.wash)
            : hovering
              ? rgbaToCss(ink.hover)
              : 'transparent',
        outline: isDragTarget
          ? `1.5px dashed ${rgbaToCss(dropBlockedReason ? ink.red : ink.accent)}`
          : 'none',
        transition: 'background-color 120ms ease-out',
        cursor: 'grab',
      }}
    >
      {/* Subtle vertical guide for nested 1-level subtasks */}
      {isSubtask && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            left: 16,
            top: 4,
            bottom: 4,
            width: 1.5,
            borderRadius: 99,
            backgroundColor: rgbaToCss(ink.rule),
          }}
        />
      )}

      {/* One-click Tick button */}
      <button
        type="button"
        aria-label={`Complete ${task.title}`}
        title="Mark done"
        onClick={(e) => {
          e.stopPropagation();
          onTick(task);
        }}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: 24,
          height: 24,
          padding: 0,
          border: 'none',
          background: 'transparent',
          cursor: 'pointer',
          borderRadius: '9999px',
          flexShrink: 0,
        }}
      >
        <Tick done={isStruck} started={task.inProgress && !isStruck} size={17} />
      </button>

      {/* Task title — aligned strictly on one clean left edge across all rows (Principle 2) */}
      <div
        style={{
          flex: 1,
          minWidth: 0,
          display: 'flex',
          alignItems: 'center',
          gap: 6,
        }}
      >
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            fontWeight: task.inProgress ? 600 : 400,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(isStruck ? ink.secondary : ink.primary),
            textDecoration: isStruck ? 'line-through' : 'none',
            opacity: isStruck ? 0.65 : 1,
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
            transition: 'opacity 140ms ease-out',
          }}
        >
          {task.title}
        </span>
      </div>

      {/* Drop feedback pill while dragging */}
      {isDragTarget && (
        <span
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: 11,
            fontWeight: 600,
            color: rgbaToCss(dropBlockedReason ? ink.red : ink.accentText),
            whiteSpace: 'nowrap',
          }}
        >
          {dropBlockedReason ?? 'Make subtask'}
        </span>
      )}

      {/* Hover quick actions or trailing project dot + due chip */}
      {!isDragTarget && hovering && !isStruck ? (
        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.xs, flexShrink: 0 }}>
          {isSubtask && onUnnest && (
            <TextButton
              title="Un-nest"
              tone="quiet"
              help="Move back to top level, Shift+Tab"
              onClick={(e) => {
                e.stopPropagation();
                onUnnest(task.id);
              }}
            />
          )}
          <TextButton
            title={isTodayLane ? 'Later' : 'Today'}
            tone="quiet"
            help={isTodayLane ? 'Move to Later' : 'Move to Today'}
            onClick={(e) => {
              e.stopPropagation();
              onMoveLane(task, isTodayLane ? 'later' : 'today');
            }}
          />
        </div>
      ) : (
        !isDragTarget &&
        (projectColor || (dueChip && dueChipColors)) && (
          <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6, flexShrink: 0 }}>
            {projectColor && (
              <span title={task.project ?? 'Project'} style={{ display: 'inline-flex', flexShrink: 0 }}>
                <Dot color={projectColor} size={7} />
              </span>
            )}
            {dueChip && dueChipColors && (
              <span
                data-testid={`todobar-due-${task.id}`}
                className="woozy-tabular-nums"
                style={{
                  paddingLeft: 6,
                  paddingRight: 6,
                  paddingTop: 2,
                  paddingBottom: 2,
                  borderRadius: ink.radius.compact,
                  backgroundColor: dueChipColors.bg,
                  color: dueChipColors.fg,
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 11,
                  fontWeight: dueChip.tone === 'late' ? 600 : 500,
                  whiteSpace: 'nowrap',
                  flexShrink: 0,
                }}
              >
                {dueChip.label}
              </span>
            )}
          </div>
        )
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Inner TodoBar Workspace (Connected to ThemeProvider & AppProvider)
// ---------------------------------------------------------------------------

interface UndoBannerState {
  readonly label: string;
  readonly completedIds: number[];
}

export interface TodoBarContentProps {
  readonly initialExpanded?: boolean;
}

export function TodoBarContent({
  initialExpanded = false,
}: TodoBarContentProps): React.ReactElement {
  const ink = useInk();
  useCrossWindowThemeSync();

  const {
    todayTasks,
    allTasks,
    projects,
    preferences,
    visibleToasts,
    dismissToast,
    addTask,
    updateTask,
    completeTask,
    uncompleteTask,
    loadStickyNote,
    saveStickyNote,
  } = useApp();

  const [expanded, setExpanded] = useState<boolean>(initialExpanded);
  const [todoBarState, setTodoBarState] = useState<TodoBarState | null>(null);
  const [activeTab, setActiveTab] = useState<'tasks' | 'journal'>('tasks');
  const [inlineStickyOpen, setInlineStickyOpen] = useState<boolean>(false);
  const inlineStickyRef = useRef<HTMLDivElement | null>(null);
  const tasksScrollRef = useRef<HTMLDivElement | null>(null);
  const [scrollEdges, setScrollEdges] = useState<{ top: boolean; bottom: boolean }>({
    top: false,
    bottom: false,
  });

  const syncScrollEdges = useCallback(() => {
    const el = tasksScrollRef.current;
    if (!el) return;
    const top = el.scrollTop > 4;
    const bottom = el.scrollTop + el.clientHeight < el.scrollHeight - 4;
    setScrollEdges((prev) =>
      prev.top === top && prev.bottom === bottom ? prev : { top, bottom }
    );
  }, []);

  useEffect(() => {
    if (!inlineStickyOpen) return;
    const raf = requestAnimationFrame(() => {
      const target = inlineStickyRef.current;
      if (target && typeof target.scrollIntoView === 'function') {
        target.scrollIntoView({ behavior: 'smooth', block: 'end' });
      }
      if (tasksScrollRef.current) {
        tasksScrollRef.current.scrollTop = tasksScrollRef.current.scrollHeight;
      }
      syncScrollEdges();
    });
    return () => cancelAnimationFrame(raf);
  }, [inlineStickyOpen, syncScrollEdges]);
  const [laterOpen, setLaterOpen] = useState<boolean>(true);
  useEffect(() => {
    const raf = requestAnimationFrame(syncScrollEdges);
    return () => cancelAnimationFrame(raf);
  }, [activeTab, laterOpen, inlineStickyOpen, allTasks.length, syncScrollEdges]);
  const [pinned, setPinned] = useState<boolean>(() => readBoolPref(PINNED_KEY, false));
  const [stepAsideEnabled, setStepAsideEnabled] = useState<boolean>(() =>
    readBoolPref(STEP_ASIDE_KEY, true)
  );
  const [steppedAsideOffset, setSteppedAsideOffset] = useState<number>(0);
  const [inlineError, setInlineError] = useState<string | null>(null);

  // Smart Capture state
  const [captureText, setCaptureText] = useState<string>('');
  const [keepAsTyped, setKeepAsTyped] = useState<boolean>(false);
  const [captureNotice, setCaptureNotice] = useState<string | null>(null);
  const captureInputRef = useRef<HTMLInputElement | null>(null);

  // Instant strike-through & inline Undo banner
  const [struckIds, setStruckIds] = useState<Set<number>>(() => new Set());
  const [undoBanner, setUndoBanner] = useState<UndoBannerState | null>(null);
  const undoTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  // 1-level subtask parent map (childId -> parentId) & manual Today/Later lane overrides
  const [parentMap, setParentMap] = useState<Record<string, number>>(() =>
    readJsonMap<number>(SUBTASKS_STORAGE_KEY)
  );
  const [laneOverrides, setLaneOverrides] = useState<Record<string, 'today' | 'later'>>(() =>
    readJsonMap<'today' | 'later'>(LANE_OVERRIDE_KEY)
  );

  // Drag & keyboard cursor state
  const [draggingId, setDraggingId] = useState<number | null>(null);
  const [dragOverId, setDragOverId] = useState<number | null>(null);
  const [focusedTaskId, setFocusedTaskId] = useState<number | null>(null);

  // Live clock tick (1 min) so overdue chips and 4am sticky rollover stay accurate
  const [now, setNow] = useState<Date>(() => new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, []);

  // Ensure document body stays transparent for the frameless transparent Electron window
  useEffect(() => {
    if (typeof document === 'undefined') return;
    document.documentElement.style.background = 'transparent';
    document.body.style.background = 'transparent';
    document.body.style.backgroundImage = 'none';
  }, []);

  // Sync with Electron TodoBar IPC bridge (`window.woozy.todoBar`)
  useEffect(() => {
    const tb = window.woozy?.todoBar;
    if (!tb) return;
    void tb
      .getState()
      .then((state) => {
        setTodoBarState(state);
        setExpanded(state.expanded);
      })
      .catch(() => {});
    const unsubState = tb.onStateChange?.((state) => {
      setTodoBarState(state);
      setExpanded(state.expanded);
    });
    const unsubFocus = tb.onFocusCapture?.(() => {
      setExpanded(true);
      setActiveTab('tasks');
      requestAnimationFrame(() => captureInputRef.current?.focus());
    });
    return () => {
      unsubState?.();
      unsubFocus?.();
    };
  }, []);

  const expandBar = useCallback(() => {
    setSteppedAsideOffset(0);
    setExpanded(true);
    if (window.woozy?.todoBar) {
      void window.woozy.todoBar.expand().catch(() => {});
    }
    requestAnimationFrame(() => captureInputRef.current?.focus());
  }, []);

  const collapseBar = useCallback(() => {
    setExpanded(false);
    setCaptureNotice(null);
    if (window.woozy?.todoBar) {
      void window.woozy.todoBar.collapse().catch(() => {});
    }
  }, []);

  const toggleExpanded = useCallback(() => {
    if (expanded) collapseBar();
    else expandBar();
  }, [expanded, collapseBar, expandBar]);

  // Open allTasks merged cleanly with todayTasks (preserving open status)
  const openTasks = useMemo(() => {
    const byId = new Map<number, TodoTask>();
    for (const t of allTasks) {
      if (t.status !== 'done' && t.status !== 'skipped') byId.set(t.id, t);
    }
    for (const t of todayTasks) {
      if (t.status !== 'done' && t.status !== 'skipped') byId.set(t.id, t);
    }
    return Array.from(byId.values());
  }, [allTasks, todayTasks]);

  const openTaskById = useMemo(() => {
    const m = new Map<number, TodoTask>();
    for (const t of openTasks) m.set(t.id, t);
    return m;
  }, [openTasks]);

  // Clean 1-level subtask lookup: only keep parent links where parent is open and is itself top-level
  const { childrenByParent, validParentOf } = useMemo(() => {
    const children = new Map<number, TodoTask[]>();
    const parentOf = new Map<number, number>();
    for (const task of openTasks) {
      const pid = parentMap[String(task.id)];
      if (
        typeof pid === 'number' &&
        pid !== task.id &&
        openTaskById.has(pid) &&
        parentMap[String(pid)] === undefined
      ) {
        parentOf.set(task.id, pid);
        const list = children.get(pid) ?? [];
        list.push(task);
        children.set(pid, list);
      }
    }
    return { childrenByParent: children, validParentOf: parentOf };
  }, [openTasks, openTaskById, parentMap]);

  const todayIso = useMemo(() => formatIsoDate(now), [now]);
  const logicalStickyToday = useMemo(() => getLogicalStickyDay(now), [now]);
  const is24Hour = preferences.clock === 'twentyFourHour';

  // Partition top-level tasks into Today and Later lanes
  const { todayTopLevel, laterTopLevel } = useMemo(() => {
    const todayList: TodoTask[] = [];
    const laterList: TodoTask[] = [];

    for (const task of openTasks) {
      if (validParentOf.has(task.id)) continue; // Subtasks render beneath their parent
      const override = laneOverrides[String(task.id)];
      const isDueTodayOrLate = task.dueDate !== null && task.dueDate <= todayIso;
      const inToday =
        override === 'today'
          ? true
          : override === 'later'
            ? false
            : task.section === 'today' || task.inProgress || isDueTodayOrLate;

      if (inToday) todayList.push(task);
      else laterList.push(task);
    }

    // Order Today: in_progress first, then overdue, then due today, then picks
    todayList.sort((a, b) => {
      if (a.inProgress !== b.inProgress) return a.inProgress ? -1 : 1;
      const aLate = (a.dueDate && a.dueDate < todayIso) || (a.minutesLate ?? 0) > 0;
      const bLate = (b.dueDate && b.dueDate < todayIso) || (b.minutesLate ?? 0) > 0;
      if (aLate !== bLate) return aLate ? -1 : 1;
      if (a.dueDate && b.dueDate && a.dueDate !== b.dueDate) return a.dueDate.localeCompare(b.dueDate);
      if (Boolean(a.dueDate) !== Boolean(b.dueDate)) return a.dueDate ? -1 : 1;
      return a.id - b.id;
    });

    // Order Later: dated soonest first, then undated
    laterList.sort((a, b) => {
      if (a.dueDate && b.dueDate && a.dueDate !== b.dueDate) return a.dueDate.localeCompare(b.dueDate);
      if (Boolean(a.dueDate) !== Boolean(b.dueDate)) return a.dueDate ? -1 : 1;
      return a.id - b.id;
    });

    return { todayTopLevel: todayList, laterTopLevel: laterList };
  }, [openTasks, validParentOf, laneOverrides, todayIso]);

  const orderedVisibleTasks = useMemo(() => {
    const list: TodoTask[] = [];
    for (const t of todayTopLevel) {
      list.push(t);
      const subs = childrenByParent.get(t.id) ?? [];
      list.push(...subs);
    }
    if (laterOpen) {
      for (const t of laterTopLevel) {
        list.push(t);
        const subs = childrenByParent.get(t.id) ?? [];
        list.push(...subs);
      }
    }
    return list;
  }, [todayTopLevel, laterTopLevel, childrenByParent, laterOpen]);

  // Live Smart Capture parser
  const parsedCapture = useMemo(
    () => parseTaskQuickAdd(captureText, now, is24Hour),
    [captureText, now, is24Hour]
  );

  const hasParsedTokens =
    !keepAsTyped &&
    (parsedCapture.dueDate !== null ||
      parsedCapture.dueTime !== null ||
      parsedCapture.recurring !== null ||
      parsedCapture.estimatedMinutes !== null);

  const captureDefaultLane: 'today' | 'later' =
    !keepAsTyped && parsedCapture.dueDate !== null && parsedCapture.dueDate > todayIso
      ? 'later'
      : 'today';

  const handleSubmitCapture = useCallback(
    async (targetLane: 'today' | 'later') => {
      const raw = captureText.trim();
      if (!raw) return;

      const title = keepAsTyped ? raw : parsedCapture.title || raw;
      const normalized = normalizeForDuplicate(title);
      const duplicate = openTasks.find((t) => normalizeForDuplicate(t.title) === normalized);
      if (duplicate) {
        setCaptureNotice(`Already on your list: "${duplicate.title}"`);
        return;
      }

      setCaptureNotice(null);
      const created = await addTask({
        title,
        dueDate: keepAsTyped ? null : parsedCapture.dueDate,
        dueTime: keepAsTyped ? null : parsedCapture.dueTime,
        recurring: keepAsTyped ? null : parsedCapture.recurring,
        estimatedMinutes: keepAsTyped ? null : parsedCapture.estimatedMinutes,
        section: targetLane === 'today' ? 'today' : 'this_week',
      });

      if (created) {
        setLaneOverrides((prev) => {
          const next = { ...prev, [String(created.id)]: targetLane };
          writeJsonMap(LANE_OVERRIDE_KEY, next);
          return next;
        });
      }
      setCaptureText('');
      setKeepAsTyped(false);
    },
    [captureText, keepAsTyped, parsedCapture, openTasks, addTask]
  );

  const handleAppendToSticky = useCallback(async () => {
    const line = captureText.trim();
    if (!line) return;
    try {
      const current = await loadStickyNote({ date: logicalStickyToday });
      const existing = current?.content?.trimEnd() ?? '';
      const nextContent = existing ? `${existing}\n- ${line}` : `- ${line}`;
      // Pass explicit target + base from loaded note to avoid stale React closure (UX-032).
      await saveStickyNote(nextContent, {
        date: logicalStickyToday,
        base: current?.base ?? current?.content ?? '',
      });
      setCaptureText('');
      setKeepAsTyped(false);
      setInlineError(null);
      setCaptureNotice('Added to today’s sticky note.');
      setTimeout(() => setCaptureNotice(null), 2200);
    } catch (err) {
      setInlineError(err instanceof Error ? err.message : 'Could not save to sticky note.');
    }
  }, [captureText, loadStickyNote, logicalStickyToday, saveStickyNote]);

  const handleMakeTaskFromStickyLine = useCallback(
    async (line: string) => {
      const parsed = parseTaskQuickAdd(line, now, is24Hour);
      const title = parsed.title || line;
      await addTask({
        title,
        dueDate: parsed.dueDate,
        dueTime: parsed.dueTime,
        recurring: parsed.recurring,
        estimatedMinutes: parsed.estimatedMinutes,
        section: parsed.dueDate && parsed.dueDate > todayIso ? 'this_week' : 'today',
      });
      setCaptureNotice(`Created task: "${title}"`);
      setTimeout(() => setCaptureNotice(null), 2200);
    },
    [addTask, is24Hour, now, todayIso]
  );

  // Instant strike-through completion + Undo banner (completes open subtasks together per docs/TODO-PANEL.md:133)
  const handleTickTask = useCallback(
    (task: TodoTask) => {
      const openSubs = (childrenByParent.get(task.id) ?? []).filter(
        (s) => !struckIds.has(s.id)
      );
      const idsToComplete = [task.id, ...openSubs.map((s) => s.id)];

      setStruckIds((prev) => {
        const next = new Set(prev);
        for (const id of idsToComplete) next.add(id);
        return next;
      });

      if (undoTimerRef.current !== null) clearTimeout(undoTimerRef.current);
      const label =
        openSubs.length > 0
          ? `Done: ${task.title} (+${openSubs.length} subtask${openSubs.length === 1 ? '' : 's'})`
          : `Done: ${task.title}`;
      setUndoBanner({ label, completedIds: idsToComplete });

      undoTimerRef.current = setTimeout(() => {
        setUndoBanner(null);
      }, 7000);

      void (async () => {
        for (const id of idsToComplete) {
          await completeTask(id);
        }
        setStruckIds((prev) => {
          const next = new Set(prev);
          for (const id of idsToComplete) next.delete(id);
          return next;
        });
      })();
    },
    [childrenByParent, completeTask, struckIds]
  );

  const handleUndoComplete = useCallback(async () => {
    if (!undoBanner) return;
    if (undoTimerRef.current !== null) {
      clearTimeout(undoTimerRef.current);
      undoTimerRef.current = null;
    }
    const ids = undoBanner.completedIds;
    setUndoBanner(null);
    for (const id of ids) {
      await uncompleteTask(id);
    }
  }, [undoBanner, uncompleteTask]);

  useEffect(() => {
    return () => {
      if (undoTimerRef.current !== null) clearTimeout(undoTimerRef.current);
    };
  }, []);

  // Strict 1-level subtask nesting validation & mutation
  const getDropBlockedReason = useCallback(
    (sourceId: number | null, targetId: number): string | null => {
      if (sourceId === null || sourceId === targetId) return 'Same task';
      if ((childrenByParent.get(sourceId)?.length ?? 0) > 0) {
        return '1 level max (already has subtasks)';
      }
      if (validParentOf.has(targetId)) {
        return '1 level max (already a subtask)';
      }
      return null;
    },
    [childrenByParent, validParentOf]
  );

  const nestTaskUnder = useCallback(
    (childId: number, parentId: number) => {
      const reason = getDropBlockedReason(childId, parentId);
      if (reason) {
        setCaptureNotice(reason);
        setTimeout(() => setCaptureNotice(null), 2200);
        return;
      }
      setParentMap((prev) => {
        const next = { ...prev, [String(childId)]: parentId };
        writeJsonMap(SUBTASKS_STORAGE_KEY, next);
        return next;
      });
    },
    [getDropBlockedReason]
  );

  const unnestTask = useCallback((childId: number) => {
    setParentMap((prev) => {
      if (!(String(childId) in prev)) return prev;
      const next = { ...prev };
      delete next[String(childId)];
      writeJsonMap(SUBTASKS_STORAGE_KEY, next);
      return next;
    });
  }, []);

  const handleMoveLane = useCallback(
    (task: TodoTask, target: 'today' | 'later') => {
      setLaneOverrides((prev) => {
        const next = { ...prev, [String(task.id)]: target };
        writeJsonMap(LANE_OVERRIDE_KEY, next);
        return next;
      });
      // Persist lane move via tasks.update so Main Window stays in sync (UX-005).
      const nextDueDate =
        target === 'today' ? todayIso : formatIsoDate(addLocalDays(now, 1));
      void updateTask({ taskId: task.id, dueDate: nextDueDate });
    },
    [now, todayIso, updateTask]
  );

  // Keyboard shortcuts inside To-Do Bar (Alt+Space, Esc, Ctrl+W, Ctrl+Z, Up/Down, Enter, Tab/Shift+Tab)
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing || event.keyCode === 229) return;

      // Local Alt+Space toggle fallback for browser preview
      if (
        event.altKey &&
        !event.ctrlKey &&
        !event.metaKey &&
        (event.code === 'Space' || event.key === ' ')
      ) {
        event.preventDefault();
        toggleExpanded();
        return;
      }

      if (!expanded) return;

      const targetEl = event.target as HTMLElement | null;
      const inInput =
        targetEl?.tagName === 'INPUT' ||
        targetEl?.tagName === 'TEXTAREA' ||
        Boolean(targetEl?.isContentEditable);

      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'w') {
        event.preventDefault();
        collapseBar();
        return;
      }

      if (event.key === 'Escape') {
        if (captureText.length > 0 && targetEl === captureInputRef.current) {
          event.preventDefault();
          setCaptureText('');
          setCaptureNotice(null);
          return;
        }
        if (!pinned) {
          event.preventDefault();
          collapseBar();
        }
        return;
      }

      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'z' && !inInput && undoBanner) {
        event.preventDefault();
        void handleUndoComplete();
        return;
      }

      if (activeTab === 'tasks' && (!inInput || (targetEl === captureInputRef.current && captureText.length === 0))) {
        if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
          if (orderedVisibleTasks.length === 0) return;
          event.preventDefault();
          const idx = orderedVisibleTasks.findIndex((t) => t.id === focusedTaskId);
          const delta = event.key === 'ArrowDown' ? 1 : -1;
          const nextIdx =
            idx === -1
              ? delta > 0
                ? 0
                : orderedVisibleTasks.length - 1
              : (idx + delta + orderedVisibleTasks.length) % orderedVisibleTasks.length;
          setFocusedTaskId(orderedVisibleTasks[nextIdx].id);
        } else if (
          event.key === 'Enter' &&
          !inInput &&
          focusedTaskId !== null &&
          !(
            typeof targetEl?.closest === 'function' &&
            targetEl.closest('button, a, [role="button"], [role="tab"]')
          )
        ) {
          const focused = orderedVisibleTasks.find((t) => t.id === focusedTaskId);
          if (focused) {
            event.preventDefault();
            handleTickTask(focused);
          }
        } else if (event.key === 'Tab' && focusedTaskId !== null) {
          event.preventDefault();
          if (event.shiftKey) {
            unnestTask(focusedTaskId);
          } else {
            const idx = orderedVisibleTasks.findIndex((t) => t.id === focusedTaskId);
            if (idx > 0) {
              const above = orderedVisibleTasks[idx - 1];
              const targetParentId = validParentOf.get(above.id) ?? above.id;
              nestTaskUnder(focusedTaskId, targetParentId);
            }
          }
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    expanded,
    pinned,
    captureText,
    undoBanner,
    activeTab,
    orderedVisibleTasks,
    focusedTaskId,
    validParentOf,
    toggleExpanded,
    collapseBar,
    handleUndoComplete,
    handleTickTask,
    nestTaskUnder,
    unnestTask,
  ]);

  const handleOpenWoozyMail = (): void => {
    // Direct main-window focus IPC (HIGH-03 / UX-004); never fall back to a silent OS notification toast.
    if (typeof window.woozy?.todoBar?.focusMainWindow === 'function') {
      void window.woozy.todoBar.focusMainWindow().catch(() => {});
      return;
    }
    if (typeof window.woozy?.windowControls?.focusMain === 'function') {
      void window.woozy.windowControls.focusMain().catch(() => {});
      return;
    }
    if (typeof window !== 'undefined' && window.opener) {
      window.opener.focus();
    }
  };

  // Summary metrics for Compact Pill
  const todayOpenCount = todayTopLevel.length;
  const doneTodayCount = allTasks.filter((t) => t.status === 'done' && t.section === 'today').length;
  const pillHeadline = todayTopLevel[0]?.title ?? 'All clear';
  const pillHasInProgress = todayTopLevel.some((t) => t.inProgress);
  const pillHasOverdue = todayTopLevel.some(
    (t) => (t.minutesLate ?? 0) > 0 || (t.dueDate !== null && t.dueDate < todayIso)
  );

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const hard = ink.style.hardShadow;
  const hardPad = hard ? Math.max(8, hard.offset + 2) : 4;
  const surfaceShadow = hard
    ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
    : shadowsToCss(ink.floatingShadows);
  const latestFailedToast = visibleToasts.find((t) => t.tone === 'failed') ?? null;
  const activeErrorMessage = inlineError ?? latestFailedToast?.text ?? null;
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'body');

  // -------------------------------------------------------------------------
  // Render: Compact Pill State
  // -------------------------------------------------------------------------
  if (!expanded) {
    return (
      <div
        data-testid="todobar-pill-container"
        style={{
          width: '100%',
          height: '100%',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          paddingTop: 3,
          paddingLeft: 3,
          paddingRight: hard ? hardPad : 3,
          paddingBottom: hard ? hardPad : 3,
          background: 'transparent',
        }}
      >
        <div
          data-testid="todobar-pill"
          role="button"
          tabIndex={0}
          aria-label={`Woozy To-Do Bar: ${pillHeadline}, ${todayOpenCount} active tasks. Click or press Alt+Space to expand.`}
          onClick={expandBar}
          onKeyDown={(e) => {
            if (e.key === 'Enter' || e.key === ' ') {
              e.preventDefault();
              expandBar();
            }
          }}
          onMouseMove={(e) => {
            if (!stepAsideEnabled) return;
            const rect = e.currentTarget.getBoundingClientRect();
            const relX = (e.clientX - rect.left) / Math.max(1, rect.width);
            // Gentle edge-only step-aside nudge so center clicks always expand cleanly
            if (relX < 0.08) setSteppedAsideOffset(12);
            else if (relX > 0.92) setSteppedAsideOffset(-12);
            else setSteppedAsideOffset(0);
          }}
          onMouseLeave={() => setSteppedAsideOffset(0)}
          className="woozy-focusable woozy-crt-scanlines"
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            width: '100%',
            maxWidth: 314,
            height: 40,
            paddingLeft: 12,
            paddingRight: 8,
            borderRadius: ink.style.squareShapes ? 0 : 9999,
            backgroundColor: rgbaToCss(ink.raised),
            border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
            boxShadow: surfaceShadow,
            color: rgbaToCss(ink.primary),
            cursor: 'pointer',
            transform: `translateX(${steppedAsideOffset}px)`,
            transition: 'transform 220ms cubic-bezier(0.22, 1, 0.36, 1)',
            userSelect: 'none',
          }}
        >
          <PillProgressRing
            done={doneTodayCount}
            total={doneTodayCount + todayOpenCount}
            hasInProgress={pillHasInProgress}
          />

          <span
            data-testid="todobar-pill-title"
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: noteSemi.fontFamily,
              fontSize: Math.min(14, noteSemi.fontSizePx),
              fontWeight: 600,
              color: rgbaToCss(todayOpenCount > 0 ? ink.primary : ink.secondary),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {pillHeadline}
          </span>

          {/* Active task count pill */}
          <span
            data-testid="todobar-pill-count"
            className="woozy-tabular-nums woozy-crt-glow"
            title={`${todayOpenCount} active Today task${todayOpenCount === 1 ? '' : 's'}`}
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              minWidth: 20,
              height: 20,
              paddingLeft: 6,
              paddingRight: 6,
              borderRadius: ink.style.squareShapes ? 0 : 9999,
              backgroundColor: pillHasOverdue
                ? rgbaToCss(withAlpha(ink.red, 0.16))
                : rgbaToCss(ink.wash),
              color: pillHasOverdue ? rgbaToCss(ink.red) : rgbaToCss(ink.secondary),
              fontFamily: smallTypo.fontFamily,
              fontSize: 11.5,
              fontWeight: 600,
              flexShrink: 0,
            }}
          >
            {todayOpenCount}
          </span>

          {/* Subtle cursor step-aside toggle */}
          <button
            type="button"
            data-testid="todobar-step-aside-toggle"
            aria-pressed={stepAsideEnabled}
            aria-label={`Cursor step-aside: ${stepAsideEnabled ? 'On' : 'Off'}`}
            title={`Cursor step-aside: ${stepAsideEnabled ? 'On' : 'Off'} — glides out of your way near pill edges`}
            onClick={(e) => {
              e.stopPropagation();
              const next = !stepAsideEnabled;
              setStepAsideEnabled(next);
              writeBoolPref(STEP_ASIDE_KEY, next);
              if (!next) setSteppedAsideOffset(0);
            }}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: 24,
              height: 24,
              padding: 0,
              border: 'none',
              borderRadius: ink.style.squareShapes ? 0 : '9999px',
              backgroundColor: stepAsideEnabled ? rgbaToCss(ink.selection) : 'transparent',
              color: rgbaToCss(stepAsideEnabled ? ink.accentText : ink.secondary),
              cursor: 'pointer',
              flexShrink: 0,
              fontSize: 11,
            }}
          >
            ⇄
          </button>
        </div>
      </div>
    );
  }

  // -------------------------------------------------------------------------
  // Render: Expanded Panel State
  // -------------------------------------------------------------------------
  return (
    <div
      data-testid="todobar-expanded-container"
      style={{
        width: '100%',
        height: '100%',
        paddingTop: 4,
        paddingLeft: 4,
        paddingRight: hardPad,
        paddingBottom: hardPad,
        background: 'transparent',
        display: 'flex',
        flexDirection: 'column',
      }}
    >
      <div
        data-testid="todobar-panel"
        className="woozy-sheet woozy-crt-scanlines"
        style={{
          display: 'flex',
          flexDirection: 'column',
          flex: 1,
          minHeight: 0,
          width: '100%',
          maxWidth: 432,
          margin: '0 auto',
          backgroundColor: ink.sheet.glass
            ? rgbaToCss(ink.sheet.glass)
            : rgbaToCss(ink.paper),
          backdropFilter:
            ink.sheet.glass && !ink.increaseContrast
              ? 'blur(20px) saturate(1.25)'
              : undefined,
          borderRadius: ink.radius.modal,
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: surfaceShadow,
          overflow: 'hidden',
        }}
      >
        {/* Panel top chrome bar: Tasks / Journal tab switcher + Pin / Open Woozy Mail / Close */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.xs,
            paddingLeft: SPACE.m,
            paddingRight: SPACE.s,
            paddingTop: SPACE.s,
            paddingBottom: SPACE.s,
            borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            flexShrink: 0,
          }}
        >
          {/* Tasks / Journal view pills */}
          <div role="tablist" aria-label="To-Do Bar views" style={{ display: 'inline-flex', gap: 4 }}>
            <button
              type="button"
              role="tab"
              aria-selected={activeTab === 'tasks'}
              onClick={() => setActiveTab('tasks')}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 5,
                height: HEIGHT.compact,
                paddingLeft: 10,
                paddingRight: 10,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor:
                  activeTab === 'tasks' ? rgbaToCss(ink.selection) : 'transparent',
                color: rgbaToCss(activeTab === 'tasks' ? ink.primary : ink.secondary),
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                fontWeight: activeTab === 'tasks' ? 600 : 500,
                cursor: 'pointer',
              }}
            >
              <MailIcon icon="checklist" size={ICON_SIZE.inline} weight={500} />
              <span>Tasks</span>
              <span className="woozy-tabular-nums woozy-crt-glow" style={{ opacity: 0.75 }}>
                {todayOpenCount}
              </span>
            </button>

            <button
              type="button"
              role="tab"
              aria-selected={activeTab === 'journal'}
              onClick={() => setActiveTab('journal')}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 5,
                height: HEIGHT.compact,
                paddingLeft: 10,
                paddingRight: 10,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor:
                  activeTab === 'journal' ? rgbaToCss(ink.selection) : 'transparent',
                color: rgbaToCss(activeTab === 'journal' ? ink.primary : ink.secondary),
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                fontWeight: activeTab === 'journal' ? 600 : 500,
                cursor: 'pointer',
              }}
            >
              <MailIcon icon="text.alignleft" size={ICON_SIZE.inline} weight={500} />
              <span>Journal</span>
            </button>
          </div>

          <div style={{ flex: 1 }} />

          <TextButton
            title="Open Woozy Mail"
            tone="accent"
            leaves
            help="Bring the main Woozy Mail window to front"
            onClick={handleOpenWoozyMail}
            style={{ marginRight: SPACE.xs }}
          />

          <button
            type="button"
            data-testid="todobar-pin-toggle"
            aria-pressed={pinned}
            aria-label={pinned ? 'Unpin To-Do Bar' : 'Pin To-Do Bar open'}
            title={pinned ? 'Pinned open (Esc will not collapse)' : 'Pin open'}
            onClick={() => {
              const next = !pinned;
              setPinned(next);
              writeBoolPref(PINNED_KEY, next);
            }}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: HEIGHT.compact,
              height: HEIGHT.compact,
              border: 'none',
              borderRadius: ink.radius.compact,
              backgroundColor: pinned ? rgbaToCss(ink.selection) : 'transparent',
              color: rgbaToCss(pinned ? ink.accentText : ink.secondary),
              cursor: 'pointer',
            }}
          >
            <Pin
              size={14}
              strokeWidth={1.85}
              style={{ transform: pinned ? 'rotate(-18deg)' : undefined, transition: 'transform 120ms ease-out' }}
              aria-hidden="true"
            />
          </button>

          <IconButton
            icon="xmark"
            label="Collapse To-Do Bar"
            help="Collapse to pill, Esc"
            onClick={collapseBar}
          />
        </div>

        {/* Shortcut conflict alert if Alt+Space is claimed on Windows */}
        {todoBarState?.shortcutConflict && (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
              paddingLeft: SPACE.m,
              paddingRight: SPACE.m,
              paddingTop: SPACE.xs + 2,
              paddingBottom: SPACE.xs + 2,
              backgroundColor: rgbaToCss(withAlpha(ink.amber, 0.14)),
              borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              fontFamily: smallTypo.fontFamily,
              fontSize: 11.5,
              color: rgbaToCss(ink.primary),
            }}
          >
            <span style={{ flex: 1 }}>
              {todoBarState.shortcut} is used by another app.
            </span>
            {window.woozy?.todoBar && (
              <TextButton
                title="Use Ctrl+Alt+Space"
                tone="accent"
                onClick={() => {
                  void window.woozy?.todoBar
                    ?.setGlobalShortcut('Control+Alt+Space')
                    .then((s) => setTodoBarState(s));
                }}
              />
            )}
          </div>
        )}

        {/* Inline RPC Error Banner so task/sticky failures never fail silently (UX-041) */}
        {activeErrorMessage && (
          <div
            data-testid="todobar-error-bar"
            role="alert"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
              paddingLeft: SPACE.m,
              paddingRight: SPACE.m,
              paddingTop: SPACE.xs + 2,
              paddingBottom: SPACE.xs + 2,
              backgroundColor: rgbaToCss(withAlpha(ink.red, ink.isDark ? 0.22 : 0.12)),
              borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              fontFamily: smallTypo.fontFamily,
              fontSize: 11.5,
              color: rgbaToCss(ink.red),
              flexShrink: 0,
            }}
          >
            <span style={{ flex: 1, minWidth: 0 }}>{activeErrorMessage}</span>
            <TextButton
              title="Dismiss"
              tone="quiet"
              onClick={() => {
                setInlineError(null);
                if (latestFailedToast) dismissToast(latestFailedToast.id);
              }}
            />
          </div>
        )}

        {/* Main Panel Content */}
        {activeTab === 'journal' ? (
          <div
            style={{
              flex: 1,
              minHeight: 0,
              display: 'flex',
              flexDirection: 'column',
              padding: SPACE.m,
              overflowY: 'auto',
            }}
          >
            <StickyJournalView
              logicalToday={logicalStickyToday}
              onMakeTaskFromLine={handleMakeTaskFromStickyLine}
              keyboardNavActive
              onError={setInlineError}
            />
          </div>
        ) : (
          <>
            {/* Smart Capture Quick-Add Bar at top */}
            <div
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: SPACE.xs + 2,
                padding: SPACE.m,
                borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                flexShrink: 0,
              }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: SPACE.s,
                  paddingLeft: SPACE.m,
                  paddingRight: SPACE.m,
                  minHeight: 40,
                  borderRadius: ink.radius.box,
                  backgroundColor: rgbaToCss(ink.wash),
                  border: `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <MailIcon
                  icon="plus"
                  size={ICON_SIZE.control}
                  weight={600}
                  color={rgbaToCss(ink.accent)}
                />
                <input
                  ref={captureInputRef}
                  data-testid="todobar-capture-input"
                  type="text"
                  aria-label="Add a task"
                  placeholder="Add a task, e.g. essay fri 5pm, gym every mon"
                  value={captureText}
                  onChange={(e) => {
                    setCaptureText(e.target.value);
                    setCaptureNotice(null);
                    if (e.target.value.trim().length === 0) setKeepAsTyped(false);
                  }}
                  onKeyDown={(e) => {
                    if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      if (e.shiftKey) {
                        void handleAppendToSticky();
                      } else if (e.ctrlKey || e.metaKey) {
                        void handleSubmitCapture('today');
                      } else {
                        void handleSubmitCapture(captureDefaultLane);
                      }
                    }
                  }}
                  style={{
                    flex: 1,
                    minWidth: 0,
                    border: 'none',
                    outline: 'none',
                    background: 'transparent',
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(ink.primary),
                  }}
                />
              </div>

              {/* Live parsed chips preview + explicit Add buttons */}
              {captureText.trim().length > 0 && (
                <div
                  data-testid="todobar-capture-preview"
                  style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs + 2 }}
                >
                  {(hasParsedTokens || keepAsTyped) && (
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        flexWrap: 'wrap',
                        gap: 6,
                      }}
                    >
                      {!keepAsTyped ? (
                        <>
                          {parsedCapture.chips.map((chip, idx) => (
                            <span
                              key={`${chip.kind}-${idx}`}
                              data-testid={`capture-chip-${chip.kind}`}
                              style={{
                                display: 'inline-flex',
                                alignItems: 'center',
                                gap: 4,
                                paddingLeft: 7,
                                paddingRight: 7,
                                paddingTop: 2,
                                paddingBottom: 2,
                                borderRadius: ink.radius.compact,
                                backgroundColor:
                                  chip.kind === 'repeat'
                                    ? rgbaToCss(withAlpha(ink.accent, 0.14))
                                    : rgbaToCss(ink.selection),
                                color:
                                  chip.kind === 'repeat'
                                    ? rgbaToCss(ink.accentText)
                                    : rgbaToCss(ink.primary),
                                fontFamily: smallTypo.fontFamily,
                                fontSize: 11.5,
                                fontWeight: 500,
                              }}
                            >
                              {chip.kind === 'repeat' && (
                                <MailIcon icon="repeat" size={10} weight={600} />
                              )}
                              {chip.kind === 'date' && (
                                <MailIcon icon="calendar" size={10} weight={600} />
                              )}
                              <span>{chip.label}</span>
                            </span>
                          ))}
                          <TextButton
                            title="Keep as typed"
                            tone="quiet"
                            onClick={() => setKeepAsTyped(true)}
                          />
                        </>
                      ) : (
                        <>
                          <span
                            style={{
                              fontFamily: smallTypo.fontFamily,
                              fontSize: 11.5,
                              color: rgbaToCss(ink.secondary),
                            }}
                          >
                            No date. Saving as typed.
                          </span>
                          <TextButton
                            title="Use parsed date"
                            tone="accent"
                            onClick={() => setKeepAsTyped(false)}
                          />
                        </>
                      )}
                    </div>
                  )}

                  <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                    {captureDefaultLane === 'today' ? (
                      <>
                        <MailButton
                          title="Add to Today"
                          size="compact"
                          help="Add to Today, Enter"
                          onClick={() => void handleSubmitCapture('today')}
                        />
                        <TextButton
                          title="Add to Later"
                          tone="quiet"
                          onClick={() => void handleSubmitCapture('later')}
                        />
                      </>
                    ) : (
                      <>
                        <MailButton
                          title="Add to Later"
                          size="compact"
                          help="Add to Later, Enter"
                          onClick={() => void handleSubmitCapture('later')}
                        />
                        <TextButton
                          title="Add to Today"
                          tone="accent"
                          help="Force-add to Today, Ctrl+Enter"
                          onClick={() => void handleSubmitCapture('today')}
                        />
                      </>
                    )}
                  </div>
                </div>
              )}

              {captureNotice && (
                <span
                  role="status"
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11.5,
                    color: rgbaToCss(ink.amber),
                  }}
                >
                  {captureNotice}
                </span>
              )}
            </div>

            {/* Scrolling Today & Later lanes + collapsible Sticky drawer with edge shadows */}
            <div
              style={{
                flex: 1,
                minHeight: 0,
                position: 'relative',
                display: 'flex',
                flexDirection: 'column',
                overflow: 'hidden',
              }}
            >
              {scrollEdges.top && (
                <div
                  aria-hidden="true"
                  style={{
                    position: 'absolute',
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 12,
                    background: `linear-gradient(to bottom, ${rgbaToCss(withAlpha(ink.shadow, ink.isDark ? 0.35 : 0.08))}, transparent)`,
                    pointerEvents: 'none',
                    zIndex: 4,
                  }}
                />
              )}
              <div
                ref={tasksScrollRef}
                onScroll={syncScrollEdges}
                style={{
                  flex: 1,
                  minHeight: 0,
                  overflowY: 'auto',
                  scrollPaddingTop: SPACE.m,
                  paddingLeft: SPACE.m,
                  paddingRight: SPACE.m,
                  paddingBottom: SPACE.m,
                  display: 'flex',
                  flexDirection: 'column',
                }}
              >
              {/* Today Lane (drop target to un-nest subtasks; header aligned on shared 22px left axis) */}
              <div
                style={{ paddingLeft: 22 }}
                onDragOver={(e) => {
                  if (draggingId !== null && validParentOf.has(draggingId)) {
                    e.preventDefault();
                  }
                }}
                onDrop={(e) => {
                  if (draggingId !== null && validParentOf.has(draggingId)) {
                    e.preventDefault();
                    unnestTask(draggingId);
                    setDraggingId(null);
                    setDragOverId(null);
                  }
                }}
              >
                <SectionHeader
                  title="Today"
                  count={todayTopLevel.length}
                  style={{ paddingTop: SPACE.m, paddingBottom: SPACE.xs }}
                />
              </div>

              {todayTopLevel.length === 0 ? (
                <span
                  style={{
                    paddingLeft: SPACE.s,
                    paddingTop: SPACE.xs,
                    paddingBottom: SPACE.s,
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Nothing on Today.
                </span>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
                  {todayTopLevel.map((task) => {
                    const subs = childrenByParent.get(task.id) ?? [];
                    return (
                      <React.Fragment key={task.id}>
                        <TodoRow
                          task={task}
                          projects={projects}
                          isSubtask={false}
                          isTodayLane
                          isStruck={struckIds.has(task.id)}
                          isFocused={focusedTaskId === task.id}
                          isDragTarget={dragOverId === task.id && draggingId !== null && draggingId !== task.id}
                          dropBlockedReason={getDropBlockedReason(draggingId, task.id)}
                          now={now}
                          is24Hour={is24Hour}
                          onTick={handleTickTask}
                          onMoveLane={handleMoveLane}
                          onDragStartTask={(id) => setDraggingId(id)}
                          onDragOverTask={(id) => setDragOverId(id)}
                          onDragEndTask={() => {
                            setDraggingId(null);
                            setDragOverId(null);
                          }}
                          onDropOnTask={(targetId) => {
                            if (draggingId !== null) nestTaskUnder(draggingId, targetId);
                            setDraggingId(null);
                            setDragOverId(null);
                          }}
                          onFocusRow={setFocusedTaskId}
                        />
                        {subs.map((sub) => (
                          <TodoRow
                            key={sub.id}
                            task={sub}
                            projects={projects}
                            isSubtask
                            isTodayLane
                            isStruck={struckIds.has(sub.id)}
                            isFocused={focusedTaskId === sub.id}
                            isDragTarget={dragOverId === sub.id && draggingId !== null && draggingId !== sub.id}
                            dropBlockedReason={getDropBlockedReason(draggingId, sub.id)}
                            now={now}
                            is24Hour={is24Hour}
                            onTick={handleTickTask}
                            onMoveLane={handleMoveLane}
                            onUnnest={unnestTask}
                            onDragStartTask={(id) => setDraggingId(id)}
                            onDragOverTask={(id) => setDragOverId(id)}
                            onDragEndTask={() => {
                              setDraggingId(null);
                              setDragOverId(null);
                            }}
                            onDropOnTask={(targetId) => {
                              if (draggingId !== null) nestTaskUnder(draggingId, targetId);
                              setDraggingId(null);
                              setDragOverId(null);
                            }}
                            onFocusRow={setFocusedTaskId}
                          />
                        ))}
                      </React.Fragment>
                    );
                  })}
                </div>
              )}

              {/* Later Lane (collapsible, aligned on shared 22px left axis) */}
              <div
                style={{ paddingLeft: 22 }}
                onDragOver={(e) => {
                  if (draggingId !== null && validParentOf.has(draggingId)) e.preventDefault();
                }}
                onDrop={(e) => {
                  if (draggingId !== null && validParentOf.has(draggingId)) {
                    e.preventDefault();
                    unnestTask(draggingId);
                    setDraggingId(null);
                    setDragOverId(null);
                  }
                }}
              >
                <SectionHeader
                  title="Later"
                  count={laterTopLevel.length}
                  fold={{ open: laterOpen, toggle: () => setLaterOpen((o) => !o) }}
                  style={{ paddingTop: SPACE.l, paddingBottom: SPACE.xs }}
                />
              </div>

              {laterOpen && (
                laterTopLevel.length === 0 ? (
                  <span
                    style={{
                      paddingLeft: SPACE.s,
                      paddingBottom: SPACE.s,
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    Nothing waiting for later.
                  </span>
                ) : (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
                    {laterTopLevel.map((task) => {
                      const subs = childrenByParent.get(task.id) ?? [];
                      return (
                        <React.Fragment key={task.id}>
                          <TodoRow
                            task={task}
                            projects={projects}
                            isSubtask={false}
                            isTodayLane={false}
                            isStruck={struckIds.has(task.id)}
                            isFocused={focusedTaskId === task.id}
                            isDragTarget={dragOverId === task.id && draggingId !== null && draggingId !== task.id}
                            dropBlockedReason={getDropBlockedReason(draggingId, task.id)}
                            now={now}
                            is24Hour={is24Hour}
                            onTick={handleTickTask}
                            onMoveLane={handleMoveLane}
                            onDragStartTask={(id) => setDraggingId(id)}
                            onDragOverTask={(id) => setDragOverId(id)}
                            onDragEndTask={() => {
                              setDraggingId(null);
                              setDragOverId(null);
                            }}
                            onDropOnTask={(targetId) => {
                              if (draggingId !== null) nestTaskUnder(draggingId, targetId);
                              setDraggingId(null);
                              setDragOverId(null);
                            }}
                            onFocusRow={setFocusedTaskId}
                          />
                          {subs.map((sub) => (
                            <TodoRow
                              key={sub.id}
                              task={sub}
                              projects={projects}
                              isSubtask
                              isTodayLane={false}
                              isStruck={struckIds.has(sub.id)}
                              isFocused={focusedTaskId === sub.id}
                              isDragTarget={dragOverId === sub.id && draggingId !== null && draggingId !== sub.id}
                              dropBlockedReason={getDropBlockedReason(draggingId, sub.id)}
                              now={now}
                              is24Hour={is24Hour}
                              onTick={handleTickTask}
                              onMoveLane={handleMoveLane}
                              onUnnest={unnestTask}
                              onDragStartTask={(id) => setDraggingId(id)}
                              onDragOverTask={(id) => setDragOverId(id)}
                              onDragEndTask={() => {
                                setDraggingId(null);
                                setDragOverId(null);
                              }}
                              onDropOnTask={(targetId) => {
                                if (draggingId !== null) nestTaskUnder(draggingId, targetId);
                                setDraggingId(null);
                                setDragOverId(null);
                              }}
                              onFocusRow={setFocusedTaskId}
                            />
                          ))}
                        </React.Fragment>
                      );
                    })}
                  </div>
                )
              )}

              {/* Collapsible Daily Sticky Journal drawer at bottom of Tasks view */}
              <div ref={inlineStickyRef} style={{ paddingTop: SPACE.l, paddingBottom: SPACE.xs }}>
                <div style={{ paddingLeft: 22 }}>
                  <SectionHeader
                    title="Today's note"
                    fold={{
                      open: inlineStickyOpen,
                      toggle: () => setInlineStickyOpen((o) => !o),
                    }}
                    style={{ paddingTop: SPACE.xs, paddingBottom: SPACE.xs }}
                  />
                </div>
                {inlineStickyOpen && (
                  <StickyJournalView
                    logicalToday={logicalStickyToday}
                    onMakeTaskFromLine={handleMakeTaskFromStickyLine}
                    compact
                    keyboardNavActive={false}
                    onError={setInlineError}
                  />
                )}
              </div>
              </div>
              {scrollEdges.bottom && (
                <div
                  aria-hidden="true"
                  style={{
                    position: 'absolute',
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: 12,
                    background: `linear-gradient(to top, ${rgbaToCss(withAlpha(ink.shadow, ink.isDark ? 0.35 : 0.08))}, transparent)`,
                    pointerEvents: 'none',
                    zIndex: 4,
                  }}
                />
              )}
            </div>
          </>
        )}

        {/* Inline Undo Banner after ticking a task */}
        {undoBanner && (
          <div
            data-testid="todobar-undo-banner"
            role="status"
            aria-live="polite"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.m,
              paddingLeft: SPACE.m,
              paddingRight: SPACE.m,
              paddingTop: SPACE.s,
              paddingBottom: SPACE.s,
              backgroundColor: rgbaToCss(ink.raised),
              borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              flexShrink: 0,
            }}
          >
            <Dot color={ink.green} size={7} />
            <span
              style={{
                flex: 1,
                minWidth: 0,
                fontFamily: smallTypo.fontFamily,
                fontSize: 12.5,
                color: rgbaToCss(ink.primary),
                overflow: 'hidden',
                textOverflow: 'ellipsis',
                whiteSpace: 'nowrap',
              }}
            >
              {undoBanner.label}
            </span>
            <TextButton
              title="Undo"
              tone="accent"
              help="Undo completion, Ctrl+Z"
              onClick={() => void handleUndoComplete()}
            />
          </div>
        )}

        {/* Subtle footer hint */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            paddingLeft: SPACE.m,
            paddingRight: SPACE.m,
            paddingTop: 6,
            paddingBottom: 8,
            borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            fontFamily: smallTypo.fontFamily,
            fontSize: 11,
            color: rgbaToCss(ink.secondary),
            flexShrink: 0,
          }}
        >
          <span>Drag task onto another to nest · Tab / Shift+Tab</span>
          <span>{todoBarState?.shortcut ?? 'Alt+Space'}</span>
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Dedicated React Root for todobar.html
// ---------------------------------------------------------------------------

export interface TodoBarAppProps {
  readonly client?: BridgeClient;
  readonly initialExpanded?: boolean;
  /** Set false if already wrapped inside an outer ThemeProvider + AppProvider. */
  readonly withProviders?: boolean;
}

export function TodoBarApp({
  client,
  initialExpanded = false,
  withProviders = true,
}: TodoBarAppProps = {}): React.ReactElement {
  if (!withProviders) {
    return <TodoBarContent initialExpanded={initialExpanded} />;
  }
  return (
    <ThemeProvider persist injectRoot>
      <AppProvider client={client} scope="todobar">
        <TodoBarContent initialExpanded={initialExpanded} />
      </AppProvider>
    </ThemeProvider>
  );
}

export default TodoBarApp;
