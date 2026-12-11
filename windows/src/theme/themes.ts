// Master 20-theme registry, 5-step ink resolution pipeline, Look overrides, typography helpers, and CSS projection.
import {
  accentGlyph,
  boxEdge,
  boxEdgeWidth,
  choiceMark,
  composite,
  contrastInkOn,
  doneMark,
  isThemeColoursEmpty,
  parseHex,
  recolouredInk,
  rgba,
  rgbaToCss,
  themeColoursKey,
  tickDone,
  WHITE,
  withAlpha,
  withAccent,
} from './contrast';
import {
  amberGlassTheme,
  bentoTheme,
  classicTheme,
  duskTheme,
  graphiteTheme,
  matchaTheme,
  midnightTheme,
  nordicTheme,
  parchmentTheme,
  sakuraTheme,
} from './themesCore';
import {
  editorialTheme,
  neubrutalTheme,
  noirTheme,
  risoTheme,
  terminalTheme,
} from './themesStyle';
import {
  amberCRTTheme,
  atelierTheme,
  blueprintTheme,
  swissTheme,
  synthwaveTheme,
} from './themesSignature';
import {
  EDGE,
  HEIGHT,
  ICON_SIZE,
  LOOK_CORNERS_RADIUS,
  LOOK_TEXT_SIZE_SCALE,
  OPACITY,
  PRESS,
  SPACE,
  STANDARD_LOOK,
  STROKE,
  SYSTEM_TYPE_FACE,
  THEME_CATEGORY_TITLES,
  TYPE_SCALE,
  WINDOWS_FONT_STACKS,
  type FontDesign,
  type FontWeight,
  type GroundSpec,
  type LookFont,
  type LookPart,
  type LookSettings,
  type MailInk,
  type RoleType,
  type ShadowLayer,
  type Theme,
  type ThemeCategory,
  type ThemeColours,
  type ThemeColoursMap,
  type ThemeStyle,
  type TypeFace,
  type TypeRole,
  type TypeStyle,
} from './types';

// ---------------------------------------------------------------------------
// Master 20-Theme Registry (exact Theme.all order in Theme.swift:60-64)
// ---------------------------------------------------------------------------

export const THEMES: readonly Theme[] = [
  classicTheme,
  bentoTheme,
  graphiteTheme,
  amberGlassTheme,
  noirTheme,
  editorialTheme,
  risoTheme,
  terminalTheme,
  neubrutalTheme,
  matchaTheme,
  nordicTheme,
  sakuraTheme,
  duskTheme,
  parchmentTheme,
  midnightTheme,
  blueprintTheme,
  atelierTheme,
  synthwaveTheme,
  swissTheme,
  amberCRTTheme,
];

const THEME_BY_ID = new Map<string, Theme>(THEMES.map((t) => [t.id, t]));

export function getTheme(id?: string | null): Theme {
  if (!id) return classicTheme;
  return THEME_BY_ID.get(id) ?? classicTheme;
}

export function getThemesByCategory(category: ThemeCategory): readonly Theme[] {
  return THEMES.filter((t) => t.category === category);
}

export function themeCategoryTitle(category: ThemeCategory): string {
  return THEME_CATEGORY_TITLES[category];
}

// ---------------------------------------------------------------------------
// Font Resolution & Role Typography (Theme.swift:112-191, ThemeStyle.swift:158-181)
// ---------------------------------------------------------------------------

const DESIGN_WINDOWS_STACK: Record<FontDesign, string> = {
  default: WINDOWS_FONT_STACKS.system,
  rounded: WINDOWS_FONT_STACKS.rounded,
  serif: WINDOWS_FONT_STACKS.serif,
  monospaced: WINDOWS_FONT_STACKS.mono,
};

export function lookFontToDesign(font: LookFont): FontDesign | null {
  switch (font) {
    case 'theme':
      return null;
    case 'system':
      return 'default';
    case 'rounded':
      return 'rounded';
    case 'serif':
      return 'serif';
    case 'mono':
      return 'monospaced';
  }
}

export function resolveThemeFace(
  theme: Theme,
  isInstalled: (family: string) => boolean = () => false
): TypeFace {
  if (!theme.font) return SYSTEM_TYPE_FACE;
  const matched = theme.font.families.find(isInstalled) ?? null;
  const design: FontDesign = matched === null ? theme.font.fallback : 'default';
  return {
    family: matched,
    design,
    titleTracking: theme.font.style.titleTracking,
    boldWeight: theme.font.style.boldWeight,
    mediumForRegular: theme.font.style.mediumForRegular,
    sizeScale: 1,
    windowsStack: theme.font.style.windowsStack,
  };
}

