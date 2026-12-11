// Project icon tiles (24 curated glyphs, emoji, or initial), shape-differentiated step status markers, and calm Doing Now pulse animations.
import React, { type CSSProperties } from 'react';
import {
  BookOpen,
  Camera,
  Check,
  CircleDollarSign,
  Code2,
  Cpu,
  Dices,
  FileText,
  Folder,
  Footprints,
  Gamepad2,
  GraduationCap,
  Heart,
  Home,
  ListChecks,
  Map as MapIcon,
  Paintbrush,
  Plane,
  Quote,
  Ruler,
  Settings,
  ShoppingCart,
  Terminal,
  TrendingUp,
  Trophy,
  Wrench,
} from 'lucide-react';
import {
  choiceMark,
  doneMark,
  isSquareMark,
  loudFill,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, STROKE, type RGBA } from '../../theme/types';
import type { Project, StepStanding } from '../../types/models';
import { normalizeProjectSymbol, resolveProjectColor } from './tasksHelpers';

// MARK: - Curated Project Glyph Renderer

export function renderProjectGlyph(
  symbol: string | null | undefined,
  size: number,
  color: string,
  strokeWidth = 1.9
): React.ReactElement | null {
  const norm = normalizeProjectSymbol(symbol);
  if (!norm) return null;
  const props = { size, color, strokeWidth, 'aria-hidden': true as const };

  switch (norm) {
    case 'cpu':
      return <Cpu {...props} />;
    case 'gearshape.2':
      return <Settings {...props} />;
    case 'wrench.and.screwdriver':
      return <Wrench {...props} />;
    case 'gamecontroller':
      return <Gamepad2 {...props} />;
    case 'dice':
      return <Dices {...props} />;
    case 'trophy':
      return <Trophy {...props} />;
    case 'paintbrush.pointed':
      return <Paintbrush {...props} />;
    case 'pencil.and.ruler':
      return <Ruler {...props} />;
    case 'camera':
      return <Camera {...props} />;
    case 'graduationcap':
      return <GraduationCap {...props} />;
    case 'books.vertical':
      return <BookOpen {...props} />;
    case 'cart':
      return <ShoppingCart {...props} />;
    case 'house':
      return <Home {...props} />;
    case 'checklist':
      return <ListChecks {...props} />;
    case 'dollarsign.circle':
      return <CircleDollarSign {...props} />;
    case 'chart.line.uptrend.xyaxis':
      return <TrendingUp {...props} />;
    case 'heart':
      return <Heart {...props} />;
    case 'figure.run':
      return <Footprints {...props} />;
    case 'airplane':
      return <Plane {...props} />;
    case 'map':
      return <MapIcon {...props} />;
    case 'doc.text':
      return <FileText {...props} />;
    case 'text.quote':
      return <Quote {...props} />;
    case 'chevron.left.forwardslash.chevron.right':
      return <Code2 {...props} />;
    case 'terminal':
      return <Terminal {...props} />;
    case 'folder':
      return <Folder {...props} />;
    default:
      return null;
  }
}

export function isLikelyEmoji(text: string): boolean {
  const trimmed = text.trim();
  if (!trimmed) return false;
  if (!/\p{Extended_Pictographic}/u.test(trimmed)) return false;
  if (typeof Intl !== 'undefined' && typeof Intl.Segmenter === 'function') {
    const seg = new Intl.Segmenter('en', { granularity: 'grapheme' });
    let count = 0;
    for (const _ of seg.segment(trimmed)) {
      count += 1;
      if (count > 2) return false;
    }
    return count >= 1 && count <= 2;
  }
  const codePoints = Array.from(trimmed);
  return codePoints.length >= 1 && codePoints.length <= 12;
}

// MARK: - ProjectIconTile (ProjectIcon.swift)

export interface ProjectIconTileProps {
  readonly project?: Pick<Project, 'name' | 'icon' | 'color'>;
  readonly icon?: string | null;
  readonly name?: string;
  readonly color?: RGBA;
  readonly size?: 'column' | 'row';
  readonly style?: CSSProperties;
}

