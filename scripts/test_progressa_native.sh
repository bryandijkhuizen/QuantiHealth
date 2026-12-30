#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE_ID="$(xcrun simctl list devices available --json | python3 -c '
import json,sys
phones=[d for runtime,rows in json.load(sys.stdin)["devices"].items() if ".iOS-" in runtime for d in rows if d.get("isAvailable") and d["name"].startswith("iPhone")]
if not phones: sys.exit("No iPhone simulator installed")
print(phones[0]["udid"])
')"
xcodebuild test -project "$PROJECT_ROOT/ProgressaNative/ProgressaNative.xcodeproj" \
  -scheme ProgressaNativeTests -destination "platform=iOS Simulator,id=$DEVICE_ID" \
  -parallel-testing-enabled NO \
  -only-testing:ProgressaNativeTests/WorkoutAPIContractTests \
  -only-testing:ProgressaNativeTests/WorkoutSliceTests \
  -only-testing:ProgressaNativeTests/HealthMetadataTests \
  -only-testing:ProgressaNativeTests/AuthProfileTests \
  -only-testing:ProgressaNativeTests/LegalConsentStoreTests \
  -only-testing:ProgressaNativeTests/QuantivitaConnectTests \
  -only-testing:ProgressaNativeTests/WhatsNewStoreTests \
  -only-testing:ProgressaNativeTests/TrainingPlanTests \
  -only-testing:ProgressaNativeTests/RestTimerTests \
  -only-testing:ProgressaNativeTests/SetEntryTests \
  -only-testing:ProgressaNativeTests/LiveWorkoutTests \
  -only-testing:ProgressaNativeTests/TrainingAnalysisTests \
  -only-testing:ProgressaNativeTests/StrengthPlateauTests \
  -only-testing:ProgressaNativeTests/SubscriptionTests \
  -only-testing:ProgressaNativeTests/ProStoreTests \
  -only-testing:ProgressaNativeTests/AdTests \
  -only-testing:ProgressaNativeTests/WatchLinkTests \
  -only-testing:ProgressaNativeTests/SocialSliceTests \
  -only-testing:ProgressaNativeTests/SocialFeedContractTests \
  -only-testing:ProgressaNativeTests/NotificationSliceTests \
  -only-testing:ProgressaNativeTests/AvatarServiceTests \
  CODE_SIGNING_ALLOWED=NO
