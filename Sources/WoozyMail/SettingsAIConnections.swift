// Visual Settings card for connecting direct/local AI models (Gemini, OpenAI, Anthropic API, OpenRouter, Ollama, Custom/Antigravity proxy), splitting fast scanning vs reply writing, and toggling Smart Auto-Sort and Cross-Thread Context.
import SwiftUI
import WoozyMailCore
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

    private enum TestOutcome: Equatable {
        case ok(latencyMs: Int, model: String)
        case failed(String)
    }

    var body: some View {
        let enabledCount = config.enabledConnections().count
        SettingsCardSection(
            icon: "cpu",
            title: "Direct AI models, auto-sort & context",
            subtitle: "Connect a cheap fast model (like Gemini 2.5 Flash-Lite, GPT-4.1 nano, or local Ollama) to scan, label, and auto-sort every inbox — works across Mac and Windows."
        ) {
            SettingsBadgePill(
                enabledCount == 0 ? "Built-in" : (enabledCount == 1 ? "1 API ready" : "\(enabledCount) APIs ready"),
                icon: enabledCount > 0 ? "checkmark.circle.fill" : "sparkles",
                tone: enabledCount > 0 ? .green : .neutral
            )
        } content: {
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
        }
    }

    // MARK: - Role Routing

    private var roleRoutingSection: some View {
        let enabled = config.enabledConnections()
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.m) {
                rolePicker(
                    title: "Inbox scanner & auto-sort",
                    caption: "Cheapest fast model · runs once per new email",
                    selection: scannerSelection,
                    enabled: enabled
                )
                rolePicker(
                    title: "Reply & compose writer",
                    caption: "Smarter model · runs only when you draft",
                    selection: writerSelection,
                    enabled: enabled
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
                title: "Cross-thread context",
                subtitle: "Includes compact summaries of up to 4 recent past threads with the same person from local mail.db when drafting replies.",
                on: config.includeCrossThreadContext
            ) {
                withAnimation(Moves.snappy(reduce: reduceMotion)) {
                    config.includeCrossThreadContext.toggle()
                    persistConfig()
                }
            }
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
                        .foregroundStyle(conn.enabled ? ink.accentGlyph : ink.secondary)
                        .accessibilityHidden(true)
                    Text(conn.name)
                        .type(.small, .semibold)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if conn.enabled {
                        Circle()
                            .fill(ink.green)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("Enabled")
                    }
                }

                Text(conn.kind.tagline)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(conn.kind.privacyBadge)
                        .type(.tiny, .medium)
                        .foregroundStyle(ink.secondary)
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
            writerModelSection(at: index, conn: conn)
            if conn.kind == .ollama || conn.kind == .customOpenAI || conn.kind == .openRouter || !conn.baseURL.isEmpty {
                endpointSection(at: index, conn: conn)
            }
            apiKeySection(conn: conn)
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
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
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
        do {
            config = try model.aiConfig.save(config)
            model.aiConfigRevision += 1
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
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func saveAndTest(at index: Int) {
        saveError = nil
        testResult = nil
        let id = config.connections[index].id
        let enteredKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !enteredKey.isEmpty {
            do {
                try model.aiKeys.setAPIKey(enteredKey, for: id)
                hasStoredKey = true
                apiKeyDraft = ""
            } catch {
                saveError = error.localizedDescription
                return
            }
        }
        config.connections[index].enabled = true
        persistConfig()

        let conn = config.connections[index]
        let keyStore = model.aiKeys
        testing = true
        Task {
            let engine = HTTPBriefEngine(connection: conn, apiKey: { try? keyStore.apiKey(for: conn.id) })
            do {
                let outcome = try await engine.testConnection(useWriterModel: false)
                await MainActor.run {
                    testing = false
                    testResult = .ok(latencyMs: outcome.latencyMs, model: conn.scannerModel)
                }
            } catch {
                await MainActor.run {
                    testing = false
                    testResult = .failed(error.localizedDescription)
                }
            }
        }
    }
}
