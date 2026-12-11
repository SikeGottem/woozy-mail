// Complete TypeScript domain models, JSON-RPC 2.0 wire contracts, and Electron preload API matching WoozyMailCore, WoozyTodoCore, and WoozyMailBridge 1:1.
import type {
  BridgeStatusInfo,
  RpcCallOptions,
  RpcIpcEnvelope,
  WoozyAppCommand,
  WoozyBridgeEvent,
  WoozyPlatformAPI,
  WoozyTodoBarAPI,
  WoozyWindowControlsAPI,
} from '../../electron/ipcTypes';

export type { BridgeStatusInfo, RpcCallOptions, RpcIpcEnvelope };

// MARK: - Navigation & Layout Primitives

export type AppPlace = 'home' | 'mail' | 'calendar' | 'tasks';

export type MailFilter =
  | 'all'
  | 'needsYou'
  | 'unread'
  | 'important'
  | 'starred'
  | 'snoozed'
  | 'scheduled'
  | 'sent'
  | 'archived';

export type CalendarSpan = 'day' | 'threeDay' | 'week' | 'month';

export type TasksViewMode = 'tree' | 'board' | 'table';

export type TableSortField = 'treeOrder' | 'due' | 'priority' | 'title';

export type TableScope = 'project' | 'all' | 'loose';

export type PaneBoundary =
  | 'mailList'
  | 'mailListWide'
  | 'todayStrip'
  | 'calendarColumn'
  | 'projects';

export type SettingsTab =
  | 'general'
  | 'accounts'
  | 'mail'
  | 'calendar'
  | 'tasks'
  | 'writing'
  | 'appearance'
  | 'shortcuts';

export type ActiveReadingPane = 'none' | 'draft' | 'task';

// MARK: - Mail Models (WoozyMailCore/Models.swift)

export type MailAccountKind = 'gmail' | 'outlook' | 'imap';

export interface MailAccount {
  /** Lowercased email address. */
  id: string;
  email: string;
  kind: MailAccountKind;
  label: string;
  /** Palette index 0..7. */
  colorIndex: number;
}

export interface MailAddress {
  name: string | null;
  email: string;
  displayName: string;
}

export interface MailAttachment {
  id: string;
  messageId: string;
  /** Sanitized via AttachmentNames.safe. */
  name: string;
  /** Size in bytes. */
  size: number;
  mimeType: string;
}

export interface MailMessage {
  id: string;
  threadId: string;
  from: MailAddress;
  to: MailAddress[];
  cc: MailAddress[];
  replyTo: MailAddress[];
  subject: string;
  /** RFC 3339 / ISO-8601 UTC string. */
  date: string;
  bodyText: string;
  quotedText: string | null;
  snippet: string;
  isFromMe: boolean;
  isAutomated: boolean;
  hasHtml: boolean;
  attachments: MailAttachment[];
  /** Untrusted RFC 2369 List-Unsubscribe header value. */
  listUnsubscribe: string | null;
  /** Untrusted RFC 8058 List-Unsubscribe-Post header value. */
  listUnsubscribePost: string | null;
}

export interface MailThread {
  id: string;
  accountId: string;
  /** Composite key: `${accountId}/${id}`. */
  key: string;
  subject: string;
  /** Messages ordered oldest first. */
  messages: MailMessage[];
  isUnread: boolean;
  isBulk: boolean;
  isStarred: boolean;
  isImportant: boolean;
  /** True when last message is from me. */
  isReplied: boolean;
  hasAttachments: boolean;
  /** ISO-8601 UTC timestamp of most recent message. */
  lastDate: string;
  webUrl: string | null;
}

export type BriefKind = 'needsYou' | 'fyi';

export type TaskPriority = 'critical' | 'high' | 'medium' | 'low';

export interface BriefDeadline {
  /** Civil date YYYY-MM-DD. */
  date: string;
  /** Optional 24-hour HH:mm time. */
  time: string | null;
  /** Verbatim quote from the thread text naming this date. */
  quote: string;
}

export interface BriefEvent {
  title: string;
  /** Civil date YYYY-MM-DD. */
  date: string;
  /** Optional 24-hour HH:mm start time. */
  time: string | null;
  /** Optional 24-hour HH:mm end time. */
  endTime: string | null;
  place: string | null;
  quote: string;
  source: string | null;
}

