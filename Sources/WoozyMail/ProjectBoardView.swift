// The Tasks screen's board view: Doing now, Can start, Waiting and Done columns of cards for every task, with cards dragged between columns to change their status.
import SwiftUI
import WoozyMailCore

struct ProjectBoardView: View {
    var model: ProjectsModel

    /// The prototype's four columns: 16 apart, never narrower than this. Cards fill their column, so the board sits a card's
    /// inset outside the text edge and the card's words land on it.
    private let minColumn: CGFloat = 176
    private let gap = Space.l
    private var inset: CGFloat { Edge.gutter - Edge.hang }

    var body: some View {
        GeometryReader { geo in
            let columns = ProjectsModel.Standing.allCases.count
            let room = geo.size.width - inset * 2 - gap * CGFloat(columns - 1)
            let width = max(minColumn, room / CGFloat(columns))
            SheetScroll(axes: [.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: Space.l) {
                    TaskFilterBar(model: model, showsGroup: false, showsStatus: false)
                        .padding(.horizontal, Edge.hang)
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(model.boardColumns) { column in
                            BoardColumnView(model: model, column: column).frame(width: width, alignment: .topLeading)
                        }
                    }
                }
                .padding(.horizontal, inset)
                .padding(.bottom, Space.xxl)
                .frame(minWidth: geo.size.width, alignment: .topLeading)
            }
        }
    }
}

/// One column. It takes a dropped card: Doing now starts the task, Done completes it (an explicit drop), the others take a
/// started or done task back to to-do.
private struct BoardColumnView: View {
    var model: ProjectsModel
    var column: ProjectsModel.BoardColumn
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var targeted = false

    /// Ideas are off the tree, so they are in no column (the prototype's board leaves them out).
    private var rows: [ProjectsModel.TaskRow] { column.rows.filter { !$0.step.isIdea } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Dot(color: column.standing.colour(ink), size: 9)
                Text(column.standing.label).type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
                Text("\(rows.count)").type(.note).foregroundStyle(ink.secondary).monospacedDigit()
            }
            .frame(minHeight: Height.compact)
            .padding(.leading, Edge.hang)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if isSnapshot {
                ForEach(rows) { row in BoardCard(model: model, row: row) }
            } else {
                LazyVStack(alignment: .leading, spacing: Space.s) {
                    ForEach(rows) { row in BoardCard(model: model, row: row) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous).fill(targeted ? ink.hover : .clear).padding(-Space.xs))
        .liveOnly {
            $0.onDrop(of: [.plainText], isTargeted: $targeted) { providers in
                model.receive(providers) { item in model.drop(task: item.taskID, on: column.standing) }
            }
        }
    }
}

private struct BoardCard: View {
    var model: ProjectsModel
    var row: ProjectsModel.TaskRow
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let step = row.step
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(step.title)
                .type(.body)
                .foregroundStyle(row.standing == .done ? ink.secondary : ink.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                TaskProjectMark(project: row.project)
                Text(row.project?.name ?? "Not in a project").lineLimit(1).truncationMode(.tail)
                if let due = TaskDue.words(step.dueDate) {
                    Text(due).foregroundStyle(TaskDue.isLate(row, today: model.today) ? ink.red : ink.secondary).lineLimit(1).fixedSize()
                }
            }
            .type(.note)
            .foregroundStyle(ink.secondary)
            if row.standing == .waiting, !row.waitingOnNames.isEmpty {
                Text("After " + row.waitingOnNames.joined(separator: ", ")).type(.note).foregroundStyle(ink.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.s + Space.hair)
        .padding(.horizontal, Edge.hang)
        .background(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous).fill(ink.style.cards == .ruled ? (hovering ? ink.hover : .clear) : (hovering ? ink.hover : (ink.style.loud == nil ? ink.wash : .clear))))
        // A ruled style: the card is an outline.
        .overlay { if ink.style.cards == .ruled { Rectangle().strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
        // Loud blocks: the card is a raised block, outlined on its hard shadow.
        .loudBlock(ink, fill: ink.raised, shape: RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous), words: false)
        .onHover { hovering = $0 }
        .liveOnly {
            $0.onDrag {
                model.beginDrag(step.isIdea ? .idea(step.id) : (step.projectID == nil ? .loose(step.id) : .step(step.id)))
                return NSItemProvider(object: step.title as NSString)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
