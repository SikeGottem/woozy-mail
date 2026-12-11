// Visual Settings design primitives & 16 pure SVG/CSS wireframe and live preview diagrams matching macOS SettingsVisualKit.swift across all 20 themes.
import React, { useMemo, useState, type ReactNode } from 'react';
import {
  AlertTriangle,
  Archive,
  AtSign,
  Bell,
  BellOff,
  Calendar,
  Check,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Clock,
  Columns2,
  Cpu,
  Download,
  Eye,
  EyeOff,
  FileText,
  Globe,
  HardDrive,
  Home,
  Inbox,
  KeyRound,
  Keyboard,
  LayoutGrid,
  ListChecks,
  Mail,
  MessageSquare,
  Monitor,
  Moon,
  Palette,
  PenTool,
  RefreshCw,
  Reply,
  ReplyAll,
  Search,
  Send,
  Settings,
  Shield,
  ShieldCheck,
  Sliders,
  Sparkles,
  Sun,
  Tag,
  Terminal,
  Trash2,
  UserCheck,
  Wand2,
  Zap,
} from 'lucide-react';
import { KeyCap, SwitchToggle, TextButton } from '../../components/ui';
import { composite, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { OPACITY, SPACE, STROKE, type RGBA } from '../../theme/types';
import type { Preferences } from '../../types/models';

// ---------------------------------------------------------------------------
// Crisp Icon Resolver (backed by lucide-react, honoring ink.style.iconWeight)
// ---------------------------------------------------------------------------

export type KitIconName =
  | 'settings'
  | 'accounts'
  | 'ai'
  | 'mail'
  | 'calendar'
  | 'tasks'
  | 'writing'
  | 'appearance'
  | 'shortcuts'
  | 'sparkles'
  | 'zap'
  | 'sliders'
  | 'wand'
  | 'cpu'
  | 'monitor'
  | 'globe'
  | 'terminal'
  | 'shield'
  | 'shieldCheck'
  | 'bell'
  | 'bellOff'
  | 'moon'
  | 'sun'
  | 'clock'
  | 'home'
  | 'inbox'
  | 'tag'
  | 'refresh'
  | 'reply'
  | 'replyAll'
  | 'send'
  | 'archive'
  | 'eye'
  | 'eyeOff'
  | 'key'
  | 'download'
  | 'search'
  | 'check'
  | 'checkCircle'
  | 'alert'
  | 'message'
  | 'fileText'
  | 'columns'
  | 'layoutGrid'
  | 'userCheck'
  | 'hardDrive'
  | 'trash';

export function KitIcon({
  name,
  size = 15,
  color = 'currentColor',
}: {
  readonly name: KitIconName;
  readonly size?: number;
  readonly color?: string;
}): React.ReactElement {
  const ink = useInk();
  const sw =
    ink.style.iconWeight === 300
      ? 1.4
      : ink.style.iconWeight === 400
        ? 1.6
        : ink.style.iconWeight === 600
          ? 2.1
          : 1.85;
  const props = { size, color, strokeWidth: sw, 'aria-hidden': true as const, style: { flexShrink: 0 } };

  switch (name) {
    case 'settings':
      return <Settings {...props} />;
    case 'accounts':
      return <AtSign {...props} />;
    case 'ai':
      return <Cpu {...props} />;
    case 'mail':
      return <Mail {...props} />;
    case 'calendar':
      return <Calendar {...props} />;
    case 'tasks':
      return <ListChecks {...props} />;
    case 'writing':
      return <PenTool {...props} />;
    case 'appearance':
      return <Palette {...props} />;
    case 'shortcuts':
      return <Keyboard {...props} />;
    case 'sparkles':
      return <Sparkles {...props} />;
    case 'zap':
      return <Zap {...props} />;
    case 'sliders':
      return <Sliders {...props} />;
    case 'wand':
      return <Wand2 {...props} />;
    case 'cpu':
      return <Cpu {...props} />;
    case 'monitor':
      return <Monitor {...props} />;
    case 'globe':
      return <Globe {...props} />;
    case 'terminal':
      return <Terminal {...props} />;
    case 'shield':
      return <Shield {...props} />;
    case 'shieldCheck':
      return <ShieldCheck {...props} />;
    case 'bell':
      return <Bell {...props} />;
    case 'bellOff':
      return <BellOff {...props} />;
    case 'moon':
      return <Moon {...props} />;
    case 'sun':
      return <Sun {...props} />;
    case 'clock':
      return <Clock {...props} />;
    case 'home':
      return <Home {...props} />;
    case 'inbox':
      return <Inbox {...props} />;
    case 'tag':
      return <Tag {...props} />;
    case 'refresh':
      return <RefreshCw {...props} />;
    case 'reply':
      return <Reply {...props} />;
    case 'replyAll':
      return <ReplyAll {...props} />;
    case 'send':
      return <Send {...props} />;
    case 'archive':
      return <Archive {...props} />;
    case 'eye':
      return <Eye {...props} />;
    case 'eyeOff':
      return <EyeOff {...props} />;
    case 'key':
      return <KeyRound {...props} />;
    case 'download':
      return <Download {...props} />;
    case 'search':
      return <Search {...props} />;
    case 'check':
      return <Check {...props} />;
    case 'checkCircle':
      return <CheckCircle2 {...props} />;
    case 'alert':
      return <AlertTriangle {...props} />;
    case 'message':
      return <MessageSquare {...props} />;
    case 'fileText':
      return <FileText {...props} />;
    case 'columns':
      return <Columns2 {...props} />;
    case 'layoutGrid':
      return <LayoutGrid {...props} />;
    case 'userCheck':
      return <UserCheck {...props} />;
    case 'hardDrive':
      return <HardDrive {...props} />;
    case 'trash':
      return <Trash2 {...props} />;
  }
}

// ---------------------------------------------------------------------------
// 1. SettingsBadgePill
// ---------------------------------------------------------------------------

export type BadgeTone = 'neutral' | 'accent' | 'green' | 'amber' | 'red';

export interface SettingsBadgePillProps {
  readonly label: string;
  readonly icon?: KitIconName;
  readonly tone?: BadgeTone;
}

export function SettingsBadgePill({
  label,
  icon,
  tone = 'neutral',
}: SettingsBadgePillProps): React.ReactElement {
  const ink = useInk();
  const tinySemi = resolveRoleTypography(ink, 'tiny', 600, 'label');
  const radius = ink.style.squareShapes ? 0 : 9999;

  const palette: { bg: RGBA; fg: RGBA; border: RGBA } =
    tone === 'green'
      ? {
          bg: withAlpha(ink.green, ink.isDark ? 0.2 : 0.13),
          fg: ink.green,
          border: withAlpha(ink.green, 0.35),
        }
      : tone === 'amber'
        ? {
            bg: withAlpha(ink.amber, ink.isDark ? 0.22 : 0.14),
            fg: ink.amber,
            border: withAlpha(ink.amber, 0.4),
          }
        : tone === 'red'
          ? {
              bg: withAlpha(ink.red, ink.isDark ? 0.22 : 0.13),
              fg: ink.red,
              border: withAlpha(ink.red, 0.4),
            }
          : tone === 'accent'
            ? {
                bg: withAlpha(ink.accent, ink.isDark ? 0.22 : 0.12),
                fg: ink.accentText,
                border: withAlpha(ink.accent, 0.32),
              }
            : {
                bg: ink.wash,
                fg: ink.secondary,
                border: ink.rule,
              };

  return (
    <span
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 5,
        padding: '3px 9px',
        borderRadius: radius,
        backgroundColor: rgbaToCss(palette.bg),
        border: `var(--ink-hairline) solid ${rgbaToCss(palette.border)}`,
        fontFamily: tinySemi.fontFamily,
        fontSize: tinySemi.fontSizePx,
        fontWeight: 600,
        lineHeight: 1.2,
        color: rgbaToCss(palette.fg),
        whiteSpace: 'nowrap',
        flexShrink: 0,
      }}
    >
      {icon && <KitIcon name={icon} size={11} color={rgbaToCss(palette.fg)} />}
      <span>{label}</span>
    </span>
  );
}