export interface BriefTaskSuggestion {
  title: string;
  project: string | null;
  priority: TaskPriority;
}

export interface Brief {
  threadKey: string;
  messageId: string;
  kind: BriefKind;
  ask: string;
  want: string;
  deadline: BriefDeadline | null;
  /** 0..3 short direction labels only — never reply prose (CONTRACT.md). */
  directions: string[];
  task: BriefTaskSuggestion;
  event: BriefEvent | null;
  generatedAt: string;
}

export interface TaskLink {
  threadKey: string;
  taskId: number;
  title: string;
  project: string | null;
  dueDate: string | null;
  done: boolean;
  createdAt: string;
  changeId: string | null;
}

export interface CreatedEventRef {
  id: string;
  calendarId: string;
  accountEmail: string;
  webUrl: string | null;
}

export interface EventLink {
  threadKey: string;
  created: CreatedEventRef;
  event: BriefEvent;
  createdAt: string;
}

export interface Snooze {
  threadKey: string;
  until: string;
  snoozedAt: string;
  woke: boolean;
}

export interface FollowUp {
  threadKey: string;
  due: string;
  since: string;
}

export type SenderRule = 'show' | 'fold';

export interface InboxRow {
  /** Equal to thread.key (`${accountId}/${threadId}`). */
  id: string;
  thread: MailThread;
  account: MailAccount;
  senderRule: SenderRule | null;
  brief: Brief | null;
  link: TaskLink | null;
  event: EventLink | null;
  snooze: Snooze | null;
  followUp: FollowUp | null;
  /** Incoming messageId marked as handled locally, if any. */
  handled: string | null;
  isHandled: boolean;
}

// MARK: - Compose, Predraft, ParkedDraft & Scheduled Sends

export type ComposeFileSource =
  | { kind: 'local'; path: string }
  | { kind: 'forwarded'; threadKey: string; attachment: MailAttachment };

export interface ComposeFile {
  id: string;
  name: string;
  size: number;
  source: ComposeFileSource;
}

/** AI reply written ahead while reading (never sent automatically). */
export interface Predraft {
  text: string;
  /** The direction sentence the draft was generated from. */
  line: string;
  chip: string | null;
  /** The newest incoming message ID it answers. */
  messageId: string;
  /** Calendar availability/clash observation when written, if any. */
  calendar: string | null;
}

/** A user-edited reply kept locally when closing the reply pane. */
export interface ParkedDraft {
  text: string;
  replyAll: boolean;
  files: ComposeFile[];
  /** Newest incoming message ID at draft time (for newer-message guard). */
  answering: string | null;
  /** True when an earlier send attempt ended with unknown outcome. */
  maySent: boolean;
}

export interface ComposeNewEmailDraft {
  accountId: string;
  to: string;
  cc: string;
  bcc: string;
  showsCc: boolean;
  showsBcc: boolean;
  subject: string;
  body: string;
  line: string;
  files: ComposeFile[];
}

export interface SavedDrafts {
  replies: Record<string, ParkedDraft>;
  newEmail: ComposeNewEmailDraft | null;
}

export type ScheduledState = 'waiting' | 'sending' | 'failed';

/** User-scheduled email (`ScheduledEmail` in ScheduledSends.swift). */
export interface ScheduledSend {
  id: string;
  sendAt: string;
  setAt: string;
  accountId: string;
  /** Null for a new email, non-null for a reply on an existing thread. */
  threadKey: string | null;
  replyAll: boolean;
  answering: string | null;
  to: string[];
  cc: string[];
  bcc: string[];
  subject: string;
  body: string;
  files: ComposeFile[];
  /** Display recipient label. */
  name: string;
  state: ScheduledState;
  reason: string | null;
  /** True if interrupted or uncertain outcome — NEVER auto-retry. */
  maySent: boolean;
  /** True if stopped because someone replied first. */
  newer: boolean;
}

export type ScheduledEmail = ScheduledSend;

export interface SanitizedMessageHtml {
  isDesigned: boolean;
  hasWebPictures: boolean;
  hidesQuotes: boolean;
  sanitizedHtml: string;
  trackersBlocked?: number;
  blockedImageCount?: number;
}

export type InviteAnswer = 'accepted' | 'tentative' | 'declined';

export interface InvitationAttendee {
  name: string | null;
  email: string;
  displayName: string;
  answer: EventResponseStatus | null;
}

