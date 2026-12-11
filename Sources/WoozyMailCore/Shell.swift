// Runs a command-line tool (gog, claude, woozyctl) with arguments passed as an array, never through a shell, with a timeout.
import Dispatch
import Foundation
import Synchronization
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
#endif

public struct ShellResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var succeeded: Bool { status == 0 }
    public init(status: Int32, stdout: String, stderr: String) { self.status = status; self.stdout = stdout; self.stderr = stderr }
}

/// A tool was stopped for taking too long. Kept apart from other failures because a command that changes something (a send)
/// may have done it before it was stopped.
public struct CommandTimedOut: Error, LocalizedError, Hashable, Sendable {
    public var tool: String
    public var seconds: Int
    public init(tool: String, seconds: Int) { self.tool = tool; self.seconds = seconds }
    public var errorDescription: String? { "\(tool) took longer than \(seconds) seconds." }
}

public protocol CommandRunning: Sendable {
    /// Arguments are passed as-is; nothing is interpreted by a shell, so email text can never become a command.
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult
    /// Runs a tool with optional clean-environment replacement (no parent env inheritance) and explicit working directory.
    func run(
        _ executable: String,
        _ arguments: [String],
        stdin: String?,
        environment: [String: String]?,
        replaceEnvironment: Bool,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ShellResult
}

public extension CommandRunning {
    func run(_ executable: String, _ arguments: [String], stdin: String? = nil, timeout: TimeInterval = 90) async throws -> ShellResult {
        try await run(executable, arguments, stdin: stdin, environment: nil, timeout: timeout)
    }

    func run(
        _ executable: String,
        _ arguments: [String],
        stdin: String?,
        environment: [String: String]?,
        replaceEnvironment: Bool,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ShellResult {
        try await run(executable, arguments, stdin: stdin, environment: environment, timeout: timeout)
    }
}

public struct ProcessRunner: CommandRunning {
    /// How long a timed-out child gets after SIGTERM before SIGKILL.
    static let killGrace: TimeInterval = 5
    /// How long we keep draining pipes after a child exits (bounds grandchild-held pipes).
    static let drainGrace: TimeInterval = 2
    /// Cap per output stream (stdout / stderr) so runaway output cannot exhaust memory.
    static let maxOutputBytes = 32 * 1024 * 1024

    let killGrace: TimeInterval
    let drainGrace: TimeInterval
    let maxOutputBytes: Int

    public init() {
        self.killGrace = Self.killGrace
        self.drainGrace = Self.drainGrace
        self.maxOutputBytes = Self.maxOutputBytes
    }

    init(killGrace: TimeInterval = Self.killGrace, drainGrace: TimeInterval = Self.drainGrace, maxOutputBytes: Int = Self.maxOutputBytes) {
        self.killGrace = killGrace
        self.drainGrace = drainGrace
        self.maxOutputBytes = maxOutputBytes
    }

    public func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        try await run(
            executable,
            arguments,
            stdin: stdin,
            environment: environment,
            replaceEnvironment: false,
            workingDirectory: nil,
            timeout: timeout
        )
    }

    public func run(
        _ executable: String,
        _ arguments: [String],
        stdin: String?,
        environment: [String: String]?,
        replaceEnvironment: Bool,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ShellResult {
        let session = ProcessSession(
            executable: executable,
            arguments: arguments,
            stdinData: stdin.flatMap { $0.isEmpty ? nil : Data($0.utf8) },
            environment: environment,
            replaceEnvironment: replaceEnvironment,
            workingDirectory: workingDirectory,
            timeout: timeout,
            killGrace: killGrace,
            drainGrace: drainGrace,
            maxOutputBytes: maxOutputBytes,
            onOutput: nil
        )
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(continuation: continuation)
            }
        } onCancel: {
            session.cancel()
        }
    }
}

// MARK: - Windows Environment, Tool Search, and Batch-Shim Safety Helpers

/// Builds a child process environment on Windows: preserves `Path` casing without duplicates,
/// prepends Windows tool directories joined by `;`, sets `TZ`, and applies overrides case-insensitively.
enum WindowsEnvironment {
    static func defaultExtraPaths(environment: [String: String], appDirectory: String?) -> [String] {
        var paths: [String] = []
        if let appDirectory, !appDirectory.isEmpty {
            paths.append(appDirectory)
        }
        let userProfile = PlatformPaths.windowsHomeDirectory(environment: environment, fallback: "")
        if !userProfile.isEmpty {
            paths.append(joinWindowsPath(userProfile, ".local\\bin"))
        }
        if let localAppData = PlatformPaths.environmentValue("LOCALAPPDATA", in: environment, caseInsensitive: true),
           !localAppData.isEmpty {
            paths.append(joinWindowsPath(localAppData, "Microsoft\\WinGet\\Links"))
        }
        if !userProfile.isEmpty {
            paths.append(joinWindowsPath(userProfile, "scoop\\shims"))
        }
        if let appData = PlatformPaths.environmentValue("APPDATA", in: environment, caseInsensitive: true),
           !appData.isEmpty {
            paths.append(joinWindowsPath(appData, "npm"))
        }
        paths.append("C:\\ProgramData\\chocolatey\\bin")
        return paths
    }

    static func merged(
        base: [String: String],
        extraPaths: [String],
        timeZone: String,
        overrides: [String: String]?
    ) -> [String: String] {
        var env = base

        // Preserve existing PATH key casing (preferring "Path" on Windows) and collapse any case-variant duplicates deterministically.
        let pathKeys = env.keys.filter { $0.caseInsensitiveCompare("PATH") == .orderedSame }.sorted()
        let pathKey = pathKeys.first { $0 == "Path" } ?? pathKeys.first ?? "Path"
        let orderedPathKeys = [pathKey] + pathKeys.filter { $0 != pathKey }
        let existingEntries = orderedPathKeys
            .compactMap { env[$0] }
            .flatMap { $0.split(separator: ";", omittingEmptySubsequences: true) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for key in pathKeys where key != pathKey {
            env.removeValue(forKey: key)
        }

        var combined: [String] = []
        var seen = Set<String>()
        for entry in extraPaths + existingEntries {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normalized = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
            if seen.insert(normalized).inserted {
                combined.append(trimmed)
            }
        }
        env[pathKey] = combined.joined(separator: ";")

        setCaseInsensitive("TZ", value: timeZone, in: &env)
        for (key, value) in overrides ?? [:] {
            setCaseInsensitive(key, value: value, in: &env)
        }
        return env
    }

    static func setCaseInsensitive(_ key: String, value: String, in env: inout [String: String]) {
        let matches = env.keys.filter { $0.caseInsensitiveCompare(key) == .orderedSame }.sorted()
        if let target = matches.first(where: { $0 == key }) ?? matches.first {
            for duplicate in matches where duplicate != target {
                env.removeValue(forKey: duplicate)
            }
            env[target] = value
        } else {
            env[key] = value
        }
    }

    static func joinWindowsPath(_ base: String, _ component: String) -> String {
        let trimmedBase = base.hasSuffix("\\") || base.hasSuffix("/") ? String(base.dropLast()) : base
        let trimmedComponent = component.hasPrefix("\\") || component.hasPrefix("/") ? String(component.dropFirst()) : component
        return trimmedBase + "\\" + trimmedComponent
    }

    /// Encodes a deduplicated, ordinal-case-insensitive sorted UTF-16 environment block for Win32 `CREATE_UNICODE_ENVIRONMENT`.
    static func buildUnicodeBlock(_ environment: [String: String]) -> [UInt16] {
        var deduped: [String: String] = [:]
        for key in environment.keys.sorted() {
            guard !key.isEmpty, !key.contains("="), !key.contains("\0"),
                  let value = environment[key], !value.contains("\0") else { continue }
            if let existing = deduped.keys.first(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
                deduped.removeValue(forKey: existing)
            }
            deduped[key] = value
        }
        let sorted = deduped.sorted {
            $0.key.compare($1.key, options: [.caseInsensitive, .literal]) == .orderedAscending
        }
        var block: [UInt16] = []
        for (key, value) in sorted {
            block.append(contentsOf: "\(key)=\(value)".utf16)
            block.append(0)
        }
        if block.isEmpty { block.append(0) }
        block.append(0)
        return block
    }
}

/// Quotes argv entries using standard MSVCRT `CommandLineToArgvW` rules for Win32 `CreateProcessW` (zero shell invocation).
enum WindowsCommandLine {
    static func quote(_ arg: String) -> String {
        let needsQuotes = arg.isEmpty || arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\u{0B}" || $0 == "\"" })
        guard needsQuotes else { return arg }
        var out = "\""
        var backslashes = 0
        for ch in arg {
            if ch == "\\" {
                backslashes += 1
            } else if ch == "\"" {
                out.append(String(repeating: "\\", count: backslashes * 2 + 1))
                out.append("\"")
                backslashes = 0
            } else {
                if backslashes > 0 {
                    out.append(String(repeating: "\\", count: backslashes))
                    backslashes = 0
                }
                out.append(ch)
            }
        }
        if backslashes > 0 {
            out.append(String(repeating: "\\", count: backslashes * 2))
        }
        out.append("\"")
        return out
    }

    static func format(executable: String, arguments: [String]) -> String {
        ([executable] + arguments).map(quote).joined(separator: " ")
    }
}

