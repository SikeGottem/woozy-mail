// GitHub-Actions-style dependency graph (horizontal left-to-right & vertical top-to-bottom): SVG orthogonal 8px-elbow wires, 7px ports, raised step & Doing Now pulsing cards, collapsible stages, drag-and-drop reparenting, inline + quick-add, AI sort preview, floating StepPopover/StepDateCard, and anchored Ideas list.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { ChevronDown, ChevronLeft, ChevronRight, Flag, Plus } from 'lucide-react';
import {
  Chip,
  Dot,
  EmptyState,
  FloatingCard,
  InfoCard,
  LineField,
  MailButton,
  SectionHeader,
  TextButton,
} from '../../components/ui';
import {
  boxEdge,
  boxEdgeWidth,
  doneMark,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type {
  FlowAxis,
  FlowCard,
  FlowLayoutResult,
  FlowNode,
  FlowRect,
  Preferences,
  Project,
  ProjectDetail,
  ProjectStep,
  StepStanding,
  StepStatus,
  TaskPriority,
} from '../../types/models';
import { formatIsoDate } from '../../utils/dateParser';
import {
  buildRoundedElbowPath,
  computeFlowLayoutResult,
  computeStageShape,
  DEFAULT_FLOW_METRICS,
  planStepMove,
  type StepMoveVerdict,
} from '../../utils/flowLayout';
import { StepMarkerFace } from './ProjectIcon';
import { DRAG_TASK_MIME } from './ProjectsColumn';
import {
  LabelInlineEditor,
  STEP_DATE_CARD_WIDTH,
  STEP_POPOVER_WIDTH,
  StepDateCard,
  StepPopover,
} from './StepPopover';
import {
  computePopoverOrigin,
  displayStepTitle,
  formatDropHintTitle,
  formatProposalChangesSummary,
  formatShortDue,
  formatStageHeader,
  getDueQuickPicks,
  isStepOverdue,
  type ProjectPlanProposal,
} from './tasksHelpers';

const DRAG_IDEA_MIME = 'application/x-woozy-idea-id';
const FLOW_MARGIN = SPACE.xxl + SPACE.s; // 40px
const PORT_DIAMETER = 7;
const PLUS_SIZE = 22;
const PLUS_LINE_WIDTH = 264;
const BOTTOM_ROOM = 220;

export interface ProjectTreeViewProps {
  readonly project: Project | null;
  readonly detail: ProjectDetail | null;
  readonly axis: FlowAxis;
  readonly stepLabels: Record<number, string>;
  readonly openStages: Record<string, boolean>;
  readonly selectedStepId: number | null;
  readonly weekStart?: Preferences['weekStart'];
  readonly proposal: ProjectPlanProposal | null;
  readonly modalOpen?: boolean;
  readonly isElectronBridge?: boolean;
  readonly fetchBridgeLayout?: (
    projectId: number,
    opts: {
      axis: FlowAxis;
      includeGeometry: boolean;
      availableWidth: number;
      openStages: string[];
    }
  ) => Promise<FlowLayoutResult>;
  readonly onSelectStep: (stepId: number | null) => void;
  readonly onToggleStageOpen: (stageCardId: string) => void;
  readonly onAddStep: (title: string, opts?: { after?: number[]; isIdea?: boolean }) => void;
  readonly onUpdateStep: (params: {
    stepId: number;
    title?: string;
    status?: StepStatus;
    priority?: TaskPriority;
    isIdea?: boolean;
    projectId?: number | null;
    addAfter?: number[];
    removeAfter?: number[];
  }) => void;
  readonly onMoveStep: (
    stepId: number,
    afterStepId: number | null
  ) => Promise<boolean | string> | boolean | void;
  readonly onSetStepLabel: (stepId: number, label: string | null) => void;
  readonly onSetStepDue: (stepId: number, isoDate: string | null, dueTime?: string | null) => void;
  readonly onSetStepDueText?: (stepId: number, rawText: string) => void;
  readonly onDeleteStep?: (stepId: number) => void;
  readonly canReopenStep?: (stepId: number) => boolean;
  readonly onJumpToProject?: (projectName: string) => void;
  readonly onApplyProposal: () => void;
  readonly onCancelProposal: () => void;
  readonly onNewProject?: () => void;
}

interface ActiveDragPayload {
  readonly kind: 'step' | 'idea';
  readonly stepId: number;
}

interface ContextMenuState {
  readonly stepId: number;
  readonly cardId: string;
  readonly isStageRow: boolean;
  readonly x: number;
  readonly y: number;
}

/**
 * Defensively normalizes a `projects.flowLayout` response from the Swift bridge (or demo engine)
 * into the full `FlowLayoutResult` shape expected by `ProjectTreeView`.
 * Handles Swift `FlowLayoutSerializer` payloads that omit top-level `cards`, `doneCount`,
 * `canStartCount`, `waitingText`, `geometry.frames`, `geometry.levelStart`, `geometry.levelEnd`,
 * and `geometry.passes` (`CRITICAL-01`). Returns `null` if required fields are missing so callers
 * cleanly fall back to synchronous `localLayout`.
 */
export function normalizeBridgeFlowLayout(
  raw: unknown,
  expectedProjectId: number,
  expectedAxis: FlowAxis
): FlowLayoutResult | null {
  if (!raw || typeof raw !== 'object') return null;
  const r = raw as Record<string, unknown>;
  if (r.projectId !== expectedProjectId || r.axis !== expectedAxis) return null;

  const rawColumns = Array.isArray(r.columns) ? (r.columns as FlowLayoutResult['columns']) : [];
  let cards: FlowCard[] | null = null;
  if (Array.isArray(r.cards)) {
    cards = (r.cards as FlowCard[]).map((c) => ({
      ...c,
      stepIds: Array.isArray(c.stepIds) ? c.stepIds : [],
    }));
  } else if (rawColumns.length > 0) {
    cards = rawColumns.flatMap((col) =>
      Array.isArray(col.cards)
        ? col.cards.map((c) => ({
            ...c,
            column: typeof c.column === 'number' ? c.column : col.index,
            stepIds: Array.isArray(c.stepIds) ? c.stepIds : [],
          }))
        : []
    );
  } else if (Array.isArray(r.nodes) && r.nodes.length === 0) {
    cards = [];
  }
  if (!cards) return null;

  const rawNodes = Array.isArray(r.nodes) ? (r.nodes as FlowNode[]) : [];
  const nodes: FlowNode[] = rawNodes.map((n) => {
    const waitingOnNames = Array.isArray(n.waitingOnNames) ? n.waitingOnNames : [];
    return {
      ...n,
      waitingOnNames,
      waitingText:
        typeof n.waitingText === 'string'
          ? n.waitingText
          : waitingOnNames.length > 0
            ? `After ${waitingOnNames.join(', ')}`
            : null,
    };
  });

  const rawGeo = r.geometry;
  if (!rawGeo || typeof rawGeo !== 'object') return null;
  const g = rawGeo as Record<string, unknown>;
  const width = typeof g.width === 'number' && Number.isFinite(g.width) ? g.width : null;
  const height = typeof g.height === 'number' && Number.isFinite(g.height) ? g.height : null;
  const cardWidth =
    typeof g.cardWidth === 'number' && Number.isFinite(g.cardWidth)
      ? g.cardWidth
      : DEFAULT_FLOW_METRICS.minCardWidth;
  if (width === null || height === null) return null;

  const rawFrames =
    g.frames && typeof g.frames === 'object'
      ? (g.frames as Record<string, FlowLayoutResult['geometry'] extends infer G ? G extends { frames: Record<string, infer F> } ? F : never : never>)
      : null;
  const rawRects =
    g.cardRects && typeof g.cardRects === 'object'
      ? (g.cardRects as Record<string, FlowRect>)
      : null;

  const frames: NonNullable<FlowLayoutResult['geometry']>['frames'] = {};
  const cardRects: Record<string, FlowRect> = {};

  for (const card of cards) {
    const f = rawFrames?.[card.id];
    if (
      f &&
      typeof f.x === 'number' &&
      typeof f.y === 'number' &&
      typeof f.width === 'number' &&
      typeof f.height === 'number' &&
      f.inPort &&
      f.outPort
    ) {
      frames[card.id] = f;
      cardRects[card.id] = rawRects?.[card.id] ?? {
        x: f.x,
        y: f.y,
        width: f.width,
        height: f.height,
      };
      continue;
    }
    const rect = rawRects?.[card.id];
    if (
      rect &&
      typeof rect.x === 'number' &&
      typeof rect.y === 'number' &&
      typeof rect.width === 'number' &&
      typeof rect.height === 'number'
    ) {
      const portY = rect.y + Math.min(DEFAULT_FLOW_METRICS.portOffset, rect.height / 2);
      frames[card.id] = {
        cardId: card.id,
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        inPort:
          expectedAxis === 'horizontal'
            ? { x: rect.x, y: portY }
            : { x: rect.x + rect.width / 2, y: rect.y },
        outPort:
          expectedAxis === 'horizontal'
            ? { x: rect.x + rect.width, y: portY }
            : { x: rect.x + rect.width / 2, y: rect.y + rect.height },
      };
      cardRects[card.id] = rect;
      continue;
    }
    // Missing geometry for a card — fall back cleanly to localLayout
    return null;
  }

  let levelStart: number[] = Array.isArray(g.levelStart) ? (g.levelStart as number[]) : [];
  let levelEnd: number[] = Array.isArray(g.levelEnd) ? (g.levelEnd as number[]) : [];
  if (levelStart.length === 0 || levelEnd.length === 0) {
    const maxCol = cards.reduce((m, c) => Math.max(m, c.column), -1);
    levelStart = [];
    levelEnd = [];
    for (let col = 0; col <= maxCol; col += 1) {
      const colFrames = cards
        .filter((c) => c.column === col)
        .map((c) => frames[c.id])
        .filter((fr): fr is NonNullable<typeof fr> => Boolean(fr));
      if (colFrames.length === 0) {
        levelStart.push(FLOW_MARGIN);
        levelEnd.push(FLOW_MARGIN);
      } else if (expectedAxis === 'horizontal') {
        levelStart.push(Math.min(...colFrames.map((fr) => fr.x)));
        levelEnd.push(Math.max(...colFrames.map((fr) => fr.x + fr.width)));
      } else {
        levelStart.push(Math.min(...colFrames.map((fr) => fr.y)));
        levelEnd.push(Math.max(...colFrames.map((fr) => fr.y + fr.height)));
      }
    }
  }

  const linkPaths = Array.isArray(g.linkPaths)
    ? (g.linkPaths as NonNullable<FlowLayoutResult['geometry']>['linkPaths'])
    : [];
  const passes =
    g.passes && typeof g.passes === 'object'
      ? (g.passes as NonNullable<FlowLayoutResult['geometry']>['passes'])
      : {};

  const nonExternalNodes = nodes.filter((n) => !n.isExternal);
  const doneCount =
    typeof r.doneCount === 'number'
      ? r.doneCount
      : nonExternalNodes.filter((n) => n.standing === 'done').length;
  const canStartCount =
    typeof r.canStartCount === 'number'
      ? r.canStartCount
      : nonExternalNodes.filter((n) => n.standing === 'canStart').length;

  return {
    projectId: expectedProjectId,
    axis: expectedAxis,
    goalId: typeof r.goalId === 'number' ? r.goalId : null,
    columns: rawColumns,
    cards,
    nodes,
    links: Array.isArray(r.links) ? (r.links as FlowLayoutResult['links']) : [],
    outsideStubs: Array.isArray(r.outsideStubs)
      ? (r.outsideStubs as FlowLayoutResult['outsideStubs'])
      : [],
    readingOrder: Array.isArray(r.readingOrder) ? (r.readingOrder as number[]) : [],
    whereItsAt: typeof r.whereItsAt === 'string' ? r.whereItsAt : '',
    doneCount,
    canStartCount,
    geometry: {
      width,
      height,
      cardWidth,
      cardRects,
      frames,
      linkPaths,
      passes,
      levelStart,
      levelEnd,
    },
  };
}

export function ProjectTreeView({
  project,
  detail,
  axis,
  stepLabels,
  openStages,
  selectedStepId,
  weekStart = 'monday',
  proposal,
  modalOpen = false,
  isElectronBridge = false,
  fetchBridgeLayout,
  onSelectStep,
  onToggleStageOpen,
  onAddStep,
  onUpdateStep,
  onMoveStep,
  onSetStepLabel,
  onSetStepDue,
  onSetStepDueText,
  canReopenStep,
  onJumpToProject,
  onApplyProposal,
  onCancelProposal,
  onNewProject,
}: ProjectTreeViewProps): React.ReactElement {
  const ink = useInk();
  let reduceMotion = false;
  try {
    reduceMotion = useTheme().reduceMotion;
  } catch {
    reduceMotion = false;
  }

  const scrollRef = useRef<HTMLDivElement | null>(null);
  const [viewportWidth, setViewportWidth] = useState(1040);
  const [viewportHeight, setViewportHeight] = useState(640);
  const [scrollLeft, setScrollLeft] = useState(0);
  const [bridgeLayout, setBridgeLayout] = useState<FlowLayoutResult | null>(null);

  const [addingAfterId, setAddingAfterId] = useState<number | null>(null);
  const [plusText, setPlusText] = useState('');
  const [editingLabelCardId, setEditingLabelCardId] = useState<string | null>(null);
  const [datePickerStepId, setDatePickerStepId] = useState<number | null>(null);
  const [addingIdea, setAddingIdea] = useState(false);
  const [newIdeaTitle, setNewIdeaTitle] = useState('');
  const [firstStepTitle, setFirstStepTitle] = useState('');

  const [activeDrag, setActiveDrag] = useState<ActiveDragPayload | null>(null);
  const [externalTaskDrag, setExternalTaskDrag] = useState(false);
  const [dropTarget, setDropTarget] = useState<'top' | number | null>(null);
  const [moveRefusal, setMoveRefusal] = useState<{ target: 'top' | number; reason: string } | null>(null);
  const [contextMenu, setContextMenu] = useState<ContextMenuState | null>(null);
  const [hoveredCardId, setHoveredCardId] = useState<string | null>(null);

  // P-4: Track external task drags (e.g. from ProjectsColumn loose tasks) so start-drop-zone activates cleanly
  useEffect(() => {
    const onWinDragEnter = (e: DragEvent): void => {
      const types = Array.from(e.dataTransfer?.types ?? []);
      if (types.includes(DRAG_TASK_MIME) || types.includes('text/plain')) {
        setExternalTaskDrag(true);
      }
    };
    const clearExternal = (): void => {
      setExternalTaskDrag(false);
    };
    window.addEventListener('dragenter', onWinDragEnter);
    window.addEventListener('dragend', clearExternal);
    window.addEventListener('drop', clearExternal);
    return () => {
      window.removeEventListener('dragenter', onWinDragEnter);
      window.removeEventListener('dragend', clearExternal);
      window.removeEventListener('drop', clearExternal);
    };
  }, []);

  useEffect(() => {
    if (!moveRefusal) return;
    const id = setTimeout(() => setMoveRefusal(null), 4000);
    return () => clearTimeout(id);
  }, [moveRefusal]);

  const lastScrolledProjectRef = useRef<number | null>(null);
  const todayIso = useMemo(() => formatIsoDate(new Date()), []);
  const previewing = proposal !== null && project !== null && proposal.projectId === project.id;

  // Track viewport size cleanly with ResizeObserver
  useEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    const measure = (): void => {
      if (el.clientWidth > 0) setViewportWidth(el.clientWidth);
      if (el.clientHeight > 0) setViewportHeight(el.clientHeight);
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, [project?.id]);

  // Reset transient interaction states on project switch
  useEffect(() => {
    setAddingAfterId(null);
    setPlusText('');
    setEditingLabelCardId(null);
    setDatePickerStepId(null);
    setAddingIdea(false);
    setContextMenu(null);
    setActiveDrag(null);
    setDropTarget(null);
    setHoveredCardId(null);
    setBridgeLayout(null);
  }, [project?.id]);

  // Close date picker if selected step closes or changes
  useEffect(() => {
    if (datePickerStepId !== null && selectedStepId !== datePickerStepId) {
      setDatePickerStepId(null);
    }
  }, [selectedStepId, datePickerStepId]);

  // Close context menu on outside click or capture-phase Esc (UX-022)
  useEffect(() => {
    if (!contextMenu) return;
    const onDown = (): void => setContextMenu(null);
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setContextMenu(null);
      }
    };
    document.addEventListener('mousedown', onDown);
    window.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onDown);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [contextMenu]);

  // Keyboard Esc cascade for Tree view — guarded behind open modals (UX-027)
  useEffect(() => {
    const onKey = (e: KeyboardEvent): void => {
      if (e.key !== 'Escape' || e.defaultPrevented || modalOpen) return;
      if (addingAfterId !== null) {
        e.preventDefault();
        setAddingAfterId(null);
        setPlusText('');
      } else if (datePickerStepId !== null) {
        e.preventDefault();
        setDatePickerStepId(null);
      } else if (selectedStepId !== null) {
        e.preventDefault();
        onSelectStep(null);
      } else if (previewing) {
        e.preventDefault();
        onCancelProposal();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [
    modalOpen,
    addingAfterId,
    datePickerStepId,
    selectedStepId,
    previewing,
    onSelectStep,
    onCancelProposal,
  ]);

  const openStageIds = useMemo(
    () =>
      Object.entries(openStages)
        .filter(([, open]) => open)
        .map(([id]) => id),
    [openStages]
  );

  // Build simulated detail when AI Sort Preview is active (non-destructive overlay!)
  const effectiveDetail = useMemo<ProjectDetail | null>(() => {
    if (!detail) return null;
    if (!previewing || !proposal) return detail;
    const removeSet = new Set(proposal.remove.map((r) => `${r.toStepId}:${r.fromStepId}`));
    const addByTarget = new Map<number, number[]>();
    for (const a of proposal.add) {
      const list = addByTarget.get(a.toStepId) ?? [];
      list.push(a.fromStepId);
      addByTarget.set(a.toStepId, list);
    }
    return {
      ...detail,
      steps: detail.steps.map((s) => {
        const nextAfter = s.after.filter((d) => !removeSet.has(`${s.id}:${d}`));
        for (const extra of addByTarget.get(s.id) ?? []) {
          if (!nextAfter.includes(extra)) nextAfter.push(extra);
        }
        return { ...s, after: nextAfter };
      }),
    };
  }, [detail, previewing, proposal]);

  const proposedAddKeys = useMemo(() => {
    const set = new Set<string>();
    if (previewing && proposal) {
      for (const a of proposal.add) {
        set.add(`${a.toStepId}:${a.fromStepId}`);
      }
    }
    return set;
  }, [previewing, proposal]);

  // Synchronous local layout (zero-lag optimistic rendering)
  const localLayout = useMemo<FlowLayoutResult | null>(() => {
    if (!effectiveDetail) return null;
    const ghosts =
      previewing && proposal
        ? proposal.remove.map((r) => ({ task: r.toStepId, after: r.fromStepId }))
        : [];
    return computeFlowLayoutResult(effectiveDetail, {
      axis,
      labels: stepLabels,
      includeGeometry: true,
      availableWidth: Math.max(viewportWidth, 420),
      openStages: openStageIds,
      ghosts,
    });
  }, [effectiveDetail, previewing, proposal, axis, stepLabels, viewportWidth, openStageIds]);

  // Optional live sync with Swift bridge `projects.flowLayout` when running in Electron mode
  useEffect(() => {
    if (!isElectronBridge || !fetchBridgeLayout || !project || previewing) {
      setBridgeLayout(null);
      return;
    }
    let cancelled = false;
    void fetchBridgeLayout(project.id, {
      axis,
      includeGeometry: true,
      availableWidth: Math.max(viewportWidth, 420),
      openStages: openStageIds,
    })
      .then((res) => {
        if (!cancelled) {
          setBridgeLayout(normalizeBridgeFlowLayout(res, project.id, axis));
        }
      })
      .catch(() => {
        if (!cancelled) setBridgeLayout(null);
      });
    return () => {
      cancelled = true;
    };
  }, [
    isElectronBridge,
    fetchBridgeLayout,
    project,
    detail,
    axis,
    stepLabels,
    viewportWidth,
    openStageIds,
    previewing,
  ]);

  const layout =
    !previewing &&
    bridgeLayout &&
    bridgeLayout.projectId === project?.id &&
    bridgeLayout.axis === axis &&
    bridgeLayout.geometry
      ? bridgeLayout
      : localLayout;

  const geometry = layout?.geometry ?? null;

  // Scroll the Doing Now (or first Can Start) card into view when opening a project
  useEffect(() => {
    if (!project || !layout || !geometry || !scrollRef.current) return;
    if (lastScrolledProjectRef.current === project.id) return;
    lastScrolledProjectRef.current = project.id;

    const focusNode =
      layout.nodes.find((n) => n.standing === 'doingNow') ??
      layout.nodes.find((n) => n.standing === 'canStart');
    if (!focusNode) return;
    const frame = geometry.frames[focusNode.cardId];
    if (!frame) return;

    const el = scrollRef.current;
    const targetRight = frame.x + frame.width + FLOW_MARGIN;
    const targetBottom = frame.y + frame.height + FLOW_MARGIN;
    const nextLeft = targetRight > el.clientWidth ? Math.max(0, frame.x - FLOW_MARGIN) : 0;
    const nextTop = targetBottom > el.clientHeight ? Math.max(0, frame.y - FLOW_MARGIN) : 0;
    if (typeof el.scrollTo === 'function') {
      el.scrollTo({
        left: nextLeft,
        top: nextTop,
        behavior: reduceMotion ? 'auto' : 'smooth',
      });
    }
  }, [project, layout, geometry, reduceMotion]);

  const stepById = useMemo(() => {
    const map = new Map<number, ProjectStep>();
    if (detail) {
      for (const s of detail.steps) map.set(s.id, s);
    }
    return map;
  }, [detail]);

  const nodeById = useMemo(() => {
    const map = new Map<number, FlowNode>();
    if (layout) {
      for (const n of layout.nodes) map.set(n.stepId, n);
    }
    return map;
  }, [layout]);

  const ideas = useMemo(
    () =>
      (detail?.steps ?? []).filter(
        (s) => s.isIdea && s.status !== 'done' && s.status !== 'skipped'
      ),
    [detail]
  );

  // Compute exact rect of a step (either its own card or its row inside a stage)
  const getStepRect = (stepId: number): FlowRect | null => {
    if (!layout || !geometry) return null;
    const node = nodeById.get(stepId);
    if (!node) return null;
    const card = layout.cards.find((c) => c.id === node.cardId);
    const frame = geometry.frames[node.cardId];
    if (!card || !frame) return null;
    if (card.kind !== 'stage') {
      return { x: frame.x, y: frame.y, width: frame.width, height: frame.height };
    }
    const shape = computeStageShape(card, Boolean(openStages[card.id]), DEFAULT_FLOW_METRICS);
    const rowIdx = shape.rows.indexOf(stepId);
    if (rowIdx === -1) {
      return { x: frame.x, y: frame.y, width: frame.width, height: frame.height };
    }
    const rowTop =
      DEFAULT_FLOW_METRICS.stageTop +
      DEFAULT_FLOW_METRICS.stageHeader +
      rowIdx * DEFAULT_FLOW_METRICS.stageRow;
    return {
      x: frame.x,
      y: frame.y + rowTop,
      width: frame.width,
      height: DEFAULT_FLOW_METRICS.stageRow,
    };
  };

  // Evaluate drop verdict for a target step or top zone
  const getDropVerdict = (target: 'top' | number): StepMoveVerdict | null => {
    if (!activeDrag || !detail) return null;
    if (activeDrag.kind === 'idea') {
      if (target === 'top') return { allowed: true, add: [], remove: [] };
      return {
        allowed: true,
        add: [{ fromStepId: target, toStepId: activeDrag.stepId }],
        remove: [],
      };
    }
    return planStepMove(
      activeDrag.stepId,
      target === 'top' ? null : target,
      detail.steps
    );
  };

  const executeMoveStep = (
    movingId: number,
    target: 'top' | number
  ): void => {
    const afterId = target === 'top' ? null : target;
    Promise.resolve(onMoveStep(movingId, afterId))
      .then((res) => {
        if (typeof res === 'string' && res.trim()) {
          setMoveRefusal({ target, reason: res.trim() });
        }
      })
      .catch((err) => {
        const msg = err instanceof Error ? err.message : 'That move would create a loop';
        setMoveRefusal({ target, reason: msg });
      });
  };

  const handleStepDrop = (targetStepId: number, e: React.DragEvent): void => {
    e.preventDefault();
    e.stopPropagation();
    const ideaRaw = e.dataTransfer?.getData(DRAG_IDEA_MIME);
    const stepRaw =
      e.dataTransfer?.getData(DRAG_TASK_MIME) || e.dataTransfer?.getData('text/plain');
    const fallbackDrag = activeDrag;
    setDropTarget(null);
    setActiveDrag(null);
    setExternalTaskDrag(false);

    if (ideaRaw || fallbackDrag?.kind === 'idea') {
      const ideaId = ideaRaw ? Number(ideaRaw) : fallbackDrag?.stepId ?? 0;
      if (Number.isInteger(ideaId) && ideaId > 0) {
        onUpdateStep({ stepId: ideaId, isIdea: false, addAfter: [targetStepId] });
      }
      return;
    }

    const movingId = stepRaw ? Number(stepRaw) : fallbackDrag?.stepId ?? 0;
    if (!Number.isInteger(movingId) || movingId <= 0 || !detail || !project) return;
    // P-4: External loose task dragged from sidebar onto a step attaches it to this project after targetStepId
    const inProject = detail.steps.some((s) => s.id === movingId);
    if (!inProject) {
      onUpdateStep({ stepId: movingId, projectId: project.id, addAfter: [targetStepId] });
      return;
    }
    const verdict = planStepMove(movingId, targetStepId, detail.steps);
    if (!verdict.allowed) {
      setMoveRefusal({
        target: targetStepId,
        reason: verdict.reason ?? 'Cannot place step there',
      });
      return;
    }
    executeMoveStep(movingId, targetStepId);
  };

  const handleTopDrop = (e: React.DragEvent): void => {
    e.preventDefault();
    const ideaRaw = e.dataTransfer?.getData(DRAG_IDEA_MIME);
    const stepRaw =
      e.dataTransfer?.getData(DRAG_TASK_MIME) || e.dataTransfer?.getData('text/plain');
    const fallbackDrag = activeDrag;
    setDropTarget(null);
    setActiveDrag(null);
    setExternalTaskDrag(false);

    if (ideaRaw || fallbackDrag?.kind === 'idea') {
      const ideaId = ideaRaw ? Number(ideaRaw) : fallbackDrag?.stepId ?? 0;
      if (Number.isInteger(ideaId) && ideaId > 0) {
        onUpdateStep({ stepId: ideaId, isIdea: false });
      }
      return;
    }

    const movingId = stepRaw ? Number(stepRaw) : fallbackDrag?.stepId ?? 0;
    if (!Number.isInteger(movingId) || movingId <= 0 || !detail || !project) return;
    // P-4: External loose task dragged onto start-drop-zone attaches to project at the root
    const inProject = detail.steps.some((s) => s.id === movingId);
    if (!inProject) {
      onUpdateStep({ stepId: movingId, projectId: project.id });
      return;
    }
    const verdict = planStepMove(movingId, null, detail.steps);
    if (!verdict.allowed) {
      setMoveRefusal({
        target: 'top',
        reason: verdict.reason ?? 'Already starts on its own',
      });
      return;
    }
    executeMoveStep(movingId, 'top');
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  if (!project) {
    return (
      <div style={{ padding: `${SPACE.xl}px ${FLOW_MARGIN}px` }}>
        <EmptyState
          title="No projects yet."
          detail="A project is a goal with steps, and what each step waits on. Make one and its flow grows here."
          actionTitle={onNewProject ? 'New project' : undefined}
          onAction={onNewProject}
        />
      </div>
    );
  }

  if (!detail || !layout || !geometry) {
    return (
      <div style={{ padding: `${SPACE.xl}px ${FLOW_MARGIN}px` }}>
        <EmptyState title={`Getting ${project.name}`} busy />
      </div>
    );
  }

  const isEmpty = layout.cards.length === 0;
  const canvasWidth = Math.max(geometry.width, viewportWidth);
  const canvasHeight = Math.max(geometry.height, HEIGHT.regular * 3);
  const visibleBottom = Math.max(viewportHeight, canvasHeight + BOTTOM_ROOM);
  const horizontalOverflow = axis === 'horizontal' && canvasWidth > viewportWidth + 12;
  const canScrollLeft = horizontalOverflow && scrollLeft > 8;
  const canScrollRight = horizontalOverflow && scrollLeft + viewportWidth < canvasWidth - 12;
  const hiddenRightCount =
    horizontalOverflow && !isEmpty
      ? layout.cards.filter((c) => {
          const f = geometry.frames[c.id];
          return f && f.x + f.width * 0.4 > scrollLeft + viewportWidth - 24;
        }).length
      : 0;
  const paperFadeEdge = rgbaToCss(ink.paper);
  const paperFadeClear = rgbaToCss(withAlpha(ink.paper, 0));
  const panHorizontalBy = (delta: number): void => {
    const el = scrollRef.current;
    if (!el) return;
    const next = Math.max(0, Math.min(canvasWidth - viewportWidth, el.scrollLeft + delta));
    if (typeof el.scrollTo === 'function') {
      el.scrollTo({ left: next, behavior: reduceMotion ? 'auto' : 'smooth' });
    } else {
      el.scrollLeft = next;
    }
    setScrollLeft(next);
  };

  // Calculate smart popover & date card origins (never covering Doing Now card!)
  const openStep = selectedStepId !== null ? stepById.get(selectedStepId) ?? null : null;
  const openNode = selectedStepId !== null ? nodeById.get(selectedStepId) ?? null : null;
  const openStepRect = selectedStepId !== null ? getStepRect(selectedStepId) : null;

  let popoverOrigin: { x: number; y: number } | null = null;
  let dateCardOrigin: { x: number; y: number } | null = null;

  if (!previewing && openStep && openNode && openStepRect) {
    const doingRects: FlowRect[] = layout.nodes
      .filter((n) => n.standing === 'doingNow' && n.cardId !== openNode.cardId)
      .map((n) => geometry.frames[n.cardId])
      .filter((f): f is NonNullable<typeof f> => Boolean(f))
      .map((f) => ({ x: f.x, y: f.y, width: f.width, height: f.height }));

    const otherRects: FlowRect[] = layout.cards
      .filter((c) => c.id !== openNode.cardId)
      .map((c) => geometry.frames[c.id])
      .filter((f): f is NonNullable<typeof f> => Boolean(f))
      .map((f) => ({ x: f.x, y: f.y, width: f.width, height: f.height }));

    const seenWidth = Math.min(viewportWidth, canvasWidth - scrollLeft) - SPACE.s * 2;
    const bounds: FlowRect =
      seenWidth >= STEP_POPOVER_WIDTH + SPACE.l
        ? { x: scrollLeft + SPACE.s, y: SPACE.s, width: seenWidth, height: visibleBottom }
        : { x: SPACE.s, y: SPACE.s, width: canvasWidth - SPACE.s * 2, height: visibleBottom };

    const estPopoverHeight = 320;
    popoverOrigin = computePopoverOrigin({
      target: openStepRect,
      size: { width: STEP_POPOVER_WIDTH, height: estPopoverHeight },
      bounds,
      bottom: visibleBottom,
      keepClear: doingRects,
      others: otherRects,
    });

    if (datePickerStepId === openStep.id) {
      const unionMinX = Math.min(openStepRect.x, popoverOrigin.x);
      const unionMinY = Math.min(openStepRect.y, popoverOrigin.y);
      const unionMaxX = Math.max(
        openStepRect.x + openStepRect.width,
        popoverOrigin.x + STEP_POPOVER_WIDTH
      );
      const unionMaxY = Math.max(
        openStepRect.y + openStepRect.height,
        popoverOrigin.y + estPopoverHeight
      );
      dateCardOrigin = computePopoverOrigin({
        target: {
          x: unionMinX,
          y: unionMinY,
          width: unionMaxX - unionMinX,
          height: unionMaxY - unionMinY,
        },
        size: { width: STEP_DATE_CARD_WIDTH, height: 390 },
        bounds,
        bottom: visibleBottom,
        keepClear: doingRects,
        others: otherRects,
      });
    }
  }

  // PlusLine coordinates (next to trailing port across, or under bottom port down)
  const plusRect = addingAfterId !== null ? getStepRect(addingAfterId) : null;
  const plusOrigin = plusRect
    ? {
        x:
          axis === 'horizontal'
            ? Math.min(plusRect.x + plusRect.width + SPACE.l, canvasWidth - PLUS_LINE_WIDTH - SPACE.s)
            : Math.min(plusRect.x, canvasWidth - PLUS_LINE_WIDTH - SPACE.s),
        y:
          axis === 'horizontal'
            ? plusRect.y
            : plusRect.y + plusRect.height + SPACE.l,
      }
    : null;

  // StartDrop zone dimensions (first column across, first row band down)
  const firstLevelEnd = geometry.levelEnd[0] ?? FLOW_MARGIN;
  const startDropReach = firstLevelEnd + DEFAULT_FLOW_METRICS.columnGap / 2 - SPACE.s;
  const startDropWidth =
    axis === 'horizontal' ? Math.max(120, startDropReach - SPACE.s) : canvasWidth - SPACE.s * 2;
  const startDropHeight =
    axis === 'horizontal' ? Math.max(120, canvasHeight - SPACE.s * 2) : Math.max(110, startDropReach - SPACE.s);
  const startDropActive =
    dropTarget === 'top' && getDropVerdict('top')?.allowed === true;

  const isLoud = ink.style.loud !== null;
  const wireStrokeWidth = isLoud ? 3 : 1.75;

  // Group wires into 4 distinct stroke paths so shared bus segments never double-darken
  const wireLinkLookup = new Map<string, typeof layout.links>();
  for (const lk of layout.links) {
    if (!lk.id) continue;
    const list = wireLinkLookup.get(lk.id) ?? [];
    list.push(lk);
    wireLinkLookup.set(lk.id, list);
  }

  const wireGroups = {
    ghost: [] as string[],
    done: [] as string[],
    waiting: [] as string[],
    added: [] as string[],
  };

  for (const wire of geometry.linkPaths) {
    const d = wire.svgPath ?? buildRoundedElbowPath(wire.points, DEFAULT_FLOW_METRICS.elbowRadius);
    if (!d) continue;
    if (wire.isGhost) {
      wireGroups.ghost.push(d);
      continue;
    }
    const matchingLinks = wireLinkLookup.get(wire.id) ?? [];
    const isAdded =
      previewing &&
      matchingLinks.some((lk) => proposedAddKeys.has(`${lk.toStepId}:${lk.fromStepId}`));
    if (isAdded) {
      wireGroups.added.push(d);
    } else if (wire.done) {
      wireGroups.done.push(d);
    } else {
      wireGroups.waiting.push(d);
    }
  }

  const ideasMaxOffset = Math.max(0, canvasWidth - viewportWidth);
  const ideasTranslateX = Math.min(scrollLeft, ideasMaxOffset);
  const ideasWidth = Math.min(canvasWidth, viewportWidth);

  return (
    <div
      style={{
        display: 'flex',
        flexDirection: 'column',
        flex: 1,
        minHeight: 0,
        minWidth: 0,
      }}
    >
      {/* AI Sort Preview Banner */}
      {previewing && proposal && (
        <div
          style={{
            padding: `${SPACE.s}px ${FLOW_MARGIN}px 0`,
            flexShrink: 0,
          }}
        >
          <InfoCard tone="plain">
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <div
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.primary),
                }}
              >
                {proposal.reason}
              </div>
              <div
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                {formatProposalChangesSummary(proposal)}
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
                <MailButton
                  title="Apply"
                  size="compact"
                  disabled={proposal.add.length === 0 && proposal.remove.length === 0}
                  help="Apply this suggested order"
                  onClick={onApplyProposal}
                />
                <TextButton
                  title="Cancel"
                  tone="quiet"
                  help="Dismiss preview, Esc"
                  onClick={onCancelProposal}
                />
              </div>
            </div>
          </InfoCard>
        </div>
      )}

      {/* Clipped Flow Viewport with Horizontal Scroll Edge Fades & Pan Affordance */}
      <div
        style={{
          flex: 1,
          minHeight: 0,
          minWidth: 0,
          position: 'relative',
          overflow: 'hidden',
          display: 'flex',
          flexDirection: 'column',
        }}
      >
        {/* Bidirectional Scrollable Flow Canvas */}
        <div
          ref={scrollRef}
          data-testid="project-tree-canvas"
          data-axis={axis}
          onScroll={(e) => setScrollLeft(Math.max(0, e.currentTarget.scrollLeft))}
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              onSelectStep(null);
              setAddingAfterId(null);
              setDatePickerStepId(null);
            }
          }}
          style={{
            flex: 1,
            minHeight: 0,
            overflow: 'auto',
            position: 'relative',
          }}
        >
          <div
            style={{
              minWidth: canvasWidth,
              paddingBottom: BOTTOM_ROOM,
              position: 'relative',
            }}
          >
            {/* Graph Layer (P-3: overflow visible so StepPopover, StepDateCard, PlusLine & DropVerdictPill are never clipped) */}
            <div
              onClick={(e) => {
                if (e.target === e.currentTarget) {
                  onSelectStep(null);
                  setAddingAfterId(null);
                  setDatePickerStepId(null);
                }
              }}
              style={{
                position: 'relative',
                width: canvasWidth,
                height: isEmpty ? HEIGHT.regular * 4 : canvasHeight,
              }}
            >
            {isEmpty ? (
              <div
                style={{
                  padding: `${SPACE.xl}px ${FLOW_MARGIN}px`,
                  maxWidth: 420,
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.s,
                }}
              >
                <EmptyState
                  title={`No steps in ${project.name} yet`}
                  detail="Add the first step above or below and the dependency flow starts to grow."
                />
                <LineField
                  label="First step"
                  value={firstStepTitle}
                  onChange={setFirstStepTitle}
                  placeholder="First step"
                  typeStyle="note"
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && firstStepTitle.trim()) {
                      e.preventDefault();
                      onAddStep(firstStepTitle.trim());
                      setFirstStepTitle('');
                    }
                  }}
                />
              </div>
            ) : (
              <>
                {/* First Column / Row "Drop to wait on nothing" Zone (P-4: accepts sidebar loose task drags too) */}
                {!previewing && (
                  <div
                    data-testid="start-drop-zone"
                    onDragOver={(e) => {
                      if (activeDrag) {
                        const v = getDropVerdict('top');
                        if (!v?.allowed) return;
                      } else {
                        const types = Array.from(e.dataTransfer?.types ?? []);
                        if (
                          !externalTaskDrag &&
                          !types.includes(DRAG_TASK_MIME) &&
                          !types.includes('text/plain')
                        ) {
                          return;
                        }
                      }
                      e.preventDefault();
                      e.dataTransfer.dropEffect = 'move';
                      setDropTarget('top');
                    }}
                    onDragLeave={() => {
                      if (dropTarget === 'top') setDropTarget(null);
                    }}
                    onDrop={handleTopDrop}
                    style={{
                      position: 'absolute',
                      left: SPACE.s,
                      top: SPACE.s,
                      width: startDropWidth,
                      height: startDropHeight,
                      borderRadius: ink.radius.card,
                      backgroundColor: startDropActive
                        ? rgbaToCss(withAlpha(ink.accent, 0.12))
                        : 'transparent',
                      border: startDropActive
                        ? `${STROKE.focus}px dashed ${rgbaToCss(ink.accent)}`
                        : 'none',
                      pointerEvents: activeDrag || externalTaskDrag ? 'auto' : 'none',
                      zIndex: 0,
                      display: 'flex',
                      justifyContent: 'center',
                      alignItems: 'flex-start',
                      paddingTop: SPACE.s,
                      transition: 'background-color 120ms ease-out',
                    }}
                  >
                    {(startDropActive || moveRefusal?.target === 'top') && (
                      <span
                        data-testid={moveRefusal?.target === 'top' ? 'drop-verdict-pill' : undefined}
                        style={{
                          padding: `2px ${SPACE.s}px`,
                          borderRadius: ink.radius.compact,
                          backgroundColor: rgbaToCss(ink.raised),
                          border: `${STROKE.edge(ink)}px solid ${rgbaToCss(ink.rim)}`,
                          boxShadow: shadowsToCss(ink.floatingShadows),
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          fontWeight: 600,
                          color: rgbaToCss(
                            moveRefusal?.target === 'top' ? ink.secondary : ink.accentText
                          ),
                        }}
                      >
                        {moveRefusal?.target === 'top'
                          ? moveRefusal.reason
                          : activeDrag
                            ? 'Drop to wait on nothing'
                            : 'Drop to add at start'}
                      </span>
                    )}
                  </div>
                )}

                {/* SVG Orthogonal Wire Layer (1.75px, 3px Neubrutal, 8px rounded elbows) */}
                <svg
                  key={`wires-${geometry.width}-${axis}`}
                  data-testid="flow-wires-svg"
                  aria-hidden="true"
                  width={canvasWidth}
                  height={canvasHeight}
                  style={{
                    position: 'absolute',
                    inset: 0,
                    pointerEvents: 'none',
                    zIndex: 1,
                    overflow: 'hidden',
                  }}
                >
                  {wireGroups.ghost.length > 0 && (
                    <path
                      data-wire-group="ghost"
                      d={wireGroups.ghost.join(' ')}
                      fill="none"
                      stroke={rgbaToCss(withAlpha(ink.secondary, 0.2))}
                      strokeWidth={wireStrokeWidth}
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  )}
                  {wireGroups.done.length > 0 && (
                    <path
                      data-wire-group="done"
                      d={wireGroups.done.join(' ')}
                      fill="none"
                      stroke={rgbaToCss(doneMark(ink))}
                      strokeWidth={wireStrokeWidth}
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  )}
                  {wireGroups.waiting.length > 0 && (
                    <path
                      data-wire-group="waiting"
                      d={wireGroups.waiting.join(' ')}
                      fill="none"
                      stroke={rgbaToCss(isLoud ? ink.primary : withAlpha(ink.secondary, 0.42))}
                      strokeWidth={wireStrokeWidth}
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  )}
                  {wireGroups.added.length > 0 && (
                    <path
                      data-wire-group="added"
                      d={wireGroups.added.join(' ')}
                      fill="none"
                      stroke={rgbaToCss(ink.accent)}
                      strokeWidth={wireStrokeWidth}
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  )}
                </svg>

                {/* Cards Layer (Step Cards, Stage Cards, Outside Cards) */}
                {layout.cards.map((card) => {
                  const frame = geometry.frames[card.id];
                  if (!frame) return null;
                  const isTargetedCard = card.stepIds.some(
                    (id) => dropTarget === id || addingAfterId === id
                  );
                  const isSelectedCard =
                    !previewing && selectedStepId !== null && card.stepIds.includes(selectedStepId);
                  const isCardPlusActive =
                    !previewing &&
                    card.kind === 'step' &&
                    (isSelectedCard ||
                      hoveredCardId === card.id ||
                      card.stepIds.some((id) => addingAfterId === id));

                  return (
                    <div
                      key={card.id}
                      data-card-id={card.id}
                      data-card-kind={card.kind}
                      className="woozy-flow-card-motion"
                      onMouseEnter={() => setHoveredCardId(card.id)}
                      onMouseLeave={() =>
                        setHoveredCardId((cur) => (cur === card.id ? null : cur))
                      }
                      style={{
                        position: 'absolute',
                        left: 0,
                        top: 0,
                        width: frame.width,
                        transform: `translate3d(${frame.x}px, ${frame.y}px, 0)`,
                        zIndex: isCardPlusActive || isTargetedCard ? 5 : 2,
                      }}
                    >
                      {card.kind === 'outside' && card.outside ? (
                        <OutsideDependencyCard
                          outside={card.outside}
                          height={frame.height}
                          onJumpToProject={
                            card.outside.projectName && onJumpToProject
                              ? () => onJumpToProject(card.outside!.projectName!)
                              : undefined
                          }
                        />
                      ) : card.kind === 'stage' ? (
                        <StageFlowCard
                          card={card}
                          frameHeight={frame.height}
                          axis={axis}
                          open={Boolean(openStages[card.id])}
                          previewing={previewing}
                          editingLabel={editingLabelCardId === card.id}
                          selectedStepId={selectedStepId}
                          addingAfterId={addingAfterId}
                          dropTarget={dropTarget}
                          todayIso={todayIso}
                          stepById={stepById}
                          nodeById={nodeById}
                          getDropVerdict={getDropVerdict}
                          onToggleOpen={() => onToggleStageOpen(card.id)}
                          onStartEditLabel={() => setEditingLabelCardId(card.id)}
                          onCommitLabel={(val) => {
                            // P-4: Commit label across every step in the stage so grouping never splits
                            for (const sid of card.stepIds) {
                              onSetStepLabel(sid, val);
                            }
                            setEditingLabelCardId(null);
                          }}
                          onCancelEditLabel={() => setEditingLabelCardId(null)}
                          onSelectStep={(id) =>
                            onSelectStep(selectedStepId === id ? null : id)
                          }
                          onQuickToggleStatus={(step, standing) => {
                            if (standing === 'canStart') {
                              onUpdateStep({ stepId: step.id, status: 'in_progress' });
                            } else if (standing === 'doingNow') {
                              onUpdateStep({ stepId: step.id, status: 'done' });
                            } else if (
                              standing === 'done' &&
                              (!canReopenStep || canReopenStep(step.id))
                            ) {
                              onUpdateStep({ stepId: step.id, status: 'todo' });
                            }
                          }}
                          onOpenPlus={(id) => {
                            onSelectStep(null);
                            setAddingAfterId((cur) => (cur === id ? null : id));
                            setPlusText('');
                          }}
                          onDragStartStep={(id) => setActiveDrag({ kind: 'step', stepId: id })}
                          onDragEnd={() => {
                            setActiveDrag(null);
                            setDropTarget(null);
                          }}
                          onDragOverStep={(id) => setDropTarget(id)}
                          onDragLeaveStep={(id) => {
                            if (dropTarget === id) setDropTarget(null);
                          }}
                          onDropOnStep={handleStepDrop}
                          onContextMenuStep={(id, x, y) =>
                            setContextMenu({
                              stepId: id,
                              cardId: card.id,
                              isStageRow: true,
                              x,
                              y,
                            })
                          }
                        />
                      ) : (
                        (() => {
                          const sid = card.stepIds[0];
                          const step = sid !== undefined ? stepById.get(sid) : undefined;
                          const node = sid !== undefined ? nodeById.get(sid) : undefined;
                          if (!step || !node) return null;
                          return (
                            <SingleStepFlowCard
                              card={card}
                              step={step}
                              node={node}
                              frameHeight={frame.height}
                              axis={axis}
                              selected={!previewing && selectedStepId === step.id}
                              previewing={previewing}
                              editingLabel={editingLabelCardId === card.id}
                              addingAfter={addingAfterId === step.id}
                              isDropTargeted={dropTarget === step.id || moveRefusal?.target === step.id}
                              dropVerdict={
                                moveRefusal?.target === step.id
                                  ? { allowed: false, reason: 'loop', words: moveRefusal.reason }
                                  : dropTarget === step.id
                                    ? getDropVerdict(step.id)
                                    : null
                              }
                              todayIso={todayIso}
                              onSelect={() =>
                                onSelectStep(selectedStepId === step.id ? null : step.id)
                              }
                              onStartEditLabel={() => setEditingLabelCardId(card.id)}
                              onCommitLabel={(val) => {
                                onSetStepLabel(step.id, val);
                                setEditingLabelCardId(null);
                              }}
                              onCancelEditLabel={() => setEditingLabelCardId(null)}
                              onQuickToggleStatus={() => {
                                if (node.standing === 'canStart') {
                                  onUpdateStep({ stepId: step.id, status: 'in_progress' });
                                } else if (node.standing === 'doingNow') {
                                  onUpdateStep({ stepId: step.id, status: 'done' });
                                } else if (
                                  node.standing === 'done' &&
                                  (!canReopenStep || canReopenStep(step.id))
                                ) {
                                  onUpdateStep({ stepId: step.id, status: 'todo' });
                                }
                              }}
                              onOpenPlus={() => {
                                onSelectStep(null);
                                setAddingAfterId((cur) => (cur === step.id ? null : step.id));
                                setPlusText('');
                              }}
                              onDragStart={() => setActiveDrag({ kind: 'step', stepId: step.id })}
                              onDragEnd={() => {
                                setActiveDrag(null);
                                setDropTarget(null);
                              }}
                              onDragOver={() => setDropTarget(step.id)}
                              onDragLeave={() => {
                                if (dropTarget === step.id) setDropTarget(null);
                              }}
                              onDrop={(e) => handleStepDrop(step.id, e)}
                              onContextMenu={(x, y) =>
                                setContextMenu({
                                  stepId: step.id,
                                  cardId: card.id,
                                  isStageRow: false,
                                  x,
                                  y,
                                })
                              }
                            />
                          );
                        })()
                      )}
                    </div>
                  );
                })}

                {/* SVG 7px Port Dots Half Over Card Edges */}
                <svg
                  key={`ports-${geometry.width}-${axis}`}
                  data-testid="flow-ports-svg"
                  aria-hidden="true"
                  width={canvasWidth}
                  height={canvasHeight}
                  style={{
                    position: 'absolute',
                    inset: 0,
                    pointerEvents: 'none',
                    zIndex: 3,
                    overflow: 'hidden',
                  }}
                >
                  {layout.cards.map((card) => {
                    const frame = geometry.frames[card.id];
                    if (!frame) return null;
                    const r = PORT_DIAMETER / 2;
                    const satisfiedColor = rgbaToCss(doneMark(ink));
                    const waitingColor = rgbaToCss(
                      isLoud ? ink.primary : withAlpha(ink.secondary, 0.42)
                    );
                    const raisedCss = rgbaToCss(ink.raised);
                    const suppressOutPort =
                      !previewing &&
                      card.kind === 'step' &&
                      ((selectedStepId !== null && card.stepIds.includes(selectedStepId)) ||
                        hoveredCardId === card.id ||
                        card.stepIds.some((id) => addingAfterId === id));
                    return (
                      <g key={card.id}>
                        {card.hasInput && (
                          <>
                            <circle
                              cx={frame.inPort.x}
                              cy={frame.inPort.y}
                              r={r}
                              fill={raisedCss}
                            />
                            <circle
                              data-port="in"
                              data-satisfied={card.inputDone ? 'true' : 'false'}
                              cx={frame.inPort.x}
                              cy={frame.inPort.y}
                              r={r}
                              fill={card.inputDone ? satisfiedColor : waitingColor}
                            />
                          </>
                        )}
                        {card.hasOutput && !suppressOutPort && (
                          <>
                            <circle
                              cx={frame.outPort.x}
                              cy={frame.outPort.y}
                              r={r}
                              fill={raisedCss}
                            />
                            <circle
                              data-port="out"
                              data-satisfied={card.isDone ? 'true' : 'false'}
                              cx={frame.outPort.x}
                              cy={frame.outPort.y}
                              r={r}
                              fill={card.isDone ? satisfiedColor : waitingColor}
                            />
                          </>
                        )}
                      </g>
                    );
                  })}
                </svg>

                {/* Inline + Quick-Add Floating Input beside output port */}
                {!previewing && addingAfterId !== null && plusOrigin && (
                  <div
                    data-testid="plus-quick-add"
                    style={{
                      position: 'absolute',
                      left: plusOrigin.x,
                      top: plusOrigin.y,
                      zIndex: 18,
                    }}
                  >
                    <FloatingCard
                      width={PLUS_LINE_WIDTH}
                      style={{
                        padding: `${SPACE.s}px ${SPACE.m}px`,
                        borderRadius: ink.radius.card,
                        display: 'flex',
                        alignItems: 'center',
                        gap: SPACE.s,
                      }}
                    >
                      <StepMarkerFace standing="waiting" size={16} />
                      <div style={{ flex: 1, minWidth: 0 }}>
                        <LineField
                          label={`Add a step after ${stepById.get(addingAfterId)?.title ?? 'step'}`}
                          value={plusText}
                          onChange={setPlusText}
                          placeholder="A step after this one"
                          typeStyle="note"
                          autoFocus
                          onKeyDown={(e) => {
                            if (e.key === 'Enter') {
                              e.preventDefault();
                              const clean = plusText.trim();
                              if (clean) {
                                onAddStep(clean, { after: [addingAfterId] });
                              }
                              setPlusText('');
                              setAddingAfterId(null);
                            } else if (e.key === 'Escape') {
                              e.preventDefault();
                              e.stopPropagation();
                              setPlusText('');
                              setAddingAfterId(null);
                            }
                          }}
                        />
                      </div>
                    </FloatingCard>
                  </div>
                )}

                {/* Floating StepPopover & StepDateCard */}
                {!previewing && openStep && openNode && popoverOrigin && (
                  <div
                    data-testid="step-popover-anchor"
                    style={{
                      position: 'absolute',
                      left: popoverOrigin.x,
                      top: popoverOrigin.y,
                      zIndex: 25,
                    }}
                  >
                    <StepPopover
                      step={openStep}
                      standing={openNode.standing}
                      waitingOn={openNode.waitingText}
                      label={stepLabels[openStep.id] ?? null}
                      detail={detail}
                      layout={layout}
                      datePickerOpen={datePickerStepId === openStep.id}
                      canReopen={canReopenStep ? canReopenStep(openStep.id) : true}
                      onToggleDatePicker={() =>
                        setDatePickerStepId((cur) => (cur === openStep.id ? null : openStep.id))
                      }
                      onSelectStep={(id) => onSelectStep(id)}
                      onRename={(title) => onUpdateStep({ stepId: openStep.id, title })}
                      onSetStatus={(status) => onUpdateStep({ stepId: openStep.id, status })}
                      onSetPriority={(priority) => onUpdateStep({ stepId: openStep.id, priority })}
                      onSetLabel={(val) => onSetStepLabel(openStep.id, val)}
                      onAddDependency={(depId) =>
                        onUpdateStep({ stepId: openStep.id, addAfter: [depId] })
                      }
                      onRemoveDependency={(depId) =>
                        onUpdateStep({ stepId: openStep.id, removeAfter: [depId] })
                      }
                      onAddAfter={(title) => onAddStep(title, { after: [openStep.id] })}
                      onAddBeside={(title) => onAddStep(title, { after: openStep.after })}
                      onRemoveFromProject={() =>
                        onUpdateStep({ stepId: openStep.id, projectId: null })
                      }
                      onClose={() => {
                        setDatePickerStepId(null);
                        onSelectStep(null);
                      }}
                    />
                  </div>
                )}

                {!previewing && openStep && datePickerStepId === openStep.id && dateCardOrigin && (
                  <div
                    data-testid="step-date-card-anchor"
                    style={{
                      position: 'absolute',
                      left: dateCardOrigin.x,
                      top: dateCardOrigin.y,
                      zIndex: 30,
                    }}
                  >
                    <StepDateCard
                      step={openStep}
                      weekStart={weekStart}
                      onSelectDate={(isoDate, dueTime) =>
                        onSetStepDue(openStep.id, isoDate, dueTime)
                      }
                      onSelectDueText={
                        onSetStepDueText
                          ? (raw) => onSetStepDueText(openStep.id, raw)
                          : undefined
                      }
                      onClose={() => setDatePickerStepId(null)}
                    />
                  </div>
                )}
              </>
            )}
          </div>

          {/* Ideas List Anchored Cleanly Below the Flow Canvas */}
          <div
            data-testid="project-ideas-section"
            style={{
              width: ideasWidth,
              transform: `translate3d(${ideasTranslateX}px, 0, 0)`,
              padding: `0 ${FLOW_MARGIN}px`,
            }}
          >
            <div
              style={{
                height: 'var(--ink-hairline)',
                backgroundColor: rgbaToCss(ink.rule),
                marginTop: SPACE.m,
              }}
            />
            <SectionHeader
              title="Ideas"
              count={ideas.length > 0 ? ideas.length : undefined}
              trailing={
                ideas.length > 0 ? (
                  <span
                    style={{
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    Drag one onto a step to put it on the flow
                  </span>
                ) : undefined
              }
            />
            <div
              style={{
                display: 'flex',
                flexWrap: 'wrap',
                alignItems: 'center',
                gap: `${SPACE.xs}px ${SPACE.xl}px`,
              }}
            >
              {ideas.map((idea) => (
                <IdeaChipItem
                  key={idea.id}
                  idea={idea}
                  onDragStart={() => setActiveDrag({ kind: 'idea', stepId: idea.id })}
                  onDragEnd={() => {
                    setActiveDrag(null);
                    setDropTarget(null);
                  }}
                  onPutOnFlow={() => onUpdateStep({ stepId: idea.id, isIdea: false })}
                  onRemoveFromProject={() => onUpdateStep({ stepId: idea.id, projectId: null })}
                />
              ))}
              <Chip
                kind="add"
                title="Idea"
                label="Add an idea"
                help="Something to think about later, off the flow"
                onClick={() => setAddingIdea((o) => !o)}
              />
            </div>

            {addingIdea && (
              <div style={{ marginTop: SPACE.s, maxWidth: 420 }}>
                <LineField
                  label="An idea, not a step yet"
                  value={newIdeaTitle}
                  onChange={setNewIdeaTitle}
                  placeholder="An idea, not a step yet"
                  typeStyle="note"
                  autoFocus
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      const clean = newIdeaTitle.trim();
                      if (clean) {
                        onAddStep(clean, { isIdea: true });
                        setNewIdeaTitle('');
                      } else {
                        setAddingIdea(false);
                      }
                    } else if (e.key === 'Escape') {
                      e.preventDefault();
                      setAddingIdea(false);
                      setNewIdeaTitle('');
                    }
                  }}
                />
              </div>
            )}
          </div>
        </div>
        </div>

        {/* Left Edge Scroll Fade & Pan Cue */}
        {canScrollLeft && (
          <div
            style={{
              position: 'absolute',
              top: 0,
              bottom: 0,
              left: 0,
              width: 56,
              background: `linear-gradient(to right, ${paperFadeEdge} 24%, ${paperFadeClear} 100%)`,
              pointerEvents: 'none',
              zIndex: 12,
              display: 'flex',
              alignItems: 'flex-start',
              justifyContent: 'flex-start',
              paddingTop: SPACE.m,
              paddingLeft: SPACE.s,
            }}
          >
            <button
              type="button"
              aria-label="Scroll flow left"
              title="Scroll earlier steps into view"
              onClick={() => panHorizontalBy(-Math.round(viewportWidth * 0.65))}
              className="woozy-focusable"
              style={{
                pointerEvents: 'auto',
                display: 'inline-flex',
                alignItems: 'center',
                gap: 4,
                height: HEIGHT.compact,
                padding: `0 ${SPACE.s}px`,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.raised),
                border: `${boxEdgeWidth(ink, STROKE.edge(ink))}px solid ${rgbaToCss(
                  boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim)
                )}`,
                boxShadow: shadowsToCss(ink.objectShadows),
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                fontWeight: 500,
                cursor: 'pointer',
              }}
            >
              <ChevronLeft size={14} strokeWidth={2} aria-hidden="true" />
              <span>Earlier</span>
            </button>
          </div>
        )}

        {/* Right Edge Scroll Fade & Pan Cue */}
        {canScrollRight && (
          <div
            style={{
              position: 'absolute',
              top: 0,
              bottom: 0,
              right: 0,
              width: 72,
              background: `linear-gradient(to left, ${paperFadeEdge} 34%, ${paperFadeClear} 100%)`,
              pointerEvents: 'none',
              zIndex: 12,
              display: 'flex',
              alignItems: 'flex-start',
              justifyContent: 'flex-end',
              paddingTop: SPACE.m,
              paddingRight: SPACE.m,
            }}
          >
            <button
              type="button"
              data-testid="flow-scroll-right-cue"
              aria-label="Scroll flow right"
              title="Scroll downstream steps into view"
              onClick={() => panHorizontalBy(Math.round(viewportWidth * 0.65))}
              className="woozy-focusable"
              style={{
                pointerEvents: 'auto',
                display: 'inline-flex',
                alignItems: 'center',
                gap: 4,
                height: HEIGHT.compact,
                padding: `0 ${SPACE.s}px`,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.raised),
                border: `${boxEdgeWidth(ink, STROKE.edge(ink))}px solid ${rgbaToCss(
                  boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim)
                )}`,
                boxShadow: shadowsToCss(ink.objectShadows),
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                fontWeight: 500,
                whiteSpace: 'nowrap',
                cursor: 'pointer',
              }}
            >
              <span>
                {hiddenRightCount > 0 ? `${hiddenRightCount} more` : 'More'}
              </span>
              <ChevronRight size={14} strokeWidth={2} aria-hidden="true" />
            </button>
          </div>
        )}
      </div>

      {/* Step Right-Click Context Menu */}
      {contextMenu && stepById.get(contextMenu.stepId) && (
        <StepContextMenu
          step={stepById.get(contextMenu.stepId)!}
          standing={nodeById.get(contextMenu.stepId)?.standing ?? 'waiting'}
          label={stepLabels[contextMenu.stepId] ?? null}
          isStageRow={contextMenu.isStageRow}
          x={contextMenu.x}
          y={contextMenu.y}
          onClose={() => setContextMenu(null)}
          onStart={() => onUpdateStep({ stepId: contextMenu.stepId, status: 'in_progress' })}
          onDone={() => onUpdateStep({ stepId: contextMenu.stepId, status: 'done' })}
          onNotStarted={() => {
            const standing = nodeById.get(contextMenu.stepId)?.standing;
            if (standing === 'done' && canReopenStep && !canReopenStep(contextMenu.stepId)) {
              return;
            }
            onUpdateStep({ stepId: contextMenu.stepId, status: 'todo' });
          }}
          onAddAfter={() => {
            setAddingAfterId(contextMenu.stepId);
            setPlusText('');
          }}
          onEditLabel={() => setEditingLabelCardId(contextMenu.cardId)}
          onRemoveLabel={() => onSetStepLabel(contextMenu.stepId, null)}
          onSetDue={(isoDate) => onSetStepDue(contextMenu.stepId, isoDate)}
          onPickDate={() => {
            onSelectStep(contextMenu.stepId);
            setDatePickerStepId(contextMenu.stepId);
          }}
          onRemoveFromProject={() =>
            onUpdateStep({ stepId: contextMenu.stepId, projectId: null })
          }
        />
      )}
    </div>
  );
}

