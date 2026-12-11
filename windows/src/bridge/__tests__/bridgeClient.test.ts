// Unit tests covering BridgeClient & DemoBridgeAdapter 75-RPC parity, Swift FlowLayout normalization, contextBridge error preservation, startup retry/reconnect, and cross-window demo sync.
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  BridgeClient,
  normalizeBridgeError,
  type BridgeConnectionSnapshot,
} from '../client';
import { DemoBridgeAdapter } from '../demoFallback';
import {
  BridgeRpcError,
  RPC_ERROR_CODE,
  type BridgeStatusInfo,
  type StickyUpdatedEvent,
  type SystemHelloResult,
  type TasksUpdatedEvent,
  type WoozyPreloadApi,
} from '../../types/models';

const MOCK_LIVE_HELLO: SystemHelloResult = {
  bridgeVersion: '0.1.0',
  protocolVersion: '1.0',
  mode: 'live',
  demoScenario: null,
  platform: 'windows',
  homeDir: 'C:\\Users\\ethan\\AppData\\Local\\WoozyMail',
  todoBackend: 'sqlite',
  timeZone: 'Australia/Sydney',
  capabilities: {
    localAi: true,
    claudeCli: true,
    gmailGog: true,
    outlookGraph: true,
    imapSmtp: true,
    progressiveSearch: true,
  },
  seq: 1,
};

// Lightweight in-memory BroadcastChannel test harness for deterministic cross-window tests in jsdom
class MockBroadcastChannel {
  static channels = new Map<string, Set<MockBroadcastChannel>>();
  readonly name: string;
  onmessage: ((event: MessageEvent) => void) | null = null;
  private closed = false;

  constructor(name: string) {
    this.name = name;
    let set = MockBroadcastChannel.channels.get(name);
    if (!set) {
      set = new Set();
      MockBroadcastChannel.channels.set(name, set);
    }
    set.add(this);
  }

  postMessage(data: unknown): void {
    if (this.closed) return;
    const peers = MockBroadcastChannel.channels.get(this.name);
    if (!peers) return;
    for (const peer of peers) {
      if (peer !== this && !peer.closed && peer.onmessage) {
        peer.onmessage({ data } as MessageEvent);
      }
    }
  }

  close(): void {
    this.closed = true;
    MockBroadcastChannel.channels.get(this.name)?.delete(this);
  }
}

afterEach(() => {
  MockBroadcastChannel.channels.clear();
  vi.unstubAllGlobals();
});

