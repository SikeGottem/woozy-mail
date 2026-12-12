/**
 * Spawns and manages the native Swift `WoozyMailBridge` child process over
 * line-buffered NDJSON JSON-RPC 2.0 (`stdin`/`stdout`), with per-call timeouts,
 * request cancellation, push event forwarding, secret-scrubbed stderr ring buffer,
 * graceful missing-binary fallback, and clean EOF shutdown.
 */

import {
  execFile,
  spawn,
  spawnSync,
  type ChildProcessWithoutNullStreams,
} from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { StringDecoder } from 'node:string_decoder';
import type {
  BridgeStatusInfo,
  JsonRpcErrorObject,
  JsonRpcId,
  RpcCallOptions,
  WoozyBridgeEvent,
} from './ipcTypes';

export const MAX_JSONRPC_FRAME_BYTES = 16 * 1024 * 1024; // 16 MiB (matches Transport.swift)
export const MAX_STDERR_CARRY_BYTES = 64 * 1024; // 64 KiB cap for newline-less stderr bursts
export const DEFAULT_RPC_TIMEOUT_MS = 30_000;
export const LONG_RPC_TIMEOUT_MS = 120_000;
export const GOG_SIGNIN_RPC_TIMEOUT_MS = 310_000; // Matches GmailSignIn.timeout (5 min) + slack
export const MAX_STDERR_LOG_LINES = 500;
export const DEFAULT_MAX_RESTARTS = 5;
export const DEFAULT_HEALTHY_RESET_MS = 30_000;
export const DEFAULT_BACKOFF_MAX_MS = 30_000;

const LONG_RUNNING_METHODS = new Set([
  'mail.refresh',
  'mail.brief',
  'mail.rebriefInbox',
  'mail.search',
  'mail.draft',
  'mail.draftReply',
  'mail.adjustDraft',
  'mail.composeDraft',
  'writing.rewrite',
  'accounts.addGmail',
  'accounts.gmail.startOAuth',
  'accounts.gmail.signIn',
  'accounts.outlookDeviceStart',
  'accounts.testImap',
  'accounts.addImap',
  'ai.connections.test',
  'ai.connections.startGoogleGeminiOAuth',
  'ai.subscriptions.detect',
  'ai.subscriptions.login',
  'calendar.refresh',
]);

export function resolveRpcTimeoutMs(
  method: string,
  explicitTimeoutMs?: number,
  defaultTimeoutMs: number = DEFAULT_RPC_TIMEOUT_MS
): number {
  if (explicitTimeoutMs !== undefined) return explicitTimeoutMs;
  if (method === 'accounts.addGmail') return GOG_SIGNIN_RPC_TIMEOUT_MS;
  if (LONG_RUNNING_METHODS.has(method)) return LONG_RPC_TIMEOUT_MS;
  return defaultTimeoutMs;
}

/**
 * Finds an optional release-bundled `google-oauth.json` packaged alongside `WoozyMailBridge`
 * or inside Electron's `resources/` directory so fresh Windows installs support one-click
 * "Continue with Google" without overriding a user's local `google-oauth.json`.
 */
export function resolveBundledGoogleOAuthFile(
  binaryPath: string,
  options: Pick<BridgeHostOptions, 'resourcesPath' | 'appRootDir'> = {}
): string | null {
  const candidates: string[] = [];
  if (binaryPath) {
    const binDir = path.dirname(binaryPath);
    candidates.push(path.join(binDir, 'google-oauth.json'));
    candidates.push(path.join(binDir, '..', 'google-oauth.json'));
  }
  if (options.resourcesPath) {
    candidates.push(path.join(options.resourcesPath, 'bin', 'google-oauth.json'));
    candidates.push(path.join(options.resourcesPath, 'google-oauth.json'));
  }
  if (options.appRootDir) {
    candidates.push(path.join(options.appRootDir, 'resources', 'bin', 'google-oauth.json'));
    candidates.push(path.join(options.appRootDir, 'resources', 'google-oauth.json'));
  }

  const seen = new Set<string>();
  for (const candidate of candidates) {
    const normalized = path.normalize(candidate);
    if (seen.has(normalized)) continue;
    seen.add(normalized);
    try {
      if (fs.statSync(normalized).isFile()) {
        return normalized;
      }
    } catch {
      // Candidate does not exist
    }
  }
  return null;
}

export interface BridgeHostOptions {
  /** Run bridge in offline --demo mode (zero disk writes). */
  demo?: boolean;
  /** Optional demo scenario name when demo=true. */
  demoScenario?: string;
  /** Optional explicit WOOZY_MAIL_HOME directory passed via --home. */
  homeDir?: string;
  /** Optional explicit SQLite task DB path passed via --todo-db. */
  todoDbPath?: string;
  /** Diagnostic log level for bridge stderr ('error' | 'warn' | 'info' | 'debug'). */
  logLevel?: string;
  /** Explicit override path to WoozyMailBridge binary (highest precedence). */
  binaryPath?: string;
  /** Optional arguments prepended before bridge CLI flags (e.g. script path when binaryPath is node). */
  spawnArgsPrefix?: string[];
  /** Packaged Electron `process.resourcesPath` directory. */
  resourcesPath?: string;
  /** Root directory of the `windows/` Electron package (defaults to `path.resolve(__dirname, '..')`). */
  appRootDir?: string;
  /** Whether running inside packaged Electron. */
  isPackaged?: boolean;
  /** Client version reported in `system.hello`. */
  clientVersion?: string;
  /** Auto-restart bridge on unexpected crash (bounded by maxRestarts). Default: true. */
  autoRestart?: boolean;
  /** Max automatic restart attempts after unexpected crash. Default: 5. */
  maxRestarts?: number;
  /** Base delay in ms for exponential crash backoff (default 500 when healthy run, 1500 on fast crash). */
  backoffBaseMs?: number;
  /** Cap in ms for exponential crash backoff. Default: 30000. */
  backoffMaxMs?: number;
  /** Uptime in ms after which restartCount resets back to 0. Default: 30000. */
  healthyResetMs?: number;
  /** Default timeout in ms for RPC calls. */
  defaultTimeoutMs?: number;
  /** Handshake timeout in ms for initial `system.hello` call. Default: 10000. */
  helloTimeoutMs?: number;
  /** Extra environment variables passed to the bridge process. */
  env?: NodeJS.ProcessEnv;
}