export interface Invitation {
  kind: 'request' | 'cancelled';
  uid: string;
  title: string;
  start: string | null;
  end: string | null;
  isAllDay: boolean;
  location: string | null;
  organizer: MailAddress | null;
  attendees: InvitationAttendee[];
  repeats: boolean;
  isCancelled: boolean;
  isUpdate: boolean;
  myAnswer: EventResponseStatus | null;
}

export interface ThreadDetailResponse {
  row: InboxRow;
  messagesHtml: Record<string, SanitizedMessageHtml>;
  invite: Invitation | null;
}

export interface ReplySnippet {
  id: string;
  name: string;
  shortcut: string;
  body: string;
}

// MARK: - Accounts Models

export type ImapSecurity = 'tls' | 'starttls';

export interface ImapEndpoint {
  host: string;
  port: number;
  security: ImapSecurity;
  username: string;
}

export interface ImapServerConfig {
  imap: ImapEndpoint;
  smtp: ImapEndpoint;
}

export interface ListedAccount {
  account: MailAccount;
  hidden: boolean;
  signature: string | null;
  error: string | null;
  imapConfig: ImapServerConfig | null;
}

export interface GmailReadiness {
  gogInstalled: boolean;
  credentialsConfigured: boolean;
  message: string | null;
}

export interface OutlookClientConfig {
  clientId: string | null;
  tenant: string;
}

export interface AccountsListResponse {
  accounts: ListedAccount[];
  gmailReadiness: GmailReadiness;
  outlookConfig: OutlookClientConfig;
}

export interface OutlookDeviceStartResult {
  sessionId: string;
  userCode: string;
  verificationUrl: string;
  message: string;
  expiresAt: string;
  intervalSeconds: number;
}

export type OutlookDevicePollStatus =
  | 'pending'
  | 'slowDown'
  | 'completed'
  | 'expired'
  | 'declined'
  | 'cancelled'
  | 'failed';

export interface OutlookDevicePollResult {
  status: OutlookDevicePollStatus;
  intervalSeconds: number;
  account: MailAccount | null;
  error: string | null;
}

export interface ImapTestResult {
  ok: boolean;
  resolvedImap: ImapEndpoint;
  resolvedSmtp: ImapEndpoint;
  needsConfirm: boolean;
  imapOk: boolean;
  smtpOk: boolean;
  archiveFolder: string | null;
  message: string;
}

// MARK: - Calendar Models (WoozyMailCalendar/CalendarModels.swift)

export interface CalendarItem {
  id: string;
  accountEmail: string;
  title: string;
  colorHex: string;
  canEdit: boolean;
  isPrimary: boolean;
  isSelected: boolean;
}

export type CalendarInfo = CalendarItem;

export interface CalendarAccount {
  email: string;
  label: string;
  colorIndex: number;
  calendars: CalendarItem[];
}

export type CalendarRepeatRule =
  | 'daily'
  | 'weekdays'
  | 'weekly'
  | 'fortnightly'
  | 'monthly'
  | 'yearly';

export type CalendarReminder = 'tenMinutes' | 'thirtyMinutes' | 'hour' | 'day';

export type SeriesScope = 'single' | 'future' | 'all';

export type EventResponseStatus = 'accepted' | 'declined' | 'tentative' | 'needsAction';

export interface CalendarEvent {
  /** Composite ID: `${calendarId}/${eventId}`. */
  id: string;
  eventId: string;
  calendarId: string;
  accountEmail: string;
  title: string;
  /** ISO-8601 UTC string. */
  start: string;
  /** ISO-8601 UTC string. */
  end: string;
  isAllDay: boolean;
  location: string | null;
  notes: string | null;
  webUrl: string | null;
  isRecurring: boolean;
  originalStart: string | null;
  isFree: boolean;
  guestCount: number;
  myResponse: EventResponseStatus | null;
  meetingUrl: string | null;
  alertMinutes: number | null;
  iCalUid: string | null;
  recurringEventId: string | null;
  /** True only when calendar.canEdit && guestCount === 0 (never blasts guest emails). */
  canChange: boolean;
}

export interface EventDraft {
  title: string;
  start: string;
  end: string;
  isAllDay: boolean;
  location: string;
  notes: string;
  repeatRule: CalendarRepeatRule | null;
  reminder: CalendarReminder | null;
  withMeet: boolean;
  showAsFree: boolean;
}

