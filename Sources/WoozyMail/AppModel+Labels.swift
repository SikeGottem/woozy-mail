// User email label state, AI suggestions, optimistic toggle/dismiss rollback, unread counts, label filtering, picker lifecycle, and create/edit actions.
import Foundation
import ObjectiveC
import Observation
import WoozyMailCore

/// Per-`AppModel` observable container holding optimistically dismissed AI label suggestions (keyed by threadKey -> labelIDs).
@MainActor
@Observable
private final class DismissedSuggestionsBox {
    var dismissed: [String: Set<String>] = [:]
    @ObservationIgnored var inFlight: Set<String> = []
}

private nonisolated(unsafe) var dismissedSuggestionsKey: UInt8 = 0

extension AppModel {
    private var dismissedSuggestionsBox: DismissedSuggestionsBox {
        if let box = objc_getAssociatedObject(self, &dismissedSuggestionsKey) as? DismissedSuggestionsBox {
            return box
        }
        let box = DismissedSuggestionsBox()
        objc_setAssociatedObject(self, &dismissedSuggestionsKey, box, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return box
    }
    // MARK: Derived label collections

    /// All user labels known across connected accounts (snapshot merged with just-created/edited labels), sorted deterministically.
    var allUserLabels: [MailLabel] {
        _ = snapshot; _ = optimisticLabels
        var byKey: [String: MailLabel] = Dictionary(minimumCapacity: snapshot.labels.count + optimisticLabels.count)
        for label in snapshot.labels where label.kind == .user {
            byKey[label.key] = label
        }
        for (key, label) in optimisticLabels {
            byKey[key] = label
        }
        return byKey.values.sorted {
            if $0.accountID != $1.accountID { return $0.accountID < $1.accountID }
            let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
            return cmp == .orderedSame ? $0.id < $1.id : cmp == .orderedAscending
        }
    }

    /// User labels visible in the sidebar Labels section, narrowed to the active account filter when set.
    var visibleLabels: [MailLabel] {
        let all = allUserLabels
        guard let account = shownAccountFilter?.lowercased() else { return all }
        return all.filter { $0.accountID == account }
    }

    /// The currently selected sidebar filter label, if any.
    var selectedLabel: MailLabel? {
        guard let key = selectedLabelKey else { return nil }
        return allUserLabels.first { $0.key == key }
    }

    /// All user labels belonging to a single account, sorted alphabetically.
    func labels(forAccount accountID: String) -> [MailLabel] {
        let acct = accountID.lowercased()
        return allUserLabels.filter { $0.accountID == acct }
    }

    /// Resolves the user labels currently applied to `row` (including optimistic `labelOverrides`), sorted alphabetically.
    func labels(for row: InboxRow) -> [MailLabel] {
        _ = snapshot; _ = labelOverrides; _ = optimisticLabels
        let ids = Set(labelOverrides[row.id] ?? row.thread.labelIDs)
        guard !ids.isEmpty else { return [] }
        let acct = row.account.id.lowercased()
        let resolved = allUserLabels.filter { $0.accountID == acct && ids.contains($0.id) }
        return resolved.sorted {
            let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
            return cmp == .orderedSame ? $0.id < $1.id : cmp == .orderedAscending
        }
    }

    /// Resolves unapplied AI-suggested labels for `row`, excluding already-applied labels, `autoApplied` entries, and optimistically dismissed suggestions.
    func suggestedLabels(for row: InboxRow) -> [(MailLabel, SuggestedLabel)] {
        _ = snapshot; _ = labelOverrides; _ = optimisticLabels
        let dismissed = dismissedSuggestionsBox.dismissed[row.id] ?? []
        guard let raw = row.brief?.suggestedLabels, !raw.isEmpty else { return [] }
        let appliedIDs = Set(labelOverrides[row.id] ?? row.thread.labelIDs)
        let acct = row.account.id.lowercased()
        let accountLabelsByID = Dictionary(
            allUserLabels.filter { $0.accountID == acct }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seen = Set<String>()
        var result: [(MailLabel, SuggestedLabel)] = []
        for suggestion in raw {
            let id = suggestion.labelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty,
                  !suggestion.autoApplied,
                  suggestion.confidence >= MailLabelAI.suggestThreshold,
                  !appliedIDs.contains(id),
                  !dismissed.contains(id),
                  !MailLabelSafety.isSystemLabelID(id),
                  !MailLabelSafety.isForbiddenSafetyLabel(id),
                  seen.insert(id).inserted,
                  let label = accountLabelsByID[id] else {
                continue
            }
            result.append((label, suggestion))
        }
        return result
    }

    /// Map of label ID -> display name for `accountID`, used by `MailQuery.matches` for `label:` filtering.
    func labelNamesByID(forAccount accountID: String) -> [String: String] {
        var map: [String: String] = [:]
        for label in labels(forAccount: accountID) {
            map[label.id] = label.name
        }
        return map
    }

    // MARK: Counts (total + unread, optimistically updated)

    /// Total known threads bearing `label`, adjusted for optimistic `labelOverrides`.
    func labelCount(for label: MailLabel) -> Int {
        _ = snapshot; _ = labelOverrides
        var total = snapshot.labelCounts[label.key] ?? 0
        for (threadKey, nextIDs) in labelOverrides {
            guard let base = labelBaseState(for: threadKey), base.accountID == label.accountID else { continue }
            let had = base.labelIDs.contains(label.id)
            let has = nextIDs.contains(label.id)
            if !had && has { total += 1 }
            else if had && !has { total -= 1 }
        }
        return max(0, total)
    }

    /// Unread threads bearing `label`, updated optimistically on both label toggles (`labelOverrides`) and read/unread marks (`readKeys`/`unreadKeys`).
    func labelUnreadCount(for label: MailLabel) -> Int {
        _ = snapshot; _ = labelOverrides; _ = readKeys; _ = unreadKeys
        var total = snapshot.labelUnreadCounts[label.key] ?? 0
        let touched = Set(labelOverrides.keys).union(readKeys).union(unreadKeys)
        for threadKey in touched {
            guard let base = labelBaseState(for: threadKey), base.accountID == label.accountID else { continue }
            let hadLabel = base.labelIDs.contains(label.id)
            let hasLabel = (labelOverrides[threadKey] ?? base.labelIDs).contains(label.id)
            let wasUnread = base.isUnread
            let isUnread = unreadKeys.contains(threadKey) ? true : (readKeys.contains(threadKey) ? false : base.isUnread)
            let countedBefore = hadLabel && wasUnread
            let countedAfter = hasLabel && isUnread
            if !countedBefore && countedAfter { total += 1 }
            else if countedBefore && !countedAfter { total -= 1 }
        }
        return max(0, total)
    }

    /// Un-overlaid snapshot/cache state for `threadKey` so optimistic deltas never double-count.
    private func labelBaseState(for threadKey: String) -> (accountID: String, labelIDs: [String], isUnread: Bool)? {
        if let raw = rawRowForLabels(threadKey) {
            let baseIDs = labelOverrideBases[threadKey] ?? raw.thread.labelIDs
            return (raw.account.id.lowercased(), baseIDs, raw.thread.isUnread)
        }
        return nil
    }

    // MARK: Picker & editor lifecycle

    /// Opens the floating Label Picker anchored to `target` (or `actionKey`), closing snooze/follow-up menus.
    func openLabelPicker(for target: String? = nil, anchor: String = "toolbar") {
        guard let key = target ?? actionKey, row(key) != nil else { return }
        snoozeMenuKey = nil
        closeFollowUpMenu()
        labelPickerAnchor = anchor
        labelPicker = LabelPickerState()
        labelPickerKey = key
    }

    /// Dismisses the floating Label Picker popover and resets transient picker state.
    func closeLabelPicker() {
        labelPickerKey = nil
        labelPicker = LabelPickerState()
    }

    /// Account-scoped labels shown inside the open Label Picker.
    var labelPickerAccountLabels: [MailLabel] {
        guard let key = labelPickerKey, let accountID = row(key)?.account.id else { return [] }
        return labels(forAccount: accountID)
    }

    /// Filtered labels for the open Label Picker query.
    var labelPickerFilteredLabels: [MailLabel] {
        let trimmed = labelPicker.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = labelPickerAccountLabels
        guard !trimmed.isEmpty else { return all }
        return all.filter {
            $0.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// Whether the inline `Create "<query>"` row is displayed inside the open Label Picker.
    var labelPickerShowsCreateQueryRow: Bool {
        let trimmed = labelPicker.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !labelPickerAccountLabels.contains { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }

    /// Total keyboard-navigable rows in the open Label Picker.
    var labelPickerTotalSelectableRows: Int {
        labelPickerFilteredLabels.count + (labelPickerShowsCreateQueryRow ? 1 : 0)
    }

    /// Switches the open Label Picker into inline-create mode with an optional prefilled label name.
    func openLabelPickerCreate(prefill: String) {
        labelPicker.newName = prefill
        labelPicker.createError = nil
        labelPicker.creating = true
    }

    /// Cancels inline creation inside the open Label Picker, returning to the search list without closing the picker.
    func cancelLabelPickerCreate() {
        labelPicker.creating = false
        labelPicker.createError = nil
    }

    /// Moves the highlighted row in the open Label Picker by `delta`.
    func moveLabelPickerSelection(by delta: Int) {
        let total = labelPickerTotalSelectableRows
        guard total > 0 else { return }
        labelPicker.selection = min(max(0, labelPicker.selection + delta), total - 1)
    }

    /// Activates the currently highlighted label or quick-create row in the open Label Picker.
    func activateHighlightedLabelPickerRow() {
        guard let threadKey = labelPickerKey else { return }
        let items = labelPickerFilteredLabels
        if items.indices.contains(labelPicker.selection) {
            let picked = items[labelPicker.selection]
            Task { await toggleLabel(picked, on: threadKey) }
        } else if labelPickerShowsCreateQueryRow && labelPicker.selection == items.count {
            let trimmed = labelPicker.query.trimmingCharacters(in: .whitespacesAndNewlines)
            openLabelPickerCreate(prefill: trimmed)
        }
    }

    /// Validates and submits the inline create form inside the open Label Picker.
    func submitLabelPickerCreate() async {
        guard let threadKey = labelPickerKey, !labelPicker.saving else { return }
        do {
            let validated = try MailLabelSafety.validateLabelName(labelPicker.newName)
            labelPicker.saving = true
            labelPicker.createError = nil
            defer { labelPicker.saving = false }
            _ = try await createAndApplyLabel(name: validated, colorHex: labelPicker.newColorHex, on: threadKey)
            labelPicker.query = ""
            labelPicker.newName = ""
            labelPicker.selection = 0
            labelPicker.creating = false
        } catch {
            labelPicker.createError = error.localizedDescription
        }
    }

    /// Unified keyboard handler for the open Label Picker (owned in one place so `KeyMonitor` never conflicts with view handlers or double-submits).
    func handleLabelPicker(_ key: Key, typing: Bool) -> Bool {
        switch key {
        case .escape:
            if labelPicker.creating {
                cancelLabelPickerCreate()
            } else {
                closeLabelPicker()
            }
            return true
        case .up:
            guard !labelPicker.creating else { return !typing }
            moveLabelPickerSelection(by: -1)
            return true
        case .down:
            guard !labelPicker.creating else { return !typing }
            moveLabelPickerSelection(by: 1)
            return true
        case .returnKey:
            if labelPicker.creating {
                Task { await submitLabelPickerCreate() }
            } else {
                activateHighlightedLabelPickerRow()
            }
            return true
        case .l where !typing:
            closeLabelPicker()
            return true
        default:
            return !typing
        }
    }

    // MARK: Sidebar label filter & loading

    /// Toggles filtering the mail list by `key` ("<accountID>/<labelID>"). Clicking the active label clears the filter.
    func selectUserLabel(_ key: String?) {
        let next = (selectedLabelKey == key) ? nil : key
        if next != nil, filter == .scheduled || filter == .snoozed {
            filter = .all
        }
        selectedLabelKey = next
    }

    /// Clears the active user label filter.
    func clearUserLabelFilter() {
        selectedLabelKey = nil
    }

    /// Fetches cached + remote threads carrying `key` ("<accountID>/<labelID>") from the service. Read-only.
    func loadUserLabel(_ key: String, force: Bool = false) async {
        guard let resolved = resolveLabelKey(key) else { return }
        if !force, userLabelLoading.contains(key) { return }
        let generation = (userLabelGenerations[key] ?? 0) + 1
        userLabelGenerations[key] = generation
        userLabelLoading.insert(key)
        defer {
            if userLabelGenerations[key] == generation {
                userLabelLoading.remove(key)
            }
        }
        do {
            let rows = try await service.threads(withLabel: resolved.labelID, accountID: resolved.accountID, limit: Self.labelLimit)
            guard !Task.isCancelled, userLabelGenerations[key] == generation else { return }
            userLabelRows[key] = rows
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), userLabelGenerations[key] == generation else { return }
            showToast("Couldn't load label: \(error.localizedDescription)", duration: .seconds(4))
        }
    }

    /// Splits a `MailLabel.key` ("<accountID>/<labelID>") using known labels first so IDs containing "/" stay intact.
    func resolveLabelKey(_ key: String) -> (accountID: String, labelID: String)? {
        if let found = allUserLabels.first(where: { $0.key == key }) {
            return (found.accountID, found.id)
        }
        guard let slash = key.firstIndex(of: "/") else { return nil }
        let accountID = String(key[..<slash]).lowercased()
        let labelID = String(key[key.index(after: slash)...])
        guard !accountID.isEmpty, !labelID.isEmpty else { return nil }
        return (accountID, labelID)
    }

    /// Rows matching the currently selected user label (`selectedLabelKey`), merging remote fetches with local caches.
    func rowsForSelectedUserLabel(_ key: String) -> [InboxRow] {
        guard let resolved = resolveLabelKey(key) else { return [] }
        let acct = resolved.accountID
        let lid = resolved.labelID
        var byID: [String: InboxRow] = [:]

        // Start with remote/SQLite fetched rows for this label.
        for row in userLabelRows[key] ?? [] {
            let overlaid = withLink(row)
            if overlaid.account.id.lowercased() == acct, overlaid.thread.labelIDs.contains(lid), !hiddenKeys.contains(overlaid.id) {
                byID[overlaid.id] = overlaid
            }
        }
        // Merge in-memory inbox & archived rows so optimistic toggles show immediately (and newest state wins).
        let localCandidates = allGroups.navigable(bulkOpen: true) + archivedRows.map(withLink) + archivedMailRows.map(withLink)
        for row in localCandidates {
            guard !hiddenKeys.contains(row.id) else { continue }
            if row.account.id.lowercased() == acct, row.thread.labelIDs.contains(lid) {
                if let existing = byID[row.id] {
                    // Prefer the inbox copy when present so fresh brief/link/unread state is shown.
                    if snapshotRowsByID[row.id] != nil {
                        byID[row.id] = row
                    } else {
                        byID[row.id] = existing
                    }
                } else {
                    byID[row.id] = row
                }
            } else {
                // If an optimistic removal stripped the label, drop it from the filtered list immediately.
                byID.removeValue(forKey: row.id)
            }
        }
        return byID.values.sorted {
            if $0.thread.lastDate != $1.thread.lastDate { return $0.thread.lastDate > $1.thread.lastDate }
            return $0.id < $1.id
        }
    }

    // MARK: Apply / toggle / create / edit mutations (explicit user action only)

    /// Optimistically toggles `label` on `threadKey`, shows an Undo toast on success, and rolls back on failure.
    func toggleLabel(_ label: MailLabel, on threadKey: String) async {
        guard let current = row(threadKey) else { return }
        let isApplied = current.thread.labelIDs.contains(label.id)
        let add = isApplied ? [] : [label.id]
        let remove = isApplied ? [label.id] : []
        let ok = await performLabelMutation(threadKey: threadKey, add: add, remove: remove, labelForCache: label)
        guard ok else { return }
        if let old = labelToast { dropToast(old) }
        let message = isApplied ? "Removed \"\(label.name)\"" : "Added \"\(label.name)\""
        labelToast = showToast(message, action: Verb.undo, duration: undoTime) { [weak self] in
            Task {
                guard let self else { return }
                await self.performLabelMutation(
                    threadKey: threadKey,
                    add: isApplied ? [label.id] : [],
                    remove: isApplied ? [] : [label.id],
                    labelForCache: label
                )
            }
        }
    }

    /// Parameterized batch label mutation on one thread; enforces `MailLabelSafety`, updates optimistically, and surgically rolls back only its own delta on error.
    @discardableResult
    func applyLabels(to threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        guard let current = row(threadKey) else {
            throw MailError("That email is no longer available.")
        }
        let previousIDs = current.thread.labelIDs
        let previousSet = Set(previousIDs)
        let requestedAdd = Set(add.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let requestedRemove = Set(remove.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let effectiveAdded = requestedAdd.subtracting(requestedRemove).subtracting(previousSet)
        let effectiveRemoved = requestedRemove.intersection(previousSet)
        guard !effectiveAdded.isEmpty || !effectiveRemoved.isEmpty else { return previousIDs }

        let nextIDs = MailLabelSafety.normalizeUserLabelIDs(
            Array(previousSet.union(effectiveAdded).subtracting(effectiveRemoved))
        )
        if labelOverrideBases[threadKey] == nil {
            labelOverrideBases[threadKey] = rawRowForLabels(threadKey)?.thread.labelIDs ?? previousIDs
        }
        labelOverrides[threadKey] = nextIDs
        update(threadKey) { $0.thread.labelIDs = nextIDs }

        inFlightLabelCounts[threadKey, default: 0] += 1
        let seq = (labelMutationSeq[threadKey] ?? 0) + 1
        labelMutationSeq[threadKey] = seq
        defer {
            let remaining = (inFlightLabelCounts[threadKey] ?? 1) - 1
            if remaining > 0 {
                inFlightLabelCounts[threadKey] = remaining
            } else {
                inFlightLabelCounts.removeValue(forKey: threadKey)
            }
        }
        do {
            let finalIDs = try await service.modifyLabels(threadKey: threadKey, add: add, remove: remove)
            let box = dismissedSuggestionsBox
            if !effectiveAdded.isEmpty, var existing = box.dismissed[threadKey] {
                existing.subtract(effectiveAdded)
                box.dismissed[threadKey] = existing.isEmpty ? nil : existing
            }
            if !effectiveRemoved.isEmpty {
                box.dismissed[threadKey, default: []].formUnion(effectiveRemoved)
            }
            let remainingAfterThis = (inFlightLabelCounts[threadKey] ?? 1) - 1
            if remainingAfterThis == 0, labelMutationSeq[threadKey] == seq {
                labelOverrides[threadKey] = finalIDs
                update(threadKey) { $0.thread.labelIDs = finalIDs }
                return finalIDs
            }
            return labelOverrides[threadKey] ?? finalIDs
        } catch {
            // Surgical rollback: revert ONLY this mutation's added/removed IDs so concurrent toggles on other labels stay intact.
            let latestIDs = labelOverrides[threadKey] ?? row(threadKey)?.thread.labelIDs ?? previousIDs
            let revertedIDs = MailLabelSafety.normalizeUserLabelIDs(
                Array(Set(latestIDs).subtracting(effectiveAdded).union(effectiveRemoved))
            )
            let remainingAfterThis = (inFlightLabelCounts[threadKey] ?? 1) - 1
            let baseIDs = labelOverrideBases[threadKey] ?? rawRowForLabels(threadKey)?.thread.labelIDs
            if remainingAfterThis == 0, let baseIDs, revertedIDs == baseIDs {
                labelOverrides.removeValue(forKey: threadKey)
                labelOverrideBases.removeValue(forKey: threadKey)
            } else {
                labelOverrides[threadKey] = revertedIDs
            }
            update(threadKey) { $0.thread.labelIDs = revertedIDs }
            throw error
        }
    }

    @discardableResult
    private func performLabelMutation(threadKey: String, add: [String], remove: [String], labelForCache: MailLabel) async -> Bool {
        guard let beforeRow = row(threadKey) else { return false }
        do {
            let finalIDs = try await applyLabels(to: threadKey, add: add, remove: remove)
            let hasLabel = row(threadKey)?.thread.labelIDs.contains(labelForCache.id) ?? finalIDs.contains(labelForCache.id)
            syncUserLabelCache(label: labelForCache, threadKey: threadKey, row: beforeRow, hasLabel: hasLabel)
            return true
        } catch {
            showToast(error.localizedDescription, duration: .seconds(4))
            return false
        }
    }

    private func syncUserLabelCache(label: MailLabel, threadKey: String, row: InboxRow, hasLabel: Bool) {
        guard var cached = userLabelRows[label.key] else { return }
        if hasLabel {
            if let idx = cached.firstIndex(where: { $0.id == threadKey }) {
                cached[idx] = self.row(threadKey) ?? row
            } else if let updated = self.row(threadKey) {
                cached.insert(updated, at: 0)
            }
        } else {
            cached.removeAll { $0.id == threadKey }
        }
        userLabelRows[label.key] = cached
    }

    /// Creates a new user label (resolving the target account from `threadKey`, active account filter, or first account) and optionally applies it.
    @discardableResult
    func createAndApplyLabel(name: String, colorHex: String?, on threadKey: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let targetAccount = threadKey.flatMap(row)?.account.id
            ?? shownAccountFilter
            ?? accounts.first?.id
            ?? snapshot.rows.first?.account.id
        guard let accountID = targetAccount else {
            throw MailError("Connect a mail account before creating labels.")
        }
        let created = try await service.createLabel(accountID: accountID, name: cleanName, colorHex: MailLabel.normalizedHex(colorHex))
        optimisticLabels[created.key] = created
        if let threadKey {
            await toggleLabel(created, on: threadKey)
        } else {
            showToast("Created label \"\(created.name)\"")
        }
        return created
    }

    /// Applies an AI-suggested label in 1 click (optimistic apply with Undo toast and rollback on error).
    func acceptSuggestedLabel(_ label: MailLabel, on threadKey: String) async {
        guard let current = row(threadKey), !current.thread.labelIDs.contains(label.id) else { return }
        let box = dismissedSuggestionsBox
        let wasDismissed = box.dismissed[threadKey]?.contains(label.id) ?? false
        if wasDismissed, var set = box.dismissed[threadKey] {
            set.remove(label.id)
            box.dismissed[threadKey] = set.isEmpty ? nil : set
        }
        await toggleLabel(label, on: threadKey)
        if wasDismissed, row(threadKey)?.thread.labelIDs.contains(label.id) != true {
            box.dismissed[threadKey, default: []].insert(label.id)
        }
    }

    /// Optimistically hides a suggested label chip on `threadKey`, persists the dismissal, and rolls back on failure.
    func dismissSuggestedLabel(_ label: MailLabel, on threadKey: String) async {
        if MailLabelSafety.isForbiddenSafetyLabel(label.id) {
            showToast("Woozy Mail never modifies Trash, Spam, or Drafts via labels.", duration: .seconds(4))
            return
        }
        if MailLabelSafety.isSystemLabelID(label.id) {
            showToast("System label '\(label.id)' cannot be dismissed here.", duration: .seconds(4))
            return
        }
        let box = dismissedSuggestionsBox
        let wasAlreadyDismissed = box.dismissed[threadKey]?.contains(label.id) ?? false
        box.dismissed[threadKey, default: []].insert(label.id)
        let flightKey = "\(threadKey)#\(label.id)"
        box.inFlight.insert(flightKey)
        defer { box.inFlight.remove(flightKey) }
        do {
            try await service.dismissSuggestedLabel(threadKey: threadKey, labelID: label.id)
        } catch {
            if !wasAlreadyDismissed, var set = box.dismissed[threadKey] {
                set.remove(label.id)
                box.dismissed[threadKey] = set.isEmpty ? nil : set
            }
            showToast(error.localizedDescription, duration: .seconds(4))
        }
    }

    /// Updates opt-in AI auto-apply and optional matching rule for `label` (explicit user action only).
    @discardableResult
    func setLabelAIRule(_ label: MailLabel, autoApply: Bool, aiRule: String?) async throws -> MailLabel {
        if MailLabelSafety.isForbiddenSafetyLabel(label.id) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: label.id
            )
        }
        if MailLabelSafety.isSystemLabelID(label.id) {
            throw MailError("System label '\(label.id)' cannot use AI label rules.")
        }
        let cleanRule = MailLabelAI.validateRule(aiRule)
        let updated = try await service.setLabelAIRule(
            accountID: label.accountID,
            labelID: label.id,
            autoApply: autoApply,
            aiRule: cleanRule
        )
        optimisticLabels[updated.key] = updated
        showToast("Updated label \"\(updated.name)\"")
        return updated
    }

    /// Renames and/or recolors an existing user label.
    @discardableResult
    func updateLabel(_ label: MailLabel, name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let updated = try await service.updateLabel(
            accountID: label.accountID,
            labelID: label.id,
            name: cleanName,
            colorHex: MailLabel.normalizedHex(colorHex)
        )
        if updated.key != label.key {
            optimisticLabels.removeValue(forKey: label.key)
        }
        optimisticLabels[updated.key] = updated
        showToast("Updated label \"\(updated.name)\"")
        return updated
    }

    /// Reconciles optimistic label state when a newer `InboxSnapshot` arrives.
    func reconcileLabels(with next: InboxSnapshot) {
        if !labelOverrides.isEmpty {
            let filtered = labelOverrides.filter { key, ids in
                if inFlightLabelCounts[key] != nil { return true }
                if let row = rawRowForLabels(key) { return row.thread.labelIDs != ids }
                return false
            }
            if filtered != labelOverrides {
                labelOverrides = filtered
                labelOverrideBases = labelOverrideBases.filter { filtered[$0.key] != nil }
            }
        }
        if !optimisticLabels.isEmpty {
            let byKey = Dictionary(next.labels.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
            let remaining = optimisticLabels.filter { key, label in byKey[key] != label }
            if remaining != optimisticLabels { optimisticLabels = remaining }
        }
        let box = dismissedSuggestionsBox
        if !box.dismissed.isEmpty {
            var nextDismissed: [String: Set<String>] = [:]
            for (threadKey, ids) in box.dismissed {
                let rawSuggestions = Set(rawRowForLabels(threadKey)?.brief?.suggestedLabels?.map(\.labelID) ?? [])
                let keep = ids.filter { id in
                    box.inFlight.contains("\(threadKey)#\(id)") || rawSuggestions.contains(id)
                }
                if !keep.isEmpty {
                    nextDismissed[threadKey] = keep
                }
            }
            if nextDismissed != box.dismissed {
                box.dismissed = nextDismissed
            }
        }
    }
}
