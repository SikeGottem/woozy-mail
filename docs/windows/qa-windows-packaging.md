<!-- Audit 4 (Phase 1): Comprehensive QA audit of Windows packaging, native icon assets, BridgeHost resolution, cross-target env vars, dual PlatformGeometry shims, Windows subprocess console-flash safety, and PowerShell/GitHub Actions CI pipelines. -->
# Audit 4: Windows Packaging, Native Icons, Dual-Geometry & Watch Items

> **Scope:** `feat/windows-port` (baseline `0.10.0`) — Read-only Phase 1 Audit  
> **Audited Surfaces:** `windows/electron/*`, `windows/electron-builder.yml`, `windows/package.json`, `Sources/WoozyMailBridge/*`, `Sources/WoozyMailCore/PlatformGeometry.swift`, `Sources/WoozyTodoCore/PlatformGeometry.swift`, `Sources/WoozyMailCore/Shell.swift`, `Sources/WoozyTodoCore/Engine.swift`, `Sources/CSQLite/*`, `Sources/CWinSecurity/*`, `Package.swift`, `Scripts/build-windows.ps1`, `.github/workflows/windows.yml`  
> **Contract & Security Baseline:** Strictly preserves [`CONTRACT.md`](../../CONTRACT.md), [`SECURITY.md`](../../SECURITY.md), and 100% macOS compatibility.

---

## Executive Summary

| Severity | Count | Issue IDs |
|---|---:|---|
| **Critical** | 3 | `PKG-01`, `PROC-01`, `CI-01` |
| **High** | 7 | `PKG-02`, `PKG-03`, `PKG-04`, `ENV-01`, `ENV-02`, `GEO-01`, `CI-02` |
| **Medium** | 3 | `PKG-05`, `PROC-02`, `CI-03` |
| **Total** | **13** | — |

### Release-Blocking Critical Findings
1. **`CI-01` — Clean-PC Startup Crash (`_FoundationICU.dll` Missing from DLL Bundler):** Both `Scripts/build-windows.ps1:135` and `.github/workflows/windows.yml:152` use a DLL prefix regex that **misses `_FoundationICU.dll`** (required by Swift 6.2 `FoundationInternationalization.dll`), prioritize `Toolchains` over `Runtimes`, bundle `Testing.dll`, and exit `0` even if 0 DLLs are copied. On a clean Windows 10/11 PC or Windows Sandbox, `WoozyMailBridge.exe` will crash immediately with `0xC0000135` (`STATUS_DLL_NOT_FOUND`).
2. **`PROC-01` — Background Console Window Flashes in `Sources/WoozyMailCore/Shell.swift`:** `ProcessSession` on Windows spawns `gog.exe`, `claude.exe`, and `node.exe` via `Foundation.Process` (`Shell.swift:991–1041`), which calls `CreateProcessW` **without `CREATE_NO_WINDOW`**. Because Electron (`Woozy Mail.exe`, GUI subsystem) spawns `WoozyMailBridge.exe` with `windowsHide: true`, every 30-second background poll and AI call will flash a visible console window on Windows 10/11 (and `Shell.swift` also lacks Job Object process-tree cleanup and suffers 16 KiB pipe buffering on `FileHandle.read(upToCount:)`).
3. **`PKG-01` — Missing `windows/resources/` Native Icon Suite & HiDPI Tray/Window Icon Defects:** `windows/resources/` does not exist yet. `electron-builder.yml:27` relies on runtime PNG→ICO conversion of `../Assets/AppIcon-1024.png`, `main.ts:378,391` passes a 1024×1024 PNG `NativeImage` to `BrowserWindow`, `main.ts:366` hard-resizes the Windows `Tray` icon to `16×16` (blurry on 125%–200% Windows 11 DPI), and `main.ts:114` points at a nonexistent `../resources/AppIcon-1024.png`.

---

## 1. Electron Packaging, Native Icons & `BridgeHost` Audit

### 1.1 Native Icon Inventory & Exact Asset Specification

Source master verified via `sips` / `file`:
- `Assets/AppIcon-1024.png`: **1024 × 1024**, 8-bit/channel RGBA PNG, sRGB IEC61966-2.1, 196,183 bytes.
- `windows/resources/`: **Does not exist yet.**

#### Current Icon Path Audit Across Every Electron Surface

| Surface | File & Line | Current Behavior | Issue |
|---|---|---|---|
| **NSIS / EXE / Shortcuts** | `windows/electron-builder.yml:27`, `37–46` | `win.icon: ../Assets/AppIcon-1024.png`; no `nsis.installerIcon` / `uninstallerIcon` / `installerHeaderIcon` | Relies on `app-builder icon --format ico` runtime conversion instead of a deterministic multi-size `.ico` (`PKG-01`). |
| **Packaged Runtime Icons** | `windows/electron-builder.yml:23–24` | Copies raw 196 KB `../Assets/AppIcon-1024.png` → `resources/icons/AppIcon-1024.png` | Ships oversized 1024px PNG; no `.ico`, no 256px PNG, no dedicated tray PNG (`PKG-01`). |
| **Main `BrowserWindow`** | `windows/electron/main.ts:111–130, 378, 391` | `resolveAppIcon()` checks `resourcesPath/icons/AppIcon-1024.png`, nonexistent `../resources/AppIcon-1024.png`, `../../Assets/AppIcon-1024.png`; passes 1024px `NativeImage` | Win32 downscales 1024px PNG at runtime instead of loading native multi-size `HICON` from `icon.ico`; candidate #2 is a dead path (`PKG-01`). |
| **System `Tray`** | `windows/electron/main.ts:363–369` | `baseIcon.resize({ width: 16, height: 16 })` on `win32` (18×18 on macOS) | Hard-resized 16×16 PNG looks blurry on Windows 11 125% (20px), 150% (24px), 175% (28px), and 200% (32px) scaling (`PKG-01`). |
| **Native `Notification`** | `windows/electron/windowsPlatform.ts:589–594` | `new Notification({ title, body, subtitle, silent })` — **no `icon` passed** | Dev and portable ZIP runs (without NSIS Start Menu AUMID registration) display a generic/blank Electron toast icon (`PKG-02`). |
| **Floating `TodoBarWindow`** | `windows/electron/todoBarWindow.ts:199–224` | `new ElectronBrowserWindow({ ... })` — **no `icon` passed** | Task Manager / Alt+Tab / window switchers display Electron's default atom icon (`PKG-02`). |
| **Taskbar Unread Badge** | `windows/electron/main.ts:646–661` | Updates `app.dock.setBadge` on macOS + tray tooltip text; no `mainWindow.setOverlayIcon(...)` on `win32` | Missing Windows taskbar badge parity (`PKG-05`). |

#### Required `windows/resources/` Native Icon Assets (Generated from `Assets/AppIcon-1024.png`)

Generate and commit these three files under `windows/resources/` (plus a reproducible generator script such as `Scripts/generate-windows-icons.py` using Lanczos downsampling):

| Exact Target Path | Format & Sizes | Consumer(s) |
|---|---|---|
| `windows/resources/icon.ico` | Multi-size Windows ICO containing **7 RGBA frames**: `16×16`, `24×24`, `32×32`, `48×48`, `64×64`, `128×128`, `256×256` (PNG-compressed 256px frame + BMP/PNG small frames) | `electron-builder.yml` (`win.icon`, `nsis.installerIcon`, `nsis.uninstallerIcon`, `nsis.installerHeaderIcon`), packaged `resources/icons/icon.ico` → `BrowserWindow({ icon })` on `win32`, `TodoBarWindow`, and `Tray(icoPath)` on `win32` (Windows selects exact DPI-matched 16/24/32px frame via `SM_CXSMICON`). |
| `windows/resources/icon.png` | `256×256` 8-bit RGBA PNG | Packaged `resources/icons/icon.png` → `Notification({ icon })` on Windows/macOS, `BrowserWindow` icon on non-Windows dev, and fallback if `.ico` fails. |
| `windows/resources/tray-icon.png` | `32×32` 8-bit RGBA PNG (optionally paired with `16×16` `tray-icon-16.png` if PNG tray fallback is needed) | Packaged `resources/icons/tray-icon.png` → `Tray` fallback / non-Windows tray (`resize({ width: 18, height: 18 })` on macOS; `icon.ico` preferred on `win32` for native multi-DPI selection). |

