// 4-column Kanban board (Waiting, Can start, Doing now, Done) with drag-and-drop status transitions, inline step add, scope/sort controls, and click-to-open StepPopover.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Plus } from 'lucide-react';
import {
  Chip,
  LineField,
  MenuWord,
  SwitchToggle,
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
  Project,
  ProjectDetail,
  StepStanding,
  StepStatus,
  TableScope,
  TableSortField,
  TaskPriority,
} from '../../types/models';
import { formatIsoDate } from '../../utils/dateParser';
import { ProjectIconTile, StepMarkerFace } from './ProjectIcon';
import { DRAG_TASK_MIME } from './ProjectsColumn';
import { StepDateCard, StepPopover } from './StepPopover';
import {
  displayStepTitle,
  formatCardDueWords,
  isStepOverdue,
  PRIORITY_LABELS,
  PRIORITY_RANK,
  priorityColor,
  STANDING_LABELS,
  type TaskRowItem,
} from './tasksHelpers';

// P-8: Column order matches macOS ProjectBoardView.swift (Doing now -> Can start -> Waiting -> Done)
const BOARD_COLUMNS: readonly StepStanding[] = [
  'doingNow',
  'canStart',
  'waiting',
  'done',
] as const;

export interface ProjectBoardViewProps {
  readonly rows: readonly TaskRowItem[];
  readonly projects: readonly Project[];
  readonly projectDetails: Record<number, ProjectDetail>;
  readonly selectedProjectId: number | null;
  readonly scope: TableScope;
  readonly sort: TableSortField;
  readonly hideDone: boolean;
  readonly weekStart?: Preferences['weekStart'];
  readonly layout: FlowLayoutResult | null;
  readonly stepLabels: Record<number, string>;
  readonly canReopenStep?: (stepId: number) => boolean;
  readonly onChangeScope: (scope: TableScope) => void;
  readonly onChangeSort: (sort: TableSortField) => void;
  readonly onToggleHideDone: () => void;
  readonly onAddStep: (
    title: string,
    opts?: { projectId?: number | null; status?: StepStatus; after?: number[] }
  ) => void;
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
  readonly onSetStepLabel: (stepId: number, label: string | null, projectId?: number) => void;
  readonly onSetStepDue: (stepId: number, isoDate: string | null, dueTime?: string | null) => void;
  readonly onSetStepDueText?: (stepId: number, rawText: string) => void;
  readonly onDeleteStep?: (stepId: number) => void;
}

