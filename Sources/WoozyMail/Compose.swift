// Writing a new email or forwarding one: who it goes to (with people from past mail offered as you type, Cc and Bcc), the subject, the sentence the AI drafts from, the words, files picked or dropped, and the one Send that sends it.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore

/// The new-email pane's state. What is typed is kept when the pane is closed, and cleared only once the email has been sent.
@MainActor
@Observable
final class ComposeModel {
    enum Field: Hashable { case to, cc, bcc }
    /// Settings' choices: the app's one store, handed in by AppModel (a store of its own, kept nowhere, when made alone). Read a
    /// preference where it is acted on; never copy it at init. See Preferences.swift for the rule.
    @ObservationIgnored var preferences = Preferences()


    /// An account's signature by its address (see Signatures.swift). None until the app hands one in.
    @ObservationIgnored var signature: (String) -> String? = { _ in nil }
    /// Whose sign-off the model's own name block is told apart from. The sample person until the app hands in the real one.
    @ObservationIgnored var profile: () -> VoiceProfile = { VoiceProfile.current }

    private(set) var isOpen = false
    /// The account the email goes from. Picking another swaps the signature under the words, if it is still the one put there.
    var accountID = "" {
        didSet {
            guard accountID != oldValue else { return }
            body = SignatureText.swap(body, from: oldValue.isEmpty ? nil : signature(oldValue), to: accountID.isEmpty ? nil : signature(accountID))
        }
    }
    var to = ""
    var cc = ""
    var showsCc = false
    var bcc = ""
    var showsBcc = false
    /// Files going with it: picked or dropped from this Mac, or carried over from a forwarded email.
    var files: [ComposeFile] = []
    /// Send was clicked on words that mention a file while none is attached: the pane asks before sending.
    var missingAttachment = false
    /// True while the files of a forwarded email are being fetched for Send or Send later.
    private(set) var gettingFiles = false
    /// True while Send later is in-flight for this compose email, blocking concurrent Send or Discard.
    private(set) var scheduling = false
    /// Set by Send anyway for the one send it starts.
    private var skipAttachmentCheck = false
    /// True while the email being written is a forward.
    private(set) var isForward = false
    /// Bumped by each Forward, so the pane puts the caret in To.
    private(set) var forwardTick = 0
    var subject = ""
    var body = ""
    /// "Say what it should say": the line the AI writes the body from.
    var line = ""
    /// The line the body was last drafted from, so Draft it steps back until the line says something new.
    private(set) var draftedLine: String?
    /// True while the line still says what the body was drafted from.
    var lineIsDrafted: Bool { draftedLine != nil && draftedLine == line.trimmingCharacters(in: .whitespacesAndNewlines) }
    private(set) var writing = false
    @ObservationIgnored private var cancelWriteWork: (() -> Void)?
    private(set) var sending = false
    var error: String?
    private(set) var accounts: [MailAccount] = []
    private(set) var contacts: [MailAddress] = [] {
        didSet {
            var map: [String: MailAddress] = Dictionary(minimumCapacity: contacts.count)
            for contact in contacts {
                let key = contact.email.lowercased()
                if map[key] == nil { map[key] = contact }
            }
            contactsByEmail = map
        }
    }
    @ObservationIgnored private(set) var contactsByEmail: [String: MailAddress] = [:]
    @ObservationIgnored private var contactsLoadedAt: Date?
    /// The field whose suggestions are showing.
    var suggesting: Field?

