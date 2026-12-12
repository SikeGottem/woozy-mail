// @vitest-environment node
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { describe, expect, it } from 'vitest';

const execFileAsync = promisify(execFile);
import {
  BridgeHost,
  BridgeRpcError,
  buildBridgeChildEnv,
  computeRestartBackoffMs,
  DEFAULT_RPC_TIMEOUT_MS,
  GOG_SIGNIN_RPC_TIMEOUT_MS,
  LONG_RPC_TIMEOUT_MS,
  resolveBridgeBinary,
  resolveBundledGoogleOAuthFile,
  resolveRpcTimeoutMs,
  scrubLogLine,
} from '../bridgeHost';
import type { WoozyBridgeEvent } from '../ipcTypes';

describe('scrubLogLine (credential hygiene)', () => {
  it('redacts JSON secret fields, Bearer/Basic headers, API key prefixes, and key=value passwords', () => {
    const raw =
      'IMAP auth failed {"password":"super-secret-app-pw","refresh_token":"rt_999","x-api-key":"secret-hdr"} Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload token=abc12345 sk-ant-api03-secretkey1234567 gsk_secretgroqkey1234567 AIzaSyA1234567890abcdefghijk';
    const scrubbed = scrubLogLine(raw);
    expect(scrubbed).not.toContain('super-secret-app-pw');
    expect(scrubbed).not.toContain('rt_999');
    expect(scrubbed).not.toContain('secret-hdr');
    expect(scrubbed).not.toContain('eyJhbGciOiJIUzI1NiJ9');
    expect(scrubbed).not.toContain('abc12345');
    expect(scrubbed).not.toContain('sk-ant-api03');
    expect(scrubbed).not.toContain('gsk_secretgroq');
    expect(scrubbed).not.toContain('AIzaSyA123456');
    expect(scrubbed).toContain('[REDACTED]');
  });
});

describe('BridgeHost crash backoff & zombie-free shutdown', () => {
  it('computes bounded exponential restart backoff delays', () => {
    expect(computeRestartBackoffMs(1, true)).toBe(500);
    expect(computeRestartBackoffMs(2, true)).toBe(1000);
    expect(computeRestartBackoffMs(3, true)).toBe(2000);
    expect(computeRestartBackoffMs(1, false)).toBe(1500);
    expect(computeRestartBackoffMs(10, false)).toBe(30_000);
  });

  it('auto-restarts after unexpected crash with backoff and resets restartCount once healthy', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-crash-bridge-'));
    const scriptPath = path.join(tmpDir, 'crash-once-bridge.js');
    const markerPath = path.join(tmpDir, 'crashed-once.flag');

    fs.writeFileSync(
      scriptPath,
      `#!/usr/bin/env node
const fs = require('node:fs');
const readline = require('node:readline');
const marker = ${JSON.stringify(markerPath)};
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (msg.method === 'system.hello') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { bridgeVersion: '0.14.3', mode: 'demo' } }) + '\\n');
    if (!fs.existsSync(marker)) {
      fs.writeFileSync(marker, '1');
      setTimeout(() => process.exit(1), 25);
    }
    return;
  }
  if (msg.method === 'test.ping') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { alive: true } }) + '\\n');
  }
});
`,
      'utf8'
    );

    try {
      const states: string[] = [];
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [scriptPath],
        demo: true,
        autoRestart: true,
        maxRestarts: 3,
        backoffBaseMs: 40,
        healthyResetMs: 80,
      });
      host.onStatusChange((s) => states.push(s.state));

      await host.start();
      // Poll up to 2s for crash -> auto-restart -> healthy reset (immune to parallel test CPU jitter)
      const deadline = Date.now() + 2_000;
      while (Date.now() < deadline) {
        const st = host.getStatus();
        if (states.includes('crashed') && st.state === 'ready' && st.restartCount === 0) {
          break;
        }
        await new Promise((r) => setTimeout(r, 30));
      }
      expect(states).toContain('crashed');
      expect(host.getStatus().state).toBe('ready');
      expect(host.getStatus().restartCount).toBe(0);
      expect(await host.call<{ alive: boolean }>('test.ping')).toEqual({ alive: true });

      // killSync cleanly stops without throwing, and subsequent shutdown returns immediately
      host.killSync();
      await host.shutdown(100);
      expect(host.getStatus().state).toBe('stopped');
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});

