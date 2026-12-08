// Which file Home takes for the desktop's picture: a real picture wallpaper, an Aerial's still, or nothing.
import Foundation
import Testing
@testable import WoozyMail

@MainActor
struct DesktopWallpaperTests {
    private func settings(aerial id: String?, provider: String = DesktopWallpaper.aerials, still: Bool = true) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Store"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("aerials/thumbnails"), withIntermediateDirectories: true)
        if let id {
            let inner = try PropertyListSerialization.data(fromPropertyList: ["assetID": id], format: .binary, options: 0)
            let choice: [String: Any] = ["Provider": provider, "Configuration": inner, "Files": [Any]()]
            let root: [String: Any] = ["AllSpacesAndDisplays": ["Linked": ["Content": ["Choices": [choice]]]]]
            try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
                .write(to: folder.appendingPathComponent("Store/Index.plist"))
            if still { try Data([1]).write(to: folder.appendingPathComponent("aerials/thumbnails/\(id).png")) }
        }
        return folder
    }

    @Test func aPictureWallpaperIsUsedAsItIs() throws {
        let folder = try settings(aerial: "AB12-CD")
        let photo = folder.appendingPathComponent("beach.jpg")
        try Data([1]).write(to: photo)
        #expect(DesktopWallpaper.picture(reported: photo, settings: folder) == photo)
    }

    @Test func anAerialGivesItsStillNotTheStandIn() throws {
        let folder = try settings(aerial: "AB12-CD")
        let found = DesktopWallpaper.picture(reported: URL(fileURLWithPath: DesktopWallpaper.standIn), settings: folder, exists: { _ in true })
        #expect(found?.lastPathComponent == "AB12-CD.png")
    }

    @Test func anAerialWithNoStillGivesNothing() throws {
        let folder = try settings(aerial: "AB12-CD", still: false)
        #expect(DesktopWallpaper.picture(reported: URL(fileURLWithPath: DesktopWallpaper.standIn), settings: folder) == nil)
    }

    @Test func withNoAerialNamedTheReportedDefaultIsTheDesktop() throws {
        let folder = try settings(aerial: nil)
        let standIn = URL(fileURLWithPath: DesktopWallpaper.standIn)
        #expect(DesktopWallpaper.picture(reported: standIn, settings: folder, exists: { _ in true }) == standIn)
        #expect(DesktopWallpaper.picture(reported: nil, settings: folder) == nil)
    }

    @Test func anIdThatIsNotAnIdIsNeverMadeIntoAPath() throws {
        let folder = try settings(aerial: "../../secrets", still: false)
        #expect(DesktopWallpaper.aerialChoice(settings: folder) == nil)
    }

    @Test func hisOwnPictureComesBeforeTheWallpaperAndTheSwitchTurnsItOff() {
        let model = AppModel(service: SampleMailService(), defaults: nil)
        #expect(model.homeBackdrop == nil)
        model.loadWallpaper(nil)
        #expect(model.homeWallpaper == nil)
        model.setUsesWallpaper(false)
        #expect(!model.usesWallpaper && model.homeBackdrop == nil)
    }
}
