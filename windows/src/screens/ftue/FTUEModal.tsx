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
  applyDemoV14Preferences,
  FTUE_STEP_DESCRIPTORS,
  readV14Preferences,
  rpcAIConnectionsList,
  rpcAISubscriptionsDetect,
  rpcFTUEComplete,
  rpcFTUEGet,
  rpcFTUEUpdate,
  WRITING_TONE_STARTERS,
  type FTUEStepId,
  type WritingTonePreset,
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
    updatePreferences,
    saveVoiceProfile,
    pushToast,
  } = useApp();

  const resolveInitialIndex = useCallback((): number => {
    if (typeof initialStep === 'number') {
      return Math.max(0, Math.min(FTUE_STEPS.length - 1, initialStep));
    }
    if (typeof initialStep === 'string') {
      const idx = FTUE_STEPS.findIndex((s) => s.id === initialStep);
      return idx >= 0 ? idx : 0;
    }
    return 0;
  }, [initialStep]);

  const [autoOpen, setAutoOpen] = useState(false);
  const isOpen = controlledOpen ?? autoOpen;

  const [stepIndex, setStepIndex] = useState<number>(resolveInitialIndex);
  const [visitedSteps, setVisitedSteps] = useState<number[]>(() => [resolveInitialIndex()]);
  const [skippedSteps, setSkippedSteps] = useState<number[]>([]);
  const [narrowLayout, setNarrowLayout] = useState(false);
  const [finishing, setFinishing] = useState(false);
  const [aiSummaryLabel, setAiSummaryLabel] = useState('Plain mail (configure anytime)');
  const [voiceValidationNotice, setVoiceValidationNotice] = useState<string | null>(null);

  // Local voice form drafts shared across Step 3 & Step 7 summary
  const [fullName, setFullName] = useState(voiceProfile.fullName);
  const [casualSignOff, setCasualSignOff] = useState(() =>
    signOffToSingleLine(voiceProfile.casualSignOff)
  );
  const [formalSignOff, setFormalSignOff] = useState(() =>
    signOffToSingleLine(voiceProfile.formalSignOff)
  );
  const [casualTouched, setCasualTouched] = useState(false);
  const [formalTouched, setFormalTouched] = useState(false);
  const [selectedToneId, setSelectedToneId] = useState<WritingTonePreset>(() =>
    readV14Preferences(bridge, preferences).writingTonePreset
  );

  const dialogRef = useRef<HTMLDivElement | null>(null);
  const scrollBodyRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);
  const wasOpenRef = useRef(false);
  const hydratedVoiceForSessionRef = useRef(
    Boolean(voiceProfile.fullName || voiceProfile.casualSignOff || voiceProfile.formalSignOff)
  );
  const voiceDirtyRef = useRef(false);
  const toneUserSelectedRef = useRef(false);

  // Reset session state cleanly whenever modal opens (false -> true), including Replay Mode resets (FTUE-02 / FTUE-04).
  useEffect(() => {
    const justOpened = isOpen && !wasOpenRef.current;
    wasOpenRef.current = isOpen;
    if (!justOpened) return;

    voiceDirtyRef.current = false;
    toneUserSelectedRef.current = false;
    setVoiceValidationNotice(null);
    setFullName(voiceProfile.fullName);
    setCasualSignOff(signOffToSingleLine(voiceProfile.casualSignOff));
    setFormalSignOff(signOffToSingleLine(voiceProfile.formalSignOff));
    setCasualTouched(false);
    setFormalTouched(false);
    setSelectedToneId(readV14Preferences(bridge, preferences).writingTonePreset);
    hydratedVoiceForSessionRef.current = Boolean(
      voiceProfile.fullName || voiceProfile.casualSignOff || voiceProfile.formalSignOff
    );

    if (replay || initialStep !== undefined) {
      const startIdx = resolveInitialIndex();
      setStepIndex(startIdx);
      setVisitedSteps([startIdx]);
      setSkippedSteps([]);
    }
  }, [isOpen, replay, initialStep, resolveInitialIndex, voiceProfile, bridge, preferences]);

  // Hydrate voice defaults once per open session if profile loads asynchronously — NEVER re-runs on local input clear!
  useEffect(() => {
    if (!isOpen || hydratedVoiceForSessionRef.current || voiceDirtyRef.current) return;
    if (voiceProfile.fullName || voiceProfile.casualSignOff || voiceProfile.formalSignOff) {
      setFullName(voiceProfile.fullName);
      setCasualSignOff(signOffToSingleLine(voiceProfile.casualSignOff));
      setFormalSignOff(signOffToSingleLine(voiceProfile.formalSignOff));
      hydratedVoiceForSessionRef.current = true;
    }
  }, [isOpen, voiceProfile]);

  // Query ftue.get on mount / open to hydrate saved step or auto-launch
  useEffect(() => {
    if (!isOpen && !(controlledOpen === undefined && autoLaunchOnIncomplete)) return;
    let active = true;
    void rpcFTUEGet(bridge)
      .then((state) => {
        if (!active) return;
        if (controlledOpen === undefined && autoLaunchOnIncomplete && !state.completed) {
          setAutoOpen(true);
        }
        if (initialStep === undefined && !replay && !state.completed) {
          setStepIndex(state.currentStep);
          setVisitedSteps(
            state.visitedSteps.length > 0 ? [...state.visitedSteps] : [state.currentStep]
          );
          setSkippedSteps([...state.skippedSteps]);
        }
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [bridge, isOpen, controlledOpen, autoLaunchOnIncomplete, initialStep, replay]);

  // Refresh AI summary label for Step 7 readiness card (includes API/local providers AND CLI subscriptions)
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
      if (parts.length === 0 && connectedSubs.length > 0) {
        parts.push(connectedSubs.map((s) => s.displayName).join(' · '));
      } else if (!writeConn && connectedSubs.length > 0) {
        parts.push(`Write: ${connectedSubs[0].displayName}`);
      }
      setAiSummaryLabel(parts.join(' · ') || `${enabled.length + connectedSubs.length} AI provider ready`);
    } catch {
      // Keep fallback
    }
  }, [bridge]);

  useEffect(() => {
    if (isOpen) {
      void refreshAiSummary();
    }
  }, [isOpen, stepIndex, refreshAiSummary]);

  // Capture, move initial focus inside dialog, and restore focus cleanly on close (FTUE-07)
  useEffect(() => {
    if (isOpen) {
      previousFocusRef.current =
        document.activeElement instanceof HTMLElement ? document.activeElement : null;
      const timer = setTimeout(() => {
        const dialog = dialogRef.current;
        if (!dialog) return;
        if (dialog.contains(document.activeElement)) return;
        const firstFocusable = dialog.querySelector<HTMLElement>(
          'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
        );
        (firstFocusable ?? dialog).focus();
      }, 0);
      return () => clearTimeout(timer);
    } else if (previousFocusRef.current) {
      const target = previousFocusRef.current;
      previousFocusRef.current = null;
      if (target.isConnected) target.focus();
    }
    return undefined;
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
    if (!cleanFull || !cleanCasual || !cleanFormal) return;
    // Preserve custom writing style unless the user explicitly clicked a tone starter chip (FTUE-02 / WIN-06).
    const starter =
      toneUserSelectedRef.current && selectedToneId !== 'custom'
        ? WRITING_TONE_STARTERS.find((t) => t.id === selectedToneId)
        : undefined;
    const nextStyle = starter ? starter.styleText : voiceProfile.style;
    const changed =
      cleanFull !== voiceProfile.fullName ||
      cleanCasual !== voiceProfile.casualSignOff ||
      cleanFormal !== voiceProfile.formalSignOff ||
      nextStyle !== voiceProfile.style;
    if (changed) {
      const first = cleanFull.split(/\s+/)[0] || cleanFull;
      await saveVoiceProfile({
        ...voiceProfile,
        name: first,
        fullName: cleanFull,
        casualSignOff: cleanCasual,
        formalSignOff: cleanFormal,
        style: nextStyle,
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

      if (!replay) {
        void rpcFTUEUpdate(bridge, {
          currentStep: clamped,
          visitedSteps: nextVisited,
          skippedSteps: nextSkipped,
        }).catch(() => {});
      }
    },
    [bridge, persistVoiceIfEdited, replay, skippedSteps, stepIndex, visitedSteps]
  );

  const handleClose = useCallback(() => {
    if (!replay) {
      void rpcFTUEUpdate(bridge, {
        currentStep: stepIndex,
        visitedSteps,
        skippedSteps,
      }).catch(() => {});
    }
    setAutoOpen(false);
    onClose?.();
  }, [bridge, onClose, replay, skippedSteps, stepIndex, visitedSteps]);

  const handleFinish = useCallback(async () => {
    if (finishing) return;
    if (!replay) {
      const cleanFull = fullName.trim();
      const cleanCasual = normalizeSignOffForSave(casualSignOff);
      const cleanFormal = normalizeSignOffForSave(formalSignOff);
      if (!cleanFull || !cleanCasual || !cleanFormal) {
        setVoiceValidationNotice(
          'Add your full name and both sign-offs so Woozy Mail can sign drafts in your voice.'
        );
        pushToast({
          text: 'Add your name and sign-offs before finishing setup.',
          tone: 'note',
        });
        void goToStep(2);
        return;
      }
    }
    setVoiceValidationNotice(null);
    setFinishing(true);
    try {
      await persistVoiceIfEdited().catch(() => {});
      if (replay) {
        pushToast({ text: 'Setup preferences updated.', tone: 'done' });
        setAutoOpen(false);
        onComplete?.();
        onClose?.();
      } else {
        if (onComplete) {
          await onComplete();
        } else {
          await rpcFTUEComplete(bridge).catch(() => {});
        }
        pushToast({ text: "You're all set — welcome to Woozy Mail.", tone: 'done' });
        setAutoOpen(false);
        onClose?.();
      }
    } finally {
      setFinishing(false);
    }
  }, [
    bridge,
    casualSignOff,
    finishing,
    formalSignOff,
    fullName,
    goToStep,
    onClose,
    onComplete,
    persistVoiceIfEdited,
    pushToast,
    replay,
  ]);

  const handleExploreDemo = useCallback(() => {
    if (!bridge.isDemo) {
      bridge.useDemoMode();
    }
    pushToast({ text: 'Exploring Woozy Mail in Demo Mode — zero real mail touched.', tone: 'note' });
    setAutoOpen(false);
    onClose?.();
  }, [bridge, onClose, pushToast]);

  const handleFullNameChange = (nextName: string): void => {
    voiceDirtyRef.current = true;
    setVoiceValidationNotice(null);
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
    toneUserSelectedRef.current = true;
    setSelectedToneId(starter.id);
    applyDemoV14Preferences(bridge, { writingTonePreset: starter.id });
    void updatePreferences({ writingTonePreset: starter.id }).catch(() => {});
  };

  // Keyboard shortcuts: Tab focus trap, nested-aware Esc, and IME/input-guarded Ctrl+Enter (FTUE-07 / WIN-12)
  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.isComposing || event.keyCode === 229 || event.defaultPrevented) return;

      if (event.key === 'Tab' && dialogRef.current) {
        const focusables = Array.from(
          dialogRef.current.querySelectorAll<HTMLElement>(
            'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
          )
        ).filter((el) => el.tabIndex !== -1 && el.getAttribute('aria-hidden') !== 'true');
        if (focusables.length === 0) {
          event.preventDefault();
          dialogRef.current.focus();
          return;
        }
        const first = focusables[0];
        const last = focusables[focusables.length - 1];
        const active = document.activeElement as HTMLElement | null;
        if (!event.shiftKey) {
          if (!active || !dialogRef.current.contains(active) || active === last) {
            event.preventDefault();
            first.focus();
          }
        } else if (!active || !dialogRef.current.contains(active) || active === first || active === dialogRef.current) {
          event.preventDefault();
          last.focus();
        }
        return;
      }

      if (event.key === 'Escape') {
        const active = document.activeElement as HTMLElement | null;
        const inNestedOverlay = Boolean(
          active?.closest('[role="menu"], [role="listbox"], [data-ftue-nested-dismiss="true"]')
        );
        if (inNestedOverlay) {
          return;
        }
        event.preventDefault();
        event.stopPropagation();
        handleClose();
        return;
      }

      if ((event.ctrlKey || event.metaKey) && event.key === 'Enter') {
        const active = document.activeElement as HTMLElement | null;
        const tag = active?.tagName;
        if (
          tag === 'INPUT' ||
          tag === 'SELECT' ||
          tag === 'TEXTAREA' ||
          active?.isContentEditable
        ) {
          return;
        }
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
        tabIndex={-1}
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
          minHeight: 0,
          backgroundColor: rgbaToCss(ink.paper),
          borderRadius: ink.radius.modal,
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: modalShadow,
          overflow: 'hidden',
          outline: 'none',
        }}
      >
        {/* Left Interactive Step Rail (224px wide; condensed top bar when narrow) */}
        <aside
          aria-label="Setup steps"
          style={{
            width: narrowLayout ? '100%' : 224,
            flexShrink: 0,
            minHeight: 0,
            overflowY: narrowLayout ? 'visible' : 'auto',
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
            padding: narrowLayout ? `${SPACE.s}px ${SPACE.m}px` : SPACE.l,
            gap: narrowLayout ? SPACE.xs + 2 : SPACE.m,
          }}
        >
          {/* App Wordmark + Whisper-Thin Progress Bar */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: narrowLayout ? SPACE.xs : SPACE.s }}>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.s }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                <span
                  aria-hidden="true"
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    width: narrowLayout ? 22 : 26,
                    height: narrowLayout ? 22 : 26,
                    borderRadius: ink.style.squareShapes ? 0 : 6,
                    backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.22 : 0.14)),
                    color: rgbaToCss(ink.accentText),
                  }}
                >
                  <KitIcon name="mail" size={narrowLayout ? 12 : 14} color={rgbaToCss(ink.accentText)} />
                </span>
                <div style={{ display: 'flex', flexDirection: narrowLayout ? 'row' : 'column', alignItems: narrowLayout ? 'baseline' : 'flex-start', gap: narrowLayout ? SPACE.xs : 0 }}>
                  <span style={{ fontFamily: noteSemi.fontFamily, fontSize: narrowLayout ? 12.5 : 13.5, fontWeight: 700, color: rgbaToCss(ink.primary) }}>
                    Woozy Mail
                  </span>
                  <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                    {replay ? 'Setup replay' : 'First-time setup'}
                  </span>
                </div>
              </div>
              {narrowLayout && (
                <span
                  data-testid="ftue-step-counter"
                  className="woozy-tabular-nums"
                  style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}
                >
                  Step {currentStep.number} of {FTUE_STEPS.length} · {progressPct}%
                </span>
              )}
            </div>

            {!narrowLayout && (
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
            )}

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
                    gap: narrowLayout ? 5 : SPACE.s,
                    padding: narrowLayout ? '4px 8px' : '7px 9px',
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
                    size={narrowLayout ? 12 : 14}
                    color={rgbaToCss(done ? ink.green : active ? ink.accentText : ink.secondary)}
                  />
                  <span
                    style={{
                      fontFamily: smallTypo.fontFamily,
                      fontSize: narrowLayout ? 11.5 : smallTypo.fontSizePx,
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
                title={replay ? 'Close' : 'Finish later'}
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
                validationNotice={voiceValidationNotice}
                onFullNameChange={handleFullNameChange}
                onCasualSignOffChange={(val) => {
                  voiceDirtyRef.current = true;
                  setVoiceValidationNotice(null);
                  setCasualTouched(true);
                  setCasualSignOff(val);
                }}
                onFormalSignOffChange={(val) => {
                  voiceDirtyRef.current = true;
                  setVoiceValidationNotice(null);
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
                voiceName={voiceDirtyRef.current ? fullName.trim() : (fullName || voiceProfile.fullName)}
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
              ) : narrowLayout ? (
                <TextButton
                  title={replay ? 'Close' : 'Finish later'}
                  tone="quiet"
                  size="regular"
                  onClick={handleClose}
                />
              ) : null}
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
