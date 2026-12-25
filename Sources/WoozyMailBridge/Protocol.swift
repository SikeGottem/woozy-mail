// Strongly typed JSON-RPC 2.0 envelopes, domain error codes, Sendable JSON value wrapper, ISO-8601 date formatting, and wire serializers for WoozyMailBridge.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

// MARK: - JSON-RPC 2.0 Identifiers & Envelopes

/// A JSON-RPC 2.0 request identifier (either integer or string).
public enum RPCID: Hashable, Sendable, Codable {
    case int(Int)
    case string(String)

    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if let number = try? box.decode(Int.self) {
            self = .int(number)
        } else if let text = try? box.decode(String.self) {
            self = .string(text)
        } else {
            throw DecodingError.typeMismatch(
                RPCID.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "JSON-RPC id must be an integer or string.")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .int(let value): try box.encode(value)
        case .string(let value): try box.encode(value)
        }
    }

    public var description: String {
        switch self {
        case .int(let value): String(value)
        case .string(let value): value
        }
    }
}

/// A strongly-typed, Sendable dynamic JSON value for JSON-RPC params, results, and error payloads.
public enum AnyCodable: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([AnyCodable])
    case object([String: AnyCodable])

    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() {
            self = .null
        } else if let value = try? box.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? box.decode(Int.self) {
            self = .int(value)
        } else if let value = try? box.decode(Double.self) {
            self = value.isFinite ? .double(value) : .null
        } else if let value = try? box.decode(String.self) {
            self = .string(value)
        } else if let value = try? box.decode([AnyCodable].self) {
            self = .array(value)
        } else if let value = try? box.decode([String: AnyCodable].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: box, debugDescription: "Unsupported JSON value.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .bool(let value): try box.encode(value)
        case .int(let value): try box.encode(value)
        case .double(let value):
            if value.isFinite { try box.encode(value) } else { try box.encodeNil() }
        case .string(let value): try box.encode(value)
        case .array(let value): try box.encode(value)
        case .object(let value): try box.encode(value)
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value) where value.isFinite && value.rounded() == value && value >= Double(Int.min) && value <= Double(Int.max):
            return Int(value)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var arrayValue: [AnyCodable]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: AnyCodable]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public subscript(_ key: String) -> AnyCodable? {
        guard case .object(let map) = self else { return nil }
        return map[key]
    }

    public var stringArrayValue: [String]? {
        guard case .array(let list) = self else { return nil }
        var out: [String] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let text = item.stringValue else { return nil }
            out.append(text)
        }
        return out
    }

    public var intArrayValue: [Int]? {
        guard case .array(let list) = self else { return nil }
        var out: [Int] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let number = item.intValue else { return nil }
            out.append(number)
        }
        return out
    }

    public static func optString(_ value: String?) -> AnyCodable {
        value.map(AnyCodable.string) ?? .null
    }

    public static func optInt(_ value: Int?) -> AnyCodable {
        value.map(AnyCodable.int) ?? .null
    }

    public static func optBool(_ value: Bool?) -> AnyCodable {
        value.map(AnyCodable.bool) ?? .null
    }

    public static func optDate(_ value: Date?) -> AnyCodable {
        value.map { .string(BridgeDates.format($0)) } ?? .null
    }

    public static func optURL(_ value: URL?) -> AnyCodable {
        value.map { .string($0.absoluteString) } ?? .null
    }

    /// Encodes any `Encodable` type into an `AnyCodable` tree using the bridge's ISO-8601 date strategy.
    public static func fromEncodable<T: Encodable>(_ value: T) throws -> AnyCodable {
        let data = try BridgeCodec.encoder.encode(value)
        return try BridgeCodec.decoder.decode(AnyCodable.self, from: data)
    }

    /// Decodes this JSON subtree into a strongly typed `Decodable`.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try BridgeCodec.encoder.encode(self)
        return try BridgeCodec.decoder.decode(type, from: data)
    }
}

extension AnyCodable: ExpressibleByNilLiteral {
    public init(nilLiteral: ()) { self = .null }
}

extension AnyCodable: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension AnyCodable: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self = .int(value) }
}

extension AnyCodable: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) { self = value.isFinite ? .double(value) : .null }
}

extension AnyCodable: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

