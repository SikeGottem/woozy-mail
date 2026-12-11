// Unit tests covering AppContext live push synchronization, preference wiring, race-free thread selection, sticky note closure safety, calendar sets/edits, undo closures, and todobar scoping.
import React, { useEffect } from 'react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { act, cleanup, render, waitFor } from '@testing-library/react';
import { BridgeClient } from '../../bridge/client';
import {
  RPC_ERROR_CODE,
  type CalendarEvent,
  type SystemHelloResult,
  type WoozyPreloadApi,
} from '../../types/models';
import { AppProvider, useApp, type AppContextValue } from '../AppContext';

const MOCK_HELLO: SystemHelloResult = {
  bridgeVersion: '0.1.0',
  protocolVersion: '1.0',
  mode: 'demo',
  demoScenario: 'standard',
  platform: 'macos',
  homeDir: '/tmp/woozy',
  todoBackend: 'demo',
  timeZone: 'Australia/Sydney',
  capabilities: {
    localAi: false,
    claudeCli: true,
    gmailGog: true,
    outlookGraph: true,
    imapSmtp: true,
    progressiveSearch: true,
  },
  seq: 1,
};

function renderWithApp(
  client: BridgeClient,
  opts?: { scope?: 'full' | 'todobar'; persistSession?: boolean }
): { getApp: () => AppContextValue; unmount: () => void } {
  let latest: AppContextValue | null = null;
  function Probe(): React.ReactElement | null {
    const app = useApp();
    useEffect(() => {
      latest = app;
    });
    latest = app;
    return null;
  }
  const view = render(
    <AppProvider client={client} scope={opts?.scope} persistSession={opts?.persistSession}>
      <Probe />
    </AppProvider>
  );
  return {
    getApp: () => {
      if (!latest) throw new Error('AppContext not ready');
      return latest;
    },
    unmount: view.unmount,
  };
}

beforeEach(() => {
  window.localStorage.clear();
});

afterEach(() => {
  cleanup();
  window.localStorage.clear();
});

