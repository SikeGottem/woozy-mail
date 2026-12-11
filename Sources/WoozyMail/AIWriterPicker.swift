// Shared AI subscription picker & inline login panel used by both FTUE Step 3 (Your Voice) and Settings › Writing.
// Lets the user connect Claude, ChatGPT (Codex), or Gemini via their existing subscription (or stay 100% on-device),
// probing auth locally with zero tokens and pinning every provider to fast writing-tier models for drafts and inbox scanning.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailClaude
import WoozyMailCore
import WoozyMailGmail
import WoozyMailLocal

struct AIWriterPicker: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var statuses: [AISubscriptionProvider: AISubscriptionStatus] = [:]
    @State private var probing = false
    @State private var launching: AISubscriptionProvider?
    @State private var copiedInstall: AISubscriptionProvider?
    @State private var geminiOAuthTask: Task<Void, Never>?
    @State private var geminiOAuthURL: URL?
    @State private var geminiAttemptID: UInt64 = 0
    @State private var geminiNeedsClientConfig = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("AI provider")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Spacer(minLength: 0)
                if !isSnapshot {
                    TextButton(title: probing ? "Checking…" : "Refresh", tone: .quiet, size: .compact,
                               help: "Re-check which AI subscriptions are signed in on this Mac") {
                        Task { await probeAll() }
                    }
                    .disabled(probing)
                }
            }

            VStack(spacing: 0) {
                providerRow(
                    choice: .claudeWhenAvailable,
                    provider: .claude,
                    name: "Claude",
                    plan: AISubscriptionProvider.claude.subscriptionLabel,
                    tier: AISubscriptionProvider.claude.modelTierSummary
                )
                divider
                providerRow(
                    choice: .codexWhenAvailable,
                    provider: .codex,
                    name: "ChatGPT",
                    plan: AISubscriptionProvider.codex.subscriptionLabel,
                    tier: AISubscriptionProvider.codex.modelTierSummary
                )
                divider
                providerRow(
                    choice: .geminiWhenAvailable,
                    provider: .gemini,
                    name: "Gemini",
                    plan: AISubscriptionProvider.gemini.subscriptionLabel,
                    tier: AISubscriptionProvider.gemini.modelTierSummary
                )
                divider
                localRow
            }
            .background {
                shape.fill(ink.paper)
            }
            .clipShape(shape)
            .overlay {
                if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: outline.width)
                } else {
                    shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
                }
            }

            Text("Inbox scanning runs on-device first and falls back only to fast writing-tier models (Haiku, GPT mini, Flash) so scanning stays quick and preserves your subscription limits.")
                .type(.small)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            if isSnapshot {
                statuses = [
                    .claude: .connected(detail: "Claude Pro"),
                    .codex: .connected(detail: "ChatGPT"),
                    .gemini: .signedOut,
                ]
            } else {
                await probeAll()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !isSnapshot else { return }
            Task { await probeAll() }
        }
        .onDisappear {
            cancelGeminiSignIn()
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(ink.rule)
            .frame(height: ink.hairline)
            .accessibilityHidden(true)
    }

    private func providerRow(
        choice: DraftWriter,
        provider: AISubscriptionProvider,
        name: String,
        plan: String,
        tier: String
    ) -> some View {
        let active = model.preferences.draftWriter == choice
        let status = statuses[provider]
        return HStack(alignment: .center, spacing: Space.m) {
            Button {
                withAnimation(Moves.snappy(reduce: reduceMotion)) {
                    model.preferences.draftWriter = choice
                }
            } label: {
                HStack(alignment: .center, spacing: Space.m) {
                    radioMark(active: active)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Text(name)
                                .type(.note, .semibold)
                                .foregroundStyle(ink.primary)
                            Text(plan)
                                .type(.small)
                                .foregroundStyle(ink.secondary)
                        }
                        Text(tier)
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(name), \(plan)")
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)

            statusControl(for: provider, status: status)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 10)
        .background(active ? ink.selection.opacity(0.65) : Color.clear)
    }

    private var localRow: some View {
        let active = model.preferences.draftWriter == .onDeviceOnly
        return Button {
            withAnimation(Moves.snappy(reduce: reduceMotion)) {
                model.preferences.draftWriter = .onDeviceOnly
            }
        } label: {
            HStack(alignment: .center, spacing: Space.m) {
                radioMark(active: active)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text("On-device Mac")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Text("Apple Intelligence")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                    }
                    Text("100% local drafting — email text never leaves this Mac")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Built-in")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 10)
            .background(active ? ink.selection.opacity(0.65) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("On-device Mac only")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }

    private func radioMark(active: Bool) -> some View {
        ZStack {
            Circle()
                .strokeBorder(active ? ink.accent : ink.rule, lineWidth: active ? 5 : 1.25)
                .frame(width: 16, height: 16)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func statusControl(for provider: AISubscriptionProvider, status: AISubscriptionStatus?) -> some View {
        if provider == .gemini && launching == .gemini {
            HStack(spacing: Space.s) {
                if let url = geminiOAuthURL {
                    TextButton(
                        title: "Open Google sign-in",
                        tone: .accent,
                        leaves: true,
                        size: .compact,
                        help: "Open Google sign-in in your browser"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                } else {
                    Text("Waiting…")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                }
                TextButton(
                    title: "Cancel",
                    tone: .quiet,
                    size: .compact,
                    help: "Stop waiting for Google sign-in"
                ) {
                    cancelGeminiSignIn()
                }
            }
        } else {
            switch status {
        case .connected(let detail):
            if provider == .gemini && (launching == .gemini || geminiNeedsClientConfig) {
                geminiSignInControl
            } else {
                HStack(spacing: Space.s) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(ink.green)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(shortConnectionLabel(detail))
                            .type(.small, .medium)
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                    }
                    TextButton(title: "Reconnect", tone: .quiet, size: .compact,
                               help: "Sign in again with \(provider.subscriptionLabel)") {
                        signIn(provider)
                    }
                }
            }
        case .signedOut:
            if provider == .gemini {
                geminiSignInControl
            } else {
                TextButton(
                    title: launching == provider ? "Waiting…" : "Sign in",
                    tone: .accent,
                    size: .compact,
                    help: "Connect your \(provider.subscriptionLabel) subscription (\(provider.signInCommand))"
                ) {
                    signIn(provider)
                }
                .disabled(launching == provider)
            }
        case .notInstalled:
            if provider == .gemini {
                geminiSignInControl
            } else {
                HStack(spacing: Space.s) {
                    TextButton(
                        title: copiedInstall == provider ? "Copied" : "Copy install",
                        tone: .quiet,
                        size: .compact,
                        help: "Copy: \(provider.installCommand)"
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(provider.installCommand, forType: .string)
                        copiedInstall = provider
                        model.showToast("Copied install command for \(provider.displayName).")
                    }
                    TextButton(
                        title: "Set up",
                        tone: .accent,
                        size: .compact,
                        help: "Open setup steps for \(provider.displayName) CLI"
                    ) {
                        signIn(provider)
                    }
                }
            }
        case nil:
            Text("Checking…")
                .type(.small)
                .foregroundStyle(ink.secondary)
        }
        }
    }

    private func shortConnectionLabel(_ detail: String?) -> String {
        guard let detail, !detail.isEmpty else { return "Connected" }
        if detail.count > 22 { return "Connected" }
        return detail
    }

    private func probeAll() async {
        probing = true
        defer { probing = false }
        await model.refreshAIStatusNow()
        async let claude = AISubscriptionAuth.probe(.claude)
        async let codex = AISubscriptionAuth.probe(.codex)
        async let nativeGeminiEmail = model.googleGeminiAuth.primarySignedInEmail()
        async let cliGemini = AISubscriptionAuth.probe(.gemini)
        let (c, x, gEmail, gCLI) = await (claude, codex, nativeGeminiEmail, cliGemini)
        let geminiStatus: AISubscriptionStatus = if let gEmail, !gEmail.isEmpty {
            .connected(detail: gEmail)
        } else if gCLI.isConnected {
            gCLI
        } else {
            .signedOut
        }
        statuses = [.claude: c, .codex: x, .gemini: geminiStatus]
    }

    private func signIn(_ provider: AISubscriptionProvider) {
        launching = provider
        // Selecting the provider you're connecting keeps the intent clear.
        switch provider {
        case .claude: model.preferences.draftWriter = .claudeWhenAvailable
        case .codex: model.preferences.draftWriter = .codexWhenAvailable
        case .gemini:
            model.preferences.draftWriter = .geminiWhenAvailable
            signInGeminiWithGoogle()
            return
        }
        do {
            let script = try AISubscriptionAuth.makeSignInScript(for: provider)
            NSWorkspace.shared.open(script)
            model.showToast("Opened \(provider.displayName) sign-in. Return here once signed in.")
        } catch {
            model.showToast("Couldn't start \(provider.displayName) sign-in: \(error.localizedDescription)")
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            launching = nil
        }
    }

    @ViewBuilder
    private var geminiSignInControl: some View {
        HStack(spacing: Space.s) {
            if geminiNeedsClientConfig {
                TextButton(
                    title: "Import OAuth JSON…",
                    tone: .accent,
                    size: .compact,
                    help: "Choose a Desktop app client_secret_*.json from Google Cloud Console"
                ) {
                    pickGeminiOAuthClientJSON()
                }
            } else if launching == .gemini {
                if let url = geminiOAuthURL {
                    TextButton(
                        title: "Open Google sign-in",
                        tone: .accent,
                        leaves: true,
                        size: .compact,
                        help: "Open Google sign-in in your browser"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                } else {
                    Text("Waiting…")
                        .type(.small, .medium)
                        .foregroundStyle(ink.secondary)
                }
                TextButton(title: "Cancel", tone: .quiet, size: .compact, help: "Stops waiting for Google sign-in") {
                    cancelGeminiSignIn()
                }
            } else {
                TextButton(
                    title: "Continue with Google",
                    tone: .accent,
                    size: .compact,
                    help: "Sign in with Google directly in your browser — no CLI install needed"
                ) {
                    signIn(.gemini)
                }
            }
        }
    }

    private func cancelGeminiSignIn() {
        geminiAttemptID &+= 1
        geminiOAuthTask?.cancel()
        geminiOAuthTask = nil
        geminiOAuthURL = nil
        if launching == .gemini {
            launching = nil
        }
    }

    private func pickGeminiOAuthClientJSON() {
        let panel = NSOpenPanel()
        panel.title = "Choose Google OAuth Client JSON"
        panel.message = "Select the Desktop app client_secret_*.json file downloaded from Google Cloud Console."
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try GoogleOAuthConfig.importFile(at: url, home: MailHome.url())
            geminiNeedsClientConfig = false
            model.showToast("Imported Google OAuth client. Click Continue with Google to sign in.")
        } catch {
            model.showToast(error.localizedDescription)
        }
    }

    private func signInGeminiWithGoogle() {
        let auth = model.googleGeminiAuth
        geminiNeedsClientConfig = false
        geminiAttemptID &+= 1
        let attempt = geminiAttemptID
        geminiOAuthTask?.cancel()
        geminiOAuthURL = nil
        geminiOAuthTask = Task {
            do {
                let email = try await auth.signInSingleAccount { progress in
                    Task { @MainActor in
                        guard geminiAttemptID == attempt else { return }
                        switch progress {
                        case .openingBrowser(let url):
                            if GoogleAuth.isAllowedAuthorizationURL(url) {
                                geminiOAuthURL = url
                                NSWorkspace.shared.open(url)
                            }
                        case .exchangingToken:
                            NSApp?.activate(ignoringOtherApps: true)
                        }
                    }
                }
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    if launching == .gemini { launching = nil }
                    geminiOAuthTask = nil
                    geminiOAuthURL = nil
                    statuses[.gemini] = .connected(detail: email)
                    NSApp?.activate(ignoringOtherApps: true)
                    AIConnectionHealth.shared.clear(id: AIProviderKind.gemini.rawValue)
                    AIConnectionHealth.shared.clear(id: "cli:gemini")
                    Task { await model.refreshAIStatusNow() }
                    model.showToast("Connected Google Gemini (\(email)).")
                }
            } catch is CancellationError, GoogleAuthError.cancelled {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    if launching == .gemini { launching = nil }
                    geminiOAuthTask = nil
                    geminiOAuthURL = nil
                }
            } catch GoogleAuthError.missingClientConfig {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    if launching == .gemini { launching = nil }
                    geminiOAuthTask = nil
                    geminiOAuthURL = nil
                    geminiNeedsClientConfig = true
                    model.showToast(GoogleAuthError.missingClientConfig.localizedDescription)
                }
            } catch {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    if launching == .gemini { launching = nil }
                    geminiOAuthTask = nil
                    geminiOAuthURL = nil
                    model.showToast("Couldn't connect Google Gemini: \(error.localizedDescription)")
                }
            }
        }
    }
}
