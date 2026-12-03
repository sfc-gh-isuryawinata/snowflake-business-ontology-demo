"""Run SQL from the demo scripts, locally or inside Snowflake.

Inside Snowflake (a Snowsight Workspace notebook) the active Snowpark session is used. Elsewhere,
statements go through the Snowflake CLI: `snow sql -c <connection>`. Standard library only.
"""
import json
import os
import pathlib
import re
import subprocess
import tempfile


def active_session():
    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:  # not installed, or no session outside Snowflake
        return None


class Runner:
    """Executes SQL on a Snowpark session if there is one, else on a named `snow` connection."""

    def __init__(self, connection=None, session=None):
        self.session = session or (None if connection else active_session())
        self.connection = connection
        if self.session is None and not connection:
            raise RuntimeError("no Snowflake session: pass a snow CLI connection name (-c <connection>)")

    def value(self, sql):
        """Run one statement and return the first column of its first row (None if no rows)."""
        if self.session is not None:
            try:
                rows = self.session.sql(sql).collect()
            except Exception as exc:  # SnowparkSQLException etc.: same error type as the CLI path
                raise RuntimeError(str(exc)) from None
            return rows[0][0] if rows else None
        fd, path = tempfile.mkstemp(suffix=".sql")  # a file keeps $$-quoted JSON intact
        try:
            with os.fdopen(fd, "w") as f:
                f.write(sql)
            proc = subprocess.run(["snow", "sql", "-c", self.connection, "--format", "json", "-f", path],
                                  capture_output=True, text=True)
        finally:
            os.unlink(path)
        if proc.returncode != 0:
            raise RuntimeError((proc.stderr or proc.stdout).strip())
        rows = json.loads(proc.stdout)
        while isinstance(rows, list) and rows and isinstance(rows[0], list):
            rows = rows[-1]  # multi-statement output nests lists; keep the last
        return next(iter(rows[0].values())) if rows else None

    def json(self, sql):
        raw = self.value(sql)
        return json.loads(raw) if isinstance(raw, str) else (raw or {})

    def file(self, path, variables=None):
        """Run a .sql file statement by statement, substituting `<% name %>` variables."""
        text = pathlib.Path(path).read_text()
        for name, val in (variables or {}).items():
            text = re.sub(r"<%\s*" + re.escape(name) + r"\s*%>", val, text)
        if self.session is None:  # the CLI runs a whole file in one call
            self.value(text)
            return
        for statement in split_statements(text):
            self.value(statement)


def split_statements(text):
    """Split SQL on `;`, ignoring semicolons inside quotes, $$ blocks and -- comments."""
    statements, buf, i, n = [], [], 0, len(text)
    while i < n:
        if text.startswith("$$", i):
            end = text.find("$$", i + 2)
            end = n if end < 0 else end + 2
            buf.append(text[i:end]); i = end
        elif text[i] == "'":
            j = i + 1
            while j < n:
                if text.startswith("''", j):  # escaped quote inside the literal
                    j += 2
                elif text[j] == "'":
                    break
                else:
                    j += 1
            buf.append(text[i:j + 1]); i = j + 1
        elif text.startswith("--", i):
            end = text.find("\n", i)
            i = n if end < 0 else end + 1
        elif text[i] == ";":
            stmt = "".join(buf).strip()
            if stmt:
                statements.append(stmt)
            buf = []; i += 1
        else:
            buf.append(text[i]); i += 1
    tail = "".join(buf).strip()
    if tail:
        statements.append(tail)
    return statements
