// Complete TypeScript domain models, JSON-RPC 2.0 wire contracts, and Electron preload API matching WoozyMailCore, WoozyTodoCore, and WoozyMailBridge 1:1.
import type {
  BridgeStatusInfo,
  MailtoPayload,
  RpcCallOptions,
  RpcIpcEnvelope,
  UpdateChannel,
  UpdateCheckResult,
  UpdateCheckStatus,
  UpdateReleaseInfo,
  UpdaterCheckOptions,
  WindowPrintOptions,
  WoozyAppCommand,
  WoozyBridgeEvent,
  WoozyPlatformAPI,
  WoozyTodoBarAPI,
  WoozyUpdaterAPI,
  WoozyWindowControlsAPI,
} from '../../electron/ipcTypes';

export type {
  BridgeStatusInfo,
  MailtoPayload,
  RpcCallOptions,
  RpcIpcEnvelope,
  UpdateChannel,
  UpdateCheckResult,
  UpdateCheckStatus,
  UpdateReleaseInfo,
  UpdaterCheckOptions,
  WindowPrintOptions,
  WoozyUpdaterAPI,
};

// MARK: - Navigation & Layout Primitives

export type AppPlace = 'home' | 'mail' | 'calendar' | 'tasks';

export type MailFilter =
  | 'all'
  | 'left'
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

/** UI Settings tab union including the dedicated Windows AI Connections tab (wire resetTab uses 8-tab SettingsTab). */
export type AppSettingsTab = SettingsTab | 'ai';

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
  /** User-managed label IDs applied to this thread (system labels excluded). */
  labelIds?: string[];
}

export type MailLabelKind = 'user' | 'system';

/** One user-managed email label scoped to a single mail account (`MailLabel.swift`). */
export interface MailLabel {
  id: string;
  accountId: string;
  /** Globally unique composite key: `${accountId}/${id}`. */
  key: string;
  name: string;
  colorHex: string | null;
  kind: MailLabelKind;
  isLocalOnly: boolean;
  /** Opt-in flag allowing AI scanners (e.g. Jev) to auto-apply at high confidence (>= 0.85). Defaults to false. */
  autoApply?: boolean;
  /** Optional natural-language rule guiding AI label matching (normalized, max 240 chars). */
  aiRule?: string | null;
}

/** Calibrated AI label suggestion attached to a thread brief (`SuggestedLabel` in MailLabel.swift). */
export interface SuggestedLabel {
  labelId: string;
  /** Confidence/probability in 0..1. */
  confidence: number;
  /** True when the label was auto-applied at high confidence. */
  autoApplied: boolean;
}

/** Curated cross-theme swatch matching Gmail's color table and Outlook presets. */
export interface MailLabelSwatch {
  name: string;
  hex: string;
  gmailTextHex: string;
  outlookPreset: string;
}

export interface MailLabelsListResponse {
  labels: MailLabel[];
  counts: Record<string, number>;
  unreadCounts?: Record<string, number>;
}

export interface MailLabelsApplyResponse {
  threadKey: string;
  labelIds: string[];
}

export interface MailLabelsThreadsResponse {
  labelKey: string;
  rows: InboxRow[];
}

export type BriefKind = 'needsYou' | 'fyi';

export type BriefLabel =
  | 'action'
  | 'finance'
  | 'meeting'
  | 'travel'
  | 'shipping'
  | 'updates'
  | 'personal'
  | 'promo';

export type BriefImportance = 'high' | 'normal' | 'low';

export type AutoSortGroup = 'noReply' | 'needsYou' | 'fyi' | 'bulk' | 'unread';

