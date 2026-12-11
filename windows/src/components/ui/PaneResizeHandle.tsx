// Resizable pane boundary maths (PaneMath) and invisible PaneResizeHandle with centered capsule hover hint, double-click reset, and keyboard arrow support.
import React, { useRef, useState, type CSSProperties } from 'react';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { ROOT_LAYOUT, SPACE } from '../../theme/types';

export type PaneBoundary =
  | 'mailList'
  | 'mailListWide'
  | 'todayStrip'
  | 'calendarColumn'
  | 'projects';

export const PANE_BOUNDARY_META: Record<
  PaneBoundary,
  { readonly floor: number; readonly label: string; readonly direction: 1 | -1 }
> = {
  mailList: { floor: 340, label: 'Resize mail list', direction: 1 },
  mailListWide: { floor: 330, label: 'Resize mail list', direction: 1 },
  todayStrip: { floor: 180, label: 'Resize today strip', direction: -1 },
  calendarColumn: { floor: 300, label: 'Resize calendar column', direction: 1 },
  projects: { floor: 290, label: 'Resize projects list', direction: 1 },
};

/** Pure pane width maths matching PaneResize.swift:61-95. */
export const PaneMath = {
  floor(boundary: PaneBoundary): number {
    return PANE_BOUNDARY_META[boundary].floor;
  },

  cap(boundary: PaneBoundary, windowWidth: number): number {
    switch (boundary) {
      case 'mailList':
      case 'mailListWide':
        return windowWidth * 0.6;
      case 'todayStrip':
      case 'projects':
        return windowWidth * 0.5;
      case 'calendarColumn':
        return 520;
    }
  },

  rest(boundary: PaneBoundary, emailBeside = false): number {
    switch (boundary) {
      case 'mailList':
      case 'mailListWide':
      case 'todayStrip':
        return 380;
      case 'calendarColumn':
        return emailBeside ? 360 : 400;
      case 'projects':
        return 400;
    }
  },

  defaultWidth(
    boundary: PaneBoundary,
    windowWidth: number,
    options: { eventStrip?: boolean; emailBeside?: boolean } = {}
  ): number {
    switch (boundary) {
      case 'mailList':
        return Math.min(440, Math.max(340, windowWidth * 0.34));
      case 'mailListWide':
        return Math.min(420, Math.max(330, windowWidth * 0.3));
      case 'todayStrip':
        return options.eventStrip ? 252 : 212;
      case 'calendarColumn':
        return options.emailBeside ? 300 : Math.min(360, Math.max(300, windowWidth * 0.27));
      case 'projects':
        return Math.min(360, Math.max(290, windowWidth * 0.26));
    }
  },

  range(
    boundary: PaneBoundary,
    windowWidth: number,
    options: { others?: number; emailBeside?: boolean } = {}
  ): { readonly min: number; readonly max: number } {
    const floor = this.floor(boundary);
    const room = windowWidth - (options.others ?? 0) - this.rest(boundary, options.emailBeside);
    return {
      min: floor,
      max: Math.max(floor, Math.min(this.cap(boundary, windowWidth), room)),
    };
  },

  width(
    boundary: PaneBoundary,
    windowWidth: number,
    stored: number | null | undefined,
    options: { others?: number; eventStrip?: boolean; emailBeside?: boolean } = {}
  ): number {
    if (stored === null || stored === undefined || !Number.isFinite(stored)) {
      return this.defaultWidth(boundary, windowWidth, options);
    }
    const { min, max } = this.range(boundary, windowWidth, options);
    return Math.min(Math.max(stored, min), max);
  },

  wideMail(
    windowWidth: number,
    list: number | null | undefined,
    strip: number | null | undefined,
    eventStrip: boolean,
    hasStrip = true
  ): { readonly list: number; readonly strip: number } {
    if (!hasStrip) {
      return { list: this.width('mailListWide', windowWidth, list), strip: 0 };
    }
    const resolvedStrip = this.width('todayStrip', windowWidth, strip, {
      others: this.floor('mailListWide'),
      eventStrip,
    });
    const resolvedList = this.width('mailListWide', windowWidth, list, {
      others: resolvedStrip,
    });
    return { list: resolvedList, strip: resolvedStrip };
  },
} as const;

// ---------------------------------------------------------------------------
// PaneResizeHandle (DESIGN.md:142, PaneResize.swift:138-201)
// ---------------------------------------------------------------------------