export function hasThemeFont(
  theme: Theme,
  isInstalled: (family: string) => boolean = () => false
): boolean {
  if (!theme.font) return true;
  return resolveThemeFace(theme, isInstalled).family !== null;
}

export function getRoleType(style: ThemeStyle, role: TypeRole): RoleType {
  switch (role) {
    case 'display':
      return style.display;
    case 'label':
      return style.label;
    case 'body':
      return style.body;
  }
}

export function faceForRole(ink: MailInk, role: TypeRole): TypeFace {
  if (!ink.style.serifRoles.includes(role)) return ink.face;
  return {
    ...ink.face,
    family: null,
    design: 'serif',
    windowsStack:
      role === 'label' && ink.style.smallCapsLabels
        ? WINDOWS_FONT_STACKS.serifSmallCaps
        : WINDOWS_FONT_STACKS.serif,
  };
}

export function resolveFontStack(ink: MailInk, role: TypeRole): string {
  const face = faceForRole(ink, role);
  if (role === 'label' && ink.style.smallCapsLabels && ink.style.serifRoles.includes('label')) {
    return WINDOWS_FONT_STACKS.serifSmallCaps;
  }
  if (face.family) {
    return `"${face.family}", ${face.windowsStack}`;
  }
  if (role === 'display' && face.design === 'default' && face.windowsStack === WINDOWS_FONT_STACKS.system) {
    return WINDOWS_FONT_STACKS.systemDisplay;
  }
  return face.windowsStack || DESIGN_WINDOWS_STACK[face.design];
}

export function resolveFontWeight(
  face: TypeFace,
  roleType: RoleType,
  callSiteWeight: FontWeight
): FontWeight {
  const requested = roleType.weight ?? callSiteWeight;
  if (face.mediumForRegular && requested === 400) return 500;
  if (requested === 700) return face.boldWeight;
  return requested;
}

export interface ResolvedTypography {
  readonly fontFamily: string;
  readonly fontSizePx: number;
  readonly fontWeight: FontWeight;
  readonly letterSpacingPx: number;
  readonly lineSpacingPx: number;
  readonly lineHeightCss: string;
  readonly uppercase: boolean;
  readonly smallCaps: boolean;
}

export function resolveRoleTypography(
  ink: MailInk,
  typeStyle: TypeStyle,
  callSiteWeight: FontWeight = 400,
  explicitRole?: TypeRole
): ResolvedTypography {
  const base = TYPE_SCALE[typeStyle];
  const role: TypeRole = explicitRole ?? base.defaultRole;
  const roleType = getRoleType(ink.style, role);
  const face = faceForRole(ink, role);
  const fontSizePx = base.size * roleType.scale * face.sizeScale;
  const letterSpacingPx =
    roleType.tracking !== null
      ? roleType.tracking * base.size * roleType.scale
      : typeStyle === 'title'
        ? face.titleTracking
        : 0;
  const lineSpacingPx = roleType.lineSpacing ?? base.lineSpacing;

  return {
    fontFamily: resolveFontStack(ink, role),
    fontSizePx,
    fontWeight: resolveFontWeight(face, roleType, callSiteWeight),
    letterSpacingPx,
    lineSpacingPx,
    lineHeightCss: `calc(1em + ${lineSpacingPx}px)`,
    uppercase: roleType.uppercase,
    smallCaps: role === 'label' && ink.style.smallCapsLabels,
  };
}

// ---------------------------------------------------------------------------
// Look Locks & MailInk.wearing(look) (Theme.swift:215-424)
// ---------------------------------------------------------------------------

/** What the window chrome asks for (true = dark, false = light, null = follow OS). */
export function askedWindowDark(theme: Theme, look: Pick<LookSettings, 'appearance'>): boolean | null {
  if (theme.alwaysDark) return true;
  switch (look.appearance) {
    case 'system':
      return null;
    case 'light':
      return false;
    case 'dark':
      return true;
  }
}

export function fixesLookPart(ink: MailInk, part: LookPart): boolean {
  switch (part) {
    case 'appearance':
      return getTheme(ink.themeID).alwaysDark;
    case 'corners':
      return ink.style.squareShapes;
    case 'surface':
      return ink.style.flood !== null || ink.style.loud !== null;
    case 'selection':
      return ink.style.flood !== null || ink.style.loud !== null;
  }
}

function isStandardLookVisual(look: LookSettings): boolean {
  return (
    look.font === 'theme' &&
    look.textSize === 'standard' &&
    look.corners === 'theme' &&
    look.surface === 'theme' &&
    look.selection === 'theme' &&
    look.depth === 'theme' &&
    look.dividers === 'theme'
  );
}

