// Barrel exports for the floating Woozy To-Do Bar window root and helpers.
export {
  default,
  formatTaskDueChip,
  getLogicalStickyDay,
  projectDotIndex,
  TodoBarApp,
  TodoBarContent,
} from './TodoBarApp';
export type { DueChipInfo, TodoBarAppProps, TodoBarContentProps } from './TodoBarApp';

export {
  hintText,
  matchesConfiguredShortcut,
  moveCursor,
  routeKey,
  routeStickyKey,
} from './keyRouting';
export type {
  KeyEventLike,
  KeyRoutingAction,
  KeyRoutingState,
  StickyKeyAction,
} from './keyRouting';

export { formatElapsedDuration, resolvePillContent } from './pillContent';
export type {
  PillContentState,
  PillContentTier,
  ResolvePillContentInput,
} from './pillContent';

export {
  appendingStickyLine,
  looksLikeTask,
  removingStickyLine,
  strippingStickyMarker,
} from './stickyHelpers';

export {
  editDistance,
  normalizeTaskTitle,
  parseSmartCaptureExtended,
  titlesAreNearDuplicates,
} from './smartCapture';
export type { ExtendedCaptureChip, ExtendedSmartCapture } from './smartCapture';
