// The rail down the window's left edge, under the window buttons: one cell for each place (Home, Mail, Calendar, Tasks) with a glyph over its word, the active projects' tiles under Tasks, and at the foot Search, Settings and a waiting update. It sits on the window's ground with no fill of its own; the place in use gets the open row's surface.
import SwiftUI
import WoozyMailCore

/// The places of the app, top to bottom, and the app's own doings at the foot. Shown from 760 points wide; a narrower window
/// keeps the capsule of words in the title bar (`ModeSwitch`).
struct NavRail: View {
    @Bindable var model: AppModel
    /// Stills have no title bar: the rail starts a title bar's height down so it reads as it does in the window.
    var still = false
    @Environment(\.ink) private var ink

    /// The rail's width: the window buttons sit centred over it.
    static let width: CGFloat = 68

    var body: some View {
        let failed = model.mode != .calendar && model.calendar.writeFailed
        let kept = model.mode != .calendar && model.calendar.formKept
        let changing = model.calendar.editingID != nil
        let waiting = model.needsYouBeside.count
        VStack(spacing: Space.xs) {
            if model.showsHome {
                RailCell(icon: "house", title: "Home", help: "Home, ⌘0", on: model.mode == .home) { model.show(.home) }
            }
            RailCell(icon: "envelope", title: "Mail",
                     help: waiting == 0 ? "Mail, ⌘1" : (waiting == 1 ? "Mail: 1 person needs you, ⌘1" : "Mail: \(waiting) people need you, ⌘1"),
                     on: model.mode == .mail, count: model.mode == .mail ? 0 : waiting) { model.show(.mail) }
            if model.calendarIsOn {
                RailCell(icon: "\(today).calendar", title: "Calendar",
                         help: failed ? "Event not saved, ⌘2" : kept ? (changing ? "Go back to the event you were changing, ⌘2" : "Go back to the event you were adding, ⌘2") : "Calendar, ⌘2",
                         on: model.mode == .calendar,
                         dot: failed ? "event not saved" : kept ? (changing ? "event change in progress" : "new event in progress") : nil,
                         dotFailed: failed) { model.show(.calendar) }
            }
            if model.tasksIsOn {
                RailCell(icon: "checklist", title: "Tasks", help: "Tasks, ⌘3", on: model.mode == .tasks) { model.show(.tasks) }
            }
            if model.listsProjectsInRail, !pinned.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: Space.hair) {
                        ForEach(pinned) { project in
                            RailProject(project: project, on: model.mode == .tasks && model.projects.selectedProjectID == project.id) { open(project) }
                        }
                    }
                    .padding(.top, Space.s)
                }
                .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: Space.l)
            }
            if let version = model.updateOffer {
                RailCell(icon: "arrow.down.circle", title: "Update", help: "Install Woozy Mail \(version) and reopen it", accent: true) { model.showUpdate() }
            }
            RailCell(icon: "magnifyingglass", title: "Search", help: "Search and commands, ⌘K") { model.toggleCommandBar() }
            RailCell(icon: "gearshape", title: "Settings", help: "Settings, ⌘,") { model.openSetup() }
        }
        .padding(.top, still ? TitleBarZoom.height + Space.s : Space.xs)
        .padding(.bottom, Space.m)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Places")
        // The projects are read once for the rail wherever the app opens; the Tasks screen and Home keep them fresh after that.
        .task { if !still, model.projects.isOn, model.projects.status == .idle { await model.projects.refresh() } }
    }

    /// How many projects the rail has room for.
    static let projectLimit = 6
    /// The active projects, in the Tasks screen's order, as far as the rail has room.
    private var pinned: [ProjectSummary] { Array(model.projects.projects.filter { $0.status == .active }.prefix(Self.projectLimit)) }

    /// Straight to a project's tree from anywhere.
    private func open(_ project: ProjectSummary) {
        model.show(.tasks)
        model.projects.projectFilter = .active
        model.projects.select(project.id)
    }

    /// Today's number in Sydney, which the calendar's glyph shows.
    private var today: Int { LocalTime.calendar.component(.day, from: model.now) }
}

/// One cell of the rail: a glyph over its word. The place in use has the open row's surface and primary ink; the rest are
/// secondary until the pointer is on them.
private struct RailCell: View {
    var icon: String
    var title: String
    var help: String
    var on = false
    /// How many wait there, drawn small beside the glyph; nothing at zero.
    var count = 0
    /// Something is left half done there: an 8 pt dot, and what VoiceOver says for it.
    var dot: String?
    var dotFailed = false
    /// Drawn in accent: the one cell that asks to be clicked (a waiting update).
    var accent = false
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    static let size = CGSize(width: 60, height: 50)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).icon(17, on ? .semibold : .medium)
                    .frame(height: 20)
                    .overlay(alignment: .topTrailing) { badge.offset(x: 7, y: -3) }
                // Its own width, so a theme that sets labels in spaced capitals never cuts Calendar or Settings short.
                Text(title).type(.tiny, on ? .semibold : .regular, role: .label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .padding(.horizontal, 2)
            }
            .foregroundStyle(accent ? ink.accentText : (on || hovering ? ink.primary : ink.secondary))
            .frame(width: Self.size.width, height: Self.size.height)
            .rowSurface(open: on, marked: false, hovering: hovering && !on, radius: ink.radius.control, openFill: ink.paper)
            .contentShape(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var badge: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)").type(.tiny, .semibold).monospacedDigit()
                .foregroundStyle(ink.accentText)
                .fixedSize()
                .frame(width: 0, alignment: .leading)
                .accessibilityHidden(true)
        } else if dot != nil {
            Dot(color: dotFailed ? ink.red : ink.accent, size: 8).frame(width: 0, alignment: .leading).accessibilityHidden(true)
        }
    }

    private var label: String {
        if let dot { return "\(title), \(dot)" }
        if count > 0 { return "\(title), \(count) waiting" }
        return title
    }
}

/// An active project in the rail: its own tile, its name in the tooltip. One click opens its tree.
private struct RailProject: View {
    var project: ProjectSummary
    var on: Bool
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ProjectIcon(project: project)
                .frame(width: Height.regular + Space.s, height: Height.regular)
                .rowSurface(open: on, marked: false, hovering: hovering && !on, radius: ink.radius.control, openFill: ink.paper)
                .contentShape(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .onHover { hovering = $0 }
        .help("\(project.name): \(StepWords.whereItsAt(project))")
        .accessibilityLabel("\(project.name), project")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
