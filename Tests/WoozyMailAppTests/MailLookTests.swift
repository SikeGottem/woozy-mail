// Tests the words and small rules behind the mail side's look: the list's footer line, a toast's tone dot, the command bar's groups and key caps, the key sheet's caps, and tidied address lists.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@Suite struct MailLookTests {
    @Test func footerIsOneSentenceWithTheCheckedPartApart() {
        let now = snapshotNow
        let words = Words.listFooter(sample: true, live: ["Sorted up to 2:02 pm"], checked: now.addingTimeInterval(-20), now: now)
        #expect(words.lead == "Sample data, sorted up to 2:02 pm")
        #expect(words.checked == "checked just now")
        #expect(words.late == false)

        let real = Words.listFooter(sample: false, live: ["Sorted up to 2:02 pm"], checked: now.addingTimeInterval(-16 * 60), now: now)
        #expect(real.lead == "Sorted up to 2:02 pm")
        #expect(real.checked == "checked 16 min ago")
        #expect(real.late)

        let alone = Words.listFooter(sample: false, live: [], checked: now, now: now)
        #expect(alone.lead.isEmpty)
        #expect(alone.checked == "Checked just now", "the first word of the line keeps its capital")

        let offline = Words.listFooter(sample: true, live: [], checked: nil, now: now)
        #expect(offline.lead == "Sample data" && offline.checked == nil)
    }

    @Test func toastsSayHowTheyWentWithTheirDot() {
        #expect(ToastTone.of("Archived Nadia's email") == .done)
        #expect(ToastTone.of("Task added: Send Nadia the posts") == .done)
        #expect(ToastTone.of("Couldn't undo: no network") == .failed)
        #expect(ToastTone.of("Not sent: offline. Your reply is kept.") == .failed)
        #expect(ToastTone.of("Not snoozed: the file is locked") == .failed)
        #expect(ToastTone.of("Send or discard the email you're writing first.") == .note)
        #expect(ToastTone.of("Sending to maren@example.com") == .note)
    }

    @Test func commandHintsBecomeOneCapPerKeyOnlyWhenTheyAreKeys() {
        #expect(CommandHint.caps("⌘R") == ["⌘", "R"])
        #expect(CommandHint.caps("T") == ["T"])
        #expect(CommandHint.caps("Esc") == ["Esc"])
        #expect(CommandHint.caps("?") == ["?"])
        #expect(CommandHint.caps("Return") == ["Return"])
        #expect(CommandHint.caps("Nadia") == nil)
        #expect(CommandHint.caps("tomorrow 8 am") == nil)
        #expect(CommandHint.caps("All day") == nil)
        #expect(CommandHint.caps("") == nil)
    }

    @Test func keySheetCapsGroupWhatIsPressedTogether() {
        #expect(KeyHelp.caps(["⌘", "Return"]) == [["⌘", "Return"]])
        #expect(KeyHelp.caps(["J", "K", "⌘]", "⌘["]) == [["J"], ["K"], ["⌘", "]"], ["⌘", "["]])
        #expect(KeyHelp.caps(["/", "⌘F"]) == [["/"], ["⌘", "F"]])
        #expect(KeyHelp.caps(["Esc"]) == [["Esc"]])
    }

    @Test @MainActor func commandBarShowsEachGroupOnce() {
        let model = AppModel(service: SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
        model.apply(SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero).current)
        for open in [false, true] {
            if open, let first = model.snapshot.rows.first { model.open(first.id) }
            model.openCommandBar()
            let groups = model.commandItems.map(\.group)
            var seen: [AppModel.CommandItem.Group] = []
            for group in groups where seen.last != group { seen.append(group) }
            #expect(Set(seen).count == seen.count, "each heading shows once: \(seen)")
            #expect(seen.first == (open ? .actions : .mail), "what led before still leads")
            model.closeCommandBar()
        }
    }

    @Test @MainActor func draftItStepsBackOnceTheEmailIsDraftedFromTheLine() async {
        let compose = ComposeModel(service: SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero))
        compose.open()
        compose.to = "maren@fernhillearlylearning.example"
        compose.line = "ask which day the signage goes up"
        #expect(!compose.lineIsDrafted)
        await compose.write()
        #expect(!compose.body.isEmpty)
        #expect(compose.lineIsDrafted, "the line now says what the body was drafted from")
        compose.line += " and say I can be on site"
        #expect(!compose.lineIsDrafted, "new words can be drafted from again")
        compose.discard()
        #expect(!compose.lineIsDrafted)
    }

    @Test func addressListsLoseTheCommaLeftForTheNextOne() {
        #expect(ComposeView.tidy("maren@example.com, ") == "maren@example.com")
        #expect(ComposeView.tidy("a@example.com, b@example.com,") == "a@example.com, b@example.com")
        #expect(ComposeView.tidy("") == "")
    }
}
