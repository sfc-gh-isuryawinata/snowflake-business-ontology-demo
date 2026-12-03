#!/usr/bin/env bash
# (Re)deploy the comparison app to Snowflake App Runtime (serverless). Idempotent.
#   bash app/deploy_app.sh <connection> [warehouse]
# Needs Snowflake CLI >= 3.30. No Docker: the build (npm + pip) runs on Snowflake, per app.yml.
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: bash app/deploy_app.sh <connection> [warehouse]}"
WAREHOUSE="${2:-COMPUTE_WH}"
SERVICE=ONTOLOGY_DEMO.APP.COMPARISON_APP

sql() { snow sql -c "$CONN" "$@"; }

echo "==> Role, grants, build egress"
sql -f ../sql/06_app.sql -D "warehouse=$WAREHOUSE" >/dev/null

echo "==> Building and deploying $SERVICE (app.yml) as ONTOLOGY_DEMO_APP_ROLE, which then owns it"
# Owner's rights resolve to the owning role; deploying as the app role keeps the app off ACCOUNTADMIN.
snow app deploy -c "$CONN" --role ONTOLOGY_DEMO_APP_ROLE

echo "==> Waiting for RUNNING"
for _ in $(seq 1 60); do
  STATUS="$(sql --role ONTOLOGY_DEMO_APP_ROLE --format json -q "DESCRIBE APPLICATION SERVICE $SERVICE" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)[0]; print(r.get("status") or r.get("STATUS") or "")')"
  if [[ "$STATUS" == "RUNNING" ]]; then
    echo "Running: $(snow app open -c "$CONN" --role ONTOLOGY_DEMO_APP_ROLE --print-only 2>/dev/null | tail -1)"
    exit 0
  fi
  sleep 10
done
echo "Service not running yet (status: $STATUS). Check: snow app events -c $CONN"
exit 1