export interface BuiltInAutoSortLabel {
  id: BriefLabel;
  displayName: string;
  symbolName: string;
}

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
  /** v0.14.2 Smart Auto-Sort category label. */
  label?: BriefLabel | null;
  labelDisplayName?: string | null;
  labelSymbol?: string | null;
  importance?: BriefImportance | null;
  noiseConfidence?: number | null;
  needsReplyConfidence?: number | null;
  /** User-label suggestions computed by Jev or LLM scanners (never system/forbidden labels). */
  suggestedLabels?: SuggestedLabel[];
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
  /** v0.14.2/3 Smart Auto-Sort classification & promo auto-fold metadata. */
  autoSortGroup?: AutoSortGroup;
  promoAutoFolded?: boolean;
  smartLabel?: BriefLabel | null;
  importance?: BriefImportance | null;
}

/** An email started in the mailbox itself (Gmail, Outlook) and never sent. Its text is not read. */
export interface UnsentDraft {
  id: string;
  accountId: string;
  /** Names or addresses it is to. Empty when none was filled in. */
  to: string[];
  subject: string;
  savedAt: string;
  webUrl: string | null;
  /** This saving of it: "Not needed" covers it until it is worked on again. */
  version: string;
}

/** "Anything left?": what is still open, and exactly what the last look could and couldn't read. */
export interface LooseEndsResponse {
  owed: InboxRow[];
  silent: InboxRow[];
  drafts: UnsentDraft[];
  /** Account ids that were read. */
  checked: string[];
  /** Account id to why it could not be read whole. */
  problems: Record<string, string>;
  /** Accounts with more mail in those days than one look reads. */
  cutShort: string[];
  /** Accounts whose own drafts can't be listed. */
  draftsUnread: string[];
  /** Null until a look has come back. */
  lookedAt: string | null;
  days: number;
  limit: number;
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

export type WritingTonePreset =
  | 'warm-concise'
  | 'direct-crisp'
  | 'friendly-detailed'
  | 'formal-polished'
  | 'custom'
  | (string & {});

export interface WritingToneStarter {
  id: string;
  title: string;
  icon: string;
  styleText: string;
  sampleCasual: string;
  sampleFormal: string;
}

export interface WritingTonesResult {
  tones: WritingToneStarter[];
  activePreset: WritingTonePreset;
  currentStyle: string;
  casualSignOff: string;
  formalSignOff: string;
}

export type DraftWriterChoice =
  | 'claudeWhenAvailable'
  | 'codexWhenAvailable'
  | 'geminiWhenAvailable'
  | 'onDeviceOnly';

export interface WriterOverride {
  kind: 'automatic' | 'connection' | 'subscription';
  connectionId?: string;
  provider?: 'claude' | 'codex' | 'gemini' | 'onDeviceOnly';
  model?: string;
}

export interface MailDraftParams {
  threadKey: string;
  direction: string;
  facts?: string[];
  tone?: string;
  writerOverride?: WriterOverride;
  includeCrossThreadContext?: boolean;
  includeVoiceSamples?: boolean;
  voiceSampleCount?: number;
}

export interface MailDraftResult {
  threadKey: string;
  draft: string;
  answering: string | null;
  writerUsed?: string;
  modelUsed?: string | null;
  toneApplied?: string;
  crossThreadCount?: number;
  voiceSamplesUsed?: number;
}

export interface MailBriefSingleResult {
  threadKey: string;
  brief: Brief | null;
  autoSortGroup: AutoSortGroup;
  promoAutoFolded: boolean;
  smartLabel: BriefLabel | null;
  importance: BriefImportance | null;
}

export interface MailBriefAllResult {
  rebriefed: true;
  count: number;
}

export interface WritingRewriteParams {
  text?: string;
  draft?: string;
  instruction?: string;
  tone?: string;
  threadKey?: string;
  writerOverride?: WriterOverride;
}

export interface WritingRewriteResult {
  text: string;
  draft: string;
  originalText: string;
  toneApplied: string | null;
  instruction: string;
  writerUsed: string;
  modelUsed: string | null;
}

// MARK: - Accounts & Native Google OAuth Models

export type AccountAuthMode = 'oauth' | 'gog' | 'outlook' | 'imap';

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
  authMode?: AccountAuthMode;
  needsReauth?: boolean;
  signature: string | null;
  error: string | null;
  imapConfig: ImapServerConfig | null;
}

