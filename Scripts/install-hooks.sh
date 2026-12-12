#!/bin/bash
# Installs repository-tracked .githooks (pre-commit & pre-push) enforcing the hard Mac-to-Windows parity rule locally.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"

chmod +x .githooks/pre-commit .githooks/pre-push
git config core.hooksPath .githooks

echo "Installed local Git hooks via core.hooksPath=.githooks"
echo "  - pre-commit: enforces node Scripts/check-parity.mjs --staged --strict-drift"
echo "  - pre-push:   enforces version lockstep + node Scripts/check-parity.mjs --diff-base origin/main --strict-drift"
