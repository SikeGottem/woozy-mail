// The 10 Classic-style colour and frosted-glass themes: Classic, Bento, Graphite, Amber Glass, Matcha, Nordic, Sakura, Dusk, Parchment, and Midnight.
import { BLACK, fromHex, rgba, WHITE, withAlpha } from './contrast';
import {
  CLASSIC_RADIUS,
  CLASSIC_STYLE,
  SYSTEM_TYPE_FACE,
  WINDOWS_FONT_STACKS,
  type GroundSpec,
  type MailInk,
  type RGBA,
  type ShadowLayer,
  type Theme,
  type TypeFace,
  type WashStop,
} from './types';

function shadow(color: RGBA, radius: number, y: number, x = 0, inset = 0): ShadowLayer {
  return { color, radius, x, y, inset };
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

function rgb255(r: number, g: number, b: number, a = 1): RGBA {
  return rgba(r / 255, g / 255, b / 255, a);
}

// ---------------------------------------------------------------------------
// 1. Classic (ClassicTheme.swift, Ink.swift:71-133)
// ---------------------------------------------------------------------------

export function makeClassicInk(dark: boolean, ic: boolean, face: TypeFace = SYSTEM_TYPE_FACE): MailInk {
  const dots: readonly RGBA[] = dark
    ? [
        rgb255(100, 170, 255),
        rgb255(180, 140, 255),
        rgb255(80, 205, 210),
        rgb255(140, 150, 255),
        rgb255(150, 165, 185),
        rgb255(180, 168, 200),
        rgb255(205, 130, 220),
        rgb255(130, 200, 240),
      ]
    : [
        rgb255(0, 112, 224),
        rgb255(136, 80, 208),
        rgb255(0, 140, 150),
        rgb255(72, 84, 200),
        rgb255(90, 105, 125),
        rgb255(112, 100, 128),
        rgb255(160, 70, 180),
        rgb255(0, 130, 190),
      ];

  const accent = dark ? rgb255(120, 180, 255) : rgb255(0, 88, 208);
  const wash = dark ? withAlpha(WHITE, 0.08) : withAlpha(BLACK, 0.05);
  const rim = dark ? withAlpha(WHITE, ic ? 0.3 : 0.1) : withAlpha(BLACK, ic ? 0.42 : 0.1);
  const sidebar = dark ? rgb255(21, 21, 23) : rgb255(240, 240, 244);
  const hairline = ic ? 1 : 0.5;

  return {
    isDark: dark,
    increaseContrast: ic,
    themeID: 'classic',
    askedDark: dark,
    primary: dark ? withAlpha(WHITE, ic ? 1 : 0.95) : withAlpha(BLACK, ic ? 1 : 0.92),
    secondary: dark ? withAlpha(WHITE, ic ? 0.85 : 0.72) : withAlpha(BLACK, ic ? 0.85 : 0.72),
    accent,
    accentText: accent,
    onAccent: dark ? BLACK : WHITE,
    amber: dark ? rgb255(255, 190, 90) : rgb255(156, 84, 0),
    red: dark ? rgb255(255, 130, 120) : rgb255(190, 30, 30),
    green: dark ? rgb255(70, 215, 120) : rgb255(20, 140, 70),
    surface: dark ? rgb255(28, 28, 30) : rgb255(250, 250, 252),
    sidebar,
    paper: dark ? rgb255(34, 34, 37) : WHITE,
    raised: dark ? rgb255(40, 40, 43) : WHITE,
    card: wash,
    wash,
    hover: withAlpha(wash, wash.a * 0.6),
    selection: dark ? withAlpha(WHITE, ic ? 0.22 : 0.13) : withAlpha(BLACK, ic ? 0.16 : 0.085),
    buttonFill: dark ? withAlpha(WHITE, ic ? 0.24 : 0.14) : withAlpha(BLACK, ic ? 0.14 : 0.08),
    rim,
    rule: dark ? withAlpha(WHITE, ic ? 0.4 : 0.14) : withAlpha(BLACK, ic ? 0.45 : 0.12),
    shadow: BLACK,
    veil: withAlpha(BLACK, dark ? (ic ? 0.4 : 0.18) : ic ? 0.28 : 0.06),
    dots,
    hairline,
    ground: { kind: 'flat', base: sidebar },
    radius: CLASSIC_RADIUS,
    sheet: {
      edge: rim,
      edgeWidth: hairline,
      shadows: [shadow(withAlpha(BLACK, dark ? 0.35 : 0.07), 5, 1)],
      glass: null,
      edgeOnTop: false,
    },
    objectShadows: [],
    floatingShadows: [
      shadow(withAlpha(BLACK, dark ? 0.5 : 0.16), 18, 6),
      shadow(withAlpha(BLACK, 0.08), 2, 1),
    ],
    modalShadows: [
      shadow(withAlpha(BLACK, dark ? 0.55 : 0.26), 32, 16),
      shadow(withAlpha(BLACK, 0.08), 3, 2),
    ],
    face,
    toast: null,
    style: CLASSIC_STYLE,
  };
}

export const classicTheme: Theme = {
  id: 'classic',
  name: 'Classic',
  summary: "Woozy Todo's own look: grey ground, white sheets, blue.",
  font: null,
  alwaysDark: false,
  category: 'minimal',
  makeInk: (dark, ic) => makeClassicInk(dark, ic, SYSTEM_TYPE_FACE),
};

// ---------------------------------------------------------------------------
// 2. Bento (BentoTheme.swift)
// ---------------------------------------------------------------------------

export const bentoTheme: Theme = {
  id: 'bento',
  name: 'Bento',
  summary: 'Frosted glass over a pastel wash, with a green accent.',
  font: {
    families: ['Satoshi', 'Satoshi Variable'],
    fallback: 'default',
    howToGet:
      'Bento is drawn in Satoshi, which is not installed on Windows, so it uses the system font. Satoshi is free from fontshare.com: download it, right-click the font files and click Install, then reopen Woozy Mail.',
    style: {
      titleTracking: -0.5,
      boldWeight: 600,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.bento,
    },
  },
  alwaysDark: false,
  category: 'glass',
  makeInk(dark, ic, face) {
    const shade = dark ? BLACK : fromHex(0x3c285a);
    const edgeIC = dark ? fromHex(0x8c869a) : fromHex(0x8a8496);
    const label = dark ? fromHex(0xf1eef6) : fromHex(0x2a2233);
    const labelIC = dark ? WHITE : fromHex(0x1e1826);
    const sidebar = dark ? fromHex(0x14121b) : fromHex(0xf4f2f8);
    const dots = (
      dark
        ? [0x7d97f5, 0xb48ceb, 0xf09ab5, 0x9db0ff, 0xa9a2b8, 0xc6a5f2, 0xf2a57c, 0xe0c06a]
        : [0x5b7cf0, 0x9b6be0, 0xe0607e, 0x4560c8, 0x9c96a8, 0x7a4fb5, 0xf08a2e, 0x8c6a14]
    ).map((h) => fromHex(h));

    const floatShadows: readonly ShadowLayer[] = ic
      ? [shadow(withAlpha(BLACK, 0.25), 12, 8, 0, 12)]
      : [
          shadow(withAlpha(shade, dark ? 0.2 : 0.04), 2, 2),
          shadow(withAlpha(shade, dark ? 0.55 : 0.16), 16, 14, 0, 10),
          shadow(withAlpha(shade, dark ? 0.5 : 0.18), 32, 32, 0, 28),
        ];

    const ring = ic ? edgeIC : dark ? fromHex(0xffffff, 0.07) : fromHex(0x3c285a, 0.06);

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(sidebar, [
          [dark ? 0x232a52 : 0xd5dffb, 0, 0, 0.8, 0.7],
          [dark ? 0x3d2230 : 0xfaddd3, 1, 0, 0.7, 0.65],
          [dark ? 0x352d18 : 0xf9ebc4, 1, 1, 0.8, 0.7],
          [dark ? 0x30224a : 0xe6d5f5, 0, 1, 0.7, 0.7],
        ]);

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'bento',
      askedDark: dark,
      primary: ic ? labelIC : label,
      secondary: dark
        ? fromHex(ic ? 0xdcd7e4 : 0xc3bcd1)
        : fromHex(ic ? 0x3f3849 : 0x575064),
      accent: dark
        ? fromHex(ic ? 0x1f6b48 : 0x2e7d58)
        : fromHex(ic ? 0x1a5a3d : 0x2b7553),
      accentText: dark
        ? fromHex(ic ? 0xa4f0c8 : 0x7fd9a8)
        : fromHex(ic ? 0x1a5a3d : 0x1f6646),
      onAccent: WHITE,
      amber: dark
        ? fromHex(ic ? 0xffc56b : 0xf2b65c)
        : fromHex(ic ? 0x6e4300 : 0x834c00),
      red: dark
        ? fromHex(ic ? 0xff9b93 : 0xff8e8a)
        : fromHex(ic ? 0x9a1b14 : 0xae242a),
      green: dark
        ? fromHex(ic ? 0xa6e6c1 : 0x86dbaa)
        : fromHex(ic ? 0x195c3b : 0x21734a),
      surface: dark ? fromHex(0x1e1b26) : fromHex(0xf6f4fa),
      sidebar,
      paper: dark ? fromHex(0x1e1b26) : WHITE,
      raised: dark ? fromHex(0x2a2634) : WHITE,
      card: dark
        ? ic
          ? fromHex(0x1b1624)
          : fromHex(0xc9a8f0, 0.1)
        : ic
          ? fromHex(0xf7f0fa)
          : fromHex(0xc9a3e6, 0.22),
      wash: dark ? fromHex(0xf1eef6, ic ? 0.16 : 0.08) : fromHex(0x2a2233, ic ? 0.1 : 0.05),
      hover: dark ? fromHex(0xf1eef6, 0.06) : fromHex(0x2a2233, 0.04),
      selection: dark ? fromHex(0xf1eef6, ic ? 0.22 : 0.13) : fromHex(0x2a2233, ic ? 0.14 : 0.08),
      buttonFill: dark ? fromHex(0xf1eef6, ic ? 0.22 : 0.13) : fromHex(0x2a2233, ic ? 0.14 : 0.08),
      rim: ic ? edgeIC : dark ? fromHex(0xffffff, 0.07) : fromHex(0x3c285a, 0.08),
      rule: ic ? edgeIC : dark ? fromHex(0xf1eef6, 0.12) : fromHex(0x2a2233, 0.1),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x1e1628, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 8, control: 10, card: 16, box: 16, sheet: 24, modal: 24 },
      sheet: ic
        ? { edge: ring, edgeWidth: 1, shadows: floatShadows, glass: null, edgeOnTop: false }
        : {
            edge: dark ? withAlpha(WHITE, 0.16) : withAlpha(WHITE, 0.9),
            edgeWidth: 1,
            shadows: [shadow(withAlpha(shade, dark ? 0.35 : 0.1), 24, 12)],
            glass: dark ? fromHex(0xe9deff, 0.07) : withAlpha(WHITE, 0.46),
            edgeOnTop: false,
          },
      objectShadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.6 : 0.22), 11, 8, 0, 6)],
      floatingShadows: floatShadows,
      modalShadows: ic
        ? floatShadows
        : [shadow(withAlpha(shade, dark ? 0.5 : 0.12), 32, 24), ...floatShadows],
      face,
      toast: {
        fill: dark ? fromHex(ic ? 0x4a4d4c : 0x3a3546) : fromHex(ic ? 0x111312 : 0x221c2a),
        text: dark ? fromHex(0xf1eef6) : fromHex(0xf4f2f8),
        action: dark && ic ? fromHex(0xa4f0c8) : fromHex(0x7ee0ae),
        danger: ic ? (dark ? fromHex(0xffc2bc) : fromHex(0xff9b93)) : fromHex(0xff9b93),
        done: dark && ic ? fromHex(0xa4f0c8) : fromHex(0x7ee0ae),
        edge: ic ? edgeIC : withAlpha(WHITE, 0.08),
      },
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 3. Graphite (GraphiteTheme.swift) — alwaysDark
// ---------------------------------------------------------------------------