/// Resolves Windows executables across `extra`, standard user tool locations, and `;`-delimited `Path`/`PATH`,
/// preferring native `.exe` binaries before `.com`/`.cmd`/`.bat` shims.
enum WindowsToolSearch {
    static let preferredExtensions = [".exe", ".com", ".cmd", ".bat"]

    static func candidateExtensions(for name: String) -> [String] {
        let lower = name.lowercased()
        if preferredExtensions.contains(where: { lower.hasSuffix($0) }) {
            return [""]
        }
        let lastComponent = name.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? name
        if let dot = lastComponent.lastIndex(of: "."), dot != lastComponent.startIndex, dot != lastComponent.index(before: lastComponent.endIndex) {
            return [""]
        }
        return preferredExtensions
    }

    static func stem(of name: String) -> String {
        let last = name.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? name
        let lower = last.lowercased()
        for ext in preferredExtensions where lower.hasSuffix(ext) {
            return String(last.dropLast(ext.count))
        }
        return last
    }

    static func searchDirectories(environment: [String: String], appDirectory: String?, toolName: String) -> [String] {
        var dirs: [String] = []
        if let appDirectory, !appDirectory.isEmpty {
            dirs.append(appDirectory)
        }
        let userProfile = PlatformPaths.windowsHomeDirectory(environment: environment, fallback: "")
        let localAppData = PlatformPaths.environmentValue("LOCALAPPDATA", in: environment, caseInsensitive: true) ?? ""
        let appData = PlatformPaths.environmentValue("APPDATA", in: environment, caseInsensitive: true) ?? ""
        let pathValue = PlatformPaths.environmentValue("PATH", in: environment, caseInsensitive: true) ?? ""
        let toolStem = stem(of: toolName)

        if !userProfile.isEmpty {
            dirs.append(WindowsEnvironment.joinWindowsPath(userProfile, ".local\\bin"))
        }
        if !localAppData.isEmpty {
            dirs.append(WindowsEnvironment.joinWindowsPath(localAppData, "Microsoft\\WinGet\\Links"))
            if !toolStem.isEmpty {
                dirs.append(WindowsEnvironment.joinWindowsPath(localAppData, "Programs\\\(toolStem)"))
                dirs.append(WindowsEnvironment.joinWindowsPath(localAppData, toolStem))
            }
            dirs.append(WindowsEnvironment.joinWindowsPath(localAppData, "Volta\\bin"))
            dirs.append(WindowsEnvironment.joinWindowsPath(localAppData, "pnpm"))
            dirs.append(WindowsEnvironment.joinWindowsPath(localAppData, "Yarn\\bin"))
        }
        if let nvmSymlink = PlatformPaths.environmentValue("NVM_SYMLINK", in: environment, caseInsensitive: true),
           !nvmSymlink.isEmpty {
            dirs.append(nvmSymlink)
        }
        if !userProfile.isEmpty {
            dirs.append(WindowsEnvironment.joinWindowsPath(userProfile, "scoop\\shims"))
            dirs.append(WindowsEnvironment.joinWindowsPath(userProfile, ".bun\\bin"))
            dirs.append(WindowsEnvironment.joinWindowsPath(userProfile, ".cargo\\bin"))
        }
        if !appData.isEmpty {
            dirs.append(WindowsEnvironment.joinWindowsPath(appData, "npm"))
            dirs.append(WindowsEnvironment.joinWindowsPath(appData, "fnm\\aliases\\default"))
        }
        dirs.append("C:\\ProgramData\\chocolatey\\bin")
        dirs += pathValue
            .split(separator: ";", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }

        var unique: [String] = []
        var seen = Set<String>()
        for dir in dirs {
            let norm = dir.lowercased()
            if seen.insert(norm).inserted {
                unique.append(dir)
            }
        }
        return unique
    }

    static func find(
        _ name: String,
        extra: [String],
        environment: [String: String],
        appDirectory: String?,
        isExecutableFile: (String) -> Bool,
        isDirectory: (String) -> Bool = { _ in false }
    ) -> String? {
        let exts = candidateExtensions(for: name)

        for entry in extra where !entry.isEmpty {
            if isExecutableFile(entry) { return entry }
            if isDirectory(entry) {
                for ext in exts {
                    let candidate = WindowsEnvironment.joinWindowsPath(entry, name + ext)
                    if isExecutableFile(candidate) { return candidate }
                }
            } else {
                for ext in exts where !ext.isEmpty {
                    let candidate = entry + ext
                    if isExecutableFile(candidate) { return candidate }
                }
            }
        }

        let dirs = searchDirectories(environment: environment, appDirectory: appDirectory, toolName: name)
        for dir in dirs {
            for ext in exts {
                let candidate = WindowsEnvironment.joinWindowsPath(dir, name + ext)
                if isExecutableFile(candidate) { return candidate }
            }
        }
        return nil
    }
}

/// Prevents CVE-2024-24576 ("BatBadBut") shell argument injection when a Windows tool resolves to a `.cmd`/`.bat` shim:
/// prefers a sibling `.exe`, unwraps npm JS shims directly to `node.exe <script>`, and refuses shell metacharacters otherwise.
enum WindowsBatchDefense {
    private static let npmScriptRegex = try! NSRegularExpression(
        pattern: #""(?:%~dp0[\\/]?|%dp0%[\\/])([^"\r\n]+\.(?:c|m)?js)""#,
        options: [.caseInsensitive]
    )
    private static let unsafeCmdCharacters: CharacterSet = {
        var set = CharacterSet(charactersIn: "\r\n\0&|<>^%\"!();,='`")
        for codePoint in UInt32(0x01)...UInt32(0x1F) {
            if let scalar = UnicodeScalar(codePoint) { set.insert(scalar) }
        }
        if let del = UnicodeScalar(0x7F) { set.insert(del) }
        return set
    }()

    static func isBatchScript(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".cmd") || lower.hasSuffix(".bat")
    }

    static func resolve(
        executable: String,
        arguments: [String],
        readText: (String) -> String?,
        fileExists: (String) -> Bool,
        findNode: () -> String?
    ) throws -> (executable: String, arguments: [String]) {
        guard isBatchScript(executable) else {
            return (executable, arguments)
        }

        // 1. Prefer a native sibling .exe if present alongside the .cmd/.bat wrapper.
        let siblingExe = String(executable.dropLast(4)) + ".exe"
        if fileExists(siblingExe) {
            return (siblingExe, arguments)
        }

        // 2. Unwrap npm-style shims ("%dp0%\node_modules\...\cli.js") directly to node.exe without cmd.exe.
        if let text = readText(executable), let unwrapped = unwrapNpmShim(
            shimPath: executable,
            contents: text,
            fileExists: fileExists,
            findNode: findNode
        ) {
            return (unwrapped.executable, unwrapped.prefixArguments + arguments)
        }

        // 3. Refuse non-unwrappable batch scripts outright so cmd.exe is never invoked (mitigates CVE-2024-24576).
        let name = URL(fileURLWithPath: executable).lastPathComponent
        throw MailError("Refused to run Windows batch script '\(name)' because batch wrappers invoke cmd.exe. Install the native .exe tool instead.")
    }

    static func unwrapNpmShim(
        shimPath: String,
        contents: String,
        fileExists: (String) -> Bool,
        findNode: () -> String?
    ) -> (executable: String, prefixArguments: [String])? {
        let ns = contents as NSString
        guard let match = npmScriptRegex.firstMatch(in: contents, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        let relativeRaw = ns.substring(with: match.range(at: 1))
        let relative = relativeRaw.replacingOccurrences(of: "/", with: "\\")
        let components = relative.split(separator: "\\", omittingEmptySubsequences: false).map(String.init)
        guard !relative.isEmpty,
              !relative.hasPrefix("\\"),
              !components.contains(".."),
              !components.contains("."),
              !components.contains(where: \.isEmpty) else { return nil }

        let parent = parentWindowsDirectory(of: shimPath)
        guard !parent.isEmpty else { return nil }
        let scriptPath = WindowsEnvironment.joinWindowsPath(parent, relative)
        guard fileExists(scriptPath) else { return nil }

        let siblingNode = WindowsEnvironment.joinWindowsPath(parent, "node.exe")
        if fileExists(siblingNode) {
            return (siblingNode, [scriptPath])
        }
        if let node = findNode() {
            return (node, [scriptPath])
        }
        return nil
    }

    static func validateBatchArguments(_ arguments: [String]) throws {
        for argument in arguments {
            if argument.hasSuffix("\\") || argument.unicodeScalars.contains(where: { unsafeCmdCharacters.contains($0) }) {
                throw MailError("Refused to pass shell-sensitive characters to a Windows batch script; install the native .exe tool instead.")
            }
        }
    }

    private static func parentWindowsDirectory(of path: String) -> String {
        guard let sep = path.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return "" }
        return String(path[..<sep])
    }
}

