#!/usr/bin/env bash
# One-command, idempotent deploy of the multi-domain Business Ontology demo. Safe to re-run.
#
#   bash deploy.sh <connection> [options]
#     --instance <NAME>    which copy of the demo (default: the unnamed copy). Each copy has its own
#                          database ONTOLOGY_DEMO_<NAME> and nested ontology domains
#                          "Ontology Demo <NAME>" > Retail Core / Sales / Finance / Marketing,
#                          so several copies can run side by side.
#     --warehouse <name>   warehouse for agents, Sense build and app (default COMPUTE_WH)
#     --with-sense         Cortex Sense context + third agent (needs SNOWFLAKE.CORTEX_SENSE_BUILDER, PyYAML)
#     --with-app           comparison app on Snowflake App Runtime (snow CLI >= 3.30; implies --with-sense)
#     --teardown           remove this copy (and only this copy)
#
# The steps live in scripts/demo.py, which a Snowsight Workspace notebook can also run
# (see workspace/deploy_and_teardown.ipynb). This wrapper adds the App Runtime app.
set -euo pipefail
cd "$(dirname "$0")"

CONN="${1:?usage: bash deploy.sh <connection> [--instance NAME] [--warehouse WH] [--with-sense] [--with-app] [--teardown]}"
shift
WAREHOUSE=COMPUTE_WH; INSTANCE=""; SENSE=(); APP=0; TEARDOWN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --instance) INSTANCE="$2"; shift 2 ;;
    --warehouse) WAREHOUSE="$2"; shift 2 ;;
    --with-sense) SENSE=(--with-sense); shift ;;
    --with-app) SENSE=(--with-sense); APP=1; shift ;;
    --teardown) TEARDOWN=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
INST=(); [[ -n "$INSTANCE" ]] && INST=(--instance "$INSTANCE")
# ${a[@]+"${a[@]}"}: an empty array is an unbound variable under set -u in macOS bash 3.2.
OPTS=(${INST[@]+"${INST[@]}"} ${SENSE[@]+"${SENSE[@]}"})

if [[ $TEARDOWN == 1 ]]; then
  exec python3 scripts/demo.py teardown -c "$CONN" ${OPTS[@]+"${OPTS[@]}"}
fi

python3 scripts/demo.py deploy -c "$CONN" --warehouse "$WAREHOUSE" ${OPTS[@]+"${OPTS[@]}"}
if [[ $APP == 1 ]]; then
  echo "==> 6 Comparison app"
  bash app/deploy_app.sh "$CONN" "$WAREHOUSE" "$INSTANCE"
fi

DB="$(cd scripts && python3 -c 'import sys, instance; print(instance.Instance(sys.argv[1]).db)' "$INSTANCE")"
echo
echo "Done. Check the three revenue definitions:"
echo "  SELECT * FROM SEMANTIC_VIEW($DB.ANALYTICS.SALES_SV METRICS lines.revenue);"
echo "  SELECT * FROM SEMANTIC_VIEW($DB.ANALYTICS.FINANCE_SV METRICS recognized.revenue);"
echo "  SELECT * FROM SEMANTIC_VIEW($DB.ANALYTICS.MARKETING_SV METRICS attributed.revenue);"