export const graphiteTheme: Theme = {
  id: 'graphite',
  name: 'Graphite',
  summary: 'Always dark: charcoal panels, hairlines and a soft blue.',
  font: null,
  alwaysDark: true,
  category: 'minimal',
  makeInk(_dark, ic) {
    const edge = fromHex(0x8e8e95);
    const sidebar = fromHex(0x1c1c1f);
    const paper = fromHex(0x232326);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.3,
      boldWeight: 600,
    };
    return {
      isDark: true,
      increaseContrast: ic,
      themeID: 'graphite',
      askedDark: true,
      primary: withAlpha(WHITE, ic ? 1 : 0.92),
      secondary: fromHex(ic ? 0xd0d0d5 : 0xadadb4),
      accent: fromHex(0x3168d4),
      accentText: fromHex(ic ? 0xa8c8ff : 0x7eadff),
      onAccent: WHITE,
      amber: fromHex(0xf5b24a),
      red: fromHex(0xff7a70),
      green: fromHex(0x5bd27a),
      surface: paper,
      sidebar,
      paper,
      raised: fromHex(0x2e2e33),
      card: fromHex(0x2a2a2e),
      wash: withAlpha(WHITE, ic ? 0.12 : 0.06),
      hover: withAlpha(WHITE, 0.05),
      selection: withAlpha(WHITE, ic ? 0.2 : 0.11),
      buttonFill: withAlpha(WHITE, ic ? 0.2 : 0.1),
      rim: ic ? edge : withAlpha(WHITE, 0.08),
      rule: ic ? edge : withAlpha(WHITE, 0.09),
      shadow: BLACK,
      veil: withAlpha(BLACK, ic ? 0.6 : 0.45),
      dots: [0x2f8cff, 0xbf6af2, 0x3cc8b4, 0x6e6cf0, 0x9a9aa2, 0xc08fb0, 0xf0508a, 0x5cc8f0].map((h) =>
        fromHex(h)
      ),
      hairline: ic ? 1 : 0.5,
      ground: { kind: 'flat', base: sidebar },
      radius: { compact: 7, control: 10, card: 12, box: 12, sheet: 12, modal: 16 },
      sheet: {
        edge: ic ? edge : withAlpha(WHITE, 0.07),
        edgeWidth: ic ? 1 : 0.5,
        shadows: [shadow(withAlpha(BLACK, 0.35), 6, 2)],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [
        shadow(withAlpha(BLACK, ic ? 0.5 : 0.55), 16, 8),
        shadow(withAlpha(BLACK, 0.3), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(BLACK, 0.6), 30, 16),
        shadow(withAlpha(BLACK, 0.3), 3, 2),
      ],
      face,
      toast: null,
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 4. Amber Glass (AmberGlassTheme.swift)
// ---------------------------------------------------------------------------

export const amberGlassTheme: Theme = {
  id: 'amber-glass',
  name: 'Amber Glass',
  summary: 'Frosted cream glass over a warm apricot glow, orange.',
  font: null,
  alwaysDark: false,
  category: 'glass',
  makeInk(dark, ic) {
    const brown = fromHex(0x5a3a1e);
    const cream = fromHex(0xffe8cc);
    const edgeIC = dark ? fromHex(0xa08a75) : fromHex(0x8a7360);
    const shade = dark ? BLACK : fromHex(0x7a3e08);
    const sidebar = dark ? fromHex(0x1e140c) : fromHex(0xf4e2c8);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.3,
      boldWeight: 600,
    };
    const dots = (
      dark
        ? [0x6aa8ff, 0xc394f0, 0x5ccbb4, 0x8f98f5, 0xbba894, 0xd7a0be, 0xf07eae, 0x62c3ee]
        : [0x1e6fe8, 0x9b51e0, 0x1f9e89, 0x4b5bd6, 0x8a7b6e, 0xb07a9a, 0xd9468a, 0x1b9bd1]
    ).map((h) => fromHex(h));

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(
          sidebar,
          dark
            ? [
                [0x3a2210, 0, 0, 0.8, 0.7],
                [0x2a1a10, 1, 0, 0.6, 0.6],
                [0x45260f, 1, 1, 0.7, 0.6],
                [0x4a2a12, 0, 1, 0.7, 0.7],
              ]
            : [
                [0xf8cfa8, 0, 0, 0.8, 0.7],
                [0xfbebd5, 1, 0, 0.6, 0.6],
                [0xf7d8b2, 1, 1, 0.7, 0.6],
                [0xf7c29c, 0, 1, 0.7, 0.7],
              ]
        );

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'amber-glass',
      askedDark: dark,
      primary: dark ? (ic ? WHITE : fromHex(0xf6eadb)) : fromHex(ic ? 0x1a0f06 : 0x2b1d12),
      secondary: dark ? fromHex(ic ? 0xe2d2c0 : 0xcdb8a2) : fromHex(ic ? 0x4a3826 : 0x5c4836),
      accent: dark ? fromHex(0xf59a23) : fromHex(ic ? 0xe08510 : 0xf59a23),
      accentText: dark ? fromHex(ic ? 0xffd09a : 0xffb45c) : fromHex(ic ? 0x7a3c00 : 0x833f02),
      onAccent: fromHex(0x24160a),
      amber: dark ? fromHex(0xffc870) : fromHex(ic ? 0x6e4000 : 0x7a4600),
      red: dark ? fromHex(0xff8a75) : fromHex(ic ? 0x9a1f10 : 0xa32a14),
      green: dark ? fromHex(0x86d48e) : fromHex(ic ? 0x1e6a2a : 0x2e7d3a),
      surface: dark ? fromHex(0x2a1e15) : fromHex(0xfbf2e6),
      sidebar,
      paper: dark ? fromHex(0x2a1e15) : fromHex(0xfcf5ec),
      raised: dark ? fromHex(0x34261b) : fromHex(0xfff9f1),
      card: dark ? withAlpha(cream, ic ? 0.1 : 0.07) : withAlpha(WHITE, ic ? 0.9 : 0.5),
      wash: dark ? withAlpha(cream, ic ? 0.14 : 0.07) : withAlpha(brown, ic ? 0.11 : 0.06),
      hover: dark ? withAlpha(cream, 0.06) : withAlpha(brown, 0.05),
      selection: dark ? withAlpha(cream, ic ? 0.22 : 0.13) : withAlpha(brown, ic ? 0.16 : 0.1),
      buttonFill: dark ? withAlpha(cream, ic ? 0.2 : 0.11) : withAlpha(brown, ic ? 0.15 : 0.09),
      rim: ic ? edgeIC : dark ? withAlpha(cream, 0.12) : withAlpha(WHITE, 0.75),
      rule: ic ? edgeIC : dark ? withAlpha(cream, 0.13) : withAlpha(brown, 0.13),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x3a2410, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 8, control: 12, card: 16, box: 18, sheet: 20, modal: 24 },
      sheet: {
        edge: ic ? edgeIC : dark ? withAlpha(cream, 0.12) : withAlpha(WHITE, 0.8),
        edgeWidth: ic ? 1 : 0.75,
        shadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.3 : 0.08), 20, 8)],
        glass: ic ? null : dark ? withAlpha(cream, 0.07) : withAlpha(WHITE, 0.52),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.4 : 0.1), 8, 3)],
      floatingShadows: [
        shadow(withAlpha(shade, dark ? 0.5 : 0.16), 20, 8),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(shade, dark ? 0.6 : 0.22), 32, 16),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 3, 2),
      ],
      face,
      toast: null,
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 10. Matcha (MatchaTheme.swift)
// ---------------------------------------------------------------------------

