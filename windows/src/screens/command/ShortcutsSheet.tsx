// ShortcutsSheet (`?`) keyboard reference modal grouped by Global, Mail, Calendar, Tasks, and To-Do Bar with Windows Ctrl/Alt keycaps.
import React, { useCallback, useEffect, useMemo, useRef, type CSSProperties } from 'react';
import { KeyCap, SectionHeader } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, STROKE } from '../../theme/types';
import {
  formatShortcut,
  isImeComposing,
  isTypingTarget,
  type ShortcutPlatform,
} from '../../utils/shortcuts';

export interface ShortcutsSheetProps {
  /** Overrides AppContext `shortcutsOpen` if provided. */
  readonly open?: boolean;
  /** Optional custom close callback (defaults to `app.setShortcutsOpen(false)`). */
  readonly onClose?: () => void;
  /** Shortcut display platform (defaults to Windows `Ctrl`/`Alt` keys). */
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

export interface ShortcutReferenceSection {
  readonly id: 'global' | 'mail' | 'calendar' | 'tasks' | 'todobar';
  readonly title: 'Global' | 'Mail' | 'Calendar' | 'Tasks' | 'To-Do Bar';
  readonly rows: readonly ShortcutReferenceRow[];
}

/**
 * Authoritative Windows keyboard shortcut reference grouped by Global, Mail, Calendar, Tasks,
 * and To-Do Bar (audit-ui-screens.md §3.2–§3.3). Never lists fake shortcuts or mail deletion.
 */
export const SHORTCUT_REFERENCE_SECTIONS: readonly ShortcutReferenceSection[] = [
  {
    id: 'global',
    title: 'Global',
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
      { id: 'g-keys', chords: ['?'], description: 'Show or hide these shortcuts' },
      { id: 'g-esc', chords: ['Esc'], description: 'Close modal, pane, or clear focus' },
    ],
  },
  {
    id: 'mail',
    title: 'Mail',
    rows: [
      { id: 'm-nav', chords: ['J', 'K', 'Down', 'Up'], description: 'Next and previous email' },
      { id: 'm-open', chords: ['Enter'], description: 'Open selected email' },
      { id: 'm-search', chords: ['/'], description: 'Focus inbox search' },
      { id: 'm-next', chords: ['N'], description: 'Open next email needing you' },
      { id: 'm-reply', chords: ['R'], description: 'Reply to open email' },
      { id: 'm-forward', chords: ['F'], description: 'Forward email' },
      { id: 'm-archive', chords: ['E'], description: 'Archive email (never deletes)' },
      { id: 'm-star', chords: ['S'], description: 'Star or unstar' },
      { id: 'm-unread', chords: ['U'], description: 'Mark as unread' },
      { id: 'm-snooze', chords: ['B'], description: 'Snooze email' },
      { id: 'm-handled', chords: ['H'], description: 'Mark as handled or not handled' },
      { id: 'm-followup', chords: ['W'], description: 'Remind me if no reply' },
      { id: 'm-task', chords: ['T'], description: 'Add task from email (Alt-click to edit)' },
      { id: 'm-send', chords: ['Mod+Enter'], description: 'Send reply or new email' },
      { id: 'm-send-later', chords: ['Mod+Shift+Enter'], description: 'Send later menu' },
      { id: 'm-print', chords: ['Mod+P'], description: 'Print open email' },
    ],
  },
  {
    id: 'calendar',
    title: 'Calendar',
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
    <section
      aria-label={section.title}
      data-testid={`shortcuts-section-${section.id}`}
      style={{
        display: 'flex',
        flexDirection: 'column',
        minWidth: 0,
      }}
    >
      <SectionHeader
        title={section.title}
        style={{ paddingTop: SPACE.l, paddingBottom: SPACE.s }}
      />
      <div
        role="list"
        style={{
          display: 'grid',
          gridTemplateColumns: 'minmax(118px, auto) 1fr',
          columnGap: SPACE.l,
          rowGap: SPACE.s,
          alignItems: 'baseline',
        }}
      >
        {section.rows.map((row) => {
          const formattedChords = row.chords.map((c) => formatShortcut(c, platform));
          return (
            <React.Fragment key={row.id}>
              <div
                style={{
                  display: 'inline-flex',
                  flexWrap: 'wrap',
                  alignItems: 'center',
                  gap: SPACE.s,
                }}
              >
                {formattedChords.map((cap, idx) => (
                  <KeyCap key={`${row.id}-${idx}`} text={cap} />
                ))}
              </div>
              <span
                role="listitem"
                aria-label={`${formattedChords.join(', ')}: ${row.description}`}
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  fontWeight: noteTypo.fontWeight,
                  lineHeight: noteTypo.lineHeightCss,
                  color: rgbaToCss(ink.primary),
                }}
              >
                {row.description}
              </span>
            </React.Fragment>
          );
        })}
      </div>
    </section>
  );
}

/**
 * Clean `?` keyboard shortcut reference modal (`Radius.modal`, `.modal` elevation)
 * grouped by Global, Mail, Calendar, Tasks, and To-Do Bar with Windows `Ctrl`/`Alt` keycaps.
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
  const dialogRef = useRef<HTMLDivElement | null>(null);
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
    const raf = requestAnimationFrame(() => {
      dialogRef.current?.focus();
    });
    return () => cancelAnimationFrame(raf);
  }, [isOpen]);

  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (isImeComposing(event)) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        closeSheet();
      } else if (event.key === '?' && !isTypingTarget(event.target)) {
        event.preventDefault();
        event.stopPropagation();
        closeSheet();
      }
    };
    window.addEventListener('keydown', onKeyDown, true);
    return () => window.removeEventListener('keydown', onKeyDown, true);
  }, [isOpen, closeSheet]);

  const sections = useMemo(() => SHORTCUT_REFERENCE_SECTIONS, []);

  if (!isOpen) return null;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const modalRadius = ink.style.squareShapes ? 0 : ink.radius.modal;
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeWidth = boxEdgeWidth(ink, STROKE.edge(ink));

  // Balance into two crisp columns: left = Global + Tasks + To-Do Bar, right = Mail + Calendar
  const leftSections = sections.filter(
    (s) => s.id === 'global' || s.id === 'tasks' || s.id === 'todobar'
  );
  const rightSections = sections.filter((s) => s.id === 'mail' || s.id === 'calendar');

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
          maxWidth: 820,
          maxHeight: '84vh',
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
        {/* Header */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: SPACE.l,
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.xl,
            paddingBottom: SPACE.m,
            borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            flexShrink: 0,
          }}
        >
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

          <button
            type="button"
            aria-label="Close keyboard shortcuts"
            title="Esc or ? closes this"
            onClick={closeSheet}
            className="woozy-focusable"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              padding: `${SPACE.xs}px ${SPACE.s}px`,
              border: 'none',
              borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
              background: 'transparent',
              cursor: 'pointer',
            }}
          >
            <KeyCap text="Esc" />
          </button>
        </div>

        {/* Two-column responsive body */}
        <div
          style={{
            overflowY: 'auto',
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.xs,
            paddingBottom: SPACE.xl,
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(320px, 1fr))',
            columnGap: SPACE.xxl,
            rowGap: SPACE.m,
            alignItems: 'start',
          }}
        >
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            {leftSections.map((section) => (
              <ShortcutSectionBlock key={section.id} section={section} platform={platform} />
            ))}
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            {rightSections.map((section) => (
              <ShortcutSectionBlock key={section.id} section={section} platform={platform} />
            ))}
          </div>
        </div>
      </div>
    </div>
  );
}
