// Comprehensive Vitest suite verifying all 20 themes, WCAG >= 4.5:1 contrast across 4 modes, AccentColour.derive, HomeContrast, ThemeColours, and Look overrides.
import { describe, expect, it } from 'vitest';
import {
  ACCENT_SWATCHES,
  AccentColour,
  APPEARANCE_MOODS,
  BLACK,
  CLASSIC_RADIUS,
  Contrast,
  HomeContrast,
  LOOK_CORNERS_RADIUS,
  STANDARD_LOOK,
  THEMES,
  WHITE,
  askedWindowDark,
  contrastInkOn,
  doneMark,
  eventBlock,
  eventFill,
  eventLookTint,
  eventStands,
  eventTint,
  fixesLookPart,
  forToastInk,
  formatHex,
  fromHex,
  getTheme,
  groundToCss,
  hasThemeFont,
  inkToCssVars,
  inkToDataAttrs,
  isStyleCustomized,
  loudFill,
  onFloodInk,
  parseCssColor,
  parseHex,
  projectDotIndex,
  resolveInk,
  resolveRoleTypography,
  resolveThemeFace,
  rgba,
  rgbaEquals,
  sampleImageExtremes,
  shadowLayerToCss,
  tickDone,
  wearingLook,
  type LookSettings,
  type ThemeCategory,
  type ThemeColours,
} from '../index';
import { NEUBRUTAL_FILLS } from '../themesStyle';

const EXTREME_ACCENTS = [
  '#FFFF00', // pure yellow
  '#FAFAFA', // near-white
  '#0A0A0A', // near-black
  '#808080', // mid grey
  '#FF0000', // saturated red
  '#FF2A9D', // hot pink (prompt spec)
  '#FF2D95', // hot pink (Swift suite)
  '#88FF00', // neon lime (prompt spec)
  '#C6F21B', // chartreuse lime (Swift suite)
  '#3B0078', // deep purple (prompt spec)
  '#4B1C8C', // deep purple (Swift suite)
] as const;

const HOME_ACCENTS: ReadonlyArray<string | null> = [
  null,
  '#C2410C',
  '#FFFF00',
  '#F5F5F5',
  '#101010',
  '#FF2D95',
  '#7CFC00',
];

const EXPECTED_THEME_IDS = [
  'classic',
  'bento',
  'graphite',
  'amber-glass',
  'noir',
  'editorial',
  'riso',
  'terminal',
  'neubrutal',
  'matcha',
  'nordic',
  'sakura',
  'dusk',
  'parchment',
  'midnight',
  'blueprint',
  'atelier',
  'synthwave',
  'swiss',
  'amber-crt',
] as const;

// ---------------------------------------------------------------------------
// 1. Registry, Metadata, and 8-Dot Contract
// ---------------------------------------------------------------------------

describe('Theme registry & metadata', () => {
  it('registers all 20 themes in canonical order with Classic first and unique IDs/names', () => {
    expect(THEMES).toHaveLength(20);
    expect(THEMES.map((t) => t.id)).toEqual([...EXPECTED_THEME_IDS]);
    expect(new Set(THEMES.map((t) => t.id)).size).toBe(20);
    expect(new Set(THEMES.map((t) => t.name)).size).toBe(20);
    for (const theme of THEMES) {
      expect(theme.summary.length).toBeGreaterThan(0);
      expect(getTheme(theme.id).id).toBe(theme.id);
    }
  });

  it('falls back to Classic for missing or unknown theme IDs', () => {
    expect(getTheme(undefined).id).toBe('classic');
    expect(getTheme(null).id).toBe('classic');
    expect(getTheme('no-such-theme').id).toBe('classic');
  });

  it('populates all 4 ThemeCategory buckets and assigns terminal to minimal', () => {
    const categories: readonly ThemeCategory[] = ['glass', 'editorial', 'retro', 'minimal'];
    for (const cat of categories) {
      expect(THEMES.some((t) => t.category === cat)).toBe(true);
    }
    expect(getTheme('terminal').category).toBe('minimal');
    expect(THEMES.filter((t) => t.alwaysDark).map((t) => t.id)).toEqual([
      'graphite',
      'terminal',
      'midnight',
      'synthwave',
      'amber-crt',
    ]);
  });

  it('gives every theme exactly 8 dots across light/dark and normal/increaseContrast', () => {
    for (const theme of THEMES) {
      for (const osDark of [false, true]) {
        for (const ic of [false, true]) {
          const ink = resolveInk(theme.id, { increaseContrast: ic }, { osDark });
          expect(ink.dots, `${theme.id} dark=${osDark} ic=${ic}`).toHaveLength(8);
          expect(ink.themeID).toBe(theme.id);
        }
      }
    }
  });

  it('hashes project dot indices deterministically via 64-bit FNV-1a and excludes catch-all names', () => {
    for (const catchAll of [
      '',
      '   ',
      'General',
      'misc',
      'Miscellaneous',
      'OTHER',
      'Inbox',
      'none',
      'Uncategorized',
      'uncategorised',
    ]) {
      expect(projectDotIndex(catchAll)).toBeNull();
    }
    const idx1 = projectDotIndex('Campfire');
    const idx2 = projectDotIndex('  campfire  ');
    expect(idx1).not.toBeNull();
    expect(idx1).toBe(idx2);
    expect(idx1!).toBeGreaterThanOrEqual(0);
    expect(idx1!).toBeLessThan(8);
  });
});

