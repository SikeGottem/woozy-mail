// Tests Home: what it shows (sentence clauses, the next figure, card order, caps and pills, empty states), where the app opens and how Home's keys and clicks land, the contrast of every word on its veil in every theme, and the Home picture store.
import AppKit
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
private func makeModel(defaults: UserDefaults? = nil) async -> AppModel {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let projects = ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow })
    let tasks = TasksModel(source: SampleTaskList(now: snapshotNow), clock: { snapshotNow })
    let model = AppModel(service: sample, calendar: calendar, tasks: tasks, projects: projects, clock: { snapshotNow }, defaults: defaults)
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    await calendar.refresh()
    await tasks.refresh()
    await projects.refresh()
    model.apply(sample.current)
    return model
}

private func at(_ hour: Int, _ minute: Int = 0) -> Date {
    LocalTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: snapshotNow)!
}

private func event(_ title: String, _ start: Date, _ end: Date) -> CalendarEvent {
    CalendarEvent(id: "c/\(title)", eventID: title, calendarID: "c", accountEmail: "a@example.com", title: title, start: start, end: end, isAllDay: false)
}

private func tempFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("woozy-home-tests-\(UUID().uuidString)")
}

/// A flat image of one colour, written as PNG.
private func flatImage(_ white: CGFloat, in folder: URL, name: String) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: white, green: white, blue: white, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    let url = folder.appendingPathComponent(name)
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
    return url
}

// MARK: - What Home shows

@Suite struct HomeWords {
    @Test func theSentenceSaysOnlyWhatIsTrue() {
        #expect(HomeContent.sentence(people: 3, eventsLeft: 2, canStart: 5) == "3 people need you. 2 events left today. 5 steps can start.")
        #expect(HomeContent.sentence(people: 1, eventsLeft: 1, canStart: 1) == "1 person needs you. 1 event left today. 1 step can start.")
        #expect(HomeContent.sentence(people: 0, eventsLeft: 2, canStart: 0) == "2 events left today.")
        #expect(HomeContent.sentence(people: 2, eventsLeft: 0, canStart: 0) == "2 people need you.")
        #expect(HomeContent.sentence(people: 0, eventsLeft: 0, canStart: 0) == "Nothing needs you.")
    }

    @Test func theFigureIsNowNextOrClear() {
        let now = at(14, 10)
        let running = HomeContent.next(now: now, coming: [event("Shoot", at(13), at(15)), event("Call", at(16))])
        #expect(running == .init(label: "On now, ends", figure: "3 pm", title: "Shoot"))
        let next = HomeContent.next(now: now, coming: [event("Call", at(16, 30), at(17))])
        #expect(next == .init(label: "Next", figure: "4:30 pm", title: "Call"))
        #expect(HomeContent.next(now: now, coming: [event("Call", at(16), at(17))]).figure == "4 pm")
        #expect(HomeContent.next(now: now, coming: []) == .init(label: "Today", figure: "Clear", title: "Nothing more on."))
        // Each state says each word once.
        for state in [running, next, HomeContent.next(now: now, coming: [])] {
            let words = "\(state.label) \(state.figure) \(state.title)".lowercased().split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
            #expect(!words.contains("now") || words.filter { $0 == "now" }.count == 1, "\(state)")
            #expect(words.filter { $0 == state.figure.lowercased() }.count <= 1, "\(state)")
        }
    }

    @Test func shortClockLeavesOutZeroMinutes() {
        #expect(shortClock(at(9)) == "9 am")
        #expect(shortClock(at(12)) == "12 pm")
        #expect(shortClock(at(0, 5)) == "12:05 am")
        #expect(shortClock(at(17, 45)) == "5:45 pm")
    }
}

private func event(_ title: String, _ start: Date) -> CalendarEvent { event(title, start, start.addingTimeInterval(3600)) }

