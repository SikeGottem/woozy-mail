// Panel blocks top to bottom: the heading, approvals, Today with its working card, Suggested and the Everything else row. One line per task; a row's actions come in on hover or the keyboard's row.
import AppKit
import SwiftUI
import WoozyTodoCore

/// Reports a row's frame in the surface's coordinate space, for hover, title travel and flights.
extension View {
    func reportFrame(_ id: RowID, to model: PanelModel) -> some View {
        modifier(ReportsFrame(id: id, model: model))
    }

    /// Expands a control's hit area to at least 40 pt tall without moving anything else.
    func tallHitArea(textHeight: CGFloat = 19) -> some View {
        let extra = max(0, (40 - textHeight) / 2)
        return padding(.vertical, extra).contentShape(Rectangle()).padding(.vertical, -extra)
    }
}

/// A row's frame, reported by this one view: if the row is drawn again elsewhere before this copy goes (a live switch to another
/// skeleton), this copy's leaving doesn't take the new frame with it.
private struct ReportsFrame: ViewModifier {
    let id: RowID
    let model: PanelModel
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("surface")) }, action: { model.noteFrame(id, $0, owner: owner) })
            .onDisappear { model.forgetFrame(id, owner: owner) }
    }
}

/// An action under a row's title: plain words, always there, with a target at least 40 pt tall. The accented one is what the row leads with.
struct RowAction: View {
    let title: String
    var lead = false
    var color: Color?
    let action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(verbatim: theme.type.buttonTitle(title))
                .type(.note, .medium)
                .foregroundStyle(color ?? (lead ? ink.accent : ink.secondary))
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
    }
}

/// The line of actions under a title. It takes 28 pt of layout, and its targets reach past that into the space around it.
struct RowActions<Content: View>: View {
    var spacing: CGFloat = 20
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: spacing) { content }
            .padding(.vertical, -6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The one strongest thing in the panel, used when there's something to commit.
struct FilledButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(verbatim: theme.type.buttonTitle(title))
                .type(.note, .semibold)
                .foregroundStyle(ink.onAccent)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(RoundedRectangle(cornerRadius: theme.shape.actionButtonRadius, style: .continuous).fill(ink.accent).themeGlow(ink.accent))
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
    }
}

/// Sits beside a FilledButton as the other choice.
struct PlainButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(verbatim: theme.type.buttonTitle(title))
                .type(.note, .medium)
                .foregroundStyle(ink.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(RoundedRectangle(cornerRadius: theme.shape.actionButtonRadius, style: .continuous).fill(ink.wash))
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
    }
}

/// Plain text control: a word, at least 40 by 40.
struct WordButton: View {
    let title: String
    var style: TypeStyle = .note
    var weight: Font.Weight = .medium
    var color: Color?
    /// Its words sit on the target's trailing edge, so a control at the end of a row lines up with the gutter.
    var flush = false
    let action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(verbatim: theme.type.buttonTitle(title))
                .type(style, weight)
                .foregroundStyle(color ?? ink.accent)
                .frame(minWidth: 40, minHeight: 40, alignment: flush ? .trailing : .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
    }
}

/// Numbers crossfade on the count token, whole glyphs and in their own width, so a change never shows a clipped sliver of a digit.
struct CountText: View {
    let value: Int
    var style: TypeStyle = .note
    var weight: Font.Weight = .regular
    var color: Color?
    var delay: Double = 0
    @Environment(\.ink) private var ink

    var body: some View {
        Text(verbatim: "\(value)")
            .type(style, weight)
            .monospacedDigit()
            .foregroundStyle(color ?? ink.secondary)
            .contentTransition(.opacity)
            // Step 6: the theme's count change (roll, flip, step, scramble). Nothing for a theme without a motion style.
            .themeCountChange(value: value)
            .animation(Motion.count.delay(Motion.stagger(delay)), value: value)
    }
}

/// The reason sentence. Links open only if https; the whole line is the target.
struct WhyText: View {
    let why: WhyLine
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        let text = Text(verbatim: why.text.keepingLastWordsTogether)
            .type(.note)
            .foregroundStyle(ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
        if let url = why.originURL {
            Button { model.open(url) } label: { text.tallHitArea(textHeight: 17) }
                .buttonStyle(PressStyle())
                .allowsWindowActivationEvents()
                .accessibilityHint("Opens the source")
        } else {
            text
        }
    }
}

