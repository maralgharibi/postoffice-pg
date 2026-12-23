"""Developer tool (not needed to run the system): regenerates sql/07_api_catalog.sql and
postoffice/labels.py from the Persian catalog of the earlier SQL Server version
(/root/pro_database/postoffice_flask/catalog.py). Run: python3 -I tools/gen_api_catalog.py
"""
import re, runpy, sys
cat = runpy.run_path('/root/pro_database/postoffice_flask/catalog.py')
procs = cat['PROCEDURES']
sql = open('/root/pro_database/postoffice_pg/sql/05_api_operations.sql').read() + open('/root/pro_database/postoffice_pg/sql/06_api_reports.sql').read()
defined = set(re.findall(r'CREATE (?:FUNCTION|PROCEDURE) api\.([a-z_0-9]+)\(', sql))
def snake(n):
    n = n[4:]
    n = re.sub(r'([A-Z]+)([A-Z][a-z])', r'\1_\2', n)
    n = re.sub(r'([a-z0-9])([A-Z])', r'\1_\2', n)
    return n.lower()
mapped = {}
for k, v in procs.items():
    s = snake(k)
    mapped[s] = v
    if s not in defined: print('MISSING', k, s, file=sys.stderr)
for d in sorted(defined - set(mapped)): print('UNCOMMENTED', d, file=sys.stderr)
for s, (g, t, d) in mapped.items():
    if re.search(r'OUTPUT|PIVOT|SAVEPOINT|ROLLUP|GROUPING|TVF|جدولی|THROW|sp_|T-SQL|APPLY|JSON|خروجی', g+t+d):
        print('REVIEW', s, '|', t, '|', d, file=sys.stderr)

over = {
 'customer_rentals': (None, None, 'همه قراردادهای یک مشتری با مبلغ پرداخت‌شده و مانده (تابع جدولی SQL).'),
 'bulk_dispatch_parcels': (None, None, 'فهرست کدها (با ویرگول) به آرایه تبدیل و بررسی می‌شود؛ مرسوله‌های مجاز با یک UPDATE ارسال می‌شوند و برای هر کد نتیجه برمی‌گردد.'),
 'daily_closing': (None, None, 'پایان قراردادهای سررسیده، برگشت مرسوله‌های معطل، فوری‌کردن شکایات قدیمی و به‌روزرسانی گزارش ذخیره‌شده؛ هر مرحله در بلوک BEGIN…EXCEPTION (نقطه ذخیره) جدا اجرا می‌شود.'),
 'supervisor_span_of_control': (None, None, 'زیردستان مستقیم و غیرمستقیم هر سرپرست (تابع بازگشتی با CYCLE و LATERAL).'),
 'payment_installment_plan': (None, None, 'تقسیم مبلغ قرارداد به اقساط با وضعیت هر قسط (تابع جدولی PL/pgSQL با RETURN NEXT).'),
 'escalate_complaints': (None, None, 'شکایات باز قدیمی یک سطح فوری‌تر می‌شوند؛ اولویت قبلی و جدید با UPDATE … RETURNING برمی‌گردد.'),
 'dashboard_stats': (None, None, 'شاخص‌های کلیدی مدیریتی در یک ردیف.'),
 'monthly_revenue_pivot': ('گزارش‌ها', 'درآمد ماهانه ادارات (Pivot پویا)', 'ستون هر ماه در زمان اجرا با format(%I) ساخته و با OPEN … FOR EXECUTE اجرا می‌شود.'),
 'audit_trail': (None, None, 'تغییرات ثبت‌شده یک رکورد؛ وضعیت قبلی و جدید با عملگر ->> از JSONB استخراج می‌شود.'),
 'unpaid_rentals': (None, None, None),
}
extra = {
 'search_complaints': ('شکایات', 'جستجوی متنی شکایات', 'جستجوی تمام‌متن (Full-text) در موضوع و متن شکایات با نمایه GIN؛ بهترین نتیجه‌ها اول.'),
 'refresh_report_cache': ('نگهداری پایگاه داده', 'به‌روزرسانی گزارش ذخیره‌شده درآمد', 'نمای مادی درآمد ماهانه ادارات را دوباره محاسبه می‌کند (REFRESH MATERIALIZED VIEW).'),
}
def q(s): return "'" + s.replace("'", "''") + "'"
out = ['-- PostOfficeDB on PostgreSQL — 07: catalog of the api routines for the user interface.',
       '-- Each COMMENT is "group|title|description" (Persian). The application lists the routines from',
       '-- pg_proc and reads these comments; a routine without a comment, or whose name starts with "_",',
       '-- is not shown. Generated from the catalog of the SQL Server version; re-runnable.',
       '\\set ON_ERROR_STOP on', 'BEGIN;']