// ---------------------------------------------------------------------------
// 2. SettingsPageHeader
// ---------------------------------------------------------------------------

export interface SettingsPageHeaderProps {
  readonly icon: KitIconName;
  readonly title: string;
  readonly subtitle: string;
  readonly badge?: ReactNode;
}

export function SettingsPageHeader({
  icon,
  title,
  subtitle,
  badge,
}: SettingsPageHeaderProps): React.ReactElement {
  const ink = useInk();
  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const boxRadius = ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8);

  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, minWidth: 0 }}>
      <span
        aria-hidden="true"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: 34,
          height: 34,
          borderRadius: boxRadius,
          backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.18 : 0.11)),
          border: `var(--ink-hairline) solid ${rgbaToCss(withAlpha(ink.accent, 0.22))}`,
          color: rgbaToCss(ink.accentText),
          flexShrink: 0,
        }}
      >
        <KitIcon name={icon} size={17} color={rgbaToCss(ink.accentText)} />
      </span>
      <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
          <h3
            style={{
              margin: 0,
              fontFamily: titleTypo.fontFamily,
              fontSize: Math.max(17, titleTypo.fontSizePx - 1),
              fontWeight: 700,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: 1.25,
              color: rgbaToCss(ink.primary),
            }}
          >
            {title}
          </h3>
          {badge}
        </div>
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {subtitle}
        </span>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// 3. SettingsCardSection & VisualCardDivider
// ---------------------------------------------------------------------------

export interface SettingsCardSectionProps {
  readonly icon?: KitIconName;
  readonly title: string;
  readonly subtitle?: string;
  readonly trailing?: ReactNode;
  readonly id?: string;
  readonly testId?: string;
  readonly children: ReactNode;
}

