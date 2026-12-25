// Barrel export for the complete Woozy Mail Windows Calendar screen and subviews.
export { CalendarScreen } from './CalendarScreen';
export type { CalendarScreenProps } from './CalendarScreen';

export { CalendarSidebar } from './CalendarSidebar';
export type { CalendarSidebarProps } from './CalendarSidebar';

export { TimeGridView } from './TimeGridView';
export type { TimeGridViewProps } from './TimeGridView';

export { MonthGridView } from './MonthGridView';
export type { MonthGridViewProps } from './MonthGridView';

export { EventFormCard } from './EventFormCard';
export type { EventFormCardProps } from './EventFormCard';

export { FreeTimesModal } from './FreeTimesModal';
export type { FreeTimesModalProps } from './FreeTimesModal';

export {
  ALL_DAY_ROW_HEIGHT,
  CALENDAR_TASK_DND_MIME,
  canEditEvent,
  computeDefaultNewEventTimes,
  computeEventLook,
  computeFreeTimesAccurate,
  EVENT_CARD_LABEL_WIDTH,
  EVENT_CARD_WIDTH,
  formatClock,
  formatDayWell,
  formatDurationWords,
  formatEventTimeWords,
  formatFreeTimesSlots,
  formatPeriodTitle,
  formatShortTimeRange,
  formatSlotRangeInTimeZone,
  getAllDaySpanDays,
  getEventSupportedScopes,
  getFreeTimesDaysAccurate,
  getLastUsedEventDuration,
  getSafeExternalUrl,
  getVisibleSpanDays,
  GUTTER_GAP,
  HOUR_HEIGHT,
  isAnchorShowingToday,
  isSecondTimeZoneActive,
  nextHalfHour,
  openSafeExternalUrl,
  parseCalendarQuickAddSafe,
  parseTypedClockInput,
  placeCardBeside,
  PRIMARY_GUTTER_WIDTH,
  resolveCalendarQuickAddSafe,
  resolveEventDurationMinutes,
  resolveEventFaceStyle,
  SECOND_GUTTER_WIDTH,
  setLastUsedEventDuration,
} from './calendarHelpers';
export type {
  EventLookSpec,
  PlacementEdge,
  PlacementResult,
  RectBox,
  ResolvedEventFaceStyle,
  TaskDragPayload,
} from './calendarHelpers';
