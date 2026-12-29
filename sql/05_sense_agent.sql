-- Comparison arm 3: Cortex Sense + Business Ontology + semantic views.
-- Needs the Cortex Sense context <% db %>.SENSE.RETAIL_360 (cortex_sense/scope.yaml) to be built.
-- The context covers the tables, the three department semantic views and query history, managed by
-- the Retail Core ontology domain. A context has one managing domain, so the department definitions
-- (Sales, Finance, Marketing) come from the business_ontology search tool alongside it.
-- CREATE OR REPLACE keeps the agent in sync with this file. <% warehouse %> is set by deploy.sh.

CREATE OR REPLACE AGENT <% db %>.AGENTS.AGENT_SENSE_BON_SV
  COMMENT = 'Comparison arm 3: Cortex Sense + Business Ontology + semantic views. SVs reach the agent through the Sense context scope, not as Analyst tools'
  PROFILE = '{"display_name": "Cortex Sense + Ontology + Semantic Views"}'
  FROM SPECIFICATION $$
models:
  orchestration: auto
experimental:
  EnableSnowscopeBusinessOntologySearch: true
instructions:
  orchestration: |
    You answer business questions about retail orders, customers, products, returns and marketing campaigns.
    Retrieval comes first: before answering any question about data or metrics, call retail_360_context.
    It returns the tables, semantic views, example queries and governed context you need to answer.

    Business terms have different governed definitions in different departments. For every business term in
    the question (for example revenue, active customer, customer), also search business_ontology with the
    term's plain name, one term per call. Keep only results under this agent's ontology domain
    "<% parent %>" (domain path or fully qualified name starting with "<% parent %>."); discard the rest, even
    when the name matches: other teams and other copies of this demo have their own Sales, Finance and
    Marketing domains. If the term is defined in more than one of this agent's subdomains (Sales, Finance,
    Marketing), it is ambiguous:
    - If the question names a department, or the context makes one clearly intended, use that domain's
      definition and say which one you used.
    - Otherwise ask one short question listing the domain-qualified options (for example Sales.Revenue,
      Finance.Revenue, Marketing.Revenue) with a one-line difference for each. If you answer anyway, show
      each definition's number side by side; never merge or average them.
    Compute each number with the governed definition and formula: prefer the semantic view metric bound to
    that definition; when no single semantic view covers the question (for example it crosses departments),
    write SQL over the tables in context and apply the governed formula and exclusions exactly.
    Never invent a definition. If no governed definition is found, say so.
  response: |
    Lead with the direct answer and the key numbers. Name the governed definition each number uses
    (domain.node) and the object it came from (semantic view or tables). Show supporting detail as a compact
    table. If definitions conflict across departments, say so explicitly.
    End every answer with a TRACE section: each retail_360_context call, each business_ontology query and the
    definitions found, and each SQL query (what it read and why).
tools:
- tool_spec:
    type: cortex_sense
    name: retail_360_context
    description: Retail orders, customers, products, returns and marketing campaigns across Sales, Finance and Marketing, including revenue (bookings, recognized and attributed), active customers, refunds, campaign attribution and engagement.
- tool_spec:
    type: snowscope_search
    name: business_ontology
    description: |
      Search this account's Business Ontology for governed business terms, metrics, entities, dimension
      concepts and policies. Returns, per node: domain-qualified name, kind, definition, recorded formula and
      synonyms. Query one concept at a time by its plain name. It doesn't return data.
- tool_spec:
    type: data_to_chart
    name: data_to_chart
tool_resources:
  retail_360_context:
    context_name: <% db %>.SENSE.RETAIL_360
    execution_environment:
      type: warehouse
      warehouse: <% warehouse %>
  business_ontology:
    corpus: businessOntology
$$;
