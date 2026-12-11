// Curated 12-swatch email label palette and safety validator shared by Windows mail label UI.
import { parseHex } from '../../theme/contrast';
import type { MailInk, RGBA } from '../../theme/types';
import type { InboxRow, MailLabel, MailLabelSwatch } from '../../types/models';

/** 12 official Gmail-accepted label swatches that also map cleanly to Outlook presets and all 20 Woozy themes. */
export const MAIL_LABEL_SWATCHES: readonly MailLabelSwatch[] = [
  { name: 'Crimson', hex: '#cc3a21', gmailTextHex: '#ffffff', outlookPreset: 'preset0' },
  { name: 'Coral', hex: '#e66550', gmailTextHex: '#ffffff', outlookPreset: 'preset1' },
  { name: 'Amber', hex: '#eaa041', gmailTextHex: '#ffffff', outlookPreset: 'preset2' },
  { name: 'Gold', hex: '#f2c960', gmailTextHex: '#000000', outlookPreset: 'preset3' },
  { name: 'Emerald', hex: '#16a766', gmailTextHex: '#ffffff', outlookPreset: 'preset4' },
  { name: 'Teal', hex: '#2da2bb', gmailTextHex: '#ffffff', outlookPreset: 'preset5' },
  { name: 'Sage', hex: '#43d692', gmailTextHex: '#094228', outlookPreset: 'preset6' },
  { name: 'Cobalt', hex: '#4986e7', gmailTextHex: '#ffffff', outlookPreset: 'preset7' },
  { name: 'Indigo', hex: '#653e9b', gmailTextHex: '#ffffff', outlookPreset: 'preset8' },
  { name: 'Violet', hex: '#a479e2', gmailTextHex: '#ffffff', outlookPreset: 'preset9' },
  { name: 'Rose', hex: '#f691b3', gmailTextHex: '#994a64', outlookPreset: 'preset10' },
  { name: 'Slate', hex: '#666666', gmailTextHex: '#ffffff', outlookPreset: 'preset12' },
];

/** Destructive/sensitive system labels strictly forbidden from any label creation or mutation. */
export const FORBIDDEN_LABEL_NAMES: ReadonlySet<string> = new Set([
  'TRASH',
  'BIN',
  'SPAM',
  'JUNK',
  'DRAFT',
  'DRAFTS',
  'DELETED',
  '\\DELETED',
  'DELETED ITEMS',
  'JUNK EMAIL',
]);

/** System mailbox state labels managed by dedicated Woozy Mail actions, never user labels. */
export const RESERVED_SYSTEM_LABEL_NAMES: ReadonlySet<string> = new Set([
  'INBOX',
  'SENT',
  'UNREAD',
  'STARRED',
  'IMPORTANT',
  'CHAT',
  'CATEGORY_PERSONAL',
  'CATEGORY_SOCIAL',
  'CATEGORY_PROMOTIONS',
  'CATEGORY_UPDATES',
  'CATEGORY_FORUMS',
  '\\SEEN',
  '\\FLAGGED',
  '\\ANSWERED',
  '\\DRAFT',
  '\\RECENT',
]);

/** Validates a user-entered label name on the client. Returns a user-facing error string, or `null` when valid. */
export function validateLabelNameClient(raw: string): string | null {
  const trimmed = raw.trim();
  if (!trimmed) return 'Enter a label name.';
  if (trimmed.length > 80) return 'Label name must be 80 characters or fewer.';
  if (/[\x00-\x1f\x7f]/.test(trimmed)) return 'Label name contains invalid characters.';
  const upper = trimmed.toUpperCase();
  if (FORBIDDEN_LABEL_NAMES.has(upper)) {
    return `"${trimmed}" is a reserved mailbox folder and cannot be created as a label.`;
  }
  if (
    RESERVED_SYSTEM_LABEL_NAMES.has(upper) ||
    upper.startsWith('CATEGORY_') ||
    upper.startsWith('\\')
  ) {
    return `"${trimmed}" is a reserved system label name.`;
  }
  return null;
}

/** Resolves a label's canonical `#rrggbb` swatch color to RGBA, falling back to `ink.accent`. */
export function resolveLabelSwatchColor(
  colorHex: string | null | undefined,
  ink: MailInk
): RGBA {
  return parseHex(colorHex) ?? ink.accent;
}

/** Resolves a thread row's `labelIds` against `allLabels` for its account in deterministic alphabetical order. */
export function resolveLabelsForRow(
  row: InboxRow,
  allLabels: readonly MailLabel[]
): MailLabel[] {
  const ids = row.thread.labelIds;
  if (!ids || ids.length === 0) return [];
  const byId = new Map<string, MailLabel>();
  for (const label of allLabels) {
    if (label.accountId === row.account.id) {
      byId.set(label.id, label);
    }
  }
  const resolved: MailLabel[] = [];
  for (const id of ids) {
    const found = byId.get(id);
    if (found) resolved.push(found);
  }
  return resolved.sort(
    (a, b) =>
      a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }) ||
      a.id.localeCompare(b.id)
  );
}
