// Portable JSON persistence for preferences, voice profile, scheduled sends, unsent drafts, handled marks, step labels, and non-secret account metadata under $WOOZY_MAIL_HOME (or in-memory for --demo).
import Foundation
#if os(Windows)
import CWinSecurity
import WinSDK
#endif
import WoozyMailCore
import WoozyMailIMAP
import WoozyMailLocal
import WoozyMailOutlook

/// Windows-safe JSONSerialization value extractors (guards against NSNumber 0/1 matching `is Bool` on Windows).
enum BridgeJSON {
    static func boolValue(_ raw: Any?) -> Bool? {
        guard let raw else { return nil }
        if type(of: raw) == Bool.self, let b = raw as? Bool { return b }
        if let num = raw as? NSNumber {
            let code = num.objCType.pointee
            if code == 66 || code == 99 { // 'B' (C++ bool) or 'c' (ObjC BOOL)
                return num.boolValue
            }
            return nil
        }
        return nil
    }

    static func intValue(_ raw: Any?) -> Int? {
        guard let raw else { return nil }
        if boolValue(raw) != nil { return nil }
        if let i = raw as? Int { return i }
        if let num = raw as? NSNumber { return num.intValue }
        return nil
    }
}

// MARK: - Private Atomic File Writer (POSIX 0600 / Windows Owner-Only DACL)

enum BridgeFiles {
    /// Writes `data` atomically to `url` with private current-user permissions (0600 POSIX / protected owner-only DACL on Windows).
    static func writePrivately(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temp = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        #if os(Windows)
        try writePrivatelyWindows(data, temp: temp, destination: url)
        #else
        let fd = open(temp.nativeFilePath, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw MailError("Could not create private file \(url.lastPathComponent).") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: url.nativeFilePath) {
                try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.nativeFilePath)
                _ = try manager.replaceItemAt(url, withItemAt: temp, options: [.usingNewMetadataOnly])
            } else {
                try manager.moveItem(at: temp, to: url)
            }
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.nativeFilePath)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        #endif
    }

    #if os(Windows)
    private static func currentUserSIDString() -> String? {
        var token: HANDLE? = nil
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var needed: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &needed)
        guard needed > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(needed))
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            GetTokenInformation(token, TokenUser, raw.baseAddress, needed, &needed)
        }
        guard ok else { return nil }
        return buffer.withUnsafeBytes { raw -> String? in
            guard raw.count >= MemoryLayout<TOKEN_USER>.size else { return nil }
            let tokenUser = raw.loadUnaligned(as: TOKEN_USER.self)
            guard let sid = tokenUser.User.Sid else { return nil }
            var sidStrPtr: UnsafeMutablePointer<WCHAR>? = nil
            guard ConvertSidToStringSidW(sid, &sidStrPtr), let sidStrPtr else { return nil }
            defer { LocalFree(sidStrPtr) }
            return String(decodingCString: sidStrPtr, as: UTF16.self)
        }
    }

    private static func writePrivatelyWindows(_ data: Data, temp: URL, destination: URL) throws {
        let sddl = currentUserSIDString().map { "D:P(A;;FA;;;\($0))(A;;FA;;;SY)" } ?? "D:P(A;;FA;;;OW)(A;;FA;;;SY)"
        var sd: UnsafeMutableRawPointer? = nil
        let sdOK: Bool = sddl.withCString(encodedAs: UTF16.self) { ptr in
            ConvertStringSecurityDescriptorToSecurityDescriptorW(ptr, DWORD(SDDL_REVISION_1), &sd, nil)
        }
        guard sdOK, let sd else { throw MailError("Could not create security descriptor for \(destination.lastPathComponent).") }
        defer { LocalFree(sd) }

        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        sa.lpSecurityDescriptor = sd
        sa.bInheritHandle = false

        let tempW: [WCHAR] = Array(temp.nativeFilePath.replacingOccurrences(of: "/", with: "\\").utf16) + [0]
        let destW: [WCHAR] = Array(destination.nativeFilePath.replacingOccurrences(of: "/", with: "\\").utf16) + [0]

        let created: HANDLE? = tempW.withUnsafeBufferPointer { ptr in
            CreateFileW(ptr.baseAddress, DWORD(GENERIC_WRITE), 0, &sa, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else {
            throw MailError("Could not write \(destination.lastPathComponent).")
        }

        var writeOK = true
        if !data.isEmpty {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { writeOK = false; return }
                var offset = 0
                while offset < raw.count {
                    let chunk = min(raw.count - offset, 64 * 1024)
                    var written: DWORD = 0
                    let ok = WriteFile(handle, base.advanced(by: offset), DWORD(chunk), &written, nil)
                    if !ok || written == 0 { writeOK = false; return }
                    offset += Int(written)
                }
            }
        }
        if writeOK { _ = FlushFileBuffers(handle) }
        CloseHandle(handle)

        guard writeOK else {
            tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            throw MailError("Could not write \(destination.lastPathComponent).")
        }

        let flags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        // Exponential backoff across 10 attempts (~1.5s total) to survive brief Windows Defender / search indexer locks.
        let retryDelaysMs: [DWORD] = [15, 25, 40, 65, 100, 150, 220, 320, 565]
        var moved = false
        for attempt in 0..<10 {
            moved = tempW.withUnsafeBufferPointer { src in
                destW.withUnsafeBufferPointer { dst in
                    MoveFileExW(src.baseAddress, dst.baseAddress, flags)
                }
            }
            if moved { break }
            let err = GetLastError()
            let retryable = (
                err == DWORD(ERROR_SHARING_VIOLATION)
                    || err == DWORD(ERROR_ACCESS_DENIED)
                    || err == DWORD(ERROR_LOCK_VIOLATION)
            )
            if !retryable || attempt >= retryDelaysMs.count { break }
            Sleep(retryDelaysMs[attempt])
        }
        guard moved else {
            tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            throw MailError("Could not save \(destination.lastPathComponent).")
        }
    }
    #endif
}

// MARK: - Compose File, Drafts, Scheduled Sends & Handled Marks

public struct BridgeComposeFile: Codable, Hashable, Sendable {
    public enum Source: Codable, Hashable, Sendable {
        case local(path: String)
        case forwarded(threadKey: String, attachment: MailAttachment)

        private enum CodingKeys: String, CodingKey { case kind, path, threadKey, attachment }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try c.decode(String.self, forKey: .kind)
            switch kind {
            case "local":
                self = .local(path: try c.decode(String.self, forKey: .path))
            case "forwarded":
                self = .forwarded(
                    threadKey: try c.decode(String.self, forKey: .threadKey),
                    attachment: try c.decode(MailAttachment.self, forKey: .attachment)
                )
            default:
                throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown ComposeFile source kind '\(kind)'.")
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .local(let path):
                try c.encode("local", forKey: .kind)
                try c.encode(path, forKey: .path)
            case .forwarded(let threadKey, let attachment):
                try c.encode("forwarded", forKey: .kind)
                try c.encode(threadKey, forKey: .threadKey)
                try c.encode(attachment, forKey: .attachment)
            }
        }
    }

    public static let refuseBytes = 25_000_000

    public var id: String
    public var name: String
    public var size: Int
    public var source: Source

    public init(id: String, name: String, size: Int, source: Source) {
        self.id = id
        self.name = name
        self.size = size
        self.source = source
    }

    public init?(local url: URL) {
        let path = url.nativeFilePath
        guard let rawSize = PlatformPaths.fileSize(atPath: path) else { return nil }
        self.id = path
        self.name = url.lastPathComponent
        self.size = rawSize
        self.source = .local(path: path)
    }

    public var localURL: URL? {
        if case .local(let path) = source { return URL(fileURLWithPath: path) }
        return nil
    }

    public static func totalBytes(_ files: [BridgeComposeFile]) -> Int {
        files.reduce(0) { $0 + max(0, $1.size) }
    }

    public func toAnyCodable() -> AnyCodable {
        let sourceObj: AnyCodable
        switch source {
        case .local(let path):
            sourceObj = .object(["kind": "local", "path": .string(path)])
        case .forwarded(let threadKey, let attachment):
            sourceObj = .object([
                "kind": "forwarded",
                "threadKey": .string(threadKey),
                "attachment": BridgeWire.attachment(attachment),
            ])
        }
        return .object([
            "id": .string(id),
            "name": .string(name),
            "size": .int(size),
            "source": sourceObj,
        ])
    }

    public static func parseList(_ value: AnyCodable?) throws -> [BridgeComposeFile] {
        guard let value, !value.isNull else { return [] }
        guard let array = value.arrayValue else {
            throw BridgeRPCError.invalidParams("Parameter 'files' must be an array.")
        }
        var out: [BridgeComposeFile] = []
        for entry in array {
            guard let obj = entry.objectValue,
                  let sourceObj = obj["source"]?.objectValue,
                  let kind = sourceObj["kind"]?.stringValue else {
                throw BridgeRPCError.invalidParams("Invalid file entry in 'files'.")
            }
            let name = obj["name"]?.stringValue ?? ""
            let size = obj["size"]?.intValue ?? 0
            switch kind {
            case "local":
                guard let path = sourceObj["path"]?.stringValue, !path.isEmpty else {
                    throw BridgeRPCError.invalidParams("Local ComposeFile requires a 'path'.")
                }
                let id = obj["id"]?.stringValue ?? path
                let resolvedName = name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : name
                let resolvedSize: Int
                if size > 0 {
                    resolvedSize = size
                } else if let diskSize = PlatformPaths.fileSize(atPath: path) {
                    resolvedSize = diskSize
                } else {
                    resolvedSize = 0
                }
                out.append(BridgeComposeFile(id: id, name: resolvedName, size: resolvedSize, source: .local(path: path)))
            case "forwarded":
                guard let threadKey = sourceObj["threadKey"]?.stringValue,
                      let attObj = sourceObj["attachment"]?.objectValue,
                      let attID = attObj["id"]?.stringValue,
                      let msgID = (attObj["messageId"] ?? attObj["messageID"])?.stringValue,
                      let attName = attObj["name"]?.stringValue else {
                    throw BridgeRPCError.invalidParams("Forwarded ComposeFile requires threadKey and attachment.")
                }
                let att = MailAttachment(
                    id: attID,
                    messageID: msgID,
                    name: attName,
                    size: attObj["size"]?.intValue ?? size,
                    mimeType: attObj["mimeType"]?.stringValue ?? "application/octet-stream"
                )
                let id = obj["id"]?.stringValue ?? "\(threadKey)/\(attID)"
                out.append(BridgeComposeFile(id: id, name: name.isEmpty ? att.name : name, size: size > 0 ? size : att.size,
                                             source: .forwarded(threadKey: threadKey, attachment: att)))
            default:
                throw BridgeRPCError.invalidParams("Unknown ComposeFile source kind '\(kind)'.")
            }
        }
        return out
    }
}

