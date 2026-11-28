-- =====================================================================
-- 05_reports.sql — бизнес-отчёты на витрине cdm.dm_sales_performance
-- =====================================================================

-- 1. Топ кампаний по ROI
--    ROI кампании считается по суммам, а не как среднее дневных ROI.
SELECT campaign_id,
       campaign_name,
       channel_name,
       SUM(orders_count)                                   AS orders_count,
       SUM(revenue)                                        AS revenue,
       SUM(spend)                                          AS spend,
       ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0), 4) AS roi,
       RANK() OVER (ORDER BY (SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0) DESC NULLS LAST)
                                                           AS roi_rank
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name, channel_name
ORDER BY roi_rank
LIMIT 10;

-- 2. Сравнение фактических затрат и бюджета
--    spend — затраты к дате среза, budget_utilization — доля освоенного бюджета.
SELECT campaign_id,
       campaign_name,
       MAX(campaign_budget)                                AS campaign_budget,
       SUM(spend)                                          AS spend_to_date,
       MAX(campaign_budget) - SUM(spend)                   AS budget_remaining,
       ROUND(100 * SUM(spend) / NULLIF(MAX(campaign_budget), 0), 1) AS budget_utilization_pct,
       MIN(report_dt)                                      AS first_sale_dt,
       MAX(report_dt)                                      AS last_sale_dt
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name
ORDER BY budget_utilization_pct DESC;

-- 3. Анализ новых клиентов в кампаниях
--    new_customers_share — доля новых среди покупателей кампании,
--    cac — стоимость привлечения одного нового клиента (spend / new_customers).
SELECT campaign_id,
       campaign_name,
       SUM(new_customers)                                  AS new_customers,
       SUM(customers_count)                                AS customers_by_day,
       ROUND(100.0 * SUM(new_customers) / NULLIF(SUM(customers_count), 0), 1) AS new_customers_share_pct,
       ROUND(SUM(spend) / NULLIF(SUM(new_customers), 0), 2) AS cac
FROM cdm.dm_sales_performance
GROUP BY campaign_id, campaign_name
ORDER BY new_customers DESC;

-- 4. Отчёт по рекламным каналам
SELECT channel_id,
       channel_name,
       COUNT(DISTINCT campaign_id)                         AS campaigns,
       SUM(orders_count)                                   AS orders_count,
       SUM(revenue)                                        AS revenue,
       ROUND(SUM(order_amount) / NULLIF(SUM(orders_count), 0), 2) AS avg_order_amount,
       SUM(new_customers)                                  AS new_customers,
       SUM(spend)                                          AS spend,
       ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0), 4) AS roi
FROM cdm.dm_sales_performance
GROUP BY channel_id, channel_name
ORDER BY revenue DESC;

-- 5. (дополнительно) Динамика по месяцам: выручка, затраты, ROI
SELECT date_trunc('month', report_dt)::date               AS month,
       SUM(orders_count)                                   AS orders_count,
       SUM(revenue)                                        AS revenue,
       SUM(spend)                                          AS spend,
       ROUND((SUM(revenue) - SUM(spend)) / NULLIF(SUM(spend), 0), 4) AS roi
FROM cdm.dm_sales_performance
GROUP BY 1
ORDER BY 1;
