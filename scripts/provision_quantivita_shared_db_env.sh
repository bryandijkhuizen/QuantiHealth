#!/usr/bin/env bash
# Run this ON THE HOME SERVER (where ~/stacks/progressa-api and ~/stacks/quantivita
# already run), not in CI: .env files are deliberately host-managed, excluded from
# rsync by scripts/release_health_services.sh, and never touch this repo or GitHub
# secrets. Copies SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY from Progressa API's own .env
# (already working in production) into Quantivita MCP's .env, then restarts it.
#
# Usage: HEALTH_STACK_ROOT=~/stacks bash provision_quantivita_shared_db_env.sh
set -euo pipefail
stack_root="${HEALTH_STACK_ROOT:-$HOME/stacks}"
source_env="$stack_root/progressa-api/server/.env"
target_env="$stack_root/quantivita/server/.env"

[ -f "$source_env" ] || { echo "Not found: $source_env" >&2; exit 1; }
[ -f "$target_env" ] || { echo "Not found: $target_env — create it first (even empty)." >&2; exit 1; }

for key in SUPABASE_URL SUPABASE_SERVICE_ROLE_KEY; do
  if grep -q "^${key}=" "$target_env"; then
    echo "$key is already set in $target_env — leaving it as is. Remove that line first if you want this script to replace it."
    continue
  fi
  value="$(grep "^${key}=" "$source_env" | head -1 | cut -d= -f2-)"
  if [ -z "$value" ]; then
    echo "$key not found in $source_env — check Progressa API's own .env for its actual variable name (it may differ)." >&2
    continue
  fi
  echo "${key}=${value}" >> "$target_env"
  echo "Set $key in $target_env (value not printed)."
done

docker compose --project-directory "$stack_root/quantivita" -p quantivita up -d quantivita
curl --retry 8 --retry-all-errors --retry-delay 2 -fsS http://127.0.0.1:8088/healthz
echo "Quantivita MCP restarted and healthy."
