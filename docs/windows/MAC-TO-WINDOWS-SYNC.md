<!-- Architecture, CLI reference, Swift Windows portability rules, and contributor playbook for Woozy Mail's permanent Mac-to-Windows Parity Engine and unified release pipeline. -->
# Mac-to-Windows Sync & Parity Engine

Woozy Mail is engineered as a **single-repo, dual-platform desktop app**: every shared Swift backend change flows straight into Windows automatically, and a permanent zero-dependency **Parity Engine** guards version lockstep, Swift Windows portability, 20-theme parity, JSON-RPC contract parity, Windows-native copy, and Mac → Windows UI drift on every PR and release.

---

## 1. Architecture: How Future Mac Edits Flow to Windows

```text
                        Scripts/version.sh  (Single Source of Truth)
                                 │
                   Scripts/sync-version.mjs (atomic, npm ci-safe)
                                 ▼
              windows/package.json + windows/package-lock.json
                                 │
┌────────────────────────────────┴────────────────────────────────────────────┐
│                           Shared Swift 6.2 Core                             │
│  WoozyGeometry · WoozyMailCore · Gmail · Outlook · IMAP · Claude · Local    │
│  Calendar · Events · Todo · Service · WoozyTodoCore · Bridge · Check        │
│                                                                             │
│  Compiles natively on macOS AND Windows (guarded by Check 2 in CI)          │
└───────────────┬─────────────────────────────────────────┬───────────────────┘
                │ direct Swift import                     │ NDJSON JSON-RPC 2.0 (stdio)
                ▼                                         ▼
  macOS Native UI (SwiftUI/AppKit)           Windows Desktop Shell (Electron + React)
  - Sources/WoozyMail/*.swift                - windows/src/** + windows/electron/**
  - Sources/WoozyTodo/**/*.swift             - 20-Theme MailInk Engine (WCAG >= 4.5:1)
                │                                         ▲
                └────────── parity/manifest.json ─────────┘
                     Mapped 1:1 & audited by Check 3–6
```

| Layer | Where It Lives | How Mac Changes Reach Windows | Automated Guard |
|---|---|---|---|
| **Version** | `Scripts/version.sh` | `Scripts/sync-version.mjs` syncs `windows/package.json` & `windows/package-lock.json` (also invoked automatically by `Scripts/release.sh`) | Check 1 (`version-lockstep`) & `sync-version.mjs --check` |
| **Core, Providers, AI, Storage, Bridge** | 12 Swift library targets + `WoozyMailBridge` + `WoozyMailCheck` + `CWinSecurity` / `CSQLite` | **Automatic** — compiled from the exact same `.swift` files on Windows (`windows-latest` CI & `Scripts/build-windows.ps1`) | Check 2 (`swift-portability`) + Windows Swift 6.2 CI |
| **Themes (all 20)** | `Sources/WoozyMail/*Theme.swift` ↔ `windows/src/theme/*` | Port tokens to `themesCore.ts` / `themesStyle.ts` / `themesSignature.ts` and register in `parity/manifest.json` | Check 3 (`theme-parity`) |
| **Bridge JSON-RPC API** | `Sources/WoozyMailBridge/BridgeServer.swift` ↔ `windows/src/bridge/client.ts` | Add handler in `WoozyMailBridge`, typed call in `client.ts`, offline mirror in `demoFallback.ts` | Check 4 (`bridge-rpc-parity`) + `-32022` safety check |
| **Windows UI Copy** | `windows/src/screens/` & `windows/src/components/` | Use Windows-native shortcuts & terminology (`Ctrl`, `Alt`, `Explorer`, `Windows Credential Manager`) | Check 5 (`windows-copy-leaks`) |
| **macOS UI Screens** | `Sources/WoozyMail/*.swift` & `Sources/WoozyTodo/**/*.swift` | Look up exact Windows counterpart(s) in `parity/manifest.json` and update together | Check 6 (`ui-drift-mapper`) in PRs & Job Summary |
| **Installers & Releases** | `Scripts/release.sh` + `.github/workflows/windows.yml` | Publishing a Mac `v*` GitHub Release automatically builds & attaches Windows `.exe` + `.zip` assets to that same release | `.github/workflows/windows.yml` (`release: [published]`) |

---

## 2. Version Lockstep (`Scripts/sync-version.mjs`)

`Scripts/version.sh` is the single canonical version file (`VERSION=0.14.3`, `BUILD=30`).

