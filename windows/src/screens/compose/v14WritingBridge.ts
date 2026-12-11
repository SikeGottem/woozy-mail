// v0.14.3 AI health, multi-provider writer routing, writing tone starters, and draft/rewrite RPC helpers with resilient fallback for pre-v0.14 demo adapters.
import { useCallback, useEffect, useState } from 'react';
import type { BridgeClient } from '../../bridge/client';
import { useApp } from '../../state/AppContext';
import {
  BridgeRpcError,
  RPC_ERROR_CODE,
  type Brief,
  type InboxRow,
  type Preferences,
  type SyncStatus,
} from '../../types/models';

// MARK: - v0.14.3 Extended Wire Types (matches v14-bridge-rpc-contract.md)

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

export interface V14Brief extends Brief {
  label?: BriefLabel | null;
  labelDisplayName?: string | null;
  labelSymbol?: string | null;
  importance?: BriefImportance | null;
  noiseConfidence?: number | null;
  needsReplyConfidence?: number | null;
}

export interface V14InboxRow extends InboxRow {
  brief: V14Brief | null;
  autoSortGroup?: AutoSortGroup;
  promoAutoFolded?: boolean;
  smartLabel?: BriefLabel | null;
  importance?: BriefImportance | null;
}

export type DraftWriterV14 =
  | 'claudeWhenAvailable'
  | 'codexWhenAvailable'
  | 'geminiWhenAvailable'
  | 'onDeviceOnly';

export interface V14Preferences extends Omit<Preferences, 'draftWriter' | 'writingTonePreset'> {
  draftWriter: DraftWriterV14;
  smartAutoSort?: boolean;
  promoAutoFold?: boolean;
  customAutoSortLabels?: string[];
  writingTonePreset?: string;
  sentMailVoiceMatching?: boolean;
  voiceSampleCount?: number;
  includeCrossThreadContext?: boolean;
  aiScannerRole?: string;
  aiWriterRole?: string;
  ftueCompleted?: boolean;
  ftueStep?: number;
}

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

export interface AIHealthGetResult {
  states?: Record<string, AIProviderHealthState>;
  alerts?: AIHealthAlert[];
  activeAlert: AIHealthAlert | null;
  brokenCount: number;
}

export interface AIRoleTarget {
  kind: 'automatic' | 'connection';
  connectionId: string | null;
}

export interface AIConnectionSuggestedModel {
  id: string;
  label: string;
  hint: string;
}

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
  suggestedModels: AIConnectionSuggestedModel[];
}

export interface AIRoutingPayload {
  scanner: AIRoleTarget;
  writer: AIRoleTarget;
  draftWriter: DraftWriterV14;
  smartAutoSort: boolean;
  promoAutoFold: boolean;
  includeCrossThreadContext: boolean;
  sentMailVoiceMatching: boolean;
  voiceSampleCount: number;
  customAutoSortLabels: string[];
}

export interface AISubscriptionItem {
  provider: 'claude' | 'codex' | 'gemini';
  displayName: string;
  subscriptionLabel: string;
  modelTierSummary: string;
  cliName: string;
  status: 'connected' | 'signedOut' | 'notInstalled';
  detail: string | null;
  authMode: 'cli' | 'googleOAuth';
  executablePath: string | null;
  signInCommand: string;
  installCommand: string;
  selected: boolean;
}

export interface AISubscriptionsResponse {
  subscriptions: AISubscriptionItem[];
  selectedDraftWriter: DraftWriterV14;
  onDevice: {
    available: boolean;
    selected: boolean;
  };
}

export interface WriterOverride {
  kind: 'automatic' | 'connection' | 'subscription';
  connectionId?: string;
  provider?: 'claude' | 'codex' | 'gemini' | 'onDeviceOnly';
  model?: string;
  label?: string;
}

export interface WritingToneStarter {
  id: string;
  title: string;
  icon: string;
  styleText: string;
  sampleCasual?: string;
  sampleFormal?: string;
}

