// Tests step 5's structure layer: every field off by default, measured = drawn in every structure (row frames, title and tick columns, date lines, body height, the fit rule), notes tilting only their paper, contrast over every fill, the field above the list, the pill's arrangements, and a live switch between two skeletons re-measuring.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class StructureTests: XCTestCase {
    private var suites: [String] = []
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        Theme.active = .classic
        super.tearDown()
    }

    private func spin(_ seconds: TimeInterval = 0.5) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Today: a dated row, an undated one, a working card, a parent with a subtask; one row in Later.
    private func model(theme: Theme) -> PanelModel {
        Theme.active = theme
        let day = { (offset: Int) -> String in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TodoDatabase.timeZone
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TodoDatabase.timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: calendar.date(byAdding: .day, value: offset, to: self.now) ?? self.now)
        }
        let tasks = [TodoTask(id: 1, title: "Book the venue", section: "today", status: "todo", dueDate: day(1)),
                     TodoTask(id: 2, title: "Plan Kelp posts", section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-600)),
                     TodoTask(id: 3, title: "Renew the domain", section: "today", status: "todo"),
                     TodoTask(id: 4, title: "Pack for the trip", section: "today", status: "todo"),
                     TodoTask(id: 6, title: "Print the boarding passes", section: "today", status: "todo", parentID: 4),
                     TodoTask(id: 5, title: "Later thing", section: "this_week", status: "todo", dueDate: day(3))]
        let model = PanelModel(snapshot: PanelSnapshot(today: Array(tasks.prefix(5)), later: [tasks[5]], openTaskIDs: [1, 2, 3, 4, 5, 6]),
                               readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: true, isSample: false)
        model.liveFloor = .distantPast
        model.maxPanelHeight = StageGeometry.absoluteMaxPanelHeight
        return model
    }

    /// The real stage in a transparent window, with a store holding these themes.
    private func host(_ model: PanelModel, themes: ThemeStore) -> NSHostingView<some View> {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 1100), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        let view = NSHostingView(rootView: StageRoot(model: model, themes: themes).environment(\.isSnapshot, true))
        window.contentView = view
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        themes.onChange = { _ in model.themeChanged() }
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func store(_ themes: [Theme], current: Theme) -> ThemeStore {
        let name = "woozy-todo.structure-tests.\(UUID().uuidString)"
        suites.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(current.id, forKey: ThemeStore.key)
        return ThemeStore(defaults: defaults, registry: ThemeRegistry(themes: themes, defaultID: current.id))
    }

    // MARK: Defaults

    func testEveryStructureFieldDefaultsToThePanelsOwnSkeleton() {
        let standard = ThemeStructure()
        XCTAssertEqual(standard, .standard)
        XCTAssertEqual(standard.header, .compact)
        XCTAssertEqual(standard.rows, .plain)
        XCTAssertEqual(standard.groups, .inline)
        XCTAssertEqual(standard.captureAt, .bottom)
        XCTAssertEqual(standard.captureForm, .field)
        XCTAssertEqual(standard.dateLine, .trailing)
        XCTAssertEqual(standard.tickSide, .leading)
        XCTAssertEqual(standard.pill, .standard)
        for theme in ThemeRegistry.standard.themes where theme.id == "classic" || theme.id == "glass" {
            XCTAssertEqual(theme.structure, .standard, "\(theme.id) is pixel-identical to step 4 because it sets no structure")
            Theme.active = theme
            XCTAssertEqual(StageGeometry.structure, .standard, theme.id)
            XCTAssertEqual(StageGeometry.rowTextLeading, 54)
            XCTAssertEqual(StageGeometry.rowTextTrailing, StageGeometry.gutter)
            XCTAssertEqual(RowSpec.textWidth, StageGeometry.panelWidth - 54 - StageGeometry.gutter)
            XCTAssertEqual(theme.guaranteedGrounds(dark: false, increaseContrast: false).count,
                           theme.surfaceGrounds(theme.ink(dark: false, increaseContrast: false), dark: false, increaseContrast: false).count,
                           "\(theme.id): no structure fills, no extra grounds")
        }
        // The fit rule's heading is exactly what it was.
        Theme.active = .classic
        var shape = OpenListShape()
        shape.headerLines = 2
        shape.todayRows = 3
        shape.groups = 1
        let expected: CGFloat = 16 + 28 + 38 + 16 + 102 + 38 + 44 + 24
        XCTAssertEqual(estimatedOpenBodyHeight(shape), expected)
    }

    func testTheFourDemosAndTheExtremeBetweenThemUseEveryNewCase() {
        let all = Theme.structureThemes.map(\.structure)
        func has(_ test: (ThemeStructure) -> Bool) -> Bool { all.contains(where: test) }
        XCTAssertTrue(has { if case .hero(let h) = $0.header { h.figure == .remaining } else { false } })
        XCTAssertTrue(has { if case .hero(let h) = $0.header { h.figure == .dayOfMonth } else { false } })
        XCTAssertTrue(has { if case .masthead = $0.header { true } else { false } })
        XCTAssertTrue(has { if case .statusBar = $0.header { true } else { false } })
        XCTAssertTrue(has { if case .banner = $0.header { true } else { false } })
        XCTAssertTrue(has { if case .cards = $0.rows { true } else { false } })
        XCTAssertTrue(has { if case .notes = $0.rows { true } else { false } })
        XCTAssertTrue(has { if case .striped = $0.rows { true } else { false } })
        XCTAssertTrue(has { if case .rail = $0.rows { true } else { false } })
        XCTAssertTrue(has { if case .boxed = $0.rows { true } else { false } })
        XCTAssertTrue(has { if case .contained = $0.groups { true } else { false } })
        XCTAssertTrue(has { if case .sidebar = $0.groups { true } else { false } })
        XCTAssertTrue(has { $0.groups == .inline })
        XCTAssertTrue(has { $0.captureAt == .top } && has { $0.captureAt == .bottom })
        XCTAssertTrue(has { $0.captureForm == .promptLine } && has { $0.captureForm == .field })
        XCTAssertTrue(has { $0.dateLine == .underTitle } && has { $0.tickSide == .trailing })
        XCTAssertTrue(has { $0.pill == .timerFirst } && has { if case .tab = $0.pill { true } else { false } })
    }

    // MARK: Every structure draws every case

    /// Every snapshot case, each drawn by two of the five structure themes (and both appearances between them), so every structure meets
    /// every state without the suite doubling.
    func testEveryStructureThemeRendersEverySnapshotCase() {
        let names = snapshotCaseNames()
        let themes = Theme.structureThemes
        for (index, name) in names.enumerated() {
            for step in [0, 2] {
                let theme = themes[(index + step) % themes.count]
                XCTAssertNotNil(snapshotImage(name, theme: theme, dark: (index + step) % 2 == 1), "\(theme.id): \(name)")
            }
        }
    }

    // MARK: Measured is drawn

    func testRowFramesTitlesTicksAndDateLinesAreWhereTheyAreMeasuredInEveryStructure() throws {
        for theme in [Theme.classic] + Theme.structureThemes {
            let model = model(theme: theme)
            let themes = store([theme], current: theme)
            _ = host(model, themes: themes)
            spin()
            let structure = theme.structure
            let row = StageGeometry.rowHeight
            let extra = RowSpec.dateLineExtra(theme)
            let dated = try XCTUnwrap(model.frames[.today(1)], theme.id)
            let undated = try XCTUnwrap(model.frames[.today(3)], theme.id)
            XCTAssertEqual(dated.height, structure.dateLine == .underTitle ? row + extra : row, accuracy: 0.5, "\(theme.id): a dated row, with its date line when it has one")
            XCTAssertEqual(undated.height, row, accuracy: 0.5, "\(theme.id): an undated row is one line")
            XCTAssertEqual(model.frames[.today(2)]?.height ?? 0, StageGeometry.cardHeight, accuracy: 0.5, "\(theme.id): the card")
            // Card and note gaps sit outside the row's frame: hover and drops are the row itself.
            if case .cards(let cards) = structure.rows {
                XCTAssertGreaterThanOrEqual(undated.minY - dated.maxY, cards.gap - 0.5, "\(theme.id): a gap between cards")
            }
            // The title starts where measuring says, beside the tick's column on whichever side it is.
            let title = try XCTUnwrap(model.frames[.todayTitle(3)], theme.id)
            XCTAssertEqual(title.minX - undated.minX, StageGeometry.rowTextLeading, accuracy: 0.5, "\(theme.id): the title's column")
            if structure.tickSide == .trailing {
                XCTAssertGreaterThanOrEqual(undated.maxX - title.maxX, 54 - 0.5, "\(theme.id): the tick's 44 pt column and inset are at the trailing end")
            }
            XCTAssertEqual(undated.width, StageGeometry.panelWidth - StageGeometry.structure.sidebarWidth, accuracy: 0.5,
                           "\(theme.id): rows take the panel, less a sidebar's label column")
            XCTAssertEqual(undated.minX, StageGeometry.structure.sidebarWidth, accuracy: 0.5)
            XCTAssertEqual(title.minY - undated.minY, StageGeometry.rowTitleInset, accuracy: 3, "\(theme.id): where the pill's title lands is where the words are")
            XCTAssertLessThanOrEqual(title.width, RowSpec.textWidth + 0.5, "\(theme.id): the title stays in the room measured for it")
            // The body's measured height is what's drawn, and the fit rule never under-counts it by more than a row.
            XCTAssertGreaterThan(model.bodyHeight, 0)
            XCTAssertGreaterThanOrEqual(estimatedOpenBodyHeight(model.openListShape), model.bodyHeight - row,
                                        "\(theme.id): the fit rule's estimate \(estimatedOpenBodyHeight(model.openListShape)) against the drawn \(model.bodyHeight)")
            XCTAssertLessThanOrEqual(model.panelHeight, model.maxPanelHeight)
        }
    }

    func testTheTickKeepsItsTargetOnEitherSide() {
        for theme in Theme.structureThemes {
            Theme.active = theme
            let host = NSHostingView(rootView: RingButton(checked: false, label: "Mark done", action: {}).themed(theme, dark: false, increaseContrast: false))
            XCTAssertEqual(host.fittingSize, CGSize(width: 44, height: StageGeometry.rowHeight), theme.id)
        }
    }

    func testTheDateLineIsMeasuredAsItIsDrawn() {
        for theme in Theme.structureThemes where theme.structure.dateLine == .underTitle {
            Theme.active = theme
            var spec = RowSpec(id: .today(1), title: "Book the venue")
            spec.trailing = .chip(DateChip(text: "Tomorrow", tone: .plain))
            XCTAssertEqual(spec.restWidth, 0, "\(theme.id): the date leaves the row's end, and the title gets its room")
            XCTAssertNotNil(spec.dateBelow)
            spec.card = true
            XCTAssertNil(spec.dateBelow, "the card keeps its timer at its end")
            let chip = DateChip(text: "Tomorrow", tone: .late)
            let drawn = NSHostingView(rootView: DateChipView(chip: chip).fixedSize().themed(theme, dark: false, increaseContrast: false)).fittingSize.height
            XCTAssertLessThanOrEqual(drawn, RowSpec.dateLineHeight(theme) + 0.5, "\(theme.id): the date fits its line")
        }
    }

    // MARK: Notes

    func testNotesTiltOnlyTheirPaperAndHitTestingStaysSquare() throws {
        let theme = Theme.demoCorkboard
        guard case .notes(let notes) = theme.structure.rows else { return XCTFail("the corkboard has notes") }
        // Steady per row, different between rows, inside the theme's tilt.
        let first = NotePaper.pick(SeededRandom.seed(String(describing: RowID.today(1))), colors: notes.colors.count, rotation: notes.clampedRotation)
        XCTAssertEqual(first.index, NotePaper.pick(SeededRandom.seed(String(describing: RowID.today(1))), colors: notes.colors.count, rotation: notes.clampedRotation).index)
        XCTAssertEqual(first.angle, NotePaper.pick(SeededRandom.seed(String(describing: RowID.today(1))), colors: notes.colors.count, rotation: notes.clampedRotation).angle)
        let picks = (1...12).map { NotePaper.pick(SeededRandom.seed(String(describing: RowID.today(Int64($0)))), colors: notes.colors.count, rotation: notes.clampedRotation) }
        XCTAssertGreaterThan(Set(picks.map(\.index)).count, 1, "rows get different colours")
        XCTAssertTrue(picks.allSatisfy { abs($0.angle) <= notes.clampedRotation + 0.0001 })
        XCTAssertGreaterThan(Set(picks.map { ($0.angle * 1000).rounded() }).count, 1)

        let model = model(theme: theme)
        _ = host(model, themes: store([theme], current: theme))
        spin()
        let ids: [RowID] = [.today(1), .today(3), .today(4)]
        let frames = try ids.map { try XCTUnwrap(model.frames[$0]) }
        for frame in frames {
            XCTAssertEqual(frame.width, StageGeometry.panelWidth, accuracy: 0.5, "frames are square, never the tilted paper's bounds")
        }
        // Points just inside each row's corners, where a tilted note's paper would lean into its neighbour: each still finds its own row.
        let rows = zip(ids, frames).map { (key: $0.0, frame: $0.1) }
        for (id, frame) in zip(ids, frames) {
            for point in [CGPoint(x: frame.minX + 12, y: frame.minY + 1), CGPoint(x: frame.maxX - 12, y: frame.minY + 1),
                          CGPoint(x: frame.minX + 12, y: frame.maxY - 1), CGPoint(x: frame.maxX - 12, y: frame.maxY - 1)] {
                XCTAssertEqual(rowUnder(point, in: rows), id, "\(point)")
                XCTAssertTrue(model.overList(y: point.y), "hover reads the list here")
            }
        }
        // The gap between two notes belongs to neither: a drop there does nothing.
        XCTAssertGreaterThan(frames[1].minY - frames[0].maxY, notes.gap - 0.5)
        XCTAssertNil(rowUnder(CGPoint(x: 200, y: (frames[0].maxY + frames[1].minY) / 2), in: rows))
    }

    // MARK: Contrast

    func testWordsReadOnEveryFillAStructureLaysUnderThem() {
        for theme in Theme.structureThemes {
            for dark in [false, true] {
                for contrast in [false, true] {
                    let ink = theme.ink(dark: dark, increaseContrast: contrast)
                    let grounds = theme.guaranteedGrounds(dark: dark, increaseContrast: contrast)
                    let base = theme.surfaceGrounds(ink, dark: dark, increaseContrast: contrast)
                    let stacks = theme.structure.fillStacks(ink)
                    XCTAssertEqual(grounds.count, base.count * (1 + stacks.count), "\(theme.id): every fill, over every ground, is a ground")
                    for role in [\Ink.primary, \Ink.secondary] {
                        let ratio = theme.worstContrast(role, dark: dark, increaseContrast: contrast)
                        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) \(role) dark \(dark) contrast \(contrast): \(ratio)")
                    }
                    if let banner = theme.bannerContrast(dark: dark, increaseContrast: contrast) {
                        XCTAssertGreaterThanOrEqual(banner, 4.5, "\(theme.id) banner words, dark \(dark)")
                    }
                }
            }
        }
        // A fill that would sink the words is caught: black cards under Classic's dark-on-light words.
        var bad = Theme.classic
        bad.structure.rows = .cards(CardRows(fill: .same(.black)))
        XCTAssertLessThan(bad.worstContrast(\.primary, dark: false, increaseContrast: false), 4.5)
        bad.structure = .standard
        bad.structure.header = .banner(BannerHeader(fill: .same(.white), text: .same(Color(white: 0.9))))
        XCTAssertLessThan(bad.bannerContrast(dark: false, increaseContrast: false) ?? 21, 4.5)
    }

    // MARK: The field above the list

    func testTheFieldUnderTheHeadingRidesTheTopEdgeAndTheListStartsUnderIt() throws {
        let theme = Theme.demoCorkboard
        let model = model(theme: theme)
        XCTAssertTrue(model.captureAtTop)
        _ = host(model, themes: store([theme], current: theme))
        spin()
        XCTAssertEqual(model.rideY, model.panelTopY, "the field (with the heading) rides the shape's top edge")
        XCTAssertEqual(model.listTopY, model.panelTopY + model.captureHeight)
        XCTAssertEqual(model.listBottomY, model.panelTopY + model.panelHeight)
        XCTAssertGreaterThan(model.captureHeight, 100, "the heading is measured with the field: \(model.captureHeight)")
        let first = try XCTUnwrap(model.frames[.today(2)])
        XCTAssertGreaterThanOrEqual(first.minY, model.listTopY - 0.5, "the first row is under the field")
        XCTAssertFalse(model.overList(y: model.captureHeight / 2), "over the field is not over the list")
        XCTAssertTrue(model.overList(y: first.midY))
        XCTAssertEqual(model.panelHeight, min(model.maxPanelHeight, model.bodyHeight + model.captureHeight), accuracy: 0.5)
        XCTAssertNil(model.travelRow, "the pill's title would cross the field, so it fades in place")
        // Drops only land in the list: not on the field.
        XCTAssertNil(model.dropTarget(at: CGPoint(x: 200, y: 10)))
        // In a bottom pose the field rides the shape's top edge as it grows upward.
        model.anchor = .bottomRight
        XCTAssertEqual(model.rideY, model.maxPanelHeight - model.panelHeight)
    }

    // MARK: Pill

    func testEveryPillArrangementKeepsTheHeightAndMeasuresWhatItDraws() throws {
        for theme in Theme.structureThemes + [Theme.classic] {
            for name in ["pill-working", "pill-progress", "pill-done-undo"] {
                let image = try XCTUnwrap(snapshotImage(name, theme: theme, dark: false, scale: 1))
                XCTAssertEqual(CGFloat(image.height), StageGeometry.pillHeight + 56, "\(theme.id) \(name): always 44 tall")
            }
        }
        Theme.active = .demoTicker
        let working = PillLine(title: "Plan Kelp November posts", trailing: "24m", tone: .secondary, progress: PillProgress(done: 1, total: 4), kind: .working, live: true)
        XCTAssertTrue(PanelModel.leadsWithValue(working))
        XCTAssertFalse(PanelModel.leadsWithValue(PillLine(title: "Book the venue", trailing: "+2", kind: .ready)), "only a running timer leads")
        XCTAssertFalse(PanelModel.leadsWithValue(PillLine(title: "Done", trailing: "Undo", tone: .undo, kind: .doneUndo)))
        let lead = NSHostingView(rootView: Text(verbatim: "24m").modifier(PillValueType(lead: true)).monospacedDigit().fixedSize()
            .themed(.demoTicker, dark: true, increaseContrast: false)).fittingSize.width
        XCTAssertEqual(lead, PanelModel.leadValueWidth("24m"), accuracy: 1.5, "the large timer is measured as drawn")
        let small = NSHostingView(rootView: Text(verbatim: "Plan Kelp posts").modifier(PillTitleType(small: true)).fixedSize()
            .themed(.demoTicker, dark: true, increaseContrast: false)).fittingSize.width
        XCTAssertEqual(small, PanelModel.pillTitleWidth("Plan Kelp posts", line: working), accuracy: 1.5, "the small title too")
        Theme.active = .demoNewsroom
        XCTAssertFalse(PanelModel.leadsWithValue(working))
        XCTAssertLessThanOrEqual(PillTabBlock.width, StageGeometry.pillPadding + PanelModel.progressWidth + 10 - 6, "the title keeps 6 pt clear of the tab")
    }

    // MARK: Live switching

    func testAnOutgoingRowsLastMeasurementCannotReplaceItsLiveHitTarget() {
        let model = model(theme: .demoNewsroom)
        let first = UUID(), second = UUID()
        let old = CGRect(x: 0, y: 30, width: 240, height: 44)
        let new = CGRect(x: 10, y: 160, width: 220, height: 44)
        model.noteFrame(.today(2), old, owner: first)
        model.noteFrame(.today(2), new, owner: second)
        model.noteFrame(.today(2), old.offsetBy(dx: 0, dy: 1), owner: first)
        XCTAssertEqual(model.frames[.today(2)], new)
        model.forgetFrame(.today(2), owner: first)
        XCTAssertEqual(model.frames[.today(2)], new)
        model.forgetFrame(.today(2), owner: second)
        XCTAssertNil(model.frames[.today(2)])
    }

    func testReducedMotionSwitchUsesTheFullListHeightAndKeepsItsRows() throws {
        let original = Motion.reduce
        Motion.reduce = true
        addTeardownBlock { @MainActor in Motion.reduce = original }
        try checkLiveThemeSwitch()
    }

    func testALiveSwitchBetweenTwoSkeletonsReMeasuresAndMovesTheField() throws {
        let original = Motion.reduce
        Motion.reduce = false
        addTeardownBlock { @MainActor in Motion.reduce = original }
        try checkLiveThemeSwitch()
    }

    private func checkLiveThemeSwitch() throws {
        let themes = store([.demoNewsroom, .demoCorkboard], current: .demoNewsroom)
        Theme.active = themes.theme
        let model = model(theme: themes.theme)
        let view = host(model, themes: themes)
        spin()
        XCTAssertFalse(model.captureAtTop)
        let body = model.bodyHeight
        let capture = model.captureHeight
        let firstRow = try XCTUnwrap(model.frames[.today(2)]).minY
        if Motion.reduce { XCTAssertEqual(model.bodyRemainder, 0, "a fade starts at full height") }

        themes.themeID = Theme.demoCorkboard.id
        spin()
        view.layoutSubtreeIfNeeded()
        spin(0.3)
        XCTAssertTrue(model.captureAtTop, "the field moves under the heading")
        XCTAssertEqual(StageGeometry.structure, Theme.demoCorkboard.structure.metrics(Theme.demoCorkboard))
        XCTAssertGreaterThan(model.captureHeight, capture + 40, "the heading is measured with the field now: \(capture) to \(model.captureHeight)")
        XCTAssertNotEqual(model.bodyHeight, body, "and the list without it")
        // An animated reveal can still have a pending edge. The opacity-only path must never reserve that space.
        if Motion.reduce {
            XCTAssertEqual(model.bodyRemainder, 0, "the list already occupies its full height")
            XCTAssertEqual(model.panelHeight, min(model.maxPanelHeight, model.bodyHeight + model.captureHeight), accuracy: 0.5)
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(model.frames[.today(2)]).minY, model.captureHeight - 0.5, "rows re-lay out under the field")
        XCTAssertEqual(model.frames[.todayTitle(3)].map { ($0.minX) } ?? 0, StageGeometry.rowTextLeading, accuracy: 0.5, "titles at the gutter: the tick moved")

        themes.themeID = Theme.demoNewsroom.id
        spin()
        view.layoutSubtreeIfNeeded()
        spin(0.3)
        XCTAssertFalse(model.captureAtTop)
        XCTAssertEqual(model.bodyHeight, body, accuracy: 0.5, "and back")
        XCTAssertEqual(model.captureHeight, capture, accuracy: 0.5)
        if Motion.reduce { XCTAssertEqual(model.bodyRemainder, 0, "returning to the original theme keeps the full height") }
        XCTAssertEqual(try XCTUnwrap(model.frames[.today(2)]).minY, firstRow, accuracy: 0.5)
    }

    // MARK: Text size and the picker

    func testLargeTextGrowsTheHeroFigureWithTheType() {
        let large = Theme.demoCorkboard.scaled(by: TextSize.large.factor)
        guard case .hero(let base) = Theme.demoCorkboard.structure.header, case .hero(let grown) = large.structure.header else { return XCTFail() }
        XCTAssertGreaterThan(grown.size, base.size)
        XCTAssertEqual(Theme.demoCorkboard.scaled(by: 1), .demoCorkboard)
    }

    func testTheSettingsMiniatureShowsAThemesSkeleton() throws {
        let plain = try XCTUnwrap(ImageRenderer(content: ThemeMiniature(theme: .classic, dark: false)).cgImage)
        for theme in Theme.structureDemos {
            var same = Theme.classic
            same.structure = theme.structure
            let image = try XCTUnwrap(ImageRenderer(content: ThemeMiniature(theme: same, dark: false)).cgImage)
            XCTAssertNotEqual(pixels(image), pixels(plain), "\(theme.id)'s skeleton shows in the picker, on Classic's colours")
        }
    }

    private func pixels(_ image: CGImage) -> Data {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}
