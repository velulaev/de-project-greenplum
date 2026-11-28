-- =====================================================================
-- 02_stg_load.sql — генерация данных в STG через INSERT + generate_series
-- Объёмы: 100 клиентов, 4 канала, 10 кампаний, 600 заказов, 2000 позиций.
-- Скрипт идемпотентный: перед вставкой таблицы очищаются.
-- =====================================================================

TRUNCATE stg.order_items, stg.orders, stg.campaigns, stg.channels, stg.customers;

-- Клиенты: 5 регионов, 3 сегмента, регистрация в 2025 году
-- (раньше всех заказов, которые относятся к 2026 году)
INSERT INTO stg.customers (customer_id, customer_name, signup_dt, region, customer_segment)
SELECT g,
       'Customer ' || lpad(g::text, 3, '0'),
       DATE '2025-01-01' + (random() * 364)::int,
       CASE floor(random() * 5)::int
            WHEN 0 THEN 'Moscow'
            WHEN 1 THEN 'Saint Petersburg'
            WHEN 2 THEN 'Kazan'
            WHEN 3 THEN 'Novosibirsk'
            ELSE        'Yekaterinburg'
       END,
       CASE WHEN random() < 0.6 THEN 'retail'
            WHEN random() < 0.7 THEN 'premium'
            ELSE                     'corporate'
       END
FROM generate_series(1, 100) AS g;

-- Рекламные каналы
INSERT INTO stg.channels (channel_id, channel_name, channel_type)
VALUES (1, 'Search Ads',  'paid'),
       (2, 'Social Media','paid'),
       (3, 'Email',       'owned'),
       (4, 'Display Ads', 'paid');

-- Кампании: по 2–3 на канал, длительность 30–120 дней, старт в 2026 году;
-- часть кампаний ещё идёт (end_dt позже даты данных)
INSERT INTO stg.campaigns (campaign_id, campaign_name, channel_id, start_dt, end_dt, budget)
SELECT s.g,
       'Campaign ' || s.g || ' — ' ||
       CASE (s.g - 1) % 4 + 1
            WHEN 1 THEN 'Search'
            WHEN 2 THEN 'Social'
            WHEN 3 THEN 'Email'
            ELSE        'Display'
       END,
       (s.g - 1) % 4 + 1,
       s.start_dt,
       s.start_dt + 30 + floor(random() * 91)::int,
       round((50000 + random() * 250000)::numeric, -3)
FROM (
    SELECT g, DATE '2026-01-05' + ((g - 1) * 30) + floor(random() * 10)::int AS start_dt
    FROM generate_series(1, 10) AS g
) s;

-- Заказы: кампания случайная, дата — внутри периода кампании,
-- но не позже 2026-11-27 (дата среза данных).
-- Статусы: ~80% completed, ~12% cancelled, ~8% returned.
INSERT INTO stg.orders (order_id, order_dt, customer_id, campaign_id, order_amount, order_status)
SELECT o.order_id,
       c.start_dt
         + floor(random() * (1 + GREATEST(LEAST(c.end_dt, DATE '2026-11-27') - c.start_dt, 0)))::int
         + make_interval(hours => (random() * 23)::int, mins => (random() * 59)::int),
       o.customer_id,
       c.campaign_id,
       round((500 + random() * 14500)::numeric, 2),
       CASE WHEN o.r < 0.80 THEN 'completed'
            WHEN o.r < 0.92 THEN 'cancelled'
            ELSE                 'returned'
       END
FROM (
    SELECT g                              AS order_id,
           1 + floor(random() * 100)::int AS customer_id,
           1 + floor(random() * 10)::int  AS campaign_id,
           random()                       AS r
    FROM generate_series(1, 600) AS g
) o
JOIN stg.campaigns c ON c.campaign_id = o.campaign_id;

-- Позиции заказов: 2000 строк, у каждого заказа 3–4 позиции
-- (order_id перебирается по кругу), 50 товаров, случайные цена и количество
INSERT INTO stg.order_items (order_item_id, order_id, product_id, product_name, quantity, price)
SELECT p.g,
       (p.g - 1) % 600 + 1,
       p.product_id,
       CASE (p.product_id - 1) % 5
            WHEN 0 THEN 'Electronics'
            WHEN 1 THEN 'Clothing'
            WHEN 2 THEN 'Home'
            WHEN 3 THEN 'Beauty'
            ELSE        'Sports'
       END || ' item #' || p.product_id,
       1 + floor(random() * 5)::int,
       round((100 + random() * 4900)::numeric, 2)
FROM (
    SELECT g, 1 + floor(random() * 50)::int AS product_id
    FROM generate_series(1, 2000) AS g
) p;
