// React ThemeProvider, useInk/useTheme/useHomeLook hooks, InkScope/FloodPane helpers, and dynamic Riso SVG duotone filter.
import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type CSSProperties,
  type ReactNode,
} from 'react';
import {
  formatHex,
  isThemeColoursEmpty,
  makeHomeLook,
  onFloodInk,
  parseHex,
  rgbaToCss,
  themeColoursKey,
} from './contrast';
import {
  askedWindowDark,
  getFilmGrainTileUri,
  getTheme,
  inkToCssVars,
  inkToDataAttrs,
  resolveInk,
  THEMES,
} from './themes';
import {
  STANDARD_LOOK,
  type AppearanceMood,
  type HomeLook,
  type HomePictureExtremes,
  type LookSettings,
  type MailInk,
  type Theme,
  type ThemeColourRole,
  type ThemeColours,
  type ThemeColoursMap,
} from './types';

// Persistence keys matching AppModel+Theme.swift:6-69 (non-sensitive UI preferences only).
export const STORAGE_KEYS = {
  theme: 'theme',
  accent: 'accent',
  themeColours: 'theme.colours',
  look: 'woozy.look',
} as const;

export interface ThemeContextValue {
  readonly themeId: string;
  readonly theme: Theme;
  readonly themes: readonly Theme[];
  readonly ink: MailInk;
  readonly look: LookSettings;
  readonly customAccent: string | null;
  readonly themeColours: ThemeColoursMap;
  readonly osDark: boolean;
  readonly osIncreaseContrast: boolean;
  readonly reduceMotion: boolean;
  readonly reduceTransparency: boolean;
  readonly askedDark: boolean | null;
  readonly setThemeId: (id: string) => void;
  readonly setLook: (look: LookSettings) => void;
  readonly updateLook: (patch: Partial<LookSettings>) => void;
  readonly resetLook: () => void;
  readonly setCustomAccent: (hex: string | null) => void;
  readonly setThemeColour: (role: ThemeColourRole, hex: string | null, dark?: boolean) => void;
  readonly setThemeColours: (colours: ThemeColoursMap) => void;
  readonly resetThemeColours: (dark?: boolean) => void;
  readonly applyMood: (mood: AppearanceMood) => void;
  readonly matchesMood: (mood: AppearanceMood) => boolean;
}

const DEFAULT_INK = resolveInk('classic', STANDARD_LOOK);

const InkContext = createContext<MailInk>(DEFAULT_INK);
const ThemeContext = createContext<ThemeContextValue | null>(null);

function safeReadStorage(key: string): string | null {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return null;
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

function safeWriteStorage(key: string, value: string | null): void {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    if (value === null) window.localStorage.removeItem(key);
    else window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage quota or sandboxed iframe errors
  }
}

function loadInitialThemeId(fallback: string, persist: boolean): string {
  if (!persist) return getTheme(fallback).id;
  const saved = safeReadStorage(STORAGE_KEYS.theme);
  return getTheme(saved ?? fallback).id;
}

function loadInitialAccent(fallback: string | null, persist: boolean): string | null {
  if (!persist) return fallback ? (parseHex(fallback) ? formatHex(parseHex(fallback)!) : null) : null;
  const saved = safeReadStorage(STORAGE_KEYS.accent);
  const parsed = parseHex(saved ?? fallback);
  return parsed ? formatHex(parsed) : null;
}

function loadInitialThemeColours(fallback: ThemeColoursMap, persist: boolean): ThemeColoursMap {
  if (!persist) return fallback;
  const raw = safeReadStorage(STORAGE_KEYS.themeColours);
  if (!raw) return fallback;
  try {
    const parsed = JSON.parse(raw) as unknown;
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as ThemeColoursMap;
    }
  } catch {
    // Ignore malformed persisted JSON
  }
  return fallback;
}

function loadInitialLook(fallback: LookSettings, persist: boolean): LookSettings {
  if (!persist) return fallback;
  const raw = safeReadStorage(STORAGE_KEYS.look);
  if (!raw) return fallback;
  try {
    const parsed = JSON.parse(raw) as Partial<LookSettings>;
    if (parsed && typeof parsed === 'object') {
      return { ...STANDARD_LOOK, ...fallback, ...parsed };
    }
  } catch {
    // Ignore malformed persisted JSON
  }
  return fallback;
}

