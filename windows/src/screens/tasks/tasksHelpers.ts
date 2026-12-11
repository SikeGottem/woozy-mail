// Shared helpers, FNV-1a project colour resolution, date parsing, month grids, popover placement, table/board row aggregation, and review-only AI proposals for Tasks & Projects.
import {
  doneMark,
  parseHex,
  projectDot,
  projectDotIndex,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import type { MailInk, RGBA } from '../../theme/types';
import type {
  FlowRect,
  Preferences,
  Project,
  ProjectDetail,
  ProjectStatus,
  ProjectStep,
  StepLinkPair,
  StepStanding,
  TaskPriority,
} from '../../types/models';
import {
  addLocalDays,
  daysInMonth,
  formatIsoDate,
  parseIsoDate,
  parseTaskQuickAdd,
  startOfLocalDay,
} from '../../utils/dateParser';
import {
  computeFlowLayoutResult,
  planStepMove,
  stepShortTitle,
} from '../../utils/flowLayout';

// MARK: - Project Palette & Curated Icon Definitions (ProjectIcon.swift)

export const PROJECT_PALETTE_HEXES = [
  '#0070E0',
  '#8850D0',
  '#008C96',
  '#4854C8',
  '#5A697D',
  '#706480',
  '#A046B4',
  '#0082BE',
] as const;

export const PROJECT_PALETTE_NAMES = [
  'Blue',
  'Violet',
  'Teal',
  'Indigo',
  'Slate',
  'Mauve',
  'Orchid',
  'Sky',
] as const;

export interface ProjectGlyphDef {
  readonly symbol: string;
  readonly label: string;
  readonly hints: readonly string[];
}

/** 24 curated project glyphs matching ProjectGlyphs.all in ProjectIcon.swift. */
export const PROJECT_GLYPHS: readonly ProjectGlyphDef[] = [
  { symbol: 'cpu', label: 'Chip', hints: ['robot', 'arm', 'arduino', 'pi', 'circuit', 'electronics', 'hardware', 'servo'] },
  { symbol: 'gearshape.2', label: 'Gears', hints: ['engine', 'machine', 'mechanical', 'build', 'system'] },
  { symbol: 'wrench.and.screwdriver', label: 'Tools', hints: ['fix', 'repair', 'workshop', 'tools', 'diy'] },
  { symbol: 'gamecontroller', label: 'Game', hints: ['game', 'roblox', 'play', 'level', 'tidepool'] },
  { symbol: 'dice', label: 'Dice', hints: ['board', 'tabletop', 'dnd'] },
  { symbol: 'trophy', label: 'Trophy', hints: ['compete', 'tournament', 'win', 'goal', 'league'] },
  { symbol: 'paintbrush.pointed', label: 'Brush', hints: ['brand', 'rebrand', 'logo', 'design', 'identity', 'paint'] },
  { symbol: 'pencil.and.ruler', label: 'Ruler', hints: ['layout', 'figma', 'sketch', 'poster', 'draft'] },
  { symbol: 'camera', label: 'Camera', hints: ['photo', 'photos', 'shoot', 'film', 'video', 'social', 'post'] },
  { symbol: 'graduationcap', label: 'Uni', hints: ['uni', 'course', 'degree', 'exam', 'class', 'lecture', 'studio'] },
  { symbol: 'books.vertical', label: 'Books', hints: ['study', 'read', 'notes', 'essay', 'library', 'zine', 'book'] },
  { symbol: 'cart', label: 'Shopping', hints: ['buy', 'shop', 'groceries', 'order'] },
  { symbol: 'house', label: 'Home', hints: ['home', 'room', 'flat', 'move', 'clean', 'kitchen', 'shelves'] },
  { symbol: 'checklist', label: 'Checklist', hints: ['errand', 'admin', 'chores', 'todo', 'list'] },
  { symbol: 'dollarsign.circle', label: 'Money', hints: ['money', 'tax', 'invoice', 'budget', 'pay', 'client', 'retainer'] },
  { symbol: 'chart.line.uptrend.xyaxis', label: 'Growth', hints: ['grow', 'sales', 'invest', 'launch', 'metrics'] },
  { symbol: 'heart', label: 'Heart', hints: ['health', 'family', 'friend', 'gift'] },
  { symbol: 'figure.run', label: 'Run', hints: ['gym', 'run', 'fitness', 'sport', 'train', 'surf'] },
  { symbol: 'airplane', label: 'Flight', hints: ['trip', 'travel', 'flight', 'holiday'] },
  { symbol: 'map', label: 'Map', hints: ['route', 'plan', 'visit', 'tour'] },
  { symbol: 'doc.text', label: 'Document', hints: ['write', 'report', 'doc', 'article', 'proposal'] },
  { symbol: 'text.quote', label: 'Quote', hints: ['blog', 'copy', 'story', 'script', 'speech'] },
  { symbol: 'chevron.left.forwardslash.chevron.right', label: 'Code', hints: ['code', 'app', 'site', 'website', 'web', 'software', 'api'] },
  { symbol: 'terminal', label: 'Terminal', hints: ['cli', 'script', 'bot', 'tool', 'agent'] },
] as const;

/** Normalize aliases from DemoData / Swift SF Symbol names to canonical glyph keys. */
export function normalizeProjectSymbol(icon: string | null | undefined): string | null {
  if (!icon) return null;
  const trimmed = icon.trim();
  if (!trimmed) return null;
  switch (trimmed) {
    case 'paintbrush':
      return 'paintbrush.pointed';
    case 'book':
      return 'books.vertical';
    case 'home':
      return 'house';
    default:
      return trimmed;
  }
}

export function suggestProjectIcon(name: string): string | null {
  const words = new Set(
    name
      .toLowerCase()
      .split(/[^a-z0-9]+/)
      .filter(Boolean)
  );
  if (words.size === 0) return null;
  const found = PROJECT_GLYPHS.find((g) => g.hints.some((h) => words.has(h)));
  return found ? found.symbol : null;
}

export function projectPaletteIndex(hex: string | null | undefined): number | null {
  const rgb = parseHex(hex);
  if (!rgb) return null;
  const r = Math.round(rgb.r * 255);
  const g = Math.round(rgb.g * 255);
  const b = Math.round(rgb.b * 255);
  for (let i = 0; i < PROJECT_PALETTE_HEXES.length; i += 1) {
    const other = parseHex(PROJECT_PALETTE_HEXES[i]);
    if (!other) continue;
    const or = Math.round(other.r * 255);
    const og = Math.round(other.g * 255);
    const ob = Math.round(other.b * 255);
    if (Math.abs(or - r) <= 3 && Math.abs(og - g) <= 3 && Math.abs(ob - b) <= 3) {
      return i;
    }
  }
  return null;
}

export function firstUnusedPaletteIndex(projects: readonly Project[]): number {
  const used = new Set<number>();
  for (const p of projects) {
    const idx = projectPaletteIndex(p.color) ?? projectDotIndex(p.name);
    if (idx !== null) used.add(idx);
  }
  for (let i = 0; i < PROJECT_PALETTE_HEXES.length; i += 1) {
    if (!used.has(i)) return i;
  }
  return projects.length % PROJECT_PALETTE_HEXES.length;
}

export function paletteColorRgba(ink: MailInk, index: number): RGBA {
  const len = Math.max(ink.dots.length, 1);
  return ink.dots[((index % len) + len) % len] ?? ink.accent;
}

/**
 * Resolves a project's RGBA tint:
 * - FNV-1a dot index when using dot palette or monochrome ink styles
 * - Explicit palette index when stored color matches one of the 8 calendar dots
 * - Stored custom hex color (when not monochrome ink)
 * - Fallback to FNV-1a `projectDot(ink, project.name)`
 */
export function resolveProjectColor(ink: MailInk, project: Pick<Project, 'name' | 'color'>): RGBA {
  if (ink.style.dots === 'ink') {
    return projectDot(ink, project.name) ?? ink.secondary;
  }
  const palIdx = projectPaletteIndex(project.color);
  if (palIdx !== null) return paletteColorRgba(ink, palIdx);
  const parsed = parseHex(project.color);
  if (parsed) return parsed;
  return projectDot(ink, project.name) ?? ink.secondary;
}

/** Pure FNV-1a color dot strictly derived from project name (matches contrast.ts `projectDot`). */
export function resolveProjectFnvDot(ink: MailInk, name: string): RGBA {
  return projectDot(ink, name) ?? ink.accent;
}

// MARK: - Project & Step Status Labels

export const PROJECT_STATUS_WORDS: Record<ProjectStatus, string> = {
  active: 'Active',
  on_hold: 'On hold',
  done: 'Done',
  archived: 'Archived',
};

export const STANDING_LABELS: Record<StepStanding, string> = {
  waiting: 'Waiting',
  canStart: 'Can start',
  doingNow: 'Doing now',
  done: 'Done',
};

export const PRIORITY_LABELS: Record<TaskPriority, string> = {
  critical: 'Critical',
  high: 'High',
  medium: 'Medium',
  low: 'Low',
};

export const PRIORITY_RANK: Record<TaskPriority, number> = {
  critical: 0,
  high: 1,
  medium: 2,
  low: 3,
};

export function standingDotColor(ink: MailInk, standing: StepStanding): RGBA {
  switch (standing) {
    case 'doingNow':
      return ink.accent;
    case 'canStart':
      return ink.style.links === 'underlinedInk' ? ink.primary : ink.accentText;
    case 'waiting':
      return ink.secondary;
    case 'done':
      return doneMark(ink);
  }
}

export function priorityColor(ink: MailInk, priority: TaskPriority): RGBA {
  switch (priority) {
    case 'critical':
      return ink.red;
    case 'high':
      return ink.amber;
    case 'medium':
      return ink.secondary;
    case 'low':
      return withAlpha(ink.secondary, 0.72);
  }
}

// MARK: - Step Text & Date Formatters (FlowWords & TaskDue)

const WORD_HYPHEN_RE = /(?<=[\p{L}\p{N}])-(?=[\p{L}\p{N}])/gu;

/** Keeps intra-word hyphens like "USB-C" non-breaking for clean 2-line wrapping. */
export function displayStepTitle(text: string): string {
  if (!text.includes('-')) return text;
  return text.replace(WORD_HYPHEN_RE, '\u2011');
}

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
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

/** Short due tag on tree cards: "9 Dec". */
export function formatShortDue(isoDate: string | null | undefined): string | null {
  if (!isoDate) return null;
  const d = parseIsoDate(isoDate);
  if (!d) return null;
  return `${d.getDate()} ${MONTH_SHORT[d.getMonth()]}`;
}

/** Due date in words on step popover, date card, board & table: "Wed 9 Dec". */
export function formatCardDueWords(isoDate: string | null | undefined): string | null {
  if (!isoDate) return null;
  const d = parseIsoDate(isoDate);
  if (!d) return null;
  return `${WEEKDAY_SHORT[d.getDay()]} ${d.getDate()} ${MONTH_SHORT[d.getMonth()]}`;
}

export function isStepOverdue(
  dueDate: string | null | undefined,
  standing: StepStanding,
  todayIso: string
): boolean {
  if (!dueDate || standing === 'done') return false;
  return dueDate < todayIso;
}

/** "3 of 5 done", "5 steps", or "5 steps done". */
export function formatStageHeader(done: number, total: number): string {
  if (done === total) return `${total} steps done`;
  return done === 0 ? `${total} steps` : `${done} of ${total} done`;
}

export function formatDropHintTitle(title: string): string {
  return title.length <= 32 ? title : `${title.slice(0, 31).trim()}…`;
}

export function projectProgressFraction(project: Project): { done: number; total: number; label: string } {
  const done = Math.max(0, project.doneCount);
  const total = Math.max(0, project.doneCount + project.openCount);
  return { done, total, label: `${done}/${total}` };
}

// MARK: - Natural-Language Date Parsing & Month Grid (StepDateCard.swift)

export interface DueQuickPicks {
  readonly today: string;
  readonly tomorrow: string;
  readonly nextWeek: string;
}

export function getDueQuickPicks(now: Date = new Date()): DueQuickPicks {
  const today = startOfLocalDay(now);
  const dow = today.getDay(); // 0 = Sun, 1 = Mon ...
  const daysToNextMon = dow === 1 ? 7 : (8 - dow) % 7 || 7;
  return {
    today: formatIsoDate(today),
    tomorrow: formatIsoDate(addLocalDays(today, 1)),
    nextWeek: formatIsoDate(addLocalDays(today, daysToNextMon)),
  };
}

/**
 * Parses standalone natural-language due date inputs ("fri", "tomorrow", "9 dec",
 * "next week", "in 3 days", "2026-12-20", "15/12") into civil YYYY-MM-DD.
 */
export function parseNaturalDateInput(raw: string, now: Date = new Date()): string | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;

  // Direct ISO YYYY-MM-DD
  const directIso = parseIsoDate(trimmed);
  if (directIso) return formatIsoDate(directIso);

  const lower = trimmed.toLowerCase();
  const today = startOfLocalDay(now);

  if (lower === 'next week' || lower === 'next wk') {
    return getDueQuickPicks(now).nextWeek;
  }
  if (lower === 'in a week' || lower === 'in 1 week' || lower === '1 week') {
    return formatIsoDate(addLocalDays(today, 7));
  }
  const weeksMatch = /^(?:in\s+)?(\d+)\s+weeks?$/.exec(lower);
  if (weeksMatch) {
    const n = Number(weeksMatch[1]);
    if (n >= 1 && n <= 52) return formatIsoDate(addLocalDays(today, n * 7));
  }

  // Delegate to the shared Woozy Todo natural-language parser (avoid TASK_BINDERS words like "step")
  const parsed = parseTaskQuickAdd(`item ${trimmed}`, now);
  if (parsed.dueDate) return parsed.dueDate;

  const withLead = parseTaskQuickAdd(`item due ${trimmed}`, now);
  if (withLead.dueDate) return withLead.dueDate;

  return null;
}

