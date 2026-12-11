// Sortable Tasks & Projects Table view (Status, Title, Stage/Label, Due, Dependencies, Priority) with status/label/scope filters, Hide done checkbox, inline status toggling, StepDateCard due editor, and quick-add row.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { ChevronDown, ChevronUp, Plus } from 'lucide-react';
import {
  Dot,
  EmptyState,
  LineField,
  MenuWord,
  TextButton,
} from '../../components/ui';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE } from '../../theme/types';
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
import { formatIsoDate, parseTaskQuickAdd } from '../../utils/dateParser';
import { ProjectIconTile, StepMarkerFace } from './ProjectIcon';
import { DRAG_TASK_MIME } from './ProjectsColumn';
import { LabelInlineEditor, StepDateCard, StepPopover } from './StepPopover';
import {
  displayStepTitle,
  formatCardDueWords,
  isStepOverdue,
  PRIORITY_LABELS,
  PRIORITY_RANK,
  priorityColor,
  STANDING_LABELS,
  standingDotColor,
  type TaskRowItem,
} from './tasksHelpers';

export type TableColumnSort =
  | 'treeOrder'
  | 'status'
  | 'title'
  | 'label'
  | 'due'
  | 'dependencies'
  | 'priority';

export type TableGroupBy = 'none' | 'project' | 'status';

const STANDING_ORDER: Record<StepStanding, number> = {
  doingNow: 0,
  canStart: 1,
  waiting: 2,
  done: 3,
};