export interface GmailReadiness {
  gogInstalled: boolean;
  credentialsConfigured: boolean;
  nativeOAuthConfigured?: boolean;
  nativeEmails?: string[];
  needsClientConfig?: boolean;
  message: string | null;
}

export type GmailOAuthStatus =
  | 'idle'
  | 'pending'
  | 'waitingBrowser'
  | 'exchangingToken'
  | 'completed'
  | 'declined'
  | 'cancelled'
  | 'timedOut'
  | 'needsClientConfig'
  | 'failed';

export interface GmailOAuthStartResult {
  sessionId: string | null;
  status: GmailOAuthStatus;
  authUrl: string | null;
  clientConfigured: boolean;
  error: string | null;
}

export interface GmailOAuthStatusResult {
  sessionId: string | null;
  status: GmailOAuthStatus;
  authUrl: string | null;
  email: string | null;
  account: MailAccount | null;
  error: string | null;
  clientConfigured: boolean;
  nativeEmails: string[];
  gogInstalled: boolean;
}

export interface GmailSignOutResult {
  signedOut: true;
  email: string;
  accountId: string;
  stillInGog: boolean;
  manualRevokeCommand: string | null;
}

export interface GmailListNativeResult {
  clientConfigured: boolean;
  signedInEmails: string[];
  accounts: MailAccount[];
}

export interface GmailImportOAuthClientResult {
  imported: boolean;
  reset?: boolean;
  clientId?: string;
  clientConfigured: boolean;
  hasUserOverride?: boolean;
}

// MARK: - Multi-Provider AI Connections, Routing, Health & Subscriptions (v0.14.3)

export type AIProviderKind =
  | 'gemini'
  | 'groq'
  | 'jev'
  | 'openAI'
  | 'anthropic'
  | 'openRouter'
  | 'ollama'
  | 'customOpenAI';

export interface AIProviderHealthState {
  state: 'healthy' | 'broken' | 'unknown';
  latencyMs: number | null;
  message: string | null;
  updatedAt: string | null;
}

export interface AIHealthAlert {
  id?: string;
  providerName: string;
  detail: string;
  fellBackToOnDevice: boolean;
  summary: string;
  timestamp: string;
}

export type AIRoleTarget =
  | { kind: 'automatic'; connectionId: null }
  | { kind: 'connection'; connectionId: string };

export interface AIModelSuggestion {
  id: string;
  label: string;
  hint: string;
}

/** Never exposes plaintext API keys — only `hasApiKey` boolean (SECURITY.md). */
export interface AIConnection {
  id: string;
  kind: AIProviderKind;
  name: string;
  tagline: string;
  costBadge: string;
  privacyBadge: string;
  symbolName: string;
  supportsWriting: boolean;
  requiresApiKey: boolean;
  isLocalLoopbackDefault: boolean;
  baseUrl: string;
  defaultBaseUrl: string;
  effectiveBaseUrl: string;
  scannerModel: string;
  writerModel: string;
  enabled: boolean;
  hasApiKey: boolean;
  googleOAuthEmail: string | null;
  isScanner: boolean;
  isWriter: boolean;
  health: AIProviderHealthState;
  suggestedModels: AIModelSuggestion[];
}

export interface AIConnectionPreset {
  id: string;
  kind: AIProviderKind | 'lmStudio';
  name: string;
  tagline: string;
  costBadge: string;
  privacyBadge: string;
  symbolName: string;
  supportsWriting: boolean;
  requiresApiKey: boolean;
  authMode: 'apiKey' | 'googleOAuth' | 'googleOAuthOrApiKey' | 'none';
  recommendedRole: 'scanner' | 'writer' | 'both';
  isLocal: boolean;
  defaultBaseUrl: string;
  defaultScannerModel: string;
  defaultWriterModel: string;
  suggestedModels: AIModelSuggestion[];
}

