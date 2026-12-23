-- PostOfficeDB on PostgreSQL — 06: the operations the application calls (schema api), part 2:
-- reads, searches, reports and analyses. Run after 05_api_operations.sql (which creates the schema).
--
-- Kinds of routine
--   * RETURNS SETOF report.<view>  — a view filtered by parameters (the columns are the view's);
--   * RETURNS TABLE (…)            — a computed result; every column is cast to its declared type;
--   * RETURNS SETOF refcursor      — several results: each cursor is named with its Persian title,
--                                    the application reads them with FETCH ALL FROM "<name>".
--   Totals that T-SQL returned as OUTPUT parameters are columns here (e.g. grand_total, total_rows).
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;

/* ===================================================================== A. Lookups on report views */
CREATE FUNCTION api.office_stats(p_office_id integer DEFAULT NULL) RETURNS SETOF report.post_office_stats
LANGUAGE sql STABLE AS $$
    SELECT * FROM report.post_office_stats WHERE p_office_id IS NULL OR office_id = p_office_id ORDER BY office_id
$$;

CREATE FUNCTION api.region_stats() RETURNS SETOF report.region_stats
LANGUAGE sql STABLE AS $$ SELECT * FROM report.region_stats ORDER BY region_id $$;

CREATE FUNCTION api.available_boxes(p_office_id integer) RETURNS SETOF report.available_boxes
LANGUAGE sql STABLE AS $$ SELECT * FROM report.available_boxes WHERE office_id = p_office_id ORDER BY box_no $$;

CREATE FUNCTION api.active_rentals(p_customer_id integer DEFAULT NULL) RETURNS SETOF report.active_rentals
LANGUAGE sql STABLE AS $$
    SELECT * FROM report.active_rentals WHERE p_customer_id IS NULL OR customer_id = p_customer_id ORDER BY end_date
$$;

CREATE FUNCTION api.overdue_rentals() RETURNS SETOF report.overdue_rentals
LANGUAGE sql STABLE AS $$ SELECT * FROM report.overdue_rentals ORDER BY end_date $$;

CREATE FUNCTION api.rental_balance(p_contract_no integer) RETURNS SETOF report.rental_balance
LANGUAGE sql STABLE AS $$ SELECT * FROM report.rental_balance WHERE contract_no = p_contract_no $$;

CREATE FUNCTION api.parcel_details(p_parcel_id text) RETURNS SETOF report.parcel_full_details
LANGUAGE sql STABLE AS $$ SELECT * FROM report.parcel_full_details WHERE parcel_id = upper(btrim(p_parcel_id)) $$;

CREATE FUNCTION api.latest_tracking(p_parcel_id text) RETURNS SETOF report.latest_tracking
LANGUAGE sql STABLE AS $$ SELECT * FROM report.latest_tracking WHERE parcel_id = upper(btrim(p_parcel_id)) $$;

CREATE FUNCTION api.open_complaints() RETURNS SETOF report.complaint_details
LANGUAGE sql STABLE AS $$
    SELECT * FROM report.complaint_details WHERE follow_up_status <> 'بسته'
    ORDER BY CASE priority WHEN 'فوری' THEN 1 WHEN 'مهم' THEN 2 ELSE 3 END, register_date
$$;

CREATE FUNCTION api.office_employees(p_office_id integer) RETURNS SETOF report.office_employees
LANGUAGE sql STABLE AS $$ SELECT * FROM report.office_employees WHERE office_id = p_office_id ORDER BY last_name, first_name $$;

CREATE FUNCTION api.office_revenue(p_office_id integer) RETURNS SETOF report.office_revenue
LANGUAGE sql STABLE AS $$ SELECT * FROM report.office_revenue WHERE office_id = p_office_id $$;

CREATE FUNCTION api.expiring_insurance() RETURNS SETOF report.vehicle_fleet_status
LANGUAGE sql STABLE AS $$
    SELECT * FROM report.vehicle_fleet_status WHERE insurance_days_left <= 30 ORDER BY insurance_days_left
$$;

CREATE FUNCTION api.customer_details(p_customer_id integer) RETURNS SETOF report.customer_details
LANGUAGE sql STABLE AS $$ SELECT * FROM report.customer_details WHERE customer_id = p_customer_id $$;

CREATE FUNCTION api.customer_rentals(p_customer_id integer)
RETURNS TABLE (contract_no integer, office_id integer, office_name text, box_no integer, start_date date, end_date date,
               contract_status core.contract_status, contract_amount numeric, paid numeric, balance numeric)
LANGUAGE sql STABLE AS $$ SELECT * FROM util.customer_rentals(p_customer_id) ORDER BY start_date DESC $$;

CREATE FUNCTION api.track_parcel(p_parcel_id text)
RETURNS TABLE (event_no integer, event_at timestamp, status text, location text, description text)
LANGUAGE sql STABLE AS $$
    SELECT t.event_no, t.event_at::timestamp, t.status::text, t.location::text, t.description::text
    FROM core.tracking_event t WHERE t.parcel_id = upper(btrim(p_parcel_id)) ORDER BY t.event_no
$$;

-- ROLLUP: revenue per office and month with subtotals and a grand total.
CREATE FUNCTION api.revenue_report(p_year integer DEFAULT NULL)
RETURNS TABLE (office_name text, pay_month text, payment_count bigint, revenue numeric)
LANGUAGE sql STABLE AS $$
    WITH pay AS (
        SELECT o.office_name::text AS office_name, date_trunc('month', p.pay_date)::date AS month_start, p.amount
        FROM core.payment p
        JOIN core.rental r      ON r.contract_no = p.contract_no
        JOIN core.post_office o ON o.office_id = r.office_id
        WHERE p.pay_status = 'موفق' AND (p_year IS NULL OR extract(year FROM p.pay_date) = p_year)
    )
    SELECT CASE WHEN grouping(office_name) = 1 THEN 'جمع کل' ELSE office_name END,
           CASE WHEN grouping(month_start) = 1 THEN 'همه ماه‌ها' ELSE to_char(month_start, 'YYYY-MM') END,
           count(*), sum(amount)::numeric
    FROM pay
    GROUP BY ROLLUP (office_name, month_start)
    ORDER BY grouping(office_name), office_name, grouping(month_start), month_start
$$;

-- Supervision tree from the top, or from one employee (recursive CTE, depth-first order).
CREATE FUNCTION api.employee_hierarchy(p_root_emp_id integer DEFAULT NULL)
RETURNS TABLE (emp_id integer, employee text, job_position text, office_id integer, level integer, chain_path text)
LANGUAGE sql STABLE AS $$
    WITH RECURSIVE tree AS (
        SELECT e.emp_id, (e.first_name || ' ' || e.last_name)::text AS full_name, e.position::text AS position,
               e.office_id, 0 AS level, (e.first_name || ' ' || e.last_name)::text AS chain_path
        FROM core.employee e
        WHERE (p_root_emp_id IS NULL AND e.supervisor_id IS NULL) OR e.emp_id = p_root_emp_id
        UNION ALL
        SELECT c.emp_id, c.first_name || ' ' || c.last_name, c.position::text, c.office_id, t.level + 1,
               t.chain_path || ' › ' || c.first_name || ' ' || c.last_name
        FROM core.employee c JOIN tree t ON c.supervisor_id = t.emp_id
    ) SEARCH DEPTH FIRST BY full_name SET sort_key
      CYCLE emp_id SET is_cycle USING visited
    SELECT emp_id, repeat('— ', level) || full_name, position, office_id, level, chain_path
    FROM tree WHERE NOT is_cycle ORDER BY sort_key
$$;

-- Search with optional filters. A text query matches the start of the tracking code or phone,
-- or any part of a name (ILIKE; the prefix match on receiver_name can use ix_parcel_receiver_lower).
CREATE FUNCTION api.search_parcels(p_query text DEFAULT NULL, p_status core.parcel_status DEFAULT NULL,
                                   p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (parcel_id text, send_date date, status core.parcel_status, service_type core.service_type,
               priority core.parcel_priority, sender_name text, receiver_name text, receiver_phone text, weight numeric)
LANGUAGE sql STABLE AS $$
    WITH q AS (SELECT nullif(btrim(p_query), '') AS v)
    SELECT p.parcel_id::text, p.send_date, p.status, p.service_type, p.priority, c.name::text, p.receiver_name::text,
           p.receiver_phone::text, p.weight::numeric
    FROM core.parcel p JOIN core.customer c ON c.customer_id = p.sender_id, q
    WHERE (q.v IS NULL OR p.parcel_id LIKE upper(q.v) || '%' OR p.receiver_name ILIKE '%' || q.v || '%'
           OR c.name ILIKE '%' || q.v || '%' OR p.receiver_phone LIKE q.v || '%')
      AND (p_status IS NULL OR p.status = p_status)
      AND (p_from IS NULL OR p.send_date >= p_from)
      AND (p_to IS NULL OR p.send_date <= p_to)
    ORDER BY p.register_date DESC
    LIMIT 200
$$;

-- Full-text search in complaints (GIN index ix_complaint_fulltext); the best matches first.
CREATE FUNCTION api.search_complaints(p_query text, p_only_open boolean DEFAULT false)
RETURNS TABLE (complaint_id integer, subject text, customer_name text, follow_up_status core.complaint_status,
               priority core.complaint_priority, register_date timestamp, snippet text, relevance real)
LANGUAGE sql STABLE AS $$
    SELECT x.complaint_id, x.subject::text, c.name::text, x.follow_up_status, x.priority, x.register_date::timestamp,
           ts_headline('simple', x.body, q, 'StartSel=«, StopSel=», MaxWords=18, MinWords=6'),
           ts_rank(to_tsvector('simple', x.subject || ' ' || x.body), q)
    FROM core.complaint x
    JOIN core.customer c ON c.customer_id = x.customer_id,
         websearch_to_tsquery('simple', p_query) q
    WHERE to_tsvector('simple', x.subject || ' ' || x.body) @@ q
      AND (NOT coalesce(p_only_open, false) OR x.follow_up_status <> 'بسته')
    ORDER BY 8 DESC, x.register_date DESC
    LIMIT 100
$$;

/* ===================================================================== B. Parcel workflow and calculations */
CREATE FUNCTION api.validate_parcel_transition(p_parcel_id text, p_new_status core.parcel_status)
RETURNS TABLE (parcel_id text, current_status core.parcel_status, new_status core.parcel_status, is_valid boolean, reason text)
LANGUAGE sql STABLE AS $$
    WITH cur AS (SELECT (SELECT p.status FROM core.parcel p WHERE p.parcel_id = upper(btrim(p_parcel_id))) AS s)
    SELECT upper(btrim(p_parcel_id)), cur.s, p_new_status,
           coalesce(cur.s <> p_new_status AND util.is_valid_parcel_transition(cur.s, p_new_status), false),
           CASE WHEN cur.s IS NULL THEN 'مرسوله یافت نشد.'
                WHEN cur.s = p_new_status THEN 'مرسوله هم‌اکنون در همین وضعیت است.'
                WHEN util.is_valid_parcel_transition(cur.s, p_new_status) THEN 'تغییر وضعیت مجاز است.'
                WHEN cur.s IN ('تحویل‌شده', 'برگشتی') THEN format('وضعیت «%s» پایانی است.', cur.s)
                ELSE format('از «%s» فقط به وضعیت بعدی گردش کار می‌توان رفت.', cur.s) END
    FROM cur
$$;

-- Which buttons the tracking page shows: the next allowed statuses and the routine that does each.
CREATE FUNCTION api.get_parcel_next_actions(p_parcel_id text)
RETURNS TABLE (current_status core.parcel_status, next_status core.parcel_status, routine_name text, action_title text)
LANGUAGE plpgsql STABLE AS $$
DECLARE v core.parcel_status;
BEGIN
    SELECT p.status INTO v FROM core.parcel p WHERE p.parcel_id = upper(btrim(p_parcel_id));
    IF NOT FOUND THEN PERFORM util.fail('BR554', 'مرسوله یافت نشد.'); END IF;
    RETURN QUERY
    SELECT v, s.next_status, s.routine_name, s.action_title
    FROM (VALUES ('در حال ارسال'::core.parcel_status, 'dispatch_parcel', 'ارسال مرسوله'),
                 ('تحویل‌شده'::core.parcel_status,    'process_delivery', 'تحویل مرسوله'),
                 ('برگشتی'::core.parcel_status,       'return_parcel', 'برگشت مرسوله')) AS s(next_status, routine_name, action_title)
    WHERE s.next_status <> v AND util.is_valid_parcel_transition(v, s.next_status);
END $$;

CREATE FUNCTION api.calculate_parcel_cost(p_weight numeric, p_service_type core.service_type,
                                          p_priority core.parcel_priority DEFAULT 'عادی', p_declared_value numeric DEFAULT 0)
RETURNS TABLE (weight numeric, service_type core.service_type, priority core.parcel_priority, postage numeric, sla_days integer)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_weight IS NULL OR p_weight <= 0 THEN PERFORM util.fail('BR550', 'وزن باید بیشتر از صفر باشد.'); END IF;
    weight := p_weight;
    service_type := p_service_type;
    priority := coalesce(p_priority, 'عادی');
    postage := util.parcel_postage(p_weight, p_service_type, priority, coalesce(p_declared_value, 0));
    sla_days := util.parcel_sla_days(p_service_type, priority);
    RETURN NEXT;
END $$;

-- Postage of an existing parcel, line by line.
CREATE FUNCTION api.parcel_cost_breakdown(p_parcel_id text)
RETURNS TABLE (item text, amount numeric)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    p core.parcel%ROWTYPE;
    v_base numeric; v_weight numeric; v_total numeric; v_insurance numeric;
BEGIN
    SELECT * INTO p FROM core.parcel x WHERE x.parcel_id = upper(btrim(p_parcel_id));
    IF NOT FOUND THEN PERFORM util.fail('BR552', 'مرسوله یافت نشد.'); END IF;
    v_base := util.parcel_postage(0.5, p.service_type, 'عادی', 0);
    v_weight := util.parcel_postage(p.weight, p.service_type, 'عادی', 0) - v_base;
    v_total := util.parcel_postage(p.weight, p.service_type, p.priority, p.declared_value);
    v_insurance := CASE WHEN p.service_type IN ('سفارشی', 'پیشتاز', 'ویژه') THEN round(p.declared_value * 0.005, -3) ELSE 0 END;
    RETURN QUERY VALUES
        (format('هزینه پایه سرویس %s', p.service_type), v_base),
        (format('اضافه وزن (%s کیلوگرم)', p.weight), v_weight),
        ('اضافه‌بهای فوری (۳۰٪)', CASE WHEN p.priority = 'فوری' THEN v_total - v_insurance - v_base - v_weight ELSE 0 END),
        ('بیمه (۰٫۵٪ ارزش اظهارشده)', v_insurance),
        ('جمع کل', v_total);
END $$;

-- Parcel summary + timeline, two results.
CREATE FUNCTION api.track_parcel_full(p_parcel_id text)
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    v_id text := upper(btrim(p_parcel_id));
    c_summary  refcursor := 'خلاصه مرسوله';
    c_timeline refcursor := 'رویدادهای رهگیری';
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.parcel WHERE parcel_id = v_id) THEN
        PERFORM util.fail('BR560', 'مرسوله‌ای با این کد رهگیری یافت نشد.');
    END IF;
    OPEN c_summary FOR
        SELECT parcel_id, parcel_kind, status, service_type, priority, sender_name, receiver_name, receiver_city, postage,
               register_date, delivery_time, delivery_hours, sla_days
        FROM report.parcel_full_details WHERE parcel_id = v_id;
    RETURN NEXT c_summary;
    OPEN c_timeline FOR
        SELECT event_no, event_at, status, location, minutes_since_previous
        FROM report.tracking_timeline WHERE parcel_id = v_id ORDER BY event_no;
    RETURN NEXT c_timeline;
END $$;

CREATE FUNCTION api.delayed_parcels(p_service_type core.service_type DEFAULT NULL, p_min_days_overdue integer DEFAULT 0)
RETURNS SETOF report.delayed_parcels
LANGUAGE sql STABLE AS $$
    SELECT * FROM report.delayed_parcels
    WHERE (p_service_type IS NULL OR service_type = p_service_type) AND days_overdue >= coalesce(p_min_days_overdue, 0)
    ORDER BY days_overdue DESC
$$;

/* ===================================================================== C. Customers, rentals, payments */
-- Customer search with optional filters and paging; total_rows is the count before paging (window count).
CREATE FUNCTION api.search_customers(p_name text DEFAULT NULL, p_customer_type core.customer_type DEFAULT NULL,
                                     p_phone text DEFAULT NULL, p_national_id text DEFAULT NULL,
                                     p_page integer DEFAULT 1, p_page_size integer DEFAULT 20)
RETURNS TABLE (customer_id integer, name text, customer_type core.customer_type, email text, national_id text,
               national_company_id text, phone text, total_rows bigint)
LANGUAGE sql STABLE AS $$
    SELECT d.customer_id, d.name::text, d.customer_type, d.email::text, d.national_id::text, d.national_company_id::text,
           (SELECT min(ph.phone)::text FROM core.customer_phone ph WHERE ph.customer_id = d.customer_id),
           count(*) OVER ()
    FROM report.customer_details d
    WHERE (nullif(p_name, '') IS NULL OR d.name ILIKE '%' || p_name || '%')
      AND (p_customer_type IS NULL OR d.customer_type = p_customer_type)
      AND (nullif(p_phone, '') IS NULL OR EXISTS (SELECT 1 FROM core.customer_phone ph
                                                 WHERE ph.customer_id = d.customer_id AND ph.phone LIKE p_phone || '%'))
      AND (nullif(p_national_id, '') IS NULL OR d.national_id = p_national_id OR d.national_company_id = p_national_id)
    ORDER BY d.name, d.customer_id
    OFFSET (greatest(coalesce(p_page, 1), 1) - 1) * least(greatest(coalesce(p_page_size, 20), 1), 100)
    LIMIT least(greatest(coalesce(p_page_size, 20), 1), 100)
$$;

-- Statement of account: each successful payment with a running balance (window SUM).
CREATE FUNCTION api.customer_balance_statement(p_customer_id integer)
RETURNS TABLE (contract_no integer, contract_amount numeric, pay_date timestamp, tracking_code text, method core.pay_method,
               amount numeric, paid_to_date numeric, balance_after numeric)
LANGUAGE sql STABLE AS $$
    SELECT r.contract_no, r.contract_amount::numeric, p.pay_date::timestamp, p.tracking_code::text, p.method, p.amount::numeric,
           sum(p.amount) OVER w, r.contract_amount - sum(p.amount) OVER w
    FROM core.rental r
    JOIN core.payment p ON p.contract_no = r.contract_no AND p.pay_status = 'موفق'
    WHERE r.customer_id = p_customer_id
    WINDOW w AS (PARTITION BY r.contract_no ORDER BY p.pay_date, p.tracking_code ROWS UNBOUNDED PRECEDING)
    ORDER BY r.contract_no, p.pay_date
$$;

-- Everything about one customer: four results.
CREATE FUNCTION api.customer_activity_report(p_customer_id integer)
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    c1 refcursor := 'خلاصه فعالیت';
    c2 refcursor := 'قراردادها';
    c3 refcursor := 'مرسوله‌ها';
    c4 refcursor := 'شکایات';
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.customer WHERE customer_id = p_customer_id) THEN
        PERFORM util.fail('BR573', 'مشتری یافت نشد.');
    END IF;
    OPEN c1 FOR SELECT * FROM report.customer_activity WHERE customer_id = p_customer_id;
    RETURN NEXT c1;
    OPEN c2 FOR SELECT * FROM util.customer_rentals(p_customer_id) ORDER BY start_date DESC;
    RETURN NEXT c2;
    OPEN c3 FOR SELECT * FROM util.customer_parcels(p_customer_id) ORDER BY register_date DESC;
    RETURN NEXT c3;
    OPEN c4 FOR SELECT complaint_id, subject, priority, follow_up_status, register_date
                FROM core.complaint WHERE customer_id = p_customer_id ORDER BY register_date DESC;
    RETURN NEXT c4;
