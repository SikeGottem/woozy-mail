<!-- How Woozy Mail's themes work and how to add one: the one file, the checklist and the tests that hold it. -->
# Themes

A theme is one look for the whole app. It changes colours, the window's ground, corner radii, shadows and the type face. It never changes layout, words or behaviour (see the Themes section of [DESIGN.md](DESIGN.md)).

## How it fits together

- `Theme` (`Sources/WoozyMail/Theme.swift`) is a value: an `id` kept in the app's defaults, a `name` for Settings, the View menu and the command bar, a one-line `summary`, an optional `ThemeFont`, `alwaysDark`, and `makeInk(dark, increaseContrast, face) -> MailInk`.
- `MailInk` (`Ink.swift`) is everything a view reads: the colour roles, `ground`, `radius`, `sheet` (edge, shadows, optional glass), `objectShadows`, `floatingShadows`, `modalShadows`, `face` and `toast`. Views never write a colour, radius, shadow or font; they read `ink`.
- `Inked` turns the chosen theme id (`\.theme` in the environment, set from `AppModel.themeID`) into the ink for the current appearance and Increase Contrast, then lays Settings' Look over it (`\.look`, from `Preferences.look`): Appearance and Increase contrast are chosen before the ink is made, and `MailInk.wearing` puts in another face (for every role), scales every size (`TypeFace.sizeScale`, in `font` and `nsFont` alike) and swaps the radii. A theme that is always dark keeps dark, and one with `squareShapes` keeps its corners (`MailInk.fixes`); the standard Look returns the ink untouched. `.type(_:_:)` draws text in `ink.face`; `ink.font(_:_:)` gives a `Font` for a view that needs one; `ink.face.nsFont(size:weight:)` measures text for layout in the same face.
- `GroundFill` draws the ground. `GroundFill(patch: true)` and `SheetFill` are for strips that cover what scrolls under them: they draw the same wash (and glass) lined up with the window, so the strip doesn't show as a band.
- `AppModel.setTheme(_:)` wears a theme at once and keeps it under `theme` in the app's defaults. The demo, tests and pictures have no defaults and wear Classic unless a stage case sets `theme:`.

## Adding a theme

1. Make **one file**, `Sources/WoozyMail/<Name>Theme.swift`, starting with a one-line comment saying what it is. In it, one `static let` on `Theme` and the function that builds its ink:

   ```swift
   extension Theme {
       static let harbour = Theme(id: "harbour", name: "Harbour", summary: "One short line for Settings.", font: nil) { dark, ic, _ in
           MailInk.harbour(dark: dark, increaseContrast: ic)
       }
   }
   ```

   Start from `MailInk(...)` with every colour role, then set `accentText`, `sidebar`, `paper`, `selection`, `hover`, `card`, `ground`, `radius`, `sheet`, the three shadow lists, `face` and (if it wants its own) `toast`. `BentoTheme.swift`, `GraphiteTheme.swift` and `AmberGlassTheme.swift` are worked examples. `Color.hex(0xRRGGBB, alpha)` writes hex tokens.
2. **Register it**: add it to `Theme.all` in `Theme.swift`. Settings, View > Theme and the command bar pick it up from there.
3. **Pictures**: `themedCases` in `Snapshot.swift` stages Settings and about twenty key screens in every theme that isn't Classic, named `<id>-<case>`. Run `WOOZY_MAIL_SNAPSHOT_ONLY='<id>-*' .build/debug/WoozyMail --liveshot <dir>` and read every picture in light and dark. `WOOZY_MAIL_THEME=<id>` stages every case in that theme.
4. **Tests**: `swift test --filter ThemeTests`. Nothing to add for a plain theme: the registry, dot count and contrast tests run over `Theme.all`.

## Checklist