export function wearingLook(ink: MailInk, look: LookSettings): MailInk {
  if (isStandardLookVisual(look)) return ink;

  let face = ink.face;
  let style = ink.style;
  let radius = ink.radius;
  let ground = ink.ground;
  let sheet = ink.sheet;
  let card = ink.card;
  let objectShadows = ink.objectShadows;
  let floatingShadows = ink.floatingShadows;
  let modalShadows = ink.modalShadows;

  const fontDesign = lookFontToDesign(look.font);
  if (fontDesign !== null) {
    face = {
      ...face,
      family: null,
      design: fontDesign,
      windowsStack: DESIGN_WINDOWS_STACK[fontDesign],
    };
    style = { ...style, serifRoles: [] };
  }

  const sizeScale = LOOK_TEXT_SIZE_SCALE[look.textSize];
  if (sizeScale !== face.sizeScale) {
    face = { ...face, sizeScale };
  }

  if (!fixesLookPart(ink, 'corners') && look.corners !== 'theme') {
    radius = LOOK_CORNERS_RADIUS[look.corners];
  }

  if (!fixesLookPart(ink, 'surface')) {
    switch (look.surface) {
      case 'theme':
        break;
      case 'solid':
        sheet = { ...sheet, glass: null };
        if (ground.kind === 'wash') ground = { kind: 'flat', base: ground.base };
        style = { ...style, cards: 'filled' };
        if (card.a < 0.01) card = ink.wash;
        break;
      case 'glass':
        style = { ...style, cards: 'filled' };
        if (card.a < 0.01) card = ink.wash;
        if (!ink.increaseContrast && sheet.glass === null) {
          const base = composite(ground.base, WHITE);
          const accent = composite(ink.accent, base);
          const mix = ink.isDark ? 0.1 : 0.06;
          const lift = ink.isDark ? -0.01 : 0.025;
          const clamp01 = (v: number): number => Math.min(1, Math.max(0, v));
          const tintA = rgba(
            clamp01(base.r + (accent.r - base.r) * mix + lift),
            clamp01(base.g + (accent.g - base.g) * mix + lift),
            clamp01(base.b + (accent.b - base.b) * mix + lift),
            1
          );
          const tintB = rgba(
            clamp01(base.r + (ink.isDark ? 0.015 : 0.02)),
            clamp01(base.g + (ink.isDark ? 0.01 : 0.02)),
            clamp01(base.b + (ink.isDark ? 0.025 : 0.03)),
            1
          );
          if (ground.kind === 'flat') {
            ground = {
              kind: 'wash',
              base: ground.base,
              stops: [
                { color: tintA, center: { x: 0, y: 0 }, size: { width: 0.85, height: 0.7 } },
                { color: tintB, center: { x: 1, y: 1 }, size: { width: 0.8, height: 0.7 } },
              ],
            };
          }
          sheet = {
            ...sheet,
            glass: withAlpha(ink.paper, ink.isDark ? 0.72 : 0.68),
            edge: withAlpha(WHITE, ink.isDark ? 0.14 : 0.84),
            edgeWidth: 0.8,
          };
        }
        break;
      case 'ruled':
        sheet = { ...sheet, glass: null, shadows: [] };
        if (ground.kind === 'wash') ground = { kind: 'flat', base: ground.base };
        style = { ...style, cards: 'ruled' };
        objectShadows = [];
        break;
    }
  }

  if (!fixesLookPart(ink, 'selection')) {
    switch (look.selection) {
      case 'theme':
        break;
      case 'wash':
        style = { ...style, selection: 'wash', knockout: false };
        break;
      case 'bar':
        style = { ...style, selection: 'bar', knockout: false };
        break;
      case 'inverted':
        style = { ...style, selection: 'inverted', knockout: true };
        break;
    }
  }

  const s = ink.shadow;
  const d = ink.isDark;
  switch (look.depth) {
    case 'theme':
      break;
    case 'flat':
      sheet = { ...sheet, shadows: [] };
      objectShadows = [];
      style = { ...style, hardShadow: null };
      floatingShadows = [{ color: withAlpha(s, d ? 0.32 : 0.08), radius: 6, x: 0, y: 2, inset: 0 }];
      modalShadows = [{ color: withAlpha(s, d ? 0.42 : 0.12), radius: 12, x: 0, y: 4, inset: 0 }];
      break;
    case 'soft':
      style = { ...style, hardShadow: null };
      sheet = {
        ...sheet,
        shadows: [{ color: withAlpha(s, d ? 0.3 : 0.07), radius: 14, x: 0, y: 5, inset: 0 }],
      };
      objectShadows = [{ color: withAlpha(s, d ? 0.32 : 0.08), radius: 6, x: 0, y: 2, inset: 0 }];
      floatingShadows = [
        { color: withAlpha(s, d ? 0.48 : 0.14), radius: 18, x: 0, y: 7, inset: 0 },
        { color: withAlpha(s, d ? 0.24 : 0.05), radius: 2, x: 0, y: 1, inset: 0 },
      ];
      modalShadows = [
        { color: withAlpha(s, d ? 0.56 : 0.2), radius: 28, x: 0, y: 14, inset: 0 },
        { color: withAlpha(s, d ? 0.26 : 0.05), radius: 3, x: 0, y: 2, inset: 0 },
      ];
      break;
    case 'elevated':
      style = { ...style, hardShadow: null };
      sheet = {
        ...sheet,
        shadows: [{ color: withAlpha(s, d ? 0.48 : 0.13), radius: 28, x: 0, y: 14, inset: 0 }],
      };
      objectShadows = [{ color: withAlpha(s, d ? 0.52 : 0.16), radius: 12, x: 0, y: 6, inset: 0 }];
      floatingShadows = [
        { color: withAlpha(s, d ? 0.24 : 0.05), radius: 2, x: 0, y: 2, inset: 0 },
        { color: withAlpha(s, d ? 0.58 : 0.18), radius: 20, x: 0, y: 14, inset: 8 },
        { color: withAlpha(s, d ? 0.52 : 0.18), radius: 34, x: 0, y: 28, inset: 22 },
      ];
      modalShadows = [
        { color: withAlpha(s, d ? 0.68 : 0.26), radius: 38, x: 0, y: 20, inset: 0 },
        { color: withAlpha(s, d ? 0.36 : 0.09), radius: 6, x: 0, y: 3, inset: 0 },
      ];
      break;
  }

  switch (look.dividers) {
    case 'theme':
      break;
    case 'shown':
      style = { ...style, rowRules: true };
      break;
    case 'hidden':
      style = { ...style, rowRules: false };
      break;
  }

  return {
    ...ink,
    face,
    style,
    radius,
    ground,
    sheet,
    card,
    objectShadows,
    floatingShadows,
    modalShadows,
  };
}

