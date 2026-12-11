// New Email & Forward composer modal/sheet with header Close button, AI Health Banner, AI Writer Picker, Writing Tone Chips & Inline Rewrite, debounced Draft Autosave, From MenuWord, expandable To/Cc/Bcc autocomplete, Subject/Body validation, Stop button, Snippets, Attachments, Undo Send, and Send Later.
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
  GlassIconButton,
  IconButton,
  InfoCard,
  KeyCap,
  LineField,
  MailButton,
  MenuWord,
  ProgressDot,
  TextButton,
  type MenuOption,
} from '../../components/ui';
import { useApp } from '../../state';
import {
  accountDot,
  boxEdge,
  boxEdgeWidth,
  EDGE,
  HEIGHT,
  resolveRoleTypography,
  rgbaToCss,
  shadowsToCss,
  SPACE,
  STROKE,
  useInk,
  useTheme,
} from '../../theme';
import type {
  ComposeFile,
  FreeTimesRange,
  MailAddress,
  ReplySnippet,
} from '../../types/models';
import { mentionsAttachment } from '../../utils/dateParser';
import { formatShortcut, isMacPlatform } from '../../utils/shortcuts';
import { AIHealthAlertBanner } from './AIHealthAlertBanner';
import { AIWriterPicker } from './AIWriterPicker';
import {
  ATTACHMENT_LIMIT_BYTES,
  applyContactPick,
  browserFilesToComposeFiles,
  detectSlashSnippetQuery,
  expandShortcutInText,
  filterContactSuggestions,
  filterSnippets,
  findNewAddresses,
  firstNameOf,
  formatPeopleWords,
  insertSnippetIntoBody,
  mergeComposeFiles,
  parseRecipients,
  tidyAddressList,
  totalAttachmentBytes,
  type SlashSnippetTrigger,
} from './composeHelpers';
import {
  AttachmentsBar,
  FreeTimesMenuButton,
  MissingAttachmentCard,
  SlashSnippetPicker,
  SnippetsMenuButton,
  useFilePicker,
  VoiceSignOffPreview,
} from './ComposeTools';
import { SendLaterPopover } from './SendLaterPopover';
import {
  callV14ComposeDraft,
  callV14WritingRewrite,
  nextAiRequestId,
  useWritingTones,
  type AIHealthAlert,
  type WriterOverride,
  type WritingToneStarter,
} from './v14WritingBridge';
import { WritingToneChips } from './WritingToneChips';

type AddressFieldKind = 'to' | 'cc' | 'bcc';

export interface ComposeModalProps {
  /** Override visibility; defaults to `useApp().composeOpen`. */
  readonly open?: boolean;
  /** Force Forward title & behavior; also auto-detected from `Fwd:` / forwarded files. */
  readonly isForward?: boolean;
  /** Render as centered modal over veil (default) or inline inside the Reading Pane sheet. */
  readonly presentation?: 'modal' | 'sheet';
  /** Compact narrow window mode (uses back chevron in sheet mode). */
  readonly compact?: boolean;
  /** Optional v0.14 AI health alert override (Phase 4 forward compatibility). */
  readonly aiHealthAlert?: AIHealthAlert | null;
  readonly className?: string;
  readonly style?: CSSProperties;
}

const LABEL_COL_WIDTH = 64;

