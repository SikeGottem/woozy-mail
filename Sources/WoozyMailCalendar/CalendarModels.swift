// The calendar data types the calendar view is built on, and the CalendarSource protocol that supplies them.
import Foundation
#if os(Windows)
import CWinSecurity
import WinSDK
#endif
import WoozyMailCore

/// One of the user's Google calendars.
public struct CalendarInfo: Codable, Hashable, Identifiable, Sendable {
    /// Google's calendar id.
    public var id: String
    /// The gog account this calendar was listed for.
    public var accountEmail: String
    public var title: String
    /// Like "#aabbcc".
    public var colorHex: String
    public var canEdit: Bool
    public var isPrimary: Bool
    /// Shown in Google Calendar's own list.
    public var isSelected: Bool

    public init(id: String, accountEmail: String, title: String, colorHex: String = "#888888", canEdit: Bool = true, isPrimary: Bool = false, isSelected: Bool = true) {
        self.id = id; self.accountEmail = accountEmail; self.title = title; self.colorHex = colorHex
        self.canEdit = canEdit; self.isPrimary = isPrimary; self.isSelected = isSelected
    }
}

/// One event, or one occurrence of a repeating event.
public struct CalendarEvent: Codable, Hashable, Identifiable, Sendable {
    /// Unique across calendars: "calendarID/eventID".
    public var id: String
    public var eventID: String
    public var calendarID: String
    public var accountEmail: String
    public var title: String
    public var start: Date
    /// For an all-day event this is Sydney midnight of the day after the last day, as Google has it.
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    /// Plain text.
    public var notes: String?
    public var webURL: URL?
    public var isRecurring: Bool
    /// The raw original start of an occurrence of a repeating event, needed to change just that occurrence.
    public var originalStart: String?
    public var isFree: Bool
    /// Attendees other than the user.
    public var guestCount: Int
    /// The user's own answer: accepted, declined, tentative or needsAction.
    public var myResponse: String?
    /// The video call to join (Google Meet, Zoom or Teams), if the event has one. Missing in caches from before it was read.
    public var meetingURL: URL?
    /// Minutes before the start that the event's own popup alert shows, when it sets one. Nil follows the calendar's default.
    public var alertMinutes: Int?
    /// Google's iCalUID: the UID an invitation email's calendar file carries, so the two can be matched. Missing in older caches.
    public var iCalUID: String? = nil
    /// For one time of a repeating event, Google's id of the whole series (`recurringEventId`): an answer to the whole series,
    /// or a change to this and later ones or all of them, goes to it. Missing in caches from before it was read.
    public var recurringEventID: String? = nil
    /// The same series id, by the name the series edits use.
    public var seriesID: String? {
        get { recurringEventID }
        set { recurringEventID = newValue }
    }

    public init(id: String, eventID: String, calendarID: String, accountEmail: String, title: String, start: Date, end: Date, isAllDay: Bool,
                location: String? = nil, notes: String? = nil, webURL: URL? = nil, isRecurring: Bool = false, originalStart: String? = nil,
                isFree: Bool = false, guestCount: Int = 0, myResponse: String? = nil, meetingURL: URL? = nil, alertMinutes: Int? = nil,
                seriesID: String? = nil) {
        self.id = id; self.eventID = eventID; self.calendarID = calendarID; self.accountEmail = accountEmail; self.title = title
        self.start = start; self.end = end; self.isAllDay = isAllDay; self.location = location; self.notes = notes; self.webURL = webURL
        self.isRecurring = isRecurring; self.originalStart = originalStart; self.isFree = isFree; self.guestCount = guestCount
        self.myResponse = myResponse; self.meetingURL = meetingURL; self.alertMinutes = alertMinutes; self.recurringEventID = seriesID
    }
}

/// How a new event repeats.
public enum RepeatRule: String, CaseIterable, Hashable, Sendable {
    case daily, weekdays, weekly, fortnightly, monthly, yearly

    /// "Every day", "Every weekday", for the form.
    public var words: String {
        switch self {
        case .daily: "Every day"
        case .weekdays: "Every weekday"
        case .weekly: "Every week"
        case .fortnightly: "Every 2 weeks"
        case .monthly: "Every month"
        case .yearly: "Every year"
        }
    }

    /// The rule as Google Calendar reads it.
    public var rrule: String {
        switch self {
        case .daily: "RRULE:FREQ=DAILY"
        case .weekdays: "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
        case .weekly: "RRULE:FREQ=WEEKLY"
        case .fortnightly: "RRULE:FREQ=WEEKLY;INTERVAL=2"
        case .monthly: "RRULE:FREQ=MONTHLY"
        case .yearly: "RRULE:FREQ=YEARLY"
        }
    }
}

/// When the event's alert shows. Nil is the calendar's own default.
public enum Reminder: String, CaseIterable, Hashable, Sendable {
    case tenMinutes, thirtyMinutes, hour, day

    public var words: String {
        switch self {
        case .tenMinutes: "10 minutes before"
        case .thirtyMinutes: "30 minutes before"
        case .hour: "1 hour before"
        case .day: "1 day before"
        }
    }

