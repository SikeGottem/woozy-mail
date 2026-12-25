// Comprehensive Vitest + React Testing Library test suite for ReplyPane, ComposeModal, SendLaterPopover, ScheduledListView, WaitingReplyCard, and composeHelpers.
import React, { useEffect } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
  within,
} from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state';
import { ThemeProvider } from '../../../theme';
import type { ScheduledSend } from '../../../types/models';
import {
  buildForwardPrefill,
  ComposeModal,
  computeSendLaterPresets,
  detectSlashSnippetQuery,
  expandShortcutInText,
  formatFileSize,
  parseRecipients,
  ReplyPane,
  ScheduledListView,
  SendLaterPopover,
  WaitingReplyCard,
} from '../index';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  delete window.woozy;
});

function renderWithApp(
  ui: React.ReactElement,
  client: BridgeClient = new BridgeClient({ preferredMode: 'demo' })
) {
  return {
    client,
    ...render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>{ui}</AppProvider>
      </ThemeProvider>
    ),
  };
}

// MARK: - 1. Pure Helpers

describe('composeHelpers', () => {
  it('computes 4 future Send Later presets including Later today, Tomorrow morning, Tomorrow afternoon, Monday morning', () => {
    // Thursday, Dec 10, 2026 at 10:15 AM local
    const thursday = new Date(2026, 11, 10, 10, 15, 0, 0);
    const presets = computeSendLaterPresets(thursday, { morningHour: 8, laterHours: 3 });

    expect(presets.map((p) => p.label)).toEqual([
      'Later today',
      'Tomorrow morning',
      'Tomorrow afternoon',
      'Monday morning',
    ]);
    for (const p of presets) {
      expect(p.date.getTime()).toBeGreaterThan(thursday.getTime());
    }
    expect(presets[0].date.getHours()).toBe(13);
    expect(presets[1].date.getDate()).toBe(11);
    expect(presets[2].date.getHours()).toBe(13);
    expect(presets[3].date.getDay()).toBe(1); // Monday
    expect(presets[3].date.getDate()).toBe(14);
  });

  it('advances Monday morning by a week when tomorrow is already Monday', () => {
    // Sunday, Dec 13, 2026 at 10:00 AM -> Tomorrow is Mon Dec 14, so Monday preset is Mon Dec 21
    const sunday = new Date(2026, 11, 13, 10, 0, 0, 0);
    const presets = computeSendLaterPresets(sunday, { morningHour: 8, laterHours: 3 });
    const tomorrow = presets.find((p) => p.id === 'tomorrowMorning')!;
    const monday = presets.find((p) => p.id === 'mondayMorning')!;
    expect(tomorrow.date.getDate()).toBe(14);
    expect(monday.date.getDate()).toBe(21);
  });

  it('parses valid and invalid recipients, formats file sizes, and detects slash/shortcut triggers', () => {
    const parsed = parseRecipients('Nadia <nadia@studio.com>, bad-email, priya@example.org');
    expect(parsed.valid).toEqual(['nadia@studio.com', 'priya@example.org']);
    expect(parsed.invalid).toEqual(['bad-email']);

    expect(formatFileSize(16 * 1024 * 1024)).toBe('16.0 MB');
    expect(formatFileSize(512 * 1024)).toBe('512 KB');

    expect(detectSlashSnippetQuery('Hello /ok', 9)).toEqual({ start: 6, end: 9, query: 'ok' });
    expect(detectSlashSnippetQuery('Visit https://example.com', 25)).toBeNull();

    const expanded = expandShortcutInText('Hi there ;ok ', [
      { id: '1', name: 'Confirm', shortcut: ';ok', body: 'Sounds great!' },
    ]);
    expect(expanded?.expanded).toBe('Hi there Sounds great! ');
  });
});

// MARK: - 2. SendLaterPopover

