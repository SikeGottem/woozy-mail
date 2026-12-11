// The one shape: a single animated height, width and field position drive the surface, its clip, the list's edge and the capture row.
import AppKit
import SwiftUI
import WoozyTodoCore

struct StageRoot: View {
    let model: PanelModel
    /// The live theme. Reading it here is what restyles the open panel and the pill when it changes.
    let themes: ThemeStore
    /// Whether ambient motion may run (window visible, screen awake and unlocked). Nil holds every theme still.
    var ambientGate: AmbientGate?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        SurfaceStack(model: model)
            .padding(.top, StageGeometry.topMargin)
            .padding(.bottom, StageGeometry.bottomMargin)
            .padding(.horizontal, StageGeometry.sideMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.anchor.alignment)
            .opacity(model.stageVisible ? 1 : 0)
            .animation(Motion.contentOut, value: model.stageVisible)
            .environment(\.ambient, AmbientState.live(gate: ambientGate, stageVisible: model.stageVisible,
                                                      themeAnimations: model.settings.values.themeAnimations, reduceMotion: Motion.reduce))
            .environment(\.themeArrival, themes.arrival)
            .themed(themes.theme, dark: scheme == .dark, increaseContrast: contrast == .increased)
    }
}

/// Holds two numbers on one spring and hands the interpolated values to its content on every frame.
private struct SpringPair<Content: View>: View, Animatable {
    var first: CGFloat
    var second: CGFloat
    let content: (CGFloat, CGFloat) -> Content

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(first, second) }
        set {
            first = newValue.first
            second = newValue.second
        }
    }

    var body: some View { content(first, second) }
}

/// Holds one number on its own spring.
private struct SpringValue<Content: View>: View, Animatable {
    var value: CGFloat
    let content: (CGFloat) -> Content

    var animatableData: CGFloat {
        get { value }
        set { value = newValue }
    }

    var body: some View { content(value) }
}

struct SurfaceStack: View {
    let model: PanelModel

    var body: some View {
        let form = model.form
        let anchor = model.anchor
        let heightSpring = model.heightDrifts ? Motion.drift : Motion.reflow
        let visible = model.pill != nil
        // Pre-built outside the Animatable morph wrappers so 60-120 Hz open/close frames only update the MorphRect clip,
        // SurfaceBackground, ListMask, and CaptureLayer offset instead of re-diffing PanelBody and every task row.
        let scrollList = ScrollList(model: model)
        let captureContent = CaptureLayerBody(model: model)
        let flightLayer = FlightsOverlay(model: model)
        let rowDragLayer = RowDragLayer(model: model)
        let pillContent = PillContent(model: model)

        // The innermost .animation wins when values change in the same tick, so a form change always rides its own token.
        SpringPair(first: model.targetHeight, second: model.rideY) { height, ride in
            SpringValue(value: model.targetWidth) { width in
                MorphedSurface(model: model, width: width, height: height, ride: ride,
                               scrollList: scrollList, captureContent: captureContent,
                               flightLayer: flightLayer, rowDragLayer: rowDragLayer, pillContent: pillContent)
            }
            .animation(Motion.width(form), value: form)
            .animation(model.pillWidthSnaps ? nil : Motion.pillWidth, value: model.pillWidth)
        }
        .animation(Motion.height(form), value: form)
        .animation(heightSpring, value: model.panelHeight)
        .animation(heightSpring, value: model.captureHeight)
        .frame(width: StageGeometry.panelWidth, height: model.maxPanelHeight, alignment: anchor.alignment)
        .scaleEffect(model.pillPressed && !Motion.reduce ? 0.96 : 1, anchor: anchor.unitPoint)
        .animation(Motion.press, value: model.pillPressed)
        .opacity(visible ? 1 : 0)
        .animation(Motion.contentIn, value: visible)
    }
}

/// Keeps `model.flights` observation scoped to the flight overlay so starting a flight doesn't invalidate `SurfaceStack`.
private struct FlightsOverlay: View {
    let model: PanelModel
    var body: some View { FlightLayer(flights: model.flights) }
}

