// Complete 2-pane Tasks & Projects screen (ProjectsColumn | PaneResizeHandle | Project Sheet) coordinating Tree, Board, Table views, Flow direction, AI Sort/Plan proposals, and ProjectSheetModal.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Sparkles } from 'lucide-react';
import {
  LineField,
  MailButton,
  MenuWord,
  PaneMath,
  PaneResizeHandle,
  Segmented,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { FloodPane, useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, ROOT_LAYOUT, SPACE } from '../../theme/types';
import type {
  Project,
  ProjectDetail,
  ProjectStatus,
  ProjectStep,
  StepStatus,
  TaskPriority,
  TasksViewMode,
} from '../../types/models';
import { computeFlowLayoutResult } from '../../utils/flowLayout';
import { ProjectBoardView } from './ProjectBoardView';
import { ProjectIconTile, TasksPulseStyles } from './ProjectIcon';
import { ProjectsColumn } from './ProjectsColumn';
import { ProjectSheetModal } from './ProjectSheetModal';
import { ProjectTableView } from './ProjectTableView';
import { ProjectTreeView } from './ProjectTreeView';
import {
  buildAllTaskRows,
  proposeProjectSort,
  resolveProjectFnvDot,
  suggestProjectIcon,
  type ProjectPlanProposal,
} from './tasksHelpers';

export interface TasksScreenProps {
  /** Forces compact single-pane mode (column hidden, title becomes project switcher). */
  readonly compact?: boolean;
  /** Optional container width override for deterministic layout/tests. */
  readonly containerWidth?: number;
}

interface ProjectLocalOverride {
  readonly name?: string;
  readonly icon?: string | null;
  readonly color?: string | null;
  readonly status?: ProjectStatus;
  readonly goal?: string;
}

const PROJECT_OVERRIDES_STORAGE_KEY = 'woozy.tasks.projectOverrides.v1';

function loadStoredProjectOverrides(): Record<number, ProjectLocalOverride> {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return {};
    const raw = window.localStorage.getItem(PROJECT_OVERRIDES_STORAGE_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw) as Record<string, ProjectLocalOverride>;
    if (!parsed || typeof parsed !== 'object') return {};
    const out: Record<number, ProjectLocalOverride> = {};
    for (const [k, v] of Object.entries(parsed)) {
      const id = Number(k);
      if (Number.isInteger(id) && v && typeof v === 'object') {
        out[id] = v;
      }
    }
    return out;
  } catch {
    return {};
  }
}

function saveStoredProjectOverrides(next: Record<number, ProjectLocalOverride>): void {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    window.localStorage.setItem(PROJECT_OVERRIDES_STORAGE_KEY, JSON.stringify(next));
  } catch {
    // Ignore storage quota errors
  }
}