describe('SendLaterPopover', () => {
  it('renders 290px FloatingCard with smart presets, custom date/time inputs, timezone label, and CONTRACT honesty note', async () => {
    const onSchedule = vi.fn();
    const onClose = vi.fn();
    const now = new Date(2026, 11, 10, 10, 0, 0, 0);

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <SendLaterPopover
          onSchedule={onSchedule}
          onClose={onClose}
          now={now}
          timeZone="Australia/Sydney"
        />
      </ThemeProvider>
    );

    const dialog = screen.getByRole('dialog', { name: 'Send later' });
    expect(dialog.style.width).toBe('290px');
    expect(screen.getByRole('menuitem', { name: /Later today/i })).toBeTruthy();
    expect(screen.getByRole('menuitem', { name: /Tomorrow morning/i })).toBeTruthy();
    expect(screen.getByRole('menuitem', { name: /Tomorrow afternoon/i })).toBeTruthy();
    expect(screen.getByRole('menuitem', { name: /Monday morning/i })).toBeTruthy();
    expect(screen.getByTestId('send-later-timezone').textContent).toContain('Australia/Sydney');
    expect(
      screen.getByText('Stays in Scheduled until it goes. Edit or cancel any time.')
    ).toBeTruthy();

    // Clicking a preset schedules immediately (no Undo hold)
    fireEvent.click(screen.getByRole('menuitem', { name: /Tomorrow morning/i }));
    await waitFor(() => expect(onSchedule).toHaveBeenCalledTimes(1));
    const scheduledIso = onSchedule.mock.calls[0][0] as string;
    expect(Date.parse(scheduledIso)).toBeGreaterThan(now.getTime());
  });

  it('rejects past custom timestamps and guards missing attachments inside Send Later', async () => {
    const onSchedule = vi.fn();
    const onAttach = vi.fn();
    const now = new Date(2026, 11, 10, 14, 0, 0, 0);

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <SendLaterPopover
          onSchedule={onSchedule}
          onClose={() => {}}
          now={now}
          bodyText="Please find the attached invoice."
          attachmentCount={0}
          onAttachFiles={onAttach}
        />
      </ThemeProvider>
    );

    // Pick a past date/time -> shows error, does not call onSchedule
    fireEvent.change(screen.getByLabelText('Send later date'), { target: { value: '2026-12-09' } });
    fireEvent.change(screen.getByLabelText('Send later time'), { target: { value: '09:00' } });
    fireEvent.click(screen.getByRole('button', { name: 'Schedule' }));
    expect(screen.getByText('That time has passed. Pick a later one.')).toBeTruthy();
    expect(onSchedule).not.toHaveBeenCalled();

    // Pick a future preset while body mentions "attached" with 0 files -> shows missing-attachment guard
    fireEvent.click(screen.getByRole('menuitem', { name: /Tomorrow afternoon/i }));
    expect(screen.getByText(/You mention an attachment, but no files are attached/i)).toBeTruthy();
    expect(onSchedule).not.toHaveBeenCalled();

    // Explicit "Schedule anyway" proceeds with skipAttachmentCheck: true
    fireEvent.click(screen.getByRole('button', { name: 'Schedule anyway' }));
    await waitFor(() =>
      expect(onSchedule).toHaveBeenCalledWith(expect.any(String), { skipAttachmentCheck: true })
    );
  });
});

// MARK: - 3. ReplyPane

