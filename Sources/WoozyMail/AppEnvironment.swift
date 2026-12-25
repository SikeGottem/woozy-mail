// Where the app gets its MailService, calendar, tasks and projects: the sample ones for --demo, otherwise the live ones built from the Gmail, Outlook and IMAP accounts on this Mac, Claude, the on-device model and Woozy Todo (its engine when installed, else the task database shared with the to-do bar).
import Foundation
import WoozyMailCalendar
import WoozyMailClaude
import WoozyMailCore
import WoozyMailEvents
import WoozyMailLocal
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailOutlook
import WoozyMailService
import WoozyMailTodo
import WoozyTodoCore

/// `--demo` keeps returning `SampleMailService`. Every other launch gets the live service, which is built and started off the main
/// thread so the window opens at once.
func makeService(arguments: [String]) -> MailService {
    if arguments.contains("--demo") { return SampleMailService() }
    // Only the real app keeps a log: failures, with addresses taken out and no mail content, in its own private folder.
    Log.start(writingTo: LogFile(url: MailHome.logFile()))
    Log.note("app", "started")
    return LaunchingMailService()
}

/// The calendar side: sample events for `--demo`, otherwise Google Calendar for every Google account shown in Woozy Mail (a hidden
/// one is left out), with the last week seen kept in `calendar.json` so the calendar opens at once. Found again when Mail Accounts
/// changes an account.
@MainActor
func makeCalendar(arguments: [String]) -> CalendarModel {
    if arguments.contains("--demo") { return CalendarModel(source: SampleCalendarSource(now: Date())) }
    let home = MailHome.url()
    let googleAuth = MailAccounts.googleAuth(home: home)
    return CalendarModel(sourceMaker: { await calendarSource(for: MailAccounts.discover(home: home), home: home, googleAuth: googleAuth) },
                         cache: CalendarCacheFile(url: home.appendingPathComponent("calendar.json")), defaults: .standard)
}

/// One calendar source over every Gmail account, or nil when there is none. Native OAuth accounts use direct Google Calendar REST API; legacy gog accounts fall back to gog.
func calendarSource(for accounts: [MailAccount], home: URL = MailHome.url(), googleAuth: GoogleAuth? = nil, make: (@Sendable (String) -> any CalendarSource)? = nil) -> (any CalendarSource)? {
    let gmail = accounts.filter { $0.kind == .gmail }.map(\.email)
    guard !gmail.isEmpty else { return nil }
    if let make { return AccountsCalendarSource(accounts: gmail, make: make) }
    let auth = googleAuth ?? MailAccounts.googleAuth(home: home)
    let gogPath = Tool.find("gog")
    return AccountsCalendarSource(accounts: gmail) { email in
        if GmailAccounts.isNative(email, home: home) {
            return GoogleCalendarSource(accountEmail: email, auth: auth)
        }
        return GogCalendarSource(accountEmail: email, gogPath: gogPath)
    }
}

