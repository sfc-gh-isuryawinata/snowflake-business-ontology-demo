#!/usr/bin/env bash
# One-command, idempotent deploy of the multi-domain Business Ontology demo. Safe to re-run.
#
#   bash deploy.sh <connection> [options]
#     --warehouse <name>   warehouse for agents, Sense build and app (default COMPUTE_WH)
#     --with-sense         Cortex Sense context + third agent (needs SNOWFLAKE.CORTEX_SENSE_BUILDER, PyYAML)
#     --with-app           comparison app on Snowpark Container Services (needs Docker; implies --with-sense)
#     --teardown           remove everything this repo creates
#
# The steps live in scripts/demo.py, which a Snowsight Workspace notebook can also run
# (see workspace/deploy_and_teardown.ipynb). This wrapper adds the Docker-built app.
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: bash deploy.sh <connection> [--warehouse WH] [--with-sense] [--with-app] [--teardown]}"
shift
WAREHOUSE=COMPUTE_WH; SENSE=(); APP=0; TEARDOWN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --warehouse) WAREHOUSE="$2"; shift 2 ;;
    --with-sense) SENSE=(--with-sense); shift ;;
    --with-app) SENSE=(--with-sense); APP=1; shift ;;
    --teardown) TEARDOWN=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

if [[ $TEARDOWN == 1 ]]; then
  exec python3 scripts/demo.py teardown -c "$CONN" "${SENSE[@]}"
fi

python3 scripts/demo.py deploy -c "$CONN" --warehouse "$WAREHOUSE" "${SENSE[@]}"
if [[ $APP == 1 ]]; then
  echo "==> 6 Comparison app"
  bash app/deploy_app.sh "$CONN" "$WAREHOUSE"
fi

echo
echo "Done. Check the three revenue definitions:"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.ANALYTICS.SALES_SV METRICS lines.revenue);"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.ANALYTICS.FINANCE_SV METRICS recognized.revenue);"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.ANALYTICS.MARKETING_SV METRICS attributed.revenue);"