export interface CalendarSet {
  id: string;
  name: string;
  shownIds: string[];
}

export type FreeTimesRange =
  | 'nextThreeWorkdays'
  | 'todayAndTomorrow'
  | 'thisWeek'
  | 'nextWeek';

export interface FreeSlot {
  start: string;
  end: string;
  /** Civil YYYY-MM-DD day. */
  day: string;
}

export interface FreeTimesResult {
  outcome: 'ready' | 'notLoaded' | 'noneOpen';
  slots: FreeSlot[];
  formattedText: string | null;
  secondTimeZone: string | null;
}

// MARK: - Tasks & Projects Models (WoozyTodoCore & WoozyMailCore/Projects.swift)

export type StepStatus = 'todo' | 'in_progress' | 'done' | 'skipped';

export type StepStanding = 'done' | 'doingNow' | 'canStart' | 'waiting';

export type ProjectStatus = 'active' | 'on_hold' | 'done' | 'archived';

export interface TodoTask {
  id: number;
  title: string;
  status: StepStatus;
  priority: TaskPriority;
  dueDate: string | null;
  dueTime: string | null;
  minutesLate: number | null;
  project: string | null;
  projectId: number | null;
  inProgress: boolean;
  section: string | null;
  estimatedMinutes: number | null;
  recurring: string | null;
  description: string | null;
  originSender: string | null;
  originUrl: string | null;
  stickyNote: string | null;
}

export type TodoItem = TodoTask;

export interface Project {
  id: number;
  name: string;
  icon: string | null;
  color: string | null;
  status: ProjectStatus;
  goal?: string | null;
  openCount: number;
  doneCount: number;
  nowTitle: string | null;
  canStartCount: number;
}

export type ProjectSummary = Project;

export interface ProjectStep {
  id: number;
  title: string;
  status: StepStatus;
  priority: TaskPriority;
  dueDate: string | null;
  dueTime: string | null;
  sortOrder: number;
  /** Prerequisite step IDs. */
  after: number[];
  isIdea: boolean;
  /** Null for a loose task not in a project. */
  projectId: number | null;
}

export interface ExternalStep {
  id: number;
  title: string;
  status: StepStatus;
  projectName: string | null;
}

export interface ProjectDetail {
  project: Project;
  steps: ProjectStep[];
  external: ExternalStep[];
}

export interface StickyNote {
  scope: 'daily' | 'task';
  date: string | null;
  taskId: number | null;
  content: string;
  /** Opaque base snapshot echoed on tasks.sticky.save for 3-way merge. */
  base: string;
  updatedAt: string;
}

// MARK: - Flow Layout Models (FlowLayout.swift & FlowGeometry.swift)

export type FlowAxis = 'horizontal' | 'vertical';

export interface FlowPoint {
  x: number;
  y: number;
}

export interface FlowRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export type FlowCardKind = 'step' | 'stage' | 'outside';

export interface FlowOutside {
  id: number;
  title: string;
  projectName: string | null;
  done: boolean;
}

export interface FlowCard {
  /** "step-12", "stage-4-7-9", or "outside-52". */
  id: string;
  kind: FlowCardKind;
  column: number;
  stepIds: number[];
  label: string | null;
  standing: StepStanding;
  hasInput: boolean;
  hasOutput: boolean;
  inputDone: boolean;
  isDone: boolean;
  outside: FlowOutside | null;
}

export interface FlowColumn {
  index: number;
  cards: FlowCard[];
}

export interface FlowNode {
  stepId: number;
  cardId: string;
  column: number;
  row: number;
  standing: StepStanding;
  isGoal: boolean;
  waitingOnNames: string[];
  waitingText: string | null;
  isExternal: boolean;
}

export interface FlowLink {
  id?: string;
  fromCardId?: string;
  toCardId?: string;
  fromStepId: number;
  toStepId: number;
  done?: boolean;
  isGhost?: boolean;
  isImplied: boolean;
  isIgnored: boolean;
  passThroughColumns: number[];
}

export interface FlowNodeFrame {
  cardId: string;
  x: number;
  y: number;
  width: number;
  height: number;
  inPort: FlowPoint;
  outPort: FlowPoint;
}

