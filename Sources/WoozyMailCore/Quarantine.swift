// Marks a file fetched from an email as downloaded from the internet (com.apple.quarantine on macOS, NTFS :Zone.Identifier on Windows), so the OS checks it before opening.
import Foundation
#if canImport(CoreServices)
import CoreServices
#elseif os(Windows)
import WinSDK
#endif

public enum Quarantine {
    static let windowsZoneStreamSuffix = ":Zone.Identifier"
    static let windowsZonePayload = "[ZoneTransfer]\r\nZoneId=3\r\n"

    /// Builds the Windows NTFS Alternate Data Stream path (`<path>:Zone.Identifier`), rejecting paths that
    /// already contain a stream separator (`:`) after an optional drive-letter prefix.
    static func windowsZoneStreamPath(forNativePath base: String) throws -> String {
        guard !base.isEmpty else {
            throw MailError("Attachment path is empty.")
        }
        let afterDrive: Substring
        if base.count >= 2 {
            let first = base.startIndex
            let second = base.index(after: first)
            if base[first].isASCII, base[first].isLetter, base[second] == ":" {
                afterDrive = base[base.index(after: second)...]
            } else {
                afterDrive = Substring(base)
            }
        } else {
            afterDrive = Substring(base)
        }
        guard !afterDrive.contains(":") else {
            throw MailError("Attachment path contains an invalid stream separator.")
        }
        return base + windowsZoneStreamSuffix
    }

    /// True when the contents of a Windows `:Zone.Identifier` stream mark the file as Internet (3) or Restricted (4)
    /// inside the `[ZoneTransfer]` section.
    static func containsWindowsInternetZone(_ text: String) -> Bool {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var inZoneTransfer = false
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces).lowercased()
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inZoneTransfer = (line == "[zonetransfer]")
                continue
            }
            guard inZoneTransfer else { continue }
            if let equals = line.firstIndex(of: "=") {
                let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                if key == "zoneid", let zoneID = Int(value), zoneID >= 3 {
                    return true
                }
            }
        }
        return false
    }

    /// Sets the quarantine properties on `url`, naming Woozy Mail as the app that got it on macOS
    /// or attaching the Windows NTFS Mark-of-the-Web (`:Zone.Identifier` with `ZoneId=3`).
    /// Throws when quarantine could not be applied on platforms that enforce it.
    public static func mark(_ url: URL) throws {
        #if canImport(CoreServices)
        let properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Woozy Mail",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineTimeStampKey as String: Date(),
        ]
        try (url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
        #elseif os(Windows)
        let base = url.nativeFilePath
        guard FileManager.default.fileExists(atPath: base) else {
            throw MailError("Could not quarantine attachment because the file does not exist.")
        }
        let adsPath = try windowsZoneStreamPath(forNativePath: base)
        let created: HANDLE? = adsPath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ),
                nil,
                DWORD(CREATE_ALWAYS),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else {
            throw MailError("Could not quarantine attachment (Win32 error \(GetLastError())).")
        }
        defer { _ = CloseHandle(handle) }
        let bytes = Array(windowsZonePayload.utf8)
        var totalWritten = 0
        while totalWritten < bytes.count {
            var written: DWORD = 0
            let remaining = bytes.count - totalWritten
            let ok = bytes.withUnsafeBytes { raw -> Bool in
                guard let basePtr = raw.baseAddress else { return false }
                return WriteFile(handle, basePtr.advanced(by: totalWritten), DWORD(remaining), &written, nil)
            }
            guard ok, written > 0 else {
                throw MailError("Could not write attachment quarantine data (Win32 error \(GetLastError())).")
            }
            totalWritten += Int(written)
        }
        #else
        // Safe fallback on platforms without Apple quarantine or Windows NTFS Mark-of-the-Web.
        _ = url
        #endif
    }

    /// True when the file carries the quarantine mark.
    public static func isMarked(_ url: URL) -> Bool {
        #if canImport(CoreServices)
        return getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
        #elseif os(Windows)
        guard let adsPath = try? windowsZoneStreamPath(forNativePath: url.nativeFilePath) else { return false }
        let opened: HANDLE? = adsPath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_READ),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle = opened, handle != INVALID_HANDLE_VALUE else { return false }
        defer { _ = CloseHandle(handle) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var readCount: DWORD = 0
        let ok = ReadFile(handle, &buffer, DWORD(buffer.count), &readCount, nil)
        guard ok, readCount > 0 else { return false }
        let text = String(decoding: buffer[0..<Int(readCount)], as: UTF8.self)
        return containsWindowsInternetZone(text)
        #else
        return false
        #endif
    }
}
