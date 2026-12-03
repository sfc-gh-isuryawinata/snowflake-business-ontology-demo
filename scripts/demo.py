#!/usr/bin/env python3
"""Deploy or tear down the demo (everything except the comparison app).

    python3 scripts/demo.py deploy   -c <connection> [--warehouse WH] [--with-sense]
    python3 scripts/demo.py teardown -c <connection> [--with-sense]

In a Snowsight Workspace notebook (active session, no connection needed):

    import demo
    demo.deploy(warehouse="COMPUTE_WH", with_sense=True)
    demo.teardown()

Every step is idempotent; see README "Idempotency". The comparison app deploys with the Snowflake CLI
(snow app deploy), so it is deployed separately with app/deploy_app.sh (deploy.sh --with-app runs both).
"""
import argparse
import pathlib
import sys

import ontology
import sense
from sfexec import Runner

ROOT = pathlib.Path(__file__).resolve().parent.parent
SQL = ROOT / "sql"


def deploy(connection=None, warehouse="COMPUTE_WH", with_sense=False, session=None):
    db = Runner(connection, session)
    variables = {"warehouse": warehouse}
    print("==> 1 Sample data (RETAIL, FINANCE, MARKETING)")
    db.file(SQL / "01_data.sql")
    print("==> 2 Department semantic views (SALES_SV, FINANCE_SV, MARKETING_SV)")
    db.file(SQL / "02_semantic_views.sql")
    print("==> 3 Business Ontology (Retail Core, Sales, Finance, Marketing)")
    ontology.apply(ontology.Ontology(session=db.session, connection=db.connection), ontology.load_specs())
    print("==> 4 Agents: semantic views only, ontology + semantic views")
    db.file(SQL / "04_agents.sql", variables)
    if with_sense:
        print("==> 5 Cortex Sense context RETAIL_360 + third agent")
        sense.apply(connection=db.connection, session=db.session)
        db.file(SQL / "05_sense_agent.sql", variables)


def teardown(connection=None, with_sense=None, session=None):
    """Remove everything. with_sense=None tries the Sense context and only warns if this role can't."""
    db = Runner(connection, session)
    print("==> Comparison app (application service, build EAI, role)")
    for stmt in ("DROP APPLICATION SERVICE IF EXISTS ONTOLOGY_DEMO.APP.COMPARISON_APP",
                 "DROP EXTERNAL ACCESS INTEGRATION IF EXISTS ONTOLOGY_DEMO_BUILD_EAI",
                 "DROP ROLE IF EXISTS ONTOLOGY_DEMO_APP_ROLE"):
        try:
            db.value(stmt)
        except RuntimeError as err:
            if "does not exist" not in str(err).lower():  # e.g. APP schema already gone
                raise

    print("==> Cortex Sense context")
    try:
        sense.destroy(connection=db.connection, session=db.session)
    except RuntimeError as err:
        if with_sense or "cortex_sense_builder" not in str(err).lower():
            raise
        print(f"WARNING: {err}")

    # Before the data, so no ontology link is left pointing at a dropped object.
    print("==> Ontology domains")
    ontology.destroy(ontology.Ontology(session=db.session, connection=db.connection), ontology.load_specs())
    print("==> ONTOLOGY_DEMO database")
    db.file(SQL / "99_teardown.sql")
    print("Done.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["deploy", "teardown"])
    parser.add_argument("-c", "--connection", required=True)
    parser.add_argument("--warehouse", default="COMPUTE_WH")
    parser.add_argument("--with-sense", action="store_true")
    args = parser.parse_args()
    try:
        if args.action == "deploy":
            deploy(args.connection, args.warehouse, args.with_sense)
        else:
            teardown(args.connection, with_sense=True if args.with_sense else None)
    except RuntimeError as err:
        sys.exit(f"error: {err}")


if __name__ == "__main__":
    main()
