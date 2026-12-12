// Collapsible Labels filter section for the Windows mail sidebar with color dots, unread counts, and inline create/edit.
import React, { useEffect, useMemo, useRef, useState, type CSSProperties } from 'react';
import { createPortal } from 'react-dom';
import { Dot, FloatingCard, IconButton, MailButton, MailIcon, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { choiceMark, contrastInkOn, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { InkScope, useInk } from '../../theme/ThemeProvider';
import { EDGE, SPACE, STROKE } from '../../theme/types';
import type { MailLabel } from '../../types/models';
import {
  MAIL_LABEL_SWATCHES,
  resolveLabelSwatchColor,
  validateLabelNameClient,
} from './labelPalette';

export interface MailLabelsSectionProps {
  readonly categoryFilter?: React.ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

const EXPANDED_STORAGE_KEY = 'woozy.labelsSectionExpanded';

function loadInitialExpanded(): boolean {
  try {
    if (typeof window !== 'undefined' && window.localStorage) {
      const raw = window.localStorage.getItem(EXPANDED_STORAGE_KEY);
      if (raw === 'false') return false;
    }
  } catch {
    // Ignore storage errors
  }
  return true;
}

interface LabelContextMenuState {
  readonly x: number;
  readonly y: number;
  readonly label: MailLabel;
}

export function MailLabelsSection({
  categoryFilter,
  className,
  style,
}: MailLabelsSectionProps): React.ReactElement | null {
  const ink = useInk();
  const {
    accounts,
    accountFilter,
    searchQuery,
    userLabels,
    userLabelCounts,
    userLabelUnreadCounts,
    activeUserLabelKey,
    setActiveUserLabelKey,
    createUserLabel,
    updateUserLabel,
    setLabelAIRule,
    pushToast,
  } = useApp();

  const [inboxExpanded, setInboxExpanded] = useState(loadInitialExpanded);
  const [searchExpanded, setSearchExpanded] = useState(false);
  const searching = Boolean(searchQuery.trim());
  const expanded = searching ? searchExpanded : inboxExpanded;
  const setExpanded = searching ? setSearchExpanded : setInboxExpanded;
  useEffect(() => { setSearchExpanded(false); }, [searching]);
  const [creating, setCreating] = useState(false);
  const [createName, setCreateName] = useState('');
  const [createColor, setCreateColor] = useState<string>(MAIL_LABEL_SWATCHES[7].hex); // Cobalt
  const [createAccountId, setCreateAccountId] = useState<string>('');
  const [createAutoApply, setCreateAutoApply] = useState(false);
  const [createAiRule, setCreateAiRule] = useState('');
  const [createError, setCreateError] = useState<string | null>(null);
  const [createBusy, setCreateBusy] = useState(false);

  const [editingLabel, setEditingLabel] = useState<MailLabel | null>(null);
  const [editName, setEditName] = useState('');
  const [editColor, setEditColor] = useState<string>(MAIL_LABEL_SWATCHES[7].hex);
  const [editAutoApply, setEditAutoApply] = useState(false);
  const [editAiRule, setEditAiRule] = useState('');
  const [editError, setEditError] = useState<string | null>(null);
  const [editBusy, setEditBusy] = useState(false);

  const [contextMenu, setContextMenu] = useState<LabelContextMenuState | null>(null);
  const contextMenuRef = useRef<HTMLDivElement | null>(null);

  const visibleLabels = useMemo(() => {
    if (!accountFilter) return userLabels;
    return userLabels.filter((l) => l.accountId === accountFilter);
  }, [userLabels, accountFilter]);

  const activeLabel = useMemo(
    () => userLabels.find((l) => l.key === activeUserLabelKey) ?? null,
    [userLabels, activeUserLabelKey]
  );

  // A search starts collapsed without overwriting the saved inbox preference.
  const toggleExpanded = (): void => {
    if (searching) { setSearchExpanded(!searchExpanded); return; }
    setInboxExpanded((prev) => {
      const next = !prev;
      try {
        if (typeof window !== 'undefined' && window.localStorage) {
          window.localStorage.setItem(EXPANDED_STORAGE_KEY, String(next));
        }
      } catch {
        // Ignore storage errors
      }
      return next;
    });
  };

  // Close label context menu on outside click / Esc
  useEffect(() => {
    if (!contextMenu) return;
    const onDown = (e: MouseEvent): void => {
      if (contextMenuRef.current && !contextMenuRef.current.contains(e.target as Node)) {
        setContextMenu(null);
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setContextMenu(null);
      }
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey, true);
    };
  }, [contextMenu]);

  if (accounts.length === 0 && visibleLabels.length === 0) return null;

  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const pillRadius = ink.style.squareShapes ? 0 : 9999;
  const boxRadius = ink.style.squareShapes ? 0 : ink.radius.compact;
  const isLined = ink.style.controls === 'lined';

  const openCreateForm = (): void => {
    setEditingLabel(null);
    setExpanded(true);
    setCreateName('');
    setCreateColor(MAIL_LABEL_SWATCHES[7].hex);
    setCreateAccountId(accountFilter ?? accounts[0]?.id ?? '');
    setCreateAutoApply(false);
    setCreateAiRule('');
    setCreateError(null);
    setCreating(true);
  };

  const openEditForm = (label: MailLabel): void => {
    setCreating(false);
    setExpanded(true);
    setEditingLabel(label);
    setEditName(label.name);
    setEditColor(label.colorHex ?? MAIL_LABEL_SWATCHES[7].hex);
    setEditAutoApply(Boolean(label.autoApply));
    setEditAiRule(label.aiRule ?? '');
    setEditError(null);
  };

  const handleCreateSubmit = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault();
    const validationErr = validateLabelNameClient(createName);
    if (validationErr) {
      setCreateError(validationErr);
      return;
    }
    const targetAccountId = createAccountId || accountFilter || accounts[0]?.id || '';
    if (!targetAccountId) {
      setCreateError('Connect a mail account first.');
      return;
    }
    setCreateBusy(true);
    setCreateError(null);
    try {
      let created = await createUserLabel({
        accountId: targetAccountId,
        name: createName.trim(),
        colorHex: createColor,
      });
      const normalizedRule =
        createAiRule.replace(/[\r\n\t]+/g, ' ').replace(/\s+/g, ' ').trim() || null;
      if (createAutoApply || normalizedRule) {
        created = await setLabelAIRule({
          accountId: created.accountId,
          labelId: created.id,
          autoApply: createAutoApply,
          aiRule: normalizedRule,
        });
      }
      setCreating(false);
      setCreateName('');
      setCreateAutoApply(false);
      setCreateAiRule('');
      pushToast({ text: `Created label “${created.name}”`, tone: 'done' });
    } catch (err) {
      setCreateError(err instanceof Error ? err.message : 'Could not create label.');
    } finally {
      setCreateBusy(false);
    }
  };

  const handleEditSubmit = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault();
    if (!editingLabel) return;
    const validationErr = validateLabelNameClient(editName);
    if (validationErr) {
      setEditError(validationErr);
      return;
    }
    setEditBusy(true);
    setEditError(null);
    try {
      const cleanName = editName.trim();
      const normalizedRule =
        editAiRule.replace(/[\r\n\t]+/g, ' ').replace(/\s+/g, ' ').trim() || null;
      const nameOrColorChanged =
        cleanName !== editingLabel.name ||
        (editColor || null) !== (editingLabel.colorHex ?? null);
      const aiChanged =
        editAutoApply !== Boolean(editingLabel.autoApply) ||
        normalizedRule !== (editingLabel.aiRule ?? null);

      let updated: MailLabel = editingLabel;
      if (nameOrColorChanged) {
        updated = await updateUserLabel({
          accountId: editingLabel.accountId,
          labelId: editingLabel.id,
          name: cleanName,
          colorHex: editColor,
        });
      }
      if (aiChanged) {
        updated = await setLabelAIRule({
          accountId: editingLabel.accountId,
          labelId: editingLabel.id,
          autoApply: editAutoApply,
          aiRule: normalizedRule,
        });
      }
      setEditingLabel(null);
      pushToast({ text: `Updated label “${updated.name}”`, tone: 'done' });
    } catch (err) {
      setEditError(err instanceof Error ? err.message : 'Could not update label.');
    } finally {
      setEditBusy(false);
    }
  };

  return (
    <div
      data-testid="mail-labels-section"
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.xs,
        paddingLeft: EDGE.text,
        paddingRight: EDGE.box + SPACE.xs,
        ...style,
      }}
    >
      {/* Collapsible Header Line */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.xs,
          flexWrap: 'wrap',
          minHeight: 28,
        }}
      >
        <button
          type="button"
          data-testid="mail-labels-section-toggle"
          aria-expanded={expanded}
          onClick={toggleExpanded}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: 4,
            padding: 0,
            minHeight: 28,
            border: 'none',
            borderRadius: boxRadius,
            background: 'transparent',
            color: rgbaToCss(ink.secondary),
            fontFamily: labelTypo.fontFamily,
            fontSize: labelTypo.fontSizePx,
            fontWeight: 600,
            letterSpacing: labelTypo.letterSpacingPx,
            textTransform: labelTypo.uppercase ? 'uppercase' : undefined,
            cursor: 'pointer',
          }}
        >
          <MailIcon
            icon={expanded ? 'chevron.down' : 'chevron.right'}
            size={10}
            color="currentColor"
          />
          <span>Labels</span>
        </button>

        {/* Active label cue when section is collapsed */}
        {!expanded && activeLabel && (
          <button
            type="button"
            data-testid="mail-labels-collapsed-active"
            onClick={() => setActiveUserLabelKey(null)}
            title={`Clear ${activeLabel.name} filter`}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 4,
              height: 20,
              padding: '0 7px',
              borderRadius: pillRadius,
              border: `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.45))}`,
              backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.2 : 0.1)),
              color: rgbaToCss(ink.accentText),
              fontFamily: smallTypo.fontFamily,
              fontSize: 11,
              fontWeight: 600,
              cursor: 'pointer',
            }}
          >
            <Dot color={resolveLabelSwatchColor(activeLabel.colorHex, ink)} size={6} />
            <span>{activeLabel.name}</span>
            <MailIcon icon="xmark" size={9} color="currentColor" />
          </button>
        )}

        <div style={{ flex: 1 }} />
        {categoryFilter}
        <IconButton
          icon="plus"
          label="New label"
          help="Create a new label"
          size="compact"
          data-testid="sidebar-new-label-btn"
          onClick={() => {
            if (creating) setCreating(false);
            else openCreateForm();
          }}
        />
      </div>

      {/* Expanded Label Filter Pills */}
      {expanded && (
        <>
          {visibleLabels.length > 0 ? (
            <div
              role="group"
              aria-label="Email labels"
              data-testid="user-labels-pill-list"
              style={{
                display: 'flex',
                flexWrap: 'wrap',
                alignItems: 'center',
                gap: 5,
              }}
            >
              {visibleLabels.map((label) => {
                const active = activeUserLabelKey === label.key;
                const total = userLabelCounts[label.key] ?? 0;
                const unread = userLabelUnreadCounts[label.key] ?? 0;
                const swatch = resolveLabelSwatchColor(label.colorHex, ink);
                const tooltip =
                  unread > 0
                    ? `${label.name} · ${unread} unread · ${total} total`
                    : total > 0
                      ? `${label.name} · ${total} total`
                      : label.name;

                return (
                  <button
                    key={label.key}
                    type="button"
                    data-testid={`user-label-filter-${label.key}`}
                    aria-pressed={active}
                    title={tooltip}
                    onClick={() => setActiveUserLabelKey(label.key)}
                    onContextMenu={(e) => {
                      e.preventDefault();
                      setContextMenu({
                        x: Math.max(8, Math.min(e.clientX, window.innerWidth - 200)),
                        y: Math.max(8, Math.min(e.clientY, window.innerHeight - 140)),
                        label,
                      });
                    }}
                    className="woozy-focusable"
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: 5,
                      height: 24,
                      paddingLeft: 8,
                      paddingRight: unread > 0 ? 5 : 8,
                      borderRadius: pillRadius,
                      border: `${
                        ink.style.outline
                          ? Math.min(ink.style.outline.width, 1.25)
                          : isLined || ink.increaseContrast
                            ? STROKE.outline
                            : 1
                      }px solid ${rgbaToCss(
                        active
                          ? withAlpha(ink.accent, 0.55)
                          : ink.style.outline
                            ? ink.style.outline.colour
                            : ink.rule
                      )}`,
                      backgroundColor: isLined
                        ? 'transparent'
                        : active
                          ? rgbaToCss(ink.selection)
                          : rgbaToCss(ink.wash),
                      color: rgbaToCss(active ? ink.accentText : ink.primary),
                      fontFamily: smallTypo.fontFamily,
                      fontSize: 11.5,
                      fontWeight: active || unread > 0 ? 600 : 500,
                      cursor: 'pointer',
                      whiteSpace: 'nowrap',
                      maxWidth: 180,
                      transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
                    }}
                  >
                    <Dot color={swatch} size={6} />
                    <span
                      style={{
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        whiteSpace: 'nowrap',
                      }}
                    >
                      {label.name}
                    </span>
                    {label.autoApply && (
                      <span
                        data-testid={`user-label-autoapply-badge-${label.key}`}
                        title="Auto-applied by AI at high confidence"
                        aria-label="Auto-applied by AI at high confidence"
                        style={{
                          display: 'inline-flex',
                          alignItems: 'center',
                          flexShrink: 0,
                          color: rgbaToCss(active ? ink.accentText : ink.secondary),
                        }}
                      >
                        <MailIcon icon="sparkles" size={10} color="currentColor" />
                      </span>
                    )}
                    {unread > 0 ? (
                      <span
                        data-testid={`user-label-unread-${label.key}`}
                        aria-label={`${unread} unread`}
                        className="woozy-tabular-nums"
                        style={{
                          display: 'inline-flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          minWidth: 16,
                          height: 16,
                          padding: '0 4px',
                          borderRadius: pillRadius,
                          backgroundColor: rgbaToCss(ink.accent),
                          color: rgbaToCss(contrastInkOn(ink.accent, ink.paper)),
                          fontSize: 10.5,
                          fontWeight: 700,
                          lineHeight: 1,
                        }}
                      >
                        {unread}
                      </span>
                    ) : total > 0 ? (
                      <span
                        data-testid={`user-label-total-${label.key}`}
                        className="woozy-tabular-nums"
                        style={{
                          fontSize: 10.5,
                          fontWeight: 500,
                          color: rgbaToCss(ink.secondary),
                          opacity: 0.8,
                        }}
                      >
                        {total}
                      </span>
                    ) : null}
                  </button>
                );
              })}
            </div>
          ) : (
            !creating && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: SPACE.s,
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                <span>No labels yet</span>
                <TextButton title="New label" tone="accent" size="compact" onClick={openCreateForm} />
              </div>
            )
          )}

          {/* Inline Create Label Form */}
          {creating && (
            <form
              data-testid="sidebar-new-label-form"
              onSubmit={(e) => void handleCreateSubmit(e)}
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: SPACE.s,
                padding: SPACE.s,
                borderRadius: boxRadius,
                backgroundColor: rgbaToCss(ink.raised),
                border: `${STROKE.edge(ink)}px solid ${rgbaToCss(ink.rule)}`,
              }}
            >
              <input
                type="text"
                data-testid="sidebar-new-label-input"
                aria-label="New label name"
                placeholder="Label name…"
                autoFocus
                value={createName}
                onChange={(e) => {
                  setCreateName(e.target.value);
                  if (createError) setCreateError(null);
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

              {accounts.length > 1 && !accountFilter && (
                <select
                  aria-label="Account for new label"
                  value={createAccountId}
                  onChange={(e) => setCreateAccountId(e.target.value)}
                  style={{
                    height: 26,
                    padding: '0 6px',
                    borderRadius: boxRadius,
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    backgroundColor: rgbaToCss(ink.paper),
                    color: rgbaToCss(ink.primary),
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                  }}
                >
                  {accounts.map((acc) => (
                    <option key={acc.id} value={acc.id}>
                      {acc.label} ({acc.email})
                    </option>
                  ))}
                </select>
              )}

              <div
                role="radiogroup"
                aria-label="Label color"
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(6, 22px)',
                  gap: 6,
                }}
              >
                {MAIL_LABEL_SWATCHES.map((swatch) => {
                  const selected = createColor === swatch.hex;
                  return (
                    <button
                      key={swatch.hex}
                      type="button"
                      role="radio"
                      aria-checked={selected}
                      aria-label={swatch.name}
                      title={swatch.name}
                      onClick={() => setCreateColor(swatch.hex)}
                      className="woozy-focusable"
                      style={{
                        width: 22,
                        height: 22,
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

              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 6,
                  paddingTop: SPACE.xs,
                  borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <label
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: 6,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11.5,
                    fontWeight: 500,
                    color: rgbaToCss(ink.primary),
                    cursor: 'pointer',
                  }}
                >
                  <input
                    type="checkbox"
                    data-testid="create-label-autoapply-toggle"
                    checked={createAutoApply}
                    onChange={(e) => setCreateAutoApply(e.target.checked)}
                    style={{ margin: 0, accentColor: rgbaToCss(ink.accent) }}
                  />
                  <span>Auto-apply with AI</span>
                </label>
                <div
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 10.5,
                    lineHeight: 1.35,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Auto-apply at ≥85% confidence (e.g. Jev); lower confidence shows a 1-click suggestion.
                </div>
                <label
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: 4,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11,
                    fontWeight: 500,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  <span>AI matching rule (optional)</span>
                  <input
                    type="text"
                    data-testid="create-label-airule-input"
                    aria-label="AI matching rule (optional)"
                    placeholder="e.g. Invoices, receipts, or billing notices"
                    maxLength={240}
                    value={createAiRule}
                    onChange={(e) => setCreateAiRule(e.target.value)}
                    style={{
                      height: 26,
                      padding: '0 8px',
                      borderRadius: boxRadius,
                      border: `1px solid ${rgbaToCss(ink.rule)}`,
                      backgroundColor: rgbaToCss(ink.paper),
                      color: rgbaToCss(ink.primary),
                      fontFamily: smallTypo.fontFamily,
                      fontSize: 11.5,
                      outline: 'none',
                    }}
                  />
                </label>
              </div>

              {createError && (
                <div
                  role="alert"
                  data-testid="sidebar-new-label-error"
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11.5,
                    color: rgbaToCss(ink.red),
                  }}
                >
                  {createError}
                </div>
              )}

              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'flex-end', gap: SPACE.s }}>
                <TextButton
                  title="Cancel"
                  tone="quiet"
                  size="compact"
                  onClick={() => {
                    setCreating(false);
                    setCreateError(null);
                  }}
                />
                <MailButton
                  title={createBusy ? 'Creating…' : 'Create'}
                  role="primary"
                  size="compact"
                  type="submit"
                  disabled={createBusy || !createName.trim()}
                />
              </div>
            </form>
          )}

          {/* Inline Edit Label Form */}
          {editingLabel && (
            <form
              data-testid="sidebar-edit-label-form"
              onSubmit={(e) => void handleEditSubmit(e)}
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: SPACE.s,
                padding: SPACE.s,
                borderRadius: boxRadius,
                backgroundColor: rgbaToCss(ink.raised),
                border: `${STROKE.edge(ink)}px solid ${rgbaToCss(ink.rule)}`,
              }}
            >
              <div
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 11,
                  fontWeight: 600,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Edit label
              </div>
              <input
                type="text"
                data-testid="edit-label-name-input"
                aria-label="Edit label name"
                autoFocus
                value={editName}
                onChange={(e) => {
                  setEditName(e.target.value);
                  if (editError) setEditError(null);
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
              <div
                role="radiogroup"
                aria-label="Edit label color"
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(6, 22px)',
                  gap: 6,
                }}
              >
                {MAIL_LABEL_SWATCHES.map((swatch) => {
                  const selected = editColor === swatch.hex;
                  return (
                    <button
                      key={swatch.hex}
                      type="button"
                      role="radio"
                      aria-checked={selected}
                      aria-label={swatch.name}
                      title={swatch.name}
                      onClick={() => setEditColor(swatch.hex)}
                      className="woozy-focusable"
                      style={{
                        width: 22,
                        height: 22,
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

              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 6,
                  paddingTop: SPACE.xs,
                  borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <label
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: 6,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11.5,
                    fontWeight: 500,
                    color: rgbaToCss(ink.primary),
                    cursor: 'pointer',
                  }}
                >
                  <input
                    type="checkbox"
                    data-testid="edit-label-autoapply-toggle"
                    checked={editAutoApply}
                    onChange={(e) => setEditAutoApply(e.target.checked)}
                    style={{ margin: 0, accentColor: rgbaToCss(ink.accent) }}
                  />
                  <span>Auto-apply with AI</span>
                </label>
                <div
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 10.5,
                    lineHeight: 1.35,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Auto-apply at ≥85% confidence (e.g. Jev); lower confidence shows a 1-click suggestion.
                </div>
                <label
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: 4,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11,
                    fontWeight: 500,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  <span>AI matching rule (optional)</span>
                  <input
                    type="text"
                    data-testid="edit-label-airule-input"
                    aria-label="AI matching rule (optional)"
                    placeholder="e.g. Invoices, receipts, or billing notices"
                    maxLength={240}
                    value={editAiRule}
                    onChange={(e) => setEditAiRule(e.target.value)}
                    style={{
                      height: 26,
                      padding: '0 8px',
                      borderRadius: boxRadius,
                      border: `1px solid ${rgbaToCss(ink.rule)}`,
                      backgroundColor: rgbaToCss(ink.paper),
                      color: rgbaToCss(ink.primary),
                      fontFamily: smallTypo.fontFamily,
                      fontSize: 11.5,
                      outline: 'none',
                    }}
                  />
                </label>
              </div>

              {editError && (
                <div
                  role="alert"
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: 11.5,
                    color: rgbaToCss(ink.red),
                  }}
                >
                  {editError}
                </div>
              )}

              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'flex-end', gap: SPACE.s }}>
                <TextButton
                  title="Cancel"
                  tone="quiet"
                  size="compact"
                  onClick={() => {
                    setEditingLabel(null);
                    setEditError(null);
                  }}
                />
                <MailButton
                  title={editBusy ? 'Saving…' : 'Save'}
                  role="primary"
                  size="compact"
                  type="submit"
                  disabled={editBusy || !editName.trim()}
                />
              </div>
            </form>
          )}
        </>
      )}

      {/* Right-click Label Context Menu */}
      {contextMenu &&
        typeof document !== 'undefined' &&
        createPortal(
          <InkScope ink={ink}>
            <div
              ref={contextMenuRef}
              style={{
                position: 'fixed',
                left: contextMenu.x,
                top: contextMenu.y,
                zIndex: 150,
              }}
            >
              <FloatingCard width={196} role="menu" aria-label="Label actions" style={{ padding: SPACE.xs }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
                  <LabelMenuAction
                    label={
                      activeUserLabelKey === contextMenu.label.key
                        ? 'Clear filter'
                        : `Filter by “${contextMenu.label.name}”`
                    }
                    onClick={() => {
                      const lbl = contextMenu.label;
                      setContextMenu(null);
                      setActiveUserLabelKey(lbl.key);
                    }}
                  />
                  <LabelMenuAction
                    label="Edit label…"
                    onClick={() => {
                      const lbl = contextMenu.label;
                      setContextMenu(null);
                      openEditForm(lbl);
                    }}
                  />
                </div>
              </FloatingCard>
            </div>
          </InkScope>,
          document.body
        )}
    </div>
  );
}

function LabelMenuAction({
  label,
  onClick,
}: {
  readonly label: string;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      role="menuitem"
      onClick={onClick}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        alignItems: 'center',
        width: '100%',
        minHeight: 28,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        border: 'none',
        borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
        backgroundColor: hovered ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
      }}
    >
      {label}
    </button>
  );
}