export type AISubscriptionProvider = 'claude' | 'codex' | 'gemini';
export type AISubscriptionStatus = 'connected' | 'signedOut' | 'notInstalled';

export interface AISubscriptionPreset {
  provider: AISubscriptionProvider;
  displayName: string;
  subscriptionLabel: string;
  modelTierSummary: string;
  cliName: string;
  signInCommand: string;
  installCommand: string;
  supportsGoogleOAuth: boolean;
}

export interface AIConnectionPresetsResult {
  presets: AIConnectionPreset[];
  subscriptions: AISubscriptionPreset[];
}

export interface AIRoutingPayload {
  scanner: AIRoleTarget;
  writer: AIRoleTarget;
  draftWriter: DraftWriterChoice;
  smartAutoSort: boolean;
  promoAutoFold: boolean;
  includeCrossThreadContext: boolean;
  sentMailVoiceMatching: boolean;
  voiceSampleCount: number;
  customAutoSortLabels: string[];
  builtInLabels: BuiltInAutoSortLabel[];
}

export interface AIConnectionsListResult {
  connections: AIConnection[];
  routing: AIRoutingPayload;
  geminiOAuth: {
    signedIn: boolean;
    email: string | null;
    clientConfigured: boolean;
  };
}

export interface AIConnectionSaveParams {
  id?: string;
  kind?: AIProviderKind | 'lmStudio' | 'lm-studio' | string;
  name?: string;
  baseUrl?: string;
  scannerModel?: string;
  writerModel?: string;
  enabled?: boolean;
  apiKey?: string;
  clearApiKey?: boolean;
}

export interface AIConnectionSaveResult {
  saved: true;
  connection: AIConnection;
  routing: AIRoutingPayload;
}

export interface AIConnectionDeleteResult {
  deleted: true;
  id: string;
  resetToDefaultSlot: boolean;
  routing: AIRoutingPayload;
}

export interface AIConnectionTestParams {
  id: string;
  kind?: string;
  baseUrl?: string;
  scannerModel?: string;
  writerModel?: string;
  apiKey?: string;
  useWriterModel?: boolean;
  recordHealth?: boolean;
  verifyWriterModel?: boolean;
}

export interface AIConnectionTestResult {
  ok: boolean;
  id: string;
  model: string;
  latencyMs: number | null;
  reply: string | null;
  error: string | null;
  health: AIProviderHealthState;
}

export interface GeminiOAuthStartResult {
  sessionId: string | null;
  status: GmailOAuthStatus;
  authUrl: string | null;
  clientConfigured: boolean;
  error: string | null;
}

export interface GeminiOAuthStatusResult {
  sessionId: string | null;
  status: GmailOAuthStatus | 'connected';
  authUrl: string | null;
  email: string | null;
  signedIn: boolean;
  clientConfigured: boolean;
  error: string | null;
}

export interface GeminiSignOutResult {
  signedOut: true;
  email: null;
}

export interface AIRoutingSetParams {
  scanner?: 'automatic' | string | AIRoleTarget | null;
  writer?: 'automatic' | string | AIRoleTarget | null;
  draftWriter?: DraftWriterChoice;
  smartAutoSort?: boolean;
  promoAutoFold?: boolean;
  includeCrossThreadContext?: boolean;
  sentMailVoiceMatching?: boolean;
  voiceSampleCount?: number;
  customAutoSortLabels?: string[];
  rebriefIfScannerChanged?: boolean;
}

export interface AIHealthGetResult {
  states: Record<string, AIProviderHealthState>;
  activeAlert: AIHealthAlert | null;
  brokenCount: number;
  engine: EngineStatus;
}

