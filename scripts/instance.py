"""Names for one copy (instance) of the demo, so several copies can run side by side in one account.

    Instance()        -> database ONTOLOGY_DEMO,      ontology parent domain "Ontology Demo"
    Instance("ACME")  -> database ONTOLOGY_DEMO_ACME, ontology parent domain "Ontology Demo ACME"

Every copy has its own database (data, semantic views, agents, Cortex Sense context, app), app role and
build integration. Its four ontology domains (Retail Core, Sales, Finance, Marketing) are subdomains of
the copy's parent domain, so each copy keeps its own definitions and can be torn down on its own.
"""
import re

NAME_RE = re.compile(r"^[A-Z][A-Z0-9_]{0,29}$")


class Instance:
    def __init__(self, name=None):
        name = (name or "").strip().upper() or None
        if name and not NAME_RE.match(name):
            raise RuntimeError(f"instance name {name!r}: use letters, digits and _ (start with a letter, max 30)")
        self.name = name
        suffix = f"_{name}" if name else ""
        self.db = f"ONTOLOGY_DEMO{suffix}"
        self.parent = f"Ontology Demo {name}" if name else "Ontology Demo"
        self.app_role = f"{self.db}_APP_ROLE"
        self.build_eai = f"{self.db}_BUILD_EAI"
        self.app = f"{self.db}.APP.COMPARISON_APP"

    def domain(self, child):
        """Full path of one of this copy's ontology domains, e.g. 'Ontology Demo.Sales'."""
        return f"{self.parent}.{child}"

    def variables(self, warehouse="COMPUTE_WH"):
        """`<% name %>` substitutions for sql/*.sql and cortex_sense/scope.yaml."""
        return {"db": self.db, "parent": self.parent, "app_role": self.app_role,
                "build_eai": self.build_eai, "warehouse": warehouse}

    def __str__(self):
        return self.name or "default"
