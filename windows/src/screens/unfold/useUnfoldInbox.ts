// Everything the mail list shows, worked out in one place: the rows in their groups, searching here and in all mail, trouble worth saying, and the words for an empty list.
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useApp } from '../../state/AppContext';
import type { InboxRow, MailLabel, ScheduledSend } from '../../types/models';
import { sameAllDown } from '../../utils/keepUnchanged';
import { getV14Prefs } from '../compose/v14WritingBridge';
import type { VisibleInbox } from '../mail/InboxPane';
import { buildLeftHead, type LeftDraft } from '../mail/looseEnds';
import { resolveLabelsForRow } from '../mail/labelPalette';
import {
  buildAccountStatusBanners,
  formatLastCheckedFooter,
  getFreshBrief,
  getRowImportance,
  groupLeftRows,
  is24HourClock,
  isPromoAutoFoldedRow,
  NO_ACCOUNTS_ERROR_KEY,
  rowPrimaryAddress,
} from '../mail/mailHelpers';
import {
  buildScopedRemoteSearchQuery,
  isMailQueryEmpty,
  matchesMailQuery,
  parseMailQuery,
} from '../mail/mailQuery';
import { FILTER_WORDS } from './MailMenu';
import type { UnfoldLeft } from './UnfoldLeft';
import {
  dueFollowUp,
  groupUnfoldRows,
  holdOpenRow,
  type LineKind,
  type LineState,
  type UnfoldGroups,
} from './unfoldWords';

export interface TroubleItem {
  readonly key: string;
  readonly testId?: string;
  readonly tone: 'amber' | 'red';
  readonly text: string;
  readonly actionTitle?: string;
  readonly onAction?: () => void;
}

export interface UnfoldInbox {
  readonly now: Date;
  readonly is24: boolean;
  readonly groups: UnfoldGroups;
  /** "Anything left?": its first line and the unsent drafts. Null in any other list. */
  readonly left: UnfoldLeft | null;
  /** What all mail holds for the words being searched, above the list's own matches. */
  readonly allMail: { readonly state: 'idle' | 'looking' | 'done'; readonly rows: readonly InboxRow[]; readonly search: () => void };
  /** Every row the keyboard moves through, top to bottom. */
  readonly visible: VisibleInbox;
  readonly bulkShown: boolean;
  readonly toggleBulk: () => void;
  readonly trouble: readonly TroubleItem[];
  readonly searching: boolean;
  readonly searchPrompt: string;
  readonly clearSearch: () => void;
  readonly firstSync: boolean;
  readonly needsAccount: boolean;
  readonly empty: { readonly words: string; readonly busy: boolean } | null;
  readonly footer: { readonly words: string; readonly late: boolean } | null;
  readonly isArchived: (row: InboxRow) => boolean;
  /** False for mail "Anything left?" found in Sent or past the inbox's newest: there is nothing here to archive or snooze. */
  readonly inReach: (row: InboxRow) => boolean;
  readonly lineState: (row: InboxRow, kind: LineKind) => LineState;
  readonly scheduledFor: (threadKey: string) => ScheduledSend | null;
}

const NONE: UnfoldGroups = { owed: [], silent: [], noReply: [], need: [], unread: [], fyi: [], bulk: [] };

function keepRows(now: UnfoldGroups, before: UnfoldGroups): UnfoldGroups {
  const drawn = new Map(Object.values(before).flatMap((rows: readonly InboxRow[]) => rows.map((r) => [r.id, r] as const)));
  const keep = (rows: readonly InboxRow[]): InboxRow[] =>
    rows.map((r) => {
      const old = drawn.get(r.id);
      return old && sameAllDown(old, r) ? old : r;
    });
  return {
    owed: keep(now.owed),
    silent: keep(now.silent),
    noReply: keep(now.noReply),
    need: keep(now.need),
    unread: keep(now.unread),
    fyi: keep(now.fyi),
    bulk: keep(now.bulk),
  };
}

function newestFirst(a: InboxRow, b: InboxRow): number {
  return Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate);
}

