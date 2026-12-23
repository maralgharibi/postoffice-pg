-- PostOfficeDB on PostgreSQL — 04: business rules as triggers (schema rules) and the audit trigger.
-- Re-runnable: dropping the schema drops every trigger function and, with CASCADE, its triggers.
--
-- Row-level triggers. BEFORE triggers check and may correct the row; AFTER triggers check what
-- needs the row in place and keep other tables in step. Triggers of one table and event fire in
-- name order, hence the t10_/t20_/t90_ prefixes. Every rule raises util.fail('BR…', '<Persian>').
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS rules CASCADE;
CREATE SCHEMA rules;
COMMENT ON SCHEMA rules IS 'قواعد کسب‌وکار (تریگرها)';

/* ===================================================================== 1. Audit (one generic function)
   to_jsonb(OLD/NEW) stores whole rows; TG_ARGV[0] names the key column. SECURITY DEFINER: the web
   application may read the log but can neither insert nor change it directly. */
CREATE FUNCTION rules.audit_row() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    v_old jsonb;
    v_new jsonb;
BEGIN
    IF TG_OP <> 'INSERT' THEN v_old := to_jsonb(OLD); END IF;
    IF TG_OP <> 'DELETE' THEN v_new := to_jsonb(NEW); END IF;
    IF TG_OP = 'UPDATE' AND v_old = v_new THEN
        RETURN NULL;                                   -- nothing really changed
    END IF;
    INSERT INTO audit.change_log (table_name, action, record_key, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, left(TG_OP, 1), coalesce(v_new, v_old) ->> TG_ARGV[0], v_old, v_new, session_user);
    RETURN NULL;
END $$;

CREATE TRIGGER t90_rental_audit    AFTER INSERT OR UPDATE OR DELETE ON core.rental    FOR EACH ROW EXECUTE FUNCTION rules.audit_row('contract_no');
CREATE TRIGGER t90_payment_audit   AFTER INSERT OR UPDATE OR DELETE ON core.payment   FOR EACH ROW EXECUTE FUNCTION rules.audit_row('tracking_code');
CREATE TRIGGER t90_parcel_audit    AFTER INSERT OR UPDATE OR DELETE ON core.parcel    FOR EACH ROW EXECUTE FUNCTION rules.audit_row('parcel_id');
CREATE TRIGGER t90_complaint_audit AFTER INSERT OR UPDATE OR DELETE ON core.complaint FOR EACH ROW EXECUTE FUNCTION rules.audit_row('complaint_id');
CREATE TRIGGER t90_employee_audit  AFTER UPDATE OF salary, office_id, supervisor_id OR DELETE ON core.employee
    FOR EACH ROW EXECUTE FUNCTION rules.audit_row('emp_id');

/* ===================================================================== 2. Rental contract and box status */
-- Box status follows the contracts: «اجاره‌شده» while an active contract exists, else «آزاد» («خراب» is kept).
CREATE FUNCTION rules.sync_box_status(p_office_id integer, p_box_no integer) RETURNS void
LANGUAGE sql AS $$
    UPDATE core.po_box b
       SET status = s.wanted
      FROM (SELECT CASE WHEN EXISTS (SELECT 1 FROM core.rental r
                                     WHERE r.office_id = p_office_id AND r.box_no = p_box_no AND r.contract_status = 'فعال')
                        THEN 'اجاره‌شده' ELSE 'آزاد' END::core.box_status AS wanted) s
     WHERE b.office_id = p_office_id AND b.box_no = p_box_no
       AND b.status <> 'خراب' AND b.status <> s.wanted;
$$;

