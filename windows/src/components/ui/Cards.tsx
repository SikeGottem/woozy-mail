// Shared cards, headers, dots, ticks, progress indicators, banners, empty states, and key caps matching docs/DESIGN.md.
import React, { useState, type CSSProperties, type ReactNode } from 'react';
import {
  boxEdge,
  boxEdgeWidth,
  contrastInkOn,
  isSquareMark,
  rgbaToCss,
  tickDone,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import {
  EDGE,
  HEIGHT,
  ICON_SIZE,
  SPACE,
  STROKE,
  type CardTone,
  type Elevation,
  type RGBA,
} from '../../theme/types';
import { MailIcon } from './Icons';

// ---------------------------------------------------------------------------
// Dot (Components.swift:6-27)
// ---------------------------------------------------------------------------

export interface DotProps {
  readonly color: string | RGBA;
  readonly size?: number;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function Dot({ color, size = 9, className, style }: DotProps): React.ReactElement {
  const ink = useInk();
  const cssColor = typeof color === 'string' ? color : rgbaToCss(color);
  const isClear = cssColor === 'transparent';

  if (ink.style.loud !== null) {
    const outline = ink.style.outline;
    const borderWidth = outline && !isClear && size > 4 ? Math.min(outline.width, 1.5) : 0;
    return (
      <span
        aria-hidden="true"
        className={className}
        style={{
          display: 'inline-block',
          width: size,
          height: size,
          backgroundColor: cssColor,
          border: borderWidth > 0 && outline ? `${borderWidth}px solid ${rgbaToCss(outline.colour)}` : undefined,
          flexShrink: 0,
          ...style,
        }}
      />
    );
  }

  if (ink.style.dots === 'ink' || ink.style.squareShapes) {
    const inner = Math.max(1, size - 1);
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
          flexShrink: 0,
          ...style,
        }}
      >
        <span style={{ display: 'block', width: inner, height: inner, backgroundColor: cssColor }} />
      </span>
    );
  }

  const outline = ink.style.outline;
  const ringWidth = outline && !isClear && size > 4 ? Math.min(outline.width, 1.5) : 0;
  return (
    <span
      aria-hidden="true"
      className={className}
      style={{
        display: 'inline-block',
        width: size,
        height: size,
        borderRadius: '9999px',
        backgroundColor: cssColor,
        border: ringWidth > 0 && outline ? `${ringWidth}px solid ${rgbaToCss(outline.colour)}` : undefined,
        flexShrink: 0,
        ...style,
      }}
    />
  );
}

// ---------------------------------------------------------------------------
// ProgressDot (Components.swift:1623-1640)
// ---------------------------------------------------------------------------

export interface ProgressDotProps {
  /** Overrides fill colour; defaults to ink.accent (use ink.onAccent on accent fills). */
  readonly color?: string | RGBA;
  readonly label?: string;
  /** True when nested inside an already-labeled busy button so screen readers don't prepend "Fetching". */
  readonly decorative?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function ProgressDot({
  color,
  label = 'Fetching',
  decorative = false,
  className,
  style,
}: ProgressDotProps): React.ReactElement {
  const ink = useInk();
  const fill = color === undefined ? rgbaToCss(ink.accent) : typeof color === 'string' ? color : rgbaToCss(color);

  return (
    <span
      role={decorative ? undefined : 'status'}
      aria-label={decorative ? undefined : label}
      aria-hidden={decorative || undefined}
      className={className ? `woozy-progress-dot ${className}` : 'woozy-progress-dot'}
      style={{
        backgroundColor: fill,
        ...style,
      }}
    />
  );
}

// ---------------------------------------------------------------------------
// LoudTick & Tick (NeubrutalTheme.swift:111-132, Components.swift:1110-1137)
// ---------------------------------------------------------------------------

export interface LoudTickProps {
  readonly done: boolean;
  readonly started?: boolean;
  readonly size?: number;
}

export function LoudTick({ done, started = false, size = 18 }: LoudTickProps): React.ReactElement {
  const ink = useInk();
  const words = rgbaToCss(ink.style.loud?.words ?? { r: 0, g: 0, b: 0, a: 1 });
  const pad = Math.round(size * 0.25);

  return (
    <span
      aria-hidden="true"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: size,
        height: size,
        backgroundColor: done ? '#B8F02E' : '#FFFFFF',
        border: `2px solid ${words}`,
        boxShadow: `2px 2px 0 0 ${rgbaToCss(ink.shadow)}`,
        position: 'relative',
        flexShrink: 0,
      }}
    >
      {done ? (
        <MailIcon icon="checkmark" size={Math.round(size * 0.6)} weight={900} color={words} />
      ) : started ? (
        <span
          style={{
            position: 'absolute',
            inset: pad,
            backgroundColor: rgbaToCss(ink.accent),
            border: `1px solid ${words}`,
          }}
        />
      ) : null}
    </span>
  );
}

