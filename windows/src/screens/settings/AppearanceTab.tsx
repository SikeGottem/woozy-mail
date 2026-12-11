// Settings › Appearance tab: live Studio preview, mood presets, all 20 theme tiles with category filters, 100% visual Look & Craft pickers, accent & per-theme colour customizers, and Windows Home background controls.
import React, { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { MailIcon, SwitchToggle, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import {
  choiceMark,
  formatHex,
  isSquareMark,
  isThemeColoursEmpty,
  onFloodInk,
  parseHex,
  rgbaToCss,
  themeColoursKey,
  withAlpha,
} from '../../theme/contrast';
import {
  fixesLookPart,
  groundToCss,
  hasThemeFont,
  resolveInk,
  resolveRoleTypography,
  shadowsToCss,
  THEMES,
} from '../../theme/themes';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import {
  ACCENT_SWATCHES,
  APPEARANCE_MOODS,
  HEIGHT,
  OPACITY,
  SPACE,
  STANDARD_LOOK,
  STROKE,
  THEME_CATEGORY_TITLES,
  WINDOWS_FONT_STACKS,
  type AppearanceMood,
  type LookAppearance,
  type LookCorners,
  type LookDepth,
  type LookDividers,
  type LookFont,
  type LookSelection,
  type LookSurface,
  type LookTextSize,
  type MailInk,
  type Theme,
  type ThemeCategory,
  type ThemeColourRole,
  type ThemeColours,
} from '../../theme/types';
import { DEFAULT_PREFERENCES, type ThemeId } from '../../types/models';
import { ResetRow, SettingRow, SettingsSection } from './SettingsChrome';
import { SettingsCardSection, VisualDisclosureCard } from './SettingsVisualKit';

const HOME_PICTURE_DATA_KEY = 'woozy.homePicture.dataUrl';
const HOME_PICTURE_NAME_KEY = 'woozy.homePicture.name';

const THEME_CATEGORIES: readonly ThemeCategory[] = ['glass', 'editorial', 'retro', 'minimal'];
const COLOUR_ROLES: ReadonlyArray<{ role: ThemeColourRole; title: string }> = [
  { role: 'background', title: 'Background' },
  { role: 'panels', title: 'Panels' },
  { role: 'text', title: 'Text' },
  { role: 'accent', title: 'Accent' },
];

function safeReadKey(key: string): string | null {
  try {
    return typeof window !== 'undefined' ? window.localStorage.getItem(key) : null;
  } catch {
    return null;
  }
}

function safeWriteKey(key: string, value: string | null): void {
  try {
    if (typeof window === 'undefined') return;
    if (value === null) window.localStorage.removeItem(key);
    else window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage quota errors
  }
}

// ---------------------------------------------------------------------------
// Live Studio Preview (AppearanceLivePreview)
// ---------------------------------------------------------------------------

export function AppearanceLivePreview(): React.ReactElement {
  const ink = useInk();
  const { theme } = useTheme();
  const groundCss = groundToCss(ink.ground);
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const smallSemi = resolveRoleTypography(ink, 'small', 600, 'body');

  const outerRadius = Math.max(ink.radius.sheet, 12);
  const innerRadius = Math.max(Math.round(ink.radius.sheet * 0.65), Math.round(ink.radius.card * 0.75));
  const squareDots = isSquareMark(ink);
  const floodInk = ink.style.flood ? onFloodInk(ink) : ink;
  const listBg = ink.style.flood ? rgbaToCss(ink.style.flood.block) : 'transparent';

  const statusSummary = [
    ink.isDark ? 'Dark' : 'Light',
    ink.sheet.glass
      ? 'Frosted glass'
      : ink.style.cards === 'ruled'
        ? 'Crisp ruled'
        : 'Solid paper',
  ].join(' · ');

  const previewRows = [
    { sender: 'Maya Lin', subject: 'Design sync notes', time: '10:24', unread: true, open: true },
    { sender: 'Sam Patel', subject: 'Lunch tomorrow?', time: '9:40', unread: false, open: false },
    { sender: 'Alex Chen', subject: 'Q3 roadmap draft', time: '8:15', unread: true, open: false },
  ];

  return (
    <div
      data-testid="appearance-live-preview"
      aria-label={`Live preview of ${theme.name} theme, ${statusSummary}`}
      style={{
        borderRadius: outerRadius,
        border: `${Math.max(ink.hairline, 0.75)}px solid ${rgbaToCss(ink.rule)}`,
        overflow: 'hidden',
      }}
    >
      {/* Header strip */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          paddingLeft: SPACE.m,
          paddingRight: SPACE.m,
          paddingTop: SPACE.s,
          paddingBottom: SPACE.s,
          backgroundColor: rgbaToCss(withAlpha(ink.paper, ink.sheet.glass ? 0.45 : 0.65)),
          borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        }}
      >
        <span
          style={{
            fontFamily: noteSemi.fontFamily,
            fontSize: noteSemi.fontSizePx,
            fontWeight: noteSemi.fontWeight,
            color: rgbaToCss(ink.primary),
          }}
        >
          {theme.name}
        </span>
        <span
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {statusSummary}
        </span>
        <div style={{ flex: 1 }} />
        <div aria-hidden="true" style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
          {ink.dots.slice(0, 8).map((dot, i) => (
            <span
              key={i}
              style={{
                display: 'inline-block',
                width: 7,
                height: 7,
                borderRadius: squareDots ? 0 : '9999px',
                backgroundColor: rgbaToCss(dot),
              }}
            />
          ))}
        </div>
      </div>

      {/* Live two-pane miniature workspace */}
      <div
        style={{
          display: 'flex',
          alignItems: 'stretch',
          gap: SPACE.s,
          height: 150,
          backgroundColor: groundCss.backgroundColor,
          backgroundImage: groundCss.backgroundImage,
        }}
      >
        {/* Mini mail list */}
        <div
          style={{
            width: 178,
            flexShrink: 0,
            padding: 6,
            backgroundColor: listBg,
            display: 'flex',
            flexDirection: 'column',
            gap: ink.style.rowRules ? 0 : 4,
          }}
        >
          {previewRows.map((row) => {
            const openBlock = row.open && floodInk.style.openBlock;
            const inverted = row.open && floodInk.style.selection === 'inverted' && !openBlock;
            const barSelection = row.open && floodInk.style.selection === 'bar';
            const rowBg = openBlock
              ? rgbaToCss(openBlock.colour)
              : inverted
                ? rgbaToCss(floodInk.primary)
                : row.open
                  ? barSelection
                    ? rgbaToCss(floodInk.selection)
                    : rgbaToCss(floodInk.paper)
                  : 'transparent';
            const rowFg = openBlock
              ? rgbaToCss(openBlock.words)
              : inverted
                ? rgbaToCss(floodInk.paper)
                : rgbaToCss(floodInk.primary);
            const rowSub = openBlock
              ? rgbaToCss(withAlpha(openBlock.words, openBlock.notes))
              : inverted
                ? rgbaToCss(withAlpha(floodInk.paper, 0.78))
                : rgbaToCss(floodInk.secondary);

            return (
              <div
                key={row.sender}
                style={{
                  position: 'relative',
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 6,
                  paddingLeft: 8,
                  paddingRight: 8,
                  paddingTop: 5,
                  paddingBottom: 5,
                  borderRadius: ink.style.rowRules ? 0 : Math.min(ink.radius.control, 8),
                  backgroundColor: rowBg,
                  borderBottom: ink.style.rowRules
                    ? `var(--ink-hairline) solid ${rgbaToCss(floodInk.rule)}`
                    : undefined,
                }}
              >
                {barSelection && (
                  <span
                    aria-hidden="true"
                    style={{
                      position: 'absolute',
                      left: 2,
                      top: 5,
                      bottom: 5,
                      width: 2.5,
                      borderRadius: squareDots ? 0 : 9999,
                      backgroundColor: rgbaToCss(floodInk.accent),
                    }}
                  />
                )}
                <span
                  aria-hidden="true"
                  style={{
                    width: 6,
                    height: 6,
                    marginTop: 4,
                    borderRadius: squareDots ? 0 : '9999px',
                    backgroundColor: row.unread
                      ? inverted
                        ? rgbaToCss(floodInk.paper)
                        : rgbaToCss(floodInk.accent)
                      : 'transparent',
                    flexShrink: 0,
                  }}
                />
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div style={{ display: 'flex', alignItems: 'baseline', gap: 4 }}>
                    <span
                      style={{
                        flex: 1,
                        fontFamily: smallSemi.fontFamily,
                        fontSize: Math.min(11.5, smallSemi.fontSizePx),
                        fontWeight: row.unread ? 600 : 400,
                        color: rowFg,
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        whiteSpace: 'nowrap',
                      }}
                    >
                      {row.sender}
                    </span>
                    <span
                      style={{
                        fontFamily: smallTypo.fontFamily,
                        fontSize: 10.5,
                        color: rowSub,
                      }}
                    >
                      {row.time}
                    </span>
                  </div>
                  <div
                    style={{
                      fontFamily: smallTypo.fontFamily,
                      fontSize: 10.5,
                      color: rowSub,
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                      whiteSpace: 'nowrap',
                    }}
                  >
                    {row.subject}
                  </div>
                </div>
              </div>
            );
          })}
        </div>

        {/* Mini reading & calendar sheet */}
        <div
          style={{
            flex: 1,
            minWidth: 0,
            marginTop: SPACE.s,
            marginBottom: SPACE.s,
            marginRight: SPACE.s,
            padding: SPACE.m,
            borderRadius: innerRadius,
            backgroundColor: ink.sheet.glass ? rgbaToCss(ink.sheet.glass) : rgbaToCss(ink.paper),
            backdropFilter: ink.sheet.glass && !ink.increaseContrast ? 'blur(16px)' : undefined,
            border: `${ink.sheet.edgeWidth}px solid ${rgbaToCss(ink.sheet.edge)}`,
            boxShadow: ink.style.hardShadow
              ? `${ink.style.hardShadow.offset}px ${ink.style.hardShadow.offset}px 0 0 ${rgbaToCss(ink.style.hardShadow.colour)}`
              : shadowsToCss(ink.sheet.shadows),
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.s,
          }}
        >
          <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.xs }}>
            <span
              style={{
                flex: 1,
                fontFamily: noteSemi.fontFamily,
                fontSize: Math.min(13.5, noteSemi.fontSizePx),
                fontWeight: 600,
                color: rgbaToCss(ink.primary),
                overflow: 'hidden',
                textOverflow: 'ellipsis',
                whiteSpace: 'nowrap',
              }}
            >
              Design sync notes
            </span>
            <span
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: 11,
                color: rgbaToCss(ink.secondary),
              }}
            >
              10:24 am
            </span>
          </div>
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: 11.5,
              color: rgbaToCss(ink.secondary),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            Maya Lin · Ready for review before Friday&apos;s launch.
          </span>

          {/* Mini in-flow card */}
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
              paddingLeft: SPACE.s,
              paddingRight: SPACE.s,
              paddingTop: 6,
              paddingBottom: 6,
              borderRadius:
                ink.style.cards === 'ruled' ? 0 : Math.max(Math.round(ink.radius.card * 0.7), 2),
              backgroundColor: ink.style.cards === 'ruled' ? 'transparent' : rgbaToCss(ink.card),
              borderTop:
                ink.style.cards === 'ruled'
                  ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`
                  : ink.style.outline
                    ? `${Math.min(ink.style.outline.width, 1.5)}px solid ${rgbaToCss(ink.style.outline.colour)}`
                    : undefined,
              borderBottom:
                ink.style.cards === 'ruled'
                  ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`
                  : ink.style.outline
                    ? `${Math.min(ink.style.outline.width, 1.5)}px solid ${rgbaToCss(ink.style.outline.colour)}`
                    : undefined,
              borderLeft:
                ink.style.cards !== 'ruled' && ink.style.outline
                  ? `${Math.min(ink.style.outline.width, 1.5)}px solid ${rgbaToCss(ink.style.outline.colour)}`
                  : undefined,
              borderRight:
                ink.style.cards !== 'ruled' && ink.style.outline
                  ? `${Math.min(ink.style.outline.width, 1.5)}px solid ${rgbaToCss(ink.style.outline.colour)}`
                  : undefined,
            }}
          >
            <span
              aria-hidden="true"
              style={{
                width: 3,
                height: 22,
                borderRadius: squareDots ? 0 : 2,
                backgroundColor: rgbaToCss(ink.dots[0] ?? ink.accent),
                flexShrink: 0,
              }}
            />
            <div style={{ flex: 1, minWidth: 0 }}>
              <div
                style={{
                  fontFamily: smallSemi.fontFamily,
                  fontSize: 11.5,
                  fontWeight: 600,
                  color: rgbaToCss(ink.primary),
                }}
              >
                Design Review
              </div>
              <div
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 10.5,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Fri · 2:00 – 2:45 pm
              </div>
            </div>
            <span
              style={{
                paddingLeft: 10,
                paddingRight: 10,
                paddingTop: 3,
                paddingBottom: 3,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.accent),
                color: rgbaToCss(ink.onAccent),
                fontFamily: smallSemi.fontFamily,
                fontSize: 11,
                fontWeight: 600,
                flexShrink: 0,
              }}
            >
              Reply
            </span>
          </div>
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Mood Preset Strip
// ---------------------------------------------------------------------------

