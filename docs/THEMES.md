<!-- How Woozy Mail's themes work and how to add one: the one file, the checklist and the tests that hold it. -->
# Themes

A theme is one look for the whole app. It changes colours, the window's ground, corner radii, shadows and the type face. It never changes layout, words or behaviour (see the Themes section of [DESIGN.md](DESIGN.md)).

## How it fits together

- `Theme` (`Sources/WoozyMail/Theme.swift`) is a value: an `id` kept in the app's defaults, a `name` for Settings, the View menu and the command bar, a one-line `summary`, an optional `ThemeFont`, `alwaysDark`, and `makeInk(dark, increaseContrast, face) -> MailInk`.
- `MailInk` (`Ink.swift`) is everything a view reads: the colour roles, `ground`, `radius`, `sheet` (edge, shadows, optional glass), `objectShadows`, `floatingShadows`, `modalShadows`, `face` and `toast`. Views never write a colour, radius, shadow or font; they read `ink`.
- `Inked` turns the chosen theme id (`\.theme` in the environment, set from `AppModel.themeID`) into the ink for the current appearance and Increase Contrast. `.type(_:_:)` draws text in `ink.face`; `ink.font(_:_:)` gives a `Font` for a view that needs one; `ink.face.nsFont(size:weight:)` measures text for layout in the same face.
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

- [ ] Light, dark and Increase Contrast all given. A theme that is only dark says `alwaysDark: true` (the window, menus and the Mac's own controls follow).
- [ ] Exactly eight dots, in Classic's slot order (blue, purple, teal, indigo, slate, mauve, magenta, cyan) or that order's nearest hues, with no red, amber or green: a project's dot is FNV-1a of its name modulo 8, the same in Woozy Todo.
- [ ] `accent` is for fills, marks and focus; `accentText` for words. Words on `accent` use `onAccent` at 4.5:1 or more.
- [ ] `primary`, `secondary`, `accentText`, `red` and `amber` clear **4.5:1** on the ground (its base and each wash stop), `paper`, `raised`, a `card` on paper, and glass over the lightest and darkest ground under it. `primary` and `secondary` clear it on `selection` and on a card on the ground. The test says which pair failed and by how much.
- [ ] Increase Contrast flattens a wash, makes glass solid (`glass: nil`), gives edges a visible grey at `hairline` 1, and never weakens a rule or the notes.
- [ ] Shadows that use `inset` (a CSS negative spread) are drawn from a black shape behind the card, so only use them under opaque cards, never under glass.
- [ ] A font that isn't on every Mac: a `ThemeFont` with the family names to look for, the fallback design and one plain sentence on how to get it (Settings shows it while it's missing). Never commit font files.
- [ ] Layout, words and behaviour unchanged. Classic's pictures don't move: `--snapshot` before and after, then compare the files.

## The contrast test

`Contrast.pairs(ink)` lists every text-on-ground pair for an ink; `Contrast.ratio` is the WCAG 2 formula, laying see-through colours over what is under them first. `ThemeTests.everyThemesWordsClearFourAndAHalfToOneOnEveryGround` runs it for every theme in light, dark and both with Increase Contrast.

## The themes today

| Theme | Ground | Sheets | Accent | Type |
|---|---|---|---|---|
| Classic (default) | flat grey | white, hairline, a hair of shadow | blue | system |
| Bento | four-corner pastel wash (lavender-blue, peach, cream, lilac) | white floating cards, radius 24, large diffuse layered shadow; lilac in-flow cards; dark toast | green (`#2B7553`, words `#24704D`) | Satoshi when installed, else system; semibold titles, tighter tracking |
| Graphite | flat charcoal, always dark | lighter charcoal panels, radius 12, hairlines | soft blue, used sparingly | system, semibold titles |
| Amber Glass | apricot-to-cream wash (deep amber-black in dark) | frosted cream glass, radius 20, faint white edge, very soft warm shadow | orange, with dark brown words on it | system, semibold titles |

Bento's in-flow cards (the brief, the waiting reply, notes) take its lilac tint, the source's colour for messages. Calendar colours are the person's own and stay as they are in every theme.

Satoshi is from Fontshare (Indian Type Foundry) under the ITF Free Font License. The app never ships it: it is used only when the person has installed it.