### Commands
```sh
# Check whether windows/package.json & windows/package-lock.json match Scripts/version.sh (exits 1 on drift)
node Scripts/sync-version.mjs --check

# Sync windows/package.json and windows/package-lock.json (root version + packages[""].version) atomically
node Scripts/sync-version.mjs

# Machine-readable JSON output (works with or without --check)
node Scripts/sync-version.mjs --check --json

# Convenience npm script from inside windows/
cd windows && npm run sync:version
```

### Guarantees
- **Zero external dependencies** (Node 22+ built-ins only).
- **Atomic writes** via sibling temp file + `fsync` + `rename` with brief retry on Windows `EPERM`/`EBUSY` handles.
- **100% `npm ci` lockfile consistency**: preserves exact JSON indentation/EOL and updates both `windows/package-lock.json` root `version` and `packages[""].version`, touching zero dependency entries.
- **Release rollback safety**: `Scripts/release.sh` invokes `node Scripts/sync-version.mjs` right after updating `Scripts/version.sh` and restores all three files on error.

---

## 3. Automated Parity Engine (`Scripts/check-parity.mjs`)

Zero-dependency Node 22 ESM linter executing **6 parity & portability gates** in under a second:

```sh
# Run locally (human-readable output)
node Scripts/check-parity.mjs

# Run with Mac->Windows UI drift analysis against main
node Scripts/check-parity.mjs --diff-base origin/main

# Output GitHub-Flavored Markdown (used in $GITHUB_STEP_SUMMARY and PR comments)
node Scripts/check-parity.mjs --diff-base origin/main --markdown

# Output structured JSON
node Scripts/check-parity.mjs --diff-base origin/main --json

# Optional strict mode: also exit non-zero if Check 6 detects un-ported Mac UI drift
node Scripts/check-parity.mjs --diff-base origin/main --strict-drift

# Convenience npm script from inside windows/
cd windows && npm run parity:check
```

### The 6 Checks

1. **Check 1 — Version Lockstep (`version-lockstep`) [FAIL GATE]**
   - Verifies `Scripts/version.sh` `VERSION=` matches `windows/package.json` `version`, `windows/package-lock.json` root `version`, and `windows/package-lock.json` `packages[""].version`.
   - **Fix:** run `node Scripts/sync-version.mjs`.

2. **Check 2 — Shared Swift Backend Cross-Platform Portability (`swift-portability`) [FAIL GATE]**
   - Scans every `.swift` file across all 14 Swift backend targets listed in `parity/manifest.json` (`WoozyGeometry`, `WoozyMailCore`, `WoozyMailGmail`, `WoozyMailOutlook`, `WoozyMailIMAP`, `WoozyMailClaude`, `WoozyMailLocal`, `WoozyMailCalendar`, `WoozyMailEvents`, `WoozyMailTodo`, `WoozyMailService`, `WoozyTodoCore`, `WoozyMailBridge`, `WoozyMailCheck`) using a comment/string-stripping `#if`/`#elseif`/`#else`/`#endif` stack evaluator.
   - **FAILS** if any file compiled on Windows has:
     - Unguarded Apple-only imports (`Security`, `Network`, `AppKit`, `SwiftUI`, `CoreGraphics`, `Darwin`, `Carbon`, `CryptoKit`, `UniformTypeIdentifiers`, `CoreServices`, `FoundationModels`) outside `#if canImport(...)` / `#if os(macOS)` / `#if !os(Windows)`.
     - Unguarded `import FoundationNetworking` (breaks macOS builds unless inside `#if canImport(FoundationNetworking)`).
     - References to `URLSession`, `URLRequest`, `HTTPURLResponse`, or `URLProtocol` in Windows-compiled code without `#if canImport(FoundationNetworking) import FoundationNetworking #endif`.
   - **WARNS** if Windows-compiled code uses `Data.write(..., options: .atomic)` instead of `PlatformPaths.writeAtomically` / Win32 `CreateFileW` + `MoveFileExW`.

3. **Check 3 — 20-Theme Parity (`theme-parity`) [FAIL GATE]**
   - Parses all `Sources/WoozyMail/*Theme.swift` definitions + `Theme.all` in `Sources/WoozyMail/Theme.swift`, parses all Windows theme definitions in `windows/src/theme/themes{Core,Style,Signature}.ts` + `THEMES` in `windows/src/theme/themes.ts`, and cross-checks both sets against `parity/manifest.json`.
   - **FAILS** if any theme ID is missing on either platform or in `parity/manifest.json`.

