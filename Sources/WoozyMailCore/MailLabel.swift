// User-managed email labels, curated cross-theme palette, and hard safety guards blocking TRASH/SPAM/DRAFT mutations.
import Foundation

/// Whether a label is user-created or a provider system label.
public enum MailLabelKind: String, Codable, Hashable, Sendable {
    case user
    case system
}

/// How a mail provider persists user labels.
public enum MailLabelSyncMode: String, Codable, Hashable, Sendable {
    /// Synced directly with the mail provider (Gmail REST API, Outlook Graph categories, Gmail gog).
    case remote
    /// Synced via IMAP custom keywords when the server advertises PERMANENTFLAGS (\*), else local-only.
    case keywordsIfSupported
    /// Stored exclusively in Woozy Mail's local SQLite cache (never mutates remote folders).
    case localOnly
}

/// One user-managed email label scoped to a single mail account.
public struct MailLabel: Codable, Hashable, Identifiable, Sendable {
    /// Provider label ID (Gmail: "Label_123", Outlook: category display name, IMAP local: "$woozy_...").
    public var id: String
    /// Lowercased account email matching `MailAccount.id` and `MailThread.accountID`.
    public var accountID: String
    /// Human-readable display name (e.g. "Clients", "Finance/Tax").
    public var name: String
    /// Canonical "#RRGGBB" hex swatch from `MailLabelPalette` or Gmail/Outlook palette, or nil for theme default.
    public var colorHex: String?
    public var kind: MailLabelKind
    /// True when this label exists only in Woozy's local SQLite store (e.g. IMAP server without custom keywords).
    public var isLocalOnly: Bool

    /// Globally unique key across accounts: "<accountID>/<id>". Mirrors `MailThread.key`.
    public var key: String { "\(accountID)/\(id)" }

    public init(
        id: String,
        accountID: String,
        name: String,
        colorHex: String? = nil,
        kind: MailLabelKind = .user,
        isLocalOnly: Bool = false
    ) {
        self.id = id
        self.accountID = accountID.lowercased()
        self.name = name
        self.colorHex = Self.normalizedHex(colorHex)
        self.kind = kind
        self.isLocalOnly = isLocalOnly
    }

    /// Validates and lowercases "#rrggbb" hex strings; returns nil for malformed input.
    public static func normalizedHex(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let body = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard body.count == 6, body.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return "#\(body)"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        accountID = try c.decode(String.self, forKey: .accountID).lowercased()
        name = try c.decode(String.self, forKey: .name)
        colorHex = Self.normalizedHex(try c.decodeIfPresent(String.self, forKey: .colorHex))
        kind = try c.decodeIfPresent(MailLabelKind.self, forKey: .kind) ?? .user
        isLocalOnly = try c.decodeIfPresent(Bool.self, forKey: .isLocalOnly) ?? false
    }
}

/// One curated swatch compatible with Gmail's fixed label color table, Outlook's preset0–preset24, and all 20 Woozy themes.
public struct MailLabelSwatch: Hashable, Identifiable, Sendable {
    public var id: String { hex }
    public var name: String
    /// Canonical hex stored on `MailLabel.colorHex` and accepted verbatim as Gmail `backgroundColor`.
    public var hex: String
    /// Matching Gmail API `textColor` paired with `hex`.
    public var gmailTextHex: String
    /// Nearest Microsoft Graph `outlookCategory` preset name ("preset0"..."preset24").
    public var outlookPreset: String

    public init(name: String, hex: String, gmailTextHex: String, outlookPreset: String) {
        self.name = name
        self.hex = hex
        self.gmailTextHex = gmailTextHex
        self.outlookPreset = outlookPreset
    }
}

