#!/usr/bin/env bash
# One-time setup of the PostgreSQL roles and database, and of the .env file.
# Run on the server as root (or with sudo) from anywhere:
#     bash deploy/setup_database.sh
# What it does:
#   1. generates two random database passwords and a Flask secret key (only if .env does not exist yet;
#      otherwise it reuses the passwords from .env, so running it again is harmless);
#   2. runs sql/00_create_database.sql as the postgres superuser (passwords via the environment, SQL via stdin);
#   3. writes .env (mode 600) with DATABASE_URL, OWNER_DATABASE_URL and SECRET_KEY.
# Nothing is installed. Requires: PostgreSQL server running locally, psql, openssl.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/.env"
DB_HOST="${DB_HOST:-127.0.0.1}"
DB_PORT="${DB_PORT:-5432}"

command -v psql >/dev/null || { echo "psql not found: install the postgresql package first." >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl not found." >&2; exit 1; }

# Reads KEY from .env without executing the file.
env_value() { [ -f "$ENV_FILE" ] && sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1 || true; }
# Password part of postgresql://user:password@host:port/db (hex passwords need no URL escaping).
url_password() { sed -n 's|^postgresql://[^:]*:\([^@]*\)@.*|\1|p' <<<"$1"; }

if [ -f "$ENV_FILE" ]; then
    echo "Reusing the passwords in $ENV_FILE"
    OWNER_PW="$(url_password "$(env_value OWNER_DATABASE_URL)")"
    APP_PW="$(url_password "$(env_value DATABASE_URL)")"
    SECRET="$(env_value SECRET_KEY)"
fi
OWNER_PW="${OWNER_PW:-$(openssl rand -hex 24)}"
APP_PW="${APP_PW:-$(openssl rand -hex 24)}"
SECRET="${SECRET:-$(openssl rand -hex 32)}"

export POSTOFFICE_OWNER_PASSWORD="$OWNER_PW" POSTOFFICE_APP_PASSWORD="$APP_PW"
echo "Creating roles and the database (as the postgres superuser)..."
sudo --preserve-env=POSTOFFICE_OWNER_PASSWORD,POSTOFFICE_APP_PASSWORD -u postgres \
    psql -X -q -v ON_ERROR_STOP=1 -p "$DB_PORT" < "$ROOT/sql/00_create_database.sql"
unset POSTOFFICE_OWNER_PASSWORD POSTOFFICE_APP_PASSWORD

umask 077
cat > "$ENV_FILE" <<EOF
# Created by deploy/setup_database.sh — keep this file private (mode 600), never commit it.
DATABASE_URL=postgresql://postoffice_app:${APP_PW}@${DB_HOST}:${DB_PORT}/postoffice
OWNER_DATABASE_URL=postgresql://postoffice_owner:${OWNER_PW}@${DB_HOST}:${DB_PORT}/postoffice
SECRET_KEY=${SECRET}
# Optional: APP_TITLE=سامانه صندوق پستی
EOF
chmod 600 "$ENV_FILE"
echo "Wrote $ENV_FILE. Next: bash tools/deploy.sh"
