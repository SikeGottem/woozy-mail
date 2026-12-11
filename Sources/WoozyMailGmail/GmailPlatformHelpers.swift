// Cross-platform helpers for WoozyMailGmail: Win32 atomic file writes (avoiding Data.write(.atomic) on Windows), pure-Swift SHA-256 for PKCE, and Bool/NSNumber-safe JSON extractors.
import Foundation
#if os(Windows)
import CWinSecurity
import WinSDK
#endif
import WoozyMailCore

/// Writes files atomically without using `Data.write(to:options:.atomic)` on Windows (which leaves `.dat.nosync*` files or throws Win32 sharing violations).
enum GmailAtomicFile {
    static func write(_ data: Data, to destination: URL, privatePermissions: Bool = false) throws {
        let parent = destination.deletingLastPathComponent()
        let manager = FileManager.default
        #if os(Windows)
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        try writeAtomicallyWindows(data, to: destination, privatePermissions: privatePermissions)
        #else
        if privatePermissions {
            try manager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        let temp = parent.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        let attrs: [FileAttributeKey: Any]? = privatePermissions ? [.posixPermissions: 0o600] : nil
        guard manager.createFile(atPath: temp.path, contents: data, attributes: attrs) else {
            throw MailError("Could not write \(destination.lastPathComponent).")
        }
        defer { try? manager.removeItem(at: temp) }
        if privatePermissions {
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        }
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temp)
        } else {
            try manager.moveItem(at: temp, to: destination)
        }
        #endif
    }

    /// Writes a brand-new unique file directly (e.g. a `.part` temp attachment before quarantine + publish), avoiding `.atomic`.
    static func writeNewFile(_ data: Data, to destination: URL) throws {
        #if os(Windows)
        let destW: [WCHAR] = Array(GmailGogProvider.nativePath(for: destination).utf16) + [0]
        try writeFileHandleWindows(data, toWidePath: destW, securityDescriptor: nil, label: destination.lastPathComponent)
        #else
        try data.write(to: destination)
        #endif
    }

    #if os(Windows)
    private static func writeAtomicallyWindows(_ data: Data, to destination: URL, privatePermissions: Bool) throws {
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        let tempW: [WCHAR] = Array(GmailGogProvider.nativePath(for: temp).utf16) + [0]
        let destW: [WCHAR] = Array(GmailGogProvider.nativePath(for: destination).utf16) + [0]

        var securityDescriptor: PSECURITY_DESCRIPTOR?
        if privatePermissions {
            let sddl = currentUserSIDString().map { "D:P(A;;FA;;;\($0))(A;;FA;;;SY)" } ?? "D:P(A;;FA;;;OW)(A;;FA;;;SY)"
            let sddlW: [WCHAR] = Array(sddl.utf16) + [0]
            let ok: Bool = sddlW.withUnsafeBufferPointer { ptr in
                ConvertStringSecurityDescriptorToSecurityDescriptorW(ptr.baseAddress, DWORD(SDDL_REVISION_1), &securityDescriptor, nil)
            }
            guard ok, securityDescriptor != nil else {
                throw MailError("Could not write \(destination.lastPathComponent) privately.")
            }
        }
        defer {
            if let sd = securityDescriptor {
                LocalFree(sd)
            }
        }

        try writeFileHandleWindows(data, toWidePath: tempW, securityDescriptor: securityDescriptor, label: destination.lastPathComponent)

        let moveFlags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        let retryMs: [DWORD] = [15, 30, 60, 100, 150]
        var lastError: DWORD = 0
        for attempt in 0...retryMs.count {
            let moved: Bool = tempW.withUnsafeBufferPointer { src in
                destW.withUnsafeBufferPointer { dst in
                    MoveFileExW(src.baseAddress, dst.baseAddress, moveFlags)
                }
            }
            if moved { return }
            lastError = GetLastError()
            if (lastError == DWORD(ERROR_SHARING_VIOLATION) || lastError == DWORD(ERROR_ACCESS_DENIED)),
               attempt < retryMs.count {
                Sleep(retryMs[attempt])
                continue
            }
            break
        }
        tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
        throw MailError("Couldn't save \(destination.lastPathComponent) (Win32 error \(lastError)).")
    }

    private static func writeFileHandleWindows(
        _ data: Data,
        toWidePath pathW: [WCHAR],
        securityDescriptor: PSECURITY_DESCRIPTOR?,
        label: String
    ) throws {
        let invalidHandle = HANDLE(bitPattern: -1)
        let genericWrite: DWORD = 0x4000_0000 // GENERIC_WRITE
        var attrs = SECURITY_ATTRIBUTES()
        attrs.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        attrs.lpSecurityDescriptor = securityDescriptor
        attrs.bInheritHandle = false

        let created: HANDLE? = pathW.withUnsafeBufferPointer { ptr in
            if securityDescriptor != nil {
                return CreateFileW(ptr.baseAddress, genericWrite, 0, &attrs, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            }
            return CreateFileW(ptr.baseAddress, genericWrite, 0, nil, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle = created, handle != invalidHandle else {
            throw MailError("Couldn't write \(label) (Win32 error \(GetLastError())).")
        }

        var handleOpen = true
        var succeeded = false
        defer {
            if handleOpen { _ = CloseHandle(handle) }
            if !succeeded {
                pathW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            }
        }

        if !data.isEmpty {
            try data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else {
                    throw MailError("Couldn't write \(label).")
                }
                var offset = 0
                while offset < raw.count {
                    let chunk = min(raw.count - offset, 64 * 1024)
                    var written: DWORD = 0
                    let ok = WriteFile(handle, base.advanced(by: offset), DWORD(chunk), &written, nil)
                    guard ok, written > 0 else {
                        throw MailError("Couldn't write \(label) (Win32 error \(GetLastError())).")
                    }
                    offset += Int(written)
                }
            }
        }
        guard FlushFileBuffers(handle) else {
            throw MailError("Couldn't flush \(label) (Win32 error \(GetLastError())).")
        }
        handleOpen = false
        guard CloseHandle(handle) else {
            throw MailError("Couldn't close \(label) (Win32 error \(GetLastError())).")
        }
        succeeded = true
    }

    private static func currentUserSIDString() -> String? {
        var token: HANDLE?
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var needed: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &needed)
        guard needed > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(needed))
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            GetTokenInformation(token, TokenUser, raw.baseAddress, needed, &needed)
        }
        guard ok else { return nil }
        return buffer.withUnsafeBytes { raw -> String? in
            guard raw.count >= MemoryLayout<TOKEN_USER>.size else { return nil }
            let tokenUser = raw.loadUnaligned(as: TOKEN_USER.self)
            var sidText: LPWSTR?
            guard ConvertSidToStringSidW(tokenUser.User.Sid, &sidText), let sidText else { return nil }
            defer { LocalFree(sidText) }
            return String(decodingCString: sidText, as: UTF16.self)
        }
    }
    #endif
}

