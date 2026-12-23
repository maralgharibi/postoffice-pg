-- PostOfficeDB on PostgreSQL — 10: database tests. Everything runs in one transaction that is
-- ROLLED BACK at the end, so the data is unchanged. Needs the sample data (09).
-- Run it as the application role, so that the grants are tested too:
--   psql "$DATABASE_URL" -f sql/10_tests.sql          (tools/deploy.sh --test does this)
-- A failed check stops the script with an error naming the check; the last line says how many passed.
\set ON_ERROR_STOP on
\set QUIET on
BEGIN;
SET client_min_messages = notice;

CREATE TEMP TABLE test_log (n serial, label text) ON COMMIT DROP;

-- The statement must fail with this SQLSTATE (BRxxx = business rule; 23xxx = constraint).
CREATE FUNCTION pg_temp.expect_error(p_label text, p_state text, p_sql text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE = p_state THEN
            INSERT INTO test_log (label) VALUES (p_label);
            RETURN;
        END IF;
        RAISE EXCEPTION 'FAIL «%»: expected %, got % — %', p_label, p_state, SQLSTATE, SQLERRM;
    END;
    RAISE EXCEPTION 'FAIL «%»: expected error %, but the statement succeeded', p_label, p_state;
END $$;

CREATE FUNCTION pg_temp.check(p_label text, p_ok boolean) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL «%»', p_label; END IF;
    INSERT INTO test_log (label) VALUES (p_label);
END $$;

-- Each check prints an empty row; hide them. Failures still reach stderr and stop the script.
\o /dev/null
/* ===================================================================== 1. Sample data and triggers */
SELECT pg_temp.check('sample: 6 parcels, 6 customers, 11 boxes',
    (SELECT count(*) FROM core.parcel) = 6 AND (SELECT count(*) FROM core.customer) = 6 AND (SELECT count(*) FROM core.po_box) = 11);
SELECT pg_temp.check('box status follows contracts (4 rented, 1 broken)',
    (SELECT count(*) FROM core.po_box WHERE status = 'اجاره‌شده') = 4 AND (SELECT count(*) FROM core.po_box WHERE status = 'خراب') = 1);
SELECT pg_temp.check('every parcel has a registration event',
    NOT EXISTS (SELECT 1 FROM core.parcel p WHERE NOT EXISTS (SELECT 1 FROM core.tracking_event t WHERE t.parcel_id = p.parcel_id AND t.event_no = 1)));
SELECT pg_temp.check('timeline of IRSAMPLE000001 is in time order and ends with delivery',
    (SELECT bool_and(minutes_since_previous IS NULL OR minutes_since_previous > 0) FROM report.tracking_timeline WHERE parcel_id = 'IRSAMPLE000001')
    AND (SELECT status FROM report.latest_tracking WHERE parcel_id = 'IRSAMPLE000001') = 'مرسوله تحویل شد');
SELECT pg_temp.check('audit log recorded the parcel changes',
    (SELECT count(*) FROM audit.change_log WHERE table_name = 'parcel') >= 6);
SELECT pg_temp.check('generated column package.volume_cm3', (SELECT volume_cm3 FROM core.package WHERE parcel_id = 'IRSAMPLE000002') = 24000);
SELECT set_config('postoffice.event_at', '2000-01-01 00:00', true) AS back_date \gset
SELECT pg_temp.check('only the owner can back-date tracking events',
    (util.event_time() > '2020-01-01') = NOT pg_has_role(session_user, 'postoffice_owner', 'MEMBER'));
SELECT set_config('postoffice.event_at', '', true) AS back_date \gset

/* ===================================================================== 2. Declarative constraints */
SELECT pg_temp.expect_error('domain: postal code must be 10 digits', '23514',
    $$INSERT INTO core.postal_address (postal_code, city, street) VALUES ('12345', 'تهران', 'آزمایش')$$);
SELECT pg_temp.expect_error('domain: tracking code pattern', '23514',
    format($$CALL api.register_parcel(p_sender_id => %L, p_parcel_kind => 'نامه',
                               p_receiver_name => 'آزمون', p_weight => 0.1, p_parcel_id => 'bad-code!')$$,
           (SELECT min(customer_id) FROM core.customer)));
SELECT pg_temp.expect_error('subtype FK: an individual customer cannot get an organization row', '23503',
    $$INSERT INTO core.organization_customer (customer_id, reg_no, company_name, national_company_id, economic_code)
      SELECT customer_id, 'X1', 'آزمون', '19999999999', '499999999999' FROM core.customer WHERE name = 'نیما شریفی'$$);
SELECT pg_temp.expect_error('unique: national id', '23505',
    $$CALL api.create_individual_customer(p_name => 'تکراری', p_national_id => '0045678901')$$);
SELECT pg_temp.expect_error('partial unique index: one active contract per box (even a later one)', '23505',
    $$INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, clerk_id)
      SELECT r.customer_id, r.office_id, r.box_no, r.end_date + 1, r.end_date + 100, 1000000, r.clerk_id
      FROM core.rental r WHERE r.contract_status = 'فعال' LIMIT 1$$);
