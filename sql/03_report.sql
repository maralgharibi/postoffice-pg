-- PostOfficeDB on PostgreSQL — 03: report views (schema report).
-- Re-runnable: the schema is dropped and rebuilt (views hold no data).
-- PostgreSQL techniques used here instead of the T-SQL ones:
--   FILTER (WHERE …) instead of PIVOT / CASE-sums, DISTINCT ON instead of ROW_NUMBER() = 1,
--   LEFT JOIN LATERAL instead of OUTER APPLY, GREATEST() instead of MAX over VALUES,
--   WITH RECURSIVE … SEARCH DEPTH FIRST instead of a sort key built by hand.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS report CASCADE;
CREATE SCHEMA report;
COMMENT ON SCHEMA report IS 'نماهای گزارشی';

/* ===================================================================== 1. Base views of the original design */
CREATE VIEW report.employee AS
SELECT e.*, util.age_years(e.birth_date) AS age, util.age_years(e.hire_date) AS work_experience
FROM core.employee e;

CREATE VIEW report.individual_customer AS
SELECT i.*, util.age_years(i.birth_date) AS age FROM core.individual_customer i;

CREATE VIEW report.rental AS
SELECT r.*, r.end_date - r.start_date AS duration_days FROM core.rental r;

CREATE VIEW report.po_box AS
SELECT b.*, t.box_size AS size, t.annual_fee FROM core.po_box b JOIN core.tariff t ON t.tariff_id = b.tariff_id;

CREATE VIEW report.post_office_stats AS
SELECT o.office_id, o.office_name,
       (SELECT count(*) FROM core.po_box b WHERE b.office_id = o.office_id)   AS box_count,
       (SELECT count(*) FROM core.employee e WHERE e.office_id = o.office_id) AS employee_count
FROM core.post_office o;

CREATE VIEW report.region_stats AS
SELECT r.region_id, r.region_name, count(o.office_id) AS office_count
FROM core.region r LEFT JOIN core.post_office o ON o.region_id = r.region_id
GROUP BY r.region_id, r.region_name;

CREATE VIEW report.mailman AS
SELECT m.*, (SELECT count(*) FROM core.parcel p WHERE p.mailman_id = m.emp_id) AS delivery_count
FROM core.mailman m;

CREATE VIEW report.customer AS
SELECT c.*, (SELECT count(*) FROM core.parcel p WHERE p.sender_id = c.customer_id) AS parcel_count
FROM core.customer c;

CREATE VIEW report.package AS
SELECT pk.parcel_id, pk.content, pk.length, pk.width, pk.height, pk.is_fragile, pk.packaging_type,
       pk.volume_cm3 AS volume, round(pk.volume_cm3 / 5000.0, 2) AS volumetric_weight
FROM core.package pk;

CREATE VIEW report.available_boxes AS
SELECT * FROM report.po_box WHERE status = 'آزاد';

CREATE VIEW report.active_rentals AS
SELECT * FROM report.rental WHERE contract_status = 'فعال';

CREATE VIEW report.rental_balance AS
SELECT r.contract_no, r.customer_id, r.contract_amount, coalesce(p.paid, 0) AS paid,
       r.contract_amount - coalesce(p.paid, 0) AS balance
FROM core.rental r
LEFT JOIN (SELECT contract_no, sum(amount) AS paid FROM core.payment WHERE pay_status = 'موفق' GROUP BY contract_no) p
       ON p.contract_no = r.contract_no;

CREATE VIEW report.overdue_rentals AS
SELECT * FROM report.active_rentals WHERE end_date < current_date;

CREATE VIEW report.parcel_details AS
SELECT p.*, c.name AS sender_name FROM core.parcel p JOIN core.customer c ON c.customer_id = p.sender_id;

-- The last event of every parcel: DISTINCT ON keeps the first row of each parcel in ORDER BY order.
CREATE VIEW report.latest_tracking AS
SELECT DISTINCT ON (t.parcel_id) t.parcel_id, t.event_no, t.event_at, t.status, t.location, t.description
FROM core.tracking_event t
ORDER BY t.parcel_id, t.event_no DESC;

CREATE VIEW report.open_complaints AS
SELECT * FROM core.complaint WHERE follow_up_status <> 'بسته';

