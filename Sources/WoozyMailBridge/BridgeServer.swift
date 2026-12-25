// Core BridgeServer actor orchestrating live vs --demo backends, JSON-RPC dispatch, background read-only timers, scheduled sends, coalesced push notifications, and graceful shutdown.
import Foundation
import WoozyMailCalendar
import WoozyMailClaude
import WoozyMailCore
import WoozyMailEvents
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailLocal
import WoozyMailOutlook
import WoozyMailService
import WoozyMailTodo
import WoozyTodoCore

/// Launch configuration for `WoozyMailBridge`.
public struct BridgeConfig: Sendable {
    public static let bridgeVersion = "0.14.3"
    public static let protocolVersion = "1.0"

    public var isDemo: Bool
    public var demoScenario: String
    public var homeDir: URL
    public var todoDBPath: URL?
    public var todoHomeDir: URL?
    public var logLevel: String
    public var environment: [String: String]

    public init(
        isDemo: Bool = false,
        demoScenario: String = "standard",
        homeDir: URL? = nil,
        todoDBPath: URL? = nil,
        todoHomeDir: URL? = nil,
        logLevel: String = "info",
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.isDemo = isDemo
        self.demoScenario = demoScenario
        self.environment = environment
        self.logLevel = logLevel
        if let homeDir {
            self.homeDir = homeDir
        } else {
            self.homeDir = Self.defaultHomeDirectory(environment: environment)
        }
        self.todoDBPath = todoDBPath
        self.todoHomeDir = todoHomeDir
    }

    public static func defaultHomeDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = PlatformPaths.environmentValue("WOOZY_MAIL_HOME", in: environment), !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        #if os(Windows)
        if let localAppData = PlatformPaths.environmentValue("LOCALAPPDATA", in: environment), !localAppData.isEmpty {
            return URL(fileURLWithPath: localAppData, isDirectory: true).appendingPathComponent("WoozyMail", isDirectory: true)
        }
        #endif
        return OutlookAccounts.home(environment: environment)
    }

    public func resolvedTodoDBURL() -> URL {
        if let todoDBPath { return todoDBPath }
        #if os(Windows)
        if PlatformPaths.environmentValue("WOOZY_TODO_DB", in: environment) == nil {
            let openClaw = TodoDatabase.defaultURL(environment: environment)
            if !FileManager.default.fileExists(atPath: openClaw.nativeFilePath) {
                return homeDir.appendingPathComponent("woozy.db")
            }
            return openClaw
        }
        #endif
        return TodoDatabase.defaultURL(environment: environment)
    }

    public func resolvedTodoHomeURL() -> URL {
        if let todoHomeDir { return todoHomeDir }
        if let custom = PlatformPaths.environmentValue("WOOZY_TODO_HOME", in: environment), !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        #if os(Windows)
        return homeDir
        #else
        return StickyJournal.defaultHome(environment: environment)
        #endif
    }

    public static var platformName: String {
        #if os(Windows)
        return "windows"
        #elseif os(macOS)
        return "macos"
        #else
        return "linux"
        #endif
    }
}

/// Active Outlook device-code OAuth session held exclusively in bridge RAM (device_code never leaves the bridge).
final class OutlookDeviceSession: @unchecked Sendable {
    enum State: Sendable {
        case pending
        case completed(email: String)
        case expired
        case declined
        case cancelled
        case failed(String)
    }

    let id: String
    let label: String
    let colorIndex: Int?
    let intervalSeconds: Int
    private let lock = NSLock()
    private var _state: State = .pending
    private var task: Task<Void, Never>?

    init(id: String, label: String, colorIndex: Int?, intervalSeconds: Int) {
        self.id = id
        self.label = label
        self.colorIndex = colorIndex
        self.intervalSeconds = intervalSeconds
    }

    var state: State {
        lock.withLock { _state }
    }

    func attach(task: Task<Void, Never>) {
        lock.withLock { self.task = task }
    }

    func transition(_ next: State) {
        lock.withLock {
            if case .cancelled = _state { return }
            _state = next
        }
    }

    func cancel() {
        let running: Task<Void, Never>? = lock.withLock {
            _state = .cancelled
            let t = task
            task = nil
            return t
        }
        running?.cancel()
    }
}

