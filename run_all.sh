#!/usr/bin/env bash
# Полный прогон проекта с чистого состояния.
# Переменные подключения можно переопределить: PGHOST, PGPORT, PGUSER, PGPASSWORD.
# Пример для контейнера: docker run --name greenplum-container -p 5432:5432 -d andruche/greenplum:7
set -euo pipefail

export PGHOST="${PGHOST:-localhost}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-gpadmin}"
DB=sales_marketing
DIR="$(cd "$(dirname "$0")" && pwd)/sql"

psql -d postgres -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${DB};"
psql -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${DB};"

for f in 01_ddl 02_stg_load 03_dds_load 04_cdm_load 06_optimization 05_reports 07_checks; do
    echo "=== ${f}.sql"
    psql -d "${DB}" -v ON_ERROR_STOP=1 -f "${DIR}/${f}.sql"
done
