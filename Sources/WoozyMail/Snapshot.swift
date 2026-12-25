// The --snapshot <directory> mode: drives AppModel against SampleMailService into each key screen and renders it to PNG at 2x with ImageRenderer, then exits. For review; it can't prove interaction.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailIMAP
import WoozyMailTodo

/// Thursday 26 November 2026, 2:10 pm in Sydney: the prototype's day, so every render is the same.
let snapshotNow: Date = LocalTime.calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 14, minute: 10))!

/// One staged screen: how to set the sample inbox up, and how to drive the model into the state to picture.
struct StageCase {
    var name: String
    var dark = false
    var contrast = false
    /// The theme to wear, by id. Nil: `WOOZY_MAIL_THEME` if set (to picture every screen in one theme), else Classic.
    var theme: String?
    /// A picked accent colour ("#RRGGBB"). Nil: `WOOZY_MAIL_ACCENT` if set, else the theme's own.
    var accent: String?
    var height: CGFloat?
    var width: CGFloat = 1180
    var scenario: SampleMailService.Scenario = .standard
    var errors: [String: String] = [:]
    /// Live captures only: a shorter window, so the list overflows and rows sit under the floating header.
    var liveOnly = false
    /// Keeps the snapshot the drive left, instead of laying the sample inbox over it again (the state before the first fetch).
    var keepsSnapshot = false
    /// The Tasks screen's source when it isn't the made-up projects: the shared task database, new in a fresh temporary folder.
    var projects: (@MainActor () async -> ProjectsModel)?
    /// Today's list also holds three tasks from earlier days, for the catch-up pictures.
    var earlierTasks = false
    /// Puts the sample pile under the Today list.
    var piledTasks = false
    /// Live captures only: panes already dragged to these widths, with their handle hints drawn so the places can be checked.
    var paneWidths: [PaneBoundary: CGFloat] = [:]
    var drive: @MainActor (AppModel, SampleMailService) async -> Void = { _, _ in }
}


/// A new email from the Outlook account, with the From menu showing it: the first line of the pane when there is more than one
/// account.
@MainActor
func stageComposeFrom(_ model: AppModel) async {
    await model.loadAccounts()
    model.startCompose()
    try? await Task.sleep(for: .milliseconds(120))
    model.compose.accountID = SampleMailService.northfield.id
    model.compose.to = "tutor@northfield.example, "
    model.compose.subject = "Week 6 tutorial"
    model.compose.body = "Hi Sam,\n\nI'll be ten minutes late to Thursday's tutorial.\n\nKind Regards,\nAlex"
}

/// The sample newsletter with a picture from the web, opened with Settings' pictures from the web off, once its page is ready.
@MainActor
func stagePicturesOff(_ model: AppModel, _ service: SampleMailService) async {
    let key = "\(SampleMailService.freelance.id)/bulk-1"
    service.setBodyHTML(SampleMailService.sampleNewsletterWithPicture, threadKey: key, messageID: "bulk-1-1")
    model.preferences.remoteImages = .block
    model.open(key)
    for _ in 0..<200 where !model.picturesOff("bulk-1-1", in: key) { try? await Task.sleep(for: .milliseconds(10)) }
}

/// `WOOZY_MAIL_SNAPSHOT_ONLY`: one name, or several split by commas, each may end in * to match a prefix ("bento-*").
func stageCaseMatches(_ name: String, _ only: String?) -> Bool {
    guard let only else { return true }
    return only.split(separator: ",").contains { pattern in
        pattern.hasSuffix("*") ? name.hasPrefix(pattern.dropLast()) : name == pattern
    }
}

/// The theme a case wears: its own, else `WOOZY_MAIL_THEME`, else Classic. Nothing is kept: pictures have no defaults.
@MainActor
func stageTheme(_ test: StageCase) -> String {
    test.theme ?? ProcessInfo.processInfo.environment["WOOZY_MAIL_THEME"] ?? Theme.classic.id
}

/// Settings, a still for each page; and a few key screens again in each theme that isn't Classic, named
/// after it ("bento-inbox-light").
@MainActor
func themedCases(_ cases: [StageCase]) -> [StageCase] {
    let picked = ["inbox-light", "inbox-dark", "email-brief", "email-brief-dark", "reply-waiting", "reply-waiting-dark", "compose",
                  "calendar-week", "calendar-week-dark", "calendar-event", "calendar-month", "calendar-day", "tasks-tree", "tasks-tree-dark", "tasks-tree-arm-doing", "tasks-tree-arm-doing-dark", "tasks-tree-stage", "tasks-tree-vertical",
                  "tasks-table", "tasks-board", "tasks-board-light", "command-bar", "key-help-mail", "toast-stack", "setup-first-launch", "inbox-light-contrast"]
    // Settings, one still per page, drawn whole; General again in dark.
    var themed = SettingsPage.allCases.map { page in
        StageCase(name: "settings-\(page.rawValue)", height: settingsStillHeight(page)) { model, _ in await stageSettings(model, page) }
    }
    var dark = themed[0]
    dark.dark = true
    dark.name = "settings-general-dark"
    themed.append(dark)
    // The new choices switched off, each on its own page.
    themed.append(StageCase(name: "settings-general-places-off", height: settingsStillHeight(.general)) { model, _ in
        model.preferences.showsCalendar = false
        model.preferences.showsTasks = false
        await stageSettings(model, .general)
    })
    themed.append(StageCase(name: "settings-mail-list-off", height: settingsStillHeight(.mail)) { model, _ in
        model.preferences.secondLine = false
        model.preferences.todayBesideMail = false
        await stageSettings(model, .mail)
    })
    themed.append(StageCase(name: "settings-calendar-no-weekends", height: settingsStillHeight(.calendar)) { model, _ in
        model.preferences.showsWeekends = false
        await stageSettings(model, .calendar)
    })
    // Appearance wearing Look choices: larger serif words, then square corners in dark with more contrast.
    themed.append(StageCase(name: "settings-appearance-serif-larger", height: settingsStillHeight(.appearance) + 80) { model, _ in
        model.preferences.font = .serif
        model.preferences.textSize = .larger
        await stageSettings(model, .appearance)
    })
    themed.append(StageCase(name: "settings-appearance-square-dark", height: settingsStillHeight(.appearance)) { model, _ in
        model.preferences.corners = .square
        model.preferences.appearance = .dark
        model.preferences.increaseContrast = true
        await stageSettings(model, .appearance)
    })
    // Live only: Settings in a short window, where the page must scroll inside the card.
    themed.append(StageCase(name: "settings-short", height: 600, liveOnly: true) { model, _ in await stageSettings(model, .writing) })
    // Live only: back to Classic from a theme that is always dark, in a light window: the window must come back light.
    themed.append(StageCase(name: "graphite-then-classic", theme: Theme.graphite.id, liveOnly: true) { model, _ in
        try? await Task.sleep(for: .milliseconds(300))
        model.setTheme(Theme.classic.id)
    })
    var all = cases
    // Each picked screen in the other appearance too, when it has no twin of its own.
    // A twin is made only for a light case with none: "-light" and "-contrast" cases and the already-dark ones are left.
    func needsTwin(_ name: String) -> Bool {
        guard !name.hasSuffix("-dark"), !name.hasSuffix("-light"), !name.hasSuffix("-contrast"), !picked.contains("\(name)-dark") else { return false }
        return cases.first(where: { $0.name == name })?.dark == false
    }
    for name in picked where needsTwin(name) {
        if var twin = cases.first(where: { $0.name == name }) {
            twin.name = "\(name)-dark"
            twin.dark = true
            all.append(twin)
        }
    }
    for theme in Theme.all where theme.id != Theme.classic.id {
        let names = SettingsPage.allCases.map { "settings-\($0.rawValue)" } + ["settings-general-dark"] + picked
            + picked.filter(needsTwin).map { "\($0)-dark" }
        for name in names {
            guard var test = (themed + all).first(where: { $0.name == name }) else { continue }
            test.name = "\(theme.id)-\(name)"
            test.theme = theme.id
            themed.append(test)
        }
    }
    return themed
}

/// How tall a Settings still is: the window around the whole page, drawn without its scroll.
func settingsStillHeight(_ page: SettingsPage) -> CGFloat {
    switch page {
    case .general: 2160
    case .calendar: 1240
    case .tasks: 780
    case .accounts: 1580
    case .mail: 2020
    case .writing: 1760
    case .appearance: 3560
    case .shortcuts: 4260
    }
}

/// How tall an FTUE step still is: the window around the full step card, drawn without its scroll.
func ftueStillHeight(_ step: FTUEStep) -> CGFloat {
    switch step {
    case .welcome: 720
    case .accounts: 680
    case .voice: 1020
    case .look: 1600
    case .workspace: 1020
    case .focus: 860
    case .ready: 680
    }
}

/// Opens the 7-step FTUE studio on `step`, marking prior steps visited so the step rail reflects realistic progress.
@MainActor
func stageFTUE(_ model: AppModel, step: FTUEStep) async {
    await model.loadAccounts()
    var state = SetupState(.sample, canCancel: false)
    for prior in FTUEStep.allCases where prior.rawValue <= step.rawValue {
        state.jumpToStep(prior)
    }
    model.setup = state
}

/// Settings open on a page, with the sample accounts for the From row and, on Accounts, a Mail Accounts model that reaches
/// nothing: a temporary home, passwords in memory, the sample's three accounts listed and working.
@MainActor
func stageSettings(_ model: AppModel, _ page: SettingsPage) async {
    await model.loadAccounts()
    if page == .accounts {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-stills-accounts", isDirectory: true)
        var services = AccountServices.offline(home: home)
        let listed = [SampleMailService.freelance, SampleMailService.personal, SampleMailService.northfield]
            .map { MailAccounts.Listed(account: $0, hidden: false) }
        services.listAccounts = { listed }
        services.health = { _ in .working }
        let accounts = MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), tester: { _, _ in }, services: services)
        await accounts.refreshList()
        model.accountsSettings = accounts
    }
    model.openSetup(page: page)
}

