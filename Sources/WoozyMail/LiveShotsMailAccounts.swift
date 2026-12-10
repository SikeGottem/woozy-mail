// The --liveshot pictures of the Mail Accounts window, in Classic, Graphite and Noir, on made-up accounts in a temporary home with a stand-in gog and stand-in Microsoft (nothing is run or sent): the list, Gmail being added, Outlook showing its code, Outlook with no client id, and the IMAP form.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailOutlook

/// The made-up gog of the pictures: a Google key set, and an add that prints its link and waits.
private struct PictureGog: CommandStreaming {
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        ShellResult(status: 0, stdout: "default\tDesktop app\n", stderr: "")
    }

    func stream(_ executable: String, _ arguments: [String], timeout: TimeInterval, output: @escaping @Sendable (String) -> Void) async throws -> ShellResult {
        output("Opening browser for authorization...\nIf the browser doesn't open, visit this URL:\nhttps://accounts.google.com/o/oauth2/auth?client_id=made-up\n")
        while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        throw CancellationError()
    }
}

/// The made-up Microsoft of the pictures: a code, then "still waiting" for as long as it is asked.
private struct PictureMicrosoft: HTTPSending {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if request.url.path.hasSuffix("/devicecode") {
            return HTTPResponse(status: 200, json: #"{"device_code":"made-up","user_code":"HT7K2QPM","verification_uri":"https://microsoft.com/devicelogin","expires_in":900,"interval":5}"#)
        }
        return HTTPResponse(status: 400, json: #"{"error":"authorization_pending","error_codes":[70016]}"#)
    }
}

@MainActor
func liveShotMailAccounts(to directory: URL, only: String?) async -> Int {
    enum Stage: String, CaseIterable { case list, signature, addGmail = "add-gmail", outlookCode = "add-outlook-code", outlookNoClient = "outlook-no-client", imap }
    var written = 0
    for (theme, darkWindow) in [("classic", false), ("graphite", true), ("noir", false), ("noir", true)] {
        for stage in Stage.allCases {
            let suffix = darkWindow && !Theme.named(theme).alwaysDark ? "-dark" : ""
            let name = (stage == .imap ? "mail-accounts-\(theme)" : "accounts-\(stage.rawValue)-\(theme)") + suffix
            guard stageCaseMatches(name, only) else { continue }
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-liveshot-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: home) }
            // The sample inbox's accounts: two Gmail through gog, one Outlook (with a client id unless this picture is about its absence).
            let gmail = [MailAccount(email: "studio@woozy.example", kind: .gmail, label: "Freelance", colorIndex: 0),
                         MailAccount(email: "alex@woozy.example", kind: .gmail, label: "Personal", colorIndex: 2)]
            let clientID = stage == .outlookNoClient ? "" : "0a1b2c3d-1111-2222-3333-444455556666"
            try? OutlookAccounts.save(OutlookSettings(clientID: clientID, tenant: "organizations",
                                                      accounts: stage == .outlookNoClient ? [] : [.init(email: "student@northfield.example", label: "Northfield", colorIndex: 1)]),
                                      home: home)
            if stage == .imap {
                try? IMAPAccounts.upsert(IMAPAccountSettings(email: "alex@mail.example.com", label: "Studio",
                                                             imap: ServerSettings(host: "imap.mail.example.com", port: 993, security: .tls, username: "alex@mail.example.com"),
                                                             smtp: ServerSettings(host: "smtp.mail.example.com", port: 465, security: .tls, username: "alex@mail.example.com")),
                                         home: home)
            }
            // The signature picture: the first account has one written, the others show the empty box.
            if stage == .signature {
                try? SignatureStore(home: home).set("Alex Chen\nDesigner, Example Studio\nstudio@woozy.example", for: gmail[0].id)
            }
            let services = AccountServices(
                listAccounts: { MailAccounts.listed(gmail: gmail, home: home) }, tokens: InMemoryTokenStore(),
                gmail: GmailSignIn(runner: PictureGog(), gogPath: "/opt/homebrew/bin/gog"),
                makeAuth: { OutlookAuth(clientID: $0, tenant: $1, http: PictureMicrosoft(), store: InMemoryTokenStore()) },
                changed: { _, _ in }, health: { _ in .working }, isWaitingToSend: { _ in false }, open: { _ in })
            let model = MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), tester: { _, _ in }, services: services)
            await model.refreshList()
            switch stage {
            case .list, .signature:
                model.adding = .gmail
            case .addGmail:
                model.adding = .gmail
                await model.gmailAdd.check()
                model.gmailAdd.address = "kim.chen@example.com"
                model.gmailAdd.add()
            case .outlookCode:
                model.adding = .outlook
                model.outlookAdd.label = "Uni"
                model.outlookAdd.start()
            case .outlookNoClient:
                model.adding = .outlook
                model.outlookAdd.label = "Uni"
            case .imap:
                model.adding = .other
                // One being added on a domain the table doesn't know, so the guess note shows.
                model.email = "kim@studio.example.com"
                model.password = "made-up"
            }
            let size = NSSize(width: 600, height: stage == .imap ? 1060 : 900)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let dark = darkWindow || Theme.named(theme).alwaysDark
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: MailAccountsView(model: model).inked().environment(\.theme, theme))
            window.setContentSize(size)
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
            window.ignoresMouseEvents = true
            window.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(1100))
            let url = directory.appendingPathComponent("\(name).png")
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", url.path]
            try? capture.run()
            capture.waitUntilExit()
            model.gmailAdd.cancel()
            model.outlookAdd.cancel()
            window.close()
            if FileManager.default.fileExists(atPath: url.path) { written += 1 }
        }
    }
    return written
}
