# Strava uploads

In Quantivita's Workout log, the upload badge opens a sheet with pending completed
workouts. Upload individually or use **Upload all**. Successful uploads leave the
badge immediately; failures can be retried. Processing uploads resume checking
after reopening the screen. The queue includes canonical workouts already synced
to the server, including older history synced with **Force sync all workouts**.

Reconnect existing Strava accounts once to grant `activity:read_all` alongside
`activity:write`. Reading private activities is necessary to check for duplicates.
Permission or remote lookup failures never fall back to an unchecked upload.

## Strength data

The existing Progressa/Health linking supplies Progressa sets and measured Apple
Health timing, calories and heart-rate samples. New strength activities use Strava's
JSON v1 strength upload: every recorded set, repetitions and total kilograms.
`totalWeightKg` takes priority; legacy `weightKg` already includes the base weight.
No fabricated set start times, heart-rate samples or estimated strength duration
are exported. In-progress and unlinked Progressa records without an explicit end
are excluded.

Exercise names map to the published identifiers in `strava-exercises.json`, with
a small alias table for common names. Unknown names reject the entire upload with
an actionable error rather than dropping sets or inventing an exercise type.
Custom exercise names, base/added weight breakdown, RIR, warmup and side labels
are not fields in Strava's JSON schema and remain available in Quantivita.

## API limitations and duplicate protection

- [Strava uploads](https://developers.strava.com/docs/uploads/) supports native
  exercise sets through JSON and FIT. JSON avoids an extra FIT encoder dependency.
- [UpdatableActivity](https://developers.strava.com/docs/reference/#api-models-UpdatableActivity)
  has no exercise-set field. Existing activities cannot be enriched with sets;
  this implementation never deletes, replaces or time-shifts them.
- Known Strava sources are excluded. Other overlapping remote activities block
  upload for review; a timing overlap alone is not declared a confirmed match.
- A persistent per-account, per-athlete ledger and stable external IDs protect
  concurrent requests, reimported source IDs, retries and reconnects. The homeserver
  currently runs one Node process; its existing per-account lock is reused.
- Accepted upload IDs are polled, never posted again. Definitive rejection allows
  retry. An ambiguous timeout is retained as `uncertain`; checking looks for the
  stable external ID on Strava. If acceptance remains unknown, no automatic
  resubmission is permitted.

Install the server changes before the native app. Old time-shifting upload clients
are rejected with an update message. Tests use a mock Strava service; live account
uploads and Strava's final exercise rendering require a deployed build and are not
performed by automated tests.
