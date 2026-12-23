#!/usr/bin/env bash
set -euo pipefail
stack_root="${HEALTH_STACK_ROOT:-$HOME/stacks}"
rsync -a --exclude=node_modules --exclude=dist --exclude=.env apps/quantivita-desktop/ "$stack_root/quantivita-desktop/"
docker compose --project-directory "$stack_root/quantivita-desktop" -p quantivita-desktop up -d --build quantivita-desktop
curl --retry 8 --retry-all-errors --retry-delay 2 -fsS http://127.0.0.1:8090/healthz
# A healthy static site is useless when it cannot reach the homeserver: every page would be empty.
curl --retry 8 --retry-all-errors --retry-delay 2 -fsS http://127.0.0.1:8090/api/auth/config >/dev/null
echo "Quantivita Desktop can reach the homeserver"
