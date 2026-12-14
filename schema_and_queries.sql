/* Elleson Tran's schema_and_queries.sql file */ 
/* =====================================================
   PART 2: ADVANCED QUERIES
   Team 2, Olist delivery performance
   Uses the olist schema, including olist.order_reviews
   ===================================================== */


/* -----------------------------------------------------
   QUERY 1: Late deliveries by state (Q1, Q2)
   For: logistics team
   Which states have the most late orders, and how far
   off the estimate are deliveries on average?
   ----------------------------------------------------- */
WITH state_delivery AS (
    SELECT z.state,
           COUNT(*) AS delivered_orders,
           SUM(CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date
                    THEN 1 ELSE 0 END) AS late_orders,
           ROUND(AVG(o.order_delivered_customer_date::date
                     - o.order_estimated_delivery_date::date), 1) AS avg_days_vs_estimate
    FROM olist.orders o
    JOIN olist.customers c ON c.customer_id = o.customer_id
    JOIN olist.zip_codes z ON z.zip_prefix = c.zip_prefix
    WHERE o.order_status = 'delivered'
      AND o.order_delivered_customer_date IS NOT NULL
    GROUP BY z.state
)
SELECT state,
       delivered_orders,
       late_orders,
       ROUND(100.0 * late_orders / delivered_orders, 2) AS late_pct,
       avg_days_vs_estimate,  -- negative = early
       ROUND(100.0 * late_orders / delivered_orders
             - (SELECT 100.0 * SUM(late_orders) / SUM(delivered_orders)
                FROM state_delivery), 2) AS pts_vs_national,
       RANK() OVER (ORDER BY 1.0 * late_orders / delivered_orders DESC) AS late_rank
FROM state_delivery
ORDER BY late_rank;


/* -----------------------------------------------------
   QUERY 2: Seller reliability (Q3, Q8)
   For: both teams (Seller Lookup page / seller flags)
   Which sellers are usually late, and which are on time
   but still get bad reviews?
   ----------------------------------------------------- */
WITH latest_review AS (
    -- some orders have more than one review, keep the newest
    SELECT order_id, review_score,
           ROW_NUMBER() OVER (PARTITION BY order_id
                              ORDER BY review_creation_date DESC) AS rn
    FROM olist.order_reviews
),
seller_orders AS (
    SELECT DISTINCT oi.seller_id, o.order_id,
           (o.order_delivered_customer_date > o.order_estimated_delivery_date) AS is_late,
           lr.review_score
    FROM olist.order_items oi
    JOIN olist.orders o ON o.order_id = oi.order_id
    LEFT JOIN latest_review lr ON lr.order_id = o.order_id AND lr.rn = 1
    WHERE o.order_status = 'delivered'
      AND o.order_delivered_customer_date IS NOT NULL
),
seller_stats AS (
    SELECT seller_id,
           COUNT(*) AS total_deliveries,
           ROUND(100.0 * SUM(CASE WHEN is_late THEN 1 ELSE 0 END) / COUNT(*), 2) AS late_pct,
           ROUND(AVG(review_score), 2) AS avg_review
    FROM seller_orders
    GROUP BY seller_id
    HAVING COUNT(*) >= 30
)
SELECT seller_id,
       total_deliveries,
       late_pct,
       avg_review,
       RANK() OVER (ORDER BY late_pct DESC) AS late_rank,
       CASE
           WHEN late_pct >= 2 * (SELECT 100.0 * AVG(CASE WHEN is_late THEN 1 ELSE 0 END)
                                 FROM seller_orders)
               THEN 'Consistently late'
           WHEN late_pct <= 10
                AND avg_review < (SELECT AVG(review_score) FROM seller_orders)
               THEN 'On time but low reviews'
           ELSE 'OK'
       END AS seller_flag
FROM seller_stats
ORDER BY late_pct DESC;


/* -----------------------------------------------------
   QUERY 3: Late deliveries by month (Q9)
   For: logistics team
   Which months do late deliveries peak?
   The recursive CTE makes a row for every month so
   months with no orders still show up as 0.
   ----------------------------------------------------- */
