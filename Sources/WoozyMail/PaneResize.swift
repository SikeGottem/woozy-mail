// Resizable panes: the width maths (defaults, floors, ceilings, clamping), the remembered widths, and the invisible drag handle that sits in the gap between two panes.
import AppKit
import Observation
import SwiftUI

/// The dividers that can be dragged. Each names the width of the pane at its leading side (the Today strip: its own width).
enum PaneBoundary: String, CaseIterable, Codable {
    /// Two-pane mail: the list | the open email.
    case mailList
    /// The wide layout in Mail: the list | the open email.
    case mailListWide
    /// The wide layout in Mail: the open email | the Today strip.
    case todayStrip
    /// The calendar's column | the week sheet, in either layout.
    case calendarColumn
    /// The Tasks screen: the projects column | the open project's sheet.
    case projects

    /// Never narrower than this: below it the pane's own header and filters no longer fit and get cut off.
    var floor: CGFloat {
        switch self {
        case .mailList: 340
        case .mailListWide: 330
        case .todayStrip: 180
        case .calendarColumn: 300
        case .projects: 290
        }
    }

    /// Never wider than this share of the window: the room is the person's to hand out, so only the pane beside it sets a limit.
    func cap(window: CGFloat) -> CGFloat {
        switch self {
        case .mailList, .mailListWide: window * 0.6
        case .todayStrip: window * 0.5
        case .calendarColumn: 520
        case .projects: window * 0.5
        }
    }

    /// What the pane that takes the rest keeps at least.
    func rest(emailBeside: Bool) -> CGFloat {
        switch self {
        case .mailList, .mailListWide, .todayStrip: 380
        case .calendarColumn: emailBeside ? 360 : 400
        case .projects: 400
        }
    }

    /// The label a screen reader gives the handle.
    var label: String {
        switch self {
        case .mailList, .mailListWide: "Resize mail list"
        case .todayStrip: "Resize today strip"
        case .calendarColumn: "Resize calendar column"
        case .projects: "Resize projects list"
        }
    }
}

/// The width maths, with no view in it.
enum PaneMath {
    /// The widths the layout has always computed from the window, which is what an unset boundary uses.
    static func defaultWidth(_ boundary: PaneBoundary, window: CGFloat, eventStrip: Bool = false, emailBeside: Bool = false) -> CGFloat {
        switch boundary {
        case .mailList: min(440, max(340, window * 0.34))
        case .mailListWide: min(420, max(330, window * 0.30))
        case .todayStrip: eventStrip ? 252 : 212
        case .calendarColumn: emailBeside ? 300 : min(360, max(300, window * 0.27))
        case .projects: min(360, max(290, window * 0.26))
        }
    }

    /// What this pane may be, given the room the other fixed panes take. The floor wins when the window is too small.
    static func range(_ boundary: PaneBoundary, window: CGFloat, others: CGFloat = 0, emailBeside: Bool = false) -> ClosedRange<CGFloat> {
        let room = window - others - boundary.rest(emailBeside: emailBeside)
        return boundary.floor...max(boundary.floor, min(boundary.cap(window: window), room))
    }

    /// The width in use: the stored one if there is one, else the default, kept inside the range for this window.
    static func width(_ boundary: PaneBoundary, window: CGFloat, stored: CGFloat?, others: CGFloat = 0,
                      eventStrip: Bool = false, emailBeside: Bool = false) -> CGFloat {
        guard let stored else { return defaultWidth(boundary, window: window, eventStrip: eventStrip, emailBeside: emailBeside) }
        let r = range(boundary, window: window, others: others, emailBeside: emailBeside)
        return min(max(stored, r.lowerBound), r.upperBound)
    }

