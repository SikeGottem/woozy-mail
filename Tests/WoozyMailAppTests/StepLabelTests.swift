// Tests node labels and due dates on the Tasks tree: the label file, the model's naming of stages and cards, the layout's room for a label, and the typed-date path.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

private func tempFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("step-labels-\(UUID().uuidString)")
}

@Test func labelsRoundTripThroughTheFileAndAClearedSetLeavesNoFile() {
    let folder = tempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = FileStepLabelStore.inFolder(folder)
    #expect(store.load().isEmpty, "no file is no labels")
    store.save([481: "Illustration", 480: "Concept"])
    #expect(FileStepLabelStore.inFolder(folder).load() == [481: "Illustration", 480: "Concept"])
    #expect(store.url.lastPathComponent == "step-labels.json")
    store.save([:])
    #expect(!FileManager.default.fileExists(atPath: store.url.path))
}

@Test func aBrokenOrOddFileReadsAsNoLabelsNeverACrash() throws {
    let folder = tempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = FileStepLabelStore.inFolder(folder)
    try Data("{ not json".utf8).write(to: store.url)
    #expect(store.load().isEmpty)
    try Data("[1,2,3]".utf8).write(to: store.url)
    #expect(store.load().isEmpty)
    let long = String(repeating: "y", count: 90)
    try Data(#"{"12":"Fine","x":"No id","0":"Zero","13":"   ","14":"\#(long)"}"#.utf8).write(to: store.url)
    #expect(store.load() == [12: "Fine", 14: String(repeating: "y", count: StepLabels.limit)], "bad ids and empty labels drop, long ones are cut")
}

@MainActor
private func zine(store: StepLabelStoring = MemoryStepLabelStore()) async -> ProjectsModel {
    let model = ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow }, labelStore: store)
    await model.refresh()
    await model.select(8).value
    return model
}

@MainActor @Test func namingAStageWritesItsStepsAndClearingTakesItFromAll() async throws {
    let store = MemoryStepLabelStore()
    let model = await zine(store: store)
    let stage = try #require(model.layout?.card(of: 481))
    #expect(stage.kind == .stage && stage.stepIDs == [481, 482, 483, 484, 485, 486])
    #expect(model.label(for: stage) == nil)
    model.setLabel("  Illustration ", for: stage)
    #expect(model.label(for: stage) == "Illustration")
    #expect(store.load() == Dictionary(uniqueKeysWithValues: stage.stepIDs.map { ($0, "Illustration") }))
    model.setLabel("", for: stage)
    #expect(model.label(for: stage) == nil && store.load().isEmpty)
}

@MainActor @Test func aSingleCardKeepsItsOwnLabelAndALabelIsCapped() async throws {
    let model = await zine()
    model.setLabel(String(repeating: "q", count: 80), forStep: 480)
    #expect(model.label(ofStep: 480)?.count == StepLabels.limit)
    #expect(model.label(ofStep: 487) == nil, "other cards are untouched")
    model.setLabel(nil, forStep: 480)
    #expect(model.label(ofStep: 480) == nil)
}

@MainActor @Test func aStageShowsTheMajorityLabelAndANewMemberTakesIt() async throws {
    let store = MemoryStepLabelStore([481: "Visuals", 482: "Visuals", 483: "Frontend"])
    let model = await zine(store: store)
    let stage = try #require(model.layout?.card(of: 481))
    #expect(model.label(for: stage) == "Visuals", "most of its steps carry it")
    #expect(model.labels[484] == "Visuals" && model.labels[486] == "Visuals", "steps with none take it on load")
    #expect(model.labels[483] == "Frontend", "a step with its own is left alone")
    #expect(store.load()[485] == "Visuals", "and it is kept")
    await model.addBeside(481, title: "Draw the endpaper").value
    let added = try #require(model.detail?.steps.first { $0.title == "Draw the endpaper" })
    #expect(model.labels[added.id] == nil, "alone it is not on the stage yet")
    await model.addDependency(task: 487, after: added.id).value
    #expect(model.layout?.card(of: added.id)?.kind == .stage)
    #expect(model.labels[added.id] == "Visuals", "a step that joins the stage shows under its label")
}

@MainActor @Test func theLabelsGoToTheModelFromTheStoreAndNeverTouchTheSource() async throws {
    let model = await zine(store: MemoryStepLabelStore([480: "Concept"]))
    #expect(model.label(ofStep: 480) == "Concept")
}

// MARK: - Room for a label

@Test func aLabelAddsOneNoteLineToASingleCardAndNothingToAStage() throws {
    let layout = FlowLayout(steps: [ProjectStep(id: 1, title: "Order boards", sortOrder: 0), ProjectStep(id: 2, title: "Print parts", sortOrder: 1, after: [1])])
    let card = try #require(layout.card(of: 1))
    let bare = FlowMeasure.height(card, in: layout, width: 240, face: .system)
    let named = FlowMeasure.height(card, in: layout, width: 240, face: .system, label: "Visuals")
    #expect(named - bare == FlowMeasure.labelRoom(face: .system))
    #expect(named > bare)
    #expect(FlowMeasure.height(card, in: layout, width: 240, face: .system, editing: true) == named, "the room is kept while it is typed")
}

