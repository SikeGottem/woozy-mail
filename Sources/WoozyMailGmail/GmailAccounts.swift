// Finds the Gmail accounts gog is signed in to by reading "gog auth list".
import Foundation
import WoozyMailCore

public enum GmailAccounts {
    /// Accounts from `gog auth list` (tab-separated: email, client, services, date, method) whose services include gmail.
    /// The first is labelled "Personal", then "Gmail 2", "Gmail 3"...; colorIndex counts up from 0.
    /// Returns [] when gog is missing or signed out; the caller shows that as "no accounts".
    public static func discover(runner: CommandRunning = ProcessRunner()) async -> [MailAccount] {
        await list(runner: runner) ?? []
    }

    /// The same, but nil when gog could not be asked (missing, failed, timed out), so a reload can tell "signed out of
    /// everything" from "couldn't tell" and keep the accounts it already had.
    public static func list(runner: CommandRunning = ProcessRunner()) async -> [MailAccount]? {
        let gog = Tool.find("gog") ?? "/opt/homebrew/bin/gog"
        guard let result = try? await runner.run(gog, ["auth", "list", "--no-input"], stdin: nil, environment: nil, timeout: 30),
              result.succeeded else { return nil }
        return parse(result.stdout)
    }

    static func parse(_ output: String) -> [MailAccount] {
        var accounts: [MailAccount] = []
        var seen = Set<String>()
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 3, fields[0].contains("@") else { continue }
            let services = fields[2].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard services.contains("gmail"), seen.insert(fields[0].lowercased()).inserted else { continue }
            let index = accounts.count
            accounts.append(MailAccount(email: fields[0], kind: .gmail, label: index == 0 ? "Personal" : "Gmail \(index + 1)", colorIndex: index))
        }
        return accounts
    }
}
