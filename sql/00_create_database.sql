-- PostOfficeDB on PostgreSQL — 00: roles and database.
-- Run ONCE as the PostgreSQL superuser. deploy/setup_database.sh does it for you: it generates the
-- passwords, passes them in environment variables (not on the command line, where `ps` would show
-- them), feeds this file on stdin (the postgres user cannot read files under /root) and writes .env:
--
--   export POSTOFFICE_OWNER_PASSWORD=... POSTOFFICE_APP_PASSWORD=...
--   sudo --preserve-env=POSTOFFICE_OWNER_PASSWORD,POSTOFFICE_APP_PASSWORD -u postgres psql -X < sql/00_create_database.sql
--
-- psql variables -v owner_password=... -v app_password=... work too.
-- Safe to run again: existing roles get the new password, an existing database is kept.
--
-- Roles (least privilege):
--   postoffice_owner   owns every schema and object; used only to deploy the sql/ scripts.
--   postoffice_app     the web application's login: DML on tables, EXECUTE on api, no DDL.
--   postoffice_report  NOLOGIN group with read-only access to the report schema (for analysts).
\set ON_ERROR_STOP on
\if :{?owner_password}
\else
\getenv owner_password POSTOFFICE_OWNER_PASSWORD
\endif
\if :{?app_password}
\else
\getenv app_password POSTOFFICE_APP_PASSWORD
\endif
\if :{?owner_password}
\else
\warn 'Set POSTOFFICE_OWNER_PASSWORD (or -v owner_password=...).'
\quit
\endif
\if :{?app_password}
\else
\warn 'Set POSTOFFICE_APP_PASSWORD (or -v app_password=...).'
\quit
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postoffice_owner') AS create_owner \gset
\if :create_owner
CREATE ROLE postoffice_owner LOGIN PASSWORD :'owner_password';
\else
ALTER ROLE postoffice_owner LOGIN PASSWORD :'owner_password';
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postoffice_app') AS create_app \gset
\if :create_app
CREATE ROLE postoffice_app LOGIN PASSWORD :'app_password';
\else
ALTER ROLE postoffice_app LOGIN PASSWORD :'app_password';
\endif

SELECT NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postoffice_report') AS create_report \gset
\if :create_report
CREATE ROLE postoffice_report NOLOGIN;
\endif

-- ICU collation 'fa-IR' sorts Persian names correctly (ی/ي, ک/ك, ZWNJ) in ORDER BY.
SELECT NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'postoffice') AS create_db \gset
\if :create_db
CREATE DATABASE postoffice
    OWNER postoffice_owner
    ENCODING 'UTF8'
    TEMPLATE template0
    LOCALE_PROVIDER icu
    ICU_LOCALE 'fa-IR'
    LOCALE 'C.UTF-8';
\endif

-- Session defaults for everyone who connects to this database.
ALTER DATABASE postoffice SET timezone TO 'Asia/Tehran';
ALTER DATABASE postoffice SET lc_messages TO 'C';          -- English server messages: the app translates them
ALTER DATABASE postoffice SET search_path TO core, public;
ALTER ROLE postoffice_app IN DATABASE postoffice SET statement_timeout TO '30s';

\connect postoffice
-- Trusted extensions; created here by the superuser so later scripts never need superuser rights.
CREATE EXTENSION IF NOT EXISTS btree_gist;     -- EXCLUDE constraint on (office, box, date range)
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON DATABASE postoffice FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE postoffice TO postoffice_app, postoffice_report;
GRANT CONNECT, CREATE, TEMPORARY ON DATABASE postoffice TO postoffice_owner;

\echo 'Roles and database postoffice are ready. Next: tools/deploy.sh'