@Test(arguments: [TypeFace.system])
func aStagesLabelHasRoomBesideTheCountAtEveryCardWidthAndALongOneIsCut(face: TypeFace) {
    for width in [240.0, 270.0, 296.0] {
        for count in ["3 steps", "1 of 3 done", "6 steps done"] {
            let room = FlowMeasure.stageLabelRoom(cardWidth: width, count: count, face: face)
            #expect(room > 90, "a label keeps a useful width at \(width) beside \(count)")
            let shortLabel = FlowMeasure.stageLabelFits("Visuals", room: room, face: face)
            #expect(shortLabel)
            let wide = String(repeating: "W", count: StepLabels.limit)
            #expect(!FlowMeasure.stageLabelFits(wide, room: room, face: face), "forty wide letters are cut with an ellipsis, not run over the count")
        }
    }
    let done = FlowMeasure.stageLabelRoom(cardWidth: 240, count: "3 steps", face: face)
    let folded = FlowMeasure.stageLabelRoom(cardWidth: 240, count: "3 steps", leading: FlowSizes.marker + Space.s, trailing: IconSize.inline + Space.s, face: face)
    #expect(folded < done, "the done mark and chevron take room too")
}

@Test(arguments: [FlowAxis.horizontal, FlowAxis.vertical])
func aLabelledCardsFlowStillKeepsEveryCardApartInBothDirections(axis: FlowAxis) throws {
    let layout = FlowLayout(steps: [ProjectStep(id: 1, title: "A", sortOrder: 0), ProjectStep(id: 2, title: "B", sortOrder: 1, after: [1]),
                                    ProjectStep(id: 3, title: "C", sortOrder: 2, after: [1])])
    let labels: [Int: String] = [1: "Concept", 2: "Visuals"]
    let geometry = FlowGeometry(layout: layout, availableWidth: 900, axis: axis, metrics: FlowSizes.metrics(.system)) { card, w in
        FlowMeasure.height(card, in: layout, width: w, face: .system, label: card.stepIDs.first.flatMap { labels[$0] })
    }
    let frames = layout.cards.compactMap { geometry.frame($0.id) }
    for (i, a) in frames.enumerated() { for b in frames[(i + 1)...] { #expect(!a.intersects(b)) } }
    let oneCard = try #require(layout.card(of: 1)), threeCard = try #require(layout.card(of: 3))
    let one = try #require(geometry.frame(oneCard.id)), three = try #require(geometry.frame(threeCard.id))
    #expect(one.height > three.height, "the labelled card is taller")
}

// MARK: - Due dates

@MainActor @Test func typedWordsBecomeADayThroughTheToDoBarsOwnParser() {
    // Thursday 26 Nov 2026, 2:10 pm in Sydney.
    #expect(ProjectsModel.dueDay(from: "tomorrow", now: snapshotNow) == "2026-11-27")
    #expect(ProjectsModel.dueDay(from: "fri", now: snapshotNow) == "2026-11-27")
    #expect(ProjectsModel.dueDay(from: "9 dec", now: snapshotNow) == "2026-12-09")
    #expect(ProjectsModel.dueDay(from: "  today ", now: snapshotNow) == "2026-11-26")
    #expect(ProjectsModel.dueDay(from: "banana", now: snapshotNow) == nil)
    #expect(ProjectsModel.dueDay(from: "", now: snapshotNow) == nil)
}

@MainActor @Test func theDuePicksAreSydneyDaysFromTheModelsClock() async {
    let model = await zine()
    let picks = model.duePicks
    #expect(picks.today == "2026-11-26" && picks.tomorrow == "2026-11-27" && picks.nextWeek == "2026-12-03")
    #expect(model.dueFromText("sat") == "2026-11-28")
}

@MainActor @Test func settingADueDayIsDrawnAtOnceAndOffersUndoAndClearingTakesTheDate() async throws {
    let model = await zine()
    var notes: [(String, String?)] = []
    model.toast = { text, action, _, _ in notes.append((text, action)) }
    let write = model.setDue(task: 483, day: "2026-12-11")
    #expect(model.step(483)?.dueDate == "2026-12-11")
    await write.value
    #expect(model.step(483)?.dueDate == "2026-12-11")
    #expect(notes.last?.0 == "Due 11 Dec: Draw the recipe spread" && notes.last?.1 == "Undo")
    await model.setDue(task: 483, day: nil).value
    #expect(model.step(483)?.dueDate == nil)
    #expect(notes.last?.0 == "No date for Draw the recipe spread")
    let notesBeforeNoOp = notes.count
    await model.setDue(task: 483, day: nil).value
    #expect(notes.count == notesBeforeNoOp, "no change is a quiet no-op")
}

@MainActor @Test func theDatePickerOpensWithTheStepsCardAndClosesWithIt() async {
    let model = await zine()
    model.pickDate(for: 487)
    #expect(model.openStepID == 487 && model.datePickerStepID == 487)
    model.openStep(488)
    #expect(model.datePickerStepID == nil)
    model.pickDate(for: 488)
    model.closeStep()
    #expect(model.datePickerStepID == nil && model.openStepID == nil)
}