CREATE VIEW report.office_employees AS
SELECT e.emp_id, e.first_name, e.last_name, e.position, o.office_id, o.office_name
FROM core.employee e JOIN core.post_office o ON o.office_id = e.office_id;

-- Every office appears, with 0 revenue when it has no payment.
CREATE VIEW report.office_revenue AS
SELECT o.office_id, o.office_name, coalesce(sum(p.amount), 0) AS revenue, count(p.tracking_code) AS payment_count
FROM core.post_office o
LEFT JOIN core.rental r  ON r.office_id = o.office_id
LEFT JOIN core.payment p ON p.contract_no = r.contract_no AND p.pay_status = 'موفق'
GROUP BY o.office_id, o.office_name;

CREATE VIEW report.expiring_insurance AS
SELECT * FROM core.vehicle WHERE insurance_expiry <= current_date + 30;

CREATE VIEW report.customer_details AS
SELECT c.*, i.national_id, o.company_name, o.national_company_id
FROM core.customer c
LEFT JOIN core.individual_customer i   ON i.customer_id = c.customer_id
LEFT JOIN core.organization_customer o ON o.customer_id = c.customer_id;

/* ===================================================================== 2. Audit, occupancy, rankings */
CREATE VIEW report.audit_log AS
SELECT change_id, table_name,
       CASE action WHEN 'I' THEN 'درج' WHEN 'U' THEN 'ویرایش' ELSE 'حذف' END AS action_name,
       record_key, changed_at, changed_by, client_addr,
       -- Only the columns that changed (jsonb difference), easier to read than two whole rows.
       (SELECT jsonb_object_agg(n.key, n.value) FROM jsonb_each(new_data) n
         WHERE old_data IS NULL OR NOT old_data @> jsonb_build_object(n.key, n.value)) AS changed_fields,
       old_data, new_data
FROM audit.change_log;

-- Pivot with FILTER: boxes per status for each office, plus occupancy percent.
CREATE VIEW report.office_box_occupancy AS
SELECT o.office_id, o.office_name, o.box_capacity,
       count(b.box_no) FILTER (WHERE b.status = 'آزاد')      AS free_boxes,
       count(b.box_no) FILTER (WHERE b.status = 'اجاره‌شده') AS rented_boxes,
       count(b.box_no) FILTER (WHERE b.status = 'خراب')      AS broken_boxes,
       count(b.box_no)                                       AS total_boxes,
       round(100.0 * count(b.box_no) FILTER (WHERE b.status = 'اجاره‌شده') / nullif(count(b.box_no), 0), 1) AS occupancy_percent
FROM core.post_office o LEFT JOIN core.po_box b ON b.office_id = o.office_id
GROUP BY o.office_id, o.office_name, o.box_capacity;

CREATE VIEW report.customer_payment_ranking AS
WITH paid AS (
    SELECT c.customer_id, c.name, c.customer_type,
           count(DISTINCT r.contract_no) AS contract_count, coalesce(sum(p.amount), 0) AS total_paid
    FROM core.customer c
    LEFT JOIN core.rental r  ON r.customer_id = c.customer_id
    LEFT JOIN core.payment p ON p.contract_no = r.contract_no AND p.pay_status = 'موفق'
    GROUP BY c.customer_id, c.name, c.customer_type
)
SELECT customer_id, name, customer_type, contract_count, total_paid,
       rank() OVER (ORDER BY total_paid DESC)                            AS payment_rank,
       rank() OVER (PARTITION BY customer_type ORDER BY total_paid DESC) AS rank_in_type,
       round(100.0 * total_paid / nullif(sum(total_paid) OVER (), 0), 1) AS share_percent,
       ntile(4) OVER (ORDER BY total_paid DESC)                          AS quartile
FROM paid;

CREATE VIEW report.monthly_revenue AS
WITH m AS (
    SELECT date_trunc('month', pay_date)::date AS month_start, count(*) AS payment_count, sum(amount) AS revenue
    FROM core.payment WHERE pay_status = 'موفق'
    GROUP BY 1
)
SELECT month_start, payment_count, revenue,
       sum(revenue) OVER w_run AS running_total,
       lag(revenue) OVER w     AS previous_month,
       round(100.0 * (revenue - lag(revenue) OVER w) / nullif(lag(revenue) OVER w, 0), 1) AS growth_percent
