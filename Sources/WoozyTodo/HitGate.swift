// The one pointer tracker: decides whether the stage takes the mouse, whether the pointer is inside, which row it's on, outside clicks.
import AppKit
import WoozyTodoCore

@MainActor
final class HitGate {
    private weak var panel: NSPanel?
    private let model: PanelModel
    /// The target form's rect in screen coordinates, not the animating value.
    private let targetRect: () -> CGRect
    private let onClickOutside: () -> Void
    private var monitor: Any?
    private var safetyTimer: Timer?

    init(panel: NSPanel, model: PanelModel, targetRect: @escaping () -> CGRect, onClickOutside: @escaping () -> Void) {
        self.panel = panel
        self.model = model
        self.targetRect = targetRect
        self.onClickOutside = onClickOutside
    }

    func start() {
        panel?.ignoresMouseEvents = true
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.update()
                if event.type == .leftMouseDown || event.type == .rightMouseDown,
                   !self.targetRect().contains(NSEvent.mouseLocation) {
                    self.onClickOutside()
                }
            }
        }
        update()
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        safetyTimer?.invalidate()
        safetyTimer = nil
    }

    /// Re-test now. Called on every pointer event, on every form change, and at 5 Hz while the pointer is near the shape.
    func update() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let rect = targetRect()
        // A drag keeps the stage: the shape moves under a pointer that has outrun the last frame.
        // So does a row in hand: it can be carried past the edge and brought back.
        let inside = model.dragging || model.rowDrag != nil || rect.contains(mouse)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if model.pointerInside != inside { model.pointerInside = inside }
        updateHover(mouse: mouse, rect: rect, inside: inside)

        let near = rect.insetBy(dx: -60, dy: -60).contains(mouse)
        if near && safetyTimer == nil {
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            RunLoop.main.add(timer, forMode: .common)
            safetyTimer = timer
        } else if !near, let timer = safetyTimer {
            timer.invalidate()
            safetyTimer = nil
        }
    }

    private func updateHover(mouse: CGPoint, rect: CGRect, inside: Bool) {
        var hovered: RowID?
        if inside, model.form == .panel, !model.dragging, model.rowDrag == nil {
            // Row frames are in stage coordinates, and the shape's top sits lower on the stage in bottom poses.
            let point = CGPoint(x: mouse.x - rect.minX, y: rect.maxY - mouse.y + model.panelTopY)
            if model.overList(y: point.y) {
                hovered = model.frames.first { key, frame in
                    switch key {
                    case .today, .pick, .later, .suggestion: frame.contains(point)
                    // Waiting on and Due rows have buttons to show too. Notes and issue links don't.
                    case .listItem(let key): (key.hasPrefix("waiting:") || key.hasPrefix("task:") || key.hasPrefix("deadline:")) && frame.contains(point)
                    default: false
                    }
                }?.key
            }
        }
        if model.hoveredRow != hovered { model.hoveredRow = hovered }
    }
}
