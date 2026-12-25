// Tests for "Anything left?": its honest words, the three lists on screen, letting go with Undo, a failed look, and that nothing is sent or archived by it.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient, createBridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
import type { LooseEndsResponse, MailAccount } from '../../../types/models';
import { MailMenu } from '../../unfold/MailMenu';
import { MailScreen, noReplyWords } from '../index';
import { buildLeftHead, leftSummary, listNames } from '../looseEnds';

const ACCOUNTS = [
  { id: 'a', label: 'Personal' },
  { id: 'b', label: 'Careers' },
] as MailAccount[];

function check(over: Partial<LooseEndsResponse> = {}): LooseEndsResponse {
  return {
    owed: [],
    silent: [],
    drafts: [],
    checked: ['a', 'b'],
    problems: {},
    cutShort: [],
    draftsUnread: [],
    lookedAt: '2026-12-25T00:00:00Z',
    days: 60,
    limit: 100,
    ...over,
  };
}

function head(over: Partial<Parameters<typeof buildLeftHead>[0]> = {}): ReturnType<typeof buildLeftHead> {
  return buildLeftHead({
    check: check(),
    failure: null,
    looking: false,
    accounts: ACCOUNTS,
    accountFilter: null,
    owed: 0,
    silent: 0,
    drafts: 0,
    ...over,
  });
}

async function pickList(name: string): Promise<void> {
  fireEvent.click(screen.getByTestId('mail-menu'));
  fireEvent.click(await screen.findByRole('menuitemradio', { name }));
}

/** The line an email's sender is on. */
async function lineOf(sender: string): Promise<HTMLElement> {
  return (await screen.findByText(sender)).closest('.unfold-band') as HTMLElement;
}

async function openLeft(client: BridgeClient): Promise<void> {
  render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={client}>
        <MailMenu />
        <MailScreen initialWidth={1320} />
      </AppProvider>
    </ThemeProvider>
  );
  await screen.findByText('Nadia Okafor');
  await pickList('Anything left?');
  await screen.findByTestId('left-head');
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('"Anything left?" words', () => {
  it('counts what is open in plain words', () => {
    expect(leftSummary(2, 5, 1, true)).toBe("2 waiting on you, 5 haven't replied, 1 unsent draft.");
    expect(leftSummary(0, 1, 2, true)).toBe("1 hasn't replied, 2 unsent drafts.");
    expect(listNames(['Personal', 'Uni', 'Careers'])).toBe('Personal, Uni and Careers');
  });

  it('says how long it has been quiet', () => {
    const now = new Date('2026-12-25T00:00:00Z');
    expect(noReplyWords(null, now)).toBe('No reply yet.');
    expect(noReplyWords({ since: '2026-12-24T00:00:00Z' }, now)).toBe('No reply in a day.');
    expect(noReplyWords({ since: '2026-12-19T00:00:00Z' }, now)).toBe('No reply in 6 days.');
    expect(noReplyWords({ since: '2026-12-04T00:00:00Z' }, now)).toBe('No reply in 3 weeks.');
  });

  it('says "Nothing left." only when every mailbox was read whole', () => {
    expect(head()).toMatchObject({
      title: 'Nothing left.',
      detail: 'Checked Personal and Careers, the last 60 days.',
      tryAgain: false,
    });
    const partial = head({ check: check({ checked: ['a'], problems: { b: 'Signed out' } }) });
    expect(partial.title).toBe('Nothing left in what could be checked.');
    expect(partial.detail).toContain("Couldn't check all of Careers, so this may be missing some.");
    expect(partial.tryAgain).toBe(true);
    expect(head({ check: check({ cutShort: ['b'] }) }).title).not.toBe('Nothing left.');
    expect(head({ check: check({ draftsUnread: ['b'] }) }).detail).toContain("Drafts saved in Careers aren't checked.");
    expect(head({ failure: 'Offline' }).title).not.toBe('Nothing left.');
  });

  it('never claims an answer before the first look is back, or when nothing answered', () => {
    expect(head({ check: check({ lookedAt: null, checked: [] }), looking: true })).toMatchObject({
      title: 'Checking Personal and Careers',
      busy: true,
    });
    expect(head({ check: null, failure: 'Offline' })).toMatchObject({
      title: "Couldn't check your mail.",
      detail: 'Offline',
      tryAgain: true,
    });
    expect(head({ check: check({ checked: [], problems: { a: 'Signed out' } }) }).title).toBe(
      "Couldn't check your mail."
    );
  });

  it('talks only about the account on show', () => {
    const one = head({
      accountFilter: 'a',
      check: check({ checked: ['a'], problems: { b: 'Signed out' } }),
    });
    expect(one).toMatchObject({ title: 'Nothing left.', detail: 'Checked Personal, the last 60 days.' });
  });
});

