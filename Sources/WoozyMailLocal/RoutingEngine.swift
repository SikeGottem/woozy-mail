// Two-role AI router combining direct HTTP/local API connections (Gemini, OpenAI, Anthropic, OpenRouter, Ollama, Custom) with Apple Intelligence and subscription CLIs.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import WoozyMailCore

/// Routes email scanning/auto-sorting (`brief`, `event`) and reply writing (`draft`, `adjust`, `compose`) independently
/// according to `AIConfigStore`, falling back cleanly to `PreferredEngine` (Apple Intelligence + subscription CLIs).
public final class RoutingEngine: BriefEngine, @unchecked Sendable {
    private let fallback: BriefEngine
    public let configStore: AIConfigStore
    public let keyStore: AIKeyStore
    private let geminiOAuth: GeminiOAuthSession?
    private let transport: AIHTTPTransport
    private let health: AIConnectionHealth
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var cachedEngines: [AIConnection: HTTPBriefEngine] = [:]

    public init(
        fallback: BriefEngine,
        configStore: AIConfigStore,
        keyStore: AIKeyStore,
        geminiOAuth: GeminiOAuthSession? = nil,
        transport: AIHTTPTransport = SecureAIHTTPTransport.shared,
        health: AIConnectionHealth = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fallback = fallback
        self.configStore = configStore
        self.keyStore = keyStore
        self.geminiOAuth = geminiOAuth
        self.transport = transport
        self.health = health
        self.now = now
    }

    /// Resets failure circuits on all cached HTTP engines (e.g. after updating credentials or settings).
    public func resetCircuits() {
        let engines = lock.withLock { Array(cachedEngines.values) }
        for engine in engines {
            engine.resetCircuit()
        }
    }

    private func httpEngine(for connection: AIConnection) -> HTTPBriefEngine {
        lock.withLock {
            if let existing = cachedEngines[connection] { return existing }
            let store = self.keyStore
            let id = connection.id
            let created = HTTPBriefEngine(
                connection: connection,
                apiKey: { try? store.apiKey(for: id) },
                geminiOAuth: connection.kind == .gemini ? self.geminiOAuth : nil,
                transport: self.transport,
                now: self.now,
                health: self.health
            )
            // Keep cache bounded when users edit settings repeatedly.
            if cachedEngines.count >= 16 { cachedEngines.removeAll() }
            cachedEngines[connection] = created
            return created
        }
    }

    private func explicitConnection(for target: AIRoleTarget, in config: AIRoutingConfig) -> HTTPBriefEngine? {
        guard case .connection(let id) = target,
              let conn = config.connection(id: id), conn.enabled else { return nil }
        return httpEngine(for: conn)
    }

    /// First enabled direct/local HTTP connection that is ready — automatically rescues Windows/Intel Macs where Apple Intelligence isn't available.
    private func firstReadyHTTPConnection(in config: AIRoutingConfig, requiringWriting: Bool = false) async -> HTTPBriefEngine? {
        for conn in config.enabledConnections() {
            if requiringWriting && !conn.kind.supportsWriting { continue }
            let engine = httpEngine(for: conn)
            if await engine.status() == .ready { return engine }
        }
        return nil
    }