export interface TickProps {
  readonly done: boolean;
  readonly started?: boolean;
  readonly size?: number;
}

export function Tick({ done, started = false, size = 18 }: TickProps): React.ReactElement {
  const ink = useInk();
  if (ink.style.loud !== null) {
    return <LoudTick done={done} started={started} size={size} />;
  }
  const square = isSquareMark(ink);
  const strokeWidth = ink.increaseContrast ? STROKE.ring : STROKE.focus;
  const doneFill = tickDone(ink);
  const doneCheckColor = rgbaToCss(contrastInkOn(doneFill, ink.paper));
  const startedColor = ink.style.dots === 'ink' ? ink.primary : ink.accent;
  const innerDotSize = Math.max(4, Math.round(size * 0.44));
  return (
    <span
      aria-hidden="true"
      data-started={started && !done ? 'true' : undefined}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: size,
        height: size,
        borderRadius: square ? 0 : '9999px',
        backgroundColor: done ? rgbaToCss(doneFill) : 'transparent',
        border: done
          ? undefined
          : `${strokeWidth}px solid ${rgbaToCss(started ? startedColor : ink.secondary)}`,
        flexShrink: 0,
      }}
    >
      {done ? (
        <MailIcon
          icon="checkmark"
          size={Math.round(size * 0.55)}
          weight={700}
          color={doneCheckColor}
        />
      ) : started ? (
        <span
          style={{
            display: 'block',
            width: innerDotSize,
            height: innerDotSize,
            borderRadius: square ? 0 : '9999px',
            backgroundColor: rgbaToCss(startedColor),
          }}
        />
      ) : null}
    </span>
  );
}

// ---------------------------------------------------------------------------
// KeyCap & KeyCapBadge (Components.swift:1095-1107, SettingsShortcuts.swift:515-544)
// ---------------------------------------------------------------------------

export interface KeyCapProps {
  readonly text: string;
  /** 'plain' draws secondary note text (default); 'badge' draws a tactile bordered keycap pill (SettingsShortcuts.swift:515). */
  readonly variant?: 'plain' | 'badge';
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Keyboard shortcut indicator: plain note text (default) or tactile bordered keycap badge (`variant="badge"`). */
export function KeyCap({ text, variant = 'plain', className, style }: KeyCapProps): React.ReactElement {
  const ink = useInk();
  const isBadge = variant === 'badge';
  const typo = resolveRoleTypography(ink, isBadge ? 'small' : 'note', isBadge ? 500 : 400, 'body');

  if (!isBadge) {
    return (
      <kbd
        className={className ? `woozy-tabular-nums ${className}` : 'woozy-tabular-nums'}
        style={{
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: typo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
          whiteSpace: 'nowrap',
          background: 'none',
          border: 'none',
          padding: 0,
          ...style,
        }}
      >
        {text}
      </kbd>
    );
  }

  const radius = ink.style.squareShapes ? 0 : Math.min(ink.radius.compact, 5);
  const isLined = ink.style.controls === 'lined';
  const outline = ink.style.outline;
  const fill = isLined
    ? 'transparent'
    : rgbaToCss(ink.style.cards === 'ruled' ? ink.wash : ink.paper);
  const borderWidth = outline
    ? Math.min(outline.width, 1.25)
    : ink.increaseContrast || isLined
      ? STROKE.outline
      : 0.75;
  const borderColor = outline ? rgbaToCss(outline.colour) : rgbaToCss(ink.rule);

  return (
    <kbd
      className={className ? `woozy-keycap-badge woozy-tabular-nums ${className}` : 'woozy-keycap-badge woozy-tabular-nums'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        minWidth: 22,
        padding: '2.5px 6px',
        borderRadius: radius,
        backgroundColor: fill,
        borderWidth,
        borderStyle: 'solid',
        borderColor,
        boxShadow:
          !isLined && !outline && !ink.increaseContrast
            ? `0 1px 0 ${rgbaToCss(ink.rule)}`
            : undefined,
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        lineHeight: 1.2,
        color: rgbaToCss(ink.primary),
        whiteSpace: 'nowrap',
        ...style,
      }}
    >
      {text}
    </kbd>
  );
}