export interface MailDraftV14Params {
  threadKey: string;
  direction: string;
  facts?: string[];
  tone?: string;
  writerOverride?: WriterOverride | null;
  includeCrossThreadContext?: boolean;
  includeVoiceSamples?: boolean;
  voiceSampleCount?: number;
}

export interface MailDraftV14Response {
  threadKey: string;
  draft: string;
  answering: string | null;
  writerUsed: string;
  modelUsed: string | null;
  toneApplied: string | null;
  crossThreadCount: number;
  voiceSamplesUsed: number;
}

export interface WritingRewriteParams {
  text: string;
  instruction?: string;
  tone?: string;
  threadKey?: string;
  writerOverride?: WriterOverride | null;
}

export interface WritingRewriteResponse {
  text: string;
  draft: string;
  originalText: string;
  toneApplied: string | null;
  instruction: string;
  writerUsed: string;
  modelUsed: string | null;
}

// MARK: - Canonical Tone Starters (AppModel+Setup.swift / e8d10be)

export const DEFAULT_TONE_STARTERS: readonly WritingToneStarter[] = [
  {
    id: 'warm-concise',
    title: 'Warm & concise',
    icon: 'sun.max',
    styleText:
      'Short, warm, direct sentences. Plain English, friendly opening, clear answer without filler.',
  },
  {
    id: 'direct-crisp',
    title: 'Direct & crisp',
    icon: 'bolt',
    styleText:
      'Clear, brisk, and straight to the point. Lead with the decision or answer in the first line. Short sentences, plain words, no small talk, no exclamation marks.',
  },
  {
    id: 'friendly-detailed',
    title: 'Friendly & detailed',
    icon: 'bubble.left.and.text.bubble.right',
    styleText:
      'Approachable, thoughtful, and thorough. Acknowledge context briefly, lay out clear next steps, and keep a natural conversational tone without stiff corporate phrasing.',
  },
  {
    id: 'formal-polished',
    title: 'Formal & polished',
    icon: 'doc.plaintext',
    styleText:
      'Measured, courteous, and professional. Complete sentences, crisp structure, and a respectful tone suited to clients, partners, and formal correspondence.',
  },
] as const;

export interface QuickToneChip {
  readonly id: string;
  readonly label: string;
  readonly instruction: string;
  readonly toneId?: string;
  readonly help: string;
}

/** One-click rewrite & tone chips matching macOS e8d10be + existing Quick Adjust expectations. */
export const QUICK_REWRITE_CHIPS: readonly QuickToneChip[] = [
  { id: 'shorter', label: 'Shorter', instruction: 'Shorter', help: 'Make the draft shorter and tighter' },
  {
    id: 'warmer',
    label: 'Warmer',
    instruction: 'Warmer and more approachable',
    toneId: 'warm-concise',
    help: 'Make the draft warmer and friendlier',
  },
  {
    id: 'direct',
    label: 'Direct',
    instruction: 'Direct and crisp',
    toneId: 'direct-crisp',
    help: 'Make the draft direct and crisp',
  },
  {
    id: 'polish',
    label: 'Polish',
    instruction: 'Polish grammar and clarity',
    toneId: 'formal-polished',
    help: 'Polish wording, flow, and clarity',
  },
  { id: 'more-formal', label: 'More formal', instruction: 'More formal', help: 'Make the draft more formal' },
  { id: 'friendlier', label: 'Friendlier', instruction: 'Friendlier', help: 'Make the draft friendlier' },
] as const;

export function getV14Prefs(prefs: Preferences): V14Preferences {
  return prefs as unknown as V14Preferences;
}

export function isMethodNotFoundError(err: unknown): boolean {
  if (err instanceof BridgeRpcError && err.code === RPC_ERROR_CODE.METHOD_NOT_FOUND) {
    return true;
  }
  if (err && typeof err === 'object') {
    const rec = err as { code?: unknown; message?: unknown };
    if (rec.code === RPC_ERROR_CODE.METHOD_NOT_FOUND) return true;
    if (typeof rec.message === 'string' && /method not found|unknown rpc/i.test(rec.message)) {
      return true;
    }
  }
  return false;
}

