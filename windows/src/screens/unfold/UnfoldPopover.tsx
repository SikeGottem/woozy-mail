// A small page that hangs under a word: closes on Esc or a click outside, takes focus when it opens and gives it back.
import React, { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { STROKE } from '../../theme/types';
import { pageFill } from './unfoldStyle';
import type { MenuAnchor } from './UnfoldMenu';

export interface UnfoldPopoverProps {
  readonly label: string;
  readonly anchor: MenuAnchor;
  readonly width: number;
  readonly height: number;
  readonly onClose: () => void;
  readonly children: ReactNode;
  readonly 'data-testid'?: string;
}

export function UnfoldPopover({
  label,
  anchor,
  width,
  height,
  onClose,
  children,
  'data-testid': testId,
}: UnfoldPopoverProps): React.ReactElement {
  const ink = useInk();
  const ref = useRef<HTMLDivElement>(null);
  const from = useRef<Element | null>(typeof document === 'undefined' ? null : document.activeElement);
  const close = useRef(onClose);
  close.current = onClose;
  const [at, setAt] = useState<{ left: number; top: number; height: number }>({ left: anchor.left, top: anchor.bottom + 4, height });

  useLayoutEffect(() => {
    const place = (): void => {
      const top = anchor.bottom + 4;
      const tall = Math.max(160, Math.min(height, window.innerHeight - top - 12));
      const middle = (anchor.left + anchor.right) / 2;
      setAt({
        left: Math.max(8, Math.min(middle - width / 2, window.innerWidth - width - 8)),
        top: Math.max(8, Math.min(top, window.innerHeight - tall - 8)),
        height: tall,
      });
    };
    place();
    window.addEventListener('resize', place);
    return () => window.removeEventListener('resize', place);
  }, [anchor, width, height]);

  useEffect(() => {
    ref.current?.focus({ preventScroll: true });
    const back = from.current;
    const onDown = (event: MouseEvent): void => {
      const el = event.target;
      // The word it hangs from closes it by itself.
      if (el instanceof Node && (ref.current?.contains(el) || back?.contains(el))) return;
      close.current();
    };
    document.addEventListener('mousedown', onDown, true);
    return () => {
      document.removeEventListener('mousedown', onDown, true);
      if (back instanceof HTMLElement && back.isConnected && (document.activeElement === document.body || document.activeElement === null)) {
        back.focus({ preventScroll: true });
      }
    };
  }, []);

  return createPortal(
    <div
      ref={ref}
      role="dialog"
      aria-label={label}
      tabIndex={-1}
      data-testid={testId}
      onKeyDown={(event) => {
        if (event.key === 'Escape' && !event.defaultPrevented) {
          event.preventDefault();
          close.current();
          if (from.current instanceof HTMLElement) from.current.focus({ preventScroll: true });
        }
        // Keys typed here belong to it, not to the page under it.
        event.stopPropagation();
      }}
      style={{
        ...pageFill(ink),
        position: 'fixed',
        left: at.left,
        top: at.top,
        width,
        height: at.height,
        overflow: 'hidden',
        outline: 'none',
        color: rgbaToCss(ink.primary),
        borderRadius: Math.min(ink.radius.box, 12),
        border: `${boxEdgeWidth(ink, STROKE.edge(ink))}px solid ${rgbaToCss(boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim))}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 120,
      }}
    >
      {children}
    </div>,
    document.body
  );
}
