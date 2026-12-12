// Mail Accounts panel & standalone modal: connected account rows (authMode badges, dots, rename, signature, kind/auth-aware removal) and Native Google OAuth ("Continue with Google"), collapsible legacy gog.exe, Outlook Entra OAuth, and TLS-only IMAP/SMTP flows.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  BoxField,
  Dot,
  InlineUnderline,
  LineField,
  MailButton,
  MailIcon,
  Segmented,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import {
  EDGE,
  HEIGHT,
  ICON_SIZE,
  OPACITY,
  SPACE,
  STROKE,
  type RGBA,
} from '../../theme/types';
import {
  BridgeRpcError,
  RPC_ERROR_CODE,
  type ImapEndpoint,
  type ImapSecurity,
  type ListedAccount,
  type MailAccount,
  type OutlookDeviceStartResult,
} from '../../types/models';
import {
  SettingsBadgePill,
  VisualDisclosureCard,
} from '../settings/SettingsVisualKit';
import {
  focusMainWindowSafe,
  rpcGmailImportOAuthClient,
  rpcGmailListNative,
  rpcGmailOAuthStatus,
  rpcGmailResetOAuthClient,
  rpcGmailSignOut,
  rpcGmailStartOAuth,
  safeGoogleOAuthUrl,
  subscribeDemoV14Store,
} from '../settings/v14Bridge';

// ---------------------------------------------------------------------------
// Constants & Provider Auto-Detection (docs/IMAP.md & docs/OUTLOOK-SETUP.md)
// ---------------------------------------------------------------------------

type AddAccountTab = 'gmail' | 'outlook' | 'imap';
type OutlookTenantChoice = 'organizations' | 'common' | 'domain';

interface ImapPresetEntry {
  readonly name: string;
  readonly isKnown: boolean;
  readonly imap: ImapEndpoint;
  readonly smtp: ImapEndpoint;
  readonly appPasswordHint: string;
  readonly helperUrl?: string;
  readonly helperLabel?: string;
}

const OAUTH_ONLY_DOMAINS = new Set([
  'gmail.com',
  'googlemail.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'msn.com',
  'office365.com',
]);

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const GUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const HOST_RE = /^[A-Za-z0-9.-]+$/;

export function isOAuthOnlyEmail(email: string): boolean {
  const domain = email.trim().split('@')[1]?.toLowerCase() ?? '';
  return OAUTH_ONLY_DOMAINS.has(domain);
}

/**
 * Local built-in provider table (no network autoconfig lookup per docs/IMAP.md).
 * Unknown domains return a plain guess (`isKnown: false`) requiring explicit user confirmation.
 */
export function lookupImapProvider(rawEmail: string): ImapPresetEntry | null {
  const address = rawEmail.trim();
  const parts = address.split('@');
  if (parts.length !== 2 || !parts[0] || !parts[1].includes('.') || parts[1].endsWith('.')) {
    return null;
  }
  const local = parts[0];
  const domain = parts[1].toLowerCase();

  if (domain === 'icloud.com' || domain === 'me.com' || domain === 'mac.com') {
    return {
      name: 'iCloud',
      isKnown: true,
      imap: { host: 'imap.mail.me.com', port: 993, security: 'tls', username: local },
      smtp: { host: 'smtp.mail.me.com', port: 587, security: 'starttls', username: address },
      appPasswordHint:
        'Make an app-specific password at account.apple.com, under Sign-In and Security.',
      helperUrl: 'https://account.apple.com',
      helperLabel: 'Open account.apple.com',
    };
  }

  if (domain === 'fastmail.com' || domain === 'fastmail.fm' || domain === 'fastmail.example') {
    const hostSuffix = domain === 'fastmail.example' ? 'fastmail.example' : 'fastmail.com';
    return {
      name: 'Fastmail',
      isKnown: true,
      imap: { host: `imap.${hostSuffix}`, port: 993, security: 'tls', username: address },
      smtp: { host: `smtp.${hostSuffix}`, port: 465, security: 'tls', username: address },
      appPasswordHint:
        "Make an app password in Fastmail's Settings, under Privacy & Security.",
      helperUrl: 'https://app.fastmail.com/settings/security/devicekeys',
      helperLabel: 'Open Fastmail security settings',
    };
  }

  if (domain.startsWith('yahoo.') || domain === 'ymail.com' || domain === 'rocketmail.com') {
    return {
      name: 'Yahoo',
      isKnown: true,
      imap: { host: 'imap.mail.yahoo.com', port: 993, security: 'tls', username: address },
      smtp: { host: 'smtp.mail.yahoo.com', port: 465, security: 'tls', username: address },
      appPasswordHint: "Make an app password in Yahoo's Account Security settings.",
      helperUrl: 'https://login.yahoo.com/myaccount/security/app-password',
      helperLabel: 'Open Yahoo security settings',
    };
  }

  if (domain === 'zoho.com') {
    return {
      name: 'Zoho',
      isKnown: true,
      imap: { host: 'imappro.zoho.com', port: 993, security: 'tls', username: address },
      smtp: { host: 'smtppro.zoho.com', port: 465, security: 'tls', username: address },
      appPasswordHint: "Make an app-specific password in Zoho Accounts under Security.",
      helperUrl: 'https://accounts.zoho.com/home#security/app_password',
      helperLabel: 'Open Zoho security settings',
    };
  }

  return {
    name: domain,
    isKnown: false,
    imap: { host: `imap.${domain}`, port: 993, security: 'tls', username: address },
    smtp: { host: `smtp.${domain}`, port: 465, security: 'tls', username: address },
    appPasswordHint: "Your mail service's help pages say whether it needs an app password.",
  };
}

function isUsableEndpoint(ep: ImapEndpoint): boolean {
  const host = ep.host.trim();
  const user = ep.username.trim();
  const validSecurity = ep.security === 'tls' || ep.security === 'starttls';
  return (
    host.length > 0 &&
    HOST_RE.test(host) &&
    Number.isInteger(ep.port) &&
    ep.port >= 1 &&
    ep.port <= 65535 &&
    validSecurity &&
    user.length > 0 &&
    !/[\r\n\0]/.test(user)
  );
}

function safeMicrosoftUrl(raw: string): string {
  try {
    const parsed = new URL(raw);
    const host = parsed.hostname.toLowerCase();
    const ok =
      parsed.protocol === 'https:' &&
      (host === 'microsoft.com' ||
        host.endsWith('.microsoft.com') ||
        host === 'login.microsoftonline.com');
    return ok ? parsed.toString() : 'https://microsoft.com/devicelogin';
  } catch {
    return 'https://microsoft.com/devicelogin';
  }
}

function safeGoogleSignInUrl(raw: string): string | null {
  try {
    const parsed = new URL(raw);
    if (parsed.protocol === 'https:' && parsed.hostname.toLowerCase() === 'accounts.google.com') {
      return parsed.toString();
    }
    return null;
  } catch {
    return null;
  }
}

function openExternalUrl(url: string): void {
  if (typeof window === 'undefined') return;
  if (window.woozy?.platform && typeof window.woozy.platform !== 'string') {
    void window.woozy.platform.openExternal(url).catch(() => {});
    return;
  }
  if (window.woozy?.openExternal) {
    void window.woozy.openExternal(url).catch(() => {});
    return;
  }
  window.open(url, '_blank', 'noopener,noreferrer');
}

async function copyToClipboard(text: string): Promise<boolean> {
  try {
    if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    // Fallback below
  }
  try {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand('copy');
    document.body.removeChild(ta);
    return ok;
  } catch {
    return false;
  }
}

function describeOutlookError(raw: string): string {
  if (/AADSTS(65001|90094)/i.test(raw)) {
    return "Your university's or organisation's IT has blocked outside mail apps for this account. Only they can allow Woozy Mail. Forwarding this mail to a Gmail you've connected works instead.";
  }
  if (/AADSTS(53003|53000|530003)/i.test(raw)) {
    return "This account's sign-in rules blocked device-code sign-in on this PC (it may need a managed device). Forwarding this mail to a Gmail you've connected works instead.";
  }
  if (/AADSTS7000218/i.test(raw)) {
    return 'The app registration needs "Allow public client flows" turned on under Authentication > Advanced settings in Entra.';
  }
  if (/AADSTS(50020|50194|700016)/i.test(raw)) {
    return 'Check the Application (client) ID and make sure the Entra registration allows multitenant accounts.';
  }
  return raw;
}

type AccountAuthMode = 'oauth' | 'gog' | 'outlook' | 'imap';

function resolveAccountAuthMode(
  entry: ListedAccount,
  nativeEmails: ReadonlySet<string>
): AccountAuthMode {
  const wireMode = (entry as ListedAccount & { authMode?: string }).authMode;
  if (
    wireMode === 'oauth' ||
    wireMode === 'gog' ||
    wireMode === 'outlook' ||
    wireMode === 'imap'
  ) {
    return wireMode;
  }
  if (entry.account.kind === 'gmail') {
    return nativeEmails.has(entry.account.id.toLowerCase()) ? 'oauth' : 'gog';
  }
  return entry.account.kind;
}

function authBadgeLabel(kind: MailAccount['kind'], authMode: AccountAuthMode): string {
  if (kind === 'gmail') {
    return authMode === 'oauth' ? 'Google Sign-In' : 'gog CLI';
  }
  if (kind === 'outlook') return 'Outlook OAuth';
  return 'IMAP · TLS';
}

function accountKindWords(kind: MailAccount['kind']): string {
  switch (kind) {
    case 'gmail':
      return 'Gmail';
    case 'outlook':
      return 'Outlook';
    case 'imap':
      return 'IMAP';
  }
}

// ---------------------------------------------------------------------------
// Shared Micro-Helpers
// ---------------------------------------------------------------------------

function CommandSnippet({ command }: { readonly command: string }): React.ReactElement {
  const ink = useInk();
  const [copied, setCopied] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const handleCopy = (): void => {
    void copyToClipboard(command).then((ok) => {
      if (ok) {
        setCopied(true);
        setTimeout(() => setCopied(false), 1800);
      }
    });
  };

  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        paddingTop: SPACE.xs + 2,
        paddingBottom: SPACE.xs + 2,
        borderRadius: ink.radius.compact,
        backgroundColor: rgbaToCss(ink.card),
        border: ink.increaseContrast
          ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
          : undefined,
      }}
    >
      <code
        style={{
          flex: 1,
          minWidth: 0,
          fontFamily: 'var(--font-mono)',
          fontSize: Math.max(12, noteTypo.fontSizePx - 1),
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.primary),
          userSelect: 'text',
          wordBreak: 'break-all',
        }}
      >
        {command}
      </code>
      <TextButton
        title={copied ? 'Copied' : 'Copy'}
        tone="accent"
        help="Copy command to clipboard"
        onClick={handleCopy}
      />
    </div>
  );
}

