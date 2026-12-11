<!-- Exhaustive, value-accurate design system and 20-theme specification for the Woozy Mail Windows port (Phase 2–5 engineering blueprint). -->
# Woozy Mail — Design System & 20 Themes Audit Specification (Windows Port)

> **Source of truth audited:** `docs/DESIGN.md`, `docs/THEMES.md`, `Sources/WoozyMail/Ink.swift`, `Sources/WoozyMail/Theme.swift`, `Sources/WoozyMail/ThemeStyle.swift`, `Sources/WoozyMail/AccentColour.swift`, `Sources/WoozyMail/ThemeColours.swift`, `Sources/WoozyMail/HomeLook.swift`, `Sources/WoozyMail/Preferences.swift`, `Sources/WoozyMail/AppModel+Theme.swift`, `Sources/WoozyMail/ThemePicker.swift`, `Sources/WoozyMail/Components.swift`, `Sources/WoozyMail/Controls.swift`, `Sources/WoozyMail/RootView.swift`, `Sources/WoozyMail/InboxView.swift`, `Sources/WoozyMail/NavRail.swift`, `Sources/WoozyMail/CalendarView.swift`, `Sources/WoozyMail/HomeView.swift`, `Sources/WoozyMail/ProjectTreeView.swift`, `Sources/WoozyMail/WebBody.swift`, all **20** `*Theme.swift` files, and test suites (`ThemeTests.swift`, `AccentColourTests.swift`, `StyleThemeTests.swift`, `NeubrutalThemeTests.swift`, `HomeTests.swift`).

---

## 1. Executive Summary & Architectural Invariants

Woozy Mail's entire visual surface flows through a single immutable value object: **`MailInk`** (`Sources/WoozyMail/Ink.swift:6-68`). Views never hardcode colours, radii, font sizes, strokes, or shadows; every screen reads `ink` and `ink.style`.

### 1.1 Exact Ink Resolution Pipeline

The Windows TypeScript theme engine MUST execute the exact 5-step pipeline from `Sources/WoozyMail/Theme.swift:77-92` and `Sources/WoozyMail/Ink.swift:436-448`:

1. **Resolve appearance & contrast inputs** (`Ink.swift:439-440`):
   - `requestedDark = look.appearance === "system" ? osDark : look.appearance === "dark"`
   - `effectiveDark = requestedDark || theme.alwaysDark`
   - `effectiveIC = forceIncreaseContrast || look.increaseContrast || osIncreaseContrast`
2. **Build base theme ink** (`Theme.swift:79-82`):
   - `ink = theme.makeInk(effectiveDark, effectiveIC, theme.face(installed))`
   - `ink.themeID = theme.id`; `ink.askedDark = effectiveDark`
   - Record `ownAccent = RGBA(ink.accent)`
3. **Apply per-theme custom colours (`ThemeColours`)** (`Theme.swift:84-89`, `ThemeColours.swift:60-160`):
   - Look up key `ThemeColours.key(theme.id, effectiveDark)` → `effectiveDark ? "${id}.dark" : id`.
   - If non-empty: `before = clone(ink)`; `ink = ink.recoloured(colours)`.
   - Determine final accent input: `effectiveAccent = parse(colours.accent) ?? globalAccent ?? (ink !== before ? rgbOnly(ownAccent) : null)`.
4. **Fit picked accent** (`Theme.swift:90`, `AccentColour.swift:130-139`):
   - If `effectiveAccent !== null`: `ink = ink.withAccent(effectiveAccent)`.
5. **Apply Settings Look overrides** (`Ink.swift:442`, `Theme.swift:277-398`):
   - `ink = ink.wearing(look)` (respecting `ink.fixes(part)` locks).

### 1.2 Core Design Invariants (Non-Negotiable Across All 20 Themes)

- **Layout, copy, behaviour, hit targets (`>= 28px`) and keyboard shortcuts NEVER change by theme** (`docs/DESIGN.md:266`). The only size change a style theme may apply is `RoleType.scale` (and `LookTextSize.scale`).
- **Letter case is visual-only** (`ThemeStyle.swift:17-18,208-226`): CSS `text-transform: uppercase` or `font-variant-caps: small-caps` only — underlying DOM strings, clipboard copy, search, and ARIA/screen-reader labels keep original sentence case (`StyleThemeTests.swift:89-104`).
- **Exactly 8 dots in Classic's slot order** (`ThemeTests.swift:40-50`): `[0: blue, 1: purple, 2: teal, 3: indigo, 4: slate, 5: mauve, 6: magenta, 7: cyan]` (or monotonic tones in monochrome themes). No red, amber, or green. Project dots use 64-bit FNV-1a modulo 8 (`Ink.swift:181-189`).
- **WCAG 2.1 contrast floor**: Every pair in `Contrast.pairs(ink)` (body, secondary, accentText, red, amber, onAccent, glass over every wash stop, inverted/knockout blocks, flood, event prints, loud blocks, toast) MUST clear **`>= 4.5:1`** across Light, Dark, Light+IC, Dark+IC, and all picked accents (`ThemeTests.swift:185-197`, `AccentColourTests.swift:44-70`).
- **Increase Contrast invariants** (`ThemeTests.swift:199-212`): `ic === true` MUST flatten any `.wash` ground to `.flat(sidebar)`, disable sheet glass (`glass = null`), never weaken `hairline`, `rule`, or `secondary`, and disable decorative `grain` and `halftone`.
- **HTML emails stay on a white card** (`WebBody.swift:7-34`): designed HTML emails always render on `#FFFFFF` inside `radius.card` with `ink.rule` border (`Stroke.edge(ink)`), even in dark mode.

### 1.3 Source-vs-Doc Discrepancies Found During Audit

Phase 2–5 engineers MUST follow **Swift source code**, not stale markdown tables:

| Discrepancy | Stale Doc | Actual Swift Source (Canonical) |
|---|---|---|
| Noir display tracking | `docs/THEMES.md:64` states `−0.02em` | `NoirTheme.swift:65` & `StyleThemeTests.swift:103`: **`+0.012em`** (`tracking: 0.012`) |
| Theme count in docs/comments | `docs/THEMES.md:107-118` lists 9 themes; `ThemePicker.swift:337` says "all 15 themes" | `Theme.swift:60-64`: **20 themes** (`10` colour-only + `10` style themes; `5` `alwaysDark`) |
| `terminal` category | Easy to assume `.retro` | `Theme.swift:51-57`: `terminal` is NOT in the `.retro` array; falls into `if alwaysDark { return .minimal }` (**Clean & Dark**) |
| `WashCache` radial fade stop | Easy to assume 0% → 100% | `Theme.swift:657`: `CGGradient` uses locations **`[0, 0.7]`** (fades completely to alpha 0 at **70%** of the ellipse semi-axes) |
| `MailInk.forToast` `isDark` flag | Easy to assume preserves theme darkness | `Ink.swift:149`: unconditionally sets `ink.isDark = true`, even on light toasts (Noir dark, Broadsheet dark, Terminal, Neubrutal, Blueprint dark, Swiss dark, Amber CRT) |
| `squareShapes` vs `radius: 0` | Easy to assume all 0-radius themes lock Corners | `Theme.swift:268`: `fixes(.corners)` checks `style.squareShapes`. `editorial`, `terminal`, `neubrutal`, `amber-crt` lock corners; `noir`, `blueprint`, `swiss` have radius 0 but `squareShapes = false` so `LookCorners` overrides them |

---

## 2. Complete Design Token Mapping

### 2.1 `MailInk` Field & CSS Custom Property Mapping (`Sources/WoozyMail/Ink.swift:6-172`)

Every `MailInk` token maps 1-to-1 to a CSS custom property on `:root` (or a scoped container for `.flood-pane`, `.toast-surface`, or `.printed-block`):

| Swift Property | Type | CSS Variable | Semantic Usage & Rules |
|---|---|---|---|
| `isDark` | `Bool` | `data-dark="true\|false"` | Active darkness (post-`recoloured`; `forToast` sets `true`). Governs edge selection (`rule` vs `rim`), dark Home cards, event base tint (`0.36` vs `0.20`). |
| `increaseContrast` | `Bool` | `data-ic="true\|false"` | Active Increase Contrast mode. Forces `hairline >= 1`, solidifies glass, flattens wash, adds `1px` `rule` edges to borderless fills. |
| `themeID` | `String` | `data-theme="<id>"` | Active theme id (`"classic"` default). |
| `askedDark` | `Bool` | *(TS state)* | Appearance requested before `ThemeColours.recoloured` (used as key for `ThemeColours`). |
| `primary` | `Color` | `--ink-primary` | Primary text, headings, active icons. Never use system foreground. |
| `secondary` | `Color` | `--ink-secondary` | Notes, labels, icons, times, quiet buttons, placeholders. On `wash` only at `>= 14px`. |
| `accent` | `Color` | `--ink-accent` | Primary fill, switches (on), focus ring, unread dot, today's number, tints. Never unread times or headings. |
| `accentText` | `Color` | `--ink-accent-text` | Clickable accent text buttons and links (`>= 4.5:1`; `7:1` when custom-derived under IC). |
| `onAccent` | `Color` | `--ink-on-accent` | Text/glyphs on `accent` fill (`>= 4.5:1`); switch knob when on. |
| `amber` | `Color` | `--ink-amber` | Due soon, calendar clashes, size warnings, starred email icon. |
| `red` | `Color` | `--ink-red` | Faults, "Late", Delete (destructive text button). |
| `green` | `Color` | `--ink-green` | Live status, done marks (overridden by `ink.doneMark` / `ink.tickDone` in monochrome/printed styles). |
| `surface` | `Color` | `--ink-surface` | Base surface fill (lightest sheet/card reference). |
| `sidebar` | `Color` | `--ink-sidebar` | Window ground base colour (step darker than `paper` in Classic). Over a wash, equals `ground.base`. |
| `paper` | `Color` | `--ink-paper` | Reading/calendar/tasks sheet fill, open row fill, BoxField fill, Segmented thumb fill. |
| `raised` | `Color` | `--ink-raised` | Elevated object/floating/modal card fill (event card, snooze menu, command bar, task row on email, toast). |
| `card` | `Color` | `--ink-card` | In-flow card fill (`InfoCard`, brief, banners, waiting reply). Often semi-transparent over glass sheets; `.clear` in ruled themes. |
| `wash` | `Color` | `--ink-wash` | Keyboard-marked row, Segmented track, `Well`/`FilledField`, detail & file chips, rest wells. |
| `hover` | `Color` | `--ink-hover` | Pointer hover fill on rows, text buttons, tabs, choice/add chips, toolbar buttons. |
| `selection` | `Color` | `--ink-selection` | Picked/toggled choice chip fill, off-state `SwitchToggle` track, `selection: .bar` open row fill, pale Home pill. |
| `buttonFill` | `Color` | `--ink-button-fill` | Icon button hover, file/detail chip hover, well hover, off-switch hover. |
| `rim` | `Color` | `--ink-rim` | `.object` / `.floating` / `.modal` edge in Light non-IC mode (in Dark or IC, `Elevated` switches to `--ink-rule`, `Ink.swift:403,408,412`). |
| `rule` | `Color` | `--ink-rule` | Hairline dividers, resting `BoxField`/`LineField` borders, Dark/IC elevated edges, ruled card borders. |
| `shadow` | `Color` | `--ink-shadow` | Base shadow pigment (black in most themes; tinted in Bento, Amber Glass, Matcha, Nordic, Sakura, Dusk, Parchment, Atelier; `#FFD23F` in dark Neubrutal). |
| `veil` | `Color` | `--ink-veil` | Backdrop scrim behind modals (Command bar, Settings, Key sheet). |
| `dots[0..7]` | `[Color]` | `--ink-dot-0` .. `--ink-dot-7` | 8 account & project dots: `0:blue, 1:purple, 2:teal, 3:indigo, 4:slate, 5:mauve, 6:magenta, 7:cyan`. |
| `hairline` | `CGFloat` | `--ink-hairline` | `0.5px` (most themes), `0.75px` (Riso, Blueprint, Synthwave), `1px` (Terminal, Swiss, Amber CRT, and all IC modes except Swiss IC `1.25px`, Neubrutal `1.5px`/IC `2px`). |
| `ground` | `Ground` | `--ink-ground-bg` | `.flat(color)` or `.wash(base, stops[])` rendered as multi-layer CSS `radial-gradient`. |
| `radius` | `RadiusScale` | `--radius-*` | 6-step radius scale (`compact`, `control`, `card`, `box`, `sheet`, `modal`). |
| `sheet` | `SheetLook` | `--sheet-*` | Sheet edge, edgeWidth, glass fill (`null` when solid), `edgeOnTop`, shadows. |
| `objectShadows` | `[ShadowLayer]` | `--shadow-object` | CSS `box-shadow` list for `.object` elevation. |
| `floatingShadows` | `[ShadowLayer]` | `--shadow-floating` | CSS `box-shadow` list for `.floating` elevation. |
| `modalShadows` | `[ShadowLayer]` | `--shadow-modal` | CSS `box-shadow` list for `.modal` elevation. |
| `face` | `TypeFace` | `--font-*` | Resolved font family/fallback stack, `titleTracking`, `boldWeight`, `mediumForRegular`, `sizeScale`. |
| `toast` | `ToastColours?` | `--toast-*` | Optional dedicated toast palette; `null` uses current `MailInk` unchanged. |
| `style` | `ThemeStyle` | `data-style-*` + vars | Structural drawing hooks (Section 3). |

#### Helper Functions on `MailInk` (`Ink.swift:136-189`)

- **`forToast`** (`Ink.swift:136-151`): When `toast != null`, returns a shallow copy with `primary = toast.text`, `secondary = withAlpha(toast.text, 0.8)`, `accent = toast.action`, `accentText = toast.action`, `red = toast.danger`, `green = toast.done`, `raised = toast.fill`, `rim = toast.edge`, `rule = toast.edge`, `hover = withAlpha(toast.text, 0.1)`, `isDark = true`.
- **`accountDot(account)`** (`Ink.swift:160`): `dots[((account.colorIndex % 8) + 8) % 8]`.
- **`projectDot(name)`** (`Ink.swift:163-189`): Returns `null` if trimmed `name` is empty or lowercased `name` is in catch-all set `["general", "misc", "miscellaneous", "other", "inbox", "none", "uncategorized", "uncategorised"]`. Otherwise 64-bit FNV-1a over UTF-8 bytes of `name.trim().toLowerCase()`:
  ```ts
  // BigInt 64-bit FNV-1a matching Ink.swift:183-188
  const FNV_OFFSET = 0xcbf29ce484222325n;
  const FNV_PRIME = 0x100000001b3n;
  const MASK_64 = 0xffffffffffffffffn;
  export function projectDotIndex(name: string | null | undefined): number | null {
    const trimmed = name?.trim();
    if (!trimmed) return null;
    const lower = trimmed.toLowerCase();
    if (["general","misc","miscellaneous","other","inbox","none","uncategorized","uncategorised"].includes(lower)) return null;
    let hash = FNV_OFFSET;
    for (const byte of new TextEncoder().encode(lower)) {
      hash ^= BigInt(byte);
      hash = (hash * FNV_PRIME) & MASK_64;
    }
    return Number(hash % 8n);
  }
  ```
- **`tone(deadlineTone)`** (`Ink.swift:165-171`): `.late` → `red`, `.soon` → `amber`, `.plain` → `secondary`.

---

### 2.2 Typography Scale (`TypeStyle`, `HomeType`, `TypeFace`)

#### `TypeStyle` (`Ink.swift:204-239`, `ThemeStyle.swift:158-181`)

| Token | Base Size (`px`) | Default `lineSpacing` (`px`) | Approx CSS `line-height` | Default `tracking` (`px`) | Default `ThemeStyle.Role` | Canonical Usage (`docs/DESIGN.md:30-39`) |
|---|---|---|---|---|---|---|
| `.title` | **22** | `2` | `calc(1em + 2px)` (~`1.27`) | `-0.2` (overridden by `face.titleTracking`) | `.display` | List date, sheet titles, email subject (`bold`), empty pane headline, card title (`semibold`). `.emailTitle` (26) was removed. |
| `.body` | **16** | `3` | `calc(1em + 3px)` (~`1.38`) | `0` | `.body` | Rows, email text, fields, regular (36px) buttons. |
| `.note` | **14** | `2` | `calc(1em + 2px)` (~`1.32`) | `0` | `.body` (`.label` when call site passes `role: .label`) | Notes, labels, section headers, chips, compact (28px) buttons, times. |
| `.small` | **12** | `1` | `calc(1em + 1px)` (~`1.25`) | `0` | `.body` | Time grid, month cells, day strip (event titles `medium`, all-day chips, hour labels), Home meta lines & pills. |
| `.tiny` | **11** | `1` | `calc(1em + 1px)` (~`1.25`) | `0` | `.body` (`.label` on `NavRail` titles) | Time grid event time/place line, mini month weekday letters, `NavRail` tile labels. |

- **Effective size calculation** (`ThemeStyle.swift:167`, `Theme.swift:153`):
  `fontSizePx = style.size * roleType.scale * ink.face.sizeScale`
- **Effective tracking calculation** (`ThemeStyle.swift:170-174`, `Ink.swift:157`):
  - If `roleType.tracking !== null`: `letterSpacingPx = roleType.tracking * style.size * roleType.scale` *(note: does NOT multiply by `sizeScale` in Swift `ThemeStyle.swift:173`, though using `em` relative to base `style.size * roleType.scale` keeps parity)*.
  - Else if `style === "title"`: `letterSpacingPx = ink.face.titleTracking`.
  - Else: `0`.
- **Effective weight calculation** (`ThemeStyle.swift:167`, `Theme.swift:146-149`):
  1. `requestedWeight = roleType.weight ?? callSiteWeight`
  2. If `ink.face.mediumForRegular && requestedWeight === 400`: return `500` (`.medium`).
  3. If `requestedWeight === 700` (`.bold`): return `ink.face.boldWeight`.
  4. Else return `requestedWeight`.
  - SwiftUI → CSS numeric weight map: `.light` = `300`, `.regular` = `400`, `.medium` = `500`, `.semibold` = `600`, `.bold` = `700`, `.heavy` = `800`, `.black` = `900`.
- **Weight discipline** (`docs/DESIGN.md:38`): `bold` (700) only for `.title` headings; `semibold` (600) for buttons, unread sender names, section headers, picked chip; `medium` (500) for icons, event titles, all-day chips, month lines; `regular` (400) for everything else.

#### `HomeType` (`Ink.swift:286-293`, `HomeView.swift:101,139`)

| Token | Base Size (`px`) | Weight | Default Tracking (`px`) | Notes |
|---|---|---|---|---|
| `HomeType.date` | **64** | `800` (`.heavy`) | `display.tracking ? em * size * scale : -1` | Rendered via `ink.displayFont(size, .heavy)` (`size * display.scale * face.sizeScale`, in `face(for: .display)`). Two tight lines (`HomeSpace.dateLeading = -0.24`, CSS `line-height: 0.92` / negative margin). |
| `HomeType.dateNarrow` | **44** | `800` (`.heavy`) | same as above | Used when window width `< 760px`. |
| `HomeType.figure` | **36** | `800` (`.heavy`) | `display.tracking ? em * 36 * scale : -0.5` | Next event time / "Clear" figure anchored to bottom of Left column. |

#### Windows Font Fallback Stacks (`Theme.swift:112-191`, `Preferences.swift:275-286`)

macOS system fonts (`SF Pro`, `SF Pro Rounded`, `New York`, `SF Mono`, `Charter`, `Menlo`, `Helvetica Neue`, `Avenir Next`, `Baskerville`) are not pre-installed on Windows 10/11. The Windows port MUST probe locally installed fonts (via `document.fonts.check` / DirectWrite `IDWriteFontCollection::FindFamilyName`) and fall back gracefully using these calibrated Windows stacks:

| Theme / `LookFont` | macOS Family / Design | Windows CSS `font-family` Stack | Notes for Windows |
|---|---|---|---|
| System sans (`classic`, `graphite`, `amber-glass`, `matcha`, `nordic`, `sakura`, `dusk`, `midnight`, `LookFont.system`) | `.system(.default)` (SF Pro) | `"Segoe UI Variable Text", "Segoe UI", system-ui, -apple-system, sans-serif` (Display/Title >= 20px: `"Segoe UI Variable Display", "Segoe UI", system-ui, sans-serif`) | Native Win11 variable font matches SF Pro optical sizing. |
| `bento` | `"Satoshi"`, `"Satoshi Variable"` → `.default` | `"Satoshi", "Satoshi Variable", "Segoe UI Variable Text", "Segoe UI", sans-serif` | Update `howToGet` copy for Windows: install `.otf`/`.ttf` via right-click → Install, then reopen Woozy Mail. |
| `noir`, `swiss` | `"Helvetica Neue"` → `.default` | `"Helvetica Neue", "Inter", "Segoe UI Variable Display", "Arial", sans-serif` | Helvetica Neue is rare on Windows; Arial / Segoe UI Variable provides neo-grotesque metrics; optional bundled/user Inter matches Swiss/Noir geometry closely. |
| `editorial` (Broadsheet) body/display | `"Charter"` → `.serif` | `"Charter", "Georgia", "Cambria", "Times New Roman", serif` | Georgia ships on every Windows machine with sturdy newsprint x-height similar to Charter. |
| `editorial` labels & `atelier` display/label & `parchment` & `LookFont.serif` | `.serif` (New York) / `"Baskerville"`, `"Georgia"` | `"Baskerville", "Georgia", "Cambria", "Palatino Linotype", serif` (for `serifRoles` / `LookFont.serif`: `"Georgia", "Cambria", "Times New Roman", serif`) | **Important:** Georgia lacks true OpenType `smcp` small-caps glyphs; Cambria and Palatino Linotype DO include OpenType `smcp` on Windows! Put `"Cambria"` first when `smallCapsLabels` is enabled so `font-variant-caps: small-caps` uses real small-caps glyphs instead of synthetic scaling. |
| `riso`, `neubrutal`, `synthwave` | `"Avenir Next"` → `.rounded` (Riso, Synthwave) / `.default` (Neubrutal) | `"Avenir Next", "Avenir", "Century Gothic", "Segoe UI Variable Text", "Segoe UI", sans-serif` (for `LookFont.rounded`: `"Segoe UI Variable Text", "Nunito", "Arial Rounded MT Bold", ui-rounded, sans-serif`) | Century Gothic / Segoe UI Variable cover geometric sans on Windows. `Neubrutal` forces `mediumForRegular: true` (`400 → 500`). |
| `terminal`, `amber-crt` | `"Menlo"` → `.monospaced` | `"Menlo", "Cascadia Mono", "Consolas", "Courier New", monospace` | `Cascadia Mono` (ships in Win11 / Windows Terminal) and `Consolas` (all Windows) have crisp monospace proportions; scale `0.88–0.92` applies identically. |
| `blueprint`, `LookFont.mono` | `"SF Mono"`, `"Menlo"` → `.monospaced` | `"SF Mono", "Menlo", "Cascadia Mono", "Consolas", monospace` | Same technical monospace stack. |

