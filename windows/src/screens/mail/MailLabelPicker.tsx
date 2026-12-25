// Portalled floating Label Picker popover with instant search, checkboxes, keyboard navigation, and inline create with color swatches.
import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Dot, FloatingCard, MailButton, MailIcon, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { choiceMark, contrastInkOn, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { InkScope, useInk } from '../../theme/ThemeProvider';
import { ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type { InboxRow, MailLabel } from '../../types/models';
import {
  MAIL_LABEL_SWATCHES,
  resolveLabelSwatchColor,
  validateLabelNameClient,
} from './labelPalette';

export interface MailLabelPickerProps {
  /** Thread row being labelled. When null, picker renders nothing. */
  readonly row: InboxRow | null;
  /** Optional bounding rect to anchor and auto-flip the popover. */
  readonly anchorRect?: DOMRect | null;
  /** Called when the picker is dismissed (Esc or click outside). */
  readonly onClose: () => void;
}

const PICKER_WIDTH = 272;
/** Its height before it has been drawn. */
const ESTIMATED_HEIGHT = 330;

function normalizeFold(text: string): string {
  return text
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
}

export function MailLabelPicker({
  row,
  anchorRect,
  onClose,
}: MailLabelPickerProps): React.ReactElement | null {
  const ink = useInk();
  const {
    userLabels,
    toggleThreadLabel,
    createUserLabel,
    getSuggestedLabelsForRow,
    acceptSuggestedLabel,
  } = useApp();

  const [query, setQuery] = useState('');
  const [highlightedIndex, setHighlightedIndex] = useState(0);
  const [creating, setCreating] = useState(false);
  const [newName, setNewName] = useState('');
  const [selectedColor, setSelectedColor] = useState<string>(MAIL_LABEL_SWATCHES[7].hex); // Cobalt
  const [errorText, setErrorText] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  const popoverRef = useRef<HTMLDivElement | null>(null);
  const [height, setHeight] = useState(ESTIMATED_HEIGHT);
  useLayoutEffect(() => {
    const drawn = popoverRef.current?.offsetHeight ?? 0;
    if (drawn > 0) setHeight(drawn);
  });
  const searchRef = useRef<HTMLInputElement | null>(null);
  const createInputRef = useRef<HTMLInputElement | null>(null);

  // Reset state whenever target thread changes
  useEffect(() => {
    if (!row) return;
    setQuery('');
    setHighlightedIndex(0);
    setCreating(false);
    setNewName('');
    setSelectedColor(MAIL_LABEL_SWATCHES[7].hex);
    setErrorText(null);
    setSaving(false);
    const raf = requestAnimationFrame(() => {
      searchRef.current?.focus();
    });
    return () => cancelAnimationFrame(raf);
  }, [row?.id]);

  // Focus inline create input when switching into create mode
  useEffect(() => {
    if (!creating) return;
    const raf = requestAnimationFrame(() => {
      createInputRef.current?.focus();
    });
    return () => cancelAnimationFrame(raf);
  }, [creating]);

  const accountLabels = useMemo<MailLabel[]>(() => {
    if (!row) return [];
    return userLabels.filter((l) => l.accountId === row.account.id);
  }, [row, userLabels]);

  const trimmedQuery = query.trim();

  const visibleSuggestions = useMemo(() => {
    if (!row || trimmedQuery.length > 0) return [];
    return getSuggestedLabelsForRow(row);
  }, [row, trimmedQuery, getSuggestedLabelsForRow]);

  const filteredLabels = useMemo<MailLabel[]>(() => {
    if (!trimmedQuery) return accountLabels;
    const needle = normalizeFold(trimmedQuery);
    return accountLabels.filter((l) => normalizeFold(l.name).includes(needle));
  }, [accountLabels, trimmedQuery]);

  const exactMatchExists = useMemo(() => {
    if (!trimmedQuery) return false;
    const needle = normalizeFold(trimmedQuery);
    return accountLabels.some((l) => normalizeFold(l.name) === needle);
  }, [accountLabels, trimmedQuery]);

  const showQuickCreateRow = trimmedQuery.length > 0 && !exactMatchExists;
  const labelStartIndex = visibleSuggestions.length;
  const createRowIndex = labelStartIndex + filteredLabels.length;
  // Navigable rows: suggested rows (when query is empty) + filteredLabels + quick create / "+ New label" footer row
  const totalNavigableCount = createRowIndex + 1;

  useEffect(() => {
    setHighlightedIndex((prev) =>
      totalNavigableCount === 0 ? 0 : Math.min(prev, totalNavigableCount - 1)
    );
  }, [totalNavigableCount]);

  // Click-outside dismissal
  useEffect(() => {
    if (!row) return;
    const onMouseDown = (e: MouseEvent): void => {
      if (popoverRef.current && !popoverRef.current.contains(e.target as Node)) {
        onClose();
      }
    };
    document.addEventListener('mousedown', onMouseDown);
    return () => document.removeEventListener('mousedown', onMouseDown);
  }, [row, onClose]);

  const openInlineCreate = (prefill: string): void => {
    setNewName(prefill);
    setErrorText(null);
    setCreating(true);
  };

  const handleSubmitCreate = async (): Promise<void> => {
    if (!row || saving) return;
    const validationErr = validateLabelNameClient(newName);
    if (validationErr) {
      setErrorText(validationErr);
      return;
    }
    setSaving(true);
    setErrorText(null);
    try {
      await createUserLabel({
        accountId: row.account.id,
        name: newName.trim(),
        colorHex: selectedColor,
        applyToThreadKey: row.id,
      });
      setCreating(false);
      setNewName('');
      setQuery('');
      requestAnimationFrame(() => searchRef.current?.focus());
    } catch (err) {
      setErrorText(err instanceof Error ? err.message : 'Could not create label.');
    } finally {
      setSaving(false);
    }
  };

  // Capture-phase keyboard handler for Esc, Up/Down, Enter
  useEffect(() => {
    if (!row) return;
    const onKeyDown = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        if (creating) {
          setCreating(false);
          setErrorText(null);
          requestAnimationFrame(() => searchRef.current?.focus());
        } else {
          onClose();
        }
        return;
      }

      if (creating) return;

      if (e.key === 'ArrowDown') {
        e.preventDefault();
        e.stopPropagation();
        setHighlightedIndex((prev) => (prev + 1) % Math.max(1, totalNavigableCount));
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        e.stopPropagation();
        setHighlightedIndex(
          (prev) => (prev - 1 + Math.max(1, totalNavigableCount)) % Math.max(1, totalNavigableCount)
        );
      } else if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        if (highlightedIndex < labelStartIndex) {
          const suggested = visibleSuggestions[highlightedIndex];
          if (suggested) void acceptSuggestedLabel(row.id, suggested.label);
        } else if (highlightedIndex < createRowIndex) {
          const target = filteredLabels[highlightedIndex - labelStartIndex];
          if (target) void toggleThreadLabel(row.id, target);
        } else {
          openInlineCreate(showQuickCreateRow ? trimmedQuery : '');
        }
      }
    };
    document.addEventListener('keydown', onKeyDown, true);
    return () => document.removeEventListener('keydown', onKeyDown, true);
  }, [
    row,
    creating,
    onClose,
    totalNavigableCount,
    highlightedIndex,
    labelStartIndex,
    createRowIndex,
    visibleSuggestions,
    filteredLabels,
    acceptSuggestedLabel,
    toggleThreadLabel,
    showQuickCreateRow,
    trimmedQuery,
  ]);

  if (!row || typeof document === 'undefined') return null;

  const appliedSet = new Set(row.thread.labelIds ?? []);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'label');
  const boxRadius = ink.style.squareShapes ? 0 : ink.radius.compact;
  const checkRadius = ink.style.squareShapes ? 0 : 4;

  // Compute auto-flipped viewport coordinates
  const vw = typeof window !== 'undefined' && window.innerWidth > 0 ? window.innerWidth : 1280;
  const vh = typeof window !== 'undefined' && window.innerHeight > 0 ? window.innerHeight : 800;

  let left = Math.max(12, Math.min(vw - PICKER_WIDTH - 12, 380));
  let top = 96;
  if (anchorRect && (anchorRect.width > 0 || anchorRect.height > 0 || anchorRect.left > 0 || anchorRect.top > 0)) {
    left = Math.max(12, Math.min(anchorRect.left, vw - PICKER_WIDTH - 12));
    const spaceBelow = vh - anchorRect.bottom - 12;
    if (spaceBelow >= height || anchorRect.top < height) {
      top = Math.min(anchorRect.bottom + 6, Math.max(12, vh - height - 12));
    } else {
      top = Math.max(12, anchorRect.top - height - 6);
    }
  }

  return createPortal(
    <InkScope ink={ink}>
      <div
        ref={popoverRef}
        data-testid="mail-label-picker"
        style={{
          position: 'fixed',
          left,
          top,
          zIndex: 155,
        }}
      >
        <FloatingCard
          width={PICKER_WIDTH}
          role="dialog"
          aria-label="Labels"
          style={{
            padding: SPACE.s,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.s,
          }}
        >
          {/* Top Search Input */}
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 6,
              height: 30,
              paddingLeft: SPACE.s,
              paddingRight: SPACE.xs,
              borderRadius: boxRadius,
              border: `1px solid ${rgbaToCss(ink.rule)}`,
              backgroundColor:
                ink.style.controls === 'lined' ? 'transparent' : rgbaToCss(ink.paper),
            }}
          >
            <MailIcon icon="magnifyingglass" size={ICON_SIZE.inline} color={rgbaToCss(ink.secondary)} />
            <input
              ref={searchRef}
              type="text"
              data-testid="label-picker-search"
              aria-label="Search or create label"
              placeholder="Search or create label…"
              value={query}
              onChange={(e) => {
                setQuery(e.target.value);
                setHighlightedIndex(0);
              }}
              style={{
                flex: 1,
                minWidth: 0,
                border: 'none',
                outline: 'none',
                background: 'transparent',
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
              }}
            />
            {query.length > 0 && (
              <button
                type="button"
                aria-label="Clear label search"
                onClick={() => {
                  setQuery('');
                  searchRef.current?.focus();
                }}
                className="woozy-focusable"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  width: 18,
                  height: 18,
                  padding: 0,
                  border: 'none',
                  background: 'transparent',
                  color: rgbaToCss(ink.secondary),
                  cursor: 'pointer',
                }}
              >
                <MailIcon icon="xmark" size={10} color="currentColor" />
              </button>
            )}
          </div>

          {/* Scrollable Account-Scoped Label Checkboxes */}
          <div
            role="menu"
            aria-label="Account labels"
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: 2,
              maxHeight: 210,
              overflowY: 'auto',
            }}
          >
            {visibleSuggestions.length > 0 && (
              <div
                data-testid="label-picker-suggested-section"
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 2,
                  paddingBottom: SPACE.xs,
                  marginBottom: SPACE.xs,
                  borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: 4,
                    padding: `2px ${SPACE.s}px`,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 10.5,
                    fontWeight: 600,
                    letterSpacing: smallTypo.letterSpacingPx,
                    textTransform: smallTypo.uppercase ? 'uppercase' : undefined,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  <MailIcon icon="sparkles" size={10} color={rgbaToCss(ink.accentText)} />
                  <span>Suggested</span>
                </div>

                {visibleSuggestions.map(({ label, suggestion }, idx) => {
                  const highlighted = !creating && highlightedIndex === idx;
                  const swatch = resolveLabelSwatchColor(label.colorHex, ink);
                  const pct = Math.round(Math.min(1, Math.max(0, suggestion.confidence)) * 100);

                  return (
                    <button
                      key={`suggested-${label.key}`}
                      type="button"
                      role="menuitem"
                      data-testid={`label-picker-suggested-${label.id}`}
                      data-highlighted={highlighted ? 'true' : 'false'}
                      title={`Suggested by AI (${pct}%) · Click to apply`}
                      onMouseEnter={() => setHighlightedIndex(idx)}
                      onClick={() => void acceptSuggestedLabel(row.id, label)}
                      className="woozy-focusable"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: SPACE.s,
                        width: '100%',
                        minHeight: 30,
                        paddingLeft: SPACE.s,
                        paddingRight: SPACE.s,
                        border: 'none',
                        borderRadius: boxRadius,
                        backgroundColor: highlighted ? rgbaToCss(ink.hover) : 'transparent',
                        color: rgbaToCss(ink.primary),
                        fontFamily: noteTypo.fontFamily,
                        fontSize: noteTypo.fontSizePx,
                        cursor: 'pointer',
                        textAlign: 'left',
                      }}
                    >
                      <MailIcon icon="sparkles" size={11} color={rgbaToCss(swatch)} />
                      <Dot color={swatch} size={8} />
                      <span
                        style={{
                          flex: 1,
                          minWidth: 0,
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                          whiteSpace: 'nowrap',
                        }}
                      >
                        {label.name}
                      </span>
                      <span
                        data-testid={`label-picker-suggested-pct-${label.id}`}
                        className="woozy-tabular-nums"
                        style={{
                          fontFamily: smallTypo.fontFamily,
                          fontSize: 10.5,
                          fontWeight: 600,
                          padding: '1px 5px',
                          borderRadius: ink.style.squareShapes ? 0 : 9999,
                          backgroundColor: rgbaToCss(ink.wash),
                          color: rgbaToCss(ink.secondary),
                          flexShrink: 0,
                        }}
                      >
                        {pct}%
                      </span>
                    </button>
                  );
                })}
              </div>
            )}

            {filteredLabels.length === 0 && !showQuickCreateRow && (
              <div
                style={{
                  padding: `${SPACE.s}px ${SPACE.xs}px`,
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                  textAlign: 'center',
                }}
              >
                No labels for {row.account.label} yet.
              </div>
            )}

            {filteredLabels.map((label, idx) => {
              const navIdx = labelStartIndex + idx;
              const checked = appliedSet.has(label.id);
              const highlighted = !creating && highlightedIndex === navIdx;
              const swatch = resolveLabelSwatchColor(label.colorHex, ink);

              return (
                <button
                  key={label.key}
                  type="button"
                  role="menuitemcheckbox"
                  aria-checked={checked}
                  data-testid={`label-picker-option-${label.id}`}
                  data-highlighted={highlighted ? 'true' : 'false'}
                  onMouseEnter={() => setHighlightedIndex(navIdx)}
                  onClick={() => void toggleThreadLabel(row.id, label)}
                  className="woozy-focusable"
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.s,
                    width: '100%',
                    minHeight: 30,
                    paddingLeft: SPACE.s,
                    paddingRight: SPACE.s,
                    border: 'none',
                    borderRadius: boxRadius,
                    backgroundColor: highlighted ? rgbaToCss(ink.hover) : 'transparent',
                    color: rgbaToCss(ink.primary),
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    cursor: 'pointer',
                    textAlign: 'left',
                  }}
                >
                  {/* Checkbox */}
                  <span
                    aria-hidden="true"
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      width: 15,
                      height: 15,
                      borderRadius: checkRadius,
                      backgroundColor: checked ? rgbaToCss(ink.accent) : 'transparent',
                      border: checked
                        ? `1px solid ${rgbaToCss(ink.accent)}`
                        : `1.5px solid ${rgbaToCss(ink.secondary)}`,
                      flexShrink: 0,
                    }}
                  >
                    {checked && (
                      <MailIcon
                        icon="checkmark"
                        size={10}
                        weight={600}
                        color={rgbaToCss(contrastInkOn(ink.accent, ink.paper))}
                      />
                    )}
                  </span>

                  {/* 8px Color Swatch Dot */}
                  <Dot color={swatch} size={8} />

                  {/* Name */}
                  <span
                    style={{
                      flex: 1,
                      minWidth: 0,
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                      whiteSpace: 'nowrap',
                    }}
                  >
                    {label.name}
                  </span>

                  {/* Local-only subtle tag */}
                  {label.isLocalOnly && (
                    <span
                      style={{
                        fontFamily: smallTypo.fontFamily,
                        fontSize: 10,
                        color: rgbaToCss(ink.secondary),
                        opacity: 0.8,
                      }}
                    >
                      Local
                    </span>
                  )}
                </button>
              );
            })}
          </div>

          {/* Divider + Inline Create Section */}
          <div
            style={{
              borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              paddingTop: SPACE.xs,
            }}
          >
            {!creating ? (
              <button
                type="button"
                data-testid={
                  showQuickCreateRow ? 'label-picker-create-trigger' : 'label-picker-new-trigger'
                }
                onMouseEnter={() => setHighlightedIndex(createRowIndex)}
                onClick={() => openInlineCreate(showQuickCreateRow ? trimmedQuery : '')}
                className="woozy-focusable"
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: SPACE.s,
                  width: '100%',
                  minHeight: 30,
                  paddingLeft: SPACE.s,
                  paddingRight: SPACE.s,
                  border: 'none',
                  borderRadius: boxRadius,
                  backgroundColor:
                    highlightedIndex === createRowIndex
                      ? rgbaToCss(ink.hover)
                      : 'transparent',
                  color: rgbaToCss(ink.accentText),
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  fontWeight: 500,
                  cursor: 'pointer',
                  textAlign: 'left',
                }}
              >
                <MailIcon icon="plus" size={ICON_SIZE.inline} color="currentColor" />
                <span
                  style={{
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {showQuickCreateRow ? `Create “${trimmedQuery}”` : 'New label'}
                </span>
              </button>
            ) : (
              <form
                data-testid="label-picker-create-form"
                onSubmit={(e) => {
                  e.preventDefault();
                  void handleSubmitCreate();
                }}
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.s,
                  padding: SPACE.xs,
                }}
              >
                <input
                  ref={createInputRef}
                  type="text"
                  data-testid="label-picker-create-name"
                  aria-label="New label name"
                  placeholder="Label name…"
                  value={newName}
                  onChange={(e) => {
                    setNewName(e.target.value);
                    if (errorText) setErrorText(null);
                  }}
                  style={{
                    height: 28,
                    padding: '0 8px',
                    borderRadius: boxRadius,
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    backgroundColor: rgbaToCss(ink.paper),
                    color: rgbaToCss(ink.primary),
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    outline: 'none',
                  }}
                />

                {/* 12-Color Swatch Grid (2 rows x 6) */}
                <div
                  role="radiogroup"
                  aria-label="Label color"
                  style={{
                    display: 'grid',
                    gridTemplateColumns: 'repeat(6, 24px)',
                    gap: 8,
                    justifyContent: 'space-between',
                  }}
                >
                  {MAIL_LABEL_SWATCHES.map((swatch) => {
                    const selected = selectedColor === swatch.hex;
                    return (
                      <button
                        key={swatch.hex}
                        type="button"
                        role="radio"
                        aria-checked={selected}
                        aria-label={swatch.name}
                        title={swatch.name}
                        data-testid={`label-swatch-${swatch.hex}`}
                        onClick={() => setSelectedColor(swatch.hex)}
                        className="woozy-focusable"
                        style={{
                          width: 24,
                          height: 24,
                          padding: 0,
                          borderRadius: ink.style.squareShapes ? 0 : 9999,
                          backgroundColor: swatch.hex,
                          border: selected
                            ? `${STROKE.focus}px solid ${rgbaToCss(choiceMark(ink))}`
                            : `1px solid ${rgbaToCss(ink.rule)}`,
                          display: 'inline-flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          cursor: 'pointer',
                        }}
                      >
                        {selected && (
                          <MailIcon icon="checkmark" size={11} color={swatch.gmailTextHex} />
                        )}
                      </button>
                    );
                  })}
                </div>

                {errorText && (
                  <div
                    role="alert"
                    data-testid="label-picker-error"
                    style={{
                      fontFamily: smallTypo.fontFamily,
                      fontSize: 11.5,
                      color: rgbaToCss(ink.red),
                    }}
                  >
                    {errorText}
                  </div>
                )}

                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'flex-end',
                    gap: SPACE.s,
                  }}
                >
                  <TextButton
                    title="Cancel"
                    tone="quiet"
                    size="compact"
                    onClick={() => {
                      setCreating(false);
                      setErrorText(null);
                      requestAnimationFrame(() => searchRef.current?.focus());
                    }}
                  />
                  <MailButton
                    title={saving ? 'Saving…' : 'Create & apply'}
                    role="primary"
                    size="compact"
                    type="submit"
                    data-testid="label-picker-create-submit"
                    disabled={saving || !newName.trim()}
                  />
                </div>
              </form>
            )}
          </div>
        </FloatingCard>
      </div>
    </InkScope>,
    document.body
  );
}