#### Issue `PKG-01` [Critical] — Missing `windows/resources/` Icons & Sub-Optimal Runtime Icon Loading
- **Locations:** `windows/resources/` (missing), `windows/electron-builder.yml:23–27`, `windows/electron/main.ts:111–130, 361–392`.
- **Fix:**
  1. Create `windows/resources/icon.ico` (16/24/32/48/64/128/256px), `windows/resources/icon.png` (256px), and `windows/resources/tray-icon.png` (32px, with crisp 16px variant or `.ico` for Win32) from `Assets/AppIcon-1024.png`.
  2. In `windows/electron-builder.yml`:
     - Set `win.icon: resources/icon.ico`.
     - Add `installerIcon: resources/icon.ico`, `uninstallerIcon: resources/icon.ico`, `installerHeaderIcon: resources/icon.ico` under `nsis:`.
     - Replace the `../Assets/AppIcon-1024.png` `extraResources` entry with:
       ```yaml
       - from: resources/icon.ico
         to: icons/icon.ico
       - from: resources/icon.png
         to: icons/icon.png
       - from: resources/tray-icon.png
         to: icons/tray-icon.png
       ```
  3. In `windows/electron/main.ts`:
     - Replace `resolveAppIcon()` with `resolveWindowIconPath()` / `resolveWindowIcon()` and `resolveTrayIcon()`:
       - On `win32`: prefer `path.join(process.resourcesPath, 'icons', 'icon.ico')` (packaged) → `path.resolve(__dirname, '../resources/icon.ico')` (dev) for both `BrowserWindow({ icon })` (passing file path string or `NativeImage` from `.ico`) and `new Tray(icoPath)` (avoiding `baseIcon.resize({ width: 16, height: 16 })` so Windows chooses the crisp DPI-appropriate frame).
       - On non-Windows / fallback: `resourcesPath/icons/icon.png` → `../resources/icon.png` → `../resources/tray-icon.png` → `../../Assets/AppIcon-1024.png` → `createFallbackTrayIcon()`.
     - Remove the dead `../resources/AppIcon-1024.png` candidate (`main.ts:114`).

#### Issue `PKG-02` [High] — Missing `icon` on `Notification` and `TodoBarWindow`
- **Locations:** `windows/electron/windowsPlatform.ts:589–594`, `windows/electron/todoBarWindow.ts:136–142, 199–224`, `windows/electron/main.ts:731–746, 939–945`.
- **Fix:**
  1. Accept an optional `icon?: string | NativeImage` parameter in `showNativeNotification(...)` (or resolve `icons/icon.png` inside `windowsPlatform.ts`) and pass `icon` into `new Notification({ title, body, icon, silent, ...(process.platform === 'darwin' ? { subtitle: options.subtitle } : {}) })`.
  2. Add optional `icon?: string | NativeImage` to `TodoBarWindowManagerOptions` and pass it into `new ElectronBrowserWindow({ ..., icon: this.options.icon })` from `main.ts:939`.

---

### 1.2 `BridgeHost` Resolution Audit (`windows/electron/bridgeHost.ts`)

| Execution Mode | `isPackaged` | `__dirname` | Resolved Candidate | Works Today? |
|---|---|---|---|---|
| **Windows Packaged (NSIS / ZIP)** | `true` | `<InstallDir>\resources\app.asar\dist-electron` | `options.resourcesPath/bin/WoozyMailBridge.exe` → `<InstallDir>\resources\bin\WoozyMailBridge.exe` (matches `electron-builder.yml` `extraResources: from: resources/bin, to: bin`) | **Yes** (once DLLs are complete per `CI-01`) |
| **macOS Dev (`npx electron .`)** | `false` | `<repo>/windows/dist-electron` | Candidate #4: `<repo>/.build/debug/WoozyMailBridge` (verified present on disk; also falls back to `.build/arm64-apple-macosx/debug` & `release`) | **Yes** |
| **Windows Dev (`npx electron .`)** | `false` | `<repo>\windows\dist-electron` | Candidate #3 (`windows\resources\bin\WoozyMailBridge.exe`) runs **before** Candidate #4 (`.build\debug\WoozyMailBridge.exe`) | **Stale-binary bug (`PKG-03`)** |

