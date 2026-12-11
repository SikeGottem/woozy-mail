// Portable SHA-256 content digest for cache deduplication: uses CryptoKit when available and a pure-Swift RFC 6234 implementation otherwise.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Pure-Swift RFC 6234 / FIPS 180-4 SHA-256 implementation. Always compiled so tests on macOS can verify bit-for-bit parity with CryptoKit.
enum PureSHA256 {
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

    /// Computes the 32-byte SHA-256 digest of `data`.
    static func hash(_ data: Data) -> [UInt8] {
        hashDigest(data).bytes
    }

    /// Computes the SHA-256 digest of any `DataProtocol` directly as a 32-byte `ContentDigest`.
    static func hashDigest<D: DataProtocol>(_ data: D) -> ContentDigest {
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

        var w = [UInt32](repeating: 0, count: 64)
        func compress(_ block: UnsafePointer<UInt8>) {
            for i in 0..<16 {
                let j = i &* 4
                w[i] = (UInt32(block[j]) << 24)
                    | (UInt32(block[j &+ 1]) << 16)
                    | (UInt32(block[j &+ 2]) << 8)
                    | UInt32(block[j &+ 3])
            }
            for i in 16..<64 {
                let w15 = w[i &- 15]
                let w2 = w[i &- 2]
                let s0 = rotr(w15, 7) ^ rotr(w15, 18) ^ (w15 >> 3)
                let s1 = rotr(w2, 17) ^ rotr(w2, 19) ^ (w2 >> 10)
                w[i] = w[i &- 16] &+ s0 &+ w[i &- 7] &+ s1
            }

            var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
            for i in 0..<64 {
                let bigS1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ bigS1 &+ ch &+ k[i] &+ w[i]
                let bigS0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = bigS0 &+ maj

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h0 &+= a; h1 &+= b; h2 &+= c; h3 &+= d
            h4 &+= e; h5 &+= f; h6 &+= g; h7 &+= h
        }

        // Stream 64-byte blocks directly from each region to avoid copying large HTML payloads.
        var tail = [UInt8]()
        tail.reserveCapacity(128)
        var totalBytes: UInt64 = 0

        for region in data.regions {
            region.withUnsafeBytes { raw in
                guard let base = raw.baseAddress, raw.count > 0 else { return }
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                let count = raw.count
                totalBytes &+= UInt64(count)
                var offset = 0

                if !tail.isEmpty {
                    let take = min(64 - tail.count, count)
                    tail.append(contentsOf: UnsafeBufferPointer(start: ptr, count: take))
                    offset += take
                    if tail.count == 64 {
                        tail.withUnsafeBufferPointer { buf in
                            if let p = buf.baseAddress { compress(p) }
                        }
                        tail.removeAll(keepingCapacity: true)
                    }
                }

                while offset + 64 <= count {
                    compress(ptr.advanced(by: offset))
                    offset += 64
                }

                if offset < count {
                    tail.append(contentsOf: UnsafeBufferPointer(start: ptr.advanced(by: offset), count: count - offset))
                }
            }
        }

        // RFC 6234 padding: 0x80, zero bytes until length == 56 (mod 64), then 64-bit big-endian bit length.
        let bitLength = totalBytes &* 8
        tail.append(0x80)
        while (tail.count % 64) != 56 {
            tail.append(0)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            tail.append(UInt8((bitLength >> shift) & 0xff))
        }
        tail.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for offset in stride(from: 0, to: buf.count, by: 64) {
                compress(base.advanced(by: offset))
            }
        }

        return ContentDigest(h0: h0, h1: h1, h2: h2, h3: h3, h4: h4, h5: h5, h6: h6, h7: h7)
    }
}

/// A 32-byte SHA-256 content digest stored inline as eight big-endian 32-bit words (zero heap allocation).
struct ContentDigest: Equatable, Hashable, Sendable {
    let h0: UInt32
    let h1: UInt32
    let h2: UInt32
    let h3: UInt32
    let h4: UInt32
    let h5: UInt32
    let h6: UInt32
    let h7: UInt32

    init(h0: UInt32, h1: UInt32, h2: UInt32, h3: UInt32, h4: UInt32, h5: UInt32, h6: UInt32, h7: UInt32) {
        self.h0 = h0; self.h1 = h1; self.h2 = h2; self.h3 = h3
        self.h4 = h4; self.h5 = h5; self.h6 = h6; self.h7 = h7
    }

    init?(bytes: [UInt8]) {
        guard bytes.count == 32 else { return nil }
        self = bytes.withUnsafeBytes { Self(raw32: $0) }
    }

    private init(raw32 raw: UnsafeRawBufferPointer) {
        @inline(__always) func word(_ offset: Int) -> UInt32 {
            (UInt32(raw[offset]) << 24)
                | (UInt32(raw[offset + 1]) << 16)
                | (UInt32(raw[offset + 2]) << 8)
                | UInt32(raw[offset + 3])
        }
        self.init(
            h0: word(0), h1: word(4), h2: word(8), h3: word(12),
            h4: word(16), h5: word(20), h6: word(24), h7: word(28)
        )
    }

    /// Big-endian 32-byte digest representation.
    var bytes: [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(32)
        for word in [h0, h1, h2, h3, h4, h5, h6, h7] {
            out.append(UInt8((word >> 24) & 0xff))
            out.append(UInt8((word >> 16) & 0xff))
            out.append(UInt8((word >> 8) & 0xff))
            out.append(UInt8(word & 0xff))
        }
        return out
    }

    /// Lowercase 64-character hexadecimal string representation.
    var hexString: String {
        let hex: [UInt8] = Array("0123456789abcdef".utf8)
        var chars = [UInt8]()
        chars.reserveCapacity(64)
        for byte in bytes {
            chars.append(hex[Int(byte >> 4)])
            chars.append(hex[Int(byte & 0x0f)])
        }
        return String(decoding: chars, as: UTF8.self)
    }

    /// Computes the SHA-256 `ContentDigest` of `data`.
    static func sha256(_ data: Data) -> ContentDigest {
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        return digest.withUnsafeBytes { ContentDigest(raw32: $0) }
        #else
        return PureSHA256.hashDigest(data)
        #endif
    }

    /// Computes the SHA-256 `ContentDigest` of a UTF-8 `String` without copying contiguous backing storage.
    static func sha256(_ string: String) -> ContentDigest {
        if let fast = string.utf8.withContiguousStorageIfAvailable({ buf -> ContentDigest in
            let raw = UnsafeRawBufferPointer(buf)
            #if canImport(CryptoKit)
            let digest = SHA256.hash(data: raw)
            return digest.withUnsafeBytes { ContentDigest(raw32: $0) }
            #else
            return PureSHA256.hashDigest(raw)
            #endif
        }) {
            return fast
        }
        return sha256(Data(string.utf8))
    }
}
