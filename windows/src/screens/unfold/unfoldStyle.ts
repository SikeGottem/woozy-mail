// Unfold's measures and drawing rules: the three columns at each window width, fixed heights, the wide headline face, and the open band's tint, all derived from the theme's own tokens.
import type { CSSProperties } from 'react';
import { composite, rgbaToCss, withAlpha } from '../../theme/contrast';
import {
  faceForRole,
  getRoleType,
  groundToCss,
  resolveFontStack,
  resolveFontWeight,
} from '../../theme/themes';
import type { FontWeight, MailInk, RGBA } from '../../theme/types';

/** The three columns every line keeps to: who, what, and the one fact or the actions. */
export interface UnfoldColumns {
  readonly left: number;
  readonly right: number;
  readonly gap: number;
  readonly leading: number;
  readonly trailing: number;
  /** The open email's headline size, and a line's that needs you. */
  readonly open: number;
  readonly line: number;
  /** Under 640: one column, the actions in a row along the bottom. */
  readonly stacked: boolean;
  /** Where the middle column starts, from the window's edge. */
  readonly middle: number;
}

function columns(c: Omit<UnfoldColumns, 'middle'>): UnfoldColumns {
  return { ...c, middle: c.stacked ? c.leading : c.leading + c.left + c.gap };
}

const WIDE = columns({ left: 156, right: 118, gap: 32, leading: 28, trailing: 32, open: 35, line: 21, stacked: false });
const SMALL = columns({ left: 104, right: 100, gap: 20, leading: 26, trailing: 20, open: 26, line: 19, stacked: false });
const STACKED = columns({ left: 0, right: 0, gap: 0, leading: 26, trailing: 20, open: 24, line: 18, stacked: true });

export function columnsAt(width: number): UnfoldColumns {
  if (width >= 940) return WIDE;
  if (width >= 640) return SMALL;
  return STACKED;
}

/** Unfold's fixed heights and widths, in px. */
export const UNFOLD = {
  bar: 46,
  /** A line that needs you, and one that is just for reading. */
  need: 64,
  read: 42,
  header: 88,
  action: 30,
  answer: 37,
  /** The widest an email's plain words, and the answers under them, are set. */
  words: 660,
  answers: 700,
  /** The unread dot's centre from the window's edge. */
  dot: 15,
} as const;

/** What marks the open thing: a tint of the accent, or the wash where a theme keeps colour out of its page. */
export function openTint(ink: MailInk): RGBA {
  return ink.style.links === 'underlinedInk'
    ? ink.wash
    : withAlpha(ink.accent, ink.isDark ? 0.17 : 0.11);
}

function glassLayers(ink: MailInk, over: readonly RGBA[]): CSSProperties {
  const ground = groundToCss(ink.ground);
  const flat = over.map((c) => `linear-gradient(${rgbaToCss(c)}, ${rgbaToCss(c)})`);
  const images = ground.backgroundImage === 'none' ? flat : [...flat, ground.backgroundImage];
  return {
    backgroundColor: ground.backgroundColor,
    backgroundImage: images.join(', '),
    backgroundAttachment: 'fixed',
    backgroundSize: '100vw 100vh',
  };
}

/** The page itself: always solid, so an email can scroll under its own header. */
export function pageFill(ink: MailInk): CSSProperties {
  if (ink.sheet.glass && !ink.increaseContrast) return glassLayers(ink, [ink.sheet.glass]);
  return { backgroundColor: rgbaToCss(ink.paper) };
}

/** The open band's ground: the page with the tint over it. Loud themes take their open row's block. */
export function openBandFill(ink: MailInk): CSSProperties {
  if (ink.style.loud) return { backgroundColor: rgbaToCss(ink.style.loud.openRow) };
  const tint = openTint(ink);
  if (ink.sheet.glass && !ink.increaseContrast) return glassLayers(ink, [tint, ink.sheet.glass]);
  return { backgroundColor: rgbaToCss(composite(tint, ink.paper)) };
}

/** Half the open tint, for a day's column: seen through, so the grid's lines stay. */
export function todayTint(ink: MailInk): RGBA {
  const base = ink.style.loud ? ink.style.loud.openRow : openTint(ink);
  return withAlpha(base, base.a * 0.5);
}

/** A headline's face: the system display face set wide where the font can, or the theme's own display face as it is. */
export function headlineStyle(ink: MailInk, size: number, weight: FontWeight): CSSProperties {
  const role = getRoleType(ink.style, 'display');
  const face = faceForRole(ink, 'display');
  const drawn = size * role.scale * face.sizeScale;
  const plain = face.family === null && face.design === 'default' && face.windowsStack.includes('Segoe UI Variable Text');
  return {
    fontFamily: resolveFontStack(ink, 'display'),
    fontSize: drawn,
    fontWeight: resolveFontWeight(face, role, weight),
    fontStretch: plain ? 'expanded' : undefined,
    letterSpacing: role.tracking !== null ? role.tracking * size * role.scale : undefined,
    lineHeight: 1.2,
  };
}

/** Text at a size between the scale's, in the theme's body face. */
export function wordsStyle(ink: MailInk, size = 15, weight: FontWeight = 400): CSSProperties {
  const role = getRoleType(ink.style, 'body');
  const face = faceForRole(ink, 'body');
  return {
    fontFamily: resolveFontStack(ink, 'body'),
    fontSize: size * role.scale * face.sizeScale,
    fontWeight: resolveFontWeight(face, role, weight),
    lineHeight: 1.3,
  };
}

/** The CSS variables unfold.css draws from. */
export function unfoldVars(ink: MailInk, c: UnfoldColumns): CSSProperties {
  return {
    '--unfold-tint': rgbaToCss(openTint(ink)),
    '--unfold-rule': `max(var(--ink-hairline), 1px) solid ${rgbaToCss(ink.rule)}`,
    '--unfold-left': `${c.left}px`,
    '--unfold-right': `${c.right}px`,
    '--unfold-gap': `${c.gap}px`,
    '--unfold-leading': `${c.leading}px`,
    '--unfold-trailing': `${c.trailing}px`,
    '--unfold-middle': `${c.middle}px`,
  } as CSSProperties;
}