public struct BridgeScheduledEmail: Codable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case waiting, sending, failed }

    public var id: String
    public var sendAt: Date
    public var setAt: Date
    public var accountId: String
    public var threadKey: String?
    public var replyAll: Bool
    public var answering: String?
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var subject: String
    public var body: String
    public var files: [BridgeComposeFile]
    public var name: String
    public var state: State
    public var reason: String?
    public var maySent: Bool
    public var newer: Bool

    public init(
        id: String = UUID().uuidString,
        sendAt: Date,
        setAt: Date = Date(),
        accountId: String,
        threadKey: String? = nil,
        replyAll: Bool = true,
        answering: String? = nil,
        to: [String] = [],
        cc: [String] = [],
        bcc: [String] = [],
        subject: String,
        body: String,
        files: [BridgeComposeFile] = [],
        name: String,
        state: State = .waiting,
        reason: String? = nil,
        maySent: Bool = false,
        newer: Bool = false
    ) {
        self.id = id
        self.sendAt = sendAt
        self.setAt = setAt
        self.accountId = accountId
        self.threadKey = threadKey
        self.replyAll = replyAll
        self.answering = answering
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.files = files
        self.name = name
        self.state = state
        self.reason = reason
        self.maySent = maySent
        self.newer = newer
    }

    public func toAnyCodable() -> AnyCodable {
        .object([
            "id": .string(id),
            "sendAt": .string(BridgeDates.format(sendAt)),
            "setAt": .string(BridgeDates.format(setAt)),
            "accountId": .string(accountId),
            "threadKey": .optString(threadKey),
            "replyAll": .bool(replyAll),
            "answering": .optString(answering),
            "to": .array(to.map(AnyCodable.string)),
            "cc": .array(cc.map(AnyCodable.string)),
            "bcc": .array(bcc.map(AnyCodable.string)),
            "subject": .string(subject),
            "body": .string(body),
            "files": .array(files.map { $0.toAnyCodable() }),
            "name": .string(name),
            "state": .string(state.rawValue),
            "reason": .optString(reason),
            "maySent": .bool(maySent),
            "newer": .bool(newer),
        ])
    }
}

public struct BridgeSavedDrafts: Codable, Hashable, Sendable {
    public struct Reply: Codable, Hashable, Sendable {
        public var text: String
        public var replyAll: Bool
        public var files: [BridgeComposeFile]
        public var answering: String?
        public var maySent: Bool

        public init(text: String, replyAll: Bool = true, files: [BridgeComposeFile] = [], answering: String? = nil, maySent: Bool = false) {
            self.text = text
            self.replyAll = replyAll
            self.files = files
            self.answering = answering
            self.maySent = maySent
        }

        public func toAnyCodable() -> AnyCodable {
            .object([
                "text": .string(text),
                "replyAll": .bool(replyAll),
                "files": .array(files.map { $0.toAnyCodable() }),
                "answering": .optString(answering),
                "maySent": .bool(maySent),
            ])
        }
    }

    public struct NewEmail: Codable, Hashable, Sendable {
        public var accountId: String
        public var to: String
        public var cc: String
        public var bcc: String
        public var showsCc: Bool
        public var showsBcc: Bool
        public var subject: String
        public var body: String
        public var line: String
        public var files: [BridgeComposeFile]

        public init(
            accountId: String,
            to: String = "",
            cc: String = "",
            bcc: String = "",
            showsCc: Bool = false,
            showsBcc: Bool = false,
            subject: String = "",
            body: String = "",
            line: String = "",
            files: [BridgeComposeFile] = []
        ) {
            self.accountId = accountId
            self.to = to
            self.cc = cc
            self.bcc = bcc
            self.showsCc = showsCc
            self.showsBcc = showsBcc
            self.subject = subject
            self.body = body
            self.line = line
            self.files = files
        }

        public func toAnyCodable() -> AnyCodable {
            .object([
                "accountId": .string(accountId),
                "to": .string(to),
                "cc": .string(cc),
                "bcc": .string(bcc),
                "showsCc": .bool(showsCc),
                "showsBcc": .bool(showsBcc),
                "subject": .string(subject),
                "body": .string(body),
                "line": .string(line),
                "files": .array(files.map { $0.toAnyCodable() }),
            ])
        }
    }

    public var replies: [String: Reply] = [:]
    public var newEmail: NewEmail?

    public var isEmpty: Bool { replies.isEmpty && newEmail == nil }

    public func toAnyCodable() -> AnyCodable {
        .object([
            "replies": .object(replies.mapValues { $0.toAnyCodable() }),
            "newEmail": newEmail?.toAnyCodable() ?? .null,
        ])
    }
}

public struct BridgeHandledMark: Codable, Hashable, Sendable {
    public var messageID: String
    public var markedAt: Date
}

// MARK: - FTUE State, Writing Tone Presets, Snippets & Calendar Sets (v0.14.3)

public enum BridgeFTUEStep: Int, CaseIterable, Codable, Hashable, Sendable {
    case welcome = 0
    case accounts = 1
    case voice = 2
    case look = 3
    case workspace = 4
    case focus = 5
    case ready = 6

    public var stepId: String {
        switch self {
        case .welcome: "welcome"
        case .accounts: "accounts"
        case .voice: "voice"
        case .look: "look"
        case .workspace: "workspace"
        case .focus: "focus"
        case .ready: "ready"
        }
    }

    public var title: String {
        switch self {
        case .welcome: "Welcome"
        case .accounts: "Connect Mail"
        case .voice: "AI & Your Voice"
        case .look: "Look & Theme"
        case .workspace: "Workspace"
        case .focus: "Focus & Safety"
        case .ready: "Ready"
        }
    }

    public var shortTitle: String {
        switch self {
        case .welcome: "Welcome"
        case .accounts: "Accounts"
        case .voice: "AI & Voice"
        case .look: "Look"
        case .workspace: "Workspace"
        case .focus: "Focus"
        case .ready: "Ready"
        }
    }

    public var icon: String {
        switch self {
        case .welcome: "sparkles"
        case .accounts: "at.badge.plus"
        case .voice: "signature"
        case .look: "paintpalette"
        case .workspace: "square.grid.2x2"
        case .focus: "bell.badge"
        case .ready: "checkmark.seal"
        }
    }

    public var subtitle: String {
        switch self {
        case .welcome: "A calm inbox, calendar, tasks, and drafts in your voice."
        case .accounts: "Connect Gmail, Outlook, iCloud, Fastmail, or IMAP now or later."
        case .voice: "Set your name, sign-offs, and how drafted replies sound."
        case .look: "Pick a mood, theme, surface, and accent — updates live."
        case .workspace: "Choose your places, inbox layout, and calendar basics."
        case .focus: "Tune notifications, quiet hours, privacy shields, and undo send."
        case .ready: "Review your setup at a glance and dive into Woozy Mail."
        }
    }

    public static func from(idOrIndex value: AnyCodable) -> BridgeFTUEStep? {
        if let n = value.intValue { return BridgeFTUEStep(rawValue: n) }
        if let s = value.stringValue?.lowercased() {
            return Self.allCases.first { $0.stepId == s }
        }
        return nil
    }

    public func descriptorJSON() -> AnyCodable {
        .object([
            "index": .int(rawValue),
            "number": .int(rawValue + 1),
            "id": .string(stepId),
            "title": .string(title),
            "shortTitle": .string(shortTitle),
            "icon": .string(icon),
            "subtitle": .string(subtitle),
        ])
    }
}

public struct BridgeFTUEState: Codable, Hashable, Sendable {
    public var completed: Bool
    public var currentStep: Int
    public var visitedSteps: [Int]
    public var skippedSteps: [Int]
    public var completedAt: Date?

    public init(
        completed: Bool = false,
        currentStep: Int = 0,
        visitedSteps: [Int] = [0],
        skippedSteps: [Int] = [],
        completedAt: Date? = nil
    ) {
        self.completed = completed
        self.currentStep = min(max(currentStep, 0), BridgeFTUEStep.allCases.count - 1)
        let normalizedVisited = Array(Set(visitedSteps.filter { $0 >= 0 && $0 < BridgeFTUEStep.allCases.count } + [self.currentStep])).sorted()
        self.visitedSteps = normalizedVisited
        self.skippedSteps = Array(Set(skippedSteps.filter { $0 >= 0 && $0 < BridgeFTUEStep.allCases.count })).sorted()
        self.completedAt = completedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        let currentStep = try c.decodeIfPresent(Int.self, forKey: .currentStep) ?? 0
        let visitedSteps = try c.decodeIfPresent([Int].self, forKey: .visitedSteps) ?? [currentStep]
        let skippedSteps = try c.decodeIfPresent([Int].self, forKey: .skippedSteps) ?? []
        let completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        self.init(completed: completed, currentStep: currentStep, visitedSteps: visitedSteps, skippedSteps: skippedSteps, completedAt: completedAt)
    }

