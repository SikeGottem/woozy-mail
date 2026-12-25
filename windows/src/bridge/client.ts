// Typed JSON-RPC 2.0 BridgeClient talking to window.woozy.rpc in Electron and seamlessly falling back to DemoBridgeAdapter in browser or when Swift WoozyMailBridge is unavailable.
import {
  BridgeRpcError,
  RPC_ERROR_CODE,
  type AccountsListResponse,
  type AIConnectionDeleteResult,
  type AIConnectionPresetsResult,
  type AIConnectionSaveParams,
  type AIConnectionSaveResult,
  type AIConnectionsListResult,
  type AIConnectionTestParams,
  type AIConnectionTestResult,
  type AIHealthDismissResult,
  type AIHealthGetResult,
  type AIRoutingPayload,
  type AIRoutingSetParams,
  type AISubscriptionLoginResult,
  type AISubscriptionProvider,
  type AISubscriptionsDetectResult,
  type AppearanceSettings,
  type BridgeEventMap,
  type BridgeEventName,
  type BridgeNotification,
  type BridgeStatusInfo,
  type CalendarEvent,
  type CalendarSet,
  type CalendarSnapshot,
  type ComposeFile,
  type ComposeNewEmailDraft,
  type EventDraft,
  type FlowAxis,
  type FlowLayoutResult,
  type FollowUp,
  type FreeTimesRange,
  type FreeTimesResult,
  type FTUEState,
  type FTUEUpdateParams,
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
  type InviteAnswer,
  type MailAccount,
  type MailBriefAllResult,
  type MailBriefSingleResult,
  type MailDraftParams,
  type MailDraftResult,
  type LooseEndsResponse,
  type MailLabel,
  type MailLabelsApplyResponse,
  type MailLabelsListResponse,
  type MailLabelsThreadsResponse,
  type MailSnapshot,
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
  type RpcCallOptions,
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
  type UpdateCheckResult,
  type UpdaterCheckOptions,
  type VoiceProfile,
  type WoozyPreloadApi,
  type WritingRewriteParams,
  type WritingRewriteResult,
  type WritingTonesResult,
} from '../types/models';
import { normalizeFlowLayoutResult } from '../utils/flowLayout';
import { DemoBridgeAdapter, type DemoScenarioName } from './demoFallback';

export type BridgeConnectionMode = 'electron' | 'demo';
export type BridgeClientConnectionState =
  | 'connecting'
  | 'electron'
  | 'demo'
  | 'reconnecting'
  | 'crashed';

export interface BridgeConnectionSnapshot {
  readonly mode: BridgeConnectionMode;
  readonly state: BridgeClientConnectionState;
  readonly bridgeStatus: BridgeStatusInfo | null;
  readonly bridgePid: number | null;
}

export interface BridgeClientOptions {
  /** 'auto' tries window.woozy.rpc first and falls back to DemoBridgeAdapter if unavailable. */
  preferredMode?: 'auto' | 'electron' | 'demo';
  /** Custom preload handle (defaults to window.woozy). */
  preload?: WoozyPreloadApi | null;
  /** Handshake timeout in ms before falling back to DemoBridgeAdapter in 'auto' mode (aligned with BridgeHost 10s default). */
  handshakeTimeoutMs?: number;
  /** Retry backoff schedule (ms) for transient bridge-starting errors during initial handshake. */
  handshakeRetryDelaysMs?: readonly number[];
  /** Enable BroadcastChannel cross-window demo sync when running in DemoBridgeAdapter. */
  crossWindowDemoSync?: boolean;
  /** Optional demo scenario when running in DemoBridgeAdapter (`standard` | `invites` | `signedOut` | `ftue` | `aiAlert` | `crowded`). */
  demoScenario?: DemoScenarioName;
}

type EventHandler<K extends BridgeEventName> = (payload: BridgeEventMap[K]) => void;
type AnyEventHandler = (notification: BridgeNotification) => void;
type ConnectionListener = (snapshot: BridgeConnectionSnapshot) => void;

const DEFAULT_HANDSHAKE_TIMEOUT_MS = 10_000;
const DEFAULT_HANDSHAKE_RETRY_DELAYS_MS = [150, 300, 500, 800, 1200] as const;

const SECRET_SCRUB_RE =
  /(password|passwd|refresh_token|access_token|device_code|client_secret|api_key|apiKey|x-api-key|x-goog-api-key)\s*[:=]\s*\S+/gi;
const BEARER_SCRUB_RE = /(bearer\s+)[A-Za-z0-9\-._~+/]+=*/gi;
const API_KEY_PREFIX_SCRUB_RE =
  /\b(?:sk-(?:ant-|proj-)?[A-Za-z0-9_-]{12,}|gsk_[A-Za-z0-9_-]{12,}|AIza[0-9A-Za-z_-]{20,}|ya29\.[0-9A-Za-z._-]{16,})\b/g;
const ENCODED_RPC_ERROR_PREFIX = 'WOOZY_RPC_ERROR:';

/** Hard safety blocklist mirroring WoozyMailCore `MailLabelSafety.forbiddenSafetyIDs` (JSON-RPC -32022). */
const FORBIDDEN_LABEL_IDS = new Set([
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

function assertNoForbiddenLabelIds(ids?: readonly unknown[]): void {
  if (!ids) return;
  for (const raw of ids) {
    if (typeof raw !== 'string') continue;
    const trimmed = raw.trim();
    if (FORBIDDEN_LABEL_IDS.has(trimmed.toUpperCase())) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.',
        { errorType: 'SAFETY_VIOLATION', forbiddenLabelId: trimmed }
      );
    }
  }
}

/** Scrubs sensitive tokens/passwords/API keys from any client-side error text (SECURITY.md). */
export function scrubErrorMessage(raw: string): string {
  return raw
    .replace(BEARER_SCRUB_RE, '$1<redacted>')
    .replace(SECRET_SCRUB_RE, '$1=<redacted>')
    .replace(API_KEY_PREFIX_SCRUB_RE, '<redacted>')
    .slice(0, 400);
}

function inferStrippedRpcError(message: string): {
  code: number;
  data: Record<string, unknown>;
} | null {
  const lower = message.toLowerCase();
  if (
    lower.includes('never deletes') ||
    lower.includes('hard delete is forbidden') ||
    lower.includes('trash, spam, or drafts')
  ) {
    return { code: RPC_ERROR_CODE.SAFETY_VIOLATION, data: { errorType: 'SAFETY_VIOLATION' } };
  }
  if (lower.includes('may have gone') || lower.includes('may have sent') || lower.includes('interrupted after dispatch')) {
    return {
      code: RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT,
      data: { errorType: 'SEND_UNKNOWN_MAY_HAVE_SENT', mayHaveSent: true },
    };
  }
  if (lower.includes('newer message arrived')) {
    return { code: RPC_ERROR_CODE.SEND_NEWER_MESSAGE, data: { errorType: 'SEND_NEWER_MESSAGE' } };
  }
  if (lower.includes('mentions an attachment')) {
    return {
      code: RPC_ERROR_CODE.MISSING_ATTACHMENT_CHECK,
      data: { errorType: 'MISSING_ATTACHMENT_CHECK' },
    };
  }
  if (lower.includes('exceed the 25 mb')) {
    return {
      code: RPC_ERROR_CODE.ATTACHMENT_TOO_LARGE,
      data: { errorType: 'ATTACHMENT_TOO_LARGE' },
    };
  }
  if (lower.includes('oauth') && (lower.includes('sign-in') || lower.includes('required'))) {
    return { code: RPC_ERROR_CODE.OAUTH_REQUIRED, data: { errorType: 'OAUTH_REQUIRED' } };
  }
  if (lower.includes('guessed') && lower.includes('confirm')) {
    return {
      code: RPC_ERROR_CODE.GUESSED_SERVERS_UNCONFIRMED,
      data: { errorType: 'GUESSED_SERVERS_UNCONFIRMED' },
    };
  }
  if (lower.includes('with guests') || lower.includes('read-only calendar')) {
    return {
      code: RPC_ERROR_CODE.CANNOT_EDIT_GUEST_EVENT,
      data: { errorType: 'CANNOT_EDIT_GUEST_EVENT' },
    };
  }
  if (lower.includes('wait on itself') || lower.includes('create a cycle')) {
    return { code: RPC_ERROR_CODE.STEP_MOVE_REFUSED, data: { errorType: 'STEP_MOVE_REFUSED' } };
  }
  if (lower.includes('modified after this change') || lower.includes('undo conflict')) {
    return { code: RPC_ERROR_CODE.UNDO_CONFLICT, data: { errorType: 'UNDO_CONFLICT' } };
  }
  if (lower.includes('not running') || lower.includes('still starting')) {
    return { code: RPC_ERROR_CODE.STORE_UNAVAILABLE, data: { errorType: 'STORE_UNAVAILABLE' } };
  }
  if (lower.includes('cancelled') || lower.includes('canceled')) {
    return { code: RPC_ERROR_CODE.REQUEST_CANCELLED, data: { errorType: 'REQUEST_CANCELLED' } };
  }
  return null;
}

