// Comprehensive React Testing Library integration tests for MailScreen, Unfold's list and answers, ReadingPane, EmailHtmlFrame, TasksList, and CONTRACT/SECURITY invariants.
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { createBridgeClient, type BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
import { UnfoldTopBar } from '../../unfold/UnfoldTopBar';
import {
  MailScreen,
  TasksList,
  buildAccountStatusBanners,
  buildPrintableEmailHtml,
  checkHardenedLinkSafety,
  computeSnoozePresets,
  findCrossThreadRelated,
  getFreshBrief,
  groupInboxRows,
  matchesMailQuery,
  parseMailQuery,
  safePdfFilename,
  scanHardenedHtmlLinks,
} from '../index';
import type { InboxRow, SystemHelloResult, WoozyPreloadApi } from '../../../types/models';

function renderMail(props?: { initialWidth?: number; client?: BridgeClient }): ReturnType<typeof render> {
  const client = props?.client ?? createBridgeClient({ preferredMode: 'demo' });
  return render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={client}>
        <UnfoldTopBar />
        <MailScreen initialWidth={props?.initialWidth ?? 1320} />
        <DraftProbe />
      </AppProvider>
    </ThemeProvider>
  );
}

/** Puts the bar on Mail, and says which of a reply or a task is open. */
function DraftProbe(): React.ReactElement {
  const app = useApp();
  const { setActivePlace, isBootstrapping } = app;
  React.useEffect(() => {
    if (!isBootstrapping) setActivePlace('mail');
  }, [isBootstrapping, setActivePlace]);
  return <span data-testid="reply-probe">{app.activeReadingPane}</span>;
}

/** The line for an email, by who it is from. */
function lineOf(name: string): HTMLElement {
  const found = Array.from(document.querySelectorAll<HTMLElement>('[data-unfold-line]')).find((el) =>
    (el.getAttribute('aria-label') ?? '').includes(name)
  );
  if (!found) throw new Error(`No line from ${name}`);
  return found;
}

async function openLine(name: string): Promise<HTMLElement> {
  await screen.findByText('Nadia Okafor');
  fireEvent.click(lineOf(name));
  return screen.findByTestId('reading-pane');
}

/** Picks a row of the bar's Inbox menu. */
function show(...path: string[]): void {
  fireEvent.click(screen.getByTestId('mail-menu'));
  for (const label of path) fireEvent.click(screen.getByText(label, { selector: '[data-unfold-menu] *' }));
}

const search = async (query: string): Promise<HTMLInputElement> => {
  fireEvent.keyDown(window, { key: '/' });
  const input = (await screen.findByTestId('inbox-search-input')) as HTMLInputElement;
  fireEvent.change(input, { target: { value: query } });
  return input;
};

afterEach(() => {
  cleanup();
});