---

### 2.3 Spacing, Edges, Heights, Icons, Strokes, Opacity, Press & Motion

#### `Space` (`Ink.swift:317-325`)
| Token | Value (`px`) | CSS Variable | Usage (`docs/DESIGN.md:44-46`) |
|---|---|---|---|
| `Space.hair` | **2** | `--space-hair` | Toolbar group / segmented inner inset, gap between list rows |
| `Space.xs` | **4** | `--space-xs` | Tightly coupled lines, detail chip icon gap, tab vertical hover inset |
| `Space.s` | **8** | `--space-s` | Inside form groups, below section headers, switch gap, action row spacing, sheet gap (`RootView.sheetGap = 8`) |
| `Space.m` | **12** | `--space-m` | Form/list rows, toolbar control gap, `InfoCard` padding, `BoxField` horizontal padding |
| `Space.l` | **16** | `--space-l` | Blocks in a pane, between event form groups, `FloatingCard` padding, toolbar top inset |
| `Space.xl` | **24** | `--space-xl` | Above `SectionHeader`, between unfilled chips / switches, toast bottom padding |
| `Space.xxl` | **32** | `--space-xxl` | Major structural rhythm |

#### `Edge` (`InboxView.swift:510-523`)
| Token | Value (`px`) | CSS Variable | Usage |
|---|---|---|---|
| `Edge.box` | **10** | `--edge-box` | Left inset for list row highlights and search box |
| `Edge.text` | **32** | `--edge-text` | Left text edge for date, section headers, senders (22px margin `Edge.text - Edge.box` holds unread dot / banner dot / fold chevron) |
| `Edge.gutter` | **32** | `--edge-gutter` | Reading/calendar sheet horizontal padding (`>= 560px` wide) |
| `Edge.gutterCompact` | **20** | `--edge-gutter-compact` | Sheet horizontal padding when sheet `< 560px` wide |
| `Edge.hang` | **12** | `--edge-hang` | Negative horizontal overhang of `InfoCard` outside text edge |
| `Edge.word` | **8** | `--edge-word` | Negative horizontal overhang of `TextButton`, `Chip(.choice/.add)`, `MenuWord`, `TabRow` |

#### `HomeSpace` (`Ink.swift:296-314`) & `NavRail` (`NavRail.swift:14,64,97`)
- `HomeSpace.panel`: `40px` | `cardGap`: `9px` | `card` min-height: `58px` | `bar`: `2×24px` | `bullet`: `6×6px` | `pillHeight`: `20px` | `timeColumn`: `52px` | `todoCircle`: `10px` | `dateLeading`: `-0.24` (fraction of font size)
- `NavRail.width`: `68px` (shown at window width `>= 760px`; below `760px` switches to title-bar `Segmented`) | `RailCell.size`: `60×50px` | `RailCell` icon: `17px` | `NavRail.projectLimit`: `6`
- `RootView.sheetGap`: `8px` (`RootView.swift:278`)

#### `Radius` (`RadiusScale`, `Theme.swift:449-465`)
| Token | Classic (`px`) | CSS Variable | Usage (`docs/DESIGN.md:51-60`) |
|---|---|---|---|
| `compact` | **7** | `--radius-compact` | 28px controls, compact buttons, icon buttons, chips, word hover fill, key caps, event blocks, all-day chips, Home pills |
| `control` | **10** | `--radius-control` | 36px controls, list/sidebar/rail rows, search box, dropdowns, toolbar group inner cells |
| `card` | **12** | `--radius-card` | In-flow cards (`InfoCard`, brief, banner, task row), toolbar group (`10 + 2` padding), Home cards, HTML email card |
| `box` | **14** | `--radius-box` | Multiline writing boxes, waiting reply box, floating cards (event card/form, snooze menu, toast) |
| `sheet` | **16** | `--radius-sheet` | Reading, calendar, Tasks, and Home sheets |
| `modal` | **24** | `--radius-modal` | Command bar, Key sheet, Settings modal |
| *(capsule)* | `9999px` | `--radius-pill` | `Segmented` track & thumb, `SwitchToggle` track (becomes `0px` when `style.squareShapes === true`) |

#### `Height`, `IconSize`, `Stroke`, `Opacity`, `Press` (`Ink.swift:328-362`)
| Group | Token | Value | CSS Variable / Rule |
|---|---|---|---|
| `Height` | `compact` | **28px** | `--height-compact` (compact buttons, chips, row/card icon buttons, title-bar segmented, form rows) |
| `Height` | `regular` | **36px** | `--height-regular` (all toolbar controls, regular buttons, search box, toolbar segmented, tabs) |
| `IconSize` | `inline` | **12px** | `--icon-inline` (chevrons, chip xmark, row paperclip, leaving arrow, row status marks) |
| `IconSize` | `control` | **14px** | `--icon-control` (every button icon; `NavRail` uses `17px`) |
| `Stroke` | `ink.hairline` | **0.5 / 0.75 / 1 / 1.25 / 1.5 / 2px** | Theme-specific; rules and resting field underlines |
| `Stroke` | `outline` | **1px** | `--stroke-outline` (resting `BoxField`, IC chip edges, lined focus outline, lined control borders) |
| `Stroke` | `focus` | **1.5px** | `--stroke-focus` (focused field underline/border) |
| `Stroke` | `ring` | **2px** | `--stroke-ring` (keyboard focus ring drawn `2px` outside control at `radius + 2`; event open ring is `4px` in `loud`) |
| `Stroke` | `edge(ink)` | **0.75px** (`1px` under IC) | `--stroke-edge` (`.object`, `.floating`, `.modal`, `HTMLBody` border unless `style.outline` overrides) |
| `Opacity` | `disabled` | **0.4** | `--opacity-disabled` (no hover/press when disabled) |
| `Press` | `scale` | **0.96** | `--press-scale` (`transform: scale(0.96)` for buttons `<= 36px` tall; rows, cards, fields, switches NEVER scale) |

#### Motion (`Moves`, `Components.swift:1211-1261`, `docs/DESIGN.md:249-255`)
| Token | Normal | Reduce Motion (`prefers-reduced-motion: reduce`) | Windows CSS Translation |
|---|---|---|---|
| `Moves.hover` | `easeOut 120ms` | `easeOut 120ms` | `transition: background-color 120ms ease-out, border-color 120ms ease-out, color 120ms ease-out, opacity 120ms ease-out` |
| `Moves.press` | `spring(response: 0.14, damping: 0.86)` | `80ms` | `80ms cubic-bezier(0.2, 0.9, 0.3, 1)` (`docs/DESIGN.md:251`) |
| `Moves.spring(0.26)` | `spring(response: 0.26, damping: 1.0)` (critically damped, no bounce) | `easeOut 120ms` opacity-only | `260ms cubic-bezier(0.22, 1, 0.36, 1)` |
| `Moves.snappy` | `spring(response: 0.21, damping: 0.94)` | `easeOut 100ms` | `210ms cubic-bezier(0.2, 0.96, 0.32, 1)` |
| `Moves.view` | opacity + `translateY(4px)` enter; opacity-only exit | opacity-only | Keyframes with `transform: translateY(4px)` → `0` |
| `Moves.popover` | opacity + `scale(0.96)` + `5px` directional offset from anchor edge | opacity-only | Directional transform-origin matching anchor edge |
| `Moves.modal` | opacity + `scale(0.97)` + `translateY(6px)` enter; `scale(0.985)` exit | opacity-only | Command bar anchored `top`, others `center` |
| `ProgressDot` | 7×7px circle pulsing opacity `0.9 ↔ 0.3`, `easeInOut 900ms` infinite alternate | static (`0.9`) | Disabled when `prefers-reduced-motion: reduce` |

#### Calendar `EventLook` (`CalendarView.swift:1352-1430`)
- Base fill tint: `EventLook.tint(dark) = dark ? 0.36 : 0.20`; hover multiplies fill by `1.3`.
- `pastShare = 0.5`; `dash = [4, 3]` (5, 3 in `loud`).
- Response multipliers on `base = tint(dark) * (past ? 0.5 : 1)`:
  - `needsAction` / `tentative`: `fill = base * 0.45`, `dashed = true`, `struck = false`
  - `declined`: `fill = base * 0.35`, `dashed = false`, `struck = true`
  - `isFree`: `fill = base * 0.50`, `dashed = false`, `struck = false`
  - Accepted/busy: `fill = base`, `dashed = false`, `struck = false`
- Under Increase Contrast (non-free, non-loud, non-dashed, non-open): stroke border `color` at `0.9` opacity, `1px`.

---

### 2.4 Elevation, ShadowLayer & Ground/Wash Translation

#### `Elevation` (`Ink.swift:365-417`)
| Level | Fill | Border Color | Border Width | Shadows | Special Style Hooks |
|---|---|---|---|---|---|
| `.flat` | `fill ?? transparent` (typically `ink.card`) | IC only (when `style.outline == null`): `ink.rule` | `Stroke.outline` (`1px`) | none (unless `style.hardShadow` when `fill != null`) | If `style.cards == .ruled && fill != null`: **no fill**, `hairline` top + bottom `ink.rule` borders instead. If `style.outline != null && fill != null`: `blockOutline` + `hardShadow`. |
| `.object` | `fill ?? ink.raised` | `ink.boxEdge(isDark \|\| ic ? rule : rim)` | `ink.boxEdgeWidth(Stroke.edge(ink))` | `ink.objectShadows` | Used by open row (`selection == .wash`), email task row, tree step cards. |
| `.floating` | `fill ?? ink.raised` | `ink.boxEdge(isDark \|\| ic ? rule : rim)` | `ink.boxEdgeWidth(Stroke.edge(ink))` | `ink.floatingShadows` | Event card/form (`344px`), snooze menu (`290px`), toast (`max-width: 400px`), date card. |
| `.modal` | `fill ?? ink.raised` | `ink.boxEdge(isDark \|\| ic ? rule : rim)` | `ink.boxEdgeWidth(Stroke.edge(ink))` | `ink.modalShadows` | Command bar, Key sheet, Settings (`680×720px`). |

#### `ShadowLayer` → CSS `box-shadow` Conversion (`Theme.swift:468-531`)
```ts
// SwiftUI .shadow(color, radius, x, y) uses Gaussian sigma ≈ radius.
// Chromium/WebView2 CSS box-shadow blur-radius = 2 * sigma.
// SwiftUI inset > 0 draws a shape shrunk by `inset` behind an opaque card -> CSS negative spread = -inset.
// Exception: Neubrutal uses inset = 0.01 purely as a SwiftUI outline workaround; treat inset < 0.5 as spread 0 in CSS.
export function shadowLayerToCSS(layer: ShadowLayer): string {
  const blurPx = layer.radius === 0 ? 0 : Math.round(layer.radius * 2 * 100) / 100;
  const spreadPx = layer.inset >= 0.5 ? -layer.inset : 0;
  return `${layer.x}px ${layer.y}px ${blurPx}px ${spreadPx}px ${layer.color}`;
}
```
> **Warning (`docs/THEMES.md:39`):** Layers with `inset >= 0.5` MUST ONLY be used on opaque cards (never under semi-transparent glass sheets, where a negative-spread shadow element behind the card would bleed through).

#### `Ground` & `Wash` → CSS Multi-Radial Gradient (`Theme.swift:429-446,537-666`)
In `WashCache.render` (`Theme.swift:640-665`), the window ground paints `base` first, then draws each `WashStop` in array order as an elliptical radial gradient centered at `(center.x * 100%, center.y * 100%)` with semi-axes `(size.width * 100%, size.height * 100%)`, fading from `stop.color` at `0%` to `rgba(r,g,b,0)` at **`70%`** (`locations: [0, 0.7]`).

Because CSS `background-image` paints layers **top-to-bottom** (first listed is on top), **reverse** the `stops` array order in CSS:
```ts
// Example: Bento Light ground CSS
// stops[3] on top ... stops[0] on bottom, over base #F4F2F8
background-color: #F4F2F8;
background-image:
  radial-gradient(70% 70% at 0% 100%,   #E6D5F5 0%, rgba(230,213,245,0) 70%),
  radial-gradient(80% 70% at 100% 100%, #F9EBC4 0%, rgba(249,235,196,0) 70%),
  radial-gradient(70% 65% at 100% 0%,   #FADDD3 0%, rgba(250,221,211,0) 70%),
  radial-gradient(80% 70% at 0% 0%,     #D5DFFB 0%, rgba(213,223,251,0) 70%);
```
- **Viewport-aligned sticky patches (`GroundFill(patch: true)` & `SheetFill`, `Theme.swift:537-581`)**: Any sticky header/toolbar/strip covering scrolled content MUST set `background-attachment: fixed; background-size: 100vw 100vh;` (or position against the window origin via CSS custom properties) so the wash aligns seamlessly with the window background with zero seam banding. For `SheetFill` over a glass sheet (`ink.sheet.glass != null`), stack the aligned `GroundFill` underneath `ink.sheet.glass` (composited with `backdrop-filter: blur(20px)` if desired, while keeping `ink.sheet.glass` alpha exact so WCAG contrast matches `Contrast.pairs`!).

---

## 3. Complete `ThemeStyle` Hook Specification (`ThemeStyle.swift`)

Every field defaults to Classic's value (`ThemeStyle.classic`, `ThemeStyle.swift:144`).

| # | Hook | Type & Default | Source Lines | Exact Rendering & Windows CSS/React Behavior |
|---|---|---|---|---|
| 1 | `display`, `label`, `body` | `RoleType` (`weight: nil, scale: 1, uppercase: false, tracking: nil, lineSpacing: nil`) | `ThemeStyle.swift:9-27,165-181,208-226` | `.title` defaults to `.display`; section headers, tabs, chips, switches, buttons, rail titles pass `.label`; all else `.body`. Applies size multiplier, weight override, `text-transform: uppercase` (DOM text unchanged for ARIA/copy), `letter-spacing: (tracking * baseSize * scale)px`, `lineSpacing`. |
| 2 | `controls` | `.filled` (default) \| `.lined` | `ThemeStyle.swift:31-32`; `Controls.swift:136,312,440,709`; `Components.swift:459,526,604,650` | **`.lined`**: (a) `Segmented`: transparent track, picked word gets `2px` bottom bar in `choiceMark` (no thumb); (b) `Well`/`FilledField` & single-line `BoxField`: no fill/border, bottom `InlineUnderline` only (multiline `BoxField` stays boxed!); (c) `Chip(.detail/.file)`: transparent fill (`hover` on hover) + `1px` `rule` (`secondary` hover) border; (d) `SwitchToggle`: `26×16` `1px` square outlined track + `10×10` square knob (both `accent` when on, `secondary` off); (e) `ToolGroup`: `1px` `rule` outline, no glass; (f) `GlassIconButton`: bare glyph, no disc. |
| 3 | `primary` | `.filled` (default) \| `.dot` | `ThemeStyle.swift:36-37`; `Components.swift:162-198,243-256` | **`.dot`** (regular 36px `MailButton` only; compact 28px stays filled): `36×36` solid `ink.accent` circle containing `ink.onAccent` icon (`glyph ?? "arrow.right"`, `14px`, or `ProgressDot` when busy), followed by `10px` gap and label in `ink.primary` (underlined on hover). |
| 4 | `cards` | `.filled` (default) \| `.ruled` | `ThemeStyle.swift:41-42,231-253,403,414`; `Ink.swift:389`; `HomeView.swift:314,342`; `WaitingReply.swift:53` | **`.ruled`**: (a) `InfoCard`/in-flow cards: no fill, `ink.hairline` top + bottom `ink.rule` borders; (b) draft/waiting box (`box: true`): `max(hairline, 1px)` `ink.rule` outline; (c) Calendar events: `eventFill = 0`, `hairline` `ink.rule` border + `2px` leading bar in calendar colour; (d) Home cards: transparent (`0.06` loudWords hover) + bottom `rowRule`; Home pills: underlined `.small` label (`accentText` if filled, `primary` else). |
| 5 | `rowRules` | `Bool` (`false`) | `ThemeStyle.swift:45,331-341` | Renders full-width bottom border `ink.hairline` in `ink.rule` under every mail list row and Home card (in ruled styles). Overridable via `LookDividers`. |
| 6 | `selection` | `.wash` (default) \| `.inverted` \| `.bar` | `ThemeStyle.swift:49-50,267-320`; `Controls.swift:302-328` | **`.wash`**: open row = `.object` (`openFill`), keyboard-marked = `wash`, hover = `hover`; picked choice chip = `selection`. **`.inverted`**: open row = `openBlock` (if set) else `Knockout` (if `knockout: true`) else `ink.primary` fill with greyscale-inverted content; keyboard-marked = `1px` `ink.primary` border; picked choice chip = `ink.primary` fill with `ink.paper` text (`ink.inverted`). **`.bar`**: open row = `ink.selection` fill + leading `choiceMark` bar (`2.5px` capsule inset `3px` vertically if `radius.compact > 0`, else `2px` full-height rect). |
| 7 | `focus` | `.ring` (default) \| `.outline` | `ThemeStyle.swift:53-54`; `Components.swift:109-119` | **`.ring`**: `2px` `ink.accent` ring at `radius + 2`, offset `2px` outside element (`outline-offset: 2px`). **`.outline`**: `1px` `ink.primary` outline at `radius`, offset `2px` outside element. Keyboard-focus only (`:focus-visible`). |
| 8 | `iconWeight` | `Font.Weight?` (`nil`) | `ThemeStyle.swift:57`; `Ink.swift:266` | Forces every icon rendered via `.icon()` to this stroke weight (`light`→`1.25px`, `regular`→`1.5px`, `medium`→`1.75px`, `semibold`→`2px` SVG stroke weight on Windows Lucide/Fluent icons). |
| 9 | `links` | `.accent` (default) \| `.underlinedInk` | `ThemeStyle.swift:60-61,197,204`; `Components.swift:300,325`; `Controls.swift:20,730` | **`.underlinedInk`**: accent `TextButton`s and email links draw in `ink.primary` with persistent underline; `accentGlyph = primary`; `choiceMark = primary` (tab bar, lined segmented underline, focused field border/underline). |
| 10 | `greyscale` | `Bool` (`false`) | `ThemeStyle.swift:65,392-395` | Applies CSS `filter: grayscale(1) contrast(1.35)` to app-drawn pictures (Home photo, project icons). Superseded if `duotone === true`. |
| 11 | `grain` | `Double` (`0`) | `ThemeStyle.swift:66,346-388`; `HomeView.swift:499` | Static tiled 128×128 monochrome noise over Home picture (never animated; opacity `min(1, grain / 0.12)`). Disabled when `ic === true` or `reduceTransparency === true`. LCG seed `0x9E3779B97F4A7C15`, mult `6364136223846793005n`, inc `1442695040888963407n` (`ThemeStyle.swift:369-382`). |
| 12 | `dots` | `.hues` (default) \| `.ink` | `ThemeStyle.swift:69-70,200`; `Components.swift:18-19` | **`.ink`**: `Dot` renders as `(size - 1)×(size - 1)` square centered in `size×size`; `ink.doneMark = ink.primary` (done project tree ports & wires use ink instead of green). |
| 13 | `homePanel` | `.deepColour` (default) \| `.ground` | `ThemeStyle.swift:73-74`; `HomeLook.swift:62-63,106-127` | **`.deepColour`**: Home renders on a single deep themed hue (or deepened picked accent) with white text (`loud: 1.0`, `quiet: 0.8`) and translucent cards. **`.ground`**: Home renders directly on `ink.paper` with `ink.primary` text, no gradient, and picture veiled in `ink.paper`. |
| 14 | `serifRoles` | `Set<Role>` (`[]`) | `ThemeStyle.swift:77,439-445`; `Theme.swift:284` | Roles in this set render in system serif (Windows: `"Cambria", "Georgia", serif`) regardless of `ink.face.family`. Cleared to `[]` if user picks any non-`.theme` `LookFont`. |
| 15 | `smallCapsLabels` | `Bool` (`false`) | `ThemeStyle.swift:80,448-450` | Applies CSS `font-variant-caps: small-caps` (lowercase small caps) to `.label` role text. String unchanged. |
| 16 | `headRule` | `CGFloat` (`0`) | `ThemeStyle.swift:83,454-462`; `Components.swift:904` | Draws solid full-width `ink.primary` bar of height `headRule` px at the top edge of every `SectionHeader`. |
| 17 | `homeSpot` | `Bool` (`false`) | `ThemeStyle.swift:86`; `HomeLook.swift:97,134` | When true, Home's deep panel uses `deepened(ink.accent)` flat (`deep === ground`, no diagonal fade). Currently `false` in all 20 themes; keep supported in TS engine. |
| 18 | `halftone` | `Double` (`0`) | `ThemeStyle.swift:90,466-498`; `HomeView.swift:500` | Static 8×8px 45°-grid dot tile (`white` background, `black` circles of `r = 1.7px` at `(4,4), (0,0), (8,0), (0,8), (8,8)`), tiled over Home picture with `mix-blend-mode: multiply; opacity: min(1, halftone)`. Disabled under IC or Reduce Transparency. |
| 19 | `duotone` | `Bool` (`false`) | `ThemeStyle.swift:93,394,505-530` | Two-ink print on pictures: `ink.paper` base + `ink.accent` masked by grayscale luminance plate (light: invert → brightness `+0.15` → contrast `1.1`, `multiply`; dark: contrast `1.3` → brightness `+0.15`, `normal`) + `ink.primary` masked by shadow plate (light: invert → brightness `-0.2` → contrast `1.8`, `multiply`; dark: contrast `1.8` → brightness `-0.1`, `normal`), clipped to source alpha. Implement via SVG `<feColorMatrix>` / `<feComponentTransfer>` filter on Windows. |
| 20 | `knockout` | `Bool` (`false`) | `ThemeStyle.swift:97,293-294,534-548`; `Theme.swift:747-748,793-798` | With `selection === .inverted` (and no `openBlock`), open row fills with `ink.primary` and knocks words out to `ink.paper` (`paper` at full alpha for primary, `paper` at `alpha(secondary)` for secondary). Checked by `Contrast.knockoutPairs`. |
| 21 | `squareShapes` | `Bool` (`false`) | `ThemeStyle.swift:100,553-572`; `Theme.swift:268`; `Controls.swift:440,748-760` | Draws `Dot` square, `PillShape` (`Segmented` track & thumb) as `0px` rectangle, `SwitchToggle` as `squareFace` (square track & knob), sets `invertsPickedSegment` when filled+inverted, and locks `LookPart.corners` (`fixes(.corners) = true`). |
| 22 | `outline` | `{ width, colour }?` (`nil`) | `ThemeStyle.swift:104-108,578-592`; `RootView.swift:306`; `Components.swift:23,213,462,531,606`; `Controls.swift:168,314,468,730` | Draws solid border of `width` in `colour` around buttons, filled chips, picked choice chips, fields/wells, switch & segmented tracks (track gets opaque `ground.base` backing), toolbar group & close disc (`raised` fill, no glass), floating/modal/in-flow/Home cards, dots (`min(width, 1.5)` when `size > 4`), event blocks, and over the top of sheet content (`RootView.swift:306`). |
| 23 | `hardShadow` | `{ offset, colour }?` (`nil`) | `ThemeStyle.swift:113-117,596-602`; `Components.swift:214,464,537,609`; `Controls.swift:322-323,734`; `HomeView.swift:317` | Solid unblurred offset shadow `box-shadow: <offset>px <offset>px 0 0 <colour>` behind filled buttons, filled chips (backed by `ink.raised`), `BoxField`, `InfoCard`, `ToolGroup`, `GlassIconButton`, Home cards, `Segmented` (when `loud != null`), and standing `loud` events. Cleared if `LookDepth` is `.flat`/`.soft`/`.elevated`. |
| 24 | `flood` | `Flood?` (`nil`) | `ThemeStyle.swift:121,622-644,697-728,748-772`; `Theme.swift:269-270` | Prints left panes on window ground (Mail list, Calendar column, Projects column, mode switch ink) as a solid ink flood (`flood.block` + `FilmGrain(flood.grain)`). Inside, swaps context to `ink.onFlood` (`isDark = true`, `primary = words`, `secondary = words @ notes`, `accent = mark`, `onAccent = onMark`, `accentText = accentWords`, `surface/sidebar/ground = block`, `paper/raised/card/wash = deep`, `rim/rule = rule`, `hover = words @ 0.12`, `selection = words @ 0.20`, `buttonFill = words @ 0.16`, `veil = block @ 0.70`, `dots = flood.dots`, `style.flood = nil`, `style.openBlock = flood.open`, `style.eventInks = flood.events`, `style.grain = 0`). Locks `LookPart.surface` & `.selection`. |
| 25 | `openBlock` | `InkBlock?` (`nil`) | `ThemeStyle.swift:123,291-292,609-618,776-787` | Open row rendered as solid `block.colour` with ALL words & marks uniformly coloured `block.words` (preserving alpha weights). Overrides `knockout` in `RowSurface`. Set automatically by `ink.onFlood` for Riso. |
| 26 | `eventInks` | `EventInks?` (`nil`) | `ThemeStyle.swift:126,403,649-692,731-744`; `CalendarView.swift:1397-1425` | Maps calendar HSV hue to 4 ink blocks (`span/high < 0.15` → `firstScreen`; `190..<250` → `first`/`firstScreen`; `250..<345` → `second`/`secondScreen`; `70..<190` → `firstScreen`; else → `secondScreen`). If `share < 0.95` (past/unanswered/maybe/free/declined) uses screen variant. `eventFill = 0`; `printing(block)` sets `primary = block.words`, `secondary = block.words @ block.notes`, `paper = block.colour`. `calendarMark` maps dot to `solid.colour` or `firstTint`/`secondTint`. |
| 27 | `blockSegments` | `Bool` (`false`) | `ThemeStyle.swift:129,571` | Makes `invertsPickedSegment = true` (picked segment filled in `ink.primary` with `ink.paper` text) when `selection == .inverted && controls == .filled`, even without `squareShapes`. |
| 28 | `flatTools` | `Bool` (`false`) | `ThemeStyle.swift:131`; `Components.swift:460-462,538-542` | Reading toolbar `ToolGroup` and `GlassIconButton` render as flat `ink.wash` shapes instead of Liquid Glass. |
| 29 | `columnRules` | `Bool` (`false`) | `ThemeStyle.swift:134,844-853`; `RootView.swift:300` | Renders full-height leading hairline (`ink.hairline` wide in `ink.rule`) on every sheet so equal-ground panes read as newspaper columns. |
| 30 | `printedMarks` | `Bool` (`false`) | `ThemeStyle.swift:138,819-841`; `TasksList.swift:78` | `ink.mark` draws square instead of circle (task ticks, step markers, today badge, now-line end, month dots, Home to-do mark); `ink.tickDone = ink.primary`; `ink.liftedFill = 0` (lifted event drawn as outline only). |
| 31 | `loud` | `Loud?` (`nil`) | `ThemeStyle.swift:141,279-281,859-956`; `NeubrutalTheme.swift:111-165`; `ProjectTreeView.swift:678,687` | Solid saturated palette blocks with `words` (`#111111`) text: (a) `loudFill(c)` picks nearest circular hue in `fills` (`sat <= 0.15` → `plain`); (b) `eventTint` always solid `loudFill`; (c) `eventStands(share)` = `share >= EventLook.tint(dark) * 0.75` casts hardShadow else lies flat; (d) `eventEdge` = `loud.words`, `eventRingWidth = 4px`, dashed outline `[5, 3]`; (e) open row = `loudBlock(fill: openRow, words: false)` keeping row ink colours; (f) `LoudTick` (18px outlined square, `#B8F02E` done, `ink.accent` inner square started, `2px` hard shadow) & `LoudMarker`; (g) dots are outlined squares (`loudMarkEdge`, `min(outline.width, 1.5)`); (h) Tasks tree wires `3px` wide, waiting wires in `ink.primary`. Locks `LookPart.surface` & `.selection`. |
| — | `SheetLook.edgeOnTop` | `Bool` (`false`) | `Theme.swift:484`; `RootView.swift:289-294` | Draws sheet stroke border in an overlay *above* sheet content so toolbars/headers never clip the border (Riso, Swiss; also automatic whenever `style.outline != nil`). |
| — | `TypeFace.mediumForRegular` | `Bool` (`false`) | `Theme.swift:139,147,163` | Maps `.regular` (400) to `.medium` (500) in both rendering and text measurement (Neubrutal). |