// ---------------------------------------------------------------------------
// 2. Classic Exact Value Regression (ThemeTests.swift:107-165)
// ---------------------------------------------------------------------------

describe('Classic theme exact token parity', () => {
  const quantize = (c: { r: number; g: number; b: number; a: number }): number[] =>
    [c.r, c.g, c.b, c.a].map((v) => Math.round(v * 1000));
  const expected = (r: number, g: number, b: number, a = 1): number[] =>
    [r / 255, g / 255, b / 255, a].map((v) => Math.round(v * 1000));

  it('matches Ink.swift Classic Light, Dark, and Increase Contrast values exactly', () => {
    const light = resolveInk('classic', STANDARD_LOOK, { osDark: false });
    expect(quantize(light.primary)).toEqual(expected(0, 0, 0, 0.92));
    expect(quantize(light.secondary)).toEqual(expected(0, 0, 0, 0.72));
    expect(quantize(light.accent)).toEqual(expected(0, 88, 208));
    expect(quantize(light.accentText)).toEqual(expected(0, 88, 208));
    expect(quantize(light.amber)).toEqual(expected(156, 84, 0));
    expect(quantize(light.red)).toEqual(expected(190, 30, 30));
    expect(quantize(light.green)).toEqual(expected(20, 140, 70));
    expect(quantize(light.surface)).toEqual(expected(250, 250, 252));
    expect(quantize(light.sidebar)).toEqual(expected(240, 240, 244));
    expect(quantize(light.paper)).toEqual(expected(255, 255, 255));
    expect(quantize(light.raised)).toEqual(expected(255, 255, 255));
    expect(quantize(light.rim)).toEqual(expected(0, 0, 0, 0.1));
    expect(quantize(light.wash)).toEqual(expected(0, 0, 0, 0.05));
    expect(quantize(light.card)).toEqual(expected(0, 0, 0, 0.05));
    expect(quantize(light.rule)).toEqual(expected(0, 0, 0, 0.12));
    expect(quantize(light.selection)).toEqual(expected(0, 0, 0, 0.085));
    expect(quantize(light.hover)).toEqual(expected(0, 0, 0, 0.03));
    expect(quantize(light.veil)).toEqual(expected(0, 0, 0, 0.06));
    expect(quantize(light.dots[0])).toEqual(expected(0, 112, 224));
    expect(quantize(light.dots[7])).toEqual(expected(0, 130, 190));
    expect(light.ground).toEqual({ kind: 'flat', base: light.sidebar });
    expect(light.radius).toEqual(CLASSIC_RADIUS);
    expect(light.hairline).toBe(0.5);
    expect(light.toast).toBeNull();
    expect(light.objectShadows).toHaveLength(0);
    expect(light.floatingShadows.map((s) => s.radius)).toEqual([18, 2]);
    expect(light.modalShadows.map((s) => s.radius)).toEqual([32, 3]);

    const dark = resolveInk('classic', STANDARD_LOOK, { osDark: true });
    expect(quantize(dark.primary)).toEqual(expected(255, 255, 255, 0.95));
    expect(quantize(dark.secondary)).toEqual(expected(255, 255, 255, 0.72));
    expect(quantize(dark.accent)).toEqual(expected(120, 180, 255));
    expect(quantize(dark.sidebar)).toEqual(expected(21, 21, 23));
    expect(quantize(dark.paper)).toEqual(expected(34, 34, 37));
    expect(quantize(dark.raised)).toEqual(expected(40, 40, 43));
    expect(quantize(dark.selection)).toEqual(expected(255, 255, 255, 0.13));
    expect(quantize(dark.dots[0])).toEqual(expected(100, 170, 255));

    const lightIC = resolveInk('classic', { increaseContrast: true }, { osDark: false });
    expect(quantize(lightIC.primary)).toEqual(expected(0, 0, 0, 1));
    expect(quantize(lightIC.rule)).toEqual(expected(0, 0, 0, 0.45));
    expect(quantize(lightIC.selection)).toEqual(expected(0, 0, 0, 0.16));
    expect(lightIC.hairline).toBe(1);

    const darkIC = resolveInk('classic', { increaseContrast: true }, { osDark: true });
    expect(quantize(darkIC.selection)).toEqual(expected(255, 255, 255, 0.22));
    expect(quantize(darkIC.rim)).toEqual(expected(255, 255, 255, 0.3));
  });
});

