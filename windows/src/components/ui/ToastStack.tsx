// ToastStack rendering newest 2 toasts at the bottom of the active sheet with Undo, optional Change button, and SVG CountdownRing.
import React, { useEffect, useState, type CSSProperties } from 'react';
import {
  boxEdge,
  boxEdgeWidth,
  forToastInk,
  rgbaToCss,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { InkScope, useInk } from '../../theme/ThemeProvider';
import { SPACE, STROKE, type ToastTone } from '../../theme/types';
import { Dot } from './Cards';
import { TextButton } from './TextButton';

export interface ToastItem {
  readonly id: string;
  readonly text: string;
  /** Optional explicit tone override; defaults to text-based inference. */
  readonly tone?: ToastTone;
  /** Primary action word (e.g. "Undo"). */
  readonly action?: string;
  /** Optional second doing word before action (e.g. "Change"). */
  readonly extra?: string;
  /** When set (held sends), renders circular SVG CountdownRing emptying over durationMs. */
  readonly countdownMs?: number;
  readonly onAction?: () => void;
  readonly onExtra?: () => void;
}

const NOTE_PREFIXES = [
  'Send or discard',
  'Still sending',
  'None of',
  'This one can only',
  'Reply kept',
  'Writing a new reply',
  'Sending to',
  'Sending reply to',
  'Send cancelled',
] as const;

const FAILED_PREFIXES = [
  "Couldn't",
  'Could not',
  "Can't",
  'Cannot',
  'Not ',
  'Failed',
  'Unable to',
  'Error',
] as const;

/** Determine toast dot tone from its text (exact parity with RootView.swift:368-373). */
export function getToastTone(text: string): ToastTone {
  if (FAILED_PREFIXES.some((prefix) => text.startsWith(prefix))) {
    return 'failed';
  }
  if (NOTE_PREFIXES.some((prefix) => text.startsWith(prefix))) {
    return 'note';
  }
  return 'done';
}

// ---------------------------------------------------------------------------
// CountdownRing (Components.swift:1598-1620)
// ---------------------------------------------------------------------------

export interface CountdownRingProps {
  readonly durationMs: number;
  /** Static fraction for snapshot rendering (e.g. 0.7). */
  readonly staticProgress?: number;
}

export function CountdownRing({
  durationMs,
  staticProgress,
}: CountdownRingProps): React.ReactElement {
  const ink = useInk();
  const [draining, setDraining] = useState(false);

  const size = 14;
  const strokeW = STROKE.ring; // 2px
  const r = (size - strokeW) / 2;
  const circumference = 2 * Math.PI * r;

  useEffect(() => {
    if (staticProgress !== undefined) return;
    const raf = requestAnimationFrame(() => setDraining(true));
    return () => cancelAnimationFrame(raf);
  }, [durationMs, staticProgress]);

  const offset =
    staticProgress !== undefined
      ? circumference * (1 - Math.min(1, Math.max(0, staticProgress)))
      : draining
        ? circumference
        : 0;

  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox={`0 0 ${size} ${size}`}
      style={{ display: 'inline-block', flexShrink: 0, transform: 'rotate(-90deg)' }}
    >
      <circle
        cx={size / 2}
        cy={size / 2}
        r={r}
        fill="none"
        stroke={rgbaToCss(ink.rule)}
        strokeWidth={strokeW}
      />
      <circle
        cx={size / 2}
        cy={size / 2}
        r={r}
        fill="none"
        stroke={rgbaToCss(ink.accent)}
        strokeWidth={strokeW}
        strokeLinecap="round"
        strokeDasharray={circumference}
        strokeDashoffset={offset}
        style={{
          transition:
            staticProgress === undefined && draining
              ? `stroke-dashoffset ${Math.max(0, durationMs)}ms linear`
              : 'none',
        }}
      />
    </svg>
  );
}

// ---------------------------------------------------------------------------
// ToastCard (rendered inside InkScope with forToastInk)
// ---------------------------------------------------------------------------

function ToastFace({ toast }: { readonly toast: ToastItem }): React.ReactElement {
  const ink = useInk();
  const typo = resolveRoleTypography(ink, 'note', 400, 'body');
  const tone = toast.tone ?? getToastTone(toast.text);
  const dotColor = tone === 'done' ? ink.green : tone === 'failed' ? ink.red : null;

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const interactive = Boolean(toast.action || toast.extra);

  return (
    <div
      role="status"
      aria-live="polite"
      className="woozy-animate-toast"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        maxWidth: 400,
        width: '100%',
        paddingLeft: SPACE.l,
        paddingRight: SPACE.l,
        paddingTop: SPACE.m,
        paddingBottom: SPACE.m,
        backgroundColor: rgbaToCss(ink.raised),
        color: rgbaToCss(ink.primary),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        pointerEvents: interactive ? 'auto' : 'none',
      }}
    >
      {toast.countdownMs !== undefined ? (
        <CountdownRing durationMs={toast.countdownMs} />
      ) : dotColor !== null ? (
        <Dot color={dotColor} size={8} />
      ) : null}

      <span
        style={{
          flex: 1,
          minWidth: 0,
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: typo.lineHeightCss,
          color: rgbaToCss(ink.primary),
          display: '-webkit-box',
          WebkitLineClamp: 2,
          WebkitBoxOrient: 'vertical',
          overflow: 'hidden',
        }}
      >
        {toast.text}
      </span>

      {(toast.action || toast.extra) && (
        <div
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.l,
            flexShrink: 0,
            marginTop: -SPACE.s,
            marginBottom: -SPACE.s,
          }}
        >
          {toast.extra && (
            <TextButton
              title={toast.extra}
              tone="accent"
              help="Change it first"
              onClick={toast.onExtra}
            />
          )}
          {toast.action && (
            <TextButton
              title={toast.action}
              tone="accent"
              help={toast.action === 'Undo' ? 'Undo, Ctrl+Z' : `${toast.action}, Ctrl+Z`}
              onClick={toast.onAction}
            />
          )}
        </div>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// ToastStack (RootView.swift:338-361)
// ---------------------------------------------------------------------------

export interface ToastStackProps {
  readonly toasts: readonly ToastItem[];
  readonly maxVisible?: number;
  readonly bottomPadding?: number;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Shows the newest toasts stacked cleanly at the bottom-center of the active sheet. */
export function ToastStack({
  toasts,
  maxVisible = 2,
  bottomPadding = SPACE.xl,
  className,
  style,
}: ToastStackProps): React.ReactElement | null {
  const ink = useInk();
  const limit = Math.max(1, maxVisible);
  const visible = toasts.slice(-limit).reverse();
  if (visible.length === 0) return null;

  const toastInk = forToastInk(ink);

  return (
    <div
      className={className}
      style={{
        position: 'absolute',
        left: 0,
        right: 0,
        bottom: 0,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        gap: SPACE.s,
        paddingBottom: bottomPadding,
        paddingLeft: SPACE.l,
        paddingRight: SPACE.l,
        pointerEvents: 'none',
        zIndex: 40,
        ...style,
      }}
    >
      <div
        style={{
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'stretch',
          gap: SPACE.s,
          maxWidth: 400,
        }}
      >
        {visible.map((toast) => (
          <InkScope key={toast.id} ink={toastInk}>
            <ToastFace toast={toast} />
          </InkScope>
        ))}
      </div>
    </div>
  );
}