export function ProjectIconTile({
  project,
  icon,
  name,
  color,
  size = 'column',
  style,
}: ProjectIconTileProps): React.ReactElement {
  const ink = useInk();
  const effectiveIcon = icon !== undefined ? icon : project?.icon ?? null;
  const effectiveName = name !== undefined ? name : project?.name ?? '';
  const tint: RGBA = color ?? (project ? resolveProjectColor(ink, project) : ink.secondary);

  const side = size === 'column' ? HEIGHT.compact : 20;
  const glyphSize = size === 'column' ? ICON_SIZE.control : ICON_SIZE.inline;
  const isLoud = ink.style.loud !== null;
  const isRuled = ink.style.cards === 'ruled';
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;

  const fgRgba = isLoud && ink.style.loud ? ink.style.loud.words : tint;
  const fgCss = rgbaToCss(fgRgba);

  let bgCss = rgbaToCss(withAlpha(tint, ink.isDark ? 0.22 : 0.14));
  let borderCss: string | undefined;
  let shadowCss: string | undefined;

  if (isLoud) {
    bgCss = rgbaToCss(loudFill(ink, tint));
    if (outline) borderCss = `${outline.width}px solid ${rgbaToCss(outline.colour)}`;
    if (hard) shadowCss = `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`;
  } else if (isRuled) {
    bgCss = 'transparent';
    borderCss = `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`;
  } else if (ink.increaseContrast) {
    borderCss = `var(--ink-hairline) solid ${rgbaToCss(tint)}`;
  }

  const renderedGlyph = renderProjectGlyph(effectiveIcon, glyphSize, fgCss);
  const initial = (effectiveName.trim()[0] ?? '?').toUpperCase();
  const initialTypo = resolveRoleTypography(ink, size === 'column' ? 'note' : 'small', 600, 'label');

  return (
    <span
      aria-hidden="true"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: side,
        height: side,
        borderRadius: ink.radius.compact,
        backgroundColor: bgCss,
        border: borderCss,
        boxShadow: shadowCss,
        color: fgCss,
        flexShrink: 0,
        userSelect: 'none',
        ...style,
      }}
    >
      {renderedGlyph ? (
        renderedGlyph
      ) : effectiveIcon && isLikelyEmoji(effectiveIcon) ? (
        <span style={{ fontSize: glyphSize, lineHeight: 1 }}>{effectiveIcon}</span>
      ) : (
        <span
          style={{
            fontFamily: initialTypo.fontFamily,
            fontSize: initialTypo.fontSizePx,
            fontWeight: initialTypo.fontWeight,
            lineHeight: 1,
          }}
        >
          {initial}
        </span>
      )}
    </span>
  );
}

// MARK: - Doing Now Calm Pulse Keyframes (disabled under prefers-reduced-motion)

export function TasksPulseStyles(): React.ReactElement {
  return (
    <style>{`
      @keyframes woozy-step-pulse-ring {
        0% {
          transform: scale(1);
          opacity: 0.6;
        }
        100% {
          transform: scale(2.15);
          opacity: 0;
        }
      }
      @keyframes woozy-step-pulse-edge {
        0% {
          opacity: 0.48;
        }
        50% {
          opacity: 0;
        }
        100% {
          opacity: 0;
        }
      }
      .woozy-doing-pulse-ring {
        animation: woozy-step-pulse-ring 2000ms cubic-bezier(0.22, 1, 0.36, 1) infinite;
      }
      .woozy-doing-pulse-edge {
        animation: woozy-step-pulse-edge 2000ms ease-out infinite;
      }
      .woozy-flow-card-motion {
        transition: transform var(--move-spring), box-shadow 180ms ease-out, border-color 140ms ease-out;
      }
      @media (prefers-reduced-motion: reduce) {
        .woozy-doing-pulse-ring,
        .woozy-doing-pulse-edge {
          animation: none !important;
          opacity: 0 !important;
        }
        .woozy-flow-card-motion {
          transition: none !important;
        }
      }
      [data-reduce-motion="true"] .woozy-doing-pulse-ring,
      [data-reduce-motion="true"] .woozy-doing-pulse-edge {
        animation: none !important;
        opacity: 0 !important;
      }
      [data-reduce-motion="true"] .woozy-flow-card-motion {
        transition: none !important;
      }
    `}</style>
  );
}

// MARK: - Shape-Differentiated Step Status Marker (MarkerFace in ProjectTreeView.swift)

export interface StepMarkerFaceProps {
  readonly standing: StepStanding;
  readonly size?: number;
  readonly pulse?: boolean;
  readonly style?: CSSProperties;
}