export function ProjectBoardView({
  rows,
  projects,
  projectDetails,
  selectedProjectId,
  scope,
  sort,
  hideDone,
  weekStart = 'monday',
  layout,
  stepLabels,
  canReopenStep,
  onChangeScope,
  onChangeSort,
  onToggleHideDone,
  onAddStep,
  onUpdateStep,
  onSetStepLabel,
  onSetStepDue,
  onSetStepDueText,
}: ProjectBoardViewProps): React.ReactElement {
  const ink = useInk();
  const [targetedColumn, setTargetedColumn] = useState<StepStanding | null>(null);
  const [addingColumn, setAddingColumn] = useState<StepStanding | null>(null);
  const [newTitle, setNewTitle] = useState('');
  const [detailStepId, setDetailStepId] = useState<number | null>(null);
  const [datePickerOpen, setDatePickerOpen] = useState(false);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  // Restore focus cleanly when StepPopover overlay closes.
  useEffect(() => {
    if (detailStepId !== null) {
      previousFocusRef.current =
        document.activeElement instanceof HTMLElement ? document.activeElement : null;
    } else if (previousFocusRef.current) {
      const target = previousFocusRef.current;
      previousFocusRef.current = null;
      if (target.isConnected) target.focus();
    }
  }, [detailStepId]);

  // Esc closes StepDateCard first, then StepPopover overlay (UX-027).
  useEffect(() => {
    if (detailStepId === null) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key !== 'Escape' || e.defaultPrevented) return;
      e.preventDefault();
      e.stopPropagation();
      if (datePickerOpen) {
        setDatePickerOpen(false);
      } else {
        setDetailStepId(null);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [detailStepId, datePickerOpen]);

  const todayIso = useMemo(() => formatIsoDate(new Date()), []);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const scopedRows = useMemo(() => {
    let list = rows.filter((r) => !r.step.isIdea);
    if (scope === 'project' && selectedProjectId !== null) {
      list = list.filter((r) => r.project?.id === selectedProjectId);
    } else if (scope === 'loose') {
      list = list.filter((r) => r.project === null);
    }
    const sorted = [...list].sort((a, b) => {
      switch (sort) {
        case 'due': {
          const da = a.step.dueDate ?? '9999-99-99';
          const db = b.step.dueDate ?? '9999-99-99';
          return da !== db ? da.localeCompare(db) : a.treeIndex - b.treeIndex;
        }
        case 'priority': {
          const pa = PRIORITY_RANK[a.step.priority];
          const pb = PRIORITY_RANK[b.step.priority];
          return pa !== pb ? pa - pb : a.treeIndex - b.treeIndex;
        }
        case 'title':
          return a.step.title.localeCompare(b.step.title);
        default:
          return a.treeIndex - b.treeIndex;
      }
    });
    return sorted;
  }, [rows, scope, selectedProjectId, sort]);

  const byColumn = useMemo(() => {
    const map: Record<StepStanding, TaskRowItem[]> = {
      waiting: [],
      canStart: [],
      doingNow: [],
      done: [],
    };
    for (const r of scopedRows) {
      if (hideDone && r.standing === 'done') continue;
      map[r.standing].push(r);
    }
    return map;
  }, [scopedRows, hideDone]);

  const detailRow = useMemo(
    () => (detailStepId !== null ? rows.find((r) => r.id === detailStepId) ?? null : null),
    [rows, detailStepId]
  );

  const defaultProjectIdForAdd =
    scope === 'loose' ? null : selectedProjectId ?? projects[0]?.id ?? null;

  const handleDropOnStanding = (standing: StepStanding, e: React.DragEvent): void => {
    e.preventDefault();
    setTargetedColumn(null);
    const raw =
      e.dataTransfer.getData(DRAG_TASK_MIME) || e.dataTransfer.getData('text/plain');
    const stepId = Number(raw);
    if (!Number.isInteger(stepId) || stepId <= 0) return;

    const existing = rows.find((r) => r.id === stepId);
    const nextStatus: StepStatus =
      standing === 'doingNow'
        ? 'in_progress'
        : standing === 'done'
          ? 'done'
          : 'todo';
    // P-10: Do not reopen historical done steps outside this session
    if (existing?.standing === 'done' && nextStatus !== 'done' && canReopenStep && !canReopenStep(stepId)) {
      return;
    }
    onUpdateStep({ stepId, status: nextStatus });
  };

  const handleCommitInlineAdd = (standing: StepStanding): void => {
    const clean = newTitle.trim();
    if (clean) {
      const status: StepStatus =
        standing === 'doingNow'
          ? 'in_progress'
          : standing === 'done'
            ? 'done'
            : 'todo';
      onAddStep(clean, { projectId: defaultProjectIdForAdd, status });
    }
    setNewTitle('');
    setAddingColumn(null);
  };

  return (
    <div
      data-testid="project-board-view"
      style={{
        display: 'flex',
        flexDirection: 'column',
        flex: 1,
        minHeight: 0,
        minWidth: 0,
        position: 'relative',
      }}
    >
      {/* Filter & Sort Strip */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          flexWrap: 'wrap',
          gap: `${SPACE.xs}px ${SPACE.xl}px`,
          padding: `${SPACE.m}px ${EDGE.gutter}px ${SPACE.s}px`,
          flexShrink: 0,
        }}
      >
        <MenuWord
          label="Board scope"
          value={scope}
          options={[
            ...(selectedProjectId !== null
              ? [{ value: 'project', label: 'This project' }]
              : []),
            { value: 'all', label: 'All tasks' },
            { value: 'loose', label: 'Not in a project' },
          ]}
          onChange={(v) => onChangeScope(v as TableScope)}
        />

        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.xs }}>
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Sort by
          </span>
          <MenuWord
            label="Sort board by"
            value={sort}
            options={[
              { value: 'treeOrder', label: 'Tree order' },
              { value: 'due', label: 'Due date' },
              { value: 'priority', label: 'Priority' },
              { value: 'title', label: 'Title' },
            ]}
            onChange={(v) => onChangeSort(v as TableSortField)}
          />
        </div>

        <SwitchToggle
          title="Hide done"
          checked={hideDone}
          onChange={onToggleHideDone}
        />
      </div>

      {/* 4 Kanban Columns */}
      <div
        style={{
          flex: 1,
          minHeight: 0,
          overflow: 'auto',
          padding: `${SPACE.s}px ${EDGE.gutter - EDGE.hang}px ${SPACE.xxl}px`,
        }}
      >
        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(4, minmax(196px, 1fr))',
            gap: SPACE.l,
            minWidth: 196 * 4 + SPACE.l * 3,
            alignItems: 'start',
          }}
        >
          {BOARD_COLUMNS.map((standing) => {
            const colRows = byColumn[standing];
            const isTargeted = targetedColumn === standing;
            const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');

            return (
              <section
                key={standing}
                data-testid={`board-column-${standing}`}
                aria-label={`${STANDING_LABELS[standing]} column`}
                onDragOver={(e) => {
                  e.preventDefault();
                  e.dataTransfer.dropEffect = 'move';
                  setTargetedColumn(standing);
                }}
                onDragLeave={() => {
                  if (targetedColumn === standing) setTargetedColumn(null);
                }}
                onDrop={(e) => handleDropOnStanding(standing, e)}
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.s,
                  minHeight: 280,
                  padding: SPACE.s,
                  borderRadius: ink.radius.card,
                  backgroundColor: isTargeted
                    ? rgbaToCss(withAlpha(ink.accent, 0.08))
                    : 'transparent',
                  outline: isTargeted
                    ? `${STROKE.focus}px dashed ${rgbaToCss(ink.accent)}`
                    : 'none',
                  transition: 'background-color 120ms ease-out',
                }}
              >
                {/* Column Header */}
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.s,
                    minHeight: HEIGHT.compact,
                    paddingLeft: SPACE.xs,
                  }}
                >
                  <StepMarkerFace standing={standing} size={13} />
                  <h3
                    className="woozy-role-label"
                    style={{
                      margin: 0,
                      fontFamily: labelTypo.fontFamily,
                      fontSize: labelTypo.fontSizePx,
                      fontWeight: 600,
                      letterSpacing: labelTypo.letterSpacingPx,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {STANDING_LABELS[standing]}
                  </h3>
                  <span
                    className="woozy-tabular-nums"
                    style={{
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {colRows.length}
                  </span>
                </div>

                {/* Cards */}
                {colRows.map((row) => (
                  <BoardTaskCard
                    key={row.id}
                    row={row}
                    todayIso={todayIso}
                    selected={detailStepId === row.id}
                    showProject={scope !== 'project'}
                    onClick={() => {
                      setDetailStepId(row.id);
                      setDatePickerOpen(false);
                    }}
                  />
                ))}

                {colRows.length === 0 && (
                  <div
                    style={{
                      padding: `${SPACE.m}px ${SPACE.s}px`,
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(withAlpha(ink.secondary, 0.72)),
                    }}
                  >
                    {standing === 'done' && hideDone
                      ? 'Done steps hidden'
                      : 'Drop a step here'}
                  </div>
                )}

                {/* Inline Add Step in column */}
                {addingColumn === standing ? (
                  <div
                    style={{
                      padding: `${SPACE.s}px ${SPACE.m}px`,
                      borderRadius: ink.radius.card,
                      backgroundColor: rgbaToCss(ink.raised),
                      border: `${STROKE.edge(ink)}px solid ${rgbaToCss(ink.accent)}`,
                    }}
                  >
                    <LineField
                      label={`Add step to ${STANDING_LABELS[standing]}`}
                      value={newTitle}
                      onChange={setNewTitle}
                      placeholder="New step title"
                      typeStyle="note"
                      autoFocus
                      onKeyDown={(e) => {
                        if (e.key === 'Enter') {
                          e.preventDefault();
                          handleCommitInlineAdd(standing);
                        } else if (e.key === 'Escape') {
                          e.preventDefault();
                          setNewTitle('');
                          setAddingColumn(null);
                        }
                      }}
                    />
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: SPACE.m,
                        marginTop: SPACE.xs,
                      }}
                    >
                      <TextButton
                        title="Add"
                        tone="accent"
                        disabled={!newTitle.trim()}
                        onClick={() => handleCommitInlineAdd(standing)}
                      />
                      <TextButton
                        title="Cancel"
                        tone="quiet"
                        onClick={() => {
                          setNewTitle('');
                          setAddingColumn(null);
                        }}
                      />
                    </div>
                  </div>
                ) : (
                  <div style={{ paddingLeft: SPACE.xs }}>
                    <Chip
                      kind="add"
                      title="Add step"
                      icon={<Plus size={ICON_SIZE.inline} strokeWidth={2.2} />}
                      label={`Add step to ${STANDING_LABELS[standing]}`}
                      onClick={() => {
                        setAddingColumn(standing);
                        setNewTitle('');
                      }}
                    />
                  </div>
                )}
              </section>
            );
          })}
        </div>
      </div>

      {/* Step Detail Modal/Popover on Card Click */}
      {detailRow && (
        <div
          role="presentation"
          onMouseDown={(e) => {
            if (e.target === e.currentTarget) {
              setDetailStepId(null);
              setDatePickerOpen(false);
            }
          }}
          style={{
            position: 'fixed',
            inset: 0,
            backgroundColor: rgbaToCss(withAlpha(ink.veil, 0.35)),
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: SPACE.l,
            zIndex: 110,
            padding: SPACE.l,
          }}
        >
          <StepPopover
            step={detailRow.step}
            standing={detailRow.standing}
            waitingOn={
              detailRow.waitingOnNames.length > 0
                ? `After ${detailRow.waitingOnNames.join(', ')}`
                : null
            }
            label={stepLabels[detailRow.id] ?? null}
            detail={
              detailRow.project ? projectDetails[detailRow.project.id] ?? null : null
            }
            layout={layout}
            datePickerOpen={datePickerOpen}
            canReopen={canReopenStep ? canReopenStep(detailRow.id) : true}
            onToggleDatePicker={() => setDatePickerOpen((o) => !o)}
            onSelectStep={(id) => {
              setDetailStepId(id);
              setDatePickerOpen(false);
            }}
            onRename={(title) => onUpdateStep({ stepId: detailRow.id, title })}
            onSetStatus={(status) => onUpdateStep({ stepId: detailRow.id, status })}
            onSetPriority={(priority) => onUpdateStep({ stepId: detailRow.id, priority })}
            onSetLabel={(val) =>
              onSetStepLabel(detailRow.id, val, detailRow.project?.id)
            }
            onAddDependency={(depId) =>
              onUpdateStep({ stepId: detailRow.id, addAfter: [depId] })
            }
            onRemoveDependency={(depId) =>
              onUpdateStep({ stepId: detailRow.id, removeAfter: [depId] })
            }
            onAddAfter={(title) =>
              onAddStep(title, { projectId: detailRow.project?.id ?? null, after: [detailRow.id] })
            }
            onAddBeside={(title) =>
              onAddStep(title, { projectId: detailRow.project?.id ?? null, after: detailRow.step.after })
            }
            onRemoveFromProject={() =>
              onUpdateStep({ stepId: detailRow.id, projectId: null })
            }
            onClose={() => {
              setDetailStepId(null);
              setDatePickerOpen(false);
            }}
          />

          {datePickerOpen && (
            <StepDateCard
              step={detailRow.step}
              weekStart={weekStart}
              onSelectDate={(iso, dueTime) => onSetStepDue(detailRow.id, iso, dueTime)}
              onSelectDueText={
                onSetStepDueText ? (raw) => onSetStepDueText(detailRow.id, raw) : undefined
              }
              onClose={() => setDatePickerOpen(false)}
            />
          )}
        </div>
      )}
    </div>
  );
}

