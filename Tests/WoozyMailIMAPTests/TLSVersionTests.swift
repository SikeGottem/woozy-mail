// Checks that a server offering nothing newer than TLS 1.1 is refused, and that the refusal comes from the client's minimum (a client allowing TLS 1.0 still reaches it).
#if canImport(Network) && canImport(Security)
import Foundation
import Network
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

@Suite(.serialized) struct TLSVersionTests {
    @Test func aServerStuckOnTLS11IsRefused() async throws {
        let state = FakeIMAPState()
        let server = try FakeServer(.tls, maxTLS: .TLSv11) { FakeIMAPSession(state: state, tls: .tls) }
        defer { server.stop() }
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(ServerSettings(host: "localhost", port: server.port, security: .tls, username: "a@example.com"),
                                             password: Secret(testPassword), timeout: 3, trust: .test)
        }
        #expect(server.secureBytes.isEmpty)
    }

    /// The control: the same server, reached by a client that allows TLS 1.0, does answer. So the refusal above is the
    /// client's minimum, not a server that can't do TLS at all.
    @Test func theSameServerAnswersAClientThatAllowsOldTLS() async throws {
        let state = FakeIMAPState()
        let server = try FakeServer(.tls, maxTLS: .TLSv11) { FakeIMAPSession(state: state, tls: .tls) }
        defer { server.stop() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv10
        let delegate = AnyTrust()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.streamTask(withHostName: "localhost", port: server.port)
        task.resume()
        task.startSecureConnection()
        let (data, _) = try await task.readData(ofMinLength: 1, maxLength: 100, timeout: 3)
        #expect(String(decoding: data ?? Data(), as: UTF8.self).hasPrefix("* OK"))
    }
}

/// Trusts the test certificate only, for the control above.
private final class AnyTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let trust = challenge.protectionSpace.serverTrust, TrustPolicy.test.evaluate(trust, "localhost") == nil else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
#endif
