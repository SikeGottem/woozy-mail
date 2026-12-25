// Full-featured interactive in-memory DemoBridgeAdapter supporting every WoozyMailBridge JSON-RPC 2.0 method, realistic multi-account/calendar/DAG demo data, real FlowLayout & StepMove engines, and live push notifications.
import {
  BridgeRpcError,
  DEFAULT_PREFERENCES,
  RPC_ERROR_CODE,
  type AccountAuthMode,
  type AccountsListResponse,
  type AIConnection,
  type AIConnectionDeleteResult,
  type AIConnectionPreset,
  type AIConnectionPresetsResult,
  type AIConnectionSaveResult,
  type AIConnectionsListResult,
  type AIConnectionTestResult,
  type AIHealthAlert,
  type AIHealthDismissResult,
  type AIHealthGetResult,
  type AIProviderHealthState,
  type AIProviderKind,
  type AIRoleTarget,
  type AIRoutingPayload,
  type AISubscriptionInfo,
  type AISubscriptionLoginResult,
  type AISubscriptionPreset,
  type AISubscriptionProvider,
  type AISubscriptionsDetectResult,
  type AppearanceSettings,
  type AutoSortGroup,
  type BridgeEventMap,
  type BridgeEventName,
  type BridgeNotification,
  type Brief,
  type BriefImportance,
  type BriefLabel,
  type BuiltInAutoSortLabel,
  type CalendarEvent,
  type CalendarItem,
  type CalendarSet,
  type CalendarSnapshot,
  type ComposeFile,
  type ComposeNewEmailDraft,
  type DraftWriterChoice,
  type EngineStatus,
  type EventDraft,
  type ExternalStep,
  type FlowAxis,
  type FlowLayoutResult,
  type FollowUp,
  type FreeTimesRange,
  type FreeTimesResult,
  type FTUEState,
  type FTUEStepDescriptor,
  type GeminiOAuthStartResult,
  type GeminiOAuthStatusResult,
  type GeminiSignOutResult,
  type GmailImportOAuthClientResult,
  type GmailListNativeResult,
  type GmailOAuthStartResult,
  type GmailOAuthStatusResult,
  type GmailSignOutResult,
  type HomeSnapshot,
  type ImapEndpoint,
  type ImapTestResult,
  type InboxRow,
  type Invitation,
  type InviteAnswer,
  type ListedAccount,
  type LooseEndsResponse,
  type MailAccount,
  type MailAddress,
  type MailAttachment,
  type MailBriefAllResult,
  type MailBriefSingleResult,
  type MailDraftResult,
  type MailLabel,
  type MailLabelsApplyResponse,
  type MailLabelsListResponse,
  type MailLabelsThreadsResponse,
  type MailMessage,
  type MailSnapshot,
  type MailSnapshotGroups,
  type MailThread,
  type OutlookDevicePollResult,
  type OutlookDeviceStartResult,
  type ParkedDraft,
  type Preferences,
  type ProfileGetResult,
  type Project,
  type ProjectDetail,
  type ProjectStatus,
  type ProjectStep,
  type ProjectsSnapshot,
  type ReplySnippet,
  type SanitizedMessageHtml,
  type SavedDrafts,
  type ScheduledSend,
  type SenderRule,
  type SeriesScope,
  type ServiceStateResult,
  type SettingsBundle,
  type SettingsTab,
  type Snooze,
  type StepStatus,
  type StickyNote,
  type SyncStatus,
  type SystemHelloResult,
  type SystemPingResult,
  type TaskLink,
  type TaskPriority,
  type TasksSnapshot,
  type ThreadDetailResponse,
  type TodoTask,
  type UiPersistenceSettings,
  type UnsentDraft,
  type VoiceProfile,
  type WritingRewriteResult,
  type WritingToneStarter,
  type WritingTonesResult,
} from '../types/models';
import { computeFreeTimes, firstDayOfWeek } from '../utils/calendarLayout';
import {
  addLocalDays,
  formatIsoDate,
  mentionsAttachment,
  parseTaskQuickAdd,
  startOfLocalDay,
} from '../utils/dateParser';
import {
  cleanStepLabel,
  computeFlowLayoutResult,
  planStepMove,
} from '../utils/flowLayout';
import { buildHomeSnapshot } from '../utils/homeContent';
import { sanitizeEmailHtml } from '../utils/htmlSanitizer';
import { CROWD_THREADS, crowdEvents, crowdThread } from './demoCrowd';

/** How far back "Anything left?" goes, and the days of silence before an email counts as unanswered (LooseEnds.swift). */
const LOOSE_ENDS_DAYS = 60;
const LOOSE_ENDS_QUIET_DAYS = 3;

type NotificationListener = (notification: BridgeNotification) => void;

const OAUTH_ONLY_DOMAINS = new Set([
  'gmail.com',
  'googlemail.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'msn.com',
  'office365.com',
  'yahoo.com',
  'icloud.com',
  'me.com',
  'mac.com',
]);

const KNOWN_IMAP_PROVIDERS: Record<
  string,
  { imapHost: string; imapPort: number; smtpHost: string; smtpPort: number }
> = {
  'fastmail.com': {
    imapHost: 'imap.fastmail.com',
    imapPort: 993,
    smtpHost: 'smtp.fastmail.com',
    smtpPort: 465,
  },
  'fastmail.example': {
    imapHost: 'imap.fastmail.example',
    imapPort: 993,
    smtpHost: 'smtp.fastmail.example',
    smtpPort: 465,
  },
  'protonmail.ch': {
    imapHost: '127.0.0.1',
    imapPort: 1143,
    smtpHost: '127.0.0.1',
    smtpPort: 1025,
  },
  'zoho.com': {
    imapHost: 'imappro.zoho.com',
    imapPort: 993,
    smtpHost: 'smtppro.zoho.com',
    smtpPort: 465,
  },
};

const PREFERENCE_KEYS_BY_TAB: Record<SettingsTab, Array<keyof Preferences>> = {
  general: [
    'opensOn',
    'dockBadge',
    'clock',
    'checksForUpdates',
    'showsCalendar',
    'showsTasks',
    'railProjects',
    'notifications',
    'quietHours',
    'quietFrom',
    'quietTo',
    'eventAlerts',
    'eventAlertMinutes',
    'allDayMorning',
    'allDayHour',
    'taskReminders',
    'ftueCompleted',
    'ftueStep',
  ],
  accounts: ['newMailFrom'],
  mail: [
    'undoSendSeconds',
    'undoSeconds',
    'afterArchive',
    'marksReadOnOpen',
    'replyDefault',
    'remoteImages',
    'blockTrackers',
    'plainTextFirst',
    'refreshSeconds',
    'openingFilter',
    'receiptsStartOpen',
    'snoozeMorningHour',
    'snoozeWeekendHour',
    'snoozeLaterHours',
    'todayBesideMail',
    'secondLine',
    'smartAutoSort',
    'promoAutoFold',
    'customAutoSortLabels',
  ],
  calendar: [
    'weekStart',
    'calendarOpensOn',
    'eventLength',
    'newEventHour',
    'dayStartsHour',
    'showsWeekends',
    'newEventCalendar',
    'secondTimeZone',
  ],
  tasks: ['tasksOpenOn', 'treeDirection', 'tableSort'],
  writing: [
    'draftsAhead',
    'draftWriter',
    'writingTonePreset',
    'sentMailVoiceMatching',
    'voiceSampleCount',
    'includeCrossThreadContext',
    'aiScannerRole',
    'aiWriterRole',
  ],
  appearance: [
    'appearance',
    'font',
    'textSize',
    'corners',
    'surface',
    'selection',
    'depth',
    'dividers',
    'increaseContrast',
  ],
  shortcuts: [],
};

const VALID_PREFERENCE_KEYS = new Set<string>(Object.keys(DEFAULT_PREFERENCES));

const BUILT_IN_LABELS: readonly BuiltInAutoSortLabel[] = [
  { id: 'action', displayName: 'Action', symbolName: 'bolt.circle' },
  { id: 'finance', displayName: 'Finance', symbolName: 'creditcard' },
  { id: 'meeting', displayName: 'Meeting', symbolName: 'calendar' },
  { id: 'travel', displayName: 'Travel', symbolName: 'airplane' },
  { id: 'shipping', displayName: 'Delivery', symbolName: 'shippingbox' },
  { id: 'updates', displayName: 'Update', symbolName: 'bell' },
  { id: 'personal', displayName: 'Personal', symbolName: 'person' },
  { id: 'promo', displayName: 'Promo', symbolName: 'tag' },
];

const LABEL_META: Record<BriefLabel, BuiltInAutoSortLabel> = Object.fromEntries(
  BUILT_IN_LABELS.map((l) => [l.id, l])
) as Record<BriefLabel, BuiltInAutoSortLabel>;

const FTUE_STEP_DESCRIPTORS: readonly FTUEStepDescriptor[] = [
  {
    index: 0,
    number: 1,
    id: 'welcome',
    title: 'Welcome',
    shortTitle: 'Welcome',
    icon: 'sparkles',
    subtitle: 'A calm inbox, calendar, tasks, and drafts in your voice.',
  },
  {
    index: 1,
    number: 2,
    id: 'accounts',
    title: 'Connect Mail',
    shortTitle: 'Accounts',
    icon: 'at.badge.plus',
    subtitle: 'Connect Gmail, Outlook, iCloud, Fastmail, or IMAP now or later.',
  },
  {
    index: 2,
    number: 3,
    id: 'voice',
    title: 'AI & Your Voice',
    shortTitle: 'AI & Voice',
    icon: 'signature',
    subtitle: 'Set your name, sign-offs, and how drafted replies sound.',
  },
  {
    index: 3,
    number: 4,
    id: 'look',
    title: 'Look & Theme',
    shortTitle: 'Look',
    icon: 'paintpalette',
    subtitle: 'Pick a mood, theme, surface, and accent — updates live.',
  },
  {
    index: 4,
    number: 5,
    id: 'workspace',
    title: 'Workspace',
    shortTitle: 'Workspace',
    icon: 'square.grid.2x2',
    subtitle: 'Choose your places, inbox layout, and calendar basics.',
  },
  {
    index: 5,
    number: 6,
    id: 'focus',
    title: 'Focus & Safety',
    shortTitle: 'Focus',
    icon: 'bell.badge',
    subtitle: 'Tune notifications, quiet hours, privacy shields, and undo send.',
  },
  {
    index: 6,
    number: 7,
    id: 'ready',
    title: 'Ready',
    shortTitle: 'Ready',
    icon: 'checkmark.seal',
    subtitle: 'Review your setup at a glance and dive into Woozy Mail.',
  },
];

const WRITING_TONE_STARTERS: readonly WritingToneStarter[] = [
  {
    id: 'warm-concise',
    title: 'Warm & concise',
    icon: 'sun.max',
    styleText: 'Short, warm, direct sentences. No filler.',
    sampleCasual:
      "Hi Maya,\n\nSounds good, I'll look through the deck this afternoon and send notes before 2 pm.",
    sampleFormal:
      "Hi Elena,\n\nSounds good, I'll look through the deck this afternoon and send notes before 2 pm.",
  },
  {
    id: 'direct-crisp',
    title: 'Direct & crisp',
    icon: 'bolt',
    styleText:
      'Clear, brisk, and straight to the point. Lead with the decision or answer in the first line. Short sentences, plain words, no small talk, no exclamation marks.',
    sampleCasual: "Hi Maya,\n\nYes, I'll review the deck and send notes by 2 pm today.",
    sampleFormal: "Hi Elena,\n\nYes, I'll review the deck and send notes by 2 pm today.",
  },
  {
    id: 'friendly-detailed',
    title: 'Friendly & detailed',
    icon: 'bubble.left.and.text.bubble.right',
    styleText:
      'Approachable, thoughtful, and thorough. Acknowledge context briefly, lay out clear next steps, and keep a natural conversational tone without stiff corporate phrasing.',
    sampleCasual:
      "Hi Maya,\n\nThanks for pulling the deck together! I'll go through the launch slides this afternoon and send over my comments before 2 pm so we have plenty of buffer before 3.",
    sampleFormal:
      "Hi Elena,\n\nThanks for pulling the deck together! I'll go through the launch slides this afternoon and send over my comments before 2 pm so we have plenty of buffer before 3.",
  },
  {
    id: 'formal-polished',
    title: 'Formal & polished',
    icon: 'doc.plaintext',
    styleText:
      'Measured, courteous, and professional. Complete sentences, crisp structure, and a respectful tone suited to clients, partners, and formal correspondence.',
    sampleCasual:
      'Hi Maya,\n\nThank you for sharing the Friday launch deck. I will review the presentation this afternoon and provide my feedback prior to 2:00 pm.',
    sampleFormal:
      'Hi Elena,\n\nThank you for sharing the Friday launch deck. I will review the presentation this afternoon and provide my feedback prior to 2:00 pm.',
  },
];

const AI_PRESET_CATALOG: readonly AIConnectionPreset[] = [
  {
    id: 'jev',
    kind: 'jev',
    name: 'Jev (TypeSafe AI)',
    tagline: 'System 1 sorter · $0.042/1M · calibrated',
    costBadge: '$0.04/1M',
    privacyBadge: 'Sorter only',
    symbolName: 'slider.horizontal.3',
    supportsWriting: false,
    requiresApiKey: true,
    authMode: 'apiKey',
    recommendedRole: 'scanner',
    isLocal: false,
    defaultBaseUrl: 'https://api.typesafe.ai/v1/systemone',
    defaultScannerModel: 'jev-latest',
    defaultWriterModel: 'jev-latest',
    suggestedModels: [{ id: 'jev-latest', label: 'Jev Latest', hint: '$0.04/1M · calibrated' }],
  },
  {
    id: 'groq',
    kind: 'groq',
    name: 'Groq (Fast Free)',
    tagline: 'Free tier · ~150ms Jev-like speed',
    costBadge: 'Free tier',
    privacyBadge: 'Your API key',
    symbolName: 'hare',
    supportsWriting: true,
    requiresApiKey: true,
    authMode: 'apiKey',
    recommendedRole: 'scanner',
    isLocal: false,
    defaultBaseUrl: 'https://api.groq.com/openai/v1',
    defaultScannerModel: 'llama-3.1-8b-instant',
    defaultWriterModel: 'llama-3.3-70b-versatile',
    suggestedModels: [
      { id: 'llama-3.1-8b-instant', label: 'Llama 3.1 8B', hint: 'Free · ~150ms' },
      { id: 'llama-3.3-70b-versatile', label: 'Llama 3.3 70B', hint: 'Free · sharp writer' },
      { id: 'qwen/qwen3-32b', label: 'Qwen 3 32B', hint: 'Balanced' },
    ],
  },
  {
    id: 'gemini',
    kind: 'gemini',
    name: 'Google Gemini',
    tagline: 'Continue with Google · 1M context · fast scanner',
    costBadge: 'Google login',
    privacyBadge: 'Your API key',
    symbolName: 'sparkles',
    supportsWriting: true,
    requiresApiKey: true,
    authMode: 'googleOAuthOrApiKey',
    recommendedRole: 'both',
    isLocal: false,
    defaultBaseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    defaultScannerModel: 'gemini-2.5-flash-lite',
    defaultWriterModel: 'gemini-2.5-flash',
    suggestedModels: [
      { id: 'gemini-2.5-flash-lite', label: '2.5 Flash-Lite', hint: 'Free tier scanner' },
      { id: 'gemini-2.5-flash', label: '2.5 Flash', hint: 'Fast + sharp' },
      { id: 'gemini-2.5-pro', label: '2.5 Pro', hint: 'Deep reasoning' },
    ],
  },
  {
    id: 'openAI',
    kind: 'openAI',
    name: 'OpenAI',
    tagline: 'Fast nano/mini scanning & crisp replies',
    costBadge: 'API key',
    privacyBadge: 'Your API key',
    symbolName: 'bolt.circle',
    supportsWriting: true,
    requiresApiKey: true,
    authMode: 'apiKey',
    recommendedRole: 'writer',
    isLocal: false,
    defaultBaseUrl: 'https://api.openai.com/v1',
    defaultScannerModel: 'gpt-4.1-nano',
    defaultWriterModel: 'gpt-4.1-mini',
    suggestedModels: [
      { id: 'gpt-4.1-nano', label: 'GPT-4.1 nano', hint: 'Cheapest scanner' },
      { id: 'gpt-4.1-mini', label: 'GPT-4.1 mini', hint: 'Balanced' },
      { id: 'gpt-4.1', label: 'GPT-4.1', hint: 'Top writing' },
    ],
  },
  {
    id: 'anthropic',
    kind: 'anthropic',
    name: 'Anthropic API',
    tagline: 'Direct Claude API · fast Haiku & Sonnet',
    costBadge: 'API key',
    privacyBadge: 'Your API key',
    symbolName: 'wand.and.stars',
    supportsWriting: true,
    requiresApiKey: true,
    authMode: 'apiKey',
    recommendedRole: 'writer',
    isLocal: false,
    defaultBaseUrl: 'https://api.anthropic.com/v1',
    defaultScannerModel: 'claude-haiku-4-5',
    defaultWriterModel: 'claude-sonnet-4-6',
    suggestedModels: [
      { id: 'claude-haiku-4-5', label: 'Haiku 4.5', hint: 'Fast scanner' },
      { id: 'claude-sonnet-4-6', label: 'Sonnet 4.6', hint: 'Best writing' },
    ],
  },
  {
    id: 'openRouter',
    kind: 'openRouter',
    name: 'OpenRouter',
    tagline: 'One key for 100+ free & top models',
    costBadge: 'Free + paid',
    privacyBadge: 'Your API key',
    symbolName: 'arrow.triangle.branch',
    supportsWriting: true,
    requiresApiKey: true,
    authMode: 'apiKey',
    recommendedRole: 'both',
    isLocal: false,
    defaultBaseUrl: 'https://openrouter.ai/api/v1',
    defaultScannerModel: 'google/gemini-2.5-flash-lite',
    defaultWriterModel: 'anthropic/claude-sonnet-4.6',
    suggestedModels: [
      { id: 'google/gemini-2.5-flash-lite', label: 'Gemini Flash-Lite', hint: 'Cheapest' },
      { id: 'openai/gpt-4.1-mini', label: 'GPT-4.1 mini', hint: 'Balanced' },
      { id: 'anthropic/claude-sonnet-4.6', label: 'Claude Sonnet', hint: 'Best writing' },
    ],
  },
  {
    id: 'ollama',
    kind: 'ollama',
    name: 'Ollama (Local)',
    tagline: '100% private local models · $0 forever',
    costBadge: '$0 Local',
    privacyBadge: 'Localhost',
    symbolName: 'desktopcomputer',
    supportsWriting: true,
    requiresApiKey: false,
    authMode: 'none',
    recommendedRole: 'both',
    isLocal: true,
    defaultBaseUrl: 'http://127.0.0.1:11434/v1',
    defaultScannerModel: 'qwen3:4b',
    defaultWriterModel: 'qwen3:8b',
    suggestedModels: [
      { id: 'qwen3:4b', label: 'Qwen 3 4B', hint: '$0 local fast' },
      { id: 'gemma3:4b', label: 'Gemma 3 4B', hint: '$0 local light' },
      { id: 'llama3.2', label: 'Llama 3.2', hint: '$0 classic' },
    ],
  },
  {
    id: 'lm-studio',
    kind: 'customOpenAI',
    name: 'LM Studio (Local)',
    tagline: 'Run GGUF models locally via LM Studio OpenAI server',
    costBadge: '$0 Local',
    privacyBadge: 'Localhost',
    symbolName: 'desktopcomputer',
    supportsWriting: true,
    requiresApiKey: false,
    authMode: 'none',
    recommendedRole: 'both',
    isLocal: true,
    defaultBaseUrl: 'http://127.0.0.1:1234/v1',
    defaultScannerModel: 'local-model',
    defaultWriterModel: 'local-model',
    suggestedModels: [{ id: 'local-model', label: 'Active LM Studio model', hint: 'Local server' }],
  },
  {
    id: 'customOpenAI',
    kind: 'customOpenAI',
    name: 'Custom / Proxy',
    tagline: 'Antigravity proxy, LM Studio, LiteLLM',
    costBadge: 'Custom',
    privacyBadge: 'Your endpoint',
    symbolName: 'network',
    supportsWriting: true,
    requiresApiKey: false,
    authMode: 'apiKey',
    recommendedRole: 'both',
    isLocal: false,
    defaultBaseUrl: 'http://127.0.0.1:8080/v1',
    defaultScannerModel: 'gemini-2.5-flash-lite',
    defaultWriterModel: 'gemini-2.5-flash',
    suggestedModels: [
      { id: 'gemini-2.5-flash-lite', label: 'Flash-Lite', hint: 'Fast scanner' },
      { id: 'gpt-4.1-mini', label: 'GPT-4.1 mini', hint: 'Balanced' },
      { id: 'claude-sonnet-4-6', label: 'Sonnet 4.6', hint: 'Top writing' },
    ],
  },
];

const AI_SUBSCRIPTION_PRESETS: readonly AISubscriptionPreset[] = [
  {
    provider: 'claude',
    displayName: 'Claude Code',
    subscriptionLabel: 'Claude Pro / Max',
    modelTierSummary: 'Claude Sonnet & Opus via local CLI',
    cliName: 'claude',
    signInCommand: 'claude auth login',
    installCommand: 'npm install -g @anthropic-ai/claude-code',
    supportsGoogleOAuth: false,
  },
  {
    provider: 'codex',
    displayName: 'OpenAI Codex',
    subscriptionLabel: 'ChatGPT Plus / Pro',
    modelTierSummary: 'OpenAI reasoning models via Codex CLI',
    cliName: 'codex',
    signInCommand: 'codex login',
    installCommand: 'npm install -g @openai/codex',
    supportsGoogleOAuth: false,
  },
  {
    provider: 'gemini',
    displayName: 'Google Gemini',
    subscriptionLabel: 'Google Account / AI Pro',
    modelTierSummary: 'Gemini 2.5 via native Google Sign-In',
    cliName: 'gemini',
    signInCommand: 'Continue with Google',
    installCommand: 'npm install -g @google/gemini-cli',
    supportsGoogleOAuth: true,
  },
];

const BUILT_IN_AI_KINDS = new Set<AIProviderKind>([
  'gemini',
  'groq',
  'jev',
  'openAI',
  'anthropic',
  'openRouter',
  'ollama',
  'customOpenAI',
]);

const DEMO_FORBIDDEN_LABEL_IDS = new Set([
  'TRASH',
  'BIN',
  'SPAM',
  'JUNK',
  'DRAFT',
  'DRAFTS',
  'DELETED',
  '\\DELETED',
  'DELETED ITEMS',
  'JUNK EMAIL',
]);

const DEMO_RESERVED_SYSTEM_LABEL_IDS = new Set([
  'INBOX',
  'SENT',
  'UNREAD',
  'STARRED',
  'IMPORTANT',
  'CHAT',
  'CATEGORY_PERSONAL',
  'CATEGORY_SOCIAL',
  'CATEGORY_PROMOTIONS',
  'CATEGORY_UPDATES',
  'CATEGORY_FORUMS',
  '\\SEEN',
  '\\FLAGGED',
  '\\ANSWERED',
  '\\DRAFT',
  '\\RECENT',
]);

function isDemoForbiddenLabel(id: string): boolean {
  return DEMO_FORBIDDEN_LABEL_IDS.has(id.trim().toUpperCase());
}

function isDemoSystemLabel(id: string): boolean {
  const upper = id.trim().toUpperCase();
  if (!upper) return true;
  if (upper.startsWith('CATEGORY_') || upper.startsWith('\\')) return true;
  return DEMO_FORBIDDEN_LABEL_IDS.has(upper) || DEMO_RESERVED_SYSTEM_LABEL_IDS.has(upper);
}

function normalizeDemoColorHex(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim().toLowerCase();
  const body = trimmed.startsWith('#') ? trimmed.slice(1) : trimmed;
  if (!/^[0-9a-f]{6}$/.test(body)) return null;
  return `#${body}`;
}

function normalizeDemoLabelIds(raw: readonly string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const id of raw) {
    const trimmed = String(id).trim();
    if (!trimmed || isDemoSystemLabel(trimmed) || seen.has(trimmed)) continue;
    seen.add(trimmed);
    out.push(trimmed);
  }
  return out.sort();
}

function validateDemoLabelName(raw: unknown): string {
  const name = typeof raw === 'string' ? raw.trim() : '';
  if (!name) {
    throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Enter a label name.', {
      errorType: 'INVALID_PARAMS',
    });
  }
  if (name.length > 80) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      'Label name must be 80 characters or fewer.',
      { errorType: 'INVALID_PARAMS' }
    );
  }
  if (/[\x00-\x1f\x7f]/.test(name)) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      'Label name contains invalid characters.',
      { errorType: 'INVALID_PARAMS' }
    );
  }
  if (isDemoForbiddenLabel(name)) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.SAFETY_VIOLATION,
      `'${name}' is a reserved mailbox folder and cannot be created as a label.`,
      { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: name }
    );
  }
  if (isDemoSystemLabel(name)) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      `'${name}' is a reserved system label name.`,
      { errorType: 'INVALID_PARAMS' }
    );
  }
  return name;
}

const DEMO_MAX_AI_RULE_LENGTH = 240;

function validateDemoAiRule(raw: unknown): string | null {
  if (raw === null || raw === undefined) return null;
  if (typeof raw !== 'string') {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      "Parameter 'aiRule' must be a string or null.",
      { errorType: 'INVALID_PARAMS' }
    );
  }
  const normalized = raw
    .replace(/[\r\n\t]+/g, ' ')
    .replace(/[\x00-\x1f\x7f]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  if (!normalized) return null;
  return normalized.slice(0, DEMO_MAX_AI_RULE_LENGTH);
}

