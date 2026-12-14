
/* 1 */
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

/* 2 
Successfully run. Total query runtime: 905 msec.
160 rows affected. */ 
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

/* 3 */ 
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

/* 4 */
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