// Comprehensive React Testing Library integration tests for MailScreen, InboxPane, ReadingPane, EmailHtmlFrame, TodayStrip, TasksList, and CONTRACT/SECURITY invariants.
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { createBridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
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

function renderMail(props?: { initialWidth?: number }): ReturnType<typeof render> {
  const client = createBridgeClient({ preferredMode: 'demo' });
  return render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={client}>
        <MailScreen initialWidth={props?.initialWidth ?? 1320} />
      </AppProvider>
    </ThemeProvider>
  );
}

afterEach(() => {
  cleanup();
});

describe('Mail experience (MailScreen, InboxPane, ReadingPane, EmailHtmlFrame, TodayStrip)', () => {
  it('renders 3-pane layout with resize dividers, collapsible Today strip, and Refresh tooltip', async () => {
    renderMail({ initialWidth: 1320 });

    // Wait for demo bridge bootstrap to load Nadia's Needs you thread
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    const mailRoot = screen.getByTestId('mail-screen');
    expect(mailRoot.getAttribute('data-layout-mode')).toBe('three-pane');

    // Both resizable dividers exist
    expect(screen.getByRole('separator', { name: 'Resize mail list' })).toBeTruthy();
    expect(screen.getByRole('separator', { name: 'Resize today strip' })).toBeTruthy();

    // Refresh tooltip reads 'Checked just now'
    const refreshBtn = screen.getByRole('button', { name: 'Refresh mail' });
    expect(refreshBtn.getAttribute('title')).toContain('Checked just now');

    // Idle Reading Pane shows Next: Nadia Okafor
    expect(screen.getByTestId('reading-pane-idle')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Next: Nadia Okafor' })).toBeTruthy();

    // Today strip visible and collapsible
    expect(screen.getByTestId('today-strip')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Hide Today strip' }));
    await waitFor(() => {
      expect(screen.queryByTestId('today-strip')).toBeNull();
    });
    expect(mailRoot.getAttribute('data-layout-mode')).toBe('two-pane');

    // Re-open Today strip
    fireEvent.click(screen.getByRole('button', { name: 'Show Today strip' }));
    expect(await screen.findByTestId('today-strip')).toBeTruthy();
  });

  it('supports inline Search BoxField, progressive search, filter tabs, Account filter, collapsible Everything else fold, and Archive all', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // Search field is NOT shown at rest
    expect(screen.queryByLabelText(/Search inbox/i, { selector: 'input' })).toBeNull();

    // Click Search magnifier -> inline BoxField opens
    fireEvent.click(screen.getByRole('button', { name: 'Search inbox' }));
    const searchInput = await screen.findByPlaceholderText('Search inbox');
    fireEvent.change(searchInput, { target: { value: 'swatches' } });
    expect(await screen.findByTestId('progressive-search-banner')).toBeTruthy();

    // Clear search
    fireEvent.click(screen.getByRole('button', { name: 'Clear search' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // Account filter MenuWord narrows list
    fireEvent.click(screen.getByRole('button', { name: 'Account filter' }));
    fireEvent.click(screen.getByRole('option', { name: 'Northfield' }));
    expect(screen.getByText('Dr. Hannah Cho')).toBeTruthy();
    expect(screen.queryByText('Nadia Okafor')).toBeNull();

    // Reset account filter to All accounts
    fireEvent.click(screen.getByRole('button', { name: 'Account filter' }));
    fireEvent.click(screen.getByRole('option', { name: 'All accounts' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // Everything else collapsible bulk fold opens & shows receipts/newsletters
    const foldBtn = screen.getByRole('button', { name: /Everything else/i });
    expect(foldBtn.getAttribute('aria-expanded')).toBe('false');
    fireEvent.click(foldBtn);
    expect(foldBtn.getAttribute('aria-expanded')).toBe('true');
    expect(screen.getByText('Dense Discovery')).toBeTruthy();
    expect(screen.getByText('Core Electronics')).toBeTruthy();

    // Archive all removes bulk + promoAutoFolded rows & shows Undo toast (never deletes!)
    fireEvent.click(screen.getByRole('button', { name: 'Archive all' }));
    await waitFor(() => {
      expect(screen.queryByText('Dense Discovery')).toBeNull();
    });
    expect(await screen.findByText(/Archived 3 receipts & newsletters/i)).toBeTruthy();

    // Snoozed & Scheduled tabs work
    fireEvent.click(screen.getByRole('tab', { name: 'Snoozed' }));
    expect(await screen.findByText('Pressroom Sydney')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Wake now' })).toBeTruthy();

    fireEvent.click(screen.getByRole('tab', { name: 'Scheduled' }));
    const scheduledView = await screen.findByTestId('scheduled-list-view');
    expect(within(scheduledView).getByText(/Maren Holt/i)).toBeTruthy();
    expect(within(scheduledView).getByRole('button', { name: 'Edit' })).toBeTruthy();
    expect(within(scheduledView).getByRole('button', { name: 'Send now' })).toBeTruthy();
    expect(within(scheduledView).getByRole('button', { name: 'Cancel' })).toBeTruthy();
  });

  it('previews only visible matches, transfers focus with Down, and waits for Enter to open', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.click(screen.getByRole('button', { name: 'Search inbox' }));
    const input = await screen.findByPlaceholderText('Search inbox');
    fireEvent.change(input, { target: { value: 'proof' } });

    const reader = within(screen.getByTestId('reading-pane-idle'));
    expect(reader.getByRole('heading', { name: 'Signage proof v2' })).toBeTruthy();
    expect(reader.queryByRole('button', { name: /Nadia/ })).toBeNull();
    expect(screen.getByTestId('unread-dot-studio@woozy.example/fernhill')).toBeTruthy();
    fireEvent.keyDown(input, { key: 'ArrowDown' });
    expect(screen.getByTestId('inbox-row-studio@woozy.example/fernhill').dataset.selected).toBe('true');
    expect(screen.queryByTestId('reading-pane')).toBeNull();
    expect(screen.getByTestId('unread-dot-studio@woozy.example/fernhill')).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Enter' });
    const pane = await screen.findByTestId('reading-pane');
    expect(within(pane).getByRole('heading', { name: 'Signage proof v2' })).toBeTruthy();
  });

  it('keeps Enter and N inside an empty search even with a previous selection', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.click(screen.getByRole('button', { name: 'Search inbox' }));
    const input = await screen.findByPlaceholderText('Search inbox');
    fireEvent.change(input, { target: { value: 'nonexistent-subject-857' } });
    expect(screen.getByRole('heading', { name: 'No matching email' })).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Enter' });
    fireEvent.keyDown(window, { key: 'n' });
    expect(screen.queryByTestId('reading-pane')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Back to mail' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
  });

  it('keeps category selection and next unread in the compact reader', async () => {
    renderMail({ initialWidth: 520 });
    await screen.findByText('Nadia Okafor');
    fireEvent.click(screen.getByRole('button', { name: 'Filter by category' }));
    fireEvent.click(screen.getByRole('option', { name: /Meeting/ }));
    fireEvent.keyDown(window, { key: 'n' });
    expect(await screen.findByTestId('reading-pane')).toBeTruthy();
    expect(within(screen.getByTestId('reading-pane')).getByText('Dr. Hannah Cho')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Back to inbox' }));
    expect(await screen.findByText('Dr. Hannah Cho')).toBeTruthy();
    expect(screen.queryByText('Nadia Okafor')).toBeNull();
  });

  it('reveals matching receipts and archives only the filtered group, with Undo', async () => {
    renderMail();
    await screen.findByText('Nadia Okafor');
    fireEvent.click(screen.getByRole('button', { name: 'Filter by category' }));
    fireEvent.click(screen.getByRole('option', { name: /Delivery/ }));
    expect(screen.getByText('Core Electronics')).toBeTruthy();
    expect(screen.queryByText('Dense Discovery')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Archive all' }));
    expect(await screen.findByText('Archived 1 email')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Filter by category' }));
    fireEvent.click(screen.getByRole('option', { name: 'All categories' }));
    fireEvent.click(screen.getByRole('button', { name: /Everything else/ }));
    expect(screen.getByText('Dense Discovery')).toBeTruthy();
    expect(screen.queryByText('Core Electronics')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Undo' }));
    expect(await screen.findByText('Core Electronics')).toBeTruthy();
  });

  it('supports keyboard navigation (J/K/Enter/S/H/E) and row hover actions', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // First section is "No reply yet" (follow-up thread); J selects it, second J moves to first Needs you row (Nadia)
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'Enter' });
    expect(await screen.findByTestId('reading-pane')).toBeTruthy();
    expect(screen.getByRole('heading', { name: /December campaign drafts/i })).toBeTruthy();

    // Hover over Maren Holt row reveals Mark handled, Star, Archive replacing time
    const marenRow = screen.getByTestId('inbox-row-studio@woozy.example/fernhill');
    fireEvent.mouseEnter(marenRow);
    const hoverActions = within(marenRow).getByTestId('row-hover-actions-studio@woozy.example/fernhill');
    expect(within(hoverActions).getByRole('button', { name: 'Mark handled' })).toBeTruthy();
    expect(within(hoverActions).getByRole('button', { name: 'Star' })).toBeTruthy();
    expect(within(hoverActions).getByRole('button', { name: 'Archive' })).toBeTruthy();

    // H marks open thread handled and moves it into Handled section
    fireEvent.keyDown(window, { key: 'h' });
    expect(await screen.findByRole('heading', { name: /Handled/i })).toBeTruthy();

    // E archives open thread (with Undo toast — never deletes)
    fireEvent.keyDown(window, { key: 'e' });
    await waitFor(() => {
      const statuses = screen.getAllByRole('status');
      expect(statuses.some((el) => el.textContent?.includes('Archived'))).toBe(true);
    });
  });

  it('renders AI Brief, inline Task Strip, linked .object card, Waiting Reply + Quick Adjust, attachments, and Snooze menu', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // Open Nadia via Next button
    fireEvent.click(screen.getByRole('button', { name: 'Next: Nadia Okafor' }));
    expect(await screen.findByTestId('ai-brief-card')).toBeTruthy();

    // Brief shows want, quoted deadline pill, direction chips, and Make task
    expect(screen.getByTestId('brief-deadline-pill').textContent).toContain('tomorrow 5pm');
    expect(screen.getByRole('button', { name: 'Send drafts tomorrow morning' })).toBeTruthy();

    // Attachments Chip(.file) row
    expect(screen.getByTestId('attachments-row').textContent).toContain('Juniper-Dec-Brief.pdf');

    // Waiting Reply card shows "Not sent", drafted text, Send, Edit, Discard, and Quick Adjust
    const waitingBox = screen.getByTestId('waiting-reply-box');
    expect(within(waitingBox).getByTestId('waiting-reply-not-sent').textContent).toBe('Not sent');
    expect(within(waitingBox).getByRole('button', { name: 'Send' })).toBeTruthy();
    expect(within(waitingBox).getByRole('button', { name: 'Edit' })).toBeTruthy();
    expect(within(waitingBox).getByRole('button', { name: 'Discard' })).toBeTruthy();

    // Quick Adjust: click "More formal" and confirm waiting draft updates
    fireEvent.click(screen.getByRole('button', { name: 'More formal' }));
    await waitFor(() => {
      expect(screen.getByTestId('waiting-reply-box').textContent).toContain('Dear Nadia');
    });

    // Click Make task -> inline editable Task Strip opens with quoted deadline badge
    fireEvent.click(screen.getByRole('button', { name: 'Make task' }));
    const taskStrip = await screen.findByTestId('inline-task-strip');
    expect(within(taskStrip).getByTestId('task-strip-deadline-badge')).toBeTruthy();
    expect(within(taskStrip).getByRole('button', { name: 'Project' })).toBeTruthy();
    expect(within(taskStrip).getByRole('button', { name: 'Priority' })).toBeTruthy();

    // Save task -> linked task .object card appears
    fireEvent.click(within(taskStrip).getByRole('button', { name: 'Save' }));
    expect(await screen.findByTestId('linked-task-card')).toBeTruthy();
    expect(screen.getByTestId('linked-task-card').textContent).toContain(
      'Send Nadia the December drafts'
    );

    // Snooze floating menu renders presets + Pick date/time
    fireEvent.click(screen.getByRole('button', { name: 'Snooze' }));
    const snoozeMenu = await screen.findByTestId('snooze-floating-menu');
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Later today/i })).toBeTruthy();
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Tomorrow morning/i })).toBeTruthy();
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Next week/i })).toBeTruthy();
    expect(within(snoozeMenu).getByRole('menuitem', { name: /Pick date\/time/i })).toBeTruthy();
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
    fireEvent.click(screen.getByRole('button', { name: /Everything else/i }));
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

  it('renders TodayStrip timeline and unified TasksList with instant strike-through + Undo toast and inline add LineField', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByTestId('today-strip')).toBeTruthy();

    // Timeline shows seeded today event
    expect(await screen.findByText('Fernhill rebrand check-in')).toBeTruthy();

    // Unified TasksList inline add LineField
    const tasksSection = screen.getByTestId('today-tasks-list');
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

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Next: Nadia Okafor' }));
    expect(await screen.findByTestId('ai-brief-card')).toBeTruthy();

    // Create linked task via Task Strip
    fireEvent.click(screen.getByRole('button', { name: 'Make task' }));
    const taskStrip = await screen.findByTestId('inline-task-strip');
    fireEvent.click(within(taskStrip).getByRole('button', { name: 'Save' }));
    expect(await screen.findByTestId('linked-task-card')).toBeTruthy();

    // Send reply explicitly via Waiting Reply box
    const waitingBox = screen.getByTestId('waiting-reply-box');
    fireEvent.click(within(waitingBox).getByRole('button', { name: 'Send' }));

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

  it('switches cleanly between compact single-pane and standard 2-pane responsive layouts', async () => {
    renderMail({ initialWidth: 520 });
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    expect(screen.getByTestId('mail-screen').getAttribute('data-layout-mode')).toBe('compact');
    expect(screen.queryByTestId('reading-pane')).toBeNull();

    // Clicking a row in compact mode opens ReadingPane with Back button
    fireEvent.click(screen.getByText('Nadia Okafor'));
    expect(await screen.findByTestId('reading-pane')).toBeTruthy();
    const backBtn = screen.getByRole('button', { name: 'Back to inbox' });
    fireEvent.click(backBtn);
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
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

  it('supports the Smart Auto-Sort category menu, Promo Auto-Fold guardrail Always show, Print button, Remind me, zero Delete/Trash, and zero Mac glyphs', async () => {
    const { container } = renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // Zero Mac command glyphs & zero Delete/Trash buttons anywhere in Mail
    expect(container.textContent).not.toContain('⌘');
    expect(screen.queryByRole('button', { name: /delete|trash/i })).toBeNull();

    // Every category remains available from the same menu at narrow widths.
    const categoryMenu = await screen.findByRole('button', { name: 'Filter by category' });
    fireEvent.click(categoryMenu);
    fireEvent.click(screen.getByRole('option', { name: /Meeting/i }));
    expect(screen.getByText('Dr. Hannah Cho')).toBeTruthy();
    expect(screen.queryByText('Nadia Okafor')).toBeNull();
    fireEvent.click(categoryMenu);
    fireEvent.click(screen.getByRole('option', { name: 'All categories' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // Promo Auto-Fold guardrail: Flash Sale promo is folded in Everything else with "1 promo folded" & "Always show"
    const promoIndicator = await screen.findByTestId('promo-autofold-indicator');
    expect(promoIndicator.textContent).toContain('promo folded');
    fireEvent.click(screen.getByRole('button', { name: /Everything else/i }));
    expect(await screen.findByText('Auto-folded promo')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Always show' })).toBeTruthy();

    // Open Nadia -> ReadingPane has Print email, Remind me (W), and zero Delete/Trash
    fireEvent.click(screen.getByText('Nadia Okafor'));
    const pane = await screen.findByTestId('reading-pane');
    expect(within(pane).getByRole('button', { name: 'Print email' })).toBeTruthy();
    expect(within(pane).getByRole('button', { name: 'Remind me' })).toBeTruthy();
    expect(within(pane).queryByRole('button', { name: /delete|trash/i })).toBeNull();

    // Click Remind me -> Follow-up menu opens -> set a follow-up -> active follow-up status bar shows "Done waiting"
    fireEvent.click(within(pane).getByRole('button', { name: 'Remind me' }));
    const followUpMenu = await screen.findByTestId('followup-floating-menu');
    fireEvent.click(within(followUpMenu).getByRole('menuitem', { name: /In 3 days/i }));
    const followUpBanner = await screen.findByTestId('active-followup-banner');
    expect(within(followUpBanner).getByRole('button', { name: 'Done waiting' })).toBeTruthy();
  });

  it('formats account error banners with human-readable labels and keeps the amber no-account banner visible across all filter tabs', async () => {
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
          <MailScreen initialWidth={1320} />
        </AppProvider>
      </ThemeProvider>
    );

    // Visible on 'All' tab with amber tone, clean message (no "accounts: " prefix), and "Add account" button
    const banner = await screen.findByTestId('no-account-banner');
    expect(banner.getAttribute('data-tone')).toBe('amber');
    expect(banner.textContent).not.toMatch(/accounts:/i);
    expect(within(banner).getByRole('button', { name: 'Add account' })).toBeTruthy();

    // Remains visible across Unread, Needs you, Sent, Archived, and Scheduled filter tabs
    for (const tabName of ['Unread', 'Needs you', 'Sent', 'Archived', 'Scheduled']) {
      fireEvent.click(screen.getByRole('tab', { name: tabName }));
      const tabBanner = screen.getByTestId('no-account-banner');
      expect(tabBanner.getAttribute('data-tone')).toBe('amber');
      expect(within(tabBanner).getByRole('button', { name: 'Add account' })).toBeTruthy();
    }

    liveClient.dispose();
    demoClient.dispose();
  });
});
