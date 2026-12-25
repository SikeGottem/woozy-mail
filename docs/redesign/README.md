<!-- Phase 1 of the visual and UX redesign: an audit of the app at 0.15.0 and the refined Unfold direction. Nothing here is built. -->
# Redesign: Unfold

State: Ethan chose Unfold to refine, and dropped Now line and Desks as confusing. This is the refined version, waiting for a yes before any app code changes.

- `unfold.html` is the mockup. Open it in a browser and click around: emails open, replies draft, keys work, nothing sends.
- `mock/unfold/` has the same screens as pictures. `now/` has the app today.
- `directions.html` and the other pictures in `mock/` are the first round, kept for reference only.

## How it works

- **Mail is one list.** Click an email and that row becomes a card with the whole message in it. Click its title, the X or Esc to close it. The rest of the list stays where it was.
- **The row you click doesn't move.** The card grows out from around it. If the email won't fit, the list scrolls just enough.
- **Reply is always in reach.** The buttons stay at the bottom of the window on a long email, and the sender and title stay at the top.
- **Suggested answers only start a draft.** The draft opens under their message and has its own Send.
- **The calendar is a normal week.** Hours run down, days run across, and an event opens beside itself in the same white card.

## What changed from the first Unfold, and why

| Was | Now | Why |
|---|---|---|
| Full-width blue band, 35 point wide headline | White card on a quiet grey window, 22 point title in the system face | It read as a giant selection, not an opened email |
| Four numbered answers with no send step shown | "Start a reply" buttons, then a draft with Send | A fresh reader thought "Yes, Friday works" would send at once |
| "Write your own" as the last answer | A blue Reply button | People look for Reply |
| No close, next or previous | X, up and down, plus Esc, J and K | There was no visible way out |
| AI headline with nothing to say so | "AI summary of “December posts”" under the title | It looked like the sender's words |
| Deadline underlined | Deadline highlighted, in the same colour as the due label | The underline looked like a link |
| No headings, no unread mark | "Needs you", "Just for reading", unread dots, All and Unread | The grouping wasn't explained |
| Sent, accounts and labels had no home | The Inbox menu in the toolbar | They couldn't be found |
| Sideways week | Ordinary week grid | Slow to read, and no familiar way to add or move an event |

## Rules for building it

- One accent colour. Amber is only for deadlines. Red is only for the now line and Delete.
- Type: 22 for titles, 16 for email text, 15 for rows and buttons, 14 for quiet detail. The calendar grid also uses 13.
- Rows are 56 points tall with no lines between them. The column is 760 points wide at most, and email text stops at 640.
- The card is the theme's sheet: its corner, edge and shadow come from the theme. The window is the theme's ground. All 20 themes can stay.
- Opening takes about 0.3 seconds. With Reduce Motion the text only fades.
- Threads show the newest message whole and fold the older ones. Newsletters keep their own design at full card width.
- Focus goes to the title on open and back to the row on close.

## What it costs

- **Skimming a big inbox is slower than a split view.** About ten rows fit at 1180 by 800, and a long email hides the rest of the list. Next and previous cover it at around 20 emails. Past about 50, some people would want a list beside the email.
- The Today column beside an open email goes. In its place are the "Next up" line and, on emails about a day, what's on that day.
- Home folds into Mail, and the left rail goes.

## Checked and not checked

- Checked in a browser: opening, closing, J, K, E and Esc, drafting, sending, Undo, filters, the menu, opening an event and adding one.
- Text contrast in the five mocked themes is 5.0 to 1 or better for the pairs measured (quiet text, buttons, due labels, highlights, past events).
- Not drawn yet: Tasks, search results, compose, Settings and the To-Do Bar. The other 15 themes haven't been tried.
- Not checked: VoiceOver, and how smoothly the opening runs in the real app with real HTML email.

## Audit of 0.15.0

Ranked by how much each one hurts. Numbers are measured from the captures.

1. **You answer an email you can't see.** At 1180 by 800, opening the reply pane pushes the sender's words off the bottom. The waiting draft does the same, with a Send button on it (`now/reply-waiting.png`, `now/draft-pane.png`).
2. **Too much sits before the first real thing.** In the inbox, the first person starts 271 points down an 800 point window, under a title, three icons, five filters, a labels heading and six label chips. At 760 by 600 an open email's first word is about 77% of the way down (`now/email-tight.png`).
3. **The same facts appear again and again.** Today's tasks show in Mail, Calendar, Home, Tasks and the To-Do Bar. Home shows 1 to-do where Mail and Calendar show 4, because Home only counts loose tasks due today. An open email says its ask in the row and the brief, and its deadline in the row, the brief and the quote. Its labels show in the row, the header and the label list.
4. **Icons you have to remember.** The reading toolbar has six unlabelled icons in one grey group, seven after you reply. Add task and Mark as handled are both ticks. The left rail has 12 targets, six of them unnamed projects, and two of those share the same chip icon.
5. **Picking a different answer costs a step.** The answers Claude suggests are hidden until you press Reply. Reply also starts drafting the first one, so any other answer is: open, Reply, pick, Send.
6. **The calendar has two of everything.** There are two sets of arrows, and Quick add sits next to New event. "Needs you" lists three names without what they want. The week opens at noon, so the morning is off screen.
7. **Home is mostly empty and repeats Mail.** Three cards sit above about 60% blank panel at 1180 wide. The current event is on it twice.
8. **The parts don't look like one app.** Settings has its own small type, nested cards and preset tiles, and no longer matches docs/DESIGN.md. The To-Do Bar has its own theme list and its own headings with rules.
9. **It looks like every mail client.** Icon rail, list, white rounded sheet, one blue button. The 20 themes repaint that layout, so even Neubrutal reads as a skin.

Two plain bugs, worth fixing whichever way this goes:
- The event form cuts its times: "2:30 pm" shows as "2:30 pn" (`now/calendar-form.png`).
- Home's panel overlaps the green window button at 1180 wide (`now/home-1180.png`).

What already works and stays: Needs you and Just for reading, the ask as the row's second line, deadlines only when quoted, the keyboard, one-click archive with Undo, and the project tree's logic.
