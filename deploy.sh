#!/usr/bin/env bash
# One-command, idempotent deploy of the Business Ontology demo. Safe to re-run.
#   ./deploy.sh <connection> [warehouse]     # warehouse defaults to COMPUTE_WH
#   ./deploy.sh <connection> --teardown      # remove everything
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: ./deploy.sh <connection> [warehouse | --teardown]}"
ARG="${2:-COMPUTE_WH}"

if [[ "$ARG" == "--teardown" ]]; then
  echo "==> Removing ontology domain"
  python3 scripts/ontology.py destroy -c "$CONN"
  echo "==> Dropping ONTOLOGY_DEMO database"
  snow sql -c "$CONN" -f sql/99_teardown.sql >/dev/null
  echo "Done."
  exit 0
fi

WAREHOUSE="$ARG"
echo "==> 1/4 Sample data (ONTOLOGY_DEMO.RETAIL)"
snow sql -c "$CONN" -f sql/01_data.sql >/dev/null
echo "==> 2/4 Semantic view (RETAIL_SALES_SV)"
snow sql -c "$CONN" -f sql/02_semantic_view.sql >/dev/null
echo "==> 3/4 Business Ontology (Retail Sales domain)"
python3 scripts/ontology.py apply -c "$CONN"
echo "==> 4/4 Cortex Agent (RETAIL_SALES_AGENT, warehouse $WAREHOUSE)"
snow sql -c "$CONN" -f sql/03_agent.sql -D "warehouse=$WAREHOUSE" >/dev/null

echo
echo "Done. Check the numbers:"
echo "  SELECT * FROM SEMANTIC_VIEW(ONTOLOGY_DEMO.RETAIL.RETAIL_SALES_SV METRICS order_lines.net_revenue, average_order_value);"
echo "Then open Snowsight > Catalog > Business Ontology > Retail Sales, and AI & ML > Agents > Retail Sales Agent."
