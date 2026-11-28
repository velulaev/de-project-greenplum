-- =====================================================================
-- 07_checks.sql — самопроверка: повторяет требования автопроверки.
-- Каждая строка результата: check_name, passed (true/false), details.
-- Все проверки должны вернуть passed = true.
-- =====================================================================

WITH
mart AS (SELECT * FROM cdm.dm_sales_performance),
dds_completed AS (
    SELECT COUNT(*) AS cnt, SUM(order_amount) AS amt
    FROM dds.fact_orders WHERE order_status = 'completed'
),
required_cols AS (
    SELECT * FROM (VALUES
        ('stg','customers','customer_id'),('stg','customers','customer_name'),('stg','customers','signup_dt'),
        ('stg','customers','region'),('stg','customers','customer_segment'),
        ('stg','channels','channel_id'),('stg','channels','channel_name'),('stg','channels','channel_type'),
        ('stg','campaigns','campaign_id'),('stg','campaigns','campaign_name'),('stg','campaigns','channel_id'),
        ('stg','campaigns','start_dt'),('stg','campaigns','end_dt'),('stg','campaigns','budget'),
        ('stg','orders','order_id'),('stg','orders','order_dt'),('stg','orders','customer_id'),
        ('stg','orders','campaign_id'),('stg','orders','order_amount'),('stg','orders','order_status'),
        ('stg','order_items','order_item_id'),('stg','order_items','order_id'),('stg','order_items','product_id'),
        ('stg','order_items','product_name'),('stg','order_items','quantity'),('stg','order_items','price'),
        ('dds','dim_customers','load_dt'),('dds','dim_customers','load_src'),
        ('dds','dim_channels','load_dt'),('dds','dim_channels','load_src'),
        ('dds','dim_campaigns','load_dt'),('dds','dim_campaigns','load_src'),
        ('dds','fact_orders','load_dt'),('dds','fact_orders','load_src'),
        ('dds','fact_order_items','load_dt'),('dds','fact_order_items','load_src'),
        ('cdm','dm_sales_performance','report_dt'),('cdm','dm_sales_performance','campaign_id'),
        ('cdm','dm_sales_performance','campaign_name'),('cdm','dm_sales_performance','channel_id'),
        ('cdm','dm_sales_performance','channel_name'),('cdm','dm_sales_performance','orders_count'),
        ('cdm','dm_sales_performance','customers_count'),('cdm','dm_sales_performance','order_amount'),
        ('cdm','dm_sales_performance','avg_order_amount'),('cdm','dm_sales_performance','new_customers'),
        ('cdm','dm_sales_performance','campaign_budget'),('cdm','dm_sales_performance','spend'),
        ('cdm','dm_sales_performance','revenue'),('cdm','dm_sales_performance','roi')
    ) v(sch, tbl, col)
)
SELECT '01 schemas stg, dds, cdm exist' AS check_name,
       (SELECT COUNT(*) FROM information_schema.schemata
         WHERE schema_name IN ('stg','dds','cdm')) = 3 AS passed,
       '' AS details
UNION ALL
SELECT '02 required columns exist',
       NOT EXISTS (SELECT 1 FROM required_cols r
                   WHERE NOT EXISTS (SELECT 1 FROM information_schema.columns c
                                     WHERE c.table_schema = r.sch AND c.table_name = r.tbl
                                       AND c.column_name = r.col)),
       (SELECT COALESCE(string_agg(sch||'.'||tbl||'.'||col, ', '), '') FROM required_cols r
         WHERE NOT EXISTS (SELECT 1 FROM information_schema.columns c
                           WHERE c.table_schema = r.sch AND c.table_name = r.tbl
                             AND c.column_name = r.col))
UNION ALL
SELECT '03 stg volumes (100/4/10/600/2000)',
       (SELECT COUNT(*) FROM stg.customers)   >= 100 AND
       (SELECT COUNT(*) FROM stg.channels)    >= 4   AND
       (SELECT COUNT(*) FROM stg.campaigns)   >= 10  AND
       (SELECT COUNT(*) FROM stg.orders)      >= 600 AND
       (SELECT COUNT(*) FROM stg.order_items) >= 2000,
       (SELECT COUNT(*) FROM stg.customers)||'/'||(SELECT COUNT(*) FROM stg.channels)||'/'||
       (SELECT COUNT(*) FROM stg.campaigns)||'/'||(SELECT COUNT(*) FROM stg.orders)||'/'||
       (SELECT COUNT(*) FROM stg.order_items)