END $$;

CREATE FUNCTION api.search_rentals(p_customer_name text DEFAULT NULL, p_office_id integer DEFAULT NULL,
                                   p_status core.contract_status DEFAULT NULL, p_end_before date DEFAULT NULL,
                                   p_only_unpaid boolean DEFAULT false)
RETURNS TABLE (contract_no integer, customer_name text, office_name text, box_no integer, start_date date, end_date date,
               contract_status core.contract_status, contract_amount numeric, paid numeric, balance numeric)
LANGUAGE sql STABLE AS $$
    SELECT r.contract_no, c.name::text, o.office_name::text, r.box_no, r.start_date, r.end_date, r.contract_status,
           b.contract_amount::numeric, b.paid::numeric, b.balance::numeric
    FROM core.rental r
    JOIN core.customer c         ON c.customer_id = r.customer_id
    JOIN core.post_office o      ON o.office_id = r.office_id
    JOIN report.rental_balance b ON b.contract_no = r.contract_no
    WHERE (nullif(p_customer_name, '') IS NULL OR c.name ILIKE '%' || p_customer_name || '%')
      AND (p_office_id IS NULL OR r.office_id = p_office_id)
      AND (p_status IS NULL OR r.contract_status = p_status)
      AND (p_end_before IS NULL OR r.end_date <= p_end_before)
      AND (NOT coalesce(p_only_unpaid, false) OR b.balance > 0)
    ORDER BY r.end_date
