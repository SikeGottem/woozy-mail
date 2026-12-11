// Tests Mail Accounts as the one place for accounts, with fakes only: the list of every kind, rename and colour, Remove for each kind (Gmail hidden, Outlook tokens forgotten), adding Gmail through a fake gog and Outlook through fake Microsoft answers, the reload that follows, the list's account filter and the From account.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailOutlook
import WoozyMailService

private func tempHome() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("woozy-accounts-window-tests-\(UUID().uuidString)", isDirectory: true)
}

private let alex = MailAccount(email: "alex@example.com", kind: .gmail, label: "Personal", colorIndex: 0)
private let studio = MailAccount(email: "studio@example.com", kind: .gmail, label: "Gmail 2", colorIndex: 1)

/// What the window told the running app, in order.
private final class Changes: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(renew: Set<String>, forget: Set<String>)] = []
    func add(_ renew: Set<String>, _ forget: Set<String>) { lock.withLock { list.append((renew, forget)) } }
    var all: [(renew: Set<String>, forget: Set<String>)] { lock.withLock { list } }
}

/// A gog that knows a list of Gmail accounts and adds one on `auth add` (or plays the given ending).
private final class FakeGog: CommandStreaming, @unchecked Sendable {
    enum Ending { case adds, waitForCancel, fails(String) }
    private let lock = NSLock()
    private var known: [String]
    private var log: [[String]] = []
    var ending: Ending = .adds
    var printed = "Opening browser for authorization...\nIf the browser doesn't open, visit this URL:\nhttps://accounts.google.com/o/oauth2/auth?client_id=made-up\n"

    init(_ known: [String]) { self.known = known }
    var calls: [[String]] { lock.withLock { log } }
    var accounts: [MailAccount] {
        lock.withLock { known.enumerated().map { MailAccount(email: $1, kind: .gmail, label: $0 == 0 ? "Personal" : "Gmail \($0 + 1)", colorIndex: $0) } }
    }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { log.append(arguments) }
        return ShellResult(status: 0, stdout: "default\n", stderr: "")
    }

    func stream(_ executable: String, _ arguments: [String], timeout: TimeInterval, output: @escaping @Sendable (String) -> Void) async throws -> ShellResult {
        lock.withLock { log.append(arguments) }
        output(printed)
        switch ending {
        case .adds:
            lock.withLock { known.append(arguments[2]) }
            return ShellResult(status: 0, stdout: "", stderr: printed)
        case .waitForCancel:
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            throw CancellationError()
        case .fails(let text):
            return ShellResult(status: 1, stdout: "", stderr: text)
        }
    }
}

/// Microsoft's answers, from canned routes in order; the last repeats.
private final class FakeMicrosoft: HTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [(match: String, responses: [HTTPResponse], used: Int)] = []
    private var log: [String] = []
    func on(_ match: String, _ responses: HTTPResponse...) { lock.withLock { routes.append((match, responses, 0)) } }
    var paths: [String] { lock.withLock { log } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock {
            let url = request.url.absoluteString.removingPercentEncoding ?? request.url.absoluteString
            log.append(url)
            guard let index = routes.firstIndex(where: { url.contains($0.match) }) else { return HTTPResponse(status: 599, json: "{}") }
            let response = routes[index].responses[min(routes[index].used, routes[index].responses.count - 1)]
            routes[index].used += 1
            return response
        }
    }
}

