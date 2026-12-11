// Multi-Provider AI Connections & Two-Role Routing studio (Fast Scanner vs Reasoning Writer, 8+1 providers incl. Jev System 1, Groq Free, Google Gemini OAuth, OpenAI, Anthropic, OpenRouter, Ollama, LM Studio, Custom Proxy, Live Test & Health Banner).
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { LineField, MailButton, MenuWord, SwitchToggle, TextButton, type MenuOption } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { composite, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE } from '../../theme/types';
import { AIWriterPicker } from './AIWriterPicker';
import {
  KitIcon,
  SettingsBadgePill,
  SettingsCardSection,
  VisualCardDivider,
  type KitIconName,
} from './SettingsVisualKit';
import {
  AI_PROVIDER_CATALOG,
  openExternalSafe,
  focusMainWindowSafe,
  rpcAIConnectionsDelete,
  rpcAIConnectionsList,
  rpcAIConnectionsSave,
  rpcAIConnectionsTest,
  rpcAIHealthDismiss,
  rpcAIHealthGet,
  rpcAIRoutingSet,
  rpcGeminiOAuthStatus,
  rpcGeminiSignOut,
  rpcGeminiStartOAuth,
  rpcGmailImportOAuthClient,
  safeGoogleOAuthUrl,
  subscribeDemoV14Store,
  validateAIBaseUrl,
  type AIConnection,
  type AIConnectionsListResult,
  type AIHealthAlert,
  type AIHealthGetResult,
  type AIProviderKind,
} from './v14Bridge';

function providerIcon(kind: AIProviderKind, id?: string): KitIconName {
  if (id === 'lm-studio') return 'hardDrive';
  switch (kind) {
    case 'gemini':
      return 'sparkles';
    case 'groq':
      return 'zap';
    case 'jev':
      return 'sliders';
    case 'openAI':
      return 'cpu';
    case 'anthropic':
      return 'wand';
    case 'openRouter':
      return 'globe';
    case 'ollama':
      return 'hardDrive';
    case 'customOpenAI':
      return 'monitor';
  }
}

export interface SettingsAIConnectionsCardProps {
  readonly onHealthOrConfigChanged?: () => void;
}

