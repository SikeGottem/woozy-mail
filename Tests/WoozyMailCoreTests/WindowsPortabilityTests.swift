// Tests Windows portability across geometry shims, native paths, NTFS quarantine parsing, Windows environment/tool lookup, batch-shim safety, and attachment names.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import WoozyMailCore

@Suite("Windows portability")
struct WindowsPortabilityTests {

    // MARK: - Portable Geometry

    @Test func portableGeometryCoreOperationsAndCodableRoundTrip() throws {
        let point = PortablePoint(x: 12, y: 34)
        let size = PortableSize(width: 100, height: 50)
        let vector = PortableVector(dx: -3, dy: 7)
        let rect = PortableRect(origin: point, size: size)

        #expect(rect.minX == 12 && rect.midX == 62 && rect.maxX == 112)
        #expect(rect.minY == 34 && rect.midY == 59 && rect.maxY == 84)
        #expect(rect.width == 100 && rect.height == 50)
        #expect(!rect.isNull && !rect.isEmpty)

        #expect(PortableRect.zero.isEmpty && !PortableRect.zero.isNull)
        #expect(PortableRect.null.isNull && PortableRect.null.isEmpty)
        #expect(PortableRect.null.width == 0 && PortableRect.null.height == 0)
        #expect(PortableRect.null.minX == .infinity && PortableRect.null.midY == .infinity)

        // Standardization of negative width/height
        let flipped = PortableRect(x: 112, y: 84, width: -100, height: -50)
        #expect(flipped.standardized == rect)
        #expect(flipped == rect)
        #expect(Set([flipped, rect]).count == 1)

        // Offset and inset
        #expect(rect.offsetBy(dx: 8, dy: -4) == PortableRect(x: 20, y: 30, width: 100, height: 50))
        #expect(rect.insetBy(dx: 10, dy: 5) == PortableRect(x: 22, y: 39, width: 80, height: 40))
        #expect(rect.insetBy(dx: 50, dy: 25) == PortableRect(x: 62, y: 59, width: 0, height: 0))
        #expect(rect.insetBy(dx: 51, dy: 0).isNull)
        #expect(PortableRect.null.offsetBy(dx: 5, dy: 5).isNull)
        #expect(PortableRect.null.insetBy(dx: 1, dy: 1).isNull)

        // Containment (half-open point containment)
        #expect(rect.contains(PortablePoint(x: 12, y: 34)))
        #expect(rect.contains(PortablePoint(x: 62, y: 59)))
        #expect(!rect.contains(PortablePoint(x: 112, y: 59)))
        #expect(!rect.contains(PortablePoint(x: 62, y: 84)))
        #expect(!PortableRect.null.contains(point))
        #expect(!PortableRect.zero.contains(PortablePoint.zero))
        #expect(rect.contains(PortableRect(x: 20, y: 40, width: 10, height: 10)))
        #expect(!rect.contains(PortableRect(x: 0, y: 40, width: 50, height: 10)))

        // Intersection, intersects, union
        let overlap = PortableRect(x: 100, y: 60, width: 40, height: 40)
        #expect(rect.intersects(overlap))
        #expect(rect.intersection(overlap) == PortableRect(x: 100, y: 60, width: 12, height: 24))
        #expect(rect.union(overlap) == PortableRect(x: 12, y: 34, width: 128, height: 66))

        let touching = PortableRect(x: 112, y: 34, width: 20, height: 50)
        #expect(!rect.intersects(touching))
        #expect(rect.intersection(touching) == PortableRect(x: 112, y: 34, width: 0, height: 50))

        let disjoint = PortableRect(x: 300, y: 300, width: 10, height: 10)
        #expect(!rect.intersects(disjoint))
        #expect(rect.intersection(disjoint).isNull)
        #expect(PortableRect.null.union(rect) == rect)
        #expect(rect.union(.null) == rect)
        #expect(PortableRect.null.union(.null).isNull)

        // Codable round-trip
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(PortablePoint.self, from: encoder.encode(point)) == point)
        #expect(try decoder.decode(PortableSize.self, from: encoder.encode(size)) == size)
        #expect(try decoder.decode(PortableVector.self, from: encoder.encode(vector)) == vector)
        #expect(try decoder.decode(PortableRect.self, from: encoder.encode(rect)) == rect)
    }

    #if canImport(CoreGraphics)
    @Test func portableRectMatchesCoreGraphicsAcrossEdgeCases() {
        let samples: [(PortableRect, CGRect)] = [
            (PortableRect(x: 0, y: 0, width: 100, height: 80), CGRect(x: 0, y: 0, width: 100, height: 80)),
            (PortableRect(x: 50, y: 40, width: 100, height: 80), CGRect(x: 50, y: 40, width: 100, height: 80)),
            (PortableRect(x: 100, y: 0, width: 20, height: 80), CGRect(x: 100, y: 0, width: 20, height: 80)),
            (PortableRect(x: 200, y: 200, width: 30, height: 30), CGRect(x: 200, y: 200, width: 30, height: 30)),
            (PortableRect(x: 80, y: 60, width: -40, height: -20), CGRect(x: 80, y: 60, width: -40, height: -20)),
            (PortableRect(x: 10, y: 10, width: 0, height: 20), CGRect(x: 10, y: 10, width: 0, height: 20)),
            (PortableRect(x: 100, y: 10, width: 0, height: 20), CGRect(x: 100, y: 10, width: 0, height: 20)),
            (PortableRect(x: 0, y: 10, width: 0, height: 20), CGRect(x: 0, y: 10, width: 0, height: 20)),
            (PortableRect(x: 100, y: 80, width: 0, height: 0), CGRect(x: 100, y: 80, width: 0, height: 0)),
            (.zero, .zero),
            (.null, .null),
        ]

        func assertSame(_ p: PortableRect, _ c: CGRect, _ label: String) {
            #expect(p.isNull == c.isNull, "\(label): isNull")
            #expect(p.isEmpty == c.isEmpty, "\(label): isEmpty")
            if !p.isNull {
                #expect(p.minX == Double(c.minX), "\(label): minX")
                #expect(p.midX == Double(c.midX), "\(label): midX")
                #expect(p.maxX == Double(c.maxX), "\(label): maxX")
                #expect(p.minY == Double(c.minY), "\(label): minY")
                #expect(p.midY == Double(c.midY), "\(label): midY")
                #expect(p.maxY == Double(c.maxY), "\(label): maxY")
                #expect(p.width == Double(c.width), "\(label): width")
                #expect(p.height == Double(c.height), "\(label): height")
            }
        }

        let probePoints: [(Double, Double)] = [(0, 0), (50, 40), (100, 80), (10, 10), (-5, -5)]
        for (i, (p, c)) in samples.enumerated() {
            assertSame(p, c, "sample \(i)")
            assertSame(p.standardized, c.standardized, "standardized \(i)")
            assertSame(p.offsetBy(dx: 7, dy: -3), c.offsetBy(dx: 7, dy: -3), "offset \(i)")
            assertSame(p.insetBy(dx: 5, dy: 5), c.insetBy(dx: 5, dy: 5), "inset5 \(i)")
            assertSame(p.insetBy(dx: 60, dy: 60), c.insetBy(dx: 60, dy: 60), "inset60 \(i)")
            for (px, py) in probePoints {
                #expect(p.contains(PortablePoint(x: px, y: py)) == c.contains(CGPoint(x: px, y: py)), "contains point \(i)")
            }
            for (j, (p2, c2)) in samples.enumerated() {
                #expect((p == p2) == (c == c2), "eq \(i),\(j)")
                #expect(p.intersects(p2) == c.intersects(c2), "intersects \(i),\(j)")
                #expect(p.contains(p2) == c.contains(c2), "contains rect \(i),\(j)")
                assertSame(p.intersection(p2), c.intersection(c2), "intersection \(i),\(j)")
                assertSame(p.union(p2), c.union(c2), "union \(i),\(j)")
            }
        }
    }
    #endif

    // MARK: - Platform Paths

    @Test func windowsPathNormalizationAndHomeLookup() throws {
        #expect(PlatformPaths.normalizeWindowsFilePath("/C:/Users/ethan/mail.db") == "C:/Users/ethan/mail.db")
        #expect(PlatformPaths.normalizeWindowsFilePath("/d:\\Work\\file.txt") == "d:\\Work\\file.txt")
        #expect(PlatformPaths.normalizeWindowsFilePath("C:\\Users\\ethan\\mail.db") == "C:\\Users\\ethan\\mail.db")
        #expect(PlatformPaths.normalizeWindowsFilePath("//server/share/file.txt") == "//server/share/file.txt")
        #expect(PlatformPaths.normalizeWindowsFilePath("/Users/ethan/mail.db") == "/Users/ethan/mail.db")
        #expect(PlatformPaths.normalizeWindowsFilePath("/") == "/")

        #expect(PlatformPaths.windowsHomeDirectory(
            environment: ["HOME": "/c/Users/msys", "USERPROFILE": "C:\\Users\\ethan"],
            fallback: "C:\\Fallback"
        ) == "C:\\Users\\ethan")
        #expect(PlatformPaths.windowsHomeDirectory(
            environment: ["userprofile": "C:\\Users\\ethan"],
            fallback: "C:\\Fallback"
        ) == "C:\\Users\\ethan")
        #expect(PlatformPaths.windowsHomeDirectory(
            environment: ["USERPROFILE": "   "],
            fallback: "C:\\Fallback"
        ) == "C:\\Fallback")

        let env = ["Path": "C:\\Windows\\System32", "LocalAppData": "C:\\Users\\ethan\\AppData\\Local"]
        #expect(PlatformPaths.environmentValue("PATH", in: env, caseInsensitive: true) == "C:\\Windows\\System32")
        #expect(PlatformPaths.environmentValue("PATH", in: env, caseInsensitive: false) == nil)
        #expect(PlatformPaths.environmentValue("LOCALAPPDATA", in: env, caseInsensitive: true) == "C:\\Users\\ethan\\AppData\\Local")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-paths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("probe.bin")
        try Data("hello-world".utf8).write(to: file)
        #expect(PlatformPaths.fileSize(atPath: file.nativeFilePath) == 11)
    }

    // MARK: - Quarantine (Windows NTFS ADS + Live Round-Trip)

    @Test func windowsQuarantineStreamPathAndParsing() throws {
        #expect(try Quarantine.windowsZoneStreamPath(forNativePath: "C:\\Users\\ethan\\invoice.pdf")
                == "C:\\Users\\ethan\\invoice.pdf:Zone.Identifier")
        #expect(try Quarantine.windowsZoneStreamPath(forNativePath: "\\\\fileserver\\share\\invoice.pdf")
                == "\\\\fileserver\\share\\invoice.pdf:Zone.Identifier")

        #expect(throws: MailError.self) {
            _ = try Quarantine.windowsZoneStreamPath(forNativePath: "")
        }
        #expect(throws: MailError.self) {
            _ = try Quarantine.windowsZoneStreamPath(forNativePath: "C:\\Users\\ethan\\invoice.pdf:evil")
        }
        #expect(throws: MailError.self) {
            _ = try Quarantine.windowsZoneStreamPath(forNativePath: "relative:stream")
        }

        #expect(Quarantine.windowsZonePayload == "[ZoneTransfer]\r\nZoneId=3\r\n")
        #expect(Quarantine.containsWindowsInternetZone(Quarantine.windowsZonePayload))
        #expect(Quarantine.containsWindowsInternetZone("[zonetransfer]\nZoneId = 3\nHostUrl=about:internet\n"))
        #expect(Quarantine.containsWindowsInternetZone("[ZoneTransfer]\r\nZoneId=4\r\n"))
        #expect(!Quarantine.containsWindowsInternetZone("[ZoneTransfer]\r\nZoneId=2\r\n"))
        #expect(!Quarantine.containsWindowsInternetZone("[ZoneTransfer]\r\nZoneId=0\r\n"))
        #expect(!Quarantine.containsWindowsInternetZone("[OtherSection]\r\nZoneId=3\r\n"))
        #expect(!Quarantine.containsWindowsInternetZone("ZoneId=3\r\n"))
        #expect(!Quarantine.containsWindowsInternetZone(""))
    }

    @Test func quarantineRoundTripOnCurrentPlatform() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-quarantine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("attachment.txt")
        try Data("untrusted payload".utf8).write(to: file)
        #expect(!Quarantine.isMarked(file))
        try Quarantine.mark(file)
        #if canImport(CoreServices) || os(Windows)
        #expect(Quarantine.isMarked(file))
        #endif

        let missing = dir.appendingPathComponent("does-not-exist.txt")
        #if canImport(CoreServices) || os(Windows)
        #expect(throws: Error.self) {
            try Quarantine.mark(missing)
        }
        #endif
    }

    // MARK: - Windows Environment, Tool Discovery, and Batch-Shim Safety

    @Test func windowsEnvironmentPreservesPathCasingAndUsesSemicolons() {
        let base = [
            "Path": "C:\\Windows\\System32;C:\\Tools",
            "PATH": "C:\\DuplicateShouldCollapse",
            "USERPROFILE": "C:\\Users\\ethan",
            "LOCALAPPDATA": "C:\\Users\\ethan\\AppData\\Local",
            "APPDATA": "C:\\Users\\ethan\\AppData\\Roaming",
        ]
        let extra = WindowsEnvironment.defaultExtraPaths(environment: base, appDirectory: "C:\\Program Files\\WoozyMail")
        let merged = WindowsEnvironment.merged(
            base: base,
            extraPaths: extra,
            timeZone: "Australia/Sydney",
            overrides: ["WOOZY_FLAG": "1", "tz": "UTC"]
        )

        #expect(merged["PATH"] == nil, "duplicate PATH key collapsed into existing Path key")
        let pathValue = merged["Path"] ?? ""
        #expect(pathValue.contains(";"))
        #expect(!pathValue.contains("/opt/homebrew/bin"))
        #expect(pathValue.hasPrefix("C:\\Program Files\\WoozyMail;C:\\Users\\ethan\\.local\\bin;C:\\Users\\ethan\\AppData\\Local\\Microsoft\\WinGet\\Links;"))
        #expect(pathValue.contains("C:\\Windows\\System32"))
        #expect(merged["TZ"] == "UTC", "case-insensitive override updates TZ")
        #expect(merged["tz"] == nil)
        #expect(merged["WOOZY_FLAG"] == "1")
    }

    @Test func windowsToolSearchPrefersExeAndSearchesPathAndUserDirs() {
        let env = [
            "USERPROFILE": "C:\\Users\\ethan",
            "LOCALAPPDATA": "C:\\Users\\ethan\\AppData\\Local",
            "APPDATA": "C:\\Users\\ethan\\AppData\\Roaming",
            "Path": "\"C:\\Custom Tools\";C:\\Windows\\System32",
        ]

        // Prefers .exe over .cmd in the same folder
        let filesBoth: Set<String> = [
            "c:\\users\\ethan\\appdata\\roaming\\npm\\claude.cmd",
            "c:\\users\\ethan\\appdata\\roaming\\npm\\claude.exe",
        ]
        let foundPreferExe = WindowsToolSearch.find(
            "claude",
            extra: [],
            environment: env,
            appDirectory: nil,
            isExecutableFile: { filesBoth.contains($0.lowercased()) }
        )
        #expect(foundPreferExe == "C:\\Users\\ethan\\AppData\\Roaming\\npm\\claude.exe")

        // Finds tool in %USERPROFILE%\.local\bin
        let localBinFiles: Set<String> = ["c:\\users\\ethan\\.local\\bin\\gog.exe"]
        let foundLocalBin = WindowsToolSearch.find(
            "gog",
            extra: [],
            environment: env,
            appDirectory: nil,
            isExecutableFile: { localBinFiles.contains($0.lowercased()) }
        )
        #expect(foundLocalBin == "C:\\Users\\ethan\\.local\\bin\\gog.exe")

        // Finds tool in quoted Path entry with .cmd fallback
        let customPathFiles: Set<String> = ["c:\\custom tools\\mytool.cmd"]
        let foundPathCmd = WindowsToolSearch.find(
            "mytool",
            extra: [],
            environment: env,
            appDirectory: nil,
            isExecutableFile: { customPathFiles.contains($0.lowercased()) }
        )
        #expect(foundPathCmd == "C:\\Custom Tools\\mytool.cmd")

        // Respects explicit case-insensitive extension without doubling .exe
        let explicitExtFiles: Set<String> = ["c:\\custom tools\\gog.exe"]
        let foundExplicit = WindowsToolSearch.find(
            "gog.EXE",
            extra: [],
            environment: env,
            appDirectory: nil,
            isExecutableFile: { explicitExtFiles.contains($0.lowercased()) }
        )
        #expect(foundExplicit == "C:\\Custom Tools\\gog.EXE")

        // Searches extra directory entries before system Path
        let extraDirFiles: Set<String> = [
            "c:\\override\\gog.exe",
            "c:\\custom tools\\gog.exe",
        ]
        let foundExtra = WindowsToolSearch.find(
            "gog",
            extra: ["C:\\Override"],
            environment: env,
            appDirectory: nil,
            isExecutableFile: { extraDirFiles.contains($0.lowercased()) },
            isDirectory: { $0.lowercased() == "c:\\override" }
        )
        #expect(foundExtra == "C:\\Override\\gog.exe")
    }

    @Test func windowsBatchDefenseUnwrapsNpmShimAndBlocksShellInjection() throws {
        let shimPath = "C:\\Users\\ethan\\AppData\\Roaming\\npm\\claude.cmd"
        let cliPath = "C:\\Users\\ethan\\AppData\\Roaming\\npm\\node_modules\\@anthropic-ai\\claude-code\\cli.js"
        let npmShim = """
        @ECHO off
        SET dp0=%~dp0
        "%_prog%"  "%dp0%\\node_modules\\@anthropic-ai\\claude-code\\cli.js" %*
        """

        // Unwraps npm shim to node.exe + cli.js so untrusted arguments never reach cmd.exe
        let unwrapped = try WindowsBatchDefense.resolve(
            executable: shimPath,
            arguments: ["--print", "hello & calc.exe | %PATH%"],
            readText: { $0 == shimPath ? npmShim : nil },
            fileExists: { $0.lowercased() == cliPath.lowercased() },
            findNode: { "C:\\Program Files\\nodejs\\node.exe" }
        )
        #expect(unwrapped.executable == "C:\\Program Files\\nodejs\\node.exe")
        #expect(unwrapped.arguments == [cliPath, "--print", "hello & calc.exe | %PATH%"])

        // Prefers sibling .exe if present alongside .cmd
        let siblingExe = "C:\\Users\\ethan\\AppData\\Roaming\\npm\\claude.exe"
        let preferredSibling = try WindowsBatchDefense.resolve(
            executable: shimPath,
            arguments: ["--version"],
            readText: { _ in nil },
            fileExists: { $0.lowercased() == siblingExe.lowercased() },
            findNode: { nil }
        )
        #expect(preferredSibling.executable == siblingExe)
        #expect(preferredSibling.arguments == ["--version"])

        // Unwrapped plain batch script rejects cmd.exe shell metacharacters
        #expect(throws: MailError.self) {
            _ = try WindowsBatchDefense.resolve(
                executable: "C:\\Tools\\custom.bat",
                arguments: ["safe", "evil&whoami"],
                readText: { _ in "@echo off\r\necho %*\r\n" },
                fileExists: { _ in false },
                findNode: { nil }
            )
        }

        // Non-unwrappable batch scripts are strictly refused (never routed through cmd.exe)
        #expect(throws: MailError.self) {
            _ = try WindowsBatchDefense.resolve(
                executable: "C:\\Tools\\custom.bat",
                arguments: ["--status", "plain-arg"],
                readText: { _ in "@echo off\r\necho %*\r\n" },
                fileExists: { _ in false },
                findNode: { nil }
            )
        }

        // Batch argument validator rejects expanded cmd.exe metacharacters and trailing backslash
        for badArg in ["evil&whoami", "break)out", "cmd;next", "a=b", "back`tick", "trail\\", "ctrl\u{07}bell"] {
            #expect(throws: MailError.self) {
                try WindowsBatchDefense.validateBatchArguments([badArg])
            }
        }

        // Native .exe passes all arguments verbatim without restriction
        let nativeExe = try WindowsBatchDefense.resolve(
            executable: "C:\\Tools\\gog.exe",
            arguments: ["gmail", "search", "subject:\"a & b | %c%\""],
            readText: { _ in nil },
            fileExists: { _ in false },
            findNode: { nil }
        )
        #expect(nativeExe.executable == "C:\\Tools\\gog.exe")
        #expect(nativeExe.arguments == ["gmail", "search", "subject:\"a & b | %c%\""])
    }

    // MARK: - Attachment Name Hardening & Profile Persistence

    @Test func attachmentNamesSanitizeWindowsForbiddenCharactersAndReservedNames() {
        #expect(AttachmentNames.safe("foo?bar*<baz>\"|q.txt") == "foobarbazq.txt")
        #expect(AttachmentNames.safe("report.pdf.") == "report.pdf")
        #expect(AttachmentNames.safe("notes.txt   ") == "notes.txt")
        #expect(AttachmentNames.safe("CON.pdf") == "_CON.pdf")
        #expect(AttachmentNames.safe("nul") == "_nul")
        #expect(AttachmentNames.safe("lpt1.txt") == "_lpt1.txt")
        #expect(AttachmentNames.safe("COM9.csv") == "_COM9.csv")
        #expect(AttachmentNames.safe("C:\\Users\\evil\\AUX.docx ") == "_AUX.docx")
        #expect(AttachmentNames.safe("console.pdf") == "console.pdf")
        #expect(AttachmentNames.safe("null.txt") == "null.txt")
        #expect(AttachmentNames.safe("<>|?*") == "attachment")
        #expect(AttachmentNames.safe(". ..") == "attachment")
        #expect(AttachmentNames.safe("CON\u{202E}.txt") == "_CON.txt")
        #expect(AttachmentNames.safe(". .CON .") == "_CON")
    }

    @Test func voiceProfileSavesOverwritesAndLeavesNoTempArtifacts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-profile-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let nested = dir.appendingPathComponent("nested", isDirectory: true)
        let url = nested.appendingPathComponent("profile.json")
        let first = VoiceProfile.suggested(fullName: "Ethan Wu")
        try first.save(to: url)
        #expect(VoiceProfile.load(from: url) == first)

        let second = VoiceProfile.suggested(fullName: "Alex Chen")
        try second.save(to: url)
        #expect(VoiceProfile.load(from: url) == second)

        let entries = try FileManager.default.contentsOfDirectory(atPath: nested.nativeFilePath)
        #expect(entries == ["profile.json"])
    }

    @Test func briefV014FieldsRoundTripAndDecodeLegacyCacheCleanly() throws {
        let brief = Brief(
            threadKey: "gmail:a@example.com/t1",
            messageID: "m1",
            kind: .fyi,
            ask: "Spring sale announcement",
            want: "Promotional discount offer.",
            directions: [],
            task: SuggestedTask(title: "Review sale", priority: .low),
            label: .promo,
            importance: .low,
            noiseConfidence: 0.94,
            needsReplyConfidence: 0.03,
            generatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let data = try JSONEncoder().encode(brief)
        let decoded = try JSONDecoder().decode(Brief.self, from: data)
        #expect(decoded == brief)
        #expect(decoded.label == .promo)
        #expect(decoded.importance == .low)
        #expect(decoded.noiseConfidence == 0.94)
        #expect(decoded.needsReplyConfidence == 0.03)

        // Legacy v0.10 cached brief JSON (without label/importance/confidence keys) must still decode.
        let legacyJSON = """
        {
            "threadKey": "gmail:a@example.com/t0",
            "messageID": "m0",
            "kind": "needsYou",
            "ask": "Confirm time",
            "want": "Pick a slot.",
            "directions": ["Works for me"],
            "task": {"title": "Reply", "priority": "medium"},
            "generatedAt": 1800000000
        }
        """
        let legacy = try JSONDecoder().decode(Brief.self, from: Data(legacyJSON.utf8))
        #expect(legacy.threadKey == "gmail:a@example.com/t0")
        #expect(legacy.label == nil)
        #expect(legacy.importance == nil)
        #expect(legacy.noiseConfidence == nil)
        #expect(legacy.needsReplyConfidence == nil)

        for label in BriefLabel.allCases {
            #expect(!label.displayName.isEmpty)
            #expect(!label.symbolName.isEmpty)
        }
        #expect(BriefImportance.allCases == [.high, .normal, .low])

        let ctx = DraftContext(
            facts: ["Free at 2pm"],
            greeting: "Hey",
            signOff: "Cheers,\nEthan",
            history: ["[2026-12-01] \"Launch\" — Agreed on Friday"],
            voiceSamples: ["Sounds good — see you at 2pm."]
        )
        #expect(ctx.history.count == 1)
        #expect(ctx.voiceSamples.count == 1)
    }

    @Test func windowsCommandLineQuotingAndUnicodeEnvironmentBlock() {
        // MSVCRT CommandLineToArgvW quoting rules (zero shell invocation)
        #expect(WindowsCommandLine.quote("plain") == "plain")
        #expect(WindowsCommandLine.quote("") == "\"\"")
        #expect(WindowsCommandLine.quote("hello world") == "\"hello world\"")
        #expect(WindowsCommandLine.quote("a\"b") == "\"a\\\"b\"")
        #expect(WindowsCommandLine.quote("C:\\Program Files\\") == "\"C:\\Program Files\\\\\"")
        #expect(WindowsCommandLine.quote("say \\\"hi\\\"") == "\"say \\\\\\\"hi\\\\\\\"\"")
        let formatted = WindowsCommandLine.format(
            executable: "C:\\Program Files\\Tool\\gog.exe",
            arguments: ["gmail", "search", "subject:\"hello world\"", ""]
        )
        #expect(formatted == "\"C:\\Program Files\\Tool\\gog.exe\" gmail search \"subject:\\\"hello world\\\"\" \"\"")

        // Win32 CREATE_UNICODE_ENVIRONMENT block: deduplicated, skips empty/invalid keys, ordinal case-insensitive sorted, double-NUL terminated
        let block = WindowsEnvironment.buildUnicodeBlock([
            "Z_VAR": "last",
            "a_var": "first",
            "": "skip-empty",
            "BAD=KEY": "skip-equals",
            "Path": "C:\\Windows",
            "PATH": "C:\\Override",
        ])
        #expect(block.count >= 2 && block[block.count - 1] == 0 && block[block.count - 2] == 0)
        let entries = block.split(separator: 0).map { String(decoding: $0, as: UTF16.self) }
        #expect(entries.count == 3)
        #expect(entries[0] == "a_var=first")
        #expect(entries[1].lowercased().hasPrefix("path="))
        #expect(entries[2] == "Z_VAR=last")
    }

    @Test func bodyHTMLRenderTracksBlockedPixelsAndImages() {
        let html = """
        <table width="100%"><tr><td>
        <table width="600"><tr><td>
        <table width="100%"><tr><td>
          <img src="https://cdn.example/hero.png" width="500" height="200">
          <img src="https://track.example/pixel.gif" width="1" height="1">
          <img src="https://track.example/hidden.png" style="display:none">
        </td></tr></table>
        </td></tr></table>
        </td></tr></table>
        """

        let blocked = BodyHTML.render(for: html, loadRemoteImages: false, blockTrackers: true)
        #expect(blocked.isDesigned)
        #expect(blocked.hasWebPictures)
        #expect(blocked.trackersBlocked == 2)
        #expect(blocked.blockedImageCount == 1)
        #expect(!blocked.sanitizedHtml.contains("pixel.gif"))
        #expect(blocked.sanitizedHtml.contains("img-src data:"))
        #expect(!blocked.sanitizedHtml.contains("img-src https: data:"))

        let allowedImages = BodyHTML.render(for: html, loadRemoteImages: true, blockTrackers: true)
        #expect(allowedImages.trackersBlocked == 2)
        #expect(allowedImages.blockedImageCount == 0)
        #expect(allowedImages.sanitizedHtml.contains("img-src https: data:"))

        let keepTrackers = BodyHTML.render(for: html, loadRemoteImages: false, blockTrackers: false)
        #expect(keepTrackers.trackersBlocked == 0)
        #expect(keepTrackers.blockedImageCount == 3)
        #expect(keepTrackers.sanitizedHtml.contains("pixel.gif"))
    }

    #if !os(Windows)
    @Test func processRunnerReplacesEnvironmentAndSetsWorkingDirectory() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-iso-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let runner = ProcessRunner()
        let envResult = try await runner.run(
            "/usr/bin/env",
            [],
            stdin: nil,
            environment: ["WOOZY_ONLY": "clean-value"],
            replaceEnvironment: true,
            workingDirectory: scratch,
            timeout: 10
        )
        #expect(envResult.succeeded)
        let lines = Set(envResult.stdout.split(whereSeparator: \.isNewline).map(String.init))
        #expect(lines.contains("WOOZY_ONLY=clean-value"))
        #expect(!lines.contains(where: { $0.hasPrefix("PATH=") }))
        #expect(!lines.contains(where: { $0.hasPrefix("ANTHROPIC_API_KEY=") }))

        let pwdResult = try await runner.run(
            "/bin/pwd",
            [],
            stdin: nil,
            environment: [:],
            replaceEnvironment: true,
            workingDirectory: scratch,
            timeout: 10
        )
        #expect(pwdResult.succeeded)
        let actual = URL(fileURLWithPath: pwdResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath().path
        let expected = scratch.resolvingSymlinksInPath().path
        #expect(actual == expected)
    }
    #endif
}