// ---------------------------------------------------------------------------
// 5-Step Ink Resolution Pipeline (Theme.swift:77-92, Ink.swift:436-448)
// ---------------------------------------------------------------------------

export interface ResolveInkOptions {
  readonly osDark?: boolean;
  readonly osIncreaseContrast?: boolean;
  readonly forceIncreaseContrast?: boolean;
  readonly customAccent?: string | null;
  readonly themeColours?: ThemeColoursMap;
  readonly isFontInstalled?: (family: string) => boolean;
}

export function resolveInk(
  themeId?: string | null,
  look: Partial<LookSettings> = STANDARD_LOOK,
  options: ResolveInkOptions = {}
): MailInk {
  const mergedLook: LookSettings = { ...STANDARD_LOOK, ...look };
  const theme = getTheme(themeId);

  // Step 1: Resolve appearance & contrast inputs
  const requestedDark =
    mergedLook.appearance === 'system'
      ? Boolean(options.osDark)
      : mergedLook.appearance === 'dark';
  const effectiveDark = requestedDark || theme.alwaysDark;
  const effectiveIC = Boolean(
    options.forceIncreaseContrast || mergedLook.increaseContrast || options.osIncreaseContrast
  );

  // Step 2: Build base theme ink
  const face = resolveThemeFace(theme, options.isFontInstalled);
  let ink: MailInk = {
    ...theme.makeInk(effectiveDark, effectiveIC, face),
    themeID: theme.id,
    askedDark: effectiveDark,
  };
  const ownAccent = ink.accent;

  // Step 3: Apply per-theme custom colours (`ThemeColours`)
  const colourMap = options.themeColours ?? mergedLook.themeColours;
  const colours: ThemeColours | undefined = colourMap?.[themeColoursKey(theme.id, effectiveDark)];
  const globalAccentHex = options.customAccent !== undefined ? options.customAccent : mergedLook.customAccent;
  let effectiveAccent = parseHex(globalAccentHex);

  if (colours && !isThemeColoursEmpty(colours)) {
    const before = ink;
    ink = recolouredInk(ink, colours);
    const didRecolour = ink !== before;
    effectiveAccent =
      parseHex(colours.accent) ??
      effectiveAccent ??
      (didRecolour ? rgba(ownAccent.r, ownAccent.g, ownAccent.b, 1) : null);
  }

  // Step 4: Fit picked accent
  if (effectiveAccent !== null) {
    ink = withAccent(ink, effectiveAccent);
  }

  // Step 5: Apply Settings Look overrides
  return wearingLook(ink, mergedLook);
}

// ---------------------------------------------------------------------------
// CSS Projection: Shadows, Ground/Wash, Custom Properties & Data Attributes
// ---------------------------------------------------------------------------