groups = cat['PROC_GROUPS']
for s, v in list(mapped.items()) + list(extra.items()):
    g, t, d = v
    o = over.get(s)
    if o:
        g = o[0] or g; t = o[1] or t; d = o[2] or d
    assert '|' not in g + t + d, s
    out.append(f'COMMENT ON ROUTINE api.{s} IS {q(g + "|" + t + "|" + d)};')
out.append("COMMENT ON FUNCTION api._parcel_status(text) IS 'داخلی: وضعیت مرسوله را با قفل ردیف برمی‌گرداند.';")
out += ['COMMIT;', "\\echo '07_api_catalog.sql applied.'", '']
open('/root/pro_database/postoffice_pg/sql/07_api_catalog.sql', 'w').write('\n'.join(out))
print(len(out), 'lines; groups:', groups)
import re, runpy, pprint
cat = runpy.run_path('/root/pro_database/postoffice_flask/catalog.py')
def snake(n):
    n = n.replace('IDs', 'Ids')
    n = re.sub(r'([A-Z]+)([A-Z][a-z])', r'\1_\2', n)
    n = re.sub(r'([a-z0-9])([A-Z])', r'\1_\2', n)
    return n.lower()
rep = open('/root/pro_database/postoffice_pg/sql/03_report.sql').read()
views = set(re.findall(r'CREATE (?:MATERIALIZED )?VIEW report\.([a-z_0-9]+)', rep))
fix_desc = {
 'customer_last_parcel': 'آخرین مرسوله هر مشتری با LEFT JOIN LATERAL.',
 'office_box_occupancy': 'تعداد صندوق آزاد، اجاره‌شده و خراب هر اداره (count … FILTER).',
 'audit_log': 'تغییرات ثبت‌شده توسط تریگرهای ممیزی؛ ستون‌های تغییرکرده با مقایسه JSONB.',
 'latest_tracking': 'آخرین رویداد هر مرسوله (DISTINCT ON).',
 'supervision_tree': 'زنجیره سرپرستی با CTE بازگشتی و SEARCH DEPTH FIRST.',
 'individual_customer_entry': 'نمای قابل درج: درج، ویرایش و حذف در آن با تریگر INSTEAD OF در دو جدول انجام می‌شود.',
 'employee_salary_stats': 'حقوق هر اداره و سمت با میانه (percentile_cont) و میانگین اداره.',
}
fix_title = {'office_box_occupancy': 'اشغال صندوق‌ها'}
lines = ['', '-- Report views: COMMENT is "group|title|description"; the reports page groups them by it.']
seen = set()
for group, _icon, items in cat['REPORT_GROUPS']:
    for v, t, d in items:
        s = snake(v[2:])
        assert s in views, s
        seen.add(s)
        t = fix_title.get(s, t); d = fix_desc.get(s, d)
        lines.append(f"COMMENT ON VIEW report.{s} IS '{group}|{t}|{d}';")
lines.append("COMMENT ON MATERIALIZED VIEW report.office_monthly_revenue_cache IS "
             "'صندوق، قرارداد و پرداخت|درآمد ماهانه ادارات (ذخیره‌شده)|نمای مادی (materialized view)؛ با «به‌روزرسانی گزارش ذخیره‌شده درآمد» تازه می‌شود.';")
