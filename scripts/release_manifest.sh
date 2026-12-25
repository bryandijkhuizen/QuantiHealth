#!/usr/bin/env bash
# release/products.json is the one list of everything that gets released. The two older
# manifests are written from it, for the workflows and fastlane lanes that still read them.
#   scripts/release_manifest.sh          write release/apps.json and release/services.json
#   scripts/release_manifest.sh --check  fail when they differ from release/products.json
set -euo pipefail
cd "$(dirname "$0")/.."

jq -e '.products | length > 0 and all(.[]; .id and .kind and .name and .path and .tagPrefix and .testCommand)' release/products.json >/dev/null
jq -e '[.products[] | select(.kind != "service")] | all(.[]; .platform and .scheme and .currentVersion and .bundleIdentifier and .teamId)' release/products.json >/dev/null
jq -e '[.products[] | select(.kind == "service")] | all(.[]; .versionFile and .deployScript)' release/products.json >/dev/null
jq -e '[.products[].id] | length == (unique | length)' release/products.json >/dev/null
jq -e '[.products[].tagPrefix] | length == (unique | length)' release/products.json >/dev/null

apps="$(jq '{apps: [.products[] | select(.kind != "service") | del(.kind, .whatsNew)]}' release/products.json)"
services="$(jq '{services: [.products[] | select(.kind == "service") | del(.kind, .deployScript)]}' release/products.json)"

if [[ "${1:-}" == "--check" ]]; then
  diff <(echo "$apps") <(jq . release/apps.json) >/dev/null || { echo "release/apps.json is out of date: run scripts/release_manifest.sh" >&2; exit 1; }
  diff <(echo "$services") <(jq . release/services.json) >/dev/null || { echo "release/services.json is out of date: run scripts/release_manifest.sh" >&2; exit 1; }
  echo "Release manifests are in sync."
else
  echo "$apps" > release/apps.json
  echo "$services" > release/services.json
fi