/// Pure-Swift RFC 6234 / FIPS 180-4 SHA-256 for PKCE S256 on platforms without CryptoKit (e.g. Windows).
/// Always compiled so tests on macOS verify bit-for-bit parity with CryptoKit and RFC 7636 test vectors.
enum GooglePortableSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func hash(_ data: Data) -> Data {
        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19

        @inline(__always) func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
            (x >> n) | (x << (32 - n))
        }

        var padded = Array(data)
        let bitLength = UInt64(padded.count) &* 8
        padded.append(0x80)
        while (padded.count % 64) != 56 {
            padded.append(0)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLength >> shift) & 0xff))
        }

        var w = [UInt32](repeating: 0, count: 64)
        for offset in stride(from: 0, to: padded.count, by: 64) {
            for i in 0..<16 {
                let j = offset + i * 4
                w[i] = (UInt32(padded[j]) << 24)
                    | (UInt32(padded[j + 1]) << 16)
                    | (UInt32(padded[j + 2]) << 8)
                    | UInt32(padded[j + 3])
            }
            for i in 16..<64 {
                let w15 = w[i - 15]
                let w2 = w[i - 2]
                let s0 = rotr(w15, 7) ^ rotr(w15, 18) ^ (w15 >> 3)
                let s1 = rotr(w2, 17) ^ rotr(w2, 19) ^ (w2 >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
            for i in 0..<64 {
                let bigS1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ bigS1 &+ ch &+ k[i] &+ w[i]
                let bigS0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = bigS0 &+ maj

                h = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }

            h0 &+= a; h1 &+= b; h2 &+= c; h3 &+= d
            h4 &+= e; h5 &+= f; h6 &+= g; h7 &+= h
        }

        var out = [UInt8]()
        out.reserveCapacity(32)
        for word in [h0, h1, h2, h3, h4, h5, h6, h7] {
            out.append(UInt8((word >> 24) & 0xff))
            out.append(UInt8((word >> 16) & 0xff))
            out.append(UInt8((word >> 8) & 0xff))
            out.append(UInt8(word & 0xff))
        }
        return Data(out)
    }
}

/// Safe JSON scalar extraction guarding against swift-corelibs-foundation's Windows `NSNumber`/`Bool` bridging traps.
enum GmailJSON {
    static func int(_ value: Any?) -> Int? {
        guard let value else { return nil }
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
        return nil
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Int.self, let i = value as? Int { return i }
        if type(of: value) == Double.self, let d = value as? Double, d.isFinite { return Int(d) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode != "B" && typeCode != "c" { return number.intValue }
        }
        return nil
        #endif
    }

    static func bool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        if type(of: value) == Bool.self, let b = value as? Bool { return b }
        return nil
        #else
        if type(of: value) == Bool.self, let b = value as? Bool { return b }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode == "B" || typeCode == "c" { return number.boolValue }
        }
        return nil
        #endif
    }
}
