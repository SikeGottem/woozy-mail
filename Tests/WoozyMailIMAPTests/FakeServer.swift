// A localhost-only line server for the tests: TLS from the start, STARTTLS (a plain front that relays into a TLS listener after the upgrade), or never TLS; it records every byte it receives, split into before and after TLS.
#if canImport(Network) && canImport(Security)
import Foundation
import Network
@testable import WoozyMailIMAP

enum FakeSecurity { case tls, startTLS, plainOnly }

/// The server's side of one connection. Calls run on the server's queue.
protocol FakeSession: AnyObject {
    var link: FakeLink! { get set }
    func started()
    func received(_ data: Data)
}

/// What a session uses to answer, and to upgrade.
final class FakeLink {
    fileprivate var connection: NWConnection
    fileprivate weak var server: FakeServer?
    fileprivate var secure: Bool
    /// Set after STARTTLS: where the front connection's bytes go from then on. Kept here, not by the connection's address, which a
    /// later connection can be given again.
    fileprivate var relay: NWConnection?
    init(connection: NWConnection, server: FakeServer, secure: Bool) {
        self.connection = connection; self.server = server; self.secure = secure
    }

    var isSecure: Bool { secure }
    /// Stop reading from the client (it then stalls once the buffers fill), or read slowly.
    var paused = false
    /// Pace the beginning of a transfer by bytes, independent of TLS record sizes or receive callback counts.
    struct Pacing {
        var pauses: Int
        let secondsPerMiB: TimeInterval
        var bytes = 0

        mutating func delay(after count: Int) -> TimeInterval {
            guard pauses > 0 else { return 0 }
            bytes += count
            let chunks = min(pauses, bytes / 1_048_576)
            bytes %= 1_048_576
            pauses -= chunks
            return Double(chunks) * secondsPerMiB
        }
    }
    var pacing: Pacing?

    func send(_ text: String) { send(Data(text.utf8)) }
    func send(_ data: Data) { connection.send(content: data, completion: .contentProcessed { _ in }) }

    /// Sends `reply` in the clear, then turns this connection into a relay to the TLS listener, so the next bytes are the handshake.
    /// `thenInClear` is sent in a packet of its own after the reply, before the relay starts, as an attacker would.
    func startTLS(reply: String, session: FakeSession, thenInClear: String? = nil) {
        let front = connection
        // The server may be gone by the time these run (the test ended): then nothing happens.
        front.send(content: Data(reply.utf8), completion: .contentProcessed { [weak server] _ in
            guard let server else { return }
            guard let thenInClear else { server.relay(front, session: session); return }
            server.queue.asyncAfter(deadline: .now() + 0.05) { [weak server] in
                front.send(content: Data(thenInClear.utf8), completion: .contentProcessed { [weak server] _ in server?.relay(front, session: session) })
            }
        })
    }

    func close() { connection.cancel() }
}

final class FakeServer: @unchecked Sendable {
    let queue = DispatchQueue(label: "fake-mail-server")
    private var front: NWListener!
    private var tlsListener: NWListener?
    private var sessions: [FakeSession] = []
    private var pendingTLS: [FakeSession] = []
    private var stopping = false
    private(set) var port: Int = 0
    private let makeSession: () -> FakeSession
    private var _clear = Data()
    private var _secure = Data()
    private var _relayed = Data()

    /// Everything received before TLS, and after.
    var clearBytes: Data { queue.sync { _clear } }
    var secureBytes: Data { queue.sync { _secure } }
    var clearText: String { String(decoding: clearBytes, as: UTF8.self) }
    /// What the client sent on a STARTTLS connection after the upgrade, as it travelled: TLS records, never plain words.
    var relayedBytes: Data { queue.sync { _relayed } }
    var secureText: String { String(decoding: secureBytes, as: UTF8.self) }