/// Every screen both picture modes stage. `--snapshot` skips the live-only ones.
@MainActor
func stageCases() -> [StageCase] {
    let nadia = "\(SampleMailService.freelance.id)/nadia"
    let maren = "\(SampleMailService.freelance.id)/fernhill"
    let cases = [
        StageCase(name: "inbox-light"),
        StageCase(name: "inbox-dark", dark: true),
        StageCase(name: "inbox-light-contrast", contrast: true) { model, _ in model.open(nadia) },
        StageCase(name: "inbox-bulk-open") { model, _ in model.toggleBulk() },
        // Settings' places and list choices off: no Calendar or Tasks in the rail; no strip of today beside the open email; no
        // second line in the list. Each is its own picture, so each can be read alone.
        StageCase(name: "places-calendar-off") { model, _ in model.preferences.showsCalendar = false },
        StageCase(name: "places-tasks-off") { model, _ in model.preferences.showsTasks = false },
        StageCase(name: "places-rail-projects-off") { model, _ in model.preferences.railProjects = false },
        StageCase(name: "places-rail-projects-on") { _, _ in },
        StageCase(name: "mail-no-strip") { model, _ in
            model.preferences.todayBesideMail = false
            model.open(maren)
        },
        StageCase(name: "mail-with-strip") { model, _ in model.open(maren) },
        StageCase(name: "mail-no-second-line") { model, _ in model.preferences.secondLine = false },
        // Links and quoted mail in the open email: where a hovered link goes, the warning before a link whose words name another site,
        // and a reply's quoted mail, shut and open.
        StageCase(name: "link-hover", scenario: .links) { model, _ in
            model.open("\(SampleMailService.personal.id)/links")
            try? await Task.sleep(for: .milliseconds(300))
            LinkStatus.shared.hover = LinkSafety.hoverLine(for: URL(string: "https://saltline-billing.example.net/pay/7731?ref=email")!)
        },
        StageCase(name: "link-warning", scenario: .links) { model, _ in
            model.open("\(SampleMailService.personal.id)/links")
            try? await Task.sleep(for: .milliseconds(300))
            LinkStatus.shared.pending = LinkSafety.warning(shown: "saltline.example/invoice", url: URL(string: "https://saltline-billing.example.net/pay/7731?ref=email")!)
        },
        StageCase(name: "quoted-text-shut", scenario: .links) { model, _ in model.open("\(SampleMailService.personal.id)/links") },
        StageCase(name: "quoted-text-open", scenario: .links) { model, _ in
            model.open("\(SampleMailService.personal.id)/links")
            QuoteChoices.shared.show("links-1")
        },
        StageCase(name: "email-brief") { model, _ in model.open(nadia) },
        StageCase(name: "email-tight", height: 600, width: 760, drive: { model, _ in model.open(nadia) }),
        StageCase(name: "email-brief-dark", dark: true) { model, _ in model.open(nadia) },
        // Mark as handled: in the toolbar of an email under Needs you, then the list with Kofi's email moved to Just for reading.
        StageCase(name: "email-mark-handled") { model, _ in model.open(nadia) },
        StageCase(name: "inbox-handled") { model, _ in model.markHandled("\(SampleMailService.personal.id)/kofi") },
        // An automated sign-in check: still his to do, with no reply drafted and none offered.
        StageCase(name: "email-automated-action", scenario: .automated) { model, _ in model.open("\(SampleMailService.personal.id)/signin") },
        StageCase(name: "make-task") { model, _ in
            model.open(nadia)
            await model.startTask()
        },
        StageCase(name: "make-task-no-date") { model, _ in
            model.open(maren)
            await model.startTask()
        },
        StageCase(name: "draft-pane") { model, service in
            model.open(nadia)
            model.startDraft()
            if let first = service.current.rows.first(where: { $0.id == nadia })?.brief?.directions.first {
                await model.pickDirection(first)
            }
        },
        StageCase(name: "draft-pane-dark", dark: true) { model, service in
            model.open(nadia)
            model.startDraft()
            if let first = service.current.rows.first(where: { $0.id == nadia })?.brief?.directions.first {
                await model.pickDirection(first)
            }
        },
        StageCase(name: "draft-pane-empty") { model, _ in
            model.open(maren)
            model.startDraft()
        },
        // The owner's case: an email the reader gave no directions for, so the pane is the sentence, the box and Send.
        StageCase(name: "draft-pane-no-directions") { model, _ in
            model.open("\(SampleMailService.northfield.id)/northfield-timetable")
            model.startDraft()
        },
        StageCase(name: "draft-pane-writing") { model, _ in
            model.open(nadia)
            model.startDraft()
            model.draft.line = "say yes but after exams"
            model.draft.writing = true
        },
        StageCase(name: "draft-pane-writing-dark", dark: true) { model, _ in
            model.open(nadia)
            model.startDraft()
            model.draft.line = "say yes but after exams"
            model.draft.writing = true
        },
        StageCase(name: "draft-pane-error") { model, _ in
            model.open(nadia)
            model.startDraft()
            model.draft.line = "say yes but after exams"
            model.draft.error = "Couldn't write this: Claude is signed out. Run claude auth login. You can still type the reply yourself."
        },
        StageCase(name: "draft-pane-kept") { model, _ in
            model.open(maren)
            model.startDraft()
            model.draft.text = "Hi Maren,\n\nApproved. Go ahead with the print run.\n\nKind Regards,\nAlex"
            model.closePane()
            model.startDraft()
        },
        StageCase(name: "draft-pane-narrow", height: 1100, width: 520) { model, service in
            model.open(nadia)
            model.startDraft()
            if let first = service.current.rows.first(where: { $0.id == nadia })?.brief?.directions.first {
                await model.pickDirection(first)
            }
        },
        StageCase(name: "draft-pane-contrast", contrast: true) { model, _ in
            model.open(nadia)
            model.startDraft()
        },
        // Live only: the group's longer sentence at the narrow width, where the blank drops to its own line.
        StageCase(name: "draft-pane-group-narrow", height: 1100, width: 520, liveOnly: true) { model, _ in
            model.open(maren)
            model.startDraft()
        },
        // Live only: a long line in the blank must not fold the sentence onto two lines at full width.
        StageCase(name: "draft-pane-long-line", liveOnly: true) { model, _ in
            model.open(nadia)
            model.startDraft()
            model.draft.line = "say yes to Friday but ask whether the cleanser shoot can move to the week after exams"
        },
        StageCase(name: "sent-done-prompt") { model, service in
            model.open(nadia)
            await model.startTask()
            await model.addTask()
            model.apply(service.current)
            model.startDraft()
            if let first = service.current.rows.first(where: { $0.id == nadia })?.brief?.directions.first {
                await model.pickDirection(first)
            }
            await model.sendReply()
        },
        StageCase(name: "inbox-linked-replied") { model, service in
            model.open(nadia)
            await model.startTask()
            await model.addTask()
            model.apply(service.current)
            model.startDraft()
            if let first = service.current.rows.first(where: { $0.id == nadia })?.brief?.directions.first {
                await model.pickDirection(first)
            }
            await model.sendReply()
            model.notYet()
            model.apply(service.current)
            model.back()
        },
        StageCase(name: "email-thread") { model, service in
            // Nadia's thread after a reply: two messages, so each gets its own header.
            model.open(nadia)
            model.startDraft()
            if let first = service.current.rows.first(where: { $0.id == nadia })?.brief?.directions.first {
                await model.pickDirection(first)
            }
            await model.sendReply()
            model.notYet()
            model.apply(service.current)
        },
        StageCase(name: "inbox-before-first-sync", keepsSnapshot: true) { model, _ in model.apply(InboxSnapshot()) },
        // The first launch: whose mail this is, with the Mac's own name filled in.
        StageCase(name: "setup-first-launch") { model, _ in model.setup = SetupState(.sample, canCancel: false) },
        StageCase(name: "setup-first-launch-dark", dark: true) { model, _ in model.setup = SetupState(.sample, canCancel: true) },
        // All 7 steps of the First-Time User Experience (FTUE) studio, plus dark Welcome.
        StageCase(name: "ftue-welcome", height: ftueStillHeight(.welcome)) { model, _ in await stageFTUE(model, step: .welcome) },
        StageCase(name: "ftue-welcome-dark", dark: true, height: ftueStillHeight(.welcome)) { model, _ in await stageFTUE(model, step: .welcome) },
        StageCase(name: "ftue-accounts", height: ftueStillHeight(.accounts)) { model, _ in await stageFTUE(model, step: .accounts) },
        StageCase(name: "ftue-voice", height: ftueStillHeight(.voice)) { model, _ in await stageFTUE(model, step: .voice) },
        StageCase(name: "ftue-look", height: ftueStillHeight(.look)) { model, _ in await stageFTUE(model, step: .look) },
        StageCase(name: "ftue-workspace", height: ftueStillHeight(.workspace)) { model, _ in await stageFTUE(model, step: .workspace) },
        StageCase(name: "ftue-focus", height: ftueStillHeight(.focus)) { model, _ in await stageFTUE(model, step: .focus) },
        StageCase(name: "ftue-summary", height: ftueStillHeight(.ready)) { model, _ in await stageFTUE(model, step: .ready) },
        // No mail account connected yet: the reading pane says what to do next.
        StageCase(name: "no-account", keepsSnapshot: true) { model, _ in model.apply(LaunchingMailService.markNoAccounts(InboxSnapshot())) },
        StageCase(name: "command-bar", height: 820) { model, _ in model.openCommandBar() },
        StageCase(name: "command-bar-search", height: 820) { model, _ in
            model.openCommandBar()
            model.commandQuery = "nadia"
        },
        StageCase(name: "inbox-signed-out", scenario: .signedOut),
        StageCase(name: "search") { model, _ in model.listQuery = "proof" },
        StageCase(name: "narrow-list", width: 520),
        StageCase(name: "narrow-email", width: 520) { model, _ in model.open(nadia) },
        StageCase(name: "inbox-sync-failed", errors: [SampleMailService.northfield.id: "Outlook sign-in expired"]),
        StageCase(name: "inbox-refresh-timed-out") { model, _ in model.refreshTimedOut = true },
        StageCase(name: "inbox-filter-starred-pane") { model, _ in
            model.filter = .starred
            await model.loadStarred()
        },
        StageCase(name: "inbox-sync-failed-dark", dark: true, errors: [SampleMailService.northfield.id: "Outlook sign-in expired"]),
        StageCase(name: "live-list-scrolled", height: 560, liveOnly: true) { model, _ in
            model.toggleBulk()
            model.selectedKey = model.navigable.last?.id
        },
        StageCase(name: "live-list-scrolled-dark", dark: true, height: 560, liveOnly: true) { model, _ in
            model.toggleBulk()
            model.selectedKey = model.navigable.last?.id
        },
        StageCase(name: "email-links") { model, _ in model.open("\(SampleMailService.personal.id)/jonah") },
        StageCase(name: "email-event") { model, _ in model.open(maren) },
        StageCase(name: "email-event-contrast", contrast: true) { model, _ in model.open(maren) },
        StageCase(name: "email-event-added") { model, service in
            model.open(maren)
            await model.addToCalendar()
            model.apply(service.current)
        },
        StageCase(name: "email-event-page") { model, _ in model.open("\(SampleMailService.northfield.id)/northfield-timetable") },
        StageCase(name: "email-event-page-read", dark: true) { model, _ in
            model.open("\(SampleMailService.northfield.id)/northfield-timetable")
            await model.readEventPage()
        },
        StageCase(name: "calendar-week", liveOnly: true) { model, _ in model.show(.calendar) },
        StageCase(name: "calendar-week-dark", dark: true, liveOnly: true) { model, _ in model.show(.calendar) },
        StageCase(name: "calendar-event", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Juniper December shoot" }) { model.calendar.open(event, toggle: false) }
        },
        StageCase(name: "calendar-form", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
        },
        StageCase(name: "calendar-day", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.setSpan(.day)
        },
        StageCase(name: "calendar-month", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.setSpan(.month)
        },
        StageCase(name: "calendar-month-dark", dark: true, liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.setSpan(.month)
            if let event = model.calendar.events.first(where: { $0.title == "Cookout" }) { model.calendar.open(event, toggle: false) }
        },
        StageCase(name: "calendar-narrow", width: 620, liveOnly: true) { model, _ in model.show(.calendar) },
        // A sideways scroll left part-way through a day: Wednesday half off the leading edge, next week coming in.
        StageCase(name: "calendar-scrolled", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.scroll(days: 2.4)
        },
        StageCase(name: "calendar-event-sunday", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Family lunch" }) { model.calendar.open(event, toggle: false) }
        },
        StageCase(name: "calendar-sketch", liveOnly: true) { model, _ in
            model.show(.calendar)
            let tuesday = LocalTime.calendar.date(byAdding: .day, value: 1, to: model.calendar.periodStart)!
            let start = CalendarModel.wallTime(minutes: 17 * 60, on: tuesday)
            model.calendar.stageSketchForStills(.init(day: tuesday, start: start, end: start.addingTimeInterval(5400)))
        },
        StageCase(name: "calendar-moving", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let cookout = model.calendar.events.first(where: { $0.title == "Cookout" }) {
                let start = cookout.start.addingTimeInterval(-86_400 + 3600)
                model.calendar.stageMoveForStills(.init(event: cookout, start: start, end: start.addingTimeInterval(cookout.end.timeIntervalSince(cookout.start)), kind: .move))
            }
        },
        StageCase(name: "calendar-moving-dark", dark: true, liveOnly: true) { model, _ in
            model.show(.calendar)
            if let cookout = model.calendar.events.first(where: { $0.title == "Cookout" }) {
                let start = cookout.start.addingTimeInterval(-86_400 + 3600)
                model.calendar.stageMoveForStills(.init(event: cookout, start: start, end: start.addingTimeInterval(cookout.end.timeIntervalSince(cookout.start)), kind: .move))
            }
            let tuesday = LocalTime.calendar.date(byAdding: .day, value: 1, to: model.calendar.periodStart)!
            let start = CalendarModel.wallTime(minutes: 17 * 60, on: tuesday)
            model.calendar.stageSketchForStills(.init(day: tuesday, start: start, end: start.addingTimeInterval(5400)))
        },
        StageCase(name: "tasks-catch-up-line", liveOnly: true, earlierTasks: true) { model, _ in model.show(.calendar) },
        StageCase(name: "tasks-catch-up-pass", liveOnly: true, earlierTasks: true) { model, _ in await stageCatchUpPass(model) },
        StageCase(name: "tasks-pile-line", liveOnly: true, earlierTasks: true, piledTasks: true) { model, _ in model.show(.calendar) },
        StageCase(name: "tasks-pile-pass", liveOnly: true, piledTasks: true) { model, _ in stagePilePass(model) },
        StageCase(name: "tasks-pile-pass-dark", dark: true, liveOnly: true, piledTasks: true) { model, _ in stagePilePass(model) },
        StageCase(name: "calendar-task-drag", liveOnly: true) { model, _ in stageTaskDrag(model) },
        StageCase(name: "calendar-task-dropped", liveOnly: true) { model, _ in await stageTaskDropped(model) },
        StageCase(name: "calendar-failed", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.sampleSource?.failFetches("The network connection was lost.")
            await model.calendar.refresh()
        },
        StageCase(name: "calendar-empty-week", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.step(3)
        },
        StageCase(name: "calendar-from-mail", liveOnly: true) { model, service in
            await model.addToCalendar(maren)
            model.apply(service.current)
            if let link = model.row(maren)?.event { model.showInCalendar(link) }
        },
        StageCase(name: "archived") { model, service in
            await service.setArchiveForStills([maren, "\(SampleMailService.personal.id)/jonah", "\(SampleMailService.personal.id)/bulk-0"])
            model.apply(service.current)
            model.filter = .archived
            await model.loadArchived()
            model.open(maren)
        },
        StageCase(name: "compose") { model, _ in
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(120))
            model.compose.to = "maren@fernhillearlylearning.example, "
            model.compose.subject = "Signage install date"
            model.compose.line = "ask which day the signage goes up and say I can be on site"
            await model.compose.write()
        },
        // Several accounts in one inbox: the list narrowed to the Outlook one, and a new email with its From menu.
        StageCase(name: "accounts-inbox-filter", scenario: .threeAccounts) { model, _ in
            await model.loadAccounts()
            model.accountFilter = SampleMailService.northfield.id
        },
        StageCase(name: "accounts-inbox-filter-graphite", dark: true, theme: Theme.graphite.id, scenario: .threeAccounts) { model, _ in
            await model.loadAccounts()
            model.accountFilter = SampleMailService.northfield.id
        },
        StageCase(name: "accounts-compose-from", scenario: .threeAccounts) { model, _ in await stageComposeFrom(model) },
        StageCase(name: "accounts-compose-from-graphite", dark: true, theme: Theme.graphite.id, scenario: .threeAccounts) { model, _ in await stageComposeFrom(model) },
        StageCase(name: "compose-contrast", contrast: true) { model, _ in
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(120))
            model.compose.to = "maren@fernhillearlylearning.example, "
            model.compose.subject = "Signage install date"
            model.compose.line = "ask which day the signage goes up and say I can be on site"
            await model.compose.write()
        },
        StageCase(name: "compose-suggest", liveOnly: true) { model, _ in
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(200))
            model.compose.to = "na"
            model.compose.suggesting = .to
        },
        StageCase(name: "reply-waiting") { model, _ in
            model.predrafting = true
            model.schedulePredrafts()
            try? await Task.sleep(for: .milliseconds(300))
            model.open(maren)
        },
        StageCase(name: "reply-waiting-dark", dark: true) { model, _ in
            model.predrafting = true
            model.schedulePredrafts()
            try? await Task.sleep(for: .milliseconds(300))
            model.open(nadia)
        },
        StageCase(name: "reply-waiting-inbox") { model, _ in
            model.predrafting = true
            model.schedulePredrafts()
            try? await Task.sleep(for: .milliseconds(300))
        },
        // His own reply, left earlier, after the sender wrote again: the card says so and offers no Send.
        StageCase(name: "reply-waiting-newer") { model, service in
            model.open(nadia)
            model.startDraft()
            model.draft.text = "Hi Nadia,\n\nFriday works. I'll send all four drafts through by end of day.\n\nCheers,\nAlex C"
            model.closePane()
            service.receive(on: nadia, body: "Change of plan: could I get them by Wednesday instead?")
            model.apply(service.current)
        },
        // A send that ended with no clear answer: the pane says it may have gone, and Send is off until Send anyway.
        StageCase(name: "draft-pane-may-have-sent") { model, service in
            service.sendOutcome = .unknown("gog took longer than 90 seconds.")
            model.sendHold = .zero
            model.open(nadia)
            model.startDraft()
            model.draft.text = "Hi Nadia,\n\nFriday works. I'll send all four drafts through by end of day.\n\nCheers,\nAlex C"
            await model.sendReply()
        },
        // A reply written ahead, opened on an account with a signature: the model's own name gives way to it, once.
        StageCase(name: "signature-reply") { model, _ in
            model.signature = { _ in "Alex Chen\nDesigner, Example Studio" }
            model.predrafting = true
            model.schedulePredrafts()
            try? await Task.sleep(for: .milliseconds(300))
            model.open(nadia)
            model.startDraft()
        },
        // A new email on an account with a signature, under the blank.
        StageCase(name: "signature-compose") { model, _ in
            model.signature = { _ in "Alex Chen\nDesigner, Example Studio" }
            await model.loadAccounts()
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(200))
            model.compose.to = "tutor@northfield.example, "
            model.compose.subject = "Week 6 tutorial"
        },
        StageCase(name: "draft-pane-adjust") { model, _ in
            model.predrafting = true
            model.schedulePredrafts()
            try? await Task.sleep(for: .milliseconds(300))
            model.open(nadia)
            model.startDraft()
            model.draft.adjustLine = "add that the serum shots are done"
        },
        StageCase(name: "draft-pane-adjust-narrow", height: 1100, width: 520) { model, _ in
            model.predrafting = true
            model.schedulePredrafts()
            try? await Task.sleep(for: .milliseconds(300))
            model.open(nadia)
            model.startDraft()
        },
        StageCase(name: "draft-auto") { model, _ in
            model.autoDraft = true
            model.open(nadia)
            model.startDraft()
            try? await Task.sleep(for: .milliseconds(300))
        },
        StageCase(name: "calendar-from-due-day") { model, service in
            model.open(nadia)
            await model.addToCalendar()
            model.apply(service.current)
        },
        // Settings' calendar choices worn: a Sunday start in the week and in the month, and the week on a 24-hour clock (the clock
        // words are set by hand here: only the live app wears Settings' clock everywhere, and `runSnapshots` puts it back).
        StageCase(name: "calendar-week-sunday-start") { model, _ in
            model.show(.calendar)
            model.preferences.weekStart = .sunday
        },
        StageCase(name: "calendar-month-sunday-start") { model, _ in
            model.show(.calendar)
            model.calendar.setSpan(.month)
            model.preferences.weekStart = .sunday
        },
        // Settings' Show weekends off: the week is five columns, Monday to Friday, whichever day the week starts on.
        StageCase(name: "calendar-week-no-weekends") { model, _ in
            model.show(.calendar)
            model.preferences.showsWeekends = false
        },
        StageCase(name: "calendar-week-no-weekends-sunday-start") { model, _ in
            model.show(.calendar)
            model.preferences.weekStart = .sunday
            model.preferences.showsWeekends = false
        },
        StageCase(name: "calendar-month-no-weekends") { model, _ in
            model.show(.calendar)
            model.calendar.setSpan(.month)
            model.preferences.showsWeekends = false
        },
        StageCase(name: "calendar-week-24-hour") { model, _ in
            model.show(.calendar)
            model.preferences.clock = .twentyFourHour
            ClockWords.style = .twentyFourHour
        },
        StageCase(name: "task-one-click") { model, service in
            model.open(nadia)
            await model.startTask()
            model.apply(service.current)
        },
        // Unsubscribe on a newsletter that offers one-click: idle, then asking.
        StageCase(name: "unsubscribe-idle") { model, _ in model.open("\(SampleMailService.freelance.id)/bulk-1") },
        StageCase(name: "unsubscribe-asking") { model, _ in
            model.open("\(SampleMailService.freelance.id)/bulk-1")
            model.unsubscribe.steps["\(SampleMailService.freelance.id)/bulk-1"] = .confirming
        },
        StageCase(name: "unsubscribe-done") { model, _ in
            model.open("\(SampleMailService.freelance.id)/bulk-1")
            model.unsubscribe.steps["\(SampleMailService.freelance.id)/bulk-1"] = .done
        },
        StageCase(name: "live-newsletter", liveOnly: true) { model, _ in
            model.open("\(SampleMailService.freelance.id)/bulk-1")
            try? await Task.sleep(for: .milliseconds(1200))
        },
        StageCase(name: "live-newsletter-dark", dark: true, liveOnly: true) { model, _ in
            model.open("\(SampleMailService.freelance.id)/bulk-1")
            try? await Task.sleep(for: .milliseconds(1200))
        },
        // Settings' pictures from the web off: the newsletter (here with a picture from the web) says its pictures are off.
        StageCase(name: "email-pictures-off") { model, service in await stagePicturesOff(model, service) },
        StageCase(name: "email-pictures-off-dark", dark: true) { model, service in await stagePicturesOff(model, service) },
        // Pictures load, and the tracking pixels in the newsletter are taken out and counted.
        StageCase(name: "email-trackers-blocked") { model, service in await stageTrackersBlocked(model, service) },
        StageCase(name: "email-trackers-blocked-dark", dark: true) { model, service in await stageTrackersBlocked(model, service) },
        StageCase(name: "live-toast", liveOnly: true) { model, _ in await model.archive(maren) },
        StageCase(name: "inbox-filter-starred") { model, _ in
            model.starOverrides[nadia] = true
            model.filter = .starred
            await model.loadArchived()
            await model.loadStarred()
        },
        StageCase(name: "inbox-filter-starred-dark", dark: true) { model, _ in
            model.starOverrides[nadia] = true
            model.filter = .starred
            await model.loadArchived()
            await model.loadStarred()
        },
        // Nothing here yet and Gmail not answered: a line at the top of the list, not a centred spinner.
        StageCase(name: "inbox-filter-sent-loading") { model, _ in
            model.filter = .sent
            await model.loadSent()
            model.sentRows = []
            model.sentState = .looking
            model.labelAppending = [.sent]
        },
        // The first batches have landed and the rest are on their way below them.
        StageCase(name: "inbox-filter-starred-loading-more") { model, _ in
            model.starOverrides[nadia] = true
            await model.loadArchived()
            await model.loadStarred()
            model.starredState = .looking
            model.labelAppending = [.starred]
            model.filter = .starred
        },
        StageCase(name: "inbox-filter-sent-failed") { model, _ in
            model.filter = .sent
            await model.loadSent()
            model.sentState = .failed("Couldn't load Sent. Could not reach Gmail.")
        },
        StageCase(name: "inbox-filter-sent-failed-dark", dark: true) { model, _ in
            model.filter = .sent
            await model.loadSent()
            model.sentState = .failed("Couldn't load Sent. Could not reach Gmail.")
        },
        StageCase(name: "inbox-filter-sent-refreshing") { model, _ in
            model.filter = .sent
            await model.loadSent()
            model.sentState = .looking
        },
        StageCase(name: "inbox-filter-important") { model, _ in
            model.filter = .important
            await model.loadImportant()
        },
        StageCase(name: "inbox-filter-sent") { model, _ in
            model.filter = .sent
            await model.loadSent()
        },
        StageCase(name: "inbox-filter-sent-dark", dark: true) { model, _ in
            model.filter = .sent
            await model.loadSent()
        },
        // Who is waiting on him, who hasn't answered him, and what he never sent.
        StageCase(name: "inbox-filter-left") { model, _ in
            model.filter = .left
            await model.lookForLeft(force: true)
        },
        StageCase(name: "inbox-filter-left-dark", dark: true, height: 1240) { model, _ in
            model.filter = .left
            await model.lookForLeft(force: true)
        },
        // Before the mailboxes have answered: what this Mac already knows, under a line saying the rest is on its way.
        StageCase(name: "inbox-filter-left-checking") { model, _ in
            model.filter = .left
            await model.lookForLeft(force: true)
            model.leftCheck = nil
            model.leftLooking = true
        },
        // One mailbox didn't answer: it is named, so a short list never passes for the whole.
        StageCase(name: "inbox-filter-left-problem") { model, service in
            service.looseEndProblems = [SampleMailService.northfield.id: "Could not reach Outlook."]
            model.accounts = await service.accounts()
            model.filter = .left
            await model.lookForLeft(force: true)
        },
        StageCase(name: "inbox-filter-left-nothing") { model, _ in
            model.filter = .left
            await model.lookForLeft(force: true)
            for row in model.leftEnds.owed { model.leftCheck?.letGo[row.id] = row.thread.lastMessage?.id }
            for row in model.leftEnds.silent { model.leftCheck?.letGo[row.id] = row.thread.lastMessage?.id }
            model.leftCheck?.drafts = []
        },
        StageCase(name: "inbox-filter-snoozed") { model, service in
            let options = SnoozeTimes.options(now: snapshotNow)
            await model.snooze(until: options[1].date, maren)
            await model.snooze(until: options[options.count - 1].date, "\(SampleMailService.personal.id)/kofi")
            model.apply(service.current)
            model.filter = .snoozed
        },
        StageCase(name: "search-all-mail") { model, _ in
            model.listQuery = "invoice"
            model.searchAllMail()
            await model.searchTask?.value
        },
        StageCase(name: "search-all-mail-dark", dark: true) { model, _ in
            model.listQuery = "invoice"
            model.searchAllMail()
            await model.searchTask?.value
        },
        // Inside a filter the search stays inside it: "From all starred mail".
        StageCase(name: "search-all-mail-starred") { model, _ in
            model.filter = .starred
            model.listQuery = "report"
            model.searchAllMail()
            await model.searchTask?.value
        },
        // The first hits are in and the rest are on their way.
        StageCase(name: "search-all-mail-looking") { model, _ in
            model.listQuery = "invoice"
            model.searchAllMail()
            await model.searchTask?.value
            model.searchState = .looking
        },
        StageCase(name: "snooze-menu") { model, _ in
            model.open(nadia)
            model.openSnoozeMenu(nadia)
        },
        StageCase(name: "snooze-menu-dark", dark: true) { model, _ in
            model.open(nadia)
            model.openSnoozeMenu(nadia)
            model.snoozeSelection = 1
        },
        StageCase(name: "email-attachments") { model, _ in model.open(maren) },
        StageCase(name: "draft-pane-group") { model, _ in
            model.open(maren)
            model.startDraft()
            if let first = model.row(maren)?.brief?.directions.first { await model.pickDirection(first) }
        },
        StageCase(name: "draft-pane-group-dark", dark: true) { model, _ in
            model.open(maren)
            model.startDraft()
            model.draft.replyAll = false
            if let first = model.row(maren)?.brief?.directions.first { await model.pickDirection(first) }
        },
        StageCase(name: "compose-forward") { model, _ in
            model.open(maren)
            model.forward()
            model.compose.body = "Hi Kofi, can you check the green on this against the build?" + model.compose.body
        },
        StageCase(name: "compose-attachments") { model, _ in
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(120))
            model.compose.to = "maren@fernhillearlylearning.example, "
            model.compose.showsBcc = true
            model.compose.bcc = "studio@woozy.example"
            model.compose.subject = "Invoice 0152 and the print files"
            model.compose.body = "Hi Maren,\n\nThe invoice and the print-ready files are attached.\n\nKind Regards,\nAlex"
            model.compose.addFiles(stillFiles())
        },
        StageCase(name: "label-edit", liveOnly: true) { model, _ in
            try? await Task.sleep(for: .milliseconds(400))
            model.labelEditorTarget = model.visibleLabels.first
            try? await Task.sleep(for: .milliseconds(500))
        },
        StageCase(name: "list-filters-more", width: 780) { model, _ in model.filter = .sent; await model.loadSent() },
        StageCase(name: "snooze-menu-row") { model, _ in
            model.moveSelection(by: 1)
            if let key = model.selectedKey { model.openSnoozeMenu(key) }
        },
        // Remind me if no reply, under the open email's Remind me, after a reply went to Maren.
        StageCase(name: "followup-menu") { model, service in
            model.open(maren)
            model.startDraft()
            model.draft.text = "Hi Maren,\n\nLooks good to me.\n\nKind Regards,\nAlex"
            await model.sendReply()
            model.apply(service.current)
            model.openFollowUpMenu(maren)
        },
        // A reminder on the Saltline email sent six days ago has come back with no reply: it leads the list under No reply yet.
        StageCase(name: "inbox-no-reply") { model, service in
            let key = "\(SampleMailService.personal.id)/sent-saltline"
            try? await service.setFollowUp(FollowUp(threadKey: key, due: snapshotNow.addingTimeInterval(-3600),
                                                    since: snapshotNow.addingTimeInterval(-6 * 86_400)))
            model.apply(service.current)
        },
        StageCase(name: "inbox-woken") { model, service in
            await model.snooze(until: snapshotNow.addingTimeInterval(-60), "\(SampleMailService.northfield.id)/northfield-timetable")
            model.apply(service.current)
        },
        StageCase(name: "compose-attachments-dark", dark: true) { model, _ in
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(120))
            model.compose.to = "maren@fernhillearlylearning.example, "
            model.compose.subject = "Invoice 0152 and the print files"
            model.compose.body = "Hi Maren,\n\nThe invoice and the print-ready files are attached.\n\nKind Regards,\nAlex"
            model.compose.addFiles(stillFiles())
        },
        StageCase(name: "command-bar-calendar", height: 820, liveOnly: true) { model, _ in
            model.show(.calendar)
            model.openCommandBar()
            model.commandQuery = "dec"
        },
        StageCase(name: "key-help-mail") { model, _ in
            model.open(nadia)
            model.toggleKeys()
        },
        StageCase(name: "key-help-calendar", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.toggleKeys()
        },
        StageCase(name: "toast-stack") { model, _ in
            model.archiveGrace = .seconds(30)
            await model.archive(maren)
            await model.toggleUnread("\(SampleMailService.personal.id)/jonah")
        },
        StageCase(name: "inbox-draft-kept") { model, _ in
            model.open(maren)
            model.startDraft()
            model.draft.text = "Hi Maren, approved. Kind Regards, Alex"
            model.back()
            model.back()
            // A new event left half done on the calendar side shows as a pill by the switch.
            model.show(.calendar)
            model.calendar.openNew()
            model.calendar.form?.title = "Fernhill call"
            model.show(.mail)
        },
        StageCase(name: "toast-sending") { model, _ in
            model.sendHold = .seconds(30)
            model.open(nadia)
            model.startDraft()
            model.draft.text = "Hi Nadia,\n\nFriday works.\n\nCheers,\nAlex C"
            await model.sendReply()
        },
        StageCase(name: "inbox-offline") { model, _ in model.isOffline = true },
        StageCase(name: "inbox-offline-dark", dark: true) { model, _ in model.isOffline = true },
        StageCase(name: "calendar-event-join", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Tidepool playtest with Kofi and Marek" }) { model.calendar.open(event, toggle: false) }
        },
        StageCase(name: "calendar-form-dark", dark: true, liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            model.calendar.form?.title = "Fernhill colours call"
            model.calendar.form?.repeatRule = .fortnightly
            model.calendar.form?.reminder = .tenMinutes
            model.calendar.form?.withMeet = true
        },
        // An event left half made, then back to mail: an accent dot on Calendar says it is waiting.
        StageCase(name: "mode-switch-event-kept", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            model.calendar.form?.title = "Fernhill colours call"
            model.show(.mail)
        },
        // A repeating event changed: Save, Discard and Delete this one, the widest footer, still on one line.
        StageCase(name: "calendar-form-repeating", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let gym = model.calendar.events.first(where: { $0.title == "Gym" && $0.isRecurring && $0.end > model.now }) {
                model.calendar.show(gym.start)
                model.calendar.openEdit(gym)
                model.calendar.form?.title = "Gym with Marek"
            }
        },
        // Increase Contrast: every fill without an edge gets one, and the chips, fields and card keep their edges.
        StageCase(name: "calendar-form-contrast", contrast: true, liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            model.calendar.form?.title = "Fernhill colours call"
            model.calendar.form?.location = "Marrickville centre"
            model.calendar.form?.reminder = .tenMinutes
        },
        StageCase(name: "calendar-form-narrow", width: 620, liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
        },
        // A click in Friday's all-day row: the form opens as an all-day event on that day.
        StageCase(name: "calendar-all-day-click", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let day = model.calendar.days.dropFirst(4).first { model.calendar.clickAllDay(day: day) }
        },
        StageCase(name: "calendar-form-all-day-narrow", width: 620, liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            model.calendar.setFormAllDay(true)
            if let form = model.calendar.form { model.calendar.setFormEnd(LocalTime.calendar.date(byAdding: .day, value: 2, to: form.start) ?? form.end) }
        },
        // A slot drawn on Tuesday from 5 to 6:30 pm, titled: no chip says 1 h 30 min, so it follows in words.
        StageCase(name: "calendar-form-drawn", liveOnly: true) { model, _ in
            model.show(.calendar)
            let tuesday = LocalTime.calendar.date(byAdding: .day, value: 1, to: model.calendar.periodStart)!
            let start = CalendarModel.wallTime(minutes: 17 * 60, on: tuesday)
            model.calendar.openNew(at: start, until: start.addingTimeInterval(5400))
            model.calendar.form?.title = "Fernhill call"
        },
        // One with guests cannot be changed here, so a click shows its card rather than its form.
        StageCase(name: "calendar-event-guests", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Fernhill rebrand check-in" }) { model.calendar.open(event, toggle: false) }
        },
        // A change with something typed: Done gives way to Save and Discard.
        StageCase(name: "calendar-form-changed", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Juniper December shoot" }) { model.calendar.open(event, toggle: false) }
            model.calendar.form?.title = "Juniper January shoot"
        },
        StageCase(name: "calendar-form-change", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let shoot = model.calendar.events.first(where: { $0.title == "Juniper December shoot" }) { model.calendar.openEdit(shoot) }
        },
        // Another year: the day word carries the year, the widest it gets, and the times must still fit beside it.
        StageCase(name: "calendar-form-next-year", width: 620, liveOnly: true) { model, _ in
            model.show(.calendar)
            let day = LocalTime.calendar.date(from: DateComponents(year: 2027, month: 12, day: 28, hour: 14, minute: 30))!
            model.calendar.show(day)
            model.calendar.openNew(at: day, until: day.addingTimeInterval(3600))
        },
        StageCase(name: "calendar-form-error", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            await model.calendar.save()
        },
        StageCase(name: "calendar-form-day", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.setSpan(.day)
            model.calendar.openNew()
        },
        StageCase(name: "calendar-form-details", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            model.calendar.form?.location = "Bronte"
            model.calendar.form?.notes = "Bring the proofs.\nAsk about the signage date."
            model.calendar.form?.showAsFree = true
        },
        // Added: the card is gone, the block is solid where its ghost was, no card opens on it, and the note offers Undo.
        StageCase(name: "calendar-added", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.calendar.openNew()
            // A moment to type in, as a person would: the card is drawn before it is saved.
            try? await Task.sleep(for: .milliseconds(300))
            model.calendar.form?.title = "Fernhill call"
            await model.calendar.save()
        },
        StageCase(name: "email-thread-folded", liveOnly: true) { model, _ in model.open("\(SampleMailService.personal.id)/jonah") },
        // A short window: the newest message would barely show, so the thread opens on it.
        StageCase(name: "email-thread-folded-short", height: 560, liveOnly: true) { model, _ in model.open("\(SampleMailService.personal.id)/jonah") },
        StageCase(name: "email-thread-folded-dark", dark: true, liveOnly: true) { model, _ in model.open("\(SampleMailService.personal.id)/jonah") },
        StageCase(name: "compose-missing-attachment") { model, _ in
            model.startCompose()
            try? await Task.sleep(for: .milliseconds(120))
            model.compose.to = "maren@fernhillearlylearning.example, "
            model.compose.subject = "Invoice 0152"
            model.compose.body = "Hi Maren,\n\nI've attached the invoice for stage 3.\n\nKind Regards,\nAlex"
            await model.compose.send()
        },
        // Mail and calendar on one screen. An email that names a time, taken to the calendar: it stays beside the week.
        StageCase(name: "one-screen-beside", liveOnly: true) { model, _ in
            model.open(maren)
            model.show(.calendar)
        },
        StageCase(name: "one-screen-beside-dark", dark: true, liveOnly: true) { model, _ in
            model.open(maren)
            model.show(.calendar)
        },
        // The calendar in use, and someone who needs you opened from its left column.
        StageCase(name: "one-screen-needs-you", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.showEmail(nadia)
        },
        StageCase(name: "one-screen-strip-dark", dark: true, liveOnly: true) { model, _ in model.open(maren) },
        // Option-click on Add: the real form, filled in from the email, with the email still beside the week.
        StageCase(name: "calendar-form-from-email", liveOnly: true) { model, _ in
            model.open(maren)
            await model.changeBeforeAdding()
        },
        StageCase(name: "calendar-form-from-email-dark", dark: true, liveOnly: true) { model, _ in
            model.open(maren)
            await model.changeBeforeAdding()
        },
        // The strip while the calendar failed to load: it says so, with Try again, never "Nothing on".
        StageCase(name: "one-screen-strip-failed", liveOnly: true) { model, _ in
            model.calendar.sampleSource?.failFetches("The network connection was lost.")
            await model.calendar.refresh()
            model.open("\(SampleMailService.personal.id)/jonah")
        },
        // An empty week whose events are all in calendars switched off.
        StageCase(name: "calendar-empty-week-hidden", liveOnly: true) { model, _ in
            model.show(.calendar)
            for info in model.calendar.calendars { model.calendar.toggle(info) }
        },
        StageCase(name: "one-screen-wide", width: 1440, liveOnly: true) { model, _ in model.open(maren) },
        // A failure with its reason: the note wraps inside the sheet.
        StageCase(name: "toast-long", liveOnly: true) { model, _ in
            model.show(.calendar)
            model.showToast("Couldn't move the event: Google Calendar said this calendar can only be changed by its owner.", duration: .seconds(30))
        },
        // Just under the width for both: one side at a time, as before.
        StageCase(name: "one-screen-not-yet", width: 1040, liveOnly: true) { model, _ in model.open(maren) },
        // Home: the dashboard at two widths, light and dark, in every theme, with a picked accent, all clear, narrow, and on a picture.
        StageCase(name: "home-laptop", height: 600, width: 820, drive: { model, _ in await showHome(model) }),
        StageCase(name: "home-1180", height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-1180-dark", dark: true, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-1500", height: 940, width: 1500) { model, _ in await showHome(model) },
        StageCase(name: "home-1500-dark", dark: true, height: 940, width: 1500) { model, _ in await showHome(model) },
        StageCase(name: "home-bento", theme: Theme.bento.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-bento-dark", dark: true, theme: Theme.bento.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-graphite", theme: Theme.graphite.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-amber-glass", theme: Theme.amberGlass.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-amber-glass-dark", dark: true, theme: Theme.amberGlass.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-accent", accent: "#C2410C", height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-accent-dark", dark: true, accent: "#C2410C", height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-all-clear", height: 820) { model, _ in
            for row in model.homeNeed { model.markHandled(row.id) }
            // The Undo notes would cover the screen this picture is of.
            await showHome(model)
            try? await Task.sleep(for: .milliseconds(100))
            for toast in model.toasts { model.dropToast(toast.id) }
        },
        StageCase(name: "home-narrow", height: 900, width: 620) { model, _ in await showHome(model) },
        StageCase(name: "home-picture", height: 820) { model, _ in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-home-\(UUID().uuidString)")
            model.homePictures = HomePictureStore(folder: folder)
            if let source = makeTestHomePicture(in: FileManager.default.temporaryDirectory) { model.setHomePicture(from: source) }
            await showHome(model)
        },
        StageCase(name: "home-picture-dark", dark: true, height: 820) { model, _ in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-home-\(UUID().uuidString)")
            model.homePictures = HomePictureStore(folder: folder)
            if let source = makeTestHomePicture(in: FileManager.default.temporaryDirectory) { model.setHomePicture(from: source) }
            await showHome(model)
        },
        // Noir's Home lies on its own ground: plain, on a picture (drawn in greys with grain), and all clear.
        StageCase(name: "home-noir", theme: Theme.noir.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-noir-dark", dark: true, theme: Theme.noir.id, height: 820) { model, _ in await showHome(model) },
        StageCase(name: "home-noir-picture", theme: Theme.noir.id, height: 820) { model, _ in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-home-\(UUID().uuidString)")
            model.homePictures = HomePictureStore(folder: folder)
            if let source = makeTestHomePicture(in: FileManager.default.temporaryDirectory) { model.setHomePicture(from: source) }
            await showHome(model)
        },
        StageCase(name: "home-noir-picture-dark", dark: true, theme: Theme.noir.id, height: 820) { model, _ in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-home-\(UUID().uuidString)")
            model.homePictures = HomePictureStore(folder: folder)
            if let source = makeTestHomePicture(in: FileManager.default.temporaryDirectory) { model.setHomePicture(from: source) }
            await showHome(model)
        },
        StageCase(name: "home-noir-all-clear-dark", dark: true, theme: Theme.noir.id, height: 820) { model, _ in
            for row in model.homeNeed { model.markHandled(row.id) }
            await showHome(model)
            try? await Task.sleep(for: .milliseconds(100))
            for toast in model.toasts { model.dropToast(toast.id) }
        },
        // The Tasks screen: the robot arm's flow, its card, the Sort with AI preview, an outside card, the table, the board, narrow.
        StageCase(name: "tasks-tree") { model, _ in await showProject(model, 1) },
        StageCase(name: "tasks-tree-dark", dark: true) { model, _ in await showProject(model, 1) },
        StageCase(name: "tasks-tree-card") { model, _ in
            await showProject(model, 1)
            model.projects.openStep(4)
        },
        StageCase(name: "tasks-tree-sort") { model, _ in
            await showProject(model, 1)
            await model.projects.sortWithAI().value
        },
        // A proposal that changes links: the new one in accent, the one it takes away faded, nothing written until Apply.
        StageCase(name: "tasks-tree-sort-links", height: 900, width: 1870, liveOnly: true,
                  projects: { ProjectsModel(source: SampleProjects(now: snapshotNow), planner: RelinkingPlanner(), clock: { snapshotNow }) }) { model, _ in
            await showProject(model, 1)
            await model.projects.sortWithAI().value
        },
        StageCase(name: "tasks-tree-stub", width: 1550) { model, _ in await showProject(model, 4) },
        StageCase(name: "tasks-tree-fernhill") { model, _ in await showProject(model, 3) },
        StageCase(name: "tasks-tree-fernhill-dark", dark: true) { model, _ in await showProject(model, 3) },
        // Steps that share every link make one stage: six spreads, three shown with "3 more", then opened.
        StageCase(name: "tasks-tree-stage") { model, _ in await showProject(model, 8) },
        StageCase(name: "tasks-tree-stage-dark", dark: true) { model, _ in await showProject(model, 8) },
        StageCase(name: "tasks-tree-stage-open") { model, _ in
            await showProject(model, 8)
            model.projects.openStages = ["stage-481-482-483-484-485-486"]
        },
        // A real-sized project (Arm build: 16 steps over eight columns, long titles) at sheets of about 1000, 1180 and 1500
        // (windows of 1316, 1550 and 1870): nothing done, then under way (one done, one doing), then far along (six done).
        StageCase(name: "tasks-tree-arm-1000", height: 1000, width: 1316) { model, _ in await showProject(model, 7) },
        StageCase(name: "tasks-tree-arm-1000-dark", dark: true, height: 1000, width: 1316) { model, _ in await showProject(model, 7) },
        StageCase(name: "tasks-tree-arm-1180", height: 1000, width: 1550) { model, _ in await showProject(model, 7) },
        StageCase(name: "tasks-tree-arm-1180-dark", dark: true, height: 1000, width: 1550) { model, _ in await showProject(model, 7) },
        StageCase(name: "tasks-tree-arm-1500", height: 1000, width: 1870) { model, _ in await showProject(model, 7) },
        StageCase(name: "tasks-tree-arm-doing", height: 1000, width: 1316) { model, _ in await showArmUnderWay(model) },
        StageCase(name: "tasks-tree-arm-doing-dark", dark: true, height: 1000, width: 1316) { model, _ in await showArmUnderWay(model) },
        StageCase(name: "tasks-tree-arm-doing-1500", height: 1000, width: 1870) { model, _ in await showArmUnderWay(model) },
        StageCase(name: "tasks-tree-arm-far", height: 1000, width: 1550, liveOnly: true) { model, _ in await showArmFarAlong(model) },
        StageCase(name: "tasks-tree-arm-far-dark", dark: true, height: 1000, width: 1550, liveOnly: true) { model, _ in await showArmFarAlong(model) },
        StageCase(name: "tasks-tree-arm-far-1500", height: 1000, width: 1870, liveOnly: true) { model, _ in await showArmFarAlong(model) },
        // The same flows running top to bottom: rows are depth, wires leave a card's bottom for the next card's top.
        StageCase(name: "tasks-tree-vertical", height: 1000, width: 1550) { model, _ in await showArmUnderWay(model, .vertical) },
        StageCase(name: "tasks-tree-vertical-dark", dark: true, height: 1000, width: 1550) { model, _ in await showArmUnderWay(model, .vertical) },
        StageCase(name: "tasks-tree-vertical-1500", height: 1000, width: 1870) { model, _ in await showArmUnderWay(model, .vertical) },
        StageCase(name: "tasks-tree-vertical-far", height: 1000, width: 1550, liveOnly: true) { model, _ in await showArmFarAlong(model, .vertical) },
        StageCase(name: "tasks-tree-vertical-stage", height: 1000, width: 1550) { model, _ in
            await showProject(model, 8)
            model.projects.setDirection(.vertical)
        },
        StageCase(name: "tasks-tree-vertical-card", height: 1000, width: 1550) { model, _ in
            await showArmUnderWay(model, .vertical)
            model.projects.openStep(455)
        },
        StageCase(name: "tasks-tree-vertical-stub", width: 1550) { model, _ in
            await showProject(model, 4)
            model.projects.setDirection(.vertical)
        },
        StageCase(name: "tasks-tree-vertical-plus", height: 1000, width: 1550, liveOnly: true) { model, _ in
            await showArmUnderWay(model, .vertical)
            model.projects.beginAddAfter(454)
        },
        StageCase(name: "tasks-tree-vertical-drag-start", height: 1000, width: 1550, liveOnly: true) { model, _ in
            await showArmUnderWay(model, .vertical)
            model.projects.beginDrag(.step(454))
            model.projects.target(.top, true)
        },
        StageCase(name: "tasks-tree-vertical-narrow", width: 620, liveOnly: true) { model, _ in
            await showArmUnderWay(model, .vertical)
        },
        StageCase(name: "tasks-tree-vertical-sort-links", height: 900, width: 1550, liveOnly: true,
                  projects: { ProjectsModel(source: SampleProjects(now: snapshotNow), planner: RelinkingPlanner(), clock: { snapshotNow }) }) { model, _ in
            await showProject(model, 1)
            model.projects.setDirection(.vertical)
            await model.projects.sortWithAI().value
        },
        // The card of the step in progress (Done is its one action, Pause puts it back) and of a waiting one.
        StageCase(name: "tasks-tree-arm-card", height: 1000, width: 1316) { model, _ in
            await showArmUnderWay(model)
            model.projects.openStep(451)
        },
        StageCase(name: "tasks-tree-arm-card-waiting", height: 1000, width: 1550) { model, _ in
            await showArmUnderWay(model)
            model.projects.openStep(455)
        },
        // Names on the flow: a stage called Illustration, a card called Concept, a second stage with no name; the label being typed
        // on a stage and on a card; the step card with its Label and Due rows and the date card beside it, across and down.
        StageCase(name: "tasks-labels-flow", height: 1000, width: 2150) { model, _ in await showLabelledZine(model) },
        StageCase(name: "tasks-labels-flow-vertical", height: 1000, width: 1870) { model, _ in await showLabelledZine(model, .vertical) },
        StageCase(name: "tasks-labels-flow-graphite", theme: "graphite", height: 1000, width: 2150) { model, _ in await showLabelledZine(model) },
        StageCase(name: "tasks-labels-edit-stage", height: 1000, width: 2150) { model, _ in
            await showLabelledZine(model)
            model.projects.editingLabelCardID = "stage-481-482-483-484-485-486"
        },
        StageCase(name: "tasks-labels-edit-card", height: 1000, width: 2150) { model, _ in
            await showLabelledZine(model)
            model.projects.editingLabelCardID = "step-480"
        },
        StageCase(name: "tasks-labels-edit-new", height: 1000, width: 2150) { model, _ in
            await showLabelledZine(model)
            model.projects.editingLabelCardID = "step-487"
        },
        StageCase(name: "tasks-labels-card", height: 1000, width: 2150) { model, _ in
            await showLabelledZine(model)
            model.projects.openStep(480)
        },
        StageCase(name: "tasks-due-card", height: 1000, width: 1870) { model, _ in
            await showLabelledZine(model)
            model.projects.openStep(488)
        },
        StageCase(name: "tasks-due-picker", height: 1000, width: 1870) { model, _ in
            await showLabelledZine(model)
            model.projects.pickDate(for: 488)
        },
        StageCase(name: "tasks-due-picker-vertical", height: 1000, width: 1870) { model, _ in
            await showLabelledZine(model, .vertical)
            model.projects.pickDate(for: 488)
        },
        StageCase(name: "tasks-due-picker-graphite", theme: "graphite", height: 1000, width: 1870) { model, _ in
            await showLabelledZine(model)
            model.projects.pickDate(for: 487)
        },
        // The plus by a step, open: a line beside it for a new step after it. And a step being dragged onto another: the drop
        // target lit, "After <that step>" under it; then onto the first column. Hover and a real drag can't be captured, so
        // they are staged in the model.
        StageCase(name: "tasks-tree-plus", height: 1000, width: 1316, liveOnly: true) { model, _ in
            await showArmUnderWay(model)
            model.projects.beginAddAfter(454)
        },
        StageCase(name: "tasks-tree-drag", height: 1000, width: 1316, liveOnly: true) { model, _ in
            await showArmUnderWay(model)
            model.projects.beginDrag(.step(459))
            model.projects.target(.step(454), true)
        },
        StageCase(name: "tasks-tree-drag-refused", height: 1000, width: 1316, liveOnly: true) { model, _ in
            await showArmUnderWay(model)
            model.projects.beginDrag(.step(454))
            model.projects.target(.step(455), true)
        },
        StageCase(name: "tasks-tree-drag-start", height: 1000, width: 1316, liveOnly: true) { model, _ in
            await showArmUnderWay(model)
            model.projects.beginDrag(.step(454))
            model.projects.target(.top, true)
        },
        // Panes dragged to stored widths, with the handle hints drawn.
        StageCase(name: "resize-mail-1000", width: 1000, liveOnly: true, paneWidths: [.mailList: 520]) { model, _ in model.open(maren) },
        StageCase(name: "resize-mail-1000-narrowed", width: 1000, liveOnly: true, paneWidths: [.mailList: 340]) { model, _ in model.open(maren) },
        StageCase(name: "resize-wide-1500", width: 1500, liveOnly: true, paneWidths: [.mailListWide: 520, .todayStrip: 330]) { model, _ in model.open(maren) },
        StageCase(name: "resize-wide-1500-strip-wide", width: 1500, liveOnly: true, paneWidths: [.mailListWide: 330, .todayStrip: 420]) { model, _ in model.open(maren) },
        StageCase(name: "resize-calendar-1500", width: 1500, liveOnly: true, paneWidths: [.calendarColumn: 440]) { model, _ in model.show(.calendar) },
        StageCase(name: "resize-tasks-1316", height: 1000, width: 1316, liveOnly: true, paneWidths: [.projects: 460]) { model, _ in await showProject(model, 1) },
        StageCase(name: "tasks-table") { model, _ in
            await showProject(model, 1)
            model.projects.screen = .table
        },
        StageCase(name: "tasks-board", dark: true) { model, _ in
            await showProject(model, 1)
            model.projects.screen = .board
        },
        StageCase(name: "tasks-narrow", width: 620) { model, _ in await showProject(model, 1) },
        StageCase(name: "tasks-tree-card-dark", dark: true) { model, _ in
            await showProject(model, 1)
            model.projects.openStep(4)
        },
        StageCase(name: "tasks-table-dark", dark: true) { model, _ in
            await showProject(model, 1)
            model.projects.screen = .table
        },
        StageCase(name: "tasks-board-light") { model, _ in
            await showProject(model, 1)
            model.projects.screen = .board
        },
        // Sheets draw only in a real window.
        StageCase(name: "tasks-sheet-new", liveOnly: true) { model, _ in
            await showProject(model, 1)
            model.projects.openSheet(.new)
        },
        StageCase(name: "tasks-sheet-plan", liveOnly: true) { model, _ in
            await showProject(model, 1)
            await model.projects.planSteps(name: "Tidepool game", goal: "A small tide-pool explorer for phones").value
            model.projects.sheet = .new
        },
        StageCase(name: "tasks-sheet-plan-dark", dark: true, liveOnly: true) { model, _ in
            await showProject(model, 1)
            await model.projects.planSteps(name: "Tidepool game", goal: "A small tide-pool explorer for phones").value
            model.projects.sheet = .new
        },
        // Without Woozy Todo's engine: the task database shared with the to-do bar, empty on first use, then with a project made through it.
        StageCase(name: "tasks-local-empty", projects: { await localProjectsModel(seeded: false) }) { model, _ in
            model.show(.tasks)
            await model.projects.refresh()
        },
        StageCase(name: "tasks-local-empty-narrow", width: 620, projects: { await localProjectsModel(seeded: false) }) { model, _ in
            model.show(.tasks)
            await model.projects.refresh()
        },
        // A narrow window hides the projects column: New project still opens its sheet.
        StageCase(name: "tasks-local-empty-narrow-new", width: 620, liveOnly: true, projects: { await localProjectsModel(seeded: false) }) { model, _ in
            model.show(.tasks)
            await model.projects.refresh()
            model.projects.openSheet(.new)
        },
        StageCase(name: "tasks-local", projects: { await localProjectsModel(seeded: true) }) { model, _ in
            model.show(.tasks)
            await model.projects.refresh()
            await model.projects.select(1).value
        },
        StageCase(name: "tasks-sheet-edit", liveOnly: true) { model, _ in
            await showProject(model, 1)
            model.projects.openSheet(.edit(id: 1))
        },
    ]
    // Invitation cards and the calendar card's answers (InviteStages.swift), and quick add with the series questions.
    return cases + inviteStageCases() + calendarQuickStageCases() + scheduledStageCases() + themedCases(cases)
}

