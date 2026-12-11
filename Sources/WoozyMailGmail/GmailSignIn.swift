// Adds a Gmail account the way gog does it: checks gog and its OAuth client are there, runs "gog auth add <address> --services gmail,calendar" as an argument array, passes on the sign-in link gog prints, and turns gog's failures into plain words.
import Foundation
import WoozyMailCore

/// What stops an account being added, in words for the person adding it.
public enum GmailAddProblem: Error, LocalizedError, Hashable, Sendable {
    /// gog isn't on this Mac.
    case gogMissing
    /// gog has no Google OAuth client yet (`gog auth credentials set` was never run).
    case noCredentials
    case badAddress
    case cancelled
    case declined
    case timedOut(minutes: Int)
    /// gog failed some other way; the text is gog's own last line, with nothing secret in it.
    case gog(String)

    public var errorDescription: String? {
        switch self {
        #if os(Windows)
        case .gogMissing: "gog isn't installed on this PC, so Gmail can't be added yet."
        #else
        case .gogMissing: "gog isn't installed on this Mac, so Gmail can't be added yet."
        #endif
        case .noCredentials: "gog has no Google sign-in key yet, so Gmail can't be added yet."
        case .badAddress: "That doesn't look like an email address."
        case .cancelled: "Stopped. Nothing was added."
        case .declined: "Google's sign-in was cancelled in the browser. Nothing was added."
        case .timedOut(let minutes): "Nothing came back from the browser in \(minutes) minutes, so it was stopped. Nothing was added."
        case .gog(let text): "gog couldn't add it: \(text)"
        }
    }
}

/// What gog is doing while it waits on the browser.
public enum GmailAddProgress: Hashable, Sendable {
    /// gog said it is opening the browser.
    case openingBrowser
    /// The Google sign-in page gog printed, for when no browser opened.
    case signInPage(URL)
}

/// Runs gog's own add. The person signs in to Google in their browser; this app never sees a password or a token, only gog's
/// messages, which carry neither.
public struct GmailSignIn: Sendable {
    /// Only what the app uses: mail and the calendar column.
    public static let services = "gmail,calendar"
    /// A browser sign-in takes as long as the person needs; past this it is stopped.
    public static let timeout: TimeInterval = 5 * 60

    let runner: CommandStreaming
    let gogPath: String?

    /// `gogPath` nil means gog isn't installed.
    public init(runner: CommandStreaming = ProcessRunner(), gogPath: String? = GmailAccounts.resolveGogPath()) {
        self.runner = runner
        self.gogPath = gogPath
    }

    /// The address, trimmed, when it can be handed to gog: one plain address, nothing gog could read as a flag.
    public static func validAddress(_ typed: String) -> String? {
        let address = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.hasPrefix("-"), address.count <= 254,
              address.range(of: #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil
        else { return nil }
        return address
    }

    /// The command line, as an array: never through a shell.
    public static func arguments(for address: String) -> [String] {
        ["auth", "add", address, "--services", services]
    }

    /// Whether gog is installed and has its OAuth client. An answer that can't be read counts as ready: the add itself says.
    public func readiness() async -> GmailAddProblem? {
        guard let gog = gogPath else { return .gogMissing }
        guard let result = try? await runner.run(gog, ["auth", "credentials", "list", "--no-input"], stdin: nil, environment: nil, timeout: 20)
        else { return nil }
        return Self.saysNoCredentials(result.stdout + "\n" + result.stderr) ? .noCredentials : nil
    }

    /// Runs the add and returns the address once gog has stored the sign-in. Throws a `GmailAddProblem`.
    public func add(_ typed: String, progress: @escaping @Sendable (GmailAddProgress) -> Void) async throws -> String {
        guard let address = Self.validAddress(typed) else { throw GmailAddProblem.badAddress }
        guard let gog = gogPath else { throw GmailAddProblem.gogMissing }
        let seen = SeenText()
        let result: ShellResult
        do {
            result = try await runner.stream(gog, Self.arguments(for: address), timeout: Self.timeout) { piece in
                for event in seen.add(piece) { progress(event) }
            }
        } catch is CancellationError {
            throw GmailAddProblem.cancelled
        } catch is CommandTimedOut {
            throw GmailAddProblem.timedOut(minutes: Int(Self.timeout / 60))
        } catch {
            throw GmailAddProblem.gog(Self.clean(error.localizedDescription))
        }
        if Task.isCancelled { throw GmailAddProblem.cancelled }
        guard result.succeeded else { throw Self.problem(stdout: result.stdout, stderr: result.stderr) }
        return address
    }

    // MARK: Reading gog's words

    static func saysNoCredentials(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("oauth client credentials missing") || lower.contains("no oauth client credentials stored")
            || lower.contains("then run: gog auth credentials")
    }

    /// Only a Google sign-in page is ever offered to open: never any other link a tool printed.
    public static func signInPage(in text: String) -> URL? {
        for word in text.split(whereSeparator: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "<" || $0 == ">" }) {
            guard word.hasPrefix("https://accounts.google.com/"), let url = URL(string: String(word)),
                  url.scheme == "https", url.host == "accounts.google.com" else { continue }
            return url
        }
        return nil
    }

    static func problem(stdout: String, stderr: String) -> GmailAddProblem {
        let all = stdout + "\n" + stderr
        let lower = all.lowercased()
        if saysNoCredentials(all) { return .noCredentials }
        if lower.contains("access_denied") || lower.contains("authorization canceled") || lower.contains("authorization cancelled") {
            return .declined
        }
        if lower.contains("state mismatch") {
            return .gog("the browser's answer didn't match this sign-in. Start again.")
        }
        if lower.contains("keyring") && lower.contains("non-interactive") {
            #if os(Windows)
            return .gog("gog wants its keyring password, which it can only ask for in PowerShell or Command Prompt. Run the command there instead.")
            #else
            return .gog("gog wants its keyring password, which it can only ask for in Terminal. Run the command there instead.")
            #endif
        }
        let lines = (stderr.isEmpty ? stdout : stderr).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return .gog(clean(lines.last ?? "it stopped without saying why."))
    }

    /// One short line, with any link's query (where a sign-in code could sit) taken off.
    static func clean(_ text: String) -> String {
        var line = text.replacingOccurrences(of: #"(https?://[^\s?]+)\?\S*"#, with: "$1", options: .regularExpression)
        line = line.replacingOccurrences(of: #"(?i)(code|token)=\S+"#, with: "$1=…", options: .regularExpression)
        if line.count > 200 { line = String(line.prefix(200)) + "…" }
        return line
    }
}

/// gog's output so far, so a link split across two reads is still found, and each event is passed on once.
private final class SeenText: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    private var saidOpening = false
    private var page: URL?

    func add(_ piece: String) -> [GmailAddProgress] {
        lock.withLock {
            text += piece
            if text.count > 20_000 { text = String(text.suffix(10_000)) }
            var events: [GmailAddProgress] = []
            if !saidOpening, text.lowercased().contains("opening browser") {
                saidOpening = true
                events.append(.openingBrowser)
            }
            // A link is only taken once a space or line break shows it has ended.
            if page == nil, let url = GmailSignIn.signInPage(in: text), text.range(of: url.absoluteString + "\n") != nil
                || text.range(of: url.absoluteString + " ") != nil || text.range(of: url.absoluteString + "\r") != nil {
                page = url
                events.append(.signInPage(url))
            }
            return events
        }
    }
}