#### Issue `PKG-03` [High] — `BridgeHost` Dev-Mode Stale-Binary Precedence & Windows `Path`/`PATH` Duplicate-Key Risk
- **Locations:** `windows/electron/bridgeHost.ts:146–175` and `679–693`.
- **Details:**
  1. **Stale Release binary shadows fresh Debug builds in dev (`bridgeHost.ts:147–175`):** When `options.isPackaged` is `false`, `resolveBridgeBinary` still checks `options.resourcesPath/bin` (#2) and `windows/resources/bin/WoozyMailBridge.exe` (#3) **before** `.build/debug/WoozyMailBridge.exe` (#4). After running `Scripts/build-windows.ps1` once, any subsequent `swift build` edit in `.build/debug/` is silently ignored when launching `npx electron .`!
  2. **Plain-object `Path` vs `PATH` collision (`bridgeHost.ts:679–692`):** `{ ...process.env, ...(this.options.env ?? {}) }` creates a case-sensitive JS object. If `process.env` contains `Path` and `options.env` contains `PATH`, both keys coexist and `buildChildEnv` only prepends `binDir` to whichever key `Object.keys(env).find(...)` hits first, leaving a conflicting duplicate key in the child environment.
- **Fix:**
  1. In `resolveBridgeBinary`:
     - Always check explicit override (`options.explicitPath || process.env.WOOZY_MAIL_BRIDGE_PATH`) first.
     - If `options.isPackaged`: check `options.resourcesPath/bin/<exe>` first (and do not search `.build/`).
     - If `!options.isPackaged`: search `.build/debug`, `.build/<triple>/debug`, `.build/release`, `.build/<triple>/release` **first**, then fall back to `windows/resources/bin/<exe>` (so Release-only local bundles still launch if `.build` was cleaned).
  2. In `buildChildEnv`: on `win32`, collect all keys matching `/^path$/i`, merge their non-empty `;`-separated segments with `binDir` prepended, delete duplicate casing keys, and write a single canonical `Path` key.
  3. Add unit tests in `windows/electron/__tests__/bridgeHost.test.ts` covering dev-vs-packaged precedence and `Path`/`PATH` deduplication.

---

### 1.3 `electron-builder.yml` & `package.json` Packaging Audit

#### Issue `PKG-04` [High] — Silent Missing-Bridge Packaging, ~41 MB Dead `node_modules` in `app.asar`, Dead `portable:` Config, and `package:dir` Platform Mismatch
- **Locations:** `windows/electron-builder.yml:10–51`, `windows/package.json:9–24`, `.gitignore`.
- **Verified Findings:**
  1. **Silent empty-bridge package (`electron-builder.yml:18–22`):** Verified in `windows/node_modules/app-builder-lib/out/fileMatcher.js:262–266`: if `windows/resources/bin` does not exist when running `npm run package:dir` or `npm run package:win` directly (without running `Scripts/build-windows.ps1` first), `electron-builder` logs a warning (`file source doesn't exist`) and **exits `0`**, silently emitting a broken installer/directory without `WoozyMailBridge.exe`!
  2. **~41 MB of dead production `node_modules` bundled into `app.asar` (`package.json:20–24`, `electron-builder.yml:10–16`):** Measured on disk: `windows/dist` is `1.1 MB` and `windows/dist-electron` is `288 KB`, while `windows/node_modules/lucide-react` is **`36 MB`**, `react-dom` is **`4.4 MB`**, and `react` is **`368 KB`**. Because all three are listed in `"dependencies"` instead of `"devDependencies"`, `electron-builder` copies **~41 MB of already-bundled frontend packages** (thousands of `lucide-react` files) into `app.asar`, even though `vite build` bundles all renderer deps into `dist/` and `esbuild` bundles main/preload with `--external:electron` only!
  3. **Dead `portable:` section & unaligned `zip` filename (`electron-builder.yml:29–35, 48–49`):** `win.target` specifies `nsis` and `zip` (not `portable`), so `portable.artifactName` on lines 48–49 is completely unused, while the `zip` artifact falls back to `${productName}-${version}-${arch}.${ext}` (`Woozy Mail-0.10.0-x64.zip` with a space, inconsistent with `WoozyMail-Setup-0.10.0-x64.exe`).
  4. **`npm run package:dir` omits `--win` (`package.json:17`):** Running `npm run package:dir` on macOS tries to package a macOS `.app` (no `mac:` block in `electron-builder.yml`); on Windows it emits `release/win-unpacked` cleanly, matching `directories.output: release`.
  5. **Unused `elevate.exe` helper (`electron-builder.yml:37–46`):** `nsis.packElevateHelper` defaults to `true` even though `perMachine: false`, `requestedExecutionLevel: asInvoker`, and `electron-updater` is not wired. Setting `packElevateHelper: false` removes an unnecessary elevation helper binary that AV scanners often flag.
  6. **Missing `.gitignore` entries for `windows/` artifacts (`.gitignore:1–7`):** `windows/node_modules/`, `windows/dist-electron/`, `windows/release/`, and `windows/resources/bin/` are not gitignored (risking accidental staging of installers, binaries, or 300+ MB of `node_modules`), while `windows/resources/icon.ico`, `icon.png`, and `tray-icon.png` SHOULD remain tracked.
- **Fix:**
  1. Move `lucide-react`, `react`, and `react-dom` in `windows/package.json` to `devDependencies` (or add `"!node_modules/**/*"` / verify zero runtime `node_modules` are required by `dist-electron/main.js` and `preload.js` — confirmed only `electron` and Node built-ins are external!).
  2. Replace dead `portable:` block in `electron-builder.yml` with `zip` artifact naming (set `win.artifactName: WoozyMail-Portable-${version}-${arch}.${ext}` while keeping `nsis.artifactName: WoozyMail-Setup-${version}-${arch}.${ext}`) and add `packElevateHelper: false` under `nsis:`.
  3. Add a lightweight pre-package guard script (e.g. `node -e "..."` or `Scripts/check-windows-package-inputs.mjs`) invoked by `package:win` (and optionally `package:dir:win`) that fails fast if `resources/bin/WoozyMailBridge.exe` or `resources/icon.ico` is missing, and make `package:dir` pass `--win` (or split `package:dir:win`).
  4. Add `windows/.gitignore` ignoring `node_modules/`, `dist/`, `dist-electron/`, `release/`, and `resources/bin/` (keeping `resources/icon.ico`, `resources/icon.png`, `resources/tray-icon.png` tracked).

#### Issue `PKG-05` [Medium] — Windows Taskbar Overlay Badge & Windows 11 Snap Layouts Watch Item
- **Locations:** `windows/electron/main.ts:387–388, 646–661`.
- **Details:**
  1. `WINDOW_SET_BADGE` (`main.ts:646–661`) sets `app.dock.setBadge(...)` on macOS and tray tooltip text on Windows, but never calls `mainWindow.setOverlayIcon(badgeIcon, description)` on `win32`.
  2. `createMainWindow()` (`main.ts:387–388`) sets `frame: false` + `titleBarStyle: 'hidden'` without `titleBarOverlay`. `docs/windows/PORT-STATUS.md:240` expects Windows 11 Snap Layouts to appear on Maximize hover, which does **not** happen natively with custom HTML caption buttons unless `titleBarOverlay` is enabled (or native `WM_NCHITTEST` `HTMAXBUTTON` is hooked).
- **Fix:** Implement a lightweight canvas/PNG-data-URL `setOverlayIcon` helper on `win32` for `unreadBadgeCount > 0` (clearing with `setOverlayIcon(null, '')` when `0`), and either enable `titleBarOverlay` (matching theme chrome colors via `win.setTitleBarOverlay(...)`) or update the Windows 11 smoke-test note in `PORT-STATUS.md` so expectations match the custom titlebar architecture.

---

## 2. `BridgeServer.swift` & Cross-Target Environment-Variable Audit

### Complete Cross-Platform Environment Variable Inventory

| Env Var | Where Read | Purpose | Status / Issue |
|---|---|---|---|
| `WOOZY_MAIL_LOCAL_LLM_URL` | `BridgeServer.swift:756` | `system.hello` `capabilities.localAi` | **BROKEN MISMATCH (`ENV-01`)** — never read by `WoozyMailLocal`! |
| `WOOZY_LOCAL_AI_URL` | `OpenAICompatibleLocalModel.swift:517` | Local OpenAI-compatible base URL (`off`/`none`/`disabled` disables) | Canonical — missing from `BridgeServer.swift:756` (`ENV-01`) |
| `WOOZY_LOCAL_AI_MODEL` | `OpenAICompatibleLocalModel.swift:531` | Model tag override | OK |
| `WOOZY_LOCAL_AI_API_KEY` | `OpenAICompatibleLocalModel.swift:532` | Optional bearer token (never stored on disk) | OK (secret-scrubbed) |
| `WOOZY_LOCAL_AI_ALLOW_REMOTE` | `OpenAICompatibleLocalModel.swift:533` | Explicit HTTPS remote opt-in | OK |
| `WOOZY_LOCAL_AI_CONTEXT_CHARS` | `OpenAICompatibleLocalModel.swift:536` | Reading budget override | OK |
| `WOOZY_LOCAL_AI_TIMEOUT` | `OpenAICompatibleLocalModel.swift:537` | Request timeout override | OK |
| `WOOZY_MAIL_HOME` | `BridgeServer.swift:51`, `OutlookAccounts.swift:32`, `OpenAICompatibleLocalModel.swift:411` | Override data/config directory | **Windows default-fallback split (`ENV-02`)**: `%LOCALAPPDATA%\WoozyMail` in `BridgeServer` vs `%USERPROFILE%\.woozy-mail` in `OpenAICompatibleLocalModel` & `OutlookAccounts`! |
| `WOOZY_MAIL_CLAUDE` | `ClaudeCLIEngine.swift:27, 38` | Explicit `claude.exe` / `claude.cmd` path | OK (`BridgeServer.swift:320` does not forward `config.environment`) |
| `WOOZY_GOG_PATH` | `GmailAccounts.swift:44, 95`, `GogCalendarSource.swift:658, 707` | Explicit `gog.exe` path | OK (consistent across Gmail & Calendar) |
| `WOOZY_MAIL_TZ` | `Shell.swift:1506` | Timezone override | OK |
| `WOOZY_MAIL_BRIDGE_PATH` | `bridgeHost.ts:141`, `WoozyMailCheck/main.swift:340`, `build-windows.ps1:220`, `windows.yml:96,109` | Explicit `WoozyMailBridge` binary path | OK (missing in `BridgeServerTests.swift:681`) |
| `WOOZY_TODO_DB` | `BridgeServer.swift:65`, `TodoDatabase.swift:30`, `DatabaseCreation.swift:16`, `Plan.swift:684` | SQLite task DB path override | OK |
| `WOOZY_TODO_HOME` | `BridgeServer.swift:78`, `WoozyTodoList.swift:10`, `Plan.swift:682` | Todo home directory override | OK |
| `WOOZY_TODO_ENGINE` | `Engine.swift:136`, `WoozyTodoBridge.swift:34` | `woozyctl` folder override | OK |
| `WOOZY_TODO_ACTOR` | `Engine.swift:289, 518`, `WoozyTodoBridge.swift:133` | Child actor tag (`panel` / `woozy-mail`) | OK |

#### Issue `ENV-01` [High] — `WOOZY_MAIL_LOCAL_LLM_URL` vs `WOOZY_LOCAL_AI_URL` Mismatch & Incomplete `capabilities.localAi` Logic
- **Locations:** `Sources/WoozyMailBridge/BridgeServer.swift:752–757`, `Sources/WoozyMailLocal/OpenAICompatibleLocalModel.swift:511–567`.
- **Details:**
  - `BridgeServer.handleSystemHello` checks `WOOZY_MAIL_LOCAL_LLM_URL != nil`, which does not exist anywhere in `WoozyMailLocal` (which reads `WOOZY_LOCAL_AI_URL`).
  - Simply swapping the string to `WOOZY_LOCAL_AI_URL != nil` still gets two real cases wrong:
    1. `WOOZY_LOCAL_AI_URL=off` / `none` / `disabled` (`OpenAICompatibleLocalModel.swift:518`) would falsely return `capabilities.localAi: true`.
    2. Users relying on `local-ai.json` (`enabled: true`) or zero-config loopback Ollama (`http://127.0.0.1:11434/v1`) would get `capabilities.localAi: false` even when local AI is actively supported!
- **Fix:**
  - Add a public, non-blocking helper in `WoozyMailLocal` (e.g., `LocalModelEngine.supportsLocalAI(environment:homeDir:) -> Bool` or `LocalAIConfig.isEnabled(environment:homeDir:) -> Bool`) that returns `true` on `#if canImport(FoundationModels)`, `false` when `WOOZY_LOCAL_AI_URL` is `off`/`none`/`disabled` or `local-ai.json` has `enabled: false` (or URL fails `LocalAIEndpointPolicy.validate`), and `true` otherwise (since loopback Ollama auto-probe is built in) — or reports `true` whenever local AI is enabled/configured.
  - Call that single source of truth from `BridgeServer.handleSystemHello` using `config.environment` and `config.homeDir`.
  - Add a unit test in `Tests/WoozyMailBridgeTests/BridgeServerTests.swift` verifying `system.hello` `capabilities.localAi` for `WOOZY_LOCAL_AI_URL=http://127.0.0.1:11434/v1` vs `WOOZY_LOCAL_AI_URL=off`.

#### Issue `ENV-02` [High] — Windows `homeDir` / `local-ai.json` Divergence, Unforwarded `config.environment`, & Disconnected Settings UI Local AI Fields
- **Locations:**
  - `Sources/WoozyMailBridge/BridgeServer.swift:50–60, 320`
  - `Sources/WoozyMailLocal/OpenAICompatibleLocalModel.swift:409–417, 511–529`
  - `Sources/WoozyMailLocal/LocalModelEngine.swift:42–48`
  - `Sources/WoozyMailOutlook/OutlookAccounts.swift:31–41`
  - `Sources/WoozyTodoCore/PlatformPaths.swift:39–46`
  - `windows/src/screens/settings/SettingsTabs.tsx:51–53, 1246–1280`
- **Details:**
  1. **`local-ai.json` path mismatch on Windows & `--home` ignored:** `BridgeConfig.defaultHomeDirectory()` resolves to `%LOCALAPPDATA%\WoozyMail` on Windows (or `--home <dir>`). However, `BridgeServer.swift:320` instantiates `LocalModelEngine()` with no arguments, which calls `LocalAIConfig.defaultConfigURL()` reading `$WOOZY_MAIL_HOME/local-ai.json` or `%USERPROFILE%\.woozy-mail\local-ai.json`! A `local-ai.json` placed in `%LOCALAPPDATA%\WoozyMail` (where `mail.db`, `accounts.json`, `settings.json`, `woozy.db`, and `woozy-mail.log` all live) or in `--home <dir>` is silently ignored.
  2. **`BridgeServer.swift:320` drops `config.environment`:** Both `LocalModelEngine()` and `ClaudeCLIEngine()` read `ProcessInfo.processInfo.environment` directly instead of `config.environment`, breaking test isolation when `BridgeConfig(environment: ...)` is injected.
  3. **Settings UI Local AI fields are localStorage-only (`SettingsTabs.tsx:1258, 1274`):** Editing "Local AI endpoint" or "Local AI model" in Settings → Writing only persists to `window.localStorage` (`woozy.localAiEndpoint`, `woozy.localAiModel`) and never updates `WoozyMailBridge` / `local-ai.json`, so the Windows UI controls do not actually reconfigure the Swift `OpenAICompatibleLocalModel` backend!
  4. **Minor env-lookup inconsistency:** `TodoPlatformPaths.environmentValue` (`Sources/WoozyTodoCore/PlatformPaths.swift:42`) and `OutlookAccounts.envValue` (`OutlookAccounts.swift:47`) use unordered `environment.first { ... }` instead of deterministic `environment.keys.sorted().first { ... }` (used by `WoozyMailCore/PlatformPaths.swift:70`), and `OpenAICompatibleLocalModel.swift:425` applies case-insensitive fallback even on case-sensitive POSIX platforms.
- **Fix:**
  1. Add `public convenience init(environment: [String: String], configURL: URL? = nil)` on `LocalModelEngine` (and pass `config.environment` + `config.homeDir.appendingPathComponent("local-ai.json")` from `BridgeServer.swift:320`, falling back to `%USERPROFILE%\.woozy-mail\local-ai.json` if `%LOCALAPPDATA%\WoozyMail\local-ai.json` does not exist so `PORT-STATUS.md:183` also keeps working!).
  2. Pass `findClaudePath: { ClaudeCLIEngine.defaultClaudePath(environment: config.environment) }` from `BridgeServer.swift:320`.
  3. On Windows in `LocalAIConfig.defaultConfigURL(environment:)`, check `$WOOZY_MAIL_HOME`, then `%LOCALAPPDATA%\WoozyMail\local-ai.json` if present, then `%USERPROFILE%\.woozy-mail\local-ai.json`.
  4. Sort keys deterministically in `TodoPlatformPaths.environmentValue` and replace `OutlookAccounts.envValue` / `OpenAICompatibleLocalModel.envLookup` with `PlatformPaths.environmentValue`.
  5. *(Follow-up / Phase 2)* Wire `SettingsTabs.tsx` Local AI endpoint/model changes through `settings.update` (writing non-secret `local-ai.json` via `BridgeFiles.writePrivately` and reloading `OpenAICompatibleLocalModel`), strictly never storing API keys in JSON.

---

## 3. Dual `PlatformGeometry.swift` Audit (`WoozyMailCore` vs `WoozyTodoCore`)

### 3.1 Exhaustive Audit of Every Cross-Platform File Importing Both Modules

Grepped every file across `Sources/` and `Tests/` (excluding macOS-only `WoozyMail`, `WoozyTodo`, `WoozyMailAppTests`, `WoozyTodoAppTests`):

| Target | File Importing Both `WoozyMailCore` & `WoozyTodoCore` | References `CG*` / `FlowGeometry` / `StageGeometry`? | Immediate Swift 6.2 Windows Compile Error? |
|---|---|---|---|
| `WoozyMailTodo` | `Sources/WoozyMailTodo/WoozyTodoBridge.swift` | None | No |
| `WoozyMailTodo` | `Sources/WoozyMailTodo/DatabaseProjects.swift` | None | No |
| `WoozyMailTodo` | `Sources/WoozyMailTodo/WoozyTodoList.swift` | None | No |
| `WoozyMailBridge` | `Sources/WoozyMailBridge/BridgeServer.swift` | None | No |
| `WoozyMailBridge` | `Sources/WoozyMailBridge/CalendarTasksHandlers.swift` | None | No |
| `WoozyMailBridge` | `Sources/WoozyMailBridge/DemoData.swift` | None | No |
| `WoozyMailCheck` | `Sources/WoozyMailCheck/main.swift` | None (`CoreChecks.swift` isolated) | No |
| `WoozyMailTodoTests` | `Tests/WoozyMailTodoTests/WoozyTodoPlanningTests.swift` | None | No |
| `WoozyMailTodoTests` | `Tests/WoozyMailTodoTests/DatabaseProjectsTests.swift` | None | No |
| `WoozyMailTodoTests` | `Tests/WoozyMailTodoTests/TasksImportTests.swift` | None | No |
| `WoozyMailBridgeTests` | `Tests/WoozyMailBridgeTests/BridgeServerTests.swift` | None | No |

*(Note: `Sources/WoozyMailBridge/FlowLayoutSerializer.swift` and `Sources/WoozyMailCheck/CoreChecks.swift` intentionally omit `import WoozyTodoCore` to dodge the ambiguity today.)*

### 3.2 Issue `GEO-01` [High] — Duplicate Incompatible `CG*` Geometry Shims (`WoozyMailCore` vs `WoozyTodoCore`)
- **Locations:** `Sources/WoozyMailCore/PlatformGeometry.swift:1–248` vs `Sources/WoozyTodoCore/PlatformGeometry.swift:1–172`.
- **Why This Still Needs Fixing:**
  1. **Zero-warning macOS trap / instant Windows build break:** Because macOS has `CoreGraphics`, `#if !canImport(CoreGraphics)` is compiled out on macOS. Any future edit to any of the 11 dual-import files above (such as testing `FlowGeometry` or `StageGeometry` inside `BridgeServerTests.swift`) will pass 100% on macOS and **fail Swift 6.2 compilation on Windows** with `error: 'CGFloat' is ambiguous for type lookup in this context` (`WoozyMailCore.CGFloat` vs `WoozyTodoCore.CGFloat`).
  2. **Incompatible nominal types on Windows:** `WoozyMailCore.CGPoint` is `typealias CGPoint = WoozyMailCore.PortablePoint`, whereas `WoozyTodoCore.CGPoint` is a completely separate `struct WoozyTodoCore.CGPoint` (same for `CGSize`, `CGVector`, `CGRect`). Values cannot be passed between `WoozyMailCore` and `WoozyTodoCore` APIs on Windows.
  3. **Behavioral & initializer divergence between the two shims:**

| API | `WoozyMailCore/PlatformGeometry.swift` | `WoozyTodoCore/PlatformGeometry.swift` | CoreGraphics Parity |
|---|---|---|---|
| `CGPoint` / `CGSize` / `CGVector` init | `init()` + `init(x: Double, y: Double)` (no defaults) | `init(x: CGFloat = 0, y: CGFloat = 0)` (allows partial args) | `WoozyTodoCore` is more ergonomic & superset |
| `CGRect.contains(_ rect:)` | `if rect.isNull { return true }` (line 169) | `guard !isNull, !rect.isNull, !rect.isEmpty else { return false }` (line 121) | Apple `CGRectContainsRect(r, CGRectNull)` returns **`false`** (`WoozyMailCore` diverges!) |
| `CGRect.intersects(_ other:)` | Zero-width segments inside `[min, max)` return `true` (lines 194–207) | `guard !isNull, !other.isNull, !isEmpty, !other.isEmpty else { return false }` (line 138) | Divergent edge-case semantics |
| Type availability on macOS | `PortablePoint/Size/Vector/Rect` always compiled (unit-testable on macOS!) | Entire file gated `#if !canImport(CoreGraphics)` (untested on macOS!) | `WoozyMailCore` design is superior for cross-platform testing |

- **Cleanest Zero-Ambiguity Fix (Single Canonical Leaf Target):**
  1. Create a tiny, zero-dependency leaf target **`WoozyGeometry`** at `Sources/WoozyGeometry/PlatformGeometry.swift` (importing only `Foundation`, zero third-party packages).
  2. Put the single canonical `PortablePoint`, `PortableSize`, `PortableVector`, `PortableRect` (always compiled so macOS tests exercise the exact Windows implementation, with default-argument initializers AND unified CoreGraphics-faithful `contains`/`intersects`) plus:
     ```swift
     #if !canImport(CoreGraphics)
     public typealias CGFloat = Double
     public typealias CGPoint = PortablePoint
     public typealias CGSize = PortableSize
     public typealias CGVector = PortableVector
     public typealias CGRect = PortableRect
     #endif
     ```
  3. In `Package.swift`, add `.target(name: "WoozyGeometry")` and add `"WoozyGeometry"` to `dependencies` of BOTH `WoozyMailCore` and `WoozyTodoCore` (keeping `WoozyTodoCore` cleanly decoupled from `WoozyMailCore` so macOS `WoozyTodo` stays standalone!).
  4. Replace `Sources/WoozyMailCore/PlatformGeometry.swift` and `Sources/WoozyTodoCore/PlatformGeometry.swift` with a 2-line re-export:
     ```swift
     // Re-exports shared cross-platform geometry shims so WoozyMailCore and WoozyTodoCore share one CG* type identity on Windows.
     @_exported import WoozyGeometry
     ```
  5. Result: **One single nominal type identity** across all 13 Swift targets on Windows/Linux, zero ambiguity even when importing both `WoozyMailCore` and `WoozyTodoCore` in the same file, zero macOS regression (`CoreGraphics` still authoritative when `canImport(CoreGraphics)` is true), and `WoozyMailCoreTests` continues testing `PortableRect` on macOS!

---

## 4. Windows Subprocess Console Flash & Swift 6.2 Compilation Audit (`Shell.swift` & `Engine.swift`)

### 4.1 Issue `PROC-01` [Critical] — `Sources/WoozyMailCore/Shell.swift` Causes Console Window Flashes on Windows (plus Orphaned Grandchildren & 16 KiB Streaming Buffering)
- **Location:** `Sources/WoozyMailCore/Shell.swift:821–1368` (specifically lines `991–1151`, `1238–1242`, `1289–1348`).
- **Root Cause:**
  - `ProcessSession` on `#else` (Windows & Linux) uses `Foundation.Process` (`let process = Process(); ... try process.run()`, line `991–1041`).
  - `swift-corelibs-foundation`'s Windows `Process.run()` invokes `CreateProcessW` **without `CREATE_NO_WINDOW` (`0x08000000`)**.
  - At runtime: `Woozy Mail.exe` (Electron GUI subsystem, no console) spawns `WoozyMailBridge.exe` with `windowsHide: true` (`CREATE_NO_WINDOW`). When `WoozyMailBridge.exe` subsequently spawns console-subsystem binaries (`gog.exe` every 30 seconds, `claude.exe`, or `node.exe <cli.js>`) via `Foundation.Process` without `CREATE_NO_WINDOW`, Windows allocates and **flashes a visible console window on screen for every single background poll and AI request**.
- **Additional Windows Issues Found in `Shell.swift`:**
  1. **No Job Object process-tree termination (`Shell.swift:1239–1241`):** `process.terminate()` only kills the direct child PID via `TerminateProcess`, leaving grandchildren alive if a timed-out or cancelled tool spawned child helpers.
  2. **16 KiB pipe buffering breaks `StreamingShell` (`Shell.swift:1110`):** `try handle.read(upToCount: 16_384)` on Windows pipes loops internally in Foundation until 16 KiB arrive or EOF (the exact bug already documented and fixed in `Sources/WoozyMailBridge/Transport.swift:294–295`), stalling incremental `onOutput` streaming until EOF!
  3. **`Pipe` double-close / reader-thread race (`Shell.swift:1060–1064, 1291–1315`):** Manually closing child-side `FileHandle` ends after `Foundation.Process.run()` risks double-closing handles already closed by `swift-corelibs-foundation`; and `forceCloseOpenPipes()` resolves the continuation immediately after a single `CancelSynchronousIo` without waiting for reader threads to unwind.
- **WinSDK Compilation Check on Existing `Shell.swift`:** All currently referenced WinSDK APIs (`HANDLE`, `DuplicateHandle`, `GetCurrentProcess`, `GetCurrentThread`, `DWORD`, `DUPLICATE_SAME_ACCESS`, `CloseHandle`, `CancelSynchronousIo`) and `Synchronization.Mutex` compile cleanly under Swift 6.2 on Windows.
- **Fix (Replace Windows `ProcessSession` Backend with Native Win32 `CreateProcessW`, Mirroring `Engine.swift`):**
  1. Split `#if canImport(Darwin)` / `#elseif os(Windows)` / `#else` (Linux) in `Shell.swift`.
  2. On `#elseif os(Windows)`, implement `ProcessSession` directly using Win32 `CreateProcessW`:
     - `creationFlags = DWORD(CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT)`.
     - Create inheritable stdout/stderr anonymous pipes (`CreatePipe` + `SetHandleInformation` clearing `HANDLE_FLAG_INHERIT` on parent ends) and either an inheritable stdin pipe or `CreateFileW("NUL", ...)` when `stdinData == nil`.
     - Populate `STARTUPINFOW` with `STARTF_USESTDHANDLES` (`hStdInput`, `hStdOutput`, `hStdError`).
     - Attach child process to an anonymous Win32 Job Object (`CreateJobObjectW` + `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`) via `AssignProcessToJobObject` before `ResumeThread` (calling `TerminateJobObject` + `TerminateProcess` on timeout or cancellation).
     - Preserve `WindowsBatchDefense.resolve(...)` and quote `[resolvedExecutable] + resolvedArguments` via MSVCRT `CommandLineToArgvW` rules (`quoteWindowsArgument`, zero shell invocation, strictly honoring `CONTRACT.md`!). Pass `lpApplicationName = resolvedExecutable` and `lpCurrentDirectory = workingDirectory?.nativeFilePath` (when non-nil) and an ordinal-sorted UTF-16 environment block (supporting both `replaceEnvironment: true` for Claude CLI and `WindowsEnvironment.merged(...)` otherwise).
     - Read stdout/stderr with raw Win32 `ReadFile` (immediate non-accumulating chunks for true `StreamingShell` support!) and write stdin with raw Win32 `WriteFile`, letting each worker thread own and close its pipe handle on exit after `CancelSynchronousIo` so `CloseHandle` can never deadlock!
     - Wait for child exit on a lightweight waiter thread (`WaitForSingleObject(childProcess, INFINITE)` + `GetExitCodeProcess`) posting back onto `queue`.

### 4.2 Issue `PROC-02` [Medium] — `Sources/WoozyTodoCore/Engine.swift` Already Prevents Console Flashes (`CREATE_NO_WINDOW`), with 4 Hardening Items
- **Location:** `Sources/WoozyTodoCore/Engine.swift:103–132, 420–724`.
- **Verification Result:**
  - **Console Flash:** **SAFE.** Line `608` passes `DWORD(CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT)`, sets `STARTF_USESTDHANDLES` with `NUL` stdin/stderr, and attaches an anonymous Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`, lines `580–590, 650–652`) before `ResumeThread`.
  - **Swift 6.2 WinSDK Compilation:** **CLEAN.** All types and calls (`SECURITY_ATTRIBUTES`, `CreatePipe`, `SetHandleInformation`, `CreateFileW`, `INVALID_HANDLE_VALUE`, `CreateJobObjectW`, `JOBOBJECT_EXTENDED_LIMIT_INFORMATION`, `SetInformationJobObject`, `STARTUPINFOW`, `PROCESS_INFORMATION`, `CreateProcessW`, `AssignProcessToJobObject`, `ResumeThread`, `DuplicateHandle`, `ReadFile`, `WaitForSingleObject`, `TerminateJobObject`, `TerminateProcess`, `GetExitCodeProcess`, `CancelSynchronousIo`, `CloseHandle`) match Swift 6.2 WinSDK signatures cleanly under Swift 5 language mode (`Package.swift:186`).
- **4 Minor Hardening Items to Address:**
  1. **Potential `CloseHandle` deadlock if pipe drain times out (`Engine.swift:551–554, 704–721`):** If both 0.5s `CancelSynchronousIo` retries time out (e.g., if `AssignProcessToJobObject` failed and a grandchild holds stdout open), `defer` calls `CloseHandle(outRead)` on the caller thread while `readerThread` is still blocked in `ReadFile(outRead, ...)`, which deadlocks `CloseHandle` on Windows. Fix: transfer `outRead` ownership to `readerThread`'s `defer { _ = CloseHandle(readHandleForThread) }` once `readerThread.start()` succeeds (clearing `activeRead = nil`).
  2. **Locale-sensitive env-block sort (`Engine.swift:520`):** `merged.sorted { $0.key.caseInsensitiveCompare($1.key) == .orderedAscending }` is locale-sensitive; Win32 `CREATE_UNICODE_ENVIRONMENT` expects ordinal case-insensitive Unicode code-unit ordering (`$0.key.compare($1.key, options: [.caseInsensitive, .literal]) == .orderedAscending`) and skipping empty keys.
  3. **Hardcoded `C:\Windows\py.exe` (`Engine.swift:126`):** Derive from `TodoPlatformPaths.environmentValue("SystemRoot", in: environment) ?? "C:\\Windows"` instead of assuming `C:`.
  4. **CWD search on bare `"python.exe"` fallback (`Engine.swift:128, 609, 630`):** When `python` has no path separator, `CreateProcessW(nil, ...)` searches the current working directory before `Path`. If `defaultPython` cannot resolve a real executable, return an error cleanly rather than falling back to an unqualified `"python.exe"`.

---

## 5. Build Scripts, CI Workflow & C Shim Audit (`Scripts/build-windows.ps1`, `.github/workflows/windows.yml`, `Package.swift`)

### 5.1 Issue `CI-01` [Critical] — Missing `_FoundationICU.dll`, Wrong Directory Precedence, `Testing.dll` Leak, and Silent 0-DLL Success
- **Locations:** `Scripts/build-windows.ps1:87–155` and `.github/workflows/windows.yml:127–165`.
- **Root Cause & Impact:**
  1. **Missing `_FoundationICU.dll` (Guaranteed clean-PC startup crash):** Both scripts filter DLLs using:
     ```powershell
     if ($name -match '^(swift|Foundation|dispatch|BlocksRuntime|icu|zlib|libxml2|libcurl|_InternalSwiftScan|Synchronization|Testing)')
     ```
     In Swift 6.0–6.2 on Windows, `FoundationInternationalization.dll` directly imports **`_FoundationICU.dll`**, whose filename starts with `_Foundation` (matching neither `^Foundation` nor `^icu`). It is **never copied** into `windows\resources\bin\`, causing `WoozyMailBridge.exe` to fail immediately with `0xC0000135` (`STATUS_DLL_NOT_FOUND`) on clean Windows 10/11 PCs and Windows Sandbox!
  2. **Toolchain copies shadow `Runtimes` copies:** Both scripts append `$toolchainBin` (`Toolchains\<ver>\usr\bin`) **before** `Runtimes\<ver>\usr\bin`. In `build-windows.ps1:136`, `$seen.Add($name)` keeps the first copy found — meaning compiler-toolchain DLLs shadow the redistributable `Runtimes` DLLs!
  3. **Non-runtime DLLs bundled needlessly:** The regex matches `Testing` (`Testing.dll`, test-only) and `_InternalSwiftScan` (compiler-only), inflating the installer.
  4. **Silent 0-DLL pass:** Neither script fails if `$copied -eq 0` or if mandatory runtime DLLs (`swiftCore.dll`, `FoundationEssentials.dll`, `FoundationInternationalization.dll`, `_FoundationICU.dll`, `dispatch.dll`, `BlocksRuntime.dll`, `libcurl.dll`, `zlib1.dll`) are absent from `windows\resources\bin\`.
  5. **MSVC Runtime (`vcruntime140.dll`, `vcruntime140_1.dll`, `msvcp140.dll`) watch item:** Clean Windows Sandbox images do not include the VC++ 2015–2022 Redistributable by default. Either document/check VC++ Redistributable prerequisites in NSIS (`nsis/installer.nsh`) or bundle the MSVC redistributable DLLs (from `VCToolsRedistDir`) alongside `WoozyMailBridge.exe` if licensed for distribution, and run `dumpbin /dependents` verification in CI/local builds!
- **Fix:**
  1. Search `Runtimes\<ver>\usr\bin` **FIRST** (preferring the version directory matching `swift --version` if multiple Swift toolchains are installed), copying **all `*.dll`** from `Runtimes\...\usr\bin` except test-only DLLs (`^(Testing|XCTest|swift-testing)`).
  2. Only fall back to `$toolchainBin` for runtime DLLs not already found in `Runtimes`, using a corrected regex:
     ```powershell
     '^(swift|Foundation|_FoundationICU|dispatch|BlocksRuntime|icu|zlib|libxml2|libcurl|Synchronization)'
     ```
  3. Add a hard post-copy assertion in BOTH `build-windows.ps1` and `.github/workflows/windows.yml` that throws/exits non-zero if `swiftCore.dll`, `FoundationEssentials.dll`, `FoundationInternationalization.dll`, `_FoundationICU.dll`, `dispatch.dll`, or `BlocksRuntime.dll` is missing from `windows\resources\bin\`.
  4. If `dumpbin` is available on `Path` (always true under VS Developer PowerShell & `compnerd/gha-setup-vsdevenv`), verify every non-Windows-system DLL listed by `dumpbin /dependents` for `WoozyMailBridge.exe` exists in `windows\resources\bin\` (or warn explicitly for `VCRUNTIME140*.dll`/`MSVCP140.dll`).

### 5.2 Issue `CI-02` [High] — PowerShell `Set-StrictMode -Version Latest` & Array-Output Pitfalls
- **Locations:** `Scripts/build-windows.ps1:52, 69–72, 113, 205` and `.github/workflows/windows.yml:95, 108, 117, 132, 137`.
- **Concrete Pitfalls Verified:**
  1. **Array `.Trim()` crash (`build-windows.ps1:205`, `windows.yml:95, 108, 117`):**
     ```powershell
     $SwiftBinDir = (Push-Location $RepoRoot; try { (swift build -c $SwiftConfig --show-bin-path).Trim() } finally { Pop-Location })
     ```
     If `swift build --show-bin-path` prints >1 line (e.g., any SwiftPM notice or blank line), PowerShell captures `Object[]`, and `.Trim()` immediately throws `MethodInvocationException: [System.Object[]] does not contain a method named 'Trim'`. It also never checks `$LASTEXITCODE`.
     - **Fix:** Extract a helper `Get-SwiftBinPath -Config $SwiftConfig -RepoRoot $RepoRoot` that captures output lines, checks `$LASTEXITCODE -ne 0`, filters non-empty lines, and takes `($lines | Select-Object -Last 1).Trim()`.
  2. **Unguarded nested `Split-Path -Parent` (`build-windows.ps1:113`, `windows.yml:137`) & `.Source` on null (`windows.yml:132`):**
     - Calling `Split-Path -Parent` on an empty string throws `ParameterArgumentValidationErrorEmptyStringNotAllowed` when `$ErrorActionPreference = "Stop"`. Guard each parent step (just like `build-windows.ps1:102–105` already does for `$toolchainBin`), and check `if ($swiftcCmd)` before reading `.Source` in `windows.yml:132`.
  3. **Uninitialized `$LASTEXITCODE` under `Set-StrictMode -Version Latest` (`build-windows.ps1:69–72`):**
     - Initialize `$global:LASTEXITCODE = 0` before `& $Executable @Arguments` inside `Invoke-Checked` so `$LASTEXITCODE` is never stale or unset under `StrictMode`.

### 5.3 Issue `CI-03` [Medium] — `CSQLite`/`CWinSecurity` Handling, `sqlite3ext.h` Modulemap Hazard, Release+Debug Double Build, Missing Icon Pre-Check, & Stale CI Paths
- **Locations:** `Package.swift:141–158`, `Sources/CSQLite/include/module.modulemap:1–5`, `Scripts/build-windows.ps1:186–215, 258–278`, `.github/workflows/windows.yml:37, 49–79, 195–216`, `Tests/WoozyMailBridgeTests/BridgeServerTests.swift:681–684`, `Sources/WoozyMailCheck/main.swift:354`.
- **Findings:**
  1. **Target Name Audit:** All 11 Swift library targets (`WoozyMailCore`, `WoozyMailGmail`, `WoozyMailOutlook`, `WoozyMailIMAP`, `WoozyMailClaude`, `WoozyMailLocal`, `WoozyMailCalendar`, `WoozyMailEvents`, `WoozyMailTodo`, `WoozyMailService`, `WoozyTodoCore`), 2 executables (`WoozyMailBridge`, `WoozyMailCheck`), and 12 test targets match `Package.swift` 100% — **zero stale target names**.
  2. **`CSQLite` & `CWinSecurity` explicit verification & modulemap cleanup:**
     - Neither `build-windows.ps1` nor `windows.yml` explicitly builds `CWinSecurity` and `CSQLite` first (building them first gives immediate, unambiguous C/WinSDK compiler errors instead of burying them inside Swift dependent targets).
     - `Sources/CSQLite/include/module.modulemap:3` exports `header "sqlite3ext.h"` alongside `header "sqlite3.h"`. Verified via `swiftc -Xcc -ISources/CSQLite/include -typecheck` that Swift's Clang importer still imports `sqlite3_*` functions cleanly (skipping non-constant `sqlite3_api->*` macros), **however** any C unit importing `CSQLite` as a module without `-DSQLITE_CORE` would get broken `sqlite3_api->*` macro redefinitions. **Fix:** Remove `header "sqlite3ext.h"` from `Sources/CSQLite/include/module.modulemap` (keep only `header "sqlite3.h"`).
     - `Package.swift:153` attaches `.linkedLibrary("swiftCore", .when(platforms: [.windows, .wasi]))` to pure-C target `CSQLite` — redundant because Swift targets link `swiftCore` automatically; verify on first Windows build and remove if unnecessary.
  3. **Double compilation in `Scripts/build-windows.ps1:215`:** Running default `.\Scripts\build-windows.ps1` (`-Configuration Release`) builds all targets + 9.5 MB `sqlite3.c` in Release (Step 2), then runs `swift test` without `-c $SwiftConfig` (Step 3), recompiling everything a second time from scratch in Debug. Either pass `-c $SwiftConfig` (note: `@testable import` works in Debug only unless Release testing is enabled, so instead build Debug + `swift test` first when `-Configuration Debug`, or document/flag `-TestConfiguration` explicitly).
  4. **Missing icon pre-flight check:** Neither `build-windows.ps1` nor `windows.yml` verifies `windows\resources\icon.ico`, `icon.png`, and `tray-icon.png` exist before running `electron-builder`.
  5. **Stale `windows/dist/*.exe|msi|zip` upload/summary globs & `if-no-files-found: warn`:**
     - `.github/workflows/windows.yml:208–215` and `build-windows.ps1:271` scan `windows/dist/` for `.exe`/`.msi`/`.zip`, but `windows/dist/` is strictly Vite's renderer output; packaged artifacts only land in `windows/release/`.
     - `.github/workflows/windows.yml:215` uses `if-no-files-found: warn`, allowing CI to stay green even if `electron-builder` produced no installer! Change to `if-no-files-found: error` and keep only `windows/release/*.exe` and `windows/release/*.zip`.
     - `.github/workflows/windows.yml:37` uses mutable `compnerd/gha-setup-vsdevenv@main` (pin to a release tag/SHA) and lines `49–57` cache `.build/checkouts` / `.build/repositories` (empty on Windows since `packageDependencies = []`).
  6. **Windows symlink-less test skip risk:** `Tests/WoozyMailBridgeTests/BridgeServerTests.swift:681–684` and `Sources/WoozyMailCheck/main.swift:354` only check `.build/debug/` and `.build/release/`, omitting `.build/x86_64-unknown-windows-msvc/debug|release` (and `WOOZY_MAIL_BRIDGE_PATH` in `BridgeServerTests.swift`). On Windows hosts without Developer Mode symlinks, `liveSubprocessHandlesInteractiveStdioWhileStdinRemainsOpen` could silently early-return!

---

## 6. Actionable Phase 2 Fix Checklist (Ordered by Priority)

### P0 — Must Fix Before First Live Windows 11 Build & Installer Run
- [ ] **`CI-01` — Fix Swift runtime DLL bundling in `Scripts/build-windows.ps1` and `.github/workflows/windows.yml`:**
  - Prioritize `Runtimes\...\usr\bin\*.dll` (excluding `Testing*`/`XCTest*`) before `$toolchainBin`.
  - Include `_FoundationICU` in the fallback regex (`^(swift|Foundation|_FoundationICU|dispatch|BlocksRuntime|icu|zlib|libxml2|libcurl|Synchronization)`).
  - Fail the build if `$copied -eq 0` or if `swiftCore.dll`, `FoundationEssentials.dll`, `FoundationInternationalization.dll`, `_FoundationICU.dll`, `dispatch.dll`, or `BlocksRuntime.dll` is missing from `windows\resources\bin\`.
  - Add optional `dumpbin /dependents` verification when `dumpbin` is available, and document/check MSVC `vcruntime140*.dll` / VC++ Redistributable.
- [ ] **`PROC-01` — Eliminate Windows console flashes in `Sources/WoozyMailCore/Shell.swift`:**
  - Replace `Foundation.Process` on `#elseif os(Windows)` with native Win32 `CreateProcessW` using `CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT`, `STARTUPINFOW` (`STARTF_USESTDHANDLES`), `NUL` stdin when `stdinData == nil`, anonymous Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`), MSVCRT `CommandLineToArgvW` argument quoting + `WindowsBatchDefense.resolve`, raw `ReadFile`/`WriteFile` pipe threads with thread-owned handle cleanup and `CancelSynchronousIo`, and `WaitForSingleObject` exit tracking.
- [ ] **`PKG-01` — Generate native Windows icon assets & wire them cleanly:**
  - Generate from `Assets/AppIcon-1024.png`:
    - `windows/resources/icon.ico` (`16, 24, 32, 48, 64, 128, 256`px RGBA frames)
    - `windows/resources/icon.png` (`256×256` RGBA PNG)
    - `windows/resources/tray-icon.png` (`32×32` RGBA PNG)
  - Update `windows/electron-builder.yml` (`win.icon`, `nsis.installerIcon/uninstallerIcon/installerHeaderIcon`, `extraResources` → `icons/`).
  - Update `windows/electron/main.ts` to split `resolveWindowIcon()` and `resolveTrayIcon()` (using `.ico` natively on `win32` without hard-resizing to 16×16, and dropping the dead `../resources/AppIcon-1024.png` candidate).

### P1 — High-Priority Parity, Packaging & Reliability Fixes
- [ ] **`PKG-02` — Pass resolved icon to `Notification` (`windowsPlatform.ts:589`) and `TodoBarWindow` (`todoBarWindow.ts:199`).**
- [ ] **`PKG-03` — Fix `BridgeHost.resolveBridgeBinary` dev-mode precedence & `buildChildEnv` `Path`/`PATH` deduplication (`windows/electron/bridgeHost.ts`)** + add Vitest coverage.
- [ ] **`PKG-04` — Clean up `electron-builder.yml`, `windows/package.json`, and `windows/.gitignore`:**
  - Move `lucide-react`, `react`, `react-dom` to `devDependencies` (reclaiming ~41 MB from `app.asar`).
  - Fix dead `portable:` key → consistent `zip` artifactName (`WoozyMail-Portable-${version}-${arch}.${ext}`) and set `nsis.packElevateHelper: false`.
  - Add pre-package validation ensuring `windows/resources/bin/WoozyMailBridge.exe` and `windows/resources/icon.ico` exist before `electron-builder` runs; align `package:dir` with `--win`.
  - Add `windows/.gitignore` ignoring `node_modules/`, `dist/`, `dist-electron/`, `release/`, `resources/bin/` while tracking `resources/icon.ico`, `resources/icon.png`, `resources/tray-icon.png`.
- [ ] **`ENV-01` — Align `BridgeServer.handleSystemHello` `capabilities.localAi` (`Sources/WoozyMailBridge/BridgeServer.swift:756`)** to `WOOZY_LOCAL_AI_URL` + `local-ai.json` / `off` handling via a shared helper on `WoozyMailLocal`, and add unit test coverage.
- [ ] **`ENV-02` — Unify Windows `local-ai.json` lookup (`%LOCALAPPDATA%\WoozyMail` + `--home` + `%USERPROFILE%\.woozy-mail` fallback)**, pass `config.environment` + `config.homeDir` into `LocalModelEngine` and `ClaudeCLIEngine` from `BridgeServer.swift:320`, standardize deterministic case-insensitive env lookups, and wire `SettingsTabs.tsx` Local AI fields to the bridge.
- [ ] **`GEO-01` — Consolidate dual `PlatformGeometry.swift` into shared leaf target `WoozyGeometry`** with harmonized CoreGraphics `CGRect` semantics and `@_exported import WoozyGeometry` from both `WoozyMailCore` and `WoozyTodoCore`.
- [ ] **`CI-02` — Fix PowerShell strict-mode & array `.Trim()` crashes** in `Scripts/build-windows.ps1` and `.github/workflows/windows.yml` (`Get-SwiftBinPath` helper, guarded `Split-Path`, initialized `$global:LASTEXITCODE = 0`).

### P2 — Medium-Priority Hardening & Polish
- [ ] **`PROC-02` — Harden `Sources/WoozyTodoCore/Engine.swift`:** transfer `outRead` ownership to `readerThread` (prevent `CloseHandle` deadlock on timeout), sort env block with ordinal `[.caseInsensitive, .literal]`, derive `py.exe` from `SystemRoot`, and avoid bare `"python.exe"` `lpApplicationName = nil` CWD lookup.
- [ ] **`CI-03` — Clean up C shims & CI:** remove `header "sqlite3ext.h"` from `Sources/CSQLite/include/module.modulemap`, explicitly build `CWinSecurity` & `CSQLite` first in `build-windows.ps1` and `windows.yml`, verify `windows/resources/icon.*` pre-package, remove stale `windows/dist/*.exe` upload globs, change `if-no-files-found: error`, pin `gha-setup-vsdevenv`, and add `.build/x86_64-unknown-windows-msvc/{debug,release}` + `WOOZY_MAIL_BRIDGE_PATH` fallback in `BridgeServerTests.swift` and `WoozyMailCheck/main.swift`.
- [ ] **`PKG-05` — Add Windows taskbar `setOverlayIcon` unread badge in `main.ts:646–661`** and reconcile Windows 11 Snap Layouts behavior (`titleBarOverlay` vs custom caption buttons).

---

## 7. Compliance & Non-Regression Verification
- **Phase 1 Read-Only Rule:** Zero source files modified; only `docs/windows/qa-windows-packaging.md` written.
- **Worktree Isolation:** All inspections and report output stayed strictly inside `/Users/ethanwu/Developer/woozy-mail-windows-port` (`feat/windows-port`); `/Users/ethanwu/Developer/woozy-mail` untouched.
- **`CONTRACT.md` & `SECURITY.md` Invariants:** Every proposed fix preserves zero-shell argument arrays (including MSVCRT quoting on Win32 `CreateProcessW`), explicit-user-action-only mutations, `mail.delete`/`mail.trash` refusal (`-32022`), zero plaintext secrets on disk/logs, TLS 1.2+ OS trust, and Electron `contextIsolation: true` / `nodeIntegration: false` / `sandbox: true`.
- **macOS Compatibility:** All proposed Swift fixes (`WoozyGeometry`, `#elseif os(Windows)` `Shell.swift`, `LocalModelEngine` init) preserve 100% macOS `CoreGraphics`, `FoundationModels`, `Sparkle`, and `swift build` compatibility.