// ---------------------------------------------------------------------------
// 3. WCAG 2.1 Contrast Across ALL 20 Themes × Light/Dark × Normal/IC
// ---------------------------------------------------------------------------

describe('WCAG 2.1 contrast across all 20 themes × 4 modes', () => {
  it('matches canonical WCAG 2.1 reference ratios', () => {
    expect(Contrast.ratio(BLACK, WHITE)).toBeCloseTo(21, 2);
    expect(Contrast.ratio(WHITE, WHITE)).toBeCloseTo(1, 3);
    const grey = 0x76 / 255;
    expect(Contrast.ratio(rgba(grey, grey, grey, 1), WHITE)).toBeCloseTo(4.54, 2);
    expect(Contrast.ratio(rgba(0, 0, 0, 0.5), WHITE)).toBeLessThan(4);
  });

  it.each(THEMES.map((t) => [t.id, t.name] as const))(
    '%s (%s) clears >= 4.5:1 on every surface in light, dark, light+IC, and dark+IC',
    (id, name) => {
      for (const osDark of [false, true]) {
        for (const ic of [false, true]) {
          const ink = resolveInk(id, { increaseContrast: ic }, { osDark });
          const pairs = Contrast.pairs(ink);
          expect(pairs.length).toBeGreaterThan(20);
          const failures = pairs.filter((p) => p.ratio < p.minimum);
          expect(
            failures.map((f) => `${f.name}: ${f.ratio.toFixed(2)}:1 < ${f.minimum}`),
            `${name} ${osDark ? 'dark' : 'light'}${ic ? ' + IC' : ''}`
          ).toEqual([]);
        }
      }
    }
  );

  it.each(THEMES.map((t) => t.id))(
    '%s: Increase Contrast never weakens hairline/rule/secondary, flattens wash, disables glass/grain/halftone',
    (id) => {
      for (const osDark of [false, true]) {
        const plain = resolveInk(id, { increaseContrast: false }, { osDark });
        const firm = resolveInk(id, { increaseContrast: true }, { osDark });

        expect(firm.hairline).toBeGreaterThanOrEqual(plain.hairline);
        expect(Contrast.ratio(firm.rule, plain.paper)).toBeGreaterThanOrEqual(
          Contrast.ratio(plain.rule, plain.paper) - 0.001
        );
        expect(Contrast.ratio(firm.secondary, plain.paper)).toBeGreaterThanOrEqual(
          Contrast.ratio(plain.secondary, plain.paper) - 0.01
        );
        expect(firm.ground.kind).toBe('flat');
        expect(firm.sheet.glass).toBeNull();
        expect(firm.style.grain).toBe(0);
        expect(firm.style.halftone).toBe(0);
      }
    }
  );
});

// ---------------------------------------------------------------------------
// 4. AccentColour.derive Extreme Colours Across All 20 Themes × 4 Modes
// ---------------------------------------------------------------------------

