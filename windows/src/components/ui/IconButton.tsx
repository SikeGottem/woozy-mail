// Square IconButton (28px / 36px), Liquid Glass GlassIconButton, ToolButton, and ToolGroup matching docs/DESIGN.md.
import React, { useState, type CSSProperties, type ReactNode } from 'react';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, OPACITY, SPACE, STROKE, type RGBA } from '../../theme/types';
import { LoudTick, ProgressDot } from './Cards';
import { MailIcon, type IconInput } from './Icons';

export type IconButtonSize = 'compact' | 'regular';

export interface IconButtonProps {
  readonly icon: IconInput;
  readonly label: string;
  /** Tooltip in "Verb, key" format (e.g. "Archive, E"). */
  readonly help: string;
  readonly size?: IconButtonSize;
  /** Selected / active state (renders glyph in accentText or onColour). */
  readonly on?: boolean;
  readonly onColour?: string | RGBA;
  /** Custom resting colour (e.g. New email uses accentGlyph). */
  readonly glyph?: string | RGBA;
  readonly busy?: boolean;
  /** Renders LoudTick in Neubrutal style for task checkboxes. */
  readonly tick?: boolean;
  readonly disabled?: boolean;
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
  readonly 'data-testid'?: string;
}

export function IconButton({
  icon,
  label,
  help,
  size = 'compact',
  on = false,
  onColour,
  glyph,
  busy = false,
  tick = false,
  disabled = false,
  onClick,
  className,
  style,
  'data-testid': testId,
}: IconButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const enabled = !disabled;
  const hot = hovering && enabled && !busy;
  const side = size === 'compact' ? HEIGHT.compact : HEIGHT.regular;
  const radius = size === 'compact' ? ink.radius.compact : ink.radius.control;

  const resolveColor = (c?: string | RGBA): string | undefined =>
    c === undefined ? undefined : typeof c === 'string' ? c : rgbaToCss(c);

  const glyphColor = on
    ? (resolveColor(onColour) ?? rgbaToCss(ink.accentText))
    : (resolveColor(glyph) ?? rgbaToCss(ink.increaseContrast ? ink.primary : ink.secondary));

  const iconName = typeof icon === 'string' ? icon : '';

  const handleClick = (event: React.MouseEvent<HTMLButtonElement>): void => {
    if (disabled || busy) return;
    onClick?.(event);
  };

  return (
    <button
      type="button"
      data-testid={testId}
      disabled={disabled}
      aria-label={label}
      aria-pressed={on || undefined}
      aria-busy={busy || undefined}
      title={help}
      onClick={handleClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: side,
        height: side,
        padding: 0,
        border: 'none',
        borderRadius: radius,
        backgroundColor: hot ? rgbaToCss(ink.buttonFill) : 'transparent',
        cursor: disabled || busy ? 'default' : 'pointer',
        opacity: enabled ? 1 : OPACITY.disabled,
        pointerEvents: busy ? 'none' : undefined,
        flexShrink: 0,
        ...style,
      }}
    >
      {busy ? (
        <ProgressDot decorative />
      ) : tick && ink.style.loud !== null ? (
        <LoudTick
          done={iconName.startsWith('checkmark')}
          started={iconName === 'circle.dotted'}
          size={ICON_SIZE.control + 2}
        />
      ) : (
        <MailIcon icon={icon} size={ICON_SIZE.control} weight={500} color={glyphColor} />
      )}
    </button>
  );
}

// ---------------------------------------------------------------------------
// GlassIconButton (Components.swift:444-470)
// ---------------------------------------------------------------------------

export interface GlassIconButtonProps {
  readonly icon: IconInput;
  readonly label: string;
  readonly help: string;
  readonly disabled?: boolean;
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** 36px circular close / back button on Liquid Glass (bare in lined styles, block-outlined in Neubrutal/Swiss). */
export function GlassIconButton({
  icon,
  label,
  help,
  disabled = false,
  onClick,
  className,
  style,
}: GlassIconButtonProps): React.ReactElement {
  const ink = useInk();
  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;
  const isFlat = ink.style.flatTools;
  const useGlass = !isLined && !outline && !isFlat;

  const surfaceStyle: CSSProperties = isLined
    ? { backgroundColor: 'transparent', border: 'none' }
    : outline
      ? {
          backgroundColor: rgbaToCss(ink.raised),
          border: `${outline.width}px solid ${rgbaToCss(outline.colour)}`,
          boxShadow: hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
        }
      : isFlat
        ? { backgroundColor: rgbaToCss(ink.wash), border: 'none' }
        : {};

  const classes = [
    'woozy-focusable',
    'woozy-pressable',
    useGlass ? 'woozy-liquid-glass' : '',
    className ?? '',
  ]
    .filter(Boolean)
    .join(' ');

  return (
    <button
      type="button"
      disabled={disabled}
      aria-label={label}
      title={help}
      onClick={onClick}
      className={classes}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: HEIGHT.regular,
        height: HEIGHT.regular,
        padding: 0,
        borderRadius: isLined ? 0 : '9999px',
        color: rgbaToCss(ink.primary),
        cursor: disabled ? 'default' : 'pointer',
        flexShrink: 0,
        ...surfaceStyle,
        ...style,
      }}
    >
      <MailIcon icon={icon} size={ICON_SIZE.control} weight={600} color={rgbaToCss(ink.primary)} />
    </button>
  );
}