/** Strips client-only `label` metadata before sending `writerOverride` across JSON-RPC. */
export function serializeWriterOverride(
  override: WriterOverride | null | undefined
): Record<string, unknown> | undefined {
  if (!override || override.kind === 'automatic') return undefined;
  const out: Record<string, unknown> = { kind: override.kind };
  if (override.connectionId) out.connectionId = override.connectionId;
  if (override.provider) out.provider = override.provider;
  if (override.model) out.model = override.model;
  return out;
}

export function defaultWriterLabelForPreferences(prefs: Preferences): string {
  const v14 = getV14Prefs(prefs);
  switch (v14.draftWriter) {
    case 'codexWhenAvailable':
      return 'ChatGPT';
    case 'geminiWhenAvailable':
      return 'Gemini';
    case 'onDeviceOnly':
      return 'On-device AI';
    case 'claudeWhenAvailable':
    default:
      return 'AI writer';
  }
}

// MARK: - Deterministic Demo Fallback Transforms (only when bridge lacks v0.14 RPC)

function applyLocalToneFallback(text: string, toneOrInstruction: string): string {
  const trimmed = text.trim();
  if (!trimmed) return text;
  const lower = toneOrInstruction.toLowerCase();

  if (lower.includes('shorter')) {
    const sentences = trimmed.split(/(?<=[.!?])\s+/).filter(Boolean);
    if (sentences.length > 2) return sentences.slice(0, 2).join(' ');
    return trimmed.length > 140 ? `${trimmed.slice(0, 136).trimEnd()}…` : trimmed;
  }
  if (lower.includes('formal') || lower.includes('polish')) {
    const formal = trimmed
      .replace(/^hi\b/i, 'Hello')
      .replace(/^hey\b/i, 'Hello')
      .replace(/\bcheers,\b/i, 'Kind regards,');
    return formal === trimmed ? `Thank you for the update.\n\n${formal}` : formal;
  }
  if (lower.includes('direct') || lower.includes('crisp')) {
    return trimmed
      .replace(/^(hi|hey|hello)[^,\n]*,?\s*/i, '')
      .replace(/!/g, '.')
      .trim();
  }
  if (lower.includes('warm') || lower.includes('friendl')) {
    if (/^(hi|hey|thanks)/i.test(trimmed)) {
      return `${trimmed}\n\nReally appreciate your help on this!`;
    }
    return `Hi there,\n\n${trimmed}\n\nThanks so much!`;
  }
  return `${trimmed}\n\n${toneOrInstruction.trim()}`;
}

// MARK: - Shared AI Health Alert Store (syncs dismissals across Home, Mail, Reply & Compose)

const dismissedAlertKeys = new Set<string>();
const healthChangeListeners = new Set<() => void>();

function alertFingerprint(alert: AIHealthAlert): string {
  return alert.id || `${alert.providerName}|${alert.summary}|${alert.timestamp}`;
}

function notifyHealthDismissed(): void {
  for (const fn of healthChangeListeners) {
    try {
      fn();
    } catch {
      // Isolate listener errors
    }
  }
}

/** Reads an optional v0.14 `aiHealthAlert` attached to `SyncStatus` or `AppContext` (Phase 4 forward compat). */
function readStatusHealthAlert(status: SyncStatus): AIHealthAlert | null {
  const extended = status as SyncStatus & { aiHealthAlert?: AIHealthAlert | null };
  return extended.aiHealthAlert ?? null;
}

