#!/usr/bin/env bash
set -euo pipefail

# The Mac tests compile the app's UI-free core themselves, so they need no simulator and no signing.
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
xcodebuild test -project "$PROJECT_ROOT/QuantivitaNative/QuantivitaNative.xcodeproj" \
  -scheme QuantivitaMac -destination "platform=macOS" \
  CODE_SIGNING_ALLOWED=NO
