# Quantivita iOS 0.7.2

## Fixes

- Backfill active and basal energy totals from Apple Health for the previous 30 **completed local days** when Quantivita synchronizes.
- Prevent partial current-day calorie totals from remaining indefinitely as historical daily values on the Quantivita MCP homeserver.
- Preserve unrelated daily metrics while updating per-date energy values; no MCP server change is required.

## Validation and release checklist

- [ ] CI checks green on the release pull request.
- [ ] Native app built and uploaded to TestFlight from updated `main` or the matching release tag.
- [ ] Install the new TestFlight build on the iPhone and open Quantivita to synchronize.
- [ ] Confirm 2026-12-03 active energy agrees with Apple Health (user-reported 1,097 kcal vs old server value 554 kcal), and compare basal energy.
- [ ] Spot-check other historical calendar days for matching values and no workout-energy double counting.

Note: the corrected values only reach the homeserver after the newly installed iOS app synchronizes with Apple Health.
