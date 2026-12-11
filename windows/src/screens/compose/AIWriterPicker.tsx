// Compact per-draft AI Writer Picker dropdown mirroring macOS AIWriterPicker.swift for ComposeModal and ReplyPane.
import React, { useEffect, useMemo, useRef, useState, type CSSProperties } from 'react';
import { createPortal } from 'react-dom';
import { Check, ChevronDown, Cpu, Sparkles } from 'lucide-react';
import { Dot, FloatingCard, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import {
  boxEdge,
  boxEdgeWidth,
  HEIGHT,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  STROKE,
  useInk,
} from '../../theme';
import {
  resolveActiveWriterDisplay,
  useAiWriterCatalog,
  type AIConnection,
  type AISubscriptionItem,
  type WriterOverride,
} from './v14WritingBridge';

export interface AIWriterPickerProps {
  /** Currently chosen per-draft override (`null` or `kind: 'automatic'` uses default routing). */
  readonly value: WriterOverride | null;
  /** Called whenever the user picks a different AI provider, connection, or model for this draft. */
  readonly onChange: (next: WriterOverride | null) => void;
  /** Optional override for managing AI settings (defaults to `openSettings('writing')`). */
  readonly onManageAi?: () => void;
  /** Optional connections override for deterministic tests or Phase 4 injection. */
  readonly connections?: readonly AIConnection[];
  /** Optional subscriptions override for deterministic tests or Phase 4 injection. */
  readonly subscriptions?: readonly AISubscriptionItem[];
  readonly disabled?: boolean;
  readonly compact?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function AIWriterPicker({
  value,
  onChange,
  onManageAi,
  connections: connectionsProp,
  subscriptions: subscriptionsProp,
  disabled = false,
  compact = false,
  className,
  style,
}: AIWriterPickerProps): React.ReactElement {
  const ink = useInk();
  const { preferences, openSettings } = useApp();
  const catalog = useAiWriterCatalog(connectionsProp === undefined && subscriptionsProp === undefined);

  const [open, setOpen] = useState(false);
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const triggerRef = useRef<HTMLButtonElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const connections = useMemo(
    () => (connectionsProp ? [...connectionsProp] : catalog.connections),
    [connectionsProp, catalog.connections]
  );
  const subscriptions = useMemo(
    () => (subscriptionsProp ? [...subscriptionsProp] : catalog.subscriptions),
    [subscriptionsProp, catalog.subscriptions]
  );

  const enabledWriterConnections = useMemo(
    () => connections.filter((c) => c.enabled && c.supportsWriting),
    [connections]
  );

  const activeDisplay = useMemo(
    () =>
      resolveActiveWriterDisplay(
        { connections, routing: catalog.routing, subscriptions },
        value,
        preferences
      ),
    [connections, catalog.routing, subscriptions, value, preferences]
  );

  useEffect(() => {
    if (!open) return;
    const onOutside = (event: MouseEvent): void => {
      const target = event.target as Node;
      if (triggerRef.current?.contains(target) || menuRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onEsc = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', onOutside);
    document.addEventListener('keydown', onEsc, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      document.removeEventListener('keydown', onEsc, true);
    };
  }, [open]);

  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'label');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteBoldTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const edgeColor = boxEdge(ink, ink.rule);
  const edgeW = boxEdgeWidth(ink, STROKE.outline);

  const isAutoSelected = !value || value.kind === 'automatic';
  const isOnDeviceSelected = value?.kind === 'subscription' && value.provider === 'onDeviceOnly';

  const selectOption = (next: WriterOverride | null): void => {
    onChange(next);
    setOpen(false);
  };

  const renderMenuRow = (opts: {
    id: string;
    title: string;
    subtitle?: string | null;
    selected: boolean;
    dotColor?: typeof ink.green | typeof ink.amber | typeof ink.red | typeof ink.secondary;
    badge?: string;
    onClick: () => void;
  }): React.ReactElement => {
    const hovered = hoveredId === opts.id;
    return (
      <button
        key={opts.id}
        type="button"
        role="menuitemradio"
        aria-checked={opts.selected}
        onClick={opts.onClick}
        onMouseEnter={() => setHoveredId(opts.id)}
        onMouseLeave={() => setHoveredId((prev) => (prev === opts.id ? null : prev))}
        className="woozy-focusable"
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          width: '100%',
          minHeight: HEIGHT.compact + 4,
          padding: `${SPACE.xs}px ${SPACE.s}px`,
          border: 'none',
          borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
          backgroundColor: hovered
            ? rgbaToCss(ink.hover)
            : opts.selected
              ? rgbaToCss(ink.selection)
              : 'transparent',
          cursor: 'pointer',
          textAlign: 'left',
        }}
      >
        <span
          style={{
            width: 14,
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            flexShrink: 0,
            color: rgbaToCss(ink.accentText),
          }}
        >
          {opts.selected ? <Check size={13} strokeWidth={2.25} aria-hidden="true" /> : null}
        </span>
        <div
          style={{
            flex: 1,
            minWidth: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: 1,
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: 6, minWidth: 0 }}>
            <span
              style={{
                fontFamily: noteBoldTypo.fontFamily,
                fontSize: noteBoldTypo.fontSizePx,
                fontWeight: opts.selected ? 600 : 500,
                color: rgbaToCss(ink.primary),
                overflow: 'hidden',
                textOverflow: 'ellipsis',
                whiteSpace: 'nowrap',
              }}
            >
              {opts.title}
            </span>
            {opts.dotColor && <Dot color={opts.dotColor} size={6} />}
          </div>
          {opts.subtitle && (
            <span
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
                overflow: 'hidden',
                textOverflow: 'ellipsis',
                whiteSpace: 'nowrap',
              }}
            >
              {opts.subtitle}
            </span>
          )}
        </div>
        {opts.badge && (
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: 11,
              color: rgbaToCss(ink.secondary),
              flexShrink: 0,
            }}
          >
            {opts.badge}
          </span>
        )}
      </button>
    );
  };

  const buttonText =
    activeDisplay.model && !compact
      ? `${activeDisplay.label} · ${activeDisplay.model}`
      : activeDisplay.label;

  return (
    <div
      className={className}
      style={{ position: 'relative', display: 'inline-flex', alignItems: 'center', ...style }}
    >
      <button
        ref={triggerRef}
        type="button"
        aria-label="Choose AI writer"
        aria-haspopup="menu"
        aria-expanded={open}
        data-testid="ai-writer-picker-trigger"
        title={`Drafting with ${buttonText}. Click to switch provider or model for this draft.`}
        disabled={disabled}
        onClick={() => setOpen((v) => !v)}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: 5,
          height: HEIGHT.compact,
          maxWidth: compact ? 156 : 240,
          padding: `0 ${SPACE.s}px`,
          borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
          border: `${edgeW}px solid ${rgbaToCss(open ? ink.accent : edgeColor)}`,
          backgroundColor: rgbaToCss(open ? ink.selection : ink.wash),
          color: rgbaToCss(ink.primary),
          fontFamily: smallTypo.fontFamily,
          fontSize: smallTypo.fontSizePx,
          fontWeight: 500,
          cursor: disabled ? 'default' : 'pointer',
          opacity: disabled ? 0.55 : 1,
        }}
      >
        {isOnDeviceSelected ? (
          <Cpu size={12} strokeWidth={1.9} color={rgbaToCss(ink.secondary)} aria-hidden="true" />
        ) : (
          <Sparkles size={12} strokeWidth={1.9} color={rgbaToCss(ink.accentText)} aria-hidden="true" />
        )}
        <span
          style={{
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {buttonText}
        </span>
        <ChevronDown size={11} strokeWidth={2} color={rgbaToCss(ink.secondary)} aria-hidden="true" />
      </button>

      {open &&
        typeof document !== 'undefined' &&
        createPortal(
          (() => {
            const rect = triggerRef.current?.getBoundingClientRect();
            const vw = window.innerWidth || 1024;
            const vh = window.innerHeight || 768;
            const menuWidth = 286;
            const left = Math.max(8, Math.min(rect?.left ?? 24, vw - menuWidth - 8));
            const belowTop = (rect?.bottom ?? 120) + SPACE.xs;
            const openAbove = belowTop + 310 > vh - 8 && (rect?.top ?? 0) > 220;
            return (
              <div
                ref={menuRef}
                data-testid="ai-writer-picker-menu"
                style={{
                  position: 'fixed',
                  left,
                  ...(openAbove
                    ? { bottom: Math.max(8, vh - (rect?.top ?? 240) + SPACE.xs) }
                    : { top: belowTop }),
                  zIndex: 135,
                }}
              >
                <FloatingCard
                  width={menuWidth}
                  role="menu"
                  aria-label="AI writer options"
                  style={{ padding: SPACE.xs }}
                >
                  <div
                    style={{
                      display: 'flex',
                      flexDirection: 'column',
                      gap: SPACE.hair,
                      maxHeight: 340,
                      overflowY: 'auto',
                    }}
                  >
                    <div
                      style={{
                        padding: `${SPACE.xs}px ${SPACE.s}px`,
                        fontFamily: smallTypo.fontFamily,
                        fontSize: 11,
                        fontWeight: 600,
                        color: rgbaToCss(ink.secondary),
                      }}
                    >
                      AI writer for this draft
                    </div>

                    {renderMenuRow({
                      id: 'automatic',
                      title: 'Default writer',
                      subtitle: `Automatic (${resolveActiveWriterDisplay(
                        { connections, routing: catalog.routing, subscriptions },
                        null,
                        preferences
                      ).label})`,
                      selected: isAutoSelected,
                      onClick: () => selectOption(null),
                    })}

                    {enabledWriterConnections.length > 0 && (
                      <>
                        <div
                          style={{
                            height: 'var(--ink-hairline)',
                            backgroundColor: rgbaToCss(ink.rule),
                            margin: `${SPACE.xs}px ${SPACE.s}px`,
                          }}
                        />
                        <div
                          style={{
                            padding: `2px ${SPACE.s}px`,
                            fontFamily: smallTypo.fontFamily,
                            fontSize: 11,
                            fontWeight: 600,
                            color: rgbaToCss(ink.secondary),
                          }}
                        >
                          Connected models
                        </div>
                        {enabledWriterConnections.map((conn) => {
                          const healthDot =
                            conn.health.state === 'healthy'
                              ? ink.green
                              : conn.health.state === 'broken'
                                ? ink.red
                                : ink.secondary;
                          const isConnActive =
                            value?.kind === 'connection' && value.connectionId === conn.id;
                          return (
                            <React.Fragment key={conn.id}>
                              {renderMenuRow({
                                id: `conn-${conn.id}`,
                                title: conn.name,
                                subtitle: conn.writerModel || conn.tagline,
                                selected:
                                  isConnActive &&
                                  (!value?.model || value.model === conn.writerModel),
                                dotColor: healthDot,
                                badge: conn.costBadge,
                                onClick: () =>
                                  selectOption({
                                    kind: 'connection',
                                    connectionId: conn.id,
                                    model: conn.writerModel || undefined,
                                    label: conn.name,
                                  }),
                              })}
                              {conn.suggestedModels.length > 1 &&
                                conn.suggestedModels
                                  .filter((m) => m.id !== conn.writerModel)
                                  .slice(0, 2)
                                  .map((m) =>
                                    renderMenuRow({
                                      id: `conn-${conn.id}-${m.id}`,
                                      title: `${conn.name} · ${m.label}`,
                                      subtitle: m.hint,
                                      selected: isConnActive && value?.model === m.id,
                                      onClick: () =>
                                        selectOption({
                                          kind: 'connection',
                                          connectionId: conn.id,
                                          model: m.id,
                                          label: conn.name,
                                        }),
                                    })
                                  )}
                            </React.Fragment>
                          );
                        })}
                      </>
                    )}

                    {subscriptions.length > 0 && (
                      <>
                        <div
                          style={{
                            height: 'var(--ink-hairline)',
                            backgroundColor: rgbaToCss(ink.rule),
                            margin: `${SPACE.xs}px ${SPACE.s}px`,
                          }}
                        />
                        <div
                          style={{
                            padding: `2px ${SPACE.s}px`,
                            fontFamily: smallTypo.fontFamily,
                            fontSize: 11,
                            fontWeight: 600,
                            color: rgbaToCss(ink.secondary),
                          }}
                        >
                          Subscriptions &amp; local
                        </div>
                        {subscriptions.map((sub) => {
                          const isSubSelected =
                            value?.kind === 'subscription' && value.provider === sub.provider;
                          const statusDot =
                            sub.status === 'connected'
                              ? ink.green
                              : sub.status === 'signedOut'
                                ? ink.amber
                                : ink.secondary;
                          const badge =
                            sub.status === 'connected'
                              ? 'Connected'
                              : sub.status === 'signedOut'
                                ? 'Sign in'
                                : 'Not set up';
                          return renderMenuRow({
                            id: `sub-${sub.provider}`,
                            title: sub.displayName,
                            subtitle: sub.modelTierSummary,
                            selected: isSubSelected,
                            dotColor: statusDot,
                            badge,
                            onClick: () =>
                              selectOption({
                                kind: 'subscription',
                                provider: sub.provider,
                                label: sub.displayName,
                              }),
                          });
                        })}
                      </>
                    )}

                    {renderMenuRow({
                      id: 'sub-onDeviceOnly',
                      title: 'On-device AI',
                      subtitle: '100% local drafting on this PC',
                      selected: isOnDeviceSelected,
                      badge: 'Local',
                      onClick: () =>
                        selectOption({
                          kind: 'subscription',
                          provider: 'onDeviceOnly',
                          label: 'On-device AI',
                        }),
                    })}

                    <div
                      style={{
                        height: 'var(--ink-hairline)',
                        backgroundColor: rgbaToCss(ink.rule),
                        margin: `${SPACE.xs}px ${SPACE.s}px`,
                      }}
                    />

                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        padding: `2px ${SPACE.s}px ${SPACE.xs}px`,
                      }}
                    >
                      <TextButton
                        title="Manage AI settings…"
                        tone="accent"
                        onClick={() => {
                          setOpen(false);
                          if (onManageAi) onManageAi();
                          else openSettings('writing');
                        }}
                      />
                      <span
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: 11,
                          color: rgbaToCss(ink.secondary),
                        }}
                      >
                        Per draft
                      </span>
                    </div>
                  </div>
                </FloatingCard>
              </div>
            );
          })(),
          document.body
        )}
    </div>
  );
}
