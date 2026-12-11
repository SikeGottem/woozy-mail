// Tests the failure log: lines carry no addresses and no ids, a fault that repeats is folded into a count, and the file is private and starts afresh when it grows.
import Foundation
import Testing
@testable import WoozyMailCore

/// Collects lines.
private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    func add(_ line: String) { lock.withLock { all.append(line) } }
    /// Without the leading time, which is 19 characters and a space.
    var texts: [String] { lock.withLock { all.map { String($0.dropFirst(20)) } } }
    var raw: [String] { lock.withLock { all } }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

@Suite struct LogTests {
    @Test func addressesAreTakenOutAndTheLineIsShort() {
        #expect(Log.scrub("Gmail is signed out for alex.w@example.com. Run: gog auth add alex.w@example.com")
                == "Gmail is signed out for <address>. Run: gog auth add <address>")
        #expect(Log.scrub("first line\n  second line\n") == "first line second line")
        #expect(Log.scrub(String(repeating: "x", count: 500)).count == 301)
    }

    @Test func aCommandIsNamedWithoutWhatItWasRunOn() {
        #expect(Log.verb(["gmail", "thread", "get", "18c2f0a9b1", "--json"]) == "gmail thread get")
        #expect(Log.verb(["gmail", "search", "in:inbox", "--max", "50"]) == "gmail search")
        #expect(Log.verb(["gmail", "send", "--to=a@b.example", "--subject=Secret plans"]) == "gmail send")
        #expect(Log.verb(["calendar", "update", "--account=a@b.example", "--", "cal", "ev"]) == "calendar update")
        #expect(Log.verb(["gmail", "search", "--", "from:maren invoice"]) == "gmail search")
    }

    @Test func aLineHasTheSydneyTimeAndTheArea() {
        let lines = Lines(), clock = Clock()
        let writer = LogWriter(clock: { clock.now })
        writer.set { lines.add($0) }
        writer.write("[sync] Personal was not read: timed out")
        #expect(lines.raw.first?.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} \[sync\] Personal was not read: timed out$"#, options: .regularExpression) != nil)
    }

    @Test func aFaultThatRepeatsIsFoldedIntoACount() {
        let lines = Lines(), clock = Clock()
        let writer = LogWriter(clock: { clock.now })
        writer.set { lines.add($0) }
        for _ in 0..<5 {
            writer.write("[sync] Personal was not read: signed out")
            clock.advance(30)
        }
        #expect(lines.texts == ["[sync] Personal was not read: signed out"], "written once while it keeps happening")
        writer.write("[send] reply not sent: Gmail said no.")
        #expect(lines.texts.count == 3)
        #expect(lines.texts[1].contains("the line above came 4 more times"))
        #expect(lines.texts[2] == "[send] reply not sent: Gmail said no.")

        // Still failing ten minutes on: it is said again, so a long outage shows its length.
        writer.write("[sync] Personal was not read: signed out")
        clock.advance(LogWriter.fold + 1)
        writer.write("[sync] Personal was not read: signed out")
        #expect(lines.texts.suffix(2) == ["[sync] Personal was not read: signed out", "[sync] Personal was not read: signed out"])
    }

    @Test func nothingIsWrittenUntilAPlaceIsNamed() {
        let lines = Lines()
        let writer = LogWriter()
        writer.write("[app] before")
        writer.set { lines.add($0) }
        writer.write("[app] after")
        writer.set(nil)
        writer.write("[app] off again")
        #expect(lines.texts == ["[app] after"])
    }

    @Test func theFileIsPrivateAppendsAndStartsAfreshWhenItGrows() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-log-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("nested/woozy-mail.log")
        let file = LogFile(url: url, maxBytes: 200)
        file.append("one")
        file.append("two")
        #expect(try String(contentsOf: url, encoding: .utf8) == "one\ntwo\n")
        #if !os(Windows)
        let mode = try FileManager.default.attributesOfItem(atPath: url.nativeFilePath)[.posixPermissions] as? NSNumber
        #expect(mode?.int16Value == 0o600)
        #endif

        for index in 0..<30 { file.append("line \(index) " + String(repeating: "x", count: 20)) }
        let old = url.appendingPathExtension("1")
        #expect(FileManager.default.fileExists(atPath: old.nativeFilePath), "the one before is kept beside it")
        let size = PlatformPaths.fileSize(atPath: url.nativeFilePath) ?? 0
        #expect(size < 400, "and the current one starts small again")
        #if !os(Windows)
        let newMode = try FileManager.default.attributesOfItem(atPath: url.nativeFilePath)[.posixPermissions] as? NSNumber
        #expect(newMode?.int16Value == 0o600)
        #endif
    }
}
