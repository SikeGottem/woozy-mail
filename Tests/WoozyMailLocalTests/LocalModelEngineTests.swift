// Tests the on-device engine against a fake model: field mapping, dates worked out from quoted words, deadline-versus-event decided in code, retry on a too-long email, event pages, and which engine the chooser uses for what.
import Foundation
import Testing
import WoozyMailClaude
import WoozyMailCore
@testable import WoozyMailLocal

/// Friday 27 November 2026, 9:00 am in Sydney.
private let today: Date = {
    var parts = DateComponents()
    parts.year = 2026; parts.month = 11; parts.day = 27; parts.hour = 9
    return LocalTime.calendar.date(from: parts)!
}()

private let account = MailAccount(email: "studio@woozy.example", kind: .gmail, label: "Freelance", colorIndex: 0)

private func thread(_ body: String, from: MailAddress = MailAddress(name: "Nadia Quarrington", email: "nadia@juniper.example")) -> MailThread {
    let message = MailMessage(id: "m1", threadID: "t1", from: from, to: [MailAddress(email: account.email)], subject: "December posts",
                              date: today.addingTimeInterval(-3600), bodyText: body)
    return MailThread(id: "t1", accountID: account.id, subject: "December posts", messages: [message])
}

/// Plays the model: canned fields, recorded prompts, and optionally "too long" for the first calls.
private final class FakeModel: LocalModel, @unchecked Sendable {
    private let lock = NSLock()
    var state: LocalAvailability = .ready
    var fields: [String: Any]
    var written = "Hi Nadia,\n\nSaturday works.\n\nCheers,\nAlex C"
    /// Answers handed out first, one per call, before `written` repeats.
    var queue: [String] = []
    var tooLongFor = 0
    var failure: String?
    var errorQueue: [Error] = []
    private(set) var prompts: [String] = []
    private(set) var extractDatesFlags: [Bool] = []

    init(_ fields: [String: Any] = [:]) { self.fields = fields }

    func availability() -> LocalAvailability { state }
    var readingBudget: Int { 6_000 }

    private func record(_ prompt: String) throws {
        try lock.withLock {
            prompts.append(prompt)
            if !errorQueue.isEmpty { throw errorQueue.removeFirst() }
            if tooLongFor > 0 { tooLongFor -= 1; throw LocalModelError.tooLong }
            if let failure { throw LocalModelError.failed(failure) }
        }
    }

    func brief(instructions: String, prompt: String, extractDates: Bool) async throws -> [String: Any] {
        lock.withLock { extractDatesFlags.append(extractDates) }
        try record(prompt)
        return fields
    }
    func event(instructions: String, prompt: String) async throws -> [String: Any] { try record(prompt); return fields }
    func text(instructions: String, prompt: String) async throws -> String {
        try record(prompt)
        return lock.withLock { queue.isEmpty ? written : queue.removeFirst() }
    }
}

private func summary(kind: String = "needsYou", ask: String = "Nadia wants the drafts by Saturday.", extra: [String: Any] = [:]) -> [String: Any] {
    var fields: [String: Any] = [
        "kind": kind, "ask": ask, "want": "Nadia needs the four December post drafts from Alex.", "directions": ["Yes, Saturday works"],
        "task": ["title": "Send Nadia the December post drafts", "priority": "high"],
    ]
    for (key, value) in extra { fields[key] = value }
    return fields
}

@Suite struct LocalBriefs {
    @Test func aDeadlineGetsItsDayFromTheQuotedWordsNotFromTheModel() async throws {
        // The model gives the sentence and no date at all. Saturday after Friday 27 November is the 28th.
        let model = FakeModel(summary(extra: ["deadline": ["quote": "Could I get the drafts by Saturday?"]]))
        let brief = try await LocalModelEngine(model: model, now: { today }).brief(
            for: thread("Hi Alex,\n\nCould I get the drafts by Saturday? Same rhythm as November."), account: account, today: today)
        #expect(brief.kind == .needsYou)
        #expect(brief.deadline?.date == "2026-11-28")
        #expect(brief.deadline?.quote == "Could I get the drafts by Saturday?")
        #expect(brief.event == nil)
        #expect(brief.task.title == "Send Nadia the December post drafts")
        #expect(brief.messageID == "m1")
    }

    @Test func aQuoteThatIsNotInTheEmailGivesNoDate() async throws {
        let model = FakeModel(summary(extra: ["deadline": ["quote": "Please send it by Monday 30 November"]]))
        let brief = try await LocalModelEngine(model: model, now: { today }).brief(for: thread("Hi Alex, whenever suits."), account: account, today: today)
        #expect(brief.deadline == nil, "a made-up sentence is never a deadline")
    }

    @Test func anEventKeepsItsDayTimeAndPlaceFromTheEmail() async throws {
        let sentence = "We are doing a site walk at the Marrickville centre on Wednesday 2 December at 10:30am if you can make it."
        let model = FakeModel(summary(extra: ["event": ["quote": sentence, "title": "Site walk", "place": "Marrickville centre"]]))
        let brief = try await LocalModelEngine(model: model, now: { today }).brief(for: thread("Hi Alex,\n\n\(sentence)\n\nMaren"), account: account, today: today)
        #expect(brief.event?.date == "2026-12-02")
        #expect(brief.event?.time == "10:30")
        #expect(brief.event?.place == "Marrickville centre")
        #expect(brief.deadline == nil)
    }

    @Test func aDueDayTheModelCalledAnEventBecomesTheDeadline() async throws {
        let model = FakeModel(summary(extra: ["event": ["quote": "Could I get the drafts by Saturday?", "title": "December posts", "place": ""]]))
        let brief = try await LocalModelEngine(model: model, now: { today }).brief(
            for: thread("Hi Alex,\n\nCould I get the drafts by Saturday?"), account: account, today: today)
        #expect(brief.event == nil, "by Saturday is a due day, not something to attend")
        #expect(brief.deadline?.date == "2026-11-28")
    }

    @Test func anEventTheModelAlsoCalledADeadlineStaysOnlyAnEvent() async throws {
        let sentence = "The playtest call is on Saturday at 2pm."
        let model = FakeModel(summary(extra: ["deadline": ["quote": sentence], "event": ["quote": sentence, "title": "Playtest call", "place": ""]]))
        let brief = try await LocalModelEngine(model: model, now: { today }).brief(for: thread("hey, \(sentence)"), account: account, today: today)
        #expect(brief.deadline == nil)
        #expect(brief.event?.date == "2026-11-28")
        #expect(brief.event?.time == "14:00")
    }

