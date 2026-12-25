// Filter & settings TabRow (36px) with 2px accent bar, width-locked semibold labels, busy ProgressDot, and responsive More overflow menu.
import React, {
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
} from 'react';
import {
  boxEdge,
  boxEdgeWidth,
  choiceMark,
  rgbaToCss,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import { ProgressDot } from './Cards';
import { MailIcon } from './Icons';

export interface TabItem {
  readonly id: string;
  readonly title: string;
  readonly help?: string;
  readonly busy?: boolean;
  readonly disabled?: boolean;
}

export interface TabButtonProps {
  readonly title: string;
  readonly on: boolean;
  readonly help?: string;
  readonly busy?: boolean;
  readonly chevron?: boolean;
  readonly disabled?: boolean;
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly 'aria-haspopup'?: React.AriaAttributes['aria-haspopup'];
  readonly 'aria-expanded'?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function Tab({
  title,
  on,
  help,
  busy = false,
  chevron = false,
  disabled = false,
  onClick,
  'aria-haspopup': ariaHasPopup,
  'aria-expanded': ariaExpanded,
  className,
  style,
}: TabButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const regularTypo = resolveRoleTypography(ink, 'note', 400, 'label');
  const boldTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  const hot = hovering && !disabled;
  const fg = rgbaToCss(on || hot ? ink.primary : ink.secondary);

  return (
    <button
      type="button"
      role="tab"
      aria-selected={on}
      aria-label={ink.style.label.uppercase ? title : undefined}
      aria-haspopup={ariaHasPopup}
      aria-expanded={ariaExpanded}
      title={help ?? title}
      disabled={disabled}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable ${className}` : 'woozy-focusable'}
      style={{
        position: 'relative',
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        height: HEIGHT.regular,
        paddingLeft: EDGE.word,
        paddingRight: EDGE.word,
        border: 'none',
        background: 'transparent',
        color: fg,
        cursor: disabled ? 'default' : 'pointer',
        whiteSpace: 'nowrap',
        flexShrink: 0,
        borderRadius: ink.radius.compact,
        ...style,
      }}
    >
      {/* Inset hover wash matching TabFace (vertical inset Space.xs = 4px) */}
      <span
        aria-hidden="true"
        style={{
          position: 'absolute',
          left: 0,
          right: 0,
          top: SPACE.xs,
          bottom: SPACE.xs,
          borderRadius: ink.radius.compact,
          backgroundColor: hot ? rgbaToCss(ink.hover) : 'transparent',
          transition: 'background-color 120ms ease-out',
          pointerEvents: 'none',
        }}
      />

      <span
        style={{
          position: 'relative',
          display: 'inline-flex',
          alignItems: 'center',
          gap: SPACE.xs,
        }}
      >
        <span style={{ display: 'inline-grid', placeItems: 'center' }}>
          <span
            aria-hidden="true"
            className="woozy-role-label"
            style={{
              gridArea: '1 / 1',
              visibility: 'hidden',
              fontFamily: boldTypo.fontFamily,
              fontSize: boldTypo.fontSizePx,
              fontWeight: boldTypo.fontWeight,
              letterSpacing: boldTypo.letterSpacingPx,
              lineHeight: boldTypo.lineHeightCss,
            }}
          >
            {title}
          </span>
          <span
            className="woozy-role-label"
            style={{
              gridArea: '1 / 1',
              fontFamily: (on ? boldTypo : regularTypo).fontFamily,
              fontSize: (on ? boldTypo : regularTypo).fontSizePx,
              fontWeight: (on ? boldTypo : regularTypo).fontWeight,
              letterSpacing: (on ? boldTypo : regularTypo).letterSpacingPx,
              lineHeight: (on ? boldTypo : regularTypo).lineHeightCss,
            }}
          >
            {title}
          </span>
        </span>
        {chevron && (
          <MailIcon icon="chevron.down" size={ICON_SIZE.inline} weight={500} color={fg} />
        )}
        {/* 2px choiceMark bar sitting cleanly under the word */}
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: -5,
            height: 2,
            borderRadius: ink.style.squareShapes ? 0 : 9999,
            backgroundColor: on ? rgbaToCss(choiceMark(ink)) : 'transparent',
            transition: 'background-color 120ms ease-out',
          }}
        />
      </span>

      {busy && (
        <span
          style={{
            position: 'absolute',
            top: SPACE.m - 2,
            right: 1,
            display: 'inline-flex',
          }}
        >
          <ProgressDot decorative />
        </span>
      )}
    </button>
  );
}

// ---------------------------------------------------------------------------
// TabRow with Responsive More Overflow Menu
// ---------------------------------------------------------------------------

export interface TabRowProps {
  readonly items: readonly TabItem[];
  readonly value: string;
  readonly onChange: (id: string) => void;
  readonly spacing?: number;
  readonly moreLabel?: string;
  readonly label?: string;
  /** Optional trailing control (e.g. Account filter MenuWord). */
  readonly trailing?: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function TabRow({
  items,
  value,
  onChange,
  spacing = SPACE.s,
  moreLabel = 'More',
  label = 'Tabs',
  trailing,
  className,
  style,
}: TabRowProps): React.ReactElement {
  const ink = useInk();
  const containerRef = useRef<HTMLDivElement | null>(null);
  const measureRefs = useRef<Array<HTMLSpanElement | null>>([]);
  const moreMeasureRef = useRef<HTMLSpanElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const [visibleCount, setVisibleCount] = useState<number>(items.length);
  const [menuOpen, setMenuOpen] = useState(false);
  const [hoveredMenuId, setHoveredMenuId] = useState<string | null>(null);

  const probeTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  const recomputeOverflow = (): void => {
    const container = containerRef.current;
    if (!container) return;
    const available = container.clientWidth;
    if (available <= 0) {
      setVisibleCount(items.length);
      return;
    }

    const widths = items.map((_, i) => measureRefs.current[i]?.offsetWidth ?? 64);
    const totalAll = widths.reduce((sum, w, idx) => sum + w + (idx > 0 ? spacing : 0), 0);
    if (totalAll <= available) {
      setVisibleCount(items.length);
      return;
    }

    const measuredMore = moreMeasureRef.current?.offsetWidth ?? 0;
    // As wide as it is drawn, so a tab that fits is not folded away.
    const moreReserve = measuredMore > 0 ? measuredMore + ICON_SIZE.inline + SPACE.xs + 6 : 88;
    let used = 0;
    let fit = 0;
    for (let i = 0; i < widths.length; i++) {
      const next = used + (i > 0 ? spacing : 0) + widths[i];
      if (next + spacing + moreReserve <= available) {
        used = next;
        fit = i + 1;
      } else {
        break;
      }
    }
    setVisibleCount(Math.max(1, fit));
  };

  useLayoutEffect(() => {
    recomputeOverflow();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    items,
    spacing,
    moreLabel,
    ink.themeID,
    ink.face.sizeScale,
    ink.face.windowsStack,
    ink.style.label.uppercase,
    ink.style.label.tracking,
    ink.style.smallCapsLabels,
  ]);

  useEffect(() => {
    const container = containerRef.current;
    if (!container || typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(() => recomputeOverflow());
    observer.observe(container);
    return () => observer.disconnect();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    items,
    spacing,
    moreLabel,
    ink.themeID,
    ink.face.sizeScale,
    ink.face.windowsStack,
    ink.style.label.uppercase,
    ink.style.label.tracking,
    ink.style.smallCapsLabels,
  ]);

  useEffect(() => {
    if (!menuOpen) return;
    const onPointerDown = (event: MouseEvent): void => {
      if (menuRef.current && !menuRef.current.contains(event.target as Node)) {
        setMenuOpen(false);
      }
    };
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        event.stopImmediatePropagation();
        setMenuOpen(false);
      }
    };
    document.addEventListener('mousedown', onPointerDown);
    window.addEventListener('keydown', onKeyDown, true);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      window.removeEventListener('keydown', onKeyDown, true);
    };
  }, [menuOpen]);

  const visibleItems = items.slice(0, visibleCount);
  const overflowItems = items.slice(visibleCount);
  const activeOverflow = overflowItems.find((item) => item.id === value) ?? null;

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      className={className}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        width: '100%',
        minHeight: HEIGHT.regular,
        ...style,
      }}
    >
      {/* Hidden width probe for deterministic ResizeObserver folding */}
      <div
        aria-hidden="true"
        style={{
          position: 'absolute',
          visibility: 'hidden',
          pointerEvents: 'none',
          height: 0,
          overflow: 'hidden',
          display: 'flex',
          gap: spacing,
        }}
      >
        {items.map((item, idx) => (
          <span
            key={item.id}
            ref={(el) => {
              measureRefs.current[idx] = el;
            }}
            className="woozy-role-label"
            style={{
              display: 'inline-block',
              paddingLeft: EDGE.word,
              paddingRight: EDGE.word,
              fontFamily: probeTypo.fontFamily,
              fontSize: probeTypo.fontSizePx,
              fontWeight: probeTypo.fontWeight,
              letterSpacing: probeTypo.letterSpacingPx,
              textTransform: ink.style.label.uppercase ? 'uppercase' : undefined,
              fontVariantCaps: ink.style.smallCapsLabels ? 'small-caps' : undefined,
              whiteSpace: 'nowrap',
            }}
          >
            {item.title}
          </span>
        ))}
        <span
          ref={moreMeasureRef}
          className="woozy-role-label"
          style={{
            display: 'inline-block',
            paddingLeft: EDGE.word,
            paddingRight: EDGE.word,
            fontFamily: probeTypo.fontFamily,
            fontSize: probeTypo.fontSizePx,
            fontWeight: probeTypo.fontWeight,
            letterSpacing: probeTypo.letterSpacingPx,
            textTransform: ink.style.label.uppercase ? 'uppercase' : undefined,
            fontVariantCaps: ink.style.smallCapsLabels ? 'small-caps' : undefined,
            whiteSpace: 'nowrap',
          }}
        >
          {activeOverflow ? activeOverflow.title : moreLabel}
        </span>
      </div>

      <div
        ref={containerRef}
        role="tablist"
        aria-label={label}
        style={{
          display: 'flex',
          alignItems: 'center',
          flex: 1,
          minWidth: 0,
          gap: spacing,
          marginLeft: -EDGE.word,
          marginRight: trailing ? SPACE.s : -EDGE.word,
        }}
      >
        {visibleItems.map((item) => (
          <Tab
            key={item.id}
            title={item.title}
            on={item.id === value}
            help={item.help}
            busy={item.busy}
            disabled={item.disabled}
            onClick={() => onChange(item.id)}
          />
        ))}

        {overflowItems.length > 0 && (
          <div ref={menuRef} style={{ position: 'relative', display: 'inline-flex' }}>
            <Tab
              title={activeOverflow ? activeOverflow.title : moreLabel}
              on={activeOverflow !== null}
              busy={activeOverflow?.busy}
              chevron
              aria-haspopup="menu"
              aria-expanded={menuOpen}
              onClick={() => setMenuOpen((o) => !o)}
            />
            {menuOpen && (
              <div
                role="menu"
                aria-label={moreLabel}
                style={{
                  position: 'absolute',
                  top: '100%',
                  left: 0,
                  marginTop: SPACE.xs,
                  minWidth: 168,
                  padding: SPACE.xs,
                  backgroundColor: rgbaToCss(ink.raised),
                  borderRadius: ink.radius.box,
                  border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
                  boxShadow: shadowsToCss(ink.floatingShadows),
                  zIndex: 50,
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.hair,
                }}
              >
                {overflowItems.map((item) => {
                  const selected = item.id === value;
                  const hovering = hoveredMenuId === item.id;
                  return (
                    <button
                      key={item.id}
                      type="button"
                      role="menuitemradio"
                      aria-checked={selected}
                      disabled={item.disabled}
                      onClick={() => {
                        onChange(item.id);
                        setMenuOpen(false);
                      }}
                      onMouseEnter={() => setHoveredMenuId(item.id)}
                      onMouseLeave={() => setHoveredMenuId((prev) => (prev === item.id ? null : prev))}
                      className="woozy-focusable"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        gap: SPACE.s,
                        minHeight: HEIGHT.compact,
                        paddingLeft: SPACE.s,
                        paddingRight: SPACE.s,
                        border: 'none',
                        borderRadius: ink.radius.compact,
                        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
                        color: rgbaToCss(ink.primary),
                        fontFamily: noteTypo.fontFamily,
                        fontSize: noteTypo.fontSizePx,
                        fontWeight: selected ? 600 : noteTypo.fontWeight,
                        cursor: item.disabled ? 'default' : 'pointer',
                        textAlign: 'left',
                      }}
                    >
                      <span>{item.title}</span>
                      {selected && (
                        <MailIcon
                          icon="checkmark"
                          size={ICON_SIZE.inline}
                          weight={600}
                          color={rgbaToCss(choiceMark(ink))}
                        />
                      )}
                    </button>
                  );
                })}
              </div>
            )}
          </div>
        )}
      </div>

      {trailing && <div style={{ flexShrink: 0, display: 'inline-flex', alignItems: 'center' }}>{trailing}</div>}
    </div>
  );
}
