-- One semantic view per department. Each is correct for its own team, and each has a metric
-- literally called REVENUE and one called ACTIVE_CUSTOMERS, with different meanings. Comments are
-- deliberately terse, as they usually are in real estates: each team knows what its own "revenue"
-- means, so nobody writes it down. That's the limitation the demo shows: the views alone can't tell
-- a user (or an agent) which revenue is meant, which one is official, or how the three relate.
--
-- CREATE ... IF NOT EXISTS keeps ontology links to their members valid across re-runs.
-- Finance-only views live in FINANCE, Marketing-only views in MARKETING, so each SV only touches
-- its own department's objects plus the shared Retail Core tables.

-- ---------------------------------------------------------------- Sales
CREATE SEMANTIC VIEW IF NOT EXISTS ONTOLOGY_DEMO.ANALYTICS.SALES_SV
TABLES (
  customers AS ONTOLOGY_DEMO.RETAIL.CUSTOMERS PRIMARY KEY (CUSTOMER_ID) COMMENT = 'Customer accounts',
  products  AS ONTOLOGY_DEMO.RETAIL.PRODUCTS  PRIMARY KEY (PRODUCT_ID)  COMMENT = 'Product catalog',
  lines     AS ONTOLOGY_DEMO.RETAIL.ORDER_LINES_ENRICHED PRIMARY KEY (ORDER_ID, LINE_NO) COMMENT = 'Order lines'
)
RELATIONSHIPS (
  lines_to_customers AS lines (CUSTOMER_ID) REFERENCES customers,
  lines_to_products  AS lines (PRODUCT_ID)  REFERENCES products
)
FACTS (
  lines.booked_amount AS IFF(ORDER_STATUS <> 'CANCELLED', GROSS_AMOUNT, 0),
  lines.active_customer_id AS IFF(ORDER_STATUS <> 'CANCELLED' AND ORDER_DATE >= DATEADD(day, -90, CURRENT_DATE()), CUSTOMER_ID, NULL)
)
DIMENSIONS (
  customers.segment AS SEGMENT,
  customers.country AS COUNTRY,
  products.category AS CATEGORY,
  lines.order_date AS ORDER_DATE COMMENT = 'Date the order was placed',
  lines.order_status AS ORDER_STATUS
)
METRICS (
  lines.revenue AS SUM(lines.booked_amount) WITH SYNONYMS = ('sales')
    COMMENT = 'Revenue',
  lines.active_customers AS COUNT(DISTINCT lines.active_customer_id)
    COMMENT = 'Active customers'
)
COMMENT = 'Sales team view';

-- ---------------------------------------------------------------- Finance
CREATE VIEW IF NOT EXISTS ONTOLOGY_DEMO.FINANCE.RECOGNIZED_ORDERS
  COMMENT = 'One row per shipped or returned order: net amount, refund and recognized amount'
AS SELECT o.ORDER_ID, o.CUSTOMER_ID, o.SHIP_DATE, o.STATUS,
          SUM(l.NET_AMOUNT) AS NET_AMOUNT,
          COALESCE(MAX(r.REFUND_AMOUNT), 0) AS REFUND_AMOUNT,
          SUM(l.NET_AMOUNT) - COALESCE(MAX(r.REFUND_AMOUNT), 0) AS RECOGNIZED_AMOUNT
   FROM ONTOLOGY_DEMO.RETAIL.ORDERS o
   JOIN ONTOLOGY_DEMO.RETAIL.ORDER_LINES l USING (ORDER_ID)
   LEFT JOIN ONTOLOGY_DEMO.FINANCE.RETURNS r USING (ORDER_ID)
   WHERE o.STATUS IN ('SHIPPED', 'RETURNED')
   GROUP BY o.ORDER_ID, o.CUSTOMER_ID, o.SHIP_DATE, o.STATUS;