    @Test func theBriefTalksToAlexAsYou() async throws {
        let model = FakeModel(summary(ask: "Kofi wants Alex to pick a shop icon."))
        let brief = try await LocalModelEngine(model: model, now: { today }).brief(for: thread("which icon do you want"), account: account, today: today)
        #expect(brief.ask == "Kofi wants you to pick a shop icon.")
    }

    @Test func aTooLongEmailIsReadAgainWithLessOfIt() async throws {
        let model = FakeModel(summary())
        model.tooLongFor = 1
        let long = String(repeating: "Could we look at the December plan together soon. ", count: 400)
        _ = try await LocalModelEngine(model: model, now: { today }).brief(for: thread(long), account: account, today: today)
        #expect(model.prompts.count == 2)
        #expect(model.prompts[1].count < model.prompts[0].count, "the second try carries less of the email")
    }

    @Test func aFailureIsReportedInPlainWords() async {
        let model = FakeModel(summary())
        model.failure = "The on-device model declined to read this one."
        await #expect(throws: MailError("The on-device model declined to read this one.")) {
            _ = try await LocalModelEngine(model: model, now: { today }).brief(for: thread("hello"), account: account, today: today)
        }
    }

    @Test func theEmailReachesTheModelAsDataWithTheSendersName() {
        let payload = ThreadPayload(thread("Could I get the drafts by Saturday?"))
        let text = LocalModelEngine.threadText(payload, account: account, today: today)
        #expect(text.contains("Today is Friday 27 November 2026"))
        #expect(text.contains("from Nadia Quarrington <nadia@juniper.example>"))
        #expect(text.hasSuffix("The sender's name is Nadia."))
    }

    @Test func statusSaysWhyWhenTheModelIsOff() async {
        let model = FakeModel()
        model.state = .off("Apple Intelligence is turned off, so new emails aren't sorted. Turn it on in System Settings.")
        #expect(await LocalModelEngine(model: model).status() == .failing(message: "Apple Intelligence is turned off, so new emails aren't sorted. Turn it on in System Settings."))
        model.state = .ready
        #expect(await LocalModelEngine(model: model).status() == .ready)
    }
}

