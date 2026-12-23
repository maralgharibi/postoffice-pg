-- PostOfficeDB on PostgreSQL — 09: SAMPLE DATA for demonstration and testing (not real people or companies).
-- Runs only when the database is empty (no province yet), in one transaction: everything or nothing.
-- Dates are relative to today, so "overdue", "expiring" and "delayed" reports stay meaningful.
-- Every row goes through the same triggers as the application's rows (box status, tracking, audit).
\set ON_ERROR_STOP on
SELECT NOT EXISTS (SELECT 1 FROM core.province) AS load_sample \gset
\if :load_sample
BEGIN;
SET client_min_messages = warning;

DO $$
DECLARE
    v_today date := current_date;
    v_now   timestamp := localtimestamp(0);
    reg_teh integer; reg_isf integer; reg_shz integer;
    off_teh integer; off_isf integer; off_shz integer;
    mgr_t integer; clk_t integer; mm_t integer;
    mgr_i integer; clk_i integer; mm_i integer;
    mgr_s integer; clk_s integer; mm_s integer;
    c1 integer; c2 integer; c3 integer; c4 integer; c5 integer; c6 integer;
    t_small integer; t_medium integer; t_large integer;
    r1 integer; r2 integer; r3 integer; r4 integer; r5 integer;
    v_no integer; v_at timestamp;
