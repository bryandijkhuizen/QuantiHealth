# Sharing from Progressa to Strava

Someone who finished a workout in Progressa can put it on Strava with every exercise, set, repetition and weight.
The app asks the Quantivita server; that server has the keys, reads the sets itself and talks to Strava.

- Server: `services/quantivita-mcp/server/src/progressa-strava.js` (routes) and `strava-strength.js` (exercise names, description, upload file).
- App: `StravaService`, `StravaModel`, `StravaViews`.

## What happens

The user records with Apple's Workout app, keeps the exercises in Progressa and links the two. Strava takes that recording by itself.

1. Sharing looks for a strength activity on Strava at that time and adds the exercises to its description. The text of the user stays.
   Strava has no way to add real sets to an activity that exists.
2. Not there yet: the server answers `waiting` (the app sends `onlyExisting`). The app tries again each time it opens, for two days.
3. Only when the user asks for it, for a workout without a recording, a new activity is uploaded with real sets (`data_type=json`).
   With "Send to Health" on, Strava puts that one in Apple Health too. Nothing on our side can stop that, so it is never the default.

Progressa leaves Strava's copies out of the list of recordings (`StrengthHealthPlan.isFromStrava`).

Since 2.15.0 Progressa measures nothing and saves nothing in Apple Health, also not from its watch app. The code for that is still there but off
(`StrengthHealthSync.isEnabled`).

## Connection

- Strava already connected in Quantivita: the same connection, after permission to write. Disconnecting in Progressa leaves Quantivita connected.
- Otherwise: an own connection in `quantivita_integrations`, provider `progressa_strava`, encrypted like the others.

## Who sees it

Strava limits how many people can connect until it has approved the app. So the app shows Strava only to people who already have it in Quantivita.
After approval `PROGRESSA_STRAVA_OPEN=true` on the server opens it to everyone; the app needs no update.
Before that: a line in the privacy policy.

`scripts/check_no_strava_upload.sh` forbids uploads everywhere else; the files of this feature are an exception there.

## Looking at it without Strava

`--live-preview` has a made-up Strava. `--strava-off` starts without a connection, `--strava-waiting` as if Strava does not have the recording yet.