extension AnyCodable: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: AnyCodable...) { self = .array(elements) }
}

extension AnyCodable: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, AnyCodable)...) {
        self = .object(Dictionary(uniqueKeysWithValues: elements))
    }
}

/// An inbound JSON-RPC 2.0 request (or notification when `id == nil`).
public struct RPCRequest: Hashable, Sendable, Codable {
    public var jsonrpc: String
    public var id: RPCID?
    public var method: String
    public var params: AnyCodable?

    public init(jsonrpc: String = "2.0", id: RPCID? = nil, method: String, params: AnyCodable? = nil) {
        self.jsonrpc = jsonrpc
        self.id = id
        self.method = method
        self.params = params
    }

    public var isNotification: Bool { id == nil }
}

/// A JSON-RPC 2.0 error object.
public struct RPCError: Hashable, Sendable, Codable {
    public var code: Int
    public var message: String
    public var data: AnyCodable?

    public init(code: Int, message: String, data: AnyCodable? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }
}

/// An outbound JSON-RPC 2.0 response matching an inbound request `id`.
public struct RPCResponse: Hashable, Sendable, Codable {
    public var jsonrpc: String
    public var id: RPCID?
    public var result: AnyCodable?
    public var error: RPCError?

    public init(id: RPCID?, result: AnyCodable) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = result
        self.error = nil
    }

    public init(id: RPCID?, error: RPCError) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = nil
        self.error = error
    }

    private enum CodingKeys: String, CodingKey { case jsonrpc, id, result, error }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(jsonrpc, forKey: .jsonrpc)
        if let id { try c.encode(id, forKey: .id) } else { try c.encodeNil(forKey: .id) }
        if let error {
            try c.encode(error, forKey: .error)
        } else {
            try c.encode(result ?? .null, forKey: .result)
        }
    }
}

/// A server-initiated JSON-RPC 2.0 push notification (carries no `id`).
public struct RPCNotification: Hashable, Sendable, Codable {
    public var jsonrpc: String
    public var method: String
    public var params: AnyCodable?

    public init(method: String, params: AnyCodable? = nil) {
        self.jsonrpc = "2.0"
        self.method = method
        self.params = params
    }
}

// MARK: - Standard & Domain Error Codes

public enum RPCErrorCode {
    public static let parseError = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let internalError = -32603
    public static let requestCancelled = -32800

    public static let notFound = -32001
    public static let offline = -32002
    public static let storeUnavailable = -32003
    public static let engineUnavailable = -32004
    public static let sendNotSent = -32010
    public static let sendUnknownMayHaveSent = -32011
    public static let sendNewerMessage = -32012
    public static let missingAttachmentCheck = -32013
    public static let attachmentTooLarge = -32014
    public static let accountBusySending = -32015
    public static let oauthRequired = -32016
    public static let guessedServersUnconfirmed = -32017
    public static let cannotEditGuestEvent = -32018
    public static let stepMoveRefused = -32019
    public static let undoConflict = -32020
    public static let stickyConflict = -32021
    public static let safetyViolation = -32022
}

/// Typed bridge error that converts directly into a scrubbed `RPCError`.
public struct BridgeRPCError: Error, Sendable {
    public var code: Int
    public var errorType: String
    public var message: String
    public var extra: [String: AnyCodable]

    public init(code: Int, errorType: String, message: String, extra: [String: AnyCodable] = [:]) {
        self.code = code
        self.errorType = errorType
        self.message = message
        self.extra = extra
    }

    public func toRPCError() -> RPCError {
        var payload = extra
        payload["errorType"] = .string(errorType)
        return RPCError(code: code, message: BridgeScrub.message(message), data: .object(payload))
    }

    public static func invalidParams(_ message: String) -> BridgeRPCError {
        BridgeRPCError(code: RPCErrorCode.invalidParams, errorType: "INVALID_PARAMS", message: message)
    }

    public static func notFound(_ message: String) -> BridgeRPCError {
        BridgeRPCError(code: RPCErrorCode.notFound, errorType: "NOT_FOUND", message: message)
    }

    public static func safetyViolation(_ message: String) -> BridgeRPCError {
        BridgeRPCError(code: RPCErrorCode.safetyViolation, errorType: "SAFETY_VIOLATION", message: message)
    }

