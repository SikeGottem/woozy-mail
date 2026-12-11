// Typed v0.14.3 JSON-RPC client adapter, security validators, GitHub Releases updater helper, and in-memory demo fallback for Settings, AI Connections, Native Google OAuth, and FTUE.
import type { BridgeClient } from '../../bridge/client';
import {
  BridgeRpcError,
  RPC_ERROR_CODE,
  type EngineStatus,
  type MailAccount,
  type ReplySnippet,
} from '../../types/models';

// ---------------------------------------------------------------------------
// Wire Types (1:1 with Sources/WoozyMailBridge/AIAndOAuthHandlers.swift & SettingsStore.swift)
// ---------------------------------------------------------------------------

export type AIProviderKind =
  | 'gemini'
  | 'groq'
  | 'jev'
  | 'openAI'
  | 'anthropic'
  | 'openRouter'
  | 'ollama'
  | 'customOpenAI';

export type WritingTonePreset =
  | 'warm-concise'
  | 'direct-crisp'
  | 'friendly-detailed'
  | 'formal-polished'
  | 'custom';

export type V14DraftWriterChoice =
  | 'claudeWhenAvailable'
  | 'codexWhenAvailable'
  | 'geminiWhenAvailable'
  | 'onDeviceOnly';

export type FTUEStepId =
  | 'welcome'
  | 'accounts'
  | 'voice'
  | 'look'
  | 'workspace'
  | 'focus'
  | 'ready';

export interface FTUEStepDescriptor {
  readonly index: number;
  readonly number: number;
  readonly id: FTUEStepId;
  readonly title: string;
  readonly shortTitle: string;
  readonly icon: string;
  readonly subtitle: string;
}

export interface FTUEState {
  readonly completed: boolean;
  readonly currentStep: number;
  readonly currentStepId: FTUEStepId;
  readonly progressFraction: number;
  readonly visitedSteps: readonly number[];
  readonly skippedSteps: readonly number[];
  readonly completedAt: string | null;
  readonly steps: readonly FTUEStepDescriptor[];
}

export interface AIProviderHealthState {
  readonly state: 'healthy' | 'broken' | 'unknown';
  readonly latencyMs: number | null;
  readonly message: string | null;
  readonly updatedAt: string | null;
}

export interface AIHealthAlert {
  readonly id?: string | null;
  readonly providerName: string;
  readonly detail: string;
  readonly fellBackToOnDevice: boolean;
  readonly summary: string;
  readonly timestamp: string;
}

export interface AIHealthGetResult {
  readonly states: Record<string, AIProviderHealthState>;
  readonly activeAlert: AIHealthAlert | null;
  readonly brokenCount: number;
  readonly engine: EngineStatus;
}

export type AIRoleTarget =
  | { readonly kind: 'automatic'; readonly connectionId: null }
  | { readonly kind: 'connection'; readonly connectionId: string };

export interface AISuggestedModel {
  readonly id: string;
  readonly label: string;
  readonly hint: string;
}

export interface AIConnection {
  readonly id: string;
  readonly kind: AIProviderKind;
  readonly name: string;
  readonly tagline: string;
  readonly costBadge: string;
  readonly privacyBadge: string;
  readonly symbolName: string;
  readonly supportsWriting: boolean;
  readonly requiresApiKey: boolean;
  readonly isLocalLoopbackDefault: boolean;
  readonly baseUrl: string;
  readonly defaultBaseUrl: string;
  readonly effectiveBaseUrl: string;
  readonly scannerModel: string;
  readonly writerModel: string;
  readonly enabled: boolean;
  readonly hasApiKey: boolean;
  readonly googleOAuthEmail: string | null;
  readonly isScanner: boolean;
  readonly isWriter: boolean;
  readonly health: AIProviderHealthState;
  readonly suggestedModels: readonly AISuggestedModel[];
}

export interface BuiltInLabelInfo {
  readonly id: string;
  readonly displayName: string;
  readonly symbolName: string;
}

export interface AIRoutingPayload {
  readonly scanner: AIRoleTarget;
  readonly writer: AIRoleTarget;
  readonly draftWriter: V14DraftWriterChoice;
  readonly smartAutoSort: boolean;
  readonly promoAutoFold: boolean;
  readonly includeCrossThreadContext: boolean;
  readonly sentMailVoiceMatching: boolean;
  readonly voiceSampleCount: number;
  readonly customAutoSortLabels: readonly string[];
  readonly builtInLabels: readonly BuiltInLabelInfo[];
}

export interface AIConnectionsListResult {
  readonly connections: readonly AIConnection[];
  readonly routing: AIRoutingPayload;
  readonly geminiOAuth: {
    readonly signedIn: boolean;
    readonly email: string | null;
    readonly clientConfigured: boolean;
  };
}

export interface AIConnectionTestResult {
  readonly ok: boolean;
  readonly id: string;
  readonly model: string;
  readonly latencyMs: number | null;
  readonly reply: string | null;
  readonly error: string | null;
  readonly health: AIProviderHealthState;
}

export interface AISubscriptionStatusItem {
  readonly provider: 'claude' | 'codex' | 'gemini';
  readonly displayName: string;
  readonly subscriptionLabel: string;
  readonly modelTierSummary: string;
  readonly cliName: string;
  readonly status: 'connected' | 'signedOut' | 'notInstalled';
  readonly detail: string | null;
  readonly authMode: 'cli' | 'googleOAuth';
  readonly executablePath: string | null;
  readonly signInCommand: string;
  readonly installCommand: string;
  readonly selected: boolean;
}

export interface AISubscriptionDetectResult {
  readonly subscriptions: readonly AISubscriptionStatusItem[];
  readonly selectedDraftWriter: V14DraftWriterChoice;
  readonly onDevice: {
    readonly available: boolean;
    readonly selected: boolean;
  };
}

export interface AISubscriptionLoginResult {
  readonly started: boolean;
  readonly provider: 'claude' | 'codex' | 'gemini';
  readonly mode: 'googleOAuth' | 'demo' | 'cliCommand' | 'terminalScript';
  readonly status?: string;
  readonly oauth?: GeminiOAuthStartResult;
  readonly command: string;
  readonly installCommand: string;
  readonly installed: boolean;
  readonly executablePath?: string | null;
  readonly argv?: readonly string[];
  readonly scriptPath?: string | null;
}

export interface GmailOAuthStartResult {
  readonly sessionId: string | null;
  readonly status:
    | 'pending'
    | 'waitingBrowser'
    | 'exchangingToken'
    | 'completed'
    | 'declined'
    | 'cancelled'
    | 'timedOut'
    | 'needsClientConfig'
    | 'failed';
  readonly authUrl: string | null;
  readonly clientConfigured: boolean;
  readonly hasUserOverride?: boolean;
  readonly error: string | null;
}

export interface GmailOAuthStatusResult {
  readonly sessionId: string | null;
  readonly status:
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
  readonly authUrl: string | null;
  readonly email: string | null;
  readonly account: MailAccount | null;
  readonly error: string | null;
  readonly clientConfigured: boolean;
  readonly hasUserOverride?: boolean;
  readonly nativeEmails: readonly string[];
  readonly gogInstalled: boolean;
}

export interface GmailSignOutResult {
  readonly signedOut: boolean;
  readonly email: string;
  readonly accountId: string;
  readonly stillInGog: boolean;
  readonly manualRevokeCommand: string | null;
}

export interface GmailListNativeResult {
  readonly clientConfigured: boolean;
  readonly signedInEmails: readonly string[];
  readonly accounts: readonly MailAccount[];
}

export interface GmailImportClientResult {
  readonly imported: boolean;
  readonly reset?: boolean;
  readonly clientId?: string;
  readonly clientConfigured: boolean;
  readonly hasUserOverride?: boolean;
}

export interface GeminiOAuthStartResult {
  readonly sessionId: string | null;
  readonly status:
    | 'pending'
    | 'waitingBrowser'
    | 'exchangingToken'
    | 'completed'
    | 'declined'
    | 'cancelled'
    | 'timedOut'
    | 'needsClientConfig'
    | 'failed';
  readonly authUrl: string | null;
  readonly clientConfigured: boolean;
  readonly hasUserOverride?: boolean;
  readonly error: string | null;
}

export interface GeminiOAuthStatusResult {
  readonly sessionId: string | null;
  readonly status:
    | 'idle'
    | 'connected'
    | 'pending'
    | 'waitingBrowser'
    | 'exchangingToken'
    | 'completed'
    | 'declined'
    | 'cancelled'
    | 'timedOut'
    | 'needsClientConfig'
    | 'failed';
  readonly authUrl: string | null;
  readonly email: string | null;
  readonly signedIn: boolean;
  readonly clientConfigured: boolean;
  readonly error: string | null;
}

export interface WritingToneStarter {
  readonly id: Exclude<WritingTonePreset, 'custom'>;
  readonly title: string;
  readonly icon: string;
  readonly styleText: string;
  readonly sampleCasual: string;
  readonly sampleFormal: string;
}

export interface WritingTonesResult {
  readonly tones: readonly WritingToneStarter[];
  readonly activePreset: WritingTonePreset;
  readonly currentStyle: string;
  readonly casualSignOff: string;
  readonly formalSignOff: string;
}

export interface ServiceStateResult {
  readonly appVersion: string;
  readonly bridgeVersion: string;
  readonly protocolVersion: string;
  readonly platform: string;
  readonly ai: {
    readonly routing: AIRoutingPayload;
    readonly health: AIHealthGetResult;
    readonly activeAlert: AIHealthAlert | null;
    readonly enabledConnectionCount: number;
    readonly activeScannerLabel: string;
    readonly activeWriterLabel: string;
    readonly geminiOAuthEmail: string | null;
  };
  readonly googleOAuth: {
    readonly clientConfigured: boolean;
    readonly nativeEmails: readonly string[];
    readonly gogInstalled: boolean;
  };
  readonly voice: {
    readonly isConfigured: boolean;
    readonly name: string;
    readonly tonePreset: WritingTonePreset;
    readonly sentMailVoiceMatching: boolean;
    readonly voiceSampleCount: number;
    readonly detectedSampleCount: number;
  };
  readonly ftue: FTUEState;
  readonly smartAutoSort: {
    readonly enabled: boolean;
    readonly promoAutoFold: boolean;
    readonly customLabels: readonly string[];
  };
}