describe('BridgeHost fallback mode when binary is missing', () => {
  it('emits fallback status events and rejects RPC calls cleanly without crashing', async () => {
    const emptyDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-missing-'));
    try {
      const events: WoozyBridgeEvent[] = [];
      const host = new BridgeHost({
        appRootDir: emptyDir,
        resourcesPath: emptyDir,
        isPackaged: true,
        autoRestart: false,
      });
      host.onEvent((e) => events.push(e));

      const status = await host.start();
      expect(status.state).toBe('fallback');
      expect(status.mode).toBe('fallback');
      expect(status.binaryPath).toBeNull();
      expect(events.some((e) => e.method === 'bridge.status')).toBe(true);
      expect(events.some((e) => e.method === 'status.changed')).toBe(true);

      await expect(host.call('mail.snapshot')).rejects.toMatchObject({
        code: -32003,
        data: { fallback: true },
      });

      await host.shutdown();
    } finally {
      fs.rmSync(emptyDir, { recursive: true, force: true });
    }
  });
});

describe('BridgeHost NDJSON JSON-RPC protocol with mock stdio process', () => {
  it('correlates concurrent out-of-order responses, forwards push events, scrubs stderr, and cancels on timeout', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-mock-bridge-'));
    const scriptPath = path.join(tmpDir, 'mock-bridge.js');

    // Mock NDJSON JSON-RPC 2.0 server written as executable Node script
    const mockScript = `#!/usr/bin/env node
const readline = require('node:readline');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
const cancelled = [];

rl.on('line', (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (msg.method === '$/cancelRequest') {
    cancelled.push(msg.params.id);
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', method: 'test.cancelled', params: { id: msg.params.id } }) + '\\r\\n');
    return;
  }
  if (msg.method === 'system.hello') {
    process.stderr.write('Bridge started with password=topsecret123\\n');
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { bridgeVersion: '0.1.0', mode: 'demo' } }) + '\\n');
    // Emit a push notification
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', method: 'status.changed', params: { seq: 1, status: { ready: true } } }) + '\\r\\n');
    return;
  }
  if (msg.method === 'test.slow') {
    setTimeout(() => {
      process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { order: 'slow', unicode: 'héllo 日本語' } }) + '\\n');
    }, 60);
    return;
  }
  if (msg.method === 'test.fast') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { order: 'fast' } }) + '\\n');
    return;
  }
  if (msg.method === 'test.error') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, error: { code: -32011, message: 'May have sent', data: { mayHaveSent: true } } }) + '\\n');
    return;
  }
  if (msg.method === 'test.hang') {
    // Never answers; tests per-call timeout + $/cancelRequest
    return;
  }
});
`;
    fs.writeFileSync(scriptPath, mockScript, 'utf8');

    try {
      const events: WoozyBridgeEvent[] = [];
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [scriptPath],
        demo: true,
        autoRestart: false,
      });
      host.onEvent((e) => events.push(e));

      const status = await host.start();
      expect(status.state).toBe('ready');

      // Out-of-order concurrent RPC correlation + UTF-8 check
      const [slowRes, fastRes] = await Promise.all([
        host.call<{ order: string; unicode: string }>('test.slow'),
        host.call<{ order: string }>('test.fast'),
      ]);
      expect(slowRes).toEqual({ order: 'slow', unicode: 'héllo 日本語' });
      expect(fastRes).toEqual({ order: 'fast' });

      // Domain error preservation
      try {
        await host.call('test.error');
        expect.unreachable('should have rejected');
      } catch (err) {
        expect(err).toBeInstanceOf(BridgeRpcError);
        const rpcErr = err as BridgeRpcError;
        expect(rpcErr.code).toBe(-32011);
        expect(rpcErr.data?.mayHaveSent).toBe(true);
      }

      // Per-call timeout triggers $/cancelRequest
      await expect(
        host.call('test.hang', {}, { timeoutMs: 80 })
      ).rejects.toMatchObject({
        code: -32800,
        data: { timeout: true },
      });

      // Wait briefly for cancel echo push event
      await new Promise((r) => setTimeout(r, 40));
      expect(events.some((e) => e.method === 'status.changed')).toBe(true);
      expect(events.some((e) => e.method === 'test.cancelled')).toBe(true);

      // Stderr ring buffer scrubs secrets
      const logs = host.getStderrLogs();
      expect(logs.some((l) => l.includes('password=[REDACTED]'))).toBe(true);
      expect(logs.some((l) => l.includes('topsecret123'))).toBe(false);

      await host.shutdown();
      expect(host.getStatus().state).toBe('stopped');
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});

