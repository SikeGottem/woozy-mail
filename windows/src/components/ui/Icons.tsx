// Crisp inline SVG icon renderer mapped to macOS v0.14.3 SF Symbol names with ThemeStyle.iconWeight stroke fidelity.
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
    // Arrows & Chevrons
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
    case 'arrow.down.circle':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <line x1="8" y1="5" x2="8" y2="10.8" />
          <polyline points="5.6 8.6 8 11 10.4 8.6" />
        </>
      );
    case 'arrow.left.and.right':
    case 'arrow.left.arrow.right':
      return (
        <>
          <line x1="2.8" y1="8" x2="13.2" y2="8" />
          <polyline points="5.2 5.4 2.6 8 5.2 10.6" />
          <polyline points="10.8 5.4 13.4 8 10.8 10.6" />
        </>
      );
    case 'arrow.up.and.down':
    case 'arrow.up.arrow.down':
      return (
        <>
          <line x1="8" y1="2.8" x2="8" y2="13.2" />
          <polyline points="5.4 5.2 8 2.6 10.6 5.2" />
          <polyline points="5.4 10.8 8 13.4 10.6 10.8" />
        </>
      );
    case 'arrow.up.left.and.arrow.down.right':
      return (
        <>
          <polyline points="6.5 3 3 3 3 6.5" />
          <line x1="3" y1="3" x2="7" y2="7" />
          <polyline points="9.5 13 13 13 13 9.5" />
          <line x1="13" y1="13" x2="9" y2="9" />
        </>
      );
    case 'arrow.clockwise':
      return (
        <>
          <path d="M13 8a5 5 0 1 1-1.4-3.5" />
          <polyline points="12.5 2.5 12.5 5.2 9.8 5.2" />
        </>
      );
    case 'arrow.counterclockwise':
    case 'arrow.counterclockwise.circle':
      return (
        <>
          <path d="M3 8a5 5 0 1 0 1.4-3.5" />
          <polyline points="3.5 2.5 3.5 5.2 6.2 5.2" />
        </>
      );
    case 'arrow.uturn.backward':
    case 'arrow.uturn.backward.circle':
      return (
        <>
          <polyline points="5.5 3.5 2.8 6.2 5.5 8.9" />
          <path d="M3.2 6.2h6.4a3.2 3.2 0 1 1 0 6.4H6.8" />
        </>
      );
    case 'arrow.uturn.forward':
      return (
        <>
          <polyline points="10.5 3.5 13.2 6.2 10.5 8.9" />
          <path d="M12.8 6.2H6.4a3.2 3.2 0 1 0 0 6.4h2.8" />
        </>
      );
    case 'arrow.triangle.branch':
      return (
        <>
          <circle cx="4.2" cy="3.6" r="1.4" />
          <circle cx="4.2" cy="12.4" r="1.4" />
          <circle cx="11.8" cy="6.2" r="1.4" />
          <line x1="4.2" y1="5" x2="4.2" y2="11" />
          <path d="M4.2 10.2c0-2.5 7.6-1.2 7.6-2.6" />
        </>
      );
    case 'arrowshape.turn.up.left':
      return (
        <>
          <polyline points="6.5 4.2 2.8 7.5 6.5 10.8" />
          <path d="M3.2 7.5H9.5a3.7 3.7 0 0 1 3.7 3.7v1.1" />
        </>
      );
    case 'arrowshape.turn.up.left.2':
      return (
        <>
          <polyline points="5.4 4.4 2.2 7.5 5.4 10.6" />
          <polyline points="8.4 4.4 5.2 7.5 8.4 10.6" />
          <path d="M5.8 7.5h4.4a3.2 3.2 0 0 1 3.2 3.2v1.3" />
        </>
      );
    case 'arrowshape.turn.up.right':
      return (
        <>
          <polyline points="9.5 4.2 13.2 7.5 9.5 10.8" />
          <path d="M12.8 7.5H6.5a3.7 3.7 0 0 0-3.7 3.7v1.1" />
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

    // Core marks & status
    case 'xmark':
      return (
        <>
          <line x1="4" y1="4" x2="12" y2="12" />
          <line x1="12" y1="4" x2="4" y2="12" />
        </>
      );
    case 'xmark.circle.fill':
      return (
        <>
          <circle cx="8" cy="8" r="6" fill={color} stroke="none" />
          <line x1="5.6" y1="5.6" x2="10.4" y2="10.4" stroke={resolveCheckmarkStroke(color, ink)} strokeWidth="1.6" />
          <line x1="10.4" y1="5.6" x2="5.6" y2="10.4" stroke={resolveCheckmarkStroke(color, ink)} strokeWidth="1.6" />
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
    case 'checkmark.circle':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <polyline points="5.3 8.2 7.1 10 10.8 6.1" />
        </>
      );
    case 'checkmark.circle.fill':
    case 'checkmark.seal.fill':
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
    case 'exclamationmark.circle':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <line x1="8" y1="5" x2="8" y2="8.6" />
          <circle cx="8" cy="11" r="0.6" fill={color} stroke="none" />
        </>
      );
    case 'exclamationmark.circle.fill':
      return (
        <>
          <circle cx="8" cy="8" r="6" fill={color} stroke="none" />
          <line x1="8" y1="4.8" x2="8" y2="8.7" stroke={resolveCheckmarkStroke(color, ink)} strokeWidth="1.7" />
          <circle cx="8" cy="11" r="0.85" fill={resolveCheckmarkStroke(color, ink)} stroke="none" />
        </>
      );
    case 'exclamationmark.triangle.fill':
      return (
        <>
          <path d="M8 2.4L14 13H2L8 2.4z" fill={color} stroke={color} strokeWidth="1" />
          <line x1="8" y1="6.2" x2="8" y2="9.4" stroke={resolveCheckmarkStroke(color, ink)} strokeWidth="1.6" />
          <circle cx="8" cy="11.3" r="0.75" fill={resolveCheckmarkStroke(color, ink)} stroke="none" />
        </>
      );
    case 'circle':
      return <circle cx="8" cy="8" r="5.5" />;
    case 'circle.dotted':
      return <circle cx="8" cy="8" r="5.5" strokeDasharray="2 2.2" />;
    case 'circle.lefthalf.filled':
      return (
        <>
          <circle cx="8" cy="8" r="5.6" />
          <path d="M8 2.4A5.6 5.6 0 0 0 8 13.6Z" fill={color} stroke="none" />
        </>
      );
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
    case 'flag.fill':
      return (
        <>
          <line x1="3.5" y1="2.5" x2="3.5" y2="13.5" />
          <path d="M3.5 3h8.8l-1.8 3 1.8 3H3.5z" fill={color} />
        </>
      );

    // Places, Mail & Writing
    case 'house':
      return (
        <>
          <path d="M2.2 7.8L8 2.8l5.8 5" />
          <path d="M3.8 6.8v6.1a.8.8 0 0 0 .8.8h6.8a.8.8 0 0 0 .8-.8V6.8" />
        </>
      );
    case 'envelope':
    case 'envelope.fill':
      return (
        <>
          <rect
            x="2"
            y="3.5"
            width="12"
            height="9"
            rx="1.4"
            fill={name === 'envelope.fill' ? color : 'none'}
          />
          <path
            d="M2.6 4.6L8 8.6l5.4-4"
            stroke={name === 'envelope.fill' ? resolveCheckmarkStroke(color, ink) : color}
          />
        </>
      );
    case 'envelope.open':
      return (
        <>
          <path d="M2.2 6.4L8 2.6l5.8 3.8v6.2a1 1 0 0 1-1 1H3.2a1 1 0 0 1-1-1V6.4z" />
          <path d="M2.6 6.8L8 10.2l5.4-3.4" />
        </>
      );
    case 'envelope.badge':
      return (
        <>
          <path d="M10 3.6H3.4A1.4 1.4 0 0 0 2 5v6.2a1.4 1.4 0 0 0 1.4 1.4h9.2a1.4 1.4 0 0 0 1.4-1.4V7.8" />
          <path d="M2.6 5.2L8 8.8l2.6-1.8" />
          <circle cx="12.6" cy="3.8" r="1.7" fill={color} stroke="none" />
        </>
      );
    case 'envelope.arrow.triangle.branch':
      return (
        <>
          <rect x="2" y="3.5" width="12" height="9" rx="1.4" />
          <path d="M2.6 4.8L8 8.6l5.4-3.8" />
        </>
      );
    case 'at':
      return (
        <>
          <circle cx="8" cy="8" r="2.4" />
          <path d="M10.4 8v.9a1.8 1.8 0 0 0 3.4.5 5.8 5.8 0 1 0-2.6 3.7" />
        </>
      );
    case 'paperplane':
      return (
        <>
          <path d="M13.6 2.4L2.4 7.1l4.4 1.8 1.8 4.7 5-11.2z" />
          <line x1="6.8" y1="8.9" x2="13.4" y2="2.6" />
        </>
      );
    case 'archivebox':
      return (
        <>
          <rect x="2.2" y="3" width="11.6" height="3" rx="0.8" />
          <path d="M3.2 6v6.5a1 1 0 0 0 1 1h7.6a1 1 0 0 0 1-1V6" />
          <line x1="6.5" y1="9" x2="9.5" y2="9" />
        </>
      );
    case 'tray':
    case 'tray.full':
    case 'tray.2':
    case 'tray.and.arrow.down':
      return (
        <>
          <path d="M2.4 9.2l1.4-5.2h8.4l1.4 5.2v3.2a1 1 0 0 1-1 1H3.4a1 1 0 0 1-1-1V9.2z" />
          <path d="M2.6 9.2h3.1l1 1.6h2.6l1-1.6h3.1" />
        </>
      );
    case 'square.and.pencil':
    case 'pencil.line':
    case 'pencil.circle.fill':
      return (
        <>
          <path d="M11.4 2.6l2 2L6 12H4v-2l7.4-7.4z" />
          <line x1="3" y1="13.5" x2="13" y2="13.5" />
        </>
      );
    case 'signature':
      return (
        <>
          <path d="M2.5 11.2c1.2-3.4 2.8-6.4 3.6-6.4.8 0 .2 5.4 1.4 5.4s2.1-2.6 3-2.6c.7 0 .8 1.6 1.6 1.6h1.4" />
          <line x1="2.5" y1="13.4" x2="13.5" y2="13.4" />
        </>
      );
    case 'paperclip':
      return (
        <path d="M11.6 6.7l-4.5 4.5a2.1 2.1 0 0 1-3-3l5.3-5.3a3.2 3.2 0 0 1 4.5 4.5l-5.3 5.3a4.3 4.3 0 0 1-6.1-6.1l4.4-4.4" />
      );
    case 'doc':
    case 'doc.plaintext':
      return (
        <>
          <path d="M4.2 2.2h4.6l3 3v8.6H4.2z" />
          <polyline points="8.8 2.2 8.8 5.2 11.8 5.2" />
          {name === 'doc.plaintext' && (
            <>
              <line x1="6" y1="8.2" x2="10" y2="8.2" />
              <line x1="6" y1="10.8" x2="9.2" y2="10.8" />
            </>
          )}
        </>
      );
    case 'folder':
      return (
        <path d="M2.2 4.2a1 1 0 0 1 1-1h3.2l1.4 1.6h5a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1H3.2a1 1 0 0 1-1-1V4.2z" />
      );
    case 'text.alignleft':
      return (
        <>
          <line x1="2.5" y1="4" x2="13.5" y2="4" />
          <line x1="2.5" y1="8" x2="10.5" y2="8" />
          <line x1="2.5" y1="12" x2="12.5" y2="12" />
        </>
      );
    case 'text.quote':
    case 'quote.bubble':
      return (
        <>
          <path d="M3.2 6.8h3v3.2H3.6v-2.2c0-1.6.9-2.8 2.4-3.4" />
          <path d="M9.4 6.8h3v3.2H9.8v-2.2c0-1.6.9-2.8 2.4-3.4" />
        </>
      );
    case 'text.badge.checkmark':
      return (
        <>
          <line x1="2.5" y1="4.2" x2="12.5" y2="4.2" />
          <line x1="2.5" y1="7.8" x2="8.5" y2="7.8" />
          <polyline points="8.8 11 10.6 12.8 13.8 9.2" />
        </>
      );
    case 'text.insert':
      return (
        <>
          <line x1="3" y1="4" x2="13" y2="4" />
          <line x1="3" y1="8" x2="10" y2="8" />
          <line x1="11.5" y1="10" x2="11.5" y2="14" />
          <line x1="9.5" y1="12" x2="13.5" y2="12" />
        </>
      );
    case 'textformat.size':
      return (
        <>
          <path d="M2.2 12L4.8 5.2 7.4 12" />
          <line x1="3.1" y1="9.8" x2="6.5" y2="9.8" />
          <path d="M8.8 12l2.1-5.2L13 12" />
          <line x1="9.5" y1="10.2" x2="12.3" y2="10.2" />
        </>
      );
    case 'tag':
      return (
        <>
          <path d="M2.5 8.2V3.5a1 1 0 0 1 1-1h4.7l5.3 5.3a1 1 0 0 1 0 1.4l-4.3 4.3a1 1 0 0 1-1.4 0L2.5 8.2z" />
          <circle cx="5.4" cy="5.4" r="0.9" fill={color} stroke="none" />
        </>
      );

    // Calendar, Time & Tasks
    case 'calendar':
    case 'calendar.circle':
    case 'calendar.day.timeline.left':
      return (
        <>
          <rect x="2.5" y="3.5" width="11" height="10" rx="1.2" />
          <line x1="2.5" y1="6.8" x2="13.5" y2="6.8" />
          <line x1="5.5" y1="2" x2="5.5" y2="4.5" />
          <line x1="10.5" y1="2" x2="10.5" y2="4.5" />
        </>
      );
    case 'calendar.badge.plus':
      return (
        <>
          <path d="M12.5 7.8V4.6a1.1 1.1 0 0 0-1.1-1.1H3.6a1.1 1.1 0 0 0-1.1 1.1v7.6a1.1 1.1 0 0 0 1.1 1.1h4.6" />
          <line x1="2.5" y1="6.6" x2="12.5" y2="6.6" />
          <line x1="11.6" y1="9.5" x2="11.6" y2="13.9" />
          <line x1="9.4" y1="11.7" x2="13.8" y2="11.7" />
        </>
      );
    case 'calendar.badge.clock':
    case 'calendar.badge.checkmark':
      return (
        <>
          <path d="M12.5 7.4V4.6a1.1 1.1 0 0 0-1.1-1.1H3.6a1.1 1.1 0 0 0-1.1 1.1v7.6a1.1 1.1 0 0 0 1.1 1.1h4" />
          <line x1="2.5" y1="6.6" x2="12.5" y2="6.6" />
          <circle cx="11.4" cy="11.4" r="2.6" />
          <polyline points="11.4 10.2 11.4 11.4 12.4 12" />
        </>
      );
    case 'clock':
    case 'clock.fill':
    case 'clock.badge.plus':
    case 'clock.arrow.circlepath':
    case 'timer':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <polyline points="8 4.8 8 8 10.4 9.6" />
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
    case 'mappin':
      return (
        <>
          <path d="M8 13.8s4.2-3.7 4.2-6.8a4.2 4.2 0 1 0-8.4 0c0 3.1 4.2 6.8 4.2 6.8z" />
          <circle cx="8" cy="7" r="1.4" />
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
    case 'globe':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <ellipse cx="8" cy="8" rx="2.6" ry="5.8" />
          <line x1="2.4" y1="8" x2="13.6" y2="8" />
        </>
      );

    // Notifications, Privacy & Appearance
    case 'bell':
    case 'bell.badge':
      return (
        <>
          <path d="M4 10.8V7.2a4 4 0 1 1 8 0v3.6l1.3 1.4H2.7L4 10.8z" />
          <path d="M6.6 12.6a1.4 1.4 0 0 0 2.8 0" />
          {name === 'bell.badge' && <circle cx="12.2" cy="3.6" r="1.5" fill={color} stroke="none" />}
        </>
      );
    case 'bell.slash':
      return (
        <>
          <path d="M4 10.8V7.2a4 4 0 0 1 6.8-2.8" />
          <path d="M12 7.8v3l1.3 1.4H2.7L4 10.8" />
          <line x1="2.5" y1="2.5" x2="13.5" y2="13.5" />
        </>
      );
    case 'moon':
    case 'moon.fill':
    case 'moon.zzz':
    case 'zzz':
      return (
        <path
          d="M12.6 9.8A5.2 5.2 0 0 1 6.2 3.4a5.4 5.4 0 1 0 6.4 6.4z"
          fill={name === 'moon.fill' ? color : 'none'}
        />
      );
    case 'sun.max':
    case 'sun.max.fill':
      return (
        <>
          <circle cx="8" cy="8" r="2.8" fill={name === 'sun.max.fill' ? color : 'none'} />
          <line x1="8" y1="2" x2="8" y2="3.4" />
          <line x1="8" y1="12.6" x2="8" y2="14" />
          <line x1="2" y1="8" x2="3.4" y2="8" />
          <line x1="12.6" y1="8" x2="14" y2="8" />
          <line x1="3.8" y1="3.8" x2="4.8" y2="4.8" />
          <line x1="11.2" y1="11.2" x2="12.2" y2="12.2" />
          <line x1="12.2" y1="3.8" x2="11.2" y2="4.8" />
          <line x1="4.8" y1="11.2" x2="3.8" y2="12.2" />
        </>
      );
    case 'sunrise':
    case 'sunrise.fill':
    case 'sunset.fill':
      return (
        <>
          <path d="M4.2 11a3.8 3.8 0 0 1 7.6 0" />
          <line x1="2" y1="11" x2="14" y2="11" />
          <line x1="8" y1="3.2" x2="8" y2="5.4" />
          <line x1="3.8" y1="6.4" x2="5" y2="7.4" />
          <line x1="12.2" y1="6.4" x2="11" y2="7.4" />
        </>
      );
    case 'paintpalette':
    case 'swatchpalette':
    case 'paintbrush.pointed':
      return (
        <>
          <path d="M8 2.4a5.6 5.6 0 1 0 0 11.2h.9a1.4 1.4 0 0 0 1.4-1.4c0-.4-.2-.8-.4-1.1-.2-.3-.1-.8.4-.8h1.3a2 2 0 0 0 2-2A5.6 5.6 0 0 0 8 2.4z" />
          <circle cx="5.4" cy="7.4" r="0.7" fill={color} stroke="none" />
          <circle cx="7.4" cy="5.2" r="0.7" fill={color} stroke="none" />
          <circle cx="10.2" cy="5.8" r="0.7" fill={color} stroke="none" />
        </>
      );
    case 'eyedropper':
      return (
        <>
          <path d="M11.6 2.8l1.6 1.6-1.8 1.8.8.8-1.1 1.1-.8-.8-4.5 4.5-2.6.8.8-2.6 4.5-4.5-.8-.8L8.8 3.6l.8.8 2-1.6z" />
        </>
      );
    case 'sparkles':
      return (
        <>
          <path d="M8 2.2l1.2 3.8L13 7.2 9.2 8.4 8 12.2 6.8 8.4 3 7.2 6.8 6 8 2.2z" />
          <path d="M12.6 10.6l.5 1.4 1.4.5-1.4.5-.5 1.4-.5-1.4-1.4-.5 1.4-.5.5-1.4z" />
        </>
      );
    case 'bolt':
    case 'bolt.fill':
      return (
        <polygon
          points="9 2 3.5 9 7.8 9 7 14 12.5 7 8.2 7 9 2"
          fill={name === 'bolt.fill' ? color : 'none'}
        />
      );
    case 'cpu':
      return (
        <>
          <rect x="4.5" y="4.5" width="7" height="7" rx="1" />
          <line x1="6.5" y1="2.2" x2="6.5" y2="4.5" />
          <line x1="9.5" y1="2.2" x2="9.5" y2="4.5" />
          <line x1="6.5" y1="11.5" x2="6.5" y2="13.8" />
          <line x1="9.5" y1="11.5" x2="9.5" y2="13.8" />
          <line x1="2.2" y1="6.5" x2="4.5" y2="6.5" />
          <line x1="2.2" y1="9.5" x2="4.5" y2="9.5" />
          <line x1="11.5" y1="6.5" x2="13.8" y2="6.5" />
          <line x1="11.5" y1="9.5" x2="13.8" y2="9.5" />
        </>
      );
    case 'server.rack':
      return (
        <>
          <rect x="2.5" y="2.8" width="11" height="4.2" rx="0.9" />
          <rect x="2.5" y="9" width="11" height="4.2" rx="0.9" />
          <circle cx="5" cy="4.9" r="0.6" fill={color} stroke="none" />
          <circle cx="5" cy="11.1" r="0.6" fill={color} stroke="none" />
        </>
      );
    case 'lock.fill':
    case 'lock.shield':
    case 'checkmark.shield':
    case 'checkmark.shield.fill':
      return (
        <>
          <path
            d="M8 2.2l5 1.9v3.7c0 3.1-2.1 5.1-5 6.1-2.9-1-5-3-5-6.1V4.1l5-1.9z"
            fill={name === 'checkmark.shield.fill' ? color : 'none'}
          />
          {(name === 'checkmark.shield' || name === 'checkmark.shield.fill') && (
            <polyline
              points="5.8 8.2 7.3 9.7 10.4 6.5"
              stroke={name === 'checkmark.shield.fill' ? resolveCheckmarkStroke(color, ink) : color}
            />
          )}
        </>
      );
    case 'eye':
      return (
        <>
          <path d="M1.8 8s2.4-4 6.2-4 6.2 4 6.2 4-2.4 4-6.2 4-6.2-4-6.2-4z" />
          <circle cx="8" cy="8" r="1.7" />
        </>
      );
    case 'eye.slash':
      return (
        <>
          <path d="M3.2 5.4A7.6 7.6 0 0 0 1.8 8s2.4 4 6.2 4a6.4 6.4 0 0 0 3-.8" />
          <path d="M6.4 4.2A6.5 6.5 0 0 1 8 4c3.8 0 6.2 4 6.2 4a8.2 8.2 0 0 1-1.3 1.7" />
          <line x1="2.4" y1="2.4" x2="13.6" y2="13.6" />
        </>
      );

    // Controls, Layout, Search & System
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
    case 'gearshape':
      return (
        <>
          <circle cx="8" cy="8" r="2.2" />
          <path d="M13 8a5 5 0 0 0-.08-.85l1.3-1-1.2-2.06-1.56.5a5 5 0 0 0-1.44-.84L9.68 2.2H7.32l-.34 1.55a5 5 0 0 0-1.44.84l-1.56-.5-1.2 2.06 1.3 1a5.2 5.2 0 0 0 0 1.7l-1.3 1 1.2 2.06 1.56-.5a5 5 0 0 0 1.44.84l.34 1.55h2.36l.34-1.55a5 5 0 0 0 1.44-.84l1.56.5 1.2-2.06-1.3-1c.05-.28.08-.56.08-.85z" />
        </>
      );
    case 'slider.horizontal.3':
      return (
        <>
          <line x1="2.5" y1="4.5" x2="13.5" y2="4.5" />
          <circle cx="5.5" cy="4.5" r="1.3" fill={rgbaToCss(ink.paper)} />
          <line x1="2.5" y1="8" x2="13.5" y2="8" />
          <circle cx="10.5" cy="8" r="1.3" fill={rgbaToCss(ink.paper)} />
          <line x1="2.5" y1="11.5" x2="13.5" y2="11.5" />
          <circle cx="6.5" cy="11.5" r="1.3" fill={rgbaToCss(ink.paper)} />
        </>
      );
    case 'command':
    case 'keyboard':
      return (
        <>
          <rect x="2" y="4" width="12" height="8" rx="1.4" />
          <line x1="4.5" y1="6.8" x2="5.5" y2="6.8" />
          <line x1="7.5" y1="6.8" x2="8.5" y2="6.8" />
          <line x1="10.5" y1="6.8" x2="11.5" y2="6.8" />
          <line x1="5" y1="9.6" x2="11" y2="9.6" />
        </>
      );
    case 'square.grid.2x2':
    case 'rectangle.grid.3x2':
      return (
        <>
          <rect x="2.5" y="2.5" width="4.5" height="4.5" rx="0.8" />
          <rect x="9" y="2.5" width="4.5" height="4.5" rx="0.8" />
          <rect x="2.5" y="9" width="4.5" height="4.5" rx="0.8" />
          <rect x="9" y="9" width="4.5" height="4.5" rx="0.8" />
        </>
      );
    case 'square.stack':
    case 'square.3.layers.3d':
      return (
        <>
          <polygon points="8 2.4 13.6 5.5 8 8.6 2.4 5.5 8 2.4" />
          <polyline points="2.4 8.5 8 11.6 13.6 8.5" />
          <polyline points="2.4 11.2 8 14 13.6 11.2" />
        </>
      );
    case 'sidebar.left':
    case 'rectangle.split.2x1':
      return (
        <>
          <rect x="2.2" y="3" width="11.6" height="10" rx="1.2" />
          <line x1="6.2" y1="3" x2="6.2" y2="13" />
        </>
      );
    case 'sidebar.right':
      return (
        <>
          <rect x="2.2" y="3" width="11.6" height="10" rx="1.2" />
          <line x1="9.8" y1="3" x2="9.8" y2="13" />
        </>
      );
    case 'rectangle.split.3x1':
      return (
        <>
          <rect x="2" y="3" width="12" height="10" rx="1.2" />
          <line x1="6" y1="3" x2="6" y2="13" />
          <line x1="10" y1="3" x2="10" y2="13" />
        </>
      );
    case 'line.3.horizontal.decrease':
    case 'line.3.horizontal.decrease.circle':
      return (
        <>
          <line x1="2.5" y1="4.5" x2="13.5" y2="4.5" />
          <line x1="4.5" y1="8" x2="11.5" y2="8" />
          <line x1="6.5" y1="11.5" x2="9.5" y2="11.5" />
        </>
      );
    case 'list.bullet.below.rectangle':
    case 'menubar.rectangle':
    case 'menubar.dock.rectangle':
    case 'macwindow':
    case 'desktopcomputer':
      return (
        <>
          <rect x="2.2" y="3" width="11.6" height="9.4" rx="1.3" />
          <line x1="2.2" y1="6" x2="13.8" y2="6" />
        </>
      );
    case 'photo':
    case 'photo.badge.checkmark':
    case 'photo.on.rectangle.angled':
      return (
        <>
          <rect x="2.2" y="3" width="11.6" height="10" rx="1.2" />
          <circle cx="5.5" cy="6.2" r="1" />
          <polyline points="2.8 11.4 6.2 8.2 9 10.6 11 8.8 13.4 11.4" />
        </>
      );
    case 'person.fill':
    case 'person.2':
    case 'person.text.rectangle':
      return (
        <>
          <circle cx="8" cy="5.4" r="2.3" />
          <path d="M3.2 13.4a4.8 4.8 0 0 1 9.6 0" />
        </>
      );
    case 'bubble.left.and.text.bubble.right':
      return (
        <>
          <path d="M2.5 4.2h8.2a1 1 0 0 1 1 1v4.6a1 1 0 0 1-1 1H6.2L3.5 13v-2.2h-1a1 1 0 0 1-1-1V5.2a1 1 0 0 1 1-1z" />
        </>
      );
    case 'book':
    case 'newspaper':
      return (
        <>
          <path d="M2.5 3.4h4.5a1.5 1.5 0 0 1 1 1.4v8.4a1.5 1.5 0 0 0-1-1H2.5V3.4z" />
          <path d="M13.5 3.4H9a1.5 1.5 0 0 0-1 1.4v8.4a1.5 1.5 0 0 1 1-1h4.5V3.4z" />
        </>
      );
    case 'square.and.arrow.down':
      return (
        <>
          <line x1="8" y1="2.4" x2="8" y2="9.8" />
          <polyline points="5.5 7.4 8 9.9 10.5 7.4" />
          <path d="M3 10.2v2.4a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1v-2.4" />
        </>
      );
    case 'icloud':
      return (
        <path d="M4.6 12.2h7a2.4 2.4 0 0 0 .4-4.7A3.6 3.6 0 0 0 5.1 6.8a2.7 2.7 0 0 0-.5 5.4z" />
      );
    case 'g.circle.fill':
      return (
        <>
          <circle cx="8" cy="8" r="5.8" />
          <path d="M10.4 6.2A3 3 0 1 0 11 8.4H8.2" />
        </>
      );
    case 'building.2':
      return (
        <>
          <rect x="3" y="3" width="5.5" height="10.5" rx="0.5" />
          <rect x="8.5" y="6" width="4.5" height="7.5" rx="0.5" />
          <line x1="5.2" y1="5.5" x2="6.2" y2="5.5" />
          <line x1="5.2" y1="8" x2="6.2" y2="8" />
        </>
      );
    case 'graduationcap':
      return (
        <>
          <polygon points="8 3.2 14 6.4 8 9.6 2 6.4 8 3.2" />
          <path d="M4.6 8v3.1c0 .9 1.5 1.7 3.4 1.7s3.4-.8 3.4-1.7V8" />
        </>
      );
    case 'video.fill':
    case 'camera':
      return (
        <>
          <rect x="2.2" y="4.5" width="8.2" height="7" rx="1.2" />
          <polygon points="10.4 6.8 13.8 5 13.8 11 10.4 9.2" />
        </>
      );
    case 'app.badge':
      return (
        <>
          <rect x="2.6" y="3.2" width="10.4" height="10.4" rx="2.2" />
          <circle cx="12.2" cy="3.8" r="1.7" fill={color} stroke="none" />
        </>
      );
    case 'accessibility':
      return (
        <>
          <circle cx="8" cy="4" r="1.2" />
          <line x1="3.5" y1="6.8" x2="12.5" y2="6.8" />
          <line x1="8" y1="6.8" x2="8" y2="10" />
          <line x1="8" y1="10" x2="5.5" y2="13.5" />
          <line x1="8" y1="10" x2="10.5" y2="13.5" />
        </>
      );
    case 'drop.halffull':
      return (
        <path d="M8 2.4S3.8 7 3.8 9.8a4.2 4.2 0 1 0 8.4 0C12.2 7 8 2.4 8 2.4z" />
      );
    default:
      return <circle cx="8" cy="8" r="4" />;
  }
}
