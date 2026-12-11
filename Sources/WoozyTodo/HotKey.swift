// Global hotkey via Carbon RegisterEventHotKey, which needs no Accessibility permission. Exclusive, and reports when it's taken.
import Carbon
import Foundation

final class HotKey {
    nonisolated(unsafe) static var handler: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    /// noErr when registered. eventHotKeyExistsErr means another app holds the combination.
    let status: OSStatus

    init(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) {
        Self.handler = handler
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var installedHandler: EventHandlerRef?
        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                // Already on the main thread: run in the same tick so the field holds focus before the next keystroke.
                if Thread.isMainThread { HotKey.handler?() } else { DispatchQueue.main.async { HotKey.handler?() } }
                return noErr
            },
            1, &spec, nil, &installedHandler
        )
        handlerRef = installedHandler
        guard installed == noErr else {
            status = installed
            return
        }
        let id = EventHotKeyID(signature: OSType(0x575A_5444), id: 1)
        var ref: EventHotKeyRef?
        status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(),
                                     OptionBits(kEventHotKeyExclusive), &ref)
        hotKeyRef = ref
    }

    var isTaken: Bool { status == OSStatus(eventHotKeyExistsErr) }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
        Self.handler = nil
    }
}

/// What a registered hotkey is, as far as the holder cares: something that stops listening when it goes, and a status.
protocol HotKeyToken: AnyObject {
    var status: OSStatus { get }
}

extension HotKey: HotKeyToken {}

/// Owns the one registration, so the Option-Space preference can switch it on and off while the app runs. Off means nothing is registered
/// at all, and the combination belongs to whichever other app wants it.
@MainActor
final class HotKeyHolder {
    private let make: () -> any HotKeyToken
    private(set) var token: (any HotKeyToken)?
    /// Registration was refused because another app holds the combination. Always false while it's switched off.
    private(set) var taken = false

    init(make: @escaping () -> any HotKeyToken) { self.make = make }

    var isRegistered: Bool { token != nil }

    /// Registers when it's wanted and isn't yet, and lets go when it isn't wanted.
    func apply(enabled: Bool) {
        guard enabled else {
            token = nil
            taken = false
            return
        }
        if token == nil { token = make() }
        taken = (token?.status ?? noErr) != noErr
    }

    /// Whatever held the combination may have let go: tries again, only while it's wanted and was refused.
    func retryIfTaken(enabled: Bool) {
        guard enabled, taken else { return }
        token = nil
        apply(enabled: true)
    }
}
