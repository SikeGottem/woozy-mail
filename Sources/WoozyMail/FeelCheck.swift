// The --feel <file> mode: drives the real window on a large made-up inbox and calendar through scrolling, keys, opening, archiving, syncing, switching, dragging and resizing, and writes how long the main thread was busy, what was drawn again and what moved, as JSON. For measuring only.
import AppKit
import SwiftUI
import WoozyMailCore

/// Counts how often a view's body ran, by name. Off (one branch) unless `--feel` or a test switches it on.
@MainActor
enum Redraws {
    static var on = false
    static private(set) var counts: [String: Int] = [:]
    static func note(_ name: String) { if on { counts[name, default: 0] += 1 } }
    static func reset() { counts = [:] }
    /// Set by `--feel` before the window opens: each open email carries an empty view the check can find.
    static var marksEmails = false
}

/// Stands behind an open email so the check can count how many are laid out and see where each is.
final class OpenEmailMark: NSView {}

struct OpenEmailMarker: NSViewRepresentable {
    func makeNSView(context: Context) -> OpenEmailMark { OpenEmailMark() }
    func updateNSView(_ view: OpenEmailMark, context: Context) {}
}

/// Times each stretch the main run loop is awake. A stretch longer than a frame is a frame the person could have seen dropped.
@MainActor
private final class BusyMeter {
    private var woke: CFAbsoluteTime?
    private var wokeCPU = 0.0
    private(set) var spans: [Double] = []
    /// The same stretches in processor time, which other work on this Mac does not stretch.
    private(set) var cpu: [Double] = []
    /// The same stretches in millions of instructions run by the app. A busy Mac slows a stretch and moves it to slower cores,
    /// but does not change what it runs, so this is the number to compare before and after.
    private(set) var work: [Double] = []
    private var wokeWork = 0.0
    private var observer: CFRunLoopObserver?

    init() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 5_000_000) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                if activity == .afterWaiting { self.woke = CFAbsoluteTimeGetCurrent(); self.wokeCPU = Self.threadMs(); self.wokeWork = Self.instructions(); return }
                if let woke = self.woke {
                    self.spans.append((CFAbsoluteTimeGetCurrent() - woke) * 1000)
                    self.cpu.append(Self.threadMs() - self.wokeCPU)
                    self.work.append(Self.instructions() - self.wokeWork)
                }
                self.woke = nil
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func reset() { spans = []; cpu = []; work = []; woke = nil }

    private static func instructions() -> Double {
        var info = rusage_info_v4()
        let read = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return read == 0 ? Double(info.ri_instructions) / 1_000_000 : 0
    }

    private static func threadMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }
}

/// Fires once per screen refresh, whether or not the window is covered.
@MainActor
private final class Ticker: NSObject {
    private var link: CADisplayLink?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    override init() {
        super.init()
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        let now = waiting
        waiting = []
        for one in now { one.resume() }
    }

    func next() async { await withCheckedContinuation { waiting.append($0) } }
}

/// What a step left on screen, read from the views themselves.
private struct Look: Equatable {
    var listTop: CGFloat = 0
    var listHeight: CGFloat = 0
    /// The open emails: more than one means two are laid out at once.
    var readers: [CGRect] = []
    var readerTop: CGFloat = 0
    var readerContent: CGFloat = 0
    var cards: [CGFloat] = []
}

