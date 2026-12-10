// One calendar source over every connected Google account: lists each account's calendars, reads each calendar through its own account, and sends a change to the account the calendar belongs to.
import Foundation
import WoozyMailCore

/// The calendar column for several Google accounts. Each account has its own source (one `gog --account` each); this one merges
/// them. A calendar shared into two accounts (a holiday calendar, a friend's) has the same Google id in both and is listed once,
/// under the first account, so its events never show twice. One account that fails doesn't hide the others; only when every
/// account fails is the first reason thrown.
public struct AccountsCalendarSource: CalendarSource {
    /// The account emails, in the order their calendars are listed.
    public let accounts: [String]
    private let make: @Sendable (String) -> any CalendarSource

    public init(accounts: [String], make: @escaping @Sendable (String) -> any CalendarSource) {
        var seen = Set<String>()
        self.accounts = accounts.filter { seen.insert($0.lowercased()).inserted }
        self.make = make
    }

    /// The live one: gog for each account.
    public init(accounts: [String]) {
        self.init(accounts: accounts) { GogCalendarSource(accountEmail: $0) }
    }

    private func source(for account: String) -> any CalendarSource {
        make(accounts.first { $0.lowercased() == account.lowercased() } ?? account)
    }

    public func calendars() async throws -> [CalendarInfo] {
        let accounts = accounts, make = make
        var lists: [[CalendarInfo]?] = Array(repeating: nil, count: accounts.count)
        var firstError: Error?
        await withTaskGroup(of: (Int, Result<[CalendarInfo], Error>).self) { group in
            for (index, account) in accounts.enumerated() {
                group.addTask {
                    do { return (index, .success(try await make(account).calendars())) } catch { return (index, .failure(error)) }
                }
            }
            for await (index, result) in group {
                switch result {
                case .success(let found): lists[index] = found
                case .failure(let error): firstError = firstError ?? error
                }
            }
        }
        if lists.allSatisfy({ $0 == nil }), let firstError { throw firstError }
        var seen = Set<String>()
        return lists.compactMap { $0 }.flatMap { $0 }.filter { seen.insert($0.id).inserted }
    }

    public func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        // Each account reads its own calendars, all at once.
        var byAccount: [String: [CalendarInfo]] = [:]
        var order: [String] = []
        for calendar in calendars {
            let key = calendar.accountEmail.lowercased()
            if byAccount[key] == nil { order.append(key) }
            byAccount[key, default: []].append(calendar)
        }
        let groups = order.map { key in (byAccount[key]!.first!.accountEmail, byAccount[key]!) }
        var found: [CalendarEvent] = []
        var failures = 0
        var firstError: Error?
        await withTaskGroup(of: Result<[CalendarEvent], Error>.self) { group in
            for (account, list) in groups {
                let source = source(for: account)
                group.addTask {
                    do { return .success(try await source.events(in: list, from: from, to: to)) } catch { return .failure(error) }
                }
            }
            for await result in group {
                switch result {
                case .success(let events): found += events
                case .failure(let error): failures += 1; firstError = firstError ?? error
                }
            }
        }
        if failures > 0, failures == groups.count, let firstError { throw firstError }
        return found.sorted { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }
    }

    public func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        try await source(for: calendar.accountEmail).create(draft, in: calendar)
    }

    public func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        try await source(for: event.accountEmail).update(event, to: draft)
    }

    public func retime(_ event: CalendarEvent, start: Date, end: Date) async throws -> CalendarEvent {
        try await source(for: event.accountEmail).retime(event, start: start, end: end)
    }

    public func delete(_ event: CalendarEvent) async throws {
        try await source(for: event.accountEmail).delete(event)
    }

    public func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        try await source(for: event.accountEmail).respond(event, answer: answer, wholeSeries: wholeSeries)
    }

    public func scopes(for event: CalendarEvent) -> [SeriesScope] {
        source(for: event.accountEmail).scopes(for: event)
    }

    public func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        try await source(for: event.accountEmail).update(event, to: draft, scope: scope)
    }

    public func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        try await source(for: event.accountEmail).delete(event, scope: scope)
    }
}
