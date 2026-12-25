// What the Today list draws for its planning moves: the quiet "3 from earlier" line and the catch-up pass it opens (the line and card "Clear the pile" uses too), and on the calendar the drop catcher and the ghost of a task being dragged onto a time.
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore

/// One quiet line above the list while Today holds tasks from earlier days. A click opens the pass in its place.
struct CatchUpLine: View {
    var tasks: TasksModel
    var margin: CGFloat
    var style: TypeStyle
    var now: Date

    var body: some View {
        if let pass = tasks.catchUp, let task = tasks.catchUpTask {
            // No Done here; a task is ticked the normal way.
            PassCard(name: "Catch up", caption: caption(task), title: task.title, margin: margin, style: style, now: now, picking: pass.picking,
                     pick: { tasks.move(.day($0)) }, skip: { tasks.skipCatchUp() }, close: { tasks.closeCatchUp() }) {
                Chip(title: CatchUp.Choice.today.label) { tasks.move(.today) }
                Chip(title: CatchUp.Choice.tomorrow.label) { tasks.move(.tomorrow) }
                Chip(title: CatchUp.Choice.nextWeek.label) { tasks.move(.nextWeek) }
                Chip(title: "Pick a day", on: pass.picking) { tasks.togglePickDay() }
                Chip(title: CatchUp.Choice.noDate.label) { tasks.move(.noDate) }
            }
            // Fresh for each task, so a day picked for the last one never sits picked (and unclickable) on the next.
            .id(task.id)
        } else {
            let count = tasks.earlier.count
            if count > 0, tasks.status == .ready {
                PassLine(icon: "arrow.uturn.forward", words: CatchUp.lineWords(count), help: "Give each one a new day", margin: margin) { tasks.openCatchUp() }
            }
        }
    }

    /// "From Tue · 1 of 3"
    private func caption(_ task: TodoItem) -> String {
        let from = CatchUp.fromWords(task.dueDate, now: now) ?? "From earlier"
        guard let position = tasks.catchUpPosition, position.of > 1 else { return from }
        return "\(from)  ·  \(position.at) of \(position.of)"
    }
}

/// The quiet line that opens a pass: an icon in the margin, the words, and a chevron.
struct PassLine: View {
    var icon: String
    var words: String
    var help: String
    var margin: CGFloat
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).icon(IconSize.inline).foregroundStyle(ink.secondary)
                    .frame(width: margin).accessibilityHidden(true)
                Text(words).type(.note).foregroundStyle(hovering ? ink.primary : ink.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(ink.secondary)
                    .padding(.leading, Space.xs).opacity(hovering ? 1 : 0.6).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Height.compact)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.trailing, Space.m)
        .help(help)
        .accessibilityLabel("\(words). \(help)")
    }
}

/// A pass: one task at a time, what it is and where it can go.
struct PassCard<Choices: View>: View {
    /// What the pass is called, for VoiceOver.
    var name: String
    var caption: String
    var title: String
    /// Its project, where that helps to place it.
    var detail: String?
    var margin: CGFloat
    var style: TypeStyle
    var now: Date
    var picking: Bool
    var pick: (String) -> Void
    var skip: () -> Void
    var close: () -> Void
    @ViewBuilder var choices: Choices
    @Environment(\.ink) private var ink
    @State private var picked = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: 0) {
                Text(caption).type(.note).foregroundStyle(ink.secondary).monospacedDigit().lineLimit(1)
                Spacer(minLength: Space.s)
                IconButton(icon: "xmark", label: "Close \(name.lowercased())", help: "Close", action: close)
            }
            Text(title).type(style, .medium).foregroundStyle(ink.primary).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
            }
            Flow(spacing: Space.xs, lineSpacing: Space.hair) { choices }
            if picking {
                // Only a click on a day moves the task: the card setting its starting day never does.
                DatePicker("Day", selection: Binding(get: { picked }, set: { day in
                    picked = day
                    pick(LocalTime.dayString(day))
                }), in: LocalTime.calendar.startOfDay(for: now)..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .environment(\.timeZone, LocalTime.timeZone)
                    .frame(maxWidth: 240, alignment: .leading)
            }
            TextButton(title: "Skip for now", tone: .quiet, help: "Leave this one as it is", action: skip)
        }
        .padding(.leading, margin)
        .padding(.trailing, Space.s)
        .padding(.vertical, Space.s)
        .background(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous).fill(ink.hover.opacity(0.6)))
        .padding(.trailing, Space.s)
        .padding(.bottom, Space.xs)
        .onAppear { picked = LocalTime.date(fromDay: CatchUp.day(for: .tomorrow, now: now) ?? "") ?? now }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name): \(title)")
    }
}

/// Catches a task dragged out of the Today list over one day's column of hours. The ghost follows the pointer; only the drop writes.
struct TaskDropDelegate: DropDelegate {
    /// What a Today row's drag carries: its title as plain text.
    static let types: [UTType] = [.plainText]

    var tasks: TasksModel
    var day: Date
    var hourHeight: CGFloat

    func validateDrop(info: DropInfo) -> Bool {
        tasks.dragging != nil && tasks.canBlockTime && info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) { tasks.hoverDrop(day: day, y: info.location.y, hourHeight: hourHeight) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        tasks.hoverDrop(day: day, y: info.location.y, hourHeight: hourHeight)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { tasks.leaveDrop(day: day) }

    func performDrop(info: DropInfo) -> Bool {
        guard tasks.dragging != nil, let provider = info.itemProviders(for: [.plainText]).first else {
            tasks.endDrag()
            return false
        }
        let (tasks, day, hour, y) = (tasks, day, hourHeight, info.location.y)
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let text = (object as? NSString).map { String($0) }
            Task { @MainActor in tasks.drop(text: text, day: day, y: y, hourHeight: hour) }
        }
        return true
    }
}

/// Where a dragged task would be blocked: the calendar's own ghost, with the task's title and the block's times.
struct TaskDropGhost: View {
    var tasks: TasksModel
    var day: Date
    var columnWidth: CGFloat
    var hourHeight: CGFloat
    var color: Color

    var body: some View {
        if let slot = tasks.dropSlot, LocalTime.calendar.isDate(slot.start, inSameDayAs: day) {
            let hours = CalendarModel.wallHours(of: slot.end, on: day) - CalendarModel.wallHours(of: slot.start, on: day)
            Ghost(title: slot.title, range: shortRange(slot.start, slot.end), color: color, height: max(CGFloat(hours) * hourHeight - 2, 18))
                .frame(width: max(columnWidth - 4, 20))
                .offset(x: 2, y: CGFloat(CalendarModel.wallHours(of: slot.start, on: day)) * hourHeight)
        }
    }
}

extension View {
    /// A Today row that can be dragged onto the calendar. The drag carries the title, which the drop checks against the row.
    func draggableTask(_ item: TodoItem, tasks: TasksModel) -> some View {
        liveOnly {
            $0.onDrag {
                tasks.beginDrag(item)
                return NSItemProvider(object: item.title as NSString)
            }
        }
    }
}