function FormFieldGroup({
  label,
  children,
}: {
  readonly label: string;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
      <span
        className="woozy-role-label"
        style={{
          fontFamily: labelTypo.fontFamily,
          fontSize: labelTypo.fontSizePx,
          fontWeight: labelTypo.fontWeight,
          letterSpacing: labelTypo.letterSpacingPx,
          lineHeight: labelTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </span>
      {children}
    </div>
  );
}

function PasswordLineField({
  label,
  value,
  onChange,
  placeholder,
  disabled = false,
  onKeyDown,
}: {
  readonly label: string;
  readonly value: string;
  readonly onChange: (value: string) => void;
  readonly placeholder: string;
  readonly disabled?: boolean;
  readonly onKeyDown?: (event: React.KeyboardEvent<HTMLInputElement>) => void;
}): React.ReactElement {
  const ink = useInk();
  const [focused, setFocused] = useState(false);
  const [hovering, setHovering] = useState(false);
  const [revealed, setRevealed] = useState(false);
  const typo = resolveRoleTypography(ink, 'body', 400, 'body');

  return (
    <div
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.s,
        width: '100%',
        minHeight: HEIGHT.compact,
        paddingTop: SPACE.xs,
        paddingBottom: SPACE.xs + SPACE.hair,
        opacity: disabled ? OPACITY.disabled : 1,
      }}
    >
      <input
        type={revealed ? 'text' : 'password'}
        autoComplete="new-password"
        spellCheck={false}
        aria-label={label}
        value={value}
        placeholder={placeholder}
        disabled={disabled}
        onChange={(e) => onChange(e.target.value)}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        onKeyDown={onKeyDown}
        style={{
          flex: 1,
          minWidth: 0,
          border: 'none',
          outline: 'none',
          background: 'transparent',
          padding: 0,
          margin: 0,
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: typo.lineHeightCss,
          color: rgbaToCss(ink.primary),
        }}
      />
      {value.length > 0 && (
        <TextButton
          title={revealed ? 'Hide' : 'Show'}
          tone="quiet"
          disabled={disabled}
          onClick={() => setRevealed((r) => !r)}
        />
      )}
      <InlineUnderline focused={focused} hovering={hovering} />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Account Row (9px dot, label, kind, sync status, 8 color dots, Rename, Remove)
// ---------------------------------------------------------------------------

interface AccountRowProps {
  readonly entry: ListedAccount;
  readonly authMode: AccountAuthMode;
  readonly health: { readonly kind: 'working' | 'notReadYet' | 'hidden' | 'error'; readonly text: string };
  readonly confirmingRemoval: boolean;
  readonly busy: boolean;
  readonly onRename: (account: MailAccount, nextLabel: string) => Promise<void>;
  readonly onRecolor: (account: MailAccount, colorIndex: number) => Promise<void>;
  readonly onUpdateSignature: (account: MailAccount, signature: string) => Promise<void>;
  readonly onShowAgain: (account: MailAccount) => Promise<void>;
  readonly reconnecting?: boolean;
  readonly onReconnectGoogle?: (account: MailAccount) => Promise<void>;
  readonly onCancelReconnectGoogle?: () => Promise<void>;
  readonly onAskRemove: (accountId: string) => void;
  readonly onConfirmRemove: (account: MailAccount, authMode: AccountAuthMode) => Promise<void>;
  readonly onCancelRemove: () => void;
}

function AccountRow({
  entry,
  authMode,
  health,
  confirmingRemoval,
  busy,
  onRename,
  onRecolor,
  onUpdateSignature,
  onShowAgain,
  reconnecting = false,
  onReconnectGoogle,
  onCancelReconnectGoogle,
  onAskRemove,
  onConfirmRemove,
  onCancelRemove,
}: AccountRowProps): React.ReactElement {
  const ink = useInk();
  const { account } = entry;
  const [renaming, setRenaming] = useState(false);
  const [draftLabel, setDraftLabel] = useState(account.label);
  const [sigOpen, setSigOpen] = useState(false);
  const [sigText, setSigText] = useState(entry.signature ?? '');

  useEffect(() => {
    if (!renaming) setDraftLabel(account.label);
  }, [account.label, renaming]);

  useEffect(() => {
    setSigText(entry.signature ?? '');
  }, [entry.signature]);

  const bodySemi = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const dotCount = Math.max(1, ink.dots.length);
  const activeColorIdx = ((account.colorIndex % dotCount) + dotCount) % dotCount;
  const dotColor: RGBA = entry.hidden
    ? withAlpha(ink.secondary, 0.4)
    : (ink.dots[activeColorIdx] ?? ink.accent);

  const commitRename = async (): Promise<void> => {
    if (!renaming) return;
    setRenaming(false);
    const cleaned = draftLabel.trim();
    if (cleaned && cleaned !== account.label) {
      await onRename(account, cleaned);
    } else {
      setDraftLabel(account.label);
    }
  };

  const isNativeGoogle = account.kind === 'gmail' && authMode === 'oauth';
  const isLegacyGog = account.kind === 'gmail' && authMode === 'gog';

  const confirmWords = isNativeGoogle
    ? `Sign out and remove ${account.label}? Its cached mail leaves this PC and its Google OAuth refresh token is removed from Windows Credential Manager. Nothing in your Gmail mailbox is deleted.`
    : isLegacyGog
      ? `Hide ${account.label} from Woozy Mail? Its mail leaves this PC's inbox. gog.exe keeps its sign-in, so Show again brings it back without signing in.`
      : account.kind === 'outlook'
        ? `Remove ${account.label}? Its mail leaves this PC's inbox and its sign-in is forgotten from Windows Credential Manager. Adding it back means signing in again.`
        : `Remove ${account.label}? Its mail leaves this PC's inbox and its app password is removed from Windows Credential Manager.`;

  const removeHelp = isNativeGoogle
    ? 'Signs out and removes its Google OAuth refresh token from Windows Credential Manager'
    : isLegacyGog
      ? 'Hides it from Woozy Mail. gog.exe keeps its sign-in'
      : account.kind === 'outlook'
        ? 'Forgets its sign-in on this PC'
        : 'Removes it and its saved password from Windows Credential Manager';

  const removeActionTitle = isNativeGoogle
    ? 'Sign out & remove'
    : isLegacyGog
      ? 'Hide it'
      : 'Remove';

  const indent = 9 + SPACE.s; // Aligns cleanly with label text past the 9px dot

  return (
    <div
      data-testid={`account-row-${account.id}`}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        paddingTop: SPACE.m,
        paddingBottom: SPACE.m,
      }}
    >
      {/* Top line: 9px dot, label (or inline Rename field), kind, and trailing sync status */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          minHeight: HEIGHT.compact,
        }}
      >
        <Dot color={dotColor} size={9} />

        {renaming ? (
          <div style={{ width: 200 }}>
            <LineField
              label={`Rename ${account.email}`}
              value={draftLabel}
              onChange={setDraftLabel}
              weight={600}
              autoFocus
              onBlur={() => void commitRename()}
              onKeyDown={(e) => {
                if (e.key === 'Enter') {
                  e.preventDefault();
                  void commitRename();
                } else if (e.key === 'Escape') {
                  e.preventDefault();
                  e.stopPropagation();
                  setRenaming(false);
                  setDraftLabel(account.label);
                }
              }}
            />
          </div>
        ) : (
          <span
            style={{
              fontFamily: bodySemi.fontFamily,
              fontSize: bodySemi.fontSizePx,
              fontWeight: bodySemi.fontWeight,
              lineHeight: bodySemi.lineHeightCss,
              color: rgbaToCss(entry.hidden ? ink.secondary : ink.primary),
            }}
          >
            {account.label}
          </span>
        )}

        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {accountKindWords(account.kind)}
        </span>

        <SettingsBadgePill
          label={authBadgeLabel(account.kind, authMode)}
          tone={isNativeGoogle ? 'accent' : account.kind === 'imap' ? 'green' : 'neutral'}
        />

        <div style={{ flex: 1, minWidth: SPACE.s }} />

        <span
          data-testid={`account-status-${account.id}`}
          title={health.text}
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(health.kind === 'error' ? ink.red : ink.secondary),
            textAlign: 'right',
            maxWidth: 240,
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {health.text}
        </span>
      </div>

      {/* Email address line */}
      <div
        style={{
          paddingLeft: indent,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
          userSelect: 'text',
        }}
      >
        {account.email}
      </div>

      {/* Controls or Inline Removal Confirmation */}
      {confirmingRemoval ? (
        <div
          data-testid={`confirm-remove-${account.id}`}
          style={{
            paddingLeft: indent,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.xs,
          }}
        >
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {confirmWords}
          </span>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
            <TextButton
              title={removeActionTitle}
              tone="destructive"
              busy={busy}
              help={removeHelp}
              onClick={() => void onConfirmRemove(account, authMode)}
            />
            <TextButton
              title="Keep"
              tone="quiet"
              disabled={busy}
              help="Leaves it as it is"
              onClick={onCancelRemove}
            />
          </div>
        </div>
      ) : (
        <>
          <div
            style={{
              paddingLeft: indent,
              display: 'flex',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: SPACE.l,
            }}
          >
            {entry.hidden ? (
              <TextButton
                title="Show again"
                tone="accent"
                busy={busy}
                help="Shows this Gmail account in Woozy Mail again"
                onClick={() => void onShowAgain(account)}
              />
            ) : (
              <>
                {/* 8 clickable 12px color dots */}
                <div
                  role="radiogroup"
                  aria-label={`Colour for ${account.label}`}
                  style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}
                >
                  {ink.dots.slice(0, 8).map((dotRgba, idx) => {
                    const chosen = idx === activeColorIdx;
                    const square = ink.style.squareShapes || ink.style.loud !== null;
                    return (
                      <button
                        key={idx}
                        type="button"
                        role="radio"
                        aria-checked={chosen}
                        aria-label={`Colour ${idx + 1} for ${account.label}`}
                        title={`Colour ${idx + 1}`}
                        onClick={() => void onRecolor(account, idx)}
                        className="woozy-focusable"
                        style={{
                          display: 'inline-flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          width: 20,
                          height: 20,
                          padding: 0,
                          border: 'none',
                          background: 'transparent',
                          cursor: 'pointer',
                          borderRadius: square ? 2 : '9999px',
                        }}
                      >
                        <span
                          style={{
                            display: 'block',
                            width: 12,
                            height: 12,
                            borderRadius: square ? 0 : '9999px',
                            backgroundColor: rgbaToCss(dotRgba),
                            boxShadow: chosen
                              ? `0 0 0 2px ${rgbaToCss(ink.paper)}, 0 0 0 3.5px ${rgbaToCss(ink.primary)}`
                              : undefined,
                            transition: 'box-shadow 120ms ease-out',
                          }}
                        />
                      </button>
                    );
                  })}
                </div>

                {isNativeGoogle && health.kind === 'error' && onReconnectGoogle && (
                  <>
                    <TextButton
                      title={reconnecting ? 'Waiting for Google…' : 'Sign in again'}
                      tone="accent"
                      busy={busy || reconnecting}
                      disabled={busy || reconnecting}
                      help="Reconnect Google OAuth for this account"
                      onClick={() => void onReconnectGoogle(account)}
                    />
                    {reconnecting && onCancelReconnectGoogle && (
                      <TextButton
                        title="Cancel"
                        tone="quiet"
                        help="Stops waiting for Google reconnect"
                        onClick={() => void onCancelReconnectGoogle()}
                      />
                    )}
                  </>
                )}
                <TextButton
                  title="Rename"
                  tone="accent"
                  help="Changes the name beside its dot"
                  onClick={() => {
                    setDraftLabel(account.label);
                    setRenaming(true);
                  }}
                />
                <TextButton
                  title={sigOpen ? 'Hide signature' : entry.signature ? 'Signature' : 'Add signature'}
                  tone="quiet"
                  help="Edit signature for this account"
                  onClick={() => setSigOpen((open) => !open)}
                />
                <TextButton
                  title="Remove"
                  tone="destructive"
                  help={removeHelp}
                  onClick={() => onAskRemove(account.id)}
                />
              </>
            )}
          </div>

          {/* Optional inline signature editor */}
          {!entry.hidden && sigOpen && (
            <div
              style={{
                paddingLeft: indent,
                paddingTop: SPACE.xs,
                maxWidth: 420,
                display: 'flex',
                flexDirection: 'column',
                gap: SPACE.xs,
              }}
            >
              <BoxField
                label={`Signature for ${account.label}`}
                value={sigText}
                onChange={setSigText}
                multiline
                rows={3}
                minHeight={64}
                placeholder={'Your name\nWhat you do, and where'}
                onBlur={() => {
                  const trimmed = sigText.trim();
                  if (trimmed !== (entry.signature ?? '').trim()) {
                    void onUpdateSignature(account, trimmed);
                  }
                }}
              />
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  lineHeight: noteTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Goes under new emails, replies and forwards from this account. Saved when you leave
                the field.
              </span>
            </div>
          )}
        </>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Add Gmail Flow — Primary Native Google OAuth ("Continue with Google") + Collapsible Legacy gog.exe Fallback
// ---------------------------------------------------------------------------

function AddGmailForm({
  onAdded,
}: {
  readonly onAdded?: () => void;
}): React.ReactElement {
  const ink = useInk();
  const {
    accountsMeta,
    bridge,
    addGmailAccount,
    updateAccountMeta,
    refreshAccountsList,
    refreshCalendar,
  } = useApp();

  // Primary Native Google OAuth state
  const readiness = accountsMeta?.gmailReadiness;
  const nativeOAuthConfigured = (readiness as { nativeOAuthConfigured?: boolean } | undefined)
    ?.nativeOAuthConfigured;
  const [oauthPhase, setOauthPhase] = useState<
    'idle' | 'waiting' | 'exchanging' | 'added' | 'needsClientConfig' | 'error'
  >(nativeOAuthConfigured === false ? 'needsClientConfig' : 'idle');
  const [oauthLabel, setOauthLabel] = useState('');
  const [oauthUrl, setOauthUrl] = useState<string | null>(null);
  const [oauthMessage, setOauthMessage] = useState<string | null>(
    nativeOAuthConfigured === false
      ? 'This build has no bundled Google OAuth client yet. Import a Desktop app client_secret_*.json from Google Cloud Console once.'
      : null
  );
  const [oauthImportError, setOauthImportError] = useState(false);
  const [hasUserOverride, setHasUserOverride] = useState(false);
  const [pasteJsonOpen, setPasteJsonOpen] = useState(false);
  const [pasteJsonText, setPasteJsonText] = useState('');
  const activeOAuthSessionRef = useRef<string | null>(null);
  const attemptIdRef = useRef(0);
  const browserOpenedForSessionRef = useRef<string | null>(null);
  const oauthPollTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const unmountedRef = useRef(false);

  // Legacy gog.exe CLI state (preserved inside collapsible fallback disclosure)
  const [email, setEmail] = useState('');
  const [label, setLabel] = useState('');
  const [busy, setBusy] = useState(false);
  const [checking, setChecking] = useState(false);
  const [signInUrl, setSignInUrl] = useState<string | null>(null);
  const [statusText, setStatusText] = useState<string | null>(null);
  const [statusIsError, setStatusIsError] = useState(false);
  const [showSetupHelp, setShowSetupHelp] = useState(false);
  const cancelledRef = useRef(false);

  const gogMissing = readiness ? !readiness.gogInstalled : false;
  const credsMissing = readiness ? readiness.gogInstalled && !readiness.credentialsConfigured : false;
  const needsSetup = gogMissing || credsMissing;

  const trimmedEmail = email.trim();
  const emailValid = EMAIL_RE.test(trimmedEmail);
  const emailLooksWrong = trimmedEmail.length > 0 && !emailValid;

  const stopOAuthPoll = useCallback(() => {
    if (oauthPollTimerRef.current !== null) {
      clearTimeout(oauthPollTimerRef.current);
      oauthPollTimerRef.current = null;
    }
  }, []);

  const openAuthUrlOnce = useCallback((sessionId: string, rawUrl?: string | null): boolean => {
    const verified = safeGoogleOAuthUrl(rawUrl);
    if (!verified) return false;
    setOauthUrl(verified);
    if (browserOpenedForSessionRef.current !== sessionId) {
      browserOpenedForSessionRef.current = sessionId;
      openExternalUrl(verified);
    }
    return true;
  }, []);

  // Sync needsClientConfig only when readiness actually changes (never clobber explicit needsClientConfig from startOAuth or Replace OAuth JSON)
  const prevNativeConfiguredRef = useRef<boolean | undefined>(nativeOAuthConfigured);
  useEffect(() => {
    const prev = prevNativeConfiguredRef.current;
    prevNativeConfiguredRef.current = nativeOAuthConfigured;
    if (prev !== false && nativeOAuthConfigured === false && oauthPhase === 'idle') {
      setOauthPhase('needsClientConfig');
      setOauthImportError(false);
      setOauthMessage(
        'This build has no bundled Google OAuth client yet. Import a Desktop app client_secret_*.json from Google Cloud Console once.'
      );
    } else if (
      prev === false &&
      nativeOAuthConfigured === true &&
      oauthPhase === 'needsClientConfig' &&
      !oauthImportError
    ) {
      setOauthPhase('idle');
      setOauthMessage(null);
    }
  }, [nativeOAuthConfigured, oauthImportError, oauthPhase]);

  // BUG-6 FIX: Always notify bridge to cancel active loopback OAuth listener on unmount!
  useEffect(() => {
    unmountedRef.current = false;
    return () => {
      unmountedRef.current = true;
      attemptIdRef.current += 1;
      stopOAuthPoll();
      const sid = activeOAuthSessionRef.current;
      if (sid) {
        activeOAuthSessionRef.current = null;
        void rpcGmailOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
      }
    };
  }, [bridge, stopOAuthPoll]);

  // Listen to native Google OAuth push progress events strictly scoped to this form's active session
  useEffect(() => {
    const unsubAny = bridge.onAny((ev) => {
      if ((ev.method as string) !== 'accounts.gmailOAuthProgress' || !ev.params) return;
      const p = ev.params as {
        sessionId?: string;
        stage?: string;
        authUrl?: string | null;
        email?: string | null;
        error?: string | null;
      };
      const activeSid = activeOAuthSessionRef.current;
      if (!activeSid || !p.sessionId || p.sessionId !== activeSid) {
        return;
      }
      if (p.authUrl) {
        openAuthUrlOnce(activeSid, p.authUrl);
      }
      if (p.stage === 'exchangingToken') {
        setOauthPhase('exchanging');
        setOauthMessage('Finishing sign-in and saving refresh token to Windows Credential Manager…');
        focusMainWindowSafe();
      } else if (p.stage === 'completed') {
        stopOAuthPoll();
        activeOAuthSessionRef.current = null;
        setOauthPhase('added');
        setOauthUrl(null);
        setOauthLabel('');
        setOauthImportError(false);
        setOauthMessage(
          `Connected ${p.email ?? 'Gmail'}. Your Gmail and Google Calendar are syncing now.`
        );
        focusMainWindowSafe();
        void Promise.all([
          refreshAccountsList().catch(() => {}),
          refreshCalendar().catch(() => {}),
        ]);
        onAdded?.();
      } else if (p.stage === 'failed' || p.stage === 'declined' || p.stage === 'timedOut') {
        stopOAuthPoll();
        activeOAuthSessionRef.current = null;
        setOauthPhase('error');
        setOauthUrl(null);
        setOauthMessage(p.error ?? 'Google sign-in did not complete.');
      }
    });
    return unsubAny;
  }, [bridge, onAdded, openAuthUrlOnce, refreshAccountsList, refreshCalendar, stopOAuthPoll]);

  // Legacy gog.exe progress events
  useEffect(() => {
    const unsub = bridge.on('accounts.gmailProgress', (ev) => {
      if (!busy) return;
      if (ev.stage === 'signInPage' && ev.url) {
        const verified = safeGoogleSignInUrl(ev.url);
        if (verified) setSignInUrl(verified);
      }
    });
    return unsub;
  }, [bridge, busy]);

  const pollNativeOAuth = useCallback(
    (sessionId: string) => {
      stopOAuthPoll();
      oauthPollTimerRef.current = setTimeout(() => {
        void (async () => {
          if (unmountedRef.current || activeOAuthSessionRef.current !== sessionId) return;
          try {
            const st = await rpcGmailOAuthStatus(bridge, { sessionId });
            if (unmountedRef.current || activeOAuthSessionRef.current !== sessionId) return;
            if (typeof st.hasUserOverride === 'boolean') {
              setHasUserOverride(st.hasUserOverride);
            }

            if (st.status === 'completed') {
              activeOAuthSessionRef.current = null;
              setOauthPhase('added');
              setOauthUrl(null);
              setOauthLabel('');
              setOauthImportError(false);
              setOauthMessage(
                `Connected ${st.email ?? st.account?.email ?? 'Gmail'}. Your Gmail and Google Calendar are syncing now.`
              );
              focusMainWindowSafe();
              await Promise.all([
                refreshAccountsList().catch(() => {}),
                refreshCalendar().catch(() => {}),
              ]);
              onAdded?.();
              return;
            }
            if (
              st.status === 'pending' ||
              st.status === 'waitingBrowser' ||
              st.status === 'exchangingToken'
            ) {
              if (st.authUrl) {
                openAuthUrlOnce(sessionId, st.authUrl);
              }
              if (st.status === 'exchangingToken') {
                setOauthPhase('exchanging');
                setOauthMessage(
                  'Finishing sign-in and saving refresh token to Windows Credential Manager…'
                );
                focusMainWindowSafe();
              }
              pollNativeOAuth(sessionId);
              return;
            }
            activeOAuthSessionRef.current = null;
            setOauthUrl(null);
            if (st.status === 'needsClientConfig') {
              setOauthPhase('needsClientConfig');
              setOauthImportError(false);
              setOauthMessage(st.error ?? 'Import a Google Cloud Desktop OAuth JSON file once.');
            } else if (st.status === 'cancelled') {
              setOauthPhase('idle');
              setOauthMessage('Stopped. Nothing was added.');
            } else {
              setOauthPhase('error');
              setOauthMessage(st.error ?? 'Google sign-in did not complete.');
            }
          } catch (err) {
            if (unmountedRef.current || activeOAuthSessionRef.current !== sessionId) return;
            activeOAuthSessionRef.current = null;
            setOauthUrl(null);
            setOauthPhase('error');
            setOauthMessage(
              err instanceof Error ? err.message : 'Could not complete Google sign-in.'
            );
          }
        })();
      }, 650);
    },
    [bridge, onAdded, openAuthUrlOnce, refreshAccountsList, refreshCalendar, stopOAuthPoll]
  );

  const handleContinueWithGoogle = async (): Promise<void> => {
    if (oauthPhase === 'waiting' || oauthPhase === 'exchanging') return;
    attemptIdRef.current += 1;
    const myAttempt = attemptIdRef.current;
    setOauthPhase('waiting');
    setOauthImportError(false);
    setOauthUrl(null);
    setOauthMessage("Opening Google's sign-in page in your browser…");
    try {
      const res = await rpcGmailStartOAuth(bridge, {
        label: oauthLabel.trim() || undefined,
      });
      if (unmountedRef.current || attemptIdRef.current !== myAttempt) {
        if (res.sessionId) {
          void rpcGmailOAuthStatus(bridge, { sessionId: res.sessionId, cancel: true }).catch(() => {});
        }
        return;
      }
      if (typeof res.hasUserOverride === 'boolean') {
        setHasUserOverride(res.hasUserOverride);
      }

      if (res.status === 'needsClientConfig') {
        setOauthPhase('needsClientConfig');
        setOauthImportError(false);
        setOauthMessage(
          res.error ??
            'This local build has no bundled Google OAuth client yet. Import a Desktop OAuth client_secret_*.json from Google Cloud Console once.'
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
        setOauthPhase(res.status === 'cancelled' ? 'idle' : 'error');
        setOauthMessage(
          res.status === 'cancelled'
            ? 'Stopped. Nothing was added.'
            : (res.error ?? 'Could not start Google sign-in.')
        );
        return;
      }

      // SECURITY INVARIANT: strictly verify https://accounts.google.com origin before opening browser
      const verified = safeGoogleOAuthUrl(res.authUrl);
      if (verified) {
        openAuthUrlOnce(res.sessionId, verified);
      } else if (res.authUrl) {
        await rpcGmailOAuthStatus(bridge, { sessionId: res.sessionId, cancel: true }).catch(() => {});
        setOauthPhase('error');
        setOauthMessage('Refused untrusted OAuth URL (only https://accounts.google.com is allowed).');
        return;
      }

      activeOAuthSessionRef.current = res.sessionId;
      setOauthMessage(
        'Finish signing in to Google in your browser, then come back here. If Google shows an "Access blocked" (403) screen, click Cancel and verify your account is listed under Test Users in Google Cloud Console.'
      );
      pollNativeOAuth(res.sessionId);
    } catch (err) {
      if (unmountedRef.current || attemptIdRef.current !== myAttempt) return;
      setOauthPhase('error');
      setOauthMessage(err instanceof Error ? err.message : 'Could not start Google sign-in.');
    }
  };

  const handleCancelNativeOAuth = async (): Promise<void> => {
    attemptIdRef.current += 1;
    stopOAuthPoll();
    const sid = activeOAuthSessionRef.current;
    activeOAuthSessionRef.current = null;
    setOauthPhase('idle');
    setOauthUrl(null);
    setOauthMessage('Stopped. Nothing was added.');
    if (sid) {
      await rpcGmailOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
    }
  };

  const handleImportClientJsonString = async (rawJson: string): Promise<void> => {
    try {
      const res = await rpcGmailImportOAuthClient(bridge, rawJson);
      setOauthImportError(false);
      setHasUserOverride(Boolean(res.hasUserOverride));
      setOauthPhase('idle');
      setPasteJsonOpen(false);
      setPasteJsonText('');
      setOauthMessage('Google OAuth client imported. Click Continue with Google to sign in.');
      await refreshAccountsList().catch(() => {});
    } catch (err) {
      // Keep the importer visible so the user can pick or paste a corrected Desktop OAuth JSON immediately.
      setOauthImportError(true);
      setOauthPhase('needsClientConfig');
      setOauthMessage(
        err instanceof Error ? err.message : 'Could not import Google OAuth client JSON.'
      );
    }
  };

  const handleResetOAuthClient = async (): Promise<void> => {
    try {
      const res = await rpcGmailResetOAuthClient(bridge);
      setHasUserOverride(false);
      setOauthImportError(false);
      setOauthPhase(res.clientConfigured ? 'idle' : 'needsClientConfig');
      setOauthMessage(
        res.clientConfigured
          ? 'Removed custom Google OAuth JSON override. Built-in credentials are active again.'
          : 'Removed custom Google OAuth JSON override. Import a Desktop app OAuth JSON to sign in.'
      );
      await refreshAccountsList().catch(() => {});
    } catch (err) {
      setOauthMessage(
        err instanceof Error ? err.message : 'Could not reset custom Google OAuth JSON.'
      );
    }
  };

  const handleClientJsonFileChange = async (
    event: React.ChangeEvent<HTMLInputElement>
  ): Promise<void> => {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    const text = await file.text();
    await handleImportClientJsonString(text);
  };

  const handleCheckAgain = async (): Promise<void> => {
    setChecking(true);
    try {
      await refreshAccountsList();
    } finally {
      setChecking(false);
    }
  };

  const handleAddLegacyGog = async (): Promise<void> => {
    if (!emailValid || busy) return;
    const lowered = trimmedEmail.toLowerCase();
    const existing = accountsMeta?.accounts.find(
      (a) => a.account.id.toLowerCase() === lowered && a.account.kind === 'gmail'
    );

    if (existing) {
      if (!existing.hidden) {
        setStatusText(`${trimmedEmail} is already connected.`);
        setStatusIsError(true);
        return;
      }
      setBusy(true);
      setStatusText(null);
      setStatusIsError(false);
      try {
        await updateAccountMeta({ accountId: existing.account.id, hidden: false });
        setStatusText(`Showing ${trimmedEmail} again. Its mail is being read now.`);
        setEmail('');
        setLabel('');
        onAdded?.();
      } catch (err) {
        setStatusText(err instanceof Error ? err.message : 'Could not show account again.');
        setStatusIsError(true);
      } finally {
        setBusy(false);
      }
      return;
    }

    cancelledRef.current = false;
    setBusy(true);
    setSignInUrl(null);
    setStatusText(
      `Your browser will open so you can sign in to Google. Pick ${trimmedEmail} there, then come back here.`
    );
    setStatusIsError(false);

    try {
      await addGmailAccount({
        email: trimmedEmail,
        label: label.trim() || undefined,
      });
      if (!cancelledRef.current) {
        setStatusText(`Added ${trimmedEmail}. Its mail is being read now.`);
        setStatusIsError(false);
        setEmail('');
        setLabel('');
        setSignInUrl(null);
        onAdded?.();
      }
    } catch (err) {
      if (!cancelledRef.current) {
        const msg = err instanceof Error ? err.message : 'Could not connect Gmail account.';
        setStatusText(msg);
        setStatusIsError(true);
        if (/gog|credential/i.test(msg)) setShowSetupHelp(true);
      }
    } finally {
      setBusy(false);
    }
  };

  const handleCancelLegacy = (): void => {
    cancelledRef.current = true;
    setBusy(false);
    setSignInUrl(null);
    setStatusText('Stopped. Nothing was added.');
    setStatusIsError(false);
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const oauthBusy = oauthPhase === 'waiting' || oauthPhase === 'exchanging';

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      {/* Primary Native Google OAuth Card (Gmail + Google Calendar, zero gog.exe required) */}
      <div
        data-testid="gmail-native-oauth-card"
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.m,
          padding: SPACE.m,
          borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.card, 10),
          backgroundColor: rgbaToCss(withAlpha(ink.wash, ink.wash.a * (ink.isDark ? 0.85 : 0.72))),
          border: `1px solid ${rgbaToCss(ink.rule)}`,
        }}
      >
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Connect Gmail and Google Calendar in one click — no gog.exe required. Your browser opens on
          Google&apos;s sign-in page, and refresh tokens stay in Windows Credential Manager.
        </span>

        <FormFieldGroup label="Name in the inbox (optional)">
          <LineField
            label="Gmail inbox label"
            value={oauthLabel}
            onChange={setOauthLabel}
            placeholder="Personal, Work, Studio…"
            disabled={oauthBusy}
          />
        </FormFieldGroup>

        {oauthPhase === 'needsClientConfig' ? (
          <div data-testid="gmail-oauth-client-import" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
              <MailButton
                title="Choose Google OAuth JSON…"
                onClick={() => fileInputRef.current?.click()}
              />
              <TextButton
                title={pasteJsonOpen ? 'Hide JSON box' : 'Paste JSON instead'}
                tone="quiet"
                onClick={() => setPasteJsonOpen((v) => !v)}
              />
              {hasUserOverride && (
                <TextButton
                  title="Reset override"
                  tone="quiet"
                  onClick={() => void handleResetOAuthClient()}
                />
              )}
              {nativeOAuthConfigured !== false && (
                <TextButton
                  title="Back"
                  tone="quiet"
                  onClick={() => {
                    setOauthPhase('idle');
                    setOauthImportError(false);
                    setPasteJsonOpen(false);
                    setOauthMessage(null);
                  }}
                />
              )}
              <input
                ref={fileInputRef}
                type="file"
                accept=".json,application/json"
                aria-label="Choose Google OAuth JSON"
                onChange={(e) => void handleClientJsonFileChange(e)}
                style={{ display: 'none' }}
              />
            </div>
            {pasteJsonOpen && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
                <BoxField
                  label="Google OAuth client JSON"
                  value={pasteJsonText}
                  onChange={setPasteJsonText}
                  multiline
                  rows={3}
                  placeholder='{"installed":{"client_id":"123456.apps.googleusercontent.com","client_secret":"GOCSPX-..."}}'
                />
                <div>
                  <MailButton
                    title="Import JSON"
                    size="compact"
                    disabled={!pasteJsonText.trim()}
                    onClick={() => void handleImportClientJsonString(pasteJsonText)}
                  />
                </div>
              </div>
            )}
          </div>
        ) : (
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
            <MailButton
              data-testid="gmail-native-oauth-btn"
              title={
                oauthPhase === 'waiting'
                  ? 'Waiting for Google…'
                  : oauthPhase === 'exchanging'
                    ? 'Connecting account…'
                    : 'Continue with Google'
              }
              busy={oauthBusy}
              disabled={oauthBusy}
              help="Opens accounts.google.com in your browser to connect Gmail and Google Calendar"
              onClick={() => void handleContinueWithGoogle()}
            />
            {oauthBusy && (
              <TextButton
                title="Cancel"
                tone="quiet"
                size="regular"
                help="Stops waiting and closes the local Google OAuth callback listener"
                onClick={() => void handleCancelNativeOAuth()}
              />
            )}
          </div>
        )}

        {oauthMessage && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
            <span
              data-testid="gmail-oauth-status"
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(
                  oauthPhase === 'error' || oauthImportError ? ink.red : ink.secondary
                ),
              }}
            >
              {oauthMessage}
            </span>
            {oauthPhase === 'error' &&
              (hasUserOverride ||
                /oauth client|redirect_uri_mismatch|invalid_client|client_secret/i.test(
                  oauthMessage
                )) && (
                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
                  <TextButton
                    title="Replace OAuth JSON…"
                    tone="accent"
                    onClick={() => {
                      setOauthPhase('needsClientConfig');
                      setOauthImportError(false);
                    }}
                  />
                  {hasUserOverride && (
                    <TextButton
                      title="Reset custom OAuth JSON"
                      tone="quiet"
                      onClick={() => void handleResetOAuthClient()}
                    />
                  )}
                </div>
              )}
            {oauthUrl && oauthPhase === 'waiting' && (
              <div>
                <TextButton
                  title="Browser didn't open? Open Google sign-in"
                  tone="accent"
                  leaves
                  help="Opens accounts.google.com in your browser"
                  onClick={() => openExternalUrl(oauthUrl)}
                />
              </div>
            )}
          </div>
        )}
      </div>

      {/* Collapsible Legacy gog.exe CLI Fallback */}
      <VisualDisclosureCard
        icon="terminal"
        title="Advanced: Connect with legacy gog.exe CLI"
        summary={
          gogMissing
            ? 'Optional legacy CLI — gog.exe not installed (not needed for Continue with Google)'
            : 'Legacy gog.exe CLI detected on PATH'
        }
        testId="gmail-legacy-gog-disclosure"
      >
        {needsSetup || showSetupHelp ? (
          <div data-testid="gmail-setup-guide" style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {gogMissing
                ? "Legacy gog.exe isn't installed on this PC. Most people should use Continue with Google above instead; if you prefer gog.exe, run two steps in PowerShell:"
                : 'gog.exe is installed, but it has no Google OAuth client key yet:'}
            </span>
            {gogMissing && <CommandSnippet command="winget install openclaw.gogcli" />}
            <CommandSnippet command='gog.exe auth credentials set "$env:USERPROFILE\Downloads\client_secret.json"' />
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
              <TextButton
                title={checking ? 'Checking…' : 'Check again'}
                tone="accent"
                size="regular"
                busy={checking}
                onClick={() => void handleCheckAgain()}
              />
              {!needsSetup && (
                <TextButton
                  title="Back to gog.exe sign-in"
                  tone="quiet"
                  size="regular"
                  onClick={() => setShowSetupHelp(false)}
                />
              )}
            </div>
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
            <FormFieldGroup label="Gmail address">
              <LineField
                label="Gmail address"
                value={email}
                onChange={setEmail}
                placeholder="you@gmail.com"
                bad={emailLooksWrong}
                disabled={busy}
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    void handleAddLegacyGog();
                  }
                }}
              />
            </FormFieldGroup>

            <FormFieldGroup label="Name in the inbox">
              <LineField
                label="Name in the inbox"
                value={label}
                onChange={setLabel}
                placeholder="Personal"
                disabled={busy}
              />
            </FormFieldGroup>

            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
              <MailButton
                title={busy ? 'Waiting for Google…' : 'Add Gmail via gog.exe'}
                size="compact"
                busy={busy}
                disabled={!emailValid && !busy}
                onClick={() => void handleAddLegacyGog()}
              />
              {busy ? (
                <TextButton
                  title="Cancel"
                  tone="quiet"
                  size="regular"
                  onClick={handleCancelLegacy}
                />
              ) : (
                <TextButton
                  title="gog.exe setup instructions"
                  tone="quiet"
                  onClick={() => setShowSetupHelp(true)}
                />
              )}
            </div>

            {statusText && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
                <span
                  style={{
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    lineHeight: noteTypo.lineHeightCss,
                    color: rgbaToCss(statusIsError ? ink.red : ink.secondary),
                  }}
                >
                  {statusText}
                </span>
                {signInUrl && (
                  <TextButton
                    title="No browser opened? Open Google's sign-in page"
                    tone="accent"
                    leaves
                    onClick={() => openExternalUrl(signInUrl)}
                  />
                )}
              </div>
            )}
          </div>
        )}
      </VisualDisclosureCard>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Add Outlook / Microsoft 365 Flow (Device Code Sign-In)