struct PanelBody: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    /// Read so the body lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var theme
    @Namespace private var cursorSpace

    var body: some View {
        let shown = model.form == .panel
        let toward = model.anchor.towardAnchorY
        let order = RevealOrder(bottom: model.anchor.isBottom, skip: model.skipStagger)

        VStack(alignment: .leading, spacing: StageGeometry.blockGap) {
            // With the field above the list (step 5), the heading sits with it, out of the scroll.
            if !model.captureAtTop {
                NextUpBlock(model: model)
                    .modifier(Reveal(shown: shown, delay: order.nextUp, towardAnchor: toward, clearsForTitle: model.travelRow != nil, onPillLine: true))
                    .accessibilitySortPriority(6)
            }

            if !model.content.confirmations.isEmpty {
                ConfirmationsBlock(model: model)
                    .modifier(Reveal(shown: shown, delay: order.attention, towardAnchor: toward))
                    .blockTransition(.blockOpens(id: "confirmations"), id: "confirmations", model: model)
                    .accessibilitySortPriority(5)
            }

            // With no snapshot read yet, an empty list would be a claim nothing has checked. The pill says the same.
            if model.loadState == .loaded {
                TodayBlock(model: model, cursorSpace: cursorSpace)
                    .accessibilityElement(children: .contain)
                    .accessibilitySortPriority(3)

                if !model.displayPicks.isEmpty {
                    SuggestedBlock(model: model, cursorSpace: cursorSpace)
                        // Groups sit 10 pt apart all the way down, here as in the list.
                        .padding(.top, StageGeometry.groupGap - StageGeometry.blockGap)
                        .modifier(Reveal(shown: shown, delay: order.picks, towardAnchor: toward))
                        // Never an empty box, and never a row sliding through its words: its own edge carries them all down.
                        .blockTransition(.blockOpens(id: "picks"), id: "picks", model: model)
                        .accessibilityElement(children: .contain)
                        .accessibilitySortPriority(2)
                }

                // Closed, one row stands for the list. Open, the list takes its place with nothing between Today and the next group,
                // and the way back is a quiet line at its foot.
                VStack(alignment: .leading, spacing: 0) {
                    if model.hasMore, !model.moreOpen {
                        MoreButton(model: model)
                            .modifier(Reveal(shown: shown, delay: order.secondary, towardAnchor: toward))
                            .transition(.opacity.animation(Motion.contentOut))
                    }
                    if model.moreOpen {
                        // It can be open from the first frame now, so it arrives with the panel like every other block.
                        more.modifier(Reveal(shown: shown, delay: order.secondary, towardAnchor: toward))
                            .padding(.top, StageGeometry.groupGap - StageGeometry.blockGap)
                    }
                }
                .geometryGroup()

                StickyBlock(model: model) // Sticky note hook: the note at the foot of the list, outside every group box and card.
            } else {
                Text(verbatim: model.loadState == .unreadable ? "Can’t read tasks. Trying again." : "Loading tasks")
                    .type(.body)
                    .foregroundStyle(ink.secondary)
                    .padding(.horizontal, StageGeometry.gutter)
                    .modifier(Reveal(shown: shown, delay: order.today, towardAnchor: toward))
            }
        }
        .padding(.top, theme.structure.listTop)
        .padding(.bottom, 8)
        .frame(width: StageGeometry.panelWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        // In its own modifier, so a cursor move re-runs only this, not the whole list's body.
        .modifier(CursorSwap(model: model))
        .environment(\.blockHeights, model)
        // Completion effects, drawn over the rows (each row clips its own insides) at the tick that was pressed.
        .overlayPreferenceValue(CompletionAnchorKey.self) { anchors in
            if !anchors.isEmpty { CompletionEffectLayer(model: model, anchors: anchors) }
        }
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 0) {
            SecondaryBlock(model: model, cursorSpace: cursorSpace)
            if model.hasMore { ShowLessLine(model: model) }
        }
            .blockTransition(.listOpens(id: PanelModel.moreBlockID), id: PanelModel.moreBlockID, model: model)
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(1)
    }
}

/// The cursor's highlight moving from row to row rides the swap spring. Reading the cursor here keeps PanelBody itself from depending on it.
private struct CursorSwap: ViewModifier {
    let model: PanelModel

    func body(content: Content) -> some View {
        content.animation(Motion.swap, value: model.cursor)
    }
}

// MARK: - 1. Next up

struct NextUpBlock: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        switch theme.structure.header {
        case .compact:
            compact
        case .hero(let hero):
            dressed(HeroHeading(model: model, hero: hero)) {
                HeadingButtons(model: model).padding(.trailing, StageGeometry.gutter).offset(y: -6)
            }
        case .masthead(let masthead):
            dressed(MastheadHeading(model: model, masthead: masthead), buttons: .top) {
                HStack(spacing: 0) {
                    SettingsGearButton { model.requestSettings?() }
                    Spacer(minLength: 0)
                    WordButton(title: "Close", weight: .medium, color: ink.secondary, flush: true) { model.requestExplicitClose?() }
                        .accessibilityLabel("Close panel")
                }
                .padding(.leading, StageGeometry.gutter - 12)
                .padding(.trailing, StageGeometry.gutter)
            }
        case .statusBar(let bar):
            dressed(StatusBarHeading(model: model, bar: bar), buttons: .trailing) {
                HeadingButtons(model: model).padding(.trailing, 16)
            }
        case .banner(let banner):
            dressed(BannerHeading(model: model, banner: banner)) {
                HeadingButtons(model: model, color: banner.text.resolve(ink)).padding(.trailing, StageGeometry.gutter).padding(.top, 4)
            }
        }
    }

    /// A step 5 heading with what every heading has: words that let clicks through to the drag region behind them, one element for
    /// VoiceOver that says the same facts as the compact line, Settings and Close laid over the words, and the panel's drag region.
    private func dressed<Words: View, Buttons: View>(_ words: Words, buttons alignment: Alignment = .topTrailing,
                                                     @ViewBuilder _ buttons: () -> Buttons) -> some View {
        words
            .transaction { $0.animation = nil }
            .geometryGroup()
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HeadingWords(model: model, theme: theme).spoken)
            .accessibilityAddTraits(.isHeader)
            .overlay(alignment: alignment) { buttons() }
            .background(DragBackground(model: model, isPill: false).padding(.vertical, -8))
    }

    @ViewBuilder private var compact: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TodayHeading()
                // Only once there's progress to report. "0 of 3 done" would read as blame.
                if model.counts.doneToday > 0, model.counts.todayTotal > 0 {
                    HStack(spacing: 0) {
                        CountText(value: model.counts.doneToday)
                        Text(verbatim: " of ").type(.note).foregroundStyle(ink.secondary)
                        CountText(value: model.counts.todayTotal)
                        Text(verbatim: " done").type(.note).foregroundStyle(ink.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(model.counts.doneToday) of \(model.counts.todayTotal) done")
                }
            }
            if let next = model.headerNextLine {
                Text(verbatim: next.keepingLastWordsTogether)
                    .type(.note)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    // Only when a click has changed what comes next: the old words go, then the new ones come up, and they're never both there.
                    .id(model.headerSwap)
                    .transition(.wordsSwap)
            }
        }
        .padding(.horizontal, StageGeometry.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        // New words replace old in one step. A minute tick that adds a line moves the block, and never crossfades doubled text.
        .transaction { $0.animation = nil }
        .geometryGroup()
        .allowsHitTesting(false) // Words pass clicks through to the drag region behind them.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        // Laid over the words, so its 40 pt target takes no height.
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 0) {
                SettingsGearButton { model.requestSettings?() }
                WordButton(title: "Close", weight: .medium, color: ink.secondary, flush: true) { model.requestExplicitClose?() }
                    .accessibilityLabel("Close panel")
            }
            .padding(.trailing, StageGeometry.gutter)
            .offset(y: -6)
        }
        .background(DragBackground(model: model, isPill: false).padding(.vertical, -8))
    }

}