// MARK: - Single Step Flow Card

interface SingleStepFlowCardProps {
  readonly card: FlowCard;
  readonly step: ProjectStep;
  readonly node: FlowNode;
  readonly frameHeight: number;
  readonly axis: FlowAxis;
  readonly selected: boolean;
  readonly previewing: boolean;
  readonly editingLabel: boolean;
  readonly addingAfter: boolean;
  readonly isDropTargeted: boolean;
  readonly dropVerdict: StepMoveVerdict | null;
  readonly todayIso: string;
  readonly onSelect: () => void;
  readonly onStartEditLabel: () => void;
  readonly onCommitLabel: (val: string | null) => void;
  readonly onCancelEditLabel: () => void;
  readonly onQuickToggleStatus: () => void;
  readonly onOpenPlus: () => void;
  readonly onDragStart: () => void;
  readonly onDragEnd: () => void;
  readonly onDragOver: () => void;
  readonly onDragLeave: () => void;
  readonly onDrop: (e: React.DragEvent) => void;
  readonly onContextMenu: (x: number, y: number) => void;
}

function SingleStepFlowCard({
  card,
  step,
  node,
  frameHeight,
  axis,
  selected,
  previewing,
  editingLabel,
  addingAfter,
  isDropTargeted,
  dropVerdict,
  todayIso,
  onSelect,
  onStartEditLabel,
  onCommitLabel,
  onCancelEditLabel,
  onQuickToggleStatus,
  onOpenPlus,
  onDragStart,
  onDragEnd,
  onDragOver,
  onDragLeave,
  onDrop,
  onContextMenu,
}: SingleStepFlowCardProps): React.ReactElement {
  const ink = useInk();
  let reduceMotion = false;
  try {
    reduceMotion = useTheme().reduceMotion;
  } catch {
    reduceMotion = false;
  }

  const [hover, setHover] = useState(false);
  const [plusHover, setPlusHover] = useState(false);

  const isDoing = node.standing === 'doingNow';
  const isDone = node.standing === 'done';
  const isCanStart = node.standing === 'canStart';
  const dropAllowed = isDropTargeted && dropVerdict?.allowed === true;

  const bodyTypo = resolveRoleTypography(ink, 'body', node.isGoal ? 600 : 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const dueShort = formatShortDue(step.dueDate);
  const late = isStepOverdue(step.dueDate, node.standing, todayIso);
  const showPlus = !previewing && (hover || plusHover || selected || addingAfter);

  const isRuled = ink.style.cards === 'ruled';
  const isInvertedSelected = selected && ink.style.selection === 'inverted';

  const cardBg = isInvertedSelected
    ? 'transparent'
    : selected || dropAllowed
      ? rgbaToCss(withAlpha(ink.accent, 0.12))
      : hover
        ? rgbaToCss(ink.hover)
        : 'transparent';

  const cardBorder = dropAllowed
    ? `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}`
    : `${edgeW}px solid ${rgbaToCss(edgeColor)}`;

  const cardShadow = isRuled
    ? undefined
    : isDoing
      ? shadowsToCss(ink.floatingShadows)
      : shadowsToCss(ink.objectShadows);

  const fgPrimary = isInvertedSelected ? ink.paper : isDone ? ink.secondary : ink.primary;
  const fgSecondary = isInvertedSelected ? withAlpha(ink.paper, 0.78) : ink.secondary;
  const fgAccent = isInvertedSelected ? ink.paper : ink.accentText;

  return (
    <div
      data-testid={`step-card-${step.id}`}
      data-standing={node.standing}
      draggable={!previewing && !isDone}
      onDragStart={(e) => {
        if (previewing || isDone) return;
        e.dataTransfer.setData(DRAG_TASK_MIME, String(step.id));
        e.dataTransfer.setData('text/plain', String(step.id));
        e.dataTransfer.effectAllowed = 'move';
        onDragStart();
      }}
      onDragEnd={onDragEnd}
      onDragOver={(e) => {
        if (previewing) return;
        e.preventDefault();
        e.stopPropagation();
        onDragOver();
      }}
      onDragLeave={onDragLeave}
      onDrop={onDrop}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      onContextMenu={(e) => {
        if (previewing) return;
        e.preventDefault();
        e.stopPropagation();
        onContextMenu(e.clientX, e.clientY);
      }}
      style={{
        position: 'relative',
        minHeight: frameHeight,
        borderRadius: ink.radius.card,
        backgroundColor: isInvertedSelected
          ? rgbaToCss(ink.primary)
          : isRuled
            ? 'transparent'
            : rgbaToCss(ink.raised),
        border: cardBorder,
        boxShadow: cardShadow,
      }}
    >
      {/* Doing Now subtle synchronized pulse edge */}
      {isDoing && !reduceMotion && (
        <span
          aria-hidden="true"
          className="woozy-doing-pulse-edge"
          style={{
            position: 'absolute',
            inset: -1,
            borderRadius: ink.radius.card,
            border: `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}`,
            pointerEvents: 'none',
          }}
        />
      )}

      {/* Interactive card face */}
      <div
        role="button"
        tabIndex={0}
        title={step.title}
        aria-label={`${step.title}, ${node.standing}`}
        aria-pressed={selected}
        onClick={(e) => {
          e.stopPropagation();
          if (!previewing) onSelect();
        }}
        onKeyDown={(e) => {
          if ((e.key === 'Enter' || e.key === ' ') && !previewing) {
            e.preventDefault();
            onSelect();
          }
        }}
        className="woozy-focusable"
        style={{
          borderRadius: ink.radius.card,
          backgroundColor: cardBg,
          padding: `${SPACE.s + 2}px ${SPACE.m}px`,
          minHeight: frameHeight,
          cursor: previewing ? 'default' : 'pointer',
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'center',
          gap: SPACE.xs,
          transition: 'background-color 120ms ease-out',
        }}
      >
        {/* Optional short Label line above title (max 40 chars) */}
        {(card.label || editingLabel) && (
          <div
            onClick={(e) => {
              e.stopPropagation();
              if (!previewing && !editingLabel) onStartEditLabel();
            }}
            style={{
              paddingLeft: 24,
              minHeight: 16,
            }}
          >
            {editingLabel ? (
              <LabelInlineEditor
                initial={card.label ?? ''}
                placeholder="Add a label"
                onCommit={onCommitLabel}
                onCancel={onCancelEditLabel}
              />
            ) : (
              <span
                title="Click to rename label"
                style={{
                  display: 'block',
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  lineHeight: '16px',
                  color: rgbaToCss(fgSecondary),
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                }}
              >
                {card.label}
              </span>
            )}
          </div>
        )}

        {/* Main Row: Status Mark + Title + Trailing Due / Goal Flag */}
        <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
          <button
            type="button"
            disabled={previewing || node.standing === 'waiting'}
            aria-label={
              isCanStart
                ? `Start ${step.title}`
                : isDoing
                  ? `Complete ${step.title}`
                  : isDone
                    ? `Reset ${step.title}`
                    : `${step.title} is waiting`
            }
            title={
              isCanStart
                ? 'Start, doing it now'
                : isDoing
                  ? 'Mark done'
                  : isDone
                    ? 'Reset to not started'
                    : 'Waiting on earlier steps'
            }
            onClick={(e) => {
              e.stopPropagation();
              if (!previewing && node.standing !== 'waiting') {
                onQuickToggleStatus();
              }
            }}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: 24,
              height: 24,
              marginLeft: -4,
              marginTop: -2,
              padding: 0,
              border: 'none',
              borderRadius: '9999px',
              background: 'transparent',
              cursor:
                !previewing && node.standing !== 'waiting' ? 'pointer' : 'default',
              flexShrink: 0,
            }}
          >
            <StepMarkerFace standing={node.standing} size={16} pulse={isDoing} />
          </button>

          <div style={{ flex: 1, minWidth: 0 }}>
            <div
              style={{
                fontFamily: bodyTypo.fontFamily,
                fontSize: bodyTypo.fontSizePx,
                fontWeight: bodyTypo.fontWeight,
                lineHeight: '20px',
                color: rgbaToCss(fgPrimary),
                display: '-webkit-box',
                WebkitLineClamp: 2,
                WebkitBoxOrient: 'vertical',
                overflow: 'hidden',
                wordBreak: 'break-word',
              }}
            >
              {displayStepTitle(step.title)}
            </div>

            {isDoing && (
              <div
                style={{
                  marginTop: SPACE.hair,
                  fontFamily: noteSemiTypo.fontFamily,
                  fontSize: noteSemiTypo.fontSizePx,
                  fontWeight: 600,
                  color: rgbaToCss(fgAccent),
                  lineHeight: '16px',
                }}
              >
                Doing now
              </div>
            )}
          </div>

          {(dueShort || node.isGoal) && (
            <div
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: SPACE.xs,
                flexShrink: 0,
                paddingTop: 2,
              }}
            >
              {node.isGoal && (
                <span
                  title="Project goal"
                  style={{
                    display: 'inline-flex',
                    color: rgbaToCss(fgSecondary),
                  }}
                >
                  <Flag size={11} strokeWidth={2.2} fill="currentColor" />
                </span>
              )}
              {dueShort && (
                <span
                  style={{
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(late && !isInvertedSelected ? ink.red : fgSecondary),
                    whiteSpace: 'nowrap',
                  }}
                >
                  {dueShort}
                </span>
              )}
            </div>
          )}
        </div>
      </div>

      {/* Trailing + Button by output port */}
      {!previewing && (
        <button
          type="button"
          aria-label={`Add a step after ${step.title}`}
          title="Add a step after this one"
          onClick={(e) => {
            e.stopPropagation();
            onOpenPlus();
          }}
          onMouseEnter={() => setPlusHover(true)}
          onMouseLeave={() => setPlusHover(false)}
          className="woozy-focusable"
          style={{
            position: 'absolute',
            left: axis === 'vertical' ? `calc(50% - ${PLUS_SIZE / 2}px)` : undefined,
            right: axis === 'horizontal' ? -PLUS_SIZE / 2 : undefined,
            top: axis === 'horizontal' ? DEFAULT_FLOW_METRICS.portOffset - PLUS_SIZE / 2 : undefined,
            bottom: axis === 'vertical' ? -PLUS_SIZE / 2 : undefined,
            width: PLUS_SIZE,
            height: PLUS_SIZE,
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: 0,
            borderRadius: ink.style.squareShapes ? 0 : '9999px',
            backgroundColor: rgbaToCss(ink.raised),
            border: `${STROKE.edge(ink)}px solid ${rgbaToCss(plusHover ? ink.accent : ink.rule)}`,
            color: rgbaToCss(plusHover ? ink.accent : ink.secondary),
            cursor: 'pointer',
            opacity: showPlus ? 1 : 0,
            pointerEvents: showPlus ? 'auto' : 'none',
            transition: 'opacity 120ms ease-out, border-color 120ms ease-out',
            zIndex: 6,
          }}
        >
          <Plus size={12} strokeWidth={2.4} />
        </button>
      )}

      {/* Drag-over verdict pill ("After <step>" or refusal reason) */}
      {isDropTargeted && dropVerdict && (
        <DropVerdictPill
          allowed={dropVerdict.allowed}
          text={
            dropVerdict.allowed
              ? `After ${formatDropHintTitle(step.title)}`
              : dropVerdict.words
          }
        />
      )}
    </div>
  );
}

