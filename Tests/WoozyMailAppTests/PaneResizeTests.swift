// Tests for the pane width maths and the remembered widths: defaults equal the old formulas, clamping, shrinking windows, reset.
import XCTest
@testable import WoozyMail

@MainActor
final class PaneResizeTests: XCTestCase {
    func testDefaultsAreTheOldFormulas() {
        for w in stride(from: CGFloat(760), through: 2000, by: 37) {
            XCTAssertEqual(PaneMath.width(.mailList, window: w, stored: nil), min(440, max(340, w * 0.34)))
            XCTAssertEqual(PaneMath.width(.mailListWide, window: w, stored: nil), min(420, max(330, w * 0.30)))
            XCTAssertEqual(PaneMath.width(.calendarColumn, window: w, stored: nil), min(360, max(300, w * 0.27)))
            XCTAssertEqual(PaneMath.width(.calendarColumn, window: w, stored: nil, emailBeside: true), 300)
            XCTAssertEqual(PaneMath.width(.projects, window: w, stored: nil), min(360, max(290, w * 0.26)))
            XCTAssertEqual(PaneMath.width(.todayStrip, window: w, stored: nil), 212)
            XCTAssertEqual(PaneMath.width(.todayStrip, window: w, stored: nil, eventStrip: true), 252)
        }
    }

    func testClampsAtFloorAndCeiling() {
        XCTAssertEqual(PaneMath.width(.mailList, window: 1400, stored: 100), 340)
        XCTAssertEqual(PaneMath.width(.mailList, window: 1400, stored: 5000), 840)
        XCTAssertEqual(PaneMath.width(.mailList, window: 1000, stored: 5000), 600, "never past six tenths of the window")
        XCTAssertEqual(PaneMath.width(.todayStrip, window: 1500, stored: 50, others: 330), 180)
        XCTAssertEqual(PaneMath.width(.todayStrip, window: 1500, stored: 900, others: 330), 750)
        XCTAssertEqual(PaneMath.width(.projects, window: 1200, stored: 900), 600)
        XCTAssertEqual(PaneMath.width(.projects, window: 800, stored: 900), 400)
        XCTAssertEqual(PaneMath.width(.mailList, window: 400, stored: 500), 340, "the floor wins in a tiny window")
    }

    func testShrinkingWindowClampsAgain() {
        XCTAssertEqual(PaneMath.width(.mailList, window: 1400, stored: 600), 600)
        XCTAssertEqual(PaneMath.width(.mailList, window: 900, stored: 600), 520)
        XCTAssertEqual(PaneMath.width(.mailList, window: 760, stored: 600), 380)
        // The width comes back when the window does: the stored value is not rewritten by a smaller window.
        XCTAssertEqual(PaneMath.width(.mailList, window: 1400, stored: 600), 600)
    }

    func testWideMailKeepsEmailAndStripInside() {
        for w in [CGFloat(1100), 1180, 1500, 2200] {
            let r = PaneMath.wideMail(window: w, list: 5000, strip: 5000, eventStrip: false)
            XCTAssertGreaterThanOrEqual(w - r.list - r.strip, 380 - 0.001, "window \(w)")
            XCTAssertGreaterThanOrEqual(r.list, 330)
            XCTAssertGreaterThanOrEqual(r.strip, 180)
            let low = PaneMath.wideMail(window: w, list: 1, strip: 1, eventStrip: false)
            XCTAssertEqual(low.list, 330)
            XCTAssertEqual(low.strip, 180)
        }
        let plain = PaneMath.wideMail(window: 1500, list: nil, strip: nil, eventStrip: true)
        XCTAssertEqual(plain.list, 420)
        XCTAssertEqual(plain.strip, 252)
    }

    func testRangeNeverInverts() {
        for b in PaneBoundary.allCases {
            for w in [CGFloat(300), 760, 1100, 3000] {
                let r = PaneMath.range(b, window: w, others: 400)
                XCTAssertLessThanOrEqual(r.lowerBound, r.upperBound)
            }
        }
    }

    func testStoreRemembersAndResets() {
        let suite = "pane-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PaneStore(defaults: defaults)
        XCTAssertNil(store.width(.mailList))
        store.set(.mailList, to: 512)
        store.set(.todayStrip, to: 300)
        store.save()
        let again = PaneStore(defaults: defaults)
        XCTAssertEqual(again.width(.mailList), 512)
        XCTAssertEqual(again.width(.todayStrip), 300)
        again.reset(.mailList)
        XCTAssertNil(again.width(.mailList))
        let third = PaneStore(defaults: defaults)
        XCTAssertNil(third.width(.mailList))
        XCTAssertEqual(third.width(.todayStrip), 300)
    }

    func testNoDefaultsKeepsNothing() {
        let store = PaneStore()
        store.set(.projects, to: 400)
        store.save()
        XCTAssertNil(PaneStore().width(.projects))
    }

    func testEveryHandleHasALabel() {
        XCTAssertEqual(PaneBoundary.mailList.label, "Resize mail list")
        XCTAssertEqual(Set(PaneBoundary.allCases.map(\.label)).count, 4)
    }
}
