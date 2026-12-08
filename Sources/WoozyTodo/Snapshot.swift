// Headless --snapshot renderer: draws any named panel or pill state with ImageRenderer, in light or dark and in any registered theme (--theme <id>), for review. Can't prove interaction.
import AppKit
import SwiftUI
import WoozyTodoCore

struct SnapshotOptions {
    var path: String
    var state: String?
    var dark = false
    var sample = false
    /// A theme id. Nil draws the default theme.
    var theme: String?
    /// Draws the Settings window's content instead of a panel state.
    var settings = false
    /// "small", "standard" or "large".
    var textSize: String?
    /// Seconds: the moment animated scenery and completion effects are drawn at (`--time 0.35`). Nil is the case's own (0 for scenery).
    var time: Double?

    static func parse(_ args: [String]) -> SnapshotOptions? {
        guard let index = args.firstIndex(of: "--snapshot"), args.indices.contains(index + 1) else { return nil }
        var options = SnapshotOptions(path: args[index + 1])
        options.dark = args.contains("--dark")
        options.sample = args.contains("--sample")
        if let stateIndex = args.firstIndex(of: "--state"), args.indices.contains(stateIndex + 1) { options.state = args[stateIndex + 1] }
        options.settings = args.contains("--settings")
        if let sizeIndex = args.firstIndex(of: "--text-size"), args.indices.contains(sizeIndex + 1) { options.textSize = args[sizeIndex + 1] }
        if let themeIndex = args.firstIndex(of: "--theme"), args.indices.contains(themeIndex + 1) { options.theme = args[themeIndex + 1] }
        if let timeIndex = args.firstIndex(of: "--time"), args.indices.contains(timeIndex + 1) { options.time = Double(args[timeIndex + 1]) }
        return options
    }
}

private struct SnapshotRoot: View {
    let model: PanelModel
    let dark: Bool
    let theme: Theme
    var increaseContrast = false
    /// The still's moment, for animated scenery and effects.
    var time: Double = 0

    var body: some View {
        Group {
            if model.form == .panel {
                VStack(spacing: 0) {
                    // With the field under the heading (step 5), the heading and field come first.
                    if model.captureAtTop {
                        CaptureStack(model: model)
                        PanelBody(model: model)
                    } else {
                        PanelBody(model: model)
                        CaptureBlock(model: model)
                    }
                }
                .frame(width: StageGeometry.panelWidth)
                // Animated layers and effects are drawn still, at a fixed moment, so every render of a case is the same.
                // The panel's own coordinates stand in for the surface's here: a still has no stage.
                .overlay(alignment: .topLeading) { RowDragLayer(model: model) }
                .background(SurfaceBackground(form: .panel, isKey: model.isKey, radius: theme.shape.panelRadius))
            } else {
                SnapshotPill(model: model)
            }
        }
        .padding(28)
        .background {
            // Glass needs something behind it to be glass over: a wallpaper-like backdrop. Every other theme sits on plain grey.
            if theme.surface.kind == .liquidGlass {
                GlassBackdrop(dark: theme.appearance.isDark(system: dark))
            } else {
                dark ? Color(white: 0.12) : Color(white: 0.82)
            }
        }
        .environment(\.isSnapshot, true)
        .environment(\.ambient, AmbientState(running: false, stillTime: time, effects: true))
        .environment(\.colorScheme, dark ? .dark : .light)
        .themed(theme, dark: dark, increaseContrast: increaseContrast)
    }
}

/// Fake tasks for --sample, covering long titles and every why-line source.
private enum SampleData {
    static func task(_ id: Int64, _ title: String, section: String = "today", priority: String = "medium", due: String? = nil, dueTime: String? = nil,
                     status: String = "todo", project: String? = nil, context: String? = nil, sender: String? = nil, url: String? = nil,
                     blocked: String? = nil, description: String? = nil, recurring: String? = nil, started: Date? = nil, parent: Int64? = nil) -> TodoTask {
        TodoTask(id: id, title: title, section: section, status: status, priority: priority, dueDate: due, dueTime: dueTime, blockedReason: blocked,
                 projectName: project, context: context, taskDescription: description, originSender: sender, originURL: url.flatMap(URL.init(string:)),
                 recurring: recurring, startedAt: started, parentID: parent)
    }

