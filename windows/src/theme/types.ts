// Complete TypeScript design tokens, MailInk, ThemeStyle, LookSettings, and layout constants matching Woozy Mail.

export interface RGBA {
  readonly r: number; // sRGB [0, 1]
  readonly g: number; // sRGB [0, 1]
  readonly b: number; // sRGB [0, 1]
  readonly a: number; // alpha [0, 1]
}

export type ThemeCategory = 'glass' | 'editorial' | 'retro' | 'minimal';

export type FontDesign = 'default' | 'rounded' | 'serif' | 'monospaced';

export type FontWeight = 300 | 400 | 500 | 600 | 700 | 800 | 900;

export type TypeStyle = 'title' | 'body' | 'note' | 'small' | 'tiny';

export type TypeRole = 'display' | 'label' | 'body';

export interface RoleType {
  readonly weight: FontWeight | null;
  readonly scale: number;
  readonly uppercase: boolean;
  readonly tracking: number | null; // ems of drawn base size (null = style default)
  readonly lineSpacing: number | null; // px (null = style default)
}

export type ControlsStyle = 'filled' | 'lined';
export type PrimaryStyle = 'filled' | 'dot';
export type CardsStyle = 'filled' | 'ruled';
export type SelectionStyle = 'wash' | 'inverted' | 'bar';
export type FocusStyle = 'ring' | 'outline';
export type LinksStyle = 'accent' | 'underlinedInk';
export type DotsStyle = 'hues' | 'ink';
export type HomePanelStyle = 'deepColour' | 'ground';

export interface StyleOutline {
  readonly width: number;
  readonly colour: RGBA;
}

export interface StyleHardShadow {
  readonly offset: number;
  readonly colour: RGBA;
}

export interface InkBlock {
  readonly colour: RGBA;
  readonly words: RGBA;
  readonly notes: number;
  readonly edge: RGBA;
}

export interface EventInks {
  readonly first: InkBlock;
  readonly second: InkBlock;
  readonly firstScreen: InkBlock;
  readonly secondScreen: InkBlock;
  readonly firstTint: RGBA;
  readonly secondTint: RGBA;
}

export interface Flood {
  readonly block: RGBA;
  readonly deep: RGBA;
  readonly words: RGBA;
  readonly notes: number;
  readonly mark: RGBA;
  readonly onMark: RGBA;
  readonly accentWords: RGBA;
  readonly red: RGBA;
  readonly amber: RGBA;
  readonly green: RGBA;
  readonly rule: RGBA;
  readonly dots: readonly RGBA[];
  readonly open: InkBlock;
  readonly events: EventInks;
  readonly grain: number;
}

export interface LoudFill {
  readonly colour: RGBA;
  readonly hue: number; // degrees [0, 360)
}

export interface Loud {
  readonly fills: readonly LoudFill[];
  readonly plain: RGBA;
  readonly openRow: RGBA;
  readonly words: RGBA;
  readonly squareMarks: boolean;
}

export interface ThemeStyle {
  readonly display: RoleType;
  readonly label: RoleType;
  readonly body: RoleType;
  readonly controls: ControlsStyle;
  readonly primary: PrimaryStyle;
  readonly cards: CardsStyle;
  readonly rowRules: boolean;
  readonly selection: SelectionStyle;
  readonly focus: FocusStyle;
  readonly iconWeight: FontWeight | null;
  readonly links: LinksStyle;
  readonly greyscale: boolean;
  readonly grain: number;
  readonly dots: DotsStyle;
  readonly homePanel: HomePanelStyle;
  readonly serifRoles: readonly TypeRole[];
  readonly smallCapsLabels: boolean;
  readonly headRule: number;
  readonly homeSpot: boolean;
  readonly halftone: number;
  readonly duotone: boolean;
  readonly knockout: boolean;
  readonly squareShapes: boolean;
  readonly outline: StyleOutline | null;
  readonly hardShadow: StyleHardShadow | null;
  readonly flood: Flood | null;
  readonly openBlock: InkBlock | null;
  readonly eventInks: EventInks | null;
  readonly blockSegments: boolean;
  readonly flatTools: boolean;
  readonly columnRules: boolean;
  readonly printedMarks: boolean;
  readonly loud: Loud | null;
}