/// The panel's one heading: primary ink, or the theme's gradient and glow when it has them (never under Increase Contrast).
struct TodayHeading: View {
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        let words = Text(verbatim: theme.type.labelCase.apply("Today")).type(.title, .semibold)
        if let gradient = theme.type.headingGradient, !ink.increaseContrast {
            words
                .foregroundStyle(LinearGradient(colors: [gradient.from.resolve(ink), gradient.to.resolve(ink)], startPoint: .leading, endPoint: .trailing))
                .themeGlow(gradient.from.resolve(ink), .heading)
        } else {
            words.foregroundStyle(ink.primary).themeGlow(ink.primary, .heading)
        }
    }
}

/// A small gear in the header that opens Settings. A 40 pt target with the label VoiceOver and the pointer's tooltip both say.
struct SettingsGearButton: View {
    /// Nil is secondary ink; a banner gives its own words' colour.
    var color: Color?
    let action: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .symbol(14, .medium)
                .foregroundStyle(color ?? ink.secondary)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
        .help("Settings (\u{2318},)")
        .accessibilityLabel("Settings")
        .accessibilityHint("Opens the settings window")
    }
}

/// The one door to everything that isn't today, while it's closed: a row with how much is behind it.
struct MoreButton: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        // The chevron sits in the tick's column, at whichever end the theme puts it (step 5).
        let trailingTick = theme.structure.tickSide == .trailing
        Button { model.toggleMore() } label: {
            HStack(spacing: 0) {
                if !trailingTick {
                    Image(systemName: "chevron.right")
                        .symbol(13, .semibold)
                        .frame(width: StageGeometry.rowTextLeading - 10, alignment: .center)
                }
                Text(verbatim: theme.type.labelCase.apply("Everything else")).type(.body, .medium, role: .chrome)
                Spacer(minLength: 8)
                if model.moreCount > 0 {
                    CountText(value: model.moreCount, style: .body, delay: Motion.stripFollows)
                        .reportFrame(.sectionCount(.later), to: model)
                }
                if trailingTick {
                    Image(systemName: "chevron.right").symbol(13, .semibold).frame(width: 44, alignment: .center)
                }
            }
            .foregroundStyle(ink.secondary)
            .padding(.leading, trailingTick ? StageGeometry.gutter : 10)
            .padding(.trailing, trailingTick ? 10 : StageGeometry.gutter)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // New words replace old in one step, never as a crossfade of doubled text. The row moves as a unit, from outside.
            .transaction { $0.animation = nil }
            .geometryGroup()
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
        .reportFrame(.more, to: model)
        .accessibilityValue("Closed")
    }
}

/// The way back, once the list is open: a line of fine print at its foot. It's smaller than any group's label, so nothing but tasks and
/// their groups sits between Today and the end of the list.
struct ShowLessLine: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    static let height: CGFloat = 30

    var body: some View {
        Button { model.toggleMore() } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.up").symbol(10, .semibold)
                Text(verbatim: theme.type.labelCase.apply("Show less")).type(.note)
            }
            .foregroundStyle(ink.secondary)
            .padding(.horizontal, StageGeometry.gutter)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
        .help("Hides everything under Today")
        .reportFrame(.more, to: model)
        .accessibilityLabel("Everything else")
        .accessibilityValue("Open")
        .accessibilityHint("Hides it")
    }
}

// MARK: - Start in Claude

/// What the click did, under the row that asked. A fallback always shows up here, and Terminal stays one click away.
struct StartNoteLine: View {
    let id: RowID
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        if let note = model.startNotes[id] {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: note.text)
                    .type(.note)
                    .foregroundStyle(note.isProblem ? ink.amber : ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let script = note.terminalScript {
                    QuietButton("Didn\u{2019}t open? Use Terminal instead") {
                        Task { await model.openTerminal(script, from: id) }
                    }
                    .padding(.horizontal, -RowButton.gap / 2)
                }
            }
            .padding(.bottom, 6)
            .transition(.content(towardAnchor: model.anchor.towardAnchorY))
        }
    }
}

// MARK: - Approvals

/// Requests only the owner can approve. One card at a time would hide a queue, so each shows, in full, as plain text.
struct ConfirmationsBlock: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.content.confirmations) { card in
                let busy = model.resolving.contains(card.id)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: theme.type.labelCase.apply("Needs your OK"))
                        .type(.note, .semibold)
                        .foregroundStyle(ink.secondary)
                    Text(verbatim: card.summary)
                        .type(.body)
                        .foregroundStyle(ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let message = model.confirmationErrors[card.id] {
                        Text(verbatim: message).type(.note).foregroundStyle(ink.amber).fixedSize(horizontal: false, vertical: true)
                    }
                    RowActions {
                        RowAction(title: busy ? "Working" : "Approve", lead: true) { model.resolve(card, approve: true) }
                            .accessibilityLabel("Approve: \(card.summary)")
                        RowAction(title: "Reject") { model.resolve(card, approve: false) }
                            .accessibilityLabel("Reject: \(card.summary)")
                    }
                    .disabled(busy)
                    .padding(.top, 2)
                }
                .id(card.id)
                .transition(.content(towardAnchor: model.anchor.towardAnchorY))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: theme.shape.fieldRadius, style: .continuous).fill(ink.attentionFill))
        .padding(.horizontal, StageGeometry.gutter - 12)
    }
}

// MARK: - Attention

/// Things the plan has noticed. All of them, one after the other, in the flat list.
struct AttentionBlock: View {
    let model: PanelModel

    var body: some View {
        ForEach(model.displayAttention, id: \.id) { card in
            AttentionRow(card: card, model: model)
                .id(card.id)
                .transition(.content(towardAnchor: model.anchor.towardAnchorY))
        }
    }
}

