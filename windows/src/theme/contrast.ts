// WCAG 2.1 contrast math, AccentColour derivation, ThemeColours recolouring, HomeContrast computation, and MailInk helpers.
import {
  CLASSIC_STYLE,
  STROKE,
  type ContrastPair,
  type DeadlineTone,
  type DerivedAccent,
  type EventInks,
  type HomeLook,
  type HomePictureExtremes,
  type InkBlock,
  type MailInk,
  type RGBA,
  type ThemeColours,
  type ThemeStyle,
} from './types';

// ---------------------------------------------------------------------------
// Core RGBA & WCAG 2.1 Contrast Math (Theme.swift:676-707)
// ---------------------------------------------------------------------------

export const WHITE: RGBA = { r: 1, g: 1, b: 1, a: 1 };
export const BLACK: RGBA = { r: 0, g: 0, b: 0, a: 1 };
export const TRANSPARENT: RGBA = { r: 0, g: 0, b: 0, a: 0 };

export function rgba(r: number, g: number, b: number, a = 1): RGBA {
  return { r, g, b, a };
}

export function withAlpha(c: RGBA, a: number): RGBA {
  return { r: c.r, g: c.g, b: c.b, a };
}

export function fromHex(value: number, a = 1): RGBA {
  return {
    r: ((value >> 16) & 0xff) / 255,
    g: ((value >> 8) & 0xff) / 255,
    b: (value & 0xff) / 255,
    a,
  };
}

export function rgbaEquals(a: RGBA, b: RGBA, epsilon = 1e-6): boolean {
  return (
    Math.abs(a.r - b.r) <= epsilon &&
    Math.abs(a.g - b.g) <= epsilon &&
    Math.abs(a.b - b.b) <= epsilon &&
    Math.abs(a.a - b.a) <= epsilon
  );
}

/** Parse "#RRGGBB" (leading '#' optional) into opaque RGBA; returns null for anything else. */
export function parseHex(hex: string | null | undefined): RGBA | null {
  if (!hex) return null;
  let text = hex.trim();
  if (text.startsWith('#')) text = text.slice(1);
  if (!/^[0-9a-fA-F]{6}$/.test(text)) return null;
  return fromHex(parseInt(text, 16), 1);
}

/** Format an RGBA colour as uppercase "#RRGGBB", dropping alpha. */
export function formatHex(c: RGBA): string {
  const byte = (v: number): number => Math.round(Math.min(1, Math.max(0, v)) * 255);
  return `#${[c.r, c.g, c.b]
    .map((v) => byte(v).toString(16).padStart(2, '0'))
    .join('')
    .toUpperCase()}`;
}

