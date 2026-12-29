"""Comparison API: runs one question through the three demo agents side by side.

Agents are called with SNOWFLAKE.CORTEX.DATA_AGENT_RUN over a Snowflake driver session, not the
agents REST endpoint: today the REST/SQL-API path returns no Business Ontology results.

On Snowflake App Runtime the session uses the OAuth token mounted at /snowflake/session/token
(owner's rights: app.yml execute_as_role). Locally it uses a named connection from
~/.snowflake/connections.toml (SNOWFLAKE_CONNECTION_NAME).
"""
import json
import os
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import snowflake.connector
from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

TOKEN_PATH = Path("/snowflake/session/token")
STATIC_DIR = Path(__file__).resolve().parent.parent / "frontend" / "dist"  # built on the SAR builder
WAREHOUSE = os.getenv("SNOWFLAKE_WAREHOUSE", "COMPUTE_WH")
AGENT_TIMEOUT_S = int(os.getenv("AGENT_TIMEOUT_S", "240"))

# The copy of the demo this app belongs to (app.yml sets it; see scripts/instance.py).
DEMO_DATABASE = os.getenv("DEMO_DATABASE", "ONTOLOGY_DEMO")
ARMS = [
    {"id": "sv", "label": "Semantic Views only", "agent": f"{DEMO_DATABASE}.AGENTS.AGENT_SV_ONLY"},
    {"id": "bon", "label": "Business Ontology + Semantic Views", "agent": f"{DEMO_DATABASE}.AGENTS.AGENT_BON_SV"},
    {"id": "sense", "label": "Cortex Sense + Ontology + Semantic Views",
     "agent": f"{DEMO_DATABASE}.AGENTS.AGENT_SENSE_BON_SV"},
]
# Governed definitions an answer can name; used to show which definition each arm disclosed.
DEFINITION_RE = re.compile(r"\b(Sales|Finance|Marketing|Retail Core)\.(Revenue|Active Customer|Refund|Customer)\b")

_local = None
_local_lock = threading.Lock()

app = FastAPI(title="Ontology comparison", docs_url=None, redoc_url=None)


def connect():
    if TOKEN_PATH.exists():
        optional = {k: os.environ[v] for k, v in (
            ("database", "SNOWFLAKE_DATABASE"), ("schema", "SNOWFLAKE_SCHEMA"),
            ("protocol", "SNOWFLAKE_PROTOCOL"), ("port", "SNOWFLAKE_PORT")) if os.environ.get(v)}
        return snowflake.connector.connect(
            host=os.environ["SNOWFLAKE_HOST"],
            account=os.environ["SNOWFLAKE_ACCOUNT"],
            authenticator="oauth",
            token_file_path=str(TOKEN_PATH),  # re-read on each connect, so rotation is picked up
            warehouse=WAREHOUSE,
            **optional,
        )
    # Local dev: one cached connection, so browser-based sign-in happens once, not per request.
    global _local
    with _local_lock:  # the three arms start together; sign in only once
        if _local is None or _local.is_closed():
            _local = snowflake.connector.connect(
                connection_name=os.getenv("SNOWFLAKE_CONNECTION_NAME", "default"), warehouse=WAREHOUSE)
        return _local


def summarize_input(tool_input):
    """The part of a tool call worth showing: a search query or a SQL statement."""
    if not isinstance(tool_input, dict):
        return str(tool_input)[:500]
    for key in ("query", "sql", "statement", "question"):
        if tool_input.get(key):
            return str(tool_input[key])
    return json.dumps(tool_input)[:500]


def parse_run(raw):
    """Normalise a DATA_AGENT_RUN response into answer text, a tool timeline and warnings."""
    response = json.loads(raw)
    content = response.get("content", [])
    answer = "".join(c.get("text", "") for c in content if c.get("type") == "text")
    steps, by_id = [], {}
    for c in content:
        if c.get("type") == "tool_use":
            use = c["tool_use"]
            step = {"tool": use.get("name"), "type": use.get("type"), "input": summarize_input(use.get("input")),
                    "status": None, "sql": None}
            by_id[use.get("tool_use_id")] = step
            steps.append(step)
        elif c.get("type") == "tool_result":
            result = c["tool_result"]
            step = by_id.get(result.get("tool_use_id"))
            if step is None:
                continue
            step["status"] = result.get("status")
            for part in result.get("content", []):
                payload = part.get("json") if isinstance(part, dict) else None
                if isinstance(payload, dict) and payload.get("sql"):
                    step["sql"] = payload["sql"]
    warnings = [w if isinstance(w, str) else json.dumps(w) for w in response.get("warnings") or []]
    return {"answer": answer, "steps": steps, "warnings": warnings,
            "definitions": sorted(set(".".join(m) for m in DEFINITION_RE.findall(answer)))}


def run_arm(arm, question):
    payload = json.dumps({"messages": [{"role": "user", "content": [{"type": "text", "text": question}]}]})
    started = time.monotonic()
    result = {"id": arm["id"], "label": arm["label"], "agent": arm["agent"]}
    try:
        conn = connect()
        try:
            with conn.cursor() as cur:
                cur.execute(f"ALTER SESSION SET STATEMENT_TIMEOUT_IN_SECONDS = {AGENT_TIMEOUT_S}")
                cur.execute("SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN(%s, %s)", (arm["agent"], payload))
                result.update(parse_run(cur.fetchone()[0]), error=None)
        finally:
            if conn is not _local:
                conn.close()
    except Exception as exc:  # one failing arm must not blank the page
        result.update(answer="", steps=[], warnings=[], definitions=[], error=str(exc)[:1000])
    result["latency_ms"] = int((time.monotonic() - started) * 1000)
    return result


class Ask(BaseModel):
    question: str = Field(min_length=3, max_length=500)
    arms: list[str] | None = None


@app.post("/api/ask")
def ask(body: Ask):
    arms = [a for a in ARMS if body.arms is None or a["id"] in body.arms]
    if not arms:
        raise HTTPException(400, "no known arms requested")
    with ThreadPoolExecutor(max_workers=len(arms)) as pool:
        results = list(pool.map(lambda a: run_arm(a, body.question), arms))
    return {"question": body.question, "results": results}


@app.get("/api/arms")
def arms():
    return ARMS


@app.get("/healthz")
def healthz():
    return {"ok": True}


@app.middleware("http")
async def security_headers(request, call_next):
    response = await call_next(request)
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
        "script-src 'self'; connect-src 'self'; frame-ancestors 'none'")
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    return response


if STATIC_DIR.exists():
    app.mount("/assets", StaticFiles(directory=STATIC_DIR / "assets"), name="assets")

    @app.get("/{path:path}")
    def spa(path: str):
        return FileResponse(STATIC_DIR / "index.html")
