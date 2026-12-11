// FTUE Steps 0 (Welcome & Privacy Promises), 1 (Connect Mail + Demo Mode), 4 (Workspace), 5 (Focus & Safety), and 6 (Ready Summary + Windows Ctrl/Alt Shortcuts).
import React from 'react';
import { KeyCap, MenuWord, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE } from '../../theme/types';
import type { Preferences } from '../../types/models';
import { MailAccountsPanel } from '../accounts/MailAccountsPanel';
import { buildHourOptions } from '../settings/SettingsChrome';
import {
  KitIcon,
  NotifyBannerMiniDiagram,
  QuietHoursBar,
  ReceiptsFoldDiagram,
  SecondLineWireframe,
  SettingsBadgePill,
  SettingsCardSection,
  TodayBesideMailWireframe,
  TodoBarMiniIllustration,
  VisualChoiceCardGrid,
  VisualPillBar,
  VisualToggleRow,
  type KitIconName,
} from '../settings/SettingsVisualKit';
import {
  readV14Preferences,
  updateV14Preferences,
  type FTUEStepId,
} from '../settings/v14Bridge';

// ---------------------------------------------------------------------------
// Step 0: Welcome & Privacy/Calm Promises
// ---------------------------------------------------------------------------

export function FTUEWelcomeStep({
  onExploreDemo,
}: {
  readonly onExploreDemo: () => void;
}): React.ReactElement {
  const ink = useInk();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const pillars: ReadonlyArray<{ icon: KitIconName; title: string; body: string }> = [
    {
      icon: 'inbox',
      title: 'Calm Inbox & Smart Auto-Sort',
      body: 'Separates what needs your reply from FYI and automatically folds low-signal promos.',
    },
    {
      icon: 'calendar',
      title: 'Unified Calendar & Tasks',
      body: 'Schedule alongside your mail, project dependency trees, and the Alt+Space Floating To-Do Bar.',
    },
    {
      icon: 'writing',
      title: 'Drafts in Your Real Voice',
      body: 'Pairs fast sorters (Groq, Jev, Gemini, Ollama) with nuanced replies matched to your sent emails.',
    },
  ];

  return (
    <div data-testid="ftue-step-content-welcome" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: SPACE.s }}>
        {pillars.map((p) => (
          <div
            key={p.title}
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xs + 2,
              padding: SPACE.m,
              borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 10),
              backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.85 : 0.72))),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <KitIcon name={p.icon} size={18} color={rgbaToCss(ink.accentText)} />
            <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
              {p.title}
            </span>
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, lineHeight: 1.45, color: rgbaToCss(ink.secondary) }}>
              {p.body}
            </span>
          </div>
        ))}
      </div>

      {/* Explicit Safety & Privacy Promises Bar (CONTRACT.md + SECURITY.md) */}
      <SettingsCardSection
        icon="shieldCheck"
        title="Our calm & privacy promises"
        subtitle="Built into Woozy Mail's core — enforced by code, never bypassed."
        testId="ftue-privacy-promises"
      >
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(175px, 1fr))', gap: SPACE.s }}>
          <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
            <KitIcon name="shieldCheck" size={15} color={rgbaToCss(ink.green)} />
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}>
              <strong>Never deletes or trashes mail.</strong> Archive only removes the inbox label.
            </span>
          </div>
          <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
            <KitIcon name="send" size={15} color={rgbaToCss(ink.green)} />
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}>
              <strong>Never sends without your click.</strong> AI only drafts when you ask.
            </span>
          </div>
          <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
            <KitIcon name="key" size={15} color={rgbaToCss(ink.green)} />
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}>
              <strong>Keys stay in Windows Credential Manager.</strong> Zero secrets in plaintext files.
            </span>
          </div>
        </div>
      </SettingsCardSection>

      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.s }}>
        <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
          Want to look around with sample emails and tasks before connecting an account?
        </span>
        <TextButton
          title="Explore Demo Mode"
          tone="accent"
          onClick={onExploreDemo}
        />
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Step 1: Connect Mail (Native Google OAuth, Outlook Entra OAuth, IMAP/SMTP, Demo Mode)
// ---------------------------------------------------------------------------

