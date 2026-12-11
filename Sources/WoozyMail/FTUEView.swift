// The 7-step visual FTUE (First-Time User Experience) Studio: left interactive step rail + scrollable visual stage covering Welcome, Accounts, Your Voice (with live email reply preview), Look & Theme, Workspace & Layout, Focus & Safety, and Readiness Summary. Completely self-contained and theme-aware across every Woozy Mail theme and snapshot mode.
import AppKit
import SwiftUI
import WoozyMailCore

typealias FTUECard = FTUEView

struct FTUEView: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 900
    static let height: CGFloat = 660
    private static let railWidth: CGFloat = 224
    private static let scrollTopID = "ftue-stage-top"

    private var step: FTUEStep { model.setup?.ftue.step ?? .welcome }
    private var isReplay: Bool { model.setup?.ftue.isReplay == true }
    private var canCancel: Bool { model.setup?.canCancel == true }
    private var visited: Set<FTUEStep> { model.setup?.ftue.visited ?? [.welcome] }

    var body: some View {
        ZStack {
            ink.sidebar.opacity(0.94).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if canCancel { model.cancelSetup() }
                }

            if isSnapshot {
                studioCard(width: Self.width, height: nil)
                    .frame(width: Self.width)
                    .padding(Space.l)
            } else {
                GeometryReader { proxy in
                    let w = min(Self.width, max(360, proxy.size.width - 2 * Space.l))
                    let h = min(Self.height, max(360, proxy.size.height - 2 * Space.l))
                    studioCard(width: w, height: h)
                        .frame(width: w, height: h)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Woozy Mail Setup Studio")
        .accessibilityAddTraits(.isModal)
    }

    // MARK: - Studio Shell

    private func studioCard(width: CGFloat, height: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous)
        let compactRail = width < 680
        let stageWidth = compactRail ? width : (width - Self.railWidth)
        return Group {
            if compactRail {
                VStack(spacing: 0) {
                    compactTopRail
                    Rectangle()
                        .fill(ink.rule)
                        .frame(height: ink.hairline)
                        .accessibilityHidden(true)
                    stageHeader
                    Rectangle()
                        .fill(ink.rule)
                        .frame(height: ink.hairline)
                        .accessibilityHidden(true)
                    stageBody(stageWidth: stageWidth)
                    Rectangle()
                        .fill(ink.rule)
                        .frame(height: ink.hairline)
                        .accessibilityHidden(true)
                    bottomBar
                }
                .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .topLeading)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    leftRail(height: height)
                        .frame(width: Self.railWidth)
                        .frame(maxHeight: height == nil ? nil : .infinity, alignment: .top)

                    VStack(spacing: 0) {
                        stageHeader
                        Rectangle()
                            .fill(ink.rule)
                            .frame(height: ink.hairline)
                            .accessibilityHidden(true)
                        stageBody(stageWidth: stageWidth)
                        Rectangle()
                            .fill(ink.rule)
                            .frame(height: ink.hairline)
                            .accessibilityHidden(true)
                        bottomBar
                    }
                    .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .topLeading)
                }
                .background(alignment: .leading) {
                    if ink.style.cards != .ruled {
                        ink.wash.opacity(0.42)
                            .frame(width: Self.railWidth)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(ink.rule)
                        .frame(width: ink.hairline)
                        .padding(.leading, Self.railWidth)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: height)
        .background(shape.fill(ink.paper))
        .clipShape(shape)
        .blockOutline(ink, shape: shape)
        .hardShadow(ink, shape: shape)
    }

    private var compactTopRail: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                ftueAppMark
                Text("Woozy Mail")
                    .type(.note, .bold)
                    .foregroundStyle(ink.primary)
                Text("· \(isReplay ? "Setup replay" : "Welcome setup")")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            GeometryReader { geo in
                let trackShape = RoundedRectangle(cornerRadius: ink.radius.compact == 0 ? 0 : 2, style: .continuous)
                ZStack(alignment: .leading) {
                    trackShape.fill(ink.rule.opacity(0.45))
                    trackShape
                        .fill(ink.accent)
                        .frame(width: max(8, geo.size.width * step.progressFraction))
                        .animation(Moves.snappy(reduce: reduceMotion), value: step)
                }
            }
            .frame(height: 2.5)
            .accessibilityHidden(true)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xs) {
                    ForEach(FTUEStep.allCases) { item in
                        let active = item == step
                        let completed = isStepCompleted(item)
                        let needsAttention = item == .voice && !(model.setup?.canSave ?? false) && visited.contains(.voice)
                        let pillShape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                        Button {
                            withAnimation(Moves.snappy(reduce: reduceMotion)) {
                                model.ftueGo(to: item)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if completed {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(ink.green)
                                } else {
                                    Text("\(item.number)")
                                        .type(.tiny, active ? .bold : .medium)
                                        .monospacedDigit()
                                        .foregroundStyle(active ? ink.accentText : (needsAttention ? ink.amber : ink.secondary))
                                }
                                Text(item.shortTitle)
                                    .type(.tiny, active ? .semibold : .regular)
                                    .foregroundStyle(active ? ink.primary : ink.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background {
                                if active {
                                    pillShape.fill(ink.selection)
                                }
                            }
                            .overlay {
                                if active {
                                    pillShape.strokeBorder(ink.accent.opacity(0.45), lineWidth: ink.hairline)
                                }
                            }
                            .contentShape(pillShape)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Step \(item.number): \(item.title)")
                        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .background {
            if ink.style.cards != .ruled {
                ink.wash.opacity(0.42)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: - Left Interactive Step Rail

    private func leftRail(height: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // App wordmark + whisper-thin progress line
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    ftueAppMark
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Woozy Mail")
                            .type(.note, .bold)
                            .foregroundStyle(ink.primary)
                        Text(isReplay ? "Setup replay" : "Welcome setup")
                            .type(.tiny)
                            .foregroundStyle(ink.secondary)
                    }
                    Spacer(minLength: 0)
                }

                GeometryReader { geo in
                    let trackShape = RoundedRectangle(cornerRadius: ink.radius.compact == 0 ? 0 : 2, style: .continuous)
                    ZStack(alignment: .leading) {
                        trackShape.fill(ink.rule.opacity(0.45))
                        trackShape
                            .fill(ink.accent)
                            .frame(width: max(8, geo.size.width * step.progressFraction))
                            .animation(Moves.snappy(reduce: reduceMotion), value: step)
                    }
                }
                .frame(height: 2.5)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.l)
            .padding(.bottom, Space.m)

            // 7 clickable step rows
            VStack(alignment: .leading, spacing: 2) {
                ForEach(FTUEStep.allCases) { item in
                    FTUERailRow(
                        step: item,
                        active: item == step,
                        completed: isStepCompleted(item),
                        needsAttention: item == .voice && !(model.setup?.canSave ?? false) && visited.contains(.voice)
                    ) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            model.ftueGo(to: item)
                        }
                    }
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.xs)

            if height != nil {
                Spacer(minLength: Space.s)
            } else {
                Spacer(minLength: Space.xl)
            }
        }
    }

    @ViewBuilder
    private var ftueAppMark: some View {
        if !isSnapshot, let icon = NSApp?.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: ink.radius.compact == 0 ? 0 : 5, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "envelope.fill")
                .icon(13, .semibold)
                .foregroundStyle(ink.accentGlyph)
                .frame(width: 24, height: 24)
                .background {
                    RoundedRectangle(cornerRadius: ink.radius.compact == 0 ? 0 : 5, style: .continuous)
                        .fill(ink.wash)
                }
                .accessibilityHidden(true)
        }
    }

    private func isStepCompleted(_ item: FTUEStep) -> Bool {
        guard item != step else { return false }
        switch item {
        case .voice:
            return visited.contains(.voice) && (model.setup?.canSave ?? false)
        case .accounts:
            return visited.contains(.accounts) && (!model.accounts.isEmpty || (model.accountsSettings?.listed.isEmpty == false) || step.rawValue > item.rawValue)
        default:
            return visited.contains(item) && step.rawValue > item.rawValue
        }
    }

    // MARK: - Stage Header

    private var stageHeader: some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(step.title)
                        .type(.title, .bold)
                        .foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(step.number) of \(FTUEStep.allCases.count)")
                        .type(.small)
                        .monospacedDigit()
                        .foregroundStyle(ink.secondary)
                }
                Text(step.subtitle)
                    .type(.note)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            if canCancel {
                IconButton(icon: "xmark", label: "Close setup", help: Verb.help(Verb.close, key: "Esc")) {
                    model.cancelSetup()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.l)
    }

    // MARK: - Scrollable Stage Body

    @ViewBuilder
    private func stageBody(stageWidth: CGFloat) -> some View {
        let padX: CGFloat = stageWidth < 460 ? Space.l : Space.xl
        if isSnapshot {
            stepContent(stageWidth: stageWidth)
                .padding(.horizontal, padX)
                .padding(.vertical, Space.l)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.scrollTopID)
                        stepContent(stageWidth: stageWidth)
                            .padding(.horizontal, padX)
                            .padding(.vertical, Space.l)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: step) { _, _ in
                    proxy.scrollTo(Self.scrollTopID, anchor: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func stepContent(stageWidth: CGFloat) -> some View {
        Group {
            switch step {
            case .welcome: FTUEWelcomeStep(model: model, stageWidth: stageWidth)
            case .accounts: FTUEAccountsStep(model: model, stageWidth: stageWidth)
            case .voice: FTUEVoiceStep(model: model, stageWidth: stageWidth)
            case .look: FTUELookStep(model: model)
            case .workspace: FTUEWorkspaceStep(model: model, stageWidth: stageWidth)
            case .focus: FTUEFocusStep(model: model, stageWidth: stageWidth)
            case .ready: FTUEReadyStep(model: model, stageWidth: stageWidth)
            }
        }
        .transition(.opacity)
        .animation(Moves.snappy(reduce: reduceMotion), value: step)
    }

    // MARK: - Bottom Action Bar

    private var bottomBar: some View {
        HStack(spacing: Space.m) {
            if !step.isFirst {
                TextButton(title: "Back", tone: .quiet, size: .regular, icon: "chevron.left", help: "Previous step") {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        model.ftueBack()
                    }
                }
            }

            Spacer(minLength: Space.m)

            // Contextual quiet skip / secondary action
            if step.isFirst && !isReplay {
                TextButton(title: "Skip setup", tone: .quiet, size: .regular, help: "Start right away with defaults — you can customize anytime in Settings") {
                    model.skipFTUE()
                }
            } else if step == .accounts && model.accounts.isEmpty && (model.accountsSettings?.listed.isEmpty ?? true) {
                TextButton(title: "Skip for now", tone: .quiet, size: .regular, help: "You can connect accounts anytime in Settings → Accounts") {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        model.ftueNext()
                    }
                }
            } else if step == .look || step == .workspace || step == .focus {
                TextButton(title: "Keep defaults", tone: .quiet, size: .compact, help: "Continue with the current choices") {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        model.ftueNext()
                    }
                }
            }

            if step.isLast {
                MailButton(
                    title: isReplay ? "Finish & Return" : "Open Woozy Mail",
                    icon: "checkmark",
                    role: .primary,
                    help: Verb.help("Finish setup", key: "⌘Return")
                ) {
                    model.completeFTUE()
                }
                .keyboardShortcut(.return, modifiers: .command)
            } else {
                MailButton(
                    title: step.isFirst ? "Start Guided Setup" : "Continue",
                    icon: "arrow.right",
                    role: .primary,
                    help: Verb.help(step.isFirst ? "Start Guided Setup" : "Continue", key: "⌘Return")
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        model.ftueNext()
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.m)
        .background(ink.paper)
    }
}

