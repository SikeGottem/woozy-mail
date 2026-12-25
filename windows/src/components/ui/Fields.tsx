// Field and menu controls: InlineUnderline, LineField, BoxField, FilledField, FilledWord, MenuWord, and Dropdown.
import React, {
  useEffect,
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
import {
  EDGE,
  HEIGHT,
  ICON_SIZE,
  OPACITY,
  SPACE,
  STROKE,
  type FontWeight,
  type RGBA,
  type TypeStyle,
} from '../../theme/types';
import { Dot } from './Cards';
import { MailIcon } from './Icons';

// ---------------------------------------------------------------------------
// InlineUnderline (Controls.swift:13-28)
// ---------------------------------------------------------------------------

export interface InlineUnderlineProps {
  readonly focused: boolean;
  readonly hovering: boolean;
  readonly bad?: boolean;
}

export function InlineUnderline({
  focused,
  hovering,
  bad = false,
}: InlineUnderlineProps): React.ReactElement {
  const ink = useInk();
  const color = bad
    ? ink.red
    : focused
      ? choiceMark(ink)
      : hovering
        ? ink.secondary
        : ink.rule;
  const height = bad || focused ? `${STROKE.focus}px` : 'var(--ink-hairline)';

  return (
    <span
      aria-hidden="true"
      style={{
        position: 'absolute',
        left: 0,
        right: 0,
        bottom: 0,
        height,
        backgroundColor: rgbaToCss(color),
        transition: 'background-color 120ms ease-out, height 120ms ease-out',
        pointerEvents: 'none',
      }}
    />
  );
}

// ---------------------------------------------------------------------------
// LineField (Controls.swift:32-120)
// ---------------------------------------------------------------------------

export interface LineFieldProps {
  readonly label: string;
  readonly value: string;
  readonly onChange: (value: string) => void;
  readonly placeholder?: string;
  readonly width?: number | string;
  readonly typeStyle?: Extract<TypeStyle, 'title' | 'body' | 'note'>;
  readonly weight?: FontWeight;
  readonly digits?: boolean;
  readonly bad?: boolean;
  /** Enables multiline auto-growing textarea up to maxLines rows. */
  readonly maxLines?: number;
  readonly trailingInset?: number;
  /** False draws no underline at rest (e.g. event form title). */
  readonly restLine?: boolean;
  readonly placeholderWeight?: FontWeight;
  readonly disabled?: boolean;
  readonly autoFocus?: boolean;
  readonly onFocus?: () => void;
  readonly onBlur?: () => void;
  readonly onKeyDown?: (event: React.KeyboardEvent<HTMLInputElement | HTMLTextAreaElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function LineField({
  label,
  value,
  onChange,
  placeholder = '',
  width,
  typeStyle = 'body',
  weight = 400,
  digits = false,
  bad = false,
  maxLines,
  trailingInset = 0,
  restLine = true,
  placeholderWeight,
  disabled = false,
  autoFocus = false,
  onFocus,
  onBlur,
  onKeyDown,
  className,
  style,
}: LineFieldProps): React.ReactElement {
  const ink = useInk();
  const [focused, setFocused] = useState(false);
  const [hovering, setHovering] = useState(false);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);

  const isEmpty = value.length === 0;
  const effectiveWeight = isEmpty && placeholderWeight !== undefined ? placeholderWeight : weight;
  const typo = resolveRoleTypography(ink, typeStyle, effectiveWeight);
  const showLine = restLine || focused || bad || hovering;

  useEffect(() => {
    const el = textareaRef.current;
    if (!el || !maxLines) return;
    el.style.height = 'auto';
    const lineHeight = typo.fontSizePx + typo.lineSpacingPx;
    const maxHeight = lineHeight * maxLines;
    el.style.height = `${Math.min(el.scrollHeight, maxHeight)}px`;
  }, [value, maxLines, typo.fontSizePx, typo.lineSpacingPx]);

  const inputStyle: CSSProperties = {
    width: '100%',
    border: 'none',
    outline: 'none',
    background: 'transparent',
    padding: 0,
    margin: 0,
    fontFamily: typo.fontFamily,
    fontSize: typo.fontSizePx,
    fontWeight: typo.fontWeight,
    letterSpacing: typo.letterSpacingPx,
    lineHeight: typo.lineHeightCss,
    color: rgbaToCss(bad ? ink.red : ink.primary),
    resize: 'none',
  };

  return (
    <div
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: maxLines ? 'flex-start' : 'center',
        width: width ?? '100%',
        minHeight: HEIGHT.compact,
        paddingTop: SPACE.xs,
        paddingBottom: SPACE.xs + SPACE.hair,
        paddingRight: trailingInset,
        opacity: disabled ? OPACITY.disabled : 1,
        ...style,
      }}
    >
      {isEmpty && placeholder && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            left: 0,
            right: trailingInset,
            top: SPACE.xs,
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: resolveRoleTypography(ink, typeStyle, placeholderWeight ?? weight).fontWeight,
            letterSpacing: typo.letterSpacingPx,
            lineHeight: typo.lineHeightCss,
            color: rgbaToCss(bad ? ink.red : ink.secondary),
            pointerEvents: 'none',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {placeholder}
        </span>
      )}

      {maxLines && maxLines > 1 ? (
        <textarea
          ref={textareaRef}
          rows={1}
          aria-label={bad ? `${label}, invalid value` : label}
          aria-invalid={bad || undefined}
          value={value}
          disabled={disabled}
          autoFocus={autoFocus}
          onChange={(e) => onChange(e.target.value)}
          onFocus={() => {
            setFocused(true);
            onFocus?.();
          }}
          onBlur={() => {
            setFocused(false);
            onBlur?.();
          }}
          onKeyDown={onKeyDown}
          className={digits ? 'woozy-tabular-nums' : undefined}
          style={inputStyle}
        />
      ) : (
        <input
          type="text"
          aria-label={bad ? `${label}, invalid value` : label}
          aria-invalid={bad || undefined}
          value={value}
          disabled={disabled}
          autoFocus={autoFocus}
          onChange={(e) => onChange(e.target.value)}
          onFocus={() => {
            setFocused(true);
            onFocus?.();
          }}
          onBlur={() => {
            setFocused(false);
            onBlur?.();
          }}
          onKeyDown={onKeyDown}
          className={digits ? 'woozy-tabular-nums' : undefined}
          style={inputStyle}
        />
      )}

      {showLine && <InlineUnderline focused={focused} hovering={hovering && restLine} bad={bad} />}
    </div>
  );
}