CREATE FUNCTION rules.rental_validate() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_box_status core.box_status;
    v_paid numeric;
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM rules.sync_box_status(OLD.office_id, OLD.box_no);
        RETURN NULL;
    END IF;

    IF EXISTS (SELECT 1 FROM core.employee e WHERE e.emp_id = NEW.clerk_id AND e.office_id <> NEW.office_id) THEN
        PERFORM util.fail('BR101', 'متصدی ثبت‌کننده قرارداد باید کارمند همان اداره‌ای باشد که صندوق در آن است.');
    END IF;

    -- Lock the box row: two clerks cannot rent the same box at the same moment.
    SELECT status INTO v_box_status FROM core.po_box
     WHERE office_id = NEW.office_id AND box_no = NEW.box_no FOR UPDATE;
    IF NEW.contract_status = 'فعال' AND v_box_status = 'خراب' THEN
        PERFORM util.fail('BR102', 'صندوق خراب قابل اجاره نیست.');
    END IF;

    v_paid := util.rental_paid(NEW.contract_no);
    IF v_paid > NEW.contract_amount THEN
        PERFORM util.fail('BR104', format('مبلغ قرارداد (%s ریال) نمی‌تواند کمتر از مبلغ پرداخت‌شده (%s ریال) باشد.',
                                          NEW.contract_amount, v_paid));
    END IF;

    PERFORM rules.sync_box_status(NEW.office_id, NEW.box_no);
    IF TG_OP = 'UPDATE' AND (OLD.office_id, OLD.box_no) IS DISTINCT FROM (NEW.office_id, NEW.box_no) THEN
        PERFORM rules.sync_box_status(OLD.office_id, OLD.box_no);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_rental_validate AFTER INSERT OR UPDATE OR DELETE ON core.rental
    FOR EACH ROW EXECUTE FUNCTION rules.rental_validate();

-- When a contract stops being active, keys still with the customer return to the office.
CREATE FUNCTION rules.rental_key_return() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.box_key k
       SET status = 'نزد اداره', return_date = greatest(k.issue_date, current_date)
     WHERE k.office_id = NEW.office_id AND k.box_no = NEW.box_no AND k.status = 'نزد مشتری'
       AND NOT EXISTS (SELECT 1 FROM core.rental r
                       WHERE r.office_id = k.office_id AND r.box_no = k.box_no AND r.contract_status = 'فعال');
    RETURN NULL;
END $$;
CREATE TRIGGER t20_rental_key_return AFTER UPDATE OF contract_status ON core.rental
    FOR EACH ROW WHEN (OLD.contract_status = 'فعال' AND NEW.contract_status <> 'فعال')
    EXECUTE FUNCTION rules.rental_key_return();

/* ===================================================================== 3. PO box and office capacity */
CREATE FUNCTION rules.po_box_validate() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_active   boolean;
    v_capacity integer;
    v_count    integer;
BEGIN
    v_active := EXISTS (SELECT 1 FROM core.rental r
                        WHERE r.office_id = NEW.office_id AND r.box_no = NEW.box_no AND r.contract_status = 'فعال');
    IF (NEW.status = 'اجاره‌شده') <> v_active THEN
        PERFORM util.fail('BR105', CASE WHEN v_active
            THEN 'این صندوق قرارداد فعال دارد؛ وضعیت آن باید «اجاره‌شده» بماند.'
            ELSE 'صندوق بدون قرارداد فعال نمی‌تواند «اجاره‌شده» باشد؛ برای اجاره، قرارداد ثبت کنید.' END);
    END IF;

    IF TG_OP = 'INSERT' OR NEW.office_id <> OLD.office_id THEN
        SELECT box_capacity INTO v_capacity FROM core.post_office WHERE office_id = NEW.office_id FOR UPDATE;
        SELECT count(*) INTO v_count FROM core.po_box WHERE office_id = NEW.office_id;
        IF v_count > v_capacity THEN
            PERFORM util.fail('BR106', format('ظرفیت صندوق این اداره (%s) تکمیل است.', v_capacity));
        END IF;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_po_box_validate AFTER INSERT OR UPDATE ON core.po_box
    FOR EACH ROW EXECUTE FUNCTION rules.po_box_validate();

CREATE FUNCTION rules.post_office_validate() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.manager_id IS NOT NULL
       AND EXISTS (SELECT 1 FROM core.employee e WHERE e.emp_id = NEW.manager_id AND e.office_id <> NEW.office_id) THEN
        PERFORM util.fail('BR107', 'مدیر اداره باید کارمند همان اداره باشد.');
    END IF;
    IF NEW.box_capacity < (SELECT count(*) FROM core.po_box b WHERE b.office_id = NEW.office_id) THEN
        PERFORM util.fail('BR108', 'ظرفیت اداره نمی‌تواند کمتر از تعداد صندوق‌های نصب‌شده باشد.');
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_post_office_validate AFTER INSERT OR UPDATE ON core.post_office
    FOR EACH ROW EXECUTE FUNCTION rules.post_office_validate();