- [ ] Light, dark and Increase Contrast all given. A theme that is only dark says `alwaysDark: true` (the window, menus and the Mac's own controls follow, and Settings' Appearance row shows it as the theme's).
- [ ] Look at it with Settings' Look on: `WOOZY_MAIL_LOOK=larger` and `WOOZY_MAIL_LOOK=serif,square` over its pictures. Nothing clips or overlaps at Larger; a theme with `squareShapes` keeps its own corners.
- [ ] Exactly eight dots, in Classic's slot order (blue, purple, teal, indigo, slate, mauve, magenta, cyan) or that order's nearest hues, with no red, amber or green: a project's dot is FNV-1a of its name modulo 8, the same in Woozy Todo.
- [ ] `accent` is for fills, marks and focus; `accentText` for words. Words on `accent` use `onAccent` at 4.5:1 or more. Never hard-code a colour where the accent goes: a picked accent replaces all three.
- [ ] `primary`, `secondary`, `accentText`, `red` and `amber` clear **4.5:1** on the ground (its base and each wash stop), `paper`, `raised`, a `card` on paper, and glass over the lightest and darkest ground under it. `primary` and `secondary` clear it on `selection` and on a card on the ground. The test says which pair failed and by how much.
- [ ] Increase Contrast flattens a wash, makes glass solid (`glass: nil`), gives edges a visible grey at `hairline` 1, and never weakens a rule or the notes.
- [ ] Shadows that use `inset` (a CSS negative spread) are drawn from a black shape behind the card, so only use them under opaque cards, never under glass.
- [ ] A font that isn't on every Mac: a `ThemeFont` with the family names to look for, the fallback design and one plain sentence on how to get it (Settings shows it while it's missing). Never commit font files.
- [ ] Layout, words and behaviour unchanged. Classic's pictures don't move: `--snapshot` before and after, then compare the files.

## A picked accent

Settings has an Accent colour row under the theme tiles: the Mac's colour wheel (no opacity), worn live as it moves, and "Use the theme's colour" while one is picked. The command bar's "Accent colour…" opens Settings at that row. The pick is **global**, one colour on whichever theme is on, kept as `#RRGGBB` under `accent` in the app's defaults (the demo, tests and pictures keep nothing; a stage case sets `accent:`, or `WOOZY_MAIL_ACCENT=#RRGGBB` sets it for every case). The theme tiles preview it.