    static func day(_ offset: Int, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = TodoDatabase.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func todayRows(now: Date) -> [TodoTask] {
        [task(11, "Send Acme the final logo files and the invoice for the rebrand", priority: "high", due: day(1, now: now), sender: "Email from Alex Example", url: "https://mail.google.com/mail/u/0/#inbox/abc"),
         task(12, "Plan Kelp November posts", due: day(4, now: now), status: "in_progress", project: "Kelp Skincare"),
         task(13, "Book the venue", context: "woozy-todo")]
    }

    static func later() -> [TodoTask] {
        [task(21, "Build the first warm-outreach list and referral offer", section: "this_week", priority: "high", project: "Tidepool"),
         task(22, "Document Robot arm capabilities, competition, and IP constraints", section: "this_week", project: "General"),
         task(23, "Restore the authenticated Moodle pull", section: "upcoming")]
    }

    static func waiting() -> [TodoTask] {
        [task(31, "Invoice Acme final $2500 after delivery acceptance", section: "upcoming", blocked: "Blocked until Jordan accepts the final Acme launch and handoff milestone."),
         task(32, "Watch for Maren Whitfield work-introduction email", section: "upcoming", blocked: "Waiting for Maren Whitfield to send the promised work introduction by email.")]
    }

    static func questions() -> [Suggestion] {
        [Suggestion(id: 61, title: "Did the ARTS2301 A2 upload on 1 Nov?", origin: "Your list proposal", isMaybe: false, priority: 70,
                    reason: "Was due Sun 1 Nov, 11:55 pm. Final PDF was ready about 22:37; no receipt seen.", isQuestion: true),
         Suggestion(id: 62, title: "Is the Tidepool trailer still yours, or Kofi and Marek's?", origin: "Your list proposal", isMaybe: true, priority: 60,
                    reason: "You ticked #387 done on 3 Nov. Waystone repos last committed 4 Sep.", isQuestion: true)]
    }

    static func suggestions() -> [Suggestion] {
        [Suggestion(id: 41, title: "Reply to Alex about the logo sign-off", origin: "Email from Alex Example", isMaybe: false, priority: 80,
                    reason: "Can you confirm the final logo by Friday?", url: URL(string: "https://mail.google.com/mail/u/0/#inbox/x"),
                    occurredAt: Date().addingTimeInterval(-26 * 24 * 3600)),
         Suggestion(id: 42, title: "Look at the Tidepool map feedback", origin: "Claude chat", isMaybe: true, priority: 40, reason: "Worth revisiting the second lobby.")]
    }
}

private struct SnapshotCase {
    var snapshot = PanelSnapshot()
    var plan: SamplePlan.Options?
    /// A plan read from the real file, for the no-state render.
    var readout: PlanReadout?
    var absent: AbsentReason = .noFile
    var form: SurfaceForm = .panel
    var isKey = false
    /// Nil runs the fit rule, as a real open does: the list on show when all of it fits.
    var moreOpen: Bool?
    /// The row the pointer is on, and the row the keyboard is on.
    var hovered: RowID?
    var cursor: RowID?
    var increaseContrast = false
    /// State only a click makes, such as a row that has just been ticked.
    var seed: (@MainActor (PanelModel) -> Void)?
    var confirmation: PillConfirmation?
    var load: PillLoadState = .loaded
    var draft = ""
    /// A clock of its own, for states that depend on the hour.
    var now: Date?
    /// When the Mac last woke, as the pill sees it. Nil is unknown, and then nothing is live.
    var liveFloor: Date?
    var recentCompletion: RecentCompletion?
    /// A change the merge can't make from a snapshot, such as a Today row that is a deadline.
    var editContent: ((inout PanelContent) -> Void)?
    /// The moment a still catches animation at, unless `--time` says otherwise.
    var time: Double = 0
}

@MainActor
private func snapshotCases(now: Date) -> [String: SnapshotCase] {
    let rows = SampleData.todayRows(now: now)
    let later = SampleData.later()
    let full = PanelSnapshot(today: rows, doneToday: 1, waiting: SampleData.waiting(), later: later,
                             suggestions: SampleData.suggestions(), openTaskIDs: Set(rows.map(\.id) + later.map(\.id) + [31, 32]))
    let oneRow = PanelSnapshot(today: Array(rows.prefix(1)), later: later, openTaskIDs: Set([11, 21, 22, 23]))
    var cases: [String: SnapshotCase] = [:]
    func options(_ build: (inout SamplePlan.Options) -> Void) -> SamplePlan.Options {
        var value = SamplePlan.Options()
        value.pickTaskIDs = []
        build(&value)
        return value
    }

    // Panel: Next up table.
    cases["panel-free-now"] = SnapshotCase(snapshot: full, plan: options { _ in })
    cases["panel-in-event"] = SnapshotCase(snapshot: full, plan: options { $0.inEvent = true })
    cases["panel-next-outside-hours"] = SnapshotCase(snapshot: full, plan: options { $0.freeNow = false })
    cases["panel-calendar-stale"] = SnapshotCase(snapshot: full, plan: options { $0.calendarStale = true })
    // A Mac without the calendar tool: the engine says so, and the panel stays calm.
    var unconnected = try! Plan.decode(SamplePlan.json(now: now, options { $0.calendarKnown = false }))
    unconnected.notConnectedSources = ["calendar", "github", "intake"]
    unconnected.sources["calendar"] = PlanSourceStatus(notConnected: true)
    cases["panel-not-connected"] = SnapshotCase(snapshot: full, readout: .live(unconnected))
    cases["pill-not-connected"] = SnapshotCase(snapshot: full, readout: .live(unconnected), form: .pill)
    cases["panel-calendar-unknown"] = SnapshotCase(snapshot: full, plan: options { $0.calendarKnown = false; $0.unverifiedCalendars = ["Personal Events"] })
    cases["panel-no-plan"] = SnapshotCase(snapshot: full)
    cases["panel-plan-aged"] = SnapshotCase(snapshot: full, plan: options { $0.ageMinutes = 40 })
    cases["panel-plan-dead"] = SnapshotCase(snapshot: full, plan: options { $0.ageMinutes = 400 })
    cases["panel-plan-unreadable"] = SnapshotCase(snapshot: oneRow, absent: .unreadable)
    cases["panel-plan-newer"] = SnapshotCase(snapshot: oneRow, absent: .newerSchema)
    cases["panel-intake-unknown"] = SnapshotCase(snapshot: oneRow, plan: options { $0.intakeMissing = true })
    cases["panel-stale-notes"] = SnapshotCase(snapshot: oneRow, plan: options { $0.ageMinutes = 40; $0.intakeJSON = #"{"last_run":"2026-11-04T03:00:00+11:00","last_ok":null,"ok":false,"message":"Chat and email suggestions are paused: Claude login expired","fix":"Run claude auth login","moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"# })
    cases["panel-to-decide"] = SnapshotCase(snapshot: { var value = full; value.suggestions = SampleData.questions(); return value }())
    cases["panel-picks-actions"] = SnapshotCase(snapshot: oneRow, plan: options { $0.pickTaskIDs = [21, 22] })

    // Attention, rows.
    // All-day rows: no invented times.
    cases["panel-all-day-also-on"] = SnapshotCase(snapshot: full, plan: options { $0.allDayAlsoOn = true })
    cases["panel-all-day-now"] = SnapshotCase(snapshot: full, plan: options { $0.allDayNow = true })
    cases["pill-all-day-now"] = SnapshotCase(snapshot: full, plan: options { $0.allDayNow = true }, form: .pill)

    // Live pill: the ring for the day, and the dot and timer while the top task is being worked on.
    let working = TodoTask(id: 12, title: "Plan Kelp November posts", section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-24 * 60))
    let workingDay = PanelSnapshot(today: [working] + Array(rows.dropFirst(2)), doneToday: 3, later: later, openTaskIDs: Set([12, 13] + later.map(\.id)))
    cases["pill-working"] = SnapshotCase(snapshot: workingDay, plan: options { $0.freeNow = true }, form: .pill, liveFloor: .distantPast)
    cases["pill-progress"] = SnapshotCase(snapshot: { var value = workingDay; value.today = Array(rows.suffix(2)); return value }(), plan: options { _ in }, form: .pill)

    // Intake, in the footer.
    cases["panel-intake-paused"] = SnapshotCase(snapshot: oneRow, plan: options {
        $0.intakeJSON = #"{"last_run":"2026-11-04T03:00:00+11:00","last_ok":null,"ok":false,"message":"Chat and email suggestions are paused: Claude login expired","fix":"Run claude auth login","moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"#
    })
    cases["panel-intake-never"] = SnapshotCase(snapshot: oneRow, plan: options { $0.intakeJSON = #"{"last_run":null,"last_ok":null}"# })
    cases["pill-intake-stale"] = SnapshotCase(snapshot: oneRow, plan: options {
        $0.intakeJSON = #"{"last_run":"2026-11-01T03:00:00+11:00","last_ok":"2026-11-01T03:00:00+11:00","ok":true}"#
    }, form: .pill)
    cases["pill-intake-never"] = SnapshotCase(snapshot: oneRow, plan: options { $0.intakeJSON = #"{"last_run":null,"last_ok":null}"# }, form: .pill)

    // Issues come from the plan, and with no plan there are none.
    cases["panel-issues"] = SnapshotCase(snapshot: PanelSnapshot(today: rows), plan: options { $0.issueTitles = ["Fix spawn on the second lobby", "Bake the map"] }, moreOpen: true)
    cases["panel-questions"] = SnapshotCase(snapshot: { var value = full; value.suggestions = SampleData.questions(); return value }(), moreOpen: true)
    cases["panel-deadlines-due"] = SnapshotCase(snapshot: { var value = full; value.dueSoon = [SampleData.task(51, "Overdue tax form", section: "this_week", due: SampleData.day(-2, now: now))]; return value }(),
                                                plan: options { $0.overdueDeadlineDays = [2, 40] }, moreOpen: true)
    cases["panel-long-titles"] = SnapshotCase(snapshot: PanelSnapshot(today: [
        SampleData.task(408, "Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov", priority: "high", due: SampleData.day(1, now: now), description: "Clashes with Thu's test if not excused. The test is probably in Thu's tutorial."),
        SampleData.task(409, "Print the open-roof tower for the DSGN2401 robot arm (about 1h06)", priority: "high", due: SampleData.day(1, now: now), description: "SD card wasn't in, so the gcode isn't copied. Test probably Thu tutorial."),
        SampleData.task(411, "Release the DSGN2401 wheel 5 times from its self-start spot and time each run", priority: "high", due: SampleData.day(1, now: now), description: "A 5-minute test decides if it needs a spring. Test probably Thu.")],
        later: later, openTaskIDs: Set([408, 409, 411] + later.map(\.id))), plan: options { _ in })
    cases["panel-long-titles-list"] = SnapshotCase(snapshot: PanelSnapshot(today: [
        SampleData.task(408, "Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov", priority: "high", due: SampleData.day(1, now: now), description: "Clashes with Thu's test if not excused."),
        SampleData.task(409, "Print the open-roof tower for the DSGN2401 robot arm (about 1h06)", priority: "high", due: SampleData.day(1, now: now), description: "SD card wasn't in, so the gcode isn't copied.")],
        later: later, openTaskIDs: Set([408, 409] + later.map(\.id))), plan: options { _ in }, moreOpen: true)

    cases["panel-attention"] = SnapshotCase(snapshot: full, plan: options { $0.missedTaskID = 11; $0.conflictTaskID = 12 })
    cases["panel-confirmations"] = SnapshotCase(snapshot: full, plan: options { $0.confirmationSummaries = ["Mark task #12 \"Plan Kelp November posts\" as done. Agent's note: the owner said in chat he sent it.", "Move \"Studio\" to Thu 5 Nov 10:00."] })
    cases["pill-confirmation-waiting"] = SnapshotCase(snapshot: PanelSnapshot(), plan: options { $0.confirmationSummaries = ["Mark task #12 as done."] }, form: .pill)
    cases["panel-looks-done"] = SnapshotCase(snapshot: full, plan: options { $0.looksDoneTaskID = 12 })
    // A long Today: twelve long-titled tasks, all shown, the panel's content scrolling inside its height.
    let longTitles = ["Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov", "Print the open-roof tower for the DSGN2401 robot arm (about 1h06)",
                      "Release the DSGN2401 wheel 5 times from its self-start spot and time each run", "Email the MKTG1100 tutor about the group presentation slot on Thursday afternoon",
                      "Write up the Kelp Skincare November content calendar and send it to Nadia for sign-off", "Redraw the Fernhill Early Learning logo lockup for the printed signage proofs",
                      "Book the venue for the Tidepool playtest and confirm headcount with Kofi and Marek", "Read chapter 7 of the Design Thinking text and summarise the three frameworks",
                      "Renew the domain for the Drift surfboard site before the registrar locks it", "Pay the studio invoice and file the receipt in the Uni reimbursements folder",
                      "Clean up the Tidepool lobby spawn script and push the fix to the test place", "Reply to Alex about the final logo sign-off and attach the exported files"]
    let longRows = longTitles.enumerated().map { SampleData.task(Int64(500 + $0.offset), $0.element, priority: "medium") }
    cases["panel-12-tasks"] = SnapshotCase(snapshot: PanelSnapshot(today: longRows, later: later, openTaskIDs: Set(longRows.map(\.id) + later.map(\.id))), plan: options { _ in })
    cases["panel-key-empty"] = SnapshotCase(snapshot: full, isKey: true)
    cases["panel-key-text"] = SnapshotCase(snapshot: full, isKey: true, draft: "Book the venue for Thursday")

    // Secondary rows open.
    var withDue = full
    withDue.dueSoon = [SampleData.task(51, "Overdue tax form", section: "this_week", due: SampleData.day(-2, now: now)),
                       SampleData.task(52, "MKTG1100 essay", section: "upcoming", due: SampleData.day(3, now: now))]
    cases["panel-due-soon"] = SnapshotCase(snapshot: withDue, moreOpen: true)
    cases["panel-to-confirm"] = SnapshotCase(snapshot: full, plan: options { $0.overdueDeadlineDays = [89, 40, 20]; $0.missedTaskID = 11 }, moreOpen: true)
    cases["panel-to-confirm-closed"] = SnapshotCase(snapshot: full, plan: options { $0.overdueDeadlineDays = [89, 40, 20] })
    cases["panel-alerts"] = SnapshotCase(snapshot: full, plan: options { $0.missedTaskID = 11; $0.doubleBookedToday = true; $0.freeWeekHours = 4 })
    cases["panel-due-time"] = SnapshotCase(snapshot: { var value = full; value.dueSoon = [
        SampleData.task(53, "Pay the registration fee", section: "this_week", due: SampleData.day(0, now: now), dueTime: "00:01"),
        SampleData.task(54, "Hand in the studio boards", section: "upcoming", due: SampleData.day(0, now: now), dueTime: "23:59", project: "BLDG1012"),
        SampleData.task(55, "Very overdue tax form that should have gone", section: "upcoming", due: SampleData.day(-40, now: now))]; return value }(), moreOpen: true)
    cases["panel-list-chip"] = SnapshotCase(snapshot: full, moreOpen: true)
    cases["panel-clock-ahead"] = SnapshotCase(snapshot: full, plan: options { $0.ageMinutes = -5 })
    cases["panel-unloaded"] = SnapshotCase(load: .loading)
    cases["panel-unreadable"] = SnapshotCase(load: .unreadable)
    cases["panel-chats"] = SnapshotCase(snapshot: full, moreOpen: true)
    cases["panel-waiting"] = SnapshotCase(snapshot: full, moreOpen: true)
    cases["panel-later"] = SnapshotCase(snapshot: full, moreOpen: true)
    cases["panel-later-empty"] = SnapshotCase(snapshot: PanelSnapshot(today: rows), moreOpen: true)

    // The cases a tired person actually meets.
    cases["panel-one-task"] = SnapshotCase(snapshot: PanelSnapshot(today: Array(rows.suffix(1))), plan: options { _ in })
    cases["panel-more-open"] = SnapshotCase(snapshot: { var value = full; value.dueSoon = [SampleData.task(52, "MKTG1100 essay", section: "upcoming", due: SampleData.day(3, now: now))]; return value }(),
                                            plan: options { $0.overdueDeadlineDays = [40]; $0.missedTaskID = 11; $0.issueTitles = ["Fix spawn on the second lobby"]; $0.intakeJSON = #"{"last_run":"2026-11-04T03:00:00+11:00","last_ok":null,"ok":false,"message":"Chat and email suggestions are paused: Claude login expired","fix":"Run claude auth login","moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"# }, moreOpen: true)
    cases["empty-old-deadlines"] = SnapshotCase(snapshot: PanelSnapshot(), plan: options { $0.overdueDeadlineDays = [89, 40]; $0.intakeJSON = #"{"last_run":"2026-11-04T03:00:00+11:00","last_ok":"2026-11-04T03:00:00+11:00","ok":true,"moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"# })
    cases["empty-old-deadlines-open"] = SnapshotCase(snapshot: PanelSnapshot(), plan: options { $0.overdueDeadlineDays = [89, 40]; $0.intakeJSON = #"{"last_run":"2026-11-04T03:00:00+11:00","last_ok":"2026-11-04T03:00:00+11:00","ok":true,"moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"# }, moreOpen: true)
    cases["empty-key-text"] = SnapshotCase(snapshot: PanelSnapshot(), isKey: true, draft: "Book the venue for Thursday")

    // Empty states.
    cases["empty-picks"] = SnapshotCase(snapshot: PanelSnapshot(later: later, openTaskIDs: Set(later.map(\.id))), plan: options { $0.pickTaskIDs = [21, 22] })
    cases["empty-choose-later"] = SnapshotCase(snapshot: PanelSnapshot(later: later, openTaskIDs: Set(later.map(\.id))))
    cases["empty-nothing"] = SnapshotCase(snapshot: PanelSnapshot())
    var brandNew = PanelSnapshot()
    brandNew.isBrandNew = true
    cases["pill-welcome"] = SnapshotCase(snapshot: brandNew, form: .pill)
    // The first-run tutorial, one case per step, each on the list that step would really have.
    let firstTask = TodoTask(id: 1, title: "Buy milk", section: "today", status: "todo")
    let datedTask = TodoTask(id: 2, title: "Essay", section: "this_week", status: "todo", dueDate: SampleData.day(3, now: now))
    let oneTask = PanelSnapshot(today: [firstTask], openTaskIDs: [1])
    cases["tutorial-add"] = SnapshotCase(snapshot: brandNew, isKey: true, seed: { $0.tutorialForSnapshot(.running(.add)) })
    cases["tutorial-tick"] = SnapshotCase(snapshot: oneTask, seed: { $0.tutorialForSnapshot(.running(.tick)) })
    cases["tutorial-date"] = SnapshotCase(snapshot: PanelSnapshot(doneToday: 1), isKey: true,
                                          seed: { $0.tutorialForSnapshot(.running(.date)) }, draft: "essay fri")
    cases["tutorial-hide"] = SnapshotCase(snapshot: PanelSnapshot(doneToday: 1, later: [datedTask], openTaskIDs: [2]),
                                          seed: { $0.tutorialForSnapshot(.running(.hide)) })
    cases["empty-all-done"] = SnapshotCase(snapshot: PanelSnapshot(doneToday: 3, later: later))
    // The to-do bar inside Woozy Mail on a Mac with no engine: the first run, and a row under the pointer with no Start in Claude.
    let noEngine: @MainActor (PanelModel) -> Void = { $0.startsInClaude = false }
    cases["no-engine-first-run"] = SnapshotCase(snapshot: brandNew, absent: .noEngine, isKey: true,
                                                seed: { noEngine($0); $0.tutorialForSnapshot(.running(.add)) })
    cases["no-engine-pill-welcome"] = SnapshotCase(snapshot: brandNew, absent: .noEngine, form: .pill, seed: noEngine)
    cases["no-engine-row-hover"] = SnapshotCase(snapshot: PanelSnapshot(today: [firstTask, TodoTask(id: 3, title: "Call Kofi about the venue", section: "today", status: "todo")],
                                                                    openTaskIDs: [1, 3]),
                                                absent: .noEngine, hovered: .today(1), cursor: .today(1), seed: noEngine)
    cases["no-engine-list"] = SnapshotCase(snapshot: PanelSnapshot(today: [firstTask, TodoTask(id: 3, title: "Call Kofi about the venue", section: "today", status: "todo")],
                                                               later: [datedTask], openTaskIDs: [1, 2, 3]),
                                           absent: .noEngine, isKey: true, seed: noEngine)
    cases["empty-rows-no-picks"] = SnapshotCase(snapshot: oneRow)

    // Due dates: typing one, a row that has one, and a Later list sorted by them.
    cases["panel-key-text-date"] = SnapshotCase(snapshot: oneRow, isKey: true, draft: "Book the venue for saturday at 5pm")
    cases["panel-key-text-no-date"] = SnapshotCase(snapshot: oneRow, isKey: true, draft: "Call Saturday Club")
    let dueRows = [SampleData.task(61, "Pay the studio invoice", section: "this_week", due: SampleData.day(-2, now: now), context: "woozy-todo"),
                   SampleData.task(62, "Hand in the robot arm report", section: "this_week", due: SampleData.day(0, now: now), dueTime: "17:00", context: "woozy-todo"),
                   SampleData.task(63, "Book the venue", due: SampleData.day(3, now: now), context: "woozy-todo")]
    cases["panel-today-due"] = SnapshotCase(snapshot: PanelSnapshot(today: dueRows, later: later, openTaskIDs: Set(dueRows.map(\.id) + later.map(\.id))), plan: options { _ in })
    let datedLater = [SampleData.task(71, "Plan the Sydney trip", section: "this_week", context: "woozy-todo"),
                      SampleData.task(72, "Renew the domain", section: "this_week", due: SampleData.day(9, now: now), context: "woozy-todo"),
                      SampleData.task(73, "Buy the roof materials", section: "this_week", due: SampleData.day(1, now: now), context: "woozy-todo"),
                      SampleData.task(74, "Send Nadia the post drafts", section: "this_week", due: SampleData.day(3, now: now), dueTime: "09:30", context: "woozy-todo")]
    cases["panel-later-due"] = SnapshotCase(snapshot: PanelSnapshot(today: Array(rows.suffix(1)), later: datedLater, openTaskIDs: Set([13] + datedLater.map(\.id))), plan: options { _ in }, moreOpen: true)

    // The scannable panel: one line per task, dates in a column, the working card, and buttons on the row the pointer or keyboard is on.
    func hhmm(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TodoDatabase.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
    let d = { (offset: Int) in SampleData.day(offset, now: now) }
    let manyToday: [TodoTask] = [
        SampleData.task(701, "Pay the studio invoice and file the receipt in the Uni reimbursements folder", due: d(-2), project: "Uni"),
        SampleData.task(702, "Send Nadia the November post drafts", due: d(0), dueTime: hhmm(now.addingTimeInterval(-130 * 60)), project: "Kelp Skincare"),
        SampleData.task(703, "Hand in the robot arm report", due: d(0), dueTime: hhmm(now.addingTimeInterval(95 * 60)), project: "DSGN2401"),
        SampleData.task(704, "Water the plants", due: d(0), recurring: "every_3_days"),
        SampleData.task(705, "Redraw the Fernhill Early Learning logo lockup for the printed signage proofs", due: d(0), project: "Fernhill"),
        SampleData.task(706, "Book the venue for the Tidepool playtest and confirm headcount with Kofi and Marek", project: "Tidepool"),
        SampleData.task(707, "Reply to Alex about the final logo sign-off", project: "Fernhill"),
        SampleData.task(708, "Read chapter 7 of the Design Thinking text and summarise the three frameworks", due: d(1), project: "Uni"),
        SampleData.task(709, "Renew the domain for the Drift surfboard site", due: d(3), project: "Drift"),
        SampleData.task(710, "Clean up the Tidepool lobby spawn script", project: "Tidepool"),
        SampleData.task(711, "Weekly review", due: d(5), recurring: "weekly_sun"),
        SampleData.task(712, "Email the MKTG1100 tutor about the group presentation slot", due: d(9), project: "MKTG1100"),
        SampleData.task(713, "Order business cards"),
        SampleData.task(714, "Draft the Kelp December campaign brief", due: d(24), project: "Kelp Skincare"),
        SampleData.task(715, "Back up the laptop", due: d(12), project: "General", recurring: "monthly_1"),
        SampleData.task(716, "Fix the portfolio site's mobile nav"),
        SampleData.task(717, "Export the Juniper brand files and archive the project", project: "Juniper"),
        SampleData.task(718, "Call the dentist")]
    let comingUp: [TodoTask] = [
        SampleData.task(731, "Buy the roof materials", section: "this_week", due: d(1), project: "Robot arm"),
        SampleData.task(732, "Send Nadia the post drafts", section: "this_week", due: d(3), dueTime: "09:30", project: "Kelp Skincare"),
        SampleData.task(733, "Put the bins out", section: "this_week", due: d(4), recurring: "weekly_thu"),
        SampleData.task(734, "Renew the domain", section: "this_week", due: d(9), project: "Drift"),
        SampleData.task(735, "Submit the DSGN2401 portfolio", section: "upcoming", due: d(21), project: "DSGN2401"),
        SampleData.task(736, "Renew the car registration", section: "upcoming", due: d(420))]
    let whenever: [TodoTask] = [
        SampleData.task(741, "Build the first warm-outreach list and referral offer", section: "this_week", project: "Tidepool"),
        SampleData.task(742, "Document Robot arm capabilities, competition, and IP constraints", section: "this_week", project: "Robot arm"),
        SampleData.task(743, "Restore the authenticated Moodle pull", section: "upcoming"),
        SampleData.task(744, "Plan the Sydney trip", section: "upcoming"),
        SampleData.task(745, "Sort the freelance invoices folder", section: "upcoming", project: "General"),
        SampleData.task(746, "Try the new Figma variables workflow", section: "upcoming", project: "Fernhill")]
    func list(_ today: [TodoTask], later: [TodoTask] = [], waiting: [TodoTask] = [], suggestions: [Suggestion] = [], done: Int = 0) -> PanelSnapshot {
        PanelSnapshot(today: today, doneToday: done, waiting: waiting, later: later, suggestions: suggestions,
                      openTaskIDs: Set((today + later + waiting).map(\.id)))
    }
    cases["panel-many-tasks"] = SnapshotCase(snapshot: list(manyToday, later: comingUp + whenever, done: 2), plan: options { _ in })
    cases["panel-many-tasks-open"] = SnapshotCase(snapshot: list(Array(manyToday.prefix(10)), later: comingUp + whenever, done: 2), plan: options { _ in }, moreOpen: true)

    func withWork(_ minutes: Double) -> [TodoTask] {
        var today = Array(manyToday.prefix(6))
        today[4] = SampleData.task(705, "Redraw the Fernhill Early Learning logo lockup for the printed signage proofs", due: d(0), status: "in_progress", project: "Fernhill",
                                   started: now.addingTimeInterval(-minutes * 60))
        return today
    }
    cases["panel-working-card"] = SnapshotCase(snapshot: list(withWork(24), later: Array(comingUp.prefix(2)), done: 1), plan: options { _ in }, liveFloor: .distantPast)
    cases["panel-working-card-still"] = SnapshotCase(snapshot: list(withWork(250), later: Array(comingUp.prefix(2)), done: 1), plan: options { _ in }, liveFloor: .distantPast)
    cases["panel-working-card-in-event"] = SnapshotCase(snapshot: list(withWork(24), later: Array(comingUp.prefix(2)), done: 1), plan: options { $0.inEvent = true },
                                                        liveFloor: .distantPast)
    // The sticky note: empty (one quiet line), a few lines with Make task offered on the one under the pointer, and the working card's own.
    let stickyDay = list(Array(manyToday.prefix(4)), later: Array(comingUp.prefix(2)), done: 1)
    cases["panel-sticky-empty"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in })
    cases["panel-sticky-lines"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in }, seed: { model in
        model.sticky.showForSnapshot("Kelp shoot ideas:\n- golden hour on the bathroom shelf\nCall the dentist about Thursday\nslide 4 needs the new chart")
        model.sticky.hoverLine = 2
    })
    cases["panel-sticky-contrast"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in }, increaseContrast: true, seed: { model in
        model.sticky.showForSnapshot("Kelp shoot ideas:\nCall the dentist about Thursday\nslide 4 needs the new chart")
        model.sticky.hoverLine = 1
    })
    // The journal: today's note with the way back to earlier days, and an earlier day shown read-only.
    let journalDays = [SampleData.day(-6, now: now), SampleData.day(-3, now: now), SampleData.day(-1, now: now)]
    cases["panel-sticky-earlier"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in }, seed: { model in
        model.sticky.showJournalForSnapshot(today: "Call the dentist about Thursday\nslide 4 needs the new chart", day: SampleData.day(0, now: now), pastDays: journalDays)
    })
    cases["panel-sticky-earlier-empty"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in }, seed: { model in
        model.sticky.showJournalForSnapshot(today: "", day: SampleData.day(0, now: now), pastDays: journalDays)
    })
    cases["panel-sticky-past"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in }, seed: { model in
        model.sticky.showJournalForSnapshot(today: "Call the dentist about Thursday", day: SampleData.day(0, now: now), pastDays: journalDays,
                                            shown: journalDays[1], shownText: "Fernhill call went well, they want the softer green\n- send revised palette by Friday\nBook the venue")
    })
    cases["panel-sticky-scrolls"] = SnapshotCase(snapshot: stickyDay, plan: options { _ in }, seed: { model in
        model.sticky.showForSnapshot((1...11).map { "Line \($0) of a long note that keeps going" }.joined(separator: "\n"))
    })
    cases["panel-working-card-sticky"] = SnapshotCase(snapshot: { var value = list(withWork(24), later: Array(comingUp.prefix(2)), done: 1)
        value.taskStickies = [705: "Left off at the signage proof, slide 4"]; return value }(), plan: options { _ in }, liveFloor: .distantPast)
    cases["panel-working-card-sticky-new"] = SnapshotCase(snapshot: list(withWork(24), later: Array(comingUp.prefix(2)), done: 1), plan: options { _ in },
                                                          seed: { $0.beginTaskSticky(705) }, liveFloor: .distantPast)
    cases["pill-working-in-event"] = SnapshotCase(snapshot: list(withWork(24), done: 1), plan: options { $0.inEvent = true }, form: .pill, liveFloor: .distantPast)

    let shortDay = list(Array(manyToday.prefix(5)), later: Array(comingUp.prefix(3)) + Array(whenever.prefix(3)), waiting: SampleData.waiting(),
                        suggestions: SampleData.suggestions(), done: 1)
    // Short enough that all of it fits, so it opens with the list on show and nothing to click.
    cases["panel-default-open"] = SnapshotCase(snapshot: list(Array(manyToday.prefix(4)), later: Array(comingUp.prefix(3)) + Array(whenever.prefix(3)), done: 1), plan: options { _ in })
    cases["panel-row-hover-today"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, hovered: .today(703))
    cases["panel-row-hover-later"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, moreOpen: true, hovered: .later(732))
    cases["panel-row-hover-suggestion"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, moreOpen: true, hovered: .suggestion(41))
    cases["panel-row-hover-waiting"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, moreOpen: true, hovered: .listItem("waiting:31"))
    cases["panel-row-cursor"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, isKey: true, moreOpen: true, cursor: .today(705))
    cases["panel-contrast"] = SnapshotCase(snapshot: list(withWork(24), later: Array(comingUp.prefix(3)) + Array(whenever.prefix(2)), done: 1), plan: options { _ in },
                                           moreOpen: true, hovered: .today(703), increaseContrast: true, liveFloor: .distantPast)
    cases["panel-ticked"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, moreOpen: true, seed: { model in
        if let row = model.content.today.first(where: { $0.id == 704 }) {
            model.holdForTest(Ghost(id: .today(704), title: row.task.title, lane: .today, index: 3, today: row, phase: .checked, undoOffered: true))
        }
        if let task = model.content.later.first(where: { $0.id == 741 }) {
            model.holdForTest(Ghost(id: .later(741), title: task.title, lane: .later, index: 3, later: task,
                                    phase: .strip(Strip(text: outcomeLine("Done", task.title), token: UUID(), keepsRow: true))))
        }
        if let row = model.content.today.first(where: { $0.id == 702 }) {
            model.holdForTest(Ghost(id: .today(702), title: row.task.title, lane: .today, index: 1, today: row,
                                    phase: .strip(Strip(text: outcomeLine("Moved to Later until tomorrow", row.task.title), token: UUID()))))
        }
    })
    // A completion effect mid-flight, from the tick of a row just ticked (the theme's own effect; none in themes without one).
    cases["panel-completion-effect"] = SnapshotCase(snapshot: shortDay, plan: options { _ in }, seed: { model in
        if let row = model.content.today.first(where: { $0.id == 703 }) {
            model.holdForTest(Ghost(id: .today(703), title: row.task.title, lane: .today, index: 2, today: row, phase: .checked, undoOffered: true))
            model.holdCompletionEffectForSnapshot(.today(703), title: row.task.title)
        }
    }, time: 0.3)
    let dateRows: [TodoTask] = [
        SampleData.task(751, "A date that has gone by", due: d(-3)),
        SampleData.task(752, "Due two hours ago", due: d(0), dueTime: hhmm(now.addingTimeInterval(-125 * 60))),
        SampleData.task(753, "Due forty minutes ago", due: d(0), dueTime: hhmm(now.addingTimeInterval(-40 * 60))),
        SampleData.task(754, "Due later today, at a time", due: d(0), dueTime: hhmm(now.addingTimeInterval(150 * 60))),
        SampleData.task(755, "Due today, no time", due: d(0)),
        SampleData.task(756, "Repeats, and due today", due: d(0), recurring: "daily"),
        SampleData.task(757, "No date at all")]
    let dateLater: [TodoTask] = [
        SampleData.task(761, "Tomorrow", section: "this_week", due: d(1)),
        SampleData.task(762, "Inside the week", section: "this_week", due: d(4)),
        SampleData.task(763, "Repeats every Monday", section: "this_week", due: d(6), recurring: "weekly_mon"),
        SampleData.task(764, "Further out", section: "this_week", due: d(20)),
        SampleData.task(765, "Another year", section: "this_week", due: d(430))]
    cases["panel-date-labels"] = SnapshotCase(snapshot: list(dateRows, later: dateLater), plan: options { _ in }, moreOpen: true)
    let projects = ["Tidepool", "Fernhill", "Kelp Skincare", "Drift", "Uni", "DSGN2401", "MKTG1100", "Juniper", "Robot arm", "Lumen", "General", "Inbox"]
    let projectRows = projects.enumerated().map { SampleData.task(Int64(780 + $0.offset), "Something for \($0.element)", due: $0.offset % 3 == 0 ? d($0.offset) : nil, project: $0.element) }
    cases["panel-project-dots"] = SnapshotCase(snapshot: list(projectRows), plan: options { _ in })

    // Hyper-dynamic pill: what now, for this exact moment.
    func started(_ id: Int64, _ title: String, ago minutes: Double, at clock: Date = now) -> TodoTask {
        TodoTask(id: id, title: title, section: "today", status: "in_progress", startedAt: clock.addingTimeInterval(-minutes * 60))
    }
    func day(_ today: [TodoTask], done: Int = 2) -> PanelSnapshot {
        PanelSnapshot(today: today, doneToday: done, later: later, openTaskIDs: Set(today.map(\.id) + later.map(\.id)))
    }
    let venue = SampleData.task(13, "Book the venue", context: "woozy-todo")
    cases["pill-working-since-old"] = SnapshotCase(snapshot: day([started(12, "Plan Kelp November posts", ago: 240), venue]), form: .pill, liveFloor: .distantPast)
    cases["pill-working-since-wake"] = SnapshotCase(snapshot: day([started(12, "Plan Kelp November posts", ago: 24), venue]), form: .pill,
                                                    liveFloor: now.addingTimeInterval(-10 * 60))
    cases["pill-working-second-row"] = SnapshotCase(snapshot: day([started(12, "Plan Kelp November posts", ago: 120), started(14, "Design club interest form", ago: 14)]),
                                                    form: .pill, liveFloor: .distantPast)
    cases["pill-in-progress-stale"] = SnapshotCase(snapshot: day([started(12, "Plan Kelp November posts", ago: 13 * 60), venue]), form: .pill, liveFloor: .distantPast)
    cases["pill-done-elsewhere"] = SnapshotCase(snapshot: day([venue], done: 3), form: .pill, liveFloor: .distantPast,
                                                recentCompletion: RecentCompletion(id: 15, title: "Reply to Nadia about the shoot"))
    func dueToday(_ id: Int64, _ title: String, at time: Date) -> TodoTask {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TodoDatabase.timeZone
        formatter.dateFormat = "HH:mm"
        return SampleData.task(id, title, due: SampleData.day(0, now: now), dueTime: formatter.string(from: time))
    }
    var sydney = Calendar(identifier: .gregorian)
    sydney.timeZone = TodoDatabase.timeZone
    let lateStart = sydney.dateInterval(of: .hour, for: now.addingTimeInterval(-150 * 60))?.start ?? now.addingTimeInterval(-150 * 60)
    cases["pill-overdue-minutes"] = SnapshotCase(snapshot: day([dueToday(16, "Send Nadia the post drafts", at: now.addingTimeInterval(-40 * 60)), venue]), form: .pill)
    cases["pill-overdue-since"] = SnapshotCase(snapshot: day([dueToday(16, "Send Nadia the post drafts", at: lateStart), venue]), form: .pill)
    cases["pill-overdue-date"] = SnapshotCase(snapshot: day([SampleData.task(16, "Send Nadia the post drafts", due: SampleData.day(-1, now: now)), venue]), form: .pill)
    cases["pill-deadline-not-late"] = SnapshotCase(snapshot: day([SampleData.task(17, "DSGN2401 portfolio", due: SampleData.day(-1, now: now)), venue]), form: .pill,
                                                   editContent: { $0.today[0].isDeadline = true })
    let lateNight = sydney.date(bySettingHour: 23, minute: 0, second: 0, of: now) ?? now
    cases["pill-late-night"] = SnapshotCase(snapshot: day(Array(rows.suffix(2))), form: .pill, now: lateNight, liveFloor: .distantPast)
    cases["pill-late-night-working"] = SnapshotCase(snapshot: day([started(12, "Plan Kelp November posts", ago: 30, at: lateNight), venue]), form: .pill,
                                                    now: lateNight, liveFloor: .distantPast)
    cases["pill-event-soon-while-working"] = SnapshotCase(snapshot: workingDay, plan: options { $0.eventSoon = true }, form: .pill, liveFloor: .distantPast)

    // Pill, first match wins.
    cases["pill-cant-read"] = SnapshotCase(form: .pill, load: .unreadable)
    cases["pill-loading"] = SnapshotCase(form: .pill, load: .loading)
    cases["pill-done-undo"] = SnapshotCase(snapshot: full, form: .pill, confirmation: .done(taskID: 1, title: "Plan Kelp November posts"))
    cases["pill-added"] = SnapshotCase(snapshot: full, form: .pill, confirmation: .added(to: "Later"))
    cases["pill-draft"] = SnapshotCase(snapshot: full, form: .pill, draft: "book the venue for the launch")
    cases["pill-in-event"] = SnapshotCase(snapshot: full, plan: options { $0.inEvent = true }, form: .pill)
    cases["pill-event-soon"] = SnapshotCase(snapshot: full, plan: options { $0.eventSoon = true }, form: .pill)
    cases["pill-task-needs-look"] = SnapshotCase(snapshot: full, plan: options { $0.missedTaskID = 11 }, form: .pill)
    cases["pill-task-new"] = SnapshotCase(snapshot: PanelSnapshot(today: rows, suggestions: SampleData.suggestions()), form: .pill)
    cases["pill-task-more"] = SnapshotCase(snapshot: PanelSnapshot(today: rows), form: .pill)
    cases["pill-task-alone"] = SnapshotCase(snapshot: PanelSnapshot(today: Array(rows.suffix(1))), form: .pill)
    cases["pill-suggested"] = SnapshotCase(snapshot: PanelSnapshot(later: later, openTaskIDs: Set(later.map(\.id))), plan: options { $0.pickTaskIDs = [21] }, form: .pill)
    cases["pill-all-done"] = SnapshotCase(snapshot: PanelSnapshot(doneToday: 3), form: .pill)

    // Subtasks: a parent with three, one done today, among ordinary rows. One in Later too, which keeps its own group.
    let family = [SampleData.task(70, "Pack for the Melbourne trip", due: SampleData.day(1, now: now), project: "General"),
                  SampleData.task(71, "Book the airport transfer", section: "this_week", parent: 70),
                  SampleData.task(72, "Print the boarding passes", due: SampleData.day(1, now: now), parent: 70)]
    let laterFamily = [SampleData.task(24, "Plan the Tidepool playtest", section: "this_week", due: SampleData.day(6, now: now), project: "Tidepool"),
                       SampleData.task(25, "Invite five testers from the Discord", section: "this_week", parent: 24)]
    var nested = PanelSnapshot(today: [rows[0]] + family + [rows[2]], doneToday: 1, later: laterFamily + later,
                               openTaskIDs: Set([11, 13] + family.map(\.id) + laterFamily.map(\.id) + later.map(\.id)))
    nested.subtasksDoneToday = [70: 1]
    cases["panel-subtasks"] = SnapshotCase(snapshot: nested, plan: options { _ in }, moreOpen: true)
    cases["panel-subtasks-collapsed"] = SnapshotCase(snapshot: nested, plan: options { _ in }, moreOpen: true, seed: { $0.collapseForSnapshot(70) })
    // "Book the venue" carried up over the first row, which lights up as where it would go.
    cases["panel-subtasks-drop-target"] = SnapshotCase(snapshot: nested, plan: options { _ in }, moreOpen: false, seed: {
        $0.holdDragForSnapshot(.today(13), at: CGPoint(x: 200, y: 128), over: .today(11))
    })
    // Due today, with its parent in Later: it shows in Today by its date, under its parent's title.
    let dueChild = SampleData.task(81, "Pay the venue deposit", section: "this_week", due: SampleData.day(0, now: now), parent: 80)
    let dueParent = SampleData.task(80, "Organise the launch party", section: "this_week", project: "Kelp Skincare")
    cases["panel-subtask-due-today"] = SnapshotCase(snapshot: PanelSnapshot(today: Array(rows.prefix(2)) + [dueChild], later: [dueParent] + later,
                                                                          openTaskIDs: Set([11, 12, 80, 81] + later.map(\.id))),
                                                    plan: options { _ in }, moreOpen: true)
    cases["pill-nothing"] = SnapshotCase(form: .pill)
    return cases
}

@MainActor
private func render(_ test: SnapshotCase, now base: Date, dark: Bool, sample: Bool, theme: Theme, time: Double?, to path: String) -> Bool {
    guard let image = renderImage(test, now: base, dark: dark, sample: sample, theme: theme, scale: 2, time: time),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
}

/// Every snapshot case's name, for tests that draw them all.
@MainActor
func snapshotCaseNames() -> [String] { snapshotCases(now: snapshotNow()).keys.sorted() }

/// One case drawn in one theme, without writing it anywhere. Nil for an unknown case or a render that fails. Leaves `Theme.active` set
/// to the theme, as a render does.
@MainActor
func snapshotImage(_ name: String, theme: Theme, dark: Bool, scale: CGFloat = 1, time: Double? = nil, increaseContrast: Bool? = nil) -> CGImage? {
    let now = snapshotNow()
    guard var test = snapshotCases(now: now)[name] else { return nil }
    if let increaseContrast { test.increaseContrast = increaseContrast }
    return renderImage(test, now: now, dark: dark, sample: true, theme: theme, scale: scale, time: time)
}

/// Every case but the late-night ones reads as daytime, whenever this runs.
private func snapshotNow() -> Date {
    isLateNight(Date()) ? (snapshotCalendar().date(bySettingHour: 14, minute: 30, second: 0, of: Date()) ?? Date()) : Date()
}

@MainActor
private func renderImage(_ test: SnapshotCase, now base: Date, dark: Bool, sample: Bool, theme: Theme, scale: CGFloat, time: Double? = nil) -> CGImage? {
    let now = test.now ?? base
    // Before the model exists: it cuts and measures the pill in this theme's type as it's built.
    Theme.active = theme
    let readout: PlanReadout
    if let real = test.readout {
        readout = real
    } else if let plan = test.plan {
        readout = SamplePlanSource(overrides: plan).readSync(now: now)
    } else {
        readout = .absent(test.absent)
    }
    let model = PanelModel(snapshot: test.snapshot, readout: readout, now: now, form: test.form, isKey: test.isKey,
                           moreOpen: test.moreOpen, isSample: sample)
    // The room a pill parked near the top of an ordinary display has, so the fit rule answers as it would for him.
    model.maxPanelHeight = StageGeometry.absoluteMaxPanelHeight
    model.loadState = test.load
    model.draft = test.draft
    model.liveFloor = test.liveFloor
    if let completion = test.recentCompletion { model.holdCompletionForSnapshot(completion, at: now) }
    if let edit = test.editContent { model.editContentForSnapshot(edit) }
    if let confirmation = test.confirmation { model.confirm(confirmation, for: 60) }
    // After the edits above, so the fit rule sees what will be drawn.
    if test.moreOpen == nil { model.settleMore() }
    test.seed?(model)
    model.hoveredRow = test.hovered
    model.cursor = test.cursor
    let renderer = ImageRenderer(content: SnapshotRoot(model: model, dark: dark, theme: theme, increaseContrast: test.increaseContrast, time: time ?? test.time))
    renderer.scale = scale
    return renderer.cgImage
}

@MainActor
func runSnapshot(_ options: SnapshotOptions) -> Int32 {
    _ = NSApplication.shared
    let now = snapshotNow()
    let cases = snapshotCases(now: now)
    let registry = ThemeRegistry.standard
    if let id = options.theme, !registry.contains(id) {
        FileHandle.standardError.write(Data("unknown theme \(id). Known: \(registry.ids.joined(separator: ", "))\n".utf8))
        return 1
    }
    var theme = registry.theme(id: options.theme)
    var size = TextSize.standard
    if let word = options.textSize {
        guard let chosen = TextSize(rawValue: word) else {
            FileHandle.standardError.write(Data("unknown text size \(word). Known: \(TextSize.allCases.map(\.rawValue).joined(separator: ", "))\n".utf8))
            return 1
        }
        size = chosen
        theme = theme.scaled(by: chosen.factor)
    }
    if options.settings {
        guard renderSettings(theme: options.theme, textSize: size, dark: options.dark, to: options.path) else { return 1 }
        print("wrote \(options.path)")
        return 0
    }
    if options.state == "all" {
        // The path is a directory: every state, light and dark.
        try? FileManager.default.createDirectory(atPath: options.path, withIntermediateDirectories: true)
        for (name, test) in cases {
            for (suffix, dark) in [("light", false), ("dark", true)] {
                if !render(test, now: now, dark: dark, sample: options.sample, theme: theme, time: options.time, to: "\(options.path)/\(name)-\(suffix).png") {
                    FileHandle.standardError.write(Data("snapshot failed: \(name)\n".utf8))
                    return 1
                }
            }
        }
        print("wrote \(cases.count * 2) snapshots to \(options.path)")
        return 0
    }
    if let state = options.state {
        guard let test = cases[state] else {
            FileHandle.standardError.write(Data("unknown state \(state). Known: \(cases.keys.sorted().joined(separator: ", "))\n".utf8))
            return 1
        }
        guard render(test, now: now, dark: options.dark, sample: options.sample, theme: theme, time: options.time, to: options.path) else { return 1 }
        print("wrote \(options.path)")
        return 0
    }
    // No state: the current database as it is, against the real plan path.
    do {
        let database = TodoDatabase.defaultURL()
        let snapshot = try TodoDatabase(url: database).loadSnapshot(now: now)
        let test = SnapshotCase(snapshot: snapshot, readout: FilePlanSource.readOnce(url: FilePlanSource.defaultURL(), database: database, now: now))
        guard render(test, now: now, dark: options.dark, sample: false, theme: theme, time: options.time, to: options.path) else { return 1 }
        print("wrote \(options.path)")
        return 0
    } catch {
        FileHandle.standardError.write(Data("snapshot failed: \(error.localizedDescription)\n".utf8))
        return 1
    }
}

private func snapshotCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar
}


/// The Settings window's content as a real window draws it, with its real controls: laid out in an off-screen window and read back.
@MainActor
private func renderSettings(theme id: String?, textSize: TextSize, dark: Bool, to path: String) -> Bool {
    let preferences = Preferences(defaults: nil)
    let themes = ThemeStore(preferences: preferences)
    if let id { themes.themeID = id }
    themes.textSize = textSize
    let model = PanelModel(snapshot: PanelSnapshot(), readout: .absent(.noFile), now: Date(), form: .pill, isKey: false, moreOpen: false, isSample: true)
    model.settings = preferences
    guard let png = settingsPNG(SettingsView(preferences: preferences, themes: themes, model: model), dark: dark, size: NSSize(width: 560, height: 1300)) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
}

/// A settings view drawn in an off-screen window at a given size, as PNG data.
@MainActor
func settingsPNG(_ view: SettingsView, dark: Bool, size: NSSize) -> Data? {
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let hosting = NSHostingView(rootView: view)
    hosting.frame = NSRect(origin: .zero, size: size)
    window.contentView = hosting
    window.setContentSize(size)
    // Ordered in far off every display, so the form lays out every row, and takes the key like the real window.
    window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
    window.orderFrontRegardless()
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    // Controls and the grouped form settle over a couple of passes.
    for _ in 0..<4 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        hosting.layoutSubtreeIfNeeded()
    }
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    window.orderOut(nil)
    return rep.representation(using: .png, properties: [:])
}
