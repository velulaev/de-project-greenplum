# Хранилище в Greenplum: аналитика продаж и маркетинговых кампаний

Итоговый проект модуля «Основы MPP: СУБД Greenplum». Путь данных: **STG → DDS → CDM**, витрина `cdm.dm_sales_performance`.

## Структура

| Файл | Что делает |
|---|---|
| `sql/01_ddl.sql` | Схемы `stg`, `dds`, `cdm` и все таблицы: `DISTRIBUTED BY / REPLICATED`, AO-колоночное хранение, RANGE-партиции по месяцу |
| `sql/02_stg_load.sql` | Генерация данных в STG через `INSERT … generate_series`, `random()`, `CASE` (100 клиентов, 4 канала, 10 кампаний, 600 заказов, 2000 позиций) |
| `sql/03_dds_load.sql` | Измерения и факты DDS через `INSERT … SELECT` |
| `sql/04_cdm_load.sql` | Наполнение витрины `cdm.dm_sales_performance` (только `completed`) |
| `sql/05_reports.sql` | Отчёты: топ кампаний по ROI, затраты против бюджета, новые клиенты, каналы, помесячная динамика |
| `sql/06_optimization.sql` | `ANALYZE`, предагрегат `cdm.agg_campaign_month` (CTAS), представления ROI и новых клиентов, `EXPLAIN / EXPLAIN ANALYZE`, проверка перекоса |
| `sql/07_checks.sql` | Самопроверка требований автопроверки (15 проверок, все должны быть `passed = true`) |
| `report.md` | Отчёт: архитектура, выбор распределения и партиций, логика метрик, выводы по оптимизации |
| `run_all.sh` | Полный прогон с чистой базы |

## Запуск

```bash
docker run --name greenplum-container -p 5432:5432 -d andruche/greenplum:7
./run_all.sh            # или по шагам: psql -d sales_marketing -f sql/01_ddl.sql и т. д.
```

Вручную:

```sql
CREATE DATABASE sales_marketing;
\c sales_marketing
\i sql/01_ddl.sql
\i sql/02_stg_load.sql
\i sql/03_dds_load.sql
\i sql/04_cdm_load.sql
\i sql/06_optimization.sql
\i sql/05_reports.sql
\i sql/07_checks.sql
```