export function FTUEAccountsStep({
  onExploreDemo,
  onAccountAdded,
}: {
  readonly onExploreDemo: () => void;
  readonly onAccountAdded: () => void;
}): React.ReactElement {
  const ink = useInk();
  const { accounts } = useApp();
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div data-testid="ftue-step-content-accounts" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      {/* Live Connected Accounts Badge Strip */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: SPACE.s,
          flexWrap: 'wrap',
          padding: `${SPACE.s}px ${SPACE.m}px`,
          borderRadius: ink.style.squareShapes ? 0 : 8,
          backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.85 : 0.75))),
          border: `1px solid ${rgbaToCss(ink.rule)}`,
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
          <SettingsBadgePill
            label={
              accounts.length > 0
                ? `${accounts.length} account${accounts.length === 1 ? '' : 's'} connected`
                : 'No account connected yet'
            }
            icon={accounts.length > 0 ? 'checkCircle' : 'accounts'}
            tone={accounts.length > 0 ? 'green' : 'neutral'}
          />
          {accounts.slice(0, 3).map((acc) => (
            <span
              key={acc.id}
              style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}
            >
              {acc.email}
            </span>
          ))}
        </div>
        <TextButton title="Explore Demo Mode" tone="quiet" onClick={onExploreDemo} />
      </div>

      {/* Embedded MailAccountsPanel in compact mode (Continue with Google, Outlook, IMAP/SMTP) */}
      <MailAccountsPanel compact onAccountAdded={onAccountAdded} />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Step 4: Workspace & Layout
// ---------------------------------------------------------------------------

export function FTUEWorkspaceStep(): React.ReactElement {
  const { bridge, preferences, uiSettings, updatePreferences, updateUiSettings } = useApp();
  const v14Prefs = readV14Preferences(bridge, preferences);

  return (
    <div data-testid="ftue-step-content-workspace" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      <SettingsCardSection
        icon="layoutGrid"
        title="Your places & startup"
        subtitle="Turn off any place you don't need — everything stays reversible in Settings."
      >
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: SPACE.s }}>
          <VisualToggleRow
            icon="home"
            title="Home overview"
            switchTitle="FTUE Show Home"
            checked={uiSettings.homeShown}
            onChange={(c) => void updateUiSettings({ homeShown: c })}
          />
          <VisualToggleRow
            icon="calendar"
            title="Calendar"
            switchTitle="FTUE Show Calendar"
            checked={preferences.showsCalendar}
            onChange={(c) => void updatePreferences({ showsCalendar: c })}
          />
          <VisualToggleRow
            icon="tasks"
            title="Tasks & Projects"
            switchTitle="FTUE Show Tasks"
            checked={preferences.showsTasks}
            onChange={(c) => void updatePreferences({ showsTasks: c })}
          />
          <VisualToggleRow
            icon="tag"
            title="Smart Auto-Sort"
            switchTitle="FTUE Smart Auto-Sort"
            checked={v14Prefs.smartAutoSort}
            onChange={(c) => void updateV14Preferences(bridge, { smartAutoSort: c })}
          />
        </div>

        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.s }}>
          <VisualPillBar<Preferences['opensOn']>
            label="Opens on"
            value={preferences.opensOn}
            options={[
              { value: 'home', label: 'Home' },
              { value: 'mail', label: 'Mail' },
              { value: 'calendar', label: 'Calendar' },
              { value: 'tasks', label: 'Tasks' },
              { value: 'lastUsed', label: 'Last place' },
            ]}
            onChange={(v) => void updatePreferences({ opensOn: v })}
          />
          <TodoBarMiniIllustration shortcut="Alt+Space" />
        </div>
      </SettingsCardSection>

      <SettingsCardSection icon="columns" title="Inbox layout & clock">
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))', gap: SPACE.s }}>
          <VisualToggleRow
            title="Second line summary"
            switchTitle="FTUE Second line"
            checked={preferences.secondLine}
            onChange={(c) => void updatePreferences({ secondLine: c })}
          />
          <VisualToggleRow
            title="Today beside Mail"
            switchTitle="FTUE Today beside mail"
            checked={preferences.todayBesideMail}
            onChange={(c) => void updatePreferences({ todayBesideMail: c })}
          />
        </div>

        <div style={{ display: 'flex', gap: SPACE.m, flexWrap: 'wrap', alignItems: 'center' }}>
          <SecondLineWireframe enabled={preferences.secondLine} />
          <TodayBesideMailWireframe enabled={preferences.todayBesideMail} />
          <ReceiptsFoldDiagram mode={preferences.receiptsStartOpen} />
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
          <VisualPillBar<Preferences['weekStart']>
            label="Week starts"
            value={preferences.weekStart}
            options={[
              { value: 'monday', label: 'Monday' },
              { value: 'sunday', label: 'Sunday' },
            ]}
            onChange={(v) => void updatePreferences({ weekStart: v })}
          />
          <VisualPillBar<Preferences['clock']>
            label="Clock"
            value={preferences.clock}
            options={[
              { value: 'twelveHour', label: '12-hour' },
              { value: 'twentyFourHour', label: '24-hour' },
            ]}
            onChange={(v) => void updatePreferences({ clock: v })}
          />
        </div>
      </SettingsCardSection>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Step 5: Focus & Safety
