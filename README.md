# Snowflake Business Ontology Demo

A repeatable, ~10-minute demo of **Business Ontology** in Snowflake. It defines governed business concepts,
connects them in a graph, links them to the tables and semantic view that implement them, and gives
end users a Cortex Agent that answers from those governed definitions instead of guessing.

> Business Ontology is in private preview and must be enabled on your account. Behaviour may change.

## What you get
| Path | Purpose |
| --- | --- |
| `sql/01_data.sql` | `ONTOLOGY_DEMO.RETAIL`: 200 customers, 50 products, 1,000 orders, 3,000 order lines (deterministic) |
| `sql/02_semantic_view.sql` | Semantic view `RETAIL_SALES_SV` with Net Revenue, valid order count and Average Order Value |
| `ontology/retail_sales.json` | The ontology as data: domain, nodes, relationships and links to data (edit this to change the demo) |
| `scripts/ontology.py` | Reconciles the live ontology with the JSON (`apply` / `destroy`); Python 3 standard library only |
| `sql/03_agent.sql` | Cortex Agent `RETAIL_SALES_AGENT`: ontology search + read-only SQL, trace on |
| `deploy.sh` | One command for all of the above, and for teardown |

### The ontology (domain **Retail Sales**)
| Node | Kind | Linked to |
| --- | --- | --- |
| Customer | Entity | `CUSTOMERS` |
| Product | Entity | `PRODUCTS` |
| Order | Entity | `ORDERS`, semantic view entity `ORDERS` |
| Order Line | Entity | `ORDER_LINES` |
| Customer Segment | Dimension | `CUSTOMERS.SEGMENT`, semantic view dimension `CUSTOMER_SEGMENT` |
| Net Revenue | Metric | `ORDER_LINES.NET_AMOUNT`, semantic view metric `NET_REVENUE` |
| Average Order Value | Metric | semantic view metric `AVERAGE_ORDER_VALUE` |

Relationships: Customer *places* Order · Order HAS_PART Order Line · Order Line RELATED_TO Product ·
Customer Segment CLASSIFIES Customer · Order Line DERIVES Net Revenue DERIVES Average Order Value ·
Average Order Value MEASURES Order.

Both metrics carry a governed formula and exclusions (cancelled and returned orders don't count).
Expected values after a fresh deploy: **Net Revenue 1,459,505.65** and **AOV 2,255.80**.

## Quick start
Prerequisites:
- the [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index) (`snow`) and Python 3
- a role that can create a database and an ontology domain (ACCOUNTADMIN works)
- Business Ontology enabled on the account

```bash
git clone https://github.com/sfc-gh-isuryawinata/snowflake-business-ontology-demo && cd snowflake-business-ontology-demo
bash deploy.sh <connection-name> [warehouse]     # warehouse defaults to COMPUTE_WH
```

Teardown: `bash deploy.sh <connection-name> --teardown`

### Idempotency
Re-run `deploy.sh` as often as you like:
- **Data and semantic view** are created only if they're missing, and tables load only when they're empty. Existing links stay valid.
- **The ontology** is reconciled. `ontology.py apply` reads the live graph and creates only the missing domain, nodes, relationships and links. It approves drafts left by an interrupted run, then reads the graph back to verify. A run that is cut off partway resumes cleanly.
- **The agent** is `CREATE OR REPLACE`, so it always matches `sql/03_agent.sql`.

Existing nodes are never modified. After editing a description or formula in the JSON, run teardown and then deploy.

## Running the demo
**Search can lag.** Ontology search picks up new nodes asynchronously, which can take up to 6 hours. Until then the agent
correctly says it can't find a governed definition. Deploy the day before you present.

### Story arc
| # | Capability | What you show |
| --- | --- | --- |
| 1 | Governed definitions | One place defines what "Net Revenue" means, with a formula, exclusions and synonyms |
| 2 | Concept graph | Typed relationships: what an Order is made of, what derives AOV |
| 3 | Links to data | Each concept points at the table, column or semantic view member that implements it |
| 4 | Agent grounded in the ontology | Answers use the governed definition and the data linked to it, and the agent shows its trace |
| 5 | No hallucinated metrics | Ask about an undefined concept and the agent declines instead of inventing one |

### Step 1 – Browse the ontology
Snowsight › **Catalog › Business Ontology › Retail Sales**. Open **Net Revenue** to show the description, synonyms
(Net Sales, Revenue), formula and exclusions. Switch to the graph view to show the relationships.

### Step 2 – Show the links to data
On **Net Revenue**, show its links to `ORDER_LINES.NET_AMOUNT` and to the `NET_REVENUE` metric in `RETAIL_SALES_SV`.
Point out that this is the bridge between the business definition and the physical data.

### Step 3 – Ask the agent (Snowsight › AI & ML › Agents › Retail Sales Agent)
- *"What is AOV?"* returns the governed definition, found through the synonym, without querying data.
- *"What is Net Revenue by customer segment?"* resolves both concepts, discovers their linked data, queries the semantic view and names the governed concept.
- *"What drives Average Order Value?"* walks the graph: AOV ← Net Revenue ← Order Line.
- *"What is our customer churn rate?"* says no governed definition exists and doesn't make one up.

Each answer ends with a **TRACE** listing every search, ontology read and query.

## Notes
- `sql/03_agent.sql` was rendered by the Cortex Code `business-ontology` skill (default analysis-agent instructions).
  The agent reads the ontology at run time, so changing the links needs no agent change.
- On some accounts, relationship provenance isn't recorded and reads as `UNKNOWN`. When the server rejects the
  provenance argument, `ontology.py` falls back to the short call form.
- The agent has been exercised with `SNOWFLAKE.CORTEX.DATA_AGENT_RUN`. Ontology search through agents isn't yet
  validated in Snowflake CoWork, so present it from the Snowsight agent page.