export interface FlowWire {
  id: string;
  from: string;
  to: string;
  done: boolean;
  isGhost: boolean;
  points: FlowPoint[];
  /** Gap index -> bus index for shared channel routing. */
  buses?: Record<number, number>;
  /** Ready-to-render SVG path with 8px rounded orthogonal elbows. */
  svgPath?: string;
}

export interface FlowGeometryData {
  width: number;
  height: number;
  cardWidth: number;
  cardRects: Record<string, FlowRect>;
  frames: Record<string, FlowNodeFrame>;
  linkPaths: FlowWire[];
  passes: Record<string, Record<number, number>>;
  levelStart: number[];
  levelEnd: number[];
}

export interface FlowLayoutResult {
  projectId: number;
  axis: FlowAxis;
  goalId: number | null;
  columns: FlowColumn[];
  cards: FlowCard[];
  nodes: FlowNode[];
  links: FlowLink[];
  outsideStubs: ExternalStep[];
  readingOrder: number[];
  whereItsAt: string;
  doneCount: number;
  canStartCount: number;
  geometry: FlowGeometryData | null;
}

export type StepMoveRefusal =
  | 'notOpen'
  | 'itself'
  | 'loop'
  | 'unchanged'
  | 'notOnTree';

export interface StepLinkPair {
  fromStepId: number;
  toStepId: number;
}

// MARK: - Voice Profile, Preferences, Theme & Status

export interface VoiceProfile {
  name: string;
  fullName: string;
  casualSignOff: string;
  formalSignOff: string;
  style: string;
  likeness: string;
}

export type ThemeId =
  | 'classic'
  | 'bento'
  | 'graphite'
  | 'amber-glass'
  | 'noir'
  | 'editorial'
  | 'riso'
  | 'terminal'
  | 'neubrutal'
  | 'matcha'
  | 'nordic'
  | 'sakura'
  | 'dusk'
  | 'parchment'
  | 'midnight'
  | 'blueprint'
  | 'atelier'
  | 'synthwave'
  | 'swiss'
  | 'amber-crt';

export interface ThemeColourOverride {
  background?: string;
  panels?: string;
  text?: string;
  accent?: string;
}

export interface AppearanceSettings {
  theme: ThemeId;
  accent: string | null;
  themeColours: Record<string, ThemeColourOverride>;
}

export interface UiPersistenceSettings {
  homeShown: boolean;
  homeWallpaper: boolean;
  calendarHidden: string[];
  treeDirections: Record<string, FlowAxis>;
}

/** All 55 typed preferences from audit-bridge-protocol.md §5.7.1. */
export interface Preferences {
  // General (16)
  opensOn: 'home' | 'mail' | 'calendar' | 'tasks' | 'lastUsed';
  dockBadge: 'needsYou' | 'allUnread' | 'off';
  clock: 'twelveHour' | 'twentyFourHour';
  checksForUpdates: boolean;
  showsCalendar: boolean;
  showsTasks: boolean;
  railProjects: boolean;
  notifications: 'needsYou' | 'allUnread' | 'off';
  quietHours: boolean;
  quietFrom: number;
  quietTo: number;
  eventAlerts: boolean;
  eventAlertMinutes: 5 | 10 | 15 | 30;
  allDayMorning: boolean;
  allDayHour: number;
  taskReminders: boolean;

  // Mail (16)
  undoSendSeconds: 0 | 5 | 8 | 15 | 30;
  undoSeconds: 5 | 7 | 10 | 15;
  afterArchive: 'nextEmail' | 'backToList' | 'automatic';
  marksReadOnOpen: boolean;
  replyDefault: 'replyAll' | 'reply';
  remoteImages: 'load' | 'block';
  blockTrackers: boolean;
  plainTextFirst: boolean;
  refreshSeconds: 30 | 60 | 300 | 900;
  openingFilter: 'lastUsed' | 'all' | 'unread' | 'important';
  receiptsStartOpen: 'lastUsed' | 'folded' | 'open';
  snoozeMorningHour: number;
  snoozeWeekendHour: number;
  snoozeLaterHours: 1 | 2 | 3 | 4 | 6;
  todayBesideMail: boolean;
  secondLine: boolean;

  // Accounts (1)
  newMailFrom: string;

  // Writing (2)
  draftsAhead: boolean;
  draftWriter: 'claudeWhenAvailable' | 'onDeviceOnly';

