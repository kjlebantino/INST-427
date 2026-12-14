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

selected_state = st.selectbox(
    "State",
    ["All", "SP", "RJ", "MG", "RS", "PR", "SC", "BA", "DF", "GO", "ES", "PE", "CE", "PA", "MT", "MA", "MS", "PB", "PI", "RN", "AL", "SE", "TO", "RO", "AM", "AC", "AP", "RR"]
)

state_val = "%" if selected_state == "All" else selected_state

top_n = st.slider("Show top states by late deliveries", 5, 25, 10)

SQL = text("""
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
SELECT *, RANK() OVER (ORDER BY late_orders DESC) AS
        late_rank
    FROM state_delays
)
SELECT *
FROM ranked
WHERE late_rank <= :top_n
ORDER BY late_rank, state;
""")

params = {"state": state_val,
        "top_n": top_n}
df = pd.read_sql(SQL, engine, params=params) 

st.metric("States shown", len(df))
st.dataframe(df, use_container_width=True) 
st.bar_chart(df, x="state", y="late_orders")