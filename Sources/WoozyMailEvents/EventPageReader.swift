// Fetches one web page an email links to, on the user's click, checking every address and redirect first, and reads the event it states, its title and its visible words.
import Dispatch
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Windows)
import WinSDK
#endif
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
            #if canImport(CoreFoundation) && !os(Windows)
            let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if encoding != kCFStringEncodingInvalidId {
                let named = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
                if let text = String(data: body, encoding: named) { return text }
            }
            #else
            if let text = decodeWithPortableCharset(body, charset: charset) { return text }
            #endif
        }
        for trim in 0...3 where body.count >= trim {
            if let text = String(data: body.dropLast(trim), encoding: .utf8) { return text }
        }
        if charset == nil, let text = String(data: body, encoding: .windowsCP1252) { return text }
        return String(decoding: body, as: UTF8.self)
    }

    /// Cross-platform IANA charset decoding used on Windows (and non-CoreFoundation platforms), mapping standard encodings
    /// to `String.Encoding` and falling back to Win32 `MultiByteToWideChar` code pages on Windows.
    static func decodeWithPortableCharset(_ body: Data, charset: String) -> String? {
        let key = charset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let encoding = portableStringEncoding(for: key), let text = String(data: body, encoding: encoding) {
            return text
        }
        #if os(Windows)
        if let codePage = windowsCodePage(for: key), let text = decodeWithWindowsCodePage(body, codePage: codePage) {
            return text
        }
        #endif
        return nil
    }

    static func portableStringEncoding(for charset: String) -> String.Encoding? {
        switch charset {
        case "us-ascii", "ascii": return .ascii
        case "iso-8859-1", "iso_8859-1", "latin1", "latin-1", "l1": return .isoLatin1
        case "iso-8859-2", "iso_8859-2", "latin2", "latin-2", "l2": return .isoLatin2
        case "windows-1250", "cp1250": return .windowsCP1250
        case "windows-1251", "cp1251": return .windowsCP1251
        case "windows-1252", "cp1252", "x-cp1252": return .windowsCP1252
        case "windows-1253", "cp1253": return .windowsCP1253
        case "windows-1254", "cp1254": return .windowsCP1254
        case "utf-16", "utf16": return .utf16
        case "utf-16le", "utf16le": return .utf16LittleEndian
        case "utf-16be", "utf16be": return .utf16BigEndian
        case "shift_jis", "shift-jis", "sjis", "cp932", "ms_kanji", "x-sjis": return .shiftJIS
        case "euc-jp", "eucjp": return .japaneseEUC
        case "iso-2022-jp": return .iso2022JP
        case "macintosh", "macroman", "x-mac-roman": return .macOSRoman
        default: return nil
        }
    }

    static func windowsCodePage(for charset: String) -> UInt32? {
        switch charset {
        case "windows-1250", "cp1250": return 1250
        case "windows-1251", "cp1251": return 1251
        case "windows-1252", "cp1252": return 1252
        case "windows-1253", "cp1253": return 1253
        case "windows-1254", "cp1254": return 1254
        case "windows-1255", "cp1255": return 1255
        case "windows-1256", "cp1256": return 1256
        case "windows-1257", "cp1257": return 1257
        case "windows-1258", "cp1258": return 1258
        case "iso-8859-1", "iso_8859-1", "latin1": return 28591
        case "iso-8859-2", "iso_8859-2", "latin2": return 28592
        case "iso-8859-3", "iso_8859-3": return 28593
        case "iso-8859-4", "iso_8859-4": return 28594
        case "iso-8859-5", "iso_8859-5": return 28595
        case "iso-8859-6", "iso_8859-6": return 28596
        case "iso-8859-7", "iso_8859-7": return 28597
        case "iso-8859-8", "iso_8859-8": return 28598
        case "iso-8859-9", "iso_8859-9": return 28599
        case "iso-8859-15", "iso_8859-15", "latin9": return 28605
        case "koi8-r": return 20866
        case "koi8-u": return 21866
        case "shift_jis", "shift-jis", "sjis", "cp932": return 932
        case "gb2312", "gbk", "cp936": return 936
        case "gb18030": return 54936
        case "euc-kr", "ks_c_5601-1987": return 51949
        case "big5": return 950
        case "iso-2022-jp": return 50220
        case "euc-jp": return 51932
        case "macintosh", "macroman": return 10000
        default: return nil
        }
    }

    #if os(Windows)
    private static func decodeWithWindowsCodePage(_ body: Data, codePage: UInt32) -> String? {
        guard !body.isEmpty else { return "" }
        return body.withUnsafeBytes { raw -> String? in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return nil }
            let byteCount = Int32(clamping: raw.count)
            let needed = MultiByteToWideChar(UINT(codePage), 0, ptr, byteCount, nil, 0)
            guard needed > 0 else { return nil }
            var wide = [WCHAR](repeating: 0, count: Int(needed))
            let written = wide.withUnsafeMutableBufferPointer { buf in
                MultiByteToWideChar(UINT(codePage), 0, ptr, byteCount, buf.baseAddress, needed)
            }
            guard written > 0 else { return nil }
            return String(decoding: wide.prefix(Int(written)), as: UTF16.self)
        }
    }
    #endif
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
