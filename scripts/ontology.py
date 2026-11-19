#!/usr/bin/env python3
"""Reconcile the Retail Sales Business Ontology against ontology/retail_sales.json.

    python3 scripts/ontology.py apply   -c <connection>   # create whatever is missing
    python3 scripts/ontology.py destroy -c <connection>   # remove the domain and everything in it

`apply` is idempotent: it reads the live ontology first and only writes the domain, nodes,
relationships and representations that are not there yet. Nodes left as drafts by an
interrupted run are approved. Existing nodes are never modified, so editing a description in
the JSON after the first run needs `destroy` + `apply`.

Uses the Snowflake CLI (`snow sql`) and the standard library only.
"""
import argparse
import json
import pathlib
import subprocess
import sys

SPEC = pathlib.Path(__file__).resolve().parent.parent / "ontology" / "retail_sales.json"


class Ontology:
    def __init__(self, connection):
        self.connection = connection

    def call(self, sql, check=True):
        """Run one statement returning a single SYSTEM$ JSON value; return it parsed."""
        proc = subprocess.run(
            ["snow", "sql", "-c", self.connection, "--format", "json", "-q", sql],
            capture_output=True, text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError((proc.stderr or proc.stdout).strip())
        rows = json.loads(proc.stdout)
        while isinstance(rows, list) and rows and isinstance(rows[0], list):
            rows = rows[-1]  # multi-statement output nests lists; keep the last
        value = json.loads(next(iter(rows[0].values())))
        if check and value.get("error"):
            raise RuntimeError(value.get("errorMessage", value))
        return value


def lit(value):
    """SQL string literal for a value (JSON objects are serialised once, then escaped once)."""
    if value is None:
        return "NULL"
    if not isinstance(value, str):
        value = json.dumps(value)
    return "'" + value.replace("\\", "\\\\").replace("'", "''") + "'"


def asset_key(term_id, ref):
    return (str(term_id), (ref.get("fqn") or "").upper(), (ref.get("dimensionName") or "").upper(),
            (ref.get("subObjectName") or "").upper())


def load_state(db, domain):
    summary = db.call("SELECT SYSTEM$GET_ONTOLOGY_SUMMARY()")
    domain_id = next((d.get("domainId") or d.get("id") for d in summary.get("domains", [])
                      if d.get("name") == domain), None)
    if domain_id is None:
        return None, {}, {}, set(), set()
    active = {t["name"]: t["termId"] for t in
              db.call(f"SELECT SYSTEM$GET_ONTOLOGY_TERM_LIST({lit(domain)})").get("terms", [])}
    drafts = {t["name"]: t["termId"] for t in
              db.call(f"SELECT SYSTEM$GET_ONTOLOGY_TERM_DRAFTS({lit(domain)}, '500', '0')").get("terms", [])
              if t.get("draftKind") != "EDIT" and t.get("status") == "DRAFT"}
    graph = db.call("SELECT SYSTEM$GET_ONTOLOGY_GRAPH("
                    + lit({"domainName": domain, "includeAssociations": True}) + ")")
    edges = {(r["sourceTermId"], r["targetTermId"], r["relationshipType"]) for r in graph.get("relationships", [])}
    assets = {asset_key(a["termId"], a) for a in graph.get("associations", [])}
    return domain_id, active, drafts, edges, assets


def apply(db, spec):
    name = spec["domain"]["name"]
    domain_id, active, drafts, edges, assets = load_state(db, name)

    if domain_id is None:
        domain_id = db.call(f"SELECT SYSTEM$CREATE_ONTOLOGY_DOMAIN({lit(name)}, {lit(spec['domain']['description'])})")["domainId"]
        print(f"+ domain {name}")
    else:
        print(f"= domain {name}")

    ids = dict(active)
    to_approve = []
    for node in spec["nodes"]:
        n = node["name"]
        if n in active:
            print(f"= node {n}")
            continue
        if n in drafts:
            ids[n] = drafts[n]
        else:
            payload = {k: v for k, v in node.items()}
            payload.update(domainId=str(domain_id), sourceType="MANUAL")
            ids[n] = db.call(f"SELECT SYSTEM$DRAFT_ONTOLOGY_TERM({lit(payload)})")["termId"]
        to_approve.append(ids[n])
        print(f"+ node {n}")
    if to_approve:
        result = db.call(f"SELECT SYSTEM$APPROVE_ALL_ONTOLOGY_TERMS({lit(to_approve)}, 'ACTIVE')")
        if result.get("failed"):
            raise RuntimeError(f"node approval failed: {result}")

    for rel in spec["relationships"]:
        src, tgt, typ, label = ids[rel["source"]], ids[rel["target"]], rel["type"], rel.get("label")
        desc = f"{rel['source']} -{label or typ}-> {rel['target']}"
        if (src, tgt, typ) in edges:
            print(f"= edge {desc}")
            continue
        try:
            db.call(f"SELECT SYSTEM$CREATE_ONTOLOGY_RELATIONSHIP({lit(src)}, {lit(tgt)}, {lit(typ)}, {lit(label)}, 'MANUAL')")
        except RuntimeError as err:
            # Older releases reject the provenance argument and a NULL label; retry the short form.
            if "may not be null" not in str(err) and "too many arguments" not in str(err):
                raise
            tail = f", {lit(label)}" if label else ""
            db.call(f"SELECT SYSTEM$CREATE_ONTOLOGY_RELATIONSHIP({lit(src)}, {lit(tgt)}, {lit(typ)}{tail})")
        print(f"+ edge {desc}")

    for rep in spec["representations"]:
        term_id, ref = ids[rep["node"]], rep["ref"]
        desc = f"{rep['node']} -> {ref['fqn']}" + "".join(
            f".{ref[k]}" for k in ("dimensionName", "subObjectName") if ref.get(k))
        if asset_key(term_id, ref) in assets:
            print(f"= link {desc}")
            continue
        db.call(f"SELECT SYSTEM$CREATE_ONTOLOGY_ASSOCIATION({lit(term_id)}, {lit(ref)}, {lit(rep['role'])}, 'MANUAL')")
        print(f"+ link {desc}")

    # Read back: writes are only trusted once they show up in the graph.
    _, active, _, edges, assets = load_state(db, name)
    missing = [n["name"] for n in spec["nodes"] if n["name"] not in active]
    if missing or len(edges) < len(spec["relationships"]) or len(assets) < len(spec["representations"]):
        raise RuntimeError(f"read-back mismatch: missing nodes {missing}, "
                           f"{len(edges)}/{len(spec['relationships'])} edges, "
                           f"{len(assets)}/{len(spec['representations'])} links")
    print(f"ok: {len(active)} nodes, {len(edges)} edges, {len(assets)} links in '{name}'")


def destroy(db, spec):
    name = spec["domain"]["name"]
    domain_id, active, drafts, _, _ = load_state(db, name)
    if domain_id is None:
        print(f"= domain {name} not present")
        return
    ids = {**drafts, **active}
    # Dependents first: a node with links or edges can't be deleted, nor a domain with nodes.
    for rep in spec["representations"]:
        if rep["node"] in ids:
            db.call(f"SELECT SYSTEM$DELETE_ONTOLOGY_ASSOCIATION({lit(ids[rep['node']])}, {lit(rep['ref'])})", check=False)
    for rel in spec["relationships"]:
        if rel["source"] in ids and rel["target"] in ids:
            db.call(f"SELECT SYSTEM$DELETE_ONTOLOGY_RELATIONSHIP({lit(ids[rel['source']])}, {lit(ids[rel['target']])})", check=False)
    for n, term_id in ids.items():
        db.call(f"SELECT SYSTEM$DELETE_ONTOLOGY_TERM({lit(term_id)})")
        print(f"- node {n}")
    db.call(f"SELECT SYSTEM$DELETE_ONTOLOGY_DOMAIN({lit(str(domain_id))})")
    print(f"- domain {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["apply", "destroy"])
    parser.add_argument("-c", "--connection", required=True, help="snow CLI connection name")
    args = parser.parse_args()
    spec = json.loads(SPEC.read_text())
    try:
        (apply if args.action == "apply" else destroy)(Ontology(args.connection), spec)
    except RuntimeError as err:
        sys.exit(f"error: {err}")


if __name__ == "__main__":
    main()
