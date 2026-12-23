#!/usr/bin/env bash
# Builds or updates the database objects from sql/ (run after deploy/setup_database.sh).
#
#   bash tools/deploy.sh            # create tables once, (re)build code, grants, sample data if empty
#   bash tools/deploy.sh --test     # ... and then run sql/10_tests.sql as the application role
#   bash tools/deploy.sh --reset    # DROP all data and rebuild from scratch (asks for confirmation)
#   bash tools/deploy.sh --no-sample
#
# 01 creates the tables only when they do not exist; 02–08 hold no data and are rebuilt every time
# (they must run in this order: dropping util/report removes the objects that depend on them).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/.env"
RESET=0; TEST=0; SAMPLE=1
for arg in "$@"; do
    case "$arg" in
        --reset) RESET=1 ;;
        --test) TEST=1 ;;
        --no-sample) SAMPLE=0 ;;
        -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

[ -f "$ENV_FILE" ] || { echo "No .env: run deploy/setup_database.sh first." >&2; exit 1; }
env_value() { sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1; }
OWNER_URL="$(env_value OWNER_DATABASE_URL)"
APP_URL="$(env_value DATABASE_URL)"
[ -n "$OWNER_URL" ] || { echo "OWNER_DATABASE_URL is missing in .env" >&2; exit 1; }

# psql with the password in PGPASSWORD instead of on the command line (where `ps` would show it).
pg() {    # pg <url> <psql arguments...>
    local url="$1"; shift
    PGPASSWORD="$(sed -n 's|^postgresql://[^:/]*:\([^@]*\)@.*|\1|p' <<<"$url")" PGAPPNAME=postoffice-deploy \
        psql "$(sed 's|^\(postgresql://[^:/]*\):[^@]*@|\1@|' <<<"$url")" -X -q -v ON_ERROR_STOP=1 "$@"
}
run() {   # run <url> <file>
    echo "==> $(basename "$2")"
    pg "$1" -f "$2"
}

if [ "$RESET" = 1 ]; then
    read -r -p "This DELETES ALL DATA in the postoffice database. Type RESET to continue: " answer
    [ "$answer" = "RESET" ] || { echo "Cancelled."; exit 1; }
    pg "$OWNER_URL" -c 'SET client_min_messages = warning; DROP SCHEMA IF EXISTS api, rules, report, util, audit, core CASCADE;'
fi

for f in 01_schema 02_util 03_report 04_rules 05_api_operations 06_api_reports 07_api_catalog 08_security; do
    run "$OWNER_URL" "$ROOT/sql/$f.sql"
done
if [ "$SAMPLE" = 1 ]; then run "$OWNER_URL" "$ROOT/sql/09_sample_data.sql"; fi

if [ "$TEST" = 1 ]; then
    [ -n "$APP_URL" ] || { echo "DATABASE_URL is missing in .env" >&2; exit 1; }
    run "$APP_URL" "$ROOT/sql/10_tests.sql"
fi
echo "Database is up to date."
