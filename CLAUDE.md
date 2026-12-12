<!-- Claude Code instructions for Woozy Mail: enforces mandatory Mac-to-Windows parity and defers full rules to AGENTS.md. -->
# Woozy Mail — Claude Code Rules

Read [`AGENTS.md`](AGENTS.md), [`CONTRACT.md`](CONTRACT.md), and [`SECURITY.md`](SECURITY.md) before making any code changes.

## Non-Negotiable Hard Rule: Mac-to-Windows Equivalent Required

- **Every change to the macOS app (`Sources/WoozyMail/**` or `Sources/WoozyTodo/**`) MUST ship with its Windows equivalent in `windows/` in the exact same commit/PR.** Never defer Windows parity to a follow-up.
- **Every new macOS UI file MUST be registered in [`parity/manifest.json`](parity/manifest.json)** with its Windows counterpart(s). Only strictly macOS-only internals (e.g. Sparkle/AppKit) may be marked `"kind": "macos-only"`.
- **Shared Swift backend edits** (`Sources/WoozyMailCore`..`WoozyTodoCore`, `WoozyMailBridge`, `WoozyMailCheck`) must compile on Windows Swift 6.2 (guard Apple-only imports, add `#if canImport(FoundationNetworking)`, use `PlatformPaths.writeAtomically`).
- **Hard verification before finishing:**
  ```sh
  node Scripts/check-parity.mjs --diff-base origin/main --strict-drift
  node Scripts/sync-version.mjs --check
  swift test
  cd windows && npm run typecheck && npm run test && npm run build
  ```
- Local Git hooks (`.githooks/pre-commit`, `.githooks/pre-push`), CI (`.github/workflows/mac-windows-parity.yml`), and the `main` GitHub ruleset hard-block any commit, push, or PR that violates Mac-to-Windows parity.
