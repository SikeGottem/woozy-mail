// Writing Tone Chips & Inline Rewrite Bar mirroring macOS e8d10be (ToneStarterChip) + Quick Adjust + Undo rewrite for ComposeModal and ReplyPane.
import React, { useState, type CSSProperties } from 'react';
import { Bolt, FileText, MessageSquare, RotateCcw, Sun } from 'lucide-react';
import { LineField, ProgressDot, TextButton } from '../../components/ui';
import {
  choiceMark,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  STROKE,
  useInk,
  withAlpha,
} from '../../theme';
import {
  DEFAULT_TONE_STARTERS,
  QUICK_REWRITE_CHIPS,
  type WritingToneStarter,
} from './v14WritingBridge';

export interface WritingToneChipsProps {
  /** Tone starter presets loaded from `writing.tones` (defaults to canonical 4 macOS presets). */
  readonly tones?: readonly WritingToneStarter[];
  /** Currently active tone preset ID (applied to initial drafts and highlighted in chips). */
  readonly activeToneId: string;
  /** Called when a tone starter chip is clicked. If `hasText` is true and `onRewrite` is supplied, also offers/runs rewrite. */
  readonly onSelectTone: (tone: WritingToneStarter) => void;
  /** True when the draft editor currently has text that can be rewritten in place. */
  readonly hasText: boolean;
  /** Called to rewrite the current draft text with a short instruction or tone preset. */
  readonly onRewrite?: (params: { instruction: string; toneId?: string; label: string }) => void | Promise<void>;
  /** Busy label while an inline rewrite is in flight (`null` when idle). */
  readonly busyLabel?: string | null;
  /** Cancel an in-flight rewrite cleanly. */
  readonly onStopRewrite?: () => void;
  /** Non-null when an Undo-rewrite snapshot is available to restore `originalText`. */
  readonly canUndoRewrite?: boolean;
  readonly onUndoRewrite?: () => void;
  readonly disabled?: boolean;
  /** Show the quick rewrite row (`Shorter`, `Warmer`, `Direct`, `Polish`, `More formal`, `Friendlier` + custom field) when text exists. */
  readonly showQuickRewrite?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

function renderToneIcon(iconName: string, color: string): React.ReactElement {
  switch (iconName) {
    case 'bolt':
      return <Bolt size={11} strokeWidth={2} color={color} aria-hidden="true" />;
    case 'bubble.left.and.text.bubble.right':
      return <MessageSquare size={11} strokeWidth={2} color={color} aria-hidden="true" />;
    case 'doc.plaintext':
      return <FileText size={11} strokeWidth={2} color={color} aria-hidden="true" />;
    case 'sun.max':
    default:
      return <Sun size={11} strokeWidth={2} color={color} aria-hidden="true" />;
  }
}

export function WritingToneChips({
  tones = DEFAULT_TONE_STARTERS,
  activeToneId,
  onSelectTone,
  hasText,
  onRewrite,
  busyLabel = null,
  onStopRewrite,
  canUndoRewrite = false,
  onUndoRewrite,
  disabled = false,
  showQuickRewrite = true,
  className,
  style,
}: WritingToneChipsProps): React.ReactElement {
  const ink = useInk();
  const [hoveredToneId, setHoveredToneId] = useState<string | null>(null);
  const [customChange, setCustomChange] = useState('');

  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'label');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const isBusy = busyLabel !== null;
  const isCustomBusy = isBusy && busyLabel === 'custom';

  const runCustomRewrite = (): void => {
    const clean = customChange.trim();
    if (!clean || !onRewrite || isBusy || disabled || !hasText) return;
    void Promise.resolve(onRewrite({ instruction: clean, label: 'custom' })).then(() => {
      setCustomChange('');
    });
  };