export interface MonthDayCell {
  readonly day: string; // YYYY-MM-DD
  readonly number: number;
  readonly inMonth: boolean;
}

export function weekStartColumnInitials(weekStart: Preferences['weekStart']): readonly string[] {
  switch (weekStart) {
    case 'sunday':
      return ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
    case 'saturday':
      return ['S', 'S', 'M', 'T', 'W', 'T', 'F'];
    default:
      return ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  }
}

export function buildMonthGrid(
  year: number,
  monthIndex0: number,
  weekStart: Preferences['weekStart'] = 'monday'
): MonthDayCell[][] {
  const firstDow = weekStart === 'sunday' ? 0 : weekStart === 'saturday' ? 6 : 1;
  const firstOfMonth = new Date(year, monthIndex0, 1);
  const offset = (firstOfMonth.getDay() - firstDow + 7) % 7;
  const totalDays = daysInMonth(year, monthIndex0 + 1);
  const totalCells = Math.ceil((offset + totalDays) / 7) * 7;
  const gridStart = addLocalDays(firstOfMonth, -offset);

  const weeks: MonthDayCell[][] = [];
  for (let i = 0; i < totalCells; i += 7) {
    const week: MonthDayCell[] = [];
    for (let d = 0; d < 7; d += 1) {
      const date = addLocalDays(gridStart, i + d);
      week.push({
        day: formatIsoDate(date),
        number: date.getDate(),
        inMonth: date.getMonth() === monthIndex0 && date.getFullYear() === year,
      });
    }
    weeks.push(week);
  }
  return weeks;
}

