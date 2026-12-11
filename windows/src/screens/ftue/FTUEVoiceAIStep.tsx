// FTUE Step 3 (index 2: AI & Your Voice) — Windows AI Quick-Connect presets (Jev System 1, Groq Free, Continue with Google for Gemini, Claude/Codex/Gemini CLI subscriptions, OpenAI, Anthropic, Ollama/LM Studio, or Skip) + Writing Voice, Tone Chips, Voice Matching & Live Reply Preview.
import React, { useCallback, useEffect, useRef, useState } from 'react';
import { LineField, MailButton, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { composite, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE } from '../../theme/types';
import { AIWriterPicker } from '../settings/AIWriterPicker';
import {
  defaultCasualSignOffForName,
  defaultFormalSignOffForName,
  normalizeSignOffForSave,
  signOffToSingleLine,
  WritingLiveReplyPreview,
} from '../settings/SettingsTabs';
import {
  KitIcon,
  SettingsBadgePill,
  SettingsCardSection,
  VisualToggleRow,
  type KitIconName,
} from '../settings/SettingsVisualKit';
import {
  applyDemoV14Preferences,
  openExternalSafe,
  focusMainWindowSafe,
  readV14Preferences,
  rpcAIConnectionsList,
  rpcAIConnectionsSave,
  rpcAIConnectionsTest,
  rpcAIRoutingSet,
  rpcAISubscriptionsDetect,
  rpcGeminiOAuthStatus,
  rpcGeminiStartOAuth,
  safeGoogleOAuthUrl,
  validateAIBaseUrl,
  WRITING_TONE_STARTERS,
  type AIProviderKind,
  type WritingTonePreset,
  type WritingToneStarter,
} from '../settings/v14Bridge';

type QuickAIPresetId =
  | 'gemini'
  | 'groq'
  | 'jev'
  | 'cli'
  | 'openAI'
  | 'anthropic'
  | 'local'
  | 'skip';

interface QuickPresetTile {
  readonly id: QuickAIPresetId;
  readonly title: string;
  readonly badge: string;
  readonly tagline: string;
  readonly icon: KitIconName;
}

const QUICK_AI_TILES: readonly QuickPresetTile[] = [
  {
    id: 'gemini',
    title: 'Google Gemini',
    badge: 'Google login',
    tagline: 'Continue with Google · 1M context · scanner + writer',
    icon: 'sparkles',
  },
  {
    id: 'groq',
    title: 'Groq Free',
    badge: 'Free · ~150ms',
    tagline: 'Ultra-fast Llama 3.1 8B sorter + 70B writer',
    icon: 'zap',
  },
  {
    id: 'jev',
    title: 'Jev System 1',
    badge: '$0.04/1M · Sorter only',
    tagline: 'Calibrated TypeSafe System 1 inbox sorter',
    icon: 'sliders',
  },
  {
    id: 'cli',
    title: 'Claude / Codex / Gemini CLI',
    badge: 'Subscriptions',
    tagline: 'Use your existing Pro / Plus CLI login',
    icon: 'terminal',
  },
  {
    id: 'openAI',
    title: 'OpenAI',
    badge: 'API key',
    tagline: 'GPT-4.1 nano scanner & mini writer',
    icon: 'cpu',
  },
  {
    id: 'anthropic',
    title: 'Anthropic API',
    badge: 'API key',
    tagline: 'Direct Claude Haiku & Sonnet on Windows',
    icon: 'wand',
  },
  {
    id: 'local',
    title: 'Ollama / LM Studio',
    badge: '$0 Local',
    tagline: '100% private localhost models (11434 / 1234)',
    icon: 'hardDrive',
  },
  {
    id: 'skip',
    title: 'Skip AI for now',
    badge: 'Plain mail',
    tagline: 'Calm plain mail client — set up AI anytime',
    icon: 'shieldCheck',
  },
];

export interface FTUEVoiceAIStepProps {
  readonly fullName: string;
  readonly casualSignOff: string;
  readonly formalSignOff: string;
  readonly selectedToneId: WritingTonePreset;
  readonly validationNotice?: string | null;
  readonly onFullNameChange: (val: string) => void;
  readonly onCasualSignOffChange: (val: string) => void;
  readonly onFormalSignOffChange: (val: string) => void;
  readonly onSelectTone: (starter: WritingToneStarter) => void;
  readonly onAiConfigured?: () => void;
}

export function FTUEVoiceAIStep({
  fullName,
  casualSignOff,
  formalSignOff,
  selectedToneId,
  validationNotice,
  onFullNameChange,
  onCasualSignOffChange,
  onFormalSignOffChange,
  onSelectTone,
  onAiConfigured,
}: FTUEVoiceAIStepProps): React.ReactElement {
  const ink = useInk();
  const { bridge, preferences, updatePreferences, pushToast } = useApp();
  const v14Prefs = readV14Preferences(bridge, preferences);

  const [activePreset, setActivePreset] = useState<QuickAIPresetId>('gemini');
  const [apiKeyInput, setApiKeyInput] = useState('');
  const [localRuntime, setLocalRuntime] = useState<'ollama' | 'lm-studio'>('ollama');
  const [busy, setBusy] = useState(false);
  const [geminiWaiting, setGeminiWaiting] = useState(false);
  const [geminiAuthUrl, setGeminiAuthUrl] = useState<string | null>(null);
  const [connectedAiNames, setConnectedAiNames] = useState<string[]>([]);
  const [aiStatus, setAiStatus] = useState<{ ok: boolean; text: string } | null>(null);
  const [voiceMatching, setVoiceMatching] = useState(v14Prefs.sentMailVoiceMatching);

  // Sync local voiceMatching toggle if preferences update externally
  useEffect(() => {
    setVoiceMatching(v14Prefs.sentMailVoiceMatching);
  }, [v14Prefs.sentMailVoiceMatching]);

  // Query currently connected AI providers & CLI subscriptions cleanly when visiting Step 3 (FTUE-09)
  const refreshConnectedAi = useCallback(async () => {
    try {
      const [list, subs] = await Promise.all([
        rpcAIConnectionsList(bridge),
        rpcAISubscriptionsDetect(bridge).catch(() => null),
      ]);
      const names = [
        ...list.connections.filter((c) => c.enabled).map((c) => c.name),
        ...(subs?.subscriptions ?? [])
          .filter((s) => s.status === 'connected')
          .map((s) => s.displayName),
      ];
      setConnectedAiNames(Array.from(new Set(names)));
    } catch {
      // Ignore refresh failures
    }
  }, [bridge]);

  useEffect(() => {
    void refreshConnectedAi();
  }, [refreshConnectedAi]);

  // Gemini OAuth session cleanup (BUG-6)
  const geminiSessionRef = useRef<string | null>(null);
  const geminiAttemptRef = useRef(0);
  const geminiBrowserOpenedRef = useRef<string | null>(null);
  const geminiTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const unmountedRef = useRef(false);

  const cancelActiveGeminiOAuth = useCallback(
    (showCancelledStatus: boolean) => {
      geminiAttemptRef.current += 1;
      if (geminiTimerRef.current !== null) {
        clearTimeout(geminiTimerRef.current);
        geminiTimerRef.current = null;
      }
      const sid = geminiSessionRef.current;
      geminiSessionRef.current = null;
      setBusy(false);
      setGeminiWaiting(false);
      setGeminiAuthUrl(null);
      if (showCancelledStatus) {
        setAiStatus({ ok: false, text: 'Stopped. Nothing was added.' });
      }
      if (sid) {
        void rpcGeminiOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
      }
    },
    [bridge]
  );

  const openGeminiAuthUrlOnce = useCallback((sessionId: string, rawUrl?: string | null): boolean => {
    const safe = safeGoogleOAuthUrl(rawUrl);
    if (!safe) return false;
    setGeminiAuthUrl(safe);
    if (geminiBrowserOpenedRef.current !== sessionId) {
      geminiBrowserOpenedRef.current = sessionId;
      openExternalSafe(safe);
    }
    return true;
  }, []);

  useEffect(() => {
    unmountedRef.current = false;
    return () => {
      unmountedRef.current = true;
      geminiAttemptRef.current += 1;
      setApiKeyInput('');
      if (geminiTimerRef.current !== null) clearTimeout(geminiTimerRef.current);
      const sid = geminiSessionRef.current;
      if (sid) {
        geminiSessionRef.current = null;
        void rpcGeminiOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
      }
    };
  }, [bridge]);

  const pollGemini = useCallback(
    (sessionId: string) => {
      if (geminiTimerRef.current !== null) clearTimeout(geminiTimerRef.current);
      geminiTimerRef.current = setTimeout(() => {
        void (async () => {
          if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
          try {
            const st = await rpcGeminiOAuthStatus(bridge, { sessionId });
            if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
            if (st.status === 'completed' || st.status === 'connected') {
              geminiSessionRef.current = null;
              setBusy(false);
              setGeminiWaiting(false);
              setGeminiAuthUrl(null);
              setAiStatus({
                ok: true,
                text: `Connected Google Gemini (${st.email ?? 'Google account'}) for fast scanning & reply writing.`,
              });
              focusMainWindowSafe();
              void refreshConnectedAi();
              onAiConfigured?.();
              return;
            }
            if (st.status === 'waitingBrowser' || st.status === 'pending' || st.status === 'exchangingToken') {
              if (st.authUrl) {
                openGeminiAuthUrlOnce(sessionId, st.authUrl);
              }
              if (st.status === 'exchangingToken') {
                focusMainWindowSafe();
              }
              pollGemini(sessionId);
              return;
            }
            geminiSessionRef.current = null;
            setBusy(false);
            setGeminiWaiting(false);
            setGeminiAuthUrl(null);
            setAiStatus({ ok: false, text: st.error ?? 'Google sign-in did not complete.' });
          } catch (err) {
            if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
            geminiSessionRef.current = null;
            setBusy(false);
            setGeminiWaiting(false);
            setGeminiAuthUrl(null);
            setAiStatus({
              ok: false,
              text: err instanceof Error ? err.message : 'Google Gemini sign-in failed.',
            });
          }
        })();
      }, 650);
    },
    [bridge, onAiConfigured, openGeminiAuthUrlOnce, refreshConnectedAi]
  );

  const handleGeminiOAuth = async (): Promise<void> => {
    if (busy) return;
    geminiAttemptRef.current += 1;
    const myAttempt = geminiAttemptRef.current;
    setBusy(true);
    setGeminiWaiting(false);
    setGeminiAuthUrl(null);
    setAiStatus(null);
    try {
      const start = await rpcGeminiStartOAuth(bridge, { enableConnection: true });
      if (unmountedRef.current || geminiAttemptRef.current !== myAttempt) {
        if (start.sessionId) {
          void rpcGeminiOAuthStatus(bridge, { sessionId: start.sessionId, cancel: true }).catch(() => {});
        }
        return;
      }
      if (start.status === 'needsClientConfig') {
        setBusy(false);
        setAiStatus({
          ok: false,
          text:
            start.error ??
            'Google OAuth client JSON not bundled in this local build — you can import it in Settings → AI Connections.',
        });
        return;
      }
      if (
        start.status === 'failed' ||
        start.status === 'declined' ||
        start.status === 'timedOut' ||
        start.status === 'cancelled' ||
        !start.sessionId
      ) {
        setBusy(false);
        setAiStatus({
          ok: false,
          text:
            start.status === 'cancelled'
              ? 'Stopped. Nothing was added.'
              : (start.error ?? 'Could not start Google Gemini OAuth.'),
        });
        return;
      }
      const safe = safeGoogleOAuthUrl(start.authUrl);
      if (safe) {
        openGeminiAuthUrlOnce(start.sessionId, safe);
      } else if (start.authUrl) {
        await rpcGeminiOAuthStatus(bridge, { sessionId: start.sessionId, cancel: true }).catch(() => {});
        setBusy(false);
        setAiStatus({
          ok: false,
          text: 'Refused untrusted OAuth URL (only https://accounts.google.com is allowed).',
        });
        return;
      }
      geminiSessionRef.current = start.sessionId;
      setGeminiWaiting(true);
      setAiStatus({ ok: true, text: 'Finish signing in to Google in your browser…' });
      pollGemini(start.sessionId);
    } catch (err) {
      if (unmountedRef.current || geminiAttemptRef.current !== myAttempt) return;
      setBusy(false);
      setGeminiWaiting(false);
      setGeminiAuthUrl(null);
      setAiStatus({
        ok: false,
        text: err instanceof Error ? err.message : 'Could not start Google Gemini OAuth.',
      });
    }
  };

  const handleSaveApiKeyPreset = async (kind: Extract<AIProviderKind, 'groq' | 'jev' | 'openAI' | 'anthropic'>): Promise<void> => {
    const key = apiKeyInput.trim();
    if (!key) {
      setAiStatus({ ok: false, text: 'Paste an API key first (stored only in Windows Credential Manager).' });
      return;
    }
    setBusy(true);
    setAiStatus(null);
    try {
      // Save key in Windows Credential Manager with enabled: false until test succeeds (FTUE-09).
      await rpcAIConnectionsSave(bridge, {
        id: kind,
        kind,
        enabled: false,
        apiKey: key,
      });
      setApiKeyInput(''); // SECURITY.md: wipe transient key immediately!
      const test = await rpcAIConnectionsTest(bridge, { id: kind, kind });
      if (test.ok) {
        await rpcAIConnectionsSave(bridge, {
          id: kind,
          kind,
          enabled: true,
        });
        await rpcAIRoutingSet(bridge, {
          scanner: kind,
          ...(kind !== 'jev' ? { writer: kind } : {}),
        });
        setAiStatus({
          ok: true,
          text: `Connected ${kind.toUpperCase()} in ${test.latencyMs ?? 120} ms${kind === 'jev' ? ' (assigned as Fast Scanner — pair a writer anytime)' : ' (Scanner + Writer ready)'}.`,
        });
        void refreshConnectedAi();
        onAiConfigured?.();
      } else {
        setAiStatus({ ok: false, text: test.error ?? 'Connection test failed.' });
        void refreshConnectedAi();
        onAiConfigured?.();
      }
    } catch (err) {
      setAiStatus({
        ok: false,
        text: err instanceof Error ? err.message : 'Could not save AI provider.',
      });
    } finally {
      setBusy(false);
    }
  };

  const handleConnectLocal = async (): Promise<void> => {
    const isLm = localRuntime === 'lm-studio';
    const baseUrl = isLm ? 'http://127.0.0.1:1234/v1' : 'http://127.0.0.1:11434/v1';
    const check = validateAIBaseUrl(baseUrl);
    if (!check.ok) return;
    setBusy(true);
    setAiStatus(null);
    try {
      const id = isLm ? 'lm-studio' : 'ollama';
      await rpcAIConnectionsSave(bridge, {
        id,
        kind: isLm ? 'lm-studio' : 'ollama',
        baseUrl,
        enabled: false,
      });
      const test = await rpcAIConnectionsTest(bridge, {
        id,
        kind: isLm ? 'customOpenAI' : 'ollama',
        baseUrl,
      });
      if (test.ok) {
        await rpcAIConnectionsSave(bridge, {
          id,
          kind: isLm ? 'lm-studio' : 'ollama',
          baseUrl,
          enabled: true,
        });
        await rpcAIRoutingSet(bridge, { scanner: id, writer: id });
        setAiStatus({
          ok: true,
          text: `Connected ${isLm ? 'LM Studio' : 'Ollama'} locally in ${test.latencyMs ?? 90} ms ($0 Local).`,
        });
        void refreshConnectedAi();
        onAiConfigured?.();
      } else {
        setAiStatus({
          ok: false,
          text: test.error ?? 'Could not reach local server. Start Ollama or LM Studio and test again.',
        });
        void refreshConnectedAi();
        onAiConfigured?.();
      }
    } catch (err) {
      setAiStatus({
        ok: false,
        text: err instanceof Error ? err.message : 'Could not test local AI server.',
      });
    } finally {
      setBusy(false);
    }
  };

  const handleToggleVoiceMatching = async (checked: boolean): Promise<void> => {
    setVoiceMatching(checked);
    applyDemoV14Preferences(bridge, { sentMailVoiceMatching: checked });
    try {
      await updatePreferences({ sentMailVoiceMatching: checked });
      void rpcAIRoutingSet(bridge, { sentMailVoiceMatching: checked }).catch(() => {});
    } catch {
      pushToast({ text: 'Could not update voice matching.', tone: 'failed' });
    }
  };

  const activeStarter =
    WRITING_TONE_STARTERS.find((t) => t.id === selectedToneId) ?? WRITING_TONE_STARTERS[0];
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  return (
    <div data-testid="ftue-step-content-voice" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      {/* Band A: Windows AI Quick-Connect */}
      <SettingsCardSection
        icon="ai"
        title="Step A · Set up AI (one-click presets)"
        subtitle="Pick a free cloud model, ultra-cheap Jev sorter, CLI subscription, or $0 local model on Windows."
        trailing={
          connectedAiNames.length > 0 ? (
            <SettingsBadgePill
              label={`Connected: ${connectedAiNames.slice(0, 2).join(', ')}`}
              icon="checkCircle"
              tone="green"
            />
          ) : undefined
        }
      >
        <div
          data-testid="ftue-ai-presets"
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fill, minmax(150px, 1fr))',
            gap: SPACE.xs + 2,
          }}
        >
          {QUICK_AI_TILES.map((tile) => {
            const selected = activePreset === tile.id;
            return (
              <button
                key={tile.id}
                type="button"
                data-testid={`ftue-ai-preset-${tile.id}`}
                aria-pressed={selected}
                onClick={() => {
                  if (tile.id !== activePreset) {
                    cancelActiveGeminiOAuth(false);
                  }
                  setActivePreset(tile.id);
                  setApiKeyInput('');
                  setAiStatus(null);
                }}
                className="woozy-focusable"
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'flex-start',
                  gap: 4,
                  padding: SPACE.s,
                  borderRadius: ink.style.squareShapes ? 0 : 8,
                  backgroundColor: selected
                    ? rgbaToCss(composite(withAlpha(ink.accent, ink.isDark ? 0.18 : 0.09), ink.paper))
                    : rgbaToCss(ink.paper),
                  border: selected
                    ? `1.75px solid ${rgbaToCss(ink.accent)}`
                    : `1px solid ${rgbaToCss(ink.rule)}`,
                  cursor: 'pointer',
                  textAlign: 'left',
                }}
              >
                <div style={{ display: 'flex', alignItems: 'flex-start', gap: 5 }}>
                  <span style={{ display: 'inline-flex', paddingTop: 1.5, flexShrink: 0 }}>
                    <KitIcon name={tile.icon} size={13} color={rgbaToCss(selected ? ink.accentText : ink.primary)} />
                  </span>
                  <span style={{ fontFamily: noteSemi.fontFamily, fontSize: 12, fontWeight: 600, lineHeight: 1.3, color: rgbaToCss(ink.primary) }}>
                    {tile.title}
                  </span>
                </div>
                <SettingsBadgePill
                  label={tile.badge}
                  tone={tile.id === 'jev' ? 'amber' : selected ? 'accent' : 'neutral'}
                />
                <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: 10.5, lineHeight: 1.3, color: rgbaToCss(ink.secondary) }}>
                  {tile.tagline}
                </span>
              </button>
            );
          })}
        </div>

        {/* Inline Action Area for Chosen Preset */}
        <div
          style={{
            padding: SPACE.m,
            borderRadius: ink.style.squareShapes ? 0 : 8,
            backgroundColor: rgbaToCss(ink.paper),
            border: `1px solid ${rgbaToCss(ink.rule)}`,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.s,
          }}
        >
          {activePreset === 'gemini' && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.s }}>
                <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  Sign in with your Google account to enable Gemini 2.5 Flash-Lite (scanner) &amp; Flash (writer).
                </span>
                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
                  <MailButton
                    data-testid="ftue-gemini-oauth-btn"
                    title={busy ? 'Waiting for Google…' : 'Continue with Google for Gemini'}
                    size="compact"
                    busy={busy}
                    disabled={busy}
                    onClick={() => void handleGeminiOAuth()}
                  />
                  {(busy || geminiWaiting) && (
                    <TextButton
                      data-testid="ftue-gemini-cancel-btn"
                      title="Cancel"
                      tone="quiet"
                      onClick={() => cancelActiveGeminiOAuth(true)}
                    />
                  )}
                </div>
              </div>
              {(busy || geminiWaiting) && geminiAuthUrl && (
                <div>
                  <TextButton
                    data-testid="ftue-gemini-reopen-btn"
                    title="Browser didn't open? Open Google sign-in"
                    tone="accent"
                    leaves
                    onClick={() => openExternalSafe(geminiAuthUrl)}
                  />
                </div>
              )}
            </div>
          )}

          {(activePreset === 'groq' ||
            activePreset === 'jev' ||
            activePreset === 'openAI' ||
            activePreset === 'anthropic') && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                {activePreset === 'jev'
                  ? 'Jev System 1 ($0.04/1M) connects as your Fast Scanner only. Keys live in Windows Credential Manager.'
                  : 'Paste your API key — saved exclusively in Windows Credential Manager (never plaintext files).'}
              </span>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
                <input
                  data-testid="ftue-ai-apikey-input"
                  type="password"
                  autoComplete="new-password"
                  aria-label="Provider API key"
                  value={apiKeyInput}
                  onChange={(e) => setApiKeyInput(e.target.value)}
                  onKeyDown={(e) => {
                    if (
                      e.key === 'Enter' &&
                      !e.nativeEvent.isComposing &&
                      e.keyCode !== 229 &&
                      !busy &&
                      apiKeyInput.trim()
                    ) {
                      e.preventDefault();
                      e.stopPropagation();
                      void handleSaveApiKeyPreset(activePreset);
                    }
                  }}
                  placeholder={`Paste ${activePreset.toUpperCase()} API key…`}
                  style={{
                    flex: 1,
                    minWidth: 180,
                    padding: '6px 10px',
                    borderRadius: ink.style.squareShapes ? 0 : 6,
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    backgroundColor: rgbaToCss(ink.wash),
                    color: rgbaToCss(ink.primary),
                    fontFamily: 'var(--font-mono)',
                    fontSize: 12,
                  }}
                />
                <MailButton
                  title={busy ? 'Testing…' : 'Save & Test'}
                  size="compact"
                  busy={busy}
                  disabled={!apiKeyInput.trim() || busy}
                  onClick={() => void handleSaveApiKeyPreset(activePreset)}
                />
              </div>
            </div>
          )}

          {activePreset === 'cli' && (
            <AIWriterPicker
              compact
              onChanged={() => {
                void refreshConnectedAi();
                onAiConfigured?.();
              }}
            />
          )}

          {activePreset === 'local' && (
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.s }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                <TextButton
                  title="Ollama (127.0.0.1:11434)"
                  tone={localRuntime === 'ollama' ? 'accent' : 'quiet'}
                  onClick={() => setLocalRuntime('ollama')}
                />
                <TextButton
                  title="LM Studio (127.0.0.1:1234)"
                  tone={localRuntime === 'lm-studio' ? 'accent' : 'quiet'}
                  onClick={() => setLocalRuntime('lm-studio')}
                />
              </div>
              <MailButton
                title={busy ? 'Testing…' : `Connect ${localRuntime === 'ollama' ? 'Ollama' : 'LM Studio'}`}
                size="compact"
                busy={busy}
                onClick={() => void handleConnectLocal()}
              />
            </div>
          )}

          {activePreset === 'skip' && (
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
              No problem — Woozy Mail works great as a calm plain mail client. You can connect any AI provider later in Settings → AI Connections.
            </span>
          )}

          {aiStatus && (
            <span
              data-testid="ftue-ai-status"
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                color: rgbaToCss(aiStatus.ok ? ink.green : ink.red),
              }}
            >
              {aiStatus.text}
            </span>
          )}
        </div>
      </SettingsCardSection>

      {/* Band B: Writing Voice, Tone Chips, Voice Matching & Live Preview */}
      <SettingsCardSection
        icon="writing"
        title="Step B · Your writing voice & tone"
        subtitle="Set how drafts sign off and sound — live preview updates as you type."
        trailing={
          selectedToneId === 'custom' ? (
            <SettingsBadgePill label="Custom style preserved" tone="accent" />
          ) : undefined
        }
      >
        {validationNotice && (
          <div
            role="alert"
            data-testid="ftue-voice-validation"
            style={{
              padding: `${SPACE.xs + 2}px ${SPACE.m}px`,
              borderRadius: ink.style.squareShapes ? 0 : 8,
              backgroundColor: rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.18 : 0.14)),
              border: `1px solid ${rgbaToCss(withAlpha(ink.amber, 0.4))}`,
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: rgbaToCss(ink.primary),
            }}
          >
            {validationNotice}
          </div>
        )}
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(175px, 1fr))', gap: SPACE.m }}>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
              Full name
            </label>
            <LineField
              label="Full name"
              value={fullName}
              onChange={onFullNameChange}
              placeholder="Alex Chen"
            />
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
              Casual sign-off
            </label>
            <LineField
              label="Casual sign-off"
              value={casualSignOff}
              onChange={onCasualSignOffChange}
              placeholder={defaultCasualSignOffForName(fullName || 'Alex')}
            />
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
              Formal sign-off
            </label>
            <LineField
              label="Formal sign-off"
              value={formalSignOff}
              onChange={onFormalSignOffChange}
              placeholder={defaultFormalSignOffForName(fullName || 'Alex Chen')}
            />
          </div>
        </div>

        <div
          role="radiogroup"
          aria-label="Onboarding tone chips"
          style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.xs + 2 }}
        >
          {WRITING_TONE_STARTERS.map((starter) => {
            const active = selectedToneId === starter.id;
            return (
              <button
                key={starter.id}
                type="button"
                role="radio"
                aria-checked={active}
                onClick={() => onSelectTone(starter)}
                className="woozy-focusable"
                style={{
                  padding: '5px 11px',
                  borderRadius: ink.style.squareShapes ? 0 : 9999,
                  border: active
                    ? `1.5px solid ${rgbaToCss(ink.accent)}`
                    : `1px solid ${rgbaToCss(ink.rule)}`,
                  backgroundColor: active
                    ? rgbaToCss(composite(withAlpha(ink.accent, ink.isDark ? 0.2 : 0.11), ink.paper))
                    : rgbaToCss(ink.paper),
                  color: rgbaToCss(active ? ink.accentText : ink.primary),
                  fontSize: 12,
                  fontWeight: active ? 600 : 500,
                  cursor: 'pointer',
                }}
              >
                {starter.title}
              </button>
            );
          })}
        </div>

        <VisualToggleRow
          icon="userCheck"
          title="Sent-mail voice matching"
          switchTitle="Enable sent-mail voice matching in onboarding"
          subtitle="Learns your natural phrasing from a few recent sent replies locally."
          checked={voiceMatching}
          onChange={(c) => void handleToggleVoiceMatching(c)}
        />

        <WritingLiveReplyPreview
          fullName={fullName}
          casualSignOff={signOffToSingleLine(normalizeSignOffForSave(casualSignOff))}
          formalSignOff={signOffToSingleLine(normalizeSignOffForSave(formalSignOff))}
          toneStarter={activeStarter}
        />
      </SettingsCardSection>
    </div>
  );
}