  return (
    <div
      data-testid="writing-tone-chips"
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        width: '100%',
        ...style,
      }}
    >
      {/* Row 1: macOS e8d10be Tone Starter Chips (spacing 5px, px 7px, py 6px, 11px icon) */}
      <div
        role="group"
        aria-label="Writing tone"
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: 5,
          rowGap: 6,
        }}
      >
        {tones.map((starter) => {
          const active = activeToneId === starter.id;
          const hovered = hoveredToneId === starter.id;
          const inverted = active && ink.style.selection === 'inverted';
          const radius = ink.style.squareShapes ? 0 : ink.radius.compact;
          const iconColor = inverted
            ? rgbaToCss(ink.paper)
            : active
              ? rgbaToCss(ink.accentText)
              : rgbaToCss(ink.secondary);
          const textColor = inverted
            ? rgbaToCss(ink.paper)
            : active || hovered
              ? rgbaToCss(ink.primary)
              : rgbaToCss(ink.secondary);
          const bg = inverted
            ? rgbaToCss(ink.primary)
            : ink.style.controls === 'lined'
              ? hovered
                ? rgbaToCss(ink.hover)
                : 'transparent'
              : active
                ? ink.style.outline
                  ? rgbaToCss(ink.selection)
                  : rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.22 : 0.12))
                : hovered
                  ? rgbaToCss(ink.hover)
                  : rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.95 : 0.85)));
          const border =
            active && !inverted
              ? `${STROKE.focus}px solid ${rgbaToCss(choiceMark(ink))}`
              : ink.style.outline
                ? `${Math.min(ink.style.outline.width, 1.5)}px solid ${rgbaToCss(ink.style.outline.colour)}`
                : `${ink.increaseContrast || ink.style.controls === 'lined' ? STROKE.outline : 1}px solid ${rgbaToCss(
                    hovered ? withAlpha(ink.secondary, 0.55) : ink.rule
                  )}`;

          return (
            <button
              key={starter.id}
              type="button"
              aria-label={`${starter.title} tone`}
              aria-pressed={active}
              title={`Apply the ${starter.title.toLowerCase()} writing tone`}
              disabled={disabled || isBusy}
              onClick={() => onSelectTone(starter)}
              onMouseEnter={() => setHoveredToneId(starter.id)}
              onMouseLeave={() => setHoveredToneId((prev) => (prev === starter.id ? null : prev))}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 4,
                padding: '5px 7px',
                borderRadius: radius,
                backgroundColor: bg,
                border,
                color: textColor,
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                fontWeight: active ? 600 : 500,
                lineHeight: 1.2,
                whiteSpace: 'nowrap',
                cursor: disabled || isBusy ? 'default' : 'pointer',
                opacity: disabled ? 0.55 : 1,
                transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
              }}
            >
              {renderToneIcon(starter.icon, iconColor)}
              <span>{starter.title}</span>
            </button>
          );
        })}

        {canUndoRewrite && onUndoRewrite && (
          <TextButton
            title="Undo rewrite"
            icon={<RotateCcw size={12} strokeWidth={2} />}
            tone="quiet"
            size="compact"
            help="Restore draft text from before the last AI rewrite"
            onClick={onUndoRewrite}
            style={{ marginLeft: SPACE.xs }}
          />
        )}
      </div>

      {/* Row 2: Inline rewrite chips (Shorter, Warmer, Direct, Polish, More formal, Friendlier) + freeform change input */}
      {showQuickRewrite && hasText && onRewrite && (
        <div
          aria-label="Quick adjust reply"
          data-testid="quick-rewrite-bar"
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: SPACE.s + 2,
            rowGap: SPACE.xs,
          }}
        >
          {QUICK_REWRITE_CHIPS.map((chip) => {
            const chipBusy = busyLabel === chip.label;
            return (
              <TextButton
                key={chip.id}
                title={chipBusy ? 'Changing…' : chip.label}
                tone="accent"
                busy={chipBusy}
                disabled={disabled || (isBusy && !chipBusy)}
                help={chip.help}
                onClick={() =>
                  void onRewrite({
                    instruction: chip.instruction,
                    toneId: chip.toneId,
                    label: chip.label,
                  })
                }
              />
            );
          })}

          <div
            style={{
              flex: '1 1 230px',
              minWidth: 210,
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
            }}
          >
            <div style={{ flex: 1, minWidth: 0 }}>
              <LineField
                label="Say what to change"
                value={customChange}
                onChange={setCustomChange}
                placeholder="or say what to change"
                typeStyle="note"
                disabled={disabled || isBusy}
                onKeyDown={(e) => {
                  if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                  if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
                    if (customChange.trim()) {
                      e.preventDefault();
                      runCustomRewrite();
                    }
                  }
                }}
              />
            </div>

            {isBusy ? (
              <span
                role="status"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: SPACE.xs,
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                  whiteSpace: 'nowrap',
                }}
              >
                <ProgressDot decorative />
                <span>{isCustomBusy ? 'Changing…' : 'Rewriting…'}</span>
                {onStopRewrite && (
                  <TextButton
                    title="Stop"
                    tone="quiet"
                    size="compact"
                    help="Cancel rewriting and keep your current draft"
                    onClick={onStopRewrite}
                  />
                )}
              </span>
            ) : (
              <TextButton
                title="Change it"
                tone="accent"
                disabled={disabled || !customChange.trim()}
                help="Apply your change to the draft, Enter"
                onClick={runCustomRewrite}
              />
            )}
          </div>
        </div>
      )}
    </div>
  );
}