/* ===================================================================== 4. Payment */
CREATE FUNCTION rules.payment_rules() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' AND EXISTS (SELECT 1 FROM core.rental r
                                    WHERE r.contract_no = NEW.contract_no AND r.contract_status = 'لغوشده') THEN
        PERFORM util.fail('BR420', 'برای قرارداد لغوشده نمی‌توان پرداخت ثبت کرد.');
    END IF;
    IF TG_OP = 'UPDATE' AND OLD.pay_status = 'موفق'
       AND (NEW.amount, NEW.contract_no, NEW.method) IS DISTINCT FROM (OLD.amount, OLD.contract_no, OLD.method) THEN
        PERFORM util.fail('BR421', 'مبلغ، قرارداد و روش یک پرداخت موفق قابل تغییر نیست.');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER t10_payment_rules BEFORE INSERT OR UPDATE ON core.payment
    FOR EACH ROW EXECUTE FUNCTION rules.payment_rules();

-- Constraint trigger: the successful payments of a contract never exceed its amount. The rental row
-- is locked, so two concurrent payments of one contract are checked one after the other.
CREATE FUNCTION rules.payment_total() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_amount numeric;
    v_paid   numeric;
BEGIN
    SELECT contract_amount INTO v_amount FROM core.rental WHERE contract_no = NEW.contract_no FOR UPDATE;
    v_paid := util.rental_paid(NEW.contract_no);
    IF v_paid > v_amount THEN
        PERFORM util.fail('BR109', format('جمع پرداخت‌های موفق (%s ریال) از مبلغ قرارداد (%s ریال) بیشتر می‌شود.', v_paid, v_amount));
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER t20_payment_total AFTER INSERT OR UPDATE ON core.payment
    DEFERRABLE INITIALLY IMMEDIATE
    FOR EACH ROW EXECUTE FUNCTION rules.payment_total();

-- A successful payment is a financial record: never deleted (set it to «ناموفق» if reversed).
CREATE FUNCTION rules.payment_before_delete() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.pay_status = 'موفق' THEN
        PERFORM util.fail('BR422', 'پرداخت موفق قابل حذف نیست؛ در صورت برگشت وجه، وضعیت آن را «ناموفق» کنید.');
    END IF;
    RETURN OLD;
END $$;
CREATE TRIGGER t10_payment_before_delete BEFORE DELETE ON core.payment
    FOR EACH ROW EXECUTE FUNCTION rules.payment_before_delete();

/* ===================================================================== 5. Employee */
CREATE FUNCTION rules.employee_validate() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_cur   integer := NEW.supervisor_id;
    v_steps integer := 0;
BEGIN
    IF EXISTS (SELECT 1 FROM core.post_office o WHERE o.manager_id = NEW.emp_id AND o.office_id <> NEW.office_id) THEN
        PERFORM util.fail('BR113', 'این کارمند مدیر اداره دیگری است؛ ابتدا مدیریت آن اداره را واگذار کنید.');
    END IF;
    -- Walk up the supervision chain; meeting the employee again means a cycle.
    WHILE v_cur IS NOT NULL AND v_steps < 10000 LOOP
        IF v_cur = NEW.emp_id THEN
            PERFORM util.fail('BR114', 'چرخه سرپرستی مجاز نیست (کارمند نمی‌تواند زیردست زیردستان خود باشد).');
        END IF;
        SELECT supervisor_id INTO v_cur FROM core.employee WHERE emp_id = v_cur;
        v_steps := v_steps + 1;
    END LOOP;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_employee_validate AFTER INSERT OR UPDATE OF office_id, supervisor_id ON core.employee
    FOR EACH ROW EXECUTE FUNCTION rules.employee_validate();