private let deviceCode = HTTPResponse(status: 200, json: #"{"device_code":"DEV-1","user_code":"QWERTY123","verification_uri":"https://microsoft.com/devicelogin","expires_in":900,"interval":5}"#)
private let pending = HTTPResponse(status: 400, json: #"{"error":"authorization_pending","error_codes":[70016]}"#)
private let tokens = HTTPResponse(status: 200, json: #"{"access_token":"AT-made-up","refresh_token":"RT-made-up","expires_in":3600}"#)
private let me = HTTPResponse(status: 200, json: #"{"mail":"kim@uni.example.edu","userPrincipalName":"kim@uni.example.edu"}"#)
private let clientID = "0a1b2c3d-1111-2222-3333-444455556666"

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { current } }
    func sleep(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

/// Fake Google HTTP + loopback callback for native "Continue with Google" tests.
private final class FakeGoogleHTTP: GoogleHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [(match: String, response: GoogleHTTPResponse)] = []
    private var log: [String] = []
    func on(_ match: String, _ response: GoogleHTTPResponse) { lock.withLock { routes.append((match, response)) } }
    var paths: [String] { lock.withLock { log } }

    func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse {
        lock.withLock {
            log.append(request.url.absoluteString)
            return routes.first(where: { request.url.absoluteString.contains($0.match) })?.response ?? GoogleHTTPResponse(status: 599, json: "{}")
        }
    }
}

private final class FakeGoogleCallback: GoogleCallbackSession, @unchecked Sendable {
    enum Mode: Sendable { case succeed(code: String), decline, waitForCancel }
    let mode: Mode
    var redirectURI: String { "http://127.0.0.1:51234/callback" }
    init(_ mode: Mode = .succeed(code: "AUTH-CODE-1")) { self.mode = mode }
    func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback {
        switch mode {
        case .succeed(let code):
            return GoogleOAuthCallback(code: code, state: expectedState)
        case .decline:
            return GoogleOAuthCallback(state: expectedState, error: "access_denied")
        case .waitForCancel:
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            throw CancellationError()
        }
    }
    func cancel() {}
}

@MainActor
private func window(home: URL, gog: FakeGog = FakeGog([alex.email, studio.email]), tokens: TokenStore = InMemoryTokenStore(),
                    microsoft: FakeMicrosoft = FakeMicrosoft(),
                    googleAuth: GoogleAuth? = nil,
                    googleStore: GoogleTokenStore = InMemoryGoogleTokenStore(),
                    googleCallback: FakeGoogleCallback.Mode = .succeed(code: "AUTH-CODE-1"),
                    openedURLs: @escaping @MainActor (URL) -> Void = { _ in },
                    waiting: Set<String> = [], changes: Changes = Changes(),
                    health: @escaping @MainActor (MailAccount) -> AccountHealth = { _ in .working }) -> MailAccountsModel {
    let clock = Clock()
    let resolvedGoogle: GoogleAuth
    if let googleAuth {
        resolvedGoogle = googleAuth
    } else {
        let http = FakeGoogleHTTP()
        http.on("/token", GoogleHTTPResponse(status: 200, json: #"{"access_token":"G-AT","refresh_token":"G-RT","expires_in":3600}"#))
        http.on("/userinfo", GoogleHTTPResponse(status: 200, json: #"{"email":"sam@example.com"}"#))
        http.on("/revoke", GoogleHTTPResponse(status: 200, json: "{}"))
        resolvedGoogle = GoogleAuth(
            client: GoogleOAuthClient(clientID: "1234567890-test.apps.googleusercontent.com", clientSecret: "test-secret"),
            http: http,
            store: googleStore,
            callbackFactory: { FakeGoogleCallback(googleCallback) }
        )
    }
    let services = AccountServices(
        listAccounts: {
            var combined = GmailAccounts.nativeAccounts(home: home)
            var seen = Set(combined.map(\.id))
            for account in gog.accounts where seen.insert(account.id).inserted { combined.append(account) }
            return MailAccounts.listed(gmail: combined, home: home)
        },
        tokens: tokens, googleAuth: resolvedGoogle,
        makeAuth: { OutlookAuth(clientID: $0, tenant: $1, http: microsoft, store: tokens, now: { clock.now }, sleep: { clock.sleep($0); try await Task.sleep(for: .milliseconds(10)) }) },
        changed: { changes.add($0, $1) }, health: health, isWaitingToSend: { waiting.contains($0) }, open: openedURLs)
    return MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), tester: { _, _ in }, services: services)
}

@MainActor
private func settle(_ until: @MainActor () -> Bool) async {
    for _ in 0..<400 where !until() { try? await Task.sleep(for: .milliseconds(5)) }
}

private func writeOutlook(_ home: URL, accounts: [OutlookSettings.Account] = [], client: String = clientID) throws {
    try OutlookAccounts.save(OutlookSettings(clientID: client, tenant: "organizations", accounts: accounts), home: home)
}

@MainActor @Suite struct AccountsListTests {
    @Test func everyKindIsListedWithItsLabelAndState() async throws {
        let home = tempHome()
        try writeOutlook(home, accounts: [.init(email: "kim@uni.example.edu", label: "Uni")])
        try IMAPAccounts.upsert(IMAPAccountSettings(email: "alex@icloud.example.com", label: "iCloud",
                                                    imap: ServerSettings(host: "imap.example.com", port: 993, security: .tls, username: "alex"),
                                                    smtp: ServerSettings(host: "smtp.example.com", port: 465, security: .tls, username: "alex")), home: home)
        let model = window(home: home, health: { $0.kind == .outlook ? .problem("Outlook is signed out for kim@uni.example.edu. Sign in again.") : .working })
        await model.refreshList()
        #expect(model.listed.map(\.account.email) == [alex.email, studio.email, "kim@uni.example.edu", "alex@icloud.example.com"])
        #expect(model.listed.map(\.account.kind) == [.gmail, .gmail, .outlook, .imap])
        #expect(model.listed.map(\.account.label) == ["Personal", "Gmail 2", "Uni", "iCloud"])
        // No two accounts share a dot unless told to.
        #expect(Set(model.listed.map(\.account.colorIndex)).count == 4)
        #expect(model.health(model.listed[2]) == .problem("Outlook is signed out for kim@uni.example.edu. Sign in again."))
        #expect(model.health(model.listed[0]) == .working)
    }

    @Test func renameAndColourAreSavedForEachKindAndReachTheApp() async throws {
        let home = tempHome()
        try writeOutlook(home, accounts: [.init(email: "kim@uni.example.edu", label: "Outlook")])
        let changes = Changes()
        let model = window(home: home, changes: changes)
        await model.refreshList()
        model.rename(studio, to: "  Freelance ")
        model.recolor(studio, to: 6)
        let uni = try #require(model.listed.first { $0.account.kind == .outlook }?.account)
        model.rename(uni, to: "Uni")
        await settle { changes.all.count == 3 }
        await settle { model.listed.first { $0.account.kind == .outlook }?.account.label == "Uni" }
        await model.refreshList()
        let gmail = try #require(model.listed.first { $0.account.id == studio.id }?.account)
        #expect(gmail.label == "Freelance" && gmail.colorIndex == 6)
        #expect(model.listed.first { $0.account.kind == .outlook }?.account.label == "Uni")
        #expect(changes.all.allSatisfy { $0.renew.isEmpty && $0.forget.isEmpty })
        // A blank name keeps the old one.
        model.rename(gmail, to: "  ")
        #expect(MailAccounts.gmailOverrides(home: home)[studio.id]?.label == "Freelance")
    }

    @Test func removingGmailHidesItAndSaysHowToSignItOutOfGog() async throws {
        let home = tempHome()
        let changes = Changes()
        let gog = FakeGog([alex.email, studio.email])
        let model = window(home: home, gog: gog, changes: changes)
        await model.refreshList()
        model.askToRemove(studio)
        #expect(model.confirmingRemoval == studio.id)
        model.remove(studio)
        await settle { model.listed.first { $0.account.id == studio.id }?.hidden == true }
        #expect(changes.all.last?.forget == [studio.id])
        #expect(model.listed.first { $0.account.id == studio.id }?.hidden == true)
        #expect(model.removalNote?.command == "gog auth remove 'studio@example.com'")
        // Nothing was run against gog to remove it: only the hidden mark.
        #expect(!gog.calls.contains { $0.contains("remove") })
        // Hidden accounts are not read; the calendar and inbox use the same list.
        #expect(MailAccounts.listed(gmail: gog.accounts, home: home).filter { !$0.hidden }.map(\.account.id) == [alex.id])

        model.showAgain(studio)
        await settle { model.listed.allSatisfy { !$0.hidden } }
        #expect(changes.all.last?.renew == [studio.id])
        #expect(model.listed.allSatisfy { !$0.hidden })
    }

    @Test func removingOutlookForgetsItsTokensAndItsEntry() async throws {
        let home = tempHome()
        try writeOutlook(home, accounts: [.init(email: "kim@uni.example.edu", label: "Uni")])
        let tokens = InMemoryTokenStore(["kim@uni.example.edu": "RT-made-up"])
        let changes = Changes()
        let model = window(home: home, tokens: tokens, changes: changes)
        await model.refreshList()
        let uni = try #require(model.listed.first { $0.account.kind == .outlook }?.account)
        model.remove(uni)
        await settle { !changes.all.isEmpty }
        #expect(try tokens.refreshToken(for: "kim@uni.example.edu") == nil)
        #expect(OutlookAccounts.configured(home: home).isEmpty)
        // The app registration stays for the next sign-in.
        #expect(try OutlookAccounts.load(home: home)?.clientID == clientID)
        #expect(changes.all.last?.forget == [uni.id])
    }

    @Test func anAccountWithMailWaitingToGoIsNotRemoved() async throws {
        let home = tempHome()
        let changes = Changes()
        let model = window(home: home, waiting: [studio.id], changes: changes)
        await model.refreshList()
        model.remove(studio)
        #expect(model.statusIsProblem && model.status?.contains("still waiting to go") == true)
        #expect(MailAccounts.gmailOverrides(home: home)[studio.id] == nil)
        #expect(changes.all.isEmpty)
    }
}

@MainActor @Suite struct AddGmailTests {
    @Test func continueWithGoogleConnectsAccountWithoutTypingEmailOrUsingGog() async throws {
        let home = tempHome()
        let gog = FakeGog([alex.email])
        let googleStore = InMemoryGoogleTokenStore()
        let changes = Changes()
        var opened: [URL] = []
        let model = window(home: home, gog: gog, googleStore: googleStore, openedURLs: { opened.append($0) }, changes: changes)
        await model.refreshList()
        let add = model.gmailAdd
        await add.check()
        #expect(add.state == .ready)
        #expect(add.canConnect)
        add.continueWithGoogle()
        await settle { if case .added = add.state { true } else { false } }
        #expect(add.state == .added("sam@example.com"))
        #expect(opened.first?.host == "accounts.google.com")
        #expect(try googleStore.refreshToken(for: "sam@example.com") == "G-RT")
        #expect(changes.all.last?.renew == ["sam@example.com"])
        #expect(GmailAccounts.nativeAccounts(home: home).map(\.email) == ["sam@example.com"])
        #expect(model.listed.contains { $0.account.id == "sam@example.com" })
    }

    @Test func whileWaitingItOpensGoogleAndCanBeCancelled() async throws {
        let model = window(home: tempHome(), gog: FakeGog([]), googleCallback: .waitForCancel)
        let add = model.gmailAdd
        await add.check()
        add.continueWithGoogle()
        await settle { if case .waiting(let page) = add.state { page != nil } else { false } }
        guard case .waiting(let page) = add.state else { Issue.record("expected waiting state"); return }
        #expect(page?.host == "accounts.google.com")
        #expect(add.isRunning && !add.canConnect)
        add.cancel()
        await settle { !add.isRunning }
        #expect(add.state == .failed("Stopped. Nothing was added."))
    }

    @Test func removingNativeGmailForgetsItsTokensAndRemovesEntry() async throws {
        let home = tempHome()
        try GmailAccounts.addNative("sam@example.com", home: home)
        let googleStore = InMemoryGoogleTokenStore(["sam@example.com": "G-RT"])
        let changes = Changes()
        let model = window(home: home, gog: FakeGog([]), googleStore: googleStore, changes: changes)
        await model.refreshList()
        let sam = try #require(model.listed.first { $0.account.id == "sam@example.com" }?.account)
        #expect(model.isNativeGmail(sam))
        model.remove(sam)
        await settle { !changes.all.isEmpty }
        #expect(try googleStore.refreshToken(for: "sam@example.com") == nil)
        #expect(GmailAccounts.nativeAccounts(home: home).isEmpty)
        #expect(model.removalNote?.command == nil)
        #expect(changes.all.last?.forget == ["sam@example.com"])
    }

    @Test func withoutOAuthClientConfigItOffersJSONImport() async throws {
        let home = tempHome()
        let missing = MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), tester: { _, _ in })
        await missing.gmailAdd.check()
        #expect(missing.gmailAdd.state == .needsClientConfig)
        #expect(!missing.gmailAdd.canConnect)

        // Importing a valid Google Desktop OAuth JSON makes it immediately ready.
        let jsonFile = home.appendingPathComponent("client_secret.json")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(#"{"installed":{"client_id":"999-test.apps.googleusercontent.com","client_secret":"sec"}}"#.utf8).write(to: jsonFile)
        missing.gmailAdd.importClientJSON(from: jsonFile)
        #expect(missing.gmailAdd.state == .ready)
        #expect(GoogleOAuthConfig.resolve(home: home, environment: [:], infoDictionary: nil, checkGogFallback: false)?.clientID == "999-test.apps.googleusercontent.com")
    }

    @Test func declinedGoogleSignInIsReportedPlainly() async throws {
        let model = window(home: tempHome(), gog: FakeGog([]), googleCallback: .decline)
        await model.gmailAdd.check()
        model.gmailAdd.continueWithGoogle()
        await settle { !model.gmailAdd.isRunning }
        #expect(model.gmailAdd.state == .failed(GoogleAuthError.declined.localizedDescription))
    }

    @Test func invalidWebOAuthJSONImportKeepsPickerVisibleWithInlineError() async throws {
        let home = tempHome()
        let missing = MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), tester: { _, _ in })
        await missing.gmailAdd.check()
        #expect(missing.gmailAdd.state == .needsClientConfig)

        let webFile = home.appendingPathComponent("web_client.json")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(#"{"web":{"client_id":"999-web.apps.googleusercontent.com","client_secret":"sec"}}"#.utf8).write(to: webFile)
        missing.gmailAdd.importClientJSON(from: webFile)
        #expect(missing.gmailAdd.state == .needsClientConfig)
        #expect(missing.gmailAdd.configError?.contains("Desktop app") == true)
    }

    @Test func cancelDuringGoogleSignInNeverDeadlocksOrOpensBrowserLate() async throws {
        let home = tempHome()
        var opened: [URL] = []
        var refocused = 0
        final class DelayedFailCallback: GoogleCallbackSession, @unchecked Sendable {
            let redirectURI = "http://127.0.0.1:49991/callback"
            func waitForCallback(expectedState: String) async throws -> GoogleOAuthCallback {
                try await Task.sleep(nanoseconds: 500_000_000)
                return GoogleOAuthCallback(code: "LATE", state: expectedState)
            }
            func cancel() {}
        }
        let auth = GoogleAuth(
            client: GoogleOAuthClient(clientID: "123456-test.apps.googleusercontent.com", clientSecret: "sec"),
            http: FakeGoogleHTTP(),
            store: InMemoryGoogleTokenStore(),
            callbackFactory: { DelayedFailCallback() }
        )
        let add = AddGmailModel(
            googleAuth: auth,
            home: home,
            open: { opened.append($0) },
            refocus: { refocused += 1 }
        )
        await add.check()
        #expect(add.state == .ready)
        add.continueWithGoogle()
        add.cancel()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(!add.isRunning)
        #expect(add.canConnect)
        #expect(opened.isEmpty)
        #expect(refocused == 0)
    }
}

@MainActor @Suite struct AddOutlookTests {
    @Test func withNoClientIDItSaysSoAndTakesOne() async throws {
        let home = tempHome()
        let model = window(home: home)
        let outlook = model.outlookAdd
        #expect(!outlook.hasClientID && outlook.editingRegistration)
        #expect(!outlook.canStart)
        outlook.clientID = "not-a-guid"
        #expect(outlook.clientIDLooksWrong && !outlook.canStart)
        outlook.clientID = clientID
        outlook.tenant = .domain
        outlook.domain = "uni.example.edu/../evil"
        #expect(!outlook.canStart)
        outlook.domain = "uni.example.edu"
        #expect(outlook.canStart)
    }

    @Test func theCodeShowsThenTheMailboxIsAddedAndRead() async throws {
        let home = tempHome()
        let microsoft = FakeMicrosoft()
        microsoft.on("/devicecode", deviceCode)
        microsoft.on("/token", pending, pending, tokens)
        microsoft.on("/me", me)
        let tokenStore = InMemoryTokenStore()
        let changes = Changes()
        let model = window(home: home, tokens: tokenStore, microsoft: microsoft, changes: changes)
        let outlook = model.outlookAdd
        outlook.clientID = clientID
        outlook.tenant = .common
        outlook.label = "Uni"
        outlook.start()
        await settle { if case .added = outlook.state { true } else { false } }
        #expect(outlook.state == .added("kim@uni.example.edu"))
        #expect(microsoft.paths.first?.contains("login.microsoftonline.com/common/oauth2/v2.0/devicecode") == true)
        #expect(microsoft.paths.filter { $0.contains("/token") }.count == 3)
        let saved = try #require(try OutlookAccounts.load(home: home))
        #expect(saved.clientID == clientID && saved.tenant == "common")
        #expect(saved.accounts.map(\.email) == ["kim@uni.example.edu"] && saved.accounts.first?.label == "Uni")
        #expect(try tokenStore.refreshToken(for: "kim@uni.example.edu") == "RT-made-up")
        #expect(changes.all.last?.renew == ["kim@uni.example.edu"])
        // The token never reaches accounts.json.
        #expect(!(try String(contentsOf: OutlookAccounts.file(home: home), encoding: .utf8)).contains("RT-made-up"))
    }

    @Test func whileTheCodeShowsItCanBeCancelled() async throws {
        let home = tempHome()
        try writeOutlook(home)
        let microsoft = FakeMicrosoft()
        microsoft.on("/devicecode", deviceCode)
        microsoft.on("/token", pending)
        let model = window(home: home, microsoft: microsoft)
        let outlook = model.outlookAdd
        #expect(outlook.hasClientID && !outlook.editingRegistration)
        outlook.start()
        await settle { if case .waiting = outlook.state { true } else { false } }
        guard case .waiting(let code, let link, _) = outlook.state else { Issue.record("no code shown"); return }
        #expect(code == "QWERTY123" && link.absoluteString == "https://microsoft.com/devicelogin")
        outlook.cancel()
        await settle { !outlook.isRunning }
        #expect(outlook.state == .failed("Stopped. Nothing was added."))
        #expect(OutlookAccounts.configured(home: home).isEmpty)
    }

    @Test(arguments: [
        (#"{"error":"invalid_grant","error_description":"AADSTS65001: The user or administrator has not consented.","error_codes":[65001]}"#, "IT has blocked outside mail apps"),
        (#"{"error":"invalid_grant","error_description":"AADSTS53003: Access has been blocked by Conditional Access policies.","error_codes":[53003]}"#, "sign-in rules blocked"),
        (#"{"error":"authorization_declined","error_description":"AADSTS70000: declined"}"#, "turned down at Microsoft"),
        (#"{"error":"expired_token","error_description":"AADSTS70019: Verification code expired."}"#, "ran out before it was entered"),
    ])
    func microsoftsRefusalsAreSaidPlainly(_ body: String, _ words: String) async throws {
        let home = tempHome()
        try writeOutlook(home)
        let microsoft = FakeMicrosoft()
        microsoft.on("/devicecode", deviceCode)
        microsoft.on("/token", pending, HTTPResponse(status: 400, json: body))
        let model = window(home: home, microsoft: microsoft)
        model.outlookAdd.start()
        await settle { if case .failed = model.outlookAdd.state { true } else { false } }
        guard case .failed(let said) = model.outlookAdd.state else { Issue.record("no failure"); return }
        #expect(said.contains(words))
        #expect(OutlookAccounts.configured(home: home).isEmpty)
    }

    @Test func onlyMicrosoftsOwnPageIsOpened() {
        #expect(AddOutlookModel.safeLink(URL(string: "https://microsoft.com/devicelogin")!).host == "microsoft.com")
        #expect(AddOutlookModel.safeLink(URL(string: "https://login.microsoftonline.com/common/oauth2/deviceauth")!).host == "login.microsoftonline.com")
        #expect(AddOutlookModel.safeLink(URL(string: "https://microsoft.com.evil.example/devicelogin")!).absoluteString == "https://microsoft.com/devicelogin")
        #expect(AddOutlookModel.safeLink(URL(string: "http://microsoft.com/devicelogin")!).absoluteString == "https://microsoft.com/devicelogin")
    }
}

@MainActor @Suite struct AccountFilterAndFromTests {
    private func model(defaults: UserDefaults? = nil) async -> (AppModel, SampleMailService) {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, clock: { snapshotNow }, defaults: defaults)
        model.apply(sample.current)
        await model.loadAccounts()
        return (model, sample)
    }

    @Test func theListNarrowsToOneAccountAndBack() async {
        let (model, _) = await model()
        #expect(model.offersAccountFilter)
        let everything = model.groups.navigable(bulkOpen: true)
        #expect(Set(everything.map(\.account.id)).count == 3)
        model.accountFilter = SampleMailService.northfield.id
        let uni = model.groups.navigable(bulkOpen: true)
        #expect(!uni.isEmpty && uni.allSatisfy { $0.account.id == SampleMailService.northfield.id })
        // Unread narrows the same way.
        model.filter = .unread
        #expect(model.groups.navigable(bulkOpen: true).allSatisfy { $0.account.id == SampleMailService.northfield.id })
        model.accountFilter = nil
        model.filter = .all
        #expect(model.groups.navigable(bulkOpen: true).count == everything.count)
    }

    @Test func theFilterIsRememberedAndAStateSavedBeforeItStillLoads() async throws {
        let defaults = try #require(UserDefaults(suiteName: "woozy-account-filter-\(UUID().uuidString)"))
        let (first, _) = await model(defaults: defaults)
        first.accountFilter = SampleMailService.personal.id
        let (second, _) = await model(defaults: defaults)
        second.restoreState()
        #expect(second.accountFilter == SampleMailService.personal.id)

        // A state saved by the version before: no "account" key.
        let old = #"{"mode":"mail","filter":"Unread","bulkOpen":false,"span":"week","periodStart":0,"savedAt":0}"#
        defaults.set(Data(old.utf8), forKey: AppState.key)
        let loaded = try #require(AppState.load(from: defaults))
        #expect(loaded.filter == "Unread" && loaded.account == nil)
    }

    @Test func aGoneOrOnlyAccountShowsEverything() async {
        let (model, _) = await model()
        model.accountFilter = "gone@example.com"
        #expect(model.shownAccountFilter == nil)
        #expect(model.groups.navigable(bulkOpen: true).count > 0)
        await model.reloadAccounts()
        #expect(model.accountFilter == nil)
        model.accountFilter = SampleMailService.personal.id
        model.accounts = [SampleMailService.personal]
        #expect(!model.offersAccountFilter && model.shownAccountFilter == nil)
    }

    @Test func aNewEmailStartsFromTheAccountLastSentFrom() async throws {
        let defaults = try #require(UserDefaults(suiteName: "woozy-last-from-\(UUID().uuidString)"))
        let (model, _) = await model()
        let compose = model.compose
        compose.lastAccountDefaults = defaults
        compose.open()
        await settle { !compose.accounts.isEmpty }
        // Nothing sent yet: the first Gmail.
        #expect(compose.accountID == SampleMailService.freelance.id)
        compose.accountID = SampleMailService.northfield.id
        compose.to = "maren@example.com"
        compose.subject = "Hello"
        compose.body = "Hi Maren"
        await compose.send()
        await settle { !compose.sending }
        #expect(defaults.string(forKey: ComposeModel.lastAccountKey) == SampleMailService.northfield.id)

        let (later, _) = await self.model()
        later.compose.lastAccountDefaults = defaults
        later.compose.accountsChanged(later.accounts)
        #expect(later.compose.accountID == SampleMailService.northfield.id)
        // The picked account going away falls back to one that is there.
        later.compose.accountsChanged([SampleMailService.personal])
        #expect(later.compose.accountID == SampleMailService.personal.id)
    }

    @Test func anEmailBeingWrittenIsNeverMovedToAnotherAccountByItself() async {
        let (model, _) = await model()
        let compose = model.compose
        compose.accountsChanged(model.accounts)
        compose.accountID = SampleMailService.northfield.id
        compose.to = "maren@example.com"
        compose.subject = "Hello"
        compose.body = "Hi Maren"
        // Its account is removed while the words are on screen: no other account is picked for it, and Send waits.
        compose.accountsChanged([SampleMailService.personal])
        #expect(compose.accountID.isEmpty)
        #expect(compose.blocker == "No account to send from.")
        // An empty pane has nothing to protect, so it takes an account that is there.
        compose.to = ""; compose.subject = ""; compose.body = ""
        compose.accountID = SampleMailService.northfield.id
        compose.accountsChanged([SampleMailService.personal])
        #expect(compose.accountID == SampleMailService.personal.id)
    }

    @Test func anAccountCannotBeRemovedWhileItsReplyIsOnItsWay() async throws {
        let (model, sample) = await model()
        sample.sendDelay = .milliseconds(400)
        model.sendHold = .milliseconds(20)
        let row = try #require(model.snapshot.rows.first { $0.account.id == SampleMailService.northfield.id })
        model.open(row.id)
        model.startDraft()
        model.draft.text = "Hi,\n\nYes.\n\nCheers,\nAlex C"
        await model.sendReply()
        #expect(model.isWaitingToSend(from: SampleMailService.northfield.id), "held for Undo")
        // Past the Undo time and not yet delivered: still not removable.
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.isWaitingToSend(from: SampleMailService.northfield.id), "with the provider")
        #expect(!model.isWaitingToSend(from: SampleMailService.personal.id))
        await settle { !model.isWaitingToSend(from: SampleMailService.northfield.id) }
        #expect(!model.isWaitingToSend(from: SampleMailService.northfield.id))
    }

    @Test func aClientIDOrTenantEndingInANewLineIsRefused() {
        #expect(OutlookAccounts.isClientID("0a1b2c3d-1111-2222-3333-444455556666"))
        #expect(!OutlookAccounts.isClientID("0a1b2c3d-1111-2222-3333-444455556666\n"))
        #expect(OutlookAccounts.isTenant("organizations"))
        #expect(!OutlookAccounts.isTenant("organizations\n"))
        #expect(!OutlookAccounts.isTenant("common/../evil"))
    }

    @Test func aForwardGoesFromTheAccountTheEmailCameTo() async throws {
        let (model, _) = await model()
        let row = try #require(model.snapshot.rows.first { $0.account.id == SampleMailService.northfield.id })
        let message = try #require(row.thread.messages.last)
        model.compose.startForward(threadKey: row.id, thread: row.thread, message: message)
        await settle { !model.compose.accounts.isEmpty }
        #expect(model.compose.accountID == SampleMailService.northfield.id)
    }
}

/// The smallest provider and engine the live service needs, for the reload test.
private actor StubProvider: MailProvider {
    nonisolated let account: MailAccount
    init(_ account: MailAccount) { self.account = account }
    func fetchInbox(limit: Int) async throws -> [MailThread] {
        [MailThread(id: "t1", accountID: account.id, subject: "Hello",
                    messages: [MailMessage(id: "m1", threadID: "t1", from: MailAddress(name: "Maren", email: "maren@example.com"), subject: "Hello",
                                           date: snapshotNow, bodyText: "Hi")])]
    }
    func fetchThread(id: String) async throws -> MailThread { throw MailError("none") }
    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String { throw MailError("no") }
    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String { throw MailError("no") }
    func archive(threadID: String) async throws {}
    func unarchive(threadID: String) async throws {}
    func markRead(threadID: String) async throws {}
    func markUnread(threadID: String) async throws {}
    func setStarred(threadID: String, _ on: Bool) async throws {}
    func search(_ query: String, limit: Int) async throws -> [MailThread] { [] }
    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL { throw MailError("no") }
}

private struct StubEngine: BriefEngine {
    func status() async -> EngineStatus { .missing }
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief { throw MailError("no") }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String { "" }
    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String { draft }
}

private struct StubTodo: TodoBridge {
    func isAvailable() async -> Bool { false }
    func addTask(_ task: NewTask) async throws -> CreatedTask { throw MailError("no") }
    func completeTask(id: Int) async throws {}
    func projects() async -> [String] { [] }
    func undoChange(id: String) async throws {}
}

private final class Discovered: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [MailAccount] = []
    private var given: [[MailAccount]] = []
    func set(_ accounts: [MailAccount]) { lock.withLock { list = accounts } }
    func next(_ fallback: [MailAccount]) -> [MailAccount] { lock.withLock { given.append(fallback); return list } }
    var fallbacks: [[MailAccount]] { lock.withLock { given } }
}

@Suite struct LaunchingReloadTests {
    @Test func theFirstAccountAddedClearsTheWelcomeWithoutARelaunch() async throws {
        let found = Discovered()
        let store = tempHome().appendingPathComponent("mail.db")
        let service = LaunchingMailService(home: tempHome(), discover: { found.next($0) },
                                           makeProviders: { $0.map { StubProvider($0) } },
                                           build: { LiveMailService(providers: $0, engine: StubEngine(), todo: StubTodo(), storePath: store, pollInterval: 3600) })
        var snapshots = service.snapshots().makeAsyncIterator()
        let first = try #require(await snapshots.next())
        #expect(first.accountErrors[LaunchingMailService.noAccountsKey] != nil)

        found.set([alex])
        await service.reloadAccounts(renewing: [alex.id], forgetting: [])
        #expect(await service.accounts().map(\.id) == [alex.id])
        var latest = first
        for _ in 0..<20 {
            guard let next = await snapshots.next() else { break }
            latest = next
            if latest.accountErrors[LaunchingMailService.noAccountsKey] == nil && !latest.rows.isEmpty { break }
        }
        #expect(latest.accountErrors[LaunchingMailService.noAccountsKey] == nil)
        #expect(latest.rows.map(\.account.id) == [alex.id])
        // The reload handed discovery the accounts it already had, for when gog can't be asked.
        #expect(found.fallbacks.last == [])

        found.set([alex, studio])
        await service.reloadAccounts(renewing: [], forgetting: [])
        #expect(found.fallbacks.last == [alex])
        #expect(await service.accounts().count == 2)
    }
}

@Suite struct CalendarAccountsTests {
    @Test func theCalendarColumnReadsEveryShownGmailAccount() throws {
        let uni = MailAccount(email: "kim@uni.example.edu", kind: .outlook, label: "Uni")
        let source = try #require(calendarSource(for: [alex, uni, studio]) as? AccountsCalendarSource)
        #expect(source.accounts == [alex.email, studio.email])
        #expect(calendarSource(for: [uni]) == nil)
    }

    @Test func hidingKeepsEveryOtherKeyInAccountsJSON() throws {
        let home = tempHome()
        try writeOutlook(home, accounts: [.init(email: "kim@uni.example.edu", label: "Uni")])
        try MailAccounts.setGmail(studio.email, label: "Freelance", home: home)
        try MailAccounts.setGmail(studio.email, hidden: true, home: home)
        #expect(try OutlookAccounts.load(home: home)?.accounts.map(\.email) == ["kim@uni.example.edu"])
        #expect(MailAccounts.gmailOverrides(home: home)[studio.id] == .init(label: "Freelance", colorIndex: nil, hidden: true))
        try MailAccounts.setGmail(studio.email, hidden: false, home: home)
        #expect(MailAccounts.gmailOverrides(home: home)[studio.id]?.hidden == false)
    }
}