function matchMediaSafe(query: string): boolean {
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return false;
  return window.matchMedia(query).matches;
}

export interface ThemeProviderProps {
  readonly children: ReactNode;
  readonly initialThemeId?: string;
  readonly initialLook?: Partial<LookSettings>;
  readonly initialAccent?: string | null;
  readonly initialThemeColours?: ThemeColoursMap;
  /** Controlled theme ID override. */
  readonly themeId?: string;
  /** Controlled LookSettings override. */
  readonly look?: Partial<LookSettings>;
  /** Controlled global accent hex override. */
  readonly customAccent?: string | null;
  /** Controlled per-theme colours map override. */
  readonly themeColours?: ThemeColoursMap;
  /** Force OS dark mode state (useful for tests/snapshots). */
  readonly forceDark?: boolean;
  /** Force Increase Contrast mode regardless of OS setting. */
  readonly forceIncreaseContrast?: boolean;
  /** Persist choices to localStorage (default true). */
  readonly persist?: boolean;
  /** Inject CSS custom properties & data-* attributes onto document.documentElement (default true). */
  readonly injectRoot?: boolean;
  /** Optional callback whenever resolved window dark appearance changes (for Electron/DWM sync). */
  readonly onWindowAppearanceChange?: (dark: boolean | null) => void;
}