export interface UpdaterCheckResult {
  readonly status: 'upToDate' | 'updateAvailable' | 'error';
  readonly currentVersion: string;
  readonly latestVersion: string | null;
  readonly releaseNotesUrl: string | null;
  readonly downloadUrl: string | null;
  readonly publishedAt: string | null;
  readonly error?: string | null;
}

export interface V14ExtendedPreferences {
  readonly smartAutoSort: boolean;
  readonly promoAutoFold: boolean;
  readonly customAutoSortLabels: readonly string[];
  readonly writingTonePreset: WritingTonePreset;
  readonly sentMailVoiceMatching: boolean;
  readonly voiceSampleCount: number;
  readonly includeCrossThreadContext: boolean;
  readonly aiScannerRole: string;
  readonly aiWriterRole: string;
  readonly draftWriter: V14DraftWriterChoice;
  readonly ftueCompleted: boolean;
  readonly ftueStep: number;
}

export const DEFAULT_V14_PREFERENCES: V14ExtendedPreferences = {
  smartAutoSort: true,
  promoAutoFold: true,
  customAutoSortLabels: [],
  writingTonePreset: 'warm-concise',
  sentMailVoiceMatching: true,
  voiceSampleCount: 3,
  includeCrossThreadContext: true,
  aiScannerRole: 'automatic',
  aiWriterRole: 'automatic',
  draftWriter: 'claudeWhenAvailable',
  ftueCompleted: false,
  ftueStep: 0,
};

// ---------------------------------------------------------------------------
// Canonical Provider Metadata & Tone Starters (1:1 with AIConnection.swift & SettingsStore.swift)
// ---------------------------------------------------------------------------

export const BUILT_IN_LABELS: readonly BuiltInLabelInfo[] = [
  { id: 'action', displayName: 'Needs action', symbolName: 'bolt' },
  { id: 'finance', displayName: 'Finance', symbolName: 'creditcard' },
  { id: 'meeting', displayName: 'Meetings', symbolName: 'calendar' },
  { id: 'travel', displayName: 'Travel', symbolName: 'airplane' },
  { id: 'shipping', displayName: 'Delivery', symbolName: 'shippingbox' },
  { id: 'updates', displayName: 'Updates', symbolName: 'bell' },
  { id: 'personal', displayName: 'Personal', symbolName: 'person' },
  { id: 'promo', displayName: 'Promos', symbolName: 'tag' },
];

