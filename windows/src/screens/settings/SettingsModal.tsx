// Steady 680x720 Settings modal card with veil backdrop, 8-tab TabRow with More overflow, Esc dismiss, and scrolling tab body.
import React, { useCallback, useEffect, useRef } from 'react';
import { TabRow, TextButton, type TabItem } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, SPACE, STROKE } from '../../theme/types';
import type { SettingsTab } from '../../types/models';
import { SettingsTabBody } from './SettingsTabs';

export const SETTINGS_TABS: readonly TabItem[] = [
  { id: 'general', title: 'General', help: 'General settings' },
  { id: 'accounts', title: 'Accounts', help: 'Accounts settings' },
  { id: 'mail', title: 'Mail', help: 'Mail settings' },
  { id: 'calendar', title: 'Calendar', help: 'Calendar settings' },
  { id: 'tasks', title: 'Tasks', help: 'Tasks settings' },
  { id: 'writing', title: 'Writing', help: 'Writing settings' },
  { id: 'appearance', title: 'Appearance', help: 'Appearance settings' },
  { id: 'shortcuts', title: 'Shortcuts', help: 'Shortcuts reference' },
];

export interface SettingsModalProps {
  /** Optional controlled open override (defaults to AppContext.settingsOpen). */
  readonly open?: boolean;
  /** Optional controlled close handler (defaults to AppContext.closeSettings). */
  readonly onClose?: () => void;
  /** Optional controlled active tab override (defaults to AppContext.settingsTab). */
  readonly tab?: SettingsTab;
  /** Optional controlled tab change handler (defaults to AppContext.setSettingsTab). */
  readonly onTabChange?: (tab: SettingsTab) => void;
  /** When true on the Appearance tab, scrolls the Accent colour section into view. */
  readonly focusAccent?: boolean;
}

export function SettingsModal({
  open: controlledOpen,
  onClose,
  tab: controlledTab,
  onTabChange,
  focusAccent = false,
}: SettingsModalProps = {}): React.ReactElement | null {
  const ink = useInk();
  const { settingsOpen, settingsTab, closeSettings, setSettingsTab } = useApp();

  const isOpen = controlledOpen ?? settingsOpen;
  const activeTab = controlledTab ?? settingsTab;
  const scrollBodyRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  const handleClose = useCallback(() => {
    if (onClose) onClose();
    else closeSettings();
  }, [onClose, closeSettings]);

  // Capture & restore focus cleanly on open/close.
  useEffect(() => {
    if (isOpen) {
      previousFocusRef.current =
        document.activeElement instanceof HTMLElement ? document.activeElement : null;
    } else if (previousFocusRef.current) {
      const target = previousFocusRef.current;
      previousFocusRef.current = null;
      if (target.isConnected) target.focus();
    }
  }, [isOpen]);

  const handleTabChange = useCallback(
    (nextId: string) => {
      const next = nextId as SettingsTab;
      if (onTabChange) onTabChange(next);
      else setSettingsTab(next);
    },
    [onTabChange, setSettingsTab]
  );

  // Esc (and Ctrl+,) close Settings cleanly while respecting IME composition and inner popovers (UX-022)
  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing || event.keyCode === 229 || event.defaultPrevented) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        handleClose();
      } else if ((event.ctrlKey || event.metaKey) && event.key === ',') {
        event.preventDefault();
        event.stopPropagation();
        handleClose();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isOpen, handleClose]);

  // Reset scroll to top on tab switch (or jump to Accent row when requested)
  useEffect(() => {
    if (!isOpen) return;
    const container = scrollBodyRef.current;
    if (!container) return;
    if (focusAccent && activeTab === 'appearance') {
      const target = container.querySelector('#settings-accent-row');
      if (target && typeof target.scrollIntoView === 'function') {
        target.scrollIntoView({ block: 'center' });
        return;
      }
    }
    container.scrollTop = 0;
  }, [isOpen, activeTab, focusAccent]);

  if (!isOpen) return null;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const hard = ink.style.hardShadow;
  const modalShadow = hard
    ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
    : shadowsToCss(ink.modalShadows);

  return (
    <div
      data-testid="settings-veil"
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) handleClose();
      }}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 130,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: SPACE.l,
        backgroundColor: rgbaToCss(withAlpha(ink.sidebar, 0.94)),
      }}
    >
      <div
        data-testid="settings-modal"
        role="dialog"
        aria-modal="true"
        aria-label="Settings"
        className="woozy-animate-modal"
        style={{
          display: 'flex',
          flexDirection: 'column',
          width: 'min(680px, calc(100vw - 32px))',
          height: 'min(720px, calc(100vh - 32px))',
          minHeight: 320,
          backgroundColor: rgbaToCss(ink.paper),
          borderRadius: ink.radius.modal,
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: modalShadow,
          overflow: 'hidden',
        }}
      >
        {/* Top title bar: "Settings" + "Done" accent TextButton */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.m,
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.l,
            flexShrink: 0,
          }}
        >
          <h2
            className="woozy-type-title"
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
            Settings
          </h2>
          <div style={{ flex: 1 }} />
          <TextButton
            title="Done"
            tone="accent"
            size="regular"
            help="Close Settings, Esc"
            onClick={handleClose}
            style={{ marginRight: -EDGE.word }}
          />
        </div>

        {/* 8-tab TabRow with responsive More overflow — keyed on typography tokens so overflow re-measures on theme switch (HIGH-04) */}
        <div
          style={{
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.s,
            flexShrink: 0,
          }}
        >
          <TabRow
            key={`settings-tabs-${ink.style.label.uppercase ? 'u' : 'n'}-${ink.style.label.tracking}-${ink.face.windowsStack}-${ink.face.sizeScale}`}
            items={SETTINGS_TABS}
            value={activeTab}
            onChange={handleTabChange}
            spacing={SPACE.xs}
            moreLabel="More"
            label="Settings pages"
          />
        </div>

        {/* Hairline separator */}
        <div
          aria-hidden="true"
          style={{
            height: 'var(--ink-hairline)',
            backgroundColor: rgbaToCss(ink.rule),
            flexShrink: 0,
          }}
        />

        {/* Scrolling tab body with stable scrollbar gutter and clean bottom margin */}
        <div
          ref={scrollBodyRef}
          data-testid={`settings-panel-${activeTab}`}
          role="tabpanel"
          aria-label={`${activeTab} settings`}
          style={{
            flex: 1,
            minHeight: 0,
            overflowY: 'auto',
            scrollbarGutter: 'stable',
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.l,
            paddingBottom: SPACE.xxl,
            marginBottom: SPACE.s,
            maskImage: 'linear-gradient(to bottom, #000 calc(100% - 14px), transparent 100%)',
            WebkitMaskImage: 'linear-gradient(to bottom, #000 calc(100% - 14px), transparent 100%)',
          }}
        >
          <SettingsTabBody tab={activeTab} />
        </div>
      </div>
    </div>
  );
}
