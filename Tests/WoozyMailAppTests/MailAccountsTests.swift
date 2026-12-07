// Tests the Mail Accounts window's model: servers filled in from the address, Test and Add checked first, the password kept only in the (fake) password store, and Remove taking out both.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailIMAP

private func tempHome() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-accounts-tests-\(UUID().uuidString)", isDirectory: true)
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.withLock { list.append(s) } }
    var all: [String] { lock.withLock { list } }
}

@MainActor @Suite struct MailAccountsModelTests {
    private func settle(_ model: MailAccountsModel) async {
        for _ in 0..<200 where model.busy { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func anAddressFillsInItsServersUntilTheyAreChangedByHand() {
        let model = MailAccountsModel(home: tempHome(), passwords: InMemoryPasswordStore(), tester: { _, _ in })
        model.email = "kim@icloud.com"
        #expect(model.imap.host == "imap.mail.me.com" && model.imap.username == "kim")
        #expect(model.smtp.host == "smtp.mail.me.com" && model.smtp.security == .startTLS)
        model.imap.host = "imap.studio.example.com"
        model.serversChanged()
        model.email = "kim@fastmail.com"
        #expect(model.imap.host == "imap.studio.example.com")
        #expect(model.found?.name == "Fastmail")
    }

    @Test func gmailIsSentToItsOwnWayIn() {
        let model = MailAccountsModel(home: tempHome(), passwords: InMemoryPasswordStore(), tester: { _, _ in })
        model.email = "kim@gmail.com"
        model.password = "x"
        #expect(model.isOAuthOnly)
        #expect(!model.canSubmit)
    }

    @Test func addChecksFirstThenKeepsThePasswordOutOfTheFile() async throws {
        let home = tempHome()
        let store = InMemoryPasswordStore()
        let calls = Calls()
        let model = MailAccountsModel(home: home, passwords: store, tester: { settings, _ in calls.add(settings.imap.host) })
        model.email = "kim@studio.example.com"
        model.password = "sentinel-app-password"
        model.confirmGuess()
        #expect(model.canSubmit)
        model.add()
        await settle(model)
        #expect(calls.all == ["imap.studio.example.com"])
        #expect(model.accounts.map(\.email) == ["kim@studio.example.com"])
        #expect(try store.password(for: "kim@studio.example.com") == "sentinel-app-password")
        #expect(model.password.isEmpty)
        let file = try String(contentsOf: IMAPAccounts.file(home: home), encoding: .utf8)
        #expect(!file.contains("sentinel"))
        #expect(model.status?.contains("Reopen Woozy Mail") == true)

        model.remove(model.accounts[0])
        #expect(model.accounts.isEmpty)
        #expect(try store.password(for: "kim@studio.example.com") == nil)
        #expect(IMAPAccounts.load(home: home).isEmpty)
    }

    @Test func aFailedCheckSavesNothing() async throws {
        let home = tempHome()
        let store = InMemoryPasswordStore()
        let model = MailAccountsModel(home: home, passwords: store, tester: { _, _ in throw MailError("imap.studio.example.com didn't accept the username or app password.") })
        model.email = "kim@studio.example.com"
        model.password = "wrong"
        model.confirmGuess()
        model.add()
        await settle(model)
        #expect(model.statusIsProblem)
        #expect(model.status?.contains("didn't accept") == true)
        #expect(try store.password(for: "kim@studio.example.com") == nil)
        #expect(IMAPAccounts.load(home: home).isEmpty)
        // The failed password doesn't stay in memory.
        #expect(model.password.isEmpty)
    }

    @Test func guessedServersGetNoPasswordUntilConfirmed() async throws {
        let calls = Calls()
        let model = MailAccountsModel(home: tempHome(), passwords: InMemoryPasswordStore(), tester: { s, _ in calls.add(s.imap.host) })
        model.email = "kim@studio.example.com"
        model.password = "secret"
        #expect(model.needsConfirm)
        #expect(!model.canSubmit)
        model.test()
        model.add()
        await settle(model)
        #expect(calls.all.isEmpty)
        model.confirmGuess()
        #expect(model.canSubmit)
        // A new address is a new guess, to be confirmed again.
        model.email = "kim@other.example.org"
        #expect(model.needsConfirm)
        // Known providers and servers typed by hand need no extra step.
        model.email = "kim@icloud.com"
        #expect(!model.needsConfirm)
        // Changing only the port, security or username leaves the host a guess: still to confirm.
        model.email = "kim@third.example.net"
        model.serversChanged()
        #expect(model.needsConfirm)
        // Typing the host itself is the user's own choice.
        model.hostsChanged()
        #expect(!model.needsConfirm)
    }

    @Test func closingTheWindowForgetsTheTypedPassword() {
        let model = MailAccountsModel(home: tempHome(), passwords: InMemoryPasswordStore(), tester: { _, _ in })
        model.password = "typed"
        model.forgetPassword()
        #expect(model.password.isEmpty)
    }
}
