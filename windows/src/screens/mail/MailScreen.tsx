// The Mail place: hosts Unfold's list with its keys (J K Enter E R A 1-4 C S U H T B W L F N / Esc, Ctrl+Z, Ctrl+P), the menus that hang from a line or from the open email's actions, the label picker, and toasts.
import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { ToastStack, type ToastItem as UiToastItem } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import type { InboxRow } from '../../types/models';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import { buildForwardPrefill } from '../compose/composeHelpers';
import { getV14Prefs, type AIHealthAlert } from '../compose/v14WritingBridge';
import { lineMenuItems, moreMenuItems } from '../unfold/emailMenus';
import type { AnswerPick, MailActions } from '../unfold/mailActions';
import { useEmailPrint } from '../unfold/useEmailPrint';
import { UnfoldFrame, useColumns } from '../unfold/UnfoldKit';
import { UnfoldMail } from '../unfold/UnfoldMail';
import { anchorOf, UnfoldMenu, type MenuAnchor } from '../unfold/UnfoldMenu';
import { UNFOLD } from '../unfold/unfoldStyle';
import { offeredAnswers, takesReply } from '../unfold/unfoldWords';
import { useUnfoldInbox } from '../unfold/useUnfoldInbox';
import { MailLabelPicker } from './MailLabelPicker';
import {
  computeFollowUpPresets,
  computeSnoozePresets,
  findCrossThreadRelated,
  getFreshBrief,
  isRowNeedsYou,
  openExternalUrlSafely,
  rowPrimaryAddress,
} from './mailHelpers';
import { FollowUpFloatingMenu, SnoozeFloatingMenu } from './ReadingPane';