/// Everything sits at its final place on a fixed stage. Only this one rect moves, so the surface and its clip can't come apart.
private struct MorphedSurface<ListContent: View, CaptureContent: View, FlightContent: View, DragContent: View, PillView: View>: View {
    let model: PanelModel
    let width: CGFloat
    let height: CGFloat
    let ride: CGFloat
    let scrollList: ListContent
    let captureContent: CaptureContent
    let flightLayer: FlightContent
    let rowDragLayer: DragContent
    let pillContent: PillView
    @Environment(\.theme) private var theme

    var body: some View {
        let anchor = model.anchor
        let stageHeight = model.maxPanelHeight
        let radius = theme.shape.surfaceRadius(forHeight: height)
        let rect = CGRect(x: anchor.isRight ? StageGeometry.panelWidth - width : 0, y: anchor.isBottom ? stageHeight - height : 0,
                          width: width, height: height)
        let shape = MorphRect(frame: rect, radius: radius)

        ZStack(alignment: anchor.alignment) {
            // VoiceOver reads down the panel, then the notes and the field.
            PanelLayer(model: model, ride: ride, content: scrollList).accessibilitySortPriority(2)
            // With the heading and field above the list (step 5), they're read first.
            CaptureLayer(model: model, ride: ride, content: captureContent).accessibilitySortPriority(model.captureAtTop ? 3 : 1)
            flightLayer
            rowDragLayer
            pillContent
        }
        .frame(width: StageGeometry.panelWidth, height: stageHeight, alignment: anchor.alignment)
        // Every layer shares one coordinate space, so a frame reported by any of them can aim a trip in another.
        .coordinateSpace(.named("surface"))
        .clipShape(shape)
        .background {
            SurfaceBackground(form: model.form, isKey: model.isKey, shape: shape, lifted: model.dragging)
        }
        .overlay { ThemeArrivalCover(form: model.form, isKey: model.isKey, shape: shape, anchor: anchor.unitPoint) }
    }
}

/// The surface's outline, placed inside the fixed stage. Passing nil for the frame fills whatever it's given.
struct MorphRect: InsettableShape {
    var frame: CGRect?
    var radius: CGFloat
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let base = (frame ?? rect).insetBy(dx: insetAmount, dy: insetAmount)
        return RoundedRectangle(cornerRadius: max(0, radius - insetAmount), style: .continuous).path(in: base)
    }

    func inset(by amount: CGFloat) -> MorphRect {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

/// Panel content on the fixed stage. The list stops at the capture row's top edge in every frame, so text can't pass behind the field.
struct PanelLayer<Content: View>: View {
    let model: PanelModel
    let ride: CGFloat
    let content: Content

    init(model: PanelModel, ride: CGFloat, content: Content) {
        self.model = model
        self.ride = ride
        self.content = content
    }

    var body: some View {
        // One list whatever the skeleton, so a live switch keeps its scroll and rows. With the heading and field above the list (step 5),
        // the viewport starts under them and the mask follows the field's bottom edge instead of its top.
        content
            .mask(alignment: .top) {
                if model.captureAtTop {
                    ListMaskUnderField(ride: ride, viewport: model.viewportHeight, fadeTop: model.fadeTop, fadeBottom: model.fadeBottom)
                } else {
                    ListMask(ride: ride, fadeTop: model.fadeTop, fadeBottom: model.fadeBottom)
                }
            }
            .offset(y: model.captureAtTop ? model.captureHeight : 0)
            .frame(width: StageGeometry.panelWidth, height: model.maxPanelHeight, alignment: .top)
            .allowsHitTesting(model.form == .panel)
            .accessibilityHidden(model.form == .pill)
    }
}

/// The list's visible region with the field above it, in the list's own coordinates (its top is the field's bottom once open): hidden
/// above the field's bottom edge as it rides the shape's top, dissolving across the field's bottom margin, and with a longer fade at
/// either end when the list continues.
private struct ListMaskUnderField: View {
    let ride: CGFloat
    let viewport: CGFloat
    let fadeTop: Bool
    let fadeBottom: Bool

    var body: some View {
        let topFade: CGFloat = fadeTop ? 20 : 12
        let bottomFade: CGFloat = fadeBottom ? 20 : 0
        let start = ride - 12
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: topFade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottomFade)
        }
        .frame(height: max(topFade + bottomFade, viewport - start))
        .offset(y: start)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The list's visible region. Its bottom edge dissolves across the 6 pt gap above the field, and a longer fade means the list continues.
private struct ListMask: View {
    let ride: CGFloat
    let fadeTop: Bool
    let fadeBottom: Bool

    var body: some View {
        let topFade: CGFloat = fadeTop ? 20 : 0
        let bottomFade: CGFloat = fadeBottom ? 20 : 12
        let end = ride + 6
        let height = max(end, topFade + bottomFade)
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: topFade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottomFade)
        }
        .frame(height: height)
        .offset(y: end - height)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// A fixed viewport, so nothing inside it re-lays out as the shape moves. In bottom poses the body sits on the viewport's bottom edge,
/// so a list opening above its label can only push upward. System scrollers never show: the fades are the cue.
private struct ScrollList: View {
    let model: PanelModel

    var body: some View {
        @Bindable var bindable = model
        let viewport = model.viewportHeight

        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                PanelBody(model: model)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { model.bodyHeight = $0 })
                    .frame(minHeight: viewport, alignment: model.anchor.isBottom ? .bottom : .top)
            }
            .onChange(of: model.failedRow) { _, row in
                guard let row else { return }
                withAnimation(Motion.reflow) { proxy.scrollTo(row, anchor: .center) }
            }
            // The keyboard cursor stays in view.
            .onChange(of: model.cursor) { _, cursor in
                guard let cursor else { return }
                // Away from the fade at the edge, so the row he's on is never the one dissolving.
                let inList: Bool = switch cursor {
                case .later, .suggestion: true
                default: false
                }
                withAnimation(Motion.reflow) { proxy.scrollTo(cursor, anchor: inList ? .center : nil) }
            }
        }
        .scrollPosition($bindable.scrollPosition)
        .onScrollGeometryChange(for: ScrollMetrics.self, of: { geometry in
            ScrollMetrics(offset: geometry.contentOffset.y, contentHeight: geometry.contentSize.height, viewportHeight: geometry.containerSize.height)
        }, action: { _, metrics in
            model.scrollChanged(metrics)
        })
        .scrollDisabled(!model.needsScroll)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: viewport)
    }
}

