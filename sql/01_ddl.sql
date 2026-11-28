-- =====================================================================
-- 01_ddl.sql — схемы и таблицы слоёв stg, dds, cdm (Greenplum 7)
-- Запуск: psql -d sales_marketing -f sql/01_ddl.sql
-- База создаётся заранее: CREATE DATABASE sales_marketing; (см. run_all.sh)
-- Скрипт пересоздаёт объекты, поэтому проект воспроизводится с чистого листа.
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS dds;
CREATE SCHEMA IF NOT EXISTS cdm;

DROP VIEW  IF EXISTS cdm.v_campaign_roi;
DROP VIEW  IF EXISTS cdm.v_campaign_new_customers;
DROP TABLE IF EXISTS cdm.agg_campaign_month;
DROP TABLE IF EXISTS cdm.dm_sales_performance;
DROP TABLE IF EXISTS dds.fact_order_items;
DROP TABLE IF EXISTS dds.fact_orders;
DROP TABLE IF EXISTS dds.dim_campaigns;
DROP TABLE IF EXISTS dds.dim_channels;
DROP TABLE IF EXISTS dds.dim_customers;
DROP TABLE IF EXISTS stg.order_items;
DROP TABLE IF EXISTS stg.orders;
DROP TABLE IF EXISTS stg.campaigns;
DROP TABLE IF EXISTS stg.channels;
DROP TABLE IF EXISTS stg.customers;

-- ---------------------------------------------------------------------
-- STG: сырые данные «как в источнике»
-- Маленькие справочники — DISTRIBUTED REPLICATED: копия на каждом сегменте,
-- поэтому соединения с ними не требуют перемещения данных (Motion).
-- orders и order_items распределены по order_id: их соединение локально
-- на каждом сегменте (co-located join).
-- ---------------------------------------------------------------------

