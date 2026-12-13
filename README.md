# Olist Delivery Performance & Customer Satisfaction Dashboard

**INST427: Advanced SQL Topics in Information and Data Science, Team 2**

Team Members: Karl Lebantino, Anika Kagalavadi, Melat Abera, Thuy-Nhi Tran

A PostgreSQL database and Streamlit dashboard that show where, when and why deliveries on a Brazilian e-commerce marketplace arrive late, and how late deliveries affect customer reviews.

---
## Overview

In online shopping, customers can't judge a product until it arrives, so delivery quality shapes their reviews and whether they come back. This project analyzes about 100,000 real, anonymized orders from **Olist**, a Brazilian marketplace that connects small businesses to online sales channels. The data covers September 2016 to October 2018. The data follows each order through purchase, payment approval, handoff to the carrier, delivery and the promised delivery date.

## Target audience

The dashboard serves two teams at Olist:

- **Logistics team:** finds which regions, months and sellers have the most late deliveries, and how far deliveries miss their estimates.
- **Customer service team:** sees which sellers and product categories get the most negative reviews, and whether late delivery is the cause.

Both teams see the same reports, and they can share findings by flagging problem sellers in the app.

## Questions answered

| Query | Audience questions | Team |
|---|---|---|
| **1. Late deliveries by state** | Which regions have the highest share of late orders? How far off the estimate are deliveries in each state? | Logistics |
| **2. Seller reliability** | Which sellers are consistently late? Which deliver on time but still get low reviews? | Both |
| **3. Late deliveries by month** | In which months do late deliveries peak? | Logistics |
| **4. Reviews by category, late vs. on time** | Does being late hurt reviews? Which categories get the most negative feedback? | Customer service |

The queries use multi-table joins, subqueries, recursive and non-recursive CTEs, and window functions (`RANK`, `DENSE_RANK`, `ROW_NUMBER`, `LAG`, running `SUM`).

### Key findings

- **Alagoas (AL)** has the highest late-delivery rate at 23.93%. São Paulo (SP) is at 5.89% despite having the most orders.
- Late deliveries peaked in **March 2018 (21.36%)**, **February 2018 (15.99%)** and **November 2017 (14.31%, Black Friday)**.
- Late orders get much lower reviews in every category. For example, office furniture averages 3.75 stars on time vs. 2.56 when late.

## App features

The Streamlit app has three pages:

- **Delivery Performance (logistics):** late-delivery rates by state and month, with filters.
- **Customer Satisfaction (customer service):** review scores by product category, late vs. on time.
- **Seller Lookup:** each seller's on-time rate, average review and flag status.

The original Olist data is **read-only** in the app. The one place users can add, update and delete data is the **seller flag** feature: users flag a problem seller with a reason and a note, then update the status as they investigate. Flags are stored in a separate table, so the source data never changes.

## Database features

- **Schema:** 10 tables from the Olist dataset, with primary keys and foreign keys, plus `seller_flags` and `seller_flags_audit`.
- **Data cleaning in SQL:** duplicate reviews are resolved by keeping the newest review per order (`ROW_NUMBER`), and missing English category names fall back to the Portuguese name (`COALESCE`).
- **Automation:** `CHECK` constraints on flag reasons and statuses, plus a trigger that sets `updated_at` automatically.
- **Audit trail:** a trigger logs every INSERT, UPDATE and DELETE on `seller_flags`, storing the full old and new row as **JSONB** along with the user and timestamp.
- **Performance tuning:** Query 2 was analyzed with `EXPLAIN ANALYZE`. Indexes slowed it down because it reads nearly every row, while raising `work_mem` to 64 MB kept its sorts in memory and cut execution time from 400.400 ms to 300.290 ms (25.0% faster). An index on `order_items(seller_id)` speeds up single-seller lookups.

## Repository structure

```
├── README.md               Project overview and setup instructions
├── requirements.txt        Python dependencies
├── schema_and_queries.sql  Schema, 4 queries, optimization, triggers and audit trail
├── database_backup.sql     Full pg_dump of the populated database
├── app/
│   ├── main.py             Streamlit application
│   └── database.py         PostgreSQL connection and parameterized query functions
└── report.pdf              Final project report, including the ERD
```

## Setup

### Requirements
- PostgreSQL 16 or later (built and tested on PostgreSQL 18)
- Python 3.10 or later

### 1. Restore the database

If `database_backup.sql` is zipped, unzip it first.

From a terminal:
```bash
createdb -U postgres olist
psql -U postgres -d olist -f database_backup.sql
```

Or in pgAdmin: create a database named `olist`, open the **Query Tool** on it, open `database_backup.sql` and run it.

The backup includes all tables, data, constraints, triggers and indexes. `schema_and_queries.sql` documents the same objects and is safe to re-run.

### 2. Install the Python packages
```bash
pip install -r requirements.txt
```

### 3. Set the database connection

The app reads its connection settings from environment variables. Defaults are shown in brackets:

| Variable | Default |
|---|---|
| `DB_HOST` | `localhost` |
| `DB_PORT` | `5432` |
| `DB_NAME` | `olist` |
| `DB_USER` | `postgres` |
| `DB_PASSWORD` | *(none)* |

For example, on macOS or Linux:
```bash
export DB_PASSWORD=your_password
```

### 4. Run the app
```bash
streamlit run app/main.py
```
The dashboard opens in your browser at `http://localhost:8501`.

## Security

All database access goes through `app/database.py`, which uses **parameterized queries**. User input is passed separately from the SQL text and never inserted into the query string, which prevents SQL injection.

## Data source

Olist. (2018). *Brazilian E-Commerce Public Dataset by Olist* [Data set]. Kaggle. https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce

The data is real but anonymized: customer and seller IDs are hashed, and locations are limited to zip code prefixes.
