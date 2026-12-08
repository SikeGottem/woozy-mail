// A project's icon tile (an SF Symbol in the project's colour on a tint of it, an emoji set in Woozy Todo, or its first letter), the curated symbol list and the colour palette the project sheet and every row that names a project share.
import AppKit
import SwiftUI
import WoozyMailCore

/// The ~24 symbols a project can wear, grouped by the kind of thing people keep projects for. Order is the picker's order.
enum ProjectGlyphs {
    struct Glyph: Hashable {
        var symbol: String
        /// For VoiceOver and the tooltip.
        var label: String
        /// Lowercase words in a project name that suggest this symbol.
        var hints: [String]
    }

    static let all: [Glyph] = [
        // Robotics and hardware
        Glyph(symbol: "cpu", label: "Chip", hints: ["robot", "arm", "arduino", "pi", "circuit", "electronics", "hardware", "servo"]),
        Glyph(symbol: "gearshape.2", label: "Gears", hints: ["engine", "machine", "mechanical", "build", "system"]),
        Glyph(symbol: "wrench.and.screwdriver", label: "Tools", hints: ["fix", "repair", "workshop", "tools", "diy"]),
        // Games
        Glyph(symbol: "gamecontroller", label: "Game", hints: ["game", "roblox", "play", "level"]),
        Glyph(symbol: "dice", label: "Dice", hints: ["board", "tabletop", "dnd"]),
        Glyph(symbol: "trophy", label: "Trophy", hints: ["compete", "tournament", "win", "goal", "league"]),
        // Design and branding
        Glyph(symbol: "paintbrush.pointed", label: "Brush", hints: ["brand", "rebrand", "logo", "design", "identity", "paint"]),
        Glyph(symbol: "pencil.and.ruler", label: "Ruler", hints: ["layout", "figma", "sketch", "poster", "draft"]),
        Glyph(symbol: "camera", label: "Camera", hints: ["photo", "shoot", "film", "video", "social", "post"]),
        // University
        Glyph(symbol: "graduationcap", label: "Uni", hints: ["uni", "course", "degree", "exam", "class", "lecture"]),
        Glyph(symbol: "books.vertical", label: "Books", hints: ["study", "read", "notes", "essay", "library"]),
        // Errands and home
        Glyph(symbol: "cart", label: "Shopping", hints: ["buy", "shop", "groceries", "order"]),
        Glyph(symbol: "house", label: "Home", hints: ["home", "room", "flat", "move", "clean"]),
        Glyph(symbol: "checklist", label: "Checklist", hints: ["errand", "admin", "chores", "todo", "list"]),
        // Money
        Glyph(symbol: "dollarsign.circle", label: "Money", hints: ["money", "tax", "invoice", "budget", "pay", "client", "retainer"]),
        Glyph(symbol: "chart.line.uptrend.xyaxis", label: "Growth", hints: ["grow", "sales", "invest", "launch", "metrics"]),
        // Health
        Glyph(symbol: "heart", label: "Heart", hints: ["health", "family", "friend", "gift"]),
        Glyph(symbol: "figure.run", label: "Run", hints: ["gym", "run", "fitness", "sport", "train", "surf"]),
        // Travel
        Glyph(symbol: "airplane", label: "Flight", hints: ["trip", "travel", "flight", "holiday"]),
        Glyph(symbol: "map", label: "Map", hints: ["route", "plan", "visit", "tour"]),
        // Writing
        Glyph(symbol: "doc.text", label: "Document", hints: ["write", "report", "doc", "article", "proposal"]),
        Glyph(symbol: "text.quote", label: "Quote", hints: ["blog", "copy", "story", "script", "speech"]),
        // Code
        Glyph(symbol: "chevron.left.forwardslash.chevron.right", label: "Code", hints: ["code", "app", "site", "website", "web", "software", "api"]),
        Glyph(symbol: "terminal", label: "Terminal", hints: ["cli", "script", "bot", "tool", "agent"]),
    ]

    static func label(for symbol: String?) -> String? { all.first { $0.symbol == symbol }?.label }

    /// A symbol that fits a project's name, for a new project that has not been given one. Nil when no word fits.
    static func suggestion(forName name: String) -> String? {
        let words = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard !words.isEmpty else { return nil }
        return all.first { glyph in glyph.hints.contains { words.contains($0) } }?.symbol
    }
}

/// The colours a project can have: the calendar's eight dots. A project stores the light-mode value as "#RRGGBB"; drawing picks
/// the dot at that index, so it follows dark mode like the calendar's.
enum ProjectPalette {
    /// The light-mode dots of `MailInk.classic`, in its order.
    static let hexes: [String] = ["#0070E0", "#8850D0", "#008C96", "#4854C8", "#5A697D", "#706480", "#A046B4", "#0082BE"]
    static let names: [String] = ["Blue", "Violet", "Teal", "Indigo", "Slate", "Mauve", "Orchid", "Sky"]

