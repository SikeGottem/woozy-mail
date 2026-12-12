<!-- Pull request checklist enforcing CONTRACT.md, SECURITY.md, and permanent Mac-to-Windows parity gates. -->
## Summary

<!-- Briefly describe what changed and why. -->

## Scope
- [ ] Shared Swift backend (`Sources/WoozyMailCore`..`WoozyTodoCore`, `WoozyMailBridge`, `WoozyMailCheck`)
- [ ] macOS UI (`Sources/WoozyMail/`, `Sources/WoozyTodo/`)
- [ ] Windows UI / Electron shell (`windows/src/`, `windows/electron/`)
- [ ] Parity / Release / CI (`parity/`, `Scripts/`, `.github/`)

## Mac-to-Windows Parity Checklist (Hard Rule — Blocking in CI)
- [ ] Ran `node Scripts/check-parity.mjs --diff-base origin/main --strict-drift` and all 6 gates pass (`0` failures, `0` un-ported Mac UI drift)
- [ ] Any shared Swift backend edits preserve Windows Swift 6.2 portability (guarded Apple-only imports, `#if canImport(FoundationNetworking)` for `URLSession`, `PlatformPaths.writeAtomically` instead of unguarded `.atomic`, safe `NSNumber` Bool decoding)
- [ ] Every modified `Sources/WoozyMail/*.swift` or `Sources/WoozyTodo/**/*.swift` file includes its Windows equivalent in `windows/` in this same PR (or is classified `"kind": "macos-only"` in `parity/manifest.json`)
- [ ] Any new macOS UI files, themes, or Bridge RPC methods are registered in `parity/manifest.json`, `Sources/WoozyMailBridge/`, `windows/src/bridge/client.ts`, and `windows/src/bridge/demoFallback.ts`
- [ ] If `Scripts/version.sh` changed, ran `node Scripts/sync-version.mjs` (`--check` passes, `npm ci` lockfile intact)
- [ ] Windows UI uses native Windows terminology and shortcuts (`Ctrl`, `Alt`, `Explorer`, `Windows Credential Manager` — zero stray `⌘`, `⌥`, `Finder`, `Keychain Access`, or `Applications folder`)

<!-- If macOS UI changed without touching windows/, explain why here: -->

## Safety & Security Invariants (`CONTRACT.md` & `SECURITY.md`)
- [ ] Mail is never deleted or trashed (`mail.delete` and `mail.trash` stay refused with JSON-RPC `-32022`)
- [ ] Sending, archiving, marking read, and task/event writes occur only on explicit user action
- [ ] Child processes use explicit argv arrays only (zero shell strings; `CreateProcessW` + `CREATE_NO_WINDOW` on Windows)
- [ ] No passwords, OAuth tokens, or API keys in plaintext JSON, logs, or error strings (Keychain / Windows Credential Manager only)
- [ ] TLS 1.2+ OS trust-store validation and attachment quarantine (`com.apple.quarantine` / NTFS `:Zone.Identifier`) remain intact

## Verification
```sh
# Paste commands run and results (e.g. node Scripts/check-parity.mjs, swift test, cd windows && npm run typecheck && npm run test && npm run build)
```