export function formatMonthTitle(year: number, monthIndex0: number): string {
  return `${MONTH_LONG[monthIndex0]} ${year}`;
}

// MARK: - Smart Popover Placement (FlowGeometry.swift:489-512)

export interface PopoverPlacementInput {
  readonly target: FlowRect;
  readonly size: { readonly width: number; readonly height: number };
  readonly bounds: FlowRect;
  readonly bottom: number;
  readonly keepClear: readonly FlowRect[];
  readonly others: readonly FlowRect[];
  readonly gap?: number;
}

function rectsIntersect(a: FlowRect, b: FlowRect): boolean {
  return (
    a.x < b.x + b.width &&
    a.x + a.width > b.x &&
    a.y < b.y + b.height &&
    a.y + a.height > b.y
  );
}

function intersectionArea(a: FlowRect, b: FlowRect): number {
  const xOverlap = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
  const yOverlap = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
  if (xOverlap <= 0 || yOverlap <= 0) return 0;
  return xOverlap * yOverlap;
}

function totalOverlapArea(rect: FlowRect, boxes: readonly FlowRect[]): number {
  let sum = 0;
  for (const box of boxes) {
    sum += intersectionArea(rect, box);
  }
  return sum;
}

/**
 * Exact port of `FlowGeometry.popoverOrigin`: places a floating card beside `target`
 * (trailing -> leading -> raised -> below -> above), keeping it inside `bounds`,
 * never covering `target` or `keepClear` (Doing Now cards), and minimizing overlap with `others`.
 */
