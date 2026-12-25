// Complete reactive React state provider (AppProvider / useApp) wiring BridgeClient, optimistic mutations with rollback, Undo-send hold timers, toasts, and live push notifications.
import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react';
import {
  BridgeClient,
  bridgeClient as defaultBridgeClient,
  type BridgeClientConnectionState,
  type BridgeConnectionMode,
} from '../bridge/client';
import {
  BridgeRpcError,
  DEFAULT_PREFERENCES,
  RPC_ERROR_CODE,
  type AccountsListResponse,
  type ActiveReadingPane,
  type AIConnection,
  type AIConnectionPreset,
  type AIConnectionSaveParams,
  type AIConnectionSaveResult,
  type AIConnectionTestParams,
  type AIConnectionTestResult,
  type AIHealthAlert,
  type AIHealthGetResult,
  type AIRoutingPayload,
  type AIRoutingSetParams,
  type AISubscriptionInfo,
  type AISubscriptionLoginResult,
  type AISubscriptionPreset,
  type AISubscriptionProvider,
  type AISubscriptionsDetectResult,
  type AppearanceSettings,
  type AppPlace,
  type AppSettingsTab,
  type BridgeStatusInfo,
  type Brief,
  type CalendarAccount,
  type CalendarEvent,
  type CalendarItem,
  type CalendarReminder,
  type CalendarSet,
  type CalendarSpan,
  type ComposeFile,
  type ComposeNewEmailDraft,
  type EngineStatus,
  type EventDraft,
  type FlowAxis,
  type FlowLayoutResult,
  type FollowUp,
  type FreeTimesRange,
  type FreeTimesResult,
  type FTUEState,
  type FTUEUpdateParams,
  type GeminiOAuthProgressEvent,
  type GeminiOAuthStartResult,
  type GeminiOAuthStatusResult,
  type GeminiSignOutResult,
  type GmailImportOAuthClientResult,
  type GmailListNativeResult,
  type GmailOAuthProgressEvent,
  type GmailOAuthStartResult,
  type GmailOAuthStatusResult,
  type GmailSignOutResult,
  type HomeSnapshot,
  type ImapEndpoint,
  type ImapTestResult,
  type InboxRow,
  type InviteAnswer,
  type ListedAccount,
  type LooseEndsResponse,
  type MailAccount,
  type MailAddress,
  type MailBriefSingleResult,
  type MailDraftParams,
  type MailFilter,
  type MailLabel,
  type OutlookDevicePollResult,
  type OutlookDeviceStartResult,
  type PaneBoundary,
  type ParkedDraft,
  type Predraft,
  type Preferences,
  type Project,
  type ProjectDetail,
  type ProjectStatus,
  type ProjectStep,
  type ReplySnippet,
  type ScheduledSend,
  type SenderRule,
  type SeriesScope,
  type SettingsTab,
  type StepStanding,
  type StepStatus,
  type StickyNote,
  type SuggestedLabel,
  type SyncStatus,
  type SystemHelloResult,
  type TableScope,
  type TableSortField,
  type TaskPriority,
  type TasksViewMode,
  type ThreadDetailResponse,
  type ToastItem,
  type ToastTone,
  type TodoTask,
  type UiPersistenceSettings,
  type UpdateCheckResult,
  type UpdaterCheckOptions,
  type VoiceProfile,
  type WriterOverride,
  type WritingRewriteParams,
  type WritingRewriteResult,
  type WritingTonePreset,
  type WritingToneStarter,
} from '../types/models';
import { useLooseEnds } from './useLooseEnds';
import { stepCalendarAnchor } from '../utils/calendarLayout';
import { formatIsoDate, mentionsAttachment, parseIsoDate } from '../utils/dateParser';
import { computeFlowLayoutResult } from '../utils/flowLayout';
import { buildHomeSnapshot } from '../utils/homeContent';
import type { LinkWarning } from '../utils/htmlSanitizer';
import {
  loadPaneWidths,
  savePaneWidths,
  type StoredPaneWidths,
} from '../utils/paneMath';

// MARK: - Helper Sub-State Types

export interface ResolvedSuggestedLabel {
  readonly label: MailLabel;
  readonly suggestion: SuggestedLabel;
}

export interface ActiveReplyDraft {
  threadKey: string;
  text: string;
  replyAll: boolean;
  files: ComposeFile[];
  answering: string | null;
  maySent: boolean;
  direction: string;
  generating: boolean;
  adjusting: boolean;
  missingAttachmentPrompt: boolean;
}

export interface EventFormState {
  open: boolean;
  mode: 'create' | 'edit';
  eventId?: string;
  calendarId: string;
  accountEmail: string;
  draft: EventDraft;
}

export interface PendingUndoSend {
  id: string;
  kind: 'reply' | 'newEmail';
  label: string;
  threadKey: string | null;
  sendAtMs: number;
  durationMs: number;
  toastId: number;
}

export interface PushToastOptions {
  text: string;
  tone?: ToastTone;
  action?: string;
  extra?: string;
  durationMs?: number;
  countdown?: boolean;
  offer?: boolean;
  onAction?: () => void;
  onExtra?: () => void;
}

export interface AIConfigSnapshot {
  readonly connections: AIConnection[];
  readonly routing: AIRoutingPayload | null;
  readonly presets: AIConnectionPreset[];
  readonly subscriptionPresets: AISubscriptionPreset[];
  readonly subscriptions: AISubscriptionInfo[];
  readonly onDeviceAvailable: boolean;
  readonly geminiOAuth: {
    readonly signedIn: boolean;
    readonly email: string | null;
    readonly clientConfigured: boolean;
  };
  readonly health: AIHealthGetResult | null;
  readonly activeAlert: AIHealthAlert | null;
  readonly brokenCount: number;
}

const DEFAULT_GEMINI_OAUTH = {
  signedIn: false,
  email: null as string | null,
  clientConfigured: false,
};

const DEFAULT_UPDATE_STATE: UpdateCheckResult = {
  status: 'idle',
  currentVersion: '0.14.3',
  channel: 'stable',
  available: false,
  latestVersion: null,
  release: null,
  checkedAt: null,
  autoCheckEnabled: true,
};

const DEFAULT_SYNC_STATUS: SyncStatus = {
  mode: 'demo',
  ready: false,
  isOffline: false,
  syncing: false,
  engine: { state: 'ready' },
  lastMailSync: null,
  accountCount: 0,
  accountErrors: {},
  calendar: { available: false, syncing: false, error: null },
  tasks: { backend: 'demo', available: false, error: null },
  scheduled: { waitingCount: 0, failedCount: 0, clockArmed: false },
};

const DEFAULT_APPEARANCE: AppearanceSettings = {
  theme: 'classic',
  accent: null,
  themeColours: {},
};

const DEFAULT_UI_SETTINGS: UiPersistenceSettings = {
  homeShown: true,
  homeWallpaper: true,
  calendarHidden: [],
  treeDirections: {},
};

const DEFAULT_VOICE_PROFILE: VoiceProfile = {
  name: 'Alex',
  fullName: 'Alex Chen',
  casualSignOff: 'Cheers,\nAlex',
  formalSignOff: 'Kind Regards,\nAlex Chen',
  style: 'Short, warm, direct sentences.',
  likeness: '',
};

const DEFAULT_CALENDAR_SETS: CalendarSet[] = [
  { id: 'set-studio', name: 'Studio', shownIds: ['freelance'] },
  { id: 'set-uni', name: 'University', shownIds: ['uni'] },
  { id: 'set-personal', name: 'Personal', shownIds: ['primary'] },
];

const APP_STORAGE_KEYS = {
  lastPlace: 'woozy.lastPlace',
  lastTasksView: 'woozy.lastTasksView',
  lastMailFilter: 'woozy.lastMailFilter',
  lastCalendarSpan: 'woozy.lastCalendarSpan',
  lastBulkFolded: 'woozy.lastBulkFolded',
  lastNewEventCalendar: 'woozy.lastNewEventCalendar',
  calendarSets: 'woozy.calendarSets',
  replySnippets: 'woozy.replySnippets',
} as const;

const STICKY_SYNC_CHANNEL_NAME = 'woozy-sticky-sync';

interface StickyBroadcastPayload {
  originId: string;
  scope: 'daily' | 'task';
  date: string | null;
  taskId: number | null;
  content: string;
  updatedAt: string;
}

function isVitestEnv(): boolean {
  try {
    return (
      typeof process !== 'undefined' &&
      Boolean(process.env && (process.env.VITEST || process.env.NODE_ENV === 'test'))
    );
  } catch {
    return false;
  }
}

function safeStorageGet(key: string): string | null {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return null;
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

function safeStorageSet(key: string, value: string | null): void {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    if (value === null) window.localStorage.removeItem(key);
    else window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage errors
  }
}

function loadStoredJson<T>(key: string, fallback: T): T {
  const raw = safeStorageGet(key);
  if (!raw) return fallback;
  try {
    const parsed = JSON.parse(raw) as T;
    return parsed ?? fallback;
  } catch {
    return fallback;
  }
}

/** Derives smart default CalendarSets matching loaded calendars regardless of Swift vs Demo IDs (Issue #22). */
function deriveDefaultCalendarSets(calendars: CalendarItem[]): CalendarSet[] {
  if (calendars.length === 0) return DEFAULT_CALENDAR_SETS;
  const studio = calendars.filter((c) => /freelance|studio|work/i.test(`${c.id} ${c.title} ${c.accountEmail}`));
  const uni = calendars.filter((c) => /uni|northfield|school|study/i.test(`${c.id} ${c.title} ${c.accountEmail}`));
  const personal = calendars.filter(
    (c) => c.isPrimary || /personal|primary/i.test(`${c.id} ${c.title}`)
  );
  const sets: CalendarSet[] = [];
  if (studio.length > 0) {
    sets.push({ id: 'set-studio', name: 'Studio', shownIds: studio.map((c) => c.id) });
  }
  if (uni.length > 0) {
    sets.push({ id: 'set-uni', name: 'University', shownIds: uni.map((c) => c.id) });
  }
  if (personal.length > 0) {
    sets.push({ id: 'set-personal', name: 'Personal', shownIds: personal.map((c) => c.id) });
  }
  if (sets.length === 0) {
    return calendars.slice(0, 3).map((c, idx) => ({
      id: `set-auto-${idx}`,
      name: c.title,
      shownIds: [c.id],
    }));
  }
  return sets;
}

function alertMinutesToReminder(alertMinutes: number | null | undefined): CalendarReminder | null {
  if (alertMinutes === null || alertMinutes === undefined) return null;
  if (alertMinutes >= 1440) return 'day';
  if (alertMinutes >= 60) return 'hour';
  if (alertMinutes >= 30) return 'thirtyMinutes';
  return 'tenMinutes';
}

const DEFAULT_SNIPPETS: ReplySnippet[] = [
  {
    id: 'snip-1',
    name: 'Confirm time',
    shortcut: ';ok',
    body: 'That time works great on my end — feel free to send the invite over.',
  },
  {
    id: 'snip-2',
    name: 'Send soon',
    shortcut: ';soon',
    body: "Got it, thanks! I'll have this over to you by end of day tomorrow.",
  },
];

function emptyComposeDraft(accountId: string): ComposeNewEmailDraft {
  return {
    accountId,
    to: '',
    cc: '',
    bcc: '',
    showsCc: false,
    showsBcc: false,
    subject: '',
    body: '',
    line: '',
    files: [],
  };
}

function parseAddressList(raw: string): string[] {
  return raw
    .split(/[,;\n]/)
    .map((s) => s.trim())
    .filter((s) => s.includes('@'));
}

function getFreshBriefLocal(row: InboxRow): Brief | null {
  const brief = row.brief;
  if (!brief) return null;
  const msgs = row.thread.messages;
  let lastIncomingId: string | null = null;
  for (let i = msgs.length - 1; i >= 0; i -= 1) {
    if (!msgs[i].isFromMe) {
      lastIncomingId = msgs[i].id;
      break;
    }
  }
  if (lastIncomingId && brief.messageId && brief.messageId !== lastIncomingId) {
    return null;
  }
  return brief;
}

function isRowPromoAutoFoldedLocal(row: InboxRow, promoAutoFold: boolean): boolean {
  if (!promoAutoFold) return false;
  if (row.thread.isStarred || row.senderRule === 'show') return false;
  if (row.promoAutoFolded) return true;
  const brief = getFreshBriefLocal(row);
  if (!brief) return false;
  if (brief.label === 'promo' && brief.importance === 'low') return true;
  if (typeof brief.noiseConfidence === 'number' && brief.noiseConfidence >= 0.8) return true;
  if (brief.kind === 'fyi' && brief.label === 'promo' && brief.noiseConfidence == null) return true;
  return false;
}

function isRowNeedsYouLocal(row: InboxRow, promoAutoFold: boolean): boolean {
  if (row.thread.isBulk && !row.thread.isStarred) return false;
  if (isRowPromoAutoFoldedLocal(row, promoAutoFold)) return false;
  if (row.thread.isReplied || row.isHandled) return false;
  return getFreshBriefLocal(row)?.kind === 'needsYou';
}

function isMethodNotFoundRpcError(err: unknown): boolean {
  if (err instanceof BridgeRpcError && err.code === RPC_ERROR_CODE.METHOD_NOT_FOUND) return true;
  if (err && typeof err === 'object') {
    const rec = err as { code?: unknown; message?: unknown };
    if (rec.code === RPC_ERROR_CODE.METHOD_NOT_FOUND) return true;
    if (typeof rec.message === 'string' && /method not found|unknown rpc/i.test(rec.message)) {
      return true;
    }
  }
  return false;
}

function normalizeInboxRowLabels(row: InboxRow): InboxRow {
  if (Array.isArray(row.thread.labelIds)) return row;
  return { ...row, thread: { ...row.thread, labelIds: [] } };
}

