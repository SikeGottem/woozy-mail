// Tests signatures: the store (old files still load, other keys survive), the text rules, and a signature going under a new email, reply and forward, swapping with From, never doubling, and standing in for the model's own sign-off.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore
import WoozyMailIMAP
import WoozyMailOutlook

private let sigA = "Alex Chen\nDesigner, Example Studio"
private let sigB = "Alex\nNorthfield tutor"
private let nadia = "\(SampleMailService.freelance.id)/nadia"

private func tempHome() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-sig-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@MainActor
private func make() async -> (AppModel, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let model = AppModel(service: sample, calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.autoDraft = false
    model.apply(sample.current)
    await model.loadAccounts()
    return (model, sample)
}

private func count(_ part: String, in text: String) -> Int { text.components(separatedBy: part).count - 1 }

@Suite struct SignatureStoreTests {
    @Test func aFileWithoutSignaturesStillLoads() throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"gmail":{"accounts":[{"email":"a@example.com","label":"Work","colorIndex":1}]}}"#.utf8).write(to: OutlookAccounts.file(home: home))
        #expect(SignatureStore(home: home).all().isEmpty)
        #expect(SignatureStore(home: home).signature(for: "a@example.com") == nil)
        // No file at all is the same.
        #expect(SignatureStore(home: tempHome()).all().isEmpty)
    }

    @Test func aSignatureIsKeptByAddressAndClearedByBlank() throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let store = SignatureStore(home: home)
        try store.set("  Alex Chen  \r\nDesigner\n\n", for: "Alex@Example.com")
        #expect(store.signature(for: "alex@example.com") == "Alex Chen\nDesigner")
        try store.set("   ", for: "alex@example.com")
        #expect(store.signature(for: "alex@example.com") == nil)
    }

    @Test func aSignatureSurvivesRenamesAndNewColoursOnEveryKindOfAccount() throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try OutlookAccounts.save(OutlookSettings(clientID: "", tenant: "organizations",
                                                 accounts: [.init(email: "o@example.com", label: "Uni", colorIndex: 1)]), home: home)
        try IMAPAccounts.upsert(IMAPAccountSettings(email: "i@example.com", label: "Studio",
                                                    imap: ServerSettings(host: "imap.example.com", port: 993, security: .tls, username: "i@example.com"),
                                                    smtp: ServerSettings(host: "smtp.example.com", port: 465, security: .tls, username: "i@example.com")), home: home)
        let store = SignatureStore(home: home)
        for id in ["g@example.com", "o@example.com", "i@example.com"] { try store.set("Sig for \(id)", for: id) }
        try MailAccounts.setGmail("g@example.com", label: "Freelance", colorIndex: 3, home: home)
        try MailAccounts.setGmail("g@example.com", hidden: true, home: home)
        try OutlookAccounts.update(email: "o@example.com", label: "Northfield", colorIndex: 2, home: home)
        var imap = IMAPAccounts.load(home: home)[0]
        imap.label = "Renamed"; imap.colorIndex = 4
        try IMAPAccounts.upsert(imap, home: home)
        try IMAPAccounts.remove(email: "nobody@example.com", home: home)
        #expect(store.all().count == 3)
        #expect(store.signature(for: "o@example.com") == "Sig for o@example.com")
        // And the accounts are still what they were.
        #expect(OutlookAccounts.configured(home: home).first?.label == "Northfield")
    }
}

@Suite struct SignatureTextTests {
    @Test func attachingTwiceAddsItOnce() {
        let once = SignatureText.attach("Hi Sam,\n\nThanks.", signature: sigA)
        #expect(once == "Hi Sam,\n\nThanks.\n\n-- \n\(sigA)")
        #expect(SignatureText.attach(once, signature: sigA) == once)
        #expect(SignatureText.attach("anything", signature: nil) == "anything")
        #expect(SignatureText.attach("", signature: sigA) == "\n\n-- \n\(sigA)")
    }

