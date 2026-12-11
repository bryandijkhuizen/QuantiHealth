#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE_ID="$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
def ios_version(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
# Runner images can carry more than one iOS runtime at once. Picking the first
# available iPhone regardless of runtime (as this used to) could land on one from
# an older runtime than QuantivitaNative IPHONEOS_DEPLOYMENT_TARGET requires, which
# xcodebuild then rejects as an ineligible destination. Picking the newest
# available runtime keeps this matched to a deployment target that only rises.
phones = [(ios_version(runtime), d) for runtime, rows in devices.items() if ".iOS-" in runtime
          for d in rows if d.get("isAvailable") and d["name"].startswith("iPhone")]
if not phones:
    sys.exit("No available iPhone simulator installed")
phones.sort(key=lambda p: p[0], reverse=True)
print(phones[0][1]["udid"])
')"

# GitHub macOS runners can hang after compilation while Xcode implicitly boots
# the simulator. Wait for an explicit boot before starting the test runner.
if [[ "${CI:-}" == "true" ]]; then
  python3 - "$DEVICE_ID" <<'PYBOOT'
import subprocess, sys
try:
    subprocess.run(["xcrun", "simctl", "bootstatus", sys.argv[1], "-b"], check=True, timeout=180)
except subprocess.TimeoutExpired:
    sys.exit("iOS simulator did not finish booting within 180 seconds")
PYBOOT
fi

xcodebuild test \
  -project "$PROJECT_ROOT/QuantivitaNative/QuantivitaNative.xcodeproj" \
  -scheme QuantivitaNative \
  -destination "platform=iOS Simulator,id=$DEVICE_ID" \
  -parallel-testing-enabled NO \
  -only-testing:QuantivitaNativeTests \
  CODE_SIGNING_ALLOWED=NO