/* ===================================================================== 6. Parcel */
-- Workflow: new parcels start as «ثبت‌شده»; ثبت‌شده → در حال ارسال → تحویل‌شده | برگشتی;
-- the delivery data of a delivered parcel is frozen.
CREATE FUNCTION rules.parcel_status_flow() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'ثبت‌شده' THEN
            PERFORM util.fail('BR401', format('مرسوله %s: مرسوله جدید باید با وضعیت «ثبت‌شده» ثبت شود.', NEW.parcel_id));
        END IF;
        RETURN NEW;
    END IF;
    IF NOT util.is_valid_parcel_transition(OLD.status, NEW.status) THEN
        PERFORM util.fail('BR402', format('مرسوله %s: تغییر وضعیت از «%s» به «%s» مجاز نیست.', NEW.parcel_id, OLD.status, NEW.status));
    END IF;
    IF OLD.status = 'تحویل‌شده'
       AND (NEW.mailman_id, NEW.office_id, NEW.box_no, NEW.delivery_time, NEW.received_by, NEW.delivery_status)
           IS DISTINCT FROM (OLD.mailman_id, OLD.office_id, OLD.box_no, OLD.delivery_time, OLD.received_by, OLD.delivery_status) THEN
        PERFORM util.fail('BR403', format('مرسوله %s تحویل شده است؛ اطلاعات تحویل آن قابل تغییر نیست.', NEW.parcel_id));
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER t10_parcel_status_flow BEFORE INSERT OR UPDATE ON core.parcel
    FOR EACH ROW EXECUTE FUNCTION rules.parcel_status_flow();

-- Dates, weight limits, complete delivery data, and delivery to a really rented box by a mailman of that office.
CREATE FUNCTION rules.parcel_rules() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_newly_delivered boolean := NEW.status = 'تحویل‌شده' AND (TG_OP = 'INSERT' OR OLD.status <> 'تحویل‌شده');
BEGIN
    IF NEW.send_date > current_date THEN
        PERFORM util.fail('BR404', 'تاریخ ارسال نمی‌تواند در آینده باشد.');
    END IF;
    IF NEW.delivery_time < NEW.register_date OR NEW.delivery_time > localtimestamp + interval '5 minutes' THEN
        PERFORM util.fail('BR405', 'زمان تحویل باید بعد از زمان ثبت و قبل از اکنون باشد.');
    END IF;
    IF NEW.weight > 30 AND NEW.service_type <> 'ویژه' THEN
        PERFORM util.fail('BR406', 'مرسوله سنگین‌تر از ۳۰ کیلوگرم فقط با سرویس «ویژه» پذیرفته می‌شود.');
    END IF;
    IF NEW.weight > 2 AND EXISTS (SELECT 1 FROM core.letter l WHERE l.parcel_id = NEW.parcel_id) THEN
        PERFORM util.fail('BR407', 'وزن نامه نمی‌تواند بیشتر از ۲ کیلوگرم باشد.');
    END IF;
    IF NEW.status = 'تحویل‌شده' AND (NEW.delivery_time IS NULL OR NEW.delivery_status IS DISTINCT FROM 'موفق'
                                      OR nullif(btrim(NEW.received_by), '') IS NULL) THEN
        PERFORM util.fail('BR115', 'اطلاعات تحویل ناقص است (زمان تحویل، نتیجه «موفق» و نام تحویل‌گیرنده الزامی است).');
    END IF;
    IF v_newly_delivered THEN
        IF NOT EXISTS (SELECT 1 FROM core.rental r WHERE r.office_id = NEW.office_id AND r.box_no = NEW.box_no
                                                     AND r.contract_status = 'فعال') THEN
            PERFORM util.fail('BR408', 'صندوق مقصد قرارداد اجاره فعال ندارد؛ مرسوله را نمی‌توان در آن تحویل داد.');
        END IF;
        IF EXISTS (SELECT 1 FROM core.employee e WHERE e.emp_id = NEW.mailman_id AND e.office_id <> NEW.office_id) THEN
            PERFORM util.fail('BR409', 'نامه‌رسان باید کارمند همان اداره‌ای باشد که مرسوله در آن تحویل می‌شود.');
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER t20_parcel_rules BEFORE INSERT OR UPDATE ON core.parcel
    FOR EACH ROW EXECUTE FUNCTION rules.parcel_rules();