describe('ReplyPane', () => {
  function ReplyHarness({
    mutateDraft,
  }: {
    mutateDraft?: (app: ReturnType<typeof useApp>) => void;
  }): React.ReactElement {
    const app = useApp();
    useEffect(() => {
      if (!app.isBootstrapping && app.mailRows.length > 0 && !app.replyDraft) {
        const target =
          app.mailRows.find(
            (r) => !app.parkedDrafts[r.id] && (r.brief?.directions.length ?? 0) > 0
          ) ??
          app.mailRows.find((r) => (r.brief?.directions.length ?? 0) > 0) ??
          app.mailRows[0];
        void app.selectThread(target.id);
        app.startReply(target.id);
      }
    }, [app.isBootstrapping, app.mailRows.length]); // eslint-disable-line react-hooks/exhaustive-deps

    return (
      <div>
        <button type="button" onClick={() => mutateDraft?.(app)}>
          Trigger test state
        </button>
        <div data-testid="toast-count">{app.visibleToasts.length}</div>
        <div data-testid="toast-texts">
          {app.visibleToasts.map((t) => `${t.text}|${t.action ?? ''}`).join(';;')}
        </div>
        <div data-testid="scheduled-count">{app.scheduledSends.length}</div>
        <ReplyPane />
      </div>
    );
  }

  it('never drafts automatically, has no duplicate close button, drafts only when asked, supports Quick Adjust keeping text visible, Voice Profile sign-off, and / snippets', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const rpcSpy = vi.spyOn(client, 'rpc');

    renderWithApp(<ReplyHarness />, client);

    const pane = await screen.findByTestId('reply-pane');

    // Single close button rule: NO close button inside ReplyPane
    expect(within(pane).queryByRole('button', { name: /close/i })).toBeNull();

    // Hard CONTRACT.md rule: never calls mail.draftReply on open!
    const autoDraftCalls = rpcSpy.mock.calls.filter(([method]) => method === 'mail.draftReply');
    expect(autoDraftCalls).toHaveLength(0);

    // Editor starts empty
    const editor = screen.getByLabelText('Your reply') as HTMLTextAreaElement;
    expect(editor.value).toBe('');

    // Who it goes to, and that nothing leaves by itself, is said under the actions
    expect(pane.textContent).toContain('Nothing goes out until you press Send.');

    // The quieter tools wait behind one word
    expect(screen.queryByTestId('signoff-preview-text')).toBeNull();
    fireEvent.click(within(pane).getByRole('button', { name: 'Writing options' }));

    // Voice profile sign-off preview is shown (account signature + Casual + Formal) and inserts on click
    expect(screen.getByTestId('signoff-preview-text').textContent?.length).toBeGreaterThan(0);
    fireEvent.click(screen.getByRole('button', { name: 'Casual' }));
    expect(screen.getByTestId('signoff-preview-text').textContent).toContain('Cheers');
    fireEvent.click(screen.getByRole('button', { name: 'Formal' }));
    expect(screen.getByTestId('signoff-preview-text').textContent).toContain('Kind Regards');

    // Saying what to write, then asking for it, drafts a reply
    fireEvent.change(screen.getByLabelText('Say what the reply should say'), { target: { value: 'Yes, tomorrow works' } });
    expect(rpcSpy.mock.calls.filter(([method]) => method === 'mail.draftReply')).toHaveLength(0);
    fireEvent.click(screen.getByRole('button', { name: 'Draft it' }));

    await waitFor(() => expect(editor.value.length).toBeGreaterThan(10));
    const draftedValue = editor.value;

    // Quick Adjust bar appears and keeps current text visible while adjusting
    expect(screen.getByRole('button', { name: 'Shorter' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'More formal' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Friendlier' })).toBeTruthy();

    fireEvent.click(screen.getByRole('button', { name: 'More formal' }));
    // Immediately while adjusting, editor still has the text visible!
    expect(editor.value.length).toBeGreaterThan(0);
    await waitFor(() => expect(editor.value).not.toBe(draftedValue));

    // Freeform custom adjustment via LineField + "Change it"
    const changeField = screen.getByLabelText('Say what to change');
    fireEvent.change(changeField, { target: { value: 'Add I will call at 3pm' } });
    fireEvent.click(screen.getByRole('button', { name: 'Change it' }));
    await waitFor(() => expect(editor.value).toContain('Add I will call at 3pm'));

    // Slash (`/`) snippets picker works
    fireEvent.change(editor, { target: { value: 'Hi! /ok' } });
    const slashList = screen.getByRole('listbox', { name: 'Slash snippets picker' });
    fireEvent.click(within(slashList).getByRole('option', { name: /Confirm time/i }));
    expect(editor.value).toContain('That time works great on my end');
  });

  it('enforces Missing Attachment Guardrail, >15 MB amber file warning, Electron native file picker, and Undo Send countdown toast', async () => {
    const pickMock = vi.fn().mockResolvedValue([
      { path: 'C:\\Users\\Alex\\deck.pdf', name: 'deck.pdf', size: 17 * 1024 * 1024 },
    ]);
    window.woozy = {
      rpc: vi.fn(),
      platform: {
        pickAttachments: pickMock,
      } as unknown as NonNullable<Window['woozy']>['platform'],
    };

    renderWithApp(<ReplyHarness />);
    const editor = (await screen.findByLabelText('Your reply')) as HTMLTextAreaElement;

    // Type body mentioning "attached" with 0 files -> clicking Send shows inline Missing Attachment InfoCard!
    fireEvent.change(editor, { target: { value: 'Please review the attached deck.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));

    expect(
      await screen.findByText(/You mention an attachment, but no files are attached/i)
    ).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Attach file' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Send anyway' })).toBeTruthy();

    // Clicking "Attach file" invokes Electron native file picker and shows >15 MB amber warning!
    fireEvent.click(screen.getByRole('button', { name: 'Attach file' }));
    await waitFor(() => expect(pickMock).toHaveBeenCalledTimes(1));
    expect(await screen.findByRole('button', { name: 'Remove deck.pdf' })).toBeTruthy();
    expect(screen.getByText(/Large attachment warning \(over 15 MB\)/i)).toBeTruthy();

    // Missing attachment guardrail clears automatically once file is attached
    expect(screen.queryByText(/You mention an attachment, but no files are attached/i)).toBeNull();

    // Now clicking Send starts the Undo Send countdown toast!
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() =>
      expect(screen.getByTestId('toast-texts').textContent).toContain('Sending reply')
    );
    expect(screen.getByTestId('toast-texts').textContent).toContain('|Undo');
  });

  it('enforces Newer-Message Guardrail and Uncertain-Send (maySent) Guardrail', async () => {
    renderWithApp(
      <ReplyHarness
        mutateDraft={(app) => {
          app.updateReplyDraft({
            text: 'Sounds good!',
            answering: 'older-message-id-that-differs',
          });
        }}
      />
    );

    await screen.findByTestId('reply-pane');
    fireEvent.click(screen.getByRole('button', { name: 'Trigger test state' }));

    // Newer-message guardrail banner appears and disables primary Send
    expect(await screen.findByText(/A newer message from .* arrived while you were writing/i)).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Send' }) as HTMLButtonElement).disabled).toBe(true);

    // Clicking "I've read it" clears the newer-message banner and re-enables Send
    fireEvent.click(screen.getByRole('button', { name: "I've read it" }));
    expect(screen.queryByText(/arrived while you were writing/i)).toBeNull();
    expect((screen.getByRole('button', { name: 'Send' }) as HTMLButtonElement).disabled).toBe(false);
  });

  it('blocks primary Send when maySent is true and requires explicit Send anyway', async () => {
    renderWithApp(
      <ReplyHarness
        mutateDraft={(app) => {
          app.updateReplyDraft({
            text: 'Following up on this.',
            maySent: true,
          });
        }}
      />
    );

    await screen.findByTestId('reply-pane');
    fireEvent.click(screen.getByRole('button', { name: 'Trigger test state' }));

    expect(
      await screen.findByText(/This reply may already have been sent/i)
    ).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Send' }) as HTMLButtonElement).disabled).toBe(true);

    // Explicit "Send anyway" starts send flow
    fireEvent.click(screen.getByRole('button', { name: 'Send anyway' }));
    await waitFor(() =>
      expect(screen.getByTestId('toast-texts').textContent).toContain('Sending reply')
    );
  });

  it('opens SendLaterPopover on Ctrl+Shift+Enter and schedules reply directly (skipping Undo Send)', async () => {
    renderWithApp(<ReplyHarness />);
    const editor = await screen.findByLabelText('Your reply');
    fireEvent.change(editor, { target: { value: 'Happy to meet Monday morning.' } });

    fireEvent.keyDown(editor, { key: 'Enter', ctrlKey: true, shiftKey: true });
    expect(await screen.findByRole('dialog', { name: 'Send later' })).toBeTruthy();

    fireEvent.click(screen.getByRole('menuitem', { name: /Tomorrow morning/i }));
    await waitFor(() => expect(screen.getByTestId('scheduled-count').textContent).toBe('1'));
  });
});

// MARK: - 4. ComposeModal (New Email & Forward Mode)

describe('ComposeModal', () => {
  function ComposeHarness({ forward = false }: { forward?: boolean }): React.ReactElement {
    const app = useApp();
    return (
      <div>
        <button
          type="button"
          onClick={() => {
            if (forward && app.mailRows[0]) {
              app.openCompose(buildForwardPrefill(app.mailRows[0]));
            } else {
              app.openCompose();
            }
          }}
        >
          Open composer
        </button>
        <div data-testid="compose-open">{String(app.composeOpen)}</div>
        <div data-testid="toast-texts">
          {app.visibleToasts.map((t) => `${t.text}|${t.action ?? ''}`).join(';;')}
        </div>
        <ComposeModal />
      </div>
    );
  }

  it('supports From MenuWord, expandable Cc/Bcc, Subject, web file picker fallback, Missing Attachment guardrail, and Close keeping the draft', async () => {
    renderWithApp(<ComposeHarness />);

    await waitFor(() => expect(screen.getByRole('button', { name: 'Open composer' })).toBeTruthy());
    // Wait a tick for demo accounts to load
    await act(async () => {
      await new Promise((r) => setTimeout(r, 20));
    });
    fireEvent.click(screen.getByRole('button', { name: 'Open composer' }));

    const dialog = await screen.findByRole('region', { name: 'New email' });
    expect(within(dialog).getByRole('button', { name: 'From' })).toBeTruthy();

    // Expand Cc and Bcc
    fireEvent.click(within(dialog).getByRole('button', { name: 'Cc' }));
    fireEvent.click(within(dialog).getByRole('button', { name: 'Bcc' }));
    expect(within(dialog).getByLabelText('Cc')).toBeTruthy();
    expect(within(dialog).getByLabelText('Bcc')).toBeTruthy();

    // Fill To, Subject, Body mentioning "enclosed" -> triggers Missing Attachment Guardrail
    fireEvent.change(within(dialog).getByLabelText('To'), {
      target: { value: 'sam@northfield.io' },
    });
    fireEvent.change(within(dialog).getByLabelText('Subject'), {
      target: { value: 'Q4 Summary' },
    });
    fireEvent.change(within(dialog).getByLabelText('Email body'), {
      target: { value: 'Hi Sam, please see the enclosed Q4 report.' },
    });

    fireEvent.click(within(dialog).getByRole('button', { name: 'Send' }));
    expect(
      await within(dialog).findByText(/You mention an attachment, but no files are attached/i)
    ).toBeTruthy();

    // Attach via web <input type="file"> fallback
    const fileInput = within(dialog).getByTestId('compose-file-input') as HTMLInputElement;
    const mockFile = new File(['hello'], 'q4-summary.pdf', { type: 'application/pdf' });
    fireEvent.change(fileInput, { target: { files: [mockFile] } });
    expect(await within(dialog).findByRole('button', { name: 'Remove q4-summary.pdf' })).toBeTruthy();

    // Close keeps what was written: opening a new email again brings it back
    fireEvent.click(within(dialog).getByRole('button', { name: 'Close' }));
    await waitFor(() => expect(screen.getByTestId('compose-open').textContent).toBe('false'));
    expect(screen.queryByRole('region', { name: 'New email' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Open composer' }));
    const again = await screen.findByRole('region', { name: 'New email' });
    expect((within(again).getByLabelText('Subject') as HTMLInputElement).value).toBe('Q4 Summary');
  });

  it('detects Forward mode and renders Forward title with Fwd: subject', async () => {
    renderWithApp(<ComposeHarness forward />);
    await act(async () => {
      await new Promise((r) => setTimeout(r, 20));
    });
    fireEvent.click(screen.getByRole('button', { name: 'Open composer' }));

    const dialog = await screen.findByRole('region', { name: 'Forward email' });
    expect(within(dialog).getByRole('heading', { name: 'Forward' })).toBeTruthy();
    const subjectInput = within(dialog).getByLabelText('Subject') as HTMLInputElement;
    expect(subjectInput.value.startsWith('Fwd:')).toBe(true);
  });
});

// MARK: - 5. ScheduledListView

describe('ScheduledListView', () => {
  const now = new Date(2026, 11, 10, 10, 0, 0, 0);

  function makeScheduledItem(overrides: Partial<ScheduledSend> = {}): ScheduledSend {
    return {
      id: 'sched-1',
      sendAt: new Date(2026, 11, 11, 8, 0, 0, 0).toISOString(),
      setAt: now.toISOString(),
      accountId: 'alex@studio.co',
      threadKey: null,
      replyAll: true,
      answering: null,
      to: ['nadia@client.com'],
      cc: [],
      bcc: [],
      subject: 'Kickoff agenda',
      body: 'Hi Nadia, sharing the kickoff agenda ahead of tomorrow morning.',
      files: [],
      name: 'Nadia Patel',
      state: 'waiting',
      reason: null,
      maySent: false,
      newer: false,
      ...overrides,
    };
  }

  it('displays Scheduled, Waiting — account offline, and Sending... statuses cleanly', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });

    function OfflineScheduledHarness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <button
            type="button"
            onClick={() => {
              // Trigger a bridge status change simulating offline mode for one account
              // eslint-disable-next-line @typescript-eslint/no-explicit-any
              (client as any).dispatchNotification({
                method: 'status.changed',
                params: {
                  seq: 99,
                  timestamp: now.toISOString(),
                  status: {
                    ...app.status,
                    accountErrors: { 'offline@work.co': 'Authentication expired' },
                  },
                },
              });
            }}
          >
            Mark offline
          </button>
          <ScheduledListView
            now={now}
            items={[
              makeScheduledItem({ id: 'sched-ok', name: 'Nadia Patel', state: 'waiting' }),
              makeScheduledItem({
                id: 'sched-off',
                accountId: 'offline@work.co',
                name: 'Marcus Lee',
                subject: 'Budget approval',
                state: 'waiting',
              }),
              makeScheduledItem({
                id: 'sched-go',
                name: 'Priya Nair',
                subject: 'Design handoff',
                state: 'sending',
              }),
            ]}
          />
        </div>
      );
    }

    renderWithApp(<OfflineScheduledHarness />, client);
    await act(async () => {
      await new Promise((r) => setTimeout(r, 20));
    });
    fireEvent.click(screen.getByRole('button', { name: 'Mark offline' }));

    expect(screen.getByTestId('scheduled-status-sched-ok').textContent).toBe('Scheduled');
    expect(screen.getByTestId('scheduled-status-sched-off').textContent).toBe(
      'Waiting — account offline'
    );
    expect(screen.getByTestId('scheduled-status-sched-go').textContent).toBe('Sending...');

    // Item in Sending... state exposes NO Edit / Send now / Cancel buttons (prevents double send)
    const sendingCard = screen.getByTestId('scheduled-item-sched-go');
    expect(within(sendingCard).queryByRole('button', { name: 'Send now' })).toBeNull();
    expect(within(sendingCard).queryByRole('button', { name: 'Cancel' })).toBeNull();
  });

  it('supports Edit, Send now, and Cancel with Undo toast end-to-end against DemoBridgeAdapter', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });

    function LiveScheduledHarness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <button
            type="button"
            onClick={() => {
              app.openCompose({
                accountId: app.accounts[0]?.id ?? '',
                to: 'nadia@northfield.io',
                subject: 'Tomorrow sync',
                body: 'Looking forward to catching up tomorrow.',
              });
            }}
          >
            Prep compose
          </button>
          <button
            type="button"
            onClick={() => {
              void app.scheduleSend({
                sendAt: new Date(Date.now() + 3_600_000).toISOString(),
                kind: 'newEmail',
              });
            }}
          >
            Create scheduled
          </button>
          <button
            type="button"
            onClick={() => {
              app.undoNewestToast();
            }}
          >
            Click Undo Toast
          </button>
          <div data-testid="toast-texts">
            {app.visibleToasts.map((t) => `${t.text}|${t.action ?? ''}`).join(';;')}
          </div>
          <ScheduledListView />
        </div>
      );
    }

    renderWithApp(<LiveScheduledHarness />, client);
    await act(async () => {
      await new Promise((r) => setTimeout(r, 30));
    });

    // Wait for seeded demo scheduled email (Maren Holt) to render
    expect(await screen.findByText('Maren Holt')).toBeTruthy();

    // Schedule a new email
    fireEvent.click(screen.getByRole('button', { name: 'Prep compose' }));
    fireEvent.click(screen.getByRole('button', { name: 'Create scheduled' }));

    // Appears in ScheduledListView
    expect(await screen.findByText('Tomorrow sync')).toBeTruthy();
    const newItemCard = screen.getByText('Tomorrow sync').closest('article')!;

    // Edit inline and save
    fireEvent.click(within(newItemCard).getByRole('button', { name: 'Edit' }));
    const subjectField = within(newItemCard).getByLabelText('Scheduled subject');
    fireEvent.change(subjectField, { target: { value: 'Tomorrow sync (updated)' } });
    fireEvent.click(within(newItemCard).getByRole('button', { name: 'Save changes' }));
    expect(await screen.findByText('Tomorrow sync (updated)')).toBeTruthy();

    // Cancel -> removes from list and shows Undo toast!
    const updatedCard = screen.getByText('Tomorrow sync (updated)').closest('article')!;
    fireEvent.click(within(updatedCard).getByRole('button', { name: 'Cancel' }));
    await waitFor(() => expect(screen.queryByText('Tomorrow sync (updated)')).toBeNull());
    expect(screen.getByTestId('toast-texts').textContent).toContain('|Undo');

    // Click Undo -> restores scheduled item back into the list!
    fireEvent.click(screen.getByRole('button', { name: 'Click Undo Toast' }));
    expect(await screen.findByText('Tomorrow sync (updated)')).toBeTruthy();

    // Send now -> explicitly sends and clears from Scheduled!
    const restoredCard = screen.getByText('Tomorrow sync (updated)').closest('article')!;
    fireEvent.click(within(restoredCard).getByRole('button', { name: 'Send now' }));
    await waitFor(() => expect(screen.queryByText('Tomorrow sync (updated)')).toBeNull());
    expect(screen.getByTestId('toast-texts').textContent).toContain('Sent to');
  });

  it('renders EmptyState when no emails are scheduled and WaitingReplyCard for a parked draft', async () => {
    function EmptyAndWaitingHarness(): React.ReactElement {
      const app = useApp();
      const parkedRow = app.mailRows.find((r) => Boolean(app.parkedDrafts[r.id]));
      return (
        <div>
          <ScheduledListView items={[]} />
          {parkedRow && <WaitingReplyCard row={parkedRow} />}
        </div>
      );
    }

    renderWithApp(<EmptyAndWaitingHarness />);
    expect(screen.getByText('Nothing scheduled.')).toBeTruthy();
    expect(await screen.findByTestId('waiting-reply-card')).toBeTruthy();
    expect(screen.getByText('Not sent')).toBeTruthy();
  });

  it('prevents Forward draft leak via buildForwardPrefill and preserves forwarded attachments', () => {
    const fakeRow = {
      id: 'acc-1/t-fwd',
      account: { id: 'acc-1', email: 'me@woozy.example', label: 'Studio', provider: 'gmail', colorIndex: 0 },
      thread: {
        key: 'acc-1/t-fwd',
        accountId: 'acc-1',
        threadId: 't-fwd',
        subject: 'Contract PDF',
        snippet: 'See attached',
        lastDate: '2026-12-09T10:00:00Z',
        isUnread: false,
        isStarred: false,
        isImportant: false,
        isBulk: false,
        isReplied: false,
        messageCount: 1,
        messages: [
          {
            id: 'm-fwd',
            from: { name: 'Nadia', email: 'nadia@juniper.example', displayName: 'Nadia' },
            to: [{ name: 'Alex', email: 'me@woozy.example', displayName: 'Alex' }],
            cc: [],
            bcc: [],
            date: '2026-12-09T10:00:00Z',
            subject: 'Contract PDF',
            snippet: 'See attached',
            bodyText: 'Signed copy attached.',
            bodyHtml: null,
            isFromMe: false,
            isUnread: false,
            attachments: [{ id: 'att-1', name: 'contract.pdf', mimeType: 'application/pdf', size: 4096 }],
          },
        ],
      },
      senderRule: null,
      brief: null,
      link: null,
      event: null,
      snooze: null,
      followUp: null,
      handled: null,
      isHandled: false,
    } as const;

    const prefill = buildForwardPrefill(fakeRow as unknown as Parameters<typeof buildForwardPrefill>[0]);
    expect(prefill.to).toBe('');
    expect(prefill.cc).toBe('');
    expect(prefill.bcc).toBe('');
    expect(prefill.showsCc).toBe(false);
    expect(prefill.showsBcc).toBe(false);
    expect(prefill.line).toBe('');
    expect(prefill.subject).toBe('Fwd: Contract PDF');
    expect(prefill.files).toHaveLength(1);
    expect(prefill.files?.[0]?.name).toBe('contract.pdf');
    expect(prefill.files?.[0]?.source.kind).toBe('forwarded');
  });

  it('renders AIWriterPicker, WritingToneChips with Undo rewrite, Close, subject validation, and AIHealthAlertBanner in ComposeModal', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });

    function ComposeV14Harness(): React.ReactElement {
      const app = useApp();
      useEffect(() => {
        if (!app.isBootstrapping && !app.composeOpen) {
          app.openCompose({
            to: 'nadia@juniper.example',
            subject: '',
            body: 'Hey Nadia, just checking in on the launch deck for Friday!',
          });
        }
        // eslint-disable-next-line react-hooks/exhaustive-deps
      }, [app.isBootstrapping]);
      return (
        <div>
          <span data-testid="compose-open">{String(app.composeOpen)}</span>
          <div data-testid="toasts">{app.visibleToasts.map((t) => t.text).join('|')}</div>
          <ComposeModal
            aiHealthAlert={{
              id: 'compose-alert-1',
              providerName: 'Anthropic',
              detail: 'Rate limit exceeded',
              fellBackToOnDevice: true,
              summary: 'Anthropic hit a rate limit — using on-device fallback.',
              timestamp: new Date().toISOString(),
            }}
          />
        </div>
      );
    }

    const { container } = render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <ComposeV14Harness />
        </AppProvider>
      </ThemeProvider>
    );

    const modal = await screen.findByTestId('compose-modal');
    expect(container.textContent).not.toContain('⌘');

    // AI Health banner renders & can be dismissed
    expect(within(modal).getByTestId('ai-health-alert-banner')).toBeTruthy();

    // It is a page of its own, with Close
    expect(within(modal).getByRole('button', { name: 'Close' })).toBeTruthy();

    // Subject validation blocks sending without subject
    fireEvent.click(within(modal).getByRole('button', { name: 'Send' }));
    expect(await within(modal).findByText('Give it a subject.')).toBeTruthy();

    // The writer and tones wait behind Writing options
    expect(within(modal).queryByTestId('ai-writer-picker-trigger')).toBeNull();
    fireEvent.click(within(modal).getByRole('button', { name: 'Writing options' }));

    // AI Writer Picker opens and lets user pick On-device AI
    fireEvent.click(within(modal).getByTestId('ai-writer-picker-trigger'));
    const writerMenu = await screen.findByTestId('ai-writer-picker-menu');
    fireEvent.click(within(writerMenu).getByRole('menuitemradio', { name: /On-device AI/i }));
    expect(within(modal).getByTestId('ai-writer-picker-trigger').textContent).toContain('On-device AI');

    // Writing Tone Chips (Shorter / Warmer / Direct / Polish) rewrite body and offer Undo rewrite
    const bodyEl = within(modal).getByLabelText('Email body') as HTMLTextAreaElement;
    const originalBody = bodyEl.value;
    fireEvent.click(within(modal).getByRole('button', { name: 'Direct' }));
    await waitFor(() => {
      expect(bodyEl.value).not.toBe(originalBody);
    });
    const undoBtn = await within(modal).findByRole('button', { name: 'Undo rewrite' });
    fireEvent.click(undoBtn);
    expect(bodyEl.value).toBe(originalBody);
  });

  it('renders AIWriterPicker, Cross-Thread Past threads toggle, and WritingToneChips in ReplyPane with zero hardcoded Claude prompt', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });

    function ReplyV14Harness(): React.ReactElement {
      const app = useApp();
      const nadiaRow = app.mailRows.find((r) => r.thread.subject.includes('December'));
      useEffect(() => {
        if (nadiaRow && !app.replyDraft) {
          app.startReply(nadiaRow.id, { body: 'Hi Nadia, I will send the deck over tomorrow morning.' });
        }
      }, [nadiaRow, app]);
      if (!nadiaRow) return <div />;
      return <ReplyPane row={nadiaRow} />;
    }

    const { container } = render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <ReplyV14Harness />
        </AppProvider>
      </ThemeProvider>
    );

    const pane = await screen.findByTestId('reply-pane');
    expect(container.textContent).not.toContain('⌘');
    expect(container.textContent).not.toContain('Tell Claude');

    // AI Writer Picker and Cross-Thread Past threads toggle present, behind Writing options
    fireEvent.click(within(pane).getByRole('button', { name: 'Writing options' }));
    expect(within(pane).getByTestId('ai-writer-picker-trigger')).toBeTruthy();
    const pastThreadsToggle = within(pane).getByTestId('reply-cross-thread-toggle');
    expect(pastThreadsToggle.getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(pastThreadsToggle);
    expect(pastThreadsToggle.getAttribute('aria-pressed')).toBe('false');

    // What to change is offered over the words themselves
    expect(within(pane).getByRole('button', { name: 'Shorter' })).toBeTruthy();
    expect(within(pane).getByRole('button', { name: 'Friendlier' })).toBeTruthy();
  });

  it('shows To recipient line and Drafting a reply state on WaitingReplyCard', async () => {
    function WaitingStateHarness(): React.ReactElement {
      const app = useApp();
      const parkedRow = app.mailRows.find((r) => Boolean(app.parkedDrafts[r.id]));
      const cleanRow = app.mailRows.find((r) => !app.parkedDrafts[r.id] && !app.predrafts[r.id]);
      if (!parkedRow || !cleanRow) return <div />;
      return (
        <div>
          <WaitingReplyCard row={parkedRow} />
          <WaitingReplyCard row={cleanRow} predrafting testId="waiting-predrafting" />
        </div>
      );
    }

    renderWithApp(<WaitingStateHarness />);
    const card = await screen.findByTestId('waiting-reply-card');
    expect(within(card).getByTestId('waiting-reply-recipient').textContent).toMatch(/^To /);

    const loadingCard = screen.getByTestId('waiting-predrafting');
    expect(loadingCard.textContent).toContain('Drafting a reply…');
  });
});
