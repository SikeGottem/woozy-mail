// Inline Reply Pane rendered inside the Reading Pane with Reply All toggle, explicit AI direction chips & custom prompt, BoxField + Voice Profile sign-off preview, Quick Adjust bar, Snippets picker, Attachments bar, safety guardrails, Undo Send, and Send Later.
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import {
  BoxField,
  Chip,
  IconButton,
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

const QUICK_ADJUST_PRESETS = ['Shorter', 'More formal', 'Friendlier'] as const;

export interface ReplyPaneProps {
  /** Thread row being replied to. Defaults to `openThreadDetail?.row` or matching row in `mailRows`. */
  readonly row?: InboxRow;
  /** Optional callback notified after a reply is sent or scheduled. */
  readonly onDidSend?: () => void;
  /** Optional callback if parent wants to scroll down to inspect a newly arrived message. */
  readonly onReviewNewerMessage?: () => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/**
 * Inline Reply Pane inside the Reading Pane.
 * Respects docs/DESIGN.md: NO duplicate close button inside this pane — the Reading Pane
 * toolbar holds the single close/back button (and Esc keeps the draft parked).
 */
export function ReplyPane({
  row: rowProp,
  onDidSend,
  onReviewNewerMessage,
  className,
  style,
}: ReplyPaneProps): React.ReactElement | null {
  const ink = useInk();
  const {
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
    generateReplyDraft,
    adjustReplyDraft,
    closeReplyPane,
    sendReply,
    scheduleSend,
    loadFreeTimes,
    openSettings,
    pushToast,
  } = useApp();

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

  const [customInstruction, setCustomInstruction] = useState('');
  const [activeDirection, setActiveDirection] = useState<string | null>(null);
  const [adjustInput, setAdjustInput] = useState('');
  const [activeAdjustLabel, setActiveAdjustLabel] = useState<string | null>(null);
  const [sendLaterOpen, setSendLaterOpen] = useState(false);
  const [scheduling, setScheduling] = useState(false);
  const [dragOver, setDragOver] = useState(false);
  const [slashTrigger, setSlashTrigger] = useState<SlashSnippetTrigger | null>(null);
  const [slashSelectedIndex, setSlashSelectedIndex] = useState(0);
  const [localError, setLocalError] = useState<string | null>(null);
  const pendingSendAfterNewerRef = useRef(false);

  const threadKey = replyDraft?.threadKey ?? row?.id ?? '';
  const bodyText = replyDraft?.text ?? '';
  const files = replyDraft?.files ?? [];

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

  const directions = row?.brief?.directions ?? [];
  const totalBytes = useMemo(() => totalAttachmentBytes(files), [files]);
  const overAttachmentLimit = totalBytes > ATTACHMENT_LIMIT_BYTES;
  const engineReady = engineStatus.state === 'ready';
  const hasWords = bodyText.trim().length > 0;
  const isGenerating = Boolean(replyDraft?.generating);
  const isAdjusting = Boolean(replyDraft?.adjusting);
  const isMaySent = Boolean(replyDraft?.maySent);

  // Sync activeDirection / activeAdjustLabel cleanup when async operations finish
  useEffect(() => {
    if (!isGenerating) setActiveDirection(null);
  }, [isGenerating]);

  useEffect(() => {
    if (!isAdjusting) setActiveAdjustLabel(null);
  }, [isAdjusting]);

  // Slash snippets matching current `/query`
  const slashMatches = useMemo(
    () => (slashTrigger ? filterSnippets(snippets, slashTrigger.query) : []),
    [slashTrigger, snippets]
  );

  useEffect(() => {
    setSlashSelectedIndex(0);
  }, [slashTrigger?.query]);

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
    isGenerating || scheduling
  );

  // Body changes: auto-expand `;shortcut ` & detect `/` slash snippet trigger
  const handleBodyChange = useCallback(
    (nextText: string) => {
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

      const trigger = detectSlashSnippetQuery(nextText, nextText.length);
      setSlashTrigger(trigger);
    },
    [snippets, updateReplyDraft, replyDraft?.missingAttachmentPrompt]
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

  // Explicit AI drafting (NEVER called automatically — click or Enter only!)
  const handleDraftDirection = useCallback(
    async (direction: string) => {
      const clean = direction.trim();
      if (!threadKey || !clean || isGenerating || !engineReady) return;
      setLocalError(null);
      setActiveDirection(clean);
      await generateReplyDraft(threadKey, clean);
    },
    [threadKey, isGenerating, engineReady, generateReplyDraft]
  );

  const handleDraftCustom = useCallback(async () => {
    const clean = customInstruction.trim();
    if (!threadKey || !clean || isGenerating || !engineReady) return;
    setLocalError(null);
    setActiveDirection(clean);
    await generateReplyDraft(threadKey, clean);
  }, [threadKey, customInstruction, isGenerating, engineReady, generateReplyDraft]);

  // Quick Adjust (keeps current reply text visible in BoxField while adjusting!)
  const handleAdjust = useCallback(
    async (instruction: string, label: string) => {
      const clean = instruction.trim();
      if (!clean || !hasWords || isAdjusting || isGenerating) return;
      setLocalError(null);
      setActiveAdjustLabel(label);
      await adjustReplyDraft(clean);
      if (label === 'custom') setAdjustInput('');
    },
    [hasWords, isAdjusting, isGenerating, adjustReplyDraft]
  );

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

  // Complete an explicit user "Send anyway" click right after `answering` commits to AppContext.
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

  // Keyboard shortcuts inside ReplyPane (accept Ctrl everywhere + Cmd on macOS preview — UX-021)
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

  // Also listen for global `woozy:compose-shortcut` events from App.tsx when ComposeModal is not open (UX-021).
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

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const sendShortcut = formatShortcut('Mod+Enter');
  const sendLaterShortcut = formatShortcut('Mod+Shift+Enter');

  const replyModeOptions = [
    {
      value: 'replyAll',
      label: recipients.hasOthers
        ? `Reply all (${recipients.everyoneLabel})`
        : `Reply all (${recipients.senderName})`,
    },
    {
      value: 'sender',
      label: `Reply to sender (${recipients.senderName})`,
    },
  ];

  const isCustomDrafting =
    isGenerating && activeDirection !== null && !directions.includes(activeDirection);
  const isCustomAdjusting =
    isAdjusting && activeAdjustLabel === 'custom';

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
        paddingTop: SPACE.l,
        borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        borderRadius: dragOver ? ink.radius.box : 0,
        outline: dragOver ? `${STROKE.focus}px dashed ${rgbaToCss(ink.accent)}` : undefined,
        outlineOffset: dragOver ? SPACE.xs : undefined,
        width: '100%',
        ...style,
      }}
    >
      {fileInputElement}

      {/* Top row: Reply All / Reply to sender toggle (NO duplicate close button per docs/DESIGN.md!) */}
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: SPACE.s,
        }}
      >
        <MenuWord
          label="Reply recipients mode"
          value={replyDraft.replyAll ? 'replyAll' : 'sender'}
          title={
            replyDraft.replyAll
              ? recipients.hasOthers
                ? `Reply all: ${recipients.everyoneLabel}`
                : `Reply to ${recipients.senderName}`
              : `Reply to ${recipients.senderName}`
          }
          typeStyle="body"
          options={replyModeOptions}
          disabled={scheduling}
          onChange={(val) => updateReplyDraft({ replyAll: val === 'replyAll' })}
        />

        {recipients.recipientLine && (
          <span
            title={replyDraft.replyAll ? recipients.recipientLine : recipients.senderEmail}
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
              maxWidth: '100%',
            }}
          >
            {replyDraft.replyAll ? recipients.recipientLine : recipients.senderEmail}
          </span>
        )}
      </div>

      {/* Direction chips (Chip(.choice)) + custom instruction line + Write reply button */}
      <div
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.s,
        }}
      >
        {directions.length > 0 && (
          <div
            role="group"
            aria-label="Reply directions"
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              gap: SPACE.xl,
              rowGap: SPACE.s,
            }}
          >
            {directions.map((direction) => {
              const isSelected =
                replyDraft.direction.trim().toLowerCase() === direction.trim().toLowerCase();
              const isChipBusy = isGenerating && activeDirection === direction;
              return (
                <Chip
                  key={direction}
                  kind="choice"
                  title={direction}
                  on={isSelected}
                  busy={isChipBusy}
                  disabled={!engineReady || (isGenerating && !isChipBusy) || scheduling}
                  help={`Write a reply: ${direction}`}
                  onClick={() => void handleDraftDirection(direction)}
                />
              );
            })}
          </div>
        )}

        {/* Custom instruction LineField + explicit Write reply button */}
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: SPACE.m,
          }}
        >
          <div style={{ flex: '1 1 240px', minWidth: 0 }}>
            <LineField
              label="Tell Claude what to say"
              value={customInstruction}
              onChange={setCustomInstruction}
              placeholder="Tell Claude what to say..."
              typeStyle="body"
              disabled={!engineReady || isGenerating || scheduling}
              onKeyDown={(e) => {
                if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
                  if (customInstruction.trim()) {
                    e.preventDefault();
                    void handleDraftCustom();
                  }
                }
              }}
            />
          </div>
          <TextButton
            title={isCustomDrafting ? 'Writing…' : 'Write reply'}
            tone="accent"
            busy={isCustomDrafting}
            disabled={!engineReady || !customInstruction.trim() || isGenerating || scheduling}
            help="Ask Claude to write a reply from your instruction, Enter"
            onClick={() => void handleDraftCustom()}
          />
        </div>

        {!engineReady && (
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              lineHeight: smallTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Claude AI drafting is unavailable right now — you can still write and send your reply below.
          </span>
        )}
      </div>

      {/* Multi-line BoxField editor + slash snippets picker + Voice Profile sign-off preview */}
      <div style={{ position: 'relative', display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
        {isGenerating && (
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
            <span>Writing reply…</span>
          </div>
        )}

        <BoxField
          label="Your reply"
          value={bodyText}
          onChange={handleBodyChange}
          placeholder="Write your reply, or type / for snippets…"
          multiline
          minHeight={136}
          rows={5}
          autoFocus
          disabled={scheduling}
          onKeyDown={handleEditorKeyDown}
        />

        {slashTrigger && (
          <div
            style={{
              position: 'absolute',
              top: '100%',
              left: 0,
              marginTop: SPACE.xs,
              zIndex: 75,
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
        )}

        {/* Voice Profile sign-off preview */}
        <VoiceSignOffPreview
          voiceProfile={voiceProfile}
          accountSignature={accountSignature}
          bodyText={bodyText}
          onInsertSignOff={handleInsertSignOff}
          disabled={isGenerating || scheduling}
        />
      </div>

      {/* Quick Adjust bar: Shorter, More formal, Friendlier + freeform Change it (keeps current text visible while adjusting!) */}
      {hasWords && !isGenerating && (
        <div
          aria-label="Quick adjust reply"
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: SPACE.l,
            rowGap: SPACE.s,
          }}
        >
          {QUICK_ADJUST_PRESETS.map((preset) => {
            const busyHere = isAdjusting && activeAdjustLabel === preset;
            return (
              <TextButton
                key={preset}
                title={busyHere ? 'Changing…' : preset}
                tone="accent"
                busy={busyHere}
                disabled={!engineReady || (isAdjusting && !busyHere) || scheduling}
                help={`Make the reply ${preset.toLowerCase()}`}
                onClick={() => void handleAdjust(preset, preset)}
              />
            );
          })}

          <div
            style={{
              flex: '1 1 180px',
              minWidth: 150,
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
            }}
          >
            <div style={{ flex: 1, minWidth: 0 }}>
              <LineField
                label="Say what to change"
                value={adjustInput}
                onChange={setAdjustInput}
                placeholder="or say what to change"
                typeStyle="note"
                disabled={!engineReady || isAdjusting || scheduling}
                onKeyDown={(e) => {
                  if (e.nativeEvent.isComposing || e.keyCode === 229) return;
                  if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey && !e.shiftKey) {
                    if (adjustInput.trim()) {
                      e.preventDefault();
                      void handleAdjust(adjustInput, 'custom');
                    }
                  }
                }}
              />
            </div>

            {isCustomAdjusting ? (
              <span
                role="status"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: SPACE.xs,
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                  whiteSpace: 'nowrap',
                }}
              >
                <ProgressDot decorative />
                <span>Changing…</span>
              </span>
            ) : (
              <TextButton
                title="Change it"
                tone="accent"
                disabled={!engineReady || !adjustInput.trim() || isAdjusting || scheduling}
                help="Apply your change to the reply, Enter"
                onClick={() => void handleAdjust(adjustInput, 'custom')}
              />
            )}
          </div>
        </div>
      )}

      {/* Attachments bar (Chip(.file) + >15 MB amber warning) */}
      <AttachmentsBar
        files={files}
        onRemove={handleRemoveFile}
        disabled={scheduling}
      />

      {/* Guardrail 1: Uncertain-send (`maySent`) */}
      {isMaySent && (
        <MaySentCard
          onSendAnyway={() => void handleSendClick({ sendAnyway: true })}
        />
      )}

      {/* Guardrail 2: Newer message arrived on thread while drafting (`SendFailure.newerMessage`) */}
      {!isMaySent && hasNewerMessage && (
        <NewerMessageCard
          senderName={recipients.senderName}
          onMarkReviewed={handleAcknowledgeNewer}
          onSendAnyway={handleSendAnywayAfterNewer}
        />
      )}

      {/* Guardrail 3: Missing Attachment Guardrail */}
      {replyDraft.missingAttachmentPrompt && (
        <MissingAttachmentCard
          onAttach={() => void openFilePicker()}
          onSendAnyway={() => void handleSendClick({ skipAttachmentCheck: true })}
        />
      )}

      {/* Local validation error */}
      {localError && (
        <span
          role="alert"
          style={{
            fontFamily: bodyTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.red),
          }}
        >
          {localError}
        </span>
      )}

      {/* Action footer: Send (Ctrl+Enter), Send later (Ctrl+Shift+Enter), Attach, Snippets, Free times, Spacer, Discard draft */}
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: SPACE.m,
          paddingTop: SPACE.xs,
        }}
      >
        <MailButton
          title="Send"
          icon="arrowshape.turn.up.right"
          size="regular"
          help={`Send, ${sendShortcut}`}
          disabled={!canSendPrimary}
          onClick={() => void handleSendClick()}
        />

        {/* Send later trigger + anchored SendLaterPopover */}
        <div style={{ position: 'relative', display: 'inline-flex' }}>
          <TextButton
            title="Send later"
            tone="quiet"
            size="regular"
            icon="clock"
            disabled={!canSendPrimary}
            help={`Send later, ${sendLaterShortcut}`}
            onClick={() => setSendLaterOpen((prev) => !prev)}
          />
          {sendLaterOpen && (
            <div
              style={{
                position: 'absolute',
                bottom: '100%',
                left: 0,
                marginBottom: SPACE.s,
                zIndex: 80,
              }}
            >
              <SendLaterPopover
                onSchedule={handleScheduleSend}
                onClose={() => setSendLaterOpen(false)}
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
          )}
        </div>

        <IconButton
          icon="paperclip"
          label="Attach files"
          help="Attach files (or drop files onto the reply)"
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

        <TextButton
          title="Discard draft"
          tone="destructive"
          size="regular"
          disabled={scheduling}
          help="Discard this reply draft"
          onClick={() => void closeReplyPane(true)}
        />
      </div>
    </section>
  );
}
