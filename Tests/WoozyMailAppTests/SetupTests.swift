// Tests whose-mail-this-is: what a name suggests, how the profile is saved and read, how it reaches the prompts, and the first-launch card.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailIMAP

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

@MainActor
@Suite struct FTUEAndSettingsTests {
    private func makeModel(saved: URL, suiteName: String? = nil) -> (AppModel, () -> VoiceProfile?, UserDefaults?) {
        let defaults = suiteName.flatMap { UserDefaults(suiteName: $0) }
        if let suiteName { defaults?.removePersistentDomain(forName: suiteName) }
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow }, defaults: defaults)
        model.profileURL = saved
        final class Box { var used: VoiceProfile? }
        let box = Box()
        model.useProfile = { box.used = $0 }
        model.currentProfile = { box.used ?? .sample }
        return (model, { box.used }, defaults)
    }

    @Test func ftueSevenStepNavigationTracksProgressAndVisitedSteps() {
        var state = SetupState(.sample, canCancel: false)
        #expect(FTUEStep.allCases.count == 7)
        #expect(state.step == .welcome)
        #expect(state.visitedSteps == [.welcome])
        #expect(abs(state.progressFraction - (1.0 / 7.0)) < 0.0001)

        // Stepping back from Step 1 stays on Welcome.
        state.previousStep()
        #expect(state.step == .welcome)
        #expect(state.visitedSteps == [.welcome])

        // Advance sequentially across all 7 steps.
        let expectedOrder: [FTUEStep] = [.accounts, .voice, .look, .workspace, .focus, .ready]
        for (idx, expected) in expectedOrder.enumerated() {
            state.advanceStep()
            #expect(state.step == expected)
            #expect(state.visitedSteps.contains(expected))
            let expectedProgress = Double(idx + 2) / 7.0
            #expect(abs(state.progressFraction - expectedProgress) < 0.0001)
        }
        #expect(state.visitedSteps == Set(FTUEStep.allCases))
        #expect(abs(state.progressFraction - 1.0) < 0.0001)

        // Advancing past the last step stays on All Set.
        state.advanceStep()
        #expect(state.step == .ready)

        // Stepping back moves one step earlier.
        state.previousStep()
        #expect(state.step == .focus)
        #expect(abs(state.progressFraction - (6.0 / 7.0)) < 0.0001)

        // Direct jump updates step and records visited.
        var fresh = SetupState(.sample, canCancel: true)
        fresh.jumpToStep(.workspace)
        #expect(fresh.step == .workspace)
        #expect(fresh.visitedSteps == [.welcome, .workspace])
        #expect(abs(fresh.progressFraction - (5.0 / 7.0)) < 0.0001)
    }

    @Test func restartFTUELaunchesFromStepOnePreFilledAndTransitionsFromSettings() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        var saved = VoiceProfile.suggested(fullName: "Priya Raman")
        saved.casualSignOff = "Best,\nPriya"
        saved.formalSignOff = "Warm regards,\nPriya Raman"
        saved.style = "Direct and crisp."
        try saved.save(to: file)

        let (model, used, _) = makeModel(saved: file)
        model.loadProfile(macUserName: "Ignored")
        #expect(model.setup == nil)
        #expect(used() == saved)

        // Open Settings on a non-default tab first, then transition directly into FTUE replay.
        model.openSetup(page: .appearance)
        #expect(model.setup?.showsThemes == true)
        #expect(!model.isFTUEOpen)

        model.restartFTUE()
        let ftue = try #require(model.setup)
        #expect(model.isFTUEOpen)
        #expect(ftue.showsThemes == false)
        #expect(ftue.step == .welcome)
        #expect(ftue.canCancel == true)
        #expect(ftue.isRestarted == true)
        #expect(ftue.visitedSteps == [.welcome])
        #expect(ftue.fullName == "Priya Raman")
        #expect(ftue.casual == "Best, Priya")
        #expect(ftue.formal == "Warm regards, Priya Raman")
        #expect(ftue.style == "Direct and crisp.")

        // Cancelling a restarted FTUE closes cleanly without altering the saved profile.
        model.setup?.fullName = "Unsaved Edit"
        model.cancelSetup()
        #expect(model.setup == nil)
        #expect(!model.isFTUEOpen)
        #expect(VoiceProfile.load(from: file) == saved)
        #expect(used() == saved)
    }

    @Test func completeFTUESavesProfileRecordsCompletionAndCloses() throws {
        let file = tempFile()
        let suite = "woozy-mail-ftue-test-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let (model, used, defaults) = makeModel(saved: file, suiteName: suite)
        model.loadProfile(macUserName: "")
        #expect(model.isFTUEOpen)
        #expect(model.setup?.canSave == false)

        // Attempting to complete first-launch FTUE without a name jumps back to Step 3 (Voice) and stays open.
        model.ftueGo(to: .ready)
        #expect(model.setup?.step == .ready)
        model.completeFTUE()
        #expect(model.isFTUEOpen)
        #expect(model.setup?.step == .voice)
        #expect(VoiceProfile.load(from: file) == nil)
        #expect(defaults?.bool(forKey: "ftue.completed") == false)

        // Filling in name and completing saves profile, records completion flag, and closes FTUE.
        model.setup?.fullName = "Nadia Okafor"
        model.setup?.nameChanged()
        model.applyToneStarter(ToneStarter.all[1])
        model.ftueGo(to: .ready)
        model.completeFTUE()

        #expect(model.setup == nil)
        #expect(!model.isFTUEOpen)
        #expect(defaults?.bool(forKey: "ftue.completed") == true)
        let persisted = try #require(VoiceProfile.load(from: file))
        #expect(persisted.fullName == "Nadia Okafor")
        #expect(persisted.casualSignOff == "Cheers,\nNadia O")
        #expect(persisted.style == ToneStarter.all[1].styleText)
        #expect(used() == persisted)
    }

    @Test func settingsSearchCatalogMatchesAcrossAllPages() {
        #expect(SettingsSearchCatalog.search("").isEmpty)
        #expect(SettingsSearchCatalog.search("   \n  ").isEmpty)

        // Every SettingsPage has at least one indexed entry.
        let indexedPages = Set(SettingsSearchCatalog.all.map(\.page))
        for page in SettingsPage.allCases {
            #expect(indexedPages.contains(page), "SettingsSearchCatalog should include entries for \(page.title)")
        }

        // Targeted queries match the expected page for every tab.
        let expectations: [(query: String, page: SettingsPage)] = [
            ("quiet hours", .general),
            ("dock badge", .general),
            ("gmail", .accounts),
            ("undo send", .mail),
            ("trackers", .mail),
            ("snooze", .mail),
            ("second time zone", .calendar),
            ("weekends", .calendar),
            ("kanban", .tasks),
            ("tree", .tasks),
            ("sign-off", .writing),
            ("snippets", .writing),
            ("accent", .appearance),
            ("wallpaper", .appearance),
            ("keybindings", .shortcuts),
        ]
        for (query, expectedPage) in expectations {
            let results = SettingsSearchCatalog.search(query)
            #expect(!results.isEmpty, "Expected search results for '\(query)'")
            #expect(results.contains { $0.page == expectedPage }, "Expected '\(query)' to match page \(expectedPage.title)")
        }

        // Multi-word search requires every token to match.
        #expect(!SettingsSearchCatalog.search("undo send").isEmpty)
        #expect(SettingsSearchCatalog.search("undo nonexistenttoken").isEmpty)

        // Title-prefix matches rank ahead of keyword/subtitle-only matches.
        let quietResults = SettingsSearchCatalog.search("quiet")
        #expect(quietResults.first?.id == "general-quiet-hours")
    }

    @Test func setupHealthSummaryComputesReadinessAccurately() async {
        let file = tempFile()
        let (model, _, _) = makeModel(saved: file)

        // 1. No accounts loaded and blank voice name -> 2 core areas need attention.
        model.setup = SetupState(VoiceProfile.suggested(fullName: ""), canCancel: false)
        let incomplete = SetupHealthSummary.evaluate(model: model)
        #expect(incomplete.totalCount == 5)
        #expect(!incomplete.allCoreReady)
        #expect(incomplete.items.first(where: { $0.id == "accounts" })?.status == .needsAttention)
        #expect(incomplete.items.first(where: { $0.id == "voice" })?.status == .needsAttention)
        #expect(incomplete.headline == "2 setup steps need attention")

        // 2. Add voice name -> only accounts needs attention.
        model.setup?.fullName = "Alex Chen"
        let oneMissing = SetupHealthSummary.evaluate(model: model)
        #expect(!oneMissing.allCoreReady)
        #expect(oneMissing.items.first(where: { $0.id == "voice" })?.status == .ready)
        #expect(oneMissing.items.first(where: { $0.id == "accounts" })?.status == .needsAttention)
        #expect(oneMissing.headline == "1 setup step needs attention")

        // 3. Load sample accounts -> all 5 areas ready.
        await model.loadAccounts()
        model.setAccent("#C2410C")
        let allReady = SetupHealthSummary.evaluate(model: model)
        #expect(allReady.allCoreReady)
        #expect(allReady.readyCount == allReady.totalCount)
        #expect(allReady.headline == "Everything is set up")
        #expect(allReady.items.first(where: { $0.id == "accounts" })?.detail.contains("connected") == true)
        #expect(allReady.items.first(where: { $0.id == "look" })?.detail.contains("Custom accent") == true)

        // 4. Turning off both undo send and tracker blocking makes Focus optional while core remains ready.
        model.preferences.undoSendSeconds = 0
        model.preferences.blockTrackers = false
        let withOptional = SetupHealthSummary.evaluate(model: model)
        #expect(withOptional.allCoreReady)
        #expect(withOptional.readyCount == 4)
        #expect(withOptional.items.first(where: { $0.id == "focus" })?.status == .optional)
        #expect(withOptional.headline == "4 of 5 areas ready")
    }

    @Test func ftuePersistsAndResumesStepVisitedVoiceDraftAndAccountsModelAcrossRelaunch() throws {
        let file = tempFile()
        let suite = "woozy-mail-ftue-resume-\(UUID().uuidString)"
        let accountsHome = file.deletingLastPathComponent()
        defer {
            try? FileManager.default.removeItem(at: accountsHome)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let (first, _, defaults) = makeModel(saved: file, suiteName: suite)
        first.loadProfile(macUserName: "Priya Raman")
        first.ftueNext() // -> .accounts
        #expect(first.setup?.step == .accounts)
        #expect(defaults?.object(forKey: "ftue.step") as? Int == FTUEStep.accounts.rawValue)

        // Relaunch while on `.accounts` restores step, visited, and initializes `accountsSettingsModel()`.
        let (resumedAccounts, _, _) = makeModel(saved: file, suiteName: nil)
        let reusedDefaults = try #require(UserDefaults(suiteName: suite))
        let resumedAtAccounts = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow }, defaults: reusedDefaults)
        resumedAtAccounts.profileURL = file
        resumedAtAccounts.useProfile = { _ in }
        var madeAccountsModel = false
        resumedAtAccounts.makeAccountsSettings = {
            madeAccountsModel = true
            return MailAccountsModel(home: accountsHome, passwords: InMemoryPasswordStore(), services: .offline(home: accountsHome))
        }
        resumedAtAccounts.loadProfile(macUserName: "Ignored")
        #expect(resumedAtAccounts.setup?.step == .accounts)
        #expect(resumedAtAccounts.setup?.visitedSteps == [.welcome, .accounts])
        #expect(madeAccountsModel, "resuming on .accounts initializes accountsSettingsModel")
        _ = resumedAccounts

        // Edit voice fields on Step 3 and advance to Step 4; relaunch preserves edited voice draft.
        resumedAtAccounts.ftueGo(to: .voice)
        resumedAtAccounts.setup?.fullName = "Nadia Okafor"
        resumedAtAccounts.setup?.casual = "Best, Nad"
        resumedAtAccounts.setup?.casualTouched = true
        resumedAtAccounts.setup?.formal = "Warm regards, Nadia"
        resumedAtAccounts.setup?.formalTouched = true
        resumedAtAccounts.setup?.style = "Crisp and warm."
        resumedAtAccounts.ftueNext() // -> .look
        #expect(resumedAtAccounts.setup?.step == .look)

        let relaunched = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow }, defaults: reusedDefaults)
        relaunched.profileURL = file
        relaunched.useProfile = { _ in }
        relaunched.loadProfile(macUserName: "Other Name")
        #expect(relaunched.setup?.step == .look)
        #expect(relaunched.setup?.visitedSteps.contains(.voice) == true)
        #expect(relaunched.setup?.visitedSteps.contains(.look) == true)
        #expect(relaunched.setup?.fullName == "Nadia Okafor")
        #expect(relaunched.setup?.casual == "Best, Nad")
        #expect(relaunched.setup?.formal == "Warm regards, Nadia")
        #expect(relaunched.setup?.style == "Crisp and warm.")

        // Completing FTUE clears in-progress step, visited, and draft keys.
        relaunched.completeFTUE()
        #expect(relaunched.setup == nil)
        #expect(reusedDefaults.object(forKey: "ftue.step") == nil)
        #expect(reusedDefaults.object(forKey: "ftue.visited") == nil)
        #expect(reusedDefaults.object(forKey: "ftue.draft.fullName") == nil)
        #expect(reusedDefaults.bool(forKey: "ftue.completed") == true)
    }

    @Test func skipFTUEOnWelcomeSavesProfileAndClosesOrRedirectsWhenEmpty() throws {
        let file = tempFile()
        let suite = "woozy-mail-ftue-skip-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        // Empty mac user name -> skipFTUE jumps to .voice with validation toast and stays open.
        let (emptyModel, emptyUsed, defaults) = makeModel(saved: file, suiteName: suite)
        emptyModel.loadProfile(macUserName: "")
        emptyModel.skipFTUE()
        #expect(emptyModel.isFTUEOpen)
        #expect(emptyModel.setup?.step == .voice)
        #expect(emptyModel.toast?.text.contains("name") == true)
        #expect(emptyUsed() == nil)
        #expect(VoiceProfile.load(from: file) == nil)

        // Valid suggested profile -> skipFTUE saves, marks completed, clears progress keys, closes FTUE, and shows toast.
        let (model, used, _) = makeModel(saved: file, suiteName: suite)
        model.loadProfile(macUserName: "Priya Raman")
        model.ftueNext()
        model.ftueBack()
        model.skipFTUE()
        #expect(model.setup == nil)
        #expect(used()?.fullName == "Priya Raman")
        #expect(VoiceProfile.load(from: file)?.fullName == "Priya Raman")
        #expect(defaults?.bool(forKey: "ftue.completed") == true)
        #expect(defaults?.object(forKey: "ftue.step") == nil)
        #expect(model.toast?.text == "Setup skipped — you can customize anytime in Settings.")
    }

    @Test func restartFTUEDuringRequiredFirstLaunchStaysNonCancellableAtWelcome() {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (model, _, _) = makeModel(saved: file)
        model.loadProfile(macUserName: "Priya Raman")
        model.ftueGo(to: .workspace)
        model.setup?.fullName = "Priya Edited"

        model.restartFTUE()
        #expect(model.isFTUEOpen)
        #expect(model.setup?.step == .welcome)
        #expect(model.setup?.canCancel == false, "required first-launch setup must never become cancellable")
        #expect(model.setup?.isRestarted == false, "must not downgrade into replay mode")
        #expect(model.setup?.fullName == "Priya Edited", "must not overwrite in-progress name with sample fallback")
    }

    @Test func replayModeValidatesClearedVoiceFieldsInsteadOfSilentlyClaimingUpdated() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let saved = VoiceProfile.suggested(fullName: "Priya Raman")
        try saved.save(to: file)

        let (model, used, _) = makeModel(saved: file)
        model.loadProfile(macUserName: "Ignored")
        model.restartFTUE()
        #expect(model.setup?.isRestarted == true)

        model.ftueGo(to: .voice)
        model.setup?.fullName = "   "
        model.ftueGo(to: .ready)
        model.completeFTUE()

        #expect(model.isFTUEOpen, "FTUE must stay open when required voice fields were cleared in replay mode")
        #expect(model.setup?.step == .voice)
        #expect(model.toast?.text.contains("name") == true)
        #expect(VoiceProfile.load(from: file) == saved)
        #expect(used() == saved)
    }

    @Test func diskWriteFailureKeepsSetupOpenAndShowsToast() throws {
        // Place a regular file where the parent directory would be so `profile.save(to:)` deterministically fails with ENOTDIR.
        let blockingFile = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-setup-blocker-\(UUID().uuidString)")
        try Data("not a directory".utf8).write(to: blockingFile)
        defer { try? FileManager.default.removeItem(at: blockingFile) }
        let unwritableProfile = blockingFile.appendingPathComponent("profile.json")

        let (model, used, _) = makeModel(saved: unwritableProfile)
        model.loadProfile(macUserName: "Priya Raman")
        model.saveSetup()
        #expect(model.setup != nil, "saveSetup must keep modal open when disk write fails")
        #expect(model.toast?.text.hasPrefix("Couldn't save that:") == true)
        #expect(used() == nil)

        model.ftueGo(to: .ready)
        model.completeFTUE()
        #expect(model.setup != nil, "completeFTUE must keep modal open when disk write fails")
        #expect(model.toast?.text.hasPrefix("Couldn't save that:") == true)
        #expect(used() == nil)
    }

    @Test func corruptProfileJSONRecoversIntoFirstLaunchFTUE() throws {
        let file = tempFile()
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        try Data("{not valid json!!!".utf8).write(to: file)
        let (model, used, _) = makeModel(saved: file)
        model.loadProfile(macUserName: "Priya Raman")
        #expect(model.isFTUEOpen)
        #expect(model.setup?.canCancel == false)
        #expect(model.setup?.fullName == "Priya Raman")
        #expect(used() == nil)
    }
}
