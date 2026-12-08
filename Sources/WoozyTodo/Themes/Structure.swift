// Step 5, the panel's skeleton: how a theme lays out the heading, the rows, the groups, the capture field and the pill, as small enums on Theme, with the numbers measuring and contrast read from them.
import SwiftUI
import WoozyTodoCore

/// The panel's skeleton. Every field defaults to the panel's own layout, so a theme that sets none of them draws exactly what it did.
/// Where a structure lays a fill under words (cards, notes, stripes, containers, the status bar), the fill is one of the theme's
/// guaranteed grounds, so the 4.5:1 rule is checked on it too (`Theme.guaranteedGrounds`).
struct ThemeStructure: Equatable {
    /// The block at the top of the panel: today's compact line, a hero figure, a masthead, a status bar or a banner.
    var header: HeaderStyle = .compact
    /// What each row sits in: nothing, a card, a sticky note, a zebra band, a timeline rail, or a ruled cell.
    var rows: RowContainerStyle = .plain
    /// How a group is presented: its label above its rows, the group in a container, or its label in a column beside them.
    var groups: GroupPresentation = .inline
    /// Where the Add a task field sits: riding the panel's bottom edge, or directly under the heading.
    var captureAt: CapturePlacement = .bottom
    /// What it looks like: a filled field, or a bare prompt line flush with the rows.
    var captureForm: CaptureForm = .field
    /// Where a row's date goes: at the row's trailing end, or under its title on a small second line.
    var dateLine: DateLinePlacement = .trailing
    /// Which side of a row the tick's 44 pt column is on.
    var tickSide: TickSide = .leading
    /// How the closed pill lays out its mark, title and value. Always 44 pt tall, with the same width rules.
    var pill: PillArrangement = .standard

    static let standard = ThemeStructure()
}

// MARK: - Heading

enum HeaderStyle: Equatable {
    /// "Today  1 of 4 done" on one line, the next-up line under it, Settings and Close at the top right.
    case compact
    /// A very large figure (the day, or how many are left) as the dominant element, the small heading line and the next-up line under it.
    case hero(HeroHeader)
    /// The title centred between two rules, Settings and Close at their ends, a centred dateline and next-up line under it.
    case masthead(MastheadHeader)
    /// One dense line on a filled bar: "TODAY  1/4  Next: …", with Settings and Close at its end. The words wrap inside the bar rather
    /// than be cut.
    case statusBar(StatusBarHeader)
    /// A filled block across the panel's top edge to edge, holding the heading, the next-up line and a full-width bar of the day's progress.
    case banner(BannerHeader)
}

struct HeroHeader: Equatable {
    enum Figure: Equatable {
        /// The day of the month, with the weekday beside it: "11  Wed".
        case dayOfMonth
        /// How many of today's tasks are open: "3 left". With nothing set for today it shows the day instead: "0 left" would read as done.
        case remaining
    }
    var figure: Figure = .dayOfMonth
    /// The figure's point size. Clamped to 46...75, a type area of about 56 to 90 pt.
    var size: CGFloat = 64

    var clampedSize: CGFloat { min(75, max(46, size)) }
}

struct MastheadHeader: Equatable {
    /// The title's size as a multiple of the theme's title size, 1 to 1.8.
    var titleScale: CGFloat = 1.35
    /// The thick rule's width; the thin one is the theme's `ruleWidth`.
    var ruleWidth: CGFloat = 2

    var clampedScale: CGFloat { min(1.8, max(1, titleScale)) }
}

struct StatusBarHeader: Equatable {
    /// The bar. Words on it are primary and secondary ink, and it's one of the theme's grounds for the contrast test.
    var fill: SceneryColor = .ink(\.buttonFill)
}

struct BannerHeader: Equatable {
    /// The block. Words on it are `text`, and the pair must reach 4.5:1 (tested for every theme that uses a banner).
    var fill: SceneryColor = .ink(\.accent)
    var text: SceneryColor = .ink(\.onAccent)
}

// MARK: - Rows

enum RowContainerStyle: Equatable {
    /// One line on the surface, as always.
    case plain
    /// Each row on its own filled card, with a gap between cards.
    case cards(CardRows)
    /// Each row on a sticky note: a fill from a short list, chosen by the task's id, tilted a degree or two. Only the paper tilts: the
    /// words, the tick and every hit target stay square.
    case notes(NoteRows)
    /// Alternate rows on a band that runs edge to edge.
    case striped(StripedRows)
    /// A timeline rail down the tick column, joining a group's rows, with each tick drawn as a node on it.
    case rail(RailRows)
    /// Each row in an outlined cell; neighbouring cells share their border, like a ledger, with a rule after the tick column.
    case boxed(BoxedRows)
}

