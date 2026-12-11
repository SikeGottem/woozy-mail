// Fetches one web page an email links to, on the user's click, checking every address and redirect first, and reads the event it states, its title and its visible words.
import Foundation
import WoozyMailCore

/// The live event page reader. The link came in an email, so the address and everything the page sends back are treated as
/// hostile: only https to a public host is fetched, every redirect is checked the same way before it is followed, the
/// whole read has a deadline and a size cap, and nothing on the page is ever run. The page's bytes are only parsed.
public struct EventPageReader: EventPageReading {
    /// Redirects followed before giving up.
    public static let redirectLimit = 4
    /// Bytes read from a page; whatever arrived before this is used.
    public static let byteLimit = 2 * 1024 * 1024
    /// Seconds for the whole read: resolving names, every redirect and the page itself.
    public static let timeLimit: TimeInterval = 12

    let fetcher: any PageFetching
    let resolver: any HostResolving
    let timeLimit: TimeInterval

    public init() {
        self.init(fetcher: URLSessionPageFetcher(timeout: Self.timeLimit), resolver: SystemResolver(), timeLimit: Self.timeLimit)
    }

    init(fetcher: any PageFetching, resolver: any HostResolving, timeLimit: TimeInterval = EventPageReader.timeLimit) {
        self.fetcher = fetcher
        self.resolver = resolver
        self.timeLimit = timeLimit
    }

    // MARK: Errors, in words anyone can read. None ever carries anything the page sent.

    static let refused = MailError("That link points somewhere Woozy Mail does not fetch pages from.")
    static let unreachable = MailError("The page could not be reached.")
    static let tooSlow = MailError("The page took too long to load.")
    static let notAWebPage = MailError("That link is not a web page.")
    static let tooManyRedirects = MailError("The link kept forwarding to other pages, so Woozy Mail stopped.")

    public func read(_ url: URL) async throws -> EventPage {
        do {
            return try await Deadline.run(seconds: timeLimit) { try await self.follow(url) }
        } catch let error as MailError {
            throw error
        } catch is DeadlinePassed {
            throw Self.tooSlow
        } catch is CancellationError {
            // The caller stopped waiting; nobody is shown this.
            throw CancellationError()
        } catch {
            throw Self.unreachable
        }
    }

    /// Checks, resolves and fetches one address at a time, following at most `redirectLimit` redirects.
    private func follow(_ start: URL) async throws -> EventPage {
        var current = start
        var redirects = 0
        while true {
            let target = try await allowed(current)
            // Past the deadline the caller has already been told; a lookup that only now returned must not start a fetch.
            try Task.checkCancellation()
            let response = try await fetch(target)
            // Fails closed if the network layer ever followed a redirect itself instead of handing it back.
            if let answered = response.url, !Self.sameOrigin(answered, target) { throw Self.refused }
            switch response.status {
            case 301, 302, 303, 307, 308:
                guard redirects < Self.redirectLimit else { throw Self.tooManyRedirects }
                guard let location = response.headers["location"]?.trimmingCharacters(in: .whitespaces), !location.isEmpty,
                      let next = URL(string: location, relativeTo: target)?.absoluteURL else { throw Self.unreachable }
                redirects += 1
                current = next
            case 200...299:
                guard PageContentType.isWebPage(response.contentType) else { throw Self.notAWebPage }
                let html = Self.decode(response.body.prefix(Self.byteLimit), charset: PageContentType.charset(response.contentType))
                let scanned = PageHTML.scan(html)
                let event = StructuredEvent.event(in: scanned.structuredData, source: target)
                return EventPage(url: target, event: event, title: scanned.title, text: scanned.text)
            default:
                throw Self.unreachable
            }
        }
    }

    /// The address rebuilt from its checked parts, once its form passes and every address its host resolves to is public.
    private func allowed(_ url: URL) async throws -> URL {
        guard let target = AddressPolicy.checked(url), let host = target.host(percentEncoded: true) else { throw Self.refused }
        let addresses: [IPAddress]
        do {
            addresses = try await resolver.addresses(for: host)
        } catch {
            throw Self.unreachable
        }
        guard !addresses.isEmpty else { throw Self.unreachable }
        guard addresses.allSatisfy(\.isPublic) else { throw Self.refused }
        return target
    }

    private static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased() && AddressPolicy.hostName(of: a) == AddressPolicy.hostName(of: b)
            && (a.port ?? 443) == (b.port ?? 443)
    }

    private func fetch(_ url: URL) async throws -> PageResponse {
        do {
            return try await fetcher.fetch(url, byteLimit: Self.byteLimit)
        } catch let error as MailError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw Self.tooSlow
        } catch {
            throw Self.unreachable
        }
    }

    /// The page's bytes as text, in the charset its header names, else UTF-8, else Windows Latin-1. A page cut at the byte
    /// limit can end partway through a character, so up to three trailing bytes are let go before UTF-8 is given up on.
    static func decode(_ body: Data, charset: String?) -> String {
        if let charset, charset != "utf-8", charset != "utf8" {
            let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if encoding != kCFStringEncodingInvalidId {
                let named = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
                if let text = String(data: body, encoding: named) { return text }
            }
        }
        for trim in 0...3 where body.count >= trim {
            if let text = String(data: body.dropLast(trim), encoding: .utf8) { return text }
        }
        if charset == nil, let text = String(data: body, encoding: .windowsCP1252) { return text }
        return String(decoding: body, as: UTF8.self)
    }
}

// MARK: Deadline

struct DeadlinePassed: Error {}

/// Runs work against a clock and answers as soon as either finishes, without waiting for the loser. A name lookup cannot be
/// cancelled, so a structured task group, which waits for every child, could hold the caller far past the deadline.
enum Deadline {
    static func run<T: Sendable>(seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let gate = Gate<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard gate.start(continuation) else { return }
                let worker = Task {
                    do { gate.finish(.success(try await work())) } catch { gate.finish(.failure(error)) }
                }
                let deadline = DispatchWorkItem { gate.finish(.failure(DeadlinePassed())) }
                gate.hold(worker: worker, timer: deadline)
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, seconds), execute: deadline)
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }

    /// Resumes the caller exactly once, then cancels whatever is still running.
    private final class Gate<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        private var worker: Task<Void, Never>?
        private var timer: DispatchWorkItem?
        private var finished = false
        private var early: Result<T, Error>?

        func start(_ continuation: CheckedContinuation<T, Error>) -> Bool {
            let result: Result<T, Error>? = lock.withLock {
                if let early { return early }
                if Task.isCancelled {
                    finished = true
                    return .failure(CancellationError())
                }
                self.continuation = continuation
                return nil
            }
            if let result {
                continuation.resume(with: result)
                return false
            }
            return true
        }

        func hold(worker: Task<Void, Never>, timer: DispatchWorkItem) {
            let cancelNow = lock.withLock {
                if finished { return true }
                self.worker = worker
                self.timer = timer
                return false
            }
            if cancelNow {
                worker.cancel()
                timer.cancel()
            }
        }

        func finish(_ result: Result<T, Error>) {
            let (waiting, running, pendingTimer): (CheckedContinuation<T, Error>?, Task<Void, Never>?, DispatchWorkItem?) = lock.withLock {
                guard !finished else { return (nil, nil, nil) }
                finished = true
                defer { continuation = nil; worker = nil; timer = nil }
                if continuation == nil { early = result }
                return (continuation, worker, timer)
            }
            pendingTimer?.cancel()
            running?.cancel()
            waiting?.resume(with: result)
        }
    }
}