CREATE TABLE stg.customers (
    customer_id      int          NOT NULL,
    customer_name    varchar(100) NOT NULL,
    signup_dt        date         NOT NULL,
    region           varchar(50)  NOT NULL,
    customer_segment varchar(20)  NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE stg.channels (
    channel_id   int         NOT NULL,
    channel_name varchar(50) NOT NULL,
    channel_type varchar(20) NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE stg.campaigns (
    campaign_id   int           NOT NULL,
    campaign_name varchar(100)  NOT NULL,
    channel_id    int           NOT NULL,
    start_dt      date          NOT NULL,
    end_dt        date          NOT NULL,
    budget        numeric(14,2) NOT NULL
) DISTRIBUTED REPLICATED;

CREATE TABLE stg.orders (
    order_id     bigint        NOT NULL,
    order_dt     timestamp     NOT NULL,
    customer_id  int           NOT NULL,
    campaign_id  int,
    order_amount numeric(14,2) NOT NULL,
    order_status varchar(20)   NOT NULL
) DISTRIBUTED BY (order_id);

CREATE TABLE stg.order_items (
    order_item_id bigint        NOT NULL,
    order_id      bigint        NOT NULL,
    product_id    int           NOT NULL,
    product_name  varchar(100)  NOT NULL,
    quantity      int           NOT NULL,
    price         numeric(12,2) NOT NULL
) DISTRIBUTED BY (order_id);

-- ---------------------------------------------------------------------
-- DDS: измерения и факты
-- Измерения — heap + REPLICATED (малый объём, частые соединения, возможны UPDATE).
-- Факты — append-optimized колоночные таблицы со сжатием: аналитические
-- запросы читают несколько колонок из многих строк. Распределение по order_id
-- (высокая кардинальность → равномерно по сегментам; совпадает у обоих фактов).
-- Партиционирование по месяцу даты заказа: запросы за период читают только
-- нужные партиции (partition pruning), старые месяцы легко удалять.
-- ---------------------------------------------------------------------

CREATE TABLE dds.dim_customers (
    customer_key     int          NOT NULL,   -- суррогатный ключ измерения
    customer_id      int          NOT NULL,   -- бизнес-ключ
    customer_name    varchar(100) NOT NULL,
    signup_dt        date         NOT NULL,
    region           varchar(50)  NOT NULL,
    customer_segment varchar(20)  NOT NULL,
    load_dt          timestamp    NOT NULL DEFAULT now(),
    load_src         varchar(50)  NOT NULL DEFAULT 'stg.customers'
) DISTRIBUTED REPLICATED;

CREATE TABLE dds.dim_channels (
    channel_key  int         NOT NULL,
    channel_id   int         NOT NULL,
    channel_name varchar(50) NOT NULL,
    channel_type varchar(20) NOT NULL,
    load_dt      timestamp   NOT NULL DEFAULT now(),
    load_src     varchar(50) NOT NULL DEFAULT 'stg.channels'
) DISTRIBUTED REPLICATED;

CREATE TABLE dds.dim_campaigns (
    campaign_key  int           NOT NULL,
    campaign_id   int           NOT NULL,
    campaign_name varchar(100)  NOT NULL,
    channel_key   int,
    channel_id    int           NOT NULL,
    start_dt      date          NOT NULL,
    end_dt        date          NOT NULL,
    duration_days int           NOT NULL,
    budget        numeric(14,2) NOT NULL,
    load_dt       timestamp     NOT NULL DEFAULT now(),
    load_src      varchar(50)   NOT NULL DEFAULT 'stg.campaigns'
) DISTRIBUTED REPLICATED;

CREATE TABLE dds.fact_orders (
    order_id     bigint        NOT NULL,
    order_dt     timestamp     NOT NULL,
    order_date   date          NOT NULL,   -- ключ партиционирования
    customer_key int,
    campaign_key int,
    channel_key  int,
    customer_id  int           NOT NULL,
    campaign_id  int,
    order_amount numeric(14,2) NOT NULL,
    order_status varchar(20)   NOT NULL,
    load_dt      timestamp     NOT NULL DEFAULT now(),
    load_src     varchar(50)   NOT NULL DEFAULT 'stg.orders'
)
WITH (appendoptimized = true, orientation = column, compresstype = zlib, compresslevel = 5)
DISTRIBUTED BY (order_id)
PARTITION BY RANGE (order_date)
(
    START (DATE '2026-01-01') INCLUSIVE
    END   (DATE '2027-01-01') EXCLUSIVE
    EVERY (INTERVAL '1 month'),
    DEFAULT PARTITION other_dates
);

CREATE TABLE dds.fact_order_items (
    order_item_id bigint        NOT NULL,
    order_id      bigint        NOT NULL,
    order_date    date          NOT NULL,  -- денормализовано из заказа для партиционирования
    product_id    int           NOT NULL,
    product_name  varchar(100)  NOT NULL,
    quantity      int           NOT NULL,
    price         numeric(12,2) NOT NULL,
    item_amount   numeric(14,2) NOT NULL,  -- quantity * price
    load_dt       timestamp     NOT NULL DEFAULT now(),
    load_src      varchar(50)   NOT NULL DEFAULT 'stg.order_items'
)
WITH (appendoptimized = true, orientation = column, compresstype = zlib, compresslevel = 5)
DISTRIBUTED BY (order_id)
PARTITION BY RANGE (order_date)
(
    START (DATE '2026-01-01') INCLUSIVE
    END   (DATE '2027-01-01') EXCLUSIVE
    EVERY (INTERVAL '1 month'),
    DEFAULT PARTITION other_dates
);

-- ---------------------------------------------------------------------
-- CDM: витрина эффективности продаж по дням и кампаниям
-- Объём небольшой (дни × кампании). Распределение по campaign_id:
-- отчёты группируют по кампании, и агрегация выполняется локально
-- на сегменте без перераспределения.
-- ---------------------------------------------------------------------

CREATE TABLE cdm.dm_sales_performance (
    report_dt        date          NOT NULL,
    campaign_id      int           NOT NULL,
    campaign_name    varchar(100)  NOT NULL,
    channel_id       int           NOT NULL,
    channel_name     varchar(50)   NOT NULL,
    orders_count     int           NOT NULL,
    customers_count  int           NOT NULL,
    order_amount     numeric(14,2) NOT NULL,
    avg_order_amount numeric(14,2) NOT NULL,
    new_customers    int           NOT NULL,
    campaign_budget  numeric(14,2) NOT NULL,
    spend            numeric(14,2) NOT NULL,
    revenue          numeric(14,2) NOT NULL,
    roi              numeric(10,4) NOT NULL,
    load_dt          timestamp     NOT NULL DEFAULT now()
) DISTRIBUTED BY (campaign_id);
