#!/usr/bin/env python3
"""Create or update the demo's Cortex Sense context from cortex_sense/scope.yaml.

    python3 scripts/sense.py apply   -c <connection> [--instance NAME]            # create / sync scope
    python3 scripts/sense.py apply   -c <connection> [--instance NAME] --rebuild  # also force a reprocess (paid)
    python3 scripts/sense.py status  -c <connection> [--instance NAME]
    python3 scripts/sense.py destroy -c <connection> [--instance NAME]            # irreversible

In a Snowsight Workspace notebook, call the functions with the active session instead:

    import sense; sense.apply(instance="ACME"); sense.status(instance="ACME"); sense.destroy(instance="ACME")

Requires the SNOWFLAKE.CORTEX_SENSE_BUILDER database role. `apply` also needs PyYAML.
Idempotent: the scope is written, and a build queued, only when the stored scope differs from the repo
(sources, warehouse or managing domain). The context lives in the copy's database, and its managing
domain is the copy's own "Retail Core" subdomain, resolved to its id on the target account. Once bound, the server keeps that binding for the life of the context.

The interactive equivalent is the Cortex Code `cortex-sense` skill, which this file mirrors.
"""
import argparse
import json
import pathlib
import secrets
import sys
from datetime import datetime, timezone

from instance import Instance
from sfexec import Runner

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCOPE_FILE = ROOT / "cortex_sense" / "scope.yaml"
SCHEMA, NAME = "SENSE", "RETAIL_360"
MANAGING_DOMAIN = "Retail Core"  # a subdomain of the copy's parent domain
DESCRIPTION = ("Retail orders, customers, products, returns and marketing campaigns across Sales, Finance and "
               "Marketing. Use for revenue (bookings, recognized and attributed), active customers, refunds, "
               "campaign attribution and engagement, and questions that cross department definitions.")
COMPARED = ("sources", "warehouse", "managing_domain_id")


def _yaml():
    try:
        import yaml
    except ImportError:
        raise RuntimeError("syncing the Cortex Sense scope needs PyYAML (pip install pyyaml)") from None
    return yaml


def _not_found(err):
    text = str(err).lower()
    return "not found" in text or "not exist" in text


def _inst(instance):
    return instance if isinstance(instance, Instance) else Instance(instance)


def fqn(inst):
    return f"{inst.db}.{SCHEMA}.{NAME}"


def builder(db, inst, action, **params):
    payload = json.dumps({"action": action, "parameters": {
        "name": NAME, "database_name": inst.db, "schema_name": SCHEMA, **params}})
    if "$$" in payload:
        raise RuntimeError("payload contains $$")
    value = db.json(f"SELECT SYSTEM$CORTEX_AGENT_CORTEX_CONTEXT_BUILDER($${payload}$$)")
    if value.get("error"):
        raise RuntimeError(f"{action}: {value['error']}")
    return value.get("response_structured", {})


def desired_scope(db, inst, warehouse):
    text = SCOPE_FILE.read_text()
    for key, val in inst.variables(warehouse).items():
        text = text.replace(f"<% {key} %>", val)
    scope = _yaml().safe_load(text)
    domains = db.json("SELECT SYSTEM$GET_ONTOLOGY_SUMMARY()").get("domains", [])
    parents = [d.get("domainId") for d in domains if d.get("name") == inst.parent and not d.get("parentDomainId")]
    ids = [d.get("domainId") for d in domains
           if parents and d.get("name") == MANAGING_DOMAIN and str(d.get("parentDomainId")) == str(parents[0])]
    if not ids:
        raise RuntimeError(f"ontology domain '{inst.domain(MANAGING_DOMAIN)}' not found; apply the ontology first")
    scope["managing_domain_id"] = str(ids[0])
    return scope


def stored_scope(db, inst):
    try:
        content = builder(db, inst, "get-stage-file", path="scope.yaml").get("content")
    except RuntimeError as err:
        if _not_found(err):
            return None
        raise
    return _yaml().safe_load(content) if content else None


def apply(connection=None, rebuild=False, session=None, instance=None, warehouse="COMPUTE_WH"):
    db, inst = Runner(connection, session), _inst(instance)
    try:
        builder(db, inst, "create-context")
        print(f"+ context {fqn(inst)}")
    except RuntimeError as err:
        if "alreadyexists" not in str(err).replace(" ", "").lower():
            raise
        print(f"= context {fqn(inst)}")

    want, have = desired_scope(db, inst, warehouse), stored_scope(db, inst)
    changed = have is None or any(want.get(k) != have.get(k) for k in COMPARED)
    if changed:
        now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        version = f"v-{now[:10].replace('-', '')}-{now[11:19].replace(':', '')}-{secrets.token_hex(3)}"
        want.update(status="active", version_id=version, updated_at=now,
                    created_at=(have or {}).get("created_at", now), description_synced_version=version)
        content = _yaml().safe_dump(want, sort_keys=False)
        builder(db, inst, "put-stage-file", path=f"scope_{version}.yaml", content=content, overwrite=False)
        builder(db, inst, "put-stage-file", path="scope.yaml", content=content, overwrite=True)
        print(f"+ scope {version}")
    else:
        print("= scope unchanged")

    db.value(f"ALTER CORTEX SENSE {fqn(inst)} SET COMMENT = $${DESCRIPTION}$$")
    if changed or rebuild:
        queued = builder(db, inst, "force-reprocess").get("force_reprocess_queued")
        print("+ build queued (runs in the background; minutes to hours)" if queued else "! build not queued")


def status(connection=None, session=None, instance=None):
    ctx = builder(Runner(connection, session), _inst(instance), "get-context").get("cortex_context", {})
    info = {k: ctx.get(k) for k in ("name", "database_name", "schema_name", "last_processed_at")}
    print(json.dumps(info, indent=2))
    return info


def destroy(connection=None, session=None, instance=None):
    """Delete the context. Returns True if it is gone; raises if it may still exist."""
    inst = _inst(instance)
    try:
        deleted = builder(Runner(connection, session), inst, "delete-context").get("deleted")
    except RuntimeError as err:
        if _not_found(err):
            print("= context not present")
            return True
        if "cortex_sense_builder" in str(err).lower():
            raise RuntimeError(f"can't delete {fqn(inst)}: this role lacks SNOWFLAKE.CORTEX_SENSE_BUILDER. "
                               "If you never deployed --with-sense, skip this step.") from None
        raise
    if not deleted:
        raise RuntimeError(f"delete-context did not delete {fqn(inst)}")
    print(f"- context {fqn(inst)}")
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["apply", "status", "destroy"])
    parser.add_argument("-c", "--connection", required=True)
    parser.add_argument("--rebuild", action="store_true", help="force a reprocess even if the scope is unchanged")
    parser.add_argument("--instance", help="name of this demo copy (default: the unnamed copy)")
    parser.add_argument("--warehouse", default="COMPUTE_WH")
    args = parser.parse_args()
    try:
        if args.action == "apply":
            apply(args.connection, args.rebuild, instance=args.instance, warehouse=args.warehouse)
        elif args.action == "status":
            status(args.connection, instance=args.instance)
        else:
            destroy(args.connection, instance=args.instance)
    except RuntimeError as err:
        sys.exit(f"error: {err}")


if __name__ == "__main__":
    main()