describe('AccentColour.derive & extreme colours', () => {
  it('parses and formats 6-digit hex colours only and round-trips through HSL', () => {
    expect(formatHex(parseHex('#FF2D95')!)).toBe('#FF2D95');
    expect(formatHex(parseHex('ff2d95')!)).toBe('#FF2D95');
    expect(parseHex(null)).toBeNull();
    expect(parseHex('#FFF')).toBeNull();
    expect(parseHex('pink')).toBeNull();
    expect(formatHex(rgba(1, 0.5, 0, 1))).toBe('#FF8000');

    for (const hex of EXTREME_ACCENTS) {
      const c = parseHex(hex)!;
      const [h, s, l] = Contrast.rgbToHsl(c);
      const back = Contrast.hslToRgb(h, s, l);
      expect(Math.abs(back.r - c.r)).toBeLessThan(0.002);
      expect(Math.abs(back.g - c.g)).toBeLessThan(0.002);
      expect(Math.abs(back.b - c.b)).toBeLessThan(0.002);
    }
  });

  it('moves only lightness and only as far as required', () => {
    const classic = resolveInk('classic', STANDARD_LOOK, { osDark: false });
    const surfaces = AccentColour.surfaces(classic);

    const deep = parseHex('#4B1C8C')!;
    const kept = AccentColour.derive(deep, surfaces, false, false);
    expect(rgbaEquals(kept.fill, deep)).toBe(true);
    expect(rgbaEquals(kept.text, deep)).toBe(true);
    expect(rgbaEquals(kept.onFill, WHITE)).toBe(true);

    const yellow = parseHex('#FFFF00')!;
    const moved = AccentColour.derive(yellow, surfaces, false, false);
    expect(Math.abs(Contrast.rgbToHsl(moved.fill)[0] - Contrast.rgbToHsl(yellow)[0])).toBeLessThan(0.01);
    expect(Contrast.rgbToHsl(moved.fill)[2]).toBeLessThan(Contrast.rgbToHsl(yellow)[2]);
    expect(rgbaEquals(moved.onFill, BLACK)).toBe(true);
    expect(Contrast.rgbToHsl(moved.text)[2]).toBeLessThan(Contrast.rgbToHsl(moved.fill)[2]);

    const darkInk = resolveInk('classic', STANDARD_LOOK, { osDark: true });
    const lifted = AccentColour.derive(deep, AccentColour.surfaces(darkInk), true, false);
    expect(Contrast.rgbToHsl(lifted.text)[2]).toBeGreaterThan(Contrast.rgbToHsl(deep)[2]);
  });

  it.each(THEMES.map((t) => [t.id, t.name] as const))(
    '%s (%s) passes every contrast floor with extreme picked accents across all 4 modes',
    (id, name) => {
      for (const osDark of [false, true]) {
        for (const ic of [false, true]) {
          const base = resolveInk(id, { increaseContrast: ic }, { osDark });
          const ownHex = formatHex(base.accent);
          const floors = AccentColour.floors(ic);

          for (const hex of [...EXTREME_ACCENTS, ownHex]) {
            const ink = resolveInk(id, { increaseContrast: ic }, { osDark, customAccent: hex });
            const mode = `${name} ${osDark ? 'dark' : 'light'}${ic ? '+IC' : ''} ${hex}`;

            for (const surface of AccentColour.surfaces(ink)) {
              expect(Contrast.ratio(ink.accent, surface), `${mode}: fill`).toBeGreaterThanOrEqual(
                floors.fill - 0.001
              );
              expect(Contrast.ratio(ink.accentText, surface), `${mode}: accentText`).toBeGreaterThanOrEqual(
                floors.text - 0.001
              );
            }
            expect(Contrast.ratio(ink.onAccent, ink.accent), `${mode}: onAccent`).toBeGreaterThanOrEqual(4.5);

            if (ink.toast) {
              expect(
                Contrast.ratio(ink.toast.action, ink.toast.fill),
                `${mode}: toast action`
              ).toBeGreaterThanOrEqual(floors.text - 0.001);
            }

            const failures = Contrast.pairs(ink).filter((p) => p.ratio < p.minimum);
            expect(
              failures.map((f) => `${f.name}: ${f.ratio.toFixed(2)}`),
              `${mode}: full Contrast.pairs`
            ).toEqual([]);

            // Status colours never change with a picked accent
            expect(rgbaEquals(ink.red, base.red)).toBe(true);
            expect(rgbaEquals(ink.amber, base.amber)).toBe(true);
            expect(rgbaEquals(ink.green, base.green)).toBe(true);
          }
        }
      }
    }
  );
});

// ---------------------------------------------------------------------------
// 5. HomeContrast Deep Panel & Picture Veil Verification
// ---------------------------------------------------------------------------

describe('HomeContrast deep panel & picture veil', () => {
  it('holds every Home word and card >= 4.5:1 across all 20 themes × 4 modes × 7 accents', () => {
    const failures: string[] = [];
    for (const theme of THEMES) {
      for (const osDark of [false, true]) {
        for (const ic of [false, true]) {
          for (const accent of HOME_ACCENTS) {
            const ink = resolveInk(theme.id, { increaseContrast: ic }, { osDark, customAccent: accent });
            const look = HomeContrast.make(ink, parseHex(accent));
            for (const pair of HomeContrast.pairs(ink, look)) {
              if (pair.ratio < 4.5) {
                failures.push(
                  `${theme.id} ${osDark ? 'dark' : 'light'}${ic ? '+IC' : ''} ${accent ?? 'own'}: ${pair.name} (${pair.ratio.toFixed(2)})`
                );
              }
            }
          }
        }
      }
    }
    expect(failures).toEqual([]);
  });

  it('thickens veil over white/grey/black pictures and holds >= 4.5:1 on both deepColour and ground panels', () => {
    const pictures = [
      { name: 'white', bright: WHITE, dark: WHITE },
      { name: 'black', bright: BLACK, dark: BLACK },
      { name: 'grey', bright: rgba(0.6, 0.6, 0.6, 1), dark: rgba(0.6, 0.6, 0.6, 1) },
      { name: 'mixed', bright: WHITE, dark: BLACK },
    ] as const;

    for (const id of ['classic', 'bento', 'noir', 'editorial', 'neubrutal', 'synthwave']) {
      for (const osDark of [false, true]) {
        const ink = resolveInk(id, STANDARD_LOOK, { osDark });
        for (const pic of pictures) {
          const look = HomeContrast.make(ink, null, { bright: pic.bright, dark: pic.dark });
          for (const pair of HomeContrast.pairs(ink, look)) {
            expect(pair.ratio, `${id} ${osDark ? 'dark' : 'light'} ${pic.name}: ${pair.name}`).toBeGreaterThanOrEqual(
              4.5
            );
          }
        }
      }
    }

    const classic = resolveInk('classic', STANDARD_LOOK, { osDark: false });
    const whiteLook = HomeContrast.make(classic, null, { bright: WHITE, dark: WHITE });
    const blackLook = HomeContrast.make(classic, null, { bright: BLACK, dark: BLACK });
    expect(whiteLook.veilOpacity).toBeGreaterThan(blackLook.veilOpacity);

    // 24x24 pixel percentile sampler
    const bytes = new Uint8ClampedArray(24 * 24 * 4);
    for (let i = 0; i < 24 * 24; i++) {
      const v = i < 5 ? 0 : i >= 570 ? 255 : 140;
      bytes[i * 4] = v;
      bytes[i * 4 + 1] = v;
      bytes[i * 4 + 2] = v;
      bytes[i * 4 + 3] = 255;
    }
    const extremes = sampleImageExtremes(bytes);
    expect(extremes.bright.r).toBeCloseTo(140 / 255, 2);
    expect(extremes.dark.r).toBeCloseTo(140 / 255, 2);
  });
});

