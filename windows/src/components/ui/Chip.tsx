// Chip control supporting choice, add, detail, and file variants matching Controls.swift and docs/DESIGN.md.
import React, { useState, type CSSProperties, type ReactNode } from 'react';
import { composite, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, OPACITY, SPACE, STROKE } from '../../theme/types';
import { ProgressDot } from './Cards';
import { MailIcon, type IconInput } from './Icons';

export type ChipKind = 'choice' | 'add' | 'detail' | 'file';

export interface ChipProps {
  readonly kind?: ChipKind;
  readonly title: string;
  /** Glyph for file (14px) or detail (12px) chips. */
  readonly icon?: IconInput;
  /** Picked / active state (choice chips). */
  readonly on?: boolean;
  readonly busy?: boolean;
  /** Secondary detail text (e.g. file size on file chips). */
  readonly detail?: string;
  /** Optional trailing element (e.g. remove xmark on file chips). */
  readonly trailing?: ReactNode;
  readonly label?: string;
  readonly help?: string;
  readonly disabled?: boolean;
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Middle-truncate long filenames preserving the file extension. */
function truncateMiddle(text: string, maxChars = 28): string {
  if (text.length <= maxChars) return text;
  const keepStart = Math.ceil((maxChars - 1) * 0.6);
  const keepEnd = maxChars - 1 - keepStart;
  return `${text.slice(0, keepStart)}…${text.slice(text.length - keepEnd)}`;
}

export function Chip({
  kind = 'choice',
  title,
  icon,
  on = false,
  busy = false,
  detail,
  trailing,
  label,
  help,
  disabled = false,
  onClick,
  className,
  style,
}: ChipProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const enabled = !disabled;
  const hot = hovering && enabled && !busy;
  const filled = kind === 'file' || kind === 'detail';
  const invertedPick = kind === 'choice' && on && ink.style.selection === 'inverted';
  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;

  const noteRegular = resolveRoleTypography(ink, 'note', 400, kind === 'file' ? 'body' : 'label');
  const noteBold = resolveRoleTypography(ink, 'note', 600, kind === 'file' ? 'body' : 'label');

  let bgRgba =
    kind === 'file' || kind === 'detail'
      ? isLined
        ? hot
          ? ink.hover
          : { r: 0, g: 0, b: 0, a: 0 }
        : hot
          ? ink.buttonFill
          : ink.wash
      : kind === 'add'
        ? hot
          ? ink.hover
          : { r: 0, g: 0, b: 0, a: 0 }
        : on
          ? ink.selection
          : hot
            ? ink.hover
            : { r: 0, g: 0, b: 0, a: 0 };

  if (invertedPick) {
    bgRgba = ink.primary;
  } else if (filled && hard !== null) {
    // Back translucent wash with raised so hard shadow never bleeds through
    bgRgba = composite(bgRgba, ink.raised);
  }

  let border: string | undefined;
  if (filled && isLined) {
    border = `${STROKE.outline}px solid ${rgbaToCss(hot ? ink.secondary : ink.rule)}`;
  } else if (outline && (filled || (kind === 'choice' && on))) {
    border = `${outline.width}px solid ${rgbaToCss(outline.colour)}`;
  } else if (ink.increaseContrast && (filled || !on)) {
    border = `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`;
  }

  const boxShadow =
    filled && !isLined && hard
      ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
      : undefined;

  const fgColor = invertedPick
    ? rgbaToCss(ink.paper)
    : kind === 'add' && !hot
      ? rgbaToCss(ink.secondary)
      : rgbaToCss(ink.primary);

  const secondaryColor = invertedPick ? rgbaToCss({ ...ink.paper, a: 0.78 }) : rgbaToCss(ink.secondary);

  const gap = kind === 'file' ? SPACE.s : kind === 'detail' ? SPACE.xs : 6;
  const padX = kind === 'file' ? 10 : kind === 'detail' ? SPACE.s : EDGE.word;
  const hang = filled ? 0 : -EDGE.word;
  const accessibleLabel =
    label ?? (kind === 'add' || kind === 'detail' ? `Add ${title.toLowerCase()}` : title);

  return (
    <button
      type="button"
      disabled={disabled}
      aria-label={accessibleLabel}
      aria-pressed={kind === 'choice' ? on : undefined}
      aria-busy={busy || undefined}
      title={help ?? (kind === 'file' ? title : undefined)}
      onClick={(e) => {
        if (!disabled && !busy) onClick?.(e);
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap,
        minHeight: HEIGHT.compact,
        paddingLeft: padX,
        paddingRight: padX,
        marginLeft: hang,
        marginRight: hang,
        borderRadius: ink.radius.compact,
        backgroundColor: rgbaToCss(bgRgba),
        border: border ?? 'none',
        boxShadow,
        color: fgColor,
        cursor: disabled || busy ? 'default' : 'pointer',
        opacity: enabled ? 1 : OPACITY.disabled,
        whiteSpace: 'nowrap',
        maxWidth: kind === 'file' ? '100%' : undefined,
        ...style,
      }}
    >
      {busy ? (
        <span
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: kind === 'file' ? 16 : undefined,
          }}
        >
          <ProgressDot color={invertedPick ? ink.paper : ink.accent} decorative />
        </span>
      ) : kind === 'file' && icon !== undefined ? (
        <span style={{ display: 'inline-flex', alignItems: 'center', justifyContent: 'center', width: 16 }}>
          <MailIcon icon={icon} size={ICON_SIZE.control} weight={500} color={secondaryColor} />
        </span>
      ) : kind === 'detail' && icon !== undefined ? (
        <MailIcon icon={icon} size={ICON_SIZE.inline} weight={500} color={secondaryColor} />
      ) : kind === 'add' ? (
        <MailIcon icon="plus" size={ICON_SIZE.inline} weight={600} color={fgColor} />
      ) : null}