/// The Tasks screen on the shared task database, made new in a temporary folder each time (never the app's own folder or the
/// real database). Seeded, it holds a small Robot arm made through the store itself, and one task in no project.
@MainActor
func localProjectsModel(seeded: Bool) async -> ProjectsModel {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-stills-tasks-\(UUID().uuidString)", isDirectory: true)
    let store = DatabaseProjects(database: folder.appendingPathComponent("woozy.db"), home: folder, mayCreate: true)
    if seeded {
        _ = try? await store.createProject(name: "Robot arm", icon: "cpu", color: ProjectPalette.hex(0), fromTask: nil)
        let pick = try? await store.addStep(projectID: 1, title: "Pick the servos", after: [], idea: false)
        let order = try? await store.addStep(projectID: 1, title: "Order parts", after: [pick?.id ?? 0], idea: false)
        let print = try? await store.addStep(projectID: 1, title: "Print the base and shoulder", after: [order?.id ?? 0], idea: false)
        let ik = try? await store.addStep(projectID: 1, title: "Write the inverse kinematics", after: [pick?.id ?? 0], idea: false)
        let reach = try? await store.addStep(projectID: 1, title: "First reach test", after: [], idea: false)
        _ = try? await store.addDependency(task: reach?.id ?? 0, after: print?.id ?? 0)
        _ = try? await store.addDependency(task: reach?.id ?? 0, after: ik?.id ?? 0)
        _ = try? await store.setStatus(task: pick?.id ?? 0, status: .done)
        _ = try? await store.setStatus(task: order?.id ?? 0, status: .inProgress)
        _ = try? await store.addStep(projectID: 1, title: "Mount a camera", after: [], idea: true)
        _ = try? await store.add(title: "Water the plants")
    }
    return ProjectsModel(source: store, planner: SampleProjectPlanner(), clock: { snapshotNow })
}