// ---------------------------------------------------------------------------

function AddOutlookForm({
  onAdded,
}: {
  readonly onAdded?: () => void;
}): React.ReactElement {
  const ink = useInk();
  const { accountsMeta, startOutlookDevice, pollOutlookDevice } = useApp();

  const initialClientId = accountsMeta?.outlookConfig.clientId ?? '';
  const initialTenantRaw = accountsMeta?.outlookConfig.tenant ?? 'organizations';
  const initialTenantChoice: OutlookTenantChoice =
    initialTenantRaw === 'organizations'
      ? 'organizations'
      : initialTenantRaw === 'common'
        ? 'common'
        : 'domain';

  const [clientId, setClientId] = useState(initialClientId);
  const [tenantChoice, setTenantChoice] = useState<OutlookTenantChoice>(initialTenantChoice);
  const [tenantDomain, setTenantDomain] = useState(
    initialTenantChoice === 'domain' ? initialTenantRaw : ''
  );
  const [label, setLabel] = useState('Outlook');
  const [editingReg, setEditingReg] = useState(!initialClientId);

  const [phase, setPhase] = useState<'idle' | 'starting' | 'waiting' | 'added' | 'failed'>('idle');
  const [devicePrompt, setDevicePrompt] = useState<OutlookDeviceStartResult | null>(null);
  const [statusMessage, setStatusMessage] = useState<string | null>(null);
  const [copiedCode, setCopiedCode] = useState(false);

  const activeSessionRef = useRef<string | null>(null);
  const pollTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const unmountedRef = useRef(false);

  useEffect(() => {
    if (accountsMeta?.outlookConfig.clientId && !clientId) {
      setClientId(accountsMeta.outlookConfig.clientId);
      setEditingReg(false);
    }
  }, [accountsMeta?.outlookConfig.clientId, clientId]);

  const stopPolling = useCallback(() => {
    if (pollTimerRef.current !== null) {
      clearTimeout(pollTimerRef.current);
      pollTimerRef.current = null;
    }
  }, []);

  useEffect(() => {
    unmountedRef.current = false;
    return () => {
      unmountedRef.current = true;
      stopPolling();
      const sid = activeSessionRef.current;
      if (sid) {
        activeSessionRef.current = null;
        void pollOutlookDevice(sid, true).catch(() => {});
      }
    };
  }, [pollOutlookDevice, stopPolling]);

  const trimmedClientId = clientId.trim();
  const clientIdValid =
    GUID_RE.test(trimmedClientId) ||
    (trimmedClientId.length > 0 && trimmedClientId === accountsMeta?.outlookConfig.clientId);
  const clientIdLooksWrong = trimmedClientId.length > 0 && !clientIdValid;

  const tenantValue =
    tenantChoice === 'organizations'
      ? 'organizations'
      : tenantChoice === 'common'
        ? 'common'
        : tenantDomain.trim().toLowerCase();

  const tenantValid =
    tenantChoice !== 'domain' ||
    (tenantValue.length > 0 && HOST_RE.test(tenantValue) && tenantValue.includes('.'));

  const isRunning = phase === 'starting' || phase === 'waiting';
  const canStart = !isRunning && clientIdValid && tenantValid && label.trim().length > 0;

  const schedulePoll = useCallback(
    (sessionId: string, delaySeconds: number) => {
      stopPolling();
      pollTimerRef.current = setTimeout(() => {
        void (async () => {
          if (unmountedRef.current || activeSessionRef.current !== sessionId) return;
          try {
            const res = await pollOutlookDevice(sessionId, false);
            if (unmountedRef.current || activeSessionRef.current !== sessionId) return;

            if (res.status === 'completed') {
              activeSessionRef.current = null;
              setPhase('added');
              setDevicePrompt(null);
              setStatusMessage(
                `Added ${res.account?.email ?? 'Outlook account'}. Its mail is being read now.`
              );
              onAdded?.();
              return;
            }
            if (res.status === 'pending' || res.status === 'slowDown') {
              const nextSec = Math.max(
                1,
                res.status === 'slowDown' ? res.intervalSeconds + 3 : res.intervalSeconds
              );
              schedulePoll(sessionId, nextSec);
              return;
            }

            activeSessionRef.current = null;
            setDevicePrompt(null);
            setPhase('failed');
            if (res.status === 'expired') {
              setStatusMessage(
                'The code ran out before it was entered. Start again for a new one.'
              );
            } else if (res.status === 'declined') {
              setStatusMessage('The sign-in was turned down at Microsoft. Nothing was added.');
            } else if (res.status === 'cancelled') {
              setStatusMessage('Stopped. Nothing was added.');
            } else {
              setStatusMessage(describeOutlookError(res.error ?? 'Microsoft sign-in failed.'));
            }
          } catch (err) {
            if (unmountedRef.current || activeSessionRef.current !== sessionId) return;
            activeSessionRef.current = null;
            setDevicePrompt(null);
            setPhase('failed');
            setStatusMessage(
              describeOutlookError(
                err instanceof Error ? err.message : 'Could not complete Outlook sign-in.'
              )
            );
          }
        })();
      }, Math.max(500, delaySeconds * 1000));
    },
    [onAdded, pollOutlookDevice, stopPolling]
  );

  const handleStart = async (): Promise<void> => {
    if (!canStart) return;
    setPhase('starting');
    setStatusMessage('Asking Microsoft for a code…');
    setDevicePrompt(null);
    setEditingReg(false);

    try {
      const startRes = await startOutlookDevice({
        clientId: trimmedClientId,
        tenant: tenantValue,
        label: label.trim(),
      });
      if (unmountedRef.current) return;
      activeSessionRef.current = startRes.sessionId;
      setDevicePrompt(startRes);
      setPhase('waiting');
      setStatusMessage(null);
      schedulePoll(startRes.sessionId, startRes.intervalSeconds || 3);
    } catch (err) {
      if (unmountedRef.current) return;
      setPhase('failed');
      setStatusMessage(
        describeOutlookError(
          err instanceof Error ? err.message : 'Could not start Microsoft sign-in.'
        )
      );
    }
  };

  const handleCancel = async (): Promise<void> => {
    stopPolling();
    const sid = activeSessionRef.current;
    activeSessionRef.current = null;
    setDevicePrompt(null);
    setPhase('idle');
    setStatusMessage('Stopped. Nothing was added.');
    if (sid) {
      await pollOutlookDevice(sid, true).catch(() => {});
    }
  };

  const tenantWords =
    tenantChoice === 'organizations'
      ? "A university or work account. Personal Outlook.com addresses can't sign in with this."
      : tenantChoice === 'common'
        ? 'Any Microsoft account, personal Outlook.com ones too. The registration must allow personal accounts.'
        : 'Only accounts of that one organisation. Its IT may still need to allow the app.';

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      {editingReg ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              Outlook uses Microsoft Graph Device Code sign-in with your own public-client Entra app
              registration (permissions: offline_access, Mail.ReadWrite, Mail.Send, User.Read).
            </span>
            <div>
              <TextButton
                title="Open Microsoft Entra portal"
                tone="accent"
                leaves
                help="Opens entra.microsoft.com to create or inspect your app registration"
                onClick={() => openExternalUrl('https://entra.microsoft.com')}
              />
            </div>
          </div>

          <FormFieldGroup label="Application (client) ID">
            <LineField
              label="Application (client) ID"
              value={clientId}
              onChange={setClientId}
              placeholder="Paste the GUID from your Entra registration Overview"
              bad={clientIdLooksWrong}
              disabled={isRunning}
            />
            {clientIdLooksWrong && (
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.red),
                }}
              >
                That isn&apos;t a valid Application (client) ID GUID. Copy it from the
                registration&apos;s Overview page.
              </span>
            )}
          </FormFieldGroup>

          <FormFieldGroup label="Who signs in">
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <Segmented<OutlookTenantChoice>
                label="Outlook tenant"
                value={tenantChoice}
                disabled={isRunning}
                options={[
                  { value: 'organizations', title: 'Work or school' },
                  { value: 'common', title: 'Work, school or personal' },
                  { value: 'domain', title: 'One organisation' },
                ]}
                onChange={setTenantChoice}
              />
              {tenantChoice === 'domain' && (
                <LineField
                  label="Organisation's domain"
                  value={tenantDomain}
                  onChange={setTenantDomain}
                  placeholder="uni.example.edu"
                  disabled={isRunning}
                />
              )}
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  lineHeight: noteTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                {tenantWords}
              </span>
            </div>
          </FormFieldGroup>
        </div>
      ) : (
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
          <span
            style={{
              flex: 1,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            App registration {trimmedClientId.slice(0, 8)}…,{' '}
            {tenantChoice === 'organizations'
              ? 'work or school'
              : tenantChoice === 'common'
                ? 'work, school or personal'
                : tenantValue}
            .
          </span>
          <TextButton
            title="Change"
            tone="accent"
            disabled={isRunning}
            help="Change the Entra client ID or tenant"
            onClick={() => setEditingReg(true)}
          />
        </div>
      )}

      <FormFieldGroup label="Name in the inbox">
        <LineField
          label="Name in the inbox"
          value={label}
          onChange={setLabel}
          placeholder="Uni"
          disabled={isRunning}
        />
      </FormFieldGroup>

      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
        <MailButton
          title={isRunning ? 'Waiting for Microsoft…' : 'Sign in to Outlook'}
          busy={isRunning}
          disabled={!canStart && !isRunning}
          help="Starts Microsoft Device Code flow and opens microsoft.com/devicelogin"
          onClick={() => void handleStart()}
        />
        {isRunning && (
          <TextButton
            title="Cancel"
            tone="quiet"
            size="regular"
            help="Stops waiting. Nothing is added"
            onClick={() => void handleCancel()}
          />
        )}
      </div>

      {/* Live Microsoft Device Code card */}
      {phase === 'waiting' && devicePrompt && (
        <div
          data-testid="outlook-device-code-panel"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.s,
            padding: SPACE.m,
            borderRadius: ink.radius.card,
            backgroundColor: rgbaToCss(ink.card),
            border: `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`,
          }}
        >
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Open microsoft.com/devicelogin, enter this code, and sign in to your Outlook mailbox:
          </span>

          <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.l, flexWrap: 'wrap' }}>
            <span
              data-testid="outlook-user-code"
              style={{
                fontFamily: 'var(--font-mono)',
                fontSize: 22,
                fontWeight: 600,
                letterSpacing: '0.06em',
                color: rgbaToCss(ink.primary),
                userSelect: 'text',
              }}
            >
              {devicePrompt.userCode}
            </span>
            <TextButton
              title={copiedCode ? 'Copied' : 'Copy code'}
              tone="accent"
              help="Copies the device code"
              onClick={() => {
                void copyToClipboard(devicePrompt.userCode).then((ok) => {
                  if (ok) {
                    setCopiedCode(true);
                    setTimeout(() => setCopiedCode(false), 1800);
                  }
                });
              }}
            />
          </div>

          <div>
            <TextButton
              title="Open microsoft.com/devicelogin"
              tone="accent"
              leaves
              help="Opens Microsoft's device sign-in page in your browser"
              onClick={() => openExternalUrl(safeMicrosoftUrl(devicePrompt.verificationUrl))}
            />
          </div>

          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Waiting for confirmation from Microsoft… Refresh tokens stay in Windows Credential
            Manager; Woozy Mail never sees your password.
          </span>
        </div>
      )}

      {statusMessage && (
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(phase === 'failed' ? ink.red : ink.secondary),
          }}
        >
          {statusMessage}
        </span>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Add Other (IMAP / SMTP) Flow — Strict TLS 1.2+ / STARTTLS Only
