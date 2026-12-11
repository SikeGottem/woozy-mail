// Subscription AI CLIs (Claude Code, ChatGPT Codex, Google Gemini OAuth) picker with live auto-detect, safe argv/copyable Windows login, and zero shell strings.
import React, { useCallback, useEffect, useRef, useState } from 'react';
import { MailButton, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE } from '../../theme/types';
import {
  KitIcon,
  SettingsBadgePill,
  SettingsCardSection,
  VisualPillBar,
} from './SettingsVisualKit';
import {
  copyTextToClipboard,
  hasSafeCliLoginLauncher,
  launchCliLoginSafe,
  openExternalSafe,
  focusMainWindowSafe,
  rpcAIRoutingSet,
  rpcAISubscriptionsDetect,
  rpcAISubscriptionsLogin,
  rpcGeminiOAuthStatus,
  safeGoogleOAuthUrl,
  subscribeDemoV14Store,
  type AISubscriptionDetectResult,
  type AISubscriptionStatusItem,
  type V14DraftWriterChoice,
} from './v14Bridge';

export interface AIWriterPickerProps {
  readonly compact?: boolean;
  readonly onChanged?: () => void;
}

export function AIWriterPicker({
  compact = false,
  onChanged,
}: AIWriterPickerProps): React.ReactElement {
  const ink = useInk();
  const { bridge, updatePreferences, pushToast } = useApp();

  const [data, setData] = useState<AISubscriptionDetectResult | null>(null);
  const [loading, setLoading] = useState(true);
  const [checking, setChecking] = useState(false);
  const [busyProvider, setBusyProvider] = useState<'claude' | 'codex' | 'gemini' | null>(null);
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [cliGuidance, setCliGuidance] = useState<{
    provider: 'claude' | 'codex' | 'gemini';
    installed: boolean;
    command: string;
    installCommand: string;
    executablePath: string | null;
    argv: readonly string[];
    message: string;
  } | null>(null);

  // Active Gemini OAuth polling & unmount teardown (BUG-6)
  const geminiSessionRef = useRef<string | null>(null);
  const geminiAttemptRef = useRef(0);
  const geminiBrowserOpenedRef = useRef<string | null>(null);
  const geminiPollRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const unmountedRef = useRef(false);

  const stopGeminiPoll = useCallback(() => {
    if (geminiPollRef.current !== null) {
      clearTimeout(geminiPollRef.current);
      geminiPollRef.current = null;
    }
  }, []);

  const refresh = useCallback(async () => {
    try {
      const res = await rpcAISubscriptionsDetect(bridge);
      if (!unmountedRef.current) setData(res);
    } catch {
      // Keep last known state
    } finally {
      if (!unmountedRef.current) setLoading(false);
    }
  }, [bridge]);

  useEffect(() => {
    unmountedRef.current = false;
    void refresh();
    const unsubDemo = subscribeDemoV14Store(bridge, () => {
      void refresh();
    });
    const unsubAny = bridge.onAny((n) => {
      const m = n.method as string;
      if (m === 'ai.configChanged' || m === 'ai.geminiOAuthProgress') {
        void refresh();
      }
    });
    return () => {
      unmountedRef.current = true;
      geminiAttemptRef.current += 1;
      stopGeminiPoll();
      unsubDemo();
      unsubAny();
      const sid = geminiSessionRef.current;
      if (sid) {
        geminiSessionRef.current = null;
        void rpcGeminiOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
      }
    };
  }, [bridge, refresh, stopGeminiPoll]);

  const openGeminiAuthUrlOnce = useCallback((sessionId: string, rawUrl?: string | null): boolean => {
    const safeUrl = safeGoogleOAuthUrl(rawUrl);
    if (!safeUrl) return false;
    if (geminiBrowserOpenedRef.current !== sessionId) {
      geminiBrowserOpenedRef.current = sessionId;
      openExternalSafe(safeUrl);
    }
    return true;
  }, []);

  const handleCancelGemini = useCallback(async (): Promise<void> => {
    geminiAttemptRef.current += 1;
    stopGeminiPoll();
    const sid = geminiSessionRef.current;
    geminiSessionRef.current = null;
    setBusyProvider((cur) => (cur === 'gemini' ? null : cur));
    if (sid) {
      await rpcGeminiOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
    }
  }, [bridge, stopGeminiPoll]);

  const pollGemini = useCallback(
    (sessionId: string) => {
      stopGeminiPoll();
      geminiPollRef.current = setTimeout(() => {
        void (async () => {
          if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
          try {
            const st = await rpcGeminiOAuthStatus(bridge, { sessionId });
            if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
            if (st.status === 'completed' || st.status === 'connected') {
              geminiSessionRef.current = null;
              setBusyProvider(null);
              focusMainWindowSafe();
              pushToast({
                text: st.email ? `Signed in to Gemini as ${st.email}` : 'Signed in to Google Gemini',
                tone: 'done',
              });
              await refresh();
              onChanged?.();
              return;
            }
            if (st.status === 'pending' || st.status === 'waitingBrowser' || st.status === 'exchangingToken') {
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
            setBusyProvider(null);
            if (st.status !== 'cancelled' && st.error) {
              pushToast({ text: st.error, tone: 'failed' });
            }
          } catch {
            if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
            geminiSessionRef.current = null;
            setBusyProvider(null);
          }
        })();
      }, 650);
    },
    [bridge, onChanged, openGeminiAuthUrlOnce, pushToast, refresh, stopGeminiPoll]
  );

  const handleSelectDraftWriter = async (next: V14DraftWriterChoice): Promise<void> => {
    try {
      await rpcAIRoutingSet(bridge, { draftWriter: next });
      if (next === 'claudeWhenAvailable' || next === 'onDeviceOnly') {
        void updatePreferences({ draftWriter: next });
      }
      await refresh();
      onChanged?.();
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not update reply subscription.',
        tone: 'failed',
      });
    }
  };

  const handleLogin = async (item: AISubscriptionStatusItem): Promise<void> => {
    if (busyProvider === item.provider) return;
    if (item.provider === 'gemini') {
      geminiAttemptRef.current += 1;
    }
    const myAttempt = geminiAttemptRef.current;
    setBusyProvider(item.provider);
    setCliGuidance(null);
    try {
      const res = await rpcAISubscriptionsLogin(bridge, {
        provider: item.provider,
        selectAsWriter: true,
        enableConnection: true,
      });

      if (res.mode === 'googleOAuth' && res.oauth) {
        if (unmountedRef.current || geminiAttemptRef.current !== myAttempt) {
          if (res.oauth.sessionId) {
            void rpcGeminiOAuthStatus(bridge, { sessionId: res.oauth.sessionId, cancel: true }).catch(() => {});
          }
          return;
        }
        if (res.oauth.status === 'needsClientConfig') {
          setBusyProvider(null);
          pushToast({
            text:
              res.oauth.error ??
              'Import a Google Desktop OAuth JSON in Google Gemini settings first.',
            tone: 'note',
          });
          return;
        }
        if (
          res.oauth.status === 'failed' ||
          res.oauth.status === 'declined' ||
          res.oauth.status === 'timedOut' ||
          res.oauth.status === 'cancelled'
        ) {
          setBusyProvider(null);
          if (res.oauth.status !== 'cancelled') {
            pushToast({
              text: res.oauth.error ?? 'Could not start Google Gemini sign-in.',
              tone: 'failed',
            });
          }
          return;
        }
        const safeUrl = safeGoogleOAuthUrl(res.oauth.authUrl);
        if (safeUrl && res.oauth.sessionId) {
          openGeminiAuthUrlOnce(res.oauth.sessionId, safeUrl);
        } else if (res.oauth.authUrl && res.oauth.sessionId) {
          await rpcGeminiOAuthStatus(bridge, { sessionId: res.oauth.sessionId, cancel: true }).catch(() => {});
          setBusyProvider(null);
          pushToast({
            text: 'Refused untrusted OAuth URL (only https://accounts.google.com is allowed).',
            tone: 'failed',
          });
          return;
        }
        if (res.oauth.sessionId) {
          geminiSessionRef.current = res.oauth.sessionId;
          pollGemini(res.oauth.sessionId);
          return;
        }
        setBusyProvider(null);
        await refresh();
        onChanged?.();
        return;
      }

      // Windows Claude / Codex CLI — never shell strings; offer copyable command or safe argv launcher
      setBusyProvider(null);
      setCliGuidance({
        provider: item.provider,
        installed: res.installed,
        command: res.command || item.signInCommand,
        installCommand: res.installCommand || item.installCommand,
        executablePath: res.executablePath ?? item.executablePath,
        argv: res.argv ?? (item.provider === 'claude' ? ['auth', 'login'] : ['login']),
        message: res.installed
          ? `Run ${res.command || item.signInCommand} in PowerShell or Windows Terminal, then click Re-check.`
          : `${item.cliName} is not installed yet. Install it in PowerShell first, then sign in and click Re-check.`,
      });
      await refresh();
      onChanged?.();
    } catch (err) {
      if (unmountedRef.current || (item.provider === 'gemini' && geminiAttemptRef.current !== myAttempt)) {
        return;
      }
      setBusyProvider(null);
      pushToast({
        text: err instanceof Error ? err.message : `Could not start ${item.displayName} sign-in.`,
        tone: 'failed',
      });
    }
  };

  const handleCopy = (key: string, text: string): void => {
    void copyTextToClipboard(text).then((ok) => {
      if (ok) {
        setCopiedId(key);
        setTimeout(() => setCopiedId((cur) => (cur === key ? null : cur)), 1800);
      }
    });
  };

  const handleRecheck = async (): Promise<void> => {
    setChecking(true);
    try {
      await refresh();
    } finally {
      setChecking(false);
    }
  };

  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const selectedWriter: V14DraftWriterChoice = data?.selectedDraftWriter ?? 'claudeWhenAvailable';
  const subs = data?.subscriptions ?? [];

  const content = (
    <div data-testid="ai-subscriptions-picker" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      {!compact && (
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.s }}>
          <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
            Fallback writer when Routing is set to Automatic:
          </span>
          <VisualPillBar<V14DraftWriterChoice>
            label="Default subscription writer"
            value={selectedWriter}
            options={[
              { value: 'claudeWhenAvailable', label: 'Claude CLI' },
              { value: 'codexWhenAvailable', label: 'Codex CLI' },
              { value: 'geminiWhenAvailable', label: 'Gemini' },
              { value: 'onDeviceOnly', label: 'Direct / Local' },
            ]}
            onChange={(v) => void handleSelectDraftWriter(v)}
          />
        </div>
      )}

      {loading && subs.length === 0 ? (
        <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
          Detecting installed Claude, Codex, and Gemini sign-ins…
        </span>
      ) : (
        <div
          style={{
            display: 'grid',
            gridTemplateColumns: compact ? '1fr' : 'repeat(auto-fit, minmax(210px, 1fr))',
            gap: SPACE.s,
          }}
        >
          {subs.map((item) => {
            const connected = item.status === 'connected';
            const signedOut = item.status === 'signedOut';
            const isBusy = busyProvider === item.provider;

            return (
              <div
                key={item.provider}
                data-testid={`ai-sub-card-${item.provider}`}
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.xs + 2,
                  padding: SPACE.m,
                  borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
                  backgroundColor: rgbaToCss(ink.paper),
                  border: item.selected
                    ? `1.5px solid ${rgbaToCss(ink.accent)}`
                    : `1px solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.xs }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                    <KitIcon
                      name={item.provider === 'gemini' ? 'sparkles' : 'terminal'}
                      size={14}
                      color={rgbaToCss(connected ? ink.accentText : ink.secondary)}
                    />
                    <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                      {item.displayName}
                    </span>
                  </div>
                  <SettingsBadgePill
                    label={connected ? 'Connected' : signedOut ? 'Signed out' : 'Not installed'}
                    tone={connected ? 'green' : signedOut ? 'amber' : 'neutral'}
                  />
                </div>

                <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  {item.detail ? `${item.subscriptionLabel} · ${item.detail}` : item.modelTierSummary}
                </span>

                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, marginTop: 'auto', paddingTop: 4, flexWrap: 'wrap' }}>
                  {item.provider === 'gemini' ? (
                    <>
                      <MailButton
                        title={isBusy ? 'Waiting for Google…' : connected ? 'Reconnect Google' : 'Continue with Google'}
                        size="compact"
                        busy={isBusy}
                        disabled={isBusy}
                        onClick={() => void handleLogin(item)}
                      />
                      {isBusy && (
                        <TextButton
                          title="Cancel"
                          tone="quiet"
                          onClick={() => void handleCancelGemini()}
                        />
                      )}
                    </>
                  ) : (
                    <TextButton
                      title={
                        isBusy
                          ? 'Starting…'
                          : item.status === 'notInstalled'
                            ? 'Install & sign in'
                            : connected
                              ? 'Sign-in command'
                              : 'Sign in'
                      }
                      tone="accent"
                      onClick={() => void handleLogin(item)}
                    />
                  )}
                  <TextButton
                    title={copiedId === `cmd-${item.provider}` ? 'Copied' : 'Copy CLI'}
                    tone="quiet"
                    onClick={() =>
                      handleCopy(
                        `cmd-${item.provider}`,
                        item.status === 'notInstalled' ? item.installCommand : item.signInCommand
                      )
                    }
                  />
                </div>
              </div>
            );
          })}
        </div>
      )}

      {cliGuidance && (
        <div
          data-testid="ai-cli-guidance"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.xs + 2,
            padding: SPACE.m,
            borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
            backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.14 : 0.08)),
            border: `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.3))}`,
          }}
        >
          <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}>
            {cliGuidance.message}
          </span>
          {!cliGuidance.installed && (
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
              <code
                style={{
                  flex: 1,
                  minWidth: 160,
                  fontFamily: 'var(--font-mono)',
                  fontSize: 12,
                  padding: '5px 8px',
                  borderRadius: 6,
                  backgroundColor: rgbaToCss(ink.paper),
                  color: rgbaToCss(ink.primary),
                  userSelect: 'text',
                }}
              >
                {cliGuidance.installCommand}
              </code>
              <TextButton
                title={copiedId === 'guidance-install' ? 'Copied' : 'Copy install'}
                tone="accent"
                onClick={() => handleCopy('guidance-install', cliGuidance.installCommand)}
              />
            </div>
          )}
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
            <code
              style={{
                flex: 1,
                minWidth: 160,
                fontFamily: 'var(--font-mono)',
                fontSize: 12,
                padding: '5px 8px',
                borderRadius: 6,
                backgroundColor: rgbaToCss(ink.paper),
                color: rgbaToCss(ink.primary),
                userSelect: 'text',
              }}
            >
              {cliGuidance.command}
            </code>
            <TextButton
              title={copiedId === 'guidance-signin' ? 'Copied' : 'Copy sign-in'}
              tone="accent"
              onClick={() => handleCopy('guidance-signin', cliGuidance.command)}
            />
            {cliGuidance.installed && cliGuidance.executablePath && hasSafeCliLoginLauncher() && (
              <MailButton
                title="Launch Sign-In"
                size="compact"
                onClick={() => {
                  void launchCliLoginSafe(cliGuidance.executablePath!, cliGuidance.argv).then((r) => {
                    if (!r.ok && r.error) pushToast({ text: r.error, tone: 'note' });
                  });
                }}
              />
            )}
          </div>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
            <TextButton
              title={checking ? 'Checking…' : 'Re-check status'}
              tone="accent"
              busy={checking}
              onClick={() => void handleRecheck()}
            />
            <TextButton title="Dismiss" tone="quiet" onClick={() => setCliGuidance(null)} />
          </div>
        </div>
      )}
    </div>
  );

  if (compact) return content;

  return (
    <SettingsCardSection
      icon="terminal"
      title="AI Subscriptions & CLI Logins"
      subtitle="Use your existing Claude Pro, ChatGPT Plus, or Google account without paying separate API bills. CLI tools run directly with zero shell strings and zero tool access."
      trailing={
        <TextButton
          title={checking ? 'Checking…' : 'Re-check'}
          tone="quiet"
          busy={checking}
          onClick={() => void handleRecheck()}
        />
      }
    >
      {content}
    </SettingsCardSection>
  );
}