    /// The wide layout in Mail: the strip first (it keeps its width when the window shrinks), then the list with what is left.
    /// With no strip (Settings' "Today beside mail" off) the list is held against the email alone and the strip is 0 wide.
    static func wideMail(window: CGFloat, list: CGFloat?, strip: CGFloat?, eventStrip: Bool, hasStrip: Bool = true) -> (list: CGFloat, strip: CGFloat) {
        guard hasStrip else { return (width(.mailListWide, window: window, stored: list), 0) }
        let strip = width(.todayStrip, window: window, stored: strip, others: PaneBoundary.mailListWide.floor, eventStrip: eventStrip)
        let list = width(.mailListWide, window: window, stored: list, others: strip)
        return (list, strip)
    }
}

/// The widths the person has set, kept in the defaults the app model uses. With none (the demo, tests, pictures) they live only
/// as long as the window.
@MainActor @Observable
final class PaneStore {
    private(set) var stored: [PaneBoundary: CGFloat] = [:]
    /// Pictures only: draw every handle's hint, so its place can be checked.
    var showsHints = false
    @ObservationIgnored private let defaults: UserDefaults?
    static let key = "pane.widths"

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let defaults, let data = defaults.data(forKey: Self.key),
           let raw = try? JSONDecoder().decode([String: Double].self, from: data) {
            for (name, value) in raw {
                if let boundary = PaneBoundary(rawValue: name), value.isFinite { stored[boundary] = CGFloat(value) }
            }
        }
    }

    func width(_ boundary: PaneBoundary) -> CGFloat? { stored[boundary] }

    /// Live, while a handle is dragged.
    func set(_ boundary: PaneBoundary, to width: CGFloat) { stored[boundary] = width }

    /// Back to the computed width.
    func reset(_ boundary: PaneBoundary) {
        stored[boundary] = nil
        save()
    }

    /// Writes the widths down, at the end of a drag.
    func save() {
        guard let defaults else { return }
        let raw = Dictionary(uniqueKeysWithValues: stored.map { ($0.key.rawValue, Double($0.value)) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: Self.key) }
    }
}

/// A 16 point strip centred on the gap between two panes: left-right cursor, a short rule on hover that runs the full height while dragged, double-click to
/// reset, and adjustable for VoiceOver. Nothing is drawn at rest.
struct PaneHandle: View {
    var boundary: PaneBoundary
    var store: PaneStore
    /// The width now in use, and the room it may take.
    var current: CGFloat
    var range: ClosedRange<CGFloat>
    /// +1 when dragging right widens the pane, -1 when it narrows it (the strip, which sits at the trailing side).
    var direction: CGFloat = 1
    /// Where the rule is drawn, from the strip's middle, for a boundary with no gap of its own.
    var hintShift: CGFloat = 0
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: CGFloat?
    @State private var hovering = false
    static let hit: CGFloat = 16
    private static let step: CGFloat = 24

    var body: some View {
        let shown = hovering || start != nil || store.showsHints
        Color.clear
            .frame(width: Self.hit)
            .overlay {
                Capsule().fill(ink.secondary.opacity(start != nil ? 0.35 : 0.5))
                    .frame(width: start != nil ? 2 : 3)
                    .frame(maxHeight: start != nil ? .infinity : 40)
                    .padding(.vertical, start != nil ? Space.l : 0)
                    .offset(x: hintShift)
                    .opacity(shown ? 1 : 0)
                    .animation(Moves.spring(reduce: reduceMotion, 0.2), value: shown)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .pointerStyle(.columnResize)
            .onTapGesture(count: 2) {
                store.reset(boundary)
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let begin = start ?? current
                    start = begin
                    move(to: begin + direction * drag.translation.width)
                }
                .onEnded { _ in
                    start = nil
                    store.save()
                })
            .accessibilityElement()
            .accessibilityLabel(boundary.label)
            .accessibilityValue("\(Int(current.rounded())) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(to: current + Self.step)
                case .decrement: move(to: current - Self.step)
                @unknown default: break
                }
                store.save()
            }
    }

    private func move(to width: CGFloat) {
        store.set(boundary, to: min(max(width, range.lowerBound), range.upperBound))
    }
}
