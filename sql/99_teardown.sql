-- DO NOT RUN THIS FILE ON ITS OWN. It is the last teardown step.
-- Use `bash deploy.sh <conn> --teardown` or the teardown cell in workspace/deploy_and_teardown.ipynb:
-- they first remove the comparison app, the Cortex Sense context and the ontology domains. Dropping the
-- database alone leaves the ontology domains and the Sense context behind, and ontology links to dropped
-- objects can't be cleaned up automatically.
DROP DATABASE IF EXISTS ONTOLOGY_DEMO;