export function MoodPresetStrip({
  onSelectMood,
}: {
  readonly onSelectMood: (mood: AppearanceMood) => void;
}): React.ReactElement {
  const ink = useInk();
  const { matchesMood } = useTheme();
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const smallSemi = resolveRoleTypography(ink, 'small', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        gap: SPACE.s,
        paddingTop: 2,
        paddingBottom: 4,
      }}
    >
      {APPEARANCE_MOODS.map((mood) => {
        const active = matchesMood(mood);
        const hovering = hoveredId === mood.id;
        return (
          <button
            key={mood.id}
            type="button"
            aria-pressed={active}
            onClick={() => onSelectMood(mood)}
            onMouseEnter={() => setHoveredId(mood.id)}
            onMouseLeave={() => setHoveredId((prev) => (prev === mood.id ? null : prev))}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: SPACE.s,
              paddingLeft: SPACE.m,
              paddingRight: SPACE.m,
              paddingTop: 7,
              paddingBottom: 7,
              borderRadius: ink.radius.control,
              backgroundColor: rgbaToCss(
                active ? ink.selection : hovering ? ink.hover : ink.wash
              ),
              border: active
                ? `${STROKE.outline}px solid ${rgbaToCss(choiceMark(ink))}`
                : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              cursor: 'pointer',
              flexShrink: 0,
              textAlign: 'left',
              transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
            }}
          >
            <span
              aria-hidden="true"
              style={{
                width: 10,
                height: 10,
                borderRadius: '9999px',
                backgroundColor: mood.swatch,
                border: '0.75px solid rgba(255,255,255,0.45)',
                flexShrink: 0,
              }}
            />
            <span style={{ display: 'flex', flexDirection: 'column', lineHeight: 1.2 }}>
              <span
                style={{
                  fontFamily: smallSemi.fontFamily,
                  fontSize: smallSemi.fontSizePx,
                  fontWeight: active ? 600 : 500,
                  color: rgbaToCss(ink.primary),
                  whiteSpace: 'nowrap',
                }}
              >
                {mood.name}
              </span>
              <span
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 11,
                  color: rgbaToCss(ink.secondary),
                  whiteSpace: 'nowrap',
                }}
              >
                {mood.subtitle}
              </span>
            </span>
          </button>
        );
      })}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Live Miniature Preview Tile for Each of the 20 Themes
// ---------------------------------------------------------------------------