// MARK: - Board Card

function BoardTaskCard({
  row,
  todayIso,
  selected,
  showProject,
  onClick,
}: {
  readonly row: TaskRowItem;
  readonly todayIso: string;
  readonly selected: boolean;
  readonly showProject: boolean;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'body');

  const isRuled = ink.style.cards === 'ruled';
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  const dueWords = formatCardDueWords(row.step.dueDate);
  const late = isStepOverdue(row.step.dueDate, row.standing, todayIso);

  return (
    <div
      data-testid={`board-card-${row.id}`}
      draggable
      role="button"
      tabIndex={0}
      onClick={onClick}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          onClick();
        }
      }}
      onDragStart={(e) => {
        e.dataTransfer.setData(DRAG_TASK_MIME, String(row.id));
        e.dataTransfer.setData('text/plain', String(row.id));
        e.dataTransfer.effectAllowed = 'move';
      }}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.xs,
        padding: `${SPACE.s + SPACE.hair}px ${EDGE.hang}px`,
        borderRadius: ink.radius.card,
        backgroundColor: selected
          ? rgbaToCss(withAlpha(ink.accent, 0.12))
          : isRuled
            ? hover
              ? rgbaToCss(ink.hover)
              : rgbaToCss(ink.paper)
            : hover
              ? rgbaToCss(ink.hover)
              : rgbaToCss(ink.raised),
        border: selected
          ? `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}`
          : `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: isRuled ? undefined : shadowsToCss(ink.objectShadows),
        cursor: 'pointer',
        transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
      }}
    >
      {/* Optional label line aligned with title left edge */}
      {row.label && (
        <span
          style={{
            paddingLeft: 14 + SPACE.s,
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            fontWeight: 500,
            color: rgbaToCss(ink.secondary),
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {row.label}
        </span>
      )}

      {/* Title with shape-differentiated marker */}
      <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
        <span style={{ paddingTop: 3 }}>
          <StepMarkerFace standing={row.standing} size={14} />
        </span>
        <span
          style={{
            flex: 1,
            minWidth: 0,
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            lineHeight: bodyTypo.lineHeightCss,
            color: rgbaToCss(row.standing === 'done' ? ink.secondary : ink.primary),
            display: '-webkit-box',
            WebkitLineClamp: 3,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {displayStepTitle(row.step.title)}
        </span>
      </div>

      {/* Meta: Project (only when scope !== 'project') + Due + Priority, aligned with title left edge */}
      {(showProject ||
        dueWords ||
        row.step.priority === 'critical' ||
        row.step.priority === 'high') && (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            flexWrap: 'wrap',
            paddingLeft: 14 + SPACE.s,
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {showProject &&
            (row.project ? (
              <span
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 6,
                  minWidth: 0,
                  maxWidth: '100%',
                }}
              >
                <ProjectIconTile project={row.project} size="row" />
                <span
                  style={{
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {row.project.name}
                </span>
              </span>
            ) : (
              <span>Not in a project</span>
            ))}

          {dueWords && (
            <span
              style={{
                color: rgbaToCss(late ? ink.red : ink.secondary),
                whiteSpace: 'nowrap',
              }}
            >
              {dueWords}
            </span>
          )}

          {(row.step.priority === 'critical' || row.step.priority === 'high') && (
            <span
              style={{
                color: rgbaToCss(priorityColor(ink, row.step.priority)),
                fontWeight: 600,
                whiteSpace: 'nowrap',
              }}
            >
              {PRIORITY_LABELS[row.step.priority]}
            </span>
          )}
        </div>
      )}

      {/* Waiting on prerequisites aligned with title left edge */}
      {row.standing === 'waiting' && row.waitingOnNames.length > 0 && (
        <div
          style={{
            paddingLeft: 14 + SPACE.s,
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          After {row.waitingOnNames.join(', ')}
        </div>
      )}
    </div>
  );
}