    public static func storeUnavailable(_ message: String) -> BridgeRPCError {
        BridgeRPCError(code: RPCErrorCode.storeUnavailable, errorType: "STORE_UNAVAILABLE", message: message)
    }

    public static func engineUnavailable(_ message: String, status: EngineStatus? = nil) -> BridgeRPCError {
        var extra: [String: AnyCodable] = [:]
        if let status { extra["engineStatus"] = BridgeWire.engineStatus(status) }
        return BridgeRPCError(code: RPCErrorCode.engineUnavailable, errorType: "ENGINE_UNAVAILABLE", message: message, extra: extra)
    }
}

/// Scrubs error messages and diagnostic traces so passwords, bearer tokens, API keys, and raw email bodies never leak.
public enum BridgeScrub {
    private static let bearerRegex = try! NSRegularExpression(pattern: #"(?i)(bearer\s+)[A-Za-z0-9\-._~+/]+=*"#)
    private static let secretParamRegex = try! NSRegularExpression(pattern: #"(?i)(password|refresh_token|access_token|device_code|api_key|apikey|x-api-key|x-goog-api-key|client_secret)\s*[:=]\s*\S+"#)
    private static let providerKeyRegex = try! NSRegularExpression(pattern: #"\b(sk-(?:ant-|proj-|or-)?[A-Za-z0-9_\-]{12,}|gsk_[A-Za-z0-9_\-]{12,}|AIza[A-Za-z0-9_\-]{20,})\b"#)

    public static func message(_ raw: String) -> String {
        var text = raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let r1 = NSRange(text.startIndex..., in: text)
        text = bearerRegex.stringByReplacingMatches(in: text, range: r1, withTemplate: "$1<redacted>")
        let r2 = NSRange(text.startIndex..., in: text)
        text = secretParamRegex.stringByReplacingMatches(in: text, range: r2, withTemplate: "$1=<redacted>")
        let r3 = NSRange(text.startIndex..., in: text)
        text = providerKeyRegex.stringByReplacingMatches(in: text, range: r3, withTemplate: "<redacted-key>")
        if text.count > 400 { text = String(text.prefix(400)) + "…" }
        return text
    }

    /// Produces a scrubbed diagnostic string for an inbound RPC request, redacting credentials.
    public static func requestSummary(_ request: RPCRequest) -> String {
        let idStr = request.id?.description ?? "notify"
        return "rpc method=\(request.method) id=\(idStr)"
    }
}

// MARK: - Canonical ISO-8601 UTC Formatting & Compact NDJSON Codec

public enum BridgeDates {
    private static let lock = NSLock()
    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()
    nonisolated(unsafe) private static let plainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    public static func format(_ date: Date) -> String {
        lock.withLock { fractionalFormatter.string(from: date) }
    }

    public static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lock.withLock {
            fractionalFormatter.date(from: trimmed) ?? plainFormatter.date(from: trimmed)
        }
    }
}

public enum BridgeCodec {
    public static var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes]
        enc.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(BridgeDates.format(date))
        }
        return enc
    }

    public static var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = BridgeDates.parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(text)")
            }
            return date
        }
        return dec
    }

    /// Encodes a JSON-RPC frame as a single compact UTF-8 line (guaranteed no raw newlines).
    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }
}

// MARK: - Parameter Extraction Helpers

public enum RPCParams {
    public static func object(_ params: AnyCodable?) throws -> [String: AnyCodable] {
        guard let params else { return [:] }
        if case .null = params { return [:] }
        guard case .object(let dict) = params else {
            throw BridgeRPCError.invalidParams("Parameters must be a JSON object.")
        }
        return dict
    }

    public static func requiredString(_ key: String, in map: [String: AnyCodable]) throws -> String {
        guard let value = map[key]?.stringValue else {
            throw BridgeRPCError.invalidParams("Missing or invalid string parameter '\(key)'.")
        }
        return value
    }

    public static func requiredInt(_ key: String, in map: [String: AnyCodable]) throws -> Int {
        guard let value = map[key]?.intValue else {
            throw BridgeRPCError.invalidParams("Missing or invalid integer parameter '\(key)'.")
        }
        return value
    }

    public static func requiredBool(_ key: String, in map: [String: AnyCodable]) throws -> Bool {
        guard let value = map[key]?.boolValue else {
            throw BridgeRPCError.invalidParams("Missing or invalid boolean parameter '\(key)'.")
        }
        return value
    }

