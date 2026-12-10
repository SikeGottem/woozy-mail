<!-- How the IMAP/SMTP provider is built and why: the transport, how mail maps onto Woozy Mail, why there is no POP, why there is no import from Apple Mail, and what OAuth would need. -->
# IMAP and SMTP accounts

Any mailbox that speaks IMAP (reading) and SMTP (sending) can be added in **Mail Accounts**. The code is the
`WoozyMailIMAP` target; `IMAPProvider` is its `MailProvider`.

## Transport

Foundation's `URLSessionStreamTask` carries one TCP connection per server. It was chosen over Network.framework and over
SwiftNIO (swift-nio-imap with swift-nio-ssl):

- **STARTTLS needs a connection that turns into TLS part-way.** `URLSessionStreamTask.startSecureConnection()` does
  exactly that. Network.framework's `NWConnection` cannot add TLS to a connection that is already open, so it can't do
  STARTTLS at all.
- **The system's TLS and trust store.** The handshake and the certificate check are Apple's, and the check runs in a
  URLSession delegate the app controls. swift-nio-ssl brings its own TLS library (BoringSSL).
- **No new dependencies.** The package pins its one dependency exactly. swift-nio-imap would add SwiftNIO, NIOSSL and
  their own dependencies for a client that needs a dozen commands.

The cost is a hand-written client. It is small and covers only what the provider uses: CAPABILITY, STARTTLS,
AUTHENTICATE PLAIN (with or without SASL-IR), LOGIN, LIST, SELECT/EXAMINE, NOOP, UID SEARCH, FETCH/UID FETCH, UID STORE,
UID MOVE, or UID COPY with UID EXPUNGE, CREATE and APPEND. On the SMTP side it covers EHLO, STARTTLS,
AUTH PLAIN/LOGIN, MAIL, RCPT, DATA, RSET and QUIT. Responses with literals, synchronising and `LITERAL+` literals,
modified UTF-7 mailbox names and BODYSTRUCTURE are handled.

There is one IMAP connection per account, used by one command at a time and opened again when it drops. Reads and flag
changes are tried once more on a fresh connection; moves and sends are not. Each send opens its own SMTP connection. Every
read and write has a 30-second timeout.

## How IMAP maps onto Woozy Mail

| Woozy Mail | IMAP |
|---|---|
| Inbox | the newest messages of INBOX (opened read-only with EXAMINE; bodies read with `BODY.PEEK`, so looking never marks anything read), grouped into threads |
| Thread | IMAP has no thread ids. Messages are grouped by Message-ID, In-Reply-To and References. The server's `THREAD` answer is deliberately not used: RFC 5256 lets it join unrelated mail by subject, and every action (open, reply, archive, mark read) must act on exactly what the inbox showed, so one grouping rule is used everywhere. A reply with neither header is matched by its subject and the same people. The user's own replies are joined in from the Sent mailbox. A thread's id comes from the first message its References name, so it stays the same across syncs, launches and moves. |
| Message id | its Message-ID, which survives a move (else where it is) |
| Body | the text/plain part, cleaned by the same cleaner as Gmail; the text/html part is kept for the web view |
| Attachments | listed from BODYSTRUCTURE, fetched by section only when clicked |
| Read / unread | `\Seen` (unread on the newest incoming message, as other mail apps do) |
| Star | `\Flagged` |
| Archive | moved to the mailbox with SPECIAL-USE `\Archive`, else one named "Archive", else a new "Archive". Without MOVE: copied, then only those originals expunged (UIDPLUS); a copy left by an interrupted archive is reused only when provably the same message |
| Unarchive | moved back from there to INBOX |
| Search | the query is parsed (`MailQuery`: from:, to:, subject:, is:unread/read/starred, before:, after:, in:, quoted phrases, words) into server-side `SEARCH` keys (FROM, TO/CC, SUBJECT, TEXT per word, UNSEEN/SEEN, FLAGGED, BEFORE/SINCE) in INBOX, Archive and Sent (or the folders `in:` names), grouped into whole threads, delivered 12 at a time. `has:attachment` is checked after the threads are built; Gmail-only operators find nothing |
| Send | SMTP, with Message-ID, Date, In-Reply-To and References, UTF-8 headers as encoded words, the text as quoted-printable, files as multipart/mixed; Bcc only in the envelope; then a copy APPENDed to SPECIAL-USE `\Sent` |
| Bulk / automated | List-Id, List-Unsubscribe, Precedence bulk/list/junk or a no-reply sender make a thread bulk; Auto-Submitted marks a message automated. List-Unsubscribe and List-Unsubscribe-Post are kept on the message for the Unsubscribe line |

## Why there is no POP

POP3 fetches messages from one mailbox and can delete them. It has no folders, no flags, no server-side search and no
way to move a message. Archive, unarchive, star and read state could not reach the server, so they would differ between
this Mac and every other device. Search would only cover what was downloaded, and threads would lose the user's own sent
replies. Every service that offers POP and is worth adding also offers IMAP for the same mailbox. So POP is not built,
and an account that only has POP can't be added.

## Why there is no "import from Apple Mail"

We looked into it from Apple's documentation and from how macOS is known to work. No real Mail data on any Mac was read.

- Apple Mail's accounts live in the system's Internet Accounts store (`~/Library/Accounts`) and Mail's own settings in
  `~/Library/Mail`. Both are protected by macOS privacy controls (TCC). Another app can only read them if the user grants
  it Full Disk Access. Asking for that to copy a few server names would be far more access than the job needs, and the
  file formats are private and change between macOS versions.
- There is no public API for listing Internet Accounts or Mail's accounts. Apple's `Accounts` framework is deprecated,
  and on macOS it never exposed mail accounts to third-party apps.
- Mail's passwords and tokens are in the Keychain under Apple's own access groups. No other app can read them, with or
  without Full Disk Access, and iCloud Mail signs in with Apple's own token, not a password.

So even the most invasive approach would give the server names and still not the password. The built-in table already
fills in those names for iCloud, Fastmail and Yahoo, and makes a plain guess for any other domain. **Mail Accounts** says
this in one sentence. A dropped `.mobileconfig` profile is the one honest import that could be added later: it is a
file the user hands over, and it can hold IMAP and SMTP settings. It is not built yet.

The servers are not looked up online either. Mozilla's autoconfig database and a domain's own
`autoconfig.<domain>` would send the user's domain to a third party. That would need its own button that says so.

## OAuth

Gmail and Microsoft 365 / Outlook.com no longer take passwords over IMAP; they need OAuth 2.0 with SASL `XOAUTH2` (or
`OAUTHBEARER`). Building it would need, for each provider:

1. An app registration of its own, with a client id and the IMAP/SMTP scopes (`https://mail.google.com/` for Google,
   `IMAP.AccessAsUser.All` and `SMTP.Send` for Microsoft). Google treats that scope as restricted, which needs a security
   review before anyone outside the developer's test users can use it.
2. A sign-in flow: a browser with PKCE and a loopback redirect, or Microsoft's device code, like `--outlook-signin`.
3. The refresh token in the Keychain, as the Outlook token store does, and an access token refreshed before each
   connection.
4. `AUTHENTICATE XOAUTH2` in the IMAP client and `AUTH XOAUTH2` in the SMTP client, in place of PLAIN.

Woozy Mail already reaches both services another way (gog for Gmail, Microsoft Graph for Outlook), so this is left out.
**Mail Accounts** sends Gmail and Outlook addresses back to those.

## Proven, and not

Everything above is tested against a fake IMAP server and a fake SMTP server that the tests run on localhost, with a
throwaway certificate. It has **not** been tried against any real mail server or account.
