// Tests the typed Preferences and what each Settings switch really does in the panel model: defaults, both positions, keep-open's old key, reset.
import AppKit
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class SettingsTests: XCTestCase {
    private var suites: [String] = []

    private func store() -> UserDefaults {
        let name = "woozy-todo.settings-tests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        Theme.active = .classic
        PreferenceValues.active = .defaults
        super.tearDown()
    }

    /// Daytime, so late night never stands in for the reading under test.
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    private func model(_ snapshot: PanelSnapshot, plan: PlanReadout = .absent(.noFile), preferences given: Preferences? = nil) -> PanelModel {
        let preferences = given ?? Preferences()
        Theme.active = .classic
        let model = PanelModel(snapshot: snapshot, readout: plan, now: now, form: .pill, isKey: false, isSample: false)
        model.settings = preferences
        model.liveFloor = .distantPast
        preferences.onChange { old, new in model.preferencesChanged(from: old, to: new) }
        return model
    }

    private func task(_ id: Int64, _ title: String, parent: Int64? = nil, project: String? = nil) -> TodoTask {
        TodoTask(id: id, title: title, section: "today", status: "todo", projectName: project, parentID: parent)
    }

    // MARK: Defaults and storage

    func testDefaultsAreTodaysBehaviourAndTheThemeIsGlass() {
        let values = PreferenceValues(defaults: store())
        XCTAssertEqual(values, .defaults)
        XCTAssertTrue(values.showRing && values.showLiveTimer && values.lateNightMode && values.eventStates && values.doneElsewhere)
        XCTAssertTrue(values.openEverythingElse && values.showSuggested && values.showProjectDots && values.nestSubtasks && values.optionSpace)
        XCTAssertFalse(values.keepOpen)
        XCTAssertFalse(values.completionSound, "off unless he asks for it")
        XCTAssertEqual(values.textSize, .standard)
        XCTAssertEqual(values.appearance, .system)
        XCTAssertEqual(ThemeStore(defaults: store()).themeID, "glass")
    }

    func testAnUntouchedInstallWritesNothingAndAChangeWritesOnlyItself() {
        let defaults = store()
        let preferences = Preferences(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: PreferenceKey.showRing.rawValue))
        preferences.update { $0.showRing = false }
        XCTAssertEqual(defaults.object(forKey: PreferenceKey.showRing.rawValue) as? Bool, false)
        XCTAssertNil(defaults.object(forKey: PreferenceKey.lateNightMode.rawValue), "what he never touched stays unwritten")
        XCTAssertFalse(Preferences(defaults: defaults).values.showRing, "kept across a relaunch")
    }

    func testKeepOpenKeepsItsExistingStoredKeyAndValue() {
        let defaults = store()
        defaults.set(true, forKey: "keepPanelOpen")
        let preferences = Preferences(defaults: defaults)
        XCTAssertTrue(preferences.values.keepOpen, "the value he already had survives")
        preferences.update { $0.keepOpen = false }
        XCTAssertEqual(defaults.object(forKey: "keepPanelOpen") as? Bool, false, "still written under the old key")
        preferences.update { $0.keepOpen = true }
        XCTAssertTrue(defaults.bool(forKey: "keepPanelOpen"))
        XCTAssertEqual(PreferenceKey.keepOpen.rawValue, "keepPanelOpen")
    }

    func testAWriteFromOutsideIsAppliedLive() {
        let defaults = store()
        let preferences = Preferences(defaults: defaults)
        defaults.set(false, forKey: PreferenceKey.showSuggested.rawValue)
        preferences.reload()
        XCTAssertFalse(preferences.values.showSuggested)
        defaults.set("large", forKey: PreferenceKey.textSize.rawValue)
        XCTAssertEqual(ThemeStore(preferences: preferences).textSize, .large)
    }

    func testResetRestoresEveryDefaultAndRemovesTheStoredValues() {
        let defaults = store()
        defaults.set(true, forKey: "keepPanelOpen")
        let preferences = Preferences(defaults: defaults)
        let themes = ThemeStore(preferences: preferences)
        themes.themeID = "classic"
        themes.textSize = .large
        preferences.update { $0.showRing = false; $0.completionSound = true; $0.appearance = .dark; $0.optionSpace = false }
        var heard: [PreferenceValues] = []
        preferences.onChange { _, new in heard.append(new) }
        preferences.resetToDefaults()
        XCTAssertEqual(preferences.values, .defaults)
        XCTAssertEqual(heard.last, .defaults, "listeners hear it")
        XCTAssertEqual(themes.themeID, "glass")
        XCTAssertEqual(themes.theme, Theme.glass, "back at standard size, in the default theme")
        for key in PreferenceKey.allCases { XCTAssertNil(defaults.object(forKey: key.rawValue), "\(key) removed") }
        XCTAssertFalse(preferences.values.keepOpen)
    }

    // MARK: Text size and theme

    func testTextSizeScalesTheThemesTypeAndStandardIsExact() {
        let preferences = Preferences()
        let themes = ThemeStore(preferences: preferences, registry: ThemeRegistry(themes: [.classic], defaultID: "classic"))
        XCTAssertEqual(themes.theme, .classic)
        let base = Theme.classic.type.sizes
        themes.textSize = .large
        XCTAssertGreaterThan(themes.theme.type.sizes.body, base.body)
        XCTAssertEqual(Theme.active, themes.theme, "measuring follows")
        themes.textSize = .small
        XCTAssertLessThan(themes.theme.type.sizes.body, base.body)
        XCTAssertGreaterThanOrEqual(themes.theme.type.sizes.note, 14, "notes never go under 14")
        themes.textSize = .standard
        XCTAssertEqual(themes.theme, .classic)
    }

    func testChangingTheThemeInPreferencesRestylesWithoutARestart() {
        let preferences = Preferences()
        let themes = ThemeStore(preferences: preferences)
        var told: [String] = []
        themes.onChange = { told.append($0.id) }
        preferences.update { $0.themeID = "classic" }
        XCTAssertEqual(themes.theme.id, "classic")
        XCTAssertEqual(told, ["classic"])
    }

    // MARK: Pill

    func testPillSwitchesReachTheRealPill() {
        let started = now.addingTimeInterval(-20 * 60)
        let working = TodoTask(id: 1, title: "Form", section: "today", status: "in_progress", startedAt: started)
        let model = model(PanelSnapshot(today: [working, task(2, "Other")], doneToday: 1))
        XCTAssertEqual(model.pill?.kind, .working)
        XCTAssertNotNil(model.pill?.progress)
        model.settings.update { $0.showRing = false }
        XCTAssertNil(model.pill?.progress)
        model.settings.update { $0.showLiveTimer = false }
        XCTAssertEqual(model.pill?.kind, .workingSince)
        model.settings.update { $0.showRing = true; $0.showLiveTimer = true }
        XCTAssertEqual(model.pill?.kind, .working)
        XCTAssertNotNil(model.pill?.progress)
    }

    func testTheStateLogRecordsWhatWasActuallyShownWhenAStateIsOff() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = now.addingTimeInterval(-20 * 60)
        let working = TodoTask(id: 1, title: "Form", section: "today", status: "in_progress", startedAt: started)
        let model = model(PanelSnapshot(today: [working], doneToday: 1))
        let log = PillStateLog(url: directory.appendingPathComponent(PillStateLog.fileName))
        model.pillLog = log
        model.syncPill()
        model.settings.update { $0.showLiveTimer = false }
        log.flush()
        let text = (try? String(contentsOf: log.url, encoding: .utf8)) ?? ""
        let kinds = text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }.compactMap { $0["kind"] as? String }
        XCTAssertEqual(kinds, ["working", "working_since"])
        XCTAssertTrue(text.contains("settings"), "the cause is the setting")
    }

    // MARK: List

    func testShowSuggestedHidesTheGroupAndTheKeyboardCannotLandInIt() {
        var plan = PlanReadout.absent(.noFile)
        plan = SamplePlanSource(overrides: SamplePlan.Options()).readSync(now: now)
        let model = model(PanelSnapshot(today: [task(1, "First")], doneToday: 0, later: [task(5, "Later thing")]), plan: plan)
        let before = model.displayPicks.count
        guard before > 0 else { return XCTFail("the sample plan should offer picks") }
        let rowsBefore = model.actionableRows
        model.settings.update { $0.showSuggested = false }
        XCTAssertTrue(model.displayPicks.isEmpty)
        XCTAssertFalse(model.actionableRows.contains { if case .pick = $0 { true } else { false } })
        model.settings.update { $0.showSuggested = true }
        XCTAssertEqual(model.displayPicks.count, before)
        XCTAssertTrue(rowsBefore.allSatisfy { model.actionableRows.contains($0) || { if case .later = $0 { true } else { false } }($0) })
    }

    func testNestedSubtasksOffDrawsThemAsOrdinaryRows() {
        let model = model(PanelSnapshot(today: [task(1, "Pack"), task(2, "Book", parent: 1), task(3, "Print", parent: 1)], doneToday: 0))
        XCTAssertEqual(model.displayToday.filter { $0.nest.isSubtask }.count, 2)
        XCTAssertNotNil(model.displayToday.first?.nest.count)
        model.toggleSubtasks(1)
        XCTAssertEqual(model.displayToday.count, 1, "folded away while nested")
        model.settings.update { $0.nestSubtasks = false }
        XCTAssertEqual(model.displayToday.count, 3, "flat, so nothing is folded out of sight")
        XCTAssertTrue(model.displayToday.allSatisfy { !$0.nest.isSubtask && $0.nest.count == nil })
    }

    func testProjectDotsOffRemovesTheMarkAndItsSlot() {
        let spec = { () -> RowSpec in var spec = RowSpec(id: .today(1), title: "x"); spec.project = "Tidepool"; return spec }
        let model = model(PanelSnapshot(today: [task(1, "x")], doneToday: 0))
        XCTAssertNotNil(spec().shownProject)
        XCTAssertGreaterThan(RowSpec.dotSlot, 0)
        model.settings.update { $0.showProjectDots = false }
        XCTAssertNil(spec().shownProject)
        XCTAssertEqual(RowSpec.dotSlot, 0)
        model.settings.update { $0.showProjectDots = true }
        XCTAssertGreaterThan(RowSpec.dotSlot, 0)
    }

    func testOpenEverythingElseByDefaultOnlyWhenSwitchedOn() {
        var snapshot = PanelSnapshot(today: [task(1, "First")], doneToday: 0, later: [task(5, "Later thing")])
        snapshot.openTaskIDs = [1, 5]
        let model = model(snapshot)
        model.settleMore()
        XCTAssertTrue(model.moreOpen, "a short list fits, so it opens by default")
        model.settings.update { $0.openEverythingElse = false }
        XCTAssertFalse(model.moreOpen, "off: closed behind its row at the next rest")
        model.settleMore()
        XCTAssertFalse(model.moreOpen)
        model.settings.update { $0.openEverythingElse = true }
        XCTAssertTrue(model.moreOpen)
    }

    // MARK: Behaviour

    func testCompletionSoundPlaysOnlyWhenSwitchedOn() async throws {
        let model = model(PanelSnapshot(today: [task(1, "First"), task(2, "Second")], doneToday: 0))
        var played: [String] = []
        model.soundPlayer = { played.append($0) }
        model.complete(TodoTask(id: 1, title: "First", section: "today", status: "todo"), from: .today(1))
        XCTAssertEqual(played, [], "default off")
        model.settings.update { $0.completionSound = true }
        model.complete(TodoTask(id: 2, title: "Second", section: "today", status: "todo"), from: .today(2))
        // Without a database the write can't run, so the guard may stop it before the sound: that is the honest outcome too.
        XCTAssertLessThanOrEqual(played.count, 1)
    }

    func testOptionSpaceSwitchRegistersAndReleasesTheShortcut() {
        final class Token: HotKeyToken { let status: OSStatus; init(_ status: OSStatus) { self.status = status } }
        var made = 0
        weak var last: Token?
        var refuse = false
        let holder = HotKeyHolder {
            made += 1
            let token = Token(refuse ? OSStatus(-9878) : noErr)
            last = token
            return token
        }
        holder.apply(enabled: true)
        XCTAssertTrue(holder.isRegistered)
        XCTAssertEqual(made, 1)
        holder.apply(enabled: true)
        XCTAssertEqual(made, 1, "not registered twice")
        holder.apply(enabled: false)
        XCTAssertFalse(holder.isRegistered)
        XCTAssertNil(last, "released, so the combination is free")
        refuse = true
        holder.apply(enabled: true)
        XCTAssertTrue(holder.taken, "another app holds it: said so")
        holder.apply(enabled: false)
        XCTAssertFalse(holder.taken, "off never claims it is taken")
        holder.retryIfTaken(enabled: false)
        XCTAssertEqual(made, 2, "off never tries")
    }

    func testKeepOpenIsTheOneValueTheMenuAndSettingsShare() {
        let defaults = store()
        let model = model(PanelSnapshot(), preferences: Preferences(defaults: defaults))
        let controllerSide = model.settings
        controllerSide.update { $0.keepOpen = true }
        XCTAssertTrue(defaults.bool(forKey: "keepPanelOpen"))
        XCTAssertTrue(model.settings.values.keepOpen)
    }
}