    public static func requiredDate(_ key: String, in map: [String: AnyCodable]) throws -> Date {
        let text = try requiredString(key, in: map)
        guard let date = BridgeDates.parse(text) else {
            throw BridgeRPCError.invalidParams("Parameter '\(key)' must be an ISO-8601 timestamp.")
        }
        return date
    }

    public static func optionalDate(_ key: String, in map: [String: AnyCodable]) throws -> Date? {
        guard let raw = map[key], !raw.isNull else { return nil }
        guard let text = raw.stringValue, let date = BridgeDates.parse(text) else {
            throw BridgeRPCError.invalidParams("Parameter '\(key)' must be an ISO-8601 timestamp.")
        }
        return date
    }
}

// MARK: - Domain Wire Serializers (§4.1 – §4.3)

public enum BridgeWire {
    public static func account(_ a: MailAccount) -> AnyCodable {
        .object([
            "id": .string(a.id),
            "email": .string(a.email),
            "kind": .string(a.kind.rawValue),
            "label": .string(a.label),
            "colorIndex": .int(a.colorIndex),
        ])
    }

    public static func address(_ a: MailAddress) -> AnyCodable {
        .object([
            "name": .optString(a.name),
            "email": .string(a.email),
            "displayName": .string(a.displayName),
        ])
    }

    public static func attachment(_ a: MailAttachment) -> AnyCodable {
        .object([
            "id": .string(a.id),
            "messageId": .string(a.messageID),
            "name": .string(AttachmentNames.safe(a.name)),
            "size": .int(a.size),
            "mimeType": .string(a.mimeType),
        ])
    }

    public static func message(_ m: MailMessage, hasHtml: Bool = false) -> AnyCodable {
        .object([
            "id": .string(m.id),
            "threadId": .string(m.threadID),
            "from": address(m.from),
            "to": .array(m.to.map(address)),
            "cc": .array(m.cc.map(address)),
            "replyTo": .array(m.replyTo.map(address)),
            "subject": .string(m.subject),
            "date": .string(BridgeDates.format(m.date)),
            "bodyText": .string(m.bodyText),
            "quotedText": .optString(m.quotedText),
            "snippet": .string(m.snippet),
            "isFromMe": .bool(m.isFromMe),
            "isAutomated": .bool(m.isAutomated),
            "hasHtml": .bool(hasHtml || m.bodyHTML != nil),
            "attachments": .array(m.attachments.map(attachment)),
            "listUnsubscribe": .optString(m.listUnsubscribe),
            "listUnsubscribePost": .optString(m.listUnsubscribePost),
        ])
    }

    public static func mailLabel(_ l: MailLabel) -> AnyCodable {
        .object([
            "id": .string(l.id),
            "accountId": .string(l.accountID),
            "key": .string(l.key),
            "name": .string(l.name),
            "colorHex": .optString(l.colorHex),
            "kind": .string(l.kind.rawValue),
            "isLocalOnly": .bool(l.isLocalOnly),
            "autoApply": .bool(l.autoApply),
            "aiRule": .optString(l.aiRule),
        ])
    }

    public static func thread(_ t: MailThread, htmlMessageIDs: Set<String> = []) -> AnyCodable {
        .object([
            "id": .string(t.id),
            "accountId": .string(t.accountID),
            "key": .string(t.key),
            "subject": .string(t.subject),
            "messages": .array(t.messages.map { message($0, hasHtml: htmlMessageIDs.contains($0.id)) }),
            "isUnread": .bool(t.isUnread),
            "isBulk": .bool(t.isBulk),
            "isStarred": .bool(t.isStarred),
            "isImportant": .bool(t.isImportant),
            "isReplied": .bool(t.isReplied),
            "hasAttachments": .bool(t.hasAttachments),
            "lastDate": .string(BridgeDates.format(t.lastDate)),
            "webUrl": .optURL(t.webURL),
            "labelIds": .array(t.labelIDs.map(AnyCodable.string)),
        ])
    }

    public static func deadline(_ d: BriefDeadline) -> AnyCodable {
        .object([
            "date": .string(d.date),
            "time": .optString(d.time),
            "quote": .string(d.quote),
        ])
    }

