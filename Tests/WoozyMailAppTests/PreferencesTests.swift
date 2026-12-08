// Tests Settings' preference store (its defaults are what the app did before, what is kept and where, reset, the not-wired list) and the choices wired in phase A: where the app opens, the Dock badge, 24-hour time words, the account new mail starts from, replies written ahead, the updater's switch, and which page Settings opens on.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private func freshDefaults() -> (UserDefaults, String) {
    let name = "woozy-prefs-tests-\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, name)
}

@MainActor
private func makeModel(scenario: SampleMailService.Scenario = .standard, defaults: UserDefaults? = nil) async -> (AppModel, SampleMailService) {
    let sample = SampleMailService(scenario: scenario, now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let projects = ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow })
    let model = AppModel(service: sample, calendar: calendar, projects: projects, clock: { snapshotNow }, defaults: defaults)
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    await calendar.refresh()
    model.apply(sample.current)
    return (model, sample)
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite struct PreferenceStoreTests {
    @Test func everyDefaultIsWhatTheAppDidBefore() {
        let prefs = Preferences()
        #expect(prefs.opensOn == .home, "Home, which is Mail while Home is off")
        #expect(prefs.dockBadge == .needsYou)
        #expect(prefs.clock == .twelveHour)
        #expect(prefs.checksForUpdates)
        #expect(prefs.undoSendSeconds == 8, "the app's send hold")
        #expect(prefs.undoSeconds == Int(AppModel.undoGrace.components.seconds))
        #expect(prefs.afterArchive == .automatic)
        #expect(prefs.marksReadOnOpen)
        #expect(prefs.replyDefault == .replyAll)
        #expect(prefs.remoteImages == .load)
        #expect(!prefs.plainTextFirst)
        #expect(prefs.refreshSeconds == 30, "LiveMailService's poll")
        #expect(prefs.openingFilter == .lastUsed)
        #expect(prefs.receiptsStartOpen == .lastUsed)
        #expect(prefs.snoozeMorningHour == 8 && prefs.snoozeWeekendHour == 9 && prefs.snoozeLaterHours == 3)
        #expect(prefs.newMailFrom == .lastUsed)
        #expect(prefs.draftsAhead)
        #expect(prefs.draftWriter == .claudeWhenAvailable)
        #expect(prefs.weekStart == .monday && prefs.weekStart.firstWeekday == 2)
        #expect(prefs.calendarOpensOn == .lastUsed)
        #expect(prefs.eventLength == .lastUsed)
        #expect(prefs.newEventHour == 9 && prefs.dayStartsHour == 7)
        #expect(prefs.newEventCalendar == .lastUsed)
        #expect(prefs.tasksOpenOn == .tree)
        #expect(prefs.treeDirection == .lastUsed)
        #expect(prefs.tableSort == ProjectsModel.TableState().sort)
        #expect(prefs.look == .standard, "every theme as it is drawn")
        #expect(Preferences.Key.allCases.allSatisfy { !prefs.isChanged($0) })
    }

    @Test func theTableIsWholeAndEveryDefaultIsOneOfItsChoices() {
        let keys = Preferences.Key.allCases
        #expect(Set(keys.map(\.rawValue)).count == keys.count, "one key each")
        #expect(keys.allSatisfy { $0.rawValue.hasPrefix("prefs.") })
        for key in keys {
            if let numbers = key.numbers { #expect(numbers.contains(Int(key.fallback) ?? -1), "\(key.rawValue)") }
        }
        // Settings has no page of its own for nothing: every key is on a page with a tab.
        #expect(Set(keys.map(\.page)).isSubset(of: Set(SettingsPage.allCases)))
        #expect(!keys.contains { $0.page == .shortcuts })
        // Appearance holds only the Look: the theme, accent and Home's picture are kept elsewhere and never reset with it.
        #expect(keys.filter { $0.page == .appearance } == [.appearance, .font, .textSize, .corners, .increaseContrast])
    }

    @Test func aChoiceIsKeptAndReadBackByTheNextLaunch() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = Preferences(defaults: defaults)
        first.dockBadge = .allUnread
        first.clock = .twentyFourHour
        first.undoSendSeconds = 15
        first.draftsAhead = false
        first.newMailFrom = .picked("student@northfield.example")
        first.tableSort = .due
        #expect(defaults.string(forKey: "prefs.dockBadge") == "allUnread", "written at once")
        let second = Preferences(defaults: defaults)
        #expect(second.dockBadge == .allUnread && second.clock == .twentyFourHour && second.undoSendSeconds == 15)
        #expect(!second.draftsAhead && second.newMailFrom == .picked("student@northfield.example") && second.tableSort == .due)
        #expect(second.opensOn == .home, "what was never set is still the default")
    }

    @Test func withNoDefaultsNothingIsKept() {
        let first = Preferences(defaults: nil)
        first.dockBadge = .off
        #expect(first.dockBadge == .off, "it is worn while the app runs")
        #expect(Preferences(defaults: nil).dockBadge == .needsYou)
    }

    @Test func somethingKeptThatMakesNoSenseReadsAsTheDefault() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("sideways", forKey: "prefs.dockBadge")
        defaults.set("99", forKey: "prefs.undoSendSeconds")
        defaults.set("25", forKey: "prefs.newEventHour")
        defaults.set("", forKey: "prefs.newMailFrom")
        let prefs = Preferences(defaults: defaults)
        #expect(prefs.dockBadge == .needsYou && prefs.undoSendSeconds == 8 && prefs.newEventHour == 9 && prefs.newMailFrom == .lastUsed)
        #expect(!prefs.isChanged(.undoSendSeconds))
    }

    @Test func resetPutsOnePageBackAndResetAllEverything() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = Preferences(defaults: defaults)
        var told: [Preferences.Key] = []
        prefs.onChange { told.append($0) }
        prefs.clock = .twentyFourHour
        prefs.undoSeconds = 15
        prefs.weekStart = .sunday
        #expect(told == [.clock, .undoSeconds, .weekStart])
        prefs.reset(.mail)
        #expect(prefs.undoSeconds == 7 && defaults.string(forKey: "prefs.undoSeconds") == nil)
        #expect(prefs.clock == .twentyFourHour && prefs.weekStart == .sunday, "other pages are left")
        #expect(told.last == .undoSeconds)
        prefs.resetAll()
        #expect(prefs.clock == .twelveHour && prefs.weekStart == .monday)
        #expect(Preferences(defaults: defaults).clock == .twelveHour, "the reset is kept too")
        let count = told.count
        prefs.reset(.calendar)
        #expect(told.count == count, "resetting what is already the default tells nobody")
    }

    @Test func onlyTheLaterPhasesAreLeftUnwired() {
        let unwired = Preferences.notWiredYet
        for key in [Preferences.Key.opensOn, .dockBadge, .clock, .checksForUpdates, .newMailFrom, .draftsAhead] {
            #expect(!unwired.contains(key), "\(key.rawValue) is wired in phase A")
        }
        #expect(unwired.contains(.draftWriter))
        #expect(unwired.allSatisfy { [.mail, .calendar, .tasks, .writing].contains($0.page) })
        #expect(Preferences.Key.allCases.filter { $0.page == .calendar || $0.page == .tasks }.allSatisfy(unwired.contains))
    }
}