### 3.1 Style Themes Quick Matrix (All 10 Non-Classic Style Themes)

*(The other 10 themes — `classic`, `bento`, `graphite`, `amber-glass`, `matcha`, `nordic`, `sakura`, `dusk`, `parchment`, `midnight` — have `style === ThemeStyle.classic`.)*

| Theme | `controls` | `primary` | `cards` | `rowRules` | `selection` | `focus` | `links` | `dots` | `homePanel` | `iconWeight` | Special Hooks |
|---|---|---|---|---|---|---|---|---|---|---|---|
| **noir** | `lined` | `dot` | `ruled` | `true` | `inverted` | `outline` | `underlinedInk` | `ink` | `ground` | `300` | `display: light ×1.25 UPPER +0.012em ls:0`; `label: reg UPPER +0.02em`; `greyscale`; `grain: 0.07` |
| **editorial** | `lined` | `filled` | `ruled` | `true` | `bar` | `outline` | `underlinedInk` | `ink` | `ground` | `400` | `display: bold ×1.25 -0.02em ls:0`; `label: +0.02em`; `serifRoles: [label]`; `smallCapsLabels`; `headRule: 2/3`; `greyscale`; `halftone: 0.16`; `squareShapes`; `columnRules`; `printedMarks` |
| **riso** | `filled` | `filled` | `filled` | `false` | `inverted` | `ring` | `accent` | `hues` | `ground` | `600` | `display: heavy ×1.0 -0.02em`; `label: bold ×0.93 0em`; `grain: 0.09`; `duotone`; `knockout`; `flood` (`openBlock` inside); `eventInks`; `blockSegments`; `flatTools`; `edgeOnTop` |
| **terminal** | `filled` | `filled` | `ruled` | `false` | `inverted` | `outline` | `accent` | `hues` | `ground` | `600` | `display: bold ×0.92 0em`; `label: bold ×0.88 0em`; `body: ×0.88 0em`; `squareShapes` |
| **neubrutal** | `filled` | `filled` | `filled` | `false` | `wash` | `ring` | `underlinedInk` | `hues` | `ground` | *(default)* | `display: heavy ×1.12 -0.015em`; `label: semibold`; `mediumForRegular`; `squareShapes`; `outline: 2/2.5px`; `hardShadow: 4px`; `loud` |
| **blueprint** | `lined` | `filled` | `ruled` | `true` | `bar` | `outline` | `accent` | `hues` | `ground` | `400` | `display: semibold ×0.96 UPPER +0.05em ls:0`; `label: med ×0.88 UPPER +0.06em`; `body: ×0.92`; `grain: 0.04`; `headRule: 1/2` |
| **atelier** | `lined` | `dot` | `ruled` | `true` | `bar` | `outline` | `underlinedInk` | `hues` | `ground` | `300` | `display: reg ×1.18 +0.01em ls:1`; `label: med +0.04em`; `grain: 0.05`; `serifRoles: [display, label]`; `smallCapsLabels`; `headRule: 1/2` |
| **synthwave** | `filled` | `filled` | `filled` | `false` | `bar` | `ring` | `accent` | `hues` | `deepColour` | `500` | `display: bold ×1.05 -0.01em`; `label: semibold +0.03em`; `grain: 0.04` |
| **swiss** | `filled` | `filled` | `filled` | `true` | `bar` | `outline` | `accent` | `hues` | `ground` | `600` | `display: bold ×1.15 -0.025em ls:0`; `label: bold ×0.90 UPPER +0.05em`; `headRule: 2`; `outline: 1.25/1.75px`; `hardShadow: 2px` (nil in IC); `edgeOnTop` |
| **amber-crt** | `lined` | `filled` | `ruled` | `false` | `inverted` | `outline` | `accent` | `hues` | `ground` | `600` | `display: bold ×0.92 +0.02em`; `label: bold ×0.88 UPPER +0.04em`; `body: ×0.88 0em`; `grain: 0.06`; `knockout`; `squareShapes` |

---

## 4. Look Overrides, Curated Swatches, Mood Presets & Per-Theme Recolouring

### 4.1 `LookChoices` (`Preferences.swift:263-387`) & `MailInk.wearing` (`Theme.swift:256-424`)

Defaults (`LookChoices.standard`): `appearance: "system"`, `font: "theme"`, `textSize: "standard"`, `corners: "theme"`, `surface: "theme"`, `selection: "theme"`, `depth: "theme"`, `dividers: "theme"`, `increaseContrast: false`.

- **`LookTextSize.scale`**: `small: 0.92`, `standard: 1.0`, `large: 1.08`, `larger: 1.15`.
- **`LookCorners.radius`**: `square: 0/0/0/0/0/0`, `soft: 5/7/9/10/12/14`, `round: 10/14/18/20/24/26`.
- **`LookPart` locks (`ink.fixes(part)`)**:
  - `.appearance`: `theme.alwaysDark` (`graphite`, `terminal`, `midnight`, `synthwave`, `amber-crt`)
  - `.corners`: `style.squareShapes` (`editorial`, `terminal`, `neubrutal`, `amber-crt`)
  - `.surface`: `style.flood != null || style.loud != null` (`riso`, `neubrutal`)
  - `.selection`: `style.flood != null || style.loud != null` (`riso`, `neubrutal`)
- **`LookSurface` overrides** (when `!fixes(.surface)`):
  - `.solid`: `sheet.glass = null`; flatten `.wash(base, _)` → `.flat(base)`; `style.cards = .filled`.
  - `.glass`: `style.cards = .filled`. If `!ic && sheet.glass == null`:
    - `base = over(ground.base, WHITE)`, `accent = over(ink.accent, base)`
    - `mix = isDark ? 0.10 : 0.06`, `lift = isDark ? -0.01 : 0.025`
    - `tintA = clamp01(base + (accent - base) * mix + lift)`
    - `tintB = clamp01(base + (isDark ? [0.015, 0.010, 0.025] : [0.02, 0.02, 0.03]))`
    - If `ground` is `.flat`: replace with `.wash(base: ground.base, stops: [{ color: tintA, center: (0,0), size: (0.85, 0.7) }, { color: tintB, center: (1,1), size: (0.8, 0.7) }])`
    - `sheet.glass = withAlpha(paper, isDark ? 0.72 : 0.68)`, `sheet.edge = withAlpha(WHITE, isDark ? 0.14 : 0.84)`, `sheet.edgeWidth = 0.8`.
  - `.ruled`: `sheet.glass = null`; flatten `.wash` → `.flat`; `style.cards = .ruled`; `sheet.shadows = []`; `objectShadows = []`.
- **`LookSelection` overrides** (when `!fixes(.selection)`):
  - `.wash`: `selection = .wash; knockout = false`
  - `.bar`: `selection = .bar; knockout = false`
  - `.inverted`: `selection = .inverted; knockout = true`
- **`LookDepth` overrides** (always allowed; `s = ink.shadow`, `d = ink.isDark`):
  - `.flat`: `sheet.shadows = []`, `objectShadows = []`, `style.hardShadow = null`, `floatingShadows = [{ s @ d?0.32:0.08, r:6, y:2 }]`, `modalShadows = [{ s @ d?0.42:0.12, r:12, y:4 }]`.
  - `.soft`: `style.hardShadow = null`, `sheet = [{ s @ d?0.30:0.07, r:14, y:5 }]`, `object = [{ s @ d?0.32:0.08, r:6, y:2 }]`, `floating = [{ s @ d?0.48:0.14, r:18, y:7 }, { s @ d?0.24:0.05, r:2, y:1 }]`, `modal = [{ s @ d?0.56:0.20, r:28, y:14 }, { s @ d?0.26:0.05, r:3, y:2 }]`.
  - `.elevated`: `style.hardShadow = null`, `sheet = [{ s @ d?0.48:0.13, r:28, y:14 }]`, `object = [{ s @ d?0.52:0.16, r:12, y:6 }]`, `floating = [{ s @ d?0.24:0.05, r:2, y:2 }, { s @ d?0.58:0.18, r:20, y:14, inset:8 }, { s @ d?0.52:0.18, r:34, y:28, inset:22 }]`, `modal = [{ s @ d?0.68:0.26, r:38, y:20 }, { s @ d?0.36:0.09, r:6, y:3 }]`.
- **`LookDividers` overrides**: `.shown` → `style.rowRules = true`; `.hidden` → `style.rowRules = false`.

### 4.2 Appearance Picker Curated Swatches & Mood Presets (`ThemePicker.swift:201-232,425-436`)

- **10 Curated Accent Swatches (`AccentRow.swatches`)**:
  `Cobalt #2570E6`, `Forest #2C6E46`, `Berry #A8295C`, `Sunset #D44828`, `Iris #6B4CE6`, `Teal #167A78`, `Amber #D97706`, `Crimson #C82838`, `Plum #8E3B9E`, `Slate #475569`.
- **6 One-Click Mood Presets (`AppearanceMood.all`)** (each clears custom global accent):
  1. **Clean Studio** (`#0058D0`): `classic`, `font:system`, `corners:soft`, `surface:solid`, `selection:wash`, `depth:soft`, `dividers:hidden`
  2. **Botanical Glass** (`#2C6E46`): `matcha`, `font:theme`, `corners:round`, `surface:glass`, `selection:bar`, `depth:soft`, `dividers:hidden`
  3. **Swiss Modern** (`#CC2416`): `swiss`, `font:theme`, `corners:theme`, `surface:theme`, `selection:bar`, `depth:theme`, `dividers:shown`
  4. **Parisian Atelier** (`#825617`): `atelier`, `font:theme`, `corners:theme`, `surface:theme`, `selection:bar`, `depth:flat`, `dividers:shown`
  5. **Warm Reading** (`#1A6E6A`): `parchment`, `font:serif`, `corners:soft`, `surface:solid`, `selection:bar`, `depth:flat`, `dividers:shown`
  6. **Synthwave Neon** (`#CC22A8`): `synthwave`, `font:theme`, `corners:soft`, `surface:glass`, `selection:bar`, `depth:elevated`, `dividers:hidden`