function MiniThemeCanvas({ tileInk }: { readonly tileInk: MailInk }): React.ReactElement {
  const groundCss = groundToCss(tileInk.ground);
  const square = isSquareMark(tileInk);

  if (tileInk.style.cards === 'ruled') {
    return (
      <div
        aria-hidden="true"
        style={{
          position: 'relative',
          width: '100%',
          height: '100%',
          backgroundColor: groundCss.backgroundColor,
          backgroundImage: groundCss.backgroundImage,
          paddingTop: 10,
          paddingLeft: 9,
          paddingRight: 9,
          display: 'flex',
          flexDirection: 'column',
          gap: 3.5,
        }}
      >
        {tileInk.style.headRule > 0 && (
          <div
            style={{
              height: Math.min(tileInk.style.headRule, 1.5),
              backgroundColor: rgbaToCss(tileInk.primary),
            }}
          />
        )}
        <div style={{ width: 52, height: 2, backgroundColor: rgbaToCss(tileInk.primary) }} />
        <div
          style={{
            width: 36,
            height: 2,
            marginLeft: 12,
            backgroundColor: rgbaToCss(tileInk.primary),
          }}
        />
        <div
          style={{
            height: 0.75,
            marginTop: 5,
            backgroundColor: rgbaToCss(tileInk.rule),
          }}
        />
        <div style={{ display: 'flex', alignItems: 'center', gap: 4 }}>
          {tileInk.style.selection === 'bar' && (
            <div style={{ width: 2, height: 9, backgroundColor: rgbaToCss(tileInk.accent) }} />
          )}
          <div style={{ width: 32, height: 2, backgroundColor: rgbaToCss(tileInk.secondary) }} />
        </div>
        <div style={{ height: 0.75, backgroundColor: rgbaToCss(tileInk.rule) }} />
        <div
          style={{
            position: 'absolute',
            right: 8,
            bottom: 8,
            width: 12,
            height: 12,
            borderRadius: square ? 0 : '9999px',
            backgroundColor: rgbaToCss(tileInk.accent),
          }}
        />
      </div>
    );
  }

  const flood = tileInk.style.flood;
  const listInk = flood ? onFloodInk(tileInk) : tileInk;
  const sheetCorner =
    tileInk.radius.sheet === 0 ? 0 : Math.max(Math.round(tileInk.radius.sheet / 2.5), 2);
  const hard = tileInk.style.hardShadow;

  return (
    <div
      aria-hidden="true"
      style={{
        display: 'flex',
        alignItems: 'stretch',
        gap: 6,
        width: '100%',
        height: '100%',
        backgroundColor: groundCss.backgroundColor,
        backgroundImage: groundCss.backgroundImage,
      }}
    >
      {/* Left rail/list mini strip (flooded in Riso!) */}
      <div
        style={{
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between',
          paddingTop: 10,
          paddingBottom: 8,
          paddingLeft: 8,
          paddingRight: flood ? 6 : 0,
          backgroundColor: flood ? rgbaToCss(flood.block) : 'transparent',
        }}
      >
        <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
          <div
            style={{
              width: 22,
              height: 3,
              borderRadius: square ? 0 : 9999,
              backgroundColor: rgbaToCss(listInk.primary),
            }}
          />
          <div
            style={{
              width: 16,
              height: 3,
              borderRadius: square ? 0 : 9999,
              backgroundColor: rgbaToCss(withAlpha(listInk.secondary, 0.7)),
            }}
          />
          <div
            style={{
              width: 19,
              height: 3,
              borderRadius: square ? 0 : 9999,
              backgroundColor: rgbaToCss(withAlpha(listInk.secondary, 0.7)),
            }}
          />
        </div>
        <div style={{ display: 'flex', gap: 2.5 }}>
          {listInk.dots.slice(0, 3).map((d, i) => (
            <span
              key={i}
              style={{
                width: 4,
                height: 4,
                borderRadius: square ? 0 : '9999px',
                backgroundColor: rgbaToCss(d),
              }}
            />
          ))}
        </div>
      </div>

      {/* Right sheet card preview */}
      <div
        style={{
          flex: 1,
          minWidth: 0,
          marginTop: 6,
          marginRight: 6,
          marginBottom: 6,
          padding: 7,
          borderRadius: sheetCorner,
          backgroundColor: tileInk.sheet.glass
            ? rgbaToCss(tileInk.sheet.glass)
            : rgbaToCss(tileInk.paper),
          border: `${Math.min(tileInk.sheet.edgeWidth, 1.5)}px solid ${rgbaToCss(tileInk.sheet.edge)}`,
          boxShadow: hard
            ? `${Math.min(hard.offset, 3)}px ${Math.min(hard.offset, 3)}px 0 0 ${rgbaToCss(hard.colour)}`
            : undefined,
          display: 'flex',
          flexDirection: 'column',
          gap: 4,
        }}
      >
        <div
          style={{
            width: '65%',
            height: 4,
            borderRadius: square ? 0 : 9999,
            backgroundColor: rgbaToCss(tileInk.primary),
          }}
        />
        <div
          style={{
            width: '85%',
            height: 3,
            borderRadius: square ? 0 : 9999,
            backgroundColor: rgbaToCss(withAlpha(tileInk.secondary, 0.7)),
          }}
        />
        <div
          style={{
            height: 13,
            borderRadius: sheetCorner > 0 ? 3 : 0,
            backgroundColor: rgbaToCss(tileInk.card),
            border: tileInk.style.outline
              ? `0.75px solid ${rgbaToCss(tileInk.style.outline.colour)}`
              : undefined,
          }}
        />
        <div
          style={{
            width: 24,
            height: 7,
            borderRadius: sheetCorner > 0 ? 3.5 : 0,
            backgroundColor: rgbaToCss(tileInk.accent),
          }}
        />
      </div>
    </div>
  );
}

interface ThemeTileProps {
  readonly theme: Theme;
  readonly active: boolean;
  readonly tileInk: MailInk;
  readonly onPick: () => void;
}

