-- PostOfficeDB on PostgreSQL — 02: helper and calculation functions (schema util).
-- Re-runnable: the schema is dropped and rebuilt; that also drops the report views that use it,
-- so tools/deploy.sh always runs 03 after 02. No table data is touched.
--
-- Kinds of functions (SQL Server equivalent in brackets):
--   scalar SQL / PL/pgSQL functions                      [scalar functions]
--   LANGUAGE sql ... RETURNS TABLE, inlined by planner   [inline table-valued functions]
--   PL/pgSQL RETURNS TABLE with RETURN NEXT / QUERY      [multi-statement table-valued functions]
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS util CASCADE;
CREATE SCHEMA util;
COMMENT ON SCHEMA util IS 'توابع کمکی و محاسباتی';

/* ===================================================================== 1. Errors */
-- Every business rule raises through here: SQLSTATE class 'BR' (business rule) + Persian message.
-- The web app shows messages of class BR as they are.
CREATE FUNCTION util.fail(p_code text, p_message text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION USING ERRCODE = p_code, MESSAGE = p_message;
END $$;

-- 'IR' + yymmdd + 6-digit sequence number, e.g. IR261223000017. Skips codes already used.
CREATE FUNCTION util.next_code(p_prefix text, p_sequence regclass) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE v_code text;
BEGIN
    LOOP
        v_code := p_prefix || to_char(localtimestamp, 'YYMMDD') || lpad(nextval(p_sequence)::text, 6, '0');
        EXIT WHEN NOT EXISTS (SELECT 1 FROM core.parcel WHERE parcel_id = v_code)
              AND NOT EXISTS (SELECT 1 FROM core.payment WHERE tracking_code = v_code);
    END LOOP;
    RETURN v_code;
END $$;

/* ===================================================================== 2. Scalar functions */
CREATE FUNCTION util.age_years(p_birth date, p_as_of date DEFAULT current_date) RETURNS integer
LANGUAGE sql STABLE AS $$ SELECT extract(year FROM age(p_as_of, p_birth))::integer $$;

CREATE FUNCTION util.is_valid_postal_code(p_code text) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(p_code ~ '^[0-9]{10}$', false) $$;

CREATE FUNCTION util.rental_paid(p_contract_no integer) RETURNS numeric
LANGUAGE sql STABLE AS $$
    SELECT coalesce(sum(amount), 0) FROM core.payment WHERE contract_no = p_contract_no AND pay_status = 'موفق'
$$;

CREATE FUNCTION util.rental_balance(p_contract_no integer) RETURNS numeric
LANGUAGE sql STABLE AS $$
    SELECT r.contract_amount - util.rental_paid(r.contract_no) FROM core.rental r WHERE r.contract_no = p_contract_no
$$;

-- First-year price of a box: discounted annual fee + deposit.
CREATE FUNCTION util.box_fee(p_tariff_id integer) RETURNS numeric
LANGUAGE sql STABLE AS $$
    SELECT round(annual_fee * (1 - discount_percent / 100.0) + deposit, 0) FROM core.tariff WHERE tariff_id = p_tariff_id
$$;

CREATE FUNCTION util.free_box_count(p_office_id integer) RETURNS integer
LANGUAGE sql STABLE AS $$ SELECT count(*)::integer FROM core.po_box WHERE office_id = p_office_id AND status = 'آزاد' $$;

-- Postage (Rial): base fee per service + fee per started kg above 0.5 kg, +30% for urgent,
-- + 0.5% of the declared value as insurance for registered / express / special services.
CREATE FUNCTION util.parcel_postage(p_weight numeric, p_service core.service_type,
                                    p_priority core.parcel_priority, p_declared numeric)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    v_base  numeric := CASE p_service WHEN 'عادی' THEN 150000 WHEN 'سفارشی' THEN 250000
                                      WHEN 'پیشتاز' THEN 400000 WHEN 'ویژه' THEN 900000 END;
    v_perkg numeric := CASE p_service WHEN 'عادی' THEN 60000 WHEN 'سفارشی' THEN 80000
                                      WHEN 'پیشتاز' THEN 120000 WHEN 'ویژه' THEN 200000 END;
    v_cost  numeric;
BEGIN
    IF v_base IS NULL OR p_weight IS NULL THEN RETURN NULL; END IF;
    v_cost := v_base + ceil(greatest(p_weight - 0.5, 0)) * v_perkg;
    IF p_priority = 'فوری' THEN v_cost := v_cost * 1.3; END IF;
    IF p_service IN ('سفارشی', 'پیشتاز', 'ویژه') THEN v_cost := v_cost + coalesce(p_declared, 0) * 0.005; END IF;
    RETURN round(v_cost, -3);
END $$;

-- Delivery deadline in days per service; urgent halves it (rounded up).
CREATE FUNCTION util.parcel_sla_days(p_service core.service_type, p_priority core.parcel_priority) RETURNS integer
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_priority = 'فوری' THEN ceil(d / 2.0)::integer ELSE d END
    FROM (SELECT CASE p_service WHEN 'ویژه' THEN 1 WHEN 'پیشتاز' THEN 2 WHEN 'سفارشی' THEN 4 ELSE 7 END AS d) s
$$;

-- Time of a tracking event: now. For importing history (sample data, migration) a deploying
-- session may set postoffice.event_at; only members of postoffice_owner can use it, so the
-- application cannot back-date events.
CREATE FUNCTION util.event_time() RETURNS timestamp
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN nullif(current_setting('postoffice.event_at', true), '') IS NOT NULL
                     AND pg_has_role(session_user, 'postoffice_owner', 'MEMBER')
                THEN current_setting('postoffice.event_at', true)::timestamp(0)
                ELSE localtimestamp(0) END
$$;

CREATE FUNCTION util.delivery_hours(p_register timestamp, p_delivery timestamp) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$ SELECT round((extract(epoch FROM p_delivery - p_register) / 3600.0)::numeric, 1) $$;

-- Late compared with the SLA: delivered late, or still open past the deadline. Returned parcels are not "late".
CREATE FUNCTION util.is_parcel_delayed(p_register timestamp, p_service core.service_type, p_priority core.parcel_priority,
                                       p_status core.parcel_status, p_delivery timestamp)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_status = 'برگشتی' THEN false
                WHEN p_status = 'تحویل‌شده' THEN coalesce(p_delivery > deadline, false)
                ELSE localtimestamp > deadline END
    FROM (SELECT p_register + make_interval(days => util.parcel_sla_days(p_service, p_priority)) AS deadline) d
$$;

-- The parcel workflow: ثبت‌شده → در حال ارسال → تحویل‌شده | برگشتی (staying in place is allowed).
CREATE FUNCTION util.is_valid_parcel_transition(p_from core.parcel_status, p_to core.parcel_status) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
    SELECT p_from = p_to
        OR (p_from = 'ثبت‌شده' AND p_to = 'در حال ارسال')
        OR (p_from = 'در حال ارسال' AND p_to IN ('تحویل‌شده', 'برگشتی'))
$$;

CREATE FUNCTION util.customer_parcel_count(p_customer_id integer) RETURNS integer
LANGUAGE sql STABLE AS $$ SELECT count(*)::integer FROM core.parcel WHERE sender_id = p_customer_id $$;

-- Successful payments of an office's contracts in [from, to] (NULL = open-ended).
CREATE FUNCTION util.office_revenue(p_office_id integer, p_from date DEFAULT NULL, p_to date DEFAULT NULL) RETURNS numeric
LANGUAGE sql STABLE AS $$
    SELECT coalesce(sum(p.amount), 0)
    FROM core.payment p JOIN core.rental r ON r.contract_no = p.contract_no
    WHERE r.office_id = p_office_id AND p.pay_status = 'موفق'
      AND (p_from IS NULL OR p.pay_date >= p_from)
      AND (p_to IS NULL OR p.pay_date < p_to + 1)
$$;

-- Refund if a contract is cancelled on p_as_of: paid minus the used share of the contract (rounded to 1000).
CREATE FUNCTION util.rental_refund_amount(p_contract_no integer, p_as_of date DEFAULT current_date) RETURNS numeric
LANGUAGE plpgsql STABLE AS $$
DECLARE
    r      core.rental%ROWTYPE;
    v_paid numeric;
    v_total integer;
    v_used integer;
    v_refund numeric;
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no;
    IF NOT FOUND THEN RETURN NULL; END IF;
    v_paid  := util.rental_paid(p_contract_no);
    v_total := r.end_date - r.start_date;
    v_used  := CASE WHEN p_as_of <= r.start_date THEN 0 WHEN p_as_of >= r.end_date THEN v_total
                    ELSE p_as_of - r.start_date END;
    v_refund := v_paid - r.contract_amount * v_used / nullif(v_total, 0);
    RETURN CASE WHEN v_refund > 0 THEN round(v_refund, -3) ELSE 0 END;
END $$;

/* ===================================================================== 3. Table functions (inlined SQL) */
CREATE FUNCTION util.parcels_by_status(p_status core.parcel_status DEFAULT NULL, p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (parcel_id text, status core.parcel_status, service_type core.service_type, priority core.parcel_priority,
               send_date date, weight numeric, sender_id integer, receiver_name text, postage numeric)
LANGUAGE sql STABLE AS $$
    SELECT p.parcel_id::text, p.status, p.service_type, p.priority, p.send_date, p.weight::numeric, p.sender_id,
           p.receiver_name::text, util.parcel_postage(p.weight, p.service_type, p.priority, p.declared_value)
    FROM core.parcel p
    WHERE (p_status IS NULL OR p.status = p_status)
      AND (p_from IS NULL OR p.send_date >= p_from)
      AND (p_to IS NULL OR p.send_date <= p_to)
$$;

-- Boxes of an office with tariff, first-year fee and current holder (LATERAL = OUTER APPLY).
CREATE FUNCTION util.office_boxes(p_office_id integer)
RETURNS TABLE (office_id integer, box_no integer, status core.box_status, box_size core.box_size, row_no integer,
               column_no integer, lock_type text, first_year_fee numeric, contract_no integer, customer_name text, end_date date)
LANGUAGE sql STABLE AS $$
    SELECT b.office_id, b.box_no, b.status, t.box_size, b.row_no, b.column_no, b.lock_type::text,
           util.box_fee(b.tariff_id), cur.contract_no, cur.customer_name, cur.end_date
    FROM core.po_box b
    JOIN core.tariff t ON t.tariff_id = b.tariff_id
    LEFT JOIN LATERAL (
        SELECT r.contract_no, c.name::text AS customer_name, r.end_date
        FROM core.rental r JOIN core.customer c ON c.customer_id = r.customer_id
        WHERE r.office_id = b.office_id AND r.box_no = b.box_no AND r.contract_status = 'فعال'
        ORDER BY r.start_date DESC LIMIT 1
    ) cur ON true
    WHERE b.office_id = p_office_id
$$;

CREATE FUNCTION util.customer_parcels(p_customer_id integer)
RETURNS TABLE (parcel_id text, send_date date, register_date timestamp, receiver_name text, status core.parcel_status,
               service_type core.service_type, priority core.parcel_priority, weight numeric, postage numeric,
               delivery_hours numeric, is_delayed boolean)
LANGUAGE sql STABLE AS $$
    SELECT p.parcel_id::text, p.send_date, p.register_date::timestamp, p.receiver_name::text, p.status, p.service_type,
           p.priority, p.weight::numeric, util.parcel_postage(p.weight, p.service_type, p.priority, p.declared_value),
           util.delivery_hours(p.register_date, p.delivery_time),
           util.is_parcel_delayed(p.register_date, p.service_type, p.priority, p.status, p.delivery_time)
    FROM core.parcel p
    WHERE p.sender_id = p_customer_id
$$;

CREATE FUNCTION util.customer_rentals(p_customer_id integer)
RETURNS TABLE (contract_no integer, office_id integer, office_name text, box_no integer, start_date date, end_date date,
               contract_status core.contract_status, contract_amount numeric, paid numeric, balance numeric)
LANGUAGE sql STABLE AS $$
    SELECT r.contract_no, r.office_id, o.office_name::text, r.box_no, r.start_date, r.end_date, r.contract_status,
           r.contract_amount::numeric, util.rental_paid(r.contract_no), r.contract_amount - util.rental_paid(r.contract_no)
    FROM core.rental r JOIN core.post_office o ON o.office_id = r.office_id
    WHERE r.customer_id = p_customer_id
$$;

/* ===================================================================== 4. Table functions (PL/pgSQL, several statements) */
-- Key figures of one office as (metric, value) rows.
CREATE FUNCTION util.office_statistics(p_office_id integer)
RETURNS TABLE (sort_order integer, metric text, metric_value numeric)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    sort_order := 1; metric := 'تعداد کارکنان';
    metric_value := (SELECT count(*) FROM core.employee WHERE office_id = p_office_id); RETURN NEXT;
    sort_order := 2; metric := 'تعداد صندوق‌ها';
    metric_value := (SELECT count(*) FROM core.po_box WHERE office_id = p_office_id); RETURN NEXT;
    sort_order := 3; metric := 'صندوق‌های آزاد';
    metric_value := util.free_box_count(p_office_id); RETURN NEXT;
    sort_order := 4; metric := 'قراردادهای فعال';
    metric_value := (SELECT count(*) FROM core.rental WHERE office_id = p_office_id AND contract_status = 'فعال'); RETURN NEXT;
    sort_order := 5; metric := 'درآمد کل (ریال)';
    metric_value := util.office_revenue(p_office_id); RETURN NEXT;
    sort_order := 6; metric := 'درآمد ۳۰ روز اخیر (ریال)';
    metric_value := util.office_revenue(p_office_id, current_date - 30); RETURN NEXT;
    sort_order := 7; metric := 'مرسوله‌های تحویل‌شده در این اداره';
    metric_value := (SELECT count(*) FROM core.parcel WHERE office_id = p_office_id AND status = 'تحویل‌شده'); RETURN NEXT;
    sort_order := 8; metric := 'میانگین زمان تحویل (ساعت)';
    metric_value := (SELECT round(avg(util.delivery_hours(register_date, delivery_time)), 1)
                     FROM core.parcel WHERE office_id = p_office_id AND status = 'تحویل‌شده'); RETURN NEXT;
    sort_order := 9; metric := 'درصد اشغال صندوق‌ها';
    metric_value := (SELECT round(100.0 * count(*) FILTER (WHERE status = 'اجاره‌شده') / nullif(count(*), 0), 2)
                     FROM core.po_box WHERE office_id = p_office_id); RETURN NEXT;
END $$;

-- Equal installments of a contract and how much of each is already covered by successful payments.
CREATE FUNCTION util.rental_payment_schedule(p_contract_no integer, p_installments integer)
RETURNS TABLE (installment_no integer, due_date date, amount numeric, covered_amount numeric, installment_status text)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    r      core.rental%ROWTYPE;
    v_n    integer := least(p_installments, 24);
    v_paid numeric;
    v_step integer;
    v_each numeric;
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no;
    IF NOT FOUND OR v_n IS NULL OR v_n < 1 THEN RETURN; END IF;
    v_paid := util.rental_paid(p_contract_no);
    v_step := (r.end_date - r.start_date) / v_n;
    v_each := floor(r.contract_amount / v_n);
    FOR i IN 1 .. v_n LOOP
        installment_no := i;
        due_date := r.start_date + v_step * (i - 1);
        amount := CASE WHEN i = v_n THEN r.contract_amount - v_each * (v_n - 1) ELSE v_each END;
        covered_amount := least(greatest(v_paid, 0), amount);
        installment_status := CASE WHEN covered_amount = amount THEN 'پرداخت‌شده'
                                   WHEN covered_amount > 0 THEN 'پرداخت ناقص'
                                   WHEN due_date < current_date THEN 'معوق'
                                   ELSE 'آینده' END;
        v_paid := greatest(v_paid - amount, 0);
        RETURN NEXT;
    END LOOP;
END $$;

-- Everyone an employee supervises, directly or indirectly (CYCLE clause guards against bad data).
CREATE FUNCTION util.employee_subordinates(p_emp_id integer)
RETURNS TABLE (emp_id integer, full_name text, job_position text, depth integer)
LANGUAGE plpgsql STABLE AS $$
#variable_conflict use_column
BEGIN
    RETURN QUERY
    WITH RECURSIVE tree AS (
        SELECT e.emp_id, e.first_name || ' ' || e.last_name AS full_name, e.position::text AS position, 1 AS depth
        FROM core.employee e WHERE e.supervisor_id = p_emp_id
        UNION ALL
        SELECT e.emp_id, e.first_name || ' ' || e.last_name, e.position::text, t.depth + 1
        FROM core.employee e JOIN tree t ON e.supervisor_id = t.emp_id
    ) CYCLE emp_id SET is_cycle USING visited
    SELECT t.emp_id, t.full_name::text, t.position, t.depth FROM tree t WHERE NOT t.is_cycle;
END $$;

COMMIT;
\echo '02_util.sql applied.'