export const matchaTheme: Theme = {
  id: 'matcha',
  name: 'Matcha',
  summary: 'Frosted rice-paper glass over a soft sage wash, forest green.',
  font: null,
  alwaysDark: false,
  category: 'glass',
  makeInk(dark, ic) {
    const moss = fromHex(0x283a2c);
    const mist = fromHex(0xe6f2e4);
    const shade = dark ? BLACK : fromHex(0x1e3324);
    const edgeIC = dark ? fromHex(0x88a08d) : fromHex(0x637a68);
    const sidebar = dark ? fromHex(0x111914) : fromHex(0xe8f0e5);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.3,
      boldWeight: 600,
    };
    const dots = (
      dark
        ? [0x6cb4f5, 0xba98eb, 0x6ad4b4, 0x909df5, 0xa4b5a7, 0xd49ebe, 0xeb86a6, 0x6ec8e0]
        : [0x1e6ac8, 0x7e4ec4, 0x168a6e, 0x4658c4, 0x687c6c, 0x9c6886, 0xc64272, 0x1a84a8]
    ).map((h) => fromHex(h));

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(
          sidebar,
          dark
            ? [
                [0x1c3325, 0, 0, 0.8, 0.7],
                [0x1d2820, 1, 0, 0.65, 0.6],
                [0x273522, 1, 1, 0.75, 0.65],
                [0x192c23, 0, 1, 0.7, 0.7],
              ]
            : [
                [0xd3e6ce, 0, 0, 0.8, 0.7],
                [0xf2f0df, 1, 0, 0.7, 0.65],
                [0xe1ecd8, 1, 1, 0.75, 0.65],
                [0xcee1c9, 0, 1, 0.7, 0.7],
              ]
        );

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'matcha',
      askedDark: dark,
      primary: dark ? (ic ? WHITE : fromHex(0xeef4ec)) : fromHex(ic ? 0x0d1910 : 0x1b2b1f),
      secondary: dark ? fromHex(ic ? 0xd7e4d5 : 0xbccbb9) : fromHex(ic ? 0x2d4232 : 0x415646),
      accent: dark ? fromHex(ic ? 0x276e46 : 0x2e7d4f) : fromHex(ic ? 0x1f5e39 : 0x2c6e46),
      accentText: dark ? fromHex(ic ? 0xa8f0be : 0x88dca3) : fromHex(ic ? 0x185231 : 0x1f5e39),
      onAccent: WHITE,
      amber: dark ? fromHex(0xf5c26b) : fromHex(ic ? 0x693f00 : 0x784800),
      red: dark ? fromHex(0xff938a) : fromHex(ic ? 0x961b15 : 0xa6241e),
      green: dark ? fromHex(0x8ee0a6) : fromHex(ic ? 0x165934 : 0x1e6b40),
      surface: dark ? fromHex(0x18221b) : fromHex(0xf7faf5),
      sidebar,
      paper: dark ? fromHex(0x19241d) : fromHex(0xf9fcf7),
      raised: dark ? fromHex(0x223026) : fromHex(0xfcfefa),
      card: dark ? withAlpha(mist, ic ? 0.1 : 0.07) : withAlpha(WHITE, ic ? 0.9 : 0.56),
      wash: dark ? withAlpha(mist, ic ? 0.14 : 0.07) : withAlpha(moss, ic ? 0.11 : 0.055),
      hover: dark ? withAlpha(mist, 0.06) : withAlpha(moss, 0.045),
      selection: dark ? withAlpha(mist, ic ? 0.22 : 0.13) : withAlpha(moss, ic ? 0.16 : 0.095),
      buttonFill: dark ? withAlpha(mist, ic ? 0.2 : 0.11) : withAlpha(moss, ic ? 0.15 : 0.085),
      rim: ic ? edgeIC : dark ? withAlpha(mist, 0.11) : withAlpha(WHITE, 0.8),
      rule: ic ? edgeIC : dark ? withAlpha(mist, 0.13) : withAlpha(moss, 0.12),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x142619, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 8, control: 11, card: 15, box: 17, sheet: 20, modal: 24 },
      sheet: {
        edge: ic ? edgeIC : dark ? withAlpha(mist, 0.14) : withAlpha(WHITE, 0.85),
        edgeWidth: ic ? 1 : 0.75,
        shadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.34 : 0.08), 22, 10)],
        glass: ic ? null : dark ? withAlpha(mist, 0.07) : withAlpha(WHITE, 0.56),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.42 : 0.1), 8, 3)],
      floatingShadows: [
        shadow(withAlpha(shade, dark ? 0.52 : 0.15), 20, 8),
        shadow(withAlpha(shade, dark ? 0.3 : 0.05), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(shade, dark ? 0.62 : 0.22), 32, 16),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 3, 2),
      ],
      face,
      toast: {
        fill: dark ? fromHex(0x28382d) : fromHex(0x1b2b1f),
        text: fromHex(0xf1f7ef),
        action: fromHex(0x8fe3ac),
        danger: fromHex(0xffa098),
        done: fromHex(0x8fe3ac),
        edge: ic ? edgeIC : withAlpha(WHITE, 0.1),
      },
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 11. Nordic (NordicTheme.swift)
// ---------------------------------------------------------------------------

