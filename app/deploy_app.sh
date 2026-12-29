#!/usr/bin/env bash
# (Re)deploy the comparison app to Snowflake App Runtime (serverless). Idempotent.
#   bash app/deploy_app.sh <connection> [warehouse] [instance]
# Needs Snowflake CLI >= 3.30. No Docker: the build (npm + pip) runs on Snowflake, per app.yml.
# Each demo copy (instance) gets its own app in its own database, owned by its own app role. app.yml
# describes the unnamed copy; for a named one this script deploys from a staged copy of app/ whose
# app.yml names ONTOLOGY_DEMO_<NAME> instead.
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: bash app/deploy_app.sh <connection> [warehouse] [instance]}"
WAREHOUSE="${2:-COMPUTE_WH}"
INSTANCE="${3:-}"
read -r DB APP_ROLE BUILD_EAI PARENT <<<"$(cd ../scripts && python3 -c '
import sys, instance
i = instance.Instance(sys.argv[1])
print(i.db, i.app_role, i.build_eai, i.parent.replace(" ", "\x1f"))' "$INSTANCE")"
PARENT="${PARENT//$'\x1f'/ }"
SERVICE="$DB.APP.COMPARISON_APP"

sql() { snow sql -c "$CONN" "$@"; }

echo "==> Role, grants, build egress for $DB"
sql -f ../sql/06_app.sql -D "warehouse=$WAREHOUSE" -D "db=$DB" -D "app_role=$APP_ROLE" \
  -D "build_eai=$BUILD_EAI" -D "parent=$PARENT" >/dev/null

# Stage the project with this copy's names, so app/ itself is never edited.
PROJECT="$(mktemp -d "${TMPDIR:-/tmp}/ontology-demo-app.XXXXXX")"
trap 'rm -rf "$PROJECT"' EXIT
rsync -a --exclude node_modules --exclude dist --exclude .python_packages --exclude __pycache__ \
  --exclude output ./ "$PROJECT/"
python3 - "$PROJECT/app.yml" "$DB" "$WAREHOUSE" <<'PY'
import re, sys
path, db, warehouse = sys.argv[1:]
text = open(path).read()
text = re.sub(r"\bONTOLOGY_DEMO\b", db, text)                      # database, DEMO_DATABASE value
text = text.replace("ONTOLOGY_DEMO_BUILD_EAI", f"{db}_BUILD_EAI")   # no-op for the default copy
text = re.sub(r"(query_warehouse:\s*)\S+", rf"\g<1>{warehouse}", text)
text = re.sub(r"(name: SNOWFLAKE_WAREHOUSE, value:\s*)[^}\s]+", rf"\g<1>{warehouse}", text)
open(path, "w").write(text)
PY

echo "==> Building and deploying $SERVICE as $APP_ROLE, which then owns it"
# Owner's rights resolve to the owning role; deploying as the app role keeps the app off ACCOUNTADMIN.
(cd "$PROJECT" && snow app deploy -c "$CONN" --role "$APP_ROLE")

echo "==> Waiting for RUNNING"
for _ in $(seq 1 60); do
  STATUS="$(sql --role "$APP_ROLE" --format json -q "DESCRIBE APPLICATION SERVICE $SERVICE" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)[0]; print(r.get("status") or r.get("STATUS") or "")')"
  if [[ "$STATUS" == "RUNNING" ]]; then
    echo "Running: $(cd "$PROJECT" && snow app open -c "$CONN" --role "$APP_ROLE" --print-only 2>/dev/null | tail -1)"
    exit 0
  fi
  sleep 10
done
echo "Service not running yet (status: $STATUS). Check: snow app events -c $CONN --role $APP_ROLE"
exit 1
