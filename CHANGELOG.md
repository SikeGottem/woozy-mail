<!-- What changed in each published version of Woozy Mail, newest first. The same words go in the GitHub release. -->
# Changelog

## 0.14.3

Fixes **"Continue with Google"** failing with `Network.NWError error 22 - Invalid argument` on macOS.

- **Rock-solid local OAuth loopback listener:** Replaced `NWListener` (which rejects `requiredLocalEndpoint` with `port: .any` on macOS with `EINVAL`) with a direct POSIX `127.0.0.1:0` loopback socket + `DispatchSource` in `GoogleLoopbackServer.swift`, verified with a live end-to-end HTTP callback test.

## 0.14.2

- **Deterministic promo auto-fold guardrail:** Any email classified as `promo` + `low` importance is now clamped to `fyi` (no reply suggestions) and automatically folded into *Everything else* (unless starred), even when a small local scanner mistakenly tags `kind: needsYou`.

## 0.14.1

One-click **Continue with Google** sign-in for Google Gemini AI — no API key pasting or CLI/Terminal setup needed.

- **Seamless Google Gemini login in Settings → Writing:** Replaced the upfront "Paste API key" prompt on the **Google Gemini** card with a 1-click **Continue with Google** browser OAuth button (PKCE + Keychain token storage + automatic 401 refresh). An optional collapsed disclosure still lets power users paste a Google AI Studio API key if preferred.
- **Unified Gemini subscription & writer picker:** Clicking **Continue with Google** on the Gemini row in **Settings → Writing** or First-Time Setup now signs in directly via browser OAuth with zero Terminal popups or CLI install required, and powers both scanning and reply drafting via direct HTTPS.

## 0.14.0

Rock-solid AI connection visibility (zero silent fallbacks), native Jev System 1 auto-sorting + free user-reliant alternatives (Groq Free, Gemini Free, Ollama Local), real sent-mail voice matching for smarter replies, and native Google OAuth + Gmail/Calendar REST API support.

### AI Connection Stability & Clear Broken-Provider Alerts
- **No more silent broken fallbacks:** Added live `AIConnectionHealth` tracking across all direct APIs and subscription CLIs. Whenever a chosen AI provider fails (or falls back to the smaller on-device model), an inline alert banner appears right in the Draft pane and Settings › Writing naming the exact provider and fix, with a 1-click **Fix AI** button.
- **Fixed Gemini CLI Workspace auth:** Forwarded `GOOGLE_CLOUD_PROJECT` / `GOOGLE_CLOUD_PROJECT_ID` to Gemini CLI and surfaced a clear actionable message when Google Workspace requires a project ID instead of silently dropping replies to the tiny on-device model.

### Jev System 1 Auto-Sorting & Free / User-Reliant Alternatives
- **Native Jev (`TypeSafe AI`) System 1 triage:** Added native support for `POST https://api.typesafe.ai/v1/systemone` (`$0.042/1M` input tokens, `$0` output) with calibrated `needs_reply` and `is_noise` probabilities. Confident noise (`>= 85%`) auto-folds in ~150ms with zero generative LLM tokens spent, while uncertain mail (`< 80%`) is never buried.
- **Free & user-reliant Jev-speed alternatives:** Added **Groq (Fast Free · ~150ms)** (`llama-3.1-8b-instant` / `llama-3.3-70b-versatile`) alongside **Google Gemini (Free tier)** and **Ollama ($0 Local)** with clear cost badges in Settings › Writing, plus a one-click **Re-sort inbox now** button to immediately re-scan and label existing inbox threads.

### Smarter Replies That Sound Like You
- **Real sent-mail voice examples:** Reply drafting now pulls up to 3 short, clean recent replies you actually sent from local `mail.db` (`<voice_examples>`) alongside up to 4 prior threads with the sender (`<related_history>`) so replies mirror your natural brevity and tone instead of sounding like generic templates.

### Native Google Sign-In & APIs
- Added built-in Google OAuth PKCE + native Gmail and Google Calendar REST API support alongside existing accounts and notarization scripts.