export const nordicTheme: Theme = {
  id: 'nordic',
  name: 'Nordic',
  summary: 'Crisp frost glass over glacial mist, steel blue.',
  font: null,
  alwaysDark: false,
  category: 'glass',
  makeInk(dark, ic) {
    const slate = fromHex(0x233346);
    const frost = fromHex(0xdcebff);
    const shade = dark ? BLACK : fromHex(0x1b2d44);
    const edgeIC = dark ? fromHex(0x889cb4) : fromHex(0x63768c);
    const sidebar = dark ? fromHex(0x101823) : fromHex(0xe6eef7);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.35,
      boldWeight: 600,
    };
    const dots = (
      dark
        ? [0x72b2fa, 0xb496f2, 0x5ed0c8, 0x8b9af5, 0x9baec4, 0xcf9ac4, 0xec82a6, 0x64caed]
        : [0x1b64c4, 0x784ac4, 0x148280, 0x3f55bf, 0x63758a, 0x98648e, 0xc23d74, 0x1680ad]
    ).map((h) => fromHex(h));

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(
          sidebar,
          dark
            ? [
                [0x1a2d46, 0, 0, 0.85, 0.7],
                [0x1b253a, 1, 0, 0.65, 0.6],
                [0x172c3d, 1, 1, 0.75, 0.65],
                [0x1e2942, 0, 1, 0.7, 0.7],
              ]
            : [
                [0xcee2f6, 0, 0, 0.85, 0.7],
                [0xebf2fa, 1, 0, 0.7, 0.65],
                [0xd8eaf2, 1, 1, 0.75, 0.65],
                [0xdce4f7, 0, 1, 0.7, 0.7],
              ]
        );

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'nordic',
      askedDark: dark,
      primary: dark ? (ic ? WHITE : fromHex(0xecf2fa)) : fromHex(ic ? 0x0b1522 : 0x172434),
      secondary: dark ? fromHex(ic ? 0xd4e0ee : 0xb6c6d8) : fromHex(ic ? 0x2d3e52 : 0x425468),
      accent: dark ? fromHex(ic ? 0x2561a8 : 0x2b6cb8) : fromHex(ic ? 0x1a5296 : 0x2362ad),
      accentText: dark ? fromHex(ic ? 0x9ed0ff : 0x82bfff) : fromHex(ic ? 0x174885 : 0x1e5699),
      onAccent: WHITE,
      amber: dark ? fromHex(0xf5c46e) : fromHex(ic ? 0x693e00 : 0x7a4900),
      red: dark ? fromHex(0xff948d) : fromHex(ic ? 0x961b1a : 0xa82322),
      green: dark ? fromHex(0x82dcb0) : fromHex(ic ? 0x145a3d : 0x1c6e4b),
      surface: dark ? fromHex(0x161f2b) : fromHex(0xf6f9fc),
      sidebar,
      paper: dark ? fromHex(0x17212e) : fromHex(0xf8fbff),
      raised: dark ? fromHex(0x202d3e) : fromHex(0xfcfeff),
      card: dark ? withAlpha(frost, ic ? 0.1 : 0.07) : withAlpha(WHITE, ic ? 0.9 : 0.58),
      wash: dark ? withAlpha(frost, ic ? 0.14 : 0.07) : withAlpha(slate, ic ? 0.1 : 0.05),
      hover: dark ? withAlpha(frost, 0.06) : withAlpha(slate, 0.045),
      selection: dark ? withAlpha(frost, ic ? 0.22 : 0.13) : withAlpha(slate, ic ? 0.16 : 0.09),
      buttonFill: dark ? withAlpha(frost, ic ? 0.2 : 0.11) : withAlpha(slate, ic ? 0.15 : 0.08),
      rim: ic ? edgeIC : dark ? withAlpha(frost, 0.12) : withAlpha(WHITE, 0.86),
      rule: ic ? edgeIC : dark ? withAlpha(frost, 0.14) : withAlpha(slate, 0.12),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x132032, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 7, control: 10, card: 13, box: 15, sheet: 18, modal: 22 },
      sheet: {
        edge: ic ? edgeIC : dark ? withAlpha(frost, 0.16) : withAlpha(WHITE, 0.9),
        edgeWidth: ic ? 1 : 0.85,
        shadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.36 : 0.08), 22, 10)],
        glass: ic ? null : dark ? withAlpha(frost, 0.075) : withAlpha(WHITE, 0.56),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.44 : 0.1), 8, 3)],
      floatingShadows: [
        shadow(withAlpha(shade, dark ? 0.54 : 0.16), 20, 8),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(shade, dark ? 0.62 : 0.22), 32, 16),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 3, 2),
      ],
      face,
      toast: {
        fill: dark ? fromHex(0x233245) : fromHex(0x172434),
        text: fromHex(0xedf3fa),
        action: fromHex(0x88c4ff),
        danger: fromHex(0xffa098),
        done: fromHex(0x82e0b4),
        edge: ic ? edgeIC : withAlpha(WHITE, 0.1),
      },
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 12. Sakura (SakuraTheme.swift)
// ---------------------------------------------------------------------------

