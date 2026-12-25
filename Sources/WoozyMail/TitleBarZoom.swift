// Double-clicking the empty title bar fills the screen (or minimises, as System Settings says), which the hidden title bar otherwise loses because the sheets run up under it.
import AppKit

/// Watches for a double-click in the top strip of the main window that lands on nothing clickable, and does what macOS does
/// for a title bar: zoom, minimise or nothing, by the Desktop & Dock setting.
@MainActor
final class TitleBarZoom {
    static let shared = TitleBarZoom()
    private var token: Any?
    /// The strip that counts as the title bar, from the window's top edge.
    static let height: CGFloat = Unfold.bar

    enum Action: Equatable { case zoom, minimise, none }

    /// What the system setting asks for. Unset means zoom, the default.
    static func action(setting: String?) -> Action {
        switch setting {
        case "Minimize": .minimise
        case "None": .none
        default: .zoom
        }
    }

    /// Whether a click this far below the window's top edge, on something with this accessibility role, is a click on bare title bar.
    static func isBare(distanceFromTop: CGFloat, roles: [NSAccessibility.Role]) -> Bool {
        guard distanceFromTop >= 0, distanceFromTop <= height else { return false }
        let clickable: Set<NSAccessibility.Role> = [.button, .popUpButton, .menuButton, .radioButton, .checkBox, .textField, .textArea,
                                                    .link, .slider, .comboBox, .disclosureTriangle, .tabGroup, .toolbar, .radioGroup]
        return !roles.contains { clickable.contains($0) }
    }

    func install() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    /// True when the click was a title bar double-click and has been acted on.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.clickCount == 2, let window = event.window, window.styleMask.contains(.fullSizeContentView),
              window.styleMask.contains(.resizable), window.attachedSheet == nil else { return false }
        let fromTop = window.frame.height - event.locationInWindow.y
        let onScreen = window.convertPoint(toScreen: event.locationInWindow)
        guard Self.isBare(distanceFromTop: fromTop, roles: Self.roles(at: onScreen, in: window)) else { return false }
        switch Self.action(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
        case .zoom: window.performZoom(nil)
        case .minimise: window.performMiniaturize(nil)
        case .none: break
        }
        return true
    }

    /// The roles of what is under the pointer and the few things it sits in, so a word inside a button counts as the button.
    private static func roles(at point: NSPoint, in window: NSWindow) -> [NSAccessibility.Role] {
        var roles: [NSAccessibility.Role] = []
        var element = window.accessibilityHitTest(point) as? NSObject
        var steps = 0
        while let current = element, steps < 4, !(current is NSWindow) {
            if current.responds(to: Selector(("accessibilityRole"))), let raw = current.value(forKey: "accessibilityRole") as? String {
                roles.append(NSAccessibility.Role(rawValue: raw))
            }
            element = (current as? NSAccessibilityElementProtocol)?.accessibilityParent() as? NSObject
            steps += 1
        }
        return roles
    }
}