@MainActor
@Suite struct HomeShows {
    @Test func theDemoDayInOneLook() async {
        let model = await makeModel()
        let home = model.homeContent
        #expect(home.month == "November" && home.day == "26" && home.dateLine == "Thursday, 2026")
        #expect(home.needCount == 3)
        #expect(home.cards.map(\.id) == model.homeNeed.map(\.id), "the cards are the Needs you rows, in the list's order")
        #expect(home.cards.first?.title == "Draft the 4 December posts")
        #expect(home.cards.first?.meta == "Nadia · Freelance · 2:02 pm")
        #expect(home.cards.first?.pill == .init(words: "Due Fri", filled: false))
        #expect(home.sentence.hasPrefix("3 people need you. 2 events left today."), "one count drives the pill, the cards and the sentence")
        #expect(home.reading.isEmpty, "reading rows only when nothing needs him")
        #expect(home.next == .init(label: "On now, ends", figure: "3 pm", title: "Draft Juniper posts"))
        #expect(home.events.first?.now == true && home.events.first?.mark == .time("now"))
        #expect(home.events.dropFirst().first?.mark == .time("4 pm"), "the calendar list reads as a schedule")
        #expect(!home.projects.isEmpty && home.projects.count <= HomeContent.projectCap)
        #expect(home.todos.allSatisfy { $0.mark == .todo && $0.opens == .tasks }, "a to-do opens Tasks; it is never ticked from Home")
        #expect(home.projects.allSatisfy { ($0.meta ?? "").contains("Doing now") || ($0.meta ?? "").contains("can start") || ($0.meta ?? "").contains("Can start") })
    }

    @Test func cardsStopAtSixAndSayHowManyMore() async {
        let model = await makeModel()
        let base = model.homeNeed[0]
        let rows = (0 ..< 8).map { index -> InboxRow in
            var row = base
            row.thread.id = "copy-\(index)"
            return row
        }
        let home = HomeContent.make(now: snapshotNow, need: rows, reading: [], drafted: { _ in false }, allDay: [], coming: [], projects: [], todos: [])
        #expect(home.cards.count == 6)
        #expect(home.more == 2)
        #expect(home.needCount == 8 && home.sentence == "8 people need you.", "the count is said once, in the sentence")
        #expect(home.cards.map(\.id) == Array(rows.prefix(6)).map(\.id))
    }

    @Test func pillsSayWhatIsPressing() async {
        let model = await makeModel()
        var row = model.homeNeed[0]
        row.brief?.deadline = BriefDeadline(date: LocalTime.dayString(snapshotNow), quote: "today")
        #expect(HomeContent.pill(row, now: snapshotNow, drafted: false) == .init(words: "Due today", filled: true))
        row.brief?.deadline = BriefDeadline(date: "2026-11-20", quote: "last week")
        #expect(HomeContent.pill(row, now: snapshotNow, drafted: false) == .init(words: "Late", filled: true))
        row.brief?.deadline = nil
        #expect(HomeContent.pill(row, now: snapshotNow, drafted: true) == .init(words: "Reply drafted", filled: false))
        #expect(HomeContent.pill(row, now: snapshotNow, drafted: false) == nil)
    }

    @Test func allClearShowsReadingAndNoCards() async {
        let model = await makeModel()
        for row in model.homeNeed { model.markHandled(row.id) }
        let home = model.homeContent
        #expect(home.cards.isEmpty && home.needCount == 0)
        #expect(!home.reading.isEmpty && home.reading.count <= HomeContent.readingCap)
        // Handled and just-for-reading mail is named by who wrote and what about, never by an ask.
        let asks = Set(model.allGroups.main.compactMap { $0.brief?.ask } + model.allGroups.fyi.compactMap { $0.brief?.ask })
        for row in home.reading {
            #expect(!asks.contains(row.title) && !(row.meta.map { asks.contains(where: $0.contains) } ?? false), "\(row.title) reads as an ask")
            guard case .account = row.mark else { Issue.record("reading rows lead with the account's square"); continue }
        }
        #expect(home.reading.first?.title == "Nadia")
        #expect(home.reading.first?.meta?.hasSuffix("· 2:02 pm") == true)
        #expect(!home.sentence.contains("need you"))
    }

    @Test func listsAreCappedAndEmptyWhenNothingIsOn() {
        let coming = (0 ..< 8).map { event("E\($0)", at(15 + $0 / 3, ($0 % 3) * 15)) }
        let home = HomeContent.make(now: at(14), need: [], reading: [], drafted: { _ in false }, allDay: [], coming: coming, projects: [], todos: [])
        #expect(home.events.count == HomeContent.eventCap)
        let empty = HomeContent.make(now: at(14), need: [], reading: [], drafted: { _ in false }, allDay: [], coming: [], projects: [], todos: [])
        #expect(empty.noEvents && empty.sentence == "Nothing needs you." && empty.next.figure == "Clear")
    }