export const sakuraTheme: Theme = {
  id: 'sakura',
  name: 'Sakura',
  summary: 'Frosted blossom glass over rose-quartz petals, berry rose.',
  font: null,
  alwaysDark: false,
  category: 'glass',
  makeInk(dark, ic) {
    const plum = fromHex(0x472436);
    const petal = fromHex(0xffe3ec);
    const shade = dark ? BLACK : fromHex(0x4f1e37);
    const edgeIC = dark ? fromHex(0xa68997) : fromHex(0x826072);
    const sidebar = dark ? fromHex(0x191016) : fromHex(0xf5e5ec);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.3,
      boldWeight: 600,
    };
    const dots = (
      dark
        ? [0x78b0fa, 0xc694f2, 0x66d2ba, 0x949cf5, 0xbda4b0, 0xe09ac4, 0xf57ea6, 0x6ec6eb]
        : [0x2068cc, 0x864bc4, 0x168a7b, 0x4856c4, 0x826a78, 0xa6628e, 0xc4356b, 0x1a82b0]
    ).map((h) => fromHex(h));

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(
          sidebar,
          dark
            ? [
                [0x381c2e, 0, 0, 0.8, 0.7],
                [0x2a1a29, 1, 0, 0.65, 0.6],
                [0x3b2028, 1, 1, 0.75, 0.65],
                [0x321b35, 0, 1, 0.7, 0.7],
              ]
            : [
                [0xf7cfe0, 0, 0, 0.8, 0.7],
                [0xfcece6, 1, 0, 0.7, 0.65],
                [0xf4d7e4, 1, 1, 0.75, 0.65],
                [0xebd4ee, 0, 1, 0.7, 0.7],
              ]
        );

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'sakura',
      askedDark: dark,
      primary: dark ? (ic ? WHITE : fromHex(0xf8edf1)) : fromHex(ic ? 0x1d0a14 : 0x2e1622),
      secondary: dark ? fromHex(ic ? 0xe4d1da : 0xcdb4c0) : fromHex(ic ? 0x4a293a : 0x603c4e),
      accent: dark ? fromHex(ic ? 0x9e2756 : 0xb33264) : fromHex(ic ? 0x8e1e4b : 0xa8295c),
      accentText: dark ? fromHex(ic ? 0xffa8c8 : 0xff8fb8) : fromHex(ic ? 0x821843 : 0x94204f),
      onAccent: WHITE,
      amber: dark ? fromHex(0xf7c272) : fromHex(ic ? 0x6b3e00 : 0x7a4700),
      red: dark ? fromHex(0xff948e) : fromHex(ic ? 0x96181a : 0xa82022),
      green: dark ? fromHex(0x88dba4) : fromHex(ic ? 0x165934 : 0x1e6b40),
      surface: dark ? fromHex(0x22161d) : fromHex(0xfdf7f9),
      sidebar,
      paper: dark ? fromHex(0x23171f) : fromHex(0xfdf8fa),
      raised: dark ? fromHex(0x2e1f28) : fromHex(0xfffbfc),
      card: dark ? withAlpha(petal, ic ? 0.1 : 0.07) : withAlpha(WHITE, ic ? 0.9 : 0.56),
      wash: dark ? withAlpha(petal, ic ? 0.15 : 0.075) : withAlpha(plum, ic ? 0.11 : 0.055),
      hover: dark ? withAlpha(petal, 0.06) : withAlpha(plum, 0.045),
      selection: dark ? withAlpha(petal, ic ? 0.22 : 0.13) : withAlpha(plum, ic ? 0.16 : 0.095),
      buttonFill: dark ? withAlpha(petal, ic ? 0.2 : 0.11) : withAlpha(plum, ic ? 0.15 : 0.085),
      rim: ic ? edgeIC : dark ? withAlpha(petal, 0.12) : withAlpha(WHITE, 0.84),
      rule: ic ? edgeIC : dark ? withAlpha(petal, 0.14) : withAlpha(plum, 0.13),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x2d111e, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 8, control: 12, card: 16, box: 18, sheet: 22, modal: 24 },
      sheet: {
        edge: ic ? edgeIC : dark ? withAlpha(petal, 0.14) : withAlpha(WHITE, 0.88),
        edgeWidth: ic ? 1 : 0.8,
        shadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.35 : 0.09), 22, 10)],
        glass: ic ? null : dark ? withAlpha(petal, 0.07) : withAlpha(WHITE, 0.55),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.42 : 0.11), 8, 3)],
      floatingShadows: [
        shadow(withAlpha(shade, dark ? 0.52 : 0.16), 20, 8),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(shade, dark ? 0.62 : 0.22), 32, 16),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 3, 2),
      ],
      face,
      toast: {
        fill: dark ? fromHex(0x36222e) : fromHex(0x2e1622),
        text: fromHex(0xfaf0f4),
        action: fromHex(0xff9bc0),
        danger: fromHex(0xffa098),
        done: fromHex(0x8fe0aa),
        edge: ic ? edgeIC : withAlpha(WHITE, 0.1),
      },
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 13. Dusk (DuskTheme.swift)
// ---------------------------------------------------------------------------

