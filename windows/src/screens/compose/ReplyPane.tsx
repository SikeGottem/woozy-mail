// The reply draft: the words on paper, what can be changed about them, then Send, Cancel and who it goes to. Holds the drafting, rewriting, autosave, send-later and guardrail logic; only Send sends.
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import { createPortal } from 'react-dom';
import {
  BoxField,
  LineField,
  MailButton,
  MenuWord,
  ProgressDot,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state';
import {
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  STROKE,
  useInk,
} from '../../theme';
import type {
  ComposeFile,
  FreeTimesRange,
  InboxRow,
  ReplySnippet,
} from '../../types/models';
import { mentionsAttachment } from '../../utils/dateParser';
import { formatShortcut, isMacPlatform } from '../../utils/shortcuts';
import { AIHealthAlertBanner } from './AIHealthAlertBanner';
import { AIWriterPicker } from './AIWriterPicker';
import {
  ATTACHMENT_LIMIT_BYTES,
  browserFilesToComposeFiles,
  detectSlashSnippetQuery,
  expandShortcutInText,
  filterSnippets,
  getReplyRecipientsSummary,
  insertSnippetIntoBody,
  mergeComposeFiles,
  totalAttachmentBytes,
  type SlashSnippetTrigger,
} from './composeHelpers';
import {
  AttachmentsBar,
  FreeTimesMenuButton,
  MaySentCard,
  MissingAttachmentCard,
  NewerMessageCard,
  SlashSnippetPicker,
  SnippetsMenuButton,
  useFilePicker,
  VoiceSignOffPreview,
} from './ComposeTools';
import { SendLaterPopover } from './SendLaterPopover';
import {
  callV14MailDraft,
  callV14WritingRewrite,
  getV14Prefs,
  nextAiRequestId,
  useWritingTones,
  type AIHealthAlert,
  type WriterOverride,
  type WritingToneStarter,
} from './v14WritingBridge';
import { WritingToneChips } from './WritingToneChips';
import { BarWord } from '../unfold/UnfoldKit';

/** The quick changes under a draft with words in it. */
const QUICK_CHANGES = ['Shorter', 'More formal', 'Friendlier'] as const;
const CUSTOM_CHANGE = 'Your change';
const INSET_VERB: CSSProperties = { position: 'absolute', right: 0, top: 0, bottom: 0, display: 'flex', alignItems: 'center' };

export interface ReplyPaneProps {
  /** Thread row being replied to. Defaults to `openThreadDetail?.row` or matching row in `mailRows`. */
  readonly row?: InboxRow;
  /** Optional callback notified after a reply is sent or scheduled. */
  readonly onDidSend?: () => void;
  /** Optional callback if parent wants to scroll down to inspect a newly arrived message. */
  readonly onReviewNewerMessage?: () => void;
  /** Optional v0.14 AI health alert override (Phase 4 forward compat). */
  readonly aiHealthAlert?: AIHealthAlert | null;
  /** An answer's line was picked: write it into this draft. Null words mean your own reply. A new tick is a new pick. */
  readonly pick?: { readonly answer: string | null; readonly tick: number; readonly fresh?: boolean } | null;
  readonly className?: string;
  readonly style?: CSSProperties;
}

interface DraftAttributionMeta {
  readonly writerUsed: string;
  readonly modelUsed: string | null;
  readonly crossThreadCount: number;
  readonly voiceSamplesUsed: number;
}

/** The draft under the answer that opened it. Its Cancel and Esc keep the words; only Send sends. */
export function ReplyPane({
  row: rowProp,
  onDidSend,
  onReviewNewerMessage,
  aiHealthAlert,
  pick = null,
  className,
  style,
}: ReplyPaneProps): React.ReactElement | null {
  const ink = useInk();
  const {
    bridge,
    mailRows,
    openThreadKey,
    openThreadDetail,
    accounts,
    listedAccounts,
    voiceProfile,
    preferences,
    hello,
    engineStatus,
    snippets,
    composeOpen,
    replyDraft,
    startReply,
    updateReplyDraft,
    closeReplyPane,
    sendReply,
    scheduleSend,
    loadFreeTimes,
    openSettings,
    pushToast,
  } = useApp();

  const v14Prefs = getV14Prefs(preferences);
  const { tones, activePreset: defaultTonePreset } = useWritingTones(true);

  // Resolve target thread row
  const row = useMemo<InboxRow | null>(() => {
    if (rowProp) return rowProp;
    const key = replyDraft?.threadKey ?? openThreadKey;
    if (!key) return null;
    if (openThreadDetail?.row.id === key) return openThreadDetail.row;
    return mailRows.find((r) => r.id === key) ?? null;
  }, [rowProp, replyDraft?.threadKey, openThreadKey, openThreadDetail, mailRows]);

  // If mounted directly with an explicit `row` prop before `startReply` was called, initialize empty local draft state once (NEVER drafts AI text automatically!).
  const autoInitForRef = useRef<string | null>(null);
  useEffect(() => {
    if (rowProp && !replyDraft && autoInitForRef.current !== rowProp.id) {
      autoInitForRef.current = rowProp.id;
      startReply(rowProp.id);
    }
  }, [rowProp, replyDraft, startReply]);

  const [customInstruction, setCustomInstruction] = useState(replyDraft?.direction ?? '');
  const [writerOverride, setWriterOverride] = useState<WriterOverride | null>(null);
  const [activeToneId, setActiveToneId] = useState<string>(defaultTonePreset);
  const [useCrossThread, setUseCrossThread] = useState<boolean>(
    v14Prefs.includeCrossThreadContext ?? true
  );
  const [localGenerating, setLocalGenerating] = useState(false);
  const [rewritingLabel, setRewritingLabel] = useState<string | null>(null);
  const [undoRewriteText, setUndoRewriteText] = useState<string | null>(null);
  const [draftMeta, setDraftMeta] = useState<DraftAttributionMeta | null>(null);
  const [aiError, setAiError] = useState<string | null>(null);
  const [sendLaterOpen, setSendLaterOpen] = useState(false);
  const [scheduling, setScheduling] = useState(false);
  const [dragOver, setDragOver] = useState(false);
  const [slashTrigger, setSlashTrigger] = useState<SlashSnippetTrigger | null>(null);
  const [slashSelectedIndex, setSlashSelectedIndex] = useState(0);
  const [localError, setLocalError] = useState<string | null>(null);
  const [customChange, setCustomChange] = useState('');
  const [optionsOpen, setOptionsOpen] = useState(false);

  const pendingSendAfterNewerRef = useRef(false);
  const bodyWrapRef = useRef<HTMLDivElement | null>(null);
  const sendLaterAnchorRef = useRef<HTMLDivElement | null>(null);
  const activeAiReqRef = useRef<{ id: string; seq: number } | null>(null);
  const aiSeqRef = useRef(0);
  const lastAiActionRef = useRef<(() => Promise<void>) | null>(null);
  const autoSaveReadyRef = useRef(false);
  /** The words AI last wrote here, so a new pick knows whether they were changed. */
  const machineTextRef = useRef<string | null>(null);

  const threadKey = replyDraft?.threadKey ?? row?.id ?? '';
  const bodyText = replyDraft?.text ?? '';
  const files = replyDraft?.files ?? [];

  useEffect(() => {
    setActiveToneId(defaultTonePreset);
  }, [defaultTonePreset]);

  useEffect(() => {
    autoSaveReadyRef.current = false;
    setAiError(null);
    setUndoRewriteText(null);
    setDraftMeta(null);
    setCustomInstruction(replyDraft?.direction ?? '');
    const t = setTimeout(() => {
      autoSaveReadyRef.current = true;
    }, 250);
    return () => clearTimeout(t);
  }, [threadKey]); // eslint-disable-line react-hooks/exhaustive-deps

  // 800ms debounced reply draft autosave to bridge `mail.drafts.save`
  useEffect(() => {
    if (!threadKey || !replyDraft || !autoSaveReadyRef.current || scheduling) return;
    if (!replyDraft.text.trim() && replyDraft.files.length === 0) return;
    const timer = setTimeout(() => {
      void bridge.mail
        .draftsSaveReply(threadKey, {
          text: replyDraft.text,
          replyAll: replyDraft.replyAll,
          files: replyDraft.files,
          answering: replyDraft.answering,
          maySent: replyDraft.maySent,
        })
        .catch(() => {});
    }, 800);
    return () => clearTimeout(timer);
  }, [
    threadKey,
    replyDraft?.text,
    replyDraft?.replyAll,
    replyDraft?.files,
    replyDraft?.answering,
    replyDraft?.maySent,
    scheduling,
    bridge.mail,
    replyDraft,
  ]);

  const activeAccount = useMemo(
    () => accounts.find((a) => a.id === row?.account.id) ?? accounts[0] ?? null,
    [accounts, row?.account.id]
  );
  const accountSignature = useMemo(
    () =>
      listedAccounts.find((la) => la.account.id === activeAccount?.id)?.signature ?? null,
    [listedAccounts, activeAccount?.id]
  );

  const recipients = useMemo(
    () => getReplyRecipientsSummary(row, activeAccount?.email ?? ''),
    [row, activeAccount?.email]
  );

  // Newer-message guardrail: detect if a newer incoming message arrived since drafting began
  const hasNewerMessage = useMemo(() => {
    if (!replyDraft?.answering || !recipients.latestIncoming) return false;
    return recipients.latestIncoming.id !== replyDraft.answering;
  }, [replyDraft?.answering, recipients.latestIncoming]);

  const totalBytes = useMemo(() => totalAttachmentBytes(files), [files]);
  const overAttachmentLimit = totalBytes > ATTACHMENT_LIMIT_BYTES;
  const engineReady = engineStatus.state === 'ready' || writerOverride !== null;
  const hasWords = bodyText.trim().length > 0;
  const isGenerating = Boolean(replyDraft?.generating) || localGenerating;
  const isAdjusting = Boolean(replyDraft?.adjusting) || rewritingLabel !== null;
  const isMaySent = Boolean(replyDraft?.maySent);

  // Slash snippets matching current `/query`
  const slashMatches = useMemo(
    () => (slashTrigger ? filterSnippets(snippets, slashTrigger.query) : []),
    [slashTrigger, snippets]
  );

  useEffect(() => {
    setSlashSelectedIndex(0);
  }, [slashTrigger?.query]);

  // Stop any in-flight AI draft or rewrite cleanly
  const stopAiWork = useCallback(() => {
    const active = activeAiReqRef.current;
    aiSeqRef.current += 1;
    activeAiReqRef.current = null;
    if (active) {
      void bridge.cancelRequest(active.id).catch(() => {});
    }
    setLocalGenerating(false);
    setRewritingLabel(null);
    updateReplyDraft({ generating: false, adjusting: false });
  }, [bridge, updateReplyDraft]);

  // A draft that closes takes its request with it, so a late answer never lands in another reply.
  useEffect(
    () => () => {
      const active = activeAiReqRef.current;
      aiSeqRef.current += 1;
      activeAiReqRef.current = null;
      if (active) void bridge.cancelRequest(active.id).catch(() => {});
    },
    [bridge]
  );

  // File picker (Electron native dialog or web <input type="file"> fallback)
  const handleAddFiles = useCallback(
    (added: ComposeFile[]) => {
      if (!replyDraft || added.length === 0) return;
      const merged = mergeComposeFiles(replyDraft.files, added);
      updateReplyDraft({
        files: merged,
        missingAttachmentPrompt: merged.length > 0 ? false : replyDraft.missingAttachmentPrompt,
      });
      setLocalError(null);
    },
    [replyDraft, updateReplyDraft]
  );

  const handleRemoveFile = useCallback(
    (fileId: string) => {
      if (!replyDraft) return;
      updateReplyDraft({
        files: replyDraft.files.filter((f) => f.id !== fileId),
      });
    },
    [replyDraft, updateReplyDraft]
  );

  const { openFilePicker, fileInputElement } = useFilePicker(
    handleAddFiles,
    isGenerating || isAdjusting || scheduling
  );

  // Body changes: auto-stop drafting if user types, auto-expand `;shortcut `, and detect `/` at real caret!
  const handleBodyChange = useCallback(
    (nextText: string) => {
      if (localGenerating) {
        stopAiWork();
        if (bodyText.trim() && bodyText !== machineTextRef.current) setUndoRewriteText(bodyText);
      }
      setLocalError(null);
      const expanded = expandShortcutInText(nextText, snippets);
      if (expanded) {
        updateReplyDraft({
          text: expanded.expanded,
          missingAttachmentPrompt: false,
        });
        setSlashTrigger(null);
        return;
      }

      updateReplyDraft({
        text: nextText,
        missingAttachmentPrompt:
          replyDraft?.missingAttachmentPrompt && !mentionsAttachment(nextText)
            ? false
            : replyDraft?.missingAttachmentPrompt ?? false,
      });

      const textarea = bodyWrapRef.current?.querySelector('textarea');
      const caret =
        textarea && typeof textarea.selectionStart === 'number'
          ? textarea.selectionStart
          : nextText.length;
      setSlashTrigger(detectSlashSnippetQuery(nextText, caret));
    },
    [localGenerating, stopAiWork, bodyText, snippets, updateReplyDraft, replyDraft?.missingAttachmentPrompt]
  );

  const handleInsertSnippet = useCallback(
    (snippet: ReplySnippet, replaceTrigger?: SlashSnippetTrigger | null) => {
      const next = insertSnippetIntoBody(bodyText, snippet.body, replaceTrigger ?? null);
      updateReplyDraft({ text: next });
      setSlashTrigger(null);
    },
    [bodyText, updateReplyDraft]
  );

  const handleInsertSignOff = useCallback(
    (signOffText: string) => {
      const trimmed = bodyText.trimEnd();
      const next = trimmed ? `${trimmed}\n\n${signOffText}` : `\n\n${signOffText}`;
      updateReplyDraft({ text: next });
    },
    [bodyText, updateReplyDraft]
  );

  const handlePickFreeTimes = useCallback(
    async (range: FreeTimesRange) => {
      const res = await loadFreeTimes(range);
      if (!res || res.outcome !== 'ready' || !res.formattedText) {
        pushToast({
          text:
            res?.outcome === 'noneOpen'
              ? 'No open slots found in that range.'
              : 'Calendar free times are not loaded yet.',
          tone: 'note',
        });
        return;
      }
      const next = insertSnippetIntoBody(bodyText, res.formattedText);
      updateReplyDraft({ text: next });
      pushToast({ text: 'Inserted free times', tone: 'done' });
    },
    [loadFreeTimes, bodyText, updateReplyDraft, pushToast]
  );

  // Explicit v0.14 AI drafting (NEVER called automatically — click or Enter only!)
  const runV14Draft = useCallback(
    async (direction: string, mirrorToLine: boolean, replacing = false) => {
      const clean = direction.trim();
      if (!threadKey || !clean || !engineReady) return;
      if (!replacing && (isGenerating || isAdjusting)) return;
      const before = bodyText;
      const seq = ++aiSeqRef.current;
      const reqId = nextAiRequestId('reply');
      activeAiReqRef.current = { id: reqId, seq };

      setLocalError(null);
      setAiError(null);
      if (mirrorToLine) setCustomInstruction(clean);
      setLocalGenerating(true);
      updateReplyDraft({ direction: clean, generating: true });
      lastAiActionRef.current = () => runV14Draft(clean, mirrorToLine, replacing);

      try {
        const res = await callV14MailDraft(
          bridge,
          {
            threadKey,
            direction: clean,
            tone: activeToneId,
            writerOverride,
            includeCrossThreadContext: useCrossThread,
            includeVoiceSamples: v14Prefs.sentMailVoiceMatching ?? true,
            voiceSampleCount: v14Prefs.voiceSampleCount ?? 3,
          },
          reqId
        );
        if (aiSeqRef.current !== seq) return;
        updateReplyDraft({
          text: res.draft,
          direction: clean,
          answering: res.answering ?? replyDraft?.answering ?? null,
          generating: false,
        });
        setDraftMeta({
          writerUsed: res.writerUsed,
          modelUsed: res.modelUsed,
          crossThreadCount: res.crossThreadCount,
          voiceSamplesUsed: res.voiceSamplesUsed,
        });
        // Words you had written yourself can be put back.
        setUndoRewriteText(before.trim() && before !== machineTextRef.current ? before : null);
        machineTextRef.current = res.draft;
      } catch (err) {
        if (aiSeqRef.current !== seq) return;
        const msg = err instanceof Error ? err.message : 'Could not draft reply.';
        setAiError(msg);
        updateReplyDraft({ generating: false });
        pushToast({ text: msg, tone: 'failed' });
      } finally {
        if (aiSeqRef.current === seq) {
          activeAiReqRef.current = null;
          setLocalGenerating(false);
        }
      }
    },
    [
      threadKey,
      bodyText,
      isGenerating,
      isAdjusting,
      engineReady,
      bridge,
      activeToneId,
      writerOverride,
      useCrossThread,
      v14Prefs.sentMailVoiceMatching,
      v14Prefs.voiceSampleCount,
      replyDraft?.answering,
      updateReplyDraft,
      pushToast,
    ]
  );

  // A picked answer writes its draft here, over one still on its way. Picking the open one again only puts the caret back.
  const pickRef = useRef<(answer: string | null) => void>(() => {});
  pickRef.current = (answer) => {
    const same = !pick?.fresh && answer !== null && replyDraft?.direction === answer && (hasWords || isGenerating);
    if (answer === null || same) {
      if (
        answer === null &&
        replyDraft?.direction &&
        (isGenerating || (hasWords && bodyText === machineTextRef.current))
      ) {
        if (isGenerating) stopAiWork();
        const own = isGenerating && bodyText !== machineTextRef.current ? bodyText : '';
        updateReplyDraft({ text: own, direction: '', generating: false });
        setCustomInstruction('');
        setUndoRewriteText(null);
      }
      bodyWrapRef.current?.querySelector('textarea')?.focus();
      return;
    }
    if (!engineReady) {
      setAiError('AI drafting is off right now. Write your own reply here.');
      return;
    }
    if (isGenerating || isAdjusting) stopAiWork();
    void runV14Draft(answer, false, true);
    bodyWrapRef.current?.querySelector('textarea')?.focus();
  };
  const pickTick = pick?.tick ?? 0;
  useEffect(() => {
    if (pickTick > 0) pickRef.current(pick?.answer ?? null);
  }, [pickTick]); // eslint-disable-line react-hooks/exhaustive-deps

  // Inline tone/quick rewrite via v0.14 `writing.rewrite` (keeps current reply visible while rewriting!)
  const handleRewrite = useCallback(
    async (params: { instruction: string; toneId?: string; label: string }) => {
      const clean = params.instruction.trim();
      if (!clean || !hasWords || isAdjusting || isGenerating) return;
      const seq = ++aiSeqRef.current;
      const reqId = nextAiRequestId('rewrite');
      activeAiReqRef.current = { id: reqId, seq };

      const currentText = bodyText;
      setLocalError(null);
      setAiError(null);
      setRewritingLabel(params.label);
      if (params.toneId) setActiveToneId(params.toneId);
      updateReplyDraft({ adjusting: true });
      lastAiActionRef.current = () => handleRewrite(params);

      try {
        const res = await callV14WritingRewrite(
          bridge,
          {
            text: currentText,
            instruction: clean,
            tone: params.toneId ?? activeToneId,
            threadKey,
            writerOverride,
          },
          reqId
        );
        if (aiSeqRef.current !== seq) return;
        setUndoRewriteText(res.originalText || currentText);
        updateReplyDraft({ text: res.text, adjusting: false });
        machineTextRef.current = res.text;
        setDraftMeta((prev) => ({
          writerUsed: res.writerUsed,
          modelUsed: res.modelUsed,
          crossThreadCount: prev?.crossThreadCount ?? 0,
          voiceSamplesUsed: prev?.voiceSamplesUsed ?? 0,
        }));
      } catch (err) {
        if (aiSeqRef.current !== seq) return;
        const msg = err instanceof Error ? err.message : 'Could not update reply.';
        setAiError(msg);
        updateReplyDraft({ adjusting: false });
        pushToast({ text: msg, tone: 'failed' });
      } finally {
        if (aiSeqRef.current === seq) {
          activeAiReqRef.current = null;
          setRewritingLabel(null);
        }
      }
    },
    [
      hasWords,
      isAdjusting,
      isGenerating,
      bodyText,
      bridge,
      activeToneId,
      threadKey,
      writerOverride,
      updateReplyDraft,
      pushToast,
    ]
  );

  const handleSelectToneStarter = useCallback(
    (starter: WritingToneStarter) => {
      setActiveToneId(starter.id);
      if (hasWords) {
        void handleRewrite({
          instruction: starter.title,
          toneId: starter.id,
          label: starter.title,
        });
      }
    },
    [hasWords, handleRewrite]
  );

  const handleUndoRewrite = useCallback(() => {
    if (undoRewriteText === null) return;
    updateReplyDraft({ text: undoRewriteText });
    setUndoRewriteText(null);
  }, [undoRewriteText, updateReplyDraft]);

  // Newer message acknowledgement
  const handleAcknowledgeNewer = useCallback(() => {
    if (!recipients.latestIncoming) return;
    updateReplyDraft({ answering: recipients.latestIncoming.id });
    setLocalError(null);
    onReviewNewerMessage?.();
  }, [recipients.latestIncoming, updateReplyDraft, onReviewNewerMessage]);

  const handleSendAnywayAfterNewer = useCallback(() => {
    setLocalError(null);
    if (recipients.latestIncoming && replyDraft?.answering !== recipients.latestIncoming.id) {
      pendingSendAfterNewerRef.current = true;
      updateReplyDraft({ answering: recipients.latestIncoming.id });
      return;
    }
    void sendReply({ sendAnyway: true }).then(() => {
      onDidSend?.();
    });
  }, [recipients.latestIncoming, replyDraft?.answering, updateReplyDraft, sendReply, onDidSend]);

  useEffect(() => {
    if (
      pendingSendAfterNewerRef.current &&
      recipients.latestIncoming &&
      replyDraft?.answering === recipients.latestIncoming.id
    ) {
      pendingSendAfterNewerRef.current = false;
      void sendReply({ sendAnyway: true }).then(() => {
        onDidSend?.();
      });
    }
  }, [replyDraft?.answering, recipients.latestIncoming, sendReply, onDidSend]);

  // Send (explicit user action -> starts configured Undo Send countdown toast in AppContext)
  const canSendPrimary =
    hasWords &&
    !isGenerating &&
    !isAdjusting &&
    !scheduling &&
    !overAttachmentLimit &&
    !isMaySent &&
    !hasNewerMessage;

  const handleSendClick = useCallback(
    async (opts?: { skipAttachmentCheck?: boolean; sendAnyway?: boolean }) => {
      if (!replyDraft) return;
      if (!replyDraft.text.trim()) {
        setLocalError('Write a reply before sending.');
        return;
      }
      if (overAttachmentLimit) {
        setLocalError('Remove attachments until the total is under 25 MB.');
        return;
      }
      if (hasNewerMessage && !opts?.sendAnyway) {
        setLocalError(
          `A newer message from ${recipients.senderName} arrived. Acknowledge it above before sending.`
        );
        return;
      }
      if (isMaySent && !opts?.sendAnyway) {
        return;
      }
      setLocalError(null);
      await sendReply(opts);
      onDidSend?.();
    },
    [
      replyDraft,
      overAttachmentLimit,
      hasNewerMessage,
      recipients.senderName,
      isMaySent,
      sendReply,
      onDidSend,
    ]
  );

  // Send Later (skips Undo Send hold per CONTRACT.md)
  const handleScheduleSend = useCallback(
    async (sendAtIso: string, opts?: { skipAttachmentCheck?: boolean }) => {
      if (!replyDraft || scheduling) return;
      if (hasNewerMessage) {
        setSendLaterOpen(false);
        setLocalError(
          `A newer message from ${recipients.senderName} arrived. Review it before scheduling.`
        );
        return;
      }
      setScheduling(true);
      setLocalError(null);
      try {
        await scheduleSend({
          sendAt: sendAtIso,
          kind: 'reply',
          skipAttachmentCheck: opts?.skipAttachmentCheck,
        });
        setSendLaterOpen(false);
        onDidSend?.();
      } finally {
        setScheduling(false);
      }
    },
    [replyDraft, scheduling, hasNewerMessage, recipients.senderName, scheduleSend, onDidSend]
  );

  // Keyboard shortcuts inside ReplyPane
  const handlePaneKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      if (event.nativeEvent.isComposing || event.keyCode === 229) return;
      const mod =
        (event.ctrlKey && !event.metaKey) ||
        (isMacPlatform() && event.metaKey && !event.ctrlKey);

      if (mod && event.key === 'Enter') {
        event.preventDefault();
        event.stopPropagation();
        if (event.shiftKey) {
          if (canSendPrimary) {
            setSendLaterOpen((prev) => !prev);
          }
        } else if (replyDraft?.missingAttachmentPrompt) {
          void handleSendClick({ skipAttachmentCheck: true });
        } else if (canSendPrimary) {
          void handleSendClick();
        }
        return;
      }

      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        if (sendLaterOpen) {
          setSendLaterOpen(false);
        } else if (slashTrigger) {
          setSlashTrigger(null);
        } else {
          void closeReplyPane(false);
        }
      }
    },
    [
      canSendPrimary,
      replyDraft?.missingAttachmentPrompt,
      handleSendClick,
      sendLaterOpen,
      slashTrigger,
      closeReplyPane,
    ]
  );

  useEffect(() => {
    if (composeOpen || !row || typeof window === 'undefined') return;
    const onGlobalComposeShortcut = (event: Event): void => {
      const action = (event as CustomEvent<{ action?: string } | null>).detail?.action;
      if (action === 'toggleSendLater') {
        if (canSendPrimary) {
          setSendLaterOpen((prev) => !prev);
        }
      } else if (action === 'sendActiveDraft') {
        if (replyDraft?.missingAttachmentPrompt) {
          void handleSendClick({ skipAttachmentCheck: true });
        } else if (canSendPrimary) {
          void handleSendClick();
        }
      }
    };
    window.addEventListener('woozy:compose-shortcut', onGlobalComposeShortcut);
    return () => window.removeEventListener('woozy:compose-shortcut', onGlobalComposeShortcut);
  }, [composeOpen, row, canSendPrimary, replyDraft?.missingAttachmentPrompt, handleSendClick]);

  // Editor-specific keydown for Slash Snippets navigation
  const handleEditorKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLInputElement | HTMLTextAreaElement>) => {
      if (!slashTrigger || slashMatches.length === 0) return;
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        setSlashSelectedIndex((prev) => (prev + 1) % slashMatches.length);
      } else if (event.key === 'ArrowUp') {
        event.preventDefault();
        setSlashSelectedIndex((prev) => (prev - 1 + slashMatches.length) % slashMatches.length);
      } else if (event.key === 'Enter' || event.key === 'Tab') {
        if (!event.ctrlKey && !event.metaKey && !event.shiftKey) {
          event.preventDefault();
          const chosen = slashMatches[slashSelectedIndex] ?? slashMatches[0];
          if (chosen) handleInsertSnippet(chosen, slashTrigger);
        }
      } else if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        setSlashTrigger(null);
      }
    },
    [slashTrigger, slashMatches, slashSelectedIndex, handleInsertSnippet]
  );

  // Drag-and-drop files onto the reply pane
  const handleDragOver = useCallback((event: React.DragEvent<HTMLDivElement>) => {
    if (event.dataTransfer.types.includes('Files')) {
      event.preventDefault();
      setDragOver(true);
    }
  }, []);

  const handleDragLeave = useCallback((event: React.DragEvent<HTMLDivElement>) => {
    if (!event.currentTarget.contains(event.relatedTarget as Node | null)) {
      setDragOver(false);
    }
  }, []);

  const handleDrop = useCallback(
    (event: React.DragEvent<HTMLDivElement>) => {
      event.preventDefault();
      setDragOver(false);
      const dropped = event.dataTransfer.files;
      if (dropped && dropped.length > 0) {
        handleAddFiles(browserFilesToComposeFiles(dropped));
      }
    },
    [handleAddFiles]
  );

  if (!replyDraft) return null;

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  // Strictly Windows keycaps (zero Mac Command glyphs)
  const sendShortcut = formatShortcut('Mod+Enter', 'windows');
  const sendLaterShortcut = formatShortcut('Mod+Shift+Enter', 'windows');

  const replyModeOptions = [
    { value: 'replyAll', label: recipients.everyoneLabel },
    { value: 'sender', label: `Just ${recipients.senderName}` },
  ];

  const metaParts: string[] = [];
  if (draftMeta) {
    if (draftMeta.crossThreadCount > 0) {
      metaParts.push(
        draftMeta.crossThreadCount === 1
          ? 'Used 1 past thread'
          : `Used ${draftMeta.crossThreadCount} past threads`
      );
    }
    if (draftMeta.voiceSamplesUsed > 0) {
      metaParts.push(`Matched your voice (${draftMeta.voiceSamplesUsed} sent)`);
    }
    if (draftMeta.writerUsed) {
      metaParts.push(
        draftMeta.modelUsed
          ? `Drafted by ${draftMeta.writerUsed} (${draftMeta.modelUsed})`
          : `Drafted by ${draftMeta.writerUsed}`
      );
    }
  }

  const accountLabel = row?.account.label ?? activeAccount?.label ?? '';
  const hidden = isGenerating && !localError;
  const quiet: CSSProperties = {
    fontFamily: noteTypo.fontFamily,
    fontSize: noteTypo.fontSizePx,
    lineHeight: noteTypo.lineHeightCss,
    color: rgbaToCss(ink.secondary),
  };
  const customReady = customChange.trim().length > 0;
  const runCustomChange = (): void => {
    const words = customChange.trim();
    if (!words) return;
    void handleRewrite({ instruction: words, label: CUSTOM_CHANGE }).then(() => setCustomChange(''));
  };

  return (
    <section
      aria-label="Reply"
      data-testid="reply-pane"
      onKeyDown={handlePaneKeyDown}
      onDragOver={handleDragOver}
      onDragLeave={handleDragLeave}
      onDrop={handleDrop}
      className={className ? `woozy-animate-view ${className}` : 'woozy-animate-view'}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
        paddingBottom: SPACE.l,
        borderRadius: dragOver ? ink.radius.box : 0,
        outline: dragOver ? `${STROKE.focus}px dashed ${rgbaToCss(ink.accent)}` : undefined,
        outlineOffset: dragOver ? SPACE.xs : undefined,
        width: '100%',
        ...style,
      }}
    >
      {fileInputElement}

      {/* The words, on paper. Typing while a draft is on its way calls it off. */}
      <div ref={bodyWrapRef} style={{ position: 'relative' }}>
        <BoxField
          label="Your reply"
          value={hidden ? '' : bodyText}
          onChange={handleBodyChange}
          placeholder={isGenerating ? '' : `Write to ${recipients.senderName}`}
          multiline
          minHeight={120}
          rows={Math.min(18, Math.max(5, (hidden ? '' : bodyText).split('\n').length))}
          autoFocus
          disabled={scheduling}
          onKeyDown={handleEditorKeyDown}
          className="unfold-paper"
        />
        {isGenerating && (
          <div
            role="status"
            style={{
              ...quiet,
              position: 'absolute',
              top: SPACE.s + 2,
              left: SPACE.m,
              display: 'inline-flex',
              alignItems: 'center',
              gap: SPACE.s,
            }}
          >
            <ProgressDot decorative />
            <span>Writing a reply…</span>
            <TextButton title="Stop" size="compact" help="Stop drafting. Your own words stay." onClick={stopAiWork} />
          </div>
        )}

        {slashTrigger &&
          typeof document !== 'undefined' &&
          createPortal(
            (() => {
              const rect = bodyWrapRef.current?.getBoundingClientRect();
              const vw = window.innerWidth || 1024;
              const vh = window.innerHeight || 768;
              const left = Math.max(8, Math.min(rect?.left ?? 24, vw - 312));
              const belowTop = (rect?.bottom ?? 220) + SPACE.xs;
              const fitsBelow = belowTop + 200 <= vh - 8;
              return (
                <div
                  style={{
                    position: 'fixed',
                    left,
                    ...(fitsBelow
                      ? { top: belowTop }
                      : { bottom: Math.max(8, vh - (rect?.top ?? 220) + SPACE.xs) }),
                    zIndex: 120,
                  }}
                >
                  <SlashSnippetPicker
                    snippets={slashMatches}
                    query={slashTrigger.query}
                    selectedIndex={slashSelectedIndex}
                    onHoverIndex={setSlashSelectedIndex}
                    onSelect={(snippet) => handleInsertSnippet(snippet, slashTrigger)}
                    onDismiss={() => setSlashTrigger(null)}
                  />
                </div>
              );
            })(),
            document.body
          )}
      </div>

      {/* With words: what to change about them. Empty: say what it should say, and only then is it drafted. */}
      {!isGenerating && !scheduling && hasWords && (
        <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', columnGap: SPACE.l, rowGap: SPACE.s }}>
          {QUICK_CHANGES.map((change) => (
            <TextButton
              key={change}
              title={change}
              busy={rewritingLabel === change}
              disabled={!engineReady || (isAdjusting && rewritingLabel !== change)}
              help={`Make the reply ${change.toLowerCase()}`}
              onClick={() => void handleRewrite({ instruction: change, label: change })}
            />
          ))}
          {undoRewriteText !== null && !isAdjusting && (
            <TextButton title="Undo" help="Put back the words from before" onClick={handleUndoRewrite} />
          )}
          {isAdjusting && <TextButton title="Stop" help="Stop changing it. Your words stay." onClick={stopAiWork} />}
          <div style={{ position: 'relative', flex: `1 1 ${customChange ? 260 : 150}px`, minWidth: 0 }}>
            <LineField
              label="Say what to change"
              value={customChange}
              onChange={setCustomChange}
              placeholder="or say what to change"
              typeStyle="body"
              trailingInset={customReady ? 84 : 0}
              disabled={!engineReady || isAdjusting}
              onKeyDown={(e) => {
                if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && !e.shiftKey && customReady) {
                  e.preventDefault();
                  runCustomChange();
                }
              }}
            />
            {customReady && (
              <span style={INSET_VERB}>
                <TextButton
                  title="Change it"
                  tone="accent"
                  busy={rewritingLabel === CUSTOM_CHANGE}
                  help="Change it, Enter"
                  onClick={runCustomChange}
                />
              </span>
            )}
          </div>
        </div>
      )}
      {!isGenerating && !scheduling && !hasWords && (
        <div style={{ position: 'relative' }}>
          <LineField
            label="Say what the reply should say"
            value={customInstruction}
            onChange={setCustomInstruction}
            placeholder="or say what to write, and AI drafts it"
            typeStyle="body"
            trailingInset={customInstruction.trim() ? 76 : 0}
            disabled={!engineReady}
            onKeyDown={(e) => {
              if (e.nativeEvent.isComposing || e.keyCode === 229) return;
              if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && !e.shiftKey && customInstruction.trim()) {
                e.preventDefault();
                void runV14Draft(customInstruction, false);
              }
            }}
          />
          {customInstruction.trim() && (
            <span style={INSET_VERB}>
              <TextButton
                title="Draft it"
                tone="accent"
                disabled={!engineReady}
                help="Draft it, Enter"
                onClick={() => void runV14Draft(customInstruction, false)}
              />
            </span>
          )}
        </div>
      )}
      {!engineReady && !aiError && (
        <span style={quiet}>AI drafting is off right now. You can still write and send your own reply.</span>
      )}

      <AttachmentsBar files={files} onRemove={handleRemoveFile} disabled={scheduling} />

      {aiError ? (
        <div role="alert" style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'baseline', columnGap: SPACE.l, rowGap: SPACE.xs }}>
          <span style={{ ...quiet, flex: 1, minWidth: 160, color: rgbaToCss(ink.red) }}>{aiError}</span>
          {lastAiActionRef.current && (
            <TextButton title="Try again" onClick={() => void lastAiActionRef.current?.()} />
          )}
          <TextButton title="AI Settings" onClick={() => openSettings('ai')} />
        </div>
      ) : (
        <AIHealthAlertBanner alert={aiHealthAlert} />
      )}

      {isMaySent && <MaySentCard onSendAnyway={() => void handleSendClick({ sendAnyway: true })} />}

      {!isMaySent && hasNewerMessage && (
        <NewerMessageCard
          senderName={recipients.senderName}
          onMarkReviewed={handleAcknowledgeNewer}
          onSendAnyway={handleSendAnywayAfterNewer}
        />
      )}

      {replyDraft.missingAttachmentPrompt && (
        <MissingAttachmentCard
          onAttach={() => void openFilePicker()}
          onSendAnyway={() => void handleSendClick({ skipAttachmentCheck: true })}
        />
      )}

      {localError && (
        <span role="alert" style={{ ...quiet, color: rgbaToCss(ink.red) }}>
          {localError}
        </span>
      )}

      {/* Send is the only thing here that sends. */}
      <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', columnGap: SPACE.l, rowGap: SPACE.s }}>
        <MailButton
          title="Send"
          role="primary"
          size="regular"
          help={`Send, ${sendShortcut}`}
          disabled={!canSendPrimary}
          onClick={() => void handleSendClick()}
        />
        <TextButton
          title="Cancel"
          size="regular"
          disabled={scheduling}
          help="Close it, Esc. What you wrote is kept."
          onClick={() => void closeReplyPane(false)}
        />
        <div ref={sendLaterAnchorRef} style={{ position: 'relative', display: 'inline-flex' }}>
          <TextButton
            title="Send later"
            size="regular"
            disabled={!canSendPrimary}
            help={`Send later, ${sendLaterShortcut}`}
            onClick={() => setSendLaterOpen((prev) => !prev)}
          />
          {sendLaterOpen &&
            typeof document !== 'undefined' &&
            createPortal(
              (() => {
                const rect = sendLaterAnchorRef.current?.getBoundingClientRect();
                const vw = window.innerWidth || 1024;
                const vh = window.innerHeight || 768;
                const left = Math.max(8, Math.min(rect?.left ?? 24, vw - 302));
                const bottom = Math.max(8, vh - (rect?.top ?? vh - 64) + SPACE.s);
                return (
                  <div style={{ position: 'fixed', left, bottom, zIndex: 120 }}>
                    <SendLaterPopover
                      onSchedule={handleScheduleSend}
                      onClose={() => setSendLaterOpen(false)}
                      anchorRef={sendLaterAnchorRef}
                      bodyText={bodyText}
                      attachmentCount={files.length}
                      onAttachFiles={() => void openFilePicker()}
                      morningHour={preferences.snoozeMorningHour}
                      laterHours={preferences.snoozeLaterHours}
                      is24Hour={preferences.clock === 'twentyFourHour'}
                      timeZone={hello?.timeZone ?? null}
                      busy={scheduling}
                    />
                  </div>
                );
              })(),
              document.body
            )}
        </div>
        <TextButton
          title="Attach"
          size="regular"
          help="Attach files. You can also drop them on the reply."
          disabled={scheduling}
          onClick={() => void openFilePicker()}
        />
        {preferences.showsCalendar && (
          <FreeTimesMenuButton onPickRange={handlePickFreeTimes} disabled={scheduling} />
        )}
        <SnippetsMenuButton
          snippets={snippets}
          onSelectSnippet={(s) => handleInsertSnippet(s)}
          onManageSnippets={() => openSettings('writing')}
          disabled={scheduling}
        />
      </div>

      <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'baseline', columnGap: SPACE.l, rowGap: SPACE.xs }}>
        <span style={{ ...quiet, flex: '1 1 260px', minWidth: 0 }}>
          {'To '}
          {recipients.hasOthers ? (
            <MenuWord
              label="Who the reply goes to"
              value={replyDraft.replyAll ? 'replyAll' : 'sender'}
              title={replyDraft.replyAll ? recipients.everyoneLabel : `just ${recipients.senderName}`}
              typeStyle="note"
              options={replyModeOptions}
              disabled={scheduling}
              onChange={(val) => updateReplyDraft({ replyAll: val === 'replyAll' })}
              style={{ verticalAlign: 'baseline' }}
            />
          ) : (
            <span title={recipients.recipientLine}>{recipients.senderName}</span>
          )}
          {accountLabel ? `, from ${accountLabel}` : ''}
          {'. Nothing goes out until you press Send.'}
        </span>
        <TextButton
          title={optionsOpen ? 'Fewer options' : 'Writing options'}
          help="Tone, sign-off, past threads, which AI writes, and discard"
          onClick={() => setOptionsOpen((open) => !open)}
        />
      </div>

      {optionsOpen && (
        <div
          role="group"
          aria-label="Writing options"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.m,
            paddingTop: SPACE.m,
            borderTop: `max(var(--ink-hairline), 1px) solid ${rgbaToCss(ink.rule)}`,
          }}
        >
          <WritingToneChips
            tones={tones}
            activeToneId={activeToneId}
            onSelectTone={handleSelectToneStarter}
            hasText={hasWords}
            onRewrite={handleRewrite}
            busyLabel={rewritingLabel}
            onStopRewrite={stopAiWork}
            disabled={!engineReady || scheduling || isGenerating}
            showQuickRewrite={false}
          />
          <VoiceSignOffPreview
            voiceProfile={voiceProfile}
            accountSignature={accountSignature}
            bodyText={bodyText}
            onInsertSignOff={handleInsertSignOff}
            disabled={isGenerating || scheduling}
          />
          {metaParts.length > 0 && (
            <div data-testid="reply-context-meta" style={quiet}>
              {metaParts.join('. ')}
            </div>
          )}
          <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', columnGap: SPACE.l, rowGap: SPACE.s }}>
            <BarWord
              title="Past threads"
              on={useCrossThread}
              aria-pressed={useCrossThread}
              data-testid="reply-cross-thread-toggle"
              help={
                useCrossThread
                  ? 'On: AI also reads up to 4 past threads with this sender'
                  : 'Off: AI reads only this thread'
              }
              onClick={() => setUseCrossThread((v) => !v)}
            />
            <AIWriterPicker
              value={writerOverride}
              onChange={setWriterOverride}
              disabled={isGenerating || isAdjusting || scheduling}
              compact
            />
            <TextButton
              title="Discard draft"
              tone="destructive"
              style={{ marginLeft: 'auto' }}
              disabled={scheduling}
              help="Discard this reply draft"
              onClick={() => void closeReplyPane(true)}
            />
          </div>
        </div>
      )}
    </section>
  );
}