private struct AttentionRow: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let card: AttentionCard
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        let canFind = card.canReschedule && model.planActions.canReschedule && model.rescheduleResults[card.id] == nil
        let canRemove = card.removal != nil && model.planActions.canReschedule && model.rescheduleResults[card.id] == nil
        let result = model.rescheduleResults[card.id]
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: card.text.keepingLastWordsTogether)
                .type(.body)
                .foregroundStyle(ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            if let note = card.note {
                Text(verbatim: note).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let result {
                Text(verbatim: result).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    .transition(.textSwap)
                if model.rescheduleChanges[card.id] != nil {
                    RowActions { RowAction(title: "Undo", lead: true) { model.undoReschedule(card) } }
                }
            } else if canFind || canRemove {
                // One action leads, and a click changes its words in one step, never as a crossfade of doubled text.
                RowActions {
                    if canFind {
                        RowAction(title: model.rescheduling.contains(card.id) ? "Finding a time" : "Find a new time", lead: true) { model.findNewTime(card) }
                    }
                    if canRemove {
                        RowAction(title: model.rescheduling.contains(card.id) ? "Removing" : "Remove block", lead: !canFind) { model.removeBlock(card) }
                    }
                }
                .transaction { $0.animation = nil }
                .geometryGroup()
            }
        }
        .padding(.horizontal, StageGeometry.gutter)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .reportFrame({ if case .missed(let id) = card.kind { RowID.missed(id) } else { RowID.missed(card.id) } }(), to: model)
    }
}

// MARK: - 3. Today

struct TodayBlock: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let model: PanelModel
    let cursorSpace: Namespace.ID
    @Environment(\.ink) private var ink

    var body: some View {
        let rows = model.displayToday
        let shown = model.form == .panel
        let toward = model.anchor.towardAnchorY
        let order = RevealOrder(bottom: model.anchor.isBottom, skip: model.skipStagger)
        let reveal = Reveal(shown: shown, delay: order.today, towardAnchor: toward)

        VStack(alignment: .leading, spacing: 0) {
            // Held while there are rows under it, so they never move as the line comes and goes. With no rows there is nothing to hold.
            if let step = model.tutorialStep, step == .tick || !rows.isEmpty {
                TutorialTopLine(step: step).modifier(reveal).transition(.opacity.animation(Motion.contentOut))
            }
            // While the tutorial runs, its one line is all an empty Today says.
            switch rows.isEmpty && model.tutorialStep == nil ? model.content.todayEmpty : .none {
            case .nothingSet, .welcome:
                if model.displayPicks.isEmpty {
                    EmptyLines(title: "Nothing set for today.", detail: "Add a task below to get started.").modifier(reveal).transition(.wordsSwap)
                } else {
                    EmptyLines(title: "Nothing set for today.", detail: "Pick a suggestion, or add your own below.").modifier(reveal).transition(.wordsSwap)
                }
            case .chooseFromLater(let count):
                EmptyLines(title: "Nothing set for today.", detail: nil).modifier(reveal).transition(.wordsSwap)
                QuietButton("Choose from Later (\(count))", help: "Opens Everything else") { model.setMore(open: true) }
                    .accessibilityHint("Opens Everything else")
                    .padding(.horizontal, StageGeometry.gutter - RowButton.gap / 2)
                .modifier(reveal)
                .transition(.wordsSwap)
            case .allDone(let count):
                EmptyLines(title: "All \(count) done.", detail: nil).modifier(reveal).transition(.wordsSwap)
            case .none:
                // Step 5: the group as a container, or its label in a column beside the rows. Inline is the panel's own.
                switch rhythmTheme.structure.groups {
                case .inline:
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(TodayItem.items(rows)) { item in
                            todayItem(item, rows: rows, shown: shown, toward: toward, order: order)
                        }
                    }
                    .completionGroupAnchor(rows: rows.map(\.id), model: model)
                    Color.clear.frame(height: 0).reportFrame(.todayEnd, to: model)
                case .contained(let style):
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(TodayItem.items(rows, headerFirst: true)) { item in
                            todayItem(item, rows: rows, shown: shown, toward: toward, order: order, alwaysLabelled: true)
                        }
                    }
                    .modifier(ContainedGroup(style: style, reveal: Reveal(shown: shown, delay: order.todayHeader, towardAnchor: 0)))
                    .completionGroupAnchor(rows: rows.map(\.id), model: model)
                    Color.clear.frame(height: 0).reportFrame(.todayEnd, to: model)
                case .sidebar(let style):
                    SidebarGroup(style: style, text: "Today", count: model.counts.openToday, number: 1,
                                 labelReveal: Reveal(shown: shown, delay: order.todayHeader, towardAnchor: toward, clearsForTitle: model.travelRow != nil)) {
                        ForEach(TodayItem.items(rows).filter { if case .header = $0 { false } else { true } }) { item in
                            todayItem(item, rows: rows, shown: shown, toward: toward, order: order)
                        }
                        Color.clear.frame(height: 0).reportFrame(.todayEnd, to: model)
                    }
                    .completionGroupAnchor(rows: rows.map(\.id), model: model)
                }
            }
        }
    }

    @ViewBuilder private func todayItem(_ item: TodayItem, rows: [TodayDisplay], shown: Bool, toward: CGFloat, order: RevealOrder,
                                        alwaysLabelled: Bool = false) -> some View {
        switch item {
        case .header:
            // Under the card, or first. The pill's title crosses it on the way home, so it's gone before the title gets there.
            // The heading two lines up already says "Today". The word comes back only when something sits between the two, or when the
            // group is its own container.
            GroupHeader(text: "Today", count: model.counts.openToday,
                        showsLabel: alwaysLabelled || rows.first?.card != nil || !model.content.confirmations.isEmpty, number: 1)
                .modifier(Reveal(shown: shown, delay: order.todayHeader, towardAnchor: toward, clearsForTitle: model.travelRow != nil))
                .transition(.opacity.animation(Motion.contentOut))
        case .row(let index, let row):
            let strip: Bool = if case .strip(let strip)? = row.phase, !strip.keepsRow { true } else { false }
            // One cell per row: tick, title and date move together as a unit, and leaving words stay inside it.
            ZStack(alignment: .topLeading) {
                if case .strip(let strip)? = row.phase, !strip.keepsRow {
                    StripRow(id: row.id, strip: strip, model: model).transition(.rowSwap)
                } else {
                    TodayRowView(display: row, model: model, cursorSpace: cursorSpace).transition(.rowSwap)
                }
            }
            .geometryGroup()
            .clipped()
            .modifier(GivesWordsToChip(id: row.id, model: model))
            // Holds its place in quiet ink while the chip comes in, so the slot never reads as a hole.
            .opacity(model.arrivals.contains(row.id) ? 0.22 : 1)
            .animation(Motion.contentOut, value: model.arrivals.contains(row.id))
            .reportFrame(row.id, to: model)
            // What the row sits in (step 5), outside its frame, so hover and drops are the row itself.
            .modifier(RowCell(id: row.id, index: index, count: rows.count, node: strip ? nil : RowNode.today(row)))
            .padding(.bottom, row.card != nil ? 6 : 0)
            .id(row.id)
            // The first row doesn't shift while hidden: the pill's title is aimed at exactly where its words sit.
            .modifier(Reveal(shown: shown, delay: order.todayRow(index), towardAnchor: index == 0 ? 0 : toward))
            // Step 6: the theme's row entrance. Not on the first row: the pill's title lands on its words.
            .themeRowEntrance(index: index, presented: shown && index != 0)
            .transition(.content(towardAnchor: toward))
        }
    }
}