export function ComposeModal({
  open: openProp,
  isForward: isForwardProp,
  presentation = 'modal',
  compact = false,
  aiHealthAlert,
  className,
  style,
}: ComposeModalProps): React.ReactElement | null {
  const ink = useInk();
  const { reduceTransparency } = useTheme();
  const {
    bridge,
    accounts,
    listedAccounts,
    contacts,
    voiceProfile,
    preferences,
    hello,
    engineStatus,
    snippets,
    composeOpen,
    composeDraft,
    updateComposeDraft,
    closeCompose,
    sendNewEmail,
    scheduleSend,
    loadFreeTimes,
    openSettings,
    pushToast,
  } = useApp();

  const isOpen = openProp ?? composeOpen;
  const { tones, activePreset: defaultTonePreset } = useWritingTones(isOpen);

  const [focusedAddress, setFocusedAddress] = useState<AddressFieldKind | null>(null);
  const [hoveredSuggestion, setHoveredSuggestion] = useState<string | null>(null);
  const [aiLine, setAiLine] = useState(composeDraft.line ?? '');
  const [writerOverride, setWriterOverride] = useState<WriterOverride | null>(null);
  const [activeToneId, setActiveToneId] = useState<string>(defaultTonePreset);
  const [generating, setGenerating] = useState(false);
  const [rewritingLabel, setRewritingLabel] = useState<string | null>(null);
  const [undoRewriteText, setUndoRewriteText] = useState<string | null>(null);
  const [aiError, setAiError] = useState<string | null>(null);
  const [lastWriterUsed, setLastWriterUsed] = useState<string | null>(null);
  const [autoSavedHint, setAutoSavedHint] = useState<string | null>(null);
  const [scheduling, setScheduling] = useState(false);
  const [sendLaterOpen, setSendLaterOpen] = useState(false);
  const [missingAttachmentPrompt, setMissingAttachmentPrompt] = useState(false);
  const [validationError, setValidationError] = useState<string | null>(null);
  const [dragOver, setDragOver] = useState(false);
  const [slashTrigger, setSlashTrigger] = useState<SlashSnippetTrigger | null>(null);
  const [slashSelectedIndex, setSlashSelectedIndex] = useState(0);

  const sendLaterAnchorRef = useRef<HTMLDivElement | null>(null);
  const bodyWrapRef = useRef<HTMLDivElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);
  const activeAiReqRef = useRef<{ id: string; seq: number } | null>(null);
  const aiSeqRef = useRef(0);
  const autoSaveReadyRef = useRef(false);
  const lastRewriteAttemptRef = useRef<(() => Promise<void>) | null>(null);

  useEffect(() => {
    setActiveToneId(defaultTonePreset);
  }, [defaultTonePreset]);

  // Sync local AI prompt line when compose opens fresh or restores a draft, and restore focus on close.
  useEffect(() => {
    if (isOpen) {
      if (typeof document !== 'undefined' && document.activeElement instanceof HTMLElement) {
        previousFocusRef.current = document.activeElement;
      }
      setAiLine(composeDraft.line ?? '');
      setValidationError(null);
      setAiError(null);
      setUndoRewriteText(null);
      setLastWriterUsed(null);
      setAutoSavedHint(null);
      setMissingAttachmentPrompt(false);
      setSendLaterOpen(false);
      setSlashTrigger(null);
      autoSaveReadyRef.current = false;
      const readyTimer = setTimeout(() => {
        autoSaveReadyRef.current = true;
      }, 250);
      return () => clearTimeout(readyTimer);
    } else if (previousFocusRef.current) {
      const prev = previousFocusRef.current;
      previousFocusRef.current = null;
      if (prev.isConnected && typeof prev.focus === 'function') {
        requestAnimationFrame(() => {
          if (prev.isConnected) prev.focus();
        });
      }
    }
    return undefined;
  }, [isOpen]); // eslint-disable-line react-hooks/exhaustive-deps

  // 800ms debounced draft autosave while typing inside ComposeModal
  useEffect(() => {
    if (!isOpen || !autoSaveReadyRef.current || scheduling) return;
    const hasContent =
      Boolean(composeDraft.to.trim()) ||
      Boolean(composeDraft.cc.trim()) ||
      Boolean(composeDraft.bcc.trim()) ||
      Boolean(composeDraft.subject.trim()) ||
      Boolean(composeDraft.body.trim()) ||
      Boolean(composeDraft.line.trim()) ||
      composeDraft.files.length > 0;
    if (!hasContent) return;

    const timer = setTimeout(() => {
      void bridge.mail
        .draftsSaveNewEmail({
          ...composeDraft,
          to: tidyAddressList(composeDraft.to),
          cc: tidyAddressList(composeDraft.cc),
          bcc: tidyAddressList(composeDraft.bcc),
        })
        .then(() => {
          setAutoSavedHint('Draft saved');
        })
        .catch(() => {});
    }, 800);
    return () => clearTimeout(timer);
  }, [isOpen, scheduling, bridge.mail, composeDraft]);

  // Ensure a valid default account is selected if accounts loaded after initial mount
  useEffect(() => {
    if (isOpen && !composeDraft.accountId && accounts.length > 0) {
      const preferred =
        preferences.newMailFrom !== 'lastUsed' &&
        accounts.some((a) => a.id === preferences.newMailFrom)
          ? preferences.newMailFrom
          : accounts[0].id;
      updateComposeDraft({ accountId: preferred });
    }
  }, [isOpen, composeDraft.accountId, accounts, preferences.newMailFrom, updateComposeDraft]);

  const isForwardMode = useMemo(() => {
    if (isForwardProp !== undefined) return isForwardProp;
    return (
      /^fwd:/i.test(composeDraft.subject.trim()) ||
      composeDraft.body.includes('---------- Forwarded message ---------') ||
      composeDraft.files.some((f) => f.source.kind === 'forwarded')
    );
  }, [isForwardProp, composeDraft.subject, composeDraft.body, composeDraft.files]);

  const currentAccount = useMemo(
    () => accounts.find((a) => a.id === composeDraft.accountId) ?? accounts[0] ?? null,
    [accounts, composeDraft.accountId]
  );

  const accountSignature = useMemo(
    () =>
      listedAccounts.find((la) => la.account.id === currentAccount?.id)?.signature ?? null,
    [listedAccounts, currentAccount?.id]
  );

  const accountOptions = useMemo<MenuOption[]>(
    () =>
      accounts.map((acc) => ({
        value: acc.id,
        label: acc.label,
        tail: `, ${acc.email}`,
        dot: accountDot(ink, acc.colorIndex),
      })),
    [accounts, ink]
  );

  const totalBytes = useMemo(
    () => totalAttachmentBytes(composeDraft.files),
    [composeDraft.files]
  );
  const overAttachmentLimit = totalBytes > ATTACHMENT_LIMIT_BYTES;
  const engineReady = engineStatus.state === 'ready' || writerOverride !== null;
  const isAiBusy = generating || rewritingLabel !== null;

  // Recipient sentence preview for AI assist ("Email Nadia, saying ...")
  const recipientPreviewName = useMemo(() => {
    const validTo = parseRecipients(composeDraft.to).valid;
    if (validTo.length === 0) return 'them';
    const byEmail = new Map(contacts.map((c) => [c.email.toLowerCase(), c]));
    const names = validTo.map((email) => {
      const known = byEmail.get(email.toLowerCase());
      return firstNameOf(known ?? { name: null, email, displayName: email });
    });
    return formatPeopleWords(names);
  }, [composeDraft.to, contacts]);

  const unknownToAddresses = useMemo(
    () => (focusedAddress === 'to' ? [] : findNewAddresses(composeDraft.to, contacts)),
    [focusedAddress, composeDraft.to, contacts]
  );

  const activeSuggestions = useMemo<MailAddress[]>(() => {
    if (!focusedAddress) return [];
    const fieldVal =
      focusedAddress === 'to'
        ? composeDraft.to
        : focusedAddress === 'cc'
          ? composeDraft.cc
          : composeDraft.bcc;
    return filterContactSuggestions(
      fieldVal,
      [composeDraft.to, composeDraft.cc, composeDraft.bcc],
      contacts
    );
  }, [focusedAddress, composeDraft.to, composeDraft.cc, composeDraft.bcc, contacts]);

  const slashMatches = useMemo(
    () => (slashTrigger ? filterSnippets(snippets, slashTrigger.query) : []),
    [slashTrigger, snippets]
  );

  useEffect(() => {
    setSlashSelectedIndex(0);
  }, [slashTrigger?.query]);

  // Cancel any in-flight AI draft or rewrite cleanly (macOS WritingBox Stop parity)
  const stopAiWork = useCallback(() => {
    const active = activeAiReqRef.current;
    aiSeqRef.current += 1;
    activeAiReqRef.current = null;
    if (active) {
      void bridge.cancelRequest(active.id).catch(() => {});
    }
    setGenerating(false);
    setRewritingLabel(null);
  }, [bridge]);

  // File picker (Electron native dialog or web <input type="file"> fallback)
  const handleAddFiles = useCallback(
    (added: ComposeFile[]) => {
      if (added.length === 0) return;
      const merged = mergeComposeFiles(composeDraft.files, added);
      updateComposeDraft({ files: merged });
      if (merged.length > 0) setMissingAttachmentPrompt(false);
      setValidationError(null);
    },
    [composeDraft.files, updateComposeDraft]
  );

  const handleRemoveFile = useCallback(
    (fileId: string) => {
      updateComposeDraft({
        files: composeDraft.files.filter((f) => f.id !== fileId),
      });
    },
    [composeDraft.files, updateComposeDraft]
  );

  const { openFilePicker, fileInputElement } = useFilePicker(
    handleAddFiles,
    isAiBusy || scheduling
  );

  // Body editor updates (`;shortcut ` expansion, actual textarea caret slash detection, and auto-stop AI)
  const handleBodyChange = useCallback(
    (nextText: string) => {
      if (generating) {
        stopAiWork();
      }
      setValidationError(null);
      setAutoSavedHint(null);
      const expanded = expandShortcutInText(nextText, snippets);
      if (expanded) {
        updateComposeDraft({ body: expanded.expanded });
        setSlashTrigger(null);
        return;
      }
      updateComposeDraft({ body: nextText });
      if (missingAttachmentPrompt && !mentionsAttachment(nextText)) {
        setMissingAttachmentPrompt(false);
      }
      const textarea = bodyWrapRef.current?.querySelector('textarea');
      const caret =
        textarea && typeof textarea.selectionStart === 'number'
          ? textarea.selectionStart
          : nextText.length;
      setSlashTrigger(detectSlashSnippetQuery(nextText, caret));
    },
    [generating, stopAiWork, snippets, updateComposeDraft, missingAttachmentPrompt]
  );

  const handleInsertSnippet = useCallback(
    (snippet: ReplySnippet, replaceRange?: SlashSnippetTrigger | null) => {
      const next = insertSnippetIntoBody(composeDraft.body, snippet.body, replaceRange ?? null);
      updateComposeDraft({ body: next });
      setSlashTrigger(null);
    },
    [composeDraft.body, updateComposeDraft]
  );

  const handleInsertSignOff = useCallback(
    (signOffText: string) => {
      const trimmed = composeDraft.body.trimEnd();
      const next = trimmed ? `${trimmed}\n\n${signOffText}` : `\n\n${signOffText}`;
      updateComposeDraft({ body: next });
    },
    [composeDraft.body, updateComposeDraft]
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
      updateComposeDraft({ body: insertSnippetIntoBody(composeDraft.body, res.formattedText) });
      pushToast({ text: 'Inserted free times', tone: 'done' });
    },
    [loadFreeTimes, composeDraft.body, updateComposeDraft, pushToast]
  );

  const handlePickContact = useCallback(
    (field: AddressFieldKind, contact: MailAddress) => {
      const current =
        field === 'to' ? composeDraft.to : field === 'cc' ? composeDraft.cc : composeDraft.bcc;
      const updated = applyContactPick(current, contact.email);
      updateComposeDraft({ [field]: updated });
      setHoveredSuggestion(null);
      setValidationError(null);
    },
    [composeDraft.to, composeDraft.cc, composeDraft.bcc, updateComposeDraft]
  );

  // Explicit AI compose assist (NEVER automatic — click/Enter only!)
  const handleWriteAiDraft = useCallback(async () => {
    const clean = aiLine.trim();
    if (!clean || isAiBusy || scheduling || !engineReady) return;
    const seq = ++aiSeqRef.current;
    const reqId = nextAiRequestId('compose');
    activeAiReqRef.current = { id: reqId, seq };
    setGenerating(true);
    setValidationError(null);
    setAiError(null);
    lastRewriteAttemptRef.current = handleWriteAiDraft;

    try {
      const res = await callV14ComposeDraft(
        bridge,
        {
          to: parseRecipients(composeDraft.to).valid,
          subject: composeDraft.subject || undefined,
          direction: clean,
          tone: activeToneId,
          writerOverride,
        },
        reqId
      );
      if (aiSeqRef.current !== seq) return;
      updateComposeDraft({
        line: clean,
        body: res.body || res.draft,
        subject: composeDraft.subject.trim() ? composeDraft.subject : res.subject,
      });
      setLastWriterUsed(res.modelUsed ? `${res.writerUsed} (${res.modelUsed})` : res.writerUsed);
      setUndoRewriteText(null);
    } catch (err) {
      if (aiSeqRef.current !== seq) return;
      const msg = err instanceof Error ? err.message : 'Could not write draft.';
      setAiError(msg);
      pushToast({ text: msg, tone: 'failed' });
    } finally {
      if (aiSeqRef.current === seq) {
        activeAiReqRef.current = null;
        setGenerating(false);
      }
    }
  }, [
    aiLine,
    isAiBusy,
    scheduling,
    engineReady,
    bridge,
    composeDraft.to,
    composeDraft.subject,
    activeToneId,
    writerOverride,
    updateComposeDraft,
    pushToast,
  ]);

  // Inline tone/instruction rewrite via v0.14 `writing.rewrite`
  const handleRewriteBody = useCallback(
    async (params: { instruction: string; toneId?: string; label: string }) => {
      const currentBody = composeDraft.body;
      if (!currentBody.trim() || isAiBusy || scheduling) return;
      const seq = ++aiSeqRef.current;
      const reqId = nextAiRequestId('rewrite');
      activeAiReqRef.current = { id: reqId, seq };
      setRewritingLabel(params.label);
      setAiError(null);
      if (params.toneId) setActiveToneId(params.toneId);
      lastRewriteAttemptRef.current = () => handleRewriteBody(params);

      try {
        const res = await callV14WritingRewrite(
          bridge,
          {
            text: currentBody,
            instruction: params.instruction,
            tone: params.toneId ?? activeToneId,
            writerOverride,
          },
          reqId
        );
        if (aiSeqRef.current !== seq) return;
        setUndoRewriteText(res.originalText || currentBody);
        updateComposeDraft({ body: res.text });
        setLastWriterUsed(res.modelUsed ? `${res.writerUsed} (${res.modelUsed})` : res.writerUsed);
      } catch (err) {
        if (aiSeqRef.current !== seq) return;
        const msg = err instanceof Error ? err.message : 'Could not rewrite draft.';
        setAiError(msg);
        pushToast({ text: msg, tone: 'failed' });
      } finally {
        if (aiSeqRef.current === seq) {
          activeAiReqRef.current = null;
          setRewritingLabel(null);
        }
      }
    },
    [
      composeDraft.body,
      isAiBusy,
      scheduling,
      bridge,
      activeToneId,
      writerOverride,
      updateComposeDraft,
      pushToast,
    ]
  );

  const handleSelectToneStarter = useCallback(
    (starter: WritingToneStarter) => {
      setActiveToneId(starter.id);
      if (composeDraft.body.trim()) {
        void handleRewriteBody({
          instruction: starter.title,
          toneId: starter.id,
          label: starter.title,
        });
      }
    },
    [composeDraft.body, handleRewriteBody]
  );

  const handleUndoRewrite = useCallback(() => {
    if (undoRewriteText === null) return;
    updateComposeDraft({ body: undoRewriteText });
    setUndoRewriteText(null);
  }, [undoRewriteText, updateComposeDraft]);

  // Validation before Send or Send Later (macOS Compose.swift:304 parity)
  const getBlocker = useCallback((): string | null => {
    const toRead = parseRecipients(composeDraft.to);
    const ccRead = parseRecipients(composeDraft.cc);
    const bccRead = parseRecipients(composeDraft.bcc);
    const firstBad = [...toRead.invalid, ...ccRead.invalid, ...bccRead.invalid][0];
    if (firstBad) return `“${firstBad.slice(0, 60)}” isn't a valid email address.`;
    if (toRead.valid.length === 0 && ccRead.valid.length === 0 && bccRead.valid.length === 0) {
      return 'Add at least one recipient.';
    }
    if (!composeDraft.subject.trim()) {
      return 'Give it a subject.';
    }
    if (!composeDraft.body.trim() && composeDraft.files.length === 0) {
      return 'Write a message or attach a file first.';
    }
    if (accounts.length > 0 && !currentAccount) {
      return 'Choose an account to send from.';
    }
    if (overAttachmentLimit) {
      return 'Attachments exceed the 25 MB limit. Remove a file before sending.';
    }
    return null;
  }, [
    composeDraft.to,
    composeDraft.cc,
    composeDraft.bcc,
    composeDraft.subject,
    composeDraft.body,
    composeDraft.files.length,
    accounts.length,
    currentAccount,
    overAttachmentLimit,
  ]);

  // Send (explicit user action -> starts Undo Send countdown toast in AppContext)
  const handleSendClick = useCallback(
    async (opts?: { skipAttachmentCheck?: boolean }) => {
      if (isAiBusy || scheduling) return;
      const blocker = getBlocker();
      if (blocker) {
        setValidationError(blocker);
        return;
      }
      if (
        !opts?.skipAttachmentCheck &&
        composeDraft.files.length === 0 &&
        mentionsAttachment(composeDraft.body)
      ) {
        setMissingAttachmentPrompt(true);
        setValidationError(null);
        return;
      }
      setMissingAttachmentPrompt(false);
      setValidationError(null);
      await sendNewEmail({ skipAttachmentCheck: opts?.skipAttachmentCheck ?? false });
    },
    [
      isAiBusy,
      scheduling,
      getBlocker,
      composeDraft.files.length,
      composeDraft.body,
      sendNewEmail,
    ]
  );

  // Send Later (skips Undo Send hold per CONTRACT.md)
  const handleScheduleSend = useCallback(
    async (sendAtIso: string, opts?: { skipAttachmentCheck?: boolean }) => {
      if (isAiBusy || scheduling) return;
      const blocker = getBlocker();
      if (blocker) {
        setSendLaterOpen(false);
        setValidationError(blocker);
        return;
      }
      setScheduling(true);
      setValidationError(null);
      try {
        await scheduleSend({
          sendAt: sendAtIso,
          kind: 'newEmail',
          skipAttachmentCheck: opts?.skipAttachmentCheck,
        });
        setSendLaterOpen(false);
      } finally {
        setScheduling(false);
      }
    },
    [isAiBusy, scheduling, getBlocker, scheduleSend]
  );

  // Save draft explicitly
  const handleSaveDraft = useCallback(async () => {
    if (scheduling) return;
    try {
      await bridge.mail.draftsSaveNewEmail({
        ...composeDraft,
        to: tidyAddressList(composeDraft.to),
        cc: tidyAddressList(composeDraft.cc),
        bcc: tidyAddressList(composeDraft.bcc),
      });
      await closeCompose(false);
      pushToast({ text: 'Draft saved', tone: 'done' });
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not save draft.',
        tone: 'failed',
      });
    }
  }, [scheduling, bridge, composeDraft, closeCompose, pushToast]);

  // Keyboard shortcuts inside composer (accept Ctrl everywhere + Cmd on macOS preview — UX-021)
  const handleContainerKeyDown = useCallback(
    (event: React.KeyboardEvent<HTMLDivElement>) => {
      if (event.nativeEvent.isComposing || event.keyCode === 229) return;
      const mod =
        (event.ctrlKey && !event.metaKey) ||
        (isMacPlatform() && event.metaKey && !event.ctrlKey);

      if (mod && event.key === 'Enter') {
        event.preventDefault();
        event.stopPropagation();
        if (event.shiftKey) {
          if (!isAiBusy && !scheduling && !overAttachmentLimit) {
            setSendLaterOpen((prev) => !prev);
          }
        } else if (missingAttachmentPrompt) {
          void handleSendClick({ skipAttachmentCheck: true });
        } else {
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
          void closeCompose(false);
        }
      }
    },
    [
      isAiBusy,
      scheduling,
      overAttachmentLimit,
      missingAttachmentPrompt,
      handleSendClick,
      sendLaterOpen,
      slashTrigger,
      closeCompose,
    ]
  );

  // Also listen for global `woozy:compose-shortcut` events from App.tsx when ComposeModal is open
  useEffect(() => {
    if (!isOpen || typeof window === 'undefined') return;
    const onGlobalComposeShortcut = (event: Event): void => {
      const action = (event as CustomEvent<{ action?: string } | null>).detail?.action;
      if (action === 'toggleSendLater') {
        if (!isAiBusy && !scheduling && !overAttachmentLimit) {
          setSendLaterOpen((prev) => !prev);
        }
      } else if (action === 'sendActiveDraft') {
        if (missingAttachmentPrompt) {
          void handleSendClick({ skipAttachmentCheck: true });
        } else {
          void handleSendClick();
        }
      }
    };
    window.addEventListener('woozy:compose-shortcut', onGlobalComposeShortcut);
    return () => window.removeEventListener('woozy:compose-shortcut', onGlobalComposeShortcut);
  }, [
    isOpen,
    isAiBusy,
    scheduling,
    overAttachmentLimit,
    missingAttachmentPrompt,
    handleSendClick,
  ]);

  // Editor keydown for Slash Snippets navigation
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

  // Drag-and-drop files onto the composer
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

  if (!isOpen) return null;

  const titleTypo = resolveRoleTypography(ink, 'title', ink.face.boldWeight, 'display');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  // Strictly Windows keycap strings (zero Mac Command glyphs)
  const sendShortcut = formatShortcut('Mod+Enter', 'windows');
  const sendLaterShortcut = formatShortcut('Mod+Shift+Enter', 'windows');

  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeWidth = boxEdgeWidth(ink, STROKE.edge(ink));

  const renderSuggestions = (field: AddressFieldKind): React.ReactElement | null => {
    if (focusedAddress !== field || activeSuggestions.length === 0) return null;
    return (
      <div
        role="listbox"
        aria-label={`${field.toUpperCase()} contact suggestions`}
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.hair,
          paddingLeft: LABEL_COL_WIDTH + SPACE.m - EDGE.word,
        }}
      >
        {activeSuggestions.map((contact, idx) => {
          const isHovered = hoveredSuggestion === contact.email;
          const highlighted = isHovered || (hoveredSuggestion === null && idx === 0);
          return (
            <button
              key={contact.email}
              type="button"
              role="option"
              aria-selected={highlighted}
              onMouseDown={(e) => e.preventDefault()}
              onClick={() => handlePickContact(field, contact)}
              onMouseEnter={() => setHoveredSuggestion(contact.email)}
              onMouseLeave={() =>
                setHoveredSuggestion((prev) => (prev === contact.email ? null : prev))
              }
              className="woozy-focusable"
              style={{
                display: 'flex',
                alignItems: 'baseline',
                gap: SPACE.s,
                minHeight: HEIGHT.regular - 2,
                padding: `0 ${EDGE.word}px`,
                border: 'none',
                borderRadius: ink.radius.control,
                backgroundColor: highlighted ? rgbaToCss(ink.wash) : 'transparent',
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span
                style={{
                  fontFamily: bodyTypo.fontFamily,
                  fontSize: bodyTypo.fontSizePx,
                  color: rgbaToCss(ink.primary),
                  whiteSpace: 'nowrap',
                }}
              >
                {contact.displayName}
              </span>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                  flex: 1,
                }}
              >
                {contact.email}
              </span>
              {idx === 0 && <KeyCap text="Enter" />}
            </button>
          );
        })}
      </div>
    );
  };

  const renderFormRow = (label: string, content: React.ReactNode): React.ReactElement => (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        width: '100%',
      }}
    >
      <span
        style={{
          width: LABEL_COL_WIDTH,
          flexShrink: 0,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </span>
      <div style={{ flex: 1, minWidth: 0 }}>{content}</div>
    </div>
  );

  const composerSurface = (
    <div
      role={presentation === 'modal' ? 'dialog' : 'region'}
      aria-modal={presentation === 'modal' ? true : undefined}
      aria-label={isForwardMode ? 'Forward email' : 'New email'}
      data-testid="compose-modal"
      onKeyDown={handleContainerKeyDown}
      onDragOver={handleDragOver}
      onDragLeave={handleDragLeave}
      onDrop={handleDrop}
      className={
        className
          ? `${presentation === 'modal' ? 'woozy-animate-modal' : 'woozy-animate-view'} ${className}`
          : presentation === 'modal'
            ? 'woozy-animate-modal'
            : 'woozy-animate-view'
      }
      style={{
        display: 'flex',
        flexDirection: 'column',
        width: '100%',
        maxWidth: presentation === 'modal' ? 680 : 720,
        maxHeight: presentation === 'modal' ? 'calc(100vh - 48px)' : '100%',
        backgroundColor: rgbaToCss(ink.paper),
        borderRadius: presentation === 'modal' ? ink.radius.modal : ink.radius.sheet,
        border:
          presentation === 'modal'
            ? `${edgeWidth}px solid ${rgbaToCss(edgeColor)}`
            : undefined,
        boxShadow:
          presentation === 'modal' ? shadowsToCss(ink.modalShadows) : undefined,
        outline: dragOver ? `${STROKE.focus}px dashed ${rgbaToCss(ink.accent)}` : undefined,
        outlineOffset: dragOver ? -SPACE.xs : undefined,
        overflow: 'hidden',
        ...style,
      }}
    >
      {fileInputElement}

      {/* Header toolbar: title + AI Writer Picker + visible Close (X) button in modal mode */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.m,
          minHeight: HEIGHT.regular + SPACE.l * 2,
          padding: `${SPACE.l}px ${EDGE.gutter}px ${SPACE.m}px`,
          borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
          flexShrink: 0,
        }}
      >
        {compact && presentation === 'sheet' && (
          <GlassIconButton
            icon="chevron.left"
            label="Back to inbox"
            help="Back, Esc. Draft is kept."
            onClick={() => void closeCompose(false)}
          />
        )}
        <h2
          className="woozy-type-title"
          style={{
            margin: 0,
            flex: 1,
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            letterSpacing: titleTypo.letterSpacingPx,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          {isForwardMode ? 'Forward' : 'New email'}
        </h2>

        <AIWriterPicker
          value={writerOverride}
          onChange={setWriterOverride}
          disabled={isAiBusy || scheduling}
          compact={compact}
        />

        {presentation === 'modal' && (
          <IconButton
            icon="xmark"
            label="Close and keep draft"
            help="Close and keep draft, Esc"
            onClick={() => void closeCompose(false)}
          />
        )}
      </div>

      {/* Scrollable form fields & editor */}
      <div
        style={{
          flex: 1,
          overflowY: 'auto',
          padding: `${SPACE.l}px ${EDGE.gutter}px ${SPACE.xl}px`,
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.m,
        }}
      >
        {/* v0.14.3 AI Health Alert Banner */}
        <AIHealthAlertBanner alert={aiHealthAlert} />

        {/* From account MenuWord with account dot */}
        {accounts.length > 0 &&
          renderFormRow(
            'From',
            <MenuWord
              label="From"
              value={currentAccount?.id ?? ''}
              title={currentAccount?.label ?? 'Pick an account'}
              tail={currentAccount ? `, ${currentAccount.email}` : undefined}
              dot={currentAccount ? accountDot(ink, currentAccount.colorIndex) : undefined}
              typeStyle="body"
              options={accountOptions}
              disabled={scheduling}
              onChange={(accountId) => updateComposeDraft({ accountId })}
            />
          )}

        {/* To row + expandable Cc / Bcc toggles */}
        <div style={{ display: 'flex', flexDirection: 'column' }}>
          {renderFormRow(
            'To',
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
              <div style={{ flex: 1, minWidth: 0 }}>
                <LineField
                  label="To"
                  value={composeDraft.to}
                  onChange={(val) => {
                    updateComposeDraft({ to: val });
                    setValidationError(null);
                  }}
                  placeholder="Name or address"
                  autoFocus
                  disabled={scheduling}
                  onFocus={() => setFocusedAddress('to')}
                  onBlur={() => {
                    setFocusedAddress((prev) => (prev === 'to' ? null : prev));
                    updateComposeDraft({ to: tidyAddressList(composeDraft.to) });
                  }}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && activeSuggestions.length > 0) {
                      e.preventDefault();
                      handlePickContact('to', activeSuggestions[0]);
                    }
                  }}
                />
              </div>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.l, flexShrink: 0 }}>
                {!composeDraft.showsCc && (
                  <TextButton
                    title="Cc"
                    tone="quiet"
                    help="Add Cc recipients"
                    onClick={() => updateComposeDraft({ showsCc: true })}
                  />
                )}
                {!composeDraft.showsBcc && (
                  <TextButton
                    title="Bcc"
                    tone="quiet"
                    help="Add Bcc recipients (hidden from other recipients)"
                    onClick={() => updateComposeDraft({ showsBcc: true })}
                  />
                )}
              </div>
            </div>
          )}
          {renderSuggestions('to')}

          {unknownToAddresses.length > 0 && (
            <span
              style={{
                paddingLeft: LABEL_COL_WIDTH + SPACE.m,
                marginTop: SPACE.xs,
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {unknownToAddresses.length === 1
                ? 'New address'
                : `${unknownToAddresses.length} new addresses`}
            </span>
          )}
        </div>

        {/* Expandable Cc row */}
        {composeDraft.showsCc && (
          <>
            {renderFormRow(
              'Cc',
              <LineField
                label="Cc"
                value={composeDraft.cc}
                onChange={(val) => {
                  updateComposeDraft({ cc: val });
                  setValidationError(null);
                }}
                placeholder="Name or address"
                autoFocus
                disabled={scheduling}
                onFocus={() => setFocusedAddress('cc')}
                onBlur={() => {
                  setFocusedAddress((prev) => (prev === 'cc' ? null : prev));
                  updateComposeDraft({ cc: tidyAddressList(composeDraft.cc) });
                }}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && activeSuggestions.length > 0) {
                    e.preventDefault();
                    handlePickContact('cc', activeSuggestions[0]);
                  }
                }}
              />
            )}
            {renderSuggestions('cc')}
          </>
        )}

        {/* Expandable Bcc row */}
        {composeDraft.showsBcc && (
          <>
            {renderFormRow(
              'Bcc',
              <LineField
                label="Bcc"
                value={composeDraft.bcc}
                onChange={(val) => {
                  updateComposeDraft({ bcc: val });
                  setValidationError(null);
                }}
                placeholder="Nobody else sees these"
                autoFocus
                disabled={scheduling}
                onFocus={() => setFocusedAddress('bcc')}
                onBlur={() => {
                  setFocusedAddress((prev) => (prev === 'bcc' ? null : prev));
                  updateComposeDraft({ bcc: tidyAddressList(composeDraft.bcc) });
                }}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && activeSuggestions.length > 0) {
                    e.preventDefault();
                    handlePickContact('bcc', activeSuggestions[0]);
                  }
                }}
              />
            )}
            {renderSuggestions('bcc')}
          </>
        )}

        {/* Subject row */}
        {renderFormRow(
          'Subject',
          <LineField
            label="Subject"
            value={composeDraft.subject}
            onChange={(val) => {
              updateComposeDraft({ subject: val });
              setValidationError(null);
            }}
            placeholder="What it is about"
            disabled={scheduling}
          />
        )}

        {/* Optional explicit AI assist sentence (NEVER runs automatically; provider-agnostic copy) */}
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: SPACE.s,
            paddingTop: SPACE.s,
          }}
        >
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
              whiteSpace: 'nowrap',
            }}
          >
            Email{' '}
            <span
              style={{
                color: rgbaToCss(composeDraft.to.trim() ? ink.primary : ink.secondary),
              }}
            >
              {recipientPreviewName}
            </span>
            , saying
          </span>
          <div style={{ flex: '1 1 220px', minWidth: 180 }}>
            <LineField
              label="Say what this email should say"
              value={aiLine}
              onChange={(val) => {
                setAiLine(val);
                updateComposeDraft({ line: val });
              }}
              placeholder="what you want to say…"
              typeStyle="note"
              disabled={!engineReady || isAiBusy || scheduling}
              onKeyDown={(e) => {
                if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
                  if (aiLine.trim()) {
                    e.preventDefault();
                    void handleWriteAiDraft();
                  }
                }
              }}
            />
          </div>
          {generating ? (
            <TextButton
              title="Stop"
              tone="accent"
              help="Stop drafting. Your own words stay."
              onClick={stopAiWork}
            />
          ) : (
            <TextButton
              title="Write draft"
              tone="accent"
              disabled={!engineReady || !aiLine.trim() || isAiBusy || scheduling}
              help="Ask AI to write an editable draft from your prompt"
              onClick={() => void handleWriteAiDraft()}
            />
          )}
        </div>

        {/* Body BoxField + Portalled Slash Snippets Picker + Voice Profile sign-off preview */}
        <div
          ref={bodyWrapRef}
          style={{ position: 'relative', display: 'flex', flexDirection: 'column', gap: SPACE.xs }}
        >
          {generating && (
            <div
              role="status"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: SPACE.s,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              <ProgressDot decorative />
              <span>Writing draft…</span>
              <TextButton
                title="Stop"
                tone="accent"
                size="compact"
                onClick={stopAiWork}
              />
            </div>
          )}

          <BoxField
            label="Email body"
            value={composeDraft.body}
            onChange={handleBodyChange}
            placeholder="Write your email, or type / for snippets…"
            multiline
            minHeight={200}
            rows={8}
            disabled={scheduling}
            onKeyDown={handleEditorKeyDown}
          />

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
                      zIndex: 115,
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

          <VoiceSignOffPreview
            voiceProfile={voiceProfile}
            accountSignature={accountSignature}
            bodyText={composeDraft.body}
            onInsertSignOff={handleInsertSignOff}
            disabled={isAiBusy || scheduling}
          />
        </div>

        {/* v0.14.3 Writing Tone Chips + Quick Rewrite (`Shorter`, `Warmer`, `Direct`, `Polish`, custom + Undo rewrite) */}
        <WritingToneChips
          tones={tones}
          activeToneId={activeToneId}
          onSelectTone={handleSelectToneStarter}
          hasText={composeDraft.body.trim().length > 0}
          onRewrite={handleRewriteBody}
          busyLabel={rewritingLabel}
          onStopRewrite={stopAiWork}
          canUndoRewrite={undoRewriteText !== null}
          onUndoRewrite={handleUndoRewrite}
          disabled={!engineReady || generating || scheduling}
        />

        {lastWriterUsed && (
          <div
            data-testid="compose-writer-attribution"
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Drafted by {lastWriterUsed}
          </div>
        )}

        {/* Inline AI error recovery card with Try again + AI Settings (Panes.swift:367-375) */}
        {aiError && (
          <InfoCard tone="red" style={{ marginLeft: 0, marginRight: 0, width: '100%' }}>
            <div
              role="alert"
              style={{
                display: 'flex',
                flexWrap: 'wrap',
                alignItems: 'center',
                gap: SPACE.s,
              }}
            >
              <span
                style={{
                  flex: 1,
                  minWidth: 160,
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.primary),
                }}
              >
                {aiError}
              </span>
              {lastRewriteAttemptRef.current && (
                <TextButton
                  title="Try again"
                  tone="accent"
                  size="compact"
                  onClick={() => void lastRewriteAttemptRef.current?.()}
                />
              )}
              <TextButton
                title="AI Settings"
                tone="quiet"
                size="compact"
                onClick={() => openSettings('writing')}
              />
            </div>
          </InfoCard>
        )}

        {/* Attachments bar */}
        <AttachmentsBar
          files={composeDraft.files}
          onRemove={handleRemoveFile}
          disabled={scheduling}
        />

        {/* Missing Attachment Guardrail */}
        {missingAttachmentPrompt && (
          <MissingAttachmentCard
            onAttach={() => void openFilePicker()}
            onSendAnyway={() => void handleSendClick({ skipAttachmentCheck: true })}
          />
        )}

        {/* Validation error */}
        {validationError && (
          <span
            role="alert"
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.red),
            }}
          >
            {validationError}
          </span>
        )}
      </div>

      {/* Action footer */}
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: SPACE.m,
          padding: `${SPACE.m}px ${EDGE.gutter}px ${SPACE.l}px`,
          borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
          flexShrink: 0,
        }}
      >
        <MailButton
          title="Send"
          icon="arrowshape.turn.up.right"
          size="regular"
          help={`Send, ${sendShortcut}`}
          disabled={isAiBusy || scheduling || overAttachmentLimit}
          onClick={() => void handleSendClick()}
        />

        {/* Send later button + portalled viewport-clamped SendLaterPopover (UX-042) */}
        <div ref={sendLaterAnchorRef} style={{ position: 'relative', display: 'inline-flex' }}>
          <TextButton
            title="Send later"
            tone="quiet"
            size="regular"
            icon="clock"
            disabled={isAiBusy || scheduling || overAttachmentLimit}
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
                  <div
                    style={{
                      position: 'fixed',
                      left,
                      bottom,
                      zIndex: 115,
                    }}
                  >
                    <SendLaterPopover
                      onSchedule={handleScheduleSend}
                      onClose={() => setSendLaterOpen(false)}
                      anchorRef={sendLaterAnchorRef}
                      bodyText={composeDraft.body}
                      attachmentCount={composeDraft.files.length}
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

        <IconButton
          icon="paperclip"
          label="Attach files"
          help="Attach files (or drop files here)"
          disabled={scheduling}
          onClick={() => void openFilePicker()}
        />

        <SnippetsMenuButton
          snippets={snippets}
          onSelectSnippet={(s) => handleInsertSnippet(s)}
          onManageSnippets={() => openSettings('writing')}
          disabled={scheduling}
        />

        {preferences.showsCalendar && (
          <FreeTimesMenuButton
            onPickRange={handlePickFreeTimes}
            disabled={scheduling}
          />
        )}

        <div style={{ flex: 1, minWidth: SPACE.s }} />

        {autoSavedHint && (
          <span
            data-testid="compose-autosave-hint"
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {autoSavedHint}
          </span>
        )}

        <TextButton
          title="Save draft"
          tone="quiet"
          size="regular"
          disabled={scheduling}
          help="Save this draft and close"
          onClick={() => void handleSaveDraft()}
        />

        <TextButton
          title="Discard"
          tone="destructive"
          size="regular"
          disabled={scheduling}
          help="Discard this draft"
          onClick={() => void closeCompose(true)}
        />
      </div>
    </div>
  );

  if (presentation === 'sheet') {
    return composerSurface;
  }

  return (
    <div
      data-testid="compose-modal-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) {
          void closeCompose(false);
        }
      }}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 90,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: SPACE.xl,
        backgroundColor:
          !ink.isDark && ink.style.loud === null
            ? 'rgba(15, 23, 42, 0.22)'
            : rgbaToCss(ink.veil),
        backdropFilter: reduceTransparency ? undefined : 'blur(3px)',
        WebkitBackdropFilter: reduceTransparency ? undefined : 'blur(3px)',
      }}
    >
      {composerSurface}
    </div>
  );
}
