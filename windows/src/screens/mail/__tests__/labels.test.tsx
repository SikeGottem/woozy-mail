// Vitest component and integration tests for Windows email labelling UI, picker, L shortcut, optimistic rollback, unread counts, and theme/copy hygiene.
import fs from 'node:fs';
import path from 'node:path';
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient, createBridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { FloodPane, ThemeProvider } from '../../../theme';
import type { InboxRow, MailLabel, ThemeId } from '../../../types/models';
import { CommandBar } from '../../command/CommandBar';
import { ShortcutsSheet } from '../../command/ShortcutsSheet';
import { UnfoldTopBar } from '../../unfold/UnfoldTopBar';
import {
  MAIL_LABEL_SWATCHES,
  MailLabelPicker,
  MailLabelPill,
  MailScreen,
  matchesMailQuery,
  parseMailQuery,
  validateLabelNameClient,
} from '../index';

function renderMailWithClient(
  client: BridgeClient,
  opts?: { initialWidth?: number; themeId?: ThemeId; showCommandBar?: boolean; showShortcuts?: boolean }
): ReturnType<typeof render> {
  return render(
    <ThemeProvider initialThemeId={opts?.themeId ?? 'classic'} persist={false}>
      <AppProvider client={client}>
        <UnfoldTopBar />
        <MailScreen initialWidth={opts?.initialWidth ?? 1320} />
        <LabelProbe />
        {opts?.showCommandBar && <CommandBar open />}
        {opts?.showShortcuts && <ShortcutsSheet open />}
      </AppProvider>
    </ThemeProvider>
  );
}

/** Puts the bar on Mail, and says how many unread emails each label has. */
function LabelProbe(): React.ReactElement {
  const { setActivePlace, isBootstrapping, userLabelUnreadCounts } = useApp();
  React.useEffect(() => {
    if (!isBootstrapping) setActivePlace('mail');
  }, [isBootstrapping, setActivePlace]);
  return <span data-testid="unread-counts">{JSON.stringify(userLabelUnreadCounts)}</span>;
}

const CLIENTS = 'studio@woozy.example/Label_clients';
const unreadIn = (key: string): number =>
  (JSON.parse(screen.getByTestId('unread-counts').textContent ?? '{}') as Record<string, number>)[key] ?? 0;

/** Walks the bar's Inbox menu, one label after another. */
function pick(...path: string[]): void {
  fireEvent.click(screen.getByTestId('mail-menu'));
  for (const label of path) {
    const rows = Array.from(document.querySelectorAll<HTMLElement>('[data-unfold-menu] [role^="menuitem"]')).filter((el) =>
      (el.textContent ?? '').startsWith(label)
    );
    fireEvent.click(rows[rows.length - 1]);
  }
}

/** Opens the label picker from the open email's More menu. */
async function openPickerFromMore(): Promise<void> {
  fireEvent.click(screen.getByTestId('more-actions-btn'));
  fireEvent.click(await screen.findByText('Labels…', { selector: '[data-unfold-menu] *' }));
  await screen.findByTestId('mail-label-picker');
}

afterEach(() => {
  cleanup();
  window.localStorage?.clear?.();
});