export interface ProjectTableViewProps {
  readonly rows: readonly TaskRowItem[];
  readonly projects: readonly Project[];
  readonly projectDetails: Record<number, ProjectDetail>;
  readonly selectedProjectId: number | null;
  readonly scope: TableScope;
  readonly defaultSort?: TableSortField;
  readonly statusFilter: StepStanding | 'all';
  readonly hideDone: boolean;
  readonly weekStart?: Preferences['weekStart'];
  readonly layout: FlowLayoutResult | null;
  readonly stepLabels: Record<number, string>;
  readonly canReopenStep?: (stepId: number) => boolean;
  readonly onChangeScope: (scope: TableScope) => void;
  readonly onChangeStatusFilter: (status: StepStanding | 'all') => void;
  readonly onToggleHideDone: () => void;
  readonly onAddStep: (
    title: string,
    opts?: { projectId?: number | null; dueDate?: string | null; after?: number[] }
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

export function ProjectTableView({
  rows,
  projects,
  projectDetails,
  selectedProjectId,
  scope,
  defaultSort,
  statusFilter,
  hideDone,
  weekStart = 'monday',
  layout,
  stepLabels,
  canReopenStep,
  onChangeScope,
  onChangeStatusFilter,
  onToggleHideDone,
  onAddStep,
  onUpdateStep,
  onSetStepLabel,
  onSetStepDue,
  onSetStepDueText,
}: ProjectTableViewProps): React.ReactElement {
  const ink = useInk();
  const [sortCol, setSortCol] = useState<TableColumnSort>(defaultSort ?? 'treeOrder');
  const [sortDir, setSortDir] = useState<'asc' | 'desc'>('asc');
  const [labelFilter, setLabelFilter] = useState<string>('all');
  // P-9: Default Group By to 'project' (matching macOS ProjectTableView)
  const [groupBy, setGroupBy] = useState<TableGroupBy>('project');
  const [dropSectionKey, setDropSectionKey] = useState<string | null>(null);
  const [editingLabelStepId, setEditingLabelStepId] = useState<number | null>(null);
  const [duePickerStepId, setDuePickerStepId] = useState<number | null>(null);
  const [detailStepId, setDetailStepId] = useState<number | null>(null);
  const [detailDateOpen, setDetailDateOpen] = useState(false);
  const [quickAddTitle, setQuickAddTitle] = useState('');
  const previousFocusRef = useRef<HTMLElement | null>(null);

  // Sync default table sort from Settings preference (UX-006 #9).
  useEffect(() => {
    if (defaultSort) {
      setSortCol(defaultSort);
      setSortDir('asc');
    }
  }, [defaultSort]);

  // Restore focus cleanly when StepPopover or StepDateCard overlay closes.
  const anyOverlayOpen = duePickerStepId !== null || detailStepId !== null;
  useEffect(() => {
    if (anyOverlayOpen) {
      previousFocusRef.current =
        document.activeElement instanceof HTMLElement ? document.activeElement : null;
    } else if (previousFocusRef.current) {
      const target = previousFocusRef.current;
      previousFocusRef.current = null;
      if (target.isConnected) target.focus();
    }
  }, [anyOverlayOpen]);

  // Esc closes StepDateCard / StepPopover overlays cleanly (UX-027).
  useEffect(() => {
    if (!anyOverlayOpen) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key !== 'Escape' || e.defaultPrevented) return;
      e.preventDefault();
      e.stopPropagation();
      if (duePickerStepId !== null) {
        setDuePickerStepId(null);
      } else if (detailDateOpen) {
        setDetailDateOpen(false);
      } else if (detailStepId !== null) {
        setDetailStepId(null);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [anyOverlayOpen, duePickerStepId, detailDateOpen, detailStepId]);

  const todayIso = useMemo(() => formatIsoDate(new Date()), []);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  // Collect distinct labels across rows in scope
  const availableLabels = useMemo(() => {
    const set = new Set<string>();
    for (const r of rows) {
      if (r.label) set.add(r.label);
    }
    return Array.from(set).sort((a, b) => a.localeCompare(b));
  }, [rows]);

  const filteredAndSorted = useMemo(() => {
    let list = [...rows];
    if (scope === 'project' && selectedProjectId !== null) {
      list = list.filter((r) => r.project?.id === selectedProjectId);
    } else if (scope === 'loose') {
      list = list.filter((r) => r.project === null);
    }
    if (hideDone) {
      list = list.filter((r) => r.standing !== 'done');
    }
    if (statusFilter !== 'all') {
      // P-9: Exclude ideas when filtering by a concrete standing
      list = list.filter((r) => !r.step.isIdea && r.standing === statusFilter);
    }
    if (labelFilter === '__none__') {
      list = list.filter((r) => !r.label);
    } else if (labelFilter !== 'all') {
      list = list.filter((r) => r.label === labelFilter);
    }

    const mult = sortDir === 'asc' ? 1 : -1;
    list.sort((a, b) => {
      let cmp = 0;
      switch (sortCol) {
        case 'status':
          cmp = STANDING_ORDER[a.standing] - STANDING_ORDER[b.standing];
          break;
        case 'title':
          cmp = a.step.title.localeCompare(b.step.title);
          break;
        case 'label':
          cmp = (a.label ?? '\uffff').localeCompare(b.label ?? '\uffff');
          break;
        case 'due':
          cmp = (a.step.dueDate ?? '9999-99-99').localeCompare(
            b.step.dueDate ?? '9999-99-99'
          );
          break;
        case 'dependencies':
          cmp = a.step.after.length - b.step.after.length;
          break;
        case 'priority':
          cmp = PRIORITY_RANK[a.step.priority] - PRIORITY_RANK[b.step.priority];
          break;
        default:
          cmp = a.treeIndex - b.treeIndex;
          break;
      }
      return cmp !== 0 ? cmp * mult : a.treeIndex - b.treeIndex;
    });
    return list;
  }, [rows, scope, selectedProjectId, hideDone, statusFilter, labelFilter, sortCol, sortDir]);

  const sections = useMemo(() => {
    if (groupBy === 'none') {
      return [{ key: 'all', title: '', project: null as Project | null, standing: null as StepStanding | null, rows: filteredAndSorted }];
    }
    if (groupBy === 'status') {
      const order: StepStanding[] = ['doingNow', 'canStart', 'waiting', 'done'];
      return order
        .map((st) => ({
          key: `status-${st}`,
          title: STANDING_LABELS[st],
          project: null as Project | null,
          standing: st,
          rows: filteredAndSorted.filter((r) => r.standing === st),
        }))
        .filter((s) => s.rows.length > 0);
    }
    // Group by project
    const map = new Map<string, { key: string; title: string; project: Project | null; standing: StepStanding | null; rows: TaskRowItem[] }>();
    for (const r of filteredAndSorted) {
      const key = r.project ? `proj-${r.project.id}` : 'proj-none';
      let bucket = map.get(key);
      if (!bucket) {
        bucket = {
          key,
          title: r.project ? r.project.name : 'Not in a project',
          project: r.project,
          standing: null,
          rows: [],
        };
        map.set(key, bucket);
      }
      bucket.rows.push(r);
    }
    return Array.from(map.values());
  }, [filteredAndSorted, groupBy]);

  const toggleSort = (col: TableColumnSort): void => {
    if (sortCol === col) {
      setSortDir((prev) => (prev === 'asc' ? 'desc' : 'asc'));
    } else {
      setSortCol(col);
      setSortDir('asc');
    }
  };

  const handleQuickAdd = (): void => {
    const raw = quickAddTitle.trim();
    if (!raw) return;
    const parsed = parseTaskQuickAdd(raw);
    const title = parsed.title || raw;
    const projectId = scope === 'loose' ? null : selectedProjectId ?? projects[0]?.id ?? null;
    onAddStep(title, { projectId, dueDate: parsed.dueDate });
    setQuickAddTitle('');
  };

  const quickParsed = useMemo(
    () => (quickAddTitle.trim() ? parseTaskQuickAdd(quickAddTitle) : null),
    [quickAddTitle]
  );

  const duePickerRow = useMemo(
    () => (duePickerStepId !== null ? rows.find((r) => r.id === duePickerStepId) ?? null : null),
    [rows, duePickerStepId]
  );
  const detailRow = useMemo(
    () => (detailStepId !== null ? rows.find((r) => r.id === detailStepId) ?? null : null),
    [rows, detailStepId]
  );

  const activeProjects = useMemo(
    () => projects.filter((p) => p.status !== 'archived'),
    [projects]
  );

  return (
    <div
      data-testid="project-table-view"
      style={{
        display: 'flex',
        flexDirection: 'column',
        flex: 1,
        minHeight: 0,
        minWidth: 0,
        position: 'relative',
      }}
    >
      {/* Filter Bar */}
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
          label="Table scope"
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

        <MenuWord
          label="Filter by status"
          value={statusFilter}
          options={[
            { value: 'all', label: 'Any status' },
            { value: 'doingNow', label: 'Doing now', dot: standingDotColor(ink, 'doingNow') },
            { value: 'canStart', label: 'Can start', dot: standingDotColor(ink, 'canStart') },
            { value: 'waiting', label: 'Waiting', dot: standingDotColor(ink, 'waiting') },
            { value: 'done', label: 'Done', dot: standingDotColor(ink, 'done') },
          ]}
          onChange={(v) => onChangeStatusFilter(v as StepStanding | 'all')}
        />

        <MenuWord
          label="Filter by label"
          value={labelFilter}
          options={[
            { value: 'all', label: 'Any label' },
            ...availableLabels.map((lbl) => ({ value: lbl, label: lbl })),
            { value: '__none__', label: 'No label' },
          ]}
          onChange={setLabelFilter}
        />

        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.xs }}>
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Group by
          </span>
          <MenuWord
            label="Group by"
            value={groupBy}
            options={[
              { value: 'none', label: 'None' },
              { value: 'project', label: 'Project' },
              { value: 'status', label: 'Status' },
            ]}
            onChange={(v) => setGroupBy(v as TableGroupBy)}
          />
        </div>

        <label
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.s,
            minHeight: HEIGHT.compact,
            cursor: 'pointer',
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          <input
            type="checkbox"
            checked={hideDone}
            onChange={onToggleHideDone}
            style={{ accentColor: rgbaToCss(ink.accent) }}
          />
          <span>Hide done</span>
        </label>
      </div>

      {/* Scrollable Table */}
      <div
        style={{
          flex: 1,
          minHeight: 0,
          overflow: 'auto',
          padding: `0 ${EDGE.gutter}px ${SPACE.xxl}px`,
        }}
      >
        {filteredAndSorted.length === 0 ? (
          <div style={{ paddingTop: SPACE.xl }}>
            <EmptyState
              title="No tasks match these filters."
              detail={
                hideDone
                  ? 'Try clearing a filter or showing done steps.'
                  : 'Add a step below or switch scope.'
              }
              actionTitle={hideDone ? 'Show done' : undefined}
              onAction={hideDone ? onToggleHideDone : undefined}
            />
          </div>
        ) : (
          <table
            style={{
              width: '100%',
              borderCollapse: 'collapse',
              tableLayout: 'fixed',
              minWidth: 720,
            }}
          >
            <thead>
              <tr
                style={{
                  borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <SortableTh
                  label="Status"
                  width="168px"
                  active={sortCol === 'status'}
                  dir={sortDir}
                  onClick={() => toggleSort('status')}
                />
                <SortableTh
                  label="Title"
                  width="auto"
                  active={sortCol === 'title'}
                  dir={sortDir}
                  onClick={() => toggleSort('title')}
                />
                <SortableTh
                  label="Stage/Label"
                  width="132px"
                  active={sortCol === 'label'}
                  dir={sortDir}
                  onClick={() => toggleSort('label')}
                />
                <SortableTh
                  label="Due"
                  width="104px"
                  active={sortCol === 'due'}
                  dir={sortDir}
                  onClick={() => toggleSort('due')}
                />
                <SortableTh
                  label="Dependencies"
                  width="180px"
                  active={sortCol === 'dependencies'}
                  dir={sortDir}
                  onClick={() => toggleSort('dependencies')}
                />
                <SortableTh
                  label="Priority"
                  width="104px"
                  active={sortCol === 'priority'}
                  dir={sortDir}
                  onClick={() => toggleSort('priority')}
                />
              </tr>
            </thead>
            <tbody>
              {sections.map((section) => (
                <React.Fragment key={section.key}>
                  {section.title && (
                    <tr
                      data-testid={`table-group-${section.key}`}
                      onDragOver={(e) => {
                        if (
                          e.dataTransfer.types.includes(DRAG_TASK_MIME) ||
                          e.dataTransfer.types.includes('text/plain')
                        ) {
                          e.preventDefault();
                          e.dataTransfer.dropEffect = 'move';
                          if (dropSectionKey !== section.key) setDropSectionKey(section.key);
                        }
                      }}
                      onDragLeave={() =>
                        setDropSectionKey((cur) => (cur === section.key ? null : cur))
                      }
                      onDrop={(e) => {
                        e.preventDefault();
                        setDropSectionKey(null);
                        const raw =
                          e.dataTransfer.getData(DRAG_TASK_MIME) ||
                          e.dataTransfer.getData('text/plain');
                        const stepId = Number(raw);
                        if (!Number.isInteger(stepId) || stepId <= 0) return;
                        if (groupBy === 'project') {
                          onUpdateStep({ stepId, projectId: section.project?.id ?? null });
                        } else if (groupBy === 'status' && section.standing) {
                          const existing = rows.find((r) => r.id === stepId);
                          const nextStatus: StepStatus =
                            section.standing === 'doingNow'
                              ? 'in_progress'
                              : section.standing === 'done'
                                ? 'done'
                                : 'todo';
                          if (
                            existing?.standing === 'done' &&
                            nextStatus !== 'done' &&
                            canReopenStep &&
                            !canReopenStep(stepId)
                          ) {
                            return;
                          }
                          onUpdateStep({ stepId, status: nextStatus });
                        }
                      }}
                      style={{
                        backgroundColor:
                          dropSectionKey === section.key
                            ? rgbaToCss(withAlpha(ink.accent, 0.1))
                            : 'transparent',
                      }}
                    >
                      <td colSpan={6} style={{ paddingTop: SPACE.l, paddingBottom: SPACE.xs }}>
                        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                          {section.project ? (
                            <ProjectIconTile project={section.project} size="row" />
                          ) : section.standing ? (
                            <Dot color={standingDotColor(ink, section.standing)} size={9} />
                          ) : null}
                          <span
                            className="woozy-role-label"
                            style={{
                              fontFamily: labelTypo.fontFamily,
                              fontSize: labelTypo.fontSizePx,
                              fontWeight: 600,
                              color: rgbaToCss(ink.secondary),
                            }}
                          >
                            {section.title}
                          </span>
                          <span
                            className="woozy-tabular-nums"
                            style={{
                              fontFamily: noteTypo.fontFamily,
                              fontSize: noteTypo.fontSizePx,
                              color: rgbaToCss(ink.secondary),
                            }}
                          >
                            {section.rows.length}
                          </span>
                        </div>
                      </td>
                    </tr>
                  )}
                  {section.rows.map((row) => (
                    <TableTaskRow
                      key={row.id}
                      row={row}
                      showProjectChip={scope !== 'project' && groupBy !== 'project'}
                      activeProjects={activeProjects}
                      todayIso={todayIso}
                      editingLabel={editingLabelStepId === row.id}
                      onStartEditLabel={() => setEditingLabelStepId(row.id)}
                      onCommitLabel={(val) => {
                        onSetStepLabel(row.id, val, row.project?.id);
                        setEditingLabelStepId(null);
                      }}
                      onCancelEditLabel={() => setEditingLabelStepId(null)}
                      onToggleComplete={() => {
                        if (row.standing === 'done' && canReopenStep && !canReopenStep(row.id)) {
                          return;
                        }
                        const nextStatus: StepStatus =
                          row.standing === 'done'
                            ? 'todo'
                            : row.standing === 'canStart'
                              ? 'in_progress'
                              : 'done';
                        onUpdateStep({ stepId: row.id, status: nextStatus });
                      }}
                      onSetStatus={(status) => {
                        if (
                          row.standing === 'done' &&
                          status !== 'done' &&
                          canReopenStep &&
                          !canReopenStep(row.id)
                        ) {
                          return;
                        }
                        onUpdateStep({ stepId: row.id, status });
                      }}
                      onSetPriority={(priority) => onUpdateStep({ stepId: row.id, priority })}
                      onMoveProject={(projectId) => onUpdateStep({ stepId: row.id, projectId })}
                      onOpenDuePicker={() => setDuePickerStepId(row.id)}
                      onOpenDetail={() => {
                        setDetailStepId(row.id);
                        setDetailDateOpen(false);
                      }}
                    />
                  ))}
                </React.Fragment>
              ))}
            </tbody>
          </table>
        )}

        {/* Quick-Add Row at bottom of table */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            marginTop: SPACE.m,
            paddingTop: SPACE.xs,
            maxWidth: 560,
          }}
        >
          <Plus size={ICON_SIZE.control} strokeWidth={2} color={rgbaToCss(ink.secondary)} />
          <div style={{ flex: 1, minWidth: 0 }}>
            <LineField
              label="Quick add step"
              value={quickAddTitle}
              onChange={setQuickAddTitle}
              placeholder="Add a step… (try 'Test servo fri')"
              typeStyle="note"
              onKeyDown={(e) => {
                if (e.key === 'Enter') {
                  e.preventDefault();
                  handleQuickAdd();
                } else if (e.key === 'Escape') {
                  setQuickAddTitle('');
                }
              }}
            />
          </div>
          {quickParsed?.dueLabel && (
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.accentText),
                whiteSpace: 'nowrap',
              }}
            >
              {quickParsed.dueLabel}
            </span>
          )}
          {quickAddTitle.trim() && (
            <TextButton title="Add" tone="accent" onClick={handleQuickAdd} />
          )}
        </div>
      </div>