`AccentColour.derive` (`AccentColour.swift`) is a pure function from the picked colour and the surfaces of the current ink (paper, raised, a card on paper and on the ground, the ground's base and wash stops, glass over each) to four colours. Only lightness moves; hue and saturation are kept, and nothing moves that already passes:

- **Fill** (`accent`: filled buttons, switches, focus, today, the unread dot, tints): moved darker on light surfaces or lighter on dark ones until it is 3:1 against every surface (4.5:1 under Increase Contrast) and black or white reads on it at 4.5:1.
- **Ink on the fill** (`onAccent`, and a switch's knob when on): black or white, whichever is higher.
- **Words** (`accentText`): moved the same way until 4.5:1 on every surface (7:1 under Increase Contrast).
- **The toast's doing-word**, for a theme with its own dark toast: lightened until it reads on the toast at the words floor.

Light and dark each get their own variant from the one pick. Red, amber and green stay; a pick close to red or amber is allowed and nothing is said. `AccentColourTests` holds pure yellow, near-white, near-black, mid grey, saturated red, hot pink, lime, deep purple and each theme's own accent to these floors on every theme, appearance and Increase Contrast, and runs the whole contrast suite with each.

A theme needs nothing extra for this: it works from the ink the theme builds.

## What a style theme can change

A colour theme only fills in colours, the ground, glass, radii, shadows and the face. A **style theme** also sets `ink.style` (`ThemeStyle`, in `ThemeStyle.swift`) to change how things are drawn. Every field's default is Classic's, so a theme that leaves `style` alone draws exactly as Classic does (Bento, Graphite and Amber Glass do: every `--snapshot` picture of them and of Classic is byte for byte the same as `main`'s, except Settings, which gains a tile for each new theme).

| Hook | What it changes | Classic | Noir |
|---|---|---|---|
| `display`, `label`, `body` (`RoleType`: `weight`, `scale`, `uppercase`, `tracking` in ems, `lineSpacing`) | Type per role. `.type(style, weight, role:)` applies all of it in one place; titles are display, a call site names `.label` for section headers, tabs, chips, switch and button words and field labels; the rest is body. Capitals are drawn with `.textCase`, so strings, VoiceOver, search and copy keep the words as written | all as the call site asks | display Light ×1.25 capitals −0.02em; label Regular capitals +0.02em; body as written |
| `controls` (`filled` / `lined`) | Segmented switches (track and thumb, or plain words with the picked one underlined), wells and boxes (a fill or box, or a bottom rule; a box of many lines stays an outline), detail and file chips (fill or outline), switches (capsule, or a thin outlined track with a square knob), the toolbar group (glass or an outline), the close button's glass disc | filled | lined |
| `primary` (`filled` / `dot`) | The one primary action: a filled rectangle, or a solid accent dot the control's height with the button's glyph inside it (an arrow when it has none) and its words beside it in ink. Compact primaries (Send in a card, Add) stay filled | filled | dot |
| `cards` (`filled` / `ruled`) | In-flow cards (brief, banners, notes, Home's cards and pills): a fill, or the area between two hairlines; a draft that must read as a box gets a 1 pt outline. Event blocks keep the calendar's colour only as a 2 pt leading rule (`eventFill`, `eventRules`) | filled | ruled |
| `rowRules` | A full-width hairline under each mail row | off | on |
| `selection` (`wash` / `inverted` / `bar`) | The open row (`rowSurface`) and a picked choice chip: the raised object, an ink block with the words inverted, or a leading bar. The keyboard's row is a 1 pt outline when inverted | wash | inverted |
| `focus` (`ring` / `outline`) | Keyboard focus: an accent ring 2 pt outside, or a 1 pt ink outline | ring | outline |
| `iconWeight` | Every SF Symbol drawn through `.icon` at this weight | as asked | Light |
| `links` (`accent` / `underlinedInk`) | Text buttons, links in mail, tabs' and segments' marks (`choiceMark`), a "make new" glyph (`accentGlyph`), focused field lines | accent | underlined ink |
| `greyscale`, `grain` | Pictures the app draws itself (Home's picture, project icons) in greys; a static film grain over Home's picture, never under Increase Contrast or Reduce Transparency | off, 0 | on, 0.07 |
| `dots` (`hues` / `ink`) | Account, project and list dots: hued circles, or squares in the theme's eight tones; done marks (`doneMark`) in ink instead of green. Calendar colours are the person's data and keep one hint | hues | ink |
| `homePanel` (`deepColour` / `ground`) | Home: one deep colour from the theme, or the theme's own ground with its ink (a picture lies under a veil of the ground's colour) | deep colour | ground |
| `serifRoles` (a set of roles) | Roles drawn in the system serif (New York) whatever the theme's face, also for Home's figures in the display role (Editorial: label, for its small capitals) | none | none |
| `smallCapsLabels` | The label role drawn in small capitals by the font (lowercase letters as small caps); the string is untouched (Editorial: on) | off | off |
| `headRule` | A rule this thick, in ink, above every `SectionHeader`, like a masthead (Editorial: 2, 3 under Increase Contrast) | 0 | 0 |
| `homeSpot` | Home's deep panel is the theme's own accent taken only as deep as white words need, flat with no fade (no theme today) | off | off |
| `halftone` | A static halftone dot screen multiplied over Home's picture at this strength; never under Increase Contrast or Reduce Transparency (Editorial: 0.16) | 0 | 0 |
| `duotone` | Pictures the app draws itself printed in two inks on the paper (`DuotonePicture`): `accent` over the midtones, `primary` over the shadows, multiplied as an overprint on a light paper. Takes the place of `greyscale`; Riso uses it | off | off |
| `knockout` | With `selection: .inverted`, the open row's words are knocked out to the paper's colour on a solid block of `primary` (`Knockout`) instead of inverted greys; the contrast test checks paper on the block. Riso uses it | off | off |
| `SheetLook.edgeOnTop` | The sheet's edge is drawn over its contents too, so a toolbar or list strip covering the sheet never breaks the line. Riso uses it | off | off |
| `squareShapes` | Dots (in their own hues), a segmented switch's track and thumb, and a switch's track and knob drawn square instead of round; with a filled style whose `selection` inverts, the picked segment is an inverted block | off | off |
| `outline` (`width`, `colour`, or nil) | Boxes as blocks: buttons, filled chips, a picked choice, fields, wells, switch and segment tracks, the toolbar group, the close disc, in-flow and floating cards, the open row, event blocks, Home's cards and dots, edged at this weight in this colour; a sheet's edge is also drawn over its pane | nil (Classic's hairlines) | nil |
| `hardShadow` (`offset`, `colour`, or nil) | A solid block offset down and right with no blur under buttons, filled chips, boxes, in-flow cards, the toolbar group, the close disc and Home's cards (floating cards and sheets take a hard `ShadowLayer` from the ink) | nil (none) | nil |
| `flood` (`Flood`, or nil) | The panes on the window's ground (the list, the calendar's and projects' columns, and the mode switch's ink) printed as one solid flood of ink with paper grain, drawn by `floodPane()` at their call sites in `RootView` and in the theme tile. Inside, `ink.onFlood` is the ink: words knocked out of the flood, boxes a deeper pass of it, marks and the open row in the second ink. Its colours are fixed, so a picked accent never makes them unreadable; the contrast test checks every pair of `onFlood` too (named `flood: …`). Riso uses it | nil | nil |
| `openBlock` (`InkBlock`, or nil) | The open row as a solid block of one ink with every word and mark in it printed in one other colour (`PrintedBlock`), in place of `knockout`. Riso's flood sets it: orange with the overprint words | nil | nil |
| `eventInks` (`EventInks`, or nil) | Events printed in the theme's inks instead of a tint of their calendar's colour: blues a solid block of the first ink, purples and pinks of the second, greens and teals a screen of the first, reds, oranges and yellows a screen of the second; past, unanswered, maybe, free and declined events their ink's screen (`eventBlock`, `printing`). Calendar dots follow (`calendarMark`), and `eventFill` is 0. The contrast test checks words and notes on each print. Riso uses it | nil | nil |
| `blockSegments` | A switch's picked segment drawn as an inverted block whatever the shapes (as `squareShapes` does). Riso uses it | off | off |
| `flatTools` | The reading toolbar's group and the close disc drawn as a flat fill of `wash` instead of glass. Riso uses it | off | off |
| `columnRules` | A hairline column rule (`ColumnRule`) at each sheet's leading edge, so panes on a ground the same colour as the sheet read as columns of one page (Editorial) | off | off |
| `printedMarks` | Marks drawn square through `ink.mark` (`MarkShape`, a circle exactly as `Circle` when off): task ticks and their symbols, step markers, idea marks, today's date, the now-line's end, month dots, Home's to-do mark; a done tick is ink (`tickDone`) instead of green, and an event lifted for editing keeps no tint (`liftedFill`) (Editorial) | off | off |
| `loud` (`Loud`: `fills` with their hues, `plain`, `openRow`, `words`, `squareMarks`, or nil) | Loud blocks: an event's calendar colour lands on the palette fill nearest its hue (`loudFill`, `eventTint`), solid, standing on the hard shadow at a full share and lying flat below it (`eventStands`); its words printed in `words` (`loudWords`); its open ring and unanswered dash in `words` (`eventEdge`, `eventRingWidth`, `eventRules(dashed:)`). The open row (`rowSurface`), project tiles and board cards are `loudBlock`s; task ticks (`IconButton(tick:)`, `Tick`), step marks, dots (in their own colour), calendar keys and today are outlined squares; segmented tracks stand on the hard shadow (`mark`, `loudMarkEdge`); flow wires 3 pt, waiting ones in ink. `Contrast.loudPairs` holds `words` on every fill and every word colour on `openRow`. Neubrutal uses it | nil | nil |
| `TypeFace.mediumForRegular` | Regular text drawn and measured (`nsFont`) at medium, so a face set heavier never wraps differently from its measure. Neubrutal uses it | off | off |

Depth needs no hook of its own: a theme's `sheet`, `objectShadows`, `floatingShadows` and `modalShadows` can be empty (none), soft, or a hard offset (a `ShadowLayer` with radius 0). Radii may all be 0. The rules' weight is `hairline` and `rule`.

Rules for a style theme: layout, spacing rhythm, words and behaviour never change and no hit target shrinks (the display role's larger size is the one size change); never uppercase a string in a model or a view, only through `uppercase` on a role; keep red, amber and green meaning what they mean (Noir takes the colour nearly out of amber and green, but they stay colours with their words); and check every screen in light and dark with `WOOZY_MAIL_THEME=<id> --liveshot <dir>`.

## The contrast test

`Contrast.pairs(ink)` lists every text-on-ground pair for an ink; `Contrast.ratio` is the WCAG 2 formula, laying see-through colours over what is under them first. `ThemeTests.everyThemesWordsClearFourAndAHalfToOneOnEveryGround` runs it for every theme in light, dark and both with Increase Contrast.

## The themes today

| Theme | Ground | Sheets | Accent | Type |
|---|---|---|---|---|
| Classic (default) | flat grey | white, hairline, a hair of shadow | blue | system |
| Bento | four-corner pastel wash (lavender-blue, peach, cream, lilac) | frosted glass sheets the wash shows through (solid white under Increase Contrast), radius 24, a bright rim and one soft shadow; see-through lilac in-flow cards; dark toast | green (`#2B7553`, words `#24704D`) | Satoshi when installed, else system; semibold titles, tighter tracking |
| Graphite | flat charcoal, always dark | lighter charcoal panels, radius 12, hairlines | soft blue, used sparingly | system, semibold titles |
| Amber Glass | apricot-to-cream wash (deep amber-black in dark) | frosted cream glass, radius 20, faint white edge, very soft warm shadow | orange, with dark brown words on it | system, semibold titles |
| Noir (style theme) | pure black, or its white twin | no sheets as such: a hairline edge, no shadow, radius 0, rules instead of cards, the open row inverted | one red: the primary's dot, unread, today, now, late; everything else ink | Helvetica Neue: light giant capitals for titles, capitals for labels, sentence case for running text |
| Broadsheet (id `editorial`, style theme) | one continuous sheet of newsprint (`#F3EFE6`), or a near-black page (`#131210`) with ivory ink | no sheets as such: panes are columns of the one page, set off by hairline column rules; radius 0, no shadow anywhere; cards and events as ruled boxes (the calendar keeps a 2 pt leading rule), rules between rows, a heavy rule above each section; square printed marks (unread, ticks, step markers, today, the now-line's end); lined controls; Home on the page; pictures in grey under a halftone screen | none: the accent is the ink (a primary button is a solid block of ink, links are underlined ink); one red (`#B0151B`, `#FF8A7A` in dark) only for late and now; amber and green run thin | Charter on every word (system serif without it), bold headlines ×1.25 set tight, New York small-caps labels |
| Riso (style theme) | a two-colour risograph print: the list's, calendar's and projects' pane a solid grainy flood of blue (`#2337B4`) with cream words knocked out of it, on cream paper (a blue-black paper in dark, the flood a deeper blue); only the blue, a fluorescent orange (`#FF6C2F`) and their multiplied overprint (`#231721`) | cream sheets edged in a 1.5 pt blue line, no shadow anywhere, nearly square (radius 3 to 8); orange-screen cards, orange-screen wells and a flat toolbar instead of glass; the open row a flood of orange with overprint words (a solid blue block with paper words in the command bar); events as solid blue or orange blocks or flat screens of them (outlines in dark), calendar dots to match; picked segments solid blue blocks; blue toast; pictures a blue and orange duotone | orange fills and marks (unread, today, the primary, the open row) with overprint words; on the flood, peach words for doing-words; amber, red and green pulled toward the inks but kept apart | Avenir Next (rounded system font if missing): heavy titles, bold labels, regular running text |
| Terminal (style theme, always dark) | black | near-black panes edged with a dim green line, radius 0, no shadow; cards and events drawn as lines, not fills; the open row and picked segments inverted, square dots and switches | phosphor green with black words | Menlo throughout, bold titles and labels, every role scaled to 0.88–0.92 for the wider face |
| Neubrutal (style theme) | flat yellow, or near-black in dark | warm white blocks with a 2 pt ink outline and a hard offset shadow (black, or yellow in dark), radius 2 to 10; every box, control, card, board card, project tile and event a block. Loud blocks (`loud`): events in solid pink, coral, orange, lime, mint, cyan, blue or lilac by their calendar's hue with black words (flat on the page, without the shadow, when past, unanswered, free or declined; a dashed outline unanswered; a 4 pt ring open), the open row a lime block (deep magenta in dark), cyan cards (deep violet in dark), orange picks, a pink toast; ticks, step marks, dots and today as outlined squares; black 1.5 pt rules and 3 pt wires; links black and underlined; a white veil behind the command bar (black in dark) | lilac fill with black words | Avenir Next: heavy titles, demi bold labels, running text at medium (drawn and measured) |

Bento's in-flow cards (the brief, the waiting reply, notes) take its lilac tint, the source's colour for messages. Calendar colours are the person's own and stay as they are in every theme but Riso, which prints each calendar in the nearest of its two inks (a solid block or a screen), so calendars still tell apart.

Satoshi is from Fontshare (Indian Type Foundry) under the ITF Free Font License. The app never ships it: it is used only when the person has installed it.

## Colours of your own

Settings, Appearance has a section named after the theme worn: Background, Panels, Text and Accent, each a colour well with a way
back to the theme's own. The picks are kept per theme and per appearance (`ThemeColours.key`: `riso`, `riso.dark`) in the defaults
under `theme.colours`, and laid over the theme's ink by `MailInk.recoloured` (`ThemeColours.swift`), which `Theme.ink(colours:)` calls
before the accent is fitted.

- Panels set the sheets (`paper`, `surface`, `raised`, `card`) and decide whether the ink counts as dark.
- Text is kept as picked if it clears 4.5:1 on the panels, else moved in lightness until it does. Notes, rules, washes and the
  sheet's edge are rebuilt from it; red, amber, green and the dots are moved until they read.
- Background sets the ground. If the words would not read on it, it is moved in lightness until they do. In a theme with a flood
  (Riso) the background is the flood's ink, and the flood's own words, boxes and marks are refitted to it.
- Accent is this theme's own and beats the one picked for every theme.

`WOOZY_MAIL_COLOURS=<background>,<panels>,<text>,<accent>` (hex each, `-` to skip) pictures a theme in picked colours with `--liveshot`.
