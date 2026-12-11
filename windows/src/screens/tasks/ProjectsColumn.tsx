// Left Projects Column on window ground: All Tasks/Inbox quick view, status tabs, FNV-1a colored dots, progress fractions, archived toggle, New project, and loose tasks with drag-and-drop.
import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Archive, Inbox, MoreHorizontal, Plus } from 'lucide-react';
import {
  Banner,
  EmptyState,
  SectionHeader,
  TabRow,
  TextButton,
} from '../../components/ui';
import {
  boxEdge,
  boxEdgeWidth,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { InkScope, useInk, useTheme } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import { computeRowSurface } from '../shell/shellChrome';
import type { Project, ProjectStatus, ProjectStep } from '../../types/models';
import { formatWhereItsAt } from '../../utils/flowLayout';
import { ProjectIconTile } from './ProjectIcon';
import {
  PROJECT_STATUS_WORDS,
  projectProgressFraction,
} from './tasksHelpers';

export type ProjectColumnFilter = 'active' | 'on_hold' | 'done';

export const DRAG_TASK_MIME = 'application/x-woozy-step-id';
export const DRAG_PROJECT_MIME = 'application/x-woozy-project-id';

export interface ProjectsColumnProps {
  readonly projects: readonly Project[];
  readonly archivedProjects: readonly Project[];
  readonly looseSteps: readonly ProjectStep[];
  readonly allOpenCount: number;
  readonly selectedProjectId: number | null;
  readonly isAllTasksActive: boolean;
  readonly showArchived: boolean;
  readonly isLoading?: boolean;
  readonly errorMessage?: string | null;
  readonly onRetry?: () => void;
  readonly onSelectAllTasks: () => void;
  readonly onSelectProject: (projectId: number) => void;
  readonly onToggleArchived: () => void;
  readonly onNewProject: () => void;
  readonly onEditProject: (projectId: number) => void;
  readonly onChangeProjectStatus: (projectId: number, status: ProjectStatus) => void;
  readonly onDissolveProject: (projectId: number) => void;
  readonly onMakeProjectFromTask: (task: ProjectStep) => void;
  readonly onDropTaskOnProject: (taskId: number, projectId: number | null) => void;
  readonly onReorderProjects?: (orderedIds: number[]) => void;
}

const LOOSE_LIMIT = 8;

export function ProjectsColumn({
  projects,
  archivedProjects,
  looseSteps,
  allOpenCount,
  selectedProjectId,
  isAllTasksActive,
  showArchived,
  isLoading = false,
  errorMessage = null,
  onRetry,
  onSelectAllTasks,
  onSelectProject,
  onToggleArchived,
  onNewProject,
  onEditProject,
  onChangeProjectStatus,
  onDissolveProject,
  onMakeProjectFromTask,
  onDropTaskOnProject,
  onReorderProjects,
}: ProjectsColumnProps): React.ReactElement {
  const ink = useInk();
  const [filter, setFilter] = useState<ProjectColumnFilter>('active');
  const [showAllLoose, setShowAllLoose] = useState(false);
  const [looseTargeted, setLooseTargeted] = useState(false);
  const [allTasksHover, setAllTasksHover] = useState(false);
  const [newProjHover, setNewProjHover] = useState(false);
  const [archivedHover, setArchivedHover] = useState(false);

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  const visibleProjects = projects.filter((p) => p.status === filter);
  const openLoose = looseSteps.filter((s) => s.status !== 'done' && s.status !== 'skipped');
  const shownLoose = showAllLoose ? openLoose : openLoose.slice(0, LOOSE_LIMIT);

  const allTasksSurface = computeRowSurface(ink, {
    open: isAllTasksActive,
    hovering: allTasksHover,
    radius: ink.radius.control,
  });
  const allTasksFg = allTasksSurface.foregroundOverride ?? ink.primary;
  const allTasksSec = allTasksSurface.foregroundOverride
    ? withAlpha(allTasksSurface.foregroundOverride, 0.78)
    : ink.secondary;

  const parseDraggedTaskId = (e: React.DragEvent): number | null => {
    const raw =
      e.dataTransfer.getData(DRAG_TASK_MIME) || e.dataTransfer.getData('text/plain');
    const id = Number(raw);
    return Number.isInteger(id) && id > 0 ? id : null;
  };

  const hasTaskDrag = (e: React.DragEvent): boolean =>
    e.dataTransfer.types.includes(DRAG_TASK_MIME) ||
    e.dataTransfer.types.includes('text/plain');

  return (
    <aside
      aria-label="Projects"
      style={{
        display: 'flex',
        flexDirection: 'column',
        height: '100%',
        overflowY: 'auto',
        overflowX: 'hidden',
        paddingBottom: SPACE.xl,
      }}
    >
      {errorMessage && (
        <div style={{ paddingTop: SPACE.s, paddingRight: EDGE.box, paddingLeft: EDGE.text }}>
          <Banner
            tone="amber"
            text={errorMessage}
            actionTitle={onRetry ? 'Try again' : undefined}
            onAction={onRetry}
            inMargin
          />
        </div>
      )}

      {/* Column Heading */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          minHeight: HEIGHT.regular,
          paddingLeft: EDGE.text,
          paddingRight: EDGE.box + SPACE.s,
          paddingTop: SPACE.s,
        }}
      >
        <h2
          className="woozy-role-display"
          style={{
            margin: 0,
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            letterSpacing: titleTypo.letterSpacingPx,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          Projects
        </h2>
      </div>

      {/* All Tasks / Inbox Quick View */}
      <div style={{ padding: `${SPACE.s}px ${EDGE.box}px ${SPACE.xs}px` }}>
        <button
          type="button"
          onClick={onSelectAllTasks}
          onMouseEnter={() => setAllTasksHover(true)}
          onMouseLeave={() => setAllTasksHover(false)}
          aria-current={isAllTasksActive ? 'page' : undefined}
          className="woozy-focusable"
          style={{
            position: 'relative',
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            width: '100%',
            minHeight: HEIGHT.regular,
            padding: `${SPACE.xs}px ${SPACE.s}px`,
            border: '1px solid transparent',
            ...allTasksSurface.style,
            color: rgbaToCss(allTasksFg),
            cursor: 'pointer',
            textAlign: 'left',
            transition: 'background-color 120ms ease-out',
          }}
        >
          <span
            aria-hidden="true"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: HEIGHT.compact,
              height: HEIGHT.compact,
              borderRadius: ink.radius.compact,
              backgroundColor: allTasksSurface.foregroundOverride
                ? rgbaToCss(withAlpha(allTasksSurface.foregroundOverride, 0.14))
                : rgbaToCss(ink.wash),
              color: rgbaToCss(
                allTasksSurface.foregroundOverride ??
                  (isAllTasksActive ? ink.accentText : ink.secondary)
              ),
              flexShrink: 0,
            }}
          >
            <Inbox size={ICON_SIZE.control} strokeWidth={1.9} />
          </span>
          <span
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: bodyTypo.fontFamily,
              fontSize: bodyTypo.fontSizePx,
              fontWeight: isAllTasksActive ? 600 : bodyTypo.fontWeight,
              lineHeight: bodyTypo.lineHeightCss,
              color: rgbaToCss(allTasksFg),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            All Tasks / Inbox
          </span>
          <span
            className="woozy-tabular-nums"
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(allTasksSec),
              flexShrink: 0,
            }}
          >
            {allOpenCount}
          </span>
        </button>
      </div>

      {/* Status Tabs: Active | On hold | Done */}
      <div style={{ paddingLeft: EDGE.text, paddingRight: EDGE.box, paddingBottom: SPACE.xs }}>
        <TabRow
          label="Project status filter"
          value={filter}
          onChange={(id) => setFilter(id as ProjectColumnFilter)}
          items={[
            { id: 'active', title: 'Active', help: 'Show active projects' },
            { id: 'on_hold', title: 'On hold', help: 'Show projects on hold' },
            { id: 'done', title: 'Done', help: 'Show completed projects' },
          ]}
        />
      </div>

      {/* Project Rows */}
      <div
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.hair,
          paddingLeft: EDGE.box,
          paddingRight: EDGE.box,
        }}
      >
        {visibleProjects.map((project) => (
          <ProjectListRow
            key={project.id}
            project={project}
            selected={!isAllTasksActive && selectedProjectId === project.id}
            draggableProject={Boolean(onReorderProjects)}
            onSelect={() => onSelectProject(project.id)}
            onEdit={() => onEditProject(project.id)}
            onChangeStatus={(status) => onChangeProjectStatus(project.id, status)}
            onDissolve={() => onDissolveProject(project.id)}
            onDropTask={(taskId) => onDropTaskOnProject(taskId, project.id)}
            onDropProjectBefore={
              onReorderProjects
                ? (draggedProjectId) => {
                    if (draggedProjectId === project.id) return;
                    const ids = visibleProjects.map((p) => p.id);
                    const fromIdx = ids.indexOf(draggedProjectId);
                    const toIdx = ids.indexOf(project.id);
                    if (fromIdx < 0 || toIdx < 0) return;
                    ids.splice(fromIdx, 1);
                    ids.splice(toIdx, 0, draggedProjectId);
                    onReorderProjects(ids);
                  }
                : undefined
            }
          />
        ))}
      </div>

      {visibleProjects.length === 0 && (
        <div style={{ paddingLeft: EDGE.text, paddingRight: SPACE.m, paddingTop: SPACE.xs }}>
          {isLoading ? (
            <EmptyState title="Reading your projects" busy />
          ) : (
            <EmptyState
              title={
                filter === 'active'
                  ? 'No active projects.'
                  : `Nothing ${PROJECT_STATUS_WORDS[filter].toLowerCase()}.`
              }
            />
          )}
        </div>
      )}

      {/* + New project line */}
      <div
        style={{
          paddingLeft: EDGE.box + SPACE.s,
          paddingRight: EDGE.box + SPACE.s,
          paddingTop: SPACE.s,
        }}
      >
        <button
          type="button"
          onClick={onNewProject}
          onMouseEnter={() => setNewProjHover(true)}
          onMouseLeave={() => setNewProjHover(false)}
          title="Make a project"
          className="woozy-focusable"
          style={{
            position: 'relative',
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            width: '100%',
            height: HEIGHT.compact + SPACE.xs,
            padding: 0,
            border: 'none',
            borderRadius: ink.radius.compact,
            background: 'transparent',
            color: rgbaToCss(newProjHover ? ink.primary : ink.secondary),
            cursor: 'pointer',
            transition: 'color 120ms ease-out',
          }}
        >
          <span
            aria-hidden="true"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: HEIGHT.compact,
              flexShrink: 0,
            }}
          >
            <Plus size={ICON_SIZE.control} strokeWidth={2} />
          </span>
          <span
            className="woozy-role-label"
            style={{
              fontFamily: noteSemiTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 500,
              lineHeight: noteTypo.lineHeightCss,
            }}
          >
            New project
          </span>
          <span
            aria-hidden="true"
            style={{
              position: 'absolute',
              left: HEIGHT.compact + SPACE.s,
              right: 0,
              bottom: 0,
              height: 'var(--ink-hairline)',
              backgroundColor: rgbaToCss(ink.rule),
            }}
          />
        </button>
      </div>

      {/* Archived Projects Toggle & List */}
      <div
        style={{
          paddingLeft: EDGE.box + SPACE.s,
          paddingRight: EDGE.box + SPACE.s,
          paddingTop: SPACE.s,
        }}
      >
        <button
          type="button"
          onClick={onToggleArchived}
          onMouseEnter={() => setArchivedHover(true)}
          onMouseLeave={() => setArchivedHover(false)}
          aria-expanded={showArchived}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.s,
            minHeight: HEIGHT.compact,
            paddingLeft: SPACE.xs,
            paddingRight: SPACE.s,
            border: 'none',
            borderRadius: ink.radius.compact,
            backgroundColor: archivedHover ? rgbaToCss(ink.hover) : 'transparent',
            color: rgbaToCss(showArchived ? ink.primary : ink.secondary),
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            cursor: 'pointer',
            transition: 'background-color 120ms ease-out, color 120ms ease-out',
          }}
        >
          <Archive size={ICON_SIZE.inline} strokeWidth={1.9} />
          <span>
            {showArchived ? 'Hide archived projects' : 'Archived projects'}
            {archivedProjects.length > 0 ? ` (${archivedProjects.length})` : ''}
          </span>
        </button>

        {showArchived && (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.hair,
              marginTop: SPACE.xs,
              marginLeft: -SPACE.s,
              marginRight: -SPACE.s,
            }}
          >
            {archivedProjects.length === 0 ? (
              <div
                style={{
                  paddingLeft: EDGE.text - EDGE.box,
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                  minHeight: HEIGHT.compact,
                  display: 'flex',
                  alignItems: 'center',
                }}
              >
                No archived projects.
              </div>
            ) : (
              archivedProjects.map((project) => (
                <ProjectListRow
                  key={project.id}
                  project={project}
                  selected={!isAllTasksActive && selectedProjectId === project.id}
                  onSelect={() => onSelectProject(project.id)}
                  onEdit={() => onEditProject(project.id)}
                  onChangeStatus={(status) => onChangeProjectStatus(project.id, status)}
                  onDissolve={() => onDissolveProject(project.id)}
                  onDropTask={(taskId) => onDropTaskOnProject(taskId, project.id)}
                />
              ))
            )}
          </div>
        )}
      </div>

      {/* Loose Tasks ("Not in a project") */}
      <div
        onDragOver={(e) => {
          if (!hasTaskDrag(e)) return;
          e.preventDefault();
          e.dataTransfer.dropEffect = 'move';
          setLooseTargeted(true);
        }}
        onDragLeave={() => setLooseTargeted(false)}
        onDrop={(e) => {
          e.preventDefault();
          setLooseTargeted(false);
          const taskId = parseDraggedTaskId(e);
          if (taskId !== null) onDropTaskOnProject(taskId, null);
        }}
        style={{
          marginLeft: EDGE.box,
          marginRight: EDGE.box,
          marginTop: SPACE.s,
          borderRadius: ink.radius.control,
          backgroundColor: looseTargeted ? rgbaToCss(ink.selection) : 'transparent',
          outline: looseTargeted ? `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}` : 'none',
          transition: 'background-color 120ms ease-out',
        }}
      >
        <div style={{ paddingLeft: EDGE.text - EDGE.box, paddingRight: SPACE.xs }}>
          <SectionHeader
            title="Not in a project"
            count={openLoose.length > 0 ? openLoose.length : undefined}
          />
        </div>

        {shownLoose.map((task) => (
          <LooseTaskRow
            key={task.id}
            task={task}
            onMakeProject={() => onMakeProjectFromTask(task)}
          />
        ))}

        {openLoose.length > LOOSE_LIMIT && (
          <div style={{ paddingLeft: EDGE.text - EDGE.box, paddingTop: SPACE.xs }}>
            <TextButton
              title={showAllLoose ? 'Show fewer' : `${openLoose.length - LOOSE_LIMIT} more`}
              tone="accent"
              onClick={() => setShowAllLoose((prev) => !prev)}
            />
          </div>
        )}

        {openLoose.length === 0 && !isLoading && (
          <div
            style={{
              paddingLeft: EDGE.text - EDGE.box,
              minHeight: HEIGHT.compact,
              display: 'flex',
              alignItems: 'center',
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Everything is in a project.
          </div>
        )}
      </div>
    </aside>
  );
}