### 4.3 Persistence Keys (`AppModel+Theme.swift:6-69`)
- `"theme"`: theme id string (`"classic"` default; unknown id falls back to `"classic"`).
- `"accent"`: `"#RRGGBB"` uppercase string or unset (`null` = theme's own).
- `"theme.colours"`: JSON map `Record<string, { background?: string; panels?: string; text?: string; accent?: string }>` keyed by `"<id>"` (light) and `"<id>.dark"` (dark).

---

## 5. Exhaustive Specification of ALL 20 Themes

### 5.1 Master Registry Table (`Theme.all` order, `Theme.swift:60-64`)

| # | `id` | `name` | `category` | `alwaysDark` | Styled? | Ground (non-IC) | Sheet Glass (non-IC) | Home Panel | Source File |
|---|---|---|---|---|---|---|---|---|---|
| 1 | `classic` | Classic | `minimal` | No | No | Flat | Solid | `deepColour` | `ClassicTheme.swift`, `Ink.swift` |
| 2 | `bento` | Bento | `glass` | No | No | 4-corner wash | Glass | `deepColour` | `BentoTheme.swift` |
| 3 | `graphite` | Graphite | `minimal` | **Yes** | No | Flat | Solid | `deepColour` | `GraphiteTheme.swift` |
| 4 | `amber-glass` | Amber Glass | `glass` | No | No | 4-corner wash | Glass | `deepColour` | `AmberGlassTheme.swift` |
| 5 | `noir` | Noir | `editorial` | No | **Yes** | Flat | Solid | `ground` | `NoirTheme.swift` |
| 6 | `editorial` | Broadsheet | `editorial` | No | **Yes** | Flat | Solid | `ground` | `EditorialTheme.swift` |
| 7 | `riso` | Riso | `retro` | No | **Yes** | Flat (+ Flood) | Solid | `ground` | `RisoTheme.swift` |
| 8 | `terminal` | Terminal | `minimal` | **Yes** | **Yes** | Flat | Solid | `ground` | `TerminalTheme.swift` |
| 9 | `neubrutal` | Neubrutal | `retro` | No | **Yes** | Flat | Solid | `ground` | `NeubrutalTheme.swift` |
| 10 | `matcha` | Matcha | `glass` | No | No | 4-corner wash | Glass | `deepColour` | `MatchaTheme.swift` |
| 11 | `nordic` | Nordic | `glass` | No | No | 4-corner wash | Glass | `deepColour` | `NordicTheme.swift` |
| 12 | `sakura` | Sakura | `glass` | No | No | 4-corner wash | Glass | `deepColour` | `SakuraTheme.swift` |
| 13 | `dusk` | Dusk | `glass` | No | No | 4-corner wash | Glass | `deepColour` | `DuskTheme.swift` |
| 14 | `parchment` | Parchment | `editorial` | No | No | Flat | Solid | `deepColour` | `ParchmentTheme.swift` |
| 15 | `midnight` | Midnight | `minimal` | **Yes** | No | 4-corner wash | Glass | `deepColour` | `MidnightTheme.swift` |
| 16 | `blueprint` | Blueprint | `retro` | No | **Yes** | Flat | Solid | `ground` | `BlueprintTheme.swift` |
| 17 | `atelier` | Atelier | `editorial` | No | **Yes** | Flat | Solid | `ground` | `AtelierTheme.swift` |
| 18 | `synthwave` | Synthwave | `glass` | **Yes** | **Yes** | 4-corner wash | Glass | `deepColour` | `SynthwaveTheme.swift` |
| 19 | `swiss` | Swiss | `editorial` | No | **Yes** | Flat | Solid | `ground` | `SwissTheme.swift` |
| 20 | `amber-crt` | Amber CRT | `retro` | **Yes** | **Yes** | Flat | Solid | `ground` | `AmberCRTTheme.swift` |

> **Notation used in Sections 5.2–5.21:** `#RRGGBB @ a` means `rgba(R, G, B, a)`. Shadow tuples `(color, r, x, y[, inset])` record exact Swift `ShadowLayer` parameters (convert to CSS via `x y (r*2)px (-inset)px color`, or `0` blur when `r = 0`). `WashStop` centers: `TL=(0,0)`, `TR=(1,0)`, `BR=(1,1)`, `BL=(0,1)`.

---

### 5.2 `classic` — Classic (`ClassicTheme.swift:1-9`, `Ink.swift:71-133`)

- **Summary:** `"Woozy Todo's own look: grey ground, white sheets, blue."` | **Category:** `minimal` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.2`, `boldWeight: .bold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 7, control: 10, card: 12, box: 14, sheet: 16, modal: 24`
- **Ground:** `.flat(sidebar)` (both Light/Dark/IC)
- **Toast:** `nil` (uses standard `MailInk` floating card)
- **Home (`deepColour`):** Derived from `ink.accent` HSL (`s = min(s, 0.55)`, `l = light ? 0.22 : 0.16`) → Light: `#193357` → `#0B182B`; Dark: `#12263F` → `#08121F`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#000000 @ 0.92` | `#000000` | `#FFFFFF @ 0.95` | `#FFFFFF` |
| `secondary` | `#000000 @ 0.72` | `#000000 @ 0.85` | `#FFFFFF @ 0.72` | `#FFFFFF @ 0.85` |
| `accent` / `accentText` | `#0058D0` | `#0058D0` | `#78B4FF` | `#78B4FF` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#000000` | `#000000` |
| `amber` | `#9C5400` | `#9C5400` | `#FFBE5A` | `#FFBE5A` |
| `red` | `#BE1E1E` | `#BE1E1E` | `#FF8278` | `#FF8278` |
| `green` | `#148C46` | `#148C46` | `#46D778` | `#46D778` |
| `surface` | `#FAFAFC` | `#FAFAFC` | `#1C1C1E` | `#1C1C1E` |
| `sidebar` | `#F0F0F4` | `#F0F0F4` | `#151517` | `#151517` |
| `paper` | `#FFFFFF` | `#FFFFFF` | `#222225` | `#222225` |
| `raised` | `#FFFFFF` | `#FFFFFF` | `#28282B` | `#28282B` |
| `card` / `wash` | `#000000 @ 0.05` | `#000000 @ 0.05` | `#FFFFFF @ 0.08` | `#FFFFFF @ 0.08` |
| `hover` (`wash @ 0.6`) | `#000000 @ 0.03` | `#000000 @ 0.03` | `#FFFFFF @ 0.048` | `#FFFFFF @ 0.048` |
| `selection` | `#000000 @ 0.085` | `#000000 @ 0.16` | `#FFFFFF @ 0.13` | `#FFFFFF @ 0.22` |
| `buttonFill` | `#000000 @ 0.08` | `#000000 @ 0.14` | `#FFFFFF @ 0.14` | `#FFFFFF @ 0.24` |
| `rim` | `#000000 @ 0.10` | `#000000 @ 0.42` | `#FFFFFF @ 0.10` | `#FFFFFF @ 0.30` |
| `rule` | `#000000 @ 0.12` | `#000000 @ 0.45` | `#FFFFFF @ 0.14` | `#FFFFFF @ 0.40` |
| `shadow` | `#000000` | `#000000` | `#000000` | `#000000` |
| `veil` | `#000000 @ 0.06` | `#000000 @ 0.28` | `#000000 @ 0.18` | `#000000 @ 0.40` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#0070E0", "#8850D0", "#008C96", "#4854C8", "#5A697D", "#706480", "#A046B4", "#0082BE"]`
- **Dots (Dark):** `["#64AAFF", "#B48CFF", "#50CDD2", "#8C96FF", "#96A5B9", "#B4A8C8", "#CD82DC", "#82C8F0"]`
- **Sheet:** `edge: rim`, `edgeWidth: hairline`, `glass: nil`, `shadows: [(#000000 @ dark?0.35:0.07, r:5, x:0, y:1)]`
- **Shadows:** `object: []` | `floating: [(#000000 @ dark?0.50:0.16, r:18, x:0, y:6), (#000000 @ 0.08, r:2, x:0, y:1)]` | `modal: [(#000000 @ dark?0.55:0.26, r:32, x:0, y:16), (#000000 @ 0.08, r:3, x:0, y:2)]`

---

### 5.3 `bento` — Bento (`BentoTheme.swift:1-101`)

- **Summary:** `"Frosted glass over a pastel wash, with a green accent."` | **Category:** `glass` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** `families: ["Satoshi", "Satoshi Variable"]`, `fallback: .default`, `titleTracking: -0.5`, `boldWeight: .semibold`. **Windows stack:** `"Satoshi", "Satoshi Variable", "Segoe UI Variable Text", "Segoe UI", sans-serif`.
- **Radii:** `compact: 8, control: 10, card: 16, box: 16, sheet: 24, modal: 24`
- **Home (`deepColour`):** Light `#3A3150` → `#1C1727`; Dark `#2A2338` → `#14101B`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#2A2233` | `#1E1826` | `#F1EEF6` | `#FFFFFF` |
| `secondary` | `#575064` | `#3F3849` | `#C3BCD1` | `#DCD7E4` |
| `accent` | `#2B7553` | `#1A5A3D` | `#2E7D58` | `#1F6B48` |
| `accentText` | `#1F6646` | `#1A5A3D` | `#7FD9A8` | `#A4F0C8` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#834C00` | `#6E4300` | `#F2B65C` | `#FFC56B` |
| `red` | `#AE242A` | `#9A1B14` | `#FF8E8A` | `#FF9B93` |
| `green` | `#21734A` | `#195C3B` | `#86DBAA` | `#A6E6C1` |
| `surface` | `#F6F4FA` | `#F6F4FA` | `#1E1B26` | `#1E1B26` |
| `sidebar` | `#F4F2F8` | `#F4F2F8` | `#14121B` | `#14121B` |
| `paper` | `#FFFFFF` | `#FFFFFF` | `#1E1B26` | `#1E1B26` |
| `raised` | `#FFFFFF` | `#FFFFFF` | `#2A2634` | `#2A2634` |
| `card` | `#C9A3E6 @ 0.22` | `#F7F0FA` | `#C9A8F0 @ 0.10` | `#1B1624` |
| `wash` | `#2A2233 @ 0.05` | `#2A2233 @ 0.10` | `#F1EEF6 @ 0.08` | `#F1EEF6 @ 0.16` |
| `hover` | `#2A2233 @ 0.04` | `#2A2233 @ 0.04` | `#F1EEF6 @ 0.06` | `#F1EEF6 @ 0.06` |
| `selection` | `#2A2233 @ 0.08` | `#2A2233 @ 0.14` | `#F1EEF6 @ 0.13` | `#F1EEF6 @ 0.22` |
| `buttonFill` | `#2A2233 @ 0.08` | `#2A2233 @ 0.14` | `#F1EEF6 @ 0.13` | `#F1EEF6 @ 0.22` |
| `rim` | `#3C285A @ 0.08` | `#8A8496` | `#FFFFFF @ 0.07` | `#8C869A` |
| `rule` | `#2A2233 @ 0.10` | `#8A8496` | `#F1EEF6 @ 0.12` | `#8C869A` |
| `shadow` | `#3C285A` | `#3C285A` | `#000000` | `#000000` |
| `veil` | `#1E1628 @ 0.16` | `#1E1628 @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#5B7CF0", "#9B6BE0", "#E0607E", "#4560C8", "#9C96A8", "#7A4FB5", "#F08A2E", "#8C6A14"]`
- **Dots (Dark):** `["#7D97F5", "#B48CEB", "#F09AB5", "#9DB0FF", "#A9A2B8", "#C6A5F2", "#F2A57C", "#E0C06A"]`
- **Ground (non-IC 4-corner wash; IC `.flat(sidebar)`):**
  - Light: `TL #D5DFFB (0.8×0.7)`, `TR #FADDD3 (0.7×0.65)`, `BR #F9EBC4 (0.8×0.7)`, `BL #E6D5F5 (0.7×0.7)`
  - Dark: `TL #232A52 (0.8×0.7)`, `TR #3D2230 (0.7×0.65)`, `BR #352D18 (0.8×0.7)`, `BL #30224A (0.7×0.7)`
- **Sheet:**
  - Non-IC: `edge: dark ? #FFFFFF @ 0.16 : #FFFFFF @ 0.90`, `edgeWidth: 1`, `glass: dark ? #E9DEFF @ 0.07 : #FFFFFF @ 0.46`, `shadows: [(shade @ dark?0.35:0.10, r:24, x:0, y:12)]`
  - IC: `edge: dark ? #8C869A : #8A8496`, `edgeWidth: 1`, `glass: nil`, `shadows: float_IC`
- **Shadows (`shade = dark ? #000000 : #3C285A`):**
  - `object`: non-IC `[(shade @ dark?0.60:0.22, r:11, x:0, y:8, inset:6)]`; IC `[]`
  - `floating`: non-IC `[(shade @ dark?0.20:0.04, r:2, x:0, y:2), (shade @ dark?0.55:0.16, r:16, x:0, y:14, inset:10), (shade @ dark?0.50:0.18, r:32, x:0, y:32, inset:28)]`; IC `[(#000000 @ 0.25, r:12, x:0, y:8, inset:12)]`
  - `modal`: non-IC `[(shade @ dark?0.50:0.12, r:32, x:0, y:24)] + floating`; IC `floating`
- **Toast:**
  - Light: `fill:#221C2A`, `text:#F4F2F8`, `action:#7EE0AE`, `danger:#FF9B93`, `done:#7EE0AE`, `edge:#FFFFFF @ 0.08` (IC: `fill:#111312`, `edge:#8A8496`)
  - Dark: `fill:#3A3546`, `text:#F1EEF6`, `action:#7EE0AE`, `danger:#FF9B93`, `done:#7EE0AE`, `edge:#FFFFFF @ 0.08` (IC: `fill:#4A4D4C`, `action:#A4F0C8`, `danger:#FFC2BC`, `done:#A4F0C8`, `edge:#8C869A`)

---

### 5.4 `graphite` — Graphite (`GraphiteTheme.swift:1-54`)

- **Summary:** `"Always dark: charcoal panels, hairlines and a soft blue."` | **Category:** `minimal` | **Always dark:** **Yes** | **Locks:** `appearance` | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.3`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 7, control: 10, card: 12, box: 12, sheet: 12, modal: 16`
- **Ground:** `.flat(#1C1C1F)` | **Toast:** `nil` | **Home (`deepColour`):** `#2C2C31` → `#151518`.

| Token | Dark | Dark + IC | Token | Dark | Dark + IC |
|---|---|---|---|---|---|
| `primary` | `#FFFFFF @ 0.92` | `#FFFFFF` | `surface` / `paper` | `#232326` | `#232326` |
| `secondary` | `#ADADB4` | `#D0D0D5` | `sidebar` | `#1C1C1F` | `#1C1C1F` |
| `accent` | `#3168D4` | `#3168D4` | `raised` | `#2E2E33` | `#2E2E33` |
| `accentText` | `#7EADFF` | `#A8C8FF` | `card` | `#2A2A2E` | `#2A2A2E` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `wash` | `#FFFFFF @ 0.06` | `#FFFFFF @ 0.12` |
| `amber` | `#F5B24A` | `#F5B24A` | `hover` | `#FFFFFF @ 0.05` | `#FFFFFF @ 0.05` |
| `red` | `#FF7A70` | `#FF7A70` | `selection` | `#FFFFFF @ 0.11` | `#FFFFFF @ 0.20` |
| `green` | `#5BD27A` | `#5BD27A` | `buttonFill` | `#FFFFFF @ 0.10` | `#FFFFFF @ 0.20` |
| `rim` | `#FFFFFF @ 0.08` | `#8E8E95` | `rule` | `#FFFFFF @ 0.09` | `#8E8E95` |
| `shadow` | `#000000` | `#000000` | `veil` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | | | |

- **Dots:** `["#2F8CFF", "#BF6AF2", "#3CC8B4", "#6E6CF0", "#9A9AA2", "#C08FB0", "#F0508A", "#5CC8F0"]`
- **Sheet:** `edge: ic ? #8E8E95 : #FFFFFF @ 0.07`, `edgeWidth: ic ? 1 : 0.5`, `glass: nil`, `shadows: [(#000000 @ 0.35, r:6, x:0, y:2)]`
- **Shadows:** `object: []` | `floating: [(#000000 @ ic?0.50:0.55, r:16, x:0, y:8), (#000000 @ 0.30, r:2, x:0, y:1)]` | `modal: [(#000000 @ 0.60, r:30, x:0, y:16), (#000000 @ 0.30, r:3, x:0, y:2)]`

---

### 5.5 `amber-glass` — Amber Glass (`AmberGlassTheme.swift:1-71`)

- **Summary:** `"Frosted cream glass over a warm apricot glow, orange."` | **Category:** `glass` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.3`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 8, control: 12, card: 16, box: 18, sheet: 20, modal: 24`
- **Toast:** `nil` | **Home (`deepColour`):** Light `#5A3A24` → `#2C1C10`; Dark `#3E2818` → `#1E130B`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#2B1D12` | `#1A0F06` | `#F6EADB` | `#FFFFFF` |
| `secondary` | `#5C4836` | `#4A3826` | `#CDB8A2` | `#E2D2C0` |
| `accent` | `#F59A23` | `#E08510` | `#F59A23` | `#F59A23` |
| `accentText` | `#833F02` | `#7A3C00` | `#FFB45C` | `#FFD09A` |
| `onAccent` | `#24160A` | `#24160A` | `#24160A` | `#24160A` |
| `amber` | `#7A4600` | `#6E4000` | `#FFC870` | `#FFC870` |
| `red` | `#A32A14` | `#9A1F10` | `#FF8A75` | `#FF8A75` |
| `green` | `#2E7D3A` | `#1E6A2A` | `#86D48E` | `#86D48E` |
| `surface` | `#FBF2E6` | `#FBF2E6` | `#2A1E15` | `#2A1E15` |
| `sidebar` | `#F4E2C8` | `#F4E2C8` | `#1E140C` | `#1E140C` |
| `paper` | `#FCF5EC` | `#FCF5EC` | `#2A1E15` | `#2A1E15` |
| `raised` | `#FFF9F1` | `#FFF9F1` | `#34261B` | `#34261B` |
| `card` | `#FFFFFF @ 0.50` | `#FFFFFF @ 0.90` | `#FFE8CC @ 0.07` | `#FFE8CC @ 0.10` |
| `wash` | `#5A3A1E @ 0.06` | `#5A3A1E @ 0.11` | `#FFE8CC @ 0.07` | `#FFE8CC @ 0.14` |
| `hover` | `#5A3A1E @ 0.05` | `#5A3A1E @ 0.05` | `#FFE8CC @ 0.06` | `#FFE8CC @ 0.06` |
| `selection` | `#5A3A1E @ 0.10` | `#5A3A1E @ 0.16` | `#FFE8CC @ 0.13` | `#FFE8CC @ 0.22` |
| `buttonFill` | `#5A3A1E @ 0.09` | `#5A3A1E @ 0.15` | `#FFE8CC @ 0.11` | `#FFE8CC @ 0.20` |
| `rim` | `#FFFFFF @ 0.75` | `#8A7360` | `#FFE8CC @ 0.12` | `#A08A75` |
| `rule` | `#5A3A1E @ 0.13` | `#8A7360` | `#FFE8CC @ 0.13` | `#A08A75` |
| `shadow` | `#7A3E08` | `#7A3E08` | `#000000` | `#000000` |
| `veil` | `#3A2410 @ 0.16` | `#3A2410 @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#1E6FE8", "#9B51E0", "#1F9E89", "#4B5BD6", "#8A7B6E", "#B07A9A", "#D9468A", "#1B9BD1"]`
- **Dots (Dark):** `["#6AA8FF", "#C394F0", "#5CCBB4", "#8F98F5", "#BBA894", "#D7A0BE", "#F07EAE", "#62C3EE"]`
- **Ground (non-IC wash; IC `.flat(sidebar)`):**
  - Light: `TL #F8CFA8 (0.8×0.7)`, `TR #FBEBD5 (0.6×0.6)`, `BR #F7D8B2 (0.7×0.6)`, `BL #F7C29C (0.7×0.7)`
  - Dark: `TL #3A2210 (0.8×0.7)`, `TR #2A1A10 (0.6×0.6)`, `BR #45260F (0.7×0.6)`, `BL #4A2A12 (0.7×0.7)`
- **Sheet:** `edge: ic ? edgeIC : (dark ? #FFE8CC @ 0.12 : #FFFFFF @ 0.80)`, `edgeWidth: ic ? 1 : 0.75`, `glass: ic ? nil : (dark ? #FFE8CC @ 0.07 : #FFFFFF @ 0.52)`, `shadows: ic ? [] : [(shadow @ dark?0.30:0.08, r:20, x:0, y:8)]`
- **Shadows:** `object: ic ? [] : [(shadow @ dark?0.40:0.10, r:8, x:0, y:3)]` | `floating: [(shadow @ dark?0.50:0.16, r:20, x:0, y:8), (shadow @ dark?0.30:0.06, r:2, x:0, y:1)]` | `modal: [(shadow @ dark?0.60:0.22, r:32, x:0, y:16), (shadow @ dark?0.30:0.06, r:3, x:0, y:2)]`

---

### 5.6 `noir` — Noir (`NoirTheme.swift:1-82`)

- **Summary:** `"Black, hairlines, thin capitals and one red."` | **Category:** `editorial` | **Always dark:** No | **Locks:** none | **Style theme:** Yes
- **Font:** `families: ["Helvetica Neue"]`, `fallback: .default`, `titleTracking: 0`, `boldWeight: .medium`. **Windows stack:** `"Helvetica Neue", "Inter", "Segoe UI Variable Display", "Arial", sans-serif`.
- **Radii:** `0, 0, 0, 0, 0, 0` | **Ground:** `.flat(#FFFFFF)` (light) / `.flat(#000000)` (dark) | **Shadows:** ALL `[]` | **Home:** `.ground`

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#000000` | `#000000` | `#FFFFFF` | `#FFFFFF` |
| `secondary` | `#000000 @ 0.64` | `#000000 @ 0.82` | `#FFFFFF @ 0.64` | `#FFFFFF @ 0.82` |
| `accent` | `#D40F26` | `#D40F26` | `#E3051F` | `#E3051F` |
| `accentText` / `red` | `#C20D21` | `#C20D21` | `#F5142D` | `#F5142D` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#76561A` | `#76561A` | `#D9B36A` | `#D9B36A` |
| `green` | `#2B6A3D` | `#2B6A3D` | `#8CC09A` | `#8CC09A` |
| `surface`/`sidebar`/`paper`/`raised` | `#FFFFFF` | `#FFFFFF` | `#000000` | `#000000` |
| `card` | `transparent` | `transparent` | `transparent` | `transparent` |
| `wash` | `#000000 @ 0.06` | `#000000 @ 0.12` | `#FFFFFF @ 0.06` | `#FFFFFF @ 0.12` |
| `hover` | `#000000 @ 0.06` | `#000000 @ 0.06` | `#FFFFFF @ 0.06` | `#FFFFFF @ 0.06` |
| `selection` | `#000000 @ 0.14` | `#000000 @ 0.22` | `#FFFFFF @ 0.14` | `#FFFFFF @ 0.22` |
| `buttonFill` | `#000000 @ 0.10` | `#000000 @ 0.18` | `#FFFFFF @ 0.10` | `#FFFFFF @ 0.18` |
| `rim` | `#000000 @ 0.28` | `#000000 @ 0.70` | `#FFFFFF @ 0.28` | `#FFFFFF @ 0.70` |
| `rule` | `#000000 @ 0.24` | `#000000 @ 0.60` | `#FFFFFF @ 0.24` | `#FFFFFF @ 0.60` |
| `shadow` | `#000000` | `#000000` | `#000000` | `#000000` |
| `veil` | `#FFFFFF @ 0.72` | `#FFFFFF @ 0.72` | `#000000 @ 0.72` | `#000000 @ 0.72` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (monochrome tones):** Light `["#000000", "#4C4C4C", "#737373", "#262626", "#595959", "#8C8C8C", "#383838", "#666666"]` (`[0, 0.3, 0.45, 0.15, 0.35, 0.55, 0.22, 0.4]`); Dark `["#FFFFFF", "#C7C7C7", "#999999", "#E6E6E6", "#B2B2B2", "#808080", "#D9D9D9", "#A6A6A6"]` (`[1, 0.78, 0.6, 0.9, 0.7, 0.5, 0.85, 0.65]`).
- **Sheet:** `edge: primary @ (ic ? 0.70 : 0.28)`, `edgeWidth: ic ? 1 : 0.5`, `glass: nil`, `shadows: []`
- **Toast (inverted block):** Light `fill:#000000, text:#FFFFFF, action:#FFFFFF, danger:#F5142D, done:#FFFFFF, edge:clear`; Dark `fill:#FFFFFF, text:#000000, action:#000000, danger:#C20D21, done:#000000, edge:clear`
- **Style:** `display: { weight: 300, scale: 1.25, uppercase: true, tracking: 0.012, lineSpacing: 0 }`, `label: { weight: 400, uppercase: true, tracking: 0.02 }`, `controls: .lined`, `primary: .dot`, `cards: .ruled`, `rowRules: true`, `selection: .inverted`, `focus: .outline`, `iconWeight: 300`, `links: .underlinedInk`, `greyscale: true`, `grain: ic ? 0 : 0.07`, `dots: .ink`, `homePanel: .ground`.

---

### 5.7 `editorial` — Broadsheet (`EditorialTheme.swift:1-96`)

- **Summary:** `"Black ink on newsprint, set in serif columns."` | **Category:** `editorial` | **Always dark:** No | **Locks:** `corners` (`squareShapes`) | **Style theme:** Yes
- **Font:** `families: ["Charter"]`, `fallback: .serif`, `titleTracking: -0.3`, `boldWeight: .bold`. **Windows stack:** Body/Display: `"Charter", "Georgia", "Cambria", "Times New Roman", serif`; Labels (`serifRoles: [.label]` + `smallCapsLabels`): `"Cambria", "Palatino Linotype", "Georgia", serif`.
- **Radii:** `0, 0, 0, 0, 0, 0` | **Ground:** `.flat(paper)` | **Shadows:** ALL `[]` | **Home:** `.ground`

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary`/`accent`/`accentText` | `#141210` | `#141210` | `#EDE6D6` | `#EDE6D6` |
| `secondary` | `#141210 @ 0.72` | `#141210 @ 0.86` | `#EDE6D6 @ 0.72` | `#EDE6D6 @ 0.86` |
| `onAccent` | `#F3EFE6` | `#F3EFE6` | `#131210` | `#131210` |
| `amber` | `#7A5410` | `#7A5410` | `#D8B46A` | `#D8B46A` |
| `red` | `#B0151B` | `#B0151B` | `#FF8A7A` | `#FF8A7A` |
| `green` | `#2F5B3A` | `#2F5B3A` | `#9CC4A2` | `#9CC4A2` |
| `surface`/`sidebar`/`paper` | `#F3EFE6` | `#F3EFE6` | `#131210` | `#131210` |
| `raised` | `#FAF8F3` | `#FAF8F3` | `#1C1A17` | `#1C1A17` |
| `card` | `transparent` | `transparent` | `transparent` | `transparent` |
| `wash` | `#141210 @ 0.06` | `#141210 @ 0.12` | `#EDE6D6 @ 0.06` | `#EDE6D6 @ 0.12` |
| `hover` | `#141210 @ 0.045` | `#141210 @ 0.045` | `#EDE6D6 @ 0.045` | `#EDE6D6 @ 0.045` |
| `selection` | `#141210 @ 0.08` | `#141210 @ 0.16` | `#EDE6D6 @ 0.08` | `#EDE6D6 @ 0.16` |
| `buttonFill` | `#141210 @ 0.07` | `#141210 @ 0.16` | `#EDE6D6 @ 0.07` | `#EDE6D6 @ 0.16` |
| `rim` | `#141210 @ 0.55` | `#141210 @ 0.80` | `#EDE6D6 @ 0.55` | `#EDE6D6 @ 0.80` |
| `rule` | `#141210 @ 0.24` | `#141210 @ 0.60` | `#EDE6D6 @ 0.24` | `#EDE6D6 @ 0.60` |
| `shadow` | `#000000` | `#000000` | `#000000` | `#000000` |
| `veil` | `#141210 @ 0.14` | `#141210 @ 0.30` | `#000000 @ 0.40` | `#000000 @ 0.50` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#141210", "#46413A", "#625C53", "#2D2924", "#534E46", "#766F65", "#3A362F", "#5A544B"]`
- **Dots (Dark):** `["#EDE6D6", "#C9C1B1", "#A69F91", "#DCD4C4", "#B7AFA0", "#958E81", "#D2CABA", "#AEA798"]`
- **Sheet:** `edge: clear`, `edgeWidth: 0`, `glass: nil`, `shadows: []` (panes separated by `ColumnRule`)
- **Toast:** Light `fill:#141210, text:#F3EFE6, action:#F3EFE6, danger:#FF8A7A, done:#F3EFE6, edge:clear`; Dark `fill:#EDE6D6, text:#131210, action:#131210, danger:#B0151B, done:#131210, edge:clear`
- **Style:** `display: { weight: 700, scale: 1.25, tracking: -0.02, lineSpacing: 0 }`, `label: { tracking: 0.02 }`, `controls: .lined`, `primary: .filled`, `cards: .ruled`, `rowRules: true`, `selection: .bar`, `focus: .outline`, `iconWeight: 400`, `links: .underlinedInk`, `greyscale: true`, `grain: 0`, `dots: .ink`, `homePanel: .ground`, `serifRoles: [.label]`, `smallCapsLabels: true`, `headRule: ic ? 3 : 2`, `halftone: ic ? 0 : 0.16`, `squareShapes: true`, `columnRules: true`, `printedMarks: true`.

---

### 5.8 `riso` — Riso (`RisoTheme.swift:1-176`)

- **Summary:** `"A two-ink print: floods of blue, orange blocks, paper words."` | **Category:** `retro` | **Always dark:** No | **Locks:** `surface`, `selection` (`flood`) | **Style theme:** Yes
- **Font:** `families: ["Avenir Next"]`, `fallback: .rounded`, `titleTracking: -0.1`, `boldWeight: .heavy`. **Windows stack:** `"Avenir Next", "Avenir", "Century Gothic", "Segoe UI Variable Text", "Segoe UI", sans-serif`.
- **Radii:** `compact: 3, control: 4, card: 4, box: 6, sheet: 6, modal: 8` | **Ground:** `.flat(sidebar)` (+ `floodPane()` on list/calendar/projects columns) | **Shadows:** ALL `[]` | **Home:** `.ground`
- **Core Spot Inks:** `cream = #FBF8F1`, `blueInk = #2337B4`, `orange = #FF6C2F`, `overprint = #231721`

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#2337B4` | `#2337B4` | `#A9B5FF` | `#A9B5FF` |
| `secondary` | `#2337B4 @ 0.84` | `#2337B4 @ 0.92` | `#A9B5FF @ 0.84` | `#A9B5FF @ 0.92` |
| `accent` | `#FF6C2F` | `#FF6C2F` | `#FF6C2F` | `#FF6C2F` |
| `accentText` | `#B8330A` | `#B8330A` | `#FF8A5C` | `#FF8A5C` |
| `onAccent` | `#231721` | `#231721` | `#231721` | `#231721` |
| `amber` | `#B2410A` | `#B2410A` | `#F5B55A` | `#F5B55A` |
| `red` | `#B4124E` | `#B4124E` | `#FF8FB4` | `#FF8FB4` |
| `green` | `#1B6B50` | `#1B6B50` | `#6FD6AE` | `#6FD6AE` |
| `surface`/`paper`/`raised` | `#FBF8F1` | `#FBF8F1` | `#161A2E` | `#161A2E` |
| `sidebar` | `#F1EADB` | `#F1EADB` | `#0E1122` | `#0E1122` |
| `card` (computed `screen`) | `#FBE7DA` (`#FF6C2F` 12% on `#FBF8F1`) | `#FBE7DA` | `#1C276A` (`#2337B4` 45% on `#161A2E`) | `#1C276A` |
| `wash` | `#FF6C2F @ 0.16` | `#FF6C2F @ 0.22` | `#2337B4 @ 0.45` | `#2337B4 @ 0.55` |
| `hover` | `#2337B4 @ 0.06` | `#2337B4 @ 0.06` | `#A9B5FF @ 0.10` | `#A9B5FF @ 0.10` |
| `selection` | `#2337B4 @ 0.12` | `#2337B4 @ 0.16` | `#A9B5FF @ 0.11` | `#A9B5FF @ 0.14` |
| `buttonFill` | `#2337B4 @ 0.13` | `#2337B4 @ 0.22` | `#A9B5FF @ 0.13` | `#A9B5FF @ 0.22` |
| `rim` | `#2337B4 @ 0.85` | `#2337B4` | `#A9B5FF @ 0.85` | `#A9B5FF` |
| `rule` | `#2337B4 @ 0.30` | `#2337B4 @ 0.75` | `#A9B5FF @ 0.30` | `#A9B5FF @ 0.75` |
| `shadow` | `#000000` | `#000000` | `#000000` | `#000000` |
| `veil` | `#231721 @ 0.50` | `#231721 @ 0.50` | `#231721 @ 0.62` | `#231721 @ 0.62` |
| `hairline` | `0.75` | `1` | `0.75` | `1` |

- **Dots (computed via `risoDots`, `RisoTheme.swift:163-175`):**
  - Light: `["#2337B4", "#23276B", "#7984CC", "#233094", "#8F86B0", "#846983", "#4E3852", "#A5ABD9"]`
  - Dark: `["#A9B5FF", "#C39FC1", "#6E77AB", "#B4ABE4", "#73688A", "#906E82", "#BC848F", "#515882"]`
- **Sheet:** `edge: dark ? #A9B5FF @ 0.60 : #2337B4`, `edgeWidth: ic ? 2 : 1.5`, `glass: nil`, `shadows: []`, **`edgeOnTop: true`**
- **Toast:** `fill:#2337B4, text:#FBF8F1, action:#FFBC9E, danger:#FFC2D2, done:#A8EFCB, edge:clear` (same in Light & Dark)
- **Flood (`risoFlood`, `RisoTheme.swift:108-130`):**
  - `block`: Light `#2337B4` / Dark `#1E2C8E` | `deep`: Light `#1A2A8C` / Dark `#141E66`
  - `words`: `#FBF8F1`, `notes`: `ic ? 0.94 : 0.86`, `mark`: `#FF6C2F`, `onMark`: `#231721`, `accentWords`: `#FFBC9E`
  - `red`: `#FFC2D2`, `amber`: `#FFD58A`, `green`: `#A8EFCB`, `rule`: `#FBF8F1 @ (ic ? 0.60 : 0.30)`, `grain`: `ic ? 0 : 0.11`
  - `dots`: `["#FBF8F1", "#FFBC9E", "#A9B8FF", "#D3DAFF", "#C9C4D8", "#FFDCCB", "#FF6C2F", "#E6EBFF"]`
  - `open`: `InkBlock(colour:#FF6C2F, words:#231721, notes:1, edge:clear)`
  - `events`: `first: (#FBF8F1, #2337B4)`, `second: (#FF6C2F, #231721, notes:0.86)`, `firstScreen: (deep, #FBF8F1, edge:#A9B8FF)`, `secondScreen: (deep, #FBF8F1, edge:#FFBC9E)`, `firstTint: #A9B8FF`, `secondTint: #FFBC9E`
- **Sheet `EventInks` (`risoEvents`, `RisoTheme.swift:135-153`):**
  - Light: `first: (#2337B4, #FBF8F1, notes:0.86)`, `second: (#FF6C2F, #231721, notes:0.86)`, `firstScreen: (#BFC2E0, #2337B4)`, `secondScreen: (#FCCEB7, #231721, notes:0.86)`, `firstTint: #848ECF`, `secondTint: #FE8F60`
  - Dark: `first: (#2337B4, #FBF8F1, notes:0.86)`, `second: (#FF6C2F, #231721, notes:0.86)`, `firstScreen: (#161A2E, #A9B5FF, edge:#6F7FE0)`, `secondScreen: (#161A2E, #FF8A5C, edge:#FF6C2F)`, `firstTint: #7F8EF0`, `secondTint: #FF8A5C`
- **Style:** `display: { weight: 800, scale: 1.0, tracking: -0.02 }`, `label: { weight: 700, scale: 0.93, tracking: 0 }`, `controls: .filled`, `primary: .filled`, `cards: .filled`, `selection: .inverted`, `focus: .ring`, `iconWeight: 600`, `links: .accent`, `grain: ic ? 0 : 0.09`, `homePanel: .ground`, `duotone: true`, `knockout: true`, `flood`, `eventInks`, `blockSegments: true`, `flatTools: true`.

---

### 5.9 `terminal` — Terminal (`TerminalTheme.swift:1-82`)

- **Summary:** `"Green on black in a monospaced face, like a shell window."` | **Category:** `minimal` *(note: `Theme.swift:55`)* | **Always dark:** **Yes** | **Locks:** `appearance`, `corners` | **Style theme:** Yes
- **Font:** `families: ["Menlo"]`, `fallback: .monospaced`, `titleTracking: 0`, `boldWeight: .bold`. **Windows stack:** `"Menlo", "Cascadia Mono", "Consolas", "Courier New", monospace`.
- **Radii:** `0, 0, 0, 0, 0, 0` | **Ground:** `.flat(#000000)` | **Shadows:** ALL `[]` | **Home:** `.ground`

| Token | Dark | Dark + IC | Token | Dark | Dark + IC |
|---|---|---|---|---|---|
| `primary` | `#CDF8D4` | `#FFFFFF` | `surface` / `paper` | `#080C09` | `#080C09` |
| `secondary` | `#8FC49B` | `#BEEBC8` | `sidebar` | `#000000` | `#000000` |
| `accent`/`accentText`/`green` | `#4AF678` | `#4AF678` | `raised` | `#101811` | `#101811` |
| `onAccent` | `#000000` | `#000000` | `card` | `#0D130E` | `#0D130E` |
| `amber` | `#FFC850` | `#FFC850` | `wash` / `hover` | `#4AF678 @ 0.08` | `#4AF678 @ 0.08` |
| `red` | `#FFA096` | `#FFA096` | `selection` | `#4AF678 @ 0.22` | `#4AF678 @ 0.22` |
| `rim` | `#4AF678 @ 0.35` | `#4AF678 @ 0.70` | `buttonFill` | `#4AF678 @ 0.14` | `#4AF678 @ 0.25` |
| `rule` | `#4AF678 @ 0.28` | `#4AF678 @ 0.60` | `shadow` | `#000000` | `#000000` |
| `veil` | `#000000 @ 0.70` | `#000000 @ 0.70` | `hairline` | `1` | `1` |

- **Dots:** `["#6CA8FF", "#D68CFF", "#5FD7D7", "#E5C07B", "#FF8F70", "#A8B8AC", "#FF87C8", "#5FD7AF"]`
- **Sheet:** `edge: #4AF678 @ (ic ? 0.70 : 0.30)`, `edgeWidth: 1`, `glass: nil`, `shadows: []`
- **Toast:** `fill:#CDF8D4, text:#000000, action:#004D1A, danger:#8A0000, done:#004D1A, edge:clear`
- **Style:** `display: { weight: 700, scale: 0.92, tracking: 0 }`, `label: { weight: 700, scale: 0.88, tracking: 0 }`, `body: { scale: 0.88, tracking: 0 }`, `controls: .filled`, `primary: .filled`, `cards: .ruled`, `selection: .inverted`, `focus: .outline`, `iconWeight: 600`, `links: .accent`, `homePanel: .ground`, `squareShapes: true`.

---

### 5.10 `neubrutal` — Neubrutal (`NeubrutalTheme.swift:1-165`)

- **Summary:** `"Yellow, thick outlines, hard shadows and flat colour."` | **Category:** `retro` | **Always dark:** No | **Locks:** `corners`, `surface`, `selection` | **Style theme:** Yes
- **Font:** `families: ["Avenir Next"]`, `fallback: .default`, `titleTracking: -0.3`, `boldWeight: .bold`, **`mediumForRegular: true`**. **Windows stack:** `"Avenir Next", "Avenir", "Century Gothic", "Segoe UI Variable Text", "Segoe UI", sans-serif`.
- **Radii:** `compact: 2, control: 4, card: 6, box: 6, sheet: 8, modal: 10` | **Ground:** `.flat(#FFD93D)` (light) / `.flat(#141414)` (dark) | **Home:** `.ground` (keeps solid `ink.card` fill on Home cards because `outline != nil`)

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` / `rim` / `rule` | `#111111` | `#111111` | `#F5EFE3` | `#F5EFE3` |
| `secondary` | `#45403A` | `#2E2A25` | `#C9C1B2` | `#E2DACB` |
| `accent` | `#A685FF` | `#A685FF` | `#B49BFF` | `#B49BFF` |
| `accentText` | `#5A2FC2` | `#5A2FC2` | `#C4B0FF` | `#C4B0FF` |
| `onAccent` | `#000000` | `#000000` | `#000000` | `#000000` |
| `amber` | `#7A4300` | `#7A4300` | `#FFC15A` | `#FFC15A` |
| `red` | `#B3150C` | `#B3150C` | `#FF8A7A` | `#FF8A7A` |
| `green` | `#1C7036` | `#1C7036` | `#6EDB8F` | `#6EDB8F` |
| `surface` / `paper` | `#FFFBF0` | `#FFFBF0` | `#1F1E1C` | `#1F1E1C` |
| `sidebar` | `#FFD93D` | `#FFD93D` | `#141414` | `#141414` |
| `raised` | `#FFFFFF` | `#FFFFFF` | `#2A2826` | `#2A2826` |
| `card` | `#7FE3F5` | `#7FE3F5` | `#3B2A80` | `#3B2A80` |
| `selection` | `#FFA238` | `#FFA238` | `#0E4F5C` | `#0E4F5C` |
| `wash` / `hover` | `#111111 @ 0.07` | `#111111 @ 0.07` | `#F5EFE3 @ 0.10` | `#F5EFE3 @ 0.10` |
| `buttonFill` | `#111111 @ 0.12` | `#111111 @ 0.12` | `#F5EFE3 @ 0.16` | `#F5EFE3 @ 0.16` |
| `shadow` (`block`) | `#111111` | `#111111` | `#FFD23F` | `#FFD23F` |
| `veil` | `#FFFFFF @ 0.72` | `#FFFFFF @ 0.72` | `#000000 @ 0.70` | `#000000 @ 0.70` |
| `hairline` | `1.5` | `2` | `1.5` | `2` |

- **Dots (Light):** `["#2F6BFF", "#9B5CFF", "#00A6A6", "#4B4BE0", "#5E6B7A", "#A0789E", "#E0389A", "#12A9E0"]`
- **Dots (Dark):** `["#6E9BFF", "#B98CFF", "#2FD0C8", "#8A8CFF", "#9AA6B4", "#C9A3C6", "#FF6EC0", "#4FC8F5"]`
- **Sheet:** `edge: primary`, `edgeWidth: ic ? 2.5 : 2`, `glass: nil`, `shadows: [(block, r:0, x:6, y:6, inset:0.01)]` (edge drawn on top via `outline != nil`)
- **Hard Shadows (`block = dark ? #FFD23F : #111111`):** `object: 4px 4px 0 0 block` | `floating: 6px 6px 0 0 block` | `modal: 8px 8px 0 0 block` | `style.hardShadow: offset 4, colour block`
- **Toast:** `fill:#FF7AC6, text:#111111, action:#111111, danger:#6E0A00, done:#053016, edge:#111111`
- **Loud Palette (`neubrutalFills`, same in Light & Dark, `words: #111111`, `plain: #FFFFFF`, `openRow: dark ? #6A0E46 : #B8F02E`, `squareMarks: true`):**
  `[{ #FF7AC6, hue:268 }, { #FF7A5C, hue:330 }, { #FFA238, hue:30 }, { #B8F02E, hue:182 }, { #4BE3A6, hue:120 }, { #38D2F2, hue:198 }, { #82A6FF, hue:212 }, { #B99CFF, hue:240 }]`
- **Style:** `display: { weight: 800, scale: 1.12, tracking: -0.015 }`, `label: { weight: 600 }`, `links: .underlinedInk`, `homePanel: .ground`, `squareShapes: true`, `outline: { width: ic ? 2.5 : 2, colour: primary }`, `hardShadow: { offset: 4, colour: block }`, `loud`.

---

### 5.11 `matcha` — Matcha (`MatchaTheme.swift:1-90`)

- **Summary:** `"Frosted rice-paper glass over a soft sage wash, forest green."` | **Category:** `glass` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.3`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 8, control: 11, card: 15, box: 17, sheet: 20, modal: 24`
- **Home (`deepColour`):** Light `#234430` → `#102117`; Dark `#183022` → `#0B1810`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#1B2B1F` | `#0D1910` | `#EEF4EC` | `#FFFFFF` |
| `secondary` | `#415646` | `#2D4232` | `#BCCBB9` | `#D7E4D5` |
| `accent` | `#2C6E46` | `#1F5E39` | `#2E7D4F` | `#276E46` |
| `accentText` | `#1F5E39` | `#185231` | `#88DCA3` | `#A8F0BE` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#784800` | `#693F00` | `#F5C26B` | `#F5C26B` |
| `red` | `#A6241E` | `#961B15` | `#FF938A` | `#FF938A` |
| `green` | `#1E6B40` | `#165934` | `#8EE0A6` | `#8EE0A6` |
| `surface` | `#F7FAF5` | `#F7FAF5` | `#18221B` | `#18221B` |
| `sidebar` | `#E8F0E5` | `#E8F0E5` | `#111914` | `#111914` |
| `paper` | `#F9FCF7` | `#F9FCF7` | `#19241D` | `#19241D` |
| `raised` | `#FCFEFA` | `#FCFEFA` | `#223026` | `#223026` |
| `card` | `#FFFFFF @ 0.56` | `#FFFFFF @ 0.90` | `#E6F2E4 @ 0.07` | `#E6F2E4 @ 0.10` |
| `wash` | `#283A2C @ 0.055` | `#283A2C @ 0.11` | `#E6F2E4 @ 0.07` | `#E6F2E4 @ 0.14` |
| `hover` | `#283A2C @ 0.045` | `#283A2C @ 0.045` | `#E6F2E4 @ 0.06` | `#E6F2E4 @ 0.06` |
| `selection` | `#283A2C @ 0.095` | `#283A2C @ 0.16` | `#E6F2E4 @ 0.13` | `#E6F2E4 @ 0.22` |
| `buttonFill` | `#283A2C @ 0.085` | `#283A2C @ 0.15` | `#E6F2E4 @ 0.11` | `#E6F2E4 @ 0.20` |
| `rim` | `#FFFFFF @ 0.80` | `#637A68` | `#E6F2E4 @ 0.11` | `#88A08D` |
| `rule` | `#283A2C @ 0.12` | `#637A68` | `#E6F2E4 @ 0.13` | `#88A08D` |
| `shadow` | `#1E3324` | `#1E3324` | `#000000` | `#000000` |
| `veil` | `#142619 @ 0.16` | `#142619 @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#1E6AC8", "#7E4EC4", "#168A6E", "#4658C4", "#687C6C", "#9C6886", "#C64272", "#1A84A8"]`
- **Dots (Dark):** `["#6CB4F5", "#BA98EB", "#6AD4B4", "#909DF5", "#A4B5A7", "#D49EBE", "#EB86A6", "#6EC8E0"]`
- **Ground (non-IC wash; IC `.flat(sidebar)`):**
  - Light: `TL #D3E6CE (0.8×0.7)`, `TR #F2F0DF (0.7×0.65)`, `BR #E1ECD8 (0.75×0.65)`, `BL #CEE1C9 (0.7×0.7)`
  - Dark: `TL #1C3325 (0.8×0.7)`, `TR #1D2820 (0.65×0.6)`, `BR #273522 (0.75×0.65)`, `BL #192C23 (0.7×0.7)`
- **Sheet:** `edge: ic ? edgeIC : (dark ? #E6F2E4 @ 0.14 : #FFFFFF @ 0.85)`, `edgeWidth: ic ? 1 : 0.75`, `glass: ic ? nil : (dark ? #E6F2E4 @ 0.07 : #FFFFFF @ 0.56)`, `shadows: ic ? [] : [(shadow @ dark?0.34:0.08, r:22, x:0, y:10)]`
- **Shadows:** `object: ic ? [] : [(shadow @ dark?0.42:0.10, r:8, x:0, y:3)]` | `floating: [(shadow @ dark?0.52:0.15, r:20, x:0, y:8), (shadow @ dark?0.30:0.05, r:2, x:0, y:1)]` | `modal: [(shadow @ dark?0.62:0.22, r:32, x:0, y:16), (shadow @ dark?0.30:0.06, r:3, x:0, y:2)]`
- **Toast:** `fill: dark ? #28382D : #1B2B1F`, `text: #F1F7EF`, `action: #8FE3AC`, `danger: #FFA098`, `done: #8FE3AC`, `edge: ic ? edgeIC : #FFFFFF @ 0.10`

---

### 5.12 `nordic` — Nordic (`NordicTheme.swift:1-89`)

- **Summary:** `"Crisp frost glass over glacial mist, steel blue."` | **Category:** `glass` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.35`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 7, control: 10, card: 13, box: 15, sheet: 18, modal: 22`
- **Home (`deepColour`):** Light `#213954` → `#0F1B29`; Dark `#16273B` → `#0A131D`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#172434` | `#0B1522` | `#ECF2FA` | `#FFFFFF` |
| `secondary` | `#425468` | `#2D3E52` | `#B6C6D8` | `#D4E0EE` |
| `accent` | `#2362AD` | `#1A5296` | `#2B6CB8` | `#2561A8` |
| `accentText` | `#1E5699` | `#174885` | `#82BFFF` | `#9ED0FF` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#7A4900` | `#693E00` | `#F5C46E` | `#F5C46E` |
| `red` | `#A82322` | `#961B1A` | `#FF948D` | `#FF948D` |
| `green` | `#1C6E4B` | `#145A3D` | `#82DCB0` | `#82DCB0` |
| `surface` | `#F6F9FC` | `#F6F9FC` | `#161F2B` | `#161F2B` |
| `sidebar` | `#E6EEF7` | `#E6EEF7` | `#101823` | `#101823` |
| `paper` | `#F8FBFF` | `#F8FBFF` | `#17212E` | `#17212E` |
| `raised` | `#FCFEFF` | `#FCFEFF` | `#202D3E` | `#202D3E` |
| `card` | `#FFFFFF @ 0.58` | `#FFFFFF @ 0.90` | `#DCEBFF @ 0.07` | `#DCEBFF @ 0.10` |
| `wash` | `#233346 @ 0.05` | `#233346 @ 0.10` | `#DCEBFF @ 0.07` | `#DCEBFF @ 0.14` |
| `hover` | `#233346 @ 0.045` | `#233346 @ 0.045` | `#DCEBFF @ 0.06` | `#DCEBFF @ 0.06` |
| `selection` | `#233346 @ 0.09` | `#233346 @ 0.16` | `#DCEBFF @ 0.13` | `#DCEBFF @ 0.22` |
| `buttonFill` | `#233346 @ 0.08` | `#233346 @ 0.15` | `#DCEBFF @ 0.11` | `#DCEBFF @ 0.20` |
| `rim` | `#FFFFFF @ 0.86` | `#63768C` | `#DCEBFF @ 0.12` | `#889CB4` |
| `rule` | `#233346 @ 0.12` | `#63768C` | `#DCEBFF @ 0.14` | `#889CB4` |
| `shadow` | `#1B2D44` | `#1B2D44` | `#000000` | `#000000` |
| `veil` | `#132032 @ 0.16` | `#132032 @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#1B64C4", "#784AC4", "#148280", "#3F55BF", "#63758A", "#98648E", "#C23D74", "#1680AD"]`
- **Dots (Dark):** `["#72B2FA", "#B496F2", "#5ED0C8", "#8B9AF5", "#9BAEC4", "#CF9AC4", "#EC82A6", "#64CAED"]`
- **Ground (non-IC wash; IC `.flat(sidebar)`):**
  - Light: `TL #CEE2F6 (0.85×0.7)`, `TR #EBF2FA (0.7×0.65)`, `BR #D8EAF2 (0.75×0.65)`, `BL #DCE4F7 (0.7×0.7)`
  - Dark: `TL #1A2D46 (0.85×0.7)`, `TR #1B253A (0.65×0.6)`, `BR #172C3D (0.75×0.65)`, `BL #1E2942 (0.7×0.7)`
- **Sheet:** `edge: ic ? edgeIC : (dark ? #DCEBFF @ 0.16 : #FFFFFF @ 0.90)`, `edgeWidth: ic ? 1 : 0.85`, `glass: ic ? nil : (dark ? #DCEBFF @ 0.075 : #FFFFFF @ 0.56)`, `shadows: ic ? [] : [(shadow @ dark?0.36:0.08, r:22, x:0, y:10)]`
- **Shadows:** `object: ic ? [] : [(shadow @ dark?0.44:0.10, r:8, x:0, y:3)]` | `floating: [(shadow @ dark?0.54:0.16, r:20, x:0, y:8), (shadow @ dark?0.30:0.06, r:2, x:0, y:1)]` | `modal: [(shadow @ dark?0.62:0.22, r:32, x:0, y:16), (shadow @ dark?0.30:0.06, r:3, x:0, y:2)]`
- **Toast:** `fill: dark ? #233245 : #172434`, `text: #EDF3FA`, `action: #88C4FF`, `danger: #FFA098`, `done: #82E0B4`, `edge: ic ? edgeIC : #FFFFFF @ 0.10`

---

### 5.13 `sakura` — Sakura (`SakuraTheme.swift:1-89`)

- **Summary:** `"Frosted blossom glass over rose-quartz petals, berry rose."` | **Category:** `glass` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.3`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 8, control: 12, card: 16, box: 18, sheet: 22, modal: 24`
- **Home (`deepColour`):** Light `#522139` → `#280F1B`; Dark `#381628` → `#1C0A13`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#2E1622` | `#1D0A14` | `#F8EDF1` | `#FFFFFF` |
| `secondary` | `#603C4E` | `#4A293A` | `#CDB4C0` | `#E4D1DA` |
| `accent` | `#A8295C` | `#8E1E4B` | `#B33264` | `#9E2756` |
| `accentText` | `#94204F` | `#821843` | `#FF8FB8` | `#FFA8C8` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#7A4700` | `#6B3E00` | `#F7C272` | `#F7C272` |
| `red` | `#A82022` | `#96181A` | `#FF948E` | `#FF948E` |
| `green` | `#1E6B40` | `#165934` | `#88DBA4` | `#88DBA4` |
| `surface` | `#FDF7F9` | `#FDF7F9` | `#22161D` | `#22161D` |
| `sidebar` | `#F5E5EC` | `#F5E5EC` | `#191016` | `#191016` |
| `paper` | `#FDF8FA` | `#FDF8FA` | `#23171F` | `#23171F` |
| `raised` | `#FFFBFC` | `#FFFBFC` | `#2E1F28` | `#2E1F28` |
| `card` | `#FFFFFF @ 0.56` | `#FFFFFF @ 0.90` | `#FFE3EC @ 0.07` | `#FFE3EC @ 0.10` |
| `wash` | `#472436 @ 0.055` | `#472436 @ 0.11` | `#FFE3EC @ 0.075` | `#FFE3EC @ 0.15` |
| `hover` | `#472436 @ 0.045` | `#472436 @ 0.045` | `#FFE3EC @ 0.06` | `#FFE3EC @ 0.06` |
| `selection` | `#472436 @ 0.095` | `#472436 @ 0.16` | `#FFE3EC @ 0.13` | `#FFE3EC @ 0.22` |
| `buttonFill` | `#472436 @ 0.085` | `#472436 @ 0.15` | `#FFE3EC @ 0.11` | `#FFE3EC @ 0.20` |
| `rim` | `#FFFFFF @ 0.84` | `#826072` | `#FFE3EC @ 0.12` | `#A68997` |
| `rule` | `#472436 @ 0.13` | `#826072` | `#FFE3EC @ 0.14` | `#A68997` |
| `shadow` | `#4F1E37` | `#4F1E37` | `#000000` | `#000000` |
| `veil` | `#2D111E @ 0.16` | `#2D111E @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#2068CC", "#864BC4", "#168A7B", "#4856C4", "#826A78", "#A6628E", "#C4356B", "#1A82B0"]`
- **Dots (Dark):** `["#78B0FA", "#C694F2", "#66D2BA", "#949CF5", "#BDA4B0", "#E09AC4", "#F57EA6", "#6EC6EB"]`
- **Ground (non-IC wash; IC `.flat(sidebar)`):**
  - Light: `TL #F7CFE0 (0.8×0.7)`, `TR #FCECE6 (0.7×0.65)`, `BR #F4D7E4 (0.75×0.65)`, `BL #EBD4EE (0.7×0.7)`
  - Dark: `TL #381C2E (0.8×0.7)`, `TR #2A1A29 (0.65×0.6)`, `BR #3B2028 (0.75×0.65)`, `BL #321B35 (0.7×0.7)`
- **Sheet:** `edge: ic ? edgeIC : (dark ? #FFE3EC @ 0.14 : #FFFFFF @ 0.88)`, `edgeWidth: ic ? 1 : 0.8`, `glass: ic ? nil : (dark ? #FFE3EC @ 0.07 : #FFFFFF @ 0.55)`, `shadows: ic ? [] : [(shadow @ dark?0.35:0.09, r:22, x:0, y:10)]`
- **Shadows:** `object: ic ? [] : [(shadow @ dark?0.42:0.11, r:8, x:0, y:3)]` | `floating: [(shadow @ dark?0.52:0.16, r:20, x:0, y:8), (shadow @ dark?0.30:0.06, r:2, x:0, y:1)]` | `modal: [(shadow @ dark?0.62:0.22, r:32, x:0, y:16), (shadow @ dark?0.30:0.06, r:3, x:0, y:2)]`
- **Toast:** `fill: dark ? #36222E : #2E1622`, `text: #FAF0F4`, `action: #FF9BC0`, `danger: #FFA098`, `done: #8FE0AA`, `edge: ic ? edgeIC : #FFFFFF @ 0.10`

---

### 5.14 `dusk` — Dusk (`DuskTheme.swift:1-89`)

- **Summary:** `"Frosted twilight glass over coral and lavender, sunset coral."` | **Category:** `glass` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.35`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 8, control: 12, card: 16, box: 18, sheet: 22, modal: 24`
- **Home (`deepColour`):** Light `#342554` → `#191129`; Dark `#23193B` → `#110B1D`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#211B38` | `#120E24` | `#F2EEFA` | `#FFFFFF` |
| `secondary` | `#4D436A` | `#362E52` | `#C0B6D6` | `#DCD4EE` |
| `accent` | `#BD3E24` | `#A4311A` | `#CC4A2E` | `#B83D24` |
| `accentText` | `#9E2F18` | `#8C2612` | `#FF9A7B` | `#FFB49A` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#7A4800` | `#6B3E00` | `#F7C670` | `#F7C670` |
| `red` | `#A82022` | `#96181A` | `#FF948C` | `#FF948C` |
| `green` | `#1E6B40` | `#165934` | `#86DDA8` | `#86DDA8` |
| `surface` | `#FAF7FC` | `#FAF7FC` | `#1B1729` | `#1B1729` |
| `sidebar` | `#EEE6F4` | `#EEE6F4` | `#13101F` | `#13101F` |
| `paper` | `#FBF9FD` | `#FBF9FD` | `#1D182C` | `#1D182C` |
| `raised` | `#FDFBFF` | `#FDFBFF` | `#27213B` | `#27213B` |
| `card` | `#FFFFFF @ 0.56` | `#FFFFFF @ 0.90` | `#EFE3FF @ 0.07` | `#EFE3FF @ 0.10` |
| `wash` | `#2A2346 @ 0.055` | `#2A2346 @ 0.11` | `#EFE3FF @ 0.075` | `#EFE3FF @ 0.15` |
| `hover` | `#2A2346 @ 0.045` | `#2A2346 @ 0.045` | `#EFE3FF @ 0.06` | `#EFE3FF @ 0.06` |
| `selection` | `#2A2346 @ 0.095` | `#2A2346 @ 0.16` | `#EFE3FF @ 0.13` | `#EFE3FF @ 0.22` |
| `buttonFill` | `#2A2346 @ 0.085` | `#2A2346 @ 0.15` | `#EFE3FF @ 0.12` | `#EFE3FF @ 0.21` |
| `rim` | `#FFFFFF @ 0.86` | `#70648C` | `#EFE3FF @ 0.13` | `#968EB0` |
| `rule` | `#2A2346 @ 0.13` | `#70648C` | `#EFE3FF @ 0.14` | `#968EB0` |
| `shadow` | `#302050` | `#302050` | `#000000` | `#000000` |
| `veil` | `#1C1430 @ 0.16` | `#1C1430 @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#2068D0", "#804CC8", "#168A7C", "#4656CC", "#766B8E", "#A46494", "#C83C74", "#1882B4"]`
- **Dots (Dark):** `["#78B0FF", "#C296F8", "#62D4C0", "#94A0FA", "#AEA4C4", "#DC9AC8", "#F584A4", "#68C8EE"]`
- **Ground (non-IC wash; IC `.flat(sidebar)`):**
  - Light: `TL #FAD2C2 (0.8×0.7)`, `TR #DDD6FA (0.75×0.65)`, `BR #F7DFC4 (0.75×0.65)`, `BL #E6D3F5 (0.7×0.7)`
  - Dark: `TL #3A2136 (0.85×0.7)`, `TR #242048 (0.7×0.65)`, `BR #3B232B (0.75×0.65)`, `BL #2A1E46 (0.75×0.7)`
- **Sheet:** `edge: ic ? edgeIC : (dark ? #EFE3FF @ 0.16 : #FFFFFF @ 0.88)`, `edgeWidth: ic ? 1 : 0.85`, `glass: ic ? nil : (dark ? #EFE3FF @ 0.075 : #FFFFFF @ 0.54)`, `shadows: ic ? [] : [(shadow @ dark?0.36:0.10, r:24, x:0, y:12)]`
- **Shadows:** `object: ic ? [] : [(shadow @ dark?0.44:0.11, r:8, x:0, y:3)]` | `floating: [(shadow @ dark?0.54:0.16, r:20, x:0, y:8), (shadow @ dark?0.30:0.06, r:2, x:0, y:1)]` | `modal: [(shadow @ dark?0.62:0.22, r:32, x:0, y:16), (shadow @ dark?0.30:0.06, r:3, x:0, y:2)]`
- **Toast:** `fill: dark ? #2F2646 : #211B38`, `text: #F4F0FA`, `action: #FFA282`, `danger: #FFA098`, `done: #8BE0AE`, `edge: ic ? edgeIC : #FFFFFF @ 0.10`

---

### 5.15 `parchment` — Parchment (`ParchmentTheme.swift:1-79`)

- **Summary:** `"Warm book-cream paper and deep teal, solarized inkwell in dark."` | **Category:** `editorial` | **Always dark:** No | **Locks:** none | **Style:** `ThemeStyle.classic`
- **Font:** System `.serif` (`design: .serif`, `titleTracking: -0.15`, `boldWeight: .semibold`). **Windows stack:** `"Georgia", "Cambria", "Times New Roman", serif`.
- **Radii:** `compact: 6, control: 9, card: 11, box: 13, sheet: 15, modal: 20` | **Ground:** `.flat(sidebar)`
- **Home (`deepColour`):** Light `#163B42` → `#0A1D21`; Dark `#102C33` → `#071619`.

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#2B2218` | `#1A140C` | `#EDE6D6` | `#FFFFFF` |
| `secondary` | `#584B3A` | `#433829` | `#A8C0C6` | `#CFE0E4` |
| `accent` | `#1A6E6A` | `#145E5B` | `#1F7A76` | `#1A6B68` |
| `accentText` | `#165E5A` | `#10524F` | `#6ADCD5` | `#88EAE4` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#7D4900` | `#6E3F00` | `#F5C268` | `#F5C268` |
| `red` | `#AD241E` | `#9A1C16` | `#FF948A` | `#FF948A` |
| `green` | `#226E40` | `#195C34` | `#86DBA0` | `#86DBA0` |
| `surface` | `#F8F2E4` | `#F8F2E4` | `#0D242C` | `#0D242C` |
| `sidebar` | `#EFE8D6` | `#EFE8D6` | `#081B22` | `#081B22` |
| `paper` | `#FAF5E8` | `#FAF5E8` | `#0F2932` | `#0F2932` |
| `raised` | `#FCF8EE` | `#FCF8EE` | `#153540` | `#153540` |
| `card` | `#463B2D @ 0.055` | `#463B2D @ 0.08` | `#EAE2CE @ 0.07` | `#EAE2CE @ 0.10` |
| `wash` | `#463B2D @ 0.055` | `#463B2D @ 0.11` | `#EAE2CE @ 0.065` | `#EAE2CE @ 0.14` |
| `hover` | `#463B2D @ 0.045` | `#463B2D @ 0.045` | `#EAE2CE @ 0.06` | `#EAE2CE @ 0.06` |
| `selection` | `#463B2D @ 0.095` | `#463B2D @ 0.16` | `#EAE2CE @ 0.13` | `#EAE2CE @ 0.22` |
| `buttonFill` | `#463B2D @ 0.085` | `#463B2D @ 0.15` | `#EAE2CE @ 0.10` | `#EAE2CE @ 0.20` |
| `rim` | `#463B2D @ 0.11` | `#7A6D5B` | `#EAE2CE @ 0.11` | `#7B9AA4` |
| `rule` | `#463B2D @ 0.14` | `#7A6D5B` | `#EAE2CE @ 0.14` | `#7B9AA4` |
| `shadow` | `#423522` | `#423522` | `#000000` | `#000000` |
| `veil` | `#2C2214 @ 0.16` | `#2C2214 @ 0.30` | `#000000 @ 0.45` | `#000000 @ 0.60` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#1E62B8", "#7848B8", "#0E7A74", "#4052B8", "#766A5A", "#966084", "#BE3868", "#147A9E"]`
- **Dots (Dark):** `["#6AB0EE", "#B894EB", "#52D0C2", "#8B9AF2", "#96B0B8", "#D298BE", "#EC82A2", "#5CC4E2"]`
- **Sheet:** `edge: ic ? edgeIC : (dark ? #EAE2CE @ 0.13 : #463B2D @ 0.13)`, `edgeWidth: ic ? 1 : 0.5`, `glass: nil`, `shadows: ic ? [] : [(shadow @ dark?0.40:0.07, r:10, x:0, y:3)]`
- **Shadows:** `object: []` | `floating: [(shadow @ dark?0.54:0.16, r:18, x:0, y:7), (shadow @ dark?0.30:0.06, r:2, x:0, y:1)]` | `modal: [(shadow @ dark?0.62:0.22, r:30, x:0, y:14), (shadow @ dark?0.30:0.06, r:3, x:0, y:2)]`
- **Toast:** `fill: dark ? #1A3D49 : #2B2218`, `text: #FAF4E6`, `action: #74E4DC`, `danger: #FFA098`, `done: #88E0A6`, `edge: ic ? edgeIC : #FFFFFF @ 0.10`

---

### 5.16 `midnight` — Midnight (`MidnightTheme.swift:1-90`)

- **Summary:** `"OLED obsidian glass over a subtle cobalt aurora, electric blue."` | **Category:** `minimal` | **Always dark:** **Yes** | **Locks:** `appearance` | **Style:** `ThemeStyle.classic`
- **Font:** System (`titleTracking: -0.35`, `boldWeight: .semibold`). **Windows stack:** `"Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif`.
- **Radii:** `compact: 8, control: 11, card: 14, box: 16, sheet: 20, modal: 24` | **Home (`deepColour`):** `#142038` → `#090F1C`.

| Token | Dark | Dark + IC | Token | Dark | Dark + IC |
|---|---|---|---|---|---|
| `primary` | `#F0F4FC` | `#FFFFFF` | `surface` | `#0E121B` | `#0E121B` |
| `secondary` | `#B0BDD4` | `#D6E0F0` | `sidebar` | `#080A10` | `#080A10` |
| `accent` | `#2570E6` | `#1E62CC` | `paper` | `#0F131C` | `#0F131C` |
| `accentText` | `#78BAFF` | `#9ACCFF` | `raised` | `#161C29` | `#161C29` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `card` | `#D8E6FF @ 0.065` | `#D8E6FF @ 0.10` |
| `amber` | `#FFC86B` | `#FFC86B` | `wash` | `#D8E6FF @ 0.065` | `#D8E6FF @ 0.14` |
| `red` | `#FF8C86` | `#FF8C86` | `hover` | `#D8E6FF @ 0.055` | `#D8E6FF @ 0.055` |
| `green` | `#6EE4A8` | `#6EE4A8` | `selection` | `#D8E6FF @ 0.125` | `#D8E6FF @ 0.22` |
| `rim` | `#D8E6FF @ 0.11` | `#8899B8` | `buttonFill` | `#D8E6FF @ 0.11` | `#D8E6FF @ 0.20` |
| `rule` | `#D8E6FF @ 0.13` | `#8899B8` | `shadow` | `#000000` | `#000000` |
| `veil` | `#000000 @ 0.55` | `#000000 @ 0.70` | `hairline` | `0.5` | `1` |

- **Dots:** `["#66B2FF", "#B894FF", "#52E0CC", "#8C9EFF", "#9BA8C2", "#DA98CC", "#FF7CA8", "#58D4F5"]`
- **Ground (non-IC wash; IC `.flat(#080A10)`):** `TL #122244 (0.85×0.7)`, `TR #1A1638 (0.65×0.6)`, `BR #0D2434 (0.75×0.65)`, `BL #141B36 (0.7×0.7)`
- **Sheet:** `edge: ic ? #8899B8 : #D8E6FF @ 0.15`, `edgeWidth: ic ? 1 : 0.75`, `glass: ic ? nil : #D8E6FF @ 0.055`, `shadows: ic ? [] : [(#000000 @ 0.55, r:24, x:0, y:12)]`
- **Shadows:** `object: ic ? [] : [(#000000 @ 0.50, r:10, x:0, y:4)]` | `floating: [(#000000 @ 0.65, r:22, x:0, y:10), (#000000 @ 0.35, r:2, x:0, y:1)]` | `modal: [(#000000 @ 0.72, r:34, x:0, y:18), (#000000 @ 0.35, r:3, x:0, y:2)]`
- **Toast:** `fill:#1A2233, text:#F0F4FC, action:#7CC0FF, danger:#FF948E, done:#72E4AA, edge: ic ? #8899B8 : #D8E6FF @ 0.14`

---

### 5.17 `blueprint` — Blueprint (`BlueprintTheme.swift:1-92`)

- **Summary:** `"Architectural drafting sheet: Prussian cobalt, cyan hairlines and technical type."` | **Category:** `retro` | **Always dark:** No | **Locks:** none | **Style theme:** Yes
- **Font:** `families: ["SF Mono", "Menlo"]`, `fallback: .monospaced`, `titleTracking: 0.2`, `boldWeight: .semibold`. **Windows stack:** `"SF Mono", "Menlo", "Cascadia Mono", "Consolas", monospace`.
- **Radii:** `0, 0, 0, 0, 0, 0` | **Ground:** `.flat(sidebar)` | **Home:** `.ground`

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` | `#0B2B57` | `#061D3D` | `#E8F4FF` | `#FFFFFF` |
| `secondary` | `#345987` | `#1D406E` | `#9BC4EB` | `#CCE6FF` |
| `accent` (`cyan`) | `#0E57B8` | `#084699` | `#5CE1FF` | `#5CE1FF` |
| `accentText` | `#0B4EA6` | `#063E8A` | `#6CE4FF` | `#96EEFF` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#06192E` | `#06192E` |
| `amber` | `#7C4800` | `#6E3F00` | `#FFD070` | `#FFD070` |
| `red` | `#AA2220` | `#981A18` | `#FF948E` | `#FF948E` |
| `green` | `#196E45` | `#125B38` | `#7EE6B0` | `#7EE6B0` |
| `surface` / `paper` | `#F2F7FC` | `#F2F7FC` | `#0D2442` | `#0D2442` |
| `sidebar` | `#E4EEF8` | `#E4EEF8` | `#081A32` | `#081A32` |
| `raised` | `#FAFDFE` | `#FAFDFE` | `#133057` | `#133057` |
| `card` | `#0E57B8 @ 0.055` | `#084699 @ 0.10` | `#5CE1FF @ 0.07` | `#5CE1FF @ 0.12` |
| `wash` | `#0E57B8 @ 0.08` | `#084699 @ 0.16` | `#5CE1FF @ 0.08` | `#5CE1FF @ 0.16` |
| `hover` | `#0E57B8 @ 0.07` | `#084699 @ 0.07` | `#5CE1FF @ 0.07` | `#5CE1FF @ 0.07` |
| `selection` | `#0E57B8 @ 0.14` | `#084699 @ 0.24` | `#5CE1FF @ 0.14` | `#5CE1FF @ 0.24` |
| `buttonFill` | `#0E57B8 @ 0.11` | `#084699 @ 0.22` | `#5CE1FF @ 0.11` | `#5CE1FF @ 0.22` |
| `rim` | `#0E57B8 @ 0.28` | `#084699 @ 0.78` | `#5CE1FF @ 0.34` | `#5CE1FF @ 0.78` |
| `rule` | `#0E57B8 @ 0.22` | `#084699 @ 0.72` | `#5CE1FF @ 0.28` | `#5CE1FF @ 0.72` |
| `shadow` | `#000000` | `#000000` | `#000000` | `#000000` |
| `veil` | `#081A32 @ 0.18` | `#081A32 @ 0.32` | `#000000 @ 0.52` | `#000000 @ 0.68` |
| `hairline` | `0.75` | `1` | `0.75` | `1` |

- **Dots (Light):** `["#0E57B8", "#6B42B8", "#0B7A72", "#364EB8", "#526B87", "#8F5484", "#B83268", "#0F78A8"]`
- **Dots (Dark):** `["#5CE1FF", "#C29EFF", "#64E6C8", "#8FA8FF", "#9CB8D4", "#E0A0CE", "#FF8AB4", "#70D4F5"]`
- **Sheet:** `edge: cyan @ (ic ? 0.78 : (dark ? 0.36 : 0.28))`, `edgeWidth: 1`, `glass: nil`, `shadows: []`
- **Shadows:** `object: []` | `floating: [(#000000 @ dark?0.50:0.16, r:14, x:0, y:6)]` | `modal: [(#000000 @ dark?0.60:0.22, r:24, x:0, y:12)]`
- **Toast:** Light `fill:#0B2B57, text:#F2F7FC, action:#6CE4FF, danger:#FFA098, done:#7EE6B0, edge:cyan @ 0.45`; Dark `fill:#E8F4FF, text:#081A32, action:#0A4B9E, danger:#9E1918, done:#125E3A, edge:cyan @ 0.45`
- **Style:** `display: { weight: 600, scale: 0.96, uppercase: true, tracking: 0.05, lineSpacing: 0 }`, `label: { weight: 500, scale: 0.88, uppercase: true, tracking: 0.06 }`, `body: { scale: 0.92 }`, `controls: .lined`, `primary: .filled`, `cards: .ruled`, `rowRules: true`, `selection: .bar`, `focus: .outline`, `iconWeight: 400`, `links: .accent`, `grain: ic ? 0 : 0.04`, `homePanel: .ground`, `headRule: ic ? 2 : 1`.

---

### 5.18 `atelier` — Atelier (`AtelierTheme.swift:1-95`)

- **Summary:** `"Gallery stationery: warm ivory, serif display, small-caps and antique gold."` | **Category:** `editorial` | **Always dark:** No | **Locks:** none | **Style theme:** Yes
- **Font:** `families: ["Baskerville", "Georgia"]`, `fallback: .serif`, `titleTracking: 0.1`, `boldWeight: .semibold`. **Windows stack:** Body: `"Baskerville", "Georgia", "Cambria", serif`; Display/Labels (`serifRoles: [.display, .label]` + `smallCapsLabels`): `"Cambria", "Palatino Linotype", "Georgia", serif`.
- **Radii:** `compact: 2, control: 3, card: 3, box: 4, sheet: 4, modal: 8` | **Ground:** `.flat(sidebar)` | **Home:** `.ground`

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` (`text`) | `#211B15` | `#120E0A` | `#F3ECE0` | `#FFFFFF` |
| `secondary` | `#594D40` | `#3D3329` | `#BDB3A2` | `#DDD4C4` |
| `accent` (`goldFill`) | `#825617` | `#704910` | `#D4A455` | `#E0B466` |
| `accentText` (`goldText`) | `#734B12` | `#633F0C` | `#E5BA6E` | `#F2CE88` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#14100A` | `#14100A` |
| `amber` | `#7A4800` | `#6B3E00` | `#F5C472` | `#F5C472` |
| `red` | `#A62826` | `#941E1C` | `#F7968E` | `#F7968E` |
| `green` | `#276E44` | `#1E5C38` | `#8CD6A4` | `#8CD6A4` |
| `surface` / `paper` | `#FBF8F3` | `#FBF8F3` | `#141215` | `#141215` |
| `sidebar` | `#F3EDE3` | `#F3EDE3` | `#0D0C0F` | `#0D0C0F` |
| `raised` | `#FFFDF9` | `#FFFDF9` | `#1D1A1F` | `#1D1A1F` |
| `card` | `transparent` | `transparent` | `transparent` | `transparent` |
| `wash` | `text @ 0.05` | `text @ 0.12` | `text @ 0.05` | `text @ 0.12` |
| `hover` | `text @ 0.045` | `text @ 0.045` | `text @ 0.045` | `text @ 0.045` |
| `selection` | `text @ 0.09` | `text @ 0.18` | `text @ 0.09` | `text @ 0.18` |
| `buttonFill` | `text @ 0.08` | `text @ 0.18` | `text @ 0.08` | `text @ 0.18` |
| `rim` | `text @ 0.18` | `text @ 0.62` | `text @ 0.18` | `text @ 0.62` |
| `rule` | `text @ 0.16` | `text @ 0.54` | `text @ 0.16` | `text @ 0.54` |
| `shadow` | `#2E2215` | `#2E2215` | `#000000` | `#000000` |
| `veil` | `#1E160D @ 0.16` | `#1E160D @ 0.30` | `#000000 @ 0.50` | `#000000 @ 0.66` |
| `hairline` | `0.5` | `1` | `0.5` | `1` |

- **Dots (Light):** `["#2A5E9E", "#724CA6", "#1E786C", "#4654A6", "#766D62", "#915E7C", "#AD3E5E", "#247494"]`
- **Dots (Dark):** `["#7BAEE8", "#BA96DB", "#6AC8B6", "#909AE6", "#B5ACA0", "#CFA0B8", "#E3889E", "#72C0D8"]`
- **Sheet:** `edge: text @ (ic ? 0.54 : 0.16)`, `edgeWidth: ic ? 1 : 0.5`, `glass: nil`, `shadows: []`
- **Shadows:** `object: []` | `floating: [(shadow @ dark?0.45:0.12, r:16, x:0, y:6)]` | `modal: [(shadow @ dark?0.55:0.18, r:28, x:0, y:14)]`
- **Toast:** `fill: dark ? #27232A : #211B15`, `text: #F7F1E7`, `action: #E8BE72`, `danger: #FFA098`, `done: #8ED9A6`, `edge: goldFill @ 0.35`
- **Style:** `display: { weight: 400, scale: 1.18, tracking: 0.01, lineSpacing: 1 }`, `label: { weight: 500, tracking: 0.04 }`, `controls: .lined`, `primary: .dot`, `cards: .ruled`, `rowRules: true`, `selection: .bar`, `focus: .outline`, `iconWeight: 300`, `links: .underlinedInk`, `grain: ic ? 0 : 0.05`, `homePanel: .ground`, `serifRoles: [.display, .label]`, `smallCapsLabels: true`, `headRule: ic ? 2 : 1`.

---

### 5.19 `synthwave` — Synthwave (`SynthwaveTheme.swift:1-114`)

- **Summary:** `"Ultraviolet glass over a neon magenta and cyan horizon, bold retro-futurism."` | **Category:** `glass` | **Always dark:** **Yes** | **Locks:** `appearance` | **Style theme:** Yes
- **Font:** `families: ["Avenir Next"]`, `fallback: .rounded`, `titleTracking: -0.2`, `boldWeight: .bold`. **Windows stack:** `"Avenir Next", "Avenir", "Century Gothic", "Segoe UI Variable Text", "Segoe UI", sans-serif`.
- **Radii:** `compact: 8, control: 11, card: 14, box: 16, sheet: 20, modal: 24` | **Home (`deepColour`):** `#2D1242` → `#160821`.

| Token | Dark | Dark + IC | Token | Dark | Dark + IC |
|---|---|---|---|---|---|
| `primary` | `#F7EEFF` | `#FFFFFF` | `surface` | `#130D24` | `#130D24` |
| `secondary` | `#C5AEDD` | `#E2D0F5` | `sidebar` | `#0B0718` | `#0B0718` |
| `accent` | `#CC22A8` | `#B81896` | `paper` | `#150F29` | `#150F29` |
| `accentText` | `#52F0FF` | `#8CF6FF` | `raised` | `#1E1538` | `#1E1538` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `card` | `#F5E6FF @ 0.07` | `#F5E6FF @ 0.11` |
| `amber` | `#FFD266` | `#FFD266` | `wash` | `#F5E6FF @ 0.08` | `#F5E6FF @ 0.16` |
| `red` | `#FF8599` | `#FF8599` | `hover` | `#F5E6FF @ 0.065` | `#F5E6FF @ 0.065` |
| `green` | `#66F0B4` | `#66F0B4` | `selection` | `#FF4FD8 @ 0.16` | `#FF4FD8 @ 0.26` |
| `rim` | `#FF4FD8 @ 0.28` | `#C29CE6` | `buttonFill` | `#F5E6FF @ 0.12` | `#F5E6FF @ 0.22` |
| `rule` | `#FF4FD8 @ 0.22` | `#C29CE6` | `shadow` | `#000000` | `#000000` |
| `veil` | `#000000 @ 0.56` | `#000000 @ 0.72` | `hairline` | `0.75` | `1` |

- **Dots:** `["#52F0FF", "#C88CFF", "#54F2C8", "#889EFF", "#B8A6D4", "#FF8CE0", "#FF66B2", "#66D6FF"]`
- **Ground (non-IC wash; IC `.flat(#0B0718)`):** `TL #3D1048 (0.85×0.7)`, `TR #112B4A (0.75×0.65)`, `BR #451238 (0.75×0.65)`, `BL #1E164A (0.75×0.7)`
- **Sheet:** `edge: ic ? #C29CE6 : #FF4FD8 @ 0.32`, `edgeWidth: 1`, `glass: ic ? nil : #1A1136 @ 0.72`, `shadows: ic ? [] : [(#FF2CC8 @ 0.18, r:22, x:0, y:8)]`
- **Shadows:** `object: ic ? [] : [(#000000 @ 0.55, r:10, x:0, y:4)]` | `floating: [(#000000 @ 0.68, r:22, x:0, y:10), (#FF2CC8 @ 0.18, r:8, x:0, y:2)]` | `modal: [(#000000 @ 0.75, r:34, x:0, y:16), (#52F0FF @ 0.14, r:10, x:0, y:2)]`
- **Toast:** `fill:#231742, text:#F8F0FF, action:#52F0FF, danger:#FF8C9E, done:#66F0B4, edge:#FF4FD8 @ 0.42`
- **Style:** `display: { weight: 700, scale: 1.05, tracking: -0.01 }`, `label: { weight: 600, tracking: 0.03 }`, `controls: .filled`, `primary: .filled`, `cards: .filled`, `selection: .bar`, `focus: .ring`, `iconWeight: 500`, `links: .accent`, `grain: ic ? 0 : 0.04`, `homePanel: .deepColour`.

---

### 5.20 `swiss` — Swiss (`SwissTheme.swift:1-102`)

- **Summary:** `"Bauhaus modernism: crisp outlines, tight hard shadows, Helvetica and signal red."` | **Category:** `editorial` | **Always dark:** No | **Locks:** none | **Style theme:** Yes
- **Font:** `families: ["Helvetica Neue"]`, `fallback: .default`, `titleTracking: -0.4`, `boldWeight: .bold`. **Windows stack:** `"Helvetica Neue", "Inter", "Segoe UI Variable Display", "Arial", sans-serif`.
- **Radii:** `0, 0, 0, 0, 0, 0` | **Ground:** `.flat(sidebar)` | **Home:** `.ground` (keeps solid `ink.card` on Home cards because `outline != nil`)

| Token | Light | Light + IC | Dark | Dark + IC |
|---|---|---|---|---|
| `primary` / `shadow` (`stroke`) | `#111111` | `#111111` | `#F2F1EC` | `#F2F1EC` |
| `secondary` | `#4D4D4A` | `#333333` | `#B5B3AC` | `#DCDAD3` |
| `accent` | `#CC2416` | `#B81E12` | `#E03224` | `#D92B1E` |
| `accentText` / `red` | `#BA2014` | `#A6190E` | `#FF786B` | `#FF8C80` |
| `onAccent` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `amber` | `#7A4800` | `#6E3F00` | `#F5C468` | `#F5C468` |
| `green` | `#1A6B40` | `#125A34` | `#82DBA4` | `#82DBA4` |
| `surface` / `paper` | `#FAF9F5` | `#FAF9F5` | `#141414` | `#141414` |
| `sidebar` | `#EEEDE7` | `#EEEDE7` | `#0B0B0B` | `#0B0B0B` |
| `raised` | `#FFFFFF` | `#FFFFFF` | `#1E1E1E` | `#1E1E1E` |
| `card` | `#FFFFFF` | `#FFFFFF` | `#1B1B1B` | `#1B1B1B` |
| `wash` | `stroke @ 0.06` | `stroke @ 0.14` | `stroke @ 0.06` | `stroke @ 0.14` |
| `hover` | `stroke @ 0.05` | `stroke @ 0.05` | `stroke @ 0.05` | `stroke @ 0.05` |
| `selection` | `stroke @ 0.11` | `stroke @ 0.22` | `stroke @ 0.11` | `stroke @ 0.22` |
| `buttonFill` | `stroke @ 0.09` | `stroke @ 0.20` | `stroke @ 0.09` | `stroke @ 0.20` |
| `rim` | `stroke @ 0.45` | `stroke @ 0.85` | `stroke @ 0.45` | `stroke @ 0.85` |
| `rule` | `stroke @ 0.25` | `stroke @ 0.72` | `stroke @ 0.25` | `stroke @ 0.72` |
| `veil` | `#000000 @ 0.18` | `#000000 @ 0.34` | `#000000 @ 0.52` | `#000000 @ 0.70` |
| `hairline` | `1` | `1.25` | `1` | `1.25` |

- **Dots (Light):** `["#0058CC", "#703AC4", "#0B7A72", "#344BC4", "#636363", "#945280", "#C22862", "#0E74A8"]`
- **Dots (Dark):** `["#6EB0FF", "#BD94F5", "#5CD6C0", "#8C9BFF", "#A8A8A8", "#DA9AC2", "#F57CA6", "#64C8EE"]`
- **Sheet:** `edgeColor = dark ? #F2F1EC @ (ic ? 0.90 : 0.55) : #111111`; `hardShade = dark ? #000000 : #111111`; `edge: edgeColor`, `edgeWidth: ic ? 2 : 1.5`, `glass: nil`, `shadows: ic ? [] : [(hardShade, r:0, x:3, y:3)]`, **`edgeOnTop: true`**
- **Shadows:** `object: []` | `floating: [(hardShade, r:0, x:4, y:4)]` | `modal: [(hardShade, r:0, x:6, y:6)]`
- **Toast:** Light `fill:#111111, text:#FAF9F5, action:#FF8C80, danger:#FF948A, done:#82E0A8, edge:#111111`; Dark `fill:#F2F1EC, text:#141414, action:#B81E12, danger:#A6190E, done:#125A34, edge:#F2F1EC`
- **Style:** `display: { weight: 700, scale: 1.15, uppercase: false, tracking: -0.025, lineSpacing: 0 }`, `label: { weight: 700, scale: 0.90, uppercase: true, tracking: 0.05 }`, `controls: .filled`, `primary: .filled`, `cards: .filled`, `rowRules: true`, `selection: .bar`, `focus: .outline`, `iconWeight: 600`, `links: .accent`, `homePanel: .ground`, `headRule: 2`, `outline: { width: ic ? 1.75 : 1.25, colour: edgeColor }`, `hardShadow: ic ? nil : { offset: 2, colour: hardShade }`.

---

### 5.21 `amber-crt` — Amber CRT (`AmberCRTTheme.swift:1-95`)

- **Summary:** `"Vintage warm-amber phosphor on deep charcoal in a monospaced face."` | **Category:** `retro` | **Always dark:** **Yes** | **Locks:** `appearance`, `corners` | **Style theme:** Yes
- **Font:** `families: ["Menlo"]`, `fallback: .monospaced`, `titleTracking: 0`, `boldWeight: .bold`. **Windows stack:** `"Menlo", "Cascadia Mono", "Consolas", "Courier New", monospace`.
- **Radii:** `0, 0, 0, 0, 0, 0` | **Ground:** `.flat(#0A0704)` | **Shadows:** ALL `[]` | **Home:** `.ground`

| Token | Dark | Dark + IC | Token | Dark | Dark + IC |
|---|---|---|---|---|---|
| `primary` | `#FFE4B5` | `#FFFFFF` | `surface` / `paper` | `#110C06` | `#110C06` |
| `secondary` | `#CFA86E` | `#F5D9A8` | `sidebar` | `#0A0704` | `#0A0704` |
| `accent` (`phosphor`) | `#FFB338` | `#FFB338` | `raised` | `#1A1309` | `#1A1309` |
| `accentText` | `#FFB338` | `#FFD685` | `card` | `#171008` | `#171008` |
| `onAccent` | `#140C04` | `#140C04` | `wash` / `hover` | `#FFB338 @ 0.08` | `#FFB338 @ 0.08` |
| `amber` | `#FFD275` | `#FFD275` | `selection` | `#FFB338 @ 0.22` | `#FFB338 @ 0.22` |
| `red` | `#FF9482` | `#FF9482` | `buttonFill` | `#FFB338 @ 0.14` | `#FFB338 @ 0.24` |
| `green` | `#98E08A` | `#98E08A` | `rim` | `#FFB338 @ 0.34` | `#FFB338 @ 0.72` |
| `rule` | `#FFB338 @ 0.28` | `#FFB338 @ 0.62` | `shadow` | `#000000` | `#000000` |
| `veil` | `#000000 @ 0.72` | `#000000 @ 0.72` | `hairline` | `1` | `1` |

- **Dots:** `["#7AB4FF", "#D498FF", "#64DCC8", "#FFCE70", "#C2B29C", "#E89EC2", "#FF8C78", "#70D0EE"]`
- **Sheet:** `edge: #FFB338 @ (ic ? 0.72 : 0.32)`, `edgeWidth: 1`, `glass: nil`, `shadows: []`
- **Toast:** `fill:#FFE4B5, text:#140C04, action:#7A4200, danger:#8F180A, done:#1B5C1E, edge:clear`
- **Style:** `display: { weight: 700, scale: 0.92, tracking: 0.02 }`, `label: { weight: 700, scale: 0.88, uppercase: true, tracking: 0.04 }`, `body: { scale: 0.88, tracking: 0 }`, `controls: .lined`, `primary: .filled`, `cards: .ruled`, `selection: .inverted`, `focus: .outline`, `iconWeight: 600`, `links: .accent`, `grain: ic ? 0 : 0.06`, `homePanel: .ground`, `knockout: true`, `squareShapes: true`.

---

## 6. WCAG 2.1 Contrast Math, `AccentColour.derive`, `ThemeColours.recoloured` & `HomeLook` TypeScript Algorithms

All algorithms below are **1-to-1 transcriptions** of `Theme.swift:676-799`, `ThemeStyle.swift:791-814,914-926`, `AccentColour.swift:4-140`, `ThemeColours.swift:60-165`, and `HomeLook.swift:8-324`. Phase 2 engineers can copy these directly into `packages/theme/src/`.

### 6.1 Core WCAG 2.1 Math (`Theme.swift:676-707`)

```ts
export interface RGBA {
  readonly r: number; // sRGB [0, 1]
  readonly g: number;
  readonly b: number;
  readonly a: number; // [0, 1]
}

export const WHITE: RGBA = { r: 1, g: 1, b: 1, a: 1 };
export const BLACK: RGBA = { r: 0, g: 0, b: 0, a: 1 };

export function rgba(r: number, g: number, b: number, a = 1): RGBA {
  return { r, g, b, a };
}

export function withAlpha(c: RGBA, a: number): RGBA {
  return { r: c.r, g: c.g, b: c.b, a };
}

export function fromHex(value: number, a = 1): RGBA {
  return {
    r: ((value >> 16) & 0xff) / 255,
    g: ((value >> 8) & 0xff) / 255,
    b: (value & 0xff) / 255,
    a,
  };
}

/** Source-over alpha compositing onto an opaque background (Theme.swift:691-693). */
export function over(fg: RGBA, bg: RGBA): RGBA {
  const inv = 1 - fg.a;
  return {
    r: fg.r * fg.a + bg.r * inv,
    g: fg.g * fg.a + bg.g * inv,
    b: fg.b * fg.a + bg.b * inv,
    a: 1,
  };
}

/** WCAG 2.1 sRGB relative luminance (Theme.swift:695-698). Threshold is 0.04045. */
export function luminance(c: RGBA): number {
  const lin = (ch: number) => (ch <= 0.04045 ? ch / 12.92 : Math.pow((ch + 0.055) / 1.055, 2.4));
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

/** WCAG 2.1 contrast ratio, compositing translucent ground over `under` first (Theme.swift:702-707). */
export function contrastRatio(text: RGBA, ground: RGBA, under: RGBA = WHITE): number {
  const back = over(ground, under);
  const front = over(text, back);
  const l1 = luminance(front);
  const l2 = luminance(back);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}
```

### 6.2 HSL Conversion & `AccentColour.derive` (`AccentColour.swift:18-139`)

```ts
export function parseHex(hex: string | null | undefined): RGBA | null {
  if (!hex) return null;
  let text = hex.trim();
  if (text.startsWith("#")) text = text.slice(1);
  if (!/^[0-9a-fA-F]{6}$/.test(text)) return null;
  return fromHex(parseInt(text, 16), 1);
}

export function formatHex(c: RGBA): string {
  const byte = (v: number) => Math.round(Math.min(1, Math.max(0, v)) * 255);
  return `#${[c.r, c.g, c.b].map((v) => byte(v).toString(16).padStart(2, "0")).join("").toUpperCase()}`;
}