    public static func briefEvent(_ e: BriefEvent) -> AnyCodable {
        .object([
            "title": .string(e.title),
            "date": .string(e.date),
            "time": .optString(e.time),
            "endTime": .optString(e.endTime),
            "place": .optString(e.place),
            "quote": .string(e.quote),
            "source": .optURL(e.source),
        ])
    }

    public static func brief(_ b: Brief) -> AnyCodable {
        // v0.14.2 promo auto-fold guardrail: a low-importance promotional brief never reports kind == .needsYou.
        let effectiveKind: BriefKind = (b.label == .promo && b.importance == .low) ? .fyi : b.kind
        return .object([
            "threadKey": .string(b.threadKey),
            "messageId": .string(b.messageID),
            "kind": .string(effectiveKind.rawValue),
            "ask": .string(b.ask),
            "want": .string(b.want),
            "deadline": b.deadline.map(deadline) ?? .null,
            "directions": .array(b.directions.map(AnyCodable.string)),
            "task": .object([
                "title": .string(b.task.title),
                "project": .optString(b.task.project),
                "priority": .string(b.task.priority.rawValue),
            ]),
            "event": b.event.map(briefEvent) ?? .null,
            "label": .optString(b.label?.rawValue),
            "labelDisplayName": .optString(b.label?.displayName),
            "labelSymbol": .optString(b.label?.symbolName),
            "importance": .optString(b.importance?.rawValue),
            "noiseConfidence": b.noiseConfidence.map(AnyCodable.double) ?? .null,
            "needsReplyConfidence": b.needsReplyConfidence.map(AnyCodable.double) ?? .null,
            "suggestedLabels": .array((b.suggestedLabels ?? []).map {
                .object([
                    "labelId": .string($0.labelID),
                    "confidence": .double($0.confidence),
                    "autoApplied": .bool($0.autoApplied),
                ])
            }),
            "generatedAt": .string(BridgeDates.format(b.generatedAt)),
        ])
    }

    public static func taskLink(_ l: TaskLink) -> AnyCodable {
        .object([
            "threadKey": .string(l.threadKey),
            "taskId": .int(l.taskID),
            "title": .string(l.title),
            "project": .optString(l.project),
            "dueDate": .optString(l.dueDate),
            "done": .bool(l.done),
            "createdAt": .string(BridgeDates.format(l.createdAt)),
            "changeId": .optString(l.changeID),
        ])
    }

    public static func eventLink(_ l: EventLink) -> AnyCodable {
        .object([
            "threadKey": .string(l.threadKey),
            "created": .object([
                "id": .string(l.created.id),
                "calendarId": .string(l.created.calendarID),
                "accountEmail": .string(l.created.accountEmail),
                "webUrl": .optURL(l.created.webURL),
            ]),
            "event": briefEvent(l.event),
            "createdAt": .string(BridgeDates.format(l.createdAt)),
        ])
    }

    public static func snooze(_ s: Snooze) -> AnyCodable {
        .object([
            "threadKey": .string(s.threadKey),
            "until": .string(BridgeDates.format(s.until)),
            "snoozedAt": .string(BridgeDates.format(s.snoozedAt)),
            "woke": .bool(s.woke),
        ])
    }

    public static func followUp(_ f: FollowUp) -> AnyCodable {
        .object([
            "threadKey": .string(f.threadKey),
            "due": .string(BridgeDates.format(f.due)),
            "since": .string(BridgeDates.format(f.since)),
        ])
    }

    /// Returns the fresh brief for a row (matches newest incoming message, or latest message), applying the promo guardrail.
    public static func freshBrief(for row: InboxRow) -> Brief? {
        guard var brief = row.brief else { return nil }
        let targetID = row.thread.lastIncoming?.id ?? row.thread.lastMessage?.id
        if let targetID, brief.messageID != targetID { return nil }
        if brief.label == .promo && brief.importance == .low {
            brief.kind = .fyi
        }
        return brief
    }