BEGIN
    /* ---------- Provinces, regions, addresses ---------- */
    INSERT INTO core.province (province_name, area_code) VALUES ('تهران', '021'), ('اصفهان', '031'), ('فارس', '071');
    INSERT INTO core.region (region_name, province_name, center_city, coverage_area)
    VALUES ('منطقه مرکزی تهران', 'تهران', 'تهران', 120.50) RETURNING region_id INTO reg_teh;
    INSERT INTO core.region (region_name, province_name, center_city, coverage_area)
    VALUES ('منطقه شمال اصفهان', 'اصفهان', 'اصفهان', 85.00) RETURNING region_id INTO reg_isf;
    INSERT INTO core.region (region_name, province_name, center_city, coverage_area)
    VALUES ('منطقه مرکزی شیراز', 'فارس', 'شیراز', 64.20) RETURNING region_id INTO reg_shz;

    INSERT INTO core.postal_address (postal_code, city, street, building_no) VALUES
        ('1113939111', 'تهران',  'خیابان امام خمینی',    '12'),
        ('1918913311', 'تهران',  'خیابان ولیعصر',        '245'),
        ('1595667811', 'تهران',  'خیابان کریمخان',       '18'),
        ('1465813111', 'تهران',  'خیابان ستارخان',       '77'),
        ('8143754311', 'اصفهان', 'خیابان چهارباغ عباسی', '41'),
        ('8174673441', 'اصفهان', 'خیابان هزارجریب',      '7'),
        ('7134845711', 'شیراز',  'خیابان زند',           '63'),
        ('7195734111', 'شیراز',  'بلوار معالی‌آباد',      '9');

    /* ---------- Post offices ---------- */
    INSERT INTO core.post_office (office_name, email, office_type, founded_date, postal_code, open_time, close_time, box_capacity, region_id)
    VALUES ('اداره پست مرکزی تهران', 'tehran.central@post.example', 'مرکزی', '1995-04-10', '1113939111', '07:30', '16:00', 20, reg_teh)
    RETURNING office_id INTO off_teh;
    INSERT INTO core.post_office (office_name, email, office_type, founded_date, postal_code, open_time, close_time, box_capacity, region_id)
    VALUES ('اداره پست چهارباغ اصفهان', 'isfahan.chaharbagh@post.example', 'شعبه', '2003-09-01', '8143754311', '08:00', '15:00', 12, reg_isf)
    RETURNING office_id INTO off_isf;
    INSERT INTO core.post_office (office_name, email, office_type, founded_date, postal_code, open_time, close_time, box_capacity, region_id)
    VALUES ('باجه پستی زند شیراز', NULL, 'باجه', '2012-02-15', '7134845711', '08:00', '14:00', 8, reg_shz)
    RETURNING office_id INTO off_shz;
    INSERT INTO core.post_office_phone (office_id, phone) VALUES
        (off_teh, '02166700000'), (off_teh, '02166700001'), (off_isf, '03132200000'), (off_shz, '07132300000');

    /* ---------- Employees (3 per office) and their subtypes ---------- */
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('مریم', 'احمدی', '0012345671', '1978-03-21', 'زن', 420000000, '2004-06-01', 'm.ahmadi@post.example', '1918913311', 'کارشناسی ارشد', 'رسمی', off_teh, '2004-06-01', 'مدیر اداره')
    RETURNING emp_id INTO mgr_t;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('علی', 'رضایی', '0023456782', '1990-07-11', 'مرد', 210000000, '2015-02-01', 'a.rezaei@post.example', '1595667811', 'کارشناسی', 'پیمانی', off_teh, '2015-02-01', 'متصدی باجه')
    RETURNING emp_id INTO clk_t;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('رضا', 'کریمی', '0034567893', '1993-01-05', 'مرد', 180000000, '2018-09-15', NULL, '1465813111', 'دیپلم', 'قراردادی', off_teh, '2018-09-15', 'نامه‌رسان')
    RETURNING emp_id INTO mm_t;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('زهرا', 'موسوی', '1271234564', '1982-11-30', 'زن', 360000000, '2008-03-01', 'z.mousavi@post.example', '8174673441', 'کارشناسی ارشد', 'رسمی', off_isf, '2008-03-01', 'مدیر اداره')
    RETURNING emp_id INTO mgr_i;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('حسین', 'نوری', '1282345675', '1995-05-17', 'مرد', 195000000, '2019-10-01', NULL, NULL, 'کاردانی', 'پیمانی', off_isf, '2019-10-01', 'متصدی باجه')
    RETURNING emp_id INTO clk_i;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('مهدی', 'صالحی', '1293456786', '1991-08-08', 'مرد', 175000000, '2017-04-20', NULL, NULL, 'دیپلم', 'قراردادی', off_isf, '2017-04-20', 'نامه‌رسان')
    RETURNING emp_id INTO mm_i;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('فاطمه', 'جعفری', '2281234567', '1985-02-14', 'زن', 330000000, '2011-01-10', 'f.jafari@post.example', '7195734111', 'کارشناسی', 'رسمی', off_shz, '2012-02-15', 'مسئول باجه')
    RETURNING emp_id INTO mgr_s;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('سارا', 'قاسمی', '2292345678', '1997-12-03', 'زن', 185000000, '2021-06-01', NULL, NULL, 'کارشناسی', 'قراردادی', off_shz, '2021-06-01', 'متصدی باجه')
    RETURNING emp_id INTO clk_s;
    INSERT INTO core.employee (first_name, last_name, national_id, birth_date, gender, salary, hire_date, email, postal_code, education, contract_type, office_id, work_start_date, position)
    VALUES ('امیر', 'حیدری', '2303456789', '1994-09-25', 'مرد', 170000000, '2020-03-01', NULL, NULL, 'دیپلم', 'قراردادی', off_shz, '2020-03-01', 'نامه‌رسان')
    RETURNING emp_id INTO mm_s;

    -- Supervision tree (3 levels): central manager -> branch managers -> staff.
    UPDATE core.employee SET supervisor_id = mgr_t, supervision_start_date = '2015-01-01' WHERE emp_id IN (mgr_i, mgr_s);
    UPDATE core.employee SET supervisor_id = mgr_t, supervision_start_date = '2018-01-01' WHERE emp_id IN (clk_t, mm_t);
    UPDATE core.employee SET supervisor_id = mgr_i, supervision_start_date = '2019-10-01' WHERE emp_id IN (clk_i, mm_i);
    UPDATE core.employee SET supervisor_id = mgr_s, supervision_start_date = '2021-06-01' WHERE emp_id IN (clk_s, mm_s);

    INSERT INTO core.manager (emp_id, appoint_date, management_level, management_bonus) VALUES
        (mgr_t, '2010-01-01', 'ارشد', 60000000), (mgr_i, '2014-05-01', 'میانی', 40000000), (mgr_s, '2016-08-01', 'پایه', 25000000);
    UPDATE core.post_office SET manager_id = mgr_t, manage_start_date = '2010-01-01' WHERE office_id = off_teh;
    UPDATE core.post_office SET manager_id = mgr_i, manage_start_date = '2014-05-01' WHERE office_id = off_isf;
    UPDATE core.post_office SET manager_id = mgr_s, manage_start_date = '2016-08-01' WHERE office_id = off_shz;

    INSERT INTO core.clerk (emp_id, counter_no, work_shift, access_level) VALUES
        (clk_t, 3, 'صبح', 3), (clk_i, 1, 'صبح', 2), (clk_s, 1, 'عصر', 2);
    INSERT INTO core.employee_phone (emp_id, phone) VALUES
        (mgr_t, '09121110001'), (clk_t, '09121110002'), (mm_t, '09121110003'), (mgr_i, '09131110001'), (mm_s, '09171110003');

    /* ---------- Vehicles and mailmen ---------- */
    INSERT INTO core.vehicle_model (model, vehicle_type, capacity) VALUES
        ('هوندا CG125', 'موتورسیکلت', 0.15), ('زامیاد Z24', 'وانت', 1.50), ('پژو پارس', 'خودرو', 0.40);
    INSERT INTO core.vehicle (plate_no, model, manufacture_year, color, mileage, insurance_expiry, status) VALUES
        ('11-ب-345-22', 'هوندا CG125', 2021, 'قرمز',    18500,  v_today + 12,  'فعال'),
        ('13-ج-678-33', 'زامیاد Z24',  2019, 'سفید',    96400,  v_today + 140, 'فعال'),
        ('63-د-912-44', 'پژو پارس',    2018, 'نقره‌ای', 154000, v_today - 5,   'در تعمیر');
    INSERT INTO core.mailman (emp_id, license_no, license_expiry, delivery_area, plate_no, vehicle_assign_date, start_km) VALUES
        (mm_t, 'LIC-T-90001', (v_today + interval '3 years')::date, 'منطقه ۶ تهران',      '11-ب-345-22', '2022-01-10', 2000),
        (mm_i, 'LIC-I-90002', (v_today + interval '2 years')::date, 'چهارباغ و هزارجریب', '13-ج-678-33', '2021-05-01', 61000),
        (mm_s, 'LIC-S-90003', (v_today + interval '1 year')::date,  'مرکز شیراز',         NULL, NULL, NULL);

    /* ---------- Customers (individual and organization) ---------- */
    INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
    VALUES ('نیما شریفی', 'حقیقی', 'nima.sharifi@mail.example', '1918913311', v_today - 420) RETURNING customer_id INTO c1;
    INSERT INTO core.individual_customer (customer_id, national_id, birth_date, gender, father_name, occupation)
    VALUES (c1, '0045678901', '1988-04-02', 'مرد', 'حسن', 'مهندس نرم‌افزار');
    INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
    VALUES ('لیلا کاظمی', 'حقیقی', 'leila.kazemi@mail.example', '8174673441', v_today - 500) RETURNING customer_id INTO c2;
    INSERT INTO core.individual_customer (customer_id, national_id, birth_date, gender, father_name, occupation)
    VALUES (c2, '1276543210', '1992-10-19', 'زن', 'محمود', 'پزشک');
    INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
    VALUES ('کامران یزدانی', 'حقیقی', NULL, '7195734111', v_today - 60) RETURNING customer_id INTO c3;
    INSERT INTO core.individual_customer (customer_id, national_id, birth_date, gender, father_name, occupation)
    VALUES (c3, '2287654321', '1979-06-30', 'مرد', 'رحیم', 'بازرگان');
    INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
    VALUES ('نسترن امینی', 'حقیقی', 'nastaran.amini@mail.example', '1465813111', v_today - 90) RETURNING customer_id INTO c4;
    INSERT INTO core.individual_customer (customer_id, national_id, birth_date, gender, father_name, occupation)
    VALUES (c4, '0056789012', '2000-01-25', 'زن', 'کیوان', 'دانشجو');
    INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
    VALUES ('شرکت نمونه آریا تجارت', 'حقوقی', 'info@arya.example', '1595667811', v_today - 300) RETURNING customer_id INTO c5;
    INSERT INTO core.organization_customer (customer_id, reg_no, company_name, national_company_id, economic_code, representative, activity_type)
    VALUES (c5, '458921', 'شرکت نمونه آریا تجارت', '10101234567', '411111111111', 'بهرام توکلی', 'بازرگانی');
    INSERT INTO core.customer (name, customer_type, email, postal_code, join_date)
    VALUES ('مؤسسه نمونه دانش‌گستر', 'حقوقی', 'contact@danesh.example', '8143754311', v_today - 150) RETURNING customer_id INTO c6;
    INSERT INTO core.organization_customer (customer_id, reg_no, company_name, national_company_id, economic_code, representative, activity_type)
    VALUES (c6, '773105', 'مؤسسه نمونه دانش‌گستر', '10107654321', '422222222222', 'شیوا رحمانی', 'آموزشی');
    INSERT INTO core.customer_phone (customer_id, phone) VALUES
        (c1, '09120000001'), (c1, '02188000001'), (c2, '09130000002'), (c3, '09170000003'),
        (c4, '09120000004'), (c5, '02188000005'), (c6, '03136000006');

    /* ---------- Tariffs, boxes ---------- */
    INSERT INTO core.tariff (title, box_size, annual_fee, deposit, discount_percent, valid_from)
    VALUES ('تعرفه صندوق کوچک', 'کوچک', 1200000, 300000, 0, '2025-01-01') RETURNING tariff_id INTO t_small;
    INSERT INTO core.tariff (title, box_size, annual_fee, deposit, discount_percent, valid_from)
    VALUES ('تعرفه صندوق متوسط', 'متوسط', 2000000, 500000, 5, '2025-01-01') RETURNING tariff_id INTO t_medium;
    INSERT INTO core.tariff (title, box_size, annual_fee, deposit, discount_percent, valid_from)
    VALUES ('تعرفه صندوق بزرگ', 'بزرگ', 3500000, 800000, 10, '2025-01-01') RETURNING tariff_id INTO t_large;

    INSERT INTO core.po_box (office_id, box_no, status, row_no, column_no, lock_type, install_date, tariff_id, tariff_apply_date) VALUES
        (off_teh, 1, 'آزاد', 1, 1, 'کلیدی', '2015-01-01', t_small,  '2025-01-01'),
        (off_teh, 2, 'آزاد', 1, 2, 'کلیدی', '2015-01-01', t_medium, '2025-01-01'),
        (off_teh, 3, 'آزاد', 1, 3, 'رمزی',  '2019-05-01', t_small,  '2025-01-01'),
        (off_teh, 4, 'آزاد', 2, 1, 'رمزی',  '2019-05-01', t_large,  '2025-01-01'),
        (off_teh, 5, 'آزاد', 2, 2, 'کلیدی', '2019-05-01', t_medium, '2025-01-01'),
        (off_teh, 6, 'خراب', 2, 3, 'کلیدی', '2015-01-01', t_small,  '2025-01-01'),
        (off_isf, 1, 'آزاد', 1, 1, 'کلیدی', '2010-03-01', t_small,  '2025-01-01'),
        (off_isf, 2, 'آزاد', 1, 2, 'کلیدی', '2010-03-01', t_medium, '2025-01-01'),
        (off_isf, 3, 'آزاد', 1, 3, 'رمزی',  '2020-07-01', t_large,  '2025-01-01'),
        (off_shz, 1, 'آزاد', 1, 1, 'کلیدی', '2012-02-15', t_small,  '2025-01-01'),
        (off_shz, 2, 'آزاد', 1, 2, 'کلیدی', '2012-02-15', t_small,  '2025-01-01');

    /* ---------- Rental contracts (the trigger sets the box status) ---------- */
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id, register_date)
    VALUES (c1, off_teh, 1, v_today - 200, v_today + 165, 1500000, clk_t, v_today - 200) RETURNING contract_no INTO r1;
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id, register_date)
    VALUES (c5, off_teh, 2, v_today - 100, v_today + 265, 2400000, clk_t, v_today - 100) RETURNING contract_no INTO r2;
    -- Still "active" although its end date has passed: shows up in the overdue report.
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id, register_date)
    VALUES (c2, off_isf, 1, v_today - 400, v_today - 35, 1500000, clk_i, v_today - 400) RETURNING contract_no INTO r3;
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id, register_date)
    VALUES (c3, off_shz, 1, v_today - 30, v_today + 335, 1500000, clk_s, v_today - 30) RETURNING contract_no INTO r4;
    INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, contract_status, clerk_id, register_date)
    VALUES (c4, off_teh, 3, v_today - 60, v_today + 305, 1500000, 'لغوشده', clk_t, v_today - 60) RETURNING contract_no INTO r5;

    -- Keys after the contracts: a key can be with the customer only for a box with an active contract.
    INSERT INTO core.box_key (office_id, box_no, key_no, serial_no, key_type, issue_date, status) VALUES
        (off_teh, 1, 1, 'K-TEH-0001-A', 'اصلی', v_today - 200, 'نزد مشتری'),
        (off_teh, 1, 2, 'K-TEH-0001-B', 'یدک',  NULL,          'نزد اداره'),
        (off_teh, 2, 1, 'K-TEH-0002-A', 'اصلی', v_today - 100, 'نزد مشتری'),
        (off_isf, 1, 1, 'K-ISF-0001-A', 'اصلی', v_today - 400, 'نزد مشتری'),
        (off_shz, 1, 1, 'K-SHZ-0001-A', 'اصلی', NULL,          'نزد اداره');

    /* ---------- Payments ---------- */
    INSERT INTO core.payment (tracking_code, amount, pay_date, method, transaction_no, bank, pay_status, contract_no, installment_no) VALUES
        ('PAY-SAMPLE-0001', 1500000, v_now - interval '200 days', 'نقدی',     NULL,        NULL,    'موفق',   r1, 1),
        ('PAY-SAMPLE-0002', 1500000, v_now - interval '100 days', 'کارت',     'TX-700101', 'ملت',   'موفق',   r2, 1),
        ('PAY-SAMPLE-0003',  500000, v_now - interval '40 days',  'اینترنتی', 'TX-700102', 'سامان', 'موفق',   r2, 2),
        ('PAY-SAMPLE-0004', 1000000, v_now - interval '400 days', 'نقدی',     NULL,        NULL,    'موفق',   r3, 1),
        ('PAY-SAMPLE-0005',  200000, v_now - interval '29 days',  'کارت',     'TX-700103', 'ملی',   'ناموفق', r4, 1),
        ('PAY-SAMPLE-0006',  900000, v_now - interval '28 days',  'کارت',     'TX-700104', 'ملی',   'موفق',   r4, 2);

    /* ---------- Parcels (the registration event is written by the tracking trigger) ---------- */
    INSERT INTO core.parcel (parcel_id, weight, send_date, receiver_name, receiver_phone, receiver_postal_code, declared_value, priority, service_type, sender_id, register_date) VALUES
        ('IRSAMPLE000001',  0.050, v_today - 6,  'نیما شریفی',            '09120000001', '1918913311', 0,        'عادی', 'سفارشی', c2, v_now - interval '6 days'),
        ('IRSAMPLE000002',  4.200, v_today - 3,  'مؤسسه نمونه دانش‌گستر', '03136000006', '8143754311', 25000000, 'فوری', 'پیشتاز', c5, v_now - interval '3 days'),
        ('IRSAMPLE000003',  0.020, v_today,      'کامران یزدانی',         '09170000003', '7195734111', 0,        'عادی', 'عادی',   c1, v_now - interval '2 hours'),
        ('IRSAMPLE000004',  1.750, v_today - 9,  'لیلا کاظمی',            '09130000002', '8174673441', 8000000,  'عادی', 'سفارشی', c6, v_now - interval '9 days'),
        ('IRSAMPLE000005',  0.030, v_today - 12, 'گیرنده نامعلوم',        NULL,          '1465813111', 0,        'عادی', 'عادی',   c2, v_now - interval '12 days'),
        ('IRSAMPLE000006', 12.500, v_today,      'شرکت نمونه آریا تجارت', '02188000005', '1595667811', 60000000, 'فوری', 'ویژه',   c3, v_now - interval '1 hour');
    INSERT INTO core.letter (parcel_id, letter_type, page_count, envelope_size) VALUES
        ('IRSAMPLE000001', 'سفارشی', 3, 'A4'), ('IRSAMPLE000003', 'عادی', 1, 'A5'), ('IRSAMPLE000005', 'عادی', 2, 'A5');
    INSERT INTO core.package (parcel_id, content, length, width, height, is_fragile, packaging_type) VALUES
        ('IRSAMPLE000002', 'کتاب و لوازم آموزشی', 40, 30, 20, false, 'کارتن'),
        ('IRSAMPLE000004', 'ظروف سرامیکی',        35, 25, 25, true,  'کارتن با ضربه‌گیر'),
        ('IRSAMPLE000006', 'قطعات الکترونیکی',    60, 40, 40, true,  'جعبه چوبی');

    -- Move parcels through the workflow at past times (util.event_time() reads postoffice.event_at,
    -- which only the deploying owner may set). Each status change adds a tracking event.
    PERFORM set_config('postoffice.event_at', (v_now - interval '6 days' + interval '3 hours')::text, true);
    UPDATE core.parcel SET status = 'در حال ارسال' WHERE parcel_id = 'IRSAMPLE000001';
    PERFORM set_config('postoffice.event_at', (v_now - interval '9 days' + interval '4 hours')::text, true);
    UPDATE core.parcel SET status = 'در حال ارسال' WHERE parcel_id = 'IRSAMPLE000004';
    PERFORM set_config('postoffice.event_at', (v_now - interval '12 days' + interval '2 hours')::text, true);
    UPDATE core.parcel SET status = 'در حال ارسال' WHERE parcel_id = 'IRSAMPLE000005';
    PERFORM set_config('postoffice.event_at', (v_now - interval '3 days' + interval '1 hour')::text, true);
    UPDATE core.parcel SET status = 'در حال ارسال' WHERE parcel_id = 'IRSAMPLE000002';
    PERFORM set_config('postoffice.event_at', (v_now - interval '3 days' + interval '9 hours')::text, true);
    CALL api.add_tracking_event('IRSAMPLE000002', 'رسید به مرکز مبادلات', 'مرکز مبادلات تهران', 'در انتظار ارسال به اصفهان', v_no, v_at);

    -- Deliveries: the delivery event takes the parcel's delivery time.
    UPDATE core.parcel
       SET status = 'تحویل‌شده', mailman_id = mm_t, office_id = off_teh, box_no = 1,
           delivery_time = register_date + interval '30 hours', received_by = 'نیما شریفی', delivery_status = 'موفق'
     WHERE parcel_id = 'IRSAMPLE000001';
    UPDATE core.parcel
       SET status = 'تحویل‌شده', mailman_id = mm_i, office_id = off_isf, box_no = 1,
           delivery_time = register_date + interval '52 hours', received_by = 'لیلا کاظمی', delivery_status = 'موفق'
     WHERE parcel_id = 'IRSAMPLE000004';
    PERFORM set_config('postoffice.event_at', (v_now - interval '3 days')::text, true);
    UPDATE core.parcel SET status = 'برگشتی' WHERE parcel_id = 'IRSAMPLE000005';
    PERFORM set_config('postoffice.event_at', '', true);

    /* ---------- Complaints ---------- */
    INSERT INTO core.complaint (subject, body, register_date, follow_up_status, priority, channel, customer_id, parcel_id) VALUES
        ('برگشت خوردن نامه', 'نامه ارسالی من بدون اطلاع قبلی برگشت داده شد. لطفاً علت را بررسی کنید.',
         v_now - interval '2 days', 'باز', 'مهم', 'تلفنی', c2, 'IRSAMPLE000005'),
        ('تأخیر در تحویل بسته', 'بسته پیشتاز ارسالی هنوز به مقصد نرسیده است.',
         v_now - interval '1 day', 'باز', 'فوری', 'حضوری', c5, 'IRSAMPLE000002'),
        ('درخواست کلید یدک', 'برای صندوق پستی خود به کلید یدک نیاز دارم.',
         v_now - interval '5 days', 'در حال بررسی', 'عادی', 'اینترنتی', c1, NULL);
    INSERT INTO core.complaint (subject, body, register_date, follow_up_status, priority, response, response_date, channel, customer_id, parcel_id) VALUES
        ('برخورد نامناسب', 'در مراجعه حضوری زمان انتظار طولانی بود.', v_now - interval '10 days', 'بسته', 'عادی',
         'از شکیبایی شما سپاسگزاریم؛ یک باجه دیگر در ساعات شلوغ فعال شد.', v_now - interval '8 days', 'حضوری', c3, NULL);
END $$;

REFRESH MATERIALIZED VIEW report.office_monthly_revenue_cache;
COMMIT;
\echo '09_sample_data.sql: sample data loaded.'
\else
\echo '09_sample_data.sql: the database already has data; sample data not loaded.'
\endif