export function SettingsCardSection({
  icon,
  title,
  subtitle,
  trailing,
  id,
  testId,
  children,
}: SettingsCardSectionProps): React.ReactElement {
  const ink = useInk();
  const bodySemi = resolveRoleTypography(ink, 'body', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const radius = ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 10);
  const bg =
    ink.style.cards === 'ruled'
      ? rgbaToCss(ink.paper)
      : rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.85 : 0.72)));
  const borderWidth = ink.increaseContrast ? STROKE.outline : 1;

  return (
    <section
      id={id}
      data-testid={testId}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
        padding: SPACE.l,
        borderRadius: radius,
        backgroundColor: bg,
        border: `${borderWidth}px solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
        {icon && (
          <span
            aria-hidden="true"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: 24,
              height: 24,
              borderRadius: ink.style.squareShapes ? 0 : 6,
              backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.16 : 0.1)),
              color: rgbaToCss(ink.accentText),
              marginTop: 1,
              flexShrink: 0,
            }}
          >
            <KitIcon name={icon} size={13} color={rgbaToCss(ink.accentText)} />
          </span>
        )}
        <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
          <span
            style={{
              fontFamily: bodySemi.fontFamily,
              fontSize: bodySemi.fontSizePx,
              fontWeight: 600,
              lineHeight: bodySemi.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {title}
          </span>
          {subtitle && (
            <span
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                lineHeight: smallTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {subtitle}
            </span>
          )}
        </div>
        {trailing}
      </div>
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>{children}</div>
    </section>
  );
}

export function VisualCardDivider(): React.ReactElement {
  const ink = useInk();
  return (
    <div
      aria-hidden="true"
      style={{
        height: 'var(--ink-hairline)',
        backgroundColor: rgbaToCss(ink.rule),
        width: '100%',
      }}
    />
  );
}

// ---------------------------------------------------------------------------
// 4. VisualChoiceCardGrid<T>
// ---------------------------------------------------------------------------

export interface VisualChoiceOption<T extends string> {
  readonly value: T;
  readonly label: string;
  readonly subtitle?: string;
  readonly graphic: ReactNode;
  readonly disabled?: boolean;
}

export interface VisualChoiceCardGridProps<T extends string> {
  readonly label: string;
  readonly value: T;
  readonly options: ReadonlyArray<VisualChoiceOption<T>>;
  readonly columns?: 2 | 3 | 4;
  readonly onChange: (value: T) => void;
}

export function VisualChoiceCardGrid<T extends string>({
  label,
  value,
  options,
  columns = 3,
  onChange,
}: VisualChoiceCardGridProps<T>): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const radius = ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 8);

  return (
    <div
      role="radiogroup"
      aria-label={label}
      style={{
        display: 'grid',
        gridTemplateColumns: `repeat(${Math.min(columns, Math.max(1, options.length))}, minmax(0, 1fr))`,
        gap: SPACE.s,
        width: '100%',
      }}
    >
      {options.map((opt) => {
        const active = opt.value === value;
        return (
          <button
            key={opt.value}
            type="button"
            role="radio"
            aria-checked={active}
            disabled={opt.disabled}
            onClick={() => onChange(opt.value)}
            className="woozy-focusable"
            style={{
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'stretch',
              gap: SPACE.xs + 2,
              padding: SPACE.s,
              borderRadius: radius,
              border: active
                ? `1.75px solid ${rgbaToCss(ink.accent)}`
                : `1px solid ${rgbaToCss(ink.rule)}`,
              backgroundColor: active
                ? rgbaToCss(composite(withAlpha(ink.accent, ink.isDark ? 0.16 : 0.08), ink.paper))
                : rgbaToCss(ink.paper),
              cursor: opt.disabled ? 'not-allowed' : 'pointer',
              opacity: opt.disabled ? OPACITY.disabled : 1,
              textAlign: 'left',
              transition: 'border-color 120ms ease-out, background-color 120ms ease-out',
            }}
          >
            <div
              style={{
                height: 52,
                borderRadius: ink.style.squareShapes ? 0 : 6,
                backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.9 : 0.85))),
                border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                overflow: 'hidden',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                position: 'relative',
              }}
            >
              {opt.graphic}
              {active && (
                <span
                  aria-hidden="true"
                  style={{
                    position: 'absolute',
                    top: 5,
                    right: 5,
                    width: 15,
                    height: 15,
                    borderRadius: ink.style.squareShapes ? 0 : '9999px',
                    backgroundColor: rgbaToCss(ink.accent),
                    color: rgbaToCss(ink.onAccent),
                    display: 'inline-flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  <Check size={10} strokeWidth={2.5} />
                </span>
              )}
            </div>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 1 }}>
              <span
                style={{
                  fontFamily: noteSemi.fontFamily,
                  fontSize: noteSemi.fontSizePx,
                  fontWeight: active ? 600 : 500,
                  color: rgbaToCss(active ? ink.accentText : ink.primary),
                }}
              >
                {opt.label}
              </span>
              {opt.subtitle && (
                <span
                  style={{
                    fontFamily: tinyTypo.fontFamily,
                    fontSize: tinyTypo.fontSizePx,
                    lineHeight: 1.3,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  {opt.subtitle}
                </span>
              )}
            </div>
          </button>
        );
      })}
    </div>
  );
}

// ---------------------------------------------------------------------------
// 5. VisualPillBar<T>
// ---------------------------------------------------------------------------

export interface VisualPillOption<T extends string> {
  readonly value: T;
  readonly label: string;
  readonly hint?: string;
  readonly disabled?: boolean;
}

export interface VisualPillBarProps<T extends string> {
  readonly label: string;
  readonly value: T;
  readonly options: ReadonlyArray<VisualPillOption<T>>;
  readonly disabled?: boolean;
  readonly onChange: (value: T) => void;
}

export function VisualPillBar<T extends string>({
  label,
  value,
  options,
  disabled = false,
  onChange,
}: VisualPillBarProps<T>): React.ReactElement {
  const ink = useInk();
  const smallSemi = resolveRoleTypography(ink, 'small', 600, 'body');
  const radius = ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8);

  return (
    <div
      role="radiogroup"
      aria-label={label}
      style={{
        display: 'inline-flex',
        flexWrap: 'wrap',
        gap: 4,
        padding: 3,
        borderRadius: radius,
        backgroundColor: rgbaToCss(ink.card),
        border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        opacity: disabled ? OPACITY.disabled : 1,
      }}
    >
      {options.map((opt) => {
        const active = opt.value === value;
        return (
          <button
            key={opt.value}
            type="button"
            role="radio"
            aria-checked={active}
            disabled={disabled || opt.disabled}
            title={opt.hint}
            onClick={() => onChange(opt.value)}
            className="woozy-focusable"
            style={{
              padding: '5px 11px',
              borderRadius: ink.style.squareShapes ? 0 : Math.max(radius - 2, 5),
              border: active
                ? `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.35))}`
                : '1px solid transparent',
              backgroundColor: active ? rgbaToCss(ink.paper) : 'transparent',
              color: rgbaToCss(active ? ink.accentText : ink.secondary),
              fontFamily: smallSemi.fontFamily,
              fontSize: smallSemi.fontSizePx,
              fontWeight: active ? 600 : 500,
              cursor: disabled || opt.disabled ? 'not-allowed' : 'pointer',
              boxShadow: active
                ? `0 1px 2px ${rgbaToCss(withAlpha(ink.shadow, ink.isDark ? 0.45 : 0.12))}`
                : undefined,
              transition: 'background-color 110ms ease-out, color 110ms ease-out',
            }}
          >
            {opt.label}
          </button>
        );
      })}
    </div>
  );
}

// ---------------------------------------------------------------------------
// 6. VisualToggleRow & VisualActionRow
// ---------------------------------------------------------------------------

export interface VisualToggleRowProps {
  readonly icon?: KitIconName;
  readonly title: string;
  readonly subtitle?: string;
  readonly switchTitle?: string;
  readonly checked: boolean;
  readonly disabled?: boolean;
  readonly onChange: (checked: boolean) => void;
}

export function VisualToggleRow({
  icon,
  title,
  subtitle,
  switchTitle,
  checked,
  disabled = false,
  onChange,
}: VisualToggleRowProps): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        opacity: disabled ? OPACITY.disabled : 1,
      }}
    >
      {icon && (
        <span
          aria-hidden="true"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 28,
            height: 28,
            borderRadius: ink.style.squareShapes ? 0 : 7,
            backgroundColor: rgbaToCss(ink.paper),
            border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            color: rgbaToCss(checked ? ink.accentText : ink.secondary),
            flexShrink: 0,
          }}
        >
          <KitIcon name={icon} size={14} color={rgbaToCss(checked ? ink.accentText : ink.secondary)} />
        </span>
      )}
      <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
        <span
          style={{
            fontFamily: noteSemi.fontFamily,
            fontSize: noteSemi.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(ink.primary),
          }}
        >
          {title}
        </span>
        {subtitle && (
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              lineHeight: smallTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {subtitle}
          </span>
        )}
      </div>
      <SwitchToggle
        title={switchTitle ?? title}
        checked={checked}
        showsLabel={false}
        disabled={disabled}
        onChange={onChange}
      />
    </div>
  );
}

export interface VisualActionRowProps {
  readonly icon?: KitIconName;
  readonly title: string;
  readonly subtitle?: string;
  readonly action: ReactNode;
}

export function VisualActionRow({
  icon,
  title,
  subtitle,
  action,
}: VisualActionRowProps): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
      {icon && (
        <span
          aria-hidden="true"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 28,
            height: 28,
            borderRadius: ink.style.squareShapes ? 0 : 7,
            backgroundColor: rgbaToCss(ink.paper),
            border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            color: rgbaToCss(ink.secondary),
            flexShrink: 0,
          }}
        >
          <KitIcon name={icon} size={14} color={rgbaToCss(ink.secondary)} />
        </span>
      )}
      <div style={{ flex: 1, minWidth: 160, display: 'flex', flexDirection: 'column', gap: 1 }}>
        <span
          style={{
            fontFamily: noteSemi.fontFamily,
            fontSize: noteSemi.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(ink.primary),
          }}
        >
          {title}
        </span>
        {subtitle && (
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              lineHeight: smallTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {subtitle}
          </span>
        )}
      </div>
      <div style={{ flexShrink: 0 }}>{action}</div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// 7. VisualDisclosureCard
// ---------------------------------------------------------------------------

export interface VisualDisclosureCardProps {
  readonly icon?: KitIconName;
  readonly title: string;
  readonly summary?: string;
  readonly defaultOpen?: boolean;
  readonly testId?: string;
  readonly children: ReactNode;
}

export function VisualDisclosureCard({
  icon,
  title,
  summary,
  defaultOpen = false,
  testId,
  children,
}: VisualDisclosureCardProps): React.ReactElement {
  const ink = useInk();
  const [open, setOpen] = useState(defaultOpen);
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const radius = ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 10);

  return (
    <div
      data-testid={testId}
      style={{
        borderRadius: radius,
        backgroundColor:
          ink.style.cards === 'ruled'
            ? rgbaToCss(ink.paper)
            : rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.85 : 0.72))),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
        overflow: 'hidden',
      }}
    >
      <button
        type="button"
        aria-expanded={open}
        onClick={() => setOpen((o) => !o)}
        className="woozy-focusable"
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          width: '100%',
          padding: `${SPACE.m}px ${SPACE.l}px`,
          border: 'none',
          background: 'transparent',
          cursor: 'pointer',
          textAlign: 'left',
        }}
      >
        {icon && (
          <KitIcon name={icon} size={14} color={rgbaToCss(ink.secondary)} />
        )}
        <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
          <span
            style={{
              fontFamily: noteSemi.fontFamily,
              fontSize: noteSemi.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.primary),
            }}
          >
            {title}
          </span>
          {summary && (
            <span
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {summary}
            </span>
          )}
        </div>
        {open ? (
          <ChevronDown size={15} color={rgbaToCss(ink.secondary)} aria-hidden="true" />
        ) : (
          <ChevronRight size={15} color={rgbaToCss(ink.secondary)} aria-hidden="true" />
        )}
      </button>
      {open && (
        <div
          style={{
            padding: `0 ${SPACE.l}px ${SPACE.l}px`,
            borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            paddingTop: SPACE.m,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.m,
          }}
        >
          {children}
        </div>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// 8. 16 Mini Wireframe & Live Diagrams
// ---------------------------------------------------------------------------

export function OpensOnMiniDiagram({
  kind,
}: {
  readonly kind: Preferences['opensOn'];
}): React.ReactElement {
  const ink = useInk();
  const bar = rgbaToCss(withAlpha(ink.primary, 0.72));
  const soft = rgbaToCss(withAlpha(ink.secondary, 0.35));
  const acc = rgbaToCss(ink.accent);

  if (kind === 'home') {
    return (
      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 4, width: 66, padding: 6 }}>
        <div style={{ height: 16, borderRadius: 3, backgroundColor: acc, opacity: 0.75 }} />
        <div style={{ height: 16, borderRadius: 3, backgroundColor: soft }} />
        <div style={{ height: 12, borderRadius: 3, backgroundColor: soft, gridColumn: '1 / -1' }} />
      </div>
    );
  }
  if (kind === 'mail') {
    return (
      <div style={{ display: 'flex', gap: 4, width: 70, height: 34, padding: 5 }}>
        <div style={{ width: 22, display: 'flex', flexDirection: 'column', gap: 3 }}>
          <div style={{ height: 5, borderRadius: 2, backgroundColor: acc }} />
          <div style={{ height: 4, borderRadius: 2, backgroundColor: soft }} />
          <div style={{ height: 4, borderRadius: 2, backgroundColor: soft }} />
        </div>
        <div style={{ flex: 1, borderRadius: 3, backgroundColor: rgbaToCss(ink.paper), padding: 4, display: 'flex', flexDirection: 'column', gap: 3 }}>
          <div style={{ height: 3, width: '75%', borderRadius: 2, backgroundColor: bar }} />
          <div style={{ height: 2.5, width: '92%', borderRadius: 2, backgroundColor: soft }} />
          <div style={{ height: 2.5, width: '60%', borderRadius: 2, backgroundColor: soft }} />
        </div>
      </div>
    );
  }
  if (kind === 'calendar') {
    return (
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 3, width: 66, padding: 6 }}>
        {[0, 1, 2, 3, 4, 5, 6, 7].map((i) => (
          <div
            key={i}
            style={{
              height: 11,
              borderRadius: 2,
              backgroundColor: i === 2 || i === 5 ? acc : soft,
              opacity: i === 2 || i === 5 ? 0.8 : 0.6,
            }}
          />
        ))}
      </div>
    );
  }
  if (kind === 'tasks') {
    return (
      <div style={{ display: 'flex', alignItems: 'center', gap: 6, padding: 6 }}>
        <div style={{ width: 16, height: 14, borderRadius: 3, backgroundColor: acc, opacity: 0.8 }} />
        <div style={{ width: 8, height: 1.5, backgroundColor: soft }} />
        <div style={{ width: 16, height: 14, borderRadius: 3, backgroundColor: soft }} />
        <div style={{ width: 8, height: 1.5, backgroundColor: soft }} />
        <div style={{ width: 14, height: 14, borderRadius: 3, backgroundColor: soft }} />
      </div>
    );
  }
  return <Clock size={18} color={acc} aria-hidden="true" />;
}

export function NotifyBannerMiniDiagram({
  mode,
}: {
  readonly mode: Preferences['notifications'];
}): React.ReactElement {
  const ink = useInk();
  if (mode === 'off') {
    return <BellOff size={18} color={rgbaToCss(ink.secondary)} aria-hidden="true" />;
  }
  return (
    <div
      style={{
        width: 78,
        padding: '6px 7px',
        borderRadius: 6,
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
        display: 'flex',
        alignItems: 'center',
        gap: 5,
      }}
    >
      <span
        style={{
          width: 7,
          height: 7,
          borderRadius: '9999px',
          backgroundColor: rgbaToCss(mode === 'needsYou' ? ink.accent : ink.green),
          flexShrink: 0,
        }}
      />
      <div style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: 3 }}>
        <div style={{ height: 3, width: '78%', borderRadius: 99, backgroundColor: rgbaToCss(ink.primary), opacity: 0.75 }} />
        <div style={{ height: 2.5, width: '58%', borderRadius: 99, backgroundColor: rgbaToCss(ink.secondary), opacity: 0.45 }} />
      </div>
    </div>
  );
}

/** 24-hour visual day/night quiet hours bar supporting overnight wrap-around (e.g. 22:00 -> 07:00). */
export function QuietHoursBar({
  fromHour,
  toHour,
  clock,
}: {
  readonly fromHour: number;
  readonly toHour: number;
  readonly clock: Preferences['clock'];
}): React.ReactElement {
  const ink = useInk();
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const fmt = (h: number) =>
    clock === 'twentyFourHour'
      ? `${String(h).padStart(2, '0')}:00`
      : `${h % 12 === 0 ? 12 : h % 12}${h < 12 ? 'a' : 'p'}`;

  const isQuietHour = (h: number): boolean => {
    if (fromHour === toHour) return false;
    if (fromHour < toHour) return h >= fromHour && h < toHour;
    return h >= fromHour || h < toHour;
  };

  return (
    <div data-testid="quiet-hours-bar" style={{ display: 'flex', flexDirection: 'column', gap: 4, width: '100%' }}>
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(24, minmax(0, 1fr))',
          gap: 2,
          height: 14,
          padding: 2,
          borderRadius: ink.style.squareShapes ? 0 : 6,
          backgroundColor: rgbaToCss(ink.paper),
          border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        }}
      >
        {Array.from({ length: 24 }, (_, h) => {
          const quiet = isQuietHour(h);
          return (
            <div
              key={h}
              title={`${fmt(h)} — ${quiet ? 'Quiet' : 'Alerts on'}`}
              style={{
                borderRadius: ink.style.squareShapes ? 0 : 2,
                backgroundColor: quiet
                  ? rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.72 : 0.65))
                  : rgbaToCss(withAlpha(ink.secondary, 0.14)),
              }}
            />
          );
        })}
      </div>
      <div
        style={{
          display: 'flex',
          justifyContent: 'space-between',
          fontFamily: tinyTypo.fontFamily,
          fontSize: tinyTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
        }}
      >
        <span>{fmt(0)}</span>
        <span>{fmt(6)}</span>
        <span>{fmt(12)}</span>
        <span>{fmt(18)}</span>
        <span>{fmt(23)}</span>
      </div>
    </div>
  );
}

export function TaskbarBadgeMiniDiagram({
  mode,
}: {
  readonly mode: Preferences['dockBadge'];
}): React.ReactElement {
  const ink = useInk();
  return (
    <div style={{ position: 'relative', display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}>
      <div
        style={{
          width: 30,
          height: 26,
          borderRadius: 6,
          backgroundColor: rgbaToCss(ink.paper),
          border: `1px solid ${rgbaToCss(ink.rule)}`,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
        }}
      >
        <Mail size={14} color={rgbaToCss(ink.primary)} aria-hidden="true" />
      </div>
      {mode !== 'off' && (
        <span
          style={{
            position: 'absolute',
            top: -5,
            right: -7,
            minWidth: 16,
            height: 16,
            padding: '0 4px',
            borderRadius: 9999,
            backgroundColor: rgbaToCss(mode === 'needsYou' ? ink.accent : ink.red),
            color: rgbaToCss(ink.onAccent),
            fontSize: 10,
            fontWeight: 700,
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          {mode === 'needsYou' ? '3' : '14'}
        </span>
      )}
    </div>
  );
}

export function TodoBarMiniIllustration({
  shortcut = 'Alt+Space',
}: {
  readonly shortcut?: string;
}): React.ReactElement {
  const ink = useInk();
  return (
    <div
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 6,
        padding: '5px 10px',
        borderRadius: ink.style.squareShapes ? 0 : 9999,
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
        boxShadow: `0 2px 6px ${rgbaToCss(withAlpha(ink.shadow, ink.isDark ? 0.35 : 0.1))}`,
      }}
    >
      <span
        style={{
          width: 7,
          height: 7,
          borderRadius: '9999px',
          backgroundColor: rgbaToCss(ink.accent),
        }}
      />
      <span style={{ fontSize: 11, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
        3 tasks today
      </span>
      <KeyCap text={shortcut} variant="badge" />
    </div>
  );
}

export function ClockFormatMiniPreview({
  clock,
}: {
  readonly clock: Preferences['clock'];
}): React.ReactElement {
  const ink = useInk();
  return (
    <span
      className="woozy-tabular-nums"
      style={{
        fontFamily: 'var(--font-mono)',
        fontSize: 15,
        fontWeight: 700,
        color: rgbaToCss(ink.primary),
      }}
    >
      {clock === 'twentyFourHour' ? '14:30' : '2:30 PM'}
    </span>
  );
}

export function SecondLineWireframe({
  enabled,
}: {
  readonly enabled: boolean;
}): React.ReactElement {
  const ink = useInk();
  return (
    <div style={{ width: 86, display: 'flex', flexDirection: 'column', gap: 4, padding: 6 }}>
      <div style={{ height: 4, width: '62%', borderRadius: 99, backgroundColor: rgbaToCss(ink.primary), opacity: 0.8 }} />
      {enabled ? (
        <div style={{ height: 3, width: '92%', borderRadius: 99, backgroundColor: rgbaToCss(ink.accent), opacity: 0.7 }} />
      ) : (
        <div style={{ height: 3, width: '48%', borderRadius: 99, backgroundColor: rgbaToCss(ink.secondary), opacity: 0.25 }} />
      )}
    </div>
  );
}

export function TodayBesideMailWireframe({
  enabled,
}: {
  readonly enabled: boolean;
}): React.ReactElement {
  const ink = useInk();
  return (
    <div style={{ display: 'flex', gap: 3, width: 84, height: 34, padding: 5 }}>
      <div style={{ width: 18, borderRadius: 2, backgroundColor: rgbaToCss(withAlpha(ink.secondary, 0.28)) }} />
      <div style={{ flex: 1, borderRadius: 2, backgroundColor: rgbaToCss(ink.paper), border: `1px solid ${rgbaToCss(ink.rule)}` }} />
      {enabled && (
        <div
          style={{
            width: 20,
            borderRadius: 2,
            backgroundColor: rgbaToCss(withAlpha(ink.accent, 0.24)),
            border: `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.5))}`,
          }}
        />
      )}
    </div>
  );
}

export function ReceiptsFoldDiagram({
  mode,
}: {
  readonly mode: Preferences['receiptsStartOpen'];
}): React.ReactElement {
  const ink = useInk();
  const rowBg = rgbaToCss(withAlpha(ink.secondary, 0.26));
  const pillBg = rgbaToCss(withAlpha(ink.accent, 0.22));
  return (
    <div style={{ width: 78, display: 'flex', flexDirection: 'column', gap: 3, padding: 6 }}>
      <div style={{ height: 4, borderRadius: 2, backgroundColor: rgbaToCss(withAlpha(ink.primary, 0.7)) }} />
      <div style={{ height: 7, borderRadius: 3, backgroundColor: pillBg }} />
      {mode === 'open' && (
        <>
          <div style={{ height: 3, borderRadius: 2, backgroundColor: rowBg }} />
          <div style={{ height: 3, borderRadius: 2, backgroundColor: rowBg }} />
        </>
      )}
    </div>
  );
}

export function ReplyDefaultDiagram({
  mode,
}: {
  readonly mode: Preferences['replyDefault'];
}): React.ReactElement {
  const ink = useInk();
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 7 }}>
      <KeyCap text="R" />
      {mode === 'replyAll' ? (
        <ReplyAll size={17} color={rgbaToCss(ink.accentText)} aria-hidden="true" />
      ) : (
        <Reply size={17} color={rgbaToCss(ink.accentText)} aria-hidden="true" />
      )}
    </div>
  );
}

export function AfterArchiveFlowDiagram({
  mode,
}: {
  readonly mode: Preferences['afterArchive'];
}): React.ReactElement {
  const ink = useInk();
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
      <Archive size={14} color={rgbaToCss(ink.secondary)} aria-hidden="true" />
      <span style={{ color: rgbaToCss(ink.secondary), fontSize: 11 }}>→</span>
      {mode === 'nextEmail' ? (
        <Mail size={14} color={rgbaToCss(ink.accentText)} aria-hidden="true" />
      ) : mode === 'backToList' ? (
        <Inbox size={14} color={rgbaToCss(ink.accentText)} aria-hidden="true" />
      ) : (
        <Columns2 size={14} color={rgbaToCss(ink.accentText)} aria-hidden="true" />
      )}
    </div>
  );
}

export function SnoozeSlotCard({
  icon,
  title,
  subtitle,
  children,
}: {
  readonly icon: KitIconName;
  readonly title: string;
  readonly subtitle: string;
  readonly children: ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  return (
    <div
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.xs + 2,
        padding: SPACE.m,
        borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
        <KitIcon name={icon} size={13} color={rgbaToCss(ink.accentText)} />
        <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
          {title}
        </span>
      </div>
      <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
        {subtitle}
      </span>
      <div style={{ paddingTop: 2 }}>{children}</div>
    </div>
  );
}

export function CalendarViewDiagram({
  view,
}: {
  readonly view: Preferences['calendarOpensOn'];
}): React.ReactElement {
  const ink = useInk();
  const acc = rgbaToCss(ink.accent);
  const soft = rgbaToCss(withAlpha(ink.secondary, 0.28));
  if (view === 'day') {
    return (
      <div style={{ width: 52, display: 'flex', flexDirection: 'column', gap: 3 }}>
        <div style={{ height: 8, borderRadius: 2, backgroundColor: acc, opacity: 0.85 }} />
        <div style={{ height: 12, borderRadius: 2, backgroundColor: soft }} />
      </div>
    );
  }
  if (view === 'week') {
    return (
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(5, 1fr)', gap: 2, width: 68, height: 28 }}>
        {[0, 1, 2, 3, 4].map((i) => (
          <div key={i} style={{ borderRadius: 2, backgroundColor: i === 2 ? acc : soft, opacity: i === 2 ? 0.8 : 0.65 }} />
        ))}
      </div>
    );
  }
  if (view === 'month') {
    return (
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 2, width: 64 }}>
        {Array.from({ length: 12 }, (_, i) => (
          <div key={i} style={{ height: 7, borderRadius: 1.5, backgroundColor: i === 5 ? acc : soft }} />
        ))}
      </div>
    );
  }
  return <Clock size={16} color={acc} aria-hidden="true" />;
}

/** Live mini-calendar reflecting calendarOpensOn, weekStart, showsWeekends, and dayStartsHour immediately. */
export function LiveMiniCalendarPreview({
  opensOn,
  weekStart,
  showsWeekends,
  dayStartsHour,
  clock,
}: {
  readonly opensOn: Preferences['calendarOpensOn'];
  readonly weekStart: Preferences['weekStart'];
  readonly showsWeekends: boolean;
  readonly dayStartsHour: number;
  readonly clock: Preferences['clock'];
}): React.ReactElement {
  const ink = useInk();
  const tinySemi = resolveRoleTypography(ink, 'tiny', 600, 'label');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const dayHeaders = useMemo(() => {
    const all =
      weekStart === 'sunday'
        ? ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
        : weekStart === 'saturday'
          ? ['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri']
          : ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    if (!showsWeekends && opensOn !== 'month') {
      return all.filter((d) => d !== 'Sat' && d !== 'Sun');
    }
    return all;
  }, [weekStart, showsWeekends, opensOn]);

  const startLabel =
    clock === 'twentyFourHour'
      ? `${String(dayStartsHour).padStart(2, '0')}:00`
      : `${dayStartsHour % 12 === 0 ? 12 : dayStartsHour % 12}:00 ${dayStartsHour < 12 ? 'AM' : 'PM'}`;

  return (
    <div
      data-testid="live-mini-calendar-preview"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        padding: SPACE.m,
        borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 10),
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.s }}>
        <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
          Live preview · {opensOn === 'lastUsed' ? 'Week' : opensOn.charAt(0).toUpperCase() + opensOn.slice(1)} view
        </span>
        <span style={{ fontFamily: tinySemi.fontFamily, fontSize: tinySemi.fontSizePx, color: rgbaToCss(ink.secondary) }}>
          Starts {startLabel} · {showsWeekends ? '7-day' : 'Mon–Fri'}
        </span>
      </div>
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: `repeat(${dayHeaders.length}, minmax(0, 1fr))`,
          gap: 4,
        }}
      >
        {dayHeaders.map((day, idx) => (
          <div key={day} style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
            <span
              style={{
                fontFamily: tinySemi.fontFamily,
                fontSize: 10,
                fontWeight: 600,
                textAlign: 'center',
                color: rgbaToCss(idx === 1 ? ink.accentText : ink.secondary),
              }}
            >
              {day}
            </span>
            <div
              style={{
                height: 28,
                borderRadius: ink.style.squareShapes ? 0 : 4,
                backgroundColor:
                  idx === 1
                    ? rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.24 : 0.14))
                    : rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.85)),
                border:
                  idx === 1
                    ? `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.45))}`
                    : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                padding: 3,
                display: 'flex',
                flexDirection: 'column',
                justifyContent: 'center',
              }}
            >
              {(idx === 1 || idx === 3) && (
                <div
                  style={{
                    height: 6,
                    borderRadius: 2,
                    backgroundColor: rgbaToCss(idx === 1 ? ink.accent : ink.dots[2] ?? ink.green),
                    opacity: 0.85,
                  }}
                />
              )}
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

/** Live Intl.DateTimeFormat comparison card between Local Time Zone and Second Time Zone. */
export function DualClockBadgePreview({
  secondTimeZone,
  clock,
}: {
  readonly secondTimeZone: string;
  readonly clock: Preferences['clock'];
}): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  const { localZone, localTime, secondTime } = useMemo(() => {
    const now = new Date();
    const hour12 = clock === 'twelveHour';
    const localTz = Intl.DateTimeFormat().resolvedOptions().timeZone || 'Local';
    const fmt = (tz?: string) => {
      try {
        return new Intl.DateTimeFormat(undefined, {
          hour: 'numeric',
          minute: '2-digit',
          hour12,
          ...(tz ? { timeZone: tz } : {}),
        }).format(now);
      } catch {
        return '--:--';
      }
    };
    return {
      localZone: localTz.split('/').pop()?.replace(/_/g, ' ') || localTz,
      localTime: fmt(),
      secondTime: secondTimeZone !== 'off' ? fmt(secondTimeZone) : null,
    };
  }, [secondTimeZone, clock]);

  const secondCity =
    secondTimeZone !== 'off'
      ? secondTimeZone.split('/').pop()?.replace(/_/g, ' ') || secondTimeZone
      : null;

  return (
    <div
      data-testid="dual-clock-preview"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        flexWrap: 'wrap',
        padding: `${SPACE.s}px ${SPACE.m}px`,
        borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <div style={{ display: 'flex', flexDirection: 'column' }}>
        <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
          Local · {localZone}
        </span>
        <span className="woozy-tabular-nums" style={{ fontFamily: noteSemi.fontFamily, fontSize: 15, fontWeight: 700, color: rgbaToCss(ink.primary) }}>
          {localTime}
        </span>
      </div>
      {secondTime && secondCity && (
        <>
          <div style={{ width: 1, height: 26, backgroundColor: rgbaToCss(ink.rule) }} aria-hidden="true" />
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.accentText) }}>
              Second · {secondCity}
            </span>
            <span className="woozy-tabular-nums" style={{ fontFamily: noteSemi.fontFamily, fontSize: 15, fontWeight: 700, color: rgbaToCss(ink.accentText) }}>
              {secondTime}
            </span>
          </div>
        </>
      )}
    </div>
  );
}

export function TasksViewModeDiagram({
  mode,
}: {
  readonly mode: Preferences['tasksOpenOn'];
}): React.ReactElement {
  const ink = useInk();
  const acc = rgbaToCss(ink.accent);
  const soft = rgbaToCss(withAlpha(ink.secondary, 0.32));

  if (mode === 'tree') {
    return (
      <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
        <div style={{ width: 14, height: 12, borderRadius: 3, backgroundColor: acc, opacity: 0.85 }} />
        <div style={{ width: 8, height: 1.5, backgroundColor: soft }} />
        <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
          <div style={{ width: 14, height: 8, borderRadius: 2, backgroundColor: soft }} />
          <div style={{ width: 14, height: 8, borderRadius: 2, backgroundColor: soft }} />
        </div>
      </div>
    );
  }
  if (mode === 'board') {
    return (
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 14px)', gap: 4 }}>
        <div style={{ height: 24, borderRadius: 3, backgroundColor: acc, opacity: 0.7 }} />
        <div style={{ height: 24, borderRadius: 3, backgroundColor: soft }} />
        <div style={{ height: 24, borderRadius: 3, backgroundColor: soft }} />
      </div>
    );
  }
  if (mode === 'table') {
    return (
      <div style={{ width: 64, display: 'flex', flexDirection: 'column', gap: 3 }}>
        <div style={{ height: 4, borderRadius: 2, backgroundColor: acc, opacity: 0.8 }} />
        <div style={{ height: 3, borderRadius: 2, backgroundColor: soft }} />
        <div style={{ height: 3, borderRadius: 2, backgroundColor: soft }} />
      </div>
    );
  }
  return <Clock size={16} color={acc} aria-hidden="true" />;
}

export function TreeFlowDiagram({
  direction,
}: {
  readonly direction: Preferences['treeDirection'];
}): React.ReactElement {
  const ink = useInk();
  const acc = rgbaToCss(ink.accent);
  const soft = rgbaToCss(withAlpha(ink.secondary, 0.35));

  if (direction === 'horizontal') {
    return (
      <div style={{ display: 'flex', alignItems: 'center', gap: 4 }}>
        <div style={{ width: 13, height: 11, borderRadius: 2, backgroundColor: acc }} />
        <span style={{ fontSize: 10, color: soft }}>→</span>
        <div style={{ width: 13, height: 11, borderRadius: 2, backgroundColor: soft }} />
        <span style={{ fontSize: 10, color: soft }}>→</span>
        <div style={{ width: 13, height: 11, borderRadius: 2, backgroundColor: soft }} />
      </div>
    );
  }
  if (direction === 'vertical') {
    return (
      <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 2 }}>
        <div style={{ width: 22, height: 7, borderRadius: 2, backgroundColor: acc }} />
        <div style={{ width: 1.5, height: 5, backgroundColor: soft }} />
        <div style={{ width: 22, height: 7, borderRadius: 2, backgroundColor: soft }} />
      </div>
    );
  }
  return <Clock size={16} color={acc} aria-hidden="true" />;
}

// ---------------------------------------------------------------------------
// 9. SetupReadinessCard (General Tab + Replay FTUE)
// ---------------------------------------------------------------------------

export interface SetupReadinessItem {
  readonly id: string;
  readonly label: string;
  readonly detail: string;
  readonly ready: boolean;
  readonly onFix: () => void;
}

export function SetupReadinessCard({
  items,
  onReplayTour,
}: {
  readonly items: readonly SetupReadinessItem[];
  readonly onReplayTour: () => void;
}): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const readyCount = items.filter((i) => i.ready).length;
  const allReady = readyCount === items.length;

  return (
    <SettingsCardSection
      icon="sparkles"
      title="Setup readiness"
      subtitle={
        allReady
          ? 'Your mail, AI engine, and writing voice are ready.'
          : 'Finish any remaining items below or replay the guided Setup Wizard.'
      }
      trailing={
        <SettingsBadgePill
          label={allReady ? 'All ready' : `${readyCount} of ${items.length} ready`}
          icon={allReady ? 'checkCircle' : 'alert'}
          tone={allReady ? 'green' : 'amber'}
        />
      }
      testId="setup-readiness-card"
    >
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(170px, 1fr))', gap: SPACE.s }}>
        {items.map((item) => (
          <button
            key={item.id}
            type="button"
            onClick={item.onFix}
            className="woozy-focusable"
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              gap: SPACE.s,
              padding: SPACE.s + 2,
              borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(item.ready ? ink.rule : withAlpha(ink.amber, 0.5))}`,
              cursor: 'pointer',
              textAlign: 'left',
            }}
          >
            <KitIcon
              name={item.ready ? 'checkCircle' : 'alert'}
              size={14}
              color={rgbaToCss(item.ready ? ink.green : ink.amber)}
            />
            <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
              <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                {item.label}
              </span>
              <span style={{ fontFamily: smallTypo.fontFamily, fontSize: 11.5, color: rgbaToCss(ink.secondary) }}>
                {item.detail}
              </span>
            </div>
          </button>
        ))}
      </div>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.m }}>
        <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
          Want a guided walkthrough of accounts, AI presets, voice, and themes?
        </span>
        <TextButton
          title="Replay Setup Wizard"
          tone="accent"
          onClick={onReplayTour}
        />
      </div>
    </SettingsCardSection>
  );
}