/// 12 official Gmail-accepted label swatches that also map cleanly to Outlook presets and Woozy themes.
public enum MailLabelPalette {
    public static let swatches: [MailLabelSwatch] = [
        MailLabelSwatch(name: "Crimson",  hex: "#cc3a21", gmailTextHex: "#ffffff", outlookPreset: "preset0"),
        MailLabelSwatch(name: "Coral",    hex: "#e66550", gmailTextHex: "#ffffff", outlookPreset: "preset1"),
        MailLabelSwatch(name: "Amber",    hex: "#eaa041", gmailTextHex: "#ffffff", outlookPreset: "preset2"),
        MailLabelSwatch(name: "Gold",     hex: "#f2c960", gmailTextHex: "#000000", outlookPreset: "preset3"),
        MailLabelSwatch(name: "Emerald",  hex: "#16a766", gmailTextHex: "#ffffff", outlookPreset: "preset4"),
        MailLabelSwatch(name: "Teal",     hex: "#2da2bb", gmailTextHex: "#ffffff", outlookPreset: "preset5"),
        MailLabelSwatch(name: "Sage",     hex: "#43d692", gmailTextHex: "#094228", outlookPreset: "preset6"),
        MailLabelSwatch(name: "Cobalt",   hex: "#4986e7", gmailTextHex: "#ffffff", outlookPreset: "preset7"),
        MailLabelSwatch(name: "Indigo",   hex: "#653e9b", gmailTextHex: "#ffffff", outlookPreset: "preset8"),
        MailLabelSwatch(name: "Violet",   hex: "#a479e2", gmailTextHex: "#ffffff", outlookPreset: "preset9"),
        MailLabelSwatch(name: "Rose",     hex: "#f691b3", gmailTextHex: "#994a64", outlookPreset: "preset10"),
        MailLabelSwatch(name: "Slate",    hex: "#666666", gmailTextHex: "#ffffff", outlookPreset: "preset12"),
    ]

    /// Snaps an arbitrary "#rrggbb" hex to the nearest Gmail-supported swatch via Euclidean RGB distance.
    public static func nearestSwatch(for hex: String?) -> MailLabelSwatch? {
        guard let normalized = MailLabel.normalizedHex(hex), let rgb = parseRGB(normalized) else { return nil }
        if let exact = swatches.first(where: { $0.hex == normalized }) { return exact }
        return swatches.min { a, b in
            distanceSquared(rgb, parseRGB(a.hex) ?? (0, 0, 0)) < distanceSquared(rgb, parseRGB(b.hex) ?? (0, 0, 0))
        }
    }

    /// Maps Microsoft Graph preset strings ("preset0"..."preset24") to hex colors.
    public static func hex(forOutlookPreset preset: String?) -> String? {
        guard let key = preset?.lowercased() else { return nil }
        let map: [String: String] = [
            "preset0": "#cc3a21", "preset1": "#e66550", "preset2": "#eaa041", "preset3": "#f2c960",
            "preset4": "#16a766", "preset5": "#2da2bb", "preset6": "#43d692", "preset7": "#4986e7",
            "preset8": "#653e9b", "preset9": "#a479e2", "preset10": "#f691b3", "preset11": "#666666",
            "preset12": "#666666", "preset13": "#4986e7", "preset14": "#16a766", "preset15": "#cc3a21",
            "preset16": "#e66550", "preset17": "#eaa041", "preset18": "#f2c960", "preset19": "#16a766",
            "preset20": "#2da2bb", "preset21": "#4986e7", "preset22": "#653e9b", "preset23": "#a479e2",
            "preset24": "#f691b3",
        ]
        return map[key]
    }

    private static func parseRGB(_ hex: String) -> (Int, Int, Int)? {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let val = Int(s, radix: 16) else { return nil }
        return ((val >> 16) & 0xFF, (val >> 8) & 0xFF, val & 0xFF)
    }