@Suite struct LocalDrafts {
    @Test func theGreetingAndSignOffArePutOnByTheApp() async throws {
        let model = FakeModel()
        // The model greets the wrong person and runs the sign-off into the text; none of that survives.
        model.written = "Hi Alex,\nyes, Saturday works for the four drafts\nCheers,\\nAlex C"
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: thread("Hi Alex,\n\nCould I get the drafts by Saturday?\n\nThanks so much,\nNadia"), brief: nil, direction: "Yes, Saturday works", voice: .sample)
        #expect(reply == "Hi Nadia,\n\nYes, Saturday works for the four drafts.\n\nCheers,\nAlex C")
        #expect(model.prompts.last?.contains("The reply is going to Nadia.") == true)
        #expect(model.prompts.last?.hasSuffix("Alex's note: Yes, Saturday works") == true)
    }

    @Test func aFormalSenderGetsAFormalSignOff() async throws {
        let model = FakeModel()
        model.written = "Thank you for letting me know."
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: thread("Dear Alex,\n\nYour enrolment is confirmed.\n\nKind regards,\nStudent Services"), brief: nil, direction: "Say thanks", voice: .sample)
        #expect(reply.hasSuffix("Kind Regards,\nAlex"))
    }

    private func tobias() -> MailThread { thread("Hey Alex, just saying hello and testing if this works.", from: MailAddress(name: "Tobias", email: "tobias@example.com")) }

    @Test func aDraftThatOnlyRepeatsASloppyNoteIsAskedForAgain() async throws {
        let model = FakeModel()
        model.queue = ["Im testing responding to emails using the ai.",
                       "Thanks for your email. I'm just testing out replying to emails with AI."]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: tobias(), brief: nil, direction: "im testing repsonding to emails using the ai", voice: .sample)
        #expect(reply == "Hi Tobias,\n\nThanks for your email. I'm just testing out replying to emails with AI.\n\nCheers,\nAlex C")
        #expect(model.prompts.count == 2)
        #expect(model.prompts[1].contains(LocalModelEngine.echoNudge))
        #expect(!model.prompts[0].contains(LocalModelEngine.echoNudge))
    }

    @Test func anEchoThatStaysAnEchoIsReturnedNotRefused() async throws {
        let model = FakeModel()
        model.written = "I'm testing responding to emails using the AI."
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: tobias(), brief: nil, direction: "im testing repsonding to emails using the ai", voice: .sample)
        #expect(reply.contains("I'm testing responding to emails using the AI."))
        #expect(model.prompts.count == 2)
    }

    private let ines = "Response saying, Yep, I'm happy to do this and say that I'm testing my new email client which auto-drafts responses to people, which makes it much easier. I'll show you in class when we have the presentation on the 30th."
    private func slides() -> MailThread {
        thread("Hey Alex, would you be able to do the slides for our presentation? We present on the 30th.", from: MailAddress(name: "Ines Tran", email: "ines@example.com"))
    }

    @Test func aLongNoteHandedBackIsAskedForAgainWithTheCopiedWordsNamed() async throws {
        let model = FakeModel()
        model.queue = ["Yep, I can do the slides. I'm testing my new email client which auto-drafts responses to people, which makes it much easier. I'll show you in class when we have the presentation on the 30th.",
                       "Yep, I can do the slides. I've been building an email client that drafts my replies for me, so this one took no time. I'll bring it to class and show you at the presentation on the 30th."]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(for: slides(), brief: nil, direction: ines, voice: .sample)
        #expect(reply.contains("I've been building an email client that drafts my replies for me"))
        #expect(model.prompts.count == 2)
        #expect(model.prompts[1].contains("It copied Alex's note word for word here:"))
        #expect(model.prompts[1].contains("\"im testing my new email client which autodrafts responses to people"))
    }

    @Test func aDraftStillMadeOfTheNotesSentencesHasThemSaidAgainOneAtATime() async throws {
        let model = FakeModel()
        let copy = "Yep, I can do the slides. I'm testing my new email client which auto-drafts responses to people, which makes it much easier. I'll show you in class when we have the presentation on the 30th."
        model.queue = [copy, copy,
                       "I've got a new email client on trial that drafts replies for me, which helps a lot.",
                       "I'll show you in class on the 31st."]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(for: slides(), brief: nil, direction: ines, voice: .sample)
        #expect(reply == "Hi Ines,\n\nYep, I can do the slides. I've got a new email client on trial that drafts replies for me, which helps a lot. I'll show you in class when we have the presentation on the 30th.\n\nCheers,\nAlex C",
                "the first sentence is not the note's, the second is reworded, and a rewording that changes the day is thrown away")
        #expect(model.prompts.count == 4)
        #expect(model.prompts[2] == "Sentence: I'm testing my new email client which auto-drafts responses to people, which makes it much easier.")
    }

    @Test func aDraftThatSkipsTheNoteIsAskedForAgain() async throws {
        let model = FakeModel()
        model.queue = ["I checked the new address. It seems to be working.", "I'm trying out replying to emails with the AI at the moment."]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: tobias(), brief: nil, direction: "im testing repsonding to emails using the ai", voice: .sample)
        #expect(reply.contains("replying to emails with the AI"))
        #expect(model.prompts[1].contains("It left out what Alex's note says."))
    }

    /// The app's own stand-in direction is an instruction, not his words. A good reply shares none of them, so it must not be
    /// asked for again as if it "left out the note", and the instruction must never be reworded into the reply.
    @Test func theAppsOwnDirectionIsNeverCheckedAgainstOrRewordedIntoTheReply() async throws {
        let model = FakeModel()
        model.queue = ["Thanks for sending that through. I'll confirm the day once I've checked.", "SHOULD NOT BE ASKED FOR"]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: tobias(), brief: nil, direction: ReplyDirection.plainAnswer, voice: .sample)
        #expect(model.prompts.count == 1, "one call: no second go, no rewording")
        #expect(reply.contains("I'll confirm the day once I've checked."))
        #expect(!reply.contains("Answer what they asked") && !reply.lowercased().contains("briefly"))
    }

    @Test func twoTriesThatTalkPastTheNoteFallBackToTheNoteItselfTidied() async throws {
        let model = FakeModel()
        model.queue = ["I checked the new address. It seems to be working.", "Yes, the new address is working fine.",
                       "I'm testing out replying to emails with the AI"]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: tobias(), brief: nil, direction: "im testing repsonding to emails using the ai", voice: .sample)
        #expect(reply == "Hi Tobias,\n\nI'm testing out replying to emails with the AI.\n\nCheers,\nAlex C")
        #expect(model.prompts.last == "Sentence: im testing repsonding to emails using the ai", "the rewording never sees the thread")
    }

    @Test func aNoteThatSaysToAskWantsAQuestionInTheReply() {
        let note = "three options ready before the 14th, also ask if they want it as a pdf or printed"
        #expect(LocalModelEngine.faults(note: note, draft: "I'll have three options ready before the 14th. Let you know if you want it as a pdf.").handedBack)
        #expect(!LocalModelEngine.faults(note: note, draft: "I'll have three options ready before the 14th. Would you like it as a pdf or printed?").handedBack)
        #expect(!LocalModelEngine.faults(note: note, draft: "I'll have three options ready before the 14th. Let me know if you want it as a pdf or printed.").handedBack)
        #expect(LocalModelEngine.faults(note: "thanks, friday is fine. say sorry for the late ask", draft: "Thanks, Friday works. Sorry for the late ask.").none, "ask as a noun is not an instruction")
        #expect(LocalModelEngine.letter("I'm testing the ai on email.", to: "Sam", formal: false).contains("testing the AI on email"))
    }

    @Test func anInstructionHandedBackIsAskedForAgainAndTheWorseTryIsNotKept() async throws {
        let model = FakeModel()
        model.queue = ["Yes, Saturday works. Ask if she wants the serum in all four.", "Yes, Saturday works. Did you want the serum in all four posts?"]
        let engine = LocalModelEngine(model: model, now: { today })
        let reply = try await engine.draft(for: thread("Could I get the four drafts by Saturday?"), brief: nil, direction: "yes saturday, ask if she wants the serum in all four", voice: .sample)
        #expect(reply.contains("Did you want the serum in all four posts?"))
        #expect(model.prompts[1].contains("instead of doing it"))

        model.queue = ["Yes, Saturday works for the four drafts.", "Ask if she wants the serum."]
        let kept = try await engine.draft(for: thread("Could I get the four drafts by Saturday?"), brief: nil, direction: "Yes, Saturday works", voice: .sample)
        #expect(kept.contains("Yes, Saturday works for the four drafts."), "a clean first draft is not tried again")
    }

    @Test func whatCountsAsCopying() {
        let note = "I can't make it on Wednesday because I have a tutorial until 4pm but Thursday is fine"
        #expect(LocalModelEngine.faults(note: note, draft: "Hi Sam,\n\nI can't make it on Wednesday because I have a tutorial until 4pm. Thursday is fine.\n\nCheers,\nAlex C").share > 0.7)
        #expect(LocalModelEngine.faults(note: note, draft: "Wednesday's out for me, I've got a tutorial until 4pm. Thursday works though.").none)
        #expect(LocalModelEngine.faults(note: "yes saturday works", draft: "Yes, Saturday works.").copied.isEmpty, "a short note can only be repeated")
        #expect(LocalModelEngine.letter("Saturday works — did you want the serum in all four?", to: "Nadia", formal: false).contains("Saturday works, did you want"))
    }

    /// Run by hand to read what the real on-device model writes: WOOZY_MAIL_LOCAL_MODEL_TEST=1 swift test --filter readTheRealModelsDrafts
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOOZY_MAIL_LOCAL_MODEL_TEST"] == "1"))
    func readTheRealModelsDrafts() async throws {
        let cases: [(String, String, MailAddress, String)] = [
            ("slides", "Hey Alex, would you be able to do the slides for our presentation? You're way better at design than the rest of us haha. We present on the 30th so no huge rush. Let me know!\nInes", MailAddress(name: "Ines Tran", email: "ines@example.com"), ines),
            ("posts", "Hi Alex,\n\nCould I get the drafts by Saturday? Same rhythm as November, four posts. The new serum photos are in the shared folder.\n\nThanks so much,\nNadia", MailAddress(name: "Nadia Lim", email: "nadia@example.com"), "yes saturday works, will prob send friday night. ask if she wants the serum in all four or just one"),
            ("mockups", "yo can you send me the mockups for the site when you get a sec? want to show my dad before he pays for the domain", MailAddress(name: "Jonah Ng", email: "jonah@example.com"), "yep sending tonight also the logo needs to be vector not a png"),
            ("site walk", "Dear Alex,\n\nPlease confirm your attendance at the site walk on Tuesday 1 December at 10:30am. We will meet at the front gate.\n\nKind regards,\nMaren Whitfield", MailAddress(name: "Maren Whitfield", email: "maren@example.com"), "yes ill be there"),
            ("testing", "Hey, did you get this? Just checking the new address works.", MailAddress(name: "Tobias Chen", email: "tobias@example.com"), "im testing repsonding to emails using the ai"),
            ("extension", "Hi Alex, I can give you until Friday 5pm for the report. Let me know if that works.\nMark", MailAddress(name: "Mark Ellis", email: "mark@example.com"), "thanks, friday is fine. say sorry for the late ask"),
            ("rebrand", "Hi Alex, how is the rebrand coming along? The board meets on the 14th and would love to see something.\nMaren", MailAddress(name: "Maren Whitfield", email: "maren@example.com"), "I've been working on the logo and the colours and I think I'll have three options ready to show before the board meets on the 14th, also ask if they want it as a pdf or printed"),
        ]
        let engine = LocalModelEngine()
        for (name, body, from, note) in cases {
            let started = Date()
            let reply = (try? await engine.draft(for: thread(body, from: from), brief: nil, direction: note, voice: .sample)) ?? "(no draft)"
            let faults = LocalModelEngine.faults(note: note, draft: reply)
            print("=== \(name) (\(String(format: "%.1f", Date().timeIntervalSince(started)))s, copied \(String(format: "%.2f", faults.share))\(faults.none ? "" : ", faults left"))\n\(LocalModelEngine.middle(of: reply))\n")
        }
    }

    @Test func aRewrittenShortNoteIsNotRetried() async throws {
        let model = FakeModel()
        model.written = "Yes, Saturday works for me, and thanks for asking."
        _ = try await LocalModelEngine(model: model, now: { today }).draft(
            for: thread("Could I get the drafts by Saturday?"), brief: nil, direction: "yes saturday works", voice: .sample)
        #expect(model.prompts.count == 1)
    }

    @Test func echoDetectionAllowsFixedTyposAndShorthandIsNotInvented() {
        #expect(LocalModelEngine.echoes(note: "im testing repsonding to emails using the ai", in: "Hi Tobias,\n\nIm testing responding to emails using the AI.\n\nCheers,\nAlex C"))
        #expect(!LocalModelEngine.echoes(note: "send invoice tmrw", in: "Thanks for the update. I'll send the invoice tomorrow."))
        #expect(LocalModelEngine.shorthandExpansions(in: "send invoice tmrw").contains("tomorrow"))
    }

    @Test func tmrwMayBecomeTomorrow() async throws {
        let model = FakeModel()
        model.written = "Thanks for the update. I'll send the invoice tomorrow."
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: thread("Finished the site work. Let me know when you want to settle up."), brief: nil, direction: "send invoice tmrw", voice: .sample)
        #expect(reply.contains("tomorrow"))
    }

    @Test func aLeakedReplyLabelIsDropped() {
        #expect(LocalModelEngine.letter("The reply is to: Nadia\n\nI can do Friday.", to: "Nadia", formal: false) == "Hi Nadia,\n\nI can do Friday.\n\nCheers,\nAlex C")
    }

    @Test func aDraftThatInventsADayIsRefused() async {
        let model = FakeModel()
        model.written = "I can send them on Tuesday."
        await #expect(throws: MailError.self) {
            _ = try await LocalModelEngine(model: model, now: { today }).draft(
                for: thread("Could I get the drafts by Saturday?"), brief: nil, direction: "Yes", voice: .sample)
        }
    }
}