/// Main JSON-RPC 2.0 server actor owning all headless domain services, stores, timers, and push notifications.
public actor BridgeServer {
    public let config: BridgeConfig
    public let settings: SettingsStore
    let startedAt = Date()

    // Mail & AI subsystem
    var mailService: (any MailService)!
    var liveMailService: LiveMailService?
    var demoMailService: DemoMailService?
    var latestMailSnapshot = InboxSnapshot()
    /// The last few sanitized pages, for `handleMailThread`.
    var renderedPages = RenderedPages()
    var knownAccounts: [MailAccount] = []
    /// What the last "Anything left?" look brought back, sorted again from here as mail changes, without asking a mailbox.
    var looseEndsCheck: LooseEndsCheck?
    /// Threads archived or answered here since that look, and when.
    var looseEndsDone: [String: Date] = [:]
    let writerChoice = WriterChoice()
    let aiConfig: AIConfigStore
    let aiKeys: AIKeyStore
    let aiHealth: AIConnectionHealth
    var routingEngine: RoutingEngine?
    var claudeCLIEngine: ClaudeCLIEngine?
    var codexCLIEngine: CodexCLIEngine?
    var geminiCLIEngine: GeminiCLIEngine?
    var aiHealthObserver: NSObjectProtocol?
    var googleAuthInstance: GoogleAuth?
    var googleGeminiAuthInstance: GoogleAuth?
    let cachedGeminiOAuthEmail = LockedOptionalString()
    var googleOAuthSessions: [String: GoogleOAuthBridgeSession] = [:]
    var demoNativeGoogleEmails: Set<String> = []

    // Calendar subsystem
    var calendarSource: (any CalendarSource)?
    var demoCalendarSource: DemoCalendarSource?
    var calendarCache: CalendarCacheFile?
    var calendarsList: [CalendarInfo] = []
    var calendarEvents: [CalendarEvent] = []
    var calendarLoadedFrom: Date
    var calendarLoadedTo: Date
    var calendarSyncing = false
    var calendarError: String?

    // Tasks & Projects subsystem
    var projectSource: (any ProjectSource)?
    var taskListSource: (any TaskListSource)?
    var databaseProjects: DatabaseProjects?
    var todoBridge: (any TodoBridge)?
    var demoStore: DemoProjectsAndTasks?
    var todoBackend: String = "demo"
    var todoError: String?
    var lastUndoChangeID: String?

    // Runtime state & concurrency guards
    var isReady = false
    var isShutDown = false
    var isOffline = false
    var scheduledSynced = false
    var inFlightSendAccounts: Set<String> = []
    var inFlightSendCount = 0
    var outlookSessions: [String: OutlookDeviceSession] = [:]

    // Push notifications & background timers
    private var seq = 0
    private var notificationSink: (@Sendable (RPCNotification) -> Void)?
    private var mailWatchTask: Task<Void, Never>?
    private var mailDebounceTask: Task<Void, Never>?
    private var pendingMailReason: String?
    private var lastEmittedMailSnapshot: InboxSnapshot?
    private var snoozeTimerTask: Task<Void, Never>?
    private var scheduledClockTask: Task<Void, Never>?
    private var liveBootstrapTask: Task<Void, Never>?
    private var calendarReloadTask: Task<Void, Never>?

    public init(config: BridgeConfig = BridgeConfig(), notificationSink: (@Sendable (RPCNotification) -> Void)? = nil) {
        self.config = config
        self.notificationSink = notificationSink
        self.settings = SettingsStore(homeDir: config.isDemo ? nil : config.homeDir)

        let now = Date()
        let cal = LocalTime.calendar
        let monday = DemoCalendarSource.monday(of: now)
        self.calendarLoadedFrom = cal.date(byAdding: .day, value: -7, to: monday) ?? now.addingTimeInterval(-7 * 86_400)
        self.calendarLoadedTo = cal.date(byAdding: .day, value: 14, to: monday) ?? now.addingTimeInterval(14 * 86_400)

        if config.isDemo {
            var demoConns = AIRoutingConfig.defaultConnections
            if let groqIdx = demoConns.firstIndex(where: { $0.kind == .groq }) {
                demoConns[groqIdx].enabled = true
            }
            if let gemIdx = demoConns.firstIndex(where: { $0.kind == .gemini }) {
                demoConns[gemIdx].enabled = true
            }
            let demoAIRouting = AIRoutingConfig(
                connections: demoConns,
                scanner: .connection(AIProviderKind.groq.rawValue),
                writer: .connection(AIProviderKind.gemini.rawValue),
                smartAutoSort: true,
                includeCrossThreadContext: true
            )
            self.aiConfig = AIConfigStore(url: nil, initial: demoAIRouting)
            self.aiKeys = InMemoryAIKeyStore(["groq": "demo-placeholder-key"])
            let health = AIConnectionHealth()
            health.recordSuccess(id: AIProviderKind.groq.rawValue, providerName: AIProviderKind.groq.displayName, latencyMs: 138, at: now)
            health.recordSuccess(id: AIProviderKind.gemini.rawValue, providerName: AIProviderKind.gemini.displayName, latencyMs: 210, at: now)
            health.recordSuccess(id: "claude", providerName: "Claude", latencyMs: 420, at: now)
            if config.demoScenario == "aiAlert" {
                health.recordFailure(
                    id: AIProviderKind.groq.rawValue,
                    providerName: AIProviderKind.groq.displayName,
                    message: "Rate limit reached (HTTP 429)",
                    fellBackToOnDevice: true,
                    at: now
                )
            }
            self.aiHealth = health
            self.cachedGeminiOAuthEmail.current = "alex@woozy.example"
            self.demoNativeGoogleEmails = [DemoMailService.freelance.id, DemoMailService.personal.id]

            let demoMail = DemoMailService(scenario: config.demoScenario, now: now)
            let demoCal = DemoCalendarSource(scenario: config.demoScenario, now: now)
            let demoTasks = DemoProjectsAndTasks(now: now)
            self.mailService = demoMail
            self.demoMailService = demoMail
            self.latestMailSnapshot = demoMail.currentSnapshot
            self.knownAccounts = demoMail.listedAccounts().filter { !$0.hidden }.map(\.account)
            self.calendarSource = demoCal
            self.demoCalendarSource = demoCal
            self.projectSource = demoTasks
            self.taskListSource = demoTasks
            self.demoStore = demoTasks
            self.todoBackend = "demo"
            self.isReady = true
            self.scheduledSynced = true

            // Seed demo scheduled send, draft, step labels, snippets, calendar sets, and signatures (in-memory only).
            let tomorrowMorning = cal.date(bySettingHour: 8, minute: 30, second: 0, of: cal.date(byAdding: .day, value: 1, to: now) ?? now) ?? now.addingTimeInterval(86_400)
            let demoScheduled = [
                BridgeScheduledEmail(
                    id: "demo-sched-1",
                    sendAt: tomorrowMorning,
                    setAt: now.addingTimeInterval(-1800),
                    accountId: DemoMailService.freelance.id,
                    threadKey: "\(DemoMailService.freelance.id)/fernhill",
                    replyAll: true,
                    answering: "fernhill-1",
                    to: ["maren@fernhillearlylearning.example"],
                    cc: ["priya@fernhillearlylearning.example"],
                    subject: "Re: Signage proof v2",
                    body: "Hi Maren,\n\nI've compared the proof against the brand swatches and we're good to approve.\n\nKind Regards,\nAlex",
                    name: "Maren Holt",
                    state: .waiting
                ),
            ]
            var demoDrafts = BridgeSavedDrafts()
            demoDrafts.replies["\(DemoMailService.freelance.id)/nadia"] = BridgeSavedDrafts.Reply(
                text: "Hi Nadia,\n\nThursday works great — I'll lead with the new cleanser post.\n\nCheers,\nAlex C",
                replyAll: true,
                answering: "nadia-1"
            )
            let demoSnippets = [
                BridgeReplySnippet(id: "demo-snip-1", name: "Send booking link", shortcut: ";cal", body: "Happy to chat — feel free to grab any open slot here: https://cal.example/alex"),
                BridgeReplySnippet(id: "demo-snip-2", name: "Confirm receipt", shortcut: ";gotit", body: "Got this, thanks! I'll take a look and get back to you shortly."),
            ]
            let demoCalendarSets = [
                BridgeCalendarSet(id: "demo-set-1", name: "Client work", shownIDs: ["freelance"]),
                BridgeCalendarSet(id: "demo-set-2", name: "Personal & Uni", shownIDs: ["primary", "uni"]),
            ]
            self.settings.seedDemo(
                now: now,
                scheduled: demoScheduled,
                drafts: demoDrafts,
                stepLabels: [1: "Prep", 4: "Electronics", 81: "Spreads", 82: "Spreads", 83: "Spreads", 84: "Spreads", 85: "Spreads", 86: "Spreads"],
                signatures: [DemoMailService.freelance.id: "Alex Chen\nDesign & Brand Studio"],
                snippets: demoSnippets,
                calendarSets: demoCalendarSets,
                ftueCompleted: config.demoScenario != "ftue"
            )
        } else {
            self.aiConfig = AIConfigStore(url: AIConfigStore.defaultURL(home: config.homeDir))
            self.aiKeys = BridgeAIKeyStore()
            self.aiHealth = AIConnectionHealth.shared
        }
    }

    func liveGoogleAuth() -> GoogleAuth {
        if let existing = googleAuthInstance { return existing }
        let created = GoogleAuth.live(home: config.homeDir, environment: config.environment)
        googleAuthInstance = created
        return created
    }

    func liveGoogleGeminiAuth() -> GoogleAuth {
        if let existing = googleGeminiAuthInstance { return existing }
        let created = GoogleAuth.geminiLive(home: config.homeDir, environment: config.environment)
        googleGeminiAuthInstance = created
        return created
    }

    /// Starts live services (or demo snapshot streaming) and background read-only timers.
    public func start() async {
        writerChoice.provider = settings.draftWriterProvider()

        if !config.isDemo, aiHealthObserver == nil {
            let weakBox = WeakBridgeServerRef(self)
            aiHealthObserver = NotificationCenter.default.addObserver(
                forName: AIConnectionHealth.didChangeNotification,
                object: nil,
                queue: nil
            ) { _ in
                Task {
                    await weakBox.get()?.emitAIHealthChanged()
                }
            }
        }

        if config.isDemo {
            if let cal = demoCalendarSource {
                self.calendarsList = (try? await cal.calendars()) ?? []
                self.calendarEvents = (try? await cal.events(in: calendarsList, from: calendarLoadedFrom, to: calendarLoadedTo)) ?? []
            }
            startMailSnapshotWatcher()
            emitStatusChanged()
            return
        }

        // Live mode: bootstrap asynchronously so system.hello & system.ping answer immediately.
        let home = config.homeDir
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        calendarCache = CalendarCacheFile(url: home.appendingPathComponent("calendar.json"))
        if let cached = calendarCache?.load() {
            calendarsList = cached.calendars
            calendarEvents = cached.events
            calendarLoadedFrom = cached.from
            calendarLoadedTo = cached.to
        }

        // Configure Tasks & Projects backend (woozyctl if present, else direct SQLite DatabaseProjects).
        let woozyctlPath = WoozyTodoBridge.defaultWoozyctl(environment: config.environment)
        let hasEngine = config.todoDBPath == nil && FileManager.default.fileExists(atPath: woozyctlPath)
        if hasEngine {
            let bridge = WoozyTodoBridge(environment: config.environment, woozyctlPath: woozyctlPath)
            self.todoBridge = bridge
            self.projectSource = bridge
            self.taskListSource = bridge
            self.todoBackend = "woozyctl"
        } else {
            let dbURL = config.resolvedTodoDBURL()
            let mayCreate = config.todoDBPath != nil || TodoDatabase.mayCreateImplicitly(environment: config.environment)
            let dbProjects = DatabaseProjects(database: dbURL, home: home, mayCreate: mayCreate)
            self.databaseProjects = dbProjects
            self.todoBridge = dbProjects
            self.projectSource = dbProjects
            self.taskListSource = dbProjects
            self.todoBackend = "sqlite"
        }

        liveBootstrapTask = Task { [weak self] in
            await self?.bootstrapLiveServices()
        }
    }

    private func bootstrapLiveServices() async {
        if Task.isCancelled || isShutDown { return }
        let home = config.homeDir
        let env = config.environment
        let gAuth = liveGoogleAuth()
        let gemAuth = liveGoogleGeminiAuth()
        cachedGeminiOAuthEmail.current = await gemAuth.primarySignedInEmail()
        if Task.isCancelled || isShutDown { return }

        let discovered = await discoverLiveAccounts(whenGogFails: [])
        if Task.isCancelled || isShutDown { return }
        self.knownAccounts = discovered
        let providers = makeLiveProviders(for: discovered, home: home)

        let gemSession = geminiOAuthSession()
        let keyStore = self.aiKeys
        let gemConn = aiConfig.current.connection(id: AIProviderKind.gemini.rawValue)
            .map { var c = $0; c.enabled = true; return c }
            ?? AIConnection(kind: .gemini, enabled: true)
        let oauthGemini = HTTPBriefEngine(
            connection: gemConn,
            apiKey: { try? keyStore.apiKey(for: AIProviderKind.gemini.rawValue) },
            geminiOAuth: gemSession,
            health: aiHealth
        )
        let claudeCLI = ClaudeCLIEngine(findClaudePath: { ClaudeCLIEngine.defaultClaudePath(environment: env) })
        let codexCLI = CodexCLIEngine()
        let geminiCLI = GeminiCLIEngine()
        self.claudeCLIEngine = claudeCLI
        self.codexCLIEngine = codexCLI
        self.geminiCLIEngine = geminiCLI
        let hybridGemini = BridgeHybridGeminiEngine(oauth: oauthGemini, cli: geminiCLI)
        let localEngine: any BriefEngine = makeLocalEngine(environment: env, homeDir: home)
        let preferred = PreferredEngine(
            local: localEngine,
            claude: claudeCLI,
            codex: codexCLI,
            gemini: hybridGemini,
            writer: writerChoice,
            health: aiHealth
        )
        let routing = RoutingEngine(
            fallback: preferred,
            configStore: aiConfig,
            keyStore: keyStore,
            geminiOAuth: gemSession,
            health: aiHealth
        )
        self.routingEngine = routing

        let todo = self.todoBridge ?? DatabaseProjects(database: config.resolvedTodoDBURL(), home: home, mayCreate: true)
        let pollSecs = TimeInterval(settings.refreshSeconds())

        let live = LiveMailService(
            providers: providers,
            engine: routing,
            todo: todo,
            calendar: HybridCalendarBridge(auth: gAuth),
            pages: EventPageReader(),
            storePath: home.appendingPathComponent("mail.db"),
            pollInterval: pollSecs
        )
        if let problem = live.storeProblem {
            Log.failure("store", "mail.db fell back to memory: \(problem)")
        }

        if Task.isCancelled || isShutDown {
            await live.stop()
            return
        }
        self.liveMailService = live
        self.mailService = live
        await live.start()
        if Task.isCancelled || isShutDown {
            await live.stop()
            return
        }

        // Wire live Google Calendar across visible Gmail accounts (native REST API when signed in, gog fallback otherwise).
        self.calendarSource = makeLiveCalendarSource(for: discovered, home: home, googleAuth: gAuth)

        self.isReady = true
        startMailSnapshotWatcher()
        startLiveBackgroundTimers()
        await emitMailUpdatedNow(reason: "accounts")
        if Task.isCancelled || isShutDown { return }
        emitCalendarUpdated(reason: "accounts")
        emitStatusChanged()
    }

    /// Resolves the local-only engine: on Windows/non-Apple platforms, honors enabled loopback connections
    /// (Ollama / LM Studio) configured in `ai-connections.json` before falling back to `local-ai.json` / default 11434.
    func makeLocalEngine(environment: [String: String], homeDir: URL) -> any BriefEngine {
        #if canImport(FoundationModels)
        return LocalModelEngine(environment: environment, homeDir: homeDir)
        #else
        return BridgeLocalConnectionFallbackEngine(
            configStore: aiConfig,
            keyStore: aiKeys,
            health: aiHealth,
            fallbackLocal: LocalModelEngine(environment: environment, homeDir: homeDir)
        )
        #endif
    }

    /// Gracefully shuts down timers, flushes local persistence, and waits up to 5s for any in-flight sends.
    public func shutdown() async {
        isShutDown = true
        if let observer = aiHealthObserver {
            NotificationCenter.default.removeObserver(observer)
            aiHealthObserver = nil
        }
        liveBootstrapTask?.cancel()
        mailWatchTask?.cancel()
        mailDebounceTask?.cancel()
        snoozeTimerTask?.cancel()
        scheduledClockTask?.cancel()
        calendarReloadTask?.cancel()

        for session in outlookSessions.values {
            session.cancel()
        }
        outlookSessions.removeAll()
        for session in googleOAuthSessions.values {
            session.cancel()
        }
        googleOAuthSessions.removeAll()

        // Wait up to 5 seconds for any already-dispatched send to settle cleanly.
        let deadline = Date().addingTimeInterval(5)
        while inFlightSendCount > 0 && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }

        if let live = liveMailService {
            await live.stop()
        }
        if let db = databaseProjects {
            await db.flushExport()
        }
        settings.flush()
    }

    public func setNotificationSink(_ sink: (@Sendable (RPCNotification) -> Void)?) {
        self.notificationSink = sink
    }

    // MARK: - Background Read-Only Timers & Scheduled-Send Clock

    private func startMailSnapshotWatcher() {
        mailWatchTask?.cancel()
        guard let service = mailService else { return }
        mailWatchTask = Task { [weak self] in
            for await snapshot in service.snapshots() {
                guard !Task.isCancelled else { break }
                await self?.receiveMailSnapshot(snapshot)
            }
        }
    }

    private func receiveMailSnapshot(_ snapshot: InboxSnapshot) {
        let engineChanged = snapshot.engine != latestMailSnapshot.engine
        let errorsChanged = snapshot.accountErrors != latestMailSnapshot.accountErrors
        let syncChanged = snapshot.lastSync != latestMailSnapshot.lastSync
        latestMailSnapshot = snapshot
        if snapshot.lastSync != nil {
            scheduledSynced = true
        }
        scheduleCoalescedMailNotification(reason: syncChanged ? "sync" : "brief")
        if engineChanged || errorsChanged {
            emitStatusChanged()
        }
    }

    private func startLiveBackgroundTimers() {
        // 60s snooze wake timer (local snapshot update only; zero remote mutations).
        snoozeTimerTask?.cancel()
        snoozeTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                await self?.liveMailService?.wakeDue()
            }
        }

        // 30s scheduled-send clock (sole timed external action, strictly for user-created ScheduledEmails).
        scheduledClockTask?.cancel()
        scheduledClockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { break }
                await self?.tickScheduledClock()
            }
        }
    }

    func tickScheduledClock() async {
        guard !config.isDemo, !isOffline else { return }
        let armed = scheduledSynced || Date().timeIntervalSince(startedAt) >= 180
        guard armed, let service = mailService else { return }
        let now = Date()
        let dueItems = settings.listScheduled().filter { $0.state == .waiting && $0.sendAt <= now }
        for item in dueItems {
            // CONTRACT.md hard rule: durably save `.sending` to disk BEFORE calling provider.
            guard let marked = settings.updateScheduled(id: item.id, { $0.state = .sending }), marked.state == .sending else {
                Log.failure("scheduled", "aborted scheduled send because .sending state could not be persisted")
                continue
            }
            inFlightSendCount += 1
            inFlightSendAccounts.insert(item.accountId.lowercased())
            defer {
                inFlightSendCount -= 1
                inFlightSendAccounts.remove(item.accountId.lowercased())
            }
            do {
                let urls = item.files.compactMap(\.localURL)
                if let threadKey = item.threadKey {
                    let reply = OutgoingReply(threadKey: threadKey, body: item.body, replyAll: item.replyAll, attachments: urls, answering: item.answering)
                    try await service.send(reply)
                    looseEndsDone[threadKey] = Date()
                } else {
                    let email = OutgoingEmail(accountID: item.accountId, to: item.to, cc: item.cc, bcc: item.bcc, subject: item.subject, body: item.body, attachments: urls)
                    try await service.sendNew(email)
                }
                _ = settings.removeScheduled(id: item.id, removeCopiedFiles: true)
                await emitMailUpdatedNow(reason: "scheduled")
                emitStatusChanged()
            } catch {
                let failure = SendFailure.from(error)
                _ = settings.updateScheduled(id: item.id) { entry in
                    entry.state = .failed
                    entry.reason = BridgeScrub.message(failure.localizedDescription)
                    switch failure {
                    case .unknown: entry.maySent = true
                    case .newerMessage: entry.newer = true
                    case .notSent: break
                    }
                }
                await emitMailUpdatedNow(reason: "scheduled")
                emitStatusChanged()
            }
        }
    }

    // MARK: - Live Account Discovery & Provider Construction

    func discoverLiveAccounts(whenGogFails: [MailAccount]) async -> [MailAccount] {
        await listLiveAccounts(whenGogFails: whenGogFails).filter { !$0.hidden }.map(\.account)
    }

    func listLiveAccounts(whenGogFails: [MailAccount]) async -> [(account: MailAccount, hidden: Bool)] {
        let home = config.homeDir
        let detailed = await GmailAccounts.listDetailed(home: home)
        let gog = detailed.merged(fallbackGog: whenGogFails)
        let overrides = settings.gmailOverrides()
        var listed: [(account: MailAccount, hidden: Bool)] = gog.map { account in
            var copy = account
            let ov = overrides[account.id]
            if let label = ov?.label { copy.label = label }
            if let color = ov?.colorIndex { copy.colorIndex = color }
            return (copy, ov?.hidden ?? false)
        }
        let outlookSettings = try? OutlookAccounts.load(home: home)
        let outlook = OutlookAccounts.configured(home: home).enumerated().map { idx, acct -> MailAccount in
            var copy = acct
            let entry = outlookSettings?.accounts.first { $0.email.lowercased() == acct.id }
            if entry?.colorIndex == nil { copy.colorIndex = listed.count + idx }
            return copy
        }
        for candidate in outlook where !listed.contains(where: { $0.account.id == candidate.id }) {
            listed.append((candidate, false))
        }
        let imap = IMAPAccounts.load(home: home).enumerated().map { idx, entry -> MailAccount in
            var acct = entry.account
            if entry.colorIndex == nil { acct.colorIndex = listed.count + idx }
            return acct
        }
        for candidate in imap where !listed.contains(where: { $0.account.id == candidate.id }) {
            listed.append((candidate, false))
        }
        return listed
    }

    func makeLiveProviders(for accounts: [MailAccount], home: URL) -> [MailProvider] {
        let outlookAuth = accounts.contains { $0.kind == .outlook } ? OutlookAccounts.makeAuth(home: home) : nil
        let gAuth = accounts.contains { $0.kind == .gmail } ? liveGoogleAuth() : nil
        return accounts.compactMap { account -> MailProvider? in
            switch account.kind {
            case .gmail:
                if let gAuth, GmailAccounts.isNative(account.email, home: home) {
                    return GmailAPIProvider(account: account, auth: gAuth)
                }
                return GmailGogProvider(account: account)
            case .outlook: return outlookAuth.map { OutlookGraphProvider(account: account, auth: $0) }
            case .imap:
                return IMAPAccounts.load(home: home).first { $0.email.lowercased() == account.id }.map { entry in
                    var cfg = entry
                    cfg.colorIndex = account.colorIndex
                    return IMAPProvider(settings: cfg)
                }
            }
        }
    }

    func makeLiveCalendarSource(for accounts: [MailAccount], home: URL, googleAuth: GoogleAuth) -> (any CalendarSource)? {
        let gmailEmails = accounts.filter { $0.kind == .gmail }.map(\.email)
        guard !gmailEmails.isEmpty else { return nil }
        let gogPath = Tool.find("gog")
        return AccountsCalendarSource(accounts: gmailEmails) { email in
            if GmailAccounts.isNative(email, home: home) {
                return GoogleCalendarSource(accountEmail: email, auth: googleAuth)
            }
            return GogCalendarSource(accountEmail: email, gogPath: gogPath)
        }
    }

    func reloadLiveAccounts(renewing: Set<String> = [], forgetting: Set<String> = []) async {
        guard !config.isDemo, let live = liveMailService else { return }
        let current = await live.accounts().filter { !forgetting.contains($0.id) }
        let nextAccounts = await discoverLiveAccounts(whenGogFails: current)
        self.knownAccounts = nextAccounts
        let providers = makeLiveProviders(for: nextAccounts, home: config.homeDir)
        await live.replaceProviders(providers, renewing: renewing, forgetting: forgetting)
        self.calendarSource = makeLiveCalendarSource(for: nextAccounts, home: config.homeDir, googleAuth: liveGoogleAuth())
        calendarReloadTask?.cancel()
        if self.calendarSource == nil {
            self.calendarsList = []
            self.calendarEvents = []
            self.calendarError = nil
            try? FileManager.default.removeItem(at: config.homeDir.appendingPathComponent("calendar.json"))
            emitCalendarUpdated(reason: "accounts")
        } else {
            self.calendarError = nil
            emitCalendarUpdated(reason: "accounts")
            calendarReloadTask = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                _ = try? await self.handleCalendarRefresh([:])
            }
        }
        await emitMailUpdatedNow(reason: "accounts")
        emitStatusChanged()
    }

    // MARK: - Push Notification Emission

    func nextSeq() -> Int {
        seq += 1
        return seq
    }

    func emitNotification(method: String, params: AnyCodable) {
        notificationSink?(RPCNotification(method: method, params: params))
    }

    func scheduleCoalescedMailNotification(reason: String) {
        pendingMailReason = reason
        mailDebounceTask?.cancel()
        mailDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await self?.flushCoalescedMailNotification()
        }
    }

    func refreshKnownAccounts() async -> [MailAccount] {
        if let service = mailService {
            let listed = await service.accounts()
            knownAccounts = listed
            return listed
        }
        return knownAccounts
    }

    private func flushCoalescedMailNotification() async {
        let reason = pendingMailReason ?? "sync"
        pendingMailReason = nil
        if lastEmittedMailSnapshot == latestMailSnapshot && reason == "sync" { return }
        await emitMailUpdatedNow(reason: reason)
    }

    func emitMailUpdatedNow(reason: String) async {
        lastEmittedMailSnapshot = latestMailSnapshot
        let counts = settings.scheduledCounts()
        let accounts = await refreshKnownAccounts()
        let snapPayload = buildMailSnapshotPayload(includeArchived: false, archived: nil, contacts: nil, accounts: accounts)
        emitNotification(
            method: "mail.updated",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "reason": .string(reason),
                "snapshot": snapPayload,
                "scheduledCount": .object(["waiting": .int(counts.waiting), "failed": .int(counts.failed)]),
                "banners": .array([]),
            ])
        )
    }

    func emitCalendarUpdated(reason: String) {
        emitNotification(
            method: "calendar.updated",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "reason": .string(reason),
                "snapshot": buildCalendarSnapshotPayload(from: nil, to: nil, includeHidden: false),
            ])
        )
    }

    func emitTasksUpdated(reason: String) async {
        let tasksSnap = (try? await handleTasksSnapshot(["includeDone": .bool(true)])) ?? .null
        let projectsSnap = (try? await handleProjectsSnapshot([:])) ?? .null
        emitNotification(
            method: "tasks.updated",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "reason": .string(reason),
                "tasks": tasksSnap,
                "projects": projectsSnap,
            ])
        )
    }

    func emitStickyUpdated(scope: String, date: String?, taskId: Int?, content: String) {
        emitNotification(
            method: "tasks.stickyUpdated",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "scope": .string(scope),
                "date": .optString(date),
                "taskId": .optInt(taskId),
                "content": .string(content),
            ])
        )
    }

    func emitSettingsUpdated(changedKeys: [String] = []) {
        emitNotification(
            method: "settings.updated",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "bundle": settings.getSettings(),
                "changedKeys": .array(changedKeys.sorted().map(AnyCodable.string)),
            ])
        )
    }

    func emitStatusChanged() {
        let statusPayload = buildStatusPayload()
        emitNotification(
            method: "status.changed",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "status": statusPayload,
            ])
        )
    }

    // MARK: - JSON-RPC 2.0 Dispatcher

    public func handle(_ request: RPCRequest) async -> RPCResponse {
        guard request.jsonrpc == "2.0" else {
            return RPCResponse(id: request.id, error: RPCError(code: RPCErrorCode.invalidRequest, message: "jsonrpc must be \"2.0\"."))
        }
        guard !request.method.isEmpty else {
            return RPCResponse(id: request.id, error: RPCError(code: RPCErrorCode.invalidRequest, message: "Missing RPC method."))
        }
        do {
            let params = try RPCParams.object(request.params)
            let result = try await dispatch(method: request.method, params: params)
            return RPCResponse(id: request.id, result: result)
        } catch is CancellationError {
            return RPCResponse(
                id: request.id,
                error: RPCError(code: RPCErrorCode.requestCancelled, message: "Request cancelled.", data: .object(["errorType": "REQUEST_CANCELLED"]))
            )
        } catch let bridgeError as BridgeRPCError {
            return RPCResponse(id: request.id, error: bridgeError.toRPCError())
        } catch {
            return RPCResponse(id: request.id, error: mapError(error))
        }
    }

    private func dispatch(method: String, params: [String: AnyCodable]) async throws -> AnyCodable {
        switch method {
        // System & Unified Service State
        case "system.hello": return handleSystemHello(params)
        case "system.status": return await handleSystemStatus()
        case "system.ping": return handleSystemPing(params)
        case "service.state": return await handleServiceState()
        case "home.snapshot": return try await handleHomeSnapshot(params)

        // Mail
        case "mail.snapshot": return try await handleMailSnapshot(params)
        case "mail.refresh": return try await handleMailRefresh(params)
        case "mail.thread": return try await handleMailThread(params)
        case "mail.brief": return try await handleMailBrief(params)
        case "mail.rebriefInbox": return try await handleMailRebriefInbox()
        case "mail.search": return try await handleMailSearch(params)
        case "mail.archive": return try await handleMailArchive(params)
        case "mail.unarchive": return try await handleMailUnarchive(params)
        case "mail.markRead": return try await handleMailMarkRead(params)
        case "mail.markUnread": return try await handleMailMarkUnread(params)
        case "mail.setStarred": return try await handleMailSetStarred(params)
        case "mail.snooze": return try await handleMailSnooze(params)
        case "mail.unsnooze": return try await handleMailUnsnooze(params)
        case "mail.markHandled": return try await handleMailMarkHandled(params)
        case "mail.draft": return try await handleMailDraftV14(params)
        case "mail.draftReply": return try await handleMailDraftReply(params)
        case "mail.adjustDraft": return try await handleMailAdjustDraft(params)
        case "mail.composeDraft": return try await handleMailComposeDraft(params)
        case "mail.sendReply": return try await handleMailSendReply(params)
        case "mail.sendNew": return try await handleMailSendNew(params)
        case "mail.attachment": return try await handleMailAttachment(params)
        case "mail.makeTask": return try await handleMailMakeTask(params)
        case "mail.completeTask": return try await handleMailCompleteTask(params)
        case "mail.undoTask": return try await handleMailUndoTask(params)
        case "mail.setFollowUp": return try await handleMailSetFollowUp(params)
        case "mail.clearFollowUp": return try await handleMailClearFollowUp(params)
        case "mail.looseEnds": return try await handleMailLooseEnds(params)
        case "mail.setLetGo": return try await handleMailSetLetGo(params)
        case "mail.setSenderRule": return try await handleMailSetSenderRule(params)
        case "mail.scheduled.list": return handleScheduledList()
        case "mail.scheduled.create": return try await handleScheduledCreate(params)
        case "mail.scheduled.update": return try await handleScheduledUpdate(params)
        case "mail.scheduled.cancel": return try await handleScheduledCancel(params)
        case "mail.drafts.list": return handleDraftsList()
        case "mail.drafts.save": return try handleDraftsSave(params)
        case "mail.drafts.delete": return try handleDraftsDelete(params)
        case "mail.labels.list": return try await handleMailLabelsList(params)
        case "mail.labels.create": return try await handleMailLabelsCreate(params)
        case "mail.labels.update": return try await handleMailLabelsUpdate(params)
        case "mail.labels.apply": return try await handleMailLabelsApply(params)
        case "mail.labels.threads": return try await handleMailLabelsThreads(params)
        case "mail.labels.setAiRule": return try await handleMailLabelsSetAiRule(params)
        case "mail.labels.dismissSuggestion": return try await handleMailLabelsDismissSuggestion(params)
        case "mail.delete", "mail.trash":
            throw BridgeRPCError.safetyViolation("Woozy Mail never deletes email. Use mail.archive instead.")

        // Writing Tools & Snippets (v0.14.3)
        case "writing.rewrite": return try await handleWritingRewrite(params)
        case "writing.tones": return handleWritingTones()
        case "writing.snippets.list": return handleWritingSnippetsList()
        case "writing.snippets.save": return try handleWritingSnippetsSave(params)
        case "writing.snippets.delete": return try handleWritingSnippetsDelete(params)

        // Accounts & Native Google OAuth
        case "accounts.list": return try await handleAccountsList()
        case "accounts.updateMeta": return try await handleAccountsUpdateMeta(params)
        case "accounts.addGmail": return try await handleAccountsAddGmail(params)
        case "accounts.gmail.startOAuth": return try await handleAccountsGmailStartOAuth(params)
        case "accounts.gmail.oauthStatus": return try await handleAccountsGmailOAuthStatus(params)
        case "accounts.gmail.signOut": return try await handleAccountsGmailSignOut(params)
        case "accounts.gmail.listNative": return await handleAccountsGmailListNative()
        case "accounts.gmail.signIn": return try await handleAccountsGmailSignIn(params)
        case "accounts.gmail.importOAuthClient": return try await handleAccountsGmailImportOAuthClient(params)
        case "accounts.outlookDeviceStart": return try await handleAccountsOutlookDeviceStart(params)
        case "accounts.outlookDevicePoll": return try await handleAccountsOutlookDevicePoll(params)
        case "accounts.testImap": return try await handleAccountsTestImap(params)
        case "accounts.addImap": return try await handleAccountsAddImap(params)
        case "accounts.remove": return try await handleAccountsRemove(params)

        // Multi-Provider AI Connections, Routing, Health & Subscriptions (v0.14.3)
        case "ai.connections.list": return await handleAIConnectionsList()
        case "ai.connections.presets": return handleAIConnectionsPresets()
        case "ai.connections.save": return try await handleAIConnectionsSave(params)
        case "ai.connections.delete": return try await handleAIConnectionsDelete(params)
        case "ai.connections.test": return try await handleAIConnectionsTest(params)
        case "ai.connections.startGoogleGeminiOAuth": return try await handleAIConnectionsStartGoogleGeminiOAuth(params)
        case "ai.connections.googleGeminiOAuthStatus": return try await handleAIConnectionsGoogleGeminiOAuthStatus(params)
        case "ai.connections.signOutGoogleGemini": return try await handleAIConnectionsSignOutGoogleGemini()
        case "ai.routing.get": return handleAIRoutingGet()
        case "ai.routing.set": return try await handleAIRoutingSet(params)
        case "ai.health.get": return handleAIHealthGet()
        case "ai.health.dismiss": return handleAIHealthDismiss(params)
        case "ai.subscriptions.detect": return await handleAISubscriptionsDetect()
        case "ai.subscriptions.login": return try await handleAISubscriptionsLogin(params)

        // Calendar & Calendar Sets
        case "calendar.snapshot": return try handleCalendarSnapshot(params)
        case "calendar.refresh": return try await handleCalendarRefresh(params)
        case "calendar.createEvent": return try await handleCalendarCreateEvent(params)
        case "calendar.updateEvent": return try await handleCalendarUpdateEvent(params)
        case "calendar.deleteEvent": return try await handleCalendarDeleteEvent(params)
        case "calendar.freeTimes": return try handleCalendarFreeTimes(params)
        case "calendar.respondInvite": return try await handleCalendarRespondInvite(params)
        case "calendar.sets.list": return handleCalendarSetsList()
        case "calendar.sets.save": return try handleCalendarSetsSave(params)
        case "calendar.sets.delete": return try handleCalendarSetsDelete(params)

        // Tasks
        case "tasks.snapshot": return try await handleTasksSnapshot(params)
        case "tasks.add": return try await handleTasksAdd(params)
        case "tasks.complete": return try await handleTasksComplete(params)
        case "tasks.uncomplete": return try await handleTasksUncomplete(params)
        case "tasks.update": return try await handleTasksUpdate(params)
        case "tasks.delete": return try await handleTasksDelete(params)
        case "tasks.undo": return try await handleTasksUndo(params)
        case "tasks.parseQuickAdd": return try handleTasksParseQuickAdd(params)
        case "tasks.sticky.get": return try await handleTasksStickyGet(params)
        case "tasks.sticky.save": return try await handleTasksStickySave(params)

        // Projects
        case "projects.snapshot": return try await handleProjectsSnapshot(params)
        case "projects.flowLayout": return try await handleProjectsFlowLayout(params)
        case "projects.create": return try await handleProjectsCreate(params)
        case "projects.update": return try await handleProjectsUpdate(params)
        case "projects.dissolve": return try await handleProjectsDissolve(params)
        case "projects.addStep": return try await handleProjectsAddStep(params)
        case "projects.updateStep": return try await handleProjectsUpdateStep(params)
        case "projects.moveStep": return try await handleProjectsMoveStep(params)
        case "projects.setStepLabel": return try await handleProjectsSetStepLabel(params)
        case "projects.setStepDue": return try await handleProjectsSetStepDue(params)

        // Settings, Profile & FTUE
        case "settings.get": return try handleSettingsGet(params)
        case "settings.update": return try await handleSettingsUpdate(params)
        case "settings.resetTab": return try await handleSettingsResetTab(params)
        case "profile.get": return handleProfileGet()
        case "profile.save": return try handleProfileSave(params)
        case "ftue.get": return handleFTUEGet()
        case "ftue.update": return try handleFTUEUpdate(params)
        case "ftue.complete": return try handleFTUEComplete()
        case "ftue.reset": return try handleFTUEReset()

        default:
            throw BridgeRPCError(code: RPCErrorCode.methodNotFound, errorType: "METHOD_NOT_FOUND", message: "Unknown RPC method '\(method)'.")
        }
    }

    // MARK: - System Handlers

    private func handleSystemHello(_ params: [String: AnyCodable]) -> AnyCodable {
        let localAI = LocalModelEngine.supportsLocalAI(environment: config.environment, homeDir: config.homeDir)
        return .object([
            "bridgeVersion": .string(BridgeConfig.bridgeVersion),
            "protocolVersion": .string(BridgeConfig.protocolVersion),
            "mode": .string(config.isDemo ? "demo" : "live"),
            "demoScenario": config.isDemo ? .string(config.demoScenario) : .null,
            "platform": .string(BridgeConfig.platformName),
            "homeDir": .string(config.homeDir.nativeFilePath),
            "todoBackend": .string(todoBackend),
            "timeZone": .string(LocalTime.identifier),
            "capabilities": .object([
                "localAi": .bool(localAI),
                "claudeCli": .bool(true),
                "gmailGog": .bool(true),
                "nativeGoogleOAuth": .bool(true),
                "outlookGraph": .bool(true),
                "imapSmtp": .bool(true),
                "progressiveSearch": .bool(true),
                "multiProviderAi": .bool(true),
                "twoRoleAiRouting": .bool(true),
                "aiHealthAlerts": .bool(true),
                "aiSubscriptions": .bool(true),
                "smartAutoSort": .bool(true),
                "promoAutoFold": .bool(true),
                "sentMailVoiceMatching": .bool(true),
                "crossThreadContext": .bool(true),
                "writingToneChips": .bool(true),
                "ftueStudio": .bool(true),
                "emailLabels": .bool(true),
            ]),
            "seq": .int(seq),
        ])
    }

    private func handleSystemStatus() async -> AnyCodable {
        _ = await refreshKnownAccounts()
        return buildStatusPayload()
    }

    func buildStatusPayload() -> AnyCodable {
        let counts = settings.scheduledCounts()
        let clockArmed = config.isDemo || scheduledSynced || Date().timeIntervalSince(startedAt) >= 180
        let accountIDs: Set<String>
        if !knownAccounts.isEmpty {
            accountIDs = Set(knownAccounts.map(\.id))
        } else {
            accountIDs = Set((latestMailSnapshot.rows + latestMailSnapshot.snoozed).map(\.account.id))
        }
        let errObj = latestMailSnapshot.accountErrors.mapValues { AnyCodable.string(BridgeScrub.message($0)) }
        return .object([
            "mode": .string(config.isDemo ? "demo" : "live"),
            "ready": .bool(isReady),
            "isOffline": .bool(isOffline),
            "engine": BridgeWire.engineStatus(latestMailSnapshot.engine),
            "lastMailSync": .optDate(latestMailSnapshot.lastSync),
            "accountCount": .int(accountIDs.count),
            "accountErrors": .object(errObj),
            "calendar": .object([
                "available": .bool(calendarSource != nil),
                "syncing": .bool(calendarSyncing),
                "error": .optString(calendarError),
            ]),
            "tasks": .object([
                "backend": .string(todoBackend),
                "available": .bool(projectSource != nil),
                "error": .optString(todoError),
            ]),
            "scheduled": .object([
                "waitingCount": .int(counts.waiting),
                "failedCount": .int(counts.failed),
                "clockArmed": .bool(clockArmed),
            ]),
            "aiHealthAlert": Self.serializeHealthAlert(aiHealth.activeAlert),
            "brokenAiCount": .int(aiHealth.allStates.values.filter(\.isBroken).count),
        ])
    }

    private func handleSystemPing(_ params: [String: AnyCodable]) -> AnyCodable {
        let now = Date()
        return .object([
            "pong": .bool(true),
            "nonce": params["nonce"] ?? .null,
            "uptimeSeconds": .double(now.timeIntervalSince(startedAt)),
            "serverTime": .string(BridgeDates.format(now)),
        ])
    }

    // MARK: - Error Mapping

    func mapError(_ error: Error) -> RPCError {
        if let bridge = error as? BridgeRPCError {
            return bridge.toRPCError()
        }
        if let safety = error as? MailLabelSafetyError {
            return RPCError(
                code: RPCErrorCode.safetyViolation,
                message: BridgeScrub.message(safety.message),
                data: .object([
                    "errorType": .string("SAFETY_VIOLATION"),
                    "forbiddenLabelId": .string(safety.forbiddenLabelID),
                ])
            )
        }
        if let sendFailure = error as? SendFailure {
            switch sendFailure {
            case .notSent(let why):
                return RPCError(
                    code: RPCErrorCode.sendNotSent,
                    message: BridgeScrub.message(why),
                    data: .object(["errorType": "SEND_NOT_SENT", "mayHaveSent": false])
                )
            case .unknown(let why):
                return RPCError(
                    code: RPCErrorCode.sendUnknownMayHaveSent,
                    message: BridgeScrub.message(why),
                    data: .object(["errorType": "SEND_UNKNOWN_MAY_HAVE_SENT", "mayHaveSent": true])
                )
            case .newerMessage(let id, let from):
                return RPCError(
                    code: RPCErrorCode.sendNewerMessage,
                    message: BridgeScrub.message(sendFailure.localizedDescription),
                    data: .object(["errorType": "SEND_NEWER_MESSAGE", "newerMessageId": .string(id), "from": .optString(from)])
                )
            }
        }
        if let todoErr = error as? TodoError {
            let scrubbed = BridgeScrub.message(todoErr.localizedDescription)
            switch todoErr {
            case .unavailable, .schemaDrift:
                return BridgeRPCError.storeUnavailable(scrubbed).toRPCError()
            case .taskNotFound:
                return BridgeRPCError.notFound(scrubbed).toRPCError()
            case .undoNotAllowed:
                return RPCError(code: RPCErrorCode.undoConflict, message: scrubbed, data: .object(["errorType": "UNDO_CONFLICT"]))
            default:
                return RPCError(code: RPCErrorCode.internalError, message: scrubbed, data: .object(["errorType": "INTERNAL_ERROR"]))
            }
        }
        if let storeErr = error as? ProjectStoreError {
            let msg = BridgeScrub.message(storeErr.message)
            if msg.lowercased().contains("loop") {
                return RPCError(code: RPCErrorCode.stepMoveRefused, message: msg, data: .object(["errorType": "STEP_MOVE_REFUSED", "reason": "loop"]))
            }
            if msg.lowercased().contains("changed since") || msg.lowercased().contains("undone") {
                return RPCError(code: RPCErrorCode.undoConflict, message: msg, data: .object(["errorType": "UNDO_CONFLICT"]))
            }
            if msg.lowercased().contains("isn't there") || msg.lowercased().contains("no project") || msg.lowercased().contains("no task") {
                return BridgeRPCError.notFound(msg).toRPCError()
            }
            return BridgeRPCError.invalidParams(msg).toRPCError()
        }
        let msg = BridgeScrub.message(error.localizedDescription)
        let lower = msg.lowercased()
        if lower.contains("no longer in the inbox")
            || lower.contains("isn't in the archive")
            || lower.contains("isn't here any more")
            || lower.contains("was not found")
            || lower.contains("isn't set up any more")
            || lower.contains("there is no project")
            || lower.contains("there is no task") {
            return BridgeRPCError.notFound(msg).toRPCError()
        }
        return RPCError(code: RPCErrorCode.internalError, message: msg, data: .object(["errorType": "INTERNAL_ERROR"]))
    }
}
