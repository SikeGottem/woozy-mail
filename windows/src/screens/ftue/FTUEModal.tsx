// Calm 900x660 7-step FTUE Onboarding Studio mirroring macOS FTUEView.swift with interactive left step rail, progress bar, Windows AI quick-connect, native Google OAuth, live theme preview, Ctrl+Enter finish, and Replay Setup Wizard mode.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { IconButton, MailButton, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import { SPACE, STROKE } from '../../theme/types';
import {
  defaultCasualSignOffForName,
  defaultFormalSignOffForName,
  normalizeSignOffForSave,
  signOffToSingleLine,
} from '../settings/SettingsTabs';
import { KitIcon, type KitIconName } from '../settings/SettingsVisualKit';
import {
  FTUE_STEP_DESCRIPTORS,
  readV14Preferences,
  rpcAIConnectionsList,
  rpcAISubscriptionsDetect,
  rpcFTUEComplete,
  rpcFTUEGet,
  rpcFTUEUpdate,
  updateV14Preferences,
  WRITING_TONE_STARTERS,
  type FTUEStepId,
  type WritingToneStarter,
} from '../settings/v14Bridge';
import { FTUELookStep } from './FTUELookStep';
import {
  FTUEAccountsStep,
  FTUEFocusStep,
  FTUEReadyStep,
  FTUEWelcomeStep,
  FTUEWorkspaceStep,
} from './FTUESteps';
import { FTUEVoiceAIStep } from './FTUEVoiceAIStep';

export const FTUE_STEPS = FTUE_STEP_DESCRIPTORS;

function stepIconName(id: FTUEStepId): KitIconName {
  switch (id) {
    case 'welcome':
      return 'sparkles';
    case 'accounts':
      return 'accounts';
    case 'voice':
      return 'writing';
    case 'look':
      return 'appearance';
    case 'workspace':
      return 'layoutGrid';
    case 'focus':
      return 'bell';
    case 'ready':
      return 'checkCircle';
  }
}

export interface FTUEModalProps {
  /** Controlled open flag. If omitted and `autoLaunchOnIncomplete` is true, queries `ftue.get`. */
  readonly open?: boolean;
  /** Called when user closes, skips, or completes onboarding. */
  readonly onClose?: () => void;
  /** Called when user finishes onboarding via "Open Woozy Mail" (`ftue.complete`). */
  readonly onComplete?: () => void;
  /** True when launched from Settings → "Replay Setup Wizard". */
  readonly replay?: boolean;
  /** Optional starting step index (0..6) or step id. */
  readonly initialStep?: number | FTUEStepId;
  /** When `open` is undefined, automatically launches if `ftue.get()` reports `completed === false`. */
  readonly autoLaunchOnIncomplete?: boolean;
}

