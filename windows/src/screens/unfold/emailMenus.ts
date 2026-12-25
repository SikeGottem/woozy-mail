// What the open email's More menu and a line's right-click menu list, built from what applies to that email.
import type { InboxRow, SenderRule } from '../../types/models';
import type { TimePreset } from '../mail/mailHelpers';
import { rowPrimaryAddress } from '../mail/mailHelpers';
import type { MailActions } from './mailActions';
import { canToggleHandled } from './UnfoldActions';
import type { UnfoldMenuItem } from './UnfoldMenu';

const DIVIDER: UnfoldMenuItem = { kind: 'divider' };

export function webWords(row: InboxRow): string {
  return row.account.kind === 'gmail' ? 'Open in Gmail' : row.account.kind === 'outlook' ? 'Open in Outlook' : 'Open in your browser';
}

/** Always show, always fold, or stop doing either, for this sender. */
function senderRuleItem(row: InboxRow, set: (rule: SenderRule | null) => void): UnfoldMenuItem {
  const name = rowPrimaryAddress(row).displayName;
  if (row.senderRule) {
    return {
      label: row.senderRule === 'show' ? `Stop always showing ${name}` : `Stop always folding ${name}`,
      onSelect: () => set(null),
    };
  }
  return row.thread.isBulk
    ? { label: `Always show mail from ${name}`, onSelect: () => set('show') }
    : { label: `Always fold mail from ${name}`, onSelect: () => set('fold') };
}

export interface MoreMenuParts {
  readonly row: InboxRow;
  readonly act: MailActions;
  readonly star: () => void;
  readonly markUnread: () => void;
  readonly hasReminder: boolean;
  /** Null when the email already has an event line of its own. */
  readonly addToCalendar: (() => void) | null;
  readonly print: () => void;
  readonly savePdf: () => void;
  readonly openWeb: (() => void) | null;
  readonly setRule: (rule: SenderRule | null) => void;
  readonly related: readonly InboxRow[];
}

export function moreMenuItems(p: MoreMenuParts): UnfoldMenuItem[] {
  const { row, act } = p;
  return [
    { label: 'Forward', hint: 'F', onSelect: () => act.forward(row) },
    { label: 'Labels…', hint: 'L', onSelect: () => act.labels(row.id) },
    { label: row.thread.isStarred ? 'Remove star' : 'Star', hint: 'S', onSelect: p.star },
    { label: 'Mark unread', hint: 'U', onSelect: p.markUnread },
    { label: p.hasReminder ? 'Change the reminder…' : 'Remind me if no reply…', hint: 'W', onSelect: () => act.remind(row.id) },
    ...(p.addToCalendar ? [{ label: 'Add to calendar', onSelect: p.addToCalendar }] : []),
    ...(p.related.length > 0
      ? [
          {
            kind: 'sub' as const,
            label: `Other mail from ${rowPrimaryAddress(row).displayName}`,
            items: p.related.map((r) => ({ label: r.thread.subject || 'No subject', onSelect: () => act.open(r.id) })),
          },
        ]
      : []),
    DIVIDER,
    { label: 'Print…', hint: 'Ctrl+P', onSelect: p.print },
    { label: 'Save as PDF…', onSelect: p.savePdf },
    ...(p.openWeb ? [{ label: webWords(row), onSelect: p.openWeb }] : []),
    DIVIDER,
    senderRuleItem(row, p.setRule),
  ];
}

export interface LineMenuParts {
  readonly row: InboxRow;
  readonly act: MailActions;
  readonly archived: boolean;
  /** Its reply is being waited on, and that is due. */
  readonly waiting: boolean;
  readonly now: Date;
  readonly star: () => void;
  readonly toggleRead: () => void;
  readonly snoozes: readonly TimePreset[];
  readonly reminders: readonly TimePreset[];
  readonly snoozeUntil: (iso: string) => void;
  readonly remindAt: (iso: string) => void;
  readonly openWeb: (() => void) | null;
  readonly setRule: (rule: SenderRule | null) => void;
  readonly copyAddress: () => void;
}

export function lineMenuItems(p: LineMenuParts): UnfoldMenuItem[] {
  const { row, act } = p;
  const letGo = act.letGo(row);
  const reach = act.inReach(row);
  const asleep = row.snooze !== null && Date.parse(row.snooze.until) > p.now.getTime();
  return [
    { label: 'Open', onSelect: () => act.open(row.id) },
    { label: 'Reply', onSelect: () => act.reply(row.id) },
    { label: 'Forward', onSelect: () => act.forward(row) },
    ...(row.link ? [] : [{ label: 'Add task', onSelect: () => act.task(row.id) }]),
    ...(reach ? [{ label: p.archived ? 'Move to inbox' : 'Archive', onSelect: () => act.archive(row) }] : []),
    { label: 'Labels…', onSelect: () => act.labels(row.id) },
    DIVIDER,
    { label: row.thread.isStarred ? 'Remove star' : 'Star', onSelect: p.star },
    { label: row.thread.isUnread ? 'Mark as read' : 'Mark as unread', onSelect: p.toggleRead },
    ...(canToggleHandled(row, p.archived)
      ? [{ label: row.isHandled ? 'Mark not handled' : 'Mark handled', onSelect: () => act.handled(row.id) }]
      : []),
    ...(letGo?.kind === 'owed' && !canToggleHandled(row, p.archived) ? [{ label: letGo.title, onSelect: letGo.run }] : []),
    ...(p.waiting
      ? [
          { label: 'Nudge', onSelect: () => act.reply(row.id) },
          { label: 'Done waiting', onSelect: () => act.doneWaiting(row.id) },
        ]
      : [
          {
            kind: 'sub' as const,
            label: 'Remind me if no reply',
            items: p.reminders.map((r) => ({ label: r.label, onSelect: () => p.remindAt(r.iso) })),
          },
        ]),
    ...(asleep
      ? [{ label: 'Wake now', onSelect: () => act.wake(row.id) }]
      : p.archived || !reach
        ? []
        : [
            {
              kind: 'sub' as const,
              label: 'Snooze',
              items: [
                ...p.snoozes.map((s) => ({ label: `${s.label}, ${s.hint}`, onSelect: () => p.snoozeUntil(s.iso) })),
                DIVIDER,
                { label: 'Pick a time…', onSelect: () => act.snooze(row.id) },
              ],
            },
          ]),
    DIVIDER,
    ...(p.openWeb ? [{ label: webWords(row), onSelect: p.openWeb }] : []),
    senderRuleItem(row, p.setRule),
    { label: 'Copy address', onSelect: p.copyAddress },
  ];
}