export interface TypeFace {
  readonly family: string | null;
  readonly design: FontDesign;
  readonly titleTracking: number;
  readonly boldWeight: FontWeight;
  readonly mediumForRegular: boolean;
  readonly sizeScale: number;
  /** Calibrated Windows fallback stack appended when rendering in WebView2/Chromium. */
  readonly windowsStack: string;
}

export interface ThemeFont {
  readonly families: readonly string[];
  readonly fallback: FontDesign;
  readonly howToGet: string;
  readonly style: Omit<TypeFace, 'family' | 'design' | 'sizeScale'>;
}

export interface RadiusScale {
  readonly compact: number;
  readonly control: number;
  readonly card: number;
  readonly box: number;
  readonly sheet: number;
  readonly modal: number;
}

export interface ShadowLayer {
  readonly color: RGBA;
  readonly radius: number;
  readonly x: number;
  readonly y: number;
  readonly inset: number;
}

export interface SheetLook {
  readonly edge: RGBA;
  readonly edgeWidth: number;
  readonly shadows: readonly ShadowLayer[];
  readonly glass: RGBA | null;
  readonly edgeOnTop: boolean;
}

export interface ToastColours {
  readonly fill: RGBA;
  readonly text: RGBA;
  readonly action: RGBA;
  readonly danger: RGBA;
  readonly done: RGBA;
  readonly edge: RGBA;
}

export interface WashStop {
  readonly color: RGBA;
  readonly center: { readonly x: number; readonly y: number };
  readonly size: { readonly width: number; readonly height: number };
}

export type GroundSpec =
  | { readonly kind: 'flat'; readonly base: RGBA }
  | { readonly kind: 'wash'; readonly base: RGBA; readonly stops: readonly WashStop[] };

export interface MailInk {
  readonly isDark: boolean;
  readonly increaseContrast: boolean;
  readonly themeID: string;
  readonly askedDark: boolean;
  readonly primary: RGBA;
  readonly secondary: RGBA;
  readonly accent: RGBA;
  readonly accentText: RGBA;
  readonly onAccent: RGBA;
  readonly amber: RGBA;
  readonly red: RGBA;
  readonly green: RGBA;
  readonly surface: RGBA;
  readonly sidebar: RGBA;
  readonly paper: RGBA;
  readonly raised: RGBA;
  readonly card: RGBA;
  readonly wash: RGBA;
  readonly hover: RGBA;
  readonly selection: RGBA;
  readonly buttonFill: RGBA;
  readonly rim: RGBA;
  readonly rule: RGBA;
  readonly shadow: RGBA;
  readonly veil: RGBA;
  readonly dots: readonly RGBA[];
  readonly hairline: number;
  readonly ground: GroundSpec;
  readonly radius: RadiusScale;
  readonly sheet: SheetLook;
  readonly objectShadows: readonly ShadowLayer[];
  readonly floatingShadows: readonly ShadowLayer[];
  readonly modalShadows: readonly ShadowLayer[];
  readonly face: TypeFace;
  readonly toast: ToastColours | null;
  readonly style: ThemeStyle;
}

export interface Theme {
  readonly id: string;
  readonly name: string;
  readonly summary: string;
  readonly font: ThemeFont | null;
  readonly alwaysDark: boolean;
  readonly category: ThemeCategory;
  readonly makeInk: (dark: boolean, increaseContrast: boolean, face: TypeFace) => MailInk;
}

export type ThemeColourRole = 'background' | 'panels' | 'text' | 'accent';

export interface ThemeColours {
  readonly background?: string | null;
  readonly panels?: string | null;
  readonly text?: string | null;
  readonly accent?: string | null;
}

export type ThemeColoursMap = Record<string, ThemeColours>;

