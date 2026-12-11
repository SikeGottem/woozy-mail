// Stdio NDJSON JSON-RPC 2.0 frame processor, serialized stdout writer, stderr logger, cancellation registry, and CLI argument parser for WoozyMailBridge.
import Dispatch
import Foundation
#if os(Windows)
import WinSDK
import ucrt
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import WoozyMailCore

/// Maximum inbound JSON-RPC line length (16 MiB per audit-bridge-protocol.md §2.1).
public let maxJSONRPCFrameBytes = 16 * 1024 * 1024

/// Serialized writer ensuring JSON-RPC responses and push notifications never interleave mid-line on stdout.
final class StdoutFrameWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "woozy-mail.bridge.stdout", qos: .userInitiated)
    private let output: FileHandle

    init(output: FileHandle = .standardOutput) {
        self.output = output
    }

    func writeLine(_ data: Data) {
        queue.sync {
            do {
                try output.write(contentsOf: data)
            } catch {
                // Broken pipe when parent UI closes; diagnostics go only to stderr.
                StderrLogger.write("stdout write failed: \(error.localizedDescription)")
            }
        }
    }

    func writeResponse(_ response: RPCResponse) {
        if let data = try? BridgeCodec.encodeLine(response) {
            writeLine(data)
        }
    }

    func writeNotification(_ notification: RPCNotification) {
        if let data = try? BridgeCodec.encodeLine(notification) {
            writeLine(data)
        }
    }
}

/// Thread-safe stderr diagnostic writer (never writes to stdout, scrubs secrets).
enum StderrLogger {
    private static let lock = NSLock()

    static func write(_ message: String) {
        let scrubbed = BridgeScrub.message(message)
        let line = Data("[WoozyMailBridge] \(scrubbed)\n".utf8)
        lock.withLock {
            try? FileHandle.standardError.write(contentsOf: line)
        }
    }
}

/// Tracks active JSON-RPC request Tasks so `$/cancelRequest` can cancel long-running RPCs cleanly.
actor RequestTaskRegistry {
    private var active: [RPCID: Task<Void, Never>] = [:]

    func register(id: RPCID, task: Task<Void, Never>) {
        active[id] = task
    }

    func finish(id: RPCID) {
        active.removeValue(forKey: id)
    }

    func cancel(id: RPCID) {
        active[id]?.cancel()
    }

    func activeTasks() -> [Task<Void, Never>] {
        Array(active.values)
    }

    func cancelAll() {
        for task in active.values { task.cancel() }
        active.removeAll()
    }

    /// Waits up to `timeoutSeconds` for in-flight RPC responses to flush on clean stdin EOF before cancelling stragglers.
    func drainAll(timeoutSeconds: Double = 5.0) async {
        let pending = activeTasks()
        guard !pending.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for task in pending {
                    await task.value
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            }
            _ = await group.next()
            group.cancelAll()
        }
        cancelAll()
    }
}

/// Pure NDJSON frame parser and dispatcher (reused by both the stdio loop and unit tests).
public enum JSONRPCFrameProcessor {
    public enum ParsedFrame: Sendable {
        case request(RPCRequest)
        case cancelRequest(RPCID)
        case errorResponse(RPCResponse)
        case ignoreEmpty
    }