$$;

CREATE FUNCTION api.rental_renewal_candidates(p_days integer DEFAULT 30)
RETURNS TABLE (contract_no integer, customer_name text, email text, phone text, office_name text, box_no integer,
               end_date date, days_left integer, balance numeric, recommendation text)
LANGUAGE sql STABLE AS $$
    SELECT r.contract_no, c.name::text, c.email::text,
           (SELECT min(ph.phone)::text FROM core.customer_phone ph WHERE ph.customer_id = c.customer_id),
           o.office_name::text, r.box_no, r.end_date, r.end_date - current_date,
           util.rental_balance(r.contract_no),
           CASE WHEN util.rental_balance(r.contract_no) > 0 THEN 'ابتدا تسویه' ELSE 'آماده تمدید' END
    FROM core.rental r
    JOIN core.customer c    ON c.customer_id = r.customer_id
    JOIN core.post_office o ON o.office_id = r.office_id
    WHERE r.contract_status = 'فعال' AND r.end_date <= current_date + coalesce(p_days, 30)
    ORDER BY r.end_date
$$;

CREATE FUNCTION api.payment_installment_plan(p_contract_no integer, p_installments integer DEFAULT 4)
RETURNS TABLE (installment_no integer, due_date date, amount numeric, covered_amount numeric, installment_status text)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.rental WHERE contract_no = p_contract_no) THEN
        PERFORM util.fail('BR553', 'قرارداد یافت نشد.');
    END IF;
    IF p_installments NOT BETWEEN 1 AND 24 THEN PERFORM util.fail('BR555', 'تعداد اقساط باید بین ۱ تا ۲۴ باشد.'); END IF;
    RETURN QUERY SELECT * FROM util.rental_payment_schedule(p_contract_no, p_installments) s ORDER BY s.installment_no;
