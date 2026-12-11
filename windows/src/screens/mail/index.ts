// Barrel export for the Mail experience (MailScreen, InboxPane, ReadingPane, EmailHtmlFrame, TodayStrip, TasksList, MailQuery, LinkSafety, PrintEmail & helpers).
export { MailScreen } from './MailScreen';
export type { MailScreenProps } from './MailScreen';

export { InboxPane, getOrderedInboxRows } from './InboxPane';
export type { InboxPaneProps } from './InboxPane';

export { ReadingPane, SnoozeFloatingMenu, FollowUpFloatingMenu } from './ReadingPane';
export type { ReadingPaneProps } from './ReadingPane';

export {
  EmailHtmlFrame,
  getShownQuotedMessageIds,
  isMessageQuotedShown,
  toggleMessageQuotedShown,
} from './EmailHtmlFrame';
export type { EmailHtmlFrameProps } from './EmailHtmlFrame';

export { TodayStrip, TasksList } from './TodayStrip';
export type { TodayStripProps, TasksListProps } from './TodayStrip';

export { MailLabelPill, MailLabelBar } from './MailLabelPill';
export type { MailLabelPillProps, MailLabelBarProps } from './MailLabelPill';

export { MailLabelsSection } from './MailLabelsSection';
export type { MailLabelsSectionProps } from './MailLabelsSection';

export { MailLabelPicker } from './MailLabelPicker';
export type { MailLabelPickerProps } from './MailLabelPicker';

export {
  MAIL_LABEL_SWATCHES,
  FORBIDDEN_LABEL_NAMES,
  RESERVED_SYSTEM_LABEL_NAMES,
  validateLabelNameClient,
  resolveLabelSwatchColor,
  resolveLabelsForRow,
} from './labelPalette';

export * from './mailHelpers';
export * from './mailQuery';
export * from './linkSafety';
export * from './printEmail';