export async function fetchAiHealth(
  bridge: BridgeClient,
  status?: SyncStatus
): Promise<AIHealthGetResult> {
  try {
    const res = await bridge.rpc<AIHealthGetResult>('ai.health.get', {});
    return {
      states: res.states ?? {},
      alerts: res.alerts ?? (res.activeAlert ? [res.activeAlert] : []),
      activeAlert: res.activeAlert ?? null,
      brokenCount: typeof res.brokenCount === 'number' ? res.brokenCount : res.activeAlert ? 1 : 0,
    };
  } catch (err) {
    if (!isMethodNotFoundError(err)) {
      // Fall through quietly to status fallback so UI stays calm
    }
    const statusAlert = status ? readStatusHealthAlert(status) : null;
    return {
      states: {},
      alerts: statusAlert ? [statusAlert] : [],
      activeAlert: statusAlert,
      brokenCount: statusAlert ? 1 : 0,
    };
  }
}

export async function dismissAiHealthAlertRpc(
  bridge: BridgeClient,
  alert: AIHealthAlert | null
): Promise<void> {
  if (alert) {
    dismissedAlertKeys.add(alertFingerprint(alert));
  }
  notifyHealthDismissed();
  try {
    await bridge.rpc('ai.health.dismiss', alert?.id ? { id: alert.id } : {});
  } catch {
    // Graceful local dismissal when pre-v0.14 bridge doesn't expose ai.health.dismiss
  }
}

export interface UseAiHealthResult {
  readonly alert: AIHealthAlert | null;
  readonly brokenCount: number;
  readonly dismiss: () => Promise<void>;
}

/**
 * Reactive hook for the active v0.14.3 AI Health alert across Home, Mail, Reply & Compose.
 * Accepts an optional external override prop so Phase 4 can also inject alerts directly.
 */
export function useAiHealthAlert(
  externalAlert?: AIHealthAlert | null,
  externalDismiss?: (id?: string) => void
): UseAiHealthResult {
  const app = useApp();
  const contextAlert = app.aiHealthAlert;
  const contextDismiss = app.dismissAiHealthAlert;

  const [fetchedAlert, setFetchedAlert] = useState<AIHealthAlert | null>(() =>
    readStatusHealthAlert(app.status)
  );
  const [brokenCount, setBrokenCount] = useState<number>(app.brokenAiCount);
  const [, setDismissTick] = useState(0);

  useEffect(() => {
    setBrokenCount(app.brokenAiCount);
  }, [app.brokenAiCount]);

  useEffect(() => {
    const onDismissTick = (): void => setDismissTick((n) => n + 1);
    healthChangeListeners.add(onDismissTick);
    return () => {
      healthChangeListeners.delete(onDismissTick);
    };
  }, []);

  useEffect(() => {
    if (externalAlert !== undefined) return;
    if (contextAlert) {
      dismissedAlertKeys.delete(alertFingerprint(contextAlert));
    }
  }, [externalAlert, contextAlert]);

  useEffect(() => {
    if (externalAlert !== undefined || contextAlert !== undefined) return;
    let alive = true;
    void fetchAiHealth(app.bridge, app.status).then((res) => {
      if (!alive) return;
      setFetchedAlert((prev) => {
        if (prev === null && res.activeAlert === null) return prev;
        if (prev && res.activeAlert && alertFingerprint(prev) === alertFingerprint(res.activeAlert)) {
          return prev;
        }
        return res.activeAlert;
      });
      setBrokenCount((prev) => (prev === res.brokenCount ? prev : res.brokenCount));
    });
    const unsub = app.bridge.onAny((notification) => {
      const method = (notification as { method: string }).method;
      const params = (notification as unknown as { params?: Record<string, unknown> }).params;
      if (method === 'ai.healthChanged' && params) {
        const health = (params.health ?? params) as Partial<AIHealthGetResult>;
        const nextAlert = (health.activeAlert as AIHealthAlert | null | undefined) ?? null;
        if (nextAlert) {
          dismissedAlertKeys.delete(alertFingerprint(nextAlert));
        }
        setFetchedAlert(nextAlert);
        setBrokenCount(typeof health.brokenCount === 'number' ? health.brokenCount : nextAlert ? 1 : 0);
      } else if (method === 'status.changed' && params?.status) {
        const nextStatusAlert = readStatusHealthAlert(params.status as SyncStatus);
        if (nextStatusAlert !== undefined) {
          setFetchedAlert(nextStatusAlert);
        }
      }
    });
    return () => {
      alive = false;
      unsub();
    };
  }, [app.bridge, app.status, externalAlert, contextAlert]);

  const rawAlert =
    externalAlert !== undefined
      ? externalAlert
      : contextAlert !== undefined
        ? contextAlert
        : fetchedAlert;

  const visibleAlert =
    rawAlert && !dismissedAlertKeys.has(alertFingerprint(rawAlert)) ? rawAlert : null;

  const dismiss = useCallback(async () => {
    if (!visibleAlert) return;
    if (externalDismiss) {
      dismissedAlertKeys.add(alertFingerprint(visibleAlert));
      notifyHealthDismissed();
      externalDismiss(visibleAlert.id);
      return;
    }
    if (contextDismiss) {
      dismissedAlertKeys.add(alertFingerprint(visibleAlert));
      notifyHealthDismissed();
      contextDismiss(visibleAlert.id);
      return;
    }
    setFetchedAlert(null);
    await dismissAiHealthAlertRpc(app.bridge, visibleAlert);
  }, [visibleAlert, externalDismiss, contextDismiss, app.bridge]);

  return {
    alert: visibleAlert,
    brokenCount: visibleAlert ? Math.max(1, brokenCount) : 0,
    dismiss,
  };
}

