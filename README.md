# Snowflake Business Ontology Demo: one word, three meanings

Sales, Finance and Marketing all say "revenue" and "active customer". Each means something different,
and each team's semantic view is correct for that team. This demo shows what happens when someone asks
"what was our revenue?". It compares three groundings side by side in a React app on Snowpark Container
Services:

| Arm | Agent | Grounding |
| --- | --- | --- |
| 1 | `AGENT_SV_ONLY` | Cortex Analyst over the three department semantic views |
| 2 | `AGENT_BON_SV` | Business Ontology: governed definitions decide which semantic view to query |
| 3 | `AGENT_SENSE_BON_SV` | Cortex Sense context + Business Ontology + semantic views (can also write SQL across departments) |

> Business Ontology and Cortex Sense are preview features and must be enabled on your account. Behaviour may change.

## The story
| Concept | Sales | Finance | Marketing |
| --- | --- | --- | --- |
| **Revenue** | Gross bookings at order placement, before discounts, all but cancelled | Recognized on ship date, net of discounts, minus refunds: **the official reported figure** | Net amount credited to the campaign that acquired the customer |
| **Active Customer** | Ordered in the last 90 days | Recognized revenue in the trailing 12 months | Engaged with a campaign in the last 30 days (includes non-buyers) |

Expected values (trailing 12 months, identical on every deploy):

| | Sales | Finance | Marketing |
| --- | --- | --- | --- |
| Revenue | 3,109,802.00 | 2,532,495.25 | 2,131,955.45 |
| Active customers | 329 | 400 | 475 |

### Why semantic views alone aren't enough
Each semantic view (`SALES_SV`, `FINANCE_SV`, `MARKETING_SV`) is right for its own team, and each has a
metric literally called `REVENUE`. Their comments are terse (`'Revenue'`), as they usually are in real
estates: every team knows what its own revenue means, so nobody writes it down. A semantic view answers
the question it was built for. It can't say:
- which of three `REVENUE` metrics a user means, or which one is official;
- how concepts relate (Refund reduces Finance revenue; Campaign scopes Marketing revenue);
- anything that crosses two views (*recognized revenue by acquisition channel*).

The ontology holds those answers once, in one governed place: a parent domain (`Ontology Demo`) with four
subdomains (`Retail Core` for shared entities, plus `Sales`, `Finance` and `Marketing`), 16 nodes, 17
relationships (some cross-domain) and 17 links to tables, columns and semantic view members.