    @Test func projectsShowTheStepDoingNowElseTheFirstThatCanStart() {
        let one = ProjectSummary(id: 1, name: "Robot arm")
        let two = ProjectSummary(id: 2, name: "Garden")
        let three = ProjectSummary(id: 3, name: "Stuck")
        let home = HomeContent.make(now: snapshotNow, need: [], reading: [], drafted: { _ in false }, allDay: [], coming: [],
                                    projects: [.init(project: one, doing: "Wire the servo", canStart: ["A"]),
                                               .init(project: two, doing: nil, canStart: ["Dig", "Plant"]),
                                               .init(project: three, doing: nil, canStart: [])], todos: [])
        #expect(home.projects.map(\.title) == ["Wire the servo", "Dig"])
        #expect(home.projects.map(\.meta) == ["Robot arm · Doing now", "Garden · 2 can start"])
        #expect(home.projects.first?.opens == .project(1))
        #expect(home.sentence == "3 steps can start.")
    }
}

// MARK: - Where the app opens, keys and clicks

@MainActor
@Suite struct HomeWiring {
    @Test func aLaunchOpensOnHomeUnlessAskedForASide() {
        #expect(AppModel.launchMode(arguments: ["WoozyMail", "--demo"]) == .home)
        #expect(AppModel.launchMode(arguments: ["WoozyMail", "--calendar"]) == .calendar)
        #expect(AppModel.launchMode(arguments: ["WoozyMail", "--tasks"]) == .tasks)
        #expect(AppModel.launchMode(arguments: ["WoozyMail", "--demo", "--open-first"]) == .mail)
    }

    @Test func rememberedStateNeverOverridesHome() async {
        let name = "woozy-home-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let first = await makeModel(defaults: defaults)
        first.show(.calendar)
        #expect(AppState.load(from: defaults)?.mode == "calendar")
        let second = await makeModel(defaults: defaults)
        second.restoreState()
        second.startOnLaunch(arguments: ["WoozyMail"])
        #expect(second.mode == .home)
    }

    @Test func homeIsFirstInTheSwitchAndHasItsOwnKeys() async {
        let model = await makeModel()
        model.show(.home)
        #expect(model.keyContext == .home)
        #expect(model.commandItems.contains { $0.action == .showMail })
        model.show(.mail)
        #expect(model.commandItems.contains { $0.action == .showHome }, "every other side offers the way back")
    }

    @Test func jKAndReturnOpenTheRightEmail() async {
        let model = await makeModel()
        model.show(.home)
        let keys = model.homeContent.cards.map(\.id)
        #expect(model.handle(.j, typing: false))
        #expect(model.homeCursor == keys[0])
        #expect(model.handle(.j, typing: false))
        #expect(model.handle(.k, typing: false) && model.homeCursor == keys[0])
        #expect(model.handle(.down, typing: false) && model.homeCursor == keys[1])
        #expect(model.handle(.returnKey, typing: false))
        #expect(model.mode == .mail)
        #expect(model.openKey == keys[1])
    }

    @Test func mailLettersDoNothingOnHome() async {
        let model = await makeModel()
        model.show(.home)
        _ = model.handle(.j, typing: false)
        for key in [AppModel.Key.e, .s, .u, .h, .f, .b, .r, .t] {
            #expect(!model.handle(key, typing: false), "\(key) would act on an email out of sight")
        }
        #expect(model.mode == .home)
    }

    @Test func escLetsGoThenLeaves() async {
        let model = await makeModel()
        model.show(.home)
        _ = model.handle(.j, typing: false)
        #expect(model.handle(.escape, typing: false) && model.homeCursor == nil && model.mode == .home)
        #expect(model.handle(.escape, typing: false) && model.mode == .mail)
    }