  // Calendar (8)
  weekStart: 'monday' | 'sunday' | 'saturday';
  calendarOpensOn: 'lastUsed' | 'day' | 'week' | 'month';
  eventLength: 'lastUsed' | '30' | '60' | '90' | '120';
  newEventHour: number;
  dayStartsHour: number;
  showsWeekends: boolean;
  newEventCalendar: string;
  secondTimeZone: string;

  // Tasks (3)
  tasksOpenOn: 'tree' | 'table' | 'board' | 'lastUsed';
  treeDirection: 'lastUsed' | 'horizontal' | 'vertical';
  tableSort: TableSortField;

  // Appearance (9)
  appearance: 'system' | 'light' | 'dark';
  font: 'theme' | 'system' | 'rounded' | 'serif' | 'mono';
  textSize: 'small' | 'standard' | 'large' | 'larger';
  corners: 'theme' | 'square' | 'soft' | 'round';
  surface: 'theme' | 'solid' | 'glass' | 'ruled';
  selection: 'theme' | 'wash' | 'bar' | 'inverted';
  depth: 'theme' | 'flat' | 'soft' | 'elevated';
  dividers: 'theme' | 'shown' | 'hidden';
  increaseContrast: boolean;
}

export const DEFAULT_PREFERENCES: Preferences = {
  // General
  opensOn: 'home',
  dockBadge: 'needsYou',
  clock: 'twelveHour',
  checksForUpdates: true,
  showsCalendar: true,
  showsTasks: true,
  railProjects: true,
  notifications: 'needsYou',
  quietHours: false,
  quietFrom: 22,
  quietTo: 7,
  eventAlerts: true,
  eventAlertMinutes: 10,
  allDayMorning: false,
  allDayHour: 8,
  taskReminders: true,
  // Mail
  undoSendSeconds: 8,
  undoSeconds: 7,
  afterArchive: 'automatic',
  marksReadOnOpen: true,
  replyDefault: 'replyAll',
  remoteImages: 'block',
  blockTrackers: true,
  plainTextFirst: false,
  refreshSeconds: 30,
  openingFilter: 'lastUsed',
  receiptsStartOpen: 'lastUsed',
  snoozeMorningHour: 8,
  snoozeWeekendHour: 9,
  snoozeLaterHours: 3,
  todayBesideMail: true,
  secondLine: true,
  // Accounts
  newMailFrom: 'lastUsed',
  // Writing
  draftsAhead: false,
  draftWriter: 'claudeWhenAvailable',
  // Calendar
  weekStart: 'monday',
  calendarOpensOn: 'lastUsed',
  eventLength: 'lastUsed',
  newEventHour: 9,
  dayStartsHour: 7,
  showsWeekends: true,
  newEventCalendar: 'lastUsed',
  secondTimeZone: 'off',
  // Tasks
  tasksOpenOn: 'tree',
  treeDirection: 'lastUsed',
  tableSort: 'treeOrder',
  // Appearance
  appearance: 'system',
  font: 'theme',
  textSize: 'standard',
  corners: 'theme',
  surface: 'theme',
  selection: 'theme',
  depth: 'theme',
  dividers: 'theme',
  increaseContrast: false,
};

export interface SettingsBundle {
  preferences: Preferences;
  appearance: AppearanceSettings;
  ui: UiPersistenceSettings;
}

export type EngineStatus =
  | { state: 'ready' }
  | { state: 'signedOut'; fix: string }
  | { state: 'missing' }
  | { state: 'failing'; message: string };

export interface SyncStatus {
  mode: 'demo' | 'live' | 'fallback';
  ready: boolean;
  isOffline: boolean;
  syncing?: boolean;
  engine: EngineStatus;
  lastMailSync: string | null;
  accountCount: number;
  accountErrors: Record<string, string>;
  calendar: {
    available: boolean;
    syncing: boolean;
    error: string | null;
  };
  tasks: {
    backend: 'demo' | 'woozyctl' | 'sqlite' | 'fallback';
    available: boolean;
    error: string | null;
  };
  scheduled: {
    waitingCount: number;
    failedCount: number;
    clockArmed: boolean;
  };
}

// MARK: - Toasts (AppModel.swift:102-127)

export type ToastTone = 'done' | 'failed' | 'note';

