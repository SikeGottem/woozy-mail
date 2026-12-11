# Google OAuth Verification Checklist (for Public Launch > 100 Users)

While your Google Cloud OAuth Consent Screen is in **Testing** mode, up to **100 test users** (listed by email in Google Cloud Console) can click **Continue with Google** immediately with zero verification delay.

When you are ready to publish Woozy Mail to unlimited external users, use this checklist and copy-paste answers in **Google Cloud Console → APIs & Services → OAuth consent screen**.

---

## 1. App Information URLs

- **App Name:** `Woozy Mail`
- **User Support Email:** `ethanwu08@icloud.com`
- **Application Home Page:** `https://github.com/SikeGottem/woozy-mail` (or your custom domain once live)
- **Privacy Policy Link:** `https://github.com/SikeGottem/woozy-mail/blob/main/PRIVACY.md` *(Note: Google requires the Privacy Policy and Home Page to live on a verified domain you own — e.g. `woozymail.app` or a GitHub Pages site verified via Google Search Console)*
- **Developer Contact Email:** `ethanwu08@icloud.com`

---

## 2. Requested Scopes & Copy-Paste Justifications

### `https://www.googleapis.com/auth/gmail.modify` (Restricted Scope)
> Woozy Mail is a native macOS desktop email client. This scope is required to read and display the user's inbox threads and attachments locally, search their mailbox, archive/unarchive threads, star messages, mark threads read/unread, and send replies or new emails that the user explicitly composes and sends. All mail data stays locally on the user's Mac; Woozy Mail operates no backend server and never uses Gmail data to train AI/ML models.

### `https://www.googleapis.com/auth/calendar` (Sensitive Scope)
> Woozy Mail displays the user's Google Calendar alongside their inbox so they can check availability while replying to emails, respond to calendar invitations, and create, reschedule, or delete events directly from the app. Events are created only when explicitly confirmed by the user.

### `https://www.googleapis.com/auth/userinfo.email` (Non-sensitive Scope)
> Used once during OAuth sign-in to identify the connected Google account's email address so the user does not have to type it manually and so multiple accounts can be labelled and separated in the unified inbox.

---

## 3. 60-Second Unlisted YouTube Demo Video Script (Required by Google)

Record your screen in English showing:
1. Opening Woozy Mail → **Settings → Accounts → Gmail**.
2. Clicking **Continue with Google** — clearly show the browser address bar with the `client_id` parameter visible on `accounts.google.com`.
3. Signing into a test Gmail account and clicking **Allow** on the Google consent screen showing Gmail + Calendar permissions.
4. Returning to Woozy Mail as your inbox loads (`gmail.modify` read), archiving/starring a thread (`gmail.modify` write), and sending a test reply (`gmail.modify` send).
5. Switching to the **Calendar** view showing Google Calendar events loading and adding/deleting a test event (`calendar` scope).

---

## 4. CASA Tier 2 Assessment (Required for `gmail.modify`)

Because `gmail.modify` is a Google **Restricted Scope**, after Google approves your brand & scope video, Google will invite you to complete a **CASA Tier 2** security assessment with an authorized lab before lifting the 100-user cap. Woozy Mail already satisfies the core technical controls:
- TLS 1.2+ with same-origin redirect guards (`GoogleHTTP.swift`)
- PKCE (`S256`) + cryptographic `state` + ephemeral `127.0.0.1` loopback (`GoogleAuth.swift`, `GoogleLoopbackServer.swift`)
- Keychain-only token storage with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (`GoogleTokenStore.swift`)
- Token revocation on account removal (`GoogleAuth.signOut`)
- Attachment quarantine (`com.apple.quarantine`)
