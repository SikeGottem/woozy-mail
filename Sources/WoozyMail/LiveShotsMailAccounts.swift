// The --liveshot pictures of the Mail Accounts window, in Classic, Graphite and Noir, with a made-up address in a temporary home, so the window is checked in each theme as it really draws.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailIMAP

@MainActor
func liveShotMailAccounts(to directory: URL, only: String?) async -> Int {
    var written = 0
    for (theme, darkWindow) in [("classic", false), ("graphite", true), ("noir", false), ("noir", true)] {
        let name = "mail-accounts-\(theme)" + (darkWindow && !Theme.named(theme).alwaysDark ? "-dark" : "")
        guard stageCaseMatches(name, only) else { continue }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-liveshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        // One saved account, and one being added on a domain the table doesn't know, so the guess note shows.
        try? IMAPAccounts.upsert(IMAPAccountSettings(email: "alex@mail.example.com", label: "Studio",
                                                     imap: ServerSettings(host: "imap.mail.example.com", port: 993, security: .tls, username: "alex@mail.example.com"),
                                                     smtp: ServerSettings(host: "smtp.mail.example.com", port: 465, security: .tls, username: "alex@mail.example.com")),
                                 home: home)
        let model = MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), tester: { _, _ in })
        model.email = "kim@studio.example.com"
        model.password = "made-up"
        let size = NSSize(width: 560, height: 760)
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
        try? await Task.sleep(for: .milliseconds(900))
        let url = directory.appendingPathComponent("\(name).png")
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", url.path]
        try? capture.run()
        capture.waitUntilExit()
        window.close()
        if FileManager.default.fileExists(atPath: url.path) { written += 1 }
    }
    return written
}
