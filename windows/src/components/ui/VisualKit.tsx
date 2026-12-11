// Reusable macOS v0.14.3 SettingsVisualKit & ThemePicker craft primitives: BadgePill, IconChip, CardSection, CardDivider, PillBar, ChoiceTile/Grid, ToggleRow, ActionRow, DisclosureCard, AccentSwatchDot, and ThemeSwatchTile.
import React, { useState, type CSSProperties, type ReactNode } from 'react';
import {
  accentGlyph,
  choiceMark,
  contrastInkOn,
  parseHex,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { groundToCss, resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import {
  HEIGHT,
  ICON_SIZE,
  OPACITY,
  SPACE,
  STROKE,
  type MailInk,
  type RGBA,
  type Theme,
} from '../../theme/types';
import { Dot } from './Cards';
import { MailIcon, type IconInput } from './Icons';
import { SwitchToggle } from './SwitchToggle';

// ---------------------------------------------------------------------------
// Theme-Aware Surface Helpers (SettingsVisualKit.swift:39-90)
// ---------------------------------------------------------------------------

function cardRadius(ink: MailInk): number {
  return ink.style.squareShapes ? 0 : ink.radius.card;
}

function compactRadius(ink: MailInk): number {
  return ink.style.squareShapes ? 0 : ink.radius.compact;
}

function buildCardSurfaceStyle(ink: MailInk, explicitRadius?: number): CSSProperties {
  const r = explicitRadius ?? cardRadius(ink);
  if (ink.style.cards === 'ruled') {
    return {
      borderRadius: 0,
      backgroundColor: 'transparent',
      borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
      borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
    };
  }
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;
  const fill =
    outline !== null || hard !== null
      ? rgbaToCss(ink.raised)
      : rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.45));
  const border = outline
    ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
    : `${ink.increaseContrast ? STROKE.outline : ink.hairline}px solid ${rgbaToCss(ink.rule)}`;

  return {
    borderRadius: r,
    backgroundColor: fill,
    border,
    boxShadow: hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
  };
}

// ---------------------------------------------------------------------------
// BadgePill (SettingsVisualKit.swift:861-923)
// ---------------------------------------------------------------------------

export type BadgePillTone = 'neutral' | 'accent' | 'green' | 'amber' | 'red';

export interface BadgePillProps {
  readonly text: string;
  readonly icon?: IconInput;
  readonly tone?: BadgePillTone;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function BadgePill({
  text,
  icon,
  tone = 'neutral',
  className,
  style,
}: BadgePillProps): React.ReactElement {
  const ink = useInk();
  const radius = ink.style.squareShapes ? 0 : 9999;
  const typo = resolveRoleTypography(ink, 'tiny', 600, 'label');
  const softAlpha = ink.isDark ? 0.22 : 0.12;

  let fg: RGBA;
  let fill: RGBA;
  let border: RGBA;

  switch (tone) {
    case 'accent':
      fg = ink.style.links === 'underlinedInk' ? ink.primary : ink.accentText;
      fill = withAlpha(ink.accent, softAlpha);
      border = withAlpha(choiceMark(ink), 0.35);
      break;
    case 'green':
      fg = ink.green;
      fill = withAlpha(ink.green, softAlpha);
      border = withAlpha(ink.green, 0.35);
      break;
    case 'amber':
      fg = ink.amber;
      fill = withAlpha(ink.amber, softAlpha);
      border = withAlpha(ink.amber, 0.35);
      break;
    case 'red':
      fg = ink.red;
      fill = withAlpha(ink.red, softAlpha);
      border = withAlpha(ink.red, 0.35);
      break;
    case 'neutral':
    default:
      fg = ink.secondary;
      fill = ink.wash;
      border = ink.rule;
      break;
  }

  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;
  const borderWidth = outline
    ? Math.min(outline.width, 1.25)
    : ink.increaseContrast || isLined
      ? STROKE.outline
      : ink.hairline;

  return (
    <span
      className={className ? `woozy-role-label ${className}` : 'woozy-role-label'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 4,
        padding: '2.5px 7px',
        borderRadius: radius,
        backgroundColor: isLined ? 'transparent' : rgbaToCss(fill),
        border: `${borderWidth}px solid ${rgbaToCss(outline ? outline.colour : border)}`,
        color: rgbaToCss(fg),
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        letterSpacing: typo.letterSpacingPx,
        lineHeight: 1.2,
        whiteSpace: 'nowrap',
        flexShrink: 0,
        ...style,
      }}
    >
      {icon !== undefined && (
        <MailIcon icon={icon} size={10} weight={600} color={rgbaToCss(fg)} />
      )}
      <span>{text}</span>
    </span>
  );
}