// MARK: - Single Project Row

interface ProjectListRowProps {
  readonly project: Project;
  readonly selected: boolean;
  readonly draggableProject?: boolean;
  readonly onSelect: () => void;
  readonly onEdit: () => void;
  readonly onChangeStatus: (status: ProjectStatus) => void;
  readonly onDissolve: () => void;
  readonly onDropTask: (taskId: number) => void;
  readonly onDropProjectBefore?: (draggedProjectId: number) => void;
}

function ProjectListRow({
  project,
  selected,
  draggableProject = false,
  onSelect,
  onEdit,
  onChangeStatus,
  onDissolve,
  onDropTask,
  onDropProjectBefore,
}: ProjectListRowProps): React.ReactElement {
  const ink = useInk();
  let rootInk = ink;
  try {
    rootInk = useTheme().ink;
  } catch {
    rootInk = ink;
  }
  const [hovering, setHovering] = useState(false);
  const [targeted, setTargeted] = useState(false);
  const [menuPos, setMenuPos] = useState<{ left: number; top: number } | null>(null);
  const menuOpen = menuPos !== null;
  const menuWrapRef = useRef<HTMLDivElement | null>(null);
  const triggerBtnRef = useRef<HTMLButtonElement | null>(null);
  const portalMenuRef = useRef<HTMLDivElement | null>(null);

  const openMenuAt = (rawX: number, rawY: number): void => {
    const vw = typeof window !== 'undefined' ? window.innerWidth : 1280;
    const vh = typeof window !== 'undefined' ? window.innerHeight : 800;
    const menuW = 196;
    const menuH = 264;
    const left = Math.max(8, Math.min(rawX, vw - menuW - 8));
    const top = Math.max(8, Math.min(rawY, vh - menuH - 8));
    setMenuPos({ left, top });
  };

  useEffect(() => {
    if (!menuOpen) return;
    const onOutside = (e: MouseEvent): void => {
      const target = e.target as Node;
      if (
        portalMenuRef.current &&
        !portalMenuRef.current.contains(target) &&
        !(triggerBtnRef.current && triggerBtnRef.current.contains(target))
      ) {
        setMenuPos(null);
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setMenuPos(null);
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [menuOpen]);

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const progress = projectProgressFraction(project);
  const whereLine =
    project.openCount === 0 && project.doneCount > 0
      ? 'All done'
      : project.openCount === 0 && project.doneCount === 0
        ? 'No steps yet'
        : formatWhereItsAt(project.nowTitle, project.canStartCount, null);

  const rowSurface = computeRowSurface(ink, {
    open: selected,
    hovering,
    radius: ink.radius.control,
  });
  const rowFg = rowSurface.foregroundOverride ?? ink.primary;
  const rowSec = rowSurface.foregroundOverride
    ? withAlpha(rowSurface.foregroundOverride, 0.78)
    : ink.secondary;

  const rootEdgeColor = boxEdge(
    rootInk,
    rootInk.isDark || rootInk.increaseContrast ? rootInk.rule : rootInk.rim
  );
  const rootEdgeW = boxEdgeWidth(rootInk, STROKE.edge(rootInk));

  const menuNode =
    menuPos && (
      <InkScope ink={rootInk}>
        <div
          ref={portalMenuRef}
          role="menu"
          aria-label={`${project.name} options`}
          onMouseDown={(e) => e.stopPropagation()}
          style={{
            position: 'fixed',
            top: menuPos.top,
            left: menuPos.left,
            minWidth: 184,
            padding: SPACE.xs,
            borderRadius: rootInk.radius.box,
            backgroundColor: rgbaToCss(rootInk.raised),
            border: `${rootEdgeW}px solid ${rgbaToCss(rootEdgeColor)}`,
            boxShadow: shadowsToCss(rootInk.floatingShadows),
            zIndex: 145,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.hair,
          }}
        >
          <ProjectMenuItem
            label="Rename & look…"
            onClick={() => {
              setMenuPos(null);
              onEdit();
            }}
          />
          <div
            style={{
              height: 'var(--ink-hairline)',
              backgroundColor: rgbaToCss(rootInk.rule),
              margin: `${SPACE.xs}px ${SPACE.s}px`,
            }}
          />
          {(['active', 'on_hold', 'done', 'archived'] as const).map((st) => (
            <ProjectMenuItem
              key={st}
              label={`Status: ${PROJECT_STATUS_WORDS[st]}`}
              checked={project.status === st}
              onClick={() => {
                setMenuPos(null);
                onChangeStatus(st);
              }}
            />
          ))}
          <div
            style={{
              height: 'var(--ink-hairline)',
              backgroundColor: rgbaToCss(rootInk.rule),
              margin: `${SPACE.xs}px ${SPACE.s}px`,
            }}
          />
          <ProjectMenuItem
            label="Not a project"
            destructive
            onClick={() => {
              setMenuPos(null);
              onDissolve();
            }}
          />
        </div>
      </InkScope>
    );

  return (
    <div
      ref={menuWrapRef}
      draggable={draggableProject}
      onDragStart={(e) => {
        if (!draggableProject) return;
        e.dataTransfer.setData(DRAG_PROJECT_MIME, String(project.id));
        e.dataTransfer.effectAllowed = 'move';
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenuAt(e.clientX, e.clientY);
      }}
      onDragOver={(e) => {
        if (
          e.dataTransfer.types.includes(DRAG_PROJECT_MIME) ||
          e.dataTransfer.types.includes(DRAG_TASK_MIME) ||
          e.dataTransfer.types.includes('text/plain')
        ) {
          e.preventDefault();
          e.dataTransfer.dropEffect = 'move';
          setTargeted(true);
        }
      }}
      onDragLeave={() => setTargeted(false)}
      onDrop={(e) => {
        e.preventDefault();
        setTargeted(false);
        const projRaw = e.dataTransfer.getData(DRAG_PROJECT_MIME);
        if (projRaw && onDropProjectBefore) {
          const draggedId = Number(projRaw);
          if (Number.isInteger(draggedId) && draggedId > 0) {
            onDropProjectBefore(draggedId);
          }
          return;
        }
        const raw =
          e.dataTransfer.getData(DRAG_TASK_MIME) || e.dataTransfer.getData('text/plain');
        const id = Number(raw);
        if (Number.isInteger(id) && id > 0) onDropTask(id);
      }}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        border: '1px solid transparent',
        ...rowSurface.style,
        ...(targeted
          ? {
              backgroundColor: rgbaToCss(ink.selection),
              border: `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}`,
              boxShadow: undefined,
            }
          : {}),
        transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
      }}
    >
      <button
        type="button"
        onClick={onSelect}
        aria-current={selected ? 'page' : undefined}
        aria-label={`${project.name}, ${progress.label}, ${whereLine}`}
        className="woozy-focusable"
        style={{
          flex: 1,
          minWidth: 0,
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          padding: `${SPACE.s}px ${SPACE.s}px`,
          border: 'none',
          background: 'transparent',
          cursor: 'pointer',
          textAlign: 'left',
          borderRadius: ink.radius.control,
        }}
      >
        <ProjectIconTile project={project} size="column" />
        <div style={{ flex: 1, minWidth: 0 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 6, minWidth: 0 }}>
            <span
              style={{
                flex: 1,
                minWidth: 0,
                fontFamily: bodyTypo.fontFamily,
                fontSize: bodyTypo.fontSizePx,
                fontWeight: selected ? 600 : bodyTypo.fontWeight,
                lineHeight: bodyTypo.lineHeightCss,
                color: rgbaToCss(rowFg),
                overflow: 'hidden',
                textOverflow: 'ellipsis',
                whiteSpace: 'nowrap',
              }}
            >
              {project.name}
            </span>
            <span
              className="woozy-tabular-nums"
              title={`${progress.done} of ${progress.total} done`}
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(rowSec),
                flexShrink: 0,
              }}
            >
              {progress.label}
            </span>
          </div>
          <div
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(rowSec),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
              marginTop: SPACE.hair,
            }}
          >
            {whereLine}
          </div>
        </div>
      </button>

      {(hovering || selected || menuOpen) && (
        <button
          ref={triggerBtnRef}
          type="button"
          aria-label={`${project.name} options`}
          aria-haspopup="menu"
          aria-expanded={menuOpen}
          title="Rename, change its look or status"
          onClick={(e) => {
            e.stopPropagation();
            if (menuOpen) {
              setMenuPos(null);
            } else {
              const rect = e.currentTarget.getBoundingClientRect();
              openMenuAt(rect.right - 184, rect.bottom + SPACE.xs);
            }
          }}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: HEIGHT.compact,
            height: HEIGHT.compact,
            marginRight: SPACE.xs,
            border: 'none',
            borderRadius: ink.radius.compact,
            backgroundColor: menuOpen ? rgbaToCss(ink.buttonFill) : 'transparent',
            color: rgbaToCss(rowSec),
            cursor: 'pointer',
            flexShrink: 0,
          }}
        >
          <MoreHorizontal size={ICON_SIZE.control} strokeWidth={2} />
        </button>
      )}

      {menuNode &&
        (typeof document !== 'undefined' ? createPortal(menuNode, document.body) : menuNode)}
    </div>
  );
}