FROM m
WINDOW w AS (ORDER BY month_start), w_run AS (ORDER BY month_start ROWS UNBOUNDED PRECEDING);

CREATE VIEW report.mailman_performance AS
SELECT m.emp_id, e.first_name || ' ' || e.last_name AS mailman_name, m.delivery_area, m.plate_no,
       count(p.parcel_id) AS delivered_count,
       round(avg(util.delivery_hours(p.register_date, p.delivery_time)), 1) AS avg_delivery_hours,
       max(p.delivery_time) AS last_delivery
FROM core.mailman m
JOIN core.employee e ON e.emp_id = m.emp_id
LEFT JOIN core.parcel p ON p.mailman_id = m.emp_id AND p.status = 'تحویل‌شده'
GROUP BY m.emp_id, e.first_name, e.last_name, m.delivery_area, m.plate_no;

CREATE VIEW report.parcel_status_summary AS
SELECT service_type, count(*) AS total,
       count(*) FILTER (WHERE status = 'ثبت‌شده')      AS registered,
       count(*) FILTER (WHERE status = 'در حال ارسال') AS in_transit,
       count(*) FILTER (WHERE status = 'تحویل‌شده')    AS delivered,
       count(*) FILTER (WHERE status = 'برگشتی')       AS returned,
       round(sum(weight), 3) AS total_weight
FROM core.parcel GROUP BY service_type;

-- Each customer's most recent parcel (LATERAL + LIMIT 1).
CREATE VIEW report.customer_last_parcel AS
SELECT c.customer_id, c.name, c.customer_type, lp.parcel_id, lp.send_date, lp.status, lp.receiver_name
FROM core.customer c
LEFT JOIN LATERAL (
    SELECT p.parcel_id, p.send_date, p.status, p.receiver_name
    FROM core.parcel p WHERE p.sender_id = c.customer_id
    ORDER BY p.register_date DESC LIMIT 1
) lp ON true;

/* ===================================================================== 3. Management reports */
-- Everything about a parcel in one row (9-way join).
CREATE VIEW report.parcel_full_details AS
SELECT p.parcel_id, p.status, p.service_type, p.priority, p.weight, p.declared_value, p.send_date, p.register_date,
       CASE WHEN l.parcel_id IS NOT NULL THEN 'نامه' WHEN k.parcel_id IS NOT NULL THEN 'بسته' ELSE 'نامشخص' END AS parcel_kind,
       c.customer_id AS sender_id, c.name AS sender_name, sa.city AS sender_city,
       p.receiver_name, p.receiver_phone, p.receiver_postal_code, ra.city AS receiver_city,
       util.parcel_postage(p.weight, p.service_type, p.priority, p.declared_value) AS postage,
       util.parcel_sla_days(p.service_type, p.priority) AS sla_days,
       p.delivery_time, p.received_by, e.first_name || ' ' || e.last_name AS mailman_name,
       o.office_name AS delivery_office, p.box_no,
       util.delivery_hours(p.register_date, p.delivery_time) AS delivery_hours,
       lt.status AS last_event, lt.event_at AS last_event_at
FROM core.parcel p
JOIN core.customer c             ON c.customer_id = p.sender_id
LEFT JOIN core.postal_address sa ON sa.postal_code = c.postal_code
LEFT JOIN core.postal_address ra ON ra.postal_code = p.receiver_postal_code
LEFT JOIN core.letter l          ON l.parcel_id = p.parcel_id
LEFT JOIN core.package k         ON k.parcel_id = p.parcel_id
LEFT JOIN core.employee e        ON e.emp_id = p.mailman_id
LEFT JOIN core.post_office o     ON o.office_id = p.office_id
LEFT JOIN report.latest_tracking lt ON lt.parcel_id = p.parcel_id;

CREATE VIEW report.undelivered_parcels AS
SELECT p.parcel_id, p.status, p.service_type, p.priority, c.name AS sender_name, p.receiver_name, p.register_date,
       (current_date - p.register_date::date) AS age_days,
       util.parcel_sla_days(p.service_type, p.priority) AS sla_days,
       util.is_parcel_delayed(p.register_date, p.service_type, p.priority, p.status, p.delivery_time) AS is_delayed
FROM core.parcel p JOIN core.customer c ON c.customer_id = p.sender_id
WHERE p.status IN ('ثبت‌شده', 'در حال ارسال');