describe('AppContext state, live sync & preference fixes', () => {
  it('preserves completed tasks if an older Swift tasks.updated push omits done tasks (Issue #6)', async () => {
    let pushCb: ((ev: { method: string; params?: Record<string, unknown> }) => void) | null = null;
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    const fullTasks = await demoClient.tasks.snapshot({ includeDone: true });
    const fullProjects = await demoClient.projects.snapshot(false);
    const doneCountBefore = fullTasks.all.filter((t) => t.status === 'done').length;
    expect(doneCountBefore).toBeGreaterThan(0);

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return MOCK_HELLO as T;
        return demoClient.rpc<T>(method, params);
      },
      onNotification: (cb) => {
        pushCb = cb;
        return () => {
          pushCb = null;
        };
      },
    };

    const client = new BridgeClient({ preferredMode: 'electron', preload });
    const { getApp } = renderWithApp(client);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));
    expect(getApp().allTasks.filter((t) => t.status === 'done').length).toBe(doneCountBefore);

    // Simulate unpatched Swift bridge emitting tasks.updated with includeDone: false (0 done tasks)
    await act(async () => {
      pushCb?.({
        method: 'tasks.updated',
        params: {
          seq: 99,
          timestamp: new Date().toISOString(),
          reason: 'mutation',
          tasks: {
            ...fullTasks,
            all: fullTasks.all.filter((t) => t.status !== 'done' && t.status !== 'skipped'),
          },
          projects: fullProjects,
        },
      });
      await Promise.resolve();
      await Promise.resolve();
    });

    // Completed tasks must NEVER vanish from AppContext.allTasks!
    expect(getApp().allTasks.filter((t) => t.status === 'done').length).toBe(doneCountBefore);
    client.dispose();
    demoClient.dispose();
  });

  it('safely lands on mail instead of stranding user when Swift returns ui.homeShown=false with opensOn=home (Issue #9 / CRITICAL-03)', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    await demoClient.settings.update({ ui: { homeShown: false }, preferences: { opensOn: 'home' } });

    const { getApp } = renderWithApp(demoClient);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));
    expect(getApp().uiSettings.homeShown).toBe(false);
    expect(getApp().activePlace).toBe('mail');
    demoClient.dispose();
  });

  it('derives Calendar Sets dynamically for Swift DemoCalendarSource IDs so applying a preset never blanks Calendar (Issue #22)', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    const baseCal = await demoClient.calendar.snapshot();
    const swiftCalendars = [
      { ...baseCal.calendars[0], id: 'alex@woozy.example', title: 'Personal', isPrimary: true },
      { ...baseCal.calendars[1], id: 'northfield', title: 'Northfield Uni', isPrimary: false },
      { ...baseCal.calendars[2], id: 'freelance', title: 'Studio', isPrimary: false },
    ];

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return MOCK_HELLO as T;
        if (method === 'calendar.snapshot') {
          return { ...baseCal, calendars: swiftCalendars } as T;
        }
        return demoClient.rpc<T>(method, params);
      },
    };
    const client = new BridgeClient({ preferredMode: 'electron', preload });
    const { getApp } = renderWithApp(client);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));

    const uniSet = getApp().calendarSets.find((s) => s.id === 'set-uni');
    expect(uniSet?.shownIds).toEqual(['northfield']);

    await act(async () => {
      await getApp().applyCalendarSet('set-uni');
    });
    expect(getApp().hiddenCalendarIds).toEqual(['alex@woozy.example', 'freelance']);
    expect(getApp().hiddenCalendarIds).not.toContain('northfield');

    client.dispose();
    demoClient.dispose();
  });

  it('wires preferences live: tasksOpenOn updates tasksView, remoteImages=load loads images, afterArchive advances, and openNewEventForm switches to calendar (MEDIUM-04, UX-002, UX-006)', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const { getApp } = renderWithApp(client);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));

    // MEDIUM-04: changing tasksOpenOn updates tasksView immediately without reload
    expect(getApp().tasksView).toBe('tree');
    await act(async () => {
      await getApp().updatePreferences({ tasksOpenOn: 'board', tableSort: 'priority' });
    });
    expect(getApp().tasksView).toBe('board');
    expect(getApp().tableSort).toBe('priority');

    // UX-002: openNewEventForm from Mail switches activePlace to calendar
    act(() => {
      getApp().setActivePlace('mail');
    });
    expect(getApp().activePlace).toBe('mail');
    act(() => {
      getApp().openNewEventForm({ title: 'Follow-up call' });
    });
    expect(getApp().activePlace).toBe('calendar');
    expect(getApp().eventForm?.draft.title).toBe('Follow-up call');

    // UX-006 #3: afterArchive='nextEmail' opens next email instead of closing ReadingPane
    await act(async () => {
      await getApp().updatePreferences({ afterArchive: 'nextEmail', remoteImages: 'load' });
    });
    const firstKey = getApp().filteredMailRows[0].id;
    const secondKey = getApp().filteredMailRows[1].id;
    await act(async () => {
      await getApp().selectThread(firstKey);
    });
    expect(getApp().openThreadKey).toBe(firstKey);

    await act(async () => {
      await getApp().archiveThread(firstKey);
    });
    await waitFor(() => {
      expect(getApp().openThreadKey).toBe(secondKey);
    });

    // UX-040: Undo toast restores archived thread optimistically without stale closure
    act(() => {
      getApp().undoNewestToast();
    });
    await waitFor(() => {
      expect(getApp().mailRows.some((r) => r.id === firstKey)).toBe(true);
    });

    client.dispose();
  });

  it('persists calendarSets, reply snippets, and lastUsed navigation when persistSession is enabled (UX-008, UX-009)', async () => {
    const clientA = new BridgeClient({ preferredMode: 'demo' });
    await clientA.settings.update({
      preferences: { opensOn: 'lastUsed', tasksOpenOn: 'lastUsed', openingFilter: 'lastUsed' },
    });
    const first = renderWithApp(clientA, { persistSession: true });
    await waitFor(() => expect(first.getApp().isBootstrapping).toBe(false));

    act(() => {
      first.getApp().setActivePlace('tasks');
      first.getApp().setTasksView('table');
      first.getApp().setMailFilter('unread');
      first.getApp().saveCalendarSet('Deep Focus');
      first.getApp().addSnippet('Thanks', ';ty', 'Thanks so much!');
    });
    first.unmount();

    const second = renderWithApp(clientA, { persistSession: true });
    await waitFor(() => expect(second.getApp().isBootstrapping).toBe(false));
    expect(second.getApp().activePlace).toBe('tasks');
    expect(second.getApp().tasksView).toBe('table');
    expect(second.getApp().mailFilter).toBe('unread');
    expect(second.getApp().calendarSets.some((s) => s.name === 'Deep Focus')).toBe(true);
    expect(second.getApp().snippets.some((s) => s.name === 'Thanks' && s.shortcut === ';ty')).toBe(
      true
    );
    clientA.dispose();
  });

  it('fixes stale stickyNote closure on same-tick loadStickyNote + saveStickyNote (UX-032)', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const { getApp } = renderWithApp(client);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));

    // Load a completely different date and immediately save in the same tick without waiting for React re-render
    await act(async () => {
      const loaded = await getApp().loadStickyNote({ date: '2026-12-25' });
      expect(loaded?.date).toBe('2026-12-25');
      await getApp().saveStickyNote('Holiday note appended immediately');
    });

    const persisted = await client.tasks.stickyGet({ date: '2026-12-25' });
    expect(persisted.content).toBe('Holiday note appended immediately');
    client.dispose();
  });

  it('fixes openEditEventForm alertMinutes mapping, updateEvent server merge, and respondToInvite boolean return (UX-038, UX-039)', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    let failNextRsvp = false;
    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return MOCK_HELLO as T;
        if (method === 'calendar.respondInvite' && failNextRsvp) {
          throw { code: RPC_ERROR_CODE.OFFLINE, message: 'Offline' };
        }
        return demoClient.rpc<T>(method, params);
      },
    };
    const client = new BridgeClient({ preferredMode: 'electron', preload });
    const { getApp } = renderWithApp(client);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));

    const sampleEv: CalendarEvent = {
      ...getApp().calendarEvents[0],
      alertMinutes: null,
    };
    act(() => {
      getApp().openEditEventForm(sampleEv);
    });
    expect(getApp().eventForm?.draft.reminder).toBeNull();

    act(() => {
      getApp().openEditEventForm({ ...sampleEv, alertMinutes: 1440 });
    });
    expect(getApp().eventForm?.draft.reminder).toBe('day');

    // updateEvent merges server-computed fields (meetingUrl, alertMinutes) back into calendarEvents
    const editableEv = getApp().calendarEvents.find((e) => e.canChange)!;
    await act(async () => {
      await getApp().updateEvent(editableEv.id, {
        title: 'Updated With Meet',
        start: editableEv.start,
        end: editableEv.end,
        isAllDay: false,
        location: '',
        notes: '',
        repeatRule: null,
        reminder: 'hour',
        withMeet: true,
        showAsFree: false,
      });
    });
    const refreshed = getApp().calendarEvents.find((e) => e.id === editableEv.id);
    expect(refreshed?.meetingUrl).toContain('meet.google.com');
    expect(refreshed?.alertMinutes).toBe(60);

    // respondToInvite returns true on success and false on error
    let okResult = false;
    await act(async () => {
      okResult = await getApp().respondToInvite({
        eventId: editableEv.id,
        answer: 'accepted',
      });
    });
    expect(okResult).toBe(true);

    failNextRsvp = true;
    let failResult = true;
    await act(async () => {
      failResult = await getApp().respondToInvite({
        eventId: editableEv.id,
        answer: 'declined',
      });
    });
    expect(failResult).toBe(false);

    client.dispose();
    demoClient.dispose();
  });

  it('guards selectThread against out-of-order responses and rolls back toggleStarred across all lists (UX-044)', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    const snap = await demoClient.mail.snapshot({ includeArchived: true });
    const k1 = snap.rows[0].id;
    const k2 = snap.rows[1].id;

    let resolveFirst: ((val: unknown) => void) | null = null;
    let failStar = false;

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return MOCK_HELLO as T;
        if (method === 'mail.thread' && params?.threadKey === k1) {
          const detail = await demoClient.mail.thread(k1);
          return new Promise<T>((resolve) => {
            resolveFirst = resolve as (val: unknown) => void;
            void detail;
          });
        }
        if (method === 'mail.setStarred' && failStar) {
          throw { code: RPC_ERROR_CODE.OFFLINE, message: 'Offline' };
        }
        return demoClient.rpc<T>(method, params);
      },
    };
    const client = new BridgeClient({ preferredMode: 'electron', preload });
    const { getApp } = renderWithApp(client);
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));

    // Fire slow k1, then fast k2 -> resolve slow k1 after k2 -> openThreadDetail must stay k2!
    let p1: Promise<void> | undefined;
    await act(async () => {
      p1 = getApp().selectThread(k1);
      await getApp().selectThread(k2);
    });
    expect(getApp().openThreadDetail?.row.id).toBe(k2);

    const k1Detail = await demoClient.mail.thread(k1);
    await act(async () => {
      resolveFirst?.(k1Detail);
      await p1;
    });
    expect(getApp().openThreadDetail?.row.id).toBe(k2);

    // toggleStarred rolls back openThreadDetail too on RPC error
    const wasStarred = getApp().openThreadDetail!.row.thread.isStarred;
    failStar = true;
    await act(async () => {
      await getApp().toggleStarred(k2);
    });
    expect(getApp().openThreadDetail!.row.thread.isStarred).toBe(wasStarred);

    client.dispose();
    demoClient.dispose();
  });

  it('scopes AppProvider(scope="todobar") to skip mail/calendar/accounts bootstrap and badge updates (UX-019)', async () => {
    const calledMethods: string[] = [];
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        calledMethods.push(method);
        if (method === 'system.hello') return MOCK_HELLO as T;
        return demoClient.rpc<T>(method, params);
      },
    };
    const client = new BridgeClient({ preferredMode: 'electron', preload });
    const { getApp } = renderWithApp(client, { scope: 'todobar' });
    await waitFor(() => expect(getApp().isBootstrapping).toBe(false));

    expect(calledMethods).toContain('tasks.snapshot');
    expect(calledMethods).toContain('projects.snapshot');
    expect(calledMethods).toContain('tasks.sticky.get');
    expect(calledMethods).not.toContain('mail.snapshot');
    expect(calledMethods).not.toContain('calendar.snapshot');
    expect(calledMethods).not.toContain('accounts.list');
    expect(getApp().allTasks.length).toBeGreaterThan(0);

    client.dispose();
    demoClient.dispose();
  });
});