    private static func distanceSquared(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Int {
        let dr = a.0 - b.0, dg = a.1 - b.1, db = a.2 - b.2
        return dr * dr + dg * dg + db * db
    }
}

/// Hard safety violation raised whenever any caller attempts to mutate TRASH, SPAM, or DRAFT labels.
/// Mapped unconditionally to JSON-RPC `-32022` (`SAFETY_VIOLATION`) in `WoozyMailBridge`.
public struct MailLabelSafetyError: Error, LocalizedError, Hashable, Sendable {
    public var message: String
    public var forbiddenLabelID: String
    public init(_ message: String, forbiddenLabelID: String) {
        self.message = message
        self.forbiddenLabelID = forbiddenLabelID
    }
    public var errorDescription: String? { message }
}

/// Central safety & normalization rules shared by Core, Providers, Service, and Bridge.
public enum MailLabelSafety {
    /// Destructive/sensitive system labels strictly forbidden from any label mutation (JSON-RPC -32022).
    public static let forbiddenSafetyIDs: Set<String> = [
        "TRASH", "BIN", "SPAM", "JUNK", "DRAFT", "DRAFTS",
        "DELETED", "\\DELETED", "DELETED ITEMS", "JUNK EMAIL",
    ]

    /// System labels managed by dedicated Woozy Mail actions (`archive`, `markRead`, `setStarred`), never user label APIs.
    public static let reservedSystemIDs: Set<String> = [
        "INBOX", "SENT", "UNREAD", "STARRED", "IMPORTANT", "CHAT",
        "CATEGORY_PERSONAL", "CATEGORY_SOCIAL", "CATEGORY_PROMOTIONS",
        "CATEGORY_UPDATES", "CATEGORY_FORUMS",
        "\\SEEN", "\\FLAGGED", "\\ANSWERED", "\\DRAFT", "\\RECENT",
    ]

    /// True if `id` is a provider system label that must not be stored in `MailThread.labelIDs` or shown as a user label pill.
    public static func isSystemLabelID(_ id: String) -> Bool {
        let upper = id.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper.isEmpty { return true }
        if upper.hasPrefix("CATEGORY_") { return true }
        if upper.hasPrefix("\\") { return true }
        return forbiddenSafetyIDs.contains(upper) || reservedSystemIDs.contains(upper)
    }

    /// True if `id` violates the zero-delete/zero-trash/no-draft-mutation safety invariant (-32022).
    public static func isForbiddenSafetyLabel(_ id: String) -> Bool {
        let upper = id.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return forbiddenSafetyIDs.contains(upper)
    }

    /// Validates user-label `add` and `remove` arrays before any cache or provider mutation.
    /// - Throws `MailLabelSafetyError` (maps to `-32022 SAFETY_VIOLATION`) for TRASH/SPAM/DRAFT.
    /// - Throws `MailError` for reserved system labels, empty IDs, or control characters.
    public static func validateMutation(add: [String], remove: [String]) throws {
        for raw in add + remove {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw MailError("Label ID cannot be empty.")
            }
            if isForbiddenSafetyLabel(trimmed) {
                throw MailLabelSafetyError(
                    "Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.",
                    forbiddenLabelID: trimmed
                )
            }
            if isSystemLabelID(trimmed) {
                throw MailError("System label '\(trimmed)' cannot be changed here. Use Archive, Star, or Mark as unread instead.")
            }
            if raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
                throw MailError("Label ID contains invalid control characters.")
            }
        }
    }

    /// Validates a user-entered label name (for create/rename). Rejects reserved names and control characters.
    public static func validateLabelName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw MailError("Enter a label name.") }
        guard name.count <= 80 else { throw MailError("Label name must be 80 characters or fewer.") }
        guard !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw MailError("Label name contains invalid characters.")
        }
        if isForbiddenSafetyLabel(name) {
            throw MailLabelSafetyError(
                "'\(name)' is a reserved mailbox folder and cannot be created as a label.",
                forbiddenLabelID: name
            )
        }
        if isSystemLabelID(name) {
            throw MailError("'\(name)' is a reserved system label name.")
        }
        return name
    }

    /// Deduplicates, filters out system/forbidden IDs, and returns deterministic sorted user label IDs.
    public static func normalizeUserLabelIDs(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for id in raw {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isSystemLabelID(trimmed), seen.insert(trimmed).inserted else { continue }
            out.append(trimmed)
        }
        return out.sorted()
    }
}