// MARK: - AI Writer Catalog & Tones Hooks

export interface AIWriterCatalog {
  readonly connections: AIConnection[];
  readonly routing: AIRoutingPayload | null;
  readonly subscriptions: AISubscriptionItem[];
  readonly onDeviceAvailable: boolean;
  readonly activeWriterLabel: string;
  readonly activeModelLabel: string | null;
  readonly loading: boolean;
}

const FALLBACK_SUBSCRIPTIONS: readonly AISubscriptionItem[] = [
  {
    provider: 'claude',
    displayName: 'Claude',
    subscriptionLabel: 'Claude Pro / Max',
    modelTierSummary: 'Claude Sonnet / Haiku',
    cliName: 'claude',
    status: 'connected',
    detail: 'Ready',
    authMode: 'cli',
    executablePath: null,
    signInCommand: 'claude auth login',
    installCommand: 'npm install -g @anthropic-ai/claude-code',
    selected: true,
  },
  {
    provider: 'codex',
    displayName: 'ChatGPT',
    subscriptionLabel: 'ChatGPT Plus / Pro',
    modelTierSummary: 'GPT-5 mini / Codex',
    cliName: 'codex',
    status: 'signedOut',
    detail: null,
    authMode: 'cli',
    executablePath: null,
    signInCommand: 'codex login',
    installCommand: 'npm install -g @openai/codex',
    selected: false,
  },
  {
    provider: 'gemini',
    displayName: 'Gemini',
    subscriptionLabel: 'Google Account',
    modelTierSummary: 'Gemini 2.5 Flash',
    cliName: 'gemini',
    status: 'signedOut',
    detail: null,
    authMode: 'googleOAuth',
    executablePath: null,
    signInCommand: 'Continue with Google',
    installCommand: '',
    selected: false,
  },
];