@MainActor
func runFeelCheck(to file: URL) async -> Int32 {
    NSApp.setActivationPolicy(.accessory)
    let only = ProcessInfo.processInfo.environment["WOOZY_MAIL_FEEL_ONLY"]?.split(separator: "|").map(String.init)
    let now = snapshotNow
    let service = SampleMailService(now: now, draftDelay: .zero)
    service.addCrowd(0..<400, now: now)
    let events = SampleCalendarSource(now: now)
    events.addCrowd(SampleCrowd.events(now: now))
    let calendar = CalendarModel(source: events, clock: { now })
    let model = AppModel(service: service, calendar: calendar, tasks: TasksModel(source: SampleTaskList(now: now, calendar: events), clock: { now }),
                         projects: ProjectsModel(source: SampleProjects(now: now), planner: SampleProjectPlanner(), clock: { now }), clock: { now })
    model.autoDraft = false
    await calendar.refresh()
    await model.tasks.refresh()

    // "1728x1117" measures it as large as a full screen.
    let asked = ProcessInfo.processInfo.environment["WOOZY_MAIL_FEEL_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
    let size = asked.count == 2 ? NSSize(width: asked[0], height: asked[1]) : NSSize(width: 1440, height: 900)
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 60, y: 40), size: size),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    let panes = PaneStore()
    window.contentView = NSHostingView(rootView: RootView(model: model, panes: panes))
    window.setContentSize(size)
    Redraws.marksEmails = true
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    model.start()
    try? await Task.sleep(for: .seconds(2))

    let ticker = Ticker()
    let meter = BusyMeter()
    var report: [String: Any] = [:]

    func scrollViews() -> [NSScrollView] {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, !scroll.isHidden { found.append(scroll) }
            for child in view.subviews { walk(child) }
        }
        if let root = window.contentView { walk(root) }
        return found
    }
    func webViews() -> [PassThroughWebView] {
        var found: [PassThroughWebView] = []
        func walk(_ view: NSView) {
            if let web = view as? PassThroughWebView { found.append(web) }
            for child in view.subviews { walk(child) }
        }
        if let root = window.contentView { walk(root) }
        return found
    }
    func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }
    /// The list runs the width of the window, and the open email is in it.
    func list() -> NSScrollView? { scrollViews().first { frame($0).minX < 120 && frame($0).width > 250 && frame($0).height > 300 } }
    func readers() -> [NSView] {
        var found: [NSView] = []
        func walk(_ view: NSView) {
            if view is OpenEmailMark { found.append(view) }
            for child in view.subviews { walk(child) }
        }
        if let root = window.contentView { walk(root) }
        return found
    }
    /// Whether a view is drawn: neither it nor anything it sits in is hidden or clear.
    func seen(_ view: NSView) -> Bool {
        var next: NSView? = view
        while let one = next {
            if one.isHidden || one.alphaValue < 0.01 || (one.layer?.opacity ?? 1) < 0.01 { return false }
            next = one.superview
        }
        return true
    }
    func look() -> Look {
        var out = Look()
        if let list = list() { out.listTop = list.contentView.bounds.minY; out.listHeight = list.documentView?.frame.height ?? 0 }
        let reading = readers()
        out.readers = reading.map(frame)
        out.readerTop = reading.last.map { size.height - frame($0).maxY } ?? 0
        out.readerContent = reading.last?.frame.height ?? 0
        out.cards = webViews().filter { seen($0) }.map { frame($0).height.rounded() }
        return out
    }
    func round(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// Runs `steps`, one per frame when `drive` awaits a tick, and writes down what it cost.
    func measure(_ name: String, settle: Duration = .milliseconds(600), _ drive: () async -> [String: Any]) async {
        if let only, !only.contains(name) { return }
        try? await Task.sleep(for: .milliseconds(500))
        meter.reset()
        Redraws.reset()
        Redraws.on = true
        var extra = await drive()
        try? await Task.sleep(for: settle)
        Redraws.on = false
        let spans = meter.spans.sorted()
        let cpu = meter.cpu.sorted()
        let work = meter.work.sorted()
        extra["workMax"] = round(work.last ?? 0)
        extra["workP95"] = round(work.isEmpty ? 0 : work[Int(Double(work.count - 1) * 0.95)])
        extra["workTotal"] = round(work.reduce(0, +))
        extra["cpuMaxMs"] = round(cpu.last ?? 0)
        extra["cpuP95Ms"] = round(cpu.isEmpty ? 0 : cpu[Int(Double(cpu.count - 1) * 0.95)])
        extra["cpuTotalMs"] = round(cpu.reduce(0, +))
        extra["cpuOver8ms"] = cpu.filter { $0 > 8.3 }.count
        extra["cpuOver16ms"] = cpu.filter { $0 > 16.7 }.count
        extra["busyMaxMs"] = round(spans.last ?? 0)
        extra["busyP95Ms"] = round(spans.isEmpty ? 0 : spans[Int(Double(spans.count - 1) * 0.95)])
        extra["busyTotalMs"] = round(spans.reduce(0, +))
        extra["over8ms"] = spans.filter { $0 > 8.3 }.count
        extra["over16ms"] = spans.filter { $0 > 16.7 }.count
        extra["over33ms"] = spans.filter { $0 > 33.3 }.count
        extra["redraws"] = Redraws.counts
        report[name] = extra
        FileHandle.standardError.write(Data("\(name): max \(extra["busyMaxMs"]!) ms, over 16 ms \(extra["over16ms"]!)\n".utf8))
    }
    func scroll(_ view: NSScrollView, to y: CGFloat) {
        view.contentView.scroll(to: NSPoint(x: 0, y: y))
        view.reflectScrolledClipView(view.contentView)
    }
    func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["WOOZY_MAIL_FEEL_SHOTS"] else { return }
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", folder + "/\(name).png"]
        try? capture.run()
        capture.waitUntilExit()
    }
    report["scrollViews"] = scrollViews().map { "\(frame($0)) holds \(Int($0.documentView?.frame.height ?? 0))" }
    report["visible"] = window.occlusionState.contains(.visible)
    report["refreshHz"] = NSScreen.main?.maximumFramesPerSecond ?? 0

    // MARK: Mail

    await measure("list scroll, slow") {
        guard let list = list() else { return ["missing": true] }
        for step in 0..<180 { await ticker.next(); scroll(list, to: CGFloat(step) * 14) }
        return ["height": Double(list.documentView?.frame.height ?? 0)]
    }
    await measure("list scroll, fast") {
        guard let list = list() else { return ["missing": true] }
        let height = list.documentView?.frame.height ?? 0
        var y = list.contentView.bounds.minY
        for _ in 0..<160 { await ticker.next(); y += 90; scroll(list, to: min(y, height - 700)) }
        for _ in 0..<160 { await ticker.next(); y -= 120; scroll(list, to: max(y, 0)) }
        return [:]
    }
    await measure("keys down the list") {
        guard let list = list() else { return ["missing": true] }
        scroll(list, to: 0)
        var tops: [Double] = []
        for step in 0..<150 {
            await ticker.next()
            // Key repeat, about 30 a second.
            if step % 3 == 0 { model.moveSelection(by: 1) }
            tops.append(Double(list.contentView.bounds.minY))
        }
        for _ in 0..<60 { await ticker.next(); tops.append(Double(list.contentView.bounds.minY)) }
        // How uneven the scroll was: the change in speed from one frame to the next.
        let speeds = zip(tops.dropFirst(), tops).map { $0 - $1 }
        let jerks = zip(speeds.dropFirst(), speeds).map { abs($0 - $1) }
        return ["largestStep": round(speeds.map(abs).max() ?? 0), "backwards": speeds.filter { $0 < -0.5 }.count,
                "meanJerk": round(jerks.reduce(0, +) / Double(max(jerks.count, 1))), "end": tops.last ?? 0]
    }
    await measure("open emails") {
        if let list = list() { scroll(list, to: 0) }
        model.selectedKey = model.navigable.first?.id
        model.openSelected()
        var stacked = 0, moves = 0, slowest = 0.0, jumps = 0
        var worst: [String] = []
        // Where each email came to rest, and how tall it is.
        var tops: [String] = []
        for index in 0..<24 {
            model.stepEmail(1)
            var last: Look?
            var changes = 0
            let began = CFAbsoluteTimeGetCurrent()
            var settledAt = 0.0
            for tick in 0..<50 {
                await ticker.next()
                let seen = look()
                if seen.readers.count > 1 { stacked += 1; if stacked == 1 { report["twoEmailsWere"] = seen.readers.map { "\($0)" } } }
                // A designed email that was already drawn changed height under the reader.
                if let last, !last.cards.isEmpty, last.cards.count == seen.cards.count, last.cards != seen.cards { jumps += 1 }
                if let last, last.cards != seen.cards || abs(last.readerContent - seen.readerContent) > 1 || last.readers.last != seen.readers.last {
                    changes += 1
                    settledAt = (CFAbsoluteTimeGetCurrent() - began) * 1000
                }
                last = seen
                if index == 1, tick == 4 { shot("open-mid"); report["scrollViewsReading"] = scrollViews().map { "\(frame($0)) holds \(Int($0.documentView?.frame.height ?? 0))" } }
            }
            moves += changes
            if let last { tops.append("\(Int(last.readerTop)):\(Int(last.readerContent))") }
            slowest = max(slowest, settledAt)
            if changes > 0 { worst.append("\(index):\(changes)@\(Int(settledAt))ms") }
        }
        return ["framesWithTwoEmails": stacked, "tops": tops.joined(separator: " "), "framesThatMoved": moves, "cardJumps": jumps, "slowestSettleMs": round(slowest), "detail": worst.joined(separator: " ")]
    }
    await measure("emails, held key") {
        for _ in 0..<30 { model.stepEmail(1); await ticker.next(); await ticker.next(); await ticker.next() }
        return [:]
    }
    await measure("archive five and undo") {
        let before = look().listTop
        // Where the next email rests after each one goes.
        var tops: [Int] = []
        for _ in 0..<5 { await model.archive(); for _ in 0..<24 { await ticker.next() }; tops.append(Int(readers().last.map { size.height - frame($0).maxY } ?? -1)) }
        shot("archived")
        model.undoArchive()
        for _ in 0..<40 { await ticker.next() }
        shot("archive-undone")
        return ["tops": tops.map(String.init).joined(separator: " "), "listMoved": round(Double(look().listTop - before))]
    }

    // MARK: Syncs

    model.back()
    await measure("sync, nothing new, scrolled") {
        guard let list = list() else { return ["missing": true] }
        scroll(list, to: 3000)
        for _ in 0..<20 { await ticker.next() }
        Redraws.reset(); meter.reset()
        let before = look()
        for _ in 0..<5 { await service.refreshNow(); for _ in 0..<20 { await ticker.next() } }
        let after = look()
        return ["scrollMoved": round(Double(after.listTop - before.listTop)), "contentGrew": round(Double(after.listHeight - before.listHeight))]
    }
    await measure("sync, four new, scrolled") {
        guard let list = list() else { return ["missing": true] }
        scroll(list, to: 3000)
        for _ in 0..<20 { await ticker.next() }
        shot("sync-before")
        let before = look()
        service.addCrowd(SampleCrowd.arriving..<(SampleCrowd.arriving + 4), now: now)
        for _ in 0..<40 { await ticker.next() }
        shot("sync-after")
        let after = look()
        // Rows went in above: unless the scroll moved by as much as the content grew, what was being read moved.
        return ["scrollMoved": round(Double(after.listTop - before.listTop)), "contentGrew": round(Double(after.listHeight - before.listHeight)),
                "rowsSlidBy": round(Double((after.listHeight - before.listHeight) - (after.listTop - before.listTop)))]
    }
    if let long = model.navigable.first(where: { $0.thread.messages.count > 3 }) { model.open(long.id) }
    await measure("sync while reading") {
        for _ in 0..<60 { await ticker.next() }
        if let list = list() { scroll(list, to: list.contentView.bounds.minY + 300) }
        for _ in 0..<10 { await ticker.next() }
        Redraws.reset(); meter.reset()
        let before = look()
        for _ in 0..<5 { await service.refreshNow(); for _ in 0..<20 { await ticker.next() } }
        let quiet = look()
        if let key = model.openKey { service.receive(on: key, body: "One more thing. Can you send the file again?") }
        for _ in 0..<40 { await ticker.next() }
        shot("reply-after")
        let after = look()
        return ["scrollMoved": round(Double(quiet.readerTop - before.readerTop)), "scrollMovedOnReply": round(Double(after.readerTop - before.readerTop)),
                "contentGrewOnReply": round(Double(after.readerContent - before.readerContent))]
    }
    model.back()

    // MARK: Calendar

    await measure("mail to calendar and back") {
        for step in 0..<6 {
            model.show(step % 2 == 0 ? .calendar : .mail)
            for _ in 0..<45 { await ticker.next() }
        }
        return ["listTopAfter": Double(look().listTop)]
    }
    model.show(.calendar)
    await measure("day, week, month") {
        var each: [String] = []
        for span in [CalendarSpan.day, .week, .month, .week, .day, .week] {
            let before = meter.work.count
            defer { each.append("\(span) \(Int(meter.work.dropFirst(before).max() ?? 0))") }
            calendar.setSpan(span)
            for _ in 0..<40 { await ticker.next() }
            if span == .day { shot("span-day") }
        }
        return ["workOfEach": each.joined(separator: ", ")]
    }
    await measure("step weeks") {
        for step in [1, 1, 1, -1, -1, -1] { calendar.step(step); for _ in 0..<40 { await ticker.next() } }
        return [:]
    }
    await measure("step weeks, held key") {
        for _ in 0..<12 { calendar.step(1); for _ in 0..<4 { await ticker.next() } }
        calendar.showToday()
        return [:]
    }
    await measure("grid scroll, hours") {
        guard let grid = scrollViews().first(where: { frame($0).width > 600 && ($0.documentView?.frame.height ?? 0) > 1000 }) else { return ["missing": true] }
        for step in 0..<120 { await ticker.next(); scroll(grid, to: abs(sin(Double(step) / 20)) * 380) }
        return [:]
    }
    await measure("grid scroll, days") {
        for _ in 0..<120 {
            await ticker.next()
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { calendar.scroll(days: 0.06) }
        }
        calendar.showToday()
        return [:]
    }
    await measure("drag an event") {
        let day = calendar.days[1]
        guard let event = calendar.timed(on: day).map(\.event).first(where: { calendar.canChange($0) }) else { return ["missing": true] }
        for step in 0..<120 {
            await ticker.next()
            calendar.moveChanged(event, translation: CGSize(width: Double(step) * 3, height: Double(step) * 2), columnWidth: calendar.dayWidth, hourHeight: WeekSheet.hourHeight, kind: .move)
        }
        await calendar.moveEnded()
        return [:]
    }
    await measure("resize an event") {
        let day = calendar.days[1]
        guard let event = calendar.timed(on: day).map(\.event).last(where: { calendar.canChange($0) }) else { return ["missing": true] }
        for step in 0..<120 {
            await ticker.next()
            calendar.moveChanged(event, translation: CGSize(width: 0, height: Double(step)), columnWidth: calendar.dayWidth, hourHeight: WeekSheet.hourHeight, kind: .resize)
        }
        await calendar.moveEnded()
        return [:]
    }
    await measure("calendar sync, nothing new") {
        for _ in 0..<4 { await calendar.refresh(); for _ in 0..<20 { await ticker.next() } }
        return [:]
    }
    await measure("open and close an event") {
        let shown = calendar.timed(on: calendar.days[2]).map(\.event)
        for event in shown.prefix(4) { calendar.open(event); for _ in 0..<25 { await ticker.next() } }
        calendar.clickAway()
        return [:]
    }

    // MARK: Sizes

    func resize(_ name: String) async {
        await measure(name) {
            for step in 0..<80 {
                await ticker.next()
                let width = 1440 - abs(sin(Double(step) / 25)) * 300
                window.setContentSize(NSSize(width: width, height: 900))
            }
            window.setContentSize(size)
            return [:]
        }
    }
    await resize("resize the window, calendar")
    model.show(.mail)
    if let first = model.navigable.dropFirst(3).first { model.open(first.id) }
    await resize("resize the window, mail")
    await measure("drag the list's edge") {
        for step in 0..<90 { await ticker.next(); panes.set(.mailListWide, to: 330 + abs(sin(Double(step) / 25)) * 120) }
        return [:]
    }

    window.close()
    guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return 1 }
    do { try data.write(to: file) } catch { return 1 }
    print("wrote \(file.path)")
    return 0
}