-- Only a parcel that is still «ثبت‌شده» and has no complaint may be deleted
-- (PostgreSQL has INSTEAD OF triggers only on views; a BEFORE DELETE trigger does the same job here).
CREATE FUNCTION rules.parcel_before_delete() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status <> 'ثبت‌شده' THEN
        PERFORM util.fail('BR410', 'فقط مرسوله‌ای که هنوز ارسال نشده (ثبت‌شده) قابل حذف است.');
    END IF;
    IF EXISTS (SELECT 1 FROM core.complaint c WHERE c.parcel_id = OLD.parcel_id) THEN
        PERFORM util.fail('BR411', 'برای این مرسوله شکایت ثبت شده است و قابل حذف نیست.');
    END IF;
    RETURN OLD;
END $$;
CREATE TRIGGER t10_parcel_before_delete BEFORE DELETE ON core.parcel
    FOR EACH ROW EXECUTE FUNCTION rules.parcel_before_delete();

-- Automatic tracking: an event when a parcel is registered and whenever its status changes.
-- Event number = last + 1; the time is always after the parcel's previous event.
CREATE FUNCTION rules.parcel_tracking() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_no   integer;
    v_last timestamp;
    -- Registration and delivery have their own time in the row; other changes happen now.
    v_at   timestamp := CASE WHEN TG_OP = 'INSERT' THEN coalesce(NEW.register_date, util.event_time())
                             WHEN NEW.status = 'تحویل‌شده' THEN coalesce(NEW.delivery_time, util.event_time())
                             ELSE util.event_time() END;
BEGIN
    SELECT coalesce(max(event_no), 0) + 1, max(event_at) INTO v_no, v_last
    FROM core.tracking_event WHERE parcel_id = NEW.parcel_id;
    IF v_last >= v_at THEN v_at := v_last + interval '1 second'; END IF;
    INSERT INTO core.tracking_event (parcel_id, event_no, event_at, status, location, description)
    VALUES (NEW.parcel_id, v_no, v_at,
            CASE NEW.status WHEN 'ثبت‌شده' THEN 'مرسوله ثبت شد'
                            WHEN 'در حال ارسال' THEN 'مرسوله ارسال شد و در مسیر است'
                            WHEN 'تحویل‌شده' THEN 'مرسوله تحویل شد'
                            WHEN 'برگشتی' THEN 'مرسوله به فرستنده برگشت داده شد' END,
            (SELECT office_name FROM core.post_office WHERE office_id = NEW.office_id),
            CASE WHEN NEW.status = 'تحویل‌شده' THEN 'تحویل‌گیرنده: ' || coalesce(NEW.received_by, '—')
                 ELSE 'ثبت خودکار توسط سیستم' END);
    RETURN NULL;
END $$;
CREATE TRIGGER t80_parcel_tracking_insert AFTER INSERT ON core.parcel
    FOR EACH ROW EXECUTE FUNCTION rules.parcel_tracking();
CREATE TRIGGER t80_parcel_tracking_update AFTER UPDATE OF status ON core.parcel
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION rules.parcel_tracking();

-- Letter or package, never both (disjoint specialisation); a letter weighs at most 2 kg.
CREATE FUNCTION rules.letter_disjoint() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM core.parcel p WHERE p.parcel_id = NEW.parcel_id AND p.weight > 2) THEN
        PERFORM util.fail('BR122', 'وزن نامه نمی‌تواند بیشتر از ۲ کیلوگرم باشد؛ آن را به‌عنوان «بسته» ثبت کنید.');
    END IF;
    IF EXISTS (SELECT 1 FROM core.package k WHERE k.parcel_id = NEW.parcel_id) THEN
        PERFORM util.fail('BR120', 'این مرسوله قبلاً به‌عنوان «بسته» ثبت شده است؛ یک مرسوله نمی‌تواند هم نامه و هم بسته باشد.');
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_letter_disjoint AFTER INSERT OR UPDATE ON core.letter
    FOR EACH ROW EXECUTE FUNCTION rules.letter_disjoint();

