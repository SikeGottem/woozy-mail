// Finds the event a page states in its JSON-LD structured data (schema.org Event and its kinds) and turns it into a BriefEvent in Sydney time.
import Foundation
import WoozyMailCore

enum StructuredEvent {
    static let titleLimit = 200
    static let placeLimit = 200
    /// How deep and how widely one block is searched, so a hostile block cannot make the search expensive.
    private static let depthLimit = 12
    private static let visitLimit = 5_000

    /// The first usable event across the page's blocks, in page order. A block that does not parse is skipped.
    static func event(in blocks: [String], source: URL) -> BriefEvent? {
        for block in blocks {
            guard let root = parse(block) else { continue }
            if let event = firstEvent(in: root, source: source) { return event }
        }
        return nil
    }

    /// Lenient JSON: strict first, then JSON5 (trailing commas, comments, single quotes), then with raw line breaks and tabs
    /// inside strings made spaces, which pages often leave in. Comment and CDATA wrappers around the block are removed.
    static func parse(_ raw: String) -> Any? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("<!--", "-->"), ("//<![CDATA[", "//]]>"), ("<![CDATA[", "]]>")] {
            if text.hasPrefix(open) { text = String(text.dropFirst(open.count)) }
            if text.hasSuffix(close) { text = String(text.dropLast(close.count)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }
        let data = Data(text.utf8)
        if let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) { return value }
        #if canImport(Darwin)
        if let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed, .json5Allowed]) { return value }
        #else
        if let cleaned = stripTrailingCommas(text).data(using: .utf8),
           let value = try? JSONSerialization.jsonObject(with: cleaned, options: [.fragmentsAllowed]) { return value }
        #endif
        var flattened = data
        var changed = false
        flattened.withUnsafeMutableBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for idx in bytes.indices {
                let c = bytes[idx]
                if c == 0x0D || c == 0x0A || c == 0x09 {
                    bytes[idx] = 0x20
                    changed = true
                }
            }
        }
        guard changed else { return nil }
        #if canImport(Darwin)
        return try? JSONSerialization.jsonObject(with: flattened, options: [.fragmentsAllowed, .json5Allowed])
        #else
        if let value = try? JSONSerialization.jsonObject(with: flattened, options: [.fragmentsAllowed]) { return value }
        if let flatText = String(data: flattened, encoding: .utf8),
           let cleaned = stripTrailingCommas(flatText).data(using: .utf8) {
            return try? JSONSerialization.jsonObject(with: cleaned, options: [.fragmentsAllowed])
        }
        return nil
        #endif
    }

    #if !canImport(Darwin)
    /// Converts common JSON5 constructs (block/line comments, single-quoted strings, and trailing commas before `}` or `]`)
    /// into strict RFC 8259 JSON for `swift-corelibs-foundation`.
    private static func stripTrailingCommas(_ input: String) -> String {
        // Step 1: strip // and /* */ comments and convert single-quoted strings to double-quoted strings.
        let chars = Array(input)
        var normalized: [Character] = []
        normalized.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                normalized.append(c)
                i += 1
                var escaped = false
                while i < chars.count {
                    let s = chars[i]
                    normalized.append(s)
                    i += 1
                    if escaped { escaped = false }
                    else if s == "\\" { escaped = true }
                    else if s == "\"" { break }
                }
            } else if c == "'" {
                normalized.append("\"")
                i += 1
                var escaped = false
                while i < chars.count {
                    let s = chars[i]
                    i += 1
                    if escaped {
                        if s == "'" { normalized.append("'") }
                        else { normalized.append("\\"); normalized.append(s) }
                        escaped = false
                    } else if s == "\\" {
                        escaped = true
                    } else if s == "'" {
                        normalized.append("\"")
                        break
                    } else if s == "\"" {
                        normalized.append("\\")
                        normalized.append("\"")
                    } else {
                        normalized.append(s)
                    }
                }
            } else if c == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                i = min(chars.count, i + 2)
                normalized.append(" ")
            } else if c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                i += 2
                while i < chars.count && chars[i] != "\n" && chars[i] != "\r" { i += 1 }
            } else {
                normalized.append(c)
                i += 1
            }
        }
        // Step 2: strip trailing commas before `}` or `]` outside double-quoted strings.
        var out: [Character] = []
        out.reserveCapacity(normalized.count)
        var inString = false
        var escaped = false
        i = 0
        while i < normalized.count {
            let c = normalized[i]
            if inString {
                out.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
            } else {
                if c == "\"" {
                    inString = true
                    out.append(c)
                } else if c == "," {
                    var j = i + 1
                    while j < normalized.count && normalized[j].isWhitespace { j += 1 }
                    if j < normalized.count && (normalized[j] == "}" || normalized[j] == "]") {
                        // Drop trailing comma.
                    } else {
                        out.append(c)
                    }
                } else {
                    out.append(c)
                }
            }
            i += 1
        }
        return String(out)
    }
    #endif

    /// Breadth first, so a top-level event (or one in `@graph`) is found before one nested inside another item, and the
    /// first of several is the one the page lists first.
    static func firstEvent(in root: Any, source: URL) -> BriefEvent? {
        var queue: [(value: Any, depth: Int)] = [(root, 0)]
        var index = 0
        while index < queue.count, index < visitLimit {
            let (value, depth) = queue[index]
            index += 1
            if let list = value as? [Any] {
                if depth < depthLimit { queue += list.prefix(max(0, visitLimit - queue.count)).map { ($0, depth + 1) } }
                continue
            }
            guard let item = value as? [String: Any] else { continue }
            if isEvent(item), let event = build(item, source: source) { return event }
            guard depth < depthLimit else { continue }
            if let graph = item["@graph"] { queue.append((graph, depth + 1)) }
            for key in item.keys.sorted() where key != "@graph" && queue.count < visitLimit {
                if let child = item[key], child is [Any] || child is [String: Any] { queue.append((child, depth + 1)) }
            }
        }
        return nil
    }

    /// `@type` names an Event or a kind of one: "Event", "MusicEvent", "schema:BusinessEvent", "https://schema.org/Event",
    /// alone or in a list.
    static func isEvent(_ item: [String: Any]) -> Bool {
        types(of: item).contains { $0 == "Event" || $0.hasSuffix("Event") }
    }

    private static func types(of item: [String: Any]) -> [String] {
        let raw: [String]
        switch item["@type"] {
        case let one as String: raw = [one]
        case let many as [Any]: raw = many.compactMap { $0 as? String }
        default: raw = []
        }
        return raw.map { type in
            var name = type.trimmingCharacters(in: .whitespaces)
            for prefix in ["https://schema.org/", "http://schema.org/", "schema:"] where name.lowercased().hasPrefix(prefix) {
                name = String(name.dropFirst(prefix.count))
            }
            return name
        }
    }

    /// Nil unless the item has a name and a start date that parses; the caller then moves on to the next candidate.
    static func build(_ item: [String: Any], source: URL) -> BriefEvent? {
        guard let rawName = string(item["name"]) else { return nil }
        let title = PageHTML.oneLine(rawName, limit: titleLimit)
        guard !title.isEmpty, let rawStart = string(item["startDate"]), let start = EventDates.parse(rawStart) else { return nil }

        var endTime: String?
        if let startTime = start.time, let rawEnd = string(item["endDate"]), let end = EventDates.parse(rawEnd),
           end.day == start.day, let finish = end.time, finish > startTime {
            endTime = finish
        }
        var place = location(item["location"])
        if place == nil, let mode = string(item["eventAttendanceMode"]), mode.hasSuffix("OnlineEventAttendanceMode") {
            place = "Online"
        }
        return BriefEvent(title: title, date: start.day, time: start.time, endTime: endTime, place: place,
                          quote: EventDates.quote(start), source: source)
    }

    // MARK: Place

    /// A place as one line: a plain string, a Place's name and address, or "Online" for a VirtualLocation. The first usable
    /// one when the page lists several.
    static func location(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            return nonEmpty(PageHTML.oneLine(text, limit: placeLimit))
        case let list as [Any]:
            return list.prefix(10).lazy.compactMap { location($0) }.first
        case let item as [String: Any]:
            if types(of: item).contains(where: { $0.hasSuffix("VirtualLocation") }) { return "Online" }
            let name = string(item["name"]).flatMap { nonEmpty(PageHTML.oneLine($0, limit: placeLimit)) }
            let address = address(item["address"])
            switch (name, address) {
            case let (name?, address?):
                // A venue often repeats its own name at the start of its address.
                let joined = address.lowercased().contains(name.lowercased()) ? address : "\(name), \(address)"
                return PageHTML.oneLine(joined, limit: placeLimit)
            case let (name?, nil): return name
            case let (nil, address?): return address
            case (nil, nil): return nil
            }
        default:
            return nil
        }
    }

    /// A string address, or a PostalAddress joined as "street, suburb, state postcode, country". A two-letter country code
    /// is left off; a country written out is kept.
    static func address(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            return nonEmpty(PageHTML.oneLine(text, limit: placeLimit))
        case let list as [Any]:
            return list.prefix(10).lazy.compactMap { address($0) }.first
        case let item as [String: Any]:
            func field(_ key: String) -> String? { string(item[key]).flatMap { nonEmpty(PageHTML.oneLine($0, limit: placeLimit)) } }
            let regionLine = [field("addressRegion"), field("postalCode")].compactMap { $0 }.joined(separator: " ")
            var country = field("addressCountry")
            if country == nil, let named = item["addressCountry"] as? [String: Any] {
                country = string(named["name"]).flatMap { nonEmpty(PageHTML.oneLine($0, limit: placeLimit)) }
            }
            if let code = country, code.count <= 3, code == code.uppercased() { country = nil }
            var parts: [String] = []
            for part in [field("streetAddress"), field("addressLocality"), nonEmpty(regionLine), country].compactMap({ $0 })
                where !parts.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                parts.append(part)
            }
            return nonEmpty(PageHTML.oneLine(parts.joined(separator: ", "), limit: placeLimit))
        default:
            return nil
        }
    }

    // MARK: Values

    /// A text value however the page wrote it: a string, the first string of a list, or an `@value` object.
    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text
        case let list as [Any]: return list.first.flatMap { string($0) }
        case let item as [String: Any]: return item["@value"] as? String
        default: return nil
        }
    }

    private static func nonEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }
}
