// Tests the step-aside wiring without a real mouse: holds read from the model, the default switch, the log of steps and false flees, the trip home, and that his saved place is never overwritten.
import AppKit
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class PillSidestepTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: TimeInterval = 1000

    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let home = CGRect(x: 1228, y: 819, width: 200, height: 44)

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pill-dodge-\(UUID().uuidString)")
        suite = "woozy-sidestep-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)
        clock = 1000
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        settings.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// Daytime, so the late-night reading never stands in.
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    private func model(_ tasks: [TodoTask] = [TodoTask(id: 1, title: "Essay", section: "today", status: "todo")]) -> PanelModel {
        let model = PanelModel(snapshot: PanelSnapshot(today: tasks, doneToday: 1), readout: .absent(.noFile), now: now, form: .pill, isKey: false, isSample: false)
        model.liveFloor = .distantPast
        return model
    }

    private var logURL: URL { directory.appendingPathComponent(PillDodgeLog.fileName) }

    private func lines() -> [[String: Any]] {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    private final class Moves {
        var all: [(offset: CGVector?, response: Double)] = []
    }

    private func sidestep(_ model: PanelModel, moves: Moves) -> PillSidestep {
        let sidestep = PillSidestep(model: model, settings: settings, log: PillDodgeLog(url: logURL))
        sidestep.now = { [unowned self] in self.clock }
        sidestep.buttonsDown = { false }
        sidestep.reduceMotion = { false }
        sidestep.move = { moves.all.append(($0, $1)) }
        return sidestep
    }

    /// Thrown from the bottom of the screen to the menu bar, straight through the pill, starting at `clock`.
    private func throwThrough(_ sidestep: PillSidestep, x: CGFloat = 1300) {
        let start = clock
        for step in 0...54 {
            let t = Double(step) * 0.008
            clock = start + t
            sidestep.pointer(CGPoint(x: x, y: 40 + 2000 * CGFloat(t)), at: clock, home: home, visible: visible)
        }
    }

    func testAPassThroughMovesThePillAndLogsTheStep() throws {
        let moves = Moves()
        let model = model()
        let sidestep = sidestep(model, moves: moves)
        throwThrough(sidestep)
        XCTAssertEqual(moves.all.count, 1)
        let move = try XCTUnwrap(moves.all.first)
        XCTAssertLessThan(try XCTUnwrap(move.offset).dx, 0)
        XCTAssertEqual(move.response, sidestep.tuning.stepResponse)
        sidestep.log?.flush()
        let line = try XCTUnwrap(lines().first)
        XCTAssertEqual(line["type"] as? String, "step")
        XCTAssertEqual(line["pill_kind"] as? String, model.displayedPill?.kind.rawValue)
        XCTAssertNotNil(line["speed"])
        XCTAssertNotNil(line["time_to_entry_ms"])
    }

    func testTheDefaultTurnsItOff() {
        settings.set(false, forKey: PillSidestep.defaultsKey)
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        XCTAssertFalse(sidestep.enabled)
        throwThrough(sidestep)
        XCTAssertTrue(moves.all.isEmpty)
        settings.removeObject(forKey: PillSidestep.defaultsKey)
        XCTAssertTrue(sidestep.enabled, "on unless he turns it off")
    }

    func testEachStateOfTheModelHoldsIt() {
        let cases: [(String, DodgeHold, (PanelModel, PillSidestep) -> Void)] = [
            ("panel open", .panelOpen, { model, _ in model.form = .panel }),
            ("capture key", .capture, { model, _ in model.isKey = true }),
            ("capture text", .capture, { model, _ in model.draft = "Buy milk" }),
            ("dragging", .dragging, { model, _ in model.dragging = true }),
            ("pressed", .dragging, { model, _ in model.pillPressed = true }),
            ("hidden for fullscreen", .animating, { model, _ in model.stageVisible = false }),
            ("mouse down", .mouseDown, { _, sidestep in sidestep.buttonsDown = { true } }),
            ("reduce motion", .reduceMotion, { _, sidestep in sidestep.reduceMotion = { true } }),
            ("test instance", .disabled, { _, sidestep in sidestep.testInstance = true }),
        ]
        for (name, hold, apply) in cases {
            let moves = Moves()
            let model = model()
            let sidestep = sidestep(model, moves: moves)
            apply(model, sidestep)
            XCTAssertTrue(sidestep.holds(at: clock).contains(hold), name)
            throwThrough(sidestep)
            XCTAssertTrue(moves.all.isEmpty, "\(name) must hold it still")
        }
    }

    func testAClickOrACloseGivesItAGracePeriod() {
        for touch in ["click", "close"] {
            let moves = Moves()
            let sidestep = sidestep(model(), moves: moves)
            if touch == "click" { sidestep.touched(via: nil) } else { sidestep.morphed() }
            XCTAssertTrue(sidestep.holds(at: clock).contains(.recentInteraction))
            throwThrough(sidestep)
            XCTAssertTrue(moves.all.isEmpty, touch)
            // Once the grace is over, it steps for a later pass-through.
            clock += 3
            throwThrough(sidestep)
            XCTAssertEqual(moves.all.count, 1, touch)
        }
    }

    func testAnOverduePillHoldsItsGround() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = TodoDatabase.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let model = model([TodoTask(id: 1, title: "Essay", section: "today", status: "todo", dueDate: formatter.string(from: yesterday))])
        XCTAssertEqual(model.displayedPill?.kind, .overdue)
        let moves = Moves()
        let sidestep = sidestep(model, moves: moves)
        XCTAssertTrue(sidestep.holds(at: clock).contains(.needsAttention))
        throwThrough(sidestep)
        XCTAssertTrue(moves.all.isEmpty)
    }

    func testAClickSoonAfterAStepIsLoggedAsAProbableFalseFlee() throws {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        throwThrough(sidestep)
        XCTAssertEqual(moves.all.count, 1)
        clock += 1.2
        sidestep.touched(via: "click")
        // A touch that isn't a click on the pill isn't counted.
        sidestep.touched(via: nil)
        sidestep.log?.flush()
        let flee = try XCTUnwrap(lines().last)
        XCTAssertEqual(flee["type"] as? String, "false_flee")
        XCTAssertEqual(flee["via"] as? String, "click")
        // From the step, which came part way through the throw, to the click 1.2 s after it ended.
        let afterMS = try XCTUnwrap(flee["after_ms"] as? Int)
        XCTAssertGreaterThan(afterMS, 1200)
        XCTAssertLessThan(afterMS, 1440)
        XCTAssertEqual(lines().count, 2)

        // After 3 s it's not counted.
        clock += 2.5
        sidestep.touched(via: "click")
        sidestep.log?.flush()
        XCTAssertEqual(lines().count, 2)
    }

    func testItComesHomeOnTheSlowSpringAndLogsIt() throws {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        throwThrough(sidestep)
        XCTAssertTrue(sidestep.isAside)
        let away = CGPoint(x: 400, y: 300)
        for _ in 0..<7 {
            clock += 0.25
            sidestep.idle(cursor: away, home: home)
        }
        XCTAssertEqual(moves.all.count, 1, "not before 2 s")
        for _ in 0..<2 {
            clock += 0.25
            sidestep.idle(cursor: away, home: home)
        }
        XCTAssertEqual(moves.all.count, 2)
        XCTAssertNil(moves.all.last?.offset)
        XCTAssertEqual(moves.all.last?.response, sidestep.tuning.returnResponse)
        XCTAssertFalse(sidestep.isAside)
        sidestep.log?.flush()
        XCTAssertEqual(lines().last?["type"] as? String, "return")
    }

    func testReduceMotionSendsAStandingAsidePillHomeAtOnce() {
        let moves = Moves()
        let sidestep = sidestep(model(), moves: moves)
        throwThrough(sidestep)
        sidestep.reduceMotion = { true }
        clock += 0.3
        sidestep.idle(cursor: CGPoint(x: 1300, y: 840), home: home)
        XCTAssertEqual(moves.all.count, 2)
        XCTAssertNil(moves.all.last?.offset)
        XCTAssertEqual(moves.all.last?.response, 0, "no slide under Reduce Motion")
    }

    // MARK: The controller

    func testStandingAsideNeverOverwritesHisSavedPlaceAndComesBackExactly() throws {
        let model = model()
        let controller = PanelController(model: model, settings: settings)
        let start = controller.cornerForTest
        controller.savePositionForTest()
        let savedX = settings.double(forKey: "stageOffsetX")
        let savedY = settings.double(forKey: "stageOffsetY")

        controller.stepAsideForTest(CGVector(dx: -156, dy: 0))
        XCTAssertEqual(controller.cornerForTest.x, start.x - 156, accuracy: 0.001)
        XCTAssertEqual(controller.homeForTest, start)
        controller.savePositionForTest()
        XCTAssertEqual(settings.double(forKey: "stageOffsetX"), savedX, accuracy: 0.001)
        XCTAssertEqual(settings.double(forKey: "stageOffsetY"), savedY, accuracy: 0.001)

        controller.stepAsideForTest(nil)
        XCTAssertEqual(controller.cornerForTest, start, "home to the point")
        XCTAssertNil(controller.homeForTest)
    }

    func testATestInstanceNeverStepsAside() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["WOOZY_TODO_DB"] != nil, environment["WOOZY_TODO_TEST_ORIGIN"] == nil else { throw XCTSkip("only an off-screen test instance") }
        let controller = PanelController(model: model(), settings: settings)
        XCTAssertTrue(controller.sidestepForTest.holds(at: 0).contains(.disabled))
    }
}
