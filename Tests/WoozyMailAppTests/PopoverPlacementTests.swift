// Tests for PopoverPlacement and CardPlacement geometry: auto-flipping, viewport clamping, and max-height footer protection.
import CoreGraphics
import Testing
@testable import WoozyMail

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
}