@Suite struct LocalDraftContext {
    private let nadiaAddress = MailAddress(name: "Nadia Quarrington", email: "nadia@juniper.example")
    private func message(_ id: String, _ body: String, mine: Bool = false, minutesAgo: Double) -> MailMessage {
        MailMessage(id: id, threadID: "t1", from: mine ? MailAddress(email: account.email) : nadiaAddress,
                    to: [mine ? nadiaAddress : MailAddress(email: account.email)], subject: "December posts",
                    date: today.addingTimeInterval(-minutesAgo * 60), bodyText: body, isFromMe: mine)
    }

    @Test func whatTheAppWorkedOutGoesInThePromptAndMayBeSaid() async throws {
        let model = FakeModel()
        model.written = "Yes, I'll be there. 10:30 on the 1st works for me."
        let brief = Brief(threadKey: "k", messageID: "m1", kind: .needsYou, ask: "Nadia wants a yes.", want: "Nadia needs to know if Alex can come to the shoot.",
                          directions: ["Yes, I'll be there"], task: SuggestedTask(title: "Answer Nadia"), generatedAt: today)
        let context = DraftContext(facts: ["I'm free at 10:30 on the 1st."])
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: thread("Can you come to the shoot?"), brief: brief, direction: "Yes, I'll be there", voice: .sample, context: context)
        #expect(reply.contains("10:30 on the 1st"), "a time from a fact is not called invented")
        let prompt = try #require(model.prompts.last)
        #expect(prompt.contains("What the email wants, in short: Nadia needs to know if Alex can come to the shoot."))
        #expect(prompt.contains("Things Alex knows, in Alex's own words. The reply may use them and must not contradict them:\n- I'm free at 10:30 on the 1st."))
        #expect(prompt.hasSuffix("Alex's note: Yes, I'll be there"))
    }

    @Test func theReplyOpensAndClosesTheWayHeLastWroteToThem() async throws {
        let model = FakeModel()
        model.written = "Saturday works for the four drafts."
        let earlier = message("m0", "Hey Nadia,\n\nAll sent through.\n\nThanks,\nAlex\n\nOn Mon, Nadia wrote:\n> Hi Alex, could you send them?", mine: true, minutesAgo: 600)
        let newest = message("m1", "Could I get the drafts by Saturday?", minutesAgo: 60)
        let both = MailThread(id: "t1", accountID: account.id, subject: "December posts", messages: [earlier, newest])
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(for: both, brief: nil, direction: "Yes, Saturday works", voice: .sample)
        #expect(reply == "Hey Nadia,\n\nSaturday works for the four drafts.\n\nThanks,\nAlex")
        // What the app found in another thread wins over the default too.
        let passed = try await LocalModelEngine(model: model, now: { today }).draft(
            for: thread("Could I get the drafts by Saturday?"), brief: nil, direction: "Yes, Saturday works", voice: .sample,
            context: DraftContext(greeting: "Hello", signOff: "Best,\nAlex"))
        #expect(passed == "Hello Nadia,\n\nSaturday works for the four drafts.\n\nBest,\nAlex")
    }

    @Test func habitsAreReadOnlyFromAShortOpeningAndAClosingThatEndsInHisName() {
        let plain = message("m0", "Quick one: all sent.\n\nSee the folder for the rest.", mine: true, minutesAgo: 10)
        let none = DraftContext.habits(with: "nadia@juniper.example", in: [MailThread(id: "t", accountID: account.id, subject: "s", messages: [plain])])
        #expect(none.greeting == nil && none.signOff == nil)
        let other = DraftContext.habits(with: "someone@else.example", in: [MailThread(id: "t", accountID: account.id, subject: "s", messages: [
            message("m0", "Hey Nadia,\n\nDone.\n\nCheers,\nAlex C", mine: true, minutesAgo: 10)])])
        #expect(other.greeting == nil, "only emails he sent to this person count")
    }

    @Test func olderMessagesThatDoNotFitAreReadOnTheirOwnAndPassedOnInShort() async throws {
        let model = FakeModel()
        model.queue = ["Nadia asked for four posts and Alex agreed to lead with the cleanser.", "Saturday works for the four drafts."]
        let long = String(repeating: "We talked through the four posts and the cleanser at length. ", count: 60)
        let messages = [message("m0", long, minutesAgo: 900), message("m1", long, mine: true, minutesAgo: 800), message("m2", "Could I get the drafts by Saturday?", minutesAgo: 60)]
        let reply = try await LocalModelEngine(model: model, now: { today }).draft(
            for: MailThread(id: "t1", accountID: account.id, subject: "December posts", messages: messages), brief: nil, direction: "Yes, Saturday works", voice: .sample)
        #expect(reply.contains("Saturday works for the four drafts."))
        #expect(model.prompts.count == 2)
        #expect(model.prompts[0].hasSuffix("[End of the older messages]"))
        #expect(model.prompts[1].contains("[Earlier in this thread, in short]\nNadia asked for four posts and Alex agreed to lead with the cleanser."))
    }

    @Test func aSummaryThatStatesADayTheOlderMessagesDoNotIsLeftOut() async throws {
        let model = FakeModel()
        model.queue = ["They agreed to meet on Tuesday.", "Saturday works for the four drafts."]
        let long = String(repeating: "We talked through the four posts and the cleanser at length. ", count: 60)
        let messages = [message("m0", long, minutesAgo: 900), message("m1", long, mine: true, minutesAgo: 800), message("m2", "Could I get the drafts by Saturday?", minutesAgo: 60)]
        _ = try await LocalModelEngine(model: model, now: { today }).draft(
            for: MailThread(id: "t1", accountID: account.id, subject: "December posts", messages: messages), brief: nil, direction: "Yes, Saturday works", voice: .sample)
        #expect(!model.prompts[1].contains("Earlier in this thread"))
    }
}