      {/* Standalone Date Card Modal when clicking a Due cell */}
      {duePickerRow && (
        <div
          role="presentation"
          onMouseDown={(e) => {
            if (e.target === e.currentTarget) setDuePickerStepId(null);
          }}
          style={{
            position: 'fixed',
            inset: 0,
            backgroundColor: rgbaToCss(withAlpha(ink.veil, 0.3)),
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            zIndex: 110,
          }}
        >
          <StepDateCard
            step={duePickerRow.step}
            weekStart={weekStart}
            onSelectDate={(iso, dueTime) => onSetStepDue(duePickerRow.id, iso, dueTime)}
            onSelectDueText={
              onSetStepDueText ? (raw) => onSetStepDueText(duePickerRow.id, raw) : undefined
            }
            onClose={() => setDuePickerStepId(null)}
          />
        </div>
      )}

      {/* Step Popover when clicking a Title */}
      {detailRow && (
        <div
          role="presentation"
          onMouseDown={(e) => {
            if (e.target === e.currentTarget) {
              setDetailStepId(null);
              setDetailDateOpen(false);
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
            datePickerOpen={detailDateOpen}
            canReopen={canReopenStep ? canReopenStep(detailRow.id) : true}
            onToggleDatePicker={() => setDetailDateOpen((o) => !o)}
            onSelectStep={(id) => {
              setDetailStepId(id);
              setDetailDateOpen(false);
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
              setDetailDateOpen(false);
            }}
          />

          {detailDateOpen && (
            <StepDateCard
              step={detailRow.step}
              weekStart={weekStart}
              onSelectDate={(iso, dueTime) => onSetStepDue(detailRow.id, iso, dueTime)}
              onSelectDueText={
                onSetStepDueText ? (raw) => onSetStepDueText(detailRow.id, raw) : undefined
              }
              onClose={() => setDetailDateOpen(false)}
            />
          )}
        </div>
      )}
    </div>
  );
}

// MARK: - Table Header & Row Sub-Components

function SortableTh({
  label,
  width,
  active,
  dir,
  onClick,
}: {
  readonly label: string;
  readonly width: string;
  readonly active: boolean;
  readonly dir: 'asc' | 'desc';
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  return (
    <th
      scope="col"
      aria-sort={active ? (dir === 'asc' ? 'ascending' : 'descending') : 'none'}
      style={{
        width,
        textAlign: 'left',
        padding: `${SPACE.m}px ${SPACE.s}px ${SPACE.s}px`,
        fontWeight: 600,
      }}
    >
      <button
        type="button"
        onClick={onClick}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: SPACE.xs,
          padding: 0,
          border: 'none',
          background: 'transparent',
          fontFamily: labelTypo.fontFamily,
          fontSize: labelTypo.fontSizePx,
          fontWeight: 600,
          letterSpacing: labelTypo.letterSpacingPx,
          color: rgbaToCss(active ? ink.primary : ink.secondary),
          cursor: 'pointer',
          whiteSpace: 'nowrap',
        }}
      >
        <span className="woozy-role-label">{label}</span>
        {active &&
          (dir === 'asc' ? (
            <ChevronUp size={12} strokeWidth={2.3} />
          ) : (
            <ChevronDown size={12} strokeWidth={2.3} />
          ))}
      </button>
    </th>
  );
}

function TableTaskRow({
  row,
  showProjectChip,
  activeProjects,
  todayIso,
  editingLabel,
  onStartEditLabel,
  onCommitLabel,
  onCancelEditLabel,
  onToggleComplete,
  onSetStatus,
  onSetPriority,
  onMoveProject,
  onOpenDuePicker,
  onOpenDetail,
}: {
  readonly row: TaskRowItem;
  readonly showProjectChip: boolean;
  readonly activeProjects: readonly Project[];
  readonly todayIso: string;
  readonly editingLabel: boolean;
  readonly onStartEditLabel: () => void;
  readonly onCommitLabel: (val: string | null) => void;
  readonly onCancelEditLabel: () => void;
  readonly onToggleComplete: () => void;
  readonly onSetStatus: (status: StepStatus) => void;
  readonly onSetPriority: (priority: TaskPriority) => void;
  readonly onMoveProject: (projectId: number | null) => void;
  readonly onOpenDuePicker: () => void;
  readonly onOpenDetail: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const dueWords = formatCardDueWords(row.step.dueDate);
  const late = isStepOverdue(row.step.dueDate, row.standing, todayIso);

  const statusMenuValue =
    row.standing === 'doingNow'
      ? 'in_progress'
      : row.standing === 'done'
        ? 'done'
        : 'todo';

  return (
    <tr
      data-testid={`table-row-${row.id}`}
      draggable
      onDragStart={(e) => {
        e.dataTransfer.setData(DRAG_TASK_MIME, String(row.id));
        e.dataTransfer.setData('text/plain', String(row.id));
        e.dataTransfer.effectAllowed = 'move';
      }}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      style={{
        borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        backgroundColor: hover ? rgbaToCss(ink.hover) : 'transparent',
        transition: 'background-color 120ms ease-out',
      }}
    >
      {/* Status: 1-click toggle marker + inline MenuWord (LOW-02 extra separation from Title) */}
      <td
        style={{
          padding: `${SPACE.xs}px ${SPACE.m}px ${SPACE.xs}px ${SPACE.s}px`,
          verticalAlign: 'middle',
          whiteSpace: 'nowrap',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
          <button
            type="button"
            aria-label={`Toggle status for ${row.step.title}`}
            title="Click to advance or toggle status"
            onClick={onToggleComplete}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: 24,
              height: 24,
              padding: 0,
              border: 'none',
              borderRadius: '9999px',
              background: 'transparent',
              cursor: 'pointer',
              flexShrink: 0,
            }}
          >
            <StepMarkerFace standing={row.standing} size={15} />
          </button>
          <MenuWord
            label={`Status for ${row.step.title}`}
            value={statusMenuValue}
            title={row.step.isIdea ? 'Idea' : STANDING_LABELS[row.standing]}
            options={[
              { value: 'in_progress', label: 'Doing now', dot: standingDotColor(ink, 'doingNow') },
              { value: 'todo', label: 'Not started', dot: standingDotColor(ink, 'canStart') },
              { value: 'done', label: 'Done', dot: standingDotColor(ink, 'done') },
            ]}
            onChange={(v) => onSetStatus(v as StepStatus)}
          />
        </div>
      </td>

      {/* Title (+ optional project inline menu when viewing All tasks) */}
      <td style={{ padding: `${SPACE.xs}px ${SPACE.s}px`, verticalAlign: 'middle' }}>
        <div style={{ display: 'flex', flexDirection: 'column', gap: 2, minWidth: 0 }}>
          <button
            type="button"
            onClick={onOpenDetail}
            title={row.step.title}
            className="woozy-focusable"
            style={{
              padding: 0,
              border: 'none',
              background: 'transparent',
              fontFamily: bodyTypo.fontFamily,
              fontSize: bodyTypo.fontSizePx,
              lineHeight: bodyTypo.lineHeightCss,
              color: rgbaToCss(row.standing === 'done' ? ink.secondary : ink.primary),
              textDecoration: row.standing === 'done' ? 'line-through' : 'none',
              textAlign: 'left',
              cursor: 'pointer',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {displayStepTitle(row.step.title)}
          </button>
          {showProjectChip && (
            <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
              {row.project && <ProjectIconTile project={row.project} size="row" />}
              <MenuWord
                label={`Project for ${row.step.title}`}
                value={row.project ? String(row.project.id) : 'none'}
                title={row.project ? row.project.name : 'Not in a project'}
                colour={row.project ? ink.secondary : withAlpha(ink.secondary, 0.72)}
                options={[
                  ...activeProjects.map((p) => ({
                    value: String(p.id),
                    label: p.name,
                  })),
                  { value: 'none', label: 'Not in a project' },
                ]}
                onChange={(val) =>
                  onMoveProject(val === 'none' ? null : Number(val))
                }
              />
            </div>
          )}
        </div>
      </td>

      {/* Stage / Label */}
      <td style={{ padding: `${SPACE.xs}px ${SPACE.s}px`, verticalAlign: 'middle' }}>
        {editingLabel ? (
          <LabelInlineEditor
            initial={row.label ?? ''}
            placeholder="Label"
            onCommit={onCommitLabel}
            onCancel={onCancelEditLabel}
          />
        ) : (
          <button
            type="button"
            onClick={onStartEditLabel}
            title={row.label ? 'Click to rename label' : 'Add a label'}
            className="woozy-focusable"
            style={{
              padding: `2px ${SPACE.xs}px`,
              marginLeft: -SPACE.xs,
              border: 'none',
              borderRadius: ink.radius.compact,
              background: row.label ? rgbaToCss(ink.wash) : 'transparent',
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(
                row.label ? ink.primary : withAlpha(ink.secondary, hover ? 0.85 : 0.45)
              ),
              cursor: 'pointer',
              maxWidth: '100%',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {row.label ?? (hover ? 'Add label' : '—')}
          </button>
        )}
      </td>

      {/* Due Date */}
      <td style={{ padding: `${SPACE.xs}px ${SPACE.s}px`, verticalAlign: 'middle' }}>
        <button
          type="button"
          onClick={onOpenDuePicker}
          title="Set or change due date"
          className="woozy-focusable"
          style={{
            padding: `2px ${SPACE.xs}px`,
            marginLeft: -SPACE.xs,
            border: 'none',
            borderRadius: ink.radius.compact,
            background: 'transparent',
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(
              dueWords
                ? late
                  ? ink.red
                  : ink.primary
                : withAlpha(ink.secondary, hover ? 0.85 : 0.45)
            ),
            cursor: 'pointer',
            whiteSpace: 'nowrap',
          }}
        >
          {dueWords ?? (hover ? 'Add date' : '—')}
        </button>
      </td>

      {/* Dependencies */}
      <td
        style={{
          padding: `${SPACE.xs}px ${SPACE.s}px`,
          verticalAlign: 'middle',
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          whiteSpace: 'nowrap',
        }}
        title={row.waitingOnTitles.join(', ')}
      >
        {row.waitingOnNames.length > 0 ? row.waitingOnNames.join(', ') : '—'}
      </td>

      {/* Priority */}
      <td style={{ padding: `${SPACE.xs}px ${SPACE.s}px`, verticalAlign: 'middle' }}>
        <MenuWord
          label={`Priority for ${row.step.title}`}
          value={row.step.priority}
          colour={priorityColor(ink, row.step.priority)}
          options={(['critical', 'high', 'medium', 'low'] as const).map((p) => ({
            value: p,
            label: PRIORITY_LABELS[p],
            dot: priorityColor(ink, p),
          }))}
          onChange={(v) => onSetPriority(v as TaskPriority)}
        />
      </td>
    </tr>
  );
}