export interface MailScreenProps {
  /** Optional override for the window's width (useful in snapshots/tests). */
  readonly initialWidth?: number;
  /** Optional override to hide ToastStack if parent shell already renders a global ToastStack. */
  readonly showToasts?: boolean;
  readonly aiHealthAlert?: AIHealthAlert | null;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

type Menu =
  | { readonly kind: 'snooze' | 'remind'; readonly key: string }
  | { readonly kind: 'more'; readonly anchor: MenuAnchor }
  | { readonly kind: 'line'; readonly row: InboxRow; readonly waiting: boolean; readonly anchor: MenuAnchor };

const MARGIN = 8;
const LABEL_CARD = 272;

export function MailScreen({ initialWidth, className, style, ...rest }: MailScreenProps): React.ReactElement {
  return (
    <UnfoldFrame
      width={initialWidth}
      data-testid="mail-screen"
      className={className}
      style={{ position: 'relative', width: '100%', height: '100%', minWidth: 0, overflow: 'hidden', ...style }}
    >
      <Mail {...rest} />
    </UnfoldFrame>
  );
}

/** Where a menu for an email goes: beside the open email's actions, over them in a narrow window, or under a closed line's end. */
function placeFor(key: string, openKey: string | null, stacked: boolean, anchor: 'snooze' | 'more', width: number): MenuAnchor {
  if (key === openKey) {
    const words = anchorOf(document.querySelector(`[data-unfold-anchor="${anchor}"]`));
    if (stacked) return words;
    const column = anchorOf(document.querySelector('[data-unfold-actions]'));
    const top = Math.max(words.top, UNFOLD.bar + UNFOLD.header) - MARGIN;
    const left = Math.max(MARGIN, column.left - width - MARGIN);
    return { left, right: left, top, bottom: top };
  }
  const line = Array.from(document.querySelectorAll<HTMLElement>('[data-unfold-line]')).find((el) => el.dataset.unfoldLine === key);
  const rect = anchorOf(line ?? null);
  const left = line ? rect.right - width - 20 : window.innerWidth - width - 32;
  return line ? { ...rect, left } : { left, right: left, top: UNFOLD.need, bottom: UNFOLD.need };
}

/** Holds a floating menu at its place, inside the window, over whatever has the room. */
function MenuPlace({
  at,
  onClose,
  children,
}: {
  readonly at: MenuAnchor;
  readonly onClose: () => void;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ref = useRef<HTMLDivElement>(null);
  const [top, setTop] = useState(at.bottom);
  useLayoutEffect(() => {
    const height = ref.current?.firstElementChild?.getBoundingClientRect().height ?? 0;
    const fits = at.bottom + height + MARGIN <= window.innerHeight;
    const over = at.top - height - MARGIN;
    setTop(fits ? at.bottom : over >= MARGIN && at.top !== at.bottom ? over : Math.max(MARGIN, window.innerHeight - height - 2 * MARGIN));
  }, [at]);
  return (
    <div
      data-testid="list-action-popover-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
      style={{ position: 'fixed', inset: 0, zIndex: 130 }}
    >
      <div ref={ref} style={{ position: 'fixed', left: Math.max(MARGIN, at.left), top, width: 0, height: 0 }}>
        {children}
      </div>
    </div>
  );
}

function Mail({ showToasts = true, aiHealthAlert }: Pick<MailScreenProps, 'showToasts' | 'aiHealthAlert'>): React.ReactElement {
  const app = useApp();
  const {
    mailRows,
    archivedRows,
    snoozedRows,
    remoteSearchRows,
    searchQuery,
    searchOpen,
    setSearchOpen,
    followUps,
    openThreadKey,
    openThreadDetail,
    selectedMailKey,
    setSelectedMailKey,
    activeReadingPane,
    setActiveReadingPane,
    selectThread,
    closeThread,
    archiveThread,
    unarchiveThread,
    toggleStarred,
    markThreadRead,
    markThreadUnread,
    toggleHandled,
    snoozeThread,
    unsnoozeThread,
    setFollowUp,
    clearFollowUp,
    noReplyNeeded,
    setSenderRule,
    startReply,
    closeReplyPane,
    openCompose,
    openNewEventForm,
    setActivePlace,
    preferences,
    visibleToasts,
    hasUndoableToast,
    triggerToastAction,
    triggerToastExtra,
    undoNewestToast,
    pushToast,
    scheduledSends,
    settingsOpen,
    commandBarOpen,
    shortcutsOpen,
    accountsModalOpen,
    composeOpen,
    ftueOpen,
    linkWarning,
    setLinkWarning,
    userLabelRows,
    labelPickerThreadKey,
    labelPickerAnchorRect,
    openLabelPicker,
    closeLabelPicker,
  } = app;

  const inbox = useUnfoldInbox();
  const columns = useColumns();
  const { print, savePdf } = useEmailPrint();
  const promoAutoFold = getV14Prefs(preferences).promoAutoFold ?? true;
  const ordered = inbox.visible.rows;

  const [menu, setMenu] = useState<Menu | null>(null);
  const [pick, setPick] = useState<AnswerPick | null>(null);
  const [searchFocusTick, setSearchFocusTick] = useState(0);
  // The pick is only drawn once the keys are in use; a click puts it away.
  const [cursorShown, setCursorShown] = useState(false);
  useEffect(() => {
    const onPointer = (): void => setCursorShown(false);
    window.addEventListener('pointerdown', onPointer, true);
    return () => window.removeEventListener('pointerdown', onPointer, true);
  }, []);

  useEffect(() => {
    setMenu(null);
    setPick(null);
  }, [openThreadKey]);

  const findRow = useCallback(
    (key: string | null): InboxRow | null => {
      if (!key) return null;
      for (const rows of [mailRows, snoozedRows, archivedRows, ordered, remoteSearchRows ?? [], ...Object.values(userLabelRows)]) {
        const hit = rows.find((r) => r.id === key);
        if (hit) return hit;
      }
      return openThreadDetail?.row.id === key ? openThreadDetail.row : null;
    },
    [ordered, mailRows, snoozedRows, archivedRows, remoteSearchRows, openThreadDetail, userLabelRows]
  );
  const openRow = useMemo(() => findRow(openThreadKey), [findRow, openThreadKey]);

  const nextUnread = useMemo(() => {
    const start = openThreadKey ? ordered.findIndex((r) => r.id === openThreadKey) + 1 : 0;
    for (let offset = 0; offset < ordered.length; offset++) {
      const row = ordered[(start + offset) % ordered.length];
      // Everything in "Anything left?" is waiting on something, read or not.
      if (row.id === openThreadKey || (!inbox.left && !row.thread.isUnread)) continue;
      if (inbox.visible.scope || (!row.thread.isReplied && isRowNeedsYou(row, { promoAutoFold }))) return row;
    }
    return null;
  }, [ordered, openThreadKey, inbox.left, inbox.visible.scope, promoAutoFold]);

  // MARK: What can be done

  const drafting = activeReadingPane === 'draft';

  /** A reply being written is kept before another email takes its place. */
  const keepDraft = async (): Promise<void> => {
    if (drafting) await closeReplyPane(false);
  };
  const step = (by: 1 | -1): InboxRow | null => {
    if (ordered.length === 0) return null;
    const key = openThreadKey ?? selectedMailKey;
    const at = key ? ordered.findIndex((r) => r.id === key) : -1;
    if (at === -1) return ordered[by > 0 ? 0 : ordered.length - 1];
    return ordered[Math.min(ordered.length - 1, Math.max(0, at + by))];
  };
  const withOpen = (key: string, then: () => void): void => {
    if (openThreadKey === key) then();
    else void keepDraft().then(() => selectThread(key)).then(then);
  };

  const act: MailActions = {
    open: (key) => void keepDraft().then(() => selectThread(key)),
    close: () => void keepDraft().then(closeThread),
    back: () => {
      if (drafting) void closeReplyPane(false);
      else if (activeReadingPane === 'task') setActiveReadingPane('none');
      else closeThread();
    },
    next: () => {
      const row = step(1);
      if (row && row.id !== openThreadKey) act.open(row.id);
    },
    archive: (row) => {
      if (inbox.inReach(row)) void (inbox.isArchived(row) ? unarchiveThread(row.id) : archiveThread(row.id));
    },
    inReach: inbox.inReach,
    letGo: (row) => {
      // Its line leaves the list, so an open one closes with it.
      const run = (work: Promise<void>): void => {
        if (openThreadKey === row.id) closeThread();
        void work;
      };
      if (inbox.groups.owed.some((r) => r.id === row.id)) {
        return {
          kind: 'owed',
          title: 'No reply needed',
          help: 'Take it off this list until they write again',
          run: () => run(noReplyNeeded(row.id)),
        };
      }
      if (inbox.groups.silent.some((r) => r.id === row.id)) {
        return {
          kind: 'silent',
          title: 'Done waiting',
          help: 'Take it off this list until someone writes on it again',
          run: () => run(clearFollowUp(row.id)),
        };
      }
      return null;
    },
    reply: (key) => {
      withOpen(key, () => {
        setPick(null);
        startReply(key);
      });
    },
    ownReply: () => {
      if (!openThreadKey) return;
      if (drafting) setPick((was) => ({ answer: null, tick: (was?.tick ?? 0) + 1 }));
      else {
        setPick(null);
        startReply(openThreadKey);
      }
    },
    pickAnswer: (answer) => {
      if (!openThreadKey) return;
      setPick((was) => ({ answer, tick: (was?.tick ?? 0) + 1, fresh: !drafting }));
      if (!drafting) startReply(openThreadKey, { direction: answer });
    },
    forward: (row) => openCompose(buildForwardPrefill(row)),
    task: (key) => withOpen(key, () => setActiveReadingPane('task')),
    handled: (key) => void toggleHandled(key),
    wake: (key) => void unsnoozeThread(key),
    doneWaiting: (key) => void clearFollowUp(key),
    snooze: (key) => {
      closeLabelPicker();
      setMenu((was) => (was?.kind === 'snooze' && was.key === key ? null : { kind: 'snooze', key }));
    },
    remind: (key) => {
      closeLabelPicker();
      setMenu((was) => (was?.kind === 'remind' && was.key === key ? null : { kind: 'remind', key }));
    },
    labels: (key) => {
      setMenu(null);
      if (labelPickerThreadKey === key) closeLabelPicker();
      else {
        const at = placeFor(key, openThreadKey, columns.stacked, 'more', LABEL_CARD);
        openLabelPicker(key, { ...at, right: at.left + 1, x: at.left, y: at.top, width: 1, height: Math.max(1, at.bottom - at.top) } as DOMRect);
      }
    },
    more: () =>
      setMenu((was) =>
        was?.kind === 'more' ? null : { kind: 'more', anchor: anchorOf(document.querySelector('[data-unfold-anchor="more"]')) }
      ),
    lineMenu: (row, waiting, anchor) => setMenu({ kind: 'line', row, waiting, anchor }),
  };

  // MARK: Keys

  const blocked = composeOpen || settingsOpen || commandBarOpen || shortcutsOpen || accountsModalOpen || ftueOpen;

  // Ctrl+P prints the email from the copy made for paper, not the window.
  useEffect(() => {
    const onPrintKey = (event: KeyboardEvent): void => {
      if (event.defaultPrevented || isImeComposing(event) || blocked || !openRow) return;
      if (!(event.ctrlKey || event.metaKey) || event.altKey || event.shiftKey || event.key.toLowerCase() !== 'p') return;
      event.preventDefault();
      event.stopPropagation();
      print(openRow);
    };
    window.addEventListener('keydown', onPrintKey, true);
    return () => window.removeEventListener('keydown', onPrintKey, true);
  }, [blocked, openRow, print]);

  const onEscape = (): boolean => {
    if (linkWarning) setLinkWarning(null);
    else if (labelPickerThreadKey) closeLabelPicker();
    else if (menu) setMenu(null);
    else if (activeReadingPane !== 'none') act.back();
    else if (searchOpen && !searchQuery.trim()) setSearchOpen(false);
    else if (openThreadKey) closeThread();
    else if (searchQuery.trim()) inbox.clearSearch();
    else return false;
    return true;
  };

  /** True when the key was one of Mail's and has been acted on. */
  const onPlainKey = (event: KeyboardEvent): boolean => {
    const key = event.key.toLowerCase();
    if (labelPickerThreadKey) {
      if (key === 'l') closeLabelPicker();
      return key === 'l';
    }
    if (key === '/' && !event.shiftKey) {
      if (activeReadingPane !== 'none') return false;
      setSearchOpen(true);
      setSearchFocusTick((t) => t + 1);
      return true;
    }
    if (activeReadingPane !== 'none') return false;
    if (key === 'c' && !event.shiftKey) {
      openCompose();
      return true;
    }
    if (key === 'n' && !event.shiftKey) {
      if (nextUnread) act.open(nextUnread.id);
      return true;
    }
    if (key === 'j' || key === 'arrowdown' || key === 'k' || key === 'arrowup') {
      const row = step(key === 'j' || key === 'arrowdown' ? 1 : -1);
      if (!row) return false;
      setCursorShown(true);
      setSelectedMailKey(row.id);
      if (openThreadKey && row.id !== openThreadKey) act.open(row.id);
      return true;
    }
    if (key === 'enter' && !openThreadKey) {
      // A word or line with the focus takes its own Enter.
      if (event.target instanceof Element && event.target.closest('button, a, [role^="menuitem"], [role="option"]')) return false;
      const target = ordered.find((r) => r.id === selectedMailKey) ?? (inbox.visible.scope ? null : nextUnread) ?? ordered[0];
      if (target) act.open(target.id);
      return Boolean(target);
    }
    if (/^[1-4]$/.test(key) && openRow) {
      const answers = offeredAnswers(openRow, scheduledSends.some((s) => s.threadKey === openRow.id));
      const number = Number(key);
      if (!takesReply(openRow) || number > answers.length + 1) return false;
      if (number <= answers.length) act.pickAnswer(answers[number - 1]);
      else act.ownReply();
      return true;
    }

    const row = findRow(openThreadKey ?? (ordered.some((r) => r.id === selectedMailKey) ? selectedMailKey : null));
    if (!row) return false;
    switch (key) {
      case 'e':
        act.archive(row);
        return true;
      case 'r':
        act.reply(row.id);
        return true;
      case 'a':
        withOpen(row.id, () => {
          setPick(null);
          startReply(row.id, { replyAll: true });
        });
        return true;
      case 's':
        void toggleStarred(row.id);
        return true;
      case 'u':
        // From an open email: unread again, and back to the list.
        if (openThreadKey) void markThreadUnread(row.id).then(closeThread);
        else void (row.thread.isUnread ? markThreadRead(row.id) : markThreadUnread(row.id));
        return true;
      case 'h':
        act.handled(row.id);
        return true;
      case 't':
        act.task(row.id);
        return true;
      case 'b':
        if (inbox.inReach(row)) act.snooze(row.id);
        return true;
      case 'w':
        act.remind(row.id);
        return true;
      case 'l':
        act.labels(row.id);
        return true;
      case 'f':
        act.forward(row);
        return true;
      default:
        return false;
    }
  };

  const onKey = useRef<(event: KeyboardEvent) => void>(() => {});
  onKey.current = (event) => {
    if (event.defaultPrevented || isImeComposing(event) || blocked) return;
    const typing = isTypingTarget(event.target);
    const mod = event.ctrlKey || event.metaKey;
    if (mod && !event.altKey && !event.shiftKey && event.key.toLowerCase() === 'z') {
      if (!typing && hasUndoableToast) {
        event.preventDefault();
        event.stopPropagation();
        undoNewestToast();
      }
      return;
    }
    if (mod || event.altKey) return;
    if (event.key === 'Escape' ? onEscape() : !typing && onPlainKey(event)) event.preventDefault();
  };
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent): void => onKey.current(event);
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, []);