// MARK: - Rail Step Pill

private struct FTUERailRow: View {
    var step: FTUEStep
    var active: Bool
    var completed: Bool
    var needsAttention: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)
        Button(action: pick) {
            HStack(spacing: Space.s) {
                ZStack {
                    if completed {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ink.green)
                    } else if active {
                        Text("\(step.number)")
                            .type(.small, .bold)
                            .monospacedDigit()
                            .foregroundStyle(ink.accentText)
                    } else {
                        Text("\(step.number)")
                            .type(.small, .medium)
                            .monospacedDigit()
                            .foregroundStyle(needsAttention ? ink.amber : ink.secondary)
                    }
                }
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)

                Text(step.title)
                    .type(.note, active ? .semibold : .regular)
                    .foregroundStyle(active ? ink.primary : (hovering ? ink.primary : ink.secondary))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, 8)
            .background {
                if active {
                    shape.fill(ink.selection)
                } else if hovering {
                    shape.fill(ink.hover)
                }
            }
            .overlay(alignment: .leading) {
                if active {
                    RoundedRectangle(cornerRadius: ink.radius.compact == 0 ? 0 : 1.5, style: .continuous)
                        .fill(ink.accent)
                        .frame(width: 2.5, height: 16)
                        .padding(.leading, 2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityLabel("Step \(step.number): \(step.title)")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Step 1: Welcome

private struct FTUEWelcomeStep: View {
    @Bindable var model: AppModel
    var stageWidth: CGFloat = FTUEView.width - 224
    @Environment(\.ink) private var ink

    private var narrowStage: Bool { stageWidth < 520 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            // Visual Hero Banner
            welcomeHero

            // 3 Core Value Pillars
            if narrowStage {
                VStack(alignment: .leading, spacing: Space.m) {
                    pillarCards
                }
            } else {
                HStack(alignment: .top, spacing: Space.m) {
                    pillarCards
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            // Quick 2-minute roadmap strip
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text("What we'll tailor together")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Spacer(minLength: 0)
                    Text("~2 minutes · Change anytime")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                }
                Flow(spacing: Space.s, lineSpacing: Space.s) {
                    ForEach(FTUEStep.allCases.filter { !$0.isFirst && !$0.isLast }) { item in
                        Button { model.ftueGo(to: item) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.icon)
                                    .icon(IconSize.inline, .semibold)
                                    .foregroundStyle(ink.accentText)
                                Text(item.title)
                                    .type(.small, .medium)
                                    .foregroundStyle(ink.primary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .ftueCard(active: false, compact: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Space.m)
            .ftueCard(active: false)

            // Secondary sample mail explorer option
            HStack(spacing: Space.m) {
                Image(systemName: "tray.full")
                    .icon(15, .medium)
                    .foregroundStyle(ink.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Just want to look around first?")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Text("Try Woozy Mail with realistic sample mail, calendar events, and projects — nothing connected.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.s)
                TextButton(title: "Explore sample mail", tone: .accent, size: .compact,
                           help: "Opens Woozy Mail on made-up mail with nothing connected") {
                    model.lookAroundWithSampleMail()
                }
            }
            .padding(Space.m)
            .ftueCard(active: false)
        }
    }

    private var welcomeHero: some View {
        let shape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.card, style: .continuous)
        return HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Welcome to a calmer workday.")
                    .type(.title, .bold)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Woozy Mail brings your inbox, schedule, tasks, and voice-matched reply drafts into one quiet, fast workspace built for macOS.")
                    .type(.note)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !narrowStage {
                // Stylized miniature workspace illustration
                VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Circle().fill(Color.hex(0xFF5F56)).frame(width: 6, height: 6)
                    Circle().fill(Color.hex(0xFFBD2E)).frame(width: 6, height: 6)
                    Circle().fill(Color.hex(0x27C93F)).frame(width: 6, height: 6)
                    Spacer(minLength: 0)
                    Text("Needs you · 2")
                        .type(.tiny, .semibold)
                        .foregroundStyle(ink.accentText)
                }
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Circle().fill(ink.accent).frame(width: 5, height: 5)
                            Capsule().fill(ink.primary.opacity(0.8)).frame(width: 46, height: 3.5)
                        }
                        Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 58, height: 2.5)
                            .padding(.leading, 9)
                        HStack(spacing: 4) {
                            Circle().fill(ink.dots[1]).frame(width: 5, height: 5)
                            Capsule().fill(ink.primary.opacity(0.55)).frame(width: 38, height: 3.5)
                        }
                        .padding(.top, 2)
                    }
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ink.paper))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairline))

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 2).fill(ink.dots[2]).frame(width: 3, height: 14)
                            VStack(alignment: .leading, spacing: 2) {
                                Capsule().fill(ink.primary.opacity(0.75)).frame(width: 36, height: 3)
                                Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 26, height: 2.5)
                            }
                        }
                        Capsule().fill(ink.accent).frame(width: 34, height: 7)
                            .padding(.top, 4)
                    }
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ink.paper))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairline))
                }
            }
            .padding(10)
            .frame(width: 210)
            .background(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.control, style: .continuous).fill(ink.ground.base))
            .overlay(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.control, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairline))
            .accessibilityHidden(true)
            }
        }
        .padding(Space.l)
        .background {
            if ink.style.cards == .ruled {
                shape.fill(ink.paper)
            } else {
                shape.fill(
                    LinearGradient(
                        colors: [ink.accent.opacity(ink.isDark ? 0.16 : 0.09), ink.wash.opacity(0.75)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
        }
        .overlay {
            shape.strokeBorder(ink.increaseContrast ? ink.rule : ink.accent.opacity(0.25), lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
        }
        .blockOutline(ink, shape: shape)
    }

    @ViewBuilder
    private var pillarCards: some View {
        pillarCard(
            icon: "tray.and.arrow.down",
            tint: ink.dots[0],
            title: "Smart, Calm Inbox",
            detail: "Separates mail that needs your reply from FYI updates and receipts."
        )
        pillarCard(
            icon: "calendar.badge.checkmark",
            tint: ink.dots[1],
            title: "Calendar & Tasks",
            detail: "See today's schedule beside every thread and turn emails into tasks."
        )
        pillarCard(
            icon: "pencil.line",
            tint: ink.dots[2],
            title: "Drafts in Your Voice",
            detail: "Replies are pre-written in your tone and signed your way — never auto-sent."
        )
    }

    private func pillarCard(icon: String, tint: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Image(systemName: icon)
                .icon(15, .semibold)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .type(.note, .semibold)
                .foregroundStyle(ink.primary)
            Text(detail)
                .type(.small)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ftueCard(active: false)
    }
}

// MARK: - Step 2: Mail Accounts

private struct FTUEAccountsStep: View {
    @Bindable var model: AppModel
    var stageWidth: CGFloat = FTUEView.width - 224
    @Environment(\.ink) private var ink
    @State private var loadedAccounts: MailAccountsModel?

    private var activeAccounts: MailAccountsModel? { model.accountsSettings ?? loadedAccounts }

    private var connectedCount: Int {
        max(model.accounts.count, activeAccounts?.listed.filter { !$0.hidden }.count ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            // Embedded live MailAccountsContent when available, else visual provider guide cards
            if let accounts = activeAccounts {
                VStack(alignment: .leading, spacing: Space.m) {
                    if connectedCount > 0 {
                        HStack(spacing: 6) {
                            Circle().fill(ink.green).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text("\(connectedCount) \(connectedCount == 1 ? "account" : "accounts") connected")
                                .type(.small, .semibold)
                                .foregroundStyle(ink.primary)
                            Spacer(minLength: 0)
                        }
                    }
                    MailAccountsContent(model: accounts, showsIntro: false, compactSignatures: true)
                }
                .padding(Space.l)
                .ftueCard(active: false)
            } else {
                if connectedCount > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(ink.green).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text("\(connectedCount) \(connectedCount == 1 ? "account" : "accounts") connected")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Spacer(minLength: 0)
                    }
                    Flow(spacing: Space.s, lineSpacing: Space.s) {
                        ForEach(model.accounts) { account in
                            HStack(spacing: 6) {
                                Dot(color: ink.accountDot(account), size: 8)
                                Text(account.label)
                                    .type(.small, .semibold)
                                    .foregroundStyle(ink.primary)
                                Text(account.email)
                                    .type(.small)
                                    .foregroundStyle(ink.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .ftueCard(active: false, compact: true)
                        }
                    }
                }
                providerGuideGrid
            }
        }
        .onAppear {
            if loadedAccounts == nil {
                loadedAccounts = model.accountsSettingsModel()
            }
        }
    }

    private var providerGuideGrid: some View {
        let cols = stageWidth < 460
            ? [GridItem(.flexible(), spacing: Space.m)]
            : [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)]
        return VStack(alignment: .leading, spacing: Space.s) {
            Text("Supported providers")
                .type(.note, .semibold)
                .foregroundStyle(ink.primary)
            LazyVGrid(columns: cols, spacing: Space.m) {
                providerCard(icon: "envelope.fill", tint: ink.dots[0], name: "Gmail & Google Workspace",
                             note: "One-click Continue with Google — full labels, search, and Google Calendar sync.")
                providerCard(icon: "building.2", tint: ink.dots[1], name: "Outlook & Microsoft 365",
                             note: "Sign in with Microsoft device-code OAuth — tokens kept privately in Keychain.")
                providerCard(icon: "icloud", tint: ink.dots[2], name: "iCloud & Fastmail",
                             note: "Auto-filled IMAP & SMTP servers — just enter your address and app password.")
                providerCard(icon: "server.rack", tint: ink.dots[3], name: "Custom IMAP / SMTP",
                             note: "Works with Yahoo, Proton Bridge, or any standard mail server.")
            }
            Text("Accounts can be added and managed live in the installed app via Settings → Accounts.")
                .type(.small)
                .foregroundStyle(ink.secondary)
                .padding(.top, Space.xs)
        }
    }

    private func providerCard(icon: String, tint: Color, name: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Image(systemName: icon)
                    .icon(IconSize.control, .semibold)
                    .foregroundStyle(tint)
                Text(name)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
            }
            Text(note)
                .type(.small)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ftueCard(active: false)
    }
}

// MARK: - Step 3: Your Voice & Writing (with Real-Time Live Email Reply Preview)

private struct FTUEVoiceStep: View {
    @Bindable var model: AppModel
    var stageWidth: CGFloat = FTUEView.width - 224
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?
    @State private var previewFormal = false

    enum Field: Hashable { case name, casual, formal, style }

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: Space.l) {
            // Identity & Sign-offs Card
            VStack(alignment: .leading, spacing: Space.m) {
                HStack {
                    Text("Identity & sign-offs")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Spacer(minLength: 0)
                    if !(model.setup?.canSave ?? false) {
                        Text("Name & sign-offs required")
                            .type(.small, .semibold)
                            .foregroundStyle(ink.amber)
                    }
                }

                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Your name").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                    LineField(label: "Your name", text: nameBinding, placeholder: "First and last name", focus: $focus, field: .name, width: nil)
                }

                if stageWidth < 460 {
                    VStack(alignment: .leading, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Casual sign-off (people you know)").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                            LineField(label: "Sign-off for people you know", text: casualBinding, placeholder: "Cheers, Alex C", focus: $focus, field: .casual, width: nil)
                        }
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Formal sign-off (new contacts)").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                            LineField(label: "Sign-off for formal mail", text: formalBinding, placeholder: "Kind Regards, Alex", focus: $focus, field: .formal, width: nil)
                        }
                    }
                } else {
                    HStack(alignment: .top, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Casual sign-off (people you know)").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                            LineField(label: "Sign-off for people you know", text: casualBinding, placeholder: "Cheers, Alex C", focus: $focus, field: .casual, width: nil)
                        }
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Formal sign-off (new contacts)").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                            LineField(label: "Sign-off for formal mail", text: formalBinding, placeholder: "Kind Regards, Alex", focus: $focus, field: .formal, width: nil)
                        }
                    }
                }
            }
            .padding(Space.m)
            .ftueCard(active: false)

            // Tone Starters & Writing Style
            VStack(alignment: .leading, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("How your emails sound")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Text("Pick a starting tone or describe your own voice in plain words.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                }

                Flow(spacing: Space.s, lineSpacing: Space.s) {
                    ForEach(ToneStarter.all) { starter in
                        let selected = isSelected(starter)
                        Button {
                            withAnimation(Moves.snappy(reduce: reduceMotion)) {
                                model.applyToneStarter(starter)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: starter.icon)
                                    .icon(IconSize.inline, .semibold)
                                    .foregroundStyle(selected ? ink.onAccent : ink.accentText)
                                Text(starter.title)
                                    .type(.small, selected ? .semibold : .medium)
                                    .foregroundStyle(selected ? ink.onAccent : ink.primary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background {
                                RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
                                    .fill(selected ? ink.accent : ink.wash)
                            }
                            .overlay {
                                if !selected {
                                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
                                        .strokeBorder(ink.rule, lineWidth: ink.hairline)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    }
                }

                voiceStyleEditor
            }
            .padding(Space.m)
            .ftueCard(active: false)

            // Live Email Reply Preview Card
            liveReplyPreview

            // Drafting Ahead + Draft Writer Selector
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Write replies ahead")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Text("Mail that needs you has a draft waiting when you open it. Nothing is ever sent without your click.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Space.s)
                    SwitchToggle(title: prefs.draftsAhead ? "On" : "Off", on: prefs.draftsAhead, help: nil) {
                        prefs.draftsAhead.toggle()
                    }
                }

                Rectangle().fill(ink.rule).frame(height: ink.hairline)

                AIWriterPicker(model: model)
            }
            .padding(Space.m)
            .ftueCard(active: false)
        }
    }

    @ViewBuilder
    private var voiceStyleEditor: some View {
        let placeholder = "A few lines on how your emails sound"
        let currentText = model.setup?.style ?? ""
        if isSnapshot {
            Text(currentText.isEmpty ? placeholder : currentText)
                .type(.note)
                .lineSpacing(3)
                .foregroundStyle(currentText.isEmpty ? ink.secondary : ink.primary)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .boxField(multiline: true, minHeight: 84)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ZStack(alignment: .topLeading) {
                TextEditor(text: styleBinding)
                    .scrollContentBackground(.hidden)
                    .font(ink.font(.note))
                    .lineSpacing(3)
                    .foregroundStyle(ink.primary)
                    .focused($focus, equals: .style)
                    .accessibilityLabel("How you write")
                    .padding(.horizontal, -5)
                if currentText.isEmpty {
                    Text(placeholder)
                        .type(.note)
                        .foregroundStyle(ink.secondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .boxField(focused: focus == .style, multiline: true, minHeight: 84)
            .contentShape(Rectangle())
            .onTapGesture { focus = .style }
        }
    }

    private var liveReplyPreview: some View {
        let signOffRaw = previewFormal ? (model.setup?.formal ?? "Kind Regards, Alex") : (model.setup?.casual ?? "Cheers, Alex")
        let signOff = SetupState.twoLines(signOffRaw.trimmingCharacters(in: .whitespaces).isEmpty ? "Cheers, You" : signOffRaw)
        let previewBody = sampleBody(for: activeStarterID, formal: previewFormal)

        return VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "envelope.open")
                        .icon(IconSize.inline, .semibold)
                        .foregroundStyle(ink.accentText)
                    Text("Live reply preview")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    FTUEMiniPill(title: "Casual", active: !previewFormal) { previewFormal = false }
                    FTUEMiniPill(title: "Formal", active: previewFormal) { previewFormal = true }
                }
            }

            // Incoming context strip
            HStack(spacing: 6) {
                Text("Re: Friday launch deck")
                    .type(.small, .semibold)
                    .foregroundStyle(ink.primary)
                Text("· From \(previewFormal ? "Dr. Elena Brooks" : "Maya Lin")")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                Spacer(minLength: 0)
                Text("Draft ready")
                    .type(.tiny, .semibold)
                    .foregroundStyle(ink.green)
            }

            // Drafted reply box
            VStack(alignment: .leading, spacing: Space.s) {
                Text(previewBody)
                    .type(.note)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(signOff)
                    .type(.note, .medium)
                    .foregroundStyle(ink.accentText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.control, style: .continuous)
                    .fill(ink.paper)
            }
            .overlay {
                RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.control, style: .continuous)
                    .strokeBorder(ink.rule, lineWidth: ink.hairline)
            }
        }
        .padding(Space.m)
        .ftueCard(active: false)
    }

    private func isSelected(_ starter: ToneStarter) -> Bool {
        let current = (model.setup?.style ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return current == starter.styleText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeStarterID: String? {
        ToneStarter.all.first(where: isSelected)?.id
    }

    private func sampleBody(for starterID: String?, formal: Bool) -> String {
        let greeting = formal ? "Hi Elena," : "Hi Maya,"
        switch starterID {
        case "direct-crisp":
            return "\(greeting)\n\nYes, I'll review the deck and send notes by 2 pm today."
        case "friendly-detailed":
            return "\(greeting)\n\nThanks for pulling the deck together! I'll go through the launch slides this afternoon and send over my comments before 2 pm so we have plenty of buffer before 3."
        case "formal-polished":
            return "\(greeting)\n\nThank you for sharing the Friday launch deck. I will review the presentation this afternoon and provide my feedback prior to 2:00 pm."
        default:
            return "\(greeting)\n\nSounds good, I'll look through the deck this afternoon and send notes before 2 pm."
        }
    }

    private var nameBinding: Binding<String> {
        Binding(get: { model.setup?.fullName ?? "" }, set: { model.setup?.fullName = $0; model.setup?.nameChanged() })
    }
    private var casualBinding: Binding<String> {
        Binding(get: { model.setup?.casual ?? "" }, set: { model.setup?.casual = $0; model.setup?.casualTouched = true })
    }
    private var formalBinding: Binding<String> {
        Binding(get: { model.setup?.formal ?? "" }, set: { model.setup?.formal = $0; model.setup?.formalTouched = true })
    }
    private var styleBinding: Binding<String> {
        Binding(get: { model.setup?.style ?? "" }, set: { model.setup?.style = $0 })
    }
}

// MARK: - Step 4: Make It Yours (Look & Theme)

private struct FTUELookStep: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prefs = model.preferences
        let name = model.theme.name
        let darkTheme = ink.fixes(.appearance)
        let ownSurface = ink.fixes(.surface)

        VStack(alignment: .leading, spacing: Space.l) {
            // Live interactive preview + aesthetic mood strip
            VStack(alignment: .leading, spacing: Space.m) {
                AppearanceLivePreview(model: model)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("One-click moods")
                        .type(.small, .semibold, role: .label)
                        .foregroundStyle(ink.secondary)
                    MoodPresetStrip(model: model)
                }
            }

            // Light / Dark / Match Mac + Surface visual pickers
            VStack(alignment: .leading, spacing: Space.l) {
                VisualControlGroup(title: "Appearance", fixedNote: darkTheme ? "Always dark in \(name)" : nil, enabled: !darkTheme) {
                    AppearanceVisualPicker(selection: darkTheme ? .dark : prefs.appearance) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.appearance = choice }
                    }
                }
                VisualControlGroup(title: "Surface", fixedNote: ownSurface ? "Set by \(name)" : nil, enabled: !ownSurface) {
                    SurfaceVisualPicker(selection: ownSurface ? .theme : prefs.surface) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.surface = choice }
                    }
                }
            }

            // Accent colour swatches
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Accent colour")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                AccentRow(model: model)
            }
            .padding(Space.m)
            .ftueCard(active: false)

            // Themes grid
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Themes")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                ThemePicker(model: model)
            }
        }
    }
}

