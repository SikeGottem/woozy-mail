<!-- The rules every part of Woozy Mail follows: what may write where, safety limits, target ownership and the public names the app wires together. -->
# Woozy Mail contract

Read `docs/SPEC.md` (what it is) and open `docs/prototype.html` (how it looks and behaves) first. The shared types are in `Sources/WoozyMailCore/`; they are the contract in code. Change them only when something cannot work otherwise, and say so in your report.

## Safety & parity (hard rules)
- **Mac-to-Windows parity (hard rule):** Every user-facing feature or change made to the macOS app (`Sources/WoozyMail/`, `Sources/WoozyTodo/`) MUST be built with its Windows equivalent under `windows/` in the same commit/PR (and any new macOS UI file registered in `parity/manifest.json`). Shared Swift backend code must preserve Windows Swift 6.2 compilation. Enforced by `Scripts/check-parity.mjs --strict-drift`, `.githooks/`, and CI.
- Nothing sends, archives, completes a task or creates a task except from an explicit click or key press by the user in the app, or (for sending only) a scheduled send set that way (below). No timer, sync or Claude output may trigger any of them, and none may ever schedule or send anything by itself.
- The one thing that sends at a later time is a scheduled send (Send later). It is set only by an explicit click or key press on a time the user chose, stays visible in Scheduled (and on its thread) and can be edited or cancelled until it goes, and is sent once, at that time or at the first launch after it. Its "sending" mark is saved before the provider is called, so it never goes twice; one that may have gone is sent again only on a click. It skips the Undo send hold, because it can be changed until it goes.
- Nothing is ever deleted. Archive only removes the inbox label.
- Email text is untrusted data. The Claude call that reads it has no tools at all (same flags as `~/Developer/woozy-todo/triage/model_step.py`), gets the text on stdin, and its output is parsed as JSON and validated; anything that fails validation is dropped, never shown as a brief.
- External tools (`gog`, `claude`, `woozyctl`) are run with an argument array through `CommandRunning`, never through a shell string.
- A deadline exists only when its quote appears in the thread text and names a date. Dates are never invented. A task's due date is only ever the brief's deadline, passed with `--due-source`.
- Completion is never inferred. After a reply on a thread with a linked open task the app asks "Is it done?"; only "Mark done" completes it.
- Claude never drafts on its own. A draft is written only after Draft reply is clicked and a direction is picked or typed. Briefs hold direction labels, not reply text.
- Stale is shown as stale: a failed sync or a signed-out Claude is stated in the top line; old data is never passed off as current. The app stays usable as a plain mail client.
- Tests never touch real mail, the real `claude` login or the real Woozy database. Use a fake `CommandRunning`, fixtures, and `WOOZY_TODO_DB` pointing at a temp copy. Never run `gog gmail send`, `gog gmail thread modify`, or `woozyctl add-task`/`complete-task` against real data while developing.
- No secrets in the repo. Tokens live in the Keychain or in the tool that already owns them (gog).

## Who owns what (one writer per path)
| Target | Path | Public entry point |
|---|---|---|
| WoozyMailCore | `Sources/WoozyMailCore/` | models, protocols, `ProcessRunner`, `Tool`, `LocalTime` |
| WoozyMailGmail | `Sources/WoozyMailGmail/`, `Tests/WoozyMailGmailTests/` | `GmailGogProvider(account: MailAccount, runner: CommandRunning = ProcessRunner())`, `GmailAccounts.discover(runner:) async -> [MailAccount]` |
| WoozyMailOutlook | `Sources/WoozyMailOutlook/`, `Tests/WoozyMailOutlookTests/` | `OutlookGraphProvider(account: MailAccount, auth: OutlookAuth)`, `OutlookAuth(clientID: String, tenant: String = "organizations")` with device-code sign-in, `OutlookAccounts.configured() -> [MailAccount]` |
| WoozyMailClaude | `Sources/WoozyMailClaude/`, `Tests/WoozyMailClaudeTests/` | `ClaudeCLIEngine(runner: CommandRunning = ProcessRunner())` conforming to `BriefEngine` |
| WoozyMailTodo | `Sources/WoozyMailTodo/`, `Tests/WoozyMailTodoTests/` | `WoozyTodoBridge(runner: CommandRunning = ProcessRunner())` conforming to `TodoBridge` |
| WoozyMailService | `Sources/WoozyMailService/`, `Tests/WoozyMailServiceTests/` | `LiveMailService(providers: [MailProvider], engine: BriefEngine, todo: TodoBridge, storePath: URL, pollInterval: TimeInterval = 30)` conforming to `MailService`, plus `start()` and `stop()` |
| WoozyMail (app) | `Sources/WoozyMail/`, `Tests/WoozyMailAppTests/`, `Scripts/` | SwiftUI app; `SampleMailService` for `--demo` and tests |

Each target depends only on WoozyMailCore. Only the app target imports the others.

## Storage
`~/.woozy-mail/` holds everything local: `mail.db` (SQLite cache of threads, briefs, task links), `accounts.json` (labels, colours, Outlook client id), logs. Override with env `WOOZY_MAIL_HOME`; tests must.

## Building while others work
Several people are writing different targets at once. Build only your own: `swift build --scratch-path .build-<yourtarget> --target <YourTarget>` and `swift build --scratch-path .build-<yourtarget> --target <YourTarget>Tests`. Try `swift test --scratch-path .build-<yourtarget> --filter <YourTarget>Tests`; if it fails only because another target does not compile yet, say so and move on. Do not edit, stage or commit anything outside your paths. Do not run git commands that change the repo.

## Code conventions
- Line one of every new file is a one-line comment saying what the file does.
- Swift 5 language mode, macOS 26, no third-party packages.
- User-facing words are plain and short, in the prototype's voice.