/** Serialize RGBA to compact CSS colour syntax (hex when opaque, rgba() when translucent). */
export function rgbaToCss(c: RGBA): string {
  if (c.a <= 0) return 'transparent';
  const r = Math.round(Math.min(1, Math.max(0, c.r)) * 255);
  const g = Math.round(Math.min(1, Math.max(0, c.g)) * 255);
  const b = Math.round(Math.min(1, Math.max(0, c.b)) * 255);
  if (c.a >= 0.9995) {
    return `#${r.toString(16).padStart(2, '0')}${g.toString(16).padStart(2, '0')}${b.toString(16).padStart(2, '0')}`.toUpperCase();
  }
  const alpha = Math.round(Math.min(1, Math.max(0, c.a)) * 10000) / 10000;
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

/** Source-over alpha compositing of `fg` onto an opaque background `bg` (Theme.swift:691-693). */
export function composite(fg: RGBA, bg: RGBA): RGBA {
  const inv = 1 - fg.a;
  return {
    r: fg.r * fg.a + bg.r * inv,
    g: fg.g * fg.a + bg.g * inv,
    b: fg.b * fg.a + bg.b * inv,
    a: 1,
  };
}

export const over = composite;

/** WCAG 2.1 sRGB relative luminance (Theme.swift:695-698; threshold 0.04045). */
export function relativeLuminance(c: RGBA): number {
  const linear = (ch: number): number => (ch <= 0.04045 ? ch / 12.92 : Math.pow((ch + 0.055) / 1.055, 2.4));
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

/** WCAG 2.1 contrast ratio, compositing translucent ground over `under` first (Theme.swift:702-707). */
export function ratio(fg: RGBA, bg: RGBA, under: RGBA = WHITE): number {
  const back = composite(bg, under);
  const front = composite(fg, back);
  const l1 = relativeLuminance(front);
  const l2 = relativeLuminance(back);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

export const contrastRatio = ratio;

/** Picks pure WHITE or BLACK maximizing WCAG 2.1 contrast against `fill` (always >= 4.58:1). */
export function contrastInkOn(fill: RGBA, under: RGBA = WHITE): RGBA {
  const opaqueFill = fill.a >= 0.999 ? fill : composite(fill, under);
  return ratio(WHITE, opaqueFill) >= ratio(BLACK, opaqueFill) ? WHITE : BLACK;
}

/** Parses CSS hex (`#RGB`, `#RRGGBB`) or `rgb(...)` / `rgba(...)` strings into RGBA. */
export function parseCssColor(raw: string | null | undefined): RGBA | null {
  if (!raw) return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed === 'transparent' || trimmed === 'currentColor') return null;
  if (trimmed.startsWith('#')) {
    const body = trimmed.slice(1);
    if (/^[0-9a-fA-F]{6}$/.test(body)) {
      return parseHex(trimmed);
    }
    if (/^[0-9a-fA-F]{3}$/.test(body)) {
      const expanded = `#${body[0]}${body[0]}${body[1]}${body[1]}${body[2]}${body[2]}`;
      return parseHex(expanded);
    }
    return null;
  }
  const rgbMatch = /^rgba?\(\s*([0-9.]+)\s*,\s*([0-9.]+)\s*,\s*([0-9.]+)(?:\s*,\s*([0-9.]+))?\s*\)$/i.exec(
    trimmed
  );
  if (rgbMatch) {
    const r = Math.min(255, Math.max(0, Number(rgbMatch[1]))) / 255;
    const g = Math.min(255, Math.max(0, Number(rgbMatch[2]))) / 255;
    const b = Math.min(255, Math.max(0, Number(rgbMatch[3]))) / 255;
    const a = rgbMatch[4] !== undefined ? Math.min(1, Math.max(0, Number(rgbMatch[4]))) : 1;
    if (Number.isFinite(r) && Number.isFinite(g) && Number.isFinite(b) && Number.isFinite(a)) {
      return rgba(r, g, b, a);
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Color Space Conversions: RGB <-> HSL & RGB -> HSV
// ---------------------------------------------------------------------------

export function rgbToHsl(c: RGBA): [h: number, s: number, l: number] {
  const maxV = Math.max(c.r, c.g, c.b);
  const minV = Math.min(c.r, c.g, c.b);
  const l = (maxV + minV) / 2;
  if (maxV === minV) return [0, 0, l];
  const d = maxV - minV;
  const s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV);
  let h: number;
  if (maxV === c.r) h = (c.g - c.b) / d + (c.g < c.b ? 6 : 0);
  else if (maxV === c.g) h = (c.b - c.r) / d + 2;
  else h = (c.r - c.g) / d + 4;
  return [h / 6, s, l];
}

export function hslToRgb(h: number, s: number, l: number): RGBA {
  if (s <= 0) return rgba(l, l, l, 1);
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  const channel = (t0: number): number => {
    let t = t0;
    if (t < 0) t += 1;
    if (t > 1) t -= 1;
    if (t < 1 / 6) return p + (q - p) * 6 * t;
    if (t < 1 / 2) return q;
    if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
    return p;
  };
  return rgba(channel(h + 1 / 3), channel(h), channel(h - 1 / 3), 1);
}

/** Convert sRGB to HSV (hue in degrees [0, 360), saturation & value in [0, 1]). */
export function rgbToHsv(c: RGBA): { h: number; s: number; v: number } {
  const high = Math.max(c.r, c.g, c.b);
  const low = Math.min(c.r, c.g, c.b);
  const span = high - low;
  const s = high > 0 ? span / high : 0;
  if (span === 0) return { h: 0, s, v: high };
  let hue: number;
  if (high === c.r) hue = (c.g - c.b) / span;
  else if (high === c.g) hue = 2 + (c.b - c.r) / span;
  else hue = 4 + (c.r - c.g) / span;
  hue *= 60;
  if (hue < 0) hue += 360;
  return { h: hue, s, v: high };
}

function mixRgb(a: RGBA, b: RGBA, share: number): RGBA {
  return rgba(a.r + (b.r - a.r) * share, a.g + (b.g - a.g) * share, a.b + (b.b - a.b) * share, 1);
}

// ---------------------------------------------------------------------------
// AccentColour Derivation (AccentColour.swift:4-140)
// ---------------------------------------------------------------------------

export function accentFloors(increaseContrast: boolean): { fill: number; text: number } {
  return increaseContrast ? { fill: 4.5, text: 7.0 } : { fill: 3.0, text: 4.5 };
}

/** 200-step lightness walk toward white (lighter=true) or black (lighter=false), preserving hue & saturation. */
export function nudge(colour: RGBA, lighter: boolean, passes: (c: RGBA) => boolean): RGBA {
  if (passes(colour)) return colour;
  const [h, s, l] = rgbToHsl(colour);
  for (let step = 1; step <= 200; step++) {
    const target = lighter ? l + ((1 - l) * step) / 200 : l * (1 - step / 200);
    const moved = hslToRgb(h, s, target);
    if (passes(moved)) return moved;
  }
  return lighter ? WHITE : BLACK;
}

/** Collect every opaque surface an accent sits on in this ink (AccentColour.swift:40-51). */
export function accentSurfaces(ink: MailInk): RGBA[] {
  const paper = composite(ink.paper, WHITE);
  const base = composite(ink.ground.base, WHITE);
  const grounds: RGBA[] = [base];
  if (ink.ground.kind === 'wash') {
    for (const stop of ink.ground.stops) {
      grounds.push(composite(stop.color, base));
    }
  }
  const all: RGBA[] = [
    paper,
    composite(ink.raised, paper),
    composite(ink.card, paper),
    ...grounds,
    ...grounds.map((g) => composite(ink.card, g)),
  ];
  if (ink.sheet.glass) {
    for (const g of grounds) {
      all.push(composite(ink.sheet.glass, g));
    }
  }
  return all;
}

/** Pure derivation turning one picked colour into readable fill, onFill, text, and optional toastAction. */
export function deriveAccent(
  picked: RGBA,
  surfaces: readonly RGBA[],
  dark: boolean,
  increaseContrast: boolean,
  toastFill?: RGBA | null
): DerivedAccent {
  const floors = accentFloors(increaseContrast);
  const solid = rgba(picked.r, picked.g, picked.b, 1);
  const clears = (c: RGBA, floor: number): boolean => surfaces.every((s) => ratio(c, s) >= floor);
  const bestInk = (fill: RGBA): [RGBA, number] => {
    const w = ratio(WHITE, fill);
    const b = ratio(BLACK, fill);
    // Prefer white whenever it clears WCAG AA (4.5:1) so crimson/red/royal accents get crisp white labels instead of black.
    if (w >= 4.5) return [WHITE, w];
    return w >= b ? [WHITE, w] : [BLACK, b];
  };

  const fill = nudge(solid, dark, (c) => clears(c, floors.fill) && bestInk(c)[1] >= 4.5);
  const text = nudge(solid, dark, (c) => clears(c, floors.text));
  const toastAction = toastFill
    ? nudge(solid, relativeLuminance(toastFill) < 0.18, (c) => ratio(c, toastFill) >= floors.text)
    : null;

  return {
    fill,
    onFill: bestInk(fill)[0],
    text,
    toastAction,
  };
}

export const AccentColour = {
  parse: parseHex,
  hex: formatHex,
  floors: accentFloors,
  nudge,
  surfaces: accentSurfaces,
  derive: deriveAccent,
  hsl: rgbToHsl,
  rgb: hslToRgb,
} as const;

/** Apply a picked accent to an ink while preserving status colours (AccentColour.swift:130-139). */
export function withAccent(ink: MailInk, picked: RGBA): MailInk {
  const derived = deriveAccent(
    picked,
    accentSurfaces(ink),
    ink.isDark,
    ink.increaseContrast,
    ink.toast ? ink.toast.fill : null
  );
  return {
    ...ink,
    accent: derived.fill,
    onAccent: derived.onFill,
    accentText: derived.text,
    toast:
      ink.toast && derived.toastAction
        ? { ...ink.toast, action: derived.toastAction }
        : ink.toast,
  };
}

// ---------------------------------------------------------------------------
// ThemeColours Recolouring (ThemeColours.swift:43-165)
// ---------------------------------------------------------------------------

export function themeColoursKey(themeId: string, dark: boolean): string {
  return dark ? `${themeId}.dark` : themeId;
}

export function isThemeColoursEmpty(colours?: ThemeColours | null): boolean {
  if (!colours) return true;
  return !colours.background && !colours.panels && !colours.text && !colours.accent;
}

export function recolouredInk(ink: MailInk, colours: ThemeColours): MailInk {
  const pickedGround = parseHex(colours.background);
  const pickedPanel = parseHex(colours.panels);
  const pickedText = parseHex(colours.text);
  if (!pickedGround && !pickedPanel && !pickedText) return ink;

  const flood = ink.style.flood;
  const panel = pickedPanel ?? composite(ink.paper, WHITE);
  const worst = (colour: RGBA, surfaces: readonly RGBA[]): number =>
    surfaces.reduce((min, s) => Math.min(min, ratio(colour, s)), 21);
  const dark = relativeLuminance(panel) < 0.18;

  let textRaw = pickedText ?? composite(ink.primary, panel);
  let text = rgba(textRaw.r, textRaw.g, textRaw.b, 1);

  if (!pickedText && ratio(text, panel) < 4.5) {
    text = dark ? rgba(0.95, 0.95, 0.96, 1) : rgba(0.09, 0.09, 0.1, 1);
  } else if (ratio(text, panel) < 4.5) {
    const toWhite = nudge(text, true, (c) => ratio(c, panel) >= 4.5);
    const toBlack = nudge(text, false, (c) => ratio(c, panel) >= 4.5);
    const preferred = dark ? toWhite : toBlack;
    text = ratio(preferred, panel) >= 4.5 ? preferred : dark ? toBlack : toWhite;
  }

  let ground = composite(ink.ground.base, WHITE);
  let groundMoved = false;
  if (!flood) {
    const asked = pickedGround ?? ground;
    ground = nudge(asked, relativeLuminance(text) < 0.18, (c) => ratio(text, c) >= 4.5);
    groundMoved = pickedGround !== null || !rgbaEquals(ground, asked);
  }

  const under: readonly RGBA[] = flood ? [panel] : [panel, ground];
  const readable = (colour: RGBA, floor: number): RGBA => {
    const solid = composite(colour, panel);
    return nudge(solid, dark, (c) => worst(c, under) >= floor);
  };
  const quiet = (colour: RGBA, share: number): RGBA => {
    const alpha = colour.a;
    return withAlpha(text, alpha > 0.001 && alpha < 0.999 ? alpha : share);
  };

  const noteCandidates = [ink.increaseContrast ? 0.9 : 0.76, 0.86, 1];
  const notes = noteCandidates.find((a) => worst(withAlpha(text, a), under) >= 4.5) ?? 1;

  let nextFlood = flood;
  if (pickedGround && flood) {
    const block = pickedGround;
    const cream = rgba(0.984, 0.973, 0.945, 1);
    const deep = rgba(0.09, 0.07, 0.1, 1);
    const words = ratio(cream, block) >= ratio(deep, block) ? cream : deep;
    const lightWords = words === cream;
    const onFloodColor = (colour: RGBA, floor: number): RGBA =>
      nudge(composite(colour, block), lightWords, (c) => ratio(c, block) >= floor);

    nextFlood = {
      ...flood,
      block,
      deep: mixRgb(block, lightWords ? BLACK : WHITE, 0.22),
      words,
      rule: withAlpha(words, ink.increaseContrast ? 0.6 : 0.3),
      mark: onFloodColor(flood.mark, 3),
      accentWords: onFloodColor(flood.accentWords, 4.5),
      red: onFloodColor(flood.red, 4.5),
      amber: onFloodColor(flood.amber, 4.5),
      green: onFloodColor(flood.green, 4.5),
      dots: flood.dots.map((d) => onFloodColor(d, 3)),
    };
  }

  const clearGlass = pickedPanel !== null || dark !== ink.isDark;
  const nextSheet = {
    ...ink.sheet,
    edge: ink.sheet.edge.a > 0.001 ? quiet(ink.sheet.edge, 1) : ink.sheet.edge,
    // Custom panel colours (or an appearance flip) must render as solid panels so dark custom panels
    // never show white text over light frosted glass (~1.1:1) (ThemeColours.swift:130-135).
    glass: clearGlass ? null : ink.sheet.glass,
  };

  return {
    ...ink,
    isDark: dark,
    primary: text,
    secondary: withAlpha(text, notes),
    rim: quiet(ink.rim, 0.2),
    wash: quiet(ink.wash, 0.08),
    rule: quiet(ink.rule, ink.increaseContrast ? 0.5 : 0.16),
    buttonFill: quiet(ink.buttonFill, 0.1),
    hover: quiet(ink.hover, 0.06),
    selection: quiet(ink.selection, 0.12),
    sheet: nextSheet,
    red: readable(ink.red, 4.5),
    amber: readable(ink.amber, 4.5),
    green: readable(ink.green, 4.5),
    dots: ink.dots.map((d) => readable(d, 3)),
    paper: pickedPanel ? panel : ink.paper,
    surface: pickedPanel ? panel : ink.surface,
    raised: pickedPanel ? mixRgb(panel, text, dark ? 0.08 : 0) : ink.raised,
    card: pickedPanel ? mixRgb(panel, text, 0.06) : ink.card,
    sidebar: !flood && groundMoved ? ground : ink.sidebar,
    ground: !flood && groundMoved ? { kind: 'flat', base: ground } : ink.ground,
    style: nextFlood !== flood ? { ...ink.style, flood: nextFlood } : ink.style,
  };
}

// ---------------------------------------------------------------------------
// MailInk Derived Views & Helpers (Ink.swift & ThemeStyle.swift)
// ---------------------------------------------------------------------------

/** Toast-scoped ink matching Ink.swift:136-151 (`isDark` unconditionally set to true). */
export function forToastInk(ink: MailInk): MailInk {
  const toast = ink.toast;
  if (!toast) return ink;
  return {
    ...ink,
    primary: toast.text,
    secondary: withAlpha(toast.text, 0.8),
    accent: toast.action,
    accentText: toast.action,
    red: toast.danger,
    green: toast.done,
    raised: toast.fill,
    rim: toast.edge,
    rule: toast.edge,
    hover: withAlpha(toast.text, 0.1),
    isDark: true,
  };
}

/** Inverted-block ink matching ThemeStyle.swift:185-194. */
export function invertedInk(ink: MailInk): MailInk {
  return {
    ...ink,
    primary: ink.paper,
    secondary: withAlpha(ink.paper, 0.78),
    accentText: ink.paper,
    rule: withAlpha(ink.paper, 0.4),
    hover: withAlpha(ink.paper, 0.1),
    isDark: !ink.isDark,
  };
}

/** Flood-pane ink matching ThemeStyle.swift:697-728 (Riso blue flood left columns). */
export function onFloodInk(ink: MailInk): MailInk {
  const flood = ink.style.flood;
  if (!flood) return ink;
  return {
    ...ink,
    isDark: true,
    primary: flood.words,
    secondary: withAlpha(flood.words, flood.notes),
    accent: flood.mark,
    onAccent: flood.onMark,
    accentText: flood.accentWords,
    red: flood.red,
    amber: flood.amber,
    green: flood.green,
    surface: flood.block,
    sidebar: flood.block,
    ground: { kind: 'flat', base: flood.block },
    paper: flood.deep,
    raised: flood.deep,
    card: flood.deep,
    wash: flood.deep,
    rim: flood.rule,
    rule: flood.rule,
    hover: withAlpha(flood.words, 0.12),
    selection: withAlpha(flood.words, 0.2),
    buttonFill: withAlpha(flood.words, 0.16),
    veil: withAlpha(flood.block, 0.7),
    dots: flood.dots,
    style: {
      ...ink.style,
      flood: null,
      openBlock: flood.open,
      eventInks: flood.events,
      grain: 0,
    },
  };
}

/** Print-block scoped ink matching ThemeStyle.swift:734-741. */
export function printingBlockInk(ink: MailInk, block: InkBlock | null): MailInk {
  if (!block) return ink;
  return {
    ...ink,
    primary: block.words,
    secondary: withAlpha(block.words, block.notes),
    paper: block.colour,
  };
}

export function eventInkHue(colour: RGBA): number | null {
  const { h, s, v } = rgbToHsv(colour);
  if (v <= 0 || s < 0.15) return null;
  return h;
}

function eventInkPrints(events: EventInks, colour: RGBA): [InkBlock, InkBlock] {
  const hue = eventInkHue(colour);
  if (hue === null) return [events.firstScreen, events.firstScreen];
  if (hue >= 190 && hue < 250) return [events.first, events.firstScreen];
  if (hue >= 250 && hue < 345) return [events.second, events.secondScreen];
  if (hue >= 70 && hue < 190) return [events.firstScreen, events.firstScreen];
  return [events.secondScreen, events.secondScreen];
}

export function eventBlock(ink: MailInk, colour: RGBA, share: number): InkBlock | null {
  const events = ink.style.eventInks;
  if (!events) return null;
  const [solid, screen] = eventInkPrints(events, colour);
  return share >= 0.95 ? solid : screen;
}

export function calendarMark(ink: MailInk, colour: RGBA): RGBA {
  const events = ink.style.eventInks;
  if (!events) return colour;
  const [solid, screen] = eventInkPrints(events, colour);
  if (solid !== screen) return solid.colour;
  return screen === events.firstScreen ? events.firstTint : events.secondTint;
}

export function eventFill(ink: MailInk): number {
  return ink.style.cards === 'ruled' || ink.style.eventInks !== null ? 0 : 1;
}

export function loudFill(ink: MailInk, colour: RGBA): RGBA {
  const loud = ink.style.loud;
  if (!loud || loud.fills.length === 0) return colour;
  const { h, s } = rgbToHsv(colour);
  if (s <= 0.15) return loud.plain;
  const distance = (targetHue: number): number => {
    const d = Math.abs(targetHue - h) % 360;
    return Math.min(d, 360 - d);
  };
  let best = loud.fills[0];
  let bestDist = distance(best.hue);
  for (let i = 1; i < loud.fills.length; i++) {
    const candidate = loud.fills[i];
    const dist = distance(candidate.hue);
    if (dist < bestDist) {
      best = candidate;
      bestDist = dist;
    }
  }
  return best.colour;
}

export function eventLookTint(dark: boolean): number {
  return dark ? 0.36 : 0.2;
}

export function eventTint(ink: MailInk, colour: RGBA, share: number): RGBA {
  if (ink.style.loud !== null) return loudFill(ink, colour);
  return withAlpha(colour, share * eventFill(ink));
}

export function eventStands(ink: MailInk, share: number): boolean {
  return ink.style.loud !== null && share >= eventLookTint(ink.isDark) * 0.75;
}

export function eventEdge(ink: MailInk, colour: RGBA): RGBA {
  return ink.style.loud ? ink.style.loud.words : colour;
}

export function eventRingWidth(ink: MailInk): number {
  return ink.style.loud === null ? STROKE.ring : 4;
}

export function accentGlyph(ink: MailInk): RGBA {
  return ink.style.links === 'underlinedInk' ? ink.primary : ink.accentText;
}

export function doneMark(ink: MailInk): RGBA {
  return ink.style.dots === 'ink' ? ink.primary : ink.green;
}

export function choiceMark(ink: MailInk): RGBA {
  return ink.style.links === 'underlinedInk' ? ink.primary : ink.accent;
}

export function tickDone(ink: MailInk): RGBA {
  return ink.style.printedMarks ? ink.primary : ink.green;
}

export function liftedFill(ink: MailInk): number {
  return ink.style.printedMarks ? 0 : 1;
}

export function isSquareMark(ink: MailInk): boolean {
  return ink.style.printedMarks || ink.style.loud?.squareMarks === true;
}

export function invertsPickedSegment(ink: MailInk): boolean {
  return (
    (ink.style.squareShapes || ink.style.blockSegments) &&
    ink.style.selection === 'inverted' &&
    ink.style.controls === 'filled'
  );
}

export function boxEdge(ink: MailInk, classic: RGBA): RGBA {
  return ink.style.outline?.colour ?? classic;
}

export function boxEdgeWidth(ink: MailInk, classic: number): number {
  return ink.style.outline?.width ?? classic;
}

export function isStyleCustomized(style: ThemeStyle): boolean {
  return JSON.stringify(style) !== JSON.stringify(CLASSIC_STYLE);
}

// ---------------------------------------------------------------------------
// Project & Account Dots (Ink.swift:160-189)
// ---------------------------------------------------------------------------

const CATCH_ALL_PROJECTS = new Set([
  'general',
  'misc',
  'miscellaneous',
  'other',
  'inbox',
  'none',
  'uncategorized',
  'uncategorised',
]);

export function isCatchAllProject(name: string): boolean {
  return CATCH_ALL_PROJECTS.has(name.trim().toLowerCase());
}

const FNV_OFFSET = 0xcbf29ce484222325n;
const FNV_PRIME = 0x100000001b3n;
const MASK_64 = 0xffffffffffffffffn;

/** 64-bit FNV-1a modulo 8 over lowercased UTF-8 project name (Ink.swift:181-189). */
export function projectDotIndex(name: string | null | undefined): number | null {
  const trimmed = name?.trim();
  if (!trimmed || isCatchAllProject(trimmed)) return null;
  let hash = FNV_OFFSET;
  const bytes = new TextEncoder().encode(trimmed.toLowerCase());
  for (const byte of bytes) {
    hash ^= BigInt(byte);
    hash = (hash * FNV_PRIME) & MASK_64;
  }
  return Number(hash % 8n);
}

export function projectDot(ink: MailInk, name: string | null | undefined): RGBA | null {
  const index = projectDotIndex(name);
  if (index === null || ink.dots.length === 0) return null;
  return ink.dots[index % ink.dots.length];
}

export function accountDot(ink: MailInk, colorIndex: number): RGBA {
  const count = ink.dots.length;
  return ink.dots[((colorIndex % count) + count) % count];
}

export function deadlineToneColor(ink: MailInk, tone: DeadlineTone): RGBA {
  switch (tone) {
    case 'late':
      return ink.red;
    case 'soon':
      return ink.amber;
    case 'plain':
      return ink.secondary;
  }
}

// ---------------------------------------------------------------------------
// Exhaustive Contrast Verification Matrix (Theme.swift:722-799, ThemeStyle.swift:791-814,914-926)
// ---------------------------------------------------------------------------

function makePair(name: string, text: RGBA, ground: RGBA, under: RGBA, minimum = 4.5): ContrastPair {
  return {
    name,
    text,
    ground,
    under,
    minimum,
    ratio: ratio(text, ground, under),
  };
}

export function knockoutPairs(ink: MailInk): ContrastPair[] {
  const block = composite(ink.primary, ink.paper);
  const notes = ink.secondary.a;
  return [
    makePair('words knocked out of a block', ink.paper, block, block),
    makePair('notes knocked out of a block', withAlpha(ink.paper, notes), block, block),
  ];
}

export function printPairs(ink: MailInk): ContrastPair[] {
  const pairs: ContrastPair[] = [];
  if (ink.style.flood !== null) {
    for (const pair of contrastPairs(onFloodInk(ink))) {
      pairs.push({ ...pair, name: `flood: ${pair.name}` });
    }
  }
  if (ink.style.openBlock !== null) {
    const open = ink.style.openBlock;
    pairs.push(makePair('words on the open block', open.words, open.colour, open.colour));
    pairs.push(
      makePair('notes on the open block', withAlpha(open.words, ink.secondary.a), open.colour, open.colour)
    );
  }
  if (ink.style.eventInks !== null) {
    const events = ink.style.eventInks;
    const blocks: readonly [string, InkBlock][] = [
      ['first', events.first],
      ['second', events.second],
      ['first screen', events.firstScreen],
      ['second screen', events.secondScreen],
    ];
    for (const [name, block] of blocks) {
      pairs.push(makePair(`event words on the ${name} print`, block.words, block.colour, block.colour));
      pairs.push(
        makePair(
          `event notes on the ${name} print`,
          withAlpha(block.words, block.notes),
          block.colour,
          block.colour
        )
      );
    }
  }
  return pairs;
}

export function loudPairs(ink: MailInk): ContrastPair[] {
  const loud = ink.style.loud;
  if (!loud) return [];
  const pairs: ContrastPair[] = [];
  loud.fills.forEach((fill, index) => {
    pairs.push(makePair(`block words on loud fill ${index + 1}`, loud.words, fill.colour, fill.colour));
  });
  pairs.push(makePair('block words on the plain fill', loud.words, loud.plain, loud.plain));
  const words: readonly [string, RGBA][] = [
    ['primary', ink.primary],
    ['secondary', ink.secondary],
    ['accent words', ink.accentText],
    ['red', ink.red],
    ['amber', ink.amber],
  ];
  for (const [word, colour] of words) {
    pairs.push(makePair(`${word} on the open row's block`, colour, loud.openRow, loud.openRow));
  }
  return pairs;
}

export function contrastPairs(ink: MailInk): ContrastPair[] {
  const grounds: Array<[string, RGBA, RGBA]> = [
    ['ground', ink.ground.base, ink.ground.base],
    ['paper', ink.paper, ink.paper],
    ['raised', ink.raised, ink.raised],
    ['card', ink.card, ink.paper],
    ['card on ground', ink.card, ink.ground.base],
    ['selection', ink.selection, ink.paper],
    ['open row', ink.paper, ink.paper],
  ];

  if (ink.ground.kind === 'wash') {
    ink.ground.stops.forEach((stop, index) => {
      const solid = composite(stop.color, ink.ground.base);
      grounds.push([`wash ${index + 1}`, solid, solid]);
    });
  }

  const pairs: ContrastPair[] = [];
  for (const [name, ground, under] of grounds) {
    pairs.push(makePair(`primary on ${name}`, ink.primary, ground, under));
    pairs.push(makePair(`secondary on ${name}`, ink.secondary, ground, under));
    if (name === 'selection') continue;
    pairs.push(makePair(`accent words on ${name}`, ink.accentText, ground, under));
    if (name === 'card on ground') continue;
    pairs.push(makePair(`red on ${name}`, ink.red, ground, under));
    pairs.push(makePair(`amber on ${name}`, ink.amber, ground, under));
  }

  pairs.push(makePair('words on accent', ink.onAccent, ink.accent, ink.paper));

  if (ink.style.selection === 'inverted' && ink.style.knockout) {
    pairs.push(...knockoutPairs(ink));
  } else if (ink.style.selection === 'inverted') {
    const block = composite(ink.primary, ink.paper);
    for (const [name, words] of [
      ['words', ink.primary],
      ['notes', ink.secondary],
    ] as const) {
      const flipped = rgba(1 - words.r, 1 - words.g, 1 - words.b, words.a);
      pairs.push(makePair(`${name} on an inverted block`, flipped, block, block));
    }
  }

  if (ink.sheet.glass !== null) {
    const unders: Array<[string, RGBA]> = [['base', ink.ground.base]];
    if (ink.ground.kind === 'wash') {
      ink.ground.stops.forEach((stop, index) => {
        unders.push([`wash ${index + 1}`, composite(stop.color, ink.ground.base)]);
      });
    }
    for (const [name, under] of unders) {
      const solid = composite(ink.sheet.glass, under);
      for (const [word, colour] of [
        ['primary', ink.primary],
        ['secondary', ink.secondary],
        ['accent words', ink.accentText],
        ['red', ink.red],
        ['amber', ink.amber],
      ] as const) {
        pairs.push(makePair(`${word} on glass over ${name}`, colour, solid, solid));
      }
      const card = composite(ink.card, solid);
      pairs.push(makePair(`primary on a card on glass over ${name}`, ink.primary, card, card));
      pairs.push(makePair(`secondary on a card on glass over ${name}`, ink.secondary, card, card));
    }
  }

  if (ink.toast !== null) {
    pairs.push(makePair('toast words', ink.toast.text, ink.toast.fill, ink.toast.fill));
    pairs.push(makePair('toast action', ink.toast.action, ink.toast.fill, ink.toast.fill));
    pairs.push(makePair('toast danger', ink.toast.danger, ink.toast.fill, ink.toast.fill));
  }

  pairs.push(...printPairs(ink));
  pairs.push(...loudPairs(ink));
  return pairs;
}

export const Contrast = {
  WHITE,
  BLACK,
  TRANSPARENT,
  rgba,
  fromHex,
  withAlpha,
  rgbaEquals,
  parseHex,
  formatHex,
  rgbaToCss,
  composite,
  over,
  relativeLuminance,
  ratio,
  hslToRgb,
  rgbToHsl,
  rgbToHsv,
  pairs: contrastPairs,
  knockoutPairs,
  printPairs,
  loudPairs,
} as const;

// ---------------------------------------------------------------------------
// HomeContrast & HomeLook (HomeLook.swift:8-324)
// ---------------------------------------------------------------------------

export const HOME_LOOK_CONSTANTS = {
  loud: 1.0,
  quiet: 0.8,
  hairline: 0.2,
  floor: 4.6,
  pictureDarken: 0.6,
  pictureVeil: BLACK,
} as const;

function scaleRgb(c: RGBA, k: number): RGBA {
  return rgba(c.r * k, c.g * k, c.b * k, 1);
}

/** Step HSL lightness down by 0.01 until quiet white (0.8 alpha) clears 4.6:1. */
export function deepened(colour: RGBA): RGBA {
  const [h, s, l] = rgbToHsl(colour);
  let lightness = l;
  let out = rgba(colour.r, colour.g, colour.b, 1);
  const quietWhite = rgba(1, 1, 1, HOME_LOOK_CONSTANTS.quiet);
  while (ratio(quietWhite, out) < HOME_LOOK_CONSTANTS.floor && lightness > 0) {
    lightness = Math.max(0, lightness - 0.01);
    out = hslToRgb(h, s, lightness);
  }
  return out;
}

/** Far corner of Home's deep panel fade: same hue, slightly richer, ~half lightness. */
export function deeper(colour: RGBA): RGBA {
  const [h, s, l] = rgbToHsl(colour);
  return hslToRgb(h, Math.min(1, s * 1.08), l * 0.48);
}

/** Weakest veil opacity under which quiet white clears 4.6:1 over `ground`. */
export function veilOpacity(veil: RGBA, ground: RGBA): number {
  const quietWhite = rgba(1, 1, 1, HOME_LOOK_CONSTANTS.quiet);
  for (let step = 0; step < 100; step++) {
    const opacity = step / 100;
    if (ratio(quietWhite, composite(withAlpha(veil, opacity), ground)) >= HOME_LOOK_CONSTANTS.floor) {
      return opacity;
    }
  }
  return 1;
}

/** Per-theme deep colour seed (or picked accent taken deep) matching HomeLook.swift:131-173. */
export function homeGround(ink: MailInk, picked?: RGBA | null): RGBA {
  const light = !ink.isDark;
  if (picked) return deepened(picked);
  if (ink.style.homeSpot) return deepened(ink.accent);

  let tone: RGBA;
  switch (ink.themeID) {
    case 'bento':
      tone = fromHex(light ? 0x3a3150 : 0x2a2338);
      break;
    case 'graphite':
      tone = fromHex(0x2c2c31);
      break;
    case 'amber-glass':
      tone = fromHex(light ? 0x5a3a24 : 0x3e2818);
      break;
    case 'matcha':
      tone = fromHex(light ? 0x234430 : 0x183022);
      break;
    case 'nordic':
      tone = fromHex(light ? 0x213954 : 0x16273b);
      break;
    case 'sakura':
      tone = fromHex(light ? 0x522139 : 0x381628);
      break;
    case 'dusk':
      tone = fromHex(light ? 0x342554 : 0x23193b);
      break;
    case 'parchment':
      tone = fromHex(light ? 0x163b42 : 0x102c33);
      break;
    case 'midnight':
      tone = fromHex(0x142038);
      break;
    case 'synthwave':
      tone = fromHex(0x2d1242);
      break;
    default: {
      const [h, s] = rgbToHsl(ink.accent);
      tone = hslToRgb(h, Math.min(s, 0.55), light ? 0.22 : 0.16);
      break;
    }
  }
  return deepened(tone);
}

/** Every word Home draws and its contrast ratio on bright/dark ends of the panel. */
export function homeLookPairs(ink: MailInk, look: HomeLook): Array<{ name: string; ratio: number }> {
  const out: Array<{ name: string; ratio: number }> = [];
  for (const [where, ground] of [
    ['bright', look.brightest],
    ['dark', look.darkest],
  ] as const) {
    out.push({
      name: `words on the panel, ${where}`,
      ratio: ratio(withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.loud), ground),
    });
    out.push({
      name: `quiet words on the panel, ${where}`,
      ratio: ratio(withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.quiet), ground),
    });
    const card = composite(look.card, ground);
    out.push({ name: `title on a card, ${where}`, ratio: ratio(ink.primary, card) });
    out.push({ name: `meta on a card, ${where}`, ratio: ratio(ink.secondary, card) });
    const pale = composite(ink.selection, card);
    out.push({ name: `pale pill on a card, ${where}`, ratio: ratio(ink.primary, pale) });
    out.push({
      name: `filled pill on a card, ${where}`,
      ratio: ratio(ink.onAccent, composite(ink.accent, card)),
    });
  }
  return out;
}

export function homeLookOnGround(ink: MailInk, picture?: HomePictureExtremes | null): HomeLook {
  const ground = composite(ink.paper, ink.isDark ? BLACK : WHITE);
  const words = ink.primary;
  const card = ink.style.outline === null ? TRANSPARENT : ink.card;
  if (!picture) {
    return {
      ground,
      deep: ground,
      darken: 1,
      veilOpacity: 0,
      brightest: ground,
      darkest: ground,
      card,
      words,
      veil: ground,
    };
  }

  const darken = ink.isDark ? HOME_LOOK_CONSTANTS.pictureDarken : 1;
  const lit = scaleRgb(picture.bright, darken);
  const dim = scaleRgb(picture.dark, darken);
  const quietWords = withAlpha(words, words.a * HOME_LOOK_CONSTANTS.quiet);

  let opacity = 1;
  for (let step = 0; step <= 100; step++) {
    const candidate = step / 100;
    const brightest = composite(withAlpha(ground, candidate), lit);
    const darkest = composite(withAlpha(ground, candidate), dim);
    if (
      ratio(quietWords, brightest) >= HOME_LOOK_CONSTANTS.floor &&
      ratio(quietWords, darkest) >= HOME_LOOK_CONSTANTS.floor
    ) {
      const candidateLook: HomeLook = {
        ground,
        deep: ground,
        darken,
        veilOpacity: candidate,
        brightest,
        darkest,
        card,
        words,
        veil: ground,
      };
      if (homeLookPairs(ink, candidateLook).every((p) => p.ratio >= 4.5)) {
        opacity = candidate;
        break;
      }
    }
  }

  return {
    ground,
    deep: ground,
    darken,
    veilOpacity: opacity,
    brightest: composite(withAlpha(ground, opacity), lit),
    darkest: composite(withAlpha(ground, opacity), dim),
    card,
    words,
    veil: ground,
  };
}

function buildDeepHomeLook(
  ink: MailInk,
  ground: RGBA,
  picture?: HomePictureExtremes | null,
  minVeilOpacity = 0
): HomeLook {
  let brightest = ground;
  let darkest = ground;
  let opacity = 0;

  if (picture) {
    const lit = scaleRgb(picture.bright, HOME_LOOK_CONSTANTS.pictureDarken);
    const dim = scaleRgb(picture.dark, HOME_LOOK_CONSTANTS.pictureDarken);
    opacity = Math.max(minVeilOpacity, veilOpacity(HOME_LOOK_CONSTANTS.pictureVeil, lit));
    brightest = composite(withAlpha(HOME_LOOK_CONSTANTS.pictureVeil, opacity), lit);
    darkest = composite(withAlpha(HOME_LOOK_CONSTANTS.pictureVeil, opacity), dim);
  }

  const card = ink.isDark ? rgba(1, 1, 1, 0.1) : withAlpha(ink.raised, 0.88);
  const deep = ink.style.homeSpot ? ground : deeper(ground);
  if (!picture) darkest = deep;

  return {
    ground,
    deep,
    darken: picture ? HOME_LOOK_CONSTANTS.pictureDarken : 1,
    veilOpacity: opacity,
    brightest,
    darkest,
    card,
    words: WHITE,
    veil: BLACK,
  };
}

/** Compute Home's panel colours & picture veil holding every word to >= 4.5:1 (HomeLook.swift:52-83). */
export function makeHomeLook(
  ink: MailInk,
  picked?: RGBA | null,
  picture?: HomePictureExtremes | null
): HomeLook {
  if (ink.style.homePanel === 'ground') {
    return homeLookOnGround(ink, picture);
  }

  let ground = homeGround(ink, picked);
  let look = buildDeepHomeLook(ink, ground, picture);

  if (picture) {
    // Ensure translucent dark-mode cards over bright wallpapers also clear 4.5:1
    let opacity = look.veilOpacity;
    while (homeLookPairs(ink, look).some((p) => p.ratio < 4.5) && opacity < 1) {
      opacity = Math.min(1, Math.round((opacity + 0.01) * 100) / 100);
      look = buildDeepHomeLook(ink, ground, picture, opacity);
    }
    return look;
  }

  const [h, s, l] = rgbToHsl(ground);
  let lightness = l;

  while (homeLookPairs(ink, look).some((p) => p.ratio < 4.5) && lightness > 0) {
    lightness = Math.max(0, lightness - 0.01);
    ground = hslToRgb(h, s, lightness);
    look = buildDeepHomeLook(ink, ground, picture);
  }

  return look;
}

/**
 * Sample 97th-percentile brightest and 3rd-percentile darkest pixels from raw RGBA pixel bytes
 * (matching HomePicture.extremes 24×24 grid sampler in HomeLook.swift:301-323).
 */
export function sampleImageExtremes(rgbaBytes: Uint8ClampedArray | Uint8Array): HomePictureExtremes {
  const count = Math.floor(rgbaBytes.length / 4);
  if (count <= 0) return { bright: WHITE, dark: BLACK };
  const samples: RGBA[] = new Array(count);
  for (let i = 0; i < count; i++) {
    const off = i * 4;
    samples[i] = rgba(rgbaBytes[off] / 255, rgbaBytes[off + 1] / 255, rgbaBytes[off + 2] / 255, 1);
  }
  samples.sort((a, b) => relativeLuminance(a) - relativeLuminance(b));
  const highIdx = Math.min(count - 1, Math.floor(count * 0.97));
  const lowIdx = Math.floor(count * 0.03);
  return { bright: samples[highIdx], dark: samples[lowIdx] };
}

/**
 * Returns a dark-ground scoped MailInk for ruled cards rendered directly on Home's deep panel
 * or custom picture backdrop so Light themes with `Surface: Crisp ruled` never draw black text
 * over dark navy/forest/photo backgrounds (UX-046).
 */
export function homeRuledInk(ink: MailInk, look: HomeLook): MailInk {
  const groundLum = relativeLuminance(look.brightest);
  const darkPanel = groundLum < 0.25 && relativeLuminance(look.words) > 0.5;
  if (!darkPanel) return ink;
  return {
    ...ink,
    primary: look.words,
    secondary: withAlpha(look.words, Math.max(HOME_LOOK_CONSTANTS.quiet, 0.78)),
    accentText: look.words,
    rule: withAlpha(look.words, 0.24),
    rim: withAlpha(look.words, 0.2),
    hover: withAlpha(look.words, 0.1),
    selection: withAlpha(look.words, 0.18),
    paper: look.ground,
    raised: look.ground,
  };
}

export const HomeContrast = {
  constants: HOME_LOOK_CONSTANTS,
  make: makeHomeLook,
  onGround: homeLookOnGround,
  ground: homeGround,
  deepened,
  deeper,
  veilOpacity,
  pairs: homeLookPairs,
  ruledInk: homeRuledInk,
  sampleImageExtremes,
} as const;
