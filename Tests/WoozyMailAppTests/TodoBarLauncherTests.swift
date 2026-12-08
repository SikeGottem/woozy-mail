// Tests which launches of Woozy Mail may start the to-do bar: never the demo, the picture and windowless modes, or a test run.
import XCTest
@testable import WoozyMail

final class TodoBarLauncherTests: XCTestCase {
    func testTheDemoPicturesAndWindowlessModesNeverStartIt() {
        for mode in ["--demo", "--snapshot", "--liveshot", "--smoke", "--calendar-check", "--read-page", "--compare-local", "--outlook-signin"] {
            XCTAssertTrue(TodoBarLauncher.isDemoOrTest(arguments: ["WoozyMail", mode], environment: [:]), mode)
        }
    }

    func testATestRunNeverStartsIt() {
        XCTAssertTrue(TodoBarLauncher.isDemoOrTest(arguments: ["WoozyMail"], environment: ["XCTestConfigurationFilePath": "/tmp/x"]))
        XCTAssertTrue(TodoBarLauncher.runningUnderXCTest, "this very run")
    }

    func testAnOrdinaryLaunchMayStartIt() {
        XCTAssertFalse(TodoBarLauncher.isDemoOrTest(arguments: ["WoozyMail"], environment: [:]))
        XCTAssertFalse(TodoBarLauncher.isDemoOrTest(arguments: ["WoozyMail", "--tasks"], environment: [:]))
    }

    @MainActor
    func testOutsideABundleThereIsNoHelperAndTheSwitchIsRemembered() throws {
        let suite = "woozy-todo-bar-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let launcher = TodoBarLauncher(bundleURL: folder, defaults: defaults, arguments: ["WoozyMail"], environment: [:])
        XCTAssertFalse(launcher.helperPresent)
        XCTAssertTrue(launcher.isOn, "on until switched off")
        launcher.setOn(false)
        XCTAssertEqual(defaults.object(forKey: "todoBarEnabled") as? Bool, false)
        XCTAssertFalse(TodoBarLauncher(bundleURL: folder, defaults: defaults, arguments: ["WoozyMail"], environment: [:]).isOn)
    }
}