export function computePopoverOrigin(input: PopoverPlacementInput): { x: number; y: number } {
  const { target, size, bounds, bottom, keepClear, others, gap = 16 } = input;
  const maxY = Math.max(bottom, bounds.y + size.height);
  const level = Math.max(bounds.y, target.y);
  const raised = Math.max(bounds.y, Math.min(level, bottom - size.height - gap / 2));
  const right = target.x + target.width + gap;
  const left = target.x - gap - size.width;
  const under = Math.min(
    Math.max(bounds.x + gap / 2, target.x),
    bounds.x + bounds.width - size.width - gap / 2
  );

  const candidates = [
    { x: right, y: level },
    { x: left, y: level },
    { x: right, y: raised },
    { x: left, y: raised },
    { x: under, y: target.y + target.height + gap / 2 },
    { x: under, y: target.y - gap / 2 - size.height },
  ];

  // Extra keepClear-avoidance candidates when an adjacent Doing Now card is taller or beside target
  for (const kc of keepClear) {
    candidates.push(
      { x: under, y: Math.max(target.y + target.height + gap / 2, kc.y + kc.height + gap / 2) },
      { x: kc.x + kc.width + gap, y: level },
      { x: kc.x + kc.width + gap, y: raised }
    );
  }

  let best: { origin: { x: number; y: number }; cost: number } | null = null;
  for (const c of candidates) {
    const r: FlowRect = { x: c.x, y: c.y, width: size.width, height: size.height };
    const inBounds =
      r.x >= bounds.x &&
      r.x + r.width <= bounds.x + bounds.width &&
      r.y >= bounds.y &&
      r.y + r.height <= maxY;
    if (!inBounds) continue;
    if (rectsIntersect(r, target)) continue;
    if (totalOverlapArea(r, keepClear) > 0) continue;

    const cost = totalOverlapArea(r, others);
    if (cost === 0) return c;
    if (!best || cost < best.cost) {
      best = { origin: c, cost };
    }
  }

  if (best) return best.origin;
  const fallbackX =
    right + size.width <= bounds.x + bounds.width
      ? right
      : Math.max(bounds.x, Math.min(left, bounds.x + bounds.width - size.width));
  return { x: fallbackX, y: raised };
}

