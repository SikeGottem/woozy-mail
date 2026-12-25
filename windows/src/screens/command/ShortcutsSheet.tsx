// ShortcutsSheet (`?` / `Ctrl+/`) keyboard reference modal with instant search, category filter pills, tactile Windows Ctrl/Alt/Shift keycap badges, and Home/Mail/Calendar/Tasks/To-Do Bar parity.
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import {
  BadgePill,
  CardDivider,
  CardSection,
  KeyCap,
  MailIcon,
  PillBar,
  TextButton,
  type IconInput,
  type PillOption,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, choiceMark, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import {
  formatShortcut,
  isImeComposing,
  isPrimaryMod,
  isTypingTarget,
  type ShortcutPlatform,
} from '../../utils/shortcuts';

export interface ShortcutsSheetProps {
  /** Overrides AppContext `shortcutsOpen` if provided. */
  readonly open?: boolean;
  /** Optional custom close callback (defaults to `app.setShortcutsOpen(false)`). */
  readonly onClose?: () => void;
  /** Shortcut display platform (defaults to Windows `Ctrl`/`Alt`/`Shift` keys). */
  readonly platform?: ShortcutPlatform;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export interface ShortcutReferenceRow {
  readonly id: string;
  /** One or more alternative chords (e.g. `['J', 'K']` or `['Mod+K']`). */
  readonly chords: readonly string[];
  readonly description: string;
}

export type ShortcutSectionId = 'global' | 'home' | 'mail' | 'calendar' | 'tasks' | 'todobar';

export interface ShortcutReferenceSection {
  readonly id: ShortcutSectionId;
  readonly title: 'Global' | 'Home' | 'Mail' | 'Calendar' | 'Tasks' | 'To-Do Bar';
  readonly subtitle: string;
  readonly icon: IconInput;
  readonly rows: readonly ShortcutReferenceRow[];
}

/**
 * Authoritative Windows keyboard shortcut reference grouped by Global, Home, Mail, Calendar, Tasks,
 * and To-Do Bar (macOS v0.14.3 KeyHelp.swift & SettingsShortcuts.swift parity). Never lists fake shortcuts or mail deletion.
 */
export const SHORTCUT_REFERENCE_SECTIONS: readonly ShortcutReferenceSection[] = [
  {
    id: 'global',
    title: 'Global',
    subtitle: 'Shortcuts that work from anywhere in Woozy Mail.',
    icon: 'command',
    rows: [
      { id: 'g-cmd', chords: ['Mod+K'], description: 'Command bar' },
      { id: 'g-find', chords: ['Mod+F'], description: 'Find in current view' },
      { id: 'g-refresh', chords: ['Mod+R'], description: 'Refresh active view' },
      { id: 'g-undo', chords: ['Mod+Z'], description: 'Undo while a toast offers it' },
      { id: 'g-settings', chords: ['Mod+,'], description: 'Open Settings' },
      { id: 'g-home', chords: ['Mod+0'], description: 'Switch to Home' },
      { id: 'g-mail', chords: ['Mod+1'], description: 'Switch to Mail' },
      { id: 'g-calendar', chords: ['Mod+2'], description: 'Switch to Calendar' },
      { id: 'g-tasks', chords: ['Mod+3'], description: 'Switch to Tasks' },
      { id: 'g-new', chords: ['Mod+N'], description: 'New email (or event in Calendar)' },
      { id: 'g-new-alt', chords: ['Mod+Shift+N'], description: 'New event (or email in Calendar)' },
      { id: 'g-keys', chords: ['?', 'Mod+/'], description: 'Show or hide these shortcuts' },
      { id: 'g-esc', chords: ['Esc'], description: 'Close modal, pane, or clear focus' },
    ],
  },
  {
    id: 'home',
    title: 'Home',
    subtitle: 'Move through emails that need you on the Home overview.',
    icon: 'house',
    rows: [
      { id: 'h-nav', chords: ['J', 'K', 'Down', 'Up'], description: 'Next and previous email needing you' },
      { id: 'h-open', chords: ['Enter'], description: 'Open selected email in Mail' },
      { id: 'h-tab', chords: ['Tab'], description: 'Move through Home cards' },
      { id: 'h-esc', chords: ['Esc'], description: 'Clear selection, then go to Mail' },
    ],
  },
  {
    id: 'mail',
    title: 'Mail',
    subtitle: 'Triage, reply, snooze, and create tasks without touching the mouse.',
    icon: 'envelope',
    rows: [
      { id: 'm-nav', chords: ['J', 'K', 'Down', 'Up'], description: 'Next and previous email' },
      { id: 'm-open', chords: ['Enter'], description: 'Open it' },
      { id: 'm-search', chords: ['/', 'Mod+F'], description: 'Search the list' },
      { id: 'm-next', chords: ['N'], description: 'Open the next one that needs you' },
      { id: 'm-answers', chords: ['1', '2', '3', '4'], description: 'Start that answer as a draft' },
      { id: 'm-reply', chords: ['R'], description: 'Write your own reply' },
      { id: 'm-forward', chords: ['F'], description: 'Forward' },
      { id: 'm-archive', chords: ['E'], description: 'Archive' },
      { id: 'm-labels', chords: ['L'], description: 'Labels' },
      { id: 'm-star', chords: ['S'], description: 'Star or unstar' },
      { id: 'm-unread', chords: ['U'], description: 'Mark as read or unread' },
      { id: 'm-snooze', chords: ['B'], description: 'Snooze' },
      { id: 'm-handled', chords: ['H'], description: 'Mark as handled, or not handled' },
      { id: 'm-followup', chords: ['W'], description: 'Remind me if no reply' },
      { id: 'm-task', chords: ['T'], description: 'Add a task from it' },
      { id: 'm-send', chords: ['Mod+Enter'], description: 'Send reply or new email' },
      { id: 'm-send-later', chords: ['Mod+Shift+Enter'], description: 'Send later' },
      { id: 'm-print', chords: ['Mod+P'], description: 'Print it. Save as PDF is in the ⋯ menu' },
      { id: 'm-esc', chords: ['Esc'], description: 'Back to the list' },
    ],
  },
  {
    id: 'calendar',
    title: 'Calendar',
    subtitle: 'Jump across days, weeks, months, and manage events.',
    icon: 'calendar',
    rows: [
      { id: 'c-period', chords: ['J', 'K', 'Mod+]', 'Mod+['], description: 'Next and previous period' },
      { id: 'c-day', chords: ['Left', 'Right'], description: 'Previous and next day' },
      { id: 'c-event', chords: ['Up', 'Down'], description: 'Previous and next event (or week in Month)' },
      { id: 'c-today', chords: ['T'], description: 'Jump to Today' },
      { id: 'c-span', chords: ['D', 'W', 'M'], description: 'Day, Week, or Month view' },
      { id: 'c-new', chords: ['N'], description: 'New event' },
      { id: 'c-edit', chords: ['Enter'], description: 'Edit selected event' },
      { id: 'c-save', chords: ['Mod+Enter'], description: 'Save open event form' },
      { id: 'c-dup', chords: ['Mod+D'], description: 'Duplicate selected event' },
      { id: 'c-del', chords: ['Del'], description: 'Delete selected editable event' },
    ],
  },
  {
    id: 'tasks',
    title: 'Tasks',
    subtitle: 'Add steps, navigate projects, and manage plans.',
    icon: 'checklist',
    rows: [
      { id: 't-add', chords: ['Enter'], description: 'Add typed step in inline line' },
      { id: 't-esc', chords: ['Esc'], description: 'Close step card or AI sort preview' },
      { id: 't-jump', chords: ['Mod+K'], description: 'Jump to project or switch tree direction' },
      { id: 't-find', chords: ['Mod+F'], description: 'Find a project' },
      { id: 't-refresh', chords: ['Mod+R'], description: 'Refresh tasks and projects' },
    ],
  },
  {
    id: 'todobar',
    title: 'To-Do Bar',
    subtitle: 'Global quick-capture bar and daily sticky notes.',
    icon: 'menubar.rectangle',
    rows: [
      { id: 'tb-toggle', chords: ['Alt+Space'], description: 'Toggle floating To-Do Bar globally' },
      { id: 'tb-enter', chords: ['Enter'], description: 'Add task or run focused row action' },
      { id: 'tb-today', chords: ['Mod+Enter'], description: 'Add to Today or promote sticky line' },
      { id: 'tb-sticky', chords: ['Shift+Enter'], description: 'Append line to daily sticky note' },
      { id: 'tb-nav', chords: ['Up', 'Down'], description: 'Move task cursor when capture is empty' },
      { id: 'tb-nest', chords: ['Tab', 'Shift+Tab'], description: 'Indent or outdent subtask' },
      { id: 'tb-days', chords: ['Mod+[', 'Mod+]'], description: 'Browse earlier or later sticky notes' },
      { id: 'tb-collapse', chords: ['Esc', 'Mod+W'], description: 'Collapse panel back to pill' },
    ],
  },
];

type CategoryFilter = 'all' | ShortcutSectionId;

function keyAliasesForSearch(formattedCap: string): string {
  const parts = [formattedCap];
  const lower = formattedCap.toLowerCase();
  if (lower.includes('ctrl')) parts.push('control mod');
  if (lower.includes('alt')) parts.push('option opt');
  if (lower.includes('shift')) parts.push('shift');
  if (lower.includes('enter')) parts.push('return');
  if (lower.includes('esc')) parts.push('escape');
  if (lower.includes('del')) parts.push('delete backspace');
  if (formattedCap.includes('↑')) parts.push('up arrow');
  if (formattedCap.includes('↓')) parts.push('down arrow');
  if (formattedCap.includes('←')) parts.push('left arrow');
  if (formattedCap.includes('→')) parts.push('right arrow');
  if (lower.includes('space')) parts.push('spacebar');
  if (formattedCap === '/') parts.push('slash search');
  if (formattedCap === '?') parts.push('question help');
  return parts.join(' ');
}

function ShortcutSectionBlock({
  section,
  platform,
}: {
  readonly section: ShortcutReferenceSection;
  readonly platform: ShortcutPlatform;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div data-testid={`shortcuts-section-${section.id}`}>
      <CardSection
        icon={section.icon}
        title={section.title}
        subtitle={section.subtitle}
        trailing={<BadgePill text={String(section.rows.length)} tone="neutral" />}
      >
        <div role="list" style={{ display: 'flex', flexDirection: 'column', gap: 0 }}>
          {section.rows.map((row, index) => {
            const formattedChords = row.chords.map((c) => formatShortcut(c, platform));
            return (
              <React.Fragment key={row.id}>
                {index > 0 && <CardDivider />}
                <div
                  role="listitem"
                  aria-label={`${formattedChords.join(', ')}: ${row.description}`}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: SPACE.m,
                    minHeight: 30,
                    paddingTop: index === 0 ? 0 : SPACE.s,
                    paddingBottom: index === section.rows.length - 1 ? 0 : SPACE.s,
                  }}
                >
                  <span
                    style={{
                      flex: 1,
                      minWidth: 0,
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      fontWeight: noteTypo.fontWeight,
                      lineHeight: noteTypo.lineHeightCss,
                      color: rgbaToCss(ink.primary),
                    }}
                  >
                    {row.description}
                  </span>
                  <div
                    style={{
                      display: 'inline-flex',
                      flexWrap: 'wrap',
                      alignItems: 'center',
                      justifyContent: 'flex-end',
                      gap: SPACE.xs,
                      flexShrink: 0,
                    }}
                  >
                    {formattedChords.map((cap, idx) => (
                      <KeyCap key={`${row.id}-${idx}`} text={cap} variant="badge" />
                    ))}
                  </div>
                </div>
              </React.Fragment>
            );
          })}
        </div>
      </CardSection>
    </div>
  );
}