    private let service: MailService
    /// Shows a toast through the app's toasts.
    var toast: (String) -> Void = { _ in }
    /// Shows a toast with a button, and returns its id so it can be taken down early.
    var actionToast: (String, String, Duration, Bool, @escaping () -> Void) -> Int = { _, _, _, _, _ in 0 }
    var dropToast: (Int) -> Void = { _ in }
    /// How long Send holds an email so Undo can take it back. Zero sends at once (tests); the live app sets 8 seconds.
    var sendHold: Duration = .zero
    /// True while this Mac is offline: Send keeps the email instead of failing.
    var isOffline: () -> Bool = { false }
    /// The email waiting out its hold, its fields as they were for Undo, and its toast.
    private(set) var heldFields: SavedDrafts.NewEmail?
    @ObservationIgnored private var held: (id: Int, email: OutgoingEmail, task: Task<Void, Never>, toast: Int)?
    @ObservationIgnored private var holdCounter = 0
    var isHolding: Bool { held != nil }
    /// The account of the email waiting out its hold, so Mail Accounts doesn't remove that account under it.
    var heldAccountID: String? { held?.email.accountID }
    /// Where the account last sent from is remembered, so a new email starts from it. Nil (tests, pictures) remembers nothing.
    var lastAccountDefaults: UserDefaults?
    static let lastAccountKey = "compose.lastAccount"
    /// Emails set aside because the pane was busy with another: a held one that failed, or the one being written when Undo
    /// brought a sent one back. Nothing here is thrown away: the newest comes back when the pane next empties.
    var setAside: [SavedDrafts.NewEmail] = []
    /// The newest email set aside, kept for the drafts file.
    var failedFields: SavedDrafts.NewEmail? { setAside.last }
    /// The pane's fields as they are now.
    var fieldsNow: SavedDrafts.NewEmail {
        SavedDrafts.NewEmail(accountID: accountID, to: to, cc: cc, bcc: bcc, showsCc: showsCc, showsBcc: showsBcc,
                             subject: subject, body: body, line: line, files: files)
    }
    /// Told about each email once it has gone, so the Sent list can show it at once.
    var sent: (OutgoingEmail) -> Void = { _ in }
    private var generation = 0

    init(service: MailService) { self.service = service }

    /// Opens the pane. Anything typed earlier and not sent is still there.
    func open() {
        isOpen = true
        error = nil
        Task {
            accountsChanged(await service.accounts())
            signIfBare()
            // Avoid refetching all contacts on every open if loaded recently.
            if contacts.isEmpty || contactsLoadedAt.map({ Date().timeIntervalSince($0) > 60 }) != false {
                contacts = await service.contacts()
                contactsLoadedAt = Date()
            }
        }
    }

    func beginScheduling(fetchingFiles: Bool) {
        scheduling = true
        if fetchingFiles { gettingFiles = true }
    }

    func endScheduling() {
        scheduling = false
        gettingFiles = false
    }

    /// The accounts a new email can go from changed (or were first read). One already picked stays; otherwise the one Settings'
    /// "New emails are sent from" names, else the one last sent from, else the first Gmail, else the first account. An email
    /// already being written whose account has gone is never moved to another account by itself: it is left with none, the From
    /// row shows, and Send waits for a pick.
    func accountsChanged(_ found: [MailAccount]) {
        accounts = found
        guard !found.contains(where: { $0.id == accountID }) else { return }
        if !accountID.isEmpty && !isEmpty {
            accountID = ""
            return
        }
        accountID = Self.startingAccount(found, picked: preferences.newMailFrom.id, last: lastAccountDefaults?.string(forKey: Self.lastAccountKey)) ?? ""
    }

    /// Settings' "New emails are sent from" changed: a new email not yet begun starts from the account now picked.
    func preferredAccountChanged() {
        guard !isOpen || isEmpty, let picked = preferences.newMailFrom.id, accounts.contains(where: { $0.id == picked }) else { return }
        accountID = picked
    }

    /// The account a new email starts from: the one picked in Settings while it is still connected, else the last sent from,
    /// else the first Gmail, else the first.
    static func startingAccount(_ found: [MailAccount], picked: String?, last: String?) -> String? {
        (found.first { $0.id == picked } ?? found.first { $0.id == last } ?? found.first { $0.kind == .gmail } ?? found.first)?.id
    }

    /// A new email with nothing in it opens with its account's signature under the blank, there to see and edit.
    func signIfBare() {
        guard isOpen, !isForward, !accountID.isEmpty, body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        body = SignatureText.attach("", signature: signature(accountID))
    }

    /// True when there is something written besides the signature.
    var hasWords: Bool { SignatureText.hasWords(body, signature: accountID.isEmpty ? nil : signature(accountID)) }

    /// Closes the pane and keeps what was typed.
    func close() {
        guard !sending && !scheduling else { return }
        isOpen = false
        suggesting = nil
    }