// ---------------------------------------------------------------------------

export function FTUEFocusStep(): React.ReactElement {
  const ink = useInk();
  const { preferences, updatePreferences } = useApp();
  const morningHours = buildHourOptions(5, 12, preferences.clock);

  return (
    <div data-testid="ftue-step-content-focus" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      <SettingsCardSection
        icon="bell"
        title="Calm notifications & quiet hours"
        subtitle="Only interrupt when something genuinely needs you."
      >
        <VisualChoiceCardGrid<Preferences['notifications']>
          label="Notification scope"
          value={preferences.notifications}
          columns={3}
          options={[
            {
              value: 'needsYou',
              label: 'Needs you',
              subtitle: 'Calm priority',
              graphic: <NotifyBannerMiniDiagram mode="needsYou" />,
            },
            {
              value: 'allUnread',
              label: 'All unread',
              subtitle: 'Every email',
              graphic: <NotifyBannerMiniDiagram mode="allUnread" />,
            },
            {
              value: 'off',
              label: 'Off',
              subtitle: 'Silent',
              graphic: <NotifyBannerMiniDiagram mode="off" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ notifications: val })}
        />

        <VisualToggleRow
          icon="moon"
          title="Quiet hours at night"
          switchTitle="FTUE Quiet hours"
          checked={preferences.quietHours}
          disabled={preferences.notifications === 'off'}
          onChange={(c) => void updatePreferences({ quietHours: c })}
        />

        {preferences.quietHours && preferences.notifications !== 'off' && (
          <QuietHoursBar
            fromHour={preferences.quietFrom}
            toHour={preferences.quietTo}
            clock={preferences.clock}
          />
        )}
      </SettingsCardSection>

      <SettingsCardSection
        icon="shield"
        title="Privacy shield & undo send"
        subtitle="Protect against open trackers and give yourself time to pull back a sent email."
      >
        <VisualChoiceCardGrid<Preferences['remoteImages']>
          label="FTUE Remote images"
          value={preferences.remoteImages}
          columns={2}
          options={[
            {
              value: 'block',
              label: 'Block remote images',
              subtitle: 'Ask before loading (recommended)',
              graphic: <KitIcon name="shieldCheck" size={18} color={rgbaToCss(ink.green)} />,
            },
            {
              value: 'load',
              label: 'Show images',
              subtitle: 'Load remote pictures automatically',
              graphic: <KitIcon name="eye" size={18} color={rgbaToCss(ink.secondary)} />,
            },
          ]}
          onChange={(val) => void updatePreferences({ remoteImages: val })}
        />

        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.m }}>
          <VisualPillBar<string>
            label="Undo send delay"
            value={String(preferences.undoSendSeconds)}
            options={[
              { value: '0', label: 'Off' },
              { value: '5', label: '5s' },
              { value: '8', label: '8s' },
              { value: '15', label: '15s' },
              { value: '30', label: '30s' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                undoSendSeconds: Number(val) as Preferences['undoSendSeconds'],
              })
            }
          />
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
            <span style={{ fontSize: 12, color: rgbaToCss(ink.secondary) }}>Snooze morning:</span>
            <MenuWord
              label="FTUE Snooze morning"
              value={String(preferences.snoozeMorningHour)}
              options={morningHours}
              onChange={(val) => void updatePreferences({ snoozeMorningHour: Number(val) })}
            />
          </div>
        </div>
      </SettingsCardSection>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Step 6: All Set (Readiness Checklist + Windows Ctrl/Alt Shortcut Tips)