// MARK: - Unified Task Rows for Board & Table Views

export interface TaskRowItem {
  readonly id: number;
  readonly step: ProjectStep;
  readonly project: Project | null;
  readonly standing: StepStanding;
  readonly label: string | null;
  readonly waitingOnNames: readonly string[];
  readonly waitingOnTitles: readonly string[];
  readonly treeIndex: number;
}

export function buildAllTaskRows(args: {
  projects: readonly Project[];
  projectDetails: Record<number, ProjectDetail>;
  looseSteps: readonly ProjectStep[];
  stepLabels: Record<number, string>;
}): TaskRowItem[] {
  const { projects, projectDetails, looseSteps, stepLabels } = args;
  const rows: TaskRowItem[] = [];
  const seen = new Set<number>();

  const projectById = new Map<number, Project>(projects.map((p) => [p.id, p]));

  for (const project of projects) {
    const detail = projectDetails[project.id];
    if (!detail) continue;

    const layout = computeFlowLayoutResult(detail, {
      includeGeometry: false,
      labels: stepLabels,
    });
    const nodeById = new Map(layout.nodes.map((n) => [n.stepId, n]));
    const readingPos = new Map(layout.readingOrder.map((id, idx) => [id, idx]));
    const titleById = new Map<number, string>();
    for (const ext of detail.external) titleById.set(ext.id, ext.title);
    for (const s of detail.steps) titleById.set(s.id, s.title);

    for (const step of detail.steps) {
      if (step.status === 'skipped' || seen.has(step.id)) continue;
      seen.add(step.id);

      const node = nodeById.get(step.id);
      let standing: StepStanding;
      if (node) {
        standing = node.standing;
      } else if (step.status === 'done') {
        standing = 'done';
      } else if (step.status === 'in_progress') {
        standing = 'doingNow';
      } else {
        standing = 'canStart';
      }

      const waitingOnTitles = step.after
        .map((depId) => titleById.get(depId))
        .filter((t): t is string => Boolean(t));

      rows.push({
        id: step.id,
        step,
        project: projectById.get(project.id) ?? project,
        standing,
        label: stepLabels[step.id] ?? null,
        waitingOnNames: node?.waitingOnNames ?? waitingOnTitles.map(stepShortTitle),
        waitingOnTitles,
        treeIndex: readingPos.get(step.id) ?? 10000 + step.sortOrder,
      });
    }
  }

  for (const step of looseSteps) {
    if (step.status === 'skipped' || seen.has(step.id)) continue;
    seen.add(step.id);
    const standing: StepStanding =
      step.status === 'done'
        ? 'done'
        : step.status === 'in_progress'
          ? 'doingNow'
          : 'canStart';
    rows.push({
      id: step.id,
      step,
      project: null,
      standing,
      label: stepLabels[step.id] ?? null,
      waitingOnNames: [],
      waitingOnTitles: [],
      treeIndex: 50000 + step.sortOrder,
    });
  }

  return rows;
}