/**
 * Shape-differentiated step mark (never colour alone):
 * - done: filled green check
 * - doingNow: accent ring with filled core (+ optional calm pulse ring)
 * - canStart: hollow accent circle
 * - waiting: dashed secondary circle
 */
export function StepMarkerFace({
  standing,
  size = 16,
  pulse = false,
  style,
}: StepMarkerFaceProps): React.ReactElement {
  const ink = useInk();
  let reduceMotion = false;
  try {
    reduceMotion = useTheme().reduceMotion;
  } catch {
    reduceMotion = false;
  }

  const isLoud = ink.style.loud !== null;
  const square = isSquareMark(ink);
  const radius = square || isLoud ? 0 : '9999px';
  const showPulse = pulse && standing === 'doingNow' && !reduceMotion;

  if (isLoud && ink.style.loud) {
    const words = rgbaToCss(ink.style.loud.words);
    return (
      <span
        aria-hidden="true"
        data-standing={standing}
        style={{
          position: 'relative',
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: size,
          height: size,
          backgroundColor: standing === 'done' ? '#B8F02E' : '#FFFFFF',
          border: `2px ${standing === 'waiting' ? 'dashed' : 'solid'} ${words}`,
          boxShadow: `1.5px 1.5px 0 0 ${rgbaToCss(ink.shadow)}`,
          flexShrink: 0,
          ...style,
        }}
      >
        {standing === 'done' && (
          <Check size={Math.round(size * 0.62)} strokeWidth={3} color={words} />
        )}
        {standing === 'doingNow' && (
          <span
            style={{
              width: Math.max(4, Math.round(size * 0.42)),
              height: Math.max(4, Math.round(size * 0.42)),
              backgroundColor: rgbaToCss(ink.accent),
              border: `1px solid ${words}`,
            }}
          />
        )}
      </span>
    );
  }

  const doneFill = rgbaToCss(doneMark(ink));
  const accentCss = rgbaToCss(ink.accent);
  const choiceCss = rgbaToCss(choiceMark(ink));
  const secondaryCss = rgbaToCss(ink.secondary);
  const raisedCss = rgbaToCss(ink.raised);
  const checkCss = rgbaToCss(ink.paper);

  return (
    <span
      aria-hidden="true"
      data-standing={standing}
      style={{
        position: 'relative',
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: size,
        height: size,
        flexShrink: 0,
        ...style,
      }}
    >
      {showPulse && (
        <span
          className="woozy-doing-pulse-ring"
          style={{
            position: 'absolute',
            inset: 0,
            borderRadius: radius,
            border: `${STROKE.ring}px solid ${accentCss}`,
            pointerEvents: 'none',
          }}
        />
      )}

      {standing === 'done' ? (
        <span
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: size,
            height: size,
            borderRadius: radius,
            backgroundColor: doneFill,
          }}
        >
          <Check size={Math.round(size * 0.6)} strokeWidth={2.8} color={checkCss} />
        </span>
      ) : standing === 'doingNow' ? (
        <span
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: size,
            height: size,
            borderRadius: radius,
            backgroundColor: raisedCss,
            border: `${STROKE.ring}px solid ${accentCss}`,
          }}
        >
          <span
            style={{
              width: Math.max(5, Math.round(size * 0.44)),
              height: Math.max(5, Math.round(size * 0.44)),
              borderRadius: radius,
              backgroundColor: accentCss,
            }}
          />
        </span>
      ) : standing === 'canStart' ? (
        <span
          style={{
            width: size,
            height: size,
            borderRadius: radius,
            backgroundColor: raisedCss,
            border: `${STROKE.focus}px solid ${choiceCss}`,
          }}
        />
      ) : (
        <svg
          width={size}
          height={size}
          viewBox="0 0 16 16"
          fill="none"
          style={{ display: 'block' }}
        >
          {square ? (
            <rect
              x="1.5"
              y="1.5"
              width="13"
              height="13"
              fill={raisedCss}
              stroke={secondaryCss}
              strokeWidth={STROKE.focus}
              strokeDasharray="3 2.5"
            />
          ) : (
            <circle
              cx="8"
              cy="8"
              r="6.5"
              fill={raisedCss}
              stroke={secondaryCss}
              strokeWidth={STROKE.focus}
              strokeDasharray="3 2.5"
            />
          )}
        </svg>
      )}
    </span>
  );
}
