-- PostOfficeDB on PostgreSQL — 05: the operations the application calls (schema api), part 1:
-- data changes and multi-step business transactions. Part 2 (06) holds the reads and reports.
-- Re-runnable: the api schema is dropped and rebuilt (it holds code only).
--
-- Conventions
--   * Parameters are p_…; a PROCEDURE returns its results in INOUT parameters r_… (DEFAULT NULL),
--     so a top-level caller (psql, the web app) may leave them out:  CALL api.create_rental(p_customer_id => 1, …);
--     Inside PL/pgSQL every INOUT parameter needs a variable (or pass all arguments positionally).
--   * Writes that return a table are VOLATILE functions:  SELECT * FROM api.add_customer_phone(…);
--   * A CALL or SELECT is atomic: when any statement inside fails, everything it did is undone.
--     BEGIN … EXCEPTION blocks are savepoints (see api.daily_closing).
--   * Business errors: util.fail('BR5xx', '<Persian message>').
--   * Concurrency: rows that decide a business check are locked with SELECT … FOR UPDATE.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS api CASCADE;
CREATE SCHEMA api;
COMMENT ON SCHEMA api IS 'رویه‌ها و توابعی که برنامه فراخوانی می‌کند';

/* ===================================================================== A. Simple changes (one row) */
CREATE PROCEDURE api.update_salary(p_emp_id integer, p_salary numeric)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.employee SET salary = p_salary WHERE emp_id = p_emp_id;
    IF NOT FOUND THEN PERFORM util.fail('BR001', 'کارمند یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.assign_manager(p_office_id integer, p_emp_id integer, p_start date DEFAULT current_date)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.manager WHERE emp_id = p_emp_id) THEN
        PERFORM util.fail('BR002', 'این کارمند در جدول مدیران ثبت نشده است؛ ابتدا او را به‌عنوان مدیر ثبت کنید.');
    END IF;
    UPDATE core.post_office SET manager_id = p_emp_id, manage_start_date = coalesce(p_start, current_date)
     WHERE office_id = p_office_id;
    IF NOT FOUND THEN PERFORM util.fail('BR003', 'اداره یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.remove_manager(p_office_id integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.post_office SET manager_id = NULL, manage_start_date = NULL WHERE office_id = p_office_id;
    IF NOT FOUND THEN PERFORM util.fail('BR003', 'اداره یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.set_supervisor(p_emp_id integer, p_supervisor_id integer DEFAULT NULL, p_start date DEFAULT current_date)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.employee
       SET supervisor_id = p_supervisor_id,
           supervision_start_date = CASE WHEN p_supervisor_id IS NULL THEN NULL ELSE coalesce(p_start, current_date) END
     WHERE emp_id = p_emp_id;
    IF NOT FOUND THEN PERFORM util.fail('BR001', 'کارمند یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.change_shift(p_emp_id integer, p_shift core.work_shift)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.clerk SET work_shift = p_shift WHERE emp_id = p_emp_id;
    IF NOT FOUND THEN PERFORM util.fail('BR004', 'متصدی باجه‌ای با این شماره کارمندی یافت نشد.'); END IF;
END $$;

-- Start km defaults to the vehicle's current mileage.
CREATE PROCEDURE api.assign_vehicle(p_emp_id integer, p_plate_no text, p_start date DEFAULT current_date, p_km integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.mailman m
       SET plate_no = p_plate_no, vehicle_assign_date = coalesce(p_start, current_date),
           start_km = coalesce(p_km, (SELECT v.mileage FROM core.vehicle v WHERE v.plate_no = p_plate_no))
     WHERE m.emp_id = p_emp_id;
    IF NOT FOUND THEN PERFORM util.fail('BR005', 'نامه‌رسانی با این شماره کارمندی یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.update_mileage(p_plate_no text, p_km integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.vehicle SET mileage = p_km WHERE plate_no = p_plate_no;     -- t10_vehicle_mileage: never decreases
    IF NOT FOUND THEN PERFORM util.fail('BR006', 'خودرو یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.set_vehicle_status(p_plate_no text, p_status core.vehicle_status)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.vehicle SET status = p_status WHERE plate_no = p_plate_no;  -- t20_vehicle_retire
    IF NOT FOUND THEN PERFORM util.fail('BR006', 'خودرو یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.change_tariff(p_office_id integer, p_box_no integer, p_tariff_id integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.po_box SET tariff_id = p_tariff_id, tariff_apply_date = current_date
     WHERE office_id = p_office_id AND box_no = p_box_no;
    IF NOT FOUND THEN PERFORM util.fail('BR007', 'صندوقی با این شماره در این اداره وجود ندارد.'); END IF;
END $$;

-- A box without a contract becomes «خراب» or «آزاد» again.
CREATE PROCEDURE api.set_box_maintenance(p_office_id integer, p_box_no integer, p_status core.box_status)
LANGUAGE plpgsql AS $$
DECLARE v_status core.box_status;
BEGIN
    IF p_status NOT IN ('آزاد', 'خراب') THEN
        PERFORM util.fail('BR008', 'وضعیت جدید فقط «آزاد» یا «خراب» می‌تواند باشد؛ «اجاره‌شده» با ثبت قرارداد تعیین می‌شود.');
    END IF;
    SELECT status INTO v_status FROM core.po_box WHERE office_id = p_office_id AND box_no = p_box_no FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR007', 'صندوقی با این شماره در این اداره وجود ندارد.'); END IF;
    IF v_status = 'اجاره‌شده' THEN
        PERFORM util.fail('BR009', 'این صندوق قرارداد فعال دارد؛ ابتدا مشتری را به صندوق دیگری منتقل کنید.');
    END IF;
    UPDATE core.po_box SET status = p_status WHERE office_id = p_office_id AND box_no = p_box_no;
END $$;

CREATE PROCEDURE api.cancel_rental(p_contract_no integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.rental SET contract_status = 'لغوشده' WHERE contract_no = p_contract_no AND contract_status = 'فعال';
    IF NOT FOUND THEN PERFORM util.fail('BR010', 'قرارداد فعالی با این شماره یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.extend_rental(p_contract_no integer, p_end_date date, p_new_amount numeric)
LANGUAGE plpgsql AS $$
DECLARE r core.rental%ROWTYPE;
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no FOR UPDATE;
    IF NOT FOUND OR r.contract_status <> 'فعال' THEN PERFORM util.fail('BR010', 'قرارداد فعالی با این شماره یافت نشد.'); END IF;
    IF p_end_date <= r.end_date THEN
        PERFORM util.fail('BR011', format('تاریخ پایان جدید باید بعد از تاریخ پایان فعلی (%s) باشد.', r.end_date));
    END IF;
    UPDATE core.rental SET end_date = p_end_date, contract_amount = p_new_amount WHERE contract_no = p_contract_no;
END $$;

CREATE PROCEDURE api.set_payment_status(p_tracking_code text, p_status core.pay_status)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.payment SET pay_status = p_status WHERE tracking_code = p_tracking_code;
    IF NOT FOUND THEN PERFORM util.fail('BR012', 'پرداختی با این کد پیگیری یافت نشد.'); END IF;
END $$;

-- Parcel status changes: the checks give a clear message; the triggers guarantee the same rules.
CREATE FUNCTION api._parcel_status(p_parcel_id text) RETURNS core.parcel_status
LANGUAGE plpgsql AS $$
DECLARE v core.parcel_status;
BEGIN
    SELECT status INTO v FROM core.parcel WHERE parcel_id = p_parcel_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR013', 'مرسوله‌ای با این کد رهگیری یافت نشد.'); END IF;
    RETURN v;
END $$;

CREATE PROCEDURE api.dispatch_parcel(p_parcel_id text)
LANGUAGE plpgsql AS $$
DECLARE v core.parcel_status := api._parcel_status(p_parcel_id);
BEGIN
    IF v <> 'ثبت‌شده' THEN PERFORM util.fail('BR014', format('مرسوله در وضعیت «%s» است و قابل ارسال نیست.', v)); END IF;
    UPDATE core.parcel SET status = 'در حال ارسال' WHERE parcel_id = p_parcel_id;
END $$;

CREATE PROCEDURE api.deliver_parcel(p_parcel_id text, p_mailman_id integer, p_office_id integer, p_box_no integer, p_received_by text)
LANGUAGE plpgsql AS $$
DECLARE v core.parcel_status := api._parcel_status(p_parcel_id);
BEGIN
    IF v <> 'در حال ارسال' THEN PERFORM util.fail('BR015', format('مرسوله در وضعیت «%s» است و قابل تحویل نیست.', v)); END IF;
    UPDATE core.parcel
       SET status = 'تحویل‌شده', mailman_id = p_mailman_id, office_id = p_office_id, box_no = p_box_no,
           received_by = p_received_by, delivery_time = localtimestamp(0), delivery_status = 'موفق'
     WHERE parcel_id = p_parcel_id;
END $$;

CREATE PROCEDURE api.return_parcel(p_parcel_id text)
LANGUAGE plpgsql AS $$
DECLARE v core.parcel_status := api._parcel_status(p_parcel_id);
BEGIN
    IF v <> 'در حال ارسال' THEN PERFORM util.fail('BR016', format('فقط مرسوله در حال ارسال برگشت می‌خورد؛ این مرسوله «%s» است.', v)); END IF;
    UPDATE core.parcel SET status = 'برگشتی' WHERE parcel_id = p_parcel_id;
END $$;

CREATE PROCEDURE api.review_complaint(p_complaint_id integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.complaint SET follow_up_status = 'در حال بررسی' WHERE complaint_id = p_complaint_id AND follow_up_status = 'باز';
    IF NOT FOUND THEN PERFORM util.fail('BR017', 'شکایت بازی با این شماره یافت نشد.'); END IF;
END $$;

CREATE PROCEDURE api.close_complaint(p_complaint_id integer, p_response text)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.complaint SET follow_up_status = 'بسته', response = p_response, response_date = localtimestamp(0)
     WHERE complaint_id = p_complaint_id AND follow_up_status <> 'بسته';
    IF NOT FOUND THEN PERFORM util.fail('BR018', 'شکایت بازی با این شماره یافت نشد (شاید قبلاً بسته شده است).'); END IF;
END $$;

CREATE PROCEDURE api.issue_key(p_office_id integer, p_box_no integer, p_key_no smallint)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.box_key SET status = 'نزد مشتری', issue_date = current_date, return_date = NULL
     WHERE office_id = p_office_id AND box_no = p_box_no AND key_no = p_key_no AND status = 'نزد اداره';
    IF NOT FOUND THEN PERFORM util.fail('BR019', 'کلیدی با این مشخصات نزد اداره نیست.'); END IF;
END $$;

CREATE PROCEDURE api.return_key(p_office_id integer, p_box_no integer, p_key_no smallint)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.box_key SET status = 'نزد اداره', return_date = current_date
     WHERE office_id = p_office_id AND box_no = p_box_no AND key_no = p_key_no AND status = 'نزد مشتری';
    IF NOT FOUND THEN PERFORM util.fail('BR020', 'کلیدی با این مشخصات نزد مشتری نیست.'); END IF;
END $$;

CREATE PROCEDURE api.expire_rentals(INOUT r_updated_count integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.rental SET contract_status = 'پایان‌یافته' WHERE contract_status = 'فعال' AND end_date < current_date;
    GET DIAGNOSTICS r_updated_count = ROW_COUNT;
END $$;

/* ===================================================================== B. Registration (several rows, one call) */
CREATE PROCEDURE api.add_tracking_event(p_parcel_id text, p_status text, p_location text DEFAULT NULL,
                                        p_description text DEFAULT NULL,
                                        INOUT r_event_no integer DEFAULT NULL, INOUT r_event_at timestamp DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_last timestamp;
BEGIN
    IF nullif(btrim(p_status), '') IS NULL THEN PERFORM util.fail('BR130', 'متن وضعیت رویداد الزامی است.'); END IF;
    -- Locking the parcel row serialises numbering: two clerks cannot take the same event number.
    PERFORM 1 FROM core.parcel WHERE parcel_id = p_parcel_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR131', 'مرسوله‌ای با این کد رهگیری یافت نشد.'); END IF;
    SELECT coalesce(max(event_no), 0) + 1, max(event_at) INTO r_event_no, v_last
      FROM core.tracking_event WHERE parcel_id = p_parcel_id;
    r_event_at := greatest(util.event_time(), v_last + interval '1 second');
    INSERT INTO core.tracking_event (parcel_id, event_no, event_at, status, location, description)
    VALUES (p_parcel_id, r_event_no, r_event_at, btrim(p_status), p_location, p_description);
END $$;

CREATE PROCEDURE api.create_individual_customer(
    p_name text, p_national_id text, p_phone text DEFAULT NULL, p_email text DEFAULT NULL, p_postal_code text DEFAULT NULL,
    p_birth_date date DEFAULT NULL, p_gender core.gender DEFAULT NULL, p_father_name text DEFAULT NULL,
    p_occupation text DEFAULT NULL, INOUT r_customer_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO core.customer (name, customer_type, email, postal_code)
    VALUES (p_name, 'حقیقی', p_email, p_postal_code)
    RETURNING customer_id INTO r_customer_id;
    INSERT INTO core.individual_customer (customer_id, national_id, birth_date, gender, father_name, occupation)
    VALUES (r_customer_id, p_national_id, p_birth_date, p_gender, p_father_name, p_occupation);
    IF nullif(p_phone, '') IS NOT NULL THEN
        INSERT INTO core.customer_phone (customer_id, phone) VALUES (r_customer_id, p_phone);
    END IF;
END $$;

CREATE PROCEDURE api.create_organization_customer(
    p_company_name text, p_reg_no text, p_national_company_id text, p_economic_code text,
    p_representative text DEFAULT NULL, p_activity_type text DEFAULT NULL, p_phone text DEFAULT NULL,
    p_email text DEFAULT NULL, p_postal_code text DEFAULT NULL, INOUT r_customer_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO core.customer (name, customer_type, email, postal_code)
    VALUES (p_company_name, 'حقوقی', p_email, p_postal_code)
    RETURNING customer_id INTO r_customer_id;
    INSERT INTO core.organization_customer (customer_id, reg_no, company_name, national_company_id, economic_code,
                                            representative, activity_type)
    VALUES (r_customer_id, p_reg_no, p_company_name, p_national_company_id, p_economic_code, p_representative, p_activity_type);
    IF nullif(p_phone, '') IS NOT NULL THEN
        INSERT INTO core.customer_phone (customer_id, phone) VALUES (r_customer_id, p_phone);
    END IF;
END $$;

-- A parcel and its letter/package row together; the tracking code comes from a sequence.
CREATE PROCEDURE api.register_parcel(
    p_sender_id integer, p_parcel_kind core.parcel_kind, p_receiver_name text, p_weight numeric,
    p_receiver_phone text DEFAULT NULL, p_receiver_postal_code text DEFAULT NULL, p_declared_value numeric DEFAULT NULL,
    p_priority core.parcel_priority DEFAULT NULL, p_service_type core.service_type DEFAULT NULL,
    p_letter_type core.letter_type DEFAULT NULL, p_page_count smallint DEFAULT NULL, p_envelope_size text DEFAULT NULL,
    p_content text DEFAULT NULL, p_length numeric DEFAULT NULL, p_width numeric DEFAULT NULL, p_height numeric DEFAULT NULL,
    p_is_fragile boolean DEFAULT NULL, p_packaging_type text DEFAULT NULL, p_parcel_id text DEFAULT NULL,
    INOUT r_parcel_id text DEFAULT NULL, INOUT r_postage numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_parcel_kind IS NULL THEN PERFORM util.fail('BR140', 'نوع مرسوله باید «نامه» یا «بسته» باشد.'); END IF;
    IF p_parcel_kind = 'بسته' AND num_nulls(p_length, p_width, p_height) > 0 THEN
        PERFORM util.fail('BR141', 'برای بسته، طول، عرض و ارتفاع الزامی است.');
    END IF;
    r_parcel_id := coalesce(nullif(upper(btrim(p_parcel_id)), ''), util.next_code('IR', 'core.seq_parcel_no'));
    INSERT INTO core.parcel (parcel_id, weight, receiver_name, receiver_phone, receiver_postal_code,
                             declared_value, priority, service_type, sender_id)
    VALUES (r_parcel_id, p_weight, p_receiver_name, p_receiver_phone, p_receiver_postal_code,
            coalesce(p_declared_value, 0), coalesce(p_priority, 'عادی'), coalesce(p_service_type, 'عادی'), p_sender_id);
    IF p_parcel_kind = 'نامه' THEN
        INSERT INTO core.letter (parcel_id, letter_type, page_count, envelope_size)
        VALUES (r_parcel_id, coalesce(p_letter_type, 'عادی'), p_page_count, p_envelope_size);
    ELSE
        INSERT INTO core.package (parcel_id, content, length, width, height, is_fragile, packaging_type)
        VALUES (r_parcel_id, p_content, p_length, p_width, p_height, coalesce(p_is_fragile, false), p_packaging_type);
    END IF;
    r_postage := util.parcel_postage(p_weight, coalesce(p_service_type, 'عادی'), coalesce(p_priority, 'عادی'), coalesce(p_declared_value, 0));
END $$;

-- p_amount may be left empty: discounted annual fee per started year + deposit.
CREATE PROCEDURE api.create_rental(
    p_customer_id integer, p_office_id integer, p_box_no integer, p_start_date date, p_end_date date, p_clerk_id integer,
    p_amount numeric DEFAULT NULL, INOUT r_contract_no integer DEFAULT NULL, INOUT r_contract_amount numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_status core.box_status;
BEGIN
    SELECT status INTO v_status FROM core.po_box WHERE office_id = p_office_id AND box_no = p_box_no FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR150', 'صندوقی با این شماره در این اداره وجود ندارد.'); END IF;
    IF v_status = 'خراب' THEN PERFORM util.fail('BR151', 'این صندوق خراب است و قابل اجاره نیست.'); END IF;
    IF v_status = 'اجاره‌شده' THEN PERFORM util.fail('BR152', 'این صندوق در حال حاضر قرارداد فعال دارد.'); END IF;
    IF p_end_date <= p_start_date THEN PERFORM util.fail('BR153', 'تاریخ پایان باید بعد از تاریخ شروع باشد.'); END IF;

    r_contract_amount := coalesce(p_amount, (
        SELECT round(t.annual_fee * (1 - t.discount_percent / 100.0) * ceil((p_end_date - p_start_date) / 365.0) + t.deposit, 0)
        FROM core.po_box b JOIN core.tariff t ON t.tariff_id = b.tariff_id
        WHERE b.office_id = p_office_id AND b.box_no = p_box_no));
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id)
    VALUES (p_customer_id, p_office_id, p_box_no, p_start_date, p_end_date, r_contract_amount, p_clerk_id)
    RETURNING contract_no INTO r_contract_no;
END $$;

-- Tracking code may be left empty (generated); the installment number is the next one of the contract.
CREATE PROCEDURE api.register_payment(
    p_contract_no integer, p_amount numeric, p_method core.pay_method, p_bank text DEFAULT NULL,
    p_transaction_no text DEFAULT NULL, p_tracking_code text DEFAULT NULL,
    INOUT r_tracking_code text DEFAULT NULL, INOUT r_installment_no smallint DEFAULT NULL,
    INOUT r_remaining_balance numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    r core.rental%ROWTYPE;
    v_balance numeric;
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR160', 'قراردادی با این شماره یافت نشد.'); END IF;
    IF r.contract_status = 'لغوشده' THEN PERFORM util.fail('BR161', 'برای قرارداد لغوشده نمی‌توان پرداخت ثبت کرد.'); END IF;
    v_balance := r.contract_amount - util.rental_paid(p_contract_no);
    IF p_amount > v_balance THEN
        PERFORM util.fail('BR162', format('مبلغ پرداخت بیشتر از مانده قرارداد است. مانده فعلی: %s ریال', to_char(v_balance, 'FM999,999,999,999,990')));
    END IF;
    SELECT coalesce(max(installment_no), 0) + 1 INTO r_installment_no FROM core.payment WHERE contract_no = p_contract_no;
    r_tracking_code := coalesce(nullif(btrim(p_tracking_code), ''), util.next_code('PAY', 'core.seq_payment_no'));
    INSERT INTO core.payment (tracking_code, contract_no, amount, method, bank, transaction_no, installment_no)
    VALUES (r_tracking_code, p_contract_no, p_amount, p_method, p_bank, p_transaction_no, r_installment_no);
    r_remaining_balance := v_balance - p_amount;
END $$;

CREATE FUNCTION api.add_customer_phone(p_customer_id integer, p_phone text)
RETURNS TABLE (customer_id integer, phone text)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.customer c WHERE c.customer_id = p_customer_id) THEN
        PERFORM util.fail('BR500', 'مشتری یافت نشد.');
    END IF;
    IF EXISTS (SELECT 1 FROM core.customer_phone ph WHERE ph.customer_id = p_customer_id AND ph.phone = p_phone) THEN
        PERFORM util.fail('BR501', 'این شماره قبلاً برای مشتری ثبت شده است.');
    END IF;
    INSERT INTO core.customer_phone (customer_id, phone) VALUES (p_customer_id, p_phone);
    RETURN QUERY SELECT ph.customer_id, ph.phone::text FROM core.customer_phone ph
                 WHERE ph.customer_id = p_customer_id ORDER BY ph.phone;
END $$;

-- A complaint about an urgent or special-service parcel is at least «مهم».
CREATE PROCEDURE api.register_complaint(
    p_customer_id integer, p_subject text, p_body text, p_channel core.channel,
    p_priority core.complaint_priority DEFAULT NULL, p_parcel_id text DEFAULT NULL,
    INOUT r_complaint_id integer DEFAULT NULL, INOUT r_priority core.complaint_priority DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    r_priority := coalesce(p_priority,
        CASE WHEN EXISTS (SELECT 1 FROM core.parcel WHERE parcel_id = p_parcel_id AND (priority = 'فوری' OR service_type = 'ویژه'))
             THEN 'مهم' ELSE 'عادی' END::core.complaint_priority);
    INSERT INTO core.complaint (subject, body, priority, channel, customer_id, parcel_id)
    VALUES (p_subject, p_body, r_priority, p_channel, p_customer_id, nullif(p_parcel_id, ''))
    RETURNING complaint_id INTO r_complaint_id;
END $$;

-- Hire an employee together with the role row (manager / clerk / mailman).
CREATE PROCEDURE api.hire_employee(
    p_first_name text, p_last_name text, p_national_id text, p_salary numeric, p_office_id integer, p_role core.employee_role,
    p_position text DEFAULT NULL, p_birth_date date DEFAULT NULL, p_gender core.gender DEFAULT NULL,
    p_contract_type core.contract_type DEFAULT NULL, p_phone text DEFAULT NULL, p_counter_no integer DEFAULT NULL,
    p_work_shift core.work_shift DEFAULT NULL, p_license_no text DEFAULT NULL, p_delivery_area text DEFAULT NULL,
    INOUT r_emp_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_role = 'متصدی' AND p_counter_no IS NULL THEN PERFORM util.fail('BR503', 'برای متصدی، شماره باجه الزامی است.'); END IF;
    IF p_role = 'نامه‌رسان' AND p_license_no IS NULL THEN PERFORM util.fail('BR504', 'برای نامه‌رسان، شماره گواهینامه الزامی است.'); END IF;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, contract_type, office_id,
                               work_start_date, position)
    VALUES (p_first_name, p_last_name, p_national_id, p_birth_date, p_gender, p_salary, p_contract_type, p_office_id,
            current_date, coalesce(p_position, CASE p_role WHEN 'مدیر' THEN 'مدیر اداره' WHEN 'متصدی' THEN 'متصدی باجه'
                                                           WHEN 'نامه‌رسان' THEN 'نامه‌رسان' END))
    RETURNING emp_id INTO r_emp_id;
    IF p_phone IS NOT NULL THEN INSERT INTO core.employee_phone (emp_id, phone) VALUES (r_emp_id, p_phone); END IF;
    CASE p_role
        WHEN 'مدیر' THEN INSERT INTO core.manager (emp_id, appoint_date) VALUES (r_emp_id, current_date);
        WHEN 'متصدی' THEN INSERT INTO core.clerk (emp_id, counter_no, work_shift) VALUES (r_emp_id, p_counter_no, p_work_shift);
        WHEN 'نامه‌رسان' THEN INSERT INTO core.mailman (emp_id, license_no, delivery_area) VALUES (r_emp_id, p_license_no, p_delivery_area);
        ELSE NULL;
    END CASE;
END $$;

-- Install a grid of boxes (rows x columns) after the office's last row; capacity is checked first.
CREATE FUNCTION api.add_po_boxes(p_office_id integer, p_rows integer, p_columns integer, p_tariff_id integer,
                                 p_lock_type text DEFAULT NULL)
RETURNS TABLE (office_id integer, box_no integer, status core.box_status, box_size core.box_size, row_no integer,
               column_no integer, lock_type text, first_year_fee numeric, contract_no integer, customer_name text, end_date date)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
    v_free integer;
    v_start_row integer;
    v_start_no integer;
BEGIN
    IF p_rows NOT BETWEEN 1 AND 20 OR p_columns NOT BETWEEN 1 AND 20 THEN
        PERFORM util.fail('BR505', 'تعداد ردیف و ستون باید بین ۱ و ۲۰ باشد.');
    END IF;
    SELECT o.box_capacity - (SELECT count(*) FROM core.po_box b WHERE b.office_id = o.office_id) INTO v_free
      FROM core.post_office o WHERE o.office_id = p_office_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR506', 'اداره یافت نشد.'); END IF;
    IF p_rows * p_columns > v_free THEN
        PERFORM util.fail('BR507', format('ظرفیت کافی نیست: %s صندوق لازم است و %s جای خالی وجود دارد.', p_rows * p_columns, v_free));
    END IF;
    SELECT coalesce(max(b.row_no), 0), coalesce(max(b.box_no), 0) INTO v_start_row, v_start_no
      FROM core.po_box b WHERE b.office_id = p_office_id;
    INSERT INTO core.po_box (office_id, box_no, row_no, column_no, lock_type, install_date, tariff_id, tariff_apply_date)
    SELECT p_office_id, v_start_no + k + 1, v_start_row + k / p_columns + 1, k % p_columns + 1, p_lock_type,
           current_date, p_tariff_id, current_date
    FROM generate_series(0, p_rows * p_columns - 1) AS k;
    RETURN QUERY SELECT * FROM util.office_boxes(p_office_id) x WHERE x.box_no > v_start_no ORDER BY x.box_no;
END $$;

-- New tariff for a box size: the current tariff of that size ends the day before.
CREATE FUNCTION api.create_tariff(p_title text, p_box_size core.box_size, p_annual_fee numeric, p_deposit numeric DEFAULT 0,
                                  p_discount_percent numeric DEFAULT 0, p_valid_from date DEFAULT NULL)
RETURNS SETOF report.tariff_effective_fee
LANGUAGE plpgsql AS $$
DECLARE v_from date := coalesce(p_valid_from, current_date);
BEGIN
    UPDATE core.tariff SET valid_to = v_from - 1
     WHERE box_size = p_box_size AND valid_from < v_from AND (valid_to IS NULL OR valid_to >= v_from);
    INSERT INTO core.tariff (title, box_size, annual_fee, deposit, discount_percent, valid_from)
    VALUES (p_title, p_box_size, p_annual_fee, coalesce(p_deposit, 0), coalesce(p_discount_percent, 0), v_from);
    RETURN QUERY SELECT * FROM report.tariff_effective_fee WHERE box_size = p_box_size ORDER BY tariff_id;
END $$;

CREATE FUNCTION api.register_vehicle(p_plate_no text, p_model text, p_manufacture_year smallint DEFAULT NULL,
                                     p_color text DEFAULT NULL, p_mileage integer DEFAULT 0, p_insurance_expiry date DEFAULT NULL)
RETURNS SETOF report.vehicle_fleet_status
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.vehicle_model WHERE model = p_model) THEN
        PERFORM util.fail('BR508', 'مدل خودرو تعریف نشده است؛ ابتدا آن را در «مدل‌های خودرو» ثبت کنید.');
    END IF;
    IF p_insurance_expiry < current_date THEN PERFORM util.fail('BR509', 'خودروی بدون بیمه معتبر قابل ثبت نیست.'); END IF;
    INSERT INTO core.vehicle (plate_no, model, manufacture_year, color, mileage, insurance_expiry)
    VALUES (p_plate_no, p_model, p_manufacture_year, p_color, coalesce(p_mileage, 0), p_insurance_expiry);
    RETURN QUERY SELECT * FROM report.vehicle_fleet_status WHERE plate_no = p_plate_no;
END $$;

/* ===================================================================== C. Deletes with business checks */
-- Only a customer with no history; phones and the subtype row go with it (ON DELETE CASCADE).
CREATE PROCEDURE api.delete_customer(p_customer_id integer, INOUT r_deleted_customer_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    v_rentals integer; v_parcels integer; v_complaints integer;
BEGIN
    PERFORM 1 FROM core.customer WHERE customer_id = p_customer_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR510', 'مشتری یافت نشد.'); END IF;
    SELECT (SELECT count(*) FROM core.rental WHERE customer_id = p_customer_id),
           (SELECT count(*) FROM core.parcel WHERE sender_id = p_customer_id),
           (SELECT count(*) FROM core.complaint WHERE customer_id = p_customer_id)
      INTO v_rentals, v_parcels, v_complaints;
    IF v_rentals + v_parcels + v_complaints > 0 THEN
        PERFORM util.fail('BR511', format('این مشتری سابقه دارد و حذف نمی‌شود (قرارداد: %s، مرسوله: %s، شکایت: %s).',
                                          v_rentals, v_parcels, v_complaints));
    END IF;
    DELETE FROM core.customer WHERE customer_id = p_customer_id;
    r_deleted_customer_id := p_customer_id;
END $$;

CREATE PROCEDURE api.delete_parcel(p_parcel_id text, INOUT r_deleted_parcel_id text DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM core.parcel WHERE parcel_id = p_parcel_id;     -- rules in t10_parcel_before_delete
    IF NOT FOUND THEN PERFORM util.fail('BR512', 'مرسوله یافت نشد.'); END IF;
    r_deleted_parcel_id := p_parcel_id;
END $$;

CREATE FUNCTION api.remove_customer_phone(p_customer_id integer, p_phone text)
RETURNS TABLE (customer_id integer, phone text)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
BEGIN
    IF (SELECT count(*) FROM core.customer_phone ph WHERE ph.customer_id = p_customer_id) = 1
       AND EXISTS (SELECT 1 FROM core.rental r WHERE r.customer_id = p_customer_id AND r.contract_status = 'فعال') THEN
        PERFORM util.fail('BR513', 'مشتری با قرارداد فعال باید حداقل یک شماره تماس داشته باشد.');
    END IF;
    DELETE FROM core.customer_phone ph WHERE ph.customer_id = p_customer_id AND ph.phone = p_phone;
    IF NOT FOUND THEN PERFORM util.fail('BR514', 'این شماره برای مشتری ثبت نشده است.'); END IF;
    RETURN QUERY SELECT ph.customer_id, ph.phone::text FROM core.customer_phone ph
                 WHERE ph.customer_id = p_customer_id ORDER BY ph.phone;
END $$;

CREATE PROCEDURE api.delete_unused_tariff(p_tariff_id integer, INOUT r_deleted_tariff_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM core.po_box WHERE tariff_id = p_tariff_id) THEN
        PERFORM util.fail('BR515', 'این تعرفه به صندوق‌ها اختصاص دارد و قابل حذف نیست.');
    END IF;
    DELETE FROM core.tariff WHERE tariff_id = p_tariff_id;
    IF NOT FOUND THEN PERFORM util.fail('BR516', 'تعرفه یافت نشد.'); END IF;
    r_deleted_tariff_id := p_tariff_id;
END $$;

-- Housekeeping: audit rows older than N days (at least 90 days are kept). SECURITY DEFINER because the
-- application role has no DELETE right on the audit log.
CREATE PROCEDURE api.purge_audit_log(p_older_than_days integer DEFAULT 365,
                                     INOUT r_deleted_rows bigint DEFAULT NULL, INOUT r_remaining_rows bigint DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF p_older_than_days < 90 THEN PERFORM util.fail('BR517', 'برای حفظ سابقه، حداقل ۹۰ روز اخیر نگه داشته می‌شود.'); END IF;
    DELETE FROM audit.change_log WHERE changed_at < now() - make_interval(days => p_older_than_days);
    GET DIAGNOSTICS r_deleted_rows = ROW_COUNT;
    SELECT count(*) INTO r_remaining_rows FROM audit.change_log;
END $$;

/* ===================================================================== D. Updates of several rows */
CREATE FUNCTION api.update_customer_contact(p_customer_id integer, p_email text DEFAULT NULL, p_postal_code text DEFAULT NULL)
RETURNS TABLE (customer_id integer, name text, email text, postal_code text)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
BEGIN
    RETURN QUERY
    UPDATE core.customer c SET email = coalesce(p_email, c.email), postal_code = coalesce(p_postal_code, c.postal_code)
     WHERE c.customer_id = p_customer_id
    RETURNING c.customer_id, c.name::text, c.email::text, c.postal_code::text;
    IF NOT FOUND THEN PERFORM util.fail('BR520', 'مشتری یافت نشد.'); END IF;
END $$;

-- A key is lost: mark it, then hand a spare key (or a new key) to the customer.
CREATE FUNCTION api.report_lost_key(p_office_id integer, p_box_no integer, p_key_no smallint, p_new_serial_no text DEFAULT NULL)
RETURNS TABLE (office_id integer, box_no integer, key_no smallint, serial_no text, key_type core.key_type,
               status core.key_status, issue_date date)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE v_spare smallint;
BEGIN
    UPDATE core.box_key k SET status = 'مفقود'
     WHERE k.office_id = p_office_id AND k.box_no = p_box_no AND k.key_no = p_key_no AND k.status = 'نزد مشتری';
    IF NOT FOUND THEN PERFORM util.fail('BR521', 'کلیدی با این مشخصات نزد مشتری نیست.'); END IF;
    SELECT k.key_no INTO v_spare FROM core.box_key k
     WHERE k.office_id = p_office_id AND k.box_no = p_box_no AND k.status = 'نزد اداره'
     ORDER BY k.key_no LIMIT 1 FOR UPDATE;
    IF v_spare IS NOT NULL THEN
        UPDATE core.box_key k SET status = 'نزد مشتری', issue_date = current_date, return_date = NULL
         WHERE k.office_id = p_office_id AND k.box_no = p_box_no AND k.key_no = v_spare;
    ELSE
        IF p_new_serial_no IS NULL THEN
            PERFORM util.fail('BR522', 'کلید یدک موجود نیست؛ شماره سریال کلید جدید را وارد کنید.');
        END IF;
        INSERT INTO core.box_key (office_id, box_no, key_no, serial_no, key_type, issue_date, status)
        SELECT p_office_id, p_box_no, max(k.key_no) + 1, p_new_serial_no, 'یدک', current_date, 'نزد مشتری'
        FROM core.box_key k WHERE k.office_id = p_office_id AND k.box_no = p_box_no;
    END IF;
    RETURN QUERY SELECT k.office_id, k.box_no, k.key_no, k.serial_no::text, k.key_type, k.status, k.issue_date
                 FROM core.box_key k WHERE k.office_id = p_office_id AND k.box_no = p_box_no ORDER BY k.key_no;
END $$;

-- Move an employee: hand over office management, release subordinates, then move.
CREATE PROCEDURE api.transfer_employee(p_emp_id integer, p_new_office_id integer, p_new_supervisor_id integer DEFAULT NULL,
                                       INOUT r_offices_handed_over integer DEFAULT NULL,
                                       INOUT r_subordinates_released integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM core.employee WHERE emp_id = p_emp_id FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR523', 'کارمند یافت نشد.'); END IF;
    IF NOT EXISTS (SELECT 1 FROM core.post_office WHERE office_id = p_new_office_id) THEN
        PERFORM util.fail('BR524', 'اداره مقصد یافت نشد.');
    END IF;
    IF p_new_supervisor_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM core.employee WHERE emp_id = p_new_supervisor_id AND office_id = p_new_office_id) THEN
        PERFORM util.fail('BR525', 'سرپرست جدید باید کارمند اداره مقصد باشد.');
    END IF;
    IF EXISTS (SELECT 1 FROM core.rental WHERE clerk_id = p_emp_id AND contract_status = 'فعال') THEN
        PERFORM util.fail('BR526', 'این متصدی قراردادهای فعال ثبت کرده است؛ انتقال او قواعد قرارداد را نقض می‌کند.');
    END IF;
    UPDATE core.post_office SET manager_id = NULL, manage_start_date = NULL WHERE manager_id = p_emp_id;
    GET DIAGNOSTICS r_offices_handed_over = ROW_COUNT;
    UPDATE core.employee SET supervisor_id = NULL, supervision_start_date = NULL WHERE supervisor_id = p_emp_id;
    GET DIAGNOSTICS r_subordinates_released = ROW_COUNT;
    UPDATE core.employee
       SET office_id = p_new_office_id, work_start_date = current_date, supervisor_id = p_new_supervisor_id,
           supervision_start_date = CASE WHEN p_new_supervisor_id IS NULL THEN NULL ELSE current_date END
     WHERE emp_id = p_emp_id;
END $$;

-- Raise the priority of complaints left open too long; returns what changed (old and new priority).
CREATE FUNCTION api.escalate_complaints(p_open_days integer DEFAULT 3)
RETURNS TABLE (complaint_id integer, subject text, old_priority core.complaint_priority, new_priority core.complaint_priority)
LANGUAGE sql AS $$
    UPDATE core.complaint x
       SET priority = CASE o.old_priority WHEN 'عادی' THEN 'مهم' ELSE 'فوری' END::core.complaint_priority
      FROM (SELECT c.complaint_id, c.priority AS old_priority FROM core.complaint c
             WHERE c.follow_up_status <> 'بسته' AND c.priority <> 'فوری'
               AND c.register_date < localtimestamp - make_interval(days => p_open_days)
             FOR UPDATE) o
     WHERE x.complaint_id = o.complaint_id
    RETURNING x.complaint_id, x.subject::text, o.old_priority, x.priority;
$$;

-- Repair box statuses so that they match the contracts (maintenance).
CREATE FUNCTION api.recalculate_box_statuses()
RETURNS TABLE (office_id integer, box_no integer, old_status core.box_status, new_status core.box_status)
LANGUAGE sql AS $$
    UPDATE core.po_box b
       SET status = w.wanted
      FROM (SELECT x.office_id, x.box_no, x.status AS old_status,
                   CASE WHEN EXISTS (SELECT 1 FROM core.rental r WHERE r.office_id = x.office_id AND r.box_no = x.box_no
                                                                   AND r.contract_status = 'فعال')
                        THEN 'اجاره‌شده' ELSE 'آزاد' END::core.box_status AS wanted
              FROM core.po_box x WHERE x.status <> 'خراب' FOR UPDATE) w
     WHERE b.office_id = w.office_id AND b.box_no = w.box_no AND b.status <> w.wanted
    RETURNING b.office_id, b.box_no, w.old_status, b.status;
$$;

/* ===================================================================== E. Business transactions */
-- Open a box rental: contract + first key to the customer + first payment, all or nothing.
CREATE PROCEDURE api.open_box_rental(
    p_customer_id integer, p_office_id integer, p_box_no integer, p_clerk_id integer, p_months integer DEFAULT 12,
    p_first_payment numeric DEFAULT NULL, p_method core.pay_method DEFAULT 'نقدی', p_bank text DEFAULT NULL,
    p_transaction_no text DEFAULT NULL,
    INOUT r_contract_no integer DEFAULT NULL, INOUT r_contract_amount numeric DEFAULT NULL, INOUT r_end_date date DEFAULT NULL,
    INOUT r_key_no smallint DEFAULT NULL, INOUT r_payment_code text DEFAULT NULL, INOUT r_balance numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    v_start date := current_date;
    v_status core.box_status;
BEGIN
    IF p_months NOT BETWEEN 1 AND 60 THEN PERFORM util.fail('BR530', 'مدت قرارداد باید بین ۱ تا ۶۰ ماه باشد.'); END IF;
    SELECT b.status, round(t.annual_fee * (1 - t.discount_percent / 100.0) * p_months / 12.0 + t.deposit, -3)
      INTO v_status, r_contract_amount
      FROM core.po_box b JOIN core.tariff t ON t.tariff_id = b.tariff_id
     WHERE b.office_id = p_office_id AND b.box_no = p_box_no
       FOR UPDATE OF b;
    IF NOT FOUND THEN PERFORM util.fail('BR531', 'صندوق یافت نشد.'); END IF;
    IF v_status <> 'آزاد' THEN PERFORM util.fail('BR538', 'این صندوق آزاد نیست (اجاره‌شده یا خراب).'); END IF;
    r_end_date := (v_start + make_interval(months => p_months))::date;

    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id)
    VALUES (p_customer_id, p_office_id, p_box_no, v_start, r_end_date, r_contract_amount, p_clerk_id)  -- t10_rental_validate
    RETURNING contract_no INTO r_contract_no;

    SELECT key_no INTO r_key_no FROM core.box_key
     WHERE office_id = p_office_id AND box_no = p_box_no AND status = 'نزد اداره'
     ORDER BY key_no LIMIT 1 FOR UPDATE;
    IF r_key_no IS NULL THEN
        SELECT coalesce(max(key_no), 0) + 1 INTO r_key_no FROM core.box_key WHERE office_id = p_office_id AND box_no = p_box_no;
        INSERT INTO core.box_key (office_id, box_no, key_no, serial_no, key_type, issue_date, status)
        VALUES (p_office_id, p_box_no, r_key_no, format('K-%s-%s-%s', p_office_id, p_box_no, r_contract_no), 'اصلی', v_start, 'نزد مشتری');
    ELSE
        UPDATE core.box_key SET status = 'نزد مشتری', issue_date = v_start, return_date = NULL
         WHERE office_id = p_office_id AND box_no = p_box_no AND key_no = r_key_no;           -- t10_box_key_rules
    END IF;

    IF coalesce(p_first_payment, 0) > 0 THEN
        r_payment_code := util.next_code('PAY', 'core.seq_payment_no');
        INSERT INTO core.payment (tracking_code, amount, method, bank, transaction_no, contract_no, installment_no)
        VALUES (r_payment_code, p_first_payment, p_method, p_bank, p_transaction_no, r_contract_no, 1);  -- t20_payment_total
    END IF;
    r_balance := util.rental_balance(r_contract_no);
END $$;

-- Renew: the current contract ends and a new one for the same box starts, priced by today's tariff;
-- the keys stay with the customer.
CREATE PROCEDURE api.renew_rental(p_contract_no integer, p_months integer DEFAULT 12, p_clerk_id integer DEFAULT NULL,
                                  INOUT r_new_contract_no integer DEFAULT NULL, INOUT r_start_date date DEFAULT NULL,
                                  INOUT r_end_date date DEFAULT NULL, INOUT r_contract_amount numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    r core.rental%ROWTYPE;
    v_keys smallint[];
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no FOR UPDATE;
    IF NOT FOUND THEN PERFORM util.fail('BR532', 'قرارداد یافت نشد.'); END IF;
    IF r.contract_status <> 'فعال' THEN PERFORM util.fail('BR533', 'فقط قرارداد فعال قابل تمدید است.'); END IF;
    IF util.rental_balance(p_contract_no) > 0 THEN PERFORM util.fail('BR534', 'ابتدا مانده قرارداد فعلی را تسویه کنید.'); END IF;
    IF p_months NOT BETWEEN 1 AND 60 THEN PERFORM util.fail('BR530', 'مدت قرارداد باید بین ۱ تا ۶۰ ماه باشد.'); END IF;

    SELECT round(t.annual_fee * (1 - t.discount_percent / 100.0) * p_months / 12.0, -3) INTO r_contract_amount
      FROM core.po_box b JOIN core.tariff t ON t.tariff_id = b.tariff_id
     WHERE b.office_id = r.office_id AND b.box_no = r.box_no;
    r_start_date := greatest(r.end_date, current_date);
    r_end_date := (r_start_date + make_interval(months => p_months))::date;

    SELECT array_agg(key_no) INTO v_keys FROM core.box_key
     WHERE office_id = r.office_id AND box_no = r.box_no AND status = 'نزد مشتری';
    UPDATE core.rental SET contract_status = 'پایان‌یافته', end_date = least(end_date, r_start_date)
     WHERE contract_no = p_contract_no;                                   -- t20_rental_key_return returns the keys
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id)
    VALUES (r.customer_id, r.office_id, r.box_no, r_start_date, r_end_date, r_contract_amount, coalesce(p_clerk_id, r.clerk_id))
    RETURNING contract_no INTO r_new_contract_no;
    UPDATE core.box_key SET status = 'نزد مشتری', issue_date = current_date, return_date = NULL
     WHERE office_id = r.office_id AND box_no = r.box_no AND key_no = ANY (v_keys);
END $$;

-- Move a customer to another box of the same office (e.g. the old one is broken): cancel the old
-- contract, open one for the rest of the period, carry the paid amount over, mark the old box broken.
CREATE PROCEDURE api.move_rental_to_box(p_contract_no integer, p_new_box_no integer, p_mark_old_broken boolean DEFAULT true,
                                        INOUT r_new_contract_no integer DEFAULT NULL,
                                        INOUT r_carried_over_payment numeric DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE r core.rental%ROWTYPE;
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no FOR UPDATE;
    IF NOT FOUND OR r.contract_status <> 'فعال' THEN PERFORM util.fail('BR535', 'قرارداد فعالی با این شماره یافت نشد.'); END IF;
    IF p_new_box_no = r.box_no THEN PERFORM util.fail('BR536', 'صندوق جدید با صندوق فعلی یکی است.'); END IF;
    r_carried_over_payment := util.rental_paid(p_contract_no);

    UPDATE core.rental SET contract_status = 'لغوشده' WHERE contract_no = p_contract_no;    -- frees old box, returns keys
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id)
    VALUES (r.customer_id, r.office_id, p_new_box_no, current_date,
            CASE WHEN r.end_date > current_date THEN r.end_date ELSE (current_date + interval '1 month')::date END,
            greatest(r.contract_amount, r_carried_over_payment), r.clerk_id)
    RETURNING contract_no INTO r_new_contract_no;
    IF r_carried_over_payment > 0 THEN
        INSERT INTO core.payment (tracking_code, amount, method, contract_no, installment_no, pay_status)
        VALUES (format('MOVE%s-%s', p_contract_no, r_new_contract_no), r_carried_over_payment, 'نقدی', r_new_contract_no, 1, 'موفق');
    END IF;
    IF p_mark_old_broken THEN
        UPDATE core.po_box SET status = 'خراب' WHERE office_id = r.office_id AND box_no = r.box_no;
    END IF;
END $$;

-- Cancel with settlement: pending payments fail, the contract is cancelled (keys return by trigger)
-- and the refund (paid minus used share) is calculated.
CREATE PROCEDURE api.cancel_rental_with_settlement(p_contract_no integer,
                                                   INOUT r_refund_amount numeric DEFAULT NULL,
                                                   INOUT r_pending_payments_cancelled integer DEFAULT NULL,
                                                   INOUT r_keys_at_office integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE r core.rental%ROWTYPE;
BEGIN
    SELECT * INTO r FROM core.rental WHERE contract_no = p_contract_no FOR UPDATE;
    IF NOT FOUND OR r.contract_status <> 'فعال' THEN PERFORM util.fail('BR537', 'قرارداد فعالی با این شماره یافت نشد.'); END IF;
    r_refund_amount := util.rental_refund_amount(p_contract_no, current_date);
    UPDATE core.payment SET pay_status = 'ناموفق' WHERE contract_no = p_contract_no AND pay_status = 'در انتظار';
    GET DIAGNOSTICS r_pending_payments_cancelled = ROW_COUNT;
    UPDATE core.rental SET contract_status = 'لغوشده' WHERE contract_no = p_contract_no;
    SELECT count(*) INTO r_keys_at_office FROM core.box_key
     WHERE office_id = r.office_id AND box_no = r.box_no AND status = 'نزد اداره';
END $$;

-- Deliver with the business rules checked up front (clear messages), then the update and an
-- optional tracking note in the same call.
CREATE FUNCTION api.process_delivery(p_parcel_id text, p_mailman_id integer, p_box_no integer, p_received_by text,
                                     p_note text DEFAULT NULL)
RETURNS TABLE (parcel_id text, status core.parcel_status, delivery_time timestamp, received_by text,
               delivery_hours numeric, mailman_name text, delivery_office text)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
    v_status core.parcel_status := api._parcel_status(p_parcel_id);
    v_office integer;
    v_no integer;
    v_at timestamp;
BEGIN
    IF NOT util.is_valid_parcel_transition(v_status, 'تحویل‌شده') OR v_status = 'تحویل‌شده' THEN
        PERFORM util.fail('BR541', format('مرسوله در وضعیت «%s» است و قابل تحویل نیست.', v_status));
    END IF;
    SELECT e.office_id INTO v_office FROM core.mailman m JOIN core.employee e ON e.emp_id = m.emp_id WHERE m.emp_id = p_mailman_id;
    IF NOT FOUND THEN PERFORM util.fail('BR542', 'نامه‌رسان یافت نشد.'); END IF;
    IF NOT EXISTS (SELECT 1 FROM core.rental r WHERE r.office_id = v_office AND r.box_no = p_box_no AND r.contract_status = 'فعال') THEN
        PERFORM util.fail('BR543', 'این صندوق در اداره نامه‌رسان قرارداد فعال ندارد.');
    END IF;
    UPDATE core.parcel p
       SET status = 'تحویل‌شده', mailman_id = p_mailman_id, office_id = v_office, box_no = p_box_no,
           received_by = p_received_by, delivery_time = localtimestamp(0), delivery_status = 'موفق'
     WHERE p.parcel_id = p_parcel_id;
    IF p_note IS NOT NULL THEN
        CALL api.add_tracking_event(p_parcel_id, 'یادداشت تحویل', NULL, p_note, v_no, v_at);
    END IF;
    RETURN QUERY SELECT d.parcel_id::text, d.status, d.delivery_time::timestamp, d.received_by::text, d.delivery_hours,
                        d.mailman_name, d.delivery_office::text
                 FROM report.parcel_full_details d WHERE d.parcel_id = p_parcel_id;
END $$;

-- Daily closing: expire finished contracts, return parcels stuck in transit, escalate old complaints and
-- refresh the cached report. Each step is a BEGIN … EXCEPTION block, i.e. a savepoint: a failing step
-- is undone alone and reported, the others are kept.
CREATE FUNCTION api.daily_closing(p_return_after_days integer DEFAULT 30)
RETURNS TABLE (step text, affected integer, result text)
LANGUAGE plpgsql AS $$
DECLARE n integer;
BEGIN
    step := 'پایان قراردادهای سررسیدشده';
    BEGIN
        UPDATE core.rental SET contract_status = 'پایان‌یافته' WHERE contract_status = 'فعال' AND end_date < current_date;
        GET DIAGNOSTICS n = ROW_COUNT; affected := n; result := 'موفق';
    EXCEPTION WHEN OTHERS THEN affected := 0; result := SQLERRM;
    END;
    RETURN NEXT;

    step := 'برگشت مرسوله‌های معطل';
    BEGIN
        UPDATE core.parcel SET status = 'برگشتی'
         WHERE status = 'در حال ارسال' AND register_date < localtimestamp - make_interval(days => p_return_after_days);
        GET DIAGNOSTICS n = ROW_COUNT; affected := n; result := 'موفق';
    EXCEPTION WHEN OTHERS THEN affected := 0; result := SQLERRM;
    END;
    RETURN NEXT;

    step := 'فوری کردن شکایات قدیمی';
    BEGIN
        UPDATE core.complaint SET priority = 'فوری'
         WHERE follow_up_status = 'باز' AND priority = 'مهم' AND register_date < localtimestamp - interval '7 days';
        GET DIAGNOSTICS n = ROW_COUNT; affected := n; result := 'موفق';
    EXCEPTION WHEN OTHERS THEN affected := 0; result := SQLERRM;
    END;
    RETURN NEXT;

    step := 'به‌روزرسانی گزارش ذخیره‌شده درآمد';
    BEGIN
        SELECT x.row_count INTO n FROM api.refresh_report_cache() x;
        affected := n; result := 'موفق';
    EXCEPTION WHEN OTHERS THEN affected := 0; result := SQLERRM;
    END;
    RETURN NEXT;
END $$;

-- Dispatch many parcels at once: the comma-separated list becomes a text[]; valid parcels are
-- dispatched in one UPDATE, every code gets a result line.
CREATE FUNCTION api.bulk_dispatch_parcels(p_parcel_ids text)
RETURNS TABLE (parcel_id text, result text)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE v_ids text[];
BEGIN
    SELECT array_agg(DISTINCT upper(btrim(x))) INTO v_ids
      FROM unnest(string_to_array(p_parcel_ids, ',')) AS x WHERE btrim(x) <> '';
    IF v_ids IS NULL THEN PERFORM util.fail('BR545', 'هیچ کد رهگیری وارد نشده است.'); END IF;

    RETURN QUERY
    WITH listed AS (
        SELECT id, p.status FROM unnest(v_ids) AS id LEFT JOIN core.parcel p ON p.parcel_id = id
    ), sent AS (
        UPDATE core.parcel p SET status = 'در حال ارسال'
          FROM listed l WHERE p.parcel_id = l.id AND l.status = 'ثبت‌شده'
        RETURNING p.parcel_id
    )
    SELECT l.id, CASE WHEN s.parcel_id IS NOT NULL THEN 'ارسال شد'
                      WHEN l.status IS NULL THEN 'یافت نشد'
                      ELSE 'رد شد: وضعیت ' || l.status END
    FROM listed l LEFT JOIN sent s ON s.parcel_id = l.id
    ORDER BY l.id;
END $$;

-- Refresh the materialized view (only its owner may refresh it, hence SECURITY DEFINER).
CREATE FUNCTION api.refresh_report_cache()
RETURNS TABLE (refreshed_at timestamptz, row_count integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    REFRESH MATERIALIZED VIEW report.office_monthly_revenue_cache;
    refreshed_at := now();
    SELECT count(*)::integer INTO row_count FROM report.office_monthly_revenue_cache;
    RETURN NEXT;
END $$;

COMMIT;
\echo '05_api_operations.sql applied.'
