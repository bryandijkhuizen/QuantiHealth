#!/usr/bin/env bash
# Fails if Strava's upload feature (removed in Deel A of the health-first-watch-app work)
# resurfaces anywhere. Read-only Strava import/connect must keep working — this only
# forbids the write/upload side: activity:write scope requests, upload endpoints, and
# the Swift/JS upload symbols that implemented them.
#
# One exception, decided on 26 December 2026: Vitaskate uploads its own sessions, because a
# skating workout that reaches Strava through Apple Health has no map and no distance.
# VitaskateNative is therefore not checked. Everything else stays forbidden.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

PATTERN='activity:write'
PATTERN+='|StravaUpload'
PATTERN+='|RDUploadScreen'
PATTERN+='|RDSyncCenterScreen'
PATTERN+='|StravaExercisePicker'
PATTERN+='|StravaExerciseCatalog'
PATTERN+='|StravaTCXBuilder'
PATTERN+='|registerStravaSync'
PATTERN+='|integrations/strava/upload'
PATTERN+='|integrations/strava/queue'
PATTERN+='|integrations/strava/uploads/'
PATTERN+='|integrations/strava/exercise-types'
PATTERN+='|integrations/strava/exercise-mapping'

MATCHES="$(grep -rnE "$PATTERN" \
  --include='*.swift' --include='*.js' --include='*.ts' \
  --exclude-dir=node_modules --exclude-dir=graphify-out --exclude-dir=Pods \
  --exclude-dir=.build --exclude-dir=DerivedData \
  --exclude-dir=VitaskateNative \
  . || true)"

if [ -n "$MATCHES" ]; then
  echo "Strava upload references found (the upload feature must stay removed):" >&2
  echo "$MATCHES" >&2
  exit 1
fi

echo "No Strava upload references found."