/// Today's tasks: made up for the demo, Woozy Todo's own list when its engine is on this Mac, else the to-do bar's Today lane from
/// the task database the two share.
@MainActor
func makeTasks(arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> TasksModel {
    if arguments.contains("--demo") { return TasksModel(source: SampleTaskList(now: Date(), pile: true)) }
    return TasksModel(source: TasksBackend.taskList(environment: environment))
}

/// The Tasks screen: made-up projects for the demo, Woozy Todo's own projects through its engine when it is on this Mac, else the
/// task database shared with the to-do bar. The on-device planner is always handed over: whether it can be used is asked each time, so a model that
/// finishes downloading after launch still brings Sort with AI and Plan it with AI.
@MainActor
func makeProjects(arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> ProjectsModel {
    if arguments.contains("--demo") { return ProjectsModel(source: SampleProjects(), planner: SampleProjectPlanner()) }
    return ProjectsModel(source: TasksBackend.projectSource(environment: environment), planner: LocalProjectPlanner(),
                         labelStore: FileStepLabelStore.inFolder(MailHome.url(environment: environment)))
}

/// Where tasks and projects live: Woozy Todo's engine when `woozyctl` is on this Mac (exactly as before), else the task database the
/// to-do bar uses (`TodoDatabase.defaultURL`, the same function the bar asks), so the bar and the Tasks screen show one list. The
/// Today list, the Tasks screen and Make task share one `DatabaseProjects` per database, so their Undo never crosses.
@MainActor
enum TasksBackend {
    private static var stores: [URL: DatabaseProjects] = [:]

    static func hasWoozyTodo(environment: [String: String]) -> Bool {
        FileManager.default.fileExists(atPath: WoozyTodoBridge.defaultWoozyctl(environment: environment))
    }

    static func projectSource(environment: [String: String]) -> ProjectSource {
        if hasWoozyTodo(environment: environment) { return bridge(environment: environment) }
        return database(environment: environment)
    }

    static func taskList(environment: [String: String]) -> TaskListSource {
        if hasWoozyTodo(environment: environment) { return bridge(environment: environment) }
        return database(environment: environment)
    }

    /// Where an email's Make task writes: Woozy Todo when it is here, else the same database the Tasks screen and the bar show.
    static func todoBridge(environment: [String: String] = ProcessInfo.processInfo.environment) -> TodoBridge {
        if hasWoozyTodo(environment: environment) { return bridge(environment: environment) }
        return database(environment: environment)
    }

    private static func bridge(environment: [String: String]) -> WoozyTodoBridge {
        WoozyTodoBridge(woozyctlPath: WoozyTodoBridge.defaultWoozyctl(environment: environment))
    }

    /// The database store, made once per database. It makes the database only by the bar's own rule (no WOOZY_TODO_DB, and the
    /// engine has never run here), so a database another tool is putting back is never covered by an empty one.
    static func database(environment: [String: String]) -> DatabaseProjects {
        let url = TodoDatabase.defaultURL(environment: environment)
        if let store = stores[url] { return store }
        let store = DatabaseProjects(database: url, home: MailHome.url(environment: environment),
                                     mayCreate: TodoDatabase.mayCreateImplicitly(environment: environment))
        stores[url] = store
        return store
    }
}

/// Everything local: `$WOOZY_MAIL_HOME`, else `~/.woozy-mail`.
enum MailHome {
    static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        OutlookAccounts.home(environment: environment)
    }

    static func storePath(home: URL = url()) -> URL { home.appendingPathComponent("mail.db") }

    /// The failure log: `woozy-mail.log` in the app's own folder, with the one before it kept as `woozy-mail.log.1`.
    static func logFile(home: URL = url()) -> URL { home.appendingPathComponent("woozy-mail.log") }
}

/// The accounts this Mac has: Gmail from `gog auth list`, Outlook and IMAP from accounts.json. Labels and colours can be overridden in
/// accounts.json under `"gmail": {"accounts": [{"email": "...", "label": "Freelance", "colorIndex": 0}]}`; `"hidden": true` there
/// keeps a Gmail account gog still holds out of Woozy Mail (Remove in Mail Accounts).
enum MailAccounts {
    /// One account as Mail Accounts lists it: hidden Gmail accounts are listed too, so they can be shown again.
    struct Listed: Hashable, Sendable {
        var account: MailAccount
        var hidden: Bool
        var isNativeGmail: Bool = false
    }

    /// The accounts mail is read from. When gog can't be asked, `whenGogFails` stands in for its list (a reload passes the Gmail
    /// accounts it already has, so a slow or failing gog never makes them vanish).
    static func discover(home: URL = MailHome.url(), runner: CommandRunning = ProcessRunner(), whenGogFails: [MailAccount] = []) async -> [MailAccount] {
        await listed(home: home, runner: runner, whenGogFails: whenGogFails).filter { !$0.hidden }.map(\.account)
    }

    private static let googleAuthLock = NSLock()
    private static var googleAuthInstances: [URL: GoogleAuth] = [:]
    private static var googleGeminiAuthInstances: [URL: GoogleAuth] = [:]

    /// Shared GoogleAuth actor per home directory so Gmail, Google Calendar, and Mail Accounts share cached OAuth tokens.
    static func googleAuth(home: URL = MailHome.url()) -> GoogleAuth {
        let key = home.standardizedFileURL
        return googleAuthLock.withLock {
            if let existing = googleAuthInstances[key] { return existing }
            let created = GoogleAuth.live(home: key)
            googleAuthInstances[key] = created
            return created
        }
    }

    /// Shared GoogleAuth actor for Google Gemini AI ("Continue with Google" in Settings → Writing).
    static func googleGeminiAuth(home: URL = MailHome.url()) -> GoogleAuth {
        let key = home.standardizedFileURL
        return googleAuthLock.withLock {
            if let existing = googleGeminiAuthInstances[key] { return existing }
            let created = GoogleAuth.geminiLive(home: key)
            googleGeminiAuthInstances[key] = created
            return created
        }
    }

    /// Adapts a Gemini `GoogleAuth` + token store into the lightweight `GeminiOAuthSession` seam used by `WoozyMailLocal`.
    static func geminiOAuthSession(
        auth: GoogleAuth,
        tokenStore: GoogleTokenStore = KeychainGoogleTokenStore(service: GoogleAuth.geminiKeychainService)
    ) -> GeminiOAuthSession {
        GeminiOAuthSession(
            signedInEmail: { tokenStore.signedInEmails().first },
            accessToken: { try await auth.primaryAccessToken() },
            refreshToken: { failed in try await auth.primaryAccessToken(failedToken: failed) }
        )
    }

    static func listed(home: URL = MailHome.url(), runner: CommandRunning = ProcessRunner(), whenGogFails: [MailAccount] = []) async -> [Listed] {
        let detailed = await GmailAccounts.listDetailed(home: home, runner: runner)
        let gmail = detailed.merged(fallbackGog: whenGogFails)
        let nativeIDs = Set(detailed.native.map(\.id))
        return listed(gmail: gmail, home: home, nativeGmailIDs: nativeIDs)
    }

    /// Everything from a known Gmail list: Gmail (with its labels, colours and hidden marks), then Outlook, then IMAP.
    static func listed(gmail found: [MailAccount], home: URL, nativeGmailIDs: Set<String>? = nil) -> [Listed] {
        let overrides = gmailOverrides(home: home)
        let resolvedNativeIDs = nativeGmailIDs ?? Set(GmailAccounts.nativeAccounts(home: home).map(\.id))
        let gmail = found.map { account -> Listed in
            var changed = account
            let entry = overrides[account.id]
            if let label = entry?.label { changed.label = label }
            if let color = entry?.colorIndex { changed.colorIndex = color }
            return Listed(
                account: changed,
                hidden: entry?.hidden ?? false,
                isNativeGmail: resolvedNativeIDs.contains(account.id)
            )
        }
        let settings = try? OutlookAccounts.load(home: home)
        let outlook = OutlookAccounts.configured(home: home).enumerated().map { index, account -> MailAccount in
            var account = account
            let entry = settings?.accounts.first { $0.email.lowercased() == account.id }
            // No colour given: take the next one after the Gmail accounts, so two accounts never share a dot by accident.
            if entry?.colorIndex == nil { account.colorIndex = gmail.count + index }
            return account
        }
        var known = gmail
        known += outlook.filter { candidate in !known.contains { $0.account.id == candidate.id } }.map { Listed(account: $0, hidden: false) }
        // Any other mailbox, over IMAP, from the "imap" key. No colour given: the next one after the others.
        let imap = IMAPAccounts.load(home: home).enumerated().map { index, entry -> MailAccount in
            var account = entry.account
            if entry.colorIndex == nil { account.colorIndex = known.count + index }
            return account
        }
        return known + imap.filter { candidate in !known.contains { $0.account.id == candidate.id } }.map { Listed(account: $0, hidden: false) }
    }

    static func applyGmailOverrides(_ accounts: [MailAccount], home: URL) -> [MailAccount] {
        listed(gmail: accounts, home: home).filter { $0.account.kind == .gmail }.map(\.account)
    }

    struct GmailOverride: Equatable {
        var label: String?
        var colorIndex: Int?
        var hidden: Bool
    }

    static func gmailOverrides(home: URL) -> [String: GmailOverride] {
        guard let data = try? Data(contentsOf: OutlookAccounts.file(home: home)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = (root["gmail"] as? [String: Any])?["accounts"] as? [[String: Any]] else { return [:] }
        var found: [String: GmailOverride] = [:]
        for entry in entries {
            guard let email = (entry["email"] as? String)?.lowercased(), !email.isEmpty else { continue }
            let label = (entry["label"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            found[email] = GmailOverride(label: label, colorIndex: (entry["colorIndex"] as? NSNumber)?.intValue,
                                         hidden: (entry["hidden"] as? Bool) ?? false)
        }
        return found
    }

    /// Writes one Gmail account's label, colour or hidden mark into accounts.json, keeping every other key as it was.
    static func setGmail(_ email: String, label: String? = nil, colorIndex: Int? = nil, hidden: Bool? = nil, home: URL) throws {
        let url = OutlookAccounts.file(home: home)
        var root: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            if !data.isEmpty {
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw MailError("accounts.json is not a JSON object.")
                }
                root = object
            }
        }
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
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    /// One provider per account. Native Gmail accounts use direct Gmail REST API; legacy gog accounts fall back to gog.
    static func providers(for accounts: [MailAccount], home: URL = MailHome.url()) -> [MailProvider] {
        let outlookAuth = accounts.contains { $0.kind == .outlook } ? OutlookAccounts.makeAuth(home: home) : nil
        let googleAuth = accounts.contains { $0.kind == .gmail } ? self.googleAuth(home: home) : nil
        return accounts.compactMap { account -> MailProvider? in
            switch account.kind {
            case .gmail:
                if let googleAuth, GmailAccounts.isNative(account.email, home: home) {
                    return GmailAPIProvider(account: account, auth: googleAuth)
                }
                return GmailGogProvider(account: account)
            case .outlook: return outlookAuth.map { OutlookGraphProvider(account: account, auth: $0) }
            case .imap:
                // The password is read from the Keychain only when the provider connects.
                return IMAPAccounts.load(home: home).first { $0.email.lowercased() == account.id }.map { entry in
                    var settings = entry
                    settings.colorIndex = account.colorIndex
                    return IMAPProvider(settings: settings)
                }
            }
        }
    }
}

/// Mail services that can wake due snoozes and follow-up reminders on a clock tick or system wake.
protocol DueWakingMailService: MailService {
    func wakeDue() async
}

extension LiveMailService: DueWakingMailService {}

/// The live service, built once the accounts are known. Every call waits for it; the first snapshot is the cached inbox. When
/// Mail Accounts adds, removes or renames an account, `reloadAccounts` finds them again and hands the live service its new list.
final class LaunchingMailService: DueWakingMailService, @unchecked Sendable {
    typealias Discover = @Sendable (_ whenGogFails: [MailAccount]) async -> [MailAccount]
    typealias MakeProviders = @Sendable ([MailAccount]) -> [MailProvider]

    private let ready: Task<LiveMailService, Never>
    private let discover: Discover
    private let makeProviders: MakeProviders
    /// True while no account is connected: worked out again on every reload, so adding the first one clears the welcome.
    private let noAccounts: LockedFlag
    /// One reload at a time, in the order asked.
    private let reloads = ReloadQueue()
    /// Settings' "Written by", read by the engine at each job.
    let writer: WriterChoice
    /// Direct HTTP / local AI provider config (`ai-connections.json`) shared live with Settings.
    let aiConfig: AIConfigStore
    /// Keychain store for direct AI API keys (never saved to JSON).
    let aiKeys: AIKeyStore
    /// Native "Continue with Google" OAuth for Google Gemini AI.
    let googleGeminiAuth: GoogleAuth
    /// Lightweight OAuth token bridge for `HTTPBriefEngine` & `RoutingEngine`.
    let geminiOAuth: GeminiOAuthSession
    /// Resets live CLI engine status caches and HTTP circuit breakers when the user refreshes or saves AI settings.
    private let resetAICaches: @Sendable () async -> Void

    convenience init(home: URL = MailHome.url()) {
        let writer = WriterChoice()
        let aiConfig = AIConfigStore(url: AIConfigStore.defaultURL(home: home))
        let aiKeys: AIKeyStore = KeychainAIKeyStore()
        let googleGeminiAuth = MailAccounts.googleGeminiAuth(home: home)
        let geminiOAuth = MailAccounts.geminiOAuthSession(auth: googleGeminiAuth)
        let claudeCLI = ClaudeCLIEngine()
        let codexCLI = CodexCLIEngine()
        let geminiCLI = GeminiCLIEngine()
        let gemConn = aiConfig.current.connection(id: AIProviderKind.gemini.rawValue)
            .map { var c = $0; c.enabled = true; return c }
            ?? AIConnection(kind: .gemini, enabled: true)
        let oauthGemini = HTTPBriefEngine(
            connection: gemConn,
            apiKey: { try? aiKeys.apiKey(for: AIProviderKind.gemini.rawValue) },
            geminiOAuth: geminiOAuth
        )
        let hybridGemini = HybridGeminiEngine(oauth: oauthGemini, cli: geminiCLI)
        let preferred = PreferredEngine(
            local: LocalModelEngine(),
            claude: claudeCLI,
            codex: codexCLI,
            gemini: hybridGemini,
            writer: writer
        )
        let routingEngine = RoutingEngine(fallback: preferred, configStore: aiConfig, keyStore: aiKeys, geminiOAuth: geminiOAuth)
        self.init(home: home,
                  discover: { await MailAccounts.discover(home: home, whenGogFails: $0) },
                  makeProviders: { MailAccounts.providers(for: $0, home: home) },
                  writer: writer,
                  aiConfig: aiConfig,
                  aiKeys: aiKeys,
                  googleGeminiAuth: googleGeminiAuth,
                  geminiOAuth: geminiOAuth,
                  resetAICaches: {
                      await claudeCLI.resetStatusCache()
                      await codexCLI.resetStatusCache()
                      await geminiCLI.resetStatusCache()
                      oauthGemini.resetCircuit()
                      routingEngine.resetCircuits()
                  },
                  build: { providers in
                      let todo = await TasksBackend.todoBridge()
                      let calendarBridge = HybridCalendarBridge(auth: MailAccounts.googleAuth(home: home))
                      return LiveMailService(providers: providers, engine: routingEngine, todo: todo,
                                             calendar: calendarBridge, pages: EventPageReader(), storePath: MailHome.storePath(home: home))
                  })
    }

    /// The seams: tests pass their own discovery, providers and service.
    init(home: URL, discover: @escaping Discover, makeProviders: @escaping MakeProviders, writer: WriterChoice = WriterChoice(),
         aiConfig: AIConfigStore = AIConfigStore(), aiKeys: AIKeyStore = InMemoryAIKeyStore(),
         googleGeminiAuth: GoogleAuth? = nil, geminiOAuth: GeminiOAuthSession? = nil,
         resetAICaches: @escaping @Sendable () async -> Void = {},
         build: @escaping @Sendable ([MailProvider]) async -> LiveMailService) {
        self.discover = discover
        self.makeProviders = makeProviders
        self.writer = writer
        self.aiConfig = aiConfig
        self.aiKeys = aiKeys
        self.resetAICaches = resetAICaches
        let resolvedGeminiAuth = googleGeminiAuth ?? GoogleAuth(resolveClient: { nil }, scopes: GoogleAuth.geminiScopes, http: RefusingGoogleHTTP(), store: InMemoryGoogleTokenStore())
        self.googleGeminiAuth = resolvedGeminiAuth
        self.geminiOAuth = geminiOAuth ?? MailAccounts.geminiOAuthSession(auth: resolvedGeminiAuth, tokenStore: InMemoryGoogleTokenStore())
        let noAccounts = LockedFlag()
        self.noAccounts = noAccounts
        ready = Task.detached {
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let accounts = await discover([])
            let providers = makeProviders(accounts)
            noAccounts.set(providers.isEmpty)
            let service = await build(providers)
            if let problem = service.storeProblem {
                FileHandle.standardError.write(Data("Woozy Mail: the mail cache couldn't be opened, so nothing is kept between launches: \(problem)\n".utf8))
            }
            await service.start()
            return service
        }
    }

    /// Settings' "Check for new mail every": the running service takes it at once, or as soon as it is built.
    func setPollInterval(seconds: Int) {
        let ready = ready
        Task { await ready.value.setPollInterval(TimeInterval(seconds)) }
    }

    /// The poll interval the service runs with now. For tests.
    func pollInterval() async -> TimeInterval { await ready.value.pollInterval }

    /// Settings' "Written by": the next draft, change or new email is written by whom it says.
    func setDraftWriter(_ choice: DraftWriter) {
        switch choice {
        case .claudeWhenAvailable: writer.provider = .claude
        case .codexWhenAvailable: writer.provider = .codex
        case .geminiWhenAvailable: writer.provider = .gemini
        case .onDeviceOnly: writer.provider = .onDeviceOnly
        }
    }

    func reloadAccounts(renewing: Set<String>, forgetting: Set<String>) async {
        await reloads.run { [self] in
            let live = await ready.value
            let current = await live.accounts().filter { !forgetting.contains($0.id) }
            let accounts = await discover(current)
            let providers = makeProviders(accounts)
            noAccounts.set(providers.isEmpty)
            Log.note("accounts", "now reading \(providers.count) accounts")
            await live.replaceProviders(providers, renewing: renewing, forgetting: forgetting)
        }
    }

    /// With no account there is nothing to sync, which must not read as "all caught up".
    static let noAccountsKey = "accounts"
    static var noAccountsMessage: String {
        "No mail account is connected yet. Open Settings → Accounts to continue with Google or add another account."
    }

    static func markNoAccounts(_ snapshot: InboxSnapshot) -> InboxSnapshot {
        var snapshot = snapshot
        snapshot.lastSync = nil
        snapshot.accountErrors[noAccountsKey] = noAccountsMessage
        return snapshot
    }

    func snapshots() -> AsyncStream<InboxSnapshot> {
        let ready = ready, noAccounts = noAccounts
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                let live = await ready.value
                for await snapshot in live.snapshots() {
                    continuation.yield(noAccounts.value ? Self.markNoAccounts(snapshot) : snapshot)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private var live: LiveMailService { get async { await ready.value } }

    func refreshNow() async { await live.refreshNow() }
    func wakeDue() async { await live.wakeDue() }
    func rebriefInbox() async {
        await resetAICaches()
        await live.rebriefInbox()
    }
    func refreshEngineStatus() async {
        await resetAICaches()
        await live.refreshEngineStatus()
    }
    func draft(threadKey: String, direction: String) async throws -> String { try await live.draft(threadKey: threadKey, direction: direction) }
    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String {
        try await live.draft(threadKey: threadKey, direction: direction, facts: facts)
    }
    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String {
        try await live.adjustDraft(threadKey: threadKey, draft: draft, instruction: instruction)
    }
    func send(_ reply: OutgoingReply) async throws { try await live.send(reply) }
    func sendNew(_ email: OutgoingEmail) async throws { try await live.sendNew(email) }
    func composeDraft(to: [String], subject: String, direction: String) async throws -> String {
        try await live.composeDraft(to: to, subject: subject, direction: direction)
    }
    func accounts() async -> [MailAccount] { await live.accounts() }
    func contacts() async -> [MailAddress] { await live.contacts() }
    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink { try await live.makeTask(threadKey: threadKey, task: task) }
    func completeTask(threadKey: String) async throws { try await live.completeTask(threadKey: threadKey) }
    func archive(threadKey: String) async throws { try await live.archive(threadKey: threadKey) }
    func archived() async -> [InboxRow] { await live.archived() }
    func unarchive(threadKey: String) async throws { try await live.unarchive(threadKey: threadKey) }
    func markRead(threadKey: String) async { await live.markRead(threadKey: threadKey) }
    func markUnread(threadKey: String) async throws { try await live.markUnread(threadKey: threadKey) }
    func setStarred(threadKey: String, _ on: Bool) async throws { try await live.setStarred(threadKey: threadKey, on) }
    func search(_ query: String, limit: Int) async throws -> [InboxRow] { try await live.search(query, limit: limit) }
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[InboxRow], Error> {
        let ready = ready
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await batch in await ready.value.searchProgressively(query, limit: limit) { continuation.yield(batch) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        try await live.attachment(threadKey: threadKey, messageID: messageID, attachmentID: attachmentID, name: name)
    }
    func snooze(threadKey: String, until: Date) async throws { try await live.snooze(threadKey: threadKey, until: until) }
    func unsnooze(threadKey: String) async { await live.unsnooze(threadKey: threadKey) }
    func setFollowUp(_ followUp: FollowUp) async throws { try await live.setFollowUp(followUp) }
    func clearFollowUp(threadKey: String) async { await live.clearFollowUp(threadKey: threadKey) }
    func looseEnds() async -> LooseEndsCheck { await live.looseEnds() }
    func setLetGo(threadKey: String, messageID: String?) async throws { try await live.setLetGo(threadKey: threadKey, messageID: messageID) }
    func projects() async -> [String] { await live.projects() }
    func setSenderRule(_ rule: SenderRule?, for address: String) async { await live.setSenderRule(rule, for: address) }
    func bodyHTML(threadKey: String, messageID: String) async -> String? { await live.bodyHTML(threadKey: threadKey, messageID: messageID) }
    func readNow(threadKey: String) async { await live.readNow(threadKey: threadKey) }
    func undoTask(threadKey: String) async throws { try await live.undoTask(threadKey: threadKey) }
    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink { try await live.addEvent(threadKey: threadKey, event: event) }
    func findEvent(threadKey: String) async throws -> BriefEvent? { try await live.findEvent(threadKey: threadKey) }
    func removeEvent(threadKey: String) async throws { try await live.removeEvent(threadKey: threadKey) }
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? { try await live.readEventPage(threadKey: threadKey, url: url) }
    func labels() async -> [MailLabel] { await live.labels() }
    func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel {
        try await live.createLabel(accountID: accountID, name: name, colorHex: colorHex)
    }
    func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel {
        try await live.updateLabel(accountID: accountID, labelID: labelID, name: name, colorHex: colorHex)
    }
    @discardableResult
    func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        try await live.modifyLabels(threadKey: threadKey, add: add, remove: remove)
    }
    func threads(withLabel labelID: String, accountID: String, limit: Int) async throws -> [InboxRow] {
        try await live.threads(withLabel: labelID, accountID: accountID, limit: limit)
    }
}

/// A flag read from the snapshot stream and set by a reload.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set(_ on: Bool) { lock.withLock { flag = on } }
}

/// Prefers native Google OAuth Gemini HTTP calls whenever signed in with Google (or API key), falling back to `gemini` CLI.
struct HybridGeminiEngine: BriefEngine {
    let oauth: HTTPBriefEngine
    let cli: BriefEngine

    private func active() async -> BriefEngine {
        if await oauth.status() == .ready { return oauth }
        return cli
    }

    func status() async -> EngineStatus {
        let s = await oauth.status()
        if s == .ready { return .ready }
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

/// Runs reloads one after another, so two quick changes in Mail Accounts never hand the service their lists out of order.
actor ReloadQueue {
    private var last: Task<Void, Never>?

    func run(_ body: @escaping @Sendable () async -> Void) async {
        let previous = last
        let next = Task {
            await previous?.value
            await body()
        }
        last = next
        await next.value
    }
}