CREATE VIEW report.delayed_parcels AS
SELECT parcel_id, status, service_type, priority, sender_name, receiver_name, register_date, age_days, sla_days,
       age_days - sla_days AS days_overdue
FROM report.undelivered_parcels
WHERE is_delayed;

CREATE VIEW report.delivered_parcels AS
SELECT p.parcel_id, p.service_type, p.priority, c.name AS sender_name, p.receiver_name,
       e.first_name || ' ' || e.last_name AS mailman_name, o.office_name AS delivery_office,
       p.register_date, p.delivery_time, util.delivery_hours(p.register_date, p.delivery_time) AS delivery_hours,
       util.parcel_sla_days(p.service_type, p.priority) AS sla_days,
       CASE WHEN util.is_parcel_delayed(p.register_date, p.service_type, p.priority, p.status, p.delivery_time)
            THEN 'با تأخیر' ELSE 'به‌موقع' END AS sla_result
FROM core.parcel p
JOIN core.customer c    ON c.customer_id = p.sender_id
JOIN core.employee e    ON e.emp_id = p.mailman_id
JOIN core.post_office o ON o.office_id = p.office_id
WHERE p.status = 'تحویل‌شده';

CREATE VIEW report.customer_parcel_history AS
SELECT c.customer_id, c.name, c.customer_type,
       count(p.parcel_id) AS total_parcels,
       count(*) FILTER (WHERE p.status = 'تحویل‌شده') AS delivered,
       count(*) FILTER (WHERE p.status IN ('ثبت‌شده', 'در حال ارسال')) AS in_progress,
       count(*) FILTER (WHERE p.status = 'برگشتی') AS returned,
       round(coalesce(sum(p.weight), 0), 3) AS total_weight,
       coalesce(sum(util.parcel_postage(p.weight, p.service_type, p.priority, p.declared_value)), 0) AS total_postage,
       min(p.send_date) AS first_send_date, max(p.send_date) AS last_send_date
FROM core.customer c LEFT JOIN core.parcel p ON p.sender_id = c.customer_id
GROUP BY c.customer_id, c.name, c.customer_type;

CREATE VIEW report.customer_activity AS
SELECT c.customer_id, c.name, c.customer_type, c.join_date,
       (SELECT count(*) FROM core.rental r WHERE r.customer_id = c.customer_id) AS rental_count,
       (SELECT count(*) FROM core.rental r WHERE r.customer_id = c.customer_id AND r.contract_status = 'فعال') AS active_rentals,
       util.customer_parcel_count(c.customer_id) AS parcel_count,
       (SELECT coalesce(sum(p.amount), 0) FROM core.payment p JOIN core.rental r ON r.contract_no = p.contract_no
         WHERE r.customer_id = c.customer_id AND p.pay_status = 'موفق') AS total_paid,
       (SELECT count(*) FROM core.complaint x WHERE x.customer_id = c.customer_id) AS complaint_count,
       greatest((SELECT max(p.register_date) FROM core.parcel p WHERE p.sender_id = c.customer_id),
                (SELECT max(p.pay_date) FROM core.payment p JOIN core.rental r ON r.contract_no = p.contract_no
                  WHERE r.customer_id = c.customer_id),
                (SELECT max(x.register_date) FROM core.complaint x WHERE x.customer_id = c.customer_id)) AS last_activity
FROM core.customer c;

CREATE VIEW report.frequent_customers AS
SELECT c.customer_id, c.name, c.customer_type, count(*) AS parcel_count,
       round(sum(p.weight), 3) AS total_weight, max(p.send_date) AS last_send_date,
       rank() OVER (ORDER BY count(*) DESC) AS parcel_rank
FROM core.parcel p JOIN core.customer c ON c.customer_id = p.sender_id
GROUP BY c.customer_id, c.name, c.customer_type
HAVING count(*) >= 2;