export interface BridgeBinaryResolution {
  binaryPath: string | null;
  searchedPaths: string[];
}

export class BridgeRpcError extends Error {
  readonly code: number;
  readonly data?: Record<string, unknown>;

  constructor(code: number, message: string, data?: Record<string, unknown>) {
    super(message);
    this.name = 'BridgeRpcError';
    this.code = code;
    this.data = data;
  }

  toJSON(): JsonRpcErrorObject {
    return {
      code: this.code,
      message: this.message,
      ...(this.data ? { data: this.data } : {}),
    };
  }
}

/**
 * Scrubs sensitive credential patterns from diagnostic lines before storing
 * in the stderr ring buffer or emitting error strings (SECURITY.md defense in depth).
 */
export function scrubLogLine(line: string): string {
  let scrubbed = line;
  // JSON string fields containing secrets
  scrubbed = scrubbed.replace(
    /("(?:password|passwd|pass|secret|token|access_token|refresh_token|client_secret|authorization|api_key|apiKey|x-api-key|x-goog-api-key|device_code|deviceCode)"\s*:\s*)"(?:[^"\\]|\\.)*"/gi,
    '$1"[REDACTED]"'
  );
  // HTTP Authorization headers / Bearer / Basic tokens
  scrubbed = scrubbed.replace(
    /\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}/gi,
    '$1 [REDACTED]'
  );
  // Key-value secrets in plain logs (password=..., token=..., x-api-key: ...)
  scrubbed = scrubbed.replace(
    /\b(password|passwd|secret|token|access_token|refresh_token|client_secret|api_key|x-api-key|x-goog-api-key)\s*[:=]\s*[^\s,;'"&]+/gi,
    '$1=[REDACTED]'
  );
  // Provider API key & OAuth token prefixes (OpenAI/Anthropic sk-*, Groq gsk_*, Google AIza* / ya29.*)
  scrubbed = scrubbed.replace(
    /\b(?:sk-(?:ant-|proj-)?[A-Za-z0-9_-]{12,}|gsk_[A-Za-z0-9_-]{12,}|AIza[0-9A-Za-z_-]{20,}|ya29\.[0-9A-Za-z._-]{16,})\b/g,
    '[REDACTED]'
  );
  return scrubbed;
}

/**
 * Computes bounded exponential backoff delay (ms) before automatically restarting a crashed bridge.
 */
export function computeRestartBackoffMs(
  attempt: number,
  ranLongEnough: boolean,
  baseOverrideMs?: number,
  maxMs: number = DEFAULT_BACKOFF_MAX_MS
): number {
  const safeAttempt = Math.max(1, Math.floor(attempt));
  const base =
    typeof baseOverrideMs === 'number' && baseOverrideMs > 0
      ? baseOverrideMs
      : ranLongEnough
        ? 500
        : 1_500;
  const raw = base * 2 ** (safeAttempt - 1);
  return Math.min(maxMs, Math.round(raw));
}

/**
 * Terminates a child process tree on Windows using `taskkill.exe /PID <pid> /T /F`
 * (strictly argv array, `windowsHide: true`, never a shell string) so no orphaned
 * grandchild helpers survive. No-op on invalid PID or non-Windows platforms.
 */
export function terminateWindowsProcessTreeAsync(
  pid: number | undefined | null,
  platform: NodeJS.Platform = process.platform
): Promise<void> {
  if (platform !== 'win32' || typeof pid !== 'number' || !Number.isInteger(pid) || pid <= 0) {
    return Promise.resolve();
  }
  return new Promise((resolve) => {
    execFile(
      'taskkill.exe',
      ['/PID', String(pid), '/T', '/F'],
      { windowsHide: true, timeout: 2_500 },
      () => resolve()
    );
  });
}

/**
 * Synchronous last-resort process-tree cleanup invoked during `process.on('exit')`
 * so `WoozyMailBridge.exe` can never survive as a zombie on unexpected Electron exit.
 */
export function terminateWindowsProcessTreeSync(
  pid: number | undefined | null,
  platform: NodeJS.Platform = process.platform
): void {
  if (platform !== 'win32' || typeof pid !== 'number' || !Number.isInteger(pid) || pid <= 0) {
    return;
  }
  try {
    spawnSync('taskkill.exe', ['/PID', String(pid), '/T', '/F'], {
      windowsHide: true,
      timeout: 2_000,
      stdio: 'ignore',
    });
  } catch {
    // Process likely already exited
  }
}

/**
 * Resolves the native `WoozyMailBridge` executable across packaged resources
 * and local SwiftPM debug/release build paths.
 */
