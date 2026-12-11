// Crisp inline SVG icon renderer mapped to Woozy Mail icon names with ThemeStyle.iconWeight stroke fidelity.
import React, { type ReactNode } from 'react';
import { contrastInkOn, parseCssColor, rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { ICON_SIZE, type FontWeight, type MailInk } from '../../theme/types';

export type IconInput = string | ReactNode;

function weightToStrokeWidth(weight: FontWeight): number {
  switch (weight) {
    case 300:
      return 1.25;
    case 400:
      return 1.5;
    case 500:
      return 1.75;
    case 600:
      return 2.0;
    default:
      return 2.25;
  }
}

export interface MailIconProps {
  readonly icon: IconInput;
  readonly size?: number;
  readonly weight?: FontWeight;
  readonly color?: string;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

/**
 * Renders either an SF-symbol-compatible icon name (as a crisp 16×16-grid SVG respecting
 * `ink.style.iconWeight`) or a caller-provided ReactNode (e.g. a lucide-react element).
 */
export function MailIcon({
  icon,
  size = ICON_SIZE.control,
  weight = 500,
  color = 'currentColor',
  className,
  style,
}: MailIconProps): React.ReactElement | null {
  const ink = useInk();
  if (icon === null || icon === undefined || icon === false) return null;

  if (typeof icon !== 'string') {
    return (
      <span
        aria-hidden="true"
        className={className}
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: size,
          height: size,
          color,
          flexShrink: 0,
          ...style,
        }}
      >
        {icon}
      </span>
    );
  }

  const effectiveWeight: FontWeight = ink.style.iconWeight ?? weight;
  const sw = weightToStrokeWidth(effectiveWeight);

  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 16 16"
      fill="none"
      stroke={color}
      strokeWidth={sw}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      style={{ display: 'inline-block', flexShrink: 0, ...style }}
    >
      {renderGlyphPath(icon, color, ink)}
    </svg>
  );
}

function resolveCheckmarkStroke(circleColor: string, ink: MailInk): string {
  const parsed = parseCssColor(circleColor);
  if (parsed) {
    return rgbaToCss(contrastInkOn(parsed, ink.paper));
  }
  return rgbaToCss(ink.paper);
}

