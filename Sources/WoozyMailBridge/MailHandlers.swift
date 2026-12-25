// JSON-RPC handlers for mail operations, drafts, scheduled sends, and account management with strict CONTRACT.md and SECURITY.md enforcement.
import Foundation
import WoozyMailCalendar
import WoozyMailCore
import WoozyMailGmail
import WoozyMailIMAP
import WoozyMailOutlook
import WoozyMailService

extension BridgeServer {
    // MARK: - Mail Read & Search Handlers

    func syncDemoSnapshotIfNeeded() {
        if let demo = demoMailService {
            latestMailSnapshot = demo.currentSnapshot
        }
    }

    func buildMailSnapshotPayload(
        includeArchived: Bool,
        archived: [InboxRow]?,
        contacts: [MailAddress]?,
        accounts: [MailAccount]?
    ) -> AnyCodable {
        let handled = settings.allHandledMarks()
        let smartAutoSort = settings.smartAutoSort() && aiConfig.current.smartAutoSort
        let promoAutoFold = settings.promoAutoFold()

        var groupNoReply: [String] = []
        var groupNeedHigh: [String] = []
        var groupNeedOther: [String] = []
        var groupFyi: [String] = []
        var groupBulk: [String] = []
        var groupUnread: [String] = []

        let rows = latestMailSnapshot.rows.map { row -> AnyCodable in
            var enriched = row
            if let handledID = handled[row.id] { enriched.handled = handledID }
            let classification = BridgeWire.classifyRow(enriched, smartAutoSort: smartAutoSort, promoAutoFold: promoAutoFold)
            switch classification.group {
            case "noReply": groupNoReply.append(row.id)
            case "needsYou":
                if smartAutoSort && BridgeWire.freshBrief(for: enriched)?.importance == .high {
                    groupNeedHigh.append(row.id)
                } else {
                    groupNeedOther.append(row.id)
                }
            case "fyi": groupFyi.append(row.id)
            case "bulk": groupBulk.append(row.id)
            default: groupUnread.append(row.id)
            }
            return BridgeWire.inboxRow(
                row,
                handledMessageID: handled[row.id],
                htmlMessageIDs: demoMailService?.htmlMessageIDs(for: row.id) ?? [],
                smartAutoSort: smartAutoSort,
                promoAutoFold: promoAutoFold
            )
        }
        let groupNeed = groupNeedHigh + groupNeedOther

        let snoozed = latestMailSnapshot.snoozed.map { row in
            BridgeWire.inboxRow(
                row,
                handledMessageID: handled[row.id],
                htmlMessageIDs: demoMailService?.htmlMessageIDs(for: row.id) ?? [],
                smartAutoSort: smartAutoSort,
                promoAutoFold: promoAutoFold
            )
        }
        let archivedJSON: AnyCodable = if includeArchived, let archived {
            .array(archived.map {
                BridgeWire.inboxRow($0, handledMessageID: handled[$0.id], smartAutoSort: smartAutoSort, promoAutoFold: promoAutoFold)
            })
        } else {
            .null
        }
        let contactsJSON: AnyCodable = contacts.map { .array($0.map(BridgeWire.address)) } ?? .null
        let resolvedAccounts: [MailAccount]
        if let accounts {
            resolvedAccounts = accounts
        } else {
            var seen = Set<String>()
            resolvedAccounts = (latestMailSnapshot.rows + latestMailSnapshot.snoozed).map(\.account).filter { seen.insert($0.id).inserted }
        }
        let errorsJSON = latestMailSnapshot.accountErrors.mapValues { AnyCodable.string(BridgeScrub.message($0)) }
        let followUpsJSON = latestMailSnapshot.followUps.mapValues { BridgeWire.followUp($0) }

        return .object([
            "seq": .int(nextSeq()),
            "rows": .array(rows),
            "snoozed": .array(snoozed),
            "archived": archivedJSON,
            "accounts": .array(resolvedAccounts.map(BridgeWire.account)),
            "contacts": contactsJSON,
            "engine": BridgeWire.engineStatus(latestMailSnapshot.engine),
            "lastSync": .optDate(latestMailSnapshot.lastSync),
            "readUpTo": .optDate(latestMailSnapshot.readUpTo),
            "accountErrors": .object(errorsJSON),
            "olderNotFetched": .int(latestMailSnapshot.olderNotFetched),
            "followUps": .object(followUpsJSON),
            "labels": .array(latestMailSnapshot.labels.map(BridgeWire.mailLabel)),
            "labelCounts": .object(latestMailSnapshot.labelCounts.mapValues(AnyCodable.int)),
            "labelUnreadCounts": .object(latestMailSnapshot.labelUnreadCounts.mapValues(AnyCodable.int)),
            "smartAutoSort": .bool(smartAutoSort),
            "promoAutoFold": .bool(promoAutoFold),
            "groups": .object([
                "noReply": .array(groupNoReply.map(AnyCodable.string)),
                "need": .array(groupNeed.map(AnyCodable.string)),
                "fyi": .array(groupFyi.map(AnyCodable.string)),
                "bulk": .array(groupBulk.map(AnyCodable.string)),
                "unread": .array(groupUnread.map(AnyCodable.string)),
            ]),
        ])
    }

    func handleMailSnapshot(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        syncDemoSnapshotIfNeeded()
        let includeArchived = params["includeArchived"]?.boolValue ?? false
        let includeContacts = params["includeContacts"]?.boolValue ?? false
        let service = mailService
        let archivedRows = includeArchived ? await service?.archived() : nil
        let contactList = includeContacts ? await service?.contacts() : nil
        let accountList = await service?.accounts()
        if let accountList { knownAccounts = accountList }
        return buildMailSnapshotPayload(
            includeArchived: includeArchived,
            archived: archivedRows,
            contacts: contactList,
            accounts: accountList
        )
    }

    func handleMailRefresh(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        await service.refreshNow()
        syncDemoSnapshotIfNeeded()
        if latestMailSnapshot.lastSync != nil { scheduledSynced = true }
        let errors = latestMailSnapshot.accountErrors.mapValues { AnyCodable.string(BridgeScrub.message($0)) }
        return .object([
            "synced": .bool(true),
            "lastSync": .optDate(latestMailSnapshot.lastSync),
            "accountErrors": .object(errors),
        ])
    }

    func findRow(threadKey: String) async -> InboxRow? {
        syncDemoSnapshotIfNeeded()
        if let row = latestMailSnapshot.rows.first(where: { $0.id == threadKey }) { return row }
        if let row = latestMailSnapshot.snoozed.first(where: { $0.id == threadKey }) { return row }
        if let demo = demoMailService, let row = demo.findRow(threadKey: threadKey) { return row }
        if let service = mailService {
            let archived = await service.archived()
            if let row = archived.first(where: { $0.id == threadKey }) { return row }
        }
        // Found by "Anything left?" past the newest the inbox holds, or in Sent.
        if let row = looseEndsCheck?.rows.first(where: { $0.id == threadKey }) { return row }
        return nil
    }

    func handleMailThread(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let loadRemoteImages = params["loadRemoteImages"]?.boolValue ?? settings.loadRemoteImagesDefault()
        let blockTrackers = params["blockTrackers"]?.boolValue ?? settings.blockTrackersDefault()
        let readBriefIfMissing = params["readBriefIfMissing"]?.boolValue ?? true
        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        guard let row = await findRow(threadKey: threadKey) else {
            throw BridgeRPCError.notFound("Thread '\(threadKey)' was not found.")
        }
        if readBriefIfMissing && row.brief == nil {
            await service.readNow(threadKey: threadKey)
        }
        let currentRow = await findRow(threadKey: threadKey) ?? row

        // SECURITY INVARIANT: Raw unsanitized HTML NEVER leaves WoozyMailBridge.
        var messagesHtml: [String: AnyCodable] = [:]
        var htmlMessageIDs = Set<String>()
        for message in currentRow.thread.messages {
            let rawHTML = await service.bodyHTML(threadKey: threadKey, messageID: message.id) ?? message.bodyHTML
            guard let rawHTML, !rawHTML.isEmpty else { continue }
            htmlMessageIDs.insert(message.id)
            let rendered = renderedPages.page(
                messageID: message.id,
                html: rawHTML,
                loadRemoteImages: loadRemoteImages,
                blockTrackers: blockTrackers
            )
            messagesHtml[message.id] = .object([
                "isDesigned": .bool(rendered.isDesigned),
                "hasWebPictures": .bool(rendered.hasWebPictures),
                "hidesQuotes": .bool(rendered.hidesQuotes),
                "sanitizedHtml": .string(rendered.sanitizedHtml),
                "trackersBlocked": .int(rendered.trackersBlocked),
                "blockedImageCount": .int(rendered.blockedImageCount),
            ])
        }

        // Optional iCalendar (.ics) invitation parsing on small calendar attachments (parsed as text, never executed).
        var inviteJSON: AnyCodable = .null
        if let msg = currentRow.thread.lastIncoming ?? currentRow.thread.lastMessage,
           let calAttachment = msg.attachments.first(where: {
               ICalendar.isCalendarFile(name: $0.name, mimeType: $0.mimeType) && $0.size <= ICalendar.byteLimit
           }) {
            if let fileURL = try? await service.attachment(threadKey: threadKey, messageID: msg.id, attachmentID: calAttachment.id, name: calAttachment.name),
               let data = try? Data(contentsOf: fileURL),
               let invite = ICalendar.invitation(in: data) {
                let myAddresses = await service.accounts().map(\.email)
                inviteJSON = BridgeWire.invitation(invite, myAnswer: invite.answer(for: myAddresses))
            }
        }

        let handledID = settings.handledMessageID(for: threadKey)
        let smartAutoSort = settings.smartAutoSort() && aiConfig.current.smartAutoSort
        let promoAutoFold = settings.promoAutoFold()
        return .object([
            "row": BridgeWire.inboxRow(
                currentRow,
                handledMessageID: handledID,
                htmlMessageIDs: htmlMessageIDs,
                smartAutoSort: smartAutoSort,
                promoAutoFold: promoAutoFold
            ),
            "messagesHtml": .object(messagesHtml),
            "invite": inviteJSON,
        ])
    }