export function resolveBridgeBinary(options: {
  explicitPath?: string;
  resourcesPath?: string;
  appRootDir?: string;
  isPackaged?: boolean;
  platform?: NodeJS.Platform;
}): BridgeBinaryResolution {
  const platform = options.platform ?? process.platform;
  const exeName = platform === 'win32' ? 'WoozyMailBridge.exe' : 'WoozyMailBridge';
  const appRoot = options.appRootDir ?? path.resolve(__dirname, '..');
  const repoRoot = path.resolve(appRoot, '..');

  const candidates: string[] = [];

  // 1. Explicit override (env or option) always has highest precedence.
  const explicit = options.explicitPath || process.env.WOOZY_MAIL_BRIDGE_PATH;
  if (explicit) {
    candidates.push(path.resolve(explicit));
  }

  if (options.isPackaged) {
    // 2a. Packaged Electron resources/bin/ (never search dev .build/ directories)
    if (options.resourcesPath) {
      candidates.push(path.join(options.resourcesPath, 'bin', exeName));
    }
    candidates.push(path.join(appRoot, 'resources', 'bin', exeName));
  } else {
    // 2b. Dev mode: prioritize fresh SwiftPM .build outputs before any bundled resources/bin
    // so a stale Release copy in windows/resources/bin/ never shadows active `swift build` edits.
    candidates.push(path.join(repoRoot, '.build', 'debug', exeName));
    if (platform === 'win32') {
      candidates.push(
        path.join(repoRoot, '.build', 'x86_64-unknown-windows-msvc', 'debug', exeName),
        path.join(repoRoot, '.build', 'aarch64-unknown-windows-msvc', 'debug', exeName)
      );
    } else if (platform === 'darwin') {
      candidates.push(
        path.join(repoRoot, '.build', 'arm64-apple-macosx', 'debug', exeName),
        path.join(repoRoot, '.build', 'x86_64-apple-macosx', 'debug', exeName)
      );
    }

    candidates.push(path.join(repoRoot, '.build', 'release', exeName));
    if (platform === 'win32') {
      candidates.push(
        path.join(repoRoot, '.build', 'x86_64-unknown-windows-msvc', 'release', exeName),
        path.join(repoRoot, '.build', 'aarch64-unknown-windows-msvc', 'release', exeName)
      );
    } else if (platform === 'darwin') {
      candidates.push(
        path.join(repoRoot, '.build', 'arm64-apple-macosx', 'release', exeName),
        path.join(repoRoot, '.build', 'x86_64-apple-macosx', 'release', exeName)
      );
    }

    // Fallback to locally staged resources/bin/ when .build/ has been cleaned
    candidates.push(path.join(appRoot, 'resources', 'bin', exeName));
    if (options.resourcesPath) {
      candidates.push(path.join(options.resourcesPath, 'bin', exeName));
    }
  }

  const searchedPaths: string[] = [];
  const seen = new Set<string>();
  for (const candidate of candidates) {
    const normalized = path.normalize(candidate);
    if (seen.has(normalized)) continue;
    seen.add(normalized);
    searchedPaths.push(normalized);
    try {
      const stat = fs.statSync(normalized);
      if (stat.isFile()) {
        return { binaryPath: normalized, searchedPaths };
      }
    } catch {
      // Candidate does not exist
    }
  }

  return { binaryPath: null, searchedPaths };
}

/**
 * Builds the child environment for `WoozyMailBridge`. On Windows, deduplicates any
 * case-variant `Path`/`PATH` keys into a single canonical `Path` key with the bridge's
 * directory prepended so bundled Swift runtime DLLs always resolve first.
 */
export function buildBridgeChildEnv(
  binaryPath: string,
  baseEnv: NodeJS.ProcessEnv = process.env,
  extraEnv: NodeJS.ProcessEnv = {},
  platform: NodeJS.Platform = process.platform
): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = {
    ...baseEnv,
    ...extraEnv,
  };

  if (platform === 'win32') {
    const binDir = path.win32.dirname(binaryPath);
    const segments: string[] = [];
    const seenLower = new Set<string>();

    const appendPathValue = (raw?: string) => {
      if (!raw) return;
      for (const part of raw.split(';')) {
        const trimmed = part.trim();
        if (!trimmed) continue;
        const key = trimmed.toLowerCase();
        if (seenLower.has(key)) continue;
        seenLower.add(key);
        segments.push(trimmed);
      }
    };

    appendPathValue(binDir);
    for (const [k, v] of Object.entries(extraEnv)) {
      if (k.toLowerCase() === 'path') {
        appendPathValue(v);
      }
    }
    for (const [k, v] of Object.entries(baseEnv)) {
      if (k.toLowerCase() === 'path') {
        appendPathValue(v);
      }
    }

    for (const k of Object.keys(env)) {
      if (k.toLowerCase() === 'path') {
        delete env[k];
      }
    }
    env.Path = segments.join(';');
  }

  return env;
}

interface PendingRpc {
  method: string;
  clientRequestId?: JsonRpcId;
  resolve: (value: unknown) => void;
  reject: (err: BridgeRpcError) => void;
  timer: NodeJS.Timeout;
}

export type BridgeEventListener = (event: WoozyBridgeEvent) => void;
export type BridgeStatusListener = (status: BridgeStatusInfo) => void;

/**
 * Manages the lifecycle and NDJSON JSON-RPC 2.0 protocol for `WoozyMailBridge`.
 */
export class BridgeHost {
  private readonly options: BridgeHostOptions;
  private child: ChildProcessWithoutNullStreams | null = null;
  private startPromise: Promise<BridgeStatusInfo> | null = null;
  private nextRequestId = 1;
  private readonly pending = new Map<JsonRpcId, PendingRpc>();
  private readonly clientRequestIds = new Map<JsonRpcId, JsonRpcId>();
  private readonly eventListeners = new Set<BridgeEventListener>();
  private readonly statusListeners = new Set<BridgeStatusListener>();
  private readonly stderrLogs: string[] = [];
  private stdoutBuffer: Buffer = Buffer.alloc(0);
  private discardingOversizedStdout = false;
  private stderrCarry = '';
  private stderrDecoder = new StringDecoder('utf8');
  private shuttingDown = false;
  private restartTimer: NodeJS.Timeout | null = null;
  private healthyResetTimer: NodeJS.Timeout | null = null;
  private restartCount = 0;
  private lastSpawnAt = 0;
  private status: BridgeStatusInfo;

  constructor(options: BridgeHostOptions = {}) {
    this.options = options;
    this.status = {
      state: 'stopped',
      mode: options.demo ? 'demo' : 'live',
      binaryPath: null,
      pid: null,
      restartCount: 0,
      updatedAt: new Date().toISOString(),
    };
  }

  getStatus(): BridgeStatusInfo {
    return { ...this.status };
  }

  getStderrLogs(): string[] {
    return [...this.stderrLogs];
  }

  onEvent(listener: BridgeEventListener): () => void {
    this.eventListeners.add(listener);
    return () => {
      this.eventListeners.delete(listener);
    };
  }

  onStatusChange(listener: BridgeStatusListener): () => void {
    this.statusListeners.add(listener);
    return () => {
      this.statusListeners.delete(listener);
    };
  }

  /**
   * Locates and spawns `WoozyMailBridge`, then performs `system.hello`.
   * Deduplicates concurrent startup calls so early renderer RPCs wait cleanly
   * behind the active spawn/handshake instead of failing prematurely.
   * If the binary is missing, enters graceful `fallback` mode without throwing.
   */
  async start(): Promise<BridgeStatusInfo> {
    if (this.startPromise) {
      return this.startPromise;
    }
    if (this.child && !this.child.killed && this.status.state === 'ready') {
      return this.getStatus();
    }

    const promise = this.performStart();
    this.startPromise = promise;
    try {
      return await promise;
    } finally {
      if (this.startPromise === promise) {
        this.startPromise = null;
      }
    }
  }

