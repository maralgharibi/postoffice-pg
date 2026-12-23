"""Presentation rules that the catalog cannot know: menu groups, dropdown texts, quick actions."""

# Data page tiles: (group title, icon, [core tables])
DATA_GROUPS = [
    ('سازمان و مکان', 'building', ['province', 'region', 'postal_address', 'post_office', 'post_office_phone']),
    ('کارکنان', 'users', ['employee', 'employee_phone', 'manager', 'clerk', 'mailman']),
    ('ناوگان', 'truck', ['vehicle_model', 'vehicle']),
    ('مشتریان', 'user', ['customer', 'customer_phone', 'individual_customer', 'organization_customer']),
    ('صندوق و قرارداد', 'box', ['tariff', 'po_box', 'box_key', 'rental', 'payment']),
    ('مرسولات', 'mail', ['parcel', 'letter', 'package', 'tracking_event']),
    ('شکایات و ممیزی', 'chat', ['complaint', 'change_log']),
]

# Dropdown for a foreign key / parameter: table -> SQL returning (value, text)
OPTIONS = {
    'province': "SELECT province_name, province_name FROM core.province ORDER BY 2",
    'region': "SELECT region_id, region_name || ' (' || province_name || ')' FROM core.region ORDER BY 2",
    'postal_address': "SELECT postal_code, postal_code || ' — ' || city || '، ' || street FROM core.postal_address ORDER BY city, street",
    'post_office': "SELECT office_id, office_name FROM core.post_office ORDER BY 2",
    'employee': "SELECT emp_id, first_name || ' ' || last_name || coalesce(' — ' || position, '') FROM core.employee ORDER BY last_name, first_name",
    'manager': "SELECT m.emp_id, e.first_name || ' ' || e.last_name FROM core.manager m JOIN core.employee e USING (emp_id) ORDER BY e.last_name",
    'clerk': ("SELECT c.emp_id, e.first_name || ' ' || e.last_name || ' — ' || o.office_name FROM core.clerk c "
              "JOIN core.employee e USING (emp_id) JOIN core.post_office o ON o.office_id = e.office_id ORDER BY e.last_name"),
    'mailman': ("SELECT m.emp_id, e.first_name || ' ' || e.last_name || coalesce(' — ' || m.delivery_area, '') FROM core.mailman m "
                "JOIN core.employee e USING (emp_id) ORDER BY e.last_name"),
    'vehicle_model': "SELECT model, model || ' (' || vehicle_type || ')' FROM core.vehicle_model ORDER BY 1",
    'vehicle': "SELECT plate_no, plate_no || ' — ' || model || ' (' || status || ')' FROM core.vehicle ORDER BY 1",
    'customer': "SELECT customer_id, name || ' (' || customer_type || ')' FROM core.customer ORDER BY 2",
    'tariff': "SELECT tariff_id, title || ' — ' || box_size FROM core.tariff ORDER BY box_size, valid_from DESC",
    'rental': ("SELECT r.contract_no, r.contract_no || ' — ' || c.name || ' — صندوق ' || r.box_no || ' (' || r.contract_status || ')' "
               "FROM core.rental r JOIN core.customer c USING (customer_id) ORDER BY r.contract_no DESC"),
    'parcel': "SELECT parcel_id, parcel_id || ' — ' || receiver_name || ' (' || status || ')' FROM core.parcel ORDER BY register_date DESC",
    'complaint': ("SELECT complaint_id, complaint_id || ' — ' || subject || ' (' || follow_up_status || ')' "
                  "FROM core.complaint ORDER BY complaint_id DESC"),
    'payment': "SELECT tracking_code, tracking_code || ' — ' || amount || ' (' || pay_status || ')' FROM core.payment ORDER BY pay_date DESC",
    'po_box': ("SELECT box_no, 'صندوق ' || box_no || ' — ' || o.office_name || ' (' || b.status || ')' FROM core.po_box b "
               "JOIN core.post_office o USING (office_id) ORDER BY o.office_name, box_no"),
}