// ---------------------------------------------------------------------------

function AddImapForm({
  onAdded,
}: {
  readonly onAdded?: () => void;
}): React.ReactElement {
  const ink = useInk();
  const { testImapAccount, addImapAccount } = useApp();

  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [label, setLabel] = useState('');
  const [showAdvanced, setShowAdvanced] = useState(false);

  const [imap, setImap] = useState<ImapEndpoint>({
    host: '',
    port: 993,
    security: 'tls',
    username: '',
  });
  const [smtp, setSmtp] = useState<ImapEndpoint>({
    host: '',
    port: 465,
    security: 'tls',
    username: '',
  });
  const [serversTouched, setServersTouched] = useState(false);
  const [hostsTouched, setHostsTouched] = useState(false);
  const [guessConfirmed, setGuessConfirmed] = useState(false);

  const [busyAction, setBusyAction] = useState<'none' | 'test' | 'add'>('none');
  const [statusText, setStatusText] = useState<string | null>(null);
  const [statusIsError, setStatusIsError] = useState(false);

  // SECURITY.md: never leave a typed password in memory on unmount
  useEffect(() => {
    return () => {
      setPassword('');
    };
  }, []);

  const found = useMemo(() => lookupImapProvider(email), [email]);
  const oauthOnly = useMemo(() => isOAuthOnlyEmail(email), [email]);

  const handleEmailChange = (nextEmail: string): void => {
    setEmail(nextEmail);
    setGuessConfirmed(false);
    const detected = lookupImapProvider(nextEmail);
    if (!serversTouched && detected) {
      setImap(detected.imap);
      setSmtp(detected.smtp);
    }
  };

  // SECURITY.md: Guessed servers get no password unasked
  const needsConfirm = Boolean(found && !found.isKnown && !hostsTouched && !guessConfirmed);
  const busy = busyAction !== 'none';
  const trimmedEmail = email.trim();

  const canSubmit =
    !busy &&
    EMAIL_RE.test(trimmedEmail) &&
    password.length > 0 &&
    !oauthOnly &&
    !needsConfirm &&
    isUsableEndpoint(imap) &&
    isUsableEndpoint(smtp);

  const buildPayload = () => ({
    email: trimmedEmail,
    password,
    imap: {
      host: imap.host.trim().toLowerCase(),
      port: imap.port,
      security: imap.security,
      username: imap.username.trim(),
    },
    smtp: {
      host: smtp.host.trim().toLowerCase(),
      port: smtp.port,
      security: smtp.security,
      username: smtp.username.trim(),
    },
    confirmGuessedServers: guessConfirmed || hostsTouched || Boolean(found?.isKnown),
  });

  const handleTest = async (): Promise<void> => {
    if (!canSubmit) return;
    setBusyAction('test');
    setStatusText(null);
    setStatusIsError(false);
    try {
      const res = await testImapAccount(buildPayload());
      const archiveInfo = res.archiveFolder ? ` Archive folder: ${res.archiveFolder}.` : '';
      setStatusText(
        res.message || `Signed in to both IMAP and SMTP over TLS.${archiveInfo} Nothing was sent.`
      );
      setStatusIsError(!res.ok);
    } catch (err) {
      if (err instanceof BridgeRpcError && err.code === RPC_ERROR_CODE.GUESSED_SERVERS_UNCONFIRMED) {
        setGuessConfirmed(false);
        setShowAdvanced(true);
      }
      setStatusText(err instanceof Error ? err.message : 'Connection test failed.');
      setStatusIsError(true);
      // Clear password from memory after a failed attempt (MailAccounts.swift:134)
      setPassword('');
    } finally {
      setBusyAction('none');
    }
  };

  const handleAdd = async (): Promise<void> => {
    if (!canSubmit) return;
    setBusyAction('add');
    setStatusText(null);
    setStatusIsError(false);
    try {
      await addImapAccount({
        ...buildPayload(),
        label: label.trim() || (found?.isKnown ? found.name : 'Mail'),
      });
      setPassword('');
      setEmail('');
      setLabel('');
      setServersTouched(false);
      setHostsTouched(false);
      setGuessConfirmed(false);
      setStatusText(`Added ${trimmedEmail}. Password saved in Windows Credential Manager.`);
      setStatusIsError(false);
      onAdded?.();
    } catch (err) {
      setStatusText(err instanceof Error ? err.message : 'Could not add IMAP account.');
      setStatusIsError(true);
      setPassword('');
    } finally {
      setBusyAction('none');
    }
  };

  const updateImapSecurity = (security: ImapSecurity): void => {
    setServersTouched(true);
    setImap((prev) => ({
      ...prev,
      security,
      port:
        security === 'tls' && prev.port === 143
          ? 993
          : security === 'starttls' && prev.port === 993
            ? 143
            : prev.port,
    }));
  };

  const updateSmtpSecurity = (security: ImapSecurity): void => {
    setServersTouched(true);
    setSmtp((prev) => ({
      ...prev,
      security,
      port:
        security === 'tls' && prev.port === 587
          ? 465
          : security === 'starttls' && prev.port === 465
            ? 587
            : prev.port,
    }));
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const labelTypo = resolveRoleTypography(ink, 'note', 600, 'label');

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      <span
        style={{
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
        }}
      >
        iCloud, Fastmail, Yahoo or any other mailbox that has IMAP and SMTP, with an app password.
        Passwords live only in Windows Credential Manager.
      </span>

      <FormFieldGroup label="Email">
        <LineField
          label="Email"
          value={email}
          onChange={handleEmailChange}
          placeholder="you@fastmail.com"
          disabled={busy}
        />
      </FormFieldGroup>

      <FormFieldGroup label="App password">
        <PasswordLineField
          label="App password"
          value={password}
          onChange={setPassword}
          placeholder="Made in your mail service's settings"
          disabled={busy}
          onKeyDown={(e) => {
            if (e.key === 'Enter' && canSubmit) {
              e.preventDefault();
              void handleAdd();
            }
          }}
        />
      </FormFieldGroup>

      {/* OAuth-only refusal */}
      {oauthOnly && (
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.red),
          }}
        >
          Gmail and Outlook sign in with OAuth rather than an IMAP password. Pick Gmail or Outlook
          above.
        </span>
      )}

      {/* Guessed-server confirmation guard (SECURITY.md) */}
      {!oauthOnly && needsConfirm && found && (
        <div
          data-testid="imap-guess-confirm"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.xs,
            padding: SPACE.m,
            borderRadius: ink.radius.card,
            backgroundColor: rgbaToCss(ink.card),
            border: `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`,
          }}
        >
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            These servers are only a guess from your address. Your password will be sent to{' '}
            <strong>{imap.host}</strong> and <strong>{smtp.host}</strong> when you test or add. Are
            they your mail servers?
          </span>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
            <TextButton
              title="Yes, use these servers"
              tone="accent"
              help="Confirms the guessed IMAP and SMTP hosts"
              onClick={() => setGuessConfirmed(true)}
            />
            <TextButton
              title="Edit in Advanced"
              tone="quiet"
              onClick={() => setShowAdvanced(true)}
            />
          </div>
        </div>
      )}

      {/* Known preset auto-detection feedback + helper link */}
      {!oauthOnly && found && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {found.isKnown
              ? `${found.name} settings filled in (${found.imap.host} / ${found.smtp.host}). ${found.appPasswordHint}`
              : needsConfirm
                ? found.appPasswordHint
                : `Servers confirmed (${imap.host} / ${smtp.host}). ${found.appPasswordHint}`}
          </span>
          {found.helperUrl && found.helperLabel && (
            <div>
              <TextButton
                title={found.helperLabel}
                tone="accent"
                leaves
                onClick={() => openExternalUrl(found.helperUrl!)}
              />
            </div>
          )}
        </div>
      )}

      <FormFieldGroup label="Name in the inbox">
        <LineField
          label="Name in the inbox"
          value={label}
          onChange={setLabel}
          placeholder={found?.isKnown ? found.name : 'Mail'}
          disabled={busy}
        />
      </FormFieldGroup>

      {/* Collapsible Advanced IMAP / SMTP server configuration */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
        <button
          type="button"
          aria-expanded={showAdvanced}
          onClick={() => setShowAdvanced((open) => !open)}
          className="woozy-focusable"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.xs,
            alignSelf: 'flex-start',
            minHeight: HEIGHT.compact,
            padding: 0,
            border: 'none',
            background: 'transparent',
            cursor: 'pointer',
            borderRadius: ink.radius.compact,
          }}
        >
          <span
            style={{
              display: 'inline-flex',
              transform: showAdvanced ? 'rotate(90deg)' : 'rotate(0deg)',
              transition: 'transform 160ms ease-out',
            }}
          >
            <MailIcon
              icon="chevron.right"
              size={ICON_SIZE.inline}
              weight={600}
              color={rgbaToCss(ink.secondary)}
            />
          </span>
          <span
            className="woozy-role-label"
            style={{
              fontFamily: labelTypo.fontFamily,
              fontSize: labelTypo.fontSizePx,
              fontWeight: labelTypo.fontWeight,
              letterSpacing: labelTypo.letterSpacingPx,
              lineHeight: labelTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Advanced server settings
          </span>
        </button>

        {showAdvanced && (
          <div
            data-testid="imap-advanced-panel"
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.l,
              padding: SPACE.m,
              borderRadius: ink.radius.card,
              backgroundColor: rgbaToCss(ink.card),
            }}
          >
            {/* Incoming IMAP */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <span
                className="woozy-role-label"
                style={{
                  fontFamily: labelTypo.fontFamily,
                  fontSize: labelTypo.fontSizePx,
                  fontWeight: labelTypo.fontWeight,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Incoming (IMAP)
              </span>
              <div style={{ display: 'flex', gap: SPACE.m, alignItems: 'center' }}>
                <div style={{ flex: 1 }}>
                  <LineField
                    label="Incoming (IMAP) server"
                    value={imap.host}
                    onChange={(host) => {
                      setServersTouched(true);
                      setHostsTouched(true);
                      setImap((prev) => ({ ...prev, host }));
                    }}
                    placeholder="imap.example.com"
                    disabled={busy}
                  />
                </div>
                <div style={{ width: 68 }}>
                  <LineField
                    label="IMAP port"
                    value={String(imap.port || '')}
                    onChange={(raw) => {
                      setServersTouched(true);
                      const num = Number(raw.replace(/\D/g, ''));
                      setImap((prev) => ({ ...prev, port: Number.isFinite(num) ? num : 0 }));
                    }}
                    digits
                    placeholder="993"
                    disabled={busy}
                  />
                </div>
              </div>
              <Segmented<ImapSecurity>
                label="IMAP TLS mode"
                value={imap.security}
                disabled={busy}
                options={[
                  { value: 'tls', title: 'SSL/TLS' },
                  { value: 'starttls', title: 'STARTTLS' },
                ]}
                onChange={updateImapSecurity}
              />
              <LineField
                label="Incoming (IMAP) username"
                value={imap.username}
                onChange={(username) => {
                  setServersTouched(true);
                  setImap((prev) => ({ ...prev, username }));
                }}
                placeholder="Username"
                disabled={busy}
              />
            </div>

            {/* Outgoing SMTP */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
              <span
                className="woozy-role-label"
                style={{
                  fontFamily: labelTypo.fontFamily,
                  fontSize: labelTypo.fontSizePx,
                  fontWeight: labelTypo.fontWeight,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Outgoing (SMTP)
              </span>
              <div style={{ display: 'flex', gap: SPACE.m, alignItems: 'center' }}>
                <div style={{ flex: 1 }}>
                  <LineField
                    label="Outgoing (SMTP) server"
                    value={smtp.host}
                    onChange={(host) => {
                      setServersTouched(true);
                      setHostsTouched(true);
                      setSmtp((prev) => ({ ...prev, host }));
                    }}
                    placeholder="smtp.example.com"
                    disabled={busy}
                  />
                </div>
                <div style={{ width: 68 }}>
                  <LineField
                    label="SMTP port"
                    value={String(smtp.port || '')}
                    onChange={(raw) => {
                      setServersTouched(true);
                      const num = Number(raw.replace(/\D/g, ''));
                      setSmtp((prev) => ({ ...prev, port: Number.isFinite(num) ? num : 0 }));
                    }}
                    digits
                    placeholder="465"
                    disabled={busy}
                  />
                </div>
              </div>
              <Segmented<ImapSecurity>
                label="SMTP TLS mode"
                value={smtp.security}
                disabled={busy}
                options={[
                  { value: 'tls', title: 'SSL/TLS' },
                  { value: 'starttls', title: 'STARTTLS' },
                ]}
                onChange={updateSmtpSecurity}
              />
              <LineField
                label="Outgoing (SMTP) username"
                value={smtp.username}
                onChange={(username) => {
                  setServersTouched(true);
                  setSmtp((prev) => ({ ...prev, username }));
                }}
                placeholder="Username"
                disabled={busy}
              />
            </div>

            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              TLS 1.2+ verified against the Windows system trust store is always required. Plain
              text and unverified certificates are refused.
            </span>
          </div>
        )}
      </div>

      {/* Actions */}
      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
        <MailButton
          title={busyAction === 'add' ? 'Checking…' : 'Add account'}
          busy={busyAction === 'add'}
          disabled={!canSubmit}
          help="Signs in to verify TLS and credentials, then adds the account"
          onClick={() => void handleAdd()}
        />
        <TextButton
          title={busyAction === 'test' ? 'Testing…' : 'Test connection'}
          tone="accent"
          size="regular"
          busy={busyAction === 'test'}
          disabled={!canSubmit}
          help="Signs in to IMAP and SMTP over TLS and signs out. Sends nothing"
          onClick={() => void handleTest()}
        />
      </div>

      {statusText && (
        <span
          data-testid="imap-status-message"
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(statusIsError ? ink.red : ink.secondary),
          }}
        >
          {statusText}
        </span>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// MailAccountsPanel (used inside Settings -> Accounts AND MailAccountsModal)
// ---------------------------------------------------------------------------

export interface MailAccountsPanelProps {
  /** Compact spacing when embedded inside Settings › Accounts. */
  readonly embedded?: boolean;
  /** Ultra-compact layout for embedding inside FTUE Step 2 (Connect Mail). */
  readonly compact?: boolean;
  /** Optional initial Add tab selection (defaults to 'gmail'). */
  readonly initialAddTab?: AddAccountTab;
  /** Optional callback fired whenever an account is connected. */
  readonly onAccountAdded?: () => void;
  readonly className?: string;
}

export function MailAccountsPanel({
  embedded = false,
  compact = false,
  initialAddTab = 'gmail',
  onAccountAdded,
  className,
}: MailAccountsPanelProps): React.ReactElement {
  const ink = useInk();
  const {
    bridge,
    accounts,
    listedAccounts,
    accountsMeta,
    accountErrors,
    lastMailSync,
    mailRows,
    pendingSends,
    status,
    refreshAccountsList,
    refreshCalendar,
    updateAccountMeta,
    removeAccount,
    pushToast,
  } = useApp();

  const [addTab, setAddTab] = useState<AddAccountTab>(initialAddTab);
  const [confirmingId, setConfirmingId] = useState<string | null>(null);
  const [busyAccountId, setBusyAccountId] = useState<string | null>(null);
  const [panelError, setPanelError] = useState<string | null>(null);
  const [nativeGoogleEmails, setNativeGoogleEmails] = useState<Set<string>>(new Set());
  const [removalNote, setRemovalNote] = useState<{ text: string; command: string | null } | null>(
    null
  );
  const [reconnectingAccountId, setReconnectingAccountId] = useState<string | null>(null);
  const reconnectSessionRef = useRef<string | null>(null);
  const reconnectAttemptRef = useRef(0);
  const reconnectPollTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const reconnectBrowserOpenedRef = useRef<string | null>(null);
  const panelUnmountedRef = useRef(false);

  const stopReconnectPoll = useCallback(() => {
    if (reconnectPollTimerRef.current !== null) {
      clearTimeout(reconnectPollTimerRef.current);
      reconnectPollTimerRef.current = null;
    }
  }, []);

  useEffect(() => {
    panelUnmountedRef.current = false;
    return () => {
      panelUnmountedRef.current = true;
      reconnectAttemptRef.current += 1;
      stopReconnectPoll();
      const sid = reconnectSessionRef.current;
      if (sid) {
        reconnectSessionRef.current = null;
        void rpcGmailOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
      }
    };
  }, [bridge, stopReconnectPoll]);

  useEffect(() => {
    setAddTab(initialAddTab);
  }, [initialAddTab]);

  useEffect(() => {
    if (!accountsMeta) {
      void refreshAccountsList().catch(() => {});
    }
  }, [accountsMeta, refreshAccountsList]);

  // Query native Google OAuth signed-in emails so AccountRow distinguishes Google Sign-In vs legacy gog CLI
  const refreshNativeEmails = useCallback(async () => {
    try {
      const res = await rpcGmailListNative(bridge);
      setNativeGoogleEmails(new Set(res.signedInEmails.map((e) => e.toLowerCase())));
    } catch {
      // Ignore if unavailable
    }
  }, [bridge]);

  useEffect(() => {
    void refreshNativeEmails();
    const unsubDemo = subscribeDemoV14Store(bridge, () => {
      void refreshNativeEmails();
    });
    return unsubDemo;
  }, [bridge, refreshNativeEmails, accountsMeta]);

  const effectiveNativeEmails = useMemo(() => {
    const set = new Set(nativeGoogleEmails);
    const readinessNative = (
      accountsMeta?.gmailReadiness as { nativeEmails?: readonly string[] } | undefined
    )?.nativeEmails;
    if (Array.isArray(readinessNative)) {
      for (const e of readinessNative) set.add(e.toLowerCase());
    }
    return set;
  }, [nativeGoogleEmails, accountsMeta]);

  const effectiveEntries: ListedAccount[] = useMemo(() => {
    if (listedAccounts.length > 0) return listedAccounts;
    return accounts.map((account) => ({
      account,
      hidden: false,
      signature: null,
      error: accountErrors[account.id] ?? null,
      imapConfig: null,
    }));
  }, [listedAccounts, accounts, accountErrors]);

  const resolveHealth = useCallback(
    (
      entry: ListedAccount
    ): { readonly kind: 'working' | 'notReadYet' | 'hidden' | 'error'; readonly text: string } => {
      if (entry.hidden) {
        return { kind: 'hidden', text: 'Hidden' };
      }
      const err = entry.error || accountErrors[entry.account.id];
      if (err && err.trim().length > 0) {
        return { kind: 'error', text: err };
      }
      const hasLoaded =
        lastMailSync !== null ||
        status.ready ||
        mailRows.some((r) => r.account.id === entry.account.id);
      return hasLoaded
        ? { kind: 'working', text: 'Working' }
        : { kind: 'notReadYet', text: 'Not read yet' };
    },
    [accountErrors, lastMailSync, mailRows, status.ready]
  );

  const handleRename = async (account: MailAccount, nextLabel: string): Promise<void> => {
    setPanelError(null);
    try {
      await updateAccountMeta({ accountId: account.id, label: nextLabel });
    } catch (err) {
      setPanelError(err instanceof Error ? err.message : 'Could not rename account.');
    }
  };

  const handleRecolor = async (account: MailAccount, colorIndex: number): Promise<void> => {
    setPanelError(null);
    try {
      await updateAccountMeta({ accountId: account.id, colorIndex });
    } catch (err) {
      setPanelError(err instanceof Error ? err.message : 'Could not change account colour.');
    }
  };

  const handleUpdateSignature = async (account: MailAccount, signature: string): Promise<void> => {
    setPanelError(null);
    try {
      await updateAccountMeta({ accountId: account.id, signature: signature || null });
    } catch (err) {
      setPanelError(err instanceof Error ? err.message : 'Could not save signature.');
    }
  };

  const handleShowAgain = async (account: MailAccount): Promise<void> => {
    setPanelError(null);
    setRemovalNote(null);
    setBusyAccountId(account.id);
    try {
      await updateAccountMeta({ accountId: account.id, hidden: false });
    } catch (err) {
      setPanelError(err instanceof Error ? err.message : 'Could not show account again.');
    } finally {
      setBusyAccountId(null);
    }
  };

  const handleCancelReconnectGoogle = useCallback(async (): Promise<void> => {
    reconnectAttemptRef.current += 1;
    stopReconnectPoll();
    const sid = reconnectSessionRef.current;
    reconnectSessionRef.current = null;
    setReconnectingAccountId(null);
    setBusyAccountId(null);
    if (sid) {
      await rpcGmailOAuthStatus(bridge, { sessionId: sid, cancel: true }).catch(() => {});
    }
  }, [bridge, stopReconnectPoll]);

  const pollReconnectGoogle = useCallback(
    (sessionId: string, deadline: number) => {
      stopReconnectPoll();
      if (Date.now() > deadline) {
        reconnectSessionRef.current = null;
        setReconnectingAccountId(null);
        setBusyAccountId(null);
        setPanelError('Google sign-in timed out. Try signing in again.');
        void rpcGmailOAuthStatus(bridge, { sessionId, cancel: true }).catch(() => {});
        return;
      }
      reconnectPollTimerRef.current = setTimeout(() => {
        void (async () => {
          if (panelUnmountedRef.current || reconnectSessionRef.current !== sessionId) return;
          try {
            const st = await rpcGmailOAuthStatus(bridge, { sessionId });
            if (panelUnmountedRef.current || reconnectSessionRef.current !== sessionId) return;
            if (st.status === 'completed') {
              reconnectSessionRef.current = null;
              focusMainWindowSafe();
              try {
                await refreshAccountsList();
                await Promise.all([
                  refreshNativeEmails().catch(() => {}),
                  refreshCalendar().catch(() => {}),
                ]);
              } catch (refreshErr) {
                if (!panelUnmountedRef.current) {
                  const msg =
                    refreshErr instanceof Error
                      ? refreshErr.message
                      : 'Reconnected Google account, but could not refresh accounts.';
                  setPanelError(msg);
                  pushToast({ text: msg, tone: 'failed' });
                }
              } finally {
                if (!panelUnmountedRef.current) {
                  setReconnectingAccountId(null);
                  setBusyAccountId(null);
                }
              }
              return;
            }
            if (
              st.status === 'pending' ||
              st.status === 'waitingBrowser' ||
              st.status === 'exchangingToken'
            ) {
              if (st.authUrl) {
                const verified = safeGoogleOAuthUrl(st.authUrl);
                if (verified && reconnectBrowserOpenedRef.current !== sessionId) {
                  reconnectBrowserOpenedRef.current = sessionId;
                  openExternalUrl(verified);
                }
              }
              if (st.status === 'exchangingToken') {
                focusMainWindowSafe();
              }
              pollReconnectGoogle(sessionId, deadline);
              return;
            }
            reconnectSessionRef.current = null;
            setReconnectingAccountId(null);
            setBusyAccountId(null);
            if (st.status === 'needsClientConfig') {
              setPanelError(
                st.error ??
                  'Google OAuth client JSON is not configured. Import a Desktop app OAuth JSON under Add Gmail below.'
              );
            } else if (st.status !== 'cancelled') {
              setPanelError(st.error ?? 'Could not reconnect Google account.');
            }
          } catch (err) {
            if (panelUnmountedRef.current || reconnectSessionRef.current !== sessionId) return;
            reconnectSessionRef.current = null;
            setReconnectingAccountId(null);
            setBusyAccountId(null);
            setPanelError(
              err instanceof Error ? err.message : 'Could not reconnect Google account.'
            );
          }
        })();
      }, 650);
    },
    [bridge, pushToast, refreshAccountsList, refreshCalendar, refreshNativeEmails, stopReconnectPoll]
  );

  const handleReconnectGoogle = async (account: MailAccount): Promise<void> => {
    if (reconnectingAccountId !== null) return;
    setPanelError(null);
    reconnectAttemptRef.current += 1;
    const myAttempt = reconnectAttemptRef.current;
    setBusyAccountId(account.id);
    setReconnectingAccountId(account.id);
    try {
      const start = await rpcGmailStartOAuth(bridge, { loginHint: account.email });
      if (panelUnmountedRef.current || reconnectAttemptRef.current !== myAttempt) {
        if (start.sessionId) {
          void rpcGmailOAuthStatus(bridge, { sessionId: start.sessionId, cancel: true }).catch(() => {});
        }
        return;
      }
      if (start.status === 'needsClientConfig') {
        setReconnectingAccountId(null);
        setBusyAccountId(null);
        setPanelError(
          start.error ??
            'Google OAuth client JSON is not configured. Import a Desktop app OAuth JSON under Add Gmail below.'
        );
        return;
      }
      if (
        start.status === 'failed' ||
        start.status === 'declined' ||
        start.status === 'timedOut' ||
        start.status === 'cancelled' ||
        !start.sessionId
      ) {
        setReconnectingAccountId(null);
        setBusyAccountId(null);
        if (start.status !== 'cancelled') {
          setPanelError(start.error ?? 'Could not start Google reconnect.');
        }
        return;
      }
      const verified = safeGoogleOAuthUrl(start.authUrl);
      if (verified) {
        reconnectBrowserOpenedRef.current = start.sessionId;
        openExternalUrl(verified);
      } else if (start.authUrl) {
        await rpcGmailOAuthStatus(bridge, { sessionId: start.sessionId, cancel: true }).catch(() => {});
        if (!panelUnmountedRef.current && reconnectAttemptRef.current === myAttempt) {
          setReconnectingAccountId(null);
          setBusyAccountId(null);
          setPanelError('Refused untrusted OAuth URL (only https://accounts.google.com is allowed).');
        }
        return;
      }
      reconnectSessionRef.current = start.sessionId;
      pollReconnectGoogle(start.sessionId, Date.now() + 5 * 60_000);
    } catch (err) {
      if (panelUnmountedRef.current || reconnectAttemptRef.current !== myAttempt) return;
      setReconnectingAccountId(null);
      setBusyAccountId(null);
      setPanelError(err instanceof Error ? err.message : 'Could not reconnect Google account.');
    }
  };

  const handleConfirmRemove = async (
    account: MailAccount,
    authMode: AccountAuthMode
  ): Promise<void> => {
    setPanelError(null);
    if (pendingSends.length > 0) {
      setPanelError(
        `An email is still waiting to go. Wait for it to send before removing ${account.label}.`
      );
      setConfirmingId(null);
      return;
    }

    setBusyAccountId(account.id);
    try {
      if (account.kind === 'gmail' && authMode === 'oauth') {
        const res = await rpcGmailSignOut(bridge, {
          email: account.email,
          accountId: account.id,
        });
        await refreshAccountsList();
        await refreshNativeEmails();
        setConfirmingId(null);
        setRemovalNote({
          text: `Signed out and removed ${account.email}. Its Google OAuth refresh token was deleted from Windows Credential Manager and cached mail was cleared.`,
          command: res.stillInGog ? res.manualRevokeCommand : null,
        });
      } else {
        await removeAccount(account.id);
        setConfirmingId(null);
        if (account.kind === 'gmail') {
          setRemovalNote({
            text: `${account.email} is hidden from Woozy Mail and its mail has left this PC. gog.exe still keeps its Google sign-in. To sign it out of gog.exe as well, run this in PowerShell:`,
            command: `gog.exe auth remove '${account.email}'`,
          });
        } else if (account.kind === 'outlook') {
          setRemovalNote({
            text: `Removed ${account.email}. Its refresh token was deleted from Windows Credential Manager and its cached mail was cleared.`,
            command: null,
          });
        } else {
          setRemovalNote({
            text: `Removed ${account.email} and its saved app password from Windows Credential Manager. Nothing in the mailbox itself was changed.`,
            command: null,
          });
        }
      }
    } catch (err) {
      setPanelError(err instanceof Error ? err.message : 'Could not remove account.');
    } finally {
      setBusyAccountId(null);
    }
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const bodySemi = resolveRoleTypography(ink, 'body', 600, 'body');

  return (
    <div
      data-testid="mail-accounts-panel"
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.l,
        maxWidth: embedded ? undefined : 600,
        width: '100%',
      }}
    >
      {!compact && (
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Every account here feeds the one inbox. Each row&apos;s dot is the dot its mail carries in
          the list.
        </span>
      )}

      {/* Connected accounts list (shown in both Settings and compact FTUE Step 2 per FTUE-10) */}
      {effectiveEntries.length > 0 && (
        <div
          data-testid="connected-accounts-list"
          style={{
            display: 'flex',
            flexDirection: 'column',
            ...(compact
              ? {
                  padding: `0 ${SPACE.m}px`,
                  borderRadius: ink.style.squareShapes ? 0 : 8,
                  backgroundColor: rgbaToCss(ink.paper),
                  border: `1px solid ${rgbaToCss(ink.rule)}`,
                }
              : {}),
          }}
        >
          {effectiveEntries.map((entry, idx) => {
            const authMode = resolveAccountAuthMode(entry, effectiveNativeEmails);
            return (
              <React.Fragment key={entry.account.id}>
                {idx > 0 && (
                  <div
                    aria-hidden="true"
                    style={{
                      height: 'var(--ink-hairline)',
                      backgroundColor: rgbaToCss(ink.rule),
                    }}
                  />
                )}
                <AccountRow
                  entry={entry}
                  authMode={authMode}
                  health={resolveHealth(entry)}
                  confirmingRemoval={confirmingId === entry.account.id}
                  busy={busyAccountId === entry.account.id}
                  reconnecting={reconnectingAccountId === entry.account.id}
                  onRename={handleRename}
                  onRecolor={handleRecolor}
                  onUpdateSignature={handleUpdateSignature}
                  onShowAgain={handleShowAgain}
                  onReconnectGoogle={handleReconnectGoogle}
                  onCancelReconnectGoogle={handleCancelReconnectGoogle}
                  onAskRemove={(id) => {
                    setRemovalNote(null);
                    setConfirmingId(id);
                  }}
                  onConfirmRemove={handleConfirmRemove}
                  onCancelRemove={() => setConfirmingId(null)}
                />
              </React.Fragment>
            );
          })}
          {reconnectingAccountId && (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: SPACE.s,
                paddingBottom: SPACE.s,
              }}
            >
              <span style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                Waiting for Google sign-in in your browser…
              </span>
              <TextButton
                title="Cancel sign-in"
                tone="quiet"
                onClick={() => void handleCancelReconnectGoogle()}
              />
            </div>
          )}
        </div>
      )}

      {panelError && (
        <span
          role="alert"
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.red),
          }}
        >
          {panelError}
        </span>
      )}

      {removalNote && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {removalNote.text}
          </span>
          {removalNote.command && <CommandSnippet command={removalNote.command} />}
        </div>
      )}

      {/* Divider before Add an account */}
      {!compact && effectiveEntries.length > 0 && (
        <div
          aria-hidden="true"
          style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule) }}
        />
      )}

      {/* Add an account section */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
        <h3
          style={{
            margin: 0,
            paddingTop: SPACE.xs,
            fontFamily: bodySemi.fontFamily,
            fontSize: bodySemi.fontSizePx,
            fontWeight: bodySemi.fontWeight,
            lineHeight: bodySemi.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          Add an account
        </h3>

        <div>
          <Segmented<AddAccountTab>
            label="Kind of account"
            value={addTab}
            options={[
              { value: 'gmail', title: 'Gmail', help: 'Connect Gmail & Google Calendar with Continue with Google' },
              {
                value: 'outlook',
                title: 'Outlook',
                help: 'Add an Outlook or Microsoft 365 account',
              },
              {
                value: 'imap',
                title: 'Other (IMAP)',
                help: 'Add iCloud, Fastmail, Yahoo, or any IMAP/SMTP mailbox',
              },
            ]}
            onChange={setAddTab}
          />
        </div>

        {addTab === 'gmail' && <AddGmailForm onAdded={() => { void refreshNativeEmails(); onAccountAdded?.(); }} />}
        {addTab === 'outlook' && <AddOutlookForm onAdded={onAccountAdded} />}
        {addTab === 'imap' && <AddImapForm onAdded={onAccountAdded} />}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Standalone MailAccountsModal (opened from ConnectCard or menu)
// ---------------------------------------------------------------------------

export interface MailAccountsModalProps {
  readonly open?: boolean;
  readonly onClose?: () => void;
}

export function MailAccountsModal({
  open: controlledOpen,
  onClose,
}: MailAccountsModalProps = {}): React.ReactElement | null {
  const ink = useInk();
  const { accountsModalOpen, setAccountsModalOpen } = useApp();

  const isOpen = controlledOpen ?? accountsModalOpen;
  const previousFocusRef = useRef<HTMLElement | null>(null);
  const close = useCallback(() => {
    if (onClose) onClose();
    else setAccountsModalOpen(false);
  }, [onClose, setAccountsModalOpen]);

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

  useEffect(() => {
    if (!isOpen) return;
    const onKey = (event: KeyboardEvent): void => {
      if (event.isComposing || event.defaultPrevented) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        close();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [isOpen, close]);

  if (!isOpen) return null;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const hard = ink.style.hardShadow;
  const shadow = hard
    ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
    : shadowsToCss(ink.modalShadows);

  return (
    <div
      role="presentation"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) close();
      }}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 140,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: SPACE.l,
        backgroundColor: rgbaToCss(withAlpha(ink.sidebar, 0.92)),
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="Mail accounts"
        className="woozy-animate-modal"
        style={{
          display: 'flex',
          flexDirection: 'column',
          width: 'min(600px, calc(100vw - 32px))',
          maxHeight: 'min(700px, calc(100vh - 32px))',
          backgroundColor: rgbaToCss(ink.paper),
          borderRadius: ink.radius.modal,
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: shadow,
          overflow: 'hidden',
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.l,
            paddingBottom: SPACE.m,
            borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            flexShrink: 0,
          }}
        >
          <h2
            className="woozy-type-title"
            style={{
              margin: 0,
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            Mail accounts
          </h2>
          <TextButton
            title="Done"
            tone="accent"
            size="regular"
            help="Close Mail accounts, Esc"
            onClick={close}
            style={{ marginRight: -EDGE.word }}
          />
        </div>

        <div
          style={{
            flex: 1,
            overflowY: 'auto',
            paddingLeft: SPACE.xl,
            paddingRight: SPACE.xl,
            paddingTop: SPACE.l,
            paddingBottom: SPACE.xl,
          }}
        >
          <MailAccountsPanel />
        </div>
      </div>
    </div>
  );
}