CREATE VIEW report.office_performance AS
WITH s AS (
    SELECT o.office_id, o.office_name, o.office_type,
           util.office_revenue(o.office_id) AS revenue,
           (SELECT count(*) FROM core.employee e WHERE e.office_id = o.office_id) AS employees,
           (SELECT count(*) FROM core.po_box b WHERE b.office_id = o.office_id) AS boxes,
           (SELECT count(*) FROM core.rental r WHERE r.office_id = o.office_id AND r.contract_status = 'فعال') AS active_rentals,
           (SELECT count(*) FROM core.parcel p WHERE p.office_id = o.office_id AND p.status = 'تحویل‌شده') AS deliveries
    FROM core.post_office o
)
SELECT office_id, office_name, office_type, revenue, employees, boxes, active_rentals, deliveries,
       round(revenue / nullif(employees, 0), 0) AS revenue_per_employee,
       rank() OVER (ORDER BY revenue DESC)    AS revenue_rank,
       rank() OVER (ORDER BY deliveries DESC) AS delivery_rank
FROM s;

CREATE VIEW report.employee_directory AS
SELECT e.emp_id, e.first_name || ' ' || e.last_name AS full_name, e.national_id, e.position, o.office_name,
       CASE WHEN m.emp_id IS NOT NULL THEN 'مدیر' WHEN c.emp_id IS NOT NULL THEN 'متصدی باجه'
            WHEN mm.emp_id IS NOT NULL THEN 'نامه‌رسان' ELSE 'سایر' END AS role_name,
       s.first_name || ' ' || s.last_name AS supervisor_name,
       e.salary, e.hire_date, util.age_years(e.birth_date) AS age, util.age_years(e.hire_date) AS years_of_service,
       (SELECT string_agg(ph.phone, '، ' ORDER BY ph.phone) FROM core.employee_phone ph WHERE ph.emp_id = e.emp_id) AS phones
FROM core.employee e
JOIN core.post_office o  ON o.office_id = e.office_id
LEFT JOIN core.manager m ON m.emp_id = e.emp_id
LEFT JOIN core.clerk c   ON c.emp_id = e.emp_id
LEFT JOIN core.mailman mm ON mm.emp_id = e.emp_id
LEFT JOIN core.employee s ON s.emp_id = e.supervisor_id;

CREATE VIEW report.clerk_performance AS
SELECT c.emp_id, e.first_name || ' ' || e.last_name AS clerk_name, o.office_name, c.counter_no, c.work_shift,
       count(r.contract_no) AS contracts_registered,
       coalesce(sum(r.contract_amount), 0) AS contract_value,
       count(*) FILTER (WHERE r.contract_status = 'فعال') AS active_contracts,
       rank() OVER (PARTITION BY o.office_id ORDER BY count(r.contract_no) DESC) AS rank_in_office
FROM core.clerk c
JOIN core.employee e    ON e.emp_id = c.emp_id
JOIN core.post_office o ON o.office_id = e.office_id
LEFT JOIN core.rental r ON r.clerk_id = c.emp_id
GROUP BY c.emp_id, e.first_name, e.last_name, o.office_id, o.office_name, c.counter_no, c.work_shift;

CREATE VIEW report.parcel_service_usage AS
SELECT service_type, count(*) AS parcel_count,
       round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS share_percent,
       round(avg(weight), 3) AS avg_weight,
       sum(declared_value) AS total_declared_value,
       sum(util.parcel_postage(weight, service_type, priority, declared_value)) AS total_postage,
       rank() OVER (ORDER BY count(*) DESC) AS popularity_rank
FROM core.parcel GROUP BY service_type;

CREATE VIEW report.daily_parcel_stats AS
SELECT p.send_date, count(*) AS parcel_count,
       count(l.parcel_id) AS letters, count(k.parcel_id) AS packages,
       count(*) FILTER (WHERE p.priority = 'فوری') AS urgent,
       round(sum(p.weight), 3) AS total_weight
FROM core.parcel p
LEFT JOIN core.letter l  ON l.parcel_id = p.parcel_id
LEFT JOIN core.package k ON k.parcel_id = p.parcel_id
GROUP BY p.send_date;

CREATE VIEW report.monthly_parcel_stats AS
WITH m AS (
    SELECT date_trunc('month', send_date)::date AS month_start, count(*) AS parcel_count,
           count(*) FILTER (WHERE status = 'تحویل‌شده') AS delivered
    FROM core.parcel GROUP BY 1
)
SELECT month_start, parcel_count, delivered,
       lag(parcel_count) OVER w AS previous_month,
       parcel_count - lag(parcel_count) OVER w AS change,
       sum(parcel_count) OVER (ORDER BY month_start ROWS UNBOUNDED PRECEDING) AS running_total