/// Brings the Tasks screen forward on one project, read in full.
@MainActor
private func showHome(_ model: AppModel) async {
    model.showsHome = true
    model.show(.home)
    await model.projects.refresh()
}

/// A throwaway abstract picture for the Home picture stills: a bright sky-to-peach gradient with two soft light patches,
/// drawn here so nothing is downloaded. Bright on purpose, so the veil has to work.
func makeTestHomePicture(in folder: URL) -> URL? {
    let width = 1600, height = 1000
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    let colours = [CGColor(srgbRed: 0.55, green: 0.75, blue: 0.95, alpha: 1), CGColor(srgbRed: 0.98, green: 0.82, blue: 0.70, alpha: 1)] as CFArray
    if let gradient = CGGradient(colorsSpace: space, colors: colours, locations: [0, 1]) {
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
    }
    for (x, y, r, c) in [(400.0, 700.0, 380.0, CGColor(srgbRed: 1, green: 1, blue: 0.92, alpha: 0.85)),
                         (1250.0, 300.0, 300.0, CGColor(srgbRed: 0.95, green: 0.55, blue: 0.65, alpha: 0.8))] {
        let glow = [c, c.copy(alpha: 0)!] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: glow, locations: [0, 1]) {
            context.drawRadialGradient(gradient, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
        }
    }
    guard let image = context.makeImage() else { return nil }
    let url = folder.appendingPathComponent("woozy-test-home-picture.png")
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil else { return nil }
    return url
}