    static func hex(_ index: Int) -> String { hexes[((index % hexes.count) + hexes.count) % hexes.count] }

    /// The dot a stored colour belongs to. Nil for a colour that is not one of the eight, such as one set in Woozy Todo.
    static func index(of hex: String?) -> Int? {
        guard let hex, let rgb = components(hex) else { return nil }
        for (index, candidate) in hexes.enumerated() {
            guard let other = components(candidate) else { continue }
            if abs(other.0 - rgb.0) <= 3 && abs(other.1 - rgb.1) <= 3 && abs(other.2 - rgb.2) <= 3 { return index }
        }
        return nil
    }

    /// The first dot that no listed project wears, so a new project is told apart from the others at a glance.
    static func firstUnused(by projects: [ProjectSummary]) -> Int {
        let used = Set(projects.compactMap { index(of: $0.color) })
        return (0..<hexes.count).first { !used.contains($0) } ?? (projects.count % hexes.count)
    }

    static func components(_ hex: String) -> (Int, Int, Int)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = Int(text, radix: 16) else { return nil }
        return ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
    }
}

extension MailInk {
    /// A project's colour: its dot when the stored colour is one of the eight, the stored colour itself when it is not, else the
    /// dot Woozy Todo derives from its name (the same one the email's project field shows), else secondary.
    func projectColour(_ project: ProjectSummary) -> Color {
        if let index = ProjectPalette.index(of: project.color) { return dots[index] }
        // A style that draws its marks in ink keeps a colour of the person's own out too: the name's tone instead.
        if style.dots == .ink { return projectDot(project.name) ?? secondary }
        if let hex = project.color, let rgb = ProjectPalette.components(hex) {
            return Color(red: Double(rgb.0) / 255, green: Double(rgb.1) / 255, blue: Double(rgb.2) / 255)
        }
        return projectDot(project.name) ?? secondary
    }

    /// The dot at a palette index, for the colour picker.
    func paletteColour(_ index: Int) -> Color { dots[((index % dots.count) + dots.count) % dots.count] }
}

/// A project's tile: a rounded square (`ink.radius.compact`) with its symbol in its colour on a tint of that colour. Woozy Todo's
/// own projects often carry an emoji instead of a symbol name, which is drawn as it is; anything else, or nothing, shows the
/// first letter of its name. 28 in the column and the sheet, 20 in rows that name a project.
struct ProjectIcon: View {
    enum Size {
        case column, row
        var side: CGFloat { self == .column ? Height.compact : 20 }
        var symbol: CGFloat { self == .column ? IconSize.control : IconSize.inline }
    }

    var icon: String?
    var name: String
    /// Nil takes the project's own colour; the sheet passes the colour being picked.
    var colour: Color?
    var project: ProjectSummary?
    var size: Size = .column
    @Environment(\.ink) private var ink

    /// A project's tile in its own colour.
    init(project: ProjectSummary, size: Size = .column) {
        self.icon = project.icon
        self.name = project.name
        self.colour = nil
        self.project = project
        self.size = size
    }

    /// A tile for a look that is not saved yet (the sheet's picks).
    init(icon: String?, name: String, colour: Color, size: Size = .column) {
        self.icon = icon
        self.name = name
        self.colour = colour
        self.project = nil
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        let tint = colour ?? project.map { ink.projectColour($0) } ?? ink.secondary
        ZStack {
            switch Self.face(of: icon) {
            case .symbol(let name): Image(systemName: name).icon(size.symbol, .semibold)
            case .emoji(let text): Text(text).font(.system(size: size.symbol)).fixedSize()
            case .none: Text(initial).type(size == .column ? .note : .small, .semibold)
            }
        }
        .foregroundStyle(ink.style.loud?.words ?? tint)
        .pictureTreatment(ink.style)
        .frame(width: size.side, height: size.side)
        .loudBlock(ink, fill: ink.loudFill(tint), shape: shape, words: false)
        // A ruled style has no fills: the tile is a hairline box.
        .background { if ink.style.cards == .ruled { shape.strokeBorder(ink.rule, lineWidth: ink.hairline) } else { shape.fill(tint.opacity(ink.isDark ? 0.22 : 0.14)) } }
        .overlay { if ink.increaseContrast && ink.style.loud == nil { shape.strokeBorder(tint, lineWidth: ink.hairline) } }
        .accessibilityHidden(true)
    }

    enum Face: Equatable {
        case symbol(String)
        case emoji(String)
        case none
    }

    /// What a stored icon draws as: an SF Symbol this Mac has, a short emoji, or neither (the tile then shows the initial).
    static func face(of icon: String?) -> Face {
        guard let text = icon?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .none }
        if NSImage(systemSymbolName: text, accessibilityDescription: nil) != nil { return .symbol(text) }
        if text.count <= 2, text.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.properties.isEmoji && $0.value > 0xFF }) {
            return .emoji(text)
        }
        return .none
    }

    private var initial: String {
        let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first
        return first.map { String($0).uppercased() } ?? "?"
    }
}
