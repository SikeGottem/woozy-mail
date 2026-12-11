// Verifies Smart Auto-Sort: floats high-importance requests to the top of Needs you, folds low-signal promo FYI rows unless starred, and respects the toggle.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@Suite struct SmartAutoSortTests {
    private let account = MailAccount(email: "alex@example.test", kind: .gmail, label: "Work", colorIndex: 0)
    private let now = Date(timeIntervalSince1970: 1_796_900_000)

    private func row(
        id: String,
        kind: BriefKind,
        label: BriefLabel? = nil,
        importance: BriefImportance? = nil,
        starred: Bool = false
    ) -> InboxRow {
        let msg = MailMessage(
            id: "m-\(id)",
            threadID: id,
            from: MailAddress(name: "Sender \(id)", email: "\(id)@example.test"),
            to: [MailAddress(email: account.email)],
            subject: "Subject \(id)",
            date: now,
            bodyText: "Hello",
            snippet: "Hello",
            isFromMe: false
        )
        let thread = MailThread(id: id, accountID: account.id, subject: "Subject \(id)", messages: [msg], isStarred: starred)
        let brief = Brief(
            threadKey: thread.key,
            messageID: msg.id,
            kind: kind,
            ask: "Ask \(id)",
            want: "Want \(id)",
            task: SuggestedTask(title: "Task \(id)"),
            label: label,
            importance: importance,
            generatedAt: now
        )
        return InboxRow(thread: thread, account: account, brief: brief)
    }

    @Test func smartAutoSortFloatsHighImportanceAndFoldsPromoUnlessStarred() {
        let normalNeed = row(id: "normal-need", kind: .needsYou, label: .action, importance: .normal)
        let urgentNeed = row(id: "urgent-need", kind: .needsYou, label: .finance, importance: .high)
        let promoFyi = row(id: "promo", kind: .fyi, label: .promo, importance: .low)
        let starredPromo = row(id: "starred-promo", kind: .fyi, label: .promo, importance: .low, starred: true)
        let normalFyi = row(id: "update", kind: .fyi, label: .updates, importance: .normal)

        let sorted = groupRows([normalNeed, urgentNeed, promoFyi, starredPromo, normalFyi], smartAutoSort: true)
        #expect(sorted.need.map(\.thread.id) == ["urgent-need", "normal-need"])
        #expect(sorted.bulk.map(\.thread.id) == ["promo"])
        #expect(sorted.fyi.map(\.thread.id) == ["starred-promo", "update"])

        let disabled = groupRows([normalNeed, urgentNeed, promoFyi, starredPromo, normalFyi], smartAutoSort: false)
        #expect(disabled.need.map(\.thread.id) == ["normal-need", "urgent-need"])
        #expect(disabled.bulk.isEmpty)
        #expect(disabled.fyi.map(\.thread.id) == ["promo", "starred-promo", "update"])
    }

    @Test func calibratedNoiseConfidenceProtectsUncertainMailFromAutoFolding() {
        let msg = MailMessage(id: "m-uncertain", threadID: "uncertain", from: MailAddress(email: "x@example.test"),
                              to: [MailAddress(email: account.email)], subject: "Maybe promo", date: now, bodyText: "Hi", isFromMe: false)
        let thread = MailThread(id: "uncertain", accountID: account.id, subject: "Maybe promo", messages: [msg])
        let uncertainBrief = Brief(threadKey: thread.key, messageID: msg.id, kind: .fyi, ask: "Maybe promo", want: "Nothing to reply to.",
                                   task: SuggestedTask(title: "Check"), label: .promo, importance: .low, noiseConfidence: 0.62, generatedAt: now)
        let uncertainRow = InboxRow(thread: thread, account: account, brief: uncertainBrief)
        let grouped = groupRows([uncertainRow], smartAutoSort: true)
        #expect(grouped.bulk.isEmpty && grouped.fyi.count == 1, "low-confidence noise (< 0.80) stays visible instead of being buried")

        // Even if a small model mis-tags a low-importance promo as needsYou, Smart Auto-Sort folds it into bulk unless starred.
        let mislabeledPromo = row(id: "aliexpress-promo", kind: .needsYou, label: .promo, importance: .low)
        let folded = groupRows([mislabeledPromo], smartAutoSort: true)
        #expect(folded.need.isEmpty && folded.bulk.map(\.thread.id) == ["aliexpress-promo"])
    }
}
