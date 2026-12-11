// Shared inline SVG glyphs and surface helpers for the Windows shell (TitleBar and NavRail), matching ThemeStyle.iconWeight.
import React, { type CSSProperties } from 'react';
import {
  boxEdge,
  boxEdgeWidth,
  choiceMark,
  composite,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { shadowsToCss } from '../../theme/themes';
import type { FontWeight, MailInk, RGBA } from '../../theme/types';
import { STROKE } from '../../theme/types';

function strokeForWeight(ink: MailInk, fallback: FontWeight = 500): number {
  const effective = ink.style.iconWeight ?? fallback;
  switch (effective) {
    case 300:
      return 1.25;
    case 400:
      return 1.5;
    case 500:
      return 1.75;
    case 600:
      return 2.0;
    default:
      return 2.25;
  }
}

export interface ShellGlyphProps {
  readonly ink: MailInk;
  readonly size?: number;
  readonly weight?: FontWeight;
  readonly color?: string;
}

/** House glyph for Home (`house`). */
export function HomeGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <path d="M2.5 8.4L9 3l6.5 5.4" />
      <path d="M4.2 7.2V14.5a.8.8 0 0 0 .8.8h8a.8.8 0 0 0 .8-.8V7.2" />
      <path d="M7.5 15.3v-4.1a.6.6 0 0 1 .6-.6h1.8a.6.6 0 0 1 .6.6v4.1" />
    </svg>
  );
}

/** Envelope glyph for Mail (`envelope`). */
export function MailGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <rect x="2.2" y="3.8" width="13.6" height="10.4" rx="1.6" />
      <path d="M2.8 5l6.2 4.6L15.2 5" />
    </svg>
  );
}

/** Calendar glyph displaying today's day-of-month number inside (`<day>.calendar`). */
export function CalendarDayGlyph({
  ink,
  dayNumber,
  size = 17,
  weight = 500,
  color = 'currentColor',
}: ShellGlyphProps & { readonly dayNumber: number }): React.ReactElement {
  const sw = strokeForWeight(ink, weight);
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={sw}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <rect x="2.3" y="3.5" width="13.4" height="11.8" rx="2" />
      <line x1="2.3" y1="6.8" x2="15.7" y2="6.8" />
      <line x1="6" y1="2" x2="6" y2="4.3" />
      <line x1="12" y1="2" x2="12" y2="4.3" />
      <text
        x="9"
        y="12.9"
        textAnchor="middle"
        fill={color}
        stroke="none"
        fontSize={dayNumber >= 10 ? '6.8' : '7.4'}
        fontWeight="700"
        fontFamily="inherit"
        style={{ fontVariantNumeric: 'tabular-nums' }}
      >
        {dayNumber}
      </text>
    </svg>
  );
}

/** Checklist glyph for Tasks (`checklist`). */
export function TasksGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <polyline points="2.5 5.4 4.2 7.1 7.2 4" />
      <line x1="9.5" y1="5.6" x2="15.5" y2="5.6" />
      <polyline points="2.5 12.1 4.2 13.8 7.2 10.7" />
      <line x1="9.5" y1="12.3" x2="15.5" y2="12.3" />
    </svg>
  );
}

/** Search magnifier glyph (`magnifyingglass`). */
export function SearchGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <circle cx="8" cy="8" r="5" />
      <line x1="11.8" y1="11.8" x2="15.4" y2="15.4" />
    </svg>
  );
}

/** Floating To-Do Bar pill/panel glyph (`Alt+Space`). */
export function TodoBarGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <rect x="2.2" y="3.2" width="13.6" height="11.6" rx="2.2" />
      <line x1="2.2" y1="7.2" x2="15.8" y2="7.2" />
      <circle cx="5.4" cy="10.8" r="1.1" />
      <line x1="8.2" y1="10.8" x2="13.2" y2="10.8" />
    </svg>
  );
}

