// The title bar double-click: which clicks count as bare title bar, and what the system setting asks for.
import AppKit
import Testing
@testable import WoozyMail

@MainActor
struct TitleBarZoomTests {
    @Test func aDoubleClickOnBareTitleBarCounts() {
        #expect(TitleBarZoom.isBare(distanceFromTop: 10, roles: [.group]))
        #expect(TitleBarZoom.isBare(distanceFromTop: 10, roles: []))
    }

    @Test func aButtonOrFieldInTheStripIsLeftAlone() {
        #expect(!TitleBarZoom.isBare(distanceFromTop: 10, roles: [.staticText, .button]))
        #expect(!TitleBarZoom.isBare(distanceFromTop: 10, roles: [.textField]))
    }

    @Test func belowTheStripNothingHappens() {
        #expect(!TitleBarZoom.isBare(distanceFromTop: 60, roles: [.group]))
    }

    @Test func theSystemSettingDecidesWhatADoubleClickDoes() {
        #expect(TitleBarZoom.action(setting: nil) == .zoom)
        #expect(TitleBarZoom.action(setting: "Maximize") == .zoom)
        #expect(TitleBarZoom.action(setting: "Minimize") == .minimise)
        #expect(TitleBarZoom.action(setting: "None") == .none)
    }
}