describe('Windows Email Labelling — UI, Picker, Shortcuts, Unread Counts & Safety', () => {
  it('filters by a label from the Inbox menu, says which is on show, and renames one from Edit label', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client);
    await screen.findByText('Nadia Okafor');
    await screen.findByTestId('mail-menu');

    // Clients shows Nadia and Maren only, and the bar says so
    pick('Labels', 'Clients');
    await waitFor(() => expect(screen.queryByText('Dr. Hannah Cho')).toBeNull());
    expect(screen.getByText('Nadia Okafor')).toBeTruthy();
    expect(screen.getByText('Maren Holt')).toBeTruthy();
    expect(screen.getByTestId('mail-menu').textContent).toContain('Clients');

    // Inbox brings everything back
    pick('Inbox');
    expect(await screen.findByText('Dr. Hannah Cho')).toBeTruthy();
    expect(screen.getByTestId('mail-menu').textContent).toContain('Inbox');

    // Edit label renames it
    pick('Labels', 'Edit label', 'Design');
    const card = await screen.findByRole('dialog', { name: 'Edit label' });
    fireEvent.change(within(card).getByLabelText('Label name'), { target: { value: 'Brand Design' } });
    fireEvent.click(within(card).getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Edit label' })).toBeNull());
    pick('Labels', 'Brand Design');
    expect(screen.getByTestId('mail-menu').textContent).toContain('Brand Design');

    client.dispose();
  });

  it('updates userLabelUnreadCounts optimistically when marking read/unread and toggling labels', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client);

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    expect(unreadIn(CLIENTS)).toBe(2);

    // Opening Nadia marks her read -> Clients unread count drops from 2 to 1 immediately
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    await waitFor(() => {
      expect(unreadIn(CLIENTS)).toBe(1);
    });

    // U marks Nadia unread and goes back to the list -> Clients unread count returns to 2
    fireEvent.keyDown(window, { key: 'u' });
    await waitFor(() => {
      expect(unreadIn(CLIENTS)).toBe(2);
    });

    // Taking Clients off the open email takes it out of that label's list
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    fireEvent.click(await screen.findByTestId('remove-label-btn-Label_clients'));
    await waitFor(() => expect(screen.queryByTestId('reading-pane-label-pill-Label_clients')).toBeNull());
    expect(unreadIn(CLIENTS)).toBe(1);

    client.dispose();
  });

  it('offers Labels… (never Delete/Trash) in the menu of a line', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client);
    expect(await screen.findByText('Maren Holt')).toBeTruthy();

    const fernhillRow = screen.getByTestId('inbox-row-studio@woozy.example/fernhill');
    // Right-click row opens context menu with Labels… and NEVER Delete or Trash
    fireEvent.contextMenu(fernhillRow);
    const menu = (await screen.findByText('Labels…')).closest('[role="menu"]') as HTMLElement;
    expect(within(menu).getByRole('menuitem', { name: /Labels…/i })).toBeTruthy();
    expect(within(menu).queryByRole('menuitem', { name: /delete|trash/i })).toBeNull();

    // Clicking Labels… opens the MailLabelPicker popover
    fireEvent.click(within(menu).getByRole('menuitem', { name: /Labels…/i }));
    expect(await screen.findByTestId('mail-label-picker')).toBeTruthy();

    client.dispose();
  });

  it('supports ReadingPane MailLabelBar removal with Undo toast and optimistic rollback on RPC error', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client);

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    await screen.findByTestId('reading-pane');

    // Clients pill appears in ReadingPane MailLabelBar
    expect(screen.getByTestId('reading-pane-label-pill-Label_clients')).toBeTruthy();

    // Remove Clients -> disappears optimistically and shows Undo toast
    fireEvent.click(screen.getByTestId('remove-label-btn-Label_clients'));
    await waitFor(() => {
      expect(screen.queryByTestId('reading-pane-label-pill-Label_clients')).toBeNull();
    });
    expect(await screen.findByText(/Removed “Clients”/)).toBeTruthy();

    // Click Undo -> Clients pill returns
    fireEvent.click(screen.getByRole('button', { name: 'Undo' }));
    expect(await screen.findByTestId('reading-pane-label-pill-Label_clients')).toBeTruthy();

    // Now simulate provider failure on labelsApply -> pill & counts roll back cleanly and error toast appears
    const failSpy = vi
      .spyOn(client.mail, 'labelsApply')
      .mockRejectedValueOnce(new Error('Provider temporarily unavailable'));

    fireEvent.click(screen.getByTestId('remove-label-btn-Label_clients'));
    expect(await screen.findByText('Provider temporarily unavailable')).toBeTruthy();
    await waitFor(() => {
      expect(screen.getByTestId('reading-pane-label-pill-Label_clients')).toBeTruthy();
    });
    expect(failSpy).toHaveBeenCalledTimes(1);

    client.dispose();
  });

  it('opens MailLabelPicker via the More menu and L shortcut (ignoring typing), supports search + Arrow/Enter/Esc, inline create + swatch, and blocks "Trash"', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const createSpy = vi.spyOn(client.mail, 'labelsCreate');
    renderMailWithClient(client);

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();

    // 1. Typing 'l' inside Search input MUST NOT open the label picker
    fireEvent.keyDown(window, { key: '/' });
    const searchInput = await screen.findByTestId('inbox-search-input');
    searchInput.focus();
    fireEvent.keyDown(searchInput, { key: 'l' });
    expect(screen.queryByTestId('mail-label-picker')).toBeNull();
    fireEvent.keyDown(searchInput, { key: 'Escape' });

    // 2. Pressing L in the inbox list with selected thread opens picker WITHOUT marking unread thread read
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'j' }); // the first that needs you (Nadia)
    fireEvent.keyDown(window, { key: 'l' });
    expect(await screen.findByTestId('mail-label-picker')).toBeTruthy();
    expect(screen.getByTestId('unread-dot-studio@woozy.example/nadia')).toBeTruthy();

    // Esc closes picker
    fireEvent.keyDown(document, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByTestId('mail-label-picker')).toBeNull();
    });

    // 3. Open Nadia thread and trigger picker from its More menu
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    await screen.findByTestId('reading-pane');
    await openPickerFromMore();
    expect(await screen.findByTestId('mail-label-picker')).toBeTruthy();

    // Search filters account-scoped labels ("Design") and Enter toggles checkbox
    const pickerSearch = screen.getByTestId('label-picker-search');
    fireEvent.change(pickerSearch, { target: { value: 'des' } });
    const designOpt = screen.getByTestId('label-picker-option-Label_design');
    expect(designOpt.getAttribute('aria-checked')).toBe('false');
    fireEvent.keyDown(pickerSearch, { key: 'Enter' });
    await waitFor(() => {
      expect(screen.getByTestId('reading-pane-label-pill-Label_design')).toBeTruthy();
    });

    // 4. Attempting to create forbidden "Trash" shows inline safety error and NEVER calls labelsCreate
    fireEvent.change(pickerSearch, { target: { value: 'Trash' } });
    fireEvent.click(screen.getByTestId('label-picker-create-trigger'));
    fireEvent.click(screen.getByTestId('label-picker-create-submit'));
    expect(await screen.findByTestId('label-picker-error')).toBeTruthy();
    expect(createSpy).not.toHaveBeenCalled();

    // 5. Creating valid "Q4 Budget" with Emerald swatch calls labelsCreate and applies immediately
    const nameInput = screen.getByTestId('label-picker-create-name');
    fireEvent.change(nameInput, { target: { value: 'Q4 Budget' } });
    fireEvent.click(screen.getByTestId('label-swatch-#16a766'));
    fireEvent.click(screen.getByTestId('label-picker-create-submit'));

    await waitFor(() => {
      expect(createSpy).toHaveBeenCalledWith({
        accountId: 'studio@woozy.example',
        name: 'Q4 Budget',
        colorHex: '#16a766',
      });
    });
    expect(
      await within(screen.getByTestId('reading-pane-label-bar')).findByText('Q4 Budget')
    ).toBeTruthy();

    // Esc closes picker without closing the open email
    fireEvent.keyDown(document, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByTestId('mail-label-picker')).toBeNull();
    });
    expect(screen.getByTestId('reading-pane')).toBeTruthy();

    client.dispose();
  });

  it('parses and matches label: and -label: queries in mailQuery.ts (1:1 with MailQuery.swift)', () => {
    const q1 = parseMailQuery('label:Clients');
    expect(q1.labels).toEqual(['Clients']);
    expect(q1.unsupported).toEqual([]);

    const q2 = parseMailQuery('label:"Tax 2026" -label:Receipts');
    expect(q2.labels).toEqual(['Tax 2026']);
    expect(q2.excludedLabels).toEqual(['Receipts']);
    expect(q2.unsupported).toEqual([]);

    const sampleRow: InboxRow = {
      id: 'studio@woozy.example/t1',
      account: {
        id: 'studio@woozy.example',
        email: 'studio@woozy.example',
        kind: 'gmail',
        label: 'Freelance',
        colorIndex: 0,
      },
      thread: {
        id: 't1',
        accountId: 'studio@woozy.example',
        key: 'studio@woozy.example/t1',
        subject: 'Annual return',
        messages: [
          {
            id: 'm1',
            threadId: 't1',
            from: { name: 'Accountant', email: 'cpa@example.com', displayName: 'Accountant' },
            to: [{ name: 'Alex', email: 'studio@woozy.example', displayName: 'Alex' }],
            cc: [],
            replyTo: [],
            subject: 'Annual return',
            date: '2026-12-10T10:00:00Z',
            bodyText: 'Attached is your return.',
            quotedText: null,
            snippet: 'Attached is your return.',
            isFromMe: false,
            isAutomated: false,
            hasHtml: false,
            attachments: [],
            listUnsubscribe: null,
            listUnsubscribePost: null,
          },
        ],
        isUnread: false,
        isBulk: false,
        isStarred: false,
        isImportant: false,
        isReplied: false,
        hasAttachments: false,
        lastDate: '2026-12-10T10:00:00Z',
        webUrl: null,
        labelIds: ['Label_tax', 'Label_clients'],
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

    const namesById = {
      'studio@woozy.example/Label_tax': 'Tax 2026',
      'studio@woozy.example/Label_clients': 'Clients',
      'studio@woozy.example/Label_receipts': 'Receipts',
    };

    expect(matchesMailQuery(sampleRow, parseMailQuery('label:Clients'), { labelNamesByID: namesById })).toBe(true);
    expect(matchesMailQuery(sampleRow, parseMailQuery('label:"Tax 2026"'), { labelNamesByID: namesById })).toBe(true);
    expect(matchesMailQuery(sampleRow, parseMailQuery('label:Tax-2026'), { labelNamesByID: namesById })).toBe(true);
    expect(matchesMailQuery(sampleRow, parseMailQuery('-label:Receipts'), { labelNamesByID: namesById })).toBe(true);
    expect(matchesMailQuery(sampleRow, parseMailQuery('-label:Clients'), { labelNamesByID: namesById })).toBe(false);
    expect(matchesMailQuery(sampleRow, parseMailQuery('label:Label_clients'))).toBe(true);
  });

  it('surfaces Labels… and Filter by label commands in CommandBar and L shortcut in ShortcutsSheet', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client, { showCommandBar: true, showShortcuts: true });

    const nadiaRow = await screen.findByTestId('inbox-row-studio@woozy.example/nadia');
    fireEvent.click(nadiaRow);

    // Search CommandBar for "label" -> shows both "Labels…" (L) and "Filter by label: Clients"
    const cmdInput = screen.getByTestId('command-bar-input');
    fireEvent.change(cmdInput, { target: { value: 'label' } });
    expect(await screen.findByText('Labels…')).toBeTruthy();
    expect(await screen.findByText('Filter by label: Clients')).toBeTruthy();

    // ShortcutsSheet lists L -> Labels with zero macOS glyphs
    const shortcutsModal = screen.getByTestId('shortcuts-sheet-modal');
    expect(within(shortcutsModal).getByText('Labels')).toBeTruthy();
    expect(shortcutsModal.textContent).not.toContain('⌘');
    expect(shortcutsModal.textContent).not.toContain('⌥');

    client.dispose();
  });

  it('renders MailLabelPill and MailLabelPicker cleanly across classic, noir, neubrutal, and riso themes and enforces zero macOS copy', () => {
    const sampleLabel: MailLabel = {
      id: 'Label_clients',
      accountId: 'studio@woozy.example',
      key: 'studio@woozy.example/Label_clients',
      name: 'Clients',
      colorHex: '#4986e7',
      kind: 'user',
      isLocalOnly: false,
    };

    expect(MAIL_LABEL_SWATCHES).toHaveLength(12);
    expect(validateLabelNameClient('Trash')).toMatch(/reserved mailbox folder/i);
    expect(validateLabelNameClient('INBOX')).toMatch(/reserved system label/i);
    expect(validateLabelNameClient('Clients')).toBeNull();

    const themes: ThemeId[] = ['classic', 'noir', 'neubrutal', 'riso'];
    for (const themeId of themes) {
      const client = createBridgeClient({ preferredMode: 'demo' });
      const { unmount } = render(
        <ThemeProvider initialThemeId={themeId} persist={false}>
          <AppProvider client={client}>
            <FloodPane>
              <MailLabelPill label={sampleLabel} removable onRemove={() => {}} />
            </FloodPane>
            <MailLabelPicker row={null} onClose={() => {}} />
          </AppProvider>
        </ThemeProvider>
      );
      expect(screen.getByTestId('mail-label-pill-Label_clients').textContent).toContain('Clients');
      unmount();
      client.dispose();
    }

    // Native Windows copy hygiene check across all newly created label files
    const mailDir = path.resolve(__dirname, '..');
    for (const file of [
      'labelPalette.ts',
      'MailLabelPill.tsx',
      'MailLabelsSection.tsx',
      'MailLabelPicker.tsx',
    ]) {
      const content = fs.readFileSync(path.join(mailDir, file), 'utf8');
      expect(content.startsWith('//')).toBe(true);
      expect(content).not.toContain('⌘');
      expect(content).not.toContain('⌥');
      expect(content).not.toContain('Finder');
      expect(content).not.toContain('Keychain Access');
    }
  });

  it('does not show a busy spinner on empty search results when no user label filter is active', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client);

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    fireEvent.keyDown(window, { key: '/' });
    const searchInput = await screen.findByTestId('inbox-search-input');
    fireEvent.change(searchInput, { target: { value: 'zzzz-no-match-9999' } });

    await waitFor(() => {
      expect(screen.getByText(/Nothing in your inbox matches/i)).toBeTruthy();
    });
    // EmptyState must NOT render a permanent Fetching spinner when activeUserLabelKey is null.
    expect(screen.queryByRole('status', { name: 'Fetching' })).toBeNull();

    client.dispose();
  });

  it('blocks background mail shortcuts behind open MailLabelPicker when focus moves to a checkbox and preserves concurrent toggles on surgical rollback', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const archiveSpy = vi.spyOn(client.mail, 'archive');
    renderMailWithClient(client);

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    await screen.findByTestId('reading-pane');
    await openPickerFromMore();
    expect(await screen.findByTestId('mail-label-picker')).toBeTruthy();

    // Move focus from the search input to a checkbox button inside the picker (`isTypingTarget` is false)
    const designOpt = screen.getByTestId('label-picker-option-Label_design');
    designOpt.focus();
    fireEvent.keyDown(designOpt, { key: 'e' });
    fireEvent.keyDown(designOpt, { key: 's' });
    fireEvent.keyDown(designOpt, { key: 'u' });
    expect(archiveSpy).not.toHaveBeenCalled();
    expect(screen.getByTestId('mail-label-picker')).toBeTruthy();

    // Rapid concurrent toggles: Design succeeds while Invoices fails -> surgical rollback keeps Design applied!
    let rejectInvoices!: (err: Error) => void;
    let resolveDesign!: (val: { threadKey: string; labelIds: string[] }) => void;
    const applySpy = vi
      .spyOn(client.mail, 'labelsApply')
      .mockImplementationOnce(
        () =>
          new Promise((resolve) => {
            resolveDesign = resolve;
          })
      )
      .mockImplementationOnce(
        () =>
          new Promise((_resolve, reject) => {
            rejectInvoices = reject;
          })
      );

    fireEvent.click(screen.getByTestId('label-picker-option-Label_design'));
    fireEvent.click(screen.getByTestId('label-picker-option-Label_invoices'));

    // Both optimistic pills appear immediately
    await waitFor(() => {
      expect(screen.getByTestId('reading-pane-label-pill-Label_design')).toBeTruthy();
      expect(screen.getByTestId('reading-pane-label-pill-Label_invoices')).toBeTruthy();
    });

    // Resolve Design, reject Invoices
    resolveDesign({
      threadKey: 'studio@woozy.example/nadia',
      labelIds: ['Label_clients', 'Label_design'],
    });
    rejectInvoices(new Error('Invoices update rejected'));

    expect(await screen.findByText('Invoices update rejected')).toBeTruthy();
    await waitFor(() => {
      expect(screen.queryByTestId('reading-pane-label-pill-Label_invoices')).toBeNull();
    });
    // Design MUST still be present (not clobbered by stale full-list rollback)
    expect(screen.getByTestId('reading-pane-label-pill-Label_design')).toBeTruthy();
    expect(applySpy).toHaveBeenCalledTimes(2);

    // Pressing 'l' while focus is on a picker button closes the picker cleanly
    designOpt.focus();
    fireEvent.keyDown(designOpt, { key: 'l' });
    await waitFor(() => {
      expect(screen.queryByTestId('mail-label-picker')).toBeNull();
    });

    client.dispose();
  });

  it('renders AI label suggestion chips with 1-click apply and dismiss (plus rollback on RPC failure) in ReadingPane MailLabelBar', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const dismissSpy = vi.spyOn(client.mail, 'labelsDismissSuggestion');
    renderMailWithClient(client);

    // 1. Open Nadia -> AI suggestion chip "+ Design" (78%) renders after Clients pill
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    await screen.findByTestId('reading-pane');

    const chip = await screen.findByTestId('reading-pane-suggested-label-Label_design');
    expect(chip.textContent).toContain('+ Design');
    const acceptBtn = screen.getByTestId('accept-suggested-label-Label_design');
    expect(acceptBtn.getAttribute('title')).toBe('Suggested by AI (78%) · Click to apply');

    // 1-click accept applies Design immediately and removes suggestion chip
    fireEvent.click(acceptBtn);
    await waitFor(() => {
      expect(screen.getByTestId('reading-pane-label-pill-Label_design')).toBeTruthy();
      expect(screen.queryByTestId('reading-pane-suggested-label-Label_design')).toBeNull();
    });
    expect(await screen.findByText(/Added “Design”/)).toBeTruthy();

    // 2. Open Maren (Fernhill) -> AI suggestion chip "+ Invoices" (68%) renders; test rollback then dismiss
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/fernhill'));
    expect(await screen.findByTestId('reading-pane-suggested-label-Label_invoices')).toBeTruthy();

    dismissSpy.mockRejectedValueOnce(new Error('Dismiss RPC failed'));
    fireEvent.click(screen.getByTestId('dismiss-suggested-label-Label_invoices'));
    expect(await screen.findByText('Dismiss RPC failed')).toBeTruthy();
    await waitFor(() => {
      expect(screen.getByTestId('reading-pane-suggested-label-Label_invoices')).toBeTruthy();
    });

    // Successful dismiss hides chip and calls labelsDismissSuggestion
    fireEvent.click(screen.getByTestId('dismiss-suggested-label-Label_invoices'));
    await waitFor(() => {
      expect(screen.queryByTestId('reading-pane-suggested-label-Label_invoices')).toBeNull();
    });
    expect(dismissSpy).toHaveBeenLastCalledWith({
      threadKey: 'studio@woozy.example/fernhill',
      labelId: 'Label_invoices',
    });

    client.dispose();
  });

  it('shows Suggested section with confidence % in MailLabelPicker when query is empty and hides it while searching', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    renderMailWithClient(client);

    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
    fireEvent.click(screen.getByTestId('inbox-row-studio@woozy.example/nadia'));
    await screen.findByTestId('reading-pane');

    await openPickerFromMore();
    const suggestedSection = await screen.findByTestId('label-picker-suggested-section');
    expect(within(suggestedSection).getByText('Suggested')).toBeTruthy();
    expect(within(suggestedSection).getByTestId('label-picker-suggested-pct-Label_design').textContent).toBe('78%');

    // Typing a search query hides the Suggested section
    const pickerSearch = screen.getByTestId('label-picker-search');
    fireEvent.change(pickerSearch, { target: { value: 'cli' } });
    expect(screen.queryByTestId('label-picker-suggested-section')).toBeNull();

    // Clearing the search query restores the Suggested section; clicking applies the label
    fireEvent.change(pickerSearch, { target: { value: '' } });
    const suggestedRow = await screen.findByTestId('label-picker-suggested-Label_design');
    fireEvent.click(suggestedRow);
    await waitFor(() => {
      expect(screen.getByTestId('reading-pane-label-pill-Label_design')).toBeTruthy();
      expect(screen.queryByTestId('label-picker-suggested-section')).toBeNull();
    });

    client.dispose();
  });

  it('lets AI add a label by a rule of your own, set and kept in Edit label', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const setAiRuleSpy = vi.spyOn(client.mail, 'labelsSetAiRule');
    renderMailWithClient(client);
    await screen.findByText('Nadia Okafor');
    await screen.findByTestId('mail-menu');

    pick('Labels', 'Edit label', 'Design');
    const card = await screen.findByRole('dialog', { name: 'Edit label' });
    const auto = within(card).getByLabelText('Let AI add this label') as HTMLInputElement;
    const rule = within(card).getByLabelText('What it is for') as HTMLInputElement;
    expect(auto.checked).toBe(false);
    expect(rule.value).toBe('');
    fireEvent.click(auto);
    fireEvent.change(rule, { target: { value: 'Brand proofs and campaign visual assets' } });
    fireEvent.click(within(card).getByRole('button', { name: 'Save' }));
    await waitFor(() => {
      expect(setAiRuleSpy).toHaveBeenCalledWith({
        accountId: 'studio@woozy.example',
        labelId: 'Label_design',
        autoApply: true,
        aiRule: 'Brand proofs and campaign visual assets',
      });
    });
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Edit label' })).toBeNull());

    // Opening it again shows what was saved
    pick('Labels', 'Edit label', 'Design');
    const again = await screen.findByRole('dialog', { name: 'Edit label' });
    expect((within(again).getByLabelText('Let AI add this label') as HTMLInputElement).checked).toBe(true);
    expect((within(again).getByLabelText('What it is for') as HTMLInputElement).value).toBe('Brand proofs and campaign visual assets');

    client.dispose();
  });
});