    /// gog's method:duration, always a popup.
    public var flag: String {
        switch self {
        case .tenMinutes: "popup:10m"
        case .thirtyMinutes: "popup:30m"
        case .hour: "popup:1h"
        case .day: "popup:1d"
        }
    }
}

/// What the user typed for a new or changed event.
public struct EventDraft: Hashable, Sendable {
    public var title: String
    public var start: Date
    /// For an all-day event, Sydney midnight of the day after the last day.
    public var end: Date
    public var isAllDay: Bool
    public var location: String
    public var notes: String
    /// New events only: a change to a repeating event goes to one occurrence, where a rule would misbehave.
    public var repeatRule: RepeatRule?
    /// Nil keeps the calendar's default (or, on a change, the event's own alert).
    public var reminder: Reminder?
    /// New events only: Google makes a Meet link.
    public var withMeet: Bool
    /// The time shows as free to others. On a change it is sent only when it differs from the event.
    public var showAsFree: Bool

    public init(title: String, start: Date, end: Date, isAllDay: Bool = false, location: String = "", notes: String = "",
                repeatRule: RepeatRule? = nil, reminder: Reminder? = nil, withMeet: Bool = false, showAsFree: Bool = false) {
        self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay; self.location = location; self.notes = notes
        self.repeatRule = repeatRule; self.reminder = reminder; self.withMeet = withMeet; self.showAsFree = showAsFree
    }
}

public protocol CalendarSource: Sendable {
    func calendars() async throws -> [CalendarInfo]
    /// Every event that overlaps [from, to) in the given calendars, sorted by start then title. Cancelled events are left out.
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent]
    /// Same as `events(in:from:to:)`, plus which calendars succeeded vs failed so partial failures never blank cached events.
    func fetchEvents(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> CalendarEventsBatch
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent
    /// Changes title, time, place and notes. For an occurrence of a repeating event, only that occurrence changes.
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent
    /// Changes when the event is and nothing else, for a drag, a resize and their Undo. The title, place and notes are not sent,
    /// so what Google holds for them (links, formatting, text past what this app reads) is never written over.
    func retime(_ event: CalendarEvent, start: Date, end: Date) async throws -> CalendarEvent
    /// For an occurrence of a repeating event, only that occurrence is deleted.
    func delete(_ event: CalendarEvent) async throws
    /// Sets the user's own answer to an event they were invited to: on every time it repeats when `wholeSeries`, else on this
    /// one. Only ever from an Accept, Maybe or Decline click, or its Undo.
    func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws

    /// Which of a repeating event's occurrences a change reaches: only this one, this and the ones after it, or all of them.
    /// A source that can't reach past one occurrence keeps the defaults in SeriesScope.swift.
    func scopes(for event: CalendarEvent) -> [SeriesScope]
    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent
    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws
}

/// Result of reading events across several calendars: distinguishes calendars that genuinely returned zero events from
/// calendars whose fetch failed, so callers can keep cached events for failed calendars instead of blanking them.
public struct CalendarEventsBatch: Sendable {
    public var events: [CalendarEvent]
    public var succeededCalendarIDs: Set<String>
    public var failedCalendarIDs: Set<String>
    public var firstError: String?

    public init(events: [CalendarEvent], succeededCalendarIDs: Set<String>, failedCalendarIDs: Set<String> = [], firstError: String? = nil) {
        self.events = events
        self.succeededCalendarIDs = succeededCalendarIDs
        self.failedCalendarIDs = failedCalendarIDs
        self.firstError = firstError
    }
}

public extension CalendarSource {
    /// Reads events and reports which calendars succeeded vs failed. Sources that don't override this treat all requested
    /// calendars as succeeded when `events(in:from:to:)` returns.
    func fetchEvents(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> CalendarEventsBatch {
        let found = try await events(in: calendars, from: from, to: to)
        return CalendarEventsBatch(events: found, succeededCalendarIDs: Set(calendars.map(\.id)))
    }

    /// A source with no way to answer (test stand-ins) says so.
    func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        throw MailError("This calendar can't take an answer from Woozy Mail.")
    }

    /// A source with no time-only write of its own (sample data, test stand-ins) changes the event with its other details as read.
    func retime(_ event: CalendarEvent, start: Date, end: Date) async throws -> CalendarEvent {
        try await update(event, to: EventDraft(title: event.title, start: start, end: end, isAllDay: event.isAllDay, location: event.location ?? "",
                                               notes: event.notes ?? "", showAsFree: event.isFree))
    }
}

/// The last calendars and events seen, kept in one JSON file so the calendar opens instantly on the next launch.
public struct CalendarSnapshot: Codable, Hashable, Sendable {
    public var calendars: [CalendarInfo]
    public var events: [CalendarEvent]
    public var from: Date
    public var to: Date
    public var fetchedAt: Date