WITH RECURSIVE months AS (
    SELECT DATE_TRUNC('month', MIN(order_purchase_timestamp))::date AS month,
           DATE_TRUNC('month', MAX(order_purchase_timestamp))::date AS last_month
    FROM olist.orders
    UNION ALL
    SELECT (month + INTERVAL '1 month')::date, last_month
    FROM months
    WHERE month < last_month
),
monthly AS (
    SELECT DATE_TRUNC('month', order_purchase_timestamp)::date AS month,
           COUNT(*) AS delivered_orders,
           SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
                    THEN 1 ELSE 0 END) AS late_orders
    FROM olist.orders
    WHERE order_status = 'delivered'
      AND order_delivered_customer_date IS NOT NULL
    GROUP BY 1
)
SELECT TO_CHAR(m.month, 'YYYY-MM') AS month,
       COALESCE(mo.delivered_orders, 0) AS delivered_orders,
       COALESCE(mo.late_orders, 0) AS late_orders,
       ROUND(100.0 * mo.late_orders / mo.delivered_orders, 2) AS late_pct,
       COALESCE(mo.late_orders, 0)
         - LAG(COALESCE(mo.late_orders, 0)) OVER (ORDER BY m.month) AS change_vs_prev_month,
       SUM(COALESCE(mo.late_orders, 0)) OVER (ORDER BY m.month) AS running_late_total,
       RANK() OVER (ORDER BY COALESCE(mo.late_orders, 0) DESC) AS late_rank
FROM months m
LEFT JOIN monthly mo ON mo.month = m.month
ORDER BY m.month;


/* -----------------------------------------------------
   QUERY 4: Reviews for late vs on-time orders by
   product category (Q5, Q6)
   For: customer service team
   Does being late hurt reviews, and which categories
   get the most negative reviews?
   ----------------------------------------------------- */
WITH latest_review AS (
    SELECT order_id, review_score,
           ROW_NUMBER() OVER (PARTITION BY order_id
                              ORDER BY review_creation_date DESC) AS rn
    FROM olist.order_reviews
),
order_category AS (
    SELECT DISTINCT o.order_id,
           -- some categories have no English name
           COALESCE(pc.product_category_name_english, p.product_category_name, 'unknown') AS category,
           (o.order_delivered_customer_date > o.order_estimated_delivery_date) AS is_late,
           lr.review_score
    FROM olist.orders o
    JOIN olist.order_items oi ON oi.order_id = o.order_id
    JOIN olist.products p ON p.product_id = oi.product_id
    LEFT JOIN olist.product_categories pc ON pc.product_category_name = p.product_category_name
    JOIN latest_review lr ON lr.order_id = o.order_id AND lr.rn = 1
    WHERE o.order_status = 'delivered'
      AND o.order_delivered_customer_date IS NOT NULL
)
SELECT category,
       COUNT(*) AS reviewed_orders,
       ROUND(AVG(review_score) FILTER (WHERE NOT is_late), 2) AS avg_review_on_time,
       ROUND(AVG(review_score) FILTER (WHERE is_late), 2) AS avg_review_late,
       ROUND(100.0 * SUM(CASE WHEN review_score <= 2 THEN 1 ELSE 0 END) / COUNT(*), 2) AS negative_pct,
       DENSE_RANK() OVER (ORDER BY 1.0 * SUM(CASE WHEN review_score <= 2 THEN 1 ELSE 0 END)
                          / COUNT(*) DESC) AS negative_rank
FROM order_category
GROUP BY category
HAVING COUNT(*) >= 50
ORDER BY negative_rank;

/* Karl's schema_and_queries.sql file */
/* Karl Lebantino */
WITH product_sales AS(
	SELECT product_id,
		COUNT(order_item_id) AS units_sold
		FROM olist.order_items
			JOIN olist.orders USING(order_id)
		WHERE order_status = 'delivered'
		GROUP BY product_id
)
SELECT product_id,
	product_category_name_english,
	units_sold
		FROM product_sales
			JOIN olist.products USING(product_id)
			JOIN olist.product_categories USING(product_category_name)
		ORDER BY units_sold DESC
		LIMIT 10;

