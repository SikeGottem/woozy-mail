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
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import { ProjectBoardView } from './ProjectBoardView';
import { ProjectIconTile, TasksPulseStyles } from './ProjectIcon';
import { ProjectsColumn } from './ProjectsColumn';
import { ProjectSheetModal } from './ProjectSheetModal';
import { ProjectTableView } from './ProjectTableView';
import { ProjectTreeView } from './ProjectTreeView';
import {
  buildAllTaskRows,
  proposeProjectSort,
  proposeProjectSteps,
  resolveProjectFnvDot,
  suggestProjectIcon,
  type ProjectPlanProposal,
  type ProposedNewStep,
} from './tasksHelpers';

export interface TasksScreenProps {
  /** Forces compact single-pane mode (column hidden, title becomes project switcher). */
  readonly compact?: boolean;
  /** Optional container width override for deterministic layout/tests. */
  readonly containerWidth?: number;
}

interface TasksUndoEntry {
  readonly label: string;
  readonly changeId?: string;
  readonly revert?: () => Promise<void>;
}

function extractChangeId(res: unknown): string | undefined {
  if (!res || typeof res !== 'object') return undefined;
  const r = res as Record<string, unknown>;
  if (typeof r.changeId === 'string' && r.changeId.trim()) return r.changeId;
  if (typeof r.change_id === 'string' && r.change_id.trim()) return r.change_id;
  return undefined;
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
  // P-2: Store archived project details returned by snapshot(true) so selecting archived projects renders immediately
  const [archivedDetailsExtra, setArchivedDetailsExtra] = useState<Record<number, ProjectDetail>>(
    {}
  );
  // P-7: Gate AI planning strictly on bridge canPlan when running in live Electron mode
  const [canPlan, setCanPlan] = useState<boolean>(true);
  // P-15: Optimistic local order when dragging projects to reorder
  const [orderedProjectIds, setOrderedProjectIds] = useState<number[] | null>(null);
  // P-10: Session-completed step tracker — only steps completed in this session may be reopened
  const [completedInSession, setCompletedInSession] = useState<Record<number, string | null>>({});
  // P-6: Undo stack for Ctrl+Z & 6s Undo toasts
  const undoStackRef = useRef<TasksUndoEntry[]>([]);
  const [allTasksMode, setAllTasksMode] = useState(false);

  const [addingHeaderStep, setAddingHeaderStep] = useState(false);
  const [headerStepTitle, setHeaderStepTitle] = useState('');
  const [sheetModal, setSheetModal] = useState<
    { open: false } | { open: true; mode: 'create' } | { open: true; mode: 'edit'; projectId: number }
  >({ open: false });
  const [aiProposal, setAiProposal] = useState<ProjectPlanProposal | null>(null);

  // Fetch authoritative canPlan capability from bridge projects.snapshot
  // In live Electron mode, strictly honor bridge `canPlan` (hiding AI buttons when no provider is configured — P-7).
  // In demo mode, keep local preview proposals enabled so interactive previews work offline.
  useEffect(() => {
    if (app.bridgeMode !== 'electron') {
      setCanPlan(true);
      return;
    }
    let cancelled = false;
    void app.bridge.projects
      .snapshot(false)
      .then((snap) => {
        if (cancelled) return;
        const raw = snap as unknown as { canPlan?: unknown };
        setCanPlan(raw?.canPlan === true);
      })
      .catch(() => {
        if (!cancelled) setCanPlan(false);
      });
    return () => {
      cancelled = true;
    };
  }, [app.bridge.projects, app.bridgeMode]);

  const executeUndoEntry = useCallback(
    async (entry: TasksUndoEntry): Promise<void> => {
      try {
        if (entry.changeId) {
          await app.undoTaskChange(entry.changeId);
        } else if (entry.revert) {
          await entry.revert();
        }
        await app.refreshTasksAndProjects();
        app.pushToast({ text: `Undid ${entry.label}`, tone: 'done' });
      } catch {
        app.pushToast({ text: `Could not undo ${entry.label}`, tone: 'note' });
      }
    },
    [app]
  );

  const recordUndo = useCallback(
    (entry: TasksUndoEntry, toastText: string): void => {
      undoStackRef.current = [...undoStackRef.current.slice(-19), entry];
      app.pushToast({
        text: toastText,
        tone: 'done',
        action: 'Undo',
        durationMs: 6000,
        onAction: () => {
          const idx = undoStackRef.current.lastIndexOf(entry);
          if (idx >= 0) {
            undoStackRef.current.splice(idx, 1);
          }
          void executeUndoEntry(entry);
        },
      });
    },
    [app, executeUndoEntry]
  );

  const canReopenStep = useCallback(
    (stepId: number): boolean => Object.prototype.hasOwnProperty.call(completedInSession, stepId),
    [completedInSession]
  );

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

  // P-1: Authoritative bridge projects + archived snapshot extras (ZERO localStorage shadowing!)
  const mergedProjects = useMemo<Project[]>(() => {
    const byId = new Map<number, Project>();
    for (const p of app.projects) byId.set(p.id, p);
    for (const p of archivedExtra) {
      if (!byId.has(p.id)) byId.set(p.id, p);
    }
    const list = Array.from(byId.values());
    if (!orderedProjectIds || orderedProjectIds.length === 0) return list;
    const rank = new Map<number, number>();
    orderedProjectIds.forEach((id, idx) => rank.set(id, idx));
    return [...list].sort((a, b) => {
      const ra = rank.get(a.id);
      const rb = rank.get(b.id);
      if (ra !== undefined && rb !== undefined) return ra - rb;
      if (ra !== undefined) return -1;
      if (rb !== undefined) return 1;
      return 0;
    });
  }, [app.projects, archivedExtra, orderedProjectIds]);

  // P-2: Merge live projectDetails with archived project details fetched by snapshot(true)
  const mergedDetails = useMemo<Record<number, ProjectDetail>>(
    () => ({
      ...archivedDetailsExtra,
      ...app.projectDetails,
    }),
    [archivedDetailsExtra, app.projectDetails]
  );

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
    const raw = mergedDetails[app.selectedProjectId];
    if (!raw) return null;
    if (!selectedProject) return raw;
    return { ...raw, project: selectedProject };
  }, [app.selectedProjectId, mergedDetails, selectedProject]);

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
        projectDetails: mergedDetails,
        looseSteps: app.looseSteps,
        stepLabels: app.stepLabels,
      }),
    [mergedProjects, mergedDetails, app.looseSteps, app.stepLabels]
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
        // P-2: Merge archived project details too so clicking an archived project never spins forever!
        const detailsMap: Record<number, ProjectDetail> = {};
        if (snap.details && typeof snap.details === 'object') {
          for (const [k, detail] of Object.entries(snap.details)) {
            const pid = Number(k);
            if (Number.isInteger(pid) && detail) {
              detailsMap[pid] = detail;
            }
          }
        }
        setArchivedDetailsExtra((prev) => ({ ...prev, ...detailsMap }));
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

  const handleJumpToProjectByName = useCallback(
    (projectName: string) => {
      const match = mergedProjects.find(
        (p) => p.name.toLowerCase() === projectName.trim().toLowerCase()
      );
      if (match) {
        handleSelectProject(match.id);
      }
    },
    [mergedProjects, handleSelectProject]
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
      const prevStatus = target?.status;
      await app.updateProject({ projectId, status });
      recordUndo(
        {
          label: `status change on ${target?.name ?? 'project'}`,
          revert: prevStatus
            ? async () => {
                await app.updateProject({ projectId, status: prevStatus });
              }
            : undefined,
        },
        target ? `${target.name} marked ${status.replace('_', ' ')}` : 'Project updated'
      );
    },
    [mergedProjects, app, recordUndo]
  );

  // P-5: Atomic `projects.dissolve` RPC (with graceful -32601 fallback for demo adapter) + 6s Undo toast
  const handleDissolveProject = useCallback(
    async (projectId: number) => {
      const detail = mergedDetails[projectId];
      const target = mergedProjects.find((p) => p.id === projectId);
      const openStepIds = detail
        ? detail.steps
            .filter((s) => s.status !== 'done' && s.status !== 'skipped')
            .map((s) => s.id)
        : [];
      const prevStatus = target?.status ?? 'active';

      let changeId: string | undefined;
      let usedRpc = false;
      try {
        const res = await app.bridge.rpc<unknown>('projects.dissolve', { projectId });
        changeId = extractChangeId(res);
        usedRpc = true;
      } catch {
        // Demo adapter or older bridge — fall back to step unlink + archive
      }

      if (usedRpc) {
        await app.refreshTasksAndProjects();
      } else {
        for (const sid of openStepIds) {
          await app.updateProjectStep({ stepId: sid, projectId: null });
        }
        await app.updateProject({ projectId, status: 'archived' });
      }

      if (app.selectedProjectId === projectId) {
        const nextActive = nonArchivedProjects.find((p) => p.id !== projectId);
        app.selectProject(nextActive?.id ?? null);
      }

      recordUndo(
        {
          label: `dissolving ${target?.name ?? 'project'}`,
          changeId,
          revert: changeId
            ? undefined
            : async () => {
                await app.updateProject({ projectId, status: prevStatus });
                for (const sid of openStepIds) {
                  await app.updateProjectStep({ stepId: sid, projectId });
                }
              },
        },
        target ? `${target.name} dissolved to loose tasks` : 'Project dissolved'
      );
    },
    [app, mergedDetails, mergedProjects, nonArchivedProjects, recordUndo]
  );

  // P-15: Drag-to-reorder projects in sidebar via `projects.reorder`
  const handleReorderProjects = useCallback(
    async (orderedIds: number[]) => {
      setOrderedProjectIds(orderedIds);
      try {
        await app.bridge.rpc('projects.reorder', { projectIds: orderedIds });
        await app.refreshTasksAndProjects();
      } catch {
        // Demo adapter fallback: keep optimistic local order
      }
    },
    [app]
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
      const prevRow = allRows.find((r) => r.id === taskId);
      const prevProjectId = prevRow?.project?.id ?? null;
      await app.updateProjectStep({ stepId: taskId, projectId });
      const target = projectId !== null ? mergedProjects.find((p) => p.id === projectId) : null;
      recordUndo(
        {
          label: 'moving task',
          revert: async () => {
            await app.updateProjectStep({ stepId: taskId, projectId: prevProjectId });
          },
        },
        target ? `Moved to ${target.name}` : 'Removed from project'
      );
    },
    [allRows, app, mergedProjects, recordUndo]
  );

  // P-7: Real Bridge `projects.planNew` for Create modal (falls back cleanly to local heuristic in demo mode)
  const handleRequestAiPlan = useCallback(
    async (name: string, goal: string): Promise<ProposedNewStep[]> => {
      try {
        const res = await app.bridge.rpc<{
          steps?: Array<{ id?: string; title?: string; afterIds?: string[]; after?: string[] }>;
        }>('projects.planNew', { name, goal });
        if (Array.isArray(res?.steps) && res.steps.length > 0) {
          const filtered = res.steps
            .filter((s) => typeof s?.title === 'string' && s.title.trim().length > 0)
            .map((s, idx) => ({
              id: typeof s.id === 'string' && s.id.trim() ? s.id : `ai-${idx + 1}`,
              title: s.title!.trim(),
              afterIds: Array.isArray(s.afterIds)
                ? s.afterIds
                : Array.isArray(s.after)
                  ? s.after
                  : [],
            }));
          const indexById = new Map<string, number>();
          filtered.forEach((s, i) => indexById.set(s.id, i));
          return filtered.map((s) => ({
            ...s,
            afterIndices: s.afterIds
              .map((depId) => indexById.get(depId))
              .filter((idx): idx is number => typeof idx === 'number'),
            included: true,
          }));
        }
      } catch {
        // Fallback for demo mode / bridge without projects.planNew
      }
      return proposeProjectSteps(name, goal);
    },
    [app.bridge]
  );

  // P-7: Real Bridge `projects.planSort` when sorting an existing project (with graceful fallback in demo mode)
  const handleTriggerAiPlanOrSort = useCallback(() => {
    if (!canPlan) return;
    if (app.tasksView === 'tree' && selectedDetail) {
      const openSteps = selectedDetail.steps.filter(
        (s) => !s.isIdea && s.status !== 'done' && s.status !== 'skipped'
      );
      if (openSteps.length >= 2) {
        app.selectStep(null);
        void app.bridge
          .rpc<{
            add?: Array<{ fromStepId: number; toStepId: number }>;
            remove?: Array<{ fromStepId: number; toStepId: number }>;
            note?: string;
            summary?: string;
          }>('projects.planSort', { projectId: selectedDetail.project.id })
          .then((res) => {
            if (res && (Array.isArray(res.add) || Array.isArray(res.remove))) {
              setAiProposal({
                projectId: selectedDetail.project.id,
                add: Array.isArray(res.add) ? res.add : [],
                remove: Array.isArray(res.remove) ? res.remove : [],
                reason: res.note ?? res.summary ?? 'Suggested dependency order',
              });
              return;
            }
            setAiProposal(proposeProjectSort(selectedDetail));
          })
          .catch(() => {
            setAiProposal(proposeProjectSort(selectedDetail));
          });
        return;
      }
    }
    setSheetModal({ open: true, mode: 'create' });
  }, [canPlan, app, selectedDetail]);

  // P-7 & P-6: Atomic `projects.applyPlan` RPC + 6s Undo toast
  const handleApplyProposal = useCallback(async () => {
    if (!aiProposal) return;
    const snapshot = aiProposal;
    let changeId: string | undefined;
    let usedRpc = false;
    try {
      const res = await app.bridge.rpc<unknown>('projects.applyPlan', {
        projectId: snapshot.projectId,
        add: snapshot.add,
        remove: snapshot.remove,
      });
      changeId = extractChangeId(res);
      usedRpc = true;
    } catch {
      // Demo adapter fallback
    }

    if (usedRpc) {
      await app.refreshTasksAndProjects();
    } else {
      const addsByTarget = new Map<number, number[]>();
      const removesByTarget = new Map<number, number[]>();
      for (const a of snapshot.add) {
        const list = addsByTarget.get(a.toStepId) ?? [];
        list.push(a.fromStepId);
        addsByTarget.set(a.toStepId, list);
      }
      for (const r of snapshot.remove) {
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
    }
    setAiProposal(null);
    recordUndo(
      {
        label: 'suggested order',
        changeId,
        revert: changeId
          ? undefined
          : async () => {
              const undoAdd = new Map<number, number[]>();
              const undoRem = new Map<number, number[]>();
              for (const r of snapshot.remove) {
                const list = undoAdd.get(r.toStepId) ?? [];
                list.push(r.fromStepId);
                undoAdd.set(r.toStepId, list);
              }
              for (const a of snapshot.add) {
                const list = undoRem.get(a.toStepId) ?? [];
                list.push(a.fromStepId);
                undoRem.set(a.toStepId, list);
              }
              const ids = new Set<number>([...undoAdd.keys(), ...undoRem.keys()]);
              for (const stepId of ids) {
                await app.updateProjectStep({
                  stepId,
                  addAfter: undoAdd.get(stepId),
                  removeAfter: undoRem.get(stepId),
                });
              }
            },
      },
      'Applied suggested order'
    );
  }, [aiProposal, app, recordUndo]);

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

  // P-6 & P-10: Update step with session-completion tracking & Undo stack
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
      const existing = allRows.find((r) => r.id === params.stepId);
      const prevStatus = existing?.step.status;

      // P-10: Block reopening historical done steps not completed during this session
      if (
        prevStatus === 'done' &&
        params.status &&
        params.status !== 'done' &&
        !Object.prototype.hasOwnProperty.call(completedInSession, params.stepId)
      ) {
        return;
      }

      if (params.status === 'done') {
        void (async () => {
          let changeId: string | undefined;
          try {
            const res = await app.bridge.tasks.complete(params.stepId);
            changeId = extractChangeId(res);
            await app.refreshTasksAndProjects();
          } catch {
            await app.updateProjectStep(params);
          }
          setCompletedInSession((prev) => ({ ...prev, [params.stepId]: changeId ?? null }));
          recordUndo(
            {
              label: `completing "${existing?.step.title ?? 'step'}"`,
              changeId,
              revert: changeId
                ? undefined
                : async () => {
                    await app.updateProjectStep({
                      stepId: params.stepId,
                      status: prevStatus ?? 'todo',
                    });
                  },
            },
            `Completed "${existing?.step.title ?? 'step'}"`
          );
        })();
        return;
      }

      if (
        prevStatus === 'done' &&
        params.status &&
        Object.prototype.hasOwnProperty.call(completedInSession, params.stepId)
      ) {
        const storedChangeId = completedInSession[params.stepId];
        setCompletedInSession((prev) => {
          const next = { ...prev };
          delete next[params.stepId];
          return next;
        });
        if (storedChangeId) {
          void app.undoTaskChange(storedChangeId).then(() => app.refreshTasksAndProjects());
          return;
        }
      }

      void app.updateProjectStep(params).then(() => {
        if (params.status && prevStatus && params.status !== prevStatus) {
          undoStackRef.current = [
            ...undoStackRef.current.slice(-19),
            {
              label: `updating "${existing?.step.title ?? 'step'}"`,
              revert: async () => {
                await app.updateProjectStep({ stepId: params.stepId, status: prevStatus });
              },
            },
          ];
        }
      });
    },
    [allRows, completedInSession, app, recordUndo]
  );

  // P-18: Surface -32019 STEP_MOVE_REFUSED inline + capture Undo on successful move
  const handleMoveStep = useCallback(
    async (stepId: number, afterStepId: number | null): Promise<boolean | string> => {
      if (!selectedProject) return false;
      const existing = allRows.find((r) => r.id === stepId);
      const prevAfter = existing ? [...existing.step.after] : [];
      try {
        const res = await app.bridge.projects.moveStep({
          projectId: selectedProject.id,
          stepId,
          afterStepId,
        });
        const changeId = extractChangeId(res);
        await app.refreshTasksAndProjects();
        recordUndo(
          {
            label: 'moving step',
            changeId,
            revert: changeId
              ? undefined
              : async () => {
                  const cur = allRows.find((r) => r.id === stepId)?.step.after ?? [];
                  await app.updateProjectStep({
                    stepId,
                    removeAfter: cur.filter((d) => !prevAfter.includes(d)),
                    addAfter: prevAfter,
                  });
                },
          },
          afterStepId === null ? 'Step starts on its own' : 'Updated dependency order'
        );
        return true;
      } catch (err) {
        const msg =
          err instanceof Error && err.message.trim()
            ? err.message.trim()
            : 'That move would create a loop';
        return msg;
      }
    },
    [selectedProject, allRows, app, recordUndo]
  );

  // P-13: Set due date/time or natural-language text
  const handleSetStepDue = useCallback(
    (stepId: number, isoDate: string | null, dueTime?: string | null) => {
      if (dueTime === null && isoDate !== null) {
        void app.setStepDue(stepId, { dueDate: isoDate, clearTime: true });
      } else if (dueTime && isoDate) {
        void app.setStepDue(stepId, { text: `${isoDate} ${dueTime}` });
      } else {
        void app.setStepDue(stepId, { dueDate: isoDate });
      }
    },
    [app]
  );

  const handleSetStepDueText = useCallback(
    (stepId: number, rawText: string) => {
      void app.setStepDue(stepId, { text: rawText });
    },
    [app]
  );

  // P-17 & P-6: Keyboard navigation (n, Space, Ctrl+Enter, 1/2/3, Ctrl+Z) guarded cleanly
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent): void => {
      if (e.defaultPrevented || isImeComposing(e)) return;
      if (
        sheetModal.open ||
        app.settingsOpen ||
        app.commandBarOpen ||
        app.shortcutsOpen ||
        app.accountsModalOpen ||
        app.composeOpen ||
        app.ftueOpen ||
        app.linkWarning !== null
      ) {
        return;
      }

      const mod = e.ctrlKey || e.metaKey;
      const lower = e.key.toLowerCase();

      if (mod && !e.altKey && lower === 'z' && !e.shiftKey) {
        if (isTypingTarget(e.target)) return;
        const top = undoStackRef.current.pop();
        if (top) {
          e.preventDefault();
          void executeUndoEntry(top);
        }
        return;
      }

      if (mod && !e.altKey && e.key === 'Enter' && app.selectedStepId !== null) {
        if (isTypingTarget(e.target)) return;
        e.preventDefault();
        handleUpdateStep({ stepId: app.selectedStepId, status: 'done' });
        return;
      }

      if (isTypingTarget(e.target) || mod || e.altKey) return;

      if (lower === 'n') {
        e.preventDefault();
        setAddingHeaderStep(true);
      } else if (e.key === '1') {
        e.preventDefault();
        handleSwitchView('tree');
      } else if (e.key === '2') {
        e.preventDefault();
        handleSwitchView('board');
      } else if (e.key === '3') {
        e.preventDefault();
        handleSwitchView('table');
      } else if (e.key === ' ' && app.selectedStepId !== null) {
        const targetRow = allRows.find((r) => r.id === app.selectedStepId);
        if (!targetRow) return;
        e.preventDefault();
        if (targetRow.standing === 'canStart') {
          handleUpdateStep({ stepId: targetRow.id, status: 'in_progress' });
        } else if (targetRow.standing === 'doingNow') {
          handleUpdateStep({ stepId: targetRow.id, status: 'done' });
        } else if (targetRow.standing === 'done' && canReopenStep(targetRow.id)) {
          handleUpdateStep({ stepId: targetRow.id, status: 'todo' });
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    sheetModal.open,
    app.settingsOpen,
    app.commandBarOpen,
    app.shortcutsOpen,
    app.accountsModalOpen,
    app.composeOpen,
    app.ftueOpen,
    app.linkWarning,
    app.selectedStepId,
    allRows,
    canReopenStep,
    executeUndoEntry,
    handleSwitchView,
    handleUpdateStep,
  ]);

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
              onReorderProjects={(orderedIds) => void handleReorderProjects(orderedIds)}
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

              {/* Plan / Sort with AI quiet action (P-7: gated on canPlan) */}
              {canPlan && (
                <TextButton
                  title="Plan / Sort with AI"
                  tone="quiet"
                  icon={<Sparkles size={ICON_SIZE.inline} strokeWidth={2} />}
                  help="Review a suggested dependency order or plan steps (nothing changes until Apply)"
                  onClick={handleTriggerAiPlanOrSort}
                />
              )}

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
              onMoveStep={handleMoveStep}
              onSetStepLabel={(stepId, label) =>
                void app.setStepLabel(stepId, label, selectedProject?.id)
              }
              onSetStepDue={handleSetStepDue}
              onSetStepDueText={handleSetStepDueText}
              canReopenStep={canReopenStep}
              onJumpToProject={handleJumpToProjectByName}
              onApplyProposal={() => void handleApplyProposal()}
              onCancelProposal={() => setAiProposal(null)}
              onNewProject={() => setSheetModal({ open: true, mode: 'create' })}
            />
          ) : app.tasksView === 'board' ? (
            <ProjectBoardView
              rows={allRows}
              projects={mergedProjects}
              projectDetails={mergedDetails}
              selectedProjectId={app.selectedProjectId}
              scope={allTasksMode ? 'all' : app.tableScope}
              sort={app.tableSort}
              hideDone={app.tableHideDone}
              weekStart={app.preferences.weekStart}
              layout={app.flowLayout}
              stepLabels={app.stepLabels}
              canReopenStep={canReopenStep}
              onChangeScope={(sc) => {
                setAllTasksMode(sc === 'all');
                app.setTableScope(sc);
              }}
              onChangeSort={app.setTableSort}
              onToggleHideDone={() => app.setTableHideDone((v) => !v)}
              onAddStep={(title, opts) => void handleAddStepUniversal(title, opts)}
              onUpdateStep={handleUpdateStep}
              onSetStepLabel={(stepId, label, pid) => void app.setStepLabel(stepId, label, pid)}
              onSetStepDue={handleSetStepDue}
              onSetStepDueText={handleSetStepDueText}
            />
          ) : (
            <ProjectTableView
              rows={allRows}
              projects={mergedProjects}
              projectDetails={mergedDetails}
              selectedProjectId={app.selectedProjectId}
              scope={allTasksMode ? 'all' : app.tableScope}
              defaultSort={app.preferences.tableSort}
              statusFilter={app.tableStatusFilter}
              hideDone={app.tableHideDone}
              weekStart={app.preferences.weekStart}
              layout={app.flowLayout}
              stepLabels={app.stepLabels}
              canReopenStep={canReopenStep}
              onChangeScope={(sc) => {
                setAllTasksMode(sc === 'all');
                app.setTableScope(sc);
              }}
              onChangeStatusFilter={app.setTableStatusFilter}
              onToggleHideDone={() => app.setTableHideDone((v) => !v)}
              onAddStep={(title, opts) => void handleAddStepUniversal(title, opts)}
              onUpdateStep={handleUpdateStep}
              onSetStepLabel={(stepId, label, pid) => void app.setStepLabel(stepId, label, pid)}
              onSetStepDue={handleSetStepDue}
              onSetStepDueText={handleSetStepDueText}
            />
          )}
        </div>
      </main>

      {/* Create / Edit Project Modal */}
      <ProjectSheetModal
        open={sheetModal.open}
        mode={sheetModal.open ? sheetModal.mode : 'create'}
        project={editingProject}
        initialGoal={editingProject?.goal ?? ''}
        allProjects={mergedProjects}
        canPlan={canPlan}
        onRequestAiPlan={handleRequestAiPlan}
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
            setAllTasksMode(false);
            app.setTableScope('project');
            app.setTasksView('tree');
          }
        }}
        onUpdate={async ({ projectId, name, icon, color, goal, status }) => {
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
