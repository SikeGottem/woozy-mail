// Theme-adaptive email label pill and reading-pane removable label bar for all 20 Windows themes.
import React, { useRef, useState, type CSSProperties } from 'react';
import { Dot, MailIcon } from '../../components/ui';
import { useApp, type ResolvedSuggestedLabel } from '../../state/AppContext';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { ICON_SIZE, SPACE, STROKE, type RGBA } from '../../theme/types';
import type { InboxRow, MailLabel, SuggestedLabel } from '../../types/models';
import { resolveLabelSwatchColor, resolveLabelsForRow } from './labelPalette';

export interface MailLabelPillProps {
  readonly label: MailLabel;
  readonly compact?: boolean;
  readonly removable?: boolean;
  readonly active?: boolean;
  readonly invertedForeground?: RGBA | null;
  readonly onClick?: () => void;
  readonly onRemove?: () => void;
  readonly testId?: string;
  readonly style?: CSSProperties;
}

/**
 * Theme-adaptive email label pill honoring all 20 Woozy themes (`squareShapes`, `lined` controls,
 * `outline`, Increase Contrast, and inverted row surfaces).
 */
export function MailLabelPill({
  label,
  compact = false,
  removable = false,
  active = false,
  invertedForeground = null,
  onClick,
  onRemove,
  testId,
  style,
}: MailLabelPillProps): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState(false);

  const swatch = resolveLabelSwatchColor(label.colorHex, ink);
  const labelTypo = resolveRoleTypography(ink, 'small', 500, 'label');
  const isLined = ink.style.controls === 'lined';
  const radius = ink.style.squareShapes ? 0 : 9999;

  const backgroundColor = invertedForeground
    ? rgbaToCss(withAlpha(invertedForeground, 0.16))
    : isLined
      ? 'transparent'
      : active
        ? rgbaToCss(withAlpha(swatch, ink.isDark ? 0.28 : 0.18))
        : rgbaToCss(withAlpha(swatch, ink.isDark ? 0.2 : 0.11));

  const borderColor = invertedForeground
    ? rgbaToCss(withAlpha(invertedForeground, 0.35))
    : ink.style.outline
      ? rgbaToCss(ink.style.outline.colour)
      : active
        ? rgbaToCss(withAlpha(swatch, 0.65))
        : isLined || ink.increaseContrast
          ? rgbaToCss(ink.rule)
          : rgbaToCss(withAlpha(swatch, ink.isDark ? 0.4 : 0.3));

  const borderWidth = ink.style.outline
    ? Math.min(ink.style.outline.width, 1.25)
    : isLined || ink.increaseContrast
      ? STROKE.outline
      : Math.max(1, ink.hairline);

  const textColor = invertedForeground
    ? rgbaToCss(invertedForeground)
    : compact
      ? rgbaToCss(ink.secondary)
      : rgbaToCss(ink.primary);

  const dotColor = invertedForeground ?? swatch;

  return (
    <span
      data-testid={testId ?? `mail-label-pill-${label.id}`}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: compact ? 4 : 5,
        height: compact ? 18 : 22,
        paddingLeft: compact ? 6 : 7,
        paddingRight: removable ? 4 : compact ? 6 : 8,
        borderRadius: radius,
        backgroundColor,
        border: `${borderWidth}px solid ${borderColor}`,
        color: textColor,
        fontFamily: labelTypo.fontFamily,
        fontSize: compact ? 10.5 : 11.5,
        fontWeight: labelTypo.fontWeight,
        letterSpacing: labelTypo.letterSpacingPx,
        textTransform: labelTypo.uppercase ? 'uppercase' : undefined,
        lineHeight: 1.2,
        whiteSpace: 'nowrap',
        maxWidth: compact ? 132 : 200,
        boxSizing: 'border-box',
        transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
        ...style,
      }}
    >
      {onClick ? (
        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation();
            onClick();
          }}
          title={`Filter by ${label.name}`}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: compact ? 4 : 5,
            padding: 0,
            margin: 0,
            border: 'none',
            background: 'transparent',
            color: 'inherit',
            font: 'inherit',
            letterSpacing: 'inherit',
            textTransform: 'inherit',
            cursor: 'pointer',
            minWidth: 0,
          }}
        >
          <Dot color={dotColor} size={6} />
          <span
            style={{
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {label.name}
          </span>
        </button>
      ) : (
        <>
          <Dot color={dotColor} size={6} />
          <span
            style={{
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {label.name}
          </span>
        </>
      )}

      {removable && onRemove && (
        <button
          type="button"
          data-testid={`remove-label-btn-${label.id}`}
          aria-label={`Remove label ${label.name}`}
          title={`Remove ${label.name}`}
          onClick={(e) => {
            e.stopPropagation();
            onRemove();
          }}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 15,
            height: 15,
            padding: 0,
            margin: 0,
            border: 'none',
            borderRadius: ink.style.squareShapes ? 0 : 9999,
            backgroundColor: hovered
              ? rgbaToCss(invertedForeground ? withAlpha(invertedForeground, 0.2) : ink.hover)
              : 'transparent',
            color: rgbaToCss(invertedForeground ?? ink.secondary),
            opacity: hovered ? 1 : 0.72,
            cursor: 'pointer',
            flexShrink: 0,
            transition: 'opacity 120ms ease-out, background-color 120ms ease-out',
          }}
        >
          <MailIcon icon="xmark" size={9} color="currentColor" />
        </button>
      )}
    </span>
  );
}

