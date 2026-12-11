// Complete horizontal & vertical topological DAG flow layout, stage collapsing, barycentre ordering, isotonic geometry, orthogonal 8px-elbow wire routing, StepMove planner, StepWords, and StepLabels (exact port of FlowLayout.swift, FlowGeometry.swift, StepMove.swift, StepWords.swift, StepLabels.swift).
import type {
  ExternalStep,
  FlowAxis,
  FlowCard,
  FlowColumn,
  FlowGeometryData,
  FlowLayoutResult,
  FlowLink,
  FlowNode,
  FlowNodeFrame,
  FlowPoint,
  FlowRect,
  FlowWire,
  ProjectDetail,
  ProjectStep,
  StepLinkPair,
  StepMoveRefusal,
  StepStanding,
} from '../types/models';

// MARK: - StepLabels (Sources/WoozyMailCore/StepLabels.swift)

export const STEP_LABEL_LIMIT = 40;

export function cleanStepLabel(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const collapsed = raw.trim().split(/\s+/).filter(Boolean).join(' ');
  if (!collapsed) return null;
  const cut =
    collapsed.length > STEP_LABEL_LIMIT
      ? collapsed.slice(0, STEP_LABEL_LIMIT).trim()
      : collapsed;
  return cut.length > 0 ? cut : null;
}

export function resolveStageLabel(
  members: number[],
  labels: Record<number | string, string | undefined>
): string | null {
  const votes = new Map<string, { count: number; lowest: number }>();
  for (const id of members) {
    const label = labels[id] ?? labels[String(id)];
    if (!label) continue;
    const prev = votes.get(label);
    votes.set(label, {
      count: (prev?.count ?? 0) + 1,
      lowest: prev ? Math.min(prev.lowest, id) : id,
    });
  }
  let bestLabel: string | null = null;
  let bestCount = -1;
  let bestLowest = Infinity;
  for (const [label, stats] of votes.entries()) {
    if (
      stats.count > bestCount ||
      (stats.count === bestCount && stats.lowest < bestLowest)
    ) {
      bestLabel = label;
      bestCount = stats.count;
      bestLowest = stats.lowest;
    }
  }
  return bestLabel;
}

// MARK: - StepWords (Sources/WoozyMailCore/StepWords.swift)

const STEP_VERBS: Record<string, string> = {
  add: 'Adding',
  approve: 'Approving',
  assemble: 'Assembling',
  book: 'Booking',
  build: 'Building',
  buy: 'Buying',
  calibrate: 'Calibrating',
  call: 'Calling',
  check: 'Checking',
  choose: 'Choosing',
  clean: 'Cleaning',
  code: 'Coding',
  cook: 'Cooking',
  create: 'Creating',
  decide: 'Deciding',
  design: 'Designing',
  draft: 'Drafting',
  draw: 'Drawing',
  edit: 'Editing',
  email: 'Emailing',
  film: 'Filming',
  finalise: 'Finalising',
  finalize: 'Finalizing',
  finish: 'Finishing',
  fix: 'Fixing',
  get: 'Getting',
  implement: 'Implementing',
  install: 'Installing',
  make: 'Making',
  measure: 'Measuring',
  mount: 'Mounting',
  order: 'Ordering',
  organise: 'Organising',
  organize: 'Organizing',
  paint: 'Painting',
  pick: 'Picking',
  plan: 'Planning',
  polish: 'Polishing',
  prepare: 'Preparing',
  print: 'Printing',
  read: 'Reading',
  record: 'Recording',
  refine: 'Refining',
  renew: 'Renewing',
  reply: 'Replying',
  research: 'Researching',
  return: 'Returning',
  review: 'Reviewing',
  send: 'Sending',
  set: 'Setting',
  ship: 'Shipping',
  shoot: 'Shooting',
  sketch: 'Sketching',
  sort: 'Sorting',
  study: 'Studying',
  submit: 'Submitting',
  test: 'Testing',
  update: 'Updating',
  wire: 'Wiring',
  write: 'Writing',
};

const DETERMINERS = new Set(['the', 'my', 'our', 'your', 'his', 'her', 'their']);
const PREPOSITIONS = new Set([
  'to',
  'for',
  'with',
  'from',
  'into',
  'onto',
  'on',
  'in',
  'at',
  'by',
  'about',
  'before',
  'after',
  'via',
  'so',
  'until',
  'using',
  'and',
  'or',
  'of',
  'then',
]);
const DOING_CUTS = new Set(
  Array.from(PREPOSITIONS).filter((w) => !['and', 'or', 'of', 'then'].includes(w))
);
const COMMON_STARTS = new Set([
  'first',
  'second',
  'third',
  'final',
  'last',
  'next',
  'new',
  'another',
  'one',
  'some',
  'all',
]);
const TRAILING_SMALL_WORDS = new Set([
  'and',
  'or',
  '&',
  'the',
  'a',
  'an',
  'of',
  'to',
  'for',
  'with',
]);