export interface AIHealthDismissResult {
  dismissed: true;
  health: AIHealthGetResult;
}

export interface AISubscriptionInfo {
  provider: AISubscriptionProvider;
  displayName: string;
  subscriptionLabel: string;
  modelTierSummary: string;
  cliName: string;
  status: AISubscriptionStatus;
  detail: string | null;
  authMode: 'cli' | 'googleOAuth';
  executablePath: string | null;
  signInCommand: string;
  installCommand: string;
  selected: boolean;
}

export interface AISubscriptionsDetectResult {
  subscriptions: AISubscriptionInfo[];
  selectedDraftWriter: DraftWriterChoice;
  onDevice: {
    available: boolean;
    selected: boolean;
  };
}

export interface AISubscriptionLoginResult {
  started: boolean;
  provider: AISubscriptionProvider;
  mode: 'googleOAuth' | 'demo' | 'cliCommand' | 'terminalScript';
  oauth?: GeminiOAuthStartResult;
  status?: AISubscriptionStatus;
  command: string;
  installCommand: string;
  installed: boolean;
  executablePath?: string | null;
  argv?: string[];
  scriptPath?: string | null;
}

// MARK: - FTUE Onboarding Studio Models (v0.14.3)

export type FTUEStepId =
  | 'welcome'
  | 'accounts'
  | 'voice'
  | 'look'
  | 'workspace'
  | 'focus'
  | 'ready';

export interface FTUEStepDescriptor {
  index: number;
  number: number;
  id: FTUEStepId;
  title: string;
  shortTitle: string;
  icon: string;
  subtitle: string;
}

export interface FTUEState {
  completed: boolean;
  currentStep: number;
  currentStepId: FTUEStepId;
  progressFraction: number;
  visitedSteps: number[];
  skippedSteps: number[];
  completedAt: string | null;
  steps: FTUEStepDescriptor[];
}

export interface FTUEUpdateParams {
  completed?: boolean;
  currentStep?: number | FTUEStepId;
  step?: number | FTUEStepId;
  visitedSteps?: number[];
  skippedSteps?: number[];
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
  /** Whole days since anything about it changed. Only the pile's tasks say. */
  untouchedDays?: number | null;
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

/** All 66 typed preferences from v14-bridge-rpc-contract.md §4 (superset of v0.12 55-key schema). */
export interface Preferences {
  // General (18)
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
  ftueCompleted?: boolean;
  ftueStep?: number;

  // Mail (19)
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
  smartAutoSort?: boolean;
  promoAutoFold?: boolean;
  customAutoSortLabels?: string[];

  // Accounts (1)
  newMailFrom: string;