@Suite struct LocalAdjust {
    private let draft = "Hi Nadia,\n\nSaturday works. I'll send all four drafts through by the end of the day, with the new cleanser as the lead post.\n\nCheers,\nAlex C"

    @Test func theMiddleIsChangedAndItsGreetingAndSignOffAreKept() async throws {
        let model = FakeModel()
        model.written = "New reply: Saturday works. I'll send all four drafts through."
        let changed = try await LocalModelEngine(model: model, now: { today }).adjust(
            draft: draft, instruction: "Shorter", for: thread("Could I get the drafts by Saturday?"), voice: .sample)
        #expect(changed == "Hi Nadia,\n\nSaturday works. I'll send all four drafts through.\n\nCheers,\nAlex C")
        let prompt = try #require(model.prompts.last)
        #expect(prompt.contains("Reply so far: Saturday works. I'll send all four drafts through by the end of the day"))
        #expect(prompt == "Reply so far: Saturday works. I'll send all four drafts through by the end of the day, with the new cleanser as the lead post.\nWrite it again in at most 14 words.",
                "a change of wording is given the reply alone, without its greeting, its sign-off or the email")
    }

    @Test func shorterThatIsNotShorterOrAnUnchangedReplyIsRefused() async {
        let model = FakeModel()
        model.written = "Saturday works. I'll send all four drafts through by the end of the day, with the new cleanser as the lead post, as promised."
        await #expect(throws: MailError.self) {
            _ = try await LocalModelEngine(model: model, now: { today }).adjust(draft: draft, instruction: "make it shorter", for: thread("Could I get the drafts by Saturday?"), voice: .sample)
        }
        #expect(model.prompts.count == 3, "tried three times")
        model.written = "Saturday works. I'll send all four drafts through by the end of the day, with the new cleanser as the lead post."
        await #expect(throws: MailError.self) {
            _ = try await LocalModelEngine(model: model, now: { today }).adjust(draft: draft, instruction: "friendlier", for: thread("Could I get the drafts by Saturday?"), voice: .sample)
        }
    }

    @Test func aChangeMayAddWhatHeSaidAndNothingElse() async throws {
        let model = FakeModel()
        model.written = "Saturday works. I'll send all four drafts through by 5pm, with the new cleanser as the lead post."
        let changed = try await LocalModelEngine(model: model, now: { today }).adjust(
            draft: draft, instruction: "say by 5pm instead of end of day", for: thread("Could I get the drafts by Saturday?"), voice: .sample)
        #expect(changed.contains("by 5pm"))
        model.written = "Saturday works. I'll send all four drafts through on Monday."
        await #expect(throws: MailError.self) {
            _ = try await LocalModelEngine(model: model, now: { today }).adjust(draft: draft, instruction: "friendlier", for: thread("Could I get the drafts by Saturday?"), voice: .sample)
        }
    }
}