function ThemeTile({ theme, active, tileInk, onPick }: ThemeTileProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const nameTypo = resolveRoleTypography(ink, 'note', active ? 600 : 400, 'body');

  return (
    <button
      type="button"
      data-testid={`theme-tile-${theme.id}`}
      aria-pressed={active}
      aria-label={`${theme.name} theme`}
      title={theme.summary}
      onClick={onPick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'flex-start',
        gap: SPACE.xs,
        width: '100%',
        padding: 0,
        border: 'none',
        background: 'transparent',
        cursor: 'pointer',
        textAlign: 'left',
      }}
    >
      <div
        style={{
          position: 'relative',
          width: '100%',
          height: 68,
          borderRadius: ink.radius.card,
          overflow: 'hidden',
          border: active
            ? `${STROKE.ring}px solid ${rgbaToCss(choiceMark(ink))}`
            : hovering
              ? `1px solid ${rgbaToCss(ink.secondary)}`
              : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
          transform: hovering ? 'scale(1.02)' : 'scale(1)',
          transition: 'transform 120ms ease-out, border-color 120ms ease-out',
        }}
      >
        <MiniThemeCanvas tileInk={tileInk} />

        {/* Active checkmark badge or Always-Dark moon badge */}
        {active ? (
          <span
            aria-hidden="true"
            style={{
              position: 'absolute',
              top: 6,
              right: 6,
              width: 17,
              height: 17,
              borderRadius: '9999px',
              backgroundColor: rgbaToCss(ink.accent),
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <MailIcon icon="checkmark" size={10} weight={700} color={rgbaToCss(ink.onAccent)} />
          </span>
        ) : theme.alwaysDark ? (
          <span
            aria-hidden="true"
            title="Always dark"
            style={{
              position: 'absolute',
              top: 6,
              right: 6,
              width: 17,
              height: 17,
              borderRadius: '9999px',
              backgroundColor: 'rgba(0,0,0,0.52)',
              color: 'rgba(255,255,255,0.88)',
              fontSize: 9,
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            ☾
          </span>
        ) : null}
      </div>

      <span
        style={{
          fontFamily: tileInk.face.windowsStack || nameTypo.fontFamily,
          fontSize: nameTypo.fontSizePx,
          fontWeight: active ? 600 : 400,
          lineHeight: nameTypo.lineHeightCss,
          color: rgbaToCss(ink.primary),
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          whiteSpace: 'nowrap',
          width: '100%',
        }}
      >
        {theme.name}
      </span>
    </button>
  );
}

// ---------------------------------------------------------------------------
// 100% Visual Look & Craft Pickers
// ---------------------------------------------------------------------------

function VisualControlGroup({
  title,
  fixedNote,
  enabled = true,
  children,
}: {
  readonly title: string;
  readonly fixedNote?: string | null;
  readonly enabled?: boolean;
  readonly children: ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
      <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
        <span
          style={{
            fontFamily: noteSemi.fontFamily,
            fontSize: noteSemi.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(enabled ? ink.primary : ink.secondary),
          }}
        >
          {title}
        </span>
        {fixedNote && (
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {fixedNote}
          </span>
        )}
      </div>
      <div
        style={{
          opacity: enabled ? 1 : 0.48,
          pointerEvents: enabled ? undefined : 'none',
        }}
      >
        {children}
      </div>
    </div>
  );
}

function VisualOptionTile({
  label,
  active,
  help,
  onClick,
  graphic,
}: {
  readonly label: string;
  readonly active: boolean;
  readonly help?: string;
  readonly onClick: () => void;
  readonly graphic: ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const smallTypo = resolveRoleTypography(ink, 'small', active ? 600 : 400, 'body');
  const cardRadius = Math.max(Math.round(ink.radius.card * 0.85), 6);
  const wellRadius = Math.max(Math.round(ink.radius.control * 0.8), 4);

  return (
    <button
      type="button"
      aria-pressed={active}
      title={help ?? label}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        flex: 1,
        minWidth: 0,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        gap: 6,
        padding: 6,
        borderRadius: cardRadius,
        backgroundColor: rgbaToCss(
          active
            ? withAlpha(ink.selection, ink.selection.a * 0.85)
            : hovering
              ? ink.hover
              : withAlpha(ink.wash, ink.wash.a * 0.72)
        ),
        border: active
          ? `${STROKE.ring}px solid ${rgbaToCss(choiceMark(ink))}`
          : hovering
            ? `1px solid ${rgbaToCss(withAlpha(ink.secondary, 0.55))}`
            : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        cursor: 'pointer',
        transform: hovering ? 'scale(1.015)' : 'scale(1)',
        transition: 'transform 120ms ease-out, background-color 120ms ease-out, border-color 120ms ease-out',
      }}
    >
      <div
        style={{
          position: 'relative',
          width: '100%',
          height: 52,
          borderRadius: wellRadius,
          overflow: 'hidden',
          backgroundColor: rgbaToCss(withAlpha(ink.ground.base, ink.isDark ? 0.85 : 0.72)),
          border: `var(--ink-hairline) solid ${rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.7))}`,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
        }}
      >
        {graphic}
        {active && (
          <span
            aria-hidden="true"
            style={{
              position: 'absolute',
              top: 4,
              right: 4,
              width: 15,
              height: 15,
              borderRadius: '9999px',
              backgroundColor: rgbaToCss(ink.accent),
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <MailIcon icon="checkmark" size={9} weight={700} color={rgbaToCss(ink.onAccent)} />
          </span>
        )}
      </div>

      <span
        style={{
          fontFamily: smallTypo.fontFamily,
          fontSize: smallTypo.fontSizePx,
          fontWeight: active ? 600 : 400,
          color: rgbaToCss(active ? ink.primary : ink.secondary),
          whiteSpace: 'nowrap',
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          maxWidth: '100%',
        }}
      >
        {label}
      </span>
    </button>
  );
}

function ThemeDefaultGraphic(): React.ReactElement {
  const ink = useInk();
  return (
    <div
      aria-hidden="true"
      style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 5 }}
    >
      <span style={{ fontSize: 13, color: rgbaToCss(ink.accentText), lineHeight: 1 }}>✦</span>
      <div style={{ display: 'flex', gap: 3 }}>
        {ink.dots.slice(0, 3).map((d, i) => (
          <span
            key={i}
            style={{
              width: 5,
              height: 5,
              borderRadius: '9999px',
              backgroundColor: rgbaToCss(d),
            }}
          />
        ))}
      </div>
    </div>
  );
}

function MiniWindowGraphic({
  bg,
  sheet,
  line,
  accent,
}: {
  readonly bg: string;
  readonly sheet: string;
  readonly line: string;
  readonly accent: string;
}): React.ReactElement {
  return (
    <div
      aria-hidden="true"
      style={{
        display: 'flex',
        gap: 5,
        width: '100%',
        height: '100%',
        backgroundColor: bg,
        padding: 5,
      }}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: 3, paddingTop: 2, paddingLeft: 2 }}>
        <div style={{ display: 'flex', gap: 2 }}>
          <span style={{ width: 4, height: 4, borderRadius: '9999px', backgroundColor: '#FF5F56' }} />
          <span style={{ width: 4, height: 4, borderRadius: '9999px', backgroundColor: '#FFBD2E' }} />
          <span style={{ width: 4, height: 4, borderRadius: '9999px', backgroundColor: '#27C93F' }} />
        </div>
        <span style={{ width: 16, height: 2.5, borderRadius: 99, backgroundColor: line, opacity: 0.65, marginTop: 2 }} />
        <span style={{ width: 12, height: 2.5, borderRadius: 99, backgroundColor: line, opacity: 0.3 }} />
      </div>
      <div
        style={{
          flex: 1,
          borderRadius: 4,
          backgroundColor: sheet,
          padding: 5,
          display: 'flex',
          flexDirection: 'column',
          gap: 4,
        }}
      >
        <span style={{ width: '65%', height: 3, borderRadius: 99, backgroundColor: line, opacity: 0.75 }} />
        <span style={{ width: '88%', height: 2.5, borderRadius: 99, backgroundColor: line, opacity: 0.32 }} />
        <span style={{ width: 18, height: 5, borderRadius: 99, backgroundColor: accent, marginTop: 1 }} />
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Accent Colour & Per-Theme Custom Colour Controls
// ---------------------------------------------------------------------------

export function AccentPickerSection({
  onSelectAccent,
}: {
  readonly onSelectAccent: (hex: string | null) => void;
}): React.ReactElement {
  const ink = useInk();
  const { theme, customAccent } = useTheme();
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const currentHex = (customAccent ?? formatHex(ink.accent)).toUpperCase();
  const pickerValue = parseHex(customAccent) ? currentHex : formatHex(ink.accent);

  return (
    <div
      id="settings-accent-row"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        padding: SPACE.m,
        borderRadius: Math.max(ink.radius.card, 8),
        backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.75)),
        border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <span
        style={{
          fontFamily: smallTypo.fontFamily,
          fontSize: smallTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
        }}
      >
        One accent colour for every theme, adjusted automatically to stay readable.
      </span>

      {/* 10 curated swatches */}
      <div style={{ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: 7 }}>
        {ACCENT_SWATCHES.map((swatch) => {
          const active = customAccent?.toUpperCase() === swatch.hex.toUpperCase();
          const hovering = hoveredId === swatch.id;
          return (
            <button
              key={swatch.id}
              type="button"
              aria-pressed={active}
              aria-label={`${swatch.name} accent`}
              title={`${swatch.name} (${swatch.hex})`}
              onClick={() => onSelectAccent(swatch.hex)}
              onMouseEnter={() => setHoveredId(swatch.id)}
              onMouseLeave={() => setHoveredId((prev) => (prev === swatch.id ? null : prev))}
              className="woozy-focusable"
              style={{
                position: 'relative',
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                width: 26,
                height: 26,
                padding: 2,
                borderRadius: '9999px',
                backgroundColor: 'transparent',
                border: active
                  ? `${STROKE.outline}px solid ${rgbaToCss(choiceMark(ink))}`
                  : hovering
                    ? `1px solid ${rgbaToCss(withAlpha(ink.secondary, 0.6))}`
                    : '1px solid transparent',
                cursor: 'pointer',
                transform: hovering ? 'scale(1.1)' : 'scale(1)',
                transition: 'transform 120ms ease-out',
              }}
            >
              <span
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  width: 20,
                  height: 20,
                  borderRadius: '9999px',
                  backgroundColor: swatch.hex,
                  border: '0.75px solid rgba(0,0,0,0.14)',
                }}
              >
                {active && <MailIcon icon="checkmark" size={10} weight={700} color="#FFFFFF" />}
              </span>
            </button>
          );
        })}
      </div>

      {/* Native colour wheel + hex pill + reset */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.m,
          minHeight: HEIGHT.compact,
        }}
      >
        <label
          title="Pick any custom accent colour"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.s,
            cursor: 'pointer',
          }}
        >
          <input
            type="color"
            aria-label="Custom accent colour wheel"
            value={pickerValue}
            onChange={(e) => onSelectAccent(e.target.value.toUpperCase())}
            style={{
              width: 26,
              height: 26,
              padding: 0,
              border: `1px solid ${rgbaToCss(ink.rule)}`,
              borderRadius: '9999px',
              background: 'transparent',
              cursor: 'pointer',
            }}
          />
        </label>

        <span
          style={{
            fontFamily: 'var(--font-mono)',
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
            paddingLeft: 7,
            paddingRight: 7,
            paddingTop: 3,
            paddingBottom: 3,
            borderRadius: ink.radius.compact,
            backgroundColor: rgbaToCss(ink.wash),
          }}
        >
          {currentHex}
        </span>

        {customAccent !== null && (
          <TextButton
            title="Use the theme's colour"
            tone="quiet"
            help={`Back to ${theme.name}'s own accent`}
            onClick={() => onSelectAccent(null)}
          />
        )}
      </div>
    </div>
  );
}

