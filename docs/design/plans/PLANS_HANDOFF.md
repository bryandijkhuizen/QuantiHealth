# Quantivita — Training plans (screens 17–25) + workout detail (screen 2)

Design handoff for the new **Training plans** feature in the iOS app (SwiftUI). Each screen is a `.dc.html` file in `screens/`: read the markup and inline styles as the spec (exact sizes, colours, copy). They use a design-canvas runtime and do not render on their own in a browser. Sample data in the mocks (plan names, exercises, "Last time" values) is illustrative.

## Core rule
A plan and its scheduled sessions are **never logged data**. Nothing from a plan appears in the workout log, Progress Index, Apple Health or Strava until the user deliberately starts a workout from it ("Start workout from this") or saves it as a template. Both actions make a **copy**; editing the copy never changes the plan, and the planned session stays in the calendar.

## Design tokens (same as the rest of the redesign)
| Token | Light | Use |
|---|---|---|
| background | `#F2F2F7` | Screen background |
| surface | `#FFFFFF` | Cards (radius 20), rows (radius 16) |
| ink | `#15161A` | Primary text — never white in light mode |
| inkMuted | `#5F6068` | Secondary text |
| separator | `#EEEEF2` | Row dividers |
| primary | `#3F4FD1`, tint `#EEF0FF`, text-on-tint `#2F3BA8` | Primary actions, selection, strength sessions |
| run | `#2E7D74` | Run sessions in the calendar |
| success | `#1F7A3D`, tint `#EAF6EE` | "Scheduled" |
| mcp | `#6B3FA0`, tint `#F3ECFA` | "New · via MCP" badge |
| training toggle | `#A4502F` | Training mode pill only |
All tokens dynamic (light/dark). Touch targets ≥ 44 pt. Primary buttons in a sticky bottom bar (height 52, radius 14). Scroll content gets bottom inset for the floating tab bar.

## Navigation
Training tab bar becomes: **Today · Plans · Log · Index · You**.