/// What the panel says when Today has no rows. Calm, and the same words as the pill.
private struct EmptyLines: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let title: String
    let detail: String?
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).type(.body, .medium).foregroundStyle(ink.primary)
            if let detail { Text(verbatim: detail).type(.note).foregroundStyle(ink.secondary) }
        }
        .padding(.horizontal, StageGeometry.gutter)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Today's rows, with the group's label where it belongs: under the card when there is one, and not at all when the card is all there is.
enum TodayItem: Identifiable {
    case header
    case row(Int, TodayDisplay)

    var id: AnyHashable {
        switch self {
        case .header: AnyHashable("today-header")
        case .row(_, let row): AnyHashable(row.id)
        }
    }

    static func items(_ rows: [TodayDisplay], headerFirst: Bool = false) -> [TodayItem] {
        var items: [TodayItem] = []
        // A group in its own container starts with its header, card or not.
        if headerFirst, !rows.isEmpty { items.append(.header) }
        for (index, row) in rows.enumerated() {
            if row.card == nil, !items.contains(where: { if case .header = $0 { true } else { false } }) { items.append(.header) }
            items.append(.row(index, row))
        }
        return items
    }
}

/// What a row's result line says after Block time, with the way back.
struct BlockResultLine: View {
    let id: RowID
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        if let result = model.blockResults[id] {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: result.text)
                    .type(.note)
                    .foregroundStyle(result.isProblem ? ink.amber : ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if result.changeID != nil {
                    QuietButton("Undo", label: "Undo block") { model.undoBlock(id) }
                        .padding(.vertical, -6)
                }
            }
            .padding(.bottom, 6)
            .transition(.content(towardAnchor: model.anchor.towardAnchorY))
        }
    }
}

/// A row's inline problem, under its title.
struct InlineMessageLine: View {
    let id: RowID
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        if let message = model.inlineMessages[id] {
            Text(verbatim: message).type(.note).foregroundStyle(ink.amber).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
                .transition(.content(towardAnchor: model.anchor.towardAnchorY))
        }
    }
}

struct TodayRowView: View {
    let display: TodayDisplay
    let model: PanelModel
    let cursorSpace: Namespace.ID
    @Environment(\.ink) private var ink

    /// What a title's words have to work with: the panel, less the tick's column and the margin.
    static var textWidth: CGFloat { RowSpec.textWidth }

    /// Everything the row's one line shows, for the view and for anything that has to know its words before layout.
    @MainActor static func spec(_ display: TodayDisplay, model: PanelModel) -> RowSpec {
        let doneStrip: Strip? = if case .strip(let strip)? = display.phase, strip.keepsRow { strip } else { nil }
        let checked = display.phase == .checked || doneStrip != nil
        let row = display.row
        let greyed = row.map { model.completedElsewhere.contains($0.id) } ?? false
        let canAct = !checked && !greyed && !display.provisional && row != nil
        let undoOffered = doneStrip?.canUndo ?? (display.phase == .checked && display.undoOffered)
        let awaiting: Bool = if case .today(let id) = display.id { model.titleHold == id } else { false }

        var spec = RowSpec(id: display.id, title: display.title)
        spec.leading = .tick(checked: checked, enabled: canAct, label: checked ? "Done: \(display.title)" : "Mark done: \(display.title)") {
            if let row { model.complete(row) }
        }
        if let working = display.card {
            // Ticked, it isn't being worked on: the edge and dot go quiet and the timer stops, as the pill already has.
            let live = working.live && !checked
            spec.card = true
            spec.elapsed = model.now.timeIntervalSince(working.started)
            spec.trailing = .timer(live ? elapsedWords(since: working.started, now: model.now) : sinceWords(working.started, clock: model.clock), live: live)
            spec.chipHelp = [checked ? nil : (live ? "Working on it" : "Started, and not seen since"), row?.dueLine].compactMap { $0 }.joined(separator: ". ")
        } else {
            spec.trailing = .chip(row?.chip)
            spec.chipHelp = row?.dueLine
        }
        spec.project = row?.project
        spec.quiet = checked || greyed || display.provisional
        spec.struck = checked
        spec.hovered = model.isHovered(display.id) && !checked
        spec.inCursor = model.isCursor(display.id)
        spec.awaitingTitle = awaiting
        spec.detailHelp = row?.why.map { "\(display.title)\n\($0.factsText)" }
        model.applyNest(display.nest, to: &spec, taskID: row?.id, canAct: canAct)
        if undoOffered {
            spec.buttons = [model.undoButton(display.id)]
            spec.revealed = true
        } else if canAct, let row, let undo = model.nestUndoButton(row.id, title: display.title) {
            spec.buttons = [undo]
            spec.revealed = true
        } else if canAct, let row {
            let later = RowButton(title: "Later", label: "Move to Later: \(display.title)",
                                  help: row.task.dueHasArrived(now: model.rowNow) ? "Takes it out of Today until tomorrow, when it will still be due. It stays in Everything else."
                                    : "Takes it out of Today. It stays in Everything else.") { model.moveOutOfToday(row) }
            spec.buttons = [model.startButton(StartTarget(kind: .task, id: row.id), row: display.id, title: display.title),
                            model.movesWithParent(row.id) ? nil : later,
                            model.unnestButton(row.id, row: display.id, title: display.title, nest: display.nest)].compactMap { $0 }
            spec.revealed = model.reveals(display.id)
            if display.card != nil, let note = model.taskStickyButton(row.id, title: display.title) { spec.buttons.insert(note, at: 0) } // Sticky hook
        }
        return spec
    }