/** Convert SwiftUI ShadowLayer to Chromium/WebView2 CSS box-shadow string. */
export function shadowLayerToCss(layer: ShadowLayer): string {
  const blurPx = layer.radius === 0 ? 0 : Math.round(layer.radius * 2 * 100) / 100;
  // Neubrutal uses inset = 0.01 purely as a SwiftUI outline workaround; treat < 0.5 as spread 0.
  const spreadPx = layer.inset >= 0.5 ? -layer.inset : 0;
  return `${layer.x}px ${layer.y}px ${blurPx}px ${spreadPx}px ${rgbaToCss(layer.color)}`;
}

export function shadowsToCss(layers: readonly ShadowLayer[]): string {
  if (layers.length === 0) return 'none';
  return layers.map(shadowLayerToCss).join(', ');
}

/**
 * Convert GroundSpec to CSS background-color + multi-layer radial-gradient background-image.
 * Stops are reversed so CSS top-to-bottom painting matches CGContext bottom-to-top WashCache.render
 * with exact [0%, 70%] fade locations (Theme.swift:657).
 */
export function groundToCss(ground: GroundSpec): { backgroundColor: string; backgroundImage: string } {
  const backgroundColor = rgbaToCss(ground.base);
  if (ground.kind === 'flat' || ground.stops.length === 0) {
    return { backgroundColor, backgroundImage: 'none' };
  }
  const layers = [...ground.stops].reverse().map((stop) => {
    const rx = Math.round(stop.size.width * 1000) / 10;
    const ry = Math.round(stop.size.height * 1000) / 10;
    const cx = Math.round(stop.center.x * 1000) / 10;
    const cy = Math.round(stop.center.y * 1000) / 10;
    const start = rgbaToCss(stop.color);
    const end = rgbaToCss(withAlpha(stop.color, 0));
    return `radial-gradient(${rx}% ${ry}% at ${cx}% ${cy}%, ${start} 0%, ${end} 70%)`;
  });
  return { backgroundColor, backgroundImage: layers.join(', ') };
}

/** Deterministic 8×8 45°-grid Halftone SVG data URI matching ThemeStyle.swift:484-497. */
export const HALFTONE_TILE_SVG_URI =
  'url("data:image/svg+xml,' +
  encodeURIComponent(
    '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8" viewBox="0 0 8 8">' +
      '<rect width="8" height="8" fill="#ffffff"/>' +
      '<circle cx="4" cy="4" r="1.7" fill="#000000"/>' +
      '<circle cx="0" cy="0" r="1.7" fill="#000000"/>' +
      '<circle cx="8" cy="0" r="1.7" fill="#000000"/>' +
      '<circle cx="0" cy="8" r="1.7" fill="#000000"/>' +
      '<circle cx="8" cy="8" r="1.7" fill="#000000"/>' +
      '</svg>'
  ) +
  '")';

let cachedFilmGrainUri: string | null = null;

/**
 * Deterministic 128×128 FilmGrain tile matching the exact LCG PRNG in ThemeStyle.swift:366-387.
 * Uses Canvas PNG in browser/WebView2 and falls back to SVG turbulence data URI in headless/jsdom.
 */
export function getFilmGrainTileUri(): string {
  if (cachedFilmGrainUri !== null) return cachedFilmGrainUri;
  const side = 128;
  const tileStrength = 0.12;
  const isJsdom = typeof navigator !== 'undefined' && /jsdom/i.test(navigator.userAgent);
  if (typeof document !== 'undefined' && !isJsdom) {
    try {
      const canvas = document.createElement('canvas');
      canvas.width = side;
      canvas.height = side;
      const ctx = canvas.getContext('2d');
      if (ctx) {
        const img = ctx.createImageData(side, side);
        const data = img.data;
        let seed = 0x9e3779b97f4a7c15n;
        const mult = 6364136223846793005n;
        const inc = 1442695040888963407n;
        const mask = 0xffffffffffffffffn;
        const next = (): number => {
          seed = (seed * mult + inc) & mask;
          return Number(seed >> 11n) / 9007199254740992;
        };
        for (let i = 0; i < side * side; i++) {
          if (next() < 0.5) {
            const light = next() > 0.5;
            const alpha = next() * tileStrength;
            const v = light ? 255 : 0;
            const off = i * 4;
            data[off] = v;
            data[off + 1] = v;
            data[off + 2] = v;
            data[off + 3] = Math.round(255 * alpha);
          }
        }
        ctx.putImageData(img, 0, 0);
        const uri = canvas.toDataURL('image/png');
        if (uri && uri.startsWith('data:image/png')) {
          cachedFilmGrainUri = `url("${uri}")`;
          return cachedFilmGrainUri;
        }
      }
    } catch {
      // Fall through to SVG fallback
    }
  }

  cachedFilmGrainUri =
    'url("data:image/svg+xml,' +
    encodeURIComponent(
      '<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128">' +
        '<filter id="g"><feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="2" stitchTiles="stitch"/></filter>' +
        '<rect width="128" height="128" filter="url(#g)" opacity="0.12"/>' +
        '</svg>'
    ) +
    '")';
  return cachedFilmGrainUri;
}