function computeUnreadCountsFromRows(rows: readonly InboxRow[]): Record<string, number> {
  const counts: Record<string, number> = {};
  const seen = new Set<string>();
  for (const row of rows) {
    if (seen.has(row.id)) continue;
    seen.add(row.id);
    if (!row.thread.isUnread) continue;
    for (const lid of row.thread.labelIds ?? []) {
      const key = `${row.account.id}/${lid}`;
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  return counts;
}

function computeTotalCountsFromRows(rows: readonly InboxRow[]): Record<string, number> {
  const counts: Record<string, number> = {};
  const seen = new Set<string>();
  for (const row of rows) {
    if (seen.has(row.id)) continue;
    seen.add(row.id);
    for (const lid of row.thread.labelIds ?? []) {
      const key = `${row.account.id}/${lid}`;
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  return counts;
}

function sortMailLabels(labels: readonly MailLabel[]): MailLabel[] {
  return [...labels].sort(
    (a, b) =>
      a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }) ||
      a.id.localeCompare(b.id)
  );
}

// MARK: - Context Value Shape

export interface AppContextValue {
  // Bridge & Status
  bridge: BridgeClient;
  bridgeMode: BridgeConnectionMode;
  bridgeConnectionState: BridgeClientConnectionState;
  bridgeStatus: BridgeStatusInfo | null;
  hello: SystemHelloResult | null;
  status: SyncStatus;
  isBootstrapping: boolean;
  lastError: string | null;
  retryBootstrap: () => Promise<void>;

  // Navigation & Home
  activePlace: AppPlace;
  setActivePlace: (place: AppPlace) => void;
  openThreadInMail: (threadKey: string) => Promise<void>;
  openEventInCalendar: (eventId: string) => void;
  openProjectInTasks: (projectId: number) => void;
  homeSnapshot: HomeSnapshot;
  homeSelectedIndex: number;
  setHomeSelectedIndex: React.Dispatch<React.SetStateAction<number>>;
  refreshActivePlace: () => Promise<void>;

  // Mail State
  mailRows: InboxRow[];
  snoozedRows: InboxRow[];
  archivedRows: InboxRow[];
  filteredMailRows: InboxRow[];
  /** "Anything left?": what the last look found, narrowed to what is still open right now. */
  looseEnds: LooseEndsResponse | null;
  looseEndsLooking: boolean;
  looseEndsFailure: string | null;
  lookForLeft: (force?: boolean) => Promise<void>;
  noReplyNeeded: (threadKey: string) => Promise<void>;
  draftNotNeeded: (draftId: string) => Promise<void>;
  needsYouCount: number;
  accounts: MailAccount[];
  contacts: MailAddress[];
  followUps: Record<string, FollowUp>;
  accountErrors: Record<string, string>;
  engineStatus: EngineStatus;
  lastMailSync: string | null;
  olderNotFetched: number;
  openThreadKey: string | null;
  openThreadDetail: ThreadDetailResponse | null;
  loadingThread: boolean;
  selectedMailKey: string | null;
  setSelectedMailKey: React.Dispatch<React.SetStateAction<string | null>>;
  mailFilter: MailFilter;
  setMailFilter: (filter: MailFilter) => void;
  accountFilter: string | null;
  setAccountFilter: (accountId: string | null) => void;
  searchQuery: string;
  setSearchQuery: (query: string) => void;
  searchOpen: boolean;
  setSearchOpen: React.Dispatch<React.SetStateAction<boolean>>;
  remoteSearchRows: InboxRow[] | null;
  isSearchingRemote: boolean;
  /** Membership of the rendered Everything else group, including when the group is folded. */
  visibleBulkKeys: ReadonlySet<string> | null;
  setVisibleBulkKeys: (keys: ReadonlySet<string> | null) => void;
  bulkFolded: boolean;
  toggleBulkFold: () => void;
  remoteImagesLoadedByThread: Record<string, boolean>;
  loadRemoteImagesForThread: (threadKey: string) => Promise<void>;
  plainTextByThread: Record<string, boolean>;
  togglePlainTextForThread: (threadKey: string) => void;
  predrafts: Record<string, Predraft>;
  parkedDrafts: Record<string, ParkedDraft>;
  scheduledSends: ScheduledSend[];
  activeReadingPane: ActiveReadingPane;
  setActiveReadingPane: React.Dispatch<React.SetStateAction<ActiveReadingPane>>;
  donePromptThreadKey: string | null;
  dismissDonePrompt: () => void;

  // User Email Labels State & Actions
  userLabels: MailLabel[];
  userLabelCounts: Record<string, number>;
  userLabelUnreadCounts: Record<string, number>;
  activeUserLabelKey: string | null;
  userLabelRows: Record<string, InboxRow[]>;
  loadingUserLabelKey: string | null;
  labelPickerThreadKey: string | null;
  labelPickerAnchorRect: DOMRect | null;
  openLabelPicker: (threadKey: string, anchorRect?: DOMRect | null) => void;
  closeLabelPicker: () => void;
  setActiveUserLabelKey: (labelKey: string | null) => void;
  toggleThreadLabel: (threadKey: string, label: MailLabel) => Promise<void>;
  createUserLabel: (params: {
    accountId: string;
    name: string;
    colorHex?: string | null;
    applyToThreadKey?: string;
  }) => Promise<MailLabel>;
  updateUserLabel: (params: {
    accountId: string;
    labelId: string;
    name: string;
    colorHex?: string | null;
  }) => Promise<MailLabel>;
  getSuggestedLabelsForRow: (row: InboxRow) => ResolvedSuggestedLabel[];
  acceptSuggestedLabel: (threadKey: string, label: MailLabel) => Promise<void>;
  dismissSuggestedLabel: (threadKey: string, label: MailLabel) => Promise<void>;
  setLabelAIRule: (params: {
    accountId: string;
    labelId: string;
    autoApply: boolean;
    aiRule?: string | null;
  }) => Promise<MailLabel>;

  // Mail Actions
  selectThread: (threadKey: string) => Promise<void>;
  closeThread: () => void;
  refreshMail: () => Promise<void>;
  searchAllMail: (query?: string) => Promise<void>;
  clearRemoteSearch: () => void;
  archiveThread: (threadKey: string) => Promise<void>;
  unarchiveThread: (threadKey: string) => Promise<void>;
  archiveAllBulk: () => Promise<void>;
  markThreadRead: (threadKey: string) => Promise<void>;
  markThreadUnread: (threadKey: string) => Promise<void>;
  toggleStarred: (threadKey: string) => Promise<void>;
  toggleHandled: (threadKey: string) => Promise<void>;
  snoozeThread: (threadKey: string, untilIso: string) => Promise<void>;
  unsnoozeThread: (threadKey: string) => Promise<void>;
  setFollowUp: (threadKey: string, dueIso: string) => Promise<void>;
  clearFollowUp: (threadKey: string) => Promise<void>;
  setSenderRule: (email: string, rule: SenderRule | null) => Promise<void>;
  makeTaskFromThread: (
    threadKey: string,
    overrides?: {
      title?: string;
      project?: string | null;
      priority?: TaskPriority;
      includeDeadline?: boolean;
      dueDate?: string | null;
    }
  ) => Promise<void>;
  completeLinkedTask: (threadKey: string) => Promise<void>;
  undoLinkedTask: (threadKey: string) => Promise<void>;

  // Reply, Compose, Undo-Send & Scheduled Sends
  replyDraft: ActiveReplyDraft | null;
  startReply: (
    threadKey: string,
    opts?: { replyAll?: boolean; direction?: string; body?: string; files?: ComposeFile[] }
  ) => void;
  updateReplyDraft: (patch: Partial<ActiveReplyDraft>) => void;
  generateReplyDraft: (
    threadKey: string,
    direction: string,
    facts?: string[],
    opts?: Omit<MailDraftParams, 'threadKey' | 'direction' | 'facts'>
  ) => Promise<void>;
  adjustReplyDraft: (
    instruction: string,
    opts?: { tone?: string; writerOverride?: WriterOverride }
  ) => Promise<void>;
  rewriteDraft: (params: WritingRewriteParams) => Promise<WritingRewriteResult | null>;
  closeReplyPane: (discard?: boolean) => Promise<void>;
  sendReply: (opts?: {
    skipAttachmentCheck?: boolean;
    sendAnyway?: boolean;
    overrideDraft?: {
      threadKey: string;
      text: string;
      replyAll?: boolean;
      files?: ComposeFile[];
      answering?: string | null;
    };
  }) => Promise<void>;

  // Smart Auto-Sort, Writing Tones, AI Writer Override & Sent-Mail Voice Matching (v0.14.3)
  rebriefThread: (threadKey: string, force?: boolean) => Promise<MailBriefSingleResult | null>;
  rebriefInbox: () => Promise<number>;
  writingTones: WritingToneStarter[];
  activeWritingTone: WritingTonePreset;
  setWritingTonePreset: (preset: WritingTonePreset) => Promise<void>;
  activeWriterOverride: WriterOverride | null;
  setActiveWriterOverride: (override: WriterOverride | null) => void;
  sentMailVoiceMatching: boolean;
  voiceSampleCount: number;
  voiceSamples: string[];

  composeOpen: boolean;
  composeDraft: ComposeNewEmailDraft;
  openCompose: (prefill?: Partial<ComposeNewEmailDraft>) => void;
  updateComposeDraft: (patch: Partial<ComposeNewEmailDraft>) => void;
  generateComposeDraft: (instruction: string) => Promise<void>;
  closeCompose: (discard?: boolean) => Promise<void>;
  sendNewEmail: (opts?: { skipAttachmentCheck?: boolean }) => Promise<void>;

  pendingSends: PendingUndoSend[];
  cancelPendingSend: (pendingId: string) => void;
  scheduleSend: (params: {
    sendAt: string;
    kind: 'reply' | 'newEmail';
    skipAttachmentCheck?: boolean;
  }) => Promise<void>;
  updateScheduledSend: (params: {
    id: string;
    sendAt?: string;
    subject?: string;
    body?: string;
    retryFailed?: boolean;
  }) => Promise<void>;
  cancelScheduledSend: (id: string, restoreToDraft?: boolean) => Promise<void>;

  // Calendar State & Actions
  calendars: CalendarItem[];
  calendarAccounts: CalendarAccount[];
  calendarEvents: CalendarEvent[];
  calendarSpan: CalendarSpan;
  setCalendarSpan: (span: CalendarSpan) => void;
  calendarAnchorDate: string;
  setCalendarAnchorDate: (isoDate: string) => void;
  stepCalendarPeriod: (direction: 1 | -1) => void;
  goToCalendarToday: () => void;
  hiddenCalendarIds: string[];
  toggleCalendarVisibility: (calendarId: string) => Promise<void>;
  showAllCalendars: () => Promise<void>;
  calendarSets: CalendarSet[];
  activeCalendarSetId: string | null;
  applyCalendarSet: (setId: string) => Promise<void>;
  saveCalendarSet: (name: string) => CalendarSet | null;
  deleteCalendarSet: (setId: string) => void;
  selectedEventId: string | null;
  selectEvent: (eventId: string | null) => void;
  eventForm: EventFormState | null;
  openNewEventForm: (prefill?: Partial<EventDraft> & { calendarId?: string }) => void;
  openEditEventForm: (event: CalendarEvent) => void;
  updateEventFormDraft: (patch: Partial<EventDraft>) => void;
  closeEventForm: () => void;
  saveEventForm: (scope?: SeriesScope) => Promise<void>;
  createEvent: (calendarId: string, accountEmail: string, draft: EventDraft) => Promise<CalendarEvent | null>;
  updateEvent: (eventId: string, draft: EventDraft, scope?: SeriesScope) => Promise<CalendarEvent | null>;
  deleteEvent: (eventId: string, scope?: SeriesScope, options?: { silent?: boolean }) => Promise<void>;
  respondToInvite: (params: {
    eventId?: string | null;
    threadKey?: string | null;
    answer: InviteAnswer;
    wholeSeries?: boolean;
  }) => Promise<boolean>;
  freeTimes: FreeTimesResult | null;
  loadFreeTimes: (range?: FreeTimesRange) => Promise<FreeTimesResult | null>;
  refreshCalendar: () => Promise<void>;

  // Tasks & Projects State & Actions
  tasksView: TasksViewMode;
  setTasksView: (view: TasksViewMode) => void;
  todayTasks: TodoTask[];
  allTasks: TodoTask[];
  /** Tasks with no date that have sat untouched, for "Clear the pile". */
  taskPile: TodoTask[];
  projects: Project[];
  projectDetails: Record<number, ProjectDetail>;
  looseSteps: ProjectStep[];
  stepLabels: Record<number, string>;
  selectedProjectId: number | null;
  selectProject: (projectId: number | null) => void;
  flowAxis: FlowAxis;
  setFlowAxis: (axis: FlowAxis) => Promise<void>;
  selectedStepId: number | null;
  selectStep: (stepId: number | null) => void;
  openStages: Record<string, boolean>;
  toggleStageOpen: (stageCardId: string) => void;
  flowLayout: FlowLayoutResult | null;
  tableSort: TableSortField;
  setTableSort: (sort: TableSortField) => void;
  tableSortDir: 'asc' | 'desc';
  setTableSortDir: React.Dispatch<React.SetStateAction<'asc' | 'desc'>>;
  tableScope: TableScope;
  setTableScope: (scope: TableScope) => void;
  tableStatusFilter: StepStanding | 'all';
  setTableStatusFilter: (status: StepStanding | 'all') => void;
  tableHideDone: boolean;
  setTableHideDone: React.Dispatch<React.SetStateAction<boolean>>;
  stickyNote: StickyNote | null;

  refreshTasksAndProjects: () => Promise<void>;
  addTask: (params: {
    title: string;
    dueDate?: string | null;
    dueTime?: string | null;
    projectId?: number | null;
    priority?: TaskPriority;
    section?: string | null;
    recurring?: string | null;
    estimatedMinutes?: number | null;
  }) => Promise<TodoTask | null>;
  completeTask: (taskId: number) => Promise<void>;
  uncompleteTask: (taskId: number) => Promise<void>;
  updateTask: (params: {
    taskId: number;
    title?: string;
    status?: StepStatus;
    priority?: TaskPriority;
    dueDate?: string | null;
    dueTime?: string | null;
    projectId?: number | null;
  }) => Promise<void>;
  archiveTask: (taskId: number) => Promise<void>;
  undoTaskChange: (changeId: string) => Promise<void>;
  loadStickyNote: (opts?: { date?: string | null; taskId?: number | null }) => Promise<StickyNote | null>;
  saveStickyNote: (
    content: string,
    target?: { date?: string | null; taskId?: number | null; base?: string }
  ) => Promise<void>;

  createProject: (params: {
    name: string;
    icon?: string | null;
    color?: string | null;
    goal?: string | null;
    fromTaskId?: number | null;
    steps?: string[];
  }) => Promise<Project | null>;
  updateProject: (params: {
    projectId: number;
    name?: string;
    icon?: string | null;
    color?: string | null;
    goal?: string | null;
    status?: ProjectStatus;
  }) => Promise<Project | null>;
  addProjectStep: (
    projectId: number | null,
    title: string,
    opts?: { after?: number[]; isIdea?: boolean }
  ) => Promise<ProjectStep | null>;
  updateProjectStep: (params: {
    stepId: number;
    title?: string;
    status?: StepStatus;
    priority?: TaskPriority;
    isIdea?: boolean;
    projectId?: number | null;
    addAfter?: number[];
    removeAfter?: number[];
  }) => Promise<void>;
  moveProjectStep: (
    projectId: number,
    stepId: number,
    afterStepId: number | null
  ) => Promise<boolean>;
  setStepLabel: (stepId: number, label: string | null, projectId?: number) => Promise<void>;
  setStepDue: (
    stepId: number,
    opts: { dueDate?: string | null; text?: string | null; clearTime?: boolean }
  ) => Promise<void>;

  // Toasts
  toasts: ToastItem[];
  visibleToasts: ToastItem[];
  hasUndoableToast: boolean;
  pushToast: (opts: PushToastOptions) => number;
  dismissToast: (id: number) => void;
  triggerToastAction: (id: number) => void;
  triggerToastExtra: (id: number) => void;
  undoNewestToast: () => boolean;

  // Settings, Profile, Accounts, Snippets & Overlays
  preferences: Preferences;
  appearance: AppearanceSettings;
  uiSettings: UiPersistenceSettings;
  voiceProfile: VoiceProfile;
  profileConfigured: boolean;
  listedAccounts: ListedAccount[];
  accountsMeta: AccountsListResponse | null;
  snippets: ReplySnippet[];
  addSnippet: (name: string, shortcut: string, body: string) => void;
  removeSnippet: (id: string) => void;

  settingsOpen: boolean;
  settingsTab: AppSettingsTab;
  openSettings: (tab?: AppSettingsTab) => void;
  closeSettings: () => void;
  setSettingsTab: (tab: AppSettingsTab) => void;

  // FTUE Onboarding Studio (v0.14.3)
  ftueState: FTUEState | null;
  ftueCompleted: boolean;
  ftueOpen: boolean;
  ftueReplay: boolean;
  openFtue: (replay?: boolean) => void;
  closeFtue: () => void;
  updateFtueState: (params: FTUEUpdateParams) => Promise<FTUEState | null>;
  completeFtue: () => Promise<FTUEState | null>;
  resetFtue: () => Promise<FTUEState | null>;

  // Multi-Provider AI Connections, Two-Role Routing, Subscriptions & AI Health (v0.14.3)
  aiConfig: AIConfigSnapshot;
  aiConnections: AIConnection[];
  aiRouting: AIRoutingPayload | null;
  aiPresets: AIConnectionPreset[];
  aiSubscriptionPresets: AISubscriptionPreset[];
  aiSubscriptions: AISubscriptionInfo[];
  aiOnDeviceAvailable: boolean;
  aiGeminiOAuth: {
    signedIn: boolean;
    email: string | null;
    clientConfigured: boolean;
  };
  aiHealth: AIHealthGetResult | null;
  aiHealthAlert: AIHealthAlert | null;
  brokenAiCount: number;
  geminiOAuthProgress: GeminiOAuthProgressEvent | null;
  refreshAiState: () => Promise<void>;
  refreshAiHealth: () => Promise<AIHealthGetResult | null>;
  dismissAiHealthAlert: (id?: string) => Promise<void>;
  saveAiConnection: (params: AIConnectionSaveParams) => Promise<AIConnectionSaveResult | null>;
  deleteAiConnection: (id: string, clearApiKey?: boolean) => Promise<void>;
  testAiConnection: (params: AIConnectionTestParams) => Promise<AIConnectionTestResult | null>;
  setAiRouting: (params: AIRoutingSetParams) => Promise<AIRoutingPayload | null>;
  detectAiSubscriptions: () => Promise<AISubscriptionsDetectResult | null>;
  loginAiSubscription: (params: {
    provider: AISubscriptionProvider;
    selectAsWriter?: boolean;
    loginHint?: string;
    enableConnection?: boolean;
  }) => Promise<AISubscriptionLoginResult>;
  startGeminiOAuth: (params?: {
    loginHint?: string;
    enableConnection?: boolean;
  }) => Promise<GeminiOAuthStartResult>;
  pollGeminiOAuth: (params?: {
    sessionId?: string;
    cancel?: boolean;
  }) => Promise<GeminiOAuthStatusResult>;
  signOutGeminiOAuth: () => Promise<GeminiSignOutResult>;

  // Native Google OAuth for Gmail + Calendar (v0.14.3)
  gmailOAuthProgress: GmailOAuthProgressEvent | null;
  nativeGmailAccounts: GmailListNativeResult | null;
  startGmailOAuth: (params?: {
    loginHint?: string;
    label?: string;
    colorIndex?: number;
  }) => Promise<GmailOAuthStartResult>;
  pollGmailOAuth: (params?: {
    sessionId?: string;
    cancel?: boolean;
  }) => Promise<GmailOAuthStatusResult>;
  signOutGmail: (params: { email?: string; accountId?: string }) => Promise<GmailSignOutResult>;
  listNativeGmail: () => Promise<GmailListNativeResult>;
  importGmailOAuthClient: (params: {
    path?: string;
    json?: string;
  }) => Promise<GmailImportOAuthClientResult>;

  // Windows Updater & Desktop Window State (v0.14.3)
  updateState: UpdateCheckResult;
  isCheckingUpdates: boolean;
  currentAppVersion: string;
  latestAppVersion: string | null;
  updateAvailableVersion: string | null;
  updateDownloadUrl: string | null;
  checkForUpdates: (options?: UpdaterCheckOptions) => Promise<UpdateCheckResult>;
  openUpdateDownload: (url?: string) => Promise<{ ok: boolean; error?: string }>;
  setAutoUpdateCheck: (enabled: boolean) => Promise<void>;
  isWindowMaximized: boolean;

  commandBarOpen: boolean;
  setCommandBarOpen: React.Dispatch<React.SetStateAction<boolean>>;
  toggleCommandBar: () => void;

  shortcutsOpen: boolean;
  setShortcutsOpen: React.Dispatch<React.SetStateAction<boolean>>;
  toggleShortcuts: () => void;

  accountsModalOpen: boolean;
  setAccountsModalOpen: React.Dispatch<React.SetStateAction<boolean>>;

  linkWarning: LinkWarning | null;
  setLinkWarning: React.Dispatch<React.SetStateAction<LinkWarning | null>>;

  paneWidths: StoredPaneWidths;
  setPaneWidth: (boundary: PaneBoundary, width: number, persist?: boolean) => void;
  resetPaneWidth: (boundary: PaneBoundary) => void;

  updatePreferences: (patch: Partial<Preferences>) => Promise<void>;
  updateAppearance: (patch: Partial<AppearanceSettings>) => Promise<void>;
  updateUiSettings: (patch: Partial<UiPersistenceSettings>) => Promise<void>;
  resetSettingsTab: (tab: SettingsTab) => Promise<void>;
  saveVoiceProfile: (profile: VoiceProfile) => Promise<void>;

  refreshAccountsList: () => Promise<void>;
  updateAccountMeta: (params: {
    accountId: string;
    label?: string;
    colorIndex?: number;
    hidden?: boolean;
    signature?: string | null;
  }) => Promise<void>;
  addGmailAccount: (params: { email: string; label?: string; colorIndex?: number }) => Promise<void>;
  startOutlookDevice: (params?: {
    clientId?: string;
    tenant?: string;
    label?: string;
    colorIndex?: number;
  }) => Promise<OutlookDeviceStartResult>;
  pollOutlookDevice: (sessionId: string, cancel?: boolean) => Promise<OutlookDevicePollResult>;
  testImapAccount: (params: {
    email: string;
    password: string;
    imap?: Partial<ImapEndpoint>;
    smtp?: Partial<ImapEndpoint>;
    confirmGuessedServers?: boolean;
  }) => Promise<ImapTestResult>;
  addImapAccount: (params: {
    email: string;
    password: string;
    label?: string;
    colorIndex?: number;
    imap?: Partial<ImapEndpoint>;
    smtp?: Partial<ImapEndpoint>;
    confirmGuessedServers?: boolean;
  }) => Promise<void>;
  removeAccount: (accountId: string) => Promise<void>;
}

const AppContext = createContext<AppContextValue | null>(null);

export interface AppProviderProps {
  children: React.ReactNode;
  client?: BridgeClient;
  /** 'todobar' restricts bootstrap & IPC subscriptions to tasks/projects/stickies/settings (UX-019). */
  scope?: 'full' | 'todobar';
  /** Persist last-used navigation/filter state, calendar sets, and snippets to localStorage (defaults to true in app runtime, false in Vitest unless opted in). */
  persistSession?: boolean;
}

export const AppProvider: React.FC<AppProviderProps> = ({
  children,
  client = defaultBridgeClient,
  scope,
  persistSession = !isVitestEnv(),
}) => {
  const effectiveScope: 'full' | 'todobar' =
    scope ??
    (typeof window !== 'undefined' && /todobar\.html/i.test(window.location?.pathname ?? '')
      ? 'todobar'
      : 'full');
  const isTodoBarScope = effectiveScope === 'todobar';
  const readSession = useCallback(
    (key: string): string | null => (persistSession ? safeStorageGet(key) : null),
    [persistSession]
  );
  const writeSession = useCallback(
    (key: string, value: string | null): void => {
      if (persistSession) safeStorageSet(key, value);
    },
    [persistSession]
  );

  // Bridge & Status
  const [bridgeMode, setBridgeMode] = useState<BridgeConnectionMode>(client.mode);
  const [bridgeConnectionState, setBridgeConnectionState] = useState<BridgeClientConnectionState>(
    client.connectionState
  );
  const [bridgeStatus, setBridgeStatus] = useState<BridgeStatusInfo | null>(client.bridgeStatus);
  const [hello, setHello] = useState<SystemHelloResult | null>(null);
  const [status, setStatus] = useState<SyncStatus>(DEFAULT_SYNC_STATUS);
  const [isBootstrapping, setIsBootstrapping] = useState(true);
  const [syncingOnReady, setSyncingOnReady] = useState(false);
  const [lastError, setLastError] = useState<string | null>(null);
  const bootstrapFnRef = useRef<((opts?: { preserveDrafts?: boolean }) => Promise<void>) | null>(
    null
  );

  // Navigation & Home
  const [activePlace, setActivePlaceState] = useState<AppPlace>('home');
  const [homeSelectedIndex, setHomeSelectedIndex] = useState(0);

  // Mail State
  const [mailRows, setMailRows] = useState<InboxRow[]>([]);
  const [snoozedRows, setSnoozedRows] = useState<InboxRow[]>([]);
  const [archivedRows, setArchivedRows] = useState<InboxRow[]>([]);
  const [accounts, setAccounts] = useState<MailAccount[]>([]);
  const [contacts, setContacts] = useState<MailAddress[]>([]);
  const [followUps, setFollowUps] = useState<Record<string, FollowUp>>({});
  const [accountErrors, setAccountErrors] = useState<Record<string, string>>({});
  const [engineStatus, setEngineStatus] = useState<EngineStatus>({ state: 'ready' });
  const [lastMailSync, setLastMailSync] = useState<string | null>(null);
  const [olderNotFetched, setOlderNotFetched] = useState(0);
  const [openThreadKey, setOpenThreadKey] = useState<string | null>(null);
  const [openThreadDetail, setOpenThreadDetail] = useState<ThreadDetailResponse | null>(null);
  const [loadingThread, setLoadingThread] = useState(false);
  const [selectedMailKey, setSelectedMailKey] = useState<string | null>(null);
  const [mailFilter, setMailFilterState] = useState<MailFilter>('all');
  const [accountFilter, setAccountFilter] = useState<string | null>(null);
  const [searchQuery, setSearchQuery] = useState('');
  const [searchOpen, setSearchOpen] = useState(false);
  const [remoteSearchRows, setRemoteSearchRows] = useState<InboxRow[] | null>(null);
  const [isSearchingRemote, setIsSearchingRemote] = useState(false);
  const [bulkFolded, setBulkFolded] = useState(true);
  const [visibleBulkKeys, setVisibleBulkKeys] = useState<ReadonlySet<string> | null>(null);
  const [remoteImagesLoadedByThread, setRemoteImagesLoadedByThread] = useState<
    Record<string, boolean>
  >({});
  const [plainTextByThread, setPlainTextByThread] = useState<Record<string, boolean>>({});
  const [predrafts] = useState<Record<string, Predraft>>({});
  const [parkedDrafts, setParkedDrafts] = useState<Record<string, ParkedDraft>>({});
  const [scheduledSends, setScheduledSends] = useState<ScheduledSend[]>([]);
  const [activeReadingPane, setActiveReadingPane] = useState<ActiveReadingPane>('none');
  const [donePromptThreadKey, setDonePromptThreadKey] = useState<string | null>(null);

  // User Email Labels State
  const [userLabels, setUserLabels] = useState<MailLabel[]>([]);
  const [userLabelCounts, setUserLabelCounts] = useState<Record<string, number>>({});
  const [userLabelUnreadCounts, setUserLabelUnreadCounts] = useState<Record<string, number>>({});
  const [activeUserLabelKey, setActiveUserLabelKeyState] = useState<string | null>(null);
  const [userLabelRows, setUserLabelRows] = useState<Record<string, InboxRow[]>>({});
  const [loadingUserLabelKey, setLoadingUserLabelKey] = useState<string | null>(null);
  const [labelPickerThreadKey, setLabelPickerThreadKey] = useState<string | null>(null);
  const [labelPickerAnchorRect, setLabelPickerAnchorRect] = useState<DOMRect | null>(null);
  const [dismissedLabelSuggestions, setDismissedLabelSuggestions] = useState<Record<string, true>>(
    {}
  );
  const dismissedLabelSuggestionsRef = useRef<Record<string, true>>(dismissedLabelSuggestions);
  dismissedLabelSuggestionsRef.current = dismissedLabelSuggestions;

  // Reply, Compose & Undo-Send Hold
  const [replyDraft, setReplyDraft] = useState<ActiveReplyDraft | null>(null);
  const [composeOpen, setComposeOpen] = useState(false);
  const [composeDraft, setComposeDraft] = useState<ComposeNewEmailDraft>(() =>
    emptyComposeDraft('')
  );
  const [pendingSends, setPendingSends] = useState<PendingUndoSend[]>([]);
  const pendingSendTimersRef = useRef<
    Map<string, { timer: ReturnType<typeof setTimeout>; restore: () => void }>
  >(new Map());

  // Calendar State
  const [calendars, setCalendars] = useState<CalendarItem[]>([]);
  const [calendarEvents, setCalendarEvents] = useState<CalendarEvent[]>([]);
  const [calendarSpan, setCalendarSpanState] = useState<CalendarSpan>('week');
  const [calendarAnchorDate, setCalendarAnchorDate] = useState<string>(() =>
    formatIsoDate(new Date())
  );
  const [hiddenCalendarIds, setHiddenCalendarIds] = useState<string[]>([]);
  const [calendarSets, setCalendarSets] = useState<CalendarSet[]>(() => {
    if (!persistSession) return DEFAULT_CALENDAR_SETS;
    const stored = loadStoredJson<CalendarSet[] | null>(APP_STORAGE_KEYS.calendarSets, null);
    return Array.isArray(stored) && stored.length > 0 ? stored : DEFAULT_CALENDAR_SETS;
  });
  const hasCustomCalendarSetsRef = useRef<boolean>(
    persistSession && Boolean(safeStorageGet(APP_STORAGE_KEYS.calendarSets))
  );
  const [selectedEventId, setSelectedEventId] = useState<string | null>(null);
  const [eventForm, setEventForm] = useState<EventFormState | null>(null);
  const [freeTimes, setFreeTimes] = useState<FreeTimesResult | null>(null);

  // Tasks & Projects State
  const [tasksView, setTasksViewState] = useState<TasksViewMode>('tree');
  const [todayTasks, setTodayTasks] = useState<TodoTask[]>([]);
  const [allTasks, setAllTasks] = useState<TodoTask[]>([]);
  const [taskPile, setTaskPile] = useState<TodoTask[]>([]);
  const [projects, setProjects] = useState<Project[]>([]);
  const [projectDetails, setProjectDetails] = useState<Record<number, ProjectDetail>>({});
  const [looseSteps, setLooseSteps] = useState<ProjectStep[]>([]);
  const [stepLabels, setStepLabels] = useState<Record<number, string>>({});
  const [selectedProjectId, setSelectedProjectId] = useState<number | null>(null);
  const [flowAxis, setFlowAxisState] = useState<FlowAxis>('horizontal');
  const [selectedStepId, setSelectedStepId] = useState<number | null>(null);
  const [openStages, setOpenStages] = useState<Record<string, boolean>>({});
  const [tableSort, setTableSort] = useState<TableSortField>('treeOrder');
  const [tableSortDir, setTableSortDir] = useState<'asc' | 'desc'>('asc');
  const [tableScope, setTableScope] = useState<TableScope>('project');
  const [tableStatusFilter, setTableStatusFilter] = useState<StepStanding | 'all'>('all');
  const [tableHideDone, setTableHideDone] = useState(false);
  const [stickyNote, setStickyNote] = useState<StickyNote | null>(null);

  // Settings, Profile, Accounts, Snippets & Overlays
  const [preferences, setPreferences] = useState<Preferences>(DEFAULT_PREFERENCES);
  const [appearance, setAppearance] = useState<AppearanceSettings>(DEFAULT_APPEARANCE);
  const [uiSettings, setUiSettings] = useState<UiPersistenceSettings>(DEFAULT_UI_SETTINGS);
  const [voiceProfile, setVoiceProfile] = useState<VoiceProfile>(DEFAULT_VOICE_PROFILE);
  const [profileConfigured, setProfileConfigured] = useState(true);
  const [accountsMeta, setAccountsMeta] = useState<AccountsListResponse | null>(null);
  const [snippets, setSnippets] = useState<ReplySnippet[]>(() => {
    if (!persistSession) return DEFAULT_SNIPPETS;
    const stored = loadStoredJson<ReplySnippet[] | null>(APP_STORAGE_KEYS.replySnippets, null);
    return Array.isArray(stored) ? stored : DEFAULT_SNIPPETS;
  });
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [settingsTab, setSettingsTab] = useState<AppSettingsTab>('general');
  const [commandBarOpen, setCommandBarOpen] = useState(false);
  const [shortcutsOpen, setShortcutsOpen] = useState(false);
  const [accountsModalOpen, setAccountsModalOpen] = useState(false);
  const [linkWarning, setLinkWarning] = useState<LinkWarning | null>(null);
  const [paneWidths, setPaneWidths] = useState<StoredPaneWidths>(() => loadPaneWidths());

  // v0.14.3 FTUE Onboarding Studio, AI Connections/Routing/Health, Native Google OAuth, Writing Tones/Voice & Windows Updater
  const [ftueState, setFtueState] = useState<FTUEState | null>(null);
  const [ftueOpen, setFtueOpen] = useState(false);
  const [ftueReplay, setFtueReplay] = useState(false);
  const [isDemoPlatformFlag, setIsDemoPlatformFlag] = useState(false);
  const [platformAppVersion, setPlatformAppVersion] = useState<string | null>(null);
  const ftueAutoCheckedRef = useRef(false);

  const [aiConnections, setAiConnections] = useState<AIConnection[]>([]);
  const [aiRouting, setAiRoutingState] = useState<AIRoutingPayload | null>(null);
  const [aiPresets, setAiPresets] = useState<AIConnectionPreset[]>([]);
  const [aiSubscriptionPresets, setAiSubscriptionPresets] = useState<AISubscriptionPreset[]>([]);
  const [aiSubscriptions, setAiSubscriptions] = useState<AISubscriptionInfo[]>([]);
  const [aiOnDeviceAvailable, setAiOnDeviceAvailable] = useState(true);
  const [aiGeminiOAuth, setAiGeminiOAuth] = useState(DEFAULT_GEMINI_OAUTH);
  const [aiHealth, setAiHealth] = useState<AIHealthGetResult | null>(null);
  const [geminiOAuthProgress, setGeminiOAuthProgress] =
    useState<GeminiOAuthProgressEvent | null>(null);

  const [gmailOAuthProgress, setGmailOAuthProgress] =
    useState<GmailOAuthProgressEvent | null>(null);
  const [nativeGmailAccounts, setNativeGmailAccounts] =
    useState<GmailListNativeResult | null>(null);

  const [writingTones, setWritingTones] = useState<WritingToneStarter[]>([]);
  const [activeWriterOverride, setActiveWriterOverride] = useState<WriterOverride | null>(null);
  const [voiceSamples, setVoiceSamples] = useState<string[]>([]);

  const [updateState, setUpdateState] = useState<UpdateCheckResult>(DEFAULT_UPDATE_STATE);
  const [isCheckingUpdates, setIsCheckingUpdates] = useState(false);
  const [isWindowMaximized, setIsWindowMaximized] = useState(false);
  const notifiedUpdateVersionRef = useRef<string | null>(null);

  // Toasts (AppModel.swift:102-127 — max 2 visible, Ctrl+Z triggers newest undoable toast)
  const [toasts, setToasts] = useState<ToastItem[]>([]);
  const toastIdCounterRef = useRef(1);
  const toastActionsRef = useRef<Map<number, () => void>>(new Map());
  const toastExtrasRef = useRef<Map<number, () => void>>(new Map());
  const toastTimersRef = useRef<Map<number, ReturnType<typeof setTimeout>>>(new Map());

  const dismissToast = useCallback((id: number) => {
    const timer = toastTimersRef.current.get(id);
    if (timer) {
      clearTimeout(timer);
      toastTimersRef.current.delete(id);
    }
    toastActionsRef.current.delete(id);
    toastExtrasRef.current.delete(id);
    setToasts((prev) => prev.filter((t) => t.id !== id));
  }, []);

  const pushToast = useCallback(
    (opts: PushToastOptions): number => {
      const id = toastIdCounterRef.current;
      toastIdCounterRef.current += 1;
      const durationMs = opts.durationMs ?? (opts.action ? 7000 : 2600);
      const item: ToastItem = {
        id,
        text: opts.text,
        tone: opts.tone ?? 'note',
        action: opts.action,
        extra: opts.extra,
        durationMs,
        createdAt: Date.now(),
        countdown: opts.countdown,
        offer: opts.offer,
      };
      if (opts.onAction) toastActionsRef.current.set(id, opts.onAction);
      if (opts.onExtra) toastExtrasRef.current.set(id, opts.onExtra);

      setToasts((prev) => {
        // Quiet toasts (without an action button) replace prior quiet toasts cleanly.
        const filtered = opts.action ? prev : prev.filter((t) => Boolean(t.action));
        return [...filtered, item];
      });

      const timer = setTimeout(() => {
        dismissToast(id);
      }, durationMs);
      toastTimersRef.current.set(id, timer);
      return id;
    },
    [dismissToast]
  );

  const triggerToastAction = useCallback(
    (id: number) => {
      const fn = toastActionsRef.current.get(id);
      dismissToast(id);
      fn?.();
    },
    [dismissToast]
  );

  const triggerToastExtra = useCallback(
    (id: number) => {
      const fn = toastExtrasRef.current.get(id);
      dismissToast(id);
      fn?.();
    },
    [dismissToast]
  );

  const undoNewestToast = useCallback((): boolean => {
    for (let i = toasts.length - 1; i >= 0; i -= 1) {
      const item = toasts[i];
      if (item.action && !item.offer && toastActionsRef.current.has(item.id)) {
        triggerToastAction(item.id);
        return true;
      }
    }
    return false;
  }, [toasts, triggerToastAction]);

  const visibleToasts = useMemo(() => toasts.slice(-2).reverse(), [toasts]);
  const hasUndoableToast = useMemo(
    () => toasts.some((t) => Boolean(t.action) && !t.offer),
    [toasts]
  );

  // Cleanup all timers on unmount
  useEffect(() => {
    return () => {
      for (const t of toastTimersRef.current.values()) clearTimeout(t);
      toastTimersRef.current.clear();
      for (const p of pendingSendTimersRef.current.values()) clearTimeout(p.timer);
      pendingSendTimersRef.current.clear();
    };
  }, []);

  // Refs for race-free async callbacks, undo closures, and cross-window sticky sync
  const bootstrapRunIdRef = useRef(0);
  const readyPushRunIdRef = useRef<number | null>(null);
  const readyFetchGenRef = useRef(0);
  const hasBootstrappedOnceRef = useRef(false);
  const composeOpenRef = useRef(composeOpen);
  composeOpenRef.current = composeOpen;
  const composeDirtyRef = useRef(false);
  const selectThreadSeqRef = useRef(0);
  const searchSeqRef = useRef(0);
  const openThreadKeyRef = useRef<string | null>(openThreadKey);
  openThreadKeyRef.current = openThreadKey;
  const openThreadDetailRef = useRef<ThreadDetailResponse | null>(openThreadDetail);
  openThreadDetailRef.current = openThreadDetail;
  const mailRowsRef = useRef<InboxRow[]>(mailRows);
  mailRowsRef.current = mailRows;
  const snoozedRowsRef = useRef<InboxRow[]>(snoozedRows);
  snoozedRowsRef.current = snoozedRows;
  const archivedRowsRef = useRef<InboxRow[]>(archivedRows);
  archivedRowsRef.current = archivedRows;
  const remoteSearchRowsRef = useRef<InboxRow[] | null>(remoteSearchRows);
  remoteSearchRowsRef.current = remoteSearchRows;
  const userLabelsRef = useRef<MailLabel[]>(userLabels);
  userLabelsRef.current = userLabels;
  const userLabelCountsRef = useRef<Record<string, number>>(userLabelCounts);
  userLabelCountsRef.current = userLabelCounts;
  const userLabelUnreadCountsRef = useRef<Record<string, number>>(userLabelUnreadCounts);
  userLabelUnreadCountsRef.current = userLabelUnreadCounts;
  const activeUserLabelKeyRef = useRef<string | null>(activeUserLabelKey);
  activeUserLabelKeyRef.current = activeUserLabelKey;
  const userLabelRowsRef = useRef<Record<string, InboxRow[]>>(userLabelRows);
  userLabelRowsRef.current = userLabelRows;
  const labelFetchSeqRef = useRef(0);
  const mailFilterRef = useRef<MailFilter>(mailFilter);
  mailFilterRef.current = mailFilter;
  const scheduledSendsRef = useRef<ScheduledSend[]>(scheduledSends);
  scheduledSendsRef.current = scheduledSends;
  const calendarEventsRef = useRef<CalendarEvent[]>(calendarEvents);
  calendarEventsRef.current = calendarEvents;
  const todayTasksRef = useRef<TodoTask[]>(todayTasks);
  todayTasksRef.current = todayTasks;
  const allTasksRef = useRef<TodoTask[]>(allTasks);
  allTasksRef.current = allTasks;
  const parkedDraftsRef = useRef<Record<string, ParkedDraft>>(parkedDrafts);
  parkedDraftsRef.current = parkedDrafts;
  const stickyNoteRef = useRef<StickyNote | null>(stickyNote);
  stickyNoteRef.current = stickyNote;
  const preferencesRef = useRef<Preferences>(preferences);
  preferencesRef.current = preferences;
  const accountsRef = useRef<MailAccount[]>(accounts);
  accountsRef.current = accounts;
  const activeWriterOverrideRef = useRef<WriterOverride | null>(activeWriterOverride);
  activeWriterOverrideRef.current = activeWriterOverride;
  const activePlaceRef = useRef<AppPlace>(activePlace);
  activePlaceRef.current = activePlace;
  const remoteImagesLoadedRef = useRef<Record<string, boolean>>(remoteImagesLoadedByThread);
  remoteImagesLoadedRef.current = remoteImagesLoadedByThread;
  const stickyChannelOriginRef = useRef(
    `app-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`
  );
  const stickyChannelRef = useRef<BroadcastChannel | null>(null);

  // MARK: - Snapshot Application Helpers

  const applyMailSnapshot = useCallback(
    (snap: {
      rows: InboxRow[];
      snoozed: InboxRow[];
      archived: InboxRow[] | null;
      accounts: MailAccount[];
      contacts: MailAddress[] | null;
      engine: EngineStatus;
      lastSync: string | null;
      accountErrors: Record<string, string>;
      olderNotFetched: number;
      followUps: Record<string, FollowUp>;
      labels?: MailLabel[];
      labelCounts?: Record<string, number>;
      labelUnreadCounts?: Record<string, number>;
    }) => {
      const normalizedRows = snap.rows.map(normalizeInboxRowLabels);
      const normalizedSnoozed = snap.snoozed.map(normalizeInboxRowLabels);
      const normalizedArchived = snap.archived !== null ? snap.archived.map(normalizeInboxRowLabels) : null;
      setMailRows(normalizedRows);
      setSnoozedRows(normalizedSnoozed);
      if (normalizedArchived !== null) setArchivedRows(normalizedArchived);
      setAccounts(snap.accounts);
      if (snap.contacts !== null) setContacts(snap.contacts);
      setEngineStatus(snap.engine);
      setLastMailSync(snap.lastSync);
      setAccountErrors(snap.accountErrors);
      setOlderNotFetched(snap.olderNotFetched);
      setFollowUps(snap.followUps);
      if (Array.isArray(snap.labels)) {
        setUserLabels(sortMailLabels(snap.labels));
      }
      const allKnownRows = [
        ...normalizedRows,
        ...normalizedSnoozed,
        ...(normalizedArchived ?? archivedRowsRef.current),
      ];
      if (snap.labelCounts !== undefined) {
        setUserLabelCounts(snap.labelCounts);
      } else if (Array.isArray(snap.labels)) {
        setUserLabelCounts(computeTotalCountsFromRows(allKnownRows));
      }
      if (snap.labelUnreadCounts !== undefined) {
        setUserLabelUnreadCounts(snap.labelUnreadCounts);
      } else if (Array.isArray(snap.labels)) {
        setUserLabelUnreadCounts(computeUnreadCountsFromRows(allKnownRows));
      }
    },
    []
  );

  const applyProjectsSnapshot = useCallback(
    (snap: {
      projects: Project[];
      details: Record<string, ProjectDetail>;
      loose: ProjectStep[];
      labels: Record<string, string>;
      defaultDirection: FlowAxis;
    }) => {
      setProjects(snap.projects);
      const numericDetails: Record<number, ProjectDetail> = {};
      for (const [k, v] of Object.entries(snap.details)) {
        const num = Number(k);
        if (Number.isInteger(num)) numericDetails[num] = v;
      }
      setProjectDetails(numericDetails);
      setLooseSteps(snap.loose);
      const numericLabels: Record<number, string> = {};
      for (const [k, v] of Object.entries(snap.labels)) {
        const num = Number(k);
        if (Number.isInteger(num)) numericLabels[num] = v;
      }
      setStepLabels(numericLabels);
      setSelectedProjectId((prev) => {
        if (prev !== null && snap.projects.some((p) => p.id === prev)) return prev;
        return snap.projects.find((p) => p.status === 'active')?.id ?? snap.projects[0]?.id ?? null;
      });
    },
    []
  );

  // MARK: - Bootstrap & Live Event Subscriptions

  useEffect(() => {
    let active = true;
    let prevStatusReady = false;
    let lastKnownMode: BridgeConnectionMode = client.mode;
    let lastKnownPid: number | null = client.bridgePid ?? client.bridgeStatus?.pid ?? null;
    let sawBridgeDisconnect = false;

    const applySettingsBundle = (settingsRes: {
      preferences: Preferences;
      appearance: AppearanceSettings;
      ui: UiPersistenceSettings;
    }): void => {
      setPreferences(settingsRes.preferences);
      setAppearance(settingsRes.appearance);
      setUiSettings(settingsRes.ui);
      setFlowAxisState(
        settingsRes.preferences.treeDirection === 'vertical' ? 'vertical' : 'horizontal'
      );
      setTableSort(settingsRes.preferences.tableSort);

      // Opening place (honor 'lastUsed' + never trap user on hidden Home/Calendar/Tasks!)
      const storedPlace = readSession(APP_STORAGE_KEYS.lastPlace) as AppPlace | null;
      const wantedPlace: AppPlace =
        settingsRes.preferences.opensOn === 'lastUsed'
          ? storedPlace === 'home' ||
            storedPlace === 'mail' ||
            storedPlace === 'calendar' ||
            storedPlace === 'tasks'
            ? storedPlace
            : 'home'
          : settingsRes.preferences.opensOn;
      const safePlace: AppPlace =
        wantedPlace === 'home' && !settingsRes.ui.homeShown
          ? 'mail'
          : wantedPlace === 'calendar' && !settingsRes.preferences.showsCalendar
            ? 'mail'
            : wantedPlace === 'tasks' && !settingsRes.preferences.showsTasks
              ? 'mail'
              : wantedPlace;
      setActivePlaceState(safePlace);

      // Tasks opening view
      const storedTasksView = readSession(APP_STORAGE_KEYS.lastTasksView) as TasksViewMode | null;
      if (settingsRes.preferences.tasksOpenOn === 'lastUsed') {
        if (
          storedTasksView === 'tree' ||
          storedTasksView === 'board' ||
          storedTasksView === 'table'
        ) {
          setTasksViewState(storedTasksView);
        }
      } else {
        setTasksViewState(settingsRes.preferences.tasksOpenOn);
      }

      // Mail opening filter (only restore standard inbox filters, never transient views like scheduled/archived)
      const storedMailFilter = readSession(APP_STORAGE_KEYS.lastMailFilter) as MailFilter | null;
      if (settingsRes.preferences.openingFilter === 'lastUsed') {
        if (
          storedMailFilter === 'all' ||
          storedMailFilter === 'left' ||
          storedMailFilter === 'needsYou' ||
          storedMailFilter === 'unread' ||
          storedMailFilter === 'important' ||
          storedMailFilter === 'starred'
        ) {
          setMailFilterState(storedMailFilter);
        }
      } else {
        setMailFilterState(settingsRes.preferences.openingFilter);
      }

      // Calendar opening span
      const storedSpan = readSession(APP_STORAGE_KEYS.lastCalendarSpan) as CalendarSpan | null;
      if (settingsRes.preferences.calendarOpensOn === 'lastUsed') {
        if (
          storedSpan === 'day' ||
          storedSpan === 'threeDay' ||
          storedSpan === 'week' ||
          storedSpan === 'month'
        ) {
          setCalendarSpanState(storedSpan);
        }
      } else {
        setCalendarSpanState(settingsRes.preferences.calendarOpensOn);
      }

      // Bulk fold preference
      if (settingsRes.preferences.receiptsStartOpen === 'open') {
        setBulkFolded(false);
      } else if (settingsRes.preferences.receiptsStartOpen === 'folded') {
        setBulkFolded(true);
      } else {
        const storedFolded = readSession(APP_STORAGE_KEYS.lastBulkFolded);
        if (storedFolded === 'false') setBulkFolded(false);
        else if (storedFolded === 'true') setBulkFolded(true);
      }
    };

    const resetTransportViewState = (): void => {
      // Invalidate outstanding thread/search/ready fetches and clear transport-specific view state
      // when switching between Live and Demo modes so real messages never bleed into Demo Mode.
      selectThreadSeqRef.current += 1;
      searchSeqRef.current += 1;
      readyFetchGenRef.current += 1;
      hasBootstrappedOnceRef.current = false;
      composeDirtyRef.current = false;
      openThreadKeyRef.current = null;
      openThreadDetailRef.current = null;
      setOpenThreadKey(null);
      setOpenThreadDetail(null);
      setLoadingThread(false);
      setSelectedMailKey(null);
      setRemoteSearchRows(null);
      setIsSearchingRemote(false);
      setReplyDraft(null);
      setActiveReadingPane('none');
      setDonePromptThreadKey(null);
      setComposeOpen(false);
      setSyncingOnReady(false);
    };

    const bootstrap = async (opts?: { preserveDrafts?: boolean }): Promise<void> => {
      const runId = ++bootstrapRunIdRef.current;
      readyFetchGenRef.current += 1;
      setSyncingOnReady(false);
      setIsBootstrapping(true);
      setLastError(null);
      const shouldPreserveDrafts =
        Boolean(opts?.preserveDrafts) || hasBootstrappedOnceRef.current;
      try {
        const helloRes = await client.connect();
        if (!active || runId !== bootstrapRunIdRef.current) return;
        setHello(helloRes);
        setBridgeMode(client.mode);
        setBridgeConnectionState(client.connectionState);
        setBridgeStatus(client.bridgeStatus);
        lastKnownMode = client.mode;
        if (client.bridgePid !== null) {
          lastKnownPid = client.bridgePid;
        } else if (client.bridgeStatus?.pid != null) {
          lastKnownPid = client.bridgeStatus.pid;
        }

        if (isTodoBarScope) {
          // Floating To-Do Bar only bootstraps tasks, projects, sticky note, and settings (UX-019).
          const [syncRes, tasksSnap, projectsSnap, stickyRes, settingsRes] = await Promise.all([
            client.system.status(),
            client.tasks.snapshot({ includeDone: true }),
            client.projects.snapshot(false),
            client.tasks.stickyGet(),
            client.settings.get(),
          ]);
          if (!active || runId !== bootstrapRunIdRef.current) return;
          const supersededByReadyPush =
            readyPushRunIdRef.current === runId && !syncRes.ready;
          if (supersededByReadyPush) {
            prevStatusReady = true;
          } else {
            prevStatusReady = Boolean(syncRes.ready);
            setStatus(syncRes);
          }
          setTodayTasks(tasksSnap.today);
          setAllTasks(tasksSnap.all);
          setTaskPile(tasksSnap.pile ?? []);
          applyProjectsSnapshot(projectsSnap);
          stickyNoteRef.current = stickyRes;
          setStickyNote(stickyRes);
          applySettingsBundle(settingsRes);
          return;
        }

        const [
          syncRes,
          mailSnap,
          scheduledRes,
          draftsRes,
          calSnap,
          tasksSnap,
          projectsSnap,
          stickyRes,
          settingsRes,
          profileRes,
          accountsRes,
          aiListRes,
          aiPresetsRes,
          aiHealthRes,
          aiSubsRes,
          ftueRes,
          tonesRes,
          nativeGmailRes,
          bridgeSnippetsRes,
          bridgeCalSetsRes,
          updaterStateRes,
          platInfoRes,
        ] = await Promise.all([
          client.system.status(),
          client.mail.snapshot({ includeArchived: true, includeContacts: true }),
          client.mail.scheduledList(),
          client.mail.draftsList(),
          client.calendar.snapshot(),
          client.tasks.snapshot({ includeDone: true }),
          client.projects.snapshot(false),
          client.tasks.stickyGet(),
          client.settings.get(),
          client.profile.get(),
          client.accounts.list(),
          client.ai.connections.list().catch(() => null),
          client.ai.connections.presets().catch(() => null),
          client.ai.health.get().catch(() => null),
          client.ai.subscriptions.detect().catch(() => null),
          client.ftue.get().catch(() => null),
          client.writing.tones().catch(() => null),
          client.accounts.gmail.listNative().catch(() => null),
          client.writing.snippets.list().catch(() => null),
          client.calendar.sets.list().catch(() => null),
          client.updates.getState().catch(() => null),
          typeof window !== 'undefined' &&
          window.woozy?.platform &&
          typeof window.woozy.platform !== 'string' &&
          typeof window.woozy.platform.getPlatformInfo === 'function'
            ? window.woozy.platform.getPlatformInfo().catch(() => null)
            : Promise.resolve(null),
        ]);

        if (!active || runId !== bootstrapRunIdRef.current) return;
        const supersededByReadyPush =
          readyPushRunIdRef.current === runId && !syncRes.ready;
        if (supersededByReadyPush) {
          prevStatusReady = true;
        } else {
          prevStatusReady = Boolean(syncRes.ready);
          setStatus(syncRes);
          applyMailSnapshot(mailSnap);
        }
        setScheduledSends(scheduledRes.items);
        const initialReplies = draftsRes.drafts.replies ?? {};
        if (shouldPreserveDrafts && Object.keys(parkedDraftsRef.current).length > 0) {
          const mergedReplies = { ...initialReplies, ...parkedDraftsRef.current };
          parkedDraftsRef.current = mergedReplies;
          setParkedDrafts(mergedReplies);
        } else {
          parkedDraftsRef.current = initialReplies;
          setParkedDrafts(initialReplies);
        }
        const preserveCompose =
          shouldPreserveDrafts || composeOpenRef.current || composeDirtyRef.current;
        if (!preserveCompose) {
          if (draftsRes.drafts.newEmail) {
            setComposeDraft(draftsRes.drafts.newEmail);
          } else if (!supersededByReadyPush && mailSnap.accounts[0]) {
            setComposeDraft(emptyComposeDraft(mailSnap.accounts[0].id));
          }
        }
        hasBootstrappedOnceRef.current = true;

        if (!supersededByReadyPush) {
          setCalendars(calSnap.calendars);
          setCalendarEvents(calSnap.events);
          setHiddenCalendarIds(calSnap.hiddenCalendarIds);
          if (
            !hasCustomCalendarSetsRef.current &&
            helloRes.mode === 'live' &&
            bridgeCalSetsRes &&
            Array.isArray(bridgeCalSetsRes.sets) &&
            bridgeCalSetsRes.sets.length > 0 &&
            bridgeCalSetsRes.sets.some((cs) =>
              cs.shownIds.some((id) => calSnap.calendars.some((c) => c.id === id))
            )
          ) {
            setCalendarSets(bridgeCalSetsRes.sets);
          } else if (!hasCustomCalendarSetsRef.current && calSnap.calendars.length > 0) {
            setCalendarSets(deriveDefaultCalendarSets(calSnap.calendars));
          }
        }

        setTodayTasks(tasksSnap.today);
        setAllTasks(tasksSnap.all);
        setTaskPile(tasksSnap.pile ?? []);
        applyProjectsSnapshot(projectsSnap);
        stickyNoteRef.current = stickyRes;
        setStickyNote(stickyRes);

        applySettingsBundle(settingsRes);

        setVoiceProfile(profileRes.profile);
        setProfileConfigured(profileRes.isConfigured);
        if (Array.isArray(profileRes.voiceSamples)) {
          setVoiceSamples(profileRes.voiceSamples);
        }
        if (!supersededByReadyPush) {
          setAccountsMeta(accountsRes);
        }

        if (aiListRes) {
          setAiConnections(aiListRes.connections);
          setAiRoutingState(aiListRes.routing);
          setAiGeminiOAuth(aiListRes.geminiOAuth);
        }
        if (aiPresetsRes) {
          setAiPresets(aiPresetsRes.presets);
          setAiSubscriptionPresets(aiPresetsRes.subscriptions);
        }
        if (aiHealthRes) {
          setAiHealth(aiHealthRes);
        }
        if (aiSubsRes) {
          setAiSubscriptions(aiSubsRes.subscriptions);
          setAiOnDeviceAvailable(aiSubsRes.onDevice.available);
        }
        const resolvedFtue = ftueRes ?? settingsRes.ftue ?? null;
        if (resolvedFtue) {
          setFtueState(resolvedFtue);
        }
        if (tonesRes && Array.isArray(tonesRes.tones)) {
          setWritingTones(tonesRes.tones);
        }
        if (nativeGmailRes) {
          setNativeGmailAccounts(nativeGmailRes);
        }
        if (
          bridgeSnippetsRes &&
          Array.isArray(bridgeSnippetsRes.snippets) &&
          bridgeSnippetsRes.snippets.length > 0 &&
          !readSession(APP_STORAGE_KEYS.replySnippets)
        ) {
          if (helloRes.mode === 'live') {
            setSnippets(bridgeSnippetsRes.snippets);
          } else {
            const seen = new Set(DEFAULT_SNIPPETS.map((s) => s.shortcut || s.name.toLowerCase()));
            const merged = [
              ...DEFAULT_SNIPPETS,
              ...bridgeSnippetsRes.snippets.filter(
                (s) => !seen.has(s.shortcut || s.name.toLowerCase())
              ),
            ];
            setSnippets(merged);
          }
        }
        if (updaterStateRes) {
          setUpdateState(updaterStateRes);
        }
        if (platInfoRes) {
          setIsDemoPlatformFlag(Boolean(platInfoRes.isDemoFlag));
          if (platInfoRes.appVersion) {
            setPlatformAppVersion(platInfoRes.appVersion);
          }
        }
      } catch (err) {
        if (!active || runId !== bootstrapRunIdRef.current) return;
        setLastError(err instanceof Error ? err.message : String(err));
      } finally {
        if (active && runId === bootstrapRunIdRef.current) setIsBootstrapping(false);
      }
    };

    bootstrapFnRef.current = bootstrap;
    void bootstrap();

    // Track live bridge mode/status/PID and re-bootstrap on ANY mode transition or crash recovery.
    const unsubConn = client.onConnectionChange((snap) => {
      if (!active) return;
      const modeChanged = lastKnownMode !== snap.mode;
      const upgradedToElectron = lastKnownMode === 'demo' && snap.mode === 'electron';
      lastKnownMode = snap.mode;
      setBridgeMode(snap.mode);
      setBridgeConnectionState(snap.state);
      setBridgeStatus(snap.bridgeStatus);

      if (
        snap.state === 'reconnecting' ||
        snap.state === 'crashed' ||
        snap.bridgeStatus?.state === 'crashed'
      ) {
        sawBridgeDisconnect = true;
      }

      if (modeChanged) {
        if (upgradedToElectron) {
          ftueAutoCheckedRef.current = false;
        }
        sawBridgeDisconnect = false;
        prevStatusReady = false;
        resetTransportViewState();
        setIsBootstrapping(true);
        void bootstrap({ preserveDrafts: false });
        return;
      }

      if (snap.mode === 'electron' && snap.bridgeStatus?.state === 'ready') {
        const nextPid = snap.bridgePid ?? snap.bridgeStatus.pid ?? null;
        const pidChanged =
          nextPid !== null && lastKnownPid !== null && nextPid !== lastKnownPid;
        if (nextPid !== null) {
          lastKnownPid = nextPid;
        }
        if (pidChanged || sawBridgeDisconnect) {
          sawBridgeDisconnect = false;
          prevStatusReady = false;
          readyFetchGenRef.current += 1;
          setSyncingOnReady(false);
          void bootstrap({ preserveDrafts: true });
        }
      }
    });

    const unsubMail = isTodoBarScope
      ? () => {}
      : client.on('mail.updated', (ev) => {
          applyMailSnapshot(ev.snapshot);
          if (ev.reason === 'scheduled' || ev.scheduledCount) {
            void client.mail
              .scheduledList()
              .then((res) => {
                if (active) setScheduledSends(res.items);
              })
              .catch(() => {});
          }
          if (ev.reason === 'accounts') {
            void client.accounts
              .list()
              .then((res) => {
                if (!active) return;
                setAccountsMeta(res);
                // Preserve visible 0-thread accounts if an older bridge dropped them from mail.updated (Issue #8).
                const visibleFromMeta = res.accounts.filter((a) => !a.hidden).map((a) => a.account);
                if (visibleFromMeta.length > ev.snapshot.accounts.length) {
                  setAccounts(visibleFromMeta);
                }
              })
              .catch(() => {});
          }
          const currentOpenKey = openThreadKeyRef.current;
          if (currentOpenKey) {
            const seq = ++selectThreadSeqRef.current;
            const loadRemote =
              preferencesRef.current.remoteImages === 'load' ||
              Boolean(remoteImagesLoadedRef.current[currentOpenKey]);
            void client.mail
              .thread(currentOpenKey, {
                loadRemoteImages: loadRemote,
                blockTrackers: preferencesRef.current.blockTrackers,
                readBriefIfMissing: false,
              })
              .then((detail) => {
                if (
                  active &&
                  seq === selectThreadSeqRef.current &&
                  openThreadKeyRef.current === currentOpenKey
                ) {
                  setOpenThreadDetail(detail);
                }
              })
              .catch(() => {});
          }
        });

    const unsubCal = isTodoBarScope
      ? () => {}
      : client.on('calendar.updated', (ev) => {
          setCalendars(ev.snapshot.calendars);
          setCalendarEvents(ev.snapshot.events);
          setHiddenCalendarIds(ev.snapshot.hiddenCalendarIds);
          if (!hasCustomCalendarSetsRef.current && ev.snapshot.calendars.length > 0) {
            setCalendarSets(deriveDefaultCalendarSets(ev.snapshot.calendars));
          }
        });

    const unsubTasks = client.on('tasks.updated', (ev) => {
      setTodayTasks(ev.tasks.today);
      setTaskPile(ev.tasks.pile ?? []);
      // Issue #6 defense: if a push notification omitted done tasks (includeDone: false), preserve prior done tasks and re-sync.
      const pushIncludesDone = ev.tasks.all.some(
        (t) => t.status === 'done' || t.status === 'skipped'
      );
      if (pushIncludesDone) {
        setAllTasks(ev.tasks.all);
      } else {
        setAllTasks((prev) => {
          const incomingIds = new Set(ev.tasks.all.map((t) => t.id));
          const preservedDone = prev.filter(
            (t) => (t.status === 'done' || t.status === 'skipped') && !incomingIds.has(t.id)
          );
          return preservedDone.length > 0 ? [...ev.tasks.all, ...preservedDone] : ev.tasks.all;
        });
        void client.tasks
          .snapshot({ includeDone: true })
          .then((full) => {
            if (active) {
              setTodayTasks(full.today);
              setAllTasks(full.all);
              setTaskPile(full.pile ?? []);
            }
          })
          .catch(() => {});
      }
      applyProjectsSnapshot(ev.projects);
    });

    const applyIncomingStickySync = (ev: {
      scope: 'daily' | 'task';
      date: string | null;
      taskId: number | null;
      content?: string;
      timestamp?: string;
    }): void => {
      const cur = stickyNoteRef.current;
      if (!cur) return;
      const matchesDaily =
        ev.scope === 'daily' && cur.scope === 'daily' && (!ev.date || ev.date === cur.date);
      const matchesTask =
        ev.scope === 'task' && cur.scope === 'task' && ev.taskId !== null && ev.taskId === cur.taskId;
      if (!matchesDaily && !matchesTask) return;

      if (typeof ev.content === 'string') {
        const updated: StickyNote = {
          ...cur,
          content: ev.content,
          base: ev.content,
          updatedAt: ev.timestamp ?? new Date().toISOString(),
        };
        stickyNoteRef.current = updated;
        setStickyNote(updated);
      } else {
        void client.tasks
          .stickyGet({ date: cur.date, taskId: cur.taskId })
          .then((fresh) => {
            if (!active) return;
            stickyNoteRef.current = fresh;
            setStickyNote(fresh);
          })
          .catch(() => {});
      }
    };

    const unsubSticky = client.on('tasks.stickyUpdated', (ev) => {
      applyIncomingStickySync(ev);
    });

    const unsubSettings = client.on('settings.updated', (ev) => {
      if (!active || !ev.bundle) return;
      setPreferences(ev.bundle.preferences);
      setAppearance(ev.bundle.appearance);
      setUiSettings(ev.bundle.ui);
      if (ev.bundle.ftue) {
        setFtueState(ev.bundle.ftue);
      }
    });

    const unsubStatus = client.on('status.changed', (ev) => {
      const becameReady = !prevStatusReady && Boolean(ev.status.ready);
      prevStatusReady = Boolean(ev.status.ready);
      if (ev.status.ready) {
        readyPushRunIdRef.current = bootstrapRunIdRef.current;
      } else if (readyPushRunIdRef.current === bootstrapRunIdRef.current) {
        readyPushRunIdRef.current = null;
      }
      setStatus(ev.status);
      setEngineStatus(ev.status.engine);
      if (ev.status.aiHealthAlert !== undefined) {
        setAiHealth((prev) => ({
          states: prev?.states ?? {},
          activeAlert: ev.status.aiHealthAlert ?? null,
          brokenCount:
            typeof ev.status.brokenAiCount === 'number'
              ? ev.status.brokenAiCount
              : ev.status.aiHealthAlert
                ? Math.max(1, prev?.brokenCount ?? 0)
                : 0,
          engine: ev.status.engine,
        }));
      }
      if (becameReady && !isTodoBarScope) {
        const fetchGen = ++readyFetchGenRef.current;
        const expectedRunId = bootstrapRunIdRef.current;
        setSyncingOnReady(true);
        void Promise.all([
          client.mail.snapshot({ includeArchived: true, includeContacts: true }).catch(() => null),
          client.accounts.list().catch(() => null),
          client.calendar.snapshot().catch(() => null),
        ])
          .then(([mailSnap, accRes, calSnap]) => {
            if (
              !active ||
              fetchGen !== readyFetchGenRef.current ||
              expectedRunId !== bootstrapRunIdRef.current
            ) {
              return;
            }
            if (mailSnap) applyMailSnapshot(mailSnap);
            if (accRes) {
              setAccountsMeta(accRes);
              const visibleFromMeta = accRes.accounts
                .filter((a) => !a.hidden)
                .map((a) => a.account);
              if (visibleFromMeta.length > 0 || !mailSnap) {
                setAccounts(visibleFromMeta);
              }
            }
            if (calSnap) {
              setCalendars(calSnap.calendars);
              setCalendarEvents(calSnap.events);
              setHiddenCalendarIds(calSnap.hiddenCalendarIds);
            }
          })
          .finally(() => {
            if (active && fetchGen === readyFetchGenRef.current) {
              setSyncingOnReady(false);
            }
          });
      }
    });

    const unsubAiConfig = isTodoBarScope
      ? () => {}
      : client.on('ai.configChanged', (ev) => {
          if (!active) return;
          setAiRoutingState(ev.routing);
          if (ev.routing?.draftWriter) {
            setPreferences((prev) =>
              prev.draftWriter === ev.routing.draftWriter
                ? prev
                : { ...prev, draftWriter: ev.routing.draftWriter }
            );
          }
          void Promise.all([
            client.ai.connections.list().catch(() => null),
            client.ai.health.get().catch(() => null),
            client.ai.subscriptions.detect().catch(() => null),
          ]).then(([listRes, healthRes, subsRes]) => {
            if (!active) return;
            if (listRes) {
              setAiConnections(listRes.connections);
              setAiRoutingState(listRes.routing);
              setAiGeminiOAuth(listRes.geminiOAuth);
            }
            if (healthRes) setAiHealth(healthRes);
            if (subsRes) {
              setAiSubscriptions(subsRes.subscriptions);
              setAiOnDeviceAvailable(subsRes.onDevice.available);
            }
          });
        });

    const unsubAiHealth = isTodoBarScope
      ? () => {}
      : client.on('ai.healthChanged', (ev) => {
          if (!active || !ev.health) return;
          setAiHealth(ev.health);
          if (ev.health.engine) {
            setEngineStatus(ev.health.engine);
          }
        });

    const unsubGeminiProgress = isTodoBarScope
      ? () => {}
      : client.on('ai.geminiOAuthProgress', (ev) => {
          if (!active) return;
          setGeminiOAuthProgress(ev);
          if (ev.stage === 'completed') {
            void Promise.all([
              client.ai.connections.list().catch(() => null),
              client.ai.subscriptions.detect().catch(() => null),
              client.ai.health.get().catch(() => null),
            ]).then(([listRes, subsRes, healthRes]) => {
              if (!active) return;
              if (listRes) {
                setAiConnections(listRes.connections);
                setAiRoutingState(listRes.routing);
                setAiGeminiOAuth(listRes.geminiOAuth);
              }
              if (subsRes) {
                setAiSubscriptions(subsRes.subscriptions);
                setAiOnDeviceAvailable(subsRes.onDevice.available);
              }
              if (healthRes) setAiHealth(healthRes);
            });
          }
        });

    const unsubGmailProgress = isTodoBarScope
      ? () => {}
      : client.on('accounts.gmailOAuthProgress', (ev) => {
          if (!active) return;
          setGmailOAuthProgress(ev);
          if (ev.stage === 'completed') {
            void Promise.all([
              client.accounts.list().catch(() => null),
              client.accounts.gmail.listNative().catch(() => null),
              client.calendar
                .refresh()
                .then(() => client.calendar.snapshot())
                .catch(() => null),
            ]).then(([accRes, nativeRes, calSnap]) => {
              if (!active) return;
              if (accRes) {
                setAccountsMeta(accRes);
                setAccounts(accRes.accounts.filter((a) => !a.hidden).map((a) => a.account));
              }
              if (nativeRes) setNativeGmailAccounts(nativeRes);
              if (calSnap) {
                setCalendars(calSnap.calendars);
                setCalendarEvents(calSnap.events);
                setHiddenCalendarIds(calSnap.hiddenCalendarIds);
              }
            });
          }
        });

    const unsubUpdater = isTodoBarScope
      ? () => {}
      : client.updates.onStatusChange((next) => {
          if (active) setUpdateState(next);
        });

    // Cross-window sticky sync channel so daily journal edits sync immediately between Main Window and To-Do Bar even before Swift emits tasks.stickyUpdated (UX-014).
    let stickyChannel: BroadcastChannel | null = null;
    if (typeof BroadcastChannel !== 'undefined' && !isVitestEnv()) {
      try {
        stickyChannel = new BroadcastChannel(STICKY_SYNC_CHANNEL_NAME);
        stickyChannelRef.current = stickyChannel;
        stickyChannel.onmessage = (event: MessageEvent<StickyBroadcastPayload>) => {
          const data = event.data;
          if (!data || data.originId === stickyChannelOriginRef.current) return;
          applyIncomingStickySync({
            scope: data.scope,
            date: data.date,
            taskId: data.taskId,
            content: data.content,
            timestamp: data.updatedAt,
          });
        };
      } catch {
        stickyChannel = null;
      }
    }

    // Cross-window sync for persisted CalendarSets and Reply Snippets (UX-008)
    const onStorageSync = (event: StorageEvent): void => {
      if (event.key === APP_STORAGE_KEYS.calendarSets) {
        if (event.newValue) {
          try {
            const parsed = JSON.parse(event.newValue) as CalendarSet[];
            if (Array.isArray(parsed)) {
              hasCustomCalendarSetsRef.current = true;
              setCalendarSets(parsed);
            }
          } catch {
            // Ignore malformed JSON
          }
        }
      } else if (event.key === APP_STORAGE_KEYS.replySnippets) {
        if (event.newValue) {
          try {
            const parsed = JSON.parse(event.newValue) as ReplySnippet[];
            if (Array.isArray(parsed)) setSnippets(parsed);
          } catch {
            // Ignore malformed JSON
          }
        }
      }
    };
    if (typeof window !== 'undefined') {
      window.addEventListener('storage', onStorageSync);
    }

    return () => {
      active = false;
      if (bootstrapFnRef.current === bootstrap) {
        bootstrapFnRef.current = null;
      }
      unsubConn();
      unsubMail();
      unsubCal();
      unsubTasks();
      unsubSticky();
      unsubSettings();
      unsubStatus();
      unsubAiConfig();
      unsubAiHealth();
      unsubGeminiProgress();
      unsubGmailProgress();
      unsubUpdater();
      if (stickyChannel) {
        try {
          stickyChannel.close();
        } catch {
          // Ignore
        }
        stickyChannelRef.current = null;
      }
      if (typeof window !== 'undefined') {
        window.removeEventListener('storage', onStorageSync);
      }
    };
  }, [client, isTodoBarScope, applyMailSnapshot, applyProjectsSnapshot]);

  // Auto-open FTUE onboarding studio on first run when no accounts are configured and NOT in --demo mode (v0.14.3).
  const ftueCompleted = ftueState?.completed ?? preferences.ftueCompleted ?? false;
  useEffect(() => {
    if (ftueAutoCheckedRef.current || isBootstrapping || isTodoBarScope) return;
    const isDemoRun =
      bridgeMode === 'demo' ||
      hello?.mode === 'demo' ||
      status.mode === 'demo' ||
      isDemoPlatformFlag;
    if (isDemoRun) {
      ftueAutoCheckedRef.current = true;
      return;
    }
    // Wait for live Electron Swift bridge bootstrapLiveServices() before locking in FTUE auto-open decision.
    if (bridgeMode === 'electron' && (!status.ready || syncingOnReady)) {
      return;
    }
    ftueAutoCheckedRef.current = true;
    if (!ftueCompleted && accounts.length === 0 && (status.accountCount ?? 0) === 0) {
      setFtueReplay(false);
      setFtueOpen(true);
    }
  }, [
    isBootstrapping,
    isTodoBarScope,
    bridgeMode,
    hello?.mode,
    status.mode,
    status.ready,
    status.accountCount,
    syncingOnReady,
    isDemoPlatformFlag,
    ftueCompleted,
    accounts.length,
  ]);

  // Listen for Electron window maximize/restore transitions (`woozy:window:maximized-changed`).
  useEffect(() => {
    if (isTodoBarScope || typeof window === 'undefined') return;
    const controls = window.woozy?.windowControls;
    if (!controls) return;
    let alive = true;
    if (typeof controls.isMaximized === 'function') {
      void controls
        .isMaximized()
        .then((val) => {
          if (alive) setIsWindowMaximized(Boolean(val));
        })
        .catch(() => {});
    }
    const unsub = controls.onMaximizedChange?.((val) => {
      setIsWindowMaximized(Boolean(val));
    });
    return () => {
      alive = false;
      unsub?.();
    };
  }, [isTodoBarScope]);

  // Listen for legacy custom FTUE open events dispatched from nested triggers.
  useEffect(() => {
    if (isTodoBarScope || typeof window === 'undefined') return;
    const onOpenFtueEvent = (event: Event): void => {
      const detail = (event as CustomEvent<{ replay?: boolean } | null>).detail;
      setSettingsOpen(false);
      setFtueReplay(detail?.replay ?? true);
      setFtueOpen(true);
    };
    window.addEventListener('woozy:open-ftue', onOpenFtueEvent);
    return () => window.removeEventListener('woozy:open-ftue', onOpenFtueEvent);
  }, [isTodoBarScope]);

  // Honor preferences.refreshSeconds for read-only background mail polling & AI health refresh in Main Window (UX-006 #5).
  useEffect(() => {
    if (isTodoBarScope || isBootstrapping || isVitestEnv()) return;
    let alive = true;
    let inFlight = false;
    const secs = Math.max(30, Number(preferences.refreshSeconds) || 30);
    const id = setInterval(() => {
      if (!alive || inFlight) return;
      if (typeof navigator !== 'undefined' && navigator.onLine === false) return;
      inFlight = true;
      void Promise.all([
        client.mail.refresh().catch(() => {}),
        client.ai.health
          .get()
          .then((healthRes) => {
            if (alive) setAiHealth(healthRes);
          })
          .catch(() => {}),
      ]).finally(() => {
        inFlight = false;
      });
    }, secs * 1000);
    return () => {
      alive = false;
      clearInterval(id);
    };
  }, [client, isTodoBarScope, isBootstrapping, preferences.refreshSeconds]);

  // MARK: - Derived Selectors

  const promoAutoFoldEnabled = preferences.promoAutoFold ?? true;
  const smartAutoSortEnabled = preferences.smartAutoSort ?? true;
  const activeWritingTone: WritingTonePreset = preferences.writingTonePreset ?? 'warm-concise';
  const sentMailVoiceMatching = preferences.sentMailVoiceMatching ?? true;
  const voiceSampleCount = preferences.voiceSampleCount ?? 3;

  const aiHealthAlert = useMemo<AIHealthAlert | null>(
    () => aiHealth?.activeAlert ?? status.aiHealthAlert ?? null,
    [aiHealth, status.aiHealthAlert]
  );

  const brokenAiCount = useMemo<number>(() => {
    if (aiHealth) return aiHealth.brokenCount;
    if (typeof status.brokenAiCount === 'number') return status.brokenAiCount;
    return aiHealthAlert ? 1 : 0;
  }, [aiHealth, status.brokenAiCount, aiHealthAlert]);

  const aiConfig = useMemo<AIConfigSnapshot>(
    () => ({
      connections: aiConnections,
      routing: aiRouting,
      presets: aiPresets,
      subscriptionPresets: aiSubscriptionPresets,
      subscriptions: aiSubscriptions,
      onDeviceAvailable: aiOnDeviceAvailable,
      geminiOAuth: aiGeminiOAuth,
      health: aiHealth,
      activeAlert: aiHealthAlert,
      brokenCount: brokenAiCount,
    }),
    [
      aiConnections,
      aiRouting,
      aiPresets,
      aiSubscriptionPresets,
      aiSubscriptions,
      aiOnDeviceAvailable,
      aiGeminiOAuth,
      aiHealth,
      aiHealthAlert,
      brokenAiCount,
    ]
  );

  const currentAppVersion = useMemo(() => {
    if (updateState.currentVersion && updateState.currentVersion !== '0.10.0') {
      return updateState.currentVersion;
    }
    if (platformAppVersion && platformAppVersion !== '0.10.0') {
      return platformAppVersion;
    }
    return hello?.bridgeVersion ?? updateState.currentVersion ?? '0.14.3';
  }, [updateState.currentVersion, platformAppVersion, hello?.bridgeVersion]);

  const latestAppVersion = updateState.latestVersion ?? updateState.release?.version ?? null;
  const updateAvailableVersion = updateState.available ? latestAppVersion : null;
  const updateDownloadUrl =
    updateState.release?.downloadUrl ?? updateState.release?.releaseUrl ?? null;

  const needsYouCount = useMemo(
    () => mailRows.filter((r) => isRowNeedsYouLocal(r, promoAutoFoldEnabled)).length,
    [mailRows, promoAutoFoldEnabled]
  );

  const {
    looseEnds: foundLooseEnds,
    looseEndsLooking,
    looseEndsFailure,
    lookForLeft,
    keepLetGo,
  } = useLooseEnds(client, mailFilter === 'left', accounts.map((a) => a.id).join(' '), [
    mailRows,
    snoozedRows,
    scheduledSends,
    followUps,
  ]);

  // The bridge sorts; what was done here a moment ago counts at once.
  const looseEnds = useMemo<LooseEndsResponse | null>(() => {
    if (!foundLooseEnds) return null;
    const leaving = new Set<string>([
      ...snoozedRows.map((r) => r.id),
      ...scheduledSends.map((s) => s.threadKey ?? ''),
      ...pendingSends.map((p) => p.threadKey ?? ''),
    ]);
    const archived = new Set(archivedRows.map((r) => r.id));
    const inbox = new Map(mailRows.map((r) => [r.id, r]));
    const current = (rows: readonly InboxRow[]): InboxRow[] =>
      rows
        .filter((r) => !leaving.has(r.id))
        .map((r) => {
          const live = inbox.get(r.id);
          return live ? { ...live, followUp: r.followUp } : r;
        });
    return {
      ...foundLooseEnds,
      owed: current(foundLooseEnds.owed).filter((r) => !r.isHandled && !archived.has(r.id)),
      silent: current(foundLooseEnds.silent),
    };
  }, [foundLooseEnds, mailRows, snoozedRows, archivedRows, scheduledSends, pendingSends]);
  const looseEndsRef = useRef<LooseEndsResponse | null>(null);
  looseEndsRef.current = looseEnds;

  const filteredMailRows = useMemo(() => {
    const query = searchQuery.trim().toLowerCase();
    let base: InboxRow[];
    if (mailFilter === 'snoozed') {
      base = snoozedRows;
    } else if (mailFilter === 'archived') {
      base = archivedRows;
    } else if (mailFilter === 'left') {
      base = [...(looseEnds?.owed ?? []), ...(looseEnds?.silent ?? [])];
    } else if (mailFilter === 'sent') {
      base = mailRows.filter((r) => r.thread.isReplied || r.thread.messages.some((m) => m.isFromMe));
    } else if (mailFilter === 'scheduled') {
      const schedKeys = new Set(
        scheduledSends.map((s) => s.threadKey).filter((k): k is string => Boolean(k))
      );
      base = mailRows.filter((r) => schedKeys.has(r.id));
    } else {
      base = mailRows;
      if (mailFilter === 'needsYou') {
        base = base.filter((r) => isRowNeedsYouLocal(r, promoAutoFoldEnabled));
      } else if (mailFilter === 'unread') {
        base = base.filter((r) => r.thread.isUnread);
      } else if (mailFilter === 'important') {
        base = base.filter(
          (r) =>
            r.thread.isImportant ||
            r.importance === 'high' ||
            getFreshBriefLocal(r)?.importance === 'high' ||
            isRowNeedsYouLocal(r, promoAutoFoldEnabled)
        );
      } else if (mailFilter === 'starred') {
        base = base.filter((r) => r.thread.isStarred);
      }
    }

    if (accountFilter) {
      base = base.filter((r) => r.account.id === accountFilter);
    }

    if (query) {
      base = base.filter((r) => {
        const hay = `${r.thread.subject} ${r.brief?.ask ?? ''} ${r.thread.messages
          .map((m) => `${m.from.displayName} ${m.from.email} ${m.snippet}`)
          .join(' ')}`.toLowerCase();
        return query.split(/\s+/).every((term) => hay.includes(term));
      });
    }

    return base;
  }, [
    mailRows,
    snoozedRows,
    archivedRows,
    looseEnds,
    scheduledSends,
    mailFilter,
    accountFilter,
    searchQuery,
    promoAutoFoldEnabled,
  ]);

  const homeSnapshot = useMemo(() => {
    const activeHomeRows = mailRows.filter(
      (r) => r.thread.isStarred || (!r.thread.isBulk && !isRowPromoAutoFoldedLocal(r, promoAutoFoldEnabled))
    );
    const orderedHomeRows = smartAutoSortEnabled
      ? [...activeHomeRows].sort((a, b) => {
          const aHigh = (a.importance ?? getFreshBriefLocal(a)?.importance) === 'high' ? 1 : 0;
          const bHigh = (b.importance ?? getFreshBriefLocal(b)?.importance) === 'high' ? 1 : 0;
          return bHigh - aHigh;
        })
      : activeHomeRows;
    return buildHomeSnapshot({
      rows: orderedHomeRows,
      events: calendarEvents,
      hiddenCalendarIds,
      projects,
      todayTasks,
    });
  }, [
    mailRows,
    calendarEvents,
    hiddenCalendarIds,
    projects,
    todayTasks,
    promoAutoFoldEnabled,
    smartAutoSortEnabled,
  ]);

  const calendarAccounts = useMemo<CalendarAccount[]>(() => {
    const byEmail = new Map<string, CalendarAccount>();
    for (const cal of calendars) {
      const key = cal.accountEmail.toLowerCase();
      let group = byEmail.get(key);
      if (!group) {
        const acc = accounts.find((a) => a.email.toLowerCase() === key);
        group = {
          email: cal.accountEmail,
          label: acc?.label ?? cal.accountEmail,
          colorIndex: acc?.colorIndex ?? 0,
          calendars: [],
        };
        byEmail.set(key, group);
      }
      group.calendars.push(cal);
    }
    return Array.from(byEmail.values());
  }, [calendars, accounts]);

  const activeCalendarSetId = useMemo(() => {
    const hiddenSet = new Set(hiddenCalendarIds);
    const visible = new Set(calendars.map((c) => c.id).filter((id) => !hiddenSet.has(id)));
    for (const cs of calendarSets) {
      const knownShown = cs.shownIds.filter((id) => calendars.some((c) => c.id === id));
      if (knownShown.length > 0 && knownShown.length === visible.size && knownShown.every((id) => visible.has(id))) {
        return cs.id;
      }
    }
    return null;
  }, [calendars, hiddenCalendarIds, calendarSets]);

  const flowLayout = useMemo<FlowLayoutResult | null>(() => {
    if (selectedProjectId === null) return null;
    const detail = projectDetails[selectedProjectId];
    if (!detail) return null;
    const openStageList = Object.entries(openStages)
      .filter(([, open]) => open)
      .map(([id]) => id);
    return computeFlowLayoutResult(detail, {
      axis: flowAxis,
      labels: stepLabels,
      includeGeometry: true,
      availableWidth: 1120,
      openStages: openStageList,
    });
  }, [selectedProjectId, projectDetails, flowAxis, stepLabels, openStages]);

  const filteredMailRowsRef = useRef<InboxRow[]>(filteredMailRows);
  filteredMailRowsRef.current = filteredMailRows;

  // MARK: - Mail Actions (Optimistic + Rollback)

  // The two emails J reaches next, fetched while the open one is read, and the one just left: each shows whole the moment it
  // opens. The fetch on opening still runs and has the last word. Nothing here marks an email read or loads a picture.
  const threadsAheadRef = useRef<Map<string, { how: string; detail: ThreadDetailResponse }>>(new Map());
  /** How a thread's HTML would be prepared now: a change of the privacy settings makes what was fetched before unusable. */
  const threadOptions = useCallback(
    (threadKey: string): { loadRemoteImages: boolean; blockTrackers: boolean } => ({
      loadRemoteImages:
        preferencesRef.current.remoteImages === 'load' ||
        Boolean(remoteImagesLoadedRef.current[threadKey]),
      blockTrackers: preferencesRef.current.blockTrackers,
    }),
    []
  );
  const threadAhead = useCallback(
    (threadKey: string): ThreadDetailResponse | null => {
      const kept = threadsAheadRef.current.get(threadKey);
      if (!kept || kept.how !== JSON.stringify(threadOptions(threadKey))) return null;
      const row = filteredMailRowsRef.current.find((r) => r.id === threadKey);
      return row && row.thread.lastDate === kept.detail.row.thread.lastDate ? kept.detail : null;
    },
    [threadOptions]
  );
  const fetchThreadsAhead = useCallback(
    async (opened: ThreadDetailResponse, seq: number): Promise<void> => {
      const list = filteredMailRowsRef.current;
      const index = list.findIndex((r) => r.id === opened.row.id);
      if (index < 0) return;
      const keep = [index - 1, index + 1, index + 2].flatMap((at) => (list[at] ? [list[at].id] : []));
      const ahead: typeof threadsAheadRef.current = new Map();
      for (const key of keep) {
        const kept = threadsAheadRef.current.get(key);
        if (kept && threadAhead(key)) ahead.set(key, kept);
      }
      ahead.set(opened.row.id, { how: JSON.stringify(threadOptions(opened.row.id)), detail: opened });
      threadsAheadRef.current = ahead;
      for (const next of list.slice(index + 1, index + 3)) {
        if (seq !== selectThreadSeqRef.current) return;
        if (ahead.has(next.id)) continue;
        const options = threadOptions(next.id);
        try {
          const detail = await client.mail.thread(next.id, { ...options, readBriefIfMissing: false });
          ahead.set(next.id, {
            how: JSON.stringify(options),
            detail: { ...detail, row: normalizeInboxRowLabels(detail.row) },
          });
        } catch {
          // It is fetched again when it is opened, which is where a failure is worth saying.
        }
      }
    },
    [client, threadAhead, threadOptions]
  );

  const selectThread = useCallback(
    async (threadKey: string): Promise<void> => {
      const seq = ++selectThreadSeqRef.current;
      const ahead = threadAhead(threadKey);
      if (ahead) setOpenThreadDetail(ahead);
      openThreadKeyRef.current = threadKey;
      setOpenThreadKey(threadKey);
      setSelectedMailKey(threadKey);
      setActiveReadingPane('none');
      setDonePromptThreadKey(null);
      setLoadingThread(true);
      try {
        const loadRemote =
          preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[threadKey]);
        const detail = await client.mail.thread(threadKey, {
          loadRemoteImages: loadRemote,
          blockTrackers: preferences.blockTrackers,
          // Never wait for the model here: an email opens from what is stored, as on the Mac.
          readBriefIfMissing: false,
        });
        // UX-044: ignore stale responses if the user navigated to another thread while loading.
        if (seq !== selectThreadSeqRef.current) return;
        const normalizedDetail: ThreadDetailResponse = {
          ...detail,
          row: normalizeInboxRowLabels(detail.row),
        };
        setOpenThreadDetail(normalizedDetail);
        if (preferences.marksReadOnOpen && normalizedDetail.row.thread.isUnread) {
          const labelIds = normalizedDetail.row.thread.labelIds ?? [];
          const accId = normalizedDetail.row.account.id;
          setMailRows((prev) =>
            prev.map((r) =>
              r.id === threadKey ? { ...r, thread: { ...r.thread, isUnread: false } } : r
            )
          );
          setOpenThreadDetail((d) =>
            d && d.row.id === threadKey
              ? { ...d, row: { ...d.row, thread: { ...d.row.thread, isUnread: false } } }
              : d
          );
          if (labelIds.length > 0) {
            setUserLabelRows((prev) => {
              let changed = false;
              const next: Record<string, InboxRow[]> = {};
              for (const [k, rows] of Object.entries(prev)) {
                const updated = rows.map((r) => {
                  if (r.id === threadKey && r.thread.isUnread) {
                    changed = true;
                    return { ...r, thread: { ...r.thread, isUnread: false } };
                  }
                  return r;
                });
                next[k] = updated;
              }
              return changed ? next : prev;
            });
            setUserLabelUnreadCounts((prev) => {
              const next = { ...prev };
              for (const lid of labelIds) {
                const lkey = `${accId}/${lid}`;
                next[lkey] = Math.max(0, (next[lkey] ?? 0) - 1);
              }
              return next;
            });
          }
          void client.mail.markRead(threadKey);
        }
        if (!normalizedDetail.row.brief) {
          // Its brief is read next, ahead of the others, and shows when it is ready.
          void client.mail
            .thread(threadKey, {
              loadRemoteImages: loadRemote,
              blockTrackers: preferences.blockTrackers,
              readBriefIfMissing: true,
            })
            .then((withBrief) => {
              const brief = withBrief.row.brief;
              const kept = threadsAheadRef.current.get(threadKey);
              if (brief && kept) kept.detail = { ...kept.detail, row: { ...kept.detail.row, brief } };
              if (!brief || openThreadKeyRef.current !== threadKey) return;
              setOpenThreadDetail((d) =>
                d && d.row.id === threadKey ? { ...d, row: { ...d.row, brief } } : d
              );
            })
            .catch(() => {});
        }
        void fetchThreadsAhead(normalizedDetail, seq);
      } catch (err) {
        if (seq !== selectThreadSeqRef.current) return;
        pushToast({
          text: err instanceof Error ? err.message : 'Could not load thread.',
          tone: 'failed',
        });
      } finally {
        if (seq === selectThreadSeqRef.current) {
          setLoadingThread(false);
        }
      }
    },
    [
      client,
      preferences.marksReadOnOpen,
      preferences.blockTrackers,
      preferences.remoteImages,
      remoteImagesLoadedByThread,
      pushToast,
      fetchThreadsAhead,
      threadAhead,
    ]
  );

  const closeThread = useCallback(() => {
    selectThreadSeqRef.current += 1;
    openThreadKeyRef.current = null;
    setOpenThreadKey(null);
    setOpenThreadDetail(null);
    setActiveReadingPane('none');
    setReplyDraft(null);
    setDonePromptThreadKey(null);
    setLoadingThread(false);
  }, []);

  const loadRemoteImagesForThread = useCallback(
    async (threadKey: string): Promise<void> => {
      setRemoteImagesLoadedByThread((prev) => ({ ...prev, [threadKey]: true }));
      if (openThreadKeyRef.current === threadKey) {
        const seq = ++selectThreadSeqRef.current;
        const detail = await client.mail.thread(threadKey, {
          loadRemoteImages: true,
          blockTrackers: preferencesRef.current.blockTrackers,
          readBriefIfMissing: false,
        });
        if (seq === selectThreadSeqRef.current && openThreadKeyRef.current === threadKey) {
          setOpenThreadDetail(detail);
        }
      }
    },
    [client]
  );

  const togglePlainTextForThread = useCallback((threadKey: string) => {
    setPlainTextByThread((prev) => ({ ...prev, [threadKey]: !prev[threadKey] }));
  }, []);

  const refreshMail = useCallback(async () => {
    setStatus((prev) => ({ ...prev, syncing: true }));
    if (mailFilterRef.current === 'left') void lookForLeft(true);
    try {
      await client.mail.refresh();
      const [snap, sched, healthRes] = await Promise.all([
        client.mail.snapshot({ includeArchived: true }),
        client.mail.scheduledList(),
        client.ai.health.get().catch(() => null),
      ]);
      applyMailSnapshot(snap);
      setScheduledSends(sched.items);
      if (healthRes) setAiHealth(healthRes);
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Mail refresh failed.',
        tone: 'failed',
      });
    } finally {
      setStatus((prev) => ({ ...prev, syncing: false }));
    }
  }, [client, applyMailSnapshot, pushToast, lookForLeft]);

  const searchAllMail = useCallback(
    async (explicitQuery?: string) => {
      const seq = ++searchSeqRef.current;
      const q = (explicitQuery ?? searchQuery).trim();
      if (!q) {
        setRemoteSearchRows(null);
        setIsSearchingRemote(false);
        return;
      }
      setIsSearchingRemote(true);
      try {
        const res = await client.mail.search(q, { limit: 40 });
        if (seq !== searchSeqRef.current) return;
        setRemoteSearchRows(res.rows);
      } catch (err) {
        if (seq !== searchSeqRef.current) return;
        pushToast({
          text: err instanceof Error ? err.message : 'Search failed.',
          tone: 'failed',
        });
      } finally {
        if (seq === searchSeqRef.current) {
          setIsSearchingRemote(false);
        }
      }
    },
    [client, searchQuery, pushToast]
  );

  const clearRemoteSearch = useCallback(() => {
    searchSeqRef.current += 1;
    setIsSearchingRemote(false);
    setRemoteSearchRows(null);
  }, []);

  const unarchiveThread = useCallback(
    async (threadKey: string, fallbackRow?: InboxRow) => {
      const prevInbox = mailRowsRef.current;
      const prevArchived = archivedRowsRef.current;
      const moved = prevArchived.find((r) => r.id === threadKey) ?? fallbackRow;
      if (moved) {
        setArchivedRows((prev) => prev.filter((r) => r.id !== threadKey));
        setMailRows((prev) => (prev.some((r) => r.id === threadKey) ? prev : [moved, ...prev]));
      }
      try {
        await client.mail.unarchive(threadKey);
        pushToast({ text: 'Moved to inbox', tone: 'done' });
      } catch (err) {
        setMailRows(prevInbox);
        setArchivedRows(prevArchived);
        pushToast({
          text: err instanceof Error ? err.message : 'Could not move to inbox.',
          tone: 'failed',
        });
      }
    },
    [client, pushToast]
  );

  const archiveThread = useCallback(
    async (threadKey: string) => {
      const prevInbox = mailRowsRef.current;
      const prevArchived = archivedRowsRef.current;
      const target = prevInbox.find((r) => r.id === threadKey);

      // Determine next thread before removing when afterArchive advances (UX-006 #3).
      let nextThreadKey: string | null = null;
      if (openThreadKeyRef.current === threadKey) {
        const currentFiltered = filteredMailRowsRef.current;
        const idx = currentFiltered.findIndex((r) => r.id === threadKey);
        if (idx >= 0) {
          nextThreadKey =
            currentFiltered[idx + 1]?.id ?? currentFiltered[idx - 1]?.id ?? null;
        }
      }

      if (target) {
        setMailRows((prev) => prev.filter((r) => r.id !== threadKey));
        setArchivedRows((prev) => (prev.some((r) => r.id === threadKey) ? prev : [target, ...prev]));
      }

      if (openThreadKeyRef.current === threadKey) {
        const mode = preferencesRef.current.afterArchive;
        const isWide = typeof window === 'undefined' ? true : window.innerWidth >= 900;
        const shouldAdvance =
          mode === 'nextEmail' || (mode === 'automatic' && isWide);
        if (shouldAdvance && nextThreadKey) {
          void selectThread(nextThreadKey);
        } else {
          closeThread();
        }
      }

      try {
        await client.mail.archive(threadKey);
        pushToast({
          text: 'Archived',
          tone: 'done',
          action: 'Undo',
          durationMs: preferencesRef.current.undoSeconds * 1000,
          onAction: () => {
            void unarchiveThread(threadKey, target);
          },
        });
      } catch (err) {
        setMailRows(prevInbox);
        setArchivedRows(prevArchived);
        pushToast({
          text: err instanceof Error ? err.message : 'Could not archive thread.',
          tone: 'failed',
        });
      }
    },
    [client, closeThread, selectThread, pushToast, unarchiveThread]
  );

  const archiveAllBulk = useCallback(async () => {
    const prevInbox = mailRowsRef.current;
    const prevArchived = archivedRowsRef.current;
    const promoFold = preferencesRef.current.promoAutoFold ?? true;
    const isFoldedBulk = (r: InboxRow): boolean =>
      (r.thread.isBulk && !r.thread.isStarred && r.senderRule !== 'show') ||
      isRowPromoAutoFoldedLocal(r, promoFold);
    // A filtered list can be much smaller than the account's bulk mail. Both the heading
    // and command palette must act on that exact group, keeping an in-progress reply open.
    const moved = prevInbox.filter((row) =>
      isFoldedBulk(row) &&
      (visibleBulkKeys === null || visibleBulkKeys.has(row.id)) &&
      (row.id !== openThreadKey || activeReadingPane === 'none')
    );
    const bulkKeys = moved.map((r) => r.id);
    if (bulkKeys.length === 0) return;
    const bulkSet = new Set(bulkKeys);
    setMailRows((prev) => prev.filter((r) => !bulkSet.has(r.id)));
    setArchivedRows((prev) => [...moved, ...prev.filter((r) => !bulkSet.has(r.id))]);
    try {
      await Promise.all(bulkKeys.map((k) => client.mail.archive(k)));
      pushToast({
        text: bulkKeys.length === 1 ? 'Archived 1 email' : `Archived ${bulkKeys.length} receipts & newsletters`,
        tone: 'done',
        action: 'Undo',
        durationMs: preferencesRef.current.undoSeconds * 1000,
        onAction: () => {
          const movedKeys = new Set(bulkKeys);
          setArchivedRows((prev) => prev.filter((r) => !movedKeys.has(r.id)));
          setMailRows((prev) => {
            const existing = new Set(prev.map((r) => r.id));
            return [...moved.filter((r) => !existing.has(r.id)), ...prev];
          });
          void Promise.all(bulkKeys.map((k) => client.mail.unarchive(k))).catch(() => {});
        },
      });
    } catch (err) {
      setMailRows(prevInbox);
      setArchivedRows(prevArchived);
      pushToast({
        text: err instanceof Error ? err.message : 'Could not archive bulk mail.',
        tone: 'failed',
      });
    }
  }, [client, pushToast, visibleBulkKeys, openThreadKey, activeReadingPane]);

  const findRowEverywhere = useCallback((threadKey: string): InboxRow | undefined => {
    const inMain =
      mailRowsRef.current.find((r) => r.id === threadKey) ??
      snoozedRowsRef.current.find((r) => r.id === threadKey) ??
      archivedRowsRef.current.find((r) => r.id === threadKey) ??
      remoteSearchRowsRef.current?.find((r) => r.id === threadKey) ??
      (openThreadDetailRef.current?.row.id === threadKey
        ? openThreadDetailRef.current.row
        : undefined) ??
      looseEndsRef.current?.owed.find((r) => r.id === threadKey) ??
      looseEndsRef.current?.silent.find((r) => r.id === threadKey);
    if (inMain) return inMain;
    for (const rows of Object.values(userLabelRowsRef.current)) {
      const hit = rows.find((r) => r.id === threadKey);
      if (hit) return hit;
    }
    return undefined;
  }, []);

  const markThreadRead = useCallback(
    async (threadKey: string) => {
      const targetRow = findRowEverywhere(threadKey);
      const prevUnread = targetRow?.thread.isUnread;
      const wasUnread = Boolean(prevUnread);
      const labelIds = targetRow?.thread.labelIds ?? [];
      const accId = targetRow?.account.id;

      const patchUnread = (unread: boolean) => (rows: InboxRow[]): InboxRow[] =>
        rows.map((r) =>
          r.id === threadKey ? { ...r, thread: { ...r.thread, isUnread: unread } } : r
        );
      const applyUnread = (unread: boolean) => {
        const patchList = patchUnread(unread);
        setMailRows(patchList);
        setSnoozedRows(patchList);
        setArchivedRows(patchList);
        setOpenThreadDetail((d) =>
          d && d.row.id === threadKey
            ? { ...d, row: { ...d.row, thread: { ...d.row.thread, isUnread: unread } } }
            : d
        );
        setUserLabelRows((prev) => {
          const next: Record<string, InboxRow[]> = {};
          for (const [k, rows] of Object.entries(prev)) next[k] = patchList(rows);
          return next;
        });
      };

      applyUnread(false);
      if (wasUnread && accId && labelIds.length > 0) {
        setUserLabelUnreadCounts((prev) => {
          const next = { ...prev };
          for (const lid of labelIds) {
            const lkey = `${accId}/${lid}`;
            next[lkey] = Math.max(0, (next[lkey] ?? 0) - 1);
          }
          return next;
        });
      }
      try {
        await client.mail.markRead(threadKey);
      } catch (err) {
        if (prevUnread !== undefined) {
          applyUnread(prevUnread);
        }
        if (wasUnread && accId && labelIds.length > 0) {
          setUserLabelUnreadCounts((prev) => {
            const next = { ...prev };
            for (const lid of labelIds) {
              const lkey = `${accId}/${lid}`;
              next[lkey] = (next[lkey] ?? 0) + 1;
            }
            return next;
          });
        }
        pushToast({ text: err instanceof Error ? err.message : 'Failed to mark read.', tone: 'failed' });
      }
    },
    [client, findRowEverywhere, pushToast]
  );

  const markThreadUnread = useCallback(
    async (threadKey: string) => {
      const targetRow = findRowEverywhere(threadKey);
      const prevUnread = targetRow?.thread.isUnread;
      const wasRead = targetRow ? !targetRow.thread.isUnread : false;
      const labelIds = targetRow?.thread.labelIds ?? [];
      const accId = targetRow?.account.id;

      const patchUnread = (unread: boolean) => (rows: InboxRow[]): InboxRow[] =>
        rows.map((r) =>
          r.id === threadKey ? { ...r, thread: { ...r.thread, isUnread: unread } } : r
        );
      const applyUnread = (unread: boolean) => {
        const patchList = patchUnread(unread);
        setMailRows(patchList);
        setSnoozedRows(patchList);
        setArchivedRows(patchList);
        setOpenThreadDetail((d) =>
          d && d.row.id === threadKey
            ? { ...d, row: { ...d.row, thread: { ...d.row.thread, isUnread: unread } } }
            : d
        );
        setUserLabelRows((prev) => {
          const next: Record<string, InboxRow[]> = {};
          for (const [k, rows] of Object.entries(prev)) next[k] = patchList(rows);
          return next;
        });
      };

      applyUnread(true);
      if (wasRead && accId && labelIds.length > 0) {
        setUserLabelUnreadCounts((prev) => {
          const next = { ...prev };
          for (const lid of labelIds) {
            const lkey = `${accId}/${lid}`;
            next[lkey] = (next[lkey] ?? 0) + 1;
          }
          return next;
        });
      }
      try {
        await client.mail.markUnread(threadKey);
      } catch (err) {
        if (prevUnread !== undefined) {
          applyUnread(prevUnread);
        }
        if (wasRead && accId && labelIds.length > 0) {
          setUserLabelUnreadCounts((prev) => {
            const next = { ...prev };
            for (const lid of labelIds) {
              const lkey = `${accId}/${lid}`;
              next[lkey] = Math.max(0, (next[lkey] ?? 0) - 1);
            }
            return next;
          });
        }
        pushToast({ text: err instanceof Error ? err.message : 'Failed to mark unread.', tone: 'failed' });
      }
    },
    [client, findRowEverywhere, pushToast]
  );

  // MARK: - User Email Label Actions

  const openLabelPicker = useCallback((threadKey: string, anchorRect?: DOMRect | null) => {
    setLabelPickerThreadKey(threadKey);
    setLabelPickerAnchorRect(anchorRect ?? null);
  }, []);

  const closeLabelPicker = useCallback(() => {
    setLabelPickerThreadKey(null);
    setLabelPickerAnchorRect(null);
  }, []);

  const setActiveUserLabelKey = useCallback(
    (labelKey: string | null) => {
      const nextKey = labelKey === null || labelKey === activeUserLabelKeyRef.current ? null : labelKey;
      setActiveUserLabelKeyState(nextKey);
      if (!nextKey) {
        setLoadingUserLabelKey(null);
        return;
      }
      if (mailFilterRef.current === 'scheduled' || mailFilterRef.current === 'snoozed') {
        setMailFilterState('all');
      }
      const matched = userLabelsRef.current.find((l) => l.key === nextKey);
      const slashIdx = nextKey.indexOf('/');
      const accountId = matched?.accountId ?? (slashIdx > 0 ? nextKey.slice(0, slashIdx) : '');
      const labelId = matched?.id ?? (slashIdx > 0 ? nextKey.slice(slashIdx + 1) : '');
      if (!accountId || !labelId) return;

      const seq = ++labelFetchSeqRef.current;
      setLoadingUserLabelKey(nextKey);
      void client.mail
        .labelsThreads({ accountId, labelId, limit: 50 })
        .then((res) => {
          if (seq !== labelFetchSeqRef.current) return;
          setUserLabelRows((prev) => ({
            ...prev,
            [nextKey]: res.rows.map(normalizeInboxRowLabels),
          }));
        })
        .catch(() => {
          // Offline / cached fallback — local matching rows still render smoothly.
        })
        .finally(() => {
          if (seq === labelFetchSeqRef.current) {
            setLoadingUserLabelKey((cur) => (cur === nextKey ? null : cur));
          }
        });
    },
    [client]
  );

  const toggleThreadLabel = useCallback(
    async (threadKey: string, label: MailLabel) => {
      const row = findRowEverywhere(threadKey);
      if (!row) return;

      const currentIds = row.thread.labelIds ?? [];
      const hasLabel = currentIds.includes(label.id);
      const wasUnread = Boolean(row.thread.isUnread);
      const addId = hasLabel ? null : label.id;
      const removeId = hasLabel ? label.id : null;
      const dismissKey = `${threadKey}#${label.id}`;
      const wasDismissedBefore = Boolean(dismissedLabelSuggestionsRef.current[dismissKey]);

      if (hasLabel) {
        setDismissedLabelSuggestions((prev) => ({ ...prev, [dismissKey]: true }));
      } else if (wasDismissedBefore) {
        setDismissedLabelSuggestions((prev) => {
          const next = { ...prev };
          delete next[dismissKey];
          return next;
        });
      }

      // Surgical delta helper: mutates ONLY `label.id` against the latest row state so
      // rapid concurrent toggles on other labels (or star/read edits) never clobber each other.
      const applyLabelDelta = (
        r: InboxRow,
        addLabelId: string | null,
        removeLabelId: string | null
      ): InboxRow => {
        if (r.id !== threadKey) return r;
        const nextSet = new Set(r.thread.labelIds ?? []);
        if (removeLabelId) nextSet.delete(removeLabelId);
        if (addLabelId) nextSet.add(addLabelId);
        return { ...r, thread: { ...r.thread, labelIds: Array.from(nextSet).sort() } };
      };

      const patchRow = (r: InboxRow): InboxRow => applyLabelDelta(r, addId, removeId);
      const revertRow = (r: InboxRow): InboxRow => applyLabelDelta(r, removeId, addId);
      const patchList = (rows: InboxRow[]): InboxRow[] => rows.map(patchRow);
      const revertList = (rows: InboxRow[]): InboxRow[] => rows.map(revertRow);

      setMailRows(patchList);
      setSnoozedRows(patchList);
      setArchivedRows(patchList);
      setRemoteSearchRows((prev) => (prev ? patchList(prev) : prev));
      setOpenThreadDetail((d) =>
        d && d.row.id === threadKey ? { ...d, row: patchRow(d.row) } : d
      );
      setUserLabelRows((prev) => {
        const next: Record<string, InboxRow[]> = {};
        for (const [k, rows] of Object.entries(prev)) {
          if (k === label.key) {
            if (hasLabel) {
              next[k] = rows.filter((r) => r.id !== threadKey);
            } else {
              const updated = patchRow(row);
              const without = rows.filter((r) => r.id !== threadKey);
              next[k] = [updated, ...without];
            }
          } else {
            next[k] = patchList(rows);
          }
        }
        return next;
      });

      const delta = hasLabel ? -1 : 1;
      setUserLabelCounts((prev) => ({
        ...prev,
        [label.key]: Math.max(0, (prev[label.key] ?? 0) + delta),
      }));
      if (wasUnread) {
        setUserLabelUnreadCounts((prev) => ({
          ...prev,
          [label.key]: Math.max(0, (prev[label.key] ?? 0) + delta),
        }));
      }

      try {
        await client.mail.labelsApply({
          threadKey,
          addLabelIds: hasLabel ? [] : [label.id],
          removeLabelIds: hasLabel ? [label.id] : [],
        });
        pushToast({
          text: hasLabel ? `Removed “${label.name}”` : `Added “${label.name}”`,
          tone: 'done',
          action: 'Undo',
          durationMs: preferencesRef.current.undoSeconds * 1000,
          onAction: () => {
            void toggleThreadLabel(threadKey, label);
          },
        });
      } catch (err) {
        // Surgical rollback: revert ONLY this label's delta instead of restoring stale full-list snapshots.
        setMailRows(revertList);
        setSnoozedRows(revertList);
        setArchivedRows(revertList);
        setRemoteSearchRows((prev) => (prev ? revertList(prev) : prev));
        setOpenThreadDetail((d) =>
          d && d.row.id === threadKey ? { ...d, row: revertRow(d.row) } : d
        );
        setUserLabelRows((prev) => {
          const next: Record<string, InboxRow[]> = {};
          for (const [k, rows] of Object.entries(prev)) {
            if (k === label.key) {
              if (hasLabel) {
                const latestRow = findRowEverywhere(threadKey) ?? row;
                const restored = revertRow(latestRow);
                const without = rows.filter((r) => r.id !== threadKey);
                next[k] = [restored, ...without];
              } else {
                next[k] = rows.filter((r) => r.id !== threadKey);
              }
            } else {
              next[k] = revertList(rows);
            }
          }
          return next;
        });
        setUserLabelCounts((prev) => ({
          ...prev,
          [label.key]: Math.max(0, (prev[label.key] ?? 0) - delta),
        }));
        if (wasUnread) {
          setUserLabelUnreadCounts((prev) => ({
            ...prev,
            [label.key]: Math.max(0, (prev[label.key] ?? 0) - delta),
          }));
        }
        setDismissedLabelSuggestions((prev) => {
          const next = { ...prev };
          if (wasDismissedBefore) next[dismissKey] = true;
          else delete next[dismissKey];
          return next;
        });
        pushToast({
          text: err instanceof Error ? err.message : 'Could not update label.',
          tone: 'failed',
        });
      }
    },
    [client, findRowEverywhere, pushToast]
  );

  const createUserLabel = useCallback(
    async (params: {
      accountId: string;
      name: string;
      colorHex?: string | null;
      applyToThreadKey?: string;
    }): Promise<MailLabel> => {
      const res = await client.mail.labelsCreate({
        accountId: params.accountId,
        name: params.name,
        colorHex: params.colorHex ?? null,
      });
      const created = res.label;
      setUserLabels((prev) => {
        const without = prev.filter((l) => l.key !== created.key);
        return sortMailLabels([...without, created]);
      });
      if (params.applyToThreadKey) {
        await toggleThreadLabel(params.applyToThreadKey, created);
      }
      return created;
    },
    [client, toggleThreadLabel]
  );

  const updateUserLabel = useCallback(
    async (params: {
      accountId: string;
      labelId: string;
      name: string;
      colorHex?: string | null;
    }): Promise<MailLabel> => {
      const res = await client.mail.labelsUpdate(params);
      const updated = res.label;
      setUserLabels((prev) => {
        const without = prev.filter(
          (l) => !(l.accountId === params.accountId && l.id === params.labelId) && l.key !== updated.key
        );
        return sortMailLabels([...without, updated]);
      });
      return updated;
    },
    [client]
  );

  const getSuggestedLabelsForRow = useCallback(
    (row: InboxRow): ResolvedSuggestedLabel[] => {
      const raw = row.brief?.suggestedLabels;
      if (!raw || raw.length === 0) return [];
      const applied = new Set(row.thread.labelIds ?? []);
      const byId = new Map<string, MailLabel>();
      for (const lbl of userLabels) {
        if (lbl.accountId === row.account.id && lbl.kind === 'user') {
          byId.set(lbl.id, lbl);
        }
      }
      const deduped = new Map<string, ResolvedSuggestedLabel>();
      for (const suggestion of raw) {
        if (suggestion.autoApplied) continue;
        if (applied.has(suggestion.labelId)) continue;
        if (dismissedLabelSuggestions[`${row.id}#${suggestion.labelId}`]) continue;
        const label = byId.get(suggestion.labelId);
        if (!label) continue;
        const existing = deduped.get(label.id);
        if (!existing || suggestion.confidence > existing.suggestion.confidence) {
          deduped.set(label.id, { label, suggestion });
        }
      }
      return Array.from(deduped.values()).sort(
        (a, b) =>
          b.suggestion.confidence - a.suggestion.confidence ||
          a.label.name.localeCompare(b.label.name, undefined, { sensitivity: 'base' })
      );
    },
    [userLabels, dismissedLabelSuggestions]
  );

  const acceptSuggestedLabel = useCallback(
    async (threadKey: string, label: MailLabel): Promise<void> => {
      const row = findRowEverywhere(threadKey);
      if (!row) return;
      if ((row.thread.labelIds ?? []).includes(label.id)) return;
      await toggleThreadLabel(threadKey, label);
    },
    [findRowEverywhere, toggleThreadLabel]
  );

  const dismissSuggestedLabel = useCallback(
    async (threadKey: string, label: MailLabel): Promise<void> => {
      const dismissKey = `${threadKey}#${label.id}`;
      const wasDismissedBefore = Boolean(dismissedLabelSuggestionsRef.current[dismissKey]);
      setDismissedLabelSuggestions((prev) => ({ ...prev, [dismissKey]: true }));

      const stripSuggestion = (r: InboxRow): InboxRow => {
        if (r.id !== threadKey || !r.brief?.suggestedLabels) return r;
        const remaining = r.brief.suggestedLabels.filter((s) => s.labelId !== label.id);
        return {
          ...r,
          brief: {
            ...r.brief,
            suggestedLabels: remaining,
          },
        };
      };

      try {
        await client.mail.labelsDismissSuggestion({ threadKey, labelId: label.id });
        setMailRows((rows) => rows.map(stripSuggestion));
        setSnoozedRows((rows) => rows.map(stripSuggestion));
        setArchivedRows((rows) => rows.map(stripSuggestion));
        setRemoteSearchRows((prev) => (prev ? prev.map(stripSuggestion) : prev));
        setOpenThreadDetail((d) =>
          d && d.row.id === threadKey ? { ...d, row: stripSuggestion(d.row) } : d
        );
        setUserLabelRows((prev) => {
          const next: Record<string, InboxRow[]> = {};
          for (const [k, rows] of Object.entries(prev)) {
            next[k] = rows.map(stripSuggestion);
          }
          return next;
        });
      } catch (err) {
        // Optimistic rollback: restore suggestion chip cleanly
        if (!wasDismissedBefore) {
          setDismissedLabelSuggestions((prev) => {
            const next = { ...prev };
            delete next[dismissKey];
            return next;
          });
        }
        pushToast({
          text: err instanceof Error ? err.message : 'Could not dismiss label suggestion.',
          tone: 'failed',
        });
      }
    },
    [client, pushToast]
  );

  const setLabelAIRule = useCallback(
    async (params: {
      accountId: string;
      labelId: string;
      autoApply: boolean;
      aiRule?: string | null;
    }): Promise<MailLabel> => {
      const res = await client.mail.labelsSetAiRule(params);
      const updated = res.label;
      setUserLabels((prev) => {
        const without = prev.filter(
          (l) =>
            !(l.accountId === params.accountId && l.id === params.labelId) && l.key !== updated.key
        );
        return sortMailLabels([...without, updated]);
      });
      return updated;
    },
    [client]
  );

  const toggleStarred = useCallback(
    async (threadKey: string) => {
      const prevMail = mailRowsRef.current;
      const prevSnoozed = snoozedRowsRef.current;
      const prevArchived = archivedRowsRef.current;
      const prevDetail = openThreadDetailRef.current;
      const row =
        prevMail.find((r) => r.id === threadKey) ??
        prevSnoozed.find((r) => r.id === threadKey) ??
        prevArchived.find((r) => r.id === threadKey) ??
        (prevDetail?.row.id === threadKey ? prevDetail.row : undefined);
      if (!row) return;
      const nextStarred = !row.thread.isStarred;
      const patchList = (rows: InboxRow[]): InboxRow[] =>
        rows.map((r) =>
          r.id === threadKey ? { ...r, thread: { ...r.thread, isStarred: nextStarred } } : r
        );
      setMailRows(patchList);
      setSnoozedRows(patchList);
      setArchivedRows(patchList);
      if (prevDetail?.row.id === threadKey) {
        setOpenThreadDetail((d) =>
          d && d.row.id === threadKey
            ? { ...d, row: { ...d.row, thread: { ...d.row.thread, isStarred: nextStarred } } }
            : d
        );
      }
      try {
        await client.mail.setStarred(threadKey, nextStarred);
      } catch (err) {
        setMailRows(prevMail);
        setSnoozedRows(prevSnoozed);
        setArchivedRows(prevArchived);
        if (prevDetail?.row.id === threadKey) {
          setOpenThreadDetail(prevDetail);
        }
        pushToast({ text: err instanceof Error ? err.message : 'Could not update star.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const toggleHandled = useCallback(
    async (threadKey: string) => {
      const prev = mailRowsRef.current;
      const row = prev.find((r) => r.id === threadKey);
      if (!row) return;
      const nextHandled = !row.isHandled;
      const applyHandled = (val: boolean): void => {
        setMailRows((rows) =>
          rows.map((r) => (r.id === threadKey ? { ...r, isHandled: val } : r))
        );
        setOpenThreadDetail((d) =>
          d && d.row.id === threadKey ? { ...d, row: { ...d.row, isHandled: val } } : d
        );
      };
      applyHandled(nextHandled);
      try {
        await client.mail.markHandled(threadKey, nextHandled);
        pushToast({
          text: nextHandled ? 'Marked handled' : 'Marked as needing you',
          tone: 'done',
          action: 'Undo',
          durationMs: preferencesRef.current.undoSeconds * 1000,
          onAction: () => {
            applyHandled(!nextHandled);
            void client.mail.markHandled(threadKey, !nextHandled).catch(() => {});
          },
        });
      } catch (err) {
        setMailRows(prev);
        pushToast({ text: err instanceof Error ? err.message : 'Could not update handled mark.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const unsnoozeThread = useCallback(
    async (threadKey: string, fallbackRow?: InboxRow) => {
      const prevMail = mailRowsRef.current;
      const prevSnoozed = snoozedRowsRef.current;
      const item = prevSnoozed.find((r) => r.id === threadKey) ?? fallbackRow;
      if (item) {
        setSnoozedRows((prev) => prev.filter((r) => r.id !== threadKey));
        setMailRows((prev) =>
          prev.some((r) => r.id === threadKey) ? prev : [{ ...item, snooze: null }, ...prev]
        );
      }
      try {
        await client.mail.unsnooze(threadKey);
        pushToast({ text: 'Back in inbox', tone: 'done' });
      } catch (err) {
        setMailRows(prevMail);
        setSnoozedRows(prevSnoozed);
        pushToast({ text: err instanceof Error ? err.message : 'Could not wake thread.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const snoozeThread = useCallback(
    async (threadKey: string, untilIso: string) => {
      const prevMail = mailRowsRef.current;
      const prevSnoozed = snoozedRowsRef.current;
      const target = prevMail.find((r) => r.id === threadKey);
      if (target) {
        setMailRows((prev) => prev.filter((r) => r.id !== threadKey));
        setSnoozedRows((prev) => [
          {
            ...target,
            snooze: { threadKey, until: untilIso, snoozedAt: new Date().toISOString(), woke: false },
          },
          ...prev.filter((r) => r.id !== threadKey),
        ]);
      }
      if (openThreadKeyRef.current === threadKey) closeThread();
      try {
        await client.mail.snooze(threadKey, untilIso);
        pushToast({
          text: 'Snoozed',
          tone: 'done',
          action: 'Undo',
          durationMs: preferencesRef.current.undoSeconds * 1000,
          onAction: () => {
            void unsnoozeThread(threadKey, target);
          },
        });
      } catch (err) {
        setMailRows(prevMail);
        setSnoozedRows(prevSnoozed);
        pushToast({ text: err instanceof Error ? err.message : 'Could not snooze thread.', tone: 'failed' });
      }
    },
    [client, closeThread, pushToast, unsnoozeThread]
  );

  const setFollowUp = useCallback(
    async (threadKey: string, dueIso: string) => {
      try {
        await client.mail.setFollowUp(threadKey, dueIso);
        pushToast({
          text: 'Follow-up reminder set',
          tone: 'done',
          action: 'Undo',
          onAction: () => {
            void client.mail.clearFollowUp(threadKey);
          },
        });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not set reminder.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  /** Done waiting: the reminder goes, and "Anything left?" lets go of the thread until someone writes on it again. */
  const clearFollowUp = useCallback(
    async (threadKey: string) => {
      const before = followUps[threadKey] ?? null;
      try {
        try {
          await keepLetGo(threadKey, true);
        } catch (err) {
          if (!before) throw err;
        }
        if (before) await client.mail.clearFollowUp(threadKey);
        pushToast({
          text: 'Done waiting',
          tone: 'done',
          action: 'Undo',
          durationMs: preferencesRef.current.undoSeconds * 1000,
          onAction: () => {
            void keepLetGo(threadKey, false).catch(() => {});
            if (before) void client.mail.setFollowUp(threadKey, before.due).catch(() => {});
          },
        });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not clear reminder.', tone: 'failed' });
      }
    },
    [client, followUps, keepLetGo, pushToast]
  );

  const letGo = useCallback(
    async (key: string, words: string) => {
      try {
        await keepLetGo(key, true);
        pushToast({
          text: words,
          tone: 'done',
          action: 'Undo',
          durationMs: preferencesRef.current.undoSeconds * 1000,
          onAction: () => {
            void keepLetGo(key, false).catch(() => {});
          },
        });
      } catch (err) {
        pushToast({ text: `Not kept: ${err instanceof Error ? err.message : 'try again.'}`, tone: 'failed' });
      }
    },
    [keepLetGo, pushToast]
  );

  /** An email under Needs you is marked handled, so the inbox agrees; any other is only let go of. Nothing is archived or sent. */
  const noReplyNeeded = useCallback(
    async (threadKey: string) => {
      const inInbox = mailRowsRef.current.find((r) => r.id === threadKey);
      if (inInbox && isRowNeedsYouLocal(inInbox, promoAutoFoldEnabled)) return toggleHandled(threadKey);
      const row = findRowEverywhere(threadKey);
      const from = [...(row?.thread.messages ?? [])].reverse().find((m) => !m.isFromMe)?.from.displayName;
      await letGo(threadKey, from ? `No reply needed to ${from}` : 'No reply needed');
    },
    [findRowEverywhere, letGo, promoAutoFoldEnabled, toggleHandled]
  );

  const draftNotNeeded = useCallback(
    (draftId: string) => letGo(draftId, 'Off this list. The draft is still in your mailbox'),
    [letGo]
  );

  const setSenderRule = useCallback(
    async (email: string, rule: SenderRule | null) => {
      try {
        await client.mail.setSenderRule(email, rule);
        pushToast({
          text: rule === 'show' ? `Always showing ${email}` : rule === 'fold' ? `Always folding ${email}` : `Reset rule for ${email}`,
          tone: 'done',
        });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not update sender rule.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const makeTaskFromThread = useCallback(
    async (
      threadKey: string,
      overrides?: {
        title?: string;
        project?: string | null;
        priority?: TaskPriority;
        includeDeadline?: boolean;
        dueDate?: string | null;
      }
    ) => {
      try {
        const row =
          mailRowsRef.current.find((r) => r.id === threadKey) ??
          snoozedRowsRef.current.find((r) => r.id === threadKey) ??
          archivedRowsRef.current.find((r) => r.id === threadKey) ??
          (openThreadDetailRef.current?.row.id === threadKey
            ? openThreadDetailRef.current.row
            : undefined);
        // Issue #4: always supply a non-empty title so Swift MailHandlers.handleMailMakeTask never rejects (-32602).
        const resolvedTitle =
          overrides?.title?.trim() ||
          row?.brief?.task.title?.trim() ||
          row?.thread.subject?.trim() ||
          'Follow up';
        const includeDeadline =
          overrides?.includeDeadline !== undefined
            ? overrides.includeDeadline
            : overrides && 'dueDate' in overrides && overrides.dueDate === null
              ? false
              : true;
        const res = await client.mail.makeTask({
          threadKey,
          title: resolvedTitle,
          project: overrides?.project !== undefined ? overrides.project : row?.brief?.task.project ?? null,
          priority: overrides?.priority ?? row?.brief?.task.priority ?? 'medium',
          includeDeadline,
        });
        setActiveReadingPane('none');
        pushToast({
          text: `Task added: ${res.link.title}`,
          tone: 'done',
          action: 'Undo',
          onAction: () => {
            void client.mail.undoTask(threadKey);
          },
        });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not add task.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const completeLinkedTask = useCallback(
    async (threadKey: string) => {
      try {
        await client.mail.completeTask(threadKey);
        setDonePromptThreadKey(null);
        pushToast({
          text: 'Task marked done',
          tone: 'done',
          action: 'Undo',
          onAction: () => {
            void client.mail.undoTask(threadKey);
          },
        });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not complete task.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const undoLinkedTask = useCallback(
    async (threadKey: string) => {
      try {
        await client.mail.undoTask(threadKey);
        pushToast({ text: 'Task restored', tone: 'done' });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not undo task.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  // MARK: - Reply, Compose, Undo-Send Hold & Scheduled Sends

  const startReply = useCallback(
    (
      threadKey: string,
      opts?: { replyAll?: boolean; direction?: string; body?: string; files?: ComposeFile[] }
    ) => {
      const parked = parkedDraftsRef.current[threadKey];
      const row =
        mailRowsRef.current.find((r) => r.id === threadKey) ??
        snoozedRowsRef.current.find((r) => r.id === threadKey) ??
        archivedRowsRef.current.find((r) => r.id === threadKey) ??
        (openThreadDetailRef.current?.row.id === threadKey
          ? openThreadDetailRef.current.row
          : undefined);
      const lastIncoming = row?.thread.messages
        ? [...row.thread.messages].reverse().find((m) => !m.isFromMe)
        : undefined;
      setReplyDraft({
        threadKey,
        text: opts?.body ?? parked?.text ?? '',
        replyAll: opts?.replyAll ?? parked?.replyAll ?? preferencesRef.current.replyDefault === 'replyAll',
        files: opts?.files ?? parked?.files ?? [],
        answering: parked?.answering ?? lastIncoming?.id ?? null,
        maySent: parked?.maySent ?? false,
        direction: opts?.direction ?? '',
        generating: false,
        adjusting: false,
        missingAttachmentPrompt: false,
      });
      setActiveReadingPane('draft');
    },
    []
  );

  const updateReplyDraft = useCallback((patch: Partial<ActiveReplyDraft>) => {
    setReplyDraft((prev) => (prev ? { ...prev, ...patch } : prev));
  }, []);

  const generateReplyDraft = useCallback(
    async (
      threadKey: string,
      direction: string,
      facts?: string[],
      opts?: Omit<MailDraftParams, 'threadKey' | 'direction' | 'facts'>
    ) => {
      setReplyDraft((prev) =>
        prev
          ? { ...prev, direction, generating: true }
          : {
              threadKey,
              text: '',
              replyAll: preferences.replyDefault === 'replyAll',
              files: [],
              answering: null,
              maySent: false,
              direction,
              generating: true,
              adjusting: false,
              missingAttachmentPrompt: false,
            }
      );
      setActiveReadingPane('draft');
      try {
        const draftParams: MailDraftParams = {
          threadKey,
          direction,
          ...(facts ? { facts } : {}),
          tone: opts?.tone ?? preferencesRef.current.writingTonePreset,
          writerOverride: opts?.writerOverride ?? activeWriterOverrideRef.current ?? undefined,
          includeCrossThreadContext:
            opts?.includeCrossThreadContext ?? preferencesRef.current.includeCrossThreadContext,
          includeVoiceSamples:
            opts?.includeVoiceSamples ?? preferencesRef.current.sentMailVoiceMatching,
          voiceSampleCount: opts?.voiceSampleCount ?? preferencesRef.current.voiceSampleCount,
        };
        let res;
        try {
          res = await client.mail.draft(draftParams);
        } catch (err) {
          if (!isMethodNotFoundRpcError(err)) throw err;
          res = await client.mail.draftReply(threadKey, direction, facts);
        }
        setReplyDraft((prev) =>
          prev && prev.threadKey === threadKey
            ? { ...prev, text: res.draft, answering: res.answering, generating: false }
            : prev
        );
      } catch (err) {
        setReplyDraft((prev) => (prev ? { ...prev, generating: false } : prev));
        pushToast({
          text: err instanceof Error ? err.message : 'Could not draft reply.',
          tone: 'failed',
        });
      }
    },
    [client, preferences.replyDefault, pushToast]
  );

  const adjustReplyDraft = useCallback(
    async (
      instruction: string,
      opts?: { tone?: string; writerOverride?: WriterOverride }
    ) => {
      if (!replyDraft || !replyDraft.text.trim()) return;
      const draftThreadKey = replyDraft.threadKey;
      const sourceText = replyDraft.text;
      setReplyDraft((prev) =>
        prev && prev.threadKey === draftThreadKey ? { ...prev, adjusting: true } : prev
      );
      try {
        let nextText: string;
        try {
          const rewritten = await client.writing.rewrite({
            text: sourceText,
            instruction,
            tone: opts?.tone ?? preferencesRef.current.writingTonePreset,
            threadKey: draftThreadKey,
            writerOverride: opts?.writerOverride ?? activeWriterOverrideRef.current ?? undefined,
          });
          nextText = rewritten.text || rewritten.draft;
        } catch (err) {
          if (!isMethodNotFoundRpcError(err)) throw err;
          const res = await client.mail.adjustDraft(draftThreadKey, sourceText, instruction);
          nextText = res.draft;
        }
        setReplyDraft((prev) =>
          prev && prev.threadKey === draftThreadKey
            ? { ...prev, text: nextText, adjusting: false }
            : prev
        );
      } catch (err) {
        setReplyDraft((prev) =>
          prev && prev.threadKey === draftThreadKey ? { ...prev, adjusting: false } : prev
        );
        pushToast({
          text: err instanceof Error ? err.message : 'Could not adjust draft.',
          tone: 'failed',
        });
      }
    },
    [client, replyDraft, pushToast]
  );

  const rewriteDraft = useCallback(
    async (params: WritingRewriteParams): Promise<WritingRewriteResult | null> => {
      try {
        return await client.writing.rewrite({
          ...params,
          tone: params.tone ?? preferencesRef.current.writingTonePreset,
          writerOverride:
            params.writerOverride ?? activeWriterOverrideRef.current ?? undefined,
        });
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not rewrite draft.',
          tone: 'failed',
        });
        return null;
      }
    },
    [client, pushToast]
  );

  const rebriefThread = useCallback(
    async (threadKey: string, force = true): Promise<MailBriefSingleResult | null> => {
      try {
        const res = await client.mail.brief({ threadKey, force });
        const snap = await client.mail.snapshot({ includeArchived: true });
        applyMailSnapshot(snap);
        return res;
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not re-sort thread.',
          tone: 'failed',
        });
        return null;
      }
    },
    [client, applyMailSnapshot, pushToast]
  );

  const rebriefInbox = useCallback(async (): Promise<number> => {
    try {
      const res = await client.mail.rebriefInbox();
      const snap = await client.mail.snapshot({ includeArchived: true });
      applyMailSnapshot(snap);
      pushToast({ text: `Re-sorted ${res.count} inbox threads`, tone: 'done' });
      return res.count;
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not re-sort inbox.',
        tone: 'failed',
      });
      return 0;
    }
  }, [client, applyMailSnapshot, pushToast]);

  const closeReplyPane = useCallback(
    async (discard = false) => {
      if (replyDraft) {
        const { threadKey, text, replyAll, files, answering, maySent } = replyDraft;
        if (discard || (!text.trim() && files.length === 0)) {
          setParkedDrafts((prev) => {
            const next = { ...prev };
            delete next[threadKey];
            return next;
          });
          await client.mail.draftsDeleteReply(threadKey).catch(() => {});
        } else {
          const parked: ParkedDraft = { text, replyAll, files, answering, maySent };
          setParkedDrafts((prev) => ({ ...prev, [threadKey]: parked }));
          await client.mail.draftsSaveReply(threadKey, parked).catch(() => {});
        }
      }
      setReplyDraft(null);
      setActiveReadingPane('none');
    },
    [client, replyDraft]
  );

  const cancelPendingSend = useCallback(
    (pendingId: string) => {
      const entry = pendingSendTimersRef.current.get(pendingId);
      if (entry) {
        clearTimeout(entry.timer);
        pendingSendTimersRef.current.delete(pendingId);
        entry.restore();
      }
      setPendingSends((prev) => prev.filter((p) => p.id !== pendingId));
    },
    []
  );

  const sendReply = useCallback(
    async (opts?: {
      skipAttachmentCheck?: boolean;
      sendAnyway?: boolean;
      overrideDraft?: {
        threadKey: string;
        text: string;
        replyAll?: boolean;
        files?: ComposeFile[];
        answering?: string | null;
      };
    }) => {
      const snapshot: ActiveReplyDraft | null = opts?.overrideDraft
        ? {
            threadKey: opts.overrideDraft.threadKey,
            text: opts.overrideDraft.text,
            replyAll: opts.overrideDraft.replyAll ?? preferencesRef.current.replyDefault === 'replyAll',
            files: opts.overrideDraft.files ?? [],
            answering: opts.overrideDraft.answering ?? null,
            maySent: false,
            direction: '',
            generating: false,
            adjusting: false,
            missingAttachmentPrompt: false,
          }
        : replyDraft
          ? { ...replyDraft }
          : null;
      if (!snapshot) return;
      if (!snapshot.text.trim()) {
        pushToast({ text: 'Write a reply before sending.', tone: 'failed' });
        return;
      }
      if (
        snapshot.files.length === 0 &&
        !opts?.skipAttachmentCheck &&
        mentionsAttachment(snapshot.text)
      ) {
        setReplyDraft((prev) => (prev ? { ...prev, missingAttachmentPrompt: true } : prev));
        return;
      }

      const executeSend = async (): Promise<void> => {
        try {
          await client.mail.sendReply({
            threadKey: snapshot.threadKey,
            body: snapshot.text,
            replyAll: snapshot.replyAll,
            files: snapshot.files,
            answering: snapshot.answering,
            skipAttachmentCheck: opts?.skipAttachmentCheck ?? false,
            sendAnyway: opts?.sendAnyway ?? false,
          });
          setParkedDrafts((prev) => {
            const next = { ...prev };
            delete next[snapshot.threadKey];
            parkedDraftsRef.current = next;
            return next;
          });
          // UX-018: refresh openThreadDetail immediately so the newly sent reply appears in ReadingPane.
          if (openThreadKeyRef.current === snapshot.threadKey) {
            const seq = ++selectThreadSeqRef.current;
            const loadRemote =
              preferencesRef.current.remoteImages === 'load' ||
              Boolean(remoteImagesLoadedRef.current[snapshot.threadKey]);
            void client.mail
              .thread(snapshot.threadKey, {
                loadRemoteImages: loadRemote,
                blockTrackers: preferencesRef.current.blockTrackers,
                readBriefIfMissing: false,
              })
              .then((detail) => {
                if (
                  seq === selectThreadSeqRef.current &&
                  openThreadKeyRef.current === snapshot.threadKey
                ) {
                  setOpenThreadDetail(detail);
                }
              })
              .catch(() => {});
          }
          // CONTRACT.md: Completion is NEVER inferred; prompt explicitly if linked open task exists!
          const row =
            mailRowsRef.current.find((r) => r.id === snapshot.threadKey) ??
            openThreadDetailRef.current?.row;
          if (row?.link && !row.link.done) {
            setDonePromptThreadKey(snapshot.threadKey);
          }
          pushToast({ text: 'Reply sent', tone: 'done' });
        } catch (err) {
          if (
            err instanceof BridgeRpcError &&
            err.code === RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT
          ) {
            const flagged: ParkedDraft = {
              text: snapshot.text,
              replyAll: snapshot.replyAll,
              files: snapshot.files,
              answering: snapshot.answering,
              maySent: true,
            };
            setParkedDrafts((prev) => {
              const next = { ...prev, [snapshot.threadKey]: flagged };
              parkedDraftsRef.current = next;
              return next;
            });
            setReplyDraft({ ...snapshot, maySent: true });
            setActiveReadingPane('draft');
          } else {
            setReplyDraft(snapshot);
            setActiveReadingPane('draft');
          }
          pushToast({
            text: err instanceof Error ? err.message : 'Reply could not be sent.',
            tone: 'failed',
            durationMs: 6000,
          });
        }
      };

      // Close draft UI immediately while holding
      if (!opts?.overrideDraft) {
        setReplyDraft(null);
        setActiveReadingPane('none');
      }

      const holdMs = preferencesRef.current.undoSendSeconds * 1000;
      if (holdMs <= 0) {
        await executeSend();
        return;
      }

      const pendingId = `send-reply-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
      const row =
        mailRowsRef.current.find((r) => r.id === snapshot.threadKey) ??
        snoozedRowsRef.current.find((r) => r.id === snapshot.threadKey) ??
        archivedRowsRef.current.find((r) => r.id === snapshot.threadKey) ??
        openThreadDetailRef.current?.row;
      const label = row?.thread.messages[0]?.from.displayName ?? 'recipient';

      const toastId = pushToast({
        text: `Sending reply to ${label}…`,
        tone: 'note',
        action: 'Undo',
        durationMs: holdMs,
        countdown: true,
        onAction: () => {
          cancelPendingSend(pendingId);
          pushToast({ text: 'Send cancelled — draft restored', tone: 'note' });
        },
      });

      const timer = setTimeout(() => {
        pendingSendTimersRef.current.delete(pendingId);
        setPendingSends((prev) => prev.filter((p) => p.id !== pendingId));
        void executeSend();
      }, holdMs);

      pendingSendTimersRef.current.set(pendingId, {
        timer,
        restore: () => {
          setOpenThreadKey(snapshot.threadKey);
          setReplyDraft(snapshot);
          setActiveReadingPane('draft');
        },
      });
      setPendingSends((prev) => [
        ...prev,
        {
          id: pendingId,
          kind: 'reply',
          label,
          threadKey: snapshot.threadKey,
          sendAtMs: Date.now() + holdMs,
          durationMs: holdMs,
          toastId,
        },
      ]);
    },
    [replyDraft, client, pushToast, cancelPendingSend]
  );

  const openCompose = useCallback(
    (prefill?: Partial<ComposeNewEmailDraft>) => {
      const defaultAccountId =
        preferences.newMailFrom !== 'lastUsed' &&
        accounts.some((a) => a.id === preferences.newMailFrom)
          ? preferences.newMailFrom
          : accounts[0]?.id ?? '';
      if (
        prefill &&
        (prefill.to?.trim() || prefill.subject?.trim() || prefill.body?.trim())
      ) {
        composeDirtyRef.current = true;
      }
      setComposeDraft((prev) => ({
        ...emptyComposeDraft(prev.accountId || defaultAccountId),
        ...prev,
        ...prefill,
      }));
      // It is written in Mail, wherever it was asked for.
      setActivePlaceState('mail');
      setComposeOpen(true);
    },
    [accounts, preferences.newMailFrom]
  );

  const updateComposeDraft = useCallback((patch: Partial<ComposeNewEmailDraft>) => {
    composeDirtyRef.current = true;
    setComposeDraft((prev) => ({ ...prev, ...patch }));
  }, []);

  const generateComposeDraft = useCallback(
    async (instruction: string) => {
      try {
        const res = await client.mail.composeDraft({
          to: parseAddressList(composeDraft.to),
          subject: composeDraft.subject,
          direction: instruction,
        });
        composeDirtyRef.current = true;
        setComposeDraft((prev) => ({
          ...prev,
          subject: prev.subject || res.subject,
          body: res.draft || res.body,
          line: instruction,
        }));
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not draft email.',
          tone: 'failed',
        });
      }
    },
    [client, composeDraft.to, composeDraft.subject, pushToast]
  );

  const closeCompose = useCallback(
    async (discard = false) => {
      setComposeOpen(false);
      if (discard) {
        composeDirtyRef.current = false;
        setComposeDraft(emptyComposeDraft(accounts[0]?.id ?? ''));
        await client.mail.draftsDeleteNewEmail().catch(() => {});
      } else if (composeDraft.to.trim() || composeDraft.subject.trim() || composeDraft.body.trim()) {
        await client.mail.draftsSaveNewEmail(composeDraft).catch(() => {});
      }
    },
    [accounts, client, composeDraft]
  );

  const sendNewEmail = useCallback(
    async (opts?: { skipAttachmentCheck?: boolean }) => {
      const snapshot = { ...composeDraft };
      const to = parseAddressList(snapshot.to);
      const cc = parseAddressList(snapshot.cc);
      const bcc = parseAddressList(snapshot.bcc);
      if (to.length === 0 && cc.length === 0 && bcc.length === 0) {
        pushToast({ text: 'Add at least one recipient.', tone: 'failed' });
        return;
      }
      if (
        snapshot.files.length === 0 &&
        !opts?.skipAttachmentCheck &&
        mentionsAttachment(snapshot.body)
      ) {
        pushToast({
          text: 'Your email mentions an attachment with no files attached.',
          tone: 'failed',
          action: 'Send anyway',
          offer: true,
          onAction: () => {
            void sendNewEmail({ skipAttachmentCheck: true });
          },
        });
        return;
      }

      const executeSend = async (): Promise<void> => {
        try {
          await client.mail.sendNew({
            accountId: snapshot.accountId || accounts[0]?.id || '',
            to,
            cc,
            bcc,
            subject: snapshot.subject,
            body: snapshot.body,
            files: snapshot.files,
            skipAttachmentCheck: opts?.skipAttachmentCheck ?? false,
          });
          composeDirtyRef.current = false;
          setComposeDraft(emptyComposeDraft(accounts[0]?.id ?? ''));
          pushToast({ text: 'Email sent', tone: 'done' });
        } catch (err) {
          composeDirtyRef.current = true;
          setComposeDraft(snapshot);
          // It is written in Mail, wherever it was asked for.
          setActivePlaceState('mail');
          setComposeOpen(true);
          pushToast({
            text: err instanceof Error ? err.message : 'Email could not be sent.',
            tone: 'failed',
          });
        }
      };

      setComposeOpen(false);
      const holdMs = preferences.undoSendSeconds * 1000;
      if (holdMs <= 0) {
        await executeSend();
        return;
      }

      const pendingId = `send-new-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
      const label = to[0] ?? cc[0] ?? bcc[0] ?? 'recipient';
      const toastId = pushToast({
        text: `Sending to ${label}…`,
        tone: 'note',
        action: 'Undo',
        durationMs: holdMs,
        countdown: true,
        onAction: () => {
          cancelPendingSend(pendingId);
          pushToast({ text: 'Send cancelled — draft restored', tone: 'note' });
        },
      });

      const timer = setTimeout(() => {
        pendingSendTimersRef.current.delete(pendingId);
        setPendingSends((prev) => prev.filter((p) => p.id !== pendingId));
        void executeSend();
      }, holdMs);

      pendingSendTimersRef.current.set(pendingId, {
        timer,
        restore: () => {
          setComposeDraft(snapshot);
          // It is written in Mail, wherever it was asked for.
          setActivePlaceState('mail');
          setComposeOpen(true);
        },
      });
      setPendingSends((prev) => [
        ...prev,
        {
          id: pendingId,
          kind: 'newEmail',
          label,
          threadKey: null,
          sendAtMs: Date.now() + holdMs,
          durationMs: holdMs,
          toastId,
        },
      ]);
    },
    [composeDraft, accounts, client, preferences.undoSendSeconds, pushToast, cancelPendingSend]
  );

  /**
   * CONTRACT.md: Send Later skips the Undo send hold, because it stays visible in Scheduled
   * and can be edited or cancelled until it goes.
   */
  const scheduleSend = useCallback(
    async (params: { sendAt: string; kind: 'reply' | 'newEmail'; skipAttachmentCheck?: boolean }) => {
      try {
        if (params.kind === 'reply') {
          if (!replyDraft) return;
          const row =
            mailRowsRef.current.find((r) => r.id === replyDraft.threadKey) ??
            snoozedRowsRef.current.find((r) => r.id === replyDraft.threadKey) ??
            archivedRowsRef.current.find((r) => r.id === replyDraft.threadKey) ??
            (openThreadDetailRef.current?.row.id === replyDraft.threadKey
              ? openThreadDetailRef.current.row
              : undefined);
          const lastIn = row?.thread.messages
            ? [...row.thread.messages].reverse().find((m) => !m.isFromMe)
            : undefined;
          const myEmail = (row?.account.email ?? accounts[0]?.email ?? '').toLowerCase();
          const primaryTo = lastIn ? [lastIn.from.email] : [];
          const replyAllCc =
            replyDraft.replyAll && lastIn
              ? Array.from(
                  new Set(
                    [...lastIn.to, ...lastIn.cc]
                      .map((a) => a.email)
                      .filter(
                        (e) =>
                          e.toLowerCase() !== myEmail &&
                          !primaryTo.some((t) => t.toLowerCase() === e.toLowerCase())
                      )
                  )
                )
              : [];
          const res = await client.mail.scheduledCreate({
            sendAt: params.sendAt,
            accountId: row?.account.id ?? accounts[0]?.id ?? '',
            threadKey: replyDraft.threadKey,
            replyAll: replyDraft.replyAll,
            answering: replyDraft.answering,
            to: primaryTo,
            cc: replyAllCc,
            subject: row ? `Re: ${row.thread.subject}` : 'Re:',
            body: replyDraft.text,
            files: replyDraft.files,
            name: lastIn?.from.displayName ?? 'Recipient',
            skipAttachmentCheck: params.skipAttachmentCheck ?? false,
          });
          setScheduledSends((prev) => [...prev, res.item]);
          setParkedDrafts((prev) => {
            const next = { ...prev };
            delete next[replyDraft.threadKey];
            parkedDraftsRef.current = next;
            return next;
          });
          void client.mail.draftsDeleteReply(replyDraft.threadKey).catch(() => {});
          setReplyDraft(null);
          setActiveReadingPane('none');
          pushToast({ text: 'Reply scheduled', tone: 'done' });
        } else {
          const to = parseAddressList(composeDraft.to);
          const cc = parseAddressList(composeDraft.cc);
          const bcc = parseAddressList(composeDraft.bcc);
          if (to.length === 0 && cc.length === 0 && bcc.length === 0) {
            pushToast({ text: 'Add at least one recipient.', tone: 'failed' });
            return;
          }
          const res = await client.mail.scheduledCreate({
            sendAt: params.sendAt,
            accountId: composeDraft.accountId || accounts[0]?.id || '',
            threadKey: null,
            to,
            cc,
            bcc,
            subject: composeDraft.subject,
            body: composeDraft.body,
            files: composeDraft.files,
            name: to[0] ?? cc[0] ?? bcc[0] ?? 'Recipient',
            skipAttachmentCheck: params.skipAttachmentCheck ?? false,
          });
          setScheduledSends((prev) => [...prev, res.item]);
          setComposeOpen(false);
          composeDirtyRef.current = false;
          setComposeDraft(emptyComposeDraft(accounts[0]?.id ?? ''));
          void client.mail.draftsDeleteNewEmail().catch(() => {});
          pushToast({ text: 'Email scheduled', tone: 'done' });
        }
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not schedule send.',
          tone: 'failed',
        });
      }
    },
    [replyDraft, composeDraft, accounts, client, pushToast]
  );

  const updateScheduledSend = useCallback(
    async (params: {
      id: string;
      sendAt?: string;
      subject?: string;
      body?: string;
      retryFailed?: boolean;
    }) => {
      try {
        const res = await client.mail.scheduledUpdate(params);
        setScheduledSends((prev) => prev.map((s) => (s.id === res.item.id ? res.item : s)));
        pushToast({ text: 'Scheduled send updated', tone: 'done' });
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not update scheduled send.',
          tone: 'failed',
        });
      }
    },
    [client, pushToast]
  );

  const cancelScheduledSend = useCallback(
    async (id: string, restoreToDraft = true) => {
      const removed = scheduledSendsRef.current.find((s) => s.id === id);
      setScheduledSends((list) => list.filter((s) => s.id !== id));
      try {
        const cancelRes = await client.mail.scheduledCancel(id, restoreToDraft);
        const drafts = await client.mail.draftsList();
        const nextReplies = drafts.drafts.replies ?? {};
        // Synchronously update ref so same-tick startReply() after cancelScheduledSend gets the restored body (UX-040).
        parkedDraftsRef.current = nextReplies;
        setParkedDrafts(nextReplies);
        if (restoreToDraft) {
          if (drafts.drafts.newEmail) {
            setComposeDraft(drafts.drafts.newEmail);
          } else if (
            cancelRes.restoredDraft &&
            'to' in cancelRes.restoredDraft &&
            'body' in cancelRes.restoredDraft
          ) {
            setComposeDraft(cancelRes.restoredDraft as ComposeNewEmailDraft);
          }
        }
        pushToast({ text: 'Scheduled send cancelled', tone: 'done' });
      } catch (err) {
        if (removed) {
          setScheduledSends((list) => (list.some((s) => s.id === id) ? list : [removed, ...list]));
        }
        pushToast({
          text: err instanceof Error ? err.message : 'Could not cancel scheduled send.',
          tone: 'failed',
        });
      }
    },
    [client, pushToast]
  );

  // MARK: - Calendar Actions

  const refreshCalendar = useCallback(async () => {
    try {
      await client.calendar.refresh();
      const snap = await client.calendar.snapshot();
      setCalendars(snap.calendars);
      setCalendarEvents(snap.events);
      setHiddenCalendarIds(snap.hiddenCalendarIds);
    } catch (err) {
      pushToast({ text: err instanceof Error ? err.message : 'Calendar refresh failed.', tone: 'failed' });
    }
  }, [client, pushToast]);

  const stepCalendarPeriod = useCallback(
    (direction: 1 | -1) => {
      const current = parseIsoDate(calendarAnchorDate) ?? new Date();
      setCalendarAnchorDate(formatIsoDate(stepCalendarAnchor(current, calendarSpan, direction)));
    },
    [calendarAnchorDate, calendarSpan]
  );

  const goToCalendarToday = useCallback(() => {
    setCalendarAnchorDate(formatIsoDate(new Date()));
  }, []);

  const persistHiddenCalendars = useCallback(
    async (nextHidden: string[]) => {
      setHiddenCalendarIds(nextHidden);
      setUiSettings((prev) => ({ ...prev, calendarHidden: nextHidden }));
      await client.settings.update({ ui: { calendarHidden: nextHidden } }).catch(() => {});
    },
    [client]
  );

  const toggleCalendarVisibility = useCallback(
    async (calendarId: string) => {
      const next = hiddenCalendarIds.includes(calendarId)
        ? hiddenCalendarIds.filter((id) => id !== calendarId)
        : [...hiddenCalendarIds, calendarId];
      await persistHiddenCalendars(next);
    },
    [hiddenCalendarIds, persistHiddenCalendars]
  );

  const showAllCalendars = useCallback(async () => {
    await persistHiddenCalendars([]);
  }, [persistHiddenCalendars]);

  const applyCalendarSet = useCallback(
    async (setId: string) => {
      const target = calendarSets.find((s) => s.id === setId);
      if (!target) return;
      const shown = new Set(target.shownIds);
      let matched = calendars.filter((c) => shown.has(c.id));
      // Issue #22 fallback: if saved IDs came from another environment (e.g. demo vs Swift), match by set name so Calendar never blanks out.
      if (matched.length === 0 && calendars.length > 0) {
        const derived = deriveDefaultCalendarSets(calendars).find(
          (d) => d.id === target.id || d.name.toLowerCase() === target.name.toLowerCase()
        );
        if (derived) {
          const derivedSet = new Set(derived.shownIds);
          matched = calendars.filter((c) => derivedSet.has(c.id));
        }
      }
      if (matched.length === 0) return;
      const matchedIds = new Set(matched.map((c) => c.id));
      const nextHidden = calendars.map((c) => c.id).filter((id) => !matchedIds.has(id));
      await persistHiddenCalendars(nextHidden);
    },
    [calendarSets, calendars, persistHiddenCalendars]
  );

  const saveCalendarSet = useCallback(
    (name: string): CalendarSet | null => {
      const clean = name.trim();
      if (!clean) return null;
      const hiddenSet = new Set(hiddenCalendarIds);
      const shownIds = calendars
        .map((c) => c.id)
        .filter((id) => !hiddenSet.has(id))
        .sort();
      if (shownIds.length === 0) return null;
      const created: CalendarSet = {
        id: `set-${Date.now()}`,
        name: clean,
        shownIds,
      };
      hasCustomCalendarSetsRef.current = true;
      setCalendarSets((prev) => {
        const idx = prev.findIndex((s) => s.name.toLowerCase() === clean.toLowerCase());
        let next: CalendarSet[];
        if (idx >= 0) {
          next = [...prev];
          next[idx] = { ...next[idx], name: clean, shownIds };
        } else {
          next = [...prev, created];
        }
        writeSession(APP_STORAGE_KEYS.calendarSets, JSON.stringify(next));
        return next;
      });
      void client.calendar.sets.save({ id: created.id, name: clean, shownIds }).catch(() => {});
      return created;
    },
    [calendars, hiddenCalendarIds, writeSession, client]
  );

  const deleteCalendarSet = useCallback(
    (setId: string) => {
      hasCustomCalendarSetsRef.current = true;
      setCalendarSets((prev) => {
        const next = prev.filter((s) => s.id !== setId);
        writeSession(APP_STORAGE_KEYS.calendarSets, JSON.stringify(next));
        return next;
      });
      void client.calendar.sets.delete(setId).catch(() => {});
    },
    [writeSession, client]
  );

  const openNewEventForm = useCallback(
    (prefill?: Partial<EventDraft> & { calendarId?: string }) => {
      const prefCal = preferencesRef.current.newEventCalendar;
      const storedLastCal = readSession(APP_STORAGE_KEYS.lastNewEventCalendar);
      const preferredCalId =
        prefill?.calendarId ??
        (prefCal && prefCal !== 'lastUsed' ? prefCal : storedLastCal ?? undefined);
      const defaultCal =
        (preferredCalId
          ? calendars.find(
              (c) =>
                c.canEdit &&
                (c.id === preferredCalId ||
                  c.accountEmail.toLowerCase() === preferredCalId.toLowerCase())
            )
          : undefined) ??
        calendars.find((c) => c.canEdit) ??
        calendars[0];

      // UX-002: switching to Calendar ensures EventFormCard is visible when opened from Mail ReadingPane/TodayStrip.
      if (activePlaceRef.current !== 'calendar' && preferencesRef.current.showsCalendar) {
        setActivePlaceState('calendar');
        writeSession(APP_STORAGE_KEYS.lastPlace, 'calendar');
      }
      if (prefill?.start) {
        const prefillDate = new Date(prefill.start);
        if (Number.isFinite(prefillDate.getTime())) {
          setCalendarAnchorDate(formatIsoDate(prefillDate));
        }
      }

      const baseDate = parseIsoDate(calendarAnchorDate) ?? new Date();
      const start = new Date(
        baseDate.getFullYear(),
        baseDate.getMonth(),
        baseDate.getDate(),
        preferences.newEventHour,
        0,
        0,
        0
      );
      const lenMins =
        preferences.eventLength === 'lastUsed' ? 60 : Number(preferences.eventLength) || 60;
      const end = new Date(start.getTime() + lenMins * 60_000);
      setEventForm({
        open: true,
        mode: 'create',
        calendarId: defaultCal?.id ?? 'primary',
        accountEmail: defaultCal?.accountEmail ?? accounts[0]?.email ?? '',
        draft: {
          title: prefill?.title ?? '',
          start: prefill?.start ?? start.toISOString(),
          end: prefill?.end ?? end.toISOString(),
          isAllDay: prefill?.isAllDay ?? false,
          location: prefill?.location ?? '',
          notes: prefill?.notes ?? '',
          repeatRule: prefill?.repeatRule ?? null,
          reminder: prefill?.reminder ?? 'tenMinutes',
          withMeet: prefill?.withMeet ?? false,
          showAsFree: prefill?.showAsFree ?? false,
        },
      });
    },
    [calendars, calendarAnchorDate, preferences.newEventHour, preferences.eventLength, accounts]
  );

  const openEditEventForm = useCallback((event: CalendarEvent) => {
    setSelectedEventId(event.id);
    setEventForm({
      open: true,
      mode: 'edit',
      eventId: event.id,
      calendarId: event.calendarId,
      accountEmail: event.accountEmail,
      draft: {
        title: event.title,
        start: event.start,
        end: event.end,
        isAllDay: event.isAllDay,
        location: event.location ?? '',
        notes: event.notes ?? '',
        repeatRule: null,
        reminder: alertMinutesToReminder(event.alertMinutes),
        withMeet: Boolean(event.meetingUrl),
        showAsFree: event.isFree,
      },
    });
  }, []);

  const updateEventFormDraft = useCallback((patch: Partial<EventDraft>) => {
    setEventForm((prev) => (prev ? { ...prev, draft: { ...prev.draft, ...patch } } : prev));
  }, []);

  const closeEventForm = useCallback(() => {
    setEventForm(null);
  }, []);

  const createEvent = useCallback(
    async (
      calendarId: string,
      accountEmail: string,
      draft: EventDraft
    ): Promise<CalendarEvent | null> => {
      try {
        const res = await client.calendar.createEvent(calendarId, accountEmail, draft);
        writeSession(APP_STORAGE_KEYS.lastNewEventCalendar, calendarId);
        setCalendarEvents((prev) =>
          [...prev.filter((e) => e.id !== res.event.id), res.event].sort(
            (a, b) => Date.parse(a.start) - Date.parse(b.start)
          )
        );
        pushToast({ text: `Added "${res.event.title}"`, tone: 'done' });
        return res.event;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not create event.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  const updateEvent = useCallback(
    async (
      eventId: string,
      draft: EventDraft,
      scope: SeriesScope = 'single'
    ): Promise<CalendarEvent | null> => {
      const prevEvent = calendarEventsRef.current.find((e) => e.id === eventId);
      setCalendarEvents((prev) =>
        prev.map((e) =>
          e.id === eventId
            ? {
                ...e,
                title: draft.title,
                start: draft.start,
                end: draft.end,
                isAllDay: draft.isAllDay,
                location: draft.location || null,
                notes: draft.notes || null,
                isFree: draft.showAsFree,
              }
            : e
        )
      );
      try {
        const res = await client.calendar.updateEvent(eventId, draft, scope);
        // UX-038: merge authoritative server res.event back into calendarEvents (alertMinutes, meetingUrl, webUrl, isRecurring).
        if (res.event) {
          setCalendarEvents((prev) =>
            prev
              .map((e) => (e.id === eventId ? res.event : e))
              .sort((a, b) => Date.parse(a.start) - Date.parse(b.start))
          );
        }
        pushToast({ text: 'Event updated', tone: 'done' });
        return res.event;
      } catch (err) {
        if (prevEvent) {
          setCalendarEvents((prev) =>
            prev.map((e) => (e.id === eventId ? prevEvent : e))
          );
        }
        pushToast({ text: err instanceof Error ? err.message : 'Could not update event.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  const saveEventForm = useCallback(
    async (scope: SeriesScope = 'single') => {
      if (!eventForm) return;
      if (eventForm.mode === 'create') {
        const created = await createEvent(
          eventForm.calendarId,
          eventForm.accountEmail,
          eventForm.draft
        );
        if (created) {
          setSelectedEventId(created.id);
          setEventForm(null);
        }
      } else if (eventForm.eventId) {
        const updated = await updateEvent(eventForm.eventId, eventForm.draft, scope);
        if (updated) setEventForm(null);
      }
    },
    [eventForm, createEvent, updateEvent]
  );

  const deleteEvent = useCallback(
    async (eventId: string, scope: SeriesScope = 'single', options?: { silent?: boolean }) => {
      const target = calendarEventsRef.current.find((e) => e.id === eventId);
      setCalendarEvents((prev) => prev.filter((e) => e.id !== eventId));
      if (selectedEventId === eventId) setSelectedEventId(null);
      if (eventForm?.eventId === eventId) setEventForm(null);
      try {
        await client.calendar.deleteEvent(eventId, scope);
        if (!options?.silent) {
          pushToast({
            text: target ? `Deleted "${target.title}"` : 'Event deleted',
            tone: 'done',
            action: target ? 'Undo' : undefined,
            onAction: target
              ? () => {
                  void createEvent(target.calendarId, target.accountEmail, {
                    title: target.title,
                    start: target.start,
                    end: target.end,
                    isAllDay: target.isAllDay,
                    location: target.location ?? '',
                    notes: target.notes ?? '',
                    repeatRule: null,
                    reminder: 'tenMinutes',
                    withMeet: Boolean(target.meetingUrl),
                    showAsFree: target.isFree,
                  });
                }
              : undefined,
          });
        }
      } catch (err) {
        if (target) {
          setCalendarEvents((prev) =>
            prev.some((e) => e.id === eventId)
              ? prev
              : [...prev, target].sort((a, b) => Date.parse(a.start) - Date.parse(b.start))
          );
        }
        pushToast({ text: err instanceof Error ? err.message : 'Could not delete event.', tone: 'failed' });
      }
    },
    [client, selectedEventId, eventForm, pushToast, createEvent]
  );

  const respondToInvite = useCallback(
    async (params: {
      eventId?: string | null;
      threadKey?: string | null;
      answer: InviteAnswer;
      wholeSeries?: boolean;
    }): Promise<boolean> => {
      try {
        await client.calendar.respondInvite(params);
        pushToast({ text: `Responded: ${params.answer}`, tone: 'done' });
        return true;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not send RSVP.', tone: 'failed' });
        return false;
      }
    },
    [client, pushToast]
  );

  const loadFreeTimes = useCallback(
    async (range: FreeTimesRange = 'nextThreeWorkdays'): Promise<FreeTimesResult | null> => {
      try {
        const res = await client.calendar.freeTimes({ range });
        setFreeTimes(res);
        return res;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not compute free times.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  // MARK: - Tasks & Projects Actions

  const refreshTasksAndProjects = useCallback(async () => {
    try {
      const [tSnap, pSnap] = await Promise.all([
        client.tasks.snapshot({ includeDone: true }),
        client.projects.snapshot(false),
      ]);
      setTodayTasks(tSnap.today);
      setAllTasks(tSnap.all);
      setTaskPile(tSnap.pile ?? []);
      applyProjectsSnapshot(pSnap);
    } catch (err) {
      pushToast({ text: err instanceof Error ? err.message : 'Could not refresh tasks.', tone: 'failed' });
    }
  }, [client, applyProjectsSnapshot, pushToast]);

  const undoTaskChange = useCallback(
    async (changeId: string) => {
      try {
        await client.tasks.undo(changeId);
        pushToast({ text: 'Undone', tone: 'done' });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not undo change.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const addTask = useCallback(
    async (params: {
      title: string;
      dueDate?: string | null;
      dueTime?: string | null;
      projectId?: number | null;
      priority?: TaskPriority;
      section?: string | null;
      recurring?: string | null;
      estimatedMinutes?: number | null;
    }): Promise<TodoTask | null> => {
      try {
        const res = await client.tasks.add(params);
        pushToast({
          text: `Added "${res.task.title}"`,
          tone: 'done',
          action: res.changeId ? 'Undo' : undefined,
          onAction: res.changeId ? () => void undoTaskChange(res.changeId!) : undefined,
        });
        return res.task;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not add task.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast, undoTaskChange]
  );

  const completeTask = useCallback(
    async (taskId: number) => {
      const prevTodayTask = todayTasksRef.current.find((t) => t.id === taskId);
      const prevAllTask = allTasksRef.current.find((t) => t.id === taskId);
      setTodayTasks((list) => list.filter((t) => t.id !== taskId));
      setAllTasks((list) => list.map((t) => (t.id === taskId ? { ...t, status: 'done', inProgress: false } : t)));
      try {
        const res = await client.tasks.complete(taskId);
        pushToast({
          text: 'Task completed',
          tone: 'done',
          action: res.changeId ? 'Undo' : undefined,
          onAction: res.changeId ? () => void undoTaskChange(res.changeId!) : undefined,
        });
      } catch (err) {
        if (prevTodayTask) {
          setTodayTasks((list) =>
            list.some((t) => t.id === taskId) ? list : [prevTodayTask, ...list]
          );
        }
        if (prevAllTask) {
          setAllTasks((list) =>
            list.map((t) => (t.id === taskId ? prevAllTask : t))
          );
        }
        pushToast({ text: err instanceof Error ? err.message : 'Could not complete task.', tone: 'failed' });
      }
    },
    [client, pushToast, undoTaskChange]
  );

  const uncompleteTask = useCallback(
    async (taskId: number) => {
      try {
        await client.tasks.uncomplete(taskId);
        pushToast({ text: 'Task reopened', tone: 'done' });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not reopen task.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const updateTask = useCallback(
    async (params: {
      taskId: number;
      title?: string;
      status?: StepStatus;
      priority?: TaskPriority;
      dueDate?: string | null;
      dueTime?: string | null;
      projectId?: number | null;
    }) => {
      try {
        await client.tasks.update(params);
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not update task.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const archiveTask = useCallback(
    async (taskId: number) => {
      try {
        const res = await client.tasks.softArchive(taskId);
        pushToast({
          text: res.mode === 'waitsForYes' ? 'Not archived yet. Confirm it in Woozy Todo.' : 'Task archived',
          tone: 'done',
          action: res.changeId ? 'Undo' : undefined,
          onAction: res.changeId ? () => void undoTaskChange(res.changeId!) : undefined,
        });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not archive task.', tone: 'failed' });
      }
    },
    [client, pushToast, undoTaskChange]
  );

  const loadStickyNote = useCallback(
    async (opts?: { date?: string | null; taskId?: number | null }): Promise<StickyNote | null> => {
      try {
        const note = await client.tasks.stickyGet(opts);
        // UX-032: synchronize ref immediately before returning so same-tick saveStickyNote never reads stale closure state.
        stickyNoteRef.current = note;
        setStickyNote(note);
        return note;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not load sticky note.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  const saveStickyNote = useCallback(
    async (
      content: string,
      target?: { date?: string | null; taskId?: number | null; base?: string }
    ) => {
      const current = stickyNoteRef.current;
      const date = target?.date !== undefined ? target.date : current?.date ?? null;
      const taskId = target?.taskId !== undefined ? target.taskId : current?.taskId ?? null;
      const base = target?.base !== undefined ? target.base : current?.base ?? '';
      if (!current && !target) return;
      try {
        const res = await client.tasks.stickySave({
          date,
          taskId,
          base,
          content,
        });
        const nowIso = new Date().toISOString();
        const scope: 'daily' | 'task' = typeof taskId === 'number' ? 'task' : 'daily';
        const nextNote: StickyNote = {
          scope,
          date: scope === 'daily' ? date : null,
          taskId: scope === 'task' ? taskId : null,
          content: res.mergedContent,
          base: res.mergedContent,
          updatedAt: nowIso,
        };
        stickyNoteRef.current = nextNote;
        setStickyNote(nextNote);
        // UX-014: broadcast sticky update to sibling Electron windows (Main Window <-> Floating To-Do Bar).
        if (stickyChannelRef.current) {
          try {
            stickyChannelRef.current.postMessage({
              originId: stickyChannelOriginRef.current,
              scope,
              date: nextNote.date,
              taskId: nextNote.taskId,
              content: res.mergedContent,
              updatedAt: nowIso,
            } satisfies StickyBroadcastPayload);
          } catch {
            // Ignore closed channel
          }
        }
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not save sticky note.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const setFlowAxis = useCallback(
    async (axis: FlowAxis) => {
      setFlowAxisState(axis);
      if (selectedProjectId !== null) {
        const nextDirs = { ...uiSettings.treeDirections, [String(selectedProjectId)]: axis };
        setUiSettings((prev) => ({ ...prev, treeDirections: nextDirs }));
        await client.settings.update({ ui: { treeDirections: nextDirs } }).catch(() => {});
      }
    },
    [client, selectedProjectId, uiSettings.treeDirections]
  );

  const toggleStageOpen = useCallback((stageCardId: string) => {
    setOpenStages((prev) => ({ ...prev, [stageCardId]: !prev[stageCardId] }));
  }, []);

  const createProject = useCallback(
    async (params: {
      name: string;
      icon?: string | null;
      color?: string | null;
      goal?: string | null;
      fromTaskId?: number | null;
      steps?: string[];
    }): Promise<Project | null> => {
      try {
        const res = await client.projects.create(params);
        setSelectedProjectId(res.project.id);
        pushToast({ text: `Created project "${res.project.name}"`, tone: 'done' });
        return res.project;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not create project.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  const updateProject = useCallback(
    async (params: {
      projectId: number;
      name?: string;
      icon?: string | null;
      color?: string | null;
      goal?: string | null;
      status?: ProjectStatus;
    }): Promise<Project | null> => {
      try {
        const res = await client.projects.update(params);
        setProjects((prev) => prev.map((p) => (p.id === res.project.id ? res.project : p)));
        if (res.detail) {
          setProjectDetails((prev) => ({ ...prev, [res.project.id]: res.detail! }));
        }
        return res.project;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not update project.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  const addProjectStep = useCallback(
    async (
      projectId: number | null,
      title: string,
      opts?: { after?: number[]; isIdea?: boolean }
    ): Promise<ProjectStep | null> => {
      try {
        const res = await client.projects.addStep({ projectId, title, ...opts });
        return res.step;
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not add step.', tone: 'failed' });
        return null;
      }
    },
    [client, pushToast]
  );

  const updateProjectStep = useCallback(
    async (params: {
      stepId: number;
      title?: string;
      status?: StepStatus;
      priority?: TaskPriority;
      isIdea?: boolean;
      projectId?: number | null;
      addAfter?: number[];
      removeAfter?: number[];
    }) => {
      try {
        await client.projects.updateStep(params);
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not update step.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const moveProjectStep = useCallback(
    async (projectId: number, stepId: number, afterStepId: number | null): Promise<boolean> => {
      try {
        await client.projects.moveStep(projectId, stepId, afterStepId);
        return true;
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Step cannot be moved there.',
          tone: 'failed',
        });
        return false;
      }
    },
    [client, pushToast]
  );

  const setStepLabel = useCallback(
    async (stepId: number, label: string | null, projectId?: number) => {
      try {
        await client.projects.setStepLabel(stepId, label, projectId);
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not update stage label.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const setStepDue = useCallback(
    async (
      stepId: number,
      opts: { dueDate?: string | null; text?: string | null; clearTime?: boolean }
    ) => {
      try {
        await client.projects.setStepDue({ stepId, ...opts });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not set due date.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  // MARK: - Settings, Profile, Accounts, Snippets & Navigation

  const updatePreferences = useCallback(
    async (patch: Partial<Preferences>) => {
      const prev = preferencesRef.current;
      setPreferences((cur) => ({ ...cur, ...patch }));
      // Sync reactive view state immediately for preferences that govern active views (MEDIUM-04, UX-006).
      if (patch.tasksOpenOn && patch.tasksOpenOn !== 'lastUsed') {
        setTasksViewState(patch.tasksOpenOn);
        writeSession(APP_STORAGE_KEYS.lastTasksView, patch.tasksOpenOn);
      }
      if (patch.tableSort) {
        setTableSort(patch.tableSort);
      }
      if (patch.treeDirection === 'horizontal' || patch.treeDirection === 'vertical') {
        setFlowAxisState(patch.treeDirection);
      }
      if (patch.receiptsStartOpen === 'open' || patch.receiptsStartOpen === 'folded') {
        const nextFold = patch.receiptsStartOpen === 'folded';
        setBulkFolded(nextFold);
        writeSession(APP_STORAGE_KEYS.lastBulkFolded, String(nextFold));
      }
      if (patch.showsCalendar === false && activePlaceRef.current === 'calendar') {
        setActivePlaceState('mail');
      }
      if (patch.showsTasks === false && activePlaceRef.current === 'tasks') {
        setActivePlaceState('mail');
      }
      if (typeof patch.checksForUpdates === 'boolean') {
        void client.updates.setAutoCheck(patch.checksForUpdates).catch(() => {});
      }
      try {
        const updated = await client.settings.update({ preferences: patch });
        setPreferences(updated.preferences);
        if (updated.ftue) {
          setFtueState(updated.ftue);
        }
      } catch (err) {
        setPreferences(prev);
        pushToast({ text: err instanceof Error ? err.message : 'Could not save setting.', tone: 'failed' });
      }
    },
    [client, pushToast, writeSession]
  );

  const updateAppearance = useCallback(
    async (patch: Partial<AppearanceSettings>) => {
      const prev = appearance;
      setAppearance((cur) => ({ ...cur, ...patch }));
      try {
        const updated = await client.settings.update({ appearance: patch });
        setAppearance(updated.appearance);
      } catch (err) {
        setAppearance(prev);
        pushToast({ text: err instanceof Error ? err.message : 'Could not save theme.', tone: 'failed' });
      }
    },
    [client, appearance, pushToast]
  );

  const updateUiSettings = useCallback(
    async (patch: Partial<UiPersistenceSettings>) => {
      const prev = uiSettings;
      setUiSettings((cur) => ({ ...cur, ...patch }));
      if (patch.homeShown === false && activePlaceRef.current === 'home') {
        setActivePlaceState('mail');
      }
      try {
        const updated = await client.settings.update({ ui: patch });
        setUiSettings(updated.ui);
      } catch (err) {
        setUiSettings(prev);
        pushToast({ text: err instanceof Error ? err.message : 'Could not save UI preference.', tone: 'failed' });
      }
    },
    [client, uiSettings, pushToast]
  );

  const resetSettingsTab = useCallback(
    async (tab: SettingsTab) => {
      try {
        const res = await client.settings.resetTab(tab);
        setPreferences(res.preferences);
        setAppearance(res.appearance);
        setUiSettings(res.ui);
        pushToast({ text: `Reset ${tab} settings to defaults`, tone: 'done' });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not reset tab.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const saveVoiceProfile = useCallback(
    async (profile: VoiceProfile) => {
      try {
        const res = await client.profile.save(profile);
        setVoiceProfile(res.profile);
        setProfileConfigured(true);
        pushToast({ text: 'Writing profile saved', tone: 'done' });
      } catch (err) {
        pushToast({ text: err instanceof Error ? err.message : 'Could not save profile.', tone: 'failed' });
      }
    },
    [client, pushToast]
  );

  const refreshAccountsList = useCallback(async () => {
    const res = await client.accounts.list();
    setAccountsMeta(res);
    const visibleFromMeta = res.accounts.filter((a) => !a.hidden).map((a) => a.account);
    setAccounts(visibleFromMeta);
  }, [client]);

  const updateAccountMeta = useCallback(
    async (params: {
      accountId: string;
      label?: string;
      colorIndex?: number;
      hidden?: boolean;
      signature?: string | null;
    }) => {
      await client.accounts.updateMeta(params);
      await refreshAccountsList();
    },
    [client, refreshAccountsList]
  );

  const addGmailAccount = useCallback(
    async (params: { email: string; label?: string; colorIndex?: number }) => {
      await client.accounts.addGmail(params);
      await refreshAccountsList();
      pushToast({ text: `Connected ${params.email}`, tone: 'done' });
    },
    [client, refreshAccountsList, pushToast]
  );

  const startOutlookDevice = useCallback(
    (params?: { clientId?: string; tenant?: string; label?: string; colorIndex?: number }) =>
      client.accounts.outlookDeviceStart(params),
    [client]
  );

  const pollOutlookDevice = useCallback(
    async (sessionId: string, cancel = false) => {
      const res = await client.accounts.outlookDevicePoll(sessionId, cancel);
      if (res.status === 'completed') {
        await refreshAccountsList();
        pushToast({ text: `Connected ${res.account?.email ?? 'Outlook'}`, tone: 'done' });
      }
      return res;
    },
    [client, refreshAccountsList, pushToast]
  );

  const testImapAccount = useCallback(
    (params: {
      email: string;
      password: string;
      imap?: Partial<ImapEndpoint>;
      smtp?: Partial<ImapEndpoint>;
      confirmGuessedServers?: boolean;
    }) => client.accounts.testImap(params),
    [client]
  );

  const addImapAccount = useCallback(
    async (params: {
      email: string;
      password: string;
      label?: string;
      colorIndex?: number;
      imap?: Partial<ImapEndpoint>;
      smtp?: Partial<ImapEndpoint>;
      confirmGuessedServers?: boolean;
    }) => {
      await client.accounts.addImap(params);
      await refreshAccountsList();
      pushToast({ text: `Connected ${params.email}`, tone: 'done' });
    },
    [client, refreshAccountsList, pushToast]
  );

  const removeAccount = useCallback(
    async (accountId: string) => {
      await client.accounts.remove(accountId);
      await refreshAccountsList();
      pushToast({ text: `Removed ${accountId}`, tone: 'done' });
    },
    [client, refreshAccountsList, pushToast]
  );

  const addSnippet = useCallback(
    (name: string, shortcut: string, body: string) => {
      const cleanName = name.trim();
      const cleanBody = body.trim();
      if (!cleanName || !cleanBody) return;
      const rawSc = shortcut.trim().toLowerCase().replace(/^;+/, '').replace(/\s+/g, '');
      const created: ReplySnippet = {
        id: `snip-${Date.now()}`,
        name: cleanName,
        shortcut: rawSc ? `;${rawSc}` : '',
        body: cleanBody,
      };
      setSnippets((prev) => {
        const next = [...prev, created];
        writeSession(APP_STORAGE_KEYS.replySnippets, JSON.stringify(next));
        return next;
      });
      void client.writing.snippets
        .save({
          id: created.id,
          name: created.name,
          shortcut: created.shortcut,
          body: created.body,
        })
        .catch(() => {});
    },
    [writeSession, client]
  );

  const removeSnippet = useCallback(
    (id: string) => {
      setSnippets((prev) => {
        const next = prev.filter((s) => s.id !== id);
        writeSession(APP_STORAGE_KEYS.replySnippets, JSON.stringify(next));
        return next;
      });
      void client.writing.snippets.delete(id).catch(() => {});
    },
    [writeSession, client]
  );

  // MARK: - v0.14.3 AI Connections, Routing, Health, Subscriptions, Native Google OAuth, FTUE & Updater Actions

  const refreshAiState = useCallback(async () => {
    const [listRes, presetsRes, healthRes, subsRes] = await Promise.all([
      client.ai.connections.list().catch(() => null),
      client.ai.connections.presets().catch(() => null),
      client.ai.health.get().catch(() => null),
      client.ai.subscriptions.detect().catch(() => null),
    ]);
    if (listRes) {
      setAiConnections(listRes.connections);
      setAiRoutingState(listRes.routing);
      setAiGeminiOAuth(listRes.geminiOAuth);
    }
    if (presetsRes) {
      setAiPresets(presetsRes.presets);
      setAiSubscriptionPresets(presetsRes.subscriptions);
    }
    if (healthRes) {
      setAiHealth(healthRes);
      if (healthRes.engine) setEngineStatus(healthRes.engine);
    }
    if (subsRes) {
      setAiSubscriptions(subsRes.subscriptions);
      setAiOnDeviceAvailable(subsRes.onDevice.available);
    }
  }, [client]);

  const refreshAiHealth = useCallback(async (): Promise<AIHealthGetResult | null> => {
    try {
      const res = await client.ai.health.get();
      setAiHealth(res);
      if (res.engine) setEngineStatus(res.engine);
      return res;
    } catch {
      return null;
    }
  }, [client]);

  const dismissAiHealthAlert = useCallback(
    async (id?: string) => {
      setAiHealth((prev) =>
        prev ? { ...prev, activeAlert: null, brokenCount: 0 } : prev
      );
      setStatus((prev) =>
        prev.aiHealthAlert ? { ...prev, aiHealthAlert: null, brokenAiCount: 0 } : prev
      );
      try {
        const res = await client.ai.health.dismiss(id);
        if (res?.health) {
          setAiHealth(res.health);
        }
      } catch {
        // Already dismissed optimistically
      }
    },
    [client]
  );

  const saveAiConnection = useCallback(
    async (params: AIConnectionSaveParams): Promise<AIConnectionSaveResult | null> => {
      try {
        const res = await client.ai.connections.save(params);
        setAiRoutingState(res.routing);
        await refreshAiState();
        pushToast({ text: `Saved ${res.connection.name}`, tone: 'done' });
        return res;
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not save AI connection.',
          tone: 'failed',
        });
        return null;
      }
    },
    [client, refreshAiState, pushToast]
  );

  const deleteAiConnection = useCallback(
    async (id: string, clearApiKey = true) => {
      try {
        const res = await client.ai.connections.delete(id, clearApiKey);
        setAiRoutingState(res.routing);
        await refreshAiState();
        pushToast({ text: 'Removed AI connection', tone: 'done' });
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not remove AI connection.',
          tone: 'failed',
        });
      }
    },
    [client, refreshAiState, pushToast]
  );

  const testAiConnection = useCallback(
    async (params: AIConnectionTestParams): Promise<AIConnectionTestResult | null> => {
      try {
        const res = await client.ai.connections.test(params);
        await refreshAiState();
        return res;
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'AI connection test failed.',
          tone: 'failed',
        });
        return null;
      }
    },
    [client, refreshAiState, pushToast]
  );

  const setAiRouting = useCallback(
    async (params: AIRoutingSetParams): Promise<AIRoutingPayload | null> => {
      try {
        const routing = await client.ai.routing.set(params);
        setAiRoutingState(routing);
        setPreferences((cur) => ({
          ...cur,
          draftWriter: routing.draftWriter,
          smartAutoSort: routing.smartAutoSort,
          promoAutoFold: routing.promoAutoFold,
          includeCrossThreadContext: routing.includeCrossThreadContext,
          sentMailVoiceMatching: routing.sentMailVoiceMatching,
          voiceSampleCount: routing.voiceSampleCount,
          customAutoSortLabels: [...routing.customAutoSortLabels],
          aiScannerRole:
            routing.scanner.kind === 'connection' ? routing.scanner.connectionId : 'automatic',
          aiWriterRole:
            routing.writer.kind === 'connection' ? routing.writer.connectionId : 'automatic',
        }));
        await refreshAiState();
        return routing;
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not update AI routing.',
          tone: 'failed',
        });
        return null;
      }
    },
    [client, refreshAiState, pushToast]
  );

  const detectAiSubscriptions = useCallback(async (): Promise<AISubscriptionsDetectResult | null> => {
    try {
      const res = await client.ai.subscriptions.detect();
      setAiSubscriptions(res.subscriptions);
      setAiOnDeviceAvailable(res.onDevice.available);
      return res;
    } catch {
      return null;
    }
  }, [client]);

  const loginAiSubscription = useCallback(
    async (params: {
      provider: AISubscriptionProvider;
      selectAsWriter?: boolean;
      loginHint?: string;
      enableConnection?: boolean;
    }): Promise<AISubscriptionLoginResult> => {
      const res = await client.ai.subscriptions.login(params);
      await refreshAiState();
      return res;
    },
    [client, refreshAiState]
  );

  const startGeminiOAuth = useCallback(
    (params?: { loginHint?: string; enableConnection?: boolean }) =>
      client.ai.connections.startGoogleGeminiOAuth(params),
    [client]
  );

  const pollGeminiOAuth = useCallback(
    async (params?: { sessionId?: string; cancel?: boolean }) => {
      const res = await client.ai.connections.googleGeminiOAuthStatus(params);
      if (res.status === 'completed' || res.signedIn) {
        await refreshAiState();
      }
      return res;
    },
    [client, refreshAiState]
  );

  const signOutGeminiOAuth = useCallback(async () => {
    const res = await client.ai.connections.signOutGoogleGemini();
    await refreshAiState();
    pushToast({ text: 'Signed out of Google Gemini', tone: 'done' });
    return res;
  }, [client, refreshAiState, pushToast]);

  const listNativeGmail = useCallback(async () => {
    const res = await client.accounts.gmail.listNative();
    setNativeGmailAccounts(res);
    return res;
  }, [client]);

  const startGmailOAuth = useCallback(
    (params?: { loginHint?: string; label?: string; colorIndex?: number }) =>
      client.accounts.gmail.startOAuth(params),
    [client]
  );

  const pollGmailOAuth = useCallback(
    async (params?: { sessionId?: string; cancel?: boolean }) => {
      const res = await client.accounts.gmail.oauthStatus(params);
      if (res.status === 'completed') {
        await Promise.all([
          refreshAccountsList(),
          listNativeGmail().catch(() => null),
          refreshMail().catch(() => null),
          refreshCalendar().catch(() => null),
        ]);
        if (res.email) {
          pushToast({ text: `Connected ${res.email}`, tone: 'done' });
        }
      }
      return res;
    },
    [client, refreshAccountsList, listNativeGmail, refreshMail, refreshCalendar, pushToast]
  );

  const signOutGmail = useCallback(
    async (params: { email?: string; accountId?: string }) => {
      const res = await client.accounts.gmail.signOut(params);
      await Promise.all([
        refreshAccountsList(),
        listNativeGmail().catch(() => null),
      ]);
      pushToast({ text: `Signed out of ${res.email}`, tone: 'done' });
      return res;
    },
    [client, refreshAccountsList, listNativeGmail, pushToast]
  );

  const importGmailOAuthClient = useCallback(
    async (params: { path?: string; json?: string }) => {
      const res = await client.accounts.gmail.importOAuthClient(params);
      await Promise.all([
        refreshAccountsList(),
        listNativeGmail().catch(() => null),
        refreshAiState(),
      ]);
      pushToast({ text: 'Imported Google OAuth client configuration', tone: 'done' });
      return res;
    },
    [client, refreshAccountsList, listNativeGmail, refreshAiState, pushToast]
  );

  const setWritingTonePreset = useCallback(
    async (preset: WritingTonePreset) => {
      await updatePreferences({ writingTonePreset: preset });
    },
    [updatePreferences]
  );

  const openFtue = useCallback((replay = true) => {
    setFtueReplay(replay);
    setFtueOpen(true);
  }, []);

  const closeFtue = useCallback(() => {
    setFtueOpen(false);
  }, []);

  const updateFtueState = useCallback(
    async (params: FTUEUpdateParams): Promise<FTUEState | null> => {
      try {
        const next = await client.ftue.update(params);
        setFtueState(next);
        setPreferences((cur) => ({
          ...cur,
          ftueCompleted: next.completed,
          ftueStep: next.currentStep,
        }));
        return next;
      } catch {
        return null;
      }
    },
    [client]
  );

  const completeFtue = useCallback(async (): Promise<FTUEState | null> => {
    setFtueOpen(false);
    try {
      const next = await client.ftue.complete();
      setFtueState(next);
      setPreferences((cur) => ({
        ...cur,
        ftueCompleted: true,
        ftueStep: next.currentStep,
      }));
      return next;
    } catch {
      setPreferences((cur) => ({ ...cur, ftueCompleted: true }));
      return null;
    }
  }, [client]);

  const resetFtue = useCallback(async (): Promise<FTUEState | null> => {
    try {
      const next = await client.ftue.reset();
      setFtueState(next);
      setPreferences((cur) => ({
        ...cur,
        ftueCompleted: false,
        ftueStep: 0,
      }));
      setFtueReplay(true);
      setFtueOpen(true);
      return next;
    } catch {
      return null;
    }
  }, [client]);

  const openUpdateDownload = useCallback(
    async (url?: string): Promise<{ ok: boolean; error?: string }> => {
      const target = url ?? updateDownloadUrl ?? undefined;
      const res = await client.updates.openDownload(target);
      if (!res.ok && res.error) {
        pushToast({ text: res.error, tone: 'failed' });
      }
      return res;
    },
    [client, updateDownloadUrl, pushToast]
  );

  const checkForUpdates = useCallback(
    async (options?: UpdaterCheckOptions): Promise<UpdateCheckResult> => {
      setIsCheckingUpdates(true);
      try {
        const res = await client.updates.check(options);
        setUpdateState(res);
        if (options?.userInitiated) {
          if (res.available && res.latestVersion) {
            pushToast({
              text: `Woozy Mail v${res.latestVersion} is available`,
              tone: 'note',
              action: 'Download',
              offer: true,
              durationMs: 9000,
              onAction: () => {
                void openUpdateDownload(res.release?.downloadUrl ?? res.release?.releaseUrl);
              },
            });
          } else if (res.status === 'up-to-date') {
            pushToast({
              text: `Woozy Mail v${res.currentVersion} is up to date`,
              tone: 'done',
            });
          } else if (res.status === 'error') {
            pushToast({
              text: res.error ?? 'Could not check for updates.',
              tone: 'failed',
            });
          }
        }
        return res;
      } finally {
        setIsCheckingUpdates(false);
      }
    },
    [client, pushToast, openUpdateDownload]
  );

  const setAutoUpdateCheck = useCallback(
    async (enabled: boolean) => {
      await updatePreferences({ checksForUpdates: enabled });
      await client.updates.setAutoCheck(enabled).catch(() => {});
      setUpdateState((prev) => ({ ...prev, autoCheckEnabled: enabled }));
    },
    [client, updatePreferences]
  );

  const setActivePlace = useCallback(
    (place: AppPlace) => {
      setActivePlaceState(place);
      writeSession(APP_STORAGE_KEYS.lastPlace, place);
    },
    [writeSession]
  );

  const setTasksView = useCallback(
    (view: TasksViewMode) => {
      setTasksViewState(view);
      writeSession(APP_STORAGE_KEYS.lastTasksView, view);
    },
    [writeSession]
  );

  const setCalendarSpan = useCallback(
    (span: CalendarSpan) => {
      setCalendarSpanState(span);
      writeSession(APP_STORAGE_KEYS.lastCalendarSpan, span);
    },
    [writeSession]
  );

  const openThreadInMail = useCallback(
    async (threadKey: string) => {
      setActivePlaceState('mail');
      await selectThread(threadKey);
    },
    [selectThread]
  );

  const openEventInCalendar = useCallback(
    (eventId: string) => {
      setActivePlaceState('calendar');
      setSelectedEventId(eventId);
      const ev = calendarEvents.find((e) => e.id === eventId);
      if (ev) {
        const d = new Date(ev.start);
        if (Number.isFinite(d.getTime())) setCalendarAnchorDate(formatIsoDate(d));
      }
    },
    [calendarEvents]
  );

  const openProjectInTasks = useCallback((projectId: number) => {
    setActivePlaceState('tasks');
    setSelectedProjectId(projectId);
  }, []);

  const refreshActivePlace = useCallback(async () => {
    if (activePlace === 'home') {
      await Promise.all([refreshMail(), refreshCalendar(), refreshTasksAndProjects()]);
    } else if (activePlace === 'mail') {
      await refreshMail();
    } else if (activePlace === 'calendar') {
      await refreshCalendar();
    } else {
      await refreshTasksAndProjects();
    }
  }, [activePlace, refreshMail, refreshCalendar, refreshTasksAndProjects]);

  const setMailFilter = useCallback(
    (filter: MailFilter) => {
      setMailFilterState(filter);
      setActiveUserLabelKeyState(null);
      if (
        filter === 'all' ||
        filter === 'left' ||
        filter === 'needsYou' ||
        filter === 'unread' ||
        filter === 'important' ||
        filter === 'starred'
      ) {
        writeSession(APP_STORAGE_KEYS.lastMailFilter, filter);
      }
    },
    [writeSession]
  );

  const toggleBulkFold = useCallback(() => {
    setBulkFolded((prev) => {
      const next = !prev;
      writeSession(APP_STORAGE_KEYS.lastBulkFolded, String(next));
      return next;
    });
  }, [writeSession]);

  const openSettings = useCallback((tab?: AppSettingsTab) => {
    if (tab) setSettingsTab(tab);
    setSettingsOpen(true);
  }, []);

  const closeSettings = useCallback(() => {
    setSettingsOpen(false);
  }, []);

  const toggleCommandBar = useCallback(() => {
    setCommandBarOpen((prev) => !prev);
  }, []);

  const toggleShortcuts = useCallback(() => {
    setShortcutsOpen((prev) => !prev);
  }, []);

  const setPaneWidth = useCallback(
    (boundary: PaneBoundary, width: number, persist = false) => {
      setPaneWidths((prev) => {
        const next = { ...prev, [boundary]: width };
        if (persist) savePaneWidths(next);
        return next;
      });
    },
    []
  );

  const resetPaneWidth = useCallback((boundary: PaneBoundary) => {
    setPaneWidths((prev) => {
      const next = { ...prev };
      delete next[boundary];
      savePaneWidths(next);
      return next;
    });
  }, []);

  const dismissDonePrompt = useCallback(() => {
    setDonePromptThreadKey(null);
  }, []);

  // Sync taskbar/tray badge count when running inside Electron Main Window (skipped in To-Do Bar scope per UX-019).
  useEffect(() => {
    if (isTodoBarScope) return;
    if (typeof window === 'undefined' || !window.woozy?.windowControls?.setBadgeCount) return;
    const count =
      preferences.dockBadge === 'off'
        ? 0
        : preferences.dockBadge === 'allUnread'
          ? mailRows.filter((r) => r.thread.isUnread && !r.thread.isBulk).length
          : needsYouCount;
    void window.woozy.windowControls.setBadgeCount(count).catch(() => {});
  }, [isTodoBarScope, preferences.dockBadge, mailRows, needsYouCount]);

  // Listen to native Electron tray / toast notification / mailto: / updater / power commands in Main Window only (UX-019).
  useEffect(() => {
    if (isTodoBarScope) return;
    if (typeof window === 'undefined' || !window.woozy?.onAppCommand) return;
    return window.woozy.onAppCommand((cmd) => {
      switch (cmd.type) {
        case 'open-thread':
          void openThreadInMail(cmd.threadKey);
          break;
        case 'open-event':
          openEventInCalendar(cmd.eventId);
          break;
        case 'new-email':
          setActivePlaceState('mail');
          openCompose();
          break;
        case 'compose-mailto': {
          setActivePlaceState('mail');
          const defaultAccountId =
            preferencesRef.current.newMailFrom !== 'lastUsed' &&
            accountsRef.current.some((a) => a.id === preferencesRef.current.newMailFrom)
              ? preferencesRef.current.newMailFrom
              : accountsRef.current[0]?.id ?? '';
          setComposeDraft({
            ...emptyComposeDraft(defaultAccountId),
            to: cmd.mailto.to.join(', '),
            cc: cmd.mailto.cc.join(', '),
            bcc: cmd.mailto.bcc.join(', '),
            showsCc: cmd.mailto.cc.length > 0,
            showsBcc: cmd.mailto.bcc.length > 0,
            subject: cmd.mailto.subject,
            body: cmd.mailto.body,
          });
          // It is written in Mail, wherever it was asked for.
          setActivePlaceState('mail');
          setComposeOpen(true);
          break;
        }
        case 'new-event':
          setActivePlaceState('calendar');
          openNewEventForm();
          break;
        case 'open-settings':
          openSettings();
          break;
        case 'check-for-updates':
          void checkForUpdates({ userInitiated: true });
          break;
        case 'update-available':
          setUpdateState((prev) => ({
            ...prev,
            status: 'available',
            available: true,
            latestVersion: cmd.release.version,
            release: cmd.release,
            checkedAt: new Date().toISOString(),
          }));
          if (notifiedUpdateVersionRef.current !== cmd.release.version) {
            notifiedUpdateVersionRef.current = cmd.release.version;
            pushToast({
              text: `Woozy Mail v${cmd.release.version} is available`,
              tone: 'note',
              action: 'Download',
              offer: true,
              durationMs: 9000,
              onAction: () => {
                void openUpdateDownload(cmd.release.downloadUrl || cmd.release.releaseUrl);
              },
            });
          }
          break;
        case 'refresh':
        case 'power-resume':
          void refreshActivePlace();
          void refreshAiHealth();
          break;
        case 'power-suspend':
          break;
      }
    });
  }, [
    isTodoBarScope,
    openThreadInMail,
    openEventInCalendar,
    openCompose,
    openNewEventForm,
    openSettings,
    checkForUpdates,
    openUpdateDownload,
    pushToast,
    refreshActivePlace,
    refreshAiHealth,
  ]);

  const retryBootstrap = useCallback(async () => {
    setLastError(null);
    if (bootstrapFnRef.current) {
      await bootstrapFnRef.current({ preserveDrafts: true });
    }
  }, []);

  const value: AppContextValue = {
    bridge: client,
    bridgeMode,
    bridgeConnectionState,
    bridgeStatus,
    hello,
    status,
    isBootstrapping,
    lastError,
    retryBootstrap,

    activePlace,
    setActivePlace,
    openThreadInMail,
    openEventInCalendar,
    openProjectInTasks,
    homeSnapshot,
    homeSelectedIndex,
    setHomeSelectedIndex,
    refreshActivePlace,

    mailRows,
    snoozedRows,
    archivedRows,
    filteredMailRows,
    looseEnds,
    looseEndsLooking,
    looseEndsFailure,
    lookForLeft,
    noReplyNeeded,
    draftNotNeeded,
    needsYouCount,
    accounts,
    contacts,
    followUps,
    accountErrors,
    engineStatus,
    lastMailSync,
    olderNotFetched,
    openThreadKey,
    openThreadDetail,
    loadingThread,
    selectedMailKey,
    setSelectedMailKey,
    mailFilter,
    setMailFilter,
    accountFilter,
    setAccountFilter,
    searchQuery,
    setSearchQuery,
    searchOpen,
    setSearchOpen,
    remoteSearchRows,
    isSearchingRemote,
    bulkFolded,
    visibleBulkKeys,
    setVisibleBulkKeys,
    toggleBulkFold,
    remoteImagesLoadedByThread,
    loadRemoteImagesForThread,
    plainTextByThread,
    togglePlainTextForThread,
    predrafts,
    parkedDrafts,
    scheduledSends,
    activeReadingPane,
    setActiveReadingPane,
    donePromptThreadKey,
    dismissDonePrompt,

    userLabels,
    userLabelCounts,
    userLabelUnreadCounts,
    activeUserLabelKey,
    userLabelRows,
    loadingUserLabelKey,
    labelPickerThreadKey,
    labelPickerAnchorRect,
    openLabelPicker,
    closeLabelPicker,
    setActiveUserLabelKey,
    toggleThreadLabel,
    createUserLabel,
    updateUserLabel,
    getSuggestedLabelsForRow,
    acceptSuggestedLabel,
    dismissSuggestedLabel,
    setLabelAIRule,

    selectThread,
    closeThread,
    refreshMail,
    searchAllMail,
    clearRemoteSearch,
    archiveThread,
    unarchiveThread,
    archiveAllBulk,
    markThreadRead,
    markThreadUnread,
    toggleStarred,
    toggleHandled,
    snoozeThread,
    unsnoozeThread,
    setFollowUp,
    clearFollowUp,
    setSenderRule,
    makeTaskFromThread,
    completeLinkedTask,
    undoLinkedTask,

    replyDraft,
    startReply,
    updateReplyDraft,
    generateReplyDraft,
    adjustReplyDraft,
    rewriteDraft,
    closeReplyPane,
    sendReply,

    rebriefThread,
    rebriefInbox,
    writingTones,
    activeWritingTone,
    setWritingTonePreset,
    activeWriterOverride,
    setActiveWriterOverride,
    sentMailVoiceMatching,
    voiceSampleCount,
    voiceSamples,

    composeOpen,
    composeDraft,
    openCompose,
    updateComposeDraft,
    generateComposeDraft,
    closeCompose,
    sendNewEmail,

    pendingSends,
    cancelPendingSend,
    scheduleSend,
    updateScheduledSend,
    cancelScheduledSend,

    calendars,
    calendarAccounts,
    calendarEvents,
    calendarSpan,
    setCalendarSpan,
    calendarAnchorDate,
    setCalendarAnchorDate,
    stepCalendarPeriod,
    goToCalendarToday,
    hiddenCalendarIds,
    toggleCalendarVisibility,
    showAllCalendars,
    calendarSets,
    activeCalendarSetId,
    applyCalendarSet,
    saveCalendarSet,
    deleteCalendarSet,
    selectedEventId,
    selectEvent: setSelectedEventId,
    eventForm,
    openNewEventForm,
    openEditEventForm,
    updateEventFormDraft,
    closeEventForm,
    saveEventForm,
    createEvent,
    updateEvent,
    deleteEvent,
    respondToInvite,
    freeTimes,
    loadFreeTimes,
    refreshCalendar,

    tasksView,
    setTasksView,
    todayTasks,
    allTasks,
    taskPile,
    projects,
    projectDetails,
    looseSteps,
    stepLabels,
    selectedProjectId,
    selectProject: setSelectedProjectId,
    flowAxis,
    setFlowAxis,
    selectedStepId,
    selectStep: setSelectedStepId,
    openStages,
    toggleStageOpen,
    flowLayout,
    tableSort,
    setTableSort,
    tableSortDir,
    setTableSortDir,
    tableScope,
    setTableScope,
    tableStatusFilter,
    setTableStatusFilter,
    tableHideDone,
    setTableHideDone,
    stickyNote,

    refreshTasksAndProjects,
    addTask,
    completeTask,
    uncompleteTask,
    updateTask,
    archiveTask,
    undoTaskChange,
    loadStickyNote,
    saveStickyNote,

    createProject,
    updateProject,
    addProjectStep,
    updateProjectStep,
    moveProjectStep,
    setStepLabel,
    setStepDue,

    toasts,
    visibleToasts,
    hasUndoableToast,
    pushToast,
    dismissToast,
    triggerToastAction,
    triggerToastExtra,
    undoNewestToast,

    preferences,
    appearance,
    uiSettings,
    voiceProfile,
    profileConfigured,
    listedAccounts: accountsMeta?.accounts ?? [],
    accountsMeta,
    snippets,
    addSnippet,
    removeSnippet,

    settingsOpen,
    settingsTab,
    openSettings,
    closeSettings,
    setSettingsTab,

    ftueState,
    ftueCompleted,
    ftueOpen,
    ftueReplay,
    openFtue,
    closeFtue,
    updateFtueState,
    completeFtue,
    resetFtue,

    aiConfig,
    aiConnections,
    aiRouting,
    aiPresets,
    aiSubscriptionPresets,
    aiSubscriptions,
    aiOnDeviceAvailable,
    aiGeminiOAuth,
    aiHealth,
    aiHealthAlert,
    brokenAiCount,
    geminiOAuthProgress,
    refreshAiState,
    refreshAiHealth,
    dismissAiHealthAlert,
    saveAiConnection,
    deleteAiConnection,
    testAiConnection,
    setAiRouting,
    detectAiSubscriptions,
    loginAiSubscription,
    startGeminiOAuth,
    pollGeminiOAuth,
    signOutGeminiOAuth,

    gmailOAuthProgress,
    nativeGmailAccounts,
    startGmailOAuth,
    pollGmailOAuth,
    signOutGmail,
    listNativeGmail,
    importGmailOAuthClient,

    updateState,
    isCheckingUpdates,
    currentAppVersion,
    latestAppVersion,
    updateAvailableVersion,
    updateDownloadUrl,
    checkForUpdates,
    openUpdateDownload,
    setAutoUpdateCheck,
    isWindowMaximized,

    commandBarOpen,
    setCommandBarOpen,
    toggleCommandBar,

    shortcutsOpen,
    setShortcutsOpen,
    toggleShortcuts,

    accountsModalOpen,
    setAccountsModalOpen,

    linkWarning,
    setLinkWarning,

    paneWidths,
    setPaneWidth,
    resetPaneWidth,

    updatePreferences,
    updateAppearance,
    updateUiSettings,
    resetSettingsTab,
    saveVoiceProfile,

    refreshAccountsList,
    updateAccountMeta,
    addGmailAccount,
    startOutlookDevice,
    pollOutlookDevice,
    testImapAccount,
    addImapAccount,
    removeAccount,
  };

  return <AppContext.Provider value={value}>{children}</AppContext.Provider>;
};

/** Consumes the reactive Woozy Mail app state context. Must be called inside `<AppProvider>`. */
export function useApp(): AppContextValue {
  const ctx = useContext(AppContext);
  if (!ctx) {
    throw new Error('useApp() must be used inside an <AppProvider>.');
  }
  return ctx;
}
