<!-- Where Woozy Mail keeps mail passwords and tokens, what it never stores, and how its mail connections are secured. -->
# Security notes

## Where passwords and tokens live

- **IMAP/SMTP app passwords** are kept only in your macOS login Keychain, as a generic password item with the service
  name **Woozy Mail IMAP** and your email address as the account. You can see or delete it in Keychain Access.
  Removing the account in **Mail Accounts** deletes that item.
- **Outlook** refresh tokens are in the Keychain under `com.woozy.mail.outlook`.
- **Gmail & Google Calendar** refresh tokens (via native "Continue with Google" OAuth with PKCE) are kept in the macOS login Keychain under `com.woozy.mail.google`. Access tokens live in memory only and never touch disk files or logs. Legacy `gog` sign-ins remain supported as a migration fallback.

## What is never stored or written

An IMAP password is never written to `accounts.json` (which holds only server names, ports, the TLS mode and the
username), to the mail cache, to the log, to user defaults or to any other file, and it is never part of an error
message. The app reads it from the Keychain only when it connects, and it is not kept in the account settings in memory.
If a hand-edited `accounts.json` holds a `"password"` key, it is ignored and dropped the next time the file is saved.
The tests use an in-memory stand-in for the Keychain and a made-up password, and never touch the real Keychain.

## How mail connections are secured

- **TLS always.** SSL/TLS from the first byte (IMAP 993, SMTP 465), or STARTTLS (IMAP 143, SMTP 587) where the upgrade
  is required. There is no plain-text setting; an `accounts.json` entry asking for one is not loaded.
- **Before TLS only the handshake words are sent** (`CAPABILITY`/`STARTTLS`, `EHLO`/`STARTTLS`). A server that does not
  offer STARTTLS, refuses it, or sends anything after its yes and before the handshake is refused before any name or
  password goes out. What the server said before TLS is thrown away and asked again over TLS.
- **Certificates are checked by macOS** against the system trust store and the host name you entered. There is no
  "accept anyway"; a certificate macOS doesn't trust ends the connection. TLS 1.2 is the oldest version accepted (a test server limited to TLS 1.1 is refused, while a client allowing TLS 1.0 reaches it).
- **Sign-in** is SASL PLAIN or LOGIN with an app password, only over the verified TLS connection. OAuth sign-in (which
  Gmail and Microsoft require for IMAP) is not built; see [docs/IMAP.md](docs/IMAP.md).
- **No mail is lost by archiving.** Archive is an IMAP `UID MOVE`. Without the MOVE extension it copies the messages to
  Archive, and only after the copy succeeded marks those originals `\Deleted` and expunges exactly those UIDs
  (`UID EXPUNGE`, which needs UIDPLUS). That expunge is the one place the app removes anything. A copy is skipped only when
  the message is provably already in Archive from an interrupted earlier archive: the identical Message-ID header, the
  same size and the same arrival time. Anything less (a look-alike with the same Message-ID) is copied again, since a
  duplicate in Archive is harmless. A server with neither extension is refused.
- **Guessed servers get no password unasked.** For an address not in the built-in table the servers are only a guess,
  and the window shows them and asks before Test or Add sends the password anywhere, until the host names themselves are
  typed by hand.
- **Bounded reading.** Before TLS only a few short lines are read; after it every answer has size, line and count caps,
  and every exchange an overall deadline, so a hostile or broken server can't exhaust memory or hold the connection.
- **Attachments are quarantined.** Every file fetched from an email (Gmail and IMAP) carries the `com.apple.quarantine`
  flag, so macOS checks it with Gatekeeper before it opens.
- **A send is never retried.** If the server took the message and gave no clear answer, the app says it may have gone.

## Reporting a problem

Open an issue on the repository, or, for something that should not be public, contact the maintainer privately first.
