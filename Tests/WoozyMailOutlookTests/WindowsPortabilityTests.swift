// Tests Windows portability helpers in WoozyMailOutlook: Credential Manager chunking and secret hygiene, PlatformTokenStore typealias, JSON int parsing, and retry backoff.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailOutlook

@Suite("Outlook Windows portability")
struct OutlookWindowsPortabilityTests {
    private final class FakeVault {
        var entries: [String: [UInt8]] = [:]
        var writeOrder: [String] = []

        func read(_ target: String) -> [UInt8]? {
            entries[target]
        }

        func write(_ target: String, _ bytes: [UInt8]) {
            writeOrder.append(target)
            entries[target] = bytes
        }

        func delete(_ target: String) -> Bool {
            entries.removeValue(forKey: target) != nil
        }
    }

    @Test func shortTokenStoresDirectlyUnderServiceAndLowercasedEmail() throws {
        let vault = FakeVault()
        let base = CredentialChunking.targetName(service: "com.woozy.mail.outlook", email: "User@Example.EDU")
        #expect(base == "com.woozy.mail.outlook:user@example.edu")

        try CredentialChunking.write(token: "short-refresh-token", baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(Array(vault.entries.keys) == [base])
        #expect(vault.entries[base] == Array("short-refresh-token".utf8))
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == "short-refresh-token")
    }

    @Test func exactSingleEntryLimitUsesSingleEntry() throws {
        let vault = FakeVault()
        let base = CredentialChunking.targetName(service: "com.woozy.mail.outlook", email: "user@example.edu")
        let token = String(repeating: "A", count: CredentialChunking.singleEntryLimit)

        try CredentialChunking.write(token: token, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(Array(vault.entries.keys) == [base])
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == token)
    }

    @Test func largeEntraRefreshTokenChunksSafelyAndCleansUpOnShrinkOrRemove() throws {
        let vault = FakeVault()
        let base = CredentialChunking.targetName(service: "com.woozy.mail.outlook", email: "user@example.edu")
        let largeToken = String(repeating: "R", count: 2048) + String(repeating: "T", count: 2048) + "TAIL-END"
        #expect(largeToken.utf8.count > CredentialChunking.singleEntryLimit)

        try CredentialChunking.write(token: largeToken, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        // Chunks #1..#3 must be written BEFORE the base manifest (crash-safe commit point).
        #expect(vault.writeOrder == ["\(base)#1", "\(base)#2", "\(base)#3", base])
        #expect(vault.entries[base] == Array("WZM1:3".utf8))
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == largeToken)

        // Shrinking to a 2-chunk token deletes stale #3.
        let mediumToken = String(repeating: "M", count: 3000)
        try CredentialChunking.write(token: mediumToken, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(vault.entries["\(base)#3"] == nil)
        #expect(vault.entries[base] == Array("WZM1:2".utf8))
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == mediumToken)

        // Shrinking to a short single-entry token deletes all stale chunks #1 and #2.
        try CredentialChunking.write(token: "tiny", baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(Array(vault.entries.keys) == [base])
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == "tiny")

        // Remove cleans everything and is idempotent.
        try CredentialChunking.write(token: largeToken, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        try CredentialChunking.remove(baseTarget: base, deleteEntry: vault.delete)
        #expect(vault.entries.isEmpty)
        try CredentialChunking.remove(baseTarget: base, deleteEntry: vault.delete)
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == nil)
    }