@MainActor
private func showProject(_ model: AppModel, _ id: Int) async {
    model.show(.tasks)
    await model.projects.refresh()
    await model.projects.select(id).value
}

/// The zine project with names on its flow: its six spreads (one stage) called Illustration, the first card Concept, and a
/// second stage (two steps after the printing) left unnamed.
@MainActor
private func showLabelledZine(_ model: AppModel, _ direction: FlowAxis = .horizontal) async {
    await showProject(model, 8)
    model.projects.setDirection(direction)
    for title in ["Make the price signs", "Pack the cash tin"] {
        await model.projects.addAfter(487, title: title).value
        if let id = model.projects.detail?.steps.first(where: { $0.title == title })?.id {
            await model.projects.addDependency(task: 488, after: id).value
        }
    }
    model.projects.setLabel("Illustration", forStep: 481)
    model.projects.setLabel("Concept", forStep: 480)
    for toast in model.toasts { model.dropToast(toast.id) }
}

/// Arm build as it stands a little way in: the test piece done and the follower arm parts printing.
@MainActor
private func showArmUnderWay(_ model: AppModel, _ direction: FlowAxis = .horizontal) async {
    await showProject(model, 7)
    model.projects.setDirection(direction)
    await model.projects.setStatus(task: 450, .done).value
    await model.projects.setStatus(task: 451, .inProgress).value
    for toast in model.toasts { model.dropToast(toast.id) }
}

