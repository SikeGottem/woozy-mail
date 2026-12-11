// JSON-RPC handlers for v0.14.3 native Google OAuth, multi-provider AI connections, two-role routing, AI health alerts, CLI subscriptions, smart auto-sort briefing, tone-aware drafting/rewriting, FTUE state, snippets, calendar sets, and unified service.state.
import Foundation
import WoozyMailCalendar
import WoozyMailClaude
import WoozyMailCore
import WoozyMailGmail
import WoozyMailLocal
import WoozyMailService

extension BridgeServer {
    // MARK: - Native Google OAuth Handlers (accounts.gmail.*)

    func handleAccountsGmailStartOAuth(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let loginHint = params["loginHint"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = params["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorIndex = params["colorIndex"]?.intValue

        if config.isDemo {
            let sid = "goauth-\(UUID().uuidString.prefix(12).lowercased())"
            let email: String
            if let loginHint, let valid = GmailSignIn.validAddress(loginHint) {
                email = valid.lowercased()
            } else {
                email = "demo-google@woozy.example"
            }
            let demoAuthURL = "https://accounts.google.com/o/oauth2/v2/auth?client_id=demo.apps.googleusercontent.com&redirect_uri=http%3A%2F%2F127.0.0.1%3A49152%2Fcallback&response_type=code&scope=gmail.modify+calendar+userinfo.email&state=\(sid)"
            let session = GoogleOAuthBridgeSession(id: sid, purpose: "gmail", label: label, colorIndex: colorIndex)
            session.setAuthUrl(demoAuthURL)
            session.transition(.completed(email: email))
            googleOAuthSessions[sid] = session
            emitNotification(
                method: "accounts.gmailOAuthProgress",
                params: .object([
                    "seq": .int(nextSeq()),
                    "sessionId": .string(sid),
                    "purpose": "gmail",
                    "stage": "openingBrowser",
                    "authUrl": .string(demoAuthURL),
                ])
            )
            return .object([
                "sessionId": .string(sid),
                "status": "waitingBrowser",
                "authUrl": .string(demoAuthURL),
                "clientConfigured": .bool(true),
                "error": .null,
            ])
        }

        let auth = liveGoogleAuth()
        guard await auth.hasClientConfig() else {
            return .object([
                "sessionId": .null,
                "status": "needsClientConfig",
                "authUrl": .null,
                "clientConfigured": .bool(false),
                "hasUserOverride": .bool(GoogleOAuthConfig.hasUserOverride(home: config.homeDir)),
                "error": .string(GoogleAuthError.missingClientConfig.localizedDescription),
            ])
        }

        let sid = "goauth-\(UUID().uuidString.prefix(12).lowercased())"
        let session = GoogleOAuthBridgeSession(id: sid, purpose: "gmail", label: label, colorIndex: colorIndex)
        googleOAuthSessions[sid] = session
        let home = config.homeDir
        let hint = (loginHint?.isEmpty == false) ? loginHint : nil
        let weakServer = WeakBridgeServer(self)

        let task = Task {
            do {
                let email = try await auth.signIn(loginHint: hint) { progress in
                    switch progress {
                    case .openingBrowser(let url):
                        // SECURITY INVARIANT: Only verified https://accounts.google.com URLs ever leave the bridge.
                        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "accounts.google.com" else {
                            return
                        }
                        let urlStr = url.absoluteString
                        session.setAuthUrl(urlStr)
                        Task {
                            guard let server = weakServer.get() else { return }
                            await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gmail", stage: "openingBrowser", authUrl: urlStr, email: nil, error: nil)
                        }
                    case .exchangingToken:
                        session.transition(.exchangingToken)
                        Task {
                            guard let server = weakServer.get() else { return }
                            await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gmail", stage: "exchangingToken", authUrl: nil, email: nil, error: nil)
                        }
                    }
                }
                try GmailAccounts.addNative(email, home: home)
                if let server = weakServer.get() {
                    try? await server.applyCompletedNativeGmail(email: email, label: label, colorIndex: colorIndex)
                    session.transition(.completed(email: email))
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gmail", stage: "completed", authUrl: nil, email: email, error: nil)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                } else {
                    session.transition(.completed(email: email))
                }
            } catch let err as GoogleAuthError {
                let msg = BridgeScrub.message(err.localizedDescription)
                switch err {
                case .missingClientConfig: session.transition(.needsClientConfig)
                case .declined: session.transition(.declined)
                case .cancelled: session.transition(.cancelled)
                case .timedOut: session.transition(.timedOut)
                default: session.transition(.failed(msg))
                }
                if let server = weakServer.get() {
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gmail", stage: session.state.wireName, authUrl: nil, email: nil, error: msg)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                }
            } catch is CancellationError {
                session.transition(.cancelled)
                if let server = weakServer.get() {
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gmail", stage: "cancelled", authUrl: nil, email: nil, error: nil)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                }
            } catch {
                let msg = BridgeScrub.message(error.localizedDescription)
                session.transition(.failed(msg))
                if let server = weakServer.get() {
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gmail", stage: "failed", authUrl: nil, email: nil, error: msg)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                }
            }
        }
        session.attach(task: task)

        let authUrl = await session.waitForAuthUrl(timeoutSeconds: 2.0)
        let stateNow = session.state
        let returnedSessionID: String?
        if stateNow.isTerminal {
            googleOAuthSessions.removeValue(forKey: sid)
            returnedSessionID = nil
        } else {
            returnedSessionID = sid
        }
        let errMsg: String? = {
            if case .failed(let m) = stateNow { return m }
            if case .needsClientConfig = stateNow { return GoogleAuthError.missingClientConfig.localizedDescription }
            if case .declined = stateNow { return GoogleAuthError.declined.localizedDescription }
            if case .timedOut = stateNow { return GoogleAuthError.timedOut(minutes: 5).localizedDescription }
            return nil
        }()
        return .object([
            "sessionId": .optString(returnedSessionID),
            "status": .string(stateNow.wireName),
            "authUrl": .optString(authUrl),
            "clientConfigured": .bool(stateNow.wireName != "needsClientConfig"),
            "hasUserOverride": .bool(GoogleOAuthConfig.hasUserOverride(home: config.homeDir)),
            "error": .optString(errMsg),
        ])
    }

    func handleAccountsGmailOAuthStatus(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let sessionID = params["sessionId"]?.stringValue
        let cancel = params["cancel"]?.boolValue ?? false

        let clientConfigured: Bool
        let nativeEmails: [String]
        let gogInstalled: Bool
        if config.isDemo {
            clientConfigured = true
            nativeEmails = Array(demoNativeGoogleEmails).sorted()
            gogInstalled = true
        } else {
            let auth = liveGoogleAuth()
            clientConfigured = await auth.hasClientConfig()
            let keychainEmails = await auth.signedInEmails()
            let configEmails = GmailAccounts.nativeAccounts(home: config.homeDir).map(\.id)
            nativeEmails = Array(Set(keychainEmails + configEmails)).sorted()
            gogInstalled = Tool.find("gog") != nil
        }

        let hasUserOverride = !config.isDemo && GoogleOAuthConfig.hasUserOverride(home: config.homeDir)
        if let sessionID {
            guard let session = googleOAuthSessions[sessionID], session.purpose == "gmail" else {
                throw BridgeRPCError.notFound("Google OAuth session '\(sessionID)' was not found.")
            }
            if cancel {
                session.cancel()
                googleOAuthSessions.removeValue(forKey: sessionID)
                return .object([
                    "sessionId": .string(sessionID),
                    "status": "cancelled",
                    "authUrl": .null,
                    "email": .null,
                    "account": .null,
                    "error": .null,
                    "clientConfigured": .bool(clientConfigured),
                    "hasUserOverride": .bool(hasUserOverride),
                    "nativeEmails": .array(nativeEmails.map(AnyCodable.string)),
                    "gogInstalled": .bool(gogInstalled),
                ])
            }
            let state = session.state
            switch state {
            case .completed(let email):
                googleOAuthSessions.removeValue(forKey: sessionID)
                var accountObj: AnyCodable = .null
                var updatedNative = nativeEmails
                if let demo = demoMailService {
                    let acct = MailAccount(
                        email: email,
                        kind: .gmail,
                        label: (session.label?.isEmpty == false ? session.label! : "Gmail"),
                        colorIndex: session.colorIndex ?? 3
                    )
                    demo.addAccount(acct)
                    demoNativeGoogleEmails.insert(email.lowercased())
                    updatedNative = Array(demoNativeGoogleEmails).sorted()
                    syncDemoSnapshotIfNeeded()
                    await emitMailUpdatedNow(reason: "accounts")
                    emitStatusChanged()
                    accountObj = BridgeWire.account(acct)
                } else {
                    let listed = await listLiveAccounts(whenGogFails: await mailService?.accounts() ?? [])
                    if let found = listed.first(where: { $0.account.id == email.lowercased() }) {
                        accountObj = BridgeWire.account(found.account)
                    } else {
                        let acct = MailAccount(email: email, kind: .gmail, label: session.label ?? "Gmail", colorIndex: session.colorIndex ?? 0)
                        accountObj = BridgeWire.account(acct)
                    }
                    if !updatedNative.contains(email.lowercased()) {
                        updatedNative.append(email.lowercased())
                        updatedNative.sort()
                    }
                }
                return .object([
                    "sessionId": .string(sessionID),
                    "status": "completed",
                    "authUrl": .optString(session.authUrl),
                    "email": .string(email),
                    "account": accountObj,
                    "error": .null,
                    "clientConfigured": .bool(clientConfigured),
                    "hasUserOverride": .bool(hasUserOverride),
                    "nativeEmails": .array(updatedNative.map(AnyCodable.string)),
                    "gogInstalled": .bool(gogInstalled),
                ])
            case .failed(let msg):
                googleOAuthSessions.removeValue(forKey: sessionID)
                return .object([
                    "sessionId": .string(sessionID),
                    "status": "failed",
                    "authUrl": .optString(session.authUrl),
                    "email": .null,
                    "account": .null,
                    "error": .string(msg),
                    "clientConfigured": .bool(clientConfigured),
                    "hasUserOverride": .bool(hasUserOverride),
                    "nativeEmails": .array(nativeEmails.map(AnyCodable.string)),
                    "gogInstalled": .bool(gogInstalled),
                ])
            case .declined, .cancelled, .timedOut, .needsClientConfig:
                googleOAuthSessions.removeValue(forKey: sessionID)
                let errorText: String? = switch state {
                case .declined: GoogleAuthError.declined.localizedDescription
                case .timedOut: GoogleAuthError.timedOut(minutes: 5).localizedDescription
                case .needsClientConfig: GoogleAuthError.missingClientConfig.localizedDescription
                default: nil
                }
                return .object([
                    "sessionId": .string(sessionID),
                    "status": .string(state.wireName),
                    "authUrl": .optString(session.authUrl),
                    "email": .null,
                    "account": .null,
                    "error": .optString(errorText),
                    "clientConfigured": .bool(clientConfigured),
                    "hasUserOverride": .bool(hasUserOverride),
                    "nativeEmails": .array(nativeEmails.map(AnyCodable.string)),
                    "gogInstalled": .bool(gogInstalled),
                ])
            case .pending, .waitingBrowser, .exchangingToken:
                return .object([
                    "sessionId": .string(sessionID),
                    "status": .string(state.wireName),
                    "authUrl": .optString(session.authUrl),
                    "email": .null,
                    "account": .null,
                    "error": .null,
                    "clientConfigured": .bool(clientConfigured),
                    "hasUserOverride": .bool(hasUserOverride),
                    "nativeEmails": .array(nativeEmails.map(AnyCodable.string)),
                    "gogInstalled": .bool(gogInstalled),
                ])
            }
        }

        let active = googleOAuthSessions.values.first { $0.purpose == "gmail" && !$0.state.isTerminal }
        return .object([
            "sessionId": .optString(active?.id),
            "status": .string(active?.state.wireName ?? "idle"),
            "authUrl": .optString(active?.authUrl),
            "email": .null,
            "account": .null,
            "error": .null,
            "clientConfigured": .bool(clientConfigured),
            "hasUserOverride": .bool(!config.isDemo && GoogleOAuthConfig.hasUserOverride(home: config.homeDir)),
            "nativeEmails": .array(nativeEmails.map(AnyCodable.string)),
            "gogInstalled": .bool(gogInstalled),
        ])
    }

    func handleAccountsGmailSignOut(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawEmail = (params["email"]?.stringValue ?? params["accountId"]?.stringValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let email = rawEmail, !email.isEmpty else {
            throw BridgeRPCError.invalidParams("Missing or invalid string parameter 'email'.")
        }
        let key = email.lowercased()
        guard !inFlightSendAccounts.contains(key) else {
            throw BridgeRPCError(
                code: RPCErrorCode.accountBusySending,
                errorType: "ACCOUNT_BUSY_SENDING",
                message: "Cannot sign out of this account while an email from it is currently sending."
            )
        }

        if let demo = demoMailService {
            let wasNative = demoNativeGoogleEmails.remove(key) != nil
            let removed = demo.removeAccount(id: key)
            guard wasNative || removed != nil else {
                throw BridgeRPCError.notFound("Google account '\(email)' is not signed in.")
            }
            syncDemoSnapshotIfNeeded()
            await emitMailUpdatedNow(reason: "accounts")
            emitStatusChanged()
            return .object([
                "signedOut": .bool(true),
                "email": .string(email),
                "accountId": .string(key),
                "stillInGog": .bool(false),
                "manualRevokeCommand": .null,
            ])
        }

        let auth = liveGoogleAuth()
        try await auth.signOut(key)
        try? GmailAccounts.removeNative(key, home: config.homeDir)
        // Check if legacy gog still lists this Gmail account; if so, hide it and return optional revoke command.
        let remaining = await GmailAccounts.list(home: config.homeDir) ?? []
        let stillInGog = remaining.contains { $0.id == key }
        if stillInGog {
            try? settings.setGmailMeta(email, hidden: true)
        }
        await reloadLiveAccounts(forgetting: [key])
        return .object([
            "signedOut": .bool(true),
            "email": .string(email),
            "accountId": .string(key),
            "stillInGog": .bool(stillInGog),
            "manualRevokeCommand": .optString(stillInGog ? "gog auth remove '\(email)'" : nil),
        ])
    }

    func handleAccountsGmailListNative() async -> AnyCodable {
        if let demo = demoMailService {
            let listed = demo.listedAccounts()
                .filter { $0.account.kind == .gmail && !$0.hidden && demoNativeGoogleEmails.contains($0.account.id) }
                .map(\.account)
            return .object([
                "clientConfigured": .bool(true),
                "signedInEmails": .array(Array(demoNativeGoogleEmails).sorted().map(AnyCodable.string)),
                "accounts": .array(listed.map(BridgeWire.account)),
            ])
        }
        let auth = liveGoogleAuth()
        let configured = await auth.hasClientConfig()
        let keychainEmails = await auth.signedInEmails()
        let native = GmailAccounts.nativeAccounts(home: config.homeDir)
        let overrides = settings.gmailOverrides()
        var mergedAccounts: [MailAccount] = []
        var seen = Set<String>()
        for acct in native {
            var copy = acct
            if let ov = overrides[acct.id] {
                if let label = ov.label { copy.label = label }
                if let color = ov.colorIndex { copy.colorIndex = color }
            }
            if seen.insert(copy.id).inserted { mergedAccounts.append(copy) }
        }
        for email in keychainEmails where seen.insert(email.lowercased()).inserted {
            let ov = overrides[email.lowercased()]
            mergedAccounts.append(MailAccount(
                email: email,
                kind: .gmail,
                label: ov?.label ?? (mergedAccounts.isEmpty ? "Personal" : "Gmail \(mergedAccounts.count + 1)"),
                colorIndex: ov?.colorIndex ?? mergedAccounts.count
            ))
        }
        let allSignedIn = Array(Set(keychainEmails + mergedAccounts.map(\.id))).sorted()
        return .object([
            "clientConfigured": .bool(configured),
            "signedInEmails": .array(allSignedIn.map(AnyCodable.string)),
            "accounts": .array(mergedAccounts.map(BridgeWire.account)),
        ])
    }

    func handleAccountsGmailSignIn(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let mode = params["mode"]?.stringValue?.lowercased()
        let email = params["email"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Explicit legacy gog mode -> delegate cleanly to accounts.addGmail.
        if mode == "gog" {
            return try await handleAccountsAddGmail(params)
        }

        // Default: native Google OAuth ("Continue with Google") when configured or in --demo.
        let useNative: Bool
        if mode == "oauth" || config.isDemo {
            useNative = true
        } else {
            useNative = await liveGoogleAuth().hasClientConfig()
        }

        if useNative {
            var forwarded = params
            if forwarded["loginHint"] == nil, let email, !email.isEmpty {
                forwarded["loginHint"] = .string(email)
            }
            let started = try await handleAccountsGmailStartOAuth(forwarded)
            // If caller asked for blocking sign-in in demo mode, complete immediately and return account too.
            if config.isDemo, params["wait"]?.boolValue == true,
               let sid = started["sessionId"]?.stringValue {
                return try await handleAccountsGmailOAuthStatus(["sessionId": .string(sid)])
            }
            return started
        }

        // Fallback to legacy gog if an email was supplied and native OAuth client is not configured.
        if let email, !email.isEmpty {
            return try await handleAccountsAddGmail(params)
        }
        return try await handleAccountsGmailStartOAuth(params)
    }

    func handleAccountsGmailImportOAuthClient(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        if params["reset"]?.boolValue == true {
            if !config.isDemo {
                try GoogleOAuthConfig.removeOverride(home: config.homeDir)
            }
            let configured = config.isDemo ? true : await liveGoogleAuth().hasClientConfig()
            return .object([
                "reset": .bool(true),
                "imported": .bool(false),
                "clientConfigured": .bool(configured),
                "hasUserOverride": .bool(false),
            ])
        }

        let rawData: Data
        if let path = params["path"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            do {
                rawData = try Data(contentsOf: url)
            } catch {
                throw BridgeRPCError.invalidParams("Could not read Google OAuth JSON file: \(BridgeScrub.message(error.localizedDescription))")
            }
        } else if let jsonText = params["json"]?.stringValue, !jsonText.isEmpty {
            rawData = Data(jsonText.utf8)
        } else {
            throw BridgeRPCError.invalidParams("Provide either 'path' or 'json' containing a Google Desktop OAuth client.")
        }

        let client: GoogleOAuthClient
        do {
            client = try GoogleOAuthConfig.parseStrict(rawData)
        } catch {
            throw BridgeRPCError.invalidParams(BridgeScrub.message(error.localizedDescription))
        }
        if !config.isDemo {
            try GoogleOAuthConfig.save(client, home: config.homeDir)
        }
        return .object([
            "imported": .bool(true),
            "clientId": .string(client.clientID),
            "clientConfigured": .bool(true),
            "hasUserOverride": .bool(!config.isDemo),
        ])
    }

    func scheduleTerminalOAuthSessionCleanup(sessionId: String, delaySeconds: TimeInterval = 30) {
        let weakServer = WeakBridgeServer(self)
        Task {
            try? await Task.sleep(nanoseconds: UInt64(max(1, delaySeconds) * 1_000_000_000))
            await weakServer.get()?.evictTerminalOAuthSession(sessionId: sessionId)
        }
    }

    func evictTerminalOAuthSession(sessionId: String) {
        if let session = googleOAuthSessions[sessionId], session.state.isTerminal {
            googleOAuthSessions.removeValue(forKey: sessionId)
        }
    }

    func emitGoogleOAuthProgress(
        sessionId: String,
        purpose: String,
        stage: String,
        authUrl: String?,
        email: String?,
        error: String?
    ) {
        let method = purpose == "gemini" ? "ai.geminiOAuthProgress" : "accounts.gmailOAuthProgress"
        emitNotification(
            method: method,
            params: .object([
                "seq": .int(nextSeq()),
                "sessionId": .string(sessionId),
                "purpose": .string(purpose),
                "stage": .string(stage),
                "authUrl": .optString(authUrl),
                "email": .optString(email),
                "error": .optString(error),
            ])
        )
    }

    // MARK: - Multi-Provider AI Connections, Presets, Routing, Health & Subscriptions (ai.*)

    private func serializeConnection(_ conn: AIConnection, in cfg: AIRoutingConfig, healthStates: [String: AIProviderHealthState], geminiEmail: String?) -> AnyCodable {
        let hasKey = ((try? aiKeys.apiKey(for: conn.id)) ?? nil)?.isEmpty == false
        let health = healthStates[conn.id.lowercased()]
        let isScanner = cfg.scanner == .connection(conn.id)
        let isWriter = cfg.writer == .connection(conn.id)
        return .object([
            "id": .string(conn.id),
            "kind": .string(conn.kind.rawValue),
            "name": .string(conn.name),
            "tagline": .string(conn.kind.tagline),
            "costBadge": .string(conn.kind.costBadge),
            "privacyBadge": .string(conn.kind.privacyBadge),
            "symbolName": .string(conn.kind.symbolName),
            "supportsWriting": .bool(conn.kind.supportsWriting),
            "requiresApiKey": .bool(conn.kind.requiresAPIKey),
            "isLocalLoopbackDefault": .bool(conn.kind.isLocalLoopbackDefault),
            "baseUrl": .string(conn.baseURL),
            "defaultBaseUrl": .string(conn.kind.defaultBaseURL),
            "effectiveBaseUrl": .string(conn.effectiveBaseURL),
            "scannerModel": .string(conn.scannerModel),
            "writerModel": .string(conn.writerModel),
            "enabled": .bool(conn.enabled),
            "hasApiKey": .bool(hasKey),
            "googleOAuthEmail": conn.kind == .gemini ? .optString(geminiEmail) : .null,
            "isScanner": .bool(isScanner),
            "isWriter": .bool(isWriter),
            "health": Self.serializeHealthState(health),
            "suggestedModels": .array(conn.kind.suggestedModels.map { item in
                .object([
                    "id": .string(item.id),
                    "label": .string(item.label),
                    "hint": .string(item.hint),
                ])
            }),
        ])
    }

    static func serializeHealthState(_ state: AIProviderHealthState?) -> AnyCodable {
        switch state {
        case .healthy(let ms, let at):
            return .object([
                "state": "healthy",
                "latencyMs": .optInt(ms),
                "message": .null,
                "updatedAt": .string(BridgeDates.format(at)),
            ])
        case .broken(let msg, let at):
            return .object([
                "state": "broken",
                "latencyMs": .null,
                "message": .string(BridgeScrub.message(msg)),
                "updatedAt": .string(BridgeDates.format(at)),
            ])
        case nil:
            return .object([
                "state": "unknown",
                "latencyMs": .null,
                "message": .null,
                "updatedAt": .null,
            ])
        }
    }

    static func serializeHealthAlert(_ alert: AIHealthAlert?) -> AnyCodable {
        guard let alert else { return .null }
        return .object([
            "id": .optString(alert.connectionID),
            "providerName": .string(alert.providerName),
            "detail": .string(BridgeScrub.message(alert.detail)),
            "fellBackToOnDevice": .bool(alert.fellBackToOnDevice),
            "summary": .string(BridgeScrub.message(alert.summary)),
            "timestamp": .string(BridgeDates.format(alert.timestamp)),
        ])
    }

    static func serializeRoleTarget(_ target: AIRoleTarget) -> AnyCodable {
        switch target {
        case .automatic:
            return .object(["kind": "automatic", "connectionId": .null])
        case .connection(let id):
            return .object(["kind": "connection", "connectionId": .string(id)])
        }
    }

    func handleAIConnectionsList() async -> AnyCodable {
        let cfg = aiConfig.current
        let healthStates = aiHealth.allStates
        let geminiEmail = await currentGeminiOAuthEmail()
        let geminiClientConfigured = config.isDemo ? true : await liveGoogleGeminiAuth().hasClientConfig()
        return .object([
            "connections": .array(cfg.connections.map { serializeConnection($0, in: cfg, healthStates: healthStates, geminiEmail: geminiEmail) }),
            "routing": buildAIRoutingPayload(),
            "geminiOAuth": .object([
                "signedIn": .bool(geminiEmail != nil),
                "email": .optString(geminiEmail),
                "clientConfigured": .bool(geminiClientConfigured),
            ]),
        ])
    }

    func handleAIConnectionsPresets() -> AnyCodable {
        var providerPresets: [AnyCodable] = AIProviderKind.allCases.map { kind in
            let recommendedRole: String = switch kind {
            case .jev: "scanner"
            case .groq, .gemini, .ollama: "both"
            case .anthropic: "writer"
            default: "both"
            }
            let authMode: String = switch kind {
            case .gemini: "googleOAuthOrApiKey"
            case .ollama, .customOpenAI: "optionalApiKey"
            default: "apiKey"
            }
            return .object([
                "id": .string(kind.rawValue),
                "kind": .string(kind.rawValue),
                "name": .string(kind.displayName),
                "tagline": .string(kind.tagline),
                "costBadge": .string(kind.costBadge),
                "privacyBadge": .string(kind.privacyBadge),
                "symbolName": .string(kind.symbolName),
                "supportsWriting": .bool(kind.supportsWriting),
                "requiresApiKey": .bool(kind.requiresAPIKey),
                "authMode": .string(authMode),
                "recommendedRole": .string(recommendedRole),
                "isLocal": .bool(kind.isLocalLoopbackDefault),
                "defaultBaseUrl": .string(kind.defaultBaseURL),
                "defaultScannerModel": .string(kind.defaultScannerModel),
                "defaultWriterModel": .string(kind.defaultWriterModel),
                "suggestedModels": .array(kind.suggestedModels.map { item in
                    .object([
                        "id": .string(item.id),
                        "label": .string(item.label),
                        "hint": .string(item.hint),
                    ])
                }),
            ])
        }

        // First-class LM Studio local preset (OpenAI-compatible loopback on port 1234).
        providerPresets.append(.object([
            "id": "lm-studio",
            "kind": "customOpenAI",
            "name": "LM Studio (Local)",
            "tagline": "100% private local OpenAI-compatible server · $0 forever",
            "costBadge": "$0 Local",
            "privacyBadge": "Localhost",
            "symbolName": "desktopcomputer",
            "supportsWriting": .bool(true),
            "requiresApiKey": .bool(false),
            "authMode": "optionalApiKey",
            "recommendedRole": "both",
            "isLocal": .bool(true),
            "defaultBaseUrl": "http://127.0.0.1:1234/v1",
            "defaultScannerModel": "local-model",
            "defaultWriterModel": "local-model",
            "suggestedModels": .array([
                .object(["id": "local-model", "label": "Active LM Studio model", "hint": "$0 local server"]),
                .object(["id": "qwen2.5-7b-instruct", "label": "Qwen 2.5 7B", "hint": "Fast local writer"]),
            ]),
        ]))

        let subscriptionPresets: [AnyCodable] = AISubscriptionProvider.allCases.map { sub in
            .object([
                "provider": .string(sub.rawValue),
                "displayName": .string(sub.displayName),
                "subscriptionLabel": .string(sub.subscriptionLabel),
                "modelTierSummary": .string(sub.modelTierSummary),
                "cliName": .string(sub.cliName),
                "signInCommand": .string(sub.signInCommand),
                "installCommand": .string(Self.platformInstallCommand(for: sub)),
                "supportsGoogleOAuth": .bool(sub == .gemini),
            ])
        }

        return .object([
            "presets": .array(providerPresets),
            "subscriptions": .array(subscriptionPresets),
        ])
    }

    func handleAIConnectionsSave(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawKind = params["kind"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawID = params["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedKind: AIProviderKind
        let defaultID: String
        let defaultName: String?
        let defaultBaseURL: String?

        if rawKind.lowercased() == "lmstudio" || rawKind.lowercased() == "lm-studio" || rawID?.lowercased() == "lm-studio" {
            resolvedKind = .customOpenAI
            defaultID = "lm-studio"
            defaultName = "LM Studio (Local)"
            defaultBaseURL = "http://127.0.0.1:1234/v1"
        } else if let parsedKind = AIProviderKind(rawValue: rawKind) {
            resolvedKind = parsedKind
            defaultID = parsedKind.rawValue
            defaultName = nil
            defaultBaseURL = nil
        } else if let id = rawID, let existing = aiConfig.current.connection(id: id) {
            resolvedKind = existing.kind
            defaultID = existing.id
            defaultName = existing.name
            defaultBaseURL = existing.baseURL
        } else {
            throw BridgeRPCError.invalidParams("Unknown AI provider kind '\(rawKind)'.")
        }

        let id = (rawID?.isEmpty == false) ? rawID! : defaultID
        guard id.count <= 64, !id.contains(" ") else {
            throw BridgeRPCError.invalidParams("Connection 'id' must be a compact identifier without spaces.")
        }

        var cfg = aiConfig.current
        let existing = cfg.connection(id: id)
        let name = params["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = params["baseUrl"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? existing?.baseURL
            ?? defaultBaseURL
            ?? ""
        let scannerModel = params["scannerModel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? existing?.scannerModel
            ?? resolvedKind.defaultScannerModel
        let writerModel = params["writerModel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? existing?.writerModel
            ?? resolvedKind.defaultWriterModel
        let enabled = params["enabled"]?.boolValue ?? existing?.enabled ?? true

        let updated = AIConnection(
            id: id,
            kind: resolvedKind,
            name: (name?.isEmpty == false ? name! : (existing?.name ?? defaultName ?? resolvedKind.displayName)),
            baseURL: baseURL,
            scannerModel: scannerModel.isEmpty ? resolvedKind.defaultScannerModel : scannerModel,
            writerModel: writerModel.isEmpty ? resolvedKind.defaultWriterModel : writerModel,
            enabled: enabled
        )

        // SECURITY INVARIANT: Only HTTPS endpoints (or loopback HTTP) without credentials, query, fragment, or wildcard hosts are allowed.
        guard AIConnection.validatedBaseURL(updated.effectiveBaseURL) != nil else {
            throw BridgeRPCError.safetyViolation("AI endpoints must use HTTPS (or http://localhost/127.0.0.1/::1) without embedded credentials, query strings, fragments, or wildcard bind addresses.")
        }

        // Store or clear API key ONLY in OS vault (macOS Keychain / Windows Credential Manager).
        if params["clearApiKey"]?.boolValue == true {
            try aiKeys.removeAPIKey(for: id)
        } else if let rawKey = params["apiKey"]?.stringValue {
            let trimmedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                try aiKeys.setAPIKey(trimmedKey, for: id)
            }
        }

        if let idx = cfg.connections.firstIndex(where: { $0.id == id }) {
            cfg.connections[idx] = updated
        } else {
            cfg.connections.append(updated)
        }
        if !updated.enabled {
            if cfg.scanner == .connection(id) { cfg.scanner = .automatic }
            if cfg.writer == .connection(id) { cfg.writer = .automatic }
        }

        let saved = try aiConfig.save(cfg)
        // Clear broken health state when disabling or updating a broken connection, while preserving a freshly verified
        // healthy latency badge (e.g. immediately following Save & Test).
        if !updated.enabled || aiHealth.state(for: id)?.isBroken == true {
            aiHealth.clear(id: id)
        }
        try? settings.syncFromAIRouting(
            scanner: Self.roleString(saved.scanner),
            writer: Self.roleString(saved.writer),
            smartAutoSort: saved.smartAutoSort,
            includeCrossThreadContext: saved.includeCrossThreadContext
        )

        let geminiEmail = await currentGeminiOAuthEmail()
        let savedConn = saved.connection(id: id) ?? updated
        emitAIConfigChanged()
        await refreshLiveEngineStatusAndEmit()
        return .object([
            "saved": .bool(true),
            "connection": serializeConnection(savedConn, in: saved, healthStates: aiHealth.allStates, geminiEmail: geminiEmail),
            "routing": buildAIRoutingPayload(),
        ])
    }

    func handleAIConnectionsDelete(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let id = try RPCParams.requiredString("id", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw BridgeRPCError.invalidParams("Connection 'id' cannot be empty.") }
        let isBuiltInSlot = AIProviderKind(rawValue: id) != nil
        let clearKey = !isBuiltInSlot || (params["clearApiKey"]?.boolValue ?? true)

        var cfg = aiConfig.current
        guard cfg.connections.contains(where: { $0.id == id }) else {
            throw BridgeRPCError.notFound("AI connection '\(id)' was not found.")
        }

        if clearKey {
            try aiKeys.removeAPIKey(for: id)
        }
        aiHealth.clear(id: id)
        if cfg.scanner == .connection(id) { cfg.scanner = .automatic }
        if cfg.writer == .connection(id) { cfg.writer = .automatic }

        if isBuiltInSlot, let kind = AIProviderKind(rawValue: id) {
            if let idx = cfg.connections.firstIndex(where: { $0.id == id }) {
                cfg.connections[idx] = AIConnection(kind: kind, enabled: false)
            }
        } else {
            cfg.connections.removeAll { $0.id == id }
        }

        let saved = try aiConfig.save(cfg)
        try? settings.syncFromAIRouting(
            scanner: Self.roleString(saved.scanner),
            writer: Self.roleString(saved.writer)
        )
        emitAIConfigChanged()
        await refreshLiveEngineStatusAndEmit()
        return .object([
            "deleted": .bool(true),
            "id": .string(id),
            "resetToDefaultSlot": .bool(isBuiltInSlot),
            "routing": buildAIRoutingPayload(),
        ])
    }

    func handleAIConnectionsTest(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let id = try RPCParams.requiredString("id", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        let useWriterModel = params["useWriterModel"]?.boolValue ?? false

        let savedExisting = aiConfig.current.connection(id: id)
        let baseConn: AIConnection
        if let existing = savedExisting {
            baseConn = existing
        } else if let kindStr = params["kind"]?.stringValue, let kind = AIProviderKind(rawValue: kindStr) {
            baseConn = AIConnection(id: id, kind: kind, enabled: true)
        } else if id.lowercased() == "lm-studio" {
            baseConn = AIConnection(id: "lm-studio", kind: .customOpenAI, name: "LM Studio (Local)", baseURL: "http://127.0.0.1:1234/v1", scannerModel: "local-model", writerModel: "local-model", enabled: true)
        } else {
            throw BridgeRPCError.notFound("AI connection '\(id)' was not found.")
        }

        var testConn = baseConn
        testConn.enabled = true
        if let baseUrl = params["baseUrl"]?.stringValue { testConn.baseURL = baseUrl }
        if let sm = params["scannerModel"]?.stringValue, !sm.isEmpty { testConn.scannerModel = sm }
        if let wm = params["writerModel"]?.stringValue, !wm.isEmpty { testConn.writerModel = wm }
        guard AIConnection.validatedBaseURL(testConn.effectiveBaseURL) != nil else {
            throw BridgeRPCError.safetyViolation("AI endpoints must use HTTPS (or http://localhost/127.0.0.1/::1) without embedded credentials, query strings, fragments, or wildcard bind addresses.")
        }

        let activeModel = useWriterModel ? testConn.writerModel : testConn.scannerModel
        let overrideKey = params["apiKey"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Speculative tests of disabled/unsaved drafts shouldn't pollute global health banners unless explicitly requested.
        let shouldRecordHealth = params["recordHealth"]?.boolValue ?? (savedExisting?.enabled == true)

        if config.isDemo {
            // Allow deterministic failure simulation for E2E health alert testing.
            if overrideKey == "invalid" || testConn.effectiveBaseURL.lowercased().contains("fail") {
                let errText = "Authentication failed (HTTP 401): invalid API key."
                if shouldRecordHealth {
                    aiHealth.recordFailure(id: testConn.id, providerName: testConn.name, message: errText, fellBackToOnDevice: true)
                    emitAIHealthChanged()
                }
                return .object([
                    "ok": .bool(false),
                    "id": .string(testConn.id),
                    "model": .string(activeModel),
                    "latencyMs": .null,
                    "reply": .null,
                    "error": .string(errText),
                    "health": Self.serializeHealthState(aiHealth.state(for: testConn.id)),
                ])
            }
            let latencyMs: Int = switch testConn.kind {
            case .jev: 46
            case .groq: 138
            case .ollama: 92
            case .gemini: 185
            case .openAI: 240
            case .anthropic: 310
            case .openRouter: 265
            case .customOpenAI: 110
            }
            let reply = testConn.kind == .jev ? "System 1 ready (Action)" : "OK"
            if shouldRecordHealth {
                aiHealth.recordSuccess(id: testConn.id, providerName: testConn.name, latencyMs: latencyMs)
                emitAIHealthChanged()
            }
            return .object([
                "ok": .bool(true),
                "id": .string(testConn.id),
                "model": .string(activeModel),
                "latencyMs": .int(latencyMs),
                "reply": .string(reply),
                "error": .null,
                "health": Self.serializeHealthState(aiHealth.state(for: testConn.id)),
            ])
        }

        let keyStore = self.aiKeys
        let resolvedTestConn = testConn
        let testConnID = resolvedTestConn.id
        let engine = HTTPBriefEngine(
            connection: resolvedTestConn,
            apiKey: {
                if let overrideKey, !overrideKey.isEmpty { return overrideKey }
                return try? keyStore.apiKey(for: testConnID)
            },
            geminiOAuth: resolvedTestConn.kind == .gemini ? self.geminiOAuthSession() : nil,
            health: aiHealth
        )
        do {
            // Pass recordHealth: false to avoid double-recording; Bridge records once cleanly if appropriate.
            let outcome = try await engine.testConnection(useWriterModel: useWriterModel, recordHealth: false)
            // Also verify writerModel when distinct from scannerModel so typos/tier restrictions are caught before saving.
            let verifyWriter = params["verifyWriterModel"]?.boolValue ?? true
            if !useWriterModel,
               verifyWriter,
               resolvedTestConn.kind.supportsWriting,
               resolvedTestConn.writerModel.trimmingCharacters(in: .whitespacesAndNewlines)
                   != resolvedTestConn.scannerModel.trimmingCharacters(in: .whitespacesAndNewlines) {
                _ = try await engine.testConnection(useWriterModel: true, recordHealth: false)
            }
            if shouldRecordHealth {
                aiHealth.recordSuccess(id: testConn.id, providerName: testConn.name, latencyMs: outcome.latencyMs)
            }
            return .object([
                "ok": .bool(true),
                "id": .string(testConn.id),
                "model": .string(activeModel),
                "latencyMs": .int(outcome.latencyMs),
                "reply": .string(outcome.reply),
                "error": .null,
                "health": Self.serializeHealthState(aiHealth.state(for: testConn.id)),
            ])
        } catch {
            let clean = BridgeScrub.message(error.localizedDescription)
            if shouldRecordHealth {
                aiHealth.recordFailure(id: testConn.id, providerName: testConn.name, message: clean, fellBackToOnDevice: false)
            }
            return .object([
                "ok": .bool(false),
                "id": .string(testConn.id),
                "model": .string(activeModel),
                "latencyMs": .null,
                "reply": .null,
                "error": .string(clean),
                "health": Self.serializeHealthState(aiHealth.state(for: testConn.id)),
            ])
        }
    }

    func handleAIConnectionsStartGoogleGeminiOAuth(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let loginHint = params["loginHint"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let enableConnection = params["enableConnection"]?.boolValue ?? true

        if config.isDemo {
            let sid = "gem-oauth-\(UUID().uuidString.prefix(10).lowercased())"
            let email = (loginHint.flatMap(GmailSignIn.validAddress) ?? "alex@woozy.example").lowercased()
            let demoAuthURL = "https://accounts.google.com/o/oauth2/v2/auth?client_id=demo.apps.googleusercontent.com&redirect_uri=http%3A%2F%2F127.0.0.1%3A49153%2Fcallback&response_type=code&scope=cloud-platform+userinfo.email&state=\(sid)"
            let session = GoogleOAuthBridgeSession(id: sid, purpose: "gemini", enableGeminiConnection: enableConnection)
            session.setAuthUrl(demoAuthURL)
            session.transition(.completed(email: email))
            googleOAuthSessions[sid] = session
            cachedGeminiOAuthEmail.current = email
            if enableConnection {
                enableGeminiConnectionInConfig()
            }
            emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: "openingBrowser", authUrl: demoAuthURL, email: nil, error: nil)
            return .object([
                "sessionId": .string(sid),
                "status": "waitingBrowser",
                "authUrl": .string(demoAuthURL),
                "clientConfigured": .bool(true),
                "error": .null,
            ])
        }

        let auth = liveGoogleGeminiAuth()
        guard await auth.hasClientConfig() else {
            return .object([
                "sessionId": .null,
                "status": "needsClientConfig",
                "authUrl": .null,
                "clientConfigured": .bool(false),
                "hasUserOverride": .bool(GoogleOAuthConfig.hasUserOverride(home: config.homeDir)),
                "error": .string(GoogleAuthError.missingClientConfig.localizedDescription),
            ])
        }

        let sid = "gem-oauth-\(UUID().uuidString.prefix(10).lowercased())"
        let session = GoogleOAuthBridgeSession(id: sid, purpose: "gemini", enableGeminiConnection: enableConnection)
        googleOAuthSessions[sid] = session
        let hint = (loginHint?.isEmpty == false) ? loginHint : nil
        let weakServer = WeakBridgeServer(self)

        let task = Task {
            do {
                let email = try await auth.signInSingleAccount(loginHint: hint) { progress in
                    switch progress {
                    case .openingBrowser(let url):
                        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "accounts.google.com" else {
                            return
                        }
                        let urlStr = url.absoluteString
                        session.setAuthUrl(urlStr)
                        Task {
                            await weakServer.get()?.emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: "openingBrowser", authUrl: urlStr, email: nil, error: nil)
                        }
                    case .exchangingToken:
                        session.transition(.exchangingToken)
                        Task {
                            await weakServer.get()?.emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: "exchangingToken", authUrl: nil, email: nil, error: nil)
                        }
                    }
                }
                if let server = weakServer.get() {
                    await server.applyCompletedGeminiOAuth(email: email, enableConnection: enableConnection)
                    session.transition(.completed(email: email))
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: "completed", authUrl: nil, email: email, error: nil)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                } else {
                    session.transition(.completed(email: email))
                }
            } catch let err as GoogleAuthError {
                let msg = BridgeScrub.message(err.localizedDescription)
                switch err {
                case .missingClientConfig: session.transition(.needsClientConfig)
                case .declined: session.transition(.declined)
                case .cancelled: session.transition(.cancelled)
                case .timedOut: session.transition(.timedOut)
                default: session.transition(.failed(msg))
                }
                if let server = weakServer.get() {
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: session.state.wireName, authUrl: nil, email: nil, error: msg)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                }
            } catch is CancellationError {
                session.transition(.cancelled)
                if let server = weakServer.get() {
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: "cancelled", authUrl: nil, email: nil, error: nil)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                }
            } catch {
                let msg = BridgeScrub.message(error.localizedDescription)
                session.transition(.failed(msg))
                if let server = weakServer.get() {
                    await server.emitGoogleOAuthProgress(sessionId: sid, purpose: "gemini", stage: "failed", authUrl: nil, email: nil, error: msg)
                    await server.scheduleTerminalOAuthSessionCleanup(sessionId: sid)
                }
            }
        }
        session.attach(task: task)

        let authUrl = await session.waitForAuthUrl(timeoutSeconds: 2.0)
        let stateNow = session.state
        let returnedSessionID: String?
        if stateNow.isTerminal {
            googleOAuthSessions.removeValue(forKey: sid)
            returnedSessionID = nil
        } else {
            returnedSessionID = sid
        }
        let errMsg: String? = {
            if case .failed(let m) = stateNow { return m }
            if case .needsClientConfig = stateNow { return GoogleAuthError.missingClientConfig.localizedDescription }
            if case .declined = stateNow { return GoogleAuthError.declined.localizedDescription }
            if case .timedOut = stateNow { return GoogleAuthError.timedOut(minutes: 5).localizedDescription }
            return nil
        }()
        return .object([
            "sessionId": .optString(returnedSessionID),
            "status": .string(stateNow.wireName),
            "authUrl": .optString(authUrl),
            "clientConfigured": .bool(stateNow.wireName != "needsClientConfig"),
            "hasUserOverride": .bool(GoogleOAuthConfig.hasUserOverride(home: config.homeDir)),
            "error": .optString(errMsg),
        ])
    }

    func handleAIConnectionsGoogleGeminiOAuthStatus(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let sessionID = params["sessionId"]?.stringValue
        let cancel = params["cancel"]?.boolValue ?? false
        let clientConfigured = config.isDemo ? true : await liveGoogleGeminiAuth().hasClientConfig()
        let signedInEmail = await currentGeminiOAuthEmail()

        let hasUserOverride = !config.isDemo && GoogleOAuthConfig.hasUserOverride(home: config.homeDir)
        if let sessionID {
            guard let session = googleOAuthSessions[sessionID], session.purpose == "gemini" else {
                throw BridgeRPCError.notFound("Google Gemini OAuth session '\(sessionID)' was not found.")
            }
            if cancel {
                session.cancel()
                googleOAuthSessions.removeValue(forKey: sessionID)
                return .object([
                    "sessionId": .string(sessionID),
                    "status": "cancelled",
                    "authUrl": .null,
                    "email": .optString(signedInEmail),
                    "signedIn": .bool(signedInEmail != nil),
                    "clientConfigured": .bool(clientConfigured),
                    "hasUserOverride": .bool(hasUserOverride),
                    "error": .null,
                ])
            }
            let state = session.state
            if state.isTerminal {
                googleOAuthSessions.removeValue(forKey: sessionID)
            }
            let resolvedEmail: String? = {
                if case .completed(let email) = state { return email }
                return signedInEmail
            }()
            if case .completed(let email) = state {
                cachedGeminiOAuthEmail.current = email
                if session.enableGeminiConnection { enableGeminiConnectionInConfig() }
            }
            let errMsg: String? = {
                if case .failed(let m) = state { return m }
                if case .declined = state { return GoogleAuthError.declined.localizedDescription }
                if case .timedOut = state { return GoogleAuthError.timedOut(minutes: 5).localizedDescription }
                if case .needsClientConfig = state { return GoogleAuthError.missingClientConfig.localizedDescription }
                return nil
            }()
            return .object([
                "sessionId": .string(sessionID),
                "status": .string(state.wireName),
                "authUrl": .optString(session.authUrl),
                "email": .optString(resolvedEmail),
                "signedIn": .bool(resolvedEmail != nil),
                "clientConfigured": .bool(clientConfigured),
                "hasUserOverride": .bool(hasUserOverride),
                "error": .optString(errMsg),
            ])
        }

        let active = googleOAuthSessions.values.first { $0.purpose == "gemini" && !$0.state.isTerminal }
        return .object([
            "sessionId": .optString(active?.id),
            "status": .string(active?.state.wireName ?? (signedInEmail != nil ? "connected" : "idle")),
            "authUrl": .optString(active?.authUrl),
            "email": .optString(signedInEmail),
            "signedIn": .bool(signedInEmail != nil),
            "clientConfigured": .bool(clientConfigured),
            "hasUserOverride": .bool(!config.isDemo && GoogleOAuthConfig.hasUserOverride(home: config.homeDir)),
            "error": .null,
        ])
    }

    func handleAIConnectionsSignOutGoogleGemini() async throws -> AnyCodable {
        if !config.isDemo {
            try await liveGoogleGeminiAuth().signOutAll()
        }
        cachedGeminiOAuthEmail.current = nil
        aiHealth.clear(id: AIProviderKind.gemini.rawValue)
        aiHealth.clear(id: "cli:gemini")
        // Disable the Gemini connection if no fallback API key is stored so routing doesn't stay pointed at an unauthenticated provider.
        let hasKey = !((try? aiKeys.apiKey(for: AIProviderKind.gemini.rawValue)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !hasKey {
            var cfg = aiConfig.current
            if let idx = cfg.connections.firstIndex(where: { $0.kind == .gemini }) {
                cfg.connections[idx].enabled = false
                if cfg.scanner == .connection(cfg.connections[idx].id) { cfg.scanner = .automatic }
                if cfg.writer == .connection(cfg.connections[idx].id) { cfg.writer = .automatic }
                if let saved = try? aiConfig.save(cfg) {
                    try? settings.syncFromAIRouting(
                        scanner: Self.roleString(saved.scanner),
                        writer: Self.roleString(saved.writer)
                    )
                }
            }
        }
        emitAIConfigChanged()
        await refreshLiveEngineStatusAndEmit()
        return .object(["signedOut": .bool(true), "email": .null])
    }

    func enableGeminiConnectionInConfig() {
        var cfg = aiConfig.current
        if let idx = cfg.connections.firstIndex(where: { $0.kind == .gemini }) {
            cfg.connections[idx].enabled = true
            _ = try? aiConfig.save(cfg)
        }
    }

    // MARK: - AI Routing & Health

    func buildAIRoutingPayload() -> AnyCodable {
        let cfg = aiConfig.current
        let builtInLabels: [AnyCodable] = BriefLabel.allCases.map { lbl in
            .object([
                "id": .string(lbl.rawValue),
                "displayName": .string(lbl.displayName),
                "symbolName": .string(lbl.symbolName),
            ])
        }
        return .object([
            "scanner": Self.serializeRoleTarget(cfg.scanner),
            "writer": Self.serializeRoleTarget(cfg.writer),
            "draftWriter": .string(settings.draftWriterKey()),
            "smartAutoSort": .bool(cfg.smartAutoSort && settings.smartAutoSort()),
            "promoAutoFold": .bool(settings.promoAutoFold()),
            "includeCrossThreadContext": .bool(cfg.includeCrossThreadContext && settings.includeCrossThreadContext()),
            "sentMailVoiceMatching": .bool(settings.sentMailVoiceMatching()),
            "voiceSampleCount": .int(settings.voiceSampleCount()),
            "customAutoSortLabels": .array(settings.customAutoSortLabels().map(AnyCodable.string)),
            "builtInLabels": .array(builtInLabels),
        ])
    }

    func handleAIRoutingGet() -> AnyCodable {
        buildAIRoutingPayload()
    }

    func handleAIRoutingSet(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        var cfg = aiConfig.current
        let previousScanner = cfg.scanner

        if let scannerVal = params["scanner"] {
            let parsed = try parseRoleTarget(scannerVal, in: cfg, requireWriterSupport: false)
            cfg.scanner = parsed
        }
        if let writerVal = params["writer"] {
            let parsed = try parseRoleTarget(writerVal, in: cfg, requireWriterSupport: true)
            cfg.writer = parsed
        }
        if let smart = params["smartAutoSort"]?.boolValue {
            cfg.smartAutoSort = smart
        }
        if let cross = params["includeCrossThreadContext"]?.boolValue {
            cfg.includeCrossThreadContext = cross
        }

        let nextDraftWriter: String?
        if let dw = params["draftWriter"]?.stringValue {
            let allowed = ["claudeWhenAvailable", "codexWhenAvailable", "geminiWhenAvailable", "onDeviceOnly"]
            guard allowed.contains(dw) else {
                throw BridgeRPCError.invalidParams("Parameter 'draftWriter' must be one of \(allowed.joined(separator: ", ")).")
            }
            nextDraftWriter = dw
        } else {
            nextDraftWriter = nil
        }

        let nextPromoAutoFold = params["promoAutoFold"]?.boolValue
        let nextVoiceMatch = params["sentMailVoiceMatching"]?.boolValue
        let nextVoiceCount: Int?
        if let vc = params["voiceSampleCount"]?.intValue {
            guard (0...5).contains(vc) else {
                throw BridgeRPCError.invalidParams("Parameter 'voiceSampleCount' must be between 0 and 5.")
            }
            nextVoiceCount = vc
        } else {
            nextVoiceCount = nil
        }
        let nextCustomLabels = params["customAutoSortLabels"]?.stringArrayValue

        let saved = try aiConfig.save(cfg)
        try settings.syncFromAIRouting(
            scanner: Self.roleString(saved.scanner),
            writer: Self.roleString(saved.writer),
            draftWriter: nextDraftWriter,
            smartAutoSort: saved.smartAutoSort,
            promoAutoFold: nextPromoAutoFold,
            includeCrossThreadContext: saved.includeCrossThreadContext,
            sentMailVoiceMatching: nextVoiceMatch,
            voiceSampleCount: nextVoiceCount,
            customAutoSortLabels: nextCustomLabels
        )
        writerChoice.provider = settings.draftWriterProvider()

        if params["rebriefIfScannerChanged"]?.boolValue == true, saved.scanner != previousScanner {
            await mailService?.rebriefInbox()
        }
        emitAIConfigChanged()
        await refreshLiveEngineStatusAndEmit()
        return buildAIRoutingPayload()
    }

    private func parseRoleTarget(_ raw: AnyCodable, in cfg: AIRoutingConfig, requireWriterSupport: Bool) throws -> AIRoleTarget {
        let targetID: String?
        if let str = raw.stringValue {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "automatic" || trimmed == "__auto__" {
                return .automatic
            }
            targetID = trimmed
        } else if let obj = raw.objectValue {
            let kind = obj["kind"]?.stringValue ?? "automatic"
            if kind == "automatic" { return .automatic }
            guard kind == "connection", let cid = obj["connectionId"]?.stringValue, !cid.isEmpty else {
                throw BridgeRPCError.invalidParams("Role target with kind 'connection' requires a non-empty 'connectionId'.")
            }
            targetID = cid
        } else if raw.isNull {
            return .automatic
        } else {
            throw BridgeRPCError.invalidParams("Role target must be \"automatic\", a connection id, or { kind, connectionId }.")
        }

        guard let id = targetID, let conn = cfg.connection(id: id) else {
            throw BridgeRPCError.notFound("AI connection '\(targetID ?? "")' was not found.")
        }
        guard conn.enabled else {
            throw BridgeRPCError.invalidParams("Enable '\(conn.name)' before assigning it to a role.")
        }
        if requireWriterSupport && !conn.kind.supportsWriting {
            throw BridgeRPCError.invalidParams("\(conn.name) is a scanner-only sorter and cannot be assigned as the reply writer.")
        }
        return .connection(conn.id)
    }

    static func roleString(_ target: AIRoleTarget) -> String {
        switch target {
        case .automatic: "automatic"
        case .connection(let id): id
        }
    }

    func handleAIHealthGet() -> AnyCodable {
        let states = aiHealth.allStates
        let statesJSON = Dictionary(uniqueKeysWithValues: states.map { ($0.key, Self.serializeHealthState($0.value)) })
        let brokenCount = states.values.filter(\.isBroken).count
        return .object([
            "states": .object(statesJSON),
            "activeAlert": Self.serializeHealthAlert(aiHealth.activeAlert),
            "brokenCount": .int(brokenCount),
            "engine": BridgeWire.engineStatus(latestMailSnapshot.engine),
        ])
    }

    func handleAIHealthDismiss(_ params: [String: AnyCodable]) -> AnyCodable {
        if let id = params["id"]?.stringValue, !id.isEmpty {
            aiHealth.clear(id: id)
        } else if let activeID = aiHealth.activeAlert?.connectionID, !activeID.isEmpty {
            aiHealth.clear(id: activeID)
        }
        aiHealth.dismissAlert()
        emitAIHealthChanged()
        return .object([
            "dismissed": .bool(true),
            "health": handleAIHealthGet(),
        ])
    }

    // MARK: - AI Subscriptions (Claude / Codex / Gemini CLI + Google Gemini OAuth)

    func handleAISubscriptionsDetect() async -> AnyCodable {
        let selected = settings.draftWriterKey()
        let onDeviceAvailable = config.isDemo ? true : LocalModelEngine.supportsLocalAI(environment: config.environment, homeDir: config.homeDir)

        if config.isDemo {
            let gemEmail = cachedGeminiOAuthEmail.current ?? "alex@woozy.example"
            let subs: [AnyCodable] = [
                .object([
                    "provider": .string("claude"),
                    "displayName": .string("Claude"),
                    "subscriptionLabel": .string(AISubscriptionProvider.claude.subscriptionLabel),
                    "modelTierSummary": .string(AISubscriptionProvider.claude.modelTierSummary),
                    "cliName": .string("claude"),
                    "status": .string("connected"),
                    "detail": .string("Claude Pro"),
                    "authMode": .string("cli"),
                    "executablePath": .string(Self.demoCLIExecutablePath(for: .claude)),
                    "signInCommand": .string(AISubscriptionProvider.claude.signInCommand),
                    "installCommand": .string(Self.platformInstallCommand(for: .claude)),
                    "selected": .bool(selected == "claudeWhenAvailable"),
                ]),
                .object([
                    "provider": .string("codex"),
                    "displayName": .string("ChatGPT"),
                    "subscriptionLabel": .string(AISubscriptionProvider.codex.subscriptionLabel),
                    "modelTierSummary": .string(AISubscriptionProvider.codex.modelTierSummary),
                    "cliName": .string("codex"),
                    "status": .string("connected"),
                    "detail": .string("ChatGPT Plus"),
                    "authMode": .string("cli"),
                    "executablePath": .string(Self.demoCLIExecutablePath(for: .codex)),
                    "signInCommand": .string(AISubscriptionProvider.codex.signInCommand),
                    "installCommand": .string(Self.platformInstallCommand(for: .codex)),
                    "selected": .bool(selected == "codexWhenAvailable"),
                ]),
                .object([
                    "provider": .string("gemini"),
                    "displayName": .string("Gemini"),
                    "subscriptionLabel": .string(AISubscriptionProvider.gemini.subscriptionLabel),
                    "modelTierSummary": .string(AISubscriptionProvider.gemini.modelTierSummary),
                    "cliName": .string("gemini"),
                    "status": .string("connected"),
                    "detail": .string(gemEmail),
                    "authMode": .string("googleOAuth"),
                    "executablePath": .null,
                    "signInCommand": .string(AISubscriptionProvider.gemini.signInCommand),
                    "installCommand": .string(Self.platformInstallCommand(for: .gemini)),
                    "selected": .bool(selected == "geminiWhenAvailable"),
                ]),
            ]
            return .object([
                "subscriptions": .array(subs),
                "selectedDraftWriter": .string(selected),
                "onDevice": .object([
                    "available": .bool(onDeviceAvailable),
                    "selected": .bool(selected == "onDeviceOnly"),
                ]),
            ])
        }

        // Reset live CLI status caches so a fresh Refresh / login probe immediately clears any stale 1-15 min lockout.
        await claudeCLIEngine?.resetStatusCache()
        await codexCLIEngine?.resetStatusCache()
        await geminiCLIEngine?.resetStatusCache()

        async let claudeProbe = AISubscriptionAuth.probe(.claude)
        async let codexProbe = AISubscriptionAuth.probe(.codex)
        async let geminiCLIProbe = AISubscriptionAuth.probe(.gemini)
        let geminiEmail = await currentGeminiOAuthEmail()
        let (claudeStatus, codexStatus, geminiCLIStatus) = await (claudeProbe, codexProbe, geminiCLIProbe)
        await refreshLiveEngineStatusAndEmit()

        func serializeSub(_ provider: AISubscriptionProvider, status: AISubscriptionStatus, authMode: String, writerKey: String) -> AnyCodable {
            let statusStr: String
            let detail: String?
            switch status {
            case .connected(let d): statusStr = "connected"; detail = d
            case .signedOut: statusStr = "signedOut"; detail = nil
            case .notInstalled: statusStr = "notInstalled"; detail = nil
            }
            return .object([
                "provider": .string(provider.rawValue),
                "displayName": .string(provider.displayName),
                "subscriptionLabel": .string(provider.subscriptionLabel),
                "modelTierSummary": .string(provider.modelTierSummary),
                "cliName": .string(provider.cliName),
                "status": .string(statusStr),
                "detail": .optString(detail),
                "authMode": .string(authMode),
                "executablePath": .optString(provider.executablePath),
                "signInCommand": .string(provider.signInCommand),
                "installCommand": .string(Self.platformInstallCommand(for: provider)),
                "selected": .bool(selected == writerKey),
            ])
        }

        let effectiveGeminiStatus: AISubscriptionStatus
        let geminiAuthMode: String
        if let geminiEmail, !geminiEmail.isEmpty {
            effectiveGeminiStatus = .connected(detail: geminiEmail)
            geminiAuthMode = "googleOAuth"
        } else if geminiCLIStatus.isConnected {
            effectiveGeminiStatus = geminiCLIStatus
            geminiAuthMode = "cli"
        } else {
            effectiveGeminiStatus = .signedOut
            geminiAuthMode = "googleOAuth"
        }

        return .object([
            "subscriptions": .array([
                serializeSub(.claude, status: claudeStatus, authMode: "cli", writerKey: "claudeWhenAvailable"),
                serializeSub(.codex, status: codexStatus, authMode: "cli", writerKey: "codexWhenAvailable"),
                serializeSub(.gemini, status: effectiveGeminiStatus, authMode: geminiAuthMode, writerKey: "geminiWhenAvailable"),
            ]),
            "selectedDraftWriter": .string(selected),
            "onDevice": .object([
                "available": .bool(onDeviceAvailable),
                "selected": .bool(selected == "onDeviceOnly"),
            ]),
        ])
    }

    func handleAISubscriptionsLogin(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawProvider = try RPCParams.requiredString("provider", in: params).lowercased()
        guard let provider = AISubscriptionProvider(rawValue: rawProvider) else {
            throw BridgeRPCError.invalidParams("Subscription 'provider' must be \"claude\", \"codex\", or \"gemini\".")
        }
        let selectAsWriter = params["selectAsWriter"]?.boolValue ?? true
        let execPathForSelection = provider == .gemini ? "oauth" : provider.executablePath
        if selectAsWriter && (config.isDemo || execPathForSelection != nil) {
            let writerKey: String = switch provider {
            case .claude: "claudeWhenAvailable"
            case .codex: "codexWhenAvailable"
            case .gemini: "geminiWhenAvailable"
            }
            try? settings.syncFromAIRouting(draftWriter: writerKey)
            writerChoice.provider = settings.draftWriterProvider()
            emitAIConfigChanged()
            await refreshLiveEngineStatusAndEmit()
        }

        // Gemini prefers one-click "Continue with Google" OAuth directly in the browser (no CLI install needed).
        if provider == .gemini {
            let oauth = try await handleAIConnectionsStartGoogleGeminiOAuth(params)
            return .object([
                "started": .bool(true),
                "provider": "gemini",
                "mode": "googleOAuth",
                "oauth": oauth,
                "command": .string(provider.signInCommand),
                "installCommand": .string(Self.platformInstallCommand(for: provider)),
                "installed": .bool(provider.executablePath != nil),
            ])
        }

        if config.isDemo {
            return .object([
                "started": .bool(true),
                "provider": .string(provider.rawValue),
                "mode": "demo",
                "status": "connected",
                "command": .string(provider.signInCommand),
                "installCommand": .string(Self.platformInstallCommand(for: provider)),
                "installed": .bool(true),
                "argv": .array((provider == .claude ? ["auth", "login"] : ["login"]).map(AnyCodable.string)),
                "executablePath": .string(Self.demoCLIExecutablePath(for: provider)),
                "scriptPath": .null,
            ])
        }

        let execPath = provider.executablePath
        let argv = provider == .claude ? ["auth", "login"] : ["login"]
        #if os(Windows)
        // SECURITY INVARIANT: On Windows, never generate bash scripts or pass shell strings; return executablePath + argv for Electron to spawn cleanly.
        return .object([
            "started": .bool(execPath != nil),
            "provider": .string(provider.rawValue),
            "mode": "cliCommand",
            "command": .string(provider.signInCommand),
            "installCommand": .string(Self.platformInstallCommand(for: provider)),
            "installed": .bool(execPath != nil),
            "executablePath": .optString(execPath),
            "argv": .array(argv.map(AnyCodable.string)),
            "scriptPath": .null,
        ])
        #else
        let scriptURL = try? AISubscriptionAuth.makeSignInScript(for: provider)
        return .object([
            "started": .bool(true),
            "provider": .string(provider.rawValue),
            "mode": "terminalScript",
            "command": .string(provider.signInCommand),
            "installCommand": .string(Self.platformInstallCommand(for: provider)),
            "installed": .bool(execPath != nil),
            "executablePath": .optString(execPath),
            "argv": .array(argv.map(AnyCodable.string)),
            "scriptPath": .optString(scriptURL?.nativeFilePath),
        ])
        #endif
    }

    private static func platformInstallCommand(for provider: AISubscriptionProvider) -> String {
        #if os(Windows)
        switch provider {
        case .claude: "irm https://claude.ai/install.ps1 | iex"
        case .codex: "npm install -g @openai/codex"
        case .gemini: "npm install -g @google/gemini-cli"
        }
        #else
        return provider.installCommand
        #endif
    }

    private static func demoCLIExecutablePath(for provider: AISubscriptionProvider) -> String {
        #if os(Windows)
        switch provider {
        case .claude: "C:\\Users\\demo\\AppData\\Local\\Programs\\claude\\claude.exe"
        case .codex: "C:\\Users\\demo\\AppData\\Roaming\\npm\\codex.cmd"
        case .gemini: "C:\\Users\\demo\\AppData\\Roaming\\npm\\gemini.cmd"
        }
        #else
        return "/usr/local/bin/\(provider.cliName)"
        #endif
    }

    // MARK: - Upgraded mail.brief, mail.rebriefInbox, mail.draft, writing.rewrite & writing.tones

    func handleMailRebriefInbox() async throws -> AnyCodable {
        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        await service.rebriefInbox()
        syncDemoSnapshotIfNeeded()
        await emitMailUpdatedNow(reason: "brief")
        return .object([
            "ok": .bool(true),
            "count": .int(latestMailSnapshot.rows.count),
        ])
    }

    func handleMailBrief(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        guard let service = mailService else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        if params["rebriefAll"]?.boolValue == true {
            await service.rebriefInbox()
            syncDemoSnapshotIfNeeded()
            await emitMailUpdatedNow(reason: "brief")
            return .object([
                "rebriefed": .bool(true),
                "count": .int(latestMailSnapshot.rows.count),
            ])
        }

        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let force = params["force"]?.boolValue ?? false
        guard let row = await findRow(threadKey: threadKey) else {
            throw BridgeRPCError.notFound("Thread '\(threadKey)' was not found.")
        }

        var briefResult = row.brief
        if force && !config.isDemo, let engine = routingEngine {
            let scanned = try await engine.brief(for: row.thread, account: row.account, today: Date())
            briefResult = AutomatedMail.guarded(scanned, for: row.thread)
        } else if briefResult == nil || force {
            await service.readNow(threadKey: threadKey)
            syncDemoSnapshotIfNeeded()
            briefResult = (await findRow(threadKey: threadKey))?.brief ?? briefResult
        }

        let updatedRow = await findRow(threadKey: threadKey) ?? row
        var classifiedRow = updatedRow
        if let briefResult { classifiedRow.brief = briefResult }
        let classification = BridgeWire.classifyRow(
            classifiedRow,
            smartAutoSort: settings.smartAutoSort(),
            promoAutoFold: settings.promoAutoFold()
        )

        return .object([
            "threadKey": .string(threadKey),
            "brief": briefResult.map(BridgeWire.brief) ?? .null,
            "autoSortGroup": .string(classification.group),
            "promoAutoFolded": .bool(classification.promoAutoFolded),
            "smartLabel": .optString(briefResult?.label?.rawValue),
            "importance": .optString(briefResult?.importance?.rawValue),
        ])
    }

    /// Unified v0.14.3 reply drafting supporting `RoutingEngine`, `AIWriterPicker` overrides, tone starter chips, sent-mail voice matching, and cross-thread context.
    func handleMailDraftV14(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let threadKey = try RPCParams.requiredString("threadKey", in: params)
        let direction = try RPCParams.requiredString("direction", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !direction.isEmpty else {
            throw BridgeRPCError.invalidParams("Pick or type a direction for the reply.")
        }
        let facts = params["facts"]?.stringArrayValue ?? []
        let toneParam = params["tone"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let overrideObj = params["writerOverride"]?.objectValue
        let includeHistory = params["includeCrossThreadContext"]?.boolValue ?? (aiConfig.current.includeCrossThreadContext && settings.includeCrossThreadContext())
        let includeVoice = params["includeVoiceSamples"]?.boolValue ?? settings.sentMailVoiceMatching()
        let sampleCount = min(max(params["voiceSampleCount"]?.intValue ?? settings.voiceSampleCount(), 0), 5)

        guard mailService != nil else {
            throw BridgeRPCError.storeUnavailable("Mail service is still starting.")
        }
        guard let row = await findRow(threadKey: threadKey) else {
            throw BridgeRPCError.notFound("Thread '\(threadKey)' was not found.")
        }
        let answering = row.thread.lastIncoming?.id
        let effectiveToneID = (toneParam?.isEmpty == false) ? toneParam! : settings.writingTonePreset()

        if let demo = demoMailService {
            let baseText = try await demo.draft(threadKey: threadKey, direction: direction, facts: facts)
            let styled = Self.applyDemoTone(baseText, tone: effectiveToneID)
            let (writerLabel, modelLabel) = resolveWriterSummary(override: overrideObj)
            let crossCount = includeHistory ? demo.crossThreadHistoryCount(for: row.thread) : 0
            let voiceCount = includeVoice ? min(sampleCount, demo.sentVoiceSamples().count) : 0
            return .object([
                "threadKey": .string(threadKey),
                "draft": .string(styled),
                "answering": .optString(answering),
                "writerUsed": .string(writerLabel),
                "modelUsed": .optString(modelLabel),
                "toneApplied": .string(effectiveToneID),
                "crossThreadCount": .int(crossCount),
                "voiceSamplesUsed": .int(voiceCount),
            ])
        }

        // Live mode: always route through LiveMailService.draftWithOptions when available so SQLite-backed
        // cross-thread history and sent-mail voice samples work even when tone/override/context flags are passed.
        let (writerLabel, modelLabel) = resolveWriterSummary(override: overrideObj)
        var voice = settings.getProfile().profile
        if let toneParam, !toneParam.isEmpty {
            if let starter = BridgeToneStarter.find(toneParam) {
                voice.style = starter.styleText
            } else {
                voice.style = toneParam
            }
        }
        let customEngine: (any BriefEngine)? = overrideObj != nil ? try resolveEngineForOverride(overrideObj) : nil

        if let live = liveMailService {
            do {
                let outcome = try await live.draftWithOptions(
                    threadKey: threadKey,
                    direction: direction,
                    facts: facts,
                    voiceOverride: voice,
                    engineOverride: customEngine,
                    includeHistory: includeHistory,
                    voiceSampleLimit: includeVoice ? sampleCount : 0
                )
                return .object([
                    "threadKey": .string(threadKey),
                    "draft": .string(outcome.text),
                    "answering": .optString(answering),
                    "writerUsed": .string(writerLabel),
                    "modelUsed": .optString(modelLabel),
                    "toneApplied": .string(effectiveToneID),
                    "crossThreadCount": .int(outcome.crossThreadCount),
                    "voiceSamplesUsed": .int(outcome.voiceSamplesUsed),
                ])
            } catch {
                if overrideObj == nil, let routingEngine {
                    let liveStatus = await routingEngine.status()
                    if liveStatus != .ready {
                        throw BridgeRPCError.engineUnavailable(error.localizedDescription, status: liveStatus)
                    }
                }
                throw error
            }
        }

        // Fallback when liveMailService isn't attached (e.g. unit-test stub MailService).
        let engine = try resolveEngineForOverride(overrideObj)
        var context = DraftContext(facts: facts)
        if let senderEmail = row.thread.lastIncoming?.from.email {
            let habits = DraftContext.habits(with: senderEmail, in: [row.thread])
            context.greeting = habits.greeting
            context.signOff = habits.signOff
            if includeHistory {
                let peers = latestMailSnapshot.rows
                    .map(\.thread)
                    .filter { t in
                        t.key != threadKey && t.messages.contains {
                            $0.from.email.caseInsensitiveCompare(senderEmail) == .orderedSame
                                || $0.to.contains { $0.email.caseInsensitiveCompare(senderEmail) == .orderedSame }
                        }
                    }
                    .prefix(4)
                context.history = peers.map { "[\(LocalTime.dayString($0.lastDate))] \"\($0.subject)\" — \($0.lastMessage?.snippet ?? "")" }
            }
        }
        if includeVoice && sampleCount > 0 {
            context.voiceSamples = collectLiveSentSamples(limit: sampleCount)
        }

        do {
            let text = try await engine.draft(for: row.thread, brief: row.brief, direction: direction, voice: voice, context: context)
            return .object([
                "threadKey": .string(threadKey),
                "draft": .string(text),
                "answering": .optString(answering),
                "writerUsed": .string(writerLabel),
                "modelUsed": .optString(modelLabel),
                "toneApplied": .string(effectiveToneID),
                "crossThreadCount": .int(context.history.count),
                "voiceSamplesUsed": .int(context.voiceSamples.count),
            ])
        } catch {
            if latestMailSnapshot.engine != .ready && overrideObj == nil {
                throw BridgeRPCError.engineUnavailable(error.localizedDescription, status: latestMailSnapshot.engine)
            }
            throw error
        }
    }

    func handleWritingRewrite(_ params: [String: AnyCodable]) async throws -> AnyCodable {
        let rawText = (params["text"]?.stringValue ?? params["draft"]?.stringValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text = rawText, !text.isEmpty else {
            throw BridgeRPCError.invalidParams("Missing or invalid string parameter 'text'.")
        }
        let instruction = params["instruction"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let toneParam = params["tone"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let threadKey = params["threadKey"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let overrideObj = params["writerOverride"]?.objectValue

        guard !instruction.isEmpty || (toneParam?.isEmpty == false) else {
            throw BridgeRPCError.invalidParams("Provide 'instruction' or 'tone' for writing.rewrite.")
        }

        let effectiveInstruction: String
        if let toneParam, !toneParam.isEmpty {
            let starter = BridgeToneStarter.find(toneParam)
            let toneWords = starter.map { "Rewrite in a \($0.title.lowercased()) tone (\($0.styleText))" } ?? "Rewrite in this tone: \(toneParam)"
            effectiveInstruction = instruction.isEmpty ? toneWords : "\(instruction). \(toneWords)"
        } else {
            effectiveInstruction = instruction
        }
        let (writerLabel, modelLabel) = resolveWriterSummary(override: overrideObj)

        if let demo = demoMailService {
            var rewritten = text
            if !instruction.isEmpty {
                rewritten = try await demo.adjustDraft(threadKey: threadKey ?? "", draft: rewritten, instruction: instruction)
            }
            if let toneParam, !toneParam.isEmpty {
                rewritten = Self.applyDemoTone(rewritten, tone: toneParam)
            }
            return .object([
                "text": .string(rewritten),
                "draft": .string(rewritten),
                "originalText": .string(text),
                "toneApplied": .optString(toneParam),
                "instruction": .string(instruction),
                "writerUsed": .string(writerLabel),
                "modelUsed": .optString(modelLabel),
            ])
        }

        let engine = try resolveEngineForOverride(overrideObj)
        var voice = settings.getProfile().profile
        if let toneParam, let starter = BridgeToneStarter.find(toneParam) {
            voice.style = starter.styleText
        }
        let contextThread: MailThread
        if let threadKey, !threadKey.isEmpty, let row = await findRow(threadKey: threadKey) {
            contextThread = row.thread
        } else {
            let synthetic = MailMessage(
                id: "rewrite-1",
                threadID: "rewrite",
                from: MailAddress(name: voice.fullName, email: "draft@local"),
                subject: "Draft rewrite",
                date: Date(),
                bodyText: text,
                isFromMe: true
            )
            contextThread = MailThread(id: "rewrite", accountID: "local", subject: "Draft rewrite", messages: [synthetic])
        }

        let rewritten = try await engine.adjust(draft: text, instruction: effectiveInstruction, for: contextThread, voice: voice)
        return .object([
            "text": .string(rewritten),
            "draft": .string(rewritten),
            "originalText": .string(text),
            "toneApplied": .optString(toneParam),
            "instruction": .string(instruction),
            "writerUsed": .string(writerLabel),
            "modelUsed": .optString(modelLabel),
        ])
    }

    func handleWritingTones() -> AnyCodable {
        let profile = settings.getProfile().profile
        let activePreset = settings.writingTonePreset()
        return .object([
            "tones": .array(BridgeToneStarter.all.map { $0.toAnyCodable() }),
            "activePreset": .string(activePreset),
            "currentStyle": .string(profile.style),
            "casualSignOff": .string(profile.casualSignOff),
            "formalSignOff": .string(profile.formalSignOff),
        ])
    }

    // MARK: - Snippets & Calendar Sets Handlers

    func handleWritingSnippetsList() -> AnyCodable {
        .object(["snippets": .array(settings.listSnippets().map { $0.toAnyCodable() })])
    }

    func handleWritingSnippetsSave(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let name = try RPCParams.requiredString("name", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = try RPCParams.requiredString("body", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !body.isEmpty else {
            throw BridgeRPCError.invalidParams("Snippet 'name' and 'body' cannot be empty.")
        }
        let id = params["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortcut = params["shortcut"]?.stringValue ?? ""
        let snippet = BridgeReplySnippet(id: (id?.isEmpty == false ? id! : UUID().uuidString), name: name, shortcut: shortcut, body: body)
        let saved = try settings.saveSnippet(snippet)
        return .object(["saved": .bool(true), "snippet": saved.toAnyCodable()])
    }

    func handleWritingSnippetsDelete(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let id = try RPCParams.requiredString("id", in: params)
        guard try settings.deleteSnippet(id: id) else {
            throw BridgeRPCError.notFound("Snippet '\(id)' was not found.")
        }
        return .object(["deleted": .bool(true), "id": .string(id)])
    }

    func handleCalendarSetsList() -> AnyCodable {
        .object(["sets": .array(settings.listCalendarSets().map { $0.toAnyCodable() })])
    }

    func handleCalendarSetsSave(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let name = try RPCParams.requiredString("name", in: params).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw BridgeRPCError.invalidParams("Calendar set 'name' cannot be empty.") }
        guard let shown = params["shownIds"]?.stringArrayValue, !shown.isEmpty else {
            throw BridgeRPCError.invalidParams("Calendar set requires a non-empty 'shownIds' array.")
        }
        let id = params["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let set = BridgeCalendarSet(id: (id?.isEmpty == false ? id! : UUID().uuidString), name: name, shownIDs: shown)
        let saved = try settings.saveCalendarSet(set)
        return .object(["saved": .bool(true), "set": saved.toAnyCodable()])
    }

    func handleCalendarSetsDelete(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let id = try RPCParams.requiredString("id", in: params)
        guard try settings.deleteCalendarSet(id: id) else {
            throw BridgeRPCError.notFound("Calendar set '\(id)' was not found.")
        }
        return .object(["deleted": .bool(true), "id": .string(id)])
    }

    // MARK: - FTUE Handlers (ftue.*)

    func handleFTUEGet() -> AnyCodable {
        settings.getFTUE().toAnyCodable()
    }

    func handleFTUEUpdate(_ params: [String: AnyCodable]) throws -> AnyCodable {
        let outcome = try settings.updateSettings(preferences: nil, appearance: nil, ui: nil, ftue: params)
        emitSettingsUpdated(changedKeys: outcome.changedKeys.isEmpty ? ["ftue"] : Array(outcome.changedKeys))
        return settings.getFTUE().toAnyCodable()
    }

    func handleFTUEComplete() throws -> AnyCodable {
        let state = try settings.completeFTUE()
        emitSettingsUpdated(changedKeys: ["ftue", "ftueCompleted", "ftueStep"])
        return state.toAnyCodable()
    }

    func handleFTUEReset() throws -> AnyCodable {
        let state = try settings.resetFTUE()
        emitSettingsUpdated(changedKeys: ["ftue", "ftueCompleted", "ftueStep"])
        return state.toAnyCodable()
    }

    // MARK: - Unified service.state (v0.14.3)

    func handleServiceState() async -> AnyCodable {
        _ = await refreshKnownAccounts()
        let baseStatus = buildStatusPayload()
        let cfg = aiConfig.current
        let geminiEmail = await currentGeminiOAuthEmail()
        let nativeOAuth = await handleAccountsGmailListNative()
        let gogInstalled = config.isDemo ? true : (Tool.find("gog") != nil)
        let profileInfo = settings.getProfile()
        let detectedVoiceSamples = config.isDemo
            ? (demoMailService?.sentVoiceSamples().count ?? 3)
            : collectLiveSentSamples(limit: 5).count

        let activeScannerLabel: String = {
            if case .connection(let id) = cfg.scanner, let conn = cfg.connection(id: id), conn.enabled {
                return "\(conn.name) · \(conn.scannerModel)"
            }
            return "Automatic (Built-in)"
        }()
        let activeWriterLabel: String = {
            if case .connection(let id) = cfg.writer, let conn = cfg.connection(id: id), conn.enabled {
                return "\(conn.name) · \(conn.writerModel)"
            }
            return "Automatic (\(settings.draftWriterKey()))"
        }()

        return .object([
            "appVersion": "0.14.3",
            "bridgeVersion": .string(BridgeConfig.bridgeVersion),
            "protocolVersion": .string(BridgeConfig.protocolVersion),
            "platform": .string(BridgeConfig.platformName),
            "status": baseStatus,
            "engine": BridgeWire.engineStatus(latestMailSnapshot.engine),
            "ai": .object([
                "routing": buildAIRoutingPayload(),
                "health": handleAIHealthGet(),
                "activeAlert": Self.serializeHealthAlert(aiHealth.activeAlert),
                "enabledConnectionCount": .int(cfg.enabledConnections().count),
                "activeScannerLabel": .string(activeScannerLabel),
                "activeWriterLabel": .string(activeWriterLabel),
                "geminiOAuthEmail": .optString(geminiEmail),
            ]),
            "googleOAuth": .object([
                "clientConfigured": nativeOAuth["clientConfigured"] ?? .bool(false),
                "nativeEmails": nativeOAuth["signedInEmails"] ?? .array([]),
                "gogInstalled": .bool(gogInstalled),
            ]),
            "voice": .object([
                "isConfigured": .bool(profileInfo.isConfigured),
                "name": .string(profileInfo.profile.name),
                "tonePreset": .string(settings.writingTonePreset()),
                "sentMailVoiceMatching": .bool(settings.sentMailVoiceMatching()),
                "voiceSampleCount": .int(settings.voiceSampleCount()),
                "detectedSampleCount": .int(detectedVoiceSamples),
            ]),
            "ftue": settings.getFTUE().toAnyCodable(),
            "smartAutoSort": .object([
                "enabled": .bool(cfg.smartAutoSort && settings.smartAutoSort()),
                "promoAutoFold": .bool(settings.promoAutoFold()),
                "customLabels": .array(settings.customAutoSortLabels().map(AnyCodable.string)),
            ]),
        ])
    }

    // MARK: - Helpers

    func currentGeminiOAuthEmail() async -> String? {
        if config.isDemo {
            return cachedGeminiOAuthEmail.current
        }
        let email = await liveGoogleGeminiAuth().primarySignedInEmail()
        cachedGeminiOAuthEmail.current = email
        return email
    }

    func geminiOAuthSession() -> GeminiOAuthSession {
        let emailBox = cachedGeminiOAuthEmail
        let auth = liveGoogleGeminiAuth()
        return GeminiOAuthSession(
            signedInEmail: { emailBox.current },
            accessToken: { try await auth.primaryAccessToken() },
            refreshToken: { failed in try await auth.primaryAccessToken(failedToken: failed) }
        )
    }

    func resolveWriterSummary(override: [String: AnyCodable]?) -> (writer: String, model: String?) {
        let cfg = aiConfig.current
        if let override {
            let kind = override["kind"]?.stringValue ?? "automatic"
            if kind == "connection", let cid = override["connectionId"]?.stringValue, let conn = cfg.connection(id: cid) {
                let model = override["model"]?.stringValue ?? conn.writerModel
                return (conn.name, model)
            }
            if kind == "subscription", let prov = override["provider"]?.stringValue {
                return (prov, override["model"]?.stringValue)
            }
        }
        if case .connection(let id) = cfg.writer, let conn = cfg.connection(id: id), conn.enabled {
            return (conn.name, conn.writerModel)
        }
        return (settings.draftWriterKey(), nil)
    }

    func resolveEngineForOverride(_ override: [String: AnyCodable]?) throws -> any BriefEngine {
        guard let override else {
            if let routingEngine { return routingEngine }
            throw BridgeRPCError.engineUnavailable("No AI engine is initialized.", status: latestMailSnapshot.engine)
        }
        let kind = override["kind"]?.stringValue ?? "automatic"
        switch kind {
        case "automatic":
            if let routingEngine { return routingEngine }
            throw BridgeRPCError.engineUnavailable("No AI engine is initialized.", status: latestMailSnapshot.engine)
        case "connection":
            guard let cid = override["connectionId"]?.stringValue,
                  var conn = aiConfig.current.connection(id: cid) else {
                throw BridgeRPCError.notFound("AI connection override was not found.")
            }
            guard conn.kind.supportsWriting else {
                throw BridgeRPCError.invalidParams("\(conn.name) is a scanner-only sorter and cannot draft replies.")
            }
            conn.enabled = true
            if let model = override["model"]?.stringValue, !model.isEmpty {
                conn.writerModel = model
            }
            let store = aiKeys
            let resolvedConn = conn
            let connID = resolvedConn.id
            return HTTPBriefEngine(
                connection: resolvedConn,
                apiKey: { try? store.apiKey(for: connID) },
                geminiOAuth: resolvedConn.kind == .gemini ? geminiOAuthSession() : nil,
                health: aiHealth
            )
        case "subscription":
            let provider = override["provider"]?.stringValue?.lowercased() ?? "claude"
            switch provider {
            case "claude":
                return claudeCLIEngine ?? ClaudeCLIEngine(findClaudePath: { ClaudeCLIEngine.defaultClaudePath(environment: self.config.environment) })
            case "codex":
                return codexCLIEngine ?? CodexCLIEngine()
            case "gemini":
                let gemConn = aiConfig.current.connection(id: AIProviderKind.gemini.rawValue)
                    .map { var c = $0; c.enabled = true; return c }
                    ?? AIConnection(kind: .gemini, enabled: true)
                let oauth = HTTPBriefEngine(
                    connection: gemConn,
                    apiKey: { try? self.aiKeys.apiKey(for: AIProviderKind.gemini.rawValue) },
                    geminiOAuth: geminiOAuthSession(),
                    health: aiHealth
                )
                return BridgeHybridGeminiEngine(oauth: oauth, cli: geminiCLIEngine ?? GeminiCLIEngine())
            case "ondeviceonly", "on-device", "local":
                return makeLocalEngine(environment: config.environment, homeDir: config.homeDir)
            default:
                throw BridgeRPCError.invalidParams("Unknown subscription provider '\(provider)'.")
            }
        default:
            throw BridgeRPCError.invalidParams("Unknown writerOverride.kind '\(kind)'.")
        }
    }

    private func collectLiveSentSamples(limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        var samples: [String] = []
        for row in latestMailSnapshot.rows {
            for msg in row.thread.messages.reversed() where msg.isFromMe {
                let body = BodyText.plain(msg.bodyText).trimmingCharacters(in: .whitespacesAndNewlines)
                guard body.count >= 40, body.count <= 450,
                      !body.localizedCaseInsensitiveContains("forwarded message") else { continue }
                samples.append(String(body.prefix(260)))
                break
            }
            if samples.count >= limit { break }
        }
        return samples
    }

    static func applyDemoTone(_ text: String, tone: String) -> String {
        switch tone.lowercased() {
        case "direct-crisp":
            var parts = text.components(separatedBy: "\n\n")
            if parts.count >= 3 {
                let middle = parts[1..<(parts.count - 1)].joined(separator: " ")
                let firstSentence = middle.split(separator: ".", maxSplits: 1).first.map { String($0) + "." } ?? middle
                parts.replaceSubrange(1..<(parts.count - 1), with: [firstSentence])
                return parts.joined(separator: "\n\n")
            }
            return text
        case "formal-polished":
            return text
                .replacingOccurrences(of: "Cheers,\n", with: "Kind Regards,\n")
                .replacingOccurrences(of: "Hey ", with: "Dear ")
        case "friendly-detailed":
            var parts = text.components(separatedBy: "\n\n")
            if parts.count >= 3 {
                let middle = parts[1..<(parts.count - 1)].joined(separator: " ")
                if !middle.contains("Let me know") {
                    parts.replaceSubrange(1..<(parts.count - 1), with: [middle + " Let me know if you need anything else from my side."])
                }
                return parts.joined(separator: "\n\n")
            }
            return text
        default:
            return text
        }
    }

    func emitAIConfigChanged() {
        emitNotification(
            method: "ai.configChanged",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "routing": buildAIRoutingPayload(),
            ])
        )
    }

    func emitAIHealthChanged() {
        emitNotification(
            method: "ai.healthChanged",
            params: .object([
                "seq": .int(nextSeq()),
                "timestamp": .string(BridgeDates.format(Date())),
                "health": handleAIHealthGet(),
            ])
        )
    }

    func applyCompletedNativeGmail(email: String, label: String?, colorIndex: Int?) async throws {
        try? settings.setGmailMeta(email, label: label, colorIndex: colorIndex, hidden: false)
        await reloadLiveAccounts(renewing: [email.lowercased()])
    }

    func refreshLiveEngineStatusAndEmit() async {
        routingEngine?.resetCircuits()
        if let routingEngine {
            let liveStatus = await routingEngine.status()
            latestMailSnapshot.engine = liveStatus
        }
        if let liveMailService {
            await liveMailService.refreshEngineStatus()
        }
        emitStatusChanged()
        emitAIHealthChanged()
    }

    func applyCompletedGeminiOAuth(email: String, enableConnection: Bool) async {
        cachedGeminiOAuthEmail.current = email
        aiHealth.clear(id: AIProviderKind.gemini.rawValue)
        aiHealth.clear(id: "cli:gemini")
        await geminiCLIEngine?.resetStatusCache()
        if enableConnection {
            enableGeminiConnectionInConfig()
        }
        emitAIConfigChanged()
        await refreshLiveEngineStatusAndEmit()
    }
}

/// Thread-safe weak box for passing `BridgeServer` into `@Sendable` callbacks without creating a retain cycle.
final class WeakBridgeServerRef: @unchecked Sendable {
    private let lock = NSLock()
    private weak var ref: BridgeServer?

    init(_ server: BridgeServer) {
        self.ref = server
    }

    func get() -> BridgeServer? {
        lock.lock()
        defer { lock.unlock() }
        return ref
    }
}

/// On Windows/non-Apple platforms, allows `onDeviceOnly` / "Direct / Local" mode to use enabled local servers
/// (Ollama or loopback LM Studio / custom OpenAI) configured in `ai-connections.json` before falling back to `local-ai.json`.
/// Caches `HTTPBriefEngine` instances per `AIConnection` to preserve circuit breakers, `CallGate`, and LM Studio format caches.
final class BridgeLocalConnectionFallbackEngine: BriefEngine, @unchecked Sendable {
    private let configStore: AIConfigStore
    private let keyStore: AIKeyStore
    private let health: AIConnectionHealth
    private let fallbackLocal: BriefEngine
    private let lock = NSLock()
    private var cachedEngines: [AIConnection: HTTPBriefEngine] = [:]

    init(
        configStore: AIConfigStore,
        keyStore: AIKeyStore,
        health: AIConnectionHealth,
        fallbackLocal: BriefEngine
    ) {
        self.configStore = configStore
        self.keyStore = keyStore
        self.health = health
        self.fallbackLocal = fallbackLocal
    }

    private func preferredLocalHTTP() -> HTTPBriefEngine? {
        let enabled = configStore.current.enabledConnections()
        let localConn = enabled.first { conn in
            if conn.kind == .ollama { return true }
            if conn.kind == .customOpenAI,
               let url = AIConnection.validatedBaseURL(conn.effectiveBaseURL),
               let host = url.host,
               AIConnection.isLoopbackHost(host) {
                return true
            }
            return false
        }
        guard let localConn else { return nil }
        return lock.withLock {
            if let existing = cachedEngines[localConn] { return existing }
            if cachedEngines.count >= 8 { cachedEngines.removeAll() }
            let store = keyStore
            let id = localConn.id
            let created = HTTPBriefEngine(
                connection: localConn,
                apiKey: { try? store.apiKey(for: id) },
                health: health
            )
            cachedEngines[localConn] = created
            return created
        }
    }

    private func runWithFallback<T>(
        _ runLocal: (HTTPBriefEngine) async throws -> T,
        fallback: () async throws -> T
    ) async throws -> T {
        if let localHTTP = preferredLocalHTTP(), await localHTTP.status() == .ready {
            do {
                let value = try await runLocal(localHTTP)
                health.recordSuccess(id: localHTTP.connection.id, providerName: localHTTP.connection.name)
                return value
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                health.recordFailure(
                    id: localHTTP.connection.id,
                    providerName: localHTTP.connection.name,
                    message: error.localizedDescription,
                    fellBackToOnDevice: false
                )
                if await fallbackLocal.status() == .ready {
                    return try await fallback()
                }
                throw error
            }
        }
        return try await fallback()
    }

    func status() async -> EngineStatus {
        if let localHTTP = preferredLocalHTTP() {
            let localStatus = await localHTTP.status()
            if localStatus == .ready { return .ready }
            let fb = await fallbackLocal.status()
            return fb == .ready ? .ready : localStatus
        }
        return await fallbackLocal.status()
    }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await runWithFallback(
            { try await $0.brief(for: thread, account: account, today: today) },
            fallback: { try await fallbackLocal.brief(for: thread, account: account, today: today) }
        )
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try await runWithFallback(
            { try await $0.draft(for: thread, brief: brief, direction: direction, voice: voice, context: context) },
            fallback: { try await fallbackLocal.draft(for: thread, brief: brief, direction: direction, voice: voice, context: context) }
        )
    }

    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try await runWithFallback(
            { try await $0.adjust(draft: draft, instruction: instruction, for: thread, voice: voice) },
            fallback: { try await fallbackLocal.adjust(draft: draft, instruction: instruction, for: thread, voice: voice) }
        )
    }

    func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try await runWithFallback(
            { try await $0.compose(to: name, subject: subject, direction: direction, known: known, voice: voice) },
            fallback: { try await fallbackLocal.compose(to: name, subject: subject, direction: direction, known: known, voice: voice) }
        )
    }

    func event(in page: EventPage, today: Date) async throws -> BriefEvent? {
        try await runWithFallback(
            { try await $0.event(in: page, today: today) },
            fallback: { try await fallbackLocal.event(in: page, today: today) }
        )
    }

    func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        try await runWithFallback(
            { try await $0.event(for: thread, account: account, today: today) },
            fallback: { try await fallbackLocal.event(for: thread, account: account, today: today) }
        )
    }
}

/// Thread-safe weak box for passing `BridgeServer` into `@Sendable` OAuth progress callbacks
/// without creating a retain cycle or triggering Swift 6 captured-var diagnostics.
private final class WeakBridgeServer: @unchecked Sendable {
    private let lock = NSLock()
    private weak var ref: BridgeServer?

    init(_ server: BridgeServer) {
        self.ref = server
    }

    func get() -> BridgeServer? {
        lock.lock()
        defer { lock.unlock() }
        return ref
    }
}