/** Gear glyph for Settings (`gearshape`). */
export function SettingsGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <circle cx="9" cy="9" r="2.4" />
      <path d="M14.7 9a5.7 5.7 0 0 0-.08-.95l1.48-1.15-1.35-2.34-1.78.57a5.7 5.7 0 0 0-1.64-.95L10.95 2.4h-2.7l-.38 1.78a5.7 5.7 0 0 0-1.64.95l-1.78-.57L3.1 6.9l1.48 1.15a5.8 5.8 0 0 0 0 1.9L3.1 11.1l1.35 2.34 1.78-.57c.49.4 1.05.72 1.64.95l.38 1.78h2.7l.38-1.78c.59-.23 1.15-.55 1.64-.95l1.78.57 1.35-2.34-1.48-1.15c.05-.31.08-.63.08-.95z" />
    </svg>
  );
}

/** Down-arrow circle glyph for waiting updates (`arrow.down.circle`). */
export function UpdateGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <circle cx="9" cy="9" r="6.4" />
      <line x1="9" y1="5.7" x2="9" y2="12" />
      <polyline points="6.4 9.6 9 12.2 11.6 9.6" />
    </svg>
  );
}

/** At-sign glyph for quick Mail Accounts access (`at`). */
export function AccountsGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <circle cx="9" cy="9" r="2.7" />
      <path d="M11.7 9v1.1a2 2 0 0 0 3.7.5A6.4 6.4 0 1 0 12.5 14.7" />
    </svg>
  );
}

/** Sparkles glyph for FTUE setup & AI health status (`sparkles`). */
export function SetupGlyph({ ink, size = 17, weight = 500, color = 'currentColor' }: ShellGlyphProps): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke={color}
      strokeWidth={strokeForWeight(ink, weight)}
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <path d="M9 2.5l1.35 4.25L14.6 8.1l-4.25 1.35L9 13.7l-1.35-4.25L3.4 8.1l4.25-1.35L9 2.5z" />
      <path d="M14.2 12l.55 1.55 1.55.55-1.55.55-.55 1.55-.55-1.55-1.55-.55 1.55-.55.55-1.55z" />
    </svg>
  );
}

/** Subtle Woozy Mail geometric brand mark for the frameless Windows title bar. */
export function WoozyAppMark({ color, size = 15 }: { readonly color: string; readonly size?: number }): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 16 16"
      fill="none"
      style={{ display: 'block', flexShrink: 0 }}
    >
      <rect x="1.5" y="2.8" width="13" height="10.4" rx="2.4" stroke={color} strokeWidth="1.4" />
      <path d="M2.4 4.3L8 8.6L13.6 4.3" stroke={color} strokeWidth="1.4" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

/** Crisp 1px Windows 11 Segoe Fluent caption glyphs (10×10 logical box, pixel-aligned). */
export function WinMinimizeGlyph(): React.ReactElement {
  return (
    <svg aria-hidden="true" width="10" height="10" viewBox="0 0 10 10" fill="none" shapeRendering="crispEdges">
      <line x1="0" y1="5.5" x2="10" y2="5.5" stroke="currentColor" strokeWidth="1" />
    </svg>
  );
}

export function WinMaximizeGlyph(): React.ReactElement {
  return (
    <svg aria-hidden="true" width="10" height="10" viewBox="0 0 10 10" fill="none" shapeRendering="crispEdges">
      <rect x="0.5" y="0.5" width="9" height="9" stroke="currentColor" strokeWidth="1" />
    </svg>
  );
}

export function WinRestoreGlyph(): React.ReactElement {
  return (
    <svg aria-hidden="true" width="10" height="10" viewBox="0 0 10 10" fill="none" shapeRendering="crispEdges">
      <rect x="0.5" y="2.5" width="7" height="7" stroke="currentColor" strokeWidth="1" />
      <path d="M2.5 2.5V0.5H9.5V7.5H7.5" stroke="currentColor" strokeWidth="1" />
    </svg>
  );
}

