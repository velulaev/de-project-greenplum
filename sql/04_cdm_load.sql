-- =====================================================================
-- 04_cdm_load.sql — наполнение витрины cdm.dm_sales_performance
--
-- Зерно: день (report_dt = дата заказа) × кампания (× канал кампании).
-- В расчёт берутся ТОЛЬКО завершённые заказы: order_status = 'completed'.
--
-- Метрики:
--   orders_count     — число завершённых заказов;
--   customers_count  — число уникальных клиентов;
--   order_amount     — сумма завершённых заказов;
--   avg_order_amount — order_amount / orders_count;
--   new_customers    — клиенты, у которых это первый завершённый заказ
--                      (атрибуция по первому заказу: клиент «новый» для той
--                      кампании и того дня, где он впервые купил);
--   campaign_budget  — бюджет кампании (справочно, одинаков во всех строках кампании);
--   revenue          — выручка = сумма завершённых заказов (= order_amount);
--   spend            — фактические затраты. Бюджет списывается равномерно
--                      по дням кампании; затраты к дате среза =
--                      budget * (прошедшие дни / длительность). Эти затраты
--                      распределяются по дням с продажами пропорционально
--                      выручке дня. Сумма spend по кампании = затратам к дате среза
--                      (≤ бюджета, у идущих кампаний — меньше бюджета);
--   roi              — (revenue - spend) / spend.
-- Дата среза — последняя дата заказа в данных (детерминированно).
-- =====================================================================

TRUNCATE cdm.dm_sales_performance;

INSERT INTO cdm.dm_sales_performance (
    report_dt, campaign_id, campaign_name, channel_id, channel_name,
    orders_count, customers_count, order_amount, avg_order_amount,
    new_customers, campaign_budget, spend, revenue, roi, load_dt
)
WITH completed AS (
    SELECT o.order_id, o.order_date, o.customer_id, o.campaign_id, o.order_amount
    FROM dds.fact_orders o
    WHERE o.order_status = 'completed'
),
first_orders AS (                      -- первый завершённый заказ каждого клиента
    SELECT order_id
    FROM (
        SELECT order_id,
               row_number() OVER (PARTITION BY customer_id ORDER BY order_date, order_id) AS rn
        FROM completed
    ) t
    WHERE rn = 1
),
daily AS (
    SELECT c.order_date                         AS report_dt,
           c.campaign_id,
           COUNT(*)                             AS orders_count,
           COUNT(DISTINCT c.customer_id)        AS customers_count,
           SUM(c.order_amount)                  AS order_amount,
           COUNT(f.order_id)                    AS new_customers
    FROM completed c
    LEFT JOIN first_orders f ON f.order_id = c.order_id
    GROUP BY c.order_date, c.campaign_id
),
as_of AS (
    SELECT MAX(order_date) AS as_of_dt FROM dds.fact_orders
),
campaign_spend AS (                    -- затраты кампании к дате среза
    SELECT ca.campaign_id,
           ca.campaign_name,
           ca.channel_id,
           ca.budget,
           ca.budget
             * LEAST(GREATEST(a.as_of_dt - ca.start_dt + 1, 0), ca.duration_days)
             / ca.duration_days::numeric        AS spend_to_date
    FROM dds.dim_campaigns ca
    CROSS JOIN as_of a
),
allocated AS (
    SELECT d.*,
           cs.campaign_name,
           cs.channel_id,
           cs.budget,
           cs.spend_to_date * d.order_amount
             / NULLIF(SUM(d.order_amount) OVER (PARTITION BY d.campaign_id), 0) AS spend
    FROM daily d
    JOIN campaign_spend cs ON cs.campaign_id = d.campaign_id
)
SELECT a.report_dt,
       a.campaign_id,
       a.campaign_name,
       a.channel_id,
       ch.channel_name,
       a.orders_count,
       a.customers_count,
       ROUND(a.order_amount, 2),
       ROUND(a.order_amount / a.orders_count, 2),
       a.new_customers,
       a.budget,
       ROUND(COALESCE(a.spend, 0), 2),
       ROUND(a.order_amount, 2),
       ROUND(CASE WHEN COALESCE(a.spend, 0) > 0
                  THEN (a.order_amount - a.spend) / a.spend
                  ELSE 0 END, 4),
       now()
FROM allocated a
JOIN dds.dim_channels ch ON ch.channel_id = a.channel_id;