interface SuggestedLabelChipProps {
  readonly label: MailLabel;
  readonly suggestion: SuggestedLabel;
  readonly onAccept: () => void;
  readonly onDismiss: () => void;
}

function SuggestedLabelChip({
  label,
  suggestion,
  onAccept,
  onDismiss,
}: SuggestedLabelChipProps): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState(false);

  const swatch = resolveLabelSwatchColor(label.colorHex, ink);
  const labelTypo = resolveRoleTypography(ink, 'small', 500, 'label');
  const isLined = ink.style.controls === 'lined';
  const radius = ink.style.squareShapes ? 0 : 9999;
  const pct = Math.round(Math.min(1, Math.max(0, suggestion.confidence)) * 100);
  const applyTooltip = `Suggested by AI (${pct}%) · Click to apply`;

  const backgroundColor = isLined
    ? 'transparent'
    : hovered
      ? rgbaToCss(withAlpha(swatch, ink.isDark ? 0.22 : 0.14))
      : rgbaToCss(withAlpha(swatch, ink.isDark ? 0.11 : 0.06));

  const borderColor = ink.style.outline
    ? rgbaToCss(ink.style.outline.colour)
    : hovered
      ? rgbaToCss(withAlpha(swatch, 0.75))
      : isLined || ink.increaseContrast
        ? rgbaToCss(ink.rule)
        : rgbaToCss(withAlpha(swatch, ink.isDark ? 0.5 : 0.42));

  const borderWidth = ink.style.outline
    ? Math.min(ink.style.outline.width, 1.25)
    : isLined || ink.increaseContrast
      ? STROKE.outline
      : Math.max(1, ink.hairline);

  return (
    <span
      data-testid={`reading-pane-suggested-label-${label.id}`}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 4,
        height: 22,
        paddingLeft: 7,
        paddingRight: 4,
        borderRadius: radius,
        backgroundColor,
        border: `${borderWidth}px dashed ${borderColor}`,
        color: rgbaToCss(hovered ? ink.primary : ink.secondary),
        fontFamily: labelTypo.fontFamily,
        fontSize: 11.5,
        fontWeight: labelTypo.fontWeight,
        letterSpacing: labelTypo.letterSpacingPx,
        textTransform: labelTypo.uppercase ? 'uppercase' : undefined,
        lineHeight: 1.2,
        whiteSpace: 'nowrap',
        maxWidth: 210,
        boxSizing: 'border-box',
        transition: 'background-color 120ms ease-out, border-color 120ms ease-out, color 120ms ease-out',
      }}
    >
      <button
        type="button"
        data-testid={`accept-suggested-label-${label.id}`}
        aria-label={`${applyTooltip} ${label.name}`}
        title={applyTooltip}
        onClick={(e) => {
          e.stopPropagation();
          onAccept();
        }}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: 4,
          padding: 0,
          margin: 0,
          border: 'none',
          background: 'transparent',
          color: 'inherit',
          font: 'inherit',
          letterSpacing: 'inherit',
          textTransform: 'inherit',
          cursor: 'pointer',
          minWidth: 0,
        }}
      >
        <MailIcon icon="sparkles" size={10} color={rgbaToCss(swatch)} />
        <span
          style={{
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          + {label.name}
        </span>
      </button>

      <button
        type="button"
        data-testid={`dismiss-suggested-label-${label.id}`}
        aria-label={`Dismiss suggestion for ${label.name}`}
        title="Dismiss suggestion"
        onClick={(e) => {
          e.stopPropagation();
          onDismiss();
        }}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: 15,
          height: 15,
          padding: 0,
          margin: 0,
          border: 'none',
          borderRadius: radius,
          backgroundColor: hovered ? rgbaToCss(ink.hover) : 'transparent',
          color: rgbaToCss(ink.secondary),
          opacity: hovered ? 1 : 0.72,
          cursor: 'pointer',
          flexShrink: 0,
          transition: 'opacity 120ms ease-out, background-color 120ms ease-out',
        }}
      >
        <MailIcon icon="xmark" size={9} color="currentColor" />
      </button>
    </span>
  );
}