// ---------------------------------------------------------------------------
// 6. Per-Theme Custom Colours & Look Overrides
// ---------------------------------------------------------------------------

describe('ThemeColours & Look overrides', () => {
  it('keeps words readable under awkward per-theme custom colour picks', () => {
    const picks: readonly ThemeColours[] = [
      { panels: '#000000', text: '#000000' },
      { panels: '#FFFFFF', text: '#FFFFFF' },
      { background: '#777777', panels: '#808080', text: '#888888' },
      { background: '#FF00AA', panels: '#FFF000' },
      { panels: '#1B2A3C' },
      { text: '#FF4400' },
    ];
    for (const theme of THEMES) {
      for (const osDark of [false, true]) {
        const key = osDark || theme.alwaysDark ? `${theme.id}.dark` : theme.id;
        for (const colours of picks) {
          const ink = resolveInk(theme.id, STANDARD_LOOK, {
            osDark,
            themeColours: { [key]: colours },
          });
          expect(Contrast.ratio(ink.primary, ink.paper)).toBeGreaterThanOrEqual(4.5);
          expect(Contrast.ratio(ink.secondary, ink.paper)).toBeGreaterThanOrEqual(4.5);
          expect(Contrast.ratio(ink.accentText, ink.paper)).toBeGreaterThanOrEqual(4.5);
          expect(Contrast.ratio(ink.red, ink.paper)).toBeGreaterThanOrEqual(4.5);
          if (!ink.style.flood) {
            expect(Contrast.ratio(ink.primary, ink.ground.base)).toBeGreaterThanOrEqual(4.5);
          }
        }
      }
    }
  });

  it('recolours Riso flood background while holding flood contrast floors', () => {
    for (const hex of ['#0B6B3A', '#F4E04D', '#7A1FA2', '#FFFFFF', '#000000']) {
      const ink = resolveInk('riso', STANDARD_LOOK, {
        osDark: false,
        themeColours: { riso: { background: hex } },
      });
      const flood = ink.style.flood!;
      expect(formatHex(flood.block)).toBe(hex);
      expect(Contrast.ratio(flood.words, flood.block)).toBeGreaterThanOrEqual(4.5);
      expect(Contrast.ratio(flood.accentWords, flood.block)).toBeGreaterThanOrEqual(4.5);
      expect(Contrast.ratio(flood.mark, flood.block)).toBeGreaterThanOrEqual(3);
    }
  });

  it('enforces LookPart locks and preserves WCAG contrast across surface/selection Look combos', () => {
    // Corners locked ONLY for squareShapes themes
    for (const id of ['editorial', 'terminal', 'neubrutal', 'amber-crt']) {
      const ink = resolveInk(id);
      expect(fixesLookPart(ink, 'corners'), id).toBe(true);
      expect(wearingLook(ink, { ...STANDARD_LOOK, corners: 'round' }).radius).toEqual(ink.radius);
    }
    for (const id of ['classic', 'noir', 'blueprint', 'swiss']) {
      const ink = resolveInk(id);
      expect(fixesLookPart(ink, 'corners'), id).toBe(false);
      expect(wearingLook(ink, { ...STANDARD_LOOK, corners: 'round' }).radius).toEqual(
        LOOK_CORNERS_RADIUS.round
      );
    }

    // Surface & selection locked for Riso and Neubrutal
    for (const id of ['riso', 'neubrutal']) {
      const ink = resolveInk(id);
      expect(fixesLookPart(ink, 'surface')).toBe(true);
      expect(fixesLookPart(ink, 'selection')).toBe(true);
    }

    // Always-dark overrides light appearance request
    expect(askedWindowDark(getTheme('graphite'), { appearance: 'light' })).toBe(true);
    expect(askedWindowDark(getTheme('classic'), { appearance: 'system' })).toBeNull();

    // Surface & selection Look overrides hold contrast across all 20 themes
    const combos: readonly Partial<LookSettings>[] = [
      { surface: 'solid' },
      { surface: 'glass' },
      { surface: 'ruled' },
      { selection: 'bar' },
      { selection: 'inverted' },
    ];
    for (const theme of THEMES) {
      for (const osDark of [false, true]) {
        for (const combo of combos) {
          const worn = resolveInk(theme.id, combo, { osDark });
          const failures = Contrast.pairs(worn).filter((p) => p.ratio < p.minimum);
          expect(
            failures.map((f) => `${f.name}: ${f.ratio.toFixed(2)}`),
            `${theme.id} ${osDark ? 'dark' : 'light'} ${JSON.stringify(combo)}`
          ).toEqual([]);
        }
      }
    }

    expect(ACCENT_SWATCHES).toHaveLength(10);
    expect(APPEARANCE_MOODS).toHaveLength(6);
    for (const mood of APPEARANCE_MOODS) {
      expect(getTheme(mood.themeID).id).toBe(mood.themeID);
    }
  });
});