export const WRITING_TONE_STARTERS: readonly WritingToneStarter[] = [
  {
    id: 'warm-concise',
    title: 'Warm & concise',
    icon: 'sun.max',
    styleText: 'Short, warm, direct sentences. No filler or stiff sign-offs.',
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

export const FTUE_STEP_DESCRIPTORS: readonly FTUEStepDescriptor[] = [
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
    subtitle: 'Connect Gmail, Outlook, iCloud, Fastmail, or IMAP now — or explore Demo Mode.',
  },
  {
    index: 2,
    number: 3,
    id: 'voice',
    title: 'AI & Your Voice',
    shortTitle: 'AI & Voice',
    icon: 'signature',
    subtitle: 'Pick a fast AI sorter & writer, then set your name, tone, and sign-offs.',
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
    subtitle: 'Choose your places, inbox layout, To-Do Bar, and clock basics.',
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
    subtitle: 'Review your setup at a glance, learn Windows shortcuts, and open Woozy Mail.',
  },
];

export interface AIProviderMeta {
  readonly id: string;
  readonly kind: AIProviderKind;
  readonly name: string;
  readonly tagline: string;
  readonly costBadge: string;
  readonly privacyBadge: string;
  readonly symbolName: string;
  readonly supportsWriting: boolean;
  readonly requiresApiKey: boolean;
  readonly isLocalLoopbackDefault: boolean;
  readonly defaultBaseUrl: string;
  readonly defaultScannerModel: string;
  readonly defaultWriterModel: string;
  readonly suggestedModels: readonly AISuggestedModel[];
}

export const AI_PROVIDER_CATALOG: readonly AIProviderMeta[] = [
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
    isLocalLoopbackDefault: false,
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
    id: 'groq',
    kind: 'groq',
    name: 'Groq (Fast Free)',
    tagline: 'Free tier · ~150ms Jev-like speed',
    costBadge: 'Free tier',
    privacyBadge: 'Your API key',
    symbolName: 'hare',
    supportsWriting: true,
    requiresApiKey: true,
    isLocalLoopbackDefault: false,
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
    id: 'jev',
    kind: 'jev',
    name: 'Jev (TypeSafe AI)',
    tagline: 'System 1 sorter · $0.042/1M · calibrated',
    costBadge: '$0.04/1M',
    privacyBadge: 'Sorter only',
    symbolName: 'slider.horizontal.3',
    supportsWriting: false,
    requiresApiKey: true,
    isLocalLoopbackDefault: false,
    defaultBaseUrl: 'https://api.typesafe.ai/v1/systemone',
    defaultScannerModel: 'jev-latest',
    defaultWriterModel: 'jev-latest',
    suggestedModels: [{ id: 'jev-latest', label: 'Jev Latest', hint: '$0.04/1M · calibrated' }],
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
    isLocalLoopbackDefault: false,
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
    tagline: 'Direct Claude API · works on Windows',
    costBadge: 'API key',
    privacyBadge: 'Your API key',
    symbolName: 'wand.and.stars',
    supportsWriting: true,
    requiresApiKey: true,
    isLocalLoopbackDefault: false,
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
    isLocalLoopbackDefault: false,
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
    isLocalLoopbackDefault: true,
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
    tagline: '100% private local OpenAI-compatible server · $0 forever',
    costBadge: '$0 Local',
    privacyBadge: 'Localhost',
    symbolName: 'desktopcomputer',
    supportsWriting: true,
    requiresApiKey: false,
    isLocalLoopbackDefault: true,
    defaultBaseUrl: 'http://127.0.0.1:1234/v1',
    defaultScannerModel: 'local-model',
    defaultWriterModel: 'local-model',
    suggestedModels: [
      { id: 'local-model', label: 'Active LM Studio model', hint: '$0 local server' },
      { id: 'qwen2.5-7b-instruct', label: 'Qwen 2.5 7B', hint: 'Fast local writer' },
    ],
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
    isLocalLoopbackDefault: false,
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

// ---------------------------------------------------------------------------
// Security & Endpoint Validators (SECURITY.md & AIConnection.validatedBaseURL)
// ---------------------------------------------------------------------------

export function isLoopbackHost(host: string): boolean {
  const clean = host.trim().toLowerCase().replace(/^\[|\]$/g, '');
  return clean === 'localhost' || clean === '127.0.0.1' || clean === '::1';
}

export interface AIBaseUrlValidation {
  readonly ok: boolean;
  readonly isLoopback: boolean;
  readonly normalized: string | null;
  readonly error: string | null;
}

/**
 * Mirrors Swift `AIConnection.validatedBaseURL`:
 * - Remote endpoints MUST use `https://`.
 * - Plaintext `http://` is permitted ONLY for loopback (`localhost`, `127.0.0.1`, `[::1]`).
 */
export function validateAIBaseUrl(raw: string): AIBaseUrlValidation {
  const trimmed = raw.trim();
  if (!trimmed) {
    return { ok: false, isLoopback: false, normalized: null, error: 'Enter a base URL.' };
  }
  try {
    const parsed = new URL(trimmed);
    const protocol = parsed.protocol.toLowerCase();
    const host = parsed.hostname.toLowerCase();
    if (!host) {
      return { ok: false, isLoopback: false, normalized: null, error: 'Base URL is missing a host name.' };
    }
    if (parsed.username || parsed.password) {
      return {
        ok: false,
        isLoopback: false,
        normalized: null,
        error: 'Endpoint URLs must not contain embedded credentials (user:pass@). Store API keys in the API Key field.',
      };
    }
    if (parsed.search || parsed.hash) {
      return {
        ok: false,
        isLoopback: false,
        normalized: null,
        error: 'Endpoint URLs must not contain query strings or fragments. Store API keys in the API Key field.',
      };
    }
    const cleanHost = host.replace(/^\[|\]$/g, '');
    if (cleanHost === '0.0.0.0' || cleanHost === '::') {
      return {
        ok: false,
        isLoopback: false,
        normalized: null,
        error: 'Wildcard bind addresses (0.0.0.0 / ::) are not allowed. Use 127.0.0.1 or localhost.',
      };
    }
    const loopback = isLoopbackHost(host);
    if (protocol === 'https:') {
      return {
        ok: true,
        isLoopback: loopback,
        normalized: trimmed.replace(/\/+$/, ''),
        error: null,
      };
    }
    if (protocol === 'http:' && loopback) {
      return {
        ok: true,
        isLoopback: true,
        normalized: trimmed.replace(/\/+$/, ''),
        error: null,
      };
    }
    if (protocol === 'http:') {
      return {
        ok: false,
        isLoopback: false,
        normalized: null,
        error:
          'Remote AI endpoints must use HTTPS. Plaintext http:// is only allowed for localhost, 127.0.0.1, or [::1].',
      };
    }
    return {
      ok: false,
      isLoopback: false,
      normalized: null,
      error: 'Only https:// endpoints (or http:// on localhost) are allowed.',
    };
  } catch {
    return { ok: false, isLoopback: false, normalized: null, error: 'Enter a valid URL (e.g. https://api.groq.com/openai/v1).' };
  }
}

/** Strictly allows only verified `https://accounts.google.com/...` URLs before opening the browser. */
export function safeGoogleOAuthUrl(raw: string | null | undefined): string | null {
  if (!raw) return null;
  try {
    const parsed = new URL(raw);
    if (parsed.protocol === 'https:' && parsed.hostname.toLowerCase() === 'accounts.google.com') {
      return parsed.toString();
    }
    return null;
  } catch {
    return null;
  }
}

export function safeHttpsExternalUrl(raw: string | null | undefined): string | null {
  if (!raw) return null;
  try {
    const parsed = new URL(raw);
    if (parsed.protocol === 'https:') return parsed.toString();
    return null;
  } catch {
    return null;
  }
}

export function openExternalSafe(url: string): boolean {
  const safe = safeHttpsExternalUrl(url);
  if (!safe || typeof window === 'undefined') return false;
  const plat = window.woozy?.platform;
  if (plat && typeof plat !== 'string' && typeof plat.openExternal === 'function') {
    void plat.openExternal(safe).catch(() => {});
    return true;
  }
  if (typeof window.woozy?.openExternal === 'function') {
    void window.woozy.openExternal(safe).catch(() => {});
    return true;
  }
  window.open(safe, '_blank', 'noopener,noreferrer');
  return true;
}

export async function copyTextToClipboard(text: string): Promise<boolean> {
  try {
    if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    // Fall back to execCommand copy below
  }
  try {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand('copy');
    document.body.removeChild(ta);
    return ok;
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------------
// In-Memory v0.14.3 Demo Fallback Store (per BridgeClient — ZERO localStorage!)
// Used ONLY when DemoBridgeAdapter (v0.12) returns -32601 METHOD_NOT_FOUND
// or -32602 Unknown preference key. Live & v0.14.3 Swift bridges bypass this.
// ---------------------------------------------------------------------------

interface DemoOAuthSession {
  readonly sessionId: string;
  readonly purpose: 'gmail' | 'gemini';
  readonly email: string;
  readonly authUrl: string;
  readonly label?: string;
  readonly enableGeminiConnection?: boolean;
  cancelled: boolean;
}

interface DemoV14Store {
  connections: AIConnection[];
  scanner: AIRoleTarget;
  writer: AIRoleTarget;
  draftWriter: V14DraftWriterChoice;
  smartAutoSort: boolean;
  promoAutoFold: boolean;
  includeCrossThreadContext: boolean;
  sentMailVoiceMatching: boolean;
  voiceSampleCount: number;
  customAutoSortLabels: string[];
  writingTonePreset: WritingTonePreset;
  geminiOAuthEmail: string | null;
  googleClientConfigured: boolean;
  nativeGoogleEmails: Set<string>;
  healthStates: Record<string, AIProviderHealthState>;
  activeAlert: AIHealthAlert | null;
  snippets: ReplySnippet[];
  ftue: FTUEState;
  oauthSessions: Map<string, DemoOAuthSession>;
  listeners: Set<() => void>;
}

const demoStores = new WeakMap<BridgeClient, DemoV14Store>();

function makeInitialConnections(): AIConnection[] {
  const nowIso = new Date().toISOString();
  return AI_PROVIDER_CATALOG.filter((m) => m.id !== 'lm-studio').map((meta) => {
    const isGroq = meta.id === 'groq';
    const isGemini = meta.id === 'gemini';
    const enabled = isGroq || isGemini;
    return {
      id: meta.id,
      kind: meta.kind,
      name: meta.name,
      tagline: meta.tagline,
      costBadge: meta.costBadge,
      privacyBadge: meta.privacyBadge,
      symbolName: meta.symbolName,
      supportsWriting: meta.supportsWriting,
      requiresApiKey: meta.requiresApiKey,
      isLocalLoopbackDefault: meta.isLocalLoopbackDefault,
      baseUrl: '',
      defaultBaseUrl: meta.defaultBaseUrl,
      effectiveBaseUrl: meta.defaultBaseUrl,
      scannerModel: meta.defaultScannerModel,
      writerModel: meta.defaultWriterModel,
      enabled,
      hasApiKey: isGroq,
      googleOAuthEmail: isGemini ? 'alex@woozy.example' : null,
      isScanner: isGroq,
      isWriter: isGemini,
      health: isGroq
        ? { state: 'healthy', latencyMs: 138, message: null, updatedAt: nowIso }
        : isGemini
          ? { state: 'healthy', latencyMs: 185, message: null, updatedAt: nowIso }
          : { state: 'unknown', latencyMs: null, message: null, updatedAt: null },
      suggestedModels: meta.suggestedModels,
    };
  });
}

function getDemoV14Store(bridge: BridgeClient): DemoV14Store {
  let store = demoStores.get(bridge);
  if (!store) {
    const nowIso = new Date().toISOString();
    store = {
      connections: makeInitialConnections(),
      scanner: { kind: 'connection', connectionId: 'groq' },
      writer: { kind: 'connection', connectionId: 'gemini' },
      draftWriter: 'claudeWhenAvailable',
      smartAutoSort: true,
      promoAutoFold: true,
      includeCrossThreadContext: true,
      sentMailVoiceMatching: true,
      voiceSampleCount: 3,
      customAutoSortLabels: [],
      writingTonePreset: 'warm-concise',
      geminiOAuthEmail: 'alex@woozy.example',
      googleClientConfigured: true,
      nativeGoogleEmails: new Set(['alex@woozy.example', 'studio@woozy.example']),
      healthStates: {
        groq: { state: 'healthy', latencyMs: 138, message: null, updatedAt: nowIso },
        gemini: { state: 'healthy', latencyMs: 185, message: null, updatedAt: nowIso },
      },
      activeAlert: null,
      snippets: [
        {
          id: 'demo-snip-cal',
          name: 'Share calendar link',
          shortcut: ';cal',
          body: 'Happy to find a slot — here is my calendar link: https://cal.example/alex',
        },
        {
          id: 'demo-snip-gotit',
          name: 'Got it, on it',
          shortcut: ';gotit',
          body: "Got it, thanks! I'll follow up shortly with next steps.",
        },
      ],
      ftue: {
        completed: true,
        currentStep: 0,
        currentStepId: 'welcome',
        progressFraction: 1 / 7,
        visitedSteps: [0],
        skippedSteps: [],
        completedAt: nowIso,
        steps: FTUE_STEP_DESCRIPTORS,
      },
      oauthSessions: new Map(),
      listeners: new Set(),
    };
    demoStores.set(bridge, store);
  }
  return store;
}

function notifyDemoStore(store: DemoV14Store): void {
  for (const fn of store.listeners) {
    try {
      fn();
    } catch {
      // Isolate listener errors
    }
  }
}

export function subscribeDemoV14Store(bridge: BridgeClient, listener: () => void): () => void {
  const store = getDemoV14Store(bridge);
  store.listeners.add(listener);
  return () => {
    store.listeners.delete(listener);
  };
}

function isMethodMissingError(err: unknown): boolean {
  if (err instanceof BridgeRpcError && err.code === RPC_ERROR_CODE.METHOD_NOT_FOUND) {
    return true;
  }
  if (err && typeof err === 'object') {
    const code = (err as { code?: unknown }).code;
    if (code === RPC_ERROR_CODE.METHOD_NOT_FOUND) return true;
    const msg = String((err as { message?: unknown }).message ?? '').toLowerCase();
    if (msg.includes('method not found') || msg.includes('unknown rpc method')) return true;
  }
  return false;
}

function isUnknownPrefError(err: unknown): boolean {
  if (err instanceof BridgeRpcError && err.code === RPC_ERROR_CODE.INVALID_PARAMS) {
    return /unknown preference key|invalid value for preference/i.test(err.message);
  }
  return false;
}

function buildDemoRouting(store: DemoV14Store): AIRoutingPayload {
  return {
    scanner: store.scanner,
    writer: store.writer,
    draftWriter: store.draftWriter,
    smartAutoSort: store.smartAutoSort,
    promoAutoFold: store.promoAutoFold,
    includeCrossThreadContext: store.includeCrossThreadContext,
    sentMailVoiceMatching: store.sentMailVoiceMatching,
    voiceSampleCount: store.voiceSampleCount,
    customAutoSortLabels: [...store.customAutoSortLabels],
    builtInLabels: BUILT_IN_LABELS,
  };
}

function syncDemoConnectionFlags(store: DemoV14Store): AIConnection[] {
  return store.connections.map((c) => ({
    ...c,
    googleOAuthEmail: c.kind === 'gemini' ? store.geminiOAuthEmail : null,
    isScanner: store.scanner.kind === 'connection' && store.scanner.connectionId === c.id,
    isWriter: store.writer.kind === 'connection' && store.writer.connectionId === c.id,
    health: store.healthStates[c.id] ?? c.health,
  }));
}

function normalizeSnippetShortcut(raw: string): string {
  const cleaned = raw.trim().toLowerCase().replace(/^;+/, '').replace(/\s+/g, '');
  return cleaned ? `;${cleaned}` : '';
}

function buildFTUEState(
  completed: boolean,
  stepIdx: number,
  visited: number[],
  skipped: number[],
  completedAt: string | null
): FTUEState {
  const clamped = Math.max(0, Math.min(FTUE_STEP_DESCRIPTORS.length - 1, stepIdx));
  const desc = FTUE_STEP_DESCRIPTORS[clamped] ?? FTUE_STEP_DESCRIPTORS[0];
  const mergedVisited = Array.from(new Set([...visited, clamped])).sort((a, b) => a - b);
  return {
    completed,
    currentStep: clamped,
    currentStepId: desc.id,
    progressFraction: (clamped + 1) / FTUE_STEP_DESCRIPTORS.length,
    visitedSteps: mergedVisited,
    skippedSteps: Array.from(new Set(skipped)).sort((a, b) => a - b),
    completedAt,
    steps: FTUE_STEP_DESCRIPTORS,
  };
}

// ---------------------------------------------------------------------------
// Public v0.14.3 Bridge Operations
// ---------------------------------------------------------------------------

export async function rpcAIConnectionsList(bridge: BridgeClient): Promise<AIConnectionsListResult> {
  try {
    return await bridge.rpc<AIConnectionsListResult>('ai.connections.list');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    return {
      connections: syncDemoConnectionFlags(store),
      routing: buildDemoRouting(store),
      geminiOAuth: {
        signedIn: store.geminiOAuthEmail !== null,
        email: store.geminiOAuthEmail,
        clientConfigured: store.googleClientConfigured,
      },
    };
  }
}

export async function rpcAIConnectionsSave(
  bridge: BridgeClient,
  params: {
    id?: string;
    kind: AIProviderKind | 'lm-studio';
    name?: string;
    baseUrl?: string;
    scannerModel?: string;
    writerModel?: string;
    enabled?: boolean;
    apiKey?: string;
    clearApiKey?: boolean;
  }
): Promise<{ saved: boolean; connection: AIConnection; routing: AIRoutingPayload }> {
  // Defense-in-depth: validate base URL client-side before sending over IPC/RPC.
  const meta =
    AI_PROVIDER_CATALOG.find((m) => m.id === (params.id ?? params.kind)) ??
    AI_PROVIDER_CATALOG.find((m) => m.kind === params.kind) ??
    AI_PROVIDER_CATALOG[0];
  const effectiveUrl = (params.baseUrl?.trim() || meta.defaultBaseUrl).trim();
  const check = validateAIBaseUrl(effectiveUrl);
  if (!check.ok) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.SAFETY_VIOLATION,
      check.error ?? 'AI endpoints must use HTTPS (or loopback HTTP).',
      { errorType: 'SAFETY_VIOLATION' }
    );
  }

  try {
    return await bridge.rpc<{ saved: boolean; connection: AIConnection; routing: AIRoutingPayload }>(
      'ai.connections.save',
      params as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const id = params.id?.trim() || (params.kind === 'lm-studio' ? 'lm-studio' : meta.id);
    const resolvedKind: AIProviderKind = params.kind === 'lm-studio' ? 'customOpenAI' : params.kind;
    const existing = store.connections.find((c) => c.id === id);
    const nextHasKey = params.clearApiKey
      ? false
      : params.apiKey && params.apiKey.trim().length > 0
        ? true
        : (existing?.hasApiKey ?? false);
    const enabled = params.enabled ?? existing?.enabled ?? true;
    const updated: AIConnection = {
      id,
      kind: resolvedKind,
      name: params.name?.trim() || existing?.name || meta.name,
      tagline: meta.tagline,
      costBadge: meta.costBadge,
      privacyBadge: meta.privacyBadge,
      symbolName: meta.symbolName,
      supportsWriting: resolvedKind !== 'jev',
      requiresApiKey: meta.requiresApiKey,
      isLocalLoopbackDefault: meta.isLocalLoopbackDefault,
      baseUrl: params.baseUrl?.trim() ?? existing?.baseUrl ?? (id === 'lm-studio' ? meta.defaultBaseUrl : ''),
      defaultBaseUrl: meta.defaultBaseUrl,
      effectiveBaseUrl: check.normalized ?? meta.defaultBaseUrl,
      scannerModel: params.scannerModel?.trim() || existing?.scannerModel || meta.defaultScannerModel,
      writerModel: params.writerModel?.trim() || existing?.writerModel || meta.defaultWriterModel,
      enabled,
      hasApiKey: nextHasKey,
      googleOAuthEmail: resolvedKind === 'gemini' ? store.geminiOAuthEmail : null,
      isScanner: false,
      isWriter: false,
      health: existing?.health ?? { state: 'unknown', latencyMs: null, message: null, updatedAt: null },
      suggestedModels: meta.suggestedModels,
    };

    const idx = store.connections.findIndex((c) => c.id === id);
    if (idx >= 0) store.connections[idx] = updated;
    else store.connections.push(updated);

    if (!enabled) {
      if (store.scanner.kind === 'connection' && store.scanner.connectionId === id) {
        store.scanner = { kind: 'automatic', connectionId: null };
      }
      if (store.writer.kind === 'connection' && store.writer.connectionId === id) {
        store.writer = { kind: 'automatic', connectionId: null };
      }
    }
    notifyDemoStore(store);
    const synced = syncDemoConnectionFlags(store).find((c) => c.id === id) ?? updated;
    return { saved: true, connection: synced, routing: buildDemoRouting(store) };
  }
}

export async function rpcAIConnectionsDelete(
  bridge: BridgeClient,
  id: string,
  clearApiKey = true
): Promise<{ deleted: boolean; id: string; resetToDefaultSlot: boolean; routing: AIRoutingPayload }> {
  try {
    return await bridge.rpc('ai.connections.delete', { id, clearApiKey });
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const builtIn = AI_PROVIDER_CATALOG.find((m) => m.id === id && m.id !== 'lm-studio');
    if (builtIn) {
      store.connections = store.connections.map((c) =>
        c.id === id
          ? {
              ...c,
              enabled: false,
              hasApiKey: clearApiKey ? false : c.hasApiKey,
              baseUrl: '',
              effectiveBaseUrl: builtIn.defaultBaseUrl,
              scannerModel: builtIn.defaultScannerModel,
              writerModel: builtIn.defaultWriterModel,
              health: { state: 'unknown', latencyMs: null, message: null, updatedAt: null },
            }
          : c
      );
    } else {
      store.connections = store.connections.filter((c) => c.id !== id);
    }
    delete store.healthStates[id];
    if (store.scanner.kind === 'connection' && store.scanner.connectionId === id) {
      store.scanner = { kind: 'automatic', connectionId: null };
    }
    if (store.writer.kind === 'connection' && store.writer.connectionId === id) {
      store.writer = { kind: 'automatic', connectionId: null };
    }
    notifyDemoStore(store);
    return { deleted: true, id, resetToDefaultSlot: Boolean(builtIn), routing: buildDemoRouting(store) };
  }
}

export async function rpcAIConnectionsTest(
  bridge: BridgeClient,
  params: {
    id: string;
    kind?: AIProviderKind;
    baseUrl?: string;
    scannerModel?: string;
    writerModel?: string;
    apiKey?: string;
    useWriterModel?: boolean;
    recordHealth?: boolean;
  }
): Promise<AIConnectionTestResult> {
  if (params.baseUrl && params.baseUrl.trim().length > 0) {
    const check = validateAIBaseUrl(params.baseUrl);
    if (!check.ok) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        check.error ?? 'AI endpoints must use HTTPS (or loopback HTTP).',
        { errorType: 'SAFETY_VIOLATION' }
      );
    }
  }
  try {
    return await bridge.rpc<AIConnectionTestResult>(
      'ai.connections.test',
      params as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const conn = store.connections.find((c) => c.id === params.id);
    const meta =
      AI_PROVIDER_CATALOG.find((m) => m.id === params.id) ??
      AI_PROVIDER_CATALOG.find((m) => m.kind === (params.kind ?? conn?.kind)) ??
      AI_PROVIDER_CATALOG[0];
    const model = params.useWriterModel
      ? (params.writerModel || conn?.writerModel || meta.defaultWriterModel)
      : (params.scannerModel || conn?.scannerModel || meta.defaultScannerModel);
    const effectiveUrl = params.baseUrl?.trim() || conn?.effectiveBaseUrl || meta.defaultBaseUrl;
    const nowIso = new Date().toISOString();

    if (params.apiKey === 'invalid' || effectiveUrl.toLowerCase().includes('fail')) {
      const errorMsg = 'Authentication failed (HTTP 401): invalid API key.';
      const health: AIProviderHealthState = {
        state: 'broken',
        latencyMs: null,
        message: errorMsg,
        updatedAt: nowIso,
      };
      if (params.recordHealth !== false) {
        store.healthStates[params.id] = health;
        store.activeAlert = {
          id: params.id,
          providerName: conn?.name ?? meta.name,
          detail: errorMsg,
          fellBackToOnDevice: true,
          summary: `${conn?.name ?? meta.name} failed (${errorMsg}) — fell back to built-in mode.`,
          timestamp: nowIso,
        };
      }
      notifyDemoStore(store);
      return { ok: false, id: params.id, model, latencyMs: null, reply: null, error: errorMsg, health };
    }

    const latencyMap: Record<AIProviderKind, number> = {
      jev: 46,
      groq: 138,
      ollama: 92,
      gemini: 185,
      openAI: 240,
      anthropic: 310,
      openRouter: 265,
      customOpenAI: 110,
    };
    const kind = conn?.kind ?? params.kind ?? meta.kind;
    const latencyMs = latencyMap[kind] ?? 150;
    const reply = kind === 'jev' ? 'System 1 ready (Action)' : 'OK';
    const health: AIProviderHealthState = {
      state: 'healthy',
      latencyMs,
      message: null,
      updatedAt: nowIso,
    };
    store.healthStates[params.id] = health;
    if (store.activeAlert?.providerName === (conn?.name ?? meta.name)) {
      store.activeAlert = null;
    }
    notifyDemoStore(store);
    return { ok: true, id: params.id, model, latencyMs, reply, error: null, health };
  }
}

export async function rpcAIRoutingGet(bridge: BridgeClient): Promise<AIRoutingPayload> {
  try {
    return await bridge.rpc<AIRoutingPayload>('ai.routing.get');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    return buildDemoRouting(getDemoV14Store(bridge));
  }
}

export async function rpcAIRoutingSet(
  bridge: BridgeClient,
  params: {
    scanner?: 'automatic' | string | AIRoleTarget | null;
    writer?: 'automatic' | string | AIRoleTarget | null;
    draftWriter?: V14DraftWriterChoice;
    smartAutoSort?: boolean;
    promoAutoFold?: boolean;
    includeCrossThreadContext?: boolean;
    sentMailVoiceMatching?: boolean;
    voiceSampleCount?: number;
    customAutoSortLabels?: readonly string[];
    rebriefIfScannerChanged?: boolean;
  }
): Promise<AIRoutingPayload> {
  try {
    return await bridge.rpc<AIRoutingPayload>('ai.routing.set', params as Record<string, unknown>);
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);

    const resolveTarget = (
      raw: 'automatic' | string | AIRoleTarget | null,
      requireWriter: boolean
    ): AIRoleTarget => {
      if (raw === null || raw === 'automatic' || raw === '' || raw === '__auto__') {
        return { kind: 'automatic', connectionId: null };
      }
      const cid = typeof raw === 'string' ? raw : raw.kind === 'connection' ? raw.connectionId : null;
      if (!cid) return { kind: 'automatic', connectionId: null };
      const conn = store.connections.find((c) => c.id === cid);
      if (!conn || !conn.enabled) {
        throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, `Enable '${cid}' before assigning it to a role.`);
      }
      if (requireWriter && !conn.supportsWriting) {
        throw new BridgeRpcError(
          RPC_ERROR_CODE.INVALID_PARAMS,
          `${conn.name} is a scanner-only sorter and cannot be assigned as the reply writer.`
        );
      }
      return { kind: 'connection', connectionId: conn.id };
    };

    if (params.scanner !== undefined) store.scanner = resolveTarget(params.scanner, false);
    if (params.writer !== undefined) store.writer = resolveTarget(params.writer, true);
    if (params.draftWriter !== undefined) store.draftWriter = params.draftWriter;
    if (params.smartAutoSort !== undefined) store.smartAutoSort = params.smartAutoSort;
    if (params.promoAutoFold !== undefined) store.promoAutoFold = params.promoAutoFold;
    if (params.includeCrossThreadContext !== undefined) {
      store.includeCrossThreadContext = params.includeCrossThreadContext;
    }
    if (params.sentMailVoiceMatching !== undefined) {
      store.sentMailVoiceMatching = params.sentMailVoiceMatching;
    }
    if (params.voiceSampleCount !== undefined) {
      store.voiceSampleCount = Math.max(0, Math.min(5, params.voiceSampleCount));
    }
    if (params.customAutoSortLabels !== undefined) {
      store.customAutoSortLabels = [...params.customAutoSortLabels];
    }
    notifyDemoStore(store);
    return buildDemoRouting(store);
  }
}