    init(_ security: FakeSecurity, certificate: TestCertificate = .shared, maxTLS: tls_protocol_version_t? = nil,
         makeSession: @escaping () -> FakeSession) throws {
        self.makeSession = makeSession
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(certificate.identity)!)
        if let maxTLS {
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv10)
            sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, maxTLS)
        }
        switch security {
        case .tls:
            front = try NWListener(using: NWParameters(tls: tls), on: .any)
        case .startTLS:
            front = try NWListener(using: .tcp, on: .any)
            let inner = try NWListener(using: NWParameters(tls: tls), on: .any)
            inner.newConnectionHandler = { [weak self] connection in self?.acceptInner(connection) }
            tlsListener = inner
            try start(inner)
        case .plainOnly:
            front = try NWListener(using: .tcp, on: .any)
        }
        let secureFront = security == .tls
        front.newConnectionHandler = { [weak self] connection in self?.accept(connection, secure: secureFront) }
        try start(front)
        port = Int(front.port!.rawValue)
    }

    private func start(_ listener: NWListener) throws {
        let ready = DispatchSemaphore(value: 0)
        var failure: Error?
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let error): failure = error; ready.signal()
            default: break
            }
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 10)
        if let failure { throw failure }
    }

    func stop() {
        queue.sync {
            stopping = true
            for session in sessions { session.link?.close() }
        }
        front.cancel()
        tlsListener?.cancel()
    }

    private func accept(_ connection: NWConnection, secure: Bool) {
        let session = makeSession()
        let link = FakeLink(connection: connection, server: self, secure: secure)
        session.link = link
        sessions.append(session)
        connection.start(queue: queue)
        session.started()
        receive(connection, session: session, secure: secure)
    }

    private func receive(_ connection: NWConnection, session: FakeSession, secure: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            if !secure, let target = session.link.relay {
                // A front turned relay: these bytes are the TLS handshake and records, passed on untouched.
                if let data, !data.isEmpty {
                    _relayed.append(data)
                    target.send(content: data, completion: .contentProcessed { _ in })
                }
                if done || error != nil { target.cancel(); return }
                receive(connection, session: session, secure: secure)
                return
            }
            let delay = session.link.pacing?.delay(after: data?.count ?? 0) ?? 0
            if let data, !data.isEmpty {
                if secure { _secure.append(data) } else { _clear.append(data) }
                session.received(data)
            }
            if done || error != nil || session.link.paused { return }
            if delay > 0 {
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.receive(connection, session: session, secure: secure) }
            } else {
                receive(connection, session: session, secure: secure)
            }
        }
    }

    /// After STARTTLS: bytes from the client go to the TLS listener, and back.
    fileprivate func relay(_ front: NWConnection, session: FakeSession) {
        guard !stopping, let tlsListener, tlsListener.port != nil else { front.cancel(); return }
        let inner = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(tlsListener.port!.rawValue))!, using: .tcp)
        pendingTLS.append(session)
        session.link.relay = inner
        inner.start(queue: queue)
        pump(inner, front)
    }

    private func pump(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            if let data, !data.isEmpty { to.send(content: data, completion: .contentProcessed { _ in }) }
            if done || error != nil { to.cancel(); return }
            self?.pump(from, to)
        }
    }

    private func acceptInner(_ connection: NWConnection) {
        guard !pendingTLS.isEmpty else { connection.cancel(); return }
        let session = pendingTLS.removeFirst()
        session.link.connection = connection
        session.link.secure = true
        connection.start(queue: queue)
        receive(connection, session: session, secure: true)
    }
}

/// Splits received bytes into CRLF lines, and literals when asked.
final class LineBuffer {
    private static let crlf = Data([13, 10])
    private var data = Data()
    private var readOffset = 0
    private var available: Int { data.count - readOffset }

    func append(_ d: Data) { data.append(d) }

    func nextLine() -> Data? {
        let start = data.startIndex + readOffset
        guard start < data.endIndex,
              let r = data.range(of: Self.crlf, in: start..<data.endIndex) else { return nil }
        let line = Data(data[start..<r.lowerBound])
        readOffset = r.upperBound - data.startIndex
        compactIfNeeded()
        return line
    }

    func take(_ n: Int) -> Data? {
        guard available >= n else { return nil }
        let start = data.startIndex + readOffset
        let out = Data(data[start..<(start + n)])
        readOffset += n
        compactIfNeeded()
        return out
    }

    private func compactIfNeeded() {
        if readOffset >= data.count {
            data.removeAll(keepingCapacity: data.count <= 65_536)
            readOffset = 0
        } else if readOffset > 4_096 && readOffset * 2 >= data.count {
            data.removeSubrange(data.startIndex..<(data.startIndex + readOffset))
            readOffset = 0
        }
    }
}
#endif