  // Writing (8)
  draftsAhead: boolean;
  draftWriter: DraftWriterChoice;
  writingTonePreset?: WritingTonePreset;
  sentMailVoiceMatching?: boolean;
  voiceSampleCount?: number;
  includeCrossThreadContext?: boolean;
  aiScannerRole?: string;
  aiWriterRole?: string;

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

export const DEFAULT_PREFERENCES: Required<Preferences> = {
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
  ftueCompleted: false,
  ftueStep: 0,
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
  smartAutoSort: true,
  promoAutoFold: true,
  customAutoSortLabels: [],
  // Accounts
  newMailFrom: 'lastUsed',
  // Writing
  draftsAhead: false,
  draftWriter: 'claudeWhenAvailable',
  writingTonePreset: 'warm-concise',
  sentMailVoiceMatching: true,
  voiceSampleCount: 3,
  includeCrossThreadContext: true,
  aiScannerRole: 'automatic',
  aiWriterRole: 'automatic',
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
  ftue?: FTUEState;
}

export interface ProfileGetResult {
  profile: VoiceProfile;
  isConfigured: boolean;
  suggested: VoiceProfile | null;
  tonePreset?: WritingTonePreset;
  sentMailVoiceMatching?: boolean;
  voiceSampleCount?: number;
  voiceSamples?: string[];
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
  aiHealthAlert?: AIHealthAlert | null;
  brokenAiCount?: number;
}

export interface ServiceStateResult {
  appVersion: string;
  bridgeVersion: string;
  protocolVersion: string;
  platform: string;
  status: SyncStatus;
  engine: EngineStatus;
  ai: {
    routing: AIRoutingPayload;
    health: AIHealthGetResult;
    activeAlert: AIHealthAlert | null;
    enabledConnectionCount: number;
    activeScannerLabel: string;
    activeWriterLabel: string;
    geminiOAuthEmail: string | null;
  };
  googleOAuth: {
    clientConfigured: boolean;
    nativeEmails: string[];
    gogInstalled: boolean;
  };
  voice: {
    isConfigured: boolean;
    name: string;
    tonePreset: WritingTonePreset;
    sentMailVoiceMatching: boolean;
    voiceSampleCount: number;
    detectedSampleCount: number;
  };
  ftue: FTUEState;
  smartAutoSort: {
    enabled: boolean;
    promoAutoFold: boolean;
    customLabels: string[];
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

export interface MailSnapshotGroups {
  noReply: string[];
  need: string[];
  fyi: string[];
  bulk: string[];
  unread: string[];
}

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
  smartAutoSort?: boolean;
  promoAutoFold?: boolean;
  groups?: MailSnapshotGroups;
  /** All user-managed email labels across connected accounts. */
  labels?: MailLabel[];
  /** Total thread counts per `MailLabel.key` (`<accountId>/<labelId>`). */
  labelCounts?: Record<string, number>;
  /** Unread thread counts per `MailLabel.key` (`<accountId>/<labelId>`). */
  labelUnreadCounts?: Record<string, number>;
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
  /** Tasks with no date that have sat untouched for a week or more, longest first. */
  pile?: TodoTask[];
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
    nativeGoogleOAuth?: boolean;
    outlookGraph: boolean;
    imapSmtp: boolean;
    progressiveSearch: boolean;
    multiProviderAi?: boolean;
    twoRoleAiRouting?: boolean;
    aiHealthAlerts?: boolean;
    aiSubscriptions?: boolean;
    smartAutoSort?: boolean;
    promoAutoFold?: boolean;
    sentMailVoiceMatching?: boolean;
    crossThreadContext?: boolean;
    writingToneChips?: boolean;
    ftueStudio?: boolean;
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
    | 'labels'
    | 'snoozeWake'
    | 'followUpDue'
    | 'scheduled'
    | 'accounts'
    | 'handled'
    | 'settings';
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

export interface GmailOAuthProgressEvent {
  seq: number;
  sessionId: string;
  purpose: 'gmail';
  stage: string;
  authUrl: string | null;
  email: string | null;
  error: string | null;
}

export interface GeminiOAuthProgressEvent {
  seq: number;
  sessionId: string;
  purpose: 'gemini';
  stage: string;
  authUrl: string | null;
  email: string | null;
  error: string | null;
}

export interface AIConfigChangedEvent {
  seq: number;
  timestamp: string;
  routing: AIRoutingPayload;
}

export interface AIHealthChangedEvent {
  seq: number;
  timestamp: string;
  health: AIHealthGetResult;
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
  'accounts.gmailOAuthProgress': GmailOAuthProgressEvent;
  'ai.geminiOAuthProgress': GeminiOAuthProgressEvent;
  'ai.configChanged': AIConfigChangedEvent;
  'ai.healthChanged': AIHealthChangedEvent;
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
  updater?: WoozyUpdaterAPI;
  openExternal?: (url: string) => Promise<void>;
  revealInExplorer?: (localPath: string) => Promise<void>;
  windowControl?: (action: 'minimize' | 'maximize' | 'close') => Promise<void> | void;
}

declare global {
  interface Window {
    woozy?: WoozyPreloadApi;
  }
}