UNION ALL
SELECT '04 stg has all statuses, regions, segments',
       (SELECT COUNT(DISTINCT order_status) FROM stg.orders
         WHERE order_status IN ('completed','cancelled','returned')) = 3
       AND (SELECT COUNT(DISTINCT region) FROM stg.customers) > 1
       AND (SELECT COUNT(DISTINCT customer_segment) FROM stg.customers) > 1,
       (SELECT string_agg(order_status||'='||n, ', ') FROM
          (SELECT order_status, COUNT(*) n FROM stg.orders GROUP BY 1 ORDER BY 1) t)
UNION ALL
SELECT '05 dds tables are filled',
       (SELECT COUNT(*) FROM dds.dim_customers) > 0 AND (SELECT COUNT(*) FROM dds.dim_channels) > 0 AND
       (SELECT COUNT(*) FROM dds.dim_campaigns) > 0 AND (SELECT COUNT(*) FROM dds.fact_orders) > 0 AND
       (SELECT COUNT(*) FROM dds.fact_order_items) > 0,
       ''
UNION ALL
SELECT '06 no rows lost stg -> dds, keys resolved',
       (SELECT COUNT(*) FROM dds.fact_orders) = (SELECT COUNT(*) FROM stg.orders)
       AND (SELECT COUNT(*) FROM dds.fact_order_items) = (SELECT COUNT(*) FROM stg.order_items)
       AND (SELECT COUNT(*) FROM dds.fact_orders WHERE customer_key IS NULL OR campaign_key IS NULL) = 0,
       ''
UNION ALL
SELECT '07 service columns filled',
       (SELECT COUNT(*) FROM dds.fact_orders WHERE load_dt IS NULL OR load_src IS NULL) = 0
       AND (SELECT COUNT(*) FROM dds.dim_customers WHERE load_dt IS NULL OR load_src IS NULL) = 0,
       ''
UNION ALL
SELECT '08 mart is filled', (SELECT COUNT(*) FROM mart) > 0, (SELECT COUNT(*) FROM mart)::text
UNION ALL
SELECT '09 mart orders_count = completed orders in dds',
       (SELECT SUM(orders_count) FROM mart) = (SELECT cnt FROM dds_completed),
       (SELECT SUM(orders_count) FROM mart)||' vs '||(SELECT cnt FROM dds_completed)
UNION ALL
SELECT '10 mart order_amount = sum of completed orders',
       (SELECT SUM(order_amount) FROM mart) = (SELECT amt FROM dds_completed),
       (SELECT SUM(order_amount) FROM mart)||' vs '||(SELECT amt FROM dds_completed)
UNION ALL
SELECT '11 no cancelled/returned orders in mart (by day x campaign)',
       NOT EXISTS (
           SELECT 1
           FROM (SELECT order_date, campaign_id, COUNT(*) c, SUM(order_amount) s
                 FROM dds.fact_orders WHERE order_status = 'completed'
                 GROUP BY 1, 2) d
           FULL JOIN mart m ON m.report_dt = d.order_date AND m.campaign_id = d.campaign_id
           WHERE m.orders_count IS DISTINCT FROM d.c::int OR m.order_amount IS DISTINCT FROM d.s),
       ''
UNION ALL
SELECT '12 metrics new_customers/revenue/spend/roi computed',
       (SELECT COUNT(*) FROM mart WHERE new_customers IS NULL OR revenue IS NULL
                                     OR spend IS NULL OR roi IS NULL) = 0
       AND (SELECT SUM(new_customers) FROM mart) > 0 AND (SELECT SUM(spend) FROM mart) > 0,
       'new='||(SELECT SUM(new_customers) FROM mart)||', spend='||(SELECT SUM(spend) FROM mart)
UNION ALL
SELECT '13 invariants: counts >= 0, customers <= orders, avg = amount/orders',
       (SELECT COUNT(*) FROM mart
         WHERE orders_count < 0 OR customers_count > orders_count
            OR ABS(avg_order_amount - order_amount / NULLIF(orders_count, 0)) > 0.01
            OR new_customers > customers_count) = 0,
       ''
UNION ALL
SELECT '14 new_customers total = customers with completed orders',
       (SELECT SUM(new_customers) FROM mart)
         = (SELECT COUNT(DISTINCT customer_id) FROM dds.fact_orders WHERE order_status = 'completed'),
       ''
UNION ALL
SELECT '15 roi = (revenue - spend) / spend, spend <= budget',
       (SELECT COUNT(*) FROM mart
         WHERE spend > 0 AND ABS(roi - (revenue - spend) / spend) > 0.001) = 0
       AND NOT EXISTS (SELECT 1 FROM mart GROUP BY campaign_id
                       HAVING SUM(spend) > MAX(campaign_budget) + 0.1),
       ''
ORDER BY check_name;