export interface ToastItem {
  id: number;
  text: string;
  tone: ToastTone;
  /** Primary action button label, e.g. "Undo". */
  action?: string;
  /** Secondary action button label before primary, e.g. "Change". */
  extra?: string;
  /** Display duration in milliseconds. */
  durationMs: number;
  /** Epoch timestamp (ms) when created, for countdown ring progress. */
  createdAt: number;
  /** True for an Undo-send hold toast with an animated countdown ring. */
  countdown?: boolean;
  /** True when primary button offers a new action ("Remind me") rather than Undo: Ctrl+Z leaves it alone. */
  offer?: boolean;
}

// MARK: - Snapshots & Home Content

export interface MailSnapshot {
  seq: number;
  rows: InboxRow[];
  snoozed: InboxRow[];
  archived: InboxRow[] | null;
  accounts: MailAccount[];
  contacts: MailAddress[] | null;
  engine: EngineStatus;
  lastSync: string | null;
  readUpTo: string | null;
  accountErrors: Record<string, string>;
  olderNotFetched: number;
  followUps: Record<string, FollowUp>;
}

export interface CalendarSnapshot {
  seq: number;
  available: boolean;
  syncing: boolean;
  error: string | null;
  loadedFrom: string;
  loadedTo: string;
  calendars: CalendarItem[];
  hiddenCalendarIds: string[];
  events: CalendarEvent[];
}

export interface TasksSnapshot {
  seq: number;
  backend: 'demo' | 'woozyctl' | 'sqlite';
  available: boolean;
  today: TodoTask[];
  all: TodoTask[];
  projects: Project[];
  lastUndoChangeId: string | null;
  error: string | null;
}

export interface ProjectsSnapshot {
  seq: number;
  status: 'loading' | 'ready' | 'unavailable' | 'error';
  error: string | null;
  projects: Project[];
  details: Record<string, ProjectDetail>;
  loose: ProjectStep[];
  labels: Record<string, string>;
  directions: Record<string, FlowAxis>;
  defaultDirection: FlowAxis;
  canPlan: boolean;
}

export interface HomeSnapshot {
  month: string;
  day: string;
  dateLine: string;
  sentence: string;
  needCount: number;
  cards: InboxRow[];
  more: number;
  reading: InboxRow[];
  events: CalendarEvent[];
  projects: Project[];
  todos: TodoTask[];
}

export interface SystemHelloResult {
  bridgeVersion: string;
  protocolVersion: string;
  mode: 'demo' | 'live';
  demoScenario: string | null;
  platform: 'windows' | 'macos' | 'linux';
  homeDir: string;
  todoBackend: 'demo' | 'woozyctl' | 'sqlite';
  timeZone: string;
  capabilities: {
    localAi: boolean;
    claudeCli: boolean;
    gmailGog: boolean;
    outlookGraph: boolean;
    imapSmtp: boolean;
    progressiveSearch: boolean;
  };
  seq: number;
}

export interface SystemPingResult {
  pong: boolean;
  nonce: string | null;
  uptimeSeconds: number;
  serverTime: string;
}

export interface MailBanner {
  id: string;
  title: string;
  subtitle: string;
  threadKeys: string[];
}

// MARK: - Push Notifications & Error Codes (Protocol.swift)

export const RPC_ERROR_CODE = {
  PARSE_ERROR: -32700,
  INVALID_REQUEST: -32600,
  METHOD_NOT_FOUND: -32601,
  INVALID_PARAMS: -32602,
  INTERNAL_ERROR: -32603,
  REQUEST_CANCELLED: -32800,
  NOT_FOUND: -32001,
  OFFLINE: -32002,
  STORE_UNAVAILABLE: -32003,
  ENGINE_UNAVAILABLE: -32004,
  SEND_NOT_SENT: -32010,
  SEND_UNKNOWN_MAY_HAVE_SENT: -32011,
  SEND_NEWER_MESSAGE: -32012,
  MISSING_ATTACHMENT_CHECK: -32013,
  ATTACHMENT_TOO_LARGE: -32014,
  ACCOUNT_BUSY_SENDING: -32015,
  OAUTH_REQUIRED: -32016,
  GUESSED_SERVERS_UNCONFIRMED: -32017,
  CANNOT_EDIT_GUEST_EVENT: -32018,
  STEP_MOVE_REFUSED: -32019,
  UNDO_CONFLICT: -32020,
  STICKY_CONFLICT: -32021,
  SAFETY_VIOLATION: -32022,
} as const;