export type LookAppearance = 'system' | 'light' | 'dark';
export type LookFont = 'theme' | 'system' | 'rounded' | 'serif' | 'mono';
export type LookTextSize = 'small' | 'standard' | 'large' | 'larger';
export type LookCorners = 'theme' | 'square' | 'soft' | 'round';
export type LookSurface = 'theme' | 'solid' | 'glass' | 'ruled';
export type LookSelection = 'theme' | 'wash' | 'bar' | 'inverted';
export type LookDepth = 'theme' | 'flat' | 'soft' | 'elevated';
export type LookDividers = 'theme' | 'shown' | 'hidden';
export type LookPart = 'appearance' | 'corners' | 'surface' | 'selection';

export interface LookSettings {
  readonly appearance: LookAppearance;
  readonly font: LookFont;
  readonly textSize: LookTextSize;
  readonly corners: LookCorners;
  readonly surface: LookSurface;
  readonly selection: LookSelection;
  readonly depth: LookDepth;
  readonly dividers: LookDividers;
  readonly increaseContrast: boolean;
  /** Optional global custom accent hex "#RRGGBB" (null = theme's own). */
  readonly customAccent?: string | null;
  /** Optional per-theme & per-appearance custom colours keyed by "<id>" / "<id>.dark". */
  readonly themeColours?: ThemeColoursMap;
}

export interface DerivedAccent {
  readonly fill: RGBA;
  readonly onFill: RGBA;
  readonly text: RGBA;
  readonly toastAction: RGBA | null;
}

export interface ContrastPair {
  readonly name: string;
  readonly text: RGBA;
  readonly ground: RGBA;
  readonly under: RGBA;
  readonly minimum: number;
  readonly ratio: number;
}

export interface HomePictureExtremes {
  readonly bright: RGBA;
  readonly dark: RGBA;
}

export interface HomeLook {
  readonly ground: RGBA;
  readonly deep: RGBA;
  readonly darken: number;
  readonly veilOpacity: number;
  readonly brightest: RGBA;
  readonly darkest: RGBA;
  readonly card: RGBA;
  readonly words: RGBA;
  readonly veil: RGBA;
}

export interface AccentSwatch {
  readonly id: string;
  readonly name: string;
  readonly hex: string;
}

export interface AppearanceMood {
  readonly id: string;
  readonly name: string;
  readonly subtitle: string;
  readonly themeID: string;
  readonly swatch: string;
  readonly font: LookFont;
  readonly corners: LookCorners;
  readonly surface: LookSurface;
  readonly selection: LookSelection;
  readonly depth: LookDepth;
  readonly dividers: LookDividers;
}

export type Elevation = 'flat' | 'object' | 'floating' | 'modal';
export type CardTone = 'plain' | 'red' | 'amber' | 'green';
export type DeadlineTone = 'late' | 'soon' | 'plain';
export type ToastTone = 'done' | 'failed' | 'note';

// ---------------------------------------------------------------------------
// Canonical Constants (Ink.swift, Theme.swift, ThemeStyle.swift, ThemePicker.swift)
// ---------------------------------------------------------------------------

export const WINDOWS_FONT_STACKS = {
  system: '"Segoe UI Variable Text", "Segoe UI", system-ui, -apple-system, sans-serif',
  systemDisplay: '"Segoe UI Variable Display", "Segoe UI", system-ui, -apple-system, sans-serif',
  rounded: '"Segoe UI Variable Text", "Nunito", "Arial Rounded MT Bold", ui-rounded, sans-serif',
  serif: '"Georgia", "Cambria", "Times New Roman", serif',
  serifSmallCaps: '"Cambria", "Palatino Linotype", "Georgia", "Times New Roman", serif',
  mono: '"SF Mono", "Menlo", "Cascadia Mono", "Consolas", "Courier New", monospace',
  bento: '"Satoshi", "Satoshi Variable", "Segoe UI Variable Text", "Segoe UI", sans-serif',
  neoGrotesque: '"Helvetica Neue", "Inter", "Segoe UI Variable Display", "Arial", sans-serif',
  editorial: '"Charter", "Georgia", "Cambria", "Times New Roman", serif',
  geometric: '"Avenir Next", "Avenir", "Century Gothic", "Segoe UI Variable Text", "Segoe UI", sans-serif',
  terminal: '"Menlo", "Cascadia Mono", "Consolas", "Courier New", monospace',
  atelier: '"Baskerville", "Georgia", "Cambria", "Palatino Linotype", serif',
} as const;

