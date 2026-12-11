// The 5 signature style themes: Blueprint, Atelier, Synthwave, Swiss, and Amber CRT.
import { BLACK, fromHex, TRANSPARENT, WHITE, withAlpha } from './contrast';
import {
  CLASSIC_STYLE,
  DEFAULT_ROLE_TYPE,
  WINDOWS_FONT_STACKS,
  type GroundSpec,
  type RGBA,
  type ShadowLayer,
  type Theme,
  type WashStop,
} from './types';

function shadow(color: RGBA, radius: number, y: number, x = 0, inset = 0): ShadowLayer {
  return { color, radius, x, y, inset };
}

function zeroRadii() {
  return { compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0 } as const;
}

function cornerWash(
  base: RGBA,
  stops: readonly [hex: number, cx: number, cy: number, w: number, h: number][]
): GroundSpec {
  const mapped: WashStop[] = stops.map(([hex, x, y, width, height]) => ({
    color: fromHex(hex),
    center: { x, y },
    size: { width, height },
  }));
  return { kind: 'wash', base, stops: mapped };
}

// ---------------------------------------------------------------------------
// 16. Blueprint (BlueprintTheme.swift)
// ---------------------------------------------------------------------------

export const blueprintTheme: Theme = {
  id: 'blueprint',
  name: 'Blueprint',
  summary: 'Architectural drafting sheet: Prussian cobalt, cyan hairlines and technical type.',
  font: {
    families: ['SF Mono', 'Menlo'],
    fallback: 'monospaced',
    howToGet:
      'Blueprint uses SF Mono / Menlo; on Windows it renders crisply in Cascadia Mono or Consolas.',
    style: {
      titleTracking: 0.2,
      boldWeight: 600,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.mono,
    },
  },
  alwaysDark: false,
  category: 'retro',
  makeInk(dark, ic, face) {
    const draftingInk = dark ? (ic ? WHITE : fromHex(0xe8f4ff)) : fromHex(ic ? 0x061d3d : 0x0b2b57);
    const cyan = dark ? fromHex(0x5ce1ff) : fromHex(ic ? 0x084699 : 0x0e57b8);
    const paper = dark ? fromHex(0x0d2442) : fromHex(0xf2f7fc);
    const ground = dark ? fromHex(0x081a32) : fromHex(0xe4eef8);
    const dots = (
      dark
        ? [0x5ce1ff, 0xc29eff, 0x64e6c8, 0x8fa8ff, 0x9cb8d4, 0xe0a0ce, 0xff8ab4, 0x70d4f5]
        : [0x0e57b8, 0x6b42b8, 0x0b7a72, 0x364eb8, 0x526b87, 0x8f5484, 0xb83268, 0x0f78a8]
    ).map((h) => fromHex(h));

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'blueprint',
      askedDark: dark,
      primary: draftingInk,
      secondary: dark ? fromHex(ic ? 0xcce6ff : 0x9bc4eb) : fromHex(ic ? 0x1d406e : 0x345987),
      accent: cyan,
      accentText: dark ? fromHex(ic ? 0x96eeff : 0x6ce4ff) : fromHex(ic ? 0x063e8a : 0x0b4ea6),
      onAccent: dark ? fromHex(0x06192e) : WHITE,
      amber: dark ? fromHex(0xffd070) : fromHex(ic ? 0x6e3f00 : 0x7c4800),
      red: dark ? fromHex(0xff948e) : fromHex(ic ? 0x981a18 : 0xaa2220),
      green: dark ? fromHex(0x7ee6b0) : fromHex(ic ? 0x125b38 : 0x196e45),
      surface: paper,
      sidebar: ground,
      paper,
      raised: dark ? fromHex(0x133057) : fromHex(0xfafdfe),
      card: withAlpha(cyan, dark ? (ic ? 0.12 : 0.07) : ic ? 0.1 : 0.055),
      wash: withAlpha(cyan, ic ? 0.16 : 0.08),
      hover: withAlpha(cyan, 0.07),
      selection: withAlpha(cyan, ic ? 0.24 : 0.14),
      buttonFill: withAlpha(cyan, ic ? 0.22 : 0.11),
      rim: withAlpha(cyan, ic ? 0.78 : dark ? 0.34 : 0.28),
      rule: withAlpha(cyan, ic ? 0.72 : dark ? 0.28 : 0.22),
      shadow: BLACK,
      veil: dark ? withAlpha(BLACK, ic ? 0.68 : 0.52) : fromHex(0x081a32, ic ? 0.32 : 0.18),
      dots,
      hairline: ic ? 1 : 0.75,
      ground: { kind: 'flat', base: ground },
      radius: zeroRadii(),
      sheet: {
        edge: withAlpha(cyan, ic ? 0.78 : dark ? 0.36 : 0.28),
        edgeWidth: 1,
        shadows: [],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [shadow(withAlpha(BLACK, dark ? 0.5 : 0.16), 14, 6)],
      modalShadows: [shadow(withAlpha(BLACK, dark ? 0.6 : 0.22), 24, 12)],
      face,
      toast: {
        fill: dark ? fromHex(0xe8f4ff) : fromHex(0x0b2b57),
        text: dark ? fromHex(0x081a32) : fromHex(0xf2f7fc),
        action: dark ? fromHex(0x0a4b9e) : fromHex(0x6ce4ff),
        danger: dark ? fromHex(0x9e1918) : fromHex(0xffa098),
        done: dark ? fromHex(0x125e3a) : fromHex(0x7ee6b0),
        edge: withAlpha(cyan, 0.45),
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 600, scale: 0.96, uppercase: true, tracking: 0.05, lineSpacing: 0 },
        label: { weight: 500, scale: 0.88, uppercase: true, tracking: 0.06, lineSpacing: null },
        body: { weight: null, scale: 0.92, uppercase: false, tracking: null, lineSpacing: null },
        controls: 'lined',
        primary: 'filled',
        cards: 'ruled',
        rowRules: true,
        selection: 'bar',
        focus: 'outline',
        iconWeight: 400,
        links: 'accent',
        greyscale: false,
        grain: ic ? 0 : 0.04,
        dots: 'hues',
        homePanel: 'ground',
        headRule: ic ? 2 : 1,
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 17. Atelier (AtelierTheme.swift)
// ---------------------------------------------------------------------------

export const atelierTheme: Theme = {
  id: 'atelier',
  name: 'Atelier',
  summary: 'Gallery stationery: warm ivory, serif display, small-caps and antique gold.',
  font: {
    families: ['Baskerville', 'Georgia'],
    fallback: 'serif',
    howToGet:
      'Atelier uses Baskerville / Georgia; on Windows it renders with Georgia and Cambria small-caps.',
    style: {
      titleTracking: 0.1,
      boldWeight: 600,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.atelier,
    },
  },
  alwaysDark: false,
  category: 'editorial',
  makeInk(dark, ic, face) {
    const text = dark ? (ic ? WHITE : fromHex(0xf3ece0)) : fromHex(ic ? 0x120e0a : 0x211b15);
    const paper = dark ? fromHex(0x141215) : fromHex(0xfbf8f3);
    const ground = dark ? fromHex(0x0d0c0f) : fromHex(0xf3ede3);
    const goldFill = dark ? fromHex(ic ? 0xe0b466 : 0xd4a455) : fromHex(ic ? 0x704910 : 0x825617);
    const goldText = dark ? fromHex(ic ? 0xf2ce88 : 0xe5ba6e) : fromHex(ic ? 0x633f0c : 0x734b12);
    const shade = dark ? BLACK : fromHex(0x2e2215);
    const dots = (
      dark
        ? [0x7baee8, 0xba96db, 0x6ac8b6, 0x909ae6, 0xb5aca0, 0xcfa0b8, 0xe3889e, 0x72c0d8]
        : [0x2a5e9e, 0x724ca6, 0x1e786c, 0x4654a6, 0x766d62, 0x915e7c, 0xad3e5e, 0x247494]
    ).map((h) => fromHex(h));

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'atelier',
      askedDark: dark,
      primary: text,
      secondary: dark ? fromHex(ic ? 0xddd4c4 : 0xbdb3a2) : fromHex(ic ? 0x3d3329 : 0x594d40),
      accent: goldFill,
      accentText: goldText,
      onAccent: dark ? fromHex(0x14100a) : WHITE,
      amber: dark ? fromHex(0xf5c472) : fromHex(ic ? 0x6b3e00 : 0x7a4800),
      red: dark ? fromHex(0xf7968e) : fromHex(ic ? 0x941e1c : 0xa62826),
      green: dark ? fromHex(0x8cd6a4) : fromHex(ic ? 0x1e5c38 : 0x276e44),
      surface: paper,
      sidebar: ground,
      paper,
      raised: dark ? fromHex(0x1d1a1f) : fromHex(0xfffdf9),
      card: TRANSPARENT,
      wash: withAlpha(text, ic ? 0.12 : 0.05),
      hover: withAlpha(text, 0.045),
      selection: withAlpha(text, ic ? 0.18 : 0.09),
      buttonFill: withAlpha(text, ic ? 0.18 : 0.08),
      rim: withAlpha(text, ic ? 0.62 : 0.18),
      rule: withAlpha(text, ic ? 0.54 : 0.16),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.66 : 0.5) : fromHex(0x1e160d, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground: { kind: 'flat', base: ground },
      radius: { compact: 2, control: 3, card: 3, box: 4, sheet: 4, modal: 8 },
      sheet: {
        edge: withAlpha(text, ic ? 0.54 : 0.16),
        edgeWidth: ic ? 1 : 0.5,
        shadows: [],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [shadow(withAlpha(shade, dark ? 0.45 : 0.12), 16, 6)],
      modalShadows: [shadow(withAlpha(shade, dark ? 0.55 : 0.18), 28, 14)],
      face,
      toast: {
        fill: dark ? fromHex(0x27232a) : fromHex(0x211b15),
        text: fromHex(0xf7f1e7),
        action: fromHex(0xe8be72),
        danger: fromHex(0xffa098),
        done: fromHex(0x8ed9a6),
        edge: withAlpha(goldFill, 0.35),
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 400, scale: 1.18, uppercase: false, tracking: 0.01, lineSpacing: 1 },
        label: { weight: 500, scale: 1, uppercase: false, tracking: 0.04, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        controls: 'lined',
        primary: 'dot',
        cards: 'ruled',
        rowRules: true,
        selection: 'bar',
        focus: 'outline',
        iconWeight: 300,
        links: 'underlinedInk',
        greyscale: false,
        grain: ic ? 0 : 0.05,
        dots: 'hues',
        homePanel: 'ground',
        serifRoles: ['display', 'label'],
        smallCapsLabels: true,
        headRule: ic ? 2 : 1,
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 18. Synthwave (SynthwaveTheme.swift) — alwaysDark
// ---------------------------------------------------------------------------

export const synthwaveTheme: Theme = {
  id: 'synthwave',
  name: 'Synthwave',
  summary: 'Ultraviolet glass over a neon magenta and cyan horizon, bold retro-futurism.',
  font: {
    families: ['Avenir Next'],
    fallback: 'rounded',
    howToGet:
      'Synthwave uses Avenir Next; when unavailable on Windows, it falls back to Century Gothic / Segoe UI Variable.',
    style: {
      titleTracking: -0.2,
      boldWeight: 700,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.geometric,
    },
  },
  alwaysDark: true,
  category: 'glass',
  makeInk(_dark, ic, face) {
    const neonPink = fromHex(0xff4fd8);
    const neonCyan = fromHex(0x52f0ff);
    const mist = fromHex(0xf5e6ff);
    const edgeIC = fromHex(0xc29ce6);
    const sidebar = fromHex(0x0b0718);
    const dots = [0x52f0ff, 0xc88cff, 0x54f2c8, 0x889eff, 0xb8a6d4, 0xff8ce0, 0xff66b2, 0x66d6ff].map((h) =>
      fromHex(h)
    );

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(sidebar, [
          [0x3d1048, 0, 0, 0.85, 0.7],
          [0x112b4a, 1, 0, 0.75, 0.65],
          [0x451238, 1, 1, 0.75, 0.65],
          [0x1e164a, 0, 1, 0.75, 0.7],
        ]);

    return {
      isDark: true,
      increaseContrast: ic,
      themeID: 'synthwave',
      askedDark: true,
      primary: ic ? WHITE : fromHex(0xf7eeff),
      secondary: fromHex(ic ? 0xe2d0f5 : 0xc5aedd),
      accent: fromHex(ic ? 0xb81896 : 0xcc22a8),
      accentText: ic ? fromHex(0x8cf6ff) : neonCyan,
      onAccent: WHITE,
      amber: fromHex(0xffd266),
      red: fromHex(0xff8599),
      green: fromHex(0x66f0b4),
      surface: fromHex(0x130d24),
      sidebar,
      paper: fromHex(0x150f29),
      raised: fromHex(0x1e1538),
      card: withAlpha(mist, ic ? 0.11 : 0.07),
      wash: withAlpha(mist, ic ? 0.16 : 0.08),
      hover: withAlpha(mist, 0.065),
      selection: withAlpha(neonPink, ic ? 0.26 : 0.16),
      buttonFill: withAlpha(mist, ic ? 0.22 : 0.12),
      rim: ic ? edgeIC : withAlpha(neonPink, 0.28),
      rule: ic ? edgeIC : withAlpha(neonPink, 0.22),
      shadow: BLACK,
      veil: withAlpha(BLACK, ic ? 0.72 : 0.56),
      dots,
      hairline: ic ? 1 : 0.75,
      ground,
      radius: { compact: 8, control: 11, card: 14, box: 16, sheet: 20, modal: 24 },
      sheet: {
        edge: ic ? edgeIC : withAlpha(neonPink, 0.32),
        edgeWidth: 1,
        shadows: ic ? [] : [shadow(fromHex(0xff2cc8, 0.18), 22, 8)],
        glass: ic ? null : fromHex(0x1a1136, 0.72),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(BLACK, 0.55), 10, 4)],
      floatingShadows: [
        shadow(withAlpha(BLACK, 0.68), 22, 10),
        shadow(fromHex(0xff2cc8, 0.18), 8, 2),
      ],
      modalShadows: [
        shadow(withAlpha(BLACK, 0.75), 34, 16),
        shadow(fromHex(0x52f0ff, 0.14), 10, 2),
      ],
      face,
      toast: {
        fill: fromHex(0x231742),
        text: fromHex(0xf8f0ff),
        action: neonCyan,
        danger: fromHex(0xff8c9e),
        done: fromHex(0x66f0b4),
        edge: withAlpha(neonPink, 0.42),
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 700, scale: 1.05, uppercase: false, tracking: -0.01, lineSpacing: null },
        label: { weight: 600, scale: 1, uppercase: false, tracking: 0.03, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        controls: 'filled',
        primary: 'filled',
        cards: 'filled',
        rowRules: false,
        selection: 'bar',
        focus: 'ring',
        iconWeight: 500,
        links: 'accent',
        greyscale: false,
        grain: ic ? 0 : 0.04,
        dots: 'hues',
        homePanel: 'deepColour',
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 19. Swiss (SwissTheme.swift)
// ---------------------------------------------------------------------------

export const swissTheme: Theme = {
  id: 'swiss',
  name: 'Swiss',
  summary: 'Bauhaus modernism: crisp outlines, tight hard shadows, Helvetica and signal red.',
  font: {
    families: ['Helvetica Neue'],
    fallback: 'default',
    howToGet:
      'Swiss uses Helvetica Neue; when unavailable on Windows, it falls back to Segoe UI Variable / Arial.',
    style: {
      titleTracking: -0.4,
      boldWeight: 700,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.neoGrotesque,
    },
  },
  alwaysDark: false,
  category: 'editorial',
  makeInk(dark, ic, face) {
    const stroke = dark ? fromHex(0xf2f1ec) : fromHex(0x111111);
    const paper = dark ? fromHex(0x141414) : fromHex(0xfaf9f5);
    const ground = dark ? fromHex(0x0b0b0b) : fromHex(0xeeede7);
    const signalRed = dark ? fromHex(ic ? 0xd92b1e : 0xe03224) : fromHex(ic ? 0xb81e12 : 0xcc2416);
    const redWords = dark ? fromHex(ic ? 0xff8c80 : 0xff786b) : fromHex(ic ? 0xa6190e : 0xba2014);
    const edgeColor = dark ? withAlpha(stroke, ic ? 0.9 : 0.55) : stroke;
    const hardShade = dark ? BLACK : fromHex(0x111111);
    const dots = (
      dark
        ? [0x6eb0ff, 0xbd94f5, 0x5cd6c0, 0x8c9bff, 0xa8a8a8, 0xda9ac2, 0xf57ca6, 0x64c8ee]
        : [0x0058cc, 0x703ac4, 0x0b7a72, 0x344bc4, 0x636363, 0x945280, 0xc22862, 0x0e74a8]
    ).map((h) => fromHex(h));

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'swiss',
      askedDark: dark,
      primary: stroke,
      secondary: dark ? fromHex(ic ? 0xdcdad3 : 0xb5b3ac) : fromHex(ic ? 0x333333 : 0x4d4d4a),
      accent: signalRed,
      accentText: redWords,
      onAccent: WHITE,
      amber: dark ? fromHex(0xf5c468) : fromHex(ic ? 0x6e3f00 : 0x7a4800),
      red: redWords,
      green: dark ? fromHex(0x82dba4) : fromHex(ic ? 0x125a34 : 0x1a6b40),
      surface: paper,
      sidebar: ground,
      paper,
      raised: dark ? fromHex(0x1e1e1e) : WHITE,
      card: dark ? fromHex(0x1b1b1b) : WHITE,
      wash: withAlpha(stroke, ic ? 0.14 : 0.06),
      hover: withAlpha(stroke, 0.05),
      selection: withAlpha(stroke, ic ? 0.22 : 0.11),
      buttonFill: withAlpha(stroke, ic ? 0.2 : 0.09),
      rim: withAlpha(stroke, ic ? 0.85 : 0.45),
      rule: withAlpha(stroke, ic ? 0.72 : 0.25),
      shadow: stroke,
      veil: withAlpha(BLACK, dark ? (ic ? 0.7 : 0.52) : ic ? 0.34 : 0.18),
      dots,
      hairline: ic ? 1.25 : 1,
      ground: { kind: 'flat', base: ground },
      radius: zeroRadii(),
      sheet: {
        edge: edgeColor,
        edgeWidth: ic ? 2 : 1.5,
        shadows: ic ? [] : [shadow(hardShade, 0, 3, 3)],
        glass: null,
        edgeOnTop: true,
      },
      objectShadows: [],
      floatingShadows: [shadow(hardShade, 0, 4, 4)],
      modalShadows: [shadow(hardShade, 0, 6, 6)],
      face,
      toast: {
        fill: stroke,
        text: paper,
        action: dark ? fromHex(0xb81e12) : fromHex(0xff8c80),
        danger: dark ? fromHex(0xa6190e) : fromHex(0xff948a),
        done: dark ? fromHex(0x125a34) : fromHex(0x82e0a8),
        edge: stroke,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 700, scale: 1.15, uppercase: false, tracking: -0.025, lineSpacing: 0 },
        label: { weight: 700, scale: 0.9, uppercase: true, tracking: 0.05, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        controls: 'filled',
        primary: 'filled',
        cards: 'filled',
        rowRules: true,
        selection: 'bar',
        focus: 'outline',
        iconWeight: 600,
        links: 'accent',
        greyscale: false,
        grain: 0,
        dots: 'hues',
        homePanel: 'ground',
        headRule: 2,
        outline: { width: ic ? 1.75 : 1.25, colour: edgeColor },
        hardShadow: ic ? null : { offset: 2, colour: hardShade },
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 20. Amber CRT (AmberCRTTheme.swift) — alwaysDark
// ---------------------------------------------------------------------------

export const amberCRTTheme: Theme = {
  id: 'amber-crt',
  name: 'Amber CRT',
  summary: 'Vintage warm-amber phosphor on deep charcoal in a monospaced face.',
  font: {
    families: ['Menlo'],
    fallback: 'monospaced',
    howToGet:
      'Amber CRT uses Menlo; on Windows it uses Cascadia Mono or Consolas.',
    style: {
      titleTracking: 0,
      boldWeight: 700,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.terminal,
    },
  },
  alwaysDark: true,
  category: 'retro',
  makeInk(_dark, ic, face) {
    const phosphor = fromHex(0xffb338);
    const text = ic ? WHITE : fromHex(0xffe4b5);
    const ground = fromHex(0x0a0704);
    const paper = fromHex(0x110c06);
    const dots = [0x7ab4ff, 0xd498ff, 0x64dcc8, 0xffce70, 0xc2b29c, 0xe89ec2, 0xff8c78, 0x70d0ee].map((h) =>
      fromHex(h)
    );

    return {
      isDark: true,
      increaseContrast: ic,
      themeID: 'amber-crt',
      askedDark: true,
      primary: text,
      secondary: fromHex(ic ? 0xf5d9a8 : 0xcfa86e),
      accent: phosphor,
      accentText: ic ? fromHex(0xffd685) : phosphor,
      onAccent: fromHex(0x140c04),
      amber: fromHex(0xffd275),
      red: fromHex(0xff9482),
      green: fromHex(0x98e08a),
      surface: paper,
      sidebar: ground,
      paper,
      raised: fromHex(0x1a1309),
      card: fromHex(0x171008),
      wash: withAlpha(phosphor, 0.08),
      hover: withAlpha(phosphor, 0.08),
      selection: withAlpha(phosphor, 0.22),
      buttonFill: withAlpha(phosphor, ic ? 0.24 : 0.14),
      rim: withAlpha(phosphor, ic ? 0.72 : 0.34),
      rule: withAlpha(phosphor, ic ? 0.62 : 0.28),
      shadow: BLACK,
      veil: withAlpha(BLACK, 0.72),
      dots,
      hairline: 1,
      ground: { kind: 'flat', base: ground },
      radius: zeroRadii(),
      sheet: {
        edge: withAlpha(phosphor, ic ? 0.72 : 0.32),
        edgeWidth: 1,
        shadows: [],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [],
      modalShadows: [],
      face,
      toast: {
        fill: fromHex(0xffe4b5),
        text: fromHex(0x140c04),
        action: fromHex(0x7a4200),
        danger: fromHex(0x8f180a),
        done: fromHex(0x1b5c1e),
        edge: TRANSPARENT,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 700, scale: 0.92, uppercase: false, tracking: 0.02, lineSpacing: null },
        label: { weight: 700, scale: 0.88, uppercase: true, tracking: 0.04, lineSpacing: null },
        body: { weight: null, scale: 0.88, uppercase: false, tracking: 0, lineSpacing: null },
        controls: 'lined',
        primary: 'filled',
        cards: 'ruled',
        rowRules: false,
        selection: 'inverted',
        focus: 'outline',
        iconWeight: 600,
        links: 'accent',
        greyscale: false,
        grain: ic ? 0 : 0.06,
        dots: 'hues',
        homePanel: 'ground',
        knockout: true,
        squareShapes: true,
      },
    };
  },
};
