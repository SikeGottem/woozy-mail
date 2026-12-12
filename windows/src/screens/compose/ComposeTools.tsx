// Shared compose & reply sub-components: AttachmentsBar, native/web file picker hook, guardrail InfoCards, Voice Profile sign-off preview, Snippets picker, and Free Times menu.
import React, {
  useCallback,
  useEffect,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import { createPortal } from 'react-dom';
import {
  Chip,
  FloatingCard,
  InfoCard,
  MailIcon,
  ProgressDot,
  TextButton,
} from '../../components/ui';
import {
  EDGE,
  HEIGHT,
  ICON_SIZE,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  useInk,
} from '../../theme';
import type {
  ComposeFile,
  FreeTimesRange,
  ReplySnippet,
  VoiceProfile,
} from '../../types/models';
import {
  ATTACHMENT_LIMIT_BYTES,
  ATTACHMENT_WARN_BYTES,
  browserFilesToComposeFiles,
  formatFileSize,
  getElectronPlatformApi,
  pickedAttachmentsToComposeFiles,
  totalAttachmentBytes,
} from './composeHelpers';

// MARK: - Native Electron / Web File Picker Hook

export interface FilePickerHandle {
  readonly openFilePicker: () => Promise<void>;
  readonly fileInputElement: React.ReactElement;
}

/**
 * Provides Electron's native `window.woozy.platform.pickAttachments()` when running inside
 * Electron, seamlessly falling back to a hidden `<input type="file" multiple />` in browsers.
 */
export function useFilePicker(
  onAddFiles: (files: ComposeFile[]) => void,
  disabled = false
): FilePickerHandle {
  const inputRef = useRef<HTMLInputElement | null>(null);

  const openFilePicker = useCallback(async () => {
    if (disabled) return;
    const platform = getElectronPlatformApi();
    if (platform) {
      try {
        const picked = await platform.pickAttachments();
        if (Array.isArray(picked) && picked.length > 0) {
          onAddFiles(pickedAttachmentsToComposeFiles(picked));
        }
        return;
      } catch {
        // Fall through to browser file input fallback if Electron dialog fails.
      }
    }
    inputRef.current?.click();
  }, [disabled, onAddFiles]);

  const handleInputChange = useCallback(
    (event: React.ChangeEvent<HTMLInputElement>) => {
      const files = event.target.files;
      if (files && files.length > 0) {
        onAddFiles(browserFilesToComposeFiles(files));
      }
      // Reset input value so picking the same file again after removing still fires onChange.
      event.target.value = '';
    },
    [onAddFiles]
  );

  const fileInputElement = (
    <input
      ref={inputRef}
      type="file"
      multiple
      tabIndex={-1}
      aria-label="Attach files"
      data-testid="compose-file-input"
      onChange={handleInputChange}
      style={{ display: 'none' }}
    />
  );

  return { openFilePicker, fileInputElement };
}

// MARK: - Attachments Bar (Chip(.file) + >15 MB amber / >25 MB red warnings)

export interface AttachmentsBarProps {
  readonly files: readonly ComposeFile[];
  readonly onRemove: (fileId: string) => void;
  readonly disabled?: boolean;
  readonly style?: CSSProperties;
}

export function AttachmentsBar({
  files,
  onRemove,
  disabled = false,
  style,
}: AttachmentsBarProps): React.ReactElement | null {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  if (files.length === 0) return null;

  const totalBytes = totalAttachmentBytes(files);
  const overHardLimit = totalBytes > ATTACHMENT_LIMIT_BYTES;
  const overWarnLimit = totalBytes > ATTACHMENT_WARN_BYTES;
  const countWords =
    files.length === 1
      ? `1 file, ${formatFileSize(totalBytes)}`
      : `${files.length} files, ${formatFileSize(totalBytes)}`;

  return (
    <div
      aria-label="Attachments"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        width: '100%',
        ...style,
      }}
    >
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: SPACE.s,
        }}
      >
        {files.map((file) => {
          const isLargeFile = file.size > ATTACHMENT_WARN_BYTES;
          return (
            <Chip
              key={file.id}
              kind="file"
              icon="doc"
              title={file.name}
              detail={formatFileSize(file.size)}
              disabled={disabled}
              label={`Remove ${file.name}`}
              help={`Remove ${file.name} (${formatFileSize(file.size)})`}
              onClick={() => onRemove(file.id)}
              style={
                isLargeFile
                  ? {
                      border: `1px solid ${rgbaToCss(ink.amber)}`,
                    }
                  : undefined
              }
              trailing={
                <MailIcon
                  icon="xmark"
                  size={ICON_SIZE.inline}
                  weight={600}
                  color={rgbaToCss(isLargeFile ? ink.amber : ink.secondary)}
                />
              }
            />
          );
        })}
      </div>

      {overHardLimit ? (
        <InfoCard tone="red" style={{ marginLeft: 0, marginRight: 0, width: '100%' }}>
          <span
            role="alert"
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {countWords}. Exceeds the 25 MB limit — remove a file before sending.
          </span>
        </InfoCard>
      ) : overWarnLimit ? (
        <InfoCard tone="amber" style={{ marginLeft: 0, marginRight: 0, width: '100%' }}>
          <span
            role="status"
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {countWords}. Large attachment warning (over 15 MB) — some mail servers reject messages over 20–25 MB.
          </span>
        </InfoCard>
      ) : (
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {countWords}
        </span>
      )}
    </div>
  );
}