struct CardRows: Equatable {
    /// The space between two cards, 4 to 14.
    var gap: CGFloat = 6
    var fill: SceneryColor = .ink(\.buttonFill)
    /// Nil uses the theme's row radius (the hover highlight's), so hover sits exactly on the card.
    var radius: CGFloat?
    /// A hairline edge in `rule`. Always drawn under Increase Contrast.
    var outline = false
    /// A soft shadow under each card. Nil for none.
    var shadow: ShadowLayer?
}

struct NoteRows: Equatable {
    /// The notes' colours, cycled by a stable hash of each row's id. Give at least two, and give light and dark (`.fixed(light:dark:)`).
    var colors: [SceneryColor]
    /// The largest tilt, in degrees, either way. 0 to 2; each note's own is seeded by its id, so it never shimmers.
    var rotation: Double = 1.2
    /// The space between two notes, 6 to 14. Tilted paper needs at least 6.
    var gap: CGFloat = 8

    var clampedRotation: Double { min(2, max(0, rotation)) }
}

struct StripedRows: Equatable {
    /// The band under every other row.
    var fill: SceneryColor = .ink(\.wash)
}

struct RailRows: Equatable {
    var color: SceneryColor = .ink(\.rule)
    /// The rail's width, 1 to 3.
    var width: CGFloat = 1.5
}

struct BoxedRows: Equatable {
    var color: SceneryColor = .ink(\.rule)
    /// The border's width. Nil is the theme's `ruleWidth`.
    var lineWidth: CGFloat?
    /// A vertical rule between the tick's column and the title.
    var columnRule = true
}

// MARK: - Groups

enum GroupPresentation: Equatable {
    /// The theme's group header above the rows.
    case inline
    /// The group inside its own container, its header set in a strip along the container's top.
    case contained(ContainedGroups)
    /// The group's label in a fixed column beside its rows; the rows sit to its right, narrower by the column.
    case sidebar(SidebarGroups)
}

struct ContainedGroups: Equatable {
    var fill: SceneryColor = .ink(\.wash)
    /// The header's strip. Nil leaves the header on the container's own fill.
    var strip: SceneryColor? = .ink(\.buttonFill)
    /// An edge in `rule`. Always drawn under Increase Contrast.
    var outline = true
    /// Nil uses the theme's card radius.
    var radius: CGFloat?
}

struct SidebarGroups: Equatable {
    /// The label column's width, the gutter included. Clamped to 72...120.
    var width: CGFloat = 92
    /// A hairline between the label column and the rows.
    var divider = true

    var clampedWidth: CGFloat { min(120, max(72, width)) }
}

// MARK: - Capture field

enum CapturePlacement: Equatable {
    /// Riding the panel's bottom edge, as always.
    case bottom
    /// Directly under the heading, which then sits with it above the list. The list scrolls under both.
    case top
}

enum CaptureForm: Equatable {
    /// A filled field with a focus ring.
    case field
    /// No field chrome: the theme's prompt glyph (or "›") in the tick column and the words where titles start, flush with the rows.
    /// Focus shows as an accent underline.
    case promptLine
}

// MARK: - Row content

enum DateLinePlacement: Equatable {
    /// At the row's trailing end, in the date column.
    case trailing
    /// Under the title, on a small second line. Titles get the date column's room back.
    case underTitle
}

enum TickSide: Equatable {
    case leading
    /// The tick's column at the row's trailing end; words start at the gutter.
    case trailing
}

// MARK: - Pill

enum PillArrangement: Equatable {
    /// The mark, the title, the value.
    case standard
    /// While a timer runs (working, or an event soon) the value leads, large and tabular at title size, with the title small after it.
    /// Every other line is the standard arrangement.
    case timerFirst
    /// A filled block at the pill's leading edge holding the progress mark; the rest as standard.
    case tab(PillTab)
}

struct PillTab: Equatable {
    var fill: SceneryColor = .ink(\.buttonFill)
}

// MARK: - What measuring reads

