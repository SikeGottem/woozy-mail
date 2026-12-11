// Proves step 6's motion modifiers are attached to the real views: completion clips follow the row and group frames in every row style and group presentation, and each attach point is in the source where the docs say it is; Classic stays untouched.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class MotionWiringTests: XCTestCase {
    private typealias Px = SceneryCapabilityTests

    override func tearDown() {
        Theme.active = .classic
        super.tearDown()
    }

    // MARK: Themes

    /// Classic's paint with a motion style, a structure and one completion effect: a pixel dissolve big enough to reach the rows around.
    private func theme(_ id: String, rows: RowContainerStyle = .plain, groups: GroupPresentation = .inline, clip: CompletionEffect.Clip, scale: CGFloat = 4, motion: Bool = true) -> Theme {
        let base = Theme.classic
        var t = Theme(id: "wiring-\(id)", name: "Wiring \(id)", appearance: .alwaysDark, palette: base.palette, type: base.type, shape: base.shape,
                      surface: base.surface, dress: base.dress, motion: base.motion, glyphs: base.glyphs)
        t.layout = base.layout
        t.structure.rows = rows
        t.structure.groups = groups
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .pixelDissolve, colors: [.same(.red)], duration: 1, count: 60, scale: scale, clip: clip),
                                 motion: motion ? ThemeMotionStyle(.springy) : nil)
        return t
    }

    /// The first and last pixel row (in points) where the two renders differ visibly, or nil when they're alike.
    private func band(_ a: CGImage, _ b: CGImage) -> ClosedRange<Int>? {
        let p = Px.pixels(a), q = Px.pixels(b)
        guard p.0 == q.0, p.1 == q.1 else { return 0...Int.max }
        var first: Int?, last: Int?
        for y in 0..<p.1 {
            for x in 0..<p.0 {
                let i = (y * p.0 + x) * 4
                let d = max(abs(Int(p.2[i]) - Int(q.2[i])), abs(Int(p.2[i + 1]) - Int(q.2[i + 1])), abs(Int(p.2[i + 2]) - Int(q.2[i + 2])))
                if d > 24 { first = first ?? y; last = y }
            }
        }
        guard let first, let last else { return nil }
        return first...last
    }

    /// Where an effect painted, as a band of pixel rows: the case with the effect mid-flight against the same case with it over.
    private func effectBand(_ theme: Theme) throws -> ClosedRange<Int>? {
        let playing = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: theme, dark: true, scale: 1, time: 0.3))
        let over = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: theme, dark: true, scale: 1, time: 1.9))
        return band(playing, over)
    }

    private func height(_ band: ClosedRange<Int>?) -> Int { band.map { $0.upperBound - $0.lowerBound + 1 } ?? 0 }

    // MARK: The row's own frame

    func testARowClipIsExactlyTheRowInEveryRowStyleAndGroupPresentation() throws {
        let styles: [(String, RowContainerStyle)] = [
            ("plain", .plain), ("cards", .cards(CardRows())), ("notes", .notes(NoteRows(colors: [.same(.yellow)]))),
            ("striped", .striped(StripedRows())), ("rail", .rail(RailRows())), ("boxed", .boxed(BoxedRows()))]
        let loose = height(try effectBand(theme("loose", clip: CompletionEffect.Clip.none)))
        XCTAssertGreaterThan(loose, Int(StageGeometry.rowHeight) * 2, "unclipped, the dissolve spreads over the rows around")
        for (name, rows) in styles {
            let h = height(try effectBand(theme("row-\(name)", rows: rows, clip: .row)))
            XCTAssertGreaterThan(h, 4, "\(name): the clipped effect still draws on its row")
            XCTAssertLessThanOrEqual(h, Int(StageGeometry.rowHeight) + 14, "\(name): a .row clip stays inside the row (\(h) pt tall), not its neighbours")
        }
        let groups: [(String, GroupPresentation)] = [
            ("inline", .inline), ("contained", .contained(ContainedGroups())), ("sidebar", .sidebar(SidebarGroups()))]
        for (name, group) in groups {
            let rowBand = height(try effectBand(theme("rowg-\(name)", groups: group, clip: .row)))
            XCTAssertGreaterThan(rowBand, 4, "\(name): draws")
            XCTAssertLessThanOrEqual(rowBand, Int(StageGeometry.rowHeight) + 14, "\(name): .row clip stays inside the row")
            let groupBand = height(try effectBand(theme("group-\(name)", groups: group, clip: .group)))
            let panelBand = height(try effectBand(theme("panel-\(name)", groups: group, clip: .panel)))
            XCTAssertGreaterThan(groupBand, rowBand, "\(name): a .group clip reaches past the row, into its group")
            XCTAssertLessThanOrEqual(groupBand, panelBand, "\(name): and no further than the panel")
        }
    }

    func testAGroupClipStaysInsideTheTodayGroup() throws {
        // A dissolve this big (reach 10 x 22 pt) runs well past the Today group, up into the heading and down over the field. Clipped to
        // the group it is shorter than clipped to the panel, in every presentation.
        for (name, group) in [("inline", GroupPresentation.inline), ("contained", .contained(ContainedGroups())), ("sidebar", .sidebar(SidebarGroups()))] {
            let g = height(try effectBand(theme("tg-\(name)", groups: group, clip: .group, scale: 10)))
            let p = height(try effectBand(theme("tp-\(name)", groups: group, clip: .panel, scale: 10)))
            XCTAssertLessThan(g, p, "\(name): the group is smaller than the panel, and the clip knows it")
        }
    }

    // MARK: No-ops

    func testAThemeWithoutMotionStillRendersTheSameWithTheModifiersAttached() throws {
        // Classic has no motion style and no effect: the stills with and without a style of no effect are the plain panel.
        var plain = theme("plain-no-effect", clip: .row, motion: false)
        plain.effects = .none
        let a = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: plain, dark: true, scale: 1, time: 0.3))
        let b = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: plain, dark: true, scale: 1, time: 1.9))
        XCTAssertNil(band(a, b), "no effect: nothing differs between moments")
        // A motion style draws bare in a still (the modifiers play nothing), so adding one changes no pixel.
        var styled = plain
        styled.effects.motion = ThemeMotionStyle(.glitch)
        let c = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: styled, dark: true, scale: 1, time: 0.3))
        XCTAssertEqual(Px.differingPixels(a, c, threshold: 8), 0)
        for name in ["panel-row-hover-today", "panel-today-only"] where snapshotCaseNames().contains(name) {
            let bare = try XCTUnwrap(snapshotImage(name, theme: plain, dark: true, scale: 1))
            let dressed = try XCTUnwrap(snapshotImage(name, theme: styled, dark: true, scale: 1))
            XCTAssertEqual(Px.differingPixels(bare, dressed, threshold: 8), 0, "\(name): a style changes nothing in a still")
        }
    }

    func testClassicHasNoMotionStyleSoEveryModifierDrawsTheBareView() {
        Theme.active = .classic
        XCTAssertNil(Motion.style)
        XCTAssertNil(Theme.classic.effects.motion)
        for theme in ThemeRegistry.standard.themes where theme.id == "classic" || theme.id == "glass" { XCTAssertNil(theme.effects.motion, theme.id) }
    }

    // MARK: Attach points

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/WoozyTodo/\(path)"), encoding: .utf8)
    }

    /// The text between the first `from` and the next `to` after it.
    private func region(_ text: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(text.range(of: from), "\(from) is in the source")
        let end = try XCTUnwrap(text.range(of: to, range: start.upperBound..<text.endIndex), "\(to) follows")
        return String(text[start.lowerBound..<end.upperBound])
    }

    func testEveryModifierIsAttachedWhereTheDocsSayAndTheOldOnesAreGone() throws {
        let body = try source("PanelBody.swift"), rows = try source("TaskRow.swift"), secondary = try source("SecondaryRows.swift")
        let pill = try source("PillContent.swift"), structure = try source("StructureViews.swift")
        // Today rows: the entrance, after the Reveal, skipping row 0.
        let today = try region(body, from: "case .row(let index, let row):", to: ".transition(.content(towardAnchor: toward))")
        XCTAssertTrue(today.contains(".themeRowEntrance(index: index, presented: shown && index != 0)"))
        XCTAssertGreaterThan(try XCTUnwrap(today.range(of: ".themeRowEntrance")).lowerBound, try XCTUnwrap(today.range(of: "order.todayRow(index)")).lowerBound)
        // Secondary rows: the theme's transition, no step 1 one left.
        XCTAssertFalse(secondary.contains(".transition(.listRow("))
        XCTAssertEqual(secondary.components(separatedBy: ".transition(.themeRow(delay: staggerDelay(index)))").count - 1, 5)
        // The tick: its press style and its done pop.
        let ring = try region(rows, from: "struct RingButton: View {", to: ".accessibilityLabel(label)")
        XCTAssertTrue(ring.contains(".buttonStyle(ThemeTickPressStyle())"))
        XCTAssertFalse(ring.contains("PressStyle()") && !ring.contains("ThemeTickPressStyle()"))
        XCTAssertTrue(ring.contains("TickMark(checked: checked, strong: strong, seed: seed)\n                .themeTickDone(checked)"))
        // Hover on the content stack (before the background), and the row's frame at the end of the body.
        let taskRow = try region(rows, from: "struct TaskRow<Below: View>: View {", to: "private var connectorX")
        XCTAssertTrue(taskRow.contains(".themeHover(isHovered: spec.hovered)"))
        XCTAssertLessThan(try XCTUnwrap(taskRow.range(of: ".themeHover")).lowerBound, try XCTUnwrap(taskRow.range(of: ".background { background")).lowerBound)
        XCTAssertTrue(taskRow.contains(".completionRowAnchor(spec.id, model: model)"))
        // Counts.
        let count = try region(body, from: "struct CountText: View {", to: "value: value)")
        XCTAssertTrue(count.contains(".contentTransition(.opacity)") && count.contains(".themeCountChange(value: value)"))
        // The pill's live dot.
        let dot = try region(pill, from: "private var dotView: some View {", to: "active: dot == .live && !hidden)")
        XCTAssertTrue(dot.contains(".themeLiveBeat(since: liveSince, active: dot == .live && !hidden)"))
        XCTAssertEqual(pill.components(separatedBy: "liveSince: line?.workingSince").count - 1, 2, "both pill rings are given the live task's start")
        // Groups: Today in all three presentations, and every list group.
        XCTAssertEqual(body.components(separatedBy: ".completionGroupAnchor(rows: rows.map(\\.id), model: model)").count - 1, 3)
        XCTAssertTrue(secondary.contains("OptionalGroupAnchor(rows: rowIDs, model: model)"))
        XCTAssertTrue(secondary.contains("completionGroupAnchor(rows: rows, model: model)"))
        XCTAssertTrue(structure.contains("struct RowCell"), "the row's frame is reported inside RowCell, so every row style shares it")
    }
}
