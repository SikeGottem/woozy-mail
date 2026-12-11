// 26x16 SwitchToggle with animated sliding knob supporting capsule, lined Noir/Editorial, and square Neubrutal/Terminal faces.
import React, { useState, type CSSProperties } from 'react';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, OPACITY, SPACE, STROKE } from '../../theme/types';

export interface SwitchToggleProps {
  readonly title: string;
  readonly checked: boolean;
  readonly onChange: (next: boolean) => void;
  readonly help?: string;
  /** Shows the text label beside the switch (default true; pass false for trailing-only toggle rows matching Controls.swift:411). */
  readonly showsLabel?: boolean;
  readonly disabled?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

const TRACK_W = 26;
const TRACK_H = 16;
const KNOB_SIZE = 12;

export function SwitchToggle({
  title,
  checked,
  onChange,
  help,
  showsLabel = true,
  disabled = false,
  className,
  style,
}: SwitchToggleProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const enabled = !disabled;
  const hot = hovering && enabled;
  const typo = resolveRoleTypography(ink, 'note', 400, 'label');
  const isLined = ink.style.controls === 'lined';
  const isSquare = ink.style.squareShapes;
  const outline = ink.style.outline;

  // Travel from leading end (2px) to trailing end (12px)
  const knobOffsetX = checked ? 10 : 0;

  let trackElement: React.ReactElement;
  if (isLined) {
    const innerKnob = KNOB_SIZE - 2; // 10x10
    const linedOffsetX = checked ? 10 : 0;
    trackElement = (
      <span
        aria-hidden="true"
        style={{
          position: 'relative',
          display: 'inline-flex',
          alignItems: 'center',
          width: TRACK_W,
          height: TRACK_H,
          borderRadius: 0,
          border: `${STROKE.outline}px solid ${rgbaToCss(
            checked ? ink.accent : hot ? ink.primary : ink.secondary
          )}`,
          backgroundColor: 'transparent',
          transition: 'border-color 120ms ease-out',
          flexShrink: 0,
        }}
      >
        <span
          style={{
            position: 'absolute',
            left: 2,
            width: innerKnob,
            height: innerKnob,
            borderRadius: 0,
            backgroundColor: rgbaToCss(checked ? ink.accent : ink.secondary),
            transform: `translateX(${linedOffsetX}px)`,
            transition: 'transform 260ms cubic-bezier(0.22, 1, 0.36, 1), background-color 120ms ease-out',
          }}
        />
      </span>
    );
  } else {
    const radius = isSquare ? 0 : 9999;
    const trackBg = checked
      ? rgbaToCss(ink.accent)
      : hot
        ? rgbaToCss(ink.buttonFill)
        : rgbaToCss(ink.selection);
    const trackBorder = outline
      ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
      : ink.increaseContrast && !checked
        ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
        : 'none';
    const knobFill = checked
      ? rgbaToCss(ink.onAccent)
      : rgbaToCss(ink.isDark ? ink.secondary : ink.raised);
    const knobEdge = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
    const knobEdgeW = Math.min(boxEdgeWidth(ink, STROKE.edge(ink)), 1.5);

    trackElement = (
      <span
        aria-hidden="true"
        style={{
          position: 'relative',
          display: 'inline-flex',
          alignItems: 'center',
          width: TRACK_W,
          height: TRACK_H,
          borderRadius: radius,
          backgroundColor: trackBg,
          border: trackBorder,
          transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
          flexShrink: 0,
        }}
      >
        <span
          style={{
            position: 'absolute',
            left: SPACE.hair,
            width: KNOB_SIZE,
            height: KNOB_SIZE,
            borderRadius: radius,
            backgroundColor: knobFill,
            border: `${knobEdgeW}px solid ${rgbaToCss(knobEdge)}`,
            transform: `translateX(${knobOffsetX}px)`,
            transition: 'transform 260ms cubic-bezier(0.22, 1, 0.36, 1), background-color 120ms ease-out',
          }}
        />
      </span>
    );
  }

  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={title}
      title={help}
      disabled={disabled}
      onClick={() => {
        if (!disabled) onChange(!checked);
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable ${className}` : 'woozy-focusable'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: showsLabel ? 'flex-start' : 'flex-end',
        gap: showsLabel ? SPACE.s : 0,
        minWidth: showsLabel ? undefined : 32,
        minHeight: HEIGHT.compact,
        padding: 0,
        border: 'none',
        background: 'transparent',
        color: rgbaToCss(ink.primary),
        borderRadius: ink.radius.compact,
        cursor: disabled ? 'default' : 'pointer',
        opacity: enabled ? 1 : OPACITY.disabled,
        whiteSpace: 'nowrap',
        ...style,
      }}
    >
      {trackElement}
      {showsLabel && (
        <span
          className="woozy-role-label"
          style={{
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: typo.fontWeight,
            letterSpacing: typo.letterSpacingPx,
            lineHeight: typo.lineHeightCss,
          }}
        >
          {title}
        </span>
      )}
    </button>
  );
}
