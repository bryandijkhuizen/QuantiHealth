# Sharing from Progressa to Strava

Someone who finished a workout in Progressa can put it on Strava with every exercise, set, repetition and weight.
The app asks the Quantivita server; that server has the keys, reads the sets itself and talks to Strava.

- Server: `services/quantivita-mcp/server/src/progressa-strava.js` (routes) and `strava-strength.js` (exercise names, description, upload file).
- App: `StravaService`, `StravaModel`, `StravaViews`.

## What happens

1. Is there already a strength activity on Strava for that time (usually from Apple Health)? Then only its description changes.
   The text of the user stays. Strava has no way to add sets to an existing activity.
2. Otherwise a new weight training activity is uploaded with real sets, calories and heart rate (`data_type=json`).
3. Sharing again updates the description. It never makes a second activity.

Strava can still add its own copy from Apple Health after an upload. The app says so.

## Connection

- Strava already connected in Quantivita: the same connection, after permission to write. Disconnecting in Progressa leaves Quantivita connected.
- Otherwise: an own connection in `quantivita_integrations`, provider `progressa_strava`, encrypted like the others.

## Who sees it

Strava limits how many people can connect until it has approved the app. So the app shows Strava only to people who already have it in Quantivita.
After approval `PROGRESSA_STRAVA_OPEN=true` on the server opens it to everyone; the app needs no update.
Before that: a line in the privacy policy.

`scripts/check_no_strava_upload.sh` forbids uploads everywhere else; the files of this feature are an exception there.

## Looking at it without Strava

`--live-preview` has a made-up Strava. `--strava-off` starts without a connection, `--strava-known` as if Strava already had the workout.