  // MARK: Menus

  const webOf = (row: InboxRow): (() => void) | null => {
    const url = row.thread.webUrl;
    return url ? () => void openExternalUrlSafely(url) : null;
  };
  const ruleFor = (row: InboxRow) => (rule: Parameters<typeof setSenderRule>[1]) =>
    void setSenderRule(rowPrimaryAddress(row).email, rule);

  const moreItems = (row: InboxRow): ReturnType<typeof moreMenuItems> => {
    const from = rowPrimaryAddress(row);
    const invited = openThreadDetail?.row.id === row.id && Boolean(openThreadDetail.invite);
    return moreMenuItems({
      row,
      act,
      star: () => void toggleStarred(row.id),
      markUnread: () => void markThreadUnread(row.id).then(closeThread),
      hasReminder: Boolean(row.followUp ?? followUps[row.id]),
      addToCalendar:
        row.event || getFreshBrief(row)?.event || invited
          ? null
          : () => {
              openNewEventForm({ title: row.thread.subject, notes: `From ${from.displayName} <${from.email}>` });
              setActivePlace('calendar');
            },
      print: () => print(row),
      savePdf: () => void savePdf(row),
      openWeb: webOf(row),
      setRule: ruleFor(row),
      related: findCrossThreadRelated(row, [...mailRows, ...archivedRows], 4),
    });
  };
  const lineItems = (row: InboxRow, waiting: boolean): ReturnType<typeof lineMenuItems> =>
    lineMenuItems({
      row,
      act,
      archived: inbox.isArchived(row),
      waiting,
      now: inbox.now,
      star: () => void toggleStarred(row.id),
      toggleRead: () => void (row.thread.isUnread ? markThreadRead(row.id) : markThreadUnread(row.id)),
      snoozes: computeSnoozePresets(inbox.now, preferences),
      reminders: computeFollowUpPresets(inbox.now),
      snoozeUntil: (iso) => void snoozeThread(row.id, iso),
      remindAt: (iso) => void setFollowUp(row.id, iso),
      openWeb: webOf(row),
      setRule: ruleFor(row),
      copyAddress: () => {
        if (!navigator.clipboard?.writeText) return;
        void navigator.clipboard
          .writeText(rowPrimaryAddress(row).email)
          .then(() => pushToast({ text: 'Copied the address', tone: 'done' }));
      },
    });

