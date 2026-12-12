// Unit tests covering BridgeClient & DemoBridgeAdapter 75-RPC parity, Swift FlowLayout normalization, contextBridge error preservation, startup retry/reconnect, and cross-window demo sync.
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  BridgeClient,
  normalizeBridgeError,
  scrubErrorMessage,
  type BridgeConnectionSnapshot,
} from '../client';
import { DemoBridgeAdapter } from '../demoFallback';
import {
  BridgeRpcError,
  DEFAULT_PREFERENCES,
  RPC_ERROR_CODE,
  type AIConfigChangedEvent,
  type AIHealthChangedEvent,
  type BridgeStatusInfo,
  type GmailOAuthProgressEvent,
  type StickyUpdatedEvent,
  type SystemHelloResult,
  type TasksUpdatedEvent,
  type WoozyPreloadApi,
} from '../../types/models';
import {
  filterShortcutGroups,
  formatKeycap,
  formatKeycaps,
  formatShortcut,
  getSettingsShortcutGroups,
  resolveShortcutAction,
  SETTINGS_SHORTCUT_GROUPS,
  type KeyboardEventLike,
  type ShortcutDispatchContext,
} from '../../utils/shortcuts';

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

    // Issue #20 (v0.14.3): settings.get({ tab: 'mail' }) returns all 19 Mail preferences (16 + smartAutoSort/promoAutoFold/customAutoSortLabels)
    const mailSettings = await winA.rpc<{ preferences: Record<string, unknown> }>('settings.get', {
      tab: 'mail',
    });
    expect(Object.keys(mailSettings.preferences)).toHaveLength(19);
    expect('undoSendSeconds' in mailSettings.preferences).toBe(true);
    expect('smartAutoSort' in mailSettings.preferences).toBe(true);
    expect('promoAutoFold' in mailSettings.preferences).toBe(true);
    expect('customAutoSortLabels' in mailSettings.preferences).toBe(true);
    expect('weekStart' in mailSettings.preferences).toBe(false);
    expect(Object.keys(DEFAULT_PREFERENCES)).toHaveLength(66);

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

  it('wires ALL v0.14.3 Bridge RPCs (Native Google OAuth, Multi-AI, Routing, Health, Subscriptions, Smart Auto-Sort, Promo Auto-Fold, Tone Chips, Snippets, Calendar Sets, Dissolve, FTUE, Updates) across BridgeClient & DemoBridgeAdapter', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const hello = await client.connect();
    expect(hello.bridgeVersion).toBe('0.14.3');
    expect(hello.capabilities.nativeGoogleOAuth).toBe(true);
    expect(hello.capabilities.multiProviderAi).toBe(true);
    expect(hello.capabilities.smartAutoSort).toBe(true);
    expect(hello.capabilities.ftueStudio).toBe(true);

    // 1. Unified service.state
    const state = await client.service.state();
    expect(state.appVersion).toBe('0.14.3');
    expect(state.ai.enabledConnectionCount).toBe(2);
    expect(state.googleOAuth.nativeEmails).toContain('studio@woozy.example');
    expect(state.voice.detectedSampleCount).toBeGreaterThanOrEqual(3);
    expect(state.ftue.completed).toBe(true);

    // 2. Smart Auto-Sort & Promo Auto-Fold guardrail
    const mailSnap = await client.mail.snapshot();
    expect(mailSnap.smartAutoSort).toBe(true);
    expect(mailSnap.promoAutoFold).toBe(true);
    expect(mailSnap.groups?.need.length).toBeGreaterThan(0);
    const promoRow = mailSnap.rows.find((r) => r.id === 'studio@woozy.example/promo-saas');
    expect(promoRow).toBeDefined();
    expect(promoRow?.brief?.kind).toBe('fyi'); // Clamped from needsYou by promo+low guardrail!
    expect(promoRow?.autoSortGroup).toBe('bulk');
    expect(promoRow?.promoAutoFolded).toBe(true);

    // Turning promoAutoFold off unfolds promo-saas from bulk -> fyi
    await client.ai.routing.set({ promoAutoFold: false });
    const unfolded = await client.mail.brief({ threadKey: 'studio@woozy.example/promo-saas' });
    expect(unfolded.promoAutoFolded).toBe(false);
    expect(unfolded.autoSortGroup).toBe('fyi');
    const rebriefRes = await client.mail.rebriefInbox();
    expect(rebriefRes.ok).toBe(true);
    expect(rebriefRes.count).toBeGreaterThan(0);

    // 3. Unified mail.draft + Writing Tone Chips + Rewrite + Snippets
    const tones = await client.writing.tones();
    expect(tones.tones.map((t) => t.id)).toEqual([
      'warm-concise',
      'direct-crisp',
      'friendly-detailed',
      'formal-polished',
    ]);
    const drafted = await client.mail.draft({
      threadKey: 'studio@woozy.example/nadia',
      direction: 'Send drafts tomorrow morning',
      tone: 'formal-polished',
      includeVoiceSamples: true,
      voiceSampleCount: 3,
    });
    expect(drafted.draft).toContain('Kind Regards');
    expect(drafted.toneApplied).toBe('formal-polished');
    expect(drafted.voiceSamplesUsed).toBe(3);

    const rewritten = await client.writing.rewrite({
      text: 'Hey Nadia,\n\nI will send the files tomorrow morning. Also let us check color swatches.\n\nCheers,\nAlex',
      tone: 'direct-crisp',
    });
    expect(rewritten.text).toBe(rewritten.draft);
    expect(rewritten.toneApplied).toBe('direct-crisp');

    const initialSnippets = await client.writing.snippets.list();
    expect(initialSnippets.snippets.some((s) => s.shortcut === ';cal')).toBe(true);
    const savedSnip = await client.writing.snippets.save({
      name: 'Intro',
      shortcut: 'intro',
      body: 'Nice to meet you!',
    });
    expect(savedSnip.snippet.shortcut).toBe(';intro');
    await client.writing.snippets.delete(savedSnip.snippet.id);

    // 4. Native Google OAuth Accounts
    const oauthProgress: GmailOAuthProgressEvent[] = [];
    const unsubOAuth = client.on('accounts.gmailOAuthProgress', (ev) => oauthProgress.push(ev));
    const started = await client.accounts.gmail.startOAuth({
      loginHint: 'newuser@woozy.example',
      label: 'Side Project',
    });
    expect(started.status).toBe('waitingBrowser');
    expect(started.authUrl).toMatch(/^https:\/\/accounts\.google\.com\//);
    const doneOAuth = await client.accounts.gmail.oauthStatus({ sessionId: started.sessionId! });
    expect(doneOAuth.status).toBe('completed');
    expect(doneOAuth.email).toBe('newuser@woozy.example');
    expect(oauthProgress.length).toBeGreaterThanOrEqual(2);
    unsubOAuth();

    const nativeList = await client.accounts.gmail.listNative();
    expect(nativeList.signedInEmails).toContain('newuser@woozy.example');
    const signedOut = await client.accounts.gmail.signOut({ email: 'newuser@woozy.example' });
    expect(signedOut.signedOut).toBe(true);

    const imported = await client.accounts.gmail.importOAuthClient({
      json: JSON.stringify({
        installed: {
          client_id: '1234567890.apps.googleusercontent.com',
          client_secret: 'demo-desktop-secret',
        },
      }),
    });
    expect(imported.imported).toBe(true);

    // 5. Multi-Provider AI Connections, Two-Role Routing, Health & Subscriptions
    const aiConfigEvents: AIConfigChangedEvent[] = [];
    const aiHealthEvents: AIHealthChangedEvent[] = [];
    const unsubCfg = client.on('ai.configChanged', (ev) => aiConfigEvents.push(ev));
    const unsubHealth = client.on('ai.healthChanged', (ev) => aiHealthEvents.push(ev));

    const presets = await client.ai.connections.presets();
    expect(presets.presets.some((p) => p.id === 'lm-studio')).toBe(true);
    expect(presets.subscriptions.map((s) => s.provider)).toEqual(['claude', 'codex', 'gemini']);

    // Plaintext remote HTTP AI endpoint MUST be refused with -32022 SAFETY_VIOLATION
    await expect(
      client.ai.connections.save({
        id: 'customOpenAI',
        kind: 'customOpenAI',
        baseUrl: 'http://remote-ai.example/v1',
        enabled: true,
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });

    // Local loopback LM Studio succeeds and never returns apiKey plaintext
    const savedLm = await client.ai.connections.save({
      kind: 'lmStudio',
      baseUrl: 'http://127.0.0.1:1234/v1',
      apiKey: 'sk-test-secret-999999999999',
      enabled: true,
    });
    expect(savedLm.connection.id).toBe('lm-studio');
    expect(savedLm.connection.hasApiKey).toBe(true);
    expect('apiKey' in savedLm.connection).toBe(false);

    // Scanner-only Jev cannot be assigned as Writer (-32602)
    await client.ai.connections.save({ id: 'jev', kind: 'jev', enabled: true });
    await expect(client.ai.routing.set({ writer: 'jev' })).rejects.toMatchObject({
      code: RPC_ERROR_CODE.INVALID_PARAMS,
    });

    // Test connection failure triggers AIHealthAlert & dismiss clears it
    const badTest = await client.ai.connections.test({ id: 'groq', apiKey: 'invalid' });
    expect(badTest.ok).toBe(false);
    expect((await client.ai.health.get()).activeAlert).not.toBeNull();
    const dismissed = await client.ai.health.dismiss();
    expect(dismissed.dismissed).toBe(true);
    expect(dismissed.health.activeAlert).toBeNull();
    expect(aiConfigEvents.length).toBeGreaterThan(0);
    expect(aiHealthEvents.length).toBeGreaterThan(0);

    // Gemini OAuth & CLI subscriptions
    const gemStart = await client.ai.connections.startGoogleGeminiOAuth();
    expect(gemStart.authUrl).toMatch(/^https:\/\/accounts\.google\.com\//);
    const gemDone = await client.ai.connections.googleGeminiOAuthStatus({
      sessionId: gemStart.sessionId!,
    });
    expect(gemDone.signedIn).toBe(true);
    const subs = await client.ai.subscriptions.detect();
    expect(subs.subscriptions).toHaveLength(3);
    const cliLogin = await client.ai.subscriptions.login({ provider: 'claude' });
    expect(cliLogin.mode).toBe('cliCommand');
    expect(cliLogin.argv).toEqual(['auth', 'login']);
    expect(cliLogin.scriptPath).toBeNull();
    await client.ai.connections.delete('lm-studio');
    unsubCfg();
    unsubHealth();

    // 6. Calendar Sets & Projects Dissolve
    const setsBefore = await client.calendar.sets.list();
    expect(setsBefore.sets.length).toBeGreaterThanOrEqual(2);
    const savedSet = await client.calendar.sets.save({
      name: 'Deep Focus',
      shownIds: ['primary'],
    });
    expect(savedSet.set.name).toBe('Deep Focus');
    await client.calendar.sets.delete(savedSet.set.id);

    const createdProj = await client.projects.create({
      name: 'Temp Sprint',
      steps: ['Step A', 'Step B'],
    });
    const dissolved = await client.projects.dissolve(createdProj.project.id);
    expect(dissolved.ok).toBe(true);

    // 7. FTUE Studio lifecycle & atomic unknown-preference validation
    const resetFtue = await client.ftue.reset();
    expect(resetFtue.completed).toBe(false);
    expect(resetFtue.currentStepId).toBe('welcome');
    const stepVoice = await client.ftue.update({ step: 'voice' });
    expect(stepVoice.currentStep).toBe(2);
    const completedFtue = await client.ftue.complete();
    expect(completedFtue.completed).toBe(true);
    expect(completedFtue.currentStepId).toBe('ready');

    await expect(
      client.settings.update({
        preferences: { bogusUnknownPref: true } as unknown as Record<string, unknown>,
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.INVALID_PARAMS });

    // 8. Secret scrubbing for new AI provider key patterns
    expect(
      scrubErrorMessage('Auth failed for sk-ant-api03-verysecret12345 and gsk_secret99999999999')
    ).not.toContain('verysecret');

    // 9. Demo scenarios: ftue & aiAlert
    const ftueClient = new BridgeClient({ preferredMode: 'demo', demoScenario: 'ftue' });
    expect((await ftueClient.ftue.get()).completed).toBe(false);
    ftueClient.dispose();

    const alertClient = new BridgeClient({ preferredMode: 'demo', demoScenario: 'aiAlert' });
    const alertStatus = await alertClient.system.status();
    expect(alertStatus.brokenAiCount).toBeGreaterThanOrEqual(1);
    expect(alertStatus.aiHealthAlert?.fellBackToOnDevice).toBe(true);
    alertClient.dispose();

    client.dispose();
  });

  it('formats Windows-native keycaps (Ctrl, Alt, Shift, Enter, Backspace — zero ⌘/⌥ on Windows) and exports full SettingsShortcuts catalog', () => {
    expect(formatKeycap('Mod', 'windows')).toBe('Ctrl');
    expect(formatKeycap('Alt', 'windows')).toBe('Alt');
    expect(formatKeycap('Shift', 'windows')).toBe('Shift');
    expect(formatKeycap('Enter', 'windows')).toBe('Enter');
    expect(formatKeycap('Backspace', 'windows')).toBe('Backspace');
    // Stray macOS glyphs passed on Windows are always translated to Windows labels
    expect(formatKeycaps(['⌘', '⌥', '⇧', '⌫', '↵'], 'windows')).toEqual([
      'Ctrl',
      'Alt',
      'Shift',
      'Backspace',
      'Enter',
    ]);
    expect(formatShortcut('Alt+Space', 'windows')).toBe('Alt+Space');
    expect(formatShortcut('Delete / Backspace', 'windows')).toBe('Delete / Backspace');

    // Every Settings › Shortcuts group on Windows must have ZERO ⌘ or ⌥ glyphs
    expect(SETTINGS_SHORTCUT_GROUPS.length).toBe(11);
    for (const group of getSettingsShortcutGroups('windows')) {
      for (const row of group.rows) {
        for (const cap of row.caps) {
          expect(cap).not.toContain('⌘');
          expect(cap).not.toContain('⌥');
          expect(cap).not.toContain('⇧');
          expect(cap).not.toContain('⌫');
        }
      }
    }

    // Live alias search finds Alt+Space via "option" or "todobar" and Ctrl+K via "command"
    const cmdMatches = filterShortcutGroups(SETTINGS_SHORTCUT_GROUPS, 'command bar');
    expect(cmdMatches.some((g) => g.rows.some((r) => r.caps.includes('Ctrl+K')))).toBe(true);
    const delMatches = filterShortcutGroups(SETTINGS_SHORTCUT_GROUPS, 'backspace', 'calendar');
    expect(delMatches.some((g) => g.rows.some((r) => r.caps.includes('Backspace')))).toBe(true);

    // Ctrl+P MUST NOT fire while Compose modal is open
    const ctx: ShortcutDispatchContext = {
      platform: 'windows',
      activePlace: 'mail',
      setupOpen: false,
      linkWarningOpen: false,
      settingsOpen: false,
      accountsModalOpen: false,
      shortcutsOpen: false,
      commandBarOpen: false,
      composeOpen: true,
      openThreadKey: 'studio@woozy.example/nadia',
      hasMailCursor: true,
      activeReadingPane: 'none',
      calendarFormOpen: false,
      calendarEventSelected: false,
      hasUndoableToast: false,
    };
    const ctrlP: KeyboardEventLike = {
      key: 'p',
      ctrlKey: true,
      metaKey: false,
      altKey: false,
      shiftKey: false,
      preventDefault: () => {},
    };
    expect(resolveShortcutAction(ctrlP, ctx)).toBeNull();
    expect(resolveShortcutAction(ctrlP, { ...ctx, composeOpen: false })).toEqual({
      type: 'printEmail',
    });
  });

  it('supports mail.labels.* 5-RPC contract, DemoBridgeAdapter round-trips with labelUnreadCounts, and enforces -32022 SAFETY_VIOLATION pre-flight guard', async () => {
    // 1. Electron preload wire test + defense-in-depth -32022 guard (0 IPC calls for TRASH/SPAM/DRAFT/delete/trash)
    const rpcSpy = vi.fn(async (method: string, params: Record<string, unknown> = {}) => {
      if (method === 'system.hello') return MOCK_LIVE_HELLO;
      if (method === 'mail.labels.list') {
        return {
          labels: [
            {
              id: 'Label_1',
              accountId: 'studio@woozy.example',
              key: 'studio@woozy.example/Label_1',
              name: 'Clients',
              colorHex: '#4986e7',
              kind: 'user',
              isLocalOnly: false,
            },
          ],
          counts: { 'studio@woozy.example/Label_1': 2 },
          unreadCounts: { 'studio@woozy.example/Label_1': 1 },
        };
      }
      if (method === 'mail.labels.create') {
        return {
          label: {
            id: 'Label_2',
            accountId: String(params.accountId),
            key: `${String(params.accountId)}/Label_2`,
            name: String(params.name),
            colorHex: (params.colorHex as string | null) ?? null,
            kind: 'user',
            isLocalOnly: false,
          },
        };
      }
      if (method === 'mail.labels.update') {
        return {
          label: {
            id: String(params.labelId),
            accountId: String(params.accountId),
            key: `${String(params.accountId)}/${String(params.labelId)}`,
            name: String(params.name),
            colorHex: (params.colorHex as string | null) ?? null,
            kind: 'user',
            isLocalOnly: false,
          },
        };
      }
      if (method === 'mail.labels.apply') {
        return {
          threadKey: String(params.threadKey),
          labelIds: Array.isArray(params.addLabelIds) ? (params.addLabelIds as string[]) : [],
        };
      }
      if (method === 'mail.labels.threads') {
        return {
          labelKey: `${String(params.accountId)}/${String(params.labelId)}`,
          rows: [],
        };
      }
      throw new Error(`Unexpected method ${method}`);
    });

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: rpcSpy as WoozyPreloadApi['rpc'],
    };

    const electronClient = new BridgeClient({ preferredMode: 'electron', preload });
    await electronClient.connect();
    rpcSpy.mockClear();

    // Hard safety guard: mail.delete, mail.trash, and TRASH/SPAM/DRAFT label mutations MUST reject with -32022 BEFORE reaching preload.rpc
    await expect(electronClient.rpc('mail.delete', { threadKey: 'studio@woozy.example/nadia' })).rejects.toMatchObject({
      code: RPC_ERROR_CODE.SAFETY_VIOLATION,
      errorType: 'SAFETY_VIOLATION',
    });
    await expect(electronClient.rpc('mail.trash', { threadKey: 'studio@woozy.example/nadia' })).rejects.toMatchObject({
      code: RPC_ERROR_CODE.SAFETY_VIOLATION,
      errorType: 'SAFETY_VIOLATION',
    });
    for (const forbidden of ['TRASH', 'trash', 'SPAM', 'DRAFT', 'BIN', '\\Deleted', 'Deleted Items']) {
      await expect(
        electronClient.mail.labelsApply({
          threadKey: 'studio@woozy.example/nadia',
          addLabelIds: [forbidden],
        })
      ).rejects.toMatchObject({
        code: RPC_ERROR_CODE.SAFETY_VIOLATION,
        errorType: 'SAFETY_VIOLATION',
      });
      await expect(
        electronClient.mail.labelsApply({
          threadKey: 'studio@woozy.example/nadia',
          removeLabelIds: [forbidden],
        })
      ).rejects.toMatchObject({
        code: RPC_ERROR_CODE.SAFETY_VIOLATION,
        errorType: 'SAFETY_VIOLATION',
      });
    }
    await expect(
      electronClient.mail.labelsCreate({ accountId: 'studio@woozy.example', name: 'Trash' })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });
    await expect(
      electronClient.mail.labelsUpdate({
        accountId: 'studio@woozy.example',
        labelId: 'TRASH',
        name: 'Nope',
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });
    await expect(
      electronClient.mail.labelsThreads({ accountId: 'studio@woozy.example', labelId: 'SPAM' })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });
    expect(rpcSpy).toHaveBeenCalledTimes(0);

    // Legitimate 5 RPC calls dispatch exact BridgeServer.swift method names
    const listed = await electronClient.mail.labelsList('studio@woozy.example');
    expect(listed.labels).toHaveLength(1);
    expect(listed.unreadCounts?.['studio@woozy.example/Label_1']).toBe(1);

    const created = await electronClient.mail.labelsCreate({
      accountId: 'studio@woozy.example',
      name: 'Q4 Budget',
      colorHex: '#16a766',
    });
    expect(created.label.name).toBe('Q4 Budget');

    const updated = await electronClient.mail.labelsUpdate({
      accountId: 'studio@woozy.example',
      labelId: 'Label_2',
      name: 'FY26 Budget',
      colorHex: '#eaa041',
    });
    expect(updated.label.name).toBe('FY26 Budget');

    const applied = await electronClient.mail.labelsApply({
      threadKey: 'studio@woozy.example/nadia',
      addLabelIds: ['Label_2'],
      removeLabelIds: [],
    });
    expect(applied.labelIds).toEqual(['Label_2']);

    const threadsRes = await electronClient.mail.labelsThreads({
      accountId: 'studio@woozy.example',
      labelId: 'Label_2',
      limit: 25,
    });
    expect(threadsRes.labelKey).toBe('studio@woozy.example/Label_2');
    expect(rpcSpy.mock.calls.map((c) => c[0])).toEqual([
      'mail.labels.list',
      'mail.labels.create',
      'mail.labels.update',
      'mail.labels.apply',
      'mail.labels.threads',
    ]);
    electronClient.dispose();

    // 2. DemoBridgeAdapter full round-trip including labelCounts & labelUnreadCounts
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    const snap = await demoClient.mail.snapshot({ includeArchived: true });
    expect(snap.labels?.length).toBeGreaterThanOrEqual(6);
    expect(snap.labelCounts?.['studio@woozy.example/Label_clients']).toBe(2);
    expect(snap.labelUnreadCounts?.['studio@woozy.example/Label_clients']).toBe(2);

    // Mark Nadia read -> unread count for Clients drops from 2 to 1 while total stays 2
    await demoClient.mail.markRead('studio@woozy.example/nadia');
    const afterRead = await demoClient.mail.labelsList('studio@woozy.example');
    expect(afterRead.counts['studio@woozy.example/Label_clients']).toBe(2);
    expect(afterRead.unreadCounts?.['studio@woozy.example/Label_clients']).toBe(1);

    // Create + apply + query threads + update in demo mode
    const demoNew = await demoClient.mail.labelsCreate({
      accountId: 'studio@woozy.example',
      name: 'Priority VIP',
      colorHex: '#cc3a21',
    });
    const demoApplied = await demoClient.mail.labelsApply({
      threadKey: 'studio@woozy.example/fernhill',
      addLabelIds: [demoNew.label.id],
    });
    expect(demoApplied.labelIds).toContain(demoNew.label.id);

    const demoThreads = await demoClient.mail.labelsThreads({
      accountId: 'studio@woozy.example',
      labelId: demoNew.label.id,
    });
    expect(demoThreads.rows.map((r) => r.id)).toEqual(['studio@woozy.example/fernhill']);

    const demoUpdated = await demoClient.mail.labelsUpdate({
      accountId: 'studio@woozy.example',
      labelId: demoNew.label.id,
      name: 'VIP Clients',
      colorHex: '#653e9b',
    });
    expect(demoUpdated.label.name).toBe('VIP Clients');
    expect(demoUpdated.label.colorHex).toBe('#653e9b');

    // DemoBridgeAdapter directly also rejects TRASH/SPAM/DRAFT with -32022
    const directDemo = new DemoBridgeAdapter();
    await expect(
      directDemo.rpc('mail.labels.apply', {
        threadKey: 'studio@woozy.example/nadia',
        addLabelIds: ['TRASH'],
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });
    await expect(
      directDemo.rpc('mail.labels.apply', {
        threadKey: 'studio@woozy.example/nadia',
        addLabelIds: ['INBOX'],
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.INVALID_PARAMS });

    demoClient.dispose();
    directDemo.dispose();
  });

  it('enforces -32022 safety guard and dispatches mail.labels.setAiRule & mail.labels.dismissSuggestion across Electron preload and DemoBridgeAdapter', async () => {
    const rpcSpy = vi.fn(async (method: string, params: Record<string, unknown> = {}) => {
      if (method === 'system.hello') return MOCK_LIVE_HELLO;
      if (method === 'mail.labels.setAiRule') {
        return {
          label: {
            id: String(params.labelId),
            accountId: String(params.accountId),
            key: `${String(params.accountId)}/${String(params.labelId)}`,
            name: 'Design',
            colorHex: '#a479e2',
            kind: 'user',
            isLocalOnly: false,
            autoApply: Boolean(params.autoApply),
            aiRule: (params.aiRule as string | null) ?? null,
          },
        };
      }
      if (method === 'mail.labels.dismissSuggestion') {
        return { ok: true };
      }
      throw new Error(`Unexpected method ${method}`);
    });

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: rpcSpy as WoozyPreloadApi['rpc'],
    };

    const electronClient = new BridgeClient({ preferredMode: 'electron', preload });
    await electronClient.connect();
    rpcSpy.mockClear();

    // Hard safety -32022 guard BEFORE IPC dispatch
    for (const forbidden of ['TRASH', 'SPAM', 'DRAFT', 'BIN', '\\Deleted', 'Deleted Items']) {
      await expect(
        electronClient.mail.labelsSetAiRule({
          accountId: 'studio@woozy.example',
          labelId: forbidden,
          autoApply: true,
          aiRule: 'Never allowed',
        })
      ).rejects.toMatchObject({
        code: RPC_ERROR_CODE.SAFETY_VIOLATION,
        errorType: 'SAFETY_VIOLATION',
      });
      await expect(
        electronClient.mail.labelsDismissSuggestion({
          threadKey: 'studio@woozy.example/nadia',
          labelId: forbidden,
        })
      ).rejects.toMatchObject({
        code: RPC_ERROR_CODE.SAFETY_VIOLATION,
        errorType: 'SAFETY_VIOLATION',
      });
    }
    expect(rpcSpy).toHaveBeenCalledTimes(0);

    // Valid Electron preload calls
    const ruleRes = await electronClient.mail.labelsSetAiRule({
      accountId: 'studio@woozy.example',
      labelId: 'Label_design',
      autoApply: true,
      aiRule: 'Campaign mocks and visual proofs',
    });
    expect(ruleRes.label.autoApply).toBe(true);
    expect(ruleRes.label.aiRule).toBe('Campaign mocks and visual proofs');

    const dismissRes = await electronClient.mail.labelsDismissSuggestion({
      threadKey: 'studio@woozy.example/nadia',
      labelId: 'Label_design',
    });
    expect(dismissRes.ok).toBe(true);
    expect(rpcSpy.mock.calls.map((c) => c[0])).toEqual([
      'mail.labels.setAiRule',
      'mail.labels.dismissSuggestion',
    ]);
    electronClient.dispose();

    // DemoBridgeAdapter seeded autoApply + suggestedLabels + RPC round-trip
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    const snap = await demoClient.mail.snapshot();
    const receipts = snap.labels?.find((l) => l.id === 'Label_receipts');
    expect(receipts?.autoApply).toBe(true);
    expect(receipts?.aiRule).toBe('Invoices, receipts, or billing statements');

    const nadiaRow = snap.rows.find((r) => r.id === 'studio@woozy.example/nadia');
    expect(nadiaRow?.brief?.suggestedLabels).toEqual([
      { labelId: 'Label_design', confidence: 0.78, autoApplied: false },
    ]);

    const updatedRule = await demoClient.mail.labelsSetAiRule({
      accountId: 'studio@woozy.example',
      labelId: 'Label_design',
      autoApply: true,
      aiRule: '  Hero\nposts   and  swatches  ',
    });
    expect(updatedRule.label.autoApply).toBe(true);
    expect(updatedRule.label.aiRule).toBe('Hero posts and swatches');

    const listedAfter = await demoClient.mail.labelsList('studio@woozy.example');
    const designAfter = listedAfter.labels.find((l) => l.id === 'Label_design');
    expect(designAfter?.autoApply).toBe(true);
    expect(designAfter?.aiRule).toBe('Hero posts and swatches');

    await demoClient.mail.labelsDismissSuggestion({
      threadKey: 'studio@woozy.example/nadia',
      labelId: 'Label_design',
    });
    const snapAfterDismiss = await demoClient.mail.snapshot();
    const nadiaAfter = snapAfterDismiss.rows.find((r) => r.id === 'studio@woozy.example/nadia');
    expect(nadiaAfter?.brief?.suggestedLabels ?? []).toEqual([]);

    // Direct DemoBridgeAdapter rejects forbidden with -32022 and system labels with -32602
    const directDemo = new DemoBridgeAdapter();
    await expect(
      directDemo.rpc('mail.labels.setAiRule', {
        accountId: 'studio@woozy.example',
        labelId: 'TRASH',
        autoApply: true,
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });
    await expect(
      directDemo.rpc('mail.labels.setAiRule', {
        accountId: 'studio@woozy.example',
        labelId: 'INBOX',
        autoApply: true,
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.INVALID_PARAMS });
    await expect(
      directDemo.rpc('mail.labels.dismissSuggestion', {
        threadKey: 'studio@woozy.example/nadia',
        labelId: 'SPAM',
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.SAFETY_VIOLATION });
    await expect(
      directDemo.rpc('mail.labels.dismissSuggestion', {
        threadKey: 'studio@woozy.example/nadia',
        labelId: 'INBOX',
      })
    ).rejects.toMatchObject({ code: RPC_ERROR_CODE.INVALID_PARAMS });

    demoClient.dispose();
    directDemo.dispose();
  });
});