SELECT pg_temp.expect_error('EXCLUDE: overlapping (finished) contract periods of one box', '23P01',
    $$INSERT INTO core.rental (customer_id, office_id, box_no, start_date, end_date, contract_amount, contract_status, clerk_id)
      SELECT r.customer_id, r.office_id, r.box_no, r.start_date - 10, r.start_date + 10, 1000000, 'پایان‌یافته', r.clerk_id
      FROM core.rental r WHERE r.contract_status = 'فعال' LIMIT 1$$);
SELECT pg_temp.expect_error('check: delivery data all or nothing', '23514',
    $$UPDATE core.parcel SET mailman_id = (SELECT min(emp_id) FROM core.mailman) WHERE parcel_id = 'IRSAMPLE000003'$$);

/* ===================================================================== 3. Business rules (triggers and api) */
SELECT pg_temp.expect_error('BR122 a letter weighs at most 2 kg', 'BR122',
    format($$CALL api.register_parcel(p_sender_id => %L, p_parcel_kind => 'نامه',
                               p_receiver_name => 'آزمون', p_weight => 3)$$,
           (SELECT min(customer_id) FROM core.customer)));
SELECT pg_temp.expect_error('BR014 a delivered parcel cannot be dispatched', 'BR014',
    $$CALL api.dispatch_parcel('IRSAMPLE000001')$$);
SELECT pg_temp.expect_error('BR402 status cannot go back', 'BR402',
    $$UPDATE core.parcel SET status = 'ثبت‌شده' WHERE parcel_id = 'IRSAMPLE000002'$$);
SELECT pg_temp.expect_error('BR412 tracking events are append-only', 'BR412',
    $$UPDATE core.tracking_event SET location = 'x' WHERE parcel_id = 'IRSAMPLE000001'$$);
SELECT pg_temp.expect_error('BR410 only a registered parcel can be deleted', 'BR410',
    $$CALL api.delete_parcel('IRSAMPLE000002')$$);
SELECT pg_temp.expect_error('BR162 payment larger than the balance', 'BR162',
    format($$CALL api.register_payment(p_contract_no => %L, p_amount => 999000000, p_method => 'نقدی')$$,
           (SELECT contract_no FROM core.rental WHERE contract_status = 'فعال' ORDER BY contract_no LIMIT 1)));
SELECT pg_temp.expect_error('BR109 successful payments cannot exceed the contract (constraint trigger)', 'BR109',
    $$INSERT INTO core.payment (tracking_code, amount, method, contract_no)
      SELECT 'TEST-OVERPAY', contract_amount, 'نقدی', contract_no FROM core.rental WHERE contract_status = 'فعال' ORDER BY contract_no LIMIT 1$$);
SELECT pg_temp.expect_error('BR511 a customer with history cannot be deleted', 'BR511',
    format($$CALL api.delete_customer(%L)$$, (SELECT customer_id FROM core.customer WHERE name = 'نیما شریفی')));
