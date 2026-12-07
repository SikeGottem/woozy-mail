// The transparent, non-activating stage window. It never resizes during a morph, and every key goes through one router.
import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
    /// Feeds sendEvent and performKeyEquivalent into one KeyRouter. Returns true when it consumed the event.
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 456, height: 760),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        // A borderless non-activating panel otherwise reads to VoiceOver as an untitled system dialog.
        title = "Woozy Todo"
        setAccessibilityTitle("Woozy Todo")
        setAccessibilityRole(.window)
        setAccessibilitySubrole(.floatingWindow)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// First click always lands, and clicking never makes the panel key on its own. Tracks the pointer inside the stage.
final class StageHostingView<Content: View>: NSHostingView<Content> {
    var onPointerMoved: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = []
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// SwiftUI's whole update and render for a frame happens in here; the performance probe times it.
    override func layout() {
        FrameProbe.section("hostLayout") { super.layout() }
    }

    override func mouseMoved(with event: NSEvent) {
        onPointerMoved?()
        super.mouseMoved(with: event)
    }
}