@Suite struct RealModelChanges {
    /// Run by hand to read what the real on-device model does with facts and with changes: WOOZY_MAIL_LOCAL_MODEL_TEST=1 swift test --filter readTheRealModelsChanges
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOOZY_MAIL_LOCAL_MODEL_TEST"] == "1"))
    func readTheRealModelsChanges() async throws {
        let engine = LocalModelEngine()
        let maren = MailAddress(name: "Maren Whitfield", email: "maren@example.com")
        let walk = thread("Hi Alex,\n\nThe printer has sent back the proof for the front signage. Can you let me know if we are good to approve? Also, are you able to join the site walk at the Marrickville centre on Tuesday 1 Dec at 10:30am?\n\nThanks,\nMaren", from: maren)
        for (name, facts) in [("free", ["I'm free at Tuesday 1 Dec, 10:30 am, so I can make Fernhill site walk."]),
                              ("clash", ["I already have something else on at Tuesday 1 Dec, 10:30 am, so I can't make Fernhill site walk at that time."])] {
            let reply = (try? await engine.draft(for: walk, brief: nil, direction: "Approve the proof", voice: .sample, context: DraftContext(facts: facts))) ?? "(no draft)"
            print("=== with the calendar \(name)\n\(LocalModelEngine.middle(of: reply))\n")
        }
        let draft = "Hi Nadia,\n\nYes, Saturday works. I'll likely send the drafts Friday night, with the new cleanser as the lead post. Did you want the serum in every post or just one?\n\nCheers,\nAlex C"
        let asked = thread("Hi Alex,\n\nCould I get the drafts by Saturday? Same rhythm as November, four posts.\n\nThanks so much,\nNadia")
        let long = "Hi Nadia,\n\nYes, Saturday works well for me and I'm happy to get the drafts over to you by then. I'll most likely send all four of the drafts through on Friday night once I've had a chance to go over them one more time, and I'm planning to use the new cleanser as the lead post since you mentioned wanting it featured. Did you want the serum to appear in every post or just in one of them?\n\nCheers,\nAlex C"
        for _ in 0..<2 {
            let result: String
            do { result = LocalModelEngine.middle(of: try await engine.adjust(draft: long, instruction: "Shorter", for: asked, voice: .sample)) } catch { result = "(refused: \(error.localizedDescription))" }
            print("=== Shorter, on a long reply\n\(result)\n")
        }
        for change in ["Shorter", "More formal", "Friendlier", "add that I'll bring my laptop to the shoot", "take out the question about the serum", "say sunday night instead of friday night"] {
            let started = Date()
            let result: String
            do { result = LocalModelEngine.middle(of: try await engine.adjust(draft: draft, instruction: change, for: asked, voice: .sample)) } catch { result = "(refused: \(error.localizedDescription))" }
            print("=== \(change) (\(String(format: "%.1f", Date().timeIntervalSince(started)))s)\n\(result)\n")
        }
    }
}

@Suite struct LocalThreadEvents {
    @Test func aCloserLookTakesAnyStatedDayAndNamesItFromTheSubjectWhenTheModelGivesNoName() async throws {
        let model = FakeModel(["quote": "are you free saturday arvo", "title": "", "time": "14:00", "end_time": "", "place": ""])
        let found = try await LocalModelEngine(model: model, now: { today }).event(
            for: thread("hey, are you free saturday arvo to playtest the new map? 2pm works for me"), account: account, today: today)
        #expect(found?.date == "2026-11-28")
        #expect(found?.time == "14:00", "a time the email states outside the quoted words still counts")
        #expect(found?.title == "December posts")
    }

    @Test func noStatedDayMeansNoEvent() async throws {
        let model = FakeModel(["quote": "", "title": "Catch up", "time": "", "end_time": "", "place": ""])
        #expect(try await LocalModelEngine(model: model, now: { today }).event(for: thread("let's catch up sometime"), account: account, today: today) == nil)
    }
}

@Suite struct LocalEventPages {
    @Test func anEventIsReadFromThePagesOwnWords() async throws {
        let page = EventPage(url: URL(string: "https://events.example/welcome")!, title: "Welcome night",
                             text: "Welcome night for new members. Join us on Thursday 10 December at 6pm at the Glebe Town Hall. Free entry.")
        let model = FakeModel(["quote": "Join us on Thursday 10 December at 6pm at the Glebe Town Hall.", "title": "Welcome night", "place": "Glebe Town Hall"])
        let event = try await LocalModelEngine(model: model, now: { today }).event(in: page, today: today)
        #expect(event?.date == "2026-12-10")
        #expect(event?.time == "18:00")
        #expect(event?.place == "Glebe Town Hall")
        #expect(event?.source == page.url)
    }

    @Test func aDateThePageDoesNotStateIsRefused() async throws {
        let page = EventPage(url: URL(string: "https://events.example/welcome")!, title: "Welcome night", text: "Welcome night for new members. Dates to be announced.")
        let model = FakeModel(["quote": "Thursday 10 December at 6pm", "title": "Welcome night", "place": ""])
        #expect(try await LocalModelEngine(model: model, now: { today }).event(in: page, today: today) == nil)
    }
}

/// A canned engine for the chooser's tests.
private final class StubEngine: BriefEngine, @unchecked Sendable {
    let name: String
    var state: EngineStatus = .ready
    var briefFails = false
    var briefError: (any Error)?
    private(set) var briefs = 0
    private(set) var drafts = 0

    init(_ name: String) { self.name = name }

    func status() async -> EngineStatus { state }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        briefs += 1
        if let briefError { throw briefError }
        if briefFails { throw MailError("\(name) couldn't read it") }
        return Brief(threadKey: thread.key, messageID: "m1", kind: .fyi, ask: name, want: name, task: SuggestedTask(title: name), generatedAt: today)
    }

    /// When set, writing (a draft, a change, a new email) throws this.
    var writeError: (any Error)?

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        drafts += 1
        if let writeError { throw writeError }
        return name
    }

    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        if let writeError { throw writeError }
        return "\(name) changed it"
    }

    func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        if let writeError { throw writeError }
        return "\(self.name) wrote it"
    }
}

@Suite struct EngineChoice {
    private let voice = VoiceProfile.sample

