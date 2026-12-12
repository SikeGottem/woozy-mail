<!-- What Woozy Mail is, how to download and set it up, how to make it yours, where its data lives, how to build it, and what it does not do yet. -->
# Woozy Mail

A calm mail, calendar, and tasks app for **macOS** and **Windows** — one list across your accounts, one email at a time. AI
reads each new email and has a short brief ready before you open it: who wants what, any deadline the email states,
and a reply written ahead for mail that needs an answer. A week calendar and floating to-do bar sit beside it.

Nothing is ever sent, archived or deleted except by your own click.

![An email open with its brief and a reply written ahead](docs/pictures/reply-waiting.png)

![Home: the day, who needs you, and what is next](docs/pictures/home-1180.png)

![The week calendar](docs/pictures/calendar-week.png)

## Home

Home is off to begin with, and the app opens on Mail. Switch on **Show the Home screen** in Settings (General) and the app opens
on **Home** (Command-0, first in the rail down the left edge): one calm screen with the top things from mail,
the calendar and tasks. At the left the date, one sentence on the day ("3 people need you. 2 events left today.") and
the next event. In the middle the emails that need you, as cards: click one (or J, K and Return) to open it in Mail. At
the right the rest of today's events and each project's next step. It follows your mail, calendar and tasks as they
change. To lay it on a photo of your own, use **Home picture…** in Settings (Appearance); the picture is copied into the app's folder
and the veil over it darkens as far as the words need to stay readable. **Remove picture** goes back to the theme's
colours. Settings' **Opens on** can start the app on Mail, Calendar, Tasks or where you left off instead; opening with
`--calendar`, `--tasks` or `--open-first` starts on that side whatever it says.

## Download