function ThemeColourCardsSection({
  onSetRoleColour,
  onResetAll,
}: {
  readonly onSetRoleColour: (role: ThemeColourRole, hex: string | null) => void;
  readonly onResetAll: () => void;
}): React.ReactElement {
  const ink = useInk();
  const { theme, themeColours } = useTheme();
  const key = themeColoursKey(theme.id, ink.askedDark);
  const currentOverrides: ThemeColours = themeColours[key] ?? {};
  const hasAny = !isThemeColoursEmpty(currentOverrides);
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const resolveRoleHex = (role: ThemeColourRole): string => {
    const picked = currentOverrides[role];
    if (picked && parseHex(picked)) return picked.toUpperCase();
    switch (role) {
      case 'background':
        return formatHex(ink.style.flood?.block ?? ink.ground.base);
      case 'panels':
        return formatHex(ink.paper);
      case 'text':
        return formatHex(ink.primary);
      case 'accent':
        return formatHex(ink.accent);
    }
  };

  return (
    <SettingsSection title={`${theme.name}'s colours`}>
      <span
        style={{
          fontFamily: smallTypo.fontFamily,
          fontSize: smallTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
        }}
      >
        Customise {theme.name} in {ink.askedDark ? 'dark' : 'light'}. Text is nudged lighter or
        darker only as far as needed to stay readable.
      </span>

      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(2, minmax(0, 1fr))',
          gap: SPACE.m,
        }}
      >
        {COLOUR_ROLES.map(({ role, title }) => {
          const overrideHex = currentOverrides[role] ?? null;
          const displayHex = resolveRoleHex(role);
          return (
            <div
              key={role}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.m,
                paddingLeft: SPACE.m,
                paddingRight: SPACE.m,
                paddingTop: 9,
                paddingBottom: 9,
                borderRadius: Math.max(Math.round(ink.radius.card * 0.85), 6),
                backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.75)),
                border: overrideHex
                  ? `1px solid ${rgbaToCss(withAlpha(choiceMark(ink), 0.65))}`
                  : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              }}
            >
              <label style={{ cursor: 'pointer', flexShrink: 0 }} title={`Pick ${title.toLowerCase()} colour`}>
                <input
                  type="color"
                  aria-label={`${theme.name} ${title.toLowerCase()} colour`}
                  value={displayHex}
                  onChange={(e) => onSetRoleColour(role, e.target.value.toUpperCase())}
                  style={{
                    width: 28,
                    height: 28,
                    padding: 0,
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    borderRadius: Math.max(ink.radius.compact, 4),
                    backgroundColor: displayHex,
                    cursor: 'pointer',
                  }}
                />
              </label>

              <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column' }}>
                <span
                  style={{
                    fontFamily: noteSemi.fontFamily,
                    fontSize: noteSemi.fontSizePx,
                    fontWeight: 600,
                    color: rgbaToCss(ink.primary),
                  }}
                >
                  {title}
                </span>
                <span
                  style={{
                    fontFamily: 'var(--font-mono)',
                    fontSize: smallTypo.fontSizePx,
                    color: rgbaToCss(overrideHex ? ink.accentText : ink.secondary),
                  }}
                >
                  {displayHex}
                </span>
              </div>

              {overrideHex && (
                <TextButton
                  title="Reset"
                  tone="quiet"
                  help={`Back to ${theme.name}'s own ${title.toLowerCase()}`}
                  onClick={() => onSetRoleColour(role, null)}
                />
              )}
            </div>
          );
        })}
      </div>

      {hasAny && (
        <div>
          <TextButton
            title={`Use ${theme.name}'s own colours`}
            tone="quiet"
            help={`Reset every colour override for ${theme.name}`}
            onClick={onResetAll}
          />
        </div>
      )}
    </SettingsSection>
  );
}

// ---------------------------------------------------------------------------
// AppearanceTab (Full Tab Component)
// ---------------------------------------------------------------------------