// MARK: - Review-Only AI Sort & Step Planning Proposals (Zero Tools, Explicit Apply Only)

export interface ProjectPlanProposal {
  readonly projectId: number;
  readonly reason: string;
  readonly add: readonly StepLinkPair[];
  readonly remove: readonly StepLinkPair[];
}

export interface ProposedNewStep {
  readonly id: string;
  readonly title: string;
  readonly afterIds: readonly string[];
  readonly afterIndices: readonly number[];
  readonly included: boolean;
}

const PHASE_KEYWORDS: Array<{ phase: number; words: readonly string[] }> = [
  { phase: 0, words: ['pick', 'measure', 'research', 'sketch', 'moodboard', 'plan', 'visit', 'choose', 'audit', 'define', 'scope', 'buy', 'order'] },
  { phase: 1, words: ['design', 'block', 'draft', 'print', 'mount', 'wire', 'write', 'draw', 'script', 'build', 'create', 'make', 'implement', 'code'] },
  { phase: 2, words: ['calibrate', 'test', 'playtest', 'review', 'proof', 'edit', 'polish', 'refine', 'check', 'verify', 'qa'] },
  { phase: 3, words: ['ship', 'launch', 'hand', 'deliver', 'submit', 'publish', 'release', 'send', 'pick up'] },
];

function inferStepPhase(title: string): number {
  const lower = title.toLowerCase();
  for (const entry of PHASE_KEYWORDS) {
    if (entry.words.some((w) => lower.includes(w))) return entry.phase;
  }
  return 1;
}

/**
 * Generates a review-only dependency optimization proposal for an open project tree.
 * Never mutates state — caller renders a preview overlay and only writes when the user explicitly clicks Apply.
 */