export const DEFAULT_ROLE_TYPE: RoleType = {
  weight: null,
  scale: 1,
  uppercase: false,
  tracking: null,
  lineSpacing: null,
};

export const CLASSIC_STYLE: ThemeStyle = {
  display: DEFAULT_ROLE_TYPE,
  label: DEFAULT_ROLE_TYPE,
  body: DEFAULT_ROLE_TYPE,
  controls: 'filled',
  primary: 'filled',
  cards: 'filled',
  rowRules: false,
  selection: 'wash',
  focus: 'ring',
  iconWeight: null,
  links: 'accent',
  greyscale: false,
  grain: 0,
  dots: 'hues',
  homePanel: 'deepColour',
  serifRoles: [],
  smallCapsLabels: false,
  headRule: 0,
  homeSpot: false,
  halftone: 0,
  duotone: false,
  knockout: false,
  squareShapes: false,
  outline: null,
  hardShadow: null,
  flood: null,
  openBlock: null,
  eventInks: null,
  blockSegments: false,
  flatTools: false,
  columnRules: false,
  printedMarks: false,
  loud: null,
};

export const CLASSIC_RADIUS: RadiusScale = {
  compact: 7,
  control: 10,
  card: 12,
  box: 14,
  sheet: 16,
  modal: 24,
};

export const SYSTEM_TYPE_FACE: TypeFace = {
  family: null,
  design: 'default',
  titleTracking: -0.2,
  boldWeight: 700,
  mediumForRegular: false,
  sizeScale: 1,
  windowsStack: WINDOWS_FONT_STACKS.system,
};

export const STANDARD_LOOK: LookSettings = {
  appearance: 'system',
  font: 'theme',
  textSize: 'standard',
  corners: 'theme',
  surface: 'theme',
  selection: 'theme',
  depth: 'theme',
  dividers: 'theme',
  increaseContrast: false,
  customAccent: null,
  themeColours: undefined,
};

export const LOOK_TEXT_SIZE_SCALE: Record<LookTextSize, number> = {
  small: 0.92,
  standard: 1.0,
  large: 1.08,
  larger: 1.15,
};

export const LOOK_CORNERS_RADIUS: Record<Exclude<LookCorners, 'theme'>, RadiusScale> = {
  square: { compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0 },
  soft: { compact: 5, control: 7, card: 9, box: 10, sheet: 12, modal: 14 },
  round: { compact: 10, control: 14, card: 18, box: 20, sheet: 24, modal: 26 },
};

export const SPACE = {
  hair: 2,
  xs: 4,
  s: 8,
  m: 12,
  l: 16,
  xl: 24,
  xxl: 32,
} as const;

export const EDGE = {
  box: 10,
  text: 32,
  gutter: 32,
  gutterCompact: 20,
  hang: 12,
  word: 8,
} as const;

export const HEIGHT = {
  compact: 28,
  regular: 36,
} as const;

export const ICON_SIZE = {
  inline: 12,
  control: 14,
  rail: 17,
} as const;

export const STROKE = {
  outline: 1,
  focus: 1.5,
  ring: 2,
  edge: (ink: Pick<MailInk, 'increaseContrast'>): number => (ink.increaseContrast ? 1 : 0.75),
} as const;

export const OPACITY = {
  disabled: 0.4,
} as const;

export const PRESS = {
  scale: 0.96,
} as const;

export const TYPE_SCALE: Record<
  TypeStyle,
  { readonly size: number; readonly lineSpacing: number; readonly tracking: number; readonly defaultRole: TypeRole }
> = {
  title: { size: 22, lineSpacing: 2, tracking: -0.2, defaultRole: 'display' },
  body: { size: 16, lineSpacing: 3, tracking: 0, defaultRole: 'body' },
  note: { size: 14, lineSpacing: 2, tracking: 0, defaultRole: 'body' },
  small: { size: 12, lineSpacing: 1, tracking: 0, defaultRole: 'body' },
  tiny: { size: 11, lineSpacing: 1, tracking: 0, defaultRole: 'body' },
};