    public func toAnyCodable() -> AnyCodable {
        let stepEnum = BridgeFTUEStep(rawValue: currentStep) ?? .welcome
        return .object([
            "completed": .bool(completed),
            "currentStep": .int(stepEnum.rawValue),
            "currentStepId": .string(stepEnum.stepId),
            "progressFraction": .double(Double(stepEnum.rawValue + 1) / Double(BridgeFTUEStep.allCases.count)),
            "visitedSteps": .array(visitedSteps.map(AnyCodable.int)),
            "skippedSteps": .array(skippedSteps.map(AnyCodable.int)),
            "completedAt": .optDate(completedAt),
            "steps": .array(BridgeFTUEStep.allCases.map { $0.descriptorJSON() }),
        ])
    }
}

public struct BridgeToneStarter: Hashable, Sendable {
    public let id: String
    public let title: String
    public let icon: String
    public let styleText: String
    public let sampleCasual: String
    public let sampleFormal: String

    public static let all: [BridgeToneStarter] = [
        BridgeToneStarter(
            id: "warm-concise",
            title: "Warm & concise",
            icon: "sun.max",
            styleText: VoiceProfile.plainStyle,
            sampleCasual: "Hi Maya,\n\nSounds good, I'll look through the deck this afternoon and send notes before 2 pm.",
            sampleFormal: "Hi Elena,\n\nSounds good, I'll look through the deck this afternoon and send notes before 2 pm."
        ),
        BridgeToneStarter(
            id: "direct-crisp",
            title: "Direct & crisp",
            icon: "bolt",
            styleText: "Clear, brisk, and straight to the point. Lead with the decision or answer in the first line. Short sentences, plain words, no small talk, no exclamation marks.",
            sampleCasual: "Hi Maya,\n\nYes, I'll review the deck and send notes by 2 pm today.",
            sampleFormal: "Hi Elena,\n\nYes, I'll review the deck and send notes by 2 pm today."
        ),
        BridgeToneStarter(
            id: "friendly-detailed",
            title: "Friendly & detailed",
            icon: "bubble.left.and.text.bubble.right",
            styleText: "Approachable, thoughtful, and thorough. Acknowledge context briefly, lay out clear next steps, and keep a natural conversational tone without stiff corporate phrasing.",
            sampleCasual: "Hi Maya,\n\nThanks for pulling the deck together! I'll go through the launch slides this afternoon and send over my comments before 2 pm so we have plenty of buffer before 3.",
            sampleFormal: "Hi Elena,\n\nThanks for pulling the deck together! I'll go through the launch slides this afternoon and send over my comments before 2 pm so we have plenty of buffer before 3."
        ),
        BridgeToneStarter(
            id: "formal-polished",
            title: "Formal & polished",
            icon: "doc.plaintext",
            styleText: "Measured, courteous, and professional. Complete sentences, crisp structure, and a respectful tone suited to clients, partners, and formal correspondence.",
            sampleCasual: "Hi Maya,\n\nThank you for sharing the Friday launch deck. I will review the presentation this afternoon and provide my feedback prior to 2:00 pm.",
            sampleFormal: "Hi Elena,\n\nThank you for sharing the Friday launch deck. I will review the presentation this afternoon and provide my feedback prior to 2:00 pm."
        ),
    ]

    public static func find(_ id: String) -> BridgeToneStarter? {
        all.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }

    public func toAnyCodable() -> AnyCodable {
        .object([
            "id": .string(id),
            "title": .string(title),
            "icon": .string(icon),
            "styleText": .string(styleText),
            "sampleCasual": .string(sampleCasual),
            "sampleFormal": .string(sampleFormal),
        ])
    }
}

public struct BridgeReplySnippet: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var shortcut: String
    public var body: String

    public init(id: String = UUID().uuidString, name: String, shortcut: String = "", body: String) {
        self.id = id
        self.name = name
        self.shortcut = Self.cleanShortcut(shortcut)
        self.body = body
    }

    public static func cleanShortcut(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }
        let stripped = trimmed.drop(while: { $0 == ";" })
        guard !stripped.isEmpty else { return "" }
        return ";" + stripped.filter { !$0.isWhitespace }
    }

    public func toAnyCodable() -> AnyCodable {
        .object([
            "id": .string(id),
            "name": .string(name),
            "shortcut": .string(shortcut),
            "body": .string(body),
        ])
    }
}

public struct BridgeCalendarSet: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var shownIDs: [String]

    public init(id: String = UUID().uuidString, name: String, shownIDs: [String]) {
        self.id = id
        self.name = name
        self.shownIDs = Array(Set(shownIDs)).sorted()
    }

    public func toAnyCodable() -> AnyCodable {
        .object([
            "id": .string(id),
            "name": .string(name),
            "shownIds": .array(shownIDs.map(AnyCodable.string)),
        ])
    }
}

// MARK: - Complete v0.14.3 Preferences Schema (Backwards-Compatible with 55-Key Legacy Schema)

public enum BridgeSettingsTab: String, CaseIterable, Hashable, Sendable {
    case general, accounts, mail, calendar, tasks, writing, appearance, shortcuts
}

public struct BridgePreferenceSpec: Sendable {
    public enum Kind: Sendable {
        case bool
        case intChoices([Int])
        case stringChoices([String])
        case stringArray
        case lastOrID
        case timeZoneOrOff
    }

    public var key: String
    public var tab: BridgeSettingsTab
    public var kind: Kind
    public var defaultValue: AnyCodable
}

/// Complete, validated settings & local JSON persistence store under `$WOOZY_MAIL_HOME` (or in-memory for `--demo`).
public final class SettingsStore: @unchecked Sendable {
    public static let builtInThemes: Set<String> = [
        "classic", "bento", "graphite", "amber-glass", "noir", "editorial", "riso", "terminal",
        "neubrutal", "matcha", "nordic", "sakura", "dusk", "parchment", "midnight", "blueprint",
        "atelier", "synthwave", "swiss", "amber-crt",
    ]