// MARK: - Stage Card (Collapsed & Expanded Multi-Step Group)

interface StageFlowCardProps {
  readonly card: FlowCard;
  readonly frameHeight: number;
  readonly axis: FlowAxis;
  readonly open: boolean;
  readonly previewing: boolean;
  readonly editingLabel: boolean;
  readonly selectedStepId: number | null;
  readonly addingAfterId: number | null;
  readonly dropTarget: 'top' | number | null;
  readonly todayIso: string;
  readonly stepById: Map<number, ProjectStep>;
  readonly nodeById: Map<number, FlowNode>;
  readonly getDropVerdict: (target: 'top' | number) => StepMoveVerdict | null;
  readonly onToggleOpen: () => void;
  readonly onStartEditLabel: () => void;
  readonly onCommitLabel: (val: string | null) => void;
  readonly onCancelEditLabel: () => void;
  readonly onSelectStep: (stepId: number) => void;
  readonly onQuickToggleStatus: (step: ProjectStep, standing: StepStanding) => void;
  readonly onOpenPlus: (stepId: number) => void;
  readonly onDragStartStep: (stepId: number) => void;
  readonly onDragEnd: () => void;
  readonly onDragOverStep: (stepId: number) => void;
  readonly onDragLeaveStep: (stepId: number) => void;
  readonly onDropOnStep: (targetStepId: number, e: React.DragEvent) => void;
  readonly onContextMenuStep: (stepId: number, x: number, y: number) => void;
}

