// Primary filled action button (36px regular / 28px compact) with Noir/Atelier dot-primary, Neubrutal hard shadow, busy ProgressDot, and 0.96 press scale.
import React, { useState, type CSSProperties } from 'react';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, OPACITY, SPACE } from '../../theme/types';
import { ProgressDot } from './Cards';
import { MailIcon, type IconInput } from './Icons';

export type MailButtonRole = 'primary';
export type MailButtonSize = 'regular' | 'compact';

export interface MailButtonProps {
  readonly title: string;
  readonly icon?: IconInput;
  readonly role?: MailButtonRole;
  readonly size?: MailButtonSize;
  /** Shows ProgressDot and blocks clicks without fading opacity. */
  readonly busy?: boolean;
  /** Icon alone in narrow toolbars; title remains the accessibility label. */
  readonly iconOnly?: boolean;
  /** Tooltip ("Verb, key"). Defaults to title. */
  readonly help?: string;
  readonly disabled?: boolean;
  readonly type?: 'button' | 'submit' | 'reset';
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
  readonly 'data-testid'?: string;
}

export function MailButton({
  title,
  icon,
  size = 'regular',
  busy = false,
  iconOnly = false,
  help,
  disabled = false,
  type = 'button',
  onClick,
  className,
  style,
  'data-testid': testId,
}: MailButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const [pressed, setPressed] = useState(false);

  const enabled = !disabled;
  const hot = hovering && enabled && !busy;
  const active = pressed && enabled && !busy;
  const showIconOnly = iconOnly && icon !== undefined;
  const isDotPrimary = ink.style.primary === 'dot' && size === 'regular';

  const handleClick = (event: React.MouseEvent<HTMLButtonElement>): void => {
    if (disabled || busy) return;
    onClick?.(event);
  };

  // Speak original sentence case whenever label text-transform is uppercase
  const spokenLabel = showIconOnly || ink.style.label.uppercase ? title : undefined;
  const fillAlpha = active ? 0.84 : hot ? 0.92 : 1;
  const accentFill = rgbaToCss(withAlpha(ink.accent, ink.accent.a * fillAlpha));

  if (isDotPrimary) {
    const labelTypo = resolveRoleTypography(ink, 'body', 600, 'label');
    return (
      <button
        type={type}
        data-testid={testId}
        disabled={disabled}
        aria-busy={busy || undefined}
        aria-label={spokenLabel}
        title={help ?? title}
        onClick={handleClick}
        onMouseEnter={() => setHovering(true)}
        onMouseLeave={() => {
          setHovering(false);
          setPressed(false);
        }}
        onPointerDown={() => setPressed(true)}
        onPointerUp={() => setPressed(false)}
        onPointerCancel={() => setPressed(false)}
        className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: SPACE.s + SPACE.hair,
          minHeight: HEIGHT.regular,
          padding: 0,
          border: 'none',
          background: 'transparent',
          cursor: disabled || busy ? 'default' : 'pointer',
          borderRadius: ink.radius.control,
          opacity: enabled ? 1 : OPACITY.disabled,
          pointerEvents: busy ? 'none' : undefined,
          ...style,
        }}
      >
        <span
          aria-hidden="true"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: HEIGHT.regular,
            height: HEIGHT.regular,
            borderRadius: '9999px',
            backgroundColor: accentFill,
            transition: 'background-color 120ms ease-out',
            flexShrink: 0,
          }}
        >
          {busy ? (
            <ProgressDot color={ink.onAccent} decorative />
          ) : (
            <MailIcon
              icon={icon ?? 'arrow.right'}
              size={ICON_SIZE.control}
              weight={400}
              color={rgbaToCss(ink.onAccent)}
            />
          )}
        </span>
        {!showIconOnly && (
          <span
            className="woozy-role-label"
            style={{
              fontFamily: labelTypo.fontFamily,
              fontSize: labelTypo.fontSizePx,
              fontWeight: labelTypo.fontWeight,
              letterSpacing: labelTypo.letterSpacingPx,
              lineHeight: labelTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
              whiteSpace: 'nowrap',
              textDecoration: hot ? 'underline' : 'none',
              textUnderlineOffset: 3,
            }}
          >
            {title}
          </span>
        )}
      </button>
    );
  }

  const radius = size === 'regular' ? ink.radius.control : ink.radius.compact;
  const minHeight = size === 'regular' ? HEIGHT.regular : HEIGHT.compact;
  const typo = resolveRoleTypography(ink, size === 'regular' ? 'body' : 'note', 600, 'label');
  const hasLeadGlyph = (busy || icon !== undefined) && !showIconOnly;
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;

  return (
    <button
      type={type}
      data-testid={testId}
      disabled={disabled}
      aria-busy={busy || undefined}
      aria-label={spokenLabel}
      title={help ?? title}
      onClick={handleClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => {
        setHovering(false);
        setPressed(false);
      }}
      onPointerDown={() => setPressed(true)}
      onPointerUp={() => setPressed(false)}
      onPointerCancel={() => setPressed(false)}
      className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 6,
        minHeight,
        paddingLeft: hasLeadGlyph ? 12 : 14,
        paddingRight: 14,
        borderRadius: radius,
        backgroundColor: accentFill,
        color: rgbaToCss(ink.onAccent),
        border: outline ? `${outline.width}px solid ${rgbaToCss(outline.colour)}` : 'none',
        boxShadow: hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        letterSpacing: typo.letterSpacingPx,
        lineHeight: typo.lineHeightCss,
        whiteSpace: 'nowrap',
        cursor: disabled || busy ? 'default' : 'pointer',
        opacity: enabled ? 1 : OPACITY.disabled,
        pointerEvents: busy ? 'none' : undefined,
        ...style,
      }}
    >
      {busy ? (
        <ProgressDot color={ink.onAccent} decorative />
      ) : icon !== undefined ? (
        <MailIcon icon={icon} size={ICON_SIZE.control} weight={600} color={rgbaToCss(ink.onAccent)} />
      ) : null}
      {!showIconOnly && <span className="woozy-role-label">{title}</span>}
    </button>
  );
}