export function ThemeProvider({
  children,
  initialThemeId = 'classic',
  initialLook,
  initialAccent = null,
  initialThemeColours = {},
  themeId: controlledThemeId,
  look: controlledLook,
  customAccent: controlledAccent,
  themeColours: controlledThemeColours,
  forceDark,
  forceIncreaseContrast = false,
  persist = true,
  injectRoot = true,
  onWindowAppearanceChange,
}: ThemeProviderProps): React.ReactElement {
  const [internalThemeId, setInternalThemeId] = useState<string>(() =>
    loadInitialThemeId(initialThemeId, persist)
  );
  const [internalLook, setInternalLook] = useState<LookSettings>(() =>
    loadInitialLook({ ...STANDARD_LOOK, ...initialLook }, persist)
  );
  const [internalAccent, setInternalAccent] = useState<string | null>(() =>
    loadInitialAccent(initialAccent, persist)
  );
  const [internalThemeColours, setInternalThemeColours] = useState<ThemeColoursMap>(() =>
    loadInitialThemeColours(initialThemeColours, persist)
  );

  const [osDark, setOsDark] = useState<boolean>(() =>
    forceDark !== undefined ? forceDark : matchMediaSafe('(prefers-color-scheme: dark)')
  );
  const [osForcedColors, setOsForcedColors] = useState<boolean>(() =>
    matchMediaSafe('(forced-colors: active)')
  );
  const [osIncreaseContrast, setOsIncreaseContrast] = useState<boolean>(
    () => matchMediaSafe('(prefers-contrast: more)') || matchMediaSafe('(forced-colors: active)')
  );
  const [reduceMotion, setReduceMotion] = useState<boolean>(() =>
    matchMediaSafe('(prefers-reduced-motion: reduce)')
  );
  const [reduceTransparency, setReduceTransparency] = useState<boolean>(() =>
    matchMediaSafe('(prefers-reduced-transparency: reduce)')
  );
  const [dpr, setDpr] = useState<number>(() =>
    typeof window !== 'undefined' && window.devicePixelRatio ? window.devicePixelRatio : 1
  );

  // Track OS media queries and DPI changes live
  useEffect(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return;

    const mqDark = window.matchMedia('(prefers-color-scheme: dark)');
    const mqContrast = window.matchMedia('(prefers-contrast: more)');
    const mqForced = window.matchMedia('(forced-colors: active)');
    const mqMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    const mqTrans = window.matchMedia('(prefers-reduced-transparency: reduce)');

    const onDark = (): void => setOsDark(forceDark !== undefined ? forceDark : mqDark.matches);
    const onContrast = (): void => {
      setOsForcedColors(mqForced.matches);
      setOsIncreaseContrast(mqContrast.matches || mqForced.matches);
    };
    const onMotion = (): void => setReduceMotion(mqMotion.matches);
    const onTrans = (): void => setReduceTransparency(mqTrans.matches);
    const onResize = (): void => setDpr(window.devicePixelRatio || 1);

    onDark();
    onContrast();
    onMotion();
    onTrans();

    mqDark.addEventListener('change', onDark);
    mqContrast.addEventListener('change', onContrast);
    mqForced.addEventListener('change', onContrast);
    mqMotion.addEventListener('change', onMotion);
    mqTrans.addEventListener('change', onTrans);
    window.addEventListener('resize', onResize);

    return () => {
      mqDark.removeEventListener('change', onDark);
      mqContrast.removeEventListener('change', onContrast);
      mqForced.removeEventListener('change', onContrast);
      mqMotion.removeEventListener('change', onMotion);
      mqTrans.removeEventListener('change', onTrans);
      window.removeEventListener('resize', onResize);
    };
  }, [forceDark]);

  // Sync theme, look (including null resets), accent, and per-theme colours live across Electron windows (UX-017).
  useEffect(() => {
    if (!persist || typeof window === 'undefined') return;
    const onStorage = (event: StorageEvent): void => {
      if (event.key === null) {
        setInternalThemeId(getTheme(initialThemeId).id);
        setInternalLook({ ...STANDARD_LOOK, ...initialLook });
        setInternalAccent(null);
        setInternalThemeColours({});
        return;
      }
      if (event.key === STORAGE_KEYS.theme) {
        setInternalThemeId(getTheme(event.newValue ?? initialThemeId).id);
      } else if (event.key === STORAGE_KEYS.accent) {
        const parsed = parseHex(event.newValue);
        setInternalAccent(parsed ? formatHex(parsed) : null);
      } else if (event.key === STORAGE_KEYS.look) {
        if (event.newValue === null) {
          setInternalLook(STANDARD_LOOK);
        } else {
          try {
            const parsed = JSON.parse(event.newValue) as Partial<LookSettings>;
            if (parsed && typeof parsed === 'object') {
              setInternalLook({ ...STANDARD_LOOK, ...parsed });
            }
          } catch {
            // Ignore malformed JSON
          }
        }
      } else if (event.key === STORAGE_KEYS.themeColours) {
        if (event.newValue === null) {
          setInternalThemeColours({});
        } else {
          try {
            const parsed = JSON.parse(event.newValue) as unknown;
            if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
              setInternalThemeColours(parsed as ThemeColoursMap);
            }
          } catch {
            // Ignore malformed JSON
          }
        }
      }
    };
    window.addEventListener('storage', onStorage);
    return () => window.removeEventListener('storage', onStorage);
  }, [persist, initialThemeId, initialLook]);

  const effectiveThemeId = getTheme(controlledThemeId ?? internalThemeId).id;
  const theme = useMemo(() => getTheme(effectiveThemeId), [effectiveThemeId]);
  const effectiveLook: LookSettings = useMemo(
    () => (controlledLook ? { ...STANDARD_LOOK, ...controlledLook } : internalLook),
    [controlledLook, internalLook]
  );
  const effectiveAccent = controlledAccent !== undefined ? controlledAccent : internalAccent;
  const effectiveThemeColours = controlledThemeColours ?? internalThemeColours;
  const effectiveOsDark = forceDark !== undefined ? forceDark : osDark;

  const isFontInstalled = useCallback((family: string): boolean => {
    if (typeof document === 'undefined' || !document.fonts?.check) return false;
    try {
      return document.fonts.check(`16px "${family}"`);
    } catch {
      return false;
    }
  }, []);

  const ink = useMemo(
    () =>
      resolveInk(effectiveThemeId, effectiveLook, {
        osDark: effectiveOsDark,
        osIncreaseContrast,
        forceIncreaseContrast,
        customAccent: effectiveAccent,
        themeColours: effectiveThemeColours,
        isFontInstalled,
      }),
    [
      effectiveThemeId,
      effectiveLook,
      effectiveOsDark,
      osIncreaseContrast,
      forceIncreaseContrast,
      effectiveAccent,
      effectiveThemeColours,
      isFontInstalled,
    ]
  );

  const askedDark = useMemo(() => askedWindowDark(theme, effectiveLook), [theme, effectiveLook]);

  useEffect(() => {
    onWindowAppearanceChange?.(askedDark);
  }, [askedDark, onWindowAppearanceChange]);

  // Inject CSS custom properties and data-theme-* attributes onto document.documentElement
  useEffect(() => {
    if (!injectRoot || typeof document === 'undefined') return;
    const root = document.documentElement;
    const cssVars = inkToCssVars(ink);
    const dataAttrs = inkToDataAttrs(ink);

    for (const [key, value] of Object.entries(cssVars)) {
      root.style.setProperty(key, value);
    }
    root.style.setProperty('--dpr', String(dpr));
    root.style.setProperty('--style-grain-tile', getFilmGrainTileUri());
    root.style.colorScheme = ink.isDark ? 'dark' : 'light';

    for (const [attr, value] of Object.entries(dataAttrs)) {
      root.setAttribute(attr, value);
    }
    root.setAttribute('data-reduce-motion', reduceMotion ? 'true' : 'false');
    root.setAttribute('data-reduce-transparency', reduceTransparency ? 'true' : 'false');
    root.setAttribute('data-forced-colors', osForcedColors ? 'true' : 'false');
  }, [injectRoot, ink, dpr, reduceMotion, reduceTransparency, osForcedColors]);

  const setThemeId = useCallback(
    (id: string) => {
      const resolved = getTheme(id).id;
      setInternalThemeId(resolved);
      if (persist) safeWriteStorage(STORAGE_KEYS.theme, resolved);
    },
    [persist]
  );

  const setLook = useCallback(
    (next: LookSettings) => {
      setInternalLook(next);
      if (persist) safeWriteStorage(STORAGE_KEYS.look, JSON.stringify(next));
    },
    [persist]
  );

  const updateLook = useCallback(
    (patch: Partial<LookSettings>) => {
      setInternalLook((prev) => {
        const next: LookSettings = { ...prev, ...patch };
        if (persist) safeWriteStorage(STORAGE_KEYS.look, JSON.stringify(next));
        return next;
      });
    },
    [persist]
  );

  const resetLook = useCallback(() => {
    setInternalLook(STANDARD_LOOK);
    if (persist) safeWriteStorage(STORAGE_KEYS.look, null);
  }, [persist]);

  const setCustomAccent = useCallback(
    (hex: string | null) => {
      const parsed = parseHex(hex);
      const formatted = parsed ? formatHex(parsed) : null;
      setInternalAccent(formatted);
      if (persist) safeWriteStorage(STORAGE_KEYS.accent, formatted);
    },
    [persist]
  );

  const setThemeColour = useCallback(
    (role: ThemeColourRole, hex: string | null, dark?: boolean) => {
      const useDark = dark ?? ink.askedDark;
      const key = themeColoursKey(effectiveThemeId, useDark);
      const parsed = parseHex(hex);
      const formatted = parsed ? formatHex(parsed) : null;
      setInternalThemeColours((prev) => {
        const existing: ThemeColours = prev[key] ?? {};
        const nextEntry: ThemeColours = { ...existing, [role]: formatted };
        const nextMap: ThemeColoursMap = { ...prev };
        if (isThemeColoursEmpty(nextEntry)) {
          delete nextMap[key];
        } else {
          nextMap[key] = nextEntry;
        }
        if (persist) {
          safeWriteStorage(
            STORAGE_KEYS.themeColours,
            Object.keys(nextMap).length > 0 ? JSON.stringify(nextMap) : null
          );
        }
        return nextMap;
      });
    },
    [effectiveThemeId, ink.askedDark, persist]
  );

  const setThemeColours = useCallback(
    (colours: ThemeColoursMap) => {
      const nextMap: ThemeColoursMap = colours && typeof colours === 'object' ? { ...colours } : {};
      setInternalThemeColours(nextMap);
      if (persist) {
        safeWriteStorage(
          STORAGE_KEYS.themeColours,
          Object.keys(nextMap).length > 0 ? JSON.stringify(nextMap) : null
        );
      }
    },
    [persist]
  );

  const resetThemeColours = useCallback(
    (dark?: boolean) => {
      const useDark = dark ?? ink.askedDark;
      const key = themeColoursKey(effectiveThemeId, useDark);
      setInternalThemeColours((prev) => {
        if (!(key in prev)) return prev;
        const nextMap = { ...prev };
        delete nextMap[key];
        if (persist) {
          safeWriteStorage(
            STORAGE_KEYS.themeColours,
            Object.keys(nextMap).length > 0 ? JSON.stringify(nextMap) : null
          );
        }
        return nextMap;
      });
    },
    [effectiveThemeId, ink.askedDark, persist]
  );

  const applyMood = useCallback(
    (mood: AppearanceMood) => {
      setThemeId(mood.themeID);
      setCustomAccent(null);
      updateLook({
        font: mood.font,
        corners: mood.corners,
        surface: mood.surface,
        selection: mood.selection,
        depth: mood.depth,
        dividers: mood.dividers,
      });
    },
    [setThemeId, setCustomAccent, updateLook]
  );

  const matchesMood = useCallback(
    (mood: AppearanceMood): boolean =>
      effectiveThemeId === mood.themeID &&
      effectiveAccent === null &&
      effectiveLook.font === mood.font &&
      effectiveLook.corners === mood.corners &&
      effectiveLook.surface === mood.surface &&
      effectiveLook.selection === mood.selection &&
      effectiveLook.depth === mood.depth &&
      effectiveLook.dividers === mood.dividers,
    [effectiveThemeId, effectiveAccent, effectiveLook]
  );

  const contextValue: ThemeContextValue = useMemo(
    () => ({
      themeId: effectiveThemeId,
      theme,
      themes: THEMES,
      ink,
      look: effectiveLook,
      customAccent: effectiveAccent,
      themeColours: effectiveThemeColours,
      osDark: effectiveOsDark,
      osIncreaseContrast,
      reduceMotion,
      reduceTransparency,
      askedDark,
      setThemeId,
      setLook,
      updateLook,
      resetLook,
      setCustomAccent,
      setThemeColour,
      setThemeColours,
      resetThemeColours,
      applyMood,
      matchesMood,
    }),
    [
      effectiveThemeId,
      theme,
      ink,
      effectiveLook,
      effectiveAccent,
      effectiveThemeColours,
      effectiveOsDark,
      osIncreaseContrast,
      reduceMotion,
      reduceTransparency,
      askedDark,
      setThemeId,
      setLook,
      updateLook,
      resetLook,
      setCustomAccent,
      setThemeColour,
      setThemeColours,
      resetThemeColours,
      applyMood,
      matchesMood,
    ]
  );

  return (
    <ThemeContext.Provider value={contextValue}>
      <InkContext.Provider value={ink}>
        <RisoDuotoneSvgDefs ink={ink} />
        {children}
      </InkContext.Provider>
    </ThemeContext.Provider>
  );
}