    public static let allSpecs: [BridgePreferenceSpec] = [
        // General (18)
        .init(key: "opensOn", tab: .general, kind: .stringChoices(["home", "mail", "calendar", "tasks", "lastUsed"]), defaultValue: "home"),
        .init(key: "dockBadge", tab: .general, kind: .stringChoices(["needsYou", "allUnread", "off"]), defaultValue: "needsYou"),
        .init(key: "clock", tab: .general, kind: .stringChoices(["twelveHour", "twentyFourHour"]), defaultValue: "twelveHour"),
        .init(key: "checksForUpdates", tab: .general, kind: .bool, defaultValue: true),
        .init(key: "showsCalendar", tab: .general, kind: .bool, defaultValue: true),
        .init(key: "showsTasks", tab: .general, kind: .bool, defaultValue: true),
        .init(key: "railProjects", tab: .general, kind: .bool, defaultValue: true),
        .init(key: "notifications", tab: .general, kind: .stringChoices(["needsYou", "allUnread", "off"]), defaultValue: "needsYou"),
        .init(key: "quietHours", tab: .general, kind: .bool, defaultValue: false),
        .init(key: "quietFrom", tab: .general, kind: .intChoices(Array(0...23)), defaultValue: 22),
        .init(key: "quietTo", tab: .general, kind: .intChoices(Array(0...23)), defaultValue: 7),
        .init(key: "eventAlerts", tab: .general, kind: .bool, defaultValue: true),
        .init(key: "eventAlertMinutes", tab: .general, kind: .intChoices([5, 10, 15, 30]), defaultValue: 10),
        .init(key: "allDayMorning", tab: .general, kind: .bool, defaultValue: false),
        .init(key: "allDayHour", tab: .general, kind: .intChoices(Array(0...23)), defaultValue: 8),
        .init(key: "taskReminders", tab: .general, kind: .bool, defaultValue: true),
        .init(key: "ftueCompleted", tab: .general, kind: .bool, defaultValue: false),
        .init(key: "ftueStep", tab: .general, kind: .intChoices([0, 1, 2, 3, 4, 5, 6]), defaultValue: 0),
        // Mail (19)
        .init(key: "undoSendSeconds", tab: .mail, kind: .intChoices([0, 5, 8, 15, 30]), defaultValue: 8),
        .init(key: "undoSeconds", tab: .mail, kind: .intChoices([5, 7, 10, 15]), defaultValue: 7),
        .init(key: "afterArchive", tab: .mail, kind: .stringChoices(["nextEmail", "backToList", "automatic"]), defaultValue: "automatic"),
        .init(key: "marksReadOnOpen", tab: .mail, kind: .bool, defaultValue: true),
        .init(key: "replyDefault", tab: .mail, kind: .stringChoices(["replyAll", "reply"]), defaultValue: "replyAll"),
        .init(key: "remoteImages", tab: .mail, kind: .stringChoices(["load", "block"]), defaultValue: "block"),
        .init(key: "blockTrackers", tab: .mail, kind: .bool, defaultValue: true),
        .init(key: "plainTextFirst", tab: .mail, kind: .bool, defaultValue: false),
        .init(key: "refreshSeconds", tab: .mail, kind: .intChoices([30, 60, 300, 900]), defaultValue: 30),
        .init(key: "openingFilter", tab: .mail, kind: .stringChoices(["lastUsed", "all", "unread", "important"]), defaultValue: "lastUsed"),
        .init(key: "receiptsStartOpen", tab: .mail, kind: .stringChoices(["lastUsed", "folded", "open"]), defaultValue: "lastUsed"),
        .init(key: "snoozeMorningHour", tab: .mail, kind: .intChoices(Array(0...23)), defaultValue: 8),
        .init(key: "snoozeWeekendHour", tab: .mail, kind: .intChoices(Array(0...23)), defaultValue: 9),
        .init(key: "snoozeLaterHours", tab: .mail, kind: .intChoices([1, 2, 3, 4, 6]), defaultValue: 3),
        .init(key: "todayBesideMail", tab: .mail, kind: .bool, defaultValue: true),
        .init(key: "secondLine", tab: .mail, kind: .bool, defaultValue: true),
        .init(key: "smartAutoSort", tab: .mail, kind: .bool, defaultValue: true),
        .init(key: "promoAutoFold", tab: .mail, kind: .bool, defaultValue: true),
        .init(key: "customAutoSortLabels", tab: .mail, kind: .stringArray, defaultValue: .array([])),
        // Accounts (1)
        .init(key: "newMailFrom", tab: .accounts, kind: .lastOrID, defaultValue: "lastUsed"),
        // Writing (8)
        .init(key: "draftsAhead", tab: .writing, kind: .bool, defaultValue: false),
        .init(key: "draftWriter", tab: .writing, kind: .stringChoices(["claudeWhenAvailable", "codexWhenAvailable", "geminiWhenAvailable", "onDeviceOnly"]), defaultValue: "claudeWhenAvailable"),
        .init(key: "writingTonePreset", tab: .writing, kind: .stringChoices(["warm-concise", "direct-crisp", "friendly-detailed", "formal-polished", "custom"]), defaultValue: "warm-concise"),
        .init(key: "sentMailVoiceMatching", tab: .writing, kind: .bool, defaultValue: true),
        .init(key: "voiceSampleCount", tab: .writing, kind: .intChoices([0, 1, 2, 3, 4, 5]), defaultValue: 3),
        .init(key: "includeCrossThreadContext", tab: .writing, kind: .bool, defaultValue: true),
        .init(key: "aiScannerRole", tab: .writing, kind: .lastOrID, defaultValue: "automatic"),
        .init(key: "aiWriterRole", tab: .writing, kind: .lastOrID, defaultValue: "automatic"),
        // Calendar (8)
        .init(key: "weekStart", tab: .calendar, kind: .stringChoices(["monday", "sunday", "saturday"]), defaultValue: "monday"),
        .init(key: "calendarOpensOn", tab: .calendar, kind: .stringChoices(["lastUsed", "day", "week", "month"]), defaultValue: "lastUsed"),
        .init(key: "eventLength", tab: .calendar, kind: .stringChoices(["lastUsed", "30", "60", "90", "120"]), defaultValue: "lastUsed"),
        .init(key: "newEventHour", tab: .calendar, kind: .intChoices(Array(0...23)), defaultValue: 9),
        .init(key: "dayStartsHour", tab: .calendar, kind: .intChoices(Array(0...23)), defaultValue: 7),
        .init(key: "showsWeekends", tab: .calendar, kind: .bool, defaultValue: true),
        .init(key: "newEventCalendar", tab: .calendar, kind: .lastOrID, defaultValue: "lastUsed"),
        .init(key: "secondTimeZone", tab: .calendar, kind: .timeZoneOrOff, defaultValue: "off"),
        // Tasks (3)
        .init(key: "tasksOpenOn", tab: .tasks, kind: .stringChoices(["tree", "table", "board", "lastUsed"]), defaultValue: "tree"),
        .init(key: "treeDirection", tab: .tasks, kind: .stringChoices(["lastUsed", "horizontal", "vertical"]), defaultValue: "lastUsed"),
        .init(key: "tableSort", tab: .tasks, kind: .stringChoices(["treeOrder", "due", "priority", "title"]), defaultValue: "treeOrder"),
        // Appearance (9)
        .init(key: "appearance", tab: .appearance, kind: .stringChoices(["system", "light", "dark"]), defaultValue: "system"),
        .init(key: "font", tab: .appearance, kind: .stringChoices(["theme", "system", "rounded", "serif", "mono"]), defaultValue: "theme"),
        .init(key: "textSize", tab: .appearance, kind: .stringChoices(["small", "standard", "large", "larger"]), defaultValue: "standard"),
        .init(key: "corners", tab: .appearance, kind: .stringChoices(["theme", "square", "soft", "round"]), defaultValue: "theme"),
        .init(key: "surface", tab: .appearance, kind: .stringChoices(["theme", "solid", "glass", "ruled"]), defaultValue: "theme"),
        .init(key: "selection", tab: .appearance, kind: .stringChoices(["theme", "wash", "bar", "inverted"]), defaultValue: "theme"),
        .init(key: "depth", tab: .appearance, kind: .stringChoices(["theme", "flat", "soft", "elevated"]), defaultValue: "theme"),
        .init(key: "dividers", tab: .appearance, kind: .stringChoices(["theme", "shown", "hidden"]), defaultValue: "theme"),
        .init(key: "increaseContrast", tab: .appearance, kind: .bool, defaultValue: false),
    ]

    private static let specByKey: [String: BridgePreferenceSpec] = Dictionary(uniqueKeysWithValues: allSpecs.map { ($0.key, $0) })