export interface PaneResizeHandleProps {
  readonly boundary?: PaneBoundary;
  readonly label?: string;
  readonly current: number;
  readonly min: number;
  readonly max: number;
  /** +1 when dragging right widens the pane; -1 when dragging left widens (Today strip). */
  readonly direction?: 1 | -1;
  /** Invisible hit zone width (default 8px per DESIGN.md:142). */
  readonly hitWidth?: number;
  /** Offset from top so the 32px titlebar double-click zoom region stays unobstructed. */
  readonly topOffset?: number;
  /** Horizontal offset for the visual pill inside the hit zone. */
  readonly hintShift?: number;
  readonly step?: number;
  readonly showHint?: boolean;
  readonly onResize: (width: number) => void;
  readonly onResizeEnd?: (width: number) => void;
  readonly onReset: () => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function PaneResizeHandle({
  boundary,
  label,
  current,
  min,
  max,
  direction,
  hitWidth = 8,
  topOffset = ROOT_LAYOUT.titleBarHeight,
  hintShift = 0,
  step = 24,
  showHint = false,
  onResize,
  onResizeEnd,
  onReset,
  className,
  style,
}: PaneResizeHandleProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const [dragging, setDragging] = useState(false);

  const dragOriginRef = useRef<{ clientX: number; startWidth: number } | null>(null);
  const latestWidthRef = useRef<number>(current);
  latestWidthRef.current = current;

  const effectiveDirection: 1 | -1 =
    direction ?? (boundary ? PANE_BOUNDARY_META[boundary].direction : 1);
  const ariaLabel = label ?? (boundary ? PANE_BOUNDARY_META[boundary].label : 'Resize pane');

  const clamp = (w: number): number => Math.min(Math.max(w, min), max);

  const handlePointerDown = (event: React.PointerEvent<HTMLDivElement>): void => {
    if (event.button !== 0) return;
    event.preventDefault();
    event.currentTarget.setPointerCapture(event.pointerId);
    dragOriginRef.current = { clientX: event.clientX, startWidth: current };
    setDragging(true);
  };

  const handlePointerMove = (event: React.PointerEvent<HTMLDivElement>): void => {
    const origin = dragOriginRef.current;
    if (!origin) return;
    const dx = event.clientX - origin.clientX;
    const next = clamp(origin.startWidth + effectiveDirection * dx);
    latestWidthRef.current = next;
    onResize(next);
  };

  const finishDrag = (event: React.PointerEvent<HTMLDivElement>): void => {
    if (!dragOriginRef.current) return;
    if (event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId);
    }
    dragOriginRef.current = null;
    setDragging(false);
    onResizeEnd?.(latestWidthRef.current);
  };

  const handleKeyDown = (event: React.KeyboardEvent<HTMLDivElement>): void => {
    if (event.key === 'ArrowRight') {
      event.preventDefault();
      const next = clamp(current + effectiveDirection * step);
      onResize(next);
      onResizeEnd?.(next);
    } else if (event.key === 'ArrowLeft') {
      event.preventDefault();
      const next = clamp(current - effectiveDirection * step);
      onResize(next);
      onResizeEnd?.(next);
    } else if (event.key === 'Home') {
      event.preventDefault();
      onResize(min);
      onResizeEnd?.(min);
    } else if (event.key === 'End') {
      event.preventDefault();
      onResize(max);
      onResizeEnd?.(max);
    } else if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault();
      onReset();
    }
  };

  const shown = hovering || dragging || showHint;

  return (
    <div
      role="separator"
      tabIndex={0}
      aria-orientation="vertical"
      aria-label={ariaLabel}
      aria-valuenow={Math.round(current)}
      aria-valuemin={Math.round(min)}
      aria-valuemax={Math.round(max)}
      aria-valuetext={`${Math.round(current)} pixels`}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      onPointerDown={handlePointerDown}
      onPointerMove={handlePointerMove}
      onPointerUp={finishDrag}
      onPointerCancel={finishDrag}
      onDoubleClick={onReset}
      onKeyDown={handleKeyDown}
      className={className ? `woozy-focusable ${className}` : 'woozy-focusable'}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: hitWidth,
        alignSelf: 'stretch',
        marginTop: topOffset,
        cursor: 'ew-resize',
        touchAction: 'none',
        flexShrink: 0,
        zIndex: 15,
        ...style,
      }}
    >
      <span
        aria-hidden="true"
        style={{
          display: 'block',
          width: dragging ? 2 : 3,
          height: dragging ? `calc(100% - ${SPACE.l * 2}px)` : 40,
          borderRadius: ink.style.squareShapes ? 0 : 9999,
          backgroundColor: rgbaToCss(withAlpha(ink.secondary, dragging ? 0.35 : 0.5)),
          transform: hintShift !== 0 ? `translateX(${hintShift}px)` : undefined,
          opacity: shown ? 1 : 0,
          transition: dragging
            ? 'opacity 120ms ease-out'
            : 'opacity 160ms ease-out, height 200ms cubic-bezier(0.22, 1, 0.36, 1), width 160ms ease-out',
          pointerEvents: 'none',
        }}
      />
    </div>
  );
}