#if canImport(Darwin)
/// Event-driven child-process session serialized on a private GCD queue: zero blocking threads, bounded output capture,
/// incremental UTF-8 streaming, non-blocking stdin delivery, and bounded post-exit pipe drain.
final class ProcessSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "woozy-mail.process", qos: .userInitiated)
    private let executable: String
    private let arguments: [String]
    private let stdinData: Data?
    private let environment: [String: String]?
    private let replaceEnvironment: Bool
    private let workingDirectory: URL?
    private let timeout: TimeInterval
    private let killGrace: TimeInterval
    private let drainGrace: TimeInterval
    private let maxOutputBytes: Int
    private let onOutput: (@Sendable (String) -> Void)?

    private var continuation: CheckedContinuation<ShellResult, Error>?
    private var process: Process?
    private var outSource: DispatchSourceRead?
    private var errSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var outReadHandle: FileHandle?
    private var errReadHandle: FileHandle?
    private var timeoutTimer: DispatchSourceTimer?
    private var killTimer: DispatchSourceTimer?
    private var drainTimer: DispatchSourceTimer?

    private var outData = Data()
    private var errData = Data()
    private var outDecoder = UTF8StreamDecoder()
    private var errDecoder = UTF8StreamDecoder()
    private var stdinOffset = 0

    private var started = false
    private var processExited = false
    private var terminationStatus: Int32 = 0
    private var openPipes = 0
    private var didTimeOut = false
    private var wasCancelled = false
    private var finished = false

    init(executable: String, arguments: [String], stdinData: Data?, environment: [String: String]?,
         replaceEnvironment: Bool = false, workingDirectory: URL? = nil,
         timeout: TimeInterval, killGrace: TimeInterval, drainGrace: TimeInterval, maxOutputBytes: Int,
         onOutput: (@Sendable (String) -> Void)?) {
        self.executable = executable
        self.arguments = arguments
        self.stdinData = stdinData
        self.environment = environment
        self.replaceEnvironment = replaceEnvironment
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.killGrace = killGrace
        self.drainGrace = drainGrace
        self.maxOutputBytes = maxOutputBytes
        self.onOutput = onOutput
    }

    func start(continuation: CheckedContinuation<ShellResult, Error>) {
        queue.async { self.handleStart(continuation) }
    }

    func cancel() {
        queue.async { self.handleCancel() }
    }

    private func handleStart(_ continuation: CheckedContinuation<ShellResult, Error>) {
        self.continuation = continuation
        if wasCancelled {
            finish()
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        if replaceEnvironment {
            process.environment = environment ?? [:]
        } else {
            var env = ProcessInfo.processInfo.environment
            // A GUI app gets a bare PATH; include Homebrew, version managers, and user bins without trailing empty entries.
            let extra = Tool.searchDirectories(environment: env)
            env["PATH"] = extra.joined(separator: ":")
            env["TZ"] = LocalTime.identifier
            for (key, value) in environment ?? [:] { env[key] = value }
            process.environment = env
        }

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let inputPipe: Pipe?
        if stdinData != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            inputPipe = pipe
        } else {
            // Nothing to read: a tool that asks a question gets end-of-file and fails, rather than waiting for good.
            process.standardInput = FileHandle.nullDevice
            inputPipe = nil
        }

        process.terminationHandler = { [self] proc in
            let status = proc.terminationStatus
            self.queue.async { self.handleTermination(status: status) }
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            try? out.fileHandleForReading.close()
            try? out.fileHandleForWriting.close()
            try? err.fileHandleForReading.close()
            try? err.fileHandleForWriting.close()
            if let inputPipe {
                try? inputPipe.fileHandleForReading.close()
                try? inputPipe.fileHandleForWriting.close()
            }
            finished = true
            let cont = self.continuation
            self.continuation = nil
            cont?.resume(throwing: MailError("Could not start \(executable): \(error.localizedDescription)"))
            return
        }

        self.process = process
        self.started = true
        self.openPipes = 2

        installReadSource(pipe: out, isStdout: true)
        installReadSource(pipe: err, isStdout: false)
        if let inputPipe, let stdinData {
            installWriteSource(pipe: inputPipe, data: stdinData)
        }
        installTimeoutTimer()
    }

    private func installReadSource(pipe: Pipe, isStdout: Bool) {
        let handle = pipe.fileHandleForReading
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        if isStdout {
            outSource = source
            outReadHandle = handle
        } else {
            errSource = source
            errReadHandle = handle
        }
        source.setEventHandler { [self] in
            self.drainReadFD(fd, isStdout: isStdout, closeOnEOF: true)
        }
        source.setCancelHandler {
            // Keep `pipe` alive until the handle closes so FileHandle.deinit never races or double-closes.
            _ = pipe
            try? handle.close()
        }
        source.resume()
    }

    private func installWriteSource(pipe: Pipe, data: Data) {
        let handle = pipe.fileHandleForWriting
        let fd = handle.fileDescriptor
        // A child that exits before reading all of stdin must give EPIPE, not a SIGPIPE that kills the whole app.
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }

        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        writeSource = source
        source.setEventHandler { [self] in
            guard self.writeSource != nil else { return }
            while self.stdinOffset < data.count {
                let written = data.withUnsafeBytes { raw -> Int in
                    guard let base = raw.baseAddress else { return 0 }
                    return Darwin.write(fd, base.advanced(by: self.stdinOffset), data.count - self.stdinOffset)
                }
                if written > 0 {
                    self.stdinOffset += written
                } else if written < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { return }
                    // EPIPE or other fatal write error: child closed stdin.
                    self.cancelWriteSource()
                    return
                } else {
                    self.cancelWriteSource()
                    return
                }
            }
            self.cancelWriteSource()
        }
        source.setCancelHandler {
            _ = pipe
            try? handle.close()
        }
        source.resume()
    }

    private func installTimeoutTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, timeout))
        timer.setEventHandler { [self] in
            self.handleTimeout()
        }
        timeoutTimer = timer
        timer.resume()
    }

    private func drainReadFD(_ fd: Int32, isStdout: Bool, closeOnEOF: Bool) {
        guard (isStdout ? outSource : errSource) != nil else { return }
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                let chunk = Data(buffer[0..<count])
                appendCaptured(chunk, isStdout: isStdout)
                if let onOutput {
                    let piece = isStdout ? outDecoder.decode(chunk) : errDecoder.decode(chunk)
                    if !piece.isEmpty { onOutput(piece) }
                }
            } else if count == 0 {
                if closeOnEOF { closeReadSource(isStdout: isStdout) }
                return
            } else {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if closeOnEOF { closeReadSource(isStdout: isStdout) }
                return
            }
        }
    }

    private func appendCaptured(_ chunk: Data, isStdout: Bool) {
        if isStdout {
            let remaining = maxOutputBytes - outData.count
            if remaining > 0 {
                outData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        } else {
            let remaining = maxOutputBytes - errData.count
            if remaining > 0 {
                errData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        }
    }

    private func closeReadSource(isStdout: Bool) {
        if isStdout {
            guard let source = outSource else { return }
            outSource = nil
            outReadHandle = nil
            if let onOutput {
                let tail = outDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
            source.cancel()
        } else {
            guard let source = errSource else { return }
            errSource = nil
            errReadHandle = nil
            if let onOutput {
                let tail = errDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
            source.cancel()
        }
        openPipes -= 1
        maybeFinish()
    }

    private func cancelWriteSource() {
        guard let source = writeSource else { return }
        writeSource = nil
        source.cancel()
    }

    private func handleTimeout() {
        timeoutTimer?.cancel()
        timeoutTimer = nil
        // Only this flag says the timeout fired: a child that crashes on its own signal is not a timeout, and one that
        // traps SIGTERM and exits with a code still is.
        guard !finished, !processExited, let process, process.isRunning else { return }
        didTimeOut = true
        terminate(process)
    }

    private func handleCancel() {
        guard !finished else { return }
        // A stop that lands after the tool already finished changes nothing: its own result stands.
        if processExited { return }
        wasCancelled = true
        guard started, let process, process.isRunning else { return }
        terminate(process)
    }

    private func terminate(_ process: Process) {
        let pid = process.processIdentifier
        process.terminate()
        guard killTimer == nil else { return }
        // A child that ignores SIGTERM is killed outright, so we can never wait for good.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, killGrace))
        timer.setEventHandler { [self] in
            self.killTimer?.cancel()
            self.killTimer = nil
            if !self.finished, !self.processExited, process.isRunning {
                kill(pid, SIGKILL)
            }
        }
        killTimer = timer
        timer.resume()
    }

    private func handleTermination(status: Int32) {
        guard !finished, !processExited else { return }
        processExited = true
        terminationStatus = status
        timeoutTimer?.cancel()
        timeoutTimer = nil
        killTimer?.cancel()
        killTimer = nil
        cancelWriteSource()

        if openPipes <= 0 {
            finish()
        } else {
            // Something the tool started (e.g., a grandchild or browser opener) can keep a pipe open; wait only briefly.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + max(0, drainGrace))
            timer.setEventHandler { [self] in
                self.drainTimer?.cancel()
                self.drainTimer = nil
                self.forceCloseOpenPipes()
            }
            drainTimer = timer
            timer.resume()
        }
    }

    private func forceCloseOpenPipes() {
        guard !finished else { return }
        if let handle = outReadHandle, outSource != nil {
            drainReadFD(handle.fileDescriptor, isStdout: true, closeOnEOF: false)
            closeReadSource(isStdout: true)
        }
        if let handle = errReadHandle, errSource != nil {
            drainReadFD(handle.fileDescriptor, isStdout: false, closeOnEOF: false)
            closeReadSource(isStdout: false)
        }
        if !finished { finish() }
    }

    private func maybeFinish() {
        guard processExited, openPipes <= 0 else { return }
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true

        timeoutTimer?.cancel(); timeoutTimer = nil
        killTimer?.cancel(); killTimer = nil
        drainTimer?.cancel(); drainTimer = nil
        cancelWriteSource()
        if let source = outSource {
            outSource = nil
            outReadHandle = nil
            source.cancel()
        }
        if let source = errSource {
            errSource = nil
            errReadHandle = nil
            source.cancel()
        }
        process?.terminationHandler = nil
        process = nil

        let cont = continuation
        continuation = nil

        if wasCancelled {
            cont?.resume(throwing: CancellationError())
        } else if didTimeOut {
            cont?.resume(throwing: CommandTimedOut(tool: URL(fileURLWithPath: executable).lastPathComponent, seconds: Int(timeout)))
        } else {
            cont?.resume(returning: ShellResult(
                status: terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            ))
        }
    }
}
#elseif os(Windows)
/// Coordinates clean cancellation of synchronous Win32 pipe reader/writer threads via `CancelSynchronousIo`.
private final class PipeWorkerState: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var threadHandle: HANDLE?

    var isStopped: Bool { lock.withLock { stopped } }

    /// Registers the current Win32 thread handle so `stop()` can abort pending synchronous I/O via `CancelSynchronousIo`.
    func registerCurrentThread() -> Bool {
        var duplicated: HANDLE?
        let ok = DuplicateHandle(
            GetCurrentProcess(),
            GetCurrentThread(),
            GetCurrentProcess(),
            &duplicated,
            0,
            false,
            DWORD(DUPLICATE_SAME_ACCESS)
        )
        guard ok, let handle = duplicated else {
            return !isStopped
        }
        let shouldRun: Bool = lock.withLock {
            if stopped { return false }
            threadHandle = handle
            return true
        }
        if !shouldRun {
            _ = CloseHandle(handle)
        }
        return shouldRun
    }

    func unregisterCurrentThread() {
        let handle: HANDLE? = lock.withLock {
            let current = threadHandle
            threadHandle = nil
            return current
        }
        if let handle {
            _ = CloseHandle(handle)
        }
    }

    func stop() {
        lock.withLock {
            stopped = true
            if let handle = threadHandle {
                _ = CancelSynchronousIo(handle)
            }
        }
    }
}

/// Native Win32 `CreateProcessW` child-process session on Windows: uses `CREATE_NO_WINDOW` (zero console-window flashes),
/// anonymous Job Object process-tree cleanup, MSVCRT argument quoting (zero shell strings), immediate `ReadFile` pipe streaming,
/// thread-owned pipe handle closing (no `CloseHandle` deadlock), and bounded timeout/cancellation/drain handling.
final class ProcessSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "woozy-mail.process", qos: .userInitiated)
    private let executable: String
    private let arguments: [String]
    private let stdinData: Data?
    private let environment: [String: String]?
    private let replaceEnvironment: Bool
    private let workingDirectory: URL?
    private let timeout: TimeInterval
    private let killGrace: TimeInterval
    private let drainGrace: TimeInterval
    private let maxOutputBytes: Int
    private let onOutput: (@Sendable (String) -> Void)?

    private var continuation: CheckedContinuation<ShellResult, Error>?
    private var processHandle: HANDLE?
    private var jobHandle: HANDLE?
    private var outWorker: PipeWorkerState?
    private var errWorker: PipeWorkerState?
    private var writeWorker: PipeWorkerState?
    private var outOpen = false
    private var errOpen = false
    private var timeoutTimer: DispatchSourceTimer?
    private var drainTimer: DispatchSourceTimer?

    private var outData = Data()
    private var errData = Data()
    private var outDecoder = UTF8StreamDecoder()
    private var errDecoder = UTF8StreamDecoder()

    private var started = false
    private var processExited = false
    private var terminationStatus: Int32 = 0
    private var openPipes = 0
    private var didTimeOut = false
    private var wasCancelled = false
    private var finished = false

    init(executable: String, arguments: [String], stdinData: Data?, environment: [String: String]?,
         replaceEnvironment: Bool = false, workingDirectory: URL? = nil,
         timeout: TimeInterval, killGrace: TimeInterval, drainGrace: TimeInterval, maxOutputBytes: Int,
         onOutput: (@Sendable (String) -> Void)?) {
        self.executable = executable
        self.arguments = arguments
        self.stdinData = stdinData
        self.environment = environment
        self.replaceEnvironment = replaceEnvironment
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.killGrace = killGrace
        self.drainGrace = drainGrace
        self.maxOutputBytes = maxOutputBytes
        self.onOutput = onOutput
    }

    func start(continuation: CheckedContinuation<ShellResult, Error>) {
        queue.async { self.handleStart(continuation) }
    }

    func cancel() {
        queue.async { self.handleCancel() }
    }

    private static func spawnWindowsProcess(
        applicationName: String,
        commandLine: inout [WCHAR],
        environmentBlock: inout [UInt16],
        workingDirectory: String?,
        startupInfo: inout STARTUPINFOW,
        processInfo: inout PROCESS_INFORMATION,
        creationFlags: DWORD
    ) -> Bool {
        environmentBlock.withUnsafeMutableBytes { envRaw in
            applicationName.withCString(encodedAs: UTF16.self) { appWide in
                commandLine.withUnsafeMutableBufferPointer { cmdBuf in
                    if let workingDirectory {
                        return workingDirectory.withCString(encodedAs: UTF16.self) { cwdWide in
                            CreateProcessW(
                                appWide,
                                cmdBuf.baseAddress,
                                nil,
                                nil,
                                true,
                                creationFlags,
                                envRaw.baseAddress,
                                cwdWide,
                                &startupInfo,
                                &processInfo
                            )
                        }
                    }
                    return CreateProcessW(
                        appWide,
                        cmdBuf.baseAddress,
                        nil,
                        nil,
                        true,
                        creationFlags,
                        envRaw.baseAddress,
                        nil,
                        &startupInfo,
                        &processInfo
                    )
                }
            }
        }
    }

    private func failStart(_ error: Error) {
        finished = true
        let cont = self.continuation
        self.continuation = nil
        cont?.resume(throwing: error)
    }

    private func handleStart(_ continuation: CheckedContinuation<ShellResult, Error>) {
        self.continuation = continuation
        if wasCancelled {
            finish()
            return
        }

        // Resolve bare tool names explicitly via WindowsToolSearch BEFORE batch defense so bare-name `.cmd`/`.bat` shims
        // are always unwrapped or refused and CreateProcessW never falls back to searching CWD.
        let candidateExecutable: String
        if executable.contains("\\") || executable.contains("/") || FileManager.default.fileExists(atPath: executable) {
            candidateExecutable = executable
        } else if let found = Tool.find(executable) {
            candidateExecutable = found
        } else {
            failStart(MailError("Could not start \(executable): executable not found."))
            return
        }

        let resolvedExecutable: String
        let resolvedArguments: [String]
        do {
            let resolved = try WindowsBatchDefense.resolve(
                executable: candidateExecutable,
                arguments: arguments,
                readText: { path in
                    guard let size = PlatformPaths.fileSize(atPath: path), size <= 16_384,
                          let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
                    return String(decoding: data, as: UTF8.self)
                },
                fileExists: { path in
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
                },
                findNode: { Tool.find("node") }
            )
            guard !WindowsBatchDefense.isBatchScript(resolved.executable) else {
                let name = URL(fileURLWithPath: resolved.executable).lastPathComponent
                throw MailError("Refused to run Windows batch script '\(name)' because batch wrappers invoke cmd.exe.")
            }
            resolvedExecutable = resolved.executable
            resolvedArguments = resolved.arguments
        } catch {
            failStart(error)
            return
        }

        let appPath: String
        if resolvedExecutable.contains("\\") || resolvedExecutable.contains("/") || FileManager.default.fileExists(atPath: resolvedExecutable) {
            appPath = resolvedExecutable
        } else if let found = Tool.find(resolvedExecutable) {
            appPath = found
        } else {
            failStart(MailError("Could not start \(executable): executable not found."))
            return
        }

        let envDict: [String: String]
        if replaceEnvironment {
            envDict = environment ?? [:]
        } else {
            let baseEnv = ProcessInfo.processInfo.environment
            let appDir = Bundle.main.executableURL?.deletingLastPathComponent().nativeFilePath
            let extraPaths = WindowsEnvironment.defaultExtraPaths(environment: baseEnv, appDirectory: appDir)
            envDict = WindowsEnvironment.merged(
                base: baseEnv,
                extraPaths: extraPaths,
                timeZone: LocalTime.identifier,
                overrides: environment
            )
        }
        var envBlock = WindowsEnvironment.buildUnicodeBlock(envDict)

        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        sa.lpSecurityDescriptor = nil
        sa.bInheritHandle = true

        var pendingOutRead: HANDLE?
        var pendingOutWrite: HANDLE?
        var pendingErrRead: HANDLE?
        var pendingErrWrite: HANDLE?
        var pendingInRead: HANDLE?
        var pendingInWrite: HANDLE?
        var pendingJob: HANDLE?
        defer {
            if let h = pendingOutRead { _ = CloseHandle(h) }
            if let h = pendingOutWrite { _ = CloseHandle(h) }
            if let h = pendingErrRead { _ = CloseHandle(h) }
            if let h = pendingErrWrite { _ = CloseHandle(h) }
            if let h = pendingInRead { _ = CloseHandle(h) }
            if let h = pendingInWrite { _ = CloseHandle(h) }
            if let h = pendingJob { _ = CloseHandle(h) }
        }

        guard CreatePipe(&pendingOutRead, &pendingOutWrite, &sa, 0),
              let outRead = pendingOutRead, let outWrite = pendingOutWrite,
              SetHandleInformation(outRead, DWORD(HANDLE_FLAG_INHERIT), 0) else {
            failStart(MailError("Could not start \(executable): failed to create stdout pipe."))
            return
        }

        guard CreatePipe(&pendingErrRead, &pendingErrWrite, &sa, 0),
              let errRead = pendingErrRead, let errWrite = pendingErrWrite,
              SetHandleInformation(errRead, DWORD(HANDLE_FLAG_INHERIT), 0) else {
            failStart(MailError("Could not start \(executable): failed to create stderr pipe."))
            return
        }

        if stdinData != nil {
            guard CreatePipe(&pendingInRead, &pendingInWrite, &sa, 0),
                  let inWrite = pendingInWrite,
                  SetHandleInformation(inWrite, DWORD(HANDLE_FLAG_INHERIT), 0) else {
                failStart(MailError("Could not start \(executable): failed to create stdin pipe."))
                return
            }
        } else {
            let nul: HANDLE? = "NUL".withCString(encodedAs: UTF16.self) { wide in
                CreateFileW(
                    wide,
                    DWORD(GENERIC_READ),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE),
                    &sa,
                    DWORD(OPEN_EXISTING),
                    DWORD(FILE_ATTRIBUTE_NORMAL),
                    nil
                )
            }
            guard let nulHandle = nul, nulHandle != INVALID_HANDLE_VALUE else {
                failStart(MailError("Could not start \(executable): failed to open NUL device."))
                return
            }
            pendingInRead = nulHandle
        }

        guard let inRead = pendingInRead else {
            failStart(MailError("Could not start \(executable): missing stdin handle."))
            return
        }

        pendingJob = CreateJobObjectW(nil, nil)
        if let job = pendingJob {
            var limitInfo = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
            limitInfo.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
            _ = SetInformationJobObject(
                job,
                JobObjectExtendedLimitInformation,
                &limitInfo,
                DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)
            )
        }

        let commandLine = WindowsCommandLine.format(executable: appPath, arguments: resolvedArguments)
        var cmdBuffer: [WCHAR] = Array(commandLine.utf16) + [0]
        let cwdPath = workingDirectory?.nativeFilePath

        var startupInfo = STARTUPINFOW()
        startupInfo.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        startupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
        startupInfo.hStdInput = inRead
        startupInfo.hStdOutput = outWrite
        startupInfo.hStdError = errWrite

        var processInfo = PROCESS_INFORMATION()
        let creationFlags = DWORD(CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT)
        let spawned = Self.spawnWindowsProcess(
            applicationName: appPath,
            commandLine: &cmdBuffer,
            environmentBlock: &envBlock,
            workingDirectory: cwdPath,
            startupInfo: &startupInfo,
            processInfo: &processInfo,
            creationFlags: creationFlags
        )

        guard spawned, let childProcess = processInfo.hProcess, let childThread = processInfo.hThread else {
            let errCode = GetLastError()
            failStart(MailError("Could not start \(executable) (Win32 error \(errCode))."))
            return
        }

        if let job = pendingJob {
            _ = AssignProcessToJobObject(job, childProcess)
        }
        _ = ResumeThread(childThread)
        _ = CloseHandle(childThread)

        // Close parent's copies of child-side pipe ends immediately so EOF arrives as soon as the child exits.
        _ = CloseHandle(outWrite); pendingOutWrite = nil
        _ = CloseHandle(errWrite); pendingErrWrite = nil
        _ = CloseHandle(inRead); pendingInRead = nil

        self.jobHandle = pendingJob
        pendingJob = nil

        // Give the waiter thread its own duplicated process handle so ProcessSession can safely manage processHandle on queue.
        var waitHandle: HANDLE?
        let duplicated = DuplicateHandle(
            GetCurrentProcess(),
            childProcess,
            GetCurrentProcess(),
            &waitHandle,
            0,
            false,
            DWORD(DUPLICATE_SAME_ACCESS)
        )
        if duplicated, let dedicatedWait = waitHandle {
            self.processHandle = childProcess
            startWaiterThread(processHandle: dedicatedWait)
        } else {
            self.processHandle = nil
            startWaiterThread(processHandle: childProcess)
        }

        self.started = true
        self.outOpen = true
        self.errOpen = true
        self.openPipes = 2

        let outWorker = PipeWorkerState()
        let errWorker = PipeWorkerState()
        self.outWorker = outWorker
        self.errWorker = errWorker
        // Transfer read handle ownership to each reader thread so CloseHandle never races or deadlocks against ReadFile.
        pendingOutRead = nil
        pendingErrRead = nil
        startReaderThread(handle: outRead, worker: outWorker, isStdout: true)
        startReaderThread(handle: errRead, worker: errWorker, isStdout: false)

        if let inWrite = pendingInWrite, let stdinData {
            pendingInWrite = nil
            let writeWorker = PipeWorkerState()
            self.writeWorker = writeWorker
            startWriterThread(handle: inWrite, data: stdinData, worker: writeWorker)
        }

        installTimeoutTimer()
    }

    private func startWaiterThread(processHandle handle: HANDLE) {
        Thread.detachNewThread { [self] in
            defer { _ = CloseHandle(handle) }
            _ = WaitForSingleObject(handle, WinSDK.INFINITE)
            var rawExit: DWORD = 1
            _ = GetExitCodeProcess(handle, &rawExit)
            let exitStatus = Int32(bitPattern: rawExit)
            self.queue.async { self.handleTermination(status: exitStatus) }
        }
    }

    private func startReaderThread(handle: HANDLE, worker: PipeWorkerState, isStdout: Bool) {
        Thread.detachNewThread { [self] in
            defer {
                _ = CloseHandle(handle)
                self.queue.async { self.closeReadStream(isStdout: isStdout) }
            }
            guard worker.registerCurrentThread() else { return }
            defer { worker.unregisterCurrentThread() }

            var buffer = [UInt8](repeating: 0, count: 8_192)
            while !worker.isStopped {
                var bytesRead: DWORD = 0
                let ok = ReadFile(handle, &buffer, DWORD(buffer.count), &bytesRead, nil)
                guard ok, bytesRead > 0 else { break }
                let chunk = Data(buffer.prefix(Int(bytesRead)))
                self.queue.async {
                    self.handleReadChunk(chunk, isStdout: isStdout)
                }
            }
        }
    }

    private func startWriterThread(handle: HANDLE, data: Data, worker: PipeWorkerState) {
        Thread.detachNewThread {
            defer { _ = CloseHandle(handle) }
            guard worker.registerCurrentThread() else { return }
            defer { worker.unregisterCurrentThread() }

            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < raw.count, !worker.isStopped {
                    let count = min(raw.count - offset, 16_384)
                    var written: DWORD = 0
                    let ok = WriteFile(handle, base.advanced(by: offset), DWORD(count), &written, nil)
                    guard ok, written > 0 else { break }
                    offset += Int(written)
                }
            }
        }
    }

    private func installTimeoutTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, timeout))
        timer.setEventHandler { [self] in
            self.handleTimeout()
        }
        timeoutTimer = timer
        timer.resume()
    }

    private func handleReadChunk(_ chunk: Data, isStdout: Bool) {
        guard !finished else { return }
        guard isStdout ? outOpen : errOpen else { return }
        appendCaptured(chunk, isStdout: isStdout)
        if let onOutput {
            let piece = isStdout ? outDecoder.decode(chunk) : errDecoder.decode(chunk)
            if !piece.isEmpty { onOutput(piece) }
        }
    }

    private func appendCaptured(_ chunk: Data, isStdout: Bool) {
        if isStdout {
            let remaining = maxOutputBytes - outData.count
            if remaining > 0 {
                outData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        } else {
            let remaining = maxOutputBytes - errData.count
            if remaining > 0 {
                errData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        }
    }

    private func closeReadStream(isStdout: Bool) {
        if isStdout {
            guard outOpen else { return }
            outOpen = false
            outWorker = nil
            if let onOutput {
                let tail = outDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
        } else {
            guard errOpen else { return }
            errOpen = false
            errWorker = nil
            if let onOutput {
                let tail = errDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
        }
        openPipes -= 1
        maybeFinish()
    }

    private func stopWriter() {
        let worker = writeWorker
        writeWorker = nil
        worker?.stop()
        if let worker {
            queue.asyncAfter(deadline: .now() + 0.05) { worker.stop() }
        }
    }

    private func handleTimeout() {
        timeoutTimer?.cancel()
        timeoutTimer = nil
        guard !finished, !processExited, started else { return }
        didTimeOut = true
        terminateProcessTree()
    }

    private func handleCancel() {
        guard !finished else { return }
        if processExited { return }
        wasCancelled = true
        guard started else { return }
        terminateProcessTree()
    }

    private func terminateProcessTree() {
        if let job = jobHandle {
            _ = TerminateJobObject(job, 1)
        }
        if let proc = processHandle {
            _ = TerminateProcess(proc, 1)
        }
    }

    private func handleTermination(status: Int32) {
        guard !finished, !processExited else { return }
        processExited = true
        terminationStatus = status
        timeoutTimer?.cancel()
        timeoutTimer = nil
        stopWriter()

        if openPipes <= 0 {
            finish()
        } else {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + max(0, drainGrace))
            timer.setEventHandler { [self] in
                self.drainTimer?.cancel()
                self.drainTimer = nil
                self.forceCloseOpenPipes()
            }
            drainTimer = timer
            timer.resume()
        }
    }

    private func forceCloseOpenPipes() {
        guard !finished else { return }
        if outOpen {
            let worker = outWorker
            worker?.stop()
            queue.asyncAfter(deadline: .now() + 0.05) { worker?.stop() }
            closeReadStream(isStdout: true)
        }
        if errOpen {
            let worker = errWorker
            worker?.stop()
            queue.asyncAfter(deadline: .now() + 0.05) { worker?.stop() }
            closeReadStream(isStdout: false)
        }
        if !finished { finish() }
    }

    private func maybeFinish() {
        guard processExited, openPipes <= 0 else { return }
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true

        timeoutTimer?.cancel(); timeoutTimer = nil
        drainTimer?.cancel(); drainTimer = nil
        stopWriter()
        if let worker = outWorker {
            worker.stop()
            queue.asyncAfter(deadline: .now() + 0.05) { worker.stop() }
            outWorker = nil
            outOpen = false
        }
        if let worker = errWorker {
            worker.stop()
            queue.asyncAfter(deadline: .now() + 0.05) { worker.stop() }
            errWorker = nil
            errOpen = false
        }
        if let job = jobHandle {
            _ = CloseHandle(job)
            jobHandle = nil
        }
        if let proc = processHandle {
            _ = CloseHandle(proc)
            processHandle = nil
        }

        let cont = continuation
        continuation = nil

        if wasCancelled {
            cont?.resume(throwing: CancellationError())
        } else if didTimeOut {
            cont?.resume(throwing: CommandTimedOut(tool: URL(fileURLWithPath: executable).lastPathComponent, seconds: Int(timeout)))
        } else {
            cont?.resume(returning: ShellResult(
                status: terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            ))
        }
    }
}
#else
/// Coordinates clean cancellation of synchronous pipe reader/writer threads on Linux.
private final class PipeWorkerState: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    var isStopped: Bool { lock.withLock { stopped } }

    func stop() {
        lock.withLock { stopped = true }
    }
}

/// Portable thread-backed child-process session for Linux: bounded output capture,
/// incremental UTF-8 streaming, non-blocking stdin writer thread, timer-driven timeout, cancellation, and bounded pipe drain.
final class ProcessSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "woozy-mail.process", qos: .userInitiated)
    private let executable: String
    private let arguments: [String]
    private let stdinData: Data?
    private let environment: [String: String]?
    private let replaceEnvironment: Bool
    private let workingDirectory: URL?
    private let timeout: TimeInterval
    private let killGrace: TimeInterval
    private let drainGrace: TimeInterval
    private let maxOutputBytes: Int
    private let onOutput: (@Sendable (String) -> Void)?

    private var continuation: CheckedContinuation<ShellResult, Error>?
    private var process: Process?
    private var outReadHandle: FileHandle?
    private var errReadHandle: FileHandle?
    private var outWorker: PipeWorkerState?
    private var errWorker: PipeWorkerState?
    private var writeWorker: PipeWorkerState?
    private var outOpen = false
    private var errOpen = false
    private var timeoutTimer: DispatchSourceTimer?
    private var killTimer: DispatchSourceTimer?
    private var drainTimer: DispatchSourceTimer?

    private var outData = Data()
    private var errData = Data()
    private var outDecoder = UTF8StreamDecoder()
    private var errDecoder = UTF8StreamDecoder()

    private var started = false
    private var processExited = false
    private var terminationStatus: Int32 = 0
    private var openPipes = 0
    private var didTimeOut = false
    private var wasCancelled = false
    private var finished = false

    init(executable: String, arguments: [String], stdinData: Data?, environment: [String: String]?,
         replaceEnvironment: Bool = false, workingDirectory: URL? = nil,
         timeout: TimeInterval, killGrace: TimeInterval, drainGrace: TimeInterval, maxOutputBytes: Int,
         onOutput: (@Sendable (String) -> Void)?) {
        self.executable = executable
        self.arguments = arguments
        self.stdinData = stdinData
        self.environment = environment
        self.replaceEnvironment = replaceEnvironment
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.killGrace = killGrace
        self.drainGrace = drainGrace
        self.maxOutputBytes = maxOutputBytes
        self.onOutput = onOutput
    }

    func start(continuation: CheckedContinuation<ShellResult, Error>) {
        queue.async { self.handleStart(continuation) }
    }

    func cancel() {
        queue.async { self.handleCancel() }
    }

    private func handleStart(_ continuation: CheckedContinuation<ShellResult, Error>) {
        self.continuation = continuation
        if wasCancelled {
            finish()
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        if replaceEnvironment {
            process.environment = environment ?? [:]
        } else {
            var env = ProcessInfo.processInfo.environment
            let extra = Tool.searchDirectories(environment: env)
            env["PATH"] = extra.joined(separator: ":")
            env["TZ"] = LocalTime.identifier
            for (key, value) in environment ?? [:] { env[key] = value }
            process.environment = env
        }

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let inputPipe: Pipe?
        if stdinData != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            inputPipe = pipe
        } else {
            process.standardInput = FileHandle.nullDevice
            inputPipe = nil
        }

        process.terminationHandler = { [self] proc in
            let status = proc.terminationStatus
            self.queue.async { self.handleTermination(status: status) }
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            try? out.fileHandleForReading.close()
            try? out.fileHandleForWriting.close()
            try? err.fileHandleForReading.close()
            try? err.fileHandleForWriting.close()
            if let inputPipe {
                try? inputPipe.fileHandleForReading.close()
                try? inputPipe.fileHandleForWriting.close()
            }
            finished = true
            let cont = self.continuation
            self.continuation = nil
            cont?.resume(throwing: MailError("Could not start \(executable): \(error.localizedDescription)"))
            return
        }

        // Close the parent's copy of child-side pipe ends so readers receive EOF as soon as the child exits.
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()
        if let inputPipe {
            try? inputPipe.fileHandleForReading.close()
        }

        self.process = process
        self.started = true
        self.outOpen = true
        self.errOpen = true
        self.openPipes = 2
        self.outReadHandle = out.fileHandleForReading
        self.errReadHandle = err.fileHandleForReading

        let outWorker = PipeWorkerState()
        let errWorker = PipeWorkerState()
        self.outWorker = outWorker
        self.errWorker = errWorker
        startReaderThread(pipe: out, worker: outWorker, isStdout: true)
        startReaderThread(pipe: err, worker: errWorker, isStdout: false)

        if let inputPipe, let stdinData {
            let writeWorker = PipeWorkerState()
            self.writeWorker = writeWorker
            startWriterThread(pipe: inputPipe, data: stdinData, worker: writeWorker)
        }
        installTimeoutTimer()
    }

    private func startReaderThread(pipe: Pipe, worker: PipeWorkerState, isStdout: Bool) {
        let handle = pipe.fileHandleForReading
        Thread.detachNewThread { [self] in
            defer {
                _ = pipe
                try? handle.close()
                self.queue.async { self.closeReadStream(isStdout: isStdout) }
            }

            while !worker.isStopped {
                let chunk: Data?
                do {
                    chunk = try handle.read(upToCount: 16_384)
                } catch {
                    break
                }
                guard let chunk, !chunk.isEmpty else { break }
                self.queue.async {
                    self.handleReadChunk(chunk, isStdout: isStdout)
                }
            }
        }
    }

    private func startWriterThread(pipe: Pipe, data: Data, worker: PipeWorkerState) {
        let handle = pipe.fileHandleForWriting
        _ = signal(SIGPIPE, SIG_IGN)
        Thread.detachNewThread {
            defer {
                _ = pipe
                try? handle.close()
            }

            let chunkSize = 16_384
            var offset = data.startIndex
            while offset < data.endIndex, !worker.isStopped {
                let end = data.index(offset, offsetBy: chunkSize, limitedBy: data.endIndex) ?? data.endIndex
                do {
                    try handle.write(contentsOf: data[offset..<end])
                } catch {
                    break
                }
                offset = end
            }
        }
    }

    private func installTimeoutTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, timeout))
        timer.setEventHandler { [self] in
            self.handleTimeout()
        }
        timeoutTimer = timer
        timer.resume()
    }

    private func handleReadChunk(_ chunk: Data, isStdout: Bool) {
        guard !finished else { return }
        guard isStdout ? outOpen : errOpen else { return }
        appendCaptured(chunk, isStdout: isStdout)
        if let onOutput {
            let piece = isStdout ? outDecoder.decode(chunk) : errDecoder.decode(chunk)
            if !piece.isEmpty { onOutput(piece) }
        }
    }

    private func appendCaptured(_ chunk: Data, isStdout: Bool) {
        if isStdout {
            let remaining = maxOutputBytes - outData.count
            if remaining > 0 {
                outData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        } else {
            let remaining = maxOutputBytes - errData.count
            if remaining > 0 {
                errData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        }
    }

    private func closeReadStream(isStdout: Bool) {
        if isStdout {
            guard outOpen else { return }
            outOpen = false
            outReadHandle = nil
            outWorker = nil
            if let onOutput {
                let tail = outDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
        } else {
            guard errOpen else { return }
            errOpen = false
            errReadHandle = nil
            errWorker = nil
            if let onOutput {
                let tail = errDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
        }
        openPipes -= 1
        maybeFinish()
    }

    private func stopWriter() {
        let worker = writeWorker
        writeWorker = nil
        worker?.stop()
    }

    private func handleTimeout() {
        timeoutTimer?.cancel()
        timeoutTimer = nil
        guard !finished, !processExited, let process, process.isRunning else { return }
        didTimeOut = true
        terminate(process)
    }

    private func handleCancel() {
        guard !finished else { return }
        if processExited { return }
        wasCancelled = true
        guard started, let process, process.isRunning else { return }
        terminate(process)
    }

    private func terminate(_ process: Process) {
        let pid = process.processIdentifier
        process.terminate()
        guard killTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, killGrace))
        timer.setEventHandler { [self] in
            self.killTimer?.cancel()
            self.killTimer = nil
            #if canImport(Glibc)
            if !self.finished, !self.processExited, process.isRunning {
                kill(pid, SIGKILL)
            }
            #else
            _ = pid
            #endif
        }
        killTimer = timer
        timer.resume()
    }

    private func handleTermination(status: Int32) {
        guard !finished, !processExited else { return }
        processExited = true
        terminationStatus = status
        timeoutTimer?.cancel()
        timeoutTimer = nil
        killTimer?.cancel()
        killTimer = nil
        stopWriter()

        if openPipes <= 0 {
            finish()
        } else {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + max(0, drainGrace))
            timer.setEventHandler { [self] in
                self.drainTimer?.cancel()
                self.drainTimer = nil
                self.forceCloseOpenPipes()
            }
            drainTimer = timer
            timer.resume()
        }
    }

    private func forceCloseOpenPipes() {
        guard !finished else { return }
        if outOpen {
            let worker = outWorker
            let handle = outReadHandle
            worker?.stop()
            try? handle?.close()
            closeReadStream(isStdout: true)
        }
        if errOpen {
            let worker = errWorker
            let handle = errReadHandle
            worker?.stop()
            try? handle?.close()
            closeReadStream(isStdout: false)
        }
        if !finished { finish() }
    }

    private func maybeFinish() {
        guard processExited, openPipes <= 0 else { return }
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true

        timeoutTimer?.cancel(); timeoutTimer = nil
        killTimer?.cancel(); killTimer = nil
        drainTimer?.cancel(); drainTimer = nil
        stopWriter()
        if let worker = outWorker {
            worker.stop()
            try? outReadHandle?.close()
            outWorker = nil
            outReadHandle = nil
            outOpen = false
        }
        if let worker = errWorker {
            worker.stop()
            try? errReadHandle?.close()
            errWorker = nil
            errReadHandle = nil
            errOpen = false
        }
        process?.terminationHandler = nil
        process = nil

        let cont = continuation
        continuation = nil

        if wasCancelled {
            cont?.resume(throwing: CancellationError())
        } else if didTimeOut {
            cont?.resume(throwing: CommandTimedOut(tool: URL(fileURLWithPath: executable).lastPathComponent, seconds: Int(timeout)))
        } else {
            cont?.resume(returning: ShellResult(
                status: terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            ))
        }
    }
}
#endif