    private struct PersistedSettings: Codable {
        var preferences: [String: AnyCodable] = [:]
        var theme: String = "classic"
        var accent: String? = nil
        var themeColours: [String: [String: String]] = [:]
        var homeShown: Bool = true
        var homeWallpaper: Bool = true
        var calendarHidden: [String] = []
        var treeDirections: [String: String] = [:]
        var ftue: BridgeFTUEState = BridgeFTUEState()

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            preferences = try c.decodeIfPresent([String: AnyCodable].self, forKey: .preferences) ?? [:]
            theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "classic"
            accent = try c.decodeIfPresent(String.self, forKey: .accent)
            themeColours = try c.decodeIfPresent([String: [String: String]].self, forKey: .themeColours) ?? [:]
            homeShown = try c.decodeIfPresent(Bool.self, forKey: .homeShown) ?? true
            homeWallpaper = try c.decodeIfPresent(Bool.self, forKey: .homeWallpaper) ?? true
            calendarHidden = try c.decodeIfPresent([String].self, forKey: .calendarHidden) ?? []
            treeDirections = try c.decodeIfPresent([String: String].self, forKey: .treeDirections) ?? [:]
            if let loadedFTUE = try c.decodeIfPresent(BridgeFTUEState.self, forKey: .ftue) {
                ftue = loadedFTUE
            } else {
                let done = preferences["ftueCompleted"]?.boolValue ?? false
                let step = preferences["ftueStep"]?.intValue ?? 0
                ftue = BridgeFTUEState(completed: done, currentStep: step)
            }
        }
    }

    private let lock = NSLock()
    /// Nil in `--demo` mode (purely in-memory, zero disk writes).
    public let homeDir: URL?
    private let syncGlobalVoiceProfile: Bool

    private var persisted = PersistedSettings()
    private var voiceProfile: VoiceProfile = .sample
    private var profileConfigured = false
    private var scheduledItems: [BridgeScheduledEmail] = []
    private var drafts = BridgeSavedDrafts()
    private var handledMarks: [String: BridgeHandledMark] = [:]
    private var stepLabels: [Int: String] = [:]
    private var snippets: [BridgeReplySnippet] = []
    private var calendarSets: [BridgeCalendarSet] = []
    private var demoSignatures: [String: String] = [:]

    public init(homeDir: URL?, syncGlobalVoiceProfile: Bool? = nil) {
        self.homeDir = homeDir
        self.syncGlobalVoiceProfile = syncGlobalVoiceProfile ?? (homeDir != nil)
        if let homeDir {
            loadAllFromDisk(home: homeDir)
        } else {
            self.voiceProfile = .sample
            self.profileConfigured = true
        }
    }

    public var isInMemoryOnly: Bool { homeDir == nil }

    // MARK: - File Paths

    private var preferencesURL: URL? { homeDir?.appendingPathComponent("preferences.json") }
    private var legacySettingsURL: URL? { homeDir?.appendingPathComponent("settings.json") }
    private var profileURL: URL? { homeDir?.appendingPathComponent("profile.json") }
    private var scheduledURL: URL? { homeDir?.appendingPathComponent("scheduled.json") }
    private var scheduledFilesDir: URL? { homeDir?.appendingPathComponent("scheduled-files", isDirectory: true) }
    private var draftsURL: URL? { homeDir?.appendingPathComponent("drafts.json") }
    private var handledURL: URL? { homeDir?.appendingPathComponent("handled.json") }
    private var stepLabelsURL: URL? { homeDir?.appendingPathComponent("step-labels.json") }
    private var snippetsURL: URL? { homeDir?.appendingPathComponent("snippets.json") }
    private var calendarSetsURL: URL? { homeDir?.appendingPathComponent("calendar-sets.json") }

    private func loadAllFromDisk(home: URL) {
        // Preferences (prefers preferences.json, falls back to settings.json)
        if let url = preferencesURL, let data = try? Data(contentsOf: url),
           let loaded = try? BridgeCodec.decoder.decode(PersistedSettings.self, from: data) {
            persisted = loaded
        } else if let legacy = legacySettingsURL, let data = try? Data(contentsOf: legacy),
                  let loaded = try? BridgeCodec.decoder.decode(PersistedSettings.self, from: data) {
            persisted = loaded
        }

        // Profile
        if let url = profileURL, let loaded = VoiceProfile.load(from: url) {
            voiceProfile = loaded
            profileConfigured = true
            if syncGlobalVoiceProfile {
                VoiceProfile.current = loaded
            }
        } else {
            voiceProfile = .sample
            profileConfigured = false
        }

        // Scheduled sends + crash recovery per CONTRACT.md: any `.sending` on launch becomes `.failed` + `maySent = true`
        if let url = scheduledURL, let data = try? Data(contentsOf: url) {
            if var loaded = try? BridgeCodec.decoder.decode([BridgeScheduledEmail].self, from: data) {
                var changed = false
                for index in loaded.indices where loaded[index].state == .sending {
                    loaded[index].state = .failed
                    loaded[index].maySent = true
                    loaded[index].reason = "Woozy Mail closed while it was sending. Check Sent before trying again."
                    changed = true
                }
                scheduledItems = loaded
                if changed { _ = saveScheduledToDiskLocked() }
            } else {
                // Corrupt file: move aside, never overwrite silently.
                let aside = home.appendingPathComponent("scheduled.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: url, to: aside)
                Log.failure("scheduled", "scheduled.json could not be read and was moved aside")
            }
        }

        // Drafts
        if let url = draftsURL, let data = try? Data(contentsOf: url),
           let loaded = try? BridgeCodec.decoder.decode(BridgeSavedDrafts.self, from: data) {
            drafts = loaded
        }

        // Handled marks
        if let url = handledURL, let data = try? Data(contentsOf: url),
           let loaded = try? BridgeCodec.decoder.decode([String: BridgeHandledMark].self, from: data) {
            handledMarks = loaded
        }

        // Step labels
        if let url = stepLabelsURL, let data = try? Data(contentsOf: url),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var parsed: [Int: String] = [:]
            for (k, v) in raw {
                if let id = Int(k), id > 0, let cleaned = StepLabels.clean(v) {
                    parsed[id] = cleaned
                }
            }
            stepLabels = parsed
        }

        // Reply snippets
        if let url = snippetsURL, let data = try? Data(contentsOf: url),
           let loaded = try? BridgeCodec.decoder.decode([BridgeReplySnippet].self, from: data) {
            snippets = loaded
        }

        // Calendar focus sets
        if let url = calendarSetsURL, let data = try? Data(contentsOf: url),
           let loaded = try? BridgeCodec.decoder.decode([BridgeCalendarSet].self, from: data) {
            calendarSets = loaded
        }
    }

    // MARK: - Demo Seeding (In-Memory Only)

    public func seedDemo(
        now: Date,
        scheduled: [BridgeScheduledEmail],
        drafts: BridgeSavedDrafts,
        stepLabels: [Int: String],
        signatures: [String: String],
        snippets: [BridgeReplySnippet] = [],
        calendarSets: [BridgeCalendarSet] = [],
        ftueCompleted: Bool = true
    ) {
        lock.withLock {
            self.scheduledItems = scheduled
            self.drafts = drafts
            self.stepLabels = stepLabels
            self.demoSignatures = signatures
            self.snippets = snippets
            self.calendarSets = calendarSets
            self.voiceProfile = .sample
            self.profileConfigured = true
            self.persisted.ftue = BridgeFTUEState(
                completed: ftueCompleted,
                currentStep: ftueCompleted ? BridgeFTUEStep.ready.rawValue : BridgeFTUEStep.welcome.rawValue,
                visitedSteps: ftueCompleted ? Array(0..<BridgeFTUEStep.allCases.count) : [0],
                skippedSteps: [],
                completedAt: ftueCompleted ? now : nil
            )
            self.persisted.preferences["ftueCompleted"] = .bool(ftueCompleted)
            self.persisted.preferences["ftueStep"] = .int(self.persisted.ftue.currentStep)
            self.persisted.preferences["smartAutoSort"] = .bool(true)
            self.persisted.preferences["promoAutoFold"] = .bool(true)
            self.persisted.preferences["customAutoSortLabels"] = .array([.string("Clients"), .string("Studio")])
            self.persisted.preferences["writingTonePreset"] = .string("warm-concise")
            self.persisted.preferences["sentMailVoiceMatching"] = .bool(true)
            self.persisted.preferences["voiceSampleCount"] = .int(3)
            self.persisted.preferences["includeCrossThreadContext"] = .bool(true)
            self.persisted.preferences["aiScannerRole"] = .string("groq")
            self.persisted.preferences["aiWriterRole"] = .string("gemini")
        }
        if syncGlobalVoiceProfile {
            VoiceProfile.current = .sample
        }
    }

    // MARK: - Preferences

    public func getSettings(tab: BridgeSettingsTab? = nil) -> AnyCodable {
        // Always return the full v0.14.3 Preferences schema (superset of legacy 55-key SettingsBundle; tab is validated by caller).
        _ = tab
        return lock.withLock {
            var prefs: [String: AnyCodable] = [:]
            for spec in Self.allSpecs {
                if let stored = persisted.preferences[spec.key], Self.isValid(stored, for: spec) {
                    prefs[spec.key] = stored
                } else {
                    prefs[spec.key] = spec.defaultValue
                }
            }
            prefs["ftueCompleted"] = .bool(persisted.ftue.completed)
            prefs["ftueStep"] = .int(persisted.ftue.currentStep)
            let coloursObj: [String: AnyCodable] = persisted.themeColours.mapValues { dict in
                .object(dict.mapValues(AnyCodable.string))
            }
            return .object([
                "preferences": .object(prefs),
                "appearance": .object([
                    "theme": .string(persisted.theme),
                    "accent": .optString(persisted.accent),
                    "themeColours": .object(coloursObj),
                ]),
                "ui": .object([
                    "homeShown": .bool(persisted.homeShown),
                    "homeWallpaper": .bool(persisted.homeWallpaper),
                    "calendarHidden": .array(persisted.calendarHidden.map(AnyCodable.string)),
                    "treeDirections": .object(persisted.treeDirections.mapValues(AnyCodable.string)),
                ]),
                "ftue": persisted.ftue.toAnyCodable(),
            ])
        }
    }

    public func updateSettings(
        preferences: [String: AnyCodable]?,
        appearance: [String: AnyCodable]?,
        ui: [String: AnyCodable]?,
        ftue: [String: AnyCodable]? = nil
    ) throws -> (settings: AnyCodable, changedKeys: Set<String>) {
        // Validate atomically before mutating anything.
        var validatedPrefs: [String: AnyCodable] = [:]
        if let preferences {
            for (key, value) in preferences {
                guard let spec = Self.specByKey[key] else {
                    throw BridgeRPCError.invalidParams("Unknown preference key '\(key)'.")
                }
                guard Self.isValid(value, for: spec) else {
                    throw BridgeRPCError.invalidParams("Invalid value for preference '\(key)'.")
                }
                validatedPrefs[key] = value
            }
        }
        var nextTheme: String?
        var hasAccentUpdate = false
        var nextAccent: String?
        var nextColours: [String: [String: String]]?
        if let appearance {
            if let themeVal = appearance["theme"] {
                guard let t = themeVal.stringValue, Self.builtInThemes.contains(t) else {
                    throw BridgeRPCError.invalidParams("Unknown theme name.")
                }
                nextTheme = t
            }
            if let accentVal = appearance["accent"] {
                hasAccentUpdate = true
                if accentVal.isNull {
                    nextAccent = nil
                } else if let hex = accentVal.stringValue, Self.isHexColor(hex) {
                    nextAccent = hex
                } else {
                    throw BridgeRPCError.invalidParams("Accent must be a #RRGGBB hex string or null.")
                }
            }
            if let coloursVal = appearance["themeColours"] {
                guard let obj = coloursVal.objectValue else {
                    throw BridgeRPCError.invalidParams("themeColours must be an object.")
                }
                var parsed: [String: [String: String]] = [:]
                for (themeKey, inner) in obj {
                    guard let innerMap = inner.objectValue else {
                        throw BridgeRPCError.invalidParams("themeColours['\(themeKey)'] must be an object.")
                    }
                    var entries: [String: String] = [:]
                    for (k, v) in innerMap {
                        if let hex = v.stringValue, Self.isHexColor(hex) { entries[k] = hex }
                    }
                    parsed[themeKey] = entries
                }
                nextColours = parsed
            }
        }
        var ftueCompletedUpdate: Bool?
        var ftueStepUpdate: Int?
        var ftueVisitedUpdate: [Int]?
        var ftueSkippedUpdate: [Int]?
        if let ftue {
            if let completedVal = ftue["completed"] {
                guard let b = completedVal.boolValue else {
                    throw BridgeRPCError.invalidParams("ftue.completed must be a boolean.")
                }
                ftueCompletedUpdate = b
            }
            if let stepVal = ftue["currentStep"] ?? ftue["step"] {
                guard let parsed = BridgeFTUEStep.from(idOrIndex: stepVal) else {
                    throw BridgeRPCError.invalidParams("ftue.currentStep must be 0..6 or a valid step id.")
                }
                ftueStepUpdate = parsed.rawValue
            }
            if let visitedVal = ftue["visitedSteps"] {
                guard let arr = visitedVal.intArrayValue else {
                    throw BridgeRPCError.invalidParams("ftue.visitedSteps must be an array of step indices.")
                }
                ftueVisitedUpdate = arr
            }
            if let skippedVal = ftue["skippedSteps"] {
                guard let arr = skippedVal.intArrayValue else {
                    throw BridgeRPCError.invalidParams("ftue.skippedSteps must be an array of step indices.")
                }
                ftueSkippedUpdate = arr
            }
        }

        var changed = Set<String>()
        try lock.withLock {
            let backup = persisted
            for (k, v) in validatedPrefs {
                if persisted.preferences[k] != v {
                    persisted.preferences[k] = v
                    changed.insert(k)
                }
            }
            if let b = validatedPrefs["ftueCompleted"]?.boolValue {
                persisted.ftue.completed = b
                persisted.ftue.completedAt = b ? (persisted.ftue.completedAt ?? Date()) : nil
            }
            if let step = validatedPrefs["ftueStep"]?.intValue {
                persisted.ftue = BridgeFTUEState(
                    completed: persisted.ftue.completed,
                    currentStep: step,
                    visitedSteps: persisted.ftue.visitedSteps + [step],
                    skippedSteps: persisted.ftue.skippedSteps,
                    completedAt: persisted.ftue.completedAt
                )
            }
            if ftueCompletedUpdate != nil || ftueStepUpdate != nil || ftueVisitedUpdate != nil || ftueSkippedUpdate != nil {
                let nextCompleted = ftueCompletedUpdate ?? persisted.ftue.completed
                let nextStep = ftueStepUpdate ?? persisted.ftue.currentStep
                let nextVisited = ftueVisitedUpdate ?? (persisted.ftue.visitedSteps + [nextStep])
                let nextSkipped = ftueSkippedUpdate ?? persisted.ftue.skippedSteps
                let nextCompletedAt: Date? = nextCompleted ? (persisted.ftue.completedAt ?? Date()) : nil
                persisted.ftue = BridgeFTUEState(
                    completed: nextCompleted,
                    currentStep: nextStep,
                    visitedSteps: nextVisited,
                    skippedSteps: nextSkipped,
                    completedAt: nextCompletedAt
                )
                persisted.preferences["ftueCompleted"] = .bool(nextCompleted)
                persisted.preferences["ftueStep"] = .int(nextStep)
                changed.insert("ftue")
            }
            if let nextTheme { persisted.theme = nextTheme; changed.insert("theme") }
            if hasAccentUpdate { persisted.accent = nextAccent; changed.insert("accent") }
            if let nextColours { persisted.themeColours = nextColours; changed.insert("themeColours") }
            if let ui {
                if let v = ui["homeShown"]?.boolValue, persisted.homeShown != v {
                    persisted.homeShown = v
                    changed.insert("homeShown")
                }
                if let v = ui["homeWallpaper"]?.boolValue, persisted.homeWallpaper != v {
                    persisted.homeWallpaper = v
                    changed.insert("homeWallpaper")
                }
                if let arr = ui["calendarHidden"]?.stringArrayValue, persisted.calendarHidden != arr {
                    persisted.calendarHidden = arr
                    changed.insert("calendarHidden")
                }
                if let dirObj = ui["treeDirections"]?.objectValue {
                    var dirs: [String: String] = [:]
                    for (k, v) in dirObj {
                        if let s = v.stringValue, (s == "horizontal" || s == "vertical") { dirs[k] = s }
                    }
                    if persisted.treeDirections != dirs {
                        persisted.treeDirections = dirs
                        changed.insert("treeDirections")
                    }
                }
            }
            do {
                try savePreferencesToDiskLocked()
            } catch {
                persisted = backup
                throw error
            }
        }
        return (getSettings(), changed)
    }

    public func resetTab(_ tab: BridgeSettingsTab) throws -> (settings: AnyCodable, changedKeys: Set<String>) {
        var changed = Set<String>()
        try lock.withLock {
            let backup = persisted
            for spec in Self.allSpecs where spec.tab == tab {
                // Never reset FTUE completion when resetting General preferences.
                if spec.key == "ftueCompleted" || spec.key == "ftueStep" { continue }
                if persisted.preferences.removeValue(forKey: spec.key) != nil {
                    changed.insert(spec.key)
                }
            }
            if tab == .general {
                if !persisted.homeShown {
                    persisted.homeShown = true
                    changed.insert("homeShown")
                }
            }
            if tab == .appearance {
                persisted.theme = "classic"
                persisted.accent = nil
                persisted.themeColours = [:]
                changed.insert("theme")
            }
            do {
                try savePreferencesToDiskLocked()
            } catch {
                persisted = backup
                throw error
            }
        }
        return (getSettings(), changed)
    }

    // MARK: - FTUE Helpers

    public func getFTUE() -> BridgeFTUEState {
        lock.withLock { persisted.ftue }
    }

    public func completeFTUE(now: Date = Date()) throws -> BridgeFTUEState {
        try lock.withLock {
            let backup = persisted
            persisted.ftue = BridgeFTUEState(
                completed: true,
                currentStep: BridgeFTUEStep.ready.rawValue,
                visitedSteps: Array(0..<BridgeFTUEStep.allCases.count),
                skippedSteps: persisted.ftue.skippedSteps,
                completedAt: now
            )
            persisted.preferences["ftueCompleted"] = .bool(true)
            persisted.preferences["ftueStep"] = .int(BridgeFTUEStep.ready.rawValue)
            do {
                try savePreferencesToDiskLocked()
                return persisted.ftue
            } catch {
                persisted = backup
                throw error
            }
        }
    }

    public func resetFTUE() throws -> BridgeFTUEState {
        try lock.withLock {
            let backup = persisted
            persisted.ftue = BridgeFTUEState(completed: false, currentStep: 0, visitedSteps: [0], skippedSteps: [], completedAt: nil)
            persisted.preferences["ftueCompleted"] = .bool(false)
            persisted.preferences["ftueStep"] = .int(0)
            do {
                try savePreferencesToDiskLocked()
                return persisted.ftue
            } catch {
                persisted = backup
                throw error
            }
        }
    }

    // Typed preference readers for bridge subsystems
    public func refreshSeconds() -> Int {
        lock.withLock { persisted.preferences["refreshSeconds"]?.intValue ?? 30 }
    }

    public func draftWriterKey() -> String {
        lock.withLock { persisted.preferences["draftWriter"]?.stringValue ?? "claudeWhenAvailable" }
    }

    public func draftWriterProvider() -> WriterProvider {
        switch draftWriterKey() {
        case "codexWhenAvailable": return .codex
        case "geminiWhenAvailable": return .gemini
        case "onDeviceOnly": return .onDeviceOnly
        default: return .claude
        }
    }

    public func draftWriterOnDeviceOnly() -> Bool {
        draftWriterProvider() == .onDeviceOnly
    }

    public func smartAutoSort() -> Bool {
        lock.withLock { persisted.preferences["smartAutoSort"]?.boolValue ?? true }
    }

    public func promoAutoFold() -> Bool {
        lock.withLock { persisted.preferences["promoAutoFold"]?.boolValue ?? true }
    }

    public func customAutoSortLabels() -> [String] {
        lock.withLock { persisted.preferences["customAutoSortLabels"]?.stringArrayValue ?? [] }
    }

    public func writingTonePreset() -> String {
        lock.withLock { persisted.preferences["writingTonePreset"]?.stringValue ?? "warm-concise" }
    }

    public func sentMailVoiceMatching() -> Bool {
        lock.withLock { persisted.preferences["sentMailVoiceMatching"]?.boolValue ?? true }
    }

    public func voiceSampleCount() -> Int {
        lock.withLock { min(max(persisted.preferences["voiceSampleCount"]?.intValue ?? 3, 0), 5) }
    }

    public func includeCrossThreadContext() -> Bool {
        lock.withLock { persisted.preferences["includeCrossThreadContext"]?.boolValue ?? true }
    }

    public func aiScannerRole() -> String {
        lock.withLock { persisted.preferences["aiScannerRole"]?.stringValue ?? "automatic" }
    }

    public func aiWriterRole() -> String {
        lock.withLock { persisted.preferences["aiWriterRole"]?.stringValue ?? "automatic" }
    }

    /// Synchronizes AI routing & smart auto-sort keys into `preferences.json` without validation recursion.
    public func syncFromAIRouting(
        scanner: String? = nil,
        writer: String? = nil,
        draftWriter: String? = nil,
        smartAutoSort: Bool? = nil,
        promoAutoFold: Bool? = nil,
        includeCrossThreadContext: Bool? = nil,
        sentMailVoiceMatching: Bool? = nil,
        voiceSampleCount: Int? = nil,
        customAutoSortLabels: [String]? = nil
    ) throws {
        try lock.withLock {
            let backup = persisted
            if let scanner { persisted.preferences["aiScannerRole"] = .string(scanner) }
            if let writer { persisted.preferences["aiWriterRole"] = .string(writer) }
            if let draftWriter { persisted.preferences["draftWriter"] = .string(draftWriter) }
            if let smartAutoSort { persisted.preferences["smartAutoSort"] = .bool(smartAutoSort) }
            if let promoAutoFold { persisted.preferences["promoAutoFold"] = .bool(promoAutoFold) }
            if let includeCrossThreadContext { persisted.preferences["includeCrossThreadContext"] = .bool(includeCrossThreadContext) }
            if let sentMailVoiceMatching { persisted.preferences["sentMailVoiceMatching"] = .bool(sentMailVoiceMatching) }
            if let voiceSampleCount { persisted.preferences["voiceSampleCount"] = .int(min(max(voiceSampleCount, 0), 5)) }
            if let customAutoSortLabels {
                let clean = customAutoSortLabels
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                persisted.preferences["customAutoSortLabels"] = .array(clean.map(AnyCodable.string))
            }
            do {
                try savePreferencesToDiskLocked()
            } catch {
                persisted = backup
                throw error
            }
        }
    }

    public func loadRemoteImagesDefault() -> Bool {
        lock.withLock { (persisted.preferences["remoteImages"]?.stringValue ?? "block") == "load" }
    }

    public func blockTrackersDefault() -> Bool {
        lock.withLock { persisted.preferences["blockTrackers"]?.boolValue ?? true }
    }

    public func clockStyle() -> String {
        lock.withLock { persisted.preferences["clock"]?.stringValue ?? "twelveHour" }
    }

    public func weekStart() -> String {
        lock.withLock { persisted.preferences["weekStart"]?.stringValue ?? "monday" }
    }

    public func showsWeekends() -> Bool {
        lock.withLock { persisted.preferences["showsWeekends"]?.boolValue ?? true }
    }

    public func secondTimeZone() -> String {
        lock.withLock { persisted.preferences["secondTimeZone"]?.stringValue ?? "off" }
    }

    public func hiddenCalendarIDs() -> [String] {
        lock.withLock { persisted.calendarHidden }
    }

    public func treeDirections() -> [String: String] {
        lock.withLock { persisted.treeDirections }
    }

    public func defaultTreeDirection() -> String {
        lock.withLock {
            let raw = persisted.preferences["treeDirection"]?.stringValue ?? "lastUsed"
            return (raw == "horizontal" || raw == "vertical") ? raw : "horizontal"
        }
    }

    public func setTreeDirection(_ axis: String, forProject projectID: Int) throws {
        try lock.withLock {
            let backup = persisted
            persisted.treeDirections[String(projectID)] = axis
            do {
                try savePreferencesToDiskLocked()
            } catch {
                persisted = backup
                throw error
            }
        }
    }

    private func savePreferencesToDiskLocked() throws {
        guard let url = preferencesURL else { return }
        let enc = BridgeCodec.encoder
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try enc.encode(persisted)
        try BridgeFiles.writePrivately(data, to: url)
    }

    private static func isValid(_ value: AnyCodable, for spec: BridgePreferenceSpec) -> Bool {
        switch spec.kind {
        case .bool:
            return value.boolValue != nil
        case .intChoices(let allowed):
            guard let n = value.intValue else { return false }
            return allowed.contains(n)
        case .stringChoices(let allowed):
            guard let s = value.stringValue else { return false }
            return allowed.contains(s)
        case .stringArray:
            guard let list = value.stringArrayValue else { return false }
            return list.count <= 32 && list.allSatisfy { $0.count <= 64 }
        case .lastOrID:
            guard let s = value.stringValue else { return false }
            return !s.trimmingCharacters(in: .whitespaces).isEmpty
        case .timeZoneOrOff:
            guard let s = value.stringValue else { return false }
            return s == "off" || TimeZone(identifier: s) != nil
        }
    }

    private static func isHexColor(_ text: String) -> Bool {
        text.range(of: #"\A#[0-9A-Fa-f]{6}\z"#, options: .regularExpression) != nil
    }

    // MARK: - Profile

    public func getProfile() -> (profile: VoiceProfile, isConfigured: Bool) {
        lock.withLock { (voiceProfile, profileConfigured) }
    }

    public func saveProfile(_ raw: VoiceProfile) throws -> VoiceProfile {
        let name = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw BridgeRPCError.invalidParams("Profile 'name' cannot be empty.")
        }
        let fullName = raw.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = VoiceProfile(
            name: name,
            fullName: fullName.isEmpty ? name : fullName,
            casualSignOff: Self.twoLines(raw.casualSignOff, fallback: "Cheers,\n\(name)"),
            formalSignOff: Self.twoLines(raw.formalSignOff, fallback: "Kind Regards,\n\(name)"),
            style: raw.style.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? VoiceProfile.plainStyle : raw.style.trimmingCharacters(in: .whitespacesAndNewlines),
            likeness: raw.likeness.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? VoiceProfile.plainLikeness : raw.likeness.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        try lock.withLock {
            if let url = profileURL {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try enc.encode(normalized)
                try BridgeFiles.writePrivately(data, to: url)
            }
            voiceProfile = normalized
            profileConfigured = true
        }
        if syncGlobalVoiceProfile {
            VoiceProfile.current = normalized
        }
        return normalized
    }

    private static func twoLines(_ text: String, fallback: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(2)
        return lines.isEmpty ? fallback : lines.joined(separator: "\n")
    }

    // MARK: - Scheduled Sends

    public func listScheduled() -> [BridgeScheduledEmail] {
        lock.withLock {
            scheduledItems.sorted { ($0.sendAt, $0.setAt) < ($1.sendAt, $1.setAt) }
        }
    }

    public func scheduledItem(id: String) -> BridgeScheduledEmail? {
        lock.withLock { scheduledItems.first { $0.id == id } }
    }

    public func scheduledCounts() -> (waiting: Int, failed: Int) {
        lock.withLock {
            let waiting = scheduledItems.filter { $0.state == .waiting }.count
            let failed = scheduledItems.filter { $0.state == .failed }.count
            return (waiting, failed)
        }
    }

    /// Saves a scheduled email durably before returning. Returns false if persistence failed (and reverts in-memory).
    @discardableResult
    public func putScheduled(_ item: BridgeScheduledEmail) -> Bool {
        lock.withLock {
            let backup = scheduledItems
            if let idx = scheduledItems.firstIndex(where: { $0.id == item.id }) {
                scheduledItems[idx] = item
            } else {
                scheduledItems.append(item)
            }
            if !saveScheduledToDiskLocked() {
                scheduledItems = backup
                return false
            }
            return true
        }
    }

    @discardableResult
    public func updateScheduled(id: String, _ mutate: (inout BridgeScheduledEmail) -> Void) -> BridgeScheduledEmail? {
        lock.withLock {
            guard let idx = scheduledItems.firstIndex(where: { $0.id == id }) else { return nil }
            let backup = scheduledItems
            mutate(&scheduledItems[idx])
            if !saveScheduledToDiskLocked() {
                scheduledItems = backup
                return nil
            }
            return scheduledItems[idx]
        }
    }

    @discardableResult
    public func removeScheduled(id: String, removeCopiedFiles: Bool) -> BridgeScheduledEmail? {
        let removed: BridgeScheduledEmail? = lock.withLock {
            guard let idx = scheduledItems.firstIndex(where: { $0.id == id }) else { return nil }
            let backup = scheduledItems
            let item = scheduledItems.remove(at: idx)
            if !saveScheduledToDiskLocked() {
                scheduledItems = backup
                return nil
            }
            return item
        }
        if removed != nil, removeCopiedFiles, let dir = scheduledFilesDir?.appendingPathComponent(id, isDirectory: true) {
            try? FileManager.default.removeItem(at: dir)
        }
        return removed
    }

    /// Copies attached files into `$WOOZY_MAIL_HOME/scheduled-files/<id>/<idx>/` in live mode; passes through in `--demo`.
    public func copyScheduledFiles(_ files: [(name: String, url: URL)], id: String) throws -> [BridgeComposeFile] {
        guard let root = scheduledFilesDir else {
            return files.map { file in
                BridgeComposeFile(local: file.url) ?? BridgeComposeFile(id: file.url.nativeFilePath, name: file.name, size: 0, source: .local(path: file.url.nativeFilePath))
            }
        }
        let fm = FileManager.default
        var copies: [BridgeComposeFile] = []
        for (index, file) in files.enumerated() {
            let safeName = AttachmentNames.safe(file.name.isEmpty ? file.url.lastPathComponent : file.name)
            let slotDir = root.appendingPathComponent(id, isDirectory: true).appendingPathComponent("\(index)", isDirectory: true)
            let dest = slotDir.appendingPathComponent(safeName)
            do {
                try fm.createDirectory(at: slotDir, withIntermediateDirectories: true)
                if fm.fileExists(atPath: dest.nativeFilePath) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: file.url, to: dest)
            } catch {
                try? fm.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
                throw MailError("Could not keep a copy of \(safeName) for Send later.")
            }
            guard let kept = BridgeComposeFile(local: dest) else {
                try? fm.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
                throw MailError("Could not read \(safeName) for Send later.")
            }
            copies.append(kept)
        }
        return copies
    }

    private func saveScheduledToDiskLocked() -> Bool {
        guard let url = scheduledURL else { return true }
        do {
            let enc = BridgeCodec.encoder
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try enc.encode(scheduledItems)
            try BridgeFiles.writePrivately(data, to: url)
            return true
        } catch {
            Log.failure("scheduled", "scheduled.json could not be saved", error)
            return false
        }
    }

    // MARK: - Unsent Drafts

    public func getDrafts() -> BridgeSavedDrafts {
        lock.withLock { drafts }
    }

    public func saveReplyDraft(threadKey: String, reply: BridgeSavedDrafts.Reply) throws {
        try lock.withLock {
            let backup = drafts
            drafts.replies[threadKey] = reply
            do {
                try saveDraftsToDiskLocked()
            } catch {
                drafts = backup
                throw error
            }
        }
    }

    public func saveNewEmailDraft(_ email: BridgeSavedDrafts.NewEmail) throws {
        try lock.withLock {
            let backup = drafts
            drafts.newEmail = email
            do {
                try saveDraftsToDiskLocked()
            } catch {
                drafts = backup
                throw error
            }
        }
    }

    public func deleteReplyDraft(threadKey: String) throws {
        try lock.withLock {
            let backup = drafts
            drafts.replies.removeValue(forKey: threadKey)
            do {
                try saveDraftsToDiskLocked()
            } catch {
                drafts = backup
                throw error
            }
        }
    }

    public func deleteNewEmailDraft() throws {
        try lock.withLock {
            let backup = drafts
            drafts.newEmail = nil
            do {
                try saveDraftsToDiskLocked()
            } catch {
                drafts = backup
                throw error
            }
        }
    }

    private func saveDraftsToDiskLocked() throws {
        guard let url = draftsURL else { return }
        if drafts.isEmpty {
            if FileManager.default.fileExists(atPath: url.nativeFilePath) {
                try FileManager.default.removeItem(at: url)
            }
            return
        }
        let enc = BridgeCodec.encoder
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try enc.encode(drafts)
        try BridgeFiles.writePrivately(data, to: url)
    }

    // MARK: - Handled Marks

    public func handledMessageID(for threadKey: String) -> String? {
        lock.withLock { handledMarks[threadKey]?.messageID }
    }

    public func allHandledMarks() -> [String: String] {
        lock.withLock { handledMarks.mapValues(\.messageID) }
    }

    public func setHandled(threadKey: String, messageID: String?, now: Date = Date()) throws {
        try lock.withLock {
            let backup = handledMarks
            if let messageID {
                handledMarks[threadKey] = BridgeHandledMark(messageID: messageID, markedAt: now)
            } else {
                handledMarks.removeValue(forKey: threadKey)
            }
            guard let url = handledURL else { return }
            do {
                if handledMarks.isEmpty {
                    if FileManager.default.fileExists(atPath: url.nativeFilePath) {
                        try FileManager.default.removeItem(at: url)
                    }
                } else {
                    let enc = BridgeCodec.encoder
                    enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                    try BridgeFiles.writePrivately(try enc.encode(handledMarks), to: url)
                }
            } catch {
                handledMarks = backup
                throw error
            }
        }
    }

    // MARK: - Step Labels

    public func allStepLabels() -> [Int: String] {
        lock.withLock { stepLabels }
    }

    public func setStepLabel(_ rawLabel: String?, for stepIDs: [Int]) throws -> String? {
        let cleaned = StepLabels.clean(rawLabel)
        try lock.withLock {
            let backup = stepLabels
            for id in stepIDs where id > 0 {
                if let cleaned {
                    stepLabels[id] = cleaned
                } else {
                    stepLabels.removeValue(forKey: id)
                }
            }
            guard let url = stepLabelsURL else { return }
            do {
                if stepLabels.isEmpty {
                    if FileManager.default.fileExists(atPath: url.nativeFilePath) {
                        try FileManager.default.removeItem(at: url)
                    }
                } else {
                    let stringMap = Dictionary(uniqueKeysWithValues: stepLabels.map { (String($0.key), $0.value) })
                    let enc = JSONEncoder()
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try BridgeFiles.writePrivately(try enc.encode(stringMap), to: url)
                }
            } catch {
                stepLabels = backup
                throw error
            }
        }
        return cleaned
    }

    // MARK: - Reply Snippets & Calendar Sets

    public func listSnippets() -> [BridgeReplySnippet] {
        lock.withLock { snippets }
    }

    public func saveSnippet(_ snippet: BridgeReplySnippet) throws -> BridgeReplySnippet {
        try lock.withLock {
            let backup = snippets
            if let idx = snippets.firstIndex(where: { $0.id == snippet.id }) {
                snippets[idx] = snippet
            } else {
                snippets.append(snippet)
            }
            do {
                try saveSnippetsToDiskLocked()
                return snippet
            } catch {
                snippets = backup
                throw error
            }
        }
    }

    @discardableResult
    public func deleteSnippet(id: String) throws -> Bool {
        try lock.withLock {
            let backup = snippets
            let before = snippets.count
            snippets.removeAll { $0.id == id }
            guard snippets.count != before else { return false }
            do {
                try saveSnippetsToDiskLocked()
                return true
            } catch {
                snippets = backup
                throw error
            }
        }
    }

    private func saveSnippetsToDiskLocked() throws {
        guard let url = snippetsURL else { return }
        let enc = BridgeCodec.encoder
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try BridgeFiles.writePrivately(try enc.encode(snippets), to: url)
    }

    public func listCalendarSets() -> [BridgeCalendarSet] {
        lock.withLock { calendarSets }
    }

    public func saveCalendarSet(_ set: BridgeCalendarSet) throws -> BridgeCalendarSet {
        try lock.withLock {
            let backup = calendarSets
            if let idx = calendarSets.firstIndex(where: { $0.id == set.id }) {
                calendarSets[idx] = set
            } else if let byName = calendarSets.firstIndex(where: { $0.name.caseInsensitiveCompare(set.name) == .orderedSame }) {
                calendarSets[byName].name = set.name
                calendarSets[byName].shownIDs = set.shownIDs
            } else {
                calendarSets.append(set)
            }
            do {
                try saveCalendarSetsToDiskLocked()
                return calendarSets.first { $0.id == set.id || $0.name.caseInsensitiveCompare(set.name) == .orderedSame } ?? set
            } catch {
                calendarSets = backup
                throw error
            }
        }
    }

    @discardableResult
    public func deleteCalendarSet(id: String) throws -> Bool {
        try lock.withLock {
            let backup = calendarSets
            let before = calendarSets.count
            calendarSets.removeAll { $0.id == id }
            guard calendarSets.count != before else { return false }
            do {
                try saveCalendarSetsToDiskLocked()
                return true
            } catch {
                calendarSets = backup
                throw error
            }
        }
    }

    private func saveCalendarSetsToDiskLocked() throws {
        guard let url = calendarSetsURL else { return }
        let enc = BridgeCodec.encoder
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try BridgeFiles.writePrivately(try enc.encode(calendarSets), to: url)
    }

    // MARK: - Non-Secret Account Metadata (accounts.json)

    public struct GmailOverride: Equatable, Sendable {
        public var label: String?
        public var colorIndex: Int?
        public var hidden: Bool
    }

    public func gmailOverrides() -> [String: GmailOverride] {
        lock.withLock {
            guard let home = homeDir else { return [:] }
            let url = OutlookAccounts.file(home: home)
            guard let data = try? Data(contentsOf: url),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entries = (root["gmail"] as? [String: Any])?["accounts"] as? [[String: Any]] else { return [:] }
            var found: [String: GmailOverride] = [:]
            for entry in entries {
                guard let email = (entry["email"] as? String)?.lowercased(), !email.isEmpty else { continue }
                let label = (entry["label"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
                let colorIndex = BridgeJSON.intValue(entry["colorIndex"])
                let hidden = BridgeJSON.boolValue(entry["hidden"]) ?? false
                found[email] = GmailOverride(label: label, colorIndex: colorIndex, hidden: hidden)
            }
            return found
        }
    }

    public func setGmailMeta(_ email: String, label: String? = nil, colorIndex: Int? = nil, hidden: Bool? = nil) throws {
        try lock.withLock {
            guard let home = homeDir else { return }
            try editAccountsJSONLocked(home: home) { root in
                var gmail = root["gmail"] as? [String: Any] ?? [:]
                var entries = gmail["accounts"] as? [[String: Any]] ?? []
                let key = email.lowercased()
                var index = entries.firstIndex { ($0["email"] as? String)?.lowercased() == key }
                if index == nil {
                    entries.append(["email": email])
                    index = entries.count - 1
                }
                if let label { entries[index!]["label"] = label }
                if let colorIndex { entries[index!]["colorIndex"] = colorIndex }
                if let hidden { entries[index!]["hidden"] = hidden ? true : nil }
                gmail["accounts"] = entries
                root["gmail"] = gmail
            }
        }
    }

    public func allSignatures() -> [String: String] {
        lock.withLock {
            guard let home = homeDir else {
                return demoSignatures
            }
            let url = OutlookAccounts.file(home: home)
            guard let data = try? Data(contentsOf: url),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let kept = root["signatures"] as? [String: Any] else { return [:] }
            var out: [String: String] = [:]
            for (id, val) in kept {
                if let s = (val as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    out[id.lowercased()] = s
                }
            }
            return out
        }
    }

    public func setSignature(_ text: String?, for accountID: String) throws {
        let cleaned = text?.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalText = (cleaned?.isEmpty == false) ? cleaned : nil
        try lock.withLock {
            guard let home = homeDir else {
                demoSignatures[accountID.lowercased()] = finalText
                return
            }
            try editAccountsJSONLocked(home: home) { root in
                var kept = root["signatures"] as? [String: Any] ?? [:]
                kept[accountID.lowercased()] = finalText
                root["signatures"] = kept.isEmpty ? nil : kept
            }
        }
    }

    /// Reads and atomically rewrites `accounts.json` privately while stripping any stray `"password"` keys (SECURITY.md).
    /// Caller MUST hold `lock`.
    private func editAccountsJSONLocked(home: URL, _ mutate: (inout [String: Any]) throws -> Void) throws {
        let url = OutlookAccounts.file(home: home)
        var root: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.nativeFilePath) {
            let data = try Data(contentsOf: url)
            if !data.isEmpty {
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw MailError("accounts.json is not a JSON object.")
                }
                root = obj
            }
        }
        try mutate(&root)
        // Defense in depth: strip any hand-edited password keys from imap entries on save.
        if var imap = root["imap"] as? [String: Any], var accounts = imap["accounts"] as? [[String: Any]] {
            accounts = accounts.map { var entry = $0; entry["password"] = nil; return entry }
            imap["accounts"] = accounts
            root["imap"] = imap
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try BridgeFiles.writePrivately(data, to: url)
    }

    public func flush() {
        lock.withLock {
            try? savePreferencesToDiskLocked()
            _ = saveScheduledToDiskLocked()
            try? saveDraftsToDiskLocked()
            try? saveSnippetsToDiskLocked()
            try? saveCalendarSetsToDiskLocked()
        }
    }
}
