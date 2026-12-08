// Tests the rules for node labels: cleaning a typed label, the label a stage shows when its steps disagree, and which steps take it on.
import Testing
import WoozyMailCore

@Test func aLabelIsOneTrimmedLineCutAtTheLimitAndEmptyIsNone() {
    #expect(StepLabels.clean("  Visuals  ") == "Visuals")
    #expect(StepLabels.clean("Front\n  end\tbits") == "Front end bits")
    #expect(StepLabels.clean("   ") == nil)
    #expect(StepLabels.clean(nil) == nil)
    let long = String(repeating: "word ", count: 20)
    let cut = StepLabels.clean(long)
    #expect(cut != nil && cut!.count <= StepLabels.limit && !cut!.hasSuffix(" "))
    #expect(StepLabels.clean(String(repeating: "x", count: 100))?.count == StepLabels.limit)
}

@Test func aStageShowsTheLabelMostOfItsStepsCarryAndTiesGoToTheLowestId() {
    #expect(StepLabels.stageLabel(members: [1, 2, 3], labels: [:]) == nil)
    #expect(StepLabels.stageLabel(members: [1, 2, 3], labels: [2: "Visuals"]) == "Visuals", "unlabelled steps do not vote")
    #expect(StepLabels.stageLabel(members: [1, 2, 3], labels: [1: "Backend", 2: "Visuals", 3: "Visuals"]) == "Visuals")
    #expect(StepLabels.stageLabel(members: [4, 5, 6, 7], labels: [4: "Zed", 5: "Alpha", 6: "Zed", 7: "Alpha"]) == "Zed", "a tie: the lowest step id's label")
    #expect(StepLabels.stageLabel(members: [4, 5], labels: [4: "B", 5: "A"]) == "B")
    #expect(StepLabels.stageLabel(members: [1, 2], labels: [9: "Elsewhere"]) == nil, "only its own steps vote")
}

@Test func aStepAddedToALabelledStageTakesItsLabelAndSavedStepsOnly() {
    let taken = StepLabels.adoptions(members: [1, 2, 3, -5], labels: [1: "Visuals", 2: "Visuals"])
    #expect(taken == [3: "Visuals"])
    #expect(StepLabels.adoptions(members: [1, 2], labels: [:]).isEmpty)
    #expect(StepLabels.adoptions(members: [1, 2], labels: [1: "A", 2: "B"]).isEmpty, "named steps are never overwritten")
}