// ---------------------------------------------------------------------------
// ToolButton & ToolGroup (Components.swift:474-549)
// ---------------------------------------------------------------------------

export interface ToolButtonProps {
  readonly title: string;
  readonly icon: IconInput;
  /** Shortcut key appended to tooltip as "Title, key". */
  readonly shortcutKey?: string;
  readonly compact?: boolean;
  readonly dense?: boolean;
  readonly tint?: string | RGBA;
  readonly busy?: boolean;
  readonly help?: string;
  readonly disabled?: boolean;
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
  readonly 'data-testid'?: string;
}

export function ToolButton({
  title,
  icon,
  shortcutKey,
  compact = false,
  dense = false,
  tint,
  busy = false,
  help,
  disabled = false,
  onClick,
  className,
  style,
  'data-testid': testId,
}: ToolButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const typo = resolveRoleTypography(ink, 'body', 400, 'label');

  const fg = rgbaToCss(ink.increaseContrast ? ink.primary : ink.secondary);
  const iconColor = tint === undefined ? fg : typeof tint === 'string' ? tint : rgbaToCss(tint);
  const tooltip = help ?? (shortcutKey ? `${title}, ${shortcutKey}` : title);
  const enabled = !disabled;

  return (
    <button
      type="button"
      data-testid={testId}
      disabled={disabled}
      aria-label={title}
      aria-busy={busy || undefined}
      title={tooltip}
      onClick={(e) => {
        if (!disabled && !busy) onClick?.(e);
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 7,
        height: HEIGHT.regular - 2 * SPACE.hair,
        paddingLeft: dense && compact ? 9 : 12,
        paddingRight: dense && compact ? 9 : 12,
        border: 'none',
        borderRadius: ink.radius.control,
        backgroundColor: hovering && enabled && !busy ? rgbaToCss(ink.hover) : 'transparent',
        color: fg,
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        letterSpacing: typo.letterSpacingPx,
        lineHeight: typo.lineHeightCss,
        whiteSpace: 'nowrap',
        cursor: disabled || busy ? 'default' : 'pointer',
        ...style,
      }}
    >
      {busy ? (
        <span style={{ display: 'inline-flex', alignItems: 'center', justifyContent: 'center', width: ICON_SIZE.control, height: ICON_SIZE.control }}>
          <ProgressDot decorative />
        </span>
      ) : (
        <MailIcon icon={icon} size={ICON_SIZE.control} weight={500} color={iconColor} />
      )}
      {!compact && <span className="woozy-role-label">{title}</span>}
    </button>
  );
}

export interface ToolGroupProps {
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function ToolGroup({ children, className, style }: ToolGroupProps): React.ReactElement {
  const ink = useInk();
  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;
  const isFlat = ink.style.flatTools;
  const useGlass = !isLined && !outline && !isFlat;

  const surfaceStyle: CSSProperties = isLined
    ? {
        backgroundColor: 'transparent',
        border: `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`,
      }
    : outline
      ? {
          backgroundColor: rgbaToCss(ink.raised),
          border: `${outline.width}px solid ${rgbaToCss(outline.colour)}`,
          boxShadow: hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
        }
      : isFlat
        ? {
            backgroundColor: rgbaToCss(ink.wash),
            border: 'none',
          }
        : {};

  const classes = [useGlass ? 'woozy-liquid-glass' : '', className ?? ''].filter(Boolean).join(' ');

  return (
    <div
      role="toolbar"
      className={classes || undefined}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        padding: SPACE.hair,
        borderRadius: ink.radius.card,
        ...surfaceStyle,
        ...style,
      }}
    >
      {children}
    </div>
  );
}