export async function rpcAIHealthGet(bridge: BridgeClient): Promise<AIHealthGetResult> {
  try {
    return await bridge.rpc<AIHealthGetResult>('ai.health.get');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const brokenCount = Object.values(store.healthStates).filter((h) => h.state === 'broken').length;
    return {
      states: { ...store.healthStates },
      activeAlert: store.activeAlert,
      brokenCount,
      engine: { state: 'ready' },
    };
  }
}

export async function rpcAIHealthDismiss(
  bridge: BridgeClient,
  id?: string
): Promise<{ dismissed: boolean; health: AIHealthGetResult }> {
  try {
    return await bridge.rpc('ai.health.dismiss', id ? { id } : {});
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    if (id) delete store.healthStates[id];
    store.activeAlert = null;
    notifyDemoStore(store);
    return { dismissed: true, health: await rpcAIHealthGet(bridge) };
  }
}

export async function rpcAISubscriptionsDetect(
  bridge: BridgeClient
): Promise<AISubscriptionDetectResult> {
  try {
    return await bridge.rpc<AISubscriptionDetectResult>('ai.subscriptions.detect');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    return {
      subscriptions: [
        {
          provider: 'claude',
          displayName: 'Claude',
          subscriptionLabel: 'Claude Pro / Max',
          modelTierSummary: 'Claude Sonnet & Haiku via Claude Code CLI',
          cliName: 'claude',
          status: 'connected',
          detail: 'Claude Pro',
          authMode: 'cli',
          executablePath: 'C:\\Users\\demo\\.local\\bin\\claude.exe',
          signInCommand: 'claude auth login',
          installCommand: 'irm https://claude.ai/install.ps1 | iex',
          selected: store.draftWriter === 'claudeWhenAvailable',
        },
        {
          provider: 'codex',
          displayName: 'ChatGPT',
          subscriptionLabel: 'ChatGPT Plus / Pro',
          modelTierSummary: 'GPT-5 / Codex via OpenAI Codex CLI',
          cliName: 'codex',
          status: 'connected',
          detail: 'ChatGPT Plus',
          authMode: 'cli',
          executablePath: 'C:\\Users\\demo\\AppData\\Roaming\\npm\\codex.cmd',
          signInCommand: 'codex login',
          installCommand: 'npm install -g @openai/codex',
          selected: store.draftWriter === 'codexWhenAvailable',
        },
        {
          provider: 'gemini',
          displayName: 'Gemini',
          subscriptionLabel: 'Google Account (1M context)',
          modelTierSummary: 'Gemini 2.5 Flash & Pro via Google OAuth',
          cliName: 'gemini',
          status: store.geminiOAuthEmail ? 'connected' : 'signedOut',
          detail: store.geminiOAuthEmail,
          authMode: 'googleOAuth',
          executablePath: null,
          signInCommand: 'gemini',
          installCommand: 'npm install -g @google/gemini-cli',
          selected: store.draftWriter === 'geminiWhenAvailable',
        },
      ],
      selectedDraftWriter: store.draftWriter,
      onDevice: {
        available: true,
        selected: store.draftWriter === 'onDeviceOnly',
      },
    };
  }
}