/// Incremental UTF-8 decoder that buffers incomplete trailing multi-byte sequences across chunk boundaries.
struct UTF8StreamDecoder {
    private var pending = Data()

    mutating func decode(_ chunk: Data) -> String {
        guard !chunk.isEmpty else { return "" }
        pending.append(chunk)
        let splitOffset = pending.withUnsafeBytes { raw -> Int in
            let count = raw.count
            guard count > 0 else { return 0 }
            var continuations = 0
            while continuations < 3 && continuations < count {
                let byte = raw[count - 1 - continuations]
                if (byte & 0xC0) == 0x80 {
                    continuations += 1
                } else {
                    break
                }
            }
            let leadIndex = count - 1 - continuations
            guard leadIndex >= 0 else { return count }
            let lead = raw[leadIndex]
            let expectedLength: Int
            switch lead {
            case 0xC2...0xDF: expectedLength = 2
            case 0xE0...0xEF: expectedLength = 3
            case 0xF0...0xF4: expectedLength = 4
            default: expectedLength = 1
            }
            let available = continuations + 1
            return available < expectedLength ? leadIndex : count
        }
        guard splitOffset > 0 else { return "" }
        let start = pending.startIndex
        let splitIndex = start + splitOffset
        let result = String(decoding: pending[start..<splitIndex], as: UTF8.self)
        if splitOffset == pending.count {
            pending.removeAll(keepingCapacity: true)
        } else {
            pending = Data(pending[splitIndex...])
        }
        return result
    }

