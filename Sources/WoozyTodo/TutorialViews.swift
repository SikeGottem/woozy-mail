// The first-run tutorial's views: the one instruction line by the field or above the list, its step dots and Skip, and the breathing highlight on the target.
import SwiftUI
import WoozyTodoCore

/// Above the capture field: the instruction for the steps that happen there, then the step dots and Skip.
struct TutorialCoach: View {
    let model: PanelModel
    let step: TutorialStep
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 0) {
                TutorialDots(step: step)
                Spacer(minLength: 8)
                RowAction(title: "Skip") { model.skipTutorial() }
                    .help("Ends the tutorial for good")
                    .accessibilityLabel("Skip the tutorial")
            }
            .frame(height: 22)
            if step.instructionByField {
                Text(verbatim: step.instruction(tickNoun: theme.shape.tick.noun))
                    .type(.body, .medium)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(step)
                    .transition(.wordsSwap)
                    // Announced by the model when the step changes; here it's read in place.
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .animation(Motion.swap, value: step)
    }
}

/// The second step's line, directly above the list whose circle it points at. Its room is held for the whole tutorial, so the rows
/// never move when it comes or goes; it only fades.
struct TutorialTopLine: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let step: TutorialStep
    @Environment(\.ink) private var ink

    var body: some View {
        ZStack(alignment: .leading) {
            if !step.instructionByField {
                Text(verbatim: step.instruction(tickNoun: rhythmTheme.shape.tick.noun))
                    .type(.body, .medium)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .padding(.horizontal, StageGeometry.gutter)
        .animation(Motion.swap, value: step)
        .accessibilityHidden(step.instructionByField)
    }

    static let height: CGFloat = 30
}

/// "Step 2 of 4" as four small dots: done and current in accent, the rest quiet.
private struct TutorialDots: View {
    let step: TutorialStep
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: 6) {
            ForEach(TutorialStep.allCases, id: \.self) { each in
                Circle()
                    .fill(each.number <= step.number ? ink.accent : ink.secondary.opacity(ink.increaseContrast ? 0.8 : 0.3))
                    .frame(width: 6, height: 6)
            }
        }
        .animation(Motion.swap, value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.number) of \(TutorialStep.count)")
    }
}

/// A soft accent ring around the thing to touch. It breathes on the same 1.2 s loop as the working dot; under Reduce Motion, and in a
/// still, it holds steady.
struct CoachHighlight<S: InsettableShape>: ViewModifier {
    let active: Bool
    let shape: S
    var outset: CGFloat = 3
    /// A fixed size, centred, for a target smaller than its hit area, such as a row's circle.
    var diameter: CGFloat?
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var breathing = false

    private var shouldBreathe: Bool { active && !Motion.reduce && !isSnapshot }

    func body(content: Content) -> some View {
        content.overlay {
            if active {
                shape
                    .strokeBorder(ink.accent.opacity(ink.isDark ? 0.55 : 0.45), lineWidth: 3)
                    .background(shape.fill(ink.accent.opacity(ink.isDark ? 0.14 : 0.08)))
                    .frame(width: diameter, height: diameter)
                    .padding(diameter == nil ? -outset : 0)
                    .opacity(breathing ? 0.35 : 1)
                    // Scoped to this value, below any row that strips animations from its insides.
                    .animation(shouldBreathe ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .easeOut(duration: 0.3), value: breathing)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity.animation(Motion.swap))
            }
        }
        .task(id: shouldBreathe) {
            if shouldBreathe {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                breathing = true
            } else if breathing {
                breathing = false
            }
        }
    }
}

extension TutorialStep {
    /// The steps that happen in the capture field, or on the keyboard, are said beside it. Ticking is said above the list.
    var instructionByField: Bool { self != .tick }
}