4. **Check 4 — Bridge RPC Parity & Safety Refusals (`bridge-rpc-parity`) [FAIL GATE]**
   - Parses every `case "<method>":` in `Sources/WoozyMailBridge/BridgeServer.swift` and every RPC call in `windows/src/bridge/client.ts`.
   - **FAILS** if:
     - Any RPC method called by `windows/src/bridge/client.ts` is not implemented in `WoozyMailBridge` (zero dangling RPCs).
     - `mail.delete` or `mail.trash` is NOT explicitly refused with `BridgeRPCError.safetyViolation` (`-32022` verified in `Protocol.swift`) in `WoozyMailBridge` or lacks defense-in-depth refusal in `windows/src/bridge/client.ts`.

5. **Check 5 — Windows UI macOS-Copy Leak Check (`windows-copy-leaks`) [FAIL GATE]**
   - Scans all non-test `.ts`/`.tsx` files under `windows/src/screens/` and `windows/src/components/` after stripping JS/TS/JSX comments.
   - **FAILS** if any user-facing code leaks `⌘`, `⌥`, `Applications folder`, `Keychain Access`, or `Finder` (add `// parity-allow-macos-copy` on a line only for explicit cross-platform migration copy).

6. **Check 6 — Mac → Windows UI Drift Mapper (`ui-drift-mapper`) [INTEGRITY GATE + DRIFT REPORT]**
   - Always validates that every path referenced in `parity/manifest.json` exists on disk (fails on broken paths) and warns if any file under `Sources/WoozyMail/` or `Sources/WoozyTodo/` is missing from `parity/manifest.json`.
   - When `--diff-base <git-ref>` is passed, inspects every changed `Sources/WoozyMail/*.swift` and `Sources/WoozyTodo/**/*.swift` file alongside its exact mapped `windows/` counterpart(s) and reports whether those Windows files were updated in the same diff (`✅ Updated in diff`, `⚠️ Drift`, `➖ macOS-only`, or `⚠️ Unmapped`), plus summarizes auto-shared Swift backend changes.

---

## 4. Swift 6.2 Windows Portability Reference

Keep these verified Windows Swift 6.2 (`swift-corelibs-foundation` / WinSDK) rules in mind whenever editing shared targets:

| Trap | Required Cross-Platform Pattern |
|---|---|
| `Foundation` on Windows exports `CGFloat`, `CGPoint`, `CGSize`, `CGRect` (not `CGVector`) | Never redeclare those 4 types; import `WoozyGeometry` (re-exported by `WoozyMailCore` & `WoozyTodoCore`). |
| `NSNumber(value: 0)` / `NSNumber(value: 1)` match `is Bool` on Windows | Check `type(of: value) == Bool.self` and `NSNumber.objCType` (`"B"` / `"c"`) before coercing untyped JSON values. |
| `URLSession` / `URLRequest` / `HTTPURLResponse` live in `FoundationNetworking` on Windows | Always include `#if canImport(FoundationNetworking) import FoundationNetworking #endif` and bridge `dataTask` when `async data(for:)` is unavailable. |
| `Data.write(to:options:.atomic)` leaves `.dat.nosync*` or throws Win32 Error 32 on Windows | Use `PlatformPaths.writeAtomically(_:to:privatePermissions:)` (`CreateFileW` + `FlushFileBuffers` + `MoveFileExW` with brief retry on `ERROR_SHARING_VIOLATION` / `ERROR_ACCESS_DENIED`). |
| `URLProtocol.client?.urlProtocol(self, wasRedirectedTo:)` hits `fatalError` on Windows | Do not rely on `URLProtocol` redirect callbacks in Windows-compiled code or tests. |
| `SCHANNEL_USE_BLACKLISTS` requires `UNICODE_STRING` | Always `#include <subauth.h>` before `#include <schannel.h>` in `Sources/CWinSecurity/include/CWinSecurity.h`. |
| Subprocess console flashes & `cmd.exe` quoting bugs | Spawn via `ProcessRunner` (Win32 `CreateProcessW` + `CREATE_NO_WINDOW`, explicit argv arrays, direct `node.exe <cli.js>` resolution for npm `.cmd` shims). |

---

## 5. Continuous CI & Unified GitHub Releases