export function proposeProjectSort(detail: ProjectDetail): ProjectPlanProposal {
  const openSteps = detail.steps.filter((s) => !s.isIdea && s.status !== 'done' && s.status !== 'skipped');
  const layout = computeFlowLayoutResult(detail, { includeGeometry: false });

  const add: StepLinkPair[] = [];
  const remove: StepLinkPair[] = [];

  // 1. Flag redundant transitive links already implied by longer paths
  for (const link of layout.links) {
    if (link.isImplied) {
      remove.push({ fromStepId: link.fromStepId, toStepId: link.toStepId });
    }
  }

  // 2. Suggest sequencing for disconnected open steps using phase heuristics while guaranteeing zero cycles
  const simulated = detail.steps.map((s) => ({ ...s, after: [...s.after] }));
  const goalStep = layout.goalId ? simulated.find((s) => s.id === layout.goalId) : null;

  const hasDependents = (id: number): boolean =>
    simulated.some((s) => !s.isIdea && s.status !== 'skipped' && s.after.includes(id));

  // Connect isolated open steps into the flow before the goal or after an earlier-phase step
  const orderedOpen = [...openSteps].sort((a, b) => {
    const pa = inferStepPhase(a.title);
    const pb = inferStepPhase(b.title);
    return pa !== pb ? pa - pb : a.sortOrder - b.sortOrder;
  });

  for (const step of orderedOpen) {
    if (add.length >= 3) break;
    if (step.id === goalStep?.id) continue;

    // If step has no incoming and no outgoing links inside the project, link it naturally into the flow
    const simStep = simulated.find((s) => s.id === step.id);
    if (!simStep) continue;
    const isIsolated = simStep.after.length === 0 && !hasDependents(step.id);

    if (isIsolated && goalStep && goalStep.id !== step.id) {
      const verdict = planStepMove(goalStep.id, step.id, simulated);
      if (verdict.allowed || (verdict.reason === 'unchanged' && !goalStep.after.includes(step.id))) {
        if (!goalStep.after.includes(step.id)) {
          add.push({ fromStepId: step.id, toStepId: goalStep.id });
          goalStep.after.push(step.id);
          continue;
        }
      }
    }

    // If a higher-phase open step has no dependency on an earlier-phase unlinked step
    const myPhase = inferStepPhase(step.title);
    if (simStep.after.length === 0 && myPhase > 0) {
      const candidate = orderedOpen.find(
        (other) =>
          other.id !== step.id &&
          other.id !== goalStep?.id &&
          inferStepPhase(other.title) < myPhase &&
          !simStep.after.includes(other.id) &&
          planStepMove(step.id, other.id, simulated).allowed
      );
      if (candidate) {
        add.push({ fromStepId: candidate.id, toStepId: step.id });
        simStep.after.push(candidate.id);
      }
    }
  }

  // If still nothing to add/remove and there are >= 2 independent open steps with no links, sequence by phase
  if (add.length === 0 && remove.length === 0 && orderedOpen.length >= 2) {
    const sinkWithoutGoal = orderedOpen.find(
      (s) => s.id !== goalStep?.id && !hasDependents(s.id)
    );
    if (sinkWithoutGoal && goalStep && !goalStep.after.includes(sinkWithoutGoal.id)) {
      const check = planStepMove(goalStep.id, sinkWithoutGoal.id, simulated);
      if (check.allowed) {
        add.push({ fromStepId: sinkWithoutGoal.id, toStepId: goalStep.id });
      }
    }
  }

  let reason: string;
  if (add.length === 0 && remove.length === 0) {
    reason = 'This flow is already cleanly ordered — every parallel line leads cleanly into the goal.';
  } else if (remove.length > 0 && add.length > 0) {
    reason = 'Clears redundant shortcut links and ties loose work into the critical path toward your goal.';
  } else if (remove.length > 0) {
    reason = 'Removes shortcut links already implied by longer chains so the graph reads more cleanly.';
  } else {
    reason = 'Sequences unlinked steps in build-then-verify order so what unblocks the most runs first.';
  }

  return { projectId: detail.project.id, reason, add, remove };
}

