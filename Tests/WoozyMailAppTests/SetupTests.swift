// Tests whose-mail-this-is: what a name suggests, how the profile is saved and read, how it reaches the prompts, and the first-launch card.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

private func tempFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-setup-tests-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("profile.json")
}

@Suite struct ProfileTests {
    @Test func aNameSuggestsTheRest() {
        let two = VoiceProfile.suggested(fullName: "Priya Raman")
        #expect(two.name == "Priya" && two.fullName == "Priya Raman")
        #expect(two.casualSignOff == "Cheers,\nPriya R" && two.formalSignOff == "Kind Regards,\nPriya")
        let one = VoiceProfile.suggested(fullName: "Priya")
        #expect(one.casualSignOff == "Cheers,\nPriya", "one name has no initial to add")
        let three = VoiceProfile.suggested(fullName: "  Jean  Luc   Picard ")
        #expect(three.name == "Jean" && three.fullName == "Jean Luc Picard" && three.casualSignOff == "Cheers,\nJean P")
    }

    @Test func theNameGoesIntoPromptsWrittenOnce() {
        let who = VoiceProfile.suggested(fullName: "Priya Raman")
        #expect(who.fill("You write for {me-full}. {me}'s note says what to say, like {me-like}.")
                == "You write for Priya Raman. Priya's note says what to say, like someone capable and friendly.")
        #expect(who.guidance.contains(#"Sign off "Cheers,\nPriya R" for people Priya knows"#))
        #expect(who.guidance.hasSuffix("Never promise a date or fact that is not in the thread or the chosen direction."))
    }

    @Test func aSignedNameIsKnownInItsThreeForms() {
        let who = VoiceProfile.suggested(fullName: "Priya Raman")
        for line in ["Priya", "priya r", "Priya Raman", "PRIYA R."] { #expect(who.signs(line), "\(line)") }
        for line in ["Priyanka", "Raman", "", "Alex"] { #expect(!who.signs(line), "\(line)") }
    }

    @Test func aProfileIsSavedPrivatelyAndReadBack() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(VoiceProfile.load(from: file) == nil)
        var who = VoiceProfile.suggested(fullName: "Priya Raman")
        who.style = "Short. Dry."
        try who.save(to: file)
        #expect(VoiceProfile.load(from: file) == who)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.int16Value == 0o600)
        // A file with only a name still reads, with the plain rest.
        try Data(#"{"name":"Sam"}"#.utf8).write(to: file)
        let bare = try #require(VoiceProfile.load(from: file))
        #expect(bare.fullName == "Sam" && bare.casualSignOff == "Cheers,\nSam" && bare.style == VoiceProfile.plainStyle)
        // One with no name is no profile at all, so the app asks.
        try Data(#"{"name":"  "}"#.utf8).write(to: file)
        #expect(VoiceProfile.load(from: file) == nil)
    }
}

@MainActor
@Suite struct SetupCardTests {
    private func model(saved: URL) -> (AppModel, () -> VoiceProfile?) {
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
        model.profileURL = saved
        final class Box { var used: VoiceProfile? }
        let box = Box()
        // The profile every draft uses is one shared thing; these tests take it here instead of setting it.
        model.useProfile = { box.used = $0 }
        model.currentProfile = { box.used ?? .sample }
        return (model, { box.used })
    }

    @Test func theFirstLaunchAsksWithThisMacsNameFilledIn() {
        let file = tempFile()
        let (model, used) = model(saved: file)
        model.loadProfile(macUserName: "Priya Raman")
        let setup = try! #require(model.setup)
        #expect(setup.fullName == "Priya Raman" && setup.casual == "Cheers, Priya R" && setup.formal == "Kind Regards, Priya")
        #expect(!setup.canCancel, "there is nothing to go back to yet")
        #expect(used() == nil, "nothing is used until it is saved")
        #expect(!model.handle(.j, typing: false), "no list key acts behind the card")
    }

    @Test func savingKeepsItAndTheNextLaunchDoesNotAsk() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (model, used) = model(saved: file)
        model.loadProfile(macUserName: "Priya Raman")
        model.setup?.casual = "Thanks, P"
        model.setup?.casualTouched = true
        model.setup?.fullName = "Priya R. Raman"
        model.setup?.nameChanged()
        #expect(model.setup?.casual == "Thanks, P", "a sign-off typed by hand does not follow the name")
        #expect(model.setup?.formal == "Kind Regards, Priya")
        model.saveSetup()
        #expect(model.setup == nil)
        #expect(used()?.casualSignOff == "Thanks,\nP" && used()?.name == "Priya")
        #expect(VoiceProfile.load(from: file)?.fullName == "Priya R. Raman")

        let (again, usedAgain) = self.model(saved: file)
        again.loadProfile(macUserName: "Someone Else")
        #expect(again.setup == nil)
        #expect(usedAgain()?.fullName == "Priya R. Raman")
    }

    @Test func itCannotBeSavedWithoutANameAndCanBeReopenedAndCancelled() {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (model, used) = model(saved: file)
        model.loadProfile(macUserName: "")
        #expect(model.setup?.canSave == false)
        model.saveSetup()
        #expect(model.setup != nil && used() == nil)
        model.cancelSetup()
        #expect(model.setup != nil, "the first time there is no cancel")
        model.setup?.fullName = "Sam"
        model.setup?.nameChanged()
        model.saveSetup()
        #expect(model.setup == nil && used()?.name == "Sam")

        model.openSetup()
        #expect(model.setup?.canCancel == true && model.setup?.fullName == "Sam")
        model.setup?.fullName = "Changed"
        model.cancelSetup()
        #expect(model.setup == nil && used()?.name == "Sam", "cancel keeps what was saved")
    }

    @Test func aSignOffIsTypedOnOneLineAndKeptOnTwo() {
        #expect(SetupState.twoLines("Cheers, Alex C") == "Cheers,\nAlex C")
        #expect(SetupState.twoLines("  Best  ") == "Best")
        #expect(SetupState.twoLines("Thanks,") == "Thanks,")
        #expect(SetupState.oneLine("Kind Regards,\nAlex") == "Kind Regards, Alex")
    }
}