## Data model (suggestion)
- `Plan` — id, name, type (strength / running / hybrid / cycling), weeks, sessionsPerWeek, progressionNote, status (draft / scheduled / archived), source (app / mcp), sourceClient ("Claude", "ChatGPT", …), createdAt, reviewedAt.
- `PlanDay` — plan, index, name, notes, kind (strength / run), runTarget (optional: distance, type).
- `PlannedExercise` — planDay, exercise (link to the user's exercise library), order, targetSets, repRange (min–max), targetRIR, notes.
- `ScheduledSession` — date, planDay (or ad-hoc template / run), week number.
- `Template` — a copy of a PlanDay (exercises + targets), independent of the plan.
- Library setting `assistantMaySchedule` (bool, off by default) — see "Plans created by Claude or ChatGPT via MCP" below.
Store separately from workouts/log. Week-to-week progression is a note in v1 (not auto-calculated).

## Screens
17. **Plans** — Intro line "Schedules you plan ahead. Nothing here is logged until you start a workout from it." Coming up (next scheduled session). My plans cards with status badge: Scheduled (date range + week progress bar), Not scheduled ("Schedule in calendar"), Draft, and **New · via MCP** (see MCP section) with "Review plan". "+ New plan" → 23. Calendar button top right → 18.
18. **PlanCalendar** — Month grid, Monday first. Dots per type (strength indigo, run teal); past days faded, today underlined, selected day filled indigo. Below: sessions of the selected day (tap → 20) or empty state "Nothing planned". Button "Plan a session on this day" → 25 with that date.
19. **PlanDetail** — Schedule status card (training days, date range, Change → 21, and once scheduled an "Unschedule" action that removes upcoming sessions and puts the plan back to draft — past/logged sessions are never touched), week segmented control, day cards with exercises and targets ("4 × 6–8"), "Use as template" per day, other days collapsed, progression note. Header menu: Edit / Delete plan. Bottom: Use as template / View calendar.
20. **PlannedSession** — PLANNED badge + date, title, link to the plan. Move to other day / Edit session. Exercises with target and "Last time" reference from the log (read-only). Notes. Info line "This is a plan, not a logged workout." Bottom: Start workout from this (primary) / Save as template → 22.
21. **SchedulePlan** — Start date, training-day chips (Mon–Sun, at least one stays selected), live preview: plan days rotate in order over the chosen weekdays; end date; toggle "Skip days that already have a session" (moves to the next training day). Button "Add N sessions to calendar".
22. **UseTemplate** — Choose: Start a workout now (→ workout in progress, pre-filled) or Save to My templates. Copy options: exercises & order (always), target sets & reps (as empty sets), weights from last time (suggestions), notes. Info: it's a copy.
23. **NewPlan** — Name, type (Strength / Running / Hybrid), length stepper (1–16 weeks), sessions per week (2–6). Days list follows sessions per week: filled days show exercise count, empty days show "Add exercises" → 24. Optional progression note. Top right "Save draft"; bottom "Save & schedule" → 21.
24. **EditPlanDay** — Day name, "Copy from a past workout" (copies exercises only, never the logged sets), exercise cards with Sets / Reps (single or range) / Target RIR, remove (×), Reorder, "+ Add exercise" (reuses the Add exercise picker incl. search and muscle groups). Bottom "Done · N exercises".
25. **PlanSession** — Date header (from the calendar, "Change date"). Tabs: From a plan (pick a plan day) / Template / Run (easy, tempo, long, intervals with target). Single selection. Button "Add to <date>". Footnote "Only plans your calendar. Nothing is logged."

## Workout detail — full exercise breakdown (screen 2, updated)
`screens/Detail.dc.html` replaces the earlier workout detail. Applies to logged workouts (Health > Log and Training > Log).
- Header: date · time range · source, title (workout name).
- Stats row (4 columns): Duration, Volume, Avg HR, kcal.
- Source chips: Apple Health, Progressa (linked), Strava status (orange tint when not uploaded).
- **Exercises, in full**: one card per exercise with a set table (Set · Weight × reps · RIR). Mark the heaviest set with a BEST badge and a personal record with a PR badge. Footer per exercise: volume (Σ weight × reps) and one extra fact: estimated 1RM (Epley: weight × (1 + reps/30), from the best set), "Weight per dumbbell" for dumbbell exercises, or the change vs the last time this exercise was done.
- Show the first 3 exercises expanded, then "Show N more exercises". Bodyweight/assisted exercises show weight as "BW + 10 kg" / "BW − 25 kg". Warm-up sets shown with a "W" instead of the set number and left out of volume.
- Sticky bottom bar unchanged: Upload to Strava / Merge with previous or next activity.

## Plans created by Claude or ChatGPT via MCP
> Since 2026-12-30 plans are strength only: the MCP tools refuse running, cycling and hybrid. See `docs/progressa-integration.md` §11.

Users can ask an AI assistant (Claude, ChatGPT or any MCP client) to create a training plan. The app's MCP server gets tools to read and create plans; the app is where the user reviews and schedules them.

**UX**
- A plan created via MCP arrives as **Draft** with `source = mcp` and the client name. In Plans (17) it shows the purple **NEW · VIA MCP** badge and the line "Created by <Claude/ChatGPT> via MCP, <time ago>. Check it before you schedule it." plus a "Review plan" button → PlanDetail (19).
- In PlanDetail, an MCP plan shows a review banner at the top: "Created by Claude via MCP" with actions **Keep plan** (status stays draft, badge removed, reviewedAt set) and **Delete**. Everything is editable like a normal plan.
- Exercises the AI names that are not in the user's library are flagged in review: "2 exercises aren't in your library" → map to an existing exercise (same searchable, muscle-grouped picker) or create a new one. A plan can't be scheduled while unmapped exercises remain.
- Optional push/local notification: "Claude added a plan: Upper / Lower".
- MCP never writes to the log, never schedules on its own by default, and never deletes or overwrites a user-made or already-reviewed plan — it may only delete its own still-unreviewed draft outright (`delete_plan`); every other plan can just be archived (`update_plan`, op `archive_plan`) or deleted by the user in the app.

**MCP tools (suggestion — add to the existing server next to get_workouts / get_workout_details / get_progress_index)**
- `list_plans` — id, name, type, status, source, date range.
- `get_plan(id)` — full plan with days and planned exercises.
- `list_exercises(query?, muscleGroup?)` — the user's exercise library, so the AI uses existing names.
- `create_plan({ name, type, weeks, sessionsPerWeek, progressionNote, days: [{ name, kind, notes, runTarget?, exercises: [{ exercise, sets, repMin, repMax, targetRIR, notes }] }] })` → creates a **draft** with `source = mcp` and returns its id plus any unmapped exercise names.
- `update_plan(id, …)` — only allowed on drafts created via MCP that the user hasn't reviewed yet.
- `delete_plan(id, baseRevision)` — same restriction: only an unreviewed MCP draft. Every other plan is archived instead (`update_plan`, op `archive_plan`) or deleted by the user in the app.
- `update_plan`, op `schedule_plan({ startDate?, replacesPlanIds? })` — one ScheduledSession per plan day (week + weekday, startDate must be a Monday and defaults to the plan's own `startDate`, else the next one), replacing this plan's own future sessions instead of duplicating them. Has its own permission rule, stricter than every other op: it only ever applies directly once the plan has been **reviewed** and the account setting **"Assistant may schedule reviewed plans"** (You → Connections, off by default) is on — a plan that was never reviewed is never scheduled directly, even Claude's own draft. Otherwise it's a proposal, same as any other change. `replacesPlanIds` (defaults to the plan's own, if set at creation) archives those plans too (same effect as `archive_plan`), applied or proposed together with the schedule. Errors clearly on a non-Monday or past `startDate`, an archived plan, or a date overlap with another already-scheduled plan.
- `update_plan`, op `unschedule_plan` — removes this plan's upcoming, not-yet-happened sessions and puts it back to `draft`; past/logged sessions stay. Follows the normal op rule (direct on Claude's own unreviewed draft, a proposal otherwise) — the scheduling setting above only affects `schedule_plan`.
Validate everything server-side (week/day counts, rep ranges, max lengths) and record the client name from the MCP client info.

Note: a ScheduledSession (from the app or from schedule_plan) is a Quantivita-only calendar entry — it is never pushed to WorkoutKit/Apple Watch as a scheduled workout today, by either path. A future "push scheduled sessions to the Watch" feature is out of scope here and would need its own design.