    /// Evaluates macOS v0.14.2 smart auto-sort grouping and promo auto-fold guardrail for one inbox row.
    public static func classifyRow(
        _ row: InboxRow,
        smartAutoSort: Bool = true,
        promoAutoFold: Bool = true
    ) -> (group: String, promoAutoFolded: Bool) {
        if row.followUp != nil { return ("noReply", false) }
        if row.thread.isBulk && !row.thread.isStarred { return ("bulk", false) }
        guard let brief = freshBrief(for: row) else { return ("unread", false) }
        let foldEnabled = smartAutoSort && promoAutoFold && !row.thread.isStarred
        switch brief.kind {
        case .needsYou:
            if foldEnabled && brief.label == .promo && brief.importance == .low {
                return ("bulk", true)
            }
            return row.isHandled ? ("fyi", false) : ("needsYou", false)
        case .fyi:
            let isConfidentNoise: Bool = {
                if let conf = brief.noiseConfidence { return conf >= 0.80 }
                return brief.label == .promo || brief.importance == .low
            }()
            if foldEnabled && isConfidentNoise {
                return ("bulk", true)
            }
            return ("fyi", false)
        }
    }

    public static func inboxRow(
        _ row: InboxRow,
        handledMessageID: String? = nil,
        htmlMessageIDs: Set<String> = [],
        smartAutoSort: Bool = true,
        promoAutoFold: Bool = true
    ) -> AnyCodable {
        var enriched = row
        if let handledMessageID { enriched.handled = handledMessageID }
        let classification = classifyRow(enriched, smartAutoSort: smartAutoSort, promoAutoFold: promoAutoFold)
        let fresh = freshBrief(for: enriched)
        return .object([
            "id": .string(enriched.id),
            "thread": thread(enriched.thread, htmlMessageIDs: htmlMessageIDs),
            "account": account(enriched.account),
            "senderRule": enriched.senderRule.map { .string($0.rawValue) } ?? .null,
            "brief": enriched.brief.map(brief) ?? .null,
            "link": enriched.link.map(taskLink) ?? .null,
            "event": enriched.event.map(eventLink) ?? .null,
            "snooze": enriched.snooze.map(snooze) ?? .null,
            "followUp": enriched.followUp.map(followUp) ?? .null,
            "handled": .optString(enriched.handled),
            "isHandled": .bool(enriched.isHandled),
            "autoSortGroup": .string(classification.group),
            "promoAutoFolded": .bool(classification.promoAutoFolded),
            "smartLabel": .optString(fresh?.label?.rawValue),
            "importance": .optString(fresh?.importance?.rawValue),
        ])
    }

    public static func engineStatus(_ status: EngineStatus) -> AnyCodable {
        switch status {
        case .ready:
            return .object(["state": "ready"])
        case .signedOut(let fix):
            return .object(["state": "signedOut", "fix": .string(fix)])
        case .missing:
            return .object(["state": "missing"])
        case .failing(let message):
            return .object(["state": "failing", "message": .string(BridgeScrub.message(message))])
        }
    }

    public static func calendarInfo(_ info: CalendarInfo) -> AnyCodable {
        .object([
            "id": .string(info.id),
            "accountEmail": .string(info.accountEmail),
            "title": .string(info.title),
            "colorHex": .string(info.colorHex),
            "canEdit": .bool(info.canEdit),
            "isPrimary": .bool(info.isPrimary),
            "isSelected": .bool(info.isSelected),
        ])
    }

    public static func calendarEvent(_ event: CalendarEvent, calendarCanEdit: Bool) -> AnyCodable {
        .object([
            "id": .string(event.id),
            "eventId": .string(event.eventID),
            "calendarId": .string(event.calendarID),
            "accountEmail": .string(event.accountEmail),
            "title": .string(event.title),
            "start": .string(BridgeDates.format(event.start)),
            "end": .string(BridgeDates.format(event.end)),
            "isAllDay": .bool(event.isAllDay),
            "location": .optString(event.location),
            "notes": .optString(event.notes),
            "webUrl": .optURL(event.webURL),
            "isRecurring": .bool(event.isRecurring),
            "originalStart": .optString(event.originalStart),
            "isFree": .bool(event.isFree),
            "guestCount": .int(event.guestCount),
            "myResponse": .optString(event.myResponse),
            "meetingUrl": .optURL(event.meetingURL),
            "alertMinutes": .optInt(event.alertMinutes),
            "iCalUid": .optString(event.iCalUID),
            "recurringEventId": .optString(event.recurringEventID),
            "canChange": .bool(calendarCanEdit && event.guestCount == 0),
        ])
    }

