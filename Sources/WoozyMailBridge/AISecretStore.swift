// Cross-platform OS secret storage for AI API keys (macOS Keychain / Windows Credential Manager), Hybrid Gemini engine wrapper, and thread-safe OAuth session tracking for WoozyMailBridge.
import Foundation
import WoozyMailClaude
import WoozyMailCore
import WoozyMailGmail
import WoozyMailLocal

// MARK: - Cross-Platform OS AI API Key Store (Zero Plaintext Disk Storage)

/// Stores AI API keys in the host OS secret vault: macOS Keychain on macOS, chunked Windows Credential Manager (DPAPI, local-machine) on Windows.
public struct BridgeAIKeyStore: AIKeyStore {
    public static let defaultService = "Woozy Mail AI"
    public let service: String

    #if canImport(Security)
    private let store: KeychainAIKeyStore
    #elseif os(Windows)
    private let store: WindowsCredentialAIKeyStore
    #else
    private let store = InMemoryAIKeyStore()
    #endif

    public init(service: String = BridgeAIKeyStore.defaultService) {
        self.service = service
        #if canImport(Security)
        self.store = KeychainAIKeyStore(service: service)
        #elseif os(Windows)
        self.store = WindowsCredentialAIKeyStore(service: service)
        #endif
    }

    public func apiKey(for connectionID: String) throws -> String? {
        try store.apiKey(for: connectionID)
    }

    public func setAPIKey(_ key: String, for connectionID: String) throws {
        try store.setAPIKey(key, for: connectionID)
    }

    public func removeAPIKey(for connectionID: String) throws {
        try store.removeAPIKey(for: connectionID)
    }
}

// MARK: - Thread-Safe String Box & Hybrid Gemini Engine

/// Small NSLock-guarded optional string holder used to bridge async GoogleAuth state into sync GeminiOAuthSession closures.
final class LockedOptionalString: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    init(_ initial: String? = nil) {
        self.value = initial
    }

    var current: String? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Prefers native Google OAuth Gemini HTTP calls whenever signed in with Google (or API key), falling back to `gemini` CLI.
struct BridgeHybridGeminiEngine: BriefEngine {
    let oauth: HTTPBriefEngine
    let cli: BriefEngine

    private func active() async -> BriefEngine {
        if await oauth.status() == .ready { return oauth }
        return cli
    }

    func status() async -> EngineStatus {
        if await oauth.status() == .ready { return .ready }
        return await cli.status()
    }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await active().brief(for: thread, account: account, today: today)
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await active().draft(for: thread, brief: brief, direction: direction, voice: voice)
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try await active().draft(for: thread, brief: brief, direction: direction, voice: voice, context: context)
    }

    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try await active().adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
    }

    func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try await active().compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
    }

    func event(in page: EventPage, today: Date) async throws -> BriefEvent? {
        try await active().event(in: page, today: today)
    }

    func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        try await active().event(for: thread, account: account, today: today)
    }
}

// MARK: - Active Google OAuth Session (Gmail or Gemini)

/// Tracks one active PKCE + localhost loopback Google OAuth session purely in bridge RAM.
final class GoogleOAuthBridgeSession: @unchecked Sendable {
    enum State: Sendable {
        case pending
        case waitingBrowser(authUrl: String)
        case exchangingToken
        case completed(email: String)
        case declined
        case cancelled
        case timedOut
        case needsClientConfig
        case failed(String)

        var wireName: String {
            switch self {
            case .pending: "pending"
            case .waitingBrowser: "waitingBrowser"
            case .exchangingToken: "exchangingToken"
            case .completed: "completed"
            case .declined: "declined"
            case .cancelled: "cancelled"
            case .timedOut: "timedOut"
            case .needsClientConfig: "needsClientConfig"
            case .failed: "failed"
            }
        }

        var isTerminal: Bool {
            switch self {
            case .completed, .declined, .cancelled, .timedOut, .needsClientConfig, .failed: true
            case .pending, .waitingBrowser, .exchangingToken: false
            }
        }
    }

    let id: String
    let purpose: String
    let label: String?
    let colorIndex: Int?
    let enableGeminiConnection: Bool
    private let lock = NSLock()
    private var _state: State = .pending
    private var _authUrl: String?
    private var task: Task<Void, Never>?
    private var authUrlWaiter: CheckedContinuation<String?, Never>?

    init(id: String, purpose: String, label: String? = nil, colorIndex: Int? = nil, enableGeminiConnection: Bool = true) {
        self.id = id
        self.purpose = purpose
        self.label = label
        self.colorIndex = colorIndex
        self.enableGeminiConnection = enableGeminiConnection
    }

    var state: State { lock.withLock { _state } }
    var authUrl: String? { lock.withLock { _authUrl } }

    func attach(task: Task<Void, Never>) {
        lock.withLock { self.task = task }
    }

    func setAuthUrl(_ url: String) {
        let waiter: CheckedContinuation<String?, Never>? = lock.withLock {
            _authUrl = url
            if case .pending = _state {
                _state = .waitingBrowser(authUrl: url)
            }
            let w = authUrlWaiter
            authUrlWaiter = nil
            return w
        }
        waiter?.resume(returning: url)
    }

    func transition(_ next: State) {
        let waiter: CheckedContinuation<String?, Never>? = lock.withLock {
            if case .cancelled = _state { return nil }
            _state = next
            if case .waitingBrowser(let url) = next {
                _authUrl = url
            }
            if next.isTerminal {
                let w = authUrlWaiter
                authUrlWaiter = nil
                return w
            }
            return nil
        }
        waiter?.resume(returning: _authUrl)
    }

    func cancel() {
        let (running, waiter): (Task<Void, Never>?, CheckedContinuation<String?, Never>?) = lock.withLock {
            _state = .cancelled
            let t = task
            task = nil
            let w = authUrlWaiter
            authUrlWaiter = nil
            return (t, w)
        }
        running?.cancel()
        waiter?.resume(returning: nil)
    }

    /// Waits briefly for the localhost loopback server to emit the verified Google authorization URL.
    func waitForAuthUrl(timeoutSeconds: Double = 2.0) async -> String? {
        if let existing = authUrl { return existing }
        if state.isTerminal { return nil }
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                    let immediate: (done: Bool, url: String?) = self.lock.withLock {
                        if let existing = self._authUrl { return (true, existing) }
                        if self._state.isTerminal { return (true, nil) }
                        self.authUrlWaiter = continuation
                        return (false, nil)
                    }
                    if immediate.done {
                        continuation.resume(returning: immediate.url)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, timeoutSeconds) * 1_000_000_000))
                let waiter: CheckedContinuation<String?, Never>? = self.lock.withLock {
                    let w = self.authUrlWaiter
                    self.authUrlWaiter = nil
                    return w
                }
                waiter?.resume(returning: self.authUrl)
                return self.authUrl
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? self.authUrl
        }
    }
}