export async function rpcAISubscriptionsLogin(
  bridge: BridgeClient,
  params: {
    provider: 'claude' | 'codex' | 'gemini';
    selectAsWriter?: boolean;
    loginHint?: string;
    enableConnection?: boolean;
  }
): Promise<AISubscriptionLoginResult> {
  try {
    return await bridge.rpc<AISubscriptionLoginResult>(
      'ai.subscriptions.login',
      params as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    if (params.selectAsWriter !== false) {
      store.draftWriter =
        params.provider === 'claude'
          ? 'claudeWhenAvailable'
          : params.provider === 'codex'
            ? 'codexWhenAvailable'
            : 'geminiWhenAvailable';
      notifyDemoStore(store);
    }
    if (params.provider === 'gemini') {
      const oauth = await rpcGeminiStartOAuth(bridge, {
        loginHint: params.loginHint,
        enableConnection: params.enableConnection ?? true,
      });
      return {
        started: true,
        provider: 'gemini',
        mode: 'googleOAuth',
        oauth,
        command: 'gemini',
        installCommand: 'npm install -g @google/gemini-cli',
        installed: false,
      };
    }
    return {
      started: true,
      provider: params.provider,
      mode: 'cliCommand',
      status: 'connected',
      command: params.provider === 'claude' ? 'claude auth login' : 'codex login',
      installCommand:
        params.provider === 'claude'
          ? 'irm https://claude.ai/install.ps1 | iex'
          : 'npm install -g @openai/codex',
      installed: true,
      executablePath:
        params.provider === 'claude'
          ? 'C:\\Users\\demo\\.local\\bin\\claude.exe'
          : 'C:\\Users\\demo\\AppData\\Roaming\\npm\\codex.cmd',
      argv: params.provider === 'claude' ? ['auth', 'login'] : ['login'],
      scriptPath: null,
    };
  }
}

export async function rpcGeminiStartOAuth(
  bridge: BridgeClient,
  params?: { loginHint?: string; enableConnection?: boolean }
): Promise<GeminiOAuthStartResult> {
  try {
    return await bridge.rpc<GeminiOAuthStartResult>(
      'ai.connections.startGoogleGeminiOAuth',
      (params ?? {}) as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    if (!store.googleClientConfigured) {
      return {
        sessionId: null,
        status: 'needsClientConfig',
        authUrl: null,
        clientConfigured: false,
        error: 'No Google OAuth client is configured yet.',
      };
    }
    const sid = `gem-oauth-${Math.random().toString(36).slice(2, 10)}`;
    const email = (params?.loginHint?.trim() || 'alex@woozy.example').toLowerCase();
    const authUrl = `https://accounts.google.com/o/oauth2/v2/auth?client_id=demo.apps.googleusercontent.com&redirect_uri=http%3A%2F%2F127.0.0.1%3A49153%2Fcallback&response_type=code&scope=cloud-platform+userinfo.email&state=${sid}`;
    store.oauthSessions.set(sid, {
      sessionId: sid,
      purpose: 'gemini',
      email,
      authUrl,
      enableGeminiConnection: params?.enableConnection ?? true,
      cancelled: false,
    });
    return {
      sessionId: sid,
      status: 'waitingBrowser',
      authUrl,
      clientConfigured: true,
      error: null,
    };
  }
}

export async function rpcGeminiOAuthStatus(
  bridge: BridgeClient,
  params?: { sessionId?: string; cancel?: boolean }
): Promise<GeminiOAuthStatusResult> {
  try {
    return await bridge.rpc<GeminiOAuthStatusResult>(
      'ai.connections.googleGeminiOAuthStatus',
      (params ?? {}) as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    if (params?.sessionId) {
      const sess = store.oauthSessions.get(params.sessionId);
      if (!sess || sess.purpose !== 'gemini') {
        return {
          sessionId: params.sessionId,
          status: 'cancelled',
          authUrl: null,
          email: store.geminiOAuthEmail,
          signedIn: store.geminiOAuthEmail !== null,
          clientConfigured: store.googleClientConfigured,
          error: null,
        };
      }
      if (params.cancel) {
        sess.cancelled = true;
        store.oauthSessions.delete(params.sessionId);
        return {
          sessionId: params.sessionId,
          status: 'cancelled',
          authUrl: null,
          email: store.geminiOAuthEmail,
          signedIn: store.geminiOAuthEmail !== null,
          clientConfigured: store.googleClientConfigured,
          error: null,
        };
      }
      store.oauthSessions.delete(params.sessionId);
      store.geminiOAuthEmail = sess.email;
      if (sess.enableGeminiConnection !== false) {
        store.connections = store.connections.map((c) =>
          c.kind === 'gemini' ? { ...c, enabled: true, googleOAuthEmail: sess.email } : c
        );
      }
      notifyDemoStore(store);
      return {
        sessionId: params.sessionId,
        status: 'completed',
        authUrl: sess.authUrl,
        email: sess.email,
        signedIn: true,
        clientConfigured: true,
        error: null,
      };
    }
    return {
      sessionId: null,
      status: store.geminiOAuthEmail ? 'connected' : 'idle',
      authUrl: null,
      email: store.geminiOAuthEmail,
      signedIn: store.geminiOAuthEmail !== null,
      clientConfigured: store.googleClientConfigured,
      error: null,
    };
  }
}

export async function rpcGeminiSignOut(
  bridge: BridgeClient
): Promise<{ signedOut: boolean; email: null }> {
  try {
    return await bridge.rpc('ai.connections.signOutGoogleGemini');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    store.geminiOAuthEmail = null;
    delete store.healthStates.gemini;
    notifyDemoStore(store);
    return { signedOut: true, email: null };
  }
}

// ---------------------------------------------------------------------------
// Native Google OAuth Accounts RPCs (`accounts.gmail.*`)
// ---------------------------------------------------------------------------

export async function rpcGmailStartOAuth(
  bridge: BridgeClient,
  params?: { loginHint?: string; label?: string; colorIndex?: number }
): Promise<GmailOAuthStartResult> {
  try {
    return await bridge.rpc<GmailOAuthStartResult>(
      'accounts.gmail.startOAuth',
      (params ?? {}) as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    if (!store.googleClientConfigured) {
      return {
        sessionId: null,
        status: 'needsClientConfig',
        authUrl: null,
        clientConfigured: false,
        error: 'No Google OAuth client configuration found.',
      };
    }
    const sid = `goauth-${Math.random().toString(36).slice(2, 10)}`;
    const email = (params?.loginHint?.trim() || 'demo-google@woozy.example').toLowerCase();
    const authUrl = `https://accounts.google.com/o/oauth2/v2/auth?client_id=demo.apps.googleusercontent.com&redirect_uri=http%3A%2F%2F127.0.0.1%3A49152%2Fcallback&response_type=code&scope=gmail.modify+calendar+userinfo.email&state=${sid}`;
    store.oauthSessions.set(sid, {
      sessionId: sid,
      purpose: 'gmail',
      email,
      authUrl,
      label: params?.label,
      cancelled: false,
    });
    return {
      sessionId: sid,
      status: 'waitingBrowser',
      authUrl,
      clientConfigured: true,
      error: null,
    };
  }
}

export async function rpcGmailOAuthStatus(
  bridge: BridgeClient,
  params?: { sessionId?: string; cancel?: boolean }
): Promise<GmailOAuthStatusResult> {
  try {
    return await bridge.rpc<GmailOAuthStatusResult>(
      'accounts.gmail.oauthStatus',
      (params ?? {}) as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    if (params?.sessionId) {
      const sess = store.oauthSessions.get(params.sessionId);
      if (!sess || sess.purpose !== 'gmail') {
        return {
          sessionId: params.sessionId,
          status: 'cancelled',
          authUrl: null,
          email: null,
          account: null,
          error: null,
          clientConfigured: store.googleClientConfigured,
          nativeEmails: Array.from(store.nativeGoogleEmails).sort(),
          gogInstalled: true,
        };
      }
      if (params.cancel) {
        sess.cancelled = true;
        store.oauthSessions.delete(params.sessionId);
        return {
          sessionId: params.sessionId,
          status: 'cancelled',
          authUrl: null,
          email: null,
          account: null,
          error: null,
          clientConfigured: store.googleClientConfigured,
          nativeEmails: Array.from(store.nativeGoogleEmails).sort(),
          gogInstalled: true,
        };
      }
      store.oauthSessions.delete(params.sessionId);
      store.nativeGoogleEmails.add(sess.email);
      // Register account inside DemoBridgeAdapter if not already present so UI list reflects it immediately!
      let acct: MailAccount = {
        id: sess.email,
        email: sess.email,
        kind: 'gmail',
        label: sess.label?.trim() || 'Gmail',
        colorIndex: 3,
      };
      try {
        const added = await bridge.accounts.addGmail({ email: sess.email, label: acct.label });
        if (added?.account) acct = added.account;
      } catch {
        // Account may already exist in DemoBridgeAdapter
      }
      notifyDemoStore(store);
      return {
        sessionId: params.sessionId,
        status: 'completed',
        authUrl: sess.authUrl,
        email: sess.email,
        account: acct,
        error: null,
        clientConfigured: store.googleClientConfigured,
        nativeEmails: Array.from(store.nativeGoogleEmails).sort(),
        gogInstalled: true,
      };
    }
    return {
      sessionId: null,
      status: 'idle',
      authUrl: null,
      email: null,
      account: null,
      error: null,
      clientConfigured: store.googleClientConfigured,
      nativeEmails: Array.from(store.nativeGoogleEmails).sort(),
      gogInstalled: true,
    };
  }
}

export async function rpcGmailSignOut(
  bridge: BridgeClient,
  params: { email?: string; accountId?: string }
): Promise<GmailSignOutResult> {
  try {
    return await bridge.rpc<GmailSignOutResult>(
      'accounts.gmail.signOut',
      params as Record<string, unknown>
    );
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const target = (params.email ?? params.accountId ?? '').toLowerCase();
    store.nativeGoogleEmails.delete(target);
    try {
      await bridge.accounts.remove(target);
    } catch {
      // Ignore if already removed
    }
    notifyDemoStore(store);
    return {
      signedOut: true,
      email: target,
      accountId: target,
      stillInGog: false,
      manualRevokeCommand: null,
    };
  }
}

export async function rpcGmailListNative(bridge: BridgeClient): Promise<GmailListNativeResult> {
  try {
    return await bridge.rpc<GmailListNativeResult>('accounts.gmail.listNative');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    return {
      clientConfigured: store.googleClientConfigured,
      signedInEmails: Array.from(store.nativeGoogleEmails).sort(),
      accounts: [],
    };
  }
}

const GOOGLE_CLIENT_ID_SUFFIX = '.apps.googleusercontent.com';
const PLACEHOLDER_CLIENT_PREFIXES = [
  'your_',
  'your-',
  'replace',
  'example',
  'placeholder',
  'client_id',
  'client-id',
];

function validateGoogleDesktopOAuthJson(rawJson: string): { clientId: string; clientSecret: string } {
  const cleaned = rawJson.replace(/^\uFEFF/, '');
  let parsed: unknown;
  try {
    parsed = JSON.parse(cleaned);
  } catch {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      "That file isn't valid JSON. Download a Desktop app OAuth 2.0 Client JSON from Google Cloud Console."
    );
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      "That file isn't valid JSON. Download a Desktop app OAuth 2.0 Client JSON from Google Cloud Console."
    );
  }
  const root = parsed as Record<string, unknown>;
  let body: Record<string, unknown>;
  if (root.installed && typeof root.installed === 'object' && !Array.isArray(root.installed)) {
    body = root.installed as Record<string, unknown>;
  } else if (root.web && typeof root.web === 'object') {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      'This is a Web application OAuth client JSON. Create a Desktop app OAuth 2.0 Client ID in Google Cloud Console instead (Web clients fail with redirect_uri_mismatch on local sign-in).'
    );
  } else {
    body = root;
  }

  const cid = typeof body.client_id === 'string' ? body.client_id.trim() : '';
  const secret = typeof body.client_secret === 'string' ? body.client_secret.trim() : '';
  if (!cid.endsWith(GOOGLE_CLIENT_ID_SUFFIX) || cid.length <= GOOGLE_CLIENT_ID_SUFFIX.length) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      'That JSON has an invalid Google OAuth client_id (expected a Desktop client ID ending in .apps.googleusercontent.com).'
    );
  }
  const prefix = cid.slice(0, -GOOGLE_CLIENT_ID_SUFFIX.length);
  const lowerPrefix = prefix.toLowerCase();
  if (
    !/^[A-Za-z0-9._-]+$/.test(prefix) ||
    prefix.startsWith('.') ||
    prefix.endsWith('.') ||
    prefix.includes('..') ||
    PLACEHOLDER_CLIENT_PREFIXES.some((p) => lowerPrefix.startsWith(p))
  ) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      'That JSON has an invalid or placeholder Google OAuth client_id.'
    );
  }
  const lowerSecret = secret.toLowerCase();
  if (
    !secret ||
    /\s/.test(secret) ||
    lowerSecret === '...' ||
    lowerSecret === 'your_client_secret' ||
    lowerSecret === 'client_secret' ||
    lowerSecret === 'placeholder' ||
    lowerSecret.startsWith('your_') ||
    lowerSecret.startsWith('replace')
  ) {
    throw new BridgeRpcError(
      RPC_ERROR_CODE.INVALID_PARAMS,
      'That JSON is missing client_secret. Google requires both client_id and client_secret from a Desktop app OAuth client JSON.'
    );
  }
  return { clientId: cid, clientSecret: secret };
}