function renderGlyphPath(name: string, color: string, ink: MailInk): ReactNode {
  switch (name) {
    case 'arrow.right':
      return (
        <>
          <line x1="3" y1="8" x2="13" y2="8" />
          <polyline points="9 4 13 8 9 12" />
        </>
      );
    case 'arrow.left':
      return (
        <>
          <line x1="13" y1="8" x2="3" y2="8" />
          <polyline points="7 4 3 8 7 12" />
        </>
      );
    case 'arrow.up.right':
      return (
        <>
          <line x1="4.5" y1="11.5" x2="11.5" y2="4.5" />
          <polyline points="6 4.5 11.5 4.5 11.5 10" />
        </>
      );
    case 'arrow.down':
      return (
        <>
          <line x1="8" y1="3" x2="8" y2="13" />
          <polyline points="4 9 8 13 12 9" />
        </>
      );
    case 'chevron.down':
      return <polyline points="4 6 8 10 12 6" />;
    case 'chevron.up':
      return <polyline points="4 10 8 6 12 10" />;
    case 'chevron.right':
      return <polyline points="6 4 10 8 6 12" />;
    case 'chevron.left':
      return <polyline points="10 4 6 8 10 12" />;
    case 'chevron.up.chevron.down':
      return (
        <>
          <polyline points="5 6 8 3.2 11 6" />
          <polyline points="5 10 8 12.8 11 10" />
        </>
      );
    case 'xmark':
      return (
        <>
          <line x1="4" y1="4" x2="12" y2="12" />
          <line x1="12" y1="4" x2="4" y2="12" />
        </>
      );
    case 'plus':
      return (
        <>
          <line x1="8" y1="3" x2="8" y2="13" />
          <line x1="3" y1="8" x2="13" y2="8" />
        </>
      );
    case 'checkmark':
      return <polyline points="3.5 8.5 6.5 11.5 12.5 4.5" />;
    case 'checkmark.circle.fill':
      return (
        <>
          <circle cx="8" cy="8" r="6" fill={color} stroke="none" />
          <polyline
            points="5.2 8.2 7.1 10.1 10.9 6.1"
            stroke={resolveCheckmarkStroke(color, ink)}
            strokeWidth="1.8"
          />
        </>
      );
    case 'circle':
      return <circle cx="8" cy="8" r="5.5" />;
    case 'circle.dotted':
      return <circle cx="8" cy="8" r="5.5" strokeDasharray="2 2.2" />;
    case 'star':
      return (
        <polygon points="8 2.2 9.8 5.9 13.8 6.5 10.9 9.3 11.6 13.3 8 11.4 4.4 13.3 5.1 9.3 2.2 6.5 6.2 5.9 8 2.2" />
      );
    case 'star.fill':
      return (
        <polygon
          points="8 2.2 9.8 5.9 13.8 6.5 10.9 9.3 11.6 13.3 8 11.4 4.4 13.3 5.1 9.3 2.2 6.5 6.2 5.9 8 2.2"
          fill={color}
        />
      );
    case 'archivebox':
      return (
        <>
          <rect x="2.2" y="3" width="11.6" height="3" rx="0.8" />
          <path d="M3.2 6v6.5a1 1 0 0 0 1 1h7.6a1 1 0 0 0 1-1V6" />
          <line x1="6.5" y1="9" x2="9.5" y2="9" />
        </>
      );
    case 'clock':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <polyline points="8 4.8 8 8 10.4 9.6" />
        </>
      );
    case 'paperclip':
      return (
        <path d="M11.6 6.7l-4.5 4.5a2.1 2.1 0 0 1-3-3l5.3-5.3a3.2 3.2 0 0 1 4.5 4.5l-5.3 5.3a4.3 4.3 0 0 1-6.1-6.1l4.4-4.4" />
      );
    case 'doc':
      return (
        <>
          <path d="M4.2 2.2h4.6l3 3v8.6H4.2z" />
          <polyline points="8.8 2.2 8.8 5.2 11.8 5.2" />
        </>
      );
    case 'mappin':
      return (
        <>
          <path d="M8 13.8s4.2-3.7 4.2-6.8a4.2 4.2 0 1 0-8.4 0c0 3.1 4.2 6.8 4.2 6.8z" />
          <circle cx="8" cy="7" r="1.4" />
        </>
      );
    case 'text.alignleft':
      return (
        <>
          <line x1="2.5" y1="4" x2="13.5" y2="4" />
          <line x1="2.5" y1="8" x2="10.5" y2="8" />
          <line x1="2.5" y1="12" x2="12.5" y2="12" />
        </>
      );
    case 'repeat':
      return (
        <>
          <polyline points="11 2.8 13.2 5 11 7.2" />
          <path d="M2.8 7.5V6.2A1.2 1.2 0 0 1 4 5h9.2" />
          <polyline points="5 13.2 2.8 11 5 8.8" />
          <path d="M13.2 8.5v1.3A1.2 1.2 0 0 1 12 11H2.8" />
        </>
      );
    case 'bell':
      return (
        <>
          <path d="M4 10.8V7.2a4 4 0 1 1 8 0v3.6l1.3 1.4H2.7L4 10.8z" />
          <path d="M6.6 12.6a1.4 1.4 0 0 0 2.8 0" />
        </>
      );
    case 'magnifyingglass':
      return (
        <>
          <circle cx="7" cy="7" r="4.5" />
          <line x1="10.4" y1="10.4" x2="13.5" y2="13.5" />
        </>
      );
    case 'ellipsis':
      return (
        <>
          <circle cx="3.5" cy="8" r="1" fill={color} stroke="none" />
          <circle cx="8" cy="8" r="1" fill={color} stroke="none" />
          <circle cx="12.5" cy="8" r="1" fill={color} stroke="none" />
        </>
      );
    case 'square.and.pencil':
    case 'pencil.line':
      return (
        <>
          <path d="M11.4 2.6l2 2L6 12H4v-2l7.4-7.4z" />
          <line x1="3" y1="13.5" x2="13" y2="13.5" />
        </>
      );
    case 'arrow.clockwise':
      return (
        <>
          <path d="M13 8a5 5 0 1 1-1.4-3.5" />
          <polyline points="12.5 2.5 12.5 5.2 9.8 5.2" />
        </>
      );
    case 'arrowshape.turn.up.left':
      return (
        <>
          <polyline points="6.5 4.2 2.8 7.5 6.5 10.8" />
          <path d="M3.2 7.5H9.5a3.7 3.7 0 0 1 3.7 3.7v1.1" />
        </>
      );
    case 'arrowshape.turn.up.right':
      return (
        <>
          <polyline points="9.5 4.2 13.2 7.5 9.5 10.8" />
          <path d="M12.8 7.5H6.5a3.7 3.7 0 0 0-3.7 3.7v1.1" />
        </>
      );
    case 'calendar':
      return (
        <>
          <rect x="2.5" y="3.5" width="11" height="10" rx="1.2" />
          <line x1="2.5" y1="6.8" x2="13.5" y2="6.8" />
          <line x1="5.5" y1="2" x2="5.5" y2="4.5" />
          <line x1="10.5" y1="2" x2="10.5" y2="4.5" />
        </>
      );
    case 'checklist':
      return (
        <>
          <polyline points="2.5 4.8 4 6.2 6.5 3.5" />
          <line x1="8.5" y1="5" x2="13.5" y2="5" />
          <polyline points="2.5 10.8 4 12.2 6.5 9.5" />
          <line x1="8.5" y1="11" x2="13.5" y2="11" />
        </>
      );
    default:
      return <circle cx="8" cy="8" r="4" />;
  }
}