// ---------------------------------------------------------------------------
// IconChip (SettingsVisualKit.swift:92-123)
// ---------------------------------------------------------------------------

export interface IconChipProps {
  readonly icon: IconInput;
  readonly size?: number;
  readonly iconSize?: number;
  readonly active?: boolean;
  readonly tint?: RGBA;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function IconChip({
  icon,
  size = 28,
  iconSize = ICON_SIZE.control,
  active = false,
  tint,
  className,
  style,
}: IconChipProps): React.ReactElement {
  const ink = useInk();
  const radius = compactRadius(ink);
  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;

  const glyphColor = tint ?? (active ? accentGlyph(ink) : ink.secondary);
  const bg = isLined
    ? 'transparent'
    : tint
      ? rgbaToCss(withAlpha(tint, ink.isDark ? 0.18 : 0.12))
      : active
        ? rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.18 : 0.11))
        : rgbaToCss(ink.wash);

  const border =
    isLined || ink.increaseContrast
      ? `${STROKE.outline}px solid ${rgbaToCss(active ? choiceMark(ink) : ink.rule)}`
      : outline
        ? `${Math.min(outline.width, 1.5)}px solid ${rgbaToCss(outline.colour)}`
        : undefined;

  return (
    <span
      aria-hidden="true"
      className={className}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: size,
        height: size,
        borderRadius: radius,
        backgroundColor: bg,
        border,
        flexShrink: 0,
        ...style,
      }}
    >
      <MailIcon
        icon={icon}
        size={iconSize}
        weight={active ? 600 : 500}
        color={rgbaToCss(glyphColor)}
      />
    </span>
  );
}

// ---------------------------------------------------------------------------
// CardSection & CardDivider (SettingsVisualKit.swift:163-242)
// ---------------------------------------------------------------------------