FROM m WINDOW w AS (ORDER BY month_start);

CREATE VIEW report.payment_summary_by_contract AS
SELECT r.contract_no, c.name AS customer_name, r.contract_status, r.contract_amount,
       count(p.tracking_code) AS payment_count,
       count(*) FILTER (WHERE p.pay_status = 'موفق')     AS successful,
       count(*) FILTER (WHERE p.pay_status = 'ناموفق')   AS failed,
       count(*) FILTER (WHERE p.pay_status = 'در انتظار') AS pending,
       coalesce(sum(p.amount) FILTER (WHERE p.pay_status = 'موفق'), 0) AS paid_amount,
       r.contract_amount - coalesce(sum(p.amount) FILTER (WHERE p.pay_status = 'موفق'), 0) AS balance,
       max(p.pay_date) AS last_pay_date
FROM core.rental r
JOIN core.customer c ON c.customer_id = r.customer_id
LEFT JOIN core.payment p ON p.contract_no = r.contract_no
GROUP BY r.contract_no, c.name, r.contract_status, r.contract_amount;

CREATE VIEW report.payment_method_stats AS
SELECT method, count(*) AS payment_count,
       count(*) FILTER (WHERE pay_status = 'موفق') AS successful,
       round(100.0 * count(*) FILTER (WHERE pay_status = 'موفق') / count(*), 1) AS success_rate,
       coalesce(sum(amount) FILTER (WHERE pay_status = 'موفق'), 0) AS successful_amount,
       round(avg(amount) FILTER (WHERE pay_status = 'موفق'), 0) AS avg_amount,
       round(100.0 * coalesce(sum(amount) FILTER (WHERE pay_status = 'موفق'), 0)
             / nullif(sum(sum(amount) FILTER (WHERE pay_status = 'موفق')) OVER (), 0), 1) AS share_percent
FROM core.payment GROUP BY method;

CREATE VIEW report.unpaid_rentals AS
SELECT r.contract_no, c.name AS customer_name,
       (SELECT min(ph.phone) FROM core.customer_phone ph WHERE ph.customer_id = c.customer_id) AS phone,
       o.office_name, r.box_no, r.end_date, r.end_date - current_date AS days_to_end,
       b.contract_amount, b.paid, b.balance,
       round(100.0 * b.paid / nullif(b.contract_amount, 0), 1) AS paid_percent
FROM core.rental r
JOIN report.rental_balance b ON b.contract_no = r.contract_no
JOIN core.customer c         ON c.customer_id = r.customer_id
JOIN core.post_office o      ON o.office_id = r.office_id
WHERE r.contract_status = 'فعال' AND b.balance > 0;

CREATE VIEW report.rentals_expiring_soon AS
SELECT r.contract_no, c.name AS customer_name, c.email, o.office_name, r.box_no, r.end_date,
       r.end_date - current_date AS days_left
FROM core.rental r
JOIN core.customer c    ON c.customer_id = r.customer_id
JOIN core.post_office o ON o.office_id = r.office_id
WHERE r.contract_status = 'فعال' AND r.end_date BETWEEN current_date AND current_date + 30;

CREATE VIEW report.box_rental_history AS
SELECT o.office_name, r.office_id, r.box_no, r.contract_no, c.name AS customer_name, r.start_date, r.end_date, r.contract_status,
       row_number() OVER w AS contract_seq,
       lead(r.start_date) OVER w AS next_contract_start
FROM core.rental r
JOIN core.customer c    ON c.customer_id = r.customer_id
JOIN core.post_office o ON o.office_id = r.office_id
WINDOW w AS (PARTITION BY r.office_id, r.box_no ORDER BY r.start_date);

CREATE VIEW report.tariff_effective_fee AS
SELECT t.tariff_id, t.title, t.box_size, t.annual_fee, t.discount_percent, t.deposit,
       round(t.annual_fee * (1 - t.discount_percent / 100.0), 0) AS discounted_annual_fee,
       util.box_fee(t.tariff_id) AS first_year_total,
       CASE WHEN daterange(t.valid_from, t.valid_to, '[]') @> current_date THEN 'جاری' ELSE 'غیرجاری' END AS validity,
       (SELECT count(*) FROM core.po_box b WHERE b.tariff_id = t.tariff_id) AS box_count
