-- =====================================================================
-- 03_dds_load.sql — наполнение DDS из STG через INSERT ... SELECT
-- Полная перезагрузка (TRUNCATE + INSERT): скрипт идемпотентный.
-- Суррогатные ключи измерений — row_number() по бизнес-ключу.
-- Факты соединяются с измерениями через LEFT JOIN, чтобы строки
-- не терялись даже при отсутствии записи в справочнике.
-- =====================================================================

TRUNCATE dds.fact_order_items, dds.fact_orders,
         dds.dim_campaigns, dds.dim_channels, dds.dim_customers;

-- Измерения ------------------------------------------------------------

INSERT INTO dds.dim_customers
    (customer_key, customer_id, customer_name, signup_dt, region, customer_segment, load_dt, load_src)
SELECT row_number() OVER (ORDER BY customer_id),
       customer_id, customer_name, signup_dt, region, customer_segment,
       now(), 'stg.customers'
FROM (SELECT DISTINCT customer_id, customer_name, signup_dt, region, customer_segment
      FROM stg.customers) s;

INSERT INTO dds.dim_channels
    (channel_key, channel_id, channel_name, channel_type, load_dt, load_src)
SELECT row_number() OVER (ORDER BY channel_id),
       channel_id, channel_name, channel_type,
       now(), 'stg.channels'
FROM (SELECT DISTINCT channel_id, channel_name, channel_type FROM stg.channels) s;

INSERT INTO dds.dim_campaigns
    (campaign_key, campaign_id, campaign_name, channel_key, channel_id,
     start_dt, end_dt, duration_days, budget, load_dt, load_src)
SELECT row_number() OVER (ORDER BY s.campaign_id),
       s.campaign_id, s.campaign_name, ch.channel_key, s.channel_id,
       s.start_dt, s.end_dt, s.end_dt - s.start_dt + 1, s.budget,
       now(), 'stg.campaigns'
FROM (SELECT DISTINCT campaign_id, campaign_name, channel_id, start_dt, end_dt, budget
      FROM stg.campaigns) s
LEFT JOIN dds.dim_channels ch ON ch.channel_id = s.channel_id;

-- Факты ----------------------------------------------------------------

INSERT INTO dds.fact_orders
    (order_id, order_dt, order_date, customer_key, campaign_key, channel_key,
     customer_id, campaign_id, order_amount, order_status, load_dt, load_src)
SELECT o.order_id,
       o.order_dt,
       o.order_dt::date,
       cu.customer_key,
       ca.campaign_key,
       ca.channel_key,
       o.customer_id,
       o.campaign_id,
       o.order_amount,
       lower(o.order_status),
       now(),
       'stg.orders'
FROM stg.orders o
LEFT JOIN dds.dim_customers cu ON cu.customer_id = o.customer_id
LEFT JOIN dds.dim_campaigns ca ON ca.campaign_id = o.campaign_id;

-- order_items и fact_orders распределены по order_id: соединение без Motion
INSERT INTO dds.fact_order_items
    (order_item_id, order_id, order_date, product_id, product_name,
     quantity, price, item_amount, load_dt, load_src)
SELECT i.order_item_id,
       i.order_id,
       o.order_dt::date,
       i.product_id,
       i.product_name,
       i.quantity,
       i.price,
       i.quantity * i.price,
       now(),
       'stg.order_items'
FROM stg.order_items i
JOIN stg.orders o ON o.order_id = i.order_id;