    mutating func flush() -> String {
        guard !pending.isEmpty else { return "" }
        let result = String(decoding: pending, as: UTF8.self)
        pending.removeAll(keepingCapacity: false)
        return result
    }
}

public enum Tool {
    #if !os(Windows)
    /// Ordered, deduplicated POSIX search directories covering GUI `.app` minimal launchd PATH, Homebrew, user bins,
    /// and modern Node/JS/Rust version managers (nvm, fnm, volta, asdf, mise, bun, pnpm, yarn, npm-global, cargo).
    public static func searchDirectories(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String? = nil,
        listDirectory: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> [String] {
        let home = homeDirectory
            ?? environment["HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? FileManager.default.homeDirectoryForCurrentUser.path

        var dirs: [String] = []
        var seen = Set<String>()
        func append(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let normalized = trimmed.count > 1 && trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
            if seen.insert(normalized).inserted {
                dirs.append(normalized)
            }
        }

        // Standard GUI & user bins first, then parent PATH, then version managers.
        append("/opt/homebrew/bin")
        append("/usr/local/bin")
        append(home + "/.local/bin")
        append(home + "/.claude/local")

        if let pathEnv = environment["PATH"], !pathEnv.isEmpty {
            for entry in pathEnv.split(separator: ":", omittingEmptySubsequences: true) {
                append(String(entry))
            }
        }

        // Version managers & package managers (nvm sorted by highest semver first).
        let nvmRoot = home + "/.nvm/versions/node"
        let nvmVersions = listDirectory(nvmRoot)
            .filter { !$0.hasPrefix(".") }
            .sorted { lhs, rhs in semverTuple(lhs) > semverTuple(rhs) }
        for version in nvmVersions {
            append("\(nvmRoot)/\(version)/bin")
        }

        append(home + "/Library/Application Support/fnm/aliases/default/bin")
        append(home + "/.fnm/aliases/default/bin")
        append(home + "/.local/share/fnm/aliases/default/bin")
        append(home + "/.volta/bin")
        append(home + "/.asdf/shims")
        append(home + "/.local/share/mise/shims")
        append(home + "/.bun/bin")
        append(home + "/.npm-global/bin")
        append(home + "/.npm-packages/bin")
        append(home + "/Library/pnpm")
        append(home + "/.local/share/pnpm")
        append(home + "/.yarn/bin")
        append(home + "/.cargo/bin")
        append("/opt/local/bin")
        append(home + "/.nix-profile/bin")
        append("/usr/bin")
        append("/bin")
        return dirs
    }

    private static func semverTuple(_ raw: String) -> (Int, Int, Int) {
        let stripped = raw.hasPrefix("v") || raw.hasPrefix("V") ? String(raw.dropFirst()) : raw
        let parts = stripped.split(separator: ".").map { part -> Int in
            let digits = part.prefix(while: \.isNumber)
            return Int(digits) ?? 0
        }
        return (
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0
        )
    }
    #endif

    /// The first of these paths that exists and is executable, or nil.
    public static func find(
        _ name: String,
        extra: [String] = [],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        #if os(Windows)
        let fm = FileManager.default
        let appDir = Bundle.main.executableURL?.deletingLastPathComponent().nativeFilePath
        return WindowsToolSearch.find(
            name,
            extra: extra,
            environment: environment,
            appDirectory: appDir,
            isExecutableFile: { candidate in
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: candidate, isDirectory: &isDir), !isDir.boolValue else { return false }
                // Skip 0-byte Microsoft Store App Execution Aliases (e.g., WindowsApps\python3.exe stubs).
                if candidate.lowercased().contains("\\microsoft\\windowsapps\\"),
                   let size = PlatformPaths.fileSize(atPath: candidate, using: fm),
                   size == 0 {
                    return false
                }
                return true
            },
            isDirectory: { candidate in
                var isDir: ObjCBool = false
                return fm.fileExists(atPath: candidate, isDirectory: &isDir) && isDir.boolValue
            }
        )
        #else
        let fm = FileManager.default
        let isRunnableFile: (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &isDir)
                && !isDir.boolValue
                && fm.isExecutableFile(atPath: path)
        }
        for candidate in extra where !candidate.isEmpty {
            if isRunnableFile(candidate) { return candidate }
        }
        for dir in searchDirectories(environment: environment) {
            let candidate = dir + "/" + name
            if isRunnableFile(candidate) { return candidate }
        }
        return nil
        #endif
    }
}

