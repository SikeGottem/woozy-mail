// JSON-RPC handlers for calendar, tasks, projects (including FlowLayout & StepMove), sticky notes, settings, voice profile, and Home snapshot.
import Foundation
import WoozyMailCalendar
import WoozyMailCore
import WoozyMailTodo
import WoozyTodoCore

extension BridgeServer {
    // MARK: - Calendar Handlers

    func buildCalendarSnapshotPayload(from: Date?, to: Date?, includeHidden: Bool) -> AnyCodable {
        let hidden = Set(settings.hiddenCalendarIDs())
        let editMap = Dictionary(uniqueKeysWithValues: calendarsList.map { ($0.id, $0.canEdit) })
        let startBound = from ?? calendarLoadedFrom
        let endBound = to ?? calendarLoadedTo
        let filteredEvents = calendarEvents.filter { event in
            if !includeHidden && hidden.contains(event.calendarID) { return false }
            return event.start < endBound && event.end > startBound
        }.sorted { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }

        return .object([
            "seq": .int(nextSeq()),
            "available": .bool(calendarSource != nil),
            "syncing": .bool(calendarSyncing),
            "error": .optString(calendarError),
            "loadedFrom": .string(BridgeDates.format(calendarLoadedFrom)),
            "loadedTo": .string(BridgeDates.format(calendarLoadedTo)),
            "calendars": .array(calendarsList.map(BridgeWire.calendarInfo)),
            "hiddenCalendarIds": .array(Array(hidden).sorted().map(AnyCodable.string)),
            "events": .array(filteredEvents.map { BridgeWire.calendarEvent($0, calendarCanEdit: editMap[$0.calendarID] ?? false) }),
        ])
    }

    func handleCalendarSnapshot(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let from = try RPCParams.optionalDate("from", in: params)
        let to = try RPCParams.optionalDate("to", in: params)
        let includeHidden = params["includeHidden"]?.boolValue ?? false
        return buildCalendarSnapshotPayload(from: from, to: to, includeHidden: includeHidden)
    }

    func handleCalendarRefresh(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let source = calendarSource else {
            return .object([
                "refreshed": .bool(false),
                "loadedFrom": .string(BridgeDates.format(calendarLoadedFrom)),
                "loadedTo": .string(BridgeDates.format(calendarLoadedTo)),
                "eventCount": .int(0),
                "error": "No Google Calendar account is connected.",
            ])
        }
        let from = try RPCParams.optionalDate("from", in: params) ?? calendarLoadedFrom
        let to = try RPCParams.optionalDate("to", in: params) ?? calendarLoadedTo
        guard to > from else {
            throw BridgeRPCError.invalidParams("Calendar 'to' must be after 'from'.")
        }
        calendarSyncing = true
        defer { calendarSyncing = false }

        do {
            let calendars = try await source.calendars()
            let batch = try await source.fetchEvents(in: calendars, from: from, to: to)
            guard !Task.isCancelled, self.calendarSource != nil else {
                return .object([
                    "refreshed": .bool(false),
                    "loadedFrom": .string(BridgeDates.format(calendarLoadedFrom)),
                    "loadedTo": .string(BridgeDates.format(calendarLoadedTo)),
                    "eventCount": .int(0),
                    "error": .null,
                ])
            }
            calendarsList = calendars
            calendarEvents = batch.events
            calendarLoadedFrom = from
            calendarLoadedTo = to
            calendarError = batch.firstError.map(BridgeScrub.message)
            if let cache = calendarCache {
                try? cache.save(CalendarSnapshot(calendars: calendars, events: batch.events, from: from, to: to, fetchedAt: Date()))
            }
            emitCalendarUpdated(reason: "refresh")
            return .object([
                "refreshed": .bool(true),
                "loadedFrom": .string(BridgeDates.format(from)),
                "loadedTo": .string(BridgeDates.format(to)),
                "eventCount": .int(batch.events.count),
                "error": .optString(calendarError),
            ])
        } catch {
            calendarError = BridgeScrub.message(error.localizedDescription)
            emitStatusChanged()
            throw error
        }
    }