describe('Mail experience (MailScreen, the list, ReadingPane, EmailHtmlFrame)', () => {
  it('draws one list of lines and opens an email in its own place, with every other line still there', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    const names = (): (string | undefined)[] =>
      Array.from(document.querySelectorAll<HTMLElement>('[data-unfold-line]')).map((el) => el.dataset.unfoldLine);
    const before = names();
    expect(before.length).toBeGreaterThan(5);
    expect(screen.queryByTestId('reading-pane')).toBeNull();
    // Each line is one thing to press
    expect(lineOf('Nadia Okafor').tagName).toBe('BUTTON');

    const pane = await openLine('Maren Holt');
    expect(names()).toEqual(before);
    expect(lineOf('Maren Holt').closest('.unfold-band')?.contains(pane)).toBe(true);
    expect(within(pane).getByRole('group', { name: 'Actions' })).toBeTruthy();

    // Opening another folds this one: only one is ever open
    fireEvent.click(lineOf('Nadia Okafor'));
    await waitFor(() => expect(lineOf('Nadia Okafor').closest('.unfold-band')?.querySelector('[data-testid="reading-pane"]')).toBeTruthy());
    expect(screen.getAllByTestId('reading-pane')).toHaveLength(1);
  });

  it('opens answers 1 to 4 and your own as an editable draft in their place, and never sends', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const rpc = vi.spyOn(client, 'rpc');
    const sent = (): string[] => rpc.mock.calls.map(([method]) => String(method)).filter((m) => /send/i.test(m));
    renderMail({ client });
    await openLine('Dr. Hannah Cho');

    // Nothing is drafted or opened just by opening the email
    expect(screen.queryByTestId('reply-pane')).toBeNull();
    expect(rpc.mock.calls.filter(([method]) => method === 'mail.draftReply')).toHaveLength(0);

    const answers = screen.getByTestId('unfold-reply').querySelectorAll<HTMLElement>('[data-unfold-answer]');
    expect(answers).toHaveLength(3);
    expect(answers[answers.length - 1].textContent).toContain('Write your own');

    fireEvent.keyDown(window, { key: '1' });
    const editor = (await screen.findByLabelText('Your reply')) as HTMLTextAreaElement;
    expect(answers[0].getAttribute('aria-pressed')).toBe('true');
    await waitFor(() => expect(editor.value.length).toBeGreaterThan(10));
    fireEvent.change(editor, { target: { value: `${editor.value} And thank you.` } });
    expect((screen.getByLabelText('Your reply') as HTMLTextAreaElement).value).toContain('And thank you.');
    expect(screen.getByRole('button', { name: 'Send' })).toBeTruthy();

    // The other answer's line takes the draft over, and still nothing goes out
    fireEvent.click(answers[1]);
    await waitFor(() => expect(answers[1].getAttribute('aria-pressed')).toBe('true'));
    expect(answers[0].getAttribute('aria-pressed')).toBe('false');
    expect(sent()).toEqual([]);
  });

  it('opens an empty reply of your own with R, and Esc closes it, then the email, giving the focus back to its line', async () => {
    renderMail();
    await openLine('Maren Holt');
    await waitFor(() => expect(document.activeElement).toBe(lineOf('Maren Holt')));

    fireEvent.keyDown(window, { key: 'r' });
    const editor = (await screen.findByLabelText('Your reply')) as HTMLTextAreaElement;
    expect(editor.value).toBe('');
    fireEvent.change(editor, { target: { value: 'Looks right to me.' } });

    // The first Esc closes the reply and keeps it
    fireEvent.keyDown(editor, { key: 'Escape' });
    await waitFor(() => expect(screen.queryByTestId('reply-pane')).toBeNull());
    expect(screen.getByTestId('reading-pane')).toBeTruthy();
    expect(screen.getByRole('button', { name: /Go on with your draft/ })).toBeTruthy();

    // The next closes the email
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => expect(screen.queryByTestId('reading-pane')).toBeNull());
    expect(document.activeElement).toBe(lineOf('Maren Holt'));
  });

  it('lists the filters, accounts and labels in the Inbox menu, with checking for mail and settings at its foot', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    const word = screen.getByTestId('mail-menu');
    expect(word.textContent).toContain('Inbox');
    expect(word.getAttribute('aria-expanded')).toBe('false');
    fireEvent.click(word);
    const menu = screen.getByRole('menu', { name: 'Show' });
    for (const label of ['Unread', 'Important', 'Starred', 'Snoozed', 'Scheduled', 'Sent', 'Archived', 'All accounts', 'Northfield', 'Labels', 'Check for new mail', 'Settings…']) {
      expect(within(menu).getByText(label)).toBeTruthy();
    }
    fireEvent.keyDown(menu, { key: 'Escape' });
    await waitFor(() => expect(screen.queryByRole('menu', { name: 'Show' })).toBeNull());

    // One account at a time, and the word says which
    show('Northfield');
    expect(screen.getByTestId('mail-menu').textContent).toContain('Northfield');
    expect(screen.getByText('Dr. Hannah Cho')).toBeTruthy();
    expect(screen.queryByText('Nadia Okafor')).toBeNull();
    show('All accounts');
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
  });

  it('searches in a line of its own, folds receipts and newsletters, archives them all with Undo, and shows snoozed and scheduled mail', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');

    // The search is not there at rest
    expect(screen.queryByTestId('inbox-search-input')).toBeNull();
    await search('swatches');
    expect(screen.getByRole('button', { name: /Search all mail for “swatches”/ })).toBeTruthy();
    fireEvent.click(within(screen.getByRole('search')).getByRole('button', { name: 'Close' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // The fold opens in place
    const fold = screen.getByTestId('bulk-line');
    expect(fold.getAttribute('aria-expanded')).toBe('false');
    expect(screen.queryByText('Dense Discovery')).toBeNull();
    fireEvent.click(fold);
    expect(fold.getAttribute('aria-expanded')).toBe('true');
    expect(screen.getByText('Dense Discovery')).toBeTruthy();
    expect(screen.getByText('Core Electronics')).toBeTruthy();

    // Archive all takes them away and offers Undo (nothing is deleted)
    fireEvent.click(screen.getByRole('button', { name: 'Archive all 3' }));
    await waitFor(() => expect(screen.queryByText('Dense Discovery')).toBeNull());
    expect(await screen.findByText(/Archived 3 receipts & newsletters/i)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Undo' }));
    expect(await screen.findByText('Core Electronics')).toBeTruthy();

    // Snoozed: the line's own menu wakes it
    show('Snoozed');
    await screen.findByText('Pressroom Sydney');
    expect(screen.getByTestId('snoozed-disclaimer')).toBeTruthy();
    expect(lineOf('Pressroom Sydney').closest('.unfold-band')?.textContent).toContain('Wake now');

    show('Scheduled');
    const scheduledView = await screen.findByTestId('scheduled-list-view');
    expect(within(scheduledView).getByText(/Maren Holt/i)).toBeTruthy();
    expect(within(scheduledView).getByRole('button', { name: 'Edit' })).toBeTruthy();
    expect(within(scheduledView).getByRole('button', { name: 'Send now' })).toBeTruthy();
    expect(within(scheduledView).getByRole('button', { name: 'Cancel' })).toBeTruthy();
  });

  it('shows only what matches a search, moves to the first with Down, and waits for Enter to open it', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'j' });
    const input = await search('proof');
    expect(screen.queryByText('Nadia Okafor')).toBeNull();
    expect(screen.getByTestId('unread-dot-studio@woozy.example/fernhill')).toBeTruthy();
    fireEvent.keyDown(input, { key: 'ArrowDown' });
    expect(document.activeElement).toBe(lineOf('Maren Holt'));
    expect(screen.queryByTestId('reading-pane')).toBeNull();
    expect(screen.getByTestId('unread-dot-studio@woozy.example/fernhill')).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Enter' });
    const pane = await screen.findByTestId('reading-pane');
    expect(lineOf('Maren Holt').closest('.unfold-band')?.contains(pane)).toBe(true);
  });

  it('keeps Enter and N inside an empty search even with a previous selection', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    fireEvent.keyDown(window, { key: 'j' });
    await search('nonexistent-subject-857');
    expect(screen.getByText('Nothing in your inbox matches “nonexistent-subject-857”')).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Enter' });
    fireEvent.keyDown(window, { key: 'n' });
    expect(screen.queryByTestId('reading-pane')).toBeNull();
    fireEvent.click(within(screen.getByRole('search')).getByRole('button', { name: 'Close' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
  });

  it('keeps the filter, and N inside it, in a narrow window', async () => {
    renderMail({ initialWidth: 520 });
    await screen.findByText('Nadia Okafor');
    show('Northfield');
    fireEvent.keyDown(window, { key: 'n' });
    const pane = await screen.findByTestId('reading-pane');
    expect(lineOf('Dr. Hannah Cho').closest('.unfold-band')?.contains(pane)).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'Close email' }));
    await waitFor(() => expect(screen.queryByTestId('reading-pane')).toBeNull());
    expect(screen.getByText('Dr. Hannah Cho')).toBeTruthy();
    expect(screen.queryByText('Nadia Okafor')).toBeNull();
  });

  it('archives only the receipts on show when the list is narrowed to one account, with Undo', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    show('Personal');
    const all = screen.getByRole('button', { name: /^Archive all \d+$/ });
    const count = Number(/\d+/.exec(all.textContent ?? '')?.[0]);
    expect(count).toBeGreaterThan(0);
    fireEvent.click(all);
    expect(await screen.findByText(/^Archived \d+/)).toBeTruthy();
    expect(screen.queryByTestId('bulk-line')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Undo' }));
    expect(await screen.findByTestId('bulk-line')).toBeTruthy();
  });

  it('supports keyboard navigation (J/K/Enter/S/H/E) and Archive on a line under the pointer', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');

    // The first line is the one waiting on a reply; the second J is on the first that needs you (Nadia)
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'Enter' });
    const pane = await screen.findByTestId('reading-pane');
    expect(lineOf('Nadia Okafor').closest('.unfold-band')?.contains(pane)).toBe(true);

    // A line offers Archive as a word, without opening it
    const quick = screen.getByTestId('line-quick-studio@woozy.example/fernhill');
    expect(quick.textContent).toBe('Archive');

    // H says it is handled, and the action then takes it back
    fireEvent.keyDown(window, { key: 'h' });
    expect(await screen.findByRole('button', { name: 'Mark not handled' })).toBeTruthy();

    // E archives the open email (with Undo; nothing is deleted)
    fireEvent.keyDown(window, { key: 'e' });
    await waitFor(() => {
      const statuses = screen.getAllByRole('status');
      expect(statuses.some((el) => el.textContent?.includes('Archived'))).toBe(true);
    });
  });

  it('shows the ask as the headline, its answers, files, the task strip and linked task, and the Snooze menu', async () => {
    renderMail();
    const pane = await openLine('Nadia Okafor');

    // The ask is the headline and the deadline is the one quoted from the email
    expect(lineOf('Nadia Okafor').textContent).toContain('December');
    expect(within(pane).getByRole('button', { name: /Send drafts tomorrow morning/ })).toBeTruthy();
    expect(screen.getByTestId('attachments-row').textContent).toContain('Juniper-Dec-Brief.pdf');

    // A draft kept from before is offered, not opened
    expect(within(pane).getByRole('button', { name: /Go on with your draft/ })).toBeTruthy();
    expect(screen.queryByTestId('reply-pane')).toBeNull();

    // Add task opens the strip with the quoted deadline; saving it shows the task on the email
    fireEvent.click(within(pane).getByRole('button', { name: 'Add task' }));
    const taskStrip = await screen.findByTestId('inline-task-strip');
    expect(within(taskStrip).getByTestId('task-strip-deadline-badge')).toBeTruthy();
    expect(within(taskStrip).getByRole('button', { name: 'Project' })).toBeTruthy();
    expect(within(taskStrip).getByRole('button', { name: 'Priority' })).toBeTruthy();
    fireEvent.click(within(taskStrip).getByRole('button', { name: 'Save' }));
    expect((await screen.findByTestId('linked-task-card')).textContent).toContain('Send Nadia the December drafts');

    fireEvent.click(within(pane).getByRole('button', { name: 'Snooze' }));
    const snoozeMenu = await screen.findByTestId('snooze-floating-menu');
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Later today/i })).toBeTruthy();
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Tomorrow morning/i })).toBeTruthy();
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Next week/i })).toBeTruthy();
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Pick/i })).toBeTruthy();
  });

  it('enforces sandboxed HTML iframe with strict CSP, remote image blocking, tracker badge, plain-text toggle, and safe link inspection banner', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Domain Notice')).toBeTruthy();

    // 1. Phishing link inspection on Domain Notice email
    fireEvent.click(screen.getByText('Domain Notice'));
    const linkBanner = await screen.findByTestId('safe-link-banner');
    expect(linkBanner.textContent).toContain('verify-billing.evil-check.example');
    expect(linkBanner.textContent).toContain('fastmail.com');

    // Click Inspect link -> confirmation dialog opens
    fireEvent.click(within(linkBanner).getByRole('button', { name: 'Inspect link' }));
    const dialog = await screen.findByRole('dialog', { name: 'Suspicious link warning' });
    expect(dialog.textContent).toContain('https://verify-billing.evil-check.example/login');
    fireEvent.click(within(dialog).getByRole('button', { name: "Don't open" }));

    // 2. Designed newsletter (Dense Discovery): 2 trackers blocked + Images hidden banner + sandboxed iframe + plain-text toggle
    fireEvent.click(screen.getByTestId('bulk-line'));
    fireEvent.click(await screen.findByText('Dense Discovery'));

    const iframe = (await screen.findByTitle(/Email message from Dense Discovery/i)) as HTMLIFrameElement;
    expect(iframe.getAttribute('sandbox')).toBe('allow-popups allow-popups-to-escape-sandbox');
    const srcDoc = iframe.getAttribute('srcdoc') ?? '';
    expect(srcDoc).toContain("default-src 'none'");
    expect(srcDoc).toContain('img-src data:');
    expect(srcDoc).toContain('data-blocked-src="https://images.densediscovery.example/hero-318.jpg"');

    // Tracker count badge & remote images banner
    expect(screen.getByTestId('tracker-count-badge').textContent).toBe('2 trackers blocked');
    expect(screen.getByTestId('remote-images-banner').textContent).toContain('Images hidden');

    // Click "Load images" -> restores images and removes banner
    fireEvent.click(screen.getByRole('button', { name: 'Load images' }));
    await waitFor(() => {
      expect(screen.queryByTestId('remote-images-banner')).toBeNull();
    });
    const updatedIframe = screen.getByTitle(/Email message from Dense Discovery/i) as HTMLIFrameElement;
    expect(updatedIframe.getAttribute('srcdoc') ?? '').toContain('img-src https: data:');

    // Toggle Show plain text / Show original
    fireEvent.click(screen.getByRole('button', { name: 'Show plain text' }));
    expect(screen.queryByTitle(/Email message from Dense Discovery/i)).toBeNull();
    expect(screen.getByRole('button', { name: 'Show original' })).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Show original' }));
    expect(await screen.findByTitle(/Email message from Dense Discovery/i)).toBeTruthy();
  });

  it('renders Calendar Invite RSVP card and Detected Event one-click Add to calendar', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Kofi Boateng')).toBeTruthy();

    // Kofi Boateng has a Calendar Invite RSVP card
    fireEvent.click(screen.getByText('Kofi Boateng'));
    const rsvpCard = await screen.findByTestId('invite-rsvp-card');
    expect(within(rsvpCard).getByText('Tidepool playtest with Kofi and Marek')).toBeTruthy();
    const acceptBtn = within(rsvpCard).getByRole('button', { name: 'Accept' });
    fireEvent.click(acceptBtn);
    await waitFor(() => {
      expect(acceptBtn.getAttribute('aria-pressed')).toBe('true');
    });

    // Dr. Hannah Cho has a detected calendar event in AI Brief
    fireEvent.click(screen.getByText('Dr. Hannah Cho'));
    const briefEvent = await screen.findByTestId('brief-calendar-event');
    expect(briefEvent.textContent).toContain('Site Studio Interim Crit');
    fireEvent.click(within(briefEvent).getByRole('button', { name: 'Add to calendar' }));
    expect(await within(briefEvent).findByText('In your calendar')).toBeTruthy();
  });

  it('renders the unified TasksList with instant strike-through + Undo toast and inline add LineField', async () => {
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={createBridgeClient({ preferredMode: 'demo' })}>
          <TasksList />
          <MailScreen initialWidth={1320} />
        </AppProvider>
      </ThemeProvider>
    );
    const tasksSection = await screen.findByTestId('today-tasks-list');
    const addInput = within(tasksSection).getByLabelText('Add a task');
    fireEvent.change(addInput, { target: { value: 'Call print shop today at 3pm' } });
    fireEvent.keyDown(addInput, { key: 'Enter' });
    expect(await within(tasksSection).findByText('Call print shop')).toBeTruthy();

    // Tick circle strikes task immediately & shows Undo toast
    const tickBtn = within(tasksSection).getByRole('button', { name: /Tick off Call print shop/i });
    fireEvent.click(tickBtn);
    expect(await screen.findByText('Task completed')).toBeTruthy();
    expect(screen.getAllByRole('button', { name: 'Undo' }).length).toBeGreaterThanOrEqual(1);
  });

  it('never auto-completes linked task after replying and shows explicit Is it done -> Mark done prompt (CONTRACT.md)', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    // Disable undo-send hold so reply sends immediately in test
    await client.settings.update({ preferences: { undoSendSeconds: 0 } });

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <MailScreen initialWidth={1320} />
        </AppProvider>
      </ThemeProvider>
    );

    await openLine('Nadia Okafor');

    // Create linked task via Task Strip
    fireEvent.click(screen.getByRole('button', { name: 'Add task' }));
    const taskStrip = await screen.findByTestId('inline-task-strip');
    fireEvent.click(within(taskStrip).getByRole('button', { name: 'Save' }));
    expect(await screen.findByTestId('linked-task-card')).toBeTruthy();

    // Send the kept reply, by opening it and clicking Send
    fireEvent.click(screen.getByRole('button', { name: /Go on with your draft/ }));
    const reply = await screen.findByTestId('reply-pane');
    fireEvent.click(within(reply).getByRole('button', { name: 'Send' }));

    // CONTRACT.md: Linked task must NOT be auto-completed; explicit "Is it done?" prompt appears
    const prompt = await screen.findByTestId('post-reply-done-prompt');
    expect(prompt.textContent).toContain('Send Nadia the December drafts');
    const markDoneBtn = within(prompt).getByRole('button', { name: 'Mark done' });
    expect(markDoneBtn).toBeTruthy();

    // Explicitly click Mark done -> completes task and hides prompt
    fireEvent.click(markDoneBtn);
    await waitFor(() => {
      expect(screen.queryByTestId('post-reply-done-prompt')).toBeNull();
    });
    expect(await screen.findByText('Task marked done')).toBeTruthy();
  });

  it('stacks into one column in a narrow window, with the actions as one row under the email', async () => {
    renderMail({ initialWidth: 520 });
    await screen.findByText('Nadia Okafor');
    expect(screen.queryByTestId('stacked-actions')).toBeNull();

    await openLine('Nadia Okafor');
    const bar = screen.getByTestId('stacked-actions');
    for (const word of ['Reply', 'Archive', 'Snooze', 'More actions', 'Close email']) {
      expect(within(bar).getByRole('button', { name: word })).toBeTruthy();
    }
    fireEvent.click(within(bar).getByRole('button', { name: 'Close email' }));
    await waitFor(() => expect(screen.queryByTestId('reading-pane')).toBeNull());
    expect(screen.getByText('Nadia Okafor')).toBeTruthy();
  });

  it('exports standalone reusable TasksList cleanly', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <TasksList />
        </AppProvider>
      </ThemeProvider>
    );
    expect(await screen.findByTestId('today-tasks-list')).toBeTruthy();
  });

  it('supports MailQuery operators (from:, to:, subject:, has:attachment, is:, before:, after:, newer_than:, quoted phrases, -negation)', () => {
    const now = new Date('2026-12-10T12:00:00Z');
    const row: InboxRow = {
      id: 'acc/t1',
      account: { id: 'acc', email: 'me@woozy.example', kind: 'gmail', label: 'Studio', colorIndex: 0 },
      thread: {
        id: 't1',
        key: 'acc/t1',
        accountId: 'acc',
        subject: 'Café Invoice #42 — December',
        lastDate: '2026-12-09T10:00:00Z',
        isUnread: true,
        isStarred: true,
        isImportant: true,
        isBulk: false,
        isReplied: false,
        hasAttachments: true,
        webUrl: null,
        messages: [
          {
            id: 'm1',
            threadId: 't1',
            from: { name: 'Nadia Okafor', email: 'nadia@juniper.example', displayName: 'Nadia Okafor' },
            to: [{ name: 'Alex', email: 'me@woozy.example', displayName: 'Alex' }],
            cc: [],
            replyTo: [],
            date: '2026-12-09T10:00:00Z',
            subject: 'Café Invoice #42 — December',
            snippet: 'Attached PDF receipt',
            bodyText: 'Please review the attached December PDF receipt.',
            quotedText: null,
            isFromMe: false,
            isAutomated: false,
            hasHtml: false,
            attachments: [
              { id: 'a1', messageId: 'm1', name: 'invoice.pdf', mimeType: 'application/pdf', size: 1200 },
            ],
            listUnsubscribe: null,
            listUnsubscribePost: null,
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
    };

    expect(matchesMailQuery(row, parseMailQuery('from:nadia has:attachment is:unread is:starred is:important'), { now })).toBe(true);
    expect(matchesMailQuery(row, parseMailQuery('subject:"cafe invoice" after:2026/12/01 before:2026/12/15'), { now })).toBe(true);
    expect(matchesMailQuery(row, parseMailQuery('newer_than:3d -refund'), { now })).toBe(true);
    expect(matchesMailQuery(row, parseMailQuery('to:me@woozy.example -invoice'), { now })).toBe(false);
    expect(matchesMailQuery(row, parseMailQuery('older_than:5d'), { now })).toBe(false);
  });

  it('hardens LinkSafety against zero-width/bidi spoofing, Unicode IDN, %-encoded host, shorthand/octal IPv4, and IPv6', () => {
    // Zero-width character hidden inside displayed host
    const zwWarning = checkHardenedLinkSafety('p\u200Baypal.com', 'https://evil.example/login');
    expect(zwWarning).not.toBeNull();
    expect(zwWarning?.reason).toBe('mismatch');

    // Non-ASCII Cyrillic lookalike domain
    const idnWarning = checkHardenedLinkSafety('Verify account', 'https://аррӏе.com/verify');
    expect(idnWarning).not.toBeNull();
    expect(idnWarning?.reason).toBe('punycode');

    // Shorthand & octal IPv4 and IPv6
    expect(checkHardenedLinkSafety('Admin', 'http://127.1/admin')?.reason).toBe('rawIp');
    expect(checkHardenedLinkSafety('Login', 'http://0177.0.0.1/login')?.reason).toBe('rawIp');
    expect(checkHardenedLinkSafety('Reset', 'https://[2001:db8::1]/reset')?.reason).toBe('rawIp');

    // HTML scanner catches spoofed anchors cleanly
    const scanned = scanHardenedHtmlLinks('<a href="https://phish.example/steal">bank.example.com</a>');
    expect(scanned).toHaveLength(1);
    expect(scanned[0].warning.realHost).toBe('phish.example');
  });

  it('generates clean light-mode printable email HTML with strict CSP and safe PDF filename', () => {
    const row: InboxRow = {
      id: 'acc/p1',
      account: { id: 'acc', email: 'me@woozy.example', kind: 'gmail', label: 'Studio', colorIndex: 0 },
      thread: {
        id: 'p1',
        key: 'acc/p1',
        accountId: 'acc',
        subject: 'Q4/Budget: <Final>?',
        lastDate: '2026-12-09T10:00:00Z',
        isUnread: false,
        isStarred: false,
        isImportant: false,
        isBulk: false,
        isReplied: false,
        hasAttachments: false,
        webUrl: null,
        messages: [
          {
            id: 'pm1',
            threadId: 'p1',
            from: { name: 'Maren', email: 'maren@fernhill.example', displayName: 'Maren' },
            to: [{ name: 'Alex', email: 'me@woozy.example', displayName: 'Alex' }],
            cc: [],
            replyTo: [],
            date: '2026-12-09T10:00:00Z',
            subject: 'Q4/Budget: <Final>?',
            snippet: 'Approved',
            bodyText: 'Looks approved!\n\n> Earlier quoted text',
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
      brief: null,
      link: null,
      event: null,
      snooze: null,
      followUp: null,
      handled: null,
      isHandled: false,
    };

    const html = buildPrintableEmailHtml(row, {}, {
      plainText: true,
      showQuotedByMsgId: {},
      allowWebPictures: false,
      is24Hour: false,
    });
    expect(html).toContain("default-src 'none'");
    expect(html).toContain('Q4/Budget: &lt;Final&gt;?');
    expect(html).toContain('Looks approved!');
    expect(html).toContain('@media print');
    expect(safePdfFilename(row.thread.subject)).toBe('Q4 Budget Final.pdf');
  });

  it('groups Smart Auto-Sort sections, Promo Auto-Fold guardrail, starred protection, stale brief rejection, and This weekend snooze preset', () => {
    const now = new Date('2026-12-09T10:00:00');
    const presets = computeSnoozePresets(now, {
      snoozeMorningHour: 8,
      snoozeLaterHours: 3,
      snoozeWeekendHour: 9,
      clock: 'twelveHour',
    });
    expect(presets.some((p) => p.label === 'This weekend')).toBe(true);

    const baseRow = (id: string, senderEmail: string): InboxRow => ({
      id,
      account: { id: 'acc', email: 'me@woozy.example', kind: 'gmail', label: 'Studio', colorIndex: 0 },
      thread: {
        id,
        key: id,
        accountId: 'acc',
        subject: `Subject ${id}`,
        lastDate: now.toISOString(),
        isUnread: true,
        isStarred: false,
        isImportant: false,
        isBulk: false,
        isReplied: false,
        hasAttachments: false,
        webUrl: null,
        messages: [
          {
            id: `${id}-m1`,
            threadId: id,
            from: { name: 'Sender', email: senderEmail, displayName: 'Sender' },
            to: [],
            cc: [],
            replyTo: [],
            date: now.toISOString(),
            subject: `Subject ${id}`,
            snippet: '',
            bodyText: 'Body',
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
        threadKey: id,
        messageId: `${id}-m1`,
        kind: 'needsYou',
        ask: `Ask ${id}`,
        want: `Want ${id}`,
        deadline: null,
        directions: [],
        task: { title: `Task ${id}`, project: null, priority: 'medium' },
        event: null,
        label: 'action',
        importance: 'normal',
        generatedAt: now.toISOString(),
      },
      link: null,
      event: null,
      snooze: null,
      followUp: null,
      handled: null,
      isHandled: false,
    });

    const highRow = baseRow('high', 'alice@example.com');
    highRow.brief!.importance = 'high';
    highRow.importance = 'high';

    const normalRow = baseRow('normal', 'alice@example.com');
    const promoRow = baseRow('promo', 'deals@shop.example');
    promoRow.promoAutoFolded = true;

    const starredBulk = baseRow('starred-bulk', 'news@digest.example');
    starredBulk.thread.isBulk = true;
    starredBulk.thread.isStarred = true;

    const staleRow = baseRow('stale', 'bob@example.com');
    staleRow.brief!.messageId = 'old-msg';
    expect(getFreshBrief(staleRow)).toBeNull();

    const grouped = groupInboxRows([normalRow, highRow, promoRow, starredBulk, staleRow], {}, {
      smartAutoSort: true,
      promoAutoFold: true,
    });
    expect(grouped.needsYou.map((r) => r.id)).toEqual(['high', 'normal', 'starred-bulk']);
    expect(grouped.everythingElse.map((r) => r.id)).toEqual(['promo']);
    expect(grouped.notSortedYet.map((r) => r.id)).toEqual(['stale']);

    // Cross-thread related finds sibling thread from same sender
    expect(findCrossThreadRelated(highRow, [highRow, normalRow, promoRow]).map((r) => r.id)).toEqual(['normal']);
  });

  it('folds promotions with the receipts, offers a rule for the sender, printing and a reminder in the menus, and has no Delete, Trash or Mac glyphs', async () => {
    const { container } = renderMail();
    await screen.findByText('Nadia Okafor');
    expect(container.textContent).not.toContain('⌘');
    expect(screen.queryByRole('button', { name: /delete|trash/i })).toBeNull();

    // A folded sender can always be shown, from the line's own menu
    fireEvent.click(screen.getByTestId('bulk-line'));
    fireEvent.contextMenu(lineOf('Dense Discovery'));
    expect(await screen.findByText('Always show mail from Dense Discovery')).toBeTruthy();
    expect(screen.queryByText(/delete|trash/i)).toBeNull();
    fireEvent.keyDown(document.activeElement ?? window, { key: 'Escape' });

    const pane = await openLine('Nadia Okafor');
    fireEvent.click(within(pane).getByRole('button', { name: 'More actions' }));
    expect(await screen.findByText('Print…')).toBeTruthy();
    expect(screen.getByText('Save as PDF…')).toBeTruthy();
    expect(screen.queryByText(/delete|trash/i)).toBeNull();

    // A reminder set from there is said on the email
    fireEvent.click(screen.getByText('Remind me if no reply…'));
    const followUpMenu = await screen.findByTestId('followup-floating-menu');
    fireEvent.click(within(followUpMenu).getByRole('menuitem', { name: /In 3 days/i }));
    expect(await screen.findByTestId('active-followup-banner')).toBeTruthy();
  });

  it('formats account error banners with human-readable labels and keeps the no-account banner visible across every filter', async () => {
    // 1. Unit check for buildAccountStatusBanners helper
    const withAccountsErr = buildAccountStatusBanners({
      accountErrors: {
        accounts: 'No mail account is connected yet.',
        'work@studio.example': 'Token expired',
      },
      accounts: [{ id: 'work@studio.example', label: 'Studio' }],
      isBootstrapping: false,
      statusMode: 'live',
    });
    expect(withAccountsErr).toEqual([
      {
        key: 'accounts',
        tone: 'amber',
        text: 'No mail account is connected yet.',
        actionTitle: 'Add account',
      },
      {
        key: 'work@studio.example',
        tone: 'red',
        text: 'Studio: Token expired',
        actionTitle: 'Accounts',
      },
    ]);
    expect(withAccountsErr[0].text).not.toContain('accounts:');

    // 2. Integration check in live mode with 0 accounts and no accountErrors['accounts']:
    //    amber no-account banner stays visible across ALL filter tabs (All, Unread, Sent, Archived, etc.)
    const demoClient = createBridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    const baseMail = await demoClient.mail.snapshot({ includeArchived: true, includeContacts: true });
    const baseAcc = await demoClient.accounts.list();
    const baseStatus = await demoClient.system.status();
    const liveHello: SystemHelloResult = {
      bridgeVersion: '0.14.3',
      protocolVersion: '1.0',
      mode: 'live',
      demoScenario: null,
      platform: 'windows',
      homeDir: 'C:\\Users\\test\\AppData\\Local\\WoozyMail',
      todoBackend: 'sqlite',
      timeZone: 'Australia/Sydney',
      capabilities: {
        localAi: false,
        claudeCli: false,
        gmailGog: true,
        outlookGraph: true,
        imapSmtp: true,
        progressiveSearch: true,
      },
      seq: 1,
    };

    const preload: WoozyPreloadApi = {
      isElectron: true,
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return liveHello as T;
        if (method === 'system.status') {
          return { ...baseStatus, mode: 'live', ready: true, accountCount: 0, accountErrors: {} } as T;
        }
        if (method === 'mail.snapshot') {
          return { ...baseMail, rows: [], snoozed: [], archived: [], accounts: [], accountErrors: {} } as T;
        }
        if (method === 'accounts.list') {
          return { ...baseAcc, accounts: [] } as T;
        }
        return demoClient.rpc<T>(method, params);
      },
    };

    const liveClient = createBridgeClient({ preferredMode: 'electron', preload });
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={liveClient}>
          <UnfoldTopBar />
          <MailScreen initialWidth={1320} />
          <DraftProbe />
        </AppProvider>
      </ThemeProvider>
    );

    // It is said in plain words (no "accounts: " prefix), with a way to add one
    const banner = await screen.findByTestId('no-account-banner');
    expect(banner.textContent).not.toMatch(/accounts:/i);
    expect(within(banner).getByRole('button', { name: 'Add account' })).toBeTruthy();

    // It stays whichever filter is on show
    for (const filter of ['Unread', 'Sent', 'Archived', 'Scheduled']) {
      show(filter);
      const still = screen.getByTestId('no-account-banner');
      expect(within(still).getByRole('button', { name: 'Add account' })).toBeTruthy();
    }

    liveClient.dispose();
    demoClient.dispose();
  });
});
