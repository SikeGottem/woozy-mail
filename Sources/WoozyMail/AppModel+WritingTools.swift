// AppModel actions for Share Free Times, Reply Snippets, Calendar Sets and the Second Time Zone ruler.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    /// Connects the on-disk snippet and calendar-set stores for the live app (nil in demo and tests).
    func useWritingStores(snippets: SnippetStore?, calendarSets: CalendarSetStore?) {
        self.snippets = SnippetBook(store: snippets)
        self.calendarSets = CalendarSetBook(store: calendarSets)
    }

    // MARK: - Share Free Times

    /// True when the user is currently writing a reply or a new email, so free times and snippets insert straight into it.
    var isWritingMessage: Bool {
        compose.isOpen || pane == .draft
    }

    /// Inserts formatted free times into the open reply/compose box, or copies them to the clipboard when not writing.
    /// Never sends anything; if the calendar hasn't loaded those days, states so plainly instead of claiming you're free.
    @discardableResult
    func shareFreeTimes(_ range: FreeTimes.RangeChoice, forceCopy: Bool = false) -> Bool {
        // Ensure calendar is started if the user asks for free times from Mail before ever visiting Calendar.
        if calendar.fetchedAt == nil { _ = calendar.start() }
        switch calendar.freeTimes(range: range) {
        case .notLoaded:
            showToast("Your calendar hasn't loaded those days yet. Open Calendar or refresh first.", duration: .seconds(4))
            return false
        case .noneOpen:
            showToast("No open slots in \(range.shortTitle).", duration: .seconds(3))
            return false
        case .ready(let text):
            if !forceCopy && isWritingMessage {
                insertIntoWriting(text)
                showToast("Added free times for \(range.shortTitle).")
            } else {
                copyToClipboard(text)
                showToast("Copied free times for \(range.shortTitle).")
            }
            return true
        }
    }

    // MARK: - Reply Snippets

    /// Inserts a saved snippet into the open reply/compose box, or copies it to the clipboard when not writing.
    @discardableResult
    func useSnippet(_ id: String, forceCopy: Bool = false) -> Bool {
        guard let item = snippets.item(id: id) else { return false }
        if !forceCopy && isWritingMessage {
            insertIntoWriting(item.body)
            showToast("Inserted “\(item.name)”.")
        } else {
            copyToClipboard(item.body)
            showToast("Copied “\(item.name)”.")
        }
        return true
    }

    /// Saves the currently typed reply or compose text (minus signature) as a new snippet.
    @discardableResult
    func saveCurrentWritingAsSnippet(name: String, shortcut: String = "") -> ReplySnippet? {
        let raw: String
        if compose.isOpen {
            raw = SignatureText.split(compose.body).words
        } else if pane == .draft {
            raw = SignatureText.split(draft.text).words
        } else {
            return nil
        }
        guard let saved = snippets.add(name: name, shortcut: shortcut, body: raw) else { return nil }
        showToast("Saved snippet “\(saved.name)”.")
        return saved
    }

    /// Expands a trailing `;shortcut ` inside the active reply text when typed.
    func checkReplySnippetExpansion(_ text: String) {
        guard !draft.writing, !draft.sending,
              let hit = snippets.expandTrailingShortcut(in: text),
              hit.updated != draft.text
        else { return }
        draft.text = hit.updated
    }

    /// Expands a trailing `;shortcut ` inside the active compose body when typed.
    func checkComposeSnippetExpansion(_ text: String) {
        guard !compose.writing, !compose.sending,
              let hit = snippets.expandTrailingShortcut(in: text),
              hit.updated != compose.body
        else { return }
        compose.body = hit.updated
    }

    /// Inserts `text` cleanly into either the open compose pane or open reply pane, preserving any email signature below.
    func insertIntoWriting(_ text: String) {
        if compose.isOpen {
            if compose.writing { compose.stopWriting() }
            let sig = compose.accountID.isEmpty ? nil : compose.signature(compose.accountID)
            compose.body = SnippetBook.insert(text, into: compose.body, signature: sig)
        } else if pane == .draft {
            if draft.writing { stopDrafting() }
            let sig = openRow.flatMap { signature($0.account.id) }
            draft.text = SnippetBook.insert(text, into: draft.text, signature: sig)
        }
    }

    // MARK: - Calendar Sets

    /// Applies a saved calendar focus set with Undo back to the previous visibility.
    func applyCalendarSet(_ id: String) {
        guard let set = calendarSets.set(id: id) else { return }
        let before = calendar.hidden
        let next = CalendarSetBook.hiddenIDs(for: set, among: calendar.calendars)
        calendar.applyHidden(next)
        if before != next {
            showToast("Showing \(set.name) calendars.", action: Verb.undo) { [weak self] in
                self?.calendar.applyHidden(before)
            }
        }
    }

    /// Shows every calendar, with Undo back to the previous visibility.
    func showAllCalendarsWithUndo() {
        let before = calendar.hidden
        guard !before.isEmpty else { return }
        calendar.showAllCalendars()
        showToast("Showing all calendars.", action: Verb.undo) { [weak self] in
            self?.calendar.applyHidden(before)
        }
    }

    /// Saves the currently visible calendars as a named Calendar Set.
    @discardableResult
    func saveCurrentCalendarSet(name: String) -> CalendarSet? {
        let visibleIDs = calendar.calendars.map(\.id).filter { !calendar.hidden.contains($0) }
        guard let saved = calendarSets.save(name: name, shownIDs: visibleIDs) else { return nil }
        showToast("Saved calendar set “\(saved.name)”.")
        return saved
    }

    // MARK: - Second Time Zone

    func setSecondTimeZone(_ zone: SecondTimeZone) {
        preferences.secondTimeZone = zone
        switch zone {
        case .off: showToast("Second time zone hidden.")
        case .zone: showToast("Showing \(zone.title) beside your calendar.")
        }
    }

    private func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