export interface KeyCapBadgeProps {
  readonly text: string;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Tactile Windows keyboard keycap pill (`Ctrl+K`, `Alt+Space`, `Esc`) matching macOS v0.14.3 ShortcutKeyBadge. */
export function KeyCapBadge({ text, className, style }: KeyCapBadgeProps): React.ReactElement {
  return <KeyCap text={text} variant="badge" className={className} style={style} />;
}

// ---------------------------------------------------------------------------
// InfoCard (Components.swift:775-813, DESIGN.md:148)
// ---------------------------------------------------------------------------

export interface InfoCardProps {
  readonly tone?: CardTone;
  readonly elevation?: Extract<Elevation, 'flat' | 'object'>;
  /** Aligns fill to Edge.box and places tone dot in the 22px row margin. */
  readonly inMargin?: boolean;
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function InfoCard({
  tone = 'plain',
  elevation = 'flat',
  inMargin = false,
  children,
  className,
  style,
}: InfoCardProps): React.ReactElement {
  const ink = useInk();
  const margin = EDGE.text - EDGE.box; // 22px
  const dotColor: RGBA | null =
    tone === 'red'
      ? ink.red
      : tone === 'amber'
        ? ink.amber
        : tone === 'green'
          ? ink.green
          : null;

  const isRuledFlat = elevation === 'flat' && ink.style.cards === 'ruled';
  const flatHasFill = elevation === 'flat' && !isRuledFlat;

  let surfaceStyle: CSSProperties;
  if (isRuledFlat) {
    surfaceStyle = {
      backgroundColor: 'transparent',
      borderRadius: 0,
      borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
      borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
    };
  } else if (elevation === 'object') {
    const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
    const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
    surfaceStyle = {
      backgroundColor: rgbaToCss(ink.raised),
      borderRadius: ink.radius.card,
      border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
      boxShadow: shadowsToCss(ink.objectShadows),
    };
  } else {
    const outline = ink.style.outline;
    const hard = ink.style.hardShadow;
    const border = outline
      ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
      : ink.increaseContrast
        ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
        : undefined;
    surfaceStyle = {
      backgroundColor: rgbaToCss(ink.card),
      borderRadius: ink.radius.card,
      border,
      boxShadow:
        flatHasFill && hard
          ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
          : undefined,
    };
  }

  return (
    <div
      className={className}
      style={{
        display: 'flex',
        alignItems: 'baseline',
        gap: inMargin ? 0 : SPACE.s,
        paddingTop: SPACE.m,
        paddingBottom: SPACE.m,
        paddingLeft: inMargin ? margin : SPACE.m,
        paddingRight: SPACE.m,
        marginLeft: inMargin ? -margin : -EDGE.hang,
        marginRight: inMargin ? 0 : -EDGE.hang,
        width: inMargin ? `calc(100% + ${margin}px)` : `calc(100% + ${EDGE.hang * 2}px)`,
        ...surfaceStyle,
        ...style,
      }}
    >
      {dotColor && (
        <span
          style={
            inMargin
              ? {
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  width: margin,
                  marginLeft: -margin,
                  flexShrink: 0,
                  transform: 'translateY(-1px)',
                }
              : {
                  display: 'inline-flex',
                  alignItems: 'center',
                  flexShrink: 0,
                  transform: 'translateY(-1px)',
                }
          }
        >
          <Dot color={dotColor} size={inMargin ? 8 : 7} />
        </span>
      )}
      <div style={{ flex: 1, minWidth: 0 }}>{children}</div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// FloatingCard (Components.swift:842-856, DESIGN.md:152)
// ---------------------------------------------------------------------------

export interface FloatingCardProps {
  readonly width?: number | string;
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
  readonly role?: React.AriaRole;
  readonly 'aria-label'?: string;
}

export function FloatingCard({
  width,
  children,
  className,
  style,
  role,
  'aria-label': ariaLabel,
}: FloatingCardProps): React.ReactElement {
  const ink = useInk();
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  return (
    <div
      role={role}
      aria-label={ariaLabel}
      className={className}
      style={{
        width,
        padding: SPACE.l,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        color: rgbaToCss(ink.primary),
        ...style,
      }}
    >
      {children}
    </div>
  );
}

// ---------------------------------------------------------------------------
// SectionHeader (Components.swift:860-925, DESIGN.md:126)
// ---------------------------------------------------------------------------

export interface SectionHeaderFold {
  readonly open: boolean;
  readonly toggle: () => void;
}

export interface SectionHeaderProps {
  readonly title: string;
  readonly count?: number;
  readonly fold?: SectionHeaderFold;
  readonly trailing?: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function SectionHeader({
  title,
  count,
  fold,
  trailing,
  className,
  style,
}: SectionHeaderProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const countTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const margin = EDGE.text - EDGE.box; // 22px
  const ariaLabel = count !== undefined ? `${title}, ${count}` : title;

  const renderWords = (highlight: boolean): React.ReactElement => (
    <span
      style={{
        display: 'inline-flex',
        alignItems: 'baseline',
        gap: 7,
        transition: 'color 120ms ease-out',
      }}
    >
      <span
        className="woozy-role-label"
        style={{
          fontFamily: labelTypo.fontFamily,
          fontSize: labelTypo.fontSizePx,
          fontWeight: labelTypo.fontWeight,
          letterSpacing: labelTypo.letterSpacingPx,
          lineHeight: labelTypo.lineHeightCss,
          color: rgbaToCss(highlight ? ink.primary : ink.secondary),
        }}
      >
        {title}
      </span>
      {count !== undefined && (
        <span
          className="woozy-tabular-nums"
          style={{
            fontFamily: countTypo.fontFamily,
            fontSize: countTypo.fontSizePx,
            fontWeight: countTypo.fontWeight,
            lineHeight: countTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {count}
        </span>
      )}
    </span>
  );

  return (
    <div
      className={className}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        gap: 7,
        paddingTop: SPACE.xl,
        paddingBottom: SPACE.s,
        ...style,
      }}
    >
      {ink.style.headRule > 0 && (
        <div
          aria-hidden="true"
          style={{
            position: 'absolute',
            top: 0,
            left: 0,
            right: 0,
            height: ink.style.headRule,
            backgroundColor: rgbaToCss(ink.primary),
            pointerEvents: 'none',
          }}
        />
      )}

      {fold ? (
        <button
          type="button"
          onClick={fold.toggle}
          onMouseEnter={() => setHovering(true)}
          onMouseLeave={() => setHovering(false)}
          aria-expanded={fold.open}
          aria-label={ariaLabel}
          className="woozy-focusable"
          style={{
            position: 'relative',
            display: 'inline-flex',
            alignItems: 'center',
            minHeight: HEIGHT.compact,
            padding: 0,
            paddingLeft: margin,
            marginLeft: -margin,
            border: 'none',
            background: 'none',
            cursor: 'pointer',
            borderRadius: ink.radius.compact,
          }}
        >
          <span
            aria-hidden="true"
            style={{
              position: 'absolute',
              left: 0,
              width: margin,
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              transform: fold.open ? 'rotate(90deg)' : 'rotate(0deg)',
              transition: 'transform 160ms ease-out',
            }}
          >
            <MailIcon
              icon="chevron.right"
              size={ICON_SIZE.inline}
              weight={600}
              color={rgbaToCss(ink.secondary)}
            />
          </span>
          {renderWords(hovering)}
        </button>
      ) : (
        <div role="heading" aria-level={3} aria-label={ariaLabel}>
          {renderWords(false)}
        </div>
      )}

      <div style={{ flex: 1 }} />
      {trailing}
    </div>
  );
}