export function WinCloseGlyph(): React.ReactElement {
  return (
    <svg aria-hidden="true" width="10" height="10" viewBox="0 0 10 10" fill="none">
      <line x1="0.7" y1="0.7" x2="9.3" y2="9.3" stroke="currentColor" strokeWidth="1.1" />
      <line x1="9.3" y1="0.7" x2="0.7" y2="9.3" stroke="currentColor" strokeWidth="1.1" />
    </svg>
  );
}

/**
 * Computes the `rowSurface` style used by NavRail cells, project tiles, and CommandBar rows
 * across Classic, Bento, Noir, Riso, Swiss, Terminal, and Neubrutal themes.
 */
export function computeRowSurface(
  ink: MailInk,
  opts: {
    readonly open: boolean;
    readonly hovering: boolean;
    readonly radius: number;
    readonly openFill?: RGBA;
    readonly ruled?: boolean;
  }
): { readonly style: CSSProperties; readonly foregroundOverride?: RGBA } {
  const { open, hovering, radius, ruled = false } = opts;
  const openFill = opts.openFill ?? ink.paper;
  const baseRadius = ink.style.squareShapes ? 0 : radius;

  if (!open) {
    return {
      style: {
        borderRadius: baseRadius,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        borderTop: '1px solid transparent',
        borderLeft: '1px solid transparent',
        borderRight: '1px solid transparent',
        borderBottom:
          ruled && ink.style.rowRules
            ? 'var(--ink-hairline) solid var(--ink-rule)'
            : '1px solid transparent',
        boxShadow: 'none',
      },
    };
  }

  // Riso / printed open block
  if (ink.style.openBlock) {
    const block = ink.style.openBlock;
    return {
      style: {
        borderRadius: baseRadius,
        backgroundColor: rgbaToCss(block.colour),
        border: `${boxEdgeWidth(ink, STROKE.edge(ink))}px solid ${rgbaToCss(block.edge)}`,
        boxShadow: 'none',
      },
      foregroundOverride: block.words,
    };
  }

  // Neubrutal loud open row (ThemeStyle.swift:281 `words: false` keeps ink.primary so dark magenta uses cream text)
  if (ink.style.loud) {
    const outline = ink.style.outline;
    const hard = ink.style.hardShadow;
    return {
      style: {
        borderRadius: baseRadius,
        backgroundColor: rgbaToCss(ink.style.loud.openRow),
        border: outline
          ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
          : `1px solid ${rgbaToCss(ink.rule)}`,
        boxShadow: hard
          ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
          : 'none',
      },
    };
  }

  // Inverted selection (Noir / Terminal / Amber CRT)
  if (ink.style.selection === 'inverted') {
    const bg = composite(ink.primary, ink.paper);
    return {
      style: {
        borderRadius: baseRadius,
        backgroundColor: rgbaToCss(bg),
        border: '1px solid transparent',
        boxShadow: 'none',
      },
      foregroundOverride: ink.paper,
    };
  }

  // Bar selection (Editorial / Atelier / Blueprint / Swiss / Synthwave / Look:bar — ThemeStyle.swift:305-318)
  if (ink.style.selection === 'bar') {
    const barWidth = ink.radius.compact > 0 ? 2.5 : 2;
    return {
      style: {
        borderRadius: baseRadius,
        backgroundColor: rgbaToCss(withAlpha(ink.selection, Math.min(1, ink.selection.a * 1.15))),
        border: ink.increaseContrast
          ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
          : '1px solid transparent',
        boxShadow: `inset ${barWidth}px 0 0 0 ${rgbaToCss(choiceMark(ink))}`,
      },
    };
  }

  // Standard object-elevated open surface (Classic / Bento / Graphite / Glass themes)
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeWidth = boxEdgeWidth(ink, STROKE.edge(ink));
  return {
    style: {
      borderRadius: baseRadius,
      backgroundColor: rgbaToCss(openFill),
      border: `${edgeWidth}px solid ${rgbaToCss(edgeColor)}`,
      boxShadow: shadowsToCss(ink.objectShadows),
    },
  };
}