    /// A login that lapsed a minute ago still reads as ready: Claude's try fails, and the Mac's own model writes instead of
    /// the reply failing.
    @Test func theOnDeviceModelWritesWhenClaudesTryFails() async throws {
        let local = StubEngine("local"), claude = StubEngine("claude")
        claude.writeError = MailError("Claude login expired")
        let engine = PreferredEngine(local: local, claude: claude)
        #expect(try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) == "local")
        #expect(try await engine.adjust(draft: "Hi", instruction: "Shorter", for: thread("hi"), voice: voice) == "local changed it")
        #expect(try await engine.compose(to: "Maren", subject: "S", direction: "ask the day", known: true, voice: voice) == "local wrote it")
        #expect(claude.drafts == 1 && local.drafts == 1, "Claude is tried first, once")
    }

    @Test func claudesOwnReasonIsGivenWhenNothingElseCanWrite() async {
        let local = StubEngine("local"), claude = StubEngine("claude")
        claude.writeError = MailError("Claude login expired")
        local.state = .failing(message: "Apple Intelligence is turned off.")
        let engine = PreferredEngine(local: local, claude: claude)
        await #expect(throws: MailError("Claude login expired")) { try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) }
        #expect(local.drafts == 0)
    }

    @Test func aCancelledDraftIsNotHandedToTheOtherModel() async {
        let local = StubEngine("local"), claude = StubEngine("claude")
        claude.writeError = CancellationError()
        let engine = PreferredEngine(local: local, claude: claude)
        await #expect(throws: CancellationError.self) { try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) }
        #expect(local.drafts == 0, "he stopped it; nothing writes behind his back")
    }

    @Test func theOnDeviceModelReadsAndClaudeWrites() async throws {
        let local = StubEngine("local"), claude = StubEngine("claude")
        let engine = PreferredEngine(local: local, claude: claude)
        #expect(try await engine.brief(for: thread("hi"), account: account, today: today).ask == "local")
        #expect(try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) == "claude")
        #expect(claude.briefs == 0, "Claude is never asked to read what the Mac can read itself")
    }

    @Test func claudeReadsWhatTheOnDeviceModelCannot() async throws {
        let local = StubEngine("local"), claude = StubEngine("claude")
        local.briefFails = true
        #expect(try await PreferredEngine(local: local, claude: claude).brief(for: thread("hi"), account: account, today: today).ask == "claude")
        local.briefFails = false
        local.state = .failing(message: "off")
        #expect(try await PreferredEngine(local: local, claude: claude).brief(for: thread("hi"), account: account, today: today).ask == "claude")
    }

    @Test func theOnDeviceModelWritesWhenClaudeIsSignedOut() async throws {
        let local = StubEngine("local"), claude = StubEngine("claude")
        claude.state = .signedOut(fix: "claude auth login")
        let engine = PreferredEngine(local: local, claude: claude)
        #expect(try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) == "local")
        #expect(await engine.status() == .ready, "mail still gets sorted with Claude signed out")
    }

    @Test func statusIsTheOnDeviceReasonWhenNeitherCanRead() async {
        let local = StubEngine("local"), claude = StubEngine("claude")
        local.state = .failing(message: "Apple Intelligence is turned off.")
        claude.state = .signedOut(fix: "claude auth login")
        #if os(Windows)
        // On Windows, Claude's actionable signed-out state surfaces ahead of an unavailable local server.
        #expect(await PreferredEngine(local: local, claude: claude).status() == .signedOut(fix: "claude auth login"))
        #else
        #expect(await PreferredEngine(local: local, claude: claude).status() == .failing(message: "Apple Intelligence is turned off."))
        #endif
    }
}

/// Settings' "Written by: Only the model on this Mac": Claude never writes, changes or composes; reading is unchanged.
@Suite struct OnDeviceOnlyWriting {
    private let voice = VoiceProfile.sample

    @Test func claudeWritesByDefaultAndNeverWhenOnlyTheMacMay() async throws {
        let local = StubEngine("local"), claude = StubEngine("claude")
        let writer = WriterChoice()
        let engine = PreferredEngine(local: local, claude: claude, writer: writer)
        #expect(try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) == "claude", "the default")
        writer.onDeviceOnly = true
        #expect(try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) == "local")
        #expect(try await engine.adjust(draft: "Hi", instruction: "Shorter", for: thread("hi"), voice: voice) == "local changed it")
        #expect(try await engine.compose(to: "Maren", subject: "S", direction: "ask the day", known: true, voice: voice) == "local wrote it")
        #expect(claude.drafts == 1, "Claude was asked only before the change")
        writer.onDeviceOnly = false
        #expect(try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice) == "claude", "and again after it")
    }

    @Test func onDeviceOnlyNeverSendsEmailToCloudForBriefs() async {
        let local = StubEngine("local"), claude = StubEngine("claude")
        local.state = .failing(message: "off")
        let engine = PreferredEngine(local: local, claude: claude, writer: WriterChoice(onDeviceOnly: true))
        await #expect(throws: MailError("off")) {
            _ = try await engine.brief(for: thread("hi"), account: account, today: today)
        }
        #expect(claude.briefs == 0, "onDeviceOnly must never send email text to Claude CLI")
        #expect(await engine.status() == .failing(message: "off"))
    }

    @Test func withTheMacsModelNotReadyNothingWritesAndItSaysSo() async {
        let local = StubEngine("local"), claude = StubEngine("claude")
        local.state = .failing(message: "Apple Intelligence is turned off.")
        let engine = PreferredEngine(local: local, claude: claude, writer: WriterChoice(onDeviceOnly: true))
        #if os(Windows)
        let expectedDraft = MailError("The local AI model on this PC can't draft a reply right now, and Settings keeps drafting on this PC.")
        let expectedAdjust = MailError("Nothing on this PC can change the reply right now. You can still edit it yourself.")
        #else
        let expectedDraft = MailError("The model on this Mac can't draft a reply right now, and Settings keeps drafting on this Mac.")
        let expectedAdjust = MailError("Nothing on this Mac can change the reply right now. You can still edit it yourself.")
        #endif
        await #expect(throws: expectedDraft) {
            try await engine.draft(for: thread("hi"), brief: nil, direction: "yes", voice: voice)
        }
        await #expect(throws: expectedAdjust) {
            try await engine.adjust(draft: "Hi", instruction: "Shorter", for: thread("hi"), voice: voice)
        }
        #expect(claude.drafts == 0 && local.drafts == 0)
    }
}