export function rgbToHsl(c: RGBA): [h: number, s: number, l: number] {
  const maxV = Math.max(c.r, c.g, c.b);
  const minV = Math.min(c.r, c.g, c.b);
  const l = (maxV + minV) / 2;
  if (maxV === minV) return [0, 0, l];
  const d = maxV - minV;
  const s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV);
  let h: number;
  if (maxV === c.r) h = (c.g - c.b) / d + (c.g < c.b ? 6 : 0);
  else if (maxV === c.g) h = (c.b - c.r) / d + 2;
  else h = (c.r - c.g) / d + 4;
  return [h / 6, s, l];
}

export function hslToRgb(h: number, s: number, l: number): RGBA {
  if (s <= 0) return rgba(l, l, l, 1);
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  const channel = (t0: number): number => {
    let t = t0;
    if (t < 0) t += 1;
    if (t > 1) t -= 1;
    if (t < 1 / 6) return p + (q - p) * 6 * t;
    if (t < 1 / 2) return q;
    if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
    return p;
  };
  return rgba(channel(h + 1 / 3), channel(h), channel(h - 1 / 3), 1);
}

/** 200-step lightness walk toward white (lighter=true) or black (lighter=false), keeping hue & saturation (AccentColour.swift:78-89). */
export function nudge(colour: RGBA, lighter: boolean, passes: (c: RGBA) => boolean): RGBA {
  if (passes(colour)) return colour;
  const [h, s, l] = rgbToHsl(colour);
  for (let step = 1; step <= 200; step++) {
    const target = lighter ? l + ((1 - l) * step) / 200 : l * (1 - step / 200);
    const moved = hslToRgb(h, s, target);
    if (passes(moved)) return moved;
  }
  return lighter ? WHITE : BLACK;
}