// ---------------------------------------------------------------------------

export function FTUEReadyStep({
  accountsCount,
  aiLabel,
  voiceName,
  themeName,
  onJumpToStep,
}: {
  readonly accountsCount: number;
  readonly aiLabel: string;
  readonly voiceName: string;
  readonly themeName: string;
  readonly onJumpToStep: (stepId: FTUEStepId) => void;
}): React.ReactElement {
  const ink = useInk();
  const { preferences } = useApp();
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const summaryCards: ReadonlyArray<{
    stepId: FTUEStepId;
    icon: KitIconName;
    title: string;
    detail: string;
    ready: boolean;
  }> = [
    {
      stepId: 'accounts',
      icon: 'accounts',
      title: 'Mail Accounts',
      detail:
        accountsCount > 0
          ? `${accountsCount} connected`
          : 'Demo / connect later in Settings',
      ready: accountsCount > 0,
    },
    {
      stepId: 'voice',
      icon: 'ai',
      title: 'AI Engine',
      detail: aiLabel,
      ready: !aiLabel.toLowerCase().includes('plain'),
    },
    {
      stepId: 'voice',
      icon: 'writing',
      title: 'Writing Voice',
      detail: voiceName ? `Signing as ${voiceName}` : 'Set your name & tone',
      ready: Boolean(voiceName.trim()),
    },
    {
      stepId: 'look',
      icon: 'appearance',
      title: 'Look & Theme',
      detail: `${themeName} · ${preferences.appearance}`,
      ready: true,
    },
    {
      stepId: 'workspace',
      icon: 'layoutGrid',
      title: 'Workspace',
      detail: `Opens on ${preferences.opensOn} · ${preferences.clock === 'twentyFourHour' ? '24h' : '12h'}`,
      ready: true,
    },
    {
      stepId: 'focus',
      icon: 'shieldCheck',
      title: 'Focus & Safety',
      detail: `Undo send ${preferences.undoSendSeconds}s · Images ${preferences.remoteImages === 'block' ? 'blocked' : 'shown'}`,
      ready: true,
    },
  ];

  const tips: ReadonlyArray<{ keys: string; label: string }> = [
    { keys: 'Ctrl+K', label: 'Command bar' },
    { keys: 'Ctrl+,', label: 'Settings' },
    { keys: 'Alt+Space', label: 'Floating To-Do Bar' },
    { keys: 'Ctrl+N', label: 'New email' },
    { keys: 'E', label: 'Archive (never deletes)' },
    { keys: 'R', label: 'Reply to thread' },
  ];

  return (
    <div data-testid="ftue-step-content-ready" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      <div
        data-testid="ftue-readiness-checklist"
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))',
          gap: SPACE.s,
        }}
      >
        {summaryCards.map((card) => (
          <button
            key={card.title}
            type="button"
            onClick={() => onJumpToStep(card.stepId)}
            className="woozy-focusable"
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              gap: SPACE.s,
              padding: SPACE.m,
              borderRadius: ink.style.squareShapes ? 0 : 8,
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
              cursor: 'pointer',
              textAlign: 'left',
            }}
          >
            <KitIcon
              name={card.ready ? 'checkCircle' : card.icon}
              size={15}
              color={rgbaToCss(card.ready ? ink.green : ink.accentText)}
            />
            <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
              <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                {card.title}
              </span>
              <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                {card.detail}
              </span>
            </div>
          </button>
        ))}
      </div>

      {/* Windows Keyboard Shortcut Tips (Ctrl / Alt keycaps — ZERO ⌘!) */}
      <SettingsCardSection
        icon="shortcuts"
        title="Handy Windows shortcuts"
        subtitle="Press ? anytime to view all shortcuts for the screen you're on."
        testId="ftue-shortcut-tips"
      >
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(185px, 1fr))', gap: SPACE.s }}>
          {tips.map((tip) => (
            <div key={tip.keys} style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
              <KeyCap text={tip.keys} />
              <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}>
                {tip.label}
              </span>
            </div>
          ))}
        </div>
      </SettingsCardSection>
    </div>
  );
}
