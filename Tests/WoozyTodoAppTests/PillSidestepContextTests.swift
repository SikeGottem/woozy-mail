// Tests the v2 step-aside wiring without a real mouse: drags, clicks, scrolls, misclicks and rests reported the way the monitors report them, what's under the pill, the learned bias in the preferences, and the signal in each log line.
import AppKit
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class PillSidestepContextTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: TimeInterval = 1000
    private var buttons = false
    private var census = WindowsUnderPill.Census(any: true, frontmost: true)

    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let home = CGRect(x: 1228, y: 819, width: 200, height: 44)
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pill-dodge-v2-\(UUID().uuidString)")
        suite = "woozy-sidestep-v2-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)
        clock = 1000
        buttons = false
        census = WindowsUnderPill.Census(any: true, frontmost: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        settings.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func model() -> PanelModel {
        let model = PanelModel(snapshot: PanelSnapshot(today: [TodoTask(id: 1, title: "Essay", section: "today", status: "todo")], doneToday: 1),
                               readout: .absent(.noFile), now: now, form: .pill, isKey: false, isSample: false)
        model.liveFloor = .distantPast
        return model
    }

    private final class Moves { var all: [CGVector?] = [] }

    private var logURL: URL { directory.appendingPathComponent(PillDodgeLog.fileName) }

    private func lines(_ sidestep: PillSidestep) -> [[String: Any]] {
        sidestep.log?.flush()
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    private func sidestep(_ model: PanelModel, moves: Moves) -> PillSidestep {
        let sidestep = PillSidestep(model: model, settings: settings, log: PillDodgeLog(url: logURL))
        sidestep.now = { [unowned self] in self.clock }
        sidestep.buttonsDown = { [unowned self] in self.buttons }
        sidestep.reduceMotion = { false }
        sidestep.underneath = { [unowned self] _ in self.census }
        sidestep.move = { offset, _ in moves.all.append(offset) }
        sidestep.hasTooltip = { false }
        return sidestep
    }

    private func steps(_ sidestep: PillSidestep) -> [[String: Any]] { lines(sidestep).filter { $0["type"] as? String == "step" } }

    // MARK: Drag

    func testADragThatBeganElsewhereStepsAndSaysSo() {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        sidestep.pressedElsewhere(at: CGPoint(x: 1300, y: 500), time: clock)
        buttons = true
        for step in 0...100 {
            clock += 0.008
            sidestep.pointer(CGPoint(x: 1300, y: 500 + 4 * CGFloat(step)), at: clock, home: home, visible: visible)
        }
        XCTAssertEqual(moves.all.count, 1)
        XCTAssertEqual(steps(sidestep).first?["signal"] as? String, "drag")
        XCTAssertNotNil(steps(sidestep).first?["bias"])
    }

    func testAPressOnThePillThatDragsHoldsIt() {
        let moves = Moves()
        let model = model()
        let sidestep = sidestep(model, moves: moves)
        // The press went to the pill, so the global monitor never saw it: no press from elsewhere, and the pill is pressed.
        model.pillPressed = true
        buttons = true
        for step in 0...100 {
            clock += 0.008
            sidestep.pointer(CGPoint(x: 1300, y: 500 + 4 * CGFloat(step)), at: clock, home: home, visible: visible)
        }
        XCTAssertTrue(moves.all.isEmpty)
    }

    // MARK: Clicks beside it

    func testAClickBesideItStepsOnlyOnceItIsDone() {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        let click = CGPoint(x: 1300, y: 805)
        sidestep.pressedElsewhere(at: click, time: clock)
        XCTAssertTrue(moves.all.isEmpty, "never before the click is done")
        clock += 0.09
        sidestep.releasedElsewhere(at: click, time: clock, home: home, visible: visible)
        XCTAssertEqual(moves.all.count, 1)
        XCTAssertEqual(steps(sidestep).first?["signal"] as? String, "beside_click")
    }

    func testAPressThatTravelledIsNotAClick() {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        sidestep.pressedElsewhere(at: CGPoint(x: 1300, y: 600), time: clock)
        clock += 0.3
        sidestep.releasedElsewhere(at: CGPoint(x: 1300, y: 805), time: clock, home: home, visible: visible)
        XCTAssertTrue(moves.all.isEmpty)
    }

    func testAClickBesideItOverTheBareDesktopStays() {
        census = WindowsUnderPill.Census(any: false, frontmost: false)
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        sidestep.pressedElsewhere(at: CGPoint(x: 1300, y: 805), time: clock)
        sidestep.releasedElsewhere(at: CGPoint(x: 1300, y: 805), time: clock + 0.1, home: home, visible: visible)
        XCTAssertTrue(moves.all.isEmpty)
    }

    // MARK: Scroll

    func testAScrollOnTheCollapsedPillSteps() {
        let moves = Moves()
        let model = model()
        let sidestep = sidestep(model, moves: moves)
        sidestep.scrolledOnPill(at: CGPoint(x: 1300, y: 840), time: clock, home: home, visible: visible)
        XCTAssertEqual(moves.all.count, 1)
        XCTAssertEqual(steps(sidestep).first?["signal"] as? String, "scroll")
    }

    func testAScrollWithThePanelOpenStays() {
        let moves = Moves()
        let model = model()
        model.form = .panel
        let sidestep = sidestep(model, moves: moves)
        sidestep.scrolledOnPill(at: CGPoint(x: 1300, y: 840), time: clock, home: home, visible: visible)
        XCTAssertTrue(moves.all.isEmpty)
    }

    // MARK: Misclick

    func testAMisclickStepsOnceTheCloseHasSettledAndMakesItEasier() {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        // The close: a touch with a grace period, and the morph.
        sidestep.morphed()
        sidestep.misclicked(at: CGPoint(x: 1300, y: 840))
        XCTAssertTrue(sidestep.wantsTicks)
        XCTAssertLessThan(sidestep.bias, 0)
        clock += 0.2
        sidestep.idle(cursor: CGPoint(x: 1300, y: 840), home: home, visible: visible)
        XCTAssertTrue(moves.all.isEmpty, "not mid-close")
        clock += 0.3
        sidestep.idle(cursor: CGPoint(x: 1300, y: 840), home: home, visible: visible)
        XCTAssertEqual(moves.all.count, 1, "the misclick overrides the close's grace")
        let all = lines(sidestep)
        XCTAssertEqual(all.first?["type"] as? String, "misclick")
        XCTAssertEqual(steps(sidestep).first?["signal"] as? String, "misclick")
    }

    // MARK: Rest

    private func rest(_ sidestep: PillSidestep, _ model: PanelModel, seconds: TimeInterval) {
        model.pointerInside = true
        let start = clock
        while clock - start < seconds {
            clock += 0.25
            sidestep.idle(cursor: CGPoint(x: 1300, y: 840), home: home, visible: visible)
        }
    }

    func testRestingOnItAfterUsingTheAppUnderneathSteps() {
        let moves = Moves()
        let model = model()
        let sidestep = sidestep(model, moves: moves)
        sidestep.scrolledElsewhere(time: clock)
        clock += 2
        rest(sidestep, model, seconds: 1.0)
        XCTAssertTrue(moves.all.isEmpty, "not yet")
        rest(sidestep, model, seconds: 0.5)
        XCTAssertEqual(moves.all.count, 1)
        XCTAssertEqual(steps(sidestep).first?["signal"] as? String, "rest")
    }

    func testRestingWhileThePillShowsItsTooltipStays() {
        let moves = Moves()
        let model = model()
        // This model reads no plan file, so its times are degraded and the pill has its tooltip up: the real check, not the test's.
        XCTAssertTrue(model.pillDegraded)
        let sidestep = sidestep(model, moves: moves)
        sidestep.hasTooltip = nil
        sidestep.scrolledElsewhere(time: clock)
        rest(sidestep, model, seconds: 3)
        XCTAssertTrue(moves.all.isEmpty)
    }

    func testRestingOnItOverTheDesktopOrAfterAClickStays() {
        census = WindowsUnderPill.Census(any: false, frontmost: false)
        let moves = Moves()
        let model = model()
        let bare = sidestep(model, moves: moves)
        bare.scrolledElsewhere(time: clock)
        rest(bare, model, seconds: 3)
        XCTAssertTrue(moves.all.isEmpty, "bare desktop")

        census = WindowsUnderPill.Census(any: true, frontmost: true)
        let clickMoves = Moves()
        let other = self.model()
        let clicked = sidestep(other, moves: clickMoves)
        clicked.scrolledElsewhere(time: clock)
        other.pointerInside = true
        clicked.idle(cursor: CGPoint(x: 1300, y: 840), home: home, visible: visible)
        clicked.touched(via: "click")
        rest(clicked, other, seconds: 3)
        XCTAssertTrue(clickMoves.all.isEmpty, "a reach that ended in a click")
    }

    // MARK: Learning

    func testAFalseFleeMakesItHarderAndTheBiasStaysBounded() {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        for round in 0..<12 {
            clock += 10
            let click = CGPoint(x: 1300, y: 805)
            sidestep.homeMoved()
            sidestep.stopped(at: .zero)
            sidestep.pressedElsewhere(at: click, time: clock)
            sidestep.releasedElsewhere(at: click, time: clock + 0.05, home: home, visible: visible)
            if round == 0 { XCTAssertEqual(moves.all.count, 1) }
            clock += 1
            sidestep.touched(via: "click")
        }
        XCTAssertGreaterThan(sidestep.bias, 0)
        XCTAssertLessThanOrEqual(sidestep.bias, 1)
        let flee = lines(sidestep).first { $0["type"] as? String == "false_flee" }
        XCTAssertEqual(flee?["signal"] as? String, "beside_click")
        settings.set(40.0, forKey: PillSidestep.biasKey)
        XCTAssertEqual(sidestep.bias, 1, "a stray value is clamped")
    }
}