export function resolveActiveWriterDisplay(
  catalog: Pick<AIWriterCatalog, 'connections' | 'routing' | 'subscriptions'>,
  override: WriterOverride | null | undefined,
  prefs: Preferences
): { label: string; model: string | null } {
  if (override && override.kind !== 'automatic') {
    if (override.kind === 'connection' && override.connectionId) {
      const conn = catalog.connections.find((c) => c.id === override.connectionId);
      const name = conn?.name ?? override.label ?? override.connectionId;
      const model = override.model || conn?.writerModel || null;
      return { label: name, model };
    }
    if (override.kind === 'subscription' && override.provider) {
      if (override.provider === 'onDeviceOnly') {
        return { label: 'On-device AI', model: override.model ?? null };
      }
      const sub = catalog.subscriptions.find((s) => s.provider === override.provider);
      const label =
        sub?.displayName ??
        (override.provider === 'claude'
          ? 'Claude'
          : override.provider === 'codex'
            ? 'ChatGPT'
            : 'Gemini');
      return { label, model: override.model ?? null };
    }
  }

  if (catalog.routing?.writer.kind === 'connection' && catalog.routing.writer.connectionId) {
    const conn = catalog.connections.find((c) => c.id === catalog.routing!.writer.connectionId);
    if (conn && conn.enabled) {
      return { label: conn.name, model: conn.writerModel || null };
    }
  }

  const enabledWriterConn = catalog.connections.find((c) => c.enabled && c.isWriter && c.supportsWriting);
  if (enabledWriterConn) {
    return { label: enabledWriterConn.name, model: enabledWriterConn.writerModel || null };
  }

  const selectedSub = catalog.subscriptions.find((s) => s.selected);
  if (selectedSub) {
    return { label: selectedSub.displayName, model: null };
  }

  return { label: defaultWriterLabelForPreferences(prefs), model: null };
}

export function useAiWriterCatalog(enabled = true): AIWriterCatalog {
  const { bridge, preferences } = useApp();
  const [connections, setConnections] = useState<AIConnection[]>([]);
  const [routing, setRouting] = useState<AIRoutingPayload | null>(null);
  const [subscriptions, setSubscriptions] = useState<AISubscriptionItem[]>([]);
  const [onDeviceAvailable, setOnDeviceAvailable] = useState(true);
  const [loading, setLoading] = useState(false);

  const load = useCallback(async () => {
    if (!enabled) return;
    setLoading(true);
    try {
      const [connRes, routeRes, subRes] = await Promise.allSettled([
        bridge.rpc<{ connections?: AIConnection[]; routing?: AIRoutingPayload }>('ai.connections.list', {}),
        bridge.rpc<AIRoutingPayload>('ai.routing.get', {}),
        bridge.rpc<AISubscriptionsResponse>('ai.subscriptions.detect', {}),
      ]);

      if (connRes.status === 'fulfilled' && Array.isArray(connRes.value?.connections)) {
        setConnections(connRes.value.connections);
        if (connRes.value.routing) setRouting(connRes.value.routing);
      }
      if (routeRes.status === 'fulfilled' && routeRes.value) {
        setRouting(routeRes.value);
      }
      if (subRes.status === 'fulfilled' && Array.isArray(subRes.value?.subscriptions)) {
        setSubscriptions(subRes.value.subscriptions);
        setOnDeviceAvailable(subRes.value.onDevice?.available ?? true);
      } else {
        // Graceful fallback when running against pre-v0.14 DemoBridgeAdapter
        const v14 = getV14Prefs(preferences);
        setSubscriptions(
          FALLBACK_SUBSCRIPTIONS.map((item) => ({
            ...item,
            selected:
              (item.provider === 'claude' && v14.draftWriter === 'claudeWhenAvailable') ||
              (item.provider === 'codex' && v14.draftWriter === 'codexWhenAvailable') ||
              (item.provider === 'gemini' && v14.draftWriter === 'geminiWhenAvailable'),
          }))
        );
      }
    } finally {
      setLoading(false);
    }
  }, [bridge, enabled, preferences]);

  useEffect(() => {
    void load();
    if (!enabled) return;
    const unsub = bridge.onAny((notification) => {
      const method = (notification as { method: string }).method;
      if (method === 'ai.configChanged' || method === 'ai.healthChanged') {
        void load();
      }
    });
    return unsub;
  }, [bridge, enabled, load]);

  const active = resolveActiveWriterDisplay({ connections, routing, subscriptions }, null, preferences);

  return {
    connections,
    routing,
    subscriptions,
    onDeviceAvailable,
    activeWriterLabel: active.label,
    activeModelLabel: active.model,
    loading,
  };
}