/* Melat Abera */ 
WITH order_timing AS (
	SELECT DISTINCT
		oi.seller_id, o.order_id,
		o.order_delivered_customer_date, o.order_estimated_delivery_date,
		CASE 
			WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0
		END AS delivery_status
		FROM olist.order_items oi
		JOIN olist.orders o ON oi.order_id = o.order_id
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT 
	seller_id,
	COUNT(*) AS total_deliveries,
	SUM(delivery_status) AS late_deliveries,
	ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2) AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > 50
ORDER BY late_percentage DESC;

WITH order_timing AS (
	SELECT DISTINCT
		oi.seller_id, o.order_id,
		o.order_delivered_customer_date, o.order_estimated_delivery_date,
		CASE 
			WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0
		END AS delivery_status
		FROM olist.order_items oi
		JOIN olist.orders o ON oi.order_id = o.order_id
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT 
	seller_id,
	COUNT(*) AS total_deliveries,
	SUM(delivery_status) AS late_deliveries,
	ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2) AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > 50
	AND 100.0 * SUM(delivery_status) / COUNT(*) > (
		-- Subquery: platform-wide late percentage
		SELECT 100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
				THEN 1 ELSE 0 END) / COUNT(*)
		FROM olist.orders
		WHERE order_status = 'delivered'
			AND order_delivered_customer_date IS NOT NULL
	)
ORDER BY late_percentage DESC;

/* Anika Kagalavadi */ 
WITH monthly AS (
SELECT DATE_TRUNC('month', order_purchase_timestamp) AS month,
		COUNT(*) AS total_orders,
		SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
			THEN 1 ELSE 0 END) AS late_orders
		FROM olist.orders
		WHERE order_status = 'delivered'
		GROUP BY month
)
SELECT month,
	total_orders,
	late_orders,
	ROUND(100.0 * late_orders / total_orders, 2) AS late_percentage,
	RANK() OVER (ORDER BY late_orders DESC) AS late_rank
		FROM monthly
		ORDER BY month;

Purpose: It counts delivered orders and late orders per month, works out the late percentage, and ranks the months so the peak month is rank 1.
Question answered from proposal: Q9: When do late deliveries peak?

/* Elleson Tran */
WITH RECURSIVE scores AS (
	SELECT 1 AS review_score
	UNION ALL
	SELECT review_score + 1 FROM scores WHERE review_score < 5
),
review_timing AS (
	SELECT r.review_score,
		CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date
			THEN 1 ELSE 0 END AS is_late
		FROM olist.order_reviews r
			JOIN olist.orders o USING(order_id)
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT s.review_score,
	SUM(CASE WHEN t.is_late = 1 THEN 1 ELSE 0 END) AS late_orders,
	SUM(CASE WHEN t.is_late = 0 THEN 1 ELSE 0 END) AS on_time_orders
		FROM scores s
			LEFT JOIN review_timing t USING(review_score)
		GROUP BY s.review_score
		ORDER BY s.review_score;

/* Optimization for Query 2 */ 
DROP INDEX IF EXISTS olist.idx_order_items_order_id;
DROP INDEX IF EXISTS olist.idx_orders_status_order;
DROP INDEX IF EXISTS olist.idx_order_items_seller_order;

/*
Successfully run. Total query runtime: 335 msec.
160 rows affected.
*/
WITH order_timing AS (
	SELECT DISTINCT
		oi.seller_id, o.order_id,
		o.order_delivered_customer_date, o.order_estimated_delivery_date,
		CASE 
			WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0
		END AS delivery_status
		FROM olist.order_items oi
		JOIN olist.orders o ON oi.order_id = o.order_id
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT 
	seller_id,
	COUNT(*) AS total_deliveries,
	SUM(delivery_status) AS late_deliveries,
	ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2) AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > 50
	AND 100.0 * SUM(delivery_status) / COUNT(*) > (
		-- Subquery: platform-wide late percentage
		SELECT 100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
				THEN 1 ELSE 0 END) / COUNT(*)
		FROM olist.orders
		WHERE order_status = 'delivered'
			AND order_delivered_customer_date IS NOT NULL
	)