    var body: some View {
        let spec = Self.spec(display, model: model)
        let doneStrip: Strip? = if case .strip(let strip)? = display.phase, strip.keepsRow { strip } else { nil }
        let checked = display.phase == .checked || doneStrip != nil
        let row = display.row
        let greyed = row.map { model.completedElsewhere.contains($0.id) } ?? false
        // Still drawn once ticked, answered and dimmed: the row keeps its height until it goes, so nothing jumps up under the pointer.
        let looksDone: String? = if let row, model.showsLooksDone(row) { row.looksDone } else { nil }

        // A subtask whose parent isn't in Today says whose it is, quietly, on the line above.
        VStack(alignment: .leading, spacing: 0) {
            if let context = display.nest.context, display.card == nil { SubtaskContextLine(title: context) }
            TaskRow(spec: spec, model: model, cursorSpace: cursorSpace) {
                // Completion is never inferred, so this asks, and both answers stay on show.
                if let row, let looksDone {
                    DecisionLines(text: looksDone, buttons: [
                        RowButton(title: "Mark done", label: "Mark done: \(display.title)") { model.complete(row) },
                        RowButton(title: "Not yet", label: "Not yet: \(display.title)") { model.notYet(row) }], answered: checked)
                }
                InlineMessageLine(id: display.id, model: model)
                BlockResultLine(id: display.id, model: model)
                StartNoteLine(id: display.id, model: model)
                TaskStickyLine(taskID: display.card != nil && !checked ? row?.id : nil, model: model) // Sticky hook: the working card's own sticky
            }
        }
        .contextMenu { if let row, !checked, !display.provisional { NestActions(taskID: row.id, id: display.id, title: display.title, nest: display.nest, model: model) } }
        .modifier(TodayRowAccessibility(display: display, doneStrip: doneStrip, checked: checked, greyed: greyed,
                                         why: doneStrip == nil ? row?.why : nil, looksDone: checked ? nil : looksDone, model: model))
    }
}

/// One element per row: the title, its reason, and everything the row can do, attached once.
private struct TodayRowAccessibility: ViewModifier {
    let display: TodayDisplay
    let doneStrip: Strip?
    let checked: Bool
    let greyed: Bool
    let why: WhyLine?
    let looksDone: String?
    let model: PanelModel

    func body(content: Content) -> some View {
        let row = display.row
        let working: String? = display.card.map { $0.live ? "Working on it for \(elapsedWords(since: $0.started, now: model.now))" : "Started, \(sinceWords($0.started, clock: model.clock))" }
        let value = spokenParts([checked ? "Done" : nil, working, display.card == nil ? nil : row.flatMap { model.taskSticky($0.id) }.map { "Note: \($0)" }, display.card == nil ? nestSpoken(display.nest) : nil, row?.dueLine, row?.project.map { "Project \($0)" }, why?.factsText, looksDone,
                                 model.inlineMessages[display.id], model.blockResults[display.id]?.text, model.startNotes[display.id]?.text])
        let canAct = !checked && !greyed && !display.provisional
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(display.title)
            .accessibilityValue(value)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(canAct ? "Marks it done" : "")
            .accessibilityAction { if canAct, let row { model.complete(row) } }
            .accessibilityActions {
                if canAct, let row {
                    if model.startsInClaude { Button("Start in Claude") { model.startInClaude(StartTarget(kind: .task, id: row.id), from: display.id) } }
                    if let slot = row.blockSlot, model.planActions.canReschedule {
                        Button("Block time") { model.blockTime(taskID: row.id, slot: slot, from: display.id) }
                    }
                    if !model.movesWithParent(row.id) { Button("Move to Later") { model.moveOutOfToday(row) } }
                    if looksDone != nil { Button("Not yet") { model.notYet(row) } }
                    if let url = why?.originURL { Button("Open the source") { model.open(url) } }
                    NestActions(taskID: row.id, id: display.id, title: display.title, nest: display.nest, model: model)
                    if display.card != nil { Button(model.taskSticky(row.id) == nil ? "Add a note" : "Edit note") { model.beginTaskSticky(row.id) } } // Sticky hook
                }
                if doneStrip?.canUndo ?? (display.phase == .checked && display.undoOffered) {
                    Button("Undo") { model.undo(display.id) }
                }
                if model.blockResults[display.id]?.changeID != nil {
                    Button("Undo block") { model.undoBlock(display.id) }
                }
                if let script = model.startNotes[display.id]?.terminalScript {
                    Button("Use Terminal instead") { Task { await model.openTerminal(script, from: display.id) } }
                }
            }
    }
}

/// Measures words the way they'll be drawn, for choices that have to be made before layout. Every font here is the current theme's,
/// in the same role the view draws the words in, so what's measured is what's drawn.
enum TextMeasure {
    private static var type: ThemeType { Theme.active.type }

    // MARK: Caches
    // Rows re-measure their words every time they render, and the same few dozen titles, dates and buttons come round again and again.
    // Every result is kept until the theme or text size changes (`Theme.activeGeneration`), which is the only thing that can change it:
    // the fonts and tracking all come from `Theme.active`. A size cap keeps a long-running panel from growing without bound.

    private struct FontKey: Hashable {
        let style: TypeStyle
        let weight: Font.Weight
        let role: TypeRole
        let digits: Bool
        let italic: Bool
    }