    @Test func aSignatureAloneIsNoWords() {
        #expect(!SignatureText.hasWords("\n\n-- \n\(sigA)", signature: sigA))
        #expect(SignatureText.hasWords("Hi\n\n-- \n\(sigA)", signature: sigA))
        // One the user changed is theirs: it counts as written.
        #expect(SignatureText.hasWords("\n\n-- \nAlex C", signature: sigA))
    }

    @Test func theModelsNameGivesWayToTheSignatureInEitherShape() {
        let profile = VoiceProfile(name: "Alex", fullName: "Alex Chen", casualSignOff: "Cheers,\nAlex C", formalSignOff: "Kind Regards,\nAlex")
        let two = SignatureText.finish("Hi Nadia,\n\nFriday works.\n\nCheers,\nAlex C", signature: sigA, profile: profile)
        #expect(two == "Hi Nadia,\n\nFriday works.\n\nCheers,\n\n-- \n\(sigA)")
        let one = SignatureText.finish("Hi Nadia,\n\nFriday works.\n\nCheers, Alex C", signature: sigA, profile: profile)
        #expect(one == two)
        // A sign-off learned from past mail, not in the profile, takes the same shape.
        let learned = SignatureText.finish("Hi Nadia,\n\nFriday works.\n\nBest,\nAx", signature: sigA, profile: profile)
        #expect(learned == "Hi Nadia,\n\nFriday works.\n\nBest,\n\n-- \n\(sigA)")
        // No signature: the draft is exactly as written.
        #expect(SignatureText.finish("Hi,\n\nYes.\n\nCheers,\nAlex C", signature: nil, profile: profile) == "Hi,\n\nYes.\n\nCheers,\nAlex C")
        // A last paragraph that is a sentence of the reply is never cut.
        let sentence = SignatureText.finish("Hi Nadia,\n\nFriday works.\n\nThanks,\nsee you then.", signature: sigA, profile: profile)
        #expect(sentence.contains("see you then."))
        // Run twice, still one signature.
        #expect(SignatureText.finish(two, signature: sigA, profile: profile) == two)
    }

    @Test func swappingChangesOnlyTheBlockThatWasPutThere() {
        let text = "Hi\n\n-- \n\(sigA)"
        #expect(SignatureText.swap(text, from: sigA, to: sigB) == "Hi\n\n-- \n\(sigB)")
        #expect(SignatureText.swap(text, from: sigA, to: nil) == "Hi")
        #expect(SignatureText.swap("Hi\n\n-- \nAlex C", from: sigA, to: sigB) == "Hi\n\n-- \nAlex C", "an edited signature stays")
        #expect(SignatureText.swap("Hi there", from: nil, to: sigB) == "Hi there")
        #expect(SignatureText.swap("", from: nil, to: sigB) == "\n\n-- \n\(sigB)")
    }
}

@MainActor
@Suite struct SignatureComposeTests {
    @Test func aNewEmailOpensWithTheSignatureAndSwapsWithFrom() async {
        let (model, _) = await make()
        let freelance = SampleMailService.freelance.id, personal = SampleMailService.personal.id
        model.signature = { $0 == freelance ? sigA : $0 == personal ? sigB : nil }
        model.compose.discard()
        model.compose.accountID = freelance
        model.startCompose()
        for _ in 0..<200 where model.compose.body.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.compose.body == "\n\n-- \n\(sigA)")
        #expect(model.compose.isEmpty, "the signature alone is not an email being written")
        #expect(model.compose.blocker != nil)
        model.compose.signIfBare()
        #expect(count("-- \n", in: model.compose.body) == 1, "never added twice")
        model.compose.to = "sam@example.com"; model.compose.subject = "Hello"
        #expect(model.compose.blocker == "Write something first.")
        model.compose.body = "Hi Sam,\n\nSee you Thursday." + model.compose.body
        model.compose.accountID = personal
        #expect(model.compose.body == "Hi Sam,\n\nSee you Thursday.\n\n-- \n\(sigB)")
        // Edited by hand: switching From no longer touches it.
        model.compose.body = model.compose.body.replacingOccurrences(of: "Northfield tutor", with: "Tutor, my way")
        model.compose.accountID = freelance
        #expect(model.compose.body.hasSuffix("Tutor, my way"))
        #expect(count("-- \n", in: model.compose.body) == 1)
    }

    @Test func aForwardCarriesTheSignatureAboveTheForwardedText() async {
        let (model, _) = await make()
        model.signature = { _ in sigA }
        model.open(nadia)
        model.forward()
        let body = model.compose.body
        #expect(body.hasPrefix("\n\n-- \n\(sigA)\n\n\(ForwardText.marker)"))
        #expect(count("-- \n", in: body) == 1)
        #expect(model.compose.hasWords, "a plain forward still has its forwarded text")
        #expect(model.compose.blocker != "Write something first.")
    }

    @Test func noSignatureMeansNothingChanges() async {
        let (model, _) = await make()
        model.startCompose()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.compose.body.isEmpty)
    }
}