export const duskTheme: Theme = {
  id: 'dusk',
  name: 'Dusk',
  summary: 'Frosted twilight glass over coral and lavender, sunset coral.',
  font: null,
  alwaysDark: false,
  category: 'glass',
  makeInk(dark, ic) {
    const indigo = fromHex(0x2a2346);
    const glow = fromHex(0xefe3ff);
    const shade = dark ? BLACK : fromHex(0x302050);
    const edgeIC = dark ? fromHex(0x968eb0) : fromHex(0x70648c);
    const sidebar = dark ? fromHex(0x13101f) : fromHex(0xeee6f4);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.35,
      boldWeight: 600,
    };
    const dots = (
      dark
        ? [0x78b0ff, 0xc296f8, 0x62d4c0, 0x94a0fa, 0xaea4c4, 0xdc9ac8, 0xf584a4, 0x68c8ee]
        : [0x2068d0, 0x804cc8, 0x168a7c, 0x4656cc, 0x766b8e, 0xa46494, 0xc83c74, 0x1882b4]
    ).map((h) => fromHex(h));

    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(
          sidebar,
          dark
            ? [
                [0x3a2136, 0, 0, 0.85, 0.7],
                [0x242048, 1, 0, 0.7, 0.65],
                [0x3b232b, 1, 1, 0.75, 0.65],
                [0x2a1e46, 0, 1, 0.75, 0.7],
              ]
            : [
                [0xfad2c2, 0, 0, 0.8, 0.7],
                [0xddd6fa, 1, 0, 0.75, 0.65],
                [0xf7dfc4, 1, 1, 0.75, 0.65],
                [0xe6d3f5, 0, 1, 0.7, 0.7],
              ]
        );

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'dusk',
      askedDark: dark,
      primary: dark ? (ic ? WHITE : fromHex(0xf2eefa)) : fromHex(ic ? 0x120e24 : 0x211b38),
      secondary: dark ? fromHex(ic ? 0xdcd4ee : 0xc0b6d6) : fromHex(ic ? 0x362e52 : 0x4d436a),
      accent: dark ? fromHex(ic ? 0xb83d24 : 0xcc4a2e) : fromHex(ic ? 0xa4311a : 0xbd3e24),
      accentText: dark ? fromHex(ic ? 0xffb49a : 0xff9a7b) : fromHex(ic ? 0x8c2612 : 0x9e2f18),
      onAccent: WHITE,
      amber: dark ? fromHex(0xf7c670) : fromHex(ic ? 0x6b3e00 : 0x7a4800),
      red: dark ? fromHex(0xff948c) : fromHex(ic ? 0x96181a : 0xa82022),
      green: dark ? fromHex(0x86dda8) : fromHex(ic ? 0x165934 : 0x1e6b40),
      surface: dark ? fromHex(0x1b1729) : fromHex(0xfaf7fc),
      sidebar,
      paper: dark ? fromHex(0x1d182c) : fromHex(0xfbf9fd),
      raised: dark ? fromHex(0x27213b) : fromHex(0xfdfbff),
      card: dark ? withAlpha(glow, ic ? 0.1 : 0.07) : withAlpha(WHITE, ic ? 0.9 : 0.56),
      wash: dark ? withAlpha(glow, ic ? 0.15 : 0.075) : withAlpha(indigo, ic ? 0.11 : 0.055),
      hover: dark ? withAlpha(glow, 0.06) : withAlpha(indigo, 0.045),
      selection: dark ? withAlpha(glow, ic ? 0.22 : 0.13) : withAlpha(indigo, ic ? 0.16 : 0.095),
      buttonFill: dark ? withAlpha(glow, ic ? 0.21 : 0.12) : withAlpha(indigo, ic ? 0.15 : 0.085),
      rim: ic ? edgeIC : dark ? withAlpha(glow, 0.13) : withAlpha(WHITE, 0.86),
      rule: ic ? edgeIC : dark ? withAlpha(glow, 0.14) : withAlpha(indigo, 0.13),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x1c1430, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 8, control: 12, card: 16, box: 18, sheet: 22, modal: 24 },
      sheet: {
        edge: ic ? edgeIC : dark ? withAlpha(glow, 0.16) : withAlpha(WHITE, 0.88),
        edgeWidth: ic ? 1 : 0.85,
        shadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.36 : 0.1), 24, 12)],
        glass: ic ? null : dark ? withAlpha(glow, 0.075) : withAlpha(WHITE, 0.54),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.44 : 0.11), 8, 3)],
      floatingShadows: [
        shadow(withAlpha(shade, dark ? 0.54 : 0.16), 20, 8),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(shade, dark ? 0.62 : 0.22), 32, 16),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 3, 2),
      ],
      face,
      toast: {
        fill: dark ? fromHex(0x2f2646) : fromHex(0x211b38),
        text: fromHex(0xf4f0fa),
        action: fromHex(0xffa282),
        danger: fromHex(0xffa098),
        done: fromHex(0x8be0ae),
        edge: ic ? edgeIC : withAlpha(WHITE, 0.1),
      },
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 14. Parchment (ParchmentTheme.swift)
// ---------------------------------------------------------------------------

