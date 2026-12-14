#Run these on terminal
#python3.14 -m pip install -r requirements.txt
#Make sure you use python3.14, because the newest python version is not compatible with streamlit
#Run from the project root so the .streamlit folder is found:
#python3.14 -m streamlit run app/main.py
#Needs a Postgres URL in .streamlit/secrets.toml under [postgres] url.

import pandas as pd
import streamlit as st
from database import load_categories, load_platform_summary, load_monthly_late
from database import load_seller_late, load_sellers_above_platform
from database import load_review_timing, load_top_products

#The Olist order history runs from September 2016 through October 2018.
period_ranges = {
    "All periods": ("2016-09-01", "2018-10-31"),
    "2016": ("2016-01-01", "2016-12-31"),
    "2017": ("2017-01-01", "2017-12-31"),
    "2018": ("2018-01-01", "2018-12-31")
}

category_df = load_categories()

#Dropdown menu for the reporting period
selected_period = st.selectbox("Reporting period", period_ranges)

#Looks up the start and end dates for the selected period.
start_date, end_date = period_ranges[selected_period]

#Dropdown menu for the product category
selected_category = st.selectbox("Product category",
        ["All"] + category_df["product_category_name_english"].tolist())

cat_val = "%" if selected_category == "All" else selected_category

top_n = st.slider("Rows to show in ranked tables", 5, 25, 10)

min_deliveries = st.slider("Minimum deliveries per seller", 10, 200, 50)

summary_df = load_platform_summary(start_date, end_date)

if len(summary_df) == 0 or summary_df["delivered_orders"][0] == 0:
    st.info("No delivered orders fall inside this reporting period.")
else:
    st.metric("Delivered orders", int(summary_df["delivered_orders"][0]))
    st.metric("Late deliveries", int(summary_df["late_orders"][0]))
    st.metric("Platform late rate", summary_df["late_percentage"][0])

monthly_df = load_monthly_late(start_date, end_date)

st.metric("Months covered", len(monthly_df))

if len(monthly_df) == 0:
    st.info("No delivered orders were purchased inside this reporting period.")
else:
    st.dataframe(monthly_df, use_container_width=True)
    st.bar_chart(monthly_df, x="month", y="late_percentage")

seller_df = load_seller_late(start_date, end_date, min_deliveries, top_n)

st.metric("Sellers shown", len(seller_df))

if len(seller_df) == 0:
    st.info("No seller cleared the minimum delivery count in this period.")
else:
    st.dataframe(seller_df, use_container_width=True)
    st.bar_chart(seller_df, x="seller_id", y="late_percentage")

flagged_df = load_sellers_above_platform(start_date, end_date, min_deliveries)

st.metric("Sellers above the platform late rate", len(flagged_df))

if len(flagged_df) == 0:
    st.info("No seller is running worse than the platform average right now.")
else:
    st.dataframe(flagged_df, use_container_width=True)
    st.bar_chart(flagged_df, x="seller_id", y="late_percentage")

review_df = load_review_timing(start_date, end_date)

if len(review_df) == 0:
    st.info("No reviews are attached to delivered orders in this period.")
else:
    st.dataframe(review_df, use_container_width=True)
    st.bar_chart(review_df, x="review_score", y=["late_orders", "on_time_orders"])

products_df = load_top_products(start_date, end_date, cat_val, top_n)

st.metric("Products shown", len(products_df))

if len(products_df) == 0:
    st.info("No delivered products match this category in this period.")
else:
    st.dataframe(products_df, use_container_width=True)
    st.bar_chart(products_df, x="product_id", y="units_sold")