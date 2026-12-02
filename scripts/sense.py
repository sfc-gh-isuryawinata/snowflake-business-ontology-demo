#!/usr/bin/env python3
"""Create or update the demo's Cortex Sense context from cortex_sense/scope.yaml.

    python3 scripts/sense.py apply   -c <connection>            # create / sync scope (no rebuild if unchanged)
    python3 scripts/sense.py apply   -c <connection> --rebuild  # also force a reprocess (paid)
    python3 scripts/sense.py status  -c <connection>
    python3 scripts/sense.py destroy -c <connection>            # irreversible: deletes the context

Requires the SNOWFLAKE.CORTEX_SENSE_BUILDER database role and PyYAML (pip install pyyaml).
Idempotent: the scope is written, and a build queued, only when the stored scope differs from the repo
(sources, warehouse or managing domain). The managing domain ("Retail Core") is resolved to its id on
the target account. Once bound, the server keeps that binding for the life of the context.

The interactive equivalent is the Cortex Code `cortex-sense` skill, which this file mirrors.
"""
import argparse
import json
import os
import pathlib
import secrets
import subprocess
import sys
import tempfile
from datetime import datetime, timezone

try:
    import yaml
except ImportError:
    sys.exit("error: scripts/sense.py needs PyYAML (pip install pyyaml)")

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCOPE_FILE = ROOT / "cortex_sense" / "scope.yaml"
DATABASE, SCHEMA, NAME = "ONTOLOGY_DEMO", "SENSE", "RETAIL_360"
MANAGING_DOMAIN = "Retail Core"
DESCRIPTION = ("Retail orders, customers, products, returns and marketing campaigns across Sales, Finance and "
               "Marketing. Use for revenue (bookings, recognized and attributed), active customers, refunds, "
               "campaign attribution and engagement, and questions that cross department definitions.")
COMPARED = ("sources", "warehouse", "managing_domain_id")


def run_sql(connection, sql):
    """Run one statement from a temp file (keeps $$-quoted JSON intact) and return the first value."""
    fd, path = tempfile.mkstemp(suffix=".sql")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(sql)
        proc = subprocess.run(["snow", "sql", "-c", connection, "--format", "json", "-f", path],
                              capture_output=True, text=True)
    finally:
        os.unlink(path)
    if proc.returncode != 0:
        raise RuntimeError((proc.stderr or proc.stdout).strip())
    rows = json.loads(proc.stdout)
    while isinstance(rows, list) and rows and isinstance(rows[0], list):
        rows = rows[-1]
    return next(iter(rows[0].values())) if rows else None


def builder(connection, action, **params):
    payload = json.dumps({"action": action, "parameters": {
        "name": NAME, "database_name": DATABASE, "schema_name": SCHEMA, **params}})
    if "$$" in payload:
        raise RuntimeError("payload contains $$")
    raw = run_sql(connection, f"SELECT SYSTEM$CORTEX_AGENT_CORTEX_CONTEXT_BUILDER($${payload}$$)")
    value = json.loads(raw) if isinstance(raw, str) else raw or {}
    if value.get("error"):
        raise RuntimeError(f"{action}: {value['error']}")
    return value.get("response_structured", {})


def desired_scope(connection):
    scope = yaml.safe_load(SCOPE_FILE.read_text())
    summary = json.loads(run_sql(connection, "SELECT SYSTEM$GET_ONTOLOGY_SUMMARY()"))
    ids = [d.get("domainId") for d in summary.get("domains", []) if d.get("name") == MANAGING_DOMAIN]
    if not ids:
        raise RuntimeError(f"ontology domain '{MANAGING_DOMAIN}' not found; run scripts/ontology.py apply first")
    scope["managing_domain_id"] = str(ids[0])
    return scope


def stored_scope(connection):
    try:
        content = builder(connection, "get-stage-file", path="scope.yaml").get("content")
    except RuntimeError as err:
        if "not exist" in str(err).lower() or "not found" in str(err).lower():
            return None
        raise
    return yaml.safe_load(content) if content else None


def apply(connection, rebuild):
    try:
        builder(connection, "create-context")
        print(f"+ context {DATABASE}.{SCHEMA}.{NAME}")
    except RuntimeError as err:
        if "alreadyexists" not in str(err).replace(" ", "").lower() and "already exists" not in str(err).lower():
            raise
        print(f"= context {DATABASE}.{SCHEMA}.{NAME}")

    want, have = desired_scope(connection), stored_scope(connection)
    changed = have is None or any(want.get(k) != have.get(k) for k in COMPARED)
    if changed:
        now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        version = f"v-{now[:10].replace('-', '')}-{now[11:19].replace(':', '')}-{secrets.token_hex(3)}"
        want.update(status="active", version_id=version, updated_at=now,
                    created_at=(have or {}).get("created_at", now), description_synced_version=version)
        content = yaml.safe_dump(want, sort_keys=False)
        builder(connection, "put-stage-file", path=f"scope_{version}.yaml", content=content, overwrite=False)
        builder(connection, "put-stage-file", path="scope.yaml", content=content, overwrite=True)
        print(f"+ scope {version}")
    else:
        print("= scope unchanged")

    run_sql(connection, f"ALTER CORTEX SENSE {DATABASE}.{SCHEMA}.{NAME} SET COMMENT = $${DESCRIPTION}$$")
    if changed or rebuild:
        queued = builder(connection, "force-reprocess").get("force_reprocess_queued")
        print("+ build queued (runs in the background; minutes to hours)" if queued else "! build not queued")


def status(connection):
    ctx = builder(connection, "get-context").get("cortex_context", {})
    print(json.dumps({k: ctx.get(k) for k in ("name", "database_name", "schema_name", "last_processed_at")}, indent=2))


def destroy(connection):
    try:
        print("- context" if builder(connection, "delete-context").get("deleted") else "! context not deleted")
    except RuntimeError as err:
        if "not found" in str(err).lower() or "not exist" in str(err).lower():
            print("= context not present")
        else:
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["apply", "status", "destroy"])
    parser.add_argument("-c", "--connection", required=True)
    parser.add_argument("--rebuild", action="store_true", help="force a reprocess even if the scope is unchanged")
    args = parser.parse_args()
    try:
        if args.action == "apply":
            apply(args.connection, args.rebuild)
        elif args.action == "status":
            status(args.connection)
        else:
            destroy(args.connection)
    except RuntimeError as err:
        sys.exit(f"error: {err}")


if __name__ == "__main__":
    main()