// MARK: - Guardrail InfoCards (Missing Attachment, Newer Message, Uncertain Send)

export interface MissingAttachmentCardProps {
  readonly onAttach: () => void;
  readonly onSendAnyway: () => void;
  readonly sendAnywayLabel?: string;
}

export function MissingAttachmentCard({
  onAttach,
  onSendAnyway,
  sendAnywayLabel = 'Send anyway',
}: MissingAttachmentCardProps): React.ReactElement {
  const ink = useInk();
  const bodyTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <InfoCard
      tone="amber"
      style={{ marginLeft: 0, marginRight: 0, width: '100%' }}
    >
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
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            lineHeight: bodyTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
            marginRight: SPACE.xs,
          }}
        >
          You mention an attachment, but no files are attached.
        </span>
        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.l }}>
          <TextButton title="Attach file" tone="accent" onClick={onAttach} />
          <TextButton title={sendAnywayLabel} tone="quiet" onClick={onSendAnyway} />
        </div>
      </div>
    </InfoCard>
  );
}

export interface MaySentCardProps {
  readonly onSendAnyway: () => void;
  readonly busy?: boolean;
}

export function MaySentCard({
  onSendAnyway,
  busy = false,
}: MaySentCardProps): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <InfoCard
      tone="amber"
      style={{ marginLeft: 0, marginRight: 0, width: '100%' }}
    >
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
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
            marginRight: SPACE.xs,
          }}
        >
          This reply may already have been sent. Check Sent before sending it again.
        </span>
        <TextButton
          title="Send anyway"
          tone="quiet"
          busy={busy}
          help="Check Sent first. This sends the reply again now."
          onClick={onSendAnyway}
        />
      </div>
    </InfoCard>
  );
}

export interface NewerMessageCardProps {
  readonly senderName: string;
  readonly onMarkReviewed: () => void;
  readonly onSendAnyway?: () => void;
}

export function NewerMessageCard({
  senderName,
  onMarkReviewed,
  onSendAnyway,
}: NewerMessageCardProps): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <InfoCard
      tone="amber"
      style={{ marginLeft: 0, marginRight: 0, width: '100%' }}
    >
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
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
            marginRight: SPACE.xs,
          }}
        >
          A newer message from {senderName} arrived while you were writing. Review it below before sending.
        </span>
        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.l }}>
          <TextButton
            title="I've read it"
            tone="accent"
            help="Acknowledge the newer message and continue drafting"
            onClick={onMarkReviewed}
          />
          {onSendAnyway && (
            <TextButton
              title="Send anyway"
              tone="quiet"
              help="Send this reply now without changing it"
              onClick={onSendAnyway}
            />
          )}
        </div>
      </div>
    </InfoCard>
  );
}

// MARK: - Voice Profile Sign-Off Preview

export type SignOffVariant = 'casual' | 'formal' | 'signature';