export function FTUEModal({
  open: controlledOpen,
  onClose,
  onComplete,
  replay = false,
  initialStep,
  autoLaunchOnIncomplete = false,
}: FTUEModalProps = {}): React.ReactElement | null {
  const ink = useInk();
  const { theme } = useTheme();
  const {
    bridge,
    accounts,
    voiceProfile,
    preferences,
    saveVoiceProfile,
    pushToast,
  } = useApp();

  const resolveInitialIndex = (): number => {
    if (typeof initialStep === 'number') {
      return Math.max(0, Math.min(FTUE_STEPS.length - 1, initialStep));
    }
    if (typeof initialStep === 'string') {
      const idx = FTUE_STEPS.findIndex((s) => s.id === initialStep);
      return idx >= 0 ? idx : 0;
    }
    return 0;
  };

  const [autoOpen, setAutoOpen] = useState(false);
  const isOpen = controlledOpen ?? autoOpen;

  const [stepIndex, setStepIndex] = useState<number>(resolveInitialIndex);
  const [visitedSteps, setVisitedSteps] = useState<number[]>([resolveInitialIndex()]);
  const [skippedSteps, setSkippedSteps] = useState<number[]>([]);
  const [narrowLayout, setNarrowLayout] = useState(false);
  const [finishing, setFinishing] = useState(false);
  const [aiSummaryLabel, setAiSummaryLabel] = useState('Plain mail (configure anytime)');

  // Local voice form drafts shared across Step 2 & Step 6 summary
  const [fullName, setFullName] = useState(voiceProfile.fullName);
  const [casualSignOff, setCasualSignOff] = useState(() =>
    signOffToSingleLine(voiceProfile.casualSignOff)
  );
  const [formalSignOff, setFormalSignOff] = useState(() =>
    signOffToSingleLine(voiceProfile.formalSignOff)
  );
  const [casualTouched, setCasualTouched] = useState(false);
  const [formalTouched, setFormalTouched] = useState(false);
  const [selectedToneId, setSelectedToneId] = useState<WritingToneStarter['id']>(() => {
    const preset = readV14Preferences(bridge, preferences).writingTonePreset;
    return preset === 'custom' ? 'warm-concise' : preset;
  });

  const dialogRef = useRef<HTMLDivElement | null>(null);
  const scrollBodyRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  // Sync voice defaults if profile loads asynchronously
  useEffect(() => {
    if (!fullName && voiceProfile.fullName) setFullName(voiceProfile.fullName);
    if (!casualSignOff && voiceProfile.casualSignOff) {
      setCasualSignOff(signOffToSingleLine(voiceProfile.casualSignOff));
    }
    if (!formalSignOff && voiceProfile.formalSignOff) {
      setFormalSignOff(signOffToSingleLine(voiceProfile.formalSignOff));
    }
  }, [voiceProfile, fullName, casualSignOff, formalSignOff]);

  // Query ftue.get on mount / open to hydrate saved step or auto-launch
  useEffect(() => {
    let active = true;
    void rpcFTUEGet(bridge)
      .then((state) => {
        if (!active) return;
        if (controlledOpen === undefined && autoLaunchOnIncomplete && !state.completed) {
          setAutoOpen(true);
        }
        if (initialStep === undefined && !replay && !state.completed) {
          setStepIndex(state.currentStep);
          setVisitedSteps([...state.visitedSteps]);
          setSkippedSteps([...state.skippedSteps]);
        }
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [bridge, controlledOpen, autoLaunchOnIncomplete, initialStep, replay]);

  // Refresh AI summary label for Step 6 readiness card
  const refreshAiSummary = useCallback(async () => {
    try {
      const [list, subs] = await Promise.all([
        rpcAIConnectionsList(bridge),
        rpcAISubscriptionsDetect(bridge).catch(() => null),
      ]);
      const enabled = list.connections.filter((c) => c.enabled);
      const connectedSubs = (subs?.subscriptions ?? []).filter((s) => s.status === 'connected');
      if (enabled.length === 0 && connectedSubs.length === 0) {
        setAiSummaryLabel('Plain mail (configure anytime)');
        return;
      }
      if (enabled.length === 0 && connectedSubs.length > 0) {
        const selected = connectedSubs.find((s) => s.selected) ?? connectedSubs[0];
        setAiSummaryLabel(`Subscription: ${selected.displayName}${selected.detail ? ` (${selected.detail})` : ''}`);
        return;
      }
      const scanConn =
        list.routing.scanner.kind === 'connection'
          ? enabled.find((c) => c.id === list.routing.scanner.connectionId)
          : enabled[0];
      const writeConn =
        list.routing.writer.kind === 'connection'
          ? enabled.find((c) => c.id === list.routing.writer.connectionId)
          : enabled.find((c) => c.supportsWriting);
      const parts: string[] = [];
      if (scanConn) parts.push(`Scan: ${scanConn.name}`);
      if (writeConn && writeConn.id !== scanConn?.id) parts.push(`Write: ${writeConn.name}`);
      setAiSummaryLabel(parts.join(' · ') || `${enabled.length} AI provider ready`);
    } catch {
      // Keep fallback
    }
  }, [bridge]);

  useEffect(() => {
    if (isOpen) {
      void refreshAiSummary();
    }
  }, [isOpen, stepIndex, refreshAiSummary]);

  // Capture & restore focus cleanly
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

  // Collapse 224px step rail below 680px via ResizeObserver
  useEffect(() => {
    if (!isOpen) return;
    const node = dialogRef.current;
    if (!node || typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver((entries) => {
      const w = entries[0]?.contentRect.width ?? 0;
      if (w > 0) setNarrowLayout(w < 680);
    });
    observer.observe(node);
    return () => observer.disconnect();
  }, [isOpen]);

  // Scroll stage back to top on step change
  useEffect(() => {
    if (scrollBodyRef.current) {
      scrollBodyRef.current.scrollTop = 0;
    }
  }, [stepIndex]);

  const persistVoiceIfEdited = useCallback(async () => {
    const cleanFull = fullName.trim();
    const cleanCasual = normalizeSignOffForSave(casualSignOff);
    const cleanFormal = normalizeSignOffForSave(formalSignOff);
    const starter =
      WRITING_TONE_STARTERS.find((t) => t.id === selectedToneId) ?? WRITING_TONE_STARTERS[0];
    if (!cleanFull || !cleanCasual || !cleanFormal) return;
    const changed =
      cleanFull !== voiceProfile.fullName ||
      cleanCasual !== voiceProfile.casualSignOff ||
      cleanFormal !== voiceProfile.formalSignOff ||
      starter.styleText !== voiceProfile.style;
    if (changed) {
      const first = cleanFull.split(/\s+/)[0] || cleanFull;
      await saveVoiceProfile({
        ...voiceProfile,
        name: first,
        fullName: cleanFull,
        casualSignOff: cleanCasual,
        formalSignOff: cleanFormal,
        style: starter.styleText,
      });
    }
  }, [fullName, casualSignOff, formalSignOff, selectedToneId, voiceProfile, saveVoiceProfile]);

  const goToStep = useCallback(
    async (targetIndex: number, markCurrentSkipped = false) => {
      const clamped = Math.max(0, Math.min(FTUE_STEPS.length - 1, targetIndex));
      if (stepIndex === 2 && clamped !== 2) {
        await persistVoiceIfEdited().catch(() => {});
      }
      const nextVisited = Array.from(new Set([...visitedSteps, clamped])).sort((a, b) => a - b);
      const nextSkipped = markCurrentSkipped
        ? Array.from(new Set([...skippedSteps, stepIndex])).sort((a, b) => a - b)
        : skippedSteps;

      setStepIndex(clamped);
      setVisitedSteps(nextVisited);
      setSkippedSteps(nextSkipped);

      void rpcFTUEUpdate(bridge, {
        currentStep: clamped,
        visitedSteps: nextVisited,
        skippedSteps: nextSkipped,
      }).catch(() => {});
    },
    [bridge, persistVoiceIfEdited, skippedSteps, stepIndex, visitedSteps]
  );

  const handleClose = useCallback(() => {
    void rpcFTUEUpdate(bridge, {
      currentStep: stepIndex,
      visitedSteps,
      skippedSteps,
    }).catch(() => {});
    setAutoOpen(false);
    onClose?.();
  }, [bridge, onClose, skippedSteps, stepIndex, visitedSteps]);

  const handleFinish = useCallback(async () => {
    if (finishing) return;
    setFinishing(true);
    try {
      await persistVoiceIfEdited().catch(() => {});
      await rpcFTUEComplete(bridge).catch(() => {});
      setAutoOpen(false);
      onComplete?.();
      onClose?.();
    } finally {
      setFinishing(false);
    }
  }, [bridge, finishing, onClose, onComplete, persistVoiceIfEdited]);

  const handleExploreDemo = useCallback(() => {
    if (!bridge.isDemo) {
      bridge.useDemoMode();
    }
    pushToast({ text: 'Exploring Woozy Mail in Demo Mode — zero real mail touched.', tone: 'note' });
    void goToStep(stepIndex < 2 ? 2 : Math.min(FTUE_STEPS.length - 1, stepIndex + 1));
  }, [bridge, goToStep, pushToast, stepIndex]);

  const handleFullNameChange = (nextName: string): void => {
    const prevAutoCasual = defaultCasualSignOffForName(fullName);
    const prevAutoFormal = defaultFormalSignOffForName(fullName);
    setFullName(nextName);
    if (!casualTouched && (!casualSignOff.trim() || casualSignOff.trim() === prevAutoCasual)) {
      setCasualSignOff(defaultCasualSignOffForName(nextName));
    }
    if (!formalTouched && (!formalSignOff.trim() || formalSignOff.trim() === prevAutoFormal)) {
      setFormalSignOff(defaultFormalSignOffForName(nextName));
    }
  };

  const handleSelectTone = (starter: WritingToneStarter): void => {
    setSelectedToneId(starter.id);
    void updateV14Preferences(bridge, { writingTonePreset: starter.id }).catch(() => {});
  };

  // Keyboard shortcuts: Esc closes safely, Ctrl+Enter advances or finishes on Step 6
  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing || event.defaultPrevented) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        handleClose();
        return;
      }
      if ((event.ctrlKey || event.metaKey) && event.key === 'Enter') {
        const tag = (document.activeElement as HTMLElement | null)?.tagName;
        if (tag === 'TEXTAREA') return;
        event.preventDefault();
        event.stopPropagation();
        if (stepIndex === FTUE_STEPS.length - 1) {
          void handleFinish();
        } else {
          void goToStep(stepIndex + 1);
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isOpen, stepIndex, handleClose, handleFinish, goToStep]);

  const currentStep = useMemo(
    () => FTUE_STEPS[stepIndex] ?? FTUE_STEPS[0],
    [stepIndex]
  );

  if (!isOpen) return null;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const hard = ink.style.hardShadow;
  const modalShadow = hard
    ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
    : shadowsToCss(ink.modalShadows);
  const progressPct = Math.round(((stepIndex + 1) / FTUE_STEPS.length) * 100);
  const isLastStep = stepIndex === FTUE_STEPS.length - 1;

  return (
    <div
      data-testid="ftue-veil"
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) handleClose();
      }}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 150,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: SPACE.l,
        backgroundColor: 'rgba(0, 0, 0, 0.34)',
      }}
    >
      <div
        ref={dialogRef}
        data-testid="ftue-modal"
        role="dialog"
        aria-modal="true"
        aria-label="Woozy Mail Setup Wizard"
        className="woozy-animate-modal"
        style={{
          display: 'flex',
          flexDirection: narrowLayout ? 'column' : 'row',
          width: 'min(calc(100vw - 40px), 900px)',
          height: 'min(calc(100vh - 40px), 660px)',
          minHeight: 420,
          backgroundColor: rgbaToCss(ink.paper),
          borderRadius: ink.radius.modal,
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: modalShadow,
          overflow: 'hidden',
        }}
      >
        {/* Left Interactive Step Rail (224px wide; compact top bar when narrow) */}
        <aside
          aria-label="Setup steps"
          style={{
            width: narrowLayout ? '100%' : 224,
            flexShrink: 0,
            display: 'flex',
            flexDirection: 'column',
            backgroundColor:
              ink.style.cards === 'ruled'
                ? rgbaToCss(ink.paper)
                : rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.95 : 0.85))),
            borderRight: narrowLayout
              ? undefined
              : `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            borderBottom: narrowLayout
              ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`
              : undefined,
            padding: SPACE.l,
            gap: SPACE.m,
          }}
        >
          {/* App Wordmark + Whisper-Thin Progress Bar */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
              <span
                aria-hidden="true"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  width: 26,
                  height: 26,
                  borderRadius: ink.style.squareShapes ? 0 : 6,
                  backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.22 : 0.14)),
                  color: rgbaToCss(ink.accentText),
                }}
              >
                <KitIcon name="mail" size={14} color={rgbaToCss(ink.accentText)} />
              </span>
              <div style={{ display: 'flex', flexDirection: 'column' }}>
                <span style={{ fontFamily: noteSemi.fontFamily, fontSize: 13.5, fontWeight: 700, color: rgbaToCss(ink.primary) }}>
                  Woozy Mail
                </span>
                <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  {replay ? 'Setup replay' : 'First-time setup'}
                </span>
              </div>
            </div>

            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <span
                data-testid="ftue-step-counter"
                className="woozy-tabular-nums"
                style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}
              >
                Step {currentStep.number} of {FTUE_STEPS.length}
              </span>
              <span className="woozy-tabular-nums" style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                {progressPct}%
              </span>
            </div>

            <div
              aria-hidden="true"
              style={{
                height: 2.5,
                width: '100%',
                borderRadius: ink.style.squareShapes ? 0 : 99,
                backgroundColor: rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.7)),
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  height: '100%',
                  width: `${progressPct}%`,
                  backgroundColor: rgbaToCss(ink.accent),
                  transition: 'width 180ms ease-out',
                }}
              />
            </div>
          </div>

          {/* 7 Clickable Step Rows */}
          <nav
            style={{
              display: 'flex',
              flexDirection: narrowLayout ? 'row' : 'column',
              gap: 3,
              overflowX: narrowLayout ? 'auto' : undefined,
              flex: narrowLayout ? undefined : 1,
            }}
          >
            {FTUE_STEPS.map((item) => {
              const active = item.index === stepIndex;
              const done = visitedSteps.includes(item.index) && item.index < stepIndex;
              return (
                <button
                  key={item.id}
                  type="button"
                  data-testid={`ftue-step-${item.id}`}
                  aria-current={active ? 'step' : undefined}
                  onClick={() => void goToStep(item.index)}
                  className="woozy-focusable"
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.s,
                    padding: '7px 9px',
                    borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 7),
                    border: active
                      ? `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.35))}`
                      : '1px solid transparent',
                    backgroundColor: active
                      ? rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.18 : 0.11))
                      : 'transparent',
                    color: rgbaToCss(active ? ink.accentText : ink.primary),
                    cursor: 'pointer',
                    textAlign: 'left',
                    whiteSpace: 'nowrap',
                    flexShrink: 0,
                  }}
                >
                  <KitIcon
                    name={done ? 'checkCircle' : stepIconName(item.id)}
                    size={14}
                    color={rgbaToCss(done ? ink.green : active ? ink.accentText : ink.secondary)}
                  />
                  <span
                    style={{
                      fontFamily: smallTypo.fontFamily,
                      fontSize: smallTypo.fontSizePx,
                      fontWeight: active ? 600 : 500,
                    }}
                  >
                    {narrowLayout ? item.shortTitle : item.title}
                  </span>
                </button>
              );
            })}
          </nav>

          {!narrowLayout && (
            <div style={{ borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`, paddingTop: SPACE.s }}>
              <TextButton
                title={replay ? 'Close' : 'Skip for now'}
                tone="quiet"
                onClick={handleClose}
              />
            </div>
          )}
        </aside>

        {/* Right Stage: Header + Scrollable Interactive Content + Pinned Footer */}
        <div
          style={{
            flex: 1,
            minWidth: 0,
            minHeight: 0,
            display: 'flex',
            flexDirection: 'column',
          }}
        >
          {/* Stage Header */}
          <div
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              justifyContent: 'space-between',
              gap: SPACE.m,
              padding: `${SPACE.l}px ${SPACE.xl}px`,
              borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              flexShrink: 0,
            }}
          >
            <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
              <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
                <h2
                  style={{
                    margin: 0,
                    fontFamily: titleTypo.fontFamily,
                    fontSize: titleTypo.fontSizePx,
                    fontWeight: 700,
                    letterSpacing: titleTypo.letterSpacingPx,
                    lineHeight: 1.25,
                    color: rgbaToCss(ink.primary),
                  }}
                >
                  {currentStep.title}
                </h2>
                <span className="woozy-tabular-nums" style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  {currentStep.number} of {FTUE_STEPS.length}
                </span>
              </div>
              <span style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                {currentStep.subtitle}
              </span>
            </div>

            <IconButton
              icon="xmark"
              label="Close setup wizard"
              help="Close setup, Esc"
              onClick={handleClose}
            />
          </div>

          {/* Scrollable Step Content */}
          <div
            ref={scrollBodyRef}
            style={{
              flex: 1,
              minHeight: 0,
              overflowY: 'auto',
              scrollbarGutter: 'stable',
              padding: `${SPACE.l}px ${SPACE.xl}px`,
            }}
          >
            {currentStep.id === 'welcome' && (
              <FTUEWelcomeStep onExploreDemo={handleExploreDemo} />
            )}
            {currentStep.id === 'accounts' && (
              <FTUEAccountsStep
                onExploreDemo={handleExploreDemo}
                onAccountAdded={() => void refreshAiSummary()}
              />
            )}
            {currentStep.id === 'voice' && (
              <FTUEVoiceAIStep
                fullName={fullName}
                casualSignOff={casualSignOff}
                formalSignOff={formalSignOff}
                selectedToneId={selectedToneId}
                onFullNameChange={handleFullNameChange}
                onCasualSignOffChange={(val) => {
                  setCasualTouched(true);
                  setCasualSignOff(val);
                }}
                onFormalSignOffChange={(val) => {
                  setFormalTouched(true);
                  setFormalSignOff(val);
                }}
                onSelectTone={handleSelectTone}
                onAiConfigured={() => void refreshAiSummary()}
              />
            )}
            {currentStep.id === 'look' && <FTUELookStep />}
            {currentStep.id === 'workspace' && <FTUEWorkspaceStep />}
            {currentStep.id === 'focus' && <FTUEFocusStep />}
            {currentStep.id === 'ready' && (
              <FTUEReadyStep
                accountsCount={accounts.length}
                aiLabel={aiSummaryLabel}
                voiceName={fullName || voiceProfile.fullName}
                themeName={theme.name}
                onJumpToStep={(id) => {
                  const idx = FTUE_STEPS.findIndex((s) => s.id === id);
                  if (idx >= 0) void goToStep(idx);
                }}
              />
            )}
          </div>

          {/* Pinned Bottom Bar */}
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: SPACE.m,
              padding: `${SPACE.m}px ${SPACE.xl}px`,
              borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
              flexShrink: 0,
            }}
          >
            <div>
              {stepIndex > 0 ? (
                <TextButton
                  title="Back"
                  tone="quiet"
                  size="regular"
                  onClick={() => void goToStep(stepIndex - 1)}
                />
              ) : (
                <TextButton
                  title={replay ? 'Close' : 'Skip tour'}
                  tone="quiet"
                  size="regular"
                  onClick={handleClose}
                />
              )}
            </div>

            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
              {!isLastStep && stepIndex > 0 && (
                <TextButton
                  title="Skip this step"
                  tone="quiet"
                  size="regular"
                  onClick={() => void goToStep(stepIndex + 1, true)}
                />
              )}
              {isLastStep ? (
                <MailButton
                  data-testid="ftue-finish-btn"
                  title={replay ? 'Finish & Return' : 'Open Woozy Mail'}
                  busy={finishing}
                  help="Finish setup, Ctrl+Enter"
                  onClick={() => void handleFinish()}
                />
              ) : (
                <MailButton
                  data-testid="ftue-continue-btn"
                  title={stepIndex === 0 ? 'Start setup' : 'Continue'}
                  help="Next step, Ctrl+Enter"
                  onClick={() => void goToStep(stepIndex + 1)}
                />
              )}
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
