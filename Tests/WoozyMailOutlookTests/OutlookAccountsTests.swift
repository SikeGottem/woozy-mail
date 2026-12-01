// Checks reading and writing the "outlook" key of accounts.json in a temp Woozy Mail home, keeping every other key intact.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailOutlook

private func tempHome() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-outlook-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func missingFileMeansNoOutlookAccounts() throws {
    let home = try tempHome()
    #expect(OutlookAccounts.configured(home: home).isEmpty)
    #expect(try OutlookAccounts.load(home: home) == nil)
    #expect(OutlookAccounts.makeAuth(home: home) == nil)
}

@Test func homeComesFromTheEnvironment() {
    #expect(OutlookAccounts.home(environment: ["WOOZY_MAIL_HOME": "/tmp/wm"]).path == "/tmp/wm")
    #expect(OutlookAccounts.home(environment: [:]).path.hasSuffix("/.woozy-mail"))
}

@Test func roundTripKeepsEveryOtherKey() throws {
    let home = try tempHome()
    let original = """
    {
      "gmail": {"accounts": [{"email": "alex@example.com", "label": "Personal", "colorIndex": 0}]},
      "theme": "paper",
      "outlook": {
        "clientID": "old-id",
        "tenant": "",
        "note": "kept",
        "accounts": [
          {"email": "Z1234567@ad.northfield.example", "label": "Northfield", "colorIndex": 3, "colour": "#c0ffee"},
          {"email": "gone@northfield.example", "label": "Old"}
        ]
      }
    }
    """
    try Data(original.utf8).write(to: OutlookAccounts.file(home: home))

    let loaded = try #require(try OutlookAccounts.load(home: home))
    #expect(loaded.clientID == "old-id")
    #expect(loaded.tenant == "organizations")  // empty means the default
    #expect(loaded.accounts.map(\.email) == ["Z1234567@ad.northfield.example", "gone@northfield.example"])

    let accounts = OutlookAccounts.configured(home: home)
    #expect(accounts.map(\.id) == ["z1234567@ad.northfield.example", "gone@northfield.example"])
    #expect(accounts.allSatisfy { $0.kind == .outlook })
    #expect(accounts[0].label == "Northfield")
    #expect(accounts[0].colorIndex == 3)

    var changed = loaded
    changed.clientID = "11111111-2222-3333-4444-555555555555"
    changed.tenant = "northfield.example"
    changed.accounts = [OutlookSettings.Account(email: "z1234567@ad.northfield.example", label: "Uni", colorIndex: 3),
                        OutlookSettings.Account(email: "new@northfield.example", label: "Club")]
    try OutlookAccounts.save(changed, home: home)

    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: OutlookAccounts.file(home: home))) as! [String: Any]
    #expect(raw["theme"] as? String == "paper")
    let gmail = raw["gmail"] as? [String: Any]
    #expect(((gmail?["accounts"] as? [[String: Any]])?.first?["email"] as? String) == "alex@example.com")
    let outlook = try #require(raw["outlook"] as? [String: Any])
    #expect(outlook["note"] as? String == "kept")
    #expect(outlook["clientID"] as? String == "11111111-2222-3333-4444-555555555555")
    let entries = try #require(outlook["accounts"] as? [[String: Any]])
    #expect(entries.count == 2)
    #expect(entries[0]["colour"] as? String == "#c0ffee")  // matched by email, case aside
    #expect(entries[0]["label"] as? String == "Uni")
    #expect(entries[1]["email"] as? String == "new@northfield.example")
    #expect(entries[1]["colorIndex"] == nil)

    let again = try #require(try OutlookAccounts.load(home: home))
    #expect(again == changed)
    let auth = try #require(OutlookAccounts.makeAuth(home: home))
    #expect(auth.clientID == "11111111-2222-3333-4444-555555555555")
    #expect(auth.tenant == "northfield.example")
}

@Test func saveCreatesTheHomeAndFile() throws {
    let home = try tempHome().appendingPathComponent("nested", isDirectory: true)
    try OutlookAccounts.save(OutlookSettings(clientID: "abc", accounts: [.init(email: "a@northfield.example")]), home: home)
    #expect(OutlookAccounts.configured(home: home).map(\.label) == ["Work"])
}

@Test func notAnObjectIsAnError() throws {
    let home = try tempHome()
    try Data("[1,2]".utf8).write(to: OutlookAccounts.file(home: home))
    #expect(throws: MailError.self) { try OutlookAccounts.load(home: home) }
    #expect(throws: MailError.self) { try OutlookAccounts.save(OutlookSettings(clientID: "x"), home: home) }
    #expect(OutlookAccounts.configured(home: home).isEmpty)
}