export function accentFloors(increaseContrast: boolean): { fill: number; text: number } {
  return increaseContrast ? { fill: 4.5, text: 7.0 } : { fill: 3.0, text: 4.5 };
}

/** Collect every opaque surface an accent sits on (AccentColour.swift:40-51). */
export function accentSurfaces(ink: MailInk): RGBA[] {
  const paper = over(ink.paper, WHITE);
  const base = over(ink.ground.base, WHITE);
  const grounds: RGBA[] = [base];
  if (ink.ground.kind === "wash") {
    for (const stop of ink.ground.stops) grounds.push(over(stop.color, base));
  }
  const all: RGBA[] = [
    paper,
    over(ink.raised, paper),
    over(ink.card, paper),
    ...grounds,
    ...grounds.map((g) => over(ink.card, g)),
  ];
  if (ink.sheet.glass) {
    for (const g of grounds) all.push(over(ink.sheet.glass, g));
  }
  return all;
}

/** Pure derivation matching AccentColour.swift:55-75. */
export function deriveAccent(
  picked: RGBA,
  surfaces: RGBA[],
  dark: boolean,
  increaseContrast: boolean,
  toastFill?: RGBA | null
): { fill: RGBA; onFill: RGBA; text: RGBA; toastAction: RGBA | null } {
  const floors = accentFloors(increaseContrast);
  const solid = rgba(picked.r, picked.g, picked.b, 1);
  const clears = (c: RGBA, floor: number) => surfaces.every((s) => contrastRatio(c, s) >= floor);
  const bestInk = (fill: RGBA): [RGBA, number] => {
    const w = contrastRatio(WHITE, fill);
    const b = contrastRatio(BLACK, fill);
    return w >= b ? [WHITE, w] : [BLACK, b];
  };
  const fill = nudge(solid, dark, (c) => clears(c, floors.fill) && bestInk(c)[1] >= 4.5);
  const text = nudge(solid, dark, (c) => clears(c, floors.text));
  const toastAction = toastFill
    ? nudge(solid, luminance(toastFill) < 0.18, (c) => contrastRatio(c, toastFill) >= floors.text)
    : null;
  return { fill, onFill: bestInk(fill)[0], text, toastAction };
}
```

### 6.3 `HomeLook` & `HomeContrast` Algorithm (`HomeLook.swift:28-324`)

Constants (`HomeLook.swift:29-38`):
- `LOUD = 1.0`, `QUIET = 0.8`, `HAIRLINE = 0.2`, `FLOOR = 4.6`, `PICTURE_DARKEN = 0.6`, `PICTURE_VEIL = BLACK`.

Algorithm (`HomeLook.swift:52-255`):
1. **If `ink.style.homePanel === "ground"`** (`onGround`, lines `106-127`):
   - `ground = over(ink.paper, ink.isDark ? BLACK : WHITE)`
   - `words = ink.primary`, `card = ink.style.outline == null ? rgba(0,0,0,0) : ink.card`, `veil = ground`.
   - If no picture: return `{ ground, deep: ground, darken: 1, veilOpacity: 0, brightest: ground, darkest: ground, card, words, veil }`.
   - If picture `{ bright, dark }`:
     - `darken = ink.isDark ? 0.6 : 1.0`
     - `lit = scale(bright, darken)`, `dim = scale(dark, darken)`
     - `quietWords = withAlpha(words, words.a * 0.8)`
     - Increment `opacity` from `0.0` by `0.01` while `opacity < 1` until `contrastRatio(quietWords, over(withAlpha(ground, opacity), lit)) >= 4.6 && contrastRatio(quietWords, over(withAlpha(ground, opacity), dim)) >= 4.6`.
     - `veilOpacity = Math.min(1, opacity)`; `brightest = over(withAlpha(ground, veilOpacity), lit)`; `darkest = over(withAlpha(ground, veilOpacity), dim)`.
2. **Else (`homePanel === "deepColour"`)** (`make` & `build`, lines `64-102, 131-202`):
   - **`homeGround(ink, picked)`**:
     - If `picked`: `deepened(picked)`.
     - Else if `ink.style.homeSpot`: `deepened(ink.accent)`.
     - Else select per-theme seed hex (`bento`: `#3A3150`/`#2A2338`, `graphite`: `#2C2C31`, `amber-glass`: `#5A3A24`/`#3E2818`, `matcha`: `#234430`/`#183022`, `nordic`: `#213954`/`#16273B`, `sakura`: `#522139`/`#381628`, `dusk`: `#342554`/`#23193B`, `parchment`: `#163B42`/`#102C33`, `midnight`: `#142038`, `synthwave`: `#2D1242`, `default (classic)`: `hslToRgb(h(ink.accent), Math.min(s(ink.accent), 0.55), light ? 0.22 : 0.16)`), then call `deepened(tone)`.
   - **`deepened(c)`**: step HSL lightness down by `-0.01` (clamped at `0`) while `contrastRatio({1,1,1,0.8}, out) < 4.6`.
   - **`deeper(c)`**: `[h, s, l] = rgbToHsl(c)` → `hslToRgb(h, Math.min(1, s * 1.08), l * 0.48)`.
   - **`build(ink, ground, picture)`**:
     - If picture: `lit = scale(picture.bright, 0.6)`, `dim = scale(picture.dark, 0.6)`, `opacity = veilOpacity(BLACK, lit)` (walk `0..1` step `0.01` until `contrastRatio({1,1,1,0.8}, over({0,0,0,opacity}, lit)) >= 4.6`), `brightest = over({0,0,0,opacity}, lit)`, `darkest = over({0,0,0,opacity}, dim)`.
     - Else: `opacity = 0`, `brightest = ground`, `darkest = deep`.
     - `card = ink.isDark ? rgba(1,1,1,0.1) : withAlpha(ink.raised, 0.88)`.
     - `deep = ink.style.homeSpot ? ground : deeper(ground)`.
   - **Safety loop in `make` (`HomeLook.swift:68-74`)**:
     - While `homePairs(ink, look).some(p => p.ratio < 4.5) && lightness > 0`: `lightness = Math.max(0, lightness - 0.01)`; `ground = hslToRgb(h, s, lightness)`; `look = build(ink, ground, picture)`.
