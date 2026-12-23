-- PostOfficeDB on PostgreSQL — 08: privileges (least privilege). Run after every deploy:
-- 02–06 drop and recreate the util, report, rules and api schemas, and their grants go with them.
--
--   postoffice_app     the web application: reads and writes the core tables (the triggers enforce
--                      the business rules), runs the api routines, reads reports and the audit log.
--                      It can neither change the structure nor write or delete audit rows.
--   postoffice_report  read-only: core tables, report views and the util functions they call.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;

-- Nothing for PUBLIC: functions are executable by PUBLIC by default, so take that away first.
REVOKE ALL ON SCHEMA core, audit, util, report, rules, api FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS  IN SCHEMA util, report, rules, api FROM PUBLIC;
REVOKE EXECUTE ON ALL PROCEDURES IN SCHEMA api FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postoffice_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

/* --------------------------------------------------------------------- application role */
GRANT USAGE ON SCHEMA core, audit, util, report, api TO postoffice_app;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA core TO postoffice_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA core TO postoffice_app;   -- util.next_code uses nextval
GRANT SELECT ON ALL TABLES IN SCHEMA report TO postoffice_app;            -- views and the materialized view
GRANT INSERT, UPDATE, DELETE ON report.individual_customer_entry TO postoffice_app;   -- INSTEAD OF triggers
GRANT SELECT ON audit.change_log TO postoffice_app;                       -- rows are written by a SECURITY DEFINER trigger

GRANT EXECUTE ON ALL FUNCTIONS  IN SCHEMA util, api TO postoffice_app;
GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA api TO postoffice_app;
-- Trigger functions run with the privileges of the user whose statement fired them, and a call
-- made inside a trigger body is checked like any other call. The rental triggers call this helper,
-- so the app needs it; the trigger functions themselves stay non-executable.
GRANT USAGE ON SCHEMA rules TO postoffice_app;
GRANT EXECUTE ON FUNCTION rules.sync_box_status(integer, integer) TO postoffice_app;

/* --------------------------------------------------------------------- read-only report role */
GRANT USAGE ON SCHEMA core, util, report TO postoffice_report;
GRANT SELECT ON ALL TABLES IN SCHEMA core, report TO postoffice_report;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA util TO postoffice_report;

-- Tables created later in core (01 only runs once, but a future migration may add one).
ALTER DEFAULT PRIVILEGES FOR ROLE postoffice_owner IN SCHEMA core
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO postoffice_app;
ALTER DEFAULT PRIVILEGES FOR ROLE postoffice_owner IN SCHEMA core
    GRANT USAGE, SELECT ON SEQUENCES TO postoffice_app;
ALTER DEFAULT PRIVILEGES FOR ROLE postoffice_owner IN SCHEMA core
    GRANT SELECT ON TABLES TO postoffice_report;

COMMIT;
\echo '08_security.sql applied.'