export function focusMainWindowSafe(): void {
  try {
    if (typeof window !== 'undefined' && typeof window.woozy?.windowControls?.focusMain === 'function') {
      void window.woozy.windowControls.focusMain().catch(() => {});
    }
  } catch {
    // Ignore in non-Electron environments
  }
}

export async function rpcGmailImportOAuthClient(
  bridge: BridgeClient,
  json: string
): Promise<GmailImportClientResult> {
  try {
    return await bridge.rpc<GmailImportClientResult>('accounts.gmail.importOAuthClient', { json });
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const { clientId } = validateGoogleDesktopOAuthJson(json);
    const store = getDemoV14Store(bridge);
    store.googleClientConfigured = true;
    notifyDemoStore(store);
    return { imported: true, clientId, clientConfigured: true, hasUserOverride: false };
  }
}

export async function rpcGmailResetOAuthClient(
  bridge: BridgeClient
): Promise<GmailImportClientResult> {
  try {
    return await bridge.rpc<GmailImportClientResult>('accounts.gmail.importOAuthClient', {
      reset: true,
    });
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    notifyDemoStore(store);
    return {
      imported: false,
      reset: true,
      clientConfigured: store.googleClientConfigured,
      hasUserOverride: false,
    };
  }
}

// ---------------------------------------------------------------------------
// Writing Tones, Bridge-Backed Snippets, Smart Auto-Sort Re-brief, FTUE, Service State
// ---------------------------------------------------------------------------

