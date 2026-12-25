<!-- Phase 1 of the visual and UX redesign: an audit of the app at 0.15.0 and the Unfold direction, thought through and then built. -->
# Redesign: Unfold

State: built on `feat/visual-redesign` for the Mac and Windows. Ethan liked the look and simplicity of the first Unfold mockup, asked for it to be thought through, then asked for the app to look like it. Now line, Desks and a softer card version were dropped.

- `unfold.html` is the mockup. Open it in a browser and click around: emails open, answers become drafts, keys work, nothing sends.
- `mock/unfold/` has the same screens as pictures. `now/` has the app before. `built/` has the app after, on sample data, at real size.
- `directions.html` and the other pictures in `mock/` are the first round, kept for reference only.

## The one rule

Everything is a line, and a line opens where it sits. An email is a line that opens into the email. An answer is a line that opens into the draft. Receipts are a line that opens into the receipts.

## What stays exactly as it was

The full-width bands and thin rules, the wide headline, the blue band for the open email, the three columns (who, what, actions), numbered answers, and plain words with their key instead of icons.

## What was missing, and the answer

| Question | Answer |
|---|---|
| How do I close it? | Click the headline again, press Esc, or click Close at the end of the actions. |
| How do I get to the next one? | Click its line, press J, or click Next. The line you click stays where it is. |
| Does an answer send straight away? | No. Its line opens into a draft you can edit, with Send under it. The heading says "Start a reply". |
| How do I write my own? | Reply (R) is the first action, and "Write your own" is the last answer. Both open the same empty draft. |
| Did Nadia write that headline? | The left column says "AI summary of “December posts”". |
| What is unread? | A blue dot beside the name. |
| What needs me? | Big lines need you. Small grey lines are just for reading. |
| Where are Sent, accounts and labels? | In the Inbox menu, top right. |
| Am I free on the day they ask about? | One line above the answers says so, and opens the calendar. |
| What about long emails? | The headline and the actions stay in view while the email scrolls. |
| What about long threads? | The newest message shows whole and the older ones stay as lines. |
| What about newsletters? | They keep their own design, in the middle column. |
| What about a small window? | The columns tighten, then stack. The actions become one row along the bottom. |

## Calendar

The sideways week is gone. It was slow to read and gave no familiar way to add or move an event. The calendar keeps the same header (who, headline, actions) over an ordinary week: hours run down, days run across, and today is the blue column. The headline says when you're free. Click an event to open it, or an empty time to add one.

## Rules for building it

- Blue means open, unread or Send. Amber is only for deadlines. Red is only for the time line.
- Headlines: 35 open, 21 for lines that need you, 15 for lines that don't. Email text is 16, answers 17, quiet detail 14. The calendar grid also uses 13.
- Lines are 64 points tall when they need you and 42 when they don't. Email text stops at 660 wide.
- Opening takes about 0.3 seconds. With Reduce Motion the text only fades.
- Focus goes to the headline on open and back to the line on close.
- Themes keep their colours and type. Glass and sheet themes have less to draw on here, so each needs its own look at the open band.

## What it costs

- About fourteen lines fit at 1180 by 800 when six need you, and a long email hides the rest. That is slower to skim than a list beside the email once an inbox passes about 50.
- The Today column beside an open email goes. The calendar line above the answers covers the day an email asks about, not the rest of your day.
- Home folds into Mail, and the left rail goes.
- The wide headline face is Apple's. Windows needs a close match chosen and checked.

## Checked and not checked

- All 20 themes, light and dark, at 1180, 1040, 700 and 560 wide, on sample data.
- In the real Mac app: opening one email from another, drafting an answer, cancelling, scrolling with the headline held, resizing, the calendar's menus, and what VoiceOver reads for each.
- Contrast on the open band, in the five mocked themes, is above 4.5 to 1 for quiet text and due labels.
- Not checked: full screen, a person using VoiceOver from start to finish, and an inbox of hundreds.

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