describe('resolveBridgeBinary & native WoozyMailBridge discovery', () => {
  const resolution = resolveBridgeBinary({
    appRootDir: path.resolve(__dirname, '../..'),
    isPackaged: false,
  });

  const maybeIt = resolution.binaryPath ? it : it.skip;

  maybeIt(
    'locates the compiled WoozyMailBridge binary and validates --version NDJSON output',
    async () => {
      expect(resolution.binaryPath).toBeTruthy();
      const { stdout } = await execFileAsync(
        resolution.binaryPath!,
        ['--version'],
        { timeout: 5_000, windowsHide: true }
      );
      const info = JSON.parse(stdout.trim()) as {
        name: string;
        protocolVersion: string;
      };
      expect(info.name).toBe('WoozyMailBridge');
      expect(info.protocolVersion).toBe('1.0');
    }
  );

  maybeIt(
    'completes live interactive system.hello and core RPCs while stdin stays open',
    async () => {
      const host = new BridgeHost({
        binaryPath: resolution.binaryPath!,
        demo: true,
        autoRestart: false,
        helloTimeoutMs: 5_000,
      });
      try {
        const status = await host.start();
        expect(status.state).toBe('ready');
        expect(status.mode).toBe('demo');

        const [mail, cal, tasks, projects, flow, settings] = await Promise.all([
          host.call<{ rows: unknown[] }>('mail.snapshot', {}),
          host.call<{ calendars: unknown[] }>('calendar.snapshot', {}),
          host.call<{ today: unknown[] }>('tasks.snapshot', {}),
          host.call<{ projects: unknown[] }>('projects.snapshot', {}),
          host.call<{ nodes: unknown[] }>('projects.flowLayout', {
            projectId: 1,
            availableWidth: 960,
            axis: 'horizontal',
          }),
          host.call<{ preferences: Record<string, unknown> }>('settings.get', {}),
        ]);
        expect(Array.isArray(mail.rows)).toBe(true);
        expect(mail.rows.length).toBeGreaterThan(0);
        expect(Array.isArray(cal.calendars)).toBe(true);
        expect(Array.isArray(tasks.today)).toBe(true);
        expect(Array.isArray(projects.projects)).toBe(true);
        expect(Array.isArray(flow.nodes)).toBe(true);
        expect(settings.preferences.remoteImages).toBe('block');
        expect(settings.preferences.draftsAhead).toBe(false);
      } finally {
        await host.shutdown();
      }
      expect(host.getStatus().state).toBe('stopped');
    }
  );
});

describe('BridgeHost handshake failure lifecycle', () => {
  it('terminates hung child, clears child handle, and allows clean subsequent start() retries', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-hang-bridge-'));
    const hangScript = path.join(tmpDir, 'hang-bridge.js');
    fs.writeFileSync(
      hangScript,
      `#!/usr/bin/env node
process.stdin.resume();
setInterval(() => {}, 10000);
`,
      'utf8'
    );
    try {
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [hangScript],
        demo: true,
        autoRestart: false,
        helloTimeoutMs: 120,
      });

      const first = await host.start();
      expect(first.state).toBe('crashed');
      expect(first.pid).toBeNull();
      expect(first.reason).toContain('Bridge handshake failed');

      // Calling start() again must actually retry spawning (not return stale state because child was leaked).
      const second = await host.start();
      expect(second.state).toBe('crashed');
      expect(second.pid).toBeNull();

      await host.shutdown();
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});