function ProjectMenuItem({
  label,
  checked = false,
  destructive = false,
  onClick,
}: {
  readonly label: string;
  readonly checked?: boolean;
  readonly destructive?: boolean;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', checked ? 600 : 400, 'body');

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
        justifyContent: 'space-between',
        gap: SPACE.s,
        minHeight: HEIGHT.compact,
        padding: `0 ${SPACE.s}px`,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hover ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(destructive ? ink.red : ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        fontWeight: noteTypo.fontWeight,
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
      }}
    >
      <span>{label}</span>
      {checked && (
        <span style={{ color: rgbaToCss(ink.accentText), fontWeight: 700 }}>✓</span>
      )}
    </button>
  );
}

// MARK: - Loose Task Row

function LooseTaskRow({
  task,
  onMakeProject,
}: {
  readonly task: ProjectStep;
  readonly onMakeProject: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      draggable
      onDragStart={(e) => {
        e.dataTransfer.setData(DRAG_TASK_MIME, String(task.id));
        e.dataTransfer.setData('text/plain', String(task.id));
        e.dataTransfer.effectAllowed = 'move';
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      title="Drag onto a project to move it in"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        minHeight: HEIGHT.compact,
        paddingLeft: EDGE.text - EDGE.box,
        paddingRight: SPACE.s,
        paddingTop: SPACE.xs,
        paddingBottom: SPACE.xs,
        borderRadius: ink.radius.control,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        cursor: 'grab',
        transition: 'background-color 120ms ease-out',
      }}
    >
      <span
        style={{
          flex: 1,
          minWidth: 0,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.primary),
          display: '-webkit-box',
          WebkitLineClamp: 2,
          WebkitBoxOrient: 'vertical',
          overflow: 'hidden',
        }}
      >
        {task.title}
      </span>
      {hovering && (
        <span style={{ flexShrink: 0 }}>
          <TextButton
            title="Make it a project"
            tone="accent"
            help="This task becomes the goal of a new project"
            onClick={(e) => {
              e.stopPropagation();
              onMakeProject();
            }}
          />
        </span>
      )}
    </div>
  );
}
