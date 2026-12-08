# Quantivita redesign — Strava upload, merge & training logging

Design handoff for implementation in the iOS app (SwiftUI). Each screen is a `.dc.html` file in `screens/`: open it in a text editor and read the markup and inline styles as the spec (they use a design-canvas runtime, so they won't render on their own in a browser). Exported images of the canvas, if added, go in `images/`.

## Design tokens

| Token | Value | Use |
|---|---|---|
| background | `#F2F2F7` | Screen background (iOS grouped) |
| surface | `#FFFFFF` | Cards, radius 20 (small rows 16, chips 8–10) |
| ink | `#15161A` | Primary text |
| muted | `#5F6068` | Secondary text, captions |
| separator | `#EEEEF2` / `#E5E5EA` | Row dividers |
| primary (indigo) | `#3F4FD1`, tint `#EEF0FF`, text-on-tint `#2F3BA8` | Primary actions, Merge, selection |
| strava (orange) | `#C73B00`, tint `#FFF1EA`, text-on-tint `#9A3412` | ONLY for Strava upload actions/status |
| success | `#1F7A3D` | "On Strava", "Health linked" |
| health | `#C9455A` | Health toggle, heart icon |
| training | `#A4502F` | Training toggle pill only |
| progressa | `#8A2BB0`, tint `#F6ECFA` | Progressa badge |

Type: SF Pro (Inter in the mocks). Large title 30–34 bold (-0.02em), card title 17–20 bold, body 15, caption 12–13. Min touch target 44 pt. Primary bottom buttons: height 52, radius 14, in a sticky bottom bar (white 97%, top hairline).

## Rules

- Orange always means "Strava upload"; indigo always means "Merge" or another primary action. Never swap them.
- Every workout card shows its status: Apple Health (linked / not linked + Link), Strava (not uploaded + Upload / On Strava ✓ / split run to merge + Merge).
- Merge = joining **consecutive** activities (watch died, accidental stop), not deduplicating overlaps.

## Screens

### Health mode
1. **Main** — Workout log: Strava summary card (Upload to Strava + Sync center), split-run banner (Merge activities), workout cards with status row. Split run shows part 1 / gap connector with Merge button / part 2.
2. **Detail** — Workout detail: stats grid, "Where this workout lives" (Apple Health / Progressa / Strava status), exercises summary, sticky bar: Upload to Strava (primary) + Merge with previous or next activity.
3. **Upload** — Upload to Strava sheet: title, sport type, visibility, toggles (HR & calories, exercise sets, summary in description), inline exercise-name matching for exercises without a Strava mapping (+ "Remember this match"), description preview. Footnote: creates a new activity; existing ones stay unchanged.
4. **Merge** — Timeline of part 1 / gap / part 2, "Add another activity", gap handling (Count as pause → moving 73 / elapsed 77; Remove gap → total 73), merged result preview, toggle "Upload merged run to Strava". Button: Merge 2 activities. Originals stay in Apple Health; can be split again.
5. **SyncCenter** — Replaces the current "Strava uploads" sheet: counters (to upload / to merge / on Strava), Needs action list (Upload / Merge buttons), Uploaded list, settings (exercise name matches, auto-upload), sticky "Upload all ready (n)".

### Training mode
6. **TrainingToday** — Start workout (primary), Repeat last / From sequence, week strip + workouts/sets/volume, latest workout with status.
7. **TrainingLog** — Segmented Workouts | Exercises, grouped by week with totals, cards with top sets and status row.
8. **ActiveWorkout** — Header with start time + running timer, Apple Watch recording notice, exercise card with set table (Set, Previous, kg, Reps, RIR — no checkmarks), Add set, collapsed upcoming exercises, dashed Add exercise, bottom bar: rest timer + Finish workout.
9. **AddExercise** — Search, muscle-group chips, Recent (with last performance), My exercises A–Z, multi-select, "no Strava match yet" warning, button "Add N exercises", "+ New" → editor.
10. **SetEntry** — Exercise name + meta, "Last time" card with +1 rep shortcut, set rows with −/+ steppers for kg (added) and reps, RIR picker 0–4+, Side (Both/Left/Right), Equipment base, warm-up toggle, button "Next: <exercise>".
11. **ExerciseEditor** — Name, weight type as 3 selectable cards (Standard / Bodyweight / Assisted with explanation), muscle group, equipment, Strava name picker.
12. **FinishWorkout** — Summary stats, personal bests, linked Apple Health workout (Change), "Ready for Strava" preview (Edit → Upload screen). Buttons: Save & upload to Strava (orange) / Save without uploading.

### Health tabs (rebuild these too — do not plug in old TodayView / BiomarkersView / StrengthIndexView / SettingsView)
Tab bar in Health mode: Today · Trends · Log · Index · You.
13. **HealthToday** — Large title "Today" + date, share button. Body Battery hero (ring + one-line status + explanation), 2×2 grid Recovery (bar) / Strain x/21 (bar) / Sleep % + duration / HRV + "within your range", Steps + Active energy card, Nutrition card with empty state + Connect, Latest workout card with Strava status.
14. **Trends** — Range segmented 7/30/90 days. Heart: HRV and Resting HR tiles with sparkline + change vs previous period. Breathing & temperature list (respiratory rate, SpO2, wrist temp) with range label. Body card: weight + body fat with line chart, height. Sparkline shapes are placeholders: use real series.
15. **ProgressIndex** — Index score + change over 8 weeks with weekly bar chart, per-muscle-group bars, top lifts with PR badges. The design does NOT define how the index is calculated: values shown as [INDEX] / [ ] are placeholders — use the existing calculation from StrengthIndexView's data layer.
16. **You** — Profile header (initial, name, weight/height/body fat, Edit), Connections (Apple Health, Progressa, Strava → Sync center) with status, Appearance (System/Light/Dark + accent swatches), Health profile (date of birth, sex, weight history), privacy note, Sign out.

## Flow
TrainingToday → ActiveWorkout → AddExercise → SetEntry → ActiveWorkout → FinishWorkout → (Strava upload). Health Main → Detail → Upload / Merge; Main → SyncCenter.
