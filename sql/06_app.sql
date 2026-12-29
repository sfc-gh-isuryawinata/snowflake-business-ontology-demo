-- Comparison app on Snowflake App Runtime (serverless). Idempotent; run by app/deploy_app.sh.
--
-- The app runs with owner's rights as <% app_role %>, so every viewer sees the same answers and
-- the role needs read access to everything the three agents touch. app/deploy_app.sh deploys AS that
-- role so it owns the service (execute_as_role only works in personal databases).
-- Ontology search applies a new domain grant only after the domain is re-indexed (can take hours),
-- so the ontology columns may report "no definition found" for a while after the first deploy.

USE ROLE ACCOUNTADMIN;
CREATE ROLE IF NOT EXISTS <% app_role %> COMMENT = 'Service role for the ontology comparison app';
GRANT ROLE <% app_role %> TO ROLE ACCOUNTADMIN;
CREATE SCHEMA IF NOT EXISTS <% db %>.APP COMMENT = 'Comparison app (Snowflake App Runtime)';

-- Build egress: the builder installs from PyPI and npm
CREATE NETWORK RULE IF NOT EXISTS <% db %>.APP.BUILD_EGRESS
  MODE = EGRESS TYPE = HOST_PORT
  VALUE_LIST = ('pypi.org', 'files.pythonhosted.org', 'registry.npmjs.org');
CREATE EXTERNAL ACCESS INTEGRATION IF NOT EXISTS <% build_eai %>
  ALLOWED_NETWORK_RULES = (<% db %>.APP.BUILD_EGRESS) ENABLED = TRUE
  COMMENT = 'PyPI + npm for the ontology comparison app build';

GRANT USAGE ON WAREHOUSE <% warehouse %> TO ROLE <% app_role %>;
GRANT USAGE ON DATABASE <% db %> TO ROLE <% app_role %>;
GRANT USAGE ON SCHEMA <% db %>.APP TO ROLE <% app_role %>;
-- Deploy (snow app deploy as this role): service, artifact repository, code stage, build egress
GRANT CREATE APPLICATION SERVICE, CREATE ARTIFACT REPOSITORY, CREATE STAGE
  ON SCHEMA <% db %>.APP TO ROLE <% app_role %>;
GRANT USAGE ON INTEGRATION <% build_eai %> TO ROLE <% app_role %>;

-- Cortex: agents, Analyst, Cortex Sense
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE <% app_role %>;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_SENSE_USER TO ROLE <% app_role %>;
GRANT USAGE ON SCHEMA <% db %>.AGENTS TO ROLE <% app_role %>;
GRANT USAGE ON ALL AGENTS IN SCHEMA <% db %>.AGENTS TO ROLE <% app_role %>;
GRANT USAGE ON SCHEMA <% db %>.SENSE TO ROLE <% app_role %>;
GRANT USAGE ON CORTEX SENSE <% db %>.SENSE.RETAIL_360 TO ROLE <% app_role %>;

-- Data the agents query (callers' own privileges apply to semantic views and tables)
GRANT USAGE ON SCHEMA <% db %>.RETAIL TO ROLE <% app_role %>;
GRANT USAGE ON SCHEMA <% db %>.FINANCE TO ROLE <% app_role %>;
GRANT USAGE ON SCHEMA <% db %>.MARKETING TO ROLE <% app_role %>;
GRANT USAGE ON SCHEMA <% db %>.ANALYTICS TO ROLE <% app_role %>;
GRANT SELECT ON ALL TABLES IN SCHEMA <% db %>.RETAIL TO ROLE <% app_role %>;
GRANT SELECT ON ALL VIEWS IN SCHEMA <% db %>.RETAIL TO ROLE <% app_role %>;
GRANT SELECT ON ALL TABLES IN SCHEMA <% db %>.FINANCE TO ROLE <% app_role %>;
GRANT SELECT ON ALL VIEWS IN SCHEMA <% db %>.FINANCE TO ROLE <% app_role %>;
GRANT SELECT ON ALL TABLES IN SCHEMA <% db %>.MARKETING TO ROLE <% app_role %>;
GRANT SELECT ON ALL VIEWS IN SCHEMA <% db %>.MARKETING TO ROLE <% app_role %>;
GRANT SELECT ON ALL SEMANTIC VIEWS IN SCHEMA <% db %>.ANALYTICS TO ROLE <% app_role %>;

-- Business Ontology domains the agents read
GRANT READ ON ONTOLOGY DOMAIN "<% parent %>"."Retail Core" TO ROLE <% app_role %>;
GRANT READ ON ONTOLOGY DOMAIN "<% parent %>"."Sales" TO ROLE <% app_role %>;
GRANT READ ON ONTOLOGY DOMAIN "<% parent %>"."Finance" TO ROLE <% app_role %>;
GRANT READ ON ONTOLOGY DOMAIN "<% parent %>"."Marketing" TO ROLE <% app_role %>;