  private async performStart(): Promise<BridgeStatusInfo> {
    if (this.child && !this.child.killed) {
      return this.getStatus();
    }

    this.shuttingDown = false;
    if (this.restartTimer) {
      clearTimeout(this.restartTimer);
      this.restartTimer = null;
    }

    const resolution = resolveBridgeBinary({
      explicitPath: this.options.binaryPath,
      resourcesPath: this.options.resourcesPath,
      appRootDir: this.options.appRootDir,
      isPackaged: this.options.isPackaged,
    });

    if (!resolution.binaryPath) {
      const reason =
        'WoozyMailBridge binary not found; running UI in offline fallback mode.';
      this.pushLog(`[BridgeHost] ${reason}`);
      this.updateStatus({
        state: 'fallback',
        mode: 'fallback',
        binaryPath: null,
        pid: null,
        reason,
        restartCount: this.restartCount,
      });
      this.emitFallbackStatusChanged(reason);
      return this.getStatus();
    }

    const binaryPath = resolution.binaryPath;
    const args = this.buildCliArgs();
    const env = this.buildChildEnv(binaryPath);
    const cwd = path.dirname(binaryPath);

    this.stdoutBuffer = Buffer.alloc(0);
    this.discardingOversizedStdout = false;
    this.stderrCarry = '';
    this.stderrDecoder = new StringDecoder('utf8');
    this.lastSpawnAt = Date.now();

    this.updateStatus({
      state: 'starting',
      mode: this.options.demo ? 'demo' : 'live',
      binaryPath,
      pid: null,
      reason: undefined,
      restartCount: this.restartCount,
    });

    let spawned: ChildProcessWithoutNullStreams;
    try {
      // Strictly argument array spawn; never shell string (CONTRACT.md / SECURITY.md).
      spawned = spawn(binaryPath, args, {
        stdio: ['pipe', 'pipe', 'pipe'],
        windowsHide: true,
        cwd,
        env,
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      const reason = `Failed to spawn WoozyMailBridge: ${scrubLogLine(msg)}`;
      this.pushLog(`[BridgeHost] ${reason}`);
      this.updateStatus({
        state: 'fallback',
        mode: 'fallback',
        binaryPath,
        pid: null,
        reason,
        restartCount: this.restartCount,
      });
      this.emitFallbackStatusChanged(reason);
      return this.getStatus();
    }

    this.child = spawned;
    this.updateStatus({
      ...this.status,
      pid: spawned.pid ?? null,
    });

    spawned.stdin.on('error', (err: Error) => {
      this.pushLog(`[BridgeHost] stdin error: ${scrubLogLine(err.message)}`);
    });

    spawned.stdout.on('data', (chunk: Buffer) => {
      this.handleStdoutChunk(chunk);
    });

    spawned.stderr.on('data', (chunk: Buffer) => {
      this.handleStderrChunk(chunk);
    });

    spawned.on('error', (err: Error) => {
      this.pushLog(`[BridgeHost] child error: ${scrubLogLine(err.message)}`);
      if (this.child === spawned) {
        this.handleProcessExit(spawned, null, null, err.message);
      }
    });

    spawned.on('exit', (code, signal) => {
      if (this.child === spawned) {
        this.handleProcessExit(spawned, code, signal);
      }
    });

    // Perform protocol handshake immediately via internal channel (never awaits startPromise).
    try {
      await this.sendRpcInternal(
        'system.hello',
        {
          clientName: 'WoozyMailWindows',
          clientVersion: this.options.clientVersion ?? '0.14.3',
          protocolVersion: '1.0',
        },
        { timeoutMs: this.options.helloTimeoutMs ?? 10_000 }
      );
      if (this.child === spawned && !this.shuttingDown) {
        this.updateStatus({
          state: 'ready',
          mode: this.options.demo ? 'demo' : 'live',
          binaryPath,
          pid: spawned.pid ?? null,
          reason: undefined,
          restartCount: this.restartCount,
          nextRestartMs: null,
        });
        this.armHealthyResetTimer(spawned);
      }
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      const reason = `Bridge handshake failed: ${scrubLogLine(msg)}`;
      this.pushLog(`[BridgeHost] system.hello failed: ${scrubLogLine(msg)}`);
      this.clearHealthyResetTimer();
      if (this.child === spawned) {
        this.child = null;
      }
      try {
        spawned.stdin.end();
      } catch {
        // Ignore already-closed stdin
      }
      if (!spawned.killed && spawned.exitCode === null) {
        try {
          spawned.kill();
        } catch {
          // Ignore if process already exited
        }
        if (process.platform === 'win32' && spawned.pid) {
          void terminateWindowsProcessTreeAsync(spawned.pid);
        }
      }
      this.rejectAllPending(
        new BridgeRpcError(-32603, reason, {
          errorType: 'INTERNAL_ERROR',
          crashed: true,
        })
      );
      if (!this.shuttingDown && this.status.state === 'starting') {
        this.updateStatus({
          state: 'crashed',
          mode: this.options.demo ? 'demo' : 'live',
          binaryPath,
          pid: null,
          reason,
          restartCount: this.restartCount,
        });
        this.scheduleAutoRestartIfEligible();
      }
    }

    return this.getStatus();
  }

  /**
   * Sends a JSON-RPC 2.0 request and resolves with the `result` payload.
   * If startup/handshake is currently in progress, waits for `startPromise` first
   * so early renderer calls never fail on a cold startup race.
   */
  async call<T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ): Promise<T> {
    if (!method || typeof method !== 'string') {
      throw new BridgeRpcError(-32600, 'RPC method name must be a non-empty string.', {
        errorType: 'INVALID_REQUEST',
      });
    }

    if (this.startPromise && !this.shuttingDown) {
      const waitTimeoutMs = options?.timeoutMs;
      if (typeof waitTimeoutMs === 'number' && waitTimeoutMs > 0) {
        let waitTimer: NodeJS.Timeout | undefined;
        try {
          await Promise.race([
            this.startPromise,
            new Promise<never>((_, reject) => {
              waitTimer = setTimeout(() => {
                reject(
                  new BridgeRpcError(
                    -32800,
                    `Request "${method}" timed out waiting for WoozyMailBridge startup after ${waitTimeoutMs}ms.`,
                    {
                      errorType: 'REQUEST_CANCELLED',
                      timeout: true,
                      timeoutMs: waitTimeoutMs,
                      method,
                    }
                  )
                );
              }, waitTimeoutMs);
            }),
          ]);
        } finally {
          if (waitTimer) {
            clearTimeout(waitTimer);
          }
        }
      } else {
        await this.startPromise;
      }
    }

    return this.sendRpcInternal<T>(method, params, options);
  }

  private sendRpcInternal<T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ): Promise<T> {
    if (!method || typeof method !== 'string') {
      return Promise.reject(
        new BridgeRpcError(-32600, 'RPC method name must be a non-empty string.', {
          errorType: 'INVALID_REQUEST',
        })
      );
    }

    if (this.status.state === 'fallback') {
      return Promise.reject(
        new BridgeRpcError(
          -32003,
          this.status.reason ?? 'WoozyMailBridge binary is unavailable.',
          { errorType: 'STORE_UNAVAILABLE', fallback: true }
        )
      );
    }

    if (!this.child || this.child.killed || !this.child.stdin.writable || this.shuttingDown) {
      return Promise.reject(
        new BridgeRpcError(-32003, 'WoozyMailBridge process is not running.', {
          errorType: 'STORE_UNAVAILABLE',
          state: this.status.state,
        })
      );
    }

    const id = this.nextRequestId++;
    const clientRequestId = options?.requestId;
    const timeoutMs = resolveRpcTimeoutMs(
      method,
      options?.timeoutMs,
      this.options.defaultTimeoutMs ?? DEFAULT_RPC_TIMEOUT_MS
    );

    const payload: Record<string, unknown> = {
      jsonrpc: '2.0',
      id,
      method,
    };
    if (params !== undefined) {
      payload.params = params;
    }

    let serialized: string;
    try {
      serialized = `${JSON.stringify(payload)}\n`;
    } catch (err) {
      return Promise.reject(
        new BridgeRpcError(
          -32602,
          `Failed to serialize RPC parameters: ${err instanceof Error ? err.message : String(err)}`,
          { errorType: 'INVALID_PARAMS' }
        )
      );
    }

    if (Buffer.byteLength(serialized, 'utf8') > MAX_JSONRPC_FRAME_BYTES) {
      return Promise.reject(
        new BridgeRpcError(-32600, 'Outbound JSON-RPC frame exceeds 16 MiB limit.', {
          errorType: 'INVALID_REQUEST',
        })
      );
    }

    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => {
        const timedOut = this.pending.get(id);
        if (!timedOut) return;
        this.pending.delete(id);
        if (timedOut.clientRequestId !== undefined) {
          this.clientRequestIds.delete(timedOut.clientRequestId);
        }
        this.sendCancelNotification(id);
        reject(
          new BridgeRpcError(
            -32800,
            `Request "${method}" timed out after ${timeoutMs}ms.`,
            {
              errorType: 'REQUEST_CANCELLED',
              timeout: true,
              timeoutMs,
              method,
            }
          )
        );
      }, timeoutMs);

