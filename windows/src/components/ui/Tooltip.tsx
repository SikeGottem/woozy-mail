// Accessible themed Tooltip primitive with optional Windows shortcut KeyCapBadge and floating surface craft.
import React, {
  useCallback,
  useEffect,
  useId,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
} from 'react';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, STROKE } from '../../theme/types';
import { KeyCap } from './Cards';

export type TooltipPlacement = 'top' | 'bottom' | 'left' | 'right';

export interface TooltipProps {
  /** Primary tooltip text. Empty string disables rendering the floating tip. */
  readonly content: string;
  /** Optional Windows shortcut chord shown inside a compact keycap badge (e.g. "Ctrl+K"). */
  readonly shortcut?: string;
  readonly placement?: TooltipPlacement;
  /** Hover delay in milliseconds before showing (default 420ms; keyboard focus shows immediately). */
  readonly delayMs?: number;
  readonly disabled?: boolean;
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

function placementStyle(placement: TooltipPlacement): CSSProperties {
  switch (placement) {
    case 'bottom':
      return {
        top: '100%',
        left: '50%',
        transform: 'translateX(-50%)',
        marginTop: 6,
      };
    case 'left':
      return {
        right: '100%',
        top: '50%',
        transform: 'translateY(-50%)',
        marginRight: 6,
      };
    case 'right':
      return {
        left: '100%',
        top: '50%',
        transform: 'translateY(-50%)',
        marginLeft: 6,
      };
    case 'top':
    default:
      return {
        bottom: '100%',
        left: '50%',
        transform: 'translateX(-50%)',
        marginBottom: 6,
      };
  }
}

export function Tooltip({
  content,
  shortcut,
  placement = 'top',
  delayMs = 420,
  disabled = false,
  children,
  className,
  style,
}: TooltipProps): React.ReactElement {
  const ink = useInk();
  const tooltipId = useId();
  const [open, setOpen] = useState(false);
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const clearTimer = useCallback(() => {
    if (timerRef.current !== null) {
      clearTimeout(timerRef.current);
      timerRef.current = null;
    }
  }, []);

  const showDelayed = useCallback(() => {
    if (disabled || !content.trim()) return;
    clearTimer();
    if (delayMs <= 0) {
      setOpen(true);
      return;
    }
    timerRef.current = setTimeout(() => {
      timerRef.current = null;
      setOpen(true);
    }, delayMs);
  }, [clearTimer, content, delayMs, disabled]);

  const showImmediate = useCallback(() => {
    if (disabled || !content.trim()) return;
    clearTimer();
    setOpen(true);
  }, [clearTimer, content, disabled]);

  const hide = useCallback(() => {
    clearTimer();
    setOpen(false);
  }, [clearTimer]);

  useEffect(() => {
    return () => clearTimer();
  }, [clearTimer]);

  useEffect(() => {
    if (!open) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        setOpen(false);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [open]);

  const typo = resolveRoleTypography(ink, 'small', 500, 'body');
  const radius = ink.style.squareShapes ? 0 : ink.radius.compact;
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeWidth = boxEdgeWidth(ink, STROKE.edge(ink));

  return (
    <span
      className={className}
      onMouseEnter={showDelayed}
      onMouseLeave={hide}
      onFocus={showImmediate}
      onBlur={hide}
      aria-describedby={open ? tooltipId : undefined}
      style={{
        position: 'relative',
        display: 'inline-flex',
        alignItems: 'center',
        ...style,
      }}
    >
      {children}
      {open && content.trim().length > 0 && (
        <span
          id={tooltipId}
          role="tooltip"
          style={{
            position: 'absolute',
            zIndex: 180,
            pointerEvents: 'none',
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.s,
            padding: '5px 9px',
            borderRadius: radius,
            backgroundColor: rgbaToCss(ink.raised),
            border: `${edgeWidth}px solid ${rgbaToCss(edgeColor)}`,
            boxShadow: shadowsToCss(ink.floatingShadows),
            color: rgbaToCss(ink.primary),
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: typo.fontWeight,
            lineHeight: typo.lineHeightCss,
            whiteSpace: 'nowrap',
            ...placementStyle(placement),
          }}
        >
          <span>{content}</span>
          {shortcut && <KeyCap text={shortcut} variant="badge" />}
        </span>
      )}
    </span>
  );
}