describe('BridgeHost startup race queuing, client requestId cancel, dev/packaged resolution & Windows Path dedup', () => {
  it('queues concurrent call() requests behind an in-flight start() handshake without failing', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-race-bridge-'));
    const scriptPath = path.join(tmpDir, 'delayed-hello.js');
    fs.writeFileSync(
      scriptPath,
      `#!/usr/bin/env node
const readline = require('node:readline');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (msg.method === '$/cancelRequest') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', method: 'test.cancelled', params: { id: msg.params.id } }) + '\\n');
    return;
  }
  if (msg.method === 'system.hello') {
    setTimeout(() => {
      process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { bridgeVersion: '0.1.0', mode: 'demo' } }) + '\\n');
    }, 90);
    return;
  }
  if (msg.method === 'test.ping') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { pong: true } }) + '\\n');
    return;
  }
  if (msg.method === 'test.hang') {
    return;
  }
});
`,
      'utf8'
    );

    try {
      const events: WoozyBridgeEvent[] = [];
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [scriptPath],
        demo: true,
        autoRestart: false,
      });
      host.onEvent((e) => events.push(e));

      // Fire start() unawaited, then immediately issue RPCs (simulates mainWindow + todoBarWindow cold race)
      const startP = host.start();
      const [pingA, pingB] = await Promise.all([
        host.call<{ pong: boolean }>('test.ping'),
        host.call<{ pong: boolean }>('test.ping'),
      ]);
      await startP;

      expect(pingA).toEqual({ pong: true });
      expect(pingB).toEqual({ pong: true });

      // Client-supplied requestId maps cleanly to internal wire JSON-RPC ID for $/cancelRequest
      const hangPromise = host
        .call('test.hang', {}, { requestId: 'client-cancel-7', timeoutMs: 250 })
        .catch(() => 'timed-out');
      await new Promise((r) => setTimeout(r, 25));
      host.sendCancelNotification('client-cancel-7');
      await new Promise((r) => setTimeout(r, 40));
      const cancelEvent = events.find((e) => e.method === 'test.cancelled');
      expect(cancelEvent).toBeTruthy();
      expect(typeof cancelEvent?.params?.id).toBe('number');
      await hangPromise;

      await host.shutdown();
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('prefers .build/debug over stale resources/bin in dev mode, and resourcesPath/bin in packaged mode', () => {
    const fakeRepo = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-res-'));
    try {
      const appRoot = path.join(fakeRepo, 'windows');
      const packagedRes = path.join(fakeRepo, 'packaged-resources');
      const devDebugBin = path.join(fakeRepo, '.build', 'debug', 'WoozyMailBridge.exe');
      const stagedBin = path.join(appRoot, 'resources', 'bin', 'WoozyMailBridge.exe');
      const packagedBin = path.join(packagedRes, 'bin', 'WoozyMailBridge.exe');

      for (const p of [devDebugBin, stagedBin, packagedBin]) {
        fs.mkdirSync(path.dirname(p), { recursive: true });
        fs.writeFileSync(p, 'stub');
      }

      const devRes = resolveBridgeBinary({
        appRootDir: appRoot,
        resourcesPath: packagedRes,
        isPackaged: false,
        platform: 'win32',
      });
      expect(devRes.binaryPath).toBe(path.normalize(devDebugBin));

      const pkgRes = resolveBridgeBinary({
        appRootDir: appRoot,
        resourcesPath: packagedRes,
        isPackaged: true,
        platform: 'win32',
      });
      expect(pkgRes.binaryPath).toBe(path.normalize(packagedBin));

      // Removing .build/debug in dev mode falls back to staged windows/resources/bin
      fs.unlinkSync(devDebugBin);
      const devFallback = resolveBridgeBinary({
        appRootDir: appRoot,
        resourcesPath: packagedRes,
        isPackaged: false,
        platform: 'win32',
      });
      expect(devFallback.binaryPath).toBe(path.normalize(stagedBin));
    } finally {
      fs.rmSync(fakeRepo, { recursive: true, force: true });
    }
  });

  it('deduplicates Windows Path/PATH env keys into a single canonical Path with binDir prepended', () => {
    const env = buildBridgeChildEnv(
      'C:\\Program Files\\Woozy Mail\\resources\\bin\\WoozyMailBridge.exe',
      { Path: 'C:\\Windows\\System32;C:\\Tools', OTHER: '1' },
      { PATH: 'C:\\Custom;c:\\tools' },
      'win32'
    );
    const pathKeys = Object.keys(env).filter((k) => k.toLowerCase() === 'path');
    expect(pathKeys).toEqual(['Path']);
    expect(env.Path).toBe(
      'C:\\Program Files\\Woozy Mail\\resources\\bin;C:\\Custom;c:\\tools;C:\\Windows\\System32'
    );
    expect(env.OTHER).toBe('1');
  });

  it('handles stdin EPIPE errors gracefully without crashing main and cleanly awaits in-flight start() during shutdown/restart (WIN-01 / WIN-10)', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-epipe-bridge-'));
    const slowHelloScript = path.join(tmpDir, 'slow-hello-bridge.js');
    fs.writeFileSync(
      slowHelloScript,
      `#!/usr/bin/env node
const readline = require('node:readline');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (msg.method === 'system.hello') {
    setTimeout(() => {
      process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { bridgeVersion: '0.14.3', mode: 'demo' } }) + '\\n');
    }, 150);
    return;
  }
  if (msg.method === 'test.exitNow') {
    process.exit(0);
  }
  if (msg.method === 'test.ping') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { ok: true } }) + '\\n');
  }
});
`,
      'utf8'
    );

    const uncaughtErrors: Error[] = [];
    const onUncaught = (err: Error) => {
      uncaughtErrors.push(err);
    };
    process.on('uncaughtException', onUncaught);

    try {
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [slowHelloScript],
        demo: true,
        autoRestart: false,
      });

      // 1. Call restart() while an initial start() handshake is still in-flight (WIN-10)
      const inflightStart = host.start();
      await new Promise((r) => setTimeout(r, 25));
      const restartedStatus = await host.restart();
      await inflightStart.catch(() => {});

      expect(restartedStatus.state).toBe('ready');
      expect(await host.call<{ ok: boolean }>('test.ping')).toEqual({ ok: true });

      // 2. Force child exit and immediately fire sendCancelNotification / write to broken pipe (WIN-01)
      const dyingCall = host.call('test.exitNow').catch(() => {});
      host.sendCancelNotification(99999);
      await dyingCall;
      host.sendCancelNotification(99998);
      await new Promise((r) => setTimeout(r, 50));

      expect(uncaughtErrors).toHaveLength(0);
      await host.shutdown();
    } finally {
      process.off('uncaughtException', onUncaught);
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('discards >32 MiB multi-chunk oversized stdout frames once without killing unrelated pending RPCs', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-oversized-bridge-'));
    const scriptPath = path.join(tmpDir, 'oversized-bridge.js');
    fs.writeFileSync(
      scriptPath,
      `#!/usr/bin/env node
const readline = require('node:readline');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
let pendingOkId = null;

function writeAll(buf, cb) {
  if (process.stdout.write(buf)) {
    setImmediate(cb);
  } else {
    process.stdout.once('drain', cb);
  }
}

rl.on('line', (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (msg.method === 'system.hello') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { bridgeVersion: '0.14.3', mode: 'demo' } }) + '\\n');
    return;
  }
  if (msg.method === 'test.keepAlive') {
    pendingOkId = msg.id;
    return;
  }
  if (msg.method === 'test.oversized') {
    // Stream ~34 MiB (> 2 * 16 MiB) in 2 MiB chunks without a newline until the end.
    const prefix = Buffer.from('{"jsonrpc":"2.0","id":' + JSON.stringify(msg.id) + ',"result":{"blob":"', 'utf8');
    const chunk = Buffer.alloc(2 * 1024 * 1024, 0x61); // 2 MiB of 'a'
    let remainingChunks = 17; // 34 MiB total
    const step = () => {
      if (remainingChunks > 0) {
        remainingChunks -= 1;
        writeAll(chunk, step);
      } else {
        writeAll(Buffer.from('"}}\\n', 'utf8'), () => {
          if (pendingOkId !== null) {
            const id = pendingOkId;
            pendingOkId = null;
            process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, result: { survived: true } }) + '\\n');
          }
        });
      }
    };
    writeAll(prefix, step);
    return;
  }
  if (msg.method === 'test.ping') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { pong: true } }) + '\\n');
  }
});
`,
      'utf8'
    );

    try {
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [scriptPath],
        demo: true,
        autoRestart: false,
      });

      const status = await host.start();
      expect(status.state).toBe('ready');

      // Start an unrelated pending RPC first, then trigger the >32 MiB oversized frame.
      const unrelatedPromise = host.call<{ survived: boolean }>('test.keepAlive', {}, { timeoutMs: 10_000 });
      const oversizedPromise = host.call('test.oversized', {}, { timeoutMs: 10_000 });

      await expect(oversizedPromise).rejects.toMatchObject({
        code: -32603,
        data: { oversizedFrame: true },
      });

      // Unrelated pending RPC must NOT be killed by a second rejectOversizedFrame() on chunk >32 MiB.
      await expect(unrelatedPromise).resolves.toEqual({ survived: true });

      // Subsequent normal RPCs continue working cleanly after discard finishes.
      await expect(host.call<{ pong: boolean }>('test.ping')).resolves.toEqual({ pong: true });

      // Only one oversized-frame discard log entry should be recorded for the single >32 MiB frame.
      const discardLogs = host
        .getStderrLogs()
        .filter((l) => l.includes('Discarded oversized stdout JSON-RPC frame'));
      expect(discardLogs).toHaveLength(1);

      await host.shutdown();
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  }, 15_000);

  it('resolves bundled google-oauth.json beside WoozyMailBridge.exe or Electron resources and uses 5m10s timeout for accounts.addGmail', () => {
    expect(resolveRpcTimeoutMs('accounts.addGmail')).toBe(GOG_SIGNIN_RPC_TIMEOUT_MS);
    expect(resolveRpcTimeoutMs('accounts.addGmail')).toBeGreaterThanOrEqual(310_000);
    expect(resolveRpcTimeoutMs('mail.refresh')).toBe(LONG_RPC_TIMEOUT_MS);
    expect(resolveRpcTimeoutMs('mail.snapshot')).toBe(DEFAULT_RPC_TIMEOUT_MS);
    expect(resolveRpcTimeoutMs('accounts.addGmail', 45_000)).toBe(45_000);

    const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-oauth-bundle-'));
    try {
      const binDir = path.join(tmpRoot, 'resources', 'bin');
      fs.mkdirSync(binDir, { recursive: true });
      const fakeExe = path.join(binDir, 'WoozyMailBridge.exe');
      fs.writeFileSync(fakeExe, '');

      expect(
        resolveBundledGoogleOAuthFile(fakeExe, {
          resourcesPath: path.join(tmpRoot, 'resources'),
          appRootDir: tmpRoot,
        })
      ).toBeNull();

      const bundledPath = path.join(binDir, 'google-oauth.json');
      fs.writeFileSync(
        bundledPath,
        JSON.stringify({ client_id: '123.apps.googleusercontent.com', client_secret: 'sec' })
      );
      expect(
        resolveBundledGoogleOAuthFile(fakeExe, {
          resourcesPath: path.join(tmpRoot, 'resources'),
          appRootDir: tmpRoot,
        })
      ).toBe(path.normalize(bundledPath));
    } finally {
      fs.rmSync(tmpRoot, { recursive: true, force: true });
    }
  });

  it('discards oversized notifications with nested payload ids without rejecting unrelated pending RPCs', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'woozy-oversized-notif-'));
    const scriptPath = path.join(tmpDir, 'mock-oversized-notif-bridge.cjs');
    fs.writeFileSync(
      scriptPath,
      `
const readline = require('readline');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
let sendId = null;

function writeAll(buf, cb) {
  if (process.stdout.write(buf)) {
    setImmediate(cb);
  } else {
    process.stdout.once('drain', cb);
  }
}

rl.on('line', (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (msg.method === 'system.hello') {
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, result: { bridgeVersion: '0.14.3', mode: 'demo' } }) + '\\n');
    return;
  }
  if (msg.method === 'mail.send') {
    sendId = msg.id;
    // Emit an oversized mail.updated notification whose nested payload contains an "id" matching sendId!
    const prefix = Buffer.from(
      '{"jsonrpc":"2.0","method":"mail.updated","params":{"rows":[{"id":' + JSON.stringify(sendId) + ',"body":"',
      'utf8'
    );
    const chunk = Buffer.alloc(2 * 1024 * 1024, 0x62); // 2 MiB of 'b'
    let remaining = 9; // 18 MiB total (>16 MiB)
    const step = () => {
      if (remaining > 0) {
        remaining -= 1;
        writeAll(chunk, step);
      } else {
        writeAll(Buffer.from('"}]}}\\n', 'utf8'), () => {
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id: sendId, result: { sent: true } }) + '\\n');
        });
      }
    };
    writeAll(prefix, step);
  }
});
`,
      'utf8'
    );

    try {
      const host = new BridgeHost({
        binaryPath: process.execPath,
        spawnArgsPrefix: [scriptPath],
        demo: true,
        autoRestart: false,
      });
      await host.start();

      // Oversized notification with nested "id" must NOT reject the unrelated in-flight mail.send RPC.
      await expect(
        host.call<{ sent: boolean }>('mail.send', {}, { timeoutMs: 10_000 })
      ).resolves.toEqual({ sent: true });

      await host.shutdown();
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  }, 15_000);
});