FROM core.tariff t;

CREATE VIEW report.key_status_summary AS
SELECT o.office_id, o.office_name, count(k.key_no) AS total_keys,
       count(*) FILTER (WHERE k.status = 'نزد مشتری') AS with_customer,
       count(*) FILTER (WHERE k.status = 'نزد اداره') AS at_office,
       count(*) FILTER (WHERE k.status = 'مفقود')     AS lost,
       count(*) FILTER (WHERE k.key_type = 'یدک')     AS spare_keys
FROM core.post_office o LEFT JOIN core.box_key k ON k.office_id = o.office_id
GROUP BY o.office_id, o.office_name;

CREATE VIEW report.vehicle_fleet_status AS
SELECT v.plate_no, v.model, vm.vehicle_type, vm.capacity, v.status, v.mileage, v.insurance_expiry,
       v.insurance_expiry - current_date AS insurance_days_left,
       e.first_name || ' ' || e.last_name AS mailman_name, m.vehicle_assign_date,
       v.mileage - m.start_km AS km_since_assignment
FROM core.vehicle v
JOIN core.vehicle_model vm ON vm.model = v.model
LEFT JOIN core.mailman m   ON m.plate_no = v.plate_no
LEFT JOIN core.employee e  ON e.emp_id = m.emp_id;

CREATE VIEW report.complaint_statistics AS
SELECT channel, priority, count(*) AS total,
       count(*) FILTER (WHERE follow_up_status = 'باز')          AS open_count,
       count(*) FILTER (WHERE follow_up_status = 'در حال بررسی') AS in_review,
       count(*) FILTER (WHERE follow_up_status = 'بسته')         AS closed,
       round(avg(extract(epoch FROM response_date - register_date) / 3600.0)::numeric, 1) AS avg_response_hours
FROM core.complaint GROUP BY channel, priority;

CREATE VIEW report.complaint_details AS
SELECT x.complaint_id, x.subject, x.priority, x.follow_up_status, x.channel, c.name AS customer_name,
       x.parcel_id, p.status AS parcel_status, x.register_date,
       (coalesce(x.response_date, localtimestamp)::date - x.register_date::date) AS age_days,
       util.delivery_hours(x.register_date, x.response_date) AS response_hours
FROM core.complaint x
JOIN core.customer c   ON c.customer_id = x.customer_id
LEFT JOIN core.parcel p ON p.parcel_id = x.parcel_id;

CREATE VIEW report.tracking_timeline AS
SELECT parcel_id, event_no, event_at, status, location,
       round(extract(epoch FROM event_at - lag(event_at) OVER w) / 60.0)::integer AS minutes_since_previous,
       count(*) OVER (PARTITION BY parcel_id) AS events_for_parcel
FROM core.tracking_event
WINDOW w AS (PARTITION BY parcel_id ORDER BY event_no);

CREATE VIEW report.province_summary AS
SELECT pr.province_name, pr.area_code,
       count(DISTINCT r.region_id) AS regions,
       count(DISTINCT o.office_id) AS offices,
       (SELECT count(*) FROM core.employee e JOIN core.post_office o2 ON o2.office_id = e.office_id
          JOIN core.region r2 ON r2.region_id = o2.region_id WHERE r2.province_name = pr.province_name) AS employees,
       (SELECT count(*) FROM core.po_box b JOIN core.post_office o2 ON o2.office_id = b.office_id
          JOIN core.region r2 ON r2.region_id = o2.region_id WHERE r2.province_name = pr.province_name) AS boxes
FROM core.province pr
LEFT JOIN core.region r      ON r.province_name = pr.province_name
LEFT JOIN core.post_office o ON o.region_id = r.region_id
GROUP BY pr.province_name, pr.area_code;

-- Salary statistics per office and position; the median is an ordered-set aggregate.
CREATE VIEW report.employee_salary_stats AS
SELECT o.office_name, e.position,
       count(*) AS headcount,
       round(avg(e.salary), 0) AS avg_salary,
       min(e.salary) AS min_salary, max(e.salary) AS max_salary,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY e.salary)::numeric, 0) AS median_salary,
       round(sum(sum(e.salary)) OVER (PARTITION BY o.office_id) / sum(count(*)) OVER (PARTITION BY o.office_id), 0) AS office_avg_salary
