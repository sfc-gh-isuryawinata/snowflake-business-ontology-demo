-- Sample data for the multi-domain Business Ontology demo.
--
-- Three departments read the same orders differently; this file gives each of them something to
-- disagree about: gross bookings (Sales), shipped revenue net of returns (Finance) and revenue
-- attributed to acquisition campaigns (Marketing).
--
-- Idempotent: tables are created only if missing and loaded only if empty. Values come from HASH(),
-- so every deploy produces identical rows; dates are offsets from the deploy date, so "last 90 days"
-- style windows always have data. Views are CREATE OR REPLACE (nothing in the ontology binds to them).
-- For a clean rebuild run `bash deploy.sh <conn> --teardown` first.

CREATE DATABASE IF NOT EXISTS ONTOLOGY_DEMO;
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.RETAIL     COMMENT = 'Shared order data (Retail Core)';
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.FINANCE    COMMENT = 'Finance-owned data';
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.MARKETING  COMMENT = 'Marketing-owned data';
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.ANALYTICS  COMMENT = 'One semantic view per department';
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.AGENTS     COMMENT = 'Comparison agents';
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.SENSE      COMMENT = 'Cortex Sense context storage';
CREATE SCHEMA IF NOT EXISTS ONTOLOGY_DEMO.APP        COMMENT = 'Comparison app (Snowflake App Runtime)';

-- ---------------------------------------------------------------- Retail Core
CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.RETAIL.CUSTOMERS (
  CUSTOMER_ID INT COMMENT 'Unique customer identifier',
  CUSTOMER_NAME STRING,
  SEGMENT STRING COMMENT 'Consumer, SMB or Enterprise',
  COUNTRY STRING,
  SIGNUP_DATE DATE
) COMMENT = 'One row per account that has signed up';

CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.RETAIL.PRODUCTS (
  PRODUCT_ID INT, PRODUCT_NAME STRING, CATEGORY STRING, UNIT_PRICE NUMBER(10,2)
) COMMENT = 'Product catalog';

CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.RETAIL.ORDERS (
  ORDER_ID INT,
  CUSTOMER_ID INT,
  ORDER_DATE DATE,
  SHIP_DATE DATE COMMENT 'NULL until shipped; never set for CANCELLED',
  STATUS STRING COMMENT 'PLACED, SHIPPED, CANCELLED, RETURNED'
) COMMENT = 'One row per customer order';

CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.RETAIL.ORDER_LINES (
  ORDER_ID INT, LINE_NO INT, PRODUCT_ID INT, QUANTITY INT,
  UNIT_PRICE NUMBER(10,2),
  DISCOUNT_AMOUNT NUMBER(10,2),
  NET_AMOUNT NUMBER(12,2) COMMENT 'QUANTITY*UNIT_PRICE - DISCOUNT_AMOUNT'
) COMMENT = 'One row per product line on an order';

INSERT INTO ONTOLOGY_DEMO.RETAIL.CUSTOMERS
SELECT id, 'Customer ' || id,
       ARRAY_CONSTRUCT('Consumer','SMB','Enterprise')[ABS(HASH(id, 'seg')) % 3]::STRING,
       ARRAY_CONSTRUCT('Singapore','Indonesia','Malaysia','Thailand','Vietnam')[ABS(HASH(id, 'cty')) % 5]::STRING,
       DATEADD(day, -(400 + ABS(HASH(id, 'sign')) % 500), CURRENT_DATE())
FROM (SELECT SEQ4() + 1 AS id FROM TABLE(GENERATOR(ROWCOUNT => 400)))
WHERE (SELECT COUNT(*) FROM ONTOLOGY_DEMO.RETAIL.CUSTOMERS) = 0;

INSERT INTO ONTOLOGY_DEMO.RETAIL.PRODUCTS
SELECT id, 'Product ' || id,
       ARRAY_CONSTRUCT('Electronics','Apparel','Home','Grocery')[ABS(HASH(id, 'cat')) % 4]::STRING,
       5 + ABS(HASH(id, 'price')) % 296
FROM (SELECT SEQ4() + 1 AS id FROM TABLE(GENERATOR(ROWCOUNT => 50)))
WHERE (SELECT COUNT(*) FROM ONTOLOGY_DEMO.RETAIL.PRODUCTS) = 0;