END $$;

-- Contracts with debt; total_outstanding repeats the sum on every row (window SUM).
CREATE FUNCTION api.unpaid_rentals(p_min_balance numeric DEFAULT 1)
RETURNS TABLE (contract_no integer, customer_name text, phone text, office_name text, box_no integer, end_date date,
               days_to_end integer, contract_amount numeric, paid numeric, balance numeric, paid_percent numeric,
               urgency text, total_outstanding numeric)
LANGUAGE sql STABLE AS $$
    SELECT u.contract_no, u.customer_name::text, u.phone::text, u.office_name::text, u.box_no, u.end_date, u.days_to_end,
           u.contract_amount::numeric, u.paid::numeric, u.balance::numeric, u.paid_percent,
           CASE WHEN u.days_to_end < 0 THEN 'سررسید گذشته' WHEN u.days_to_end <= 30 THEN 'نزدیک سررسید' ELSE 'عادی' END,
           sum(u.balance) OVER ()
    FROM report.unpaid_rentals u
    WHERE u.balance >= coalesce(p_min_balance, 1)
    ORDER BY u.days_to_end
$$;

-- GROUPING SETS: per method and status, per method, and the grand total.
CREATE FUNCTION api.payment_statistics(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (method text, pay_status text, payment_count bigint, total_amount numeric, avg_amount numeric,
               max_amount numeric, share_percent numeric)
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN grouping(p.method) = 1 THEN 'همه روش‌ها' ELSE p.method::text END,
           CASE WHEN grouping(p.pay_status) = 1 THEN 'همه وضعیت‌ها' ELSE p.pay_status::text END,
           count(*), sum(p.amount)::numeric, round(avg(p.amount), 0), max(p.amount)::numeric,
           round(100.0 * count(*) / (SELECT count(*) FROM core.payment x
                                     WHERE (p_from IS NULL OR x.pay_date >= p_from)
                                       AND (p_to IS NULL OR x.pay_date < p_to + 1)), 1)
    FROM core.payment p
    WHERE (p_from IS NULL OR p.pay_date >= p_from) AND (p_to IS NULL OR p.pay_date < p_to + 1)
    GROUP BY GROUPING SETS ((p.method, p.pay_status), (p.method), ())
    ORDER BY grouping(p.method), p.method, grouping(p.pay_status), p.pay_status
$$;

-- Financial summary of a year: twelve months (generate_series) with a running total, then the year totals.
CREATE FUNCTION api.financial_summary(p_year integer DEFAULT NULL)
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    v_year integer := coalesce(p_year, extract(year FROM current_date)::integer);
    c_months refcursor := 'ماه به ماه';
    c_total  refcursor := 'جمع سال';
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS tmp_financial_months (
        month_no integer PRIMARY KEY, collected numeric NOT NULL, failed numeric NOT NULL,
        new_contracts bigint NOT NULL, contract_value numeric NOT NULL) ON COMMIT DROP;
    TRUNCATE tmp_financial_months;
    INSERT INTO tmp_financial_months
    SELECT m,
           coalesce((SELECT sum(amount) FROM core.payment
                      WHERE pay_status = 'موفق' AND extract(year FROM pay_date) = v_year AND extract(month FROM pay_date) = m), 0),
           coalesce((SELECT sum(amount) FROM core.payment
                      WHERE pay_status = 'ناموفق' AND extract(year FROM pay_date) = v_year AND extract(month FROM pay_date) = m), 0),
           (SELECT count(*) FROM core.rental
             WHERE contract_status <> 'لغوشده' AND extract(year FROM register_date) = v_year AND extract(month FROM register_date) = m),
           coalesce((SELECT sum(contract_amount) FROM core.rental
             WHERE contract_status <> 'لغوشده' AND extract(year FROM register_date) = v_year AND extract(month FROM register_date) = m), 0)
    FROM generate_series(1, 12) AS m;

    OPEN c_months FOR
        SELECT month_no, collected, failed, new_contracts, contract_value,
               sum(collected) OVER (ORDER BY month_no ROWS UNBOUNDED PRECEDING) AS collected_to_date
        FROM tmp_financial_months ORDER BY month_no;
    RETURN NEXT c_months;
    OPEN c_total FOR
        SELECT v_year AS report_year, sum(collected) AS total_collected, sum(failed) AS total_failed,
               sum(new_contracts) AS new_contracts,
               (SELECT coalesce(sum(balance), 0) FROM report.unpaid_rentals) AS outstanding_now,
               round(100.0 * sum(collected) / nullif(sum(contract_value), 0), 1) AS collection_ratio
        FROM tmp_financial_months;
    RETURN NEXT c_total;
END $$;

/* ===================================================================== D. Boxes, keys, tariffs */
CREATE FUNCTION api.key_inventory(p_office_id integer DEFAULT NULL)
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    c1 refcursor := 'خلاصه کلیدها';
    c2 refcursor := 'کلیدهای مفقود';
BEGIN
    OPEN c1 FOR SELECT * FROM report.key_status_summary WHERE p_office_id IS NULL OR office_id = p_office_id ORDER BY office_id;
    RETURN NEXT c1;
    OPEN c2 FOR SELECT k.office_id, k.box_no, k.key_no, k.serial_no, k.key_type, k.status, k.issue_date
                FROM core.box_key k WHERE k.status = 'مفقود' AND (p_office_id IS NULL OR k.office_id = p_office_id)
                ORDER BY k.office_id, k.box_no, k.key_no;
    RETURN NEXT c2;
END $$;

CREATE FUNCTION api.office_capacity_report()
RETURNS TABLE (office_id integer, office_name text, box_capacity integer, total_boxes bigint, free_slots bigint,
               free_boxes bigint, rented_boxes bigint, broken_boxes bigint, occupancy_percent numeric, recommendation text)
LANGUAGE sql STABLE AS $$
    SELECT x.office_id, x.office_name::text, x.box_capacity, x.total_boxes, x.box_capacity - x.total_boxes,
           x.free_boxes, x.rented_boxes, x.broken_boxes, x.occupancy_percent,
           CASE WHEN x.occupancy_percent >= 80 AND x.box_capacity > x.total_boxes THEN 'نصب صندوق جدید'
                WHEN x.occupancy_percent >= 80 THEN 'افزایش ظرفیت'
                WHEN x.broken_boxes > 0 THEN 'تعمیر صندوق‌های خراب' ELSE '—' END
    FROM report.office_box_occupancy x
    ORDER BY x.occupancy_percent DESC NULLS LAST
$$;

CREATE FUNCTION api.tariff_comparison()
RETURNS TABLE (tariff_id integer, title text, box_size core.box_size, validity text, annual_fee numeric,
               discounted_annual_fee numeric, first_year_total numeric, box_count bigint, active_rentals bigint, revenue numeric)
LANGUAGE sql STABLE AS $$
    SELECT t.tariff_id, t.title::text, t.box_size, t.validity, t.annual_fee::numeric, t.discounted_annual_fee,
           t.first_year_total, t.box_count,
           (SELECT count(*) FROM core.rental r JOIN core.po_box b ON b.office_id = r.office_id AND b.box_no = r.box_no
             WHERE b.tariff_id = t.tariff_id AND r.contract_status = 'فعال'),
           (SELECT coalesce(sum(p.amount), 0)::numeric FROM core.payment p
              JOIN core.rental r ON r.contract_no = p.contract_no
              JOIN core.po_box b ON b.office_id = r.office_id AND b.box_no = r.box_no
             WHERE b.tariff_id = t.tariff_id AND p.pay_status = 'موفق')
    FROM report.tariff_effective_fee t
    ORDER BY t.box_size, t.tariff_id
$$;

/* ===================================================================== E. Staff and fleet */
-- Clerks by contracts registered, mailmen by deliveries, in a period (default: the last year).
CREATE FUNCTION api.employee_performance(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (emp_id integer, full_name text, office_name text, role_name text, tasks bigint, task_value numeric,
               avg_hours numeric, rank_in_role bigint, percent_of_role_average numeric)
LANGUAGE sql STABLE AS $$
    WITH period AS (
        SELECT coalesce(p_from, current_date - interval '1 year')::date AS d_from, coalesce(p_to, current_date) AS d_to
    ), work AS (
        SELECT c.emp_id, 'متصدی'::text AS role_name, count(r.contract_no) AS tasks,
               coalesce(sum(r.contract_amount), 0)::numeric AS task_value, NULL::numeric AS avg_hours
        FROM core.clerk c CROSS JOIN period
        LEFT JOIN core.rental r ON r.clerk_id = c.emp_id AND r.register_date BETWEEN period.d_from AND period.d_to
        GROUP BY c.emp_id
        UNION ALL
        SELECT m.emp_id, 'نامه‌رسان', count(p.parcel_id),
               coalesce(sum(util.parcel_postage(p.weight, p.service_type, p.priority, p.declared_value)), 0),
               round(avg(util.delivery_hours(p.register_date, p.delivery_time)), 1)
        FROM core.mailman m CROSS JOIN period
        LEFT JOIN core.parcel p ON p.mailman_id = m.emp_id AND p.status = 'تحویل‌شده'
                               AND p.delivery_time::date BETWEEN period.d_from AND period.d_to
        GROUP BY m.emp_id
    )
    SELECT w.emp_id, (e.first_name || ' ' || e.last_name)::text, o.office_name::text, w.role_name, w.tasks, w.task_value,
           w.avg_hours,
           rank() OVER (PARTITION BY w.role_name ORDER BY w.tasks DESC),
           round(100.0 * w.tasks / nullif(avg(w.tasks) OVER (PARTITION BY w.role_name), 0), 1)
    FROM work w
    JOIN core.employee e    ON e.emp_id = w.emp_id
    JOIN core.post_office o ON o.office_id = e.office_id
    ORDER BY w.role_name, 8
$$;

-- Mailman workload over the last N days compared with the team average.
CREATE FUNCTION api.mailman_workload(p_days integer DEFAULT 30)
RETURNS TABLE (emp_id integer, mailman_name text, delivery_area text, deliveries bigint, total_weight numeric,
               team_average numeric, load_level text)
LANGUAGE sql STABLE AS $$
    WITH w AS (
        SELECT m.emp_id, (e.first_name || ' ' || e.last_name)::text AS mailman_name, m.delivery_area::text AS delivery_area,
               count(p.parcel_id) AS deliveries, round(coalesce(sum(p.weight), 0), 3) AS total_weight
        FROM core.mailman m
        JOIN core.employee e ON e.emp_id = m.emp_id
        LEFT JOIN core.parcel p ON p.mailman_id = m.emp_id
                               AND p.delivery_time >= localtimestamp - make_interval(days => coalesce(p_days, 30))
        GROUP BY m.emp_id, e.first_name, e.last_name, m.delivery_area
    )
    SELECT emp_id, mailman_name, delivery_area, deliveries, total_weight,
           round(avg(deliveries) OVER (), 1),
           CASE WHEN deliveries > 1.5 * avg(deliveries) OVER () THEN 'پرکار'
                WHEN deliveries < 0.5 * avg(deliveries) OVER () THEN 'کم‌کار' ELSE 'متعادل' END
    FROM w ORDER BY deliveries DESC
$$;

-- ROLLUP per office and position; the monthly cost adds the managers' bonus.
CREATE FUNCTION api.salary_statistics(p_office_id integer DEFAULT NULL)
RETURNS TABLE (office_name text, job_position text, headcount bigint, avg_salary numeric, min_salary numeric, max_salary numeric,
               std_dev numeric, monthly_cost numeric)
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN grouping(o.office_name) = 1 THEN 'همه ادارات' ELSE o.office_name::text END,
           CASE WHEN grouping(e.position) = 1 THEN 'جمع' ELSE coalesce(e.position::text, 'نامشخص') END,
           count(*), round(avg(e.salary), 0), min(e.salary)::numeric, max(e.salary)::numeric,
           round(stddev_samp(e.salary), 0), (sum(e.salary) + coalesce(sum(m.management_bonus), 0))::numeric
    FROM core.employee e
    JOIN core.post_office o ON o.office_id = e.office_id
    LEFT JOIN core.manager m ON m.emp_id = e.emp_id
    WHERE p_office_id IS NULL OR e.office_id = p_office_id
    GROUP BY ROLLUP (o.office_name, e.position)
    ORDER BY grouping(o.office_name), o.office_name, grouping(e.position), e.position
$$;

-- Direct and total (indirect) reports of every supervisor.
CREATE FUNCTION api.supervisor_span_of_control()
RETURNS TABLE (emp_id integer, supervisor_name text, job_position text, direct_reports bigint, total_reports bigint, levels integer)
LANGUAGE sql STABLE AS $$
    SELECT s.emp_id, (s.first_name || ' ' || s.last_name)::text, s.position::text,
           (SELECT count(*) FROM core.employee e WHERE e.supervisor_id = s.emp_id),
           sub.total, sub.levels
    FROM core.employee s
    CROSS JOIN LATERAL (SELECT count(*) AS total, max(depth) AS levels FROM util.employee_subordinates(s.emp_id)) sub
    WHERE EXISTS (SELECT 1 FROM core.employee e WHERE e.supervisor_id = s.emp_id)
    ORDER BY sub.total DESC
$$;

-- Fleet alerts: insurance, mailman licence and service mileage.
CREATE FUNCTION api.fleet_status_report(p_alert_days integer DEFAULT 30, p_service_km integer DEFAULT 10000)
RETURNS TABLE (plate_no text, model text, status core.vehicle_status, mailman_name text, insurance_days_left integer,
               km_since_assignment integer, license_days_left integer, alerts text)
LANGUAGE sql STABLE AS $$
    SELECT f.plate_no::text, f.model::text, f.status, f.mailman_name, f.insurance_days_left, f.km_since_assignment,
           m.license_expiry - current_date,
           concat_ws(' | ',
               CASE WHEN f.insurance_days_left < 0 THEN 'بیمه منقضی'
                    WHEN f.insurance_days_left <= p_alert_days THEN 'تمدید بیمه' END,
               CASE WHEN m.license_expiry - current_date <= p_alert_days THEN 'تمدید گواهینامه' END,
               CASE WHEN f.km_since_assignment >= p_service_km THEN 'نیاز به سرویس' END)
    FROM report.vehicle_fleet_status f
    LEFT JOIN core.mailman m ON m.plate_no = f.plate_no
    ORDER BY f.insurance_days_left NULLS LAST
$$;

/* ===================================================================== F. Complaints */
CREATE FUNCTION api.complaint_statistics()
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    c1 refcursor := 'آمار به تفکیک کانال و اولویت';
    c2 refcursor := 'شکایات باز به ترتیب قدمت';
BEGIN
    OPEN c1 FOR SELECT channel, priority, total, open_count, in_review, closed, avg_response_hours,
                       round(100.0 * closed / nullif(total, 0), 1) AS closed_percent
                FROM report.complaint_statistics ORDER BY total DESC;
    RETURN NEXT c1;
    OPEN c2 FOR SELECT complaint_id, subject, priority, customer_name, age_days
                FROM report.complaint_details WHERE follow_up_status <> 'بسته' ORDER BY age_days DESC;
    RETURN NEXT c2;
END $$;

/* ===================================================================== G. Reports */
-- Revenue of every office in a range, its share of the total and its rank.
CREATE FUNCTION api.office_revenue_by_date_range(p_from date, p_to date)
RETURNS TABLE (office_id integer, office_name text, revenue numeric, share_percent numeric, revenue_rank bigint, grand_total numeric)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_to < p_from THEN PERFORM util.fail('BR570', 'تاریخ پایان باید بعد از تاریخ شروع باشد.'); END IF;
    RETURN QUERY
    WITH rev AS (SELECT o.office_id, o.office_name::text AS office_name, util.office_revenue(o.office_id, p_from, p_to) AS revenue
                 FROM core.post_office o)
    SELECT rev.office_id, rev.office_name, rev.revenue,
           round(100.0 * rev.revenue / nullif(sum(rev.revenue) OVER (), 0), 1),
           rank() OVER (ORDER BY rev.revenue DESC),
           sum(rev.revenue) OVER ()
    FROM rev ORDER BY rev.revenue DESC;
END $$;

-- Delivery time grouped by a dimension the caller picks.
CREATE FUNCTION api.average_delivery_time(p_group_by text DEFAULT 'service')
RETURNS TABLE (group_name text, delivered bigint, avg_hours numeric, fastest_hours numeric, slowest_hours numeric, on_time bigint)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_group_by NOT IN ('service', 'mailman', 'office', 'priority') THEN
        PERFORM util.fail('BR571', 'گروه‌بندی باید service، mailman، office یا priority باشد.');
    END IF;
    RETURN QUERY
    SELECT g.k, count(*), round(avg(g.delivery_hours), 1), min(g.delivery_hours), max(g.delivery_hours),
           count(*) FILTER (WHERE g.sla_result = 'به‌موقع')
    FROM (SELECT CASE p_group_by WHEN 'service' THEN d.service_type::text WHEN 'mailman' THEN d.mailman_name
                                 WHEN 'office' THEN d.delivery_office::text ELSE d.priority::text END AS k,
                 d.delivery_hours, d.sla_result
          FROM report.delivered_parcels d) g
    GROUP BY g.k ORDER BY 3;
END $$;

-- Shipment volume per day, month or year in a range.
CREATE FUNCTION api.parcel_volume_report(p_period text DEFAULT 'month', p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (period_label text, parcel_count bigint, delivered bigint, returned bigint, total_weight numeric, postage numeric)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_period NOT IN ('day', 'month', 'year') THEN PERFORM util.fail('BR572', 'دوره باید day، month یا year باشد.'); END IF;
    RETURN QUERY
    SELECT to_char(date_trunc(p_period, s.send_date), CASE p_period WHEN 'day' THEN 'YYYY-MM-DD' WHEN 'month' THEN 'YYYY-MM' ELSE 'YYYY' END),
           count(*), count(*) FILTER (WHERE s.status = 'تحویل‌شده'), count(*) FILTER (WHERE s.status = 'برگشتی'),
           round(sum(s.weight), 3), sum(s.postage)
    FROM util.parcels_by_status(NULL, p_from, p_to) s
    GROUP BY date_trunc(p_period, s.send_date)
    ORDER BY date_trunc(p_period, s.send_date);
END $$;

CREATE FUNCTION api.frequent_customers(p_min_parcels integer DEFAULT 1, p_top_n integer DEFAULT 10)
RETURNS TABLE (customer_id integer, name text, customer_type core.customer_type, total_parcels bigint, delivered bigint,
               total_postage numeric, last_send_date date, parcel_rank bigint)
LANGUAGE sql STABLE AS $$
    SELECT h.customer_id, h.name::text, h.customer_type, h.total_parcels, h.delivered, h.total_postage, h.last_send_date,
           dense_rank() OVER (ORDER BY h.total_parcels DESC)
    FROM report.customer_parcel_history h
    WHERE h.total_parcels >= coalesce(p_min_parcels, 1)
    ORDER BY h.total_parcels DESC, h.total_postage DESC
    LIMIT coalesce(p_top_n, 10)
$$;

CREATE FUNCTION api.parcel_status_distribution()
RETURNS TABLE (status core.parcel_status, parcel_count bigint, share_percent numeric, avg_weight numeric)
LANGUAGE sql STABLE AS $$
    SELECT p.status, count(*), round(100.0 * count(*) / sum(count(*)) OVER (), 1), round(avg(p.weight), 3)
    FROM core.parcel p GROUP BY p.status ORDER BY 2 DESC
$$;

-- Delivered / returned / open per service, with a total row (ROLLUP).
CREATE FUNCTION api.delivery_success_rate(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS TABLE (service_type text, delivered bigint, returned bigint, open_count bigint, success_rate numeric)
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN grouping(s.service_type) = 1 THEN 'همه سرویس‌ها' ELSE s.service_type::text END,
           count(*) FILTER (WHERE s.status = 'تحویل‌شده'),
           count(*) FILTER (WHERE s.status = 'برگشتی'),
           count(*) FILTER (WHERE s.status IN ('ثبت‌شده', 'در حال ارسال')),
           round(100.0 * count(*) FILTER (WHERE s.status = 'تحویل‌شده')
                 / nullif(count(*) FILTER (WHERE s.status IN ('تحویل‌شده', 'برگشتی')), 0), 1)
    FROM util.parcels_by_status(NULL, p_from, p_to) s
    GROUP BY ROLLUP (s.service_type)
    ORDER BY grouping(s.service_type), s.service_type
$$;

CREATE FUNCTION api.dashboard_stats() RETURNS SETOF report.management_dashboard
LANGUAGE sql STABLE AS $$ SELECT * FROM report.management_dashboard $$;

-- What happened in one office on one day.
CREATE FUNCTION api.office_daily_report(p_office_id integer, p_report_date date DEFAULT NULL)
RETURNS TABLE (office_name text, report_date date, new_contracts bigint, collected numeric, deliveries bigint, keys_issued bigint)
LANGUAGE plpgsql STABLE AS $$
DECLARE v_day date := coalesce(p_report_date, current_date);
BEGIN
    SELECT o.office_name INTO office_name FROM core.post_office o WHERE o.office_id = p_office_id;
    IF NOT FOUND THEN PERFORM util.fail('BR574', 'اداره یافت نشد.'); END IF;
    report_date := v_day;
    SELECT count(*) INTO new_contracts FROM core.rental r WHERE r.office_id = p_office_id AND r.register_date = v_day;
    SELECT coalesce(sum(p.amount), 0) INTO collected FROM core.payment p JOIN core.rental r ON r.contract_no = p.contract_no
     WHERE r.office_id = p_office_id AND p.pay_date::date = v_day AND p.pay_status = 'موفق';
    SELECT count(*) INTO deliveries FROM core.parcel p WHERE p.office_id = p_office_id AND p.delivery_time::date = v_day;
    SELECT count(*) INTO keys_issued FROM core.box_key k WHERE k.office_id = p_office_id AND k.issue_date = v_day;
    RETURN NEXT;
END $$;

-- Province / region figures with subtotals (ROLLUP).
CREATE FUNCTION api.region_performance()
RETURNS TABLE (province_name text, region_name text, offices bigint, revenue numeric, deliveries bigint)
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN grouping(r.province_name) = 1 THEN 'کل کشور' ELSE r.province_name::text END,
           CASE WHEN grouping(r.region_name) = 1 AND grouping(r.province_name) = 0 THEN 'جمع استان'
                WHEN grouping(r.region_name) = 1 THEN '—' ELSE r.region_name::text END,
           count(DISTINCT o.office_id), coalesce(sum(p.revenue), 0)::numeric, coalesce(sum(p.deliveries), 0)::bigint
    FROM core.region r
    LEFT JOIN core.post_office o ON o.region_id = r.region_id
    LEFT JOIN report.office_performance p ON p.office_id = o.office_id
    GROUP BY ROLLUP (r.province_name, r.region_name)
    ORDER BY grouping(r.province_name), r.province_name, grouping(r.region_name), r.region_name
$$;

-- Office (rows) x month (columns) revenue of a year. The month columns are only known at run time,
-- so the query text is built with format(%I) and opened with OPEN … FOR EXECUTE (dynamic pivot).
CREATE FUNCTION api.monthly_revenue_pivot(p_year integer DEFAULT NULL)
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    v_year integer := coalesce(p_year, extract(year FROM current_date)::integer);
    v_cols text;
    c refcursor := 'درآمد ماهانه ادارات';
BEGIN
    SELECT string_agg(format('coalesce(sum(p.amount) FILTER (WHERE extract(month FROM p.pay_date) = %s), 0) AS %I',
                             m, 'ماه ' || lpad(m::text, 2, '0')), ', ' ORDER BY m)
      INTO v_cols
      FROM (SELECT DISTINCT extract(month FROM pay_date)::integer AS m FROM core.payment
             WHERE pay_status = 'موفق' AND extract(year FROM pay_date) = v_year) months;
    IF v_cols IS NULL THEN
        OPEN c FOR SELECT v_year AS report_year, 'در این سال پرداخت موفقی ثبت نشده است.' AS message;
    ELSE
        OPEN c FOR EXECUTE format(
            'SELECT o.office_name AS "اداره", %s, sum(p.amount) AS "جمع سال"
               FROM core.payment p
               JOIN core.rental r      ON r.contract_no = p.contract_no
               JOIN core.post_office o ON o.office_id = r.office_id
              WHERE p.pay_status = %L AND extract(year FROM p.pay_date) = $1
              GROUP BY o.office_name ORDER BY o.office_name', v_cols, 'موفق')
        USING v_year;
    END IF;
    RETURN NEXT c;
END $$;

CREATE FUNCTION api.parcel_weight_distribution()
RETURNS TABLE (bucket text, parcel_count bigint, avg_weight numeric)
LANGUAGE sql STABLE AS $$
    SELECT b.bucket, count(p.parcel_id), round(coalesce(avg(p.weight), 0), 3)
    FROM (VALUES (1, 'تا ۱۰۰ گرم', 0, 0.1), (2, '۱۰۰ گرم تا ۱ کیلو', 0.1, 1), (3, '۱ تا ۵ کیلو', 1, 5),
                 (4, '۵ تا ۱۰ کیلو', 5, 10), (5, 'بیش از ۱۰ کیلو', 10, NULL)) AS b(sort_order, bucket, min_w, max_w)
    LEFT JOIN core.parcel p ON p.weight > b.min_w AND (b.max_w IS NULL OR p.weight <= b.max_w)
    GROUP BY b.sort_order, b.bucket ORDER BY b.sort_order
$$;

CREATE FUNCTION api.top_routes(p_top_n integer DEFAULT 10)
RETURNS TABLE (sender_city text, receiver_city text, parcel_count bigint, delivered bigint, avg_delivery_hours numeric, route_rank bigint)
LANGUAGE sql STABLE AS $$
    SELECT r.sender_city::text, r.receiver_city::text, r.parcel_count, r.delivered, r.avg_delivery_hours,
           rank() OVER (ORDER BY r.parcel_count DESC)
    FROM report.parcel_routes r ORDER BY r.parcel_count DESC LIMIT coalesce(p_top_n, 10)
$$;

/* ===================================================================== H. Analyses */
-- Composite ranking: revenue, occupancy and deliveries each scored 0–100 and weighted.
CREATE FUNCTION api.rank_offices(p_revenue_weight numeric DEFAULT 0.5, p_occupancy_weight numeric DEFAULT 0.3,
                                 p_delivery_weight numeric DEFAULT 0.2)
RETURNS TABLE (office_id integer, office_name text, revenue numeric, occupancy numeric, deliveries bigint, score numeric, office_rank bigint)
LANGUAGE sql STABLE AS $$
    WITH base AS (
        SELECT p.office_id, p.office_name::text AS office_name, p.revenue, p.deliveries, coalesce(o.occupancy_percent, 0) AS occupancy
        FROM report.office_performance p JOIN report.office_box_occupancy o ON o.office_id = p.office_id
    ), scored AS (
        SELECT b.*,
               coalesce(100.0 * revenue / nullif(max(revenue) OVER (), 0), 0) * p_revenue_weight
             + occupancy * p_occupancy_weight
             + coalesce(100.0 * deliveries / nullif(max(deliveries) OVER (), 0), 0) * p_delivery_weight AS score
        FROM base b
    )
    SELECT office_id, office_name, revenue, occupancy, deliveries, round(score, 1), rank() OVER (ORDER BY score DESC)
    FROM scored ORDER BY 7
$$;

-- Two offices side by side (metrics as rows, from the multi-statement function util.office_statistics).
CREATE FUNCTION api.compare_offices(p_office_a integer, p_office_b integer)
RETURNS TABLE (metric text, office_a numeric, office_b numeric, difference numeric)
LANGUAGE sql STABLE AS $$
    SELECT a.metric, a.metric_value, b.metric_value, b.metric_value - a.metric_value
    FROM util.office_statistics(p_office_a) a JOIN util.office_statistics(p_office_b) b ON b.sort_order = a.sort_order
    ORDER BY a.sort_order
$$;

CREATE FUNCTION api.parcel_trend(p_months integer DEFAULT 12)
RETURNS TABLE (month_start date, parcel_count bigint, delivered bigint, previous_month bigint, change bigint,
               growth_percent numeric, moving_avg_3 numeric)
LANGUAGE sql STABLE AS $$
    SELECT s.month_start, s.parcel_count, s.delivered, s.previous_month, s.change,
           round(100.0 * s.change / nullif(s.previous_month, 0), 1),
           round(avg(s.parcel_count) OVER (ORDER BY s.month_start ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 1)
    FROM report.monthly_parcel_stats s
    WHERE s.month_start >= (date_trunc('month', current_date) - make_interval(months => coalesce(p_months, 12)))::date
    ORDER BY s.month_start
$$;

-- RFM segmentation: recency, frequency and monetary value scored 1–3 with ntile.
CREATE FUNCTION api.customer_segmentation()
RETURNS TABLE (customer_id integer, name text, customer_type core.customer_type, recency_days integer, frequency bigint,
               monetary numeric, r integer, f integer, m integer, segment text)
LANGUAGE sql STABLE AS $$
    WITH rfm AS (
        SELECT a.customer_id, a.name::text AS name, a.customer_type,
               (current_date - coalesce(a.last_activity::date, a.join_date)) AS recency_days,
               a.rental_count + a.parcel_count AS frequency, a.total_paid::numeric AS monetary
        FROM report.customer_activity a
    ), scored AS (
        SELECT rfm.*, ntile(3) OVER (ORDER BY recency_days DESC) AS r, ntile(3) OVER (ORDER BY frequency) AS f,
               ntile(3) OVER (ORDER BY monetary) AS m
        FROM rfm
    )
    SELECT customer_id, name, customer_type, recency_days, frequency, monetary, r, f, m,
           CASE WHEN r + f + m >= 8 THEN 'وفادار' WHEN r + f + m >= 6 THEN 'فعال'
                WHEN r = 1 THEN 'در معرض ریزش' ELSE 'کم‌فعالیت' END
    FROM scored ORDER BY r + f + m DESC, customer_id
$$;

CREATE FUNCTION api.parcel_sla_compliance()
RETURNS TABLE (service_type core.service_type, priority core.parcel_priority, delivered bigint, on_time bigint,
               compliance_percent numeric, sla_days integer, avg_hours numeric)
LANGUAGE sql STABLE AS $$
    SELECT d.service_type, d.priority, count(*), count(*) FILTER (WHERE d.sla_result = 'به‌موقع'),
           round(100.0 * count(*) FILTER (WHERE d.sla_result = 'به‌موقع') / count(*), 1),
           max(d.sla_days), round(avg(d.delivery_hours), 1)
    FROM report.delivered_parcels d GROUP BY d.service_type, d.priority ORDER BY 5
$$;

/* ===================================================================== I. Database maintenance */
-- History of one record from the audit log; status values read from the JSON with ->>.
CREATE FUNCTION api.audit_trail(p_table_name text, p_record_key text)
RETURNS TABLE (change_id bigint, changed_at timestamptz, changed_by text, action_name text, old_status text, new_status text,
               changed_fields jsonb, old_data jsonb, new_data jsonb)
LANGUAGE sql STABLE AS $$
    SELECT a.change_id, a.changed_at, a.changed_by, a.action_name,
           coalesce(a.old_data ->> 'status', a.old_data ->> 'contract_status', a.old_data ->> 'pay_status', a.old_data ->> 'follow_up_status'),
           coalesce(a.new_data ->> 'status', a.new_data ->> 'contract_status', a.new_data ->> 'pay_status', a.new_data ->> 'follow_up_status'),
           a.changed_fields, a.old_data, a.new_data
    FROM report.audit_log a
    WHERE a.table_name = p_table_name AND a.record_key = p_record_key
    ORDER BY a.change_id
$$;

-- Inconsistencies that constraints alone do not catch (or that older data may hold): a summary and the list.
CREATE FUNCTION api.data_quality_check()
RETURNS SETOF refcursor
LANGUAGE plpgsql AS $$
DECLARE
    c1 refcursor := 'خلاصه مشکلات';
    c2 refcursor := 'فهرست مشکلات';
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS tmp_quality_issues (check_name text, record_key text, detail text) ON COMMIT DROP;
    TRUNCATE tmp_quality_issues;
    INSERT INTO tmp_quality_issues
    SELECT 'مشتری بدون زیرنوع', c.customer_id::text, c.name FROM core.customer c
     WHERE NOT EXISTS (SELECT 1 FROM core.individual_customer i WHERE i.customer_id = c.customer_id)
       AND NOT EXISTS (SELECT 1 FROM core.organization_customer o WHERE o.customer_id = c.customer_id)
    UNION ALL
    SELECT 'مرسوله بدون نوع (نامه/بسته)', p.parcel_id, p.receiver_name FROM core.parcel p
     WHERE NOT EXISTS (SELECT 1 FROM core.letter l WHERE l.parcel_id = p.parcel_id)
       AND NOT EXISTS (SELECT 1 FROM core.package k WHERE k.parcel_id = p.parcel_id)
    UNION ALL
    SELECT 'مرسوله بدون رویداد رهگیری', p.parcel_id, p.status::text FROM core.parcel p
     WHERE NOT EXISTS (SELECT 1 FROM core.tracking_event t WHERE t.parcel_id = p.parcel_id)
    UNION ALL
    SELECT 'وضعیت صندوق ناسازگار با قرارداد', b.office_id || '-' || b.box_no, b.status::text FROM core.po_box b
     WHERE b.status <> 'خراب'
       AND (b.status = 'اجاره‌شده') <> EXISTS (SELECT 1 FROM core.rental r WHERE r.office_id = b.office_id AND r.box_no = b.box_no
                                                                          AND r.contract_status = 'فعال')
    UNION ALL
    SELECT 'قرارداد فعال سررسیدگذشته', o.contract_no::text, o.end_date::text FROM report.overdue_rentals o
    UNION ALL
    SELECT 'کلید نزد مشتری بدون قرارداد فعال', k.office_id || '-' || k.box_no || '-' || k.key_no, k.serial_no FROM core.box_key k
     WHERE k.status = 'نزد مشتری'
       AND NOT EXISTS (SELECT 1 FROM core.rental r WHERE r.office_id = k.office_id AND r.box_no = k.box_no AND r.contract_status = 'فعال')
    UNION ALL
    SELECT 'اداره بدون مدیر', o.office_id::text, o.office_name FROM core.post_office o WHERE o.manager_id IS NULL
    UNION ALL
    SELECT 'خودروی فعال با بیمه منقضی', v.plate_no, v.insurance_expiry::text FROM core.vehicle v
     WHERE v.status = 'فعال' AND v.insurance_expiry < current_date;

    OPEN c1 FOR SELECT check_name, count(*) AS issues FROM tmp_quality_issues GROUP BY check_name ORDER BY 2 DESC;
    RETURN NEXT c1;
    OPEN c2 FOR SELECT check_name, record_key, detail FROM tmp_quality_issues ORDER BY check_name, record_key;
    RETURN NEXT c2;
END $$;

-- Object inventory of this project's schemas, from pg_catalog.
CREATE FUNCTION api.database_object_inventory()
RETURNS TABLE (object_type text, object_count bigint)
LANGUAGE sql STABLE AS $$
    WITH ns AS (SELECT oid FROM pg_namespace WHERE nspname IN ('core', 'audit', 'util', 'report', 'rules', 'api'))
    SELECT 'جدول', count(*) FROM pg_class WHERE relkind = 'r' AND relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'نما', count(*) FROM pg_class WHERE relkind = 'v' AND relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'نمای مادی (materialized view)', count(*) FROM pg_class WHERE relkind = 'm' AND relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'رویه (procedure)', count(*) FROM pg_proc WHERE prokind = 'p' AND pronamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تابع اسکالر', count(*) FROM pg_proc WHERE prokind = 'f' AND NOT proretset
                     AND prorettype NOT IN ('trigger'::regtype, 'refcursor'::regtype) AND pronamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تابع جدولی', count(*) FROM pg_proc WHERE prokind = 'f' AND proretset
                     AND prorettype <> 'refcursor'::regtype AND pronamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تابع با چند خروجی (refcursor)', count(*) FROM pg_proc WHERE prorettype = 'refcursor'::regtype
                     AND pronamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تابع تریگر', count(*) FROM pg_proc WHERE prorettype = 'trigger'::regtype AND pronamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تریگر (AFTER/BEFORE)', count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
                     WHERE NOT t.tgisinternal AND c.relkind = 'r' AND c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تریگر INSTEAD OF', count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
                     WHERE NOT t.tgisinternal AND c.relkind = 'v' AND c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'تریگر محدودیتی (CONSTRAINT TRIGGER)', count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
                     WHERE t.tgconstraint <> 0 AND NOT t.tgisinternal AND c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'نوع شمارشی (ENUM)', count(*) FROM pg_type WHERE typtype = 'e' AND typnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'دامنه (DOMAIN)', count(*) FROM pg_type WHERE typtype = 'd' AND typnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'ستون با نوع دامنه', count(*) FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
                     JOIN pg_type t ON t.oid = a.atttypid
                     WHERE t.typtype = 'd' AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
                       AND c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'ستون محاسبه‌شده (GENERATED)', count(*) FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
                     WHERE a.attgenerated <> '' AND c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'کلید اصلی', count(*) FROM pg_constraint WHERE contype = 'p' AND connamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'قید یکتایی', count(*) FROM pg_constraint WHERE contype = 'u' AND connamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'کلید خارجی', count(*) FROM pg_constraint WHERE contype = 'f' AND connamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'قید CHECK (جدول و دامنه)', count(*) FROM pg_constraint WHERE contype = 'c' AND connamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'قید EXCLUDE', count(*) FROM pg_constraint WHERE contype = 'x' AND connamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'مقدار پیش‌فرض ستون', count(*) FROM pg_attrdef d JOIN pg_class c ON c.oid = d.adrelid
                     WHERE c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'نمایه (غیر از کلید اصلی)', count(*) FROM pg_index i JOIN pg_class c ON c.oid = i.indrelid
                     WHERE NOT i.indisprimary AND c.relnamespace IN (SELECT oid FROM ns)
    UNION ALL SELECT 'دنباله (SEQUENCE)', count(*) FROM pg_class WHERE relkind = 'S' AND relnamespace IN (SELECT oid FROM ns)
$$;

COMMIT;
\echo '06_api_reports.sql applied.'
