-- Drops the demo's Snowflake objects. Run `python3 scripts/ontology.py destroy -c <conn>`
-- first (./deploy.sh <conn> --teardown does both): ontology content isn't in this database.
DROP DATABASE IF EXISTS ONTOLOGY_DEMO;
