<!-- One-page spec for the user's personal Mac mail client (working title: Mail), agreed in the 2026-11-26 interview. -->
# Mail client spec (draft 1, 2026-11-26)

## What it is
A Mac desktop mail client for one person. One calm list, one email at a time, two buttons: **Make task** and **Draft reply**. Claude reads each email as it arrives and has a brief ready before it is opened.

## Decided in the interview
| Area | Decision |
|---|---|
| Platform | Mac desktop app |
| Accounts | Several accounts in one unified inbox, each row tagged by account |
| Layout | One list. Click a row and the email opens full width with the brief on top. No sidebar. |
| Claude's prep | Brief only: one-line summary, what they are asking, any deadline, 2-3 reply directions |
| Drafting | Never automatic. **Draft reply** opens a compose pane; Claude writes only then, from the brief and the direction picked |
| Sending | Only on the user's click. Nothing sends, archives or deletes by itself. Send later keeps an email to go at a time the user clicks; it waits in Scheduled, can be edited or cancelled until then, and goes once at that time (no Undo send hold) |
| Claude engine | Claude subscription on this Mac (the `claude` CLI, no API key) |
| To-do link | **Make task** writes straight into Woozy Todo |

## Screens
1. **Inbox**: sender, account tag, subject, Claude's one-line summary, time. Bulk mail folded into one "Everything else" row at the bottom.
2. **Email**: brief card, then **Make task** and **Draft reply**, then the message.
3. **Compose**: opens over the email. Pick one of the reply directions or type a line; Claude drafts in the user's voice ("Hi X," / "Cheers, Alex C"). Edit, then Send.
4. **Command bar (⌘K)**: search and every action.

## Make task (Woozy Todo)
Calls `woozyctl add-task` (the engine every Claude session already uses), so the panel shows it at once.
- Title: a clear action written by Claude ("Send Nadia the 4 December post drafts").
- Due date: only when the email states one. `--due-source` carries the quoted words; no date is ever invented (Woozy contract).
- Project and priority: guessed from sender and account, shown in a small confirm strip before saving, editable.
- Link: the Gmail thread URL goes in the task description; the mail app keeps a thread ↔ task table of its own.
- After replying on a linked thread: a one-click "Mark task done?" prompt. The Woozy contract says completion is never inferred, so it asks instead of completing silently.

## Claude engine
- A background helper polls Gmail for new mail (every 30 s, or as Settings' "Check for new mail every" says) and runs the tool-less `claude` CLI on each new message, the same pattern as `triage/model_step.py`.
- Email text is untrusted data. The call that reads it has no tools and can only return a brief in a fixed JSON shape.
- Briefs are cached locally, so opening an email is instant.
- Works only while the Mac is awake and `claude` is signed in. If the login lapses the app says so and still works as a plain mail client.

## Build
- Swift + SwiftUI, like Woozy Todo, so it can share the look and feel native.
- Gmail API with OAuth for read, send, archive and labels (the `gog` CLI that triage uses is read-only by design here).
- Local SQLite cache for mail, briefs and the thread ↔ task table.
- Its own new folder and repo; Woozy Todo's code is not changed.

## Open questions
1. Northfield mail is Outlook (Microsoft 365), not Gmail. Forward it into Gmail, add a Microsoft account later, or leave it out of v1?
2. Which Gmail accounts go in v1?
3. Stack: SwiftUI (recommended) or Tauri/web tech?
4. Name and where the project folder lives.

## Not in v1
iPhone app, auto-archiving, auto-follow-ups, calendar booking, shared inboxes.
