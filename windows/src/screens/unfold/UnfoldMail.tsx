// Mail as Unfold draws it: one list of full-width lines, big for what needs you and small for what is just for reading, where the open email unfolds in its own place and every other line stays put.
import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { Banner, EmptyState, InfoCard, MailButton, ProgressDot, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss } from '../../theme/contrast';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import type { InboxRow } from '../../types/models';
import { AIHealthAlertBanner } from '../compose/AIHealthAlertBanner';
import { ScheduledListView } from '../compose/ScheduledListView';
import type { AIHealthAlert } from '../compose/v14WritingBridge';
import { openExternalUrlSafely } from '../mail/mailHelpers';
import { ReadingPane } from '../mail/ReadingPane';
import { HoldPlace } from './HoldPlace';
import { useSteadyActions, type AnswerPick, type MailActions } from './mailActions';
import { StackedActions } from './UnfoldActions';
import { UnfoldBand } from './UnfoldBand';
import { LeftDraftLine, LeftHeadLine } from './UnfoldLeft';
import { Chevron, PlainLine, UnfoldLine, useColumns, useNoteStyle } from './UnfoldKit';
import { headlineStyle, pageFill, UNFOLD, wordsStyle } from './unfoldStyle';
import { lineHeadline, type LineKind } from './unfoldWords';
import type { UnfoldInbox } from './useUnfoldInbox';

export interface UnfoldMailProps {
  readonly inbox: UnfoldInbox;
  readonly act: MailActions;
  readonly openRow: InboxRow | null;
  readonly nextUnread: InboxRow | null;
  readonly pick: AnswerPick | null;
  /** The keys moved the pick to a line, so it is marked. */
  readonly cursorShown: boolean;
  readonly searchFocusTick: number;
  readonly aiHealthAlert?: AIHealthAlert | null;
}

/** Moves the focus without its ring, where the line itself is already marked. Leaving the line gives the ring back. */
function quietFocus(el: HTMLElement): void {
  el.dataset.quiet = 'true';
  el.addEventListener('blur', () => delete el.dataset.quiet, { once: true });
  el.focus({ preventScroll: true });
}

/** Searching is a line like the rest: what is being looked for, in the headline's face, with the way out at its end. */
function SearchLine({
  inbox,
  tick,
  onFirstResult,
}: {
  readonly inbox: UnfoldInbox;
  readonly tick: number;
  readonly onFirstResult: () => boolean;
}): React.ReactElement {
  const ink = useInk();
  const columns = useColumns();
  const { searchQuery, setSearchQuery, setSearchOpen } = useApp();
  const field = useRef<HTMLInputElement>(null);
  useEffect(() => field.current?.focus(), [tick]);

  return (
    <div className="unfold-ruled" role="search">
      <UnfoldLine
        height={UNFOLD.need}
        who={<span style={{ ...wordsStyle(ink, 15, 600), color: rgbaToCss(ink.primary) }}>Find</span>}
        end={<TextButton title="Close" size="regular" help="Close the search, Esc" onClick={inbox.clearSearch} />}
      >
        <input
          ref={field}
          type="text"
          data-testid="inbox-search-input"
          className="unfold-search"
          aria-label={inbox.searchPrompt}
          placeholder={inbox.searchPrompt}
          title="Enter searches all mail. Down arrow goes to the first result."
          value={searchQuery}
          spellCheck={false}
          onChange={(event) => setSearchQuery(event.target.value)}
          onBlur={(event) => {
            if (!event.target.value.trim()) setSearchOpen(false);
          }}
          onKeyDown={(event) => {
            if (event.nativeEvent.isComposing) return;
            if (event.key === 'Enter') {
              event.preventDefault();
              inbox.allMail.search();
            } else if (event.key === 'ArrowDown') {
              if (onFirstResult()) event.preventDefault();
            } else if (event.key === 'Escape') {
              event.preventDefault();
              event.stopPropagation();
              inbox.clearSearch();
            }
          }}
          style={{ ...headlineStyle(ink, columns.line, 500), color: rgbaToCss(ink.primary) }}
        />
      </UnfoldLine>
    </div>
  );
}

