#!/usr/bin/env bash
set -euo pipefail
stack_root="${HEALTH_STACK_ROOT:-$HOME/stacks}"
rsync -a --exclude=node_modules --exclude=dist apps/quantivita-style-guide/ "$stack_root/quantivita-style-guide/"
docker compose --project-directory "$stack_root/quantivita-style-guide" -p quantivita-style-guide up -d --build quantivita-style-guide
curl --retry 8 --retry-all-errors --retry-delay 2 -fsS http://127.0.0.1:8089/healthz
