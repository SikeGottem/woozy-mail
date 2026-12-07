// Tests every theme variation point: contrast arithmetic and each theme's text contrast, glass's fallback, every theme drawing every snapshot case, and measured widths matching drawn ones in every style.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class ThemeVariationTests: XCTestCase {
    /// The shipped themes, and the test-only extremes that use every non-Classic case.
    private var allThemes: [Theme] { ThemeRegistry.standard.themes + Theme.extremes }

    override func tearDown() {
        Theme.active = .classic
        super.tearDown()
    }

    // MARK: Contrast

    func testContrastArithmetic() {
        XCTAssertEqual(Contrast.ratio(.black, .white), 21, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(.white, .white), 1, accuracy: 0.001)
        // #777777 on white is the textbook just-under-4.5 grey.
        let grey = RGBA(r: 0x77 / 255.0, g: 0x77 / 255.0, b: 0x77 / 255.0)
        XCTAssertEqual(Contrast.ratio(grey, .white), 4.48, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio(grey, .white), Contrast.ratio(.white, grey), "order doesn't matter")
        // Half-transparent black over white is mid grey.
        let mixed = Contrast.over(RGBA.black.opacity(0.5), .white)
        XCTAssertEqual(mixed.r, 0.5, accuracy: 0.0001)
        XCTAssertEqual(mixed.a, 1)
        XCTAssertEqual(Contrast.ratio(text: RGBA.black.opacity(0), on: .white), 1, accuracy: 0.001, "invisible text has no contrast")
    }

    func testEveryThemesPrimaryTextClearsFourPointFiveOnItsGuaranteedGround() {
        for theme in allThemes {
            for dark in [false, true] {
                for contrast in [false, true] {
                    let ratio = theme.worstContrast(\.primary, dark: dark, increaseContrast: contrast)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) primary, dark \(dark), increase contrast \(contrast): \(ratio)")
                }
            }
        }
    }

    func testShippedThemesSecondaryTextClearsFourPointFiveToo() {
        for theme in ThemeRegistry.standard.themes {
            for dark in [false, true] {
                for contrast in [false, true] {
                    let ratio = theme.worstContrast(\.secondary, dark: dark, increaseContrast: contrast)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) secondary, dark \(dark), increase contrast \(contrast): \(ratio)")
                }
            }
        }
    }

    func testGlassIsMeasuredAgainstItsTintOverBlackAndWhite() {
        let grounds = Theme.glass.guaranteedGrounds(dark: false, increaseContrast: false)
        // White at 70% over black is 0.7 grey; over white it's white.
        XCTAssertEqual(grounds.map(\.r).min() ?? 0, 0.7, accuracy: 0.001)
        XCTAssertEqual(grounds.map(\.r).max() ?? 0, 1, accuracy: 0.001)
        // With Increase Contrast it draws its opaque surface, so that's the ground.
        let opaque = Theme.glass.guaranteedGrounds(dark: false, increaseContrast: true)
        XCTAssertEqual(opaque[0], opaque[1])
    }

    // MARK: Glass

    func testGlassIsTheDefaultAndClassicStillShips() {
        XCTAssertEqual(ThemeRegistry.standard.defaultTheme, .glass)
        XCTAssertEqual(Theme.glass.surface.kind, .liquidGlass)
        XCTAssertTrue(ThemeRegistry.standard.contains("classic"))
    }

    func testGlassGivesWayToTheOpaqueSurfaceWhenTextCouldSuffer() {
        XCTAssertEqual(SurfaceBackground.drawnKind(.liquidGlass, increaseContrast: false, reduceTransparency: false), .liquidGlass)
        XCTAssertEqual(SurfaceBackground.drawnKind(.liquidGlass, increaseContrast: true, reduceTransparency: false), .opaque)
        XCTAssertEqual(SurfaceBackground.drawnKind(.liquidGlass, increaseContrast: false, reduceTransparency: true), .opaque)
        for kind in SurfaceKind.allCases where kind != .liquidGlass {
            XCTAssertEqual(SurfaceBackground.drawnKind(kind, increaseContrast: true, reduceTransparency: true), kind, "only glass falls back")
        }
    }

    // MARK: Every theme draws every case

    /// Every case in every shipped theme and every step 4 extreme, alternating light and dark so each theme meets both. ImageRenderer has
    /// to produce an image. The step 2 extremes (A, B, C), whose drawing the shipped themes now cover too, take a third of the cases each,
    /// between them every case, to keep the suite quick as themes are added.
    func testEveryThemeRendersEverySnapshotCase() {
        let names = snapshotCaseNames()
        XCTAssertGreaterThan(names.count, 100)
        let shared = [Theme.extremeA, .extremeB, .extremeC]
        for theme in ThemeRegistry.standard.themes + Theme.capabilityExtremes {
            for (index, name) in names.enumerated() {
                XCTAssertNotNil(snapshotImage(name, theme: theme, dark: index % 2 == 1), "\(theme.id): \(name)")
            }
        }
        for (index, name) in names.enumerated() {
            let theme = shared[index % shared.count]
            XCTAssertNotNil(snapshotImage(name, theme: theme, dark: (index / shared.count) % 2 == 1), "\(theme.id): \(name)")
        }
    }

    /// Writes the extremes' pill and panel stills, light and dark, when asked to, for looking at.
    func testRenderTheExtremesForReview() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOOZY_THEME_RENDERS"] else { throw XCTSkip("set WOOZY_THEME_RENDERS to a folder to write them") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let cases = (ProcessInfo.processInfo.environment["WOOZY_THEME_CASES"] ?? "panel-working-card,panel-subtasks,panel-date-labels,pill-working,pill-progress,panel-key-text")
            .split(separator: ",").map(String.init)
        for theme in Theme.extremes {
            for name in cases {
                for dark in [false, true] {
                    let image = try XCTUnwrap(snapshotImage(name, theme: theme, dark: dark, scale: 2))
                    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: "\(folder)/\(theme.id)-\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }

    // MARK: Measured is drawn

    private func drawnWidth(_ view: some View, theme: Theme) -> CGFloat {
        let host = NSHostingView(rootView: view.fixedSize().themed(theme, dark: false, increaseContrast: false))
        return host.fittingSize.width
    }

    func testMeasuringMatchesDrawingInEveryFamily() {
        let title = "Book the venue for the Tidepool playtest 0123456789"
        let families: [FontFamily] = [.system, .rounded, .serif, .monospaced, .named("Georgia", fallback: .serif), .named("No Such Font", fallback: .rounded)]
        for family in families {
            for digits in DigitStyle.allCases {
                var theme = Theme.classic
                theme.type.content = family
                theme.type.chrome = family
                theme.type.digits = digits
                Theme.active = theme
                for weight in [Font.Weight.regular, .medium, .semibold] {
                    let measured = TextMeasure.body(title, weight: weight)
                    let drawn = drawnWidth(Text(verbatim: title).type(.body, weight), theme: theme)
                    XCTAssertEqual(drawn, measured, accuracy: 1.5, "\(family) \(digits) \(weight): drew \(drawn), measured \(measured)")
                }
                let date = "Mon 23 Nov"
                XCTAssertEqual(drawnWidth(Text(verbatim: date).type(.note, .medium, italic: true).monospacedDigit(), theme: theme),
                               TextMeasure.noteDigits(date, weight: .medium, italic: true), accuracy: 1.5, "\(family) italic date")
            }
        }
    }

    func testEveryDateLabelFitsTheRoomMeasuredForIt() {
        let chips = [DateChip(text: "Overdue", tone: .late, repeats: false), DateChip(text: "Today", tone: .today, repeats: true),
                     DateChip(text: "Mon 23 Nov", tone: .plain, repeats: false)]
        for style in DateLabelStyle.allCases {
            for theme in allThemes {
                var theme = theme
                theme.dress.dateLabel = style
                Theme.active = theme
                for chip in chips {
                    // The room a row gives it: plain words measure at regular, as they always have, and the row's date steps absorb
                    // the medium weight they draw late and today in.
                    var spec = RowSpec(id: .today(1), title: "A task")
                    spec.trailing = .chip(chip)
                    // With the date under the title there is no trailing slot (restWidth is 0 by design); the line has the title column.
                    let room = RowSpec.datesUnderTitle ? RowSpec.textWidth : spec.restWidth
                    if RowSpec.datesUnderTitle { XCTAssertEqual(spec.restWidth, 0, "\(theme.id): no trailing date slot under the title") }
                    XCTAssertLessThanOrEqual(drawnWidth(DateChipView(chip: chip), theme: theme), room, "\(theme.id) \(style) \(chip.text)")
                    if style != .plainText {
                        XCTAssertLessThanOrEqual(drawnWidth(DateChipView(chip: chip), theme: theme), DateChipView.width(chip) + 0.5,
                                                 "\(theme.id) \(style) \(chip.text): every new style measures exactly")
                    }
                }
            }
        }
    }

    func testProjectMarkersFitTheirSlot() {
        for style in ProjectMarkerStyle.allCases {
            for theme in allThemes {
                var theme = theme
                theme.dress.projectMarker = style
                Theme.active = theme
                for project in ["Tidepool", "Kelp Skincare", "W", "Fernhill Early Learning"] {
                    let width = drawnWidth(ProjectDot(project: project), theme: theme)
                    // The leading bar is drawn at the row's start, so its end slot is empty and takes no room.
                    if style == .leadingBar {
                        XCTAssertEqual(width, 0, "\(theme.id) leading bar: nothing at the end")
                        XCTAssertEqual(RowSpec.dotSlot, 0)
                        continue
                    }
                    XCTAssertLessThanOrEqual(width + 6, RowSpec.dotSlot + 0.5, "\(theme.id) \(style) \(project)")
                }
            }
        }
        XCTAssertEqual(ProjectDot.tagText("Kelp Skincare"), "KEL")
        XCTAssertEqual(ProjectDot.tagText("Tidepool"), "TID")
    }

    func testTheHeroTimerFitsTheRoomTheCardLeavesIt() {
        for theme in allThemes {
            var theme = theme
            theme.dress.workingCard = .largeTimer
            Theme.active = theme
            var spec = RowSpec(id: .today(1), title: "Redraw the Fernhill Early Learning logo lockup for the printed signage proofs")
            spec.card = true
            spec.trailing = .timer("1h 24m", live: true)
            let drawn = drawnWidth(HStack(spacing: 6) {
                WorkingDot(live: true, active: false)
                Text(verbatim: "1h 24m").type(.title, .medium, role: .chrome).monospacedDigit()
            }, theme: theme)
            XCTAssertLessThanOrEqual(drawn, spec.restWidth + 0.5, theme.id)
            XCTAssertLessThanOrEqual(TextMeasure.body(spec.fitted, weight: spec.weight), spec.titleWidth, "the title is cut to what's left")
        }
    }

    func testThePillsProgressRoomFollowsTheTheme() {
        Theme.active = .classic
        XCTAssertEqual(PanelModel.progressWidth, PanelModel.ringSize, "the ring is square, as it always was")
        Theme.active = .extremeA
        XCTAssertEqual(PanelModel.progressWidth, PillRing.barWidth + PillRing.barGap + PanelModel.ringSize * 0.5)
        let line = PillLine(title: "Plan Kelp November posts", progress: PillProgress(done: 1, total: 4))
        XCTAssertEqual(PanelModel.leadingRoom(line), PanelModel.progressWidth + 10)
    }

    // MARK: Same targets in every style

    func testTheTickKeepsItsTargetInEveryStyle() {
        for tick in TickStyle.allCases {
            var theme = Theme.classic
            theme.shape.tick = tick
            for checked in [false, true] {
                let host = NSHostingView(rootView: RingButton(checked: checked, label: "Mark done", action: {}).themed(theme, dark: false, increaseContrast: false))
                XCTAssertEqual(host.fittingSize, CGSize(width: 44, height: StageGeometry.rowHeight), "\(tick) checked \(checked)")
            }
        }
    }

    func testGroupHeadersKeepTheirHeightInEveryStyle() {
        for style in GroupHeaderStyle.allCases {
            var theme = Theme.extremeA
            theme.shape.groupHeader = style
            Theme.active = theme
            for shows in [true, false] {
                let host = NSHostingView(rootView: GroupHeader(text: "Coming up", count: 3, showsLabel: shows, number: 4)
                    .frame(width: StageGeometry.panelWidth).themed(theme, dark: false, increaseContrast: false))
                XCTAssertEqual(host.fittingSize.height, StageGeometry.groupHeaderHeight, "\(style) label \(shows)")
                // Left to size itself it asks for less than the panel: an ASCII rule that asked for its whole run of dashes widened
                // its group, and pushed every row's date out past the panel's edge.
                let free = NSHostingView(rootView: GroupHeader(text: "Coming up", count: 3, showsLabel: shows, number: 4)
                    .fixedSize().themed(theme, dark: false, increaseContrast: false))
                XCTAssertLessThan(free.fittingSize.width, StageGeometry.panelWidth, "\(style) label \(shows)")
            }
        }
        XCTAssertEqual(LabelCase.uppercase.apply("Coming up"), "COMING UP")
        XCTAssertEqual(LabelCase.lowercase.apply("Coming up"), "coming up")
    }

    func testEveryMotionPersonalityStillGivesWayToReduceMotion() {
        let was = Motion.reduce
        defer { Motion.reduce = was }
        for personality in MotionPersonality.allCases {
            var theme = Theme.classic
            theme.motion = personality
            Theme.active = theme
            Motion.reduce = true
            XCTAssertNil(Motion.openH, "\(personality): layout jumps under Reduce Motion")
            XCTAssertEqual(Motion.swap, .easeOut(duration: 0.12), "\(personality)")
            Motion.reduce = false
            XCTAssertNotNil(Motion.openH)
        }
    }
}