@MainActor
@Suite struct SignatureReplyTests {
    @Test func aReplyOpensWithTheSignatureAndIsNotSendableOrKeptUntilWordsAreIn() async {
        let (model, sample) = await make()
        model.signature = { _ in sigA }
        model.open(nadia)
        model.startDraft()
        #expect(model.draft.text == "\n\n-- \n\(sigA)")
        #expect(!model.canSend && !model.draftIsDirty)
        model.closePane()
        #expect(!model.hasKeptDraft(nadia), "an untouched signature is not a kept reply")
        model.startDraft()
        #expect(count("-- \n", in: model.draft.text) == 1)
        model.draft.text = "Hi Nadia,\n\nYes." + model.draft.text
        #expect(model.canSend)
        model.closePane()
        #expect(model.hasKeptDraft(nadia))
        // Reopened: still exactly one.
        model.startDraft()
        #expect(count("-- \n", in: model.draft.text) == 1)
        #expect(sample.sentReplies.isEmpty, "nothing was sent")
    }

    @Test func aDraftWithASignatureEndsWithExactlyOneSignOff() async {
        let (model, _) = await make()
        model.signature = { _ in sigA }
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        let text = model.draft.text
        #expect(count("Cheers,", in: text) == 1)
        #expect(!text.split(separator: "\n").contains("Alex C"), "the model's name block is gone")
        #expect(text.hasSuffix("Cheers,\n\n-- \n\(sigA)"))
        #expect(count("-- \n", in: text) == 1)
        #expect(model.isUntouchedMachineDraft)
        // Changing it keeps the one signature and the one sign-off.
        await model.adjustDraft("Shorter")
        #expect(count("-- \n", in: model.draft.text) == 1 && count("Cheers,", in: model.draft.text) <= 1)
        #expect(!model.draft.text.split(separator: "\n").contains("Alex C"))
    }

    @Test func withNoSignatureTheDraftKeepsTheModelsSignOff() async {
        let (model, _) = await make()
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        #expect(model.draft.text.contains("Alex C"))
        #expect(!model.draft.text.contains("-- \n"))
    }

    @Test func aReplyWrittenAheadIsShownAndOpenedSignedOnce() async {
        let (model, _) = await make()
        model.signature = { _ in sigA }
        model.predrafting = true
        model.schedulePredrafts()
        for _ in 0..<400 where model.predrafts[nadia] == nil || model.predraftTask != nil { try? await Task.sleep(for: .milliseconds(5)) }
        model.open(nadia)
        let card = model.row(nadia).flatMap { model.waitingReply(for: $0) }
        #expect(card?.text.hasSuffix("\n\n-- \n\(sigA)") == true)
        model.startDraft()
        #expect(count("-- \n", in: model.draft.text) == 1)
        #expect(!model.draft.text.split(separator: "\n").contains("Alex C"))
        model.closePane()
        model.startDraft()
        #expect(count("-- \n", in: model.draft.text) == 1)
    }
}
