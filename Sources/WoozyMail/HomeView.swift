// Home puts the daily summary above mail and the schedule on smaller panels, with all three side by side on wide screens.
import AppKit
import SwiftUI
import WoozyMailCore

struct HomeScreen: View {
    @Bindable var model: AppModel
    var compact: Bool
    /// The rail of places is at its left: the panel starts at the window's top like a sheet, with no gap on the rail's side.
    var railed = false
    @Environment(\.ink) private var ink
    @Environment(\.accentHex) private var accentHex
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var look: HomeLook {
        HomeLook.make(ink: ink, picked: AccentColour.parse(accentHex), picture: model.homeBackdrop.map { ($0.bright, $0.dark) })
    }

    /// The panel starts under the title bar's switch.
    static let top: CGFloat = 44
    private static let gap: CGFloat = 8

    var body: some View {
        let content = model.homeContent
        let look = self.look
        let shape = RoundedRectangle(cornerRadius: ink.radius.sheet, style: .continuous)
        ZStack {
            HomeBackdrop(look: look, picture: model.homeBackdrop)
            dashboard(content).environment(\.homeLook, look)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth))
        .shadows(ink.sheet.shadows, shape: shape)
        .padding(.top, railed ? Self.gap : Self.top)
        .padding(.leading, railed ? 0 : Self.gap)
        .padding([.trailing, .bottom], Self.gap)
        .ignoresSafeArea(edges: .top)
    }

    /// Keep a single scroll surface at every size. In a short window the last project and to-do stay reachable.
    private func dashboard(_ content: HomeContent) -> some View {
        GeometryReader { proxy in
            let summaryAbove = compact || proxy.size.width < 1000
            let inset = summaryAbove ? Space.xl : HomeSpace.panel
            let inner = max(0, proxy.size.width - 2 * inset)
            let panel = Group {
                if summaryAbove {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        HStack(alignment: .top, spacing: Space.xl) {
                            dateSummary(content, inline: true)
                                .frame(width: inner * 0.6, alignment: .leading)
                            nextBlock(content.next, inline: true)
                        }
                        HomeHairline(vertical: false)
                        if compact {
                            NeedsColumn(model: model, content: content)
                            HomeHairline(vertical: false)
                            SideLists(model: model, content: content)
                        } else {
                            workColumns(content, width: inner, mailWidth: inner * 0.6, leading: 0)
                        }
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            dateSummary(content, inline: false)
                            Spacer(minLength: Space.xl)
                            nextBlock(content.next, inline: false)
                        }
                        .padding(.trailing, HomeSpace.panel / 2)
                        .frame(width: inner * 0.22, alignment: .leading)
                        HomeHairline(vertical: true)
                        workColumns(content, width: inner * 0.78 - 0.5, mailWidth: inner * 0.5, leading: HomeSpace.panel / 2)
                    }
                }
            }
            .padding(inset)
            .frame(minHeight: proxy.size.height, alignment: .topLeading)
            if isSnapshot {
                panel.frame(maxHeight: .infinity, alignment: .topLeading).clipped()
            } else {
                ScrollView(.vertical) { panel }.scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func workColumns(_ content: HomeContent, width: CGFloat, mailWidth: CGFloat, leading: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            NeedsColumn(model: model, content: content)
                .padding(.leading, leading)
                .padding(.trailing, HomeSpace.panel / 2)
                .frame(width: mailWidth, alignment: .leading)
            HomeHairline(vertical: true)
            SideLists(model: model, content: content)
                .padding(.leading, HomeSpace.panel / 2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(width: width, alignment: .leading)
    }

    // MARK: Today

    private func dateSummary(_ content: HomeContent, inline: Bool) -> some View {
        // The date stays emphatic without overpowering the daily sentence and mail work.
        let size = inline ? min(HomeType.dateNarrow, 34) : min(HomeType.date, 56)
        return VStack(alignment: .leading, spacing: 0) {
            HomeLabel(text: "Today")
            Group {
                if inline {
                    Text("\(content.month) \(content.day)")
                } else {
                    VStack(alignment: .leading, spacing: size * HomeSpace.dateLeading) {
                        Text(content.month)
                        Text(content.day)
                    }
                }
            }
            .font(ink.displayFont(size: size, weight: .heavy))
            .tracking(ink.style.display.tracking.map { $0 * size * ink.style.display.scale } ?? -1)
            .roleCase(.display)
            .foregroundStyle(look.loudWords)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.top, inline ? Space.s : Space.l)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(content.month) \(content.day)")
            Text(content.dateLine)
                .type(.body)
                .foregroundStyle(look.quietWords)
                .padding(.top, Space.s)
            Text(content.sentence)
                .type(.body)
                .foregroundStyle(look.loudWords)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, inline ? Space.m : Space.xl)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today")
    }

    /// The label, the figure and the title, each saying something the others don't.
    private func nextBlock(_ next: HomeContent.Next, inline: Bool) -> some View {
        let figure = inline ? min(HomeType.figure, 30) : HomeType.figure
        return Button {
            model.show(.calendar)
            model.calendar.showToday()
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                HomeLabel(text: next.label == "Today" ? "Calendar" : next.label)
                Text(next.figure)
                    .font(ink.displayFont(size: figure, weight: .heavy))
                    .tracking(ink.style.display.tracking.map { $0 * figure * ink.style.display.scale } ?? -0.5)
                    .roleCase(.display)
                    .foregroundStyle(look.loudWords)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(next.title)
                    .type(.body)
                    .foregroundStyle(look.loudWords)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeFocusRing(radius: ink.radius.compact))
        .help("Open the calendar on today")
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Middle: Needs you

private struct NeedsColumn: View {
    @Environment(\.homeLook) private var look
    @Bindable var model: AppModel
    var content: HomeContent
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: HomeSpace.cardGap) {
            // No count here: the sentence at the left says how many, and the cards show them.
            HomeLabel(text: "Needs you").padding(.bottom, Space.s)
            if content.cards.isEmpty {
                Text("Nobody is waiting on you.")
                    .type(.body)
                    .foregroundStyle(look.loudWords)
                if !content.reading.isEmpty {
                    HomeLabel(text: "Just for reading").padding(.top, Space.xl)
                    HomeList(rows: content.reading) { model.openHome($0) }
                }
            } else {
                ForEach(content.cards) { card in
                    HomeCard(card: card, picked: model.homeCursor == card.id) { model.openHomeEmail(card.id) }
                }
                if content.more > 0 {
                    Button { model.openMoreNeeding() } label: {
                        Text("\(content.more) more")
                            .type(.note, .semibold)
                            .foregroundStyle(look.quietWords)
                            .padding(.vertical, Space.xs)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(HomeFocusRing(radius: ink.radius.compact))
                    .help("Open Mail")
                    .padding(.top, Space.xs)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs you")
    }
}

// MARK: - Right: two quiet lists

private struct SideLists: View {
    @Environment(\.homeLook) private var look
    @Bindable var model: AppModel
    var content: HomeContent

    var body: some View {
        // The loose to-dos come only when there is room for them under the projects.
        ViewThatFits(in: .vertical) {
            lists(todos: true)
            lists(todos: false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Calendar and projects")
    }

    private func lists(todos: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HomeLabel(text: "Calendar today")
            if content.events.isEmpty {
                quiet("Nothing on today.")
            } else {
                HomeList(rows: content.events) { model.openHome($0) }
            }
            if model.projects.isOn {
                HomeLabel(text: "Projects").padding(.top, Space.xl)
                if content.projects.isEmpty {
                    quiet("Nothing can start.")
                } else {
                    HomeList(rows: content.projects) { model.openHome($0) }
                }
            }
            if todos, !content.todos.isEmpty {
                HomeLabel(text: "To do today").padding(.top, Space.xl)
                HomeList(rows: content.todos) { model.openHome($0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func quiet(_ words: String) -> some View {
        Text(words)
            .type(.note)
            .foregroundStyle(look.quietWords)
            .padding(.top, Space.m)
    }
}

// MARK: - Pieces

/// A label in the app's own section style: note, semibold, sentence case, in quiet white, read as a heading.
struct HomeLabel: View {
    @Environment(\.homeLook) private var look
    var text: String

    var body: some View {
        Text(text)
            .type(.note, .semibold, role: .label)
            .foregroundStyle(look.quietWords)
            .lineLimit(1)
            .modifier(SpokenAsWritten(words: text))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A hairline between columns (or between stacked blocks in a narrow window).
private struct HomeHairline: View {
    @Environment(\.homeLook) private var look
    var vertical: Bool

    var body: some View {
        Rectangle().fill(look.hairlineColour)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
            .frame(maxWidth: vertical ? nil : .infinity, maxHeight: vertical ? .infinity : nil)
            .accessibilityHidden(true)
    }
}

/// One email that needs him: a plain card with the account's bar, the ask, who and when, and a pill for what is pressing.
private struct HomeCard: View {
    var card: HomeContent.Card
    var picked: Bool
    var open: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.homeLook) private var look
    @Environment(\.homeHoverOff) private var hoverOff
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
        Button(action: open) {
            HStack(spacing: Space.m) {
                Capsule().fill(ink.accountDot(card.account))
                    .frame(width: HomeSpace.bar.width, height: HomeSpace.bar.height)
                VStack(alignment: .leading, spacing: 0) {
                    Text(card.title)
                        .type(.body, .medium)
                        .foregroundStyle(ink.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(card.meta)
                        .type(.note)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let pill = card.pill { HomeCardPill(pill: pill) }
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .frame(minHeight: HomeSpace.card)
            .background(shape.fill(ink.style.cards == .ruled ? look.loudWords.opacity(hovering ? 0.06 : 0)
                                   : look.card.with(alpha: min(1, look.card.a + (hovering ? 0.06 : 0))).color))
            .blockOutline(ink, shape: shape)
            .hardShadow(ink, shape: shape)
            // A ruled style: the cards are rows on rules.
            .rowRule()
            .overlay {
                if picked { shape.inset(by: -3).strokeBorder(look.loudWords.opacity(0.9), lineWidth: Stroke.ring) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .modifier(HomeFocusRing(radius: ink.radius.card))
        .onHover { hovering = $0 && !hoverOff }
        .animation(Moves.hover, value: hovering)
        .help("Open in Mail")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([card.title, card.meta, card.pill?.words].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }
}

/// A card's trailing pill, only for a fact nothing else on the card says: filled in the accent when pressing, pale otherwise.
private struct HomeCardPill: View {
    var pill: HomeContent.Pill
    @Environment(\.ink) private var ink

    var body: some View {
        if ink.style.cards == .ruled {
            // A ruled style: an underlined word, red only when it is pressing.
            Text(pill.words)
                .type(.small, .regular, role: .label)
                .underline()
                .foregroundStyle(pill.filled ? ink.accentText : ink.primary)
                .lineLimit(1)
                .fixedSize()
                .frame(height: HomeSpace.pillHeight)
        } else {
            Text(pill.words)
                .type(.small, .semibold)
                .foregroundStyle(pill.filled ? ink.onAccent : ink.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Space.s)
                .frame(height: HomeSpace.pillHeight)
                .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(pill.filled ? ink.accent : ink.selection))
        }
    }
}

/// A quiet list straight on the panel: its mark, a white title of up to two lines, a quiet meta line, hairlines between.
private struct HomeList: View {
    @Environment(\.homeLook) private var look
    var rows: [HomeContent.Row]
    var open: (HomeContent.Row.Opens) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle().fill(look.hairlineColour).frame(height: 0.5).accessibilityHidden(true)
                }
                HomeListRow(row: row) { open(row.opens) }
            }
        }
        .padding(.top, Space.xs)
    }
}

private struct HomeListRow: View {
    @Environment(\.homeLook) private var look
    var row: HomeContent.Row
    var open: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.homeHoverOff) private var hoverOff
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                lead
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(row.title)
                        .type(.note, row.now ? .semibold : .regular)
                        .foregroundStyle(look.loudWords)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let meta = row.meta {
                        Text(meta)
                            .type(.small)
                            .foregroundStyle(look.quietWords)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Space.m - 2)
            .background {
                RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                    .fill(look.loudWords.opacity(hovering ? 0.08 : 0))
                    .padding(.horizontal, -Space.s)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeFocusRing(radius: ink.radius.compact))
        .onHover { hovering = $0 && !hoverOff }
        .animation(Moves.hover, value: hovering)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var lead: some View {
        switch row.mark {
        case .time(let time):
            Text(time)
                .type(.small, row.now ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(row.now ? look.loudWords : look.quietWords)
                .lineLimit(1)
                .frame(width: HomeSpace.timeColumn, alignment: .leading)
        case .project(let project):
            square(ink.projectColour(project))
        case .account(let account):
            square(ink.accountDot(account))
        case .todo:
            // The app's own to-do circle. A click here opens Tasks; it never ticks the task.
            ink.mark.strokeBorder(look.quietWords, lineWidth: Stroke.outline)
                .frame(width: HomeSpace.todoCircle, height: HomeSpace.todoCircle)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
        }
    }

    private func square(_ colour: Color) -> some View {
        Rectangle().fill(colour).frame(width: HomeSpace.bullet, height: HomeSpace.bullet)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
    }

    private var help: String {
        switch row.opens {
        case .email: "Open in Mail"
        case .event: "Open in the calendar"
        case .project: "Open the project"
        case .tasks: "Open Tasks"
        }
    }

    private var spoken: String {
        var parts: [String] = []
        if case .time(let time) = row.mark { parts.append(time) }
        parts.append(row.title)
        if let meta = row.meta { parts.append(meta) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - The backdrop

/// One colour fading from its lightest at the top leading corner to a deeper shade of itself at the bottom trailing one; or
/// his picture, darkened and softly blurred, under a flat veil of that colour.
private struct HomeBackdrop: View {
    var look: HomeLook
    var picture: HomePicture?
    @Environment(\.ink) private var ink

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [look.ground.color, look.deep.color], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let picture {
                    Image(decorative: picture.image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        // A small still (an Aerial's) is spread a long way: blur it until its pixels are gone.
                        .blur(radius: picture.image.width < 900 ? 28 : 6, opaque: true)
                        .pictureTreatment(ink.style)
                        .clipped()
                    // Darken the picture itself first, so the veil can stay light.
                    Color(white: look.darken).blendMode(.multiply)
                    look.veil.with(alpha: look.veilOpacity).color
                    FilmGrain(strength: ink.style.grain)
                    HalftoneScreen(strength: ink.style.halftone)
                }
            }
            .compositingGroup()
        }
        .accessibilityHidden(true)
    }
}

/// The keyboard focus ring on Home: white, since the accent may not read on the panel; drawn only with keyboard navigation
/// on, as `FocusRing` is.
private struct HomeFocusRing: ViewModifier {
    @Environment(\.homeLook) private var look
    var radius: CGFloat
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.overlay {
            if FocusRing.draws(focused: focused, keyboardNavigation: NSApplication.shared.isFullKeyboardAccessEnabled) {
                RoundedRectangle(cornerRadius: radius + 2, style: .continuous)
                    .strokeBorder(look.loudWords.opacity(0.9), lineWidth: Stroke.ring)
                    .padding(-2 - Stroke.ring / 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension EnvironmentValues {
    /// Live pictures only: the pointer over the screen while they are taken is not his, so nothing lights under it.
    @Entry var homeHoverOff = false
    /// Home's colours, for the pieces drawn on its panel.
    @Entry var homeLook: HomeLook = HomeLook(ground: .init(0, 0, 0), deep: .init(0, 0, 0), darken: 1, veilOpacity: 0, brightest: .init(0, 0, 0),
                                            darkest: .init(0, 0, 0), card: .init(1, 1, 1, 0.88))
}