    /// Parses a single UTF-8 NDJSON line (stripping trailing `\r` defensively for Windows CRLF).
    public static func parseLine(_ rawBytes: Data) -> ParsedFrame {
        var bytes = rawBytes
        while bytes.last == 0x0A || bytes.last == 0x0D {
            bytes.removeLast()
        }
        if bytes.isEmpty { return .ignoreEmpty }
        if bytes.count > maxJSONRPCFrameBytes {
            return .errorResponse(RPCResponse(
                id: nil,
                error: RPCError(code: RPCErrorCode.invalidRequest, message: "JSON-RPC frame exceeds 16 MiB limit.", data: .object(["errorType": "INVALID_REQUEST"]))
            ))
        }

        // Trim leading ASCII whitespace to check batch arrays cleanly before decoding.
        let firstNonSpace = bytes.first { $0 != 0x20 && $0 != 0x09 }
        if firstNonSpace == UInt8(ascii: "[") {
            return .errorResponse(RPCResponse(
                id: nil,
                error: RPCError(code: RPCErrorCode.invalidRequest, message: "Invalid Request: batch requests are not supported.", data: .object(["errorType": "INVALID_REQUEST"]))
            ))
        }

        guard let top = try? BridgeCodec.decoder.decode(AnyCodable.self, from: bytes) else {
            return .errorResponse(RPCResponse(
                id: nil,
                error: RPCError(code: RPCErrorCode.parseError, message: "Malformed JSON frame.", data: .object(["errorType": "PARSE_ERROR"]))
            ))
        }
        guard case .object(let map) = top else {
            return .errorResponse(RPCResponse(
                id: nil,
                error: RPCError(code: RPCErrorCode.invalidRequest, message: "JSON-RPC request must be a JSON object.", data: .object(["errorType": "INVALID_REQUEST"]))
            ))
        }

        let id: RPCID?
        if let rawID = map["id"], !rawID.isNull {
            if let intID = rawID.intValue { id = .int(intID) }
            else if let strID = rawID.stringValue { id = .string(strID) }
            else {
                return .errorResponse(RPCResponse(
                    id: nil,
                    error: RPCError(code: RPCErrorCode.invalidRequest, message: "JSON-RPC 'id' must be an integer or string.", data: .object(["errorType": "INVALID_REQUEST"]))
                ))
            }
        } else {
            id = nil
        }

        guard map["jsonrpc"]?.stringValue == "2.0",
              let method = map["method"]?.stringValue, !method.isEmpty else {
            return .errorResponse(RPCResponse(
                id: id,
                error: RPCError(code: RPCErrorCode.invalidRequest, message: "Missing valid 'jsonrpc': \"2.0\" or 'method'.", data: .object(["errorType": "INVALID_REQUEST"]))
            ))
        }

        let params = map["params"]
        if method == "$/cancelRequest" {
            if let cancelVal = params?["id"] {
                if let intID = cancelVal.intValue { return .cancelRequest(.int(intID)) }
                if let strID = cancelVal.stringValue { return .cancelRequest(.string(strID)) }
            }
            return .ignoreEmpty
        }

        return .request(RPCRequest(jsonrpc: "2.0", id: id, method: method, params: params))
    }

    /// Processes one NDJSON line against `server` and returns the encoded response line (nil for notifications/empty lines).
    public static func processLine(_ line: Data, server: BridgeServer) async -> Data? {
        switch parseLine(line) {
        case .ignoreEmpty, .cancelRequest:
            return nil
        case .errorResponse(let response):
            return try? BridgeCodec.encodeLine(response)
        case .request(let request):
            let response = await server.handle(request)
            if request.isNotification { return nil }
            return try? BridgeCodec.encodeLine(response)
        }
    }
}

/// CLI argument parser for `WoozyMailBridge`.
public struct BridgeCLIOptions: Sendable {
    public var config: BridgeConfig
    public var showVersion = false
    public var showHelp = false

    public static func parse(_ arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> BridgeCLIOptions {
        var isDemo = false
        var demoScenario = "standard"
        var homeDir: URL?
        var todoDBPath: URL?
        var logLevel = "info"
        var showVersion = false
        var showHelp = false

        var i = 1
        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "--demo":
                isDemo = true
            case "--demo-scenario":
                if i + 1 < arguments.count { i += 1; demoScenario = arguments[i] }
            case "--home":
                if i + 1 < arguments.count { i += 1; homeDir = URL(fileURLWithPath: arguments[i], isDirectory: true) }
            case "--todo-db":
                if i + 1 < arguments.count { i += 1; todoDBPath = URL(fileURLWithPath: arguments[i]) }
            case "--log-level":
                if i + 1 < arguments.count { i += 1; logLevel = arguments[i].lowercased() }
            case "--version", "-v":
                showVersion = true
            case "--help", "-h":
                showHelp = true
            default:
                break
            }
            i += 1
        }
        let cfg = BridgeConfig(
            isDemo: isDemo,
            demoScenario: demoScenario,
            homeDir: homeDir,
            todoDBPath: todoDBPath,
            logLevel: logLevel,
            environment: environment
        )
        return BridgeCLIOptions(config: cfg, showVersion: showVersion, showHelp: showHelp)
    }
}

