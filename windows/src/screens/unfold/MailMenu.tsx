// Which mail the list shows, as a word that opens a menu: the inbox, a filter, one account or one label, with Check for new mail and Settings at its foot.
import React, { useMemo, useRef, useState } from 'react';
import { useApp } from '../../state/AppContext';
import type { MailFilter, MailLabel } from '../../types/models';
import { LabelCard } from './LabelCard';
import { BarWord } from './UnfoldKit';
import { anchorOf, UnfoldMenu, type MenuAnchor, type UnfoldMenuItem } from './UnfoldMenu';

export const FILTER_WORDS: Record<MailFilter, string> = {
  all: 'Inbox',
  left: 'Anything left?',
  needsYou: 'Needs you',
  unread: 'Unread',
  important: 'Important',
  starred: 'Starred',
  snoozed: 'Snoozed',
  scheduled: 'Scheduled',
  sent: 'Sent',
  archived: 'Archived',
};

const ORDER: readonly MailFilter[] = ['all', 'left', 'unread', 'important', 'starred', 'snoozed', 'scheduled', 'sent', 'archived'];

/** What the list is showing, in one word: a label, a filter, an account, or the inbox. */
export function useShownMail(): string {
  const { userLabels, activeUserLabelKey, mailFilter, accountFilter, accounts } = useApp();
  const label = activeUserLabelKey ? userLabels.find((l) => l.key === activeUserLabelKey) : undefined;
  if (label) return label.name;
  if (mailFilter !== 'all') return FILTER_WORDS[mailFilter];
  const account = accountFilter ? accounts.find((a) => a.id === accountFilter) : undefined;
  return account?.label ?? 'Inbox';
}

export function MailMenu(): React.ReactElement {
  const app = useApp();
  const title = useShownMail();
  const ref = useRef<HTMLButtonElement>(null);
  const [menu, setMenu] = useState<MenuAnchor | null>(null);
  const [card, setCard] = useState<{ label: MailLabel | null; anchor: MenuAnchor } | null>(null);

  const items = useMemo<UnfoldMenuItem[]>(() => {
    const labels = app.userLabels.filter((l) => !app.accountFilter || l.accountId === app.accountFilter);
    const editLabel = (label: MailLabel | null) => (): void => setCard({ label, anchor: anchorOf(ref.current) });
    return [
      ...ORDER.map((filter) => ({
        label: FILTER_WORDS[filter],
        checked: app.mailFilter === filter && !app.activeUserLabelKey,
        onSelect: () => {
          app.setActiveUserLabelKey(null);
          app.setMailFilter(filter);
        },
      })),
      ...(app.accounts.length > 1
        ? ([
            { kind: 'divider' },
            { label: 'All accounts', checked: app.accountFilter === null, onSelect: () => app.setAccountFilter(null) },
            ...app.accounts.map((account) => ({
              label: account.label,
              checked: app.accountFilter === account.id,
              onSelect: () => app.setAccountFilter(account.id),
            })),
          ] as UnfoldMenuItem[])
        : []),
      { kind: 'divider' },
      {
        kind: 'sub',
        label: 'Labels',
        items: [
          ...labels.map((label) => ({
            label: label.name,
            checked: app.activeUserLabelKey === label.key,
            onSelect: () => app.setActiveUserLabelKey(label.key),
          })),
          ...(labels.length > 0 ? ([{ kind: 'divider' }] as UnfoldMenuItem[]) : []),
          { label: 'New label…', onSelect: editLabel(null) },
          ...(labels.length > 0
            ? ([
                {
                  kind: 'sub',
                  label: 'Edit label',
                  items: labels.map((label) => ({ label: label.name, onSelect: editLabel(label) })),
                },
              ] as UnfoldMenuItem[])
            : []),
        ],
      },
      { kind: 'divider' },
      app.status.syncing
        ? { label: 'Checking for new mail', disabled: true, onSelect: () => {} }
        : { label: 'Check for new mail', hint: 'Ctrl+R', onSelect: () => void app.refreshMail() },
      { label: 'Settings…', hint: 'Ctrl+,', onSelect: () => app.openSettings() },
    ];
  }, [app]);

  return (
    <>
      <BarWord
        ref={ref}
        title={title}
        chevron
        on={title !== 'Inbox'}
        help="Which mail is on show"
        aria-label={`Show: ${title}`}
        aria-haspopup="menu"
        aria-expanded={menu !== null}
        data-testid="mail-menu"
        onClick={() => setMenu(menu ? null : anchorOf(ref.current))}
      />
      {menu && <UnfoldMenu label="Show" items={items} anchor={menu} onClose={() => setMenu(null)} />}
      {card && <LabelCard label={card.label} anchor={card.anchor} onClose={() => setCard(null)} />}
    </>
  );
}
