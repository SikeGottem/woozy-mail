<!-- Phase 1 of the visual and UX redesign: an audit of the app at 0.15.0 and three directions to choose between. Nothing here is built. -->
# Redesign: audit and three directions

State: waiting for Ethan to pick a direction. No app code has changed.

- `directions.html` is the mockup. Open it in a browser and switch direction, screen and theme. Unfold's rows and Now line's answers can be clicked.
- `mock/` has the same screens as pictures. `now/` has the app today, on sample data at 1180, 760, 620 and 520 points wide.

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

## In all three directions

- The email stays in view while you answer it.
- Suggested answers are on the email, one click each.
- The brief stops being a box. Its ask becomes the headline and its quote is underlined in the email.
- Actions are words with their key.
- The left rail and the Labels block go. Labels move to Find and the filter keys, and Home folds into Mail.

## 1. Unfold

**The idea:** one column, and the thing you are in opens where it sits.

| | |
|---|---|
| Layout | Full-width bands. An open email grows inside the list. The week is seven bands with time running left to right, and today is the tall one. |
| Navigation | Three words at the top. Nothing slides in from the side. |
| Type | Size says what needs you: wide 35 point for the open ask, 21 for the others, 15 for the rest. |
| Density | Low. About five emails plus the receipts line, with one open. |
| Motion | One move: a band grows and its neighbours slide. |
| Themes | All 20 keep their colours and type. Sheets, glass and pane shadows have nothing left to draw on, so Bento, Amber Glass and the other glass themes lose most of their character. |
| Good at | Narrow windows (same layout at any width) and a short inbox. It is closest to the original spec. |
| Weak at | Seeing your day while you read. Sideways time makes short events and overlaps hard to label. |

## 2. Now line (recommended)

**The idea:** one line across the window is the present. Above it has happened. Below it hasn't yet.

| | |
|---|---|
| Layout | Left: mail above the line, newest nearest to it, and the rest of today and this week below. Right: their email above the line, your answer below. In the week, past time is one tone and future time the other, and mail sits in the margin at the hour it came. |
| Navigation | Mail and Week are two widths of the same timeline, so Home, the Today strip and the calendar's side column all go. |
| Type | One quiet scale. Weight marks who needs you. |
| Density | Medium. About eight emails and eight coming things at once. |
| Motion | Only the line moves. It rises when you answer and drops when you read something long. |
| Themes | All 20 stay, and each gains a job: its ground colour is the past and its sheet colour is what's open. Every theme needs one new line colour and a contrast check. |
| Good at | Deciding when you'll do something while you read what's asked. It removes the most repetition. |
| Weak at | Newest mail is at the bottom, like a chat, which takes getting used to. A long newsletter needs the line to drop out of the way. |

Rules it needs: anyone who still needs you stays next to the line however old the email is, and search results use a plain list.

## 3. Desks

**The idea:** you work for people, not in apps. Each client, class or project is a row with its mail, dates and jobs side by side.

| | |
|---|---|
| Layout | A grid. Mail shows what they want, what's coming up and what's yours to do. The week is the same rows against days, with a strip on top for free time. |
| Navigation | By name. Now, Week, Month and Steps change the columns and keep the rows. |
| Type | Condensed, 13 to 17 points in the grid. |
| Density | High. The whole week for seven clients without scrolling. |
| Motion | Almost none. |
| Themes | Best with about 12. Wide or oversized type (Terminal, Neubrutal, Broadsheet and similar) fights the narrow columns, so those would become colour only. |
| Good at | "What's going on with Fernhill?" |
| Weak at | It must know which client every email and event belongs to. The app only guesses this for emails with a brief, so events need new matching and some will land in the wrong row. Clock time is harder to read. |

## Recommendation

**Now line.** The app's advantage over other mail clients is that it holds the ask, the deadline and the calendar together. This is the only direction whose layout is that fact. It fixes the worst problem (answering blind) and the repetition with one rule, and it gives the 20 themes a reason to exist.

The main risk is newest-at-the-bottom. The first piece of phase 2 should be the mail screen running on `--demo`, for Ethan to use before the old layout is removed.

Pick Unfold instead if calm matters more than seeing the calendar. Desks is the most useful idea for client work but the most guesswork, and it could be added later as a view inside Projects.

## Not checked yet

- Contrast in the mockups has not been measured. The theme tests will hold it in phase 2.
- Narrow widths, long threads, search results and the To-Do Bar are not mocked in the new directions.
- Windows has no matching wide or condensed system face at every weight, so Unfold and Desks would look a little different there. Now line doesn't depend on it.
