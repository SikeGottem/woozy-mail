// The small card for a new label or a change to one: its name, account, colour, and whether AI may add it to mail.
import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { BoxField, Dropdown, FloatingCard, LineField, MailButton, MailIcon, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { choiceMark, rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, STROKE } from '../../theme/types';
import type { MailLabel } from '../../types/models';
import { MAIL_LABEL_SWATCHES, validateLabelNameClient } from '../mail/labelPalette';
import type { MenuAnchor } from './UnfoldMenu';
import { useNoteStyle } from './UnfoldKit';
import { wordsStyle } from './unfoldStyle';

const WIDTH = 300;

export function LabelCard({
  label,
  anchor,
  onClose,
}: {
  /** The label to change, or null for a new one. */
  readonly label: MailLabel | null;
  readonly anchor: MenuAnchor;
  readonly onClose: () => void;
}): React.ReactElement {
  const ink = useInk();
  const note = useNoteStyle();
  const small = useNoteStyle('small');
  const { accounts, accountFilter, createUserLabel, updateUserLabel, setLabelAIRule, pushToast } = useApp();
  const [name, setName] = useState(label?.name ?? '');
  const [color, setColor] = useState(label?.colorHex ?? MAIL_LABEL_SWATCHES[7].hex);
  const [accountId, setAccountId] = useState(label?.accountId ?? accountFilter ?? accounts[0]?.id ?? '');
  const [auto, setAuto] = useState(Boolean(label?.autoApply));
  const [rule, setRule] = useState(label?.aiRule ?? '');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const ref = useRef<HTMLDivElement>(null);
  const back = useRef(typeof document === 'undefined' ? null : document.activeElement);
  const [top, setTop] = useState(anchor.bottom + 4);

  useLayoutEffect(() => {
    const height = ref.current?.getBoundingClientRect().height ?? 0;
    setTop(Math.max(8, Math.min(anchor.bottom + 4, window.innerHeight - height - 8)));
  }, [anchor.bottom]);

  const close = (): void => {
    onClose();
    if (back.current instanceof HTMLElement && back.current.isConnected) back.current.focus();
  };
  const closeRef = useRef(close);
  closeRef.current = close;

  useEffect(() => {
    const onDown = (event: MouseEvent): void => {
      const target = event.target as Element | null;
      if (target && (ref.current?.contains(target) || target.closest('[role="listbox"], [role="menu"]'))) return;
      closeRef.current();
    };
    document.addEventListener('mousedown', onDown, true);
    return () => document.removeEventListener('mousedown', onDown, true);
  }, []);

  const save = async (event: React.FormEvent): Promise<void> => {
    event.preventDefault();
    const bad = validateLabelNameClient(name);
    if (bad) return setError(bad);
    if (!accountId) return setError('Connect a mail account first.');
    const clean = name.trim();
    const cleanRule = rule.replace(/\s+/g, ' ').trim() || null;
    setBusy(true);
    setError(null);
    try {
      let saved: MailLabel;
      if (!label) {
        saved = await createUserLabel({ accountId, name: clean, colorHex: color });
      } else if (clean !== label.name || color !== (label.colorHex ?? null)) {
        saved = await updateUserLabel({ accountId, labelId: label.id, name: clean, colorHex: color });
      } else {
        saved = label;
      }
      if (auto !== Boolean(label?.autoApply) || cleanRule !== (label?.aiRule ?? null)) {
        saved = await setLabelAIRule({ accountId, labelId: saved.id, autoApply: auto, aiRule: cleanRule });
      }
      pushToast({ text: label ? `Updated label “${saved.name}”` : `Created label “${saved.name}”`, tone: 'done' });
      close();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Could not save the label.');
      setBusy(false);
    }
  };

  return createPortal(
    <div
      ref={ref}
      data-testid={label ? 'edit-label-card' : 'new-label-card'}
      onKeyDown={(e) => {
        e.stopPropagation();
        if (e.key === 'Escape') {
          e.preventDefault();
          close();
        }
      }}
      style={{
        position: 'fixed',
        top,
        left: Math.max(8, Math.min(anchor.left, window.innerWidth - WIDTH - 8)),
        zIndex: 140,
      }}
    >
      <FloatingCard width={WIDTH} role="dialog" aria-label={label ? 'Edit label' : 'New label'}>
        <form onSubmit={(e) => void save(e)} style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
          <span style={{ ...wordsStyle(ink, 15, 600), color: rgbaToCss(ink.primary) }}>
            {label ? 'Edit label' : 'New label'}
          </span>
          <BoxField
            label="Label name"
            value={name}
            onChange={(v) => {
              setName(v);
              setError(null);
            }}
            placeholder="Name"
            typeStyle="note"
            autoFocus
            bad={error !== null}
          />
          {!label && accounts.length > 1 && !accountFilter && (
            <Dropdown
              label="Account"
              value={accountId}
              options={accounts.map((a) => ({ value: a.id, label: a.label }))}
              onChange={setAccountId}
            />
          )}
          <div role="radiogroup" aria-label="Label colour" style={{ display: 'grid', gridTemplateColumns: 'repeat(6, 22px)', gap: 8 }}>
            {MAIL_LABEL_SWATCHES.map((swatch) => {
              const picked = color === swatch.hex;
              return (
                <button
                  key={swatch.hex}
                  type="button"
                  role="radio"
                  aria-checked={picked}
                  aria-label={swatch.name}
                  title={swatch.name}
                  onClick={() => setColor(swatch.hex)}
                  className="woozy-focusable"
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    width: 22,
                    height: 22,
                    padding: 0,
                    borderRadius: ink.style.squareShapes ? 0 : 9999,
                    backgroundColor: swatch.hex,
                    border: picked
                      ? `${STROKE.focus}px solid ${rgbaToCss(choiceMark(ink))}`
                      : `1px solid ${rgbaToCss(ink.rule)}`,
                    cursor: 'pointer',
                  }}
                >
                  {picked && <MailIcon icon="checkmark" size={11} color={swatch.gmailTextHex} />}
                </button>
              );
            })}
          </div>
          <label style={{ ...note, color: rgbaToCss(ink.primary), display: 'flex', alignItems: 'center', gap: SPACE.s, cursor: 'pointer' }}>
            <input
              type="checkbox"
              checked={auto}
              onChange={(e) => setAuto(e.target.checked)}
              style={{ margin: 0, accentColor: rgbaToCss(ink.accent) }}
            />
            Let AI add this label
          </label>
          <LineField label="What it is for" value={rule} onChange={setRule} placeholder="What it is for, such as invoices" typeStyle="note" />
          <span style={small}>AI adds it when it is sure, and suggests it when it is not.</span>
          {error && (
            <span role="alert" style={{ ...note, color: rgbaToCss(ink.red) }}>
              {error}
            </span>
          )}
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
            <MailButton title={label ? 'Save' : 'Create'} size="compact" type="submit" busy={busy} disabled={!name.trim()} />
            <TextButton title="Cancel" onClick={close} />
          </div>
        </form>
      </FloatingCard>
    </div>,
    document.body
  );
}