## 0.13.0

Multi-provider AI Connections (direct APIs, local Ollama/proxies, and subscription CLIs), Smart Auto-Sort & intelligent labels, and local Cross-Thread Context.

### Multi-Provider AI Connections & Two-Role Routing (Mac + Windows Ready)
- **Connect any cheap/fast scanner & smart writer:** Added native, zero-dependency HTTP AI support for **Google Gemini** (`gemini-2.5-flash-lite` / `gemini-2.5-flash`), **OpenAI** (`gpt-4.1-nano` / `gpt-4.1-mini`), **Anthropic API** (`claude-haiku-4-5` / `claude-sonnet-4-6`), **OpenRouter**, **Ollama (Local)** (`127.0.0.1:11434`), and **Custom / Antigravity Proxy** (any OpenAI-compatible endpoint) alongside Apple Intelligence and subscription CLIs (**Claude**, **ChatGPT/Codex**, **Gemini CLI**).
- **Two-role split:** Independently pick a cheap, ultra-fast model for **Inbox scanning & auto-sorting** and a stronger model for **Reply & compose writing** in **Settings › Writing**, complete with live **Save & Test** latency verification and automatic fallback on non-Apple-Intelligence platforms (Windows / Intel Macs).
- **Private credential hygiene:** API keys are stored strictly in the macOS Keychain (`Woozy Mail AI`), never written to JSON or URL query strings (`x-goog-api-key` header for Gemini), and non-loopback endpoints require HTTPS over TLS 1.2+ with same-origin redirect guards.

### Cheapest, Smartest Auto-Sorting & Intelligent Labels
- **Zero extra API calls:** Semantic labeling (`Action`, `Finance`, `Meeting`, `Travel`, `Delivery`, `Update`, `Personal`, `Promo`) and importance scoring (`high`, `normal`, `low`) are returned inside the exact same single brief scan pass, with bulk-mail skipping and local `mail.db` caching so no email is scanned twice.
- **Smarter inbox focus:** High-importance requests automatically float to the top of *Needs you* with an importance marker, crisp semantic label pills appear on inbox rows, and low-importance promo/cold-outreach FYI mail automatically folds into *Everything else* (unless starred).

### Greater Cross-Thread Context Understanding
- **Local relationship memory:** When drafting a reply, Woozy Mail now pulls up to 4 compact, dated summaries of recent prior threads with the same person from your local `mail.db` (zero extra network calls) and passes them safely inside `<related_history>` so replies reflect past decisions and commitments.

### Refined Settings, First-Time Setup & Inline Subscription Login
- **Connect any AI subscription inline:** Added one-click subscription sign-in and zero-token status checks for **Claude** (Sonnet / Haiku), **ChatGPT** (`codex` CLI pinned to GPT mini with low reasoning), **Gemini** (`gemini` CLI pinned to 2.5 Flash), and **On-device Mac** in both First-Time Setup (Step 3) and **Settings › Writing**.
- **Cleaner macOS typography & geometry:** Removed redundant header icon squares, eyebrows, replay pills, and filler cards across FTUE and Settings, unified zero-radius corners for square themes like Swiss, and fixed white-on-red accent contrast across buttons and toggles.
- **Compact Accounts layout:** Removed duplicate account cards on FTUE Step 2, collapsed per-account signatures behind an inline toggle so the Add Account form stays visible above the fold, and toned down Rename beside destructive Remove.

## 0.12.1

Visual polish for Writing settings and the 7-step First-Time Setup tour.

- **Writing settings tone starter chips:** Tightened chip spacing and icon sizing so all four tone starter chips fit cleanly on a single line without wrapping.
- **FTUE Voice step layout:** Prevented multi-line writing style text from clipping in the Voice step's style box.

## 0.12.0

Pass 2 platform performance, AI task cancellation, Outlook/IMAP sync parity, Woozy Todo reliability, and link/timezone hardening.