/// Async entry runner driving the stdio NDJSON loop until EOF.
func runBridgeDaemon(options: BridgeCLIOptions) async {
    #if os(Windows)
    // Put stdin and stdout into binary mode so \n <-> \r\n translation and Ctrl-Z (0x1A) never corrupt NDJSON streams.
    _ = _setmode(0, _O_BINARY)
    _ = _setmode(1, _O_BINARY)
    #endif
    let writer = StdoutFrameWriter()
    if options.showVersion {
        let info: AnyCodable = .object([
            "name": "WoozyMailBridge",
            "bridgeVersion": .string(BridgeConfig.bridgeVersion),
            "protocolVersion": .string(BridgeConfig.protocolVersion),
            "platform": .string(BridgeConfig.platformName),
        ])
        if let line = try? BridgeCodec.encodeLine(info) { writer.writeLine(line) }
        return
    }
    if options.showHelp {
        StderrLogger.write("Usage: WoozyMailBridge [--demo] [--demo-scenario <name>] [--home <dir>] [--todo-db <path>] [--log-level <level>] [--version]")
        return
    }

    // Configure Log strictly to stderr (+ rotating log file in live mode); NEVER stdout.
    if options.config.isDemo {
        Log.use { line in StderrLogger.write(line) }
    } else {
        let logFile = LogFile(url: options.config.homeDir.appendingPathComponent("woozy-mail.log"))
        Log.use { line in
            logFile.append(line)
            StderrLogger.write(line)
        }
    }
    Log.note("bridge", "started mode=\(options.config.isDemo ? "demo" : "live") platform=\(BridgeConfig.platformName)")

    let server = BridgeServer(config: options.config) { notification in
        writer.writeNotification(notification)
    }
    await server.start()

    let registry = RequestTaskRegistry()

    // Read stdin via non-accumulating OS pipe reads so interactive single-line JSON-RPC requests dispatch immediately
    // while stdin remains open (Foundation's FileHandle.read(upToCount:) loops until the full count or EOF on pipes).
    let lineStream = AsyncStream<Data> { continuation in
        let readerThread = Thread {
            var buffer = Data()
            var rawBuf = [UInt8](repeating: 0, count: 16_384)
            var discardingOversized = false
            while true {
                let bytesRead: Int
                #if os(Windows)
                guard let stdinHandle = GetStdHandle(DWORD(bitPattern: -10)), stdinHandle != INVALID_HANDLE_VALUE else {
                    break
                }
                var count: DWORD = 0
                let ok = rawBuf.withUnsafeMutableBytes { ptr in
                    ReadFile(stdinHandle, ptr.baseAddress, DWORD(ptr.count), &count, nil)
                }
                if !ok || count == 0 {
                    break
                }
                bytesRead = Int(count)
                #else
                let n = rawBuf.withUnsafeMutableBytes { ptr in
                    read(STDIN_FILENO, ptr.baseAddress, ptr.count)
                }
                if n < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if n == 0 {
                    break
                }
                bytesRead = n
                #endif
                buffer.append(contentsOf: rawBuf[0..<bytesRead])
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[buffer.startIndex..<nl])
                    buffer.removeSubrange(buffer.startIndex...nl)
                    if discardingOversized {
                        discardingOversized = false
                        // Emit one oversized error frame for the discarded line.
                        continuation.yield(Data(repeating: 0x20, count: maxJSONRPCFrameBytes + 1))
                    } else {
                        continuation.yield(line)
                    }
                }
                if buffer.count > maxJSONRPCFrameBytes {
                    buffer.removeAll(keepingCapacity: true)
                    discardingOversized = true
                }
            }
            if !buffer.isEmpty && !discardingOversized {
                continuation.yield(buffer)
            }
            continuation.finish()
        }
        readerThread.name = "woozy-mail.bridge.stdin"
        readerThread.start()
    }

    for await line in lineStream {
        switch JSONRPCFrameProcessor.parseLine(line) {
        case .ignoreEmpty:
            continue
        case .cancelRequest(let id):
            await registry.cancel(id: id)
        case .errorResponse(let errResp):
            writer.writeResponse(errResp)
        case .request(let request):
            if options.config.logLevel == "debug" {
                StderrLogger.write(BridgeScrub.requestSummary(request))
            }
            if let reqID = request.id {
                let task = Task {
                    let response = await server.handle(request)
                    writer.writeResponse(response)
                    await registry.finish(id: reqID)
                }
                await registry.register(id: reqID, task: task)
            } else {
                Task {
                    _ = await server.handle(request)
                }
            }
        }
    }

    await registry.drainAll(timeoutSeconds: 5.0)
    await server.shutdown()
}