function isPlainWord(w: string): boolean {
  return /^[a-zA-Z][a-z'-]*$/.test(w);
}

function ingForm(word: string): string {
  if (word.endsWith('ing')) return word;
  if (word.endsWith('e') && !word.endsWith('ee') && word.length > 2) {
    return `${word.slice(0, -1)}ing`;
  }
  return `${word}ing`;
}

function capWords(words: string[], ellipsis = false): string {
  if (words.length <= 5) return words.join(' ');
  const kept = words.slice(0, 5);
  while (kept.length > 1 && TRAILING_SMALL_WORDS.has(kept[kept.length - 1].toLowerCase())) {
    kept.pop();
  }
  return kept.join(' ') + (ellipsis ? '…' : '');
}

export function stepShortTitle(title: string): string {
  let clause = title;
  let endsAtColon = false;
  const marks = ['(', ',', ':', ';', ' - ', ' – ', ' — '];
  let earliestIdx = Infinity;
  let earliestMark = '';
  for (const mark of marks) {
    const idx = title.indexOf(mark);
    if (idx > 0 && idx < earliestIdx) {
      earliestIdx = idx;
      earliestMark = mark;
    }
  }
  if (earliestIdx < Infinity) {
    clause = title.slice(0, earliestIdx);
    endsAtColon = earliestMark === ':';
  }
  const words = clause.trim().split(/\s+/).filter(Boolean);
  while (words.length > 0 && /[.!?,;:]$/.test(words[words.length - 1])) {
    const trimmed = words[words.length - 1].slice(0, -1);
    if (!trimmed) words.pop();
    else words[words.length - 1] = trimmed;
  }
  if (words.length === 0) return '';

  const first = words[0];
  const verb = STEP_VERBS[first.toLowerCase()];
  if (words.length >= 3 && verb && /^\d+$/.test(words[1])) {
    words.splice(0, 2, 'the');
  } else if (words.length >= 3 && verb && DETERMINERS.has(words[1].toLowerCase())) {
    words.shift();
    words[0] = words[0].toLowerCase();
  } else if (verb && isPlainWord(first)) {
    words[0] = verb.toLowerCase();
  } else if (words.length === 1 && endsAtColon && isPlainWord(first)) {
    words[0] = ingForm(first.toLowerCase());
  } else if (isPlainWord(first) && COMMON_STARTS.has(first.toLowerCase())) {
    words[0] = first.toLowerCase();
  }

  let cut = words;
  if (cut.length > 2) {
    const p = cut.findIndex((w, i) => i >= 2 && PREPOSITIONS.has(w.toLowerCase()));
    if (p !== -1) cut = cut.slice(0, p);
  }
  return capWords(cut, false);
}

export function stepAfterText(shorts: string[]): string {
  const parts = shorts.filter((s) => s.length > 0);
  if (parts.length === 0) return 'After';
  if (parts.length === 1) return `After ${parts[0]}`;
  if (parts.length === 2) return `After ${parts[0]} and ${parts[1]}`;
  return `After ${parts[0]} and ${parts.length - 1} more`;
}

export function stepDoingText(title: string): string {
  let words = title.trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return '';
  const first = words[0];
  const ing = STEP_VERBS[first.toLowerCase()];
  if (ing && (isPlainWord(first) || first === first.toLowerCase())) {
    words[0] = ing;
    if (words.length > 2) {
      const p = words.findIndex((w, i) => i >= 2 && DOING_CUTS.has(w.toLowerCase()));
      if (p !== -1) words = words.slice(0, p);
    }
  }
  return capWords(words, true);
}

export function formatWhereItsAt(
  nowTitle: string | null | undefined,
  canStart: number,
  waitingOn: string | null | undefined
): string {
  if (nowTitle && nowTitle.trim().length > 0) {
    const doing = stepDoingText(nowTitle);
    return canStart > 0 ? `${doing}, ${canStart} more can start` : doing;
  }
  if (canStart > 0) {
    return canStart === 1 ? '1 step can start' : `${canStart} steps can start`;
  }
  if (waitingOn) return `Waiting on ${waitingOn}`;
  return 'Everything is waiting';
}

// MARK: - StepMove Planner (Sources/WoozyMailCore/StepMove.swift)

export const STEP_MOVE_REFUSAL_WORDS: Record<StepMoveRefusal, string> = {
  notOpen: 'Only an open step can move',
  itself: 'Drop it on another step',
  loop: 'This step waits on it already',
  unchanged: 'Already there',
  notOnTree: 'Not a step on this tree',
};

export type StepMoveVerdict =
  | { allowed: true; add: StepLinkPair[]; remove: StepLinkPair[] }
  | { allowed: false; reason: StepMoveRefusal; words: string };

function isStepOpen(step: ProjectStep): boolean {
  return step.status === 'todo' || step.status === 'in_progress';
}

function stepWaitsOn(
  taskId: number,
  otherId: number,
  stepMap: Map<number, ProjectStep>
): boolean {
  const seen = new Set<number>();
  const stack = [taskId];
  while (stack.length > 0) {
    const current = stack.pop()!;
    const deps = stepMap.get(current)?.after ?? [];
    for (const before of deps) {
      if (before === otherId) return true;
      if (!seen.has(before)) {
        seen.add(before);
        stack.push(before);
      }
    }
  }
  return false;
}

/** Exact port of `StepMove.plan(moving:after:steps:)`. */
export function planStepMove(
  movingId: number,
  afterTargetId: number | null,
  steps: ProjectStep[]
): StepMoveVerdict {
  const step = steps.find((s) => s.id === movingId);
  if (movingId <= 0 || !step || !isStepOpen(step) || step.isIdea) {
    return { allowed: false, reason: 'notOpen', words: STEP_MOVE_REFUSAL_WORDS.notOpen };
  }
  const onTree = new Map<number, ProjectStep>();
  const all = new Map<number, ProjectStep>();
  for (const s of steps) {
    if (!all.has(s.id)) all.set(s.id, s);
    if (!s.isIdea && s.status !== 'skipped' && !onTree.has(s.id)) onTree.set(s.id, s);
  }
  const mine = step.after.filter((id) => all.has(id));
  const uniqueIds = (ids: number[]): number[] => Array.from(new Set(ids));

  if (afterTargetId !== null) {
    if (afterTargetId === movingId) {
      return { allowed: false, reason: 'itself', words: STEP_MOVE_REFUSAL_WORDS.itself };
    }
    if (afterTargetId <= 0 || !onTree.has(afterTargetId)) {
      return { allowed: false, reason: 'notOnTree', words: STEP_MOVE_REFUSAL_WORDS.notOnTree };
    }
    if (stepWaitsOn(afterTargetId, movingId, all)) {
      return { allowed: false, reason: 'loop', words: STEP_MOVE_REFUSAL_WORDS.loop };
    }
    if (mine.length === 1 && mine[0] === afterTargetId) {
      return { allowed: false, reason: 'unchanged', words: STEP_MOVE_REFUSAL_WORDS.unchanged };
    }
    const remove = uniqueIds(mine.filter((d) => d !== afterTargetId)).map((d) => ({
      fromStepId: d,
      toStepId: movingId,
    }));
    const add = mine.includes(afterTargetId)
      ? []
      : [{ fromStepId: afterTargetId, toStepId: movingId }];
    return { allowed: true, add, remove };
  }

  if (mine.length === 0) {
    return { allowed: false, reason: 'unchanged', words: STEP_MOVE_REFUSAL_WORDS.unchanged };
  }
  return {
    allowed: true,
    add: [],
    remove: uniqueIds(mine).map((d) => ({ fromStepId: d, toStepId: movingId })),
  };
}

// MARK: - Internal Slot & CardLink Representation (FlowLayout.swift)

type Slot =
  | { kind: 'card'; cardId: string; key: string }
  | { kind: 'pass'; linkId: string; col: number; key: string };

interface InternalCardLink {
  id: string;
  from: string;
  to: string;
  done: boolean;
  isGhost: boolean;
  steps: Array<{ task: number; after: number }>;
}

function cardSlot(cardId: string): Slot {
  return { kind: 'card', cardId, key: `C:${cardId}` };
}

function passSlot(linkId: string, col: number): Slot {
  return { kind: 'pass', linkId, col, key: `P:${linkId}@${col}` };
}

function computeGapPieces(
  columns: Slot[][],
  links: InternalCardLink[],
  columnOf: (cardId: string) => number
): Array<Array<[Slot, Slot]>> {
  const out: Array<Array<[Slot, Slot]>> = Array.from(
    { length: Math.max(columns.length - 1, 0) },
    () => []
  );
  for (const link of links) {
    const a = columnOf(link.from);
    const b = columnOf(link.to);
    if (b <= a) continue;
    let prev = cardSlot(link.from);
    for (let col = a + 1; col <= b; col += 1) {
      const next = col === b ? cardSlot(link.to) : passSlot(link.id, col);
      out[col - 1].push([prev, next]);
      prev = next;
    }
  }
  return out;
}

function countGapCrossings(
  pieces: Array<[Slot, Slot]>,
  leftPos: Map<string, number>,
  rightPos: Map<string, number>
): number {
  let count = 0;
  for (let i = 0; i < pieces.length; i += 1) {
    const a0 = leftPos.get(pieces[i][0].key)!;
    const a1 = rightPos.get(pieces[i][1].key)!;
    for (let j = i + 1; j < pieces.length; j += 1) {
      const b0 = leftPos.get(pieces[j][0].key)!;
      const b1 = rightPos.get(pieces[j][1].key)!;
      if ((a0 < b0 && a1 > b1) || (a0 > b0 && a1 < b1)) {
        count += 1;
      }
    }
  }
  return count;
}

/** Exact port of `FlowLayout.order(_:links:columnOf:)` 6-sweep barycentre ordering. */
function orderSlotsBarycentre(
  start: Slot[][],
  links: InternalCardLink[],
  columnOf: (cardId: string) => number
): Slot[][] {
  if (start.length <= 1) return start;
  const gaps = computeGapPieces(start, links, columnOf);

  const placesOf = (cols: Slot[][]): Array<Map<string, number>> =>
    cols.map((col) => {
      const map = new Map<string, number>();
      col.forEach((slot, idx) => map.set(slot.key, idx));
      return map;
    });

  const totalCrossings = (cols: Slot[][]): number => {
    const places = placesOf(cols);
    let total = 0;
    for (let g = 0; g < gaps.length; g += 1) {
      total += countGapCrossings(gaps[g], places[g], places[g + 1]);
    }
    return total;
  };

  const before = new Map<string, string[]>();
  const after = new Map<string, string[]>();
  for (const gap of gaps) {
    for (const [l, r] of gap) {
      const a = after.get(l.key) ?? [];
      a.push(r.key);
      after.set(l.key, a);
      const b = before.get(r.key) ?? [];
      b.push(l.key);
      before.set(r.key, b);
    }
  }

  const current = start.map((col) => [...col]);

  const sweep = (colIdx: number, neighbours: Map<string, string[]>, refIdx: number): void => {
    const ref = placesOf(current)[refIdx];
    const here = current[colIdx];
    const keyed = here.map((slot, i) => {
      const ns = (neighbours.get(slot.key) ?? [])
        .map((k) => ref.get(k))
        .filter((v): v is number => v !== undefined);
      const bary = ns.length === 0 ? i : ns.reduce((s, v) => s + v, 0) / ns.length;
      return { bary, i, slot };
    });
    keyed.sort((a, b) => (a.bary !== b.bary ? a.bary - b.bary : a.i - b.i));
    current[colIdx] = keyed.map((k) => k.slot);
  };

  for (let col = 1; col < current.length; col += 1) {
    sweep(col, before, col - 1);
  }

  let bestScore = totalCrossings(current);
  let bestSlots = current.map((col) => [...col]);

  for (let pass = 0; pass < 6; pass += 1) {
    for (let col = current.length - 2; col >= 0; col -= 1) {
      sweep(col, after, col + 1);
    }
    for (let col = 1; col < current.length; col += 1) {
      sweep(col, before, col - 1);
    }
    const score = totalCrossings(current);
    if (score < bestScore) {
      bestScore = score;
      bestSlots = current.map((col) => [...col]);
    }
    if (score === 0) break;
  }

  return bestSlots;
}

// MARK: - FlowMetrics & Geometry Engine (FlowGeometry.swift)

export interface FlowMetrics {
  padding: number;
  minCardWidth: number;
  maxCardWidth: number;
  columnGap: number;
  rowGap: number;
  passGap: number;
  passSpacing: number;
  channelSpacing: number;
  channelMargin: number;
  portOffset: number;
  stageTop: number;
  stageHeader: number;
  stageRow: number;
  stageBottom: number;
  stageLimit: number;
  stageShown: number;
  elbowRadius: number;
}

export const DEFAULT_FLOW_METRICS: FlowMetrics = {
  padding: 40,
  minCardWidth: 240,
  maxCardWidth: 296,
  columnGap: 68,
  rowGap: 22,
  passGap: 18,
  passSpacing: 12,
  channelSpacing: 12,
  channelMargin: 24,
  portOffset: 22,
  stageTop: 11,
  stageHeader: 22,
  stageRow: 38,
  stageBottom: 8,
  stageLimit: 4,
  stageShown: 3,
  elbowRadius: 8,
};

export interface StageShape {
  folded: boolean;
  rows: number[];
  toggle: { kind: 'more'; hidden: number } | { kind: 'fewer' } | null;
}

export function computeStageShape(
  card: FlowCard,
  isOpen: boolean,
  metrics: FlowMetrics = DEFAULT_FLOW_METRICS
): StageShape {
  const all = card.stepIds;
  if (card.isDone && !isOpen) {
    return { folded: true, rows: [], toggle: null };
  }
  if (all.length > metrics.stageLimit) {
    return isOpen
      ? { folded: false, rows: all, toggle: { kind: 'fewer' } }
      : {
          folded: false,
          rows: all.slice(0, metrics.stageShown),
          toggle: { kind: 'more', hidden: all.length - metrics.stageShown },
        };
  }
  return {
    folded: false,
    rows: all,
    toggle: card.isDone ? { kind: 'fewer' } : null,
  };
}

export function stageCardHeight(
  shape: StageShape,
  metrics: FlowMetrics = DEFAULT_FLOW_METRICS
): number {
  const lines = shape.rows.length + (shape.toggle ? 1 : 0);
  return (
    metrics.stageTop +
    metrics.stageHeader +
    lines * metrics.stageRow +
    (lines > 0 ? metrics.stageBottom : metrics.stageTop)
  );
}

function estimateCardHeight(
  card: FlowCard,
  cardWidth: number,
  stepById: Map<number, ProjectStep>,
  nodeById: Map<number, FlowNode>
): number {
  if (card.kind === 'outside') return 56;
  if (card.kind === 'stage') return 88;
  const id = card.stepIds[0];
  const step = id !== undefined ? stepById.get(id) : undefined;
  const node = id !== undefined ? nodeById.get(id) : undefined;
  if (!step || !node) return 64;
  const charsPerLine = Math.max(18, Math.floor((cardWidth - 44) / 7.5));
  const titleLines = Math.max(1, Math.ceil(step.title.length / charsPerLine));
  const hasMeta =
    step.dueDate !== null ||
    node.isGoal ||
    node.standing === 'doingNow' ||
    node.waitingOnNames.length > 0;
  return 34 + titleLines * 20 + (hasMeta ? 20 : 0);
}

/** Weighted isotonic regression (Pool Adjacent Violators Algorithm). */
export function weightedIsotonic(values: number[], weights: number[]): number[] {
  const blocks: Array<{ value: number; weight: number; count: number }> = [];
  for (let i = 0; i < values.length; i += 1) {
    blocks.push({ value: values[i], weight: weights[i], count: 1 });
    while (
      blocks.length > 1 &&
      blocks[blocks.length - 2].value > blocks[blocks.length - 1].value
    ) {
      const b = blocks.pop()!;
      const a = blocks.pop()!;
      const weight = a.weight + b.weight;
      blocks.push({
        value: (a.value * a.weight + b.value * b.weight) / weight,
        weight,
        count: a.count + b.count,
      });
    }
  }
  const out: number[] = [];
  for (const blk of blocks) {
    for (let k = 0; k < blk.count; k += 1) out.push(blk.value);
  }
  return out;
}

/** Removes redundant duplicate and collinear intermediate points. */
export function simplifyOrthogonalPoints(points: FlowPoint[]): FlowPoint[] {
  const out: FlowPoint[] = [];
  for (const p of points) {
    const last = out[out.length - 1];
    if (last && Math.abs(last.x - p.x) < 0.01 && Math.abs(last.y - p.y) < 0.01) {
      continue;
    }
    if (out.length >= 2) {
      const a = out[out.length - 2];
      const b = out[out.length - 1];
      const sameX = Math.abs(a.x - b.x) < 0.01 && Math.abs(b.x - p.x) < 0.01;
      const sameY = Math.abs(a.y - b.y) < 0.01 && Math.abs(b.y - p.y) < 0.01;
      if (sameX || sameY) {
        out[out.length - 1] = p;
        continue;
      }
    }
    out.push(p);
  }
  return out;
}

/**
 * Converts an orthogonal polyline into a crisp SVG path string with rounded 8px elbows
 * (`Q` quadratic Bezier corners clamped to half the shorter adjacent segment).
 */
export function buildRoundedElbowPath(points: FlowPoint[], radius = 8): string {
  const pts = simplifyOrthogonalPoints(points);
  if (pts.length === 0) return '';
  if (pts.length === 1) return `M ${pts[0].x} ${pts[0].y}`;
  if (pts.length === 2) {
    return `M ${pts[0].x} ${pts[0].y} L ${pts[1].x} ${pts[1].y}`;
  }

  const fmt = (n: number): string => {
    const rounded = Math.round(n * 100) / 100;
    return String(rounded);
  };

  const cmds: string[] = [`M ${fmt(pts[0].x)} ${fmt(pts[0].y)}`];
  for (let i = 1; i < pts.length - 1; i += 1) {
    const prev = pts[i - 1];
    const curr = pts[i];
    const next = pts[i + 1];

    const dx1 = curr.x - prev.x;
    const dy1 = curr.y - prev.y;
    const len1 = Math.hypot(dx1, dy1);

    const dx2 = next.x - curr.x;
    const dy2 = next.y - curr.y;
    const len2 = Math.hypot(dx2, dy2);

    const r = Math.min(radius, len1 / 2, len2 / 2);
    if (r <= 0.1 || len1 < 0.1 || len2 < 0.1) {
      cmds.push(`L ${fmt(curr.x)} ${fmt(curr.y)}`);
      continue;
    }

    const ax = curr.x - (dx1 / len1) * r;
    const ay = curr.y - (dy1 / len1) * r;
    const bx = curr.x + (dx2 / len2) * r;
    const by = curr.y + (dy2 / len2) * r;

    cmds.push(`L ${fmt(ax)} ${fmt(ay)}`);
    cmds.push(`Q ${fmt(curr.x)} ${fmt(curr.y)} ${fmt(bx)} ${fmt(by)}`);
  }

  const last = pts[pts.length - 1];
  cmds.push(`L ${fmt(last.x)} ${fmt(last.y)}`);
  return cmds.join(' ');
}

function groupGapBuses(pieces: Array<[Slot, Slot]>, links: InternalCardLink[]): number[][] {
  const parent = pieces.map((_, idx) => idx);
  const root = (i: number): number => (parent[i] === i ? i : root(parent[i]));

  for (let i = 0; i < pieces.length; i += 1) {
    for (let j = i + 1; j < pieces.length; j += 1) {
      if (links[i].isGhost === links[j].isGhost && !links[i].isGhost) {
        if (pieces[i][0].key === pieces[j][0].key || pieces[i][1].key === pieces[j][1].key) {
          parent[root(j)] = root(i);
        }
      }
    }
  }

  const groups = new Map<number, number[]>();
  for (let i = 0; i < pieces.length; i += 1) {
    const r = root(i);
    const list = groups.get(r) ?? [];
    list.push(i);
    groups.set(r, list);
  }

  const out: number[][] = [];
  const sortedKeys = Array.from(groups.keys()).sort((a, b) => a - b);
  for (const key of sortedKeys) {
    const members = groups.get(key)!;
    const lefts = new Set(members.map((idx) => pieces[idx][0].key));
    const rights = new Set(members.map((idx) => pieces[idx][1].key));
    if (members.length === lefts.size * rights.size) {
      out.push(members);
    } else {
      const byRight = new Map<string, number[]>();
      const order: string[] = [];
      for (const idx of members) {
        const rk = pieces[idx][1].key;
        if (!byRight.has(rk)) {
          order.push(rk);
          byRight.set(rk, []);
        }
        byRight.get(rk)!.push(idx);
      }
      for (const rk of order) {
        out.push(byRight.get(rk)!);
      }
    }
  }
  return out;
}

interface BusSpan {
  lo: number;
  hi: number;
  lefts: Set<number>;
  rights: Set<number>;
  straight: boolean;
}

function orderGapChannels(spans: BusSpan[]): number[] {
  const indices = spans.map((_, i) => i);
  const minSet = (s: Set<number>): number => Math.min(...Array.from(s));
  const start = [...indices].sort((a, b) => {
    const ra = minSet(spans[a].rights);
    const rb = minSet(spans[b].rights);
    if (ra !== rb) return ra - rb;
    if (spans[a].lo !== spans[b].lo) return spans[a].lo - spans[b].lo;
    return a - b;
  });

  const hit = (y: number, o: BusSpan, ownSide: Set<number>): number => {
    if (y > o.lo + 0.5 && y < o.hi - 0.5) return 1;
    if (Math.abs(y - o.lo) <= 0.5 || Math.abs(y - o.hi) <= 0.5) {
      return ownSide.has(y) ? 0 : 1000;
    }
    return 0;
  };

  const intersects = (a: Set<number>, b: Set<number>): boolean => {
    for (const v of a) {
      if (b.has(v)) return true;
    }
    return false;
  };

  const cost = (order: number[]): number => {
    const place = new Map<number, number>();
    order.forEach((b, k) => place.set(b, k));
    let total = 0;
    for (let i = 0; i < spans.length; i += 1) {
      const s = spans[i];
      for (let j = 0; j < spans.length; j += 1) {
        const o = spans[j];
        if (j === i || o.straight) continue;
        const pj = place.get(j)!;
        const pi = place.get(i)!;
        const oLeft = s.straight || pj < pi;
        const oRight = s.straight || pj > pi;
        if (oLeft) {
          for (const yy of s.lefts) total += hit(yy, o, o.lefts);
        }
        if (oRight) {
          for (const yy of s.rights) total += hit(yy, o, o.rights);
        }
        if (!s.straight) {
          if (pj < pi && intersects(s.lefts, o.rights)) total += 1000;
          if (pj > pi && intersects(s.rights, o.lefts)) total += 1000;
        }
      }
    }
    return total;
  };

  const channels = start.filter((i) => !spans[i].straight);
  const straight = start.filter((i) => spans[i].straight);
  let bestCost = cost(start);
  let bestOrder = [...channels];

  if (channels.length <= 6) {
    const permute = (done: number[], left: number[]): void => {
      if (left.length === 0) {
        const c = cost([...done, ...straight]);
        if (c < bestCost) {
          bestCost = c;
          bestOrder = [...done];
        }
        return;
      }
      for (let i = 0; i < left.length; i += 1) {
        const nextLeft = [...left.slice(0, i), ...left.slice(i + 1)];
        permute([...done, left[i]], nextLeft);
      }
    };
    permute([], channels);
  } else {
    let order = [...channels];
    let improved = true;
    while (improved) {
      improved = false;
      for (let i = 0; i < order.length; i += 1) {
        for (let j = i + 1; j < order.length; j += 1) {
          const next = [...order];
          [next[i], next[j]] = [next[j], next[i]];
          const c = cost([...next, ...straight]);
          if (c < bestCost) {
            bestCost = c;
            bestOrder = next;
            order = next;
            improved = true;
          }
        }
      }
    }
  }

  return [...bestOrder, ...straight];
}

// MARK: - Main Public FlowLayout + Geometry Entry Point

export interface FlowLayoutOptions {
  axis?: FlowAxis;
  labels?: Record<number | string, string | undefined>;
  includeGeometry?: boolean;
  availableWidth?: number;
  openStages?: Set<string> | string[];
  ghosts?: Array<{ task: number; after: number }>;
  metrics?: Partial<FlowMetrics>;
}

/**
 * Computes the complete `FlowLayoutResult` (columns, stage cards, topological nodes, links,
 * outside stubs, reading order, whereItsAt, and full horizontal OR vertical orthogonal geometry
 * with 8px rounded elbow SVG paths).
 */
export function computeFlowLayoutResult(
  detail: ProjectDetail,
  options: FlowLayoutOptions = {}
): FlowLayoutResult {
  const axis: FlowAxis = options.axis ?? 'horizontal';
  const labels = options.labels ?? {};
  const includeGeometry = options.includeGeometry ?? true;
  const availableWidth = Math.max(options.availableWidth ?? 1200, 320);
  const openStageSet = new Set<string>(options.openStages ?? []);
  const ghosts = options.ghosts ?? [];
  const metrics: FlowMetrics = { ...DEFAULT_FLOW_METRICS, ...options.metrics };

  const allSteps = detail.steps;
  const external = detail.external;

  const known = new Map<number, { title: string; status: ProjectStep['status'] }>();
  const externalById = new Map<number, ExternalStep>();
  for (const e of external) {
    known.set(e.id, { title: e.title, status: e.status });
    if (!externalById.has(e.id)) externalById.set(e.id, e);
  }
  const allStepIdSet = new Set<number>();
  for (const s of allSteps) {
    known.set(s.id, { title: s.title, status: s.status });
    allStepIdSet.add(s.id);
  }

  const drawn = new Map<number, ProjectStep>();
  for (const s of allSteps) {
    if (!s.isIdea && s.status !== 'skipped' && !drawn.has(s.id)) {
      drawn.set(s.id, s);
    }
  }
  const ids = Array.from(drawn.keys()).sort((a, b) => a - b);
  const byOrder = (a: number, b: number): number => {
    const x = drawn.get(a)!;
    const y = drawn.get(b)!;
    return x.sortOrder !== y.sortOrder ? x.sortOrder - y.sortOrder : a - b;
  };

  // 1. Direct dependencies within drawn steps; break cycles deterministically in ascending ID order.
  const deps = new Map<number, number[]>();
  for (const id of ids) {
    const seen = new Set<number>();
    const list: number[] = [];
    for (const d of drawn.get(id)!.after) {
      if (d !== id && drawn.has(d) && !seen.has(d)) {
        seen.add(d);
        list.push(d);
      }
    }
    list.sort((a, b) => a - b);
    deps.set(id, list);
  }

  const ignored: Array<{ task: number; after: number }> = [];
  const mark = new Map<number, number>();
  const visit = (n: number): void => {
    mark.set(n, 1);
    const kept: number[] = [];
    for (const d of deps.get(n)!) {
      if (mark.get(d) === 1) {
        ignored.push({ task: n, after: d });
        continue;
      }
      kept.push(d);
      if (!mark.has(d)) visit(d);
    }
    deps.set(n, kept);
    mark.set(n, 2);
  };
  for (const id of ids) {
    if (!mark.has(id)) visit(id);
  }

  // 2. Transitive reduction -> impliedLinks
  const ancestorCache = new Map<number, Set<number>>();
  const ancestorsOf = (n: number): Set<number> => {
    const cached = ancestorCache.get(n);
    if (cached) return cached;
    const all = new Set<number>();
    for (const d of deps.get(n)!) {
      all.add(d);
      for (const a of ancestorsOf(d)) all.add(a);
    }
    ancestorCache.set(n, all);
    return all;
  };

  const implied: Array<{ task: number; after: number }> = [];
  const impliedKeys = new Set<string>();
  for (const id of ids) {
    const direct = deps.get(id)!;
    const kept: number[] = [];
    for (const d of direct) {
      const redundant = direct.some((other) => other !== d && ancestorsOf(other).has(d));
      if (redundant) {
        implied.push({ task: id, after: d });
        impliedKeys.add(`${id}:${d}`);
      } else {
        kept.push(d);
      }
    }
    deps.set(id, kept);
  }

  const dependents = new Map<number, number[]>();
  for (const id of ids) dependents.set(id, []);
  for (const id of ids) {
    for (const d of deps.get(id)!) {
      dependents.get(d)!.push(id);
    }
  }
  for (const id of ids) dependents.get(id)!.sort((a, b) => a - b);

  // External dependencies (outside stubs)
  const outsideOf = new Map<number, number[]>();
  for (const id of ids) {
    const seen = new Set<number>();
    const list: number[] = [];
    for (const e of drawn.get(id)!.after) {
      if (!drawn.has(e) && externalById.has(e) && !allStepIdSet.has(e) && !seen.has(e)) {
        seen.add(e);
        list.push(e);
      }
    }
    list.sort((a, b) => a - b);
    outsideOf.set(id, list);
  }

  // 3. Kahn topological sort + longest-path depth & chain length
  const indegree = new Map<number, number>();
  const ready: number[] = [];
  for (const id of ids) {
    const deg = deps.get(id)!.length;
    indegree.set(id, deg);
    if (deg === 0) ready.push(id);
  }
  const topo: number[] = [];
  while (ready.length > 0) {
    ready.sort(byOrder);
    const n = ready.shift()!;
    topo.push(n);
    for (const m of dependents.get(n)!) {
      const nextDeg = indegree.get(m)! - 1;
      indegree.set(m, nextDeg);
      if (nextDeg === 0) ready.push(m);
    }
  }

  const depth = new Map<number, number>();
  const chain = new Map<number, number>();
  for (const n of topo) {
    const ds = deps.get(n)!;
    depth.set(n, ds.length === 0 ? 0 : Math.max(...ds.map((d) => depth.get(d)! + 1)));
    chain.set(n, 1 + (ds.length === 0 ? 0 : Math.max(...ds.map((d) => chain.get(d)!))));
  }

  const shift = ids.some((id) => depth.get(id) === 0 && outsideOf.get(id)!.length > 0) ? 1 : 0;
  const column = new Map<number, number>();
  for (const id of ids) column.set(id, (depth.get(id) ?? 0) + shift);

  // 4. Goal selection
  const sinks = ids.filter((id) => dependents.get(id)!.length === 0);
  const openSinks = sinks.filter((id) => isStepOpen(drawn.get(id)!));
  const goalCandidates = openSinks.length > 0 ? openSinks : sinks;
  goalCandidates.sort((a, b) => {
    const ca = chain.get(a)!;
    const cb = chain.get(b)!;
    if (ca !== cb) return cb - ca;
    const sa = drawn.get(a)!.sortOrder;
    const sb = drawn.get(b)!.sortOrder;
    if (sa !== sb) return sb - sa;
    return b - a;
  });
  const goalId = goalCandidates[0] ?? null;

  // 5. Node standings
  const isFinished = (id: number): boolean => {
    const k = known.get(id);
    if (!k) return true;
    return k.status === 'done' || k.status === 'skipped';
  };
  const states = new Map<number, StepStanding>();
  for (const n of ids) {
    const s = drawn.get(n)!;
    if (s.status === 'done' || s.status === 'skipped') {
      states.set(n, 'done');
    } else if (s.status === 'in_progress') {
      states.set(n, 'doingNow');
    } else {
      const allDone = s.after
        .filter((d) => d !== n && known.has(d))
        .every((d) => isFinished(d));
      states.set(n, allDone ? 'canStart' : 'waiting');
    }
  }

  // 6. Stage collapsing & Card construction
  const byStageKey = new Map<string, number[]>();
  for (const n of ids) {
    if (n === goalId) continue;
    const ds = deps.get(n)!;
    const os = outsideOf.get(n)!;
    const depOn = dependents.get(n)!;
    if (ds.length === 0 && os.length === 0 && depOn.length === 0) continue;
    const key = `${column.get(n)}|${ds.join(',')}|${os.join(',')}|${depOn.join(',')}`;
    const bucket = byStageKey.get(key) ?? [];
    bucket.push(n);
    byStageKey.set(key, bucket);
  }

  const cardOf = new Map<number, string>();
  const cardMap = new Map<string, FlowCard>();

  const cardStandingFor = (stepIds: number[], isDone: boolean): StepStanding => {
    if (isDone) return 'done';
    if (stepIds.some((id) => states.get(id) === 'doingNow')) return 'doingNow';
    if (stepIds.some((id) => states.get(id) === 'canStart')) return 'canStart';
    return 'waiting';
  };

  for (const members of byStageKey.values()) {
    if (members.length < 2) continue;
    const rows = [...members].sort(byOrder);
    const id = `stage-${[...members].sort((a, b) => a - b).join('-')}`;
    for (const m of rows) cardOf.set(m, id);
    const isDone = rows.every((m) => states.get(m) === 'done');
    cardMap.set(id, {
      id,
      kind: 'stage',
      column: column.get(rows[0])!,
      stepIds: rows,
      label: resolveStageLabel(rows, labels),
      standing: cardStandingFor(rows, isDone),
      hasInput: false,
      hasOutput: false,
      inputDone: true,
      isDone,
      outside: null,
    });
  }

  for (const n of ids) {
    if (cardOf.has(n)) continue;
    const id = `step-${n}`;
    cardOf.set(n, id);
    const isDone = states.get(n) === 'done';
    cardMap.set(id, {
      id,
      kind: 'step',
      column: column.get(n)!,
      stepIds: [n],
      label: labels[n] ?? labels[String(n)] ?? null,
      standing: states.get(n)!,
      hasInput: false,
      hasOutput: false,
      inputDone: true,
      isDone,
      outside: null,
    });
  }

  const allOutsideIds = Array.from(
    new Set(Array.from(outsideOf.values()).flat())
  ).sort((a, b) => a - b);

  for (const e of allOutsideIds) {
    const ext = externalById.get(e)!;
    const users = ids.filter((id) => outsideOf.get(id)!.includes(e));
    const minUserCol = Math.min(...users.map((u) => column.get(u)!));
    const id = `outside-${e}`;
    const done = ext.status === 'done' || ext.status === 'skipped';
    cardMap.set(id, {
      id,
      kind: 'outside',
      column: minUserCol - 1,
      stepIds: [],
      label: ext.projectName,
      standing: done ? 'done' : 'waiting',
      hasInput: false,
      hasOutput: false,
      inputDone: true,
      isDone: done,
      outside: {
        id: e,
        title: ext.title,
        projectName: ext.projectName,
        done,
      },
    });
  }

  // 7. Card links
  const linkSteps = new Map<string, Array<{ task: number; after: number }>>();
  const linkOrder: string[] = [];
  const addCardLink = (from: string, to: string, step: { task: number; after: number }): void => {
    const key = `${from}>${to}`;
    if (!linkSteps.has(key)) {
      linkOrder.push(key);
      linkSteps.set(key, []);
    }
    linkSteps.get(key)!.push(step);
  };
  for (const n of topo) {
    for (const e of outsideOf.get(n)!) {
      addCardLink(`outside-${e}`, cardOf.get(n)!, { task: n, after: e });
    }
    for (const d of deps.get(n)!) {
      addCardLink(cardOf.get(d)!, cardOf.get(n)!, { task: n, after: d });
    }
  }

  const internalLinks: InternalCardLink[] = linkOrder.map((key) => {
    const [from, to] = key.split('>');
    const fromCard = cardMap.get(from)!;
    const toCard = cardMap.get(to)!;
    fromCard.hasOutput = true;
    toCard.hasInput = true;
    if (!fromCard.isDone) toCard.inputDone = false;
    return {
      id: key,
      from,
      to,
      done: fromCard.isDone,
      isGhost: false,
      steps: linkSteps.get(key)!,
    };
  });

  // Ghost links (from AI sort preview)
  const ghostKeys = new Set<string>();
  for (const g of ghosts) {
    const to = cardOf.get(g.task);
    if (!to) continue;
    const from =
      cardOf.get(g.after) ?? (cardMap.has(`outside-${g.after}`) ? `outside-${g.after}` : undefined);
    if (!from) continue;
    if (cardMap.get(from)!.column >= cardMap.get(to)!.column) continue;
    const key = `${from}>${to}`;
    if (linkSteps.has(key) || ghostKeys.has(key)) continue;
    ghostKeys.add(key);
    internalLinks.push({
      id: `${key}~`,
      from,
      to,
      done: false,
      isGhost: true,
      steps: [g],
    });
  }

  // 8. Columns, pass-through slots & barycentre sweep ordering
  const maxCol =
    cardMap.size === 0
      ? -1
      : Math.max(...Array.from(cardMap.values()).map((c) => c.column));
  const columnCount = maxCol + 1;
  let slots: Slot[][] = Array.from({ length: columnCount }, () => []);

  const cardSortKey = (c: FlowCard): [number, number] => {
    if (c.kind === 'outside' && c.outside) {
      const users = ids.filter((id) => outsideOf.get(id)!.includes(c.outside!.id));
      const minOrder =
        users.length > 0 ? Math.min(...users.map((u) => drawn.get(u)!.sortOrder)) : 0;
      return [minOrder, c.outside.id];
    }
    const minOrder = Math.min(...c.stepIds.map((id) => drawn.get(id)!.sortOrder));
    const minId = Math.min(...c.stepIds);
    return [minOrder, minId];
  };

  const sortedCards = Array.from(cardMap.values()).sort((a, b) => {
    const ka = cardSortKey(a);
    const kb = cardSortKey(b);
    return ka[0] !== kb[0] ? ka[0] - kb[0] : ka[1] - kb[1];
  });
  for (const c of sortedCards) {
    slots[c.column].push(cardSlot(c.id));
  }
  for (const link of internalLinks) {
    const a = cardMap.get(link.from)!.column;
    const b = cardMap.get(link.to)!.column;
    if (b - a > 1) {
      for (let col = a + 1; col < b; col += 1) {
        slots[col].push(passSlot(link.id, col));
      }
    }
  }
  slots = orderSlotsBarycentre(slots, internalLinks, (cid) => cardMap.get(cid)!.column);

  // 9. Build ordered columns, cards, nodes & readingOrder
  const flowColumns: FlowColumn[] = [];
  const orderedCards: FlowCard[] = [];
  const flowNodes: FlowNode[] = [];
  const readingOrder: number[] = [];
  const nodeById = new Map<number, FlowNode>();

  const stateRank = (id: number): number => {
    const st = states.get(id);
    if (st === 'doingNow') return 0;
    if (st === 'canStart') return 1;
    return 2;
  };

  for (let colIdx = 0; colIdx < slots.length; colIdx += 1) {
    const colCards: FlowCard[] = [];
    let cardRow = 0;
    for (const slot of slots[colIdx]) {
      if (slot.kind !== 'card') continue;
      const card = cardMap.get(slot.cardId)!;
      colCards.push(card);
      orderedCards.push(card);
      for (const stepId of card.stepIds) {
        readingOrder.push(stepId);
        const s = drawn.get(stepId)!;
        const seen = new Set<number>();
        const blocking = s.after.filter((d) => {
          if (
            d === stepId ||
            !known.has(d) ||
            isFinished(d) ||
            impliedKeys.has(`${stepId}:${d}`) ||
            seen.has(d)
          ) {
            return false;
          }
          seen.add(d);
          return true;
        });
        blocking.sort((a, b) => {
          const ra = drawn.has(a) ? stateRank(a) : 3;
          const rb = drawn.has(b) ? stateRank(b) : 3;
          if (ra !== rb) return ra - rb;
          const ca = column.get(a) ?? -1;
          const cb = column.get(b) ?? -1;
          return ca !== cb ? ca - cb : a - b;
        });
        const standing = states.get(stepId)!;
        const waitingOnNames =
          standing === 'waiting'
            ? blocking
                .map((d) => stepShortTitle(known.get(d)!.title))
                .filter((name) => name.length > 0)
            : [];
        const node: FlowNode = {
          stepId,
          cardId: card.id,
          column: column.get(stepId)!,
          row: cardRow,
          standing,
          isGoal: stepId === goalId,
          waitingOnNames,
          waitingText:
            standing === 'waiting' && waitingOnNames.length > 0
              ? stepAfterText(waitingOnNames)
              : null,
          isExternal: false,
        };
        flowNodes.push(node);
        nodeById.set(stepId, node);
      }
      cardRow += 1;
    }
    flowColumns.push({ index: colIdx, cards: colCards });
  }

  // 10. Serialized FlowLink[]
  const flowLinks: FlowLink[] = [];
  for (const link of internalLinks) {
    const a = cardMap.get(link.from)!.column;
    const b = cardMap.get(link.to)!.column;
    const passThrough: number[] = [];
    for (let c = a + 1; c < b; c += 1) passThrough.push(c);
    for (const sl of link.steps) {
      flowLinks.push({
        id: link.id,
        fromCardId: link.from,
        toCardId: link.to,
        fromStepId: sl.after,
        toStepId: sl.task,
        done: link.done,
        isGhost: link.isGhost,
        isImplied: false,
        isIgnored: false,
        passThroughColumns: passThrough,
      });
    }
  }
  for (const imp of implied) {
    flowLinks.push({
      fromStepId: imp.after,
      toStepId: imp.task,
      isImplied: true,
      isIgnored: false,
      passThroughColumns: [],
    });
  }
  for (const ign of ignored) {
    flowLinks.push({
      fromStepId: ign.after,
      toStepId: ign.task,
      isImplied: false,
      isIgnored: true,
      passThroughColumns: [],
    });
  }

  const doneCount = flowNodes.filter((n) => n.standing === 'done').length;
  const canStartCount = flowNodes.filter((n) => n.standing === 'canStart').length;

  let whereItsAt: string;
  if (flowNodes.length === 0) {
    whereItsAt = 'No steps yet';
  } else if (flowNodes.every((n) => n.standing === 'done')) {
    whereItsAt = 'All done';
  } else {
    const doing = flowNodes.find((n) => n.standing === 'doingNow');
    const firstWaitingOutside = orderedCards
      .map((c) => c.outside)
      .find((o): o is NonNullable<FlowCard['outside']> => o !== null && !o.done);
    const waitingOn = firstWaitingOutside
      ? firstWaitingOutside.projectName ?? stepShortTitle(firstWaitingOutside.title)
      : null;
    whereItsAt = formatWhereItsAt(
      doing ? drawn.get(doing.stepId)?.title : null,
      canStartCount,
      waitingOn
    );
  }

  // 11. Geometry (exact port of FlowGeometry.swift for horizontal AND vertical axes!)
  let geometry: FlowGeometryData | null = null;
  if (includeGeometry) {
    geometry = computeFlowGeometryInternal({
      slots,
      cardMap,
      orderedCards,
      internalLinks,
      drawn,
      nodeById,
      availableWidth,
      axis,
      metrics,
      openStageSet,
    });
  }

  return {
    projectId: detail.project.id,
    axis,
    goalId,
    columns: flowColumns,
    cards: orderedCards,
    nodes: flowNodes,
    links: flowLinks,
    outsideStubs: external,
    readingOrder,
    whereItsAt,
    doneCount,
    canStartCount,
    geometry,
  };
}

function computeFlowGeometryInternal(args: {
  slots: Slot[][];
  cardMap: Map<string, FlowCard>;
  orderedCards: FlowCard[];
  internalLinks: InternalCardLink[];
  drawn: Map<number, ProjectStep>;
  nodeById: Map<number, FlowNode>;
  availableWidth: number;
  axis: FlowAxis;
  metrics: FlowMetrics;
  openStageSet: Set<string>;
}): FlowGeometryData {
  const {
    slots,
    cardMap,
    orderedCards,
    internalLinks,
    drawn,
    nodeById,
    availableWidth,
    axis,
    metrics: m,
    openStageSet,
  } = args;

  const across = axis === 'horizontal';
  const count = slots.length;
  const linkById = new Map<string, InternalCardLink>(internalLinks.map((l) => [l.id, l]));

  const gapPieces = computeGapPieces(slots, internalLinks, (cid) => cardMap.get(cid)!.column);
  const pieceLinks: string[][] = Array.from({ length: Math.max(count - 1, 0) }, () => []);
  for (const link of internalLinks) {
    const a = cardMap.get(link.from)!.column;
    const b = cardMap.get(link.to)!.column;
    if (b <= a) continue;
    for (let col = a; col < b; col += 1) {
      pieceLinks[col].push(link.id);
    }
  }

  const busesByGap = gapPieces.map((pieces, g) =>
    groupGapBuses(
      pieces,
      pieceLinks[g].map((id) => linkById.get(id)!)
    )
  );
  const gaps = busesByGap.map((buses) => {
    const channels = Math.max(buses.length, 1);
    return Math.max(m.columnGap, 2 * m.channelMargin + (channels - 1) * m.channelSpacing);
  });

  // Card width
  let cardWidth: number;
  if (count === 0) {
    cardWidth = m.maxCardWidth;
  } else if (across) {
    const totalGaps = gaps.reduce((s, v) => s + v, 0);
    const room = availableWidth - 2 * m.padding - totalGaps;
    cardWidth = Math.min(m.maxCardWidth, Math.max(m.minCardWidth, Math.floor(room / count)));
  } else {
    const widest = Math.max(
      1,
      ...slots.map((col) => col.filter((s) => s.kind === 'card').length)
    );
    const room = availableWidth - 2 * m.padding - Math.max(widest - 1, 0) * m.rowGap;
    cardWidth = Math.min(m.maxCardWidth, Math.max(m.minCardWidth, Math.floor(room / widest)));
  }

  // Card heights
  const heights = new Map<string, number>();
  for (const card of orderedCards) {
    if (card.kind === 'stage') {
      const shape = computeStageShape(card, openStageSet.has(card.id), m);
      heights.set(card.id, stageCardHeight(shape, m));
    } else {
      heights.set(card.id, Math.ceil(estimateCardHeight(card, cardWidth, drawn, nodeById)));
    }
  }

  const crossSize = (s: Slot): number => {
    if (s.kind !== 'card') return 0;
    return across ? heights.get(s.cardId)! : cardWidth;
  };
  const mainLength = (cardId: string): number => (across ? cardWidth : heights.get(cardId)!);
  const anchor = (s: Slot): number => {
    if (s.kind !== 'card') return 0;
    return across ? m.portOffset : cardWidth / 2;
  };
  const slotGap = (a: Slot, b: Slot): number => {
    if (a.kind === 'card' && b.kind === 'card') return m.rowGap;
    if (a.kind === 'pass' && b.kind === 'pass') return m.passSpacing;
    return m.passGap;
  };

  // Level starts & ends along the main axis
  const levelStart: number[] = [];
  const levelEnd: number[] = [];
  let mainCursor = m.padding;
  for (let col = 0; col < count; col += 1) {
    let extent = 0;
    if (across) {
      extent = cardWidth;
    } else {
      for (const s of slots[col]) {
        if (s.kind === 'card') {
          extent = Math.max(extent, heights.get(s.cardId) ?? 0);
        }
      }
    }
    levelStart.push(mainCursor);
    levelEnd.push(mainCursor + extent);
    mainCursor += extent + (col < gaps.length ? gaps[col] : 0);
  }

  const before = new Map<string, Slot[]>();
  const after = new Map<string, Slot[]>();
  for (const g of gapPieces) {
    for (const [l, r] of g) {
      const a = after.get(l.key) ?? [];
      a.push(r);
      after.set(l.key, a);
      const b = before.get(r.key) ?? [];
      b.push(l);
      before.set(r.key, b);
    }
  }

  const top = new Map<string, number>();
  for (const col of slots) {
    let y = 0;
    for (let i = 0; i < col.length; i += 1) {
      top.set(col[i].key, y);
      y += crossSize(col[i]) + (i + 1 < col.length ? slotGap(col[i], col[i + 1]) : 0);
    }
  }

  const placeColumn = (col: Slot[], toward: (s: Slot) => Slot[]): void => {
    if (col.length === 0) return;
    const offsets: number[] = [];
    let acc = 0;
    for (let i = 0; i < col.length; i += 1) {
      offsets.push(acc);
      acc += crossSize(col[i]) + (i + 1 < col.length ? slotGap(col[i], col[i + 1]) : 0);
    }
    const wanted: number[] = [];
    const weights: number[] = [];
    for (let i = 0; i < col.length; i += 1) {
      const slot = col[i];
      const ns = toward(slot);
      if (ns.length === 0) {
        wanted.push(top.get(slot.key)! - offsets[i]);
        weights.push(0.01);
      } else {
        const mean =
          ns.reduce((sum, n) => sum + top.get(n.key)! + anchor(n), 0) / ns.length;
        wanted.push(mean - anchor(slot) - offsets[i]);
        weights.push(ns.length);
      }
    }
    const z = weightedIsotonic(wanted, weights);
    for (let i = 0; i < col.length; i += 1) {
      top.set(col[i].key, z[i] + offsets[i]);
    }
  };

  for (let sweep = 0; sweep < 6; sweep += 1) {
    for (let c = 1; c < count; c += 1) {
      placeColumn(slots[c], (s) => before.get(s.key) ?? []);
    }
    for (let c = count - 2; c >= 0; c -= 1) {
      placeColumn(slots[c], (s) => after.get(s.key) ?? []);
    }
  }
  for (let c = 0; c < count; c += 1) {
    placeColumn(slots[c], (s) => [...(before.get(s.key) ?? []), ...(after.get(s.key) ?? [])]);
  }

  // Flatten small jogs
  for (let pass = 0; pass < 2; pass += 1) {
    for (const col of slots) {
      for (let i = 0; i < col.length; i += 1) {
        const slot = col[i];
        const ns = [...(before.get(slot.key) ?? []), ...(after.get(slot.key) ?? [])];
        const low =
          i > 0
            ? top.get(col[i - 1].key)! + crossSize(col[i - 1]) + slotGap(col[i - 1], slot)
            : -Infinity;
        const high =
          i + 1 < col.length
            ? top.get(col[i + 1].key)! - slotGap(slot, col[i + 1]) - crossSize(slot)
            : Infinity;
        const here = top.get(slot.key)!;
        const options = ns
          .map((n) => top.get(n.key)! + anchor(n) - anchor(slot))
          .filter(
            (cand) =>
              cand >= low - 0.01 &&
              cand <= high + 0.01 &&
              Math.abs(cand - here) > 0.01 &&
              Math.abs(cand - here) < m.rowGap * 2
          );
        const levelCount = (t: number): number =>
          ns.filter((n) => Math.abs(top.get(n.key)! + anchor(n) - (t + anchor(slot))) < 0.5)
            .length;
        let best: number | null = null;
        for (const opt of options) {
          if (best === null || Math.abs(opt - here) < Math.abs(best - here)) {
            best = opt;
          }
        }
        if (best !== null && levelCount(best) > levelCount(here)) {
          top.set(slot.key, best);
        }
      }
    }
  }

  // Straighten pass-through wires when possible
  for (const link of internalLinks) {
    const a = cardMap.get(link.from)!.column;
    const b = cardMap.get(link.to)!.column;
    if (b - a <= 1) continue;
    const ends = [
      top.get(cardSlot(link.from).key)! + anchor(cardSlot(link.from)),
      top.get(cardSlot(link.to).key)! + anchor(cardSlot(link.to)),
    ];
    for (const target of ends) {
      let fits = true;
      for (let c = a + 1; c < b; c += 1) {
        const col = slots[c];
        const pk = passSlot(link.id, c).key;
        const idx = col.findIndex((s) => s.key === pk);
        if (idx === -1) {
          fits = false;
          break;
        }
        const low =
          idx > 0
            ? top.get(col[idx - 1].key)! + crossSize(col[idx - 1]) + slotGap(col[idx - 1], col[idx])
            : -Infinity;
        const high =
          idx + 1 < col.length
            ? top.get(col[idx + 1].key)! - slotGap(col[idx], col[idx + 1])
            : Infinity;
        if (target < low - 0.01 || target > high + 0.01) {
          fits = false;
          break;
        }
      }
      if (fits) {
        for (let c = a + 1; c < b; c += 1) {
          top.set(passSlot(link.id, c).key, target);
        }
        break;
      }
    }
  }

  // Normalize cross coordinates to start at padding
  const topVals = Array.from(top.values());
  const least = topVals.length > 0 ? Math.min(...topVals) : 0;
  for (const [k, v] of top.entries()) {
    top.set(k, Math.round(v - least) + m.padding);
  }

  const toPoint = (along: number, cross: number): FlowPoint =>
    across ? { x: along, y: cross } : { x: cross, y: along };

  const cardRects: Record<string, FlowRect> = {};
  const frames: Record<string, FlowNodeFrame> = {};
  const passes: Record<string, Record<number, number>> = {};

  let maxCross = m.padding;
  for (let c = 0; c < count; c += 1) {
    for (const s of slots[c]) {
      const t = top.get(s.key)!;
      maxCross = Math.max(maxCross, t + crossSize(s));
      if (s.kind === 'card') {
        const h = heights.get(s.cardId)!;
        const rect: FlowRect = across
          ? { x: levelStart[c], y: t, width: cardWidth, height: h }
          : { x: t, y: levelStart[c], width: cardWidth, height: h };
        cardRects[s.cardId] = rect;
        frames[s.cardId] = {
          cardId: s.cardId,
          ...rect,
          inPort: across
            ? { x: rect.x, y: rect.y + m.portOffset }
            : { x: rect.x + rect.width / 2, y: rect.y },
          outPort: across
            ? { x: rect.x + rect.width, y: rect.y + m.portOffset }
            : { x: rect.x + rect.width / 2, y: rect.y + rect.height },
        };
      } else {
        if (!passes[s.linkId]) passes[s.linkId] = {};
        passes[s.linkId][c] = t;
      }
    }
  }

  const crossEnd = maxCross + m.padding;
  const mainEnd = (levelEnd[levelEnd.length - 1] ?? m.padding) + m.padding;
  const totalWidth = across ? Math.max(availableWidth, mainEnd) : Math.max(availableWidth, crossEnd);
  const totalHeight = across ? crossEnd : mainEnd;

  // Orthogonal wires with bus channel assignment
  const yOf = (s: Slot): number => top.get(s.key)! + anchor(s);
  const turns = new Map<string, Map<number, { channel: number | null; bus: number }>>();

  for (let g = 0; g < gapPieces.length; g += 1) {
    const pieces = gapPieces[g];
    const buses = busesByGap[g];
    const leftEdge = levelEnd[g];
    const rightEdge = levelStart[g + 1];

    const spans: BusSpan[] = buses.map((bus) => {
      const members = bus.map((idx) => pieces[idx]);
      const ys: number[] = [];
      const lefts = new Set<number>();
      const rights = new Set<number>();
      for (const [l, r] of members) {
        const ly = yOf(l);
        const ry = yOf(r);
        ys.push(ly, ry);
        lefts.add(ly);
        rights.add(ry);
      }
      return {
        lo: Math.min(...ys),
        hi: Math.max(...ys),
        lefts,
        rights,
        straight:
          bus.length === 1 && Math.abs(yOf(members[0][0]) - yOf(members[0][1])) < 0.5,
      };
    });

    const ordered = orderGapChannels(spans);
    const nonStraight = ordered.filter((b) => !spans[b].straight);
    const middle = (leftEdge + rightEdge) / 2;
    const channelAt = new Map<number, number>();
    nonStraight.forEach((b, k) => {
      channelAt.set(b, middle + (k - (nonStraight.length - 1) / 2) * m.channelSpacing);
    });

    buses.forEach((bus, b) => {
      for (const pIdx of bus) {
        const linkId = pieceLinks[g][pIdx];
        if (!turns.has(linkId)) turns.set(linkId, new Map());
        turns.get(linkId)!.set(g, { channel: channelAt.get(b) ?? null, bus: b });
      }
    });
  }

  const linkPaths: FlowWire[] = [];
  for (const link of internalLinks) {
    const a = cardMap.get(link.from)!.column;
    const b = cardMap.get(link.to)!.column;
    if (b <= a) continue;
    const points: FlowPoint[] = [];
    const wireBuses: Record<number, number> = {};
    let at = yOf(cardSlot(link.from));
    points.push(toPoint(levelStart[a] + mainLength(link.from), at));
    for (let col = a + 1; col <= b; col += 1) {
      const next = col === b ? yOf(cardSlot(link.to)) : yOf(passSlot(link.id, col));
      const turn = turns.get(link.id)!.get(col - 1)!;
      wireBuses[col - 1] = turn.bus;
      if (turn.channel !== null) {
        points.push(toPoint(turn.channel, at));
        points.push(toPoint(turn.channel, next));
      }
      points.push(toPoint(levelStart[col], next));
      if (col < b) {
        points.push(toPoint(levelEnd[col], next));
      }
      at = next;
    }
    const simplified = simplifyOrthogonalPoints(points);
    linkPaths.push({
      id: link.id,
      from: link.from,
      to: link.to,
      done: link.done,
      isGhost: link.isGhost,
      points: simplified,
      buses: wireBuses,
      svgPath: buildRoundedElbowPath(simplified, m.elbowRadius),
    });
  }

  return {
    width: totalWidth,
    height: totalHeight,
    cardWidth,
    cardRects,
    frames,
    linkPaths,
    passes,
    levelStart,
    levelEnd,
  };
}

/**
 * Normalizes a `projects.flowLayout` JSON response from either Swift `WoozyMailBridge`
 * (which may omit derived fields like `cards`, `doneCount`, `canStartCount`, `card.column`,
 * `node.waitingText`, `geometry.frames`, `geometry.passes`, `geometry.levelStart`, `geometry.levelEnd`,
 * or `wire.svgPath`) or `DemoBridgeAdapter` into a complete, crash-free `FlowLayoutResult`.
 */
export function normalizeFlowLayoutResult(raw: unknown): FlowLayoutResult {
  const obj = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
  const axis: FlowAxis = obj.axis === 'vertical' ? 'vertical' : 'horizontal';
  const across = axis === 'horizontal';
  const metrics = DEFAULT_FLOW_METRICS;

  const rawColumns = Array.isArray(obj.columns) ? (obj.columns as Array<Record<string, unknown>>) : [];
  const cardById = new Map<string, FlowCard>();

  const columns: FlowColumn[] = rawColumns.map((col, colPos) => {
    const colIndex = typeof col.index === 'number' ? col.index : colPos;
    const rawColCards = Array.isArray(col.cards) ? (col.cards as Array<Record<string, unknown>>) : [];
    const colCards: FlowCard[] = rawColCards.map((c) => {
      const normalizedCard: FlowCard = {
        id: String(c.id ?? ''),
        kind: (c.kind === 'stage' || c.kind === 'outside' ? c.kind : 'step') as FlowCard['kind'],
        column: typeof c.column === 'number' ? c.column : colIndex,
        stepIds: Array.isArray(c.stepIds) ? c.stepIds.map(Number).filter((n) => Number.isFinite(n)) : [],
        label: typeof c.label === 'string' ? c.label : null,
        standing: (
          c.standing === 'done' ||
          c.standing === 'doingNow' ||
          c.standing === 'canStart' ||
          c.standing === 'waiting'
            ? c.standing
            : 'waiting'
        ) as StepStanding,
        hasInput: Boolean(c.hasInput),
        hasOutput: Boolean(c.hasOutput),
        inputDone: c.inputDone !== false,
        isDone: Boolean(c.isDone),
        outside:
          c.outside && typeof c.outside === 'object'
            ? {
                id: Number((c.outside as Record<string, unknown>).id ?? 0),
                title: String((c.outside as Record<string, unknown>).title ?? ''),
                projectName:
                  typeof (c.outside as Record<string, unknown>).projectName === 'string'
                    ? ((c.outside as Record<string, unknown>).projectName as string)
                    : null,
                done: Boolean((c.outside as Record<string, unknown>).done),
              }
            : null,
      };
      cardById.set(normalizedCard.id, normalizedCard);
      return normalizedCard;
    });
    return { index: colIndex, cards: colCards };
  });

  // Top-level flat cards array: adopt if present (with column filled), else flatten columns.
  const cards: FlowCard[] = Array.isArray(obj.cards)
    ? (obj.cards as Array<Record<string, unknown>>).map((c) => {
        const id = String(c.id ?? '');
        const fromCol = cardById.get(id);
        return {
          id,
          kind: (c.kind === 'stage' || c.kind === 'outside' ? c.kind : fromCol?.kind ?? 'step') as FlowCard['kind'],
          column: typeof c.column === 'number' ? c.column : fromCol?.column ?? 0,
          stepIds: Array.isArray(c.stepIds)
            ? c.stepIds.map(Number).filter((n) => Number.isFinite(n))
            : fromCol?.stepIds ?? [],
          label: typeof c.label === 'string' ? c.label : fromCol?.label ?? null,
          standing: (
            c.standing === 'done' ||
            c.standing === 'doingNow' ||
            c.standing === 'canStart' ||
            c.standing === 'waiting'
              ? c.standing
              : fromCol?.standing ?? 'waiting'
          ) as StepStanding,
          hasInput: typeof c.hasInput === 'boolean' ? c.hasInput : fromCol?.hasInput ?? false,
          hasOutput: typeof c.hasOutput === 'boolean' ? c.hasOutput : fromCol?.hasOutput ?? false,
          inputDone: typeof c.inputDone === 'boolean' ? c.inputDone : fromCol?.inputDone ?? true,
          isDone: typeof c.isDone === 'boolean' ? c.isDone : fromCol?.isDone ?? false,
          outside:
            c.outside && typeof c.outside === 'object'
              ? {
                  id: Number((c.outside as Record<string, unknown>).id ?? 0),
                  title: String((c.outside as Record<string, unknown>).title ?? ''),
                  projectName:
                    typeof (c.outside as Record<string, unknown>).projectName === 'string'
                      ? ((c.outside as Record<string, unknown>).projectName as string)
                      : null,
                  done: Boolean((c.outside as Record<string, unknown>).done),
                }
              : fromCol?.outside ?? null,
        };
      })
    : columns.flatMap((col) => col.cards);

  const rawNodes = Array.isArray(obj.nodes) ? (obj.nodes as Array<Record<string, unknown>>) : [];
  const nodes: FlowNode[] = rawNodes.map((n) => {
    const waitingOnNames = Array.isArray(n.waitingOnNames)
      ? n.waitingOnNames.map(String).filter(Boolean)
      : [];
    const standing = (
      n.standing === 'done' ||
      n.standing === 'doingNow' ||
      n.standing === 'canStart' ||
      n.standing === 'waiting'
        ? n.standing
        : 'waiting'
    ) as StepStanding;
    const waitingText =
      typeof n.waitingText === 'string'
        ? n.waitingText
        : n.waitingText === null
          ? null
          : standing === 'waiting' && waitingOnNames.length > 0
            ? stepAfterText(waitingOnNames)
            : null;
    return {
      stepId: Number(n.stepId ?? 0),
      cardId: String(n.cardId ?? ''),
      column: Number(n.column ?? 0),
      row: Number(n.row ?? 0),
      standing,
      isGoal: Boolean(n.isGoal),
      waitingOnNames,
      waitingText,
      isExternal: Boolean(n.isExternal),
    };
  });

  const links: FlowLink[] = Array.isArray(obj.links)
    ? (obj.links as Array<Record<string, unknown>>).map((l) => ({
        id: typeof l.id === 'string' ? l.id : undefined,
        fromCardId: typeof l.fromCardId === 'string' ? l.fromCardId : undefined,
        toCardId: typeof l.toCardId === 'string' ? l.toCardId : undefined,
        fromStepId: Number(l.fromStepId ?? 0),
        toStepId: Number(l.toStepId ?? 0),
        done: typeof l.done === 'boolean' ? l.done : undefined,
        isGhost: typeof l.isGhost === 'boolean' ? l.isGhost : undefined,
        isImplied: Boolean(l.isImplied),
        isIgnored: Boolean(l.isIgnored),
        passThroughColumns: Array.isArray(l.passThroughColumns)
          ? l.passThroughColumns.map(Number).filter((x) => Number.isFinite(x))
          : [],
      }))
    : [];

  const outsideStubs: ExternalStep[] = Array.isArray(obj.outsideStubs)
    ? (obj.outsideStubs as ExternalStep[])
    : [];

  const readingOrder: number[] = Array.isArray(obj.readingOrder)
    ? obj.readingOrder.map(Number).filter((x) => Number.isFinite(x))
    : nodes.map((n) => n.stepId);

  const doneCount =
    typeof obj.doneCount === 'number'
      ? obj.doneCount
      : nodes.filter((n) => n.standing === 'done').length;

  const canStartCount =
    typeof obj.canStartCount === 'number'
      ? obj.canStartCount
      : nodes.filter((n) => n.standing === 'canStart').length;

  let geometry: FlowGeometryData | null = null;
  if (obj.geometry && typeof obj.geometry === 'object') {
    const g = obj.geometry as Record<string, unknown>;
    const rawCardRects =
      g.cardRects && typeof g.cardRects === 'object'
        ? (g.cardRects as Record<string, FlowRect>)
        : {};
    const rawFrames =
      g.frames && typeof g.frames === 'object'
        ? (g.frames as Record<string, FlowNodeFrame>)
        : null;

    const cardRects: Record<string, FlowRect> = { ...rawCardRects };
    const frames: Record<string, FlowNodeFrame> = {};

    const toFrame = (cardId: string, rect: FlowRect, existing?: Partial<FlowNodeFrame>): FlowNodeFrame => {
      const portY = rect.y + Math.min(metrics.portOffset, rect.height / 2);
      return {
        cardId,
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        inPort:
          existing?.inPort ??
          (across
            ? { x: rect.x, y: portY }
            : { x: rect.x + rect.width / 2, y: rect.y }),
        outPort:
          existing?.outPort ??
          (across
            ? { x: rect.x + rect.width, y: portY }
            : { x: rect.x + rect.width / 2, y: rect.y + rect.height }),
      };
    };

    if (rawFrames) {
      for (const [cardId, f] of Object.entries(rawFrames)) {
        if (!f || typeof f !== 'object') continue;
        const rect: FlowRect = {
          x: Number(f.x ?? 0),
          y: Number(f.y ?? 0),
          width: Number(f.width ?? 0),
          height: Number(f.height ?? 0),
        };
        cardRects[cardId] = cardRects[cardId] ?? rect;
        frames[cardId] = toFrame(cardId, rect, f);
      }
    }

    for (const [cardId, rect] of Object.entries(cardRects)) {
      if (!frames[cardId] && rect && typeof rect === 'object') {
        const cleanRect: FlowRect = {
          x: Number(rect.x ?? 0),
          y: Number(rect.y ?? 0),
          width: Number(rect.width ?? 0),
          height: Number(rect.height ?? 0),
        };
        cardRects[cardId] = cleanRect;
        frames[cardId] = toFrame(cardId, cleanRect);
      }
    }

    let levelStart: number[] = Array.isArray(g.levelStart)
      ? g.levelStart.map(Number).filter((x) => Number.isFinite(x))
      : [];
    let levelEnd: number[] = Array.isArray(g.levelEnd)
      ? g.levelEnd.map(Number).filter((x) => Number.isFinite(x))
      : [];

    if (levelStart.length !== columns.length || levelEnd.length !== columns.length) {
      levelStart = [];
      levelEnd = [];
      let cursor = metrics.padding;
      const fallbackWidth = typeof g.cardWidth === 'number' && g.cardWidth > 0 ? g.cardWidth : 240;
      for (const col of columns) {
        const colRects = col.cards
          .map((c) => frames[c.id])
          .filter((f): f is FlowNodeFrame => Boolean(f));
        if (colRects.length > 0) {
          const start = Math.min(...colRects.map((r) => (across ? r.x : r.y)));
          const end = Math.max(
            ...colRects.map((r) => (across ? r.x + r.width : r.y + r.height))
          );
          levelStart.push(start);
          levelEnd.push(end);
          cursor = end + metrics.columnGap;
        } else {
          levelStart.push(cursor);
          levelEnd.push(cursor + fallbackWidth);
          cursor += fallbackWidth + metrics.columnGap;
        }
      }
    }

    const rawLinkPaths = Array.isArray(g.linkPaths)
      ? (g.linkPaths as Array<Record<string, unknown>>)
      : [];
    const linkPaths: FlowWire[] = rawLinkPaths.map((w) => {
      const points: FlowPoint[] = Array.isArray(w.points)
        ? (w.points as Array<Record<string, unknown>>).map((p) => ({
            x: Number(p.x ?? 0),
            y: Number(p.y ?? 0),
          }))
        : [];
      return {
        id: String(w.id ?? `${String(w.from ?? '')}>${String(w.to ?? '')}`),
        from: String(w.from ?? ''),
        to: String(w.to ?? ''),
        done: Boolean(w.done),
        isGhost: Boolean(w.isGhost),
        points,
        buses:
          w.buses && typeof w.buses === 'object'
            ? (w.buses as Record<number, number>)
            : undefined,
        svgPath:
          typeof w.svgPath === 'string' && w.svgPath.length > 0
            ? w.svgPath
            : buildRoundedElbowPath(points, metrics.elbowRadius),
      };
    });

    const passes: Record<string, Record<number, number>> =
      g.passes && typeof g.passes === 'object'
        ? (g.passes as Record<string, Record<number, number>>)
        : {};

    geometry = {
      width: Number(g.width ?? 0),
      height: Number(g.height ?? 0),
      cardWidth: Number(g.cardWidth ?? 240),
      cardRects,
      frames,
      linkPaths,
      passes,
      levelStart,
      levelEnd,
    };
  }

  return {
    projectId: Number(obj.projectId ?? 0),
    axis,
    goalId: typeof obj.goalId === 'number' ? obj.goalId : null,
    columns,
    cards,
    nodes,
    links,
    outsideStubs,
    readingOrder,
    whereItsAt: typeof obj.whereItsAt === 'string' ? obj.whereItsAt : '',
    doneCount,
    canStartCount,
    geometry,
  };
}