function StageFlowCard({
  card,
  frameHeight,
  open,
  previewing,
  editingLabel,
  selectedStepId,
  addingAfterId,
  dropTarget,
  todayIso,
  stepById,
  nodeById,
  getDropVerdict,
  onToggleOpen,
  onStartEditLabel,
  onCommitLabel,
  onCancelEditLabel,
  onSelectStep,
  onQuickToggleStatus,
  onOpenPlus,
  onDragStartStep,
  onDragEnd,
  onDragOverStep,
  onDragLeaveStep,
  onDropOnStep,
  onContextMenuStep,
}: StageFlowCardProps): React.ReactElement {
  const ink = useInk();
  const [headerHover, setHeaderHover] = useState(false);

  const shape = computeStageShape(card, open, DEFAULT_FLOW_METRICS);
  const nodes = card.stepIds
    .map((id) => nodeById.get(id))
    .filter((n): n is FlowNode => Boolean(n));
  const doneCount = nodes.filter((n) => n.standing === 'done').length;
  const hasDoing = nodes.some((n) => n.standing === 'doingNow');
  const countText = formatStageHeader(doneCount, nodes.length);

  const bodySemiTypo = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const isRuled = ink.style.cards === 'ruled';

  // P-14: Collapsed done stage cards remain valid drop targets (attach after last step in the stage)
  const foldedDropStepId =
    card.isDone && !open && card.stepIds.length > 0
      ? card.stepIds[card.stepIds.length - 1]
      : null;
  const isFoldedTargeted = foldedDropStepId !== null && dropTarget === foldedDropStepId;
  const foldedVerdict = isFoldedTargeted && foldedDropStepId !== null ? getDropVerdict(foldedDropStepId) : null;

  return (
    <div
      data-testid={`stage-card-${card.id}`}
      aria-label={
        card.label
          ? `${card.label}, stage of ${nodes.length} steps`
          : `Stage of ${nodes.length} steps`
      }
      onDragOver={(e) => {
        if (previewing || foldedDropStepId === null) return;
        e.preventDefault();
        e.dataTransfer.dropEffect = 'move';
        onDragOverStep(foldedDropStepId);
      }}
      onDragLeave={() => {
        if (foldedDropStepId !== null) onDragLeaveStep(foldedDropStepId);
      }}
      onDrop={(e) => {
        if (previewing || foldedDropStepId === null) return;
        onDropOnStep(foldedDropStepId, e);
      }}
      style={{
        position: 'relative',
        minHeight: frameHeight,
        borderRadius: ink.radius.card,
        backgroundColor: isFoldedTargeted
          ? rgbaToCss(withAlpha(ink.accent, 0.08))
          : isRuled
            ? 'transparent'
            : rgbaToCss(ink.raised),
        border: isFoldedTargeted
          ? `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}`
          : `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: isRuled
          ? undefined
          : hasDoing
            ? shadowsToCss(ink.floatingShadows)
            : shadowsToCss(ink.objectShadows),
        paddingTop: DEFAULT_FLOW_METRICS.stageTop,
        paddingBottom:
          shape.rows.length > 0 || shape.toggle
            ? DEFAULT_FLOW_METRICS.stageBottom
            : DEFAULT_FLOW_METRICS.stageTop,
        display: 'flex',
        flexDirection: 'column',
      }}
    >
      {isFoldedTargeted && foldedVerdict && (
        <DropVerdictPill
          allowed={foldedVerdict.allowed}
          text={
            foldedVerdict.allowed
              ? `After ${card.label ?? 'stage'}`
              : foldedVerdict.reason ?? 'Cannot drop here'
          }
        />
      )}
      {/* Stage Header */}
      <div
        onMouseEnter={() => setHeaderHover(true)}
        onMouseLeave={() => setHeaderHover(false)}
        onClick={() => {
          if (card.isDone && !editingLabel) onToggleOpen();
        }}
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          height: DEFAULT_FLOW_METRICS.stageHeader,
          paddingLeft: SPACE.m,
          paddingRight: SPACE.m,
          cursor: card.isDone && !editingLabel ? 'pointer' : 'default',
        }}
      >
        {card.isDone && <StepMarkerFace standing="done" size={16} />}

        {editingLabel ? (
          <div style={{ flex: 1, minWidth: 80 }} onClick={(e) => e.stopPropagation()}>
            <LabelInlineEditor
              initial={card.label ?? ''}
              placeholder="Name this stage"
              typeStyle="body"
              weight={600}
              onCommit={onCommitLabel}
              onCancel={onCancelEditLabel}
            />
          </div>
        ) : card.label ? (
          <button
            type="button"
            disabled={previewing}
            title={`Rename stage "${card.label}"`}
            onClick={(e) => {
              e.stopPropagation();
              if (!previewing) onStartEditLabel();
            }}
            className="woozy-focusable"
            style={{
              maxWidth: '62%',
              padding: `0 ${EDGE.word}px`,
              marginLeft: -EDGE.word,
              height: DEFAULT_FLOW_METRICS.stageHeader,
              border: 'none',
              borderRadius: ink.radius.compact,
              background: 'transparent',
              fontFamily: bodySemiTypo.fontFamily,
              fontSize: bodySemiTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.primary),
              cursor: previewing ? 'default' : 'pointer',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
              textAlign: 'left',
            }}
          >
            {card.label}
          </button>
        ) : null}

        <span
          className="woozy-tabular-nums"
          style={{
            fontFamily: !card.label && !editingLabel ? noteSemiTypo.fontFamily : noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            fontWeight: !card.label && !editingLabel ? 600 : 400,
            color: rgbaToCss(ink.secondary),
            whiteSpace: 'nowrap',
            flexShrink: 0,
          }}
        >
          {countText}
        </span>

        {!card.label && !editingLabel && !previewing && (
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation();
              onStartEditLabel();
            }}
            className="woozy-focusable"
            style={{
              border: 'none',
              background: 'transparent',
              padding: `0 ${SPACE.xs}px`,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
              cursor: 'pointer',
              opacity: headerHover ? 1 : 0,
              transition: 'opacity 120ms ease-out',
              whiteSpace: 'nowrap',
            }}
          >
            Name this stage
          </button>
        )}

        <div style={{ flex: 1 }} />

        {shape.folded && (
          <ChevronDown
            size={ICON_SIZE.inline}
            strokeWidth={2.2}
            color={rgbaToCss(ink.secondary)}
          />
        )}
      </div>

      {/* Stage Step Rows */}
      {shape.rows.map((stepId) => {
        const step = stepById.get(stepId);
        const node = nodeById.get(stepId);
        if (!step || !node) return null;
        return (
          <StageStepRow
            key={stepId}
            step={step}
            node={node}
            selected={!previewing && selectedStepId === stepId}
            previewing={previewing}
            addingAfter={addingAfterId === stepId}
            isDropTargeted={dropTarget === stepId}
            dropVerdict={dropTarget === stepId ? getDropVerdict(stepId) : null}
            todayIso={todayIso}
            onSelect={() => onSelectStep(stepId)}
            onQuickToggle={() => onQuickToggleStatus(step, node.standing)}
            onOpenPlus={() => onOpenPlus(stepId)}
            onDragStart={() => onDragStartStep(stepId)}
            onDragEnd={onDragEnd}
            onDragOver={() => onDragOverStep(stepId)}
            onDragLeave={() => onDragLeaveStep(stepId)}
            onDrop={(e) => onDropOnStep(stepId, e)}
            onContextMenu={(x, y) => onContextMenuStep(stepId, x, y)}
          />
        );
      })}

      {/* Show all / Show fewer past 4 rows */}
      {shape.toggle && (
        <div
          style={{
            height: DEFAULT_FLOW_METRICS.stageRow,
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.xs,
            paddingLeft: SPACE.m + 24,
          }}
        >
          {shape.toggle.kind === 'more' && (
            <>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                {shape.toggle.hidden} more
              </span>
              <Dot color={ink.secondary} size={3} />
            </>
          )}
          <TextButton
            title={shape.toggle.kind === 'fewer' ? 'Show fewer' : 'Show all'}
            tone="accent"
            onClick={(e) => {
              e.stopPropagation();
              onToggleOpen();
            }}
          />
        </div>
      )}
    </div>
  );
}

function StageStepRow({
  step,
  node,
  selected,
  previewing,
  addingAfter,
  isDropTargeted,
  dropVerdict,
  todayIso,
  onSelect,
  onQuickToggle,
  onOpenPlus,
  onDragStart,
  onDragEnd,
  onDragOver,
  onDragLeave,
  onDrop,
  onContextMenu,
}: {
  readonly step: ProjectStep;
  readonly node: FlowNode;
  readonly selected: boolean;
  readonly previewing: boolean;
  readonly addingAfter: boolean;
  readonly isDropTargeted: boolean;
  readonly dropVerdict: StepMoveVerdict | null;
  readonly todayIso: string;
  readonly onSelect: () => void;
  readonly onQuickToggle: () => void;
  readonly onOpenPlus: () => void;
  readonly onDragStart: () => void;
  readonly onDragEnd: () => void;
  readonly onDragOver: () => void;
  readonly onDragLeave: () => void;
  readonly onDrop: (e: React.DragEvent) => void;
  readonly onContextMenu: (x: number, y: number) => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const [plusHover, setPlusHover] = useState(false);

  const isDoing = node.standing === 'doingNow';
  const isDone = node.standing === 'done';
  const dropAllowed = isDropTargeted && dropVerdict?.allowed === true;
  const dueShort = formatShortDue(step.dueDate);
  const late = isStepOverdue(step.dueDate, node.standing, todayIso);
  const showPlus = !previewing && (hover || plusHover || selected || addingAfter);

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const isInvertedSelected = selected && ink.style.selection === 'inverted';
  const rowPrimary = isInvertedSelected ? ink.paper : isDone ? ink.secondary : ink.primary;
  const rowSecondary = isInvertedSelected ? withAlpha(ink.paper, 0.78) : ink.secondary;
  const rowAccent = isInvertedSelected ? ink.paper : ink.accentText;

  return (
    <div
      data-testid={`stage-step-row-${step.id}`}
      draggable={!previewing && !isDone}
      onDragStart={(e) => {
        if (previewing || isDone) return;
        e.dataTransfer.setData(DRAG_TASK_MIME, String(step.id));
        e.dataTransfer.setData('text/plain', String(step.id));
        e.dataTransfer.effectAllowed = 'move';
        onDragStart();
      }}
      onDragEnd={onDragEnd}
      onDragOver={(e) => {
        if (previewing) return;
        e.preventDefault();
        e.stopPropagation();
        onDragOver();
      }}
      onDragLeave={onDragLeave}
      onDrop={onDrop}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      onContextMenu={(e) => {
        if (previewing) return;
        e.preventDefault();
        e.stopPropagation();
        onContextMenu(e.clientX, e.clientY);
      }}
      style={{
        position: 'relative',
        height: DEFAULT_FLOW_METRICS.stageRow,
        marginLeft: SPACE.xs,
        marginRight: SPACE.xs,
        borderRadius: ink.radius.control,
        backgroundColor: isInvertedSelected
          ? rgbaToCss(ink.primary)
          : selected || dropAllowed
            ? rgbaToCss(withAlpha(ink.accent, 0.12))
            : hover
              ? rgbaToCss(ink.hover)
              : 'transparent',
        outline: dropAllowed ? `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}` : 'none',
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        cursor: previewing ? 'default' : 'pointer',
        transition: 'background-color 120ms ease-out',
      }}
      onClick={(e) => {
        e.stopPropagation();
        if (!previewing) onSelect();
      }}
      title={step.title}
    >
      <button
        type="button"
        disabled={previewing || node.standing === 'waiting'}
        aria-label={`Toggle ${step.title}`}
        onClick={(e) => {
          e.stopPropagation();
          if (!previewing && node.standing !== 'waiting') onQuickToggle();
        }}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: 22,
          height: 22,
          marginLeft: -3,
          padding: 0,
          border: 'none',
          background: 'transparent',
          cursor: !previewing && node.standing !== 'waiting' ? 'pointer' : 'default',
          flexShrink: 0,
        }}
      >
        <StepMarkerFace standing={node.standing} size={15} pulse={isDoing} />
      </button>

      <span
        style={{
          flex: 1,
          minWidth: 0,
          fontFamily: bodyTypo.fontFamily,
          fontSize: bodyTypo.fontSizePx,
          color: rgbaToCss(rowPrimary),
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          whiteSpace: 'nowrap',
        }}
      >
        {displayStepTitle(step.title)}
      </span>

      {isDoing ? (
        <span
          style={{
            fontFamily: noteSemiTypo.fontFamily,
            fontSize: noteSemiTypo.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(rowAccent),
            whiteSpace: 'nowrap',
            flexShrink: 0,
          }}
        >
          Doing now
        </span>
      ) : dueShort ? (
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(late && !isInvertedSelected ? ink.red : rowSecondary),
            whiteSpace: 'nowrap',
            flexShrink: 0,
          }}
        >
          {dueShort}
        </span>
      ) : null}

      {!previewing && (
        <button
          type="button"
          aria-label={`Add a step after ${step.title}`}
          title="Add a step after this one"
          onClick={(e) => {
            e.stopPropagation();
            onOpenPlus();
          }}
          onMouseEnter={() => setPlusHover(true)}
          onMouseLeave={() => setPlusHover(false)}
          className="woozy-focusable"
          style={{
            position: 'absolute',
            right: -(PLUS_SIZE / 2 + SPACE.xs),
            top: `calc(50% - ${PLUS_SIZE / 2}px)`,
            width: PLUS_SIZE,
            height: PLUS_SIZE,
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: 0,
            borderRadius: ink.style.squareShapes ? 0 : '9999px',
            backgroundColor: rgbaToCss(ink.raised),
            border: `${STROKE.edge(ink)}px solid ${rgbaToCss(plusHover ? ink.accent : ink.rule)}`,
            color: rgbaToCss(plusHover ? ink.accent : ink.secondary),
            cursor: 'pointer',
            opacity: showPlus ? 1 : 0,
            pointerEvents: showPlus ? 'auto' : 'none',
            zIndex: 6,
          }}
        >
          <Plus size={12} strokeWidth={2.4} />
        </button>
      )}

      {isDropTargeted && dropVerdict && (
        <DropVerdictPill
          allowed={dropVerdict.allowed}
          text={
            dropVerdict.allowed
              ? `After ${formatDropHintTitle(step.title)}`
              : dropVerdict.words
          }
        />
      )}
    </div>
  );
}

// MARK: - Outside Dependency Card (Other Project / Loose Task)

function OutsideDependencyCard({
  outside,
  height,
  onJumpToProject,
}: {
  readonly outside: NonNullable<FlowCard['outside']>;
  readonly height: number;
  readonly onJumpToProject?: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      data-testid={`outside-card-${outside.id}`}
      disabled={!onJumpToProject}
      onClick={onJumpToProject}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      title={
        outside.projectName
          ? `${outside.title} · Open ${outside.projectName}`
          : outside.title
      }
      className="woozy-focusable"
      style={{
        width: '100%',
        minHeight: height,
        padding: `${SPACE.s}px ${SPACE.m}px`,
        borderRadius: ink.radius.card,
        backgroundColor:
          onJumpToProject && hover ? rgbaToCss(ink.hover) : rgbaToCss(ink.wash),
        border: ink.increaseContrast
          ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
          : 'none',
        display: 'flex',
        alignItems: 'flex-start',
        gap: SPACE.s,
        textAlign: 'left',
        cursor: onJumpToProject ? 'pointer' : 'default',
        transition: 'background-color 120ms ease-out',
      }}
    >
      <span style={{ paddingTop: 2 }}>
        <StepMarkerFace standing={outside.done ? 'done' : 'waiting'} size={15} />
      </span>
      <div style={{ flex: 1, minWidth: 0 }}>
        <div
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: '18px',
            color: rgbaToCss(ink.primary),
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {displayStepTitle(outside.title)}
        </div>
        <div
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: '18px',
            color: rgbaToCss(onJumpToProject ? ink.accentText : ink.secondary),
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {outside.projectName ?? 'Not in a project'}
        </div>
      </div>
    </button>
  );
}

// MARK: - Drop Verdict Floating Pill

function DropVerdictPill({
  allowed,
  text,
}: {
  readonly allowed: boolean;
  readonly text: string;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  return (
    <div
      data-testid="drop-verdict-pill"
      data-allowed={allowed ? 'true' : 'false'}
      style={{
        position: 'absolute',
        left: SPACE.m,
        top: '100%',
        marginTop: SPACE.xs,
        padding: `2px ${SPACE.s}px`,
        borderRadius: ink.radius.compact,
        backgroundColor: rgbaToCss(ink.raised),
        border: `${STROKE.edge(ink)}px solid ${rgbaToCss(allowed ? ink.accent : ink.rule)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        fontWeight: 600,
        color: rgbaToCss(allowed ? ink.accentText : ink.secondary),
        whiteSpace: 'nowrap',
        pointerEvents: 'none',
        zIndex: 20,
      }}
    >
      {text}
    </div>
  );
}

