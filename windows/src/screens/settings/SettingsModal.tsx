// Spacious 840x720 two-pane Visual Settings shell (212px sidebar collapsing cleanly below 640px) with 9 icon-led tabs, live multi-token search, SetupHealthBanner pill, customized dots, AI alert dot, and Replay Setup Wizard footer.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { TabRow, TextButton, type TabItem } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, SPACE, STROKE } from '../../theme/types';
import { FTUEModal } from '../ftue/FTUEModal';
import {
  countCustomizedPreferences,
  evaluateSetupHealth,
  isVisualTabChanged,
  SetupHealthBanner,
  type VisualSettingsTab,
} from './SettingsChrome';
import { searchSettingsCatalog } from './SettingsSearchCatalog';
import { SettingsTabBody } from './SettingsTabs';
import {
  KitIcon,
  SettingsBadgePill,
  SettingsPageHeader,
  type KitIconName,
} from './SettingsVisualKit';
import {
  readV14Preferences,
  rpcAIConnectionsList,
  rpcAIHealthGet,
  subscribeDemoV14Store,
} from './v14Bridge';

interface SettingsNavMeta {
  readonly id: VisualSettingsTab;
  readonly title: string;
  readonly help: string;
  readonly icon: KitIconName;
  readonly subtitle: string;
}

const SETTINGS_NAV_META: readonly SettingsNavMeta[] = [
  {
    id: 'general',
    title: 'General',
    help: 'General settings',
    icon: 'settings',
    subtitle: 'Startup, notifications, quiet hours, To-Do Bar, and Windows updates.',
  },
  {
    id: 'accounts',
    title: 'Accounts',
    help: 'Accounts settings',
    icon: 'accounts',
    subtitle: 'Native Google OAuth, Outlook Entra, IMAP/SMTP, signatures, and sync.',
  },
  {
    id: 'ai',
    title: 'AI Connections',
    help: 'AI Connections & Two-Role Routing',
    icon: 'ai',
    subtitle: 'Fast Scanner vs Reasoning Writer routing, 8+1 providers, and CLI subscriptions.',
  },
  {
    id: 'mail',
    title: 'Mail',
    help: 'Mail settings',
    icon: 'mail',
    subtitle: 'Smart Auto-Sort, Promo Auto-Fold, Undo Send, snooze presets, and privacy.',
  },
  {
    id: 'calendar',
    title: 'Calendar',
    help: 'Calendar settings',
    icon: 'calendar',
    subtitle: 'Live schedule preview, working hours, and second time zone dual clock.',
  },
  {
    id: 'tasks',
    title: 'Tasks',
    help: 'Tasks settings',
    icon: 'tasks',
    subtitle: 'Project trees, boards, tables, and Floating To-Do Bar (Alt+Space).',
  },
  {
    id: 'writing',
    title: 'Writing',
    help: 'Writing settings',
    icon: 'writing',
    subtitle: 'Tone starter chips, live reply preview, sent-mail voice matching, and snippets.',
  },
  {
    id: 'appearance',
    title: 'Appearance',
    help: 'Appearance settings',
    icon: 'appearance',
    subtitle: '20 curated themes, accent swatches, surface craft, contrast, and Home wallpaper.',
  },
  {
    id: 'shortcuts',
    title: 'Shortcuts',
    help: 'Shortcuts reference',
    icon: 'shortcuts',
    subtitle: 'Searchable Windows keyboard shortcuts using Ctrl, Alt, and Shift.',
  },
];

export const SETTINGS_TABS: readonly TabItem[] = SETTINGS_NAV_META.map(
  ({ id, title, help }) => ({ id, title, help })
);

export interface SettingsModalProps {
  /** Optional controlled open override (defaults to AppContext.settingsOpen). */
  readonly open?: boolean;
  /** Optional controlled close handler (defaults to AppContext.closeSettings). */
  readonly onClose?: () => void;
  /** Optional controlled active tab override (defaults to AppContext.settingsTab). */
  readonly tab?: VisualSettingsTab;
  /** Optional controlled tab change handler (defaults to AppContext.setSettingsTab). */
  readonly onTabChange?: (tab: VisualSettingsTab) => void;
  /** When true on the Appearance tab, scrolls the Accent colour section into view. */
  readonly focusAccent?: boolean;
  /** Optional external hook when user clicks "Replay Setup Wizard". */
  readonly onReplayFtue?: () => void;
}

