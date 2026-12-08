<!-- Woozy Mail's design language: the rules every screen and control follows, with the token and component names a builder uses. -->
# Woozy Mail design rules

The look is Woozy Todo's Classic theme (its `ClassicTheme.swift` and `REDESIGN.md`), carried over value for value in `Ink.swift`. These rules decide what Classic leaves open: which control does which job, how controls sit together, and how a screen moves. If a rule here and Woozy Todo disagree on a colour or a size, Woozy Todo wins and this file is fixed.

## Principles

1. **One answer per job.** Each job has exactly one control. A filled accent button always means "do the thing", and the same verb looks the same on the mail side and the calendar side. If two controls look alike they must do the same kind of thing.
2. **Words keep one left edge.** In every column and card, text starts on one edge. Fills (a row highlight, a quiet button's hover, an info card) hang outside that edge. Words never get pushed in by padding.
3. **A click answers within a frame.** Every click changes something on screen at once: the row moves, the block is drawn, the button says "Adding…". No click is followed by an empty area while something is fetched. What has already been loaded stays on screen while newer data loads.
4. **The fewest steps.** A one-click action stays one click. A change of mind is an Undo or a field that is already open, never an extra card between a click and the thing he wanted.
5. **Mail and calendar are one app.** Both sides share the toolbar height, the type scale, the cards and the buttons. Only the time grid has its own small type.
6. **Shapes are for what is in use.** At rest a control is words on the surface. The only fill at rest is the one primary button of a surface. A fill appears for what you are in (the open row, the focused box, the picked chip) and for what is under the pointer. The one exception is a form where every blank must read as a blank at a glance: the event form's day and times sit in `wash` wells, and its detail chips are `wash` chips.
7. **Say it once.** A fact shown in one place on a screen is not shown again. Status is shown only when it is not fine.

## Tokens

All of these live in `Ink.swift`. Views never write a number for a radius, font size, stroke or shadow; they name a token. The ones marked **new** do not exist yet.

### Colour roles (`MailInk`, values unchanged)

- `accent` only for: the one primary fill, accent text buttons and links, focus, the unread dot, today's number, a switch that is on. Never for unread times or headings. Accent text is always clickable.
- `red` only for faults, "late" and Delete. `amber` for due soon, clashes, size warnings and the star. `green` for live and done.
- `secondary` for notes, labels, icons, times, quiet buttons and placeholders; on `wash` only at 14 pt or larger.
- Fills: `paper` for sheets, the open row, writing boxes and the segmented thumb; `wash` for in-flow cards, the keyboard row and the segmented track; `hover` for what is under the pointer; `selection` for a picked or toggled chip; `buttonFill` for an icon button's hover and a file chip's hover; `raised` with `rim` for objects and floating cards.
- In dark mode `raised` is close to `paper`, so a floating card's edge uses `rule`, not `rim`. Under Increase Contrast every fill without an edge gets a `rule` edge.

### Type (`TypeStyle`)

| Style | Size | Use |
|---|---|---|
| `.title` | 22, bold for headings, semibold in a card | list date, sheet titles, the email subject, the empty pane headline, a card's title |
| `.body` | 16 | rows, email text, fields, regular buttons |
| `.note` | 14 | notes, labels, section headers, chips, compact buttons, times |
| `.small` **new** | 12 | time grid, month cells and the day strip only: event titles (medium), all-day chips, hour labels |
| `.tiny` **new** | 11 | time grid only: an event's time and place line, mini month weekday letters |

`.emailTitle` (26) is removed; the subject is `.title` bold. Weights: bold only for `.title` headings; semibold for buttons, unread names, section headers and the picked chip; medium for icons and for event titles, all-day chips and month lines; everything else regular.

Icons: `IconSize.inline` **new** 12 (beside note text: chevrons, a chip's xmark, a paperclip in a row) and `IconSize.control` **new** 14 (every button). Weight medium. A filled symbol only shows a state (a set star, the video glyph).

### Space and edges

`Space` **new**: `hair` 2, `xs` 4, `s` 8, `m` 12, `l` 16, `xl` 24, `xxl` 32. Views use only these for gaps and padding. The padding inside a shared control (a button's 14 sides, a file chip's 10) is owned by that control and written once in it.

- Lines that belong together: `xs`. Rows in a form or list block: `m` (in the event form, whose rows sit in groups: `s` inside a group, `l` between groups). Blocks in a pane: `l`. Sections: `xl` above the header, `s` below it.
- `Edge.text` 32 and `Edge.box` 10 stay for the list and calendar column. Add `Edge.gutter` **new** 32 (20 when the sheet is under 560 pt wide) for both sheets, `Edge.hang` **new** 12 for how far an in-flow card hangs outside the text edge, and `Edge.word` **new** 8 for how far a word button's hover fill hangs.

### Radius (`Radius`, **new**; values from Todo's `ThemeShape`)

| Token | Value | Todo source | Use |
|---|---|---|---|
| `Radius.compact` | 7 | `compactButtonRadius` | compact (28) controls: compact buttons, icon buttons, chips, a word's hover fill; and, by name, every event block and all-day chip whatever its height |
| `Radius.control` | 10 | `actionButtonRadius`, `rowRadius` | 36-tall controls, list and sidebar rows, the search box, dropdown boxes, the inner cells of the toolbar group |
| `Radius.card` | 12 | `cardRadius` | in-flow cards (brief, info card, banner, task row), the toolbar group (cells 10 + 2 padding) |
| `Radius.box` | 14 | `fieldRadius` | writing boxes, floating cards (event card and form, snooze menu, toast) |
| `Radius.sheet` | 16 | | the reading and calendar sheets |
| `Radius.modal` | 24 | `panelRadius` | command bar, key sheet |

Capsule only for the segmented control's track and thumb, and a switch's track. Nested shapes: inner radius = outer radius minus the padding between them.

### Heights, strokes, shadows

- `Height.compact` **new** 28: compact buttons, chips, icon buttons in rows and cards, the title-bar segmented control, form rows. `Height.regular` **new** 36: every control in a toolbar (mail and calendar alike), regular buttons, the search box, the segmented control in a toolbar. Nothing else.
- Strokes, `Stroke` **new**: `ink.hairline` (0.5, 1 with Increase Contrast) for rules and resting field lines; `Stroke.outline` 1 for a resting box field, and chip edges under Increase Contrast only; `Stroke.focus` 1.5 for a focused field's line or edge; `Stroke.ring` 2 for a keyboard-focused button's ring, drawn 2 pt outside it; `Stroke.edge` 0.75 for a floating card's edge (1 with Increase Contrast).
- `Elevation` **new**, always `ink.shadow`, always two layers:
  - `.flat`: no shadow (wash or paper).
  - `.object`: `raised` fill, `rim` edge, no shadow (the task row on an email).
  - `.floating`: `raised` fill, edge, shadow radius 18 y 6 at 0.16 (0.5 dark) plus radius 2 y 1 at 0.08. Event card and form, snooze menu, toast, menus.
  - `.modal`: Todo's key panel, radius 32 y 16 at 0.26 plus radius 3 y 2 at 0.08. Command bar, key sheet.
- `Opacity.disabled` **new** 0.4. `Press.scale` **new** 0.96 for buttons up to 36 tall; rows, cards and fields never scale.

### Glass

Liquid Glass only on the reading pane's toolbar group and its close button, because mail scrolls under them. Everything else is solid: the search box (drawn only while in use), toasts, the command bar, the key sheet, the snooze menu, event cards. Snapshots draw glass as `raised` with an edge.

## The control set

Every button goes through one style, `MailButtonStyle(role:size:)` **new**, which owns hover, press, disabled and focus. `ActionStyle`, `PressStyle` for buttons, `ToolButton`'s private capsule and every bare `Button { Text(...).foregroundStyle(ink.accent) }` go. `RowPressStyle` stays for whole rows.

Shared states for all of them: hover in 120 ms; pressed scales to `Press.scale` with a darker fill; disabled is `Opacity.disabled` with no hover and no press; keyboard focus is a `Stroke.ring` accent ring at the control's radius plus 2; busy shows `ProgressDot` before the words, and the words become the verb in -ing form ("Adding…").

| Job | Component | Size | Radius | Padding | Type | Rest look | Hover | Selected |
|---|---|---|---|---|---|---|---|---|
| Primary action | `MailButton(role: .primary)` | regular 36, compact 28 | control / compact | 14 sides (12 leading when an icon leads) | body or note, semibold | `accent` fill, `onAccent` words | fill at 0.92 | none |
| Quiet action | `TextButton(tone: .quiet)` | min 28 or 36 | compact / control | `Edge.word` sides, hung outside so the words sit on the text edge | body or note, regular | `secondary` words, no fill | `hover` fill | none |
| Doing-word beside a status or in a row (Try again, Undo, Archive all, Wake now, Add) | `TextButton(tone: .accent)` | min 28 | compact | `Edge.word`, hung | note semibold | `accent` words | `hover` fill | none |
| Link out of the app or to another place | `TextButton(tone: .accent, leaves: true)` | min 28 | compact | `Edge.word`, hung | note regular | `accent` words, trailing `arrow.up.right` at `IconSize.inline` | underline plus `hover` fill | none |
| Destructive | `TextButton(tone: .destructive)` | min 28 or 36 | compact / control | `Edge.word`, hung | same as quiet | `red` words | `red` at 0.1 fill | none |
| Icon button | `IconButton(icon:label:size:)` | 28 square in rows and cards, 36 in toolbars | compact / control | | icon `IconSize.control` medium | `secondary` glyph | `buttonFill` | an `accent` glyph when it shows a state that is on |
| Go to a place (Home, Mail, Calendar, Tasks) and the app's own doings (Search, Settings, a waiting update) | `NavRail` | cells 60 by 50 in a 68 rail on the window's left edge, from 760 wide; a narrower window keeps the title-bar `Segmented` | control | none | glyph 17 over a `.tiny` word; picked semibold | `secondary` glyph and word on the ground, no fill | `hover` fill, `primary` ink | the open row's surface (`rowSurface`), `primary` ink; Mail carries the count that needs you in accent, Calendar today's number in its glyph and a dot for an event left half made. Under Tasks, up to six active projects as their own tiles (name in the tooltip); one click opens that project's tree |
| Switch view (Mail or Calendar, Day, Week or Month), and a new event's length (30 min, 1 h, 2 h, All day) | `Segmented(value:options:)` | 28 in the title bar, 36 in a toolbar | capsule | 12 sides, track 2 | note; picked semibold | `wash` track | words to `primary` | `paper` thumb with `.object` edge |
| Filter a list (All, Unread, Important, Starred, More) | `TabRow` | 36 | compact hover | 8 sides, hung | note; picked semibold `primary` | `secondary` words | `hover` behind the word | 2 pt `accent` bar under the word |
| Pick one value of a few (reply directions) | `Chip(kind: .choice)` | 28 | compact | `Edge.word` sides, hung like a text button | note; picked semibold, width held | words in `primary`, no outline (a `rule` edge under Increase Contrast) | `hover` fill | `selection` fill, no outline |
| Turn a detail on or off (Meet link, Show as free, an opened event's All day) | `SwitchToggle` | 28 | compact focus ring | none; the words sit `Space.s` after the switch | note `primary` | a 26 by 16 capsule track in `selection` (a `rule` edge under Increase Contrast) with a 12 knob at its leading end: `raised` with the object edge, `secondary` in dark | track to `buttonFill` | track `accent`, knob slides to the trailing end on `Moves.spring` |
| Add an optional thing (an idea, a step) | `Chip(kind: .add)` | 28 | compact | as choice | note | leading `plus`, `secondary` words, no outline | `hover` fill, `primary` words | not used |
| Add a detail to the event form (Place, Notes, Repeat, Alert) | `Chip(kind: .detail, icon:)` | 28 | compact | 8 sides, not hung | note `primary` | `wash` fill, a `secondary` glyph at `IconSize.inline` (`mappin`, `text.alignleft`, `repeat`, `bell`) `Space.xs` before the word | `buttonFill` | not used |
| A file | `Chip(kind: .file)` | 28 | compact | 10 sides | note | `wash` fill, kind icon, name middle-cut, size `secondary` | `buttonFill` | not used |
| Type a short value that must read as a field at a glance (the event form's day and times) | `FilledField`, `FilledWord` (a button that opens a picker) | 28 | compact | `Space.s` sides, not hung | body, tabular digits | `wash` fill (a `rule` edge under Increase Contrast) | `buttonFill` | focused or open: `accent` edge at `Stroke.focus`; bad: `red` edge |
| Type a short value | `LineField` (was `InlineField`) | 28 | none | none | body (title in a card's title row) | words on an `ink.hairline` line | line to `secondary` | focused: line `accent` at `Stroke.focus`; bad: `red` |
| Write several lines, or search | `BoxField` (merges `WriteBox`, `FieldBox` and the search capsule) | 36 for one line, grows | control for one line, box for many | 12 sides, 8 top and bottom | body; note in search | `paper` fill, `Stroke.outline` `rule` edge | edge to `secondary` | focused: `accent` edge at `Stroke.focus` |
| Pick from a menu, in a line form or a sentence (the From address) | `MenuWord` | 28 | compact hover | `Edge.word`, hung | as its row | words, an up-down chevron at `IconSize.inline`, and the field's hairline under it | `hover` fill | not used |
| Pick from a menu on the Tasks screen (a task's status and project, the table's filters) | `SystemMenu` | 28 | system | system | note | the Mac's own pull-down at small size: borderless in a row (words and the system chevron, a status or project dot just before it), with the pop-up button's bezel in the filter bar | system | system |
| Switch a filter on or off (the table's Hide done) | `CheckWord` | 28 | system | none | note | the Mac's own checkbox and its words, no pill | system | system |
| Pick from a menu, in a box form (task strip project and priority, the event form's calendar) | `Dropdown` | 36 | control | 12 sides | body | `BoxField` look plus the up-down chevron | as box | not used |
| Close or dismiss | `IconButton(icon: "xmark")` | 28 in cards, 36 glass circle in the mail toolbar | as icon button | | | | | |

Rules that go with the table:

- At most one `.primary` per card, pane, toolbar or sheet header. A surface with nothing to commit has none.
- Filled controls (primary, file chips, box fields) put their edge on the text edge. Unfilled controls (text buttons, choice, toggle and add chips, menu words, tabs) put their words on the text edge and hang their hover fill outside it.
- Text buttons: busy shows `ProgressDot` before the -ing words.
- Chip rows space their chips `Space.xl` apart; rows of filled chips (detail chips) `Space.s` apart, and switches `Space.xl` apart.
- Accent text is always clickable. Nothing that cannot be clicked is accent: unread times go `secondary`.
- A card with a footer has no close button; Esc and its quiet button close it. A card without a footer has one 28 `xmark` at the trailing end of its title line. The snooze menu has no close button.
- `KeyCap` is note text in `secondary` with no fill or edge, keys written together (⌘K). Toasts show no key hint; the Undo tooltip says it. Tooltips read "Archive, E", "Reply, R": verb, comma, key.
- Hit size is the control's own height: 28 at least. No invisible padding beyond that.
- The only working mark is `ProgressDot`. `ProgressView` is not used anywhere.

## Layout

**Window.** List or calendar column on `sidebar`; sheets on `paper` at `Radius.sheet`. The title bar holds the traffic lights and `Segmented` for Mail and Calendar, at 28. In a window too narrow to show today's tasks anywhere else, one `TextButton(.quiet)` after it ("4 tasks") opens them; it is never shown beside a task list that is already on screen.

**Toolbars.** One row, `Height.regular`, `Space.m` between controls, top inset `Space.l`. Mail reading toolbar: `MailButton(.primary)` Reply with icon and word, then the glass group (Archive, Snooze, Mark as handled, Add task, Add to calendar) (Mark as handled only on an email under Needs you) (Add to calendar only when the brief does not already offer the email's event), then a `More` icon menu (Forward, Mark as unread, Mark as not handled on an email he marked, Open in Gmail), then the close button at the trailing end. The group is either all icon and word, or all icon only (chosen with `ViewThatFits`); it never mixes. Reply keeps its word at every width. While a reply or task pane is open the toolbar shows only the close circle (the back chevron when narrow), and it closes the pane. Star moves next to the subject as an `IconButton` with an `amber` glyph when set. Calendar toolbar: title (16 semibold, short, left out in Month when the left column is on show; 22 bold in a narrow window, where it is the screen's one title), then trailing Today (`TextButton(.quiet)`, 36, drawn only when another period is on show; its room is kept), the previous and next `IconButton`s, `Segmented` for the span, New event (`.primary`). Everything is 36.

**Columns.** Text at `Edge.text`; rows and cards at `Edge.box`. Section headers are one `SectionHeader(title:count:trailing:)`: note semibold `secondary`, the count regular, an optional `TextButton` at the trailing end, `Space.xl` above and `Space.s` below. Group rules with a line are gone.

The list header is the date with Search (a magnifier `IconButton`), New email and Refresh, then the filter line. With two or more accounts the filter line ends in a `MenuWord`, "All accounts" or the one account's label with its dot, pushed to the trailing end; short of room, Important and Starred fold into More before the account menu is ever cut. While the list is not narrowed, each row carries its account's dot (6 pt, the theme's account dot colour) just before the time; one account, or a narrowed list, draws no dot.

**Mail Accounts** (its own window, `ink.paper`, at most 600 wide): the title, one secondary line, then every account as a row: its dot (9 pt), label (body semibold), kind (note, secondary), and its state at the trailing end ("Working", "Not read yet", "Hidden from Woozy Mail" in secondary; a fetch error in `ink.red`, at most two lines); the address under it; then the eight account dots (12 pt, the one in use ringed in `ink.primary`), Rename (accent `TextButton`) and Remove (destructive `TextButton`). Remove asks once in the row, in words that say what happens for that kind, with the destructive word and Keep. Rows are split by `ink.rule` hairlines. Under them, "Add an account" with a segmented Gmail / Outlook / Other (IMAP) picker and the chosen form. A running sign-in is the primary `MailButton` in its busy state ("Waiting for Google…", "Waiting for Microsoft…") with a quiet Cancel beside it; what to do next is a secondary note, a link out is an accent `TextButton` with the leaving arrow, a Terminal command is monospaced note-size text on `ink.card`, and the Microsoft code is 22 pt semibold monospaced. Nothing in the window uses a colour outside the ink. The search field is drawn only while it is in use (the caret is in it or it holds words). The footer line is drawn only when it has something to say: sample data, sorting or fetching, a late check, or older mail not shown. 'Checked just now, sorted up to 2:02 pm' lives in Refresh's tooltip.

Calendar column: Calendars are one run of dot-and-name words directly under the mini month, with no heading. Needs you rows are the name alone, with the ask in the tooltip. Mini month days of other months are `secondary` at 0.55.

**The Tasks tree.** A project's steps run left to right as a flow of cards, after the GitHub Actions workflow graph the owner picked. A step's column is its depth: the longest chain of links before it, whatever their status, so column one waits on nothing and the goal is last; the order in a column comes from the links alone (barycentre sweeps, sort order on a tie), so starting or finishing a step never moves a card. Every step is a card in the `raised` fill at `ink.radius.card` with the hairline rim and the `.object` elevation; the step in progress takes `.floating`, its calm pulse and "Doing now" under its title. A card is 240 to 296 wide (picked from the sheet), as tall as its words (two lines of title at most, the whole title as its tooltip), with its mark at the leading edge and a quiet due day (and the goal's flag) at the trailing end. Marks are never colour alone: done is a filled `green` check, in progress an `accent` ring with a filled middle, can start a hollow `accent` circle (clicking it starts the step), waiting a dashed `secondary` circle. Steps in one column that wait on exactly the same steps and are waited on by exactly the same steps are one stage: one card with a header ("2 of 5 done"), a row per step (each its own mark, click, menu and drag), one port in and one out; past four rows it shows three and "2 more · Show all", and a stage all done folds to "5 steps done" until opened. A task outside the project that a step waits on is a quieter card (the `wash` fill) in the column before it, with its project's name. Every link the flow keeps is a 1.75 solid wire, grey (`secondary` at 0.42), `green` once the card it leaves is done, with 8 pt elbows: out of the source's trailing port, along its own channel in the gap between columns, into the target's leading port; wires into one card join on one bus, wires out of one card share one stub, a link that skips columns passes between the cards of each column on the way, and a link another path already implies is not drawn. Ports are 7 pt dots half over a card's edge, `green` once that side is satisfied. Columns sit 72 apart (more when a gap carries more channels, 12 apart), cards 22 apart in a column, lined up with what they join. There is no line across the flow: the header line says "N of M done · K can start", the step in progress is the raised card, and the flow opens scrolled across, a whole column at a time, until it is in view. The step card opens beside its step, inside the part of the flow on screen, never over the step in progress. The plus at a card's trailing edge, by its output port, opens a line beside it for a step that lands in the next column. A step dragged onto another comes after it alone (the target lights in accent with "After <step>" or why not); dropped in the first column outside any card it waits on nothing ("Drop to wait on nothing"). Wider or taller than the sheet, the flow scrolls both ways; the Ideas below keep to the sheet's edge. The flow can also run top to bottom: a two-glyph `Segmented` in the header line before Sort with AI (arrow right "Flow left to right", arrow down "Flow top to bottom"), the View menu and the command bar ("Tree: left to right", "Tree: top to bottom") switch it. Down, rows are depth and the cards of a row sit side by side, 22 apart, their tops level; a row is as tall as its tallest card and rows sit a channel gap (72 or more) apart. Wires leave a card's bottom port (the middle of its bottom edge) and enter the next card's top port, with the same channels, buses and stubs turned a quarter; the goal is in the last row. A card's width comes from the row with the most cards and the sheet (240 to 296); a row wider than the sheet scrolls sideways. The plus sits on the card's bottom edge and its line opens under it; the "waits on nothing" drop zone is the first row's band. Cards, stages, marks, ports, wires and the pulse are the same either way; text stays upright and cards keep their size. The choice is kept per project in the app's defaults, the last one made being the default for projects never set (the demo and pictures keep nothing and run across). Switching moves the cards to their new places with the spring (the wires fade across; Reduce Motion: no movement) and keeps the open step, or the step in progress, in view.

**Names and dates on the Tasks tree.** Any node can carry a label (a short name, one line, 40 characters at most, like "Visuals" or "Frontend"); it lives in `step-labels.json` in Woozy Mail's own folder, never in the task database, and a stage's name is written on each of its steps (a stage shows the name most of its steps carry, ties to the lowest step id; a step that joins a named stage takes it on). On a stage the header reads the name in body semibold, then the count ("3 steps", "1 of 3 done") in `secondary`; with no name it reads as before and "Name this stage" appears quietly beside the count on hover or keyboard focus. The name is its own click (it turns into an inline field: Return saves, Escape cancels, empty is no name), so a done stage still folds and opens from the rest of its header. A long name ends in an ellipsis rather than run over the count. On a single card the name is a quiet note line above the title (the card is that line taller; its ports sit on that first line); it is set from the step card's Label row ("Add a label" at rest) or the right-click menu (Add a label…, Rename label…, Remove label; on a stage, Name this stage…). The step card always has a Due row: the date in words, or a quiet "Add a date". It opens the date card beside the step card (the same floating card, not a system popover): a line to type a day ("fri", "tomorrow", "9 dec", read by the to-do bar's own parser, with what it understood shown as you type and Return to save), Today, Tomorrow and Next week chips, a month calendar tinted with the accent (one click on a day saves and closes), and "No date" while one is set. Right-click on any step offers Due: Today, Tomorrow, Next week, Pick a date…, No date. Days are Sydney days from the model's clock; every date write is one change with Undo.

**Tasks.** One `TasksList` everywhere: under the day strip beside mail (circles in the hour gutter, note size), first in the calendar's column, and behind the title bar's word. A row is a 28 `IconButton` circle in the margin and the title on the text edge; a tick strikes the row at once. The add line is a `LineField` with a `plus` in the margin. Exactly one task list is on screen at a time. Tasks are note size in the calendar column and the strip. In the strip a task shows no time (it is in the tooltip). The strip's line under its title is left out when it would name the event the grid already shows ('Now:' or 'Next:' within the visible hours).

**The all-day row.** Under each day's name on the week and day sheets, a 22-tall row named 'all-day' in the hour gutter (`.small`, `secondary`). A click in a day's row opens the form as an all-day event on that day; on hover it takes a `hover` fill and a plus. All-day events sit above it.

**Resizing panes.** The dividers can be dragged: list | email (two-pane and wide Mail), email | Today strip, calendar column | week sheet, and projects column | sheet. Each is an 8 pt invisible handle centred on the gap (on the sheet's edge where the ground has no gap), starting below the 32 pt title strip so the title-bar double-click still zooms. Nothing shows at rest; on hover or drag a 3 pt `secondary` 0.5 capsule, 40 tall, fades in with the left-right cursor. Widths follow the pointer with no animation, keep the old minimums as floors (the email keeps 420, the strip 180 to 420), are clamped again whenever the window changes, and are remembered per boundary in the app model's defaults (never in the demo or pictures). Double-click a handle to go back to the computed width. Each handle is an adjustable element ("Resize mail list") that steps 24 pt. The maths is `PaneMath` in `PaneResize.swift`.

**Rows.** List and sidebar rows: `Radius.control`, 12 top and bottom, 2 between rows. States: hover is a `hover` fill; the keyboard row is a `wash` fill; the open row is `paper` with `.object` edge; nothing else changes the fill. Unread is the 8 pt `accent` dot plus a semibold name, nothing more. On hover, star and archive (and before them Mark as handled, on a row under Needs you) take the place of the marks and time at the end of the first line; nothing is reserved for them. Only Snoozed keeps a 72 slot on the second line for Wake now. A row's states (reply drafted, replied, task linked or done) are `IconSize.inline` `secondary` marks beside the time (a pencil line, a reply arrow, a list for a linked task, a filled check circle for a done one), each a glyph no button uses. Their words are the row's tooltip, since star and archive cover the marks under the pointer. The second line carries only the due or snooze words and the ask, which never names the sender.

**Sheets and panes.** Reading column at most 640 wide, gutter `Edge.gutter`. Header: subject (`.title` bold, wraps, never cut), then one line with the name (body semibold) and the time at the trailing end, then a note line with address and account where only the address is middle-cut. Blocks below are `Space.l` apart; the messages start after `Space.xl`. A one-message email has no message header: its words start `Space.xl` under the brief, with only a hairline above them when a reply (open or waiting) sits between. The idle sheet is the headline and one accent `TextButton` 'Next: name' (or ConnectCard with no account), nothing else.

**In-flow cards.** One `InfoCard(tone:)` **new** for the brief, the missing-attachment line, banners and the connect card: `wash` fill, `Radius.card`, 12 padding, hung `Edge.hang` outside the text edge so its words stay on the column's text edge, actions in a trailing `Flow` row after `Space.s`. The task row on an email is the same card at `.object` elevation, with no note line under it. Keep at least 8 between a hung card and the sheet edge. The done prompt and the next line are words on the sheet: "Sent." plus an accent 'Next: name'.

**The waiting reply.** A reply written ahead, or one he left, sits in its own box (`wash` fill, `Radius.box`, `Space.l` inside) so it is never taken for a message in the chain: the list's `pencil.line` mark and its heading, 'Not sent' (`.small` semibold `secondary`) at the trailing end, its words, any amber warning, then Send (`.primary`, compact), Edit (`TextButton(.accent)`) and Discard draft at the trailing end. It goes away when the pane opens, where the same words sit in the box. Under the box, one line changes the reply: Shorter, More formal, Friendlier as `TextButton(.accent)`, then the `LineField` (at least 150 wide), which drops under them only when they cannot share a line. The reply pane has no close button of its own.

**Floating cards.** One `FloatingCard` modifier **new**: `raised`, `Radius.box`, 16 padding, `.floating`. Width 344 for event cards and forms (the form's four detail chips need 312 inside), 290 for snooze. A card never covers the day header row of the calendar; it is placed beside its block and nudged below that row.

**Action rows.** `Flow` with `Space.s` between items and lines. Order: primary, accent words, quiet words, then a `Spacer` and the destructive one at the trailing end; a text button after another control sits at least `Space.l` from it, so hover fills do not touch. A card's footer is designed to fit on one line; if it cannot, take an action out to a link line, never wrap the footer.

**Text that does not fit.** Titles and subjects wrap (up to 3 lines in a card). Names in rows are one line, cut at the tail. Addresses and file names are cut in the middle. Button labels are never cut: the toolbar drops to icons instead. Event blocks: in Week and 3 days a block shows its title and time; the place shows in Day, the card and the tooltip. A run of overlapping events whose starts are all 30 minutes or more apart cascades (16 pt step for each event it lies over, the later start on top with a 1 pt `paper` edge, the first at full width). A run with any two starting closer stays side by side at 56 or more, all of it. Month lines are a dot and the title.

### The event form

The card the owner photographed, redesigned so the three kinds of thing (when, where it goes, extras) are three groups and every blank looks like a control. One container for both the form and the read-only card.

- `FloatingCard`, 344 wide, 16 padding. Rows inside a group are `Space.s` apart; groups are `Space.l` apart.
- Title: `LineField` in `.title` semibold, the largest thing in the card, wraps to 3 lines, never cut. Empty, it shows "New event" in regular `secondary` (lighter than typed words). No line at rest, a hairline under the pointer, the `accent` line only while it has the keyboard. An opened event shows its title. The read-only card shows the same title as text.
- When it is, `Space.m` under the title:
  1. One row of wells: the day (`FilledWord`, opens a month), then start and end (`FilledField`, tabular digits) sharing the rest of the width, with a `secondary` `arrow.right` at `IconSize.inline` between them for "to". All day: the times go and the last day takes their room in the same row, so the card keeps its height and the first day does not move.
  2. A new event's length: `Segmented` 30 min, 1 h, 2 h, All day. A length no preset says picks none and is said in note `secondary` words at the row's trailing end ("15 min", "1 h 30 min"); a preset or all day is not said again. Picking a length turns All day off. An opened event has no length row: its times say its length, and All day is one of its switches.
  3. Calendar: `Dropdown` the card's width, its dot, the name and ", just you" in `secondary`. With nothing to choose (an opened event, one calendar to write to) the same words, body size, without a box.
- A hairline rule, `Space.l` above and below, then the extras:
  4. Each added detail as its own row (`LineField` or `MenuWord`) with its 52 pt label in note `secondary` ("At", "Notes", "Repeats", "Alert") and a 28 `xmark` `IconButton` at the trailing end shown on hover or focus.
  5. One row of `Chip(.detail)` for the details not yet added: Place, Notes, Repeat (new events only), Alert. A chip leaves the row when its detail is added; with none left the row goes.
  6. One row of `SwitchToggle`: Meet link and Show as free for a new event; All day and Show as free for an opened one.
- A link row when there is one, `Space.m` above: `TextButton(.accent, leaves: true)` "Join call", "Open in Google Calendar", and "From an email: subject" (that one stays in the app, so no arrow).
- Footer, `Space.l` above: `.primary` (Add for a new event; Done when nothing changed; Save once something has), then `.quiet` (Cancel when nothing typed would be lost, Discard when it would), then a `Spacer`, then `.destructive` Delete ("Delete this one" for a repeating event). Delete is never a filled button. No key hint beside Add: as with every primary, the key is in its tooltip.
- The read-only card (guests or a view-only calendar) has the rows as plain text and no note line: the Google Calendar link reads 'Change in Google Calendar' when it has guests, with why in its tooltip, and 'Open in Google Calendar' when the calendar is view only. With no Google Calendar link, one note `secondary` line says why instead. It has the link row, and a footer only when the call can be joined: Join as the one `.primary`.

## Home

The screen the app opens on (unless launched with `--calendar`, `--tasks` or `--open-first`; what was on show at quit never decides). First in the title-bar switch, "Home", ⌘0; also Mail > Show Home and "Show home" in the command bar. It keeps the layout of a reference the owner picked (one panel, three columns, a huge date, one stack of cards, quiet lists at the side, a lot of air) and leaves out what made it read as generated: no gradient, no glow, no uppercase labels, no pill that repeats a fact. Pictures: `docs/pictures/home-*.png`.

- **Panel.** One rounded panel (`ink.radius.sheet`, the sheet's edge and shadows) under the title-bar switch, `HomeSpace.panel` 40 inside, in **one deep colour** from the theme, fading from the top leading corner to a deeper shade of the same hue at the bottom trailing one (about half the lightness; never a second colour, no blobs, no glow): Classic a deep ink navy on its accent's hue, Bento its slate-violet ink, Graphite its charcoal panel a step lighter than the window, Amber Glass a warm umber. A picked accent replaces it with that accent taken deep: lightness stepped down until quiet white words clear 4.6:1, hue and saturation kept; any theme's colour goes deeper the same way if a card word would otherwise fall under 4.5:1. No gradient, no second colour, no blur. The owner's own picture (Settings, Home picture…) is the one exception: blurred 6, multiplied by 0.6 grey first, then a flat veil of the same colour only as strong as the words need over its 97th-percentile brightness, so as much of the picture shows as can. Everything on the panel is white (`HomeLook.loud` 1) or quiet white (`HomeLook.quiet` 0.8). No weather: it would need a location and an outside service. When the person has not picked a Home picture and "Use my desktop wallpaper" is on (the default), the panel lies on the Mac's desktop picture instead: the wallpaper file macOS reports, or an Aerial's still (the half for the current appearance), softly blurred, darkened and under a plain black veil only as strong as the words need, so it keeps its own colours. The theme's fade is what shows when there is no picture to read.
- **Type.** The app's own scale and the theme's face throughout; the only sizes outside it are the two figures, `HomeType.date` 64 heavy (44 when narrow) and `HomeType.figure` 36 heavy. Labels are the section-header style: note, semibold, sentence case, quiet white ("Today", "Needs you", "Calendar today", "Projects", "To do today", "Just for reading"). Card titles body medium, card meta note; list titles note, list meta and pill words `.small` (Home's meta lines join the time grid as the places `.small` is used).
- **Columns.** 22%, 50% and the rest, split by 0.5 white hairlines at 0.2, 20 each side of a hairline.
- **Left.** "Today"; the month and day in two tight lines; "Thursday, 2026" in quiet white; one sentence that sums the day, each clause only when true ("3 people need you. 2 events left today. 14 steps can start."; "Nothing needs you." when all are clear). **The count of people is said here and only here**: the middle column's heading has no count pill, and the cards show them. Anchored to the bottom, three lines that each say something new: running, "On now, ends" / "3 pm" / the title; coming, "Next" / "4 pm" / the title; nothing left, "Today" / "Clear" / "Nothing more on." The title is plain white body text, not a pill. The block opens the calendar on today.
- **Middle, Needs you.** One card per email that needs him and is not answered, in the list's order, at most 6, then a quiet "2 more" that opens Mail. A card: `ink.raised` at 0.88 in light, plain white at 0.1 in dark (so it still reads as a card on a dark panel), no material, no glow, `ink.radius.card`, at least 58 tall, `HomeSpace.cardGap` 9 apart; a 2 by 24 bar in the account's dot colour; the ask (else the subject) in `primary`; "Nadia · Freelance · 2:02 pm" in `secondary`; at the trailing end a pill only for a fact nothing else on the card says: the deadline ("Due Fri", pale `selection` with `primary` words), filled `accent` with `onAccent` when due today ("Due today") or late ("Late"); else "Reply drafted" (pale); else none. Pills are `Radius.compact` rounded rectangles with sentence-case words. Clicking opens that email in Mail. With nothing waiting: "Nobody is waiting on you." and up to three "Just for reading" rows, each named by **who wrote it, with the subject and time under it, never an ask** (mail marked as handled lands here too and must not read as a job).
- **Right.** Two quiet lists on the panel, with one mark language. "Calendar today" reads as a schedule: the time in a fixed 52-wide leading column ("4 pm", "now" for the one running, "All day"), the title, "Until 5:30 pm" under it; at most 5; "Nothing on today."; a click opens that event on today. "Projects": a filled 6 pt square in the project's colour, the step being done now (else the first that can start), "Robot arm · Doing now", "· Can start" or "· 2 can start"; at most 5; a click opens the project. Then, when the column has room, "To do today": the app's hollow to-do circle, the title, "Due today" or "Due 5 pm"; a click opens Tasks and never ticks it. Reading rows lead with a square in the account's colour. Hairlines between items; no fading.
- **Keys.** J, K and the arrows pick a card (a 2 pt white ring), Return opens it, Esc lets go of the pick and then goes to Mail, ⌘K, ⌘R (mail, calendar and projects), ⌘Z, ?. No letter that acts on mail does anything on Home. Tab reaches every card, row and the next-event block (with keyboard navigation on); VoiceOver reads the columns in order, each with its headings.
- **Time and contrast.** Home reads the time through the calendar's minute tick, so the bottom block, the schedule, the counts and the date move on their own. Keyboard focus is a white `Stroke.ring`, since the accent may not read on the panel.
- **Narrow** (under 760): the three stack (the date at 44) and the whole thing scrolls.
- **Live.** Home reads the models (`AppModel.homeContent`, built by the pure `HomeContent.make`): the Needs you rows, today's events, the projects (read while Home is on show, as on Tasks) and today's to-dos. No network call of its own, and nothing is written except the Home picture.
- **Themes.** `HomeContrast` holds every Home word (white and quiet white on the panel, card words, both pills) to 4.5:1 in every theme, light and dark, with and without Increase Contrast, with seven picked accents, and over pure white, black and grey pictures; and holds the panel to one colour that keeps the theme's (or the pick's) hue.

## Words

Sentence case. No exclamation marks, no em dashes, no "Oops". An ellipsis only on a busy label ("Adding…") or a menu item that opens another choice ("Pick a time…"). Every action label lives in one `Verb` enum **new** in `Labels.swift`, so tests pin them.

| Job | Words |
|---|---|
| Write a new one | New email, New event |
| Answer | Reply, Forward, Send |
| AI writes from his note | Draft it, busy "Drafting…" (Write is only him typing) |
| AI changes the reply in the box | accent words Shorter, More formal, Friendlier; blank "or say what to change" with Change it, busy "Changing…"; toast "Reply changed" with Undo |
| A reply waiting on an email | card heading "Draft reply, saying approve it" (written ahead: what it was written to say is in `primary`, because the app chose it) or Your draft (left earlier); Send, Edit, Discard draft; row mark (pencil line), row tooltip 'Reply drafted' |
| A waiting reply that needs a look first | in `amber`, and the card offers no Send: "A newer message arrived after you wrote this. Open it to check it still fits." or "This may have sent. Check Sent before sending it again." |
| A send that did not finish | refused: "Not sent: <why>". Held back: "Nadia wrote again on this thread. Read it, then send." No clear answer: never "Not sent"; "This may have sent. Check Sent before sending it again." with a quiet Send anyway, and Send off until then |
| Out of the inbox and back | Archive, Move to inbox (never Unarchive), Archive all |
| Later | Snooze, Wake now |
| Marks | Star, Remove star, Mark as unread, Mark as read |
| Out of Needs you by hand (not archived, nothing sent to the mailbox) | Mark as handled (key H, tooltip "Mark as handled, H"), Mark as not handled; toast "Marked Nadia's email as handled" with Undo, and "Nadia's email needs you again". Never "Done" or "Mark done": those are the event form's and the Woozy Todo task's |
| Woozy Todo | Add task, toast "Task added", row mark (list; a filled check circle once done), row tooltip 'In Woozy Todo' |
| Today's tasks from Woozy Todo | heading Tasks, field "Add a task", toast "Done: title" with Undo, empty "Nothing left for today." |
| Calendar from mail | Add to calendar (every place), toast "Added to Personal"; Change in Google Calendar on an event he cannot change here |
| Event form | Add, Save, Done, Cancel, Discard, Delete |
| After a mistake | Undo, Try again |
| Close something | Close; a draft with words: Discard draft |
| Headings | short nouns: Needs you, Just for reading, In your mail, Calendars |

Toasts say what happened and to what, in under 60 characters: "Archived Nadia's email", "Added to Freelance". Errors say what failed and what to do: "Couldn't reach Google Calendar. You're offline."

## States

Never an empty area while something is on its way.

| State | What shows |
|---|---|
| Loading, with something already loaded | The old rows or events stay at full strength; a `ProgressDot` beside the active tab, filter or sheet title. |
| Loading, nothing yet | `EmptyState(title:detail:action:)` **new** at the top of the list, not centred: note `secondary` "Getting starred mail" with a `ProgressDot`. Rows replace it as the first batch lands; later batches append below and never move rows above them. |
| Empty | `EmptyState`, note `secondary`, at the text edge, with one `TextButton(.accent)` for the next move when there is one ("New event", "Next: Tue 1 Dec, Fernhill site walk"). |
| Failed | One `Banner` **new** (an `InfoCard` with a `red` dot, up to 2 lines, Try again) at the top of the column it belongs to, shown once, never in two columns. If older data is on show, the banner says so: "Couldn't refresh Sent. Showing what was loaded at 2:02 pm." |
| Offline | `Banner` with an `amber` dot: "Offline. Showing mail from 2:02 pm." It retries when the network comes back and goes away on its own. |
| A click that writes | The change is drawn at once, then confirmed; a failure puts it back and says so in a toast with a way back to it. |

A surface is never faded while it loads. Past and declined events fade their fill, never their words.

## Motion

- Hover fills, focus rings and colour: ease out, 120 ms. Press: 80 ms, buttons scale to 0.96.
- Appearing (a row, a banner, a busy label, a floating card or toast): fade plus a 4 pt rise on `Moves.spring` (0.26, no bounce). Leaving: fade only, 120 ms. A row leaving a list: its neighbours close the gap on one spring.
- The only loops: `ProgressDot` breathing, the send countdown ring, and the Tasks tree's step in progress: every 2 s a `Stroke.ring` accent ring leaves its marker and grows 10 pt past it on each side (its frame grows, so the line stays thin) as it fades from 0.6, and the step's raised card (or its stage) takes an accent edge at 0.45 that fades by mid-beat. None of them runs under Reduce Motion or in a still, and the tree's stops while the app is in the background.
- Never animated: the first draw of a screen, text size, rows already on screen when a batch lands below them, a grid while it fetches, anything that bounces. Under Reduce Motion everything is opacity only, 120 ms.

## Themes

Everything above describes **Classic**, the default theme. Its rules are the app's rules; other themes are other looks for the same app, chosen in Settings (⌘,), View > Theme or the command bar, and built as described in [THEMES.md](THEMES.md).

One **accent colour** may also be picked with the Mac's colour wheel (Settings, under the theme tiles, or "Accent colour…" in the command bar). It is one colour for every theme, kept as hex in the app's defaults, and "Use the theme's colour" goes back. It replaces the theme's accent only after it is made readable: see "A picked accent" in THEMES.md. Red, amber and green never change with it.

What a theme may change: every colour role in `MailInk` (including `sidebar`, `paper`, `selection`, `hover`, `card`, `accentText` and the eight dots), the window's ground (flat or a wash of colours from the corners), see-through glass sheets, the `RadiusScale`, the shadows under sheets, objects, floating cards and modals, the type face (family, title tracking, the weight of bold headings), the toast's own colours, and whether it is always dark.

A **style theme** (Noir) changes how things are drawn as well, through `ThemeStyle`: type roles (display, label and body, each with its own weight, size, letter case, tracking and leading), lines instead of fills for controls, a dot for the primary action, ruled cards and rows, the open row as an inverted block, an ink focus outline, the icon weight, underlined ink links, pictures in grey with grain, marks in ink, and Home on the theme's own ground. Letter case is only drawn (`.textCase` inside `.type`), so the words themselves, VoiceOver, search and copy keep them as written. Every hook's default is Classic's.

What a theme may never change: layout (gaps, paddings, the sheet gap, pane widths, which panes show; a style theme's larger display type is the one size change), words, behaviour, keys, motion, hit targets (never smaller), or which control does which job. The roles keep their meaning in every theme: `accent` still means "do the thing" and focus, `red` faults, `amber` soon and the star, `green` done; the dots keep their slots so a project keeps its colour. Body text clears 4.5:1 on every ground in light, dark and Increase Contrast, and Increase Contrast flattens the ground, makes glass solid and firms every edge.