export function useWritingTones(enabled = true): {
  readonly tones: readonly WritingToneStarter[];
  readonly activePreset: string;
} {
  const { bridge, preferences } = useApp();
  const prefPreset = getV14Prefs(preferences).writingTonePreset ?? 'warm-concise';
  const [tones, setTones] = useState<readonly WritingToneStarter[]>(DEFAULT_TONE_STARTERS);
  const [activePreset, setActivePreset] = useState<string>(prefPreset);

  useEffect(() => {
    setActivePreset(prefPreset);
  }, [prefPreset]);

  useEffect(() => {
    if (!enabled) return;
    let alive = true;
    void bridge
      .rpc<{ tones?: WritingToneStarter[]; activePreset?: string }>('writing.tones', {})
      .then((res) => {
        if (!alive) return;
        if (Array.isArray(res.tones) && res.tones.length > 0) {
          setTones(res.tones);
        }
        if (typeof res.activePreset === 'string' && res.activePreset.trim()) {
          setActivePreset(res.activePreset);
        }
      })
      .catch(() => {
        // Keep DEFAULT_TONE_STARTERS on pre-v0.14 DemoBridgeAdapter
      });
    return () => {
      alive = false;
    };
  }, [bridge, enabled]);

  return { tones, activePreset };
}

// MARK: - v0.14 Draft & Rewrite RPC Wrappers

let draftReqCounter = 1;
export function nextAiRequestId(prefix = 'ai'): string {
  draftReqCounter += 1;
  return `${prefix}-${Date.now()}-${draftReqCounter}`;
}

export async function callV14MailDraft(
  bridge: BridgeClient,
  params: MailDraftV14Params,
  requestId?: string
): Promise<MailDraftV14Response> {
  const wireOverride = serializeWriterOverride(params.writerOverride);
  const wireParams: Record<string, unknown> = {
    threadKey: params.threadKey,
    direction: params.direction,
    ...(params.facts && params.facts.length > 0 ? { facts: params.facts } : {}),
    ...(params.tone ? { tone: params.tone } : {}),
    ...(wireOverride ? { writerOverride: wireOverride } : {}),
    ...(params.includeCrossThreadContext !== undefined
      ? { includeCrossThreadContext: params.includeCrossThreadContext }
      : {}),
    ...(params.includeVoiceSamples !== undefined
      ? { includeVoiceSamples: params.includeVoiceSamples }
      : {}),
    ...(params.voiceSampleCount !== undefined ? { voiceSampleCount: params.voiceSampleCount } : {}),
  };

  try {
    const res = await bridge.rpc<Partial<MailDraftV14Response>>(
      'mail.draft',
      wireParams,
      requestId ? { requestId } : undefined
    );
    return {
      threadKey: res.threadKey ?? params.threadKey,
      draft: res.draft ?? '',
      answering: res.answering ?? null,
      writerUsed: res.writerUsed ?? params.writerOverride?.label ?? 'AI writer',
      modelUsed: res.modelUsed ?? params.writerOverride?.model ?? null,
      toneApplied: res.toneApplied ?? params.tone ?? null,
      crossThreadCount: typeof res.crossThreadCount === 'number' ? res.crossThreadCount : 0,
      voiceSamplesUsed: typeof res.voiceSamplesUsed === 'number' ? res.voiceSamplesUsed : 0,
    };
  } catch (err) {
    if (!isMethodNotFoundError(err)) throw err;
    const legacy = await bridge.mail.draftReply(params.threadKey, params.direction, params.facts);
    const drafted =
      params.tone && params.tone !== 'warm-concise'
        ? applyLocalToneFallback(legacy.draft, params.tone)
        : legacy.draft;
    return {
      threadKey: legacy.threadKey,
      draft: drafted,
      answering: legacy.answering,
      writerUsed: params.writerOverride?.label ?? 'AI writer',
      modelUsed: params.writerOverride?.model ?? null,
      toneApplied: params.tone ?? null,
      crossThreadCount: 0,
      voiceSamplesUsed: params.includeVoiceSamples ? Math.min(3, params.voiceSampleCount ?? 3) : 0,
    };
  }
}