CREATE FUNCTION rules.package_disjoint() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM core.letter l WHERE l.parcel_id = NEW.parcel_id) THEN
        PERFORM util.fail('BR121', 'این مرسوله قبلاً به‌عنوان «نامه» ثبت شده است؛ یک مرسوله نمی‌تواند هم نامه و هم بسته باشد.');
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_package_disjoint AFTER INSERT OR UPDATE ON core.package
    FOR EACH ROW EXECUTE FUNCTION rules.package_disjoint();

-- Tracking history is append-only; events disappear only together with their parcel (ON DELETE CASCADE).
CREATE FUNCTION rules.tracking_append_only() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        PERFORM util.fail('BR412', 'رویدادهای رهگیری قابل ویرایش نیستند؛ برای اصلاح، رویداد جدید ثبت کنید.');
    END IF;
    IF EXISTS (SELECT 1 FROM core.parcel p WHERE p.parcel_id = OLD.parcel_id) THEN
        PERFORM util.fail('BR413', 'رویدادهای رهگیری قابل حذف نیستند (مگر همراه با حذف مرسوله).');
    END IF;
    RETURN OLD;
END $$;
CREATE TRIGGER t10_tracking_append_only BEFORE UPDATE OR DELETE ON core.tracking_event
    FOR EACH ROW EXECUTE FUNCTION rules.tracking_append_only();

/* ===================================================================== 7. Fleet */
CREATE FUNCTION rules.vehicle_mileage() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.mileage < OLD.mileage THEN
        PERFORM util.fail('BR430', format('کارکرد خودرو نمی‌تواند کمتر از مقدار قبلی (%s کیلومتر) شود.', OLD.mileage));
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER t10_vehicle_mileage BEFORE UPDATE OF mileage ON core.vehicle
    FOR EACH ROW EXECUTE FUNCTION rules.vehicle_mileage();

-- A retired vehicle is automatically taken from its mailman.
CREATE FUNCTION rules.vehicle_retire() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.mailman SET plate_no = NULL, vehicle_assign_date = NULL, start_km = NULL WHERE plate_no = NEW.plate_no;
    RETURN NULL;
END $$;
CREATE TRIGGER t20_vehicle_retire AFTER UPDATE OF status ON core.vehicle
    FOR EACH ROW WHEN (NEW.status = 'از رده خارج' AND OLD.status <> 'از رده خارج')
    EXECUTE FUNCTION rules.vehicle_retire();

-- Only an active vehicle may be assigned; the start km cannot exceed the vehicle's mileage
-- (one mailman per vehicle is the UNIQUE constraint uq_mailman_vehicle).
CREATE FUNCTION rules.mailman_vehicle() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_status  core.vehicle_status;
    v_mileage integer;
BEGIN
    IF NEW.plate_no IS NULL THEN RETURN NULL; END IF;
    SELECT status, mileage INTO v_status, v_mileage FROM core.vehicle WHERE plate_no = NEW.plate_no;
    IF (TG_OP = 'INSERT' OR OLD.plate_no IS DISTINCT FROM NEW.plate_no) AND v_status <> 'فعال' THEN
        PERFORM util.fail('BR431', 'فقط خودروی «فعال» را می‌توان به نامه‌رسان تحویل داد.');
    END IF;
    IF NEW.start_km > v_mileage THEN
        PERFORM util.fail('BR433', format('کیلومتر شروع نمی‌تواند بیشتر از کارکرد فعلی خودرو (%s) باشد.', v_mileage));
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_mailman_vehicle AFTER INSERT OR UPDATE OF plate_no, start_km ON core.mailman
    FOR EACH ROW EXECUTE FUNCTION rules.mailman_vehicle();