      {kind === 'file' ? (
        <>
          <span
            style={{
              fontFamily: noteRegular.fontFamily,
              fontSize: noteRegular.fontSizePx,
              fontWeight: noteRegular.fontWeight,
              lineHeight: noteRegular.lineHeightCss,
              color: fgColor,
            }}
          >
            {truncateMiddle(title)}
          </span>
          {detail && (
            <span
              style={{
                fontFamily: noteRegular.fontFamily,
                fontSize: noteRegular.fontSizePx,
                fontWeight: noteRegular.fontWeight,
                lineHeight: noteRegular.lineHeightCss,
                color: secondaryColor,
                flexShrink: 0,
              }}
            >
              {detail}
            </span>
          )}
        </>
      ) : kind === 'choice' ? (
        <span style={{ display: 'inline-grid', placeItems: 'center' }}>
          <span
            aria-hidden="true"
            className="woozy-role-label"
            style={{
              gridArea: '1 / 1',
              visibility: 'hidden',
              fontFamily: noteBold.fontFamily,
              fontSize: noteBold.fontSizePx,
              fontWeight: noteBold.fontWeight,
              letterSpacing: noteBold.letterSpacingPx,
              lineHeight: noteBold.lineHeightCss,
            }}
          >
            {title}
          </span>
          <span
            className="woozy-role-label"
            style={{
              gridArea: '1 / 1',
              fontFamily: (on ? noteBold : noteRegular).fontFamily,
              fontSize: (on ? noteBold : noteRegular).fontSizePx,
              fontWeight: (on ? noteBold : noteRegular).fontWeight,
              letterSpacing: (on ? noteBold : noteRegular).letterSpacingPx,
              lineHeight: (on ? noteBold : noteRegular).lineHeightCss,
            }}
          >
            {title}
          </span>
        </span>
      ) : (
        <span
          className="woozy-role-label"
          style={{
            fontFamily: (on ? noteBold : noteRegular).fontFamily,
            fontSize: (on ? noteBold : noteRegular).fontSizePx,
            fontWeight: (on ? noteBold : noteRegular).fontWeight,
            letterSpacing: (on ? noteBold : noteRegular).letterSpacingPx,
            lineHeight: (on ? noteBold : noteRegular).lineHeightCss,
          }}
        >
          {title}
        </span>
      )}

      {trailing}
    </button>
  );
}