    public func status() async -> EngineStatus {
        let config = configStore.current
        var explicitScannerStatus: EngineStatus? = nil
        if let scanner = explicitConnection(for: config.scanner, in: config) {
            let s = await scanner.status()
            if s == .ready { return .ready }
            explicitScannerStatus = s
        }
        let fb = await fallback.status()
        if fb == .ready { return .ready }
        if await firstReadyHTTPConnection(in: config) != nil { return .ready }
        if case .missing = fb, let explicitScannerStatus { return explicitScannerStatus }
        return fb
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await brief(for: thread, account: account, today: today, userLabels: [])
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief {
        try Task.checkCancellation()
        let config = configStore.current
        if let scanner = explicitConnection(for: config.scanner, in: config) {
            let scannerStatus = await scanner.status()
            if scannerStatus == .ready {
                do {
                    let scanned = try await scanner.brief(for: thread, account: account, today: today, userLabels: userLabels)
                    health.recordSuccess(id: scanner.connection.id, providerName: scanner.connection.name)
                    // Jev two-stage pipeline: confident noise folds immediately at ~$0.00001 with 0 generative tokens.
                    // For real human mail, enrich prose/deadlines with fallback if available while preserving Jev's calibrated labels.
                    if scanner.connection.kind == .jev {
                        if let noise = scanned.noiseConfidence, noise >= 0.85 {
                            return scanned
                        }
                        if scanned.kind == .needsYou || scanned.importance == .high,
                           await fallback.status() == .ready,
                           var enriched = try? await fallback.brief(for: thread, account: account, today: today, userLabels: userLabels) {
                            enriched.label = scanned.label
                            enriched.importance = scanned.importance
                            enriched.noiseConfidence = scanned.noiseConfidence
                            enriched.needsReplyConfidence = scanned.needsReplyConfidence
                            enriched.suggestedLabels = scanned.suggestedLabels
                            return enriched
                        }
                    }
                    return scanned
                } catch {
                    if error is CancellationError || Task.isCancelled { throw error }
                    let canFallback = await fallback.status() == .ready
                    health.recordFailure(
                        id: scanner.connection.id,
                        providerName: scanner.connection.name,
                        message: error.localizedDescription,
                        fellBackToOnDevice: canFallback
                    )
                    if canFallback {
                        Log.failure("ai", "\(scanner.connection.name) scan failed, falling back", error)
                        return try await fallback.brief(for: thread, account: account, today: today, userLabels: userLabels)
                    }
                    throw error
                }
            } else {
                let canFallback = await fallback.status() == .ready
                let reason: String = if case .failing(let msg) = scannerStatus { msg } else { "\(scanner.connection.name) is not ready." }
                health.recordFailure(
                    id: scanner.connection.id,
                    providerName: scanner.connection.name,
                    message: reason,
                    fellBackToOnDevice: canFallback
                )
            }
        }
        if await fallback.status() == .ready {
            return try await fallback.brief(for: thread, account: account, today: today, userLabels: userLabels)
        }
        if let autoHTTP = await firstReadyHTTPConnection(in: config) {
            do {
                let result = try await autoHTTP.brief(for: thread, account: account, today: today, userLabels: userLabels)
                health.recordSuccess(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        return try await fallback.brief(for: thread, account: account, today: today, userLabels: userLabels)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try Task.checkCancellation()
        let config = configStore.current
        let effectiveContext = config.includeCrossThreadContext
            ? context
            : DraftContext(facts: context.facts, greeting: context.greeting, signOff: context.signOff, history: [], voiceSamples: context.voiceSamples)
        if let writer = explicitConnection(for: config.writer, in: config), writer.connection.kind.supportsWriting {
            let status = await writer.status()
            guard status == .ready else {
                let reason: String = if case .failing(let msg) = status { msg } else { "\(writer.connection.name) is not ready." }
                health.recordFailure(id: writer.connection.id, providerName: writer.connection.name, message: reason, fellBackToOnDevice: false)
                throw MailError(reason)
            }
            do {
                let result = try await writer.draft(for: thread, brief: brief, direction: direction, voice: voice, context: effectiveContext)
                health.recordSuccess(id: writer.connection.id, providerName: writer.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                // Never silently downgrade an explicitly selected direct API writer to a tiny model: surface the exact failure!
                health.recordFailure(
                    id: writer.connection.id,
                    providerName: writer.connection.name,
                    message: error.localizedDescription,
                    fellBackToOnDevice: false
                )
                throw error
            }
        }
        if await fallback.status() == .ready {
            return try await fallback.draft(for: thread, brief: brief, direction: direction, voice: voice, context: effectiveContext)
        }
        if let autoHTTP = await firstReadyHTTPConnection(in: config, requiringWriting: true) {
            do {
                let result = try await autoHTTP.draft(for: thread, brief: brief, direction: direction, voice: voice, context: effectiveContext)
                health.recordSuccess(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        return try await fallback.draft(for: thread, brief: brief, direction: direction, voice: voice, context: effectiveContext)
    }

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let config = configStore.current
        if let writer = explicitConnection(for: config.writer, in: config), writer.connection.kind.supportsWriting {
            let status = await writer.status()
            guard status == .ready else {
                let reason: String = if case .failing(let msg) = status { msg } else { "\(writer.connection.name) is not ready." }
                health.recordFailure(id: writer.connection.id, providerName: writer.connection.name, message: reason, fellBackToOnDevice: false)
                throw MailError(reason)
            }
            do {
                let result = try await writer.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
                health.recordSuccess(id: writer.connection.id, providerName: writer.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: writer.connection.id, providerName: writer.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        if await fallback.status() == .ready {
            return try await fallback.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
        }
        if let autoHTTP = await firstReadyHTTPConnection(in: config, requiringWriting: true) {
            do {
                let result = try await autoHTTP.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
                health.recordSuccess(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        return try await fallback.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
    }

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let config = configStore.current
        if let writer = explicitConnection(for: config.writer, in: config), writer.connection.kind.supportsWriting {
            let status = await writer.status()
            guard status == .ready else {
                let reason: String = if case .failing(let msg) = status { msg } else { "\(writer.connection.name) is not ready." }
                health.recordFailure(id: writer.connection.id, providerName: writer.connection.name, message: reason, fellBackToOnDevice: false)
                throw MailError(reason)
            }
            do {
                let result = try await writer.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
                health.recordSuccess(id: writer.connection.id, providerName: writer.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: writer.connection.id, providerName: writer.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        if await fallback.status() == .ready {
            return try await fallback.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
        }
        if let autoHTTP = await firstReadyHTTPConnection(in: config, requiringWriting: true) {
            do {
                let result = try await autoHTTP.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
                health.recordSuccess(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name)
                return result
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        return try await fallback.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
    }

    public func event(in page: EventPage, today: Date) async throws -> BriefEvent? {
        let config = configStore.current
        if let scanner = explicitConnection(for: config.scanner, in: config),
           scanner.connection.kind != .jev,
           await scanner.status() == .ready {
            do {
                let ev = try await scanner.event(in: page, today: today)
                health.recordSuccess(id: scanner.connection.id, providerName: scanner.connection.name)
                return ev
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                let canFallback = await fallback.status() == .ready
                health.recordFailure(id: scanner.connection.id, providerName: scanner.connection.name, message: error.localizedDescription, fellBackToOnDevice: canFallback)
                if canFallback {
                    return try await fallback.event(in: page, today: today)
                }
                throw error
            }
        }
        if await fallback.status() == .ready {
            return try await fallback.event(in: page, today: today)
        }
        if let autoHTTP = await firstReadyHTTPConnection(in: config, requiringWriting: true) {
            return try await autoHTTP.event(in: page, today: today)
        }
        return try await fallback.event(in: page, today: today)
    }

    public func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        let config = configStore.current
        if let scanner = explicitConnection(for: config.scanner, in: config),
           scanner.connection.kind != .jev,
           await scanner.status() == .ready {
            do {
                let ev = try await scanner.event(for: thread, account: account, today: today)
                health.recordSuccess(id: scanner.connection.id, providerName: scanner.connection.name)
                return ev
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                let canFallback = await fallback.status() == .ready
                health.recordFailure(id: scanner.connection.id, providerName: scanner.connection.name, message: error.localizedDescription, fellBackToOnDevice: canFallback)
                if canFallback {
                    return try await fallback.event(for: thread, account: account, today: today)
                }
                throw error
            }
        }
        if await fallback.status() == .ready {
            return try await fallback.event(for: thread, account: account, today: today)
        }
        if let autoHTTP = await firstReadyHTTPConnection(in: config, requiringWriting: true) {
            do {
                let ev = try await autoHTTP.event(for: thread, account: account, today: today)
                health.recordSuccess(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name)
                return ev
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(id: autoHTTP.connection.id, providerName: autoHTTP.connection.name, message: error.localizedDescription, fellBackToOnDevice: false)
                throw error
            }
        }
        return try await fallback.event(for: thread, account: account, today: today)
    }
}