/* ===================================================================== 8. Keys */
-- «نزد مشتری» only for a box with an active contract and with an issue date; at most 3 keys per box.
CREATE FUNCTION rules.box_key_rules() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status = 'نزد مشتری' THEN
        IF NOT EXISTS (SELECT 1 FROM core.rental r WHERE r.office_id = NEW.office_id AND r.box_no = NEW.box_no
                                                     AND r.contract_status = 'فعال') THEN
            PERFORM util.fail('BR440', 'کلید فقط برای صندوقی که قرارداد فعال دارد به مشتری تحویل می‌شود.');
        END IF;
        IF NEW.issue_date IS NULL THEN
            PERFORM util.fail('BR441', 'برای کلید تحویل‌شده به مشتری، تاریخ تحویل الزامی است.');
        END IF;
    END IF;
    IF (SELECT count(*) FROM core.box_key k WHERE k.office_id = NEW.office_id AND k.box_no = NEW.box_no) > 3 THEN
        PERFORM util.fail('BR442', 'برای هر صندوق حداکثر ۳ کلید مجاز است.');
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER t10_box_key_rules AFTER INSERT OR UPDATE ON core.box_key
    FOR EACH ROW EXECUTE FUNCTION rules.box_key_rules();

/* ===================================================================== 9. Complaint */
-- باز → در حال بررسی → بسته (or باز → بسته); a closed complaint is final and needs a response.
CREATE FUNCTION rules.complaint_rules() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.follow_up_status = 'بسته'
           AND (NEW.subject, NEW.body, NEW.follow_up_status, NEW.priority, NEW.response, NEW.channel, NEW.customer_id, NEW.parcel_id)
               IS DISTINCT FROM
               (OLD.subject, OLD.body, OLD.follow_up_status, OLD.priority, OLD.response, OLD.channel, OLD.customer_id, OLD.parcel_id) THEN
            PERFORM util.fail('BR450', 'شکایت بسته‌شده قابل تغییر نیست.');
        END IF;
        IF OLD.follow_up_status = 'در حال بررسی' AND NEW.follow_up_status = 'باز' THEN
            PERFORM util.fail('BR451', 'شکایت در حال بررسی را نمی‌توان دوباره «باز» کرد.');
        END IF;
    END IF;
    IF NEW.follow_up_status = 'بسته' AND (NEW.response_date IS NULL OR nullif(btrim(NEW.response), '') IS NULL) THEN
        PERFORM util.fail('BR116', 'برای بستن شکایت، متن پاسخ و تاریخ پاسخ الزامی است.');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER t10_complaint_rules BEFORE INSERT OR UPDATE ON core.complaint
    FOR EACH ROW EXECUTE FUNCTION rules.complaint_rules();

/* ===================================================================== 10. INSTEAD OF triggers on the entry view
   One row of report.individual_customer_entry is two rows underneath (customer + individual_customer). */
CREATE FUNCTION rules.individual_entry_dml() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
        VALUES (NEW.name, 'حقیقی', NEW.email, NEW.postal_code, coalesce(NEW.join_date, current_date))
        RETURNING customer_id, join_date INTO NEW.customer_id, NEW.join_date;
        INSERT INTO core.individual_customer (customer_id, national_id, birth_date, gender, father_name, occupation)
        VALUES (NEW.customer_id, NEW.national_id, NEW.birth_date, NEW.gender, NEW.father_name, NEW.occupation);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        UPDATE core.customer SET name = NEW.name, email = NEW.email, postal_code = NEW.postal_code, join_date = NEW.join_date
         WHERE customer_id = OLD.customer_id;
        UPDATE core.individual_customer
           SET national_id = NEW.national_id, birth_date = NEW.birth_date, gender = NEW.gender,
               father_name = NEW.father_name, occupation = NEW.occupation
         WHERE customer_id = OLD.customer_id;
        RETURN NEW;
    ELSE
        DELETE FROM core.customer WHERE customer_id = OLD.customer_id;   -- the subtype row goes by ON DELETE CASCADE
        RETURN OLD;
    END IF;
END $$;
CREATE TRIGGER t10_individual_entry_dml INSTEAD OF INSERT OR UPDATE OR DELETE ON report.individual_customer_entry
    FOR EACH ROW EXECUTE FUNCTION rules.individual_entry_dml();

COMMIT;
\echo '04_rules.sql applied.'