## What's in the repo
| Path | Purpose |
| --- | --- |
| `sql/01_data.sql` | Deterministic sample data: orders, returns, campaigns, leads, engagement (dates relative to deploy day) |
| `sql/02_semantic_views.sql` | One semantic view per department |
| `ontology/*.json` | The ontology as code, one file per subdomain (applied in name order) |
| `scripts/instance.py` | Names for one copy of the demo (database, parent domain, app role, build integration) |
| `scripts/demo.py` | Every deploy and teardown step except the comparison app; used by `deploy.sh` and the Workspace notebook |
| `scripts/ontology.py` | Reconciles the live ontology with the JSON (`apply` / `destroy`); standard library only |
| `scripts/sfexec.py` | Runs SQL through the active Snowpark session (Workspace) or the `snow` CLI (local) |
| `sql/04_agents.sql` | Arms 1 and 2. Arm 2's spec is rendered by the Cortex Code `business-ontology` skill. (Step 3, the ontology, has no SQL file.) |
| `cortex_sense/scope.yaml`, `scripts/sense.py` | Cortex Sense context `<database>.SENSE.RETAIL_360` (managing domain: the copy's Retail Core) |
| `sql/05_sense_agent.sql` | Arm 3 |
| `app/` | React + TypeScript frontend, FastAPI backend, `app.yml` (Snowflake App Runtime manifest), `deploy_app.sh` |
| `sql/06_app.sql` | App role, grants, build network rule + external access integration |
| `workspace/deploy_and_teardown.ipynb` | Deploy and teardown from a Snowsight Workspace, without the CLI |
| `deploy.sh` | One command for everything, plus teardown |

## Quick start
Prerequisites:
- the [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index) (`snow`) and Python 3
- for `--with-sense`: PyYAML (`pip install pyyaml`) and `GRANT DATABASE ROLE SNOWFLAKE.CORTEX_SENSE_BUILDER TO ROLE <your role>`
- for `--with-app`: Snowflake CLI 3.30+ and an account with serverless App Runtime (`snow app setup --capabilities`); no Docker
- a role that can create databases, roles, ontology domains, external access integrations and application services (ACCOUNTADMIN works)

```bash
git clone https://github.com/sfc-gh-isuryawinata/snowflake-business-ontology-demo && cd snowflake-business-ontology-demo
bash deploy.sh <connection>                          # data, semantic views, ontology, arms 1 and 2
bash deploy.sh <connection> --with-sense             # + Cortex Sense context and arm 3
bash deploy.sh <connection> --with-app               # + comparison app on Snowflake App Runtime (prints its URL)
bash deploy.sh <connection> --teardown               # remove everything
```
Add `--warehouse <name>` if you don't use `COMPUTE_WH`, and `--instance <NAME>` to work on a separate copy
(see below).

### Running several copies at once
Each `--instance` is an independent copy of the whole demo, so several people (or several customer demos)
can share one account:

```bash
bash deploy.sh <connection> --instance ACME --with-app
bash deploy.sh <connection> --instance GLOBEX --with-app
bash deploy.sh <connection> --instance ACME --teardown   # GLOBEX is not touched
```

| Object | Unnamed copy | `--instance ACME` |
| --- | --- | --- |
| Ontology | `Ontology Demo` > Retail Core, Sales, Finance, Marketing | `Ontology Demo ACME` > the same four |
| Database (data, semantic views, agents, Sense context, app) | `ONTOLOGY_DEMO` | `ONTOLOGY_DEMO_ACME` |
| App role / build integration | `ONTOLOGY_DEMO_APP_ROLE` / `ONTOLOGY_DEMO_BUILD_EAI` | `ONTOLOGY_DEMO_ACME_APP_ROLE` / `ONTOLOGY_DEMO_ACME_BUILD_EAI` |

The four departments are **subdomains** of each copy's parent domain, so every copy can have its own
`Finance.Revenue` without clashing with another copy or with anyone else's top-level `Finance` domain.
Scripts find a copy's domains by their parent, never by bare name, and teardown removes only that copy's
subtree. Ontology search can't be restricted to a domain, so each copy's agents keep only results under
their own parent (`Ontology Demo ACME.`), and each copy's app role can read only its own four subdomains.
Instance names use letters, digits and `_`, and start with a letter.

**Tear down with `--teardown` (or the notebook's teardown cell), never by running `sql/99_teardown.sql` alone.**
Dropping the database by itself takes the app service, agents and Sense context data with it, but leaves the
ontology domains and the Sense context registration behind.

### From a Snowsight Workspace (no CLI)
Create a Git-backed workspace from this repo (**Projects » Workspaces » From Git repository**), open
`workspace/deploy_and_teardown.ipynb` and run it. The notebook calls `scripts/demo.py` with its own Snowpark
session, so it covers everything except the comparison app, which needs the Snowflake CLI. Its teardown cell removes the
app as well. Run it as a role that can create databases, ontology domains and agents. For Cortex Sense, the
role also needs `SNOWFLAKE.CORTEX_SENSE_BUILDER` and the notebook needs PyYAML (the first cell checks).

### Idempotency
Re-run `deploy.sh` as often as you like:
- **Data** — tables are created if missing and loaded only when empty. Semantic views use `IF NOT EXISTS`, so ontology links stay valid.
- **Ontology** — `ontology.py apply` reads the live graph and creates only the missing parent domain, subdomains, nodes, relationships and links. It approves drafts left by an interrupted run, then reads the graph back to verify. An interrupted run resumes cleanly.
- **Cortex Sense** — `sense.py apply` writes the scope and queues a (paid) build only when the stored scope differs from `scope.yaml`. Use `--rebuild` to force one.
- **Agents and app** — `CREATE OR REPLACE AGENT` keeps the agents in sync with the files. `deploy_app.sh` runs `snow app deploy`, which builds on Snowflake and converges the application service to `app/app.yml`.

Existing ontology nodes are never modified. After editing a definition in `ontology/*.json`, run teardown, then deploy.

### Running the app locally
```bash
cd app/frontend && npm ci && npm run build      # backend serves frontend/dist
cd ../backend && pip install -r requirements.txt
SNOWFLAKE_CONNECTION_NAME=<connection> uvicorn main:app --port 8080   # http://localhost:8080
```
For frontend hot reload, run `npm run dev` (it proxies `/api` to port 8080).

## Timing: deploy the day before
- **Ontology search indexes new nodes and new domain grants asynchronously** (can take hours). Until then,
  arms 2 and 3 say they can't find a governed definition. They do this correctly, without inventing one.
- **The Cortex Sense build runs in the background** (minutes to hours). Check it with `python3 scripts/sense.py status -c <conn> [--instance NAME]`.

## Running the demo
Open the app URL (Snowflake sign-in) and use the preset questions:

| Question | What to point out |
| --- | --- |
| What was our revenue last quarter? | Arm 1 silently picks one team's revenue (in testing it chose Finance, then subtracted refunds a second time). Arm 2 finds three governed definitions, flags Finance's as official and asks. Arm 3 computes all three side by side and refuses to merge them. |
| How many active customers do we have? | 329, 400 or 475, depending on whose definition you use |
| What is our official reported revenue for the last 12 months? | Only the ontology knows Finance.Revenue is the reported figure |
| What drives Finance revenue down? | Arms 2 and 3 walk the graph: Refund → Finance.Revenue, Return → Order |
| What is recognized revenue by acquisition channel? | Crosses Finance and Marketing. No single semantic view covers it, so arm 3 writes SQL over the tables using the governed formula. |
| What does 'revenue' mean here? | Definitions straight from the ontology, with synonyms and exclusions |

Each column shows a badge for the governed definition the answer names, or *no governed definition named*.
It also shows the tool trace (searches, ontology reads, SQL) and latency. The strip above the columns
summarises which arms disclosed their definition.

## Design notes
- **Why the ontology agents have no semantic view tools.** In Snowsight, `AGENT_BON_SV` and
  `AGENT_SENSE_BON_SV` list no Cortex Analyst tool. That is deliberate. With the three Analyst tools
  attached, the agent can skip the ontology and pick a view itself, which is exactly what
  `AGENT_SV_ONLY` does. Instead, `AGENT_BON_SV` finds the governed term with ontology search, follows
  its link to one semantic view metric and runs `SELECT ... FROM SEMANTIC_VIEW(<fqn> METRICS ...)`
  with the built-in SQL tool. `AGENT_SENSE_BON_SV` gets the views through the Cortex Sense context,
  whose scope includes them (`cortex_sense/scope.yaml`). The app's tool trace shows the
  `SEMANTIC_VIEW(...)` SQL each one ran.
- **Why `DATA_AGENT_RUN`, not the agents REST API.** The REST `agent:run` endpoint, the SQL API and CoWork
  currently return no Business Ontology results. The backend therefore calls `SNOWFLAKE.CORTEX.DATA_AGENT_RUN`
  over a driver session, using the OAuth token Snowflake App Runtime mounts at `/snowflake/session/token`.
- **Owner's rights.** The app runs as the copy's app role (`ONTOLOGY_DEMO_APP_ROLE`, or `ONTOLOGY_DEMO_<NAME>_APP_ROLE`); `deploy_app.sh` deploys as that role, so it owns the service, and every viewer sees the same answers.
  That role has READ on its copy's four ontology subdomains and USAGE on that copy's Sense context, agents and data
  (`sql/06_app.sql`). To let others open the app, grant their role `USAGE ON APPLICATION SERVICE <database>.APP.COMPARISON_APP`.
- **One manifest, many copies.** `app/app.yml` describes the unnamed copy. For `--instance NAME`, `deploy_app.sh`
  stages a copy of `app/` whose `app.yml` names `ONTOLOGY_DEMO_<NAME>` and deploys from there; the app reads
  `DEMO_DATABASE` to find its own copy's agents.
- **Domain grants on subdomains.** A grant on a parent domain doesn't reach its subdomains, so `sql/06_app.sql`
  grants READ on each one: `GRANT READ ON ONTOLOGY DOMAIN "Ontology Demo ACME"."Finance" TO ROLE ...`.
- **One managing domain per Sense context.** `RETAIL_360` is managed by its copy's `Retail Core` subdomain. Department
  definitions reach arm 3 through its `business_ontology` search tool.
- **App hardening.** Agent text is rendered as Markdown with raw HTML skipped, and the backend sends a
  strict Content-Security-Policy. No credentials reach the browser. The container runs as a non-root user,
  and a failing arm is reported in its own column without blanking the page.
- On some accounts, relationship provenance isn't recorded (reads `UNKNOWN`). `ontology.py` falls back to
  the short call form when the server rejects the provenance argument.