-- 3,000 orders over the last 365 days. Orders from the last 5 days are still PLACED (not shipped);
-- older ones are 75% SHIPPED, 15% RETURNED, 10% CANCELLED.
INSERT INTO ONTOLOGY_DEMO.RETAIL.ORDERS
WITH o AS (
  SELECT id, 1 + ABS(HASH(id, 'cust')) % 400 AS customer_id,
         DATEADD(day, -(ABS(HASH(id, 'day')) % 365), CURRENT_DATE()) AS order_date,
         ABS(HASH(id, 'status')) % 100 AS r
  FROM (SELECT SEQ4() + 1 AS id FROM TABLE(GENERATOR(ROWCOUNT => 3000)))
), s AS (
  SELECT *, CASE WHEN order_date > DATEADD(day, -5, CURRENT_DATE()) THEN 'PLACED'
                 WHEN r < 75 THEN 'SHIPPED' WHEN r < 90 THEN 'RETURNED' ELSE 'CANCELLED' END AS status
  FROM o
)
SELECT id, customer_id, order_date,
       IFF(status IN ('SHIPPED','RETURNED'), DATEADD(day, 1 + ABS(HASH(id, 'ship')) % 4, order_date), NULL),
       status
FROM s
WHERE (SELECT COUNT(*) FROM ONTOLOGY_DEMO.RETAIL.ORDERS) = 0;

-- 3 lines per order; discount is 0%, 5% or 10% depending on the order.
INSERT INTO ONTOLOGY_DEMO.RETAIL.ORDER_LINES
WITH l AS (
  SELECT o.ORDER_ID, n.n AS LINE_NO,
         1 + ABS(HASH(o.ORDER_ID, n.n, 'prod')) % 50 AS PRODUCT_ID,
         1 + ABS(HASH(o.ORDER_ID, n.n, 'qty')) % 5 AS QTY
  FROM ONTOLOGY_DEMO.RETAIL.ORDERS o
  CROSS JOIN (SELECT SEQ4() + 1 AS n FROM TABLE(GENERATOR(ROWCOUNT => 3))) n
)
SELECT l.ORDER_ID, l.LINE_NO, l.PRODUCT_ID, l.QTY, p.UNIT_PRICE,
       ROUND(l.QTY * p.UNIT_PRICE * 0.05 * MOD(l.ORDER_ID, 3), 2),
       l.QTY * p.UNIT_PRICE - ROUND(l.QTY * p.UNIT_PRICE * 0.05 * MOD(l.ORDER_ID, 3), 2)
FROM l JOIN ONTOLOGY_DEMO.RETAIL.PRODUCTS p USING (PRODUCT_ID)
WHERE (SELECT COUNT(*) FROM ONTOLOGY_DEMO.RETAIL.ORDER_LINES) = 0;

-- ---------------------------------------------------------------- Finance
CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.FINANCE.RETURNS (
  ORDER_ID INT,
  RETURN_DATE DATE,
  REFUND_AMOUNT NUMBER(12,2) COMMENT 'Amount refunded to the customer (80% of order net amount)'
) COMMENT = 'One row per returned order';

INSERT INTO ONTOLOGY_DEMO.FINANCE.RETURNS
SELECT o.ORDER_ID, DATEADD(day, 10, o.SHIP_DATE), ROUND(SUM(l.NET_AMOUNT) * 0.8, 2)
FROM ONTOLOGY_DEMO.RETAIL.ORDERS o JOIN ONTOLOGY_DEMO.RETAIL.ORDER_LINES l USING (ORDER_ID)
WHERE o.STATUS = 'RETURNED'
  AND (SELECT COUNT(*) FROM ONTOLOGY_DEMO.FINANCE.RETURNS) = 0
GROUP BY o.ORDER_ID, o.SHIP_DATE;

-- ---------------------------------------------------------------- Marketing
CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.MARKETING.CAMPAIGNS (
  CAMPAIGN_ID INT, CAMPAIGN_NAME STRING,
  CHANNEL STRING COMMENT 'Email, Paid Search, Social or Affiliate'
) COMMENT = 'Acquisition and engagement campaigns';

CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.MARKETING.LEADS (
  LEAD_ID INT,
  CUSTOMER_ID INT COMMENT 'Set when the lead became a customer; NULL for leads that never bought',
  ACQUISITION_CAMPAIGN_ID INT COMMENT 'Campaign the lead was acquired through',
  CREATED_DATE DATE
) COMMENT = 'Everyone Marketing acquired: converted customers and leads that never bought';