      this.pending.set(id, {
        method,
        clientRequestId,
        resolve: resolve as (value: unknown) => void,
        reject,
        timer,
      });
      if (clientRequestId !== undefined) {
        this.clientRequestIds.set(clientRequestId, id);
      }

      this.child!.stdin.write(serialized, 'utf8', (writeErr) => {
        if (writeErr) {
          const entry = this.pending.get(id);
          if (entry) {
            clearTimeout(entry.timer);
            this.pending.delete(id);
            if (entry.clientRequestId !== undefined) {
              this.clientRequestIds.delete(entry.clientRequestId);
            }
            entry.reject(
              new BridgeRpcError(
                -32603,
                `Failed writing RPC frame to bridge stdin: ${scrubLogLine(writeErr.message)}`,
                { errorType: 'INTERNAL_ERROR' }
              )
            );
          }
        }
      });
    });
  }

  /**
   * Sends a `$/cancelRequest` JSON-RPC notification to cancel an in-flight Swift Task.
   * Accepts either an internal wire JSON-RPC ID or a client-supplied `RpcCallOptions.requestId`.
   */
  sendCancelNotification(id: JsonRpcId): void {
    if (!this.child || this.child.killed || !this.child.stdin.writable) {
      return;
    }
    const wireId = this.clientRequestIds.get(id) ?? id;
    const line = `${JSON.stringify({
      jsonrpc: '2.0',
      method: '$/cancelRequest',
      params: { id: wireId },
    })}\n`;
    try {
      this.child.stdin.write(line, 'utf8', () => {});
    } catch {
      // Ignore write failures during teardown
    }
  }

  /**
   * Gracefully shuts down the child bridge process (closes stdin for clean EOF
   * drain in WoozyMailBridge, then escalates to SIGTERM / Windows process-tree kill if unresponsive).
   */
  async shutdown(graceTimeoutMs = 6_000): Promise<void> {
    this.shuttingDown = true;
    if (this.restartTimer) {
      clearTimeout(this.restartTimer);
      this.restartTimer = null;
    }
    this.clearHealthyResetTimer();

    const inflightStart = this.startPromise;
    this.rejectAllPending(
      new BridgeRpcError(-32800, 'WoozyMailBridge is shutting down.', {
        errorType: 'REQUEST_CANCELLED',
      })
    );

    const proc = this.child;
    if (!proc || proc.exitCode !== null || proc.signalCode !== null) {
      this.child = null;
      if (inflightStart) {
        await inflightStart.catch(() => {});
      }
      this.updateStatus({
        ...this.status,
        state: 'stopped',
        pid: null,
        nextRestartMs: null,
      });
      return;
    }

    await new Promise<void>((resolve) => {
      let settled = false;
      const done = () => {
        if (settled) return;
        settled = true;
        clearTimeout(termTimer);
        clearTimeout(killTimer);
        resolve();
      };

      proc.once('exit', done);

      // Step 1: Close stdin so WoozyMailBridge runs drainAll(5s) + server.shutdown()
      try {
        proc.stdin.end();
      } catch {
        // Ignore if already closed
      }

      // Guard if child already exited synchronously upon stdin close
      if (proc.exitCode !== null || proc.signalCode !== null) {
        done();
        return;
      }

      // Step 2: Escalate to SIGTERM if still alive after grace period
      const termTimer = setTimeout(() => {
        if (!settled && proc.exitCode === null) {
          try {
            proc.kill('SIGTERM');
          } catch {
            // Ignore
          }
        }
      }, graceTimeoutMs);

      // Step 3: Force kill fallback (including full Windows process tree via taskkill /T /F)
      const killTimer = setTimeout(() => {
        if (!settled && proc.exitCode === null) {
          const forceKill = async () => {
            if (process.platform === 'win32' && proc.pid) {
              await terminateWindowsProcessTreeAsync(proc.pid);
            }
            if (proc.exitCode === null) {
              try {
                proc.kill('SIGKILL');
              } catch {
                try {
                  proc.kill();
                } catch {
                  // Ignore
                }
              }
            }
            done();
          };
          void forceKill();
        } else {
          done();
        }
      }, graceTimeoutMs + 1_500);
    });

    if (inflightStart) {
      await inflightStart.catch(() => {});
    }

    this.child = null;
    this.updateStatus({
      ...this.status,
      state: 'stopped',
      pid: null,
      nextRestartMs: null,
    });
  }

  /**
   * Synchronous last-resort cleanup hooked into `process.on('exit')` so no zombie
   * `WoozyMailBridge.exe` can survive an abrupt Electron termination.
   */
  killSync(): void {
    this.shuttingDown = true;
    if (this.restartTimer) {
      clearTimeout(this.restartTimer);
      this.restartTimer = null;
    }
    this.clearHealthyResetTimer();
    const proc = this.child;
    this.child = null;
    if (!proc || proc.exitCode !== null || proc.signalCode !== null) {
      return;
    }
    try {
      proc.stdin.end();
    } catch {
      // Ignore
    }
    if (process.platform === 'win32' && proc.pid) {
      terminateWindowsProcessTreeSync(proc.pid);
    }
    try {
      proc.kill('SIGKILL');
    } catch {
      try {
        proc.kill();
      } catch {
        // Ignore
      }
    }
  }

  /**
   * Restarts the bridge process cleanly (resets automatic restart counter).
   */
  async restart(): Promise<BridgeStatusInfo> {
    this.restartCount = 0;
    await this.shutdown(3_000);
    return this.start();
  }

  private buildCliArgs(): string[] {
    const args: string[] = [...(this.options.spawnArgsPrefix ?? [])];
    if (this.options.demo) {
      args.push('--demo');
      if (this.options.demoScenario) {
        args.push('--demo-scenario', this.options.demoScenario);
      }
    }
    if (this.options.homeDir) {
      args.push('--home', this.options.homeDir);
    }
    if (this.options.todoDbPath) {
      args.push('--todo-db', this.options.todoDbPath);
    }
    if (this.options.logLevel) {
      args.push('--log-level', this.options.logLevel);
    }
    return args;
  }

  private buildChildEnv(binaryPath: string): NodeJS.ProcessEnv {
    const extraEnv: NodeJS.ProcessEnv = { ...(this.options.env ?? {}) };
    const hasBundledEnv = (env: NodeJS.ProcessEnv) =>
      Object.keys(env).some((k) => k.toLowerCase() === 'woozy_google_bundled_oauth_file');
    if (!hasBundledEnv(process.env) && !hasBundledEnv(extraEnv)) {
      const bundledOAuth = resolveBundledGoogleOAuthFile(binaryPath, {
        resourcesPath: this.options.resourcesPath,
        appRootDir: this.options.appRootDir,
      });
      if (bundledOAuth) {
        extraEnv.WOOZY_GOOGLE_BUNDLED_OAUTH_FILE = bundledOAuth;
      }
    }
    return buildBridgeChildEnv(binaryPath, process.env, extraEnv);
  }

  private handleStdoutChunk(chunk: Buffer): void {
    this.stdoutBuffer =
      this.stdoutBuffer.length === 0
        ? chunk
        : Buffer.concat([this.stdoutBuffer, chunk]);

    while (true) {
      const nlIndex = this.stdoutBuffer.indexOf(0x0a);
      if (nlIndex === -1) {
        if (this.discardingOversizedStdout) {
          this.stdoutBuffer = Buffer.alloc(0);
          break;
        }
        if (this.stdoutBuffer.length > MAX_JSONRPC_FRAME_BYTES) {
          this.rejectOversizedFrame(this.stdoutBuffer, false);
          this.stdoutBuffer = Buffer.alloc(0);
          this.discardingOversizedStdout = true;
          this.pushLog(
            '[BridgeHost] Discarded oversized stdout JSON-RPC frame (>16 MiB).'
          );
        }
        break;
      }

      let end = nlIndex;
      if (end > 0 && this.stdoutBuffer[end - 1] === 0x0d) {
        end -= 1; // Defensively strip Windows CRLF
      }

      const lineBytes = this.stdoutBuffer.subarray(0, end);
      this.stdoutBuffer = this.stdoutBuffer.subarray(nlIndex + 1);

      if (this.discardingOversizedStdout) {
        this.discardingOversizedStdout = false;
        continue;
      }

      if (lineBytes.length === 0) continue;
      if (lineBytes.length > MAX_JSONRPC_FRAME_BYTES) {
        this.rejectOversizedFrame(lineBytes, true);
        this.pushLog(
          '[BridgeHost] Ignored oversized stdout JSON-RPC line (>16 MiB).'
        );
        continue;
      }

      this.handleStdoutLine(lineBytes.toString('utf8'));
    }
  }

  private extractTopLevelJsonRpcId(frameBytes: Buffer, hasFullLine: boolean): JsonRpcId | null {
    // Parse only verified top-level JSON-RPC `"id"` members (depth 1), never `"id"` keys inside nested
    // payload objects/arrays, and never treat notifications (`"method"` with no `"id"`) as responses.
    const parseTopLevelIdInPrefix = (src: string): JsonRpcId | null => {
      let i = 0;
      const n = src.length;
      while (i < n && /\s/.test(src[i]!)) i += 1;
      if (i >= n || src[i] !== '{') return null;
      i += 1;

      const readString = (): string | null => {
        if (i >= n || src[i] !== '"') return null;
        let out = '';
        i += 1;
        while (i < n) {
          const ch = src[i]!;
          if (ch === '\\') {
            if (i + 1 >= n) return null;
            out += ch + src[i + 1]!;
            i += 2;
            continue;
          }
          if (ch === '"') {
            i += 1;
            try {
              return JSON.parse(`"${out}"`) as string;
            } catch {
              return out;
            }
          }
          out += ch;
          i += 1;
        }
        return null;
      };

      const skipValue = (): boolean => {
        while (i < n && /\s/.test(src[i]!)) i += 1;
        if (i >= n) return false;
        const ch = src[i]!;
        if (ch === '"') return readString() !== null;
        if (ch === '{' || ch === '[') {
          let depth = 0;
          let inStr = false;
          while (i < n) {
            const c = src[i]!;
            if (inStr) {
              if (c === '\\') {
                i += 2;
                continue;
              }
              if (c === '"') inStr = false;
            } else {
              if (c === '"') inStr = true;
              else if (c === '{' || c === '[') depth += 1;
              else if (c === '}' || c === ']') {
                depth -= 1;
                if (depth === 0) {
                  i += 1;
                  return true;
                }
              }
            }
            i += 1;
          }
          return false;
        }
        const start = i;
        while (i < n && !/[\s,}\]]/.test(src[i]!)) i += 1;
        return i > start;
      };

      while (i < n) {
        while (i < n && /[\s,]/.test(src[i]!)) i += 1;
        if (i >= n || src[i] === '}') return null;
        const key = readString();
        if (key === null) return null;
        while (i < n && /\s/.test(src[i]!)) i += 1;
        if (i >= n || src[i] !== ':') return null;
        i += 1;
        while (i < n && /\s/.test(src[i]!)) i += 1;
        if (i >= n) return null;

        if (key === 'id') {
          if (src[i] === '"') {
            return readString();
          }
          const numMatch = /^-?\d+(?:\.\d+)?/.exec(src.slice(i));
          if (numMatch) {
            const num = Number(numMatch[0]);
            return Number.isFinite(num) ? num : null;
          }
          return null;
        }

        if (!skipValue()) return null;
      }
      return null;
    };

    const prefix = frameBytes.subarray(0, Math.min(frameBytes.length, 1024)).toString('utf8');
    const prefixId = parseTopLevelIdInPrefix(prefix);
    if (prefixId !== null) return prefixId;

    // If `"id"` was serialized at the very end of the top-level object (after `"result"` / `"error"`),
    // only accept it when it sits right before the final closing `}` of the root object (after a `}` or `,`).
    if (hasFullLine && frameBytes.length > 0) {
      const suffix = frameBytes
        .subarray(Math.max(0, frameBytes.length - 512))
        .toString('utf8')
        .trimEnd();
      const tailMatch = /(?:^|[\s,}])"id"\s*:\s*(?:(-?\d+)|"((?:[^"\\]|\\.)*)")\s*(?:,\s*"jsonrpc"\s*:\s*"2\.0"\s*)?\}$/.exec(
        suffix
      );
      if (tailMatch) {
        if (tailMatch[1] !== undefined) {
          const num = Number(tailMatch[1]);
          if (Number.isFinite(num)) return num;
        } else if (tailMatch[2] !== undefined) {
          try {
            return JSON.parse(`"${tailMatch[2]}"`) as string;
          } catch {
            return tailMatch[2];
          }
        }
      }
    }

    return null;
  }

  private rejectOversizedFrame(frameBytes: Buffer, hasFullLine: boolean): void {
    const parsedId = this.extractTopLevelJsonRpcId(frameBytes, hasFullLine);
    if (parsedId === null) {
      // Oversized notifications (e.g. large `mail.updated` pushes) have no response ID.
      // Never reject unrelated pending RPCs (like an in-flight `mail.send`) on an uncorrelatable frame.
      return;
    }
    const entry = this.pending.get(parsedId);
    if (!entry) return;
    const error = new BridgeRpcError(
      -32603,
      'WoozyMailBridge response exceeded the 16 MiB JSON-RPC frame limit.',
      { errorType: 'INTERNAL_ERROR', oversizedFrame: true }
    );
    clearTimeout(entry.timer);
    this.pending.delete(parsedId);
    if (entry.clientRequestId !== undefined) {
      this.clientRequestIds.delete(entry.clientRequestId);
    }
    entry.reject(error);
  }

  private handleStdoutLine(line: string): void {
    const trimmed = line.trim();
    if (!trimmed) return;

    let parsed: unknown;
    try {
      parsed = JSON.parse(trimmed);
    } catch {
      this.pushLog('[BridgeHost] Received malformed non-JSON line on bridge stdout.');
      return;
    }

    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return;
    }

    const msg = parsed as Record<string, unknown>;
    const hasId =
      msg.id !== undefined &&
      msg.id !== null &&
      (typeof msg.id === 'number' || typeof msg.id === 'string');

    // Push notification (no id, has method)
    if (!hasId && typeof msg.method === 'string') {
      const event: WoozyBridgeEvent = {
        method: msg.method,
        params:
          msg.params && typeof msg.params === 'object' && !Array.isArray(msg.params)
            ? (msg.params as Record<string, unknown>)
            : undefined,
      };
      this.emitEvent(event);
      return;
    }

    // Response correlated by id
    if (hasId) {
      const id = msg.id as JsonRpcId;
      const pendingEntry = this.pending.get(id);
      if (!pendingEntry) return;

      clearTimeout(pendingEntry.timer);
      this.pending.delete(id);
      if (pendingEntry.clientRequestId !== undefined) {
        this.clientRequestIds.delete(pendingEntry.clientRequestId);
      }

      if (msg.error && typeof msg.error === 'object') {
        const errObj = msg.error as Record<string, unknown>;
        const code = typeof errObj.code === 'number' ? errObj.code : -32603;
        const message =
          typeof errObj.message === 'string'
            ? scrubLogLine(errObj.message)
            : 'Bridge RPC error.';
        const data =
          errObj.data && typeof errObj.data === 'object' && !Array.isArray(errObj.data)
            ? (errObj.data as Record<string, unknown>)
            : undefined;
        pendingEntry.reject(new BridgeRpcError(code, message, data));
      } else {
        pendingEntry.resolve(msg.result);
      }
    }
  }

  private handleStderrChunk(chunk: Buffer): void {
    const text = this.stderrCarry + this.stderrDecoder.write(chunk);
    const lines = text.split(/\r?\n/);
    let carry = lines.pop() ?? '';
    for (const line of lines) {
      if (line.trim().length > 0) {
        this.pushLog(line);
      }
    }
    if (Buffer.byteLength(carry, 'utf8') > MAX_STDERR_CARRY_BYTES) {
      const truncated = Buffer.from(carry, 'utf8')
        .subarray(0, MAX_STDERR_CARRY_BYTES)
        .toString('utf8');
      if (truncated.trim().length > 0) {
        this.pushLog(`${truncated} [truncated]`);
      }
      carry = '';
    }
    this.stderrCarry = carry;
  }

  private handleProcessExit(
    proc: ChildProcessWithoutNullStreams,
    code: number | null,
    signal: NodeJS.Signals | null,
    errorMessage?: string
  ): void {
    const trailingStderr = this.stderrCarry + this.stderrDecoder.end();
    this.stderrCarry = '';
    if (trailingStderr.trim().length > 0) {
      this.pushLog(trailingStderr);
    }
    this.clearHealthyResetTimer();
    if (this.child === proc) {
      this.child = null;
    }

    if (this.shuttingDown) {
      return;
    }

    const detail = errorMessage
      ? scrubLogLine(errorMessage)
      : signal
        ? `signal ${signal}`
        : `exit code ${code ?? 'unknown'}`;
    const reason = `WoozyMailBridge exited unexpectedly (${detail}).`;
    this.pushLog(`[BridgeHost] ${reason}`);

    this.rejectAllPending(
      new BridgeRpcError(-32603, reason, {
        errorType: 'INTERNAL_ERROR',
        crashed: true,
      })
    );

    this.updateStatus({
      state: 'crashed',
      mode: this.options.demo ? 'demo' : 'live',
      binaryPath: this.status.binaryPath,
      pid: null,
      reason,
      restartCount: this.restartCount,
    });

    this.scheduleAutoRestartIfEligible();
  }

  private armHealthyResetTimer(proc: ChildProcessWithoutNullStreams): void {
    this.clearHealthyResetTimer();
    if (this.restartCount === 0) return;
    const resetMs = this.options.healthyResetMs ?? DEFAULT_HEALTHY_RESET_MS;
    if (resetMs <= 0) return;
    this.healthyResetTimer = setTimeout(() => {
      this.healthyResetTimer = null;
      if (this.child === proc && !this.shuttingDown && this.status.state === 'ready') {
        this.restartCount = 0;
        this.updateStatus({
          ...this.status,
          restartCount: 0,
        });
      }
    }, resetMs);
    if (typeof this.healthyResetTimer.unref === 'function') {
      this.healthyResetTimer.unref();
    }
  }

  private clearHealthyResetTimer(): void {
    if (this.healthyResetTimer) {
      clearTimeout(this.healthyResetTimer);
      this.healthyResetTimer = null;
    }
  }

  private scheduleAutoRestartIfEligible(): void {
    const autoRestart = this.options.autoRestart ?? true;
    const maxRestarts = this.options.maxRestarts ?? DEFAULT_MAX_RESTARTS;
    const ranLongEnough = Date.now() - this.lastSpawnAt > 500;
    if (autoRestart && this.restartCount < maxRestarts) {
      this.restartCount += 1;
      const delayMs = computeRestartBackoffMs(
        this.restartCount,
        ranLongEnough,
        this.options.backoffBaseMs,
        this.options.backoffMaxMs ?? DEFAULT_BACKOFF_MAX_MS
      );
      this.pushLog(
        `[BridgeHost] Scheduling restart #${this.restartCount}/${maxRestarts} in ${delayMs}ms.`
      );
      this.updateStatus({
        ...this.status,
        restartCount: this.restartCount,
        nextRestartMs: delayMs,
      });
      this.restartTimer = setTimeout(() => {
        this.restartTimer = null;
        if (!this.shuttingDown) {
          void this.start();
        }
      }, delayMs);
    }
  }

  private pushLog(rawLine: string): void {
    const clean = scrubLogLine(rawLine);
    this.stderrLogs.push(clean);
    if (this.stderrLogs.length > MAX_STDERR_LOG_LINES) {
      this.stderrLogs.splice(0, this.stderrLogs.length - MAX_STDERR_LOG_LINES);
    }
  }

  private rejectAllPending(error: BridgeRpcError): void {
    for (const [id, entry] of this.pending.entries()) {
      clearTimeout(entry.timer);
      this.pending.delete(id);
      if (entry.clientRequestId !== undefined) {
        this.clientRequestIds.delete(entry.clientRequestId);
      }
      entry.reject(error);
    }
    this.clientRequestIds.clear();
  }

  private updateStatus(next: Omit<BridgeStatusInfo, 'updatedAt'>): void {
    this.status = {
      ...next,
      updatedAt: new Date().toISOString(),
    };
    const snapshot = this.getStatus();
    for (const listener of this.statusListeners) {
      try {
        listener(snapshot);
      } catch {
        // Isolate listener failures
      }
    }
    this.emitEvent({
      method: 'bridge.status',
      params: snapshot as unknown as Record<string, unknown>,
    });
  }

  private emitFallbackStatusChanged(reason: string): void {
    this.emitEvent({
      method: 'status.changed',
      params: {
        seq: 0,
        timestamp: new Date().toISOString(),
        status: {
          mode: 'fallback',
          ready: false,
          isOffline: true,
          engine: { state: 'missing' },
          lastMailSync: null,
          accountCount: 0,
          accountErrors: {},
          calendar: { available: false, syncing: false, error: reason },
          tasks: { backend: 'fallback', available: false, error: reason },
          scheduled: { waitingCount: 0, failedCount: 0, clockArmed: false },
        },
      },
    });
  }

  private emitEvent(event: WoozyBridgeEvent): void {
    for (const listener of this.eventListeners) {
      try {
        listener(event);
      } catch {
        // Isolate listener failures
      }
    }
  }
}