ORDER BY late_percentage DESC;

/*
Successfully run. Total query runtime: 277 msec.
38 rows affected.
Planning Time: .912 ms
Execution Time: 261.116 ms
*/
EXPLAIN(ANALYZE, BUFFERS)
WITH order_timing AS (
	SELECT DISTINCT
		oi.seller_id, o.order_id,
		o.order_delivered_customer_date, o.order_estimated_delivery_date,
		CASE 
			WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0
		END AS delivery_status
		FROM olist.order_items oi
		JOIN olist.orders o ON oi.order_id = o.order_id
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT 
	seller_id,
	COUNT(*) AS total_deliveries,
	SUM(delivery_status) AS late_deliveries,
	ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2) AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > 50
	AND 100.0 * SUM(delivery_status) / COUNT(*) > (
		-- Subquery: platform-wide late percentage
		SELECT 100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
				THEN 1 ELSE 0 END) / COUNT(*)
		FROM olist.orders
		WHERE order_status = 'delivered'
			AND order_delivered_customer_date IS NOT NULL
	)
ORDER BY late_percentage DESC;

/*
idx_orders_status_order: Query returned successfully in 220 msec
idx_order_items_seller_order: Query returned successfully in 232 msec.
*/
CREATE INDEX IF NOT EXISTS idx_orders_status_order
ON olist.orders(order_status, order_id);
CREATE INDEX IF NOT EXISTS idx_order_items_seller_order
ON olist.order_items(seller_id, order_id);

/*
Successfully run. Total query runtime: 253 msec.
40 rows affected.
Planning Time: 4.848 ms
Execution Time: 224.907 ms
*/
EXPLAIN(ANALYZE, BUFFERS)
WITH order_timing AS (
	SELECT DISTINCT
		oi.seller_id, o.order_id,
		o.order_delivered_customer_date, o.order_estimated_delivery_date,
		CASE 
			WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0
		END AS delivery_status
		FROM olist.order_items oi
		JOIN olist.orders o ON oi.order_id = o.order_id
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT 
	seller_id,
	COUNT(*) AS total_deliveries,
	SUM(delivery_status) AS late_deliveries,
	ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2) AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > 50
	AND 100.0 * SUM(delivery_status) / COUNT(*) > (
		-- Subquery: platform-wide late percentage
		SELECT 100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
				THEN 1 ELSE 0 END) / COUNT(*)
		FROM olist.orders
		WHERE order_status = 'delivered'
			AND order_delivered_customer_date IS NOT NULL
	)
ORDER BY late_percentage DESC;

/*
olist.idx_orders_status_order: Query returned successfully in 43 msec
olist.idx_order_items_seller_order: Query returned successfully in 82 msec.
*/
DROP INDEX olist.idx_orders_status_order;
DROP INDEX olist.idx_order_items_seller_order;

/*
Successfully run. Total query runtime: 303 msec.
38 rows affected.
Planning Time: 3.135 ms
Execution Time: 280.469 ms
*/
EXPLAIN(ANALYZE, BUFFERS)
WITH order_timing AS (
	SELECT DISTINCT
		oi.seller_id, o.order_id,
		o.order_delivered_customer_date, o.order_estimated_delivery_date,
		CASE 
			WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 ELSE 0
		END AS delivery_status
		FROM olist.order_items oi
		JOIN olist.orders o ON oi.order_id = o.order_id
		WHERE o.order_status = 'delivered'
			AND o.order_delivered_customer_date IS NOT NULL
)
SELECT 
	seller_id,
	COUNT(*) AS total_deliveries,
	SUM(delivery_status) AS late_deliveries,
	ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2) AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > 50
	AND 100.0 * SUM(delivery_status) / COUNT(*) > (
		-- Subquery: platform-wide late percentage
		SELECT 100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
				THEN 1 ELSE 0 END) / COUNT(*)
		FROM olist.orders
		WHERE order_status = 'delivered'
			AND order_delivered_customer_date IS NOT NULL
	)
