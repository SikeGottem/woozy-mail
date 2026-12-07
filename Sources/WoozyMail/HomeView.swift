// The Home screen: one rounded panel laid on a soft picture under a theme-tinted veil, in three columns split by hairlines: the date, a sentence and the next event at the left; the emails that need him as frosted cards in the middle; today's events and the projects' next steps as quiet lists at the right. In a narrow window the three stack and scroll.
import AppKit
import SwiftUI
import WoozyMailCore

struct HomeScreen: View {
    @Bindable var model: AppModel
    var compact: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    /// The panel starts under the title bar's switch.
    static let top: CGFloat = 44
    private static let gap: CGFloat = 8

    var body: some View {
        let content = model.homeContent
        let look = HomeLook.make(ink: ink, picture: model.homePicture.map { ($0.bright, $0.dark) })
        let shape = RoundedRectangle(cornerRadius: ink.radius.sheet, style: .continuous)
        ZStack {
            HomeBackdrop(look: look, picture: model.homePicture)
            Group {
                if compact { narrow(content, look: look) } else { wide(content, look: look) }
            }
            .environment(\.homeLook, look)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth))
        .shadows(ink.sheet.shadows, shape: shape)
        .padding(.top, Self.top)
        .padding([.leading, .trailing, .bottom], Self.gap)
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .bottom) { toasts }
    }

    // MARK: Wide: three columns

    private func wide(_ content: HomeContent, look: HomeLook) -> some View {
        GeometryReader { proxy in
            let inner = proxy.size.width - HomeSpace.panel * 2
            HStack(alignment: .top, spacing: 0) {
                leftColumn(content, narrow: false)
                    .frame(width: inner * 0.22, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.trailing, HomeSpace.panel / 2)
                HomeHairline(vertical: true)
                NeedsColumn(model: model, content: content)
                    .padding(.horizontal, HomeSpace.panel / 2)
                    .frame(width: inner * 0.5, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .top)
                HomeHairline(vertical: true)
                SideLists(model: model, content: content)
                    .padding(.leading, HomeSpace.panel / 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(HomeSpace.panel)
        }
    }

    // MARK: Narrow: stacked, scrolling

    @ViewBuilder private func narrow(_ content: HomeContent, look: HomeLook) -> some View {
        let stack = VStack(alignment: .leading, spacing: Space.xxl) {
            leftColumn(content, narrow: true)
            HomeHairline(vertical: false)
            NeedsColumn(model: model, content: content)
            HomeHairline(vertical: false)
            SideLists(model: model, content: content)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        if isSnapshot {
            stack.frame(maxHeight: .infinity, alignment: .top).clipped()
        } else {
            ScrollView(.vertical) { stack }.scrollIndicators(.automatic)
        }
    }

    // MARK: The left column

    @ViewBuilder private func leftColumn(_ content: HomeContent, narrow: Bool) -> some View {
        let size = narrow ? HomeType.dateNarrow : HomeType.date
        VStack(alignment: .leading, spacing: 0) {
            HomeLabel(text: "Today")
            VStack(alignment: .leading, spacing: size * HomeSpace.dateLeading) {
                Text(content.month)
                Text(content.day)
            }
            .font(ink.face.font(size: size, weight: .heavy))
            .tracking(-1)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.top, Space.l)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(content.month) \(content.day)")
            Text(content.dateLine)
                .font(ink.face.font(size: HomeType.cardTitle, weight: .regular))
                .foregroundStyle(.white.opacity(HomeLook.quiet))
                .padding(.top, Space.s)
            Text(content.sentence)
                .font(ink.face.font(size: HomeType.cardTitle, weight: .regular))
                .foregroundStyle(.white)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.xl)
            if narrow {
                nextBlock(content.next).padding(.top, Space.xl)
            } else {
                Spacer(minLength: Space.xl)
                nextBlock(content.next)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today")
    }

    private func nextBlock(_ next: HomeContent.Next) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HomeLabel(text: next.label)
            Text(next.figure)
                .font(ink.face.font(size: HomeType.figure, weight: .heavy))
                .tracking(-0.5)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Button {
                model.show(.calendar)
                model.calendar.showToday()
            } label: {
                HomeWhitePill(text: next.pill)
            }
            .buttonStyle(.plain)
            .modifier(HomeFocusRing(radius: HomeSpace.pillHeight / 2 + 2))
            .help(next.figure == "Clear" ? "Open the calendar" : "\(next.pill). Open the calendar on today")
        }
        .accessibilityElement(children: .combine)
    }

    private var toasts: some View {
        VStack(spacing: Space.s) {
            ForEach(model.shownToasts.reversed()) { toast in
                ToastView(text: toast.text, action: toast.action, extra: toast.extra, countdown: toast.countdown ? toast.duration : nil,
                          runExtra: { model.runToastExtra(toast.id) }) { model.runToastAction(toast.id) }
                    .allowsHitTesting(toast.action != nil)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.bottom, Space.xl + Self.gap)
    }
}

// MARK: - Middle: Needs you

private struct NeedsColumn: View {
    @Bindable var model: AppModel
    var content: HomeContent
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: HomeSpace.cardGap) {
            HStack(alignment: .center) {
                HomeLabel(text: "Needs you")
                Spacer(minLength: Space.s)
                // Kept out of the line's height, so this label sits level with the other columns'.
                HomeCountPill(text: content.needPill).padding(.vertical, -8)
            }
            .padding(.bottom, Space.m - HomeSpace.cardGap + Space.s)
            if content.cards.isEmpty {
                Text("Nobody is waiting on you.")
                    .font(ink.face.font(size: HomeType.cardTitle, weight: .regular))
                    .foregroundStyle(.white)
                    .padding(.top, Space.xs)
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
                            .font(ink.face.font(size: HomeType.meta, weight: .semibold))
                            .foregroundStyle(.white.opacity(HomeLook.quiet))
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
    @Bindable var model: AppModel
    var content: HomeContent
    @Environment(\.ink) private var ink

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
            HomeLabel(text: "Calendar · today")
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
            .font(ink.face.font(size: HomeType.listTitle, weight: .regular))
            .foregroundStyle(.white.opacity(HomeLook.quiet))
            .padding(.top, Space.m)
    }
}

// MARK: - Pieces

/// A tiny tracked uppercase label in quiet white, read as a heading.
struct HomeLabel: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        Text(text.uppercased())
            .font(ink.face.font(size: HomeType.label, weight: .semibold))
            .tracking(HomeType.labelTracking)
            .foregroundStyle(.white.opacity(HomeLook.quiet))
            .lineLimit(1)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A hairline between columns (or between stacked blocks in a narrow window).
private struct HomeHairline: View {
    var vertical: Bool

    var body: some View {
        Rectangle().fill(.white.opacity(HomeLook.hairline))
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
            .frame(maxWidth: vertical ? nil : .infinity, maxHeight: vertical ? .infinity : nil)
            .accessibilityHidden(true)
    }
}

/// The count beside "Needs you": white words in a see-through white pill.
private struct HomeCountPill: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        Text(text)
            .font(ink.face.font(size: HomeType.meta, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, Space.m - Space.xs)
            .frame(height: HomeSpace.pillHeight + 4)
            .background(Capsule().fill(.white.opacity(HomeLook.countPill)))
    }
}