# Routine parameter (without p_) -> dropdown table
PARAM_REF = {
    'customer_id': 'customer', 'sender_id': 'customer', 'office_id': 'post_office', 'emp_id': 'employee',
    'supervisor_id': 'employee', 'root_emp_id': 'employee', 'clerk_id': 'clerk', 'mailman_id': 'mailman',
    'contract_no': 'rental', 'parcel_id': 'parcel', 'tariff_id': 'tariff', 'plate_no': 'vehicle',
    'complaint_id': 'complaint', 'postal_code': 'postal_address', 'receiver_postal_code': 'postal_address',
    'new_office_id': 'post_office', 'new_supervisor_id': 'employee', 'office_a': 'post_office', 'office_b': 'post_office',
    'model': 'vehicle_model', 'tracking_code': 'payment',
}
# Exceptions for one routine: (routine, parameter) -> table, or None for a free input
ROUTINE_PARAM_REF = {
    ('assign_manager', 'emp_id'): 'manager',
    ('change_shift', 'emp_id'): 'clerk',
    ('assign_vehicle', 'emp_id'): 'mailman',
    ('register_parcel', 'parcel_id'): None,
    ('register_vehicle', 'plate_no'): None,
    ('register_payment', 'tracking_code'): None,
    ('hire_employee', 'postal_code'): None,
    ('update_customer_contact', 'postal_code'): None,
    ('create_individual_customer', 'postal_code'): None,
    ('create_organization_customer', 'postal_code'): None,
    ('search_parcels', 'parcel_id'): None,
}
# Fixed choices for text parameters
PARAM_CHOICES = {
    ('average_delivery_time', 'group_by'): ['service', 'mailman', 'office', 'priority'],
    ('parcel_volume_report', 'period'): ['day', 'month', 'year'],
    ('audit_trail', 'table_name'): ['parcel', 'rental', 'payment', 'complaint', 'employee'],
}
# Read-only routines returning cursors may also run from a link (GET)
SAFE_GET = {'track_parcel_full', 'customer_activity_report', 'key_inventory', 'complaint_statistics', 'monthly_revenue_pivot'}

QUICK_ACTIONS = [
    ('ثبت مرسوله', 'mail', 'register_parcel'),
    ('افتتاح اجاره صندوق', 'box', 'open_box_rental'),
    ('محاسبه هزینه پستی', 'card', 'calculate_parcel_cost'),
    ('ثبت پرداخت', 'card', 'register_payment'),
    ('مشتری حقیقی جدید', 'user', 'create_individual_customer'),
    ('مشتری حقوقی جدید', 'building', 'create_organization_customer'),
    ('پاسخ به شکایت', 'chat', 'close_complaint'),
    ('ارسال گروهی', 'truck', 'bulk_dispatch_parcels'),
]

# Badge colour for well-known values
TONE = {
    'تحویل‌شده': 'ok', 'موفق': 'ok', 'فعال': 'ok', 'آزاد': 'ok', 'بسته': 'ok', 'به‌موقع': 'ok', 'نزد مشتری': 'ok', 'جاری': 'ok',
    'در حال ارسال': 'info', 'در حال بررسی': 'info', 'اجاره‌شده': 'info', 'ثبت‌شده': 'info', 'نزد اداره': 'info',
    'برگشتی': 'warn', 'در انتظار': 'warn', 'مهم': 'warn', 'پایان‌یافته': 'muted', 'در تعمیر': 'warn', 'باز': 'warn',
    'غیرجاری': 'muted', 'با تأخیر': 'bad', 'خراب': 'bad', 'ناموفق': 'bad', 'لغوشده': 'bad', 'فوری': 'bad',
    'مفقود': 'bad', 'از رده خارج': 'bad', 'سررسید گذشته': 'bad',
}

WORKFLOW = ['ثبت‌شده', 'در حال ارسال', 'تحویل‌شده']