    @Test func tokenStartingWithManifestPrefixEscapesSafely() throws {
        let vault = FakeVault()
        let base = CredentialChunking.targetName(service: "com.woozy.mail.outlook", email: "user@example.edu")
        let tricky = "WZM1:99-actual-token"

        try CredentialChunking.write(token: tricky, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        #expect(vault.entries[base] == Array("WZM1:1".utf8))
        #expect(try CredentialChunking.read(baseTarget: base, readEntry: vault.read) == tricky)
    }

    @Test func corruptIncompleteAndOversizedCredentialsNeverLeakSecrets() throws {
        let vault = FakeVault()
        let base = CredentialChunking.targetName(service: "com.woozy.mail.outlook", email: "secret@example.edu")
        let sentinel = "SUPER-SECRET-REFRESH-TOKEN-VALUE"
        let large = sentinel + String(repeating: "X", count: 3000)

        try CredentialChunking.write(token: large, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
        vault.entries.removeValue(forKey: "\(base)#2")

        do {
            _ = try CredentialChunking.read(baseTarget: base, readEntry: vault.read)
            Issue.record("expected missing chunk failure")
        } catch let error as MailError {
            #expect(!error.message.contains(sentinel))
            #expect(!error.message.contains("secret@example.edu"))
        }

        vault.entries[base] = Array("WZM1:999".utf8)
        do {
            _ = try CredentialChunking.read(baseTarget: base, readEntry: vault.read)
            Issue.record("expected damaged manifest failure")
        } catch let error as MailError {
            #expect(!error.message.contains("secret@example.edu"))
        }

        let tooBig = sentinel + String(repeating: "Z", count: CredentialChunking.chunkSize * CredentialChunking.maxChunks)
        do {
            try CredentialChunking.write(token: tooBig, baseTarget: base, writeEntry: vault.write, deleteEntry: vault.delete)
            Issue.record("expected oversized token failure")
        } catch let error as MailError {
            #expect(!error.message.contains(sentinel))
            #expect(!error.message.contains("secret@example.edu"))
        }
    }

    @Test func wipeBytesZeroesMemoryInPlace() {
        var bytes = Array("top-secret-token".utf8)
        CredentialChunking.wipeBytes(&bytes)
        #expect(bytes.allSatisfy { $0 == 0 })
    }

    @Test func platformTokenStoreResolvesToNativeStore() {
        let store: any TokenStore = PlatformTokenStore(service: "com.woozy.mail.outlook.tests")
        #expect(type(of: store) == PlatformTokenStore.self)
        #if canImport(Security)
        #expect(store is KeychainTokenStore)
        #elseif os(Windows)
        #expect(store is WindowsCredentialTokenStore)
        #endif
    }

    @Test func accountsLoadIgnoresBooleanColorIndex() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-outlook-win-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let json = """
        {"outlook": {"clientID": "id", "accounts": [{"email": "a@example.com", "label": "Work", "colorIndex": true}]}}
        """
        try Data(json.utf8).write(to: OutlookAccounts.file(home: home))
        let loaded = try #require(try OutlookAccounts.load(home: home))
        #expect(loaded.accounts.first?.colorIndex == nil)
    }

    @Test func retryDelayUsesExponentialBitShiftFallback() {
        let response = HTTPResponse(status: 503)
        #expect(OutlookGraphProvider.retryDelay(response, attempt: 1) == 2)
        #expect(OutlookGraphProvider.retryDelay(response, attempt: 2) == 4)
        #expect(OutlookGraphProvider.retryDelay(response, attempt: 3) == 8)
    }

    @Test func redirectGuardAndGraphNextLinkValidationPreventTokenLeakage() {
        let graphOrigin = URL(string: "https://graph.microsoft.com/v1.0/me/messages")!
        #expect(SameOriginRedirectGuard.isAllowedRedirect(
            from: graphOrigin,
            to: URL(string: "https://graph.microsoft.com/v1.0/me/messages?$skip=10")
        ))
        #expect(!SameOriginRedirectGuard.isAllowedRedirect(
            from: graphOrigin,
            to: URL(string: "https://evil.example/steal")
        ))
        #expect(!SameOriginRedirectGuard.isAllowedRedirect(
            from: graphOrigin,
            to: URL(string: "http://graph.microsoft.com/v1.0/me/messages")
        ))
        #expect(!SameOriginRedirectGuard.isAllowedRedirect(
            from: graphOrigin,
            to: URL(string: "https://graph.microsoft.com:8443/v1.0/me/messages")
        ))
        #expect(!SameOriginRedirectGuard.isAllowedRedirect(from: nil, to: graphOrigin))

        #expect(OutlookGraphProvider.validatedGraphURL("https://graph.microsoft.com/v1.0/me/messages?$skiptoken=abc") != nil)
        #expect(OutlookGraphProvider.validatedGraphURL("http://graph.microsoft.com/v1.0/me/messages") == nil)
        #expect(OutlookGraphProvider.validatedGraphURL("https://graph.microsoft.com:8443/v1.0/me/messages") == nil)
        #expect(OutlookGraphProvider.validatedGraphURL("https://evil.example/v1.0/me/messages") == nil)
    }

    @Test func cooldownRespectsActiveDeadlineAndFingerprintTracksFlags() {
        let state = OutlookSyncState()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        state.recordThrottle(delay: 30, now: start)
        state.clearCooldown(now: start.addingTimeInterval(10))
        #expect(state.remainingCooldown(now: start.addingTimeInterval(10)) == 20)
        state.clearCooldown(now: start.addingTimeInterval(30))
        #expect(state.remainingCooldown(now: start.addingTimeInterval(30)) == 0)

        let unflagged = GraphMessage(id: "m1", conversationId: "c1", isRead: true, isDraft: false, flag: GraphFollowupFlag(flagStatus: "notFlagged"))
        let flagged = GraphMessage(id: "m1", conversationId: "c1", isRead: true, isDraft: false, flag: GraphFollowupFlag(flagStatus: "flagged"))
        #expect(OutlookSyncState.fingerprint(of: [unflagged]) != OutlookSyncState.fingerprint(of: [flagged]))
    }
}
