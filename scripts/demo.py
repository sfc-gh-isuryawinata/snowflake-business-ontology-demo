#!/usr/bin/env python3
"""Deploy or tear down one copy of the demo (everything except the comparison app).

    python3 scripts/demo.py deploy   -c <connection> [--instance NAME] [--warehouse WH] [--with-sense]
    python3 scripts/demo.py teardown -c <connection> [--instance NAME] [--with-sense]

Each --instance is an independent copy: its own database (ONTOLOGY_DEMO_<NAME>) and its own nested
ontology domains ("Ontology Demo <NAME>" > Retail Core, Sales, Finance, Marketing), so several copies
can run side by side and be torn down one at a time. Without --instance the copy is ONTOLOGY_DEMO /
"Ontology Demo".

In a Snowsight Workspace notebook (active session, no connection needed):

    import demo
    demo.deploy(instance="ACME", warehouse="COMPUTE_WH", with_sense=True)
    demo.teardown(instance="ACME")

Every step is idempotent; see README "Idempotency". The comparison app deploys with the Snowflake CLI
(snow app deploy), so it is deployed separately with app/deploy_app.sh (deploy.sh --with-app runs both).
"""
import argparse
import pathlib
import sys

import ontology
import sense
from instance import Instance
from sfexec import Runner

ROOT = pathlib.Path(__file__).resolve().parent.parent
SQL = ROOT / "sql"


def _inst(instance):
    return instance if isinstance(instance, Instance) else Instance(instance)


def deploy(connection=None, warehouse="COMPUTE_WH", with_sense=False, session=None, instance=None):
    db, inst = Runner(connection, session), _inst(instance)
    variables = inst.variables(warehouse)
    print(f"Deploying copy '{inst}': database {inst.db}, ontology domain {inst.parent}")
    print("==> 1 Sample data (RETAIL, FINANCE, MARKETING)")
    db.file(SQL / "01_data.sql", variables)
    print("==> 2 Department semantic views (SALES_SV, FINANCE_SV, MARKETING_SV)")
    db.file(SQL / "02_semantic_views.sql", variables)
    print(f"==> 3 Business Ontology ({inst.parent} > Retail Core, Sales, Finance, Marketing)")
    ontology.apply(ontology.Ontology(session=db.session, connection=db.connection, instance=inst),
                   ontology.load_specs(inst))
    print("==> 4 Agents: semantic views only, ontology + semantic views")
    db.file(SQL / "04_agents.sql", variables)
    if with_sense:
        print("==> 5 Cortex Sense context RETAIL_360 + third agent")
        sense.apply(connection=db.connection, session=db.session, instance=inst, warehouse=warehouse)
        db.file(SQL / "05_sense_agent.sql", variables)


def teardown(connection=None, with_sense=None, session=None, instance=None):
    """Remove this copy only. with_sense=None tries the Sense context and only warns if this role can't."""
    db, inst = Runner(connection, session), _inst(instance)
    print(f"Tearing down copy '{inst}': database {inst.db}, ontology domain {inst.parent}")
    print("==> Comparison app (application service, build EAI, role)")
    for stmt in (f"DROP APPLICATION SERVICE IF EXISTS {inst.app}",
                 f"DROP EXTERNAL ACCESS INTEGRATION IF EXISTS {inst.build_eai}",
                 f"DROP ROLE IF EXISTS {inst.app_role}"):
        try:
            db.value(stmt)
        except RuntimeError as err:
            if "does not exist" not in str(err).lower():  # e.g. APP schema already gone
                raise

    print("==> Cortex Sense context")
    try:
        sense.destroy(connection=db.connection, session=db.session, instance=inst)
    except RuntimeError as err:
        if with_sense or "cortex_sense_builder" not in str(err).lower():
            raise
        print(f"WARNING: {err}")

    # Before the data, so no ontology link is left pointing at a dropped object.
    print("==> Ontology domains")
    ontology.destroy(ontology.Ontology(session=db.session, connection=db.connection, instance=inst),
                     ontology.load_specs(inst))
    print(f"==> {inst.db} database")
    db.file(SQL / "99_teardown.sql", inst.variables())
    print("Done.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["deploy", "teardown"])
    parser.add_argument("-c", "--connection", required=True)
    parser.add_argument("--instance", help="name of this demo copy (default: the unnamed copy)")
    parser.add_argument("--warehouse", default="COMPUTE_WH")
    parser.add_argument("--with-sense", action="store_true")
    args = parser.parse_args()
    try:
        if args.action == "deploy":
            deploy(args.connection, args.warehouse, args.with_sense, instance=args.instance)
        else:
            teardown(args.connection, with_sense=True if args.with_sense else None, instance=args.instance)
    except RuntimeError as err:
        sys.exit(f"error: {err}")


if __name__ == "__main__":
    main()
