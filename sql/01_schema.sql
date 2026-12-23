-- PostOfficeDB on PostgreSQL 15+ — 01: schemas, enum types, domains, tables, constraints,
-- indexes and sequences. Normalised model (BCNF) of the post office / PO box system.
--
-- Run as postoffice_owner (tools/deploy.sh does it). Creates the tables only once: when they
-- already exist the file is skipped, so data is never touched. tools/deploy.sh --reset drops
-- and rebuilds everything (only for a demo database).
--
-- Design choices that differ from the SQL Server version:
--   * fixed value lists are ENUM types (the UI reads their labels from pg_enum);
--   * patterned values are DOMAINs with CHECK constraints (they replace alias types + RULEs);
--   * customer subtypes are kept disjoint declaratively with a composite foreign key;
--   * overlapping contracts of one box are impossible thanks to an EXCLUDE constraint (GiST);
--   * a tracking event has one timestamp column instead of separate date and time;
--   * the package volume is a stored generated column;
--   * every CHECK / UNIQUE / EXCLUDE constraint has a Persian COMMENT that the UI shows as the error.
\set ON_ERROR_STOP on
SELECT to_regclass('core.parcel') IS NOT NULL AS already_built \gset
\if :already_built
\echo '01_schema.sql: tables already exist, skipped (tools/deploy.sh --reset rebuilds a demo database).'
\else
BEGIN;
SET client_min_messages = warning;

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE SCHEMA IF NOT EXISTS core;     -- base tables, types, sequences
CREATE SCHEMA IF NOT EXISTS audit;    -- change log written by triggers
COMMENT ON SCHEMA core  IS 'جداول پایه سامانه اداره پست';
COMMENT ON SCHEMA audit IS 'گزارش تغییرات (ممیزی)';

/* ===================================================================== 1. ENUM types */
CREATE TYPE core.office_type        AS ENUM ('مرکزی', 'شعبه', 'باجه');
CREATE TYPE core.gender             AS ENUM ('مرد', 'زن');
CREATE TYPE core.contract_type      AS ENUM ('رسمی', 'پیمانی', 'قراردادی');
CREATE TYPE core.work_shift         AS ENUM ('صبح', 'عصر', 'شب');
CREATE TYPE core.vehicle_type       AS ENUM ('موتورسیکلت', 'خودرو', 'وانت', 'کامیون');
CREATE TYPE core.vehicle_status     AS ENUM ('فعال', 'در تعمیر', 'از رده خارج');
CREATE TYPE core.customer_type      AS ENUM ('حقیقی', 'حقوقی');
CREATE TYPE core.box_size           AS ENUM ('کوچک', 'متوسط', 'بزرگ');
CREATE TYPE core.box_status         AS ENUM ('آزاد', 'اجاره‌شده', 'خراب');
CREATE TYPE core.key_type           AS ENUM ('اصلی', 'یدک');
CREATE TYPE core.key_status         AS ENUM ('نزد مشتری', 'نزد اداره', 'مفقود');
CREATE TYPE core.contract_status    AS ENUM ('فعال', 'پایان‌یافته', 'لغوشده');
CREATE TYPE core.pay_method         AS ENUM ('نقدی', 'کارت', 'اینترنتی');
CREATE TYPE core.pay_status         AS ENUM ('موفق', 'ناموفق', 'در انتظار');
CREATE TYPE core.parcel_priority    AS ENUM ('عادی', 'فوری');
-- The order of the labels is the order of the workflow (used by util.is_valid_parcel_transition).
CREATE TYPE core.parcel_status      AS ENUM ('ثبت‌شده', 'در حال ارسال', 'تحویل‌شده', 'برگشتی');
CREATE TYPE core.service_type       AS ENUM ('عادی', 'سفارشی', 'پیشتاز', 'ویژه');
CREATE TYPE core.delivery_result    AS ENUM ('موفق', 'ناموفق');
CREATE TYPE core.letter_type        AS ENUM ('عادی', 'سفارشی');
CREATE TYPE core.complaint_status   AS ENUM ('باز', 'در حال بررسی', 'بسته');
CREATE TYPE core.complaint_priority AS ENUM ('عادی', 'مهم', 'فوری');
CREATE TYPE core.channel            AS ENUM ('حضوری', 'تلفنی', 'اینترنتی');
CREATE TYPE core.parcel_kind        AS ENUM ('نامه', 'بسته');
CREATE TYPE core.employee_role      AS ENUM ('مدیر', 'متصدی', 'نامه‌رسان', 'سایر');

