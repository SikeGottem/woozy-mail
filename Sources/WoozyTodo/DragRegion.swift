// AppKit drag source behind the pill and Next up: 4 pt threshold, a click under that on the pill opens it.
import AppKit
import SwiftUI

final class DragRegionView: NSView {
    var onDown: (() -> Void)?
    var onDrag: ((NSPoint) -> Void)?
    var onStart: (() -> Void)?
    var onUp: ((Bool) -> Void)?
    private var startMouse: NSPoint = .zero
    private var isDragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        isDragging = false
        onDown?()
    }

    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        if !isDragging, hypot(mouse.x - startMouse.x, mouse.y - startMouse.y) >= 4 {
            isDragging = true
            onStart?()
        }
        if isDragging { onDrag?(NSPoint(x: mouse.x - startMouse.x, y: mouse.y - startMouse.y)) }
    }

    override func mouseUp(with event: NSEvent) {
        onUp?(isDragging)
        isDragging = false
    }
}

struct DragRegion: NSViewRepresentable {
    let model: PanelModel
    let isPill: Bool

    func makeNSView(context: Context) -> DragRegionView {
        let view = DragRegionView()
        wire(view)
        return view
    }

    func updateNSView(_ view: DragRegionView, context: Context) { wire(view) }

    private func wire(_ view: DragRegionView) {
        let model = model
        let isPill = isPill
        view.onDown = { model.dragHandlers?.down(isPill) }
        view.onStart = { model.dragHandlers?.start() }
        view.onDrag = { model.dragHandlers?.moved($0) }
        view.onUp = { model.dragHandlers?.up(isPill, $0) }
    }
}

/// ImageRenderer can't draw AppKit views, so snapshots leave this out.
struct DragBackground: View {
    let model: PanelModel
    let isPill: Bool
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if !isSnapshot { DragRegion(model: model, isPill: isPill) }
    }
}

@MainActor
struct DragHandlers {
    let down: (Bool) -> Void
    let start: () -> Void
    let moved: (NSPoint) -> Void
    let up: (Bool, Bool) -> Void
}