export const parchmentTheme: Theme = {
  id: 'parchment',
  name: 'Parchment',
  summary: 'Warm book-cream paper and deep teal, solarized inkwell in dark.',
  font: null,
  alwaysDark: false,
  category: 'editorial',
  makeInk(dark, ic) {
    const sepia = fromHex(0x463b2d);
    const cream = fromHex(0xeae2ce);
    const shade = dark ? BLACK : fromHex(0x423522);
    const edgeIC = dark ? fromHex(0x7b9aa4) : fromHex(0x7a6d5b);
    const sidebar = dark ? fromHex(0x081b22) : fromHex(0xefe8d6);
    const face: TypeFace = {
      family: null,
      design: 'serif',
      titleTracking: -0.15,
      boldWeight: 600,
      mediumForRegular: false,
      sizeScale: 1,
      windowsStack: WINDOWS_FONT_STACKS.serif,
    };
    const dots = (
      dark
        ? [0x6ab0ee, 0xb894eb, 0x52d0c2, 0x8b9af2, 0x96b0b8, 0xd298be, 0xec82a2, 0x5cc4e2]
        : [0x1e62b8, 0x7848b8, 0x0e7a74, 0x4052b8, 0x766a5a, 0x966084, 0xbe3868, 0x147a9e]
    ).map((h) => fromHex(h));

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'parchment',
      askedDark: dark,
      primary: dark ? (ic ? WHITE : fromHex(0xede6d6)) : fromHex(ic ? 0x1a140c : 0x2b2218),
      secondary: dark ? fromHex(ic ? 0xcfe0e4 : 0xa8c0c6) : fromHex(ic ? 0x433829 : 0x584b3a),
      accent: dark ? fromHex(ic ? 0x1a6b68 : 0x1f7a76) : fromHex(ic ? 0x145e5b : 0x1a6e6a),
      accentText: dark ? fromHex(ic ? 0x88eae4 : 0x6adcd5) : fromHex(ic ? 0x10524f : 0x165e5a),
      onAccent: WHITE,
      amber: dark ? fromHex(0xf5c268) : fromHex(ic ? 0x6e3f00 : 0x7d4900),
      red: dark ? fromHex(0xff948a) : fromHex(ic ? 0x9a1c16 : 0xad241e),
      green: dark ? fromHex(0x86dba0) : fromHex(ic ? 0x195c34 : 0x226e40),
      surface: dark ? fromHex(0x0d242c) : fromHex(0xf8f2e4),
      sidebar,
      paper: dark ? fromHex(0x0f2932) : fromHex(0xfaf5e8),
      raised: dark ? fromHex(0x153540) : fromHex(0xfcf8ee),
      card: dark ? withAlpha(cream, ic ? 0.1 : 0.07) : withAlpha(sepia, ic ? 0.08 : 0.055),
      wash: dark ? withAlpha(cream, ic ? 0.14 : 0.065) : withAlpha(sepia, ic ? 0.11 : 0.055),
      hover: dark ? withAlpha(cream, 0.06) : withAlpha(sepia, 0.045),
      selection: dark ? withAlpha(cream, ic ? 0.22 : 0.13) : withAlpha(sepia, ic ? 0.16 : 0.095),
      buttonFill: dark ? withAlpha(cream, ic ? 0.2 : 0.1) : withAlpha(sepia, ic ? 0.15 : 0.085),
      rim: ic ? edgeIC : dark ? withAlpha(cream, 0.11) : withAlpha(sepia, 0.11),
      rule: ic ? edgeIC : dark ? withAlpha(cream, 0.14) : withAlpha(sepia, 0.14),
      shadow: shade,
      veil: dark ? withAlpha(BLACK, ic ? 0.6 : 0.45) : fromHex(0x2c2214, ic ? 0.3 : 0.16),
      dots,
      hairline: ic ? 1 : 0.5,
      ground: { kind: 'flat', base: sidebar },
      radius: { compact: 6, control: 9, card: 11, box: 13, sheet: 15, modal: 20 },
      sheet: {
        edge: ic ? edgeIC : dark ? withAlpha(cream, 0.13) : withAlpha(sepia, 0.13),
        edgeWidth: ic ? 1 : 0.5,
        shadows: ic ? [] : [shadow(withAlpha(shade, dark ? 0.4 : 0.07), 10, 3)],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [
        shadow(withAlpha(shade, dark ? 0.54 : 0.16), 18, 7),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(shade, dark ? 0.62 : 0.22), 30, 14),
        shadow(withAlpha(shade, dark ? 0.3 : 0.06), 3, 2),
      ],
      face,
      toast: {
        fill: dark ? fromHex(0x1a3d49) : fromHex(0x2b2218),
        text: fromHex(0xfaf4e6),
        action: fromHex(0x74e4dc),
        danger: fromHex(0xffa098),
        done: fromHex(0x88e0a6),
        edge: ic ? edgeIC : withAlpha(WHITE, 0.1),
      },
      style: CLASSIC_STYLE,
    };
  },
};