### Fast Parity CI (`.github/workflows/mac-windows-parity.yml`)
- Runs on `ubuntu-latest` in **< 30 seconds** on every `push` to `main` and every `pull_request` to `main` touching `Sources/**`, `windows/**`, `Scripts/**`, `Package.swift`, or `parity/**`.
- Executes `node Scripts/check-parity.mjs --diff-base <base> --markdown`, writes the full parity report to `$GITHUB_STEP_SUMMARY`, and posts/updates a concise PR summary comment whenever Mac UI files change without matching `windows/` updates.

### Full Windows Build, Test & Unified Release Pipeline (`.github/workflows/windows.yml`)
- Runs `node Scripts/check-parity.mjs` as a fast preflight before compiling all Swift backend targets, running all 12 Swift test targets + `WoozyMailCheck.exe`, bundling Swift runtime DLLs (including `_FoundationICU.dll` + `dumpbin /dependents` audit), running Electron/React typecheck + Vitest + build, and packaging NSIS + Portable ZIP.
- **Unified Mac + Windows Release (`release: types: [published]`):** Whenever a Mac release tag `v<VERSION>` is published on GitHub (via `Scripts/release.sh` + `gh release create v<VERSION> ...`), `windows.yml` automatically builds and uploads `WoozyMail-Setup-<VERSION>-x64.exe` and `WoozyMail-Portable-<VERSION>-x64.zip` onto that exact `v<VERSION>` GitHub Release using `gh release upload <tag> ... --clobber` — **never modifying** macOS `.dmg`, `.zip`, or Sparkle's `appcast.xml`.
- **Standalone Windows Beta (`windows-v*` tags or manual `workflow_dispatch`):** Continues publishing as a GitHub `--prerelease` so macOS Sparkle `releases/latest/download/appcast.xml` stays completely untouched.

---

## 6. Contributor Playbook (Quick Recipes)

### Adding a Shared Backend Feature (`Sources/WoozyMailCore`..`WoozyTodoCore`)
1. Implement in the shared Swift target following the Section 4 portability rules.
2. Add unit tests in the matching `Tests/*Tests/` target (cross-platform — guard any Apple-only test harness).
3. Run `node Scripts/check-parity.mjs --diff-base origin/main` and `swift test`.
4. If the feature needs a new RPC for Windows, add the handler to `Sources/WoozyMailBridge/` and expose it in `windows/src/bridge/client.ts` + `demoFallback.ts`.

### Changing a macOS UI Feature (`Sources/WoozyMail/*.swift` or `Sources/WoozyTodo/**/*.swift`)
1. Make the macOS change.
2. Run `node Scripts/check-parity.mjs --diff-base origin/main` to see the exact mapped `windows/` counterpart file(s) from `parity/manifest.json`.
3. Apply the matching Windows UI update using Windows-native shortcuts/copy (`Ctrl`/`Alt`, zero `⌘`/`⌥`/`Finder`/`Keychain Access`), and update `windows/` Vitest tests.
4. Re-run `node Scripts/check-parity.mjs --diff-base origin/main`, `swift test`, and `cd windows && npm run typecheck && npm run test && npm run build`.

### Adding a New Theme
1. Add `Sources/WoozyMail/<Name>Theme.swift` and register it in `Theme.all` (`Sources/WoozyMail/Theme.swift`).
2. Add the matching theme definition in `windows/src/theme/themes{Core,Style,Signature}.ts` and register it in `THEMES` (`windows/src/theme/themes.ts`).
3. Add the theme entry to `parity/manifest.json`.
4. Verify Check 3 (`node Scripts/check-parity.mjs`) and the Windows WCAG ≥ 4.5:1 contrast tests (`cd windows && npm run test`).

### Shipping a Release
1. Run `Scripts/release.sh <VERSION> <BUILD>` on macOS — it updates `Scripts/version.sh`, automatically runs `node Scripts/sync-version.mjs` to lock `windows/package.json` & `windows/package-lock.json`, and builds/signs/notarizes the macOS artifacts.
2. Commit the version bump (`Scripts/version.sh`, `windows/package.json`, `windows/package-lock.json`) and push to `main`.
3. Publish the GitHub Release via the `gh release create v<VERSION> ...` command printed by `Scripts/release.sh`.
4. `.github/workflows/windows.yml` automatically triggers on `release: [published]` and attaches `WoozyMail-Setup-<VERSION>-x64.exe` and `WoozyMail-Portable-<VERSION>-x64.zip` to that exact release.
