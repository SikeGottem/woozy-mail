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

/// The calendar side: sample events for `--demo`, otherwise Google Calendar for the first Google account on this Mac, with the
/// last week seen kept in `calendar.json` so the calendar opens at once.
@MainActor
func makeCalendar(arguments: [String]) -> CalendarModel {
    if arguments.contains("--demo") { return CalendarModel(source: SampleCalendarSource(now: Date())) }
    let home = MailHome.url()
    return CalendarModel(sourceMaker: {
        let accounts = await MailAccounts.discover(home: home)
        return accounts.first { $0.kind == .gmail }.map { GogCalendarSource(accountEmail: $0.email) }
    }, cache: CalendarCacheFile(url: home.appendingPathComponent("calendar.json")), defaults: .standard)
}

/// Today's tasks: made up for the demo, Woozy Todo's own list when its engine is on this Mac, else the to-do bar's Today lane from
/// the task database the two share.
@MainActor
func makeTasks(arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> TasksModel {
    if arguments.contains("--demo") { return TasksModel(source: SampleTaskList(now: Date())) }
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
/// accounts.json under `"gmail": {"accounts": [{"email": "...", "label": "Freelance", "colorIndex": 0}]}`.
enum MailAccounts {
    static func discover(home: URL = MailHome.url(), runner: CommandRunning = ProcessRunner()) async -> [MailAccount] {
        let gmail = applyGmailOverrides(await GmailAccounts.discover(runner: runner), home: home)
        let settings = try? OutlookAccounts.load(home: home)
        let outlook = OutlookAccounts.configured(home: home).enumerated().map { index, account -> MailAccount in
            var account = account
            let entry = settings?.accounts.first { $0.email.lowercased() == account.id }
            // No colour given: take the next one after the Gmail accounts, so two accounts never share a dot by accident.
            if entry?.colorIndex == nil { account.colorIndex = gmail.count + index }
            return account
        }
        let known = gmail + outlook.filter { candidate in !gmail.contains { $0.id == candidate.id } }
        // Any other mailbox, over IMAP, from the "imap" key. No colour given: the next one after the others.
        let imap = IMAPAccounts.load(home: home).enumerated().map { index, entry -> MailAccount in
            var account = entry.account
            if entry.colorIndex == nil { account.colorIndex = known.count + index }
            return account
        }
        return known + imap.filter { candidate in !known.contains { $0.id == candidate.id } }
    }

    static func applyGmailOverrides(_ accounts: [MailAccount], home: URL) -> [MailAccount] {
        guard let data = try? Data(contentsOf: OutlookAccounts.file(home: home)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = (root["gmail"] as? [String: Any])?["accounts"] as? [[String: Any]] else { return accounts }
        return accounts.map { account in
            guard let entry = entries.first(where: { ($0["email"] as? String)?.lowercased() == account.id }) else { return account }
            var changed = account
            if let label = entry["label"] as? String, !label.trimmingCharacters(in: .whitespaces).isEmpty { changed.label = label }
            if let color = (entry["colorIndex"] as? NSNumber)?.intValue { changed.colorIndex = color }
            return changed
        }
    }

    /// One provider per account. Outlook accounts share one sign-in helper, which holds their access tokens in memory.
    static func providers(for accounts: [MailAccount], home: URL = MailHome.url()) -> [MailProvider] {
        let auth = accounts.contains { $0.kind == .outlook } ? OutlookAccounts.makeAuth(home: home) : nil
        return accounts.compactMap { account -> MailProvider? in
            switch account.kind {
            case .gmail: return GmailGogProvider(account: account)
            case .outlook: return auth.map { OutlookGraphProvider(account: account, auth: $0) }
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

/// The live service, built once the accounts are known. Every call waits for it; the first snapshot is the cached inbox.
final class LaunchingMailService: MailService, @unchecked Sendable {
    private struct Live: Sendable {
        var service: LiveMailService
        var noAccounts: Bool
    }

    private let ready: Task<Live, Never>

    init(home: URL = MailHome.url()) {
        ready = Task.detached {
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let accounts = await MailAccounts.discover(home: home)
            let providers = MailAccounts.providers(for: accounts, home: home)
            // The on-device model reads and sorts; Claude drafts replies when it is signed in.
            let engine = PreferredEngine(local: LocalModelEngine(), claude: ClaudeCLIEngine())
            let todo = await TasksBackend.todoBridge()
            let service = LiveMailService(providers: providers, engine: engine, todo: todo,
                                          calendar: GogCalendarBridge(), pages: EventPageReader(), storePath: MailHome.storePath(home: home))
            if let problem = service.storeProblem {
                FileHandle.standardError.write(Data("Woozy Mail: the mail cache couldn't be opened, so nothing is kept between launches: \(problem)\n".utf8))
            }
            await service.start()
            return Live(service: service, noAccounts: providers.isEmpty)
        }
    }

    /// With no account there is nothing to sync, which must not read as "all caught up".
    static let noAccountsKey = "gog"
    static var noAccountsMessage: String {
        Tool.find("gog") == nil
            ? "no mail account is connected: the gog tool isn't installed. The setup guide has the steps."
            : "no Gmail account is signed in. Run gog auth add <your address>, then reopen Woozy Mail."
    }

    static func markNoAccounts(_ snapshot: InboxSnapshot) -> InboxSnapshot {
        var snapshot = snapshot
        snapshot.lastSync = nil
        snapshot.accountErrors[noAccountsKey] = noAccountsMessage
        return snapshot
    }

    func snapshots() -> AsyncStream<InboxSnapshot> {
        let ready = ready
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                let live = await ready.value
                for await snapshot in live.service.snapshots() {
                    continuation.yield(live.noAccounts ? Self.markNoAccounts(snapshot) : snapshot)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private var live: LiveMailService { get async { await ready.value.service } }

    func refreshNow() async { await live.refreshNow() }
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
                    for try await batch in await ready.value.service.searchProgressively(query, limit: limit) { continuation.yield(batch) }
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
    func projects() async -> [String] { await live.projects() }
    func setSenderRule(_ rule: SenderRule?, for address: String) async { await live.setSenderRule(rule, for: address) }
    func bodyHTML(threadKey: String, messageID: String) async -> String? { await live.bodyHTML(threadKey: threadKey, messageID: messageID) }
    func readNow(threadKey: String) async { await live.readNow(threadKey: threadKey) }
    func undoTask(threadKey: String) async throws { try await live.undoTask(threadKey: threadKey) }
    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink { try await live.addEvent(threadKey: threadKey, event: event) }
    func findEvent(threadKey: String) async throws -> BriefEvent? { try await live.findEvent(threadKey: threadKey) }
    func removeEvent(threadKey: String) async throws { try await live.removeEvent(threadKey: threadKey) }
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? { try await live.readEventPage(threadKey: threadKey, url: url) }
}