// MARK: - Step 5: Workspace & Layout

private struct FTUEWorkspaceStep: View {
    @Bindable var model: AppModel
    var stageWidth: CGFloat = FTUEView.width - 224
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var todoBarAvailable: Bool { isSnapshot || TodoBarLauncher.shared.helperPresent }
    private var todoBarOn: Bool { isSnapshot || TodoBarLauncher.shared.isOn }

    private var opensOnChoices: [OpensOn] {
        OpensOn.allCases.filter {
            ($0 != .home || model.showsHome) && ($0 != .calendar || model.calendarIsOn) && ($0 != .tasks || model.tasksIsOn)
        }
    }

    private var shownOpensOn: OpensOn {
        let kept = model.preferences.opensOn
        return opensOnChoices.contains(kept) ? kept : .mail
    }

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: Space.l) {
            // Places Grid
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Your places")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                let placeColumns = stageWidth < 460
                    ? [GridItem(.flexible(), spacing: Space.m)]
                    : [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)]
                LazyVGrid(columns: placeColumns, spacing: Space.m) {
                    placeCard(
                        icon: "house",
                        tint: ink.dots[0],
                        title: "Home Dashboard",
                        subtitle: "Morning overview of mail needing you, today's events, and tasks.",
                        on: model.showsHome,
                        enabled: true
                    ) { model.setShowsHome(!model.showsHome) }

                    placeCard(
                        icon: "calendar",
                        tint: ink.dots[1],
                        title: "Calendar",
                        subtitle: "Day, week, and month views right beside your inbox.",
                        on: prefs.showsCalendar,
                        enabled: true
                    ) { prefs.showsCalendar.toggle() }

                    placeCard(
                        icon: "checklist",
                        tint: ink.dots[2],
                        title: "Tasks & Projects",
                        subtitle: model.projects.isOn ? "Tree, table, and board views for active projects." : "Available when Woozy Todo is set up.",
                        on: prefs.showsTasks,
                        enabled: model.projects.isOn
                    ) { prefs.showsTasks.toggle() }

                    placeCard(
                        icon: "sidebar.left",
                        tint: ink.dots[3],
                        title: "Active Projects in Rail",
                        subtitle: "Pin active projects under Tasks for one-click access.",
                        on: prefs.railProjects,
                        enabled: model.projects.isOn && prefs.showsTasks
                    ) { prefs.railProjects.toggle() }
                }

                // To-Do Bar global pill card
                HStack(spacing: Space.m) {
                    Image(systemName: "menubar.rectangle")
                        .icon(16, .semibold)
                        .foregroundStyle(todoBarOn ? ink.accentText : ink.secondary)
                        .frame(width: 30, height: 30)
                        .background {
                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
                                .fill(ink.wash)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("To-Do Bar")
                                .type(.note, .semibold)
                                .foregroundStyle(ink.primary)
                            KeyCap(text: "⌥Space")
                        }
                        Text(todoBarAvailable
                             ? "Keep your tasks in a lightweight floating bar reachable from any app."
                             : "Comes with the installed Woozy Mail app.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    Spacer(minLength: Space.s)
                    SwitchToggle(title: todoBarOn ? "On" : "Off", on: todoBarOn, help: "Option-Space opens it from any app") {
                        TodoBarLauncher.shared.setOn(!TodoBarLauncher.shared.isOn)
                    }
                    .disabled(!todoBarAvailable)
                }
                .padding(Space.m)
                .ftueCard(active: todoBarOn && todoBarAvailable)
            }

            // Opens on pill selector
            VStack(alignment: .leading, spacing: Space.s) {
                Text("When Woozy Mail opens, start on")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Flow(spacing: Space.s, lineSpacing: Space.s) {
                    ForEach(opensOnChoices, id: \.self) { choice in
                        FTUEChoicePill(title: choice.title, active: shownOpensOn == choice) {
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.opensOn = choice }
                        }
                    }
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ftueCard(active: false)

            // Inbox Layout Visual Wireframes
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Inbox layout")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                if stageWidth < 460 {
                    VStack(alignment: .leading, spacing: Space.m) {
                        layoutToggleCard(
                            title: "Second line in list",
                            subtitle: "Shows the AI ask or subject under each sender.",
                            on: prefs.secondLine,
                            preview: AnyView(secondLineWireframe(on: prefs.secondLine))
                        ) { prefs.secondLine.toggle() }

                        layoutToggleCard(
                            title: "Today beside mail",
                            subtitle: "Keeps today's calendar & tasks strip visible in wide windows.",
                            on: prefs.todayBesideMail,
                            preview: AnyView(todayStripWireframe(on: prefs.todayBesideMail))
                        ) { prefs.todayBesideMail.toggle() }
                    }
                } else {
                    HStack(spacing: Space.m) {
                        layoutToggleCard(
                            title: "Second line in list",
                            subtitle: "Shows the AI ask or subject under each sender.",
                            on: prefs.secondLine,
                            preview: AnyView(secondLineWireframe(on: prefs.secondLine))
                        ) { prefs.secondLine.toggle() }

                        layoutToggleCard(
                            title: "Today beside mail",
                            subtitle: "Keeps today's calendar & tasks strip visible in wide windows.",
                            on: prefs.todayBesideMail,
                            preview: AnyView(todayStripWireframe(on: prefs.todayBesideMail))
                        ) { prefs.todayBesideMail.toggle() }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                // Receipts & newsletters fold behavior
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Receipts & newsletters")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Text("Keep bulk mail tucked out of the way when you open Mail.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    Spacer(minLength: Space.s)
                    HStack(spacing: 4) {
                        ForEach(ReceiptsStart.allCases, id: \.self) { choice in
                            FTUEMiniPill(title: shortReceiptLabel(choice), active: prefs.receiptsStartOpen == choice) {
                                withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.receiptsStartOpen = choice }
                            }
                        }
                    }
                }
                .padding(Space.m)
                .ftueCard(active: false)
            }

            // Calendar & Clock Basics
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Calendar & clock basics")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)

                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Week starts on").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                        HStack(spacing: 4) {
                            ForEach(WeekStart.allCases, id: \.self) { day in
                                FTUEMiniPill(title: day.title, active: prefs.weekStart == day) {
                                    prefs.weekStart = day
                                }
                            }
                        }
                    }
                    Spacer(minLength: Space.m)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Clock format").type(.small, .semibold, role: .label).foregroundStyle(ink.secondary)
                        HStack(spacing: 4) {
                            FTUEMiniPill(title: "12-hour", active: prefs.clock == .twelveHour) { prefs.clock = .twelveHour }
                            FTUEMiniPill(title: "24-hour", active: prefs.clock == .twentyFourHour) { prefs.clock = .twentyFourHour }
                        }
                    }
                }

                Rectangle().fill(ink.rule).frame(height: ink.hairline)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show weekends in week view")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Text("Off shows Monday–Friday in week view (month always shows all 7 days).")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    Spacer(minLength: Space.s)
                    SwitchToggle(title: prefs.showsWeekends ? "Shown" : "Hidden", on: prefs.showsWeekends, help: nil) {
                        prefs.showsWeekends.toggle()
                    }
                }
            }
            .padding(Space.m)
            .ftueCard(active: false)
        }
    }

    private func shortReceiptLabel(_ choice: ReceiptsStart) -> String {
        switch choice {
        case .lastUsed: "Remember"
        case .folded: "Folded"
        case .open: "Open"
        }
    }

    private func placeCard(icon: String, tint: Color, title: String, subtitle: String, on: Bool, enabled: Bool, toggle: @escaping () -> Void) -> some View {
        Button {
            if enabled { withAnimation(Moves.snappy(reduce: reduceMotion)) { toggle() } }
        } label: {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    ZStack {
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
                            .fill((on && enabled ? tint : ink.secondary).opacity(ink.isDark ? 0.22 : 0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: icon)
                            .icon(IconSize.inline, .semibold)
                            .foregroundStyle(on && enabled ? tint : ink.secondary)
                    }
                    Text(title)
                        .type(.note, .semibold)
                        .foregroundStyle(enabled ? ink.primary : ink.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: on && enabled ? "checkmark.circle.fill" : "circle")
                        .icon(IconSize.control)
                        .foregroundStyle(on && enabled ? ink.accent : ink.rule)
                }
                Text(subtitle)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ftueCard(active: on && enabled)
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(on && enabled ? [.isButton, .isSelected] : .isButton)
    }

    private func layoutToggleCard(title: String, subtitle: String, on: Bool, preview: AnyView, toggle: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Moves.snappy(reduce: reduceMotion)) { toggle() }
        } label: {
            VStack(alignment: .leading, spacing: Space.s) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.control, style: .continuous).fill(ink.ground.base))
                    .overlay(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.control, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairline))
                    .accessibilityHidden(true)

                HStack {
                    Text(title)
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Spacer(minLength: 0)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .icon(IconSize.control)
                        .foregroundStyle(on ? ink.accent : ink.rule)
                }
                Text(subtitle)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ftueCard(active: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func secondLineWireframe(on: Bool) -> some View {
        VStack(alignment: .leading, spacing: on ? 5 : 7) {
            ForEach(0..<2, id: \.self) { idx in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Circle().fill(idx == 0 ? ink.accent : ink.dots[1]).frame(width: 4.5, height: 4.5)
                        Capsule().fill(ink.primary.opacity(0.8)).frame(width: idx == 0 ? 54 : 44, height: 3)
                        Spacer(minLength: 0)
                        Capsule().fill(ink.secondary.opacity(0.4)).frame(width: 18, height: 2.5)
                    }
                    if on {
                        Capsule().fill(ink.secondary.opacity(0.45)).frame(width: idx == 0 ? 94 : 76, height: 2.5)
                            .padding(.leading, 9.5)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func todayStripWireframe(on: Bool) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(ink.paper).frame(width: 34, height: 36)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(ink.rule, lineWidth: 0.5))
            RoundedRectangle(cornerRadius: 3).fill(ink.paper).frame(maxWidth: .infinity).frame(height: 36)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(ink.rule, lineWidth: 0.5))
            if on {
                RoundedRectangle(cornerRadius: 3).fill(ink.accent.opacity(ink.isDark ? 0.25 : 0.16)).frame(width: 36, height: 36)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(ink.accent.opacity(0.55), lineWidth: 0.75))
            }
        }
        .padding(.horizontal, 10)
    }
}