    func handleMailSearch(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let query = try RPCParams.requiredString("query", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            throw BridgeRPCError.invalidParams("Search 'query' cannot be empty.")
        }
        let rawLimit = params["limit"]?.intValue ?? 40
        let limit = min(max(rawLimit, 1), 200)
        let progressive = params["progressive"]?.boolValue ?? false
        let searchId = params["searchId"]?.stringValue
        if progressive && (searchId == nil || searchId!.isEmpty) {
            throw BridgeRPCError.invalidParams("'searchId' is required when progressive is true.")
        }
        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }

        let handled = settings.allHandledMarks()
        var merged: [InboxRow] = []
        var seen = Set<String>()
        var batchIndex = 0

        if progressive, let searchId {
            for try await batch in service.searchProgressively(query, limit: limit) {
                try Task.checkCancellation()
                let fresh = batch.filter { seen.insert($0.id).inserted }
                merged.append(contentsOf: fresh)
                emitNotification(
                    method: "mail.searchBatch",
                    params: .object([
                        "seq": .int(nextSeq()),
                        "searchId": .string(searchId),
                        "batchIndex": .int(batchIndex),
                        "rows": .array(fresh.map { BridgeWire.inboxRow($0, handledMessageID: handled[$0.id]) }),
                        "done": .bool(false),
                    ])
                )
                batchIndex += 1
            }
            emitNotification(
                method: "mail.searchBatch",
                params: .object([
                    "seq": .int(nextSeq()),
                    "searchId": .string(searchId),
                    "batchIndex": .int(batchIndex),
                    "rows": .array([]),
                    "done": .bool(true),
                ])
            )
        } else {
            let results = try await service.search(query, limit: limit)
            for row in results where seen.insert(row.id).inserted {
                merged.append(row)
            }
        }