@MainActor
@Suite struct PhaseAWiringTests {
    @Test func theAppOpensWhereSettingsSays() async {
        #expect(AppModel.launchMode(arguments: ["WoozyMail"]) == .home)
        #expect(AppModel.launchMode(arguments: ["WoozyMail"], opensOn: .calendar) == .calendar)
        #expect(AppModel.launchMode(arguments: ["WoozyMail"], opensOn: .tasks) == .tasks)
        #expect(AppModel.launchMode(arguments: ["WoozyMail"], opensOn: .mail) == .mail)
        #expect(AppModel.launchMode(arguments: ["WoozyMail"], opensOn: .lastUsed, lastMode: .calendar) == .calendar)
        #expect(AppModel.launchMode(arguments: ["WoozyMail"], opensOn: .lastUsed) == .home, "nothing saved yet")
        #expect(AppModel.launchMode(arguments: ["WoozyMail", "--tasks"], opensOn: .mail) == .tasks, "a side asked for by name wins")

        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let (first, _) = await makeModel(defaults: defaults)
        first.show(.calendar)
        first.preferences.opensOn = .lastUsed
        let (second, _) = await makeModel(defaults: defaults)
        second.restoreState()
        second.startOnLaunch(arguments: ["WoozyMail"])
        #expect(second.mode == .calendar, "where he left off")

        let (third, _) = await makeModel()
        third.preferences.opensOn = .home
        third.setShowsHome(false)
        third.startOnLaunch(arguments: ["WoozyMail"])
        #expect(third.mode == .mail, "Home while Home is off is Mail")
    }