    private struct WidthKey: Hashable {
        let text: String
        let font: FontKey
    }

    private struct LinesKey: Hashable {
        let text: String
        let font: FontKey
        let width: CGFloat
    }

    private struct FitKey: Hashable {
        let title: String
        let width: CGFloat
        let weight: Font.Weight
    }

    nonisolated(unsafe) private static var generation = -1
    nonisolated(unsafe) private static var fonts: [FontKey: NSFont] = [:]
    nonisolated(unsafe) private static var widths: [WidthKey: CGFloat] = [:]
    nonisolated(unsafe) private static var lineBreaks: [LinesKey: [String]] = [:]
    nonisolated(unsafe) private static var fits: [FitKey: String] = [:]
    private static let cap = 4000

    /// How many measurements have been worked out rather than remembered, for tests.
    nonisolated(unsafe) private(set) static var computed = 0

    private static func validate() {
        guard generation != Theme.activeGeneration else { return }
        generation = Theme.activeGeneration
        fonts.removeAll()
        widths.removeAll()
        lineBreaks.removeAll()
        fits.removeAll()
    }

    private static func font(_ key: FontKey) -> NSFont {
        validate()
        if let known = fonts[key] { return known }
        let made = type.nsFont(key.style, key.weight, role: key.role, digits: key.digits, italic: key.italic)
        fonts[key] = made
        return made
    }

    /// Words at their font, with the role's tracking as kern, as `.type` draws them.
    private static func width(_ text: String, _ key: FontKey) -> CGFloat {
        let font = font(key)
        let cacheKey = WidthKey(text: text, font: key)
        if let known = widths[cacheKey] { return known }
        computed += 1
        let measured = ceil(NSAttributedString(string: text, attributes: type.attributes(font, role: key.role)).size().width)
        if widths.count >= cap { widths.removeAll(keepingCapacity: true) }
        widths[cacheKey] = measured
        return measured
    }

    /// How many lines a note wraps to at a width.
    static func noteLines(_ text: String, width: CGFloat) -> Int {
        lines(text, FontKey(style: .note, weight: .regular, role: .chrome, digits: false, italic: false), width: width).count
    }

    static func note(_ text: String, weight: Font.Weight = .regular) -> CGFloat {
        width(text, FontKey(style: .note, weight: weight, role: .chrome, digits: false, italic: false))
    }

    /// A note drawn with fixed-width digits, as dates and timers are. Italic in a family with no italic face is drawn slanted, and
    /// measured with the slant's overhang.
    static func noteDigits(_ text: String, weight: Font.Weight = .regular, italic: Bool = false) -> CGFloat {
        let base = width(text, FontKey(style: .note, weight: weight, role: .chrome, digits: true, italic: italic))
        return italic && !type.hasItalicCached(.note, role: .chrome) ? base + ThemeType.obliqueOverhang(type.size(.note)) : base
    }

    /// A title-size number with fixed-width digits, as the large working timer draws it.
    static func titleDigits(_ text: String, weight: Font.Weight = .medium) -> CGFloat {
        width(text, FontKey(style: .title, weight: weight, role: .chrome, digits: true, italic: false))
    }

    static func body(_ text: String, weight: Font.Weight) -> CGFloat {
        width(text, bodyFont(weight))
    }

    /// Body-size words in the chrome role, such as a bracket tick.
    static func bodyChrome(_ text: String, weight: Font.Weight = .regular) -> CGFloat {
        width(text, FontKey(style: .body, weight: weight, role: .chrome, digits: false, italic: false))
    }

    /// A task title's font. The panel has only ever drawn titles at regular, medium and semibold.
    private static func bodyFont(_ weight: Font.Weight) -> FontKey {
        FontKey(style: .body, weight: weight == .semibold ? .semibold : (weight == .medium ? .medium : .regular), role: .content, digits: false, italic: false)
    }

    /// One line that fits a width: the whole title, or as much of it as fits before an ellipsis, cut at a character. A row draws exactly
    /// this string, so it never truncates on its own and a pill title can land on the same glyphs.
    static func fitLine(_ title: String, width: CGFloat, weight: Font.Weight) -> String {
        validate()
        let key = FitKey(title: title, width: width, weight: weight)
        if let known = fits[key] { return known }
        let fitted = cutLine(title, width: width, weight: weight)
        if fits.count >= cap { fits.removeAll(keepingCapacity: true) }
        fits[key] = fitted
        return fitted
    }

    private static func cutLine(_ title: String, width: CGFloat, weight: Font.Weight) -> String {
        let flat = title.replacingOccurrences(of: "\n", with: " ")
        if body(flat, weight: weight) <= width { return flat }
        let characters = Array(flat)
        func candidate(_ count: Int) -> String {
            String(characters.prefix(count)).trimmingCharacters(in: .whitespaces) + type.ellipsis
        }
        var low = 0
        var high = characters.count
        while low < high {
            let middle = (low + high + 1) / 2
            if body(candidate(middle), weight: weight) <= width { low = middle } else { high = middle - 1 }
        }
        return candidate(low)
    }

    /// Where text breaks at a width, line by line, by the same rules Text wraps with.
    private static func lines(_ text: String, _ key: FontKey, width: CGFloat) -> [String] {
        let font = font(key)
        let cacheKey = LinesKey(text: text, font: key, width: width)
        if let known = lineBreaks[cacheKey] { return known }
        computed += 1
        let storage = NSTextStorage(string: text, attributes: type.attributes(font, role: key.role))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var lines: [String] = []
        let glyphs = layout.glyphRange(for: container)
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, range, _ in
            let characters = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
            lines.append((text as NSString).substring(with: characters).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if lineBreaks.count >= cap { lineBreaks.removeAll(keepingCapacity: true) }
        lineBreaks[cacheKey] = lines
        return lines
    }

    /// How tall a body line's own words are, leaving the wrapped line below it alone.
    static var firstLineHeight: CGFloat { type.firstLineHeight }

    /// One body line to the next: in Classic, 16 pt type at a line height of 22.
    static var bodyLineStep: CGFloat { type.bodyLineStep }

    /// The first line as it's drawn, which is what a pill title can hand over to.
    static func firstLine(_ title: String, column: CGFloat, weight: Font.Weight) -> String? {
        lines(title, bodyFont(weight), width: column).first
    }
}

/// While a row's words are in a chip, the row itself is gone at once, not fading, so the two can't both show. What takes its place comes up as the chip goes.
struct GivesWordsToChip: ViewModifier {
    let id: RowID
    let model: PanelModel