    var isEmpty: Bool { [to, cc, bcc, subject, line].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } && !hasWords && files.isEmpty }

    /// Forward: the pane opens with "Fwd:" on the subject, the forwarded text under a blank line for the user's own words, the
    /// original's files as chips and nobody in To yet.
    func startForward(threadKey: String, thread: MailThread, message: MailMessage) {
        cancelWriteWork?()
        cancelWriteWork = nil
        generation += 1
        to = ""; cc = ""; bcc = ""; showsCc = false; showsBcc = false; line = ""; draftedLine = nil; error = nil; writing = false; missingAttachment = false
        subject = ForwardText.subject(message.subject.isEmpty ? thread.subject : message.subject)
        files = message.attachments.map { ComposeFile(forwarding: $0, from: threadKey) }
        // A forward goes from the account the email came to, and carries its signature above the forwarded block.
        if !thread.accountID.isEmpty { accountID = thread.accountID }
        body = SignatureText.attachToForward(ForwardText.make(message: message), signature: accountID.isEmpty ? nil : signature(accountID))
        isForward = true
        forwardTick += 1
        open()
    }

    /// A new email already filled in (an unsubscribe address from a List-Unsubscribe mailto:). Nothing is sent: the user reads it and presses Send.
    func startPrefilled(accountID: String, to: String, subject: String, body: String) {
        cancelWriteWork?()
        cancelWriteWork = nil
        generation += 1
        cc = ""; bcc = ""; showsCc = false; showsBcc = false; line = ""; draftedLine = nil; error = nil; writing = false; missingAttachment = false
        self.to = to; self.subject = subject; self.body = body
        files = []
        isForward = false
        if !accountID.isEmpty { self.accountID = accountID }
        open()
    }

    // MARK: Files

    func addFiles(_ urls: [URL]) {
        for url in urls where !files.contains(where: { $0.localURL == url }) {
            if let file = ComposeFile(local: url) { files.append(file) }
        }
        if !files.isEmpty { missingAttachment = false }
    }

    func removeFile(_ id: String) { files.removeAll { $0.id == id } }

    var totalSize: Int { ComposeFile.total(files) }

    /// Throws the unsent email away.
    func discard(popSetAside: Bool = true) {
        guard !sending && !scheduling else { return }
        cancelWriteWork?()
        cancelWriteWork = nil
        generation += 1
        to = ""; cc = ""; bcc = ""; subject = ""; body = ""; line = ""; draftedLine = nil; showsCc = false; showsBcc = false; error = nil; writing = false
        files = []; missingAttachment = false; isForward = false
        isOpen = false
        // The pane is empty now, so an email set aside earlier takes its place, closed. New email opens it.
        if popSetAside, let back = setAside.popLast() { restore(back) }
    }

    // MARK: Recipients

    func text(of field: Field) -> String {
        switch field {
        case .to: to
        case .cc: cc
        case .bcc: bcc
        }
    }

    private func set(_ text: String, for field: Field) {
        switch field {
        case .to: to = text
        case .cc: cc = text
        case .bcc: bcc = text
        }
    }

    /// The part being typed: whatever follows the last comma.
    private func typing(in field: Field) -> String {
        (text(of: field).split(separator: ",", omittingEmptySubsequences: false).last.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// People from past mail whose name or address matches what is being typed, at most five, leaving out anyone already in.
    func suggestions(for field: Field) -> [MailAddress] {
        let query = typing(in: field).lowercased()
        guard query.count >= 2 else { return [] }
        let already = Set((Recipients.read(to).valid + Recipients.read(cc).valid + Recipients.read(bcc).valid).map { $0.lowercased() })
        return Array(contacts.filter { contact in
            let email = contact.email.lowercased()
            guard !already.contains(email) else { return false }
            return email.hasPrefix(query) || (contact.name ?? "").lowercased().split(separator: " ").contains { $0.hasPrefix(query) }
        }.prefix(5))
    }

    /// Addresses in To that nobody has written to or heard from before: they get the note "New address", so a typo shows.
    var newAddresses: [String] {
        guard !contacts.isEmpty else { return [] }
        return Recipients.read(to).valid.filter { contactsByEmail[$0.lowercased()] == nil }
    }

    func contact(forEmail email: String) -> MailAddress? {
        _ = contacts
        return contactsByEmail[email.lowercased()]
    }

    /// Puts a suggested person in place of what was being typed, ready for the next one.
    func pick(_ contact: MailAddress, for field: Field) {
        var parts = text(of: field).split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if !parts.isEmpty { parts.removeLast() }
        parts.append(contact.email)
        set(parts.filter { !$0.isEmpty }.joined(separator: ", ") + ", ", for: field)
    }

    /// Return in To or Cc takes the first suggestion. False when there was none.
    func pickFirst(for field: Field) -> Bool {
        guard let first = suggestions(for: field).first else { return false }
        pick(first, for: field)
        return true
    }

    /// What stops Send, in words, or nil when the email can go.
    var blocker: String? {
        let toRead = Recipients.read(to), ccRead = Recipients.read(cc), bccRead = Recipients.read(bcc)
        if let bad = (toRead.invalid + ccRead.invalid + bccRead.invalid).first { return "“\(bad.prefix(60))” isn't an email address." }
        if toRead.valid.isEmpty { return "Add who it is going to." }
        if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give it a subject." }
        if !hasWords { return "Write something first." }
        if accountID.isEmpty { return "No account to send from." }
        if totalSize > ComposeFile.refuseBytes { return "\(ComposeFile.limitWords)." }
        return nil
    }

    var canSend: Bool { isOpen && !sending && !scheduling && !writing && blocker == nil }

    // MARK: Write and send

    /// Write: the AI writes the body from the line. It never sends, and it never replaces words the user already typed
    /// without being asked twice: the body is only filled when empty or when it was the AI's own last draft.
    func write() async {
        let direction = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOpen, !direction.isEmpty, !sending, !writing else { return }
        cancelWriteWork?()
        cancelWriteWork = nil
        generation += 1
        let current = generation
        writing = true
        error = nil
        defer {
            if generation == current {
                writing = false
                cancelWriteWork = nil
            }
        }
        let recipients = Recipients.read(to).valid
        let subject = self.subject
        let service = self.service
        let work = Task { try await service.composeDraft(to: recipients, subject: subject, direction: direction) }
        cancelWriteWork = { work.cancel() }
        do {
            let text = try await work.value
            guard generation == current, isOpen else { return }
            let drafted = SignatureText.finish(text, signature: accountID.isEmpty ? nil : signature(accountID), profile: profile())
            // Preserve any forwarded message block when drafting a cover note for a forward.
            if let markerRange = body.range(of: ForwardText.marker) {
                let forwardedBlock = String(body[markerRange.lowerBound...])
                body = drafted.trimmingCharacters(in: .newlines) + "\n\n" + forwardedBlock
            } else {
                body = drafted
            }
            draftedLine = direction
        } catch {
            guard generation == current else { return }
            if error is CancellationError { return }
            self.error = "Couldn't write this: \(error.localizedDescription) You can still type it yourself."
        }
    }

    /// Stop beside "Drafting…", or typing in the box while a draft is on its way: the draft is called off and the words stay.
    func stopWriting() {
        guard writing else { return }
        cancelWriteWork?()
        cancelWriteWork = nil
        generation += 1
        writing = false
    }

    /// Send, from the button or Command-Return. The only place a new email is sent.
    /// Send anyway, from the line that says no file is attached.
    func sendAnyway() async {
        skipAttachmentCheck = true
        await send()
    }

    /// Words that mention a file with none attached stop it once, with a line asking. Files carried over from a forwarded email
    /// are fetched here, on the click, and go with it.
    func send() async {
        let anyway = skipAttachmentCheck
        skipAttachmentCheck = false
        guard canSend else {
            if isOpen, !sending, !writing { error = blocker }
            return
        }
        if !anyway, files.isEmpty, AttachmentCheck.mentions(body) {
            missingAttachment = true
            return
        }
        missingAttachment = false
        sending = true
        error = nil
        var paths: [URL] = []
        gettingFiles = files.contains { $0.localURL == nil }
        for file in files {
            switch file.source {
            case .local(let url): paths.append(url)
            case .forwarded(let key, let attachment):
                do {
                    paths.append(try await service.attachment(threadKey: key, messageID: attachment.messageID, attachmentID: attachment.id, name: attachment.name))
                } catch {
                    sending = false
                    gettingFiles = false
                    self.error = "Not sent: couldn't get \(file.name) from the email being forwarded. Remove it or try again."
                    return
                }
            }
        }
        gettingFiles = false
        let email = OutgoingEmail(accountID: accountID, to: Recipients.read(to).valid, cc: Recipients.read(cc).valid, bcc: Recipients.read(bcc).valid,
                                  subject: subject.trimmingCharacters(in: .whitespacesAndNewlines), body: body.trimmingCharacters(in: .whitespacesAndNewlines),
                                  attachments: paths)
        if isOffline() {
            sending = false
            error = "You are offline. Your email is kept."
            return
        }
        guard sendHold != .zero else {
            await deliver(email, held: nil)
            return
        }
        // One email waits at a time: one already waiting goes now, before this one takes its place.
        var flushAddedSetAside = false
        if held != nil {
            let fields = SavedDrafts.NewEmail(accountID: accountID, to: to, cc: cc, bcc: bcc, showsCc: showsCc, showsBcc: showsBcc,
                                              subject: subject, body: body, line: line, files: files)
            let beforeSetAside = setAside.count
            await flushHeld()
            flushAddedSetAside = setAside.count > beforeSetAside
            restore(fields)
        }
        hold(email, popSetAside: !flushAddedSetAside)
    }

    /// Sends the email to the provider: the one call that sends a new email, reached only from Send (at once, or when its hold
    /// ends, or when the app quits during the hold).
    private func deliver(_ email: OutgoingEmail, held fields: SavedDrafts.NewEmail?) async {
        let id = UUID()
        let task = Task { @MainActor in
            defer { self.inFlightDeliveryTasks[id] = nil }
            await self.performDeliver(email, held: fields)
        }
        inFlightDeliveryTasks[id] = task
        await task.value
    }

    private func performDeliver(_ email: OutgoingEmail, held fields: SavedDrafts.NewEmail?) async {
        do {
            try await service.sendNew(email)
            if fields == nil { sending = false }
            lastAccountDefaults?.set(email.accountID, forKey: Self.lastAccountKey)
            sent(email)
            let first = email.to.first ?? ""
            toast(email.to.count == 1 ? "Sent to \(first)" : "Sent to \(first) and \(email.to.count - 1) more")
            if fields == nil { discard() }
        } catch {
            if fields == nil { sending = false }
            // No clear answer is not "Not sent": the email may have gone, and the words say to look before sending it again.
            let failure = SendFailure.from(error)
            let reason: String
            if case .unknown(let why) = failure { reason = AppModel.maySentWords + " (\(why))" } else { reason = "Not sent: \(failure.localizedDescription)" }
            if let fields {
                // Nothing is lost: the email comes back as it was, with the reason. Another one being written is never overwritten,
                // so the failed one is set aside: the toast's Open brings it back, and so does emptying the pane.
                if isEmpty {
                    restore(fields)
                    open()
                } else {
                    _ = actionToast(reason, "Open", .seconds(10), false) { [weak self] in
                        guard let self else { return }
                        if self.setAside.contains(fields) {
                            if !self.isEmpty { self.toast("Send or discard the email you're writing first.") ; return }
                            self.setAside.removeAll { $0 == fields }
                            self.restore(fields)
                        }
                        self.open()
                        self.error = reason
                    }
                    setAside.append(fields)
                    return
                }
            }
            self.error = reason
        }
    }

    /// Closes the pane and holds the email for `sendHold`, with Undo. The send itself still comes only from this Send. The timer
    /// and the Undo act only on their own email, by id.
    private func hold(_ email: OutgoingEmail, popSetAside: Bool = true) {
        let fields = SavedDrafts.NewEmail(accountID: accountID, to: to, cc: cc, bcc: bcc, showsCc: showsCc, showsBcc: showsBcc,
                                          subject: subject, body: body, line: line, files: files)
        sending = false
        discard(popSetAside: popSetAside)
        heldFields = fields
        holdCounter += 1
        let id = holdCounter
        let wait = sendHold
        let task = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.held?.id == id else { return }
            await self.flushHeld()
        }
        let first = email.to.first ?? ""
        let words = email.to.count == 1 ? "Sending to \(first)" : "Sending to \(first) and \(email.to.count - 1) more"
        let toast = actionToast(words, "Undo", wait, true) { [weak self] in self?.undoHeld(id) }
        held = (id, email, task, toast)
    }

    /// Undo on "Sending to…": nothing goes, and the pane opens again just as it was.
    func undoHeld(_ id: Int? = nil) {
        guard let current = held, id == nil || current.id == id, let fields = heldFields else { return }
        current.task.cancel()
        dropToast(current.toast)
        held = nil
        heldFields = nil
        // Another email is being written. It is set aside, not thrown away: it comes back when this one is sent or discarded.
        if !isEmpty {
            let current = fieldsNow
            generation += 1
            error = nil; writing = false; missingAttachment = false; isForward = false; draftedLine = nil
            setAside.append(current)
            toast("The email you were writing is set aside. It comes back when this one is sent or discarded.")
        }
        restore(fields)
        open()
    }

    /// Sends a held email now: its time is up, or the app is quitting or sleeping. Its fields stay kept (for the drafts file)
    /// until the provider has it. Also awaits any delivery already in flight.
    func flushHeld() async {
        if let current = held {
            current.task.cancel()
            dropToast(current.toast)
            let fields = heldFields
            held = nil
            delivering = fields
            heldFields = nil
            // In a task of its own: the cancel above can land on the task that is running this, and a send must not be called off by it.
            await Task { await deliver(current.email, held: fields) }.value
            delivering = nil
        }
        while !inFlightDeliveryTasks.isEmpty {
            let active = Array(inFlightDeliveryTasks.values)
            for task in active { await task.value }
        }
    }

    /// A held email on its way to the provider, kept for the drafts file until it has gone.
    private(set) var delivering: SavedDrafts.NewEmail?
    /// Active `sendNew` deliveries so quit waits cleanly for in-flight sends up to `flushCap`.
    @ObservationIgnored private var inFlightDeliveryTasks: [UUID: Task<Void, Never>] = [:]
}