// MARK: - Idea Chip

function IdeaChipItem({
  idea,
  onDragStart,
  onDragEnd,
  onPutOnFlow,
  onRemoveFromProject,
}: {
  readonly idea: ProjectStep;
  readonly onDragStart: () => void;
  readonly onDragEnd: () => void;
  readonly onPutOnFlow: () => void;
  readonly onRemoveFromProject: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  return (
    <div
      style={{ position: 'relative', display: 'inline-flex', alignItems: 'center' }}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => {
        setHover(false);
        setMenuOpen(false);
      }}
      onContextMenu={(e) => {
        e.preventDefault();
        setMenuOpen(true);
      }}
    >
      <div
        draggable
        onDragStart={(e) => {
          e.dataTransfer.setData(DRAG_IDEA_MIME, String(idea.id));
          e.dataTransfer.setData('text/plain', String(idea.id));
          e.dataTransfer.effectAllowed = 'move';
          onDragStart();
        }}
        onDragEnd={onDragEnd}
        title={`${idea.title} — drag onto a step or right-click to put on the flow`}
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: SPACE.s,
          minHeight: HEIGHT.compact,
          padding: `0 ${EDGE.word}px`,
          marginLeft: -EDGE.word,
          marginRight: -EDGE.word,
          borderRadius: ink.radius.compact,
          backgroundColor: hover ? rgbaToCss(ink.hover) : 'transparent',
          cursor: 'grab',
          transition: 'background-color 120ms ease-out',
        }}
      >
        <StepMarkerFace standing="waiting" size={12} />
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.primary),
            whiteSpace: 'nowrap',
          }}
        >
          {idea.title}
        </span>
        {hover && (
          <TextButton
            title="Put on flow"
            tone="accent"
            onClick={(e) => {
              e.stopPropagation();
              onPutOnFlow();
            }}
          />
        )}
      </div>

      {menuOpen && (
        <div
          role="menu"
          style={{
            position: 'absolute',
            bottom: '100%',
            left: 0,
            marginBottom: SPACE.xs,
            minWidth: 170,
            padding: SPACE.xs,
            borderRadius: ink.radius.box,
            backgroundColor: rgbaToCss(ink.raised),
            border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
            boxShadow: shadowsToCss(ink.floatingShadows),
            zIndex: 60,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.hair,
          }}
        >
          <ContextMenuBtn
            label="Put on the flow"
            onClick={() => {
              setMenuOpen(false);
              onPutOnFlow();
            }}
          />
          <ContextMenuBtn
            label="Remove from project"
            onClick={() => {
              setMenuOpen(false);
              onRemoveFromProject();
            }}
          />
        </div>
      )}
    </div>
  );
}