describe('BridgeClient & Swift RPC Contract Reconciliation', () => {
  it('normalizes compact Swift projects.flowLayout responses into crash-free FlowLayoutResult (Issue #1)', async () => {
    const swiftRawPayload = {
      projectId: 4,
      axis: 'horizontal',
      goalId: 44,
      columns: [
        {
          index: 0,
          cards: [
            {
              id: 'outside-52',
              kind: 'outside',
              stepIds: [],
              label: null,
              standing: 'waiting',
              hasInput: false,
              hasOutput: true,
              inputDone: true,
              isDone: false,
              outside: {
                id: 52,
                title: 'Renew the library card',
                projectName: null,
                done: false,
              },
            },
          ],
        },
        {
          index: 1,
          cards: [
            {
              id: 'step-40',
              kind: 'step',
              stepIds: [40],
              label: null,
              standing: 'done',
              hasInput: true,
              hasOutput: true,
              inputDone: true,
              isDone: true,
              outside: null,
            },
            {
              id: 'step-41',
              kind: 'step',
              stepIds: [41],
              label: null,
              standing: 'waiting',
              hasInput: true,
              hasOutput: false,
              inputDone: false,
              isDone: false,
              outside: null,
            },
          ],
        },
      ],
      nodes: [
        {
          stepId: 40,
          cardId: 'step-40',
          column: 1,
          row: 0,
          standing: 'done',
          isGoal: false,
          waitingOnNames: [],
          isExternal: false,
        },
        {
          stepId: 41,
          cardId: 'step-41',
          column: 1,
          row: 1,
          standing: 'waiting',
          isGoal: true,
          waitingOnNames: ['Renew library card'],
          isExternal: false,
        },
      ],
      links: [],
      outsideStubs: [],
      readingOrder: [40, 41],
      whereItsAt: '1 step waiting',
      geometry: {
        width: 1200,
        height: 420,
        cardWidth: 240,
        cardRects: {
          'outside-52': { x: 40, y: 40, width: 240, height: 74 },
          'step-40': { x: 348, y: 40, width: 240, height: 74 },
          'step-41': { x: 348, y: 140, width: 240, height: 74 },
        },
        linkPaths: [
          {
            id: 'outside-52>step-40',
            from: 'outside-52',
            to: 'step-40',
            done: false,
            isGhost: false,
            points: [
              { x: 280, y: 62 },
              { x: 348, y: 62 },
            ],
          },
        ],
      },
    };

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string): Promise<T> => {
        if (method === 'system.hello') return MOCK_LIVE_HELLO as T;
        if (method === 'projects.flowLayout') return swiftRawPayload as T;
        throw new Error(`Unexpected ${method}`);
      },
    };

    const client = new BridgeClient({ preferredMode: 'electron', preload });
    await client.connect();
    const layout = await client.projects.flowLayout(4, { axis: 'horizontal' });

    expect(layout.cards).toHaveLength(3);
    expect(layout.cards[0].column).toBe(0);
    expect(layout.cards[1].column).toBe(1);
    expect(layout.doneCount).toBe(1);
    expect(layout.canStartCount).toBe(0);
    expect(layout.nodes[1].waitingText).toBe('After Renew library card');

    expect(layout.geometry).not.toBeNull();
    expect(layout.geometry!.frames['step-41']).toMatchObject({
      cardId: 'step-41',
      x: 348,
      y: 140,
      width: 240,
      height: 74,
      inPort: { x: 348, y: 162 },
      outPort: { x: 588, y: 162 },
    });
    expect(layout.geometry!.levelStart).toEqual([40, 348]);
    expect(layout.geometry!.levelEnd).toEqual([280, 588]);
    expect(layout.geometry!.passes).toEqual({});
    expect(layout.geometry!.linkPaths[0].svgPath).toContain('M 280 62');
    client.dispose();
  });

  it('aligns mail.composeDraft, mail.setSenderRule, mail.makeTask, mail.draftsSaveNewEmail(null), tasks.uncomplete, tasks.softArchive, and calendar.respondInvite wire shapes (Issues #2, #3, #4, #10, #11, #13, #21)', async () => {
    const calls: Array<{ method: string; params: Record<string, unknown> }> = [];
    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params: Record<string, unknown> = {}): Promise<T> => {
        calls.push({ method, params });
        if (method === 'system.hello') return MOCK_LIVE_HELLO as T;
        if (method === 'mail.composeDraft') return { draft: 'Hi Nadia,\n\nLet us meet Tuesday.' } as T;
        if (method === 'mail.setSenderRule') {
          return { ok: true, address: params.address, rule: params.rule } as T;
        }
        if (method === 'mail.makeTask') {
          return {
            link: {
              threadKey: params.threadKey,
              taskId: 91,
              title: params.title,
              project: null,
              dueDate: null,
              done: false,
              createdAt: new Date().toISOString(),
              changeId: 'chg-91',
            },
          } as T;
        }
        if (method === 'mail.drafts.delete') return { deleted: true } as T;
        if (method === 'tasks.uncomplete') {
          return { ok: true, task: { id: 88, title: 'Reopened', status: 'todo' } } as T;
        }
        if (method === 'tasks.delete') {
          return { deleted: true, mode: 'softArchived', taskId: 88, changeId: 'chg-88' } as T;
        }
        if (method === 'calendar.respondInvite') {
          return { ok: true, answer: params.answer, event: null } as T;
        }
        throw new Error(`Unexpected ${method}`);
      },
    };

    const client = new BridgeClient({ preferredMode: 'electron', preload });
    await client.connect();

    // Issue #2: mail.composeDraft sends to: string[] & direction, normalizes { draft }
    const draftRes = await client.mail.composeDraft({
      to: 'nadia@juniperskin.example, maren@fernhill.example',
      subject: 'Tuesday',
      instruction: 'Ask about Tuesday morning',
    });
    expect(draftRes.draft).toBe('Hi Nadia,\n\nLet us meet Tuesday.');
    expect(draftRes.body).toBe(draftRes.draft);
    expect(draftRes.subject).toBe('Tuesday');
    expect(calls.find((c) => c.method === 'mail.composeDraft')?.params).toEqual({
      to: ['nadia@juniperskin.example', 'maren@fernhill.example'],
      subject: 'Tuesday',
      direction: 'Ask about Tuesday morning',
    });

    // Issue #3: mail.setSenderRule sends address (not email)
    const ruleRes = await client.mail.setSenderRule('nadia@juniperskin.example', 'show');
    expect(ruleRes).toEqual({ ok: true, address: 'nadia@juniperskin.example', rule: 'show' });
    expect(calls.find((c) => c.method === 'mail.setSenderRule')?.params).toEqual({
      address: 'nadia@juniperskin.example',
      rule: 'show',
    });

    // Issue #4: mail.makeTask converts dueDate: null -> includeDeadline: false and never sends raw dueDate
    await client.mail.makeTask({
      threadKey: 'studio@woozy.example/nadia',
      title: 'Send drafts',
      priority: 'high',
      dueDate: null,
    });
    expect(calls.find((c) => c.method === 'mail.makeTask')?.params).toEqual({
      threadKey: 'studio@woozy.example/nadia',
      title: 'Send drafts',
      priority: 'high',
      includeDeadline: false,
    });

    // Issue #13: draftsSaveNewEmail(null) routes to mail.drafts.delete
    const saveNullRes = await client.mail.draftsSaveNewEmail(null);
    expect(saveNullRes).toEqual({ saved: true });
    expect(calls.find((c) => c.method === 'mail.drafts.delete')?.params).toEqual({ kind: 'newEmail' });

    // Issue #11: tasks.uncomplete forwards optional changeId and fills top-level taskId from task.id
    const uncomp = await client.tasks.uncomplete(88, 'chg-prev');
    expect(uncomp.ok).toBe(true);
    expect(uncomp.taskId).toBe(88);
    expect(calls.find((c) => c.method === 'tasks.uncomplete')?.params).toEqual({
      taskId: 88,
      changeId: 'chg-prev',
    });

    // Issue #10: tasks.softArchive normalizes { deleted, mode } into unified shape
    const archived = await client.tasks.softArchive(88);
    expect(archived).toEqual({
      deleted: true,
      archived: true,
      mode: 'softArchived',
      taskId: 88,
      changeId: 'chg-88',
    });

    // Issue #21: calendar.respondInvite strips empty string eventId
    await client.calendar.respondInvite({
      eventId: '',
      threadKey: 'studio@woozy.example/invite',
      answer: 'accepted',
    });
    expect(calls.find((c) => c.method === 'calendar.respondInvite')?.params).toEqual({
      threadKey: 'studio@woozy.example/invite',
      answer: 'accepted',
    });

    client.dispose();
  });

  it('preserves structured RPC error codes and data via rpcEnvelope, plain objects, and stripped-Error fallback (Issue #5)', async () => {
    // 1. rpcEnvelope path preserves exact code + data inside renderer realm
    const envelopePreload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async () => {
        throw new Error('should prefer rpcEnvelope');
      },
      rpcEnvelope: async <T,>(method: string) => {
        if (method === 'system.hello') return { ok: true, result: MOCK_LIVE_HELLO as T };
        return {
          ok: false,
          error: {
            code: RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT,
            message: 'An earlier send may have gone through.',
            data: { errorType: 'SEND_UNKNOWN_MAY_HAVE_SENT', mayHaveSent: true },
          },
        };
      },
    };
    const envClient = new BridgeClient({ preferredMode: 'electron', preload: envelopePreload });
    await envClient.connect();
    await expect(
      envClient.mail.sendReply({ threadKey: 'a/b', body: 'hi', replyAll: false })
    ).rejects.toMatchObject({
      code: RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT,
      data: { errorType: 'SEND_UNKNOWN_MAY_HAVE_SENT', mayHaveSent: true },
    });
    envClient.dispose();

    // 2. Plain structured-cloneable error object
    const plain = normalizeBridgeError({
      code: RPC_ERROR_CODE.GUESSED_SERVERS_UNCONFIRMED,
      message: 'Confirm guessed servers',
      data: { errorType: 'GUESSED_SERVERS_UNCONFIRMED', resolvedImap: { host: 'imap.example.com' } },
    });
    expect(plain).toBeInstanceOf(BridgeRpcError);
    expect(plain.code).toBe(RPC_ERROR_CODE.GUESSED_SERVERS_UNCONFIRMED);
    expect(plain.data.resolvedImap).toEqual({ host: 'imap.example.com' });

    // 3. Stripped Error (contextBridge drops custom .code/.data) still recovers critical domain codes
    const strippedSafety = normalizeBridgeError(
      new Error('Woozy Mail never deletes email. Use mail.archive instead.')
    );
    expect(strippedSafety.code).toBe(RPC_ERROR_CODE.SAFETY_VIOLATION);

    const strippedAttach = normalizeBridgeError(
      new Error('Your reply mentions an attachment, but no files are attached.')
    );
    expect(strippedAttach.code).toBe(RPC_ERROR_CODE.MISSING_ATTACHMENT_CHECK);

    const strippedMaySent = normalizeBridgeError(
      new Error('Sending was interrupted after dispatch. Check Sent before trying again.')
    );
    expect(strippedMaySent.code).toBe(RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT);
    expect(strippedMaySent.data.mayHaveSent).toBe(true);
  });

  it('retries transient startup STORE_UNAVAILABLE errors instead of stranding Electron in Demo mode, and upgrades on bridge.status ready (Issue #7 / UX-013)', async () => {
    let attempts = 0;
    const retryPreload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string): Promise<T> => {
        if (method === 'system.hello') {
          attempts += 1;
          if (attempts < 3) {
            throw {
              code: RPC_ERROR_CODE.STORE_UNAVAILABLE,
              message: 'WoozyMailBridge process is not running.',
            };
          }
          return MOCK_LIVE_HELLO as T;
        }
        return {} as T;
      },
    };

    const client = new BridgeClient({
      preferredMode: 'auto',
      preload: retryPreload,
      handshakeTimeoutMs: 5000,
      handshakeRetryDelaysMs: [10, 10, 10],
    });
    const hello = await client.connect();
    expect(attempts).toBe(3);
    expect(client.mode).toBe('electron');
    expect(client.connectionState).toBe('electron');
    expect(hello.mode).toBe('live');
    client.dispose();

    // Auto-upgrade when BridgeHost becomes ready AFTER initial fallback
    let ready = false;
    const listenerBox: {
      current: ((ev: { method: string; params?: Record<string, unknown> }) => void) | null;
    } = { current: null };
    const latePreload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string): Promise<T> => {
        if (method === 'system.hello') {
          if (!ready) {
            throw {
              code: RPC_ERROR_CODE.STORE_UNAVAILABLE,
              message: 'WoozyMailBridge is still starting.',
            };
          }
          return MOCK_LIVE_HELLO as T;
        }
        return {} as T;
      },
      onNotification: (cb) => {
        listenerBox.current = cb;
        return () => {
          listenerBox.current = null;
        };
      },
    };

    const lateClient = new BridgeClient({
      preferredMode: 'auto',
      preload: latePreload,
      handshakeTimeoutMs: 500,
      handshakeRetryDelaysMs: [5],
    });
    const transitions: BridgeConnectionSnapshot[] = [];
    lateClient.onConnectionChange((snap) => transitions.push(snap));

    const firstHello = await lateClient.connect();
    expect(firstHello.mode).toBe('demo');
    expect(lateClient.mode).toBe('demo');

    // Now BridgeHost finishes starting and emits bridge.status: ready
    ready = true;
    const readyStatus: BridgeStatusInfo = {
      state: 'ready',
      mode: 'live',
      binaryPath: '/bin/WoozyMailBridge',
      pid: 4242,
      restartCount: 0,
      updatedAt: new Date().toISOString(),
    };
    listenerBox.current?.({
      method: 'bridge.status',
      params: readyStatus as unknown as Record<string, unknown>,
    });

    await vi.waitFor(() => {
      expect(lateClient.mode).toBe('electron');
    });
    expect(lateClient.bridgeStatus?.pid).toBe(4242);
    expect(transitions.some((t) => t.mode === 'electron' && t.state === 'electron')).toBe(true);
    lateClient.dispose();
  });

  it('reconciles DemoBridgeAdapter parity: tasks.updated includes done tasks, mail.makeTask obeys CONTRACT.md, settings.get filters by tab, and cross-window BroadcastChannel syncs tasks & stickies (Issues #4, #6, #20, UX-014, UX-015)', async () => {
    vi.stubGlobal('BroadcastChannel', MockBroadcastChannel);

    const winA = new DemoBridgeAdapter(new Date(), { crossWindowSync: true });
    const winB = new DemoBridgeAdapter(new Date(), { crossWindowSync: true });

    // Issue #6: tasks.updated push keeps completed tasks
    const taskEventsB: Array<{ doneCount: number; total: number }> = [];
    winB.subscribe((ev) => {
      if (ev.method === 'tasks.updated') {
        const params = ev.params as TasksUpdatedEvent;
        taskEventsB.push({
          doneCount: params.tasks.all.filter((t) => t.status === 'done').length,
          total: params.tasks.all.length,
        });
      }
    });

    const added = await winA.rpc<{ task: { id: number; title: string } }>('tasks.add', {
      title: 'Cross-window synced task',
    });
    expect(taskEventsB.length).toBeGreaterThanOrEqual(1);
    expect(taskEventsB[taskEventsB.length - 1].doneCount).toBeGreaterThan(0);

    const bSnap = await winB.rpc<{ all: Array<{ id: number; title: string }> }>('tasks.snapshot', {
      includeDone: true,
    });
    expect(bSnap.all.some((t) => t.id === added.task.id && t.title === 'Cross-window synced task')).toBe(
      true
    );

    // UX-014: Daily sticky save emits tasks.stickyUpdated and syncs to sibling window
    const stickyEventsB: Array<{ scope: string; content?: string }> = [];
    winB.subscribe((ev) => {
      if (ev.method === 'tasks.stickyUpdated') {
        const params = ev.params as StickyUpdatedEvent;
        stickyEventsB.push({ scope: params.scope, content: params.content });
      }
    });
    const stickyA = await winA.rpc<{ date: string; base: string }>('tasks.sticky.get', {
      date: '2026-12-11',
    });
    await winA.rpc('tasks.sticky.save', {
      date: '2026-12-11',
      base: stickyA.base,
      content: 'Synced journal line',
    });
    expect(stickyEventsB).toEqual([{ scope: 'daily', content: 'Synced journal line' }]);
    const stickyB = await winB.rpc<{ content: string }>('tasks.sticky.get', {
      date: '2026-12-11',
    });
    expect(stickyB.content).toBe('Synced journal line');

    // Issue #4: mail.makeTask never invents arbitrary dueDate — strictly obeys brief.deadline & includeDeadline
    const mailSnap = await winA.rpc<{ rows: Array<{ id: string; brief: { deadline: { date: string } | null } | null }> }>('mail.snapshot');
    const rowWithDeadline = mailSnap.rows.find((r) => r.brief?.deadline?.date);
    expect(rowWithDeadline).toBeDefined();

    const taskWithoutDeadline = await winA.rpc<{ link: { dueDate: string | null } }>('mail.makeTask', {
      threadKey: rowWithDeadline!.id,
      title: 'No deadline task',
      includeDeadline: false,
      dueDate: '2099-01-01', // Must be ignored per CONTRACT.md!
    });
    expect(taskWithoutDeadline.link.dueDate).toBeNull();

    const taskWithBriefDeadline = await winA.rpc<{ link: { dueDate: string | null } }>('mail.makeTask', {
      threadKey: rowWithDeadline!.id,
      title: 'Brief deadline task',
      includeDeadline: true,
      dueDate: '2099-01-01', // Must be ignored in favor of brief.deadline!
    });
    expect(taskWithBriefDeadline.link.dueDate).toBe(rowWithDeadline!.brief!.deadline!.date);

    // Issue #20: settings.get({ tab: 'mail' }) returns only the 16 Mail preferences
    const mailSettings = await winA.rpc<{ preferences: Record<string, unknown> }>('settings.get', {
      tab: 'mail',
    });
    expect(Object.keys(mailSettings.preferences)).toHaveLength(16);
    expect('undoSendSeconds' in mailSettings.preferences).toBe(true);
    expect('weekStart' in mailSettings.preferences).toBe(false);

    // Issue #26: projects.addStep accepts projectId: null for loose step, projects.update edits project
    const loose = await winA.rpc<{ step: { projectId: number | null; title: string } }>(
      'projects.addStep',
      { projectId: null, title: 'Loose step' }
    );
    expect(loose.step.projectId).toBeNull();

    const projSnap = await winA.rpc<{ projects: Array<{ id: number; name: string }> }>('projects.snapshot');
    const updatedProj = await winA.rpc<{ project: { id: number; name: string; status: string } }>(
      'projects.update',
      { projectId: projSnap.projects[0].id, name: 'Renamed Studio', status: 'on_hold' }
    );
    expect(updatedProj.project.name).toBe('Renamed Studio');
    expect(updatedProj.project.status).toBe('on_hold');

    winA.dispose();
    winB.dispose();
  });
});