/**
 * Clean `?` / `Ctrl+/` keyboard shortcut reference modal (`Radius.modal`, `.modal` elevation)
 * with instant search, category filter pills, and tactile Windows `Ctrl`/`Alt`/`Shift` keycap badges.
 */
export function ShortcutsSheet({
  open: controlledOpen,
  onClose,
  platform = 'windows',
  className,
  style,
}: ShortcutsSheetProps): React.ReactElement | null {
  const ink = useInk();
  const app = useApp();

  const isOpen = controlledOpen !== undefined ? controlledOpen : app.shortcutsOpen;
  const [query, setQuery] = useState('');
  const [category, setCategory] = useState<CategoryFilter>('all');
  const [filterFocused, setFilterFocused] = useState(false);

  const dialogRef = useRef<HTMLDivElement | null>(null);
  const filterRef = useRef<HTMLInputElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  const closeSheet = useCallback(() => {
    if (onClose) {
      onClose();
    } else {
      app.setShortcutsOpen(false);
    }
    const prev = previousFocusRef.current;
    previousFocusRef.current = null;
    if (prev && prev.isConnected && typeof prev.focus === 'function') {
      requestAnimationFrame(() => {
        if (prev.isConnected) prev.focus();
      });
    }
  }, [onClose, app]);

  useEffect(() => {
    if (!isOpen) return;
    if (typeof document !== 'undefined' && document.activeElement instanceof HTMLElement) {
      previousFocusRef.current = document.activeElement;
    }
    setQuery('');
    setCategory('all');
    const raf = requestAnimationFrame(() => {
      dialogRef.current?.focus();
    });
    return () => cancelAnimationFrame(raf);
  }, [isOpen]);

  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (isImeComposing(event)) return;
      const mod = isPrimaryMod(event, platform);
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        if (query.trim().length > 0) {
          setQuery('');
          return;
        }
        closeSheet();
      } else if (mod && event.key === '/') {
        event.preventDefault();
        event.stopPropagation();
        closeSheet();
      } else if (mod && event.key.toLowerCase() === 'f') {
        event.preventDefault();
        event.stopPropagation();
        filterRef.current?.focus();
      } else if (event.key === '?' && !isTypingTarget(event.target)) {
        event.preventDefault();
        event.stopPropagation();
        closeSheet();
      }
    };
    window.addEventListener('keydown', onKeyDown, true);
    return () => window.removeEventListener('keydown', onKeyDown, true);
  }, [isOpen, closeSheet, platform, query]);

  const categoryOptions = useMemo<readonly PillOption<CategoryFilter>[]>(
    () => [
      { value: 'all', title: 'All', icon: 'square.grid.2x2', help: 'Show shortcuts for every area' },
      ...SHORTCUT_REFERENCE_SECTIONS.map((s) => ({
        value: s.id as CategoryFilter,
        title: s.title,
        icon: s.icon,
        help: `Show ${s.title} shortcuts`,
      })),
    ],
    []
  );

  const totalCount = useMemo(
    () => SHORTCUT_REFERENCE_SECTIONS.reduce((sum, s) => sum + s.rows.length, 0),
    []
  );

  const filteredSections = useMemo(() => {
    const tokens = query
      .trim()
      .toLowerCase()
      .split(/\s+/)
      .filter(Boolean);

    return SHORTCUT_REFERENCE_SECTIONS.filter((sec) => category === 'all' || sec.id === category)
      .map((sec) => {
        if (tokens.length === 0) return sec;
        const rows = sec.rows.filter((row) => {
          const formatted = row.chords.map((c) => formatShortcut(c, platform));
          const aliases = formatted.map(keyAliasesForSearch).join(' ');
          const haystack = `${row.description} ${sec.title} ${formatted.join(' ')} ${aliases}`.toLowerCase();
          return tokens.every((tok) => haystack.includes(tok));
        });
        return { ...sec, rows };
      })
      .filter((sec) => sec.rows.length > 0);
  }, [query, category, platform]);

  const shownCount = useMemo(
    () => filteredSections.reduce((sum, s) => sum + s.rows.length, 0),
    [filteredSections]
  );

  if (!isOpen) return null;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const modalRadius = ink.style.squareShapes ? 0 : ink.radius.modal;
  const inputRadius = ink.style.squareShapes ? 0 : ink.radius.compact;
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeWidth = boxEdgeWidth(ink, STROKE.edge(ink));
  const hasFilter = query.trim().length > 0 || category !== 'all';

  // Balance visible sections evenly across two columns when showing multiple sections
  const leftSections: ShortcutReferenceSection[] = [];
  const rightSections: ShortcutReferenceSection[] = [];
  if (filteredSections.length <= 1) {
    leftSections.push(...filteredSections);
  } else {
    for (const sec of filteredSections) {
      if (sec.id === 'global' || sec.id === 'home' || sec.id === 'tasks' || sec.id === 'todobar') {
        leftSections.push(sec);
      } else {
        rightSections.push(sec);
      }
    }
    if (leftSections.length === 0 || rightSections.length === 0) {
      const combined = [...leftSections, ...rightSections];
      leftSections.length = 0;
      rightSections.length = 0;
      combined.forEach((sec, idx) => {
        if (idx % 2 === 0) leftSections.push(sec);
        else rightSections.push(sec);
      });
    }
  }

  return (
    <div
      role="presentation"
      data-testid="shortcuts-sheet-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) closeSheet();
      }}
      className={className}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 160,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: SPACE.xl,
        backgroundColor: rgbaToCss(ink.veil),
        ...style,
      }}
    >
      <div
        ref={dialogRef}
        tabIndex={-1}
        role="dialog"
        aria-modal="true"
        aria-label="Keyboard shortcuts"
        data-testid="shortcuts-sheet-modal"
        className="woozy-animate-modal"
        style={{
          outline: 'none',
          width: '100%',
          maxWidth: 860,
          maxHeight: '86vh',
          display: 'flex',
          flexDirection: 'column',
          borderRadius: modalRadius,
          backgroundColor: rgbaToCss(ink.raised),
          border: `${edgeWidth}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: shadowsToCss(ink.modalShadows),
          color: rgbaToCss(ink.primary),
          overflow: 'hidden',
        }}
      >
        {/* Header + Filter Controls */}
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.m,
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.xl,
            paddingBottom: SPACE.m,
            borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            flexShrink: 0,
          }}
        >
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: SPACE.l,
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
              <h1
                className="woozy-role-display"
                style={{
                  margin: 0,
                  fontFamily: titleTypo.fontFamily,
                  fontSize: titleTypo.fontSizePx,
                  fontWeight: titleTypo.fontWeight,
                  letterSpacing: titleTypo.letterSpacingPx,
                  lineHeight: titleTypo.lineHeightCss,
                  color: rgbaToCss(ink.primary),
                }}
              >
                Keyboard shortcuts
              </h1>
              <BadgePill
                text={hasFilter ? `${shownCount} of ${totalCount}` : `${totalCount} shortcuts`}
                tone="neutral"
              />
            </div>

            <button
              type="button"
              aria-label="Close keyboard shortcuts"
              title={`Esc, ?, or ${formatShortcut('Mod+/', platform)} closes this`}
              onClick={closeSheet}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                padding: `${SPACE.xs}px`,
                border: 'none',
                borderRadius: inputRadius,
                background: 'transparent',
                cursor: 'pointer',
              }}
            >
              <KeyCap text="Esc" variant="badge" />
            </button>
          </div>

          {/* Inline Filter Field (SettingsShortcuts.swift:118-176) */}
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.xs + 2,
              height: HEIGHT.compact + 4,
              paddingLeft: SPACE.s,
              paddingRight: SPACE.s,
              borderRadius: inputRadius,
              backgroundColor:
                ink.style.controls === 'lined'
                  ? 'transparent'
                  : ink.style.outline
                    ? rgbaToCss(ink.raised)
                    : rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.45)),
              border: filterFocused
                ? `${STROKE.focus}px solid ${rgbaToCss(choiceMark(ink))}`
                : ink.style.outline
                  ? `${Math.min(ink.style.outline.width, 1.5)}px solid ${rgbaToCss(ink.style.outline.colour)}`
                  : `${ink.increaseContrast || ink.style.controls === 'lined' ? STROKE.outline : ink.hairline}px solid ${rgbaToCss(ink.rule)}`,
              transition: 'border-color 120ms ease-out',
            }}
          >
            <MailIcon
              icon="magnifyingglass"
              size={ICON_SIZE.inline}
              color={rgbaToCss(filterFocused ? ink.accentText : ink.secondary)}
            />
            <input
              ref={filterRef}
              type="text"
              data-testid="shortcuts-filter-input"
              aria-label="Filter keyboard shortcuts"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              onFocus={() => setFilterFocused(true)}
              onBlur={() => setFilterFocused(false)}
              placeholder={`Filter shortcuts or keys (e.g. archive, ${formatShortcut('Mod+K', platform)}, Alt+Space)…`}
              autoComplete="off"
              spellCheck={false}
              style={{
                flex: 1,
                minWidth: 0,
                border: 'none',
                outline: 'none',
                background: 'transparent',
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                lineHeight: smallTypo.lineHeightCss,
                color: rgbaToCss(ink.primary),
              }}
            />
            {query.trim().length > 0 && (
              <button
                type="button"
                aria-label="Clear shortcut filter"
                onClick={() => setQuery('')}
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
                  cursor: 'pointer',
                  borderRadius: '9999px',
                }}
              >
                <MailIcon icon="xmark.circle.fill" size={ICON_SIZE.inline} color={rgbaToCss(ink.secondary)} />
              </button>
            )}
          </div>

          <PillBar<CategoryFilter>
            label="Shortcut categories"
            value={category}
            options={categoryOptions}
            onChange={setCategory}
          />
        </div>

        {/* Two-column responsive body */}
        <div
          style={{
            overflowY: 'auto',
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.l,
            paddingBottom: SPACE.xl,
          }}
        >
          {filteredSections.length === 0 ? (
            <div
              data-testid="shortcuts-empty-results"
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                gap: SPACE.s,
                paddingTop: SPACE.xxl,
                paddingBottom: SPACE.xxl,
                textAlign: 'center',
              }}
            >
              <MailIcon icon="keyboard" size={22} weight={400} color={rgbaToCss(ink.secondary)} />
              <span
                style={{
                  fontFamily: titleTypo.fontFamily,
                  fontSize: 15,
                  fontWeight: 600,
                  color: rgbaToCss(ink.primary),
                }}
              >
                No shortcuts match “{query.trim()}”
              </span>
              <span
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Try searching by action (archive, snooze, reply) or key ({formatShortcut('Mod+K', platform)}, Esc, Enter).
              </span>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.m, marginTop: SPACE.xs }}>
                {category !== 'all' && (
                  <TextButton title="Show all areas" tone="accent" onClick={() => setCategory('all')} />
                )}
                <TextButton
                  title="Clear filter"
                  tone={category !== 'all' ? 'quiet' : 'accent'}
                  onClick={() => setQuery('')}
                />
              </div>
            </div>
          ) : (
            <div
              style={{
                display: 'grid',
                gridTemplateColumns:
                  rightSections.length > 0 ? 'repeat(auto-fit, minmax(340px, 1fr))' : 'minmax(0, 1fr)',
                columnGap: SPACE.l,
                rowGap: SPACE.l,
                alignItems: 'start',
              }}
            >
              <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
                {leftSections.map((section) => (
                  <ShortcutSectionBlock key={section.id} section={section} platform={platform} />
                ))}
              </div>
              {rightSections.length > 0 && (
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
                  {rightSections.map((section) => (
                    <ShortcutSectionBlock key={section.id} section={section} platform={platform} />
                  ))}
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