/** "14 more, Receipts and newsletters", which opens in place, with Archive all at its end. */
function BulkLine({
  count,
  open,
  onToggle,
  onArchiveAll,
}: {
  readonly count: number;
  readonly open: boolean;
  readonly onToggle: () => void;
  readonly onArchiveAll: () => void;
}): React.ReactElement {
  const ink = useInk();
  const quiet = { ...wordsStyle(ink, 15), color: rgbaToCss(ink.secondary) };
  return (
    <div className="unfold-band" data-open="false">
      <button
        type="button"
        data-testid="bulk-line"
        className="unfold-linebutton woozy-focusable"
        aria-expanded={open}
        aria-label={`${count} receipts and newsletters`}
        onClick={onToggle}
      >
        <UnfoldLine height={UNFOLD.read} who={<span className="woozy-tabular-nums" style={quiet}>{count} more</span>}>
          <span style={{ ...quiet, display: 'inline-flex', alignItems: 'center', gap: 6 }}>
            Receipts and newsletters
            <Chevron up={open} />
          </span>
        </UnfoldLine>
      </button>
      <span className="unfold-quick" data-always="true">
        <TextButton
          title={`Archive all ${count}`}
          size="regular"
          help="Archive every receipt and newsletter shown here. Nothing is deleted, and you can undo."
          onClick={onArchiveAll}
        />
      </span>
    </div>
  );
}