extension ThemeStructure {
    /// The skeleton's numbers for `StageGeometry.structure`, which the fit rule and the row measuring read.
    func metrics(_ theme: Theme) -> StageGeometry.Structure {
        let type = theme.type
        var metrics = StageGeometry.Structure()
        metrics.tickTrailing = tickSide == .trailing
        if case .sidebar(let sidebar) = groups { metrics.sidebarWidth = sidebar.clampedWidth }
        let note = ceil(type.size(.note) * 1.2 + type.lineSpacing(.note))
        switch header {
        case .compact: break
        case .hero(let hero):
            metrics.headingBase = 16 + ceil(hero.clampedSize * 1.2) + note
            metrics.headingLine = note
        case .masthead(let masthead):
            metrics.headingBase = 16 + ceil(type.size(.title) * masthead.clampedScale * 1.25) + 10 + note
            metrics.headingLine = note
        case .statusBar:
            metrics.headingBase = 10 + 32
            metrics.headingLine = note
        case .banner:
            metrics.headingBase = 16 + 28 + 26
            metrics.headingLine = note
        }
        if captureAt == .top {
            // The heading sits with the field, out of the list: the list starts with its own small top margin.
            metrics.headingBase = Self.listTopWithFieldAbove
            metrics.headingLine = 0
            metrics.headingInList = false
        }
        switch rows {
        case .cards(let cards): metrics.rowGap = cards.gap
        case .notes(let notes): metrics.rowGap = notes.gap
        default: break
        }
        if dateLine == .underTitle { metrics.datedRowExtra = RowSpec.dateLineExtra(theme) }
        if case .contained = groups { metrics.groupExtra = Self.containedBottom + 4 }
        return metrics
    }

    /// The list's top margin when the heading and field sit above it.
    static let listTopWithFieldAbove: CGFloat = 6

    /// The room above the heading: a banner starts at the panel's very top edge, a status bar a little under it.
    var headingTop: CGFloat {
        switch header {
        case .banner: 0
        case .statusBar: 10
        default: 16
        }
    }

    /// The list's top margin: above the heading, or, with the heading and field above the list, its own small margin.
    var listTop: CGFloat { captureAt == .top ? Self.listTopWithFieldAbove : headingTop }
    /// A contained group's room under its last row.
    static let containedBottom: CGFloat = 6
    /// How far in from the panel's edges a contained group's container sits.
    static let containedInset: CGFloat = 6
}

// MARK: - Grounds

extension ThemeStructure {
    /// Every fill the structure lays under primary and secondary words, for the contrast test, as stacks laid bottom first: a card, note
    /// or stripe (on its group's container when groups are contained), the container, the container with its header strip, and the
    /// status bar. The banner's words are its own `text` colour, checked on its fill separately (`bannerContrast`).
    func fillStacks(_ ink: Ink) -> [[Color]] {
        var container: [Color] = []
        var stacks: [[Color]] = []
        if case .contained(let contained) = groups {
            container = [contained.fill.resolve(ink)]
            stacks.append(container)
            if let strip = contained.strip { stacks.append(container + [strip.resolve(ink)]) }
        }
        switch rows {
        case .cards(let cards): stacks.append(container + [cards.fill.resolve(ink)])
        case .notes(let notes): stacks += notes.colors.map { container + [$0.resolve(ink)] }
        case .striped(let stripes): stacks.append(container + [stripes.fill.resolve(ink)])
        case .plain, .rail, .boxed: break
        }
        if case .statusBar(let bar) = header { stacks.append([bar.fill.resolve(ink)]) }
        return stacks
    }

    /// The banner's words on its block: the lowest ratio over the surface's grounds (the block may be translucent). Nil with no banner.
    func bannerContrast(_ ink: Ink, grounds: [RGBA]) -> Double? {
        guard case .banner(let banner) = header else { return nil }
        let fill = RGBA(banner.fill.resolve(ink))
        let text = RGBA(banner.text.resolve(ink))
        return grounds.map { Contrast.ratio(text: text, on: Contrast.over(fill, $0)) }.min()
    }
}

extension Theme {
    /// The structure's size-dependent numbers a step larger or smaller with the text size.
    func scaledStructure(by factor: CGFloat) -> ThemeStructure {
        var scaled = structure
        if case .hero(var hero) = structure.header {
            hero.size = (hero.size * factor).rounded()
            scaled.header = .hero(hero)
        }
        return scaled
    }
}