export async function rpcWritingTones(bridge: BridgeClient): Promise<WritingTonesResult> {
  try {
    return await bridge.rpc<WritingTonesResult>('writing.tones');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const activeStarter =
      WRITING_TONE_STARTERS.find((t) => t.id === store.writingTonePreset) ?? WRITING_TONE_STARTERS[0];
    return {
      tones: WRITING_TONE_STARTERS,
      activePreset: store.writingTonePreset,
      currentStyle: activeStarter.styleText,
      casualSignOff: 'Cheers,\nAlex',
      formalSignOff: 'Kind Regards,\nAlex Chen',
    };
  }
}

export async function rpcSnippetsList(bridge: BridgeClient): Promise<ReplySnippet[]> {
  try {
    const res = await bridge.rpc<{ snippets?: ReplySnippet[]; items?: ReplySnippet[] }>(
      'writing.snippets.list'
    );
    return res.snippets ?? res.items ?? [];
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    return [...getDemoV14Store(bridge).snippets];
  }
}

export async function rpcSnippetsSave(
  bridge: BridgeClient,
  params: { id?: string; name: string; shortcut?: string; body: string }
): Promise<ReplySnippet> {
  try {
    const res = await bridge.rpc<{ saved: boolean; snippet: ReplySnippet }>(
      'writing.snippets.save',
      params as Record<string, unknown>
    );
    return res.snippet;
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const cleanName = params.name.trim();
    const cleanBody = params.body.trim();
    if (!cleanName || !cleanBody) {
      throw new BridgeRpcError(RPC_ERROR_CODE.INVALID_PARAMS, 'Snippet name and body cannot be empty.');
    }
    const snippet: ReplySnippet = {
      id: params.id?.trim() || `snip-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      name: cleanName,
      shortcut: normalizeSnippetShortcut(params.shortcut ?? ''),
      body: cleanBody,
    };
    const idx = store.snippets.findIndex((s) => s.id === snippet.id);
    if (idx >= 0) store.snippets[idx] = snippet;
    else store.snippets.push(snippet);
    notifyDemoStore(store);
    return snippet;
  }
}

export async function rpcSnippetsDelete(bridge: BridgeClient, id: string): Promise<void> {
  try {
    await bridge.rpc('writing.snippets.delete', { id });
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    store.snippets = store.snippets.filter((s) => s.id !== id);
    notifyDemoStore(store);
  }
}

export async function rpcMailRebriefInbox(
  bridge: BridgeClient
): Promise<{ ok: boolean; count: number }> {
  try {
    return await bridge.rpc<{ ok: boolean; count: number }>('mail.rebriefInbox', {});
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    return { ok: true, count: 12 };
  }
}

export async function rpcFTUEGet(bridge: BridgeClient): Promise<FTUEState> {
  try {
    return await bridge.rpc<FTUEState>('ftue.get');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    return getDemoV14Store(bridge).ftue;
  }
}

export async function rpcFTUEUpdate(
  bridge: BridgeClient,
  params: {
    completed?: boolean;
    currentStep?: number | FTUEStepId;
    step?: number | FTUEStepId;
    visitedSteps?: readonly number[];
    skippedSteps?: readonly number[];
  }
): Promise<FTUEState> {
  try {
    return await bridge.rpc<FTUEState>('ftue.update', params as Record<string, unknown>);
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    const rawStep = params.currentStep ?? params.step;
    let nextStep = store.ftue.currentStep;
    if (typeof rawStep === 'number') {
      nextStep = rawStep;
    } else if (typeof rawStep === 'string') {
      const found = FTUE_STEP_DESCRIPTORS.find((d) => d.id === rawStep);
      if (found) nextStep = found.index;
    }
    const nextCompleted = params.completed ?? store.ftue.completed;
    const nextVisited = params.visitedSteps
      ? [...params.visitedSteps]
      : [...store.ftue.visitedSteps, nextStep];
    const nextSkipped = params.skippedSteps
      ? [...params.skippedSteps]
      : [...store.ftue.skippedSteps];
    store.ftue = buildFTUEState(
      nextCompleted,
      nextStep,
      nextVisited,
      nextSkipped,
      nextCompleted ? (store.ftue.completedAt ?? new Date().toISOString()) : null
    );
    notifyDemoStore(store);
    return store.ftue;
  }
}

export async function rpcFTUEComplete(bridge: BridgeClient): Promise<FTUEState> {
  try {
    return await bridge.rpc<FTUEState>('ftue.complete', {});
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    store.ftue = buildFTUEState(
      true,
      FTUE_STEP_DESCRIPTORS.length - 1,
      FTUE_STEP_DESCRIPTORS.map((d) => d.index),
      [...store.ftue.skippedSteps],
      new Date().toISOString()
    );
    notifyDemoStore(store);
    return store.ftue;
  }
}

export async function rpcFTUEReset(bridge: BridgeClient): Promise<FTUEState> {
  try {
    return await bridge.rpc<FTUEState>('ftue.reset', {});
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    const store = getDemoV14Store(bridge);
    store.ftue = buildFTUEState(false, 0, [0], [], null);
    notifyDemoStore(store);
    return store.ftue;
  }
}

export async function rpcServiceState(bridge: BridgeClient): Promise<ServiceStateResult | null> {
  try {
    return await bridge.rpc<ServiceStateResult>('service.state');
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    return null;
  }
}

export async function rpcCalendarSetsList(
  bridge: BridgeClient
): Promise<Array<{ id: string; name: string; shownIds: string[] }>> {
  try {
    const res = await bridge.rpc<{ sets?: Array<{ id: string; name: string; shownIds: string[] }> }>(
      'calendar.sets.list'
    );
    return res.sets ?? [];
  } catch (err) {
    if (!isMethodMissingError(err)) throw err;
    return [];
  }
}

/**
 * Reads v0.14.3 extended preferences from live `settings.get` (or `DemoV14Store` fallback when
 * connected to v0.12 `DemoBridgeAdapter`).
 */
export function readV14Preferences(
  bridge: BridgeClient,
  basePrefs: unknown
): V14ExtendedPreferences {
  const raw = (basePrefs && typeof basePrefs === 'object' ? basePrefs : {}) as Record<
    string,
    unknown
  >;
  const demo = getDemoV14Store(bridge);

  const smartAutoSort =
    typeof raw.smartAutoSort === 'boolean' ? raw.smartAutoSort : demo.smartAutoSort;
  const promoAutoFold =
    typeof raw.promoAutoFold === 'boolean' ? raw.promoAutoFold : demo.promoAutoFold;
  const customAutoSortLabels = Array.isArray(raw.customAutoSortLabels)
    ? raw.customAutoSortLabels.filter((x): x is string => typeof x === 'string')
    : demo.customAutoSortLabels;
  const writingTonePreset =
    typeof raw.writingTonePreset === 'string' &&
    (['warm-concise', 'direct-crisp', 'friendly-detailed', 'formal-polished', 'custom'] as const).includes(
      raw.writingTonePreset as WritingTonePreset
    )
      ? (raw.writingTonePreset as WritingTonePreset)
      : demo.writingTonePreset;
  const sentMailVoiceMatching =
    typeof raw.sentMailVoiceMatching === 'boolean'
      ? raw.sentMailVoiceMatching
      : demo.sentMailVoiceMatching;
  const voiceSampleCount =
    typeof raw.voiceSampleCount === 'number' ? raw.voiceSampleCount : demo.voiceSampleCount;
  const includeCrossThreadContext =
    typeof raw.includeCrossThreadContext === 'boolean'
      ? raw.includeCrossThreadContext
      : demo.includeCrossThreadContext;
  const aiScannerRole =
    typeof raw.aiScannerRole === 'string'
      ? raw.aiScannerRole
      : demo.scanner.kind === 'connection'
        ? demo.scanner.connectionId
        : 'automatic';
  const aiWriterRole =
    typeof raw.aiWriterRole === 'string'
      ? raw.aiWriterRole
      : demo.writer.kind === 'connection'
        ? demo.writer.connectionId
        : 'automatic';
  const draftWriter =
    typeof raw.draftWriter === 'string' &&
    (['claudeWhenAvailable', 'codexWhenAvailable', 'geminiWhenAvailable', 'onDeviceOnly'] as const).includes(
      raw.draftWriter as V14DraftWriterChoice
    )
      ? (raw.draftWriter as V14DraftWriterChoice)
      : demo.draftWriter;
  const ftueCompleted =
    typeof raw.ftueCompleted === 'boolean' ? raw.ftueCompleted : demo.ftue.completed;
  const ftueStep = typeof raw.ftueStep === 'number' ? raw.ftueStep : demo.ftue.currentStep;

  return {
    smartAutoSort,
    promoAutoFold,
    customAutoSortLabels,
    writingTonePreset,
    sentMailVoiceMatching,
    voiceSampleCount,
    includeCrossThreadContext,
    aiScannerRole,
    aiWriterRole,
    draftWriter,
    ftueCompleted,
    ftueStep,
  };
}

/**
 * Synchronizes a v0.14.3 preference patch into the local `DemoV14Store` cache without
 * issuing a duplicate RPC when callers already persist via `AppContext.updatePreferences`.
 */
export function applyDemoV14Preferences(
  bridge: BridgeClient,
  patch: Partial<V14ExtendedPreferences>
): void {
  const demo = getDemoV14Store(bridge);
  if (patch.smartAutoSort !== undefined) demo.smartAutoSort = patch.smartAutoSort;
  if (patch.promoAutoFold !== undefined) demo.promoAutoFold = patch.promoAutoFold;
  if (patch.customAutoSortLabels !== undefined) {
    demo.customAutoSortLabels = [...patch.customAutoSortLabels];
  }
  if (patch.writingTonePreset !== undefined) demo.writingTonePreset = patch.writingTonePreset;
  if (patch.sentMailVoiceMatching !== undefined) {
    demo.sentMailVoiceMatching = patch.sentMailVoiceMatching;
  }
  if (patch.voiceSampleCount !== undefined) demo.voiceSampleCount = patch.voiceSampleCount;
  if (patch.includeCrossThreadContext !== undefined) {
    demo.includeCrossThreadContext = patch.includeCrossThreadContext;
  }
  if (patch.draftWriter !== undefined) demo.draftWriter = patch.draftWriter;
  if (patch.aiScannerRole !== undefined) {
    demo.scanner =
      patch.aiScannerRole === 'automatic' || !patch.aiScannerRole
        ? { kind: 'automatic', connectionId: null }
        : { kind: 'connection', connectionId: patch.aiScannerRole };
  }
  if (patch.aiWriterRole !== undefined) {
    demo.writer =
      patch.aiWriterRole === 'automatic' || !patch.aiWriterRole
        ? { kind: 'automatic', connectionId: null }
        : { kind: 'connection', connectionId: patch.aiWriterRole };
  }
  notifyDemoStore(demo);
}

/**
 * Updates any v0.14.3 preference key via `settings.update` (and falls back cleanly to
 * `DemoV14Store` if v0.12 `DemoBridgeAdapter` rejects the new key with `-32602`).
 */
export async function updateV14Preferences(
  bridge: BridgeClient,
  patch: Partial<V14ExtendedPreferences>
): Promise<V14ExtendedPreferences> {
  try {
    await bridge.rpc('settings.update', { preferences: patch as Record<string, unknown> });
    applyDemoV14Preferences(bridge, patch);
  } catch (err) {
    if (!isUnknownPrefError(err) && !isMethodMissingError(err)) throw err;
    applyDemoV14Preferences(bridge, patch);
  }
  return readV14Preferences(bridge, patch);
}

// ---------------------------------------------------------------------------
// Updates Panel Helper (`updater:check` Electron IPC + GitHub Releases Fallback)
// ---------------------------------------------------------------------------

const GITHUB_RELEASES_URL = 'https://github.com/SikeGottem/woozy-mail/releases';

interface UpdaterPreloadShape {
  updater?: {
    check?: (options?: { userInitiated?: boolean }) => Promise<unknown>;
    getState?: () => Promise<unknown>;
    openDownload?: (url?: string) => Promise<{ ok: boolean; error?: string }>;
    setAutoCheck?: (enabled: boolean) => Promise<{ enabled: boolean }>;
  };
  platform?: {
    checkForUpdates?: (options?: { userInitiated?: boolean }) => Promise<unknown>;
    openUpdateDownload?: (url?: string) => Promise<{ ok: boolean; error?: string }>;
    getPlatformInfo?: () => Promise<{ appVersion?: string }>;
    launchCliLogin?: (
      executablePath: string,
      argv: readonly string[]
    ) => Promise<{ ok: boolean; error?: string }>;
  };
  ipc?: {
    invoke?: (channel: string, ...args: unknown[]) => Promise<unknown>;
  };
}

function normalizeUpdaterPayload(
  rawInput: unknown,
  fallbackCurrentVersion: string
): UpdaterCheckResult {
  const raw = (
    rawInput && typeof rawInput === 'object' ? rawInput : {}
  ) as Record<string, unknown>;
  const releaseObj =
    raw.release && typeof raw.release === 'object'
      ? (raw.release as Record<string, unknown>)
      : null;

  const currentVersion =
    typeof raw.currentVersion === 'string' && raw.currentVersion.trim()
      ? raw.currentVersion.trim()
      : fallbackCurrentVersion;
  const latestVersion =
    typeof raw.latestVersion === 'string' && raw.latestVersion.trim()
      ? raw.latestVersion.trim()
      : typeof releaseObj?.version === 'string' && releaseObj.version.trim()
        ? releaseObj.version.trim()
        : typeof raw.version === 'string' && raw.version.trim()
          ? raw.version.trim()
          : null;
  const updateAvailable =
    raw.status === 'available' ||
    raw.status === 'updateAvailable' ||
    raw.available === true ||
    raw.updateAvailable === true ||
    raw.hasUpdate === true ||
    (latestVersion !== null &&
      latestVersion !== currentVersion &&
      raw.status !== 'upToDate' &&
      raw.status !== 'up-to-date');

  const rawDownload =
    typeof releaseObj?.downloadUrl === 'string'
      ? releaseObj.downloadUrl
      : typeof raw.downloadUrl === 'string'
        ? raw.downloadUrl
        : typeof raw.installerUrl === 'string'
          ? raw.installerUrl
          : typeof raw.url === 'string'
            ? raw.url
            : null;
  const rawNotes =
    typeof releaseObj?.releaseUrl === 'string'
      ? releaseObj.releaseUrl
      : typeof raw.releaseNotesUrl === 'string'
        ? raw.releaseNotesUrl
        : typeof raw.htmlUrl === 'string'
          ? raw.htmlUrl
          : GITHUB_RELEASES_URL;

  if (raw.status === 'error' || (typeof raw.error === 'string' && raw.error.length > 0)) {
    return {
      status: 'error',
      currentVersion,
      latestVersion,
      releaseNotesUrl: safeHttpsExternalUrl(rawNotes),
      downloadUrl: safeHttpsExternalUrl(rawDownload),
      publishedAt:
        typeof releaseObj?.publishedAt === 'string'
          ? releaseObj.publishedAt
          : typeof raw.publishedAt === 'string'
            ? raw.publishedAt
            : null,
      error: typeof raw.error === 'string' ? raw.error : 'Could not check GitHub Releases.',
    };
  }

  return {
    status: updateAvailable ? 'updateAvailable' : 'upToDate',
    currentVersion,
    latestVersion: latestVersion ?? currentVersion,
    releaseNotesUrl: safeHttpsExternalUrl(rawNotes) ?? GITHUB_RELEASES_URL,
    downloadUrl: safeHttpsExternalUrl(rawDownload) ?? GITHUB_RELEASES_URL,
    publishedAt:
      typeof releaseObj?.publishedAt === 'string'
        ? releaseObj.publishedAt
        : typeof raw.publishedAt === 'string'
          ? raw.publishedAt
          : null,
    error: null,
  };
}

/**
 * Checks for Windows updates via Electron's `updater:check` IPC when available, falling back
 * gracefully in browser/test environments without leaking credentials or failing hard.
 */
export async function checkWindowsUpdates(
  currentVersion: string
): Promise<UpdaterCheckResult> {
  const woozy = (typeof window !== 'undefined' ? window.woozy : undefined) as
    | (Window['woozy'] & UpdaterPreloadShape)
    | undefined;

  try {
    if (typeof woozy?.updater?.check === 'function') {
      const res = await woozy.updater.check({ userInitiated: true });
      return normalizeUpdaterPayload(res, currentVersion);
    }
    if (
      woozy?.platform &&
      typeof woozy.platform !== 'string' &&
      typeof woozy.platform.checkForUpdates === 'function'
    ) {
      const res = await woozy.platform.checkForUpdates({ userInitiated: true });
      return normalizeUpdaterPayload(res, currentVersion);
    }
    if (typeof woozy?.ipc?.invoke === 'function') {
      const res = await woozy.ipc.invoke('updater:check', { userInitiated: true });
      return normalizeUpdaterPayload(res, currentVersion);
    }
  } catch (err) {
    return {
      status: 'error',
      currentVersion,
      latestVersion: null,
      releaseNotesUrl: GITHUB_RELEASES_URL,
      downloadUrl: GITHUB_RELEASES_URL,
      publishedAt: null,
      error: err instanceof Error ? err.message : 'Could not reach GitHub Releases.',
    };
  }

  return {
    status: 'upToDate',
    currentVersion,
    latestVersion: currentVersion,
    releaseNotesUrl: GITHUB_RELEASES_URL,
    downloadUrl: GITHUB_RELEASES_URL,
    publishedAt: null,
    error: null,
  };
}

/** Feature-detected safe argv launcher for Windows CLI subscription login (never uses a shell). */
export function hasSafeCliLoginLauncher(): boolean {
  const woozy = (typeof window !== 'undefined' ? window.woozy : undefined) as
    | (Window['woozy'] & UpdaterPreloadShape)
    | undefined;
  return Boolean(
    woozy?.platform &&
      typeof woozy.platform !== 'string' &&
      typeof woozy.platform.launchCliLogin === 'function'
  );
}

export async function launchCliLoginSafe(
  executablePath: string,
  argv: readonly string[]
): Promise<{ ok: boolean; error?: string }> {
  const woozy = (typeof window !== 'undefined' ? window.woozy : undefined) as
    | (Window['woozy'] & UpdaterPreloadShape)
    | undefined;
  if (
    woozy?.platform &&
    typeof woozy.platform !== 'string' &&
    typeof woozy.platform.launchCliLogin === 'function'
  ) {
    return woozy.platform.launchCliLogin(executablePath, [...argv]);
  }
  return { ok: false, error: 'Direct CLI launcher is unavailable; copy the command instead.' };
}