// ---------------------------------------------------------------------------
// 7. Style Theme Structural Invariants & CSS Projection
// ---------------------------------------------------------------------------

describe('Style theme structural invariants & CSS projection', () => {
  it('enforces Noir, Broadsheet, Riso, Neubrutal, and font probe invariants', () => {
    const noir = resolveInk('noir', STANDARD_LOOK, { osDark: true });
    expect(isStyleCustomized(noir.style)).toBe(true);
    expect(noir.style.display.tracking).toBe(0.012);
    expect(resolveRoleTypography(noir, 'title', 700, 'display').letterSpacingPx).toBeCloseTo(
      0.012 * 22 * 1.25,
      4
    );
    expect(noir.style.primary).toBe('dot');
    expect(noir.style.controls).toBe('lined');
    expect(noir.style.selection).toBe('inverted');
    expect(noir.style.cards).toBe('ruled');
    expect(eventFill(noir)).toBe(0);

    const broadsheet = resolveInk('editorial', STANDARD_LOOK, { osDark: false });
    expect(broadsheet.style.printedMarks).toBe(true);
    expect(broadsheet.style.columnRules).toBe(true);
    expect(broadsheet.style.smallCapsLabels).toBe(true);
    expect(broadsheet.style.serifRoles).toEqual(['label']);
    expect(broadsheet.style.halftone).toBe(0.16);

    const riso = resolveInk('riso', STANDARD_LOOK, { osDark: false });
    expect(riso.style.flood).not.toBeNull();
    expect(riso.style.eventInks).not.toBeNull();
    expect(riso.style.duotone).toBe(true);
    expect(riso.sheet.edgeOnTop).toBe(true);
    const flooded = onFloodInk(riso);
    expect(formatHex(flooded.primary)).toBe('#FBF8F1');
    expect(eventBlock(riso, fromHex(0x3478f6), 1)).toEqual(riso.style.eventInks!.first);
    expect(eventBlock(riso, fromHex(0x8e5bd9), 1)).toEqual(riso.style.eventInks!.second);
    expect(eventBlock(riso, fromHex(0x0f9d8f), 1)).toEqual(riso.style.eventInks!.firstScreen);
    expect(eventBlock(riso, fromHex(0x8e5bd9), 0.5)).toEqual(riso.style.eventInks!.secondScreen);

    const neubrutal = resolveInk('neubrutal', STANDARD_LOOK, { osDark: false });
    expect(neubrutal.face.mediumForRegular).toBe(true);
    expect(neubrutal.style.loud).not.toBeNull();
    expect(loudFill(neubrutal, fromHex(0x8850d0))).toEqual(NEUBRUTAL_FILLS[0].colour); // purple -> pink
    expect(loudFill(neubrutal, fromHex(0x008c96))).toEqual(NEUBRUTAL_FILLS[3].colour); // teal -> lime
    expect(loudFill(neubrutal, fromHex(0x0070e0))).toEqual(NEUBRUTAL_FILLS[6].colour); // blue -> blue
    expect(loudFill(neubrutal, fromHex(0x888888))).toEqual(WHITE); // grey -> plain
    const fullTint = eventLookTint(false);
    expect(eventTint(neubrutal, fromHex(0x0070e0), fullTint)).toEqual(NEUBRUTAL_FILLS[6].colour);
    expect(eventStands(neubrutal, fullTint)).toBe(true);
    expect(eventStands(neubrutal, fullTint * 0.5)).toBe(false);

    // Bento font resolution order
    const bento = getTheme('bento');
    expect(hasThemeFont(bento, () => false)).toBe(false);
    expect(resolveThemeFace(bento, (f) => f === 'Satoshi Variable').family).toBe('Satoshi Variable');
    expect(resolveThemeFace(bento, () => true).family).toBe('Satoshi');

    // forToastInk always sets isDark = true (Ink.swift:149)
    expect(forToastInk(noir).isDark).toBe(true);
  });

  it('projects CSS custom properties, data-* hooks, 70%-stop wash gradients, and shadows accurately', () => {
    const bento = resolveInk('bento', STANDARD_LOOK, { osDark: false });
    const vars = inkToCssVars(bento);
    const attrs = inkToDataAttrs(bento);

    expect(vars['--ink-accent']).toBe('#2B7553');
    expect(vars['--radius-sheet']).toBe('24px');
    expect(vars['--font-family']).toContain('Satoshi');
    expect(vars['--space-l']).toBe('16px');
    expect(attrs['data-theme']).toBe('bento');
    expect(attrs['data-glass']).toBe('true');

    const ground = groundToCss(bento.ground);
    expect(ground.backgroundColor).toBe('#F4F2F8');
    expect(ground.backgroundImage).toContain('70%');
    expect(ground.backgroundImage).toContain('radial-gradient');

    // Inset < 0.5 (Neubrutal 0.01 workaround) produces spread 0; inset >= 0.5 produces negative spread
    expect(shadowLayerToCss({ color: BLACK, radius: 0, x: 6, y: 6, inset: 0.01 })).toBe(
      '6px 6px 0px 0px #000000'
    );
    expect(shadowLayerToCss({ color: BLACK, radius: 16, x: 0, y: 14, inset: 10 })).toBe(
      '0px 14px 32px -10px #000000'
    );
  });

  it('derives dark-ground ruled ink for Home deepColour panels & custom pictures (UX-046)', () => {
    for (const id of ['bento', 'matcha', 'sakura', 'nordic', 'amber-glass']) {
      const ink = resolveInk(id, { ...STANDARD_LOOK, surface: 'ruled' }, { osDark: false });
      const look = HomeContrast.make(ink, null);
      const ruled = HomeContrast.ruledInk(ink, look);
      expect(Contrast.ratio(ruled.primary, look.brightest), `${id} primary on brightest`).toBeGreaterThanOrEqual(4.5);
      expect(Contrast.ratio(ruled.secondary, look.brightest), `${id} secondary on brightest`).toBeGreaterThanOrEqual(4.5);
      expect(Contrast.ratio(ruled.accentText, look.brightest), `${id} accentText on brightest`).toBeGreaterThanOrEqual(4.5);

      const picLook = HomeContrast.make(ink, null, { bright: WHITE, dark: BLACK });
      const picRuled = HomeContrast.ruledInk(ink, picLook);
      expect(Contrast.ratio(picRuled.primary, picLook.brightest), `${id} picture primary`).toBeGreaterThanOrEqual(4.5);
      expect(Contrast.ratio(picRuled.secondary, picLook.brightest), `${id} picture secondary`).toBeGreaterThanOrEqual(4.5);
    }

    // Light ground themes (e.g. Broadsheet) keep their standard dark-on-light ruled ink
    const broadsheet = resolveInk('editorial', { ...STANDARD_LOOK, surface: 'ruled' }, { osDark: false });
    const broadsheetLook = HomeContrast.make(broadsheet, null);
    expect(HomeContrast.ruledInk(broadsheet, broadsheetLook)).toBe(broadsheet);
  });

  it('guarantees >= 4.5:1 checkmark ink on tickDone/doneMark across all 20 themes × 4 modes (UX-049)', () => {
    for (const theme of THEMES) {
      for (const osDark of [false, true]) {
        for (const ic of [false, true]) {
          const ink = resolveInk(theme.id, { increaseContrast: ic }, { osDark });
          const tickFill = tickDone(ink);
          const doneFill = doneMark(ink);
          const tickCheck = contrastInkOn(tickFill, ink.paper);
          const doneCheck = contrastInkOn(doneFill, ink.paper);
          expect(
            Contrast.ratio(tickCheck, tickFill, ink.paper),
            `${theme.id} ${osDark ? 'dark' : 'light'}${ic ? '+IC' : ''} tickCheck`
          ).toBeGreaterThanOrEqual(4.5);
          expect(
            Contrast.ratio(doneCheck, doneFill, ink.paper),
            `${theme.id} ${osDark ? 'dark' : 'light'}${ic ? '+IC' : ''} doneCheck`
          ).toBeGreaterThanOrEqual(4.5);
        }
      }
    }

    // Specifically verify Noir Dark produces black checkmarks on white primary fills (never invisible white-on-white)
    const noirDark = resolveInk('noir', STANDARD_LOOK, { osDark: true });
    const noirVars = inkToCssVars(noirDark);
    expect(noirVars['--ink-tick-check']).toBe('#000000');
    expect(noirVars['--ink-done-check']).toBe('#000000');
    expect(parseCssColor('#FFF')).toEqual(WHITE);
    expect(parseCssColor('rgba(0, 0, 0, 0.5)')).toEqual(rgba(0, 0, 0, 0.5));
  });

  it('emits --style-picture-filter CSS variable for Noir, Riso, and Classic themes (UX-050)', () => {
    const noirVars = inkToCssVars(resolveInk('noir', STANDARD_LOOK, { osDark: false }));
    const risoVars = inkToCssVars(resolveInk('riso', STANDARD_LOOK, { osDark: false }));
    const classicVars = inkToCssVars(resolveInk('classic', STANDARD_LOOK, { osDark: false }));

    expect(noirVars['--style-picture-filter']).toBe('grayscale(1) contrast(1.35)');
    expect(risoVars['--style-picture-filter']).toBe('url(#woozy-duotone-filter)');
    expect(classicVars['--style-picture-filter']).toBe('none');
  });

  it('prefers white onFill when ratio(WHITE, fill) >= 4.5 (AccentColour.swift parity), clears glass on custom panels (ThemeColours.swift parity), and rescues transparent cards under solid/glass Look (Theme.swift parity)', () => {
    // 1. AccentColour.swift:65-66 — crimson/red and royal blue get crisp white labels on filled controls
    const classicLight = resolveInk('classic', STANDARD_LOOK, { osDark: false });
    const surfaces = AccentColour.surfaces(classicLight);
    for (const hex of ['#C82838', '#2570E6', '#6B21A8']) {
      const derived = AccentColour.derive(parseHex(hex)!, surfaces, false, false);
      expect(Contrast.ratio(WHITE, derived.fill)).toBeGreaterThanOrEqual(4.5);
      expect(rgbaEquals(derived.onFill, WHITE), `${hex} should prefer WHITE onFill`).toBe(true);
    }

    // 2. ThemeColours.swift:130-135 — custom panel colour on frosted glass clears sheet.glass so dark panel + light glass never collide
    const bentoCustom = resolveInk('bento', STANDARD_LOOK, {
      osDark: false,
      themeColours: { bento: { panels: '#141414' } },
    });
    expect(bentoCustom.sheet.glass).toBeNull();
    const bentoCustomFailures = Contrast.pairs(bentoCustom).filter((p) => p.ratio < p.minimum);
    expect(bentoCustomFailures).toEqual([]);

    // 3. Theme.swift:298,301 — transparent cards (Noir/Editorial/Atelier) fall back to ink.wash when switched to solid or glass
    for (const id of ['noir', 'editorial', 'atelier'] as const) {
      for (const surface of ['solid', 'glass'] as const) {
        const worn = resolveInk(id, { ...STANDARD_LOOK, surface }, { osDark: false });
        expect(worn.card.a, `${id} + ${surface} card alpha`).toBeGreaterThan(0.01);
        const wornFailures = Contrast.pairs(worn).filter((p) => p.ratio < p.minimum);
        expect(wornFailures, `${id} + ${surface} contrast`).toEqual([]);
      }
    }

    // 4. Optical Segoe UI Variable Display for Classic display role + focus-ring & soft semantic tint CSS tokens
    const displayTypo = resolveRoleTypography(classicLight, 'title', 600, 'display');
    expect(displayTypo.fontFamily).toContain('Segoe UI Variable Display');
    const bodyTypo = resolveRoleTypography(classicLight, 'body', 400, 'body');
    expect(bodyTypo.fontFamily).toContain('Segoe UI Variable Text');

    const vars = inkToCssVars(classicLight);
    expect(vars['--ink-focus-ring']).toBeTruthy();
    expect(vars['--ink-focus-width']).toBe('2px');
    expect(vars['--ink-accent-soft']).toBeTruthy();
    expect(vars['--ink-green-soft']).toBeTruthy();
    expect(vars['--ink-amber-soft']).toBeTruthy();
    expect(vars['--ink-red-soft']).toBeTruthy();
    expect(vars['--radius-tile']).toBeTruthy();
    expect(vars['--radius-tile-inner']).toBeTruthy();
  });
});