/// For the Sort with AI picture only: on the robot arm it proposes that the cup test wait on the inverse kinematics directly,
/// not through the first reach test.
private struct RelinkingPlanner: ProjectPlanning {
    var isAvailable: Bool { true }

    func proposeOrder(project: ProjectDetail) async throws -> PlanProposal {
        PlanProposal(add: [StepLink(task: 10, after: 5)], remove: [StepLink(task: 7, after: 5)], order: [],
                     reason: "The reach test only needs the servos calibrated; the kinematics matter once it picks up the cup.")
    }

    func proposeSteps(name: String, goal: String) async throws -> [ProposedStep] { [] }
}

/// Arm build far along: the parts printed and ordered, the follower servos set, and the follower arm being assembled.
@MainActor
private func showArmFarAlong(_ model: AppModel, _ direction: FlowAxis = .horizontal) async {
    await showProject(model, 7)
    model.projects.setDirection(direction)
    for id in [450, 451, 452, 453, 454, 455] { await model.projects.setStatus(task: id, .done).value }
    await model.projects.setStatus(task: 456, .inProgress).value
    for toast in model.toasts { model.dropToast(toast.id) }
    // Opened afresh, as it would be on coming back to it: the flow opens scrolled to the step in progress.
    await model.projects.select(1).value
    try? await Task.sleep(for: .milliseconds(200))
    await model.projects.select(7).value
}