SELECT pg_temp.expect_error('BR114 no supervision cycle', 'BR114',
    $$UPDATE core.employee SET supervisor_id = (SELECT emp_id FROM core.employee WHERE national_id = '0023456782'),
                               supervision_start_date = current_date
      WHERE national_id = '0012345671'$$);
SELECT pg_temp.expect_error('BR450 a closed complaint is final', 'BR450',
    $$UPDATE core.complaint SET priority = 'فوری' WHERE follow_up_status = 'بسته'$$);
SELECT pg_temp.expect_error('BR151 a broken box cannot be rented', 'BR151',
    (SELECT format($$CALL api.create_rental(p_customer_id => %L, p_office_id => %L, p_box_no => %L,
                             p_start_date => current_date, p_end_date => current_date + 365, p_clerk_id => %L)$$,
                   (SELECT min(customer_id) FROM core.customer), b.office_id, b.box_no, (SELECT min(emp_id) FROM core.clerk))
     FROM core.po_box b WHERE b.status = 'خراب' LIMIT 1));
SELECT pg_temp.expect_error('BR430 mileage never decreases', 'BR430',
    $$CALL api.update_mileage('13-ج-678-33', 10)$$);
SELECT pg_temp.expect_error('BR431 only an active vehicle can be assigned', 'BR431',
    format($$CALL api.assign_vehicle(p_emp_id => %L, p_plate_no => '63-د-912-44')$$,
           (SELECT m.emp_id FROM core.mailman m WHERE m.plate_no IS NULL LIMIT 1)));
SELECT pg_temp.expect_error('BR571 parameter validation', 'BR571', $$SELECT * FROM api.average_delivery_time('weekday')$$);

/* ===================================================================== 4. Transactions through the api */
DO $$
DECLARE
    v_office integer := (SELECT office_id FROM core.post_office WHERE office_name = 'اداره پست مرکزی تهران');
    v_clerk  integer := (SELECT c.emp_id FROM core.clerk c JOIN core.employee e ON e.emp_id = c.emp_id WHERE e.office_id = v_office);
    v_mail   integer := (SELECT m.emp_id FROM core.mailman m JOIN core.employee e ON e.emp_id = m.emp_id WHERE e.office_id = v_office);
    v_cust   integer;
    v_contract integer; v_amount numeric; v_end date; v_key smallint; v_pay text; v_balance numeric;
    v_parcel text; v_postage numeric;
    v_new integer; v_s date; v_e date; v_a numeric;
    -- PL/pgSQL CALL needs a variable for every INOUT parameter, even one with a default.
    v_code text; v_inst smallint; v_rest numeric; v_refund numeric; v_cancelled integer; v_keys integer;