/// The new-email pane on the white sheet, in the same column as an open email: its title and the close circle, then From,
/// To and Subject as form rows, the sentence the AI drafts from ("Email Maren, saying ____"), the box, and Send at the bottom
/// left, as the reply has them.
struct ComposeView: View {
    @Bindable var model: AppModel
    var compact = false
    var gutter: CGFloat = Edge.gutter
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Focus?
    @State private var hoveredSuggestion: String?

    private enum Focus: Hashable { case to, cc, bcc, subject, body, line }

    /// The form rows' label column.
    private static let labelWidth: CGFloat = 60

    private var compose: ComposeModel { model.compose }

    var body: some View {
        @Bindable var compose = model.compose
        VStack(spacing: 0) {
            toolbar
                .frame(maxWidth: ReadingPane.column)
                .padding(.horizontal, gutter)
                .padding(.top, Space.l)
                .padding(.bottom, Space.m)
                .frame(maxWidth: .infinity)
            if isSnapshot {
                fields.frame(maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) { fields }
            }
        }
        .onAppear { if compose.to.isEmpty { focus = .to } else if compose.subject.isEmpty { focus = .subject } else { focus = .body } }
        // A draft arriving puts the cursor in it, as in the reply.
        .onChange(of: compose.body) { _, _ in if compose.writing { compose.stopWriting() } }
        .onChange(of: compose.writing) { was, now in if was && !now && !compose.body.isEmpty { focus = .body } }
        // A forward opens on an already open pane: To is the place to start.
        .onChange(of: compose.forwardTick) { _, _ in focus = .to }
        .onChange(of: focus) { was, now in
            switch now {
            case .to: compose.suggesting = .to
            case .cc: compose.suggesting = .cc
            case .bcc: compose.suggesting = .bcc
            default: compose.suggesting = nil
            }
            // The ", " left for the next address goes once the field is left.
            switch was {
            case .to: compose.to = Self.tidy(compose.to)
            case .cc: compose.cc = Self.tidy(compose.cc)
            case .bcc: compose.bcc = Self.tidy(compose.bcc)
            default: break
            }
        }
        // Files dropped anywhere on the pane go with the email. Not in a still: ImageRenderer can't draw a drop target.
        .modifier(FileDropTarget(on: !isSnapshot) { compose.addFiles($0) })
    }

