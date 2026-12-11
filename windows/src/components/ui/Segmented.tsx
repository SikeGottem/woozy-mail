// Segmented view/span switch (28px titlebar / 36px toolbar) supporting capsule, lined Noir, square, inverted Riso/Terminal, and Neubrutal block styles.
import React, { useState, type CSSProperties } from 'react';
import {
  boxEdge,
  boxEdgeWidth,
  choiceMark,
  composite,
  invertsPickedSegment,
  rgbaToCss,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import { Dot } from './Cards';
import { MailIcon, type IconInput } from './Icons';
import type { MailButtonSize } from './MailButton';

export interface SegmentedOption<Value extends string | number> {
  readonly value: Value;
  readonly title: string;
  /** Tooltip ("Day, D"). */
  readonly help?: string;
  /** Non-empty description adds an 8px status dot after the words. */
  readonly dot?: string;
  /** Renders the status dot in ink.red when true. */
  readonly dotFailed?: boolean;
  /** Optional glyph rendered in place of words (title becomes aria-label). */
  readonly icon?: IconInput;
}

export interface SegmentedProps<Value extends string | number> {
  readonly value: Value;
  readonly options: readonly SegmentedOption<Value>[];
  readonly size?: MailButtonSize;
  /** Accessible group name. */
  readonly label: string;
  readonly onChange: (value: Value) => void;
  /** Stretches segments evenly across container width (useful in Settings/modals). */
  readonly fullWidth?: boolean;
  readonly disabled?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function Segmented<Value extends string | number>({
  value,
  options,
  size = 'compact',
  label,
  onChange,
  fullWidth = false,
  disabled = false,
  className,
  style,
}: SegmentedProps<Value>): React.ReactElement {
  const ink = useInk();
  const [hoveredValue, setHoveredValue] = useState<Value | null>(null);

  const isLined = ink.style.controls === 'lined';
  const pillRadius = ink.style.squareShapes ? 0 : 9999;
  const innerHeight = (size === 'compact' ? HEIGHT.compact : HEIGHT.regular) - 2 * SPACE.hair;
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;
  const invertPicked = invertsPickedSegment(ink);

  const trackBg = isLined
    ? 'transparent'
    : outline
      ? rgbaToCss(composite(ink.wash, ink.ground.base))
      : rgbaToCss(ink.wash);

  const trackBorder =
    !isLined && outline
      ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
      : !isLined && ink.increaseContrast
        ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
        : undefined;

  const trackShadow =
    ink.style.loud !== null && hard
      ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
      : undefined;

  const regularTypo = resolveRoleTypography(ink, 'note', 400, 'label');
  const boldTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  const handleKeyDown = (event: React.KeyboardEvent<HTMLDivElement>): void => {
    if (disabled || options.length === 0) return;
    const currentIndex = options.findIndex((o) => o.value === value);
    if (event.key === 'ArrowRight' || event.key === 'ArrowDown') {
      event.preventDefault();
      const next = options[(currentIndex + 1 + options.length) % options.length];
      onChange(next.value);
    } else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') {
      event.preventDefault();
      const prev = options[(currentIndex - 1 + options.length) % options.length];
      onChange(prev.value);
    }
  };

  return (
    <div
      role="radiogroup"
      aria-label={label}
      onKeyDown={handleKeyDown}
      className={className}
      style={{
        display: fullWidth ? 'flex' : 'inline-flex',
        width: fullWidth ? '100%' : undefined,
        alignItems: 'center',
        padding: SPACE.hair,
        borderRadius: pillRadius,
        backgroundColor: trackBg,
        border: trackBorder,
        boxShadow: trackShadow,
        flexShrink: 0,
        ...style,
      }}
    >
      {options.map((option) => {
        const on = option.value === value;
        const hovering = hoveredValue === option.value && !disabled;
        const fg =
          on && invertPicked
            ? rgbaToCss(ink.paper)
            : on || hovering
              ? rgbaToCss(ink.primary)
              : rgbaToCss(ink.secondary);

        const thumbBg = on && !isLined
          ? invertPicked
            ? rgbaToCss(ink.primary)
            : outline === null
              ? rgbaToCss(ink.paper)
              : rgbaToCss(ink.raised)
          : 'transparent';

        const thumbBorder =
          on && !isLined
            ? `${boxEdgeWidth(ink, STROKE.edge(ink))}px solid ${rgbaToCss(
                boxEdge(ink, ink.increaseContrast ? ink.rule : ink.rim)
              )}`
            : '1px solid transparent';

        const thumbShadow =
          on && !isLined && !invertPicked && !outline && !ink.increaseContrast
            ? ink.isDark
              ? '0 1px 3px rgba(0, 0, 0, 0.36)'
              : '0 1px 2px rgba(0, 0, 0, 0.08)'
            : undefined;

        return (
          <button
            key={String(option.value)}
            type="button"
            role="radio"
            aria-checked={on}
            aria-label={option.dot ? `${option.title}, ${option.dot}` : option.title}
            title={option.help ?? option.title}
            disabled={disabled}
            onClick={() => {
              if (!disabled) onChange(option.value);
            }}
            onMouseEnter={() => setHoveredValue(option.value)}
            onMouseLeave={() => setHoveredValue((prev) => (prev === option.value ? null : prev))}
            className="woozy-focusable"
            style={{
              position: 'relative',
              display: 'inline-flex',
              flex: fullWidth ? 1 : undefined,
              alignItems: 'center',
              justifyContent: 'center',
              gap: 6,
              height: innerHeight,
              paddingLeft: option.icon !== undefined ? SPACE.xs : SPACE.s + SPACE.hair,
              paddingRight: option.icon !== undefined ? SPACE.xs : SPACE.s + SPACE.hair,
              borderRadius: pillRadius,
              backgroundColor: thumbBg,
              border: thumbBorder,
              boxShadow: thumbShadow,
              color: fg,
              cursor: disabled ? 'default' : 'pointer',
              whiteSpace: 'nowrap',
              transition:
                'background-color 180ms cubic-bezier(0.22, 1, 0.36, 1), color 120ms ease-out, border-color 120ms ease-out, box-shadow 180ms ease-out',
            }}
          >
            {option.icon !== undefined ? (
              <span
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  width: ICON_SIZE.control + SPACE.xs,
                }}
              >
                <MailIcon icon={option.icon} size={ICON_SIZE.inline} weight={600} color={fg} />
              </span>
            ) : (
              <span style={{ display: 'inline-grid', placeItems: 'center' }}>
                {/* Hidden semibold twin prevents layout shift when switching segments */}
                <span
                  aria-hidden="true"
                  className="woozy-role-label"
                  style={{
                    gridArea: '1 / 1',
                    visibility: 'hidden',
                    fontFamily: boldTypo.fontFamily,
                    fontSize: boldTypo.fontSizePx,
                    fontWeight: boldTypo.fontWeight,
                    letterSpacing: boldTypo.letterSpacingPx,
                    lineHeight: boldTypo.lineHeightCss,
                  }}
                >
                  {option.title}
                </span>
                <span
                  className="woozy-role-label"
                  style={{
                    gridArea: '1 / 1',
                    fontFamily: (on ? boldTypo : regularTypo).fontFamily,
                    fontSize: (on ? boldTypo : regularTypo).fontSizePx,
                    fontWeight: (on ? boldTypo : regularTypo).fontWeight,
                    letterSpacing: (on ? boldTypo : regularTypo).letterSpacingPx,
                    lineHeight: (on ? boldTypo : regularTypo).lineHeightCss,
                  }}
                >
                  {option.title}
                </span>
              </span>
            )}
            {option.dot && <Dot color={option.dotFailed ? ink.red : ink.accent} size={8} />}
            {on && isLined && (
              <span
                aria-hidden="true"
                style={{
                  position: 'absolute',
                  left: SPACE.s + SPACE.hair,
                  right: SPACE.s + SPACE.hair,
                  bottom: SPACE.xs - 1,
                  height: 2,
                  backgroundColor: rgbaToCss(choiceMark(ink)),
                }}
              />
            )}
          </button>
        );
      })}
    </div>
  );
}