/// The time zone every day, hour and "today" in the app is worked out in. The installed app follows the Mac's own zone, and
/// moves with it when the Mac changes zone. Tests, the demo and pictures stay on Australia/Sydney, the zone their sample mail,
/// events and expectations are written in, so they read the same on any Mac; `WOOZY_MAIL_TZ` (an Olson name) sets another
/// zone for a picture, and `pinned` sets one for a test.
public enum LocalTime {
    /// The zone tests, the demo and pictures use.
    public static let sampleZone = TimeZone(identifier: "Australia/Sydney")!
    private static let enAULocale = Locale(identifier: "en_AU")

    private static let state = Mutex<State>(State())
    struct State: Sendable {
        var followsMac = false
        var pinned: TimeZone?
        var cachedIdentifier: String?
        var cachedZone: TimeZone?
        var cachedCalendar: Calendar?

        func resolveTimeZone(envZone: TimeZone?, systemZone: @autoclosure () -> TimeZone) -> TimeZone {
            if let pinned { return pinned }
            if let envZone { return envZone }
            return followsMac ? systemZone() : LocalTime.sampleZone
        }

        mutating func calendar(envZone: TimeZone?, systemZone: @autoclosure () -> TimeZone) -> Calendar {
            let zone = resolveTimeZone(envZone: envZone, systemZone: systemZone())
            if cachedIdentifier == zone.identifier, cachedZone == zone, let cached = cachedCalendar {
                return cached
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            calendar.locale = LocalTime.enAULocale
            cachedIdentifier = zone.identifier
            cachedZone = zone
            cachedCalendar = calendar
            return calendar
        }
    }