export async function callV14WritingRewrite(
  bridge: BridgeClient,
  params: WritingRewriteParams,
  requestId?: string
): Promise<WritingRewriteResponse> {
  const wireOverride = serializeWriterOverride(params.writerOverride);
  const wireParams: Record<string, unknown> = {
    text: params.text,
    ...(params.instruction ? { instruction: params.instruction } : {}),
    ...(params.tone ? { tone: params.tone } : {}),
    ...(params.threadKey ? { threadKey: params.threadKey } : {}),
    ...(wireOverride ? { writerOverride: wireOverride } : {}),
  };

  try {
    const res = await bridge.rpc<Partial<WritingRewriteResponse>>(
      'writing.rewrite',
      wireParams,
      requestId ? { requestId } : undefined
    );
    const rewritten = res.text ?? res.draft ?? params.text;
    return {
      text: rewritten,
      draft: rewritten,
      originalText: res.originalText ?? params.text,
      toneApplied: res.toneApplied ?? params.tone ?? null,
      instruction: res.instruction ?? params.instruction ?? params.tone ?? '',
      writerUsed: res.writerUsed ?? params.writerOverride?.label ?? 'AI writer',
      modelUsed: res.modelUsed ?? params.writerOverride?.model ?? null,
    };
  } catch (err) {
    if (!isMethodNotFoundError(err)) throw err;
    const effectiveInstruction = params.instruction || params.tone || 'Improve clarity';
    if (params.threadKey) {
      try {
        const legacy = await bridge.mail.adjustDraft(
          params.threadKey,
          params.text,
          effectiveInstruction
        );
        return {
          text: legacy.draft,
          draft: legacy.draft,
          originalText: params.text,
          toneApplied: params.tone ?? null,
          instruction: effectiveInstruction,
          writerUsed: params.writerOverride?.label ?? 'AI writer',
          modelUsed: params.writerOverride?.model ?? null,
        };
      } catch {
        // Fall through to deterministic local fallback
      }
    }
    const rewritten = applyLocalToneFallback(params.text, effectiveInstruction);
    return {
      text: rewritten,
      draft: rewritten,
      originalText: params.text,
      toneApplied: params.tone ?? null,
      instruction: effectiveInstruction,
      writerUsed: params.writerOverride?.label ?? 'AI writer',
      modelUsed: params.writerOverride?.model ?? null,
    };
  }
}

export async function callV14ComposeDraft(
  bridge: BridgeClient,
  params: {
    to: string | string[];
    subject?: string;
    direction: string;
    tone?: string;
    writerOverride?: WriterOverride | null;
  },
  requestId?: string
): Promise<{ draft: string; body: string; subject: string; writerUsed: string; modelUsed: string | null }> {
  const wireOverride = serializeWriterOverride(params.writerOverride);
  const toList = Array.isArray(params.to)
    ? params.to.map((s) => s.trim()).filter(Boolean)
    : params.to
        .split(/[,;\n]/)
        .map((s) => s.trim())
        .filter(Boolean);

  try {
    const res = await bridge.rpc<{
      draft?: string;
      body?: string;
      subject?: string;
      writerUsed?: string;
      modelUsed?: string | null;
    }>(
      'mail.composeDraft',
      {
        to: toList,
        ...(params.subject !== undefined ? { subject: params.subject } : {}),
        direction: params.direction,
        ...(params.tone ? { tone: params.tone } : {}),
        ...(wireOverride ? { writerOverride: wireOverride } : {}),
      },
      requestId ? { requestId } : undefined
    );
    const rawDraft = res.draft ?? res.body ?? '';
    const tonedDraft =
      params.tone && params.tone !== 'warm-concise' && !res.writerUsed
        ? applyLocalToneFallback(rawDraft, params.tone)
        : rawDraft;
    return {
      draft: tonedDraft,
      body: tonedDraft,
      subject: res.subject ?? params.subject ?? '',
      writerUsed: res.writerUsed ?? params.writerOverride?.label ?? 'AI writer',
      modelUsed: res.modelUsed ?? params.writerOverride?.model ?? null,
    };
  } catch (err) {
    throw err;
  }
}
