# Privacy Policy — Woozy Mail

**Effective Date:** December 11, 2026  
**Last Updated:** December 11, 2026  
**Developer:** Ethan Wu (`SikeGottem/woozy-mail`)  
**Contact:** ethanwu08@icloud.com

Woozy Mail is a local-first macOS desktop email and calendar client. Your emails, calendar events, tasks, and credentials stay on your Mac and are never sent to any Woozy Mail server — because Woozy Mail does not operate a backend server or store user data in the cloud.

---

## 1. Data We Access

When you connect an account in Woozy Mail, the app connects **directly from your Mac** to your mail and calendar providers:

- **Google / Gmail & Google Calendar (via OAuth 2.0):**
  - `https://www.googleapis.com/auth/gmail.modify`: To display your inbox and threads, search mail, archive, star, mark messages read/unread, download attachments you open, and send replies or new emails that you explicitly initiate.
  - `https://www.googleapis.com/auth/calendar`: To display your Google Calendars and events alongside your inbox, respond to calendar invitations, and create, update, or delete events at your explicit direction.
  - `https://www.googleapis.com/auth/userinfo.email`: To identify the connected Google account's email address during sign-in.
- **Microsoft 365 / Outlook (via OAuth 2.0):** Mailbox messages, folders, and sending emails via Microsoft Graph.
- **IMAP / SMTP Accounts:** Mailbox messages and sending emails directly through the mail servers you configure.

## 2. How Your Data Is Used & Stored

- **100% Local Storage on Your Mac:**
  - Cached email metadata, thread summaries, and local preferences are stored locally in `~/.woozy-mail/` (including `mail.db`, `accounts.json`, and `calendar.json`).
  - **Credentials & Tokens:** OAuth refresh tokens (Google `com.woozy.mail.google`, Outlook `com.woozy.mail.outlook`), IMAP app passwords, and optional AI API keys are stored exclusively in your **macOS login Keychain**. They are never written to plain-text config files, caches, or logs.
  - **Zero Telemetry / Zero Woozy Servers:** Woozy Mail does not collect analytics, crash reports, behavioral tracking, advertising identifiers, or any copy of your emails or contacts on any developer-owned server.
- **AI Assistance (Optional & User-Controlled):**
  - By default, Woozy Mail uses Apple's on-device Apple Intelligence model on your Mac so no email content leaves your device.
  - Only if you explicitly configure an external AI provider (such as Anthropic, OpenAI, Google Gemini, Groq, OpenRouter, Jev/TypeSafe AI, or a local Ollama server) in **Settings → Writing**, Woozy Mail sends the minimal email text needed to generate inbox summaries or reply drafts directly from your Mac to the provider you chose, under that provider's own privacy policy.
  - **Woozy Mail never uses Google Workspace API data (Gmail or Google Calendar data) to develop, improve, or train generalized AI or machine learning models.**

## 3. Google API Services User Data Policy Compliance (Limited Use)

Woozy Mail's use and transfer to any other app of information received from Google APIs strictly adheres to the **[Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy)**, including the **Limited Use** requirements:

1. Google user data is accessed solely to provide and improve user-facing email and calendar features inside Woozy Mail on your device.
2. Google user data is never transferred or sold to third parties, data brokers, or advertising platforms (except as necessary to operate user-initiated features such as an AI provider you explicitly connect, or as required by law).
3. Google user data is never used for serving advertisements, including retargeting, personalized, or interest-based advertising.
4. Humans do not read your Google user data — the developer has no access to your local machine, Keychain, or mailbox data.
5. Google Workspace API data is strictly never used to train generalized AI/ML models.

## 4. Data Retention & Deletion

Because all data lives locally on your Mac, you are in full control of retention and deletion at all times:

- **Disconnect an Account:** Open **Settings → Accounts**, select the account, and click **Remove**. Woozy Mail immediately deletes its refresh token from your macOS Keychain, attempts to revoke the token with Google, and purges its cached messages from local `mail.db`.
- **Revoke Access at Google:** You can also revoke Woozy Mail's access anytime from your [Google Account Third-Party Access](https://myaccount.google.com/permissions) page.
- **Delete All Local Data:** Quit Woozy Mail and delete `~/.woozy-mail/` to remove all locally cached emails, calendar caches, logs, and settings.

## 5. Security

- All connections to Google, Microsoft, and IMAP/SMTP servers use **TLS 1.2 or newer** with strict macOS system certificate validation and same-origin redirect guards (so OAuth Bearer tokens can never leak on cross-origin redirects).
- OAuth sign-in uses **PKCE (`S256`)** and cryptographic `state` validation over an ephemeral localhost (`127.0.0.1`) callback.
- Downloaded email attachments are automatically stamped with macOS `com.apple.quarantine` so Gatekeeper inspects them before opening.
- See [SECURITY.md](SECURITY.md) for full technical security details.

## 6. Children's Privacy

Woozy Mail is not directed to children under 13 and does not knowingly collect personal information from children.

## 7. Changes to This Policy

If this policy is updated, the revised version and effective date will be published in this repository at `PRIVACY.md`.

## 8. Contact

Questions or privacy requests? Email **ethanwu08@icloud.com** or open an issue at `https://github.com/SikeGottem/woozy-mail`.
