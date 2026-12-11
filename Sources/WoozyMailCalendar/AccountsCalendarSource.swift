// One calendar source over every connected Google account: lists each account's calendars, reads each calendar through its own account, and sends a change to the account the calendar belongs to.
import Foundation
import WoozyMailCore

/// The calendar column for several Google accounts. Each account has its own source (one `gog --account` each); this one merges
/// them. A calendar shared into two accounts (a holiday calendar, a friend's) has the same Google id in both and is listed once,
/// under the first account, so its events never show twice. One account that fails doesn't hide the others; only when every
/// account fails is the first reason thrown.
public struct AccountsCalendarSource: CalendarSource {
    /// Maximum concurrent `gog` calendar fetch operations across all accounts and calendars.
    public static let maxConcurrentFetches = 4

    /// The account emails, in the order their calendars are listed.
    public let accounts: [String]
    private let make: @Sendable (String) -> any CalendarSource
    private let cachedSources: [String: any CalendarSource]
    private let limiter: CalendarConcurrencyLimiter

    public init(accounts: [String], make: @escaping @Sendable (String) -> any CalendarSource) {
        self.init(accounts: accounts, limiter: CalendarConcurrencyLimiter(limit: Self.maxConcurrentFetches), make: make)
    }

    /// The live one: gog for each account, resolving `gog` once and sharing one concurrency limiter.
    public init(accounts: [String]) {
        let gogPath = GogCalendarLocator.findGog()
        let limiter = CalendarConcurrencyLimiter(limit: Self.maxConcurrentFetches)
        self.init(accounts: accounts, limiter: limiter) {
            GogCalendarSource(accountEmail: $0, gogPath: gogPath, readLimiter: limiter)
        }
    }

    init(accounts: [String], runner: CommandRunning, gogPath: String?, maxConcurrentFetches: Int = Self.maxConcurrentFetches) {
        let limiter = CalendarConcurrencyLimiter(limit: maxConcurrentFetches)
        self.init(accounts: accounts, limiter: limiter) {
            GogCalendarSource(accountEmail: $0, runner: runner, gogPath: gogPath, readLimiter: limiter)
        }
    }

    init(accounts: [String], maxConcurrentFetches: Int, make: @escaping @Sendable (String) -> any CalendarSource) {
        self.init(accounts: accounts, limiter: CalendarConcurrencyLimiter(limit: maxConcurrentFetches), make: make)
    }

    private init(accounts: [String], limiter: CalendarConcurrencyLimiter, make: @escaping @Sendable (String) -> any CalendarSource) {
        var seen = Set<String>()
        let unique = accounts.filter { seen.insert($0.lowercased()).inserted }
        self.accounts = unique
        self.make = make
        self.limiter = limiter
        var built: [String: any CalendarSource] = [:]
        built.reserveCapacity(unique.count)
        for account in unique {
            built[account.lowercased()] = make(account)
        }
        self.cachedSources = built
    }

    private func source(for account: String) -> any CalendarSource {
        if let cached = cachedSources[account.lowercased()] { return cached }
        return make(account)
    }

    /// Runs an account-level read through the shared limiter unless the child source already acquires from that same limiter.
    private func runBounded<T>(_ source: any CalendarSource, _ operation: () async throws -> T) async throws -> T {
        if let gog = source as? GogCalendarSource, gog.readLimiter === limiter {
            return try await operation()
        }
        return try await limiter.withPermit(operation)
    }

    private struct AccountCalendarsOutcome: Sendable {
        let index: Int
        let calendars: [CalendarInfo]?
        let error: (any Error)?
    }

    private struct AccountEventsOutcome: Sendable {
        let index: Int
        let batch: CalendarEventsBatch?
        let error: (any Error)?
    }

    public func calendars() async throws -> [CalendarInfo] {
        let accounts = accounts
        guard !accounts.isEmpty else { return [] }
        var lists: [[CalendarInfo]?] = Array(repeating: nil, count: accounts.count)
        var firstError: Error?
        await withTaskGroup(of: AccountCalendarsOutcome.self) { group in
            for index in accounts.indices {
                let source = source(for: accounts[index])
                group.addTask { [index, source] in
                    do {
                        let found = try await self.runBounded(source) { try await source.calendars() }
                        return AccountCalendarsOutcome(index: index, calendars: found, error: nil)
                    } catch {
                        return AccountCalendarsOutcome(index: index, calendars: nil, error: error)
                    }
                }
            }
            for await outcome in group {
                if let found = outcome.calendars {
                    lists[outcome.index] = found
                } else if let error = outcome.error {
                    Log.failure("calendar", "calendar list skipped an account", error)
                    firstError = firstError ?? error
                }
            }
        }
        try Task.checkCancellation()
        if lists.allSatisfy({ $0 == nil }), let firstError { throw firstError }
        var seen = Set<String>()
        return lists.compactMap { $0 }.flatMap { $0 }.filter { seen.insert($0.id).inserted }
    }

    public func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        try await fetchEvents(in: calendars, from: from, to: to).events
    }

    public func fetchEvents(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> CalendarEventsBatch {
        guard !calendars.isEmpty else { return CalendarEventsBatch(events: [], succeededCalendarIDs: []) }
        var byAccount: [String: [CalendarInfo]] = [:]
        var order: [String] = []
        for calendar in calendars {
            let key = calendar.accountEmail.lowercased()
            if byAccount[key] == nil { order.append(key) }
            byAccount[key, default: []].append(calendar)
        }
        let groups = order.map { key in (byAccount[key]!.first!.accountEmail, byAccount[key]!) }
        var found: [CalendarEvent] = []
        var succeededIDs = Set<String>()
        var failedIDs = Set<String>()
        var failures = 0
        var firstError: Error?
        var firstPartialError: String?
        await withTaskGroup(of: AccountEventsOutcome.self) { group in
            for index in groups.indices {
                let (account, list) = groups[index]
                let source = source(for: account)
                group.addTask { [index, list, source] in
                    do {
                        let batch = try await self.runBounded(source) { try await source.fetchEvents(in: list, from: from, to: to) }
                        return AccountEventsOutcome(index: index, batch: batch, error: nil)
                    } catch {
                        return AccountEventsOutcome(index: index, batch: nil, error: error)
                    }
                }
            }
            for await outcome in group {
                if let batch = outcome.batch {
                    found += batch.events
                    succeededIDs.formUnion(batch.succeededCalendarIDs)
                    failedIDs.formUnion(batch.failedCalendarIDs)
                    if firstPartialError == nil { firstPartialError = batch.firstError }
                } else if let error = outcome.error {
                    failures += 1
                    firstError = firstError ?? error
                    for cal in groups[outcome.index].1 { failedIDs.insert(cal.id) }
                    Log.failure("calendar", "account calendar refresh skipped \(groups[outcome.index].1.count) calendars", error)
                }
            }
        }
        try Task.checkCancellation()
        if failures > 0, failures == groups.count, let firstError { throw firstError }
        let sorted = found.sorted { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }
        return CalendarEventsBatch(
            events: sorted,
            succeededCalendarIDs: succeededIDs,
            failedCalendarIDs: failedIDs,
            firstError: firstPartialError ?? firstError?.localizedDescription
        )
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