// ---------------------------------------------------------------------------
// 15. Midnight (MidnightTheme.swift) — alwaysDark
// ---------------------------------------------------------------------------

export const midnightTheme: Theme = {
  id: 'midnight',
  name: 'Midnight',
  summary: 'OLED obsidian glass over a subtle cobalt aurora, electric blue.',
  font: null,
  alwaysDark: true,
  category: 'minimal',
  makeInk(_dark, ic) {
    const silver = fromHex(0xd8e6ff);
    const edgeIC = fromHex(0x8899b8);
    const sidebar = fromHex(0x080a10);
    const face: TypeFace = {
      ...SYSTEM_TYPE_FACE,
      titleTracking: -0.35,
      boldWeight: 600,
    };
    const dots = [0x66b2ff, 0xb894ff, 0x52e0cc, 0x8c9eff, 0x9ba8c2, 0xda98cc, 0xff7ca8, 0x58d4f5].map((h) =>
      fromHex(h)
    );
    const ground: GroundSpec = ic
      ? { kind: 'flat', base: sidebar }
      : cornerWash(sidebar, [
          [0x122244, 0, 0, 0.85, 0.7],
          [0x1a1638, 1, 0, 0.65, 0.6],
          [0x0d2434, 1, 1, 0.75, 0.65],
          [0x141b36, 0, 1, 0.7, 0.7],
        ]);

    return {
      isDark: true,
      increaseContrast: ic,
      themeID: 'midnight',
      askedDark: true,
      primary: ic ? WHITE : fromHex(0xf0f4fc),
      secondary: fromHex(ic ? 0xd6e0f0 : 0xb0bdd4),
      accent: fromHex(ic ? 0x1e62cc : 0x2570e6),
      accentText: fromHex(ic ? 0x9accff : 0x78baff),
      onAccent: WHITE,
      amber: fromHex(0xffc86b),
      red: fromHex(0xff8c86),
      green: fromHex(0x6ee4a8),
      surface: fromHex(0x0e121b),
      sidebar,
      paper: fromHex(0x0f131c),
      raised: fromHex(0x161c29),
      card: withAlpha(silver, ic ? 0.1 : 0.065),
      wash: withAlpha(silver, ic ? 0.14 : 0.065),
      hover: withAlpha(silver, 0.055),
      selection: withAlpha(silver, ic ? 0.22 : 0.125),
      buttonFill: withAlpha(silver, ic ? 0.2 : 0.11),
      rim: ic ? edgeIC : withAlpha(silver, 0.11),
      rule: ic ? edgeIC : withAlpha(silver, 0.13),
      shadow: BLACK,
      veil: withAlpha(BLACK, ic ? 0.7 : 0.55),
      dots,
      hairline: ic ? 1 : 0.5,
      ground,
      radius: { compact: 8, control: 11, card: 14, box: 16, sheet: 20, modal: 24 },
      sheet: {
        edge: ic ? edgeIC : withAlpha(silver, 0.15),
        edgeWidth: ic ? 1 : 0.75,
        shadows: ic ? [] : [shadow(withAlpha(BLACK, 0.55), 24, 12)],
        glass: ic ? null : withAlpha(silver, 0.055),
        edgeOnTop: false,
      },
      objectShadows: ic ? [] : [shadow(withAlpha(BLACK, 0.5), 10, 4)],
      floatingShadows: [
        shadow(withAlpha(BLACK, 0.65), 22, 10),
        shadow(withAlpha(BLACK, 0.35), 2, 1),
      ],
      modalShadows: [
        shadow(withAlpha(BLACK, 0.72), 34, 18),
        shadow(withAlpha(BLACK, 0.35), 3, 2),
      ],
      face,
      toast: {
        fill: fromHex(0x1a2233),
        text: fromHex(0xf0f4fc),
        action: fromHex(0x7cc0ff),
        danger: fromHex(0xff948e),
        done: fromHex(0x72e4aa),
        edge: ic ? edgeIC : withAlpha(silver, 0.14),
      },
      style: CLASSIC_STYLE,
    };
  },
};
