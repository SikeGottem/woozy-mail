// A plain menu of words that hangs from a word or a right-click: ticks, dividers, one level of submenu after another, arrow keys, Esc, and focus back to where it came from.
import React, { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { STROKE } from '../../theme/types';
import { Chevron, useNoteStyle } from './UnfoldKit';

export type UnfoldMenuItem =
  | { readonly kind: 'divider' }
  | {
      readonly kind?: 'item';
      readonly label: string;
      /** A tick is drawn, or its room is kept when false. */
      readonly checked?: boolean;
      readonly hint?: string;
      readonly disabled?: boolean;
      readonly onSelect: () => void;
    }
  | { readonly kind: 'sub'; readonly label: string; readonly items: readonly UnfoldMenuItem[] };

export interface MenuAnchor {
  readonly left: number;
  readonly right: number;
  readonly top: number;
  readonly bottom: number;
}

export function anchorOf(el: Element | null): MenuAnchor {
  const r = el?.getBoundingClientRect();
  return r ? { left: r.left, right: r.right, top: r.top, bottom: r.bottom } : { left: 8, right: 8, top: 8, bottom: 8 };
}

interface PanelProps {
  readonly label: string;
  readonly items: readonly UnfoldMenuItem[];
  readonly anchor: MenuAnchor;
  /** below: under the word. beside: a submenu, to the right of its row. left: to the left of the word. above: over it. */
  readonly place: 'below' | 'beside' | 'left' | 'above';
  readonly alignEnd?: boolean;
  readonly onClose: (all: boolean) => void;
}

const GAP = 4;
const MARGIN = 8;

function MenuPanel({ label, items, anchor, place, alignEnd = false, onClose }: PanelProps): React.ReactElement {
  const ink = useInk();
  const note = useNoteStyle();
  const ref = useRef<HTMLDivElement>(null);
  const [at, setAt] = useState<{ left: number; top: number } | null>(null);
  const [sub, setSub] = useState<{ index: number; anchor: MenuAnchor } | null>(null);
  const ticks = items.some((i) => i.kind !== 'divider' && i.kind !== 'sub' && i.checked !== undefined);

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const { width, height } = el.getBoundingClientRect();
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    let left = anchor.left;
    let top = anchor.bottom + GAP;
    if (place === 'beside') {
      left = anchor.right + 2 + width <= vw - MARGIN ? anchor.right + 2 : anchor.left - width - 2;
      top = anchor.top - 5;
    } else if (place === 'left') {
      left = anchor.left - width - MARGIN;
      top = anchor.top - 5;
    } else {
      if (alignEnd) left = anchor.right - width;
      if (place === 'above' || top + height > vh - MARGIN) {
        const over = anchor.top - GAP - height;
        if (over >= MARGIN) top = over;
      }
    }
    setAt({
      left: Math.max(MARGIN, Math.min(left, vw - width - MARGIN)),
      top: Math.max(MARGIN, Math.min(top, vh - height - MARGIN)),
    });
  }, [anchor, place, alignEnd, items.length]);

  const rows = useCallback(
    () => Array.from(ref.current?.querySelectorAll<HTMLButtonElement>(':scope > [role^="menuitem"]:not([aria-disabled="true"])') ?? []),
    []
  );

  // The first word is ready for the arrow keys; the ticked one when there is one.
  useEffect(() => {
    const all = rows();
    (all.find((el) => el.getAttribute('aria-checked') === 'true') ?? all[0])?.focus({ preventScroll: true });
  }, [rows]);

  const step = (by: 1 | -1): void => {
    const all = rows();
    if (all.length === 0) return;
    const i = all.indexOf(document.activeElement as HTMLButtonElement);
    all[(i + by + all.length) % all.length]?.focus();
  };

  const openSub = (index: number, el: Element): void => setSub({ index, anchor: anchorOf(el) });

  const onKeyDown = (event: React.KeyboardEvent): void => {
    // Nothing typed at a menu reaches the mail under it.
    event.stopPropagation();
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      step(event.key === 'ArrowDown' ? 1 : -1);
    } else if (event.key === 'Home' || event.key === 'End') {
      event.preventDefault();
      const all = rows();
      all[event.key === 'Home' ? 0 : all.length - 1]?.focus();
    } else if (event.key === 'Escape') {
      event.preventDefault();
      onClose(place !== 'beside');
    } else if (event.key === 'ArrowLeft' && place === 'beside') {
      event.preventDefault();
      onClose(false);
    } else if (event.key === 'ArrowRight') {
      const el = document.activeElement;
      const index = Number(el?.getAttribute('data-index'));
      if (el && items[index]?.kind === 'sub') {
        event.preventDefault();
        openSub(index, el);
      }
    } else if (event.key === 'Tab') {
      event.preventDefault();
      onClose(true);
    } else if (event.key.length === 1 && event.key !== ' ' && !event.ctrlKey && !event.metaKey) {
      const all = rows();
      const from = all.indexOf(document.activeElement as HTMLButtonElement) + 1;
      const wanted = event.key.toLowerCase();
      [...all.slice(from), ...all.slice(0, from)]
        .find((el) => (el.textContent ?? '').trim().toLowerCase().startsWith(wanted))
        ?.focus();
    }
  };

  return (
    <div
      ref={ref}
      role="menu"
      aria-label={label}
      data-unfold-menu=""
      onKeyDown={onKeyDown}
      style={{
        position: 'fixed',
        left: at?.left ?? 0,
        top: at?.top ?? 0,
        visibility: at ? 'visible' : 'hidden',
        minWidth: 190,
        maxWidth: 340,
        maxHeight: 'calc(100vh - 16px)',
        overflowY: 'auto',
        padding: 5,
        backgroundColor: rgbaToCss(ink.raised),
        color: rgbaToCss(ink.primary),
        borderRadius: Math.min(ink.radius.box, 12),
        border: `${boxEdgeWidth(ink, STROKE.edge(ink))}px solid ${rgbaToCss(boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim))}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 140,
      }}
    >
      {items.map((item, index) => {
        if (item.kind === 'divider') {
          return (
            <div
              key={`divider-${index}`}
              role="separator"
              style={{ height: 'var(--ink-hairline)', margin: '5px 8px', backgroundColor: rgbaToCss(ink.rule) }}
            />
          );
        }
        const tick = (on: boolean): React.ReactElement => (
          <span aria-hidden="true" style={{ width: 12, flexShrink: 0, fontSize: 12 }}>
            {on ? '✓' : ''}
          </span>
        );
        if (item.kind === 'sub') {
          const open = sub?.index === index;
          return (
            <React.Fragment key={item.label}>
              <button
                type="button"
                role="menuitem"
                tabIndex={-1}
                data-index={index}
                aria-haspopup="menu"
                aria-expanded={open}
                className="unfold-menu-item"
                style={{ fontFamily: note.fontFamily, fontSize: note.fontSize }}
                onMouseEnter={(e) => {
                  e.currentTarget.focus({ preventScroll: true });
                  openSub(index, e.currentTarget);
                }}
                onClick={(e) => openSub(index, e.currentTarget)}
              >
                {ticks && tick(false)}
                <span style={{ flex: 1 }}>{item.label}</span>
                <Chevron right />
              </button>
              {open && (
                <MenuPanel
                  label={item.label}
                  items={item.items}
                  anchor={sub.anchor}
                  place="beside"
                  onClose={(all) => {
                    setSub(null);
                    if (all) onClose(true);
                    else rows().find((el) => el.getAttribute('data-index') === String(index))?.focus();
                  }}
                />
              )}
            </React.Fragment>
          );
        }
        return (
          <button
            key={`${item.label}-${index}`}
            type="button"
            role={item.checked !== undefined ? 'menuitemradio' : 'menuitem'}
            aria-checked={item.checked}
            aria-disabled={item.disabled || undefined}
            tabIndex={-1}
            data-index={index}
            className="unfold-menu-item"
            style={{ fontFamily: note.fontFamily, fontSize: note.fontSize }}
            onMouseEnter={(e) => {
              setSub(null);
              if (!item.disabled) e.currentTarget.focus({ preventScroll: true });
            }}
            onClick={() => {
              if (item.disabled) return;
              onClose(true);
              item.onSelect();
            }}
          >
            {ticks && tick(item.checked === true)}
            <span className="unfold-cut" style={{ flex: 1 }}>
              {item.label}
            </span>
            {item.hint && (
              <span aria-hidden="true" style={{ color: rgbaToCss(ink.secondary), paddingLeft: 16 }}>
                {item.hint}
              </span>
            )}
          </button>
        );
      })}
    </div>
  );
}

export interface UnfoldMenuProps {
  readonly label: string;
  readonly items: readonly UnfoldMenuItem[];
  readonly anchor: MenuAnchor;
  readonly place?: 'below' | 'left' | 'above';
  readonly alignEnd?: boolean;
  readonly onClose: () => void;
}

/** Shows a menu until something is picked, Esc is pressed or a click lands outside it. */
export function UnfoldMenu({ label, items, anchor, place = 'below', alignEnd, onClose }: UnfoldMenuProps): React.ReactElement {
  const from = useRef<Element | null>(typeof document === 'undefined' ? null : document.activeElement);
  const close = useRef(onClose);
  close.current = onClose;

  useEffect(() => {
    const onDown = (event: MouseEvent): void => {
      if (event.target instanceof Element && event.target.closest('[data-unfold-menu]')) return;
      close.current();
    };
    const onBlur = (): void => close.current();
    document.addEventListener('mousedown', onDown, true);
    window.addEventListener('blur', onBlur);
    window.addEventListener('resize', onBlur);
    return () => {
      document.removeEventListener('mousedown', onDown, true);
      window.removeEventListener('blur', onBlur);
      window.removeEventListener('resize', onBlur);
    };
  }, []);

  return createPortal(
    <MenuPanel
      label={label}
      items={items}
      anchor={anchor}
      place={place}
      alignEnd={alignEnd}
      onClose={() => {
        const back = from.current;
        close.current();
        if (back instanceof HTMLElement && back.isConnected) back.focus({ preventScroll: true });
      }}
    />,
    document.body
  );
}
