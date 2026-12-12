// Dedicated React root for the separate frameless transparent Woozy To-Do Bar floating window (todobar.html):
// 8-tier Compact Pill, Working Card with live elapsed timer, Smart Capture (#project, !priority, Levenshtein duplicate),
// Today / Due Soon / Waiting / Later / Inbox Suggestions lanes, Bridge-backed 1-level Subtasks (with C->B->A redirect),
// Repeating-task Undo with changeId, KeyRouting.swift keyboard engine, Daily Sticky Journal + per-task sticky, and Anchor/Settings controls.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ChevronDown, ChevronRight, GripVertical, Pin, Settings2, StickyNote as StickyIcon } from 'lucide-react';
import type { TodoBarAnchor, TodoBarState } from '../../../electron/ipcTypes';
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
import type { InboxRow, Project, TodoTask } from '../../types/models';
import {
  addLocalDays,
  diffCivilDays,
  formatClock24ToLabel,
  formatIsoDate,
  parseIsoDate,
  parseTaskQuickAdd,
} from '../../utils/dateParser';
import { hintText, routeKey, routeStickyKey } from './keyRouting';
import { formatElapsedDuration, resolvePillContent } from './pillContent';
import { parseSmartCaptureExtended, titlesAreNearDuplicates } from './smartCapture';
import {
  appendingStickyLine,
  looksLikeTask,
  removingStickyLine,
  strippingStickyMarker,
} from './stickyHelpers';

// ---------------------------------------------------------------------------
// Storage Keys & Pure Helpers
// ---------------------------------------------------------------------------

const SUBTASKS_STORAGE_KEY = 'woozy.todobar.subtasks';
const STEP_ASIDE_KEY = 'woozy.todobar.stepAside';
const PINNED_KEY = 'woozy.todobar.pinned';

const ANCHOR_OPTIONS: readonly { readonly id: TodoBarAnchor; readonly label: string }[] = [
  { id: 'top-left', label: 'Top left' },
  { id: 'top-center', label: 'Top center' },
  { id: 'top-right', label: 'Top right' },
  { id: 'bottom-left', label: 'Bottom left' },
  { id: 'bottom-right', label: 'Bottom right' },
];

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

declare global {
  interface Window {
    __woozyTodoBarFlush?: () => Promise<void>;
  }
}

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

function extractChangeId(res: unknown): string | undefined {
  if (!res || typeof res !== 'object') return undefined;
  const r = res as Record<string, unknown>;
  if (typeof r.changeId === 'string' && r.changeId.trim()) return r.changeId;
  if (typeof r.change_id === 'string' && r.change_id.trim()) return r.change_id;
  return undefined;
}

function readTaskParentId(task: TodoTask): number | null {
  const raw = task as unknown as { parentId?: unknown; parent_id?: unknown };
  if (typeof raw.parentId === 'number' && Number.isInteger(raw.parentId) && raw.parentId > 0) {
    return raw.parentId;
  }
  if (typeof raw.parent_id === 'number' && Number.isInteger(raw.parent_id) && raw.parent_id > 0) {
    return raw.parent_id;
  }
  return null;
}

function readTaskCompletedDay(task: TodoTask): string | null {
  const raw = task as unknown as { completedAt?: unknown; completed_at?: unknown };
  const val = typeof raw.completedAt === 'string'
    ? raw.completedAt
    : typeof raw.completed_at === 'string'
      ? raw.completed_at
      : null;
  if (!val) return null;
  return val.slice(0, 10);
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
  tone = 'default',
}: {
  readonly done: number;
  readonly total: number;
  readonly hasInProgress: boolean;
  readonly tone?: 'default' | 'accent' | 'green' | 'amber' | 'red' | 'quiet';
}): React.ReactElement {
  const ink = useInk();
  const size = 20;
  const strokeW = 2;
  const r = (size - strokeW) / 2;
  const circ = 2 * Math.PI * r;
  const fraction = total > 0 ? Math.min(1, Math.max(0, done / total)) : 0;
  const allDone = total > 0 && done >= total;
  const strokeColor =
    tone === 'red'
      ? rgbaToCss(ink.red)
      : tone === 'amber'
        ? rgbaToCss(ink.amber)
        : rgbaToCss(ink.green);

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
            stroke={strokeColor}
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
            backgroundColor: strokeColor,
          }}
        />
      ) : null}
    </span>
  );
}

// ---------------------------------------------------------------------------
// Per-Task Inline Sticky Note Line (T-6)
// ---------------------------------------------------------------------------

function TaskStickyLine({
  taskId,
  placeholder = 'Jot a quick note for this task…',
}: {
  readonly taskId: number;
  readonly placeholder?: string;
}): React.ReactElement {
  const ink = useInk();
  const { loadStickyNote, saveStickyNote } = useApp();
  const [value, setValue] = useState('');
  const [loaded, setLoaded] = useState(false);
  const baseRef = useRef('');
  const dirtyRef = useRef(false);
  const latestRef = useRef('');
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const flush = useCallback(async () => {
    if (timerRef.current) {
      clearTimeout(timerRef.current);
      timerRef.current = null;
    }
    if (!dirtyRef.current) return;
    dirtyRef.current = false;
    try {
      await saveStickyNote(latestRef.current, { taskId, base: baseRef.current });
      baseRef.current = latestRef.current;
    } catch {
      // Non-fatal scratchpad error
    }
  }, [saveStickyNote, taskId]);

  useEffect(() => {
    let cancelled = false;
    void loadStickyNote({ taskId }).then((note) => {
      if (cancelled) return;
      const content = note?.content ?? '';
      setValue(content);
      latestRef.current = content;
      baseRef.current = note?.base ?? content;
      dirtyRef.current = false;
      setLoaded(true);
    });
    return () => {
      cancelled = true;
      void flush();
    };
  }, [taskId, loadStickyNote, flush]);

  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <input
      type="text"
      data-testid={`task-sticky-${taskId}`}
      aria-label={`Sticky note for task ${taskId}`}
      value={value}
      placeholder={loaded ? placeholder : 'Loading note…'}
      onClick={(e) => e.stopPropagation()}
      onChange={(e) => {
        const next = e.target.value;
        setValue(next);
        latestRef.current = next;
        dirtyRef.current = true;
        if (timerRef.current) clearTimeout(timerRef.current);
        timerRef.current = setTimeout(() => void flush(), 550);
      }}
      onBlur={() => void flush()}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === 'Escape') {
          e.stopPropagation();
          e.currentTarget.blur();
        }
      }}
      style={{
        width: '100%',
        padding: '3px 8px',
        border: 'none',
        outline: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.12 : 0.08)),
        fontFamily: smallTypo.fontFamily,
        fontSize: 11.5,
        color: rgbaToCss(ink.primary),
      }}
    />
  );
}

// ---------------------------------------------------------------------------
// Daily Sticky Journal View (Live Sync + Saved Days + Verbatim + Promote Removal — T-6)
// ---------------------------------------------------------------------------

interface StickyJournalProps {
  readonly logicalToday: string;
  readonly onMakeTaskFromLine: (line: string) => Promise<void>;
  readonly onReturnToCapture?: () => void;
  readonly registerFlush?: (fn: () => Promise<void>) => () => void;
  readonly compact?: boolean;
  readonly keyboardNavActive?: boolean;
  readonly onError?: (msg: string) => void;
}