/** Read the active MailInk (respects nested InkScope containers like Toast, FloodPane, or Inverted rows). */
export function useInk(): MailInk {
  return useContext(InkContext);
}

/** Read the full ThemeProvider state and actions. */
export function useTheme(): ThemeContextValue {
  const ctx = useContext(ThemeContext);
  if (!ctx) {
    throw new Error('useTheme() must be called inside a <ThemeProvider>.');
  }
  return ctx;
}

/** Compute memoized WCAG-verified HomeLook colours & veil opacity for the active ink. */
export function useHomeLook(picture?: HomePictureExtremes | null): HomeLook {
  const ink = useInk();
  const ctx = useContext(ThemeContext);
  const pickedHex = ctx?.customAccent ?? null;
  return useMemo(() => makeHomeLook(ink, parseHex(pickedHex), picture), [ink, pickedHex, picture]);
}

// ---------------------------------------------------------------------------
// Scoped Ink Containers (Toast, FloodPane, Inverted, PrintedBlock)
// ---------------------------------------------------------------------------

export interface InkScopeProps {
  readonly ink: MailInk;
  readonly children: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Provides a scoped MailInk (e.g., forToastInk, onFloodInk, invertedInk) with matching CSS variables. */
export function InkScope({ ink, children, className, style }: InkScopeProps): React.ReactElement {
  const cssVars = useMemo(() => inkToCssVars(ink), [ink]);
  const dataAttrs = useMemo(() => inkToDataAttrs(ink), [ink]);
  const mergedStyle = useMemo(
    () => ({ ...(cssVars as CSSProperties), ...style }),
    [cssVars, style]
  );
  return (
    <InkContext.Provider value={ink}>
      <div className={className} style={mergedStyle} {...dataAttrs}>
        {children}
      </div>
    </InkContext.Provider>
  );
}

export interface FloodPaneProps {
  readonly children: ReactNode;
  /** False applies only the flood's ink without background fill or grain (mode switch). */
  readonly fill?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/** Prints left panes on window ground as a solid ink flood (Riso) with FilmGrain overlay. */
export function FloodPane({
  children,
  fill = true,
  className,
  style,
}: FloodPaneProps): React.ReactElement {
  const ink = useInk();
  const ctx = useContext(ThemeContext);
  const flood = ink.style.flood;
  if (!flood) {
    return (
      <div className={className} style={style}>
        {children}
      </div>
    );
  }
  const flooded = onFloodInk(ink);
  const showGrain =
    fill &&
    flood.grain > 0 &&
    !ink.increaseContrast &&
    !(ctx?.reduceTransparency ?? false);

  return (
    <InkScope
      ink={flooded}
      className={className ? `woozy-flood-pane ${className}` : 'woozy-flood-pane'}
      style={{
        position: 'relative',
        backgroundColor: fill ? rgbaToCss(flood.block) : undefined,
        color: rgbaToCss(flooded.primary),
        ...style,
      }}
    >
      {children}
      {showGrain && (
        <div
          aria-hidden="true"
          className="woozy-film-grain"
          style={{ opacity: Math.min(1, flood.grain / 0.12) }}
        />
      )}
    </InkScope>
  );
}

// ---------------------------------------------------------------------------
// SVG Filter for Riso Two-Ink Duotone Overprint (ThemeStyle.swift:505-530)
// ---------------------------------------------------------------------------

function RisoDuotoneSvgDefs({ ink }: { readonly ink: MailInk }): React.ReactElement | null {
  if (!ink.style.duotone) return null;

  const paper = rgbaToCss(ink.paper);
  const accent = rgbaToCss(ink.accent);
  const primary = rgbaToCss(ink.primary);
  const blendMode = ink.isDark ? 'normal' : 'multiply';

  // Midtone/shadow plate transfer curves matching DuotonePicture in ThemeStyle.swift:511-529
  const accentSlope = ink.isDark ? 1.3 : -1.1;
  const accentIntercept = ink.isDark ? 0.0 : 1.2;
  const primarySlope = ink.isDark ? 1.8 : -1.8;
  const primaryIntercept = ink.isDark ? -0.5 : 1.5;

  return (
    <svg
      aria-hidden="true"
      width="0"
      height="0"
      style={{ position: 'absolute', width: 0, height: 0, pointerEvents: 'none' }}
    >
      <defs>
        <filter id="woozy-duotone-filter" colorInterpolationFilters="sRGB">
          {/* Grayscale luminance */}
          <feColorMatrix
            type="matrix"
            values="0.2126 0.7152 0.0722 0 0  0.2126 0.7152 0.0722 0 0  0.2126 0.7152 0.0722 0 0  0 0 0 1 0"
            result="gray"
          />
          {/* Paper base */}
          <feFlood floodColor={paper} result="paperFlood" />
          {/* Accent midtone plate alpha */}
          <feComponentTransfer in="gray" result="accentLum">
            <feFuncR type="linear" slope={accentSlope} intercept={accentIntercept} />
            <feFuncG type="linear" slope={accentSlope} intercept={accentIntercept} />
            <feFuncB type="linear" slope={accentSlope} intercept={accentIntercept} />
          </feComponentTransfer>
          <feColorMatrix
            in="accentLum"
            type="matrix"
            values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0.333 0.333 0.334 0 0"
            result="accentMask"
          />
          <feFlood floodColor={accent} result="accentFlood" />
          <feComposite in="accentFlood" in2="accentMask" operator="in" result="accentPlate" />
          <feBlend in="accentPlate" in2="paperFlood" mode={blendMode} result="withAccent" />

          {/* Primary shadow plate alpha */}
          <feComponentTransfer in="gray" result="primaryLum">
            <feFuncR type="linear" slope={primarySlope} intercept={primaryIntercept} />
            <feFuncG type="linear" slope={primarySlope} intercept={primaryIntercept} />
            <feFuncB type="linear" slope={primarySlope} intercept={primaryIntercept} />
          </feComponentTransfer>
          <feColorMatrix
            in="primaryLum"
            type="matrix"
            values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0.333 0.333 0.334 0 0"
            result="primaryMask"
          />
          <feFlood floodColor={primary} result="primaryFlood" />
          <feComposite in="primaryFlood" in2="primaryMask" operator="in" result="primaryPlate" />
          <feBlend in="primaryPlate" in2="withAccent" mode={blendMode} result="duotone" />

          {/* Clip cleanly to original source alpha */}
          <feComposite in="duotone" in2="SourceAlpha" operator="in" />
        </filter>
      </defs>
    </svg>
  );
}
