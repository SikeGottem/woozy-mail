// Comprehensive React Testing Library integration tests for MailScreen, InboxPane, ReadingPane, EmailHtmlFrame, TodayStrip, TasksList, and CONTRACT/SECURITY invariants.
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { createBridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
import { MailScreen, TasksList } from '../index';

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

    // Archive all removes bulk rows & shows Undo toast (never deletes!)
    fireEvent.click(screen.getByRole('button', { name: 'Archive all' }));
    await waitFor(() => {
      expect(screen.queryByText('Dense Discovery')).toBeNull();
    });
    expect(await screen.findByText(/Archived 2 receipts & newsletters/i)).toBeTruthy();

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

  it('supports keyboard navigation (J/K/Enter/S/H/E) and row hover actions', async () => {
    renderMail({ initialWidth: 1320 });
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // J selects first row, Enter opens it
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
});