ORDER BY late_percentage DESC;

/*
idx_orders_status_order: Query returned successfully in 211 msec.
idx_order_items_seller_order: Query returned successfully in 248 msec
*/
CREATE INDEX IF NOT EXISTS idx_orders_status_order
ON olist.orders(order_status, order_id);

CREATE INDEX IF NOT EXISTS idx_order_items_seller_order
ON olist.order_items(seller_id, order_id);

/* Automation for Query 2 */ 
CREATE TEMP TABLE order_no_guardrail(
order_id text PRIMARY KEY,
order_purchase_timestamp timestamptz NOT NULL,
order_delivered_customer_date timestamptz
);

INSERT INTO order_no_guardrail
VALUES('bad1', '2018-06-03 10:00+00', '2018-06-01 10:00+00');

SELECT * FROM order_no_guardrail;

--- Practice table with a rule that checks if the delivery happened before the purchase date
CREATE TEMP TABLE order_guardrail(
order_id text PRIMARY KEY,
order_purchase_timestamp timestamptz NOT NULL,
order_delivered_customer_date timestamptz,
CONSTRAINT delivered_after_purchase
CHECK (order_delivered_customer_date IS NULL
OR order_delivered_customer_date >= order_purchase_timestamp)
);

--- If a delivery happens before the purchase date, then it gives an error
INSERT INTO order_guardrail
VALUES('bad1', '2018-06-03 10:00+00', '2018-06-01 10:00+00');

--- If a delivery happens on or after the purchase date, then it passes
INSERT INTO order_guardrail
VALUES('ok1', '2018-06-01 10:00+00', '2018-06-03 10:00+00');

--- Shows all of the orders in the practice table (only ok1, because bad1 was rejected)
SELECT * FROM order_guardrail;

--- Applies the same rule to the real orders table
ALTER TABLE ONLY olist.orders
  ADD CONSTRAINT delivered_after_purchase
  CHECK (order_delivered_customer_date IS NULL
         OR order_delivered_customer_date >= order_purchase_timestamp);

--- Logbook that records every insert, update and delete on the orders table
CREATE TABLE olist.orders_audit(
audit_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
order_id text NOT NULL,
operation text NOT NULL
  CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
changed_by text NOT NULL DEFAULT current_user,
old_status text,
new_status text,
old_delivered_date timestamptz,
new_delivered_date timestamptz
);

--- Removes the old delivery date only trigger and any earlier copy of the new trigger
DROP TRIGGER IF EXISTS order_delivery_audit_update
ON olist.orders;
DROP TRIGGER IF EXISTS orders_audit_trigger
ON olist.orders;

--- Tests changing a delivery date by 1 minute before the trigger exists
BEGIN;
UPDATE olist.orders
SET order_delivered_customer_date = COALESCE(order_delivered_customer_date, order_purchase_timestamp)
+ INTERVAL '1 minute'
WHERE order_id = (SELECT MIN(order_id) FROM olist.orders);
SELECT * FROM olist.orders_audit
ORDER BY audit_id DESC LIMIT 5;

--- Undo the test change
ROLLBACK;

--- Creates the instructions for the logbook
--- Records the type of command, what order was affected, and the old and new status and delivery date
CREATE OR REPLACE FUNCTION olist.log_orders_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
INSERT INTO olist.orders_audit(
order_id, operation,
old_status, new_status,
old_delivered_date, new_delivered_date
) VALUES(
COALESCE(NEW.order_id, OLD.order_id), TG_OP,
OLD.order_status, NEW.order_status,
OLD.order_delivered_customer_date, NEW.order_delivered_customer_date
);
RETURN NEW;
END;
$$;