/// The left column's pill: white, with a dot in the veil's colour and the event's title in small uppercase.
private struct HomeWhitePill: View {
    var text: String
    @Environment(\.ink) private var ink
    @Environment(\.homeLook) private var look

    var body: some View {
        HStack(spacing: Space.s - 2) {
            Circle().fill(look.veil.color).frame(width: 6, height: 6)
            Text(text.uppercased())
                .font(ink.face.font(size: HomeType.pill, weight: .bold))
                .tracking(HomeType.pillTracking)
                .foregroundStyle(look.veil.color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, Space.m - 2)
        .frame(height: HomeSpace.pillHeight + 4)
        .background(Capsule().fill(.white.opacity(HomeLook.whitePill)))
        .accessibilityLabel(text)
    }
}

/// One email that needs him: a frosted card with the account's bar, the ask, who and when, and a pill for what is pressing.
private struct HomeCard: View {
    var card: HomeContent.Card
    var picked: Bool
    var open: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.homeLook) private var look
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.box, style: .continuous)
        Button(action: open) {
            HStack(spacing: Space.m) {
                Capsule().fill(ink.accountDot(card.account))
                    .frame(width: HomeSpace.bar.width, height: HomeSpace.bar.height)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(card.title)
                        .font(ink.face.font(size: HomeType.cardTitle, weight: .medium))
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Text(card.meta)
                        .font(ink.face.font(size: HomeType.meta, weight: .regular))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let pill = card.pill { HomeCardPill(pill: pill) }
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .frame(minHeight: HomeSpace.card)
            .background {
                ZStack {
                    if !isSnapshot, !ink.increaseContrast { shape.fill(.ultraThinMaterial) }
                    shape.fill(look.card.with(alpha: min(1, look.card.a + (hovering ? 0.08 : 0))).color)
                }
            }
            .overlay {
                if picked { shape.inset(by: -3).strokeBorder(.white.opacity(0.9), lineWidth: Stroke.ring) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .modifier(HomeFocusRing(radius: ink.radius.box))
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help("Open in Mail")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([card.title, card.meta, card.pill?.words].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }
}

/// A card's trailing pill: filled in the accent when pressing, pale otherwise; small uppercase words.
private struct HomeCardPill: View {
    var pill: HomeContent.Pill
    @Environment(\.ink) private var ink

    var body: some View {
        Text(pill.words.uppercased())
            .font(ink.face.font(size: HomeType.pill, weight: .bold))
            .tracking(HomeType.pillTracking)
            .foregroundStyle(pill.filled ? ink.onAccent : ink.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Space.s)
            .frame(height: HomeSpace.pillHeight)
            .background(Capsule().fill(pill.filled ? ink.accent : ink.selection))
    }
}

/// A quiet list straight on the veil: a square bullet, a white title of up to two lines, a quiet meta line, hairlines between.
private struct HomeList: View {
    var rows: [HomeContent.Row]
    var open: (HomeContent.Row.Opens) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle().fill(.white.opacity(HomeLook.hairline)).frame(height: 0.5).accessibilityHidden(true)
                }
                HomeListRow(row: row) { open(row.opens) }
            }
        }
        .padding(.top, Space.xs)
    }
}

