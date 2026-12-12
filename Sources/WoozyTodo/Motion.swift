// Every animation token in one place, drawn from the current theme's spring family (Classic's is critically damped). Reduce Motion always wins and leaves only fades: in-place swaps go out in 60 ms then in over the next 60, and a change of shape cross-fades.
import AppKit
import SwiftUI
import WoozyTodoCore

enum Motion {
    /// Read at each use, so a Reduce Motion change applies on the next transition.
    nonisolated(unsafe) static var reduce: Bool = {
        if ProcessInfo.processInfo.environment["WOOZY_TODO_REDUCE_MOTION"] == "1" { return true }
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }()

    /// The current theme's spring family, read at each use like `reduce`, so a theme change applies on the next transition.
    static var personality: MotionPersonality { Theme.active.motion }

    private static func spring(_ response: Double) -> Animation {
        reduce ? .easeOut(duration: 0.12) : personality.spring(response: response)
    }

    /// A theme change: colours cross-fade and anything drawn differently fades between its forms.
    static var themeChange: Animation { reduce ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.22) }

    /// The pill ring. Its check pops in, its dot settles, its arc springs up when something gets done and glides down for anything else.
    static var ringComplete: Animation { reduce ? .linear(duration: 0.15) : personality.spring(response: 0.45, damping: 0.6) }
    static var ringDot: Animation { reduce ? .linear(duration: 0.15) : personality.spring(response: 0.35, damping: 0.8) }
    static var ringFill: Animation { personality.spring(response: 0.6, damping: 0.62).delay(0.12) }
    static var ringGlide: Animation { .smooth(duration: 0.35) }
    /// A live dot breathing, and settling back to full size when it stops.
    static var breath: Animation { .easeInOut(duration: personality.breath).repeatForever(autoreverses: true) }
    static var breathRest: Animation { .easeOut(duration: 0.3) }
    /// The ring swelling once when the day is done, and settling.
    static var pulseOut: Animation { .easeOut(duration: 0.2) }
    static var pulseBack: Animation { .easeIn(duration: 0.2) }

    /// Layout tokens are nil under Reduce Motion: the shape and the list jump to size under a content crossfade.
    private static func layout(_ animation: Animation) -> Animation? { reduce ? nil : animation }

    static var openW: Animation? { layout(spring(0.26)) }
    static var openH: Animation? { layout(spring(0.32)) }
    static var closeH: Animation? { layout(spring(0.20)) }
    static var closeW: Animation? { layout(spring(0.24).delay(0.02)) }
    static var reflow: Animation? { layout(spring(0.26)) }
    static var pillWidth: Animation? { layout(spring(0.20)) }
    /// Under Reduce Motion the fade is the whole transition, so outgoing goes first and incoming waits for it: two sets of words never overlap.
    static var contentIn: Animation { reduce ? .easeOut(duration: 0.06).delay(0.06) : spring(0.24) }
    static var contentOut: Animation { reduce ? .easeOut(duration: 0.06) : spring(0.14) }
    /// Content arriving on a shape that has just changed. Under Reduce Motion the shape has already jumped, so this starts at once and it's never a blank box.
    static var revealIn: Animation { reduce ? .easeOut(duration: 0.12) : spring(0.24) }
    /// A row that's leaving while the list closes over it. It has to be gone before its neighbour reaches its words.
    static var leave: Animation { reduce ? .easeOut(duration: 0.06) : .linear(duration: 0.07) }
    static var swap: Animation { spring(0.20) }
    static var count: Animation { spring(0.22) }
    static var press: Animation { spring(0.12) }
    /// A row's buttons coming in over its date, on hover or the keyboard's row.
    static var hover: Animation { spring(0.24) }
    static var drift: Animation? { layout(spring(0.50)) }
    static let glideResponse = 0.30
    /// The pill title's trip to its row, a little quicker than the shape so it's on the row's words when it hands over.
    static var titleTravel: Animation? { layout(spring(0.20)) }
    /// A pill title has settled on its row by now, under half a point away on both axes, and starts handing over to the row's own words.
    static let titleLands = 0.26
    /// The handover, once the title is on the row's words. They're the same glyphs in the same place, so the row's line comes up under the title and the
    /// title only then lets go. Between them the words stay at about 100%, and there's never a dip.
    static let titleFade = 0.06
    static let titleLetsGo = 0.05
    static let titleLetGoFade = 0.04
    static let rowTakesOver = titleLands + titleLetsGo + titleLetGoFade
    /// The pill's trailing words have gone by here, as the panel opens.
    static let trailingClears = 0.035
    /// The pill title is nearly back on the pill by here. Its own cut takes over from the row's words now, ahead of the trailing words coming back.
    static let titleBackHome = 0.13
    /// The title dims this long before its own cut takes over, so the words change while they're under half.
    static let titleDim = 0.04
    static let titleDimOpacity = 0.35
    /// When a suggestion's strip and the count beside it come in, after a click.
    static let stripFollows = 0.05
    /// A chip's trip, quick enough that it's nearly there by the time it has faded.
    static var flight: Animation { spring(0.22) }

    static func height(_ form: SurfaceForm) -> Animation? { form == .panel ? openH : closeH }
    static func width(_ form: SurfaceForm) -> Animation? { form == .panel ? openW : closeW }

    /// Delays and stagger exist only when motion does.
    static func stagger(_ delay: Double) -> Double { reduce ? 0 : delay }
    static func travel(_ points: CGFloat) -> CGFloat { reduce ? 0 : points }
    /// The panel's words have started to leave and are under 10% by now, so the pill's words can come back without printing over them.
    static var pillTitleBack: Double { stagger(0.10) }
}