/* ===================================================================== 2. DOMAINS */
CREATE DOMAIN core.postal_code   AS char(10)      CONSTRAINT ck_dom_postal_code   CHECK (VALUE ~ '^[0-9]{10}$');
CREATE DOMAIN core.national_id   AS char(10)      CONSTRAINT ck_dom_national_id   CHECK (VALUE ~ '^[0-9]{10}$');
CREATE DOMAIN core.phone         AS varchar(15)   CONSTRAINT ck_dom_phone         CHECK (VALUE ~ '^[0-9+]{8,15}$');
CREATE DOMAIN core.email         AS varchar(100)  CONSTRAINT ck_dom_email         CHECK (VALUE ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$');
CREATE DOMAIN core.money_rial    AS numeric(15,0) CONSTRAINT ck_dom_money_rial    CHECK (VALUE >= 0);
CREATE DOMAIN core.weight_kg     AS numeric(8,3)  CONSTRAINT ck_dom_weight_kg     CHECK (VALUE > 0);
CREATE DOMAIN core.percent       AS numeric(5,2)  CONSTRAINT ck_dom_percent       CHECK (VALUE BETWEEN 0 AND 100);
CREATE DOMAIN core.tracking_code AS varchar(24)   CONSTRAINT ck_dom_tracking_code CHECK (VALUE ~ '^[A-Z0-9]{6,24}$');

COMMENT ON CONSTRAINT ck_dom_postal_code   ON DOMAIN core.postal_code   IS 'کد پستی باید دقیقاً ۱۰ رقم باشد.';
COMMENT ON CONSTRAINT ck_dom_national_id   ON DOMAIN core.national_id   IS 'کد ملی باید دقیقاً ۱۰ رقم باشد.';
COMMENT ON CONSTRAINT ck_dom_phone         ON DOMAIN core.phone         IS 'شماره تلفن باید ۸ تا ۱۵ کاراکتر و فقط رقم یا + باشد.';
COMMENT ON CONSTRAINT ck_dom_email         ON DOMAIN core.email         IS 'قالب ایمیل درست نیست (مثال: name@example.com).';
COMMENT ON CONSTRAINT ck_dom_money_rial    ON DOMAIN core.money_rial    IS 'مبلغ ریالی نمی‌تواند منفی باشد.';
COMMENT ON CONSTRAINT ck_dom_weight_kg     ON DOMAIN core.weight_kg     IS 'وزن باید بیشتر از صفر باشد.';
COMMENT ON CONSTRAINT ck_dom_percent       ON DOMAIN core.percent       IS 'درصد باید بین ۰ و ۱۰۰ باشد.';
COMMENT ON CONSTRAINT ck_dom_tracking_code ON DOMAIN core.tracking_code IS 'کد رهگیری باید ۶ تا ۲۴ حرف بزرگ لاتین یا رقم باشد.';

/* ===================================================================== 3. Region, address, post office */
CREATE TABLE core.province (
    province_name varchar(50) NOT NULL,
    area_code     varchar(4)  NOT NULL,
    CONSTRAINT pk_province           PRIMARY KEY (province_name),
    CONSTRAINT uq_province_area_code UNIQUE (area_code),
    CONSTRAINT ck_province_area_code CHECK (area_code ~ '^[0-9]{1,4}$')
);

CREATE TABLE core.region (
    region_id     integer GENERATED ALWAYS AS IDENTITY,
    region_name   varchar(100)  NOT NULL,
    province_name varchar(50)   NOT NULL,
    center_city   varchar(50),
    coverage_area numeric(10,2),
    CONSTRAINT pk_region               PRIMARY KEY (region_id),
    CONSTRAINT uq_region_name          UNIQUE (region_name, province_name),
    CONSTRAINT fk_region_province      FOREIGN KEY (province_name) REFERENCES core.province (province_name) ON UPDATE CASCADE,
    CONSTRAINT ck_region_coverage_area CHECK (coverage_area > 0)
);

CREATE TABLE core.postal_address (
    postal_code core.postal_code NOT NULL,
    city        varchar(50)      NOT NULL,
    street      varchar(100)     NOT NULL,
    building_no varchar(10),
    CONSTRAINT pk_postal_address PRIMARY KEY (postal_code)
);

CREATE TABLE core.post_office (
    office_id         integer GENERATED ALWAYS AS IDENTITY,
    office_name       varchar(100)     NOT NULL,
    email             core.email,
    office_type       core.office_type NOT NULL DEFAULT 'شعبه',
    founded_date      date,
    postal_code       core.postal_code NOT NULL,
    open_time         time(0),
    close_time        time(0),
    box_capacity      integer          NOT NULL DEFAULT 0,
    region_id         integer          NOT NULL,
    manager_id        integer,
    manage_start_date date,
    CONSTRAINT pk_post_office         PRIMARY KEY (office_id),
    CONSTRAINT uq_post_office_name    UNIQUE (office_name),
    CONSTRAINT uq_post_office_manager UNIQUE (manager_id),       -- NULLs are distinct: many offices may have no manager
    CONSTRAINT fk_post_office_address FOREIGN KEY (postal_code) REFERENCES core.postal_address (postal_code),
    CONSTRAINT fk_post_office_region  FOREIGN KEY (region_id)   REFERENCES core.region (region_id),
    CONSTRAINT ck_post_office_hours   CHECK (close_time > open_time),
    CONSTRAINT ck_post_office_box_cap CHECK (box_capacity >= 0),
    CONSTRAINT ck_post_office_manager CHECK (num_nulls(manager_id, manage_start_date) IN (0, 2))
);

CREATE TABLE core.post_office_phone (
    office_id integer    NOT NULL,
    phone     core.phone NOT NULL,
    CONSTRAINT pk_post_office_phone        PRIMARY KEY (office_id, phone),
    CONSTRAINT fk_post_office_phone_office FOREIGN KEY (office_id) REFERENCES core.post_office (office_id) ON DELETE CASCADE
);

/* ===================================================================== 4. Employee, subtypes, vehicles */
CREATE TABLE core.employee (
    emp_id                 integer GENERATED ALWAYS AS IDENTITY,
    first_name             varchar(50)        NOT NULL,
    last_name              varchar(50)        NOT NULL,
    national_id            core.national_id   NOT NULL,
    birth_date             date,
    gender                 core.gender,
    salary                 core.money_rial    NOT NULL,
    hire_date              date               NOT NULL DEFAULT current_date,
    email                  core.email,
    postal_code            core.postal_code,
    education              varchar(50),
    contract_type          core.contract_type,
    office_id              integer            NOT NULL,
    work_start_date        date,
    position               varchar(50),
    supervisor_id          integer,
    supervision_start_date date,
    CONSTRAINT pk_employee             PRIMARY KEY (emp_id),
    CONSTRAINT uq_employee_national_id UNIQUE (national_id),
    CONSTRAINT fk_employee_address     FOREIGN KEY (postal_code)   REFERENCES core.postal_address (postal_code),
    CONSTRAINT fk_employee_office      FOREIGN KEY (office_id)     REFERENCES core.post_office (office_id),
    CONSTRAINT fk_employee_supervisor  FOREIGN KEY (supervisor_id) REFERENCES core.employee (emp_id),
    CONSTRAINT ck_employee_salary      CHECK (salary > 0),
    CONSTRAINT ck_employee_dates       CHECK (birth_date < hire_date),
    CONSTRAINT ck_employee_self_sup    CHECK (supervisor_id <> emp_id),
    CONSTRAINT ck_employee_supervision CHECK (supervisor_id IS NOT NULL OR supervision_start_date IS NULL)
);

CREATE TABLE core.employee_phone (
    emp_id integer    NOT NULL,
    phone  core.phone NOT NULL,
    CONSTRAINT pk_employee_phone     PRIMARY KEY (emp_id, phone),
    CONSTRAINT fk_employee_phone_emp FOREIGN KEY (emp_id) REFERENCES core.employee (emp_id) ON DELETE CASCADE
);

CREATE TABLE core.manager (
    emp_id           integer         NOT NULL,
    appoint_date     date            NOT NULL,
    management_level varchar(20),
    management_bonus core.money_rial NOT NULL DEFAULT 0,
    CONSTRAINT pk_manager     PRIMARY KEY (emp_id),
    CONSTRAINT fk_manager_emp FOREIGN KEY (emp_id) REFERENCES core.employee (emp_id) ON DELETE CASCADE
);

ALTER TABLE core.post_office
    ADD CONSTRAINT fk_post_office_manager FOREIGN KEY (manager_id) REFERENCES core.manager (emp_id);

CREATE TABLE core.clerk (
    emp_id       integer   NOT NULL,
    counter_no   integer   NOT NULL,
    work_shift   core.work_shift,
    access_level smallint  NOT NULL DEFAULT 1,
    CONSTRAINT pk_clerk         PRIMARY KEY (emp_id),
    CONSTRAINT fk_clerk_emp     FOREIGN KEY (emp_id) REFERENCES core.employee (emp_id) ON DELETE CASCADE,
    CONSTRAINT ck_clerk_counter CHECK (counter_no > 0),
    CONSTRAINT ck_clerk_access  CHECK (access_level BETWEEN 1 AND 5)
);

CREATE TABLE core.vehicle_model (
    model        varchar(50)       NOT NULL,
    vehicle_type core.vehicle_type NOT NULL,
    capacity     numeric(8,2)      NOT NULL,
    CONSTRAINT pk_vehicle_model     PRIMARY KEY (model),
    CONSTRAINT ck_vehicle_model_cap CHECK (capacity > 0)
);

CREATE TABLE core.vehicle (
    plate_no         varchar(20)         NOT NULL,
    model            varchar(50)         NOT NULL,
    manufacture_year smallint,
    color            varchar(20),
    mileage          integer             NOT NULL DEFAULT 0,
    insurance_expiry date,
    status           core.vehicle_status NOT NULL DEFAULT 'فعال',
    CONSTRAINT pk_vehicle         PRIMARY KEY (plate_no),
    CONSTRAINT fk_vehicle_model   FOREIGN KEY (model) REFERENCES core.vehicle_model (model) ON UPDATE CASCADE,
    CONSTRAINT ck_vehicle_year    CHECK (manufacture_year BETWEEN 1980 AND 2100),
    CONSTRAINT ck_vehicle_mileage CHECK (mileage >= 0)
);

CREATE TABLE core.mailman (
    emp_id              integer      NOT NULL,
    license_no          varchar(20)  NOT NULL,
    license_expiry      date,
    delivery_area       varchar(100),
    plate_no            varchar(20),
    vehicle_assign_date date,
    start_km            integer,
    CONSTRAINT pk_mailman          PRIMARY KEY (emp_id),
    CONSTRAINT uq_mailman_license  UNIQUE (license_no),
    CONSTRAINT uq_mailman_vehicle  UNIQUE (plate_no),           -- one mailman per vehicle
    CONSTRAINT fk_mailman_emp      FOREIGN KEY (emp_id)   REFERENCES core.employee (emp_id) ON DELETE CASCADE,
    CONSTRAINT fk_mailman_vehicle  FOREIGN KEY (plate_no) REFERENCES core.vehicle (plate_no) ON UPDATE CASCADE,
    CONSTRAINT ck_mailman_start_km CHECK (start_km >= 0),
    CONSTRAINT ck_mailman_vehicle  CHECK (plate_no IS NOT NULL OR (vehicle_assign_date IS NULL AND start_km IS NULL))
);

/* ===================================================================== 5. Customer and its disjoint subtypes */
CREATE TABLE core.customer (
    customer_id   integer GENERATED ALWAYS AS IDENTITY,
    name          varchar(150)       NOT NULL,
    customer_type core.customer_type NOT NULL,
    email         core.email,
    postal_code   core.postal_code,
    join_date     date               NOT NULL DEFAULT current_date,
    CONSTRAINT pk_customer         PRIMARY KEY (customer_id),
    CONSTRAINT uq_customer_type    UNIQUE (customer_id, customer_type),   -- target of the subtype foreign keys
    CONSTRAINT fk_customer_address FOREIGN KEY (postal_code) REFERENCES core.postal_address (postal_code)
);

CREATE TABLE core.customer_phone (
    customer_id integer    NOT NULL,
    phone       core.phone NOT NULL,
    CONSTRAINT pk_customer_phone          PRIMARY KEY (customer_id, phone),
    CONSTRAINT fk_customer_phone_customer FOREIGN KEY (customer_id) REFERENCES core.customer (customer_id) ON DELETE CASCADE
);

-- The subtype row repeats the type and points to (customer_id, customer_type): an individual row can
-- only belong to a «حقیقی» customer, and the customer's type cannot change while the row exists.
CREATE TABLE core.individual_customer (
    customer_id   integer            NOT NULL,
    customer_type core.customer_type NOT NULL DEFAULT 'حقیقی',
    national_id   core.national_id   NOT NULL,
    birth_date    date,
    gender        core.gender,
    father_name   varchar(50),
    occupation    varchar(50),
    CONSTRAINT pk_individual_customer      PRIMARY KEY (customer_id),
    CONSTRAINT uq_individual_national_id   UNIQUE (national_id),
    CONSTRAINT ck_individual_customer_type CHECK (customer_type = 'حقیقی'),
    CONSTRAINT fk_individual_customer      FOREIGN KEY (customer_id, customer_type)
        REFERENCES core.customer (customer_id, customer_type) ON DELETE CASCADE
);

CREATE TABLE core.organization_customer (
    customer_id         integer            NOT NULL,
    customer_type       core.customer_type NOT NULL DEFAULT 'حقوقی',
    reg_no              varchar(20)        NOT NULL,
    company_name        varchar(150)       NOT NULL,
    national_company_id char(11)           NOT NULL,
    economic_code       varchar(14)        NOT NULL,
    representative      varchar(100),
    activity_type       varchar(50),
    CONSTRAINT pk_organization_customer      PRIMARY KEY (customer_id),
    CONSTRAINT uq_organization_reg_no        UNIQUE (reg_no),
    CONSTRAINT uq_organization_national_id   UNIQUE (national_company_id),
    CONSTRAINT uq_organization_economic_code UNIQUE (economic_code),
    CONSTRAINT ck_organization_national_id   CHECK (national_company_id ~ '^[0-9]{11}$'),
    CONSTRAINT ck_organization_customer_type CHECK (customer_type = 'حقوقی'),
    CONSTRAINT fk_organization_customer      FOREIGN KEY (customer_id, customer_type)
        REFERENCES core.customer (customer_id, customer_type) ON DELETE CASCADE
);

/* ===================================================================== 6. PO box, key, tariff */
CREATE TABLE core.tariff (
    tariff_id        integer GENERATED ALWAYS AS IDENTITY,
    title            varchar(100)    NOT NULL,
    box_size         core.box_size   NOT NULL,
    annual_fee       core.money_rial NOT NULL,
    deposit          core.money_rial NOT NULL DEFAULT 0,
    discount_percent core.percent    NOT NULL DEFAULT 0,
    valid_from       date            NOT NULL,
    valid_to         date,
    CONSTRAINT pk_tariff           PRIMARY KEY (tariff_id),
    CONSTRAINT uq_tariff_size_date UNIQUE (box_size, valid_from),
    CONSTRAINT ck_tariff_fee       CHECK (annual_fee > 0),
    CONSTRAINT ck_tariff_dates     CHECK (valid_to > valid_from)
);

CREATE TABLE core.po_box (
    office_id         integer         NOT NULL,
    box_no            integer         NOT NULL,
    status            core.box_status NOT NULL DEFAULT 'آزاد',
    row_no            integer         NOT NULL,
    column_no         integer         NOT NULL,
    lock_type         varchar(20),
    install_date      date,
    tariff_id         integer         NOT NULL,
    tariff_apply_date date,
    CONSTRAINT pk_po_box          PRIMARY KEY (office_id, box_no),
    CONSTRAINT uq_po_box_position UNIQUE (office_id, row_no, column_no),
    CONSTRAINT fk_po_box_office   FOREIGN KEY (office_id) REFERENCES core.post_office (office_id),
    CONSTRAINT fk_po_box_tariff   FOREIGN KEY (tariff_id) REFERENCES core.tariff (tariff_id),
    CONSTRAINT ck_po_box_numbers  CHECK (box_no > 0 AND row_no > 0 AND column_no > 0)
);

CREATE TABLE core.box_key (
    office_id   integer         NOT NULL,
    box_no      integer         NOT NULL,
    key_no      smallint        NOT NULL,
    serial_no   varchar(30)     NOT NULL,
    key_type    core.key_type   NOT NULL DEFAULT 'اصلی',
    issue_date  date,
    return_date date,
    status      core.key_status NOT NULL DEFAULT 'نزد اداره',
    CONSTRAINT pk_box_key        PRIMARY KEY (office_id, box_no, key_no),
    CONSTRAINT uq_box_key_serial UNIQUE (serial_no),
    CONSTRAINT fk_box_key_po_box FOREIGN KEY (office_id, box_no) REFERENCES core.po_box (office_id, box_no) ON DELETE CASCADE,
    CONSTRAINT ck_box_key_no     CHECK (key_no > 0),
    CONSTRAINT ck_box_key_dates  CHECK (return_date >= issue_date)
);

/* ===================================================================== 7. Rental contract and payment */
CREATE TABLE core.rental (
    contract_no     integer GENERATED ALWAYS AS IDENTITY (START WITH 1000),
    customer_id     integer              NOT NULL,
    office_id       integer              NOT NULL,
    box_no          integer              NOT NULL,
    start_date      date                 NOT NULL,
    end_date        date                 NOT NULL,
    contract_amount core.money_rial      NOT NULL,
    contract_status core.contract_status NOT NULL DEFAULT 'فعال',
    clerk_id        integer              NOT NULL,
    register_date   date                 NOT NULL DEFAULT current_date,
    CONSTRAINT pk_rental            PRIMARY KEY (contract_no),
    CONSTRAINT uq_rental_box_start  UNIQUE (office_id, box_no, start_date),
    CONSTRAINT fk_rental_customer   FOREIGN KEY (customer_id)       REFERENCES core.customer (customer_id),
    CONSTRAINT fk_rental_po_box     FOREIGN KEY (office_id, box_no) REFERENCES core.po_box (office_id, box_no),
    CONSTRAINT fk_rental_clerk      FOREIGN KEY (clerk_id)          REFERENCES core.clerk (emp_id),
    CONSTRAINT ck_rental_dates      CHECK (end_date > start_date),
    -- Two contracts of the same box (cancelled ones aside) may not overlap in time: [start, end).
    CONSTRAINT ex_rental_overlap    EXCLUDE USING gist (office_id WITH =, box_no WITH =, daterange(start_date, end_date) WITH &&)
        WHERE (contract_status <> 'لغوشده')
);
-- At most one active contract per box (also covers future reservations).
CREATE UNIQUE INDEX ux_rental_active_box ON core.rental (office_id, box_no) WHERE contract_status = 'فعال';

CREATE TABLE core.payment (
    tracking_code  varchar(30)     NOT NULL,
    amount         core.money_rial NOT NULL,
    pay_date       timestamp(0)    NOT NULL DEFAULT localtimestamp(0),
    method         core.pay_method NOT NULL,
    transaction_no varchar(30),
    bank           varchar(50),
    pay_status     core.pay_status NOT NULL DEFAULT 'موفق',
    contract_no    integer         NOT NULL,
    installment_no smallint        NOT NULL DEFAULT 1,
    CONSTRAINT pk_payment             PRIMARY KEY (tracking_code),
    CONSTRAINT uq_payment_transaction UNIQUE (bank, transaction_no),
    CONSTRAINT fk_payment_rental      FOREIGN KEY (contract_no) REFERENCES core.rental (contract_no),
    CONSTRAINT ck_payment_amount      CHECK (amount > 0),
    CONSTRAINT ck_payment_installment CHECK (installment_no >= 1),
    CONSTRAINT ck_payment_bank_info   CHECK (method = 'نقدی' OR (bank IS NOT NULL AND transaction_no IS NOT NULL))
);

/* ===================================================================== 8. Parcel, subtypes, tracking */
CREATE TABLE core.parcel (
    parcel_id            core.tracking_code   NOT NULL,
    weight               core.weight_kg       NOT NULL,
    send_date            date                 NOT NULL DEFAULT current_date,
    receiver_name        varchar(100)         NOT NULL,
    receiver_phone       core.phone,
    receiver_postal_code core.postal_code,
    declared_value       core.money_rial      NOT NULL DEFAULT 0,
    priority             core.parcel_priority NOT NULL DEFAULT 'عادی',
    status               core.parcel_status   NOT NULL DEFAULT 'ثبت‌شده',
    sender_id            integer              NOT NULL,
    service_type         core.service_type    NOT NULL DEFAULT 'عادی',
    register_date        timestamp(0)         NOT NULL DEFAULT localtimestamp(0),
    mailman_id           integer,
    office_id            integer,
    box_no               integer,
    delivery_time        timestamp(0),
    received_by          varchar(100),
    delivery_status      core.delivery_result,
    CONSTRAINT pk_parcel          PRIMARY KEY (parcel_id),
    CONSTRAINT fk_parcel_address  FOREIGN KEY (receiver_postal_code) REFERENCES core.postal_address (postal_code),
    CONSTRAINT fk_parcel_sender   FOREIGN KEY (sender_id)            REFERENCES core.customer (customer_id),
    CONSTRAINT fk_parcel_mailman  FOREIGN KEY (mailman_id)           REFERENCES core.mailman (emp_id),
    CONSTRAINT fk_parcel_po_box   FOREIGN KEY (office_id, box_no)    REFERENCES core.po_box (office_id, box_no),
    -- Delivery data is all present or all absent.
    CONSTRAINT ck_parcel_delivery CHECK (num_nulls(mailman_id, office_id, box_no, delivery_time) IN (0, 4))
);

CREATE TABLE core.letter (
    parcel_id     core.tracking_code NOT NULL,
    letter_type   core.letter_type   NOT NULL DEFAULT 'عادی',
    page_count    smallint,
    envelope_size varchar(10),
    CONSTRAINT pk_letter        PRIMARY KEY (parcel_id),
    CONSTRAINT fk_letter_parcel FOREIGN KEY (parcel_id) REFERENCES core.parcel (parcel_id) ON DELETE CASCADE,
    CONSTRAINT ck_letter_pages  CHECK (page_count > 0)
);

CREATE TABLE core.package (
    parcel_id      core.tracking_code NOT NULL,
    content        varchar(200),
    length         numeric(7,2)       NOT NULL,
    width          numeric(7,2)       NOT NULL,
    height         numeric(7,2)       NOT NULL,
    is_fragile     boolean            NOT NULL DEFAULT false,
    packaging_type varchar(30),
    volume_cm3     numeric(18,2)      GENERATED ALWAYS AS (length * width * height) STORED,
    CONSTRAINT pk_package        PRIMARY KEY (parcel_id),
    CONSTRAINT fk_package_parcel FOREIGN KEY (parcel_id) REFERENCES core.parcel (parcel_id) ON DELETE CASCADE,
    CONSTRAINT ck_package_dims   CHECK (length > 0 AND width > 0 AND height > 0)
);

CREATE TABLE core.tracking_event (
    parcel_id   core.tracking_code NOT NULL,
    event_no    integer            NOT NULL,
    event_at    timestamp(0)       NOT NULL,
    status      varchar(50)        NOT NULL,
    location    varchar(100),
    description varchar(500),
    CONSTRAINT pk_tracking_event        PRIMARY KEY (parcel_id, event_no),
    CONSTRAINT uq_tracking_event_time   UNIQUE (parcel_id, event_at),
    CONSTRAINT fk_tracking_event_parcel FOREIGN KEY (parcel_id) REFERENCES core.parcel (parcel_id) ON DELETE CASCADE,
    CONSTRAINT ck_tracking_event_no     CHECK (event_no > 0)
);

/* ===================================================================== 9. Complaint */
CREATE TABLE core.complaint (
    complaint_id     integer GENERATED ALWAYS AS IDENTITY,
    subject          varchar(150)            NOT NULL,
    body             text                    NOT NULL,
    register_date    timestamp(0)            NOT NULL DEFAULT localtimestamp(0),
    follow_up_status core.complaint_status   NOT NULL DEFAULT 'باز',
    priority         core.complaint_priority NOT NULL DEFAULT 'عادی',
    response         text,
    response_date    timestamp(0),
    channel          core.channel            NOT NULL,
    customer_id      integer                 NOT NULL,
    parcel_id        core.tracking_code,
    CONSTRAINT pk_complaint          PRIMARY KEY (complaint_id),
    CONSTRAINT fk_complaint_customer FOREIGN KEY (customer_id) REFERENCES core.customer (customer_id),
    CONSTRAINT fk_complaint_parcel   FOREIGN KEY (parcel_id)   REFERENCES core.parcel (parcel_id),
    CONSTRAINT ck_complaint_response CHECK (response_date >= register_date)
);

/* ===================================================================== 10. Audit log (JSONB) */
CREATE TABLE audit.change_log (
    change_id   bigint GENERATED ALWAYS AS IDENTITY,
    table_name  text        NOT NULL,
    action      char(1)     NOT NULL,
    record_key  text        NOT NULL,
    old_data    jsonb,
    new_data    jsonb,
    changed_at  timestamptz NOT NULL DEFAULT now(),
    changed_by  text        NOT NULL DEFAULT current_user,
    client_addr inet                 DEFAULT inet_client_addr(),
    CONSTRAINT pk_change_log        PRIMARY KEY (change_id),
    CONSTRAINT ck_change_log_action CHECK (action IN ('I', 'U', 'D'))
);

/* ===================================================================== 11. Sequences (readable generated codes) */
CREATE SEQUENCE core.seq_parcel_no  AS integer START 1 CACHE 20;
CREATE SEQUENCE core.seq_payment_no AS integer START 1 CACHE 20;

/* ===================================================================== 12. Indexes
   PostgreSQL does not index foreign keys automatically. INCLUDE makes index-only scans possible,
   WHERE makes partial indexes; GIN indexes serve the JSONB audit log and complaint full-text search. */
CREATE INDEX ix_region_province        ON core.region (province_name);
CREATE INDEX ix_post_office_region     ON core.post_office (region_id);
CREATE INDEX ix_employee_office        ON core.employee (office_id);
CREATE INDEX ix_employee_supervisor    ON core.employee (supervisor_id) WHERE supervisor_id IS NOT NULL;
CREATE INDEX ix_vehicle_model          ON core.vehicle (model);
CREATE INDEX ix_customer_postal_code   ON core.customer (postal_code);
CREATE INDEX ix_po_box_tariff          ON core.po_box (tariff_id);
CREATE INDEX ix_rental_customer        ON core.rental (customer_id) INCLUDE (contract_status, start_date, end_date);
CREATE INDEX ix_rental_clerk           ON core.rental (clerk_id);
CREATE INDEX ix_rental_active_end      ON core.rental (end_date) WHERE contract_status = 'فعال';
CREATE INDEX ix_payment_contract       ON core.payment (contract_no) INCLUDE (amount, pay_status, pay_date);
CREATE INDEX ix_payment_date           ON core.payment (pay_date);
CREATE INDEX ix_parcel_sender          ON core.parcel (sender_id) INCLUDE (status, send_date);
CREATE INDEX ix_parcel_status          ON core.parcel (status, send_date);
CREATE INDEX ix_parcel_mailman         ON core.parcel (mailman_id) INCLUDE (delivery_time, register_date) WHERE mailman_id IS NOT NULL;
CREATE INDEX ix_parcel_register_date   ON core.parcel (register_date DESC);
CREATE INDEX ix_parcel_receiver_lower  ON core.parcel (lower(receiver_name) text_pattern_ops);
CREATE INDEX ix_complaint_customer     ON core.complaint (customer_id);
CREATE INDEX ix_complaint_parcel       ON core.complaint (parcel_id) WHERE parcel_id IS NOT NULL;
CREATE INDEX ix_complaint_open         ON core.complaint (priority, register_date) WHERE follow_up_status <> 'بسته';
CREATE INDEX ix_complaint_fulltext     ON core.complaint USING gin (to_tsvector('simple', subject || ' ' || body));
CREATE INDEX ix_change_log_record      ON audit.change_log (table_name, record_key, changed_at);
CREATE INDEX ix_change_log_new_data    ON audit.change_log USING gin (new_data jsonb_path_ops);

/* ===================================================================== 13. Persian descriptions
   Table comments are the titles shown by the UI; constraint comments are the messages it shows
   when a statement violates that constraint. */
COMMENT ON TABLE core.province              IS 'استان‌ها';
COMMENT ON TABLE core.region                IS 'مناطق';
COMMENT ON TABLE core.postal_address        IS 'آدرس‌های پستی';
COMMENT ON TABLE core.post_office           IS 'ادارات پست';
COMMENT ON TABLE core.post_office_phone     IS 'تلفن ادارات';
COMMENT ON TABLE core.employee              IS 'کارمندان';
COMMENT ON TABLE core.employee_phone        IS 'تلفن کارمندان';
COMMENT ON TABLE core.manager               IS 'مدیران';
COMMENT ON TABLE core.clerk                 IS 'متصدیان باجه';
COMMENT ON TABLE core.vehicle_model         IS 'مدل‌های خودرو';
COMMENT ON TABLE core.vehicle               IS 'خودروها';
COMMENT ON TABLE core.mailman               IS 'نامه‌رسان‌ها';
COMMENT ON TABLE core.customer              IS 'مشتریان';
COMMENT ON TABLE core.customer_phone        IS 'تلفن مشتریان';
COMMENT ON TABLE core.individual_customer   IS 'مشتریان حقیقی';
COMMENT ON TABLE core.organization_customer IS 'مشتریان حقوقی';
COMMENT ON TABLE core.tariff                IS 'تعرفه‌ها';
COMMENT ON TABLE core.po_box                IS 'صندوق‌های پستی';
COMMENT ON TABLE core.box_key               IS 'کلیدهای صندوق';
COMMENT ON TABLE core.rental                IS 'قراردادهای اجاره';
COMMENT ON TABLE core.payment               IS 'پرداخت‌ها';
COMMENT ON TABLE core.parcel                IS 'مرسوله‌ها';
COMMENT ON TABLE core.letter                IS 'نامه‌ها';
COMMENT ON TABLE core.package               IS 'بسته‌ها';
COMMENT ON TABLE core.tracking_event        IS 'رویدادهای رهگیری';
COMMENT ON TABLE core.complaint             IS 'شکایات';
COMMENT ON TABLE audit.change_log           IS 'گزارش تغییرات';

COMMENT ON CONSTRAINT uq_province_area_code      ON core.province              IS 'این پیش‌شماره برای استان دیگری ثبت شده است.';
COMMENT ON CONSTRAINT ck_province_area_code      ON core.province              IS 'پیش‌شماره استان باید ۱ تا ۴ رقم باشد.';
COMMENT ON CONSTRAINT uq_region_name             ON core.region                IS 'منطقه‌ای با همین نام در این استان وجود دارد.';
COMMENT ON CONSTRAINT ck_region_coverage_area    ON core.region                IS 'مساحت پوشش باید بیشتر از صفر باشد.';
COMMENT ON CONSTRAINT uq_post_office_name        ON core.post_office           IS 'اداره‌ای با همین نام وجود دارد.';
COMMENT ON CONSTRAINT uq_post_office_manager     ON core.post_office           IS 'این مدیر، مدیر اداره دیگری است.';
COMMENT ON CONSTRAINT ck_post_office_hours       ON core.post_office           IS 'ساعت پایان کار باید بعد از ساعت شروع باشد.';
COMMENT ON CONSTRAINT ck_post_office_box_cap     ON core.post_office           IS 'ظرفیت صندوق نمی‌تواند منفی باشد.';
COMMENT ON CONSTRAINT ck_post_office_manager     ON core.post_office           IS 'مدیر و تاریخ شروع مدیریت باید با هم وارد یا با هم خالی شوند.';
COMMENT ON CONSTRAINT uq_employee_national_id    ON core.employee              IS 'کارمندی با این کد ملی وجود دارد.';
COMMENT ON CONSTRAINT ck_employee_salary         ON core.employee              IS 'حقوق باید بیشتر از صفر باشد.';
COMMENT ON CONSTRAINT ck_employee_dates          ON core.employee              IS 'تاریخ تولد باید قبل از تاریخ استخدام باشد.';
COMMENT ON CONSTRAINT ck_employee_self_sup       ON core.employee              IS 'کارمند نمی‌تواند سرپرست خودش باشد.';
COMMENT ON CONSTRAINT ck_employee_supervision    ON core.employee              IS 'بدون سرپرست، تاریخ شروع سرپرستی معنا ندارد.';
COMMENT ON CONSTRAINT ck_clerk_counter           ON core.clerk                 IS 'شماره باجه باید مثبت باشد.';
COMMENT ON CONSTRAINT ck_clerk_access            ON core.clerk                 IS 'سطح دسترسی باید بین ۱ و ۵ باشد.';
COMMENT ON CONSTRAINT ck_vehicle_model_cap       ON core.vehicle_model         IS 'ظرفیت خودرو باید بیشتر از صفر باشد.';
COMMENT ON CONSTRAINT ck_vehicle_year            ON core.vehicle               IS 'سال ساخت باید بین ۱۹۸۰ و ۲۱۰۰ باشد.';
COMMENT ON CONSTRAINT ck_vehicle_mileage         ON core.vehicle               IS 'کارکرد خودرو نمی‌تواند منفی باشد.';
COMMENT ON CONSTRAINT uq_mailman_license         ON core.mailman               IS 'این شماره گواهینامه برای نامه‌رسان دیگری ثبت شده است.';
COMMENT ON CONSTRAINT uq_mailman_vehicle         ON core.mailman               IS 'این خودرو قبلاً به نامه‌رسان دیگری تحویل شده است.';
COMMENT ON CONSTRAINT ck_mailman_start_km        ON core.mailman               IS 'کیلومتر شروع نمی‌تواند منفی باشد.';
COMMENT ON CONSTRAINT ck_mailman_vehicle         ON core.mailman               IS 'بدون خودرو، تاریخ تحویل و کیلومتر شروع معنا ندارد.';
COMMENT ON CONSTRAINT fk_individual_customer     ON core.individual_customer   IS 'اطلاعات حقیقی فقط برای مشتری از نوع «حقیقی» ثبت می‌شود و نوع چنین مشتری‌ای قابل تغییر نیست.';
COMMENT ON CONSTRAINT fk_organization_customer   ON core.organization_customer IS 'اطلاعات حقوقی فقط برای مشتری از نوع «حقوقی» ثبت می‌شود و نوع چنین مشتری‌ای قابل تغییر نیست.';
COMMENT ON CONSTRAINT ck_individual_customer_type   ON core.individual_customer   IS 'نوع مشتری حقیقی باید «حقیقی» باشد.';
COMMENT ON CONSTRAINT ck_organization_customer_type ON core.organization_customer IS 'نوع مشتری حقوقی باید «حقوقی» باشد.';
COMMENT ON CONSTRAINT uq_individual_national_id  ON core.individual_customer   IS 'مشتری دیگری با این کد ملی وجود دارد.';
COMMENT ON CONSTRAINT uq_organization_reg_no     ON core.organization_customer IS 'این شماره ثبت برای شرکت دیگری ثبت شده است.';
COMMENT ON CONSTRAINT uq_organization_national_id ON core.organization_customer IS 'این شناسه ملی برای شرکت دیگری ثبت شده است.';
COMMENT ON CONSTRAINT uq_organization_economic_code ON core.organization_customer IS 'این کد اقتصادی برای شرکت دیگری ثبت شده است.';
COMMENT ON CONSTRAINT ck_organization_national_id ON core.organization_customer IS 'شناسه ملی شرکت باید ۱۱ رقم باشد.';
COMMENT ON CONSTRAINT uq_tariff_size_date        ON core.tariff                IS 'برای این اندازه صندوق، تعرفه‌ای از همین تاریخ وجود دارد.';
COMMENT ON CONSTRAINT ck_tariff_fee              ON core.tariff                IS 'هزینه سالانه باید بیشتر از صفر باشد.';
COMMENT ON CONSTRAINT ck_tariff_dates            ON core.tariff                IS 'تاریخ پایان اعتبار باید بعد از تاریخ شروع باشد.';
COMMENT ON CONSTRAINT uq_po_box_position         ON core.po_box                IS 'در این اداره، صندوق دیگری در همین ردیف و ستون نصب شده است.';
COMMENT ON CONSTRAINT ck_po_box_numbers          ON core.po_box                IS 'شماره صندوق، ردیف و ستون باید مثبت باشند.';
COMMENT ON CONSTRAINT uq_box_key_serial          ON core.box_key               IS 'کلیدی با این شماره سریال وجود دارد.';
COMMENT ON CONSTRAINT ck_box_key_no              ON core.box_key               IS 'شماره کلید باید مثبت باشد.';
COMMENT ON CONSTRAINT ck_box_key_dates           ON core.box_key               IS 'تاریخ بازگشت کلید نمی‌تواند قبل از تاریخ تحویل باشد.';
COMMENT ON CONSTRAINT uq_rental_box_start        ON core.rental                IS 'برای این صندوق قراردادی با همین تاریخ شروع وجود دارد.';
COMMENT ON CONSTRAINT ck_rental_dates            ON core.rental                IS 'تاریخ پایان قرارداد باید بعد از تاریخ شروع باشد.';
COMMENT ON CONSTRAINT ex_rental_overlap          ON core.rental                IS 'بازه این قرارداد با قرارداد دیگری روی همین صندوق همپوشانی دارد.';
COMMENT ON CONSTRAINT uq_payment_transaction     ON core.payment               IS 'این شماره تراکنش برای همین بانک قبلاً ثبت شده است.';
COMMENT ON CONSTRAINT ck_payment_amount          ON core.payment               IS 'مبلغ پرداخت باید بیشتر از صفر باشد.';
COMMENT ON CONSTRAINT ck_payment_installment     ON core.payment               IS 'شماره قسط باید از ۱ شروع شود.';
COMMENT ON CONSTRAINT ck_payment_bank_info       ON core.payment               IS 'برای پرداخت کارتی یا اینترنتی، بانک و شماره تراکنش الزامی است.';
COMMENT ON CONSTRAINT ck_parcel_delivery         ON core.parcel                IS 'نامه‌رسان، اداره، صندوق و زمان تحویل باید با هم وارد یا با هم خالی شوند.';
COMMENT ON CONSTRAINT ck_letter_pages            ON core.letter                IS 'تعداد صفحات باید مثبت باشد.';
COMMENT ON CONSTRAINT ck_package_dims            ON core.package               IS 'طول، عرض و ارتفاع بسته باید بیشتر از صفر باشند.';
COMMENT ON CONSTRAINT uq_tracking_event_time     ON core.tracking_event        IS 'برای این مرسوله در همین لحظه رویداد دیگری ثبت شده است.';
COMMENT ON CONSTRAINT ck_tracking_event_no       ON core.tracking_event        IS 'شماره رویداد باید مثبت باشد.';
COMMENT ON CONSTRAINT ck_complaint_response      ON core.complaint             IS 'تاریخ پاسخ نمی‌تواند قبل از تاریخ ثبت شکایت باشد.';

COMMIT;
\echo '01_schema.sql applied.'
\endif