    @Test func tasksFromSettingsWithNoProjectsOpensMail() {
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
        #expect(!model.projects.isOn)
        model.preferences.opensOn = .tasks
        model.startOnLaunch(arguments: ["WoozyMail"])
        #expect(model.mode == .mail)
    }

    @Test func theDockBadgeCountsWhatSettingsSays() async throws {
        let (model, sample) = await makeModel()
        // An email just for reading left unread, so the two counts differ.
        var snapshot = sample.current
        let reading = try #require(snapshot.rows.firstIndex { groupRows([$0]).fyi.count == 1 })
        snapshot.rows[reading].thread.isUnread = true
        model.apply(snapshot)
        let rows = snapshot.rows
        let needing = groupRows(rows).need.filter(\.thread.isUnread).count
        let unread = rows.filter(\.thread.isUnread).count
        #expect(needing > 0 && unread > needing, "the sample tells the two apart")
        #expect(Badge.label(for: rows) == "\(needing)", "the default is as before")
        #expect(Badge.label(for: rows, mode: .needsYou) == "\(needing)")
        #expect(Badge.label(for: rows, mode: .allUnread) == "\(unread)")
        #expect(Badge.label(for: rows, mode: .off) == nil)
        #expect(model.dockBadgeLabel == "\(needing)")
        model.preferences.dockBadge = .allUnread
        #expect(model.dockBadgeLabel == "\(unread)")
        model.preferences.dockBadge = .off
        #expect(model.dockBadgeLabel == nil)
    }

    @Test func timeWordsOnATwentyFourHourClock() throws {
        let morning = try #require(Sydney.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 5)))
        let later = try #require(Sydney.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 16, minute: 30)))
        // The default is byte for byte what it was.
        #expect(clockTime(snapshotNow) == "2:10 pm" && clockTime(hour: 0, minute: 0) == "12:00 am")
        #expect(readableTime("17:00") == "5 pm" && readableTime("09:30") == "9:30 am")
        #expect(Words.clock(snapshotNow) == "2:10 pm" && Words.clock(later) == "4:30 pm")
        #expect(Words.span(morning, later) == "9:05 am to 4:30 pm")
        #expect(Words.span(snapshotNow, later) == "2:10 to 4:30 pm")
        // 24-hour.
        let day = ClockStyle.twentyFourHour
        #expect(clockTime(snapshotNow, style: day) == "14:10" && clockTime(morning, style: day) == "09:05")
        #expect(clockTime(hour: 0, minute: 0, style: day) == "00:00")
        #expect(readableTime("17:00", style: day) == "17:00" && readableTime("9:30", style: day) == "09:30")
        #expect(readableTime("25:00", style: day) == nil)
        #expect(Words.clock(later, style: day) == "16:30")
        #expect(Words.span(morning, later, style: day) == "09:05 to 16:30")
        #expect(Words.span(morning, later, minutes: true, style: day) == "09:05 to 16:30")
    }