describe('"Anything left?" on screen', () => {
  it('lists who is waiting, who has not replied and unsent drafts, and changes nothing by itself', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const rpc = vi.spyOn(client, 'rpc');
    await openLeft(client);

    expect(await screen.findByText('To Jonah')).toBeTruthy();
    expect(screen.getAllByRole('button', { name: /Waiting on you/ }).length).toBeGreaterThan(0);
    expect(screen.getByText('No reply in 6 days')).toBeTruthy();
    expect(screen.getByText('Quote for the Tidepool store page')).toBeTruthy();
    expect(screen.getByRole('button', { name: /Open in Gmail/ })).toBeTruthy();
    expect(screen.getByTestId('left-head').textContent).toMatch(/waiting on you.*haven't replied.*Checked /);
    // A reply already scheduled is dealt with.
    expect(screen.queryByText('Maren Holt')).toBeNull();

    const called = rpc.mock.calls.map(([method]) => String(method));
    expect(called).toContain('mail.looseEnds');
    expect(called.filter((m) => /send|archive|setLetGo|markHandled|clearFollowUp|makeTask/i.test(m))).toEqual([]);
  });

  it('Done waiting takes a silent thread off, and Undo puts it back', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    await openLeft(client);
    const line = await lineOf('To Jonah');
    fireEvent.contextMenu(line);
    const menu = await screen.findByRole('menu');
    // Only in Sent, so there is nothing to archive or snooze.
    expect(within(menu).queryByRole('menuitem', { name: 'Archive' })).toBeNull();
    expect(within(menu).queryByRole('menuitem', { name: 'Snooze' })).toBeNull();
    fireEvent.click(within(menu).getByRole('menuitem', { name: 'Done waiting' }));
    await waitFor(() => expect(screen.queryByText('To Jonah')).toBeNull());
    fireEvent.click(await screen.findByRole('button', { name: 'Undo' }));
    expect(await screen.findByText('To Jonah')).toBeTruthy();
  });

  it('No reply needed marks an email under Needs you handled, and Undo brings it back', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const handled = vi.spyOn(client.mail, 'markHandled');
    await openLeft(client);
    fireEvent.click(within(await lineOf('Nadia Okafor')).getByText('No reply needed'));
    await waitFor(() => expect(screen.queryByText('Nadia Okafor')).toBeNull());
    expect(handled).toHaveBeenCalledWith(expect.any(String), true);
    fireEvent.click(await screen.findByRole('button', { name: 'Undo' }));
    expect(await screen.findByText('Nadia Okafor')).toBeTruthy();
  });

  it('Not needed takes a mailbox draft off the list and leaves the draft alone', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const letGo = vi.spyOn(client.mail, 'setLetGo');
    await openLeft(client);
    await screen.findByText('Quote for the Tidepool store page');
    fireEvent.click(screen.getByRole('button', { name: 'Not needed' }));
    await waitFor(() => expect(screen.queryByText('Quote for the Tidepool store page')).toBeNull());
    expect(letGo).toHaveBeenCalledTimes(1);
    expect(await screen.findByText('Off this list. The draft is still in your mailbox')).toBeTruthy();
  });

  it('lets go of an open one from its actions, which closes it', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const letGo = vi.spyOn(client.mail, 'setLetGo');
    await openLeft(client);
    fireEvent.click(within(await lineOf('To Jonah')).getByRole('button', { name: /To Jonah/ }));
    const actions = await screen.findByRole('group', { name: 'Actions' });
    expect(within(actions).queryByRole('button', { name: 'Archive' })).toBeNull();
    fireEvent.click(within(actions).getByRole('button', { name: 'Done waiting' }));
    await waitFor(() => expect(screen.queryByText('To Jonah')).toBeNull());
    expect(letGo).toHaveBeenCalledWith(expect.any(String), true);
    expect(screen.queryByRole('group', { name: 'Actions' })).toBeNull();
  });

  it('says so when the look fails, and Try again looks again', async () => {
    const client = createBridgeClient({ preferredMode: 'demo' });
    const real = client.mail.looseEnds;
    let fail = true;
    vi.spyOn(client.mail, 'looseEnds').mockImplementation((look) =>
      look && fail ? Promise.reject(new Error('The connection dropped.')) : real(look)
    );
    await openLeft(client);
    expect(await screen.findByText("Couldn't check your mail.")).toBeTruthy();
    expect(screen.getByText('The connection dropped.')).toBeTruthy();
    expect(screen.queryByText('Nothing left.')).toBeNull();
    fail = false;
    fireEvent.click(screen.getByRole('button', { name: 'Try again' }));
    expect(await screen.findByText('To Jonah')).toBeTruthy();
  });
});