3. **Home Picture Extremes Sampling (`HomeLook.swift:301-323`)**:
   - Draw image into a `24×24` sRGB canvas (black backing, medium interpolation; if source is dual light/dark wallpaper, crop leading/trailing half first; cap decode at `1920px`).
   - Collect all `576` RGB pixels, sort ascending by WCAG `luminance`.
   - `bright = samples[Math.min(575, Math.floor(576 * 0.97))]` (index `558`, 97th percentile).
   - `dark = samples[Math.floor(576 * 0.03)]` (index `17`, 3rd percentile).
   - Picture blur (`HomeView.swift:493`): `blur(28px)` if `image.width < 900`, else `blur(6px)`; multiply with `rgb(darken*255, darken*255, darken*255)`; lay flat `withAlpha(look.veil, look.veilOpacity)` on top; apply `FilmGrain(ink.style.grain)` and `HalftoneScreen(ink.style.halftone)`.
4. **`HomeLook.pairs(ink, look)`** (`HomeLook.swift:242-255`): For both `ground ∈ [look.brightest, look.darkest]`, check `>= 4.5`:
   - `loudWords` on `ground`, `quietWords` on `ground`
   - `card = over(look.card, ground)`: `ink.primary` on `card`, `ink.secondary` on `card`
   - `pale = over(ink.selection, card)`: `ink.primary` on `pale`
   - `ink.onAccent` on `over(ink.accent, card)`

