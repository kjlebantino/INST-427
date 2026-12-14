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

/* Anika's schema_and_queries.sql File */ 
-- PART 1: SCHEMA --
CREATE SCHEMA IF NOT EXISTS olist;

-- Locations: one row per zip code prefix (lat/lng averaged)
CREATE TABLE IF NOT EXISTS olist.zip_codes (
    zip_prefix INTEGER PRIMARY KEY,
    avg_lat DOUBLE PRECISION,
    avg_lng DOUBLE PRECISION,
    city VARCHAR(100),
    state CHAR(2)
);

CREATE TABLE IF NOT EXISTS olist.customers (
    customer_id VARCHAR(50) PRIMARY KEY,
    customer_unique_id VARCHAR(50),
    zip_prefix INTEGER REFERENCES olist.zip_codes(zip_prefix)
);

CREATE TABLE IF NOT EXISTS olist.sellers (
    seller_id VARCHAR(50) PRIMARY KEY,
    zip_prefix INTEGER REFERENCES olist.zip_codes(zip_prefix)
);

-- Portuguese category name -> English translation
CREATE TABLE IF NOT EXISTS olist.product_categories (
    product_category_name VARCHAR(100) PRIMARY KEY,
    product_category_name_english VARCHAR(100)
);

CREATE TABLE IF NOT EXISTS olist.products (
    product_id VARCHAR(50) PRIMARY KEY,
    product_category_name VARCHAR(100) REFERENCES olist.product_categories(product_category_name),
    product_name_lenght NUMERIC,
    product_description_lenght NUMERIC,
    product_photos_qty NUMERIC,
    product_weight_g NUMERIC,
    product_length_cm NUMERIC,
    product_height_cm NUMERIC,
    product_width_cm NUMERIC
);

-- Delivery timeline for each order
CREATE TABLE IF NOT EXISTS olist.orders (
    order_id VARCHAR(50) PRIMARY KEY,
    customer_id VARCHAR(50) REFERENCES olist.customers(customer_id),
    order_status VARCHAR(20),
    order_purchase_timestamp TIMESTAMP,
    order_approved_at TIMESTAMP,
    order_delivered_carrier_date TIMESTAMP,
    order_delivered_customer_date TIMESTAMP,
    order_estimated_delivery_date TIMESTAMP
);

-- Links each order to its products and sellers
CREATE TABLE IF NOT EXISTS olist.order_items (
    order_id VARCHAR(50) REFERENCES olist.orders(order_id),
    order_item_id INTEGER,
    product_id VARCHAR(50) REFERENCES olist.products(product_id),
    seller_id VARCHAR(50) REFERENCES olist.sellers(seller_id),
    shipping_limit_date TIMESTAMP,
    price NUMERIC(10,2),
    freight_value NUMERIC(10,2),
    PRIMARY KEY (order_id, order_item_id)
);

CREATE TABLE IF NOT EXISTS olist.order_payments (
    order_id VARCHAR(50) REFERENCES olist.orders(order_id),
    payment_sequential INTEGER,
    payment_type VARCHAR(30),
    payment_installments INTEGER,
    payment_value NUMERIC(10,2),
    PRIMARY KEY (order_id, payment_sequential)
);

-- No primary key: in the source data review_id is not unique and some
-- orders have several reviews (queries keep the newest per order)
CREATE TABLE IF NOT EXISTS olist.order_reviews (
    review_id VARCHAR(50),
    order_id VARCHAR(50) REFERENCES olist.orders(order_id),
    review_score INTEGER,
    review_comment_title TEXT,
    review_comment_message TEXT,
    review_creation_date TIMESTAMP,
    review_answer_timestamp TIMESTAMP
);

-- Summary of what each seller sold (derived from order_items)
CREATE TABLE IF NOT EXISTS olist.seller_products (
    seller_id VARCHAR(50) REFERENCES olist.sellers(seller_id),
    product_id VARCHAR(50) REFERENCES olist.products(product_id),
    first_sale_date DATE,
    units_sold BIGINT,
    avg_price NUMERIC,
    PRIMARY KEY (seller_id, product_id)
);

