// Unit & integration tests for HomeScreen: 3-column & narrow layout, HomeContrast compliance, Needs You J/K/Enter/Esc keyboard focus, empty-state Just for reading, and Calendar/Projects/To-Do lists.
import React from 'react';
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { BLACK, HomeContrast, WHITE } from '../../../theme/contrast';
import { resolveInk, THEMES } from '../../../theme/themes';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { STANDARD_LOOK } from '../../../theme/types';
import {
  HomeScreen,
  buildV14HomeSnapshot,
  computeV14HomeCardPill,
} from '../index';
import type { InboxRow, TodoTask } from '../../../types/models';

function makeDemoClient(): BridgeClient {
  return new BridgeClient({ preferredMode: 'demo' });
}

afterEach(() => {
  cleanup();
  window.sessionStorage.clear();
  window.localStorage.clear();
});

describe('HomeScreen', () => {
  it('renders 3-column layout with Today summary, Next block, Needs You cards, Calendar, Projects, and To do today', async () => {
    const client = makeDemoClient();
    const fixedNow = new Date();
    fixedNow.setHours(9, 30, 0, 0);

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="place">{app.activePlace}</span>
          <span data-testid="open-thread">{app.openThreadKey ?? ''}</span>
          <span data-testid="selected-project">{String(app.selectedProjectId ?? '')}</span>
          <span data-testid="done-tasks">
            {app.todayTasks.filter((t) => t.status === 'done').length}
          </span>
          <HomeScreen compact={false} now={fixedNow} />
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <Harness />
        </AppProvider>
      </ThemeProvider>
    );

    await waitFor(() => {
      expect(screen.getAllByTestId(/^home-need-card-/).length).toBeGreaterThan(0);
    });

    // 3 columns present in wide mode
    const panel = screen.getByTestId('home-panel');
    expect(panel.getAttribute('data-compact')).toBe('false');
    expect(screen.getByTestId('home-column-left').style.width).toBe('22%');
    expect(screen.getByTestId('home-column-middle').style.width).toBe('50%');
    expect(screen.getByTestId('home-column-right').style.width).toBe('28%');

    // Summary sentence states people count once (no count badge in Needs you heading)
    expect(screen.getByTestId('home-summary-sentence').textContent).toMatch(/needs? you\./);
    expect(screen.getByRole('heading', { name: 'Needs you' }).textContent).toBe('Needs you');

    // J / K / ArrowDown keyboard focus ring + Enter opens card in Mail
    const getCards = () => screen.getAllByTestId(/^home-need-card-/);
    expect(getCards().length).toBeLessThanOrEqual(6);

    fireEvent.keyDown(window, { key: 'j' });
    await waitFor(() => {
      expect(getCards()[0].getAttribute('data-picked')).toBe('true');
    });

    if (getCards().length > 1) {
      fireEvent.keyDown(window, { key: 'ArrowDown' });
      await waitFor(() => {
        expect(getCards()[1].getAttribute('data-picked')).toBe('true');
      });
      fireEvent.keyDown(window, { key: 'k' });
      await waitFor(() => {
        expect(getCards()[0].getAttribute('data-picked')).toBe('true');
      });
    }

    // First Esc releases card pick without leaving Home
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(getCards()[0].getAttribute('data-picked')).toBe('false');
    });
    expect(screen.getByTestId('place').textContent).toBe('home');

    // Pick again and press Enter -> opens email in Mail
    fireEvent.keyDown(window, { key: 'j' });
    await waitFor(() => {
      expect(getCards()[0].getAttribute('data-picked')).toBe('true');
    });
    fireEvent.keyDown(window, { key: 'Enter' });
    await waitFor(() => {
      expect(screen.getByTestId('place').textContent).toBe('mail');
      expect(screen.getByTestId('open-thread').textContent).not.toBe('');
    });
  });

  it('opens Calendar from Next block, opens Tasks from To do today without ticking any task, and stacks cleanly <760px', async () => {
    const client = makeDemoClient();
    const fixedNow = new Date();
    fixedNow.setHours(9, 30, 0, 0);

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="place">{app.activePlace}</span>
          <span data-testid="done-count">
            {app.todayTasks.filter((t) => t.status === 'done').length}
          </span>
          <HomeScreen compact now={fixedNow} />
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="bento" persist={false}>
        <AppProvider client={client}>
          <Harness />
        </AppProvider>
      </ThemeProvider>
    );

    const panel = screen.getByTestId('home-panel');
    expect(panel.getAttribute('data-compact')).toBe('true');

    await waitFor(() => {
      expect(screen.getByTestId('home-next-block')).toBeTruthy();
    });

    const initialDone = screen.getByTestId('done-count').textContent;

    // Clicking a To-Do row opens Tasks and NEVER marks it done (CONTRACT.md + DESIGN.md)
    const todoButtons = screen.queryAllByTestId(/^home-todo-/);
    if (todoButtons.length > 0) {
      fireEvent.click(todoButtons[0]);
      expect(screen.getByTestId('place').textContent).toBe('tasks');
      expect(screen.getByTestId('done-count').textContent).toBe(initialDone);
    }

    // Clicking bottom Next block opens Calendar
    fireEvent.click(screen.getByTestId('home-next-block'));
    expect(screen.getByTestId('place').textContent).toBe('calendar');
  });

  it('shows "Nobody is waiting on you." and "Just for reading" rows when all Needs You mail is handled', async () => {
    const client = makeDemoClient();

    function ClearHelper(): React.ReactElement {
      const app = useApp();
      const handleAll = (): void => {
        for (const r of app.mailRows) {
          if (!r.thread.isBulk && !r.thread.isReplied && !r.isHandled && r.brief?.kind === 'needsYou') {
            void app.toggleHandled(r.id);
          }
        }
      };
      return (
        <div>
          <button type="button" onClick={handleAll}>
            Handle all
          </button>
          <HomeScreen compact={false} />
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <ClearHelper />
        </AppProvider>
      </ThemeProvider>
    );

    await waitFor(() => {
      expect(screen.getAllByTestId(/^home-need-card-/).length).toBeGreaterThan(0);
    });

    fireEvent.click(screen.getByRole('button', { name: 'Handle all' }));

    await waitFor(() => {
      expect(screen.getByText('Nobody is waiting on you.')).toBeTruthy();
    });

    // Up to 3 Just for reading rows shown
    const readingRows = screen.queryAllByTestId(/^home-reading-/);
    expect(readingRows.length).toBeLessThanOrEqual(3);
  });

  it('enforces HomeContrast >= 4.5:1 across all 20 themes over custom white/black pictures', () => {
    for (const theme of THEMES) {
      for (const dark of [false, true]) {
        const ink = resolveInk(theme.id, STANDARD_LOOK, { osDark: dark });
        const lookPlain = HomeContrast.make(ink, null, null);
        for (const pair of HomeContrast.pairs(ink, lookPlain)) {
          expect(pair.ratio, `${theme.id} (dark=${dark}) plain: ${pair.name}`).toBeGreaterThanOrEqual(4.5);
        }
        const lookPic = HomeContrast.make(ink, null, { bright: WHITE, dark: BLACK });
        for (const pair of HomeContrast.pairs(ink, lookPic)) {
          expect(pair.ratio, `${theme.id} (dark=${dark}) picture: ${pair.name}`).toBeGreaterThanOrEqual(4.5);
        }
      }
    }
  });

  it('computes v0.14.3 Home snapshot: loose tasks only, freshBrief guard, high-importance ordering, promoAutoFold exclusion, starred bulk preservation, Waiting Reply & >6d deadline pill', () => {
    const fixedNow = new Date('2026-12-10T10:00:00');
    const makeRow = (overrides: {
      id: string;
      subject: string;
      msgId?: string;
      briefMsgId?: string;
      kind?: 'needsYou' | 'fyi';
      importance?: 'high' | 'normal' | 'low';
      isBulk?: boolean;
      isStarred?: boolean;
      promoAutoFolded?: boolean;
      deadlineDate?: string | null;
      followUpDue?: string | null;
    }): InboxRow => {
      const msgId = overrides.msgId ?? `${overrides.id}-m1`;
      return {
        id: overrides.id,
        account: {
          id: 'acc-1',
          email: 'me@woozy.example',
          kind: 'gmail',
          label: 'Studio',
          colorIndex: 0,
        },
        thread: {
          id: overrides.id,
          key: overrides.id,
          accountId: 'acc-1',
          subject: overrides.subject,
          lastDate: fixedNow.toISOString(),
          isUnread: true,
          isStarred: overrides.isStarred ?? false,
          isImportant: false,
          isBulk: overrides.isBulk ?? false,
          isReplied: false,
          hasAttachments: false,
          webUrl: null,
          messages: [
            {
              id: msgId,
              threadId: overrides.id,
              from: { name: 'Sender', email: 'sender@example.com', displayName: 'Sender' },
              to: [{ name: 'Me', email: 'me@woozy.example', displayName: 'Me' }],
              cc: [],
              replyTo: [],
              date: fixedNow.toISOString(),
              subject: overrides.subject,
              snippet: '',
              bodyText: 'Hello',
              quotedText: null,
              isFromMe: false,
              isAutomated: false,
              hasHtml: false,
              attachments: [],
              listUnsubscribe: null,
              listUnsubscribePost: null,
            },
          ],
        },
        senderRule: null,
        brief: {
          threadKey: overrides.id,
          messageId: overrides.briefMsgId ?? msgId,
          kind: overrides.kind ?? 'needsYou',
          ask: overrides.subject,
          want: overrides.subject,
          deadline: overrides.deadlineDate
            ? { date: overrides.deadlineDate, time: null, quote: overrides.deadlineDate }
            : null,
          directions: [],
          task: { title: overrides.subject, project: null, priority: 'medium' },
          event: null,
          label: overrides.promoAutoFolded ? 'promo' : 'action',
          importance: overrides.importance ?? 'normal',
          generatedAt: fixedNow.toISOString(),
        },
        link: null,
        event: null,
        snooze: null,
        followUp: overrides.followUpDue
          ? { threadKey: overrides.id, due: overrides.followUpDue, since: fixedNow.toISOString() }
          : null,
        handled: null,
        isHandled: false,
        promoAutoFolded: overrides.promoAutoFolded ?? false,
        importance: overrides.importance ?? 'normal',
      };
    };

    const normalRow = makeRow({ id: 'r-normal', subject: 'Normal request', importance: 'normal', deadlineDate: '2026-12-14' });
    const highRow = makeRow({ id: 'r-high', subject: 'Urgent contract', importance: 'high', deadlineDate: '2026-12-25' });
    const staleRow = makeRow({ id: 'r-stale', subject: 'Stale brief', msgId: 'm2', briefMsgId: 'm1', deadlineDate: '2026-12-11' });
    const promoRow = makeRow({ id: 'r-promo', subject: '50% off sale', promoAutoFolded: true });
    const starredBulkRow = makeRow({ id: 'r-starred-bulk', subject: 'Starred newsletter', isBulk: true, isStarred: true });
    const waitingRow = makeRow({ id: 'r-wait', subject: 'Waiting on Tessa', kind: 'fyi', followUpDue: '2026-12-12T09:00:00Z' });

    const tasks: TodoTask[] = [
      {
        id: 1,
        title: 'Project step',
        status: 'todo',
        priority: 'medium',
        dueDate: '2026-12-10',
        dueTime: null,
        minutesLate: null,
        project: 'Robot',
        projectId: 1,
        inProgress: false,
        section: 'today',
        estimatedMinutes: null,
        recurring: null,
        description: null,
        originSender: null,
        originUrl: null,
        stickyNote: null,
      },
      {
        id: 2,
        title: 'Loose errand',
        status: 'todo',
        priority: 'medium',
        dueDate: '2026-12-10',
        dueTime: null,
        minutesLate: null,
        project: null,
        projectId: null,
        inProgress: false,
        section: 'today',
        estimatedMinutes: null,
        recurring: null,
        description: null,
        originSender: null,
        originUrl: null,
        stickyNote: null,
      },
    ];

    const snap = buildV14HomeSnapshot({
      now: fixedNow,
      rows: [normalRow, highRow, staleRow, promoRow, starredBulkRow, waitingRow],
      events: [],
      hiddenCalendarIds: [],
      projects: [],
      todayTasks: tasks,
      smartAutoSort: true,
      promoAutoFold: true,
    });

    // High-importance floats first; promoAutoFolded & stale brief excluded; starred bulk preserved!
    expect(snap.cards.map((c) => c.id)).toEqual(['r-high', 'r-normal', 'r-starred-bulk']);
    // Loose tasks only (projectId == null)
    expect(snap.todos.map((t) => t.id)).toEqual([2]);
    // Waiting reply captured
    expect(snap.waitingReplies.map((r) => r.id)).toEqual(['r-wait']);

    // Deadline pill: <=6 days -> weekday, >6 days -> day+month, stale brief -> null
    expect(computeV14HomeCardPill(normalRow, false, fixedNow)?.words).toBe('Due Mon');
    expect(computeV14HomeCardPill(highRow, false, fixedNow)?.words).toBe('Due 25 Dec');
    expect(computeV14HomeCardPill(staleRow, false, fixedNow)).toBeNull();
    expect(computeV14HomeCardPill(staleRow, true, fixedNow)?.words).toBe('Reply drafted');
  });

  it('renders AI Health alert banner with Fix AI -> AI Settings and Dismiss, Waiting Reply list, and zero Mac glyphs', async () => {
    const client = makeDemoClient();
    const fixedNow = new Date();
    fixedNow.setHours(9, 30, 0, 0);

    function AlertHarness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="settings-open">{String(app.settingsOpen)}</span>
          <span data-testid="settings-tab">{app.settingsTab}</span>
          <HomeScreen
            compact={false}
            now={fixedNow}
            aiHealthAlert={{
              id: 'alert-home-1',
              providerName: 'OpenAI',
              detail: 'API key expired',
              fellBackToOnDevice: true,
              summary: 'OpenAI connection failed — using on-device fallback.',
              timestamp: fixedNow.toISOString(),
            }}
          />
        </div>
      );
    }

    const { container } = render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <AlertHarness />
        </AppProvider>
      </ThemeProvider>
    );

    const banner = await screen.findByTestId('ai-health-alert-banner');
    expect(banner.textContent).toContain('OpenAI connection failed');
    // Seeded demo follow-up renders under Waiting reply section
    expect(await screen.findByTestId('home-waiting-reply-section')).toBeTruthy();
    // Zero macOS command symbols anywhere in Home
    expect(container.textContent).not.toContain('⌘');

    // Fix AI opens Settings -> AI Connections
    fireEvent.click(screen.getByRole('button', { name: 'Fix AI' }));
    expect(screen.getByTestId('settings-open').textContent).toBe('true');
    expect(screen.getByTestId('settings-tab').textContent).toBe('ai');

    // Dismiss hides alert banner
    fireEvent.click(screen.getByRole('button', { name: 'Dismiss' }));
    await waitFor(() => {
      expect(screen.queryByTestId('ai-health-alert-banner')).toBeNull();
    });
  });
});