### 6.4 `ThemeColours.recoloured` Algorithm (`ThemeColours.swift:60-165`)

1. Parse `pickedGround`, `pickedPanel`, `pickedText`. If all 3 null, return `ink` unchanged (accent alone is handled in `Theme.ink`).
2. `panel = pickedPanel ?? over(ink.paper, WHITE)`; `dark = luminance(panel) < 0.18`.
3. `text = rgbOnly(pickedText ?? over(ink.primary, panel))`:
   - If `pickedText == null && contrastRatio(text, panel) < 4.5`: `text = dark ? rgba(0.95, 0.95, 0.96) : rgba(0.09, 0.09, 0.10)`.
   - Else if `contrastRatio(text, panel) < 4.5`: compute `toWhite = nudge(text, true, ...)`, `toBlack = nudge(text, false, ...)`; prefer `dark ? toWhite : toBlack` if it clears `4.5`, else pick the opposite.
4. If `ink.style.flood == null`: `asked = pickedGround ?? over(ink.ground.base, WHITE)`; `ground = nudge(asked, luminance(text) < 0.18, c => contrastRatio(text, c) >= 4.5)`; `groundMoved = pickedGround != null || !rgbaEq(ground, asked)`.
5. `under = flood == null ? [panel, ground] : [panel]`.
6. Rebuild tokens: `isDark = dark`, `primary = text`, `secondary = withAlpha(text, firstAlphaIn([ic ? 0.9 : 0.76, 0.86, 1.0]) clearing 4.5 on all under ?? 1.0)`. Rebuild `rim (0.2)`, `wash (0.08)`, `rule (ic ? 0.5 : 0.16)`, `buttonFill (0.1)`, `hover (0.06)`, `selection (0.12)` and non-clear `sheet.edge (1.0)` preserving existing translucent alpha when `0.001 < alpha < 0.999` else using fallback share. Nudge `red/amber/green` to `>= 4.5` on `under`, `dots` to `>= 3.0` on `under` (`lighter = dark`).
7. If `pickedPanel`: `paper = surface = panel`, `raised = mix(panel, text, dark ? 0.08 : 0)`, `card = mix(panel, text, 0.06)`.
8. If `pickedGround && flood`: refit `flood` (`cream = #FBF8F1`, `deep = rgba(0.09, 0.07, 0.1)`, pick higher-contrast words on `pickedGround`; `flood.deep = mix(block, lightWords ? BLACK : WHITE, 0.22)`; `flood.rule = words @ (ic ? 0.6 : 0.3)`; nudge `mark` & `dots` to `>= 3.0`, `accentWords/red/amber/green` to `>= 4.5`).
9. Else if `flood == null && groundMoved`: `sidebar = ground`, `ground = .flat(ground)`.

### 6.5 Exhaustive Contrast Verification Matrix (`Theme.swift:722-799`, `ThemeStyle.swift:791-814,914-926`)

Port ALL 5 Swift test suites verbatim into Vitest/Jest:

1. **`Contrast.pairs(ink)`** (every pair `>= 4.5`):
   - Surfaces: `ground` (`ground.base`), `paper`, `raised`, `card` over `paper`, `card on ground` (`card` over `ground.base`), `selection` over `paper`, `open row` (`paper`), plus every `wash i` (`over(stop.color, base)`).
   - Texts per surface: `primary`, `secondary` on ALL; `accentText` on all except `selection`; `red`, `amber` on all except `selection` and `card on ground`.
   - `onAccent` on `accent` over `paper`.
   - If `selection === "inverted"`:
     - If `knockout`: `paper` and `withAlpha(paper, secondary.a)` on `over(primary, paper)`.
     - Else: inverted RGB `(1-r, 1-g, 1-b, a)` of `primary` and `secondary` on `over(primary, paper)`.
   - If `sheet.glass`: for `under ∈ [ground.base, ...washStops]`, `solid = over(glass, under)`: check `primary`, `secondary`, `accentText`, `red`, `amber` on `solid`; check `primary`, `secondary` on `over(card, solid)`.
   - If `toast`: `text`, `action`, `danger` on `toast.fill`.
   - `printPairs`: if `flood`, recursively check `Contrast.pairs(ink.onFlood)` prefixed `"flood: "`; if `openBlock`, check `open.words` and `withAlpha(open.words, secondary.a)` on `open.colour`; if `eventInks`, check `words` and `words @ notes` on `first`, `second`, `firstScreen`, `secondScreen`.
   - `loudPairs`: if `loud`, check `loud.words` on every `fill.colour` and `loud.plain`; check `primary`, `secondary`, `accentText`, `red`, `amber` on `loud.openRow`.
2. **Required Test Spreads:**
   - `ThemeTests`: All 20 themes × `[light, dark]` × `[ic=false, ic=true]`; Classic byte-exact value regression; IC never weakens `hairline`, `rule`, or `secondary`, and flattens wash.
   - `AccentColourTests`: Spread `["#FFFF00", "#FAFAFA", "#0A0A0A", "#808080", "#FF0000", "#FF2D95", "#C6F21B", "#4B1C8C"]` + each theme's own accent across all 20 themes × 4 modes (fill `>= 3/4.5`, text `>= 4.5/7`, onAccent `>= 4.5`, toastAction `>= 4.5/7`, full `Contrast.pairs`, status colours unchanged).
   - `HomeContrast`: Accents `[null, "#C2410C", "#FFFF00", "#F5F5F5", "#101010", "#FF2D95", "#7CFC00"]` across all 20 themes × 4 modes, plus pure white/black/0.6-grey pictures.
   - `StyleThemeTests` & `NeubrutalThemeTests`: Noir, Broadsheet, Riso, Neubrutal invariants.

---

## 7. Windows Platform Engineering Notes & Risks

1. **Windows Dark Mode & High Contrast Integration:**
   - Sync title bar chrome via `DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ...)` whenever `ThemeWindowAppearance.asked(theme, look)` resolves to `true` (including all 5 `alwaysDark` themes) or system dark mode changes.
   - Detect Windows Increase Contrast via `prefers-contrast: more`, `forced-colors: active`, or Win32 `SystemParametersInfoW(SPI_GETHIGHCONTRAST)`. Note that when Windows High Contrast (`forced-colors: active`) is enabled, Chromium overrides author backgrounds unless `forced-color-adjust: none` is set — respect user accessibility intent while mapping `increaseContrast = true` so edges/hairlines/rules remain sharp.
2. **Fractional DPI & `0.5px` Hairlines on Windows:**
   - Unlike macOS Retina (`2x`), Windows displays commonly run at `100%` (`1x`), `125%` (`1.25x`), `150%` (`1.5x`), or `175%` (`1.75x`). On `1x` displays, CSS `0.5px` borders can disappear or round inconsistently. Snap `--ink-hairline` in CSS to `max(0.5px, calc(1px / var(--dpr)))` when `hairline === 0.5` (yielding `1px` at 100%, `0.67px` at 150%, `0.5px` at 200%).
3. **Liquid Glass & Sheet Glass on Windows:**
   - macOS uses `.glassEffect(.regular)` ONLY on the reading pane toolbar group (`ToolGroup`) and close button (`GlassIconButton`). On Windows (WebView2), implement this as translucent `background: color-mix(in srgb, var(--ink-raised) 76%, transparent); backdrop-filter: blur(18px) saturate(1.4); border: var(--stroke-edge) solid var(--ink-rule);` — and disable it cleanly when `prefers-reduced-transparency: reduce`, `ic === true`, or `controls === "lined"` / `outline != null` / `flatTools === true`.
   - For the 8 frosted-glass themes (`bento`, `amber-glass`, `matcha`, `nordic`, `sakura`, `dusk`, `midnight`, `synthwave`), sheet `glass` is a translucent overlay directly over the CSS `Wash` ground (`Theme.swift:572-576`). Using exact `ink.sheet.glass` alpha over the viewport-aligned CSS wash matches macOS visuals AND preserves WCAG contrast math exactly without relying on OS DWM Acrylic/Mica bleed.
4. **Windows Font Detection & Licensing:**
   - Never bundle proprietary fonts (`Satoshi`, `Helvetica Neue`, `Avenir Next`, `Charter`, `Baskerville`, `Menlo`). Probe availability via DirectWrite (`IDWriteFontCollection`) or `document.fonts`, and localize `ThemeFont.howToGet` strings to reference Windows font installation instead of "this Mac".
   - For `smallCapsLabels` (`editorial`, `atelier`), prefer `Cambria` / `Palatino Linotype` ahead of `Georgia` on Windows because `Georgia` omits true OpenType `smcp` tables.
5. **Windows Desktop Wallpaper for Home (`HomeLook.swift`, `DesktopWallpaper.swift`):**
   - Replace macOS wallpaper/Aerial resolution with Win32 `IDesktopWallpaper::GetWallpaper` (or `SystemParametersInfoW(SPI_GETDESKWALLPAPER)`), decoded/cropped to `maxDecodePixels = 1920`, and run the exact 24×24 sRGB 97th/3rd-percentile luminance sampler in TypeScript/native helper.
6. **Duotone, FilmGrain & Halftone Performance:**
   - Generate the `128×128` LCG `FilmGrain` tile and `8×8` `HalftoneScreen` tile once at startup into cached PNG/Canvas data URIs (`background-repeat: repeat; pointer-events: none;`), matching macOS's deterministic pixel output with zero per-frame GPU cost.
   - Implement Riso's `DuotonePicture` via inline SVG `<filter>` (`feColorMatrix` grayscale + `feComponentTransfer` contrast/brightness + `feFlood`/`feComposite`/`feBlend` multiply/normal) so it renders at 60fps in WebView2.
