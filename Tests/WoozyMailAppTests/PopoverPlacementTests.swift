// Tests for PopoverPlacement and CardPlacement geometry: auto-flipping, viewport clamping, and max-height footer protection.
import AppKit
import CoreGraphics
import SwiftUI
import Testing
@testable import WoozyMail
@testable import WoozyMailCore

@Suite("Popover & Calendar Card Placement")
struct PopoverPlacementTests {
    @Test func verticalMenuSitsBelowWhenRoomExistsAndFlipsAboveNearBottom() {
        let container = CGRect(x: 0, y: 0, width: 420, height: 600)
        let menuSize = CGSize(width: 290, height: 260)

        // Anchor near top: opens below.
        let topAnchor = CGRect(x: 100, y: 80, width: 80, height: 32)
        let below = PopoverPlacement.vertical(anchor: topAnchor, container: container, size: menuSize)
        #expect(below.edge == .below)
        #expect(below.origin.y == topAnchor.maxY + Space.s)
        #expect(below.origin.x >= Space.m)
        #expect(below.origin.x + menuSize.width <= container.maxX - Space.m)

        // Anchor near bottom: flips cleanly above without clipping off bottom.
        let bottomAnchor = CGRect(x: 100, y: 500, width: 80, height: 32)
        let above = PopoverPlacement.vertical(anchor: bottomAnchor, container: container, size: menuSize)
        #expect(above.edge == .above)
        #expect(above.origin.y + menuSize.height <= bottomAnchor.minY)
        #expect(above.origin.y >= Space.m)
    }

    @Test func verticalMenuClampsHorizontallyOnNarrowEdges() {
        let container = CGRect(x: 0, y: 0, width: 340, height: 500)
        let menuSize = CGSize(width: 290, height: 220)
        let rightAnchor = CGRect(x: 300, y: 60, width: 30, height: 32)
        let placed = PopoverPlacement.vertical(anchor: rightAnchor, container: container, size: menuSize)
        #expect(placed.origin.x >= Space.m)
        #expect(placed.origin.x + menuSize.width <= container.maxX - Space.m)
    }

    @Test func cardPlacementPrefersTrailingThenLeadingThenBelowThenAboveAndCapsHeight() {
        let container = CGRect(x: 0, y: 60, width: 900, height: 540)
        let cardSize = CGSize(width: 344, height: 380)

        // Event on left -> places trailing.
        let leftEvent = CGRect(x: 80, y: 120, width: 120, height: 60)
        let trailing = CardPlacement.layout(event: leftEvent, container: container, card: cardSize)
        #expect(trailing.edge == .trailing)
        #expect(trailing.origin.x == leftEvent.maxX + 8)
        #expect(trailing.maxHeight == container.height - 24)

        // Event on far right -> flips to leading.
        let rightEvent = CGRect(x: 720, y: 120, width: 120, height: 60)
        let leading = CardPlacement.layout(event: rightEvent, container: container, card: cardSize)
        #expect(leading.edge == .leading)
        #expect(leading.origin.x == rightEvent.minX - 8 - cardSize.width)

        // Very short container: maxHeight protects footer from clipping and y stays inside container.
        let shortContainer = CGRect(x: 0, y: 60, width: 900, height: 300)
        let tallCard = CGSize(width: 344, height: 520)
        let clamped = CardPlacement.layout(event: leftEvent, container: shortContainer, card: tallCard)
        #expect(clamped.maxHeight == 276)
        #expect(clamped.origin.y >= shortContainer.minY + 12)
        #expect(clamped.origin.y + min(tallCard.height, clamped.maxHeight) <= shortContainer.maxY - 12)
    }

    @MainActor
    @Test func eventFormCardHugsContentHeightAndNeverInflatesToTallMaxHeight() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), defaults: defaults, clock: { snapshotNow })
        await calendar.refresh()
        calendar.openNew(at: snapshotNow, until: snapshotNow.addingTimeInterval(2 * 3600 + 45 * 60))
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), calendar: calendar, clock: { snapshotNow }, defaults: defaults)

        // Render in a tall 900x800 GeometryReader (exact CardLayer proposal, not ideal-size fittingSize).
        var measuredInTall: CGSize = .zero
        let tallView = GeometryReader { _ in
            EventFormCard(model: model, maxHeight: 740)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { measuredInTall = $0 }
        }
        let tallHost = NSHostingView(rootView: tallView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = tallHost
        tallHost.frame = NSRect(x: 0, y: 0, width: 900, height: 800)
        tallHost.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        tallHost.layoutSubtreeIfNeeded()
        #expect(measuredInTall.height > 220 && measuredInTall.height < 420,
                "EventFormCard inside 800pt GeometryReader should hug its content tightly, got \(measuredInTall)")

        // Render in a very short 240pt container: card must cap instead of overflowing off-screen.
        var measuredInShort: CGSize = .zero
        let shortView = GeometryReader { _ in
            EventFormCard(model: model, maxHeight: 240)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { measuredInShort = $0 }
        }
        let shortHost = NSHostingView(rootView: shortView)
        window.setContentSize(NSSize(width: 900, height: 240))
        window.contentView = shortHost
        shortHost.frame = NSRect(x: 0, y: 0, width: 900, height: 240)
        shortHost.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        shortHost.layoutSubtreeIfNeeded()
        #expect(measuredInShort.height <= 245,
                "EventFormCard inside 240pt GeometryReader should cap to container, got \(measuredInShort)")
    }
}
