// New Email & Forward composer modal/sheet with From MenuWord (account dot), expandable To/Cc/Bcc with contact autocomplete, Subject, optional explicit AI assist, BoxField body, Voice Profile sign-off preview, Snippets, Attachments + Missing Attachment guardrail, Undo Send, Send Later, Save Draft, and Discard.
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
  readonly className?: string;
  readonly style?: CSSProperties;
}

const LABEL_COL_WIDTH = 64;

export function ComposeModal({
  open: openProp,
  isForward: isForwardProp,
  presentation = 'modal',
  compact = false,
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
    generateComposeDraft,
    closeCompose,
    sendNewEmail,
    scheduleSend,
    loadFreeTimes,
    openSettings,
    pushToast,
  } = useApp();

  const isOpen = openProp ?? composeOpen;

  const [focusedAddress, setFocusedAddress] = useState<AddressFieldKind | null>(null);
  const [hoveredSuggestion, setHoveredSuggestion] = useState<string | null>(null);
  const [aiLine, setAiLine] = useState(composeDraft.line ?? '');
  const [generating, setGenerating] = useState(false);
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

  // Sync local AI prompt line when compose opens fresh or restores a draft, and restore focus on close.
  useEffect(() => {
    if (isOpen) {
      if (typeof document !== 'undefined' && document.activeElement instanceof HTMLElement) {
        previousFocusRef.current = document.activeElement;
      }
      setAiLine(composeDraft.line ?? '');
      setValidationError(null);
      setMissingAttachmentPrompt(false);
      setSendLaterOpen(false);
      setSlashTrigger(null);
    } else if (previousFocusRef.current) {
      const prev = previousFocusRef.current;
      previousFocusRef.current = null;
      if (prev.isConnected && typeof prev.focus === 'function') {
        requestAnimationFrame(() => {
          if (prev.isConnected) prev.focus();
        });
      }
    }
  }, [isOpen]); // eslint-disable-line react-hooks/exhaustive-deps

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
  const engineReady = engineStatus.state === 'ready';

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
    generating || scheduling
  );

  // Body editor updates (`;shortcut ` expansion & `/` slash snippet trigger)
  const handleBodyChange = useCallback(
    (nextText: string) => {
      setValidationError(null);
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
      setSlashTrigger(detectSlashSnippetQuery(nextText, nextText.length));
    },
    [snippets, updateComposeDraft, missingAttachmentPrompt]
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
    if (!clean || generating || scheduling || !engineReady) return;
    setGenerating(true);
    setValidationError(null);
    try {
      await generateComposeDraft(clean);
    } finally {
      setGenerating(false);
    }
  }, [aiLine, generating, scheduling, engineReady, generateComposeDraft]);

  // Validation before Send or Send Later
  const getBlocker = useCallback((): string | null => {
    const toRead = parseRecipients(composeDraft.to);
    const ccRead = parseRecipients(composeDraft.cc);
    const bccRead = parseRecipients(composeDraft.bcc);
    const firstBad = [...toRead.invalid, ...ccRead.invalid, ...bccRead.invalid][0];
    if (firstBad) return `“${firstBad.slice(0, 60)}” isn't a valid email address.`;
    if (toRead.valid.length === 0 && ccRead.valid.length === 0 && bccRead.valid.length === 0) {
      return 'Add at least one recipient.';
    }
    if (!composeDraft.subject.trim() && !composeDraft.body.trim()) {
      return 'Add a subject or write a message first.';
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
    accounts.length,
    currentAccount,
    overAttachmentLimit,
  ]);

  // Send (explicit user action -> starts Undo Send countdown toast in AppContext)
  const handleSendClick = useCallback(
    async (opts?: { skipAttachmentCheck?: boolean }) => {
      if (generating || scheduling) return;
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
      generating,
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
      if (generating || scheduling) return;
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
    [generating, scheduling, getBlocker, scheduleSend]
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
          if (!generating && !scheduling && !overAttachmentLimit) {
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
      generating,
      scheduling,
      overAttachmentLimit,
      missingAttachmentPrompt,
      handleSendClick,
      sendLaterOpen,
      slashTrigger,
      closeCompose,
    ]
  );

  // Also listen for global `woozy:compose-shortcut` events from App.tsx so Ctrl/Cmd+Enter & Shift+Enter
  // still work when focus moves outside the inner composer surface (UX-021).
  useEffect(() => {
    if (!isOpen || typeof window === 'undefined') return;
    const onGlobalComposeShortcut = (event: Event): void => {
      const action = (event as CustomEvent<{ action?: string } | null>).detail?.action;
      if (action === 'toggleSendLater') {
        if (!generating && !scheduling && !overAttachmentLimit) {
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
    generating,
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

  const sendShortcut = formatShortcut('Mod+Enter');
  const sendLaterShortcut = formatShortcut('Mod+Shift+Enter');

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

      {/* Header toolbar: single close/back button */}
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

        {/* Optional explicit AI assist sentence (NEVER runs automatically) */}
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
              label="Tell Claude what this email should say"
              value={aiLine}
              onChange={setAiLine}
              placeholder="what you want to say…"
              typeStyle="note"
              disabled={!engineReady || generating || scheduling}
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
          <TextButton
            title={generating ? 'Writing…' : 'Write draft'}
            tone="accent"
            busy={generating}
            disabled={!engineReady || !aiLine.trim() || generating || scheduling}
            help="Ask Claude to write an editable draft from your prompt"
            onClick={() => void handleWriteAiDraft()}
          />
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
            </div>
          )}

          <BoxField
            label="Email body"
            value={composeDraft.body}
            onChange={handleBodyChange}
            placeholder="Write your email, or type / for snippets…"
            multiline
            minHeight={210}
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
            disabled={generating || scheduling}
          />
        </div>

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
          disabled={generating || scheduling || overAttachmentLimit}
          onClick={() => void handleSendClick()}
        />

        {/* Send later button + portalled viewport-clamped SendLaterPopover (UX-042) */}
        <div ref={sendLaterAnchorRef} style={{ position: 'relative', display: 'inline-flex' }}>
          <TextButton
            title="Send later"
            tone="quiet"
            size="regular"
            icon="clock"
            disabled={generating || scheduling || overAttachmentLimit}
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