export function TasksScreen({
  compact: compactProp,
  containerWidth: containerWidthProp,
}: TasksScreenProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();

  const rootRef = useRef<HTMLDivElement | null>(null);
  const [measuredWidth, setMeasuredWidth] = useState(containerWidthProp ?? 1252);
  const [showArchived, setShowArchived] = useState(false);
  const [archivedExtra, setArchivedExtra] = useState<Project[]>([]);
  const [projectOverrides, setProjectOverrides] = useState<
    Record<number, ProjectLocalOverride>
  >(() => loadStoredProjectOverrides());
  const updateProjectOverrides = useCallback(
    (
      updater: (
        prev: Record<number, ProjectLocalOverride>
      ) => Record<number, ProjectLocalOverride>
    ) => {
      setProjectOverrides((prev) => {
        const next = updater(prev);
        saveStoredProjectOverrides(next);
        return next;
      });
    },
    []
  );
  const [allTasksMode, setAllTasksMode] = useState(false);

  const [addingHeaderStep, setAddingHeaderStep] = useState(false);
  const [headerStepTitle, setHeaderStepTitle] = useState('');
  const [sheetModal, setSheetModal] = useState<
    { open: false } | { open: true; mode: 'create' } | { open: true; mode: 'edit'; projectId: number }
  >({ open: false });
  const [aiProposal, setAiProposal] = useState<ProjectPlanProposal | null>(null);

  useEffect(() => {
    if (containerWidthProp !== undefined) {
      setMeasuredWidth(containerWidthProp);
      return;
    }
    const el = rootRef.current;
    if (!el) return;
    const update = (): void => {
      if (el.clientWidth > 0) setMeasuredWidth(el.clientWidth);
    };
    update();
    if (typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(update);
    ro.observe(el);
    return () => ro.disconnect();
  }, [containerWidthProp]);

  const effectiveWidth = containerWidthProp ?? measuredWidth;
  const isCompact = compactProp ?? effectiveWidth < ROOT_LAYOUT.compactBreakpoint;

  // Merge live projects with any archived snapshot extras and immediate local overrides
  const mergedProjects = useMemo<Project[]>(() => {
    const byId = new Map<number, Project>();
    for (const p of app.projects) byId.set(p.id, p);
    for (const p of archivedExtra) {
      if (!byId.has(p.id)) byId.set(p.id, p);
    }
    return Array.from(byId.values()).map((p) => {
      const ov = projectOverrides[p.id];
      if (!ov) return p;
      return {
        ...p,
        name: ov.name ?? p.name,
        icon: ov.icon !== undefined ? ov.icon : p.icon,
        color: ov.color !== undefined ? ov.color : p.color,
        status: ov.status ?? p.status,
      };
    });
  }, [app.projects, archivedExtra, projectOverrides]);

  const nonArchivedProjects = useMemo(
    () => mergedProjects.filter((p) => p.status !== 'archived'),
    [mergedProjects]
  );

  const archivedProjects = useMemo(
    () => mergedProjects.filter((p) => p.status === 'archived'),
    [mergedProjects]
  );

  const selectedProject = useMemo(
    () => mergedProjects.find((p) => p.id === app.selectedProjectId) ?? null,
    [mergedProjects, app.selectedProjectId]
  );

  const selectedDetail = useMemo<ProjectDetail | null>(() => {
    if (app.selectedProjectId === null) return null;
    const raw = app.projectDetails[app.selectedProjectId];
    if (!raw) return null;
    if (!selectedProject) return raw;
    return { ...raw, project: selectedProject };
  }, [app.selectedProjectId, app.projectDetails, selectedProject]);

  // Clear header add & AI proposal when switching projects
  useEffect(() => {
    setAddingHeaderStep(false);
    setHeaderStepTitle('');
    setAiProposal(null);
  }, [app.selectedProjectId]);

  // Restore saved per-project flow direction when opening a project
  useEffect(() => {
    if (app.selectedProjectId === null) return;
    const saved = app.uiSettings.treeDirections[String(app.selectedProjectId)];
    if (saved && saved !== app.flowAxis) {
      void app.setFlowAxis(saved);
    }
    // Only run on project ID change so user toggling isn't overwritten
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [app.selectedProjectId]);

  // All unified task rows for Board, Table & All Tasks counters
  const allRows = useMemo(
    () =>
      buildAllTaskRows({
        projects: mergedProjects,
        projectDetails: app.projectDetails,
        looseSteps: app.looseSteps,
        stepLabels: app.stepLabels,
      }),
    [mergedProjects, app.projectDetails, app.looseSteps, app.stepLabels]
  );

  const allOpenCount = useMemo(
    () => allRows.filter((r) => r.standing !== 'done' && !r.step.isIdea).length,
    [allRows]
  );

  // Header summary metrics ("N of M done · K can start")
  const headerStats = useMemo(() => {
    if (allTasksMode || (app.tasksView !== 'tree' && app.tableScope !== 'project')) {
      const relevant =
        app.tableScope === 'loose' && !allTasksMode
          ? allRows.filter((r) => r.project === null && !r.step.isIdea)
          : allRows.filter((r) => !r.step.isIdea);
      const total = relevant.length;
      const done = relevant.filter((r) => r.standing === 'done').length;
      const canStart = relevant.filter((r) => r.standing === 'canStart').length;
      const doing = relevant.some((r) => r.standing === 'doingNow');
      return { total, done, canStart, doing, goalTitle: null as string | null };
    }
    if (!selectedDetail) {
      return { total: 0, done: 0, canStart: 0, doing: false, goalTitle: null as string | null };
    }
    const computed = computeFlowLayoutResult(selectedDetail, {
      axis: app.flowAxis,
      labels: app.stepLabels,
      includeGeometry: false,
    });
    const goalStep = computed.goalId
      ? selectedDetail.steps.find((s) => s.id === computed.goalId) ?? null
      : null;
    return {
      total: computed.nodes.length,
      done: computed.doneCount,
      canStart: computed.canStartCount,
      doing: computed.nodes.some((n) => n.standing === 'doingNow'),
      goalTitle: goalStep?.title ?? null,
    };
  }, [
    allTasksMode,
    app.tasksView,
    app.tableScope,
    app.flowAxis,
    app.stepLabels,
    allRows,
    selectedDetail,
  ]);

  // PaneResizeHandle maths for `projects` boundary
  const paneRange = PaneMath.range('projects', effectiveWidth);
  const projectsWidth = PaneMath.width(
    'projects',
    effectiveWidth,
    app.paneWidths.projects
  );

  // Handlers
  const handleToggleArchived = useCallback(async () => {
    const next = !showArchived;
    setShowArchived(next);
    if (next) {
      try {
        const snap = await app.bridge.projects.snapshot(true);
        setArchivedExtra(snap.projects.filter((p) => p.status === 'archived'));
      } catch {
        // Keep locally known archived projects
      }
    }
  }, [showArchived, app.bridge.projects]);

  const handleSelectAllTasks = useCallback(() => {
    setAllTasksMode(true);
    app.setTableScope('all');
    if (app.tasksView === 'tree') {
      app.setTasksView('table');
    }
  }, [app]);

  const handleSelectProject = useCallback(
    (projectId: number) => {
      setAllTasksMode(false);
      app.selectProject(projectId);
      app.setTableScope('project');
    },
    [app]
  );

  const handleSwitchView = useCallback(
    (nextView: TasksViewMode) => {
      if (nextView === 'tree') {
        setAllTasksMode(false);
        app.setTableScope('project');
      }
      app.setTasksView(nextView);
    },
    [app]
  );

  const handleChangeProjectStatus = useCallback(
    async (projectId: number, status: ProjectStatus) => {
      const target = mergedProjects.find((p) => p.id === projectId);
      updateProjectOverrides((prev) => ({
        ...prev,
        [projectId]: { ...prev[projectId], status },
      }));
      await app.updateProject({ projectId, status });
      app.pushToast({
        text: target ? `${target.name} marked ${status.replace('_', ' ')}` : 'Project updated',
        tone: 'done',
      });
    },
    [mergedProjects, app, updateProjectOverrides]
  );

  const handleDissolveProject = useCallback(
    async (projectId: number) => {
      const detail = app.projectDetails[projectId];
      const target = mergedProjects.find((p) => p.id === projectId);
      if (detail) {
        const openSteps = detail.steps.filter(
          (s) => s.status !== 'done' && s.status !== 'skipped'
        );
        for (const s of openSteps) {
          await app.updateProjectStep({ stepId: s.id, projectId: null });
        }
      }
      updateProjectOverrides((prev) => ({
        ...prev,
        [projectId]: { ...prev[projectId], status: 'archived' },
      }));
      await app.updateProject({ projectId, status: 'archived' });
      if (app.selectedProjectId === projectId) {
        const nextActive = nonArchivedProjects.find((p) => p.id !== projectId);
        app.selectProject(nextActive?.id ?? null);
      }
      app.pushToast({
        text: target ? `${target.name} dissolved to loose tasks` : 'Project dissolved',
        tone: 'done',
      });
    },
    [app, mergedProjects, nonArchivedProjects, updateProjectOverrides]
  );

  const handleMakeProjectFromTask = useCallback(
    async (task: ProjectStep) => {
      const created = await app.createProject({
        name: task.title,
        icon: suggestProjectIcon(task.title),
        fromTaskId: task.id,
      });
      if (created) {
        setAllTasksMode(false);
        app.setTableScope('project');
        app.setTasksView('tree');
      }
    },
    [app]
  );

  const handleDropTaskOnProject = useCallback(
    async (taskId: number, projectId: number | null) => {
      await app.updateProjectStep({ stepId: taskId, projectId });
      const target = projectId !== null ? mergedProjects.find((p) => p.id === projectId) : null;
      app.pushToast({
        text: target ? `Moved to ${target.name}` : 'Removed from project',
        tone: 'done',
      });
    },
    [app, mergedProjects]
  );

  const handleTriggerAiPlanOrSort = useCallback(() => {
    if (app.tasksView === 'tree' && selectedDetail) {
      const openSteps = selectedDetail.steps.filter(
        (s) => !s.isIdea && s.status !== 'done' && s.status !== 'skipped'
      );
      if (openSteps.length >= 2) {
        setAiProposal(proposeProjectSort(selectedDetail));
        app.selectStep(null);
        return;
      }
    }
    setSheetModal({ open: true, mode: 'create' });
  }, [app, selectedDetail]);

  const handleApplyProposal = useCallback(async () => {
    if (!aiProposal) return;
    const addsByTarget = new Map<number, number[]>();
    const removesByTarget = new Map<number, number[]>();
    for (const a of aiProposal.add) {
      const list = addsByTarget.get(a.toStepId) ?? [];
      list.push(a.fromStepId);
      addsByTarget.set(a.toStepId, list);
    }
    for (const r of aiProposal.remove) {
      const list = removesByTarget.get(r.toStepId) ?? [];
      list.push(r.fromStepId);
      removesByTarget.set(r.toStepId, list);
    }
    const touchedIds = new Set<number>([
      ...addsByTarget.keys(),
      ...removesByTarget.keys(),
    ]);
    for (const stepId of touchedIds) {
      await app.updateProjectStep({
        stepId,
        addAfter: addsByTarget.get(stepId),
        removeAfter: removesByTarget.get(stepId),
      });
    }
    setAiProposal(null);
    app.pushToast({ text: 'Applied suggested order', tone: 'done' });
  }, [aiProposal, app]);

  const handleAddStepUniversal = useCallback(
    async (
      title: string,
      opts?: {
        projectId?: number | null;
        after?: number[];
        isIdea?: boolean;
        status?: StepStatus;
        dueDate?: string | null;
      }
    ) => {
      const clean = title.trim();
      if (!clean) return;
      const targetProjectId =
        opts?.projectId !== undefined
          ? opts.projectId
          : allTasksMode
            ? null
            : app.selectedProjectId;

      if (targetProjectId !== null) {
        const created = await app.addProjectStep(targetProjectId, clean, {
          after: opts?.after,
          isIdea: opts?.isIdea,
        });
        if (created) {
          if (opts?.status && opts.status !== 'todo') {
            await app.updateProjectStep({ stepId: created.id, status: opts.status });
          }
          if (opts?.dueDate) {
            await app.setStepDue(created.id, { dueDate: opts.dueDate });
          }
        }
      } else {
        const created = await app.addTask({
          title: clean,
          dueDate: opts?.dueDate ?? null,
          projectId: null,
        });
        if (created && opts?.status && opts.status !== 'todo') {
          await app.updateTask({ taskId: created.id, status: opts.status });
        }
      }
    },
    [allTasksMode, app]
  );

  const handleHeaderAddSubmit = async (): Promise<void> => {
    const clean = headerStepTitle.trim();
    if (!clean) {
      setAddingHeaderStep(false);
      return;
    }
    await handleAddStepUniversal(clean);
    setHeaderStepTitle('');
  };

  const handleUpdateStep = useCallback(
    (params: {
      stepId: number;
      title?: string;
      status?: StepStatus;
      priority?: TaskPriority;
      isIdea?: boolean;
      projectId?: number | null;
      addAfter?: number[];
      removeAfter?: number[];
    }) => {
      void app.updateProjectStep(params);
    },
    [app]
  );

  const fetchBridgeLayout = useCallback(
    (
      projectId: number,
      opts: {
        axis: 'horizontal' | 'vertical';
        includeGeometry: boolean;
        availableWidth: number;
        openStages: string[];
      }
    ) => app.bridge.projects.flowLayout(projectId, opts),
    [app.bridge.projects]
  );

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'body');

  const sheetTitle =
    allTasksMode || (app.tasksView !== 'tree' && app.tableScope === 'all')
      ? 'All Tasks / Inbox'
      : app.tasksView !== 'tree' && app.tableScope === 'loose'
        ? 'Not in a project'
        : selectedProject?.name ?? 'Tasks';

  const showingProjectHeader =
    !allTasksMode &&
    (app.tasksView === 'tree' || app.tableScope === 'project') &&
    selectedProject !== null;

  const summaryDonePart =
    headerStats.total === 0
      ? 'No steps yet'
      : `${headerStats.done} of ${headerStats.total} done`;
  const summaryCanStartPart = `${headerStats.canStart} can start`;

  const editingProject =
    sheetModal.open && sheetModal.mode === 'edit'
      ? mergedProjects.find((p) => p.id === sheetModal.projectId) ?? null
      : null;

  return (
    <div
      ref={rootRef}
      data-testid="tasks-screen"
      style={{
        display: 'flex',
        width: '100%',
        height: '100%',
        minWidth: 0,
        minHeight: 0,
        overflow: 'hidden',
      }}
    >
      <TasksPulseStyles />

      {/* Left Column: ProjectsColumn (hidden in compact breakpoint) */}
      {!isCompact && (
        <>
          <FloodPane
            style={{
              width: projectsWidth,
              flexShrink: 0,
              height: '100%',
              display: 'flex',
              flexDirection: 'column',
            }}
          >
            <ProjectsColumn
              projects={nonArchivedProjects}
              archivedProjects={archivedProjects}
              looseSteps={app.looseSteps}
              allOpenCount={allOpenCount}
              selectedProjectId={app.selectedProjectId}
              isAllTasksActive={allTasksMode}
              showArchived={showArchived}
              isLoading={app.isBootstrapping}
              errorMessage={app.status.tasks.error}
              onRetry={() => void app.refreshTasksAndProjects()}
              onSelectAllTasks={handleSelectAllTasks}
              onSelectProject={handleSelectProject}
              onToggleArchived={() => void handleToggleArchived()}
              onNewProject={() => setSheetModal({ open: true, mode: 'create' })}
              onEditProject={(projectId) =>
                setSheetModal({ open: true, mode: 'edit', projectId })
              }
              onChangeProjectStatus={(projectId, status) =>
                void handleChangeProjectStatus(projectId, status)
              }
              onDissolveProject={(projectId) => void handleDissolveProject(projectId)}
              onMakeProjectFromTask={(task) => void handleMakeProjectFromTask(task)}
              onDropTaskOnProject={(taskId, projectId) =>
                void handleDropTaskOnProject(taskId, projectId)
              }
            />
          </FloodPane>

          <PaneResizeHandle
            boundary="projects"
            current={projectsWidth}
            min={paneRange.min}
            max={paneRange.max}
            topOffset={0}
            onResize={(w) => app.setPaneWidth('projects', w, false)}
            onResizeEnd={(w) => app.setPaneWidth('projects', w, true)}
            onReset={() => app.resetPaneWidth('projects')}
          />
        </>
      )}

      {/* Right Pane: Project Sheet */}
      <main
        aria-label={sheetTitle}
        className="woozy-sheet"
        style={{
          flex: 1,
          minWidth: 0,
          minHeight: 0,
          display: 'flex',
          flexDirection: 'column',
          overflow: 'hidden',
          marginTop: ROOT_LAYOUT.sheetGap,
          marginLeft: isCompact ? ROOT_LAYOUT.sheetGap : 0,
          marginRight: ink.style.hardShadow
            ? Math.max(ROOT_LAYOUT.sheetGap, ink.style.hardShadow.offset + 4)
            : ROOT_LAYOUT.sheetGap,
          marginBottom: ink.style.hardShadow
            ? Math.max(ROOT_LAYOUT.sheetGap, ink.style.hardShadow.offset + 4)
            : ROOT_LAYOUT.sheetGap,
        }}
      >
        {/* Sheet Header Toolbar */}
        <header
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.xs,
            padding: `${SPACE.m}px ${isCompact ? SPACE.m : SPACE.l}px ${SPACE.s}px ${
              isCompact ? EDGE.gutterCompact : app.tasksView === 'tree' ? SPACE.xxl + SPACE.s : EDGE.gutter
            }px`,
            borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            flexShrink: 0,
          }}
          onClick={(e) => {
            if (e.target === e.currentTarget) app.selectStep(null);
          }}
        >
          {/* Row 1: Project Identity + View Switch + Direction Switch + AI Action + Add Step */}
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: SPACE.m,
              minHeight: HEIGHT.regular,
            }}
          >
            {/* Leading: Project tile + FNV-1a dot + Name (or switcher in compact) */}
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.s,
                minWidth: 0,
                flex: '1 1 180px',
              }}
            >
              {showingProjectHeader && selectedProject && (
                <ProjectIconTile project={selectedProject} size="column" />
              )}

              {isCompact ? (
                <MenuWord
                  label="Switch project"
                  value={allTasksMode ? '__all__' : String(app.selectedProjectId ?? '')}
                  title={sheetTitle}
                  typeStyle="body"
                  options={[
                    { value: '__all__', label: 'All Tasks / Inbox' },
                    ...nonArchivedProjects.map((p) => ({
                      value: String(p.id),
                      label: p.name,
                      dot: resolveProjectFnvDot(ink, p.name),
                    })),
                  ]}
                  onChange={(val) => {
                    if (val === '__all__') handleSelectAllTasks();
                    else handleSelectProject(Number(val));
                  }}
                />
              ) : (
                <h1
                  className="woozy-role-display"
                  style={{
                    margin: 0,
                    fontFamily: titleTypo.fontFamily,
                    fontSize: titleTypo.fontSizePx,
                    fontWeight: titleTypo.fontWeight,
                    letterSpacing: titleTypo.letterSpacingPx,
                    lineHeight: titleTypo.lineHeightCss,
                    color: rgbaToCss(ink.primary),
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {sheetTitle}
                </h1>
              )}
            </div>

            {/* Trailing Controls */}
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                flexWrap: 'wrap',
                gap: SPACE.m,
              }}
            >
              {/* View Mode Switch: Tree | Board | Table */}
              <Segmented<TasksViewMode>
                label="Tasks view"
                size="regular"
                value={app.tasksView}
                options={[
                  { value: 'tree', title: 'Tree', help: 'Show dependency flow tree' },
                  { value: 'board', title: 'Board', help: 'Show 4-column Kanban board' },
                  { value: 'table', title: 'Table', help: 'Show sortable table' },
                ]}
                onChange={handleSwitchView}
              />

              {/* Flow Direction 2-Glyph Segmented (→ / ↓) shown in Tree view */}
              {app.tasksView === 'tree' && (
                <Segmented<'horizontal' | 'vertical'>
                  label="Flow direction"
                  size="compact"
                  value={app.flowAxis}
                  options={[
                    {
                      value: 'horizontal',
                      title: 'Flow left to right',
                      help: 'Flow left to right',
                      icon: 'arrow.right',
                    },
                    {
                      value: 'vertical',
                      title: 'Flow top to bottom',
                      help: 'Flow top to bottom',
                      icon: 'arrow.down',
                    },
                  ]}
                  onChange={(axis) => void app.setFlowAxis(axis)}
                />
              )}

              {/* Plan / Sort with AI quiet action */}
              <TextButton
                title="Plan / Sort with AI"
                tone="quiet"
                icon={<Sparkles size={ICON_SIZE.inline} strokeWidth={2} />}
                help="Review a suggested dependency order or plan steps (nothing changes until Apply)"
                onClick={handleTriggerAiPlanOrSort}
              />

              {/* + Add step primary button */}
              <MailButton
                title="Add step"
                icon="plus"
                size="regular"
                help={
                  showingProjectHeader && selectedProject
                    ? `Add a step to ${selectedProject.name}`
                    : 'Add a task'
                }
                onClick={() => setAddingHeaderStep((o) => !o)}
              />
            </div>
          </div>

          {/* Row 2: Summary line ("N of M done · K can start", plus Goal when present) */}
          <div
            data-testid="tasks-summary-line"
            style={{
              display: 'flex',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: SPACE.s,
              minHeight: 22,
            }}
          >
            {headerStats.goalTitle && (
              <>
                <span
                  style={{
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Goal:
                </span>
                <span
                  style={{
                    fontFamily: noteSemiTypo.fontFamily,
                    fontSize: noteSemiTypo.fontSizePx,
                    fontWeight: 600,
                    color: rgbaToCss(ink.primary),
                    maxWidth: 320,
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {headerStats.goalTitle}
                </span>
                <span
                  aria-hidden="true"
                  style={{
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  ·
                </span>
              </>
            )}

            <span
              className="woozy-tabular-nums"
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {summaryDonePart} · {summaryCanStartPart}
            </span>
          </div>

          {/* Inline Header Add Step Line */}
          {addingHeaderStep && (
            <div style={{ paddingTop: SPACE.xs, maxWidth: 480 }}>
              <LineField
                label="New step title"
                value={headerStepTitle}
                onChange={setHeaderStepTitle}
                placeholder={
                  showingProjectHeader && selectedProject
                    ? `New step in ${selectedProject.name}`
                    : 'New task'
                }
                typeStyle="body"
                autoFocus
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    void handleHeaderAddSubmit();
                  } else if (e.key === 'Escape') {
                    e.preventDefault();
                    setAddingHeaderStep(false);
                    setHeaderStepTitle('');
                  }
                }}
              />
            </div>
          )}
        </header>

        {/* Active View Content */}
        <div
          style={{
            flex: 1,
            minHeight: 0,
            minWidth: 0,
            display: 'flex',
            flexDirection: 'column',
          }}
        >
          {app.tasksView === 'tree' ? (
            <ProjectTreeView
              project={selectedProject}
              detail={selectedDetail}
              axis={app.flowAxis}
              stepLabels={app.stepLabels}
              openStages={app.openStages}
              selectedStepId={app.selectedStepId}
              weekStart={app.preferences.weekStart}
              proposal={aiProposal}
              modalOpen={
                sheetModal.open ||
                app.settingsOpen ||
                app.commandBarOpen ||
                app.composeOpen ||
                app.shortcutsOpen ||
                app.accountsModalOpen ||
                app.linkWarning !== null
              }
              isElectronBridge={app.bridgeMode === 'electron'}
              fetchBridgeLayout={fetchBridgeLayout}
              onSelectStep={app.selectStep}
              onToggleStageOpen={app.toggleStageOpen}
              onAddStep={(title, opts) => void handleAddStepUniversal(title, opts)}
              onUpdateStep={handleUpdateStep}
              onMoveStep={(stepId, afterStepId) =>
                selectedProject
                  ? app.moveProjectStep(selectedProject.id, stepId, afterStepId)
                  : Promise.resolve(false)
              }
              onSetStepLabel={(stepId, label) =>
                void app.setStepLabel(stepId, label, selectedProject?.id)
              }
              onSetStepDue={(stepId, isoDate) =>
                void app.setStepDue(stepId, { dueDate: isoDate })
              }
              onDeleteStep={(stepId) => void app.archiveTask(stepId)}
              onApplyProposal={() => void handleApplyProposal()}
              onCancelProposal={() => setAiProposal(null)}
              onNewProject={() => setSheetModal({ open: true, mode: 'create' })}
            />
          ) : app.tasksView === 'board' ? (
            <ProjectBoardView
              rows={allRows}
              projects={mergedProjects}
              projectDetails={app.projectDetails}
              selectedProjectId={app.selectedProjectId}
              scope={allTasksMode ? 'all' : app.tableScope}
              sort={app.tableSort}
              hideDone={app.tableHideDone}
              weekStart={app.preferences.weekStart}
              layout={app.flowLayout}
              stepLabels={app.stepLabels}
              onChangeScope={(sc) => {
                setAllTasksMode(sc === 'all');
                app.setTableScope(sc);
              }}
              onChangeSort={app.setTableSort}
              onToggleHideDone={() => app.setTableHideDone((v) => !v)}
              onAddStep={(title, opts) => void handleAddStepUniversal(title, opts)}
              onUpdateStep={handleUpdateStep}
              onSetStepLabel={(stepId, label, pid) => void app.setStepLabel(stepId, label, pid)}
              onSetStepDue={(stepId, isoDate) =>
                void app.setStepDue(stepId, { dueDate: isoDate })
              }
              onDeleteStep={(stepId) => void app.archiveTask(stepId)}
            />
          ) : (
            <ProjectTableView
              rows={allRows}
              projects={mergedProjects}
              projectDetails={app.projectDetails}
              selectedProjectId={app.selectedProjectId}
              scope={allTasksMode ? 'all' : app.tableScope}
              defaultSort={app.preferences.tableSort}
              statusFilter={app.tableStatusFilter}
              hideDone={app.tableHideDone}
              weekStart={app.preferences.weekStart}
              layout={app.flowLayout}
              stepLabels={app.stepLabels}
              onChangeScope={(sc) => {
                setAllTasksMode(sc === 'all');
                app.setTableScope(sc);
              }}
              onChangeStatusFilter={app.setTableStatusFilter}
              onToggleHideDone={() => app.setTableHideDone((v) => !v)}
              onAddStep={(title, opts) => void handleAddStepUniversal(title, opts)}
              onUpdateStep={handleUpdateStep}
              onSetStepLabel={(stepId, label, pid) => void app.setStepLabel(stepId, label, pid)}
              onSetStepDue={(stepId, isoDate) =>
                void app.setStepDue(stepId, { dueDate: isoDate })
              }
              onDeleteStep={(stepId) => void app.archiveTask(stepId)}
            />
          )}
        </div>
      </main>

      {/* Create / Edit Project Modal */}
      <ProjectSheetModal
        open={sheetModal.open}
        mode={sheetModal.open ? sheetModal.mode : 'create'}
        project={editingProject}
        initialGoal={
          editingProject
            ? editingProject.goal ?? projectOverrides[editingProject.id]?.goal ?? ''
            : ''
        }
        allProjects={mergedProjects}
        onClose={() => setSheetModal({ open: false })}
        onCreate={async ({ name, icon, color, goal, steps, stepPlan }) => {
          const hasDepPlan = Boolean(
            stepPlan && stepPlan.length > 0 && stepPlan.some((s) => s.afterIds.length > 0)
          );
          const created = await app.createProject({
            name,
            icon,
            color,
            goal: goal || null,
            steps: hasDepPlan ? undefined : steps,
          });
          if (created) {
            if (hasDepPlan && stepPlan) {
              const idMap = new Map<string, number>();
              for (const planned of stepPlan) {
                const parentStepIds = planned.afterIds
                  .map((depId) => idMap.get(depId))
                  .filter((id): id is number => typeof id === 'number');
                const added = await app.addProjectStep(created.id, planned.title, {
                  after: parentStepIds.length > 0 ? parentStepIds : undefined,
                });
                if (added) {
                  idMap.set(planned.id, added.id);
                }
              }
            }
            if (goal) {
              updateProjectOverrides((prev) => ({
                ...prev,
                [created.id]: { ...prev[created.id], goal },
              }));
            }
            setAllTasksMode(false);
            app.setTableScope('project');
            app.setTasksView('tree');
          }
        }}
        onUpdate={async ({ projectId, name, icon, color, goal, status }) => {
          updateProjectOverrides((prev) => ({
            ...prev,
            [projectId]: { name, icon, color, goal, status },
          }));
          await app.updateProject({
            projectId,
            name,
            icon,
            color,
            goal: goal || null,
            status,
          });
          app.pushToast({ text: `Updated ${name}`, tone: 'done' });
        }}
        onDissolve={(projectId) => void handleDissolveProject(projectId)}
      />
    </div>
  );
}