// MARK: - Step Right-Click Context Menu

function StepContextMenu({
  step,
  standing,
  label,
  isStageRow,
  x,
  y,
  onClose,
  onStart,
  onDone,
  onNotStarted,
  onAddAfter,
  onEditLabel,
  onRemoveLabel,
  onSetDue,
  onPickDate,
  onRemoveFromProject,
}: {
  readonly step: ProjectStep;
  readonly standing: StepStanding;
  readonly label: string | null;
  readonly isStageRow: boolean;
  readonly x: number;
  readonly y: number;
  readonly onClose: () => void;
  readonly onStart: () => void;
  readonly onDone: () => void;
  readonly onNotStarted: () => void;
  readonly onAddAfter: () => void;
  readonly onEditLabel: () => void;
  readonly onRemoveLabel: () => void;
  readonly onSetDue: (isoDate: string | null) => void;
  readonly onPickDate: () => void;
  readonly onRemoveFromProject: () => void;
}): React.ReactElement {
  const ink = useInk();
  const picks = getDueQuickPicks();
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  return (
    <div
      role="menu"
      aria-label={`Actions for ${step.title}`}
      onMouseDown={(e) => e.stopPropagation()}
      style={{
        position: 'fixed',
        left: Math.max(8, Math.min(x, (typeof window !== 'undefined' ? window.innerWidth : 1200) - 210)),
        top: Math.max(8, Math.min(y, (typeof window !== 'undefined' ? window.innerHeight : 800) - 310)),
        minWidth: 196,
        padding: SPACE.xs,
        borderRadius: ink.radius.box,
        backgroundColor: rgbaToCss(ink.raised),
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 100,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.hair,
      }}
    >
      {standing !== 'doingNow' && standing !== 'done' && (
        <ContextMenuBtn
          label="Start"
          onClick={() => {
            onStart();
            onClose();
          }}
        />
      )}
      {standing !== 'done' && (
        <ContextMenuBtn
          label="Done"
          onClick={() => {
            onDone();
            onClose();
          }}
        />
      )}
      {(standing === 'doingNow' || standing === 'done') && (
        <ContextMenuBtn
          label="Not started"
          onClick={() => {
            onNotStarted();
            onClose();
          }}
        />
      )}
      <ContextMenuBtn
        label="Add after"
        onClick={() => {
          onAddAfter();
          onClose();
        }}
      />
      <MenuRule />
      <ContextMenuBtn
        label={label ? 'Rename label…' : isStageRow ? 'Name this stage…' : 'Add a label…'}
        onClick={() => {
          onEditLabel();
          onClose();
        }}
      />
      {label && (
        <ContextMenuBtn
          label="Remove label"
          onClick={() => {
            onRemoveLabel();
            onClose();
          }}
        />
      )}
      <MenuRule />
      <ContextMenuBtn
        label="Due: Today"
        onClick={() => {
          onSetDue(picks.today);
          onClose();
        }}
      />
      <ContextMenuBtn
        label="Due: Tomorrow"
        onClick={() => {
          onSetDue(picks.tomorrow);
          onClose();
        }}
      />
      <ContextMenuBtn
        label="Due: Next week"
        onClick={() => {
          onSetDue(picks.nextWeek);
          onClose();
        }}
      />
      <ContextMenuBtn
        label="Pick a date…"
        onClick={() => {
          onPickDate();
          onClose();
        }}
      />
      {step.dueDate && (
        <ContextMenuBtn
          label="Clear date"
          onClick={() => {
            onSetDue(null);
            onClose();
          }}
        />
      )}
      <MenuRule />
      <ContextMenuBtn
        label="Remove from project"
        onClick={() => {
          onRemoveFromProject();
          onClose();
        }}
      />
    </div>
  );
}

function MenuRule(): React.ReactElement {
  const ink = useInk();
  return (
    <div
      style={{
        height: 'var(--ink-hairline)',
        backgroundColor: rgbaToCss(ink.rule),
        margin: `${SPACE.xs}px ${SPACE.s}px`,
      }}
    />
  );
}

function ContextMenuBtn({
  label,
  onClick,
}: {
  readonly label: string;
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
        minHeight: HEIGHT.compact,
        padding: `0 ${SPACE.s}px`,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hover ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
      }}
    >
      {label}
    </button>
  );
}