function validateDemoLabelMutation(add: readonly string[], remove: readonly string[]): void {
  for (const raw of [...add, ...remove]) {
    const trimmed = String(raw).trim();
    if (!trimmed) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Label ID cannot be empty.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    if (isDemoForbiddenLabel(trimmed)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.',
        { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: trimmed }
      );
    }
    if (isDemoSystemLabel(trimmed)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `System label '${trimmed}' cannot be changed here. Use Archive, Star, or Mark as unread instead.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (/[\x00-\x1f\x7f]/.test(trimmed)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Label ID contains invalid control characters.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
  }
}

function validateAiBaseUrlOrThrow(rawUrl: string): string {
  const trimmed = rawUrl.trim();
  if (!trimmed) return '';
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, `Invalid AI base URL '${trimmed}'.`, {
      errorType: 'INVALID_PARAMS',
    });
  }
  const proto = parsed.protocol.toLowerCase();
  const host = parsed.hostname.toLowerCase();
  const isLoopback = host === '127.0.0.1' || host === 'localhost' || host === '::1' || host === '[::1]';
  if (proto === 'https:') {
    return parsed.toString().replace(/\/+$/, '');
  }
  if (proto === 'http:' && isLoopback) {
    return parsed.toString().replace(/\/+$/, '');
  }
  throw new BridgeRpcError(
    RPC_ERROR_CODE.SAFETY_VIOLATION,
    'Remote AI endpoints must use HTTPS. Plaintext HTTP is allowed only for local loopback (127.0.0.1 / localhost).',
    { errorType: 'SAFETY_VIOLATION' }
  );
}

function normalizeSnippetShortcut(raw: string): string {
  const trimmed = raw.trim().toLowerCase();
  if (!trimmed) return '';
  const stripped = trimmed.replace(/^;+/, '');
  return stripped ? `;${stripped}` : '';
}

function applyDemoTone(text: string, tone: string): string {
  switch (tone.toLowerCase()) {
    case 'direct-crisp': {
      const parts = text.split('\n\n');
      if (parts.length >= 3) {
        const middle = parts.slice(1, -1).join(' ');
        const firstSentence = middle.split(/(?<=[.?!])\s+/)[0] ?? middle;
        return [parts[0], firstSentence, parts[parts.length - 1]].join('\n\n');
      }
      return text;
    }
    case 'formal-polished':
      return text.replace(/Cheers,\n/g, 'Kind Regards,\n').replace(/^Hey /gm, 'Dear ');
    case 'friendly-detailed': {
      const parts = text.split('\n\n');
      if (parts.length >= 3) {
        const middle = parts.slice(1, -1).join(' ');
        const extended = middle.includes('Let me know')
          ? middle
          : `${middle} Let me know if you need anything else from my side.`;
        return [parts[0], extended, parts[parts.length - 1]].join('\n\n');
      }
      return text;
    }
    default:
      return text;
  }
}

interface InternalTaskRecord {
  id: number;
  title: string;
  status: StepStatus;
  priority: TaskPriority;
  dueDate: string | null;
  dueTime: string | null;
  sortOrder: number;
  isIdea: boolean;
  projectId: number | null;
  after: number[];
  section: string | null;
  estimatedMinutes: number | null;
  recurring: string | null;
  description: string | null;
  originSender: string | null;
  originUrl: string | null;
  stickyNote: string | null;
  archived: boolean;
  /** Days since anyone touched it. Any change to the task clears it. */
  untouchedDays?: number | null;
}

interface InternalProjectRecord {
  id: number;
  name: string;
  icon: string | null;
  color: string | null;
  status: ProjectStatus;
  goal?: string | null;
}

export type DemoScenarioName = 'standard' | 'invites' | 'signedOut' | 'ftue' | 'aiAlert' | 'crowded';

export interface DemoBridgeAdapterOptions {
  /** Enable BroadcastChannel cross-window sync between Main Window and Floating To-Do Bar. */
  crossWindowSync?: boolean;
  /** Optional demo scenario matching Swift WoozyMailBridge `--demo-scenario`. */
  scenario?: DemoScenarioName;
}

const DEMO_SYNC_CHANNEL_NAME = 'woozy-demo-sync';

type DemoSyncMessage =
  | {
      originId: string;
      domain: 'tasks';
      reason: BridgeEventMap['tasks.updated']['reason'];
      tasks: Array<[number, InternalTaskRecord]>;
      projects: Array<[number, InternalProjectRecord]>;
      stepLabels: Array<[number, string]>;
      treeDirections: Array<[number, FlowAxis]>;
      idCounter: number;
    }
  | {
      originId: string;
      domain: 'sticky';
      scope: 'daily' | 'task';
      date: string | null;
      taskId: number | null;
      content: string;
      updatedAt: string;
    }
  | {
      originId: string;
      domain: 'settings';
      preferences: Preferences;
      appearance: AppearanceSettings;
      uiSettings: UiPersistenceSettings;
    };

function isVitestRuntime(): boolean {
  try {
    return (
      typeof process !== 'undefined' &&
      Boolean(process.env && (process.env.VITEST || process.env.NODE_ENV === 'test'))
    );
  } catch {
    return false;
  }
}

interface UndoEntry {
  changeId: string;
  taskId: number;
  before: InternalTaskRecord | null;
  afterSnapshot: InternalTaskRecord | null;
}

interface OutlookDemoSession {
  id: string;
  label: string;
  colorIndex: number;
  polls: number;
  cancelled: boolean;
  expiresAt: number;
}

interface GoogleOAuthDemoSession {
  id: string;
  purpose: 'gmail' | 'gemini';
  loginHint: string | null;
  label: string | null;
  colorIndex: number;
  enableConnection: boolean;
  authUrl: string;
  status:
    | 'pending'
    | 'waitingBrowser'
    | 'exchangingToken'
    | 'completed'
    | 'cancelled';
  email: string | null;
}

interface InternalAIConnection {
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
  scannerModel: string;
  writerModel: string;
  enabled: boolean;
  hasApiKey: boolean;
  suggestedModels: Array<{ id: string; label: string; hint: string }>;
}

/** 3-way line merge matching StickyNote.swift so concurrent sticky edits never clobber. */
function mergeStickyContent(
  base: string,
  current: string,
  mine: string
): { merged: string; hadConcurrentMerge: boolean } {
  if (current === base) return { merged: mine, hadConcurrentMerge: false };
  if (mine === base) return { merged: current, hadConcurrentMerge: false };
  if (current === mine) return { merged: mine, hadConcurrentMerge: false };

  const baseLines = base.split(/\r?\n/);
  const curLines = current.split(/\r?\n/);
  const myLines = mine.split(/\r?\n/);
  const baseSet = new Set(baseLines);
  const myAdditions = myLines.filter((line) => !baseSet.has(line) && !curLines.includes(line));
  return {
    merged: [...curLines, ...myAdditions].join('\n'),
    hadConcurrentMerge: true,
  };
}

function makeAddr(name: string | null, email: string): MailAddress {
  return { name, email, displayName: name && name.trim().length > 0 ? name : email };
}

function deepClone<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

/**
 * Full-featured interactive DemoBridgeAdapter matching every method of Swift `WoozyMailBridge`.
 * Runs 100% in memory with zero disk writes and zero external network calls.
 */
export class DemoBridgeAdapter {
  private readonly startedAt = Date.now();
  private readonly scenario: DemoScenarioName;
  private readonly originId = `demo-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  private syncChannel: BroadcastChannel | null = null;
  private seq = 0;
  private listeners = new Set<NotificationListener>();
  private idCounter = 600;
  private changeCounter = 100;

  // Accounts & Mail
  private accounts: MailAccount[] = [];
  private accountAuthModes = new Map<string, AccountAuthMode>();
  private nativeGoogleEmails = new Set<string>(['alex@woozy.example', 'studio@woozy.example']);
  private googleOAuthClientConfigured = true;
  private googleOAuthSessions = new Map<string, GoogleOAuthDemoSession>();
  private activeGmailOAuthSessionId: string | null = null;
  private activeGeminiOAuthSessionId: string | null = null;
  private hiddenAccounts = new Set<string>();
  private signatures = new Map<string, string>();
  private imapConfigs = new Map<string, { imap: ImapEndpoint; smtp: ImapEndpoint }>();
  private inboxThreads: MailThread[] = [];
  private archivedThreads: MailThread[] = [];
  private sentThreads: MailThread[] = [];
  private userLabels: MailLabel[] = [];
  private dismissedLabelSuggestions = new Set<string>();
  private briefs = new Map<string, Brief>();
  private cannedDrafts = new Map<string, Record<string, string>>();
  private rawHtmlBodies = new Map<string, string>();
  private invitesByThread = new Map<string, Invitation>();
  private taskLinks = new Map<string, TaskLink>();
  private snoozes = new Map<string, Snooze>();
  private followUps = new Map<string, FollowUp>();
  private senderRules = new Map<string, SenderRule>();
  private handledMarks = new Map<string, string>();
  /** What "Anything left?" was told needs nothing more. */
  private letGo = new Map<string, string>();
  private mailboxDrafts: UnsentDraft[] = [];
  private lookedForLooseEndsAt: string | null = null;
  private scheduledSends: ScheduledSend[] = [];
  private savedDrafts: SavedDrafts = { replies: {}, newEmail: null };
  private lastMailSync: string;
  private outlookSessions = new Map<string, OutlookDemoSession>();

  // Writing Snippets & Voice
  private snippets: ReplySnippet[] = [
    {
      id: 'snip-cal',
      name: 'Share booking link',
      shortcut: ';cal',
      body: 'Happy to chat — feel free to grab a slot here: https://cal.woozy.example/alex',
    },
    {
      id: 'snip-gotit',
      name: 'Quick confirmation',
      shortcut: ';gotit',
      body: 'Got it, thanks! I will take a look and get back to you shortly.',
    },
  ];

  // Multi-Provider AI Connections, Routing & Health (v0.14.3)
  private aiConnections = new Map<string, InternalAIConnection>();
  private aiScannerTarget: AIRoleTarget = { kind: 'connection', connectionId: 'groq' };
  private aiWriterTarget: AIRoleTarget = { kind: 'connection', connectionId: 'gemini' };
  private geminiOAuthEmail: string | null = 'alex@woozy.example';
  private aiHealthStates = new Map<string, AIProviderHealthState>();
  private aiActiveAlert: AIHealthAlert | null = null;

  // Calendar & Calendar Sets
  private calendars: CalendarItem[] = [];
  private events: CalendarEvent[] = [];
  private calendarSets: CalendarSet[] = [
    { id: 'set-client', name: 'Client work', shownIds: ['freelance', 'primary'] },
    { id: 'set-personal-uni', name: 'Personal & Uni', shownIds: ['primary', 'uni'] },
  ];
  private calendarLoadedFrom: string;
  private calendarLoadedTo: string;

  // Tasks, Projects & Stickies
  private projects = new Map<number, InternalProjectRecord>();
  private tasks = new Map<number, InternalTaskRecord>();
  private stepLabels = new Map<number, string>();
  private treeDirections = new Map<number, FlowAxis>();
  private undoLog = new Map<string, UndoEntry>();
  private lastUndoChangeId: string | null = null;
  private dailyStickies = new Map<string, { content: string; updatedAt: string }>();

  // Settings, Profile & FTUE
  private preferences: Required<Preferences> = {
    ...DEFAULT_PREFERENCES,
    ftueCompleted: true,
    ftueStep: 6,
    customAutoSortLabels: ['Clients', 'Studio'],
    aiScannerRole: 'groq',
    aiWriterRole: 'gemini',
  };
  private appearance: AppearanceSettings = {
    theme: 'classic',
    accent: null,
    themeColours: {},
  };
  private uiSettings: UiPersistenceSettings = {
    homeShown: true,
    homeWallpaper: true,
    calendarHidden: [],
    treeDirections: {},
  };
  private ftueCompleted = true;
  private ftueCurrentStep = 6;
  private ftueVisitedSteps: number[] = [0, 1, 2, 3, 4, 5, 6];
  private ftueSkippedSteps: number[] = [];
  private ftueCompletedAt: string | null = new Date().toISOString();
  private voiceProfile: VoiceProfile = {
    name: 'Alex',
    fullName: 'Alex Chen',
    casualSignOff: 'Cheers,\nAlex',
    formalSignOff: 'Kind Regards,\nAlex Chen',
    style: 'Short, warm, direct sentences. No filler.',
    likeness: '',
  };

  constructor(now: Date = new Date(), options?: DemoBridgeAdapterOptions) {
    this.scenario = options?.scenario ?? 'standard';
    const monday = firstDayOfWeek(now, 'monday');
    this.calendarLoadedFrom = addLocalDays(monday, -7).toISOString();
    this.calendarLoadedTo = addLocalDays(monday, 14).toISOString();
    this.lastMailSync = now.toISOString();
    this.seedAiAndScenario(now);
    this.seed(now);

    const enableSync =
      options?.crossWindowSync !== undefined
        ? options.crossWindowSync
        : typeof window !== 'undefined' &&
          typeof BroadcastChannel !== 'undefined' &&
          !isVitestRuntime();

    if (enableSync && typeof BroadcastChannel !== 'undefined') {
      try {
        this.syncChannel = new BroadcastChannel(DEMO_SYNC_CHANNEL_NAME);
        this.syncChannel.onmessage = (event: MessageEvent<DemoSyncMessage>) => {
          this.handleCrossWindowMessage(event.data);
        };
      } catch {
        this.syncChannel = null;
      }
    }
  }

  /** Closes cross-window BroadcastChannel and clears listeners. */
  dispose(): void {
    try {
      this.syncChannel?.close();
    } catch {
      // Ignore close errors
    }
    this.syncChannel = null;
    this.listeners.clear();
  }

  private broadcastSync(message: DemoSyncMessage): void {
    if (!this.syncChannel) return;
    try {
      this.syncChannel.postMessage(message);
    } catch {
      // Ignore postMessage errors on closed channels
    }
  }

  private handleCrossWindowMessage(msg: DemoSyncMessage | null | undefined): void {
    if (!msg || typeof msg !== 'object' || msg.originId === this.originId) return;
    if (msg.domain === 'tasks') {
      this.tasks = new Map(deepClone(msg.tasks));
      this.projects = new Map(deepClone(msg.projects));
      this.stepLabels = new Map(msg.stepLabels);
      this.treeDirections = new Map(msg.treeDirections);
      if (typeof msg.idCounter === 'number' && msg.idCounter > this.idCounter) {
        this.idCounter = msg.idCounter;
      }
      this.emitTasksUpdated(msg.reason, false);
    } else if (msg.domain === 'sticky') {
      if (msg.scope === 'task' && typeof msg.taskId === 'number') {
        const rec = this.tasks.get(msg.taskId);
        if (rec) rec.stickyNote = msg.content;
      } else if (msg.scope === 'daily' && msg.date) {
        this.dailyStickies.set(msg.date, { content: msg.content, updatedAt: msg.updatedAt });
      }
      this.emit('tasks.stickyUpdated', {
        seq: this.nextSeq(),
        timestamp: msg.updatedAt,
        scope: msg.scope,
        date: msg.date,
        taskId: msg.taskId,
        content: msg.content,
      });
    } else if (msg.domain === 'settings') {
      this.preferences = { ...DEFAULT_PREFERENCES, ...msg.preferences };
      this.appearance = deepClone(msg.appearance);
      this.uiSettings = deepClone(msg.uiSettings);
      this.emit('settings.updated', {
        seq: this.nextSeq(),
        timestamp: new Date().toISOString(),
        bundle: this.buildSettingsBundle(),
      });
    }
  }

  subscribe(listener: NotificationListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private nextSeq(): number {
    this.seq += 1;
    return this.seq;
  }

  private emit<K extends BridgeEventName>(method: K, params: BridgeEventMap[K]): void {
    const notification: BridgeNotification<K> = { method, params };
    for (const listener of this.listeners) {
      try {
        listener(notification);
      } catch {
        // Never allow listener errors to break bridge state updates.
      }
    }
  }

  /** Dispatches any JSON-RPC 2.0 method supported by WoozyMailBridge. */
  async rpc<TResult = unknown>(
    method: string,
    params: Record<string, unknown> = {}
  ): Promise<TResult> {
    // Hard safety invariant from CONTRACT.md: never delete mail!
    if (method === 'mail.delete' || method === 'mail.trash') {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never deletes mail. Use mail.archive to remove a thread from the inbox.',
        { errorType: 'SAFETY_VIOLATION' }
      );
    }

    switch (method) {
      // System, Service & Home
      case 'system.hello':
        return this.handleSystemHello() as TResult;
      case 'system.status':
        return this.buildSyncStatus() as TResult;
      case 'system.ping':
        return this.handleSystemPing(params) as TResult;
      case 'service.state':
        return this.handleServiceState() as TResult;
      case 'home.snapshot':
        return this.buildHomeSnapshot() as TResult;

      // Mail
      case 'mail.snapshot':
        return this.handleMailSnapshot(params) as TResult;
      case 'mail.refresh':
        return this.handleMailRefresh() as TResult;
      case 'mail.thread':
        return this.handleMailThread(params) as TResult;
      case 'mail.brief':
        return this.handleMailBrief(params) as TResult;
      case 'mail.rebriefInbox':
        return this.handleMailRebriefInbox() as TResult;
      case 'mail.search':
        return this.handleMailSearch(params) as TResult;
      case 'mail.archive':
        return this.handleMailArchive(params) as TResult;
      case 'mail.unarchive':
        return this.handleMailUnarchive(params) as TResult;
      case 'mail.markRead':
        return this.handleMailMarkRead(params) as TResult;
      case 'mail.markUnread':
        return this.handleMailMarkUnread(params) as TResult;
      case 'mail.setStarred':
        return this.handleMailSetStarred(params) as TResult;
      case 'mail.snooze':
        return this.handleMailSnooze(params) as TResult;
      case 'mail.unsnooze':
        return this.handleMailUnsnooze(params) as TResult;
      case 'mail.markHandled':
        return this.handleMailMarkHandled(params) as TResult;
      case 'mail.draft':
      case 'mail.draftReply':
        return this.handleMailDraftReply(params) as TResult;
      case 'mail.adjustDraft':
        return this.handleMailAdjustDraft(params) as TResult;
      case 'mail.composeDraft':
        return this.handleMailComposeDraft(params) as TResult;
      case 'mail.sendReply':
        return this.handleMailSendReply(params) as TResult;
      case 'mail.sendNew':
        return this.handleMailSendNew(params) as TResult;
      case 'mail.attachment':
        return this.handleMailAttachment(params) as TResult;
      case 'mail.makeTask':
        return this.handleMailMakeTask(params) as TResult;
      case 'mail.completeTask':
        return this.handleMailCompleteTask(params) as TResult;
      case 'mail.undoTask':
        return this.handleMailUndoTask(params) as TResult;
      case 'mail.setFollowUp':
        return this.handleMailSetFollowUp(params) as TResult;
      case 'mail.clearFollowUp':
        return this.handleMailClearFollowUp(params) as TResult;
      case 'mail.looseEnds':
        return this.handleMailLooseEnds(params) as TResult;
      case 'mail.setLetGo':
        return this.handleMailSetLetGo(params) as TResult;
      case 'mail.setSenderRule':
        return this.handleMailSetSenderRule(params) as TResult;
      case 'mail.labels.list':
        return this.handleMailLabelsList(params) as TResult;
      case 'mail.labels.create':
        return this.handleMailLabelsCreate(params) as TResult;
      case 'mail.labels.update':
        return this.handleMailLabelsUpdate(params) as TResult;
      case 'mail.labels.apply':
        return this.handleMailLabelsApply(params) as TResult;
      case 'mail.labels.threads':
        return this.handleMailLabelsThreads(params) as TResult;
      case 'mail.labels.setAiRule':
        return this.handleMailLabelsSetAiRule(params) as TResult;
      case 'mail.labels.dismissSuggestion':
        return this.handleMailLabelsDismissSuggestion(params) as TResult;
      case 'mail.scheduled.list':
        return { items: deepClone(this.scheduledSends), clockArmed: true } as TResult;
      case 'mail.scheduled.create':
        return this.handleScheduledCreate(params) as TResult;
      case 'mail.scheduled.update':
        return this.handleScheduledUpdate(params) as TResult;
      case 'mail.scheduled.cancel':
        return this.handleScheduledCancel(params) as TResult;
      case 'mail.drafts.list':
        return { drafts: deepClone(this.savedDrafts) } as TResult;
      case 'mail.drafts.save':
        return this.handleDraftsSave(params) as TResult;
      case 'mail.drafts.delete':
        return this.handleDraftsDelete(params) as TResult;

      // Writing Tools & Snippets
      case 'writing.rewrite':
        return this.handleWritingRewrite(params) as TResult;
      case 'writing.tones':
        return this.handleWritingTones() as TResult;
      case 'writing.snippets.list':
        return { snippets: deepClone(this.snippets) } as TResult;
      case 'writing.snippets.save':
        return this.handleWritingSnippetsSave(params) as TResult;
      case 'writing.snippets.delete':
        return this.handleWritingSnippetsDelete(params) as TResult;

      // Accounts & Native Google OAuth
      case 'accounts.list':
        return this.handleAccountsList() as TResult;
      case 'accounts.updateMeta':
        return this.handleAccountsUpdateMeta(params) as TResult;
      case 'accounts.addGmail':
        return this.handleAccountsAddGmail(params) as TResult;
      case 'accounts.gmail.startOAuth':
        return this.handleAccountsGmailStartOAuth(params) as TResult;
      case 'accounts.gmail.oauthStatus':
        return this.handleAccountsGmailOAuthStatus(params) as TResult;
      case 'accounts.gmail.signOut':
        return this.handleAccountsGmailSignOut(params) as TResult;
      case 'accounts.gmail.listNative':
        return this.handleAccountsGmailListNative() as TResult;
      case 'accounts.gmail.signIn':
        return this.handleAccountsGmailSignIn(params) as TResult;
      case 'accounts.gmail.importOAuthClient':
        return this.handleAccountsGmailImportOAuthClient(params) as TResult;
      case 'accounts.outlookDeviceStart':
        return this.handleAccountsOutlookDeviceStart(params) as TResult;
      case 'accounts.outlookDevicePoll':
        return this.handleAccountsOutlookDevicePoll(params) as TResult;
      case 'accounts.testImap':
        return this.handleAccountsTestImap(params) as TResult;
      case 'accounts.addImap':
        return this.handleAccountsAddImap(params) as TResult;
      case 'accounts.remove':
        return this.handleAccountsRemove(params) as TResult;

      // Multi-Provider AI Connections, Routing, Health & Subscriptions
      case 'ai.connections.list':
        return this.handleAIConnectionsList() as TResult;
      case 'ai.connections.presets':
        return this.handleAIConnectionsPresets() as TResult;
      case 'ai.connections.save':
        return this.handleAIConnectionsSave(params) as TResult;
      case 'ai.connections.delete':
        return this.handleAIConnectionsDelete(params) as TResult;
      case 'ai.connections.test':
        return this.handleAIConnectionsTest(params) as TResult;
      case 'ai.connections.startGoogleGeminiOAuth':
        return this.handleAIConnectionsStartGoogleGeminiOAuth(params) as TResult;
      case 'ai.connections.googleGeminiOAuthStatus':
        return this.handleAIConnectionsGoogleGeminiOAuthStatus(params) as TResult;
      case 'ai.connections.signOutGoogleGemini':
        return this.handleAIConnectionsSignOutGoogleGemini() as TResult;
      case 'ai.routing.get':
        return this.buildAIRoutingPayload() as TResult;
      case 'ai.routing.set':
        return this.handleAIRoutingSet(params) as TResult;
      case 'ai.health.get':
        return this.handleAIHealthGet() as TResult;
      case 'ai.health.dismiss':
        return this.handleAIHealthDismiss(params) as TResult;
      case 'ai.subscriptions.detect':
        return this.handleAISubscriptionsDetect() as TResult;
      case 'ai.subscriptions.login':
        return this.handleAISubscriptionsLogin(params) as TResult;

      // Calendar & Calendar Sets
      case 'calendar.snapshot':
        return this.handleCalendarSnapshot(params) as TResult;
      case 'calendar.refresh':
        return this.handleCalendarRefresh(params) as TResult;
      case 'calendar.createEvent':
        return this.handleCalendarCreateEvent(params) as TResult;
      case 'calendar.updateEvent':
        return this.handleCalendarUpdateEvent(params) as TResult;
      case 'calendar.deleteEvent':
        return this.handleCalendarDeleteEvent(params) as TResult;
      case 'calendar.freeTimes':
        return this.handleCalendarFreeTimes(params) as TResult;
      case 'calendar.respondInvite':
        return this.handleCalendarRespondInvite(params) as TResult;
      case 'calendar.sets.list':
        return { sets: deepClone(this.calendarSets) } as TResult;
      case 'calendar.sets.save':
        return this.handleCalendarSetsSave(params) as TResult;
      case 'calendar.sets.delete':
        return this.handleCalendarSetsDelete(params) as TResult;

      // Tasks
      case 'tasks.snapshot':
        return this.handleTasksSnapshot(params) as TResult;
      case 'tasks.add':
        return this.handleTasksAdd(params) as TResult;
      case 'tasks.complete':
        return this.handleTasksComplete(params) as TResult;
      case 'tasks.uncomplete':
        return this.handleTasksUncomplete(params) as TResult;
      case 'tasks.update':
        return this.handleTasksUpdate(params) as TResult;
      case 'tasks.delete':
        return this.handleTasksDelete(params) as TResult;
      case 'tasks.undo':
        return this.handleTasksUndo(params) as TResult;
      case 'tasks.parseQuickAdd':
        return this.handleTasksParseQuickAdd(params) as TResult;
      case 'tasks.sticky.get':
        return this.handleTasksStickyGet(params) as TResult;
      case 'tasks.sticky.save':
        return this.handleTasksStickySave(params) as TResult;

      // Projects
      case 'projects.snapshot':
        return this.handleProjectsSnapshot(params) as TResult;
      case 'projects.flowLayout':
        return this.handleProjectsFlowLayout(params) as TResult;
      case 'projects.create':
        return this.handleProjectsCreate(params) as TResult;
      case 'projects.update':
        return this.handleProjectsUpdate(params) as TResult;
      case 'projects.dissolve':
        return this.handleProjectsDissolve(params) as TResult;
      case 'projects.addStep':
        return this.handleProjectsAddStep(params) as TResult;
      case 'projects.updateStep':
        return this.handleProjectsUpdateStep(params) as TResult;
      case 'projects.moveStep':
        return this.handleProjectsMoveStep(params) as TResult;
      case 'projects.setStepLabel':
        return this.handleProjectsSetStepLabel(params) as TResult;
      case 'projects.setStepDue':
        return this.handleProjectsSetStepDue(params) as TResult;

      // Settings, Profile & FTUE
      case 'settings.get':
        return this.handleSettingsGet(params) as TResult;
      case 'settings.update':
        return this.handleSettingsUpdate(params) as TResult;
      case 'settings.resetTab':
        return this.handleSettingsResetTab(params) as TResult;
      case 'profile.get':
        return this.handleProfileGet() as TResult;
      case 'profile.save':
        return this.handleProfileSave(params) as TResult;
      case 'ftue.get':
        return this.buildFTUEState() as TResult;
      case 'ftue.update':
        return this.handleFTUEUpdate(params) as TResult;
      case 'ftue.complete':
        return this.handleFTUEComplete() as TResult;
      case 'ftue.reset':
        return this.handleFTUEReset() as TResult;

      default:
        throw new BridgeRpcError(
          RPC_ERROR_CODE.METHOD_NOT_FOUND,
          `Unknown RPC method '${method}'.`,
          { errorType: 'METHOD_NOT_FOUND' }
        );
    }
  }

  // MARK: - System, Service & Home Handlers

  private currentEngineStatus(): EngineStatus {
    if (this.scenario === 'signedOut') {
      return { state: 'signedOut', fix: 'claude auth login' };
    }
    return { state: 'ready' };
  }

  private brokenAiCount(): number {
    let count = 0;
    for (const health of this.aiHealthStates.values()) {
      if (health.state === 'broken') count += 1;
    }
    if (count === 0 && this.aiActiveAlert) return 1;
    return count;
  }

  private emitStatusChanged(): void {
    this.emit('status.changed', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      status: this.buildSyncStatus(),
    });
  }

  private handleSystemHello(): SystemHelloResult {
    return {
      bridgeVersion: '0.14.3',
      protocolVersion: '1.0',
      mode: 'demo',
      demoScenario: this.scenario,
      platform: 'windows',
      homeDir: 'in-memory://woozy-demo',
      todoBackend: 'demo',
      timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone || 'Australia/Sydney',
      capabilities: {
        localAi: true,
        claudeCli: true,
        gmailGog: true,
        nativeGoogleOAuth: true,
        outlookGraph: true,
        imapSmtp: true,
        progressiveSearch: true,
        multiProviderAi: true,
        twoRoleAiRouting: true,
        aiHealthAlerts: true,
        aiSubscriptions: true,
        smartAutoSort: true,
        promoAutoFold: true,
        sentMailVoiceMatching: true,
        crossThreadContext: true,
        writingToneChips: true,
        ftueStudio: true,
      },
      seq: this.seq,
    };
  }

  private buildSyncStatus(): SyncStatus {
    const visibleAccounts = this.accounts.filter((a) => !this.hiddenAccounts.has(a.id));
    return {
      mode: 'demo',
      ready: true,
      isOffline: false,
      engine: this.currentEngineStatus(),
      lastMailSync: this.lastMailSync,
      accountCount: visibleAccounts.length,
      accountErrors: {},
      calendar: { available: true, syncing: false, error: null },
      tasks: { backend: 'demo', available: true, error: null },
      scheduled: {
        waitingCount: this.scheduledSends.filter((s) => s.state === 'waiting').length,
        failedCount: this.scheduledSends.filter((s) => s.state === 'failed').length,
        clockArmed: true,
      },
      aiHealthAlert: this.aiActiveAlert ? { ...this.aiActiveAlert } : null,
      brokenAiCount: this.brokenAiCount(),
    };
  }

  private handleSystemPing(params: Record<string, unknown>): SystemPingResult {
    return {
      pong: true,
      nonce: typeof params.nonce === 'string' ? params.nonce : null,
      uptimeSeconds: Math.round(((Date.now() - this.startedAt) / 1000) * 10) / 10,
      serverTime: new Date().toISOString(),
    };
  }

  private demoVoiceSamples(): string[] {
    return [
      'Sounds good — I will send the updated files tomorrow morning.',
      'Thanks for flagging that! Let us lock Thursday 2pm and go from there.',
      'Happy to approve this for print — the sage swatch looks spot on.',
    ];
  }

  private handleServiceState(): ServiceStateResult {
    const enabledCount = Array.from(this.aiConnections.values()).filter((c) => c.enabled).length;
    const scannerConn =
      this.aiScannerTarget.kind === 'connection'
        ? this.aiConnections.get(this.aiScannerTarget.connectionId)
        : undefined;
    const writerConn =
      this.aiWriterTarget.kind === 'connection'
        ? this.aiConnections.get(this.aiWriterTarget.connectionId)
        : undefined;

    return {
      appVersion: '0.14.3',
      bridgeVersion: '0.14.3',
      protocolVersion: '1.0',
      platform: 'windows',
      status: this.buildSyncStatus(),
      engine: this.currentEngineStatus(),
      ai: {
        routing: this.buildAIRoutingPayload(),
        health: this.handleAIHealthGet(),
        activeAlert: this.aiActiveAlert ? { ...this.aiActiveAlert } : null,
        enabledConnectionCount: enabledCount,
        activeScannerLabel:
          scannerConn && scannerConn.enabled
            ? `${scannerConn.name} · ${scannerConn.scannerModel}`
            : 'Automatic (Built-in)',
        activeWriterLabel:
          writerConn && writerConn.enabled
            ? `${writerConn.name} · ${writerConn.writerModel}`
            : `Automatic (${this.preferences.draftWriter})`,
        geminiOAuthEmail: this.geminiOAuthEmail,
      },
      googleOAuth: {
        clientConfigured: this.googleOAuthClientConfigured,
        nativeEmails: Array.from(this.nativeGoogleEmails).sort(),
        gogInstalled: true,
      },
      voice: {
        isConfigured: this.voiceProfile.name.trim().length > 0,
        name: this.voiceProfile.name,
        tonePreset: this.preferences.writingTonePreset,
        sentMailVoiceMatching: this.preferences.sentMailVoiceMatching,
        voiceSampleCount: this.preferences.voiceSampleCount,
        detectedSampleCount: this.demoVoiceSamples().length,
      },
      ftue: this.buildFTUEState(),
      smartAutoSort: {
        enabled: this.preferences.smartAutoSort,
        promoAutoFold: this.preferences.promoAutoFold,
        customLabels: [...this.preferences.customAutoSortLabels],
      },
    };
  }

  private buildHomeSnapshot(): HomeSnapshot {
    const mailSnap = this.buildMailSnapshot(false, false);
    const projectsSnap = this.buildProjectsSnapshot(false);
    const tasksSnap = this.buildTasksSnapshot(false, null);
    const nonFoldedRows = mailSnap.rows.filter((r) => !r.promoAutoFolded);
    return buildHomeSnapshot({
      rows: nonFoldedRows,
      events: this.events,
      hiddenCalendarIds: this.uiSettings.calendarHidden,
      projects: projectsSnap.projects,
      todayTasks: tasksSnap.today,
    });
  }

  // MARK: - Mail Helpers & Handlers

  private accountById(id: string): MailAccount | undefined {
    return this.accounts.find((a) => a.id === id.toLowerCase());
  }

  private classifyBriefAndRow(
    thread: MailThread,
    rawBrief: Brief | null,
    effectiveBulk: boolean,
    isHandled: boolean,
    hasFollowUp: boolean
  ): {
    brief: Brief | null;
    autoSortGroup: AutoSortGroup;
    promoAutoFolded: boolean;
    smartLabel: BriefLabel | null;
    importance: BriefImportance | null;
  } {
    const brief = rawBrief ? deepClone(rawBrief) : null;
    const smartLabel: BriefLabel | null = brief?.label ?? null;
    const importance: BriefImportance | null = brief?.importance ?? null;

    // Promo guardrail (v14-bridge-rpc-contract.md §2): promo + low importance clamps kind -> 'fyi'
    if (brief && smartLabel === 'promo' && importance === 'low') {
      brief.kind = 'fyi';
    }

    const promoAutoFolded = Boolean(
      this.preferences.promoAutoFold &&
        !thread.isStarred &&
        smartLabel === 'promo' &&
        (importance === 'low' || (brief?.noiseConfidence ?? 0) >= 0.7)
    );

    let autoSortGroup: AutoSortGroup;
    if (hasFollowUp) {
      autoSortGroup = 'noReply';
    } else if ((effectiveBulk || promoAutoFolded) && !thread.isStarred) {
      autoSortGroup = 'bulk';
    } else if (!brief) {
      autoSortGroup = 'unread';
    } else if (brief.kind === 'needsYou' && !isHandled) {
      autoSortGroup = 'needsYou';
    } else {
      autoSortGroup = 'fyi';
    }

    return { brief, autoSortGroup, promoAutoFolded, smartLabel, importance };
  }

  private toInboxRow(thread: MailThread): InboxRow | null {
    const account = this.accountById(thread.accountId);
    if (!account || this.hiddenAccounts.has(account.id)) return null;
    const lastIncoming = [...thread.messages].reverse().find((m) => !m.isFromMe);
    const senderEmail = lastIncoming?.from.email.toLowerCase() ?? '';
    const senderRule = this.senderRules.get(senderEmail) ?? null;
    const effectiveBulk =
      senderRule === 'show' ? false : senderRule === 'fold' ? true : thread.isBulk;
    const handled = this.handledMarks.get(thread.key) ?? null;
    const isHandled = handled !== null && lastIncoming !== undefined && handled === lastIncoming.id;
    const followUp = this.followUps.has(thread.key)
      ? deepClone(this.followUps.get(thread.key)!)
      : null;

    const classified = this.classifyBriefAndRow(
      thread,
      this.briefs.get(thread.key) ?? null,
      effectiveBulk,
      isHandled,
      followUp !== null
    );

    return {
      id: thread.key,
      thread: {
        ...deepClone(thread),
        isBulk: effectiveBulk || classified.promoAutoFolded,
      },
      account: { ...account },
      senderRule,
      brief: classified.brief,
      link: this.taskLinks.has(thread.key) ? deepClone(this.taskLinks.get(thread.key)!) : null,
      event: null,
      snooze: this.snoozes.has(thread.key) ? deepClone(this.snoozes.get(thread.key)!) : null,
      followUp,
      handled,
      isHandled,
      autoSortGroup: classified.autoSortGroup,
      promoAutoFolded: classified.promoAutoFolded,
      smartLabel: classified.smartLabel,
      importance: classified.importance,
    };
  }

  private buildMailSnapshot(includeArchived: boolean, includeContacts: boolean): MailSnapshot {
    const nowMs = Date.now();
    const visibleAccounts = this.accounts.filter((a) => !this.hiddenAccounts.has(a.id));
    const allInboxRows = this.inboxThreads
      .map((t) => this.toInboxRow(t))
      .filter((r): r is InboxRow => r !== null)
      .sort((a, b) => Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate));

    const activeRows: InboxRow[] = [];
    const snoozedRows: InboxRow[] = [];
    for (const row of allInboxRows) {
      if (row.snooze && Date.parse(row.snooze.until) > nowMs) {
        snoozedRows.push(row);
      } else {
        activeRows.push(row);
      }
    }

    const groups: MailSnapshotGroups = {
      noReply: [],
      need: [],
      fyi: [],
      bulk: [],
      unread: [],
    };
    for (const row of activeRows) {
      switch (row.autoSortGroup) {
        case 'noReply':
          groups.noReply.push(row.id);
          break;
        case 'needsYou':
          groups.need.push(row.id);
          break;
        case 'bulk':
          groups.bulk.push(row.id);
          break;
        case 'unread':
          groups.unread.push(row.id);
          break;
        default:
          groups.fyi.push(row.id);
          break;
      }
    }

    const archivedRows = includeArchived
      ? this.archivedThreads
          .map((t) => this.toInboxRow(t))
          .filter((r): r is InboxRow => r !== null)
          .sort((a, b) => Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate))
      : null;

    let contacts: MailAddress[] | null = null;
    if (includeContacts) {
      const seen = new Map<string, MailAddress>();
      for (const t of [...this.inboxThreads, ...this.archivedThreads, ...this.sentThreads]) {
        for (const m of t.messages) {
          for (const addr of [m.from, ...m.to, ...m.cc]) {
            const key = addr.email.toLowerCase();
            if (!seen.has(key)) seen.set(key, { ...addr });
          }
        }
      }
      contacts = Array.from(seen.values());
    }

    const followUpsObj: Record<string, FollowUp> = {};
    for (const [k, v] of this.followUps.entries()) {
      followUpsObj[k] = { ...v };
    }

    const labelStats = this.computeLabelStats();

    return {
      seq: this.nextSeq(),
      rows: activeRows,
      snoozed: snoozedRows,
      archived: archivedRows,
      accounts: deepClone(visibleAccounts),
      contacts,
      engine: this.currentEngineStatus(),
      lastSync: this.lastMailSync,
      readUpTo: this.lastMailSync,
      accountErrors: {},
      olderNotFetched: 42,
      followUps: followUpsObj,
      smartAutoSort: this.preferences.smartAutoSort,
      promoAutoFold: this.preferences.promoAutoFold,
      groups,
      labels: labelStats.labels,
      labelCounts: labelStats.counts,
      labelUnreadCounts: labelStats.unreadCounts,
    };
  }

  private emitMailUpdated(reason: BridgeEventMap['mail.updated']['reason']): void {
    const snapshot = this.buildMailSnapshot(false, false);
    this.emit('mail.updated', {
      seq: snapshot.seq,
      timestamp: new Date().toISOString(),
      reason,
      snapshot,
      scheduledCount: {
        waiting: this.scheduledSends.filter((s) => s.state === 'waiting').length,
        failed: this.scheduledSends.filter((s) => s.state === 'failed').length,
      },
    });
  }

  private findThreadAnywhere(threadKey: string): MailThread | undefined {
    return (
      this.inboxThreads.find((t) => t.key === threadKey) ??
      this.archivedThreads.find((t) => t.key === threadKey) ??
      this.sentThreads.find((t) => t.key === threadKey)
    );
  }

  private handleMailSnapshot(params: Record<string, unknown>): MailSnapshot {
    return this.buildMailSnapshot(
      Boolean(params.includeArchived),
      Boolean(params.includeContacts)
    );
  }

  private handleMailRefresh(): { synced: boolean; lastSync: string; accountErrors: Record<string, string> } {
    this.lastMailSync = new Date().toISOString();
    this.emitMailUpdated('sync');
    return { synced: true, lastSync: this.lastMailSync, accountErrors: {} };
  }

  private handleMailBrief(params: Record<string, unknown>): MailBriefSingleResult | MailBriefAllResult {
    if (params.rebriefAll === true) {
      this.emitMailUpdated('brief');
      return { rebriefed: true, count: this.inboxThreads.length };
    }
    const threadKey = String(params.threadKey ?? '');
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const row = this.toInboxRow(thread);
    if (!row) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' is hidden.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (params.force === true) {
      this.emitMailUpdated('brief');
    }
    return {
      threadKey,
      brief: row.brief,
      autoSortGroup: row.autoSortGroup ?? 'fyi',
      promoAutoFolded: Boolean(row.promoAutoFolded),
      smartLabel: row.smartLabel ?? null,
      importance: row.importance ?? null,
    };
  }

  private handleMailRebriefInbox(): { ok: true; count: number } {
    this.emitMailUpdated('brief');
    return { ok: true, count: this.inboxThreads.length };
  }

  private handleMailThread(params: Record<string, unknown>): ThreadDetailResponse {
    const threadKey = String(params.threadKey ?? '');
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' was not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const row = this.toInboxRow(thread);
    if (!row) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' is hidden.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const loadRemoteImages =
      typeof params.loadRemoteImages === 'boolean'
        ? params.loadRemoteImages
        : this.preferences.remoteImages === 'load';
    const blockTrackers =
      typeof params.blockTrackers === 'boolean'
        ? params.blockTrackers
        : this.preferences.blockTrackers;

    const messagesHtml: Record<string, SanitizedMessageHtml> = {};
    for (const msg of thread.messages) {
      const raw = this.rawHtmlBodies.get(`${threadKey}#${msg.id}`);
      if (!raw) continue;
      const sanitized = sanitizeEmailHtml(raw, { blockTrackers, loadRemoteImages });
      messagesHtml[msg.id] = {
        isDesigned: sanitized.isDesigned,
        hasWebPictures: sanitized.hasWebPictures,
        hidesQuotes: sanitized.hidesQuotes,
        sanitizedHtml: sanitized.documentHtml,
        trackersBlocked: sanitized.trackersBlocked,
        blockedImageCount: sanitized.blockedImageCount,
      };
    }

    return {
      row,
      messagesHtml,
      invite: this.invitesByThread.has(threadKey)
        ? deepClone(this.invitesByThread.get(threadKey)!)
        : null,
    };
  }

  private handleMailSearch(params: Record<string, unknown>): {
    query: string;
    rows: InboxRow[];
    partialErrors: Record<string, string>;
  } {
    const query = String(params.query ?? '').trim();
    if (!query) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, "Search 'query' cannot be empty.", {
        errorType: 'INVALID_PARAMS',
      });
    }
    const limit = Math.min(200, Math.max(1, Number(params.limit ?? 40)));
    const lower = query.toLowerCase();
    let pool = [...this.inboxThreads, ...this.archivedThreads, ...this.sentThreads];
    if (lower.includes('in:sent')) pool = [...this.sentThreads];
    else if (lower.includes('is:starred')) pool = pool.filter((t) => t.isStarred);
    else if (lower.includes('has:attachment')) pool = pool.filter((t) => t.hasAttachments);

    const fromMatch = /from:(\S+)/.exec(lower);
    if (fromMatch) {
      const needle = fromMatch[1];
      pool = pool.filter((t) =>
        t.messages.some(
          (m) =>
            m.from.email.toLowerCase().includes(needle) ||
            (m.from.name ?? '').toLowerCase().includes(needle)
        )
      );
    }

    const labelMatch = /(-?)label:(?:"([^"]+)"|(\S+))/gi;
    let lm: RegExpExecArray | null;
    while ((lm = labelMatch.exec(query)) !== null) {
      const negated = lm[1] === '-';
      const needle = (lm[2] ?? lm[3] ?? '').trim().toLowerCase();
      if (!needle) continue;
      pool = pool.filter((t) => {
        const ids = t.labelIds ?? [];
        const hasMatch = ids.some((lid) => {
          if (lid.toLowerCase() === needle) return true;
          const lbl = this.userLabels.find((l) => l.accountId === t.accountId && l.id === lid);
          if (!lbl) return false;
          const nameLower = lbl.name.toLowerCase();
          return nameLower === needle || nameLower.replace(/\s+/g, '-') === needle;
        });
        return negated ? !hasMatch : hasMatch;
      });
    }

    const words = lower.split(/\s+/).filter((w) => w && !w.includes(':'));
    const seen = new Set<string>();
    const rows: InboxRow[] = [];
    for (const thread of pool) {
      if (seen.has(thread.key)) continue;
      const haystack = thread.messages
        .map((m) => `${m.from.name ?? ''} ${m.from.email} ${m.subject} ${m.bodyText}`)
        .join(' ')
        .toLowerCase();
      if (words.every((w) => haystack.includes(w))) {
        const row = this.toInboxRow(thread);
        if (row) {
          seen.add(thread.key);
          rows.push(row);
        }
      }
    }
    rows.sort((a, b) => Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate));
    const sliced = rows.slice(0, limit);

    if (params.progressive && typeof params.searchId === 'string') {
      this.emit('mail.searchBatch', {
        seq: this.nextSeq(),
        searchId: params.searchId,
        batchIndex: 0,
        rows: sliced,
        done: true,
      });
    }

    return { query, rows: sliced, partialErrors: {} };
  }

  private handleMailArchive(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    const idx = this.inboxThreads.findIndex((t) => t.key === threadKey);
    if (idx === -1) {
      if (this.archivedThreads.some((t) => t.key === threadKey)) {
        return { ok: true, threadKey };
      }
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const [removed] = this.inboxThreads.splice(idx, 1);
    this.archivedThreads.unshift(removed);
    this.snoozes.delete(threadKey);
    this.followUps.delete(threadKey);
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey };
  }

  private handleMailUnarchive(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    const idx = this.archivedThreads.findIndex((t) => t.key === threadKey);
    if (idx === -1) {
      if (this.inboxThreads.some((t) => t.key === threadKey)) {
        return { ok: true, threadKey };
      }
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const [restored] = this.archivedThreads.splice(idx, 1);
    this.inboxThreads.unshift(restored);
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey };
  }

  private handleMailMarkRead(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    thread.isUnread = false;
    const snooze = this.snoozes.get(threadKey);
    if (snooze?.woke) this.snoozes.delete(threadKey);
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey };
  }

  private handleMailMarkUnread(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    thread.isUnread = true;
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey };
  }

  private handleMailSetStarred(params: Record<string, unknown>): {
    ok: true;
    threadKey: string;
    starred: boolean;
  } {
    const threadKey = String(params.threadKey ?? '');
    const starred = Boolean(params.starred);
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    thread.isStarred = starred;
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey, starred };
  }

  private handleMailSnooze(params: Record<string, unknown>): { ok: true; snooze: Snooze } {
    const threadKey = String(params.threadKey ?? '');
    const until = String(params.until ?? '');
    const untilMs = Date.parse(until);
    if (!Number.isFinite(untilMs) || untilMs <= Date.now()) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Snooze time must be in the future.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (!this.inboxThreads.some((t) => t.key === threadKey)) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not in inbox.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const snooze: Snooze = {
      threadKey,
      until: new Date(untilMs).toISOString(),
      snoozedAt: new Date().toISOString(),
      woke: false,
    };
    this.snoozes.set(threadKey, snooze);
    this.emitMailUpdated('mutation');
    return { ok: true, snooze };
  }

  private handleMailUnsnooze(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    this.snoozes.delete(threadKey);
    this.emitMailUpdated('snoozeWake');
    return { ok: true, threadKey };
  }

  private handleMailMarkHandled(params: Record<string, unknown>): {
    ok: true;
    threadKey: string;
    handledMessageId: string | null;
  } {
    const threadKey = String(params.threadKey ?? '');
    const handled = Boolean(params.handled);
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    let handledMessageId: string | null = null;
    if (handled) {
      const lastIn = [...thread.messages].reverse().find((m) => !m.isFromMe);
      handledMessageId = lastIn?.id ?? thread.messages[thread.messages.length - 1]?.id ?? null;
      if (handledMessageId) this.handledMarks.set(threadKey, handledMessageId);
    } else {
      this.handledMarks.delete(threadKey);
    }
    this.emitMailUpdated('handled');
    return { ok: true, threadKey, handledMessageId };
  }

  private resolveWriterSummary(
    override: Record<string, unknown> | undefined
  ): { writerUsed: string; modelUsed: string | null } {
    if (override && typeof override === 'object') {
      const kind = String(override.kind ?? 'automatic');
      if (kind === 'connection' && typeof override.connectionId === 'string') {
        const conn = this.aiConnections.get(override.connectionId);
        if (conn) {
          return {
            writerUsed: conn.name,
            modelUsed:
              typeof override.model === 'string' && override.model.trim()
                ? override.model.trim()
                : conn.writerModel || null,
          };
        }
      }
      if (kind === 'subscription' && typeof override.provider === 'string') {
        return {
          writerUsed: override.provider,
          modelUsed: typeof override.model === 'string' ? override.model : null,
        };
      }
    }
    if (this.aiWriterTarget.kind === 'connection') {
      const conn = this.aiConnections.get(this.aiWriterTarget.connectionId);
      if (conn && conn.enabled) {
        return { writerUsed: conn.name, modelUsed: conn.writerModel || null };
      }
    }
    return { writerUsed: this.preferences.draftWriter, modelUsed: null };
  }

  private handleMailDraftReply(params: Record<string, unknown>): MailDraftResult {
    const threadKey = String(params.threadKey ?? '');
    const direction = String(params.direction ?? '').trim();
    const facts = Array.isArray(params.facts) ? params.facts.map(String) : [];
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const toneApplied =
      typeof params.tone === 'string' && params.tone.trim().length > 0
        ? params.tone.trim()
        : this.preferences.writingTonePreset;
    const includeCross =
      typeof params.includeCrossThreadContext === 'boolean'
        ? params.includeCrossThreadContext
        : this.preferences.includeCrossThreadContext;
    const includeVoice =
      typeof params.includeVoiceSamples === 'boolean'
        ? params.includeVoiceSamples
        : this.preferences.sentMailVoiceMatching;
    const requestedSamples =
      typeof params.voiceSampleCount === 'number' && Number.isFinite(params.voiceSampleCount)
        ? Math.max(0, Math.min(5, Math.round(params.voiceSampleCount)))
        : this.preferences.voiceSampleCount;

    const { writerUsed, modelUsed } = this.resolveWriterSummary(
      params.writerOverride as Record<string, unknown> | undefined
    );
    const lastIncoming = [...thread.messages].reverse().find((m) => !m.isFromMe);
    const senderEmail = lastIncoming?.from.email.toLowerCase() ?? '';
    const crossThreadCount = includeCross
      ? this.inboxThreads.filter(
          (t) =>
            t.key !== thread.key &&
            t.messages.some((m) => m.from.email.toLowerCase() === senderEmail)
        ).length
      : 0;
    const voiceSamplesUsed = includeVoice
      ? Math.min(requestedSamples, this.demoVoiceSamples().length)
      : 0;

    const canned = this.cannedDrafts.get(threadKey)?.[direction];
    let baseDraft: string;
    if (canned) {
      baseDraft = canned;
    } else {
      const firstName = lastIncoming?.from.displayName.split(/\s+/)[0] || 'there';
      let bodyLine = direction || 'Thanks for the note — sounds good on my end.';
      bodyLine = bodyLine.charAt(0).toUpperCase() + bodyLine.slice(1);
      if (!/[.?!]$/.test(bodyLine)) bodyLine += '.';
      const formal = thread.accountId.includes('northfield') || firstName === 'Maren';
      const signOff = formal ? this.voiceProfile.formalSignOff : this.voiceProfile.casualSignOff;
      const factSuffix = facts.length > 0 ? ` (${facts[0]})` : '';
      baseDraft = `Hi ${firstName},\n\n${bodyLine}${factSuffix}\n\n${signOff}`;
    }

    const draft = applyDemoTone(baseDraft, toneApplied);
    return {
      threadKey,
      draft,
      answering: lastIncoming?.id ?? null,
      writerUsed,
      modelUsed,
      toneApplied,
      crossThreadCount,
      voiceSamplesUsed,
    };
  }

  private handleMailAdjustDraft(params: Record<string, unknown>): {
    threadKey: string;
    draft: string;
  } {
    const threadKey = String(params.threadKey ?? '');
    const draft = String(params.draft ?? '').trim();
    const instruction = String(params.instruction ?? '').trim();
    if (!draft || !instruction) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Provide both a draft and an adjustment instruction.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const parts = draft.split('\n\n');
    const lower = instruction.toLowerCase();
    if (parts.length >= 3) {
      const middle = parts.slice(1, -1).join(' ');
      if (lower.includes('short')) {
        const firstSentence = middle.split(/(?<=[.?!])\s+/)[0] ?? middle;
        return { threadKey, draft: [parts[0], firstSentence, parts[parts.length - 1]].join('\n\n') };
      }
      if (lower.includes('warm')) {
        return {
          threadKey,
          draft: [
            parts[0],
            `Hope you're having a great week! ${middle}`,
            this.voiceProfile.casualSignOff,
          ].join('\n\n'),
        };
      }
      if (lower.includes('formal')) {
        return {
          threadKey,
          draft: [parts[0].replace(/^Hi\b/, 'Dear'), middle, this.voiceProfile.formalSignOff].join(
            '\n\n'
          ),
        };
      }
      return {
        threadKey,
        draft: [parts[0], `${middle} ${instruction}.`, parts[parts.length - 1]].join('\n\n'),
      };
    }
    return { threadKey, draft: `${draft}\n\n${instruction}` };
  }

  private handleMailComposeDraft(params: Record<string, unknown>): {
    draft: string;
    subject: string;
    body: string;
    writerUsed: string;
    modelUsed: string | null;
    toneApplied: string;
  } {
    const rawTo = Array.isArray(params.to)
      ? params.to.map(String).filter(Boolean).join(', ')
      : String(params.to ?? '').trim();
    const direction = String(params.direction ?? params.instruction ?? params.line ?? '').trim();
    if (!direction) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing or invalid string parameter 'direction'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const firstRecipient = rawTo.split(/[,;\n]/)[0]?.trim() ?? '';
    const name = firstRecipient.split('@')[0]?.replace(/[._-]/g, ' ') || 'there';
    const first = name.charAt(0).toUpperCase() + name.slice(1).split(' ')[0];
    const subject =
      String(params.subject ?? '').trim() ||
      (direction ? direction.slice(0, 48) : 'Quick note');
    const sentence =
      direction.charAt(0).toUpperCase() +
      direction.slice(1) +
      (/[.?!]$/.test(direction) ? '' : '.');
    const toneApplied = typeof params.tone === 'string' && params.tone.trim()
      ? params.tone.trim()
      : 'warm-concise';
    const override = params.writerOverride as { kind?: string; connectionId?: string; provider?: string; model?: string } | undefined;
    let writerUsed = 'Google Gemini';
    let modelUsed: string | null = 'gemini-2.5-flash';
    if (override?.kind === 'connection' && override.connectionId) {
      const conn = this.aiConnections.get(override.connectionId);
      writerUsed = conn?.name ?? override.connectionId;
      modelUsed = override.model ?? conn?.writerModel ?? null;
    } else if (override?.kind === 'subscription' && override.provider) {
      writerUsed = override.provider;
      modelUsed = override.model ?? null;
    }
    const signOff = toneApplied === 'formal-polished'
      ? this.voiceProfile.formalSignOff
      : this.voiceProfile.casualSignOff;
    const greeting = toneApplied === 'formal-polished' ? `Dear ${first},` : `Hi ${first},`;
    const draft = `${greeting}\n\n${sentence}\n\n${signOff}`;
    return {
      draft,
      subject,
      body: draft,
      writerUsed,
      modelUsed,
      toneApplied,
    };
  }

  private handleMailSendReply(params: Record<string, unknown>): {
    sent: true;
    threadKey: string;
    messageId: string;
  } {
    const threadKey = String(params.threadKey ?? '');
    const body = String(params.body ?? '').trim();
    const files = Array.isArray(params.files) ? (params.files as ComposeFile[]) : [];
    const skipAttachmentCheck = Boolean(params.skipAttachmentCheck);
    const answering = typeof params.answering === 'string' ? params.answering : null;

    if (!body) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Reply body cannot be empty.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const totalBytes = files.reduce((s, f) => s + (f.size ?? 0), 0);
    if (totalBytes > 25_000_000) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.ATTACHMENT_TOO_LARGE,
        'Attachments exceed the 25 MB limit.',
        { errorType: 'ATTACHMENT_TOO_LARGE' }
      );
    }
    if (files.length === 0 && !skipAttachmentCheck && mentionsAttachment(body)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.MISSING_ATTACHMENT_CHECK,
        'Your message mentions an attachment, but no files are attached.',
        { errorType: 'MISSING_ATTACHMENT_CHECK' }
      );
    }

    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const lastIncoming = [...thread.messages].reverse().find((m) => !m.isFromMe);
    if (answering && lastIncoming && lastIncoming.id !== answering) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SEND_NEWER_MESSAGE,
        'A newer message arrived while you were writing.',
        {
          errorType: 'SEND_NEWER_MESSAGE',
          newerMessageId: lastIncoming.id,
          from: lastIncoming.from.displayName,
        }
      );
    }

    const account = this.accountById(thread.accountId) ?? this.accounts[0];
    this.idCounter += 1;
    const messageId = `sent-${this.idCounter}`;
    const nowIso = new Date().toISOString();
    const msg: MailMessage = {
      id: messageId,
      threadId: thread.id,
      from: makeAddr(this.voiceProfile.fullName, account.email),
      to: lastIncoming ? [lastIncoming.from] : [],
      cc: [],
      replyTo: [],
      subject: thread.subject.startsWith('Re:') ? thread.subject : `Re: ${thread.subject}`,
      date: nowIso,
      bodyText: body,
      quotedText: null,
      snippet: body.slice(0, 120),
      isFromMe: true,
      isAutomated: false,
      hasHtml: false,
      attachments: files.map((f, i) => ({
        id: `${messageId}-att-${i + 1}`,
        messageId,
        name: f.name,
        size: f.size,
        mimeType: 'application/octet-stream',
      })),
      listUnsubscribe: null,
      listUnsubscribePost: null,
    };
    thread.messages.push(msg);
    thread.isReplied = true;
    thread.isUnread = false;
    thread.lastDate = nowIso;
    if (msg.attachments.length > 0) thread.hasAttachments = true;
    if (!this.sentThreads.some((t) => t.key === thread.key)) {
      this.sentThreads.unshift(thread);
    }

    delete this.savedDrafts.replies[threadKey];
    this.emitMailUpdated('mutation');
    return { sent: true, threadKey, messageId };
  }

  private handleMailSendNew(params: Record<string, unknown>): {
    sent: true;
    accountId: string;
    messageId: string;
  } {
    const accountId = String(params.accountId ?? this.accounts[0]?.id ?? '').toLowerCase();
    const to = Array.isArray(params.to) ? params.to.map(String).filter(Boolean) : [];
    const cc = Array.isArray(params.cc) ? params.cc.map(String).filter(Boolean) : [];
    const bcc = Array.isArray(params.bcc) ? params.bcc.map(String).filter(Boolean) : [];
    const subject = String(params.subject ?? '').trim();
    const body = String(params.body ?? '').trim();
    const files = Array.isArray(params.files) ? (params.files as ComposeFile[]) : [];
    const skipAttachmentCheck = Boolean(params.skipAttachmentCheck);

    const account = this.accountById(accountId);
    if (!account) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Account '${accountId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (to.length === 0 && cc.length === 0 && bcc.length === 0) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Add at least one recipient.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    if (!subject && !body) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Email subject or body is required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const totalBytes = files.reduce((s, f) => s + (f.size ?? 0), 0);
    if (totalBytes > 25_000_000) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.ATTACHMENT_TOO_LARGE,
        'Attachments exceed the 25 MB limit.',
        { errorType: 'ATTACHMENT_TOO_LARGE' }
      );
    }
    if (files.length === 0 && !skipAttachmentCheck && mentionsAttachment(body)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.MISSING_ATTACHMENT_CHECK,
        'Your email mentions an attachment, but no files are attached.',
        { errorType: 'MISSING_ATTACHMENT_CHECK' }
      );
    }

    this.idCounter += 1;
    const threadId = `new-${this.idCounter}`;
    const messageId = `${threadId}-1`;
    const nowIso = new Date().toISOString();
    const thread: MailThread = {
      id: threadId,
      accountId: account.id,
      key: `${account.id}/${threadId}`,
      subject: subject || '(No subject)',
      messages: [
        {
          id: messageId,
          threadId,
          from: makeAddr(this.voiceProfile.fullName, account.email),
          to: to.map((e) => makeAddr(null, e)),
          cc: cc.map((e) => makeAddr(null, e)),
          replyTo: [],
          subject: subject || '(No subject)',
          date: nowIso,
          bodyText: body,
          quotedText: null,
          snippet: body.slice(0, 120),
          isFromMe: true,
          isAutomated: false,
          hasHtml: false,
          attachments: files.map((f, i) => ({
            id: `${messageId}-att-${i + 1}`,
            messageId,
            name: f.name,
            size: f.size,
            mimeType: 'application/octet-stream',
          })),
          listUnsubscribe: null,
          listUnsubscribePost: null,
        },
      ],
      isUnread: false,
      isBulk: false,
      isStarred: false,
      isImportant: false,
      isReplied: true,
      hasAttachments: files.length > 0,
      lastDate: nowIso,
      webUrl: null,
    };
    this.sentThreads.unshift(thread);
    this.savedDrafts.newEmail = null;
    this.emitMailUpdated('mutation');
    return { sent: true, accountId: account.id, messageId };
  }

  private handleMailAttachment(params: Record<string, unknown>): {
    localPath: string;
    name: string;
    size: number;
    mimeType: string;
    quarantined: true;
  } {
    const name = String(params.name ?? 'attachment.pdf').replace(/[<>:"/\\|?*]/g, '_');
    return {
      localPath: `in-memory://woozy-demo-attachments/${name}`,
      name,
      size: 248_120,
      mimeType: name.endsWith('.ics') ? 'text/calendar' : 'application/pdf',
      quarantined: true,
    };
  }

  private handleMailMakeTask(params: Record<string, unknown>): { link: TaskLink } {
    const threadKey = String(params.threadKey ?? '');
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const brief = this.briefs.get(threadKey);
    const title = String(params.title ?? brief?.task.title ?? thread.subject).trim();
    if (!title) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Task title cannot be empty.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const project =
      typeof params.project === 'string'
        ? params.project
        : params.project === null
          ? null
          : brief?.task.project ?? null;
    const priority =
      typeof params.priority === 'string' &&
      ['critical', 'high', 'medium', 'low'].includes(params.priority)
        ? (params.priority as TaskPriority)
        : brief?.task.priority ?? 'medium';
    // CONTRACT.md: A task's due date is ONLY ever the brief's deadline (never invented).
    const includeDeadline =
      typeof params.includeDeadline === 'boolean'
        ? params.includeDeadline
        : params.dueDate === null
          ? false
          : true;
    const dueDate = includeDeadline ? brief?.deadline?.date ?? null : null;

    const created = this.handleTasksAdd({
      title,
      dueDate,
      projectName: project,
      priority,
    });
    const link: TaskLink = {
      threadKey,
      taskId: created.task.id,
      title: created.task.title,
      project: created.task.project,
      dueDate: created.task.dueDate,
      done: false,
      createdAt: new Date().toISOString(),
      changeId: created.changeId,
    };
    this.taskLinks.set(threadKey, link);
    this.emitMailUpdated('mutation');
    return { link };
  }

  private handleMailCompleteTask(params: Record<string, unknown>): {
    ok: true;
    threadKey: string;
    changeId: string | null;
  } {
    const threadKey = String(params.threadKey ?? '');
    const link = this.taskLinks.get(threadKey);
    if (!link) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, 'No linked task for this thread.', {
        errorType: 'NOT_FOUND',
      });
    }
    const res = this.handleTasksComplete({ taskId: link.taskId });
    link.done = true;
    link.changeId = res.changeId;
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey, changeId: res.changeId };
  }

  private handleMailUndoTask(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    const link = this.taskLinks.get(threadKey);
    if (link?.changeId) {
      this.handleTasksUndo({ changeId: link.changeId });
      link.done = false;
      this.emitMailUpdated('mutation');
    }
    return { ok: true, threadKey };
  }

  private handleMailSetFollowUp(params: Record<string, unknown>): { ok: true; followUp: FollowUp } {
    const threadKey = String(params.threadKey ?? '');
    const due = String(params.due ?? '');
    if (!Number.isFinite(Date.parse(due))) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Valid ISO due timestamp required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const followUp: FollowUp = { threadKey, due, since: new Date().toISOString() };
    this.followUps.set(threadKey, followUp);
    this.emitMailUpdated('mutation');
    return { ok: true, followUp };
  }

  private handleMailClearFollowUp(params: Record<string, unknown>): { ok: true; threadKey: string } {
    const threadKey = String(params.threadKey ?? '');
    this.followUps.delete(threadKey);
    this.emitMailUpdated('mutation');
    return { ok: true, threadKey };
  }

  /** The same rules as WoozyMailCore's LookingForLooseEnds, over the demo mail. */
  private handleMailLooseEnds(params: Record<string, unknown>): LooseEndsResponse {
    const now = Date.now();
    const oldest = now - LOOSE_ENDS_DAYS * 86_400_000;
    if (params.look === true) this.lookedForLooseEndsAt = new Date(now).toISOString();
    const looked = this.lookedForLooseEndsAt !== null;
    const inInbox = new Set(this.inboxThreads.map((t) => t.key));
    const archived = new Set(this.archivedThreads.map((t) => t.key));
    const scheduled = new Set(this.scheduledSends.map((s) => s.threadKey));
    const seen = new Set<string>();
    const owed: InboxRow[] = [];
    const silent: InboxRow[] = [];
    for (const thread of [...this.inboxThreads, ...(looked ? this.sentThreads : [])]) {
      if (seen.has(thread.key) || archived.has(thread.key) || scheduled.has(thread.key)) continue;
      seen.add(thread.key);
      const row = this.toInboxRow(thread);
      const last = thread.messages[thread.messages.length - 1];
      if (!row || !last || (row.snooze && Date.parse(row.snooze.until) > now)) continue;
      const lastIncoming = [...thread.messages].reverse().find((m) => !m.isFromMe);
      const sentAt = Date.parse(last.date);
      const reminder =
        row.followUp && !(lastIncoming && Date.parse(lastIncoming.date) > Date.parse(row.followUp.since))
          ? row.followUp
          : null;
      if (reminder && Date.parse(reminder.due) > now) continue;
      const open = sentAt >= oldest && this.letGo.get(thread.key) !== last.id;
      if (last.isFromMe) {
        const quiet = now - sentAt >= LOOSE_ENDS_QUIET_DAYS * 86_400_000;
        const waits = !lastIncoming || last.bodyText.includes('?');
        if (reminder || (open && quiet && waits && !row.thread.isBulk)) {
          silent.push({
            ...row,
            followUp: { threadKey: thread.key, due: new Date(now).toISOString(), since: last.date },
          });
        }
      } else if (
        open &&
        inInbox.has(thread.key) &&
        !row.isHandled &&
        (!row.thread.isBulk || row.thread.isStarred) &&
        row.brief?.kind === 'needsYou'
      ) {
        owed.push(row);
      }
    }
    const older = (a: InboxRow, b: InboxRow): number =>
      Date.parse(a.thread.lastDate) - Date.parse(b.thread.lastDate) || a.id.localeCompare(b.id);
    const visible = this.accounts.filter((a) => !this.hiddenAccounts.has(a.id)).map((a) => a.id);
    return {
      owed: owed.sort(older),
      silent: silent.sort(older),
      drafts: looked
        ? deepClone(
            this.mailboxDrafts.filter(
              (d) =>
                visible.includes(d.accountId) &&
                Date.parse(d.savedAt) >= oldest &&
                this.letGo.get(d.id) !== d.version
            )
          )
        : [],
      checked: looked ? visible : [],
      problems: {},
      cutShort: [],
      draftsUnread: [],
      lookedAt: this.lookedForLooseEndsAt,
      days: LOOSE_ENDS_DAYS,
      limit: 100,
    };
  }

  private handleMailSetLetGo(params: Record<string, unknown>): { ok: true; key: string } {
    const key = String(params.key ?? '');
    if (params.on !== true) {
      this.letGo.delete(key);
      return { ok: true, key };
    }
    const messages = this.findThreadAnywhere(key)?.messages ?? [];
    const version =
      this.mailboxDrafts.find((d) => d.id === key)?.version ?? messages[messages.length - 1]?.id;
    if (!version) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `'${key}' was not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    this.letGo.set(key, version);
    return { ok: true, key };
  }

  private handleMailSetSenderRule(params: Record<string, unknown>): {
    ok: true;
    address: string;
    rule: SenderRule | null;
  } {
    const address = String(params.address ?? params.email ?? '').trim().toLowerCase();
    const rawRule = params.rule as SenderRule | null | undefined;
    if (!address) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing or invalid string parameter 'address'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    let rule: SenderRule | null = null;
    if (rawRule === 'show' || rawRule === 'fold') {
      this.senderRules.set(address, rawRule);
      rule = rawRule;
    } else {
      this.senderRules.delete(address);
    }
    this.emitMailUpdated('mutation');
    return { ok: true, address, rule };
  }

  private computeLabelStats(accountIdFilter?: string | null): {
    labels: MailLabel[];
    counts: Record<string, number>;
    unreadCounts: Record<string, number>;
  } {
    const visibleAccountIds = new Set(
      this.accounts
        .filter((a) => !this.hiddenAccounts.has(a.id))
        .map((a) => a.id)
    );
    const normalizedFilter = accountIdFilter?.trim().toLowerCase() || null;

    const labels = this.userLabels
      .filter((l) => {
        if (!visibleAccountIds.has(l.accountId)) return false;
        if (normalizedFilter && l.accountId !== normalizedFilter) return false;
        return true;
      })
      .map((l) => ({ ...l }))
      .sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }) || a.id.localeCompare(b.id));

    const counts: Record<string, number> = {};
    const unreadCounts: Record<string, number> = {};
    const seenThreadKeys = new Set<string>();
    for (const thread of [...this.inboxThreads, ...this.archivedThreads, ...this.sentThreads]) {
      if (seenThreadKeys.has(thread.key)) continue;
      seenThreadKeys.add(thread.key);
      if (!visibleAccountIds.has(thread.accountId)) continue;
      if (normalizedFilter && thread.accountId !== normalizedFilter) continue;
      for (const lid of thread.labelIds ?? []) {
        const key = `${thread.accountId}/${lid}`;
        counts[key] = (counts[key] ?? 0) + 1;
        if (thread.isUnread) {
          unreadCounts[key] = (unreadCounts[key] ?? 0) + 1;
        }
      }
    }

    return { labels, counts, unreadCounts };
  }

  private handleMailLabelsList(params: Record<string, unknown>): MailLabelsListResponse {
    const accountId =
      typeof params.accountId === 'string' && params.accountId.trim().length > 0
        ? params.accountId.trim().toLowerCase()
        : null;
    const stats = this.computeLabelStats(accountId);
    return {
      labels: stats.labels,
      counts: stats.counts,
      unreadCounts: stats.unreadCounts,
    };
  }

  private handleMailLabelsCreate(params: Record<string, unknown>): { label: MailLabel } {
    const accountId = String(params.accountId ?? '').trim().toLowerCase();
    const account = this.accountById(accountId);
    if (!account) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Account '${accountId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const cleanName = validateDemoLabelName(params.name);
    const duplicate = this.userLabels.some(
      (l) => l.accountId === account.id && l.name.toLowerCase() === cleanName.toLowerCase()
    );
    if (duplicate) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `A label named "${cleanName}" already exists.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const colorHex = normalizeDemoColorHex(params.colorHex);
    const slug = cleanName
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, '_')
      .replace(/^_+|_+$/g, '')
      .slice(0, 24) || 'label';
    const seqNum = this.idCounter++;
    const id =
      account.kind === 'outlook'
        ? cleanName
        : account.kind === 'imap'
          ? `$woozy_${slug}_${seqNum}`
          : `Label_${slug}_${seqNum}`;
    const label: MailLabel = {
      id,
      accountId: account.id,
      key: `${account.id}/${id}`,
      name: cleanName,
      colorHex,
      kind: 'user',
      isLocalOnly: account.kind === 'imap',
      autoApply: false,
      aiRule: null,
    };
    this.userLabels.push(label);
    this.emitMailUpdated('labels');
    return { label: { ...label } };
  }

  private handleMailLabelsUpdate(params: Record<string, unknown>): { label: MailLabel } {
    const accountId = String(params.accountId ?? '').trim().toLowerCase();
    const labelId = String(params.labelId ?? '').trim();
    if (!accountId || !labelId) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing required parameters 'accountId' and 'labelId'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (isDemoForbiddenLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.',
        { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: labelId }
      );
    }
    if (isDemoSystemLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `System label '${labelId}' cannot be modified.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const cleanName = validateDemoLabelName(params.name);
    const existing = this.userLabels.find(
      (l) => l.accountId === accountId && l.id === labelId
    );
    if (!existing) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Label '${labelId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const duplicate = this.userLabels.some(
      (l) =>
        l.accountId === accountId &&
        l.id !== labelId &&
        l.name.toLowerCase() === cleanName.toLowerCase()
    );
    if (duplicate) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `A label named "${cleanName}" already exists.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    existing.name = cleanName;
    if (params.colorHex !== undefined) {
      existing.colorHex = normalizeDemoColorHex(params.colorHex);
    }
    this.emitMailUpdated('labels');
    return { label: { ...existing } };
  }

  private handleMailLabelsApply(params: Record<string, unknown>): MailLabelsApplyResponse {
    const threadKey = String(params.threadKey ?? '').trim();
    const addLabelIds = Array.isArray(params.addLabelIds)
      ? params.addLabelIds.map((v) => String(v))
      : [];
    const removeLabelIds = Array.isArray(params.removeLabelIds)
      ? params.removeLabelIds.map((v) => String(v))
      : [];
    validateDemoLabelMutation(addLabelIds, removeLabelIds);

    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const next = new Set(thread.labelIds ?? []);
    for (const id of addLabelIds) {
      const cleanId = id.trim();
      next.add(cleanId);
      this.dismissedLabelSuggestions.delete(`${thread.key}#${cleanId}`);
    }
    for (const id of removeLabelIds) {
      const cleanId = id.trim();
      next.delete(cleanId);
      this.dismissedLabelSuggestions.add(`${thread.key}#${cleanId}`);
    }
    thread.labelIds = normalizeDemoLabelIds(Array.from(next));
    const touched = new Set([...addLabelIds, ...removeLabelIds].map((id) => id.trim()));
    const brief = this.briefs.get(thread.key);
    if (brief?.suggestedLabels && touched.size > 0) {
      const remaining = brief.suggestedLabels.filter((s) => !touched.has(s.labelId));
      brief.suggestedLabels = remaining;
    }
    this.emitMailUpdated('labels');
    return {
      threadKey: thread.key,
      labelIds: [...thread.labelIds],
    };
  }

  private handleMailLabelsSetAiRule(params: Record<string, unknown>): { label: MailLabel } {
    const accountId = String(params.accountId ?? '').trim().toLowerCase();
    const labelId = String(params.labelId ?? '').trim();
    if (!accountId || !labelId) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing required parameters 'accountId' and 'labelId'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (isDemoForbiddenLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never modifies Trash, Spam, or Drafts via labels.',
        { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: labelId }
      );
    }
    if (isDemoSystemLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `System label '${labelId}' cannot use AI label rules.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (typeof params.autoApply !== 'boolean') {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing or invalid boolean parameter 'autoApply'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const cleanRule = validateDemoAiRule(params.aiRule);
    const existing = this.userLabels.find(
      (l) => l.accountId === accountId && l.id === labelId
    );
    if (!existing) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Label '${labelId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    existing.autoApply = params.autoApply;
    existing.aiRule = cleanRule;
    this.emitMailUpdated('labels');
    return { label: { ...existing } };
  }

  private handleMailLabelsDismissSuggestion(params: Record<string, unknown>): { ok: true } {
    const threadKey = String(params.threadKey ?? '').trim();
    const labelId = String(params.labelId ?? '').trim();
    if (!threadKey || !labelId) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing required parameters 'threadKey' and 'labelId'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (isDemoForbiddenLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never modifies Trash, Spam, or Drafts via labels.',
        { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: labelId }
      );
    }
    if (isDemoSystemLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `System label '${labelId}' cannot be dismissed here.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const thread = this.findThreadAnywhere(threadKey);
    if (!thread) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Thread '${threadKey}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    this.dismissedLabelSuggestions.add(`${thread.key}#${labelId}`);
    const brief = this.briefs.get(thread.key);
    if (brief?.suggestedLabels) {
      brief.suggestedLabels = brief.suggestedLabels.filter((s) => s.labelId !== labelId);
    }
    this.emitMailUpdated('labels');
    return { ok: true };
  }

  private handleMailLabelsThreads(params: Record<string, unknown>): MailLabelsThreadsResponse {
    const accountId = String(params.accountId ?? '').trim().toLowerCase();
    const labelId = String(params.labelId ?? '').trim();
    if (!accountId || !labelId) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        "Missing required parameters 'accountId' and 'labelId'.",
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (isDemoForbiddenLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.',
        { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: labelId }
      );
    }
    if (isDemoSystemLabel(labelId)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `System label '${labelId}' cannot be queried via mail.labels.threads.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const rawLimit = Number(params.limit ?? 50);
    const limit = Math.min(200, Math.max(1, Number.isFinite(rawLimit) ? rawLimit : 50));
    const seen = new Set<string>();
    const rows: InboxRow[] = [];
    for (const thread of [...this.inboxThreads, ...this.archivedThreads, ...this.sentThreads]) {
      if (seen.has(thread.key)) continue;
      if (thread.accountId !== accountId) continue;
      if (!(thread.labelIds ?? []).includes(labelId)) continue;
      const row = this.toInboxRow(thread);
      if (row) {
        seen.add(thread.key);
        rows.push(row);
      }
    }
    rows.sort((a, b) => Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate));
    return {
      labelKey: `${accountId}/${labelId}`,
      rows: rows.slice(0, limit),
    };
  }

  private handleScheduledCreate(params: Record<string, unknown>): { item: ScheduledSend } {
    const sendAt = String(params.sendAt ?? '');
    const sendMs = Date.parse(sendAt);
    if (!Number.isFinite(sendMs) || sendMs <= Date.now()) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Scheduled send time must be in the future.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const body = String(params.body ?? '').trim();
    const files = Array.isArray(params.files) ? (params.files as ComposeFile[]) : [];
    const skipAttachmentCheck = Boolean(params.skipAttachmentCheck);
    if (files.length === 0 && !skipAttachmentCheck && mentionsAttachment(body)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.MISSING_ATTACHMENT_CHECK,
        'Your email mentions an attachment, but no files are attached.',
        { errorType: 'MISSING_ATTACHMENT_CHECK' }
      );
    }

    this.idCounter += 1;
    const item: ScheduledSend = {
      id: `demo-sched-${this.idCounter}`,
      sendAt: new Date(sendMs).toISOString(),
      setAt: new Date().toISOString(),
      accountId: String(params.accountId ?? this.accounts[0]?.id ?? ''),
      threadKey: typeof params.threadKey === 'string' ? params.threadKey : null,
      replyAll: params.replyAll !== false,
      answering: typeof params.answering === 'string' ? params.answering : null,
      to: Array.isArray(params.to) ? params.to.map(String) : [],
      cc: Array.isArray(params.cc) ? params.cc.map(String) : [],
      bcc: Array.isArray(params.bcc) ? params.bcc.map(String) : [],
      subject: String(params.subject ?? ''),
      body,
      files: deepClone(files),
      name: String(params.name ?? (Array.isArray(params.to) ? params.to[0] : 'Recipient')),
      state: 'waiting',
      reason: null,
      maySent: false,
      newer: false,
    };
    this.scheduledSends.push(item);
    this.scheduledSends.sort((a, b) => Date.parse(a.sendAt) - Date.parse(b.sendAt));
    if (item.threadKey) delete this.savedDrafts.replies[item.threadKey];
    else this.savedDrafts.newEmail = null;

    this.emitMailUpdated('scheduled');
    this.emit('status.changed', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      status: this.buildSyncStatus(),
    });
    return { item: deepClone(item) };
  }

  private handleScheduledUpdate(params: Record<string, unknown>): { item: ScheduledSend } {
    const id = String(params.id ?? '');
    const item = this.scheduledSends.find((s) => s.id === id);
    if (!item) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Scheduled email '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (item.state === 'sending') {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.ACCOUNT_BUSY_SENDING,
        'Cannot edit a scheduled email while it is sending.',
        { errorType: 'ACCOUNT_BUSY_SENDING' }
      );
    }
    if (item.maySent && params.retryFailed !== true) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT,
        'Check Sent before retrying an email that may already have gone.',
        { errorType: 'SEND_UNKNOWN_MAY_HAVE_SENT', mayHaveSent: true }
      );
    }
    if (typeof params.sendAt === 'string') {
      const ms = Date.parse(params.sendAt);
      if (!Number.isFinite(ms) || ms <= Date.now()) {
        throw new BridgeRpcError(
          RPC_ERROR_CODE.INVALID_PARAMS,
          'Scheduled send time must be in the future.',
          { errorType: 'INVALID_PARAMS' }
        );
      }
      item.sendAt = new Date(ms).toISOString();
    }
    if (typeof params.subject === 'string') item.subject = params.subject;
    if (typeof params.body === 'string') item.body = params.body;
    if (Array.isArray(params.to)) item.to = params.to.map(String);
    if (Array.isArray(params.cc)) item.cc = params.cc.map(String);
    if (Array.isArray(params.bcc)) item.bcc = params.bcc.map(String);
    if (typeof params.replyAll === 'boolean') item.replyAll = params.replyAll;
    if (params.retryFailed === true) {
      item.state = 'waiting';
      item.reason = null;
      item.maySent = false;
      item.newer = false;
    }
    this.scheduledSends.sort((a, b) => Date.parse(a.sendAt) - Date.parse(b.sendAt));
    this.emitMailUpdated('scheduled');
    return { item: deepClone(item) };
  }

  private handleScheduledCancel(params: Record<string, unknown>): {
    cancelled: true;
    id: string;
    restoredDraft: ParkedDraft | ComposeNewEmailDraft | null;
  } {
    const id = String(params.id ?? '');
    const idx = this.scheduledSends.findIndex((s) => s.id === id);
    if (idx === -1) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Scheduled email '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const item = this.scheduledSends[idx];
    if (item.state === 'sending') {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.ACCOUNT_BUSY_SENDING,
        'Cannot cancel while sending.',
        { errorType: 'ACCOUNT_BUSY_SENDING' }
      );
    }
    this.scheduledSends.splice(idx, 1);

    const restoreToDraft = params.restoreToDraft !== false;
    let restoredDraft: ParkedDraft | ComposeNewEmailDraft | null = null;
    if (restoreToDraft) {
      if (item.threadKey) {
        const reply: ParkedDraft = {
          text: item.body,
          replyAll: item.replyAll,
          files: deepClone(item.files),
          answering: item.answering,
          maySent: item.maySent,
        };
        this.savedDrafts.replies[item.threadKey] = reply;
        restoredDraft = deepClone(reply);
      } else {
        const draft: ComposeNewEmailDraft = {
          accountId: item.accountId,
          to: item.to.join(', '),
          cc: item.cc.join(', '),
          bcc: item.bcc.join(', '),
          showsCc: item.cc.length > 0,
          showsBcc: item.bcc.length > 0,
          subject: item.subject,
          body: item.body,
          line: '',
          files: deepClone(item.files),
        };
        this.savedDrafts.newEmail = draft;
        restoredDraft = deepClone(draft);
      }
    }
    this.emitMailUpdated('scheduled');
    this.emit('status.changed', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      status: this.buildSyncStatus(),
    });
    return { cancelled: true, id, restoredDraft };
  }

  private handleDraftsSave(params: Record<string, unknown>): { saved: true } {
    const kind = String(params.kind ?? '');
    if (kind === 'reply') {
      const threadKey = String(params.threadKey ?? '');
      const reply = params.reply as ParkedDraft | undefined;
      if (!threadKey || !reply) {
        throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Reply draft and threadKey required.', {
          errorType: 'INVALID_PARAMS',
        });
      }
      this.savedDrafts.replies[threadKey] = deepClone(reply);
      return { saved: true };
    }
    if (kind === 'newEmail') {
      this.savedDrafts.newEmail = params.newEmail
        ? deepClone(params.newEmail as ComposeNewEmailDraft)
        : null;
      return { saved: true };
    }
    throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, "Draft kind must be 'reply' or 'newEmail'.", {
      errorType: 'INVALID_PARAMS',
    });
  }

  private handleDraftsDelete(params: Record<string, unknown>): { deleted: true } {
    const kind = String(params.kind ?? '');
    if (kind === 'reply') {
      delete this.savedDrafts.replies[String(params.threadKey ?? '')];
      return { deleted: true };
    }
    if (kind === 'newEmail') {
      this.savedDrafts.newEmail = null;
      return { deleted: true };
    }
    throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, "Draft kind must be 'reply' or 'newEmail'.", {
      errorType: 'INVALID_PARAMS',
    });
  }

  // MARK: - Writing Tools & Snippets Handlers

  private handleWritingRewrite(params: Record<string, unknown>): WritingRewriteResult {
    const originalText = String(params.text ?? params.draft ?? '').trim();
    const instruction = String(params.instruction ?? '').trim();
    const tone = typeof params.tone === 'string' && params.tone.trim() ? params.tone.trim() : null;
    if (!originalText || (!instruction && !tone)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Provide text/draft and either an instruction or tone.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    let next = originalText;
    if (instruction) {
      next = this.handleMailAdjustDraft({
        threadKey: String(params.threadKey ?? ''),
        draft: next,
        instruction,
      }).draft;
    }
    if (tone) {
      next = applyDemoTone(next, tone);
    }
    const { writerUsed, modelUsed } = this.resolveWriterSummary(
      params.writerOverride as Record<string, unknown> | undefined
    );
    return {
      text: next,
      draft: next,
      originalText,
      toneApplied: tone,
      instruction: instruction || (tone ? `Rewrite in ${tone} tone` : ''),
      writerUsed,
      modelUsed,
    };
  }

  private handleWritingTones(): WritingTonesResult {
    return {
      tones: deepClone([...WRITING_TONE_STARTERS]),
      activePreset: this.preferences.writingTonePreset,
      currentStyle: this.voiceProfile.style,
      casualSignOff: this.voiceProfile.casualSignOff,
      formalSignOff: this.voiceProfile.formalSignOff,
    };
  }

  private handleWritingSnippetsSave(params: Record<string, unknown>): {
    saved: true;
    snippet: ReplySnippet;
  } {
    const name = String(params.name ?? '').trim();
    const body = String(params.body ?? '').trim();
    if (!name || !body) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Snippet name and body are required.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const shortcut = normalizeSnippetShortcut(String(params.shortcut ?? ''));
    const existingId =
      typeof params.id === 'string' && params.id.trim().length > 0 ? params.id.trim() : null;
    const existingIdx = existingId
      ? this.snippets.findIndex((s) => s.id === existingId)
      : -1;
    const snippet: ReplySnippet = {
      id: existingId ?? `snip-${++this.idCounter}`,
      name,
      shortcut,
      body,
    };
    if (existingIdx >= 0) {
      this.snippets[existingIdx] = snippet;
    } else {
      this.snippets.push(snippet);
    }
    return { saved: true, snippet: { ...snippet } };
  }

  private handleWritingSnippetsDelete(params: Record<string, unknown>): {
    deleted: true;
    id: string;
  } {
    const id = String(params.id ?? '').trim();
    const idx = this.snippets.findIndex((s) => s.id === id);
    if (idx === -1) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Snippet '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    this.snippets.splice(idx, 1);
    return { deleted: true, id };
  }

  // MARK: - Accounts & Native Google OAuth Handlers

  private handleAccountsList(): AccountsListResponse {
    const listed: ListedAccount[] = this.accounts.map((account) => ({
      account: { ...account },
      hidden: this.hiddenAccounts.has(account.id),
      authMode:
        this.accountAuthModes.get(account.id) ??
        (account.kind === 'gmail'
          ? this.nativeGoogleEmails.has(account.id)
            ? 'oauth'
            : 'gog'
          : account.kind),
      signature: this.signatures.get(account.id) ?? null,
      error: null,
      imapConfig: account.kind === 'imap' ? deepClone(this.imapConfigs.get(account.id) ?? null) : null,
    }));
    return {
      accounts: listed,
      gmailReadiness: {
        gogInstalled: true,
        credentialsConfigured: true,
        nativeOAuthConfigured: this.googleOAuthClientConfigured,
        nativeEmails: Array.from(this.nativeGoogleEmails).sort(),
        message: 'Demo mode — connect live Gmail accounts via WoozyMailBridge.',
      },
      outlookConfig: { clientId: 'demo-outlook-client-id', tenant: 'common' },
    };
  }

  private handleAccountsUpdateMeta(params: Record<string, unknown>): {
    ok: true;
    account: MailAccount;
  } {
    const id = String(params.accountId ?? '').toLowerCase();
    const account = this.accountById(id);
    if (!account) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Account '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (typeof params.label === 'string' && params.label.trim().length > 0) {
      account.label = params.label.trim();
    }
    if (typeof params.colorIndex === 'number' && Number.isInteger(params.colorIndex)) {
      account.colorIndex = Math.max(0, Math.min(7, params.colorIndex));
    }
    if (typeof params.hidden === 'boolean') {
      if (params.hidden) this.hiddenAccounts.add(account.id);
      else this.hiddenAccounts.delete(account.id);
    }
    if (params.signature !== undefined) {
      if (typeof params.signature === 'string' && params.signature.trim().length > 0) {
        this.signatures.set(account.id, params.signature.trim());
      } else {
        this.signatures.delete(account.id);
      }
    }
    this.emitMailUpdated('accounts');
    return { ok: true, account: { ...account } };
  }

  private handleAccountsAddGmail(params: Record<string, unknown>): {
    added: true;
    account: MailAccount;
  } {
    const email = String(params.email ?? '').trim().toLowerCase();
    if (!email.includes('@')) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Valid email address required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const existing = this.accountById(email);
    const account: MailAccount = existing ?? {
      id: email,
      email,
      kind: 'gmail',
      label: String(params.label ?? email.split('@')[0]),
      colorIndex: typeof params.colorIndex === 'number' ? params.colorIndex : this.accounts.length % 8,
    };
    if (!existing) this.accounts.push(account);
    this.accountAuthModes.set(account.id, 'gog');
    this.hiddenAccounts.delete(account.id);
    this.emitMailUpdated('accounts');
    return { added: true, account: { ...account } };
  }

  private handleAccountsGmailStartOAuth(params: Record<string, unknown>): GmailOAuthStartResult {
    const sessionId = `goauth-demo-${++this.idCounter}`;
    const loginHint =
      typeof params.loginHint === 'string' && params.loginHint.trim().length > 0
        ? params.loginHint.trim().toLowerCase()
        : null;
    const authUrl = `https://accounts.google.com/o/oauth2/v2/auth?client_id=demo.apps.googleusercontent.com&response_type=code&scope=email${loginHint ? `&login_hint=${encodeURIComponent(loginHint)}` : ''}`;
    const session: GoogleOAuthDemoSession = {
      id: sessionId,
      purpose: 'gmail',
      loginHint,
      label: typeof params.label === 'string' && params.label.trim() ? params.label.trim() : null,
      colorIndex: typeof params.colorIndex === 'number' ? params.colorIndex : this.accounts.length % 8,
      enableConnection: false,
      authUrl,
      status: 'waitingBrowser',
      email: loginHint ?? `demo-google-${this.idCounter}@woozy.example`,
    };
    this.googleOAuthSessions.set(sessionId, session);
    this.activeGmailOAuthSessionId = sessionId;
    this.emit('accounts.gmailOAuthProgress', {
      seq: this.nextSeq(),
      sessionId,
      purpose: 'gmail',
      stage: 'waitingBrowser',
      authUrl,
      email: null,
      error: null,
    });
    return {
      sessionId,
      status: 'waitingBrowser',
      authUrl,
      clientConfigured: this.googleOAuthClientConfigured,
      error: null,
    };
  }

  private handleAccountsGmailOAuthStatus(params: Record<string, unknown>): GmailOAuthStatusResult {
    const requestedId =
      typeof params.sessionId === 'string' && params.sessionId.trim().length > 0
        ? params.sessionId.trim()
        : this.activeGmailOAuthSessionId;

    if (!requestedId) {
      return {
        sessionId: null,
        status: 'idle',
        authUrl: null,
        email: null,
        account: null,
        error: null,
        clientConfigured: this.googleOAuthClientConfigured,
        nativeEmails: Array.from(this.nativeGoogleEmails).sort(),
        gogInstalled: true,
      };
    }

    const session = this.googleOAuthSessions.get(requestedId);
    if (!session || session.purpose !== 'gmail') {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, 'Unknown Google OAuth session.', {
        errorType: 'NOT_FOUND',
      });
    }

    if (params.cancel === true) {
      session.status = 'cancelled';
      if (this.activeGmailOAuthSessionId === session.id) this.activeGmailOAuthSessionId = null;
      return {
        sessionId: session.id,
        status: 'cancelled',
        authUrl: session.authUrl,
        email: null,
        account: null,
        error: null,
        clientConfigured: this.googleOAuthClientConfigured,
        nativeEmails: Array.from(this.nativeGoogleEmails).sort(),
        gogInstalled: true,
      };
    }

    // Complete session on poll in demo mode
    const email = (session.email ?? 'alex.demo@woozy.example').toLowerCase();
    session.status = 'completed';
    if (this.activeGmailOAuthSessionId === session.id) this.activeGmailOAuthSessionId = null;

    let account = this.accountById(email);
    if (!account) {
      account = {
        id: email,
        email,
        kind: 'gmail',
        label: session.label ?? email.split('@')[0],
        colorIndex: Math.max(0, Math.min(7, session.colorIndex)),
      };
      this.accounts.push(account);
    }
    this.nativeGoogleEmails.add(email);
    this.accountAuthModes.set(email, 'oauth');
    this.hiddenAccounts.delete(email);
    this.emit('accounts.gmailOAuthProgress', {
      seq: this.nextSeq(),
      sessionId: session.id,
      purpose: 'gmail',
      stage: 'completed',
      authUrl: session.authUrl,
      email,
      error: null,
    });
    this.emitMailUpdated('accounts');
    this.emitStatusChanged();

    return {
      sessionId: session.id,
      status: 'completed',
      authUrl: session.authUrl,
      email,
      account: { ...account },
      error: null,
      clientConfigured: this.googleOAuthClientConfigured,
      nativeEmails: Array.from(this.nativeGoogleEmails).sort(),
      gogInstalled: true,
    };
  }

  private handleAccountsGmailSignOut(params: Record<string, unknown>): GmailSignOutResult {
    const rawId = String(params.email ?? params.accountId ?? '').trim().toLowerCase();
    if (!rawId) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Email or accountId is required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const account = this.accountById(rawId);
    if (!account) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Gmail account '${rawId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    this.nativeGoogleEmails.delete(account.id);
    this.hiddenAccounts.add(account.id);
    this.emitMailUpdated('accounts');
    this.emitStatusChanged();
    return {
      signedOut: true,
      email: account.email,
      accountId: account.id,
      stillInGog: false,
      manualRevokeCommand: null,
    };
  }

  private handleAccountsGmailListNative(): GmailListNativeResult {
    const signedInEmails = Array.from(this.nativeGoogleEmails).sort();
    const accounts = this.accounts
      .filter((a) => signedInEmails.includes(a.id) && !this.hiddenAccounts.has(a.id))
      .map((a) => ({ ...a }));
    return {
      clientConfigured: this.googleOAuthClientConfigured,
      signedInEmails,
      accounts,
    };
  }

  private handleAccountsGmailSignIn(
    params: Record<string, unknown>
  ): GmailOAuthStartResult | GmailOAuthStatusResult | { added: true; account: MailAccount } {
    if (params.mode === 'gog') {
      return this.handleAccountsAddGmail(params);
    }
    const started = this.handleAccountsGmailStartOAuth({
      loginHint: params.loginHint ?? params.email,
      label: params.label,
      colorIndex: params.colorIndex,
    });
    if (params.wait === true && started.sessionId) {
      return this.handleAccountsGmailOAuthStatus({ sessionId: started.sessionId });
    }
    return started;
  }

  private handleAccountsGmailImportOAuthClient(
    params: Record<string, unknown>
  ): GmailImportOAuthClientResult {
    if (params.reset === true) {
      return {
        imported: false,
        reset: true,
        clientId: '',
        clientConfigured: this.googleOAuthClientConfigured,
        hasUserOverride: false,
      };
    }
    const rawJson = typeof params.json === 'string' ? params.json.replace(/^\uFEFF/, '').trim() : '';
    let clientId = '';
    let clientSecret = '';
    if (rawJson) {
      let parsedUnknown: unknown;
      try {
        parsedUnknown = JSON.parse(rawJson);
      } catch {
        throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Malformed OAuth client JSON.', {
          errorType: 'INVALID_PARAMS',
        });
      }
      if (!parsedUnknown || typeof parsedUnknown !== 'object' || Array.isArray(parsedUnknown)) {
        throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Malformed OAuth client JSON.', {
          errorType: 'INVALID_PARAMS',
        });
      }
      const parsed = parsedUnknown as Record<string, unknown>;
      let body: Record<string, unknown>;
      if (parsed.installed && typeof parsed.installed === 'object' && !Array.isArray(parsed.installed)) {
        body = parsed.installed as Record<string, unknown>;
      } else if (parsed.web && typeof parsed.web === 'object') {
        throw new BridgeRpcError(
          RPC_ERROR_CODE.INVALID_PARAMS,
          'This is a Web application OAuth client JSON. Create a Desktop app OAuth 2.0 Client ID in Google Cloud Console instead (Web clients fail with redirect_uri_mismatch on local sign-in).',
          { errorType: 'INVALID_PARAMS' }
        );
      } else {
        body = parsed;
      }
      clientId = typeof body.client_id === 'string' ? body.client_id.trim() : '';
      clientSecret = typeof body.client_secret === 'string' ? body.client_secret.trim() : '';
    } else if (typeof params.path === 'string' && params.path.trim()) {
      clientId = 'demo-imported.apps.googleusercontent.com';
      clientSecret = 'demo-imported-secret';
    }
    const suffix = '.apps.googleusercontent.com';
    const prefix = clientId.endsWith(suffix) ? clientId.slice(0, -suffix.length) : '';
    if (
      !prefix ||
      !/^[A-Za-z0-9._-]+$/.test(prefix) ||
      prefix.startsWith('.') ||
      prefix.endsWith('.') ||
      prefix.includes('..')
    ) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'OAuth client JSON must contain a valid Desktop *.apps.googleusercontent.com client_id.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    if (!clientSecret || /\s/.test(clientSecret)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'OAuth client JSON is missing client_secret. Google requires both client_id and client_secret from a Desktop app OAuth client JSON.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    this.googleOAuthClientConfigured = true;
    return { imported: true, clientId, clientConfigured: true };
  }

  // MARK: - Multi-Provider AI Connections, Routing, Health & Subscriptions Handlers

  private serializeAIConnection(conn: InternalAIConnection): AIConnection {
    const health = this.aiHealthStates.get(conn.id) ?? {
      state: 'unknown',
      latencyMs: null,
      message: null,
      updatedAt: null,
    };
    return {
      id: conn.id,
      kind: conn.kind,
      name: conn.name,
      tagline: conn.tagline,
      costBadge: conn.costBadge,
      privacyBadge: conn.privacyBadge,
      symbolName: conn.symbolName,
      supportsWriting: conn.supportsWriting,
      requiresApiKey: conn.requiresApiKey,
      isLocalLoopbackDefault: conn.isLocalLoopbackDefault,
      baseUrl: conn.baseUrl,
      defaultBaseUrl: conn.defaultBaseUrl,
      effectiveBaseUrl: conn.baseUrl || conn.defaultBaseUrl,
      scannerModel: conn.scannerModel,
      writerModel: conn.writerModel,
      enabled: conn.enabled,
      hasApiKey: conn.hasApiKey,
      googleOAuthEmail: conn.kind === 'gemini' ? this.geminiOAuthEmail : null,
      isScanner:
        this.aiScannerTarget.kind === 'connection' &&
        this.aiScannerTarget.connectionId === conn.id,
      isWriter:
        this.aiWriterTarget.kind === 'connection' &&
        this.aiWriterTarget.connectionId === conn.id,
      health: { ...health },
      suggestedModels: deepClone(conn.suggestedModels),
    };
  }

  private buildAIRoutingPayload(): AIRoutingPayload {
    return {
      scanner: { ...this.aiScannerTarget },
      writer: { ...this.aiWriterTarget },
      draftWriter: this.preferences.draftWriter,
      smartAutoSort: this.preferences.smartAutoSort,
      promoAutoFold: this.preferences.promoAutoFold,
      includeCrossThreadContext: this.preferences.includeCrossThreadContext,
      sentMailVoiceMatching: this.preferences.sentMailVoiceMatching,
      voiceSampleCount: this.preferences.voiceSampleCount,
      customAutoSortLabels: [...this.preferences.customAutoSortLabels],
      builtInLabels: deepClone([...BUILT_IN_LABELS]),
    };
  }

  private emitAIConfigChanged(): void {
    this.emit('ai.configChanged', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      routing: this.buildAIRoutingPayload(),
    });
  }

  private emitAIHealthChanged(): void {
    this.emit('ai.healthChanged', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      health: this.handleAIHealthGet(),
    });
  }

  private handleAIConnectionsList(): AIConnectionsListResult {
    return {
      connections: Array.from(this.aiConnections.values()).map((c) =>
        this.serializeAIConnection(c)
      ),
      routing: this.buildAIRoutingPayload(),
      geminiOAuth: {
        signedIn: this.geminiOAuthEmail !== null,
        email: this.geminiOAuthEmail,
        clientConfigured: this.googleOAuthClientConfigured,
      },
    };
  }

  private handleAIConnectionsPresets(): AIConnectionPresetsResult {
    return {
      presets: deepClone([...AI_PRESET_CATALOG]),
      subscriptions: deepClone([...AI_SUBSCRIPTION_PRESETS]),
    };
  }

  private handleAIConnectionsSave(params: Record<string, unknown>): AIConnectionSaveResult {
    const rawKind = String(params.kind ?? '').trim();
    const isLmStudio = rawKind === 'lmStudio' || rawKind === 'lm-studio';
    const id =
      typeof params.id === 'string' && params.id.trim().length > 0
        ? params.id.trim()
        : isLmStudio
          ? 'lm-studio'
          : rawKind || `custom-${++this.idCounter}`;

    const existing = this.aiConnections.get(id);
    const kind: AIProviderKind = isLmStudio
      ? 'customOpenAI'
      : BUILT_IN_AI_KINDS.has(rawKind as AIProviderKind)
        ? (rawKind as AIProviderKind)
        : existing?.kind ?? 'customOpenAI';

    const preset =
      AI_PRESET_CATALOG.find((p) => p.id === id) ??
      AI_PRESET_CATALOG.find((p) => p.kind === kind);

    let validatedBaseUrl = existing?.baseUrl ?? preset?.defaultBaseUrl ?? '';
    if (typeof params.baseUrl === 'string') {
      validatedBaseUrl = validateAiBaseUrlOrThrow(params.baseUrl);
    }

    let hasApiKey = existing?.hasApiKey ?? false;
    if (params.clearApiKey === true) {
      hasApiKey = false;
    } else if (typeof params.apiKey === 'string' && params.apiKey.trim().length > 0) {
      // Never retain plaintext API key in state; track presence boolean only (SECURITY.md)
      hasApiKey = true;
    }

    const updated: InternalAIConnection = {
      id,
      kind,
      name:
        typeof params.name === 'string' && params.name.trim()
          ? params.name.trim()
          : existing?.name ?? preset?.name ?? id,
      tagline: existing?.tagline ?? preset?.tagline ?? 'Custom AI provider',
      costBadge: existing?.costBadge ?? preset?.costBadge ?? 'Custom',
      privacyBadge: existing?.privacyBadge ?? preset?.privacyBadge ?? 'HTTPS',
      symbolName: existing?.symbolName ?? preset?.symbolName ?? 'slider.horizontal.3',
      supportsWriting: existing?.supportsWriting ?? preset?.supportsWriting ?? true,
      requiresApiKey: existing?.requiresApiKey ?? preset?.requiresApiKey ?? false,
      isLocalLoopbackDefault:
        existing?.isLocalLoopbackDefault ?? Boolean(preset?.isLocal),
      baseUrl: validatedBaseUrl,
      defaultBaseUrl: existing?.defaultBaseUrl ?? preset?.defaultBaseUrl ?? '',
      scannerModel:
        typeof params.scannerModel === 'string'
          ? params.scannerModel.trim()
          : existing?.scannerModel ?? preset?.defaultScannerModel ?? '',
      writerModel:
        typeof params.writerModel === 'string'
          ? params.writerModel.trim()
          : existing?.writerModel ?? preset?.defaultWriterModel ?? '',
      enabled: typeof params.enabled === 'boolean' ? params.enabled : existing?.enabled ?? true,
      hasApiKey,
      suggestedModels: existing?.suggestedModels ?? deepClone(preset?.suggestedModels ?? []),
    };

    this.aiConnections.set(id, updated);
    if (!updated.enabled) {
      if (this.aiScannerTarget.kind === 'connection' && this.aiScannerTarget.connectionId === id) {
        this.aiScannerTarget = { kind: 'automatic', connectionId: null };
        this.preferences.aiScannerRole = 'automatic';
      }
      if (this.aiWriterTarget.kind === 'connection' && this.aiWriterTarget.connectionId === id) {
        this.aiWriterTarget = { kind: 'automatic', connectionId: null };
        this.preferences.aiWriterRole = 'automatic';
      }
    }

    this.emitAIConfigChanged();
    this.emitStatusChanged();

    return {
      saved: true,
      connection: this.serializeAIConnection(updated),
      routing: this.buildAIRoutingPayload(),
    };
  }

  private handleAIConnectionsDelete(params: Record<string, unknown>): AIConnectionDeleteResult {
    const id = String(params.id ?? '').trim();
    const existing = this.aiConnections.get(id);
    if (!existing) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `AI connection '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const isBuiltInSlot = BUILT_IN_AI_KINDS.has(id as AIProviderKind);
    if (isBuiltInSlot) {
      existing.enabled = false;
      if (params.clearApiKey !== false) existing.hasApiKey = false;
    } else {
      this.aiConnections.delete(id);
    }
    this.aiHealthStates.delete(id);

    if (this.aiScannerTarget.kind === 'connection' && this.aiScannerTarget.connectionId === id) {
      this.aiScannerTarget = { kind: 'automatic', connectionId: null };
      this.preferences.aiScannerRole = 'automatic';
    }
    if (this.aiWriterTarget.kind === 'connection' && this.aiWriterTarget.connectionId === id) {
      this.aiWriterTarget = { kind: 'automatic', connectionId: null };
      this.preferences.aiWriterRole = 'automatic';
    }

    this.emitAIConfigChanged();
    this.emitStatusChanged();

    return {
      deleted: true,
      id,
      resetToDefaultSlot: isBuiltInSlot,
      routing: this.buildAIRoutingPayload(),
    };
  }

  private handleAIConnectionsTest(params: Record<string, unknown>): AIConnectionTestResult {
    const id = String(params.id ?? '').trim();
    let conn = this.aiConnections.get(id);
    if (!conn && id.toLowerCase() === 'lm-studio') {
      conn = {
        id: 'lm-studio',
        kind: 'customOpenAI',
        name: 'LM Studio (Local)',
        tagline: 'Run GGUF models locally via LM Studio OpenAI server',
        costBadge: '$0 Local',
        privacyBadge: 'Localhost',
        symbolName: 'desktopcomputer',
        supportsWriting: true,
        requiresApiKey: false,
        isLocalLoopbackDefault: true,
        baseUrl: 'http://127.0.0.1:1234/v1',
        defaultBaseUrl: 'http://127.0.0.1:1234/v1',
        scannerModel: 'local-model',
        writerModel: 'local-model',
        enabled: false,
        hasApiKey: false,
        suggestedModels: [{ id: 'local-model', label: 'Active LM Studio model', hint: 'Local server' }],
      };
    }
    if (!conn) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `AI connection '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (typeof params.baseUrl === 'string' && params.baseUrl.trim()) {
      validateAiBaseUrlOrThrow(params.baseUrl);
    }
    const useWriter = Boolean(params.useWriterModel) && conn.supportsWriting;
    const model =
      (useWriter
        ? (params.writerModel as string | undefined) || conn.writerModel
        : (params.scannerModel as string | undefined) || conn.scannerModel) || 'default';
    const rawKey = typeof params.apiKey === 'string' ? params.apiKey.trim() : '';
    const rawBase = typeof params.baseUrl === 'string' ? params.baseUrl.toLowerCase() : conn.baseUrl.toLowerCase();
    const shouldFail = rawKey === 'invalid' || rawBase.includes('fail');
    const shouldRecordHealth = params.recordHealth !== false;
    const nowIso = new Date().toISOString();

    if (shouldFail) {
      const errorMsg = 'HTTP 401 Unauthorized — check your API key or sign in again.';
      const health: AIProviderHealthState = {
        state: 'broken',
        latencyMs: null,
        message: errorMsg,
        updatedAt: nowIso,
      };
      if (shouldRecordHealth) {
        this.aiHealthStates.set(id, health);
        this.aiActiveAlert = {
          id,
          providerName: conn.name,
          detail: errorMsg,
          fellBackToOnDevice: true,
          summary: `${conn.name} failed authentication — fell back to on-device triage.`,
          timestamp: nowIso,
        };
        this.emitAIHealthChanged();
        this.emitStatusChanged();
      }
      return { ok: false, id, model, latencyMs: null, reply: null, error: errorMsg, health };
    }

    const latencies: Record<string, number> = {
      jev: 46,
      ollama: 92,
      groq: 138,
      gemini: 185,
      openAI: 240,
      anthropic: 290,
      openRouter: 260,
      customOpenAI: 165,
    };
    const latencyMs = latencies[conn.kind] ?? 150;
    const health: AIProviderHealthState = {
      state: 'healthy',
      latencyMs,
      message: null,
      updatedAt: nowIso,
    };
    if (shouldRecordHealth) {
      this.aiHealthStates.set(id, health);
      if (this.aiActiveAlert?.id === id || this.aiActiveAlert?.providerName === conn.name) {
        this.aiActiveAlert = null;
      }
      this.emitAIHealthChanged();
      this.emitStatusChanged();
    }
    return { ok: true, id, model, latencyMs, reply: 'OK.', error: null, health };
  }

  private handleAIConnectionsStartGoogleGeminiOAuth(
    params: Record<string, unknown>
  ): GeminiOAuthStartResult {
    const sessionId = `gemini-oauth-demo-${++this.idCounter}`;
    const loginHint =
      typeof params.loginHint === 'string' && params.loginHint.trim()
        ? params.loginHint.trim().toLowerCase()
        : 'alex@woozy.example';
    const authUrl = `https://accounts.google.com/o/oauth2/v2/auth?client_id=demo.apps.googleusercontent.com&response_type=code&scope=cloud-platform%20userinfo.email&login_hint=${encodeURIComponent(loginHint)}`;
    const session: GoogleOAuthDemoSession = {
      id: sessionId,
      purpose: 'gemini',
      loginHint,
      label: null,
      colorIndex: 0,
      enableConnection: params.enableConnection !== false,
      authUrl,
      status: 'waitingBrowser',
      email: loginHint,
    };
    this.googleOAuthSessions.set(sessionId, session);
    this.activeGeminiOAuthSessionId = sessionId;
    this.emit('ai.geminiOAuthProgress', {
      seq: this.nextSeq(),
      sessionId,
      purpose: 'gemini',
      stage: 'openingBrowser',
      authUrl,
      email: null,
      error: null,
    });
    return {
      sessionId,
      status: 'waitingBrowser',
      authUrl,
      clientConfigured: this.googleOAuthClientConfigured,
      error: null,
    };
  }

  private handleAIConnectionsGoogleGeminiOAuthStatus(
    params: Record<string, unknown>
  ): GeminiOAuthStatusResult {
    const requestedId =
      typeof params.sessionId === 'string' && params.sessionId.trim()
        ? params.sessionId.trim()
        : this.activeGeminiOAuthSessionId;

    if (!requestedId) {
      return {
        sessionId: null,
        status: this.geminiOAuthEmail ? 'connected' : 'idle',
        authUrl: null,
        email: this.geminiOAuthEmail,
        signedIn: this.geminiOAuthEmail !== null,
        clientConfigured: this.googleOAuthClientConfigured,
        error: null,
      };
    }

    const session = this.googleOAuthSessions.get(requestedId);
    if (!session || session.purpose !== 'gemini') {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, 'Unknown Gemini OAuth session.', {
        errorType: 'NOT_FOUND',
      });
    }

    if (params.cancel === true) {
      session.status = 'cancelled';
      if (this.activeGeminiOAuthSessionId === session.id) this.activeGeminiOAuthSessionId = null;
      return {
        sessionId: session.id,
        status: 'cancelled',
        authUrl: session.authUrl,
        email: this.geminiOAuthEmail,
        signedIn: this.geminiOAuthEmail !== null,
        clientConfigured: this.googleOAuthClientConfigured,
        error: null,
      };
    }

    const email = (session.email ?? 'alex@woozy.example').toLowerCase();
    session.status = 'completed';
    if (this.activeGeminiOAuthSessionId === session.id) this.activeGeminiOAuthSessionId = null;
    this.geminiOAuthEmail = email;
    if (session.enableConnection) {
      const gemini = this.aiConnections.get('gemini');
      if (gemini) gemini.enabled = true;
    }
    this.emit('ai.geminiOAuthProgress', {
      seq: this.nextSeq(),
      sessionId: session.id,
      purpose: 'gemini',
      stage: 'completed',
      authUrl: session.authUrl,
      email,
      error: null,
    });
    this.emitAIConfigChanged();
    this.emitStatusChanged();

    return {
      sessionId: session.id,
      status: 'completed',
      authUrl: session.authUrl,
      email,
      signedIn: true,
      clientConfigured: this.googleOAuthClientConfigured,
      error: null,
    };
  }

  private handleAIConnectionsSignOutGoogleGemini(): GeminiSignOutResult {
    this.geminiOAuthEmail = null;
    this.aiHealthStates.delete('gemini');
    this.emitAIConfigChanged();
    this.emitStatusChanged();
    return { signedOut: true, email: null };
  }

  private parseRoleTarget(raw: unknown): AIRoleTarget {
    if (raw === null || raw === 'automatic') {
      return { kind: 'automatic', connectionId: null };
    }
    if (typeof raw === 'string' && raw.trim()) {
      return { kind: 'connection', connectionId: raw.trim() };
    }
    if (raw && typeof raw === 'object') {
      const obj = raw as Record<string, unknown>;
      if (obj.kind === 'automatic') return { kind: 'automatic', connectionId: null };
      if (obj.kind === 'connection' && typeof obj.connectionId === 'string' && obj.connectionId.trim()) {
        return { kind: 'connection', connectionId: obj.connectionId.trim() };
      }
    }
    throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Invalid AI role target.', {
      errorType: 'INVALID_PARAMS',
    });
  }

  private handleAIRoutingSet(params: Record<string, unknown>): AIRoutingPayload {
    let scannerChanged = false;

    if (params.scanner !== undefined) {
      const nextScanner = this.parseRoleTarget(params.scanner);
      if (nextScanner.kind === 'connection') {
        const conn = this.aiConnections.get(nextScanner.connectionId);
        if (!conn || !conn.enabled) {
          throw new BridgeRpcError(
            RPC_ERROR_CODE.INVALID_PARAMS,
            `Scanner connection '${nextScanner.connectionId}' is missing or disabled.`,
            { errorType: 'INVALID_PARAMS' }
          );
        }
      }
      scannerChanged =
        this.aiScannerTarget.connectionId !== nextScanner.connectionId;
      this.aiScannerTarget = nextScanner;
      this.preferences.aiScannerRole =
        nextScanner.kind === 'connection' ? nextScanner.connectionId : 'automatic';
    }

    if (params.writer !== undefined) {
      const nextWriter = this.parseRoleTarget(params.writer);
      if (nextWriter.kind === 'connection') {
        const conn = this.aiConnections.get(nextWriter.connectionId);
        if (!conn || !conn.enabled) {
          throw new BridgeRpcError(
            RPC_ERROR_CODE.INVALID_PARAMS,
            `Writer connection '${nextWriter.connectionId}' is missing or disabled.`,
            { errorType: 'INVALID_PARAMS' }
          );
        }
        if (!conn.supportsWriting) {
          throw new BridgeRpcError(
            RPC_ERROR_CODE.INVALID_PARAMS,
            `${conn.name} is scanner-only and cannot be assigned as Writer.`,
            { errorType: 'INVALID_PARAMS' }
          );
        }
      }
      this.aiWriterTarget = nextWriter;
      this.preferences.aiWriterRole =
        nextWriter.kind === 'connection' ? nextWriter.connectionId : 'automatic';
    }

    if (
      typeof params.draftWriter === 'string' &&
      ['claudeWhenAvailable', 'codexWhenAvailable', 'geminiWhenAvailable', 'onDeviceOnly'].includes(
        params.draftWriter
      )
    ) {
      this.preferences.draftWriter = params.draftWriter as DraftWriterChoice;
    }
    if (typeof params.smartAutoSort === 'boolean') {
      this.preferences.smartAutoSort = params.smartAutoSort;
    }
    if (typeof params.promoAutoFold === 'boolean') {
      this.preferences.promoAutoFold = params.promoAutoFold;
    }
    if (typeof params.includeCrossThreadContext === 'boolean') {
      this.preferences.includeCrossThreadContext = params.includeCrossThreadContext;
    }
    if (typeof params.sentMailVoiceMatching === 'boolean') {
      this.preferences.sentMailVoiceMatching = params.sentMailVoiceMatching;
    }
    if (typeof params.voiceSampleCount === 'number' && Number.isFinite(params.voiceSampleCount)) {
      this.preferences.voiceSampleCount = Math.max(
        0,
        Math.min(5, Math.round(params.voiceSampleCount))
      );
    }
    if (Array.isArray(params.customAutoSortLabels)) {
      this.preferences.customAutoSortLabels = params.customAutoSortLabels
        .map((s) => String(s).trim().slice(0, 64))
        .filter(Boolean)
        .slice(0, 32);
    }

    this.emitAIConfigChanged();
    this.emitStatusChanged();
    if (scannerChanged && params.rebriefIfScannerChanged === true) {
      this.emitMailUpdated('brief');
    } else if (
      params.smartAutoSort !== undefined ||
      params.promoAutoFold !== undefined
    ) {
      this.emitMailUpdated('settings');
    }

    return this.buildAIRoutingPayload();
  }

  private handleAIHealthGet(): AIHealthGetResult {
    const states: Record<string, AIProviderHealthState> = {};
    for (const [k, v] of this.aiHealthStates.entries()) {
      states[k] = { ...v };
    }
    return {
      states,
      activeAlert: this.aiActiveAlert ? { ...this.aiActiveAlert } : null,
      brokenCount: this.brokenAiCount(),
      engine: this.currentEngineStatus(),
    };
  }

  private handleAIHealthDismiss(params: Record<string, unknown>): AIHealthDismissResult {
    this.aiActiveAlert = null;
    if (typeof params.id === 'string' && params.id.trim()) {
      this.aiHealthStates.delete(params.id.trim());
    }
    this.emitAIHealthChanged();
    this.emitStatusChanged();
    return { dismissed: true, health: this.handleAIHealthGet() };
  }

  private handleAISubscriptionsDetect(): AISubscriptionsDetectResult {
    const selected = this.preferences.draftWriter;
    const subscriptions: AISubscriptionInfo[] = AI_SUBSCRIPTION_PRESETS.map((preset) => ({
      provider: preset.provider,
      displayName: preset.displayName,
      subscriptionLabel: preset.subscriptionLabel,
      modelTierSummary: preset.modelTierSummary,
      cliName: preset.cliName,
      status:
        preset.provider === 'gemini'
          ? this.geminiOAuthEmail
            ? 'connected'
            : 'signedOut'
          : this.scenario === 'signedOut' && preset.provider === 'claude'
            ? 'signedOut'
            : 'connected',
      detail:
        preset.provider === 'gemini' && this.geminiOAuthEmail
          ? `Signed in as ${this.geminiOAuthEmail}`
          : 'Ready in demo mode',
      authMode: preset.supportsGoogleOAuth ? 'googleOAuth' : 'cli',
      executablePath: preset.supportsGoogleOAuth ? null : `${preset.cliName}.exe`,
      signInCommand: preset.signInCommand,
      installCommand: preset.installCommand,
      selected:
        (preset.provider === 'claude' && selected === 'claudeWhenAvailable') ||
        (preset.provider === 'codex' && selected === 'codexWhenAvailable') ||
        (preset.provider === 'gemini' && selected === 'geminiWhenAvailable'),
    }));

    return {
      subscriptions,
      selectedDraftWriter: selected,
      onDevice: {
        available: true,
        selected: selected === 'onDeviceOnly',
      },
    };
  }

  private handleAISubscriptionsLogin(params: Record<string, unknown>): AISubscriptionLoginResult {
    const provider = String(params.provider ?? '').trim() as AISubscriptionProvider;
    const preset = AI_SUBSCRIPTION_PRESETS.find((p) => p.provider === provider);
    if (!preset) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        `Unknown subscription provider '${provider}'.`,
        { errorType: 'INVALID_PARAMS' }
      );
    }

    if (params.selectAsWriter !== false) {
      const mapping: Record<AISubscriptionProvider, DraftWriterChoice> = {
        claude: 'claudeWhenAvailable',
        codex: 'codexWhenAvailable',
        gemini: 'geminiWhenAvailable',
      };
      this.preferences.draftWriter = mapping[provider];
      this.emitAIConfigChanged();
    }

    if (provider === 'gemini') {
      const oauth = this.handleAIConnectionsStartGoogleGeminiOAuth({
        loginHint: params.loginHint,
        enableConnection: params.enableConnection,
      });
      return {
        started: true,
        provider: 'gemini',
        mode: 'googleOAuth',
        oauth,
        command: preset.signInCommand,
        installCommand: preset.installCommand,
        installed: true,
      };
    }

    const argv = provider === 'claude' ? ['auth', 'login'] : ['login'];
    return {
      started: true,
      provider,
      mode: 'cliCommand',
      status: 'connected',
      command: preset.signInCommand,
      installCommand: preset.installCommand,
      installed: true,
      executablePath: `${preset.cliName}.exe`,
      argv,
      scriptPath: null,
    };
  }

  private handleAccountsOutlookDeviceStart(
    params: Record<string, unknown>
  ): OutlookDeviceStartResult {
    this.idCounter += 1;
    const sessionId = `odc-demo-${this.idCounter}`;
    const expiresAt = new Date(Date.now() + 15 * 60_000).toISOString();
    this.outlookSessions.set(sessionId, {
      id: sessionId,
      label: String(params.label ?? 'Outlook'),
      colorIndex: typeof params.colorIndex === 'number' ? params.colorIndex : 1,
      polls: 0,
      cancelled: false,
      expiresAt: Date.now() + 15 * 60_000,
    });
    return {
      sessionId,
      userCode: 'WOOZ-DEMO',
      verificationUrl: 'https://microsoft.com/devicelogin',
      message: 'In demo mode, polling twice completes sign-in automatically.',
      expiresAt,
      intervalSeconds: 2,
    };
  }

  private handleAccountsOutlookDevicePoll(
    params: Record<string, unknown>
  ): OutlookDevicePollResult {
    const sessionId = String(params.sessionId ?? '');
    const session = this.outlookSessions.get(sessionId);
    if (!session) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, 'Unknown Outlook sign-in session.', {
        errorType: 'NOT_FOUND',
      });
    }
    if (params.cancel === true) {
      session.cancelled = true;
      this.outlookSessions.delete(sessionId);
      return { status: 'cancelled', intervalSeconds: 2, account: null, error: null };
    }
    if (Date.now() > session.expiresAt) {
      this.outlookSessions.delete(sessionId);
      return { status: 'expired', intervalSeconds: 2, account: null, error: 'Device code expired.' };
    }
    session.polls += 1;
    if (session.polls < 2) {
      return { status: 'pending', intervalSeconds: 2, account: null, error: null };
    }
    this.outlookSessions.delete(sessionId);
    const email = `outlook.${this.idCounter}@outlook.example`;
    const account: MailAccount = {
      id: email,
      email,
      kind: 'outlook',
      label: session.label,
      colorIndex: session.colorIndex,
    };
    this.accounts.push(account);
    this.emitMailUpdated('accounts');
    return { status: 'completed', intervalSeconds: 2, account, error: null };
  }

  private resolveAndValidateImapParams(params: Record<string, unknown>): {
    email: string;
    imap: ImapEndpoint;
    smtp: ImapEndpoint;
    needsConfirm: boolean;
  } {
    const email = String(params.email ?? '').trim().toLowerCase();
    const password = String(params.password ?? '');
    if (!email.includes('@') || !password) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Email and app password are required.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const domain = email.split('@')[1] ?? '';
    if (OAUTH_ONLY_DOMAINS.has(domain)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.OAUTH_REQUIRED,
        `${domain} requires OAuth sign-in rather than IMAP app passwords.`,
        { errorType: 'OAUTH_REQUIRED' }
      );
    }

    const known = KNOWN_IMAP_PROVIDERS[domain];
    const suppliedImap = params.imap as Partial<ImapEndpoint> | undefined;
    const suppliedSmtp = params.smtp as Partial<ImapEndpoint> | undefined;

    const imap: ImapEndpoint = {
      host: suppliedImap?.host ?? known?.imapHost ?? `imap.${domain}`,
      port: Number(suppliedImap?.port ?? known?.imapPort ?? 993),
      security: (suppliedImap?.security ?? 'tls') as ImapEndpoint['security'],
      username: suppliedImap?.username ?? email,
    };
    const smtp: ImapEndpoint = {
      host: suppliedSmtp?.host ?? known?.smtpHost ?? `smtp.${domain}`,
      port: Number(suppliedSmtp?.port ?? known?.smtpPort ?? 465),
      security: (suppliedSmtp?.security ?? 'tls') as ImapEndpoint['security'],
      username: suppliedSmtp?.username ?? email,
    };

    // SECURITY.md: TLS/STARTTLS only, never plaintext!
    if (
      (imap.security !== 'tls' && imap.security !== 'starttls') ||
      (smtp.security !== 'tls' && smtp.security !== 'starttls')
    ) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Plaintext IMAP/SMTP is refused. TLS 1.2+ or STARTTLS is required.',
        { errorType: 'SAFETY_VIOLATION' }
      );
    }

    const needsConfirm = !known && (!suppliedImap?.host || !suppliedSmtp?.host);
    if (needsConfirm && params.confirmGuessedServers !== true) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.GUESSED_SERVERS_UNCONFIRMED,
        `Confirm guessed server hostnames (${imap.host} / ${smtp.host}) before sending credentials.`,
        {
          errorType: 'GUESSED_SERVERS_UNCONFIRMED',
          resolvedImap: imap,
          resolvedSmtp: smtp,
        }
      );
    }

    return { email, imap, smtp, needsConfirm };
  }

  private handleAccountsTestImap(params: Record<string, unknown>): ImapTestResult {
    const resolved = this.resolveAndValidateImapParams(params);
    return {
      ok: true,
      resolvedImap: resolved.imap,
      resolvedSmtp: resolved.smtp,
      needsConfirm: resolved.needsConfirm,
      imapOk: true,
      smtpOk: true,
      archiveFolder: 'Archive',
      message: 'Connected to IMAP and SMTP over TLS 1.2+ (demo).',
    };
  }

  private handleAccountsAddImap(params: Record<string, unknown>): {
    added: true;
    account: MailAccount;
  } {
    const resolved = this.resolveAndValidateImapParams(params);
    // SECURITY.md: password is NEVER persisted in state or JSON!
    const existing = this.accountById(resolved.email);
    const account: MailAccount = existing ?? {
      id: resolved.email,
      email: resolved.email,
      kind: 'imap',
      label: String(params.label ?? resolved.email.split('@')[1] ?? 'IMAP'),
      colorIndex: typeof params.colorIndex === 'number' ? params.colorIndex : this.accounts.length % 8,
    };
    if (!existing) this.accounts.push(account);
    this.imapConfigs.set(account.id, { imap: resolved.imap, smtp: resolved.smtp });
    this.hiddenAccounts.delete(account.id);
    this.emitMailUpdated('accounts');
    return { added: true, account: { ...account } };
  }

  private handleAccountsRemove(params: Record<string, unknown>): {
    removed: true;
    accountId: string;
    kind: MailAccount['kind'];
    manualRevokeCommand: string | null;
  } {
    const id = String(params.accountId ?? '').toLowerCase();
    const idx = this.accounts.findIndex((a) => a.id === id);
    if (idx === -1) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Account '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const account = this.accounts[idx];
    if (account.kind === 'gmail') {
      this.hiddenAccounts.add(account.id);
    } else {
      this.accounts.splice(idx, 1);
      this.imapConfigs.delete(account.id);
      this.userLabels = this.userLabels.filter((l) => l.accountId !== account.id);
    }
    this.emitMailUpdated('accounts');
    return {
      removed: true,
      accountId: account.id,
      kind: account.kind,
      manualRevokeCommand:
        account.kind === 'gmail' ? `gog auth remove '${account.email}'` : null,
    };
  }

  // MARK: - Calendar Handlers

  private buildCalendarSnapshot(
    from?: string | null,
    to?: string | null,
    includeHidden = false
  ): CalendarSnapshot {
    const hiddenSet = new Set(this.uiSettings.calendarHidden);
    const fromMs = from ? Date.parse(from) : Date.parse(this.calendarLoadedFrom);
    const toMs = to ? Date.parse(to) : Date.parse(this.calendarLoadedTo);
    const filtered = this.events
      .filter((ev) => {
        if (!includeHidden && hiddenSet.has(ev.calendarId)) return false;
        const s = Date.parse(ev.start);
        const e = Date.parse(ev.end);
        return s < toMs && e > fromMs;
      })
      .sort((a, b) => Date.parse(a.start) - Date.parse(b.start));

    return {
      seq: this.nextSeq(),
      available: true,
      syncing: false,
      error: null,
      loadedFrom: this.calendarLoadedFrom,
      loadedTo: this.calendarLoadedTo,
      calendars: deepClone(this.calendars),
      hiddenCalendarIds: [...this.uiSettings.calendarHidden],
      events: deepClone(filtered),
    };
  }

  private emitCalendarUpdated(reason: BridgeEventMap['calendar.updated']['reason']): void {
    const snapshot = this.buildCalendarSnapshot(null, null, false);
    this.emit('calendar.updated', {
      seq: snapshot.seq,
      timestamp: new Date().toISOString(),
      reason,
      snapshot,
    });
  }

  private handleCalendarSnapshot(params: Record<string, unknown>): CalendarSnapshot {
    return this.buildCalendarSnapshot(
      typeof params.from === 'string' ? params.from : null,
      typeof params.to === 'string' ? params.to : null,
      Boolean(params.includeHidden)
    );
  }

  private handleCalendarRefresh(params: Record<string, unknown>): {
    refreshed: true;
    loadedFrom: string;
    loadedTo: string;
    eventCount: number;
    error: null;
  } {
    if (typeof params.from === 'string') this.calendarLoadedFrom = params.from;
    if (typeof params.to === 'string') this.calendarLoadedTo = params.to;
    this.emitCalendarUpdated('refresh');
    return {
      refreshed: true,
      loadedFrom: this.calendarLoadedFrom,
      loadedTo: this.calendarLoadedTo,
      eventCount: this.events.length,
      error: null,
    };
  }

  private handleCalendarCreateEvent(params: Record<string, unknown>): { event: CalendarEvent } {
    const calendarId = String(params.calendarId ?? this.calendars[0]?.id ?? '');
    const accountEmail =
      typeof params.accountEmail === 'string' && params.accountEmail.trim()
        ? params.accountEmail.trim().toLowerCase()
        : null;
    const draft = params.draft as EventDraft | undefined;
    const cal =
      (accountEmail
        ? this.calendars.find(
            (c) => c.id === calendarId && c.accountEmail.toLowerCase() === accountEmail
          )
        : undefined) ?? this.calendars.find((c) => c.id === calendarId);
    if (!cal) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Calendar '${calendarId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (!cal.canEdit) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.CANNOT_EDIT_GUEST_EVENT,
        `Calendar '${cal.title}' is read-only.`,
        { errorType: 'CANNOT_EDIT_GUEST_EVENT' }
      );
    }
    if (!draft || !draft.title.trim() || Date.parse(draft.end) <= Date.parse(draft.start)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Valid event title and start < end are required.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const alertMinutes = draft.isAllDay
      ? null
      : draft.reminder === null || draft.reminder === undefined
        ? null
        : draft.reminder === 'day'
          ? 1440
          : draft.reminder === 'hour'
            ? 60
            : draft.reminder === 'thirtyMinutes'
              ? 30
              : 10;
    this.idCounter += 1;
    const eventId = `cal-${this.idCounter}`;
    const event: CalendarEvent = {
      id: `${cal.id}/${eventId}`,
      eventId,
      calendarId: cal.id,
      accountEmail: cal.accountEmail,
      title: draft.title.trim(),
      start: draft.start,
      end: draft.end,
      isAllDay: Boolean(draft.isAllDay),
      location: draft.location?.trim() || null,
      notes: draft.notes?.trim() || null,
      webUrl: null,
      isRecurring: draft.repeatRule !== null && draft.repeatRule !== undefined,
      originalStart: null,
      isFree: Boolean(draft.showAsFree),
      guestCount: 0,
      myResponse: null,
      meetingUrl: draft.withMeet ? `https://meet.google.com/demo-${eventId}` : null,
      alertMinutes,
      iCalUid: `${eventId}@woozy.example`,
      recurringEventId: draft.repeatRule ? `series-${eventId}` : null,
      canChange: true,
    };
    this.events.push(event);
    this.events.sort((a, b) => Date.parse(a.start) - Date.parse(b.start));
    this.emitCalendarUpdated('mutation');
    return { event: deepClone(event) };
  }

  private handleCalendarUpdateEvent(params: Record<string, unknown>): { event: CalendarEvent } {
    const eventId = String(params.eventId ?? '');
    const draft = params.draft as EventDraft | undefined;
    const scope = (params.scope as SeriesScope | undefined) ?? 'single';
    const existing = this.events.find((e) => e.id === eventId);
    if (!existing) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Event '${eventId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (!existing.canChange || existing.guestCount > 0) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.CANNOT_EDIT_GUEST_EVENT,
        'Events with guests or on read-only calendars cannot be edited from Woozy Mail.',
        { errorType: 'CANNOT_EDIT_GUEST_EVENT' }
      );
    }
    if (!draft || !draft.title.trim() || Date.parse(draft.end) <= Date.parse(draft.start)) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Valid draft required.', {
        errorType: 'INVALID_PARAMS',
      });
    }

    const startShift = Date.parse(draft.start) - Date.parse(existing.start);
    const duration = Date.parse(draft.end) - Date.parse(draft.start);

    const targets =
      scope !== 'single' && existing.recurringEventId
        ? this.events.filter((e) => {
            if (e.recurringEventId !== existing.recurringEventId) return false;
            return scope === 'all' || Date.parse(e.start) >= Date.parse(existing.start);
          })
        : [existing];

    for (const item of targets) {
      item.title = draft.title.trim();
      const nextStart = Date.parse(item.start) + startShift;
      item.start = new Date(nextStart).toISOString();
      item.end = new Date(nextStart + duration).toISOString();
      item.isAllDay = Boolean(draft.isAllDay);
      item.location = draft.location?.trim() || null;
      item.notes = draft.notes?.trim() || null;
      item.isFree = Boolean(draft.showAsFree);
      item.alertMinutes = draft.isAllDay
        ? null
        : draft.reminder === null || draft.reminder === undefined
          ? null
          : draft.reminder === 'day'
            ? 1440
            : draft.reminder === 'hour'
              ? 60
              : draft.reminder === 'thirtyMinutes'
                ? 30
                : 10;
      if (draft.withMeet && !item.meetingUrl) {
        item.meetingUrl = `https://meet.google.com/demo-${item.eventId}`;
      } else if (!draft.withMeet) {
        item.meetingUrl = null;
      }
      if (draft.repeatRule) {
        item.isRecurring = true;
        item.recurringEventId = item.recurringEventId ?? `series-${item.eventId}`;
      }
    }
    this.events.sort((a, b) => Date.parse(a.start) - Date.parse(b.start));
    this.emitCalendarUpdated('mutation');
    return { event: deepClone(existing) };
  }

  private handleCalendarDeleteEvent(params: Record<string, unknown>): {
    deleted: true;
    eventId: string;
  } {
    const eventId = String(params.eventId ?? '');
    const scope = (params.scope as SeriesScope | undefined) ?? 'single';
    const existing = this.events.find((e) => e.id === eventId);
    if (!existing) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Event '${eventId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (!existing.canChange || existing.guestCount > 0) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.CANNOT_EDIT_GUEST_EVENT,
        'Events with guests or on read-only calendars cannot be deleted from Woozy Mail.',
        { errorType: 'CANNOT_EDIT_GUEST_EVENT' }
      );
    }
    if (scope !== 'single' && existing.recurringEventId) {
      const seriesId = existing.recurringEventId;
      const startMs = Date.parse(existing.start);
      this.events = this.events.filter((e) => {
        if (e.recurringEventId !== seriesId) return true;
        if (scope === 'all') return false;
        return Date.parse(e.start) < startMs;
      });
    } else {
      this.events = this.events.filter((e) => e.id !== eventId);
    }
    this.emitCalendarUpdated('mutation');
    return { deleted: true, eventId };
  }

  private handleCalendarFreeTimes(params: Record<string, unknown>): FreeTimesResult {
    const hiddenSet = new Set(this.uiSettings.calendarHidden);
    const visibleEvents = this.events.filter((e) => !hiddenSet.has(e.calendarId));
    return computeFreeTimes(visibleEvents, {
      range: (params.range as FreeTimesRange | undefined) ?? 'nextThreeWorkdays',
      minimumMinutes: typeof params.minimumMinutes === 'number' ? params.minimumMinutes : 30,
      workStartHour: typeof params.startHour === 'number' ? params.startHour : 9,
      workEndHour: typeof params.endHour === 'number' ? params.endHour : 17,
      weekStart: this.preferences.weekStart,
      includeWeekends: this.preferences.showsWeekends,
      secondTimeZone: this.preferences.secondTimeZone,
      clock: this.preferences.clock,
    });
  }

  private handleCalendarRespondInvite(params: Record<string, unknown>): {
    ok: true;
    answer: InviteAnswer;
    event: CalendarEvent | null;
  } {
    const answer = params.answer as InviteAnswer;
    if (!['accepted', 'tentative', 'declined'].includes(answer)) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Invalid invite answer.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    let updatedEvent: CalendarEvent | null = null;
    if (typeof params.eventId === 'string' && params.eventId) {
      const ev = this.events.find((e) => e.id === params.eventId);
      if (ev) {
        ev.myResponse = answer;
        updatedEvent = deepClone(ev);
      }
    }
    if (typeof params.threadKey === 'string' && params.threadKey) {
      const invite = this.invitesByThread.get(params.threadKey);
      if (invite) invite.myAnswer = answer;
      this.emitMailUpdated('mutation');
    }
    this.emitCalendarUpdated('invite');
    return { ok: true, answer, event: updatedEvent };
  }

  private handleCalendarSetsSave(params: Record<string, unknown>): {
    saved: true;
    set: CalendarSet;
  } {
    const name = String(params.name ?? '').trim();
    const shownIds = Array.isArray(params.shownIds)
      ? Array.from(new Set(params.shownIds.map((s) => String(s).trim()).filter(Boolean)))
      : [];
    if (!name || shownIds.length === 0) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.INVALID_PARAMS,
        'Calendar set requires a name and at least one shown calendar ID.',
        { errorType: 'INVALID_PARAMS' }
      );
    }
    const reqId = typeof params.id === 'string' && params.id.trim() ? params.id.trim() : null;
    const existingIdx = this.calendarSets.findIndex(
      (s) => (reqId && s.id === reqId) || s.name.toLowerCase() === name.toLowerCase()
    );
    const set: CalendarSet = {
      id: existingIdx >= 0 ? this.calendarSets[existingIdx].id : reqId ?? `calset-${++this.idCounter}`,
      name,
      shownIds,
    };
    if (existingIdx >= 0) {
      this.calendarSets[existingIdx] = set;
    } else {
      this.calendarSets.push(set);
    }
    return { saved: true, set: deepClone(set) };
  }

  private handleCalendarSetsDelete(params: Record<string, unknown>): {
    deleted: true;
    id: string;
  } {
    const id = String(params.id ?? '').trim();
    const idx = this.calendarSets.findIndex((s) => s.id === id);
    if (idx === -1) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Calendar set '${id}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    this.calendarSets.splice(idx, 1);
    return { deleted: true, id };
  }

  // MARK: - Tasks & Projects Helpers & Handlers

  private toProjectSummary(proj: InternalProjectRecord): Project {
    const steps = Array.from(this.tasks.values()).filter(
      (t) => !t.archived && !t.isIdea && t.projectId === proj.id && t.status !== 'skipped'
    );
    const doneCount = steps.filter((s) => s.status === 'done').length;
    const openSteps = steps.filter((s) => s.status === 'todo' || s.status === 'in_progress');
    const doing = openSteps.find((s) => s.status === 'in_progress');
    const canStartCount = openSteps.filter((s) => {
      if (s.status !== 'todo') return false;
      return s.after.every((depId) => {
        const dep = this.tasks.get(depId);
        return !dep || dep.status === 'done' || dep.status === 'skipped';
      });
    }).length;

    return {
      id: proj.id,
      name: proj.name,
      icon: proj.icon,
      color: proj.color,
      status: proj.status,
      ...(proj.goal !== undefined ? { goal: proj.goal } : {}),
      openCount: openSteps.length,
      doneCount,
      nowTitle: doing?.title ?? null,
      canStartCount,
    };
  }

  private toProjectStep(rec: InternalTaskRecord): ProjectStep {
    return {
      id: rec.id,
      title: rec.title,
      status: rec.status,
      priority: rec.priority,
      dueDate: rec.dueDate,
      dueTime: rec.dueTime,
      sortOrder: rec.sortOrder,
      after: [...rec.after],
      isIdea: rec.isIdea,
      projectId: rec.projectId,
    };
  }

  private toTodoTask(rec: InternalTaskRecord): TodoTask {
    const project = rec.projectId !== null ? this.projects.get(rec.projectId)?.name ?? null : null;
    return {
      id: rec.id,
      title: rec.title,
      status: rec.status,
      priority: rec.priority,
      dueDate: rec.dueDate,
      dueTime: rec.dueTime,
      minutesLate: null,
      project,
      projectId: rec.projectId,
      inProgress: rec.status === 'in_progress',
      section: rec.section,
      estimatedMinutes: rec.estimatedMinutes,
      recurring: rec.recurring,
      description: rec.description,
      originSender: rec.originSender,
      originUrl: rec.originUrl,
      stickyNote: rec.stickyNote,
      untouchedDays: rec.untouchedDays ?? null,
    };
  }

  private buildProjectDetail(projectId: number): ProjectDetail | null {
    const proj = this.projects.get(projectId);
    if (!proj) return null;
    const steps = Array.from(this.tasks.values())
      .filter((t) => !t.archived && t.projectId === projectId)
      .sort((a, b) => (a.sortOrder !== b.sortOrder ? a.sortOrder - b.sortOrder : a.id - b.id));
    const insideIds = new Set(steps.map((s) => s.id));
    const extIds = new Set<number>();
    for (const s of steps) {
      for (const dep of s.after) {
        if (!insideIds.has(dep) && this.tasks.has(dep)) extIds.add(dep);
      }
    }
    const external: ExternalStep[] = Array.from(extIds)
      .sort((a, b) => a - b)
      .map((id) => {
        const t = this.tasks.get(id)!;
        return {
          id: t.id,
          title: t.title,
          status: t.status,
          projectName: t.projectId !== null ? this.projects.get(t.projectId)?.name ?? null : null,
        };
      });

    return {
      project: this.toProjectSummary(proj),
      steps: steps.map((s) => this.toProjectStep(s)),
      external,
    };
  }

  private buildTasksSnapshot(includeDone: boolean, projectId: number | null): TasksSnapshot {
    const todayIso = formatIsoDate(new Date());
    const allRecs = Array.from(this.tasks.values()).filter((t) => !t.archived && !t.isIdea);
    const today = allRecs
      .filter(
        (t) =>
          t.status !== 'done' &&
          t.status !== 'skipped' &&
          (t.section === 'today' ||
            t.status === 'in_progress' ||
            (t.dueDate !== null && t.dueDate <= todayIso))
      )
      .map((t) => this.toTodoTask(t));

    const all = allRecs
      .filter((t) => {
        if (!includeDone && (t.status === 'done' || t.status === 'skipped')) return false;
        if (projectId !== null && t.projectId !== projectId) return false;
        return true;
      })
      .map((t) => this.toTodoTask(t));

    // The same rule as TaskPile.swift: not started, no date, not pinned or held up by another step, and left alone a week.
    const isOpen = (id: number): boolean => {
      const other = this.tasks.get(id);
      return other !== undefined && !other.archived && (other.status === 'todo' || other.status === 'in_progress');
    };
    const pile = allRecs
      .filter(
        (t) =>
          t.status === 'todo' &&
          t.dueDate === null &&
          t.recurring === null &&
          t.section !== 'today' &&
          t.section !== 'someday' &&
          (t.untouchedDays ?? 0) >= 7 &&
          !t.after.some(isOpen)
      )
      .sort((a, b) => (b.untouchedDays ?? 0) - (a.untouchedDays ?? 0) || a.id - b.id)
      .map((t) => this.toTodoTask(t));

    const projects = Array.from(this.projects.values())
      .filter((p) => p.status !== 'archived')
      .map((p) => this.toProjectSummary(p));

    return {
      seq: this.nextSeq(),
      backend: 'demo',
      available: true,
      today,
      all,
      pile,
      projects,
      lastUndoChangeId: this.lastUndoChangeId,
      error: null,
    };
  }

  private buildProjectsSnapshot(includeArchived: boolean): ProjectsSnapshot {
    const projectList = Array.from(this.projects.values())
      .filter((p) => includeArchived || p.status !== 'archived')
      .map((p) => this.toProjectSummary(p));

    const details: Record<string, ProjectDetail> = {};
    for (const p of projectList) {
      const detail = this.buildProjectDetail(p.id);
      if (detail) details[String(p.id)] = detail;
    }

    const loose = Array.from(this.tasks.values())
      .filter((t) => !t.archived && t.projectId === null && t.status !== 'skipped')
      .sort((a, b) => (a.sortOrder !== b.sortOrder ? a.sortOrder - b.sortOrder : a.id - b.id))
      .map((t) => this.toProjectStep(t));

    const labels: Record<string, string> = {};
    for (const [k, v] of this.stepLabels.entries()) labels[String(k)] = v;

    const directions: Record<string, FlowAxis> = {};
    for (const [k, v] of this.treeDirections.entries()) directions[String(k)] = v;

    return {
      seq: this.nextSeq(),
      status: 'ready',
      error: null,
      projects: projectList,
      details,
      loose,
      labels,
      directions,
      defaultDirection:
        this.preferences.treeDirection === 'vertical' ? 'vertical' : 'horizontal',
      canPlan: false,
    };
  }

  private emitTasksUpdated(
    reason: BridgeEventMap['tasks.updated']['reason'],
    broadcast = true
  ): void {
    // Include completed tasks so AppContext.allTasks never loses done tasks on push refresh (Issue #6).
    const tasks = this.buildTasksSnapshot(true, null);
    const projects = this.buildProjectsSnapshot(false);
    this.emit('tasks.updated', {
      seq: Math.max(tasks.seq, projects.seq),
      timestamp: new Date().toISOString(),
      reason,
      tasks,
      projects,
    });
    if (broadcast) {
      this.broadcastSync({
        originId: this.originId,
        domain: 'tasks',
        reason,
        tasks: Array.from(this.tasks.entries()),
        projects: Array.from(this.projects.entries()),
        stepLabels: Array.from(this.stepLabels.entries()),
        treeDirections: Array.from(this.treeDirections.entries()),
        idCounter: this.idCounter,
      });
    }
  }

  private recordUndo(
    taskId: number,
    before: InternalTaskRecord | null,
    after: InternalTaskRecord | null
  ): string {
    this.changeCounter += 1;
    const changeId = `chg-demo-${this.changeCounter}`;
    this.undoLog.set(changeId, {
      changeId,
      taskId,
      before: before ? deepClone(before) : null,
      afterSnapshot: after ? deepClone(after) : null,
    });
    this.lastUndoChangeId = changeId;
    return changeId;
  }

  private handleTasksSnapshot(params: Record<string, unknown>): TasksSnapshot {
    return this.buildTasksSnapshot(
      Boolean(params.includeDone),
      typeof params.projectId === 'number' ? params.projectId : null
    );
  }

  private handleTasksAdd(params: Record<string, unknown>): { task: TodoTask; changeId: string } {
    const title = String(params.title ?? '').trim();
    if (!title) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Task title cannot be empty.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    let projectId = typeof params.projectId === 'number' ? params.projectId : null;
    if (projectId === null && typeof params.projectName === 'string' && params.projectName.trim()) {
      const needle = params.projectName.trim().toLowerCase();
      const found = Array.from(this.projects.values()).find(
        (p) => p.name.toLowerCase() === needle
      );
      if (found) projectId = found.id;
    }

    this.idCounter += 1;
    const rec: InternalTaskRecord = {
      id: this.idCounter,
      title,
      status: 'todo',
      priority: (params.priority as TaskPriority | undefined) ?? 'medium',
      dueDate: typeof params.dueDate === 'string' ? params.dueDate : null,
      dueTime: typeof params.dueTime === 'string' ? params.dueTime : null,
      sortOrder: this.tasks.size,
      isIdea: Boolean(params.isIdea),
      projectId,
      after: [],
      section: typeof params.section === 'string' ? params.section : 'today',
      estimatedMinutes:
        typeof params.estimatedMinutes === 'number' ? params.estimatedMinutes : null,
      recurring: typeof params.recurring === 'string' ? params.recurring : null,
      description: typeof params.description === 'string' ? params.description : null,
      originSender: null,
      originUrl: null,
      stickyNote: null,
      archived: false,
    };
    this.tasks.set(rec.id, rec);
    const changeId = this.recordUndo(rec.id, null, rec);
    this.emitTasksUpdated('mutation');
    return { task: this.toTodoTask(rec), changeId };
  }

  private handleTasksComplete(params: Record<string, unknown>): {
    ok: true;
    taskId: number;
    changeId: string;
    nextRecurringTaskId: number | null;
  } {
    const taskId = Number(params.taskId);
    const rec = this.tasks.get(taskId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Task #${taskId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const before = deepClone(rec);
    rec.status = 'done';
    const changeId = this.recordUndo(taskId, before, rec);
    this.emitTasksUpdated('mutation');
    return { ok: true, taskId, changeId, nextRecurringTaskId: null };
  }

  private handleTasksUncomplete(params: Record<string, unknown>): {
    ok: true;
    taskId: number;
    task: TodoTask;
  } {
    const taskId = Number(params.taskId);
    const rec = this.tasks.get(taskId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Task #${taskId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const before = deepClone(rec);
    rec.status = 'todo';
    this.recordUndo(taskId, before, rec);
    this.emitTasksUpdated('mutation');
    return { ok: true, taskId, task: this.toTodoTask(rec) };
  }

  private handleTasksUpdate(params: Record<string, unknown>): { ok: true; task: TodoTask; changeId: string } {
    const taskId = Number(params.taskId);
    const rec = this.tasks.get(taskId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Task #${taskId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const before = deepClone(rec);
    if (typeof params.title === 'string' && params.title.trim()) rec.title = params.title.trim();
    if (typeof params.status === 'string' && ['todo', 'in_progress', 'done'].includes(params.status)) {
      rec.status = params.status as StepStatus;
    }
    if (typeof params.priority === 'string') rec.priority = params.priority as TaskPriority;
    if (params.dueDate !== undefined) rec.dueDate = typeof params.dueDate === 'string' ? params.dueDate : null;
    if (params.dueTime !== undefined) rec.dueTime = typeof params.dueTime === 'string' ? params.dueTime : null;
    if (params.projectId !== undefined) rec.projectId = typeof params.projectId === 'number' ? params.projectId : null;
    if (params.section !== undefined) rec.section = typeof params.section === 'string' ? params.section : null;
    if (params.description !== undefined) rec.description = typeof params.description === 'string' ? params.description : null;
    if (params.recurring !== undefined) rec.recurring = typeof params.recurring === 'string' ? params.recurring : null;
    if (typeof params.isIdea === 'boolean') rec.isIdea = params.isIdea;
    rec.untouchedDays = null;
    const changeId = this.recordUndo(taskId, before, rec);
    this.emitTasksUpdated('mutation');
    return { ok: true, task: this.toTodoTask(rec), changeId };
  }

  private handleTasksDelete(params: Record<string, unknown>): {
    deleted: true;
    archived: true;
    mode: 'softArchived';
    taskId: number;
    changeId: string;
  } {
    if (params.confirmSoftArchive !== true) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Hard delete is forbidden; pass confirmSoftArchive: true for reversible soft-archive.',
        { errorType: 'SAFETY_VIOLATION' }
      );
    }
    const taskId = Number(params.taskId);
    const rec = this.tasks.get(taskId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Task #${taskId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const before = deepClone(rec);
    rec.archived = true;
    const changeId = this.recordUndo(taskId, before, rec);
    this.emitTasksUpdated('mutation');
    return { deleted: true, archived: true, mode: 'softArchived', taskId, changeId };
  }

  private handleTasksUndo(params: Record<string, unknown>): { undone: true; changeId: string } {
    const changeId = String(params.changeId ?? '');
    const entry = this.undoLog.get(changeId);
    if (!entry) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Undo change '${changeId}' not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const current = this.tasks.get(entry.taskId) ?? null;
    if (JSON.stringify(current) !== JSON.stringify(entry.afterSnapshot)) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.UNDO_CONFLICT,
        'Task was modified after this change and cannot be undone automatically.',
        { errorType: 'UNDO_CONFLICT' }
      );
    }
    if (entry.before === null) {
      this.tasks.delete(entry.taskId);
    } else {
      this.tasks.set(entry.taskId, deepClone(entry.before));
    }
    this.undoLog.delete(changeId);
    if (this.lastUndoChangeId === changeId) this.lastUndoChangeId = null;
    this.emitTasksUpdated('mutation');
    return { undone: true, changeId };
  }

  private handleTasksParseQuickAdd(params: Record<string, unknown>): {
    title: string;
    dueDate: string | null;
    dueTime: string | null;
    recurring: string | null;
    repeatWords: string | null;
    dueLabel: string | null;
  } {
    const text = String(params.text ?? '');
    const now = typeof params.now === 'string' ? new Date(params.now) : new Date();
    const parsed = parseTaskQuickAdd(text, Number.isFinite(now.getTime()) ? now : new Date());
    return {
      title: parsed.title,
      dueDate: parsed.dueDate,
      dueTime: parsed.dueTime,
      recurring: parsed.recurring,
      repeatWords: parsed.repeatWords,
      dueLabel: parsed.dueLabel,
    };
  }

  private handleTasksStickyGet(params: Record<string, unknown>): StickyNote {
    if (typeof params.taskId === 'number') {
      const rec = this.tasks.get(params.taskId);
      if (!rec) {
        throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Task #${params.taskId} not found.`, {
          errorType: 'NOT_FOUND',
        });
      }
      const content = rec.stickyNote ?? '';
      return {
        scope: 'task',
        date: null,
        taskId: rec.id,
        content,
        base: content,
        updatedAt: new Date().toISOString(),
      };
    }
    const day =
      typeof params.date === 'string' && params.date
        ? params.date
        : formatIsoDate(new Date());
    const stored = this.dailyStickies.get(day) ?? {
      content: '',
      updatedAt: new Date().toISOString(),
    };
    return {
      scope: 'daily',
      date: day,
      taskId: null,
      content: stored.content,
      base: stored.content,
      updatedAt: stored.updatedAt,
    };
  }

  private handleTasksStickySave(params: Record<string, unknown>): {
    saved: true;
    mergedContent: string;
    hadConcurrentMerge: boolean;
  } {
    const base = String(params.base ?? '');
    const content = String(params.content ?? '');
    const nowIso = new Date().toISOString();
    if (typeof params.taskId === 'number') {
      const rec = this.tasks.get(params.taskId);
      if (!rec) {
        throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Task #${params.taskId} not found.`, {
          errorType: 'NOT_FOUND',
        });
      }
      const { merged, hadConcurrentMerge } = mergeStickyContent(base, rec.stickyNote ?? '', content);
      rec.stickyNote = merged;
      this.emitTasksUpdated('mutation');
      this.emit('tasks.stickyUpdated', {
        seq: this.nextSeq(),
        timestamp: nowIso,
        scope: 'task',
        date: null,
        taskId: rec.id,
        content: merged,
      });
      this.broadcastSync({
        originId: this.originId,
        domain: 'sticky',
        scope: 'task',
        date: null,
        taskId: rec.id,
        content: merged,
        updatedAt: nowIso,
      });
      return { saved: true, mergedContent: merged, hadConcurrentMerge };
    }
    const day =
      typeof params.date === 'string' && params.date
        ? params.date
        : formatIsoDate(new Date());
    const existing = this.dailyStickies.get(day)?.content ?? '';
    const { merged, hadConcurrentMerge } = mergeStickyContent(base, existing, content);
    this.dailyStickies.set(day, { content: merged, updatedAt: nowIso });
    this.emit('tasks.stickyUpdated', {
      seq: this.nextSeq(),
      timestamp: nowIso,
      scope: 'daily',
      date: day,
      taskId: null,
      content: merged,
    });
    this.broadcastSync({
      originId: this.originId,
      domain: 'sticky',
      scope: 'daily',
      date: day,
      taskId: null,
      content: merged,
      updatedAt: nowIso,
    });
    return { saved: true, mergedContent: merged, hadConcurrentMerge };
  }

  private handleProjectsSnapshot(params: Record<string, unknown>): ProjectsSnapshot {
    return this.buildProjectsSnapshot(Boolean(params.includeArchived));
  }

  private handleProjectsFlowLayout(params: Record<string, unknown>): FlowLayoutResult {
    const projectId = Number(params.projectId);
    const detail = this.buildProjectDetail(projectId);
    if (!detail) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Project #${projectId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const axis: FlowAxis =
      params.axis === 'vertical' || params.axis === 'horizontal'
        ? params.axis
        : this.treeDirections.get(projectId) ??
          (this.preferences.treeDirection === 'vertical' ? 'vertical' : 'horizontal');
    const labels: Record<number, string> = {};
    for (const [k, v] of this.stepLabels.entries()) labels[k] = v;
    const includeGeometry = params.includeGeometry !== false;
    const availableWidth =
      typeof params.availableWidth === 'number' ? params.availableWidth : 1200;
    const openStages = Array.isArray(params.openStages) ? params.openStages.map(String) : [];

    return computeFlowLayoutResult(detail, {
      axis,
      labels,
      includeGeometry,
      availableWidth,
      openStages,
    });
  }

  private handleProjectsCreate(params: Record<string, unknown>): {
    project: Project;
    detail: ProjectDetail;
  } {
    const name = String(params.name ?? '').trim();
    if (!name) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Project name is required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    this.idCounter += 1;
    const id = this.idCounter;
    const rec: InternalProjectRecord = {
      id,
      name,
      icon: typeof params.icon === 'string' ? params.icon : 'folder',
      color: typeof params.color === 'string' ? params.color : '#3b82f6',
      status: 'active',
      goal: typeof params.goal === 'string' ? params.goal : null,
    };
    this.projects.set(id, rec);

    if (typeof params.fromTaskId === 'number') {
      const existing = this.tasks.get(params.fromTaskId);
      if (existing) existing.projectId = id;
    }

    if (Array.isArray(params.steps)) {
      let prevId: number | null = null;
      params.steps.forEach((rawTitle, idx) => {
        const title = String(rawTitle).trim();
        if (!title) return;
        this.idCounter += 1;
        const stepId = this.idCounter;
        this.tasks.set(stepId, {
          id: stepId,
          title,
          status: 'todo',
          priority: 'medium',
          dueDate: null,
          dueTime: null,
          sortOrder: idx,
          isIdea: false,
          projectId: id,
          after: prevId !== null ? [prevId] : [],
          section: null,
          estimatedMinutes: null,
          recurring: null,
          description: null,
          originSender: null,
          originUrl: null,
          stickyNote: null,
          archived: false,
        });
        prevId = stepId;
      });
    }

    const detail = this.buildProjectDetail(id)!;
    this.emitTasksUpdated('projectChange');
    return { project: detail.project, detail };
  }

  private handleProjectsUpdate(params: Record<string, unknown>): {
    project: Project;
    detail: ProjectDetail;
  } {
    const projectId = Number(params.projectId);
    const rec = this.projects.get(projectId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Project #${projectId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (typeof params.name === 'string' && params.name.trim()) rec.name = params.name.trim();
    if (params.icon !== undefined) rec.icon = typeof params.icon === 'string' ? params.icon : null;
    if (params.color !== undefined) rec.color = typeof params.color === 'string' ? params.color : null;
    if (params.goal !== undefined) rec.goal = typeof params.goal === 'string' ? params.goal : null;
    if (
      typeof params.status === 'string' &&
      ['active', 'on_hold', 'done', 'archived'].includes(params.status)
    ) {
      rec.status = params.status as ProjectStatus;
    }
    const detail = this.buildProjectDetail(projectId)!;
    this.emitTasksUpdated('projectChange');
    return { project: detail.project, detail };
  }

  private handleProjectsDissolve(params: Record<string, unknown>): {
    ok: true;
    projectId: number;
    changeId: string | null;
  } {
    const projectId = Number(params.projectId ?? params.id);
    const rec = this.projects.get(projectId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Project #${projectId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    for (const task of this.tasks.values()) {
      if (task.projectId === projectId) {
        task.projectId = null;
        task.isIdea = false;
      }
    }
    this.projects.delete(projectId);
    this.treeDirections.delete(projectId);
    const changeId = `dissolve-${++this.changeCounter}`;
    this.emitTasksUpdated('projectChange');
    return { ok: true, projectId, changeId };
  }

  private handleProjectsAddStep(params: Record<string, unknown>): {
    step: ProjectStep;
    changeId: string;
  } {
    const projectId =
      params.projectId === null || params.projectId === undefined
        ? null
        : Number(params.projectId);
    if (projectId !== null && !this.projects.has(projectId)) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Project #${projectId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const title = String(params.title ?? '').trim();
    if (!title) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Step title is required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const after = Array.isArray(params.after)
      ? params.after.map(Number).filter((n) => Number.isInteger(n) && n > 0)
      : [];
    const existingSteps = Array.from(this.tasks.values()).filter((t) => t.projectId === projectId);
    const maxOrder = existingSteps.reduce((m, s) => Math.max(m, s.sortOrder), -1);

    this.idCounter += 1;
    const rec: InternalTaskRecord = {
      id: this.idCounter,
      title,
      status: 'todo',
      priority: 'medium',
      dueDate: null,
      dueTime: null,
      sortOrder: maxOrder + 1,
      isIdea: Boolean(params.isIdea),
      projectId,
      after,
      section: null,
      estimatedMinutes: null,
      recurring: null,
      description: null,
      originSender: null,
      originUrl: null,
      stickyNote: null,
      archived: false,
    };
    this.tasks.set(rec.id, rec);
    const changeId = this.recordUndo(rec.id, null, rec);
    this.emitTasksUpdated('projectChange');
    return { step: this.toProjectStep(rec), changeId };
  }

  private handleProjectsUpdateStep(params: Record<string, unknown>): { step: ProjectStep } {
    const stepId = Number(params.stepId);
    const rec = this.tasks.get(stepId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Step #${stepId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const before = deepClone(rec);
    if (typeof params.title === 'string' && params.title.trim()) rec.title = params.title.trim();
    if (typeof params.status === 'string' && ['todo', 'in_progress', 'done'].includes(params.status)) {
      rec.status = params.status as StepStatus;
    }
    if (typeof params.priority === 'string') rec.priority = params.priority as TaskPriority;
    if (typeof params.isIdea === 'boolean') rec.isIdea = params.isIdea;
    if (params.projectId !== undefined) {
      rec.projectId = typeof params.projectId === 'number' ? params.projectId : null;
    }
    if (Array.isArray(params.removeAfter)) {
      const rem = new Set(params.removeAfter.map(Number));
      rec.after = rec.after.filter((id) => !rem.has(id));
    }
    if (Array.isArray(params.addAfter)) {
      const allSteps = Array.from(this.tasks.values()).map((t) => this.toProjectStep(t));
      for (const rawDep of params.addAfter) {
        const depId = Number(rawDep);
        if (depId === stepId) {
          throw new BridgeRpcError(
            RPC_ERROR_CODE.STEP_MOVE_REFUSED,
            'A step cannot wait on itself.',
            { errorType: 'STEP_MOVE_REFUSED', reason: 'itself' }
          );
        }
        const check = planStepMove(stepId, depId, allSteps);
        if (!check.allowed && check.reason === 'loop') {
          throw new BridgeRpcError(
            RPC_ERROR_CODE.STEP_MOVE_REFUSED,
            'That dependency would create a cycle.',
            { errorType: 'STEP_MOVE_REFUSED', reason: 'loop' }
          );
        }
        if (!rec.after.includes(depId)) rec.after.push(depId);
      }
    }
    this.recordUndo(stepId, before, rec);
    this.emitTasksUpdated('projectChange');
    return { step: this.toProjectStep(rec) };
  }

  private handleProjectsMoveStep(params: Record<string, unknown>): {
    moved: true;
    addedLinks: Array<{ fromStepId: number; toStepId: number }>;
    removedLinks: Array<{ fromStepId: number; toStepId: number }>;
    detail: ProjectDetail;
  } {
    const projectId = Number(params.projectId);
    const stepId = Number(params.stepId);
    const afterStepId =
      typeof params.afterStepId === 'number' ? params.afterStepId : null;

    const detail = this.buildProjectDetail(projectId);
    if (!detail) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Project #${projectId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    const verdict = planStepMove(stepId, afterStepId, detail.steps);
    if (!verdict.allowed) {
      throw new BridgeRpcError(RPC_ERROR_CODE.STEP_MOVE_REFUSED, verdict.words, {
        errorType: 'STEP_MOVE_REFUSED',
        reason: verdict.reason,
      });
    }
    const rec = this.tasks.get(stepId)!;
    const before = deepClone(rec);
    const removedSet = new Set(verdict.remove.map((l) => l.fromStepId));
    rec.after = rec.after.filter((id) => !removedSet.has(id));
    for (const link of verdict.add) {
      if (!rec.after.includes(link.fromStepId)) rec.after.push(link.fromStepId);
    }
    this.recordUndo(stepId, before, rec);
    this.emitTasksUpdated('projectChange');
    return {
      moved: true,
      addedLinks: verdict.add,
      removedLinks: verdict.remove,
      detail: this.buildProjectDetail(projectId)!,
    };
  }

  private handleProjectsSetStepLabel(params: Record<string, unknown>): {
    stepIds: number[];
    label: string | null;
  } {
    const stepId = Number(params.stepId);
    const cleaned = cleanStepLabel(typeof params.label === 'string' ? params.label : null);
    let targetIds = [stepId];

    if (typeof params.projectId === 'number') {
      const detail = this.buildProjectDetail(params.projectId);
      if (detail) {
        const layout = computeFlowLayoutResult(detail, { includeGeometry: false });
        const card = layout.cards.find((c) => c.stepIds.includes(stepId));
        if (card && card.stepIds.length > 0) {
          targetIds = card.stepIds.filter((id) => id > 0);
        }
      }
    }

    for (const id of targetIds) {
      if (cleaned) this.stepLabels.set(id, cleaned);
      else this.stepLabels.delete(id);
    }
    this.emitTasksUpdated('projectChange');
    return { stepIds: targetIds, label: cleaned };
  }

  private handleProjectsSetStepDue(params: Record<string, unknown>): {
    ok: true;
    stepId: number;
    dueDate: string | null;
    dueTime: string | null;
  } {
    const stepId = Number(params.stepId);
    const rec = this.tasks.get(stepId);
    if (!rec) {
      throw new BridgeRpcError(RPC_ERROR_CODE.NOT_FOUND, `Step #${stepId} not found.`, {
        errorType: 'NOT_FOUND',
      });
    }
    if (typeof params.text === 'string' && params.text.trim()) {
      const parsed = parseTaskQuickAdd(`step ${params.text.trim()}`);
      rec.dueDate = parsed.dueDate;
      if (parsed.dueTime) rec.dueTime = parsed.dueTime;
    } else {
      rec.dueDate = typeof params.dueDate === 'string' ? params.dueDate : null;
    }
    if (params.clearTime === true || rec.dueDate === null) {
      rec.dueTime = null;
    }
    this.emitTasksUpdated('projectChange');
    return { ok: true, stepId, dueDate: rec.dueDate, dueTime: rec.dueTime };
  }

  // MARK: - Settings, Profile & FTUE Handlers

  private buildFTUEState(): FTUEState {
    const step = FTUE_STEP_DESCRIPTORS[this.ftueCurrentStep] ?? FTUE_STEP_DESCRIPTORS[0];
    return {
      completed: this.ftueCompleted,
      currentStep: step.index,
      currentStepId: step.id,
      progressFraction: (step.index + 1) / FTUE_STEP_DESCRIPTORS.length,
      visitedSteps: [...this.ftueVisitedSteps],
      skippedSteps: [...this.ftueSkippedSteps],
      completedAt: this.ftueCompletedAt,
      steps: deepClone([...FTUE_STEP_DESCRIPTORS]),
    };
  }

  private applyFTUEPatch(patch: Record<string, unknown>): FTUEState {
    const rawStep = patch.currentStep ?? patch.step;
    if (rawStep !== undefined) {
      let resolved: FTUEStepDescriptor | undefined;
      if (typeof rawStep === 'number' && Number.isInteger(rawStep)) {
        resolved = FTUE_STEP_DESCRIPTORS[Math.max(0, Math.min(6, rawStep))];
      } else if (typeof rawStep === 'string') {
        resolved = FTUE_STEP_DESCRIPTORS.find((s) => s.id === rawStep.trim().toLowerCase());
      }
      if (!resolved) {
        throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, `Invalid FTUE step '${String(rawStep)}'.`, {
          errorType: 'INVALID_PARAMS',
        });
      }
      this.ftueCurrentStep = resolved.index;
      if (!this.ftueVisitedSteps.includes(resolved.index)) {
        this.ftueVisitedSteps = [...this.ftueVisitedSteps, resolved.index].sort((a, b) => a - b);
      }
      this.preferences.ftueStep = resolved.index;
    }
    if (Array.isArray(patch.visitedSteps)) {
      const valid = patch.visitedSteps
        .map(Number)
        .filter((n) => Number.isInteger(n) && n >= 0 && n < FTUE_STEP_DESCRIPTORS.length);
      this.ftueVisitedSteps = Array.from(new Set([...valid, this.ftueCurrentStep])).sort((a, b) => a - b);
    }
    if (Array.isArray(patch.skippedSteps)) {
      const valid = patch.skippedSteps
        .map(Number)
        .filter((n) => Number.isInteger(n) && n >= 0 && n < FTUE_STEP_DESCRIPTORS.length);
      this.ftueSkippedSteps = Array.from(new Set(valid)).sort((a, b) => a - b);
    }
    if (typeof patch.completed === 'boolean') {
      this.ftueCompleted = patch.completed;
      this.preferences.ftueCompleted = patch.completed;
      this.ftueCompletedAt = patch.completed ? this.ftueCompletedAt ?? new Date().toISOString() : null;
    }
    return this.buildFTUEState();
  }

  private handleFTUEUpdate(params: Record<string, unknown>): FTUEState {
    return this.applyFTUEPatch(params);
  }

  private handleFTUEComplete(): FTUEState {
    this.ftueCompleted = true;
    this.ftueCurrentStep = 6;
    this.ftueVisitedSteps = [0, 1, 2, 3, 4, 5, 6];
    this.ftueCompletedAt = new Date().toISOString();
    this.preferences.ftueCompleted = true;
    this.preferences.ftueStep = 6;
    return this.buildFTUEState();
  }

  private handleFTUEReset(): FTUEState {
    this.ftueCompleted = false;
    this.ftueCurrentStep = 0;
    this.ftueVisitedSteps = [0];
    this.ftueSkippedSteps = [];
    this.ftueCompletedAt = null;
    this.preferences.ftueCompleted = false;
    this.preferences.ftueStep = 0;
    return this.buildFTUEState();
  }

  private buildSettingsBundle(): SettingsBundle {
    const treeDirs: Record<string, FlowAxis> = {};
    for (const [k, v] of this.treeDirections.entries()) treeDirs[String(k)] = v;
    return {
      preferences: {
        ...this.preferences,
        customAutoSortLabels: [...this.preferences.customAutoSortLabels],
      },
      appearance: deepClone(this.appearance),
      ui: {
        ...this.uiSettings,
        calendarHidden: [...this.uiSettings.calendarHidden],
        treeDirections: treeDirs,
      },
      ftue: this.buildFTUEState(),
    };
  }

  private handleSettingsGet(params: Record<string, unknown>): {
    preferences: Partial<Preferences>;
    appearance: AppearanceSettings;
    ui: UiPersistenceSettings;
    ftue: FTUEState;
  } {
    const full = this.buildSettingsBundle();
    const tab = typeof params.tab === 'string' && params.tab ? (params.tab as SettingsTab) : null;
    if (tab && PREFERENCE_KEYS_BY_TAB[tab]) {
      const filtered: Partial<Preferences> = {};
      for (const k of PREFERENCE_KEYS_BY_TAB[tab]) {
        (filtered as Record<string, unknown>)[k] = full.preferences[k];
      }
      return {
        preferences: filtered,
        appearance: full.appearance,
        ui: full.ui,
        ftue: full.ftue!,
      };
    }
    return { ...full, ftue: full.ftue! };
  }

  private handleSettingsUpdate(params: Record<string, unknown>): SettingsBundle {
    // Atomic validation: reject unknown preference keys before mutating anything
    if (params.preferences && typeof params.preferences === 'object') {
      for (const key of Object.keys(params.preferences as Record<string, unknown>)) {
        if (!VALID_PREFERENCE_KEYS.has(key)) {
          throw new BridgeRpcError(
            RPC_ERROR_CODE.INVALID_PARAMS,
            `Unknown preference key '${key}'.`,
            { errorType: 'INVALID_PARAMS' }
          );
        }
      }
    }

    let aiRoutingTouched = false;
    let mailGroupingTouched = false;

    if (params.preferences && typeof params.preferences === 'object') {
      const prefPatch = params.preferences as Partial<Preferences>;
      this.preferences = {
        ...this.preferences,
        ...prefPatch,
        ...(Array.isArray(prefPatch.customAutoSortLabels)
          ? {
              customAutoSortLabels: prefPatch.customAutoSortLabels
                .map((s) => String(s).trim().slice(0, 64))
                .filter(Boolean)
                .slice(0, 32),
            }
          : {}),
      };
      if (typeof prefPatch.ftueCompleted === 'boolean') {
        this.ftueCompleted = prefPatch.ftueCompleted;
        this.ftueCompletedAt = prefPatch.ftueCompleted
          ? this.ftueCompletedAt ?? new Date().toISOString()
          : null;
      }
      if (typeof prefPatch.ftueStep === 'number' && Number.isInteger(prefPatch.ftueStep)) {
        this.ftueCurrentStep = Math.max(0, Math.min(6, prefPatch.ftueStep));
      }
      if (typeof prefPatch.aiScannerRole === 'string') {
        this.aiScannerTarget =
          prefPatch.aiScannerRole === 'automatic'
            ? { kind: 'automatic', connectionId: null }
            : { kind: 'connection', connectionId: prefPatch.aiScannerRole };
        aiRoutingTouched = true;
      }
      if (typeof prefPatch.aiWriterRole === 'string') {
        this.aiWriterTarget =
          prefPatch.aiWriterRole === 'automatic'
            ? { kind: 'automatic', connectionId: null }
            : { kind: 'connection', connectionId: prefPatch.aiWriterRole };
        aiRoutingTouched = true;
      }
      if (
        prefPatch.draftWriter !== undefined ||
        prefPatch.includeCrossThreadContext !== undefined ||
        prefPatch.sentMailVoiceMatching !== undefined ||
        prefPatch.voiceSampleCount !== undefined ||
        prefPatch.smartAutoSort !== undefined ||
        prefPatch.promoAutoFold !== undefined
      ) {
        aiRoutingTouched = true;
      }
      if (prefPatch.smartAutoSort !== undefined || prefPatch.promoAutoFold !== undefined) {
        mailGroupingTouched = true;
      }
    }
    if (params.appearance && typeof params.appearance === 'object') {
      this.appearance = {
        ...this.appearance,
        ...(params.appearance as Partial<AppearanceSettings>),
      };
    }
    if (params.ui && typeof params.ui === 'object') {
      const uiPatch = params.ui as Partial<UiPersistenceSettings>;
      if (typeof uiPatch.homeShown === 'boolean') this.uiSettings.homeShown = uiPatch.homeShown;
      if (typeof uiPatch.homeWallpaper === 'boolean') {
        this.uiSettings.homeWallpaper = uiPatch.homeWallpaper;
      }
      if (Array.isArray(uiPatch.calendarHidden)) {
        this.uiSettings.calendarHidden = [...uiPatch.calendarHidden];
      }
      if (uiPatch.treeDirections && typeof uiPatch.treeDirections === 'object') {
        for (const [k, v] of Object.entries(uiPatch.treeDirections)) {
          const num = Number(k);
          if (Number.isInteger(num) && (v === 'horizontal' || v === 'vertical')) {
            this.treeDirections.set(num, v);
          }
        }
      }
    }
    if (params.ftue && typeof params.ftue === 'object') {
      this.applyFTUEPatch(params.ftue as Record<string, unknown>);
    }

    const bundle = this.buildSettingsBundle();
    this.emit('settings.updated', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      bundle,
    });
    if (aiRoutingTouched) {
      this.emitAIConfigChanged();
    }
    if (mailGroupingTouched) {
      this.emitMailUpdated('settings');
    }
    this.broadcastSync({
      originId: this.originId,
      domain: 'settings',
      preferences: { ...this.preferences },
      appearance: deepClone(this.appearance),
      uiSettings: deepClone(this.uiSettings),
    });
    return bundle;
  }

  private handleSettingsResetTab(params: Record<string, unknown>): SettingsBundle {
    const tab = String(params.tab ?? '') as SettingsTab;
    const keys = PREFERENCE_KEYS_BY_TAB[tab];
    if (!keys) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, `Unknown settings tab '${tab}'.`, {
        errorType: 'INVALID_PARAMS',
      });
    }
    for (const k of keys) {
      // Never reset ftueCompleted/ftueStep via resetTab (v14-bridge-rpc-contract.md §3.9)
      if (k === 'ftueCompleted' || k === 'ftueStep') continue;
      const def = DEFAULT_PREFERENCES[k];
      (this.preferences as unknown as Record<string, unknown>)[k] = Array.isArray(def)
        ? [...def]
        : def;
    }
    if (tab === 'general') {
      this.uiSettings.homeShown = true;
    }
    if (tab === 'appearance') {
      this.appearance = { theme: 'classic', accent: null, themeColours: {} };
    }
    const bundle = this.buildSettingsBundle();
    this.emit('settings.updated', {
      seq: this.nextSeq(),
      timestamp: new Date().toISOString(),
      bundle,
    });
    this.broadcastSync({
      originId: this.originId,
      domain: 'settings',
      preferences: { ...this.preferences },
      appearance: deepClone(this.appearance),
      uiSettings: deepClone(this.uiSettings),
    });
    return bundle;
  }

  private handleProfileGet(): ProfileGetResult {
    return {
      profile: { ...this.voiceProfile },
      isConfigured: this.voiceProfile.name.trim().length > 0,
      suggested: null,
      tonePreset: this.preferences.writingTonePreset,
      sentMailVoiceMatching: this.preferences.sentMailVoiceMatching,
      voiceSampleCount: this.preferences.voiceSampleCount,
      voiceSamples: this.demoVoiceSamples(),
    };
  }

  private handleProfileSave(params: Record<string, unknown>): {
    saved: true;
    profile: VoiceProfile;
  } {
    const p = params.profile as Partial<VoiceProfile> | undefined;
    if (!p || !p.name || !p.name.trim()) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Profile name is required.', {
        errorType: 'INVALID_PARAMS',
      });
    }
    const clampTwoLines = (s: string) =>
      s
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter(Boolean)
        .slice(0, 2)
        .join('\n');
    this.voiceProfile = {
      name: p.name.trim(),
      fullName: (p.fullName ?? p.name).trim(),
      casualSignOff: clampTwoLines(p.casualSignOff ?? `Cheers,\n${p.name.trim()}`),
      formalSignOff: clampTwoLines(p.formalSignOff ?? `Kind Regards,\n${p.name.trim()}`),
      style: (p.style ?? this.voiceProfile.style).trim(),
      likeness: (p.likeness ?? '').trim(),
    };
    return { saved: true, profile: { ...this.voiceProfile } };
  }

  private seedAiAndScenario(now: Date): void {
    const nowIso = now.toISOString();
    for (const preset of AI_PRESET_CATALOG) {
      if (preset.id === 'lm-studio') continue;
      const kind = preset.kind as AIProviderKind;
      const enabled = kind === 'groq' || kind === 'gemini';
      this.aiConnections.set(kind, {
        id: kind,
        kind,
        name: preset.name,
        tagline: preset.tagline,
        costBadge: preset.costBadge,
        privacyBadge: preset.privacyBadge,
        symbolName: preset.symbolName,
        supportsWriting: preset.supportsWriting,
        requiresApiKey: preset.requiresApiKey,
        isLocalLoopbackDefault: preset.isLocal,
        baseUrl: preset.defaultBaseUrl,
        defaultBaseUrl: preset.defaultBaseUrl,
        scannerModel: preset.defaultScannerModel,
        writerModel: preset.defaultWriterModel,
        enabled,
        hasApiKey: kind === 'groq',
        suggestedModels: deepClone(preset.suggestedModels),
      });
    }

    this.aiHealthStates.set('groq', {
      state: 'healthy',
      latencyMs: 138,
      message: null,
      updatedAt: nowIso,
    });
    this.aiHealthStates.set('gemini', {
      state: 'healthy',
      latencyMs: 210,
      message: null,
      updatedAt: nowIso,
    });
    this.aiHealthStates.set('claude', {
      state: 'healthy',
      latencyMs: 420,
      message: null,
      updatedAt: nowIso,
    });

    if (this.scenario === 'ftue') {
      this.ftueCompleted = false;
      this.ftueCurrentStep = 0;
      this.ftueVisitedSteps = [0];
      this.ftueSkippedSteps = [];
      this.ftueCompletedAt = null;
      this.preferences.ftueCompleted = false;
      this.preferences.ftueStep = 0;
    }

    if (this.scenario === 'aiAlert') {
      const detail = 'HTTP 401 Unauthorized — Groq API key expired or revoked.';
      this.aiHealthStates.set('groq', {
        state: 'broken',
        latencyMs: null,
        message: detail,
        updatedAt: nowIso,
      });
      this.aiActiveAlert = {
        providerName: 'Groq',
        detail,
        fellBackToOnDevice: true,
        summary: 'Groq is unreachable — Woozy Mail fell back to on-device sorting.',
        timestamp: nowIso,
      };
    }
  }

  // MARK: - Rich Realistic Demo Seed (Mirroring Sources/WoozyMailBridge/DemoData.swift)

  private seed(now: Date): void {
    const freelance: MailAccount = {
      id: 'studio@woozy.example',
      email: 'studio@woozy.example',
      kind: 'gmail',
      label: 'Freelance',
      colorIndex: 0,
    };
    const personal: MailAccount = {
      id: 'alex@woozy.example',
      email: 'alex@woozy.example',
      kind: 'gmail',
      label: 'Personal',
      colorIndex: 2,
    };
    const northfield: MailAccount = {
      id: 'student@northfield.example',
      email: 'student@northfield.example',
      kind: 'outlook',
      label: 'Northfield',
      colorIndex: 1,
    };
    const fastmail: MailAccount = {
      id: 'alex@fastmail.example',
      email: 'alex@fastmail.example',
      kind: 'imap',
      label: 'Fastmail',
      colorIndex: 4,
    };
    this.accounts = [freelance, personal, northfield, fastmail];
    this.accountAuthModes.set(freelance.id, 'oauth');
    this.accountAuthModes.set(personal.id, 'oauth');
    this.accountAuthModes.set(northfield.id, 'outlook');
    this.accountAuthModes.set(fastmail.id, 'imap');
    this.signatures.set(freelance.id, 'Alex Chen\nDesign & Brand Studio');
    this.imapConfigs.set(fastmail.id, {
      imap: { host: 'imap.fastmail.example', port: 993, security: 'tls', username: fastmail.email },
      smtp: { host: 'smtp.fastmail.example', port: 465, security: 'tls', username: fastmail.email },
    });

    const today = startOfLocalDay(now);
    const dayStr = (offset: number): string => formatIsoDate(addLocalDays(today, offset));
    const agoIso = (minutes: number): string => new Date(now.getTime() - minutes * 60_000).toISOString();

    const addThread = (opts: {
      id: string;
      account: MailAccount;
      name: string;
      email: string;
      subject: string;
      minutesAgo: number;
      body: string[];
      unread?: boolean;
      bulk?: boolean;
      starred?: boolean;
      important?: boolean;
      files?: Array<{ name: string; size: number; mimeType: string }>;
      cc?: MailAddress[];
      html?: string;
      listUnsubscribe?: string;
      target?: 'inbox' | 'archived' | 'sent';
      labelIds?: string[];
    }): MailThread => {
      const msgId = `${opts.id}-1`;
      const attachments: MailAttachment[] = (opts.files ?? []).map((f, idx) => ({
        id: `${opts.id}-a${idx + 1}`,
        messageId: msgId,
        name: f.name,
        size: f.size,
        mimeType: f.mimeType,
      }));
      const date = agoIso(opts.minutesAgo);
      const bodyText = opts.body.join('\n\n');
      const key = `${opts.account.id}/${opts.id}`;
      if (opts.html) {
        this.rawHtmlBodies.set(`${key}#${msgId}`, opts.html);
      }
      const thread: MailThread = {
        id: opts.id,
        accountId: opts.account.id,
        key,
        subject: opts.subject,
        messages: [
          {
            id: msgId,
            threadId: opts.id,
            from: makeAddr(opts.name, opts.email),
            to: [makeAddr('Alex Chen', opts.account.email)],
            cc: opts.cc ?? [],
            replyTo: [],
            subject: opts.subject,
            date,
            bodyText,
            quotedText: null,
            snippet: opts.body[0] ?? '',
            isFromMe: opts.target === 'sent',
            isAutomated: Boolean(opts.bulk),
            hasHtml: Boolean(opts.html),
            attachments,
            listUnsubscribe: opts.listUnsubscribe ?? null,
            listUnsubscribePost: opts.listUnsubscribe ? 'List-Unsubscribe=One-Click' : null,
          },
        ],
        isUnread: opts.unread ?? true,
        isBulk: opts.bulk ?? false,
        isStarred: opts.starred ?? false,
        isImportant: opts.important ?? false,
        isReplied: opts.target === 'sent',
        hasAttachments: attachments.length > 0,
        lastDate: date,
        webUrl:
          opts.account.kind === 'gmail'
            ? `https://mail.google.com/mail/u/0/#inbox/${opts.id}`
            : opts.account.kind === 'outlook'
              ? `https://outlook.office.com/mail/inbox/id/${opts.id}`
              : null,
        labelIds: opts.labelIds ? normalizeDemoLabelIds(opts.labelIds) : [],
      };
      if (opts.target === 'archived') this.archivedThreads.push(thread);
      else if (opts.target === 'sent') this.sentThreads.push(thread);
      else this.inboxThreads.push(thread);
      return thread;
    };

    const addBrief = (
      thread: MailThread,
      brief: Omit<Brief, 'threadKey' | 'messageId' | 'generatedAt'>,
      canned: Record<string, string> = {}
    ): void => {
      const labelMeta = brief.label ? LABEL_META[brief.label] : null;
      this.briefs.set(thread.key, {
        ...brief,
        label: brief.label ?? null,
        labelDisplayName: brief.labelDisplayName ?? labelMeta?.displayName ?? null,
        labelSymbol: brief.labelSymbol ?? labelMeta?.symbolName ?? null,
        importance: brief.importance ?? (brief.kind === 'needsYou' ? 'normal' : 'low'),
        noiseConfidence: brief.noiseConfidence ?? (brief.kind === 'needsYou' ? 0.05 : 0.35),
        needsReplyConfidence:
          brief.needsReplyConfidence ?? (brief.kind === 'needsYou' ? 0.9 : 0.15),
        suggestedLabels: brief.suggestedLabels ? brief.suggestedLabels.map((s) => ({ ...s })) : [],
        threadKey: thread.key,
        messageId: thread.messages[0].id,
        generatedAt: new Date(Date.parse(thread.lastDate) + 15_000).toISOString(),
      });
      if (Object.keys(canned).length > 0) {
        this.cannedDrafts.set(thread.key, canned);
      }
    };

    // Seed user-managed labels matching SampleMailService.swift & DemoData.swift
    this.userLabels = [
      {
        id: 'Label_clients',
        accountId: freelance.id,
        key: `${freelance.id}/Label_clients`,
        name: 'Clients',
        colorHex: '#4986e7',
        kind: 'user',
        isLocalOnly: false,
        autoApply: false,
        aiRule: null,
      },
      {
        id: 'Label_invoices',
        accountId: freelance.id,
        key: `${freelance.id}/Label_invoices`,
        name: 'Invoices',
        colorHex: '#16a766',
        kind: 'user',
        isLocalOnly: false,
        autoApply: false,
        aiRule: null,
      },
      {
        id: 'Label_design',
        accountId: freelance.id,
        key: `${freelance.id}/Label_design`,
        name: 'Design',
        colorHex: '#a479e2',
        kind: 'user',
        isLocalOnly: false,
        autoApply: false,
        aiRule: null,
      },
      {
        id: 'Label_travel',
        accountId: personal.id,
        key: `${personal.id}/Label_travel`,
        name: 'Travel',
        colorHex: '#2da2bb',
        kind: 'user',
        isLocalOnly: false,
        autoApply: false,
        aiRule: null,
      },
      {
        id: 'Label_receipts',
        accountId: personal.id,
        key: `${personal.id}/Label_receipts`,
        name: 'Receipts',
        colorHex: '#eaa041',
        kind: 'user',
        isLocalOnly: false,
        autoApply: true,
        aiRule: 'Invoices, receipts, or billing statements',
      },
      {
        id: 'University',
        accountId: northfield.id,
        key: `${northfield.id}/University`,
        name: 'University',
        colorHex: '#653e9b',
        kind: 'user',
        isLocalOnly: false,
        autoApply: false,
        aiRule: null,
      },
    ];

    // 1. Nadia (Needs you, deadline tomorrow)
    const nadia = addThread({
      id: 'nadia',
      account: freelance,
      name: 'Nadia Okafor',
      email: 'nadia@juniperskin.example',
      subject: 'December campaign drafts — quick sign-off',
      minutesAgo: 28,
      important: true,
      starred: true,
      labelIds: ['Label_clients'],
      body: [
        'Hey Alex — can you send over the three December hero posts by tomorrow 5pm so we can lock the scheduler?',
        'If we can lead with the new oat cleanser shot first that would be ideal. Happy to jump on a 15-min call Thursday afternoon if anything is unclear.',
      ],
      files: [{ name: 'Juniper-Dec-Brief.pdf', size: 428_000, mimeType: 'application/pdf' }],
    });
    addBrief(
      nadia,
      {
        kind: 'needsYou',
        ask: 'Send the three December hero posts by tomorrow 5pm',
        want: 'Nadia wants the 3 December hero posts (leading with the oat cleanser shot) before locking the scheduler tomorrow.',
        deadline: { date: dayStr(1), time: '17:00', quote: 'tomorrow 5pm' },
        directions: ['Send drafts tomorrow morning', 'Suggest Thursday 2pm call', 'Ask for product copy first'],
        task: { title: 'Send Nadia the December drafts', project: 'Juniper Skincare', priority: 'high' },
        event: null,
        label: 'action',
        importance: 'high',
        noiseConfidence: 0.02,
        needsReplyConfidence: 0.96,
        suggestedLabels: [{ labelId: 'Label_design', confidence: 0.78, autoApplied: false }],
      },
      {
        'Send drafts tomorrow morning':
          'Hi Nadia,\n\nSounds good — I will send over all three hero posts tomorrow morning, leading with the oat cleanser shot.\n\nCheers,\nAlex',
      }
    );

    // 2. Maren Holt (Needs you, attachments, scheduled reply exists!)
    const fernhill = addThread({
      id: 'fernhill',
      account: freelance,
      name: 'Maren Holt',
      email: 'maren@fernhillearlylearning.example',
      cc: [makeAddr('Priya Nair', 'priya@fernhillearlylearning.example')],
      subject: 'Signage proof v2',
      minutesAgo: 95,
      important: true,
      labelIds: ['Label_clients', 'Label_design'],
      body: [
        'Hi Alex, attached is v2 of the entrance signage proof from the printer.',
        'Could you double-check the sage green swatch and let us know by Wednesday morning if we are good to go to press?',
      ],
      files: [
        { name: 'Fernhill-Signage-v2.pdf', size: 1_840_000, mimeType: 'application/pdf' },
        { name: 'Brand-Swatches.png', size: 312_000, mimeType: 'image/png' },
      ],
    });
    addBrief(fernhill, {
      kind: 'needsYou',
      ask: 'Approve Fernhill signage proof v2 before Wednesday press run',
      want: 'Maren needs your sign-off on the sage green swatch on the printer proof.',
      deadline: { date: dayStr(2), time: '10:00', quote: 'Wednesday morning' },
      directions: ['Approve proof for print', 'Request warmer sage tint'],
      task: { title: 'Approve Fernhill signage proof v2', project: 'Fernhill rebrand', priority: 'high' },
      event: null,
      label: 'action',
      importance: 'high',
      noiseConfidence: 0.03,
      needsReplyConfidence: 0.92,
      suggestedLabels: [{ labelId: 'Label_invoices', confidence: 0.68, autoApplied: false }],
    });

    // 3. Dr. Hannah Cho (Outlook Northfield, event suggestion + deadline)
    const uni = addThread({
      id: 'crit-slot',
      account: northfield,
      name: 'Dr. Hannah Cho',
      email: 'h.cho@northfield.example',
      subject: 'Site Studio interim crit times',
      minutesAgo: 170,
      important: true,
      labelIds: ['University'],
      body: [
        'Hi Alex,',
        'Please confirm whether Thursday 2:00pm–2:45pm in Studio 2 works for your Site Studio interim crit.',
        'Bring two A1 pinned boards and your site precedent sheet.',
      ],
    });
    addBrief(uni, {
      kind: 'needsYou',
      ask: 'Confirm Thursday 2:00pm slot for Site Studio interim crit',
      want: 'Dr. Cho is assigning interim crit slots and needs confirmation for Thursday 2pm in Studio 2.',
      deadline: { date: dayStr(2), time: '14:00', quote: 'Thursday 2:00pm' },
      directions: ['Confirm Thursday 2pm', 'Ask for an earlier slot'],
      task: { title: 'Pin up A1 boards for interim crit', project: 'Site studio', priority: 'high' },
      event: {
        title: 'Site Studio Interim Crit',
        date: dayStr(2),
        time: '14:00',
        endTime: '14:45',
        place: 'Studio 2',
        quote: 'Thursday 2:00pm–2:45pm in Studio 2',
        source: null,
      },
      label: 'meeting',
      importance: 'high',
      noiseConfidence: 0.04,
      needsReplyConfidence: 0.91,
    });

    // 4. Kofi Boateng (Personal Gmail — calendar invite!)
    const playtest = addThread({
      id: 'playtest-invite',
      account: personal,
      name: 'Kofi Boateng',
      email: 'kofi@tidepool.example',
      subject: 'Invite: Tidepool playtest session',
      minutesAgo: 240,
      body: [
        'Sent over a calendar invite for Thursday afternoon so Marek and I can test the new crab chase loop.',
        'Let us know if you can make it or want to bump by 30 mins.',
      ],
      files: [{ name: 'invite.ics', size: 2_140, mimeType: 'text/calendar' }],
    });
    addBrief(playtest, {
      kind: 'needsYou',
      ask: 'RSVP to Thursday Tidepool playtest invite',
      want: 'Kofi sent a calendar invite for the Tidepool playtest with Marek.',
      deadline: null,
      directions: ['Accept Thursday 4pm', 'Push 30 minutes later'],
      task: { title: 'Prep Tidepool playtest build', project: 'Tidepool game', priority: 'medium' },
      event: {
        title: 'Tidepool playtest with Kofi and Marek',
        date: dayStr(3),
        time: '16:00',
        endTime: '17:30',
        place: 'Google Meet',
        quote: 'Thursday afternoon',
        source: null,
      },
      label: 'meeting',
      importance: 'normal',
      noiseConfidence: 0.08,
      needsReplyConfidence: 0.85,
    });
    const inviteStart = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 3, 16, 0);
    const inviteEnd = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 3, 17, 30);
    this.invitesByThread.set(playtest.key, {
      kind: 'request',
      uid: 'tidepool-playtest-uid-1',
      title: 'Tidepool playtest with Kofi and Marek',
      start: inviteStart.toISOString(),
      end: inviteEnd.toISOString(),
      isAllDay: false,
      location: 'Google Meet',
      organizer: makeAddr('Kofi Boateng', 'kofi@tidepool.example'),
      attendees: [
        { name: 'Kofi Boateng', email: 'kofi@tidepool.example', displayName: 'Kofi Boateng', answer: 'accepted' },
        { name: 'Marek Nowak', email: 'marek@tidepool.example', displayName: 'Marek Nowak', answer: 'accepted' },
        { name: 'Alex Chen', email: personal.email, displayName: 'Alex Chen', answer: null },
      ],
      repeats: false,
      isCancelled: false,
      isUpdate: false,
      myAnswer: null,
    });

    // 5. Fastmail IMAP thread — Security & LinkSafety demo email!
    const fastmailNote = addThread({
      id: 'domain-renewal',
      account: fastmail,
      name: 'Domain Notice',
      email: 'billing@registry-check.example',
      subject: 'Check your studio domain renewal settings',
      minutesAgo: 310,
      unread: false,
      body: [
        'Quick heads-up that your custom DNS records for woozy.example renew next month.',
        'Review your registrar billing page directly before the renewal window opens.',
      ],
      html: `<p>Quick heads-up that your custom DNS records renew next month.</p>
        <p>Verify at <a href="https://verify-billing.evil-check.example/login">https://fastmail.com/billing</a></p>
        <img src="https://track.hubspot.com/pixel?id=991" width="1" height="1" alt="" />`,
    });
    addBrief(fastmailNote, {
      kind: 'fyi',
      ask: 'Review domain renewal settings before next month',
      want: 'A domain renewal reminder arrived on your Fastmail account (note: verify the link domain carefully).',
      deadline: null,
      directions: ['Ignore', 'Check registrar directly'],
      task: { title: 'Verify domain auto-renew in registrar', project: null, priority: 'low' },
      event: null,
      label: 'finance',
      importance: 'normal',
      noiseConfidence: 0.2,
      needsReplyConfidence: 0.1,
    });

    // 6. FYI Personal thread from Jonah
    const jonah = addThread({
      id: 'jonah-surf',
      account: personal,
      name: 'Jonah Patel',
      email: 'jonah@example.com',
      subject: 'Saturday swell looks clean',
      minutesAgo: 420,
      unread: false,
      labelIds: ['Label_travel'],
      body: [
        'Forecast for Maroubra Saturday 6:30am is 3ft offshore. I will bring the spare thermos.',
      ],
    });
    addBrief(jonah, {
      kind: 'fyi',
      ask: 'Saturday 6:30am surf at Maroubra still on',
      want: 'Jonah says the Saturday swell looks clean and he is bringing a thermos.',
      deadline: null,
      directions: ['See you at 6:30!', 'Can we do 7am?'],
      task: { title: 'Wax surfboard before Saturday', project: null, priority: 'low' },
      event: null,
      label: 'personal',
      importance: 'normal',
      noiseConfidence: 0.05,
      needsReplyConfidence: 0.35,
    });

    // 7. Designed HTML Newsletter (Bulk folded, has 2 trackers + remote hero image)
    addThread({
      id: 'dense-discovery',
      account: personal,
      name: 'Dense Discovery',
      email: 'kai@densediscovery.example',
      subject: 'Issue #318 — Quiet software and tactile tools',
      minutesAgo: 510,
      unread: false,
      bulk: true,
      listUnsubscribe: '<https://densediscovery.example/unsubscribe?id=318>',
      body: [
        'This week: small calm desktop apps, print zines, and thoughtful hardware design.',
      ],
      html: `<table width="100%"><tr><td>
        <table width="600"><tr><td bgcolor="#f7f5f0">
          <table width="100%"><tr><td>
            <h2>Quiet software and tactile tools</h2>
            <img src="https://images.densediscovery.example/hero-318.jpg" width="560" height="280" alt="Issue 318 hero" />
            <p>Small calm desktop apps, print zines, and thoughtful hardware design.</p>
          </td></tr></table>
        </td></tr></table>
      </td></tr></table>
      <img src="https://emltrk.com/open/318" width="1" height="1" />
      <img src="https://u1234.ct.sendgrid.net/wf/open?upn=abc" style="display:none" />`,
    });

    // 8. Bulk receipt (shipping)
    const servoReceipt = addThread({
      id: 'servo-receipt',
      account: personal,
      name: 'Core Electronics',
      email: 'orders@core-electronics.example',
      subject: 'Receipt #CE-48219 — 6x MG996R Servos',
      minutesAgo: 780,
      unread: false,
      bulk: true,
      labelIds: ['Label_receipts'],
      body: ['Thanks for your order #CE-48219. Total paid: $114.60 AUD. Dispatched via Express Post.'],
    });
    addBrief(servoReceipt, {
      kind: 'fyi',
      ask: 'Order #CE-48219 dispatched via Express Post',
      want: 'Core Electronics dispatched your 6x MG996R Servos ($114.60 AUD).',
      deadline: null,
      directions: [],
      task: { title: 'Track servo delivery', project: 'Robot arm', priority: 'low' },
      event: null,
      label: 'shipping',
      importance: 'low',
      noiseConfidence: 0.65,
      needsReplyConfidence: 0.02,
      suggestedLabels: [{ labelId: 'Label_receipts', confidence: 0.94, autoApplied: true }],
    });

    // 8b. Promo SaaS marketing thread (exercises v0.14.2 Promo Auto-Fold & promo+low guardrail)
    const promoSaas = addThread({
      id: 'promo-saas',
      account: freelance,
      name: 'CloudMetrics Pro',
      email: 'offers@cloudmetrics.example',
      subject: 'Flash Sale: 40% off annual seats — ends tonight!',
      minutesAgo: 620,
      unread: false,
      bulk: false,
      listUnsubscribe: '<https://cloudmetrics.example/unsubscribe?id=promo>',
      body: [
        'Upgrade your workspace today and lock in 40% off annual seats for the next 12 months.',
      ],
    });
    addBrief(promoSaas, {
      kind: 'needsYou', // Intentionally seeded as needsYou to verify promo+low guardrail clamps to fyi!
      ask: 'Limited-time SaaS discount offer',
      want: 'Promotional discount offer from CloudMetrics Pro.',
      deadline: null,
      directions: [],
      task: { title: 'Review CloudMetrics offer', project: null, priority: 'low' },
      event: null,
      label: 'promo',
      importance: 'low',
      noiseConfidence: 0.95,
      needsReplyConfidence: 0.03,
    });

    // 9. Snoozed thread
    const zinePrinter = addThread({
      id: 'zine-quote',
      account: freelance,
      name: 'Pressroom Sydney',
      email: 'quotes@pressroom.example',
      subject: 'Quote: 50 riso zines on 170gsm Munken',
      minutesAgo: 1200,
      unread: false,
      body: ['Quote valid for 14 days: $290 for 50 copies, 2-colour riso cover + saddle stitch.'],
    });
    this.snoozes.set(zinePrinter.key, {
      threadKey: zinePrinter.key,
      until: addLocalDays(today, 2).toISOString(),
      snoozedAt: agoIso(60),
      woke: false,
    });

    // 10. Follow-up thread ("No reply yet")
    const followUpThread = addThread({
      id: 'saltline-invoice',
      account: freelance,
      name: 'Alex Chen',
      email: freelance.email,
      subject: 'Invoice #204 — Saltline summer shoot',
      minutesAgo: 4320,
      unread: false,
      labelIds: ['Label_invoices'],
      body: ['Hi Tessa, attaching Invoice #204 for the Saltline summer photo set. Let me know if you need a PO number added.'],
    });
    followUpThread.messages[0].isFromMe = true;
    followUpThread.messages[0].to = [makeAddr('Tessa Reid', 'tessa@saltline.example')];
    followUpThread.isReplied = true;
    this.followUps.set(followUpThread.key, {
      threadKey: followUpThread.key,
      due: agoIso(15),
      since: agoIso(4320),
    });

    // 10b. Sent six days ago and never answered, and a draft left in Gmail: both only in "Anything left?"
    addThread({
      id: 'sent-saltline',
      account: personal,
      name: 'Alex Chen',
      email: personal.email,
      subject: 'Saltline homepage first look',
      minutesAgo: 60 * 24 * 6,
      unread: false,
      body: ['First pass of the homepage is up on the preview link. Tell me what you think.'],
      target: 'sent',
    }).messages[0].to = [makeAddr('Jonah', 'jonah@saltline.example')];
    const draftSavedAt = agoIso(60 * 24 * 5);
    this.mailboxDrafts = [
      {
        id: `${freelance.id}/draft-tidepool`,
        accountId: freelance.id,
        to: ['Marek Nowak'],
        subject: 'Quote for the Tidepool store page',
        savedAt: draftSavedAt,
        webUrl: 'https://mail.google.com/mail/u/0/#drafts',
        version: String(Math.floor(Date.parse(draftSavedAt) / 1000)),
      },
    ];

    // 11. Archived thread
    addThread({
      id: 'archived-lease',
      account: personal,
      name: 'Harbour Rentals',
      email: 'pm@harbourrentals.example',
      subject: 'Inspection complete — all clear',
      minutesAgo: 6000,
      unread: false,
      body: ['Thanks for having the apartment spotless for Tuesday’s routine inspection.'],
      target: 'archived',
    });

    // Seed parked draft & scheduled send matching DemoData.swift
    this.savedDrafts.replies[nadia.key] = {
      text: 'Hi Nadia,\n\nThursday works great — I will lead with the new oat cleanser post.\n\nCheers,\nAlex',
      replyAll: true,
      files: [],
      answering: nadia.messages[0].id,
      maySent: false,
    };
    const tomorrowMorning = new Date(
      today.getFullYear(),
      today.getMonth(),
      today.getDate() + 1,
      8,
      30,
      0,
      0
    );
    this.scheduledSends = [
      {
        id: 'demo-sched-1',
        sendAt: tomorrowMorning.toISOString(),
        setAt: agoIso(30),
        accountId: freelance.id,
        threadKey: fernhill.key,
        replyAll: true,
        answering: fernhill.messages[0].id,
        to: ['maren@fernhillearlylearning.example'],
        cc: ['priya@fernhillearlylearning.example'],
        bcc: [],
        subject: 'Re: Signage proof v2',
        body: "Hi Maren,\n\nI've compared the proof against the brand swatches and we're good to approve for print.\n\nKind Regards,\nAlex Chen",
        files: [],
        name: 'Maren Holt',
        state: 'waiting',
        reason: null,
        maySent: false,
        newer: false,
      },
    ];

    // Seed Calendars & Events
    const calPersonal: CalendarItem = {
      id: 'primary',
      accountEmail: personal.email,
      title: 'Personal',
      colorHex: '#3b82f6',
      canEdit: true,
      isPrimary: true,
      isSelected: true,
    };
    const calUni: CalendarItem = {
      id: 'uni',
      accountEmail: northfield.email,
      title: 'Northfield Uni',
      colorHex: '#f59e0b',
      canEdit: true,
      isPrimary: false,
      isSelected: true,
    };
    const calFreelance: CalendarItem = {
      id: 'freelance',
      accountEmail: freelance.email,
      title: 'Freelance Studio',
      colorHex: '#8b5cf6',
      canEdit: true,
      isPrimary: false,
      isSelected: true,
    };
    this.calendars = [calPersonal, calUni, calFreelance];

    const monday = firstDayOfWeek(now, 'monday');
    const at = (dayOffset: number, hour: number, min = 0): string =>
      new Date(
        monday.getFullYear(),
        monday.getMonth(),
        monday.getDate() + dayOffset,
        hour,
        min,
        0,
        0
      ).toISOString();

    let calIdx = 0;
    const addEv = (opts: {
      cal: CalendarItem;
      title: string;
      start: string;
      end: string;
      location?: string;
      notes?: string;
      allDay?: boolean;
      recurring?: boolean;
      guests?: number;
      response?: CalendarEvent['myResponse'];
      free?: boolean;
      meet?: string;
    }): void => {
      calIdx += 1;
      const eid = `cal-${calIdx}`;
      const guests = opts.guests ?? 0;
      this.events.push({
        id: `${opts.cal.id}/${eid}`,
        eventId: eid,
        calendarId: opts.cal.id,
        accountEmail: opts.cal.accountEmail,
        title: opts.title,
        start: opts.start,
        end: opts.end,
        isAllDay: Boolean(opts.allDay),
        location: opts.location ?? null,
        notes: opts.notes ?? null,
        webUrl: `https://calendar.example/event/${eid}`,
        isRecurring: Boolean(opts.recurring),
        originalStart: null,
        isFree: Boolean(opts.free),
        guestCount: guests,
        myResponse: opts.response ?? (guests > 0 ? 'accepted' : null),
        meetingUrl: opts.meet ?? null,
        alertMinutes: opts.allDay ? null : 10,
        iCalUid: `${eid}@woozy.example`,
        recurringEventId: opts.recurring ? `series-${opts.cal.id}-${opts.title}` : null,
        canChange: opts.cal.canEdit && guests === 0,
      });
    };

    const todayOffset = Math.round((today.getTime() - monday.getTime()) / 86_400_000);
    for (const wk of [-1, 0, 1]) {
      const sh = wk * 7;
      addEv({ cal: calUni, title: 'Economics lecture', start: at(sh, 10), end: at(sh, 12), location: 'Theatre A', recurring: true });
      addEv({ cal: calUni, title: 'Design studio', start: at(sh + 1, 13), end: at(sh + 1, 16), location: 'Studio 2', recurring: true });
      addEv({ cal: calUni, title: 'Economics tutorial', start: at(sh + 2, 9), end: at(sh + 2, 10, 30), location: 'Room G04', recurring: true });
      addEv({ cal: calPersonal, title: 'Gym', start: at(sh, 7), end: at(sh, 8), recurring: true });
      addEv({ cal: calPersonal, title: 'Gym', start: at(sh + 2, 7), end: at(sh + 2, 8), recurring: true });
      addEv({ cal: calPersonal, title: 'Gym', start: at(sh + 4, 7), end: at(sh + 4, 8), recurring: true });
    }
    // Today events (including an overlap cascade pair 30 min apart!)
    addEv({
      cal: calFreelance,
      title: 'Fernhill rebrand check-in',
      start: at(todayOffset, 10),
      end: at(todayOffset, 11),
      location: 'Google Meet',
      notes: 'Signage proof, colour swatches, next invoice.',
      guests: 2,
      meet: 'https://meet.google.com/fernhill-sync',
    });
    addEv({
      cal: calFreelance,
      title: 'Juniper shot list review',
      start: at(todayOffset, 10, 30),
      end: at(todayOffset, 11, 30),
      location: "Nadia's studio",
    });
    addEv({
      cal: calFreelance,
      title: 'Draft Juniper posts',
      start: at(todayOffset, 14),
      end: at(todayOffset, 16),
    });
    addEv({
      cal: calPersonal,
      title: 'Tidepool playtest with Kofi and Marek',
      start: at(todayOffset + 1, 16),
      end: at(todayOffset + 1, 17, 30),
      notes: 'New map, shop icons.',
      meet: 'https://meet.google.com/piz-uki-test',
    });
    addEv({ cal: calPersonal, title: "Dinner at Jonah's", start: at(4, 18, 30), end: at(4, 21), location: 'Bronte' });
    addEv({ cal: calPersonal, title: 'Surf with Jonah', start: at(5, 6, 30), end: at(5, 8, 30), location: 'Maroubra' });
    addEv({ cal: calFreelance, title: 'Hold for Fernhill follow-up', start: at(1, 15), end: at(1, 16), free: true });
    addEv({ cal: calFreelance, title: 'Fernhill invoice due', start: at(4, 0), end: at(5, 0), allDay: true });

    if (this.scenario === 'crowded') {
      const accounts = [freelance, personal, northfield];
      for (let index = 0; index < CROWD_THREADS; index += 1) {
        const { kind, ...mail } = crowdThread(index);
        const thread = addThread({ ...mail, account: accounts[index % 3] });
        if (kind) {
          addBrief(thread, {
            kind,
            ask: `${mail.subject}, item ${index}`,
            want: `${mail.name} wants a short answer about item ${index}.`,
            deadline: null,
            directions: [],
            task: { title: `Answer ${mail.name}`, project: null, priority: 'medium' },
            event: null,
          });
        }
      }
      const crowdCalendars = [calPersonal, calFreelance, calUni];
      for (const ev of crowdEvents()) {
        const { day, hour, minute, minutes, title, location } = ev;
        addEv({
          cal: crowdCalendars[ev.calendar],
          title,
          start: at(day, hour, minute),
          end: at(day, hour, minute + minutes),
          location,
        });
      }
      this.calendarLoadedFrom = addLocalDays(monday, -28).toISOString();
      this.calendarLoadedTo = addLocalDays(monday, 42).toISOString();
    }

    // Seed Projects, DAG Steps, Loose Tasks & Stickies (matching DemoData.swift)
    const projectSeed: InternalProjectRecord[] = [
      { id: 1, name: 'Robot arm', icon: 'cpu', color: '#3b82f6', status: 'active' },
      { id: 2, name: 'Tidepool game', icon: 'gamecontroller', color: '#10b981', status: 'active' },
      { id: 3, name: 'Fernhill rebrand', icon: 'paintbrush', color: '#8b5cf6', status: 'active' },
      { id: 4, name: 'Site studio', icon: 'graduationcap', color: '#f59e0b', status: 'active' },
      { id: 5, name: 'Kitchen shelves', icon: 'home', color: '#ec4899', status: 'on_hold' },
      { id: 6, name: 'Saltline photos', icon: 'camera', color: '#06b6d4', status: 'done' },
      { id: 7, name: 'Zine fair', icon: 'book', color: '#f97316', status: 'active' },
    ];
    for (const p of projectSeed) this.projects.set(p.id, p);

    const addTask = (t: Partial<InternalTaskRecord> & { id: number; title: string }): void => {
      this.tasks.set(t.id, {
        id: t.id,
        title: t.title,
        status: t.status ?? 'todo',
        priority: t.priority ?? 'medium',
        dueDate: t.dueDate ?? null,
        dueTime: t.dueTime ?? null,
        sortOrder: t.sortOrder ?? 0,
        isIdea: t.isIdea ?? false,
        projectId: t.projectId ?? null,
        after: t.after ?? [],
        section: t.section ?? null,
        estimatedMinutes: t.estimatedMinutes ?? null,
        recurring: t.recurring ?? null,
        description: t.description ?? null,
        originSender: t.originSender ?? null,
        originUrl: t.originUrl ?? null,
        stickyNote: t.stickyNote ?? null,
        archived: false,
        untouchedDays: t.untouchedDays ?? null,
      });
    };

    // Robot arm (multi-column DAG + ideas)
    addTask({ id: 1, title: 'Pick the servos', status: 'done', sortOrder: 0, projectId: 1 });
    addTask({ id: 2, title: 'Order parts', status: 'done', sortOrder: 1, projectId: 1, after: [1] });
    addTask({ id: 3, title: 'Print the base and shoulder', status: 'done', sortOrder: 2, projectId: 1, after: [2] });
    addTask({ id: 4, title: 'Wire the servo driver to the Pi', status: 'in_progress', priority: 'high', sortOrder: 3, projectId: 1, after: [3], section: 'today', stickyNote: 'Check 5V logic level shifter pinout' });
    addTask({ id: 5, title: 'Write the inverse kinematics', sortOrder: 4, projectId: 1, after: [1], untouchedDays: 9 });
    addTask({ id: 6, title: "Calibrate each servo's range", sortOrder: 5, projectId: 1, after: [4] });
    addTask({ id: 7, title: 'First reach test', sortOrder: 6, projectId: 1, after: [6, 5] });
    addTask({ id: 8, title: 'Design the gripper', sortOrder: 7, projectId: 1, after: [9] });
    addTask({ id: 9, title: 'Measure what it should lift', sortOrder: 8, projectId: 1, untouchedDays: 12 });
    addTask({ id: 10, title: 'Pick up a cup and put it down', dueDate: dayStr(12), sortOrder: 9, projectId: 1, after: [7, 8] });
    addTask({ id: 11, title: 'Mount a camera', sortOrder: 10, isIdea: true, projectId: 1 });
    addTask({ id: 12, title: 'Voice control?', sortOrder: 11, isIdea: true, projectId: 1 });

    // Tidepool game (parallel stage of 2 steps!)
    addTask({ id: 20, title: 'Sketch the tide map', status: 'done', sortOrder: 0, projectId: 2 });
    addTask({ id: 21, title: 'Block out the pool level', status: 'done', sortOrder: 1, projectId: 2, after: [20] });
    addTask({ id: 22, title: 'Script the crab chase', sortOrder: 2, projectId: 2, after: [21] });
    addTask({ id: 23, title: 'Make the shell pickups', sortOrder: 3, projectId: 2, after: [21], estimatedMinutes: 45 });
    addTask({ id: 24, title: 'Playtest build', sortOrder: 4, projectId: 2, after: [22, 23] });
    addTask({ id: 25, title: 'Ship the first update', dueDate: dayStr(20), sortOrder: 5, projectId: 2, after: [24] });

    // Fernhill rebrand
    addTask({ id: 30, title: 'Moodboard', status: 'done', sortOrder: 0, projectId: 3 });
    addTask({ id: 31, title: 'Logo sketches', status: 'done', sortOrder: 1, projectId: 3, after: [30] });
    addTask({ id: 32, title: 'Fernhill signage proof', status: 'in_progress', priority: 'high', dueDate: dayStr(0), sortOrder: 2, projectId: 3, after: [31], section: 'today' });
    addTask({ id: 33, title: 'Print the signage', sortOrder: 3, projectId: 3, after: [32] });
    addTask({ id: 34, title: 'Write the brand guide', sortOrder: 4, projectId: 3, after: [31], untouchedDays: 18 });
    addTask({ id: 35, title: 'Hand over the files', sortOrder: 5, projectId: 3, after: [33, 34] });

    // Site studio (depends on loose task #52 -> creates outside stub!)
    addTask({ id: 40, title: 'Visit the site', status: 'done', sortOrder: 0, projectId: 4 });
    addTask({ id: 41, title: 'Site analysis', status: 'in_progress', dueDate: dayStr(3), sortOrder: 1, projectId: 4, after: [40] });
    addTask({ id: 42, title: 'Read the precedent studies', sortOrder: 2, projectId: 4, after: [52] });
    addTask({ id: 43, title: 'Draft the site boards', sortOrder: 3, projectId: 4, after: [41, 42] });
    addTask({ id: 44, title: 'Hand in the boards', priority: 'high', dueDate: dayStr(9), sortOrder: 4, projectId: 4, after: [43] });

    // Kitchen shelves (on hold) & Saltline photos (done)
    addTask({ id: 60, title: 'Measure the wall', status: 'done', sortOrder: 0, projectId: 5 });
    addTask({ id: 61, title: 'Buy the brackets', sortOrder: 1, projectId: 5, after: [60] });
    addTask({ id: 70, title: 'Shoot the Saltline set', status: 'done', sortOrder: 0, projectId: 6 });
    addTask({ id: 71, title: 'Edit and send the photos', status: 'done', sortOrder: 1, projectId: 6, after: [70] });

    // Zine fair (6-step parallel stage card!)
    addTask({ id: 80, title: "Pick the zine's theme", status: 'done', sortOrder: 0, projectId: 7 });
    addTask({ id: 81, title: 'Draw the cover spread', status: 'done', sortOrder: 1, projectId: 7, after: [80] });
    addTask({ id: 82, title: 'Draw the tide map spread', status: 'in_progress', sortOrder: 2, projectId: 7, after: [80] });
    addTask({ id: 83, title: 'Draw the recipe spread', sortOrder: 3, projectId: 7, after: [80] });
    addTask({ id: 84, title: 'Draw the comic spread', sortOrder: 4, projectId: 7, after: [80] });
    addTask({ id: 85, title: 'Draw the interview spread', sortOrder: 5, projectId: 7, after: [80] });
    addTask({ id: 86, title: 'Draw the back page', sortOrder: 6, projectId: 7, after: [80] });
    addTask({ id: 87, title: 'Print and fold 50 copies', dueDate: dayStr(10), sortOrder: 7, projectId: 7, after: [81, 82, 83, 84, 85, 86] });

    // Loose Today tasks
    addTask({ id: 50, title: 'Send Nadia the December drafts', priority: 'high', dueDate: dayStr(0), dueTime: '17:00', sortOrder: 0, section: 'today' });
    addTask({ id: 51, title: 'Economics quiz prep', dueDate: dayStr(0), sortOrder: 1, section: 'today' });
    addTask({ id: 52, title: 'Return library precedent books', dueDate: dayStr(1), sortOrder: 2, section: 'today' });

    // Step labels
    this.stepLabels.set(1, 'Prep');
    this.stepLabels.set(4, 'Electronics');
    for (const id of [81, 82, 83, 84, 85, 86]) this.stepLabels.set(id, 'Spreads');

    // Daily sticky note
    this.dailyStickies.set(dayStr(0), {
      content:
        '- Call studio printer about 170gsm cover\n- Bring USB-C hub to Thursday playtest\n- Confirm December cleanser shots with Nadia',
      updatedAt: now.toISOString(),
    });
  }
}