    @Test func aModelInTestsNeverChangesTheAppWideClock() async {
        let (model, _) = await makeModel()
        model.preferences.clock = .twentyFourHour
        #expect(ClockWords.style == .twelveHour, "only the app wears the choice everywhere")
        #expect(clockTime(hour: 14, minute: 0) == "2:00 pm")
    }

    @Test func aNewEmailStartsFromTheAccountSettingsNames() async {
        let accounts = [SampleMailService.freelance, SampleMailService.personal, SampleMailService.northfield]
        #expect(ComposeModel.startingAccount(accounts, picked: nil, last: nil) == SampleMailService.freelance.id, "the first Gmail")
        #expect(ComposeModel.startingAccount(accounts, picked: nil, last: SampleMailService.personal.id) == SampleMailService.personal.id)
        #expect(ComposeModel.startingAccount(accounts, picked: SampleMailService.northfield.id, last: SampleMailService.personal.id)
                == SampleMailService.northfield.id, "the one picked wins over the last")
        #expect(ComposeModel.startingAccount(accounts, picked: "gone@example.com", last: SampleMailService.personal.id)
                == SampleMailService.personal.id, "a picked account no longer connected falls back")

        let (model, _) = await makeModel(scenario: .threeAccounts)
        model.preferences.newMailFrom = .picked(SampleMailService.northfield.id)
        model.startCompose()
        #expect(await waitFor { model.compose.accountID == SampleMailService.northfield.id })
        // Changing it while nothing is typed moves the new email to that account.
        model.preferences.newMailFrom = .picked(SampleMailService.personal.id)
        #expect(model.compose.accountID == SampleMailService.personal.id)
        model.compose.body = "Typed already"
        model.preferences.newMailFrom = .picked(SampleMailService.freelance.id)
        #expect(model.compose.accountID == SampleMailService.personal.id, "an email under way keeps its account")
        // Its account goes while it is being written: it is left with none, not moved to the account Settings names.
        model.compose.accountsChanged([SampleMailService.freelance, SampleMailService.northfield])
        #expect(model.compose.accountID.isEmpty)
        // An empty pane whose account goes takes the one Settings names.
        model.compose.body = ""
        model.compose.accountID = SampleMailService.personal.id
        model.compose.accountsChanged([SampleMailService.freelance, SampleMailService.northfield])
        #expect(model.compose.accountID == SampleMailService.freelance.id)
    }

    @Test func writingAheadOffWritesNoReplies() async {
        let (model, _) = await makeModel()
        model.preferences.draftsAhead = false
        model.predrafting = true
        model.apply(model.snapshot)
        #expect(model.nextToPredraft() == nil)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.predrafts.isEmpty)
        // Switched back on, the writing starts at once.
        model.preferences.draftsAhead = true
        #expect(model.nextToPredraft() != nil)
        #expect(await waitFor { !model.predrafts.isEmpty })
    }

    @Test func theUpdatesSwitchReachesTheUpdater() async {
        let (model, _) = await makeModel()
        var told: [Bool] = []
        model.setsUpdateChecks = { told.append($0) }
        model.preferences.checksForUpdates = false
        model.preferences.checksForUpdates = true
        #expect(told == [false, true])

        let fake = FakeUpdater()
        Updates.startChecking(fake, checks: false)
        #expect(!fake.automaticallyChecksForUpdates && fake.looks == 0, "off: no look at launch")
        Updates.startChecking(fake, checks: true)
        #expect(fake.automaticallyChecksForUpdates && fake.looks == 1, "on: the daily check, and one look as the app opens")
    }
}

@MainActor
private final class FakeUpdater: UpdateChecking {
    var automaticallyChecksForUpdates = true
    var looks = 0
    func checkForUpdatesInBackground() { looks += 1 }
}