export function SettingsAIConnectionsCard({
  onHealthOrConfigChanged,
}: SettingsAIConnectionsCardProps = {}): React.ReactElement {
  const ink = useInk();
  const { bridge, pushToast } = useApp();

  const [listData, setListData] = useState<AIConnectionsListResult | null>(null);
  const [healthData, setHealthData] = useState<AIHealthGetResult | null>(null);
  const [selectedId, setSelectedId] = useState<string>('groq');

  // Inline editor form state (API key stays strictly transient in React state — NEVER localStorage!)
  const [nameDraft, setNameDraft] = useState('');
  const [enabledDraft, setEnabledDraft] = useState(true);
  const [baseUrlDraft, setBaseUrlDraft] = useState('');
  const [scannerModelDraft, setScannerModelDraft] = useState('');
  const [writerModelDraft, setWriterModelDraft] = useState('');
  const [apiKeyDraft, setApiKeyDraft] = useState('');
  const [showApiKey, setShowApiKey] = useState(false);
  const [showGeminiKeyFallback, setShowGeminiKeyFallback] = useState(false);

  const [saving, setSaving] = useState(false);
  const [testing, setTesting] = useState(false);
  const [testOutcome, setTestOutcome] = useState<{
    ok: boolean;
    text: string;
  } | null>(null);
  const [editorError, setEditorError] = useState<string | null>(null);

  // Google Gemini OAuth state + strict unmount cancellation (BUG-6)
  const [geminiOAuthPhase, setGeminiOAuthPhase] = useState<
    'idle' | 'waiting' | 'exchanging' | 'needsClientConfig' | 'error'
  >('idle');
  const [geminiAuthUrl, setGeminiAuthUrl] = useState<string | null>(null);
  const [geminiOAuthMessage, setGeminiOAuthMessage] = useState<string | null>(null);
  const [geminiImportError, setGeminiImportError] = useState(false);
  const geminiSessionRef = useRef<string | null>(null);
  const geminiAttemptRef = useRef(0);
  const geminiBrowserOpenedRef = useRef<string | null>(null);
  const geminiPollRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const clientFileInputRef = useRef<HTMLInputElement | null>(null);
  const unmountedRef = useRef(false);

  const stopGeminiPoll = useCallback(() => {
    if (geminiPollRef.current !== null) {
      clearTimeout(geminiPollRef.current);
      geminiPollRef.current = null;
    }
  }, []);

  const openGeminiAuthUrlOnce = useCallback((sessionId: string, rawUrl?: string | null): boolean => {
    const verified = safeGoogleOAuthUrl(rawUrl);
    if (!verified) return false;
    setGeminiAuthUrl(verified);
    if (geminiBrowserOpenedRef.current !== sessionId) {
      geminiBrowserOpenedRef.current = sessionId;
      openExternalSafe(verified);
    }
    return true;
  }, []);

  const loadAll = useCallback(async () => {
    try {
      const [listRes, healthRes] = await Promise.all([
        rpcAIConnectionsList(bridge),
        rpcAIHealthGet(bridge),
      ]);
      if (unmountedRef.current) return;
      setListData(listRes);
      setHealthData(healthRes);
    } catch {
      // Keep prior state
    }
  }, [bridge]);

  useEffect(() => {
    unmountedRef.current = false;
    void loadAll();
    const unsubDemo = subscribeDemoV14Store(bridge, () => {
      void loadAll();
    });
    const unsubAny = bridge.onAny((n) => {
      const m = n.method as string;
      if (m === 'ai.configChanged' || m === 'ai.healthChanged' || m === 'ai.geminiOAuthProgress') {
        if (m === 'ai.geminiOAuthProgress' && n.params) {
          const p = n.params as {
            sessionId?: string;
            stage?: string;
            authUrl?: string | null;
            error?: string | null;
          };
          if (geminiSessionRef.current && p.sessionId && p.sessionId === geminiSessionRef.current) {
            if (p.authUrl) {
              openGeminiAuthUrlOnce(geminiSessionRef.current, p.authUrl);
            }
            if (p.stage === 'exchangingToken') {
              setGeminiOAuthPhase('exchanging');
              focusMainWindowSafe();
            }
            if (p.stage === 'failed' && p.error) {
              stopGeminiPoll();
              geminiSessionRef.current = null;
              setGeminiOAuthPhase('error');
              setGeminiOAuthMessage(p.error);
            }
          }
        }
        void loadAll();
      }
    });
    return () => {
      unmountedRef.current = true;
      geminiAttemptRef.current += 1;
      setApiKeyDraft('');
      stopGeminiPoll();
      unsubDemo();
      unsubAny();
      const sid = geminiSessionRef.current;
      if (sid) {
        geminiSessionRef.current = null;
        void rpcGeminiOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
      }
    };
  }, [bridge, loadAll, openGeminiAuthUrlOnce, stopGeminiPoll]);

  // Merge built-in 8 slots + dedicated LM Studio preset card (8+1 grid)
  const providerCards = useMemo<AIConnection[]>(() => {
    const existing = listData?.connections ?? [];
    const byId = new Map<string, AIConnection>(existing.map((c) => [c.id, c]));

    const cards: AIConnection[] = [];
    for (const meta of AI_PROVIDER_CATALOG) {
      const found = byId.get(meta.id);
      if (found) {
        cards.push(found);
      } else {
        cards.push({
          id: meta.id,
          kind: meta.kind,
          name: meta.name,
          tagline: meta.tagline,
          costBadge: meta.costBadge,
          privacyBadge: meta.privacyBadge,
          symbolName: meta.symbolName,
          supportsWriting: meta.supportsWriting,
          requiresApiKey: meta.requiresApiKey,
          isLocalLoopbackDefault: meta.isLocalLoopbackDefault,
          baseUrl: meta.id === 'lm-studio' ? meta.defaultBaseUrl : '',
          defaultBaseUrl: meta.defaultBaseUrl,
          effectiveBaseUrl: meta.defaultBaseUrl,
          scannerModel: meta.defaultScannerModel,
          writerModel: meta.defaultWriterModel,
          enabled: false,
          hasApiKey: false,
          googleOAuthEmail: meta.kind === 'gemini' ? (listData?.geminiOAuth.email ?? null) : null,
          isScanner: false,
          isWriter: false,
          health: healthData?.states[meta.id] ?? {
            state: 'unknown',
            latencyMs: null,
            message: null,
            updatedAt: null,
          },
          suggestedModels: meta.suggestedModels,
        });
      }
    }
    // Include any additional user-created custom connections
    for (const conn of existing) {
      if (!cards.some((c) => c.id === conn.id)) {
        cards.push(conn);
      }
    }
    return cards;
  }, [listData, healthData]);

  const activeCard = useMemo(
    () => providerCards.find((c) => c.id === selectedId) ?? providerCards[0],
    [providerCards, selectedId]
  );

  // Sync editor inputs when user selects a different provider card (always wiping transient API key!)
  useEffect(() => {
    if (!activeCard) return;
    setNameDraft(activeCard.name);
    setEnabledDraft(activeCard.enabled);
    setBaseUrlDraft(activeCard.baseUrl || activeCard.defaultBaseUrl);
    setScannerModelDraft(activeCard.scannerModel);
    setWriterModelDraft(activeCard.writerModel);
    setApiKeyDraft('');
    setShowApiKey(false);
    setEditorError(null);
    setTestOutcome(null);
  }, [activeCard?.id]);

  const urlValidation = useMemo(
    () => validateAIBaseUrl(baseUrlDraft || activeCard?.defaultBaseUrl || ''),
    [baseUrlDraft, activeCard?.defaultBaseUrl]
  );

  const enabledConnections = useMemo(
    () => (listData?.connections ?? []).filter((c) => c.enabled),
    [listData]
  );

  // CRITICAL: Jev (`supportsWriting: false`) is strictly excluded from Reasoning Writer role options!
  const writerCapableConnections = useMemo(
    () => enabledConnections.filter((c) => c.supportsWriting),
    [enabledConnections]
  );

  const scannerOptions = useMemo<MenuOption[]>(() => {
    const opts: MenuOption[] = [{ value: 'automatic', label: 'Automatic (Built-in / Heuristic)' }];
    for (const c of enabledConnections) {
      opts.push({
        value: c.id,
        label: `${c.name} · ${c.scannerModel}`,
        tail: ` (${c.costBadge})`,
      });
    }
    return opts;
  }, [enabledConnections]);

  const writerOptions = useMemo<MenuOption[]>(() => {
    const opts: MenuOption[] = [{ value: 'automatic', label: 'Automatic (Subscription / Default)' }];
    for (const c of writerCapableConnections) {
      opts.push({
        value: c.id,
        label: `${c.name} · ${c.writerModel}`,
        tail: ` (${c.costBadge})`,
      });
    }
    return opts;
  }, [writerCapableConnections]);

  const currentScannerValue =
    listData?.routing.scanner.kind === 'connection'
      ? listData.routing.scanner.connectionId
      : 'automatic';
  const currentWriterValue =
    listData?.routing.writer.kind === 'connection'
      ? listData.routing.writer.connectionId
      : 'automatic';

  const handleSetScanner = async (val: string): Promise<void> => {
    try {
      await rpcAIRoutingSet(bridge, { scanner: val === 'automatic' ? 'automatic' : val });
      await loadAll();
      onHealthOrConfigChanged?.();
      pushToast({ text: 'Fast scanner updated', tone: 'done' });
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not update scanner role.',
        tone: 'failed',
      });
    }
  };

  const handleSetWriter = async (val: string): Promise<void> => {
    try {
      await rpcAIRoutingSet(bridge, { writer: val === 'automatic' ? 'automatic' : val });
      await loadAll();
      onHealthOrConfigChanged?.();
      pushToast({ text: 'Reply writer updated', tone: 'done' });
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not update writer role.',
        tone: 'failed',
      });
    }
  };

  const handleSave = async (andTest = false): Promise<void> => {
    if (!activeCard) return;
    setEditorError(null);
    setTestOutcome(null);

    const check = validateAIBaseUrl(baseUrlDraft || activeCard.defaultBaseUrl);
    if (!check.ok) {
      setEditorError(check.error ?? 'Invalid base URL.');
      return;
    }

    const keyToSend = apiKeyDraft.trim();
    const isLmStudio = activeCard.id === 'lm-studio';
    const normalizedUrl = check.normalized ?? activeCard.defaultBaseUrl;
    const resolvedScanner = scannerModelDraft.trim() || activeCard.scannerModel;
    const resolvedWriter = activeCard.supportsWriting
      ? writerModelDraft.trim() || activeCard.writerModel
      : resolvedScanner;

    setSaving(true);
    try {
      if (andTest) {
        // Test unsaved candidate parameters BEFORE persisting keys or enabling the connection.
        setTesting(true);
        try {
          const testRes = await rpcAIConnectionsTest(bridge, {
            id: activeCard.id,
            kind: activeCard.kind,
            baseUrl: normalizedUrl,
            scannerModel: resolvedScanner,
            writerModel: resolvedWriter,
            ...(keyToSend ? { apiKey: keyToSend } : {}),
            recordHealth: true,
          });
          if (!testRes.ok) {
            await loadAll();
            onHealthOrConfigChanged?.();
            setTestOutcome({
              ok: false,
              text: testRes.error ?? 'Connection test failed.',
            });
            return;
          }
          await rpcAIConnectionsSave(bridge, {
            id: activeCard.id,
            kind: isLmStudio ? 'lm-studio' : activeCard.kind,
            name: nameDraft.trim() || activeCard.name,
            baseUrl: normalizedUrl,
            scannerModel: resolvedScanner,
            writerModel: resolvedWriter,
            enabled: true,
            ...(keyToSend ? { apiKey: keyToSend } : {}),
          });
          setEnabledDraft(true);
          // SECURITY.md: wipe transient API key from React state immediately after handing to bridge!
          setApiKeyDraft('');
          await loadAll();
          onHealthOrConfigChanged?.();
          const ms = testRes.latencyMs !== null ? ` in ${testRes.latencyMs} ms` : '';
          setTestOutcome({
            ok: true,
            text: `Connected${ms} · ${testRes.model}${testRes.reply ? ` (${testRes.reply})` : ''}`,
          });
        } finally {
          setTesting(false);
        }
        return;
      }

      await rpcAIConnectionsSave(bridge, {
        id: activeCard.id,
        kind: isLmStudio ? 'lm-studio' : activeCard.kind,
        name: nameDraft.trim() || activeCard.name,
        baseUrl: normalizedUrl,
        scannerModel: resolvedScanner,
        writerModel: resolvedWriter,
        enabled: enabledDraft,
        ...(keyToSend ? { apiKey: keyToSend } : {}),
      });
      // SECURITY.md: wipe transient API key from React state immediately after handing to bridge!
      setApiKeyDraft('');
      await loadAll();
      onHealthOrConfigChanged?.();
      pushToast({ text: `Saved ${nameDraft.trim() || activeCard.name}`, tone: 'done' });
    } catch (err) {
      setEditorError(err instanceof Error ? err.message : 'Could not save AI connection.');
    } finally {
      setSaving(false);
    }
  };

  const handleRetestAlertedProvider = async (): Promise<void> => {
    const alert = healthData?.activeAlert;
    if (!alert) return;
    const targetCard =
      (alert.id ? providerCards.find((c) => c.id.toLowerCase() === alert.id?.toLowerCase()) : undefined) ??
      providerCards.find((c) => c.name.toLowerCase() === alert.providerName.toLowerCase());
    if (!targetCard) return;
    setSelectedId(targetCard.id);
    setTesting(true);
    setTestOutcome(null);
    setEditorError(null);
    try {
      const testRes = await rpcAIConnectionsTest(bridge, {
        id: targetCard.id,
        kind: targetCard.kind,
        baseUrl: targetCard.effectiveBaseUrl,
        scannerModel: targetCard.scannerModel,
        writerModel: targetCard.writerModel,
        recordHealth: true,
      });
      await loadAll();
      onHealthOrConfigChanged?.();
      if (testRes.ok) {
        const ms = testRes.latencyMs !== null ? ` in ${testRes.latencyMs} ms` : '';
        setTestOutcome({
          ok: true,
          text: `Connected${ms} · ${testRes.model}${testRes.reply ? ` (${testRes.reply})` : ''}`,
        });
      } else {
        setTestOutcome({
          ok: false,
          text: testRes.error ?? 'Connection test failed.',
        });
      }
    } catch (err) {
      setEditorError(err instanceof Error ? err.message : 'Could not test AI connection.');
    } finally {
      setTesting(false);
    }
  };

  const handleClearStoredKey = async (): Promise<void> => {
    if (!activeCard) return;
    setSaving(true);
    try {
      await rpcAIConnectionsSave(bridge, {
        id: activeCard.id,
        kind: activeCard.id === 'lm-studio' ? 'lm-studio' : activeCard.kind,
        clearApiKey: true,
      });
      setApiKeyDraft('');
      await loadAll();
      pushToast({ text: `Cleared saved key for ${activeCard.name} from Credential Manager`, tone: 'done' });
    } catch (err) {
      setEditorError(err instanceof Error ? err.message : 'Could not clear saved API key.');
    } finally {
      setSaving(false);
    }
  };

  const handleRemoveConnection = async (): Promise<void> => {
    if (!activeCard) return;
    setSaving(true);
    try {
      await rpcAIConnectionsDelete(bridge, activeCard.id, true);
      setApiKeyDraft('');
      setTestOutcome(null);
      await loadAll();
      onHealthOrConfigChanged?.();
      pushToast({ text: `Reset ${activeCard.name}`, tone: 'done' });
    } catch (err) {
      setEditorError(err instanceof Error ? err.message : 'Could not remove AI connection.');
    } finally {
      setSaving(false);
    }
  };

  // Google Gemini Native OAuth PKCE flow
  const pollGeminiOAuth = useCallback(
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
              setGeminiOAuthPhase('idle');
              setGeminiAuthUrl(null);
              setGeminiImportError(false);
              setGeminiOAuthMessage(
                st.email ? `Connected Google Gemini as ${st.email}.` : 'Connected Google Gemini.'
              );
              focusMainWindowSafe();
              await loadAll();
              onHealthOrConfigChanged?.();
              return;
            }
            if (st.status === 'waitingBrowser' || st.status === 'pending' || st.status === 'exchangingToken') {
              if (st.authUrl) {
                openGeminiAuthUrlOnce(sessionId, st.authUrl);
              }
              if (st.status === 'exchangingToken') {
                setGeminiOAuthPhase('exchanging');
                focusMainWindowSafe();
              }
              pollGeminiOAuth(sessionId);
              return;
            }
            geminiSessionRef.current = null;
            setGeminiAuthUrl(null);
            if (st.status === 'needsClientConfig') {
              setGeminiOAuthPhase('needsClientConfig');
              setGeminiImportError(false);
              setGeminiOAuthMessage(st.error ?? 'Import a Google Desktop OAuth JSON file once.');
            } else if (st.status === 'cancelled') {
              setGeminiOAuthPhase('idle');
              setGeminiOAuthMessage('Sign-in cancelled.');
            } else {
              setGeminiOAuthPhase('error');
              setGeminiOAuthMessage(st.error ?? 'Google sign-in did not complete.');
            }
          } catch (err) {
            if (unmountedRef.current || geminiSessionRef.current !== sessionId) return;
            geminiSessionRef.current = null;
            setGeminiAuthUrl(null);
            setGeminiOAuthPhase('error');
            setGeminiOAuthMessage(err instanceof Error ? err.message : 'Google Gemini OAuth failed.');
          }
        })();
      }, 650);
    },
    [bridge, loadAll, onHealthOrConfigChanged, openGeminiAuthUrlOnce, stopGeminiPoll]
  );

  const handleStartGeminiOAuth = async (): Promise<void> => {
    if (geminiOAuthPhase === 'waiting' || geminiOAuthPhase === 'exchanging') return;
    geminiAttemptRef.current += 1;
    const myAttempt = geminiAttemptRef.current;
    setSelectedId('gemini');
    setGeminiOAuthPhase('waiting');
    setGeminiImportError(false);
    setGeminiOAuthMessage('Opening Google sign-in in your browser…');
    setGeminiAuthUrl(null);
    try {
      const res = await rpcGeminiStartOAuth(bridge, { enableConnection: true });
      if (unmountedRef.current || geminiAttemptRef.current !== myAttempt) {
        if (res.sessionId) {
          void rpcGeminiOAuthStatus(bridge, { sessionId: res.sessionId, cancel: true }).catch(() => {});
        }
        return;
      }
      if (res.status === 'needsClientConfig') {
        setGeminiOAuthPhase('needsClientConfig');
        setGeminiImportError(false);
        setGeminiOAuthMessage(
          res.error ??
            'This local build needs a Google Cloud Desktop OAuth client JSON once before signing in.'
        );
        return;
      }
      if (
        res.status === 'failed' ||
        res.status === 'declined' ||
        res.status === 'timedOut' ||
        res.status === 'cancelled' ||
        !res.sessionId
      ) {
        setGeminiOAuthPhase(res.status === 'cancelled' ? 'idle' : 'error');
        setGeminiOAuthMessage(
          res.status === 'cancelled'
            ? 'Sign-in cancelled.'
            : (res.error ?? 'Could not start Google Gemini sign-in.')
        );
        return;
      }
      const verifiedUrl = safeGoogleOAuthUrl(res.authUrl);
      if (verifiedUrl) {
        openGeminiAuthUrlOnce(res.sessionId, verifiedUrl);
      } else if (res.authUrl) {
        // Reject untrusted non-accounts.google.com redirect!
        await rpcGeminiOAuthStatus(bridge, { sessionId: res.sessionId, cancel: true }).catch(() => {});
        setGeminiOAuthPhase('error');
        setGeminiOAuthMessage('Refused untrusted OAuth URL (only https://accounts.google.com is allowed).');
        return;
      }
      geminiSessionRef.current = res.sessionId;
      setGeminiOAuthMessage('Finish signing in to Google in your browser, then return here.');
      pollGeminiOAuth(res.sessionId);
    } catch (err) {
      if (unmountedRef.current || geminiAttemptRef.current !== myAttempt) return;
      setGeminiOAuthPhase('error');
      setGeminiOAuthMessage(err instanceof Error ? err.message : 'Could not start Google sign-in.');
    }
  };

  const handleCancelGeminiOAuth = async (): Promise<void> => {
    geminiAttemptRef.current += 1;
    stopGeminiPoll();
    const sid = geminiSessionRef.current;
    geminiSessionRef.current = null;
    setGeminiOAuthPhase('idle');
    setGeminiAuthUrl(null);
    setGeminiOAuthMessage('Sign-in cancelled.');
    if (sid) {
      await rpcGeminiOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
    }
  };

  const handleSignOutGemini = async (): Promise<void> => {
    await rpcGeminiSignOut(bridge);
    setGeminiOAuthMessage('Signed out of Google Gemini.');
    await loadAll();
    onHealthOrConfigChanged?.();
  };

  const handleImportGoogleClientJson = async (
    e: React.ChangeEvent<HTMLInputElement>
  ): Promise<void> => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const jsonText = await file.text();
      await rpcGmailImportOAuthClient(bridge, jsonText);
      setGeminiImportError(false);
      setGeminiOAuthPhase('idle');
      setGeminiOAuthMessage('Imported Google OAuth client. You can now click Continue with Google.');
      await loadAll();
    } catch (err) {
      // Keep importer visible so user can select a valid Desktop app OAuth JSON immediately.
      setGeminiImportError(true);
      setGeminiOAuthPhase('needsClientConfig');
      setGeminiOAuthMessage(err instanceof Error ? err.message : 'Invalid Google OAuth client JSON.');
    }
  };

  const handleDismissHealthAlert = async (): Promise<void> => {
    await rpcAIHealthDismiss(bridge, healthData?.activeAlert?.id ?? undefined);
    await loadAll();
    onHealthOrConfigChanged?.();
  };

  const activeAlert: AIHealthAlert | null = healthData?.activeAlert ?? null;
  const brokenCount = healthData?.brokenCount ?? 0;
  const enabledCount = enabledConnections.length;
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const geminiEmail = listData?.geminiOAuth.email ?? null;

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      {/* Live AI Health Alert Banner */}
      {activeAlert && (
        <div
          data-testid="ai-health-alert-banner"
          role="alert"
          style={{
            display: 'flex',
            alignItems: 'flex-start',
            gap: SPACE.s,
            padding: SPACE.m,
            borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 8),
            backgroundColor: rgbaToCss(
              withAlpha(activeAlert.fellBackToOnDevice ? ink.amber : ink.red, ink.isDark ? 0.2 : 0.12)
            ),
            border: `1px solid ${rgbaToCss(
              withAlpha(activeAlert.fellBackToOnDevice ? ink.amber : ink.red, 0.45)
            )}`,
          }}
        >
          <KitIcon
            name="alert"
            size={15}
            color={rgbaToCss(activeAlert.fellBackToOnDevice ? ink.amber : ink.red)}
          />
          <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
            <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
              AI connection needs attention · {activeAlert.providerName}
            </span>
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
              {activeAlert.summary}
            </span>
          </div>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
            <TextButton
              title="Test again"
              tone="accent"
              onClick={() => void handleRetestAlertedProvider()}
            />
            <TextButton
              title="Dismiss"
              tone="quiet"
              onClick={() => void handleDismissHealthAlert()}
            />
          </div>
        </div>
      )}

      {/* Two-Role Routing Card */}
      <SettingsCardSection
        icon="ai"
        title="Two-Role AI Routing"
        subtitle="Pair an ultra-fast, free or $0.04/1M sorter for inbox triage & labels with a strong reasoning model for reply drafts and briefs."
        trailing={
          brokenCount > 0 ? (
            <SettingsBadgePill
              label={brokenCount === 1 ? '1 issue' : `${brokenCount} issues`}
              icon="alert"
              tone="amber"
            />
          ) : (
            <SettingsBadgePill
              label={enabledCount === 0 ? 'Built-in' : `${enabledCount} ready`}
              icon={enabledCount > 0 ? 'checkCircle' : 'sparkles'}
              tone={enabledCount > 0 ? 'green' : 'neutral'}
            />
          )
        }
        testId="ai-two-role-routing"
      >
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: SPACE.m }}>
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xs + 2,
              padding: SPACE.m,
              minWidth: 0,
              borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: 6, minWidth: 0 }}>
              <KitIcon name="zap" size={13} color={rgbaToCss(ink.accentText)} />
              <span
                style={{
                  fontFamily: noteSemi.fontFamily,
                  fontSize: noteSemi.fontSizePx,
                  fontWeight: 600,
                  color: rgbaToCss(ink.primary),
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                }}
              >
                Fast Scanner · Triage
              </span>
            </div>
            <MenuWord
              label="Fast Scanner role"
              value={currentScannerValue}
              options={scannerOptions}
              onChange={(v) => void handleSetScanner(v)}
              truncate
            />
            <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, lineHeight: 1.4, color: rgbaToCss(ink.secondary) }}>
              Runs once per incoming thread for Smart Auto-Sort, promo fold &amp; brief summaries.
            </span>
          </div>

          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xs + 2,
              padding: SPACE.m,
              minWidth: 0,
              borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: 6, minWidth: 0 }}>
              <KitIcon name="wand" size={13} color={rgbaToCss(ink.accentText)} />
              <span
                style={{
                  fontFamily: noteSemi.fontFamily,
                  fontSize: noteSemi.fontSizePx,
                  fontWeight: 600,
                  color: rgbaToCss(ink.primary),
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                }}
              >
                Reasoning Writer · Drafts
              </span>
            </div>
            <MenuWord
              label="Reasoning Writer role"
              value={currentWriterValue}
              options={writerOptions}
              onChange={(v) => void handleSetWriter(v)}
              truncate
            />
            <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, lineHeight: 1.4, color: rgbaToCss(ink.secondary) }}>
              Drafts replies in your voice with cross-thread context. Sorter-only models (Jev) are excluded.
            </span>
          </div>
        </div>

        {/* One-Click Presets Strip */}
        <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
          <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary), marginRight: 2 }}>
            Quick presets:
          </span>
          {(
            [
              { label: 'Groq Free (~150ms)', onClick: () => setSelectedId('groq') },
              { label: 'Google Gemini OAuth', onClick: () => void handleStartGeminiOAuth() },
              { label: 'Jev System 1 ($0.04/1M)', onClick: () => setSelectedId('jev') },
              { label: 'Ollama ($0 Local)', onClick: () => setSelectedId('ollama') },
              { label: 'LM Studio ($0 Local)', onClick: () => setSelectedId('lm-studio') },
            ] as const
          ).map((preset) => (
            <button
              key={preset.label}
              type="button"
              onClick={preset.onClick}
              className="woozy-focusable woozy-pressable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                padding: '3px 9px',
                borderRadius: ink.style.squareShapes ? 0 : 9999,
                border: `1px solid ${rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.35 : 0.24))}`,
                backgroundColor: rgbaToCss(ink.paper),
                color: rgbaToCss(ink.accentText),
                fontFamily: tinyTypo.fontFamily,
                fontSize: 11.5,
                fontWeight: 500,
                cursor: 'pointer',
                whiteSpace: 'nowrap',
              }}
            >
              {preset.label}
            </button>
          ))}
        </div>
      </SettingsCardSection>

      {/* 8+1 Visual Provider Cards Grid + Inline Connection Editor */}
      <SettingsCardSection
        icon="cpu"
        title="Direct & Local AI Providers"
        subtitle="API keys are stored exclusively in Windows Credential Manager — never in plaintext JSON, browser storage, or logs."
      >
        <div
          data-testid="ai-provider-grid"
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fill, minmax(175px, 1fr))',
            gap: SPACE.s,
          }}
        >
          {providerCards.map((card) => {
            const selected = card.id === activeCard?.id;
            const healthy = card.health.state === 'healthy';
            const broken = card.health.state === 'broken';
            const statusColor = broken
              ? ink.red
              : healthy && card.enabled
                ? ink.green
                : card.enabled
                  ? ink.accent
                  : ink.secondary;

            return (
              <button
                key={card.id}
                type="button"
                data-testid={`ai-provider-card-${card.id}`}
                aria-pressed={selected}
                onClick={() => setSelectedId(card.id)}
                className="woozy-focusable"
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'flex-start',
                  gap: 5,
                  padding: SPACE.s + 2,
                  borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
                  backgroundColor: selected
                    ? rgbaToCss(composite(withAlpha(ink.accent, ink.isDark ? 0.16 : 0.08), ink.paper))
                    : rgbaToCss(ink.paper),
                  border: selected
                    ? `1.75px solid ${rgbaToCss(ink.accent)}`
                    : `1px solid ${rgbaToCss(ink.rule)}`,
                  cursor: 'pointer',
                  textAlign: 'left',
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', width: '100%', gap: 6 }}>
                  <KitIcon
                    name={providerIcon(card.kind, card.id)}
                    size={14}
                    color={rgbaToCss(selected ? ink.accentText : ink.primary)}
                  />
                  <span
                    style={{
                      flex: 1,
                      minWidth: 0,
                      fontFamily: noteSemi.fontFamily,
                      fontSize: 12.5,
                      fontWeight: 600,
                      color: rgbaToCss(ink.primary),
                      whiteSpace: 'nowrap',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                    }}
                  >
                    {card.name}
                  </span>
                  <span
                    aria-label={broken ? 'Broken' : healthy ? 'Healthy' : card.enabled ? 'Enabled' : 'Disabled'}
                    style={{
                      width: 7,
                      height: 7,
                      borderRadius: '9999px',
                      backgroundColor: rgbaToCss(statusColor),
                      opacity: card.enabled || broken ? 1 : 0.35,
                      flexShrink: 0,
                    }}
                  />
                </div>
                <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: 11, lineHeight: 1.3, color: rgbaToCss(ink.secondary) }}>
                  {card.tagline}
                </span>
                <div style={{ display: 'flex', alignItems: 'center', gap: 4, flexWrap: 'wrap', marginTop: 'auto', paddingTop: 2 }}>
                  <SettingsBadgePill label={card.costBadge} tone={card.enabled ? 'accent' : 'neutral'} />
                  {!card.supportsWriting && <SettingsBadgePill label="Sorter only" tone="amber" />}
                  {card.isScanner && <SettingsBadgePill label="Scanner" tone="green" />}
                  {card.isWriter && <SettingsBadgePill label="Writer" tone="green" />}
                </div>
              </button>
            );
          })}
        </div>

        {/* Inline Editor for Selected Provider */}
        {activeCard && (
          <>
            <VisualCardDivider />
            <div
              data-testid="ai-connection-editor"
              style={{
                display: 'flex',
                flexDirection: 'column',
                gap: SPACE.m,
                padding: SPACE.m,
                borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
                backgroundColor: rgbaToCss(ink.paper),
                border: `1px solid ${rgbaToCss(ink.rule)}`,
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.m, flexWrap: 'wrap' }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                  <KitIcon name={providerIcon(activeCard.kind, activeCard.id)} size={16} color={rgbaToCss(ink.accentText)} />
                  <span style={{ fontFamily: noteSemi.fontFamily, fontSize: 14, fontWeight: 700, color: rgbaToCss(ink.primary) }}>
                    {activeCard.name}
                  </span>
                  {activeCard.health.state === 'healthy' && activeCard.health.latencyMs !== null && (
                    <SettingsBadgePill label={`${activeCard.health.latencyMs} ms`} icon="checkCircle" tone="green" />
                  )}
                  {!activeCard.supportsWriting && (
                    <SettingsBadgePill label="Sorter only" tone="amber" />
                  )}
                </div>
                <SwitchToggle
                  title={`Enable ${activeCard.name}`}
                  checked={enabledDraft}
                  onChange={setEnabledDraft}
                />
              </div>

              {/* Gemini Dual Auth Mode: Primary Native Google OAuth + Secondary API Key */}
              {activeCard.kind === 'gemini' && (
                <div
                  data-testid="gemini-oauth-section"
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: SPACE.s,
                    padding: SPACE.m,
                    borderRadius: ink.style.squareShapes ? 0 : 8,
                    backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * 0.85)),
                    border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.s }}>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
                      <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                        {geminiEmail ? `Signed in with Google (${geminiEmail})` : 'Continue with Google for Gemini'}
                      </span>
                      <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                        Native PKCE OAuth — tokens stored in Windows Credential Manager. No API key required.
                      </span>
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                      {geminiOAuthPhase === 'waiting' || geminiOAuthPhase === 'exchanging' ? (
                        <>
                          <MailButton
                            title={geminiOAuthPhase === 'exchanging' ? 'Connecting…' : 'Waiting for Google…'}
                            size="compact"
                            busy
                            onClick={() => {}}
                          />
                          <TextButton
                            title="Cancel"
                            tone="quiet"
                            onClick={() => void handleCancelGeminiOAuth()}
                          />
                        </>
                      ) : (
                        <>
                          <MailButton
                            title={geminiEmail ? 'Switch Google account' : 'Continue with Google'}
                            size="compact"
                            onClick={() => void handleStartGeminiOAuth()}
                            data-testid="gemini-google-oauth-btn"
                          />
                          {geminiEmail && (
                            <TextButton
                              title="Sign out"
                              tone="quiet"
                              onClick={() => void handleSignOutGemini()}
                            />
                          )}
                        </>
                      )}
                    </div>
                  </div>

                  {geminiAuthUrl && geminiOAuthPhase === 'waiting' && (
                    <div>
                      <TextButton
                        title="Browser didn't open? Open accounts.google.com"
                        tone="accent"
                        leaves
                        onClick={() => openExternalSafe(geminiAuthUrl)}
                      />
                    </div>
                  )}

                  {geminiOAuthPhase === 'needsClientConfig' && (
                    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
                      <MailButton
                        title="Import Google OAuth JSON…"
                        size="compact"
                        onClick={() => clientFileInputRef.current?.click()}
                      />
                      <input
                        ref={clientFileInputRef}
                        type="file"
                        accept=".json,application/json"
                        aria-label="Import Google OAuth client JSON for Gemini"
                        onChange={(e) => void handleImportGoogleClientJson(e)}
                        style={{ display: 'none' }}
                      />
                    </div>
                  )}

                  {geminiOAuthMessage && (
                    <span
                      style={{
                        fontFamily: tinyTypo.fontFamily,
                        fontSize: tinyTypo.fontSizePx,
                        color: rgbaToCss(
                          geminiOAuthPhase === 'error' || geminiImportError ? ink.red : ink.secondary
                        ),
                      }}
                    >
                      {geminiOAuthMessage}
                    </span>
                  )}

                  <div>
                    <TextButton
                      title={showGeminiKeyFallback ? 'Hide Gemini API key option' : 'Or use a Gemini API key instead'}
                      tone="quiet"
                      onClick={() => setShowGeminiKeyFallback((v) => !v)}
                    />
                  </div>
                </div>
              )}

              {/* Display Name & Base URL */}
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: SPACE.m }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                  <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
                    Connection name
                  </label>
                  <LineField
                    label="Connection name"
                    value={nameDraft}
                    onChange={setNameDraft}
                    placeholder={activeCard.name}
                  />
                </div>
                <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                  <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
                    Endpoint Base URL
                  </label>
                  <LineField
                    label="Endpoint Base URL"
                    value={baseUrlDraft}
                    onChange={setBaseUrlDraft}
                    placeholder={activeCard.defaultBaseUrl}
                    bad={!urlValidation.ok}
                  />
                  {!urlValidation.ok && urlValidation.error && (
                    <span
                      data-testid="ai-baseurl-error"
                      role="alert"
                      style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.red) }}
                    >
                      {urlValidation.error}
                    </span>
                  )}
                </div>
              </div>

              {/* Password-masked API Key field (shown for API key providers, optional local, or Gemini fallback) */}
              {(activeCard.kind !== 'gemini' || showGeminiKeyFallback) && (
                <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.s, flexWrap: 'wrap' }}>
                    <label
                      htmlFor="ai-api-key-input"
                      style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}
                    >
                      API Key {activeCard.requiresApiKey ? '' : '(optional for localhost)'}
                    </label>
                    {activeCard.hasApiKey && (
                      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                        <SettingsBadgePill
                          label="Saved in Windows Credential Manager"
                          icon="key"
                          tone="green"
                        />
                        <TextButton
                          title="Clear saved key"
                          tone="quiet"
                          onClick={() => void handleClearStoredKey()}
                        />
                      </div>
                    )}
                  </div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                    <input
                      id="ai-api-key-input"
                      data-testid="ai-api-key-input"
                      type={showApiKey ? 'text' : 'password'}
                      autoComplete="new-password"
                      spellCheck={false}
                      aria-label={`API key for ${activeCard.name}`}
                      value={apiKeyDraft}
                      onChange={(e) => setApiKeyDraft(e.target.value)}
                      placeholder={
                        activeCard.hasApiKey
                          ? '•••••••• (leave blank to keep stored key)'
                          : activeCard.requiresApiKey
                            ? 'Paste API key (stored in Windows Credential Manager)'
                            : 'Optional bearer token'
                      }
                      style={{
                        flex: 1,
                        minWidth: 0,
                        padding: '6px 10px',
                        borderRadius: ink.style.squareShapes ? 0 : 6,
                        border: `1px solid ${rgbaToCss(ink.rule)}`,
                        backgroundColor: rgbaToCss(ink.wash),
                        color: rgbaToCss(ink.primary),
                        fontFamily: 'var(--font-mono)',
                        fontSize: 12.5,
                      }}
                    />
                    {apiKeyDraft.length > 0 && (
                      <TextButton
                        title={showApiKey ? 'Hide' : 'Show'}
                        tone="quiet"
                        onClick={() => setShowApiKey((v) => !v)}
                      />
                    )}
                  </div>
                </div>
              )}

              {/* Model Pickers + Suggested Chips */}
              <div style={{ display: 'grid', gridTemplateColumns: activeCard.supportsWriting ? 'repeat(auto-fit, minmax(220px, 1fr))' : '1fr', gap: SPACE.m }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                  <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
                    Scanner model (fast triage & labels)
                  </label>
                  <LineField
                    label="Scanner model"
                    value={scannerModelDraft}
                    onChange={setScannerModelDraft}
                    placeholder={activeCard.scannerModel}
                  />
                  <div style={{ display: 'flex', gap: 5, flexWrap: 'wrap' }}>
                    {activeCard.suggestedModels.map((m) => (
                      <button
                        key={`scan-${m.id}`}
                        type="button"
                        onClick={() => setScannerModelDraft(m.id)}
                        className="woozy-focusable"
                        style={{
                          padding: '3px 8px',
                          borderRadius: ink.style.squareShapes ? 0 : 9999,
                          border: `1px solid ${rgbaToCss(scannerModelDraft === m.id ? ink.accent : ink.rule)}`,
                          backgroundColor:
                            scannerModelDraft === m.id
                              ? rgbaToCss(withAlpha(ink.accent, 0.14))
                              : 'transparent',
                          color: rgbaToCss(scannerModelDraft === m.id ? ink.accentText : ink.secondary),
                          fontSize: 11,
                          cursor: 'pointer',
                        }}
                      >
                        {m.label}
                      </button>
                    ))}
                  </div>
                </div>

                {activeCard.supportsWriting ? (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                    <label style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
                      Writer model (replies & compose)
                    </label>
                    <LineField
                      label="Writer model"
                      value={writerModelDraft}
                      onChange={setWriterModelDraft}
                      placeholder={activeCard.writerModel}
                    />
                    <div style={{ display: 'flex', gap: 5, flexWrap: 'wrap' }}>
                      {activeCard.suggestedModels.map((m) => (
                        <button
                          key={`write-${m.id}`}
                          type="button"
                          onClick={() => setWriterModelDraft(m.id)}
                          className="woozy-focusable"
                          style={{
                            padding: '3px 8px',
                            borderRadius: ink.style.squareShapes ? 0 : 9999,
                            border: `1px solid ${rgbaToCss(writerModelDraft === m.id ? ink.accent : ink.rule)}`,
                            backgroundColor:
                              writerModelDraft === m.id
                                ? rgbaToCss(withAlpha(ink.accent, 0.14))
                                : 'transparent',
                            color: rgbaToCss(writerModelDraft === m.id ? ink.accentText : ink.secondary),
                            fontSize: 11,
                            cursor: 'pointer',
                          }}
                        >
                          {m.label}
                        </button>
                      ))}
                    </div>
                  </div>
                ) : (
                  <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                    Jev System 1 is a calibrated inbox sorter only — pair it with Google Gemini, Groq, OpenAI, Anthropic, or Ollama for reply drafting.
                  </span>
                )}
              </div>

              {/* Actions */}
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap', paddingTop: 4 }}>
                <MailButton
                  title={testing ? 'Testing…' : 'Save & Test'}
                  size="compact"
                  busy={saving || testing}
                  disabled={!urlValidation.ok || saving || testing}
                  onClick={() => void handleSave(true)}
                />
                <TextButton
                  title={saving ? 'Saving…' : 'Save'}
                  tone="accent"
                  disabled={!urlValidation.ok || saving || testing}
                  onClick={() => void handleSave(false)}
                />
                {activeCard.enabled && (
                  <TextButton
                    title={activeCard.isScanner ? 'Active Scanner' : 'Use as Scanner'}
                    tone="quiet"
                    disabled={activeCard.isScanner}
                    onClick={() => void handleSetScanner(activeCard.id)}
                  />
                )}
                {activeCard.enabled && activeCard.supportsWriting && (
                  <TextButton
                    title={activeCard.isWriter ? 'Active Writer' : 'Use as Writer'}
                    tone="quiet"
                    disabled={activeCard.isWriter}
                    onClick={() => void handleSetWriter(activeCard.id)}
                  />
                )}
                <div style={{ flex: 1 }} />
                <TextButton
                  title="Remove"
                  tone="destructive"
                  disabled={saving || testing}
                  onClick={() => void handleRemoveConnection()}
                />
              </div>

              {editorError && (
                <span role="alert" style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.red) }}>
                  {editorError}
                </span>
              )}

              {testOutcome && (
                <span
                  data-testid="ai-test-result"
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    color: rgbaToCss(testOutcome.ok ? ink.green : ink.red),
                  }}
                >
                  {testOutcome.text}
                </span>
              )}
            </div>
          </>
        )}
      </SettingsCardSection>

      {/* Subscription CLIs (Claude Code, ChatGPT Codex, Google Gemini) */}
      <AIWriterPicker onChanged={() => { void loadAll(); onHealthOrConfigChanged?.(); }} />
    </div>
  );
}