CREATE TABLE IF NOT EXISTS ONTOLOGY_DEMO.MARKETING.CAMPAIGN_TOUCHES (
  TOUCH_ID INT, LEAD_ID INT, CAMPAIGN_ID INT, TOUCH_DATE DATE,
  TOUCH_TYPE STRING COMMENT 'OPEN, CLICK or VISIT'
) COMMENT = 'Engagement events: one row per open, click or site visit from a campaign';

INSERT INTO ONTOLOGY_DEMO.MARKETING.CAMPAIGNS
SELECT id, ARRAY_CONSTRUCT('Spring Launch','Summer Sale','Back to School','Singles Day',
                           'Year End','Loyalty Boost','Referral Drive','Brand Search')[id - 1]::STRING,
       ARRAY_CONSTRUCT('Email','Paid Search','Social','Affiliate')[(id - 1) % 4]::STRING
FROM (SELECT SEQ4() + 1 AS id FROM TABLE(GENERATOR(ROWCOUNT => 8)))
WHERE (SELECT COUNT(*) FROM ONTOLOGY_DEMO.MARKETING.CAMPAIGNS) = 0;

-- 70% of customers came through a campaign (leads 1..400 map to customers), plus 300 leads that never bought.
INSERT INTO ONTOLOGY_DEMO.MARKETING.LEADS
SELECT id,
       IFF(id <= 400 AND ABS(HASH(id, 'acq')) % 10 < 7, id, NULL),
       1 + ABS(HASH(id, 'camp')) % 8,
       DATEADD(day, -(30 + ABS(HASH(id, 'lead')) % 700), CURRENT_DATE())
FROM (SELECT SEQ4() + 1 AS id FROM TABLE(GENERATOR(ROWCOUNT => 700)))
WHERE (id > 400 OR ABS(HASH(id, 'acq')) % 10 < 7)
  AND (SELECT COUNT(*) FROM ONTOLOGY_DEMO.MARKETING.LEADS) = 0;

INSERT INTO ONTOLOGY_DEMO.MARKETING.CAMPAIGN_TOUCHES
SELECT t.id, l.LEAD_ID, 1 + ABS(HASH(t.id, 'tc')) % 8,
       DATEADD(day, -(ABS(HASH(t.id, 'td')) % 180), CURRENT_DATE()),
       ARRAY_CONSTRUCT('OPEN','CLICK','VISIT')[ABS(HASH(t.id, 'tt')) % 3]::STRING
FROM (SELECT SEQ4() + 1 AS id, ABS(HASH(SEQ4(), 'tl')) % 1000 AS pick FROM TABLE(GENERATOR(ROWCOUNT => 6000))) t
JOIN (SELECT LEAD_ID, ROW_NUMBER() OVER (ORDER BY LEAD_ID) - 1 AS rn, COUNT(*) OVER () AS cnt
      FROM ONTOLOGY_DEMO.MARKETING.LEADS) l ON l.rn = t.pick % l.cnt
WHERE (SELECT COUNT(*) FROM ONTOLOGY_DEMO.MARKETING.CAMPAIGN_TOUCHES) = 0;

-- ---------------------------------------------------------------- Views for the semantic views
-- Semantic view facts can't read another table's columns, so each view carries what its SV needs.
CREATE OR REPLACE VIEW ONTOLOGY_DEMO.RETAIL.ORDER_LINES_ENRICHED
  COMMENT = 'Order lines with order status, dates and customer'
AS SELECT l.*, l.QUANTITY * l.UNIT_PRICE AS GROSS_AMOUNT,
          o.CUSTOMER_ID, o.ORDER_DATE, o.SHIP_DATE, o.STATUS AS ORDER_STATUS
   FROM ONTOLOGY_DEMO.RETAIL.ORDER_LINES l JOIN ONTOLOGY_DEMO.RETAIL.ORDERS o USING (ORDER_ID);

CREATE OR REPLACE VIEW ONTOLOGY_DEMO.MARKETING.ATTRIBUTED_ORDER_LINES
  COMMENT = 'Order lines of customers acquired through a campaign, with that campaign'
AS SELECT e.*, ld.ACQUISITION_CAMPAIGN_ID AS CAMPAIGN_ID
   FROM ONTOLOGY_DEMO.RETAIL.ORDER_LINES_ENRICHED e
   JOIN ONTOLOGY_DEMO.MARKETING.LEADS ld ON ld.CUSTOMER_ID = e.CUSTOMER_ID;