    /// Addresses without the comma and space left after the last one.
    static func tidy(_ addresses: String) -> String {
        var text = addresses
        while let last = text.last, last == "," || last == " " { text.removeLast() }
        return text
    }

    /// The title on the toolbar's line, with the close circle at its end (the way back, in a narrow window). Send is at the
    /// bottom, after the words, as in the reply.
    private var toolbar: some View {
        GlassEffectContainer(spacing: Space.m) {
            HStack(spacing: Space.m) {
                if compact {
                    GlassIconButton(icon: "chevron.left", label: "Back to inbox", help: "Back, Esc. What you typed is kept.") { compose.close() }
                }
                Text(compose.isForward ? "Forward" : Verb.newEmail).type(.title, .bold).foregroundStyle(ink.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.s)
                if !compact {
                    GlassIconButton(icon: "xmark", label: Verb.close, help: "Close, Esc. What you typed is kept.") { compose.close() }
                }
            }
            .frame(height: Height.regular)
        }
    }

    private var fields: some View {
        @Bindable var compose = model.compose
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.m) {
                // Also with one account left, when the email's own account has gone and nothing was picked in its place.
                if compose.accounts.count > 1 || (compose.accountID.isEmpty && !compose.accounts.isEmpty) {
                    row("From") {
                        let current = compose.accounts.first { $0.id == compose.accountID }
                        // Words on the field's hairline, like the other rows: the account is picked, not typed.
                        MenuWord(title: current.map { "\($0.label), \($0.email)" } ?? "Pick an account", style: .body, dot: current.map(ink.accountDot),
                                 label: "From") {
                            ForEach(compose.accounts) { account in
                                Button { compose.accountID = account.id } label: {
                                    if account.id == compose.accountID {
                                        Label("\(account.label), \(account.email)", systemImage: "checkmark")
                                    } else {
                                        Text("\(account.label), \(account.email)")
                                    }
                                }
                            }
                        }
                        .disabled(compose.sending)
                    }
                }
                row("To") {
                    HStack(alignment: .bottom, spacing: Space.xl) {
                        field("To", prompt: "Name or address", text: $compose.to, focus: .to) {
                            if !compose.pickFirst(for: .to) { focus = compose.showsCc ? .cc : (compose.showsBcc ? .bcc : .subject) }
                        }
                        // Quiet words: optional, so they never compete with the address.
                        HStack(spacing: Space.l) {
                            if !compose.showsCc {
                                TextButton(title: "Cc", tone: .quiet, help: "Add Cc") { compose.showsCc = true; focus = .cc }
                            }
                            if !compose.showsBcc {
                                TextButton(title: "Bcc", tone: .quiet, help: "People who get it without the others seeing") { compose.showsBcc = true; focus = .bcc }
                            }
                        }
                    }
                }
                suggestions(.to)
                // Away from the field, an address no past mail knows is said to be new: a typo shows before Send.
                let newAddrs = focus != .to ? compose.newAddresses : []
                if !newAddrs.isEmpty {
                    Text(newAddrs.count == 1 ? "New address" : "\(newAddrs.count) new addresses")
                        .type(.note).foregroundStyle(ink.secondary)
                        .padding(.leading, Self.labelWidth + Space.m)
                        .transition(.opacity)
                }
                if compose.showsCc {
                    row("Cc") { field("Cc", prompt: "Name or address", text: $compose.cc, focus: .cc) { if !compose.pickFirst(for: .cc) { focus = compose.showsBcc ? .bcc : .subject } } }
                        .transition(Moves.view(reduce: reduceMotion))
                    suggestions(.cc)
                }
                if compose.showsBcc {
                    row("Bcc") { field("Bcc", prompt: "Nobody else sees these", text: $compose.bcc, focus: .bcc) { if !compose.pickFirst(for: .bcc) { focus = .subject } } }
                        .transition(Moves.view(reduce: reduceMotion))
                    suggestions(.bcc)
                }
                row("Subject") { field("Subject", prompt: "What it is about", text: $compose.subject, focus: .subject) { focus = .line } }
            }
            .animation(Moves.snappy(reduce: reduceMotion), value: compose.showsCc)
            .animation(Moves.snappy(reduce: reduceMotion), value: compose.showsBcc)
            .animation(Moves.snappy(reduce: reduceMotion), value: compose.suggesting)

