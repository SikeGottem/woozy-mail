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

export * from './mailHelpers';
export * from './mailQuery';
export * from './linkSafety';
export * from './printEmail';
