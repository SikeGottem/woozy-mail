// Test-only performance probe: logs display-link frame gaps, long main run-loop turns, timed sections and demo markers to WOOZY_TODO_FRAME_LOG.
import AppKit
import QuartzCore

/// Only ever made for a test instance (WOOZY_TODO_DB set) that names a log. Nothing here runs, or costs anything, in his app.
///
/// Lines, all times in CACurrentMediaTime seconds:
///   F <t> <gap ms> <link gap ms>   one display-link callback: wall gap since the last callback, and the gap between the link's own vsync stamps
///   B <t> <ms>                     a main run-loop turn that was busy for 2 ms or more (start time, length)
///   S <t> <label> <ms>             a timed section of main-thread work
///   M <t> <text>                   a demo marker
@MainActor
final class FrameProbe: NSObject {
    static private(set) var shared: FrameProbe?

    static func startIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["WOOZY_TODO_DB"] != nil, let path = environment["WOOZY_TODO_FRAME_LOG"], !path.isEmpty, shared == nil else { return }
        let probe = FrameProbe(path: path)
        shared = probe
        probe.start()
    }

    /// Times `work` when the probe is running; otherwise just runs it.
    @inline(__always)
    static func section<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        guard let probe = shared else { return try work() }
        let start = CACurrentMediaTime()
        defer { probe.lines.append(String(format: "S %.6f %@ %.3f", start, label, (CACurrentMediaTime() - start) * 1000)) }
        return try work()
    }

    static func count(_ label: String) {
        shared?.lines.append(String(format: "S %.6f %@ 0", CACurrentMediaTime(), label))
    }

    private let path: String
    private var lines: [String] = []
    private var link: CADisplayLink?
    private var lastCallback: CFTimeInterval = 0
    private var lastStamp: CFTimeInterval = 0
    private var observer: CFRunLoopObserver?
    private var turnStart: CFTimeInterval = 0
    private var flushTimer: Timer?

    private init(path: String) {
        self.path = path
        super.init()
        FileManager.default.createFile(atPath: path, contents: nil)
    }

    private func start() {
        // The screen's link runs whatever the window's place, so a test window off every display is still timed. It fires on the main
        // run loop, so a stalled main thread shows as a late callback and skipped vsyncs.
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let link = screen.displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        lines.append(String(format: "M %.6f PROBE maxFPS=%d", CACurrentMediaTime(), screen.maximumFramesPerSecond))

        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue,
                                                          true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.runLoop(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
        turnStart = CACurrentMediaTime()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.flush() } }
        RunLoop.main.add(timer, forMode: .common)
        flushTimer = timer
    }

    private func runLoop(_ activity: CFRunLoopActivity) {
        let now = CACurrentMediaTime()
        if activity == .afterWaiting {
            turnStart = now
        } else {
            let busy = (now - turnStart) * 1000
            if busy >= 2 { lines.append(String(format: "B %.6f %.3f", turnStart, busy)) }
            turnStart = now
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if lastCallback > 0 {
            lines.append(String(format: "F %.6f %.3f %.3f", now, (now - lastCallback) * 1000, (link.timestamp - lastStamp) * 1000))
        }
        lastCallback = now
        lastStamp = link.timestamp
    }

    func mark(_ text: String) {
        lines.append(String(format: "M %.6f %@", CACurrentMediaTime(), text))
        if text == "DONE" { flush() }
    }

    func flush() {
        guard !lines.isEmpty, let handle = FileHandle(forWritingAtPath: path) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
        try? handle.close()
        lines.removeAll(keepingCapacity: true)
    }
}