BEGIN
    -- New individual customer, then a box rental with key and first payment in one call.
    CALL api.create_individual_customer(p_name => 'مشتری آزمون', p_national_id => '0099999991', p_phone => '09123334444',
                                        r_customer_id => v_cust);
    CALL api.open_box_rental(p_customer_id => v_cust, p_office_id => v_office, p_box_no => 4, p_clerk_id => v_clerk,
                             p_months => 12, p_first_payment => 1000000,
                             r_contract_no => v_contract, r_contract_amount => v_amount, r_end_date => v_end,
                             r_key_no => v_key, r_payment_code => v_pay, r_balance => v_balance);
    PERFORM pg_temp.check('open_box_rental: contract, key and payment',
        v_contract IS NOT NULL AND v_key IS NOT NULL AND v_pay LIKE 'PAY%' AND v_balance = v_amount - 1000000
        AND (SELECT status FROM core.po_box WHERE office_id = v_office AND box_no = 4) = 'اجاره‌شده'
        AND (SELECT status FROM core.box_key WHERE office_id = v_office AND box_no = 4 AND key_no = v_key) = 'نزد مشتری');
    PERFORM pg_temp.expect_error('BR538 the same box cannot be opened twice', 'BR538',
        format('CALL api.open_box_rental(p_customer_id => %s, p_office_id => %s, p_box_no => 4, p_clerk_id => %s)', v_cust, v_office, v_clerk));

    -- Renewal needs a settled balance; settle it, renew, and the box stays rented with the keys.
    PERFORM pg_temp.expect_error('BR534 renewal needs a settled balance', 'BR534', format('CALL api.renew_rental(%s)', v_contract));
    CALL api.register_payment(p_contract_no => v_contract, p_amount => v_balance, p_method => 'کارت', p_bank => 'ملت',
                              p_transaction_no => 'TX-TEST-1',
                              r_tracking_code => v_code, r_installment_no => v_inst, r_remaining_balance => v_rest);
    CALL api.renew_rental(p_contract_no => v_contract, p_months => 6, r_new_contract_no => v_new, r_start_date => v_s,
                          r_end_date => v_e, r_contract_amount => v_a);
    PERFORM pg_temp.check('renew_rental: old contract ended, new one active, key still with the customer',
        (SELECT contract_status FROM core.rental WHERE contract_no = v_contract) = 'پایان‌یافته'
        AND (SELECT contract_status FROM core.rental WHERE contract_no = v_new) = 'فعال'
        AND (SELECT status FROM core.box_key WHERE office_id = v_office AND box_no = 4 AND key_no = v_key) = 'نزد مشتری');

    -- A package from registration to delivery in the new box.
    CALL api.register_parcel(p_sender_id => v_cust, p_parcel_kind => 'بسته', p_receiver_name => 'گیرنده آزمون', p_weight => 2.5,
                             p_length => 30, p_width => 20, p_height => 10, p_service_type => 'پیشتاز',
                             r_parcel_id => v_parcel, r_postage => v_postage);
    PERFORM pg_temp.check('register_parcel: generated tracking code and postage', v_parcel ~ '^IR[0-9]{12}$' AND v_postage > 0);
    CALL api.dispatch_parcel(v_parcel);
    PERFORM * FROM api.process_delivery(p_parcel_id => v_parcel, p_mailman_id => v_mail, p_box_no => 4, p_received_by => 'مشتری آزمون',
                                        p_note => 'آزمون');
    PERFORM pg_temp.check('process_delivery: delivered, 4 tracking events',
        (SELECT status FROM core.parcel WHERE parcel_id = v_parcel) = 'تحویل‌شده'
        AND (SELECT count(*) FROM core.tracking_event WHERE parcel_id = v_parcel) = 4);
    PERFORM pg_temp.check('next actions of a delivered parcel: none', NOT EXISTS (SELECT 1 FROM api.get_parcel_next_actions(v_parcel)));

    -- Cancel with settlement returns the keys to the office and frees the box.
    CALL api.cancel_rental_with_settlement(p_contract_no => v_new, r_refund_amount => v_refund,
                                           r_pending_payments_cancelled => v_cancelled, r_keys_at_office => v_keys);
    PERFORM pg_temp.check('cancel_rental_with_settlement: box free, keys at the office',
        (SELECT status FROM core.po_box WHERE office_id = v_office AND box_no = 4) = 'آزاد'
        AND NOT EXISTS (SELECT 1 FROM core.box_key WHERE office_id = v_office AND box_no = 4 AND status = 'نزد مشتری'));
END $$;

SELECT pg_temp.check('bulk_dispatch_parcels: one sent, one rejected, one unknown',
    (SELECT string_agg(left(result, 4), ',' ORDER BY parcel_id) FROM api.bulk_dispatch_parcels('IRSAMPLE000003, irsample000001, NOPE123456'))
    = 'رد ش,ارسا,یافت');
SELECT pg_temp.check('daily_closing: every step succeeded', (SELECT bool_and(result = 'موفق') AND count(*) = 4 FROM api.daily_closing()));
SELECT pg_temp.check('overdue contract was expired by daily_closing', NOT EXISTS (SELECT 1 FROM report.overdue_rentals));
-- A WITH … INSERT may only stand at the top level, so insert first and check afterwards.
INSERT INTO report.individual_customer_entry (name, national_id, gender) VALUES ('ورود از نما', '0099999992', 'زن');
SELECT pg_temp.check('entry view: INSERT through the INSTEAD OF trigger',
    EXISTS (SELECT 1 FROM core.customer c JOIN core.individual_customer i USING (customer_id)
            WHERE i.national_id = '0099999992' AND c.name = 'ورود از نما'));