export function AppearanceTab(): React.ReactElement {
  const ink = useInk();
  const {
    theme,
    themeId,
    look,
    customAccent,
    themeColours,
    osDark,
    osIncreaseContrast,
    setThemeId,
    updateLook,
    resetLook,
    setCustomAccent,
    setThemeColour,
    resetThemeColours,
    applyMood,
  } = useTheme();
  const {
    preferences,
    uiSettings,
    updatePreferences,
    updateAppearance,
    updateUiSettings,
    pushToast,
  } = useApp();

  const [categoryFilter, setCategoryFilter] = useState<ThemeCategory | null>(null);
  const [homePictureUrl, setHomePictureUrl] = useState<string | null>(() =>
    safeReadKey(HOME_PICTURE_DATA_KEY)
  );
  const [homePictureName, setHomePictureName] = useState<string | null>(() =>
    safeReadKey(HOME_PICTURE_NAME_KEY)
  );
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  // Sync window dark appearance with Electron DWM whenever resolved appearance changes
  useEffect(() => {
    const ctrl = window.woozy?.windowControls;
    if (ctrl?.setThemeAppearance) {
      const mode = theme.alwaysDark ? 'dark' : look.appearance;
      void ctrl.setThemeAppearance(mode).catch(() => {});
    }
  }, [theme.alwaysDark, look.appearance]);

  const visibleThemes = useMemo(
    () => (categoryFilter ? THEMES.filter((t) => t.category === categoryFilter) : THEMES),
    [categoryFilter]
  );

  // Precompute live preview MailInk for every visible theme
  const tileInks = useMemo(() => {
    const map = new Map<string, MailInk>();
    for (const t of visibleThemes) {
      map.set(
        t.id,
        resolveInk(t.id, look, {
          osDark,
          osIncreaseContrast,
          customAccent,
          themeColours,
        })
      );
    }
    return map;
  }, [visibleThemes, look, osDark, osIncreaseContrast, customAccent, themeColours]);

  const handleSelectTheme = useCallback(
    (id: string) => {
      setThemeId(id);
      void updateAppearance({ theme: id as ThemeId });
    },
    [setThemeId, updateAppearance]
  );

  const handleSelectAccent = useCallback(
    (hex: string | null) => {
      setCustomAccent(hex);
      void updateAppearance({ accent: hex });
    },
    [setCustomAccent, updateAppearance]
  );

  const handleApplyMood = useCallback(
    (mood: AppearanceMood) => {
      applyMood(mood);
      void updateAppearance({ theme: mood.themeID as ThemeId, accent: null });
      void updatePreferences({
        font: mood.font,
        corners: mood.corners,
        surface: mood.surface,
        selection: mood.selection,
        depth: mood.depth,
        dividers: mood.dividers,
      });
    },
    [applyMood, updateAppearance, updatePreferences]
  );

  const handleSetLookPatch = useCallback(
    (patch: Partial<typeof look>) => {
      updateLook(patch);
      void updatePreferences(patch as Partial<typeof preferences>);
    },
    [updateLook, updatePreferences]
  );

  const handleSetThemeColour = useCallback(
    (role: ThemeColourRole, hex: string | null) => {
      setThemeColour(role, hex, ink.askedDark);
      const key = themeColoursKey(theme.id, ink.askedDark);
      const existing = themeColours[key] ?? {};
      const nextEntry = { ...existing, [role]: hex ?? undefined };
      const cleaned: Record<string, Record<string, string>> = {};
      for (const [k, v] of Object.entries(themeColours)) {
        const cleanObj: Record<string, string> = {};
        if (v.background) cleanObj.background = v.background;
        if (v.panels) cleanObj.panels = v.panels;
        if (v.text) cleanObj.text = v.text;
        if (v.accent) cleanObj.accent = v.accent;
        if (Object.keys(cleanObj).length > 0) cleaned[k] = cleanObj;
      }
      const nextClean: Record<string, string> = {};
      if (nextEntry.background) nextClean.background = nextEntry.background;
      if (nextEntry.panels) nextClean.panels = nextEntry.panels;
      if (nextEntry.text) nextClean.text = nextEntry.text;
      if (nextEntry.accent) nextClean.accent = nextEntry.accent;
      if (Object.keys(nextClean).length > 0) cleaned[key] = nextClean;
      else delete cleaned[key];
      void updateAppearance({ themeColours: cleaned });
    },
    [ink.askedDark, setThemeColour, theme.id, themeColours, updateAppearance]
  );

  const handleResetThemeColours = useCallback(() => {
    resetThemeColours(ink.askedDark);
    const key = themeColoursKey(theme.id, ink.askedDark);
    const nextMap: Record<string, Record<string, string>> = {};
    for (const [k, v] of Object.entries(themeColours)) {
      if (k === key) continue;
      const cleanObj: Record<string, string> = {};
      if (v.background) cleanObj.background = v.background;
      if (v.panels) cleanObj.panels = v.panels;
      if (v.text) cleanObj.text = v.text;
      if (v.accent) cleanObj.accent = v.accent;
      if (Object.keys(cleanObj).length > 0) nextMap[k] = cleanObj;
    }
    void updateAppearance({ themeColours: nextMap });
  }, [ink.askedDark, resetThemeColours, theme.id, themeColours, updateAppearance]);

  const applyHomePicture = useCallback((dataUrl: string, name: string) => {
    safeWriteKey(HOME_PICTURE_DATA_KEY, dataUrl);
    safeWriteKey(HOME_PICTURE_NAME_KEY, name);
    setHomePictureUrl(dataUrl);
    setHomePictureName(name);
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('woozy:home-picture-changed', { detail: { dataUrl, name } }));
    }
  }, []);

  const handlePickHomePicture = useCallback(async () => {
    const plat = window.woozy?.platform;
    if (plat && typeof plat !== 'string' && typeof plat.pickHomePicture === 'function') {
      try {
        const picked = await plat.pickHomePicture();
        if (picked) {
          applyHomePicture(picked.dataUrl, picked.name);
          pushToast({ text: `Home picture set to ${picked.name}`, tone: 'done' });
        }
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not load picture.',
          tone: 'failed',
        });
      }
      return;
    }
    fileInputRef.current?.click();
  }, [applyHomePicture, pushToast]);

  const handleBrowserFileSelected = (event: React.ChangeEvent<HTMLInputElement>): void => {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      if (typeof reader.result === 'string') {
        applyHomePicture(reader.result, file.name);
        pushToast({ text: `Home picture set to ${file.name}`, tone: 'done' });
      }
    };
    reader.readAsDataURL(file);
  };

  const handleRemoveHomePicture = (): void => {
    safeWriteKey(HOME_PICTURE_DATA_KEY, null);
    safeWriteKey(HOME_PICTURE_NAME_KEY, null);
    setHomePictureUrl(null);
    setHomePictureName(null);
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('woozy:home-picture-changed', { detail: null }));
    }
    pushToast({ text: 'Home picture removed', tone: 'done' });
  };

  const darkThemeLocked = fixesLookPart(ink, 'appearance');
  const ownSurface = fixesLookPart(ink, 'surface');
  const ownSelection = fixesLookPart(ink, 'selection');
  const ownCorners = fixesLookPart(ink, 'corners');

  const lookIsChanged =
    look.appearance !== STANDARD_LOOK.appearance ||
    look.font !== STANDARD_LOOK.font ||
    look.textSize !== STANDARD_LOOK.textSize ||
    look.corners !== STANDARD_LOOK.corners ||
    look.surface !== STANDARD_LOOK.surface ||
    look.selection !== STANDARD_LOOK.selection ||
    look.depth !== STANDARD_LOOK.depth ||
    look.dividers !== STANDARD_LOOK.dividers ||
    look.increaseContrast !== STANDARD_LOOK.increaseContrast;

  const handleResetLookTab = (): void => {
    // docs/DESIGN.md: Reset this tab resets Look & Craft only (never wipes theme, accent, Home, or profile).
    resetLook();
    void updatePreferences({
      appearance: DEFAULT_PREFERENCES.appearance,
      font: DEFAULT_PREFERENCES.font,
      textSize: DEFAULT_PREFERENCES.textSize,
      corners: DEFAULT_PREFERENCES.corners,
      surface: DEFAULT_PREFERENCES.surface,
      selection: DEFAULT_PREFERENCES.selection,
      depth: DEFAULT_PREFERENCES.depth,
      dividers: DEFAULT_PREFERENCES.dividers,
      increaseContrast: DEFAULT_PREFERENCES.increaseContrast,
    });
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const appearanceOptions: ReadonlyArray<{ value: LookAppearance; label: string }> = [
    { value: 'system', label: 'System' },
    { value: 'light', label: 'Light' },
    { value: 'dark', label: 'Dark' },
  ];

  const surfaceOptions: ReadonlyArray<{ value: LookSurface; label: string }> = [
    { value: 'theme', label: 'Theme' },
    { value: 'solid', label: 'Solid paper' },
    { value: 'glass', label: 'Frosted glass' },
    { value: 'ruled', label: 'Crisp ruled' },
  ];

  const selectionOptions: ReadonlyArray<{ value: LookSelection; label: string }> = [
    { value: 'theme', label: 'Theme' },
    { value: 'wash', label: 'Soft fill' },
    { value: 'bar', label: 'Accent bar' },
    { value: 'inverted', label: 'Inverted' },
  ];

  const depthOptions: ReadonlyArray<{ value: LookDepth; label: string }> = [
    { value: 'theme', label: 'Theme' },
    { value: 'flat', label: 'Flat' },
    { value: 'soft', label: 'Soft' },
    { value: 'elevated', label: 'Deep' },
  ];

  const cornerOptions: ReadonlyArray<{ value: LookCorners; label: string; radius: number }> = [
    { value: 'theme', label: 'Theme', radius: -1 },
    { value: 'square', label: 'Sharp', radius: 0 },
    { value: 'soft', label: 'Default', radius: 7 },
    { value: 'round', label: 'Rounded', radius: 14 },
  ];

  const fontOptions: ReadonlyArray<{ value: LookFont; label: string; stack?: string }> = [
    { value: 'theme', label: 'Theme default' },
    { value: 'system', label: 'Sans', stack: WINDOWS_FONT_STACKS.system },
    { value: 'rounded', label: 'Rounded', stack: WINDOWS_FONT_STACKS.rounded },
    { value: 'serif', label: 'Serif', stack: WINDOWS_FONT_STACKS.serif },
    { value: 'mono', label: 'Mono', stack: WINDOWS_FONT_STACKS.mono },
  ];

  const textSizeOptions: ReadonlyArray<{ value: LookTextSize; label: string; px: number }> = [
    { value: 'small', label: 'Compact', px: 13 },
    { value: 'standard', label: 'Default', px: 16 },
    { value: 'large', label: 'Large', px: 19.5 },
    { value: 'larger', label: 'Larger', px: 23 },
  ];

  const dividerOptions: ReadonlyArray<{ value: LookDividers; label: string }> = [
    { value: 'theme', label: 'Theme' },
    { value: 'shown', label: 'Hairlines' },
    { value: 'hidden', label: 'No dividers' },
  ];

  const missingThemeFont = theme.font && !hasThemeFont(theme);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      {/* 1. Studio preview + mood presets */}
      <SettingsCardSection
        icon="sparkles"
        title="Studio preview & mood presets"
        subtitle="Every choice updates the real window immediately."
      >
        <AppearanceLivePreview />
        <MoodPresetStrip onSelectMood={handleApplyMood} />
      </SettingsCardSection>

      {/* 2. Themes with category filter pills & all 20 live preview tiles */}
      <SettingsCardSection
        icon="appearance"
        title="Themes"
        subtitle="20 crafted palettes across Glass, Editorial, Retro & Bold, and Clean & Dark."
      >
        <div
          role="tablist"
          aria-label="Theme categories"
          style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.xs }}
        >
          {([{ id: null, title: 'All', count: THEMES.length }] as Array<{
            id: ThemeCategory | null;
            title: string;
            count: number;
          }>)
            .concat(
              THEME_CATEGORIES.map((cat) => ({
                id: cat,
                title: THEME_CATEGORY_TITLES[cat],
                count: THEMES.filter((t) => t.category === cat).length,
              }))
            )
            .map((pill) => {
              const active = categoryFilter === pill.id;
              return (
                <button
                  key={pill.title}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => setCategoryFilter(pill.id)}
                  className="woozy-focusable"
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: 5,
                    paddingLeft: 10,
                    paddingRight: 10,
                    paddingTop: 5,
                    paddingBottom: 5,
                    borderRadius: ink.radius.compact,
                    backgroundColor: rgbaToCss(active ? ink.accent : ink.wash),
                    color: rgbaToCss(active ? ink.onAccent : ink.primary),
                    border: active ? 'none' : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    fontWeight: active ? 600 : 500,
                    cursor: 'pointer',
                  }}
                >
                  <span>{pill.title}</span>
                  <span
                    className="woozy-tabular-nums"
                    style={{
                      opacity: active ? 0.85 : 0.72,
                      color: active ? rgbaToCss(ink.onAccent) : rgbaToCss(ink.secondary),
                    }}
                  >
                    {pill.count}
                  </span>
                </button>
              );
            })}
        </div>

        <div
          data-testid="theme-grid"
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fill, minmax(132px, 1fr))',
            gap: SPACE.m,
          }}
        >
          {visibleThemes.map((item) => (
            <ThemeTile
              key={item.id}
              theme={item}
              active={item.id === themeId}
              tileInk={tileInks.get(item.id) ?? ink}
              onPick={() => handleSelectTheme(item.id)}
            />
          ))}
        </div>

        {missingThemeFont && theme.font && (
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {theme.font.howToGet}
          </span>
        )}
      </SettingsCardSection>

      {/* 3. Accent colour */}
      <SettingsCardSection
        icon="appearance"
        title="Accent colour"
        subtitle="Pick a signature accent or keep your active theme's built-in hue."
      >
        <AccentPickerSection onSelectAccent={handleSelectAccent} />
      </SettingsCardSection>

      {/* 4. 100% Visual Look & Craft Pickers inside progressive disclosure */}
      <VisualDisclosureCard
        icon="sliders"
        title="Surface, Shape, Density & Contrast"
        summary={`${look.appearance} · ${look.surface} · ${look.textSize}${look.increaseContrast ? ' · high contrast' : ''}`}
        defaultOpen
        testId="appearance-look-craft-card"
      >
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
          {/* Appearance */}
          <VisualControlGroup
            title="Appearance"
            fixedNote={darkThemeLocked ? `Always dark in ${theme.name}` : null}
            enabled={!darkThemeLocked}
          >
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {appearanceOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={(darkThemeLocked ? 'dark' : look.appearance) === opt.value}
                  onClick={() => handleSetLookPatch({ appearance: opt.value })}
                  graphic={
                    opt.value === 'light' ? (
                      <MiniWindowGraphic
                        bg="#F2F3F7"
                        sheet="#FFFFFF"
                        line="#222226"
                        accent={rgbaToCss(ink.accent)}
                      />
                    ) : opt.value === 'dark' ? (
                      <MiniWindowGraphic
                        bg="#111216"
                        sheet="#1E2028"
                        line="#EAECEF"
                        accent={rgbaToCss(ink.accent)}
                      />
                    ) : (
                      <div style={{ display: 'flex', width: '100%', height: '100%' }}>
                        <div style={{ flex: 1, overflow: 'hidden' }}>
                          <MiniWindowGraphic
                            bg="#F2F3F7"
                            sheet="#FFFFFF"
                            line="#222226"
                            accent={rgbaToCss(ink.accent)}
                          />
                        </div>
                        <div
                          style={{
                            width: 1,
                            backgroundColor: rgbaToCss(ink.rule),
                            flexShrink: 0,
                          }}
                        />
                        <div style={{ flex: 1, overflow: 'hidden' }}>
                          <MiniWindowGraphic
                            bg="#111216"
                            sheet="#1E2028"
                            line="#EAECEF"
                            accent={rgbaToCss(ink.accent)}
                          />
                        </div>
                      </div>
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Surface */}
          <VisualControlGroup
            title="Surface"
            fixedNote={ownSurface ? `Set by ${theme.name}` : null}
            enabled={!ownSurface}
          >
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {surfaceOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={(ownSurface ? 'theme' : look.surface) === opt.value}
                  onClick={() => handleSetLookPatch({ surface: opt.value })}
                  graphic={
                    opt.value === 'theme' ? (
                      <ThemeDefaultGraphic />
                    ) : opt.value === 'solid' ? (
                      <div
                        style={{
                          width: '100%',
                          height: '100%',
                          backgroundColor: rgbaToCss(ink.sidebar),
                          padding: 7,
                        }}
                      >
                        <div
                          style={{
                            width: '100%',
                            height: '100%',
                            borderRadius: 5,
                            backgroundColor: rgbaToCss(ink.paper),
                            border: `0.75px solid ${rgbaToCss(ink.rule)}`,
                            padding: 6,
                            display: 'flex',
                            flexDirection: 'column',
                            gap: 4,
                          }}
                        >
                          <div style={{ width: '58%', height: 3, borderRadius: 99, backgroundColor: rgbaToCss(ink.primary), opacity: 0.75 }} />
                          <div style={{ width: '82%', height: 2.5, borderRadius: 99, backgroundColor: rgbaToCss(ink.secondary), opacity: 0.45 }} />
                        </div>
                      </div>
                    ) : opt.value === 'glass' ? (
                      <div
                        style={{
                          width: '100%',
                          height: '100%',
                          background: `linear-gradient(135deg, ${rgbaToCss(withAlpha(ink.accent, 0.36))}, ${rgbaToCss(withAlpha(ink.dots[1] ?? ink.accent, 0.3))})`,
                          padding: 7,
                        }}
                      >
                        <div
                          style={{
                            width: '100%',
                            height: '100%',
                            borderRadius: 6,
                            backgroundColor: ink.isDark ? 'rgba(255,255,255,0.14)' : 'rgba(255,255,255,0.65)',
                            border: `1px solid ${ink.isDark ? 'rgba(255,255,255,0.3)' : 'rgba(255,255,255,0.9)'}`,
                            padding: 6,
                            display: 'flex',
                            flexDirection: 'column',
                            gap: 4,
                          }}
                        >
                          <div style={{ width: '58%', height: 3, borderRadius: 99, backgroundColor: rgbaToCss(ink.primary), opacity: 0.8 }} />
                          <div style={{ width: '82%', height: 2.5, borderRadius: 99, backgroundColor: rgbaToCss(ink.secondary), opacity: 0.5 }} />
                        </div>
                      </div>
                    ) : (
                      <div
                        style={{
                          width: '100%',
                          height: '100%',
                          backgroundColor: rgbaToCss(ink.paper),
                          padding: '9px 10px',
                          display: 'flex',
                          flexDirection: 'column',
                          justifyContent: 'space-between',
                        }}
                      >
                        <div style={{ height: 1, backgroundColor: rgbaToCss(ink.primary), opacity: 0.65 }} />
                        <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
                          <div style={{ width: '64%', height: 2.5, borderRadius: 99, backgroundColor: rgbaToCss(ink.primary), opacity: 0.8 }} />
                          <div style={{ width: '85%', height: 2, borderRadius: 99, backgroundColor: rgbaToCss(ink.secondary), opacity: 0.5 }} />
                        </div>
                        <div style={{ height: 0.75, backgroundColor: rgbaToCss(ink.rule) }} />
                      </div>
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Selection */}
          <VisualControlGroup
            title="Selection"
            fixedNote={ownSelection ? `Set by ${theme.name}` : null}
            enabled={!ownSelection}
          >
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {selectionOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={(ownSelection ? 'theme' : look.selection) === opt.value}
                  onClick={() => handleSetLookPatch({ selection: opt.value })}
                  graphic={
                    opt.value === 'theme' ? (
                      <ThemeDefaultGraphic />
                    ) : (
                      <div
                        style={{
                          width: '100%',
                          padding: '0 7px',
                          display: 'flex',
                          flexDirection: 'column',
                          gap: 4,
                        }}
                      >
                        <div
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: 5,
                            padding: '5px 7px',
                            borderRadius: 4,
                            backgroundColor:
                              opt.value === 'wash'
                                ? rgbaToCss(ink.paper)
                                : opt.value === 'bar'
                                  ? rgbaToCss(ink.selection)
                                  : rgbaToCss(ink.primary),
                            boxShadow:
                              opt.value === 'wash'
                                ? `0 1px 2px ${rgbaToCss(withAlpha(ink.shadow, 0.14))}`
                                : undefined,
                          }}
                        >
                          {opt.value === 'bar' ? (
                            <span
                              style={{
                                width: 3,
                                height: 11,
                                borderRadius: 99,
                                backgroundColor: rgbaToCss(ink.accent),
                              }}
                            />
                          ) : (
                            <span
                              style={{
                                width: 4.5,
                                height: 4.5,
                                borderRadius: '9999px',
                                backgroundColor:
                                  opt.value === 'inverted'
                                    ? rgbaToCss(ink.paper)
                                    : rgbaToCss(ink.accent),
                              }}
                            />
                          )}
                          <span
                            style={{
                              width: '70%',
                              height: 3,
                              borderRadius: 99,
                              backgroundColor:
                                opt.value === 'inverted'
                                  ? rgbaToCss(ink.paper)
                                  : rgbaToCss(ink.primary),
                              opacity: 0.85,
                            }}
                          />
                        </div>
                        <div style={{ paddingLeft: 14 }}>
                          <div
                            style={{
                              width: '55%',
                              height: 2.5,
                              borderRadius: 99,
                              backgroundColor: rgbaToCss(ink.secondary),
                              opacity: 0.45,
                            }}
                          />
                        </div>
                      </div>
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Depth */}
          <VisualControlGroup title="Depth">
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {depthOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={look.depth === opt.value}
                  onClick={() => handleSetLookPatch({ depth: opt.value })}
                  graphic={
                    opt.value === 'theme' ? (
                      <ThemeDefaultGraphic />
                    ) : (
                      <div
                        style={{
                          width: 56,
                          height: 28,
                          borderRadius: 6,
                          backgroundColor: rgbaToCss(ink.paper),
                          border:
                            opt.value === 'flat'
                              ? `1px solid ${rgbaToCss(withAlpha(ink.secondary, 0.45))}`
                              : `0.5px solid ${rgbaToCss(ink.rule)}`,
                          boxShadow:
                            opt.value === 'soft'
                              ? `0 3px 8px ${rgbaToCss(withAlpha(ink.shadow, ink.isDark ? 0.55 : 0.16))}`
                              : opt.value === 'elevated'
                                ? `0 7px 16px ${rgbaToCss(withAlpha(ink.shadow, ink.isDark ? 0.78 : 0.28))}`
                                : 'none',
                          transform: opt.value === 'elevated' ? 'translateY(-2px)' : undefined,
                        }}
                      />
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Corner softness */}
          <VisualControlGroup
            title="Corner softness"
            fixedNote={ownCorners ? `Square shapes in ${theme.name}` : null}
            enabled={!ownCorners}
          >
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {cornerOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={(ownCorners ? 'theme' : look.corners) === opt.value}
                  onClick={() => handleSetLookPatch({ corners: opt.value })}
                  graphic={
                    opt.value === 'theme' ? (
                      <ThemeDefaultGraphic />
                    ) : (
                      <div
                        style={{
                          width: 44,
                          height: 28,
                          borderRadius: opt.radius,
                          backgroundColor: rgbaToCss(ink.paper),
                          border: `1.75px solid ${rgbaToCss(ink.accent)}`,
                        }}
                      />
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Font family visual cards */}
          <VisualControlGroup title="Font family">
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {fontOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={look.font === opt.value}
                  onClick={() => handleSetLookPatch({ font: opt.value })}
                  graphic={
                    opt.value === 'theme' ? (
                      <ThemeDefaultGraphic />
                    ) : (
                      <span
                        style={{
                          fontFamily: opt.stack,
                          fontSize: opt.value === 'mono' ? 19 : 20,
                          fontWeight: 600,
                          color: rgbaToCss(ink.primary),
                        }}
                      >
                        Aa
                      </span>
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Text size */}
          <VisualControlGroup title="Text size">
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {textSizeOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={look.textSize === opt.value}
                  onClick={() => handleSetLookPatch({ textSize: opt.value })}
                  graphic={
                    <span
                      style={{
                        fontFamily: ink.face.windowsStack,
                        fontSize: opt.px,
                        fontWeight: 600,
                        color: rgbaToCss(ink.primary),
                      }}
                    >
                      Aa
                    </span>
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* List dividers */}
          <VisualControlGroup title="List dividers">
            <div style={{ display: 'flex', gap: SPACE.s }}>
              {dividerOptions.map((opt) => (
                <VisualOptionTile
                  key={opt.value}
                  label={opt.label}
                  active={look.dividers === opt.value}
                  onClick={() => handleSetLookPatch({ dividers: opt.value })}
                  graphic={
                    opt.value === 'theme' ? (
                      <ThemeDefaultGraphic />
                    ) : (
                      <div
                        style={{
                          width: '100%',
                          padding: '0 10px',
                          display: 'flex',
                          flexDirection: 'column',
                          gap: opt.value === 'shown' ? 0 : 4,
                        }}
                      >
                        {[48, 36, 42].map((w, idx) => (
                          <React.Fragment key={idx}>
                            {opt.value === 'shown' && idx > 0 && (
                              <div
                                style={{
                                  height: 0.75,
                                  backgroundColor: rgbaToCss(withAlpha(ink.secondary, 0.45)),
                                }}
                              />
                            )}
                            <div
                              style={{
                                display: 'flex',
                                alignItems: 'center',
                                gap: 5,
                                paddingTop: 3.5,
                                paddingBottom: 3.5,
                              }}
                            >
                              <span
                                style={{
                                  width: 4,
                                  height: 4,
                                  borderRadius: '9999px',
                                  backgroundColor: rgbaToCss(withAlpha(ink.accent, 0.75)),
                                }}
                              />
                              <span
                                style={{
                                  width: w,
                                  height: 2.5,
                                  borderRadius: 99,
                                  backgroundColor: rgbaToCss(withAlpha(ink.primary, 0.75)),
                                }}
                              />
                            </div>
                          </React.Fragment>
                        ))}
                      </div>
                    )
                  }
                />
              ))}
            </div>
          </VisualControlGroup>

          {/* Increase contrast card */}
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.m,
              paddingLeft: SPACE.m,
              paddingRight: SPACE.m,
              paddingTop: 10,
              paddingBottom: 10,
              borderRadius: Math.max(ink.radius.card, 8),
              backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.75)),
              border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <span
              aria-hidden="true"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                width: 32,
                height: 32,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
                color: rgbaToCss(osIncreaseContrast || look.increaseContrast ? ink.accent : ink.secondary),
                fontSize: 16,
                flexShrink: 0,
              }}
            >
              ◐
            </span>
            <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
              <span
                style={{
                  fontFamily: noteSemi.fontFamily,
                  fontSize: noteSemi.fontSizePx,
                  fontWeight: 600,
                  color: rgbaToCss(ink.primary),
                }}
              >
                Increase contrast
              </span>
              <span
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                {osIncreaseContrast
                  ? 'On for every app in Windows Accessibility Contrast Themes.'
                  : 'Firmer edges, solid panels and darker notes for Woozy Mail.'}
              </span>
            </div>
            <SwitchToggle
              title="Increase contrast"
              checked={osIncreaseContrast || look.increaseContrast}
              disabled={osIncreaseContrast}
              help="For this app only"
              onChange={(checked) => handleSetLookPatch({ increaseContrast: checked })}
            />
          </div>
        </div>
      </VisualDisclosureCard>

      {/* 5. Per-theme custom colours inside progressive disclosure */}
      <VisualDisclosureCard
        icon="appearance"
        title="Custom theme colours"
        summary="Override Background, Panels, Text, or Accent for the active theme."
        testId="appearance-custom-colours-card"
      >
        <ThemeColourCardsSection
          onSetRoleColour={handleSetThemeColour}
          onResetAll={handleResetThemeColours}
        />
      </VisualDisclosureCard>

      {/* 6. Home background */}
      <SettingsCardSection
        icon="home"
        title="Home background"
        subtitle="Softly blurred Windows desktop wallpaper or a custom picture behind Home."
      >
        <SettingRow
          label="Desktop wallpaper"
          note="Home lies on your Windows desktop wallpaper, softly blurred. Off, the theme's colour."
          disabled={homePictureUrl !== null}
        >
          <SwitchToggle
            title="Use Windows desktop wallpaper"
            checked={uiSettings.homeWallpaper}
            disabled={homePictureUrl !== null}
            onChange={(checked) => void updateUiSettings({ homeWallpaper: checked })}
          />
        </SettingRow>

        <SettingRow
          label="Custom picture"
          note={
            homePictureName
              ? `Using ${homePictureName}. Shown softly blurred behind Home.`
              : 'Pick any image from this PC to use behind the Home dashboard.'
          }
        >
          <div style={{ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: SPACE.l }}>
            {homePictureUrl && (
              <img
                src={homePictureUrl}
                alt={homePictureName ?? 'Home picture preview'}
                style={{
                  width: 44,
                  height: 28,
                  objectFit: 'cover',
                  borderRadius: ink.radius.compact,
                  border: `1px solid ${rgbaToCss(ink.rule)}`,
                }}
              />
            )}
            <TextButton
              title={homePictureUrl ? 'Change picture…' : 'Home picture…'}
              tone="accent"
              help="Pick a picture for the Home background"
              onClick={() => void handlePickHomePicture()}
            />
            {homePictureUrl && (
              <TextButton
                title="Remove picture"
                tone="quiet"
                help="Go back to Windows desktop wallpaper or theme colour"
                onClick={handleRemoveHomePicture}
              />
            )}
            <input
              ref={fileInputRef}
              type="file"
              accept="image/*"
              aria-label="Choose Home picture"
              onChange={handleBrowserFileSelected}
              style={{ display: 'none' }}
            />
          </div>
        </SettingRow>
      </SettingsCardSection>

      <ResetRow
        changed={lookIsChanged}
        onReset={handleResetLookTab}
        help="Resets Look & Craft settings without changing your theme, accent or Home picture"
      />
    </div>
  );
}

/** Reusable compact 20-theme gallery for FTUE Step 4 (Look & Theme) — zero theme duplication! */
export function ThemeGalleryGrid({
  onSelectTheme,
}: {
  readonly onSelectTheme: (id: ThemeId) => void;
}): React.ReactElement {
  const ink = useInk();
  const { themeId, look, osDark, osIncreaseContrast, customAccent, themeColours } = useTheme();

  const tileInks = useMemo(() => {
    const map = new Map<string, MailInk>();
    for (const item of THEMES) {
      map.set(
        item.id,
        resolveInk(item.id, look, {
          osDark,
          osIncreaseContrast,
          customAccent,
          themeColours,
        })
      );
    }
    return map;
  }, [look, osDark, osIncreaseContrast, customAccent, themeColours]);

  return (
    <div
      data-testid="ftue-theme-grid"
      style={{
        display: 'grid',
        gridTemplateColumns: 'repeat(auto-fill, minmax(126px, 1fr))',
        gap: SPACE.s,
      }}
    >
      {THEMES.map((item) => (
        <ThemeTile
          key={item.id}
          theme={item}
          active={item.id === themeId}
          tileInk={tileInks.get(item.id) ?? ink}
          onPick={() => onSelectTheme(item.id as ThemeId)}
        />
      ))}
    </div>
  );
}

// Keep OPACITY referenced cleanly if needed by consumers
export const APPEARANCE_DISABLED_OPACITY = OPACITY.disabled;