function StickyJournalView({
  logicalToday,
  onMakeTaskFromLine,
  onReturnToCapture,
  registerFlush,
  compact = false,
  keyboardNavActive = true,
  onError,
}: StickyJournalProps): React.ReactElement {
  const ink = useInk();
  const { bridge, stickyNote, loadStickyNote, saveStickyNote } = useApp();

  const [shownDate, setShownDate] = useState<string>(logicalToday);
  const [text, setText] = useState<string>('');
  const [loadedDate, setLoadedDate] = useState<string | null>(null);
  const [saveState, setSaveState] = useState<'idle' | 'saving' | 'saved'>('idle');
  const [activeLineInfo, setActiveLineInfo] = useState<{
    stripped: string;
    lineIndex: number;
  } | null>(null);
  const [savedDays, setSavedDays] = useState<string[]>([]);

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

  // T-6: Fetch saved sticky note dates via `tasks.sticky.days` (graceful empty fallback in demo mode)
  useEffect(() => {
    let cancelled = false;
    void bridge
      .rpc<{ days?: string[] }>('tasks.sticky.days')
      .then((res) => {
        if (!cancelled && Array.isArray(res?.days)) {
          const sorted = [...res.days].filter((d) => typeof d === 'string').sort();
          setSavedDays(sorted);
        }
      })
      .catch(() => {
        // Demo adapter — fall back to calendar day stepping
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, logicalToday]);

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
    if (!registerFlush) return undefined;
    return registerFlush(flushSave);
  }, [registerFlush, flushSave]);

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

  // T-6: Subscribe to live `useApp().stickyNote` updates (e.g. Shift+Enter capture or Main Window edit)
  useEffect(() => {
    if (!stickyNote || dirtyRef.current) return;
    if (stickyNote.date === shownDate && stickyNote.content !== latestTextRef.current) {
      setText(stickyNote.content);
      latestTextRef.current = stickyNote.content;
      latestBaseRef.current = stickyNote.base ?? stickyNote.content;
    }
  }, [stickyNote, shownDate]);

  // T-6: Subscribe directly to bridge push `tasks.stickyUpdated`
  useEffect(() => {
    const unsub = bridge.on('tasks.stickyUpdated', (payload: unknown) => {
      const p = payload as { date?: string; content?: string } | null;
      if (!p || dirtyRef.current) return;
      if (p.date && p.date !== shownDateRef.current) return;
      if (typeof p.content === 'string') {
        setText(p.content);
        latestTextRef.current = p.content;
        latestBaseRef.current = p.content;
      } else {
        void loadStickyNote({ date: shownDateRef.current }).then((note) => {
          if (!dirtyRef.current && note) {
            setText(note.content);
            latestTextRef.current = note.content;
            latestBaseRef.current = note.base ?? note.content;
          }
        });
      }
    });
    return unsub;
  }, [bridge, loadStickyNote]);

  // Flush dirty journal edits on unmount / collapse / tab switch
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
      // Step across saved days when available from Bridge; otherwise step +/-1 calendar day
      const pastSaved = savedDays.filter((d) => d < logicalToday);
      if (pastSaved.length > 0) {
        const ordered = [...pastSaved, logicalToday];
        if (delta === -1) {
          const earlier = [...ordered].reverse().find((d) => d < shownDate);
          if (earlier) {
            setShownDate(earlier);
            return;
          }
        } else {
          const later = ordered.find((d) => d > shownDate);
          if (later && later <= logicalToday) {
            setShownDate(later);
            return;
          }
        }
      }
      const base = parseIsoDate(shownDate) ?? new Date();
      const next = formatIsoDate(addLocalDays(base, delta));
      if (next > logicalToday) return;
      setShownDate(next);
    },
    [flushSave, logicalToday, savedDays, shownDate]
  );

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
      setActiveLineInfo(null);
      return;
    }
    const pos = el.selectionStart ?? 0;
    const before = el.value.slice(0, pos);
    const lineIndex = before.split('\n').length - 1;
    const lineStart = before.lastIndexOf('\n') + 1;
    const nextBreak = el.value.indexOf('\n', pos);
    const lineEnd = nextBreak === -1 ? el.value.length : nextBreak;
    const rawLine = el.value.slice(lineStart, lineEnd);
    // T-6: Gate "Make task" strictly via StickyLines.looksLikeTask
    if (!looksLikeTask(rawLine)) {
      setActiveLineInfo(null);
      return;
    }
    const stripped = strippingStickyMarker(rawLine);
    setActiveLineInfo(stripped ? { stripped, lineIndex } : null);
  };

  // T-6: Promote active sticky line to task AND remove promoted line from sticky note!
  const handlePromoteActiveLine = useCallback(async () => {
    if (!activeLineInfo || !isToday) return;
    const { stripped, lineIndex } = activeLineInfo;
    await onMakeTaskFromLine(stripped);
    const nextContent = removingStickyLine(latestTextRef.current, {
      lineIndex,
      strippedText: stripped,
    });
    setText(nextContent);
    latestTextRef.current = nextContent;
    dirtyRef.current = true;
    setActiveLineInfo(null);
    await flushSave();
  }, [activeLineInfo, isToday, onMakeTaskFromLine, flushSave]);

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
            ? 'Jot down quick thoughts for today… (Ctrl+Enter promotes a line to a task)'
            : 'No note recorded for this day.'
        }
        onChange={(e) => handleChange(e.target.value)}
        onBlur={() => void flushSave()}
        onKeyUp={updateCursorLine}
        onClick={updateCursorLine}
        onKeyDown={(e) => {
          const action = routeStickyKey(e, {
            isToday,
            canPromote: Boolean(activeLineInfo),
          });
          if (action.kind === 'returnToCapture') {
            e.preventDefault();
            e.stopPropagation();
            void flushSave();
            e.currentTarget.blur();
            onReturnToCapture?.();
          } else if (action.kind === 'promoteLine') {
            e.preventDefault();
            void handlePromoteActiveLine();
          } else if (action.kind === 'stepDay') {
            e.preventDefault();
            void stepDay(action.delta);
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

      {/* Explicit Make Task promotion bar on today's note (gated on looksLikeTask & removes promoted line) */}
      {isToday && activeLineInfo && (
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
            Line: {activeLineInfo.stripped}
          </span>
          <TextButton
            title="Make task"
            tone="accent"
            help="Create a task and move this line off the sticky, Ctrl+Enter"
            onClick={() => void handlePromoteActiveLine()}
          />
        </div>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Task Row with Tick, Repeat Badge, Subtask Count/Collapse, Start/Pause, Per-task Sticky & DnD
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
  readonly dropTargetLabel?: string;
  readonly subtaskStats?: { readonly done: number; readonly total: number; readonly collapsed: boolean } | null;
  readonly stickyExpanded?: boolean;
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly onTick: (task: TodoTask) => void;
  readonly onStartWorking?: (task: TodoTask) => void;
  readonly onToggleSubtasksCollapsed?: (taskId: number) => void;
  readonly onToggleTaskSticky?: (taskId: number) => void;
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
  dropTargetLabel = 'Make subtask',
  subtaskStats = null,
  stickyExpanded = false,
  now,
  is24Hour,
  onTick,
  onStartWorking,
  onToggleSubtasksCollapsed,
  onToggleTaskSticky,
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
    <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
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

        {/* Task title + repeat-rule badge + subtask count badge */}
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

          {/* T-4: Repeat-rule badge */}
          {task.recurring && (
            <span
              data-testid={`todobar-repeat-${task.id}`}
              title={`Repeats ${task.recurring}`}
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 3,
                padding: '1px 5px',
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(withAlpha(ink.accent, 0.12)),
                color: rgbaToCss(ink.accentText),
                fontFamily: smallTypo.fontFamily,
                fontSize: 10.5,
                fontWeight: 500,
                flexShrink: 0,
                whiteSpace: 'nowrap',
              }}
            >
              <MailIcon icon="repeat" size={9} weight={600} />
              <span>{task.recurring}</span>
            </span>
          )}

          {/* T-2: Subtask count ("done/total") & collapse toggle */}
          {subtaskStats && subtaskStats.total > 0 && onToggleSubtasksCollapsed && (
            <button
              type="button"
              data-testid={`todobar-subtask-badge-${task.id}`}
              aria-expanded={!subtaskStats.collapsed}
              aria-label={`${subtaskStats.done} of ${subtaskStats.total} subtasks done`}
              onClick={(e) => {
                e.stopPropagation();
                onToggleSubtasksCollapsed(task.id);
              }}
              className="woozy-focusable woozy-tabular-nums"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 2,
                padding: '1px 5px',
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
                color: rgbaToCss(ink.secondary),
                fontFamily: smallTypo.fontFamily,
                fontSize: 10.5,
                fontWeight: 600,
                cursor: 'pointer',
                flexShrink: 0,
              }}
            >
              {subtaskStats.collapsed ? (
                <ChevronRight size={10} strokeWidth={2.2} />
              ) : (
                <ChevronDown size={10} strokeWidth={2.2} />
              )}
              <span>
                {subtaskStats.done}/{subtaskStats.total}
              </span>
            </button>
          )}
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
            {dropBlockedReason ?? dropTargetLabel}
          </span>
        )}

        {/* Hover quick actions or trailing project dot + due chip */}
        {!isDragTarget && hovering && !isStruck ? (
          <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.xs, flexShrink: 0 }}>
            {isTodayLane && !task.inProgress && onStartWorking && (
              <TextButton
                title="Start"
                tone="accent"
                help="Start working on this task now"
                onClick={(e) => {
                  e.stopPropagation();
                  onStartWorking(task);
                }}
              />
            )}
            {onToggleTaskSticky && (
              <button
                type="button"
                aria-label={`Toggle note for ${task.title}`}
                title="Task sticky note"
                onClick={(e) => {
                  e.stopPropagation();
                  onToggleTaskSticky(task.id);
                }}
                className="woozy-focusable"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  width: 22,
                  height: 22,
                  border: 'none',
                  borderRadius: ink.radius.compact,
                  backgroundColor: stickyExpanded ? rgbaToCss(ink.selection) : 'transparent',
                  color: rgbaToCss(stickyExpanded ? ink.accentText : ink.secondary),
                  cursor: 'pointer',
                }}
              >
                <StickyIcon size={12} strokeWidth={2} />
              </button>
            )}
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

      {/* Expandable per-task sticky note line (T-6) */}
      {stickyExpanded && (
        <div style={{ paddingLeft: isSubtask ? 52 : 34, paddingRight: SPACE.s }}>
          <TaskStickyLine taskId={task.id} />
        </div>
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
  readonly changeIds: string[];
  readonly customRevert?: () => Promise<void>;
}

export interface TodoBarContentProps {
  readonly initialExpanded?: boolean;
}

export function TodoBarContent({
  initialExpanded = false,
}: TodoBarContentProps): React.ReactElement {
  const ink = useInk();
  let reduceMotion = false;
  try {
    reduceMotion = useTheme().reduceMotion;
  } catch {
    reduceMotion = false;
  }
  useCrossWindowThemeSync();

  const {
    bridge,
    todayTasks,
    allTasks,
    projects,
    projectDetails,
    calendarEvents,
    mailRows,
    preferences,
    visibleToasts,
    dismissToast,
    addTask,
    updateTask,
    completeTask,
    uncompleteTask,
    undoTaskChange,
    refreshTasksAndProjects,
    loadStickyNote,
    saveStickyNote,
  } = useApp();

  const [expanded, setExpanded] = useState<boolean>(initialExpanded);
  const [todoBarState, setTodoBarState] = useState<TodoBarState | null>(null);
  const [activeTab, setActiveTab] = useState<'tasks' | 'journal'>('tasks');
  const [inlineStickyOpen, setInlineStickyOpen] = useState<boolean>(false);
  const [settingsPopoverOpen, setSettingsPopoverOpen] = useState<boolean>(false);
  const inlineStickyRef = useRef<HTMLDivElement | null>(null);
  const tasksScrollRef = useRef<HTMLDivElement | null>(null);
  const [scrollEdges, setScrollEdges] = useState<{ top: boolean; bottom: boolean }>({
    top: false,
    bottom: false,
  });
  const [laterOpen, setLaterOpen] = useState<boolean>(true);
  const [dueSoonOpen, setDueSoonOpen] = useState<boolean>(true);
  const [waitingOpen, setWaitingOpen] = useState<boolean>(false);
  const [suggestionsOpen, setSuggestionsOpen] = useState<boolean>(true);
  const [dismissedSuggestions, setDismissedSuggestions] = useState<Set<string>>(() => new Set());
  const [collapsedParents, setCollapsedParents] = useState<Set<number>>(() => new Set());
  const [openTaskStickies, setOpenTaskStickies] = useState<Set<number>>(() => new Set());
  const [pinned, setPinned] = useState<boolean>(() => readBoolPref(PINNED_KEY, false));
  const [stepAsideEnabled, setStepAsideEnabled] = useState<boolean>(() =>
    readBoolPref(STEP_ASIDE_KEY, true)
  );
  const [inlineError, setInlineError] = useState<string | null>(null);

  // Smart Capture state
  const [captureText, setCaptureText] = useState<string>('');
  const [keepAsTyped, setKeepAsTyped] = useState<boolean>(false);
  const [captureNotice, setCaptureNotice] = useState<string | null>(null);
  const [duplicateMatch, setDuplicateMatch] = useState<TodoTask | null>(null);
  const captureInputRef = useRef<HTMLInputElement | null>(null);

  // Instant strike-through, session completion counter, working timer & inline Undo banner
  const [struckIds, setStruckIds] = useState<Set<number>>(() => new Set());
  const [sessionCompletedIds, setSessionCompletedIds] = useState<Set<number>>(() => new Set());
  const [workingStartedAtMs, setWorkingStartedAtMs] = useState<number | null>(null);
  const [undoBanner, setUndoBanner] = useState<UndoBannerState | null>(null);
  const undoTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  // Subtasks local fallback map (used when Bridge doesn't support `tasks.nest` in demo mode)
  const [localParentMap, setLocalParentMap] = useState<Record<string, number>>(() =>
    readJsonMap<number>(SUBTASKS_STORAGE_KEY)
  );
  // Session-only optimistic lane map (T-1: NEVER writes dueDate and NEVER persists stale localStorage overrides!)
  const [sessionLaneMap, setSessionLaneMap] = useState<Record<number, 'today' | 'later'>>({});

  // Flush registry for before-quit sticky flush (W-6 / T-6)
  const flushCallbacksRef = useRef<Set<() => Promise<void>>>(new Set());
  const registerFlush = useCallback((fn: () => Promise<void>) => {
    flushCallbacksRef.current.add(fn);
    return () => {
      flushCallbacksRef.current.delete(fn);
    };
  }, []);

  useEffect(() => {
    const runAllFlushes = async (): Promise<void> => {
      await Promise.all(
        Array.from(flushCallbacksRef.current).map((fn) => fn().catch(() => {}))
      );
    };
    window.__woozyTodoBarFlush = runAllFlushes;
    const onBeforeUnload = (): void => {
      void runAllFlushes();
    };
    window.addEventListener('beforeunload', onBeforeUnload);
    window.addEventListener('pagehide', onBeforeUnload);
    return () => {
      window.removeEventListener('beforeunload', onBeforeUnload);
      window.removeEventListener('pagehide', onBeforeUnload);
      if (window.__woozyTodoBarFlush === runAllFlushes) {
        delete window.__woozyTodoBarFlush;
      }
    };
  }, []);

  // Drag & keyboard cursor state
  const [draggingId, setDraggingId] = useState<number | null>(null);
  const [dragOverId, setDragOverId] = useState<number | null>(null);
  const [focusedTaskId, setFocusedTaskId] = useState<number | null>(null);

  // Live clock tick (15s so Working elapsed timer, live events & overdue chips stay accurate)
  const [now, setNow] = useState<Date>(() => new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 15_000);
    return () => clearInterval(id);
  }, []);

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
        target.scrollIntoView({ behavior: reduceMotion ? 'auto' : 'smooth', block: 'end' });
      }
      if (tasksScrollRef.current) {
        tasksScrollRef.current.scrollTop = tasksScrollRef.current.scrollHeight;
      }
      syncScrollEdges();
    });
    return () => cancelAnimationFrame(raf);
  }, [inlineStickyOpen, reduceMotion, syncScrollEdges]);

  useEffect(() => {
    const raf = requestAnimationFrame(syncScrollEdges);
    return () => cancelAnimationFrame(raf);
  }, [activeTab, laterOpen, dueSoonOpen, inlineStickyOpen, allTasks.length, syncScrollEdges]);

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
    setExpanded(true);
    if (window.woozy?.todoBar) {
      void window.woozy.todoBar.expand().catch(() => {});
    }
    requestAnimationFrame(() => captureInputRef.current?.focus());
  }, []);

  const collapseBar = useCallback(() => {
    setExpanded(false);
    setSettingsPopoverOpen(false);
    setCaptureNotice(null);
    setDuplicateMatch(null);
    setFocusedTaskId(null);
    if (window.woozy?.todoBar) {
      void window.woozy.todoBar.collapse().catch(() => {});
    }
  }, []);

  const toggleExpanded = useCallback(() => {
    if (expanded) collapseBar();
    else expandBar();
  }, [expanded, collapseBar, expandBar]);

  // All tasks merged cleanly (both open and done, for accurate subtask done/total & doneTodayCount)
  const allMergedTasks = useMemo(() => {
    const byId = new Map<number, TodoTask>();
    for (const t of allTasks) byId.set(t.id, t);
    for (const t of todayTasks) byId.set(t.id, t);
    return Array.from(byId.values());
  }, [allTasks, todayTasks]);

  const openTasks = useMemo(
    () => allMergedTasks.filter((t) => t.status !== 'done' && t.status !== 'skipped'),
    [allMergedTasks]
  );

  const openTaskById = useMemo(() => {
    const m = new Map<number, TodoTask>();
    for (const t of openTasks) m.set(t.id, t);
    return m;
  }, [openTasks]);

  // Track start time for the active working (`in_progress`) task (T-7)
  const activeWorkingTask = useMemo(
    () => openTasks.find((t) => t.inProgress) ?? null,
    [openTasks]
  );
  useEffect(() => {
    if (activeWorkingTask) {
      setWorkingStartedAtMs((prev) => prev ?? Date.now());
    } else {
      setWorkingStartedAtMs(null);
    }
  }, [activeWorkingTask?.id]);

  // T-2: Clean 1-level subtask lookup merging Bridge `task.parentId` with local demo fallback
  const { childrenByParent, subtaskStatsByParent, validParentOf } = useMemo(() => {
    const rawParent = new Map<number, number>();
    for (const task of allMergedTasks) {
      const bridgePid = readTaskParentId(task);
      const pid = bridgePid ?? localParentMap[String(task.id)];
      if (typeof pid === 'number' && pid !== task.id) {
        rawParent.set(task.id, pid);
      }
    }

    const openChildren = new Map<number, TodoTask[]>();
    const stats = new Map<number, { done: number; total: number }>();
    const parentOf = new Map<number, number>();

    for (const task of allMergedTasks) {
      const pid = rawParent.get(task.id);
      if (pid === undefined) continue;
      if (!openTaskById.has(pid)) continue;
      if (rawParent.has(pid)) continue; // Enforce strict 1-level depth

      const st = stats.get(pid) ?? { done: 0, total: 0 };
      st.total += 1;
      if (task.status === 'done' || task.status === 'skipped') {
        st.done += 1;
      } else {
        parentOf.set(task.id, pid);
        const list = openChildren.get(pid) ?? [];
        list.push(task);
        openChildren.set(pid, list);
      }
      stats.set(pid, st);
    }

    return {
      childrenByParent: openChildren,
      subtaskStatsByParent: stats,
      validParentOf: parentOf,
    };
  }, [allMergedTasks, openTaskById, localParentMap]);

  const todayIso = useMemo(() => formatIsoDate(now), [now]);
  const dueSoonCutoffIso = useMemo(() => formatIsoDate(addLocalDays(now, 7)), [now]);
  const logicalStickyToday = useMemo(() => getLogicalStickyDay(now), [now]);
  const is24Hour = preferences.clock === 'twentyFourHour';

  // T-10: Identify project steps currently blocked on unfinished prerequisites ("Waiting" lane)
  const waitingTaskIds = useMemo(() => {
    const blocked = new Set<number>();
    for (const detail of Object.values(projectDetails)) {
      const doneSet = new Set(
        detail.steps
          .filter((s) => s.status === 'done' || s.status === 'skipped')
          .map((s) => s.id)
      );
      for (const ext of detail.external) {
        if (ext.status === 'done' || ext.status === 'skipped') doneSet.add(ext.id);
      }
      for (const step of detail.steps) {
        if (
          step.status !== 'done' &&
          step.status !== 'skipped' &&
          step.after.length > 0 &&
          step.after.some((depId) => !doneSet.has(depId))
        ) {
          blocked.add(step.id);
        }
      }
    }
    return blocked;
  }, [projectDetails]);

  // Partition top-level tasks into Today, Due Soon (1..7d), Waiting, and Later lanes
  const { todayTopLevel, dueSoonTopLevel, waitingTopLevel, laterTopLevel } = useMemo(() => {
    const todayList: TodoTask[] = [];
    const dueSoonList: TodoTask[] = [];
    const waitingList: TodoTask[] = [];
    const laterList: TodoTask[] = [];

    for (const task of openTasks) {
      if (validParentOf.has(task.id)) continue; // Subtasks render beneath their parent
      const sessionLane = sessionLaneMap[task.id];
      const isDueTodayOrLate = task.dueDate !== null && task.dueDate <= todayIso;
      const inToday =
        sessionLane === 'today'
          ? true
          : sessionLane === 'later'
            ? false
            : task.section === 'today' || task.inProgress || isDueTodayOrLate;

      if (inToday) {
        todayList.push(task);
      } else if (waitingTaskIds.has(task.id) && !task.inProgress) {
        waitingList.push(task);
      } else if (
        sessionLane !== 'later' &&
        task.dueDate !== null &&
        task.dueDate > todayIso &&
        task.dueDate <= dueSoonCutoffIso
      ) {
        dueSoonList.push(task);
      } else {
        laterList.push(task);
      }
    }

    todayList.sort((a, b) => {
      if (a.inProgress !== b.inProgress) return a.inProgress ? -1 : 1;
      const aLate = (a.dueDate && a.dueDate < todayIso) || (a.minutesLate ?? 0) > 0;
      const bLate = (b.dueDate && b.dueDate < todayIso) || (b.minutesLate ?? 0) > 0;
      if (aLate !== bLate) return aLate ? -1 : 1;
      if (a.dueDate && b.dueDate && a.dueDate !== b.dueDate) return a.dueDate.localeCompare(b.dueDate);
      if (Boolean(a.dueDate) !== Boolean(b.dueDate)) return a.dueDate ? -1 : 1;
      return a.id - b.id;
    });

    const sortByDue = (a: TodoTask, b: TodoTask) => {
      if (a.dueDate && b.dueDate && a.dueDate !== b.dueDate) return a.dueDate.localeCompare(b.dueDate);
      if (Boolean(a.dueDate) !== Boolean(b.dueDate)) return a.dueDate ? -1 : 1;
      return a.id - b.id;
    };
    dueSoonList.sort(sortByDue);
    laterList.sort(sortByDue);
    waitingList.sort(sortByDue);

    return {
      todayTopLevel: todayList,
      dueSoonTopLevel: dueSoonList,
      waitingTopLevel: waitingList,
      laterTopLevel: laterList,
    };
  }, [openTasks, validParentOf, sessionLaneMap, todayIso, dueSoonCutoffIso, waitingTaskIds]);

  // T-10: Inbox Suggestions (emails with detected brief.task not yet linked — explicit Add only!)
  const inboxSuggestions = useMemo(() => {
    return mailRows
      .filter(
        (r) =>
          !r.isHandled &&
          r.brief?.task !== null &&
          r.brief?.task !== undefined &&
          r.link === null &&
          !dismissedSuggestions.has(r.id)
      )
      .slice(0, 3);
  }, [mailRows, dismissedSuggestions]);

  // Flat ordered visible tasks + lane lookup for KeyRouting
  const { orderedVisibleTasks, taskLaneMap } = useMemo(() => {
    const list: TodoTask[] = [];
    const laneMap = new Map<number, 'today' | 'later'>();
    const pushParentAndSubs = (parent: TodoTask, lane: 'today' | 'later') => {
      list.push(parent);
      laneMap.set(parent.id, lane);
      if (!collapsedParents.has(parent.id)) {
        const subs = childrenByParent.get(parent.id) ?? [];
        for (const sub of subs) {
          list.push(sub);
          laneMap.set(sub.id, lane);
        }
      }
    };
    for (const t of todayTopLevel) pushParentAndSubs(t, 'today');
    if (dueSoonOpen) {
      for (const t of dueSoonTopLevel) pushParentAndSubs(t, 'later');
    }
    if (laterOpen) {
      for (const t of laterTopLevel) pushParentAndSubs(t, 'later');
    }
    return { orderedVisibleTasks: list, taskLaneMap: laneMap };
  }, [todayTopLevel, dueSoonTopLevel, laterTopLevel, dueSoonOpen, laterOpen, collapsedParents, childrenByParent]);

  // T-9: Live Smart Capture extended parser (#project, !priority, date/time/repeat/duration)
  const parsedCapture = useMemo(
    () => parseSmartCaptureExtended(captureText, projects, now, is24Hour),
    [captureText, projects, now, is24Hour]
  );

  const hasParsedTokens =
    !keepAsTyped &&
    (parsedCapture.dueDate !== null ||
      parsedCapture.dueTime !== null ||
      parsedCapture.recurring !== null ||
      parsedCapture.estimatedMinutes !== null ||
      parsedCapture.projectId !== null ||
      parsedCapture.priority !== null);

  const captureDefaultLane: 'today' | 'later' =
    !keepAsTyped && parsedCapture.dueDate !== null && parsedCapture.dueDate > todayIso
      ? 'later'
      : 'today';

  const showTimedUndoBanner = useCallback((banner: UndoBannerState) => {
    if (undoTimerRef.current !== null) clearTimeout(undoTimerRef.current);
    setUndoBanner(banner);
    undoTimerRef.current = setTimeout(() => {
      setUndoBanner(null);
    }, 7000);
  }, []);

  const handleSubmitCapture = useCallback(
    async (targetLane: 'today' | 'later') => {
      const raw = captureText.trim();
      if (!raw) return;

      const title = keepAsTyped ? raw : parsedCapture.title || raw;
      // T-9: Levenshtein near-duplicate detection
      const duplicate = openTasks.find((t) => titlesAreNearDuplicates(t.title, title));
      if (duplicate) {
        setDuplicateMatch(duplicate);
        setCaptureNotice(`Already on your list: "${duplicate.title}"`);
        return;
      }

      setCaptureNotice(null);
      setDuplicateMatch(null);
      const created = await addTask({
        title,
        dueDate: keepAsTyped ? null : parsedCapture.dueDate,
        dueTime: keepAsTyped ? null : parsedCapture.dueTime,
        recurring: keepAsTyped ? null : parsedCapture.recurring,
        estimatedMinutes: keepAsTyped ? null : parsedCapture.estimatedMinutes,
        projectId: keepAsTyped ? null : parsedCapture.projectId,
        priority: keepAsTyped ? undefined : parsedCapture.priority ?? undefined,
        section: targetLane === 'today' ? 'today' : 'this_week',
      });

      if (created) {
        setSessionLaneMap((prev) => ({ ...prev, [created.id]: targetLane }));
      }
      setCaptureText('');
      setKeepAsTyped(false);
    },
    [captureText, keepAsTyped, parsedCapture, openTasks, addTask]
  );

  // T-6: Append verbatim (no "- " prefix!) via StickyLines.appending
  const handleAppendToSticky = useCallback(async () => {
    const line = captureText.trim();
    if (!line) return;
    try {
      const current = await loadStickyNote({ date: logicalStickyToday });
      const nextContent = appendingStickyLine(current?.content ?? '', line);
      await saveStickyNote(nextContent, {
        date: logicalStickyToday,
        base: current?.base ?? current?.content ?? '',
      });
      setCaptureText('');
      setKeepAsTyped(false);
      setDuplicateMatch(null);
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

  const handleAddInboxSuggestion = useCallback(
    async (row: InboxRow) => {
      const suggestion = row.brief?.task;
      if (!suggestion) return;
      const matchedProject = suggestion.project
        ? projects.find(
            (p) => p.name.toLowerCase() === suggestion.project!.trim().toLowerCase()
          )
        : undefined;
      const created = await addTask({
        title: suggestion.title,
        projectId: matchedProject?.id ?? null,
        priority: suggestion.priority,
        section: 'today',
      });
      if (created) {
        setDismissedSuggestions((prev) => new Set(prev).add(row.id));
        setCaptureNotice(`Added from mail: "${suggestion.title}"`);
        setTimeout(() => setCaptureNotice(null), 2200);
      }
    },
    [addTask, projects]
  );

  // T-2 & T-4: Instant strike-through completion capturing `changeId` for repeating-task & atomic subtask Undo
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
      setSessionCompletedIds((prev) => {
        const next = new Set(prev);
        for (const id of idsToComplete) next.add(id);
        return next;
      });

      const label =
        openSubs.length > 0
          ? `Done: ${task.title} (+${openSubs.length} subtask${openSubs.length === 1 ? '' : 's'})`
          : `Done: ${task.title}`;

      const bannerObj: UndoBannerState = { label, completedIds: idsToComplete, changeIds: [] };
      showTimedUndoBanner(bannerObj);

      void (async () => {
        const collectedChangeIds: string[] = [];
        let atomicHandled = false;
        if (openSubs.length > 0) {
          try {
            const res = await bridge.rpc<unknown>('tasks.complete', {
              taskId: task.id,
              includeSubtasks: true,
            });
            const cid = extractChangeId(res);
            if (cid) collectedChangeIds.push(cid);
            atomicHandled = true;
          } catch {
            // Fall back to completing parent + subtasks individually
          }
        }
        if (!atomicHandled) {
          for (const id of idsToComplete) {
            try {
              const res = await bridge.tasks.complete(id);
              const cid = extractChangeId(res);
              if (cid) collectedChangeIds.push(cid);
            } catch {
              await completeTask(id);
            }
          }
        }
        await refreshTasksAndProjects();
        if (collectedChangeIds.length > 0) {
          setUndoBanner((cur) =>
            cur && cur.completedIds === idsToComplete
              ? { ...cur, changeIds: collectedChangeIds }
              : cur
          );
        }
        setStruckIds((prev) => {
          const next = new Set(prev);
          for (const id of idsToComplete) next.delete(id);
          return next;
        });
      })();
    },
    [bridge, childrenByParent, completeTask, refreshTasksAndProjects, showTimedUndoBanner, struckIds]
  );

  // T-4: Undo completion using `tasks.undo(changeId)` (reverses repeating next-occurrence spawn too!)
  const handleUndoAction = useCallback(async () => {
    if (!undoBanner) return;
    if (undoTimerRef.current !== null) {
      clearTimeout(undoTimerRef.current);
      undoTimerRef.current = null;
    }
    const { completedIds, changeIds, customRevert } = undoBanner;
    setUndoBanner(null);

    if (customRevert) {
      await customRevert();
      return;
    }

    setSessionCompletedIds((prev) => {
      const next = new Set(prev);
      for (const id of completedIds) next.delete(id);
      return next;
    });

    if (changeIds.length > 0) {
      for (const cid of [...changeIds].reverse()) {
        await undoTaskChange(cid);
      }
      await refreshTasksAndProjects();
      return;
    }

    for (const id of completedIds) {
      await uncompleteTask(id);
    }
  }, [undoBanner, undoTaskChange, refreshTasksAndProjects, uncompleteTask]);

  useEffect(() => {
    return () => {
      if (undoTimerRef.current !== null) clearTimeout(undoTimerRef.current);
    };
  }, []);

  // T-2: Strict 1-level subtask nesting validation — C dragged onto subtask B redirects cleanly to B's parent A!
  const getDropBlockedReason = useCallback(
    (sourceId: number | null, targetId: number): string | null => {
      if (sourceId === null || sourceId === targetId) return 'Same task';
      if ((childrenByParent.get(sourceId)?.length ?? 0) > 0) {
        return '1 level max (already has subtasks)';
      }
      const effectiveParentId = validParentOf.get(targetId) ?? targetId;
      if (effectiveParentId === sourceId) return 'Same task';
      return null;
    },
    [childrenByParent, validParentOf]
  );

  const nestTaskUnder = useCallback(
    (childId: number, targetId: number) => {
      const reason = getDropBlockedReason(childId, targetId);
      if (reason) {
        setCaptureNotice(reason);
        setTimeout(() => setCaptureNotice(null), 2200);
        return;
      }
      // T-2 (Subtasks.swift:43): dropping C onto subtask B redirects C to B's parent A
      const effectiveParentId = validParentOf.get(targetId) ?? targetId;
      const prevParentId = validParentOf.get(childId) ?? null;

      setLocalParentMap((prev) => {
        const next = { ...prev, [String(childId)]: effectiveParentId };
        writeJsonMap(SUBTASKS_STORAGE_KEY, next);
        return next;
      });

      void (async () => {
        let changeId: string | undefined;
        try {
          const res = await bridge.rpc<unknown>('tasks.nest', {
            taskId: childId,
            childId,
            parentId: effectiveParentId,
          });
          changeId = extractChangeId(res);
          await refreshTasksAndProjects();
        } catch {
          // Demo adapter fallback: keep localParentMap
        }
        const childTitle = openTaskById.get(childId)?.title ?? 'Task';
        showTimedUndoBanner({
          label: `Nested "${childTitle}"`,
          completedIds: [],
          changeIds: changeId ? [changeId] : [],
          customRevert: changeId
            ? undefined
            : async () => {
                setLocalParentMap((prev) => {
                  const next = { ...prev };
                  if (prevParentId !== null) next[String(childId)] = prevParentId;
                  else delete next[String(childId)];
                  writeJsonMap(SUBTASKS_STORAGE_KEY, next);
                  return next;
                });
              },
        });
      })();
    },
    [bridge, getDropBlockedReason, openTaskById, refreshTasksAndProjects, showTimedUndoBanner, validParentOf]
  );

  const unnestTask = useCallback(
    (childId: number) => {
      const prevParentId = validParentOf.get(childId) ?? localParentMap[String(childId)];
      setLocalParentMap((prev) => {
        if (!(String(childId) in prev)) return prev;
        const next = { ...prev };
        delete next[String(childId)];
        writeJsonMap(SUBTASKS_STORAGE_KEY, next);
        return next;
      });
      void (async () => {
        try {
          await bridge.rpc('tasks.unnest', { taskId: childId, childId });
          await refreshTasksAndProjects();
        } catch {
          // Demo adapter fallback
        }
        if (prevParentId !== undefined) {
          const childTitle = openTaskById.get(childId)?.title ?? 'Task';
          showTimedUndoBanner({
            label: `Un-nested "${childTitle}"`,
            completedIds: [],
            changeIds: [],
            customRevert: async () => {
              setLocalParentMap((prev) => {
                const next = { ...prev, [String(childId)]: prevParentId };
                writeJsonMap(SUBTASKS_STORAGE_KEY, next);
                return next;
              });
            },
          });
        }
      })();
    },
    [bridge, localParentMap, openTaskById, refreshTasksAndProjects, showTimedUndoBanner, validParentOf]
  );

  // T-1 (CONTRACT.md MANDATORY FIX): NEVER invent or overwrite `dueDate` when moving lanes!
  const handleMoveLane = useCallback(
    (task: TodoTask, target: 'today' | 'later') => {
      setSessionLaneMap((prev) => ({ ...prev, [task.id]: target }));
      void (async () => {
        try {
          await bridge.rpc('tasks.moveLane', { taskId: task.id, lane: target });
          await refreshTasksAndProjects();
          return;
        } catch {
          // Older bridge or demo adapter: update section ONLY (NEVER dueDate!)
        }
        try {
          await bridge.rpc('tasks.update', {
            taskId: task.id,
            section: target === 'today' ? 'today' : 'this_week',
          });
          await refreshTasksAndProjects();
        } catch {
          // Keep optimistic sessionLaneMap in demo mode without touching dueDate
        }
      })();
    },
    [bridge, refreshTasksAndProjects]
  );

  // T-7: Start / Pause working task
  const handleStartWorking = useCallback(
    (task: TodoTask) => {
      setWorkingStartedAtMs(Date.now());
      setSessionLaneMap((prev) => ({ ...prev, [task.id]: 'today' }));
      void updateTask({ taskId: task.id, status: 'in_progress' });
    },
    [updateTask]
  );

  const handlePauseWorking = useCallback(
    (task: TodoTask) => {
      setWorkingStartedAtMs(null);
      void updateTask({ taskId: task.id, status: 'todo' });
    },
    [updateTask]
  );

  const handleSetPinned = useCallback((next: boolean) => {
    setPinned(next);
    writeBoolPref(PINNED_KEY, next);
    const tb = window.woozy?.todoBar as { setPinned?: (v: boolean) => Promise<unknown> } | undefined;
    void tb?.setPinned?.(next);
  }, []);

  const handleSetStepAside = useCallback((next: boolean) => {
    setStepAsideEnabled(next);
    writeBoolPref(STEP_ASIDE_KEY, next);
    const tb = window.woozy?.todoBar as { setStepAside?: (v: boolean) => Promise<unknown> } | undefined;
    void tb?.setStepAside?.(next);
  }, []);

  // T-5: Central KeyRouting.swift keyboard handler
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing || event.keyCode === 229) return;

      const targetEl = event.target as HTMLElement | null;
      const captureFocused = targetEl === captureInputRef.current;
      const inOtherInput =
        !captureFocused &&
        (targetEl?.tagName === 'INPUT' ||
          targetEl?.tagName === 'TEXTAREA' ||
          Boolean(targetEl?.isContentEditable));

      // Do not hijack Enter on native buttons/tabs when a row is NOT explicitly focused
      const onInteractiveControl =
        !captureFocused &&
        typeof targetEl?.closest === 'function' &&
        Boolean(targetEl.closest('button, a, [role="button"], [role="tab"]'));

      const configuredShortcut =
        todoBarState !== null ? todoBarState.shortcut : 'Alt+Space';

      const action = routeKey(event, {
        expanded,
        pinned,
        activeTab,
        captureFocused,
        captureText,
        inOtherInput,
        focusedTaskId,
        focusedTaskLane:
          focusedTaskId !== null ? taskLaneMap.get(focusedTaskId) ?? 'today' : null,
        visibleTaskIds: orderedVisibleTasks.map((t) => t.id),
        hasUndo: undoBanner !== null,
        configuredShortcut,
      });

      if (action.kind === 'none') return;
      if (
        (action.kind === 'completeFocusedRow' || action.kind === 'moveFocusedRowToToday') &&
        onInteractiveControl
      ) {
        return;
      }

      switch (action.kind) {
        case 'toggleExpanded':
          event.preventDefault();
          toggleExpanded();
          break;
        case 'collapse':
          event.preventDefault();
          collapseBar();
          break;
        case 'clearCapture':
          event.preventDefault();
          setCaptureText('');
          setCaptureNotice(null);
          setDuplicateMatch(null);
          break;
        case 'focusCapture':
          event.preventDefault();
          setFocusedTaskId(null);
          if (action.insertChar) {
            setCaptureText((prev) => prev + action.insertChar);
          }
          captureInputRef.current?.focus();
          break;
        case 'focusRow':
          event.preventDefault();
          if (captureFocused) {
            captureInputRef.current?.blur();
          }
          setFocusedTaskId(action.taskId);
          break;
        case 'completeFocusedRow': {
          const target = orderedVisibleTasks.find((t) => t.id === action.taskId);
          if (target) {
            event.preventDefault();
            handleTickTask(target);
          }
          break;
        }
        case 'moveFocusedRowToToday': {
          const target = orderedVisibleTasks.find((t) => t.id === action.taskId);
          if (target) {
            event.preventDefault();
            handleMoveLane(target, 'today');
          }
          break;
        }
        case 'nestFocusedRow': {
          const idx = orderedVisibleTasks.findIndex((t) => t.id === action.taskId);
          if (idx > 0) {
            event.preventDefault();
            const above = orderedVisibleTasks[idx - 1];
            nestTaskUnder(action.taskId, above.id);
          }
          break;
        }
        case 'unnestFocusedRow':
          event.preventDefault();
          unnestTask(action.taskId);
          break;
        case 'undo':
          event.preventDefault();
          void handleUndoAction();
          break;
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    expanded,
    pinned,
    activeTab,
    captureText,
    focusedTaskId,
    taskLaneMap,
    orderedVisibleTasks,
    undoBanner,
    todoBarState,
    toggleExpanded,
    collapseBar,
    handleTickTask,
    handleMoveLane,
    nestTaskUnder,
    unnestTask,
    handleUndoAction,
  ]);

  const handleOpenWoozyMail = (): void => {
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

  // T-4: Accurate `doneTodayCount` from `completedAt` matching logicalStickyToday/todayIso + session completions
  const doneTodayCount = useMemo(() => {
    const doneIds = new Set<number>(sessionCompletedIds);
    for (const t of allMergedTasks) {
      if (t.status !== 'done') continue;
      const compDay = readTaskCompletedDay(t);
      if (
        compDay === logicalStickyToday ||
        compDay === todayIso ||
        (compDay === null && t.section === 'today')
      ) {
        doneIds.add(t.id);
      }
    }
    return doneIds.size;
  }, [allMergedTasks, logicalStickyToday, todayIso, sessionCompletedIds]);

  const todayOpenCount = todayTopLevel.length;

  // T-8: 8-tier Pill Content Priority Engine
  const pillContent = useMemo(
    () =>
      resolvePillContent({
        now,
        todayTasks: todayTopLevel,
        doneTodayCount,
        calendarEvents,
        confirmationText: !expanded ? undoBanner?.label ?? captureNotice : null,
        workingStartedAtMs,
      }),
    [now, todayTopLevel, doneTodayCount, calendarEvents, expanded, undoBanner?.label, captureNotice, workingStartedAtMs]
  );

  // Sync dataset flags for native Electron TodoBarWindowManager coordination (W-2, W-3)
  useEffect(() => {
    if (typeof document === 'undefined') return;
    const ds = document.documentElement.dataset;
    ds.todobarPinned = String(pinned);
    ds.todobarStepAside = String(stepAsideEnabled);
    ds.todobarNeedsAttention = String(pillContent.needsAttention);
    ds.todobarReduceMotion = String(reduceMotion);
  }, [pinned, stepAsideEnabled, pillContent.needsAttention, reduceMotion]);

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
  const shortcutLabel =
    todoBarState !== null
      ? todoBarState.shortcut || 'Shortcut off'
      : 'Alt+Space';

  const renderTaskTree = (parentTasks: readonly TodoTask[], isTodayLane: boolean) => (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
      {parentTasks.map((task) => {
        const subs = childrenByParent.get(task.id) ?? [];
        const rawStats = subtaskStatsByParent.get(task.id);
        const isCollapsed = collapsedParents.has(task.id);
        return (
          <React.Fragment key={task.id}>
            <TodoRow
              task={task}
              projects={projects}
              isSubtask={false}
              isTodayLane={isTodayLane}
              isStruck={struckIds.has(task.id)}
              isFocused={focusedTaskId === task.id}
              isDragTarget={dragOverId === task.id && draggingId !== null && draggingId !== task.id}
              dropBlockedReason={getDropBlockedReason(draggingId, task.id)}
              subtaskStats={
                rawStats && rawStats.total > 0
                  ? { done: rawStats.done, total: rawStats.total, collapsed: isCollapsed }
                  : null
              }
              stickyExpanded={openTaskStickies.has(task.id)}
              now={now}
              is24Hour={is24Hour}
              onTick={handleTickTask}
              onStartWorking={handleStartWorking}
              onToggleSubtasksCollapsed={(id) =>
                setCollapsedParents((prev) => {
                  const next = new Set(prev);
                  if (next.has(id)) next.delete(id);
                  else next.add(id);
                  return next;
                })
              }
              onToggleTaskSticky={(id) =>
                setOpenTaskStickies((prev) => {
                  const next = new Set(prev);
                  if (next.has(id)) next.delete(id);
                  else next.add(id);
                  return next;
                })
              }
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
            {!isCollapsed &&
              subs.map((sub) => (
                <TodoRow
                  key={sub.id}
                  task={sub}
                  projects={projects}
                  isSubtask
                  isTodayLane={isTodayLane}
                  isStruck={struckIds.has(sub.id)}
                  isFocused={focusedTaskId === sub.id}
                  isDragTarget={dragOverId === sub.id && draggingId !== null && draggingId !== sub.id}
                  dropBlockedReason={getDropBlockedReason(draggingId, sub.id)}
                  dropTargetLabel="Add to same parent"
                  stickyExpanded={openTaskStickies.has(sub.id)}
                  now={now}
                  is24Hour={is24Hour}
                  onTick={handleTickTask}
                  onToggleTaskSticky={(id) =>
                    setOpenTaskStickies((prev) => {
                      const next = new Set(prev);
                      if (next.has(id)) next.delete(id);
                      else next.add(id);
                      return next;
                    })
                  }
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
  );

  // -------------------------------------------------------------------------
  // Render: Compact Pill State (8-tier Pill Content Engine — T-8)
  // -------------------------------------------------------------------------
  if (!expanded) {
    const pillToneColor =
      pillContent.tone === 'red'
        ? rgbaToCss(ink.red)
        : pillContent.tone === 'amber'
          ? rgbaToCss(ink.amber)
          : pillContent.tone === 'green'
            ? rgbaToCss(ink.green)
            : pillContent.tone === 'accent'
              ? rgbaToCss(ink.accentText)
              : pillContent.tone === 'quiet'
                ? rgbaToCss(ink.secondary)
                : rgbaToCss(ink.primary);

    return (
      <div
        data-testid="todobar-pill-container"
        className="woozy-todobar-surface"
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
          data-pill-tier={pillContent.tier}
          role="button"
          tabIndex={0}
          aria-label={`Woozy To-Do Bar: ${pillContent.headline}, ${todayOpenCount} active tasks. Click or press ${shortcutLabel} to expand.`}
          onClick={expandBar}
          onKeyDown={(e) => {
            if (e.key === 'Enter' || e.key === ' ') {
              e.preventDefault();
              expandBar();
            }
          }}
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
            userSelect: 'none',
          }}
        >
          {pillContent.showProgressRing ? (
            <PillProgressRing
              done={doneTodayCount}
              total={doneTodayCount + todayOpenCount}
              hasInProgress={pillContent.hasInProgress}
              tone={pillContent.tone}
            />
          ) : (
            <Dot
              color={
                pillContent.tone === 'red'
                  ? ink.red
                  : pillContent.tone === 'amber'
                    ? ink.amber
                    : pillContent.tone === 'green'
                      ? ink.green
                      : ink.accent
              }
              size={8}
            />
          )}

          <span
            data-testid="todobar-pill-title"
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: noteSemi.fontFamily,
              fontSize: Math.min(14, noteSemi.fontSizePx),
              fontWeight: 600,
              color: pillToneColor,
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {pillContent.headline}
          </span>

          {pillContent.meta && (
            <span
              data-testid="todobar-pill-meta"
              className="woozy-tabular-nums"
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: 11,
                fontWeight: 600,
                color: pillToneColor,
                whiteSpace: 'nowrap',
                flexShrink: 0,
              }}
            >
              {pillContent.meta}
            </span>
          )}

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
              backgroundColor:
                pillContent.tier === 'overdue'
                  ? rgbaToCss(withAlpha(ink.red, 0.16))
                  : rgbaToCss(ink.wash),
              color:
                pillContent.tier === 'overdue'
                  ? rgbaToCss(ink.red)
                  : rgbaToCss(ink.secondary),
              fontFamily: smallTypo.fontFamily,
              fontSize: 11.5,
              fontWeight: 600,
              flexShrink: 0,
            }}
          >
            {todayOpenCount}
          </span>

          {/* Native OS cursor step-aside toggle (synced with TodoBarWindowManager — W-3) */}
          <button
            type="button"
            data-testid="todobar-step-aside-toggle"
            aria-pressed={stepAsideEnabled}
            aria-label={`Cursor step-aside: ${stepAsideEnabled ? 'On' : 'Off'}`}
            title={`Cursor step-aside: ${stepAsideEnabled ? 'On' : 'Off'} — glides the bar aside when your cursor passes by`}
            onClick={(e) => {
              e.stopPropagation();
              handleSetStepAside(!stepAsideEnabled);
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
      className="woozy-todobar-surface"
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
          position: 'relative',
        }}
      >
        {/* Panel top chrome bar: drag handle + Tasks / Journal + Open Woozy Mail + Settings + Pin + Close */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.xs,
            paddingLeft: SPACE.s,
            paddingRight: SPACE.s,
            paddingTop: SPACE.s,
            paddingBottom: SPACE.s,
            borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            flexShrink: 0,
          }}
        >
          {/* Native OS drag handle for moving across monitors (W-1) */}
          <span
            title="Drag to reposition To-Do Bar"
            aria-hidden="true"
            style={
              {
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                width: 18,
                height: HEIGHT.compact,
                color: rgbaToCss(withAlpha(ink.secondary, 0.55)),
                cursor: 'grab',
                WebkitAppRegion: 'drag',
              } as React.CSSProperties
            }
          >
            <GripVertical size={13} strokeWidth={2} />
          </span>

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
            style={{ marginRight: 2 }}
          />

          {/* Compact Corner Anchor & Quick Settings Popover Trigger (T-10) */}
          <button
            type="button"
            data-testid="todobar-settings-toggle"
            aria-expanded={settingsPopoverOpen}
            aria-label="To-Do Bar anchor and settings"
            title="Position & settings"
            onClick={() => setSettingsPopoverOpen((v) => !v)}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: HEIGHT.compact,
              height: HEIGHT.compact,
              border: 'none',
              borderRadius: ink.radius.compact,
              backgroundColor: settingsPopoverOpen ? rgbaToCss(ink.selection) : 'transparent',
              color: rgbaToCss(settingsPopoverOpen ? ink.accentText : ink.secondary),
              cursor: 'pointer',
            }}
          >
            <Settings2 size={14} strokeWidth={1.85} aria-hidden="true" />
          </button>

          <button
            type="button"
            data-testid="todobar-pin-toggle"
            aria-pressed={pinned}
            aria-label={pinned ? 'Unpin To-Do Bar' : 'Pin To-Do Bar open'}
            title={pinned ? 'Pinned open (Esc and blur will not collapse)' : 'Pin open'}
            onClick={() => handleSetPinned(!pinned)}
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
              style={{
                transform: pinned ? 'rotate(-18deg)' : undefined,
                transition: 'transform 120ms ease-out',
              }}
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

        {/* Anchor & Quick Settings Popover (T-10) */}
        {settingsPopoverOpen && (
          <div
            data-testid="todobar-settings-popover"
            role="dialog"
            aria-label="To-Do Bar position and preferences"
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.s,
              padding: SPACE.m,
              backgroundColor: rgbaToCss(ink.raised),
              borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              flexShrink: 0,
            }}
          >
            <div
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: 11,
                fontWeight: 600,
                color: rgbaToCss(ink.secondary),
              }}
            >
              Screen anchor
            </div>
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
              {ANCHOR_OPTIONS.map((opt) => {
                const active = (todoBarState?.anchor ?? 'top-center') === opt.id;
                return (
                  <button
                    key={opt.id}
                    type="button"
                    aria-pressed={active}
                    onClick={() => {
                      void window.woozy?.todoBar
                        ?.setAnchor(opt.id)
                        .then((s) => setTodoBarState(s))
                        .catch(() => {});
                    }}
                    className="woozy-focusable"
                    style={{
                      padding: '3px 8px',
                      border: `1px solid ${rgbaToCss(active ? ink.accent : ink.rule)}`,
                      borderRadius: ink.radius.compact,
                      backgroundColor: active ? rgbaToCss(ink.selection) : 'transparent',
                      color: rgbaToCss(active ? ink.accentText : ink.primary),
                      fontFamily: smallTypo.fontFamily,
                      fontSize: 11,
                      fontWeight: active ? 600 : 400,
                      cursor: 'pointer',
                    }}
                  >
                    {opt.label}
                  </button>
                );
              })}
            </div>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <span
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 11.5,
                  color: rgbaToCss(ink.primary),
                }}
              >
                Step aside when cursor passes
              </span>
              <TextButton
                title={stepAsideEnabled ? 'On' : 'Off'}
                tone={stepAsideEnabled ? 'accent' : 'quiet'}
                onClick={() => handleSetStepAside(!stepAsideEnabled)}
              />
            </div>
          </div>
        )}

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

        {/* Inline RPC Error Banner */}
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
              onReturnToCapture={() => {
                setActiveTab('tasks');
                requestAnimationFrame(() => captureInputRef.current?.focus());
              }}
              registerFlush={registerFlush}
              keyboardNavActive
              onError={setInlineError}
            />
          </div>
        ) : (
          <>
            {/* Smart Capture Quick-Add Bar at top (#project, !priority, date/time/repeat, Levenshtein duplicate) */}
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
                  placeholder="Add a task, e.g. essay fri 5pm #project !high"
                  value={captureText}
                  onFocus={() => setFocusedTaskId(null)}
                  onChange={(e) => {
                    setCaptureText(e.target.value);
                    setCaptureNotice(null);
                    setDuplicateMatch(null);
                    if (e.target.value.trim().length === 0) setKeepAsTyped(false);
                  }}
                  onKeyDown={(e) => {
                    if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                    if (e.key === 'Enter' && captureText.trim().length > 0) {
                      e.preventDefault();
                      e.stopPropagation();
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
                                  chip.kind === 'repeat' || chip.kind === 'project'
                                    ? rgbaToCss(withAlpha(ink.accent, 0.14))
                                    : chip.kind === 'priority'
                                      ? rgbaToCss(withAlpha(ink.amber, 0.18))
                                      : rgbaToCss(ink.selection),
                                color:
                                  chip.kind === 'repeat' || chip.kind === 'project'
                                    ? rgbaToCss(ink.accentText)
                                    : chip.kind === 'priority'
                                      ? rgbaToCss(ink.amber)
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
                    <div style={{ flex: 1 }} />
                    <TextButton
                      title="To note"
                      tone="quiet"
                      help="Append verbatim to today's sticky note, Shift+Enter"
                      onClick={() => void handleAppendToSticky()}
                    />
                  </div>
                </div>
              )}

              {captureNotice && (
                <div
                  role="status"
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.s,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11.5,
                    color: rgbaToCss(ink.amber),
                  }}
                >
                  <span style={{ flex: 1 }}>{captureNotice}</span>
                  {duplicateMatch && (
                    <TextButton
                      title="Open existing"
                      tone="accent"
                      onClick={() => {
                        setFocusedTaskId(duplicateMatch.id);
                        setCaptureText('');
                        setCaptureNotice(null);
                        setDuplicateMatch(null);
                        captureInputRef.current?.blur();
                      }}
                    />
                  )}
                </div>
              )}
            </div>

            {/* Scrolling Working Card, Today, Due Soon, Waiting, Later, Inbox Suggestions & Sticky Drawer */}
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
                    background: `linear-gradient(to bottom, ${rgbaToCss(
                      withAlpha(ink.shadow, ink.isDark ? 0.35 : 0.08)
                    )}, transparent)`,
                    pointerEvents: 'none',
                    zIndex: 4,
                  }}
                />
              )}
              <div
                ref={tasksScrollRef}
                data-testid="todobar-tasks-scroll"
                onScroll={syncScrollEdges}
                style={{
                  flex: 1,
                  minHeight: 0,
                  overflowY: 'auto',
                  scrollPaddingTop: SPACE.m,
                  paddingTop: SPACE.xs,
                  paddingLeft: SPACE.m,
                  paddingRight: SPACE.m,
                  paddingBottom: SPACE.m,
                  display: 'flex',
                  flexDirection: 'column',
                  ...(scrollEdges.top
                    ? {
                        maskImage: 'linear-gradient(to bottom, transparent 0px, #000 18px, #000 100%)',
                        WebkitMaskImage:
                          'linear-gradient(to bottom, transparent 0px, #000 18px, #000 100%)',
                      }
                    : undefined),
                }}
              >
                {/* T-7: Active Working Card with elapsed timer + TaskStickyLine + Done / Pause */}
                {activeWorkingTask && !struckIds.has(activeWorkingTask.id) && (
                  <div
                    data-testid="todobar-working-card"
                    style={{
                      marginTop: SPACE.m,
                      padding: SPACE.s + 2,
                      borderRadius: ink.radius.card,
                      backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.14 : 0.08)),
                      border: `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.3))}`,
                      display: 'flex',
                      flexDirection: 'column',
                      gap: SPACE.xs + 2,
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                      <span
                        className="woozy-progress-dot"
                        aria-hidden="true"
                        style={{
                          width: 7,
                          height: 7,
                          borderRadius: '9999px',
                          backgroundColor: rgbaToCss(ink.green),
                          flexShrink: 0,
                        }}
                      />
                      <span
                        style={{
                          flex: 1,
                          minWidth: 0,
                          fontFamily: noteSemi.fontFamily,
                          fontSize: noteSemi.fontSizePx,
                          fontWeight: 600,
                          color: rgbaToCss(ink.primary),
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                          whiteSpace: 'nowrap',
                        }}
                      >
                        {activeWorkingTask.title}
                      </span>
                      <span
                        data-testid="todobar-working-elapsed"
                        className="woozy-tabular-nums"
                        style={{
                          fontFamily: smallTypo.fontFamily,
                          fontSize: 11,
                          fontWeight: 600,
                          color: rgbaToCss(ink.accentText),
                          flexShrink: 0,
                        }}
                      >
                        {workingStartedAtMs !== null
                          ? formatElapsedDuration(now.getTime() - workingStartedAtMs)
                          : 'Working'}
                      </span>
                    </div>
                    <TaskStickyLine
                      taskId={activeWorkingTask.id}
                      placeholder="Current focus scratchpad…"
                    />
                    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                      <MailButton
                        title="Done"
                        size="compact"
                        onClick={() => handleTickTask(activeWorkingTask)}
                      />
                      <TextButton
                        title="Pause"
                        tone="quiet"
                        onClick={() => handlePauseWorking(activeWorkingTask)}
                      />
                    </div>
                  </div>
                )}

                {/* Today Lane */}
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
                  renderTaskTree(todayTopLevel, true)
                )}

                {/* T-10: Due Soon Lane (next 7 days) */}
                {dueSoonTopLevel.length > 0 && (
                  <>
                    <div style={{ paddingLeft: 22 }}>
                      <SectionHeader
                        title="Due soon"
                        count={dueSoonTopLevel.length}
                        fold={{ open: dueSoonOpen, toggle: () => setDueSoonOpen((o) => !o) }}
                        style={{ paddingTop: SPACE.l, paddingBottom: SPACE.xs }}
                      />
                    </div>
                    {dueSoonOpen && renderTaskTree(dueSoonTopLevel, false)}
                  </>
                )}

                {/* T-10: Waiting Lane (blocked project steps) */}
                {waitingTopLevel.length > 0 && (
                  <>
                    <div style={{ paddingLeft: 22 }}>
                      <SectionHeader
                        title="Waiting"
                        count={waitingTopLevel.length}
                        fold={{ open: waitingOpen, toggle: () => setWaitingOpen((o) => !o) }}
                        style={{ paddingTop: SPACE.l, paddingBottom: SPACE.xs }}
                      />
                    </div>
                    {waitingOpen && renderTaskTree(waitingTopLevel, false)}
                  </>
                )}

                {/* Later Lane */}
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

                {laterOpen &&
                  (laterTopLevel.length === 0 ? (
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
                    renderTaskTree(laterTopLevel, false)
                  ))}

                {/* T-10: Inbox Suggestions (explicit user click Add only — CONTRACT.md) */}
                {inboxSuggestions.length > 0 && (
                  <div data-testid="todobar-inbox-suggestions">
                    <div style={{ paddingLeft: 22 }}>
                      <SectionHeader
                        title="From your mail"
                        count={inboxSuggestions.length}
                        fold={{
                          open: suggestionsOpen,
                          toggle: () => setSuggestionsOpen((o) => !o),
                        }}
                        style={{ paddingTop: SPACE.l, paddingBottom: SPACE.xs }}
                      />
                    </div>
                    {suggestionsOpen && (
                      <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                        {inboxSuggestions.map((row) => {
                          const taskHint = row.brief?.task;
                          if (!taskHint) return null;
                          return (
                            <div
                              key={row.id}
                              style={{
                                display: 'flex',
                                alignItems: 'center',
                                gap: SPACE.s,
                                padding: `4px ${SPACE.s}px`,
                                borderRadius: ink.radius.control,
                                backgroundColor: rgbaToCss(ink.wash),
                              }}
                            >
                              <span
                                style={{
                                  flex: 1,
                                  minWidth: 0,
                                  fontFamily: noteTypo.fontFamily,
                                  fontSize: 12.5,
                                  color: rgbaToCss(ink.primary),
                                  overflow: 'hidden',
                                  textOverflow: 'ellipsis',
                                  whiteSpace: 'nowrap',
                                }}
                              >
                                {taskHint.title}
                              </span>
                              <TextButton
                                title="Add"
                                tone="accent"
                                onClick={() => void handleAddInboxSuggestion(row)}
                              />
                            </div>
                          );
                        })}
                      </div>
                    )}
                  </div>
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
                      onReturnToCapture={() => captureInputRef.current?.focus()}
                      registerFlush={registerFlush}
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
                    background: `linear-gradient(to top, ${rgbaToCss(
                      withAlpha(ink.shadow, ink.isDark ? 0.35 : 0.08)
                    )}, transparent)`,
                    pointerEvents: 'none',
                    zIndex: 4,
                  }}
                />
              )}
            </div>
          </>
        )}

        {/* Inline Undo Banner after ticking/nesting a task */}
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
              help="Undo, Ctrl+Z"
              onClick={() => void handleUndoAction()}
            />
          </div>
        )}

        {/* Context-sensitive footer hint (KeyRouting.swift) */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: SPACE.s,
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
          <span
            style={{
              flex: 1,
              minWidth: 0,
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {hintText({
              focusedTaskId,
              focusedTaskLane:
                focusedTaskId !== null ? taskLaneMap.get(focusedTaskId) ?? 'today' : null,
              hasUndo: undoBanner !== null,
              captureText,
            })}
          </span>
          <span style={{ flexShrink: 0, whiteSpace: 'nowrap' }}>{shortcutLabel}</span>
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