/** Project every MailInk token to CSS custom properties (--ink-*, --radius-*, --shadow-*, --font-*, --space-*). */
export function inkToCssVars(ink: MailInk): Record<string, string> {
  const groundCss = groundToCss(ink.ground);
  const displayTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  const vars: Record<string, string> = {
    // Core semantic colours
    '--ink-primary': rgbaToCss(ink.primary),
    '--ink-secondary': rgbaToCss(ink.secondary),
    '--ink-accent': rgbaToCss(ink.accent),
    '--ink-accent-text': rgbaToCss(ink.accentText),
    '--ink-on-accent': rgbaToCss(ink.onAccent),
    '--ink-amber': rgbaToCss(ink.amber),
    '--ink-red': rgbaToCss(ink.red),
    '--ink-green': rgbaToCss(ink.green),
    '--ink-surface': rgbaToCss(ink.surface),
    '--ink-sidebar': rgbaToCss(ink.sidebar),
    '--ink-paper': rgbaToCss(ink.paper),
    '--ink-raised': rgbaToCss(ink.raised),
    '--ink-card': rgbaToCss(ink.card),
    '--ink-wash': rgbaToCss(ink.wash),
    '--ink-hover': rgbaToCss(ink.hover),
    '--ink-selection': rgbaToCss(ink.selection),
    '--ink-button-fill': rgbaToCss(ink.buttonFill),
    '--ink-rim': rgbaToCss(ink.rim),
    '--ink-rule': rgbaToCss(ink.rule),
    '--ink-shadow': rgbaToCss(ink.shadow),
    '--ink-veil': rgbaToCss(ink.veil),

    // Derived semantic style inks
    '--ink-accent-glyph': rgbaToCss(accentGlyph(ink)),
    '--ink-done-mark': rgbaToCss(doneMark(ink)),
    '--ink-done-check': rgbaToCss(contrastInkOn(doneMark(ink), ink.paper)),
    '--ink-choice-mark': rgbaToCss(choiceMark(ink)),
    '--ink-tick-done': rgbaToCss(tickDone(ink)),
    '--ink-tick-check': rgbaToCss(contrastInkOn(tickDone(ink), ink.paper)),
    '--ink-box-edge': rgbaToCss(boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim)),
    '--ink-box-edge-width': `${boxEdgeWidth(ink, STROKE.edge(ink))}px`,
    '--ink-focus-ring': rgbaToCss(ink.style.focus === 'outline' ? ink.primary : ink.accent),
    '--ink-focus-width': `${ink.style.focus === 'outline' ? STROKE.outline : STROKE.ring}px`,
    '--ink-accent-soft': rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.22 : 0.12)),
    '--ink-green-soft': rgbaToCss(withAlpha(ink.green, ink.isDark ? 0.22 : 0.12)),
    '--ink-amber-soft': rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.22 : 0.12)),
    '--ink-red-soft': rgbaToCss(withAlpha(ink.red, ink.isDark ? 0.22 : 0.12)),

    // 8-colour account/project dots
    '--ink-dot-0': rgbaToCss(ink.dots[0] ?? ink.accent),
    '--ink-dot-1': rgbaToCss(ink.dots[1] ?? ink.accent),
    '--ink-dot-2': rgbaToCss(ink.dots[2] ?? ink.accent),
    '--ink-dot-3': rgbaToCss(ink.dots[3] ?? ink.accent),
    '--ink-dot-4': rgbaToCss(ink.dots[4] ?? ink.accent),
    '--ink-dot-5': rgbaToCss(ink.dots[5] ?? ink.accent),
    '--ink-dot-6': rgbaToCss(ink.dots[6] ?? ink.accent),
    '--ink-dot-7': rgbaToCss(ink.dots[7] ?? ink.accent),

    // Hairline & strokes
    '--ink-hairline-raw': `${ink.hairline}px`,
    '--ink-hairline':
      ink.hairline <= 0.5
        ? 'max(0.5px, calc(1px / var(--dpr, 1)))'
        : `${ink.hairline}px`,
    '--stroke-outline': `${STROKE.outline}px`,
    '--stroke-focus': `${STROKE.focus}px`,
    '--stroke-ring': `${STROKE.ring}px`,
    '--stroke-edge': `${STROKE.edge(ink)}px`,

    // Window ground & sheet surface
    '--ink-ground-bg': groundCss.backgroundColor,
    '--ink-ground-image': groundCss.backgroundImage,
    '--sheet-bg': ink.sheet.glass ? rgbaToCss(ink.sheet.glass) : rgbaToCss(ink.paper),
    '--sheet-glass': ink.sheet.glass ? rgbaToCss(ink.sheet.glass) : 'none',
    '--sheet-edge': rgbaToCss(ink.sheet.edge),
    '--sheet-edge-width': `${ink.sheet.edgeWidth}px`,
    '--sheet-shadow': shadowsToCss(ink.sheet.shadows),

    // Radii
    '--radius-compact': `${ink.radius.compact}px`,
    '--radius-control': `${ink.radius.control}px`,
    '--radius-card': `${ink.radius.card}px`,
    '--radius-box': `${ink.radius.box}px`,
    '--radius-sheet': `${ink.radius.sheet}px`,
    '--radius-modal': `${ink.radius.modal}px`,
    '--radius-tile':
      ink.style.squareShapes || ink.radius.card === 0
        ? '0px'
        : `${Math.max(Math.round(ink.radius.card * 0.85), 6)}px`,
    '--radius-tile-inner':
      ink.style.squareShapes || ink.radius.control === 0
        ? '0px'
        : `${Math.max(Math.round(ink.radius.control * 0.8), 4)}px`,
    '--radius-pill': ink.style.squareShapes ? '0px' : '9999px',

    // Shadows
    '--shadow-object': shadowsToCss(ink.objectShadows),
    '--shadow-floating': shadowsToCss(ink.floatingShadows),
    '--shadow-modal': shadowsToCss(ink.modalShadows),
    '--shadow-hard': ink.style.hardShadow
      ? `${ink.style.hardShadow.offset}px ${ink.style.hardShadow.offset}px 0px 0px ${rgbaToCss(ink.style.hardShadow.colour)}`
      : 'none',

    // Style outlines & print overlays
    '--style-outline-width': ink.style.outline ? `${ink.style.outline.width}px` : '0px',
    '--style-outline-color': ink.style.outline ? rgbaToCss(ink.style.outline.colour) : 'transparent',
    '--style-head-rule': `${ink.style.headRule}px`,
    '--style-grain-opacity': `${ink.style.grain > 0 ? Math.min(1, ink.style.grain / 0.12) : 0}`,
    '--style-halftone-opacity': `${ink.style.halftone > 0 ? Math.min(1, ink.style.halftone) : 0}`,
    '--style-halftone-tile': HALFTONE_TILE_SVG_URI,
    '--style-picture-filter': ink.style.greyscale
      ? 'grayscale(1) contrast(1.35)'
      : ink.style.duotone
        ? 'url(#woozy-duotone-filter)'
        : 'none',

    // Typography
    '--font-family': bodyTypo.fontFamily,
    '--font-display': displayTypo.fontFamily,
    '--font-label': labelTypo.fontFamily,
    '--font-mono': WINDOWS_FONT_STACKS.mono,
    '--font-size-scale': `${ink.face.sizeScale}`,
    '--font-title-size': `${displayTypo.fontSizePx}px`,
    '--font-title-weight': `${displayTypo.fontWeight}`,
    '--font-title-tracking': `${displayTypo.letterSpacingPx}px`,
    '--font-title-leading': displayTypo.lineHeightCss,
    '--font-label-size': `${labelTypo.fontSizePx}px`,
    '--font-label-weight': `${labelTypo.fontWeight}`,
    '--font-label-tracking': `${labelTypo.letterSpacingPx}px`,
    '--font-label-leading': labelTypo.lineHeightCss,
    '--font-body-size': `${bodyTypo.fontSizePx}px`,
    '--font-body-weight': `${bodyTypo.fontWeight}`,
    '--font-body-tracking': `${bodyTypo.letterSpacingPx}px`,
    '--font-body-leading': bodyTypo.lineHeightCss,
    '--font-note-size': `${noteTypo.fontSizePx}px`,
    '--font-note-leading': noteTypo.lineHeightCss,
    '--font-small-size': `${smallTypo.fontSizePx}px`,
    '--font-small-leading': smallTypo.lineHeightCss,
    '--font-tiny-size': `${tinyTypo.fontSizePx}px`,
    '--font-tiny-leading': tinyTypo.lineHeightCss,
    '--font-bold-weight': `${ink.face.boldWeight}`,
    '--font-regular-weight': `${ink.face.mediumForRegular ? 500 : 400}`,

    // Toast palette
    '--toast-fill': ink.toast ? rgbaToCss(ink.toast.fill) : rgbaToCss(ink.raised),
    '--toast-text': ink.toast ? rgbaToCss(ink.toast.text) : rgbaToCss(ink.primary),
    '--toast-action': ink.toast ? rgbaToCss(ink.toast.action) : rgbaToCss(ink.accentText),
    '--toast-danger': ink.toast ? rgbaToCss(ink.toast.danger) : rgbaToCss(ink.red),
    '--toast-done': ink.toast ? rgbaToCss(ink.toast.done) : rgbaToCss(ink.green),
    '--toast-edge': ink.toast ? rgbaToCss(ink.toast.edge) : rgbaToCss(ink.isDark ? ink.rule : ink.rim),

    // Spacing, edges, heights, icons, opacity, press
    '--space-hair': `${SPACE.hair}px`,
    '--space-xs': `${SPACE.xs}px`,
    '--space-s': `${SPACE.s}px`,
    '--space-m': `${SPACE.m}px`,
    '--space-l': `${SPACE.l}px`,
    '--space-xl': `${SPACE.xl}px`,
    '--space-xxl': `${SPACE.xxl}px`,
    '--edge-box': `${EDGE.box}px`,
    '--edge-text': `${EDGE.text}px`,
    '--edge-gutter': `${EDGE.gutter}px`,
    '--edge-gutter-compact': `${EDGE.gutterCompact}px`,
    '--edge-hang': `${EDGE.hang}px`,
    '--edge-word': `${EDGE.word}px`,
    '--height-compact': `${HEIGHT.compact}px`,
    '--height-regular': `${HEIGHT.regular}px`,
    '--icon-inline': `${ICON_SIZE.inline}px`,
    '--icon-control': `${ICON_SIZE.control}px`,
    '--opacity-disabled': `${OPACITY.disabled}`,
    '--press-scale': `${PRESS.scale}`,
  };

  return vars;
}

