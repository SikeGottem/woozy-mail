// Barrel export for the Windows window shell chrome (TitleBar and NavRail).
export {
  TitleBar,
  TITLE_BAR_COMPACT_BREAKPOINT,
  TITLE_BAR_HEIGHT,
  CAPTION_BUTTON_WIDTH,
  deriveStatusPill,
} from './TitleBar';
export type { StatusPillInfo, TitleBarAiHealthAlert, TitleBarProps } from './TitleBar';

export { NavRail } from './NavRail';
export type { NavRailProps } from './NavRail';

export { AccountsGlyph, computeRowSurface, SetupGlyph } from './shellChrome';