-- PART 2: ADVANCED QUERIES --

/* QUERY 1: Late deliveries by state (Proposal Questions Answered: Q1, Q2)
For: logistics team
Which states have the most late orders, and how far off the estimate are deliveries on average? */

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
	ROUND(100.0 * late_orders / delivered_orders - (SELECT 100.0 * SUM(late_orders) / SUM(delivered_orders)
		FROM state_delivery), 2) AS pts_vs_national,
	RANK() OVER (ORDER BY 1.0 * late_orders / delivered_orders DESC) AS late_rank
FROM state_delivery
ORDER BY late_rank;

/* QUERY 2: Seller reliability (Proposal Questions Answered: Q3, Q8)
For: both teams (Seller Lookup page / seller flags)
Which sellers are usually late, and which are on time but still get bad reviews? */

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

/* QUERY 3: Late deliveries by month (Q9)
For: logistics team
Which months do late deliveries peak? 

- The recursive CTE makes a row for every month so months with no orders still show up as 0.
- late_rank ranks by late percentage, only for months with at least 100 delivered orders. */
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
	COALESCE(mo.late_orders, 0) - LAG(COALESCE(mo.late_orders, 0)) OVER (ORDER BY m.month) AS change_vs_prev_month,
	SUM(COALESCE(mo.late_orders, 0)) OVER (ORDER BY m.month) AS running_late_total,
	RANK() OVER (ORDER BY CASE WHEN mo.delivered_orders >= 100
		THEN 1.0 * mo.late_orders / mo.delivered_orders
		END DESC NULLS LAST) AS late_rank
FROM months m
LEFT JOIN monthly mo ON mo.month = m.month
ORDER BY m.month;

/* QUERY 4: Reviews for late vs on-time orders by product category (Q5, Q6)
For: customer service team
Does being late hurt reviews, and which categories get the most negative reviews? */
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
	DENSE_RANK() OVER (ORDER BY 1.0 * SUM(CASE WHEN review_score <= 2 THEN 1 ELSE 0 END) / COUNT(*) DESC) AS negative_rank
FROM order_category
GROUP BY category
HAVING COUNT(*) >= 50
ORDER BY negative_rank;

-- PART 3: PERFORMANCE OPTIMIZATION & MONITORING --
/* 3A. Query optimization: Query 2 (seller reliability)

Run EXPLAIN ANALYZE on Query 2 to see its execution plan.
We ran it before and after each attempt below.

Results (Execution Time):
	Baseline:  400.400 ms  Seq scans on all 3 tables; the ROW_NUMBER and DISTINCT sorts spilled to disk
	(default work_mem = 4MB)
	
	Attempt 1: 669.567 ms - Added 3 indexes (see below). PostgreSQL used index scans, which read ~195k pages instead
	of ~6k because the query reads almost every row
	Attempt 2: 430.233 ms - Dropped the orders and order_items indexes
	Attempt 3: 300.290 ms - Raised work_mem to 64MB: sorts and the CTE stay in memory (25.0% faster than baseline)

	Attempt 1 indexes (created, then dropped because they slowed Query 2):
		CREATE INDEX idx_reviews_order_date ON olist.order_reviews (order_id, review_creation_date DESC)
		CREATE INDEX idx_items_order_seller ON olist.order_items (order_id, seller_id)
		CREATE INDEX idx_orders_delivered   ON olist.orders (order_id) WHERE order_status = 'delivered' */