    @Test func homeMovesOnAsTheMinutesPass() async {
        final class Clock: @unchecked Sendable { var now = snapshotNow }
        let clock = Clock()
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { clock.now })
        let model = AppModel(service: sample, calendar: calendar, clock: { clock.now })
        await calendar.refresh()
        model.apply(sample.current)
        #expect(model.homeContent.next.label == "On now, ends")
        clock.now = at(15, 1)
        calendar.tick()
        #expect(model.homeContent.next == .init(label: "Next", figure: "4 pm", title: "Tidepool playtest with Kofi and Marek"))
        #expect(model.homeContent.sentence.contains("1 event left today."))
    }

    @Test func aClickLandsOnTheRightPlace() async {
        let model = await makeModel()
        model.show(.home)
        let card = model.homeContent.cards[2]
        model.openHomeEmail(card.id)
        #expect(model.mode == .mail && model.openKey == card.id)
        model.show(.home)
        guard case .project(let id) = model.homeContent.projects.first?.opens else { Issue.record("no project row"); return }
        model.openHome(.project(id))
        #expect(model.mode == .tasks && model.projects.selectedProjectID == id)
        model.show(.home)
        let first = model.homeContent.events[0]
        model.openHome(first.opens)
        #expect(model.mode == .calendar && model.calendar.showsToday)
        #expect(model.calendar.selected?.id == first.id || model.calendar.editingID == first.id, "the event is open")
    }
}

// MARK: - Contrast

@MainActor
@Suite struct HomeContrast {
    static let accents: [String?] = [nil, "#C2410C", "#FFFF00", "#F5F5F5", "#101010", "#FF2D95", "#7CFC00"]