export function SettingsModal({
  open: controlledOpen,
  onClose,
  tab: controlledTab,
  onTabChange,
  focusAccent = false,
  onReplayFtue,
}: SettingsModalProps = {}): React.ReactElement | null {
  const ink = useInk();
  const {
    bridge,
    accounts,
    profileConfigured,
    preferences,
    uiSettings,
    settingsOpen,
    settingsTab,
    closeSettings,
    setSettingsTab,
  } = useApp();

  const isOpen = controlledOpen ?? settingsOpen;

  // Allow switching cleanly to the Windows 'ai' tab even when SettingsTab in AppContext is 8-tab union
  const [internalTab, setInternalTab] = useState<VisualSettingsTab>(
    controlledTab ?? settingsTab
  );
  const [searchQuery, setSearchQuery] = useState('');
  const [compactShell, setCompactShell] = useState(false);
  const [ftueReplayOpen, setFtueReplayOpen] = useState(false);
  const [aiReadyCount, setAiReadyCount] = useState(1);
  const [aiBrokenCount, setAiBrokenCount] = useState(0);
  const [v14Tick, setV14Tick] = useState(0);

  const dialogRef = useRef<HTMLDivElement | null>(null);
  const scrollBodyRef = useRef<HTMLDivElement | null>(null);
  const searchInputRef = useRef<HTMLInputElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (controlledTab !== undefined) {
      setInternalTab(controlledTab);
    } else {
      setInternalTab(settingsTab);
    }
  }, [controlledTab, settingsTab]);

  const activeTab: VisualSettingsTab = controlledTab ?? internalTab;

  const refreshAiBadge = useCallback(async () => {
    try {
      const [list, health] = await Promise.all([
        rpcAIConnectionsList(bridge),
        rpcAIHealthGet(bridge),
      ]);
      setAiReadyCount(list.connections.filter((c) => c.enabled).length);
      setAiBrokenCount(Math.max(health.brokenCount, health.activeAlert ? 1 : 0));
    } catch {
      // Keep prior badge state
    }
  }, [bridge]);

  useEffect(() => {
    if (!isOpen) return;
    void refreshAiBadge();
    const unsubDemo = subscribeDemoV14Store(bridge, () => {
      setV14Tick((t) => t + 1);
      void refreshAiBadge();
    });
    const unsubAny = bridge.onAny((n) => {
      const m = n.method as string;
      if (m === 'ai.configChanged' || m === 'ai.healthChanged' || m === 'settings.updated') {
        setV14Tick((t) => t + 1);
        void refreshAiBadge();
      }
    });
    return () => {
      unsubDemo();
      unsubAny();
    };
  }, [bridge, isOpen, refreshAiBadge]);

  const handleClose = useCallback(() => {
    setSearchQuery('');
    if (onClose) onClose();
    else closeSettings();
  }, [onClose, closeSettings]);

  const handleTabChange = useCallback(
    (nextId: string) => {
      const next = nextId as VisualSettingsTab;
      setSearchQuery('');
      setInternalTab(next);
      if (onTabChange) {
        onTabChange(next);
      } else {
        setSettingsTab(next);
      }
    },
    [onTabChange, setSettingsTab]
  );

  const handleReplayFtue = useCallback(() => {
    setSearchQuery('');
    if (onReplayFtue) {
      onReplayFtue();
      return;
    }
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('woozy:open-ftue', { detail: { replay: true } }));
    }
    setFtueReplayOpen(true);
  }, [onReplayFtue]);

  // Capture & restore focus cleanly on open/close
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

  // Collapse 212px sidebar below 640px via ResizeObserver
  useEffect(() => {
    if (!isOpen) return;
    const node = dialogRef.current;
    if (!node || typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver((entries) => {
      const width = entries[0]?.contentRect.width ?? 0;
      if (width > 0) setCompactShell(width < 640);
    });
    observer.observe(node);
    return () => observer.disconnect();
  }, [isOpen]);

  // Keyboard handling: Ctrl+F focuses Settings search, Esc clears search BEFORE closing modal!
  useEffect(() => {
    if (!isOpen || ftueReplayOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing || event.keyCode === 229 || event.defaultPrevented) return;
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'f') {
        event.preventDefault();
        event.stopPropagation();
        searchInputRef.current?.focus();
        searchInputRef.current?.select();
        return;
      }
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        if (searchQuery.trim().length > 0) {
          setSearchQuery('');
        } else {
          handleClose();
        }
      } else if ((event.ctrlKey || event.metaKey) && event.key === ',') {
        event.preventDefault();
        event.stopPropagation();
        handleClose();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isOpen, ftueReplayOpen, searchQuery, handleClose]);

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

  const v14Prefs = useMemo(
    () => readV14Preferences(bridge, preferences),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [bridge, preferences, v14Tick]
  );

  const customizedTotal = useMemo(
    () => countCustomizedPreferences(preferences, v14Prefs, uiSettings.homeShown),
    [preferences, v14Prefs, uiSettings.homeShown]
  );

  const setupHealth = useMemo(
    () =>
      evaluateSetupHealth({
        accountsConnected: accounts.length,
        profileReady: profileConfigured,
        aiReady: aiReadyCount > 0,
        hasAiAlert: aiBrokenCount > 0,
      }),
    [accounts.length, profileConfigured, aiReadyCount, aiBrokenCount]
  );

  const trimmedQuery = searchQuery.trim();
  const isSearching = trimmedQuery.length > 0;
  const searchResults = useMemo(
    () => (isSearching ? searchSettingsCatalog(trimmedQuery) : []),
    [isSearching, trimmedQuery]
  );

  const activeMeta = useMemo(
    () => SETTINGS_NAV_META.find((m) => m.id === activeTab) ?? SETTINGS_NAV_META[0],
    [activeTab]
  );

  if (!isOpen) {
    return ftueReplayOpen ? (
      <FTUEModal
        open
        replay
        onClose={() => setFtueReplayOpen(false)}
        onComplete={() => setFtueReplayOpen(false)}
      />
    ) : null;
  }

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const hard = ink.style.hardShadow;
  const modalShadow = hard
    ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
    : shadowsToCss(ink.modalShadows);

  const renderTabBadge = (): React.ReactNode => {
    if (activeTab === 'accounts') {
      return (
        <SettingsBadgePill
          label={accounts.length > 0 ? `${accounts.length} connected` : 'Not connected'}
          tone={accounts.length > 0 ? 'green' : 'amber'}
        />
      );
    }
    if (activeTab === 'ai') {
      if (aiBrokenCount > 0) {
        return <SettingsBadgePill label="Needs attention" icon="alert" tone="amber" />;
      }
      return (
        <SettingsBadgePill
          label={aiReadyCount > 0 ? `${aiReadyCount} active` : 'Built-in'}
          tone={aiReadyCount > 0 ? 'green' : 'neutral'}
        />
      );
    }
    return null;
  };

  const searchField = (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: 6,
        padding: '6px 9px',
        borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 7),
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <KitIcon name="search" size={13} color={rgbaToCss(ink.secondary)} />
      <input
        ref={searchInputRef}
        data-testid="settings-search-input"
        type="text"
        aria-label="Search settings"
        value={searchQuery}
        onChange={(e) => setSearchQuery(e.target.value)}
        placeholder="Search settings…"
        style={{
          flex: 1,
          minWidth: 0,
          border: 'none',
          outline: 'none',
          background: 'transparent',
          fontFamily: smallTypo.fontFamily,
          fontSize: smallTypo.fontSizePx,
          color: rgbaToCss(ink.primary),
        }}
      />
      {searchQuery && (
        <button
          type="button"
          aria-label="Clear settings search"
          onClick={() => setSearchQuery('')}
          style={{
            border: 'none',
            background: 'transparent',
            color: rgbaToCss(ink.secondary),
            cursor: 'pointer',
            padding: 0,
            lineHeight: 1,
            fontSize: 13,
          }}
        >
          ×
        </button>
      )}
    </div>
  );

  const searchResultsBody = (
    <div data-testid="settings-search-results" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
      {searchResults.length === 0 ? (
        <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary), paddingTop: SPACE.m }}>
          No settings match &ldquo;{trimmedQuery}&rdquo;. Try searching for Auto-Sort, Groq, Gemini, Second time zone, or Alt+Space.
        </span>
      ) : (
        searchResults.map((entry) => (
          <button
            key={entry.id}
            type="button"
            data-testid={`settings-search-result-${entry.id}`}
            onClick={() => handleTabChange(entry.tab)}
            className="woozy-focusable"
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              gap: SPACE.m,
              padding: SPACE.m,
              borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
              backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.85 : 0.72))),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
              cursor: 'pointer',
              textAlign: 'left',
            }}
          >
            <KitIcon name={entry.icon} size={15} color={rgbaToCss(ink.accentText)} />
            <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
                <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                  {entry.title}
                </span>
                <SettingsBadgePill label={entry.tabTitle} tone="neutral" />
              </div>
              <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                {entry.subtitle}
              </span>
            </div>
          </button>
        ))
      )}
    </div>
  );

  return (
    <>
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
          ref={dialogRef}
          data-testid="settings-modal"
          role="dialog"
          aria-modal="true"
          aria-label="Settings"
          className="woozy-animate-modal"
          style={{
            display: 'flex',
            flexDirection: compactShell ? 'column' : 'row',
            width: 'min(calc(100vw - 40px), 840px)',
            height: 'min(calc(100vh - 40px), 720px)',
            minHeight: 340,
            backgroundColor: rgbaToCss(ink.paper),
            borderRadius: ink.radius.modal,
            border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
            boxShadow: modalShadow,
            overflow: 'hidden',
          }}
        >
          {/* Left Visual Navigation Sidebar (>= 640px) */}
          {!compactShell && (
            <aside
              style={{
                width: 212,
                flexShrink: 0,
                display: 'flex',
                flexDirection: 'column',
                backgroundColor:
                  ink.style.cards === 'ruled'
                    ? rgbaToCss(ink.paper)
                    : rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.95 : 0.85))),
                borderRight: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              }}
            >
              {/* Title + SetupHealthBanner pill */}
              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.s,
                  padding: `${SPACE.l}px ${SPACE.l}px ${SPACE.m}px`,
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
                <SetupHealthBanner
                  summary={setupHealth}
                  onClick={() => handleTabChange(setupHealth.attentionTab)}
                />
              </div>

              {/* Instant Live Search */}
              <div style={{ padding: `0 ${SPACE.m}px ${SPACE.m}px` }}>{searchField}</div>

              {/* 9 Icon-Led Sidebar Tabs */}
              <div
                role="tablist"
                aria-label="Settings pages"
                aria-orientation="vertical"
                style={{
                  flex: 1,
                  minHeight: 0,
                  overflowY: 'auto',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 2,
                  padding: `0 ${SPACE.s}px`,
                }}
              >
                {SETTINGS_NAV_META.map((item) => {
                  const selected = !isSearching && activeTab === item.id;
                  const changed = isVisualTabChanged(
                    preferences,
                    v14Prefs,
                    item.id,
                    item.id === 'general' && uiSettings.homeShown !== true
                  );
                  const hasAlert = item.id === 'ai' && aiBrokenCount > 0;
                  return (
                    <button
                      key={item.id}
                      type="button"
                      role="tab"
                      aria-selected={selected}
                      onClick={() => handleTabChange(item.id)}
                      className="woozy-focusable"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: SPACE.s,
                        padding: '7px 10px',
                        borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 7),
                        border: selected
                          ? `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.3))}`
                          : '1px solid transparent',
                        backgroundColor: selected
                          ? rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.2 : 0.11))
                          : 'transparent',
                        color: rgbaToCss(selected ? ink.accentText : ink.primary),
                        fontFamily: smallTypo.fontFamily,
                        fontSize: smallTypo.fontSizePx,
                        fontWeight: selected ? 600 : 500,
                        cursor: 'pointer',
                        textAlign: 'left',
                      }}
                    >
                      <KitIcon
                        name={item.icon}
                        size={14}
                        color={rgbaToCss(selected ? ink.accentText : ink.secondary)}
                      />
                      <span style={{ flex: 1, minWidth: 0 }}>{item.title}</span>
                      {hasAlert ? (
                        <span
                          aria-hidden="true"
                          title="AI connection alert"
                          style={{
                            width: 7,
                            height: 7,
                            borderRadius: '9999px',
                            backgroundColor: rgbaToCss(ink.amber),
                            flexShrink: 0,
                          }}
                        />
                      ) : changed ? (
                        <span
                          data-testid={`settings-tab-dot-${item.id}`}
                          aria-hidden="true"
                          title="Customised"
                          style={{
                            width: 6,
                            height: 6,
                            borderRadius: '9999px',
                            backgroundColor: rgbaToCss(ink.accent),
                            flexShrink: 0,
                          }}
                        />
                      ) : null}
                    </button>
                  );
                })}
              </div>

              {/* Pinned Sidebar Footer: Replay Setup Wizard + Customised Count */}
              <div
                data-testid="settings-sidebar-footer"
                style={{
                  borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                  padding: `${SPACE.m}px ${SPACE.m}px`,
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 5,
                }}
              >
                <TextButton
                  title="Replay Setup Wizard"
                  tone="accent"
                  onClick={handleReplayFtue}
                />
                <span
                  data-testid="settings-customized-count"
                  style={{
                    fontFamily: tinyTypo.fontFamily,
                    fontSize: tinyTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  {customizedTotal === 0
                    ? 'All defaults'
                    : `${customizedTotal} ${customizedTotal === 1 ? 'choice' : 'choices'} customised`}
                </span>
              </div>
            </aside>
          )}

          {/* Compact Top Header + TabRow (< 640px) */}
          {compactShell && (
            <div style={{ display: 'flex', flexDirection: 'column', flexShrink: 0 }}>
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: SPACE.m,
                  padding: `${SPACE.l}px ${SPACE.l}px ${SPACE.s}px`,
                }}
              >
                <h2
                  className="woozy-type-title"
                  style={{
                    margin: 0,
                    fontFamily: titleTypo.fontFamily,
                    fontSize: titleTypo.fontSizePx,
                    fontWeight: titleTypo.fontWeight,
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
                />
              </div>
              <div style={{ padding: `0 ${SPACE.l}px ${SPACE.xs}px` }}>{searchField}</div>
              <div style={{ padding: `0 ${SPACE.l}px` }}>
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
              <div
                aria-hidden="true"
                style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule) }}
              />
            </div>
          )}

          {/* Right Pane: Page Header + Done + Scrolling Content */}
          <div
            style={{
              flex: 1,
              minWidth: 0,
              minHeight: 0,
              display: 'flex',
              flexDirection: 'column',
            }}
          >
            {!compactShell && (
              <>
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.m,
                    padding: `${SPACE.l}px ${SPACE.xl}px`,
                    flexShrink: 0,
                  }}
                >
                  <div style={{ flex: 1, minWidth: 0 }}>
                    {isSearching ? (
                      <SettingsPageHeader
                        icon="search"
                        title={`Search: "${trimmedQuery}"`}
                        subtitle={`${searchResults.length} matching ${searchResults.length === 1 ? 'setting' : 'settings'} across all tabs`}
                      />
                    ) : (
                      <SettingsPageHeader
                        icon={activeMeta.icon}
                        title={activeMeta.title}
                        subtitle={activeMeta.subtitle}
                        badge={renderTabBadge()}
                      />
                    )}
                  </div>
                  <TextButton
                    title="Done"
                    tone="accent"
                    size="regular"
                    help="Close Settings, Esc"
                    onClick={handleClose}
                    style={{ marginRight: -EDGE.word }}
                  />
                </div>
                <div
                  aria-hidden="true"
                  style={{
                    height: 'var(--ink-hairline)',
                    backgroundColor: rgbaToCss(ink.rule),
                    flexShrink: 0,
                  }}
                />
              </>
            )}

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
                padding: `${SPACE.l}px ${SPACE.xl}px ${SPACE.xxl}px`,
              }}
            >
              {isSearching ? (
                searchResultsBody
              ) : (
                <SettingsTabBody
                  tab={activeTab}
                  onNavigateTab={handleTabChange}
                  onReplayFtue={handleReplayFtue}
                  onAiStateChanged={() => {
                    setV14Tick((t) => t + 1);
                    void refreshAiBadge();
                  }}
                />
              )}
            </div>
          </div>
        </div>
      </div>

      {/* Built-in Replay Setup Wizard mount when triggered from Settings */}
      {ftueReplayOpen && (
        <FTUEModal
          open
          replay
          onClose={() => setFtueReplayOpen(false)}
          onComplete={() => setFtueReplayOpen(false)}
        />
      )}
    </>
  );
}