            // The same sentence as the reply's: optional, and it only ever fills the box below.
            DraftSentence(label: "Say what the email should say", line: $compose.line, placeholder: "what you want to say",
                          focus: $focus, field: .line,
                          ready: !compose.line.trimmingCharacters(in: .whitespaces).isEmpty && !compose.writing && !compose.lineIsDrafted,
                          writing: compose.writing, disabled: compose.sending,
                          submit: {
                              // An empty line, or one the body was already drafted from, goes on to the words instead.
                              if compose.line.trimmingCharacters(in: .whitespaces).isEmpty || compose.lineIsDrafted { focus = .body } else { Task { await compose.write() } }
                          },
                          draft: { Task { await compose.write() } }) {
                HStack(spacing: 0) {
                    Text("Email ").type(.body).foregroundStyle(ink.secondary)
                    Text(sentenceNames).type(.body).foregroundStyle(compose.to.isEmpty ? ink.secondary : ink.primary)
                    Text(", saying").type(.body).foregroundStyle(ink.secondary)
                }
            }
            .padding(.top, Space.xl)

            WritingBox(label: "Email text", text: $compose.body, placeholder: "Or write it yourself", writing: compose.writing,
                       disabled: compose.sending, focus: $focus, field: .body, minHeight: 220,
                       stop: { compose.stopWriting() })
                .padding(.top, Space.m)
                .onChange(of: compose.body) { _, text in model.checkComposeSnippetExpansion(text) }