Every GitHub release ships **macOS** and **Windows** installers side by side on the [latest release page](https://github.com/SikeGottem/woozy-mail/releases/latest):

| Platform | Requirements | Asset on [Latest Release](https://github.com/SikeGottem/woozy-mail/releases/latest) |
|---|---|---|
| **macOS** | Apple silicon (`arm64`), macOS 26 (Tahoe) with Apple Intelligence enabled | `Woozy-Mail-<version>.dmg` |
| **Windows (Installer)** | Windows 10 / 11 (`x64`) *(recommended)* | `WoozyMail-Setup-<version>-x64.exe` |
| **Windows (Portable)** | Windows 10 / 11 (`x64`), no installation required | `WoozyMail-Portable-<version>-x64.zip` |

### Windows (10 / 11 x64)

1. Download **`WoozyMail-Setup-<version>-x64.exe`** (or **`WoozyMail-Portable-<version>-x64.zip`**) from the [latest release](https://github.com/SikeGottem/woozy-mail/releases/latest).
2. Run the installer (or extract the portable `.zip` and run `Woozy Mail.exe`).
   - Windows builds are currently unsigned, so Windows SmartScreen may show a warning on first run — click **More info → Run anyway**.
3. Launch with `--demo` (or click **Look around with sample mail** on first launch) to try the app with sample mail without connecting any accounts.

### macOS — Recommended (signed & notarized release)

**System requirements:** Apple silicon (`arm64`) Mac running **macOS 26 (Tahoe)** with **Apple Intelligence turned on** (**System Settings > Apple Intelligence & Siri**). That on-device model reads your mail locally — no email leaves your Mac.

1. Download `Woozy-Mail-<version>.dmg` from the [latest release](https://github.com/SikeGottem/woozy-mail/releases/latest).
2. Open the disk image and drag **Woozy Mail** into **Applications**.
   - **Do not double-click Woozy Mail directly inside the mounted DMG.** Launching from a read-only disk image triggers macOS App Translocation, which prevents ejecting the DMG and breaks automatic Sparkle updates.
3. Open **Woozy Mail** from **Applications** — Developer-ID-signed and Apple-notarized releases open cleanly with no Gatekeeper warning.
4. *(Once Developer-ID-signed releases are published to the Homebrew tap)* you can also install via Homebrew Cask (template in [`packaging/homebrew/woozy-mail.rb`](packaging/homebrew/woozy-mail.rb)):
   ```sh
   brew install --cask SikeGottem/tap/woozy-mail
   ```

### Installing an unsigned / ad-hoc build (macOS 15 Sequoia / macOS 26 Tahoe)

Earlier releases (`v0.14.3` and before) or local ad-hoc test builds are not signed with an Apple Developer ID certificate. After dragging **Woozy Mail** into **Applications**, macOS Gatekeeper may show one of two dialogs:

- **"Apple could not verify 'Woozy Mail' is free of malware…"**
  1. Click **Done** (never **Move to Bin**).
  2. Open **System Settings > Privacy & Security**, scroll down to the line about **Woozy Mail**, and click **Open Anyway**.
- **"Woozy Mail is damaged and can't be opened. You should move it to the Bin."** *(common on Apple silicon with ad-hoc-signed bundles; **Open Anyway** does not appear)*
  1. Click **Cancel** (never **Move to Bin**).
  2. Verify the DMG's SHA-256 checksum against the release page, make sure **Woozy Mail.app** is in `/Applications`, and either:
     - **Build locally from source (recommended, zero Gatekeeper prompts):**
       ```sh
       Scripts/install.sh --open
       ```
     - **Install the verified DMG with the helper script:**
       ```sh
       Scripts/install.sh --dmg ~/Downloads/Woozy-Mail-<version>.dmg --sha256 <sha256> --allow-adhoc --open
       ```
     - **Or clear quarantine strictly on that single app bundle** (this also clears the embedded `Contents/Helpers/Woozy Todo.app` helper):
       ```sh
       xattr -dr com.apple.quarantine "/Applications/Woozy Mail.app"
       ```

> **Security note:** Never disable Gatekeeper globally (`spctl --master-disable` is never needed and leaves your Mac unprotected).

To see the app before connecting anything, click **Look around with sample mail** on the first screen. That opens the app on made-up mail. Quit and reopen it to come back.

## Updates

Woozy Mail checks for a new version each time it opens and every hour while it is open, and asks before installing it. To look straight away, use
**Woozy Mail > Check for updates…**. Updates are signed with an EdDSA key, and the app refuses any update that is not signed with the key it
was built with.

- **Upgrading from an ad-hoc build (`v0.14.3` or earlier) to a Developer-ID-signed release:** Sparkle 2 enforces strict code-signing continuity, so moving from an ad-hoc build to the first Developer-ID-signed & notarized release requires a one-time manual DMG drag into **Applications**. From then on, automatic updates work normally.
- **Version 0.1.0** cannot update itself; download the newest disk image by hand once, as above.

## First launch

The app asks **whose mail this is**: your name, how you sign off to people you know and to formal contacts, and a few
lines on how you write. Drafts are written to sound like that and signed that way. Change it any time from
**Woozy Mail > Settings…** (Command-comma), on the **Writing** tab, with Save. It is kept in `~/.woozy-mail/profile.json`.

## Settings

**Woozy Mail > Settings…** (Command-comma, or the gear at the bottom of the rail) has a tab for each part: **General**
(where the app opens, Home, whether Calendar and Tasks are places at all and whether the rail lists projects, the Dock badge, the to-do bar, 12 or 24-hour times, the hourly update check), **Accounts**
(the accounts themselves, as in Mail Accounts, and which one new emails are sent from), **Mail** (how long Undo send and
Undo last, whom Reply goes to, whether opening an email marks it read, pictures from the web, designed emails as plain
text, what comes after archiving, how often new mail is checked, the list's opening filter and receipts fold, its second
line, the strip of today beside mail, and the snooze times), **Calendar** (the day a week starts on, what the calendar opens on, whether the week shows weekends, and how long, when and where a new
event starts), **Tasks** (what Tasks opens on, which way trees run, how the table is sorted), **Writing** (whose mail
this is, replies written ahead, and who writes them), **Appearance** (theme, accent colour, the Look: light or dark,
font, text size, corners and contrast, and Home's picture) and
**Shortcuts** (every key, read only). A choice is worn and kept the moment it is made; only your name and sign-offs
wait for **Save**. **Reset this tab** puts a tab's choices back as they came.

## Connect your Gmail

### Native one-click sign-in (recommended)

Woozy Mail signs in directly to Gmail and Google Calendar using native **OAuth 2.0 with PKCE**:

1. Open **Woozy Mail > Mail Accounts…** (or **Settings > Accounts**), pick **Gmail**, and click **Continue with Google**.
2. Sign in on Google's own page in your browser and allow Gmail and Calendar access.
3. Your inbox and Google Calendar appear immediately with no relaunch.

Your Google refresh token is stored only in your macOS login Keychain (`com.woozy.mail.google`); access tokens stay in memory only and never touch disk files or logs (see [SECURITY.md](SECURITY.md)). If you built the app yourself without an embedded Google Desktop OAuth client, the window lets you import a Google Cloud Desktop client JSON once (or place it at gitignored `Scripts/google-oauth.local.json` before packaging).

### Legacy / optional `gog` CLI fallback

If you already use [gog](https://github.com/openclaw/gogcli) on your Mac, existing `gog` sign-ins remain supported as a migration fallback:

1. Install [Homebrew](https://brew.sh) and `gog`:
   ```sh
   brew install openclaw/tap/gogcli
   ```
2. Create a Google Cloud Desktop OAuth client (with Gmail API and Google Calendar API enabled), register its JSON with `gog auth credentials set ~/Downloads/client_secret_*.json`, and run `gog auth add you@gmail.com --services gmail,calendar`.

## Connect more accounts

Every account feeds the one inbox. **Woozy Mail > Mail Accounts…** (or the **Accounts** tab of Settings, which shows the
same thing) is the place for them: each account with its
address, kind, name and dot colour, and whether its last fetch worked. **Rename** changes the name beside its dot, the eight
dots pick its colour, and **Remove** takes it out. Adding, renaming and removing reach the running app at once; there is no
need to reopen it.

- **Another Gmail:** pick **Gmail**, type the address, click **Add Gmail account**, and sign in to that Google account in
  the browser that opens (pick the right one if the browser is signed in to several). If no browser opens, the window
  offers Google's sign-in page that gog printed. **Cancel** (or closing the window) stops it; after five minutes it stops by itself. If gog isn't
  installed or has no Google sign-in key yet, the window shows steps 1 and 2 above instead.
- **Outlook / Microsoft 365** (a university or work account, or a personal Outlook.com one): see
  [Connect Outlook or Microsoft 365](#connect-outlook-or-microsoft-365) below.
- **iCloud, Fastmail, Yahoo or anything else with IMAP:** pick **Other (IMAP)**; see the IMAP section below.

**Removing** works differently for each kind, and the window says which:

- **Gmail** is only hidden from Woozy Mail. gog keeps its Google sign-in, because other tools on this Mac (and gog's own
  commands) may use it. **Show again** brings it back without signing in. To sign it out of gog as well, run
  `gog auth remove you@gmail.com` in Terminal.
- **Outlook** forgets its sign-in on this Mac (the Keychain item goes). It is not revoked at Microsoft: the account's
  "apps" page there still lists Woozy Mail until you remove it.
- **IMAP** takes out its settings and its app password.

In every case the account's mail leaves the inbox at once and its copy in `mail.db` on this Mac (the cached mail, its
summaries and snoozes) is deleted. Nothing changes in the mailbox itself. Removing is refused while an email from that
account is still waiting out its Undo time.

With two or more accounts, each row in the list has its account's dot beside the time, and the end of the filter line has a
menu, **All accounts**, that narrows the list to one account (remembered between launches). The headline and the Dock badge
still count every account. A reply always goes from the account the email came to; a new email starts from the account you
last sent from, with a **From** menu to change it. The calendar column shows the calendars of every Gmail account shown.

## Connect Outlook or Microsoft 365

> **Not tried against a real Microsoft account yet.** A university's IT can block it; if they do, forwarding that mail to
> one of your Gmail accounts works instead.

Microsoft asks every app that reads mail to be registered, and Woozy Mail has no registration built in (an open-source app
can't keep one safely). So you make a free one of your own, once, in about ten minutes:

1. Open <https://entra.microsoft.com> and sign in with a **personal** Microsoft account (Outlook.com, Hotmail, Live) or any
   account that may register apps. A university account usually can't. If it asks you to create a tenant or directory
   first, do that; it is free.
2. **App registrations > New registration.** Name it `Woozy Mail`. Under **Supported account types** pick
   **Accounts in any organizational directory and personal Microsoft accounts** (multitenant and personal). Your university
   is a different directory from yours, so a single-directory registration can't sign in there. Leave **Redirect URI**
   empty.
3. **Authentication > Advanced settings > Allow public client flows: Yes**, then **Save**. Woozy Mail is a public client:
   it has no secret, so none is made and none is needed.
4. **API permissions > Add a permission > Microsoft Graph > Delegated permissions**, and add exactly these:
   - `Mail.ReadWrite`: read your mail, and archive, star and mark read when you click those.
   - `Mail.Send`: send the replies and emails you click Send on.
   - `User.Read`: learn the signed-in address, so the right mailbox is listed.
   - `offline_access`: stay signed in between launches instead of asking every hour.

   No application permissions, no admin-only permissions.
5. On the registration's **Overview**, copy the **Application (client) ID**.
6. In Woozy Mail, **Mail Accounts… > Outlook**: paste the ID, pick who signs in (**Work or school** for a university
   account, **Work, school or personal** if you also want an Outlook.com address, or **One organisation** with your
   university's domain), give the account a name such as `Uni`, and click **Sign in to Outlook**.
7. The window shows a short code. Click **Open microsoft.com/devicelogin**, type the code there, and sign in to the
   account you want. Woozy Mail waits (keep the window open; closing it stops the sign-in), then adds the account and starts reading it.

The client ID and the choice of who signs in are one setting for every Outlook account; **Change** edits them. If your
university hasn't allowed outside mail apps, the window says so in plain words ("Your university's or organisation's IT
has blocked outside mail apps for this account"); only their IT can change that. More on what a university may block, and
the error codes behind it: [docs/OUTLOOK-SETUP.md](docs/OUTLOOK-SETUP.md).

## The to-do bar

Woozy Mail comes with a to-do bar: a small pill at the top of the screen that opens into your task list, from any app.
It is Woozy Todo's floating panel, and it is inside the app you downloaded, so there is nothing else to install.

- **Option-Space** shows or hides the list. If another app already uses that shortcut, click the checklist icon in the
  menu bar and choose Show.
- Type a task and press Return. Dates and repeats are read from what you type ("essay fri 5pm", "gym every mon"), and the
  field shows what it understood before you save.
- Tick a task to finish it; Undo is offered straight after. Drag one task onto another to make it a subtask.
- The sticky note keeps a short note for each day.

It starts when Woozy Mail opens and stays up when Mail quits. It comes back the next time you open Mail, not on its own
at login. To turn it off, untick **View > Show the To-Do Bar**; tick it again to bring it back. If the separate Woozy Todo
app is installed, that one keeps the pill and the copy inside Woozy Mail stays out of its way.

Its list is kept in `~/.openclaw/workspace/woozy.db` (the folder name is historic), which it (or Mail) makes the first
time it runs, and it opens on a short tutorial. It is the same list as Mail's Tasks screen and Today list: a task added
or ticked in one shows in the other within a few seconds. Some extras (suggestions from chats and mail, calendar blocks, Start in Claude)
need the separate Woozy Todo engine and are simply not shown without it. Details: [docs/TODO-PANEL.md](docs/TODO-PANEL.md).

## Connect another mail account (IMAP)

iCloud Mail, Fastmail, Yahoo and most other mail services (a company or school server, a custom domain) work over IMAP
for reading and SMTP for sending. Open **Woozy Mail > Mail Accounts…** (or **Add a mail account** on the card shown
when nothing is connected, which opens Settings on Accounts), type your address and an **app password**, and click **Add account**. For iCloud, Fastmail
and Yahoo the servers are filled in for you; for any other address they are guessed (`imap.` and `smtp.` in front of your
domain), so check them under **Advanced**. **Test** signs in to both servers and signs out without sending anything.
The new account is read at once, without reopening Woozy Mail.

An **app password** is a separate password your mail service makes for one app, so your real password is never typed into
it, and you can take it back on its own. Most services with two-factor sign-in require one for IMAP:

- **iCloud:** sign in at [account.apple.com](https://account.apple.com), then **Sign-In and Security > App-Specific
  Passwords**. iCloud's IMAP username is the part of your address before the @; Woozy Mail fills that in.
- **Fastmail:** in **Settings**, under **Privacy & Security**, make a new app password that can use IMAP and SMTP.
- **Yahoo:** in your Yahoo account's **Account Security** page, **Generate app password**.

Every connection uses TLS (SSL/TLS on 993 and 465, or STARTTLS on 143 and 587 with the upgrade required). A server that
won't do TLS, or whose certificate macOS doesn't trust, is refused; there is no "connect anyway". Archive moves mail to
the account's Archive mailbox (made if there is none), star sets the IMAP flag, and no mail is deleted (on a server without MOVE, archiving removes only the originals it has just copied). Sent mail
goes through SMTP with a copy saved in Sent. Gmail and Outlook are not added here: they sign in their own way (above and
[docs/OUTLOOK-SETUP.md](docs/OUTLOOK-SETUP.md)). Where the password is kept: [SECURITY.md](SECURITY.md). Why there is
no POP and no import from Apple Mail: [docs/IMAP.md](docs/IMAP.md).

**IMAP has only been tried against a test server made for the tests, never a real mailbox.**

## Optional extras

- **Better-written drafts with Claude.** If the `claude` command-line tool is installed and signed in
  (`claude auth login`), reply drafts are written by Claude instead of the on-device model. Claude is given the email
  text and nothing else: no tools, no files. If it fails, the on-device model writes the draft. To keep drafts on this
  Mac, set **Written by** to **Only the model on this Mac** in Settings (Writing); emails are still read the same way.
- **Outlook / Microsoft 365.** Needs a one-time app registration; see
  [Connect Outlook or Microsoft 365](#connect-outlook-or-microsoft-365). It has not been tried against a real mailbox,
  and a work or university account may block it.
- **Tasks.** The Tasks screen (projects, their steps and what each waits on), the small Today list and Make task on an
  email work out of the box, on the same list as the to-do bar (see [docs/TASKS-FILE.md](docs/TASKS-FILE.md)). A step
  that waits on another stays off the bar until that one is done. If the separate Woozy Todo engine is installed they use
  it instead. An old `tasks.json` from an earlier version is moved in once and kept, renamed.

## Where your data lives

Everything is in `~/.woozy-mail/` on your Mac (set `WOOZY_MAIL_HOME` to use another folder):

| File | What it is |
|---|---|
| `profile.json` | Your name, sign-offs and writing style. |
| `mail.db` | A cache of your inbox and the briefs. Safe to delete; mail is fetched again. |
| `drafts.json` | Replies and emails you have typed and not sent. |
| `calendar.json` | The last calendar seen, so it opens at once. |
| `tasks-export.json` | A read-only copy of your projects and tasks as JSON, for you or a coding agent to read. Edits to it are not read back. |
| `tasks.imported-<date>.json` | Your old `tasks.json`, kept after it was moved into the shared task list. |
| `home-picture.*` | Optional. Your Home picture, a copy of the file you picked. |
| `accounts.json` | Optional. Account labels and colours, hidden Gmail accounts, the Outlook client id and tenant, and IMAP server settings (never a password or token). |
| `woozy-mail.log` | A log of things that failed. Addresses are taken out and no subject or body is ever written. |

Your projects and tasks themselves are not in this folder: they are in the to-do bar's database,
`~/.openclaw/workspace/woozy.db` (`WOOZY_TODO_DB` moves it), shared by the bar and Mail.

`profile.json` has two settings the card does not show, for anyone who wants to tune drafts by hand: `likeness` (a few
words after "sounds like", used by the small on-device model) and the full `style` text.

## Things to know

- **Times follow your Mac's time zone**, and move with it when you travel. The to-do bar's own task list still works in
  Sydney time, as its task engine does.
- **Code signing & Gatekeeper:** Releases signed with a Developer ID Application certificate and notarized by Apple open cleanly out of the box. Earlier ad-hoc releases (`v0.14.3` and before) or local dev builds need the ad-hoc steps in [Download](#download) above (or a local build via `Scripts/install.sh`).
- **Only the newest 50 inbox threads** per account are fetched. Older ones are still in Gmail, and the footer says how many.
- **Reply drafts are a starting point.** The on-device model is small. Read a draft before you send it; the card says
  what it was written to say.
- **A send that ends unclear says so.** If Gmail gives no clear answer, the app says the email may have gone and asks you
  to check Sent before sending again.
- **Accounts added in Terminal** (`gog auth add`, `--outlook-signin`) show up at the next launch, or after the next change
  made in Mail Accounts. Accounts added in Mail Accounts show at once.
- **Claude's drafts, Outlook and IMAP have not been tried on real mail.** Everything else has only been used on one person's Gmail.

## Build it yourself

Needs macOS 26 and Swift 6.2 (Xcode 26 command-line tools). One package: [Sparkle](https://sparkle-project.org), for updates.

```sh
swift build
swift test
swift run WoozyMail --demo     # made-up mail, nothing connected
swift run WoozyMail            # the live app: your real accounts
Scripts/install.sh --open      # build from source & install cleanly to /Applications (zero Gatekeeper prompts)
Scripts/package-app.sh         # dist/Woozy Mail.app
Scripts/make-dmg.sh            # dist/Woozy-Mail-<version>.dmg
Scripts/doctor-release.sh      # preflight check for Developer ID cert, notarytool, Sparkle key & parity
Scripts/test-mac-packaging.sh  # hermetic packaging & security-invariant self-tests
Scripts/release.sh 0.14.4 31   # signed, notarized & verified release files; see RELEASING.md
```

The version is set in `Scripts/version.sh`.

Tests never touch real mail, a real `claude` login or a real task list. The people and companies in the sample mail
and the tests are made up.

| Mode | What it does |
|---|---|
| `--demo` | Opens the window with sample mail. Nothing is connected. |
| `--smoke` | Read-only check, then exits: how many inbox threads each account returned, and whether Claude and Woozy Todo answer. |
| `--snapshot <dir>` | Renders pictures of the key screens from sample mail at a fixed time, then exits. |
| `--outlook-signin [email]` | Microsoft device-code sign-in for an Outlook mailbox. |

The design system is in [docs/DESIGN.md](docs/DESIGN.md), and the rules the app keeps (nothing sent without a click,
email text treated as untrusted) in [CONTRACT.md](CONTRACT.md).