CREATE SEMANTIC VIEW IF NOT EXISTS ONTOLOGY_DEMO.ANALYTICS.FINANCE_SV
TABLES (
  customers  AS ONTOLOGY_DEMO.RETAIL.CUSTOMERS PRIMARY KEY (CUSTOMER_ID) COMMENT = 'Customer accounts',
  recognized AS ONTOLOGY_DEMO.FINANCE.RECOGNIZED_ORDERS PRIMARY KEY (ORDER_ID) COMMENT = 'Recognized orders'
)
RELATIONSHIPS (
  recognized_to_customers AS recognized (CUSTOMER_ID) REFERENCES customers
)
FACTS (
  recognized.recognized_amount AS RECOGNIZED_AMOUNT,
  recognized.refund_amount AS REFUND_AMOUNT,
  recognized.active_customer_id AS IFF(SHIP_DATE >= DATEADD(day, -365, CURRENT_DATE()), CUSTOMER_ID, NULL)
)
DIMENSIONS (
  customers.segment AS SEGMENT,
  customers.country AS COUNTRY,
  recognized.ship_date AS SHIP_DATE COMMENT = 'Ship date'
)
METRICS (
  recognized.revenue AS SUM(recognized.recognized_amount) WITH SYNONYMS = ('sales')
    COMMENT = 'Revenue',
  recognized.refunds AS SUM(recognized.refund_amount) COMMENT = 'Refunds paid on returned orders',
  recognized.active_customers AS COUNT(DISTINCT recognized.active_customer_id)
    COMMENT = 'Active customers'
)
COMMENT = 'Finance team view';

-- ---------------------------------------------------------------- Marketing
CREATE VIEW IF NOT EXISTS ONTOLOGY_DEMO.MARKETING.ENGAGEMENT
  COMMENT = 'Campaign touches with the engaged lead'
AS SELECT t.TOUCH_ID, t.LEAD_ID, t.CAMPAIGN_ID, t.TOUCH_DATE, t.TOUCH_TYPE, ld.CUSTOMER_ID
   FROM ONTOLOGY_DEMO.MARKETING.CAMPAIGN_TOUCHES t JOIN ONTOLOGY_DEMO.MARKETING.LEADS ld USING (LEAD_ID);

CREATE SEMANTIC VIEW IF NOT EXISTS ONTOLOGY_DEMO.ANALYTICS.MARKETING_SV
TABLES (
  campaigns   AS ONTOLOGY_DEMO.MARKETING.CAMPAIGNS PRIMARY KEY (CAMPAIGN_ID) COMMENT = 'Marketing campaigns',
  attributed  AS ONTOLOGY_DEMO.MARKETING.ATTRIBUTED_ORDER_LINES PRIMARY KEY (ORDER_ID, LINE_NO)
                COMMENT = 'Order lines of campaign-acquired customers',
  engagement  AS ONTOLOGY_DEMO.MARKETING.ENGAGEMENT PRIMARY KEY (TOUCH_ID) COMMENT = 'Campaign touches'
)
RELATIONSHIPS (
  attributed_to_campaigns AS attributed (CAMPAIGN_ID) REFERENCES campaigns,
  engagement_to_campaigns AS engagement (CAMPAIGN_ID) REFERENCES campaigns
)
FACTS (
  attributed.attributed_amount AS IFF(ORDER_STATUS <> 'CANCELLED', NET_AMOUNT, 0),
  engagement.active_lead_id AS IFF(TOUCH_DATE >= DATEADD(day, -30, CURRENT_DATE()), LEAD_ID, NULL)
)
DIMENSIONS (
  campaigns.campaign_name AS CAMPAIGN_NAME,
  campaigns.channel AS CHANNEL,
  attributed.order_date AS ORDER_DATE,
  engagement.touch_date AS TOUCH_DATE,
  engagement.touch_type AS TOUCH_TYPE
)
METRICS (
  attributed.revenue AS SUM(attributed.attributed_amount) WITH SYNONYMS = ('sales')
    COMMENT = 'Revenue',
  engagement.active_customers AS COUNT(DISTINCT engagement.active_lead_id)
    COMMENT = 'Active customers'
)
COMMENT = 'Marketing team view';