    @Test func everyWordOnHomeClearsFourAndAHalfInEveryTheme() {
        var failures: [String] = []
        for theme in Theme.all {
            for dark in [false, true] {
                for ic in [false, true] {
                    for accent in Self.accents {
                        let ink = theme.ink(dark: dark, increaseContrast: ic, accent: AccentColour.parse(accent), installed: { _ in false })
                        let look = HomeLook.make(ink: ink, picked: AccentColour.parse(accent))
                        for pair in HomeLook.pairs(ink: ink, look: look) where pair.ratio < 4.5 {
                            failures.append("\(theme.id) \(dark ? "dark" : "light")\(ic ? " IC" : "") \(accent ?? "own"): \(pair.name) \(String(format: "%.2f", pair.ratio))")
                        }
                    }
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(20).joined(separator: "\n"))")
    }

    /// One flat colour from the theme: Classic's navy keeps its accent's hue; a picked accent keeps its hue and only goes deep.
    @Test func thePanelIsOneDeepColourFromTheThemeOrThePick() {
        let classic = Theme.classic.ink(dark: false, increaseContrast: false)
        let navy = HomeLook.make(ink: classic).ground
        #expect(abs(HomeLook.hsl(navy).0 - HomeLook.hsl(Contrast.RGBA(classic.accent)).0) < 0.02)
        #expect(navy.luminance < 0.06, "deep, not a mid tone")
        for hex in ["#C2410C", "#FFFF00", "#7CFC00", "#FF2D95"] {
            let pick = AccentColour.parse(hex)!
            let ground = HomeLook.make(ink: classic, picked: pick).ground
            #expect(abs(HomeLook.hsl(ground).0 - HomeLook.hsl(pick).0) < 0.02, "\(hex) keeps its hue")
            #expect(Contrast.ratio(Contrast.RGBA(1, 1, 1, HomeLook.quiet), on: ground) >= 4.5)
        }
        // A style theme whose Home lies on its own ground (Noir) has no deep panel: StyleThemeTests holds it.
        for theme in Theme.all where theme.ink(dark: true, increaseContrast: false).style.homePanel == .deepColour {
            let look = HomeLook.make(ink: theme.ink(dark: true, increaseContrast: false))
            // The panel fades from its colour to a deeper shade of the same hue: one colour, never a second one.
            #expect(look.brightest == look.ground && look.darkest == look.deep && look.veilOpacity == 0, "\(theme.id): no veil without a picture")
            // A spot panel (`homeSpot`) is flat: its far end is its colour.
            let flat = theme.ink(dark: true, increaseContrast: false).style.homeSpot
            #expect(flat ? look.deep == look.ground : look.deep.luminance < look.ground.luminance, "\(theme.id): the far end is deeper")
            let (h0, s0, _) = HomeLook.hsl(look.ground), (h1, _, _) = HomeLook.hsl(look.deep)
            #expect(s0 < 0.05 || abs(h0 - h1) < 0.02, "\(theme.id): the same hue at both ends")
            #expect(Contrast.ratio(Contrast.RGBA(1, 1, 1, HomeLook.quiet), on: look.deep) >= 4.5)
        }
    }

    @Test func theVeilThickensOverABrightPicture() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let ink = Theme.classic.ink(dark: false, increaseContrast: false)
        for (white, name) in [(CGFloat(1), "white.png"), (0, "black.png"), (0.6, "grey.png")] {
            let picture = try #require(HomePicture(url: try flatImage(white, in: folder, name: name)))
            let look = HomeLook.make(ink: ink, picture: (picture.bright, picture.dark))
            for pair in HomeLook.pairs(ink: ink, look: look) {
                #expect(pair.ratio >= 4.5, "\(name): \(pair.name) \(pair.ratio)")
            }
        }
        let white = try #require(HomePicture(url: try flatImage(1, in: folder, name: "white2.png")))
        let black = try #require(HomePicture(url: try flatImage(0, in: folder, name: "black2.png")))
        #expect(white.bright.luminance > 0.95 && black.bright.luminance < 0.01)
        #expect(HomeLook.make(ink: ink, picture: (white.bright, white.dark)).veilOpacity > HomeLook.make(ink: ink, picture: (black.bright, black.dark)).veilOpacity)
    }
}

// MARK: - The picture store

@MainActor
@Suite struct HomePictureStoreTests {
    @Test func aPictureIsCopiedInAndRemoved() throws {
        let folder = tempFolder(), source = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: source) }
        let original = try flatImage(0.5, in: source, name: "mine.png")
        let store = HomePictureStore(folder: folder)
        #expect(store.current == nil)
        let kept = try store.set(from: original)
        #expect(kept.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(store.current?.lastPathComponent == "home-picture.png")
        let second = try flatImage(0.2, in: source, name: "other.PNG")
        try store.set(from: second)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }
        #expect(files == ["home-picture.png"], "one picture is kept at a time")
        try store.remove()
        #expect(store.current == nil)
        #expect(FileManager.default.fileExists(atPath: original.path), "his own file is never touched")
    }

    @Test func aFileThatIsNotAPictureIsRefusedAndTheOldOneStays() async throws {
        let folder = tempFolder(), source = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: source) }
        let store = HomePictureStore(folder: folder)
        try store.set(from: try flatImage(0.5, in: source, name: "mine.png"))
        let text = source.appendingPathComponent("notes.png")
        try Data("not a picture".utf8).write(to: text)
        #expect(throws: HomePictureStore.Failure.notAnImage) { try store.set(from: text) }
        #expect(store.current != nil)

        let model = await makeModel()
        model.homePictures = store
        model.loadHomePicture()
        #expect(model.homePicture != nil)
        #expect(!model.setHomePicture(from: text))
        #expect(model.homePicture != nil, "a bad file leaves the picture as it was")
        model.removeHomePicture()
        #expect(model.homePicture == nil && store.current == nil)
    }
}

@MainActor
@Suite struct HomeSwitchedOffTests {
    @Test func offMeansNothingLandsOnHome() async {
        let model = await makeModel()
        model.show(.home)
        #expect(model.mode == .home)
        model.setShowsHome(false)
        #expect(model.mode == .mail, "switched off while on show, the app goes to Mail")
        model.show(.home)
        #expect(model.mode == .mail)
        model.startOnLaunch(arguments: ["WoozyMail"])
        #expect(model.mode == .mail, "a launch lands on Mail")
        model.show(.calendar)
        #expect(!model.commandItems.contains { $0.action == .showHome })
        model.setShowsHome(true)
        model.show(.home)
        #expect(model.mode == .home)
    }

    @Test func theChoiceIsKept() async {
        let name = "home-shown-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = await makeModel(defaults: defaults)
        model.setShowsHome(false)
        #expect(defaults.object(forKey: "home.shown") as? Bool == false)
    }
}