EXPLAIN ANALYZE
WITH latest_review AS (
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

-- Final fix: give sorts enough memory so they don't spill to disk.
-- SET applies to the current session; ALTER DATABASE makes it the default for new connections
-- database.py also runs SET work_mem after connecting, since database-level settings may not be included in a pg_dump restore.
SET work_mem = '64MB';
ALTER DATABASE olist SET work_mem = '64MB';

/* -----------------------------------------------------
Index that does help: single-seller lookups (Seller Lookup page)
Query 2 reads every row, so indexes slowed it down. A query that needs one seller's rows is selective, so an index helps. */

CREATE INDEX IF NOT EXISTS idx_items_seller ON olist.order_items (seller_id);
ANALYZE olist.order_items;

EXPLAIN ANALYZE
SELECT * FROM olist.order_items
WHERE seller_id = (SELECT seller_id FROM olist.order_items LIMIT 1);


/* 3B. Automation: seller_flags table
- Check constraints only allow valid reasons and statuses
- Trigger sets updated_at automatically on every update
- Users flag problem sellers here; the original Olist data is never changed. */

CREATE TABLE IF NOT EXISTS olist.seller_flags (
    flag_id SERIAL PRIMARY KEY,
    seller_id TEXT NOT NULL REFERENCES olist.sellers(seller_id),
    reason TEXT NOT NULL CHECK (reason IN ('Late deliveries', 'Low reviews despite on time', 'Other')),
    note TEXT,
    status TEXT NOT NULL DEFAULT 'Open' CHECK (status IN ('Open', 'Investigating', 'Resolved')),
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);

-- clock_timestamp() gives the actual current time. NOW() would return the
-- transaction start time, so an INSERT and UPDATE in one transaction would get the same timestamp
CREATE OR REPLACE FUNCTION olist.set_updated_at() RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at := clock_timestamp();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_flags_updated_at ON olist.seller_flags;
CREATE TRIGGER trg_flags_updated_at
BEFORE UPDATE ON olist.seller_flags
FOR EACH ROW EXECUTE FUNCTION olist.set_updated_at();

-- Test: insert a flag, then update it in a separate run.
-- updated_at should be later than created_at.
-- (only inserts the test flag if it isn't there yet)
INSERT INTO olist.seller_flags (seller_id, reason, note)
SELECT (SELECT seller_id FROM olist.sellers LIMIT 1), 'Late deliveries', 'Test flag'
WHERE NOT EXISTS (SELECT 1 FROM olist.seller_flags WHERE flag_id = 1);

UPDATE olist.seller_flags SET status = 'Resolved' WHERE flag_id = 1;

SELECT * FROM olist.seller_flags;


-- PART 4: AUDIT TRAIL & DATA SECURITY --
CREATE TABLE IF NOT EXISTS olist.seller_flags_audit (
	audit_id SERIAL PRIMARY KEY,
    flag_id INTEGER,
    operation TEXT NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    old_data JSONB,   -- row before the change (NULL for INSERT)
    new_data JSONB,   -- row after the change (NULL for DELETE)
    changed_by TEXT NOT NULL DEFAULT current_user,
    changed_at TIMESTAMP NOT NULL DEFAULT clock_timestamp()
);

CREATE OR REPLACE FUNCTION olist.audit_seller_flags() RETURNS TRIGGER AS $$
BEGIN
	IF TG_OP = 'INSERT' THEN
		INSERT INTO olist.seller_flags_audit (flag_id, operation, old_data, new_data)
        VALUES (NEW.flag_id, 'INSERT', NULL, to_jsonb(NEW));
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO olist.seller_flags_audit (flag_id, operation, old_data, new_data)
        VALUES (NEW.flag_id, 'UPDATE', to_jsonb(OLD), to_jsonb(NEW));
        RETURN NEW;
    ELSE  -- DELETE
        INSERT INTO olist.seller_flags_audit (flag_id, operation, old_data, new_data)
        VALUES (OLD.flag_id, 'DELETE', to_jsonb(OLD), NULL);
        RETURN OLD;
    END IF;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_audit_seller_flags ON olist.seller_flags;
CREATE TRIGGER trg_audit_seller_flags
AFTER INSERT OR UPDATE OR DELETE ON olist.seller_flags
FOR EACH ROW EXECUTE FUNCTION olist.audit_seller_flags();

-- Verification test (required explicit test query)
UPDATE olist.seller_flags
SET note = 'Contacted seller about repeated delays'
WHERE flag_id = 1;

-- The audit row shows the old and new note, who changed it, and when
SELECT audit_id, flag_id, operation,
	old_data ->> 'note' AS old_note,
	new_data ->> 'note' AS new_note,
	changed_by, changed_at
FROM olist.seller_flags_audit
ORDER BY audit_id;