// MARK: - Step 6: Focus, Privacy & Safety

private struct FTUEFocusStep: View {
    @Bindable var model: AppModel
    var stageWidth: CGFloat = FTUEView.width - 224
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var permission: NotificationPermission = .notDetermined

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: Space.l) {
            // Mail Notifications Scope + Permission
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text("Mail notifications")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Spacer(minLength: 0)
                    permissionBadge
                }

                if stageWidth < 520 {
                    VStack(alignment: .leading, spacing: Space.m) {
                        notifyScopeCards
                    }
                } else {
                    HStack(spacing: Space.m) {
                        notifyScopeCards
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                if permission != .allowed && prefs.notifications != .off {
                    HStack(spacing: Space.s) {
                        Text(permission == .denied
                             ? "Banners are currently off in macOS System Settings → Notifications."
                             : "Allow macOS banners so urgent mail and reminders can reach you.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                        Spacer(minLength: Space.s)
                        if permission == .notDetermined {
                            TextButton(title: "Enable Banners", tone: .accent, size: .compact) {
                                Task { permission = await model.requestNotificationPermission() }
                            }
                        }
                    }
                    .padding(.top, Space.xs)
                }
            }

            // Quiet Hours & Calendar/Task Alerts
            VStack(alignment: .leading, spacing: Space.m) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quiet hours")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Text("Silence mail banners overnight while keeping the Dock badge accurate.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    Spacer(minLength: Space.s)
                    SwitchToggle(title: prefs.quietHours ? "On" : "Off", on: prefs.quietHours, help: nil) {
                        prefs.quietHours.toggle()
                    }
                    .disabled(prefs.notifications == .off)
                }

                if prefs.quietHours && prefs.notifications != .off {
                    HStack(spacing: Space.l) {
                        HStack(spacing: Space.s) {
                            Text("From").type(.small, .semibold).foregroundStyle(ink.secondary)
                            ChoiceMenu.hours(prefs.quietFrom, in: 0...23, label: "Quiet from") { prefs.quietFrom = $0 }
                        }
                        HStack(spacing: Space.s) {
                            Text("Until").type(.small, .semibold).foregroundStyle(ink.secondary)
                            ChoiceMenu.hours(prefs.quietTo, in: 0...23, label: "Quiet until") { prefs.quietTo = $0 }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, Space.xs)
                }

                Rectangle().fill(ink.rule).frame(height: ink.hairline)

                HStack(spacing: Space.l) {
                    SwitchToggle(title: "Event alerts (\(prefs.eventAlertMinutes)m before)", on: prefs.eventAlerts, help: nil) {
                        prefs.eventAlerts.toggle()
                        if prefs.eventAlerts { Task { permission = await model.requestNotificationPermission() } }
                    }
                    SwitchToggle(title: "Task due reminders", on: prefs.taskReminders, help: nil) {
                        prefs.taskReminders.toggle()
                        if prefs.taskReminders { Task { permission = await model.requestNotificationPermission() } }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(Space.m)
            .ftueCard(active: false)

            // Privacy Shields
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Privacy shields")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                if stageWidth < 460 {
                    VStack(alignment: .leading, spacing: Space.m) {
                        shieldCards(prefs: prefs)
                    }
                } else {
                    HStack(spacing: Space.m) {
                        shieldCards(prefs: prefs)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Send Safety & Snooze Morning
            VStack(alignment: .leading, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack {
                        Text("Undo send countdown")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Spacer(minLength: 0)
                        Text(prefs.undoSendSeconds == 0 ? "Sends immediately" : "Holds for \(prefs.undoSendSeconds)s")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    HStack(spacing: Space.s) {
                        ForEach(Preferences.Key.undoSendSeconds.numbers ?? [0, 5, 8, 15, 30], id: \.self) { secs in
                            FTUEChoicePill(title: secs == 0 ? "Off" : "\(secs)s", active: prefs.undoSendSeconds == secs) {
                                withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.undoSendSeconds = secs }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                Rectangle().fill(ink.rule).frame(height: ink.hairline)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Snooze “Tomorrow morning”")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Text("When snoozed mail returns to your inbox.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    Spacer(minLength: Space.s)
                    ChoiceMenu.hours(prefs.snoozeMorningHour, in: 5...12, label: "Tomorrow morning is") { prefs.snoozeMorningHour = $0 }
                }
            }
            .padding(Space.m)
            .ftueCard(active: false)
        }
        .task {
            guard !isSnapshot else { return }
            permission = await model.notificationPermission()
        }
    }

    @ViewBuilder
    private var permissionBadge: some View {
        switch permission {
        case .allowed:
            HStack(spacing: 4) {
                Circle().fill(ink.green).frame(width: 6, height: 6)
                Text("Banners allowed").type(.tiny, .semibold).foregroundStyle(ink.green)
            }
        case .denied:
            HStack(spacing: 4) {
                Circle().fill(ink.amber).frame(width: 6, height: 6)
                Text("Off in macOS").type(.tiny, .semibold).foregroundStyle(ink.amber)
            }
        case .notDetermined:
            Text("Not asked yet").type(.tiny).foregroundStyle(ink.secondary)
        }
    }

    @ViewBuilder
    private var notifyScopeCards: some View {
        notifyScopeCard(
            scope: .needsYou,
            icon: "bell.badge",
            title: "Needs you",
            subtitle: "Calm focus — only alert for mail needing your reply."
        )
        notifyScopeCard(
            scope: .allUnread,
            icon: "bell",
            title: "All new mail",
            subtitle: "Show a banner for every incoming unread message."
        )
        notifyScopeCard(
            scope: .off,
            icon: "bell.slash",
            title: "No banners",
            subtitle: "Zero interruptions — check mail on your own schedule."
        )
    }

    @ViewBuilder
    private func shieldCards(prefs: Preferences) -> some View {
        shieldCard(
            icon: "eye.slash",
            title: "Block tracking pixels",
            subtitle: "Strips invisible 1×1 read receipts automatically.",
            active: prefs.blockTrackers,
            badge: prefs.blockTrackers ? "Protected" : "Off"
        ) { prefs.blockTrackers.toggle() }

        shieldCard(
            icon: "photo.badge.checkmark",
            title: "Remote web images",
            subtitle: prefs.remoteImages == .block ? "Blocked until you choose to load them." : "Loaded automatically (trackers still stripped).",
            active: prefs.remoteImages == .block,
            badge: prefs.remoteImages == .block ? "Blocked" : "Loaded"
        ) { prefs.remoteImages = prefs.remoteImages == .load ? .block : .load }
    }

    private func notifyScopeCard(scope: NotifyScope, icon: String, title: String, subtitle: String) -> some View {
        let active = model.preferences.notifications == scope
        return Button {
            withAnimation(Moves.snappy(reduce: reduceMotion)) {
                model.preferences.notifications = scope
            }
            if scope != .off && !isSnapshot {
                Task { permission = await model.requestNotificationPermission() }
            }
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Image(systemName: icon)
                        .icon(IconSize.control, .semibold)
                        .foregroundStyle(active ? ink.accentText : ink.secondary)
                    Spacer(minLength: 0)
                    if active {
                        Image(systemName: "checkmark.circle.fill")
                            .icon(IconSize.inline)
                            .foregroundStyle(ink.accent)
                    }
                }
                Text(title)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Text(subtitle)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ftueCard(active: active)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }

    private func shieldCard(icon: String, title: String, subtitle: String, active: Bool, badge: String, toggle: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Moves.snappy(reduce: reduceMotion)) { toggle() }
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Image(systemName: icon)
                        .icon(IconSize.control, .semibold)
                        .foregroundStyle(active ? ink.green : ink.secondary)
                    Spacer(minLength: 0)
                    Text(badge)
                        .type(.tiny, .semibold)
                        .foregroundStyle(active ? ink.green : ink.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill((active ? ink.green : ink.secondary).opacity(0.14)))
                }
                Text(title)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Text(subtitle)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ftueCard(active: active)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Step 7: All Set — Readiness Summary

private struct FTUEReadyStep: View {
    @Bindable var model: AppModel
    var stageWidth: CGFloat = FTUEView.width - 224
    @Environment(\.ink) private var ink

    private var accountCount: Int {
        max(model.accounts.count, model.accountsSettings?.listed.filter { !$0.hidden }.count ?? 0)
    }

    private var voiceReady: Bool {
        model.setup?.canSave ?? false
    }

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: Space.l) {
            // Celebratory Hero Header
            HStack(spacing: Space.m) {
                ZStack {
                    Circle()
                        .fill(ink.green.opacity(ink.isDark ? 0.24 : 0.14))
                        .frame(width: 44, height: 44)
                    Image(systemName: "checkmark.seal.fill")
                        .icon(22, .semibold)
                        .foregroundStyle(ink.green)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voiceReady ? "You're ready to roll." : "Almost ready — add your name to finish.")
                        .type(.body, .bold)
                        .foregroundStyle(ink.primary)
                    Text("Click any card below to tweak a choice before opening your workspace.")
                        .type(.note)
                        .foregroundStyle(ink.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(Space.m)
            .ftueStatusBanner(positive: voiceReady)

            // 2-Column Readiness Checklist across all 6 configured pillars
            let summaryColumns = stageWidth < 460
                ? [GridItem(.flexible(), spacing: Space.m)]
                : [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)]
            LazyVGrid(columns: summaryColumns, spacing: Space.m) {
                summaryCard(
                    step: .accounts,
                    title: "Mail Accounts",
                    summary: accountCount > 0
                        ? "\(accountCount) \(accountCount == 1 ? "account" : "accounts") connected and ready."
                        : "No account connected yet — add anytime in Settings.",
                    status: accountCount > 0 ? .ready : .optional
                )

                summaryCard(
                    step: .voice,
                    title: "Your Voice",
                    summary: voiceReady
                        ? "Signed “\(model.setup?.casual ?? "")” · \(prefs.draftWriter.title)."
                        : "Enter your name and sign-offs so replies sound like you.",
                    status: voiceReady ? .ready : .attention
                )

                summaryCard(
                    step: .look,
                    title: "Look & Theme",
                    summary: "\(model.theme.name) · \(prefs.appearance.title)\(model.accentHex.map { " · Accent \($0)" } ?? "").",
                    status: .ready
                )

                summaryCard(
                    step: .workspace,
                    title: "Workspace",
                    summary: workspaceSummary,
                    status: .ready
                )

                summaryCard(
                    step: .focus,
                    title: "Focus & Alerts",
                    summary: "\(prefs.notifications.title)\(prefs.quietHours ? " · Quiet hours on" : "") · \(prefs.eventAlerts ? "Event alerts on" : "Event alerts off").",
                    status: .ready
                )

                summaryCard(
                    step: .focus,
                    icon: "lock.shield",
                    title: "Privacy & Safety",
                    summary: "\(prefs.blockTrackers ? "Trackers blocked" : "Trackers allowed") · Undo send: \(prefs.undoSendSeconds == 0 ? "Off" : "\(prefs.undoSendSeconds)s").",
                    status: .ready
                )
            }

            // Reassuring footer note
            HStack(spacing: Space.s) {
                Image(systemName: "arrow.counterclockwise")
                    .icon(IconSize.inline, .semibold)
                    .foregroundStyle(ink.secondary)
                Text("You can replay this setup anytime from Settings → General, Help → Restart First-Time Setup, or the Command Bar (⌘K).")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, Space.xs)
        }
    }

    private var workspaceSummary: String {
        let prefs = model.preferences
        var parts: [String] = ["Opens on \(prefs.opensOn.title)"]
        if model.showsHome { parts.append("Home on") }
        if prefs.todayBesideMail { parts.append("Today strip") }
        parts.append(prefs.weekStart.title + " week")
        return parts.joined(separator: " · ") + "."
    }

    private enum SummaryStatus { case ready, optional, attention }

    private func summaryCard(step target: FTUEStep, icon: String? = nil, title: String, summary: String, status: SummaryStatus) -> some View {
        Button {
            model.ftueGo(to: target)
        } label: {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Image(systemName: icon ?? target.icon)
                        .icon(IconSize.inline, .semibold)
                        .foregroundStyle(ink.accentText)
                    Text(title)
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Spacer(minLength: 0)
                    switch status {
                    case .ready:
                        Image(systemName: "checkmark.circle.fill")
                            .icon(IconSize.control)
                            .foregroundStyle(ink.green)
                    case .optional:
                        Text("Optional")
                            .type(.tiny, .semibold)
                            .foregroundStyle(ink.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(ink.amber.opacity(0.16)))
                    case .attention:
                        Text("Needs name")
                            .type(.tiny, .semibold)
                            .foregroundStyle(ink.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(ink.amber.opacity(0.18)))
                    }
                }
                Text(summary)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text("Edit")
                        .type(.tiny, .semibold)
                        .foregroundStyle(ink.accentText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(ink.accentText)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ftueCard(active: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(summary). Click to edit.")
    }
}

// MARK: - Self-Contained FTUE Visual Primitives

private struct FTUEChoicePill: View {
    var title: String
    var active: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
        Button(action: pick) {
            Text(title)
                .type(.small, active ? .semibold : .medium)
                .foregroundStyle(active ? ink.onAccent : ink.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    shape.fill(active ? ink.accent : (hovering ? ink.hover : ink.wash))
                }
                .overlay {
                    if !active {
                        shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

private struct FTUEMiniPill: View {
    var title: String
    var active: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
        Button(action: pick) {
            Text(title)
                .type(.tiny, active ? .semibold : .medium)
                .foregroundStyle(active ? ink.onAccent : ink.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background {
                    shape.fill(active ? ink.accent : ink.wash)
                }
                .overlay {
                    if !active {
                        shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

private struct FTUECardSurface: ViewModifier {
    var active: Bool
    var compact: Bool = false
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let baseRadius = compact ? ink.radius.compact : ink.radius.card
        let radius: CGFloat = (ink.style.squareShapes || baseRadius == 0) ? 0 : baseRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if ink.style.cards == .ruled {
                    shape.fill(active ? ink.selection.opacity(0.45) : ink.paper)
                } else {
                    shape.fill(active ? ink.selection.opacity(0.75) : ink.wash.opacity(0.55))
                }
            }
            .overlay {
                if active {
                    shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.outline)
                } else if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: outline.width)
                } else if ink.increaseContrast {
                    shape.strokeBorder(ink.rule, lineWidth: Stroke.outline)
                } else {
                    shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
                }
            }
            .hardShadow(ink, shape: shape, on: active && ink.style.hardShadow != nil)
    }
}

private struct FTUEStatusBannerSurface: ViewModifier {
    var positive: Bool
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let radius: CGFloat = (ink.style.squareShapes || ink.radius.card == 0) ? 0 : ink.radius.card
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if ink.style.cards == .ruled {
                    shape.fill(ink.paper)
                } else if positive {
                    shape.fill(ink.green.opacity(ink.isDark ? 0.14 : 0.08))
                } else {
                    shape.fill(ink.wash.opacity(0.55))
                }
            }
            .overlay {
                if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: outline.width)
                } else if positive {
                    shape.strokeBorder(
                        ink.green.opacity(ink.isDark ? 0.45 : 0.35),
                        lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline
                    )
                } else {
                    shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
                }
            }
    }
}

private extension View {
    func ftueCard(active: Bool, compact: Bool = false) -> some View {
        modifier(FTUECardSurface(active: active, compact: compact))
    }

    func ftueStatusBanner(positive: Bool) -> some View {
        modifier(FTUEStatusBannerSurface(positive: positive))
    }
}