### Performance & AI Stability
- **Smoother calendar scrolling & faster project lists:** Added a coarse `isHorizontallyScrolling` state on `CalendarModel` so 60–120 Hz trackpad swipes no longer rebuild `WeekSheet` and its toolbar on every frame; cached `ProjectsModel.taskIndex()` per snapshot mutation to eliminate O(N²) rebuilds across task standings and Home projects.
- **Instant AI cancellation & circuit-breaker isolation:** Cancelled in-flight reply draft, adjust, compose, and overlapping predraft tasks immediately on Stop, email switch, or close so abandoned jobs no longer block the concurrency-1 on-device model gate; prevented a tripped local circuit breaker from cascading subsequent inbox threads onto Claude CLI.

### Outlook, IMAP & Send-Safety Parity
- **Outlook stars & Sent/Archived/Starred views:** Selected and fingerprinted Microsoft Graph `flag` status so Outlook stars persist across syncs, enabled Graph folder/flag listing so Sent, Archived, and Starred views populate cleanly, validated search pagination `nextLink` URLs, and prevented active 429 cooldowns from being cleared early.
- **IMAP sequence accuracy:** Applied untagged `EXISTS` and `EXPUNGE` updates to `selected.info.exists` on every command and cleared `selected` on `BYE`/disconnect.
- **Quit & account-removal send guards:** Included in-flight replies, composing sends, and active scheduled sends in `hasPending` and `isWaitingToSend(from:)` so quitting or removing an account mid-delivery never strands mail.

### Security, Timezones & Woozy Todo Reliability
- **Link & HTML hardening:** Hardened `LinkSafety` against zero-width/format characters, shorthand/octal IPv4 addresses (`127.1`, `0177.0.0.1`), and non-ASCII/percent-encoded IDN hosts; ran `BodyHTML.stripPatterns` to a bounded fixed point so nested obfuscated tags cannot survive.
- **DST & cross-day timezone accuracy:** Computed second-timezone gutter labels from wall-clock hours so DST transitions never shift hours by ±1h, and included the second timezone's weekday/date in Share Free Times whenever a slot crosses midnight.
- **Woozy Todo undo-race, teardown & Projects fixes:** Fixed the in-flight completion Undo race so cancelling while SQLite is still writing still restores all completed subtasks; added clean observer/hotkey teardown on `FullscreenWatcher`, `PanelController`, and `HotKey`; guarded `ProjectsModel.reopen` against partial failures and added dirty tracking to `ProjectStepCard`; and replaced deprecated non-throwing `FileHandle` writes with safe throwing calls.

## 0.11.0

Platform-wide security, durability, theme contrast, accessibility, and Visual Settings & onboarding upgrade.

### Security & Attachment Hardening
- **Attachment filename & quarantine safety:** Hardened `AttachmentNames.safe` against bidirectional Unicode (RLO) spoofing and multi-dot traversal (`". .."`), verified folder containment across Scheduled Sends, Gmail, and IMAP downloads, and applied `com.apple.quarantine` on `0600` temp files *before* linking IMAP attachments into place.
- **Print/PDF CSP & process teardown:** Stopped Print / Save as PDF from scanning untrusted email bodies for `"img-src https: data:"` (passing explicit remote-image permission instead), and added timeout, provisional failure, and WebContent termination cleanup so `EmailPrinter` never leaks windows or processes.
- **Provider & credential hardening:** Enforced TLS 1.2+, same-origin redirect guards, and `https://graph.microsoft.com` validation on Outlook `@odata.nextLink` pagination; hardened Outlook `accounts.json` writes to atomic `0600` in a `0700` directory; validated Gmail `gog` thread/attachment IDs against flag injection; and classified mid-flight Gmail timeouts/resets/5xx as ambiguous (`noAnswer`) to prevent duplicate sends.

### Database & Draft Durability
- **SQLite rollback & Todo locking:** Invalidated `MailStore` in-memory caches on transaction rollback so rolled-back rows are never skipped on future syncs; wrapped Woozy Todo snapshot/today reads in `BEGIN DEFERRED` with busy-timeout retries; upgraded WAL fingerprinting to nanosecond `stat()` timestamps + inodes; and scoped recurring task rollover deduplication per project while preserving `sort_order`.
- **Draft preservation:** Backed up unreadable `drafts.json` files instead of deleting them and only marked drafts clean after disk writes succeed.