export interface CardDividerProps {
  readonly inset?: number;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function CardDivider({
  inset = 0,
  className,
  style,
}: CardDividerProps): React.ReactElement {
  const ink = useInk();
  return (
    <div
      aria-hidden="true"
      className={className}
      style={{
        height: 'var(--ink-hairline)',
        backgroundColor: rgbaToCss(ink.rule),
        marginLeft: inset,
        width: inset > 0 ? `calc(100% - ${inset}px)` : '100%',
        flexShrink: 0,
        ...style,
      }}
    />
  );
}

export interface CardSectionProps {
  readonly icon?: IconInput;
  readonly title: string;
  readonly subtitle?: string;
  readonly trailing?: ReactNode;
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function CardSection({
  icon,
  title,
  subtitle,
  trailing,
  children,
  className,
  style,
}: CardSectionProps): React.ReactElement {
  const ink = useInk();
  const ruled = ink.style.cards === 'ruled';
  const titleTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const subtitleTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <section
      aria-label={title}
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
        paddingLeft: ruled ? SPACE.xs : SPACE.l,
        paddingRight: ruled ? SPACE.xs : SPACE.l,
        paddingTop: SPACE.m + SPACE.hair,
        paddingBottom: SPACE.m + SPACE.hair,
        width: '100%',
        ...buildCardSurfaceStyle(ink),
        ...style,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
        {icon !== undefined && (
          <MailIcon
            icon={icon}
            size={ICON_SIZE.inline}
            weight={500}
            color={rgbaToCss(ink.secondary)}
          />
        )}
        <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
          <h3
            className="woozy-role-label"
            style={{
              margin: 0,
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {title}
          </h3>
          {subtitle && (
            <p
              style={{
                margin: 0,
                fontFamily: subtitleTypo.fontFamily,
                fontSize: subtitleTypo.fontSizePx,
                fontWeight: subtitleTypo.fontWeight,
                lineHeight: subtitleTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {subtitle}
            </p>
          )}
        </div>
        {trailing}
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>{children}</div>
    </section>
  );
}

// ---------------------------------------------------------------------------
// PillBar (SettingsVisualKit.swift:442-571)
// ---------------------------------------------------------------------------

export interface PillOption<Value extends string | number> {
  readonly value: Value;
  readonly title: string;
  readonly icon?: IconInput;
  readonly dot?: string | RGBA;
  readonly help?: string;
}

export interface PillBarProps<Value extends string | number> {
  readonly value: Value;
  readonly options: readonly PillOption<Value>[];
  readonly label: string;
  readonly disabled?: boolean;
  readonly onChange: (value: Value) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function PillBar<Value extends string | number>({
  value,
  options,
  label,
  disabled = false,
  onChange,
  className,
  style,
}: PillBarProps<Value>): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState<Value | null>(null);
  const radius = compactRadius(ink);
  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;
  const regTypo = resolveRoleTypography(ink, 'note', 400, 'label');
  const boldTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  return (
    <div
      role="radiogroup"
      aria-label={label}
      className={className}
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        gap: 6,
        opacity: disabled ? OPACITY.disabled : 1,
        ...style,
      }}
    >
      {options.map((opt) => {
        const active = opt.value === value;
        const hot = hovered === opt.value && !disabled;
        const inverted = active && ink.style.selection === 'inverted';

        const bg = inverted
          ? rgbaToCss(ink.primary)
          : isLined
            ? hot
              ? rgbaToCss(ink.hover)
              : 'transparent'
            : active
              ? outline
                ? rgbaToCss(ink.selection)
                : rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.22 : 0.12))
              : hot
                ? rgbaToCss(ink.hover)
                : rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.65));

        const border =
          active && !inverted
            ? `${STROKE.focus}px solid ${rgbaToCss(choiceMark(ink))}`
            : outline
              ? `${Math.min(outline.width, 1.5)}px solid ${rgbaToCss(outline.colour)}`
              : isLined || ink.increaseContrast
                ? `${STROKE.outline}px solid ${rgbaToCss(hot ? ink.secondary : ink.rule)}`
                : `${ink.hairline}px solid ${rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.8))}`;

        const fg = inverted
          ? rgbaToCss(ink.paper)
          : active || hot
            ? rgbaToCss(ink.primary)
            : rgbaToCss(ink.secondary);

        const iconColor = inverted
          ? rgbaToCss(ink.paper)
          : active
            ? rgbaToCss(accentGlyph(ink))
            : rgbaToCss(ink.secondary);

        return (
          <button
            key={String(opt.value)}
            type="button"
            role="radio"
            aria-checked={active}
            aria-label={opt.title}
            title={opt.help ?? opt.title}
            disabled={disabled}
            onClick={() => {
              if (!disabled) onChange(opt.value);
            }}
            onMouseEnter={() => setHovered(opt.value)}
            onMouseLeave={() => setHovered((p) => (p === opt.value ? null : p))}
            className="woozy-focusable woozy-pressable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 6,
              minHeight: HEIGHT.compact,
              paddingLeft: SPACE.m - SPACE.hair,
              paddingRight: SPACE.m - SPACE.hair,
              borderRadius: radius,
              backgroundColor: bg,
              border,
              color: fg,
              cursor: disabled ? 'default' : 'pointer',
              whiteSpace: 'nowrap',
            }}
          >
            {opt.dot !== undefined ? (
              <Dot color={opt.dot} size={7} />
            ) : opt.icon !== undefined ? (
              <MailIcon icon={opt.icon} size={ICON_SIZE.inline} weight={active ? 600 : 500} color={iconColor} />
            ) : null}
            <span style={{ display: 'inline-grid', placeItems: 'center' }}>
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
                {opt.title}
              </span>
              <span
                className="woozy-role-label"
                style={{
                  gridArea: '1 / 1',
                  fontFamily: (active ? boldTypo : regTypo).fontFamily,
                  fontSize: (active ? boldTypo : regTypo).fontSizePx,
                  fontWeight: (active ? boldTypo : regTypo).fontWeight,
                  letterSpacing: (active ? boldTypo : regTypo).letterSpacingPx,
                  lineHeight: (active ? boldTypo : regTypo).lineHeightCss,
                }}
              >
                {opt.title}
              </span>
            </span>
          </button>
        );
      })}
    </div>
  );
}