    public init(calendars: [CalendarInfo], events: [CalendarEvent], from: Date, to: Date, fetchedAt: Date) {
        self.calendars = calendars; self.events = events; self.from = from; self.to = to; self.fetchedAt = fetchedAt
    }
}

/// The snapshot's file. Loading never throws; saving writes a private (0600) file in one atomic step.
public struct CalendarCacheFile: Sendable {
    let url: URL

    public init(url: URL) { self.url = url }

    /// Nil when the file is missing or can't be read.
    public func load() -> CalendarSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CalendarSnapshot.self, from: data)
    }

    public func save(_ snapshot: CalendarSnapshot) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written privately under a temporary name first, then renamed over the real file, so a reader never sees half a file.
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        #if os(Windows)
        try Self.writePrivatelyWindows(data, temporary: temporary, destination: url)
        #else
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw MailError("Couldn't save the calendar to this Mac.")
        }
        do {
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            if manager.fileExists(atPath: url.path) {
                _ = try manager.replaceItemAt(url, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: url)
            }
        } catch {
            try? manager.removeItem(at: temporary)
            throw error
        }
        #endif
    }

    #if os(Windows)
    /// Writes `data` to a sibling temp file with a protected owner-only DACL (`SE_DACL_PROTECTED`, matching POSIX 0600)
    /// and atomically replaces `destination` via `MoveFileExW`.
    private static func writePrivatelyWindows(_ data: Data, temporary: URL, destination: URL) throws {
        let tempPath = nativePath(of: temporary)
        let destPath = nativePath(of: destination)
        let tempW: [WCHAR] = Array(tempPath.utf16) + [0]
        let destW: [WCHAR] = Array(destPath.utf16) + [0]

        let sddl = currentUserSIDString().map { "D:P(A;;FA;;;\($0))(A;;FA;;;SY)" } ?? "D:P(A;;FA;;;OW)(A;;FA;;;SY)"
        let sddlW: [WCHAR] = Array(sddl.utf16) + [0]
        var securityDescriptor: PSECURITY_DESCRIPTOR?
        let sdOK: Bool = sddlW.withUnsafeBufferPointer { ptr in
            ConvertStringSecurityDescriptorToSecurityDescriptorW(ptr.baseAddress, DWORD(SDDL_REVISION_1), &securityDescriptor, nil)
        }
        guard sdOK, let sd = securityDescriptor else {
            throw MailError("Couldn't save the calendar to this PC.")
        }
        defer { LocalFree(sd) }

        var attrs = SECURITY_ATTRIBUTES()
        attrs.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        attrs.lpSecurityDescriptor = sd
        attrs.bInheritHandle = false

        let invalidHandle = HANDLE(bitPattern: -1)
        let genericWrite: DWORD = 0x4000_0000 // GENERIC_WRITE
        let handle: HANDLE? = tempW.withUnsafeBufferPointer { ptr in
            CreateFileW(ptr.baseAddress, genericWrite, 0, &attrs, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != invalidHandle else {
            throw MailError("Couldn't save the calendar to this PC.")
        }

        var handleOpen = true
        var writeSucceeded = false
        defer {
            if handleOpen { _ = CloseHandle(handle) }
            if !writeSucceeded {
                tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            }
        }

        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let remaining = raw.count - offset
                let chunkSize = DWORD(min(remaining, Int(DWORD.max)))
                var written: DWORD = 0
                let ok = WriteFile(handle, base.advanced(by: offset), chunkSize, &written, nil)
                guard ok, written > 0 else {
                    throw MailError("Couldn't save the calendar to this PC.")
                }
                offset += Int(written)
            }
        }
        guard FlushFileBuffers(handle) else {
            throw MailError("Couldn't save the calendar to this PC.")
        }
        handleOpen = false
        guard CloseHandle(handle) else {
            throw MailError("Couldn't save the calendar to this PC.")
        }

        let moveFlags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        let retryMs: [DWORD] = [10, 25, 50]
        var moved = false
        for attempt in 0...retryMs.count {
            moved = tempW.withUnsafeBufferPointer { src in
                destW.withUnsafeBufferPointer { dst in
                    MoveFileExW(src.baseAddress, dst.baseAddress, moveFlags)
                }
            }
            if moved { break }
            let code = GetLastError()
            if (code == DWORD(ERROR_ACCESS_DENIED) || code == DWORD(ERROR_SHARING_VIOLATION)), attempt < retryMs.count {
                Sleep(retryMs[attempt])
                continue
            }
            break
        }
        guard moved else {
            throw MailError("Couldn't save the calendar to this PC.")
        }
        writeSucceeded = true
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

    private static func nativePath(of url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { ptr in
            let raw = ptr.map { String(cString: $0) } ?? url.path
            var path = raw
            if path.count >= 3, path.first == "/" {
                let second = path[path.index(after: path.startIndex)]
                let third = path[path.index(path.startIndex, offsetBy: 2)]
                if second.isASCII && second.isLetter && third == ":" {
                    path.removeFirst()
                }
            }
            return path.replacingOccurrences(of: "/", with: "\\")
        }
    }
    #endif
}
