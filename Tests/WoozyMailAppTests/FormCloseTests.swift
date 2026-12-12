// Tests the event form in a real window (kept behind everything): Cancel closes it for good, even while a field in it has the keyboard and text.
import AppKit
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
@Suite struct FormCloseTests {
    private func pumpRunLoop(_ duration: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(duration))
    }

    /// Lets the window's run loop turn for about `seconds`, in short slices with a real pause between them, so other tests
    /// that share the main actor are not held up.
    private func spin(_ seconds: Double, until done: () -> Bool = { false }) async {
        let slices = Int(seconds / 0.02)
        for _ in 0..<max(slices, 1) where !done() {
            pumpRunLoop(0.004)
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        var found: [NSTextField] = []
        if let field = view as? NSTextField, field.isEditable { found.append(field) }
        for sub in view.subviews { found += textFields(in: sub) }
        return found
    }

    @Test func cancelClosesTheFormEvenWhileTyping() async {
        _ = NSApplication.shared
        let service = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: service, calendar: CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow }), clock: { snapshotNow })
        await model.calendar.refresh()
        model.apply(service.current)
        model.show(.calendar)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1180, height: 800), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView(model: model))
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        await spin(0.3)
        // The toolbar's own fields (the quick-add line) are there before the form; only the form's count.
        let before = Set(textFields(in: window.contentView!).map(ObjectIdentifier.init))
        func formFields() -> [NSTextField] { textFields(in: window.contentView!).filter { !before.contains(ObjectIdentifier($0)) } }
        model.calendar.openNew()
        await spin(1.5) { !formFields().isEmpty }
        let fields = formFields()
        #expect(!fields.isEmpty, "the form's fields are in the window")
        if let first = fields.first {
            window.makeFirstResponder(first)
            first.currentEditor()?.insertText("Lunch")
            await spin(0.5) { model.calendar.form?.title == "Lunch" }
        }
        #expect(model.calendar.form?.title == "Lunch", "the field really is being typed in")
        model.calendar.closeForm()
        await spin(0.6)
        #expect(model.calendar.form == nil)
        window.close()
    }
}
