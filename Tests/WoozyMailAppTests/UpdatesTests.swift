// Pins when the app checks for updates: only the packaged app, whose Info.plist names a feed, never the demo, snapshots, a build-folder run or the tests.
import Testing
@testable import WoozyMail

@MainActor
struct UpdatesTests {
    @Test func onlyThePackagedAppChecks() {
        let feed = "https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml"
        #expect(Updates.isWanted(arguments: ["WoozyMail"], feed: feed))
        #expect(!Updates.isWanted(arguments: ["WoozyMail", "--demo"], feed: feed))
        #expect(!Updates.isWanted(arguments: ["WoozyMail", "--snapshot", "/tmp/x"], feed: feed))
        #expect(!Updates.isWanted(arguments: ["WoozyMail", "--liveshot", "/tmp/x"], feed: feed))
        // Run from the build folder, or as the tests, there is no Info.plist with a feed.
        #expect(!Updates.isWanted(arguments: ["WoozyMail"], feed: nil))
        #expect(!Updates.isWanted(arguments: ["WoozyMail"], feed: ""))
    }

    @Test func theTestsHaveNoUpdater() {
        #expect(Updates.start() == nil)
    }

    @Test func theMenuItemIsSentenceCase() {
        #expect(Verb.checkForUpdates == "Check for updates…")
    }
}
