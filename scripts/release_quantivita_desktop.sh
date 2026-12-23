#!/usr/bin/env bash
set -euo pipefail
stack_root="${HEALTH_STACK_ROOT:-$HOME/stacks}"
stack="$stack_root/quantivita-desktop"
rsync -a --exclude=node_modules --exclude=dist --exclude=.env apps/quantivita-desktop/ "$stack/"
# The host port is the one Compose uses: the stack's own .env when it sets one, else 8091.
port="${QUANTIVITA_DESKTOP_PORT:-}"
if [[ -z "$port" && -f "$stack/.env" ]]; then
  port="$(sed -n 's/^QUANTIVITA_DESKTOP_PORT=//p' "$stack/.env" | tail -n 1 | tr -d '"'"'"'"\r ')"
fi
port="${port:-8091}"
docker compose --project-directory "$stack" -p quantivita-desktop up -d --build quantivita-desktop
curl --retry 8 --retry-all-errors --retry-delay 2 -fsS "http://127.0.0.1:$port/healthz"
# A healthy static site is useless when it cannot reach the homeserver: every page would be empty.
curl --retry 8 --retry-all-errors --retry-delay 2 -fsS "http://127.0.0.1:$port/api/auth/config" >/dev/null
echo "Quantivita Desktop can reach the homeserver"