struct ScrollMetrics: Equatable {
    let offset: CGFloat
    let contentHeight: CGFloat
    let viewportHeight: CGFloat

    var continuesAbove: Bool { offset > 1 }
    var continuesBelow: Bool { offset + viewportHeight < contentHeight - 1 }
}

/// FLIGHT: the words themselves moving from source to destination. No elevation: it isn't a second object.
struct FlightLayer: View {
    let flights: [Flight]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(flights) { FlightGhost(flight: $0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

private struct FlightGhost: View {
    let flight: Flight
    @State private var arrived = false
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    private static let inset = CGSize(width: 4, height: 1)

    var body: some View {
        let point = arrived ? (flight.to ?? flight.from).origin : flight.from.origin
        Text(verbatim: flight.text)
            .type(.body, flight.isLead ? .medium : .regular)
            .lineLimit(1)
            .foregroundStyle(ink.primary)
            .frame(maxWidth: Flight.maxWidth, alignment: .leading)
            .fixedSize()
            .padding(.horizontal, Self.inset.width)
            .padding(.vertical, Self.inset.height)
            // A backing the colour of the surface, so words it crosses don't show through and print over it.
            .background { RoundedRectangle(cornerRadius: theme.shape.flightRadius, style: .continuous).fill(ink.surface) }
            // It lets go over the last of the trip, under 30% by the time it reaches anything, as the destination comes up beneath it.
            // The animation is scoped to the opacity alone: a plain .animation here would take over the offset's geometry too.
            .animation(.linear(duration: Flight.duration - Flight.landsAfter).delay(Flight.landsAfter)) { $0.opacity(arrived ? 0 : 1) }
            .offset(x: point.x - Self.inset.width, y: point.y - Self.inset.height)
            .animation(Motion.flight, value: arrived)
            // Held on the source's words until its destination is known, then gone in one trip.
            .onChange(of: flight.to != nil) { _, known in if known { arrived = true } }
    }
}