export interface VoiceSignOffPreviewProps {
  readonly voiceProfile: VoiceProfile;
  readonly accountSignature?: string | null;
  readonly bodyText: string;
  readonly onInsertSignOff: (signOffText: string) => void;
  readonly disabled?: boolean;
}

export function VoiceSignOffPreview({
  voiceProfile,
  accountSignature,
  bodyText,
  onInsertSignOff,
  disabled = false,
}: VoiceSignOffPreviewProps): React.ReactElement | null {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  const hasAccountSig = Boolean(accountSignature && accountSignature.trim().length > 0);
  const [variant, setVariant] = useState<SignOffVariant>(hasAccountSig ? 'signature' : 'casual');

  const activeSignOff =
    variant === 'signature' && hasAccountSig
      ? accountSignature!.trim()
      : variant === 'formal'
        ? voiceProfile.formalSignOff.trim()
        : voiceProfile.casualSignOff.trim();

  if (!activeSignOff && !voiceProfile.casualSignOff && !voiceProfile.formalSignOff) {
    return null;
  }

  const normalizedBody = bodyText.trim().toLowerCase();
  const normalizedSignOff = activeSignOff.toLowerCase();
  const alreadyIncluded =
    normalizedSignOff.length > 0 && normalizedBody.includes(normalizedSignOff);
  const singleLinePreview = activeSignOff.replace(/\r?\n+/g, ' ');

  return (
    <div
      aria-label="Voice profile sign-off preview"
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        justifyContent: 'space-between',
        gap: SPACE.s,
        paddingTop: SPACE.xs,
      }}
    >
      <div
        style={{
          display: 'inline-flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: SPACE.s,
          minWidth: 0,
        }}
      >
        <span
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            fontWeight: smallTypo.fontWeight,
            lineHeight: smallTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Sign-off:
        </span>
        <span
          data-testid="signoff-preview-text"
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
            fontStyle: 'italic',
          }}
        >
          {singleLinePreview}
        </span>
        <span
          aria-hidden="true"
          style={{
            display: 'inline-block',
            width: 'var(--ink-hairline)',
            height: 13,
            backgroundColor: rgbaToCss(ink.rule),
            marginLeft: SPACE.xs,
            marginRight: SPACE.xs,
            flexShrink: 0,
          }}
        />
        <span
          role="group"
          aria-label="Sign-off style"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: 2,
            padding: 2,
            borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
            backgroundColor: rgbaToCss(ink.wash),
          }}
        >
          {(
            [
              { id: 'casual' as const, label: 'Casual' },
              { id: 'formal' as const, label: 'Formal' },
              ...(hasAccountSig ? [{ id: 'signature' as const, label: 'Signature' }] : []),
            ]
          ).map((opt) => {
            const active = variant === opt.id;
            return (
              <button
                key={opt.id}
                type="button"
                aria-pressed={active}
                disabled={disabled}
                onClick={() => setVariant(opt.id)}
                className="woozy-focusable"
                style={{
                  padding: '2px 7px',
                  border: active ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}` : '1px solid transparent',
                  borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact - 2, 4),
                  backgroundColor: active ? rgbaToCss(ink.paper) : 'transparent',
                  color: rgbaToCss(active ? ink.primary : ink.secondary),
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  fontWeight: active ? 600 : 500,
                  lineHeight: 1.3,
                  cursor: disabled ? 'default' : 'pointer',
                  whiteSpace: 'nowrap',
                }}
              >
                {opt.label}
              </button>
            );
          })}
        </span>
      </div>

      {alreadyIncluded ? (
        <span
          style={{
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            lineHeight: smallTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Included in draft
        </span>
      ) : (
        <TextButton
          title="Insert sign-off"
          tone="accent"
          disabled={disabled || !activeSignOff}
          help={`Append "${singleLinePreview}" to the end of your draft`}
          onClick={() => onInsertSignOff(activeSignOff)}
        />
      )}
    </div>
  );
}

// MARK: - Reply Snippets Toolbar Popover Menu

export interface SnippetsMenuButtonProps {
  readonly snippets: readonly ReplySnippet[];
  readonly onSelectSnippet: (snippet: ReplySnippet) => void;
  readonly onManageSnippets?: () => void;
  readonly disabled?: boolean;
}

export function SnippetsMenuButton({
  snippets,
  onSelectSnippet,
  onManageSnippets,
  disabled = false,
}: SnippetsMenuButtonProps): React.ReactElement {
  const ink = useInk();
  const [open, setOpen] = useState(false);
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const boldNoteTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  useEffect(() => {
    if (!open) return;
    const onOutside = (event: MouseEvent): void => {
      const target = event.target as Node;
      if (wrapRef.current?.contains(target) || menuRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onEsc = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', onOutside);
    document.addEventListener('keydown', onEsc, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      document.removeEventListener('keydown', onEsc, true);
    };
  }, [open]);

  return (
    <div ref={wrapRef} style={{ position: 'relative', display: 'inline-flex' }}>
      <TextButton
        title="Snippets"
        tone="quiet"
        size="regular"
        icon="text.alignleft"
        help="Insert a reply snippet (or type / or ;shortcut)"
        disabled={disabled}
        onClick={() => setOpen((prev) => !prev)}
      />

      {open &&
        typeof document !== 'undefined' &&
        createPortal(
          (() => {
            const rect = wrapRef.current?.getBoundingClientRect();
            const vw = window.innerWidth || 1024;
            const vh = window.innerHeight || 768;
            const left = Math.max(8, Math.min(rect?.left ?? 24, vw - 288));
            const bottom = Math.max(8, vh - (rect?.top ?? vh - 64) + SPACE.s);
            return (
              <div
                ref={menuRef}
                style={{
                  position: 'fixed',
                  left,
                  bottom,
                  zIndex: 115,
                }}
              >
                <FloatingCard
                  width={276}
                  role="menu"
                  aria-label="Reply snippets"
                  style={{ padding: SPACE.s }}
                >
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      padding: `${SPACE.xs}px ${SPACE.s}px`,
                    }}
                  >
                    <span
                      style={{
                        fontFamily: boldNoteTypo.fontFamily,
                        fontSize: boldNoteTypo.fontSizePx,
                        fontWeight: boldNoteTypo.fontWeight,
                        color: rgbaToCss(ink.secondary),
                      }}
                    >
                      Reply snippets
                    </span>
                    <span
                      style={{
                        fontFamily: smallTypo.fontFamily,
                        fontSize: smallTypo.fontSizePx,
                        color: rgbaToCss(ink.secondary),
                      }}
                    >
                      Type / in editor
                    </span>
                  </div>

                  {snippets.length === 0 ? (
                    <div
                      style={{
                        padding: SPACE.s,
                        fontFamily: noteTypo.fontFamily,
                        fontSize: noteTypo.fontSizePx,
                        color: rgbaToCss(ink.secondary),
                      }}
                    >
                      No snippets yet.
                    </div>
                  ) : (
                    <div
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: SPACE.hair,
                        maxHeight: 220,
                        overflowY: 'auto',
                      }}
                    >
                      {snippets.map((snippet) => {
                        const isHovered = hoveredId === snippet.id;
                        return (
                          <button
                            key={snippet.id}
                            type="button"
                            role="menuitem"
                            onClick={() => {
                              onSelectSnippet(snippet);
                              setOpen(false);
                            }}
                            onMouseEnter={() => setHoveredId(snippet.id)}
                            onMouseLeave={() => setHoveredId((prev) => (prev === snippet.id ? null : prev))}
                            className="woozy-focusable"
                            style={{
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'flex-start',
                              gap: SPACE.hair,
                              width: '100%',
                              padding: `${SPACE.xs + 2}px ${SPACE.s}px`,
                              border: 'none',
                              borderRadius: ink.radius.compact,
                              backgroundColor: isHovered ? rgbaToCss(ink.hover) : 'transparent',
                              cursor: 'pointer',
                              textAlign: 'left',
                            }}
                          >
                            <div
                              style={{
                                display: 'flex',
                                alignItems: 'baseline',
                                justifyContent: 'space-between',
                                gap: SPACE.s,
                                width: '100%',
                              }}
                            >
                              <span
                                style={{
                                  fontFamily: boldNoteTypo.fontFamily,
                                  fontSize: boldNoteTypo.fontSizePx,
                                  fontWeight: boldNoteTypo.fontWeight,
                                  color: rgbaToCss(ink.primary),
                                }}
                              >
                                {snippet.name}
                              </span>
                              {snippet.shortcut && (
                                <span
                                  style={{
                                    fontFamily: 'var(--font-mono)',
                                    fontSize: smallTypo.fontSizePx,
                                    color: rgbaToCss(ink.secondary),
                                  }}
                                >
                                  {snippet.shortcut}
                                </span>
                              )}
                            </div>
                            <span
                              style={{
                                fontFamily: smallTypo.fontFamily,
                                fontSize: smallTypo.fontSizePx,
                                color: rgbaToCss(ink.secondary),
                                overflow: 'hidden',
                                textOverflow: 'ellipsis',
                                whiteSpace: 'nowrap',
                                maxWidth: '100%',
                              }}
                            >
                              {snippet.body}
                            </span>
                          </button>
                        );
                      })}
                    </div>
                  )}

                  {onManageSnippets && (
                    <>
                      <div
                        style={{
                          height: 'var(--ink-hairline)',
                          backgroundColor: rgbaToCss(ink.rule),
                          margin: `${SPACE.xs}px ${SPACE.s}px`,
                        }}
                      />
                      <div style={{ padding: `0 ${SPACE.s}px` }}>
                        <TextButton
                          title="Manage snippets…"
                          tone="accent"
                          onClick={() => {
                            setOpen(false);
                            onManageSnippets();
                          }}
                        />
                      </div>
                    </>
                  )}
                </FloatingCard>
              </div>
            );
          })(),
          document.body
        )}
    </div>
  );
}

// MARK: - Inline Slash (`/`) Reply Snippets Picker

export interface SlashSnippetPickerProps {
  readonly snippets: readonly ReplySnippet[];
  readonly query: string;
  readonly selectedIndex: number;
  readonly onHoverIndex: (index: number) => void;
  readonly onSelect: (snippet: ReplySnippet) => void;
  readonly onDismiss: () => void;
}

export function SlashSnippetPicker({
  snippets,
  query,
  selectedIndex,
  onHoverIndex,
  onSelect,
  onDismiss,
}: SlashSnippetPickerProps): React.ReactElement | null {
  const ink = useInk();
  const boldNoteTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <FloatingCard
      width={300}
      role="listbox"
      aria-label="Slash snippets picker"
      style={{ padding: SPACE.s }}
    >
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          padding: `${SPACE.hair}px ${SPACE.s}px ${SPACE.xs}px`,
        }}
      >
        <span
          style={{
            fontFamily: boldNoteTypo.fontFamily,
            fontSize: boldNoteTypo.fontSizePx,
            fontWeight: boldNoteTypo.fontWeight,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Snippets{query ? ` matching “/${query}”` : ''}
        </span>
        <TextButton title="Dismiss" tone="quiet" onClick={onDismiss} />
      </div>

      {snippets.length === 0 ? (
        <div
          style={{
            padding: SPACE.s,
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          No snippets match “/{query}”.
        </div>
      ) : (
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
          {snippets.map((snippet, index) => {
            const active = index === selectedIndex;
            return (
              <button
                key={snippet.id}
                type="button"
                role="option"
                aria-selected={active}
                onMouseDown={(e) => {
                  // Prevent textarea blur before selection inserts cleanly.
                  e.preventDefault();
                }}
                onClick={() => onSelect(snippet)}
                onMouseEnter={() => onHoverIndex(index)}
                className="woozy-focusable"
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'flex-start',
                  gap: SPACE.hair,
                  width: '100%',
                  padding: `${SPACE.xs + 2}px ${SPACE.s}px`,
                  border: 'none',
                  borderRadius: ink.radius.compact,
                  backgroundColor: active ? rgbaToCss(ink.wash) : 'transparent',
                  cursor: 'pointer',
                  textAlign: 'left',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'baseline',
                    justifyContent: 'space-between',
                    gap: SPACE.s,
                    width: '100%',
                  }}
                >
                  <span
                    style={{
                      fontFamily: boldNoteTypo.fontFamily,
                      fontSize: boldNoteTypo.fontSizePx,
                      fontWeight: boldNoteTypo.fontWeight,
                      color: rgbaToCss(ink.primary),
                    }}
                  >
                    {snippet.name}
                  </span>
                  {snippet.shortcut && (
                    <span
                      style={{
                        fontFamily: 'var(--font-mono)',
                        fontSize: smallTypo.fontSizePx,
                        color: rgbaToCss(ink.secondary),
                      }}
                    >
                      {snippet.shortcut}
                    </span>
                  )}
                </div>
                <span
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                    maxWidth: '100%',
                  }}
                >
                  {snippet.body}
                </span>
              </button>
            );
          })}
        </div>
      )}
    </FloatingCard>
  );
}

// MARK: - Free Times Menu Button

const FREE_TIME_RANGES: readonly { range: FreeTimesRange; label: string }[] = [
  { range: 'nextThreeWorkdays', label: 'Next 3 workdays' },
  { range: 'todayAndTomorrow', label: 'Today & tomorrow' },
  { range: 'thisWeek', label: 'This week' },
  { range: 'nextWeek', label: 'Next week' },
];

export interface FreeTimesMenuButtonProps {
  readonly onPickRange: (range: FreeTimesRange) => Promise<void>;
  readonly disabled?: boolean;
}

export function FreeTimesMenuButton({
  onPickRange,
  disabled = false,
}: FreeTimesMenuButtonProps): React.ReactElement {
  const ink = useInk();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [hovered, setHovered] = useState<FreeTimesRange | null>(null);
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  useEffect(() => {
    if (!open) return;
    const onOutside = (event: MouseEvent): void => {
      const target = event.target as Node;
      if (wrapRef.current?.contains(target) || menuRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onEsc = (event: KeyboardEvent): void => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', onOutside);
    document.addEventListener('keydown', onEsc, true);
    return () => {
      document.removeEventListener('mousedown', onOutside);
      document.removeEventListener('keydown', onEsc, true);
    };
  }, [open]);

  return (
    <div ref={wrapRef} style={{ position: 'relative', display: 'inline-flex' }}>
      <TextButton
        title="Free times"
        tone="quiet"
        size="regular"
        icon="calendar"
        help="Insert free times from your calendar"
        busy={busy}
        disabled={disabled}
        onClick={() => setOpen((prev) => !prev)}
      />

      {open &&
        typeof document !== 'undefined' &&
        createPortal(
          (() => {
            const rect = wrapRef.current?.getBoundingClientRect();
            const vw = window.innerWidth || 1024;
            const vh = window.innerHeight || 768;
            const left = Math.max(8, Math.min(rect?.left ?? 24, vw - 232));
            const bottom = Math.max(8, vh - (rect?.top ?? vh - 64) + SPACE.s);
            return (
              <div
                ref={menuRef}
                style={{
                  position: 'fixed',
                  left,
                  bottom,
                  zIndex: 115,
                }}
              >
                <FloatingCard
                  width={220}
                  role="menu"
                  aria-label="Insert free times"
                  style={{ padding: SPACE.xs }}
                >
                  <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
                    {FREE_TIME_RANGES.map((opt) => (
                      <button
                        key={opt.range}
                        type="button"
                        role="menuitem"
                        disabled={busy}
                        onMouseEnter={() => setHovered(opt.range)}
                        onMouseLeave={() => setHovered((p) => (p === opt.range ? null : p))}
                        onClick={async () => {
                          setOpen(false);
                          setBusy(true);
                          try {
                            await onPickRange(opt.range);
                          } finally {
                            setBusy(false);
                          }
                        }}
                        className="woozy-focusable"
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: SPACE.s,
                          minHeight: HEIGHT.compact,
                          padding: `0 ${EDGE.word}px`,
                          border: 'none',
                          borderRadius: ink.radius.compact,
                          backgroundColor: hovered === opt.range ? rgbaToCss(ink.hover) : 'transparent',
                          color: rgbaToCss(ink.primary),
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          lineHeight: noteTypo.lineHeightCss,
                          cursor: busy ? 'default' : 'pointer',
                          textAlign: 'left',
                        }}
                      >
                        {busy ? <ProgressDot decorative /> : null}
                        <span>{opt.label}</span>
                      </button>
                    ))}
                  </div>
                </FloatingCard>
              </div>
            );
          })(),
          document.body
        )}
    </div>
  );
}