export interface MailLabelBarProps {
  readonly row: InboxRow;
  readonly suggestedLabels?: readonly ResolvedSuggestedLabel[];
  /** False leaves out the "+ Label" button, where labels are added from a menu. */
  readonly adds?: boolean;
  readonly onAcceptSuggestion?: (label: MailLabel) => void;
  readonly onDismissSuggestion?: (label: MailLabel) => void;
  readonly onOpenPicker?: (anchorRect: DOMRect | null) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/**
 * Reading-pane label bar directly beneath the email subject: shows removable applied label pills,
 * 1-click AI-suggested label chips (with dismiss), and a compact `+ Label` trigger button.
 */
export function MailLabelBar({
  row,
  suggestedLabels: suggestedLabelsProp,
  adds = true,
  onAcceptSuggestion,
  onDismissSuggestion,
  onOpenPicker,
  className,
  style,
}: MailLabelBarProps): React.ReactElement {
  const ink = useInk();
  const {
    userLabels,
    activeUserLabelKey,
    setActiveUserLabelKey,
    toggleThreadLabel,
    openLabelPicker,
    getSuggestedLabelsForRow,
    acceptSuggestedLabel,
    dismissSuggestedLabel,
  } = useApp();
  const addBtnRef = useRef<HTMLButtonElement | null>(null);
  const [addHovered, setAddHovered] = useState(false);

  const applied = resolveLabelsForRow(row, userLabels);
  const suggestions = suggestedLabelsProp ?? getSuggestedLabelsForRow(row);
  const labelTypo = resolveRoleTypography(ink, 'small', 500, 'label');
  const radius = ink.style.squareShapes ? 0 : 9999;

  const handleOpen = (): void => {
    const rect = addBtnRef.current?.getBoundingClientRect() ?? null;
    if (onOpenPicker) {
      onOpenPicker(rect);
    } else {
      openLabelPicker(row.id, rect);
    }
  };

  return (
    <div
      data-testid="reading-pane-label-bar"
      className={className}
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        gap: SPACE.xs + 2,
        marginTop: SPACE.s,
        ...style,
      }}
    >
      {applied.map((label) => (
        <MailLabelPill
          key={label.key}
          label={label}
          removable
          active={activeUserLabelKey === label.key}
          testId={`reading-pane-label-pill-${label.id}`}
          onClick={() => setActiveUserLabelKey(label.key)}
          onRemove={() => void toggleThreadLabel(row.id, label)}
        />
      ))}

      {suggestions.map(({ label, suggestion }) => (
        <SuggestedLabelChip
          key={`suggested-${label.key}`}
          label={label}
          suggestion={suggestion}
          onAccept={() => {
            if (onAcceptSuggestion) onAcceptSuggestion(label);
            else void acceptSuggestedLabel(row.id, label);
          }}
          onDismiss={() => {
            if (onDismissSuggestion) onDismissSuggestion(label);
            else void dismissSuggestedLabel(row.id, label);
          }}
        />
      ))}

      {adds && (
        <button
          ref={addBtnRef}
          type="button"
          data-testid="reading-pane-add-label-btn"
          aria-label="Add or edit labels"
          title="Add or edit labels, L"
          onClick={handleOpen}
          onMouseEnter={() => setAddHovered(true)}
          onMouseLeave={() => setAddHovered(false)}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: 4,
            height: 22,
            padding: '0 8px',
            borderRadius: radius,
            border: `1px dashed ${rgbaToCss(addHovered ? ink.accentText : ink.rule)}`,
            backgroundColor: addHovered ? rgbaToCss(ink.hover) : 'transparent',
            color: rgbaToCss(addHovered ? ink.primary : ink.secondary),
            fontFamily: labelTypo.fontFamily,
            fontSize: 11,
            fontWeight: 500,
            lineHeight: 1.2,
            cursor: 'pointer',
            whiteSpace: 'nowrap',
            transition: 'background-color 120ms ease-out, border-color 120ms ease-out, color 120ms ease-out',
          }}
        >
          <MailIcon icon="tag" size={ICON_SIZE.inline - 1} color="currentColor" />
          <span>+ Label</span>
        </button>
      )}
    </div>
  );
}