    private func parseEventDraft(_ obj: [String: AnyCodable]) throws -> EventDraft {
        let title = (obj["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw BridgeRPCError.invalidParams("Event 'title' cannot be empty.")
        }
        let start = try RPCParams.requiredDate("start", in: obj)
        let end = try RPCParams.requiredDate("end", in: obj)
        guard end > start else {
            throw BridgeRPCError.invalidParams("Event 'end' must be after 'start'.")
        }
        let isAllDay = obj["isAllDay"]?.boolValue ?? false
        let location = obj["location"]?.stringValue ?? ""
        let notes = obj["notes"]?.stringValue ?? ""
        let repeatRule = obj["repeatRule"]?.stringValue.flatMap(WoozyMailCalendar.RepeatRule.init(rawValue:))
        let reminder = obj["reminder"]?.stringValue.flatMap(Reminder.init(rawValue:))
        let withMeet = obj["withMeet"]?.boolValue ?? false
        let showAsFree = obj["showAsFree"]?.boolValue ?? false
        return EventDraft(
            title: title, start: start, end: end, isAllDay: isAllDay, location: location, notes: notes,
            repeatRule: repeatRule, reminder: reminder, withMeet: withMeet, showAsFree: showAsFree
        )
    }

    func handleCalendarCreateEvent(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let source = calendarSource else {
            throw BridgeRPCError.storeUnavailable("Calendar is not connected.")
        }
        let calendarID = try RPCParams.requiredString("calendarId", in: params)
        let accountEmail = params["accountEmail"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let draftObj = params["draft"]?.objectValue else {
            throw BridgeRPCError.invalidParams("Missing 'draft' object.")
        }
        let draft = try parseEventDraft(draftObj)
        if calendarsList.isEmpty {
            calendarsList = (try? await source.calendars()) ?? []
        }
        let calendar: CalendarInfo?
        if let accountEmail, !accountEmail.isEmpty {
            calendar = calendarsList.first(where: {
                $0.id == calendarID && $0.accountEmail.caseInsensitiveCompare(accountEmail) == .orderedSame
            }) ?? calendarsList.first(where: { $0.id == calendarID })
        } else {
            calendar = calendarsList.first(where: { $0.id == calendarID })
        }
        guard let calendar else {
            throw BridgeRPCError.notFound("Calendar '\(calendarID)' was not found.")
        }
        guard calendar.canEdit else {
            throw BridgeRPCError(code: RPCErrorCode.cannotEditGuestEvent, errorType: "CANNOT_EDIT_GUEST_EVENT", message: "Calendar '\(calendar.title)' is read-only.")
        }

        let created = try await source.create(draft, in: calendar)
        calendarEvents.removeAll { $0.id == created.id }
        calendarEvents.append(created)
        calendarEvents.sort { $0.start < $1.start }
        emitCalendarUpdated(reason: "mutation")
        return .object(["event": BridgeWire.calendarEvent(created, calendarCanEdit: calendar.canEdit)])
    }

    func handleCalendarUpdateEvent(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let source = calendarSource else {
            throw BridgeRPCError.storeUnavailable("Calendar is not connected.")
        }
        let eventID = try RPCParams.requiredString("eventId", in: params)
        guard let draftObj = params["draft"]?.objectValue else {
            throw BridgeRPCError.invalidParams("Missing 'draft' object.")
        }
        let draft = try parseEventDraft(draftObj)
        let scope = SeriesScope(rawValue: params["scope"]?.stringValue ?? "single") ?? .single

        guard let existing = calendarEvents.first(where: { $0.id == eventID }) else {
            throw BridgeRPCError.notFound("Calendar event '\(eventID)' was not found.")
        }
        let canEdit = calendarsList.first(where: { $0.id == existing.calendarID })?.canEdit ?? false
        // SAFETY INVARIANT: Never silently edit events with guests or on read-only calendars.
        guard canEdit && existing.guestCount == 0 else {
            throw BridgeRPCError(
                code: RPCErrorCode.cannotEditGuestEvent,
                errorType: "CANNOT_EDIT_GUEST_EVENT",
                message: existing.guestCount > 0 ? "Events with guests cannot be edited from Woozy Mail." : "This calendar is read-only."
            )
        }

        let updated = existing.isRecurring
            ? try await source.update(existing, to: draft, scope: scope)
            : try await source.update(existing, to: draft)
        calendarEvents.removeAll { $0.id == existing.id }
        calendarEvents.append(updated)
        calendarEvents.sort { $0.start < $1.start }
        emitCalendarUpdated(reason: "mutation")
        return .object(["event": BridgeWire.calendarEvent(updated, calendarCanEdit: canEdit)])
    }

    func handleCalendarDeleteEvent(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let source = calendarSource else {
            throw BridgeRPCError.storeUnavailable("Calendar is not connected.")
        }
        let eventID = try RPCParams.requiredString("eventId", in: params)
        let scope = SeriesScope(rawValue: params["scope"]?.stringValue ?? "single") ?? .single
        guard let existing = calendarEvents.first(where: { $0.id == eventID }) else {
            throw BridgeRPCError.notFound("Calendar event '\(eventID)' was not found.")
        }
        let canEdit = calendarsList.first(where: { $0.id == existing.calendarID })?.canEdit ?? false
        guard canEdit && existing.guestCount == 0 else {
            throw BridgeRPCError(
                code: RPCErrorCode.cannotEditGuestEvent,
                errorType: "CANNOT_EDIT_GUEST_EVENT",
                message: existing.guestCount > 0 ? "Events with guests cannot be deleted from Woozy Mail." : "This calendar is read-only."
            )
        }

        if existing.isRecurring {
            try await source.delete(existing, scope: scope)
            calendarEvents.removeAll { existing.reaches($0, scope: scope) }
        } else {
            try await source.delete(existing)
            calendarEvents.removeAll { $0.id == eventID }
        }
        emitCalendarUpdated(reason: "mutation")
        return .object(["deleted": .bool(true), "eventId": .string(eventID)])
    }

    func handleCalendarFreeTimes(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let rangeChoice = params["range"]?.stringValue ?? "nextThreeWorkdays"
        let minMinutes = max(5, params["minimumMinutes"]?.intValue ?? 30)
        let startHour = min(max(params["startHour"]?.intValue ?? 9, 0), 22)
        let endHour = min(max(params["endHour"]?.intValue ?? 17, startHour + 1), 23)
        let now = Date()
        let cal = LocalTime.calendar
        let today = cal.startOfDay(for: now)
        let includeWeekends = settings.showsWeekends()
        let secondTZID = settings.secondTimeZone()
        let secondTZ = secondTZID == "off" ? nil : TimeZone(identifier: secondTZID)

        func isWeekend(_ date: Date) -> Bool {
            let wd = cal.component(.weekday, from: date)
            return wd == 1 || wd == 7
        }

        var days: [Date] = []
        switch rangeChoice {
        case "todayAndTomorrow":
            days = [today, cal.date(byAdding: .day, value: 1, to: today) ?? today]
        case "thisWeek":
            let start = DemoCalendarSource.monday(of: today)
            for offset in 0..<(includeWeekends ? 7 : 5) {
                if let d = cal.date(byAdding: .day, value: offset, to: start), d >= today {
                    if includeWeekends || !isWeekend(d) { days.append(d) }
                }
            }
            if days.isEmpty {
                let nextMon = cal.date(byAdding: .day, value: 7, to: start) ?? today
                for offset in 0..<5 {
                    if let d = cal.date(byAdding: .day, value: offset, to: nextMon) { days.append(d) }
                }
            }
        case "nextWeek":
            let nextMon = cal.date(byAdding: .day, value: 7, to: DemoCalendarSource.monday(of: today)) ?? today
            for offset in 0..<7 {
                if let d = cal.date(byAdding: .day, value: offset, to: nextMon), includeWeekends || !isWeekend(d) {
                    days.append(d)
                }
            }
        case "nextThreeWorkdays":
            var offset = 0
            while days.count < 3 && offset < 14 {
                if let d = cal.date(byAdding: .day, value: offset, to: today), !isWeekend(d) { days.append(d) }
                offset += 1
            }
        default:
            throw BridgeRPCError.invalidParams("Unknown freeTimes range '\(rangeChoice)'.")
        }

        // Refuse to claim days outside the loaded window are free.
        guard let firstDay = days.first, let lastDay = days.last,
              let lastEnd = cal.date(byAdding: .day, value: 1, to: lastDay),
              firstDay >= calendarLoadedFrom && lastEnd <= calendarLoadedTo else {
            return .object([
                "outcome": "notLoaded",
                "slots": .array([]),
                "formattedText": "",
                "secondTimeZone": .optString(secondTZ?.identifier),
            ])
        }

        let hidden = Set(settings.hiddenCalendarIDs())
        let blocking = calendarEvents.filter { !hidden.contains($0.calendarID) && !$0.isFree && $0.myResponse != "declined" }
        let buffer: TimeInterval = 15 * 60
        let minDur = TimeInterval(minMinutes * 60)
        let quarterStep: TimeInterval = 15 * 60
        let earliestToday = Date(timeIntervalSince1970: (now.addingTimeInterval(quarterStep).timeIntervalSince1970 / quarterStep).rounded(.up) * quarterStep)

        let is24h = settings.clockStyle() == "twentyFourHour"
        var allSlots: [(day: String, start: Date, end: Date)] = []
        var lines: [String] = []
        let tzAbbr = LocalTime.timeZone.abbreviation(for: now) ?? "Local"

        for day in days {
            let dayStart = cal.startOfDay(for: day)
            guard let nextDay = cal.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            if blocking.contains(where: { $0.isAllDay && $0.start < nextDay && $0.end > dayStart }) { continue }
            guard var wStart = cal.date(bySettingHour: startHour, minute: 0, second: 0, of: dayStart),
                  let wEnd = cal.date(bySettingHour: endHour, minute: 0, second: 0, of: dayStart),
                  wEnd > wStart else { continue }
            if dayStart == today {
                wStart = max(wStart, earliestToday)
                if wStart >= wEnd { continue }
            }
            var busy: [(Date, Date)] = []
            for ev in blocking where !ev.isAllDay {
                let s = max(wStart, ev.start.addingTimeInterval(-buffer))
                let e = min(wEnd, ev.end.addingTimeInterval(buffer))
                if e > s { busy.append((s, e)) }
            }
            busy.sort { $0.0 < $1.0 }
            var merged: [(Date, Date)] = []
            for interval in busy {
                if let last = merged.last, interval.0 <= last.1 {
                    merged[merged.count - 1].1 = max(last.1, interval.1)
                } else {
                    merged.append(interval)
                }
            }
            var daySlots: [(Date, Date)] = []
            var cursor = wStart
            for interval in merged {
                if interval.0 > cursor && interval.0.timeIntervalSince(cursor) >= minDur {
                    daySlots.append((cursor, interval.0))
                }
                cursor = max(cursor, interval.1)
            }
            if wEnd > cursor && wEnd.timeIntervalSince(cursor) >= minDur {
                daySlots.append((cursor, wEnd))
            }
            if !daySlots.isEmpty {
                let isoDay = LocalTime.dayString(dayStart)
                for slot in daySlots { allSlots.append((isoDay, slot.0, slot.1)) }
                let formattedRanges = daySlots.map { Self.formatSlotRange($0.0, $0.1, zone: LocalTime.timeZone, is24h: is24h) }
                lines.append("- \(Self.formatShortDay(dayStart)): \(formattedRanges.joined(separator: ", "))")
            }
        }

        let outcome = allSlots.isEmpty ? "noneOpen" : "ready"
        let formattedText = allSlots.isEmpty ? "" : (["I'm free (\(tzAbbr)):"] + lines).joined(separator: "\n")
        return .object([
            "outcome": .string(outcome),
            "slots": .array(allSlots.map { slot in
                .object([
                    "start": .string(BridgeDates.format(slot.start)),
                    "end": .string(BridgeDates.format(slot.end)),
                    "day": .string(slot.day),
                ])
            }),
            "formattedText": .string(formattedText),
            "secondTimeZone": .optString(secondTZ?.identifier),
        ])
    }

    func handleCalendarRespondInvite(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let source = calendarSource else {
            throw BridgeRPCError.storeUnavailable("Calendar is not connected.")
        }
        let answerStr = try RPCParams.requiredString("answer", in: params)
        guard let answer = InviteAnswer(rawValue: answerStr), answer != .needsAction else {
            throw BridgeRPCError.invalidParams("Parameter 'answer' must be \"accepted\", \"tentative\", or \"declined\".")
        }
        let wholeSeries = params["wholeSeries"]?.boolValue ?? false
        let rawEventId = params["eventId"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawThreadKey = params["threadKey"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let eventId = (rawEventId?.isEmpty == false) ? rawEventId : nil
        let threadKey = (rawThreadKey?.isEmpty == false) ? rawThreadKey : nil
        guard (eventId != nil) != (threadKey != nil) else {
            throw BridgeRPCError.invalidParams("Provide either 'eventId' or 'threadKey', not both.")
        }

        var targetEvent: CalendarEvent?
        if let eventId {
            targetEvent = calendarEvents.first { $0.id == eventId }
        } else if let threadKey, let service = mailService, let row = await findRow(threadKey: threadKey) {
            if let msg = row.thread.lastIncoming ?? row.thread.lastMessage,
               let calAtt = msg.attachments.first(where: { ICalendar.isCalendarFile(name: $0.name, mimeType: $0.mimeType) }),
               let url = try? await service.attachment(threadKey: threadKey, messageID: msg.id, attachmentID: calAtt.id, name: calAtt.name),
               let data = try? Data(contentsOf: url),
               let invite = ICalendar.invitation(in: data) {
                targetEvent = Invitation.match(invite, in: calendarEvents, account: row.account.email)
            }
        }
        guard var event = targetEvent else {
            throw BridgeRPCError.notFound("Matching calendar invitation event was not found.")
        }

        try await source.respond(event, answer: answer, wholeSeries: wholeSeries)
        event.myResponse = answer.rawValue
        if let idx = calendarEvents.firstIndex(where: { $0.id == event.id }) {
            calendarEvents[idx] = event
        }
        let canEdit = calendarsList.first(where: { $0.id == event.calendarID })?.canEdit ?? false
        emitCalendarUpdated(reason: "invite")
        if threadKey != nil { await emitMailUpdatedNow(reason: "mutation") }
        return .object([
            "ok": .bool(true),
            "answer": .string(answer.rawValue),
            "event": BridgeWire.calendarEvent(event, calendarCanEdit: canEdit),
        ])
    }

    // MARK: - Tasks Handlers

    private static let validTaskPriorities: Set<String> = ["critical", "high", "medium", "low"]

    private static func serializeStoreFullTask(_ t: StoreFullTask) -> AnyCodable {
        let item = TodoItem(
            id: Int(t.id),
            title: t.title,
            dueDate: t.dueDate,
            dueTime: t.dueTime,
            minutesLate: nil,
            project: t.projectName,
            inProgress: t.status == "in_progress",
            section: t.section,
            estimatedMinutes: t.estimatedMinutes
        )
        return BridgeWire.todoItem(
            item,
            status: t.status,
            priority: t.priority,
            projectId: t.projectID.map(Int.init),
            recurring: t.recurring,
            description: t.description,
            stickyNote: t.stickyNote
        )
    }

    func handleTasksSnapshot(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let includeDone = params["includeDone"]?.boolValue ?? false
        let projectId = params["projectId"]?.intValue

        if let demo = demoStore {
            let today = demo.todayTasksJSON()
            let all = demo.allTasksJSON(includeDone: includeDone, projectID: projectId)
            let projects = try await demo.projects(includeArchived: false)
            return .object([
                "seq": .int(nextSeq()),
                "backend": "demo",
                "available": .bool(true),
                "today": .array(today),
                "all": .array(all),
                "pile": .array(try await demo.today().pile.map { BridgeWire.todoItem($0) }),
                "projects": .array(projects.map(BridgeWire.projectSummary)),
                "lastUndoChangeId": .optString(demo.latestUndoChangeID() ?? lastUndoChangeID),
                "error": .null,
            ])
        }

        guard let listSource = taskListSource, let projSource = projectSource else {
            return .object([
                "seq": .int(nextSeq()),
                "backend": .string(todoBackend),
                "available": .bool(false),
                "today": .array([]),
                "all": .array([]),
                "pile": .array([]),
                "projects": .array([]),
                "lastUndoChangeId": .optString(lastUndoChangeID),
                "error": .optString(todoError ?? "Task backend is unavailable."),
            ])
        }

        let todayDay = try await listSource.today()
        let projects = try await projSource.projects(includeArchived: false)

        let todayJSON: [AnyCodable]
        let allJSON: [AnyCodable]
        if let db = databaseProjects {
            let fullFiltered = try await db.allFullTasks(includeDone: includeDone, projectID: projectId)
            allJSON = fullFiltered.map(Self.serializeStoreFullTask)
            let fullForToday: [StoreFullTask]
            if projectId == nil {
                fullForToday = fullFiltered
            } else {
                fullForToday = (try? await db.allFullTasks(includeDone: false, projectID: nil)) ?? fullFiltered
            }
            let byID = Dictionary(uniqueKeysWithValues: fullForToday.map { (Int($0.id), $0) })
            todayJSON = todayDay.tasks.map { item in
                if let full = byID[item.id] {
                    return BridgeWire.todoItem(
                        item,
                        status: full.status,
                        priority: full.priority,
                        projectId: full.projectID.map(Int.init),
                        recurring: full.recurring,
                        description: full.description,
                        stickyNote: full.stickyNote
                    )
                }
                return BridgeWire.todoItem(item)
            }
        } else {
            todayJSON = todayDay.tasks.map { BridgeWire.todoItem($0) }
            allJSON = todayJSON
        }

        return .object([
            "seq": .int(nextSeq()),
            "backend": .string(todoBackend),
            "available": .bool(true),
            "today": .array(todayJSON),
            "all": .array(allJSON),
            "pile": .array(todayDay.pile.map { BridgeWire.todoItem($0) }),
            "projects": .array(projects.map(BridgeWire.projectSummary)),
            "lastUndoChangeId": .optString(lastUndoChangeID),
            "error": .null,
        ])
    }

    func handleTasksAdd(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let title = try RPCParams.requiredString("title", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw BridgeRPCError.invalidParams("Task 'title' cannot be empty.") }
        let dueDate = params["dueDate"]?.stringValue
        let dueTime = params["dueTime"]?.stringValue
        let projectId = params["projectId"]?.intValue
        let projectName = params["projectName"]?.stringValue
        let priority = params["priority"]?.stringValue ?? "medium"
        guard Self.validTaskPriorities.contains(priority) else {
            throw BridgeRPCError.invalidParams("Priority must be \"critical\", \"high\", \"medium\", or \"low\".")
        }
        let section = params["section"]?.stringValue
        let recurring = params["recurring"]?.stringValue
        let estimatedMinutes = params["estimatedMinutes"]?.intValue
        let description = params["description"]?.stringValue
        let isIdea = params["isIdea"]?.boolValue ?? false
        let rawThreadKey = params["threadKey"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        var originSender: String?
        var originUrl: String?
        var enrichedDescription = description
        if let threadKey = rawThreadKey, !threadKey.isEmpty, let row = await findRow(threadKey: threadKey) {
            originSender = row.thread.lastIncoming?.from.displayName
            originUrl = row.thread.webURL?.absoluteString
            if (enrichedDescription == nil || enrichedDescription?.isEmpty == true), let sender = originSender {
                enrichedDescription = "From email: \(sender) — \(row.thread.subject)"
            }
        }

        if let demo = demoStore {
            let created = try demo.addRichTask(
                title: title, dueDate: dueDate, dueTime: dueTime, projectID: projectId, projectName: projectName,
                priority: priority, section: section, estimatedMinutes: estimatedMinutes, recurring: recurring,
                description: enrichedDescription, originSender: originSender, originUrl: originUrl, isIdea: isIdea
            )
            lastUndoChangeID = created.changeID
            await emitTasksUpdated(reason: "mutation")
            return .object(["task": created.task, "changeId": .optString(created.changeID)])
        }

        if let db = databaseProjects {
            let resolvedProjectName: String?
            if let projectName, !projectName.isEmpty {
                resolvedProjectName = projectName
            } else if let projectId {
                resolvedProjectName = try? await db.project(id: projectId).project.name
            } else {
                resolvedProjectName = nil
            }
            let write = try await db.addRichTask(
                title: title,
                projectID: projectId,
                projectName: resolvedProjectName,
                priority: priority,
                dueDate: dueDate,
                dueTime: dueTime,
                description: enrichedDescription,
                section: isIdea ? "someday" : (section ?? "today"),
                estimatedMinutes: estimatedMinutes,
                recurring: recurring
            )
            if isIdea && projectId != nil {
                _ = try? await db.setIdea(task: Int(write.value), idea: true)
            }
            lastUndoChangeID = write.changeID
            let hydratedTask: AnyCodable
            if let full = try? await db.fullTask(id: Int(write.value)) {
                let item = TodoItem(
                    id: Int(full.id), title: full.title, dueDate: full.dueDate, dueTime: full.dueTime,
                    project: full.projectName, inProgress: full.status == "in_progress",
                    section: full.section, estimatedMinutes: full.estimatedMinutes
                )
                hydratedTask = BridgeWire.todoItem(
                    item, status: full.status, priority: full.priority, projectId: full.projectID.map(Int.init),
                    recurring: full.recurring, description: full.description,
                    originSender: originSender, originUrl: originUrl, stickyNote: full.stickyNote
                )
            } else {
                let item = TodoItem(
                    id: Int(write.value), title: title, dueDate: dueDate, dueTime: dueTime,
                    project: resolvedProjectName, section: isIdea ? "someday" : (section ?? "today"),
                    estimatedMinutes: estimatedMinutes
                )
                hydratedTask = BridgeWire.todoItem(
                    item, status: "todo", priority: priority, projectId: projectId, recurring: recurring,
                    description: enrichedDescription, originSender: originSender, originUrl: originUrl
                )
            }
            await emitTasksUpdated(reason: "mutation")
            return .object([
                "task": hydratedTask,
                "changeId": .optString(write.changeID),
            ])
        }

        guard let listSource = taskListSource else {
            throw BridgeRPCError.storeUnavailable("Task backend is unavailable.")
        }
        let created = try await listSource.add(title: title)
        lastUndoChangeID = created.changeID
        let item = TodoItem(
            id: created.id, title: created.title, dueDate: dueDate, dueTime: dueTime,
            project: projectName, section: section ?? "today", estimatedMinutes: estimatedMinutes
        )
        await emitTasksUpdated(reason: "mutation")
        return .object([
            "task": BridgeWire.todoItem(
                item, status: "todo", priority: priority, projectId: projectId, recurring: recurring,
                description: enrichedDescription, originSender: originSender, originUrl: originUrl
            ),
            "changeId": .optString(created.changeID),
        ])
    }

    func handleTasksComplete(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let taskId = try RPCParams.requiredInt("taskId", in: params)
        guard let listSource = taskListSource else {
            throw BridgeRPCError.storeUnavailable("Task backend is unavailable.")
        }
        let changeID = try await listSource.complete(id: taskId)
        lastUndoChangeID = changeID
        await emitTasksUpdated(reason: "mutation")
        return .object([
            "ok": .bool(true),
            "taskId": .int(taskId),
            "changeId": .optString(changeID),
            "nextRecurringTaskId": .null,
        ])
    }

    func handleTasksUncomplete(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let taskId = try RPCParams.requiredInt("taskId", in: params)
        let changeID = params["changeId"]?.stringValue

        if let demo = demoStore {
            if let changeID {
                try await demo.undo(changeID: changeID)
            } else {
                _ = try await demo.setStatus(task: taskId, status: .todo)
            }
            guard let task = demo.taskJSON(id: taskId) else {
                throw BridgeRPCError.notFound("Task \(taskId) was not found.")
            }
            await emitTasksUpdated(reason: "mutation")
            return .object(["ok": .bool(true), "taskId": .int(taskId), "task": task])
        }

        if todoBackend == "woozyctl" {
            guard let changeID, let source = projectSource else {
                throw BridgeRPCError(
                    code: RPCErrorCode.undoConflict,
                    errorType: "UNDO_CONFLICT",
                    message: "Reopening a completed task on woozyctl requires the session changeId."
                )
            }
            try await source.undo(changeID: changeID)
            let hydrated: AnyCodable
            if let item = (try? await taskListSource?.today().tasks)?.first(where: { $0.id == taskId }) {
                hydrated = BridgeWire.todoItem(item, status: "todo")
            } else {
                hydrated = .object(["id": .int(taskId), "status": "todo"])
            }
            await emitTasksUpdated(reason: "mutation")
            return .object(["ok": .bool(true), "taskId": .int(taskId), "task": hydrated])
        }

        guard let db = databaseProjects else {
            throw BridgeRPCError.storeUnavailable("Task backend is unavailable.")
        }
        if let changeID {
            try await db.undo(changeID: changeID)
        } else {
            _ = try await db.setStatus(task: taskId, status: .todo)
        }
        let hydrated = (try? await db.fullTask(id: taskId)).map(Self.serializeStoreFullTask)
            ?? .object(["id": .int(taskId), "status": "todo"])
        await emitTasksUpdated(reason: "mutation")
        return .object(["ok": .bool(true), "taskId": .int(taskId), "task": hydrated])
    }

    func handleTasksUpdate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let taskId = try RPCParams.requiredInt("taskId", in: params)
        let title = params["title"]?.stringValue
        let status: StepStatus?
        if let rawStatus = params["status"]?.stringValue {
            guard let parsed = StepStatus(rawValue: rawStatus), parsed != .skipped else {
                throw BridgeRPCError.invalidParams("Status must be \"todo\", \"in_progress\", or \"done\".")
            }
            status = parsed
        } else {
            status = nil
        }
        let priority = params["priority"]?.stringValue
        if let priority, !Self.validTaskPriorities.contains(priority) {
            throw BridgeRPCError.invalidParams("Priority must be \"critical\", \"high\", \"medium\", or \"low\".")
        }
        let dueDateUpdate = (present: params.keys.contains("dueDate"), value: params["dueDate"]?.stringValue)
        let dueTimeUpdate = (present: params.keys.contains("dueTime"), value: params["dueTime"]?.stringValue)
        let sectionUpdate = (present: params.keys.contains("section"), value: params["section"]?.stringValue)
        let projectIDUpdate = (present: params.keys.contains("projectId"), value: params["projectId"]?.intValue)
        let isIdea = params["isIdea"]?.boolValue
        let descUpdate = (present: params.keys.contains("description"), value: params["description"]?.stringValue)
        let recurringUpdate = (present: params.keys.contains("recurring"), value: params["recurring"]?.stringValue)
        let estimatedMinutesUpdate = (present: params.keys.contains("estimatedMinutes"), value: params["estimatedMinutes"]?.intValue)

        if let demo = demoStore {
            let updated = try demo.updateRichTask(
                id: taskId, title: title, status: status, priority: priority,
                dueDateUpdate: dueDateUpdate, dueTimeUpdate: dueTimeUpdate,
                sectionUpdate: sectionUpdate, projectIDUpdate: projectIDUpdate,
                isIdea: isIdea, descriptionUpdate: descUpdate,
                recurringUpdate: recurringUpdate, estimatedMinutesUpdate: estimatedMinutesUpdate
            )
            lastUndoChangeID = updated.changeID
            await emitTasksUpdated(reason: "mutation")
            return .object(["ok": .bool(true), "task": updated.task, "changeId": .optString(updated.changeID)])
        }

        if let db = databaseProjects {
            let cid = try await db.updateTask(
                id: taskId,
                title: title,
                status: status,
                priority: priority,
                dueDateUpdate: dueDateUpdate,
                dueTimeUpdate: dueTimeUpdate,
                sectionUpdate: sectionUpdate,
                projectIDUpdate: projectIDUpdate,
                isIdea: isIdea,
                descriptionUpdate: descUpdate,
                recurringUpdate: recurringUpdate,
                estimatedMinutesUpdate: estimatedMinutesUpdate
            )
            if let cid { lastUndoChangeID = cid }
            guard let full = try await db.fullTask(id: taskId) else {
                throw BridgeRPCError.notFound("Task \(taskId) was not found.")
            }
            await emitTasksUpdated(reason: "mutation")
            return .object(["ok": .bool(true), "task": Self.serializeStoreFullTask(full), "changeId": .optString(cid)])
        }

        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Task backend is unavailable.")
        }
        var lastChange: String?
        if let title { lastChange = try await source.rename(task: taskId, title: title) }
        if let status { lastChange = try await source.setStatus(task: taskId, status: status) }
        if dueDateUpdate.present { lastChange = try await source.setDue(task: taskId, day: dueDateUpdate.value) }
        if projectIDUpdate.present { lastChange = try await source.moveTask(id: taskId, toProject: projectIDUpdate.value) }
        if let isIdea { lastChange = try await source.setIdea(task: taskId, idea: isIdea) }
        if let lastChange { lastUndoChangeID = lastChange }
        await emitTasksUpdated(reason: "mutation")
        let hydrated = (try? await taskListSource?.today().tasks)?.first(where: { $0.id == taskId }).map { BridgeWire.todoItem($0) }
            ?? .object(["id": .int(taskId)])
        return .object(["ok": .bool(true), "task": hydrated, "changeId": .optString(lastChange)])
    }

    func handleTasksDelete(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let taskId = try RPCParams.requiredInt("taskId", in: params)
        let changeID = params["changeId"]?.stringValue
        let confirmSoftArchive = params["confirmSoftArchive"]?.boolValue ?? false

        if let changeID {
            guard let source = projectSource else { throw BridgeRPCError.storeUnavailable("Task backend is unavailable.") }
            try await source.undo(changeID: changeID)
            await emitTasksUpdated(reason: "mutation")
            return .object([
                "deleted": .bool(true),
                "archived": .bool(false),
                "mode": "undoneCreate",
                "taskId": .int(taskId),
                "changeId": .null,
            ])
        }

        // CONTRACT.md hard safety guard: arbitrary hard deletion is forbidden.
        guard confirmSoftArchive else {
            throw BridgeRPCError.safetyViolation("Hard deleting tasks is forbidden by Woozy Mail safety rules. Pass changeId to undo a new task or confirmSoftArchive=true to archive it.")
        }

        if let demo = demoStore {
            let cid = try demo.softArchiveTask(id: taskId)
            lastUndoChangeID = cid
            await emitTasksUpdated(reason: "mutation")
            return .object([
                "deleted": .bool(true),
                "archived": .bool(true),
                "mode": "softArchived",
                "taskId": .int(taskId),
                "changeId": .optString(cid),
            ])
        }

        if let db = databaseProjects {
            let cid = try await db.softArchiveTask(id: taskId)
            lastUndoChangeID = cid
            await emitTasksUpdated(reason: "mutation")
            return .object([
                "deleted": .bool(true),
                "archived": .bool(true),
                "mode": "softArchived",
                "taskId": .int(taskId),
                "changeId": .optString(cid),
            ])
        }

        guard let source = taskListSource else { throw BridgeRPCError.storeUnavailable("Task backend is unavailable.") }
        // Woozy Todo's engine keeps a drop for a yes of its own. Until then the task is where it was, and the answer says so.
        let outcome = try await source.drop(id: taskId)
        var dropped = false
        var cid: String?
        if case .dropped(let change) = outcome { dropped = true; cid = change }
        if let cid { lastUndoChangeID = cid }
        await emitTasksUpdated(reason: "mutation")
        return .object([
            "deleted": .bool(dropped),
            "archived": .bool(dropped),
            "mode": .string(dropped ? "softArchived" : "waitsForYes"),
            "taskId": .int(taskId),
            "changeId": .optString(cid),
        ])
    }

    func handleTasksUndo(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let changeID = try RPCParams.requiredString("changeId", in: params)
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Task backend is unavailable.")
        }
        try await source.undo(changeID: changeID)
        if lastUndoChangeID == changeID { lastUndoChangeID = nil }
        await emitTasksUpdated(reason: "mutation")
        return .object(["undone": .bool(true), "changeId": .string(changeID)])
    }

    func handleTasksParseQuickAdd(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let text = try RPCParams.requiredString("text", in: params)
        let anchor = try RPCParams.optionalDate("now", in: params) ?? Date()
        let parsed = parseDueText(text, now: anchor)
        let label = dueLabel(date: parsed.dueDate, time: parsed.dueTime, now: anchor)
        return .object([
            "title": .string(parsed.title),
            "dueDate": .optString(parsed.dueDate),
            "dueTime": .optString(parsed.dueTime),
            "recurring": .optString(parsed.recurring),
            "repeatWords": .optString(parsed.repeatWords),
            "dueLabel": .optString(label),
        ])
    }

    func handleTasksStickyGet(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let now = Date()
        if let taskId = params["taskId"]?.intValue {
            let content: String
            if let demo = demoStore {
                content = try demo.getTaskSticky(id: taskId)
            } else if let db = databaseProjects {
                let snap = try db.store.database.loadSnapshot(now: now)
                content = snap.taskStickies[Int64(taskId)] ?? ""
            } else {
                content = ""
            }
            return .object([
                "scope": "task",
                "date": .null,
                "taskId": .int(taskId),
                "content": .string(content),
                "base": .string(content),
                "updatedAt": .string(BridgeDates.format(now)),
            ])
        }

        let day = params["date"]?.stringValue ?? StickyJournal.day(of: now)
        guard StickyJournal.isDay(day) else {
            throw BridgeRPCError.invalidParams("Parameter 'date' must be a valid YYYY-MM-DD day.")
        }
        let content: String
        if let demo = demoStore {
            content = demo.getDailySticky(day: day)
        } else {
            let file = StickyJournal.file(day: day, home: config.resolvedTodoHomeURL())
            content = file.read() ?? ""
        }
        return .object([
            "scope": "daily",
            "date": .string(day),
            "taskId": .null,
            "content": .string(content),
            "base": .string(content),
            "updatedAt": .string(BridgeDates.format(now)),
        ])
    }

    func handleTasksStickySave(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let base = params["base"]?.stringValue ?? ""
        let content = try RPCParams.requiredString("content", in: params)
        let now = Date()

        if let taskId = params["taskId"]?.intValue {
            let savedText: String
            if let demo = demoStore {
                savedText = try demo.saveTaskSticky(id: taskId, content: content)
            } else if let db = databaseProjects {
                _ = try db.store.database.setTaskSticky(taskID: Int64(taskId), note: content)
                savedText = TaskSticky.clean(content)
            } else {
                throw BridgeRPCError.storeUnavailable("Task database is unavailable for per-task stickies.")
            }
            await emitTasksUpdated(reason: "mutation")
            emitStickyUpdated(scope: "task", date: nil, taskId: taskId, content: savedText)
            return .object([
                "saved": .bool(true),
                "mergedContent": .string(savedText),
                "hadConcurrentMerge": .bool(false),
            ])
        }

        let day = params["date"]?.stringValue ?? StickyJournal.day(of: now)
        guard StickyJournal.isDay(day) else {
            throw BridgeRPCError.invalidParams("Parameter 'date' must be a valid YYYY-MM-DD day.")
        }
        if let demo = demoStore {
            let result = demo.saveDailySticky(day: day, base: base, content: content)
            emitStickyUpdated(scope: "daily", date: day, taskId: nil, content: result.merged)
            return .object([
                "saved": .bool(true),
                "mergedContent": .string(result.merged),
                "hadConcurrentMerge": .bool(result.hadConcurrentMerge),
            ])
        }

        let file = StickyJournal.file(day: day, home: config.resolvedTodoHomeURL())
        let merged = try file.commit(base: base, mine: content)
        emitStickyUpdated(scope: "daily", date: day, taskId: nil, content: merged)
        return .object([
            "saved": .bool(true),
            "mergedContent": .string(merged),
            "hadConcurrentMerge": .bool(merged != content),
        ])
    }

    // MARK: - Projects Handlers (FlowLayout & StepMove)

    func handleProjectsSnapshot(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let includeArchived = params["includeArchived"]?.boolValue ?? false
        guard let source = projectSource else {
            return .object([
                "seq": .int(nextSeq()),
                "status": "unavailable",
                "error": .optString(todoError ?? "Project store is unavailable."),
                "projects": .array([]),
                "details": .object([:]),
                "loose": .array([]),
                "labels": .object([:]),
                "directions": .object(settings.treeDirections().mapValues(AnyCodable.string)),
                "defaultDirection": .string(settings.defaultTreeDirection()),
                "canPlan": .bool(false),
            ])
        }

        let projects: [ProjectSummary]
        var detailsMap: [String: AnyCodable] = [:]
        let loose: [ProjectStep]

        if let db = databaseProjects {
            let snap = try await db.projectsSnapshot(includeArchived: includeArchived)
            projects = snap.projects
            for (id, detail) in snap.details {
                detailsMap[String(id)] = BridgeWire.projectDetail(detail)
            }
            loose = snap.loose
        } else {
            projects = try await source.projects(includeArchived: includeArchived)
            for p in projects {
                if let detail = try? await source.project(id: p.id) {
                    detailsMap[String(p.id)] = BridgeWire.projectDetail(detail)
                }
            }
            loose = try await source.looseTasks()
        }

        let labelsMap = Dictionary(uniqueKeysWithValues: settings.allStepLabels().map { (String($0.key), AnyCodable.string($0.value)) })
        return .object([
            "seq": .int(nextSeq()),
            "status": "ready",
            "error": .null,
            "projects": .array(projects.map(BridgeWire.projectSummary)),
            "details": .object(detailsMap),
            "loose": .array(loose.map(BridgeWire.projectStep)),
            "labels": .object(labelsMap),
            "directions": .object(settings.treeDirections().mapValues(AnyCodable.string)),
            "defaultDirection": .string(settings.defaultTreeDirection()),
            "canPlan": .bool(false),
        ])
    }

    func handleProjectsFlowLayout(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let projectId = try RPCParams.requiredInt("projectId", in: params)
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let detail = try await source.project(id: projectId)
        let savedAxis = settings.treeDirections()[String(projectId)] ?? settings.defaultTreeDirection()
        let axisStr = params["axis"]?.stringValue ?? savedAxis
        guard let axis = FlowAxis(rawValue: axisStr) else {
            throw BridgeRPCError.invalidParams("Parameter 'axis' must be \"horizontal\" or \"vertical\".")
        }
        let includeGeometry = params["includeGeometry"]?.boolValue ?? true
        let availableWidth = params["availableWidth"]?.doubleValue ?? 1200
        let openStages = Set(params["openStages"]?.stringArrayValue ?? [])
        return FlowLayoutSerializer.serialize(
            detail: detail,
            axis: axis,
            labels: settings.allStepLabels(),
            includeGeometry: includeGeometry,
            availableWidth: availableWidth,
            openStages: openStages
        )
    }

    func handleProjectsCreate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let name = params["name"]?.stringValue ?? ""
        let icon = params["icon"]?.stringValue
        let color = params["color"]?.stringValue
        let fromTask = params["fromTaskId"]?.intValue
        let initialSteps = params["steps"]?.stringArrayValue ?? []
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let created = try await source.createProject(name: name, icon: icon, color: color, fromTask: fromTask)
        var prevID: Int?
        for stepTitle in initialSteps where !stepTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let made = try await source.addStep(projectID: created.id, title: stepTitle, after: prevID.map { [$0] } ?? [], idea: false)
            prevID = made.id
        }
        let detail = try await source.project(id: created.id)
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "project": BridgeWire.projectSummary(detail.project),
            "detail": BridgeWire.projectDetail(detail),
        ])
    }

    func handleProjectsUpdate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let projectId = try (params["projectId"]?.intValue ?? params["id"]?.intValue).map { $0 }
            ?? { throw BridgeRPCError.invalidParams("Missing or invalid integer parameter 'projectId'.") }()
        let name = params["name"]?.stringValue
        let icon = params["icon"]?.stringValue
        let color = params["color"]?.stringValue
        let status: ProjectStatus?
        if let rawStatus = params["status"]?.stringValue {
            guard let parsed = ProjectStatus(rawValue: rawStatus) else {
                throw BridgeRPCError.invalidParams("Project status must be \"active\", \"on_hold\", \"done\", or \"archived\".")
            }
            status = parsed
        } else {
            status = nil
        }
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let cid = try await source.updateProject(id: projectId, name: name, icon: icon, color: color, status: status)
        if let cid { lastUndoChangeID = cid }
        let detail = try await source.project(id: projectId)
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "ok": .bool(true),
            "project": BridgeWire.projectSummary(detail.project),
            "detail": BridgeWire.projectDetail(detail),
            "changeId": .optString(cid),
        ])
    }

    func handleProjectsDissolve(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let projectId = try (params["projectId"]?.intValue ?? params["id"]?.intValue).map { $0 }
            ?? { throw BridgeRPCError.invalidParams("Missing or invalid integer parameter 'projectId'.") }()
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let cid = try await source.dissolveProject(id: projectId)
        if let cid { lastUndoChangeID = cid }
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "ok": .bool(true),
            "projectId": .int(projectId),
            "changeId": .optString(cid),
        ])
    }

    func handleProjectsAddStep(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let projectId = params["projectId"]?.intValue
        let title = try RPCParams.requiredString("title", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw BridgeRPCError.invalidParams("Step 'title' cannot be empty.") }
        let after = params["after"]?.intArrayValue ?? []
        let isIdea = params["isIdea"]?.boolValue ?? false
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let made = try await source.addStep(projectID: projectId, title: title, after: after, idea: isIdea)
        lastUndoChangeID = made.changeID
        let step: ProjectStep
        if let projectId, let detail = try? await source.project(id: projectId),
           let found = detail.steps.first(where: { $0.id == made.id }) {
            step = found
        } else {
            step = ProjectStep(id: made.id, title: made.title, status: .todo, after: after, isIdea: isIdea, projectID: projectId)
        }
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "step": BridgeWire.projectStep(step),
            "changeId": .optString(made.changeID),
        ])
    }

    func handleProjectsUpdateStep(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let stepId = try RPCParams.requiredInt("stepId", in: params)
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        var lastChange: String?
        if let title = params["title"]?.stringValue {
            lastChange = try await source.rename(task: stepId, title: title)
        }
        if let rawStatus = params["status"]?.stringValue {
            guard let parsed = StepStatus(rawValue: rawStatus), parsed != .skipped else {
                throw BridgeRPCError.invalidParams("Status must be \"todo\", \"in_progress\", or \"done\".")
            }
            lastChange = try await source.setStatus(task: stepId, status: parsed)
        }
        if let priority = params["priority"]?.stringValue {
            guard Self.validTaskPriorities.contains(priority) else {
                throw BridgeRPCError.invalidParams("Priority must be \"critical\", \"high\", \"medium\", or \"low\".")
            }
            if let demo = demoStore {
                lastChange = try demo.setPriority(task: stepId, priority: priority) ?? lastChange
            } else if let db = databaseProjects {
                lastChange = try await db.setPriority(task: stepId, priority: priority) ?? lastChange
            }
        }
        if let isIdea = params["isIdea"]?.boolValue {
            lastChange = try await source.setIdea(task: stepId, idea: isIdea)
        }
        if params.keys.contains("projectId") {
            lastChange = try await source.moveTask(id: stepId, toProject: params["projectId"]?.intValue)
        }
        if let addAfter = params["addAfter"]?.intArrayValue {
            for dep in addAfter {
                do {
                    lastChange = try await source.addDependency(task: stepId, after: dep)
                } catch {
                    if error.localizedDescription.lowercased().contains("loop") {
                        throw BridgeRPCError(
                            code: RPCErrorCode.stepMoveRefused,
                            errorType: "STEP_MOVE_REFUSED",
                            message: error.localizedDescription,
                            extra: ["reason": "loop"]
                        )
                    }
                    throw error
                }
            }
        }
        if let removeAfter = params["removeAfter"]?.intArrayValue {
            for dep in removeAfter {
                lastChange = try await source.removeDependency(task: stepId, after: dep)
            }
        }
        if let lastChange { lastUndoChangeID = lastChange }

        var foundStep: ProjectStep?
        if let all = try? await source.projects(includeArchived: true) {
            for proj in all {
                if let detail = try? await source.project(id: proj.id),
                   let match = detail.steps.first(where: { $0.id == stepId }) {
                    foundStep = match
                    break
                }
            }
        }
        if foundStep == nil {
            foundStep = (try? await source.looseTasks())?.first(where: { $0.id == stepId })
        }
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "step": foundStep.map(BridgeWire.projectStep) ?? .object(["id": .int(stepId)]),
        ])
    }

    func handleProjectsMoveStep(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let projectId = try RPCParams.requiredInt("projectId", in: params)
        let stepId = try RPCParams.requiredInt("stepId", in: params)
        let afterStepId = params["afterStepId"]?.intValue
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let detail = try await source.project(id: projectId)
        switch StepMove.plan(moving: stepId, after: afterStepId, steps: detail.steps) {
        case .refused(let reason):
            throw BridgeRPCError(
                code: RPCErrorCode.stepMoveRefused,
                errorType: "STEP_MOVE_REFUSED",
                message: reason.words,
                extra: ["reason": .string(reason.rawValue)]
            )
        case .move(let add, let remove):
            let cid = try await source.applyPlan(add: add, remove: remove, order: [])
            if let cid { lastUndoChangeID = cid }
            let updated = try await source.project(id: projectId)
            await emitTasksUpdated(reason: "projectChange")
            return .object([
                "moved": .bool(true),
                "addedLinks": .array(add.map { .object(["fromStepId": .int($0.after), "toStepId": .int($0.task)]) }),
                "removedLinks": .array(remove.map { .object(["fromStepId": .int($0.after), "toStepId": .int($0.task)]) }),
                "detail": BridgeWire.projectDetail(updated),
            ])
        }
    }

    func handleProjectsSetStepLabel(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let stepId = try RPCParams.requiredInt("stepId", in: params)
        let projectId = params["projectId"]?.intValue
        let rawLabel = params["label"]?.stringValue

        var targetStepIDs = [stepId]
        if let projectId, let source = projectSource, let detail = try? await source.project(id: projectId) {
            let layout = FlowLayout(detail: detail)
            if let card = layout.card(of: stepId), !card.stepIDs.isEmpty {
                targetStepIDs = card.stepIDs.filter { $0 > 0 }
            }
        }
        let cleaned = try settings.setStepLabel(rawLabel, for: targetStepIDs)
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "stepIds": .array(targetStepIDs.map(AnyCodable.int)),
            "label": .optString(cleaned),
        ])
    }

    func handleProjectsSetStepDue(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let stepId = try RPCParams.requiredInt("stepId", in: params)
        guard let source = projectSource else {
            throw BridgeRPCError.storeUnavailable("Project store is unavailable.")
        }
        let clearTime = params["clearTime"]?.boolValue ?? false
        let hasText = (params["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let hasDueDateKey = params.keys.contains("dueDate") || params.keys.contains("day")
        let hasDueTimeKey = params.keys.contains("dueTime")

        let resolvedDay: String?
        var dueTimeUpdate: (present: Bool, value: String?) = (false, nil)
        var clearsTime = clearTime

        if hasText, let text = params["text"]?.stringValue {
            let parsed = parseDueText("task \(text)", now: Date())
            guard let day = parsed.dueDate else {
                throw BridgeRPCError.invalidParams("Could not parse due date from '\(text)'.")
            }
            resolvedDay = day
            if clearTime {
                dueTimeUpdate = (true, nil)
                clearsTime = true
            } else if let parsedTime = parsed.dueTime {
                dueTimeUpdate = (true, parsedTime)
            }
        } else if hasDueDateKey {
            let rawDay = params["dueDate"]?.stringValue ?? params["day"]?.stringValue
            if let day = rawDay, !day.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let cleanDay = day.trimmingCharacters(in: .whitespacesAndNewlines)
                guard LocalTime.date(fromDay: cleanDay) != nil else {
                    throw BridgeRPCError.invalidParams("Due date must be a valid YYYY-MM-DD day.")
                }
                resolvedDay = cleanDay
                if clearTime {
                    dueTimeUpdate = (true, nil)
                    clearsTime = true
                } else if hasDueTimeKey {
                    dueTimeUpdate = (true, params["dueTime"]?.stringValue)
                }
            } else {
                resolvedDay = nil
                dueTimeUpdate = (true, nil)
                clearsTime = true
            }
        } else if clearTime || hasDueTimeKey {
            // Preserve existing dueDate when caller only clears or updates dueTime.
            if let demo = demoStore {
                resolvedDay = demo.dueInfo(id: stepId)?.dueDate
            } else if let db = databaseProjects {
                resolvedDay = (try? await db.fullTask(id: stepId))?.dueDate
            } else {
                resolvedDay = nil
            }
            if clearTime {
                dueTimeUpdate = (true, nil)
                clearsTime = true
            } else {
                dueTimeUpdate = (true, params["dueTime"]?.stringValue)
            }
        } else {
            resolvedDay = nil
            dueTimeUpdate = (true, nil)
            clearsTime = true
        }

        let cid: String?
        let finalDueDate: String?
        let finalDueTime: String?
        if let demo = demoStore {
            let outcome = try demo.setDueWithTime(
                task: stepId,
                day: resolvedDay,
                dueTimeUpdate: dueTimeUpdate,
                clearTime: clearsTime
            )
            cid = outcome.changeID
            finalDueDate = outcome.dueDate
            finalDueTime = outcome.dueTime
        } else if let db = databaseProjects {
            cid = try await db.setDueWithTime(
                task: stepId,
                day: resolvedDay,
                dueTimeUpdate: dueTimeUpdate,
                clearsTime: clearsTime
            )
            let updated = try? await db.fullTask(id: stepId)
            finalDueDate = updated?.dueDate ?? resolvedDay
            finalDueTime = updated?.dueTime ?? (clearsTime ? nil : (dueTimeUpdate.present ? dueTimeUpdate.value : nil))
        } else {
            cid = try await source.setDue(task: stepId, day: resolvedDay)
            finalDueDate = resolvedDay
            finalDueTime = clearsTime ? nil : (dueTimeUpdate.present ? dueTimeUpdate.value : nil)
        }

        if let cid { lastUndoChangeID = cid }
        await emitTasksUpdated(reason: "projectChange")
        return .object([
            "ok": .bool(true),
            "stepId": .int(stepId),
            "dueDate": .optString(finalDueDate),
            "dueTime": .optString(finalDueTime),
        ])
    }

    // MARK: - Settings & Profile Handlers

    func handleSettingsGet(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let tab: BridgeSettingsTab?
        if let raw = params["tab"]?.stringValue {
            guard let parsed = BridgeSettingsTab(rawValue: raw) else {
                throw BridgeRPCError.invalidParams("Unknown settings tab '\(raw)'.")
            }
            tab = parsed
        } else {
            tab = nil
        }
        return settings.getSettings(tab: tab)
    }

    func handleSettingsUpdate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let prefs = params["preferences"]?.objectValue
        let appearance = params["appearance"]?.objectValue
        let ui = params["ui"]?.objectValue
        let ftue = params["ftue"]?.objectValue
        let outcome = try settings.updateSettings(preferences: prefs, appearance: appearance, ui: ui, ftue: ftue)
        await applySettingsSideEffects(changedKeys: outcome.changedKeys)
        emitSettingsUpdated(changedKeys: Array(outcome.changedKeys))
        return outcome.settings
    }

    func handleSettingsResetTab(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawTab = try RPCParams.requiredString("tab", in: params)
        guard let tab = BridgeSettingsTab(rawValue: rawTab) else {
            throw BridgeRPCError.invalidParams("Unknown settings tab '\(rawTab)'.")
        }
        let outcome = try settings.resetTab(tab)
        if tab.rawValue.lowercased() == "ai" || tab.rawValue.lowercased() == "writing" {
            var cfg = aiConfig.current
            cfg.smartAutoSort = settings.smartAutoSort()
            cfg.includeCrossThreadContext = settings.includeCrossThreadContext()
            _ = try? aiConfig.save(cfg)
            emitAIConfigChanged()
        }
        await applySettingsSideEffects(changedKeys: outcome.changedKeys)
        emitSettingsUpdated(changedKeys: Array(outcome.changedKeys))
        return outcome.settings
    }

    private func applySettingsSideEffects(changedKeys: Set<String>) async {
        if changedKeys.contains("refreshSeconds"), let live = liveMailService {
            await live.setPollInterval(TimeInterval(settings.refreshSeconds()))
        }
        if changedKeys.contains("draftWriter") {
            writerChoice.provider = settings.draftWriterProvider()
        }
        let aiKeysTouched = !changedKeys.isDisjoint(with: ["smartAutoSort", "includeCrossThreadContext", "aiScannerRole", "aiWriterRole"])
        if aiKeysTouched {
            var cfg = aiConfig.current
            if changedKeys.contains("smartAutoSort") {
                cfg.smartAutoSort = settings.smartAutoSort()
            }
            if changedKeys.contains("includeCrossThreadContext") {
                cfg.includeCrossThreadContext = settings.includeCrossThreadContext()
            }
            if changedKeys.contains("aiScannerRole") {
                let role = settings.aiScannerRole()
                if role == "automatic" || role == "__auto__" {
                    cfg.scanner = .automatic
                } else if cfg.connection(id: role)?.enabled == true {
                    cfg.scanner = .connection(role)
                }
            }
            if changedKeys.contains("aiWriterRole") {
                let role = settings.aiWriterRole()
                if role == "automatic" || role == "__auto__" {
                    cfg.writer = .automatic
                } else if let conn = cfg.connection(id: role), conn.enabled, conn.kind.supportsWriting {
                    cfg.writer = .connection(role)
                }
            }
            _ = try? aiConfig.save(cfg)
            emitAIConfigChanged()
        }
        if changedKeys.contains("smartAutoSort") || changedKeys.contains("promoAutoFold") {
            await emitMailUpdatedNow(reason: "settings")
        }
    }

    func handleProfileGet() -> AnyCodable {
        let current = settings.getProfile()
        let samples = config.isDemo ? (demoMailService?.sentVoiceSamples() ?? []) : []
        return .object([
            "profile": BridgeWire.voiceProfile(current.profile),
            "isConfigured": .bool(current.isConfigured),
            "suggested": .null,
            "tonePreset": .string(settings.writingTonePreset()),
            "sentMailVoiceMatching": .bool(settings.sentMailVoiceMatching()),
            "voiceSampleCount": .int(settings.voiceSampleCount()),
            "voiceSamples": .array(samples.map(AnyCodable.string)),
        ])
    }

    func handleProfileSave(_ params: [String: AnyCodable]) throws -> AnyCodable {
        guard let obj = params["profile"]?.objectValue else {
            throw BridgeRPCError.invalidParams("Missing 'profile' object.")
        }
        let name = try RPCParams.requiredString("name", in: obj)
        let fullName = obj["fullName"]?.stringValue ?? name
        let casual = obj["casualSignOff"]?.stringValue ?? "Cheers,\n\(name)"
        let formal = obj["formalSignOff"]?.stringValue ?? "Kind Regards,\n\(name)"
        let style = obj["style"]?.stringValue ?? VoiceProfile.plainStyle
        let likeness = obj["likeness"]?.stringValue ?? VoiceProfile.plainLikeness
        let saved = try settings.saveProfile(
            VoiceProfile(name: name, fullName: fullName, casualSignOff: casual, formalSignOff: formal, style: style, likeness: likeness)
        )
        return .object([
            "saved": .bool(true),
            "profile": BridgeWire.voiceProfile(saved),
        ])
    }

    // MARK: - Home Snapshot Companion Method

    func handleHomeSnapshot(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        syncDemoSnapshotIfNeeded()
        let now = Date()
        let cal = LocalTime.calendar
        let parts = cal.dateComponents([.year, .month, .day, .weekday], from: now)
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let monthName = months[max(0, min(11, (parts.month ?? 1) - 1))]
        let weekdayName = weekdays[max(0, min(6, (parts.weekday ?? 1) - 1))]
        let handled = settings.allHandledMarks()

        let smartAutoSort = settings.smartAutoSort() && aiConfig.current.smartAutoSort
        let promoAutoFold = settings.promoAutoFold()
        var needRows: [InboxRow] = []
        var readingRows: [InboxRow] = []
        for row in latestMailSnapshot.rows {
            var enriched = row
            if let hid = handled[row.id] { enriched.handled = hid }
            let cls = BridgeWire.classifyRow(enriched, smartAutoSort: smartAutoSort, promoAutoFold: promoAutoFold)
            if cls.group == "needsYou" && !row.thread.isReplied {
                needRows.append(row)
            } else if cls.group == "fyi" || cls.group == "unread" {
                readingRows.append(row)
            }
        }
        if smartAutoSort && needRows.count > 1 {
            needRows = needRows.filter { BridgeWire.freshBrief(for: $0)?.importance == .high }
                + needRows.filter { BridgeWire.freshBrief(for: $0)?.importance != .high }
        }

        let todayStart = cal.startOfDay(for: now)
        let tomorrowStart = cal.date(byAdding: .day, value: 1, to: todayStart) ?? now.addingTimeInterval(86_400)
        let hidden = Set(settings.hiddenCalendarIDs())
        let editMap = Dictionary(uniqueKeysWithValues: calendarsList.map { ($0.id, $0.canEdit) })
        let todayEvents = calendarEvents.filter { !hidden.contains($0.calendarID) && $0.start < tomorrowStart && $0.end > todayStart }
        let coming = todayEvents.filter { !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }

        let projects = (try? await projectSource?.projects(includeArchived: false))?.filter { $0.status == .active } ?? []
        let canStartTotal = projects.reduce(0) { $0 + $1.canStartCount }

        let todosJSON: [AnyCodable]
        if let demo = demoStore {
            todosJSON = Array(demo.todayTasksJSON().prefix(3))
        } else if let db = databaseProjects {
            let todayTasks = (try? await taskListSource?.today().tasks) ?? []
            let fullAll = (try? await db.allFullTasks(includeDone: false, projectID: nil)) ?? []
            let byID = Dictionary(uniqueKeysWithValues: fullAll.map { (Int($0.id), $0) })
            todosJSON = todayTasks.prefix(3).map { item in
                if let full = byID[item.id] {
                    return BridgeWire.todoItem(
                        item,
                        status: full.status,
                        priority: full.priority,
                        projectId: full.projectID.map(Int.init),
                        recurring: full.recurring,
                        description: full.description,
                        stickyNote: full.stickyNote
                    )
                }
                return BridgeWire.todoItem(item)
            }
        } else {
            let todayTasks = (try? await taskListSource?.today().tasks) ?? []
            todosJSON = todayTasks.prefix(3).map { BridgeWire.todoItem($0) }
        }

        var clauses: [String] = []
        if !needRows.isEmpty { clauses.append(needRows.count == 1 ? "1 person needs you." : "\(needRows.count) people need you.") }
        if !coming.isEmpty { clauses.append(coming.count == 1 ? "1 event left today." : "\(coming.count) events left today.") }
        if canStartTotal > 0 { clauses.append(canStartTotal == 1 ? "1 step can start." : "\(canStartTotal) steps can start.") }
        let sentence = clauses.isEmpty ? "Nothing needs you." : clauses.joined(separator: " ")

        return .object([
            "month": .string(monthName),
            "day": .string("\(parts.day ?? 1)"),
            "dateLine": .string("\(weekdayName), \(parts.year ?? 2026)"),
            "sentence": .string(sentence),
            "needCount": .int(needRows.count),
            "cards": .array(needRows.prefix(6).map {
                BridgeWire.inboxRow($0, handledMessageID: handled[$0.id], htmlMessageIDs: demoMailService?.htmlMessageIDs(for: $0.id) ?? [], smartAutoSort: smartAutoSort, promoAutoFold: promoAutoFold)
            }),
            "more": .int(max(0, needRows.count - 6)),
            "reading": .array(needRows.isEmpty ? readingRows.prefix(3).map {
                BridgeWire.inboxRow($0, handledMessageID: handled[$0.id], htmlMessageIDs: demoMailService?.htmlMessageIDs(for: $0.id) ?? [], smartAutoSort: smartAutoSort, promoAutoFold: promoAutoFold)
            } : []),
            "events": .array(todayEvents.prefix(5).map { BridgeWire.calendarEvent($0, calendarCanEdit: editMap[$0.calendarID] ?? false) }),
            "projects": .array(projects.prefix(5).map(BridgeWire.projectSummary)),
            "todos": .array(todosJSON),
        ])
    }

    // MARK: - Formatting Helpers

    private static func formatShortDay(_ date: Date) -> String {
        let cal = LocalTime.calendar
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let wd = weekdays[(cal.component(.weekday, from: date) - 1 + 7) % 7]
        let day = cal.component(.day, from: date)
        let mo = months[(cal.component(.month, from: date) - 1 + 12) % 12]
        return "\(wd) \(day) \(mo)"
    }

    private static func formatSlotRange(_ start: Date, _ end: Date, zone: TimeZone, is24h: Bool) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let s = cal.dateComponents([.hour, .minute], from: start)
        let e = cal.dateComponents([.hour, .minute], from: end)
        let sh = s.hour ?? 0, sm = s.minute ?? 0, eh = e.hour ?? 0, em = e.minute ?? 0
        if is24h {
            return String(format: "%02d:%02d–%02d:%02d", sh, sm, eh, em)
        }
        func fmt12(_ h: Int, _ m: Int, meridiem: Bool) -> String {
            let h12 = h % 12 == 0 ? 12 : h % 12
            let mins = m == 0 ? "" : String(format: ":%02d", m)
            return "\(h12)\(mins)\(meridiem ? (h < 12 ? "am" : "pm") : "")"
        }
        return "\(fmt12(sh, sm, meridiem: (sh < 12) != (eh < 12)))–\(fmt12(eh, em, meridiem: true))"
    }
}