function tryParseEncodedRpcError(rawMessage: string): BridgeRpcError | null {
  const idx = rawMessage.indexOf(ENCODED_RPC_ERROR_PREFIX);
  if (idx === -1) return null;
  try {
    const parsed = JSON.parse(rawMessage.slice(idx + ENCODED_RPC_ERROR_PREFIX.length)) as Record<
      string,
      unknown
    >;
    if (typeof parsed.code === 'number' && typeof parsed.message === 'string') {
      const data =
        parsed.data && typeof parsed.data === 'object'
          ? (parsed.data as Record<string, unknown>)
          : {};
      return new BridgeRpcError(parsed.code, scrubErrorMessage(parsed.message), data);
    }
  } catch {
    // Fall through to normal parsing
  }
  return null;
}

export function normalizeBridgeError(err: unknown): BridgeRpcError {
  if (err instanceof BridgeRpcError) return err;
  if (err && typeof err === 'object') {
    const obj = err as Record<string, unknown>;
    if (typeof obj.code === 'number' && typeof obj.message === 'string') {
      const data =
        obj.data && typeof obj.data === 'object' ? (obj.data as Record<string, unknown>) : {};
      return new BridgeRpcError(obj.code, scrubErrorMessage(obj.message), data);
    }
    // Support Error.cause carrying structured { code, message, data } across realms
    if (obj.cause && typeof obj.cause === 'object') {
      const cause = obj.cause as Record<string, unknown>;
      if (typeof cause.code === 'number' && typeof cause.message === 'string') {
        const data =
          cause.data && typeof cause.data === 'object'
            ? (cause.data as Record<string, unknown>)
            : {};
        return new BridgeRpcError(cause.code, scrubErrorMessage(cause.message), data);
      }
    }
    if (typeof obj.message === 'string') {
      const encoded = tryParseEncodedRpcError(obj.message);
      if (encoded) return encoded;
      const scrubbed = scrubErrorMessage(obj.message);
      const inferred = inferStrippedRpcError(scrubbed);
      if (inferred) {
        return new BridgeRpcError(inferred.code, scrubbed, inferred.data);
      }
      return new BridgeRpcError(RPC_ERROR_CODE.INTERNAL_ERROR, scrubbed);
    }
  }
  const raw = String(err ?? 'Unknown bridge error');
  const encoded = tryParseEncodedRpcError(raw);
  if (encoded) return encoded;
  return new BridgeRpcError(RPC_ERROR_CODE.INTERNAL_ERROR, scrubErrorMessage(raw));
}

function isTransientStartupError(err: BridgeRpcError): boolean {
  if (err.code === RPC_ERROR_CODE.STORE_UNAVAILABLE) return true;
  const msg = err.message.toLowerCase();
  return (
    msg.includes('not running') ||
    msg.includes('still starting') ||
    msg.includes('bridge is starting') ||
    msg.includes('starting up') ||
    msg.includes('econnrefused')
  );
}