export type RPCErrorCodeValue = (typeof RPC_ERROR_CODE)[keyof typeof RPC_ERROR_CODE];

export interface RPCErrorPayload {
  code: number;
  message: string;
  data?: Record<string, unknown> & { errorType?: string };
}

export class BridgeRpcError extends Error {
  readonly code: number;
  readonly errorType: string;
  readonly data: Record<string, unknown>;

  constructor(code: number, message: string, data: Record<string, unknown> = {}) {
    super(message);
    this.name = 'BridgeRpcError';
    this.code = code;
    this.errorType =
      typeof data.errorType === 'string' ? data.errorType : 'INTERNAL_ERROR';
    this.data = data;
  }
}

export interface MailUpdatedEvent {
  seq: number;
  timestamp: string;
  reason:
    | 'sync'
    | 'brief'
    | 'mutation'
    | 'snoozeWake'
    | 'followUpDue'
    | 'scheduled'
    | 'accounts'
    | 'handled';
  snapshot: MailSnapshot;
  scheduledCount?: { waiting: number; failed: number };
  banners?: MailBanner[];
}

export interface CalendarUpdatedEvent {
  seq: number;
  timestamp: string;
  reason: 'refresh' | 'mutation' | 'invite' | 'accounts';
  snapshot: CalendarSnapshot;
}

export interface TasksUpdatedEvent {
  seq: number;
  timestamp: string;
  reason: 'mutation' | 'externalDbChange' | 'projectChange';
  tasks: TasksSnapshot;
  projects: ProjectsSnapshot;
}

export interface StatusChangedEvent {
  seq: number;
  timestamp: string;
  status: SyncStatus;
}

export interface MailSearchBatchEvent {
  seq: number;
  searchId: string;
  batchIndex: number;
  rows: InboxRow[];
  done: boolean;
}

export interface GmailProgressEvent {
  seq: number;
  email: string;
  stage: 'openingBrowser' | 'signInPage';
  url: string | null;
}

export interface StickyUpdatedEvent {
  seq: number;
  timestamp: string;
  scope: 'daily' | 'task';
  date: string | null;
  taskId: number | null;
  content?: string;
}

export interface SettingsUpdatedEvent {
  seq: number;
  timestamp: string;
  bundle: SettingsBundle;
}

export interface BridgeEventMap {
  'mail.updated': MailUpdatedEvent;
  'calendar.updated': CalendarUpdatedEvent;
  'tasks.updated': TasksUpdatedEvent;
  'tasks.stickyUpdated': StickyUpdatedEvent;
  'settings.updated': SettingsUpdatedEvent;
  'status.changed': StatusChangedEvent;
  'mail.searchBatch': MailSearchBatchEvent;
  'accounts.gmailProgress': GmailProgressEvent;
  'bridge.status': BridgeStatusInfo;
}

export type BridgeEventName = keyof BridgeEventMap;

export interface BridgeNotification<K extends BridgeEventName = BridgeEventName> {
  method: K;
  params: BridgeEventMap[K];
}

// MARK: - Electron Preload Bridge Global (`window.woozy`)

export interface WoozyPreloadApi {
  readonly isElectron?: boolean;
  readonly platformName?: string;
  rpc: <TResult = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ) => Promise<TResult>;
  rpcEnvelope?: <TResult = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ) => Promise<RpcIpcEnvelope<TResult>>;
  cancelRequest?: (requestId: string | number) => Promise<void> | void;
  onNotification?: (
    listener: (notification: WoozyBridgeEvent) => void
  ) => () => void;
  onEvent?: (
    listener: (notification: WoozyBridgeEvent) => void
  ) => () => void;
  onAppCommand?: (
    listener: (command: WoozyAppCommand) => void
  ) => () => void;
  platform?: WoozyPlatformAPI | string;
  windowControls?: WoozyWindowControlsAPI;
  todoBar?: WoozyTodoBarAPI;
  openExternal?: (url: string) => Promise<void>;
  revealInExplorer?: (localPath: string) => Promise<void>;
  windowControl?: (action: 'minimize' | 'maximize' | 'close') => Promise<void> | void;
}

declare global {
  interface Window {
    woozy?: WoozyPreloadApi;
  }
}