    public static func invitation(_ invite: Invitation, myAnswer: InviteAnswer?) -> AnyCodable {
        .object([
            "kind": .string(invite.kind == .cancelled ? "cancelled" : "request"),
            "uid": .string(invite.uid),
            "title": .string(invite.title),
            "start": .optDate(invite.start),
            "end": .optDate(invite.end),
            "isAllDay": .bool(invite.isAllDay),
            "location": .optString(invite.location),
            "organizer": invite.organizer.map { p in
                AnyCodable.object(["name": .optString(p.name), "email": .string(p.email), "displayName": .string(p.displayName)])
            } ?? .null,
            "attendees": .array(invite.attendees.map { p in
                AnyCodable.object([
                    "name": .optString(p.name),
                    "email": .string(p.email),
                    "displayName": .string(p.displayName),
                    "answer": .optString(p.answer?.rawValue),
                ])
            }),
            "repeats": .bool(invite.repeats),
            "isCancelled": .bool(invite.isCancelled),
            "isUpdate": .bool(invite.isUpdate),
            "myAnswer": .optString(myAnswer?.rawValue),
        ])
    }

    public static func todoItem(
        _ item: TodoItem,
        status: String? = nil,
        priority: String = "medium",
        projectId: Int? = nil,
        recurring: String? = nil,
        description: String? = nil,
        originSender: String? = nil,
        originUrl: String? = nil,
        stickyNote: String? = nil
    ) -> AnyCodable {
        let resolvedStatus = status ?? (item.inProgress ? "in_progress" : "todo")
        return .object([
            "id": .int(item.id),
            "title": .string(item.title),
            "status": .string(resolvedStatus),
            "priority": .string(priority),
            "dueDate": .optString(item.dueDate),
            "dueTime": .optString(item.dueTime),
            "minutesLate": .optInt(item.minutesLate),
            "project": .optString(item.project),
            "projectId": .optInt(projectId),
            "inProgress": .bool(resolvedStatus == "in_progress"),
            "section": .optString(item.section),
            "estimatedMinutes": .optInt(item.estimatedMinutes),
            "untouchedDays": .optInt(item.untouchedDays),
            "recurring": .optString(recurring),
            "description": .optString(description),
            "originSender": .optString(originSender),
            "originUrl": .optString(originUrl),
            "stickyNote": .optString(stickyNote),
        ])
    }

    public static func projectSummary(_ p: ProjectSummary) -> AnyCodable {
        .object([
            "id": .int(p.id),
            "name": .string(p.name),
            "icon": .optString(p.icon),
            "color": .optString(p.color),
            "status": .string(p.status.rawValue),
            "openCount": .int(p.openCount),
            "doneCount": .int(p.doneCount),
            "nowTitle": .optString(p.nowTitle),
            "canStartCount": .int(p.canStartCount),
        ])
    }

    public static func projectStep(_ s: ProjectStep) -> AnyCodable {
        .object([
            "id": .int(s.id),
            "title": .string(s.title),
            "status": .string(s.status.rawValue),
            "priority": .string(s.priority),
            "dueDate": .optString(s.dueDate),
            "dueTime": .optString(s.dueTime),
            "sortOrder": .int(s.sortOrder),
            "after": .array(s.after.map(AnyCodable.int)),
            "isIdea": .bool(s.isIdea),
            "projectId": .optInt(s.projectID),
        ])
    }

    public static func externalStep(_ e: ExternalStep) -> AnyCodable {
        .object([
            "id": .int(e.id),
            "title": .string(e.title),
            "status": .string(e.status.rawValue),
            "projectName": .optString(e.projectName),
        ])
    }

    public static func projectDetail(_ d: ProjectDetail) -> AnyCodable {
        .object([
            "project": projectSummary(d.project),
            "steps": .array(d.steps.map(projectStep)),
            "external": .array(d.external.map(externalStep)),
        ])
    }

    public static func voiceProfile(_ p: VoiceProfile) -> AnyCodable {
        .object([
            "name": .string(p.name),
            "fullName": .string(p.fullName),
            "casualSignOff": .string(p.casualSignOff),
            "formalSignOff": .string(p.formalSignOff),
            "style": .string(p.style),
            "likeness": .string(p.likeness),
        ])
    }
}
