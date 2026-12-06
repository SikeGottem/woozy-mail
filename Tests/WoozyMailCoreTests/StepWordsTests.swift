// Tests the short words made from step titles: "After" lines, entry-stub words, and the sidebar's "where it's at".
import Foundation
import Testing
import WoozyMailCore

@Suite struct StepWordsTests {
    @Test func shortTitlesDropAVerbOnlyWhenItReadsWell() {
        #expect(StepWords.shortTitle("Design the gripper") == "the gripper")
        #expect(StepWords.shortTitle("Write the inverse kinematics") == "the inverse kinematics")
        #expect(StepWords.shortTitle("Wire the servo driver to the Pi") == "the servo driver")
        #expect(StepWords.shortTitle("Calibrate each servo's range") == "calibrating each servo's range")
        #expect(StepWords.shortTitle("First reach test") == "first reach test")
        #expect(StepWords.shortTitle("Reply to Juno about the kiln") == "replying to Juno")
        #expect(StepWords.shortTitle("Maren signs off the proof.") == "Maren signs off the proof")
        #expect(StepWords.shortTitle("TPX2041 site analysis") == "TPX2041 site analysis")
        #expect(StepWords.shortTitle("Design the") == "designing the")
        #expect(StepWords.shortTitle("Order parts") == "ordering parts")
        #expect(StepWords.shortTitle("Pick up a cup and put it down") == "picking up a cup")
        #expect(StepWords.shortTitle("Collect every single receipt and invoice and statement") == "Collect every single receipt")
        #expect(StepWords.shortTitle("Gather every last little scrap of paper") == "Gather every last little scrap")
        #expect(StepWords.shortTitle("Moodboard") == "Moodboard")
        #expect(StepWords.shortTitle("   ") == "")
    }

    @Test func afterTextJoinsWithAnd() {
        #expect(StepWords.afterText(["the wiring"]) == "After the wiring")
        #expect(StepWords.afterText(["a", "b"]) == "After a and b")
        #expect(StepWords.afterText(["a", "b", "c"]) == "After a and 2 more")
        #expect(StepWords.afterText(["the inverse kinematics", "calibrating each servo's range"])
            == "After the inverse kinematics and calibrating each servo's range", "two are always both named; the line wraps")
        #expect(!StepWords.afterText(["a", "b"]).contains("more"))
        #expect(!StepWords.afterText(["a", "b", "c", "d"]).contains("…"))
        #expect(StepWords.stubText(title: "Approve the signage proof", projectName: "Fernhill rebrand")
            == "After the signage proof · Fernhill rebrand")
    }

    @Test func whereItsAtFromASummary() {
        func p(_ status: ProjectStatus = .active, open: Int = 5, done: Int = 3, now: String? = nil, canStart: Int = 0) -> String {
            StepWords.whereItsAt(ProjectSummary(id: 1, name: "X", status: status, openCount: open, doneCount: done, nowTitle: now,
                                                  canStartCount: canStart))
        }
        #expect(p(now: "Wire the servo driver to the Pi", canStart: 2) == "Wiring the servo driver, 2 more can start")
        #expect(StepWords.whereItsAtShort(ProjectSummary(id: 1, name: "X", status: .active, openCount: 5, doneCount: 1,
                                                           nowTitle: "Print the follower arm parts", canStartCount: 5))
            == "Printing the follower arm parts", "a narrow row names only what is in progress")
        #expect(p(now: "Reply to Juno about the kiln") == "Replying to Juno")
        #expect(p(now: "Playtest build", canStart: 1) == "Playtest build, 1 more can start")
        #expect(p(canStart: 2) == "2 steps can start")
        #expect(p() == "Everything is waiting")
        #expect(p(open: 0) == "All done")
        #expect(p(open: 0, done: 0) == "No steps yet")
        #expect(p(.onHold, canStart: 2) == "On hold")
        #expect(p(.done) == "Done")
        #expect(p(.archived) == "Archived")
    }
}
