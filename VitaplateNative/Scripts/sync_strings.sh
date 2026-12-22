#!/usr/bin/env bash
# Fills Resources/Localizable.xcstrings with the screen texts the last build found.
# Xcode does this by itself when you build in the app; from the command line it needs this step.
# Usage: Scripts/sync_strings.sh <derived data folder of the last build>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA=()
while IFS= read -r file; do DATA+=(--stringsdata "$file"); done < <(
  find "$1/Build/Intermediates.noindex/VitaplateNative.build" -path "*VitaplateNative.build/Objects-normal*" -name "*.stringsdata"
)
[[ ${#DATA[@]} -gt 0 ]] || { echo "No strings data found. Build the app first." >&2; exit 1; }
xcrun xcstringstool sync "$ROOT/VitaplateNative/Resources/Localizable.xcstrings" "${DATA[@]}"
