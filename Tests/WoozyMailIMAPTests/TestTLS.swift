// Makes a throwaway self-signed certificate for localhost with /usr/bin/openssl, held in memory only, and a trust policy that trusts it and nothing else, for the tests' own connections.
#if canImport(Network) && canImport(Security)
import Foundation
import Security
import Testing
@testable import WoozyMailIMAP

struct TestCertificate: @unchecked Sendable {
    let identity: SecIdentity
    let certificate: SecCertificate

    /// One per test process: generated once, never written to a keychain, deleted from disk as soon as it is read.
    static let shared: TestCertificate = {
        do { return try make() } catch { fatalError("Couldn't make the test certificate: \(error)") }
    }()

    /// A second certificate, for a host name the tests never dial.
    static let wrongHost: TestCertificate = {
        do { return try make(name: "mail.wrong-host.example.com") } catch { fatalError("Couldn't make the test certificate: \(error)") }
    }()

    static func make(name: String = "localhost") throws -> TestCertificate {
        let openssl = "/usr/bin/openssl"
        guard FileManager.default.isExecutableFile(atPath: openssl) else {
            throw TestFailure("/usr/bin/openssl is missing: the TLS tests need it to make a throwaway certificate.")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-imap-cert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pass = UUID().uuidString
        func run(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: openssl)
            p.arguments = args
            p.currentDirectoryURL = dir
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw TestFailure("openssl \(args.first ?? "") failed") }
        }
        try run(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "k.pem", "-out", "c.pem", "-days", "2",
                 "-subj", "/CN=\(name)", "-addext", name == "localhost" ? "subjectAltName=DNS:localhost,IP:127.0.0.1" : "subjectAltName=DNS:\(name)", "-addext", "extendedKeyUsage=serverAuth"])
        try run(["pkcs12", "-export", "-inkey", "k.pem", "-in", "c.pem", "-out", "id.p12", "-passout", "pass:\(pass)"])
        try run(["x509", "-in", "c.pem", "-outform", "DER", "-out", "c.der"])
        let p12 = try Data(contentsOf: dir.appendingPathComponent("id.p12"))
        let der = try Data(contentsOf: dir.appendingPathComponent("c.der"))
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, [kSecImportExportPassphrase: pass, kSecImportToMemoryOnly: true] as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let identityRef = first[kSecImportItemIdentity as String],
              let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
            throw TestFailure("Couldn't import the test certificate (\(status)).")
        }
        return TestCertificate(identity: identityRef as! SecIdentity, certificate: certificate)
    }
}

struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

extension TrustPolicy {
    /// Trusts only the given certificate, for the host the test dialled. Exists only in the test target.
    static func onlyTesting(_ certificate: SecCertificate) -> TrustPolicy {
        TrustPolicy { trust, host in
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
            SecTrustSetAnchorCertificates(trust, [certificate] as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
            var error: CFError?
            return SecTrustEvaluateWithError(trust, &error) ? nil : "test trust refused it"
        }
    }

    static var test: TrustPolicy { onlyTesting(TestCertificate.shared.certificate) }
}
#endif