export function useUnfoldInbox(): UnfoldInbox {
  const app = useApp();
  const {
    bridge,
    accounts,
    accountErrors,
    engineStatus,
    status,
    lastMailSync,
    olderNotFetched,
    mailRows,
    snoozedRows,
    archivedRows,
    filteredMailRows,
    followUps,
    openThreadKey,
    mailFilter,
    accountFilter,
    searchQuery,
    setSearchQuery,
    setSearchOpen,
    remoteSearchRows,
    isSearchingRemote,
    searchAllMail,
    clearRemoteSearch,
    bulkFolded,
    toggleBulkFold,
    setVisibleBulkKeys,
    predrafts,
    parkedDrafts,
    scheduledSends,
    openSettings,
    pushToast,
    preferences,
    isBootstrapping,
    userLabels,
    activeUserLabelKey,
    userLabelRows,
    loadingUserLabelKey,
    looseEnds,
    looseEndsLooking,
    looseEndsFailure,
    lookForLeft,
    draftNotNeeded,
    composeDraft,
  } = app;

  const v14 = getV14Prefs(preferences);
  const smartAutoSort = v14.smartAutoSort ?? true;
  const promoAutoFold = v14.promoAutoFold ?? true;
  const is24 = is24HourClock(preferences);
  const query = searchQuery.trim();
  const searching = query.length > 0;

  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, []);

  // MARK: All mail

  const [streaming, setStreaming] = useState<InboxRow[] | null>(null);
  const [partialErrors, setPartialErrors] = useState<Record<string, string>>({});
  const [isStreaming, setIsStreaming] = useState(false);
  const searchId = useRef<string | null>(null);

  useEffect(
    () =>
      bridge.on('mail.searchBatch', (ev) => {
        if (!searchId.current || ev.searchId !== searchId.current) return;
        if (Array.isArray(ev.rows) && ev.rows.length > 0) {
          setStreaming((prev) => {
            const byId = new Map((prev ?? []).map((r) => [r.id, r]));
            for (const r of ev.rows) byId.set(r.id, r);
            return [...byId.values()];
          });
        }
        if (ev.done) setIsStreaming(false);
      }),
    [bridge]
  );

  const searchAll = useCallback(async () => {
    if (!query || mailFilter === 'scheduled') return;
    const scoped = buildScopedRemoteSearchQuery(query, mailFilter);
    const id = `search-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
    searchId.current = id;
    setStreaming([]);
    setPartialErrors({});
    setIsStreaming(true);
    try {
      const res = await bridge.mail.search(scoped, { limit: 40, progressive: true, searchId: id });
      if (searchId.current !== id) return;
      setStreaming(res.rows);
      setPartialErrors(res.partialErrors ?? {});
    } catch {
      if (searchId.current === id) {
        setStreaming(null);
        await searchAllMail(scoped);
      }
    } finally {
      if (searchId.current === id) setIsStreaming(false);
    }
  }, [query, mailFilter, bridge.mail, searchAllMail]);

  // New words or another filter: what came back for the old ones no longer belongs here.
  useLayoutEffect(() => {
    searchId.current = null;
    setStreaming(null);
    setPartialErrors({});
    setIsStreaming(false);
    clearRemoteSearch();
  }, [searchQuery, mailFilter, clearRemoteSearch]);

  useEffect(() => {
    if (query.length < 3 || mailFilter === 'scheduled') return;
    const timer = setTimeout(() => void searchAll(), 500);
    return () => clearTimeout(timer);
  }, [query, mailFilter, searchAll]);

  const clearSearch = useCallback(() => {
    setSearchQuery('');
    clearRemoteSearch();
    setStreaming(null);
    setSearchOpen(false);
  }, [setSearchQuery, clearRemoteSearch, setSearchOpen]);

  // MARK: The list's own rows

  const parsed = useMemo(() => parseMailQuery(searchQuery), [searchQuery]);
  const labelNamesByID = useMemo(() => {
    const names: Record<string, string> = {};
    for (const l of userLabels) {
      names[l.key] = l.name;
      if (!names[l.id]) names[l.id] = l.name;
    }
    return names;
  }, [userLabels]);
  const label: MailLabel | null = activeUserLabelKey ? userLabels.find((l) => l.key === activeUserLabelKey) ?? null : null;

  const labelRows = useMemo<InboxRow[] | null>(() => {
    if (!label) return null;
    const byId = new Map((userLabelRows[label.key] ?? []).map((r) => [r.id, r]));
    // What this PC holds is newer than the label's own list.
    for (const r of [...mailRows, ...snoozedRows, ...archivedRows]) {
      if (r.account.id === label.accountId && (r.thread.labelIds ?? []).includes(label.id)) byId.set(r.id, r);
      else byId.delete(r.id);
    }
    return [...byId.values()].filter((r) => !accountFilter || r.account.id === accountFilter).sort(newestFirst);
  }, [label, userLabelRows, mailRows, snoozedRows, archivedRows, accountFilter]);

  const filterRows = useMemo<InboxRow[]>(() => {
    const pick = (): readonly InboxRow[] => {
      switch (mailFilter) {
        case 'snoozed':
          return snoozedRows;
        case 'archived':
          return archivedRows;
        case 'left':
          return [...(looseEnds?.owed ?? []), ...(looseEnds?.silent ?? [])];
        case 'needsYou':
          return mailRows.filter(
            (r) =>
              !(r.thread.isBulk && !r.thread.isStarred) &&
              !isPromoAutoFoldedRow(r, promoAutoFold) &&
              !r.thread.isReplied &&
              !r.isHandled &&
              getFreshBrief(r)?.kind === 'needsYou'
          );
        case 'unread':
          // The open one stays where it is though opening it marked it read.
          return mailRows.filter((r) => r.thread.isUnread || r.id === openThreadKey);
        case 'important':
          return mailRows.filter((r) => r.thread.isImportant || getRowImportance(r) === 'high');
        case 'starred':
          return mailRows.filter((r) => r.thread.isStarred);
        case 'sent':
          return mailRows.filter((r) => r.thread.isReplied || r.thread.messages.some((m) => m.isFromMe));
        default:
          return mailRows;
      }
    };
    return pick().filter((r) => !accountFilter || r.account.id === accountFilter);
  }, [mailFilter, snoozedRows, archivedRows, looseEnds, mailRows, accountFilter, promoAutoFold, openThreadKey]);

  const rows = useMemo<readonly InboxRow[]>(() => {
    const operators = parsed.hasOperators && !isMailQueryEmpty(parsed);
    if (labelRows) {
      if (!query) return labelRows;
      if (operators) return labelRows.filter((r) => matchesMailQuery(r, parsed, { inInbox: null, now, labelNamesByID }));
      const words = query.toLowerCase().split(/\s+/);
      return labelRows.filter((r) => {
        const text = `${r.thread.subject} ${r.brief?.ask ?? ''} ${r.thread.messages
          .map((m) => `${m.from.displayName} ${m.from.email} ${m.snippet}`)
          .join(' ')}`.toLowerCase();
        return words.every((w) => text.includes(w));
      });
    }
    if (query && operators) {
      const inInbox = mailFilter === 'left' ? null : mailFilter !== 'archived' && mailFilter !== 'sent';
      return filterRows.filter((r) => matchesMailQuery(r, parsed, { inInbox, now, labelNamesByID }));
    }
    return !query && (mailFilter === 'needsYou' || mailFilter === 'unread') ? filterRows : filteredMailRows;
  }, [labelRows, filterRows, filteredMailRows, parsed, query, mailFilter, now, labelNamesByID]);

  const showsLeft = mailFilter === 'left' && !label;
  const grouped = !label && (mailFilter === 'all' || mailFilter === 'unread' || mailFilter === 'needsYou');
  const latestGroups = useMemo<UnfoldGroups>(() => {
    if (mailFilter === 'scheduled') return NONE;
    if (showsLeft) return { ...NONE, ...groupLeftRows(rows, new Set((looseEnds?.owed ?? []).map((r) => r.id))) };
    return grouped ? groupUnfoldRows(rows, { followUps, now, smartAutoSort, promoAutoFold }) : { ...NONE, fyi: [...rows] };
  }, [mailFilter, showsLeft, looseEnds, grouped, rows, followUps, now, smartAutoSort, promoAutoFold]);
  // The open email stays where it was opened, whatever it has become since; it finds its new place once it closes.
  const shown = useRef<{ list: string; groups: UnfoldGroups } | null>(null);
  const list = `${mailFilter}|${activeUserLabelKey ?? ''}|${accountFilter ?? ''}|${query}`;
  const groups = useMemo<UnfoldGroups>(() => {
    const last = shown.current;
    if (!last) return latestGroups;
    // Every refresh brings each row back as a new object. One that says the same stays as it was, so its line is not drawn again.
    const kept = keepRows(latestGroups, last.groups);
    return openThreadKey && last.list === list && !showsLeft ? holdOpenRow(kept, openThreadKey, last.groups) : kept;
  }, [latestGroups, openThreadKey, list, showsLeft]);
  useLayoutEffect(() => {
    shown.current = { list, groups };
  }, [list, groups]);

  // MARK: Anything left?

  // Unsent writing: here first, then the mailboxes'. A reply left on an email already listed is marked on its line instead.
  const leftDrafts = useMemo<LeftDraft[]>(() => {
    if (!showsLeft) return [];
    const mine = (id: string): boolean => !accountFilter || id === accountFilter;
    const listed = new Set([...(looseEnds?.owed ?? []), ...(looseEnds?.silent ?? [])].map((r) => r.id));
    const out: LeftDraft[] = [];
    const to = composeDraft.to.trim();
    const subject = composeDraft.subject.trim();
    if ((to || subject || composeDraft.body.trim() || composeDraft.files.length > 0) && mine(composeDraft.accountId)) {
      out.push({ kind: 'newEmail', id: 'new-email', name: to ? `To ${to}` : 'New email', subject: subject || 'No subject' });
    }
    for (const key of Object.keys(parkedDrafts)) {
      if (listed.has(key) || scheduledSends.some((s) => s.threadKey === key)) continue;
      const row = [...mailRows, ...snoozedRows, ...archivedRows].find((r) => r.id === key);
      if (!row || !mine(row.account.id)) continue;
      out.push({
        kind: 'reply',
        id: `reply-${key}`,
        name: `To ${rowPrimaryAddress(row).displayName}`,
        subject: row.thread.subject || 'No subject',
        row,
      });
    }
    for (const draft of looseEnds?.drafts ?? []) {
      if (!mine(draft.accountId)) continue;
      out.push({
        kind: 'mailbox',
        id: draft.id,
        name: draft.to.length > 0 ? `To ${draft.to.join(', ')}` : 'To no one yet',
        subject: draft.subject || 'No subject',
        draft,
        account: accounts.find((a) => a.id === draft.accountId) ?? null,
      });
    }
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    return out.filter((d) => words.every((w) => `${d.name} ${d.subject}`.toLowerCase().includes(w)));
  }, [showsLeft, accountFilter, looseEnds, composeDraft, parkedDrafts, scheduledSends, mailRows, snoozedRows, archivedRows, accounts, query]);

  const left: UnfoldLeft | null = showsLeft
    ? {
        head: buildLeftHead({
          check: looseEnds,
          failure: looseEndsFailure,
          looking: looseEndsLooking,
          accounts,
          accountFilter,
          owed: groups.owed.length,
          silent: groups.silent.length,
          drafts: leftDrafts.length,
        }),
        looking: looseEndsLooking,
        tryAgain: () => void lookForLeft(true),
        drafts: leftDrafts,
        notNeeded: (id) => void draftNotNeeded(id),
      }
    : null;

  // A match inside the fold shows by itself, without changing how the fold is kept.
  const [matchesFolded, setMatchesFolded] = useState(false);
  useLayoutEffect(() => setMatchesFolded(false), [searchQuery, mailFilter, accountFilter, activeUserLabelKey]);
  const bulkShown = searching ? !matchesFolded : !bulkFolded;
  const toggleBulk = searching ? () => setMatchesFolded((on) => !on) : toggleBulkFold;

  const remote = streaming ?? remoteSearchRows;
  const allMailRows = useMemo(() => {
    if (!searching || !remote) return [];
    const here = new Set(rows.map((r) => r.id));
    return remote.filter(
      (r) =>
        !here.has(r.id) &&
        (!accountFilter || r.account.id === accountFilter) &&
        (!label || (r.account.id === label.accountId && r.thread.labelIds?.includes(label.id)))
    );
  }, [searching, remote, rows, accountFilter, label]);
  const looking = isStreaming || isSearchingRemote;

  const ordered = useMemo(
    () => [
      ...allMailRows,
      ...groups.owed,
      ...groups.silent,
      ...groups.noReply,
      ...groups.need,
      ...groups.unread,
      ...groups.fyi,
      ...(bulkShown ? groups.bulk : []),
    ],
    [allMailRows, groups, bulkShown]
  );
  const account = accountFilter ? accounts.find((a) => a.id === accountFilter) : undefined;
  const scope = searching ? 'Search results' : label?.name ?? (mailFilter !== 'all' ? FILTER_WORDS[mailFilter] : account?.label) ?? null;
  const visible = useMemo<VisibleInbox>(() => ({ rows: ordered, scope, searching: looking }), [ordered, scope, looking]);

  // The command bar's "Archive all" acts on exactly the rows shown in the fold.
  useLayoutEffect(() => {
    setVisibleBulkKeys(new Set(groups.bulk.map((r) => r.id)));
    return () => setVisibleBulkKeys(null);
  }, [groups.bulk, setVisibleBulkKeys]);

  // MARK: What is said

  const needsAccount = !isBootstrapping && accounts.length === 0 && (status.mode === 'live' || Boolean(accountErrors[NO_ACCOUNTS_ERROR_KEY]));
  const firstSync = isBootstrapping && mailRows.length === 0;

  const trouble = useMemo<TroubleItem[]>(() => {
    const items: TroubleItem[] = [];
    if (status.isOffline) items.push({ key: 'offline', tone: 'amber', text: 'Offline. Showing saved mail.' });
    for (const item of buildAccountStatusBanners({ accountErrors, accounts, isBootstrapping, statusMode: status.mode })) {
      items.push({
        key: item.key,
        testId: item.key === NO_ACCOUNTS_ERROR_KEY ? 'no-account-banner' : `account-error-banner-${item.key}`,
        tone: item.tone,
        text: item.text,
        actionTitle: item.actionTitle,
        onAction: () => openSettings('accounts'),
      });
    }
    if (engineStatus.state === 'signedOut') {
      const fix = engineStatus.fix;
      items.push({
        key: 'engine',
        tone: 'amber',
        text: 'Sign-in is needed before new emails get a brief. Your mail still works.',
        actionTitle: fix ? 'Copy sign-in command' : 'Fix AI',
        onAction: () => {
          if (fix && navigator.clipboard?.writeText) {
            void navigator.clipboard.writeText(fix);
            pushToast({ text: `Copied "${fix}"`, tone: 'done' });
          } else openSettings('ai');
        },
      });
    } else if (engineStatus.state === 'missing' || engineStatus.state === 'failing') {
      items.push({
        key: 'engine',
        tone: 'amber',
        text:
          engineStatus.state === 'missing'
            ? 'No AI provider connected yet. Plain mail works as usual.'
            : engineStatus.message || 'AI briefs are unavailable right now.',
        actionTitle: 'Fix AI',
        onAction: () => openSettings('ai'),
      });
    }
    const failed = Object.keys(partialErrors);
    if (failed.length > 0) items.push({ key: 'search', tone: 'amber', text: `Couldn't search ${failed.join(', ')}.` });
    return items;
  }, [status.isOffline, status.mode, accountErrors, accounts, isBootstrapping, engineStatus, partialErrors, openSettings, pushToast]);

  const empty = useMemo(() => {
    if (mailFilter === 'scheduled' || rows.length > 0) return null;
    if (label) {
      if (loadingUserLabelKey === label.key) return { words: `Getting ${label.name}`, busy: true };
      return { words: searching ? `Nothing in ${label.name} matches “${query}”` : `Nothing labelled “${label.name}”`, busy: false };
    }
    // "Anything left?" says so in its own first line, but for a search that finds nothing.
    if (showsLeft && (!searching || leftDrafts.length > 0)) return null;
    if (searching) {
      const where =
        mailFilter === 'all' || mailFilter === 'unread'
          ? 'in your inbox'
          : mailFilter === 'left'
            ? 'left'
            : FILTER_WORDS[mailFilter].toLowerCase();
      return { words: `Nothing ${where} matches “${query}”`, busy: false };
    }
    const words = {
      all: 'All clear',
      left: 'Nothing left',
      needsYou: 'Nobody is waiting on you',
      unread: 'Nothing unread',
      important: 'Nothing is marked important in Gmail',
      starred: 'Nothing starred',
      snoozed: 'Nothing snoozed',
      sent: 'Nothing sent in the last 60 days',
      archived: 'Nothing archived',
    }[mailFilter];
    return { words, busy: false };
  }, [mailFilter, rows.length, label, loadingUserLabelKey, showsLeft, leftDrafts.length, searching, query]);

  const footer = useMemo(() => {
    const checked = formatLastCheckedFooter(lastMailSync, now, is24);
    const sample = status.mode === 'demo';
    const late = Boolean(checked?.isStale);
    const waiting = groups.unread.filter((r) => !r.thread.isReplied).length;
    if (!sample && !late && olderNotFetched === 0 && waiting === 0) return null;
    const parts = [
      sample ? 'Sample data' : null,
      waiting > 0 && !sample ? `Sorting ${waiting} new ${waiting === 1 ? 'email' : 'emails'}` : null,
      olderNotFetched > 0 ? `${olderNotFetched} older in the mailbox not shown` : null,
      status.isOffline || !checked ? null : checked.text.replace(/^Last checked/, 'checked'),
    ].filter(Boolean);
    return parts.length > 0 ? { words: parts.join(', ').replace(/^checked/, 'Checked'), late } : null;
  }, [lastMailSync, now, is24, status.mode, status.isOffline, olderNotFetched, groups.unread]);

  // MARK: One line

  const inboxKeys = useMemo(() => new Set(mailRows.map((r) => r.id)), [mailRows]);
  const archivedKeys = useMemo(() => new Set(archivedRows.map((r) => r.id)), [archivedRows]);
  const isArchived = useCallback(
    (row: InboxRow) => !inboxKeys.has(row.id) && archivedKeys.has(row.id),
    [inboxKeys, archivedKeys]
  );
  const inReach = useCallback((row: InboxRow) => mailFilter !== 'left' || inboxKeys.has(row.id), [mailFilter, inboxKeys]);
  const scheduledFor = useCallback(
    (threadKey: string) => scheduledSends.find((s) => s.threadKey === threadKey) ?? null,
    [scheduledSends]
  );
  const lineState = useCallback(
    (row: InboxRow, kind: LineKind): LineState => {
      const kept = Boolean(parkedDrafts[row.id]);
      return {
        kind,
        open: openThreadKey === row.id,
        // "Anything left?" says since when itself; its time is the check's, a moment ahead of this clock.
        followUp: showsLeft ? row.followUp ?? null : dueFollowUp(row, followUps, now),
        scheduled: scheduledFor(row.id),
        hasDraft: kept,
        hasPredraft: !kept && Boolean(predrafts[row.id]),
        labels: resolveLabelsForRow(row, userLabels).map((l) => l.name),
        filter: mailFilter,
        now,
        is24,
      };
    },
    [openThreadKey, showsLeft, followUps, now, scheduledFor, parkedDrafts, predrafts, userLabels, mailFilter, is24]
  );

  return {
    now,
    is24,
    groups,
    left,
    allMail: { state: looking ? 'looking' : remote ? 'done' : 'idle', rows: allMailRows, search: () => void searchAll() },
    visible,
    bulkShown,
    toggleBulk,
    trouble,
    searching,
    searchPrompt:
      mailFilter === 'all' || mailFilter === 'unread'
        ? 'Search inbox'
        : mailFilter === 'left'
          ? "Search what's left"
          : `Search ${FILTER_WORDS[mailFilter].toLowerCase()}`,
    clearSearch,
    firstSync,
    needsAccount,
    empty,
    footer,
    isArchived,
    inReach,
    lineState,
    scheduledFor,
  };
}