export const HOME_TYPE = {
  date: 64,
  dateNarrow: 44,
  figure: 36,
} as const;

export const HOME_SPACE = {
  panel: 40,
  cardGap: 9,
  card: 58,
  barWidth: 2,
  barHeight: 24,
  bullet: 6,
  pillHeight: 20,
  timeColumn: 52,
  todoCircle: 10,
  dateLeading: -0.24,
} as const;

export const NAV_RAIL = {
  width: 68,
  cellWidth: 60,
  cellHeight: 50,
  projectLimit: 6,
} as const;

export const ROOT_LAYOUT = {
  sheetGap: 8,
  titleBarHeight: 32,
  compactBreakpoint: 760,
  bothWidth: 1100,
  wideBreakpoint: 1168,
} as const;

export const ACCENT_SWATCHES: readonly AccentSwatch[] = [
  { id: 'cobalt', name: 'Cobalt', hex: '#2570E6' },
  { id: 'forest', name: 'Forest', hex: '#2C6E46' },
  { id: 'berry', name: 'Berry', hex: '#A8295C' },
  { id: 'sunset', name: 'Sunset', hex: '#D44828' },
  { id: 'iris', name: 'Iris', hex: '#6B4CE6' },
  { id: 'teal', name: 'Teal', hex: '#167A78' },
  { id: 'amber', name: 'Amber', hex: '#D97706' },
  { id: 'crimson', name: 'Crimson', hex: '#C82838' },
  { id: 'plum', name: 'Plum', hex: '#8E3B9E' },
  { id: 'slate', name: 'Slate', hex: '#475569' },
];

export const APPEARANCE_MOODS: readonly AppearanceMood[] = [
  {
    id: 'studio',
    name: 'Clean Studio',
    subtitle: 'Crisp & minimal',
    themeID: 'classic',
    swatch: '#0058D0',
    font: 'system',
    corners: 'soft',
    surface: 'solid',
    selection: 'wash',
    depth: 'soft',
    dividers: 'hidden',
  },
  {
    id: 'botanical',
    name: 'Botanical Glass',
    subtitle: 'Sage frosted calm',
    themeID: 'matcha',
    swatch: '#2C6E46',
    font: 'theme',
    corners: 'round',
    surface: 'glass',
    selection: 'bar',
    depth: 'soft',
    dividers: 'hidden',
  },
  {
    id: 'swiss',
    name: 'Swiss Modern',
    subtitle: 'Bauhaus & signal red',
    themeID: 'swiss',
    swatch: '#CC2416',
    font: 'theme',
    corners: 'theme',
    surface: 'theme',
    selection: 'bar',
    depth: 'theme',
    dividers: 'shown',
  },
  {
    id: 'atelier',
    name: 'Parisian Atelier',
    subtitle: 'Ivory & antique gold',
    themeID: 'atelier',
    swatch: '#825617',
    font: 'theme',
    corners: 'theme',
    surface: 'theme',
    selection: 'bar',
    depth: 'flat',
    dividers: 'shown',
  },
  {
    id: 'reading',
    name: 'Warm Reading',
    subtitle: 'Book paper & serif',
    themeID: 'parchment',
    swatch: '#1A6E6A',
    font: 'serif',
    corners: 'soft',
    surface: 'solid',
    selection: 'bar',
    depth: 'flat',
    dividers: 'shown',
  },
  {
    id: 'synth',
    name: 'Synthwave Neon',
    subtitle: 'Ultraviolet glow',
    themeID: 'synthwave',
    swatch: '#CC22A8',
    font: 'theme',
    corners: 'soft',
    surface: 'glass',
    selection: 'bar',
    depth: 'elevated',
    dividers: 'hidden',
  },
];

export const THEME_CATEGORY_TITLES: Record<ThemeCategory, string> = {
  glass: 'Glass',
  editorial: 'Editorial',
  retro: 'Retro & Bold',
  minimal: 'Clean & Dark',
};
