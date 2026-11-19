-- Semantic view governed by the Retail Sales ontology. Created only if missing, so the
-- ontology's links to its metrics and dimensions stay valid across re-runs.

CREATE SEMANTIC VIEW IF NOT EXISTS ONTOLOGY_DEMO.RETAIL.RETAIL_SALES_SV
TABLES (
  customers AS ONTOLOGY_DEMO.RETAIL.CUSTOMERS PRIMARY KEY (CUSTOMER_ID) COMMENT = 'One row per customer',
  products AS ONTOLOGY_DEMO.RETAIL.PRODUCTS PRIMARY KEY (PRODUCT_ID) COMMENT = 'Product catalog',
  orders AS ONTOLOGY_DEMO.RETAIL.ORDERS PRIMARY KEY (ORDER_ID) COMMENT = 'One row per customer order',
  order_lines AS ONTOLOGY_DEMO.RETAIL.ORDER_LINES_V PRIMARY KEY (ORDER_ID, LINE_NO) COMMENT = 'One row per product line on an order'
)
RELATIONSHIPS (
  orders_to_customers AS orders (CUSTOMER_ID) REFERENCES customers,
  lines_to_orders AS order_lines (ORDER_ID) REFERENCES orders,
  lines_to_products AS order_lines (PRODUCT_ID) REFERENCES products
)
FACTS (
  order_lines.net_amount AS NET_AMOUNT COMMENT = 'Quantity x unit price minus discount',
  order_lines.valid_net_amount AS IFF(ORDER_STATUS NOT IN ('CANCELLED','RETURNED'), NET_AMOUNT, 0)
    COMMENT = 'Net amount for non-cancelled, non-returned orders',
  orders.valid_order_id AS IFF(STATUS NOT IN ('CANCELLED','RETURNED'), ORDER_ID, NULL)
)
DIMENSIONS (
  customers.customer_segment AS SEGMENT WITH SYNONYMS = ('segment') COMMENT = 'Consumer, SMB or Enterprise',
  customers.country AS COUNTRY,
  products.category AS CATEGORY,
  orders.order_date AS ORDER_DATE,
  orders.order_status AS STATUS
)
METRICS (
  order_lines.net_revenue AS SUM(order_lines.valid_net_amount) WITH SYNONYMS = ('net sales','revenue')
    COMMENT = 'Net Revenue: sum of net amounts excluding cancelled and returned orders',
  orders.valid_order_count AS COUNT(DISTINCT orders.valid_order_id)
    COMMENT = 'Distinct non-cancelled, non-returned orders',
  average_order_value AS order_lines.net_revenue / NULLIF(orders.valid_order_count, 0) WITH SYNONYMS = ('AOV')
    COMMENT = 'Net Revenue divided by valid order count'
)
COMMENT = 'Retail Sales demo semantic view governed by the Retail Sales business ontology';