function sleepMs(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function normalizeAddressList(input: string | string[] | undefined): string[] {
  if (Array.isArray(input)) {
    return input.map((s) => String(s).trim()).filter(Boolean);
  }
  if (typeof input === 'string') {
    return input
      .split(/[,;\n]/)
      .map((s) => s.trim())
      .filter(Boolean);
  }
  return [];
}

function getDefaultPreload(): WoozyPreloadApi | null {
  if (
    typeof window !== 'undefined' &&
    window.woozy &&
    (typeof window.woozy.rpcEnvelope === 'function' || typeof window.woozy.rpc === 'function')
  ) {
    return window.woozy;
  }
  return null;
}

/**
 * Strongly-typed frontend RPC client for WoozyMailBridge.
 * Automatically uses Electron's `window.woozy.rpc` (or `rpcEnvelope`) when available,
 * retries transient startup races cleanly, and falls back to `DemoBridgeAdapter` for instant
 * interactive preview in a browser or when the Swift binary is unavailable.
 */
export class BridgeClient {
  private readonly preferredMode: 'auto' | 'electron' | 'demo';
  private readonly handshakeTimeoutMs: number;
  private readonly handshakeRetryDelaysMs: readonly number[];
  private readonly crossWindowDemoSync?: boolean;
  private readonly demoScenario?: DemoScenarioName;
  private readonly preloadOverride?: WoozyPreloadApi | null;
  private activeMode: BridgeConnectionMode;
  private connState: BridgeClientConnectionState;
  private lastBridgeStatus: BridgeStatusInfo | null = null;
  private lastBridgePid: number | null = null;
  private fallbackReason: 'explicit' | 'startup-failed' | 'no-preload' | null = null;
  private demoAdapter: DemoBridgeAdapter | null = null;
  private initialized = false;
  private initPromise: Promise<SystemHelloResult> | null = null;
  private unsubscribePreload: (() => void) | null = null;
  private unsubscribeDemo: (() => void) | null = null;
  private typedListeners = new Map<BridgeEventName, Set<EventHandler<BridgeEventName>>>();
  private anyListeners = new Set<AnyEventHandler>();
  private connectionListeners = new Set<ConnectionListener>();

  constructor(options: BridgeClientOptions = {}) {
    this.preferredMode = options.preferredMode ?? 'auto';
    this.preloadOverride = options.preload;
    this.handshakeTimeoutMs = options.handshakeTimeoutMs ?? DEFAULT_HANDSHAKE_TIMEOUT_MS;
    this.handshakeRetryDelaysMs =
      options.handshakeRetryDelaysMs ?? DEFAULT_HANDSHAKE_RETRY_DELAYS_MS;
    this.crossWindowDemoSync = options.crossWindowDemoSync;
    this.demoScenario = options.demoScenario;

    const preload = this.resolvePreload();
    if (this.preferredMode === 'demo' || (!preload && this.preferredMode === 'auto')) {
      this.activeMode = 'demo';
      this.connState = 'demo';
      this.fallbackReason = this.preferredMode === 'demo' ? 'explicit' : 'no-preload';
      this.ensureDemoAdapter();
    } else {
      this.activeMode = 'electron';
      this.connState = 'connecting';
    }
  }

  get mode(): BridgeConnectionMode {
    return this.activeMode;
  }

  get isDemo(): boolean {
    return this.activeMode === 'demo';
  }

  get connectionState(): BridgeClientConnectionState {
    return this.connState;
  }

  get bridgeStatus(): BridgeStatusInfo | null {
    return this.lastBridgeStatus;
  }

  get bridgePid(): number | null {
    return this.lastBridgePid;
  }

  get canReconnectLive(): boolean {
    return Boolean(this.resolvePreload()) && this.preferredMode !== 'demo';
  }

  get connectionSnapshot(): BridgeConnectionSnapshot {
    return {
      mode: this.activeMode,
      state: this.connState,
      bridgeStatus: this.lastBridgeStatus,
      bridgePid: this.lastBridgePid,
    };
  }

  /** Subscribes to live connection mode/state changes (electron, demo, connecting, reconnecting). */
  onConnectionChange(listener: ConnectionListener): () => void {
    this.connectionListeners.add(listener);
    return () => {
      this.connectionListeners.delete(listener);
    };
  }

  private emitConnectionChange(): void {
    const snap = this.connectionSnapshot;
    for (const listener of this.connectionListeners) {
      try {
        listener(snap);
      } catch {
        // Isolate listener errors
      }
    }
  }

  private resolvePreload(): WoozyPreloadApi | null {
    if (this.preloadOverride !== undefined) return this.preloadOverride;
    return getDefaultPreload();
  }

  private ensureDemoAdapter(): DemoBridgeAdapter {
    if (!this.demoAdapter) {
      this.demoAdapter = new DemoBridgeAdapter(new Date(), {
        crossWindowSync: this.crossWindowDemoSync,
        scenario: this.demoScenario,
      });
      this.unsubscribeDemo = this.demoAdapter.subscribe((n) => this.dispatchNotification(n));
    }
    return this.demoAdapter;
  }

  private async invokePreloadRpc<TResult>(
    preload: WoozyPreloadApi,
    method: string,
    params: Record<string, unknown>,
    options?: RpcCallOptions
  ): Promise<TResult> {
    if (typeof preload.rpcEnvelope === 'function') {
      const envelope = await preload.rpcEnvelope<TResult>(method, params, options);
      if (!envelope || !envelope.ok) {
        const errObj = envelope?.error;
        throw new BridgeRpcError(
          errObj?.code ?? RPC_ERROR_CODE.INTERNAL_ERROR,
          scrubErrorMessage(errObj?.message ?? 'Bridge RPC call failed.'),
          errObj?.data ?? {}
        );
      }
      return envelope.result as TResult;
    }
    return preload.rpc<TResult>(method, params, options);
  }

  private wirePreloadNotifications(preload: WoozyPreloadApi): void {
    if (this.unsubscribePreload) return;
    const attach = preload.onNotification ?? preload.onEvent;
    if (typeof attach === 'function') {
      this.unsubscribePreload = attach((notification) => {
        if (!notification || typeof notification.method !== 'string') return;
        if (notification.method === 'bridge.status' && notification.params) {
          const info = notification.params as unknown as BridgeStatusInfo;
          this.lastBridgeStatus = info;
          if (this.activeMode === 'electron') {
            if (info.state === 'starting') {
              this.connState = 'reconnecting';
            } else if (info.state === 'crashed') {
              this.connState = info.nextRestartMs != null ? 'reconnecting' : 'crashed';
            } else if (info.state === 'ready') {
              this.connState = 'electron';
              if (typeof info.pid === 'number') {
                this.lastBridgePid = info.pid;
              }
            }
          } else if (info.state === 'ready' && typeof info.pid === 'number') {
            this.lastBridgePid = info.pid;
          }
          this.emitConnectionChange();

          // If we fell back to demo only due to a startup race, auto-upgrade once BridgeHost reports ready.
          if (
            info.state === 'ready' &&
            this.activeMode === 'demo' &&
            this.fallbackReason === 'startup-failed' &&
            this.preferredMode === 'auto'
          ) {
            void this.reconnect().catch(() => {});
          }
        }
        this.dispatchNotification(notification as unknown as BridgeNotification);
      });
    }
  }

  private dispatchNotification(notification: BridgeNotification): void {
    const specific = this.typedListeners.get(notification.method);
    if (specific) {
      for (const fn of specific) {
        try {
          fn(notification.params);
        } catch {
          // Isolate listener errors.
        }
      }
    }
    for (const fn of this.anyListeners) {
      try {
        fn(notification);
      } catch {
        // Isolate listener errors.
      }
    }
  }

  /** Subscribes to a specific bridge push notification topic. */
  on<K extends BridgeEventName>(event: K, handler: EventHandler<K>): () => void {
    let bucket = this.typedListeners.get(event);
    if (!bucket) {
      bucket = new Set();
      this.typedListeners.set(event, bucket);
    }
    const wrapped = handler as EventHandler<BridgeEventName>;
    bucket.add(wrapped);
    return () => {
      bucket?.delete(wrapped);
    };
  }

  /** Subscribes to all push notifications from either Electron bridge or DemoBridgeAdapter. */
  onAny(handler: AnyEventHandler): () => void {
    this.anyListeners.add(handler);
    return () => {
      this.anyListeners.delete(handler);
    };
  }

  /** Tears down active push subscriptions and demo broadcast channels. */
  dispose(): void {
    this.unsubscribePreload?.();
    this.unsubscribePreload = null;
    this.unsubscribeDemo?.();
    this.unsubscribeDemo = null;
    this.demoAdapter?.dispose();
    this.typedListeners.clear();
    this.anyListeners.clear();
    this.connectionListeners.clear();
  }

  private async attemptElectronHandshake(preload: WoozyPreloadApi): Promise<SystemHelloResult> {
    const startedAt = Date.now();
    const deadline = startedAt + this.handshakeTimeoutMs;
    const helloParams = {
      clientName: 'WoozyMailWindows',
      clientVersion: '0.14.3',
      protocolVersion: '1.0',
    };

    let lastErr: BridgeRpcError | null = null;
    const maxAttempts = this.handshakeRetryDelaysMs.length + 1;

    for (let attempt = 0; attempt < maxAttempts; attempt += 1) {
      const remaining = deadline - Date.now();
      if (remaining <= 0) {
        throw lastErr ?? new BridgeRpcError(RPC_ERROR_CODE.STORE_UNAVAILABLE, 'Bridge handshake timed out.', { errorType: 'STORE_UNAVAILABLE' });
      }

      let timeoutHandle: ReturnType<typeof setTimeout> | undefined;
      try {
        const hello = await Promise.race<SystemHelloResult>([
          this.invokePreloadRpc<SystemHelloResult>(preload, 'system.hello', helloParams, {
            timeoutMs: remaining,
          }),
          new Promise<never>((_, reject) => {
            timeoutHandle = setTimeout(
              () => reject(new BridgeRpcError(RPC_ERROR_CODE.STORE_UNAVAILABLE, 'Bridge handshake timed out.', { errorType: 'STORE_UNAVAILABLE' })),
              remaining
            );
          }),
        ]);
        if (timeoutHandle) clearTimeout(timeoutHandle);
        return hello;
      } catch (err) {
        if (timeoutHandle) clearTimeout(timeoutHandle);
        const normalized = normalizeBridgeError(err);
        lastErr = normalized;

        // Only retry transient bridge startup errors (e.g. BridgeHost still spawning WoozyMailBridge).
        const canRetry =
          attempt < this.handshakeRetryDelaysMs.length &&
          isTransientStartupError(normalized) &&
          Date.now() < deadline;
        if (!canRetry) {
          throw normalized;
        }
        const delay = Math.min(this.handshakeRetryDelaysMs[attempt], Math.max(0, deadline - Date.now()));
        if (delay > 0) {
          await sleepMs(delay);
        }
      }
    }

    throw lastErr ?? new BridgeRpcError(RPC_ERROR_CODE.STORE_UNAVAILABLE, 'Bridge handshake failed.', { errorType: 'STORE_UNAVAILABLE' });
  }

  /**
   * Performs the initial `system.hello` handshake.
   * In `'auto'` mode, retries transient Electron startup races before transparently falling back
   * to `DemoBridgeAdapter` if Electron bridge isn't spawned.
   */
  async connect(): Promise<SystemHelloResult> {
    if (this.initPromise) return this.initPromise;

    this.initPromise = (async () => {
      const preload = this.resolvePreload();
      if (this.preferredMode === 'demo' || this.fallbackReason === 'explicit' || !preload) {
        this.activeMode = 'demo';
        this.connState = 'demo';
        this.fallbackReason =
          this.preferredMode === 'demo' || this.fallbackReason === 'explicit'
            ? 'explicit'
            : 'no-preload';
        this.initialized = true;
        this.emitConnectionChange();
        return this.ensureDemoAdapter().rpc<SystemHelloResult>('system.hello', {
          clientName: 'WoozyMailWindows',
          clientVersion: '0.14.3',
          protocolVersion: '1.0',
        });
      }

      this.connState = 'connecting';
      this.wirePreloadNotifications(preload);
      this.emitConnectionChange();

      try {
        const hello = await this.attemptElectronHandshake(preload);
        this.activeMode = 'electron';
        this.connState = 'electron';
        this.fallbackReason = null;
        this.initialized = true;
        this.emitConnectionChange();
        return hello;
      } catch (err) {
        const normalized = normalizeBridgeError(err);
        if (this.preferredMode === 'electron') {
          this.initPromise = null;
          throw normalized;
        }
        // Seamless fallback to interactive demo mode when Swift bridge isn't running
        this.activeMode = 'demo';
        this.connState = 'demo';
        this.fallbackReason = 'startup-failed';
        this.initialized = true;
        this.emitConnectionChange();
        return this.ensureDemoAdapter().rpc<SystemHelloResult>('system.hello', {
          clientName: 'WoozyMailWindows',
          clientVersion: '0.14.3',
          protocolVersion: '1.0',
        });
      }
    })();

    return this.initPromise;
  }

  /** Re-attempts the Electron bridge handshake (e.g. after BridgeHost finishes starting or restarts). */
  async reconnect(): Promise<SystemHelloResult> {
    const preload = this.resolvePreload();
    if (!preload || this.preferredMode === 'demo') {
      return this.connect();
    }
    this.connState = 'reconnecting';
    this.emitConnectionChange();
    this.wirePreloadNotifications(preload);
    try {
      const hello = await this.attemptElectronHandshake(preload);
      this.unsubscribeDemo?.();
      this.unsubscribeDemo = null;
      this.demoAdapter?.dispose();
      this.demoAdapter = null;
      this.activeMode = 'electron';
      this.connState = 'electron';
      this.fallbackReason = null;
      this.initialized = true;
      this.initPromise = Promise.resolve(hello);
      this.emitConnectionChange();
      return hello;
    } catch (err) {
      const normalized = normalizeBridgeError(err);
      this.connState = this.activeMode === 'electron' ? 'electron' : 'demo';
      this.emitConnectionChange();
      throw normalized;
    }
  }

  /** Switches explicitly to demo mode (useful for previewing or offline recovery). */
  useDemoMode(): void {
    this.unsubscribePreload?.();
    this.unsubscribePreload = null;
    this.activeMode = 'demo';
    this.connState = 'demo';
    this.fallbackReason = 'explicit';
    this.initPromise = null;
    this.initialized = false;
    this.ensureDemoAdapter();
    this.emitConnectionChange();
  }

  /** Exits interactive Demo Mode and reconnects to the live Electron Swift bridge. */
  async reconnectLive(): Promise<SystemHelloResult> {
    const preload = this.resolvePreload();
    if (!preload) {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.STORE_UNAVAILABLE,
        'Electron bridge is unavailable.',
        { errorType: 'STORE_UNAVAILABLE' }
      );
    }
    this.connState = 'reconnecting';
    this.emitConnectionChange();
    try {
      const hello = await this.attemptElectronHandshake(preload);
      this.unsubscribeDemo?.();
      this.unsubscribeDemo = null;
      this.demoAdapter?.dispose();
      this.demoAdapter = null;
      this.activeMode = 'electron';
      this.connState = 'electron';
      this.fallbackReason = null;
      this.initialized = true;
      this.initPromise = Promise.resolve(hello);
      this.wirePreloadNotifications(preload);
      this.emitConnectionChange();
      return hello;
    } catch (err) {
      const normalized = normalizeBridgeError(err);
      this.connState = this.activeMode === 'electron' ? 'electron' : 'demo';
      this.emitConnectionChange();
      throw normalized;
    }
  }

  /** Low-level JSON-RPC 2.0 invocation with safety checks and automatic fallback. */
  async rpc<TResult = unknown>(
    method: string,
    params: Record<string, unknown> = {},
    options?: RpcCallOptions
  ): Promise<TResult> {
    // Defense-in-depth per CONTRACT.md: client also refuses any mail delete/trash RPC
    // and any label mutation touching TRASH, SPAM, or DRAFT before IPC dispatch.
    if (method === 'mail.delete' || method === 'mail.trash') {
      throw new BridgeRpcError(
        RPC_ERROR_CODE.SAFETY_VIOLATION,
        'Woozy Mail never deletes mail. Archive instead.',
        { errorType: 'SAFETY_VIOLATION' }
      );
    }
    if (method === 'mail.labels.apply') {
      if (Array.isArray(params.addLabelIds)) assertNoForbiddenLabelIds(params.addLabelIds);
      if (Array.isArray(params.removeLabelIds)) assertNoForbiddenLabelIds(params.removeLabelIds);
    } else if (method === 'mail.labels.create') {
      assertNoForbiddenLabelIds([params.name]);
    } else if (method === 'mail.labels.update') {
      assertNoForbiddenLabelIds([params.labelId, params.name]);
    } else if (method === 'mail.labels.threads') {
      assertNoForbiddenLabelIds([params.labelId]);
    } else if (method === 'mail.labels.setAiRule') {
      assertNoForbiddenLabelIds([params.labelId]);
    } else if (method === 'mail.labels.dismissSuggestion') {
      assertNoForbiddenLabelIds([params.labelId]);
    }

    if (!this.initialized && method !== 'system.hello') {
      await this.connect();
    }

    if (this.activeMode === 'electron') {
      const preload = this.resolvePreload();
      if (preload) {
        try {
          return await this.invokePreloadRpc<TResult>(preload, method, params, options);
        } catch (err) {
          throw normalizeBridgeError(err);
        }
      }
      if (this.preferredMode === 'electron') {
        throw new BridgeRpcError(
          RPC_ERROR_CODE.STORE_UNAVAILABLE,
          'Electron bridge is unavailable.',
          { errorType: 'STORE_UNAVAILABLE' }
        );
      }
      this.activeMode = 'demo';
      this.connState = 'demo';
      this.emitConnectionChange();
    }

    try {
      return await this.ensureDemoAdapter().rpc<TResult>(method, params);
    } catch (err) {
      throw normalizeBridgeError(err);
    }
  }

  /** Sends a JSON-RPC cancellation notification (`$/cancelRequest`) when supported by Electron preload. */
  async cancelRequest(requestId: string | number): Promise<void> {
    if (this.activeMode !== 'electron') return;
    const preload = this.resolvePreload();
    await preload?.cancelRequest?.(requestId);
  }

  // MARK: - Strongly-Typed Domain Namespaces

  readonly system = {
    hello: () => this.connect(),
    status: () => this.rpc<SyncStatus>('system.status'),
    ping: (nonce?: string) =>
      this.rpc<SystemPingResult>('system.ping', nonce ? { nonce } : {}),
  };

  readonly service = {
    state: () => this.rpc<ServiceStateResult>('service.state'),
  };

  readonly home = {
    snapshot: () => this.rpc<HomeSnapshot>('home.snapshot'),
  };

  readonly mail = {
    snapshot: (opts?: { includeArchived?: boolean; includeContacts?: boolean }) =>
      this.rpc<MailSnapshot>('mail.snapshot', opts ?? {}),
    refresh: () =>
      this.rpc<{ synced: boolean; lastSync: string | null; accountErrors: Record<string, string> }>(
        'mail.refresh'
      ),
    thread: (
      threadKey: string,
      opts?: { loadRemoteImages?: boolean; blockTrackers?: boolean; readBriefIfMissing?: boolean }
    ) => this.rpc<ThreadDetailResponse>('mail.thread', { threadKey, ...opts }),
    brief: ((params: { threadKey: string; force?: boolean } | { rebriefAll: true }) =>
      this.rpc<MailBriefSingleResult | MailBriefAllResult>(
        'mail.brief',
        params as Record<string, unknown>
      )) as {
      (params: { threadKey: string; force?: boolean }): Promise<MailBriefSingleResult>;
      (params: { rebriefAll: true }): Promise<MailBriefAllResult>;
    },
    rebriefInbox: () => this.rpc<{ ok: true; count: number }>('mail.rebriefInbox'),
    search: (
      query: string,
      opts?: { limit?: number; progressive?: boolean; searchId?: string }
    ) =>
      this.rpc<{ query: string; rows: InboxRow[]; partialErrors: Record<string, string> }>(
        'mail.search',
        { query, ...opts }
      ),
    archive: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey: string }>('mail.archive', { threadKey }),
    unarchive: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey: string }>('mail.unarchive', { threadKey }),
    markRead: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey: string }>('mail.markRead', { threadKey }),
    markUnread: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey: string }>('mail.markUnread', { threadKey }),
    setStarred: (threadKey: string, starred: boolean) =>
      this.rpc<{ ok: true; threadKey: string; starred: boolean }>('mail.setStarred', {
        threadKey,
        starred,
      }),
    snooze: (threadKey: string, until: string) =>
      this.rpc<{ ok: true; snooze: Snooze }>('mail.snooze', { threadKey, until }),
    unsnooze: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey: string }>('mail.unsnooze', { threadKey }),
    markHandled: (threadKey: string, handled: boolean) =>
      this.rpc<{ ok: true; threadKey: string; handledMessageId: string | null }>(
        'mail.markHandled',
        { threadKey, handled }
      ),
    draft: (params: MailDraftParams) =>
      this.rpc<MailDraftResult>('mail.draft', params as unknown as Record<string, unknown>),
    draftReply: (
      threadKey: string,
      direction: string,
      facts?: string[],
      opts?: Omit<MailDraftParams, 'threadKey' | 'direction' | 'facts'>
    ) =>
      this.rpc<MailDraftResult>('mail.draftReply', {
        threadKey,
        direction,
        ...(facts ? { facts } : {}),
        ...(opts ?? {}),
      }),
    adjustDraft: (threadKey: string, draft: string, instruction: string) =>
      this.rpc<{ threadKey: string; draft: string }>('mail.adjustDraft', {
        threadKey,
        draft,
        instruction,
      }),
    composeDraft: async (params: {
      to: string | string[];
      subject?: string;
      direction?: string;
      instruction?: string;
      tone?: string;
      writerOverride?: Record<string, unknown>;
    }): Promise<{
      draft: string;
      subject: string;
      body: string;
      writerUsed?: string;
      modelUsed?: string | null;
      toneApplied?: string;
    }> => {
      const toList = normalizeAddressList(params.to);
      const direction = (params.direction ?? params.instruction ?? '').trim();
      const res = await this.rpc<{
        draft?: string;
        subject?: string;
        body?: string;
        writerUsed?: string;
        modelUsed?: string | null;
        toneApplied?: string;
      }>(
        'mail.composeDraft',
        {
          to: toList,
          ...(params.subject !== undefined ? { subject: params.subject } : {}),
          direction,
          ...(params.tone ? { tone: params.tone } : {}),
          ...(params.writerOverride ? { writerOverride: params.writerOverride } : {}),
        }
      );
      const draft = res.draft ?? res.body ?? '';
      return {
        draft,
        body: res.body ?? draft,
        subject: res.subject ?? params.subject ?? '',
        ...(res.writerUsed !== undefined ? { writerUsed: res.writerUsed } : {}),
        ...(res.modelUsed !== undefined ? { modelUsed: res.modelUsed } : {}),
        ...(res.toneApplied !== undefined ? { toneApplied: res.toneApplied } : {}),
      };
    },
    sendReply: (params: {
      threadKey: string;
      body: string;
      replyAll: boolean;
      files?: ComposeFile[];
      answering?: string | null;
      skipAttachmentCheck?: boolean;
      sendAnyway?: boolean;
    }) =>
      this.rpc<{ sent: true; threadKey: string; messageId: string }>('mail.sendReply', params),
    sendNew: (params: {
      accountId: string;
      to: string[];
      cc?: string[];
      bcc?: string[];
      subject: string;
      body: string;
      files?: ComposeFile[];
      skipAttachmentCheck?: boolean;
    }) =>
      this.rpc<{ sent: true; accountId: string; messageId: string }>('mail.sendNew', params),
    attachment: (params: {
      threadKey: string;
      messageId: string;
      attachmentId: string;
      name: string;
    }) =>
      this.rpc<{
        localPath: string;
        name: string;
        size: number;
        mimeType: string;
        quarantined: boolean;
      }>('mail.attachment', params),
    makeTask: (params: {
      threadKey: string;
      title?: string;
      project?: string | null;
      priority?: TaskPriority;
      includeDeadline?: boolean;
      /** Deprecated alias: passing `dueDate: null` disables brief deadline attachment (`includeDeadline: false`). Arbitrary dates are never sent per CONTRACT.md. */
      dueDate?: string | null;
    }) => {
      const includeDeadline =
        params.includeDeadline !== undefined
          ? params.includeDeadline
          : params.dueDate === null
            ? false
            : true;
      const wireParams: Record<string, unknown> = {
        threadKey: params.threadKey,
        includeDeadline,
      };
      if (params.title !== undefined) wireParams.title = params.title;
      if (params.project !== undefined) wireParams.project = params.project;
      if (params.priority !== undefined) wireParams.priority = params.priority;
      return this.rpc<{ link: TaskLink }>('mail.makeTask', wireParams);
    },
    completeTask: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey?: string; changeId?: string | null }>('mail.completeTask', {
        threadKey,
      }),
    undoTask: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey?: string }>('mail.undoTask', { threadKey }),
    setFollowUp: (threadKey: string, due: string) =>
      this.rpc<{ ok: true; followUp: FollowUp }>('mail.setFollowUp', { threadKey, due }),
    clearFollowUp: (threadKey: string) =>
      this.rpc<{ ok: true; threadKey?: string }>('mail.clearFollowUp', { threadKey }),
    /** With `look` every mailbox is read (reads only); without, what is already known is sorted again at once. */
    looseEnds: (look: boolean) => this.rpc<LooseEndsResponse>('mail.looseEnds', { look }),
    /** "Nothing more is needed" on a thread or a draft, or takes that back. Changes nothing in the mailbox. */
    setLetGo: (key: string, on: boolean) =>
      this.rpc<{ ok: true; key: string }>('mail.setLetGo', { key, on }),
    setSenderRule: (address: string, rule: SenderRule | null) =>
      this.rpc<{ ok: true; address?: string; rule?: SenderRule | null }>('mail.setSenderRule', {
        address,
        rule,
      }),
    labelsList: (accountId?: string) =>
      this.rpc<MailLabelsListResponse>(
        'mail.labels.list',
        accountId ? { accountId } : {}
      ),
    labelsCreate: (params: { accountId: string; name: string; colorHex?: string | null }) =>
      this.rpc<{ label: MailLabel }>('mail.labels.create', params),
    labelsUpdate: (params: {
      accountId: string;
      labelId: string;
      name: string;
      colorHex?: string | null;
    }) => this.rpc<{ label: MailLabel }>('mail.labels.update', params),
    labelsApply: (params: {
      threadKey: string;
      addLabelIds?: string[];
      removeLabelIds?: string[];
    }) => this.rpc<MailLabelsApplyResponse>('mail.labels.apply', params),
    labelsThreads: (params: { accountId: string; labelId: string; limit?: number }) =>
      this.rpc<MailLabelsThreadsResponse>('mail.labels.threads', params),
    labelsSetAiRule: (params: {
      accountId: string;
      labelId: string;
      autoApply: boolean;
      aiRule?: string | null;
    }) => this.rpc<{ label: MailLabel }>('mail.labels.setAiRule', params),
    labelsDismissSuggestion: (params: { threadKey: string; labelId: string }) =>
      this.rpc<{ ok: true }>('mail.labels.dismissSuggestion', params),
    scheduledList: () =>
      this.rpc<{ items: ScheduledSend[]; clockArmed: boolean }>('mail.scheduled.list'),
    scheduledCreate: (params: {
      sendAt: string;
      accountId: string;
      threadKey: string | null;
      replyAll?: boolean;
      answering?: string | null;
      to: string[];
      cc?: string[];
      bcc?: string[];
      subject: string;
      body: string;
      files?: ComposeFile[];
      name: string;
      skipAttachmentCheck?: boolean;
    }) => this.rpc<{ item: ScheduledSend }>('mail.scheduled.create', params),
    scheduledUpdate: (params: {
      id: string;
      sendAt?: string;
      subject?: string;
      body?: string;
      to?: string[];
      cc?: string[];
      bcc?: string[];
      replyAll?: boolean;
      retryFailed?: boolean;
    }) => this.rpc<{ item: ScheduledSend }>('mail.scheduled.update', params),
    scheduledCancel: (id: string, restoreToDraft = true) =>
      this.rpc<{
        cancelled: true;
        id: string;
        restoredDraft: ParkedDraft | ComposeNewEmailDraft | null;
      }>('mail.scheduled.cancel', { id, restoreToDraft }),
    draftsList: () => this.rpc<{ drafts: SavedDrafts }>('mail.drafts.list'),
    draftsSaveReply: (threadKey: string, reply: ParkedDraft) =>
      this.rpc<{ saved: true }>('mail.drafts.save', { kind: 'reply', threadKey, reply }),
    draftsSaveNewEmail: async (newEmail: ComposeNewEmailDraft | null): Promise<{ saved: true }> => {
      if (newEmail === null) {
        await this.rpc<{ deleted: true }>('mail.drafts.delete', { kind: 'newEmail' });
        return { saved: true };
      }
      return this.rpc<{ saved: true }>('mail.drafts.save', { kind: 'newEmail', newEmail });
    },
    draftsDeleteReply: (threadKey: string) =>
      this.rpc<{ deleted: true }>('mail.drafts.delete', { kind: 'reply', threadKey }),
    draftsDeleteNewEmail: () =>
      this.rpc<{ deleted: true }>('mail.drafts.delete', { kind: 'newEmail' }),
  };

  readonly writing = {
    rewrite: (params: WritingRewriteParams) =>
      this.rpc<WritingRewriteResult>('writing.rewrite', params as unknown as Record<string, unknown>),
    tones: () => this.rpc<WritingTonesResult>('writing.tones'),
    snippets: {
      list: () => this.rpc<{ snippets: ReplySnippet[] }>('writing.snippets.list'),
      save: (params: { id?: string; name: string; shortcut?: string; body: string }) =>
        this.rpc<{ saved: true; snippet: ReplySnippet }>('writing.snippets.save', params),
      delete: (id: string) =>
        this.rpc<{ deleted: true; id: string }>('writing.snippets.delete', { id }),
    },
  };

  readonly accounts = {
    list: () => this.rpc<AccountsListResponse>('accounts.list'),
    updateMeta: (params: {
      accountId: string;
      label?: string;
      colorIndex?: number;
      hidden?: boolean;
      signature?: string | null;
    }) => this.rpc<{ ok: true; account: MailAccount }>('accounts.updateMeta', params),
    addGmail: (params: { email: string; label?: string; colorIndex?: number }) =>
      this.rpc<{ added: true; account: MailAccount }>('accounts.addGmail', params),
    gmail: {
      startOAuth: (params?: { loginHint?: string; label?: string; colorIndex?: number }) =>
        this.rpc<GmailOAuthStartResult>('accounts.gmail.startOAuth', params ?? {}),
      oauthStatus: (params?: { sessionId?: string; cancel?: boolean }) =>
        this.rpc<GmailOAuthStatusResult>('accounts.gmail.oauthStatus', params ?? {}),
      signOut: (params: { email?: string; accountId?: string }) =>
        this.rpc<GmailSignOutResult>('accounts.gmail.signOut', params),
      listNative: () => this.rpc<GmailListNativeResult>('accounts.gmail.listNative'),
      signIn: (params?: {
        mode?: 'oauth' | 'gog';
        email?: string;
        loginHint?: string;
        label?: string;
        colorIndex?: number;
        wait?: boolean;
      }) =>
        this.rpc<
          GmailOAuthStartResult | GmailOAuthStatusResult | { added: true; account: MailAccount }
        >('accounts.gmail.signIn', params ?? {}),
      importOAuthClient: (params: { path?: string; json?: string; reset?: boolean }) =>
        this.rpc<GmailImportOAuthClientResult>('accounts.gmail.importOAuthClient', params),
    },
    outlookDeviceStart: (params?: {
      clientId?: string;
      tenant?: string;
      label?: string;
      colorIndex?: number;
    }) => this.rpc<OutlookDeviceStartResult>('accounts.outlookDeviceStart', params ?? {}),
    outlookDevicePoll: (sessionId: string, cancel = false) =>
      this.rpc<OutlookDevicePollResult>('accounts.outlookDevicePoll', { sessionId, cancel }),
    testImap: (params: {
      email: string;
      password: string;
      imap?: Partial<ImapEndpoint>;
      smtp?: Partial<ImapEndpoint>;
      confirmGuessedServers?: boolean;
    }) => this.rpc<ImapTestResult>('accounts.testImap', params),
    addImap: (params: {
      email: string;
      password: string;
      label?: string;
      colorIndex?: number;
      imap?: Partial<ImapEndpoint>;
      smtp?: Partial<ImapEndpoint>;
      confirmGuessedServers?: boolean;
    }) => this.rpc<{ added: true; account: MailAccount }>('accounts.addImap', params),
    remove: (accountId: string) =>
      this.rpc<{
        removed: true;
        accountId: string;
        kind: MailAccount['kind'];
        manualRevokeCommand: string | null;
      }>('accounts.remove', { accountId }),
  };

  readonly ai = {
    connections: {
      list: () => this.rpc<AIConnectionsListResult>('ai.connections.list'),
      presets: () => this.rpc<AIConnectionPresetsResult>('ai.connections.presets'),
      save: (params: AIConnectionSaveParams) =>
        this.rpc<AIConnectionSaveResult>(
          'ai.connections.save',
          params as unknown as Record<string, unknown>
        ),
      delete: (id: string, clearApiKey = true) =>
        this.rpc<AIConnectionDeleteResult>('ai.connections.delete', { id, clearApiKey }),
      test: (params: AIConnectionTestParams) =>
        this.rpc<AIConnectionTestResult>(
          'ai.connections.test',
          params as unknown as Record<string, unknown>
        ),
      startGoogleGeminiOAuth: (params?: { loginHint?: string; enableConnection?: boolean }) =>
        this.rpc<GeminiOAuthStartResult>(
          'ai.connections.startGoogleGeminiOAuth',
          params ?? {}
        ),
      googleGeminiOAuthStatus: (params?: { sessionId?: string; cancel?: boolean }) =>
        this.rpc<GeminiOAuthStatusResult>(
          'ai.connections.googleGeminiOAuthStatus',
          params ?? {}
        ),
      signOutGoogleGemini: () =>
        this.rpc<GeminiSignOutResult>('ai.connections.signOutGoogleGemini'),
    },
    routing: {
      get: () => this.rpc<AIRoutingPayload>('ai.routing.get'),
      set: (params: AIRoutingSetParams) =>
        this.rpc<AIRoutingPayload>('ai.routing.set', params as unknown as Record<string, unknown>),
    },
    health: {
      get: () => this.rpc<AIHealthGetResult>('ai.health.get'),
      dismiss: (id?: string) =>
        this.rpc<AIHealthDismissResult>('ai.health.dismiss', id ? { id } : {}),
    },
    subscriptions: {
      detect: () => this.rpc<AISubscriptionsDetectResult>('ai.subscriptions.detect'),
      login: (params: {
        provider: AISubscriptionProvider;
        selectAsWriter?: boolean;
        loginHint?: string;
        enableConnection?: boolean;
      }) => this.rpc<AISubscriptionLoginResult>('ai.subscriptions.login', params),
    },
  };

  readonly calendar = {
    snapshot: (params?: { from?: string; to?: string; includeHidden?: boolean }) =>
      this.rpc<CalendarSnapshot>('calendar.snapshot', params ?? {}),
    refresh: (params?: { from?: string; to?: string }) =>
      this.rpc<{
        refreshed: boolean;
        loadedFrom: string;
        loadedTo: string;
        eventCount: number;
        error: string | null;
        events?: CalendarEvent[];
        from?: string;
        to?: string;
      }>('calendar.refresh', params ?? {}),
    createEvent: (calendarId: string, accountEmail: string, draft: EventDraft) =>
      this.rpc<{ event: CalendarEvent }>('calendar.createEvent', {
        calendarId,
        accountEmail,
        draft,
      }),
    updateEvent: (eventId: string, draft: EventDraft, scope: SeriesScope = 'single') =>
      this.rpc<{ event: CalendarEvent }>('calendar.updateEvent', { eventId, draft, scope }),
    deleteEvent: (eventId: string, scope: SeriesScope = 'single') =>
      this.rpc<{ deleted: true; eventId: string }>('calendar.deleteEvent', { eventId, scope }),
    freeTimes: (params?: {
      range?: FreeTimesRange;
      minimumMinutes?: number;
      startHour?: number;
      endHour?: number;
    }) => this.rpc<FreeTimesResult>('calendar.freeTimes', params ?? {}),
    respondInvite: (params: {
      eventId?: string | null;
      threadKey?: string | null;
      answer: InviteAnswer;
      wholeSeries?: boolean;
    }) => {
      const eventId =
        typeof params.eventId === 'string' && params.eventId.trim().length > 0
          ? params.eventId.trim()
          : undefined;
      const threadKey =
        typeof params.threadKey === 'string' && params.threadKey.trim().length > 0
          ? params.threadKey.trim()
          : undefined;
      const wire: Record<string, unknown> = { answer: params.answer };
      if (eventId) wire.eventId = eventId;
      if (threadKey) wire.threadKey = threadKey;
      if (params.wholeSeries !== undefined) wire.wholeSeries = params.wholeSeries;
      return this.rpc<{ ok: true; answer: InviteAnswer; event: CalendarEvent | null }>(
        'calendar.respondInvite',
        wire
      );
    },
    sets: {
      list: () => this.rpc<{ sets: CalendarSet[] }>('calendar.sets.list'),
      save: (params: { id?: string; name: string; shownIds: string[] }) =>
        this.rpc<{ saved: true; set: CalendarSet }>('calendar.sets.save', params),
      delete: (id: string) =>
        this.rpc<{ deleted: true; id: string }>('calendar.sets.delete', { id }),
    },
  };

  readonly tasks = {
    snapshot: (params?: { includeDone?: boolean; projectId?: number | null }) =>
      this.rpc<TasksSnapshot>('tasks.snapshot', params ?? {}),
    add: (params: {
      title: string;
      dueDate?: string | null;
      dueTime?: string | null;
      projectId?: number | null;
      projectName?: string | null;
      priority?: TaskPriority;
      section?: string | null;
      recurring?: string | null;
      description?: string | null;
      estimatedMinutes?: number | null;
      isIdea?: boolean;
      threadKey?: string | null;
    }) => this.rpc<{ task: TodoTask; changeId: string | null }>('tasks.add', params),
    complete: (taskId: number) =>
      this.rpc<{
        ok: true;
        taskId: number;
        changeId: string | null;
        nextRecurringTaskId: number | null;
      }>('tasks.complete', { taskId }),
    uncomplete: async (
      taskId: number,
      changeId?: string | null
    ): Promise<{ ok: true; taskId: number; task?: TodoTask }> => {
      const res = await this.rpc<{ ok: true; taskId?: number; task?: TodoTask }>(
        'tasks.uncomplete',
        { taskId, ...(changeId ? { changeId } : {}) }
      );
      return {
        ok: true,
        taskId: res.taskId ?? res.task?.id ?? taskId,
        ...(res.task ? { task: res.task } : {}),
      };
    },
    update: (params: {
      taskId: number;
      title?: string;
      status?: StepStatus;
      priority?: TaskPriority;
      dueDate?: string | null;
      dueTime?: string | null;
      projectId?: number | null;
      section?: string | null;
      recurring?: string | null;
      description?: string | null;
      isIdea?: boolean;
    }) => this.rpc<{ ok?: true; task: TodoTask; changeId?: string | null }>('tasks.update', params),
    softArchive: async (
      taskId: number,
      opts?: { changeId?: string | null }
    ): Promise<{
      deleted: boolean;
      archived: boolean;
      /** `waitsForYes`: Woozy Todo keeps the drop until it is confirmed there, and nothing has changed yet. */
      mode: 'undoneCreate' | 'softArchived' | 'waitsForYes';
      taskId: number;
      changeId: string | null;
    }> => {
      const res = await this.rpc<{
        deleted?: boolean;
        archived?: boolean;
        mode?: 'undoneCreate' | 'softArchived' | 'waitsForYes';
        taskId?: number;
        changeId?: string | null;
      }>('tasks.delete', {
        taskId,
        confirmSoftArchive: true,
        ...(opts?.changeId ? { changeId: opts.changeId } : {}),
      });
      const waits = res.mode === 'waitsForYes';
      return {
        deleted: !waits,
        archived: !waits,
        mode: res.mode ?? 'softArchived',
        taskId: res.taskId ?? taskId,
        changeId: res.changeId ?? null,
      };
    },
    undo: (changeId: string) =>
      this.rpc<{ undone: true; changeId: string }>('tasks.undo', { changeId }),
    parseQuickAdd: (text: string, now?: string) =>
      this.rpc<{
        title: string;
        dueDate: string | null;
        dueTime: string | null;
        recurring: string | null;
        repeatWords: string | null;
        dueLabel: string | null;
      }>('tasks.parseQuickAdd', { text, ...(now ? { now } : {}) }),
    stickyGet: (params?: { date?: string | null; taskId?: number | null }) =>
      this.rpc<StickyNote>('tasks.sticky.get', params ?? {}),
    stickySave: (params: {
      date?: string | null;
      taskId?: number | null;
      base: string;
      content: string;
    }) =>
      this.rpc<{ saved: true; mergedContent: string; hadConcurrentMerge: boolean }>(
        'tasks.sticky.save',
        params
      ),
  };

  readonly projects = {
    snapshot: (includeArchived = false) =>
      this.rpc<ProjectsSnapshot>('projects.snapshot', { includeArchived }),
    flowLayout: async (
      projectId: number,
      opts?: {
        axis?: FlowAxis;
        includeGeometry?: boolean;
        availableWidth?: number;
        openStages?: string[];
      }
    ): Promise<FlowLayoutResult> => {
      const raw = await this.rpc<unknown>('projects.flowLayout', {
        projectId,
        includeGeometry: true,
        ...opts,
      });
      return normalizeFlowLayoutResult(raw);
    },
    create: (params: {
      name: string;
      icon?: string | null;
      color?: string | null;
      goal?: string | null;
      fromTaskId?: number | null;
      steps?: string[];
    }) => this.rpc<{ project: Project; detail: ProjectDetail }>('projects.create', params),
    update: (params: {
      projectId: number;
      name?: string;
      icon?: string | null;
      color?: string | null;
      goal?: string | null;
      status?: ProjectStatus;
    }) => this.rpc<{ ok?: true; project: Project; detail?: ProjectDetail; changeId?: string | null }>('projects.update', params),
    dissolve: (projectId: number) =>
      this.rpc<{ ok: true; projectId: number; changeId: string | null }>('projects.dissolve', {
        projectId,
      }),
    addStep: (params: {
      projectId: number | null;
      title: string;
      after?: number[];
      isIdea?: boolean;
    }) => this.rpc<{ step: ProjectStep; changeId: string | null }>('projects.addStep', params),
    updateStep: (params: {
      stepId: number;
      title?: string;
      status?: StepStatus;
      priority?: TaskPriority;
      isIdea?: boolean;
      projectId?: number | null;
      addAfter?: number[];
      removeAfter?: number[];
    }) => this.rpc<{ step: ProjectStep }>('projects.updateStep', params),
    moveStep: ((
      projectIdOrParams:
        | number
        | { projectId: number; stepId: number; afterStepId: number | null },
      stepId?: number,
      afterStepId?: number | null
    ) => {
      const wire =
        typeof projectIdOrParams === 'object'
          ? projectIdOrParams
          : { projectId: projectIdOrParams, stepId: stepId!, afterStepId: afterStepId ?? null };
      return this.rpc<{
        moved: true;
        addedLinks: Array<{ fromStepId: number; toStepId: number }>;
        removedLinks: Array<{ fromStepId: number; toStepId: number }>;
        detail: ProjectDetail;
      }>('projects.moveStep', wire);
    }) as {
      (
        projectId: number,
        stepId: number,
        afterStepId: number | null
      ): Promise<{
        moved: true;
        addedLinks: Array<{ fromStepId: number; toStepId: number }>;
        removedLinks: Array<{ fromStepId: number; toStepId: number }>;
        detail: ProjectDetail;
      }>;
      (params: {
        projectId: number;
        stepId: number;
        afterStepId: number | null;
      }): Promise<{
        moved: true;
        addedLinks: Array<{ fromStepId: number; toStepId: number }>;
        removedLinks: Array<{ fromStepId: number; toStepId: number }>;
        detail: ProjectDetail;
      }>;
    },
    setStepLabel: (stepId: number, label: string | null, projectId?: number) =>
      this.rpc<{ stepIds: number[]; label: string | null }>('projects.setStepLabel', {
        stepId,
        label,
        ...(projectId !== undefined ? { projectId } : {}),
      }),
    setStepDue: (params: {
      stepId: number;
      dueDate?: string | null;
      text?: string | null;
      dueText?: string | null;
      clearTime?: boolean;
    }) => {
      const { dueText, ...rest } = params;
      const wire: Record<string, unknown> = { ...rest };
      if (wire.text === undefined && dueText !== undefined) {
        wire.text = dueText;
      }
      return this.rpc<{ ok: true; stepId: number; dueDate: string | null; dueTime: string | null }>(
        'projects.setStepDue',
        wire
      );
    },
  };

  readonly settings = {
    get: ((tab?: SettingsTab) =>
      this.rpc<
        | SettingsBundle
        | {
            preferences: Partial<Preferences>;
            appearance: AppearanceSettings;
            ui: UiPersistenceSettings;
          }
      >('settings.get', tab ? { tab } : {})) as {
      (): Promise<SettingsBundle>;
      (tab: SettingsTab): Promise<{
        preferences: Partial<Preferences>;
        appearance: AppearanceSettings;
        ui: UiPersistenceSettings;
      }>;
    },
    update: (params: {
      preferences?: Partial<Preferences>;
      appearance?: Partial<AppearanceSettings>;
      ui?: Partial<UiPersistenceSettings>;
      ftue?: FTUEUpdateParams;
    }) => this.rpc<SettingsBundle>('settings.update', params),
    resetTab: (tab: SettingsTab) =>
      this.rpc<SettingsBundle>('settings.resetTab', { tab }),
  };

  readonly profile = {
    get: () => this.rpc<ProfileGetResult>('profile.get'),
    save: (profile: VoiceProfile) =>
      this.rpc<{ saved: true; profile: VoiceProfile }>('profile.save', { profile }),
  };

  readonly ftue = {
    get: () => this.rpc<FTUEState>('ftue.get'),
    update: (params: FTUEUpdateParams) =>
      this.rpc<FTUEState>('ftue.update', params as unknown as Record<string, unknown>),
    complete: () => this.rpc<FTUEState>('ftue.complete'),
    reset: () => this.rpc<FTUEState>('ftue.reset'),
  };

  private resolveUpdaterPreload(): WoozyPreloadApi | null {
    const base = this.resolvePreload();
    if (base) return base;
    if (typeof window !== 'undefined' && window.woozy) {
      return window.woozy;
    }
    return null;
  }

  readonly updates = {
    check: async (options?: UpdaterCheckOptions): Promise<UpdateCheckResult> => {
      const preload = this.resolveUpdaterPreload();
      if (preload?.updater?.check) {
        return preload.updater.check(options);
      }
      if (
        preload?.platform &&
        typeof preload.platform !== 'string' &&
        typeof preload.platform.checkForUpdates === 'function'
      ) {
        return preload.platform.checkForUpdates(options);
      }
      return {
        status: 'disabled',
        currentVersion: '0.14.3',
        channel: options?.channel ?? 'stable',
        available: false,
        latestVersion: null,
        release: null,
        checkedAt: new Date().toISOString(),
        autoCheckEnabled: false,
      };
    },
    openDownload: async (url?: string): Promise<{ ok: boolean; error?: string }> => {
      const preload = this.resolveUpdaterPreload();
      if (preload?.updater?.openDownload) {
        return preload.updater.openDownload(url);
      }
      if (
        preload?.platform &&
        typeof preload.platform !== 'string' &&
        typeof preload.platform.openUpdateDownload === 'function'
      ) {
        return preload.platform.openUpdateDownload(url);
      }
      return { ok: false, error: 'Updater is only available in the desktop app.' };
    },
    getState: async (): Promise<UpdateCheckResult> => {
      const preload = this.resolveUpdaterPreload();
      if (preload?.updater?.getState) {
        return preload.updater.getState();
      }
      return {
        status: 'disabled',
        currentVersion: '0.14.3',
        channel: 'stable',
        available: false,
        latestVersion: null,
        release: null,
        checkedAt: null,
        autoCheckEnabled: false,
      };
    },
    setAutoCheck: async (enabled: boolean): Promise<{ enabled: boolean }> => {
      const preload = this.resolveUpdaterPreload();
      if (preload?.updater?.setAutoCheck) {
        return preload.updater.setAutoCheck(enabled);
      }
      return { enabled: Boolean(enabled) };
    },
    onStatusChange: (listener: (state: UpdateCheckResult) => void): (() => void) => {
      const preload = this.resolveUpdaterPreload();
      if (preload?.updater?.onStatusChange) {
        return preload.updater.onStatusChange(listener);
      }
      return () => {};
    },
  };
}

export function createBridgeClient(options?: BridgeClientOptions): BridgeClient {
  return new BridgeClient(options);
}

/** Shared default BridgeClient singleton used by AppProvider. */
export const bridgeClient = new BridgeClient();