enum SurfaceForm: Equatable { case pill, panel }

/// When each block fades in as the panel opens, 0 to 90 ms. The order follows the shape: top down when it grows downward, and
/// bottom up when it grows upward, so what the edge has just uncovered is never empty.
struct RevealOrder {
    let bottom: Bool
    let skip: Bool

    private func delay(top: Double, bottom bottomDelay: Double) -> Double { skip ? 0 : (bottom ? bottomDelay : top) }

    var nextUp: Double { delay(top: 0.06, bottom: 0.06) }
    var attention: Double { delay(top: 0.04, bottom: 0.05) }
    var today: Double { delay(top: 0.07, bottom: 0.03) }
    /// Today's label and rule: with the first row when the panel grows downward, so nothing under it arrives first.
    var todayHeader: Double { todayRow(0) }
    /// A cascade down the first six rows, 12 ms apart, which is most of a frame each. The rest arrive with the sixth.
    func todayRow(_ index: Int) -> Double { delay(top: 0.03 + 0.012 * Double(min(index, 5)), bottom: 0.03 + 0.012 * Double(5 - min(index, 5))) }
    var picks: Double { delay(top: 0.05, bottom: 0.02) }
    var secondary: Double { delay(top: 0.06, bottom: 0) }
    var capture: Double { delay(top: 0.05, bottom: 0.04) }
}

/// CONTENT IN and CONTENT OUT for a block of the panel. The hidden rest position is 6 pt toward the anchor, reached in two
/// parts so that leaving travels only 4 pt: the last 2 pt are applied invisibly after the fade finishes.
struct Reveal: ViewModifier {
    let shown: Bool
    let delay: Double
    let towardAnchor: CGFloat
    /// In the way of the pill's title on its trip home, so it's gone before the title reaches it.
    var clearsForTitle = false
    /// Sits on the pill's own line. Under Reduce Motion nothing moves apart, so these words wait out the pill's 60 ms fade while everything else cross-fades.
    var onPillLine = false

    func body(content: Content) -> some View {
        let wait = Motion.reduce ? (onPillLine ? 0.05 : 0) : delay
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : Motion.travel(4) * towardAnchor)
            .animation(shown ? Motion.revealIn.delay(wait) : (clearsForTitle ? .linear(duration: 0.035) : Motion.contentOut), value: shown)
            .offset(y: shown ? 0 : Motion.travel(2) * towardAnchor)
            .animation(shown ? Motion.revealIn.delay(wait) : .linear(duration: 0).delay(0.16), value: shown)
    }
}

/// ICON SWAP: scale 0.25 to 1, fade, blur 4 to 0. Glyphs only.
struct IconSwap: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(active || Motion.reduce ? 1 : 0.25)
            .opacity(active ? 1 : 0)
            .blur(radius: active || Motion.reduce ? 0 : 4)
            .animation(Motion.swap, value: active)
    }
}

/// A block's height as a fraction of what it needs. Everything under it moves with the block's own edge, so there's never a hole, and never
/// a row sliding through its words.
private struct RevealHeight: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: size.height * fraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let height = subviews.first?.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height ?? 0
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}

private struct OpeningBlock: ViewModifier, Animatable {
    var fraction: CGFloat
    let id: String
    @Environment(\.blockHeights) private var heights

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        RevealHeight(fraction: fraction) { content }
            .clipped()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { heights?.noteBlockShown(id, $0) })
    }
}

extension EnvironmentValues {
    /// Where an opening block says how much of itself its edge has uncovered.
    @Entry var blockHeights: PanelModel?
}

/// A block on its way out has left the layout, so its height can't move what's under it. Those rows already ride the reflow spring, and this
/// edge rises on the same one, from the top, so it stays ahead of them. Its words have gone by the time they arrive.
private struct ClosingBlock: ViewModifier, Animatable {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        content.mask(alignment: .top) {
            GeometryReader { proxy in
                Color.black.frame(height: proxy.size.height * fraction)
            }
        }
    }
}

