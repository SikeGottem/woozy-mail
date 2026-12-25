// Reading holds still: a reply landing in the open thread folds nothing being read, the emails J and K reach next are ready before they are opened, and an email's words wait only until it is known how it shows.
import AppKit
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCore

extension DrawingCounts {
@MainActor
@Suite struct ReadingSteady {
    private func makeModel(crowd: Range<Int> = 0..<60) -> (AppModel, SampleMailService) {
        let service = SampleMailService(now: snapshotNow, draftDelay: .zero)
        service.addCrowd(crowd, now: snapshotNow)
        let model = AppModel(service: service, clock: { snapshotNow })
        model.apply(service.current)
        return (model, service)
    }

    private func waitUntil(_ done: () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return done()
    }

    @Test func aReplyLandingFoldsNothingBeingRead() {
        let (model, service) = makeModel()
        let row = model.navigable.first { $0.thread.messages.count == 8 }!
        let before = ThreadFold.folded(row.thread.messages, unfolded: [], opened: 8)
        service.receive(on: row.id, body: "One more thing.")
        model.apply(service.current)
        let grown = model.row(row.id)!.thread.messages
        #expect(grown.count == 9)
        let after = ThreadFold.folded(grown, unfolded: [], opened: 8)
        #expect(after.prefix(8).map(\.folded) == before.map(\.folded))
        #expect(after.last?.folded == false, "the reply shows whole")
        #expect(ThreadFold.folded(grown, unfolded: []).filter { !$0.folded }.count == 2, "opened again, it folds to its last two")
    }

    @Test func aShortThreadThatGrowsStaysWhole() {
        let (model, _) = makeModel()
        let messages = model.navigable.first { $0.thread.messages.count == 8 }!.thread.messages
        #expect(ThreadFold.folded(Array(messages.prefix(4)), unfolded: [], opened: 2).allSatisfy { !$0.folded })
    }

    @Test func theNextEmailsAreReadyBeforeTheyAreOpened() async {
        let (model, _) = makeModel()
        // Far enough down that the pages prepared after a sync do not reach it.
        let list = model.navigable
        let start = list.count - 12
        let ahead = list[(start + 1)...(start + 8)].flatMap(\.thread.messages)
        model.open(list[start].id)
        #expect(await waitUntil { ahead.allSatisfy(model.bodyIsSettled) }, "every one of the next eight is looked up")
        let designed = list[(start + 1)...(start + 8)].filter { row in SampleCrowd.isDesigned(Int(row.thread.id.dropFirst(6)) ?? 0) }
        #expect(!designed.isEmpty)
        for row in designed { #expect(model.page(for: row.thread.messages.last!.id, in: row.id) != nil) }
    }

    @Test func aPlainEmailIsSettledOnceLookedUp() async {
        let (model, _) = makeModel()
        let plain = model.navigable.last { !SampleCrowd.isDesigned(Int($0.thread.id.dropFirst(6)) ?? 2) && $0.thread.messages.count == 1 }!
        let message = plain.thread.messages[0]
        #expect(!model.bodyIsSettled(message))
        let revision = model.openPageRevision
        model.open(plain.id)
        #expect(await waitUntil { model.bodyIsSettled(message) })
        #expect(model.page(for: message.id, in: plain.id) == nil)
        #expect(model.openPageRevision > revision, "the open email is told, or its words would wait out the clock")
    }

    @Test func theGutterChangesOnlyAtItsOneWidth() {
        #expect(ReadingPane.gutter(559) == Edge.gutterCompact)
        #expect(ReadingPane.gutter(560) == Edge.gutter)
        #expect(ReadingPane.gutter(1200) == Edge.gutter)
    }

    @Test func aNewWidthDoesNotBuildThePaneAgain() async {
        let (model, _) = makeModel()
        model.open(model.navigable[3].id)
        let view = NSHostingView(rootView: ReadingPane(model: model))
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 700)
        for _ in 0..<20 { view.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(10)) }
        Redraws.reset()
        Redraws.on = true
        for width in stride(from: CGFloat(800), through: 860, by: 6) {
            view.setFrameSize(NSSize(width: width, height: 700))
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(5))
        }
        Redraws.on = false
        #expect(Redraws.counts["ReadingPane", default: 0] <= 1, "\(Redraws.counts)")
        #expect(Redraws.counts["EmailView", default: 0] <= 1, "\(Redraws.counts)")
    }
}
}