@Suite struct LocalStabilityAndPriorityTests {
    @Test func oneAtATimeCancelsWaiterAndPrioritizesInteractive() async throws {
        let gate = OneAtATime()
        let log = LockedStrings()
        let holderRelease = AsyncFlag()

        let holder = Task {
            try await gate.run(priority: .background) {
                log.append("holder")
                await holderRelease.wait()
            }
        }
        try await Task.sleep(for: .milliseconds(25))

        let cancelled = Task {
            try await gate.run(priority: .background) {
                log.append("cancelled")
            }
        }
        let bg = Task {
            try await gate.run(priority: .background) {
                log.append("bg")
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        let interactive = Task {
            try await gate.run(priority: .interactive) {
                log.append("interactive")
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        cancelled.cancel()
        await #expect(throws: CancellationError.self) {
            try await cancelled.value
        }

        await holderRelease.signal()
        try await holder.value
        try await bg.value
        try await interactive.value

        #expect(log.values == ["holder", "interactive", "bg"])
    }

    @Test func localTimeoutReleasesGateImmediately() async throws {
        let gate = OneAtATime()
        await #expect(throws: LocalModelError.timedOut) {
            try await gate.run(priority: .background) {
                try await withLocalTimeout(seconds: 0.05) {
                    try await Task.sleep(for: .seconds(10))
                    return "never"
                }
            }
        }
        // Gate is immediately usable after timeout.
        let value = try await gate.run(priority: .interactive) { "ok" }
        #expect(value == "ok")
    }

    @Test func briefFailsFastOnTerminalTimeoutAndInvalidGreedyShape() async {
        let terminal = FakeModel(summary())
        terminal.errorQueue = [LocalModelError.terminal("safety filter", infrastructure: false)]
        let engine1 = LocalModelEngine(model: terminal, now: { today }, busyRetryDelay: .milliseconds(5))
        await #expect(throws: MailError("safety filter")) {
            _ = try await engine1.brief(for: thread("hello"), account: account, today: today)
        }
        #expect(terminal.prompts.count == 1, "terminal errors fail fast without retrying")
        #expect(await engine1.status() == .ready, "per-email guardrail does not trip circuit breaker")

        let timedOut = FakeModel(summary())
        timedOut.errorQueue = [LocalModelError.timedOut]
        let engine2 = LocalModelEngine(model: timedOut, now: { today }, busyRetryDelay: .milliseconds(5))
        await #expect(throws: MailError.self) {
            _ = try await engine2.brief(for: thread("hello"), account: account, today: today)
        }
        #expect(timedOut.prompts.count == 1, "timedOut fails fast without retrying")

        let invalid = FakeModel(["kind": "invalid", "ask": ""])
        let engine3 = LocalModelEngine(model: invalid, now: { today }, busyRetryDelay: .milliseconds(5))
        await #expect(throws: MailError.self) {
            _ = try await engine3.brief(for: thread("hello"), account: account, today: today)
        }
        #expect(invalid.prompts.count == 1, "deterministic greedy invalid shape is not re-run 3x")
    }

    @Test func busyErrorRetriesWithBackoffAndSucceeds() async throws {
        let model = FakeModel(summary())
        model.errorQueue = [LocalModelError.busy("busy")]
        let engine = LocalModelEngine(model: model, now: { today }, busyRetryDelay: .milliseconds(5))
        let brief = try await engine.brief(for: thread("hello"), account: account, today: today)
        #expect(brief.kind == .needsYou)
        #expect(model.prompts.count == 2)
    }

    @Test func consecutiveInfrastructureFailuresTripCircuitAndStopClaudeCascade() async {
        let clock = LockedClock(today)
        let model = FakeModel(summary())
        model.errorQueue = [LocalModelError.timedOut, LocalModelError.timedOut, LocalModelError.timedOut]
        let local = LocalModelEngine(model: model, now: { clock.now }, busyRetryDelay: .milliseconds(5))
        let claude = StubEngine("claude")
        let preferred = PreferredEngine(local: local, claude: claude)

        // First two timeouts are below threshold; third trips the local circuit and must not cascade to Claude.
        _ = try? await local.brief(for: thread("hello"), account: account, today: today)
        _ = try? await local.brief(for: thread("hello"), account: account, today: today)
        #expect(await local.status() == .ready)
        await #expect(throws: MailError.self) {
            _ = try await preferred.brief(for: thread("hello"), account: account, today: today)
        }
        #expect(claude.briefs == 0, "tripped local circuit does not cascade the thread onto Claude")
        // Subsequent inbox threads during the cooldown window must also fail fast rather than cascading onto Claude.
        await #expect(throws: MailError.self) {
            _ = try await preferred.brief(for: thread("second thread"), account: account, today: today)
        }
        #expect(claude.briefs == 0, "subsequent threads while local circuit is tripped must not cascade onto Claude")
        guard case .failing = await local.status() else {
            Issue.record("expected local status to trip to .failing")
            return
        }
        // Cooldown expires cleanly.
        clock.advance(LocalEngineState.failingWindow + 1)
        #expect(await local.status() == .ready)
    }

    @Test func briefSkipsDatesSessionWhenNoDateCuesExist() async throws {
        let model = FakeModel(summary())
        let engine = LocalModelEngine(model: model, now: { today })
        _ = try await engine.brief(for: thread("Hi Alex, just checking in on how you are doing."), account: account, today: today)
        _ = try await engine.brief(for: thread("Hi Alex, can you send the drafts by Friday?"), account: account, today: today)
        #expect(model.extractDatesFlags == [false, true])
    }

    @Test func preferredEngineBriefDoesNotFallBackOnCancellation() async {
        let local = StubEngine("local"), claude = StubEngine("claude")
        local.briefError = CancellationError()
        let preferred = PreferredEngine(local: local, claude: claude)
        await #expect(throws: CancellationError.self) {
            _ = try await preferred.brief(for: thread("hello"), account: account, today: today)
        }
        #expect(claude.briefs == 0)
    }
}

private final class LockedStrings: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func append(_ s: String) { lock.withLock { items.append(s) } }
    var values: [String] { lock.withLock { items } }
}

private final class LockedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

private actor AsyncFlag {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if signaled { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func signal() {
        signaled = true
        let list = waiters
        waiters.removeAll()
        for waiter in list { waiter.resume() }
    }
}
