#!/usr/bin/env bash
# Build, push and (re)deploy the comparison app to Snowpark Container Services. Idempotent.
#   bash app/deploy_app.sh <connection> [warehouse]
# Needs Docker running. Re-running pushes a new image and rolls the service onto it.
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: bash app/deploy_app.sh <connection> [warehouse]}"
WAREHOUSE="${2:-COMPUTE_WH}"
SERVICE=ONTOLOGY_DEMO.APP.COMPARISON_APP
TAG="$(date +%Y%m%d%H%M%S)"

sql() { snow sql -c "$CONN" "$@"; }

echo "==> Role, grants, compute pool, image repository"
sql -f ../sql/06_app.sql -D "warehouse=$WAREHOUSE" >/dev/null

REPO_URL="$(sql --format json -q "SHOW IMAGE REPOSITORIES LIKE 'IMAGES' IN SCHEMA ONTOLOGY_DEMO.APP" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["repository_url"])')"
IMAGE="$REPO_URL/comparison-app:$TAG"

echo "==> Building $IMAGE"
docker build --platform linux/amd64 -t "$IMAGE" .
snow spcs image-registry login -c "$CONN" >/dev/null
docker push "$IMAGE" >/dev/null

SPEC="$(sed -e "s#<% image %>#${IMAGE}#" -e "s#<% warehouse %>#${WAREHOUSE}#" spec.yaml)"
echo "==> Deploying $SERVICE"
sql -q "USE ROLE ONTOLOGY_DEMO_APP_ROLE;
CREATE SERVICE IF NOT EXISTS $SERVICE IN COMPUTE POOL ONTOLOGY_DEMO_POOL
  QUERY_WAREHOUSE = $WAREHOUSE COMMENT = 'Ontology comparison app'
  FROM SPECIFICATION \$\$
$SPEC
\$\$;
ALTER SERVICE $SERVICE FROM SPECIFICATION \$\$
$SPEC
\$\$;" >/dev/null

echo "==> Waiting for the service and its public endpoint"
for _ in $(seq 1 60); do
  STATUS="$(sql --format json -q "USE ROLE ONTOLOGY_DEMO_APP_ROLE; SELECT SYSTEM\$GET_SERVICE_STATUS('$SERVICE') AS s" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)[-1][0]["S"]; print(json.loads(r)[0]["status"])')"
  URL="$(sql --format json -q "USE ROLE ONTOLOGY_DEMO_APP_ROLE; SHOW ENDPOINTS IN SERVICE $SERVICE" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)[-1]; print(r[0]["ingress_url"] if r else "")')"
  if [[ "$STATUS" == "READY" && -n "$URL" && "$URL" != *"progress"* ]]; then
    echo "Ready: https://$URL"
    echo "Viewers need a role granted USAGE ON SERVICE $SERVICE (or ONTOLOGY_DEMO_APP_ROLE)."
    exit 0
  fi
  sleep 10
done
echo "Service not ready yet (status: $STATUS). Check: SELECT SYSTEM\$GET_SERVICE_LOGS('$SERVICE', 0, 'app');"
exit 1