@MainActor
@Suite struct SettingsPageTests {
    @Test func settingsOpensOnTheRightPageFromEachWayIn() async {
        let (model, _) = await makeModel()
        model.openSetup()
        #expect(model.setup?.showsThemes == true && model.settingsPage == .general, "⌘, and the gear: General the first time")
        model.settingsPage = .calendar
        model.cancelSetup()
        model.openSetup()
        #expect(model.settingsPage == .calendar, "then the page last on show, for the session")
        model.cancelSetup()
        model.openSetup(atAccent: true)
        #expect(model.settingsPage == .appearance && model.setup?.atAccent == true, "Accent colour… lands on Appearance")
        model.openSetup(page: .accounts)
        #expect(model.settingsPage == .accounts && model.setup?.atAccent == false, "already open, it turns the page")
        model.cancelSetup()
        #expect(model.setup == nil)
    }

    @Test func theCommandBarsAccentColourOpensAppearance() async {
        let (model, _) = await makeModel()
        model.openCommandBar()
        model.commandQuery = "accent"
        let item = try? #require(model.commandItems.first { $0.id == "accent-colour" })
        if let item { await model.run(item) }
        #expect(model.setup?.showsThemes == true && model.settingsPage == .appearance && model.setup?.atAccent == true)
    }

    @Test func theNoAccountCardsButtonOpensAccounts() async {
        let (model, _) = await makeModel()
        model.openSetup(page: .accounts)
        #expect(model.setup?.showsThemes == true && model.settingsPage == .accounts)
    }

    @Test func theFirstLaunchQuestionIsNeverTurnedIntoSettings() {
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
        model.setup = SetupState(.sample, canCancel: false)
        model.openSetup(page: .accounts)
        #expect(model.setup?.showsThemes == false && model.settingsPage == .general)
    }

    @Test func writingSavesWithoutClosingSettingsAndCancelPutsItBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-prefs-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
        model.profileURL = folder.appendingPathComponent("profile.json")
        final class Box { var used: VoiceProfile? }
        let box = Box()
        model.useProfile = { box.used = $0 }
        model.currentProfile = { box.used ?? .sample }
        model.openSetup(page: .writing)
        #expect(model.setup?.isChanged == false)
        model.setup?.fullName = "Sam Lee"
        model.setup?.nameChanged()
        #expect(model.setup?.isChanged == true)
        model.revertSetup()
        #expect(model.setup?.fullName == VoiceProfile.sample.fullName && model.setup?.isChanged == false)
        model.setup?.fullName = "Sam Lee"
        model.setup?.nameChanged()
        model.saveSetup()
        #expect(model.setup != nil && model.setup?.isChanged == false, "Settings stays open, with nothing left to save")
        let saved = try #require(model.profileURL)
        #expect(box.used?.fullName == "Sam Lee" && VoiceProfile.load(from: saved)?.fullName == "Sam Lee")
    }
}

@MainActor
@Suite struct ShortcutsPageTests {
    @Test func everyKeyTheSheetListsIsOnTheShortcutsPage() {
        let groups = SettingsShortcuts.groups
        let shown = groups.flatMap(\.rows)
        let covered = Set(SettingsShortcuts.everywhere.map { $0.caps.joined() })
        for context in KeyContext.allCases {
            for section in KeyHelp.sections(for: context) {
                for row in section.rows {
                    #expect(covered.contains(row.caps.joined()) || shown.contains(row), "\(row.caps.joined()) \(row.words)")
                }
            }
        }
        #expect(groups.first?.title == "Everywhere")
        #expect(Set(groups.map(\.title)).count == groups.count, "each group once")
        for menuKey in ["⌘,", "⌘N", "⇧⌘N", "⌘K", "⌘F", "⌘R", "⌘0", "⌘1", "⌘2", "⌘3", "⌘[", "⌘]", "⌥Space"] {
            #expect(covered.contains(menuKey), "\(menuKey)")
        }
    }
}