--- The real automation
--- Runs the instructions automatically whenever an order is added, changed or deleted
--- The logbook also fills in who made the change and what time
CREATE TRIGGER orders_audit_trigger
AFTER INSERT OR UPDATE OR DELETE ON olist.orders
FOR EACH ROW
EXECUTE FUNCTION olist.log_orders_change();

--- Verification test. Runs the same test from earlier, but with the trigger on. The logbook records the change
BEGIN;
UPDATE olist.orders
SET order_delivered_customer_date = COALESCE(order_delivered_customer_date, order_purchase_timestamp)
+ INTERVAL '1 minute'
WHERE order_id = (SELECT MIN(order_id) FROM olist.orders);
SELECT * FROM olist.orders_audit
ORDER BY audit_id DESC LIMIT 5;

--- Undo the test change (the logbook entry is removed too)
ROLLBACK;

/* Extra Credit */
DROP TABLE IF EXISTS olist.icp_order_delivery;
CREATE TABLE olist.icp_order_delivery AS
SELECT o.order_id AS order_key,
	o.customer_id AS customer_key,
	('{"handoff_days": ' ||
		COALESCE((o.order_delivered_carrier_date::date - o.order_approved_at::date)::text, 'null') ||
	', "transit_days": ' ||
		COALESCE((o.order_delivered_customer_date::date - o.order_delivered_carrier_date::date)::text, 'null') ||
	', "delay_days": ' ||
		COALESCE((o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date)::text, 'null') ||
	'}')::jsonb AS deliverydata,
	ARRAY[CASE WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date
		THEN 'late' ELSE 'on_time' END] AS delivery_tags
FROM olist.orders o
WHERE o.order_status = 'delivered';

SELECT * 
FROM olist.icp_order_delivery;

CREATE INDEX IF NOT EXISTS idx_deliverydata_gin
ON olist.icp_order_delivery
USING GIN (deliverydata);

SELECT key, COUNT(*) AS rows_with_key
FROM olist.icp_order_delivery p
CROSS JOIN LATERAL jsonb_object_keys(p.deliverydata) AS keys(key)
GROUP BY key
ORDER BY rows_with_key DESC, key;

WITH late_orders AS (SELECT order_key,
    deliverydata->>'handoff_days' AS handoff_days,
    deliverydata->>'transit_days' AS transit_days,
    deliverydata->>'delay_days' AS delay_days,
    delivery_tags
  FROM olist.icp_order_delivery
)
SELECT delay_days, count(order_key)
	FROM late_orders
WHERE 'late' = ANY(delivery_tags)
GROUP BY delay_days
ORDER BY delay_days;

SELECT order_key, deliverydata->>'transit_days' AS transit_days
FROM olist.icp_order_delivery
WHERE deliverydata @> '{"delay_days": 0}'::jsonb
ORDER BY order_key;

SELECT kv.key,
       COUNT(*) AS rows_with_key,
       COUNT(DISTINCT kv.value) AS distinct_values
FROM olist.icp_order_delivery p
CROSS JOIN LATERAL jsonb_each_text(p.deliverydata) AS kv(key, value)
GROUP BY kv.key
ORDER BY rows_with_key DESC, kv.key;

/* Anika's schema_and_queries.sql File */ 
-- PART 1: SCHEMA --
CREATE SCHEMA IF NOT EXISTS olist;

@@ -667,6 +94,7 @@ CREATE TABLE IF NOT EXISTS olist.seller_products (
    PRIMARY KEY (seller_id, product_id)
);


-- PART 2: ADVANCED QUERIES --

/* QUERY 1: Late deliveries by state (Proposal Questions Answered: Q1, Q2)
@@ -817,6 +245,7 @@ GROUP BY category
HAVING COUNT(*) >= 50
ORDER BY negative_rank;


-- PART 3: PERFORMANCE OPTIMIZATION & MONITORING --
/* 3A. Query optimization: Query 2 (seller reliability)

@@ -886,8 +315,7 @@ ORDER BY late_pct DESC;
SET work_mem = '64MB';
ALTER DATABASE olist SET work_mem = '64MB';

/* -----------------------------------------------------
Index that does help: single-seller lookups (Seller Lookup page)
/* Index that does help: single-seller lookups (Seller Lookup page)
Query 2 reads every row, so indexes slowed it down. A query that needs one seller's rows is selective, so an index helps. */

