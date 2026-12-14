#Python-to-Postgres database bridge functions for the Olist logistics dashboard.
#Every query in this file is parameterized with bound :placeholders, so user input
#from the Streamlit interface can never be executed as SQL.
from sqlalchemy import create_engine, text
import pandas as pd
import duckdb
import psycopg
import sqlalchemy
import streamlit as st

@st.cache_resource
def get_engine():
    return create_engine(st.secrets["postgres"]["url"])

engine = get_engine()

#Takes the list of English category names from Olist, then it populates the dropdown with them.
@st.cache_data
def load_categories():
    return pd.read_sql(text("""
SELECT DISTINCT product_category_name_english
FROM olist.product_categories
ORDER BY product_category_name_english;
"""), engine)

#Platform-wide delivery totals for the selected period.
@st.cache_data
def load_platform_summary(start_date, end_date):
    SQL = text("""
-- PLATFORM-WIDE DELIVERY SUMMARY
SELECT COUNT(*) AS delivered_orders,
    SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
        THEN 1 ELSE 0 END) AS late_orders,
    ROUND(100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
        THEN 1 ELSE 0 END) / COUNT(*), 2)::float AS late_percentage
FROM olist.orders
WHERE order_status = 'delivered'
    AND order_delivered_customer_date IS NOT NULL
    AND order_purchase_timestamp >= :start_ts
    AND order_purchase_timestamp <= :end_ts;
""")

    params = {"start_ts": start_date + " 00:00:00",
            "end_ts": end_date + " 23:59:59"}
    return pd.read_sql(SQL, engine, params=params)

#Monthly late delivery trend, ranked by late order volume.
@st.cache_data
def load_monthly_late(start_date, end_date):
    SQL = text("""
-- MONTHLY LATE DELIVERY TREND
WITH monthly AS (
    SELECT DATE_TRUNC('month', order_purchase_timestamp) AS month,
        COUNT(*) AS total_orders,
        SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
            THEN 1 ELSE 0 END) AS late_orders
    FROM olist.orders
    WHERE order_status = 'delivered'
        AND order_purchase_timestamp >= :start_ts
        AND order_purchase_timestamp <= :end_ts
    GROUP BY month
)
SELECT month,
    total_orders,
    late_orders,
    ROUND(100.0 * late_orders / total_orders, 2)::float AS late_percentage,
    RANK() OVER (ORDER BY late_orders DESC) AS late_rank
FROM monthly
ORDER BY month;
""")

    params = {"start_ts": start_date + " 00:00:00",
            "end_ts": end_date + " 23:59:59"}
    return pd.read_sql(SQL, engine, params=params)

#Sellers with the highest late percentage, ranked and cut off at the chosen depth.
@st.cache_data
def load_seller_late(start_date, end_date, min_deliveries, top_n):
    SQL = text("""
-- WORST PERFORMING SELLERS BY LATE PERCENTAGE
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
        AND o.order_purchase_timestamp >= :start_ts
        AND o.order_purchase_timestamp <= :end_ts
), seller_stats AS (
    SELECT seller_id,
        COUNT(*) AS total_deliveries,
        SUM(delivery_status) AS late_deliveries,
        ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2)::float AS late_percentage
    FROM order_timing
    GROUP BY seller_id
    HAVING COUNT(*) > :min_deliveries
), ranked AS (
    SELECT *, RANK() OVER (ORDER BY late_percentage DESC) AS late_rank
    FROM seller_stats
)
SELECT seller_id,
    total_deliveries,
    late_deliveries,
    late_percentage,
    late_rank
FROM ranked
WHERE late_rank <= :top_n
ORDER BY late_rank, seller_id;
""")

    params = {"start_ts": start_date + " 00:00:00",
            "end_ts": end_date + " 23:59:59",
            "min_deliveries": min_deliveries,
            "top_n": top_n}
    return pd.read_sql(SQL, engine, params=params)

