// Barrel export for the Mail experience (MailScreen, InboxPane, ReadingPane, EmailHtmlFrame, TodayStrip, and unified TasksList).
export { MailScreen } from './MailScreen';
export type { MailScreenProps } from './MailScreen';

export { InboxPane, getOrderedInboxRows } from './InboxPane';
export type { InboxPaneProps } from './InboxPane';

export { ReadingPane } from './ReadingPane';
export type { ReadingPaneProps } from './ReadingPane';

export { EmailHtmlFrame } from './EmailHtmlFrame';
export type { EmailHtmlFrameProps } from './EmailHtmlFrame';

export { TodayStrip, TasksList } from './TodayStrip';
export type { TodayStripProps, TasksListProps } from './TodayStrip';

export * from './mailHelpers';