FROM core.employee e JOIN core.post_office o ON o.office_id = e.office_id
GROUP BY o.office_id, o.office_name, e.position;

-- Supervision tree; SEARCH DEPTH FIRST gives the display order without building a sort key by hand.
CREATE VIEW report.supervision_tree AS
WITH RECURSIVE tree AS (
    SELECT emp_id, supervisor_id, first_name || ' ' || last_name AS full_name, position, 0 AS depth,
           (first_name || ' ' || last_name)::text AS chain_path
    FROM core.employee WHERE supervisor_id IS NULL
    UNION ALL
    SELECT e.emp_id, e.supervisor_id, e.first_name || ' ' || e.last_name, e.position, t.depth + 1,
           t.chain_path || ' › ' || e.first_name || ' ' || e.last_name
    FROM core.employee e JOIN tree t ON e.supervisor_id = t.emp_id
) SEARCH DEPTH FIRST BY full_name SET sort_key
SELECT emp_id, supervisor_id, repeat('— ', depth) || full_name AS full_name, position, depth, chain_path
FROM tree ORDER BY sort_key;

CREATE VIEW report.management_dashboard AS
SELECT (SELECT count(*) FROM core.customer) AS customers,
       (SELECT count(*) FROM core.parcel) AS parcels,
       (SELECT count(*) FROM core.parcel WHERE status = 'در حال ارسال') AS in_transit,
       (SELECT count(*) FROM core.parcel WHERE status = 'تحویل‌شده') AS delivered,
       (SELECT count(*) FROM report.delayed_parcels) AS delayed_parcels,
       (SELECT count(*) FROM core.rental WHERE contract_status = 'فعال') AS active_rentals,
       (SELECT count(*) FROM report.overdue_rentals) AS overdue_rentals,
       (SELECT count(*) FROM core.po_box) AS boxes,
       (SELECT count(*) FROM core.po_box WHERE status = 'آزاد') AS free_boxes,
       (SELECT coalesce(sum(amount), 0) FROM core.payment WHERE pay_status = 'موفق') AS revenue,
       (SELECT coalesce(sum(balance), 0) FROM report.unpaid_rentals) AS outstanding,
       (SELECT count(*) FROM core.complaint WHERE follow_up_status <> 'بسته') AS open_complaints,
       (SELECT count(*) FROM core.employee) AS employees,
       (SELECT count(*) FROM core.post_office) AS offices;

CREATE VIEW report.parcel_routes AS
SELECT coalesce(sender_city, 'نامشخص') AS sender_city, coalesce(receiver_city, 'نامشخص') AS receiver_city,
       count(*) AS parcel_count,
       count(*) FILTER (WHERE status = 'تحویل‌شده') AS delivered,
       round(avg(delivery_hours), 1) AS avg_delivery_hours
FROM report.parcel_full_details
GROUP BY 1, 2;

-- Updatable entry view: INSERT / UPDATE / DELETE go through INSTEAD OF triggers (04_rules.sql)
-- into customer + individual_customer.
CREATE VIEW report.individual_customer_entry AS
SELECT c.customer_id, c.name, c.email, c.postal_code, c.join_date,
       i.national_id, i.birth_date, i.gender, i.father_name, i.occupation
FROM core.customer c JOIN core.individual_customer i ON i.customer_id = c.customer_id;

/* ===================================================================== 4. Materialized view (cached KPI) */
-- Office x month revenue, refreshed by api.refresh_report_cache() (also called by api.daily_closing).
CREATE MATERIALIZED VIEW report.office_monthly_revenue_cache AS
SELECT o.office_id, o.office_name, date_trunc('month', p.pay_date)::date AS month_start,
       count(*) AS payment_count, sum(p.amount) AS revenue
FROM core.payment p
JOIN core.rental r      ON r.contract_no = p.contract_no
JOIN core.post_office o ON o.office_id = r.office_id
WHERE p.pay_status = 'موفق'
GROUP BY o.office_id, o.office_name, date_trunc('month', p.pay_date)
WITH DATA;
CREATE UNIQUE INDEX ux_office_monthly_revenue_cache ON report.office_monthly_revenue_cache (office_id, month_start);

COMMIT;
\echo '03_report.sql applied.'