// ---------------------------------------------------------------------------
// ChoiceTile & ChoiceCardGrid (SettingsVisualKit.swift:261-438, LookVisualPickers.swift)
// ---------------------------------------------------------------------------

export interface ChoiceTileProps {
  readonly title: string;
  readonly subtitle?: string;
  readonly active: boolean;
  readonly previewHeight?: number;
  readonly disabled?: boolean;
  readonly help?: string;
  readonly onPick: () => void;
  readonly graphic: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function ChoiceTile({
  title,
  subtitle,
  active,
  previewHeight = 54,
  disabled = false,
  help,
  onPick,
  graphic,
  className,
  style,
}: ChoiceTileProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const outerRadius =
    ink.style.squareShapes || ink.radius.card === 0 ? 0 : Math.max(Math.round(ink.radius.card * 0.85), 6);
  const innerRadius =
    ink.style.squareShapes || ink.radius.control === 0 ? 0 : Math.max(Math.round(ink.radius.control * 0.8), 4);
  const hot = hovering && !disabled;

  const titleTypo = resolveRoleTypography(ink, 'small', active ? 600 : 400, 'body');
  const subtitleTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;

  const cardFill =
    ink.style.cards === 'ruled'
      ? active
        ? rgbaToCss(withAlpha(ink.selection, ink.selection.a * 0.6))
        : hot
          ? rgbaToCss(ink.hover)
          : 'transparent'
      : outline || hard
        ? active
          ? rgbaToCss(ink.selection)
          : hot
            ? rgbaToCss(ink.hover)
            : rgbaToCss(ink.raised)
        : active
          ? rgbaToCss(withAlpha(ink.selection, ink.selection.a * 0.78))
          : hot
            ? rgbaToCss(ink.hover)
            : rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.55));

  const border = active
    ? `${STROKE.ring}px solid ${rgbaToCss(choiceMark(ink))}`
    : outline
      ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
      : `${ink.increaseContrast ? STROKE.outline : ink.hairline}px solid ${rgbaToCss(
          hot ? withAlpha(ink.secondary, ink.secondary.a * 0.55) : ink.rule
        )}`;

  const badgeCheckFg =
    ink.style.links === 'underlinedInk' ? rgbaToCss(ink.paper) : rgbaToCss(ink.onAccent);

  return (
    <button
      type="button"
      role="radio"
      aria-checked={active}
      aria-label={subtitle ? `${title}, ${subtitle}` : title}
      title={help ?? subtitle ?? title}
      disabled={disabled}
      onClick={() => {
        if (!disabled) onPick();
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable woozy-tile-hover ${className}` : 'woozy-focusable woozy-tile-hover'}
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'stretch',
        gap: 6,
        padding: 6,
        borderRadius: outerRadius,
        backgroundColor: cardFill,
        border,
        boxShadow:
          active && hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
        cursor: disabled ? 'default' : 'pointer',
        opacity: disabled ? OPACITY.disabled : 1,
        textAlign: 'center',
        ...style,
      }}
    >
      <div
        style={{
          position: 'relative',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: '100%',
          height: previewHeight,
          borderRadius: innerRadius,
          backgroundColor: rgbaToCss(
            withAlpha(ink.ground.base, ink.isDark ? 0.85 : 0.72)
          ),
          border: `${ink.hairline}px solid ${rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.75))}`,
          overflow: 'hidden',
        }}
      >
        {graphic}
        {active && (
          <span
            aria-hidden="true"
            style={{
              position: 'absolute',
              top: 4,
              right: 4,
              width: 15,
              height: 15,
              borderRadius: ink.style.squareShapes ? 0 : '9999px',
              backgroundColor: rgbaToCss(choiceMark(ink)),
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <MailIcon icon="checkmark" size={8} weight={700} color={badgeCheckFg} />
          </span>
        )}
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: 1, minWidth: 0 }}>
        <span
          style={{
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(active ? ink.primary : ink.secondary),
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {title}
        </span>
        {subtitle && (
          <span
            style={{
              fontFamily: subtitleTypo.fontFamily,
              fontSize: subtitleTypo.fontSizePx,
              fontWeight: subtitleTypo.fontWeight,
              lineHeight: subtitleTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
              display: '-webkit-box',
              WebkitLineClamp: 2,
              WebkitBoxOrient: 'vertical',
              overflow: 'hidden',
            }}
          >
            {subtitle}
          </span>
        )}
      </div>
    </button>
  );
}

export interface ChoiceCardOption<Value extends string | number> {
  readonly value: Value;
  readonly title: string;
  readonly subtitle?: string;
  readonly help?: string;
}

export interface ChoiceCardGridProps<Value extends string | number> {
  readonly value: Value;
  readonly options: readonly ChoiceCardOption<Value>[];
  readonly label: string;
  readonly columns?: number;
  readonly previewHeight?: number;
  readonly disabled?: boolean;
  readonly onChange: (value: Value) => void;
  readonly renderGraphic: (value: Value) => ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function ChoiceCardGrid<Value extends string | number>({
  value,
  options,
  label,
  columns = 3,
  previewHeight = 54,
  disabled = false,
  onChange,
  renderGraphic,
  className,
  style,
}: ChoiceCardGridProps<Value>): React.ReactElement {
  return (
    <div
      role="radiogroup"
      aria-label={label}
      className={className}
      style={{
        display: 'grid',
        gridTemplateColumns: `repeat(${Math.max(1, columns)}, minmax(0, 1fr))`,
        gap: SPACE.s,
        ...style,
      }}
    >
      {options.map((opt) => (
        <ChoiceTile
          key={String(opt.value)}
          title={opt.title}
          subtitle={opt.subtitle}
          active={opt.value === value}
          previewHeight={previewHeight}
          disabled={disabled}
          help={opt.help}
          onPick={() => onChange(opt.value)}
          graphic={renderGraphic(opt.value)}
        />
      ))}
    </div>
  );
}

// ---------------------------------------------------------------------------
// ToggleRow & ActionRow (SettingsVisualKit.swift:577-773)
// ---------------------------------------------------------------------------

export interface ToggleRowProps {
  readonly icon?: IconInput;
  readonly title: string;
  readonly subtitle?: string;
  readonly checked: boolean;
  readonly onChange: (next: boolean) => void;
  readonly disabled?: boolean;
  readonly help?: string;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function ToggleRow({
  icon,
  title,
  subtitle,
  checked,
  onChange,
  disabled = false,
  help,
  className,
  style,
}: ToggleRowProps): React.ReactElement {
  const ink = useInk();
  const titleTypo = resolveRoleTypography(ink, 'note', 500, 'body');
  const subtitleTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div
      className={className}
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        minHeight: HEIGHT.compact,
        width: '100%',
        ...style,
      }}
    >
      {icon !== undefined && (
        <IconChip icon={icon} active={checked && !disabled} style={{ opacity: disabled ? OPACITY.disabled : 1 }} />
      )}
      <div
        style={{
          flex: 1,
          minWidth: 0,
          display: 'flex',
          flexDirection: 'column',
          gap: 2,
          opacity: disabled ? OPACITY.disabled : 1,
        }}
      >
        <span
          style={{
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          {title}
        </span>
        {subtitle && (
          <span
            style={{
              fontFamily: subtitleTypo.fontFamily,
              fontSize: subtitleTypo.fontSizePx,
              fontWeight: subtitleTypo.fontWeight,
              lineHeight: subtitleTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {subtitle}
          </span>
        )}
      </div>
      <SwitchToggle
        title={title}
        checked={checked}
        onChange={onChange}
        help={help}
        disabled={disabled}
        showsLabel={false}
      />
    </div>
  );
}

export interface ActionRowProps {
  readonly icon?: IconInput;
  readonly title: string;
  readonly subtitle?: string;
  readonly control: ReactNode;
  readonly disabled?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function ActionRow({
  icon,
  title,
  subtitle,
  control,
  disabled = false,
  className,
  style,
}: ActionRowProps): React.ReactElement {
  const ink = useInk();
  const titleTypo = resolveRoleTypography(ink, 'note', 500, 'body');
  const subtitleTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div
      className={className}
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        minHeight: HEIGHT.compact,
        width: '100%',
        ...style,
      }}
    >
      {icon !== undefined && (
        <IconChip icon={icon} style={{ opacity: disabled ? OPACITY.disabled : 1 }} />
      )}
      <div
        style={{
          flex: 1,
          minWidth: 0,
          display: 'flex',
          flexDirection: 'column',
          gap: 2,
          opacity: disabled ? OPACITY.disabled : 1,
        }}
      >
        <span
          style={{
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          {title}
        </span>
        {subtitle && (
          <span
            style={{
              fontFamily: subtitleTypo.fontFamily,
              fontSize: subtitleTypo.fontSizePx,
              fontWeight: subtitleTypo.fontWeight,
              lineHeight: subtitleTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {subtitle}
          </span>
        )}
      </div>
      <div style={{ flexShrink: 0, opacity: disabled ? OPACITY.disabled : 1 }}>{control}</div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// DisclosureCard (SettingsVisualKit.swift:778-857)
// ---------------------------------------------------------------------------

export interface DisclosureCardProps {
  readonly icon?: IconInput;
  readonly title: string;
  readonly subtitle?: string;
  readonly defaultExpanded?: boolean;
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function DisclosureCard({
  icon = 'slider.horizontal.3',
  title,
  subtitle,
  defaultExpanded = false,
  children,
  className,
  style,
}: DisclosureCardProps): React.ReactElement {
  const ink = useInk();
  const [expanded, setExpanded] = useState(defaultExpanded);
  const [hovering, setHovering] = useState(false);

  const ruled = ink.style.cards === 'ruled';
  const radius = cardRadius(ink);
  const titleTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const subtitleTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        width: '100%',
        overflow: 'hidden',
        ...buildCardSurfaceStyle(ink, radius),
        ...style,
      }}
    >
      <button
        type="button"
        aria-expanded={expanded}
        onClick={() => setExpanded((v) => !v)}
        onMouseEnter={() => setHovering(true)}
        onMouseLeave={() => setHovering(false)}
        className="woozy-focusable"
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          width: '100%',
          paddingLeft: ruled ? SPACE.xs : SPACE.l,
          paddingRight: ruled ? SPACE.xs : SPACE.l,
          paddingTop: SPACE.m,
          paddingBottom: SPACE.m,
          border: 'none',
          backgroundColor: !ruled && hovering ? rgbaToCss(ink.hover) : 'transparent',
          textAlign: 'left',
          cursor: 'pointer',
          transition: 'background-color 120ms ease-out',
        }}
      >
        {icon !== undefined && (
          <IconChip icon={icon} size={24} iconSize={ICON_SIZE.inline} active={expanded} />
        )}
        <span style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
          <span
            className="woozy-role-label"
            style={{
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {title}
          </span>
          {subtitle && (
            <span
              style={{
                fontFamily: subtitleTypo.fontFamily,
                fontSize: subtitleTypo.fontSizePx,
                fontWeight: subtitleTypo.fontWeight,
                lineHeight: subtitleTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {subtitle}
            </span>
          )}
        </span>
        <span
          aria-hidden="true"
          style={{
            display: 'inline-flex',
            transform: expanded ? 'rotate(90deg)' : 'rotate(0deg)',
            transition: 'transform 180ms cubic-bezier(0.22, 1, 0.36, 1)',
          }}
        >
          <MailIcon icon="chevron.right" size={ICON_SIZE.inline} weight={600} color={rgbaToCss(ink.secondary)} />
        </span>
      </button>

      {expanded && (
        <>
          <CardDivider inset={ruled ? 0 : SPACE.l} />
          <div
            className="woozy-animate-view"
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.m,
              paddingLeft: ruled ? SPACE.xs : SPACE.l,
              paddingRight: ruled ? SPACE.xs : SPACE.l,
              paddingTop: SPACE.m + SPACE.hair,
              paddingBottom: SPACE.m + SPACE.hair,
            }}
          >
            {children}
          </div>
        </>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// AccentSwatchDot & ThemeSwatchTile (ThemePicker.swift:515-755)
// ---------------------------------------------------------------------------

export interface AccentSwatchDotProps {
  readonly name: string;
  readonly hex: string;
  readonly active: boolean;
  readonly onPick: () => void;
  readonly size?: number;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function AccentSwatchDot({
  name,
  hex,
  active,
  onPick,
  size = 24,
  className,
  style,
}: AccentSwatchDotProps): React.ReactElement {
  const ink = useInk();
  const parsed = parseHex(hex);
  const checkColor = parsed ? rgbaToCss(contrastInkOn(parsed, ink.paper)) : '#FFFFFF';
  const radius = ink.style.squareShapes ? 0 : '9999px';

  return (
    <button
      type="button"
      role="radio"
      aria-checked={active}
      aria-label={`${name} accent (${hex})`}
      title={`${name} (${hex})`}
      onClick={onPick}
      className={className ? `woozy-focusable woozy-pressable ${className}` : 'woozy-focusable woozy-pressable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: size,
        height: size,
        padding: 0,
        borderRadius: radius,
        backgroundColor: hex,
        border: active
          ? `2px solid ${rgbaToCss(ink.primary)}`
          : `1px solid ${rgbaToCss(ink.rule)}`,
        boxShadow: active ? `0 0 0 2px ${rgbaToCss(ink.paper)} inset` : undefined,
        cursor: 'pointer',
        flexShrink: 0,
        ...style,
      }}
    >
      {active && <MailIcon icon="checkmark" size={Math.round(size * 0.45)} weight={700} color={checkColor} />}
    </button>
  );
}

export interface ThemeSwatchTileProps {
  readonly theme: Theme;
  readonly active: boolean;
  readonly dark?: boolean;
  readonly onPick: () => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Miniature live theme swatch tile matching ThemePicker.swift:660-755 with WCAG-faithful preview. */
export function ThemeSwatchTile({
  theme,
  active,
  dark,
  onPick,
  className,
  style,
}: ThemeSwatchTileProps): React.ReactElement {
  const ink = useInk();
  const previewDark = dark ?? ink.isDark;
  const previewInk = theme.makeInk(previewDark || theme.alwaysDark, false, ink.face);
  const ground = groundToCss(previewInk.ground);
  const tileRadius = ink.style.squareShapes || ink.radius.card === 0 ? 0 : ink.radius.card;
  const innerRadius =
    previewInk.style.squareShapes || previewInk.radius.control === 0
      ? 0
      : Math.min(previewInk.radius.control, 8);
  const nameTypo = resolveRoleTypography(ink, 'small', active ? 600 : 500, 'body');

  return (
    <button
      type="button"
      role="radio"
      aria-checked={active}
      aria-label={`${theme.name} theme${theme.alwaysDark ? ', always dark' : ''}`}
      title={theme.summary}
      onClick={onPick}
      className={className ? `woozy-focusable woozy-tile-hover ${className}` : 'woozy-focusable woozy-tile-hover'}
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'stretch',
        gap: 6,
        padding: 6,
        borderRadius: tileRadius,
        backgroundColor: active ? rgbaToCss(ink.selection) : rgbaToCss(ink.wash),
        border: active
          ? `${STROKE.ring}px solid ${rgbaToCss(choiceMark(ink))}`
          : `${ink.increaseContrast ? STROKE.outline : ink.hairline}px solid ${rgbaToCss(ink.rule)}`,
        cursor: 'pointer',
        textAlign: 'left',
        ...style,
      }}
    >
      {/* Miniature workspace canvas */}
      <div
        aria-hidden="true"
        style={{
          position: 'relative',
          display: 'flex',
          gap: 4,
          padding: 5,
          height: 52,
          borderRadius: innerRadius,
          backgroundColor: ground.backgroundColor,
          backgroundImage: ground.backgroundImage,
          border: `1px solid ${rgbaToCss(previewInk.rule)}`,
          overflow: 'hidden',
        }}
      >
        {/* Mini list pane */}
        <div
          style={{
            width: '34%',
            display: 'flex',
            flexDirection: 'column',
            gap: 3,
            padding: 3,
            borderRadius: Math.max(0, innerRadius - 2),
            backgroundColor: previewInk.style.flood
              ? rgbaToCss(previewInk.style.flood.block)
              : 'transparent',
          }}
        >
          <span
            style={{
              height: 5,
              borderRadius: previewInk.style.squareShapes ? 0 : 2,
              backgroundColor: rgbaToCss(previewInk.accent),
              width: '82%',
            }}
          />
          <span
            style={{
              height: 4,
              borderRadius: previewInk.style.squareShapes ? 0 : 2,
              backgroundColor: rgbaToCss(
                previewInk.style.flood ? previewInk.style.flood.words : previewInk.primary
              ),
              opacity: 0.5,
              width: '68%',
            }}
          />
          <span
            style={{
              height: 4,
              borderRadius: previewInk.style.squareShapes ? 0 : 2,
              backgroundColor: rgbaToCss(
                previewInk.style.flood ? previewInk.style.flood.words : previewInk.secondary
              ),
              opacity: 0.35,
              width: '54%',
            }}
          />
        </div>

        {/* Mini sheet */}
        <div
          style={{
            flex: 1,
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'space-between',
            padding: 5,
            borderRadius: Math.max(0, innerRadius - 1),
            backgroundColor: previewInk.sheet.glass
              ? rgbaToCss(previewInk.sheet.glass)
              : rgbaToCss(previewInk.paper),
            border: `${Math.max(0.75, previewInk.sheet.edgeWidth)}px solid ${rgbaToCss(previewInk.sheet.edge)}`,
          }}
        >
          <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
            <span
              style={{
                height: 5,
                width: '72%',
                borderRadius: previewInk.style.squareShapes ? 0 : 2,
                backgroundColor: rgbaToCss(previewInk.primary),
                opacity: 0.85,
              }}
            />
            <span
              style={{
                height: 3.5,
                width: '90%',
                borderRadius: previewInk.style.squareShapes ? 0 : 2,
                backgroundColor: rgbaToCss(previewInk.secondary),
                opacity: 0.55,
              }}
            />
          </div>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
            <div style={{ display: 'flex', gap: 2.5 }}>
              {previewInk.dots.slice(0, 4).map((dot, idx) => (
                <span
                  key={idx}
                  style={{
                    width: 5,
                    height: 5,
                    borderRadius: previewInk.style.squareShapes ? 0 : '9999px',
                    backgroundColor: rgbaToCss(dot),
                  }}
                />
              ))}
            </div>
            <span
              style={{
                width: 14,
                height: 6,
                borderRadius: previewInk.style.squareShapes ? 0 : 3,
                backgroundColor: rgbaToCss(previewInk.accent),
              }}
            />
          </div>
        </div>
      </div>

      {/* Footer name + active check */}
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 4 }}>
        <span
          style={{
            fontFamily: nameTypo.fontFamily,
            fontSize: nameTypo.fontSizePx,
            fontWeight: nameTypo.fontWeight,
            lineHeight: nameTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {theme.name}
        </span>
        {active && (
          <MailIcon icon="checkmark.circle.fill" size={13} color={rgbaToCss(choiceMark(ink))} />
        )}
      </div>
    </button>
  );
}
