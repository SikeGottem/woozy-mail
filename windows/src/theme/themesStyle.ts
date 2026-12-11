// The 5 foundational style themes: Noir, Broadsheet (Editorial), Riso, Terminal, and Neubrutal.
import { BLACK, fromHex, rgba, TRANSPARENT, WHITE, withAlpha } from './contrast';
import {
  CLASSIC_STYLE,
  DEFAULT_ROLE_TYPE,
  WINDOWS_FONT_STACKS,
  type EventInks,
  type Flood,
  type LoudFill,
  type RGBA,
  type ShadowLayer,
  type Theme,
} from './types';

function zeroRadii() {
  return { compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0 } as const;
}

// ---------------------------------------------------------------------------
// 5. Noir (NoirTheme.swift)
// ---------------------------------------------------------------------------

export const noirTheme: Theme = {
  id: 'noir',
  name: 'Noir',
  summary: 'Black, hairlines, thin capitals and one red.',
  font: {
    families: ['Helvetica Neue'],
    fallback: 'default',
    howToGet:
      'Noir is drawn in Helvetica Neue, which is not installed on Windows, so it falls back to Segoe UI Variable / Arial.',
    style: {
      titleTracking: 0,
      boldWeight: 500,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.neoGrotesque,
    },
  },
  alwaysDark: false,
  category: 'editorial',
  makeInk(dark, ic, face) {
    const ink = dark ? WHITE : BLACK;
    const ground = dark ? BLACK : WHITE;
    const redFill = dark ? fromHex(0xe3051f) : fromHex(0xd40f26);
    const redWords = dark ? fromHex(0xf5142d) : fromHex(0xc20d21);
    const tones = dark ? [1, 0.78, 0.6, 0.9, 0.7, 0.5, 0.85, 0.65] : [0, 0.3, 0.45, 0.15, 0.35, 0.55, 0.22, 0.4];

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'noir',
      askedDark: dark,
      primary: ink,
      secondary: withAlpha(ink, ic ? 0.82 : 0.64),
      accent: redFill,
      accentText: redWords,
      onAccent: WHITE,
      amber: dark ? fromHex(0xd9b36a) : fromHex(0x76561a),
      red: redWords,
      green: dark ? fromHex(0x8cc09a) : fromHex(0x2b6a3d),
      surface: ground,
      sidebar: ground,
      paper: ground,
      raised: ground,
      card: TRANSPARENT,
      wash: withAlpha(ink, ic ? 0.12 : 0.06),
      hover: withAlpha(ink, 0.06),
      selection: withAlpha(ink, ic ? 0.22 : 0.14),
      buttonFill: withAlpha(ink, ic ? 0.18 : 0.1),
      rim: withAlpha(ink, ic ? 0.7 : 0.28),
      rule: withAlpha(ink, ic ? 0.6 : 0.24),
      shadow: BLACK,
      veil: withAlpha(dark ? BLACK : WHITE, 0.72),
      dots: tones.map((t) => rgba(t, t, t, 1)),
      hairline: ic ? 1 : 0.5,
      ground: { kind: 'flat', base: ground },
      radius: zeroRadii(),
      sheet: {
        edge: withAlpha(ink, ic ? 0.7 : 0.28),
        edgeWidth: ic ? 1 : 0.5,
        shadows: [],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [],
      modalShadows: [],
      face,
      toast: {
        fill: ink,
        text: ground,
        action: ground,
        danger: dark ? fromHex(0xc20d21) : fromHex(0xf5142d),
        done: ground,
        edge: TRANSPARENT,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 300, scale: 1.25, uppercase: true, tracking: 0.012, lineSpacing: 0 },
        label: { weight: 400, scale: 1, uppercase: true, tracking: 0.02, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        controls: 'lined',
        primary: 'dot',
        cards: 'ruled',
        rowRules: true,
        selection: 'inverted',
        focus: 'outline',
        iconWeight: 300,
        links: 'underlinedInk',
        greyscale: true,
        grain: ic ? 0 : 0.07,
        dots: 'ink',
        homePanel: 'ground',
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 6. Broadsheet / Editorial (EditorialTheme.swift)
// ---------------------------------------------------------------------------

export const editorialTheme: Theme = {
  id: 'editorial',
  name: 'Broadsheet',
  summary: 'Black ink on newsprint, set in serif columns.',
  font: {
    families: ['Charter'],
    fallback: 'serif',
    howToGet:
      'Broadsheet is set in Charter; when unavailable on Windows, it uses Georgia and Cambria serif.',
    style: {
      titleTracking: -0.3,
      boldWeight: 700,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.editorial,
    },
  },
  alwaysDark: false,
  category: 'editorial',
  makeInk(dark, ic, face) {
    const ink = dark ? fromHex(0xede6d6) : fromHex(0x141210);
    const paper = dark ? fromHex(0x131210) : fromHex(0xf3efe6);
    const raised = dark ? fromHex(0x1c1a17) : fromHex(0xfaf8f3);
    const red = dark ? fromHex(0xff8a7a) : fromHex(0xb0151b);
    const tones = dark
      ? [0xede6d6, 0xc9c1b1, 0xa69f91, 0xdcd4c4, 0xb7afa0, 0x958e81, 0xd2caba, 0xaea798]
      : [0x141210, 0x46413a, 0x625c53, 0x2d2924, 0x534e46, 0x766f65, 0x3a362f, 0x5a544b];

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'editorial',
      askedDark: dark,
      primary: ink,
      secondary: withAlpha(ink, ic ? 0.86 : 0.72),
      accent: ink,
      accentText: ink,
      onAccent: paper,
      amber: dark ? fromHex(0xd8b46a) : fromHex(0x7a5410),
      red,
      green: dark ? fromHex(0x9cc4a2) : fromHex(0x2f5b3a),
      surface: paper,
      sidebar: paper,
      paper,
      raised,
      card: TRANSPARENT,
      wash: withAlpha(ink, ic ? 0.12 : 0.06),
      hover: withAlpha(ink, 0.045),
      selection: withAlpha(ink, ic ? 0.16 : 0.08),
      buttonFill: withAlpha(ink, ic ? 0.16 : 0.07),
      rim: withAlpha(ink, ic ? 0.8 : 0.55),
      rule: withAlpha(ink, ic ? 0.6 : 0.24),
      shadow: BLACK,
      veil: dark ? withAlpha(BLACK, ic ? 0.5 : 0.4) : fromHex(0x141210, ic ? 0.3 : 0.14),
      dots: tones.map((h) => fromHex(h)),
      hairline: ic ? 1 : 0.5,
      ground: { kind: 'flat', base: paper },
      radius: zeroRadii(),
      sheet: {
        edge: TRANSPARENT,
        edgeWidth: 0,
        shadows: [],
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: [],
      floatingShadows: [],
      modalShadows: [],
      face,
      toast: {
        fill: ink,
        text: paper,
        action: paper,
        danger: dark ? fromHex(0xb0151b) : fromHex(0xff8a7a),
        done: paper,
        edge: TRANSPARENT,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 700, scale: 1.25, uppercase: false, tracking: -0.02, lineSpacing: 0 },
        label: { weight: null, scale: 1, uppercase: false, tracking: 0.02, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        controls: 'lined',
        primary: 'filled',
        cards: 'ruled',
        rowRules: true,
        selection: 'bar',
        focus: 'outline',
        iconWeight: 400,
        links: 'underlinedInk',
        greyscale: true,
        grain: 0,
        dots: 'ink',
        homePanel: 'ground',
        serifRoles: ['label'],
        smallCapsLabels: true,
        headRule: ic ? 3 : 2,
        homeSpot: false,
        halftone: ic ? 0 : 0.16,
        squareShapes: true,
        columnRules: true,
        printedMarks: true,
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 7. Riso (RisoTheme.swift)
// ---------------------------------------------------------------------------

const RISO_CREAM = 0xfbf8f1;
const RISO_BLUE = 0x2337b4;
const RISO_ORANGE = 0xff6c2f;
const RISO_OVERPRINT = 0x231721;

function risoScreen(inkHex: number, share: number, onPaperHex: number): RGBA {
  const i = fromHex(inkHex);
  const p = fromHex(onPaperHex);
  return rgba(p.r + (i.r - p.r) * share, p.g + (i.g - p.g) * share, p.b + (i.b - p.b) * share, 1);
}

function risoDots(dark: boolean, paper: RGBA, blue: RGBA, orange: RGBA): readonly RGBA[] {
  const screens: readonly [number, number][] = [
    [1, 0],
    [1, 0.5],
    [0.6, 0],
    [1, 0.22],
    [0.5, 0.2],
    [0.55, 0.45],
    [0.8, 0.7],
    [0.4, 0],
  ];
  return screens.map(([sb, so]) => {
    const ch = (p: number, b: number, o: number): number => {
      const withBlue = p * (1 - sb) + b * sb;
      return dark ? withBlue * (1 - so * 0.6) + o * so * 0.6 : withBlue * (1 - so + o * so);
    };
    return rgba(ch(paper.r, blue.r, orange.r), ch(paper.g, blue.g, orange.g), ch(paper.b, blue.b, orange.b), 1);
  });
}

function risoFlood(dark: boolean, ic: boolean): Flood {
  const cream = fromHex(RISO_CREAM);
  const orange = fromHex(RISO_ORANGE);
  const overprint = fromHex(RISO_OVERPRINT);
  const block = dark ? fromHex(0x1e2c8e) : fromHex(RISO_BLUE);
  const deep = dark ? fromHex(0x141e66) : fromHex(0x1a2a8c);
  const lightBlue = fromHex(0xa9b8ff);
  const peach = fromHex(0xffbc9e);

  return {
    block,
    deep,
    words: cream,
    notes: ic ? 0.94 : 0.86,
    mark: orange,
    onMark: overprint,
    accentWords: peach,
    red: fromHex(0xffc2d2),
    amber: fromHex(0xffd58a),
    green: fromHex(0xa8efcb),
    rule: withAlpha(cream, ic ? 0.6 : 0.3),
    dots: [0xfbf8f1, 0xffbc9e, 0xa9b8ff, 0xd3daff, 0xc9c4d8, 0xffdccb, 0xff6c2f, 0xe6ebff].map((h) => fromHex(h)),
    open: { colour: orange, words: overprint, notes: 1, edge: TRANSPARENT },
    events: {
      first: { colour: cream, words: fromHex(RISO_BLUE), notes: 1, edge: TRANSPARENT },
      second: { colour: orange, words: overprint, notes: 0.86, edge: TRANSPARENT },
      firstScreen: { colour: deep, words: cream, notes: 1, edge: lightBlue },
      secondScreen: { colour: deep, words: cream, notes: 1, edge: peach },
      firstTint: lightBlue,
      secondTint: peach,
    },
    grain: ic ? 0 : 0.11,
  };
}

function risoEvents(dark: boolean, paper: RGBA, words: RGBA): EventInks {
  const cream = fromHex(RISO_CREAM);
  const blue = fromHex(RISO_BLUE);
  const orange = fromHex(RISO_ORANGE);
  const overprint = fromHex(RISO_OVERPRINT);
  if (dark) {
    const orangeWords = fromHex(0xff8a5c);
    return {
      first: { colour: blue, words: cream, notes: 0.86, edge: TRANSPARENT },
      second: { colour: orange, words: overprint, notes: 0.86, edge: TRANSPARENT },
      firstScreen: { colour: paper, words, notes: 1, edge: fromHex(0x6f7fe0) },
      secondScreen: { colour: paper, words: orangeWords, notes: 1, edge: orange },
      firstTint: fromHex(0x7f8ef0),
      secondTint: orangeWords,
    };
  }
  return {
    first: { colour: blue, words: cream, notes: 0.86, edge: TRANSPARENT },
    second: { colour: orange, words: overprint, notes: 0.86, edge: TRANSPARENT },
    firstScreen: { colour: risoScreen(RISO_BLUE, 0.28, RISO_CREAM), words: blue, notes: 1, edge: TRANSPARENT },
    secondScreen: {
      colour: risoScreen(RISO_ORANGE, 0.3, RISO_CREAM),
      words: overprint,
      notes: 0.86,
      edge: TRANSPARENT,
    },
    firstTint: risoScreen(RISO_BLUE, 0.55, RISO_CREAM),
    secondTint: risoScreen(RISO_ORANGE, 0.75, RISO_CREAM),
  };
}

export const risoTheme: Theme = {
  id: 'riso',
  name: 'Riso',
  summary: 'A two-ink print: floods of blue, orange blocks, paper words.',
  font: {
    families: ['Avenir Next'],
    fallback: 'rounded',
    howToGet:
      'Riso is drawn in Avenir Next, which is not installed on Windows, so it falls back to Century Gothic / Segoe UI Variable.',
    style: {
      titleTracking: -0.1,
      boldWeight: 800,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.geometric,
    },
  },
  alwaysDark: false,
  category: 'retro',
  makeInk(dark, ic, face) {
    const cream = fromHex(RISO_CREAM);
    const blueInk = fromHex(RISO_BLUE);
    const orange = fromHex(RISO_ORANGE);
    const overprint = fromHex(RISO_OVERPRINT);
    const paper = dark ? fromHex(0x161a2e) : cream;
    const groundColour = dark ? fromHex(0x0e1122) : fromHex(0xf1eadb);
    const blue = dark ? fromHex(0xa9b5ff) : blueInk;
    const notes = ic ? 0.92 : 0.84;

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'riso',
      askedDark: dark,
      primary: blue,
      secondary: withAlpha(blue, notes),
      accent: orange,
      accentText: dark ? fromHex(0xff8a5c) : fromHex(0xb8330a),
      onAccent: overprint,
      amber: dark ? fromHex(0xf5b55a) : fromHex(0xb2410a),
      red: dark ? fromHex(0xff8fb4) : fromHex(0xb4124e),
      green: dark ? fromHex(0x6fd6ae) : fromHex(0x1b6b50),
      surface: paper,
      sidebar: groundColour,
      paper,
      raised: paper,
      card: dark ? risoScreen(RISO_BLUE, 0.45, 0x161a2e) : risoScreen(RISO_ORANGE, 0.12, RISO_CREAM),
      wash: dark ? withAlpha(blueInk, ic ? 0.55 : 0.45) : withAlpha(orange, ic ? 0.22 : 0.16),
      hover: withAlpha(blue, dark ? 0.1 : 0.06),
      selection: withAlpha(blue, dark ? (ic ? 0.14 : 0.11) : ic ? 0.16 : 0.12),
      buttonFill: withAlpha(blue, ic ? 0.22 : 0.13),
      rim: withAlpha(blue, ic ? 1 : 0.85),
      rule: withAlpha(blue, ic ? 0.75 : 0.3),
      shadow: BLACK,
      veil: withAlpha(overprint, dark ? 0.62 : 0.5),
      dots: risoDots(dark, paper, blue, orange),
      hairline: ic ? 1 : 0.75,
      ground: { kind: 'flat', base: groundColour },
      radius: { compact: 3, control: 4, card: 4, box: 6, sheet: 6, modal: 8 },
      sheet: {
        edge: dark ? withAlpha(blue, 0.6) : blueInk,
        edgeWidth: ic ? 2 : 1.5,
        shadows: [],
        glass: null,
        edgeOnTop: true,
      },
      objectShadows: [],
      floatingShadows: [],
      modalShadows: [],
      face,
      toast: {
        fill: blueInk,
        text: cream,
        action: fromHex(0xffbc9e),
        danger: fromHex(0xffc2d2),
        done: fromHex(0xa8efcb),
        edge: TRANSPARENT,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 800, scale: 1.0, uppercase: false, tracking: -0.02, lineSpacing: null },
        label: { weight: 700, scale: 0.93, uppercase: false, tracking: 0, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        controls: 'filled',
        primary: 'filled',
        cards: 'filled',
        rowRules: false,
        selection: 'inverted',
        focus: 'ring',
        iconWeight: 600,
        links: 'accent',
        greyscale: false,
        grain: ic ? 0 : 0.09,
        dots: 'hues',
        homePanel: 'ground',
        duotone: true,
        knockout: true,
        flood: risoFlood(dark, ic),
        eventInks: risoEvents(dark, paper, blue),
        blockSegments: true,
        flatTools: true,
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 8. Terminal (TerminalTheme.swift) — alwaysDark, category: minimal (Theme.swift:55)
// ---------------------------------------------------------------------------

export const terminalTheme: Theme = {
  id: 'terminal',
  name: 'Terminal',
  summary: 'Green on black in a monospaced face, like a shell window.',
  font: {
    families: ['Menlo'],
    fallback: 'monospaced',
    howToGet:
      'Terminal is drawn in Menlo; on Windows it uses Cascadia Mono or Consolas.',
    style: {
      titleTracking: 0,
      boldWeight: 700,
      mediumForRegular: false,
      windowsStack: WINDOWS_FONT_STACKS.terminal,
    },
  },
  alwaysDark: true,
  category: 'minimal',
  makeInk(_dark, ic, face) {
    const phosphor = fromHex(0x4af678);
    const ink = ic ? WHITE : fromHex(0xcdf8d4);
    const ground = BLACK;
    const paper = fromHex(0x080c09);
    const dots = [0x6ca8ff, 0xd68cff, 0x5fd7d7, 0xe5c07b, 0xff8f70, 0xa8b8ac, 0xff87c8, 0x5fd7af].map((h) =>
      fromHex(h)
    );

    return {
      isDark: true,
      increaseContrast: ic,
      themeID: 'terminal',
      askedDark: true,
      primary: ink,
      secondary: fromHex(ic ? 0xbeebc8 : 0x8fc49b),
      accent: phosphor,
      accentText: phosphor,
      onAccent: BLACK,
      amber: fromHex(0xffc850),
      red: fromHex(0xffa096),
      green: phosphor,
      surface: paper,
      sidebar: ground,
      paper,
      raised: fromHex(0x101811),
      card: fromHex(0x0d130e),
      wash: withAlpha(phosphor, 0.08),
      hover: withAlpha(phosphor, 0.08),
      selection: withAlpha(phosphor, 0.22),
      buttonFill: withAlpha(phosphor, ic ? 0.25 : 0.14),
      rim: withAlpha(phosphor, ic ? 0.7 : 0.35),
      rule: withAlpha(phosphor, ic ? 0.6 : 0.28),
      shadow: BLACK,
      veil: withAlpha(BLACK, 0.7),
      dots,
      hairline: 1,
      ground: { kind: 'flat', base: ground },
      radius: zeroRadii(),
      sheet: {
        edge: withAlpha(phosphor, ic ? 0.7 : 0.3),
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
        fill: fromHex(0xcdf8d4),
        text: BLACK,
        action: fromHex(0x004d1a),
        danger: fromHex(0x8a0000),
        done: fromHex(0x004d1a),
        edge: TRANSPARENT,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 700, scale: 0.92, uppercase: false, tracking: 0, lineSpacing: null },
        label: { weight: 700, scale: 0.88, uppercase: false, tracking: 0, lineSpacing: null },
        body: { weight: null, scale: 0.88, uppercase: false, tracking: 0, lineSpacing: null },
        controls: 'filled',
        primary: 'filled',
        cards: 'ruled',
        rowRules: false,
        selection: 'inverted',
        focus: 'outline',
        iconWeight: 600,
        links: 'accent',
        greyscale: false,
        grain: 0,
        dots: 'hues',
        homePanel: 'ground',
        squareShapes: true,
      },
    };
  },
};

// ---------------------------------------------------------------------------
// 9. Neubrutal (NeubrutalTheme.swift)
// ---------------------------------------------------------------------------

export const NEUBRUTAL_FILLS: readonly LoudFill[] = [
  { colour: fromHex(0xff7ac6), hue: 268 },
  { colour: fromHex(0xff7a5c), hue: 330 },
  { colour: fromHex(0xffa238), hue: 30 },
  { colour: fromHex(0xb8f02e), hue: 182 },
  { colour: fromHex(0x4be3a6), hue: 120 },
  { colour: fromHex(0x38d2f2), hue: 198 },
  { colour: fromHex(0x82a6ff), hue: 212 },
  { colour: fromHex(0xb99cff), hue: 240 },
];

export const NEUBRUTAL_BLOCK_WORDS: RGBA = fromHex(0x111111);

export const neubrutalTheme: Theme = {
  id: 'neubrutal',
  name: 'Neubrutal',
  summary: 'Yellow, thick outlines, hard shadows and flat colour.',
  font: {
    families: ['Avenir Next'],
    fallback: 'default',
    howToGet:
      'Neubrutal is drawn in Avenir Next, which is not installed on Windows, so it uses Century Gothic / Segoe UI Variable.',
    style: {
      titleTracking: -0.3,
      boldWeight: 700,
      mediumForRegular: true,
      windowsStack: WINDOWS_FONT_STACKS.geometric,
    },
  },
  alwaysDark: false,
  category: 'retro',
  makeInk(dark, ic, face) {
    const ink = dark ? fromHex(0xf5efe3) : fromHex(0x111111);
    const ground = dark ? fromHex(0x141414) : fromHex(0xffd93d);
    const paper = dark ? fromHex(0x1f1e1c) : fromHex(0xfffbf0);
    const raised = dark ? fromHex(0x2a2826) : WHITE;
    const block = dark ? fromHex(0xffd23f) : fromHex(0x111111);
    const outlineWidth = ic ? 2.5 : 2;
    const dots = (
      dark
        ? [0x6e9bff, 0xb98cff, 0x2fd0c8, 0x8a8cff, 0x9aa6b4, 0xc9a3c6, 0xff6ec0, 0x4fc8f5]
        : [0x2f6bff, 0x9b5cff, 0x00a6a6, 0x4b4be0, 0x5e6b7a, 0xa0789e, 0xe0389a, 0x12a9e0]
    ).map((h) => fromHex(h));

    const hard = (offset: number): readonly ShadowLayer[] => [
      { color: block, radius: 0, x: offset, y: offset, inset: 0.01 },
    ];

    return {
      isDark: dark,
      increaseContrast: ic,
      themeID: 'neubrutal',
      askedDark: dark,
      primary: ink,
      secondary: dark ? fromHex(ic ? 0xe2dacb : 0xc9c1b2) : fromHex(ic ? 0x2e2a25 : 0x45403a),
      accent: dark ? fromHex(0xb49bff) : fromHex(0xa685ff),
      accentText: dark ? fromHex(0xc4b0ff) : fromHex(0x5a2fc2),
      onAccent: BLACK,
      amber: dark ? fromHex(0xffc15a) : fromHex(0x7a4300),
      red: dark ? fromHex(0xff8a7a) : fromHex(0xb3150c),
      green: dark ? fromHex(0x6edb8f) : fromHex(0x1c7036),
      surface: paper,
      sidebar: ground,
      paper,
      raised,
      card: dark ? fromHex(0x3b2a80) : fromHex(0x7fe3f5),
      wash: withAlpha(ink, dark ? 0.1 : 0.07),
      hover: withAlpha(ink, dark ? 0.1 : 0.07),
      selection: dark ? fromHex(0x0e4f5c) : fromHex(0xffa238),
      buttonFill: withAlpha(ink, dark ? 0.16 : 0.12),
      rim: ink,
      rule: ink,
      shadow: block,
      veil: dark ? withAlpha(BLACK, 0.7) : withAlpha(WHITE, 0.72),
      dots,
      hairline: ic ? 2 : 1.5,
      ground: { kind: 'flat', base: ground },
      radius: { compact: 2, control: 4, card: 6, box: 6, sheet: 8, modal: 10 },
      sheet: {
        edge: ink,
        edgeWidth: outlineWidth,
        shadows: hard(6),
        glass: null,
        edgeOnTop: false,
      },
      objectShadows: hard(4),
      floatingShadows: hard(6),
      modalShadows: hard(8),
      face,
      toast: {
        fill: fromHex(0xff7ac6),
        text: NEUBRUTAL_BLOCK_WORDS,
        action: NEUBRUTAL_BLOCK_WORDS,
        danger: fromHex(0x6e0a00),
        done: fromHex(0x053016),
        edge: NEUBRUTAL_BLOCK_WORDS,
      },
      style: {
        ...CLASSIC_STYLE,
        display: { weight: 800, scale: 1.12, uppercase: false, tracking: -0.015, lineSpacing: null },
        label: { weight: 600, scale: 1, uppercase: false, tracking: null, lineSpacing: null },
        body: DEFAULT_ROLE_TYPE,
        links: 'underlinedInk',
        homePanel: 'ground',
        squareShapes: true,
        outline: { width: outlineWidth, colour: ink },
        hardShadow: { offset: 4, colour: block },
        loud: {
          fills: NEUBRUTAL_FILLS,
          plain: WHITE,
          openRow: dark ? fromHex(0x6a0e46) : fromHex(0xb8f02e),
          words: NEUBRUTAL_BLOCK_WORDS,
          squareMarks: true,
        },
      },
    };
  },
};
