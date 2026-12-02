#!/usr/bin/env bash
# One-command, idempotent deploy of the multi-domain Business Ontology demo. Safe to re-run.
#
#   bash deploy.sh <connection> [options]
#     --warehouse <name>   warehouse for agents, Sense build and app (default COMPUTE_WH)
#     --with-sense         Cortex Sense context + third agent (needs SNOWFLAKE.CORTEX_SENSE_BUILDER)
#     --with-app           comparison app on Snowpark Container Services (needs Docker; implies --with-sense)
#     --teardown           remove everything this repo creates
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: bash deploy.sh <connection> [--warehouse WH] [--with-sense] [--with-app] [--teardown]}"
shift
WAREHOUSE=COMPUTE_WH; SENSE=0; APP=0; TEARDOWN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --warehouse) WAREHOUSE="$2"; shift 2 ;;
    --with-sense) SENSE=1; shift ;;
    --with-app) SENSE=1; APP=1; shift ;;
    --teardown) TEARDOWN=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
sql() { snow sql -c "$CONN" "$@" >/dev/null; }

if [[ $TEARDOWN == 1 ]]; then
  echo "==> Comparison app (service, compute pool, role)"
  sql -q "DROP SERVICE IF EXISTS ONTOLOGY_DEMO.APP.COMPARISON_APP" 2>/dev/null || true
  sql -q "DROP COMPUTE POOL IF EXISTS ONTOLOGY_DEMO_POOL" 2>/dev/null || true
  sql -q "DROP ROLE IF EXISTS ONTOLOGY_DEMO_APP_ROLE"
  if python3 -c "import yaml" 2>/dev/null; then
    echo "==> Cortex Sense context"
    python3 scripts/sense.py destroy -c "$CONN" || true
  fi
  echo "==> Ontology domains"   # before the data, so no link is left pointing at a dropped object
  python3 scripts/ontology.py destroy -c "$CONN"
  echo "==> ONTOLOGY_DEMO database"
  sql -f sql/99_teardown.sql
  echo "Done."
  exit 0
fi

echo "==> 1 Sample data (RETAIL, FINANCE, MARKETING)"
sql -f sql/01_data.sql
echo "==> 2 Department semantic views (SALES_SV, FINANCE_SV, MARKETING_SV)"
sql -f sql/02_semantic_views.sql
echo "==> 3 Business Ontology (Retail Core, Sales, Finance, Marketing)"
python3 scripts/ontology.py apply -c "$CONN"
echo "==> 4 Agents: semantic views only, ontology + semantic views"
sql -f sql/03_agents.sql -D "warehouse=$WAREHOUSE"
if [[ $SENSE == 1 ]]; then
  echo "==> 5 Cortex Sense context RETAIL_360 + third agent"
  python3 scripts/sense.py apply -c "$CONN"
  sql -f sql/05_sense_agent.sql -D "warehouse=$WAREHOUSE"
fi
if [[ $APP == 1 ]]; then
  echo "==> 6 Comparison app"
  bash app/deploy_app.sh "$CONN" "$WAREHOUSE"
fi

echo
echo "Done. Check the three revenue definitions:"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.ANALYTICS.SALES_SV METRICS lines.revenue);"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.ANALYTICS.FINANCE_SV METRICS recognized.revenue);"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.ANALYTICS.MARKETING_SV METRICS attributed.revenue);"