SELECT pg_temp.check('full-text search in complaints', EXISTS (SELECT 1 FROM api.search_complaints('تأخیر')));
SELECT pg_temp.check('search_customers pages and counts', (SELECT max(total_rows) FROM api.search_customers(p_page_size => 2)) >= 6);

/* ===================================================================== 5. Every api function runs */
-- Each function whose parameters all have defaults is called; refcursor results are fetched.
DO $$
DECLARE
    f record; c refcursor; n integer := 0; rows bigint;
BEGIN
    FOR f IN SELECT p.oid::regproc AS name, p.prorettype = 'refcursor'::regtype AS is_cursor
             FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace
             WHERE s.nspname = 'api' AND p.prokind = 'f' AND p.pronargs = p.pronargdefaults AND p.proname NOT LIKE '\_%'
             ORDER BY p.proname
    LOOP
        IF f.is_cursor THEN
            FOR c IN EXECUTE format('SELECT * FROM %s()', f.name) LOOP
                MOVE FORWARD ALL IN c;
                CLOSE c;
            END LOOP;
        ELSE
            EXECUTE format('SELECT count(*) FROM %s()', f.name) INTO rows;
        END IF;
        n := n + 1;
    END LOOP;
    PERFORM pg_temp.check(format('%s api functions without required parameters ran', n), n >= 25);
END $$;

DO $$
DECLARE
    o integer := (SELECT min(office_id) FROM core.post_office);
    o2 integer := (SELECT max(office_id) FROM core.post_office);
    cu integer := (SELECT customer_id FROM core.customer WHERE name = 'نیما شریفی');
    k integer := (SELECT min(contract_no) FROM core.rental);
    c refcursor; n integer := 0;
BEGIN
    PERFORM * FROM api.available_boxes(o);
    PERFORM * FROM api.office_employees(o);
    PERFORM * FROM api.office_revenue(o);
    PERFORM * FROM api.office_daily_report(o);
    PERFORM * FROM api.compare_offices(o, o2);
    PERFORM * FROM api.customer_details(cu);
    PERFORM * FROM api.customer_rentals(cu);
    PERFORM * FROM api.customer_balance_statement(cu);
    PERFORM * FROM api.rental_balance(k);
    PERFORM * FROM api.payment_installment_plan(k, 3);
    PERFORM * FROM api.parcel_details('IRSAMPLE000002');
    PERFORM * FROM api.parcel_cost_breakdown('IRSAMPLE000006');
    PERFORM * FROM api.calculate_parcel_cost(1.2, 'سفارشی');
    PERFORM * FROM api.validate_parcel_transition('IRSAMPLE000002', 'تحویل‌شده');
    PERFORM * FROM api.office_revenue_by_date_range(current_date - 365, current_date);
    PERFORM * FROM api.audit_trail('parcel', 'IRSAMPLE000001');
    FOR c IN SELECT * FROM api.track_parcel_full('IRSAMPLE000002') LOOP n := n + 1; CLOSE c; END LOOP;
    PERFORM pg_temp.check('track_parcel_full returns two cursors', n = 2);
    n := 0;
    FOR c IN SELECT * FROM api.customer_activity_report(cu) LOOP n := n + 1; CLOSE c; END LOOP;
    PERFORM pg_temp.check('customer_activity_report returns four cursors', n = 4);
    PERFORM pg_temp.check('api functions with parameters ran', true);
    PERFORM pg_temp.check('validate_parcel_transition says in transit → delivered is allowed',
        (SELECT is_valid FROM api.validate_parcel_transition('IRSAMPLE000002', 'تحویل‌شده')));
END $$;

\o
SELECT format('%s tests passed.', count(*)) AS result FROM test_log;
ROLLBACK;