export function formatProposalChangesSummary(proposal: ProjectPlanProposal): string {
  const parts: string[] = [];
  if (proposal.add.length > 0) {
    parts.push(`${proposal.add.length} ${proposal.add.length === 1 ? 'new link' : 'new links'}`);
  }
  if (proposal.remove.length > 0) {
    parts.push(
      `${proposal.remove.length} ${proposal.remove.length === 1 ? 'link taken away' : 'links taken away'}`
    );
  }
  if (parts.length === 0) return 'No dependency changes needed.';
  return `${parts.join(', ')}. Accent lines are new; faded ones go.`;
}

/**
 * Generates editable, review-only step suggestions for a new project (never auto-creates).
 */
export function proposeProjectSteps(name: string, goal: string): ProposedNewStep[] {
  const text = `${name} ${goal}`.toLowerCase();
  const templates: Array<{ match: readonly string[]; steps: Array<{ title: string; after: number[] }> }> = [
    {
      match: ['robot', 'hardware', 'arduino', 'pi', 'build', 'shelf', 'shelves', 'wood', 'circuit'],
      steps: [
        { title: 'Measure constraints and list parts', after: [] },
        { title: 'Order components and materials', after: [0] },
        { title: 'Fabricate or prep the frame', after: [1] },
        { title: 'Wire and assemble core mechanisms', after: [1] },
        { title: 'Calibrate and run end-to-end test', after: [2, 3] },
        { title: goal.trim() || `Finish ${name.trim()}`, after: [4] },
      ],
    },
    {
      match: ['game', 'level', 'playtest', 'unity', 'godot', 'roblox'],
      steps: [
        { title: 'Sketch core loop and map layout', after: [] },
        { title: 'Block out playable prototype', after: [0] },
        { title: 'Implement key mechanics and pickups', after: [1] },
        { title: 'Polish art, sound, and UI feedback', after: [1] },
        { title: 'Run playtest and fix rough edges', after: [2, 3] },
        { title: goal.trim() || `Ship ${name.trim()}`, after: [4] },
      ],
    },
    {
      match: ['brand', 'rebrand', 'logo', 'design', 'zine', 'poster', 'photo', 'shoot'],
      steps: [
        { title: 'Gather references and build moodboard', after: [] },
        { title: 'Explore initial concepts and directions', after: [0] },
        { title: 'Refine chosen direction and typography', after: [1] },
        { title: 'Prepare print and digital proofs', after: [2] },
        { title: goal.trim() || `Deliver final ${name.trim()} files`, after: [3] },
      ],
    },
    {
      match: ['app', 'web', 'site', 'api', 'software', 'code', 'launch', 'startup'],
      steps: [
        { title: 'Define scope and user flows', after: [] },
        { title: 'Design key screens and data model', after: [0] },
        { title: 'Build core backend and persistence', after: [1] },
        { title: 'Build interactive frontend views', after: [1] },
        { title: 'Test edge cases and fix regressions', after: [2, 3] },
        { title: goal.trim() || `Ship ${name.trim()}`, after: [4] },
      ],
    },
  ];

  const picked = templates.find((t) => t.match.some((kw) => text.includes(kw)))?.steps ?? [
    { title: `Clarify scope for ${name.trim() || 'the project'}`, after: [] },
    { title: 'Gather references, tools, and materials', after: [0] },
    { title: 'Complete first working milestone', after: [1] },
    { title: 'Review details and refine rough spots', after: [2] },
    { title: goal.trim() || `Wrap up ${name.trim() || 'project'}`, after: [3] },
  ];

  const stamp = Date.now();
  const ids = picked.map((_, idx) => `proposed-${idx}-${stamp}`);
  return picked.map((s, idx) => ({
    id: ids[idx]!,
    title: s.title,
    afterIds: s.after
      .map((depIdx) => ids[depIdx])
      .filter((depId): depId is string => Boolean(depId)),
    afterIndices: s.after,
    included: true,
  }));
}

/** Formats "rgba(...)" CSS helper for inline SVG fills. */
export function cssWithAlpha(c: RGBA, alpha: number): string {
  return rgbaToCss(withAlpha(c, alpha));
}