/// Two made-up files for the compose stills: a small invoice and a print file big enough to bring up the size warning. The big
/// one is sparse, so it takes no room on disk.
@MainActor
func stillFiles() -> [URL] {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-stills", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let small = folder.appendingPathComponent("Invoice 0152.pdf")
    let big = folder.appendingPathComponent("Fernhill print files.zip")
    if !FileManager.default.fileExists(atPath: small.path) { try? Data(SampleMailService.samplePDF.utf8).write(to: small) }
    if !FileManager.default.fileExists(atPath: big.path) {
        FileManager.default.createFile(atPath: big.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: big) { try? handle.truncate(atOffset: 21_400_000); try? handle.close() }
    }
    return [small, big]
}

@MainActor
func runSnapshots(to directory: URL) async -> Int32 {
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
        FileHandle.standardError.write(Data("could not make \(directory.path): \(error.localizedDescription)\n".utf8))
        return 1
    }
    let cases = stageCases().filter { !$0.liveOnly }

    let only = ProcessInfo.processInfo.environment["WOOZY_MAIL_SNAPSHOT_ONLY"]
    for test in cases where stageCaseMatches(test.name, only) {
        let service = SampleMailService(scenario: test.scenario, now: snapshotNow, draftDelay: .zero, accountErrors: test.errors)
        let model = AppModel(service: service, calendar: CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow }),
                             tasks: TasksModel(source: SampleTaskList(now: snapshotNow), clock: { snapshotNow }),
                             projects: await test.projects?() ?? ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow }), clock: { snapshotNow })
        await model.calendar.refresh()
        await model.tasks.refresh()
        // Each case says when a draft is written, so the empty reply pane can still be shown.
        model.autoDraft = false
        ClockWords.style = .twelveHour
        model.setTheme(stageTheme(test))
        model.setAccent(test.accent ?? ProcessInfo.processInfo.environment["WOOZY_MAIL_ACCENT"])
        // `WOOZY_MAIL_LOOK=serif,larger,square,dark`: every screen wearing Settings' Look choices, by their kept names.
        model.preferences.wearLook(ProcessInfo.processInfo.environment["WOOZY_MAIL_LOOK"])
        model.apply(service.current)
        await test.drive(model, service)
        if !test.keepsSnapshot { model.apply(service.current) }
        let url = directory.appendingPathComponent("\(test.name).png")
        guard render(model, dark: test.dark, contrast: test.contrast, width: test.width, height: test.height, to: url) else {
            FileHandle.standardError.write(Data("snapshot failed: \(test.name)\n".utf8))
            return 1
        }
    }
    print("wrote \(cases.count) snapshots to \(directory.path)")
    return 0
}

@MainActor
private func render(_ model: AppModel, dark: Bool, contrast: Bool, width: CGFloat, height: CGFloat?, to url: URL) -> Bool {
    let view = RootView(model: model, snapshotWidth: width)
        .frame(width: width, height: height ?? 860, alignment: .top)
        .environment(\.isSnapshot, true)
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.forceIncreaseContrast, contrast)
        // A still has no time to animate in: an animation left running keeps ImageRenderer from ever settling.
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return false }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
    do {
        try data.write(to: url)
        return true
    } catch {
        return false
    }
}