#Sellers running worse than the platform average, found with a subquery.
@st.cache_data
def load_sellers_above_platform(start_date, end_date, min_deliveries):
    SQL = text("""
-- SELLERS ABOVE THE PLATFORM-WIDE LATE RATE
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
        AND o.order_purchase_timestamp >= :start_ts
        AND o.order_purchase_timestamp <= :end_ts
)
SELECT
    seller_id,
    COUNT(*) AS total_deliveries,
    SUM(delivery_status) AS late_deliveries,
    ROUND(100.0 * SUM(delivery_status) / COUNT(*), 2)::float AS late_percentage
FROM order_timing
GROUP BY seller_id
HAVING COUNT(*) > :min_deliveries
    AND 100.0 * SUM(delivery_status) / COUNT(*) > (
        -- Subquery: platform-wide late percentage
        SELECT 100.0 * SUM(CASE WHEN order_delivered_customer_date > order_estimated_delivery_date
                THEN 1 ELSE 0 END) / COUNT(*)
        FROM olist.orders
        WHERE order_status = 'delivered'
            AND order_delivered_customer_date IS NOT NULL
            AND order_purchase_timestamp >= :start_ts
            AND order_purchase_timestamp <= :end_ts
    )
ORDER BY late_percentage DESC;
""")

    params = {"start_ts": start_date + " 00:00:00",
            "end_ts": end_date + " 23:59:59",
            "min_deliveries": min_deliveries}
    return pd.read_sql(SQL, engine, params=params)

#Review scores against delivery timeliness, with every score 1-5 generated recursively.
@st.cache_data
def load_review_timing(start_date, end_date):
    SQL = text("""
-- REVIEW SCORE VERSUS DELIVERY TIMELINESS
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
        AND o.order_purchase_timestamp >= :start_ts
        AND o.order_purchase_timestamp <= :end_ts
)
SELECT s.review_score,
    SUM(CASE WHEN t.is_late = 1 THEN 1 ELSE 0 END) AS late_orders,
    SUM(CASE WHEN t.is_late = 0 THEN 1 ELSE 0 END) AS on_time_orders
FROM scores s
    LEFT JOIN review_timing t USING(review_score)
GROUP BY s.review_score
ORDER BY s.review_score;
""")

    params = {"start_ts": start_date + " 00:00:00",
            "end_ts": end_date + " 23:59:59"}
    return pd.read_sql(SQL, engine, params=params)

#Highest volume delivered products, which is the catalog driving the shipping workload.
@st.cache_data
def load_top_products(start_date, end_date, category, top_n):
    SQL = text("""
-- HIGHEST VOLUME DELIVERED PRODUCTS
WITH product_sales AS (
    SELECT product_id,
        COUNT(order_item_id) AS units_sold
    FROM olist.order_items
        JOIN olist.orders USING(order_id)
    WHERE order_status = 'delivered'
        AND order_purchase_timestamp >= :start_ts
        AND order_purchase_timestamp <= :end_ts
    GROUP BY product_id
), categorized AS (
    SELECT product_id,
        product_category_name_english,
        units_sold
    FROM product_sales
        JOIN olist.products USING(product_id)
        JOIN olist.product_categories USING(product_category_name)
    WHERE product_category_name_english LIKE :category
), ranked AS (
    SELECT *, RANK() OVER (ORDER BY units_sold DESC) AS units_rank
    FROM categorized
)
SELECT product_id,
    product_category_name_english,
    units_sold,
    units_rank
FROM ranked
WHERE units_rank <= :top_n
ORDER BY units_rank, product_id;
""")

    params = {"start_ts": start_date + " 00:00:00",
            "end_ts": end_date + " 23:59:59",
            "category": category,
            "top_n": top_n}
    return pd.read_sql(SQL, engine, params=params)

#Extra credit: late deliveries by customer state, using the delivery_tags array in icp_order_delivery.
@st.cache_data
def load_state_late(state, top_n):
    SQL = text("""
-- LATE DELIVERIES BY CUSTOMER STATE
WITH state_delays AS (
    SELECT zip_codes.state,
        COUNT(order_key) AS orders,
        COUNT(*) FILTER (WHERE delivery_tags @> ARRAY['late']) AS late_orders
    FROM olist.icp_order_delivery
    JOIN olist.customers ON customers.customer_id = icp_order_delivery.customer_key
    JOIN olist.zip_codes ON zip_codes.zip_prefix = customers.zip_prefix
    WHERE state LIKE :state
    GROUP BY zip_codes.state
), ranked AS (
    SELECT *, RANK() OVER (ORDER BY late_orders DESC) AS late_rank
    FROM state_delays
)
SELECT *
FROM ranked
WHERE late_rank <= :top_n
ORDER BY late_rank, state;
""")

    params = {"state": state,
            "top_n": top_n}
    return pd.read_sql(SQL, engine, params=params)