### Contrast, UX, Calendar, Accessibility & Visual Settings
- **Theme contrast & accessibility:** Fixed custom panel colours on all 8 frosted-glass themes so text always stays ≥ 4.5:1 readable, fixed invisible buttons on open `Inverted` rows, fixed ruled-to-filled card overrides, added keyboard focus rings and proper `.disabled` states across the Appearance studio, and exposed full conditional VoiceOver actions (`Wake now`, `Nudge`, `Done waiting`, `Mark as handled`, `Move to inbox`, `Archive`, `Star`) on inbox rows.
- **Compose, Shortcuts & Navigation:** Prevented Command Bar (`⌘K`) from leaking shortcuts to underlying panes or closing Compose, preserved forwarded blocks during AI `write()`, showed explicit recipients on one-click `WaitingReplyCard`, made pinned `NavRail` projects scrollable so Search & Settings never clip, serialized To-Do Bar helper toggles, and deferred Sparkle updater start until after reading update preferences.
- **Calendar accuracy:** Fixed Share Free Times dropping Friday on Sunday/Saturday week starts, excluded declined meetings from availability/today clashes, kept overnight events in Today, matched `accountEmail` when adopting links, and disabled Save/Add while an event time is unreadable.
- **Visual Settings & 7-Step Onboarding:** Redesigned Settings tabs with visual cards and launched the guided 7-step FTUE onboarding flow.

## 0.10.0

100% visual Appearance customization and five new architectural signature themes (20 total).

### 100% Visual Look & Craft Controls
- **No more text dropdowns in Appearance.** Every Look & Craft control — **Appearance** (*Match Mac / Light / Dark* mini windows), **Surface** (*Solid / Frosted glass / Crisp ruled* mini panes), **Selection** (*Soft fill / Accent bar / Inverted* row previews), **Depth** (*Flat / Soft / Deep* shadow cards), **Corners** (*Square / Soft / Round* corner shapes), **Font** (*Aa* rendered in each actual typeface), **Text size** (*Aa* at each actual scale), **List dividers** (*Hairlines / None* mini lists), and **Increase contrast** — is now an interactive visual card picker so you see every option before clicking it.
- **Cleaner Appearance tab layout.** Grouped Studio preview and quick moods at the top, balanced the 4-column theme grid with a new *Retro & Bold* category, framed the accent swatch palette cleanly, and turned per-theme custom colours (*Background*, *Panels*, *Text*, *Accent*) into a compact 2×2 visual colour-card grid.

### Five Distinctive New Signature Themes (20 Total)
- **Blueprint:** Architectural drafting sheet with Prussian cobalt paper, luminous cyan drafting hairlines, monospaced technical type, lined controls, and crisp square geometry (plus crisp engineering vellum in light mode).
- **Atelier:** Luxury gallery stationery with warm ivory alabaster (or obsidian velvet in dark), Baskerville serif display titles, small-caps labels, burnished antique gold accents, lined controls, and a primary accent dot button.
- **Synthwave:** Retro-futurist ultraviolet midnight with a neon magenta and electric-cyan horizon wash, smoked violet glass sheets, glowing rims, and bold geometric typography (always dark).
- **Swiss:** International Typographic Style modernism with Helvetica Neue display type, signal vermilion accents, crisp structural outlines, tight hard offset shadows, hairline row rules, and sharp corners.
- **Amber CRT:** Vintage 1980s warm-amber phosphor monitor with Menlo monospaced type, glowing amber ink on deep charcoal, ruled cards, square pixels, and subtle CRT grain (always dark).

## 0.9.0

A major visuals and customization overhaul across Settings › Appearance and the entire app.

### Six New Handcrafted Themes (15 Total)
- **Matcha:** Frosted rice-paper glass over a soft sage wash with forest green ink (and deep cypress glass in dark mode).
- **Nordic:** Crisp Scandinavian frost glass over glacial mist with steel-blue accents (and quiet fjord twilight in dark mode).
- **Sakura:** Frosted blossom glass over rose-quartz petals with deep plum ink and berry-rose accents.
- **Dusk:** Luminous twilight glass over coral and lavender with sunset-coral accents (and midnight violet in dark mode).
- **Parchment:** Eye-strain-free warm book-cream paper and deep teal accents in light mode, paired with a solarized ocean-teal inkwell in dark mode.
- **Midnight:** Pitch-deep OLED obsidian surfaces with a subtle cobalt aurora glow and crisp smoked-silver glass sheets (always dark).

### Redesigned Appearance Settings & Craft Controls
- **Live Interactive Preview:** A real-time mini workspace at the top of Settings › Appearance that immediately reflects your active theme, accent, custom colours, surface, selection style, shadows, dividers, font, text size, and corners, alongside a live 8-dot palette ribbon.
- **One-Click Aesthetic Moods:** Five curated starting presets (*Clean Studio*, *Botanical Glass*, *Arctic Frost*, *Warm Reading*, *Midnight OLED*) that pair a theme with matching surface, selection, shadow depth, corner, and typography choices.
- **Theme Category Filters & Richer Tiles:** Browse all 15 themes by *All*, *Glass & Glow*, *Editorial & Print*, and *Clean & Dark* with active checkmark badges, dark-only moon badges, dot accents, and hover lift.
- **Curated Accent Swatch Palette & Hex Tags:** Pick from 10 tactile accent swatches alongside the macOS colour wheel with live hex readouts across both global accent and per-theme custom colour pickers.
- **Four New Look & Craft Controls:** Fine-tune **Surface** (*Solid paper*, *Frosted glass*, *Crisp ruled*), **Selection** (*Soft fill*, *Accent bar*, *Inverted block*), **Depth** (*Flat*, *Soft shadows*, *Deep shadows*), and **List dividers** (*Hairlines between rows*, *No dividers*) on top of any theme — all mathematically verified to hold WCAG 4.5:1 text contrast.

## 0.8.6

- **Tighter Project sheets & smoother Compose/Reading motion.** Fixed the New/Edit Project sheet so it hugs its real height instead of stretching into blank whitespace; added smooth hover highlights and spring choreography to Compose recipient suggestions, Cc/Bcc rows, attachments, and folded email thread expansion; and updated email switching to respect Reduce Motion.
- **Cleaner macOS 26 & Swift 6 builds.** Cleared deprecated `Text` concatenation and concurrency capture warnings across Inbox, Calendar, Controls, and Accounts, and stabilized refresh timeout test timing under parallel load.

## 0.8.5

- **App-wide Swift 6.3 release-build hardening.** Replaced all remaining `withTaskGroup` tuple returns across Gmail, Outlook, Projects, and Mail sync with concrete `Sendable` structs so every concurrent fetch is immune to the Swift 6.3 `-O` optimizer bug.
- **Tighter Tasks popover & Today strip layout.** Fixed the narrow-window Tasks popover and the Today strip's pinned task box so short or empty task lists hug their real height instead of stretching into blank white space, and added smooth spring animations when ticking or adding tasks.
- **Cohesive Calendar motion & Reduce Motion.** Upgraded week/day/month calendar transitions to spring physics that respect macOS Reduce Motion, and fixed a `@MainActor` isolation warning in email printing.

## 0.8.4

- **Fixed missing calendar events in release builds.** Worked around a Swift 6.3 release-optimizer (`-O`) miscompilation in `withTaskGroup` over `(Int, Result<…>)` tuples that caused concurrent calendar fetches per account to overwrite slot 0 and drop the other calendars. All calendars and accounts now merge reliably in both debug and release builds.

## 0.8.3

- **Never blank out calendars on partial sync hiccups.** When a calendar or account hits a transient error during refresh, Woozy Mail now retries failed calendars once automatically, preserves previously loaded/cached events for any calendar that still couldn't be read (instead of wiping them out or overwriting `calendar.json`), logs account-level calendar failures, rejects malformed replies instead of treating them as zero events, and cancels superseded `gog` fetches cleanly when a new refresh starts.

## 0.8.2

- **Tighter calendar event cards & forms.** Fixed an issue where event popovers stretched vertically to fill the window height instead of hugging their content; scrolling now only activates when a form actually exceeds the window height.
- **Quieter time picker button.** The quick time menu icon beside event end times now uses neutral secondary ink with proper hover feedback instead of accent tinting.

## 0.8.1

A motion design, menu, and layout polish release across the whole app.

### Motion & Menus Everywhere
- **Smart auto-flipping menus.** Snooze, Send later, and Remind me if no reply menus now measure their real height, flip cleanly above the button when near the bottom of the window, stay inside the window edges, and dismiss when you click outside.
- **Directional spring choreography.** Popovers, event cards, project step cards, the command bar (⌘K), keyboard shortcuts sheet, and toast banners now open from their anchor direction with crisp spring physics — while respecting Reduce Motion everywhere.
- **Unified mouse & keyboard menu focus.** Moving the pointer over Snooze, Send later, and Follow-up choices smoothly highlights rows in sync with arrow-key selection.

### Calendar Event Creation & Layout
- **Faster time & day picking.** Creating or editing an event now includes a quick clock menu beside the time wells (15 min earlier/later and 30-minute jump slots that preserve duration) plus one-click *Today*, *Tomorrow*, and *+1 week* chips inside the date picker.
- **No more clipped event cards or forms.** Calendar event popovers and forms now cap to the visible window height with adaptive scrolling so Save, Cancel, and Delete stay reachable even on compact screens, and smoothly glide into place if the window resizes or the slot moves.
- **Fluid form transitions and wrapping.** Adding or removing Place, Notes, Repeat, or Alert rows, flipping All day, and answering repeating-event prompts now animate smoothly, and detail chips and toggles wrap cleanly instead of clipping at larger text sizes.

### Mail, Tasks & Settings
- **Smoother inbox, settings & calendar sets.** Inbox hover actions, Settings tab switches (now also dismissible by clicking the backdrop), Calendar Sets inline saving, and the ⌘K command bar list all animate smoothly without jumps.

## 0.8.0

### Mail & Calendar
- **Share free times.** Beside Attach in a reply or new email (and in Calendar and ⌘K), pick *Next 3 workdays*, *Today and tomorrow*, *Rest of this week* or *Next week* to insert your real open slots across visible calendars — respecting busy/free flags, declined invites and buffers — or copy them to the clipboard. If the calendar hasn't loaded those days yet, it says so instead of claiming you're free.
- **Reply snippets.** Keep reusable blurbs, links and templates locally on your Mac (`~/.woozy-mail/snippets.json`). Insert one from the quote button in a reply or new email, from ⌘K, or by typing its `;shortcut` followed by a space. Manage them under Settings › Writing.

### Calendar
- **Second time zone ruler.** Turn on a second time zone under Settings › Calendar (or ⌘K) to show another city's hours right beside your day and week grid — including half-hour zones — and automatically include it when sharing free times.
- **Calendar sets.** Save focused combinations of visible calendars (such as Work, Uni or Personal) under the calendar list and switch between them in one click or from ⌘K, with Undo.

## 0.7.1

A stability and performance release across mail, calendar, tasks, on-device AI and the to-do bar.

### Mail
- **Faster inbox, search and scrolling.** Inbox grouping, search and row lookups are cached instead of rebuilding on every keystroke or background sync, and local mail search now uses a full-text index.
- **Quieter syncing across Gmail, Outlook and IMAP.** Unchanged mail is no longer rewritten on every 30-second poll, IMAP skips redundant round-trips for cached messages and stays connected past 10 minutes, Outlook caches unchanged conversations and backs off cleanly on rate limits, and HTML body cleaning runs in a single pass.
- **Safer, steadier mail actions.** Guarded Send later, Make task, Add event and Archive against double-clicks and overlapping syncs; HTML email views tear down cleanly with bounded memory; attachments are quarantined before landing in cache; and background saves and wallpaper loading stay off the main thread.

### Calendar
- **Smoother calendar editing and scrolling.** Typing in the event form and dragging events no longer redraw the whole week, busy overlapping days and Month view lay out cleanly, and the Today strip beside mail stays where you scroll it.
- **Reliable time zones and alerts.** Moving between time zones now re-anchors Today and event columns cleanly, waking your Mac updates the day, and deleted or completed alerts are cleared on launch so stale notifications do not linger.
- **Steadier calendar syncing.** Multi-account refreshes run with bounded concurrency, one failing shared calendar no longer blanks the rest, and saving or deleting events stays tracked until complete.

### Tasks & To-Do Bar
- **Much lower idle CPU and battery use.** The to-do bar clips animated themes to the collapsed pill, pauses heavy effects in Low Power Mode, stops running hidden pill animations, and ignores clicks far from the pill instead of inspecting windows Mac-wide.
- **Faster tasks and projects.** Added missing task database indexes, single-transaction project snapshots with change detection, debounced background exports, smoother horizontal scrolling in project trees, and safe display handling when screens disconnect.

### AI & Under the Hood
- **No more AI stalls.** On-device Apple Intelligence calls now have timeouts and a shared priority queue so clicking Draft reply or Sort jumps ahead of background briefs, date-less emails skip the redundant date pass, and failing or signed-out engines fail fast instead of piling up retries.
- **Cleaner background tools.** Replaced thread-blocking subprocess handling with event-driven I/O, bounded output caps and clean timeout teardown.

## 0.7.0

### Mail
- **Send later.** Beside Send, pick tomorrow morning, tomorrow afternoon, Monday morning or a time of your own. Scheduled
  emails wait in a Scheduled list (under More) and on their thread, where you can edit or cancel them until they go. They go
  while Woozy Mail is open, or as soon as it next opens.
- **Calendar invitations.** An invite shows as a card at the top of the email, with whether it clashes with something.
  Accept, Maybe or Decline answers on your Google Calendar, with Undo. Outlook and other accounts show the card with Add to
  calendar.
- **Remind me if no reply.** On mail you sent, choose 1 day, 3 days or a week (W). If nobody has written back by then, it
  comes back to the top under "No reply yet", with Nudge and Done waiting. Nothing is sent for you.
- **Link check.** Pointing at a link shows where it really goes. A link whose words name one site but that goes to another
  asks before it opens.
- **Show quoted text** under a reply whose earlier mail was tucked away.
- **Print and Save as PDF** (⌘P, or the ⋯ menu).
- **Save all** for an email with several files, and Undo after Mark as read.

### Calendar
- **Quick add.** Type "lunch with Sam fri 1pm" in the toolbar or ⌘K, and the new event form opens filled in.
- **Repeating events.** Changing or deleting one asks: only this event, this and following, or all events.
- **Duplicate** an event (⌘D, or right-click).
- **Alerts on this Mac** before events, with Join for calls, and an optional morning alert for all-day events.
- **Accept, Maybe and Decline** on events you haven't answered.

### Tasks
- **Catch up.** Tasks from earlier days wait under one quiet line ("3 from earlier") instead of a red pile. Go through them
  one at a time: today, tomorrow, next week, a day you pick, or no date.
- **Drag a task onto the calendar** to block time for it.
- **Reminders** at the time a task is due today.

### Everywhere
- **Your time zone.** Days and hours follow your Mac's time zone and move with it when you travel. The to-do bar's own list
  still works in Sydney time.
- New settings under General › Notifications for event alerts and task reminders.

## 0.6.2
- Search finds mail kept on this Mac at once, IMAP accounts understand from:, to:, subject:, before:, after:, is:unread and
  has:attachment, and Outlook search works.
- Tracking pixels are blocked even while pictures load.
- Banners for new mail that needs you, with quiet hours.
- Unsubscribe on newsletters, from the sender's own unsubscribe header, after you confirm.
- A signature for each account.