seen.add('office_monthly_revenue_cache')
print('views without comment:', sorted(views - seen))
p = '/root/pro_database/postoffice_pg/sql/07_api_catalog.sql'
s = open(p).read()
s = s.replace('COMMIT;\n', '\n'.join(lines) + '\nCOMMIT;\n', 1)
open(p, 'w').write(s)

labels = {snake(k): v for k, v in cat['COLUMNS'].items()}
extra = {
 'body': 'متن شکایت', 'change_id': 'شناسه تغییر', 'changed_fields': 'ستون‌های تغییرکرده', 'client_addr': 'نشانی کلاینت',
 'table_name': 'جدول', 'vehicle_type': 'نوع خودرو', 'volume_cm3': 'حجم (سانتی‌متر مکعب)', 'volumetric_weight': 'وزن حجمی (کیلوگرم)',
 'task_value': 'ارزش (ریال)', 'moving_avg_3': 'میانگین متحرک ۳ ماهه', 'last_event_at': 'زمان آخرین رویداد',
 'sla_days': 'مهلت تحویل (روز)', 'sla_result': 'نتیجه مهلت', 'routine_name': 'عملیات مربوط', 'action_title': 'اقدام',
 'snippet': 'بخش منطبق', 'relevance': 'میزان تطابق', 'std_dev': 'انحراف معیار', 'only_open': 'فقط شکایات باز',
 'parcel_kind': 'نوع مرسوله', 'role': 'نقش', 'query': 'عبارت جستجو', 'from': 'از تاریخ', 'to': 'تا تاریخ', 'page': 'شماره صفحه',
 'page_size': 'اندازه صفحه', 'top_n': 'تعداد نتایج', 'year': 'سال میلادی', 'months': 'مدت (ماه)', 'days': 'روز',
 'office_a': 'اداره اول', 'office_b': 'اداره دوم', 'new_office_id': 'اداره مقصد', 'new_supervisor_id': 'سرپرست جدید',
 'km': 'کیلومتر', 'start': 'تاریخ شروع', 'shift': 'شیفت', 'status': 'وضعیت', 'amount': 'مبلغ (ریال)',
 'received_by': 'تحویل‌گیرنده', 'response': 'پاسخ', 'subject': 'موضوع', 'note': 'یادداشت', 'new_serial_no': 'سریال کلید جدید',
 'event_no': 'شماره رویداد', 'event_at': 'زمان رویداد', 'refreshed_at': 'زمان به‌روزرسانی', 'row_count': 'تعداد سطر',
 'step': 'مرحله', 'affected': 'تعداد اثرپذیرفته', 'result': 'نتیجه', 'deleted_rows': 'سطرهای حذف‌شده',
 'remaining_rows': 'سطرهای باقی‌مانده', 'updated_count': 'تعداد به‌روزشده', 'refund_amount': 'مبلغ بازپرداخت (ریال)',
 'pending_payments_cancelled': 'پرداخت معلق لغوشده', 'keys_at_office': 'کلید نزد اداره', 'offices_handed_over': 'مدیریت واگذارشده',
 'subordinates_released': 'زیردستان آزادشده', 'new_contract_no': 'قرارداد جدید', 'carried_over_payment': 'پرداخت منتقل‌شده (ریال)',
 'contract_amount': 'مبلغ قرارداد (ریال)', 'end_date': 'تاریخ پایان', 'start_date': 'تاریخ شروع', 'key_no': 'شماره کلید',
 'payment_code': 'کد پیگیری پرداخت', 'balance': 'مانده (ریال)', 'remaining_balance': 'مانده (ریال)', 'installment_no': 'شماره قسط',
 'tracking_code': 'کد پیگیری', 'postage': 'هزینه پستی (ریال)', 'parcel_id': 'کد رهگیری', 'customer_id': 'مشتری',
 'complaint_id': 'شماره شکایت', 'priority': 'اولویت', 'emp_id': 'کارمند', 'deleted_customer_id': 'مشتری حذف‌شده',
 'deleted_parcel_id': 'مرسوله حذف‌شده', 'deleted_tariff_id': 'تعرفه حذف‌شده', 'old_priority': 'اولویت قبلی',
 'new_priority': 'اولویت جدید', 'old_status': 'وضعیت قبلی', 'new_status': 'وضعیت جدید', 'is_cycle': 'چرخه',
 'month_no': 'ماه', 'report_year': 'سال', 'message': 'پیام', 'object_type': 'نوع شیء', 'object_count': 'تعداد',
 'mark_old_broken': 'صندوق قبلی خراب شود', 'first_payment': 'پرداخت اول (ریال)', 'parcel_ids': 'کدهای رهگیری (جداشده با ویرگول)',
 'r': 'امتیاز تازگی', 'f': 'امتیاز تکرار', 'm': 'امتیاز مالی', 'activity': 'فعالیت', 'join_date': 'تاریخ عضویت',
 'license_days_left': 'روز تا انقضای گواهینامه', 'revenue_weight': 'وزن امتیاز درآمد', 'occupancy_weight': 'وزن امتیاز اشغال',
 'delivery_weight': 'وزن امتیاز تحویل', 'size': 'اندازه', 'contract_status': 'وضعیت قرارداد', 'new_amount': 'مبلغ جدید (ریال)',
 'return_after_days': 'برگشت پس از (روز)', 'older_than_days': 'قدیمی‌تر از (روز)', 'open_days': 'باز بیش از (روز)',
 'installments': 'تعداد اقساط', 'group_by': 'گروه‌بندی بر اساس', 'period': 'دوره (day/month/year)', 'report_date': 'تاریخ گزارش',
 'root_emp_id': 'شروع از کارمند', 'min_parcels': 'حداقل تعداد مرسوله', 'min_balance': 'حداقل مانده (ریال)',
 'min_days_overdue': 'حداقل روز تأخیر', 'alert_days': 'آستانه هشدار (روز)', 'service_km': 'کیلومتر سرویس',
 'end_before': 'پایان تا تاریخ', 'only_unpaid': 'فقط دارای بدهی', 'new_box_no': 'صندوق جدید', 'rows': 'تعداد ردیف', 'columns': 'تعداد ستون',
 'lock_type': 'نوع قفل', 'first_year_fee': 'هزینه سال اول (ریال)', 'customer_name': 'مشتری', 'action_name': 'عملیات',
 'chain_path': 'زنجیره سرپرستی', 'employee': 'کارمند', 'level': 'سطح', 'depth': 'عمق', 'phones': 'تلفن‌ها',
 'monthly_cost': 'هزینه ماهانه (ریال)', 'office_avg_salary': 'میانگین حقوق اداره (ریال)', 'urgency': 'فوریت',
 'total_outstanding': 'کل مطالبات (ریال)', 'grand_total': 'جمع کل (ریال)', 'total_rows': 'تعداد کل',
}
labels.update(extra)
with open('/root/pro_database/postoffice_pg/postoffice/labels.py', 'w') as f:
    f.write('"""Persian labels of columns, parameters and results (snake_case names).\n\n'
            'Generated from the labels of the SQL Server version, then extended by hand. Parameters\n'
            '(p_…) and procedure results (r_…) use the same labels without their prefix.\n"""\n\n')
    f.write('LABELS = ' + pprint.pformat(dict(sorted(labels.items())), width=120, sort_dicts=False) + '\n\n\n')
    f.write('''def label(name):
    """Persian label for a column / parameter / result name; the name itself when unknown."""
    if not name:
        return ''
    key = name[2:] if name[:2] in ('p_', 'r_') else name
    return LABELS.get(key) or LABELS.get(name) or key.replace('_', ' ')
''')
print(len(labels), 'labels')