private struct HomeListRow: View {
    var row: HomeContent.Row
    var open: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                bullet.alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(row.title)
                        .font(ink.face.font(size: HomeType.listTitle, weight: row.now ? .semibold : .regular))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(row.meta)
                        .font(ink.face.font(size: HomeType.meta, weight: .regular))
                        .foregroundStyle(.white.opacity(HomeLook.quiet))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Space.m - 2)
            .background {
                RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                    .fill(.white.opacity(hovering ? 0.08 : 0))
                    .padding(.horizontal, -Space.s)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeFocusRing(radius: ink.radius.compact))
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.now ? "Now. " : "")\(row.title), \(row.meta)")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var bullet: some View {
        if row.now {
            Circle().fill(.white).frame(width: HomeSpace.bullet + 2, height: HomeSpace.bullet + 2)
                .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 3).padding(-3))
        } else if let project = row.project {
            Rectangle().fill(ink.projectColour(project)).frame(width: HomeSpace.bullet, height: HomeSpace.bullet)
                .overlay(Rectangle().strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
        } else {
            Rectangle().fill(.white).frame(width: HomeSpace.bullet, height: HomeSpace.bullet)
        }
    }
}

// MARK: - The backdrop

/// His picture, softly blurred, or large blurred fields of the theme's colours, under the veil.
private struct HomeBackdrop: View {
    var look: HomeLook
    var picture: HomePicture?
    @Environment(\.ink) private var ink

    /// Where the fields sit and how big they are, as parts of the panel: never busy, always the same.
    private static let spots: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [(0.12, 0.18, 0.75), (0.88, 0.12, 0.6), (0.62, 0.92, 0.8), (0.05, 0.95, 0.5)]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                if let picture {
                    Image(decorative: picture.image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .blur(radius: 10, opaque: true)
                        .clipped()
                } else if ink.increaseContrast {
                    // Increase Contrast flattens the ground: the base alone.
                    look.base.color
                } else {
                    look.base.color
                    ForEach(Array(zip(look.fields, Self.spots).enumerated()), id: \.offset) { _, pair in
                        let (field, spot) = pair
                        let diameter = max(size.width, size.height) * spot.size
                        Circle().fill(field.color)
                            .frame(width: diameter, height: diameter)
                            .position(x: size.width * spot.x, y: size.height * spot.y)
                    }
                    .blur(radius: max(size.width, size.height) * 0.12)
                }
                look.veil.with(alpha: look.veilOpacity).color
            }
            .drawingGroup()
        }
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// Home's colours, for the pieces drawn on its veil.
    @Entry var homeLook: HomeLook = HomeLook(base: .init(0, 0, 0), fields: [], veil: .init(0, 0, 0), veilOpacity: 1,
                                            brightest: .init(0, 0, 0), darkest: .init(0, 0, 0), card: .init(1, 1, 1, 0.8))
}

/// The keyboard focus ring on Home: white, since the accent may not read on the veil; drawn only with keyboard navigation on,
/// as `FocusRing` is.
private struct HomeFocusRing: ViewModifier {
    var radius: CGFloat
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.overlay {
            if FocusRing.draws(focused: focused, keyboardNavigation: NSApplication.shared.isFullKeyboardAccessEnabled) {
                RoundedRectangle(cornerRadius: radius + 2, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: Stroke.ring)
                    .padding(-2 - Stroke.ring / 2)
                    .allowsHitTesting(false)
            }
        }
    }
}
