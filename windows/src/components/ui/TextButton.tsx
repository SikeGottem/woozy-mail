// Edge-hung text action button (quiet, accent, destructive) with leaves external arrow and underlinedInk style support.
import React, { useState, type CSSProperties } from 'react';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, OPACITY, SPACE } from '../../theme/types';
import { ProgressDot } from './Cards';
import { MailIcon, type IconInput } from './Icons';
import type { MailButtonSize } from './MailButton';

export type TextButtonTone = 'quiet' | 'accent' | 'destructive';

export interface TextButtonProps {
  readonly title: string;
  readonly tone?: TextButtonTone;
  /** Marks a link leaving the app with a trailing arrow.up.right glyph. */
  readonly leaves?: boolean;
  readonly size?: MailButtonSize;
  readonly icon?: IconInput;
  /** Allows middle-ellipsis truncation for external text (e.g. search queries). */
  readonly cuts?: boolean;
  readonly busy?: boolean;
  /** Tooltip ("Verb, key"). Omit for no tooltip. */
  readonly help?: string;
  readonly disabled?: boolean;
  readonly type?: 'button' | 'submit' | 'reset';
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
  readonly 'data-testid'?: string;
}

export function TextButton({
  title,
  tone = 'quiet',
  leaves = false,
  size = 'compact',
  icon,
  cuts = false,
  busy = false,
  help,
  disabled = false,
  type = 'button',
  onClick,
  className,
  style,
  'data-testid': dataTestId,
}: TextButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const enabled = !disabled;
  const hot = hovering && enabled && !busy;
  const radius = size === 'compact' ? ink.radius.compact : ink.radius.control;
  const minHeight = size === 'compact' ? HEIGHT.compact : HEIGHT.regular;
  const weight = tone === 'accent' && !leaves ? 600 : 400;
  const typo = resolveRoleTypography(ink, size === 'compact' ? 'note' : 'body', weight, 'label');

  const textRgba =
    tone === 'quiet'
      ? ink.secondary
      : tone === 'destructive'
        ? ink.red
        : ink.style.links === 'underlinedInk'
          ? ink.primary
          : ink.accentText;

  const hoverBg =
    tone === 'destructive' ? rgbaToCss(withAlpha(ink.red, 0.1)) : rgbaToCss(ink.hover);

  const underlined =
    (tone === 'accent' && ink.style.links === 'underlinedInk') ||
    (ink.style.links === 'underlinedInk' && tone !== 'quiet') ||
    (leaves && hot);

  const handleClick = (event: React.MouseEvent<HTMLButtonElement>): void => {
    if (disabled || busy) return;
    onClick?.(event);
  };

  return (
    <button
      type={type}
      data-testid={dataTestId}
      disabled={disabled}
      aria-busy={busy || undefined}
      aria-label={ink.style.label.uppercase ? title : undefined}
      title={help}
      onClick={handleClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: SPACE.xs,
        minHeight,
        paddingLeft: EDGE.word,
        paddingRight: EDGE.word,
        marginLeft: -EDGE.word,
        marginRight: -EDGE.word,
        borderRadius: radius,
        border: 'none',
        backgroundColor: hot ? hoverBg : 'transparent',
        color: rgbaToCss(textRgba),
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        letterSpacing: typo.letterSpacingPx,
        lineHeight: typo.lineHeightCss,
        whiteSpace: 'nowrap',
        maxWidth: cuts ? '100%' : undefined,
        cursor: disabled || busy ? 'default' : 'pointer',
        opacity: enabled ? 1 : OPACITY.disabled,
        pointerEvents: busy ? 'none' : undefined,
        ...style,
      }}
    >
      {busy ? (
        <ProgressDot color={textRgba} decorative />
      ) : icon !== undefined ? (
        <MailIcon icon={icon} size={ICON_SIZE.inline} weight={500} color={rgbaToCss(textRgba)} />
      ) : null}
      <span
        className="woozy-role-label"
        style={{
          overflow: cuts ? 'hidden' : undefined,
          textOverflow: cuts ? 'ellipsis' : undefined,
          textDecoration: underlined ? 'underline' : 'none',
          textUnderlineOffset: 3,
        }}
      >
        {title}
      </span>
      {leaves && (
        <MailIcon icon="arrow.up.right" size={ICON_SIZE.inline} weight={500} color={rgbaToCss(textRgba)} />
      )}
    </button>
  );
}