    func body(content: Content) -> some View {
        let held = model.flightHolds(id)
        content.animation(held ? nil : Motion.contentIn) { $0.opacity(held ? 0 : 1) }
    }
}

/// A row compressed to one line: what happened, and a way back.
struct StripRow: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let id: RowID
    let strip: Strip
    let model: PanelModel
    /// The column of the words it replaces.
    var textLeading: CGFloat = StageGeometry.rowTextLeading
    /// Where its Undo goes, when it isn't the model's own record for this row.
    var onUndo: (() -> Void)?
    @Environment(\.ink) private var ink
    /// Undo can't be pressed for its first moments. It arrives where the button that made this strip just was, and the second half of a
    /// double-click must not take the change straight back.
    @State private var armed = false

    static let undoArmsAfter: Duration = .milliseconds(400)

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(verbatim: strip.text)
                .type(.body)
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(strip.text)
            ZStack {
                if strip.canUndo {
                    QuietButton("Undo") { undo() }
                        .padding(.horizontal, -RowButton.gap / 2)
                        .allowsHitTesting(armed)
                        .transition(.opacity.animation(Motion.contentOut))
                }
            }
            .frame(minWidth: 40)
        }
        .padding(.leading, textLeading)
        .padding(.trailing, StageGeometry.gutter)
        .frame(height: StageGeometry.rowHeight)
        .task(id: strip.token) {
            armed = false
            try? await Task.sleep(for: Self.undoArmsAfter)
            if !Task.isCancelled { armed = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strip.text)
        .accessibilityActions {
            if strip.canUndo { Button("Undo") { undo() } }
        }
    }

    private func undo() {
        if let onUndo { onUndo() } else { model.undo(id) }
    }
}

// MARK: - 4. Suggested

struct SuggestedBlock: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        let rows = model.displayPicks
        let count = rows.filter { $0.phase == nil }.count
        // Step 5: the group as a container, or its label beside its rows.
        switch theme.structure.groups {
        case .inline:
            VStack(alignment: .leading, spacing: 0) {
                GroupHeader(text: "Suggested", count: count, number: 2)
                pickRows(rows)
            }
        case .contained(let style):
            VStack(alignment: .leading, spacing: 0) {
                GroupHeader(text: "Suggested", count: count, number: 2)
                pickRows(rows)
            }
            .modifier(ContainedGroup(style: style))
        case .sidebar(let style):
            SidebarGroup(style: style, text: "Suggested", count: count, number: 2) { pickRows(rows) }
        }
    }

    private func pickRows(_ rows: [PickDisplay]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            let strip: Bool = if case .strip? = row.phase { true } else { false }
            ZStack(alignment: .topLeading) {
                if case .strip(let strip)? = row.phase {
                    StripRow(id: row.id, strip: strip, model: model).transition(.rowSwap)
                } else {
                    pickRow(row.pick, id: row.id).transition(.rowSwap)
                }
            }
            .geometryGroup()
            .clipped()
            .modifier(GivesWordsToChip(id: row.id, model: model))
            .reportFrame(row.id, to: model)
            .modifier(RowCell(id: row.id, index: index, count: rows.count, node: strip ? nil : .row))
            .id(row.id)
            // Room in Today can bring another one in: it opens like the block does, with no hole first.
            .transition(.blockOpens(id: "pick:\(row.id)"))
        }
    }

    private func pickRow(_ pick: PickContent, id: RowID) -> some View {
        var spec = RowSpec(id: id, title: pick.title)
        // A deadline isn't a task to add or tick, and its flag says so.
        spec.leading = pick.isDeadline ? .glyph("flag") : .plus(label: "Add to Today") { model.addPick(pick) }
        spec.trailing = .chip(pick.chip)
        spec.project = pick.project
        spec.hovered = model.isHovered(id)
        spec.inCursor = model.isCursor(id)
        spec.detailHelp = pick.why.map { "\(pick.title)\n\($0.factsText)" }
        spec.buttons = [pick.isDeadline ? nil : RowButton(title: "Today", label: "Add to Today: \(pick.title)") { model.addPick(pick) },
                        model.startButton(pick.startTarget, row: id, title: pick.title),
                        model.sourceButton(pick.why?.originURL)].compactMap { $0 }
        spec.revealed = model.reveals(id)
        model.applyDrag(to: &spec)
        return TaskRow(spec: spec, model: model, cursorSpace: cursorSpace) {
            BlockResultLine(id: id, model: model)
            StartNoteLine(id: id, model: model)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pick.title)
        .accessibilityValue(spokenParts([pick.why?.factsText, pick.project.map { "Project \($0)" }, model.blockResults[id]?.text, model.startNotes[id]?.text]))
        // A deadline has one action, so like a Today row it's something to press, and pressing it does that.
        .accessibilityAddTraits(pick.isDeadline ? .isButton : [])
        .accessibilityHint(pick.isDeadline ? "Starts a Claude thread about it" : "")
        .accessibilityAction { if pick.isDeadline, model.startsInClaude, let target = pick.startTarget { model.startInClaude(target, from: id) } }
        .accessibilityActions {
            if !pick.isDeadline { Button("Add to Today") { model.addPick(pick) } }
            if model.startsInClaude, let target = pick.startTarget { Button("Start in Claude") { model.startInClaude(target, from: id) } }
            if let slot = pick.blockSlot, model.planActions.canReschedule { Button("Block time") { model.blockTime(taskID: pick.itemID, slot: slot, from: id) } }
            if model.blockResults[id]?.changeID != nil { Button("Undo block") { model.undoBlock(id) } }
            if let url = pick.why?.originURL { Button("Open the source") { model.open(url) } }
        }
    }
}
