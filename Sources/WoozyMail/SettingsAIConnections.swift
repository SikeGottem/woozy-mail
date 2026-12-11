// Visual Settings card for connecting direct/local AI models (Gemini, OpenAI, Anthropic API, OpenRouter, Ollama, Custom/Antigravity proxy), splitting fast scanning vs reply writing, and toggling Smart Auto-Sort and Cross-Thread Context.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore
import WoozyMailGmail
import WoozyMailLocal

struct SettingsAIConnectionsCard: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var config: AIRoutingConfig = AIRoutingConfig()
    @State private var selectedID: String? = AIProviderKind.gemini.rawValue
    @State private var apiKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var testing: Bool = false
    @State private var testResult: TestOutcome?
    @State private var saveError: String?
    @State private var rescanning: Bool = false
    @State private var healthStates: [String: AIProviderHealthState] = [:]
    @State private var geminiGoogleEmail: String? = nil
    @State private var geminiSigningIn: Bool = false
    @State private var geminiSignInPage: URL? = nil
    @State private var geminiSignInTask: Task<Void, Never>? = nil
    @State private var geminiAttemptID: UInt64 = 0
    @State private var geminiNeedsClientConfig: Bool = false
    @State private var showGeminiAPIKeyFallback: Bool = false

    private enum TestOutcome: Equatable {
        case ok(latencyMs: Int, model: String)
        case failed(String)
    }

    var body: some View {
        let enabledCount = config.enabledConnections().count
        let brokenCount = healthStates.values.filter(\.isBroken).count
        SettingsCardSection(
            icon: "cpu",
            title: "Direct AI models, Jev triage & free local/cloud options",
            subtitle: "Pair a free or ultra-cheap fast sorter (Groq Free ~150ms, Gemini Flash-Lite Free, Ollama $0 Local, or Jev $0.04/1M) with a strong reply writer — works on Mac and Windows."
        ) {
            if brokenCount > 0 {
                SettingsBadgePill(
                    brokenCount == 1 ? "1 issue" : "\(brokenCount) issues",
                    icon: "exclamationmark.triangle.fill",
                    tone: .amber
                )
            } else {
                SettingsBadgePill(
                    enabledCount == 0 ? "Built-in" : (enabledCount == 1 ? "1 API ready" : "\(enabledCount) APIs ready"),
                    icon: enabledCount > 0 ? "checkmark.circle.fill" : "sparkles",
                    tone: enabledCount > 0 ? .green : .neutral
                )
            }
        } content: {
            if let alert = model.aiHealthAlert {
                healthAlertBanner(alert)
            }
            roleRoutingSection
            VisualCardDivider()
            smartFeatureToggles
            VisualCardDivider()
            providerGridSection
            if let id = selectedID, let index = config.connections.firstIndex(where: { $0.id == id }) {
                connectionEditor(at: index)
            }
        }
        .onAppear {
            loadConfig()
            healthStates = AIConnectionHealth.shared.allStates
            refreshGeminiOAuthStatus()
        }
        .onDisappear {
            geminiAttemptID &+= 1
            geminiSignInTask?.cancel()
            geminiSignInTask = nil
            geminiSigningIn = false
            geminiSignInPage = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: AIConnectionHealth.didChangeNotification)) { _ in
            healthStates = AIConnectionHealth.shared.allStates
            model.syncAIHealth()
        }
    }

    private func healthAlertBanner(_ alert: AIHealthAlert) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        let tint = alert.fellBackToOnDevice ? ink.amber : ink.red
        return HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .icon(13, .semibold)
                .foregroundStyle(tint)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("AI connection needs attention")
                    .type(.small, .semibold)
                    .foregroundStyle(ink.primary)
                Text(alert.summary)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.xs)
            TextButton(title: "Dismiss", tone: .quiet, size: .compact) {
                model.dismissAIHealthAlert()
            }
        }
        .padding(Space.s)
        .background(shape.fill(tint.opacity(ink.isDark ? 0.18 : 0.10)))
        .overlay(shape.strokeBorder(tint.opacity(0.4), lineWidth: ink.hairline))
    }

    // MARK: - Role Routing

    private var roleRoutingSection: some View {
        let enabled = config.enabledConnections()
        let writers = enabled.filter { $0.kind.supportsWriting }
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.m) {
                rolePicker(
                    title: "Inbox scanner & auto-sort",
                    caption: "Free/cheap System 1 sorter · runs once per new email",
                    selection: scannerSelection,
                    enabled: enabled
                )
                rolePicker(
                    title: "Reply & compose writer",
                    caption: "Smart System 2 writer · mirrors your real sent emails",
                    selection: writerSelection,
                    enabled: writers
                )
            }
        }
    }

    private func rolePicker(
        title: String,
        caption: String,
        selection: Binding<String>,
        enabled: [AIConnection]
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .type(.small, .semibold, role: .label)
                .foregroundStyle(ink.primary)
            Menu {
                Button("Automatic (Built-in / On-device)") {
                    selection.wrappedValue = "__auto__"
                }
                if !enabled.isEmpty {
                    Divider()
                    ForEach(enabled) { conn in
                        Button("\(conn.name) · \(title.contains("scanner") ? conn.scannerModel : conn.writerModel)") {
                            selection.wrappedValue = conn.id
                        }
                    }
                }
            } label: {
                HStack(spacing: Space.xs) {
                    Text(roleDisplayLabel(for: selection.wrappedValue, isScanner: title.contains("scanner")))
                        .type(.small, .medium)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .icon(10, .semibold)
                        .foregroundStyle(ink.secondary)
                }
                .padding(.horizontal, Space.s)
                .padding(.vertical, 7)
                .background(shape.fill(ink.paper))
                .overlay(shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline))
            }
            .buttonStyle(.plain)
            .focusRing(radius: ink.radius.compact)

            Text(caption)
                .type(.tiny)
                .foregroundStyle(ink.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func roleDisplayLabel(for raw: String, isScanner: Bool) -> String {
        if raw == "__auto__" { return "Automatic (Built-in)" }
        if let conn = config.connection(id: raw), conn.enabled {
            let modelName = isScanner ? conn.scannerModel : conn.writerModel
            return "\(conn.name) · \(modelName)"
        }
        return "Automatic (Built-in)"
    }

    private var scannerSelection: Binding<String> {
        Binding(
            get: {
                if case .connection(let id) = config.scanner { return id }
                return "__auto__"
            },
            set: { newValue in
                config.scanner = newValue == "__auto__" ? .automatic : .connection(newValue)
                persistConfig()
            }
        )
    }

    private var writerSelection: Binding<String> {
        Binding(
            get: {
                if case .connection(let id) = config.writer { return id }
                return "__auto__"
            },
            set: { newValue in
                config.writer = newValue == "__auto__" ? .automatic : .connection(newValue)
                persistConfig()
            }
        )
    }

    // MARK: - Smart Auto-Sort & Context Toggles

    private var smartFeatureToggles: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VisualToggleRow(
                icon: "tag",
                title: "Smart auto-sort & labels",
                subtitle: "Assigns Finance, Meeting, Travel, Delivery, Personal, Update, or Promo labels in the same scan pass (zero extra calls), floats high-importance mail up, and folds low-signal promos.",
                on: config.smartAutoSort
            ) {
                withAnimation(Moves.snappy(reduce: reduceMotion)) {
                    config.smartAutoSort.toggle()
                    persistConfig()
                }
            }

            VisualToggleRow(
                icon: "clock.arrow.circlepath",
                title: "Cross-thread context & real voice examples",
                subtitle: "Feeds up to 4 recent past threads with the sender plus 3 of your real sent replies from local mail.db so drafts sound like you.",
                on: config.includeCrossThreadContext
            ) {
                withAnimation(Moves.snappy(reduce: reduceMotion)) {
                    config.includeCrossThreadContext.toggle()
                    persistConfig()
                }
            }

            HStack(spacing: Space.s) {
                TextButton(
                    title: rescanning ? "Re-sorting…" : "Re-sort inbox now",
                    tone: .quiet,
                    size: .compact,
                    help: "Clears cached inbox briefs and freshly sorts & labels current inbox threads using your active scanner."
                ) {
                    rescanning = true
                    Task {
                        await model.rebriefInboxNow()
                        await MainActor.run { rescanning = false }
                    }
                }
                .disabled(rescanning || isSnapshot)
                Text("Re-scans existing inbox emails with your newly picked scanner & labels.")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Provider Grid

    private var providerGridSection: some View {
        let columns = [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s)]
        return VStack(alignment: .leading, spacing: Space.s) {
            Text("Connect a provider")
                .type(.small, .semibold, role: .label)
                .foregroundStyle(ink.secondary)

            LazyVGrid(columns: columns, spacing: Space.s) {
                ForEach(config.connections) { conn in
                    providerTile(conn)
                }
            }
        }
    }

    private func providerTile(_ conn: AIConnection) -> some View {
        let selected = selectedID == conn.id
        let isScanner = config.scanner == .connection(conn.id)
        let isWriter = config.writer == .connection(conn.id)
        let health = healthStates[conn.id.lowercased()]
        let isBroken = health?.isBroken == true
        let shape = RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)

        return Button {
            withAnimation(Moves.snappy(reduce: reduceMotion)) {
                selectConnection(conn.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: Space.xs) {
                    Image(systemName: conn.kind.symbolName)
                        .icon(12, .semibold)
                        .foregroundStyle(isBroken ? ink.red : (conn.enabled ? ink.accentGlyph : ink.secondary))
                        .accessibilityHidden(true)
                    Text(conn.name)
                        .type(.small, .semibold)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isBroken {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .icon(10, .semibold)
                            .foregroundStyle(ink.red)
                            .accessibilityLabel("Connection broken")
                    } else if conn.enabled {
                        Circle()
                            .fill(ink.green)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("Enabled")
                    }
                }

                Text(health?.message ?? conn.kind.tagline)
                    .type(.tiny)
                    .foregroundStyle(isBroken ? ink.red : ink.secondary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(conn.kind.costBadge)
                        .type(.tiny, .medium)
                        .foregroundStyle(conn.kind == .groq || conn.kind == .gemini || conn.kind == .ollama ? ink.green : ink.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(ink.wash))
                    if isScanner {
                        Text("Scanner")
                            .type(.tiny, .semibold)
                            .foregroundStyle(ink.accentText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(ink.accent.opacity(ink.isDark ? 0.24 : 0.14)))
                    }
                    if isWriter {
                        Text("Writer")
                            .type(.tiny, .semibold)
                            .foregroundStyle(ink.accentText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(ink.accent.opacity(ink.isDark ? 0.24 : 0.14)))
                    }
                }
            }
            .padding(Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(selected ? ink.selection.opacity(0.65) : ink.paper))
            .overlay {
                if selected {
                    shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
                } else {
                    shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusRing(radius: ink.radius.control)
    }

    // MARK: - Inline Connection Editor

    private func connectionEditor(at index: Int) -> some View {
        let conn = config.connections[index]
        let shape = RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)

        return VStack(alignment: .leading, spacing: Space.m) {
            editorHeader(at: index, conn: conn)
            scannerModelSection(at: index, conn: conn)
            if conn.kind.supportsWriting {
                writerModelSection(at: index, conn: conn)
            } else {
                Text("Jev is a System 1 probabilistic sorter ($0.042/1M input, $0 output) — pair it with any Reply writer above.")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
            }
            if conn.kind == .ollama || conn.kind == .customOpenAI || conn.kind == .openRouter || conn.kind == .jev || !conn.baseURL.isEmpty {
                endpointSection(at: index, conn: conn)
            }
            if conn.kind == .gemini {
                geminiGoogleSignInSection(at: index, conn: conn)
            } else {
                apiKeySection(conn: conn)
            }
            editorActionsSection(at: index, conn: conn)
            editorStatusSection
        }
        .padding(Space.m)
        .background(shape.fill(ink.wash.opacity(0.65)))
        .overlay(shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline))
    }

    private func editorHeader(at index: Int, conn: AIConnection) -> some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(conn.name)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Text(conn.kind.tagline)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
            }
            Spacer(minLength: 0)
            Toggle("Enabled", isOn: Binding(
                get: { config.connections[index].enabled },
                set: { newVal in
                    config.connections[index].enabled = newVal
                    if !newVal {
                        if config.scanner == .connection(conn.id) { config.scanner = .automatic }
                        if config.writer == .connection(conn.id) { config.writer = .automatic }
                        AIConnectionHealth.shared.clear(id: conn.id)
                    } else if AIConnection.validatedBaseURL(config.connections[index].effectiveBaseURL) == nil {
                        config.connections[index].enabled = false
                        saveError = "Endpoint URL must use HTTPS (or http://127.0.0.1 for local servers) without embedded credentials or query strings."
                        return
                    }
                    persistConfig()
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .accessibilityLabel("Enable \(conn.name)")
        }
    }

    private func scannerModelSection(at index: Int, conn: AIConnection) -> some View {
        let presets = conn.kind.suggestedModels
        let current = config.connections[index].scannerModel
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text("Scanner model (fast & cheap)")
                .type(.small, .semibold, role: .label)
                .foregroundStyle(ink.secondary)
            HStack(spacing: Space.xs) {
                ForEach(presets, id: \.id) { preset in
                    modelChip(label: preset.label, hint: preset.hint, active: current == preset.id) {
                        config.connections[index].scannerModel = preset.id
                        persistConfig()
                    }
                }
            }
            TextField("Model ID (e.g. \(conn.kind.defaultScannerModel))", text: Binding(
                get: { config.connections[index].scannerModel },
                set: { config.connections[index].scannerModel = $0 }
            ))
            .onSubmit { persistConfig() }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
        }
    }

    private func writerModelSection(at index: Int, conn: AIConnection) -> some View {
        let presets = conn.kind.suggestedModels
        let current = config.connections[index].writerModel
        return VStack(alignment: .leading, spacing: Space.xs) {
            Text("Reply writer model")
                .type(.small, .semibold, role: .label)
                .foregroundStyle(ink.secondary)
            HStack(spacing: Space.xs) {
                ForEach(presets, id: \.id) { preset in
                    modelChip(label: preset.label, hint: preset.hint, active: current == preset.id) {
                        config.connections[index].writerModel = preset.id
                        persistConfig()
                    }
                }
            }
            TextField("Model ID (e.g. \(conn.kind.defaultWriterModel))", text: Binding(
                get: { config.connections[index].writerModel },
                set: { config.connections[index].writerModel = $0 }
            ))
            .onSubmit { persistConfig() }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
        }
    }

    private func endpointSection(at index: Int, conn: AIConnection) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Endpoint URL (HTTPS, or http://127.0.0.1 for local servers)")
                .type(.small, .semibold, role: .label)
                .foregroundStyle(ink.secondary)
            TextField(conn.kind.defaultBaseURL, text: Binding(
                get: { config.connections[index].baseURL },
                set: { config.connections[index].baseURL = $0 }
            ))
            .onSubmit { persistConfig() }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
        }
    }

    private func geminiGoogleSignInSection(at index: Int, conn: AIConnection) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("Google account")
                    .type(.small, .semibold, role: .label)
                    .foregroundStyle(ink.secondary)
                if let email = geminiGoogleEmail {
                    SettingsBadgePill("Signed in · \(email)", icon: "checkmark.circle.fill", tone: .green)
                }
            }

            if geminiSigningIn {
                HStack(spacing: Space.s) {
                    MailButton(title: "Waiting for Google…", role: .primary, size: .compact, busy: true) {}
                        .disabled(true)
                    if let page = geminiSignInPage, GoogleAuth.isAllowedAuthorizationURL(page) {
                        TextButton(title: "Reopen browser", tone: .accent, leaves: true, size: .compact) {
                            NSWorkspace.shared.open(page)
                        }
                    }
                    TextButton(title: "Cancel", tone: .quiet, size: .compact) {
                        geminiAttemptID &+= 1
                        geminiSignInTask?.cancel()
                        geminiSignInTask = nil
                        geminiSigningIn = false
                        geminiSignInPage = nil
                    }
                }
                Text("Finish signing in to Google in your browser, then come back here.")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
            } else if geminiNeedsClientConfig {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("This local source build doesn't have a Google OAuth client bundled yet. Import a Desktop app OAuth JSON from Google Cloud Console once:")
                        .type(.tiny)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Space.s) {
                        MailButton(title: "Choose Google OAuth JSON…", role: .primary, size: .compact,
                                   help: "Import a Desktop app client_secret_*.json file") {
                            pickGeminiOAuthClientJSON(at: index)
                        }
                        .disabled(isSnapshot)
                        TextButton(title: "Try again", tone: .quiet, size: .compact) {
                            geminiNeedsClientConfig = false
                            signInWithGoogleForGemini(at: index)
                        }
                        .disabled(isSnapshot)
                    }
                }
            } else if geminiGoogleEmail != nil {
                HStack(spacing: Space.s) {
                    TextButton(title: "Switch Google account", tone: .accent, size: .compact) {
                        signInWithGoogleForGemini(at: index)
                    }
                    .disabled(isSnapshot)
                    TextButton(title: "Sign out", tone: .quiet, size: .compact) {
                        signOutOfGoogleGemini()
                    }
                    .disabled(isSnapshot)
                }
            } else {
                HStack(spacing: Space.s) {
                    MailButton(
                        title: "Continue with Google",
                        icon: "g.circle.fill",
                        role: .primary,
                        size: .compact,
                        help: "Sign in with your Google account to use Gemini — no API key needed"
                    ) {
                        signInWithGoogleForGemini(at: index)
                    }
                    .disabled(isSnapshot)
                }
                Text("Sign in with Google directly in your browser — no API key needed.")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
            }

            DisclosureGroup(isExpanded: $showGeminiAPIKeyFallback) {
                apiKeySection(conn: conn)
                    .padding(.top, Space.xs)
            } label: {
                Text(hasStoredKey ? "API key saved in Keychain (optional override)" : "Or use a Google AI Studio API key instead (optional)")
                    .type(.tiny, .medium)
                    .foregroundStyle(ink.secondary)
            }
        }
    }

    private func apiKeySection(conn: AIConnection) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Text(conn.kind.requiresAPIKey ? "API key (stored in macOS Keychain)" : "API key (optional for local / proxy)")
                    .type(.small, .semibold, role: .label)
                    .foregroundStyle(ink.secondary)
                if hasStoredKey {
                    SettingsBadgePill("Saved in Keychain", icon: "lock.fill", tone: .green)
                }
            }
            HStack(spacing: Space.s) {
                SecureField(hasStoredKey ? "•••••••••••••••• (saved — paste to replace)" : "Paste API key", text: $apiKeyDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                if hasStoredKey {
                    TextButton(title: "Clear", tone: .quiet, size: .compact) {
                        clearKey(for: conn.id)
                    }
                }
            }
        }
    }

    private func editorActionsSection(at index: Int, conn: AIConnection) -> some View {
        HStack(spacing: Space.s) {
            TextButton(title: testing ? "Testing…" : "Save & Test", tone: .accent, size: .compact) {
                saveAndTest(at: index)
            }
            .disabled(testing || isSnapshot)

            if conn.enabled {
                TextButton(
                    title: config.scanner == .connection(conn.id) ? "Scanning with this ✓" : "Use for scanning",
                    tone: .quiet,
                    size: .compact
                ) {
                    config.scanner = .connection(conn.id)
                    persistConfig()
                }
                if conn.kind.supportsWriting {
                    TextButton(
                        title: config.writer == .connection(conn.id) ? "Writing with this ✓" : "Use for replies",
                        tone: .quiet,
                        size: .compact
                    ) {
                        config.writer = .connection(conn.id)
                        persistConfig()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var editorStatusSection: some View {
        if let testResult {
            switch testResult {
            case .ok(let ms, let modelName):
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ink.green)
                    Text("Connected to \(modelName) in \(ms) ms — ready to scan and draft.")
                        .type(.small)
                        .foregroundStyle(ink.primary)
                }
            case .failed(let msg):
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ink.amber)
                    Text(msg)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        if let saveError {
            Text(saveError)
                .type(.small)
                .foregroundStyle(ink.red)
        }
    }

    private func modelChip(label: String, hint: String, active: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .type(.tiny, active ? .semibold : .medium)
                    .foregroundStyle(active ? ink.accentText : ink.primary)
                    .lineLimit(1)
                Text(hint)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(shape.fill(active ? ink.accent.opacity(ink.isDark ? 0.22 : 0.12) : ink.paper))
            .overlay(shape.strokeBorder(active ? ink.choiceMark : ink.rule, lineWidth: active ? Stroke.focus : ink.hairline))
        }
        .buttonStyle(.plain)
        .focusRing(radius: ink.radius.compact)
    }

    // MARK: - Persistence & Testing

    private func loadConfig() {
        config = model.aiConfig.current
        if let firstEnabled = config.enabledConnections().first {
            selectConnection(firstEnabled.id)
        } else {
            selectConnection(AIProviderKind.gemini.rawValue)
        }
    }

    private func selectConnection(_ id: String) {
        selectedID = id
        apiKeyDraft = ""
        testResult = nil
        saveError = nil
        hasStoredKey = (try? model.aiKeys.apiKey(for: id)) != nil
    }

    private func persistConfig() {
        saveError = nil
        if let invalid = config.connections.first(where: { $0.enabled && AIConnection.validatedBaseURL($0.effectiveBaseURL) == nil }) {
            saveError = "\(invalid.name) needs a valid HTTPS (or http://127.0.0.1) endpoint URL without credentials or query strings."
            return
        }
        do {
            config = try model.aiConfig.save(config)
            model.aiConfigRevision += 1
            Task { await model.refreshAIStatusNow() }
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func clearKey(for id: String) {
        do {
            try model.aiKeys.removeAPIKey(for: id)
            hasStoredKey = false
            apiKeyDraft = ""
            testResult = nil
            AIConnectionHealth.shared.clear(id: id)
            Task { await model.refreshAIStatusNow() }
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func saveAndTest(at index: Int) {
        saveError = nil
        testResult = nil
        let candidateBase = config.connections[index]
        guard AIConnection.validatedBaseURL(candidateBase.effectiveBaseURL) != nil else {
            saveError = "\(candidateBase.name) needs a valid HTTPS (or http://127.0.0.1) endpoint URL without credentials or query strings."
            return
        }
        let candidate: AIConnection = {
            var copy = candidateBase
            copy.enabled = true
            return copy
        }()
        let id = candidate.id
        let enteredKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyStore = model.aiKeys
        let geminiOAuth = candidate.kind == .gemini ? model.geminiOAuth : nil
        testing = true
        Task {
            // Test the unsaved candidate (including candidate API key and writer model) BEFORE persisting to Keychain or disk.
            let engine = HTTPBriefEngine(
                connection: candidate,
                apiKey: {
                    if !enteredKey.isEmpty { return enteredKey }
                    return try? keyStore.apiKey(for: id)
                },
                geminiOAuth: geminiOAuth
            )
            do {
                let outcome = try await engine.testConnection(useWriterModel: false, recordHealth: false)
                let scannerModel = candidate.scannerModel.trimmingCharacters(in: .whitespacesAndNewlines)
                let writerModel = candidate.writerModel.trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.kind.supportsWriting && !writerModel.isEmpty && writerModel != scannerModel {
                    _ = try await engine.testConnection(useWriterModel: true, recordHealth: false)
                }
                await MainActor.run {
                    if !enteredKey.isEmpty {
                        do {
                            try model.aiKeys.setAPIKey(enteredKey, for: id)
                            hasStoredKey = true
                            apiKeyDraft = ""
                        } catch {
                            testing = false
                            saveError = error.localizedDescription
                            return
                        }
                    }
                    if let currentIdx = config.connections.firstIndex(where: { $0.id == id }) {
                        config.connections[currentIdx].enabled = true
                    }
                    AIConnectionHealth.shared.recordSuccess(id: id, providerName: candidate.name, latencyMs: outcome.latencyMs)
                    persistConfig()
                    testing = false
                    testResult = .ok(latencyMs: outcome.latencyMs, model: candidate.scannerModel)
                }
            } catch {
                await MainActor.run {
                    testing = false
                    testResult = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func refreshGeminiOAuthStatus() {
        Task {
            let email = await model.googleGeminiAuth.primarySignedInEmail()
            await MainActor.run {
                geminiGoogleEmail = email
            }
        }
    }

    private func pickGeminiOAuthClientJSON(at index: Int) {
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
            saveError = nil
            testResult = nil
            signInWithGoogleForGemini(at: index)
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func signInWithGoogleForGemini(at index: Int) {
        saveError = nil
        testResult = nil
        geminiNeedsClientConfig = false
        geminiSigningIn = true
        geminiSignInPage = nil
        geminiAttemptID &+= 1
        let attempt = geminiAttemptID
        let auth = model.googleGeminiAuth
        geminiSignInTask?.cancel()
        geminiSignInTask = Task {
            do {
                let email = try await auth.signInSingleAccount { progress in
                    Task { @MainActor in
                        guard geminiAttemptID == attempt else { return }
                        switch progress {
                        case .openingBrowser(let url):
                            if GoogleAuth.isAllowedAuthorizationURL(url) {
                                geminiSignInPage = url
                                NSWorkspace.shared.open(url)
                            }
                        case .exchangingToken:
                            NSApp?.activate(ignoringOtherApps: true)
                        }
                    }
                }
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    geminiGoogleEmail = email
                    geminiSigningIn = false
                    geminiSignInPage = nil
                    geminiSignInTask = nil
                    NSApp?.activate(ignoringOtherApps: true)
                    config.connections[index].enabled = true
                    persistConfig()
                    saveAndTest(at: index)
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    geminiSigningIn = false
                    geminiSignInPage = nil
                    geminiSignInTask = nil
                }
            } catch GoogleAuthError.cancelled {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    geminiSigningIn = false
                    geminiSignInPage = nil
                    geminiSignInTask = nil
                }
            } catch GoogleAuthError.missingClientConfig {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    geminiSigningIn = false
                    geminiSignInPage = nil
                    geminiSignInTask = nil
                    geminiNeedsClientConfig = true
                    testResult = .failed(GoogleAuthError.missingClientConfig.localizedDescription)
                }
            } catch {
                await MainActor.run {
                    guard geminiAttemptID == attempt else { return }
                    geminiSigningIn = false
                    geminiSignInPage = nil
                    geminiSignInTask = nil
                    testResult = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func signOutOfGoogleGemini() {
        let auth = model.googleGeminiAuth
        let keyStore = model.aiKeys
        Task {
            try? await auth.signOutAll()
            let hasKey = !((try? keyStore.apiKey(for: AIProviderKind.gemini.rawValue)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            await MainActor.run {
                geminiGoogleEmail = nil
                testResult = nil
                AIConnectionHealth.shared.clear(id: AIProviderKind.gemini.rawValue)
                AIConnectionHealth.shared.clear(id: "cli:gemini")
                if !hasKey, let idx = config.connections.firstIndex(where: { $0.kind == .gemini }) {
                    config.connections[idx].enabled = false
                    if config.scanner == .connection(config.connections[idx].id) { config.scanner = .automatic }
                    if config.writer == .connection(config.connections[idx].id) { config.writer = .automatic }
                    persistConfig()
                } else {
                    Task { await model.refreshAIStatusNow() }
                }
            }
        }
    }
}