    /// The installed app, at launch: from now on, the Mac's own zone.
    public static func followMac() { state.withLock { $0.followsMac = true } }

    /// A zone to use instead, until set back to nil. For tests.
    public static var pinned: TimeZone? {
        get { state.withLock { $0.pinned } }
        set { state.withLock { $0.pinned = newValue } }
    }

    private static func envTimeZone() -> TimeZone? {
        guard let named = PlatformPaths.environmentValue("WOOZY_MAIL_TZ"), !named.isEmpty else { return nil }
        return TimeZone(identifier: named)
    }

    public static var timeZone: TimeZone {
        let env = envTimeZone()
        return state.withLock { $0.resolveTimeZone(envZone: env, systemZone: TimeZone.current) }
    }

    /// The zone's Olson name, handed to gog and claude as TZ so they read days the way the app does.
    public static var identifier: String { timeZone.identifier }

    public static var calendar: Calendar {
        let env = envTimeZone()
        return state.withLock { $0.calendar(envZone: env, systemZone: TimeZone.current) }
    }
    /// "YYYY-MM-DD" for the Sydney calendar day of `date`.
    public static func dayString(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    public static func date(fromDay day: String) -> Date? {
        let bits = day.split(separator: "-").compactMap { Int($0) }
        guard bits.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: bits[0], month: bits[1], day: bits[2]))
    }
}
