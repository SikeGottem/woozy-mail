// Barrel export for the complete Tasks & Projects experience (Tree flow graph, Board, Table, ProjectsColumn, StepPopover, StepDateCard, and ProjectSheetModal).
export { TasksScreen } from './TasksScreen';
export type { TasksScreenProps } from './TasksScreen';

export { ProjectsColumn } from './ProjectsColumn';
export type { ProjectColumnFilter, ProjectsColumnProps } from './ProjectsColumn';

export { ProjectTreeView } from './ProjectTreeView';
export type { ProjectTreeViewProps } from './ProjectTreeView';

export { ProjectBoardView } from './ProjectBoardView';
export type { ProjectBoardViewProps } from './ProjectBoardView';

export { ProjectTableView } from './ProjectTableView';
export type { ProjectTableViewProps, TableColumnSort, TableGroupBy } from './ProjectTableView';

export {
  LabelInlineEditor,
  STEP_DATE_CARD_WIDTH,
  STEP_POPOVER_WIDTH,
  StepDateCard,
  StepPopover,
} from './StepPopover';
export type {
  LabelInlineEditorProps,
  StepDateCardProps,
  StepPopoverProps,
} from './StepPopover';

export { ProjectSheetModal } from './ProjectSheetModal';
export type { ProjectSheetModalProps } from './ProjectSheetModal';

export { ProjectIconTile, renderProjectGlyph, StepMarkerFace, TasksPulseStyles } from './ProjectIcon';
export type { ProjectIconTileProps, StepMarkerFaceProps } from './ProjectIcon';

export {
  buildAllTaskRows,
  buildMonthGrid,
  computePopoverOrigin,
  formatCardDueWords,
  formatShortDue,
  formatStageHeader,
  getDueQuickPicks,
  parseNaturalDateInput,
  PROJECT_GLYPHS,
  PROJECT_PALETTE_HEXES,
  PROJECT_PALETTE_NAMES,
  projectProgressFraction,
  proposeProjectSort,
  proposeProjectSteps,
  resolveProjectColor,
  resolveProjectFnvDot,
  suggestProjectIcon,
} from './tasksHelpers';
export type {
  DueQuickPicks,
  MonthDayCell,
  PopoverPlacementInput,
  ProjectGlyphDef,
  ProjectPlanProposal,
  ProposedNewStep,
  TaskRowItem,
} from './tasksHelpers';