CREATE INDEX IF NOT EXISTS idx_items_seller ON olist.order_items (seller_id);
@@ -897,7 +325,6 @@ EXPLAIN ANALYZE
SELECT * FROM olist.order_items
WHERE seller_id = (SELECT seller_id FROM olist.order_items LIMIT 1);


/* 3B. Automation: seller_flags table
- Check constraints only allow valid reasons and statuses
- Trigger sets updated_at automatically on every update
@@ -938,8 +365,26 @@ UPDATE olist.seller_flags SET status = 'Resolved' WHERE flag_id = 1;

SELECT * FROM olist.seller_flags;

/* 3C. Advanced constraint on the core orders table
   An order cannot be delivered before it was purchased.
   All existing orders pass this check (0 violations). */
ALTER TABLE olist.orders DROP CONSTRAINT IF EXISTS delivered_after_purchase;
ALTER TABLE olist.orders
  ADD CONSTRAINT delivered_after_purchase
  CHECK (order_delivered_customer_date IS NULL
         OR order_delivered_customer_date >= order_purchase_timestamp);

-- Test (expected to FAIL with a check constraint error, so it is commented out
-- to keep the file runnable). Uncomment to see the constraint reject a bad row:
-- UPDATE olist.orders
-- SET order_delivered_customer_date = order_purchase_timestamp - INTERVAL '1 day'
-- WHERE order_id = (SELECT MIN(order_id) FROM olist.orders);


-- PART 4: AUDIT TRAIL & DATA SECURITY --

/* 4A. Audit trail on seller_flags (used by the app)
   Stores the full old and new row as JSONB. */
CREATE TABLE IF NOT EXISTS olist.seller_flags_audit (
	audit_id SERIAL PRIMARY KEY,
    flag_id INTEGER,
@@ -984,4 +429,53 @@ SELECT audit_id, flag_id, operation,
	new_data ->> 'note' AS new_note,
	changed_by, changed_at
FROM olist.seller_flags_audit
ORDER BY audit_id;
ORDER BY audit_id;


/* 4B. Audit trail on the core orders table
Logs every INSERT, UPDATE and DELETE on olist.orders, with the old and new order status and delivery date, who made the change and when. */
CREATE TABLE IF NOT EXISTS olist.orders_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id TEXT NOT NULL,
    operation TEXT NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    changed_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    changed_by TEXT NOT NULL DEFAULT current_user,
    old_status TEXT,
    new_status TEXT,
    old_delivered_date TIMESTAMPTZ,
    new_delivered_date TIMESTAMPTZ
);

CREATE OR REPLACE FUNCTION olist.log_orders_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO olist.orders_audit (
        order_id, operation,
        old_status, new_status,
        old_delivered_date, new_delivered_date
    ) VALUES (
        COALESCE(NEW.order_id, OLD.order_id), TG_OP,
        OLD.order_status, NEW.order_status,
        OLD.order_delivered_customer_date, NEW.order_delivered_customer_date
    );
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS orders_audit_trigger ON olist.orders;
CREATE TRIGGER orders_audit_trigger
AFTER INSERT OR UPDATE OR DELETE ON olist.orders
FOR EACH ROW EXECUTE FUNCTION olist.log_orders_change();

-- Verification test: move one delivery date by 1 minute, check the log,
-- then ROLLBACK so the real data (and the log entry) are left unchanged.
BEGIN;
UPDATE olist.orders
SET order_delivered_customer_date = COALESCE(order_delivered_customer_date, order_purchase_timestamp) + INTERVAL '1 minute'
WHERE order_id = (SELECT MIN(order_id) FROM olist.orders);

SELECT * FROM olist.orders_audit
ORDER BY audit_id DESC LIMIT 5;
ROLLBACK;