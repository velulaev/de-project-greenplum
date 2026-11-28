-- =====================================================================
-- 06_optimization.sql — статистика, предагрегация, представления, планы
-- =====================================================================

-- 1. Статистика для оптимизатора (GPORCA) после загрузки
ANALYZE stg.customers;
ANALYZE stg.channels;
ANALYZE stg.campaigns;
ANALYZE stg.orders;
ANALYZE stg.order_items;
ANALYZE dds.dim_customers;
ANALYZE dds.dim_channels;
ANALYZE dds.dim_campaigns;
ANALYZE dds.fact_orders;        -- для партиционированных таблиц собирается и статистика корня
ANALYZE dds.fact_order_items;
ANALYZE cdm.dm_sales_performance;

-- 2. Предагрегация на уровне campaign_id × месяц (CTAS).
--    Для дашбордов с помесячной динамикой: читают десятки строк вместо витрины по дням.
DROP TABLE IF EXISTS cdm.agg_campaign_month;
CREATE TABLE cdm.agg_campaign_month AS
SELECT campaign_id,
       date_trunc('month', report_dt)::date AS report_month,
       MAX(campaign_name)                   AS campaign_name,
       MAX(channel_name)                    AS channel_name,
       SUM(orders_count)                    AS orders_count,
       SUM(new_customers)                   AS new_customers,
       SUM(revenue)                         AS revenue,
       SUM(spend)                           AS spend,
       ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0), 4) AS roi
FROM cdm.dm_sales_performance
GROUP BY campaign_id, date_trunc('month', report_dt)::date
DISTRIBUTED BY (campaign_id);
ANALYZE cdm.agg_campaign_month;

-- 3. Представления для метрик ROI и новых клиентов
CREATE OR REPLACE VIEW cdm.v_campaign_roi AS
SELECT campaign_id, campaign_name, channel_name,
       SUM(revenue) AS revenue,
       SUM(spend)   AS spend,
       ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0), 4) AS roi
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name, channel_name;

CREATE OR REPLACE VIEW cdm.v_campaign_new_customers AS
SELECT campaign_id, campaign_name,
       SUM(new_customers) AS new_customers,
       ROUND(SUM(spend) / NULLIF(SUM(new_customers), 0), 2) AS cac
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name;

-- 4. Планы выполнения (результаты разобраны в report.md)

-- 4.1. Соединение фактов по ключу распределения: ожидаем отсутствие
--      Redistribute/Broadcast Motion между fact_orders и fact_order_items
EXPLAIN
SELECT o.order_id, o.order_amount, SUM(i.item_amount) AS items_amount
FROM dds.fact_orders o
JOIN dds.fact_order_items i ON i.order_id = o.order_id
WHERE o.order_status = 'completed'
GROUP BY o.order_id, o.order_amount;

-- 4.2. Фильтр по дате на партиционированном факте: ожидаем сканирование
--      только партиции за март (partition pruning)
EXPLAIN ANALYZE
SELECT campaign_id, COUNT(*), SUM(order_amount)
FROM dds.fact_orders
WHERE order_date >= DATE '2026-03-01' AND order_date < DATE '2026-04-01'
  AND order_status = 'completed'
GROUP BY campaign_id;

-- 4.3. Соединение факта с REPLICATED-измерением: соединение локально на сегментах
EXPLAIN
SELECT ca.campaign_name, SUM(o.order_amount)
FROM dds.fact_orders o
JOIN dds.dim_campaigns ca ON ca.campaign_key = o.campaign_key
WHERE o.order_status = 'completed'
GROUP BY ca.campaign_name;

-- 4.4. Отчёт по ROI на витрине: группировка по ключу распределения campaign_id
--      выполняется на сегментах без перераспределения
EXPLAIN ANALYZE
SELECT campaign_id, SUM(revenue), SUM(spend)
FROM cdm.dm_sales_performance
GROUP BY campaign_id;

-- 4.5. Тот же отчёт на предагрегате — для сравнения числа строк
EXPLAIN ANALYZE
SELECT campaign_id, SUM(revenue), SUM(spend)
FROM cdm.agg_campaign_month
GROUP BY campaign_id;

-- 5. Перекос распределения: число строк на сегментах должно быть близким
SELECT gp_segment_id, COUNT(*) AS rows_on_segment
FROM dds.fact_orders
GROUP BY gp_segment_id
ORDER BY gp_segment_id;

-- 6. Политика хранения (пример, не выполняется автоматически):
--    устаревшие месяцы удаляются целой партицией, без DELETE по строкам.
-- ALTER TABLE dds.fact_orders      DROP PARTITION FOR (DATE '2026-01-01');
-- ALTER TABLE dds.fact_order_items DROP PARTITION FOR (DATE '2026-01-01');