        merged.sort { $0.thread.lastDate > $1.thread.lastDate }
        return .object([
            "query": .string(query),
            "rows": .array(merged.map { BridgeWire.inboxRow($0, handledMessageID: handled[$0.id]) }),
            "partialErrors": .object([:]),
        ])
    }

    // MARK: - Explicit Mail Mutations (Never Delete!)

    func handleMailArchive(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        try await service.archive(threadKey: threadKey)
        looseEndsDone[threadKey] = Date()
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    func handleMailUnarchive(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        try await service.unarchive(threadKey: threadKey)
        looseEndsDone[threadKey] = nil
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    func handleMailMarkRead(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        await service.markRead(threadKey: threadKey)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    func handleMailMarkUnread(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        try await service.markUnread(threadKey: threadKey)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    func handleMailSetStarred(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let starred = try RPCParams.requiredBool("starred", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        try await service.setStarred(threadKey: threadKey, starred)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey), "starred": .bool(starred)])
    }

    func handleMailSnooze(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let until = try RPCParams.requiredDate("until", in: params)
        let now = Date()
        guard until > now else {
            throw BridgeRPCError.invalidParams("Snooze 'until' must be in the future.")
        }
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        try await service.snooze(threadKey: threadKey, until: until)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        let snooze = Snooze(threadKey: threadKey, until: until, snoozedAt: now, woke: false)
        return .object(["ok": .bool(true), "snooze": BridgeWire.snooze(snooze)])
    }

    func handleMailUnsnooze(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        await service.unsnooze(threadKey: threadKey)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    func handleMailMarkHandled(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let handled = try RPCParams.requiredBool("handled", in: params)
        let messageID: String?
        if handled {
            guard let row = await findRow(threadKey: threadKey) else {
                throw BridgeRPCError.notFound("Thread '\(threadKey)' was not found.")
            }
            messageID = row.thread.lastIncoming?.id ?? row.thread.lastMessage?.id
        } else {
            messageID = nil
        }
        try settings.setHandled(threadKey: threadKey, messageID: messageID)
        await emitMailUpdatedNow(reason: "handled")
        return .object([
            "ok": .bool(true),
            "threadKey": .string(threadKey),
            "handledMessageId": .optString(messageID),
        ])
    }

    // MARK: - Email Labels (Zero-Delete Safety Enforced)

    func handleMailLabelsList(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        syncDemoSnapshotIfNeeded()
        let filterAccountID: String?
        if let raw = params["accountId"], !raw.isNull {
            guard let text = raw.stringValue else {
                throw BridgeRPCError.invalidParams("Parameter 'accountId' must be a string.")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            filterAccountID = trimmed.isEmpty ? nil : trimmed
        } else {
            filterAccountID = nil
        }

        let allLabels = await mailService?.labels() ?? latestMailSnapshot.labels
        let labels: [MailLabel]
        let counts: [String: Int]
        let unreadCounts: [String: Int]
        if let acct = filterAccountID {
            let prefix = "\(acct)/"
            labels = allLabels.filter { $0.accountID == acct }
            counts = latestMailSnapshot.labelCounts.filter { $0.key.hasPrefix(prefix) }
            unreadCounts = latestMailSnapshot.labelUnreadCounts.filter { $0.key.hasPrefix(prefix) }
        } else {
            labels = allLabels
            counts = latestMailSnapshot.labelCounts
            unreadCounts = latestMailSnapshot.labelUnreadCounts
        }

        return .object([
            "labels": .array(labels.map(BridgeWire.mailLabel)),
            "counts": .object(counts.mapValues(AnyCodable.int)),
            "unreadCounts": .object(unreadCounts.mapValues(AnyCodable.int)),
        ])
    }

    func handleMailLabelsCreate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !accountId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'accountId' cannot be empty.")
        }
        let rawName = try RPCParams.requiredString("name", in: params)
        let colorHex: String?
        if let raw = params["colorHex"], !raw.isNull {
            guard let text = raw.stringValue else {
                throw BridgeRPCError.invalidParams("Parameter 'colorHex' must be a string or null.")
            }
            colorHex = text
        } else {
            colorHex = nil
        }

        let cleanName: String
        do {
            cleanName = try MailLabelSafety.validateLabelName(rawName)
        } catch let safety as MailLabelSafetyError {
            throw safety
        } catch {
            throw BridgeRPCError.invalidParams(error.localizedDescription)
        }

        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        let created = try await service.createLabel(accountID: accountId, name: cleanName, colorHex: colorHex)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "labels")
        return .object([
            "label": BridgeWire.mailLabel(created),
        ])
    }

    func handleMailLabelsUpdate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !accountId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'accountId' cannot be empty.")
        }
        let labelId = try RPCParams.requiredString("labelId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !labelId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'labelId' cannot be empty.")
        }
        if MailLabelSafety.isForbiddenSafetyLabel(labelId) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts labels.",
                forbiddenLabelID: labelId
            )
        }
        if MailLabelSafety.isSystemLabelID(labelId) {
            throw BridgeRPCError.invalidParams("System label '\(labelId)' cannot be changed.")
        }

        let rawName = try RPCParams.requiredString("name", in: params)
        let cleanName: String
        do {
            cleanName = try MailLabelSafety.validateLabelName(rawName)
        } catch let safety as MailLabelSafetyError {
            throw safety
        } catch {
            throw BridgeRPCError.invalidParams(error.localizedDescription)
        }

        let colorHex: String?
        if let raw = params["colorHex"], !raw.isNull {
            guard let text = raw.stringValue else {
                throw BridgeRPCError.invalidParams("Parameter 'colorHex' must be a string or null.")
            }
            colorHex = text
        } else {
            colorHex = nil
        }

        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        let updated = try await service.updateLabel(accountID: accountId, labelID: labelId, name: cleanName, colorHex: colorHex)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "labels")
        return .object([
            "label": BridgeWire.mailLabel(updated),
        ])
    }

    func handleMailLabelsApply(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !threadKey.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'threadKey' cannot be empty.")
        }

        let addLabelIds: [String]
        if let rawAdd = params["addLabelIds"], !rawAdd.isNull {
            guard let list = rawAdd.stringArrayValue else {
                throw BridgeRPCError.invalidParams("Parameter 'addLabelIds' must be an array of strings.")
            }
            addLabelIds = list
        } else {
            addLabelIds = []
        }

        let removeLabelIds: [String]
        if let rawRemove = params["removeLabelIds"], !rawRemove.isNull {
            guard let list = rawRemove.stringArrayValue else {
                throw BridgeRPCError.invalidParams("Parameter 'removeLabelIds' must be an array of strings.")
            }
            removeLabelIds = list
        } else {
            removeLabelIds = []
        }

        // Hard safety gate (-32022 SAFETY_VIOLATION) before invoking MailService or any provider.
        do {
            try MailLabelSafety.validateMutation(add: addLabelIds, remove: removeLabelIds)
        } catch let safety as MailLabelSafetyError {
            throw safety
        } catch {
            throw BridgeRPCError.invalidParams(error.localizedDescription)
        }

        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        let labelIDs = try await service.modifyLabels(threadKey: threadKey, add: addLabelIds, remove: removeLabelIds)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "labels")
        return .object([
            "threadKey": .string(threadKey),
            "labelIds": .array(labelIDs.map(AnyCodable.string)),
        ])
    }

    func handleMailLabelsThreads(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !accountId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'accountId' cannot be empty.")
        }
        let labelId = try RPCParams.requiredString("labelId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !labelId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'labelId' cannot be empty.")
        }
        if MailLabelSafety.isForbiddenSafetyLabel(labelId) {
            throw MailLabelSafetyError(
                "Woozy Mail never reads Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: labelId
            )
        }
        if MailLabelSafety.isSystemLabelID(labelId) {
            throw BridgeRPCError.invalidParams("System label '\(labelId)' cannot be queried here.")
        }

        let rawLimit: Int
        if let raw = params["limit"], !raw.isNull {
            guard let n = raw.intValue else {
                throw BridgeRPCError.invalidParams("Parameter 'limit' must be an integer.")
            }
            rawLimit = n
        } else {
            rawLimit = 50
        }
        let limit = min(max(rawLimit, 1), 200)

        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        let rows = try await service.threads(withLabel: labelId, accountID: accountId, limit: limit)
        let handled = settings.allHandledMarks()
        let smartAutoSort = settings.smartAutoSort() && aiConfig.current.smartAutoSort
        let promoAutoFold = settings.promoAutoFold()
        return .object([
            "labelKey": .string("\(accountId)/\(labelId)"),
            "rows": .array(rows.map {
                BridgeWire.inboxRow(
                    $0,
                    handledMessageID: handled[$0.id],
                    htmlMessageIDs: demoMailService?.htmlMessageIDs(for: $0.id) ?? [],
                    smartAutoSort: smartAutoSort,
                    promoAutoFold: promoAutoFold
                )
            }),
        ])
    }

    func handleMailLabelsSetAiRule(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !accountId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'accountId' cannot be empty.")
        }
        let labelId = try RPCParams.requiredString("labelId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !labelId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'labelId' cannot be empty.")
        }
        if MailLabelSafety.isForbiddenSafetyLabel(labelId) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: labelId
            )
        }
        if MailLabelSafety.isSystemLabelID(labelId) {
            throw BridgeRPCError.invalidParams("System label '\(labelId)' cannot use AI label rules.")
        }
        let autoApply = try RPCParams.requiredBool("autoApply", in: params)
        let aiRule: String?
        if let raw = params["aiRule"], !raw.isNull {
            guard let text = raw.stringValue else {
                throw BridgeRPCError.invalidParams("Parameter 'aiRule' must be a string or null.")
            }
            aiRule = MailLabelAI.validateRule(text)
        } else {
            aiRule = nil
        }

        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        let updated = try await service.setLabelAIRule(
            accountID: accountId,
            labelID: labelId,
            autoApply: autoApply,
            aiRule: aiRule
        )
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "labels")
        return .object([
            "label": BridgeWire.mailLabel(updated),
        ])
    }

    func handleMailLabelsDismissSuggestion(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !threadKey.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'threadKey' cannot be empty.")
        }
        let labelId = try RPCParams.requiredString("labelId", in: params)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !labelId.isEmpty else {
            throw BridgeRPCError.invalidParams("Parameter 'labelId' cannot be empty.")
        }
        if MailLabelSafety.isForbiddenSafetyLabel(labelId) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: labelId
            )
        }
        if MailLabelSafety.isSystemLabelID(labelId) {
            throw BridgeRPCError.invalidParams("System label '\(labelId)' cannot be dismissed here.")
        }

        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        try await service.dismissSuggestedLabel(threadKey: threadKey, labelID: labelId)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "labels")
        return .object([
            "ok": .bool(true),
        ])
    }

    // MARK: - AI Drafting & Sending (Explicit User Action Only)

    func handleMailDraftReply(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        try await handleMailDraftV14(params)
    }

    func handleMailAdjustDraft(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let draft = try RPCParams.requiredString("draft", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = try RPCParams.requiredString("instruction", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, !instruction.isEmpty else {
            throw BridgeRPCError.invalidParams("Both 'draft' and 'instruction' must be non-empty.")
        }
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        let adjusted = try await service.adjustDraft(threadKey: threadKey, draft: draft, instruction: instruction)
        return .object([
            "threadKey": .string(threadKey),
            "draft": .string(adjusted),
        ])
    }

    func handleMailComposeDraft(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let to: [String]
        if let arr = params["to"]?.stringArrayValue {
            to = arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let rawTo = params["to"]?.stringValue {
            to = rawTo.split(whereSeparator: { $0 == "," || $0 == ";" })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            to = []
        }
        let subject = (params["subject"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDirection = params["direction"]?.stringValue ?? params["instruction"]?.stringValue
        guard let direction = rawDirection?.trimmingCharacters(in: .whitespacesAndNewlines), !direction.isEmpty else {
            throw BridgeRPCError.invalidParams("Missing or invalid string parameter 'direction'.")
        }
        let toneParam = params["tone"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let overrideObj = params["writerOverride"]?.objectValue
        let effectiveToneID = (toneParam?.isEmpty == false) ? toneParam! : settings.writingTonePreset()
        let (writerLabel, modelLabel) = resolveWriterSummary(override: overrideObj)

        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }

        let text: String
        if let demo = demoMailService {
            let baseText = try await demo.composeDraft(to: to, subject: subject, direction: direction)
            text = Self.applyDemoTone(baseText, tone: effectiveToneID)
        } else if let live = liveMailService {
            var voice = settings.getProfile().profile
            if let toneParam, !toneParam.isEmpty {
                if let starter = BridgeToneStarter.find(toneParam) {
                    voice.style = starter.styleText
                } else {
                    voice.style = toneParam
                }
            }
            let customEngine: (any BriefEngine)? = overrideObj != nil ? try resolveEngineForOverride(overrideObj) : nil
            do {
                text = try await live.composeDraftWithOptions(
                    to: to,
                    subject: subject,
                    direction: direction,
                    voiceOverride: voice,
                    engineOverride: customEngine
                )
            } catch {
                if overrideObj == nil, let routingEngine {
                    let liveStatus = await routingEngine.status()
                    if liveStatus != .ready {
                        throw BridgeRPCError.engineUnavailable(error.localizedDescription, status: liveStatus)
                    }
                }
                throw error
            }
        } else if overrideObj != nil || (toneParam != nil && !toneParam!.isEmpty) {
            let engine = try resolveEngineForOverride(overrideObj)
            var voice = settings.getProfile().profile
            if let toneParam, !toneParam.isEmpty {
                if let starter = BridgeToneStarter.find(toneParam) {
                    voice.style = starter.styleText
                } else {
                    voice.style = toneParam
                }
            }
            let recipient = to.first ?? ""
            let recipientName: String = {
                if let lt = recipient.firstIndex(of: "<") {
                    let prefix = recipient[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t"))
                    if !prefix.isEmpty { return prefix }
                    if let gt = recipient[lt...].firstIndex(of: ">") {
                        let addr = String(recipient[recipient.index(after: lt)..<gt])
                        return addr.split(separator: "@").first.map(String.init) ?? ""
                    }
                }
                return recipient.split(separator: "@").first.map(String.init) ?? recipient
            }()
            text = try await engine.compose(
                to: recipientName,
                subject: subject,
                direction: direction,
                known: false,
                voice: voice
            )
        } else {
            text = try await service.composeDraft(to: to, subject: subject, direction: direction)
        }

        let derivedSubject: String
        if !subject.isEmpty {
            derivedSubject = HeaderText.oneLine(subject)
        } else {
            let oneLine = HeaderText.oneLine(direction)
            let clipped = oneLine.count > 64 ? String(oneLine.prefix(64)).trimmingCharacters(in: .whitespaces) : oneLine
            if let first = clipped.first {
                derivedSubject = first.uppercased() + clipped.dropFirst()
            } else {
                derivedSubject = "Quick note"
            }
        }
        return .object([
            "draft": .string(text),
            "body": .string(text),
            "subject": .string(derivedSubject),
            "writerUsed": .string(writerLabel),
            "modelUsed": .optString(modelLabel),
            "toneApplied": .string(effectiveToneID),
        ])
    }

    private func resolveAttachments(_ files: [BridgeComposeFile], using service: any MailService) async throws -> [URL] {
        var urls: [URL] = []
        urls.reserveCapacity(files.count)
        for file in files {
            switch file.source {
            case .local(let path):
                urls.append(URL(fileURLWithPath: path))
            case .forwarded(let threadKey, let attachment):
                let fetched = try await service.attachment(
                    threadKey: threadKey,
                    messageID: attachment.messageID,
                    attachmentID: attachment.id,
                    name: attachment.name
                )
                urls.append(fetched)
            }
        }
        return urls
    }

    func handleMailSendReply(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let body = try RPCParams.requiredString("body", in: params)
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeRPCError.invalidParams("Reply 'body' cannot be empty.")
        }
        let replyAll = params["replyAll"]?.boolValue ?? true
        let answering = params["answering"]?.stringValue
        let skipAttachmentCheck = params["skipAttachmentCheck"]?.boolValue ?? false
        let sendAnyway = params["sendAnyway"]?.boolValue ?? false
        let files = try BridgeComposeFile.parseList(params["files"])

        guard BridgeComposeFile.totalBytes(files) <= BridgeComposeFile.refuseBytes else {
            throw BridgeRPCError(
                code: RPCErrorCode.attachmentTooLarge,
                errorType: "ATTACHMENT_TOO_LARGE",
                message: "Combined attachments exceed the 25 MB limit."
            )
        }
        if files.isEmpty && !skipAttachmentCheck && AttachmentCheck.mentions(body) {
            throw BridgeRPCError(
                code: RPCErrorCode.missingAttachmentCheck,
                errorType: "MISSING_ATTACHMENT_CHECK",
                message: "Your reply mentions an attachment, but no files are attached. Send anyway?"
            )
        }
        if let saved = settings.getDrafts().replies[threadKey], saved.maySent && !sendAnyway {
            throw BridgeRPCError(
                code: RPCErrorCode.sendUnknownMayHaveSent,
                errorType: "SEND_UNKNOWN_MAY_HAVE_SENT",
                message: "An earlier send of this reply may have gone through. Check Sent before sending again.",
                extra: ["mayHaveSent": true, "threadKey": .string(threadKey)]
            )
        }

        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        guard let row = await findRow(threadKey: threadKey) else {
            throw BridgeRPCError.notFound("Thread '\(threadKey)' was not found.")
        }
        let attachmentURLs = try await resolveAttachments(files, using: service)
        let accountKey = row.account.id.lowercased()

        inFlightSendCount += 1
        inFlightSendAccounts.insert(accountKey)
        defer {
            inFlightSendCount -= 1
            inFlightSendAccounts.remove(accountKey)
        }

        let outgoing = OutgoingReply(threadKey: threadKey, body: body, replyAll: replyAll, attachments: attachmentURLs, answering: answering)
        do {
            try await service.send(outgoing)
        } catch is CancellationError {
            // SAFETY INVARIANT (§2.3): Cancellation after provider dispatch MUST report mayHaveSent=true.
            try? settings.saveReplyDraft(
                threadKey: threadKey,
                reply: BridgeSavedDrafts.Reply(text: body, replyAll: replyAll, files: files, answering: answering, maySent: true)
            )
            throw BridgeRPCError(
                code: RPCErrorCode.sendUnknownMayHaveSent,
                errorType: "SEND_UNKNOWN_MAY_HAVE_SENT",
                message: "Sending was interrupted after dispatch. Check Sent before trying again.",
                extra: ["mayHaveSent": true, "threadKey": .string(threadKey)]
            )
        } catch {
            let failure = SendFailure.from(error)
            if case .unknown = failure {
                try? settings.saveReplyDraft(
                    threadKey: threadKey,
                    reply: BridgeSavedDrafts.Reply(text: body, replyAll: replyAll, files: files, answering: answering, maySent: true)
                )
            }
            throw failure
        }

        try? settings.deleteReplyDraft(threadKey: threadKey)
        looseEndsDone[threadKey] = Date()
        syncDemoSnapshotIfNeeded()
        let newMessageID = (await findRow(threadKey: threadKey))?.thread.lastMessage?.id ?? ""
        await emitMailUpdatedNow(reason: "mutation")
        return .object([
            "sent": .bool(true),
            "threadKey": .string(threadKey),
            "messageId": .string(newMessageID),
        ])
    }

    func handleMailSendNew(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params).lowercased()
        let rawTo = params["to"]?.stringArrayValue ?? []
        let rawCc = params["cc"]?.stringArrayValue ?? []
        let rawBcc = params["bcc"]?.stringArrayValue ?? []
        let subject = params["subject"]?.stringValue ?? ""
        let body = params["body"]?.stringValue ?? ""
        let skipAttachmentCheck = params["skipAttachmentCheck"]?.boolValue ?? false
        let files = try BridgeComposeFile.parseList(params["files"])

        let parsedTo = Recipients.read(rawTo.joined(separator: ","))
        let parsedCc = Recipients.read(rawCc.joined(separator: ","))
        let parsedBcc = Recipients.read(rawBcc.joined(separator: ","))
        guard parsedTo.invalid.isEmpty && parsedCc.invalid.isEmpty && parsedBcc.invalid.isEmpty else {
            let bad = (parsedTo.invalid + parsedCc.invalid + parsedBcc.invalid).joined(separator: ", ")
            throw BridgeRPCError.invalidParams("Invalid recipient address: \(bad)")
        }
        guard !(parsedTo.valid + parsedCc.valid + parsedBcc.valid).isEmpty else {
            throw BridgeRPCError.invalidParams("At least one recipient in to, cc, or bcc is required.")
        }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeRPCError.invalidParams("Email requires a subject or body.")
        }
        guard BridgeComposeFile.totalBytes(files) <= BridgeComposeFile.refuseBytes else {
            throw BridgeRPCError(
                code: RPCErrorCode.attachmentTooLarge,
                errorType: "ATTACHMENT_TOO_LARGE",
                message: "Combined attachments exceed the 25 MB limit."
            )
        }
        if files.isEmpty && !skipAttachmentCheck && AttachmentCheck.mentions(body) {
            throw BridgeRPCError(
                code: RPCErrorCode.missingAttachmentCheck,
                errorType: "MISSING_ATTACHMENT_CHECK",
                message: "Your email mentions an attachment, but no files are attached. Send anyway?"
            )
        }

        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        let accounts = await service.accounts()
        guard accounts.contains(where: { $0.id == accountId }) else {
            throw BridgeRPCError.notFound("Account '\(accountId)' is not active.")
        }
        let attachmentURLs = try await resolveAttachments(files, using: service)

        inFlightSendCount += 1
        inFlightSendAccounts.insert(accountId)
        defer {
            inFlightSendCount -= 1
            inFlightSendAccounts.remove(accountId)
        }

        let outgoing = OutgoingEmail(
            accountID: accountId,
            to: parsedTo.valid,
            cc: parsedCc.valid,
            bcc: parsedBcc.valid,
            subject: HeaderText.oneLine(subject),
            body: body,
            attachments: attachmentURLs
        )
        do {
            try await service.sendNew(outgoing)
        } catch is CancellationError {
            throw BridgeRPCError(
                code: RPCErrorCode.sendUnknownMayHaveSent,
                errorType: "SEND_UNKNOWN_MAY_HAVE_SENT",
                message: "Sending was interrupted after dispatch. Check Sent before trying again.",
                extra: ["mayHaveSent": true]
            )
        } catch {
            throw SendFailure.from(error)
        }

        try? settings.deleteNewEmailDraft()
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        let messageId = demoMailService?.latestSentMessageID() ?? ""
        return .object([
            "sent": .bool(true),
            "accountId": .string(accountId),
            "messageId": .string(messageId),
        ])
    }

    func handleMailAttachment(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let messageId = try RPCParams.requiredString("messageId", in: params)
        let attachmentId = try RPCParams.requiredString("attachmentId", in: params)
        let name = try RPCParams.requiredString("name", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }

        let safeName = AttachmentNames.safe(name)
        let fileURL = try await service.attachment(threadKey: threadKey, messageID: messageId, attachmentID: attachmentId, name: safeName)
        // Defense in depth: ensure OS untrusted quarantine mark is present (com.apple.quarantine / NTFS :Zone.Identifier).
        if !Quarantine.isMarked(fileURL) {
            try Quarantine.mark(fileURL)
        }
        let size = PlatformPaths.fileSize(atPath: fileURL.nativeFilePath) ?? 0
        let row = await findRow(threadKey: threadKey)
        let mime = row?.thread.messages.first(where: { $0.id == messageId })?
            .attachments.first(where: { $0.id == attachmentId })?.mimeType ?? "application/octet-stream"

        return .object([
            "localPath": .string(fileURL.nativeFilePath),
            "name": .string(safeName),
            "size": .int(size),
            "mimeType": .string(mime),
            "quarantined": .bool(Quarantine.isMarked(fileURL)),
        ])
    }

    // MARK: - Companion Mail Parity Extensions

    func handleMailMakeTask(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        let row = await findRow(threadKey: threadKey)
        let explicitTitle = params["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = (row?.brief?.task.title ?? row?.thread.subject ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (explicitTitle?.isEmpty == false) ? explicitTitle! : fallbackTitle
        guard !title.isEmpty else {
            throw BridgeRPCError.invalidParams("Task title cannot be empty.")
        }
        let project: String?
        if params.keys.contains("project") {
            let rawProject = params["project"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            project = (rawProject?.isEmpty == false) ? rawProject : nil
        } else {
            project = row?.brief?.task.project
        }
        let priority = params["priority"]?.stringValue.flatMap(TaskPriority.init(rawValue:))
            ?? row?.brief?.task.priority
            ?? .medium
        let includeDeadline: Bool
        if let explicitInclude = params["includeDeadline"]?.boolValue {
            includeDeadline = explicitInclude
        } else if params.keys.contains("dueDate") {
            let dueVal = params["dueDate"]
            let cleared = (dueVal?.isNull ?? true) || (dueVal?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? false)
            includeDeadline = !cleared
        } else {
            includeDeadline = true
        }
        // CONTRACT.md: A task's due date is ONLY ever the brief's deadline (never invented).
        let deadline = includeDeadline ? row?.brief?.deadline : nil
        let senderLine = row?.thread.lastIncoming?.from.displayName ?? ""
        let newTask = NewTask(title: title, project: project, priority: priority, deadline: deadline, threadURL: row?.thread.webURL, senderLine: senderLine)
        let link = try await service.makeTask(threadKey: threadKey, task: newTask)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        if !config.isDemo {
            await emitTasksUpdated(reason: "mutation")
        }
        return .object(["link": BridgeWire.taskLink(link)])
    }

    func handleMailCompleteTask(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        let priorChangeID = (await findRow(threadKey: threadKey))?.link?.changeID
        try await service.completeTask(threadKey: threadKey)
        syncDemoSnapshotIfNeeded()
        let changeID = (await findRow(threadKey: threadKey))?.link?.changeID ?? priorChangeID
        await emitMailUpdatedNow(reason: "mutation")
        if !config.isDemo {
            await emitTasksUpdated(reason: "mutation")
        }
        return .object([
            "ok": .bool(true),
            "threadKey": .string(threadKey),
            "changeId": .optString(changeID),
        ])
    }

    func handleMailUndoTask(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        try await service.undoTask(threadKey: threadKey)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        if !config.isDemo {
            await emitTasksUpdated(reason: "mutation")
        }
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    func handleMailSetFollowUp(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let due = try RPCParams.requiredDate("due", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        let now = Date()
        let since = (await findRow(threadKey: threadKey))?.thread.messages.filter(\.isFromMe).map(\.date).max() ?? now
        let followUp = FollowUp(threadKey: threadKey, due: due, since: min(since, now))
        try await service.setFollowUp(followUp)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "followUp": BridgeWire.followUp(followUp)])
    }

    func handleMailClearFollowUp(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        await service.clearFollowUp(threadKey: threadKey)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "threadKey": .string(threadKey)])
    }

    // MARK: - Anything left?

    /// Who is waiting on him, who hasn't answered him, and mailbox drafts never sent. With `look` it reads every mailbox (reads
    /// only); without, it sorts what the last look and the inbox hold now, at once. `lookedAt` is null until a look has come back,
    /// and `problems` names every account that could not be read whole.
    func handleMailLooseEnds(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let look = params["look"]?.boolValue ?? false
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        if look {
            let started = Date()
            var check = await service.looseEnds()
            // Nothing could be reached: what was found last time stays, with why.
            if check.checked.isEmpty, let kept = looseEndsCheck, !kept.checked.isEmpty {
                check.rows = kept.rows; check.inInbox = kept.inInbox; check.drafts = kept.drafts; check.letGo = kept.letGo
            }
            looseEndsCheck = check
            looseEndsDone = looseEndsDone.filter { $0.value >= started }
        }
        syncDemoSnapshotIfNeeded()
        let snapshot = latestMailSnapshot
        let check = looseEndsCheck
        // An account removed since the look is left out.
        let known = Set((await service.accounts()).map(\.id))
        let handled = settings.allHandledMarks()
        let inbox = Set(snapshot.rows.map(\.id))
        let found = (check?.rows ?? []).filter { !inbox.contains($0.id) && looseEndsDone[$0.id] == nil && known.contains($0.account.id) }
        let rows = (snapshot.rows + found).map { row in
            var row = row
            if let mark = handled[row.id] { row.handled = mark }
            return row
        }
        let leaving = Set(snapshot.snoozed.map(\.id)).union(settings.listScheduled().compactMap(\.threadKey))
        let ends = LookingForLooseEnds.find(
            rows: rows, inInbox: inbox.union(check?.inInbox ?? []),
            drafts: (check?.drafts ?? []).filter { known.contains($0.accountID) },
            letGo: check?.letGo ?? [:], followUps: snapshot.followUps, leaving: leaving, now: Date())
        func wire(_ row: InboxRow) -> AnyCodable { BridgeWire.inboxRow(row, handledMessageID: handled[row.id]) }
        return .object([
            "owed": .array(ends.owed.map(wire)),
            "silent": .array(ends.silent.map(wire)),
            "drafts": .array(ends.drafts.map { draft in
                .object([
                    "id": .string(draft.id),
                    "accountId": .string(draft.accountID),
                    "to": .array(draft.to.map(AnyCodable.string)),
                    "subject": .string(draft.subject),
                    "savedAt": .optDate(draft.savedAt),
                    "webUrl": .optString(draft.webURL?.absoluteString),
                    "version": .string(draft.version),
                ])
            }),
            "checked": .array((check?.checked ?? []).filter { known.contains($0.id) }.map { .string($0.id) }),
            "problems": .object((check?.problems ?? [:]).filter { known.contains($0.key) }.mapValues { .string(BridgeScrub.message($0)) }),
            "cutShort": .array((check?.cutShort ?? []).intersection(known).sorted().map(AnyCodable.string)),
            "draftsUnread": .array((check?.draftsUnread ?? []).intersection(known).sorted().map(AnyCodable.string)),
            "lookedAt": .optDate(check?.at),
            "days": .int(LookingForLooseEnds.days),
            "limit": .int(LookingForLooseEnds.limit),
        ])
    }

    /// Nothing more is needed on a thread (up to its newest message) or a draft (this saving of it), or with `on` false, takes that
    /// back. Kept on this computer. Nothing is archived, sent or changed in the mailbox.
    func handleMailSetLetGo(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let key = try RPCParams.requiredString("key", in: params)
        let on = try RPCParams.requiredBool("on", in: params)
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        var version: String?
        if on {
            if let draft = looseEndsCheck?.drafts.first(where: { $0.id == key }) {
                version = draft.version
            } else {
                version = await findRow(threadKey: key)?.thread.lastMessage?.id
            }
            guard version != nil else { throw BridgeRPCError.notFound("'\(key)' was not found.") }
        }
        try await service.setLetGo(threadKey: key, messageID: version)
        looseEndsCheck?.letGo[key] = version
        return .object(["ok": .bool(true), "key": .string(key)])
    }

    func handleMailSetSenderRule(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawAddress = (params["address"]?.stringValue ?? params["email"]?.stringValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let address = rawAddress?.lowercased(), !address.isEmpty else {
            throw BridgeRPCError.invalidParams("Missing or invalid string parameter 'address'.")
        }
        let rule: SenderRule?
        if let raw = params["rule"], !raw.isNull {
            guard let s = raw.stringValue, let parsed = SenderRule(rawValue: s) else {
                throw BridgeRPCError.invalidParams("Parameter 'rule' must be \"show\", \"fold\", or null.")
            }
            rule = parsed
        } else {
            rule = nil
        }
        guard let service = mailService else { throw BridgeRPCError.storeUnavailable("Mail service is still starting.") }
        await service.setSenderRule(rule, for: address)
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "mutation")
        return .object(["ok": .bool(true), "address": .string(address), "rule": .optString(rule?.rawValue)])
    }

    // MARK: - Scheduled Sends Handlers

    func handleScheduledList() -> AnyCodable {
        let items = settings.listScheduled()
        let clockArmed = config.isDemo || scheduledSynced || Date().timeIntervalSince(startedAt) >= 180
        return .object([
            "items": .array(items.map { $0.toAnyCodable() }),
            "clockArmed": .bool(clockArmed),
        ])
    }

    func handleScheduledCreate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let sendAt = try RPCParams.requiredDate("sendAt", in: params)
        let now = Date()
        guard sendAt > now else {
            throw BridgeRPCError.invalidParams("Scheduled 'sendAt' must be in the future.")
        }
        let accountId = try RPCParams.requiredString("accountId", in: params).lowercased()
        let threadKey = params["threadKey"]?.stringValue
        let replyAll = params["replyAll"]?.boolValue ?? true
        let answering = params["answering"]?.stringValue
        let to = params["to"]?.stringArrayValue ?? []
        let cc = params["cc"]?.stringArrayValue ?? []
        let bcc = params["bcc"]?.stringArrayValue ?? []
        let subject = params["subject"]?.stringValue ?? ""
        let body = try RPCParams.requiredString("body", in: params)
        let name = params["name"]?.stringValue ?? (to.first ?? "Recipient")
        let skipAttachmentCheck = params["skipAttachmentCheck"]?.boolValue ?? false
        let files = try BridgeComposeFile.parseList(params["files"])

        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeRPCError.invalidParams("Scheduled email 'body' cannot be empty.")
        }
        guard BridgeComposeFile.totalBytes(files) <= BridgeComposeFile.refuseBytes else {
            throw BridgeRPCError(code: RPCErrorCode.attachmentTooLarge, errorType: "ATTACHMENT_TOO_LARGE", message: "Combined attachments exceed 25 MB.")
        }
        if files.isEmpty && !skipAttachmentCheck && AttachmentCheck.mentions(body) {
            throw BridgeRPCError(
                code: RPCErrorCode.missingAttachmentCheck,
                errorType: "MISSING_ATTACHMENT_CHECK",
                message: "Your message mentions an attachment, but none is attached."
            )
        }

        let id = UUID().uuidString
        var keptFiles: [BridgeComposeFile] = []
        if !files.isEmpty {
            guard let service = mailService else {
                throw BridgeRPCError.storeUnavailable("Mail service is still starting; please try scheduling with attachments again in a moment.")
            }
            let resolvedURLs = try await resolveAttachments(files, using: service)
            let pairs = zip(files, resolvedURLs).map { (name: $0.0.name, url: $0.1) }
            keptFiles = try settings.copyScheduledFiles(pairs, id: id)
        }

        let item = BridgeScheduledEmail(
            id: id,
            sendAt: sendAt,
            setAt: now,
            accountId: accountId,
            threadKey: threadKey,
            replyAll: replyAll,
            answering: answering,
            to: to,
            cc: cc,
            bcc: bcc,
            subject: HeaderText.oneLine(subject),
            body: body,
            files: keptFiles,
            name: name,
            state: .waiting
        )
        guard settings.putScheduled(item) else {
            throw BridgeRPCError.storeUnavailable("Could not save scheduled.json to disk.")
        }
        if let threadKey {
            try? settings.deleteReplyDraft(threadKey: threadKey)
        } else {
            try? settings.deleteNewEmailDraft()
        }
        await emitMailUpdatedNow(reason: "scheduled")
        emitStatusChanged()
        return .object(["item": item.toAnyCodable()])
    }

    func handleScheduledUpdate(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let id = try RPCParams.requiredString("id", in: params)
        guard let existing = settings.scheduledItem(id: id) else {
            throw BridgeRPCError.notFound("Scheduled email '\(id)' was not found.")
        }
        guard existing.state != .sending else {
            throw BridgeRPCError(
                code: RPCErrorCode.accountBusySending,
                errorType: "ACCOUNT_BUSY_SENDING",
                message: "That scheduled email is currently sending."
            )
        }
        let nextSendAt = try RPCParams.optionalDate("sendAt", in: params)
        if let nextSendAt, nextSendAt <= Date() {
            throw BridgeRPCError.invalidParams("Updated 'sendAt' must be in the future.")
        }
        let retryFailed = params["retryFailed"]?.boolValue ?? false
        if existing.state == .failed && existing.maySent && !retryFailed && nextSendAt != nil {
            throw BridgeRPCError(
                code: RPCErrorCode.sendUnknownMayHaveSent,
                errorType: "SEND_UNKNOWN_MAY_HAVE_SENT",
                message: "This email may already have been sent. Pass retryFailed=true only after checking Sent.",
                extra: ["mayHaveSent": true]
            )
        }

        guard let updated = settings.updateScheduled(id: id, { item in
            if let nextSendAt { item.sendAt = nextSendAt }
            if let subject = params["subject"]?.stringValue { item.subject = HeaderText.oneLine(subject) }
            if let body = params["body"]?.stringValue { item.body = body }
            if let to = params["to"]?.stringArrayValue { item.to = to }
            if let cc = params["cc"]?.stringArrayValue { item.cc = cc }
            if let bcc = params["bcc"]?.stringArrayValue { item.bcc = bcc }
            if let replyAll = params["replyAll"]?.boolValue { item.replyAll = replyAll }
            if retryFailed {
                item.state = .waiting
                item.reason = nil
                item.maySent = false
                item.newer = false
            }
        }) else {
            throw BridgeRPCError.storeUnavailable("Could not persist updated scheduled email.")
        }

        await emitMailUpdatedNow(reason: "scheduled")
        emitStatusChanged()
        return .object(["item": updated.toAnyCodable()])
    }

    func handleScheduledCancel(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let id = try RPCParams.requiredString("id", in: params)
        let restoreToDraft = params["restoreToDraft"]?.boolValue ?? true
        guard let existing = settings.scheduledItem(id: id) else {
            throw BridgeRPCError.notFound("Scheduled email '\(id)' was not found.")
        }
        guard existing.state != .sending else {
            throw BridgeRPCError(
                code: RPCErrorCode.accountBusySending,
                errorType: "ACCOUNT_BUSY_SENDING",
                message: "That scheduled email is already sending and cannot be cancelled."
            )
        }
        guard let removed = settings.removeScheduled(id: id, removeCopiedFiles: !restoreToDraft) else {
            throw BridgeRPCError.storeUnavailable("Could not update scheduled.json.")
        }

        var restoredDraft: AnyCodable = .null
        if restoreToDraft {
            if let threadKey = removed.threadKey {
                let reply = BridgeSavedDrafts.Reply(
                    text: removed.body,
                    replyAll: removed.replyAll,
                    files: removed.files,
                    answering: removed.answering,
                    maySent: removed.maySent
                )
                try? settings.saveReplyDraft(threadKey: threadKey, reply: reply)
                restoredDraft = reply.toAnyCodable()
            } else {
                let email = BridgeSavedDrafts.NewEmail(
                    accountId: removed.accountId,
                    to: removed.to.joined(separator: ", "),
                    cc: removed.cc.joined(separator: ", "),
                    bcc: removed.bcc.joined(separator: ", "),
                    showsCc: !removed.cc.isEmpty,
                    showsBcc: !removed.bcc.isEmpty,
                    subject: removed.subject,
                    body: removed.body,
                    line: "",
                    files: removed.files
                )
                try? settings.saveNewEmailDraft(email)
                restoredDraft = email.toAnyCodable()
            }
        }

        await emitMailUpdatedNow(reason: "scheduled")
        emitStatusChanged()
        return .object([
            "cancelled": .bool(true),
            "id": .string(id),
            "restoredDraft": restoredDraft,
        ])
    }

    // MARK: - Local Drafts Handlers

    func handleDraftsList() -> AnyCodable {
        .object(["drafts": settings.getDrafts().toAnyCodable()])
    }

    func handleDraftsSave(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let kind = try RPCParams.requiredString("kind", in: params)
        switch kind {
        case "reply":
            let threadKey = try RPCParams.requiredString("threadKey", in: params)
            guard let replyObj = params["reply"]?.objectValue else {
                throw BridgeRPCError.invalidParams("Missing 'reply' object.")
            }
            let text = replyObj["text"]?.stringValue ?? ""
            let replyAll = replyObj["replyAll"]?.boolValue ?? true
            let files = try BridgeComposeFile.parseList(replyObj["files"])
            let answering = replyObj["answering"]?.stringValue
            let maySent = replyObj["maySent"]?.boolValue ?? false
            try settings.saveReplyDraft(
                threadKey: threadKey,
                reply: BridgeSavedDrafts.Reply(text: text, replyAll: replyAll, files: files, answering: answering, maySent: maySent)
            )
            return .object(["saved": .bool(true)])
        case "newEmail":
            if params["newEmail"]?.isNull == true {
                try settings.deleteNewEmailDraft()
                return .object(["saved": .bool(true)])
            }
            guard let emailObj = params["newEmail"]?.objectValue else {
                throw BridgeRPCError.invalidParams("Missing 'newEmail' object.")
            }
            let files = try BridgeComposeFile.parseList(emailObj["files"])
            let email = BridgeSavedDrafts.NewEmail(
                accountId: emailObj["accountId"]?.stringValue ?? "",
                to: emailObj["to"]?.stringValue ?? "",
                cc: emailObj["cc"]?.stringValue ?? "",
                bcc: emailObj["bcc"]?.stringValue ?? "",
                showsCc: emailObj["showsCc"]?.boolValue ?? false,
                showsBcc: emailObj["showsBcc"]?.boolValue ?? false,
                subject: emailObj["subject"]?.stringValue ?? "",
                body: emailObj["body"]?.stringValue ?? "",
                line: emailObj["line"]?.stringValue ?? "",
                files: files
            )
            try settings.saveNewEmailDraft(email)
            return .object(["saved": .bool(true)])
        default:
            throw BridgeRPCError.invalidParams("Draft 'kind' must be \"reply\" or \"newEmail\".")
        }
    }

    func handleDraftsDelete(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let kind = try RPCParams.requiredString("kind", in: params)
        switch kind {
        case "reply":
            let threadKey = try RPCParams.requiredString("threadKey", in: params)
            try settings.deleteReplyDraft(threadKey: threadKey)
            return .object(["deleted": .bool(true)])
        case "newEmail":
            try settings.deleteNewEmailDraft()
            return .object(["deleted": .bool(true)])
        default:
            throw BridgeRPCError.invalidParams("Draft 'kind' must be \"reply\" or \"newEmail\".")
        }
    }

    // MARK: - Accounts Handlers

    func handleAccountsList() async throws -> AnyCodable {
        let signatures = settings.allSignatures()
        let listed: [(account: MailAccount, hidden: Bool)]
        let imapConfigs: [String: IMAPAccountSettings]
        let outlookSettings: OutlookSettings?
        let gogInstalled: Bool
        let gogCreds: Bool
        let gogMessage: String?

        let nativeOAuthConfigured: Bool
        let nativeEmails: Set<String>
        if let demo = demoMailService {
            listed = demo.listedAccounts()
            imapConfigs = [
                DemoMailService.fastmail.id: IMAPAccountSettings(
                    email: DemoMailService.fastmail.email,
                    label: DemoMailService.fastmail.label,
                    colorIndex: DemoMailService.fastmail.colorIndex,
                    imap: ServerSettings(host: "imap.fastmail.com", port: 993, security: .tls, username: DemoMailService.fastmail.email),
                    smtp: ServerSettings(host: "smtp.fastmail.com", port: 465, security: .tls, username: DemoMailService.fastmail.email)
                ),
            ]
            outlookSettings = OutlookSettings(clientID: "00000000-0000-0000-0000-000000000000", tenant: "organizations", accounts: [])
            gogInstalled = true
            gogCreds = true
            gogMessage = nil
            nativeOAuthConfigured = true
            nativeEmails = demoNativeGoogleEmails
        } else {
            listed = await listLiveAccounts(whenGogFails: await mailService?.accounts() ?? [])
            let imapEntries = IMAPAccounts.load(home: config.homeDir)
            imapConfigs = Dictionary(uniqueKeysWithValues: imapEntries.map { ($0.email.lowercased(), $0) })
            outlookSettings = try? OutlookAccounts.load(home: config.homeDir)
            let auth = liveGoogleAuth()
            nativeOAuthConfigured = await auth.hasClientConfig()
            let keychainEmails = await auth.signedInEmails()
            let configuredNative = GmailAccounts.nativeAccounts(home: config.homeDir).map(\.id)
            nativeEmails = Set(keychainEmails + configuredNative)
            let readiness = await GmailSignIn().readiness()
            switch readiness {
            case nil:
                gogInstalled = true; gogCreds = true; gogMessage = nil
            case .gogMissing:
                gogInstalled = false; gogCreds = false; gogMessage = readiness?.errorDescription
            case .noCredentials:
                gogInstalled = true; gogCreds = false; gogMessage = readiness?.errorDescription
            case let other?:
                gogInstalled = true; gogCreds = false; gogMessage = other.errorDescription
            }
        }

        let accountsJSON: [AnyCodable] = listed.map { entry in
            let id = entry.account.id
            let authMode: String = switch entry.account.kind {
            case .gmail: nativeEmails.contains(id) ? "oauth" : "gog"
            case .outlook: "outlook"
            case .imap: "imap"
            }
            let imapMeta: AnyCodable = imapConfigs[id].map { cfg in
                .object([
                    "imap": Self.serverSettingsJSON(cfg.imap),
                    "smtp": Self.serverSettingsJSON(cfg.smtp),
                ])
            } ?? .null
            return .object([
                "account": BridgeWire.account(entry.account),
                "hidden": .bool(entry.hidden),
                "authMode": .string(authMode),
                "signature": .optString(signatures[id]),
                "error": .optString(latestMailSnapshot.accountErrors[id].map(BridgeScrub.message)),
                "imapConfig": imapMeta,
            ])
        }

        return .object([
            "accounts": .array(accountsJSON),
            "gmailReadiness": .object([
                "gogInstalled": .bool(gogInstalled),
                "credentialsConfigured": .bool(gogCreds),
                "nativeOAuthConfigured": .bool(nativeOAuthConfigured),
                "nativeEmails": .array(Array(nativeEmails).sorted().map(AnyCodable.string)),
                "message": .optString(gogMessage),
            ]),
            "outlookConfig": .object([
                "clientId": .optString(outlookSettings?.hasClientID == true ? outlookSettings?.clientID : nil),
                "tenant": .string(outlookSettings?.tenant ?? "organizations"),
            ]),
        ])
    }

    func handleAccountsUpdateMeta(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params).lowercased()
        let label = params["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorIndex = params["colorIndex"]?.intValue
        let hidden = params["hidden"]?.boolValue
        let hasSignature = params.keys.contains("signature")
        let signature = params["signature"]?.stringValue

        if hasSignature {
            try settings.setSignature(signature, for: accountId)
        }

        if let demo = demoMailService {
            guard let updated = demo.updateAccountMeta(accountId: accountId, label: label, colorIndex: colorIndex, hidden: hidden) else {
                throw BridgeRPCError.notFound("Account '\(accountId)' was not found.")
            }
            syncDemoSnapshotIfNeeded()
            await emitMailUpdatedNow(reason: "accounts")
            emitStatusChanged()
            return .object(["ok": .bool(true), "account": BridgeWire.account(updated)])
        }

        let listed = await listLiveAccounts(whenGogFails: await mailService?.accounts() ?? [])
        guard let existing = listed.first(where: { $0.account.id == accountId }) else {
            throw BridgeRPCError.notFound("Account '\(accountId)' was not found.")
        }

        switch existing.account.kind {
        case .gmail:
            try settings.setGmailMeta(existing.account.email, label: label, colorIndex: colorIndex, hidden: hidden)
        case .outlook:
            try OutlookAccounts.update(email: existing.account.email, label: label, colorIndex: colorIndex, home: config.homeDir)
        case .imap:
            var all = IMAPAccounts.load(home: config.homeDir)
            if let idx = all.firstIndex(where: { $0.email.lowercased() == accountId }) {
                if let label, !label.isEmpty { all[idx].label = label }
                if let colorIndex { all[idx].colorIndex = colorIndex }
                try IMAPAccounts.save(all, home: config.homeDir)
            }
        }

        if label != nil || colorIndex != nil || hidden != nil {
            await reloadLiveAccounts()
        }
        var updated = existing.account
        if let label, !label.isEmpty { updated.label = label }
        if let colorIndex { updated.colorIndex = colorIndex }
        return .object(["ok": .bool(true), "account": BridgeWire.account(updated)])
    }

    func handleAccountsAddGmail(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawEmail = try RPCParams.requiredString("email", in: params)
        guard let validEmail = GmailSignIn.validAddress(rawEmail) else {
            throw BridgeRPCError.invalidParams("That doesn't look like a valid email address.")
        }
        let label = params["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorIndex = params["colorIndex"]?.intValue

        if let demo = demoMailService {
            let acct = MailAccount(email: validEmail, kind: .gmail, label: (label?.isEmpty == false ? label! : "Gmail"), colorIndex: colorIndex ?? 3)
            demo.addAccount(acct)
            syncDemoSnapshotIfNeeded()
            await emitMailUpdatedNow(reason: "accounts")
            emitStatusChanged()
            return .object(["added": .bool(true), "account": BridgeWire.account(acct)])
        }

        let signIn = GmailSignIn()
        let addedEmail = try await signIn.add(validEmail) { [weak self] progress in
            guard let self else { return }
            Task {
                switch progress {
                case .openingBrowser:
                    await self.emitNotification(
                        method: "accounts.gmailProgress",
                        params: .object(["seq": .int(await self.nextSeq()), "email": .string(validEmail), "stage": "openingBrowser", "url": .null])
                    )
                case .signInPage(let url):
                    // Security invariant: only forward verified https://accounts.google.com URLs.
                    guard url.scheme == "https", url.host == "accounts.google.com" else { return }
                    await self.emitNotification(
                        method: "accounts.gmailProgress",
                        params: .object(["seq": .int(await self.nextSeq()), "email": .string(validEmail), "stage": "signInPage", "url": .string(url.absoluteString)])
                    )
                }
            }
        }
        try settings.setGmailMeta(addedEmail, label: label, colorIndex: colorIndex, hidden: false)
        await reloadLiveAccounts(renewing: [addedEmail.lowercased()])
        let acct = MailAccount(email: addedEmail, kind: .gmail, label: (label?.isEmpty == false ? label! : "Gmail"), colorIndex: colorIndex ?? 0)
        return .object(["added": .bool(true), "account": BridgeWire.account(acct)])
    }

    func handleAccountsOutlookDeviceStart(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let label = params["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Outlook"
        let colorIndex = params["colorIndex"]?.intValue

        if config.isDemo {
            let sid = "odc-\(UUID().uuidString.prefix(12).lowercased())"
            let session = OutlookDeviceSession(id: sid, label: label, colorIndex: colorIndex, intervalSeconds: 5)
            session.transition(.completed(email: "demo-outlook@northfield.example"))
            outlookSessions[sid] = session
            return .object([
                "sessionId": .string(sid),
                "userCode": "DEMO-2026",
                "verificationUrl": "https://microsoft.com/devicelogin",
                "message": "To sign in, open https://microsoft.com/devicelogin and enter DEMO-2026.",
                "expiresAt": .string(BridgeDates.format(Date().addingTimeInterval(900))),
                "intervalSeconds": .int(5),
            ])
        }

        let existing = try? OutlookAccounts.load(home: config.homeDir)
        let clientID = (params["clientId"]?.stringValue ?? existing?.clientID ?? "").trimmingCharacters(in: .whitespaces)
        let tenant = (params["tenant"]?.stringValue ?? existing?.tenant ?? "organizations").trimmingCharacters(in: .whitespaces)
        guard OutlookAccounts.isClientID(clientID) else {
            throw BridgeRPCError.invalidParams("Valid Microsoft Application (client) ID GUID is required.")
        }
        guard OutlookAccounts.isTenant(tenant) else {
            throw BridgeRPCError.invalidParams("Tenant must be 'organizations', 'common', a domain, or a tenant GUID.")
        }
        try OutlookAccounts.setClient(id: clientID, tenant: tenant, home: config.homeDir)

        let auth = OutlookAuth(clientID: clientID, tenant: tenant)
        let prompt = try await auth.startSignIn()
        guard prompt.verificationURL.scheme?.lowercased() == "https" else {
            throw BridgeRPCError.safetyViolation("Verification URL must use HTTPS.")
        }

        let sessionID = "odc-\(UUID().uuidString.prefix(12).lowercased())"
        let session = OutlookDeviceSession(id: sessionID, label: label.isEmpty ? "Outlook" : label, colorIndex: colorIndex, intervalSeconds: 5)
        let pollTask = Task {
            do {
                let email = try await auth.finishSignIn(prompt)
                session.transition(.completed(email: email))
            } catch is CancellationError {
                session.transition(.cancelled)
            } catch OutlookAuthError.codeExpired {
                session.transition(.expired)
            } catch OutlookAuthError.declined {
                session.transition(.declined)
            } catch {
                session.transition(.failed(BridgeScrub.message(error.localizedDescription)))
            }
        }
        session.attach(task: pollTask)
        outlookSessions[sessionID] = session

        return .object([
            "sessionId": .string(sessionID),
            "userCode": .string(prompt.userCode),
            "verificationUrl": .string(prompt.verificationURL.absoluteString),
            "message": .string(prompt.message),
            "expiresAt": .string(BridgeDates.format(prompt.expiresAt)),
            "intervalSeconds": .int(session.intervalSeconds),
        ])
    }

    func handleAccountsOutlookDevicePoll(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let sessionID = try RPCParams.requiredString("sessionId", in: params)
        let cancel = params["cancel"]?.boolValue ?? false
        guard let session = outlookSessions[sessionID] else {
            throw BridgeRPCError.notFound("Outlook sign-in session '\(sessionID)' was not found.")
        }
        if cancel {
            session.cancel()
            outlookSessions.removeValue(forKey: sessionID)
            return .object(["status": "cancelled", "intervalSeconds": .int(session.intervalSeconds), "account": .null, "error": .null])
        }

        switch session.state {
        case .pending:
            return .object(["status": "pending", "intervalSeconds": .int(session.intervalSeconds), "account": .null, "error": .null])
        case .completed(let email):
            outlookSessions.removeValue(forKey: sessionID)
            let acct = MailAccount(email: email, kind: .outlook, label: session.label, colorIndex: session.colorIndex ?? 1)
            if let demo = demoMailService {
                demo.addAccount(acct)
                syncDemoSnapshotIfNeeded()
                await emitMailUpdatedNow(reason: "accounts")
                emitStatusChanged()
            } else {
                try OutlookAccounts.addSignedIn(email, label: session.label, colorIndex: session.colorIndex, home: config.homeDir)
                await reloadLiveAccounts(renewing: [email.lowercased()])
            }
            return .object(["status": "completed", "intervalSeconds": .int(session.intervalSeconds), "account": BridgeWire.account(acct), "error": .null])
        case .expired:
            outlookSessions.removeValue(forKey: sessionID)
            return .object(["status": "expired", "intervalSeconds": .int(session.intervalSeconds), "account": .null, "error": "The sign-in code expired."])
        case .declined:
            outlookSessions.removeValue(forKey: sessionID)
            return .object(["status": "declined", "intervalSeconds": .int(session.intervalSeconds), "account": .null, "error": "Sign-in was declined."])
        case .cancelled:
            outlookSessions.removeValue(forKey: sessionID)
            return .object(["status": "cancelled", "intervalSeconds": .int(session.intervalSeconds), "account": .null, "error": .null])
        case .failed(let message):
            outlookSessions.removeValue(forKey: sessionID)
            return .object(["status": "failed", "intervalSeconds": .int(session.intervalSeconds), "account": .null, "error": .string(message)])
        }
    }

    private func resolveAndValidateImapParams(_ params: [String: AnyCodable]) throws -> (settings: IMAPAccountSettings, password: String, needsConfirm: Bool) {
        let email = try RPCParams.requiredString("email", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard HeaderText.isMailbox(email) else {
            throw BridgeRPCError.invalidParams("A valid email address is required.")
        }
        if ProviderTable.isOAuthOnly(email: email) {
            throw BridgeRPCError(
                code: RPCErrorCode.oauthRequired,
                errorType: "OAUTH_REQUIRED",
                message: "This domain requires OAuth sign-in rather than an IMAP app password."
            )
        }
        let password = try RPCParams.requiredString("password", in: params)
        guard !password.isEmpty else {
            throw BridgeRPCError.invalidParams("An app password is required.")
        }
        let confirmGuessed = params["confirmGuessedServers"]?.boolValue ?? false
        let lookup = ProviderTable.lookup(email: email)
        let explicitImap = params["imap"]?.objectValue
        let explicitSmtp = params["smtp"]?.objectValue

        let imapSettings = try parseServerSettings(explicitImap, fallback: lookup?.imap, kind: "imap")
        let smtpSettings = try parseServerSettings(explicitSmtp, fallback: lookup?.smtp, kind: "smtp")
        let guessed = (explicitImap == nil || explicitSmtp == nil) && (lookup?.isKnown != true)

        if guessed && !confirmGuessed {
            throw BridgeRPCError(
                code: RPCErrorCode.guessedServersUnconfirmed,
                errorType: "GUESSED_SERVERS_UNCONFIRMED",
                message: "Server names were guessed from your domain. Confirm the IMAP and SMTP hosts before sending your password.",
                extra: [
                    "resolvedImap": Self.serverSettingsJSON(imapSettings),
                    "resolvedSmtp": Self.serverSettingsJSON(smtpSettings),
                    "needsConfirm": true,
                ]
            )
        }
        guard imapSettings.isUsable && smtpSettings.isUsable else {
            throw BridgeRPCError.invalidParams("IMAP or SMTP host, port, or username is invalid.")
        }
        let label = params["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = (label?.isEmpty == false) ? label! : (lookup?.name ?? "Mail")
        let colorIndex = params["colorIndex"]?.intValue
        return (
            IMAPAccountSettings(email: email, label: resolvedLabel, colorIndex: colorIndex, imap: imapSettings, smtp: smtpSettings),
            password,
            guessed
        )
    }

    private func parseServerSettings(_ obj: [String: AnyCodable]?, fallback: ServerSettings?, kind: String) throws -> ServerSettings {
        guard let obj else {
            guard let fallback else {
                throw BridgeRPCError.invalidParams("Missing '\(kind)' server settings.")
            }
            return fallback
        }
        let host = (obj["host"]?.stringValue ?? fallback?.host ?? "").trimmingCharacters(in: .whitespaces)
        let port = obj["port"]?.intValue ?? fallback?.port ?? (kind == "imap" ? 993 : 465)
        let securityStr = (obj["security"]?.stringValue ?? fallback?.security.rawValue ?? "tls").lowercased()
        guard let security = ServerSecurity(rawValue: securityStr) else {
            // SECURITY.md: Plaintext IMAP/SMTP is strictly forbidden.
            throw BridgeRPCError.safetyViolation("Only TLS ('tls') or STARTTLS ('starttls') connections are permitted for \(kind.uppercased()).")
        }
        let username = obj["username"]?.stringValue ?? fallback?.username ?? ""
        return ServerSettings(host: host, port: port, security: security, username: username)
    }

    private static func serverSettingsJSON(_ s: ServerSettings) -> AnyCodable {
        .object([
            "host": .string(s.host),
            "port": .int(s.port),
            "security": .string(s.security.rawValue),
            "username": .string(s.username),
        ])
    }

    func handleAccountsTestImap(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let resolved = try resolveAndValidateImapParams(params)
        if !config.isDemo {
            try await IMAPProvider.test(settings: resolved.settings, password: resolved.password)
        }
        return .object([
            "ok": .bool(true),
            "resolvedImap": Self.serverSettingsJSON(resolved.settings.imap),
            "resolvedSmtp": Self.serverSettingsJSON(resolved.settings.smtp),
            "needsConfirm": .bool(resolved.needsConfirm),
            "imapOk": .bool(true),
            "smtpOk": .bool(true),
            "archiveFolder": "Archive",
            "message": "Connected to IMAP and SMTP.",
        ])
    }

    func handleAccountsAddImap(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let resolved = try resolveAndValidateImapParams(params)
        if let demo = demoMailService {
            let acct = resolved.settings.account
            demo.addAccount(acct)
            syncDemoSnapshotIfNeeded()
            await emitMailUpdatedNow(reason: "accounts")
            emitStatusChanged()
            return .object(["added": .bool(true), "account": BridgeWire.account(acct)])
        }

        // Verify TLS 1.2+ credentials first; never persist password on failed connection test.
        try await IMAPProvider.test(settings: resolved.settings, password: resolved.password)
        // Store password ONLY in OS credential store (macOS Keychain / Windows Credential Manager).
        let store = PlatformPasswordStore()
        try store.setPassword(resolved.password, for: resolved.settings.email)
        try IMAPAccounts.upsert(resolved.settings, home: config.homeDir)
        await reloadLiveAccounts(renewing: [resolved.settings.email.lowercased()])
        return .object([
            "added": .bool(true),
            "account": BridgeWire.account(resolved.settings.account),
        ])
    }

    func handleAccountsRemove(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let accountId = try RPCParams.requiredString("accountId", in: params).lowercased()
        guard !inFlightSendAccounts.contains(accountId) else {
            throw BridgeRPCError(
                code: RPCErrorCode.accountBusySending,
                errorType: "ACCOUNT_BUSY_SENDING",
                message: "Cannot remove this account while an email from it is currently sending."
            )
        }

        if let demo = demoMailService {
            guard let removed = demo.removeAccount(id: accountId) else {
                throw BridgeRPCError.notFound("Account '\(accountId)' was not found.")
            }
            let wasNative = demoNativeGoogleEmails.remove(accountId) != nil
            syncDemoSnapshotIfNeeded()
            await emitMailUpdatedNow(reason: "accounts")
            emitStatusChanged()
            let revoke: String? = (removed.kind == .gmail && !wasNative) ? "gog auth remove '\(removed.email)'" : nil
            return .object([
                "removed": .bool(true),
                "accountId": .string(accountId),
                "kind": .string(removed.kind.rawValue),
                "manualRevokeCommand": .optString(revoke),
            ])
        }

        let listed = await listLiveAccounts(whenGogFails: await mailService?.accounts() ?? [])
        guard let existing = listed.first(where: { $0.account.id == accountId }) else {
            throw BridgeRPCError.notFound("Account '\(accountId)' was not found.")
        }

        var manualRevoke: String? = nil
        switch existing.account.kind {
        case .gmail:
            let isNative = GmailAccounts.isNative(existing.account.email, home: config.homeDir)
            if isNative {
                try? await liveGoogleAuth().signOut(existing.account.email)
                try? GmailAccounts.removeNative(existing.account.email, home: config.homeDir)
                let remaining = await GmailAccounts.listDetailed(home: config.homeDir)
                if remaining.gog?.contains(where: { $0.id == accountId }) == true {
                    try? settings.setGmailMeta(existing.account.email, hidden: true)
                    manualRevoke = "gog auth remove '\(existing.account.email)'"
                }
            } else {
                try settings.setGmailMeta(existing.account.email, hidden: true)
                manualRevoke = "gog auth remove '\(existing.account.email)'"
            }
        case .outlook:
            try OutlookAccounts.remove(email: existing.account.email, home: config.homeDir)
            try? PlatformTokenStore().removeRefreshToken(for: existing.account.email)
        case .imap:
            try IMAPAccounts.remove(email: existing.account.email, home: config.homeDir)
            try? PlatformPasswordStore().removePassword(for: existing.account.email)
        }

        await reloadLiveAccounts(forgetting: [accountId])
        return .object([
            "removed": .bool(true),
            "accountId": .string(accountId),
            "kind": .string(existing.account.kind.rawValue),
            "manualRevokeCommand": .optString(manualRevoke),
        ])
    }
}