            if !compose.files.isEmpty {
                FileList(files: compose.files) { compose.removeFile($0) }
                    .padding(.top, Space.m)
                    .transition(Moves.view(reduce: reduceMotion))
            }
            if let error = compose.error {
                Text(error).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.m)
                    .transition(Moves.view(reduce: reduceMotion))
            }
            if compose.missingAttachment {
                MissingAttachmentLine(attach: { FilePanels.pickFiles { compose.addFiles($0) } }, sendAnyway: { Task { await compose.sendAnyway() } })
                    .padding(.top, Space.m)
                    .transition(Moves.view(reduce: reduceMotion))
            }

            SendRow(title: compose.gettingFiles ? "Getting files…" : (compose.sending ? Verb.sending : Verb.send), busy: compose.sending,
                    enabled: !compose.writing && compose.totalSize <= ComposeFile.refuseBytes,
                    sendHint: "Sends this email. Command Return.",
                    attachHelp: "Attach files. You can also drop them here.", attachDisabled: compose.sending,
                    send: { Task { await compose.send() } }, attach: { FilePanels.pickFiles { compose.addFiles($0) } },
                    later: { model.toggleSendLater(.compose) }, laterOn: model.scheduled.menu == .compose,
                    toolsModel: model) {
                if !compose.isEmpty {
                    TextButton(title: Verb.discardDraft, tone: .destructive, size: .regular) { compose.discard() }
                        .disabled(compose.sending)
                }
            }
            .padding(.top, Space.m)
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: compose.files.count)
        .animation(Moves.snappy(reduce: reduceMotion), value: compose.error != nil)
        .animation(Moves.snappy(reduce: reduceMotion), value: compose.missingAttachment)
        .frame(maxWidth: ReadingPane.column, alignment: .leading)
        .padding(.horizontal, gutter)
        .padding(.top, Space.l)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity)
    }

    /// Who the sentence names: "Maren", "Maren and Priya", or "them" before anyone is in To.
    private var sentenceNames: String {
        let emails = Recipients.read(compose.to).valid
        guard !emails.isEmpty else { return "them" }
        let names = emails.map { email in
            firstName(compose.contact(forEmail: email) ?? MailAddress(email: email))
        }
        return AppModel.peopleWords(names)
    }

    /// One form row: a label in the fixed column, then its control on the row's line.
    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(label).type(.note).foregroundStyle(ink.secondary).frame(width: Self.labelWidth, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// An address or subject field. Away from it, an address list shows without the comma left for the next one.
    private func field(_ label: String, prompt: String, text: Binding<String>, focus target: Focus, onSubmit: @escaping () -> Void) -> some View {
        let shown = Binding(get: { focus == target || target == .subject ? text.wrappedValue : Self.tidy(text.wrappedValue) },
                            set: { text.wrappedValue = $0 })
        return LineField(label: label, text: shown, placeholder: prompt, focus: $focus, field: target, width: nil, style: .body)
            .onSubmit(onSubmit)
            .disabled(compose.sending)
    }

    /// People from past mail that match what is being typed, under the field they belong to.
    @ViewBuilder private func suggestions(_ which: ComposeModel.Field) -> some View {
        let found = compose.suggesting == which ? compose.suggestions(for: which) : []
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(found.enumerated()), id: \.offset) { index, contact in
                    let isHovered = hoveredSuggestion == contact.email
                    let highlighted = isHovered || (hoveredSuggestion == nil && index == 0)
                    Button { compose.pick(contact, for: which) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Text(contact.displayName).type(.body).foregroundStyle(ink.primary).lineLimit(1)
                            Text(contact.email).type(.note).foregroundStyle(ink.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: Space.s)
                            if index == 0 { KeyCap(text: "Return").accessibilityHidden(true) }
                        }
                        .padding(.horizontal, Edge.word)
                        .frame(minHeight: Height.regular)
                        .background(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous).fill(highlighted ? ink.wash : .clear))
                        .contentShape(Rectangle())
                        .animation(Moves.hover, value: highlighted)
                    }
                    .buttonStyle(RowPressStyle())
                    .onHover { over in hoveredSuggestion = over ? contact.email : (hoveredSuggestion == contact.email ? nil : hoveredSuggestion) }
                    .accessibilityLabel("Add \(contact.displayName), \(contact.email)")
                }
            }
            // The names on the field's text edge; the highlight hangs past it like a word's.
            .padding(.leading, Self.labelWidth + Space.m - Edge.word)
            .transition(Moves.view(reduce: reduceMotion))
        }
    }
}