/** Project style hooks to DOM data-* attributes for CSS selector hooks. */
export function inkToDataAttrs(ink: MailInk): Record<string, string> {
  return {
    'data-theme': ink.themeID,
    'data-dark': ink.isDark ? 'true' : 'false',
    'data-ic': ink.increaseContrast ? 'true' : 'false',
    'data-glass': ink.sheet.glass !== null ? 'true' : 'false',
    'data-style-controls': ink.style.controls,
    'data-style-primary': ink.style.primary,
    'data-style-cards': ink.style.cards,
    'data-style-selection': ink.style.selection,
    'data-style-focus': ink.style.focus,
    'data-style-links': ink.style.links,
    'data-style-dots': ink.style.dots,
    'data-style-home-panel': ink.style.homePanel,
    'data-style-row-rules': ink.style.rowRules ? 'true' : 'false',
    'data-style-greyscale': ink.style.greyscale ? 'true' : 'false',
    'data-style-duotone': ink.style.duotone ? 'true' : 'false',
    'data-style-knockout': ink.style.knockout ? 'true' : 'false',
    'data-style-square': ink.style.squareShapes ? 'true' : 'false',
    'data-style-outline': ink.style.outline !== null ? 'true' : 'false',
    'data-style-hard-shadow': ink.style.hardShadow !== null ? 'true' : 'false',
    'data-style-flood': ink.style.flood !== null ? 'true' : 'false',
    'data-style-loud': ink.style.loud !== null ? 'true' : 'false',
    'data-style-flat-tools': ink.style.flatTools ? 'true' : 'false',
    'data-style-column-rules': ink.style.columnRules ? 'true' : 'false',
    'data-style-printed-marks': ink.style.printedMarks ? 'true' : 'false',
    'data-style-small-caps': ink.style.smallCapsLabels ? 'true' : 'false',
    'data-style-display-upper': ink.style.display.uppercase ? 'true' : 'false',
    'data-style-label-upper': ink.style.label.uppercase ? 'true' : 'false',
    'data-style-edge-on-top': ink.sheet.edgeOnTop || ink.style.outline !== null ? 'true' : 'false',
    'data-style-crt': ink.themeID === 'terminal' || ink.themeID === 'amber-crt' ? 'true' : 'false',
  };
}

export {
  classicTheme,
  bentoTheme,
  graphiteTheme,
  amberGlassTheme,
  noirTheme,
  editorialTheme,
  risoTheme,
  terminalTheme,
  neubrutalTheme,
  matchaTheme,
  nordicTheme,
  sakuraTheme,
  duskTheme,
  parchmentTheme,
  midnightTheme,
  blueprintTheme,
  atelierTheme,
  synthwaveTheme,
  swissTheme,
  amberCRTTheme,
};