export function UnfoldMail({
  inbox,
  act,
  openRow,
  nextUnread,
  pick,
  cursorShown,
  searchFocusTick,
  aiHealthAlert,
}: UnfoldMailProps): React.ReactElement {
  const ink = useInk();
  const { reduceMotion } = useTheme();
  const columns = useColumns();
  const note = useNoteStyle();
  const app = useApp();
  const { openThreadKey, loadingThread, selectedMailKey, setSelectedMailKey, activeReadingPane, mailFilter, searchOpen, searchQuery } = app;
  const { groups } = inbox;
  const steady = useSteadyActions(act);
  const place = useRef<HoldPlace>(null);
  const openHead = useRef<HTMLDivElement>(null);
  const [headHeight, setHeadHeight] = useState<number>(UNFOLD.header);

  useLayoutEffect(() => {
    const el = openHead.current;
    if (!el) return;
    const measure = (): void => setHeadHeight(el.offsetHeight || UNFOLD.header);
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(measure);
    observer.observe(el);
    return () => observer.disconnect();
  }, [openThreadKey, openRow === null, columns.stacked]);

  const lineButton = (key: string): HTMLElement | null =>
    Array.from(place.current?.element?.querySelectorAll<HTMLElement>('[data-unfold-line]') ?? []).find(
      (el) => el.dataset.unfoldLine === key
    ) ?? null;

  // The keyboard and a screen reader follow: to the headline when an email opens, back to its line when it closes.
  const was = useRef(openThreadKey);
  useEffect(() => {
    const before = was.current;
    was.current = openThreadKey;
    if (before === openThreadKey) return;
    const active = document.activeElement;
    if (active instanceof HTMLElement && active.closest('textarea, [role="dialog"], [data-unfold-draft]')) return;
    const key = openThreadKey ?? before;
    const el = key ? lineButton(key) : null;
    // The open band's tint already says where the keyboard is; the ring comes with Tab.
    if (el && openThreadKey) quietFocus(el);
    else el?.focus({ preventScroll: true });
  }, [openThreadKey]);

  // The line the keys are on is kept in sight.
  useEffect(() => {
    if (!cursorShown || openThreadKey || !selectedMailKey) return;
    const el = lineButton(selectedMailKey);
    if (!el || el === document.activeElement) return;
    quietFocus(el);
    el.scrollIntoView?.({ block: 'nearest', behavior: reduceMotion ? 'auto' : 'smooth' });
  }, [selectedMailKey, cursorShown, openThreadKey, reduceMotion]);

  const inside = (row: InboxRow, headline: string): React.ReactNode => (
    <ReadingPane
      row={row}
      headline={headline}
      headerHeight={headHeight}
      archived={inbox.isArchived(row)}
      act={act}
      pick={pick}
      nextUnread={nextUnread}
    />
  );
  const line = (row: InboxRow, kind: LineKind): React.ReactElement => {
    const open = row.id === openThreadKey;
    return (
      <UnfoldBand
        key={row.id}
        row={row}
        state={inbox.lineState(row, kind)}
        selected={cursorShown && !open && selectedMailKey === row.id}
        archived={inbox.isArchived(row)}
        inReach={inbox.inReach(row)}
        act={steady}
        headRef={open ? openHead : undefined}
      >
        {open ? inside(row, lineHeadline(row, kind)) : undefined}
      </UnfoldBand>
    );
  };

  const showsSearch = searchOpen || searchQuery.trim().length > 0;
  const inList = openRow !== null && inbox.visible.rows.some((r) => r.id === openRow.id);
  const query = searchQuery.trim();
  const headline = { ...headlineStyle(ink, columns.open, 600), color: rgbaToCss(ink.primary), margin: 0 };

  const trouble = (inbox.trouble.length > 0 || aiHealthAlert) && (
    <div className="unfold-trouble unfold-ruled">
      {inbox.trouble.map((item) => (
        <div key={item.key} data-testid={item.testId}>
          <Banner tone={item.tone} text={item.text} actionTitle={item.actionTitle} onAction={item.onAction} />
        </div>
      ))}
      {aiHealthAlert && <AIHealthAlertBanner alert={aiHealthAlert} />}
    </div>
  );

  const start = (
    <PlainLine tall style={{ paddingTop: 24, paddingBottom: 24 }}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 16, maxWidth: UNFOLD.words }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
          <h2 className="woozy-role-display" style={headline}>
            {inbox.needsAccount ? 'No mail account yet' : 'Getting your mail'}
          </h2>
          {!inbox.needsAccount && <ProgressDot />}
        </div>
        {inbox.needsAccount && (
          <InfoCard>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, ...wordsStyle(ink, 15), color: rgbaToCss(ink.primary) }}>
              <strong style={{ fontWeight: 600 }}>No mail account is connected yet.</strong>
              <span>
                Add Gmail, Outlook or Microsoft 365, or any mailbox with IMAP and SMTP servers. Your mail shows here as soon as an
                account is added.
              </span>
              <div style={{ display: 'flex', alignItems: 'center', gap: 16, flexWrap: 'wrap', paddingTop: 4 }}>
                <MailButton title="Add a mail account" role="primary" size="compact" onClick={() => app.setAccountsModalOpen(true)} />
                <TextButton
                  title="Run setup guide"
                  help="Walk through accounts, voice, look, workspace and focus"
                  onClick={() => app.openFtue(false)}
                />
              </div>
            </div>
          </InfoCard>
        )}
      </div>
    </PlainLine>
  );

  const allMail = inbox.searching && mailFilter !== 'scheduled' && (
    <>
      {inbox.allMail.state === 'idle' ? (
        <PlainLine ruled>
          <div style={{ minWidth: 0 }}>
            <TextButton
              title={`Search all mail for “${query}”`}
              tone="accent"
              cuts
              help="Look through all mail, not just the inbox, Enter"
              onClick={inbox.allMail.search}
            />
          </div>
        </PlainLine>
      ) : inbox.allMail.state === 'looking' ? (
        <PlainLine ruled data-testid="all-mail-searching">
          <EmptyState title="Looking through all mail" busy />
        </PlainLine>
      ) : (
        inbox.visible.rows.length === 0 && (
          <PlainLine ruled>
            <EmptyState title={`No email matches “${query}”.`} />
          </PlainLine>
        )
      )}
      {inbox.allMail.rows.map((row) => line(row, 'fyi'))}
    </>
  );

  const lines = (
    <>
      {allMail}
      {openThreadKey && !openRow && (
        <PlainLine tall ruled data-testid={loadingThread ? undefined : 'reading-pane-error'}>
          {loadingThread ? (
            <EmptyState title="Getting that email" busy />
          ) : (
            <div style={{ display: 'flex', alignItems: 'center', gap: 16, ...wordsStyle(ink, 15), color: rgbaToCss(ink.primary) }}>
              <span>Couldn&apos;t load this email</span>
              <TextButton title="Try again" tone="accent" onClick={() => act.open(openThreadKey)} />
              <TextButton title="Close" onClick={act.close} />
            </div>
          )}
        </PlainLine>
      )}
      {mailFilter === 'scheduled' && (
        <PlainLine tall style={{ paddingTop: 24 }}>
          {/* It keeps margins of its own; here its words start on the middle column. */}
          <ScheduledListView now={inbox.now} onOpenThread={act.open} style={{ width: 'auto', margin: '0 -12px 0 -22px' }} />
        </PlainLine>
      )}
      {inbox.empty && !(inbox.searching && inbox.allMail.state !== 'idle') && (
        <PlainLine tall data-testid="mail-empty">
          <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
            <span className="woozy-role-display" style={{ ...headlineStyle(ink, columns.line, 500), color: rgbaToCss(ink.primary) }}>
              {inbox.empty.words}
            </span>
            {inbox.empty.busy && <ProgressDot />}
          </div>
        </PlainLine>
      )}
      {inbox.left && !inbox.searching && <LeftHeadLine left={inbox.left} />}
      {/* One list, so an email that changes group while it is open keeps what is in it. The first is one opened from somewhere
          else, such as Find, that is not among these lines. */}
      {[
        ...(openRow && !inList ? [line(openRow, 'fyi')] : []),
        ...groups.owed.map((row) => line(row, 'owed')),
        ...groups.silent.map((row) => line(row, 'noReply')),
        ...groups.noReply.map((row) => line(row, 'noReply')),
        ...groups.need.map((row) => line(row, 'need')),
        ...groups.unread.map((row) => line(row, 'unread')),
        ...groups.fyi.map((row) => line(row, 'fyi')),
      ]}
      {inbox.left?.drafts.map((draft) => (
        <LeftDraftLine
          key={draft.id}
          draft={draft}
          now={inbox.now}
          is24={inbox.is24}
          onOpen={() => {
            if (draft.kind === 'newEmail') app.openCompose();
            else if (draft.kind === 'reply') act.reply(draft.row.id);
            else if (draft.draft.webUrl) void openExternalUrlSafely(draft.draft.webUrl);
          }}
          onNotNeeded={() => inbox.left?.notNeeded(draft.id)}
        />
      ))}
      {groups.bulk.length > 0 && (
        <BulkLine
          count={groups.bulk.length}
          open={inbox.bulkShown}
          onToggle={inbox.toggleBulk}
          onArchiveAll={() => void app.archiveAllBulk()}
        />
      )}
      {inbox.bulkShown && groups.bulk.map((row) => line(row, 'bulk'))}
      {mailFilter === 'snoozed' && !inbox.empty && (
        <PlainLine data-testid="snoozed-disclaimer">
          <span style={note}>Snoozed mail is hidden on this PC only. Gmail still shows it in the inbox.</span>
        </PlainLine>
      )}
      {mailFilter === 'archived' && (
        <PlainLine>
          <div>
            <TextButton
              title="Open All Mail in Gmail"
              tone="accent"
              leaves
              onClick={() => void openExternalUrlSafely('https://mail.google.com/mail/#all')}
            />
          </div>
        </PlainLine>
      )}
      {inbox.footer && (
        <PlainLine data-testid="inbox-list-footer">
          <span style={{ ...note, color: inbox.footer.late ? rgbaToCss(ink.amber) : note.color }}>{inbox.footer.words}</span>
        </PlainLine>
      )}
    </>
  );

  return (
    <div style={{ display: 'flex', flexDirection: 'column', height: '100%', minHeight: 0, ...pageFill(ink) }}>
      <HoldPlace
        ref={place}
        openKey={openThreadKey}
        drafting={activeReadingPane === 'draft'}
        reduceMotion={reduceMotion}
        onFocusCapture={(event) => {
          const key = (event.target as HTMLElement).closest<HTMLElement>('[data-unfold-line]')?.dataset.unfoldLine;
          if (key && !openThreadKey && key !== selectedMailKey) setSelectedMailKey(key);
        }}
      >
        {trouble}
        {showsSearch && (
          <SearchLine
            inbox={inbox}
            tick={searchFocusTick}
            onFirstResult={() => {
              const first = inbox.visible.rows[0];
              if (!first) return false;
              setSelectedMailKey(first.id);
              lineButton(first.id)?.focus();
              return true;
            }}
          />
        )}
        {inbox.firstSync || inbox.needsAccount ? start : lines}
      </HoldPlace>
      {columns.stacked && openRow && (
        <StackedActions row={openRow} archived={inbox.isArchived(openRow)} busy={activeReadingPane !== 'none'} act={act} />
      )}
    </div>
  );
}