extension View {
    /// A block that opens with its own edge, with the part the edge hasn't reached yet told to the model. The shape's height counts that
    /// part, so the shape heads for where it's going from the first frame and the rows under the block never run ahead of it.
    @ViewBuilder func blockTransition(_ transition: AnyTransition, id: String, model: PanelModel) -> some View {
        // An opacity-only transition already occupies its full height and has no OpeningBlock to report progress.
        if Motion.reduce {
            self.transition(transition)
        } else {
            onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { model.noteBlockFull(id, $0) })
                .onDisappear { model.forgetBlock(id) }
                .transition(transition)
        }
    }
}

extension AnyTransition {
    /// An open list arriving: the same edge as a block, so its rows are there from the first frame and height and reflow are one spring. Out it fades
    /// as its rows close up over it, and that part has never moved.
    static func listOpens(id: String) -> AnyTransition {
        guard let reflow = Motion.reflow else { return .opacity.animation(.easeOut(duration: 0.12)) }
        return .asymmetric(
            insertion: AnyTransition.modifier(active: OpeningBlock(fraction: 0, id: id), identity: OpeningBlock(fraction: 1, id: id)).animation(reflow),
            removal: .opacity.animation(Motion.contentOut))
    }

    /// A block arriving among rows: it opens on the reflow spring, and its words are uncovered by its own edge as it goes. Leaving, it clips
    /// in reverse on the same spring, and its words are out in the first 60 ms, so a row rising through its place never crosses them.
    static func blockOpens(id: String) -> AnyTransition {
        guard let reflow = Motion.reflow else { return .opacity.animation(.easeOut(duration: 0.12)) }
        return .asymmetric(
            insertion: AnyTransition.modifier(active: OpeningBlock(fraction: 0, id: id), identity: OpeningBlock(fraction: 1, id: id)).animation(reflow),
            removal: blockCloses)
    }

    private static var blockCloses: AnyTransition {
        guard let reflow = Motion.reflow else { return .opacity.animation(.easeOut(duration: 0.12)) }
        return AnyTransition.modifier(active: ClosingBlock(fraction: 0), identity: ClosingBlock(fraction: 1)).animation(reflow)
            .combined(with: .opacity.animation(.linear(duration: 0.06)))
    }

    /// TEXT SWAP: the old line lifts 5 pt and fades, then the new one rises from 5 pt below, so the two never print over each other.
    static var textSwap: AnyTransition {
        Motion.reduce ? .asymmetric(insertion: .opacity.animation(Motion.contentIn), removal: .opacity.animation(Motion.contentOut)) : .asymmetric(
            insertion: .offset(y: 5).combined(with: .opacity).animation(Motion.swap.delay(0.09)),
            removal: .offset(y: -5).combined(with: .opacity).animation(Motion.contentOut))
    }

    /// WORDS SWAP: the same swap, in place. The old words go on the out token and the new ones come up after them.
    static var wordsSwap: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.contentIn.delay(Motion.stagger(0.09))), removal: .opacity.animation(Motion.contentOut))
    }

    /// A row compressing to its strip and back. The new words start as the old ones reach about 30%, inside the shrinking row, so no hole opens.
    /// Under Reduce Motion the old words go at once, because the shape has already jumped and they'd be crushed into it.
    static var rowSwap: AnyTransition {
        if Motion.reduce {
            return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12)), removal: .opacity.animation(nil))
        }
        return .asymmetric(insertion: .opacity.animation(Motion.contentIn.delay(Motion.stripFollows)), removal: .opacity.animation(Motion.leave))
    }

    /// A suggestion's strip comes in as the old words reach about 30%, 70% of the way through their 70 ms, so there's never a blank band and never a doubled line.
    static var suggestionStrip: AnyTransition {
        if Motion.reduce { return rowSwap }
        return .asymmetric(insertion: .opacity.animation(Motion.contentIn.delay(Motion.stripFollows)), removal: .opacity.animation(Motion.leave))
    }

    /// A list row entering at its stagger, and leaving before the rows below reach its words.
    static func listRow(delay: Double) -> AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.contentIn.delay(delay)), removal: .opacity.animation(Motion.leave))
    }

    /// CONTENT IN and OUT for things that appear and leave inside the open panel.
    static func content(towardAnchor: CGFloat, delay: Double = 0) -> AnyTransition {
        if Motion.reduce { return .opacity.animation(.easeOut(duration: 0.12)) }
        return .asymmetric(
            insertion: .offset(y: 6 * towardAnchor).combined(with: .opacity).animation(Motion.contentIn.delay(delay)),
            removal: .offset(y: 4 * towardAnchor).combined(with: .opacity).animation(Motion.leave))
    }
}

/// Press 0.96 on the press token. Every control in the panel uses this instead of a system button style.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduce ? 0.96 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}