// ---------------------------------------------------------------------------
// BoxField (Controls.swift:701-744)
// ---------------------------------------------------------------------------

export interface BoxFieldProps {
  readonly label: string;
  readonly value: string;
  readonly onChange: (value: string) => void;
  readonly placeholder?: string;
  readonly multiline?: boolean;
  readonly minHeight?: number;
  readonly rows?: number;
  readonly typeStyle?: Extract<TypeStyle, 'body' | 'note'>;
  readonly bad?: boolean;
  readonly disabled?: boolean;
  readonly autoFocus?: boolean;
  readonly leading?: ReactNode;
  readonly trailing?: ReactNode;
  readonly onFocus?: () => void;
  readonly onBlur?: () => void;
  readonly onKeyDown?: (event: React.KeyboardEvent<HTMLInputElement | HTMLTextAreaElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function BoxField({
  label,
  value,
  onChange,
  placeholder = '',
  multiline = false,
  minHeight,
  rows = 4,
  typeStyle = 'body',
  bad = false,
  disabled = false,
  autoFocus = false,
  leading,
  trailing,
  onFocus,
  onBlur,
  onKeyDown,
  className,
  style,
}: BoxFieldProps): React.ReactElement {
  const ink = useInk();
  const [focused, setFocused] = useState(false);
  const [hovering, setHovering] = useState(false);

  const typo = resolveRoleTypography(ink, typeStyle, 400, 'body');
  const isLinedSingle = ink.style.controls === 'lined' && !multiline;
  const radius = multiline ? ink.radius.box : ink.radius.control;
  const hard = ink.style.hardShadow;

  const borderColor = bad
    ? ink.red
    : focused && !multiline
      ? choiceMark(ink)
      : // A writing box in use is edged in ink: accent is kept for what is open, unread or Send.
        boxEdge(ink, hovering || focused ? ink.secondary : ink.rule);
  const borderWidth = boxEdgeWidth(ink, (focused && !multiline) || bad ? STROKE.focus : STROKE.outline);

  const inputStyle: CSSProperties = {
    flex: 1,
    width: '100%',
    minWidth: 0,
    border: 'none',
    outline: 'none',
    background: 'transparent',
    padding: 0,
    margin: 0,
    fontFamily: typo.fontFamily,
    fontSize: typo.fontSizePx,
    fontWeight: typo.fontWeight,
    letterSpacing: typo.letterSpacingPx,
    lineHeight: typo.lineHeightCss,
    color: rgbaToCss(bad ? ink.red : ink.primary),
    resize: 'none',
  };

  const containerStyle: CSSProperties = isLinedSingle
    ? {
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        width: '100%',
        minHeight: Math.max(HEIGHT.regular, minHeight ?? 0),
        paddingLeft: SPACE.xs,
        paddingRight: SPACE.xs,
        paddingTop: SPACE.s,
        paddingBottom: SPACE.s,
        backgroundColor: 'transparent',
        opacity: disabled ? OPACITY.disabled : 1,
      }
    : {
        position: 'relative',
        display: 'flex',
        alignItems: multiline ? 'flex-start' : 'center',
        gap: SPACE.s,
        width: '100%',
        minHeight: Math.max(HEIGHT.regular, minHeight ?? 0),
        paddingLeft: SPACE.m,
        paddingRight: SPACE.m,
        paddingTop: SPACE.s,
        paddingBottom: SPACE.s,
        backgroundColor: rgbaToCss(ink.paper),
        borderRadius: radius,
        border: `${borderWidth}px solid ${rgbaToCss(borderColor)}`,
        boxShadow: hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
        transition: 'border-color 120ms ease-out',
        opacity: disabled ? OPACITY.disabled : 1,
      };

  return (
    <div
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className}
      style={{ ...containerStyle, ...style }}
    >
      {leading}
      {multiline ? (
        <textarea
          rows={rows}
          aria-label={label}
          aria-invalid={bad || undefined}
          value={value}
          placeholder={placeholder}
          disabled={disabled}
          autoFocus={autoFocus}
          onChange={(e) => onChange(e.target.value)}
          onFocus={() => {
            setFocused(true);
            onFocus?.();
          }}
          onBlur={() => {
            setFocused(false);
            onBlur?.();
          }}
          onKeyDown={onKeyDown}
          style={inputStyle}
        />
      ) : (
        <input
          type="text"
          aria-label={label}
          aria-invalid={bad || undefined}
          value={value}
          placeholder={placeholder}
          disabled={disabled}
          autoFocus={autoFocus}
          onChange={(e) => onChange(e.target.value)}
          onFocus={() => {
            setFocused(true);
            onFocus?.();
          }}
          onBlur={() => {
            setFocused(false);
            onBlur?.();
          }}
          onKeyDown={onKeyDown}
          style={inputStyle}
        />
      )}
      {trailing}
      {isLinedSingle && <InlineUnderline focused={focused} hovering={hovering} bad={bad} />}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Well Helper (shared by FilledField & FilledWord, Controls.swift:126-185)
// ---------------------------------------------------------------------------

function useWellStyle(focused: boolean, hovering: boolean, bad: boolean, disabled: boolean): CSSProperties {
  const ink = useInk();
  const enabled = !disabled;
  const isLined = ink.style.controls === 'lined';

  if (isLined) {
    return {
      position: 'relative',
      display: 'inline-flex',
      alignItems: 'center',
      minHeight: HEIGHT.compact,
      paddingLeft: SPACE.s,
      paddingRight: SPACE.s,
      backgroundColor: 'transparent',
      border: 'none',
      borderRadius: 0,
      opacity: enabled ? 1 : OPACITY.disabled,
    };
  }

  const outline = ink.style.outline;
  let border = '1px solid transparent';
  if (bad || focused) {
    border = `${boxEdgeWidth(ink, STROKE.focus)}px solid ${rgbaToCss(bad ? ink.red : ink.accent)}`;
  } else if (outline) {
    border = `${outline.width}px solid ${rgbaToCss(outline.colour)}`;
  } else if (ink.increaseContrast) {
    border = `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`;
  }

  return {
    position: 'relative',
    display: 'inline-flex',
    alignItems: 'center',
    minHeight: HEIGHT.compact,
    paddingLeft: SPACE.s,
    paddingRight: SPACE.s,
    borderRadius: ink.radius.compact,
    backgroundColor: rgbaToCss(hovering && enabled && !focused ? ink.buttonFill : ink.wash),
    border,
    transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
    opacity: enabled ? 1 : OPACITY.disabled,
  };
}

// ---------------------------------------------------------------------------
// FilledField (Controls.swift:188-221)
// ---------------------------------------------------------------------------

export interface FilledFieldProps {
  readonly label: string;
  readonly value: string;
  readonly onChange: (value: string) => void;
  readonly placeholder?: string;
  readonly digits?: boolean;
  readonly bad?: boolean;
  readonly disabled?: boolean;
  readonly onFocus?: () => void;
  readonly onBlur?: () => void;
  readonly onKeyDown?: (event: React.KeyboardEvent<HTMLInputElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function FilledField({
  label,
  value,
  onChange,
  placeholder = '',
  digits = true,
  bad = false,
  disabled = false,
  onFocus,
  onBlur,
  onKeyDown,
  className,
  style,
}: FilledFieldProps): React.ReactElement {
  const ink = useInk();
  const [focused, setFocused] = useState(false);
  const [hovering, setHovering] = useState(false);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const wellStyle = useWellStyle(focused, hovering, bad, disabled);
  const typo = resolveRoleTypography(ink, 'body', 400, 'body');

  return (
    <div
      onClick={() => inputRef.current?.focus()}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className}
      style={{
        ...wellStyle,
        width: '100%',
        cursor: disabled ? 'default' : 'text',
        ...style,
      }}
    >
      <input
        ref={inputRef}
        type="text"
        aria-label={bad ? `${label}, not a time yet` : label}
        aria-invalid={bad || undefined}
        value={value}
        placeholder={placeholder}
        disabled={disabled}
        onChange={(e) => onChange(e.target.value)}
        onFocus={() => {
          setFocused(true);
          onFocus?.();
        }}
        onBlur={() => {
          setFocused(false);
          onBlur?.();
        }}
        onKeyDown={onKeyDown}
        className={digits ? 'woozy-tabular-nums' : undefined}
        style={{
          width: '100%',
          minWidth: 0,
          border: 'none',
          outline: 'none',
          background: 'transparent',
          padding: 0,
          margin: 0,
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: typo.lineHeightCss,
          color: rgbaToCss(bad ? ink.red : ink.primary),
        }}
      />
      {ink.style.controls === 'lined' && (
        <InlineUnderline focused={focused} hovering={hovering && !disabled} bad={bad} />
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// FilledWord (Controls.swift:225-247)
// ---------------------------------------------------------------------------

export interface FilledWordProps {
  readonly title: string;
  /** True while its popover/month picker is open (draws focus edge). */
  readonly on?: boolean;
  readonly fills?: boolean;
  readonly disabled?: boolean;
  readonly help?: string;
  readonly onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function FilledWord({
  title,
  on = false,
  fills = false,
  disabled = false,
  help,
  onClick,
  className,
  style,
}: FilledWordProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const wellStyle = useWellStyle(on, hovering, false, disabled);
  const typo = resolveRoleTypography(ink, 'body', 400, 'body');

  return (
    <button
      type="button"
      disabled={disabled}
      aria-expanded={on || undefined}
      title={help}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={className ? `woozy-focusable woozy-tabular-nums ${className}` : 'woozy-focusable woozy-tabular-nums'}
      style={{
        ...wellStyle,
        width: fills ? '100%' : undefined,
        justifyContent: 'flex-start',
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        lineHeight: typo.lineHeightCss,
        color: rgbaToCss(ink.primary),
        whiteSpace: 'nowrap',
        cursor: disabled ? 'default' : 'pointer',
        ...style,
      }}
    >
      <span>{title}</span>
      {ink.style.controls === 'lined' && (
        <InlineUnderline focused={on} hovering={hovering && !disabled} bad={false} />
      )}
    </button>
  );
}

// ---------------------------------------------------------------------------
// Shared Menu Option & Popover Menu List (MenuWord + Dropdown)
// ---------------------------------------------------------------------------

export interface MenuOption {
  readonly value: string;
  readonly label: string;
  readonly tail?: string;
  readonly dot?: string | RGBA;
  readonly disabled?: boolean;
}

interface FloatingOptionListProps {
  readonly label: string;
  readonly options: readonly MenuOption[];
  readonly value?: string;
  readonly onSelect: (value: string) => void;
  readonly onClose: () => void;
  readonly align?: 'start' | 'end';
  readonly minWidth?: number | string;
}

function FloatingOptionList({
  label,
  options,
  value,
  onSelect,
  onClose,
  align = 'start',
  minWidth = 180,
}: FloatingOptionListProps): React.ReactElement {
  const ink = useInk();
  const [hoveredVal, setHoveredVal] = useState<string | null>(null);
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      role="listbox"
      aria-label={label}
      style={{
        position: 'absolute',
        top: '100%',
        left: align === 'start' ? 0 : undefined,
        right: align === 'end' ? 0 : undefined,
        marginTop: SPACE.xs,
        minWidth,
        maxHeight: 280,
        overflowY: 'auto',
        padding: SPACE.xs,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 60,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.hair,
      }}
    >
      {options.map((opt) => {
        const selected = opt.value === value;
        const hovering = hoveredVal === opt.value && !opt.disabled;
        return (
          <button
            key={opt.value}
            type="button"
            role="option"
            aria-selected={selected}
            disabled={opt.disabled}
            onClick={() => {
              if (!opt.disabled) {
                onSelect(opt.value);
                onClose();
              }
            }}
            onMouseEnter={() => setHoveredVal(opt.value)}
            onMouseLeave={() => setHoveredVal((p) => (p === opt.value ? null : p))}
            className="woozy-focusable"
            style={{
              display: 'flex',
              alignItems: 'center',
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
              lineHeight: noteTypo.lineHeightCss,
              cursor: opt.disabled ? 'default' : 'pointer',
              opacity: opt.disabled ? OPACITY.disabled : 1,
              textAlign: 'left',
              whiteSpace: 'nowrap',
            }}
          >
            {opt.dot !== undefined && <Dot color={opt.dot} size={8} />}
            <span style={{ flex: 1, overflow: 'hidden', textOverflow: 'ellipsis' }}>
              <span>{opt.label}</span>
              {opt.tail && (
                <span style={{ color: rgbaToCss(ink.secondary), fontWeight: 400 }}>{opt.tail}</span>
              )}
            </span>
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
  );
}

// ---------------------------------------------------------------------------
// MenuWord (Controls.swift:490-557)
// ---------------------------------------------------------------------------

export interface MenuWordProps {
  readonly label: string;
  readonly value: string;
  readonly options: readonly MenuOption[];
  readonly onChange: (value: string) => void;
  /** Override display title; defaults to selected option's label. */
  readonly title?: string;
  readonly tail?: string;
  readonly dot?: string | RGBA;
  readonly typeStyle?: Extract<TypeStyle, 'note' | 'body'>;
  readonly colour?: string | RGBA;
  readonly align?: 'start' | 'end';
  /** Constrain label with ellipsis inside narrow cards/grids (default false). */
  readonly truncate?: boolean;
  readonly disabled?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function MenuWord({
  label,
  value,
  options,
  onChange,
  title,
  tail,
  dot,
  typeStyle = 'note',
  colour,
  align = 'start',
  truncate = false,
  disabled = false,
  className,
  style,
}: MenuWordProps): React.ReactElement {
  const ink = useInk();
  const [open, setOpen] = useState(false);
  const [hovering, setHovering] = useState(false);
  const wrapRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!open) return;
    const onOutside = (event: MouseEvent): void => {
      if (wrapRef.current && !wrapRef.current.contains(event.target as Node)) setOpen(false);
    };
    const onEsc = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        event.stopImmediatePropagation();
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onEsc, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onEsc, true);
    };
  }, [open]);

  const current = options.find((o) => o.value === value);
  const shownTitle = title ?? current?.label ?? value;
  const shownTail = tail ?? current?.tail;
  const shownDot = dot ?? current?.dot;
  const typo = resolveRoleTypography(ink, typeStyle, 400, 'body');
  const fg = colour === undefined ? rgbaToCss(ink.primary) : typeof colour === 'string' ? colour : rgbaToCss(colour);
  const hot = (hovering || open) && !disabled;

  return (
    <div
      ref={wrapRef}
      className={className}
      style={{
        position: 'relative',
        display: 'inline-flex',
        ...(truncate ? { maxWidth: `calc(100% + ${EDGE.word * 2}px)`, minWidth: 0 } : undefined),
        marginLeft: -EDGE.word,
        marginRight: -EDGE.word,
        ...style,
      }}
    >
      <button
        type="button"
        disabled={disabled}
        aria-label={label}
        aria-haspopup="listbox"
        aria-expanded={open}
        onClick={() => {
          if (!disabled) setOpen((v) => !v);
        }}
        onMouseEnter={() => setHovering(true)}
        onMouseLeave={() => setHovering(false)}
        className="woozy-focusable"
        style={{
          position: 'relative',
          display: 'inline-flex',
          alignItems: 'center',
          ...(truncate ? { maxWidth: '100%', minWidth: 0 } : undefined),
          minHeight: HEIGHT.compact,
          paddingLeft: EDGE.word,
          paddingRight: EDGE.word,
          border: 'none',
          borderRadius: ink.radius.compact,
          backgroundColor: hot ? rgbaToCss(ink.hover) : 'transparent',
          cursor: disabled ? 'default' : 'pointer',
          opacity: disabled ? OPACITY.disabled : 1,
          textTransform: 'inherit',
          letterSpacing: 'inherit',
          transition: 'background-color 120ms ease-out',
        }}
      >
        <span
          style={{
            position: 'relative',
            display: 'inline-flex',
            alignItems: 'center',
            gap: 6,
            ...(truncate ? { maxWidth: '100%', minWidth: 0 } : undefined),
            paddingTop: SPACE.xs,
            paddingBottom: SPACE.xs,
          }}
        >
          {shownDot !== undefined && <Dot color={shownDot} size={8} />}
          <span
            style={{
              fontFamily: typo.fontFamily,
              fontSize: typo.fontSizePx,
              fontWeight: typo.fontWeight,
              lineHeight: typo.lineHeightCss,
              color: fg,
              whiteSpace: 'nowrap',
              ...(truncate
                ? { overflow: 'hidden', textOverflow: 'ellipsis', minWidth: 0, flex: '0 1 auto' }
                : undefined),
            }}
          >
            <span>{shownTitle}</span>
            {shownTail && (
              <span style={{ color: rgbaToCss(ink.secondary) }}>{shownTail}</span>
            )}
          </span>
          <MailIcon
            icon="chevron.up.chevron.down"
            size={ICON_SIZE.inline}
            weight={500}
            color={rgbaToCss(ink.secondary)}
          />
          <InlineUnderline focused={open} hovering={hot} bad={false} />
        </span>
      </button>

      {open && (
        <FloatingOptionList
          label={label}
          options={options}
          value={value}
          onSelect={onChange}
          onClose={() => setOpen(false)}
          align={align}
        />
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Dropdown (Controls.swift:663-695)
// ---------------------------------------------------------------------------

export interface DropdownProps {
  readonly label: string;
  readonly value: string;
  readonly options: readonly MenuOption[];
  readonly onChange: (value: string) => void;
  readonly title?: string;
  readonly tail?: string;
  readonly dot?: string | RGBA;
  readonly disabled?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export function Dropdown({
  label,
  value,
  options,
  onChange,
  title,
  tail,
  dot,
  disabled = false,
  className,
  style,
}: DropdownProps): React.ReactElement {
  const ink = useInk();
  const [open, setOpen] = useState(false);
  const [hovering, setHovering] = useState(false);
  const wrapRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!open) return;
    const onOutside = (event: MouseEvent): void => {
      if (wrapRef.current && !wrapRef.current.contains(event.target as Node)) setOpen(false);
    };
    const onEsc = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        event.stopImmediatePropagation();
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', onOutside);
    window.addEventListener('keydown', onEsc, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      window.removeEventListener('keydown', onEsc, true);
    };
  }, [open]);

  const current = options.find((o) => o.value === value);
  const shownTitle = title ?? current?.label ?? value;
  const shownTail = tail ?? current?.tail;
  const shownDot = dot ?? current?.dot;
  const typo = resolveRoleTypography(ink, 'body', 400, 'body');
  const isLined = ink.style.controls === 'lined';
  const hard = ink.style.hardShadow;

  const borderColor = open
    ? choiceMark(ink)
    : boxEdge(ink, hovering ? ink.secondary : ink.rule);
  const borderWidth = boxEdgeWidth(ink, open ? STROKE.focus : STROKE.outline);

  const triggerStyle: CSSProperties = isLined
    ? {
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        width: '100%',
        minHeight: HEIGHT.regular,
        paddingLeft: SPACE.xs,
        paddingRight: SPACE.xs,
        paddingTop: SPACE.s,
        paddingBottom: SPACE.s,
        backgroundColor: 'transparent',
        border: 'none',
        borderRadius: 0,
        cursor: disabled ? 'default' : 'pointer',
        opacity: disabled ? OPACITY.disabled : 1,
        textAlign: 'left',
      }
    : {
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        width: '100%',
        minHeight: HEIGHT.regular,
        paddingLeft: SPACE.m,
        paddingRight: SPACE.m,
        paddingTop: SPACE.s,
        paddingBottom: SPACE.s,
        backgroundColor: rgbaToCss(ink.paper),
        borderRadius: ink.radius.control,
        border: `${borderWidth}px solid ${rgbaToCss(borderColor)}`,
        boxShadow: hard ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}` : undefined,
        cursor: disabled ? 'default' : 'pointer',
        opacity: disabled ? OPACITY.disabled : 1,
        textAlign: 'left',
        transition: 'border-color 120ms ease-out',
      };

  return (
    <div
      ref={wrapRef}
      className={className}
      style={{ position: 'relative', width: '100%', ...style }}
    >
      <button
        type="button"
        disabled={disabled}
        aria-label={label}
        aria-haspopup="listbox"
        aria-expanded={open}
        onClick={() => {
          if (!disabled) setOpen((v) => !v);
        }}
        onMouseEnter={() => setHovering(true)}
        onMouseLeave={() => setHovering(false)}
        className="woozy-focusable"
        style={triggerStyle}
      >
        {shownDot !== undefined && <Dot color={shownDot} size={9} />}
        <span
          style={{
            flex: 1,
            minWidth: 0,
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
            fontFamily: typo.fontFamily,
            fontSize: typo.fontSizePx,
            fontWeight: typo.fontWeight,
            lineHeight: typo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          <span>{shownTitle}</span>
          {shownTail && <span style={{ color: rgbaToCss(ink.secondary) }}>{shownTail}</span>}
        </span>
        <MailIcon
          icon="chevron.up.chevron.down"
          size={ICON_SIZE.inline}
          weight={500}
          color={rgbaToCss(ink.secondary)}
        />
        {isLined && <InlineUnderline focused={open} hovering={hovering && !disabled} bad={false} />}
      </button>

      {open && (
        <FloatingOptionList
          label={label}
          options={options}
          value={value}
          onSelect={onChange}
          onClose={() => setOpen(false)}
          minWidth="100%"
        />
      )}
    </div>
  );
}
