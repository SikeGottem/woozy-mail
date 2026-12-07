// Marks a file fetched from an email as downloaded from the internet (the com.apple.quarantine flag), so macOS checks it with Gatekeeper before it is opened.
import CoreServices
import Foundation

public enum Quarantine {
    /// Sets the quarantine properties on `url`, naming Woozy Mail as the app that got it. Throws when they could not be set.
    public static func mark(_ url: URL) throws {
        let properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Woozy Mail",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineTimeStampKey as String: Date(),
        ]
        try (url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
    }

    /// True when the file carries the quarantine flag.
    public static func isMarked(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
    }
}