  const closeMenu = useCallback(() => setMenu(null), []);
  const menuKey = menu?.kind === 'snooze' || menu?.kind === 'remind' ? menu.key : null;
  const menuAt = useMemo(
    () => (menuKey ? placeFor(menuKey, openThreadKey, columns.stacked, menu?.kind === 'snooze' ? 'snooze' : 'more', menu?.kind === 'snooze' ? 290 : 244) : null),
    [menuKey, menu?.kind, openThreadKey, columns.stacked]
  );

  const uiToasts: UiToastItem[] = useMemo(
    () =>
      visibleToasts
        .slice()
        .reverse()
        .map((t) => ({
          id: String(t.id),
          text: t.text,
          action: t.action,
          extra: t.extra,
          countdownMs: t.countdown ? t.durationMs : undefined,
          onAction: t.action ? () => triggerToastAction(t.id) : undefined,
          onExtra: t.extra ? () => triggerToastExtra(t.id) : undefined,
        })),
    [visibleToasts, triggerToastAction, triggerToastExtra]
  );

  return (
    <>
      <UnfoldMail
        inbox={inbox}
        act={act}
        openRow={openRow}
        nextUnread={nextUnread}
        pick={pick}
        cursorShown={cursorShown}
        searchFocusTick={searchFocusTick}
        aiHealthAlert={aiHealthAlert}
      />
      {menu?.kind === 'more' && openRow && (
        <UnfoldMenu
          label="More actions"
          items={moreItems(openRow)}
          anchor={menu.anchor}
          place={columns.stacked ? 'above' : 'left'}
          onClose={closeMenu}
        />
      )}
      {menu?.kind === 'line' && (
        <UnfoldMenu
          label={`Actions for ${rowPrimaryAddress(menu.row).displayName}`}
          items={lineItems(menu.row, menu.waiting)}
          anchor={menu.anchor}
          onClose={closeMenu}
        />
      )}
      {menuKey && menuAt && (
        <MenuPlace key={`${menu?.kind}-${menuKey}`} at={menuAt} onClose={closeMenu}>
          {menu?.kind === 'snooze' ? (
            <SnoozeFloatingMenu
              now={inbox.now}
              preferences={preferences}
              onClose={closeMenu}
              onPick={(iso) => {
                closeMenu();
                void snoozeThread(menuKey, iso);
              }}
            />
          ) : (
            <FollowUpFloatingMenu
              now={inbox.now}
              hasActive={Boolean(followUps[menuKey] ?? findRow(menuKey)?.followUp)}
              onClear={() => {
                closeMenu();
                void clearFollowUp(menuKey);
              }}
              onClose={closeMenu}
              onPick={(iso) => {
                closeMenu();
                void setFollowUp(menuKey, iso);
              }}
            />
          )}
        </MenuPlace>
      )}
      <MailLabelPicker row={findRow(labelPickerThreadKey)} anchorRect={labelPickerAnchorRect} onClose={closeLabelPicker} />
      {showToasts && <ToastStack toasts={uiToasts} maxVisible={1} />}
    </>
  );
}
