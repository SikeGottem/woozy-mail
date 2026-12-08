<!-- What Woozy Mail is, how to download and set it up, how to make it yours, where its data lives, how to build it, and what it does not do yet. -->
# Woozy Mail

A calm Mac mail app for one person. One list across your accounts, one email at a time. The model built into your Mac
reads each new email and has a short brief ready before you open it: who wants what, any deadline the email states,
and a reply written ahead for mail that needs an answer. A week calendar sits beside it.

Nothing is ever sent, archived or deleted except by your own click.

![An email open with its brief and a reply written ahead](docs/pictures/reply-waiting.png)

![Home: the day, who needs you, and what is next](docs/pictures/home-1180.png)

![The week calendar](docs/pictures/calendar-week.png)

## Home

Home is off to begin with, and the app opens on Mail. Switch on **Show the Home screen** in Settings and the app opens
on **Home** (Command-0, first in the rail down the left edge): one calm screen with the top things from mail,
the calendar and tasks. At the left the date, one sentence on the day ("3 people need you. 2 events left today.") and
the next event. In the middle the emails that need you, as cards: click one (or J, K and Return) to open it in Mail. At
the right the rest of today's events and each project's next step. It follows your mail, calendar and tasks as they
change. To lay it on a photo of your own, use **Home picture…** in Settings; the picture is copied into the app's folder
and the veil over it darkens as far as the words need to stay readable. **Remove picture** goes back to the theme's
colours. Opening with `--calendar`, `--tasks` or `--open-first` starts on that side instead.

## Download

1. Get `Woozy-Mail-<version>.dmg` from the [latest release](https://github.com/SikeGottem/woozy-mail/releases/latest).
2. Open it and drag **Woozy Mail** onto **Applications**.
3. Open Woozy Mail from Applications. macOS will refuse the first time, because the app is not signed with a paid Apple
   developer account. Open **System Settings > Privacy & Security**, scroll down to the line about Woozy Mail, and click
   **Open Anyway**. You only do this once.

You need a Mac with Apple silicon on **macOS 26**, with **Apple Intelligence turned on** (System Settings > Apple
Intelligence & Siri). That is the model that reads your mail, and it does so on your Mac: no email leaves it.

To see it before connecting anything, click **Look around with sample mail** on the first screen. That opens the app
on made-up mail. Quit and reopen it to come back.

## Updates

Woozy Mail checks for a new version each time it opens and every hour while it is open, and asks before installing it. To look straight away, use
**Woozy Mail > Check for updates…**. Updates are signed, and the app refuses one that is not signed with the key it
was built with.

Version 0.1.0 cannot update itself. If you have it, download the newest disk image by hand once, as above; from then
on updates come by themselves.

## First launch

The app asks **whose mail this is**: your name, how you sign off to people you know and to formal contacts, and a few
lines on how you write. Drafts are written to sound like that and signed that way. Change it any time from
**Woozy Mail > Settings…** (Command-comma), where the theme is picked too. It is kept in `~/.woozy-mail/profile.json`.

## Connect your Gmail

Woozy Mail reads and sends Gmail through [gog](https://github.com/openclaw/gogcli), a free command-line tool. This is
the one part that takes a few minutes, and it is done in Terminal.

1. Install [Homebrew](https://brew.sh) if you don't have it, then gog:

   ```sh
   brew install openclaw/tap/gogcli
   ```

2. gog signs in with a Google sign-in key of your own. In a
   [Google Cloud project](https://console.cloud.google.com/auth/clients), create an OAuth client of the type
   **Desktop app**, turn on the Gmail API and the Google Calendar API for the project, and download the client's JSON
   file. gog's own [README](https://github.com/openclaw/gogcli#readme) walks through this. Then hand the file to gog:

   ```sh
   gog auth credentials set ~/Downloads/client_secret_*.json
   ```

3. Sign in to your Gmail. A browser window opens for Google's own sign-in:

   ```sh
   gog auth add you@gmail.com --services gmail,calendar
   ```

4. Quit and reopen Woozy Mail. Your inbox appears, and your Google Calendar with it.

A second address is another `gog auth add`. Your Google password and tokens stay with gog and Google; Woozy Mail never
sees them.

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
for reading and SMTP for sending. Open **Woozy Mail > Mail Accounts…** (or **Add another mail account** on the card shown
when nothing is connected), type your address and an **app password**, and click **Add account**. For iCloud, Fastmail
and Yahoo the servers are filled in for you; for any other address they are guessed (`imap.` and `smtp.` in front of your
domain), so check them under **Advanced**. **Test** signs in to both servers and signs out without sending anything.
Reopen Woozy Mail to start reading the new account.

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
  text and nothing else: no tools, no files. If it fails, the on-device model writes the draft.
- **Outlook / Microsoft 365.** Needs a one-time app registration; see [docs/OUTLOOK-SETUP.md](docs/OUTLOOK-SETUP.md).
  It has not been tried against a real mailbox, and a work or university account may block it.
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
| `accounts.json` | Optional. Account labels and colours, the Outlook client id, and IMAP server settings (never a password). |
| `woozy-mail.log` | A log of things that failed. Addresses are taken out and no subject or body is ever written. |

Your projects and tasks themselves are not in this folder: they are in the to-do bar's database,
`~/.openclaw/workspace/woozy.db` (`WOOZY_TODO_DB` moves it), shared by the bar and Mail.

`profile.json` has two settings the card does not show, for anyone who wants to tune drafts by hand: `likeness` (a few
words after "sounds like", used by the small on-device model) and the full `style` text.

## Things to know

- **Times are shown in Sydney time.** The app was built in Sydney and the time zone is fixed for now. Outside it, the
  calendar and due dates will be off by your difference from Sydney.
- **The app is not signed by Apple**, which is why the first open needs the step above.
- **Only the newest 50 inbox threads** per account are fetched. Older ones are still in Gmail, and the footer says how many.
- **Reply drafts are a starting point.** The on-device model is small. Read a draft before you send it; the card says
  what it was written to say.
- **A send that ends unclear says so.** If Gmail gives no clear answer, the app says the email may have gone and asks you
  to check Sent before sending again.
- **Accounts are found once, at launch.** After adding one with gog or in Mail Accounts, reopen the app.
- **Claude's drafts, Outlook and IMAP have not been tried on real mail.** Everything else has only been used on one person's Gmail.

## Build it yourself

Needs macOS 26 and Swift 6.2 (Xcode 26 command-line tools). One package: [Sparkle](https://sparkle-project.org), for updates.

```sh
swift build
swift test
swift run WoozyMail --demo     # made-up mail, nothing connected
swift run WoozyMail            # the live app: your real accounts
Scripts/package-app.sh         # dist/Woozy Mail.app
Scripts/make-dmg.sh            # dist/Woozy-Mail-<version>.dmg
Scripts/release.sh 0.2.1 3     # a release's files; see RELEASING.md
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
