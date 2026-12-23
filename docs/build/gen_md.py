"""Write the Markdown documents from inventory.json and the templates in docs/build/src/.

  docs/database_objects.md   generated whole: types, functions, triggers, indexes, views, api, rule codes
  docs/<name>.md             from docs/build/src/<name>.md, with {{count}} replaced by the inventory count
  docs/build/out/master.md   the report text for build.py, also with the counts filled in

A placeholder is {{name}} with a key of inventory.json "counts" (written in Persian digits), or
{{name|latin}} for Latin digits. An unknown name stops the script.
"""
import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
DOCS = os.path.dirname(HERE)
OUT = os.path.join(HERE, 'out')
os.makedirs(OUT, exist_ok=True)
INV = json.load(open(os.path.join(HERE, 'inventory.json'), encoding='utf-8'))
C = INV['counts']
FA = str.maketrans('0123456789', '۰۱۲۳۴۵۶۷۸۹')


def fa(n):
    return str(n).translate(FA)


def fill(text, where):
    def lines(m):
        path = m.group(1)
        if path.endswith('/*'):
            n = sum(v for k, v in INV['files'].items() if k.startswith(path[:-1]))
        else:
            n = INV['files'].get(path)
        if not n:
            raise SystemExit('%s: unknown file {{lines:%s}}' % (where, path))
        return fa(n)
    text = re.sub(r'\{\{lines:([^}]+)\}\}', lines, text)

    def sub(m):
        key, _, mode = m.group(1).partition('|')
        if key not in C:
            raise SystemExit('%s: unknown placeholder {{%s}}' % (where, key))
        return str(C[key]) if mode == 'latin' else fa(C[key])
    return re.sub(r'\{\{(\w+(?:\|latin)?)\}\}', sub, text)


def cell(s):
    return str(s).replace('|', '\\|').replace('\n', ' ')


def short(name):
    return name.split('.', 1)[1]


# ------------------------------------------------------------------ Persian descriptions of code
# the util and rules functions carry English comments in the SQL; these are their Persian summaries.
UTIL_FA = {
    'fail': 'خطای قاعده کسب‌وکار را با SQLSTATE کلاس `BR` و پیام فارسی برمی‌گرداند؛ همه قواعد از این تابع خطا می‌دهند.',
    'next_code': 'کد خوانا می‌سازد: پیشوند + تاریخ yymmdd + شماره شش‌رقمی از SEQUENCE (مثلاً `IR261223000017`)؛ کد تکراری را رد می‌کند.',
    'age_years': 'سن به سال در یک تاریخ.',
    'is_valid_postal_code': 'درستی قالب کد پستی ده‌رقمی.',
    'rental_paid': 'جمع پرداخت‌های موفق یک قرارداد.',
    'rental_balance': 'مانده قرارداد: مبلغ قرارداد منهای پرداخت‌های موفق.',
    'box_fee': 'هزینه سال اول صندوق: هزینه سالانه با تخفیف + ودیعه.',
    'free_box_count': 'تعداد صندوق‌های آزاد یک اداره.',
    'parcel_postage': 'هزینه پستی: پایه هر سرویس + هزینه هر کیلوگرم بالای ۰٫۵، ۳۰٪ اضافه برای فوری و ۰٫۵٪ ارزش اظهارشده به‌عنوان بیمه.',
    'parcel_sla_days': 'مهلت تحویل هر سرویس به روز؛ برای مرسوله فوری نصف می‌شود.',
    'event_time': 'زمان رویداد رهگیری: اکنون. فقط مالک پایگاه داده می‌تواند برای ورود داده تاریخی زمان دیگری بدهد (`postoffice.event_at`).',
    'delivery_hours': 'فاصله ثبت تا تحویل به ساعت.',
    'is_parcel_delayed': 'آیا مرسوله از مهلت سرویس خود گذشته است (تحویل دیرهنگام یا هنوز باز پس از مهلت).',
    'is_valid_parcel_transition': 'گردش کار مرسوله: ثبت‌شده ← در حال ارسال ← تحویل‌شده یا برگشتی.',
    'customer_parcel_count': 'تعداد مرسوله‌های یک مشتری.',
    'office_revenue': 'درآمد یک اداره (پرداخت‌های موفق) در یک بازه.',
    'rental_refund_amount': 'مبلغ بازپرداخت هنگام لغو: پرداخت‌شده منهای سهم استفاده‌شده، گرد به هزار ریال.',
    'parcels_by_status': 'مرسوله‌ها بر اساس وضعیت و بازه تاریخ.',
    'office_boxes': 'صندوق‌های یک اداره با تعرفه، هزینه سال اول و دارنده فعلی (`LATERAL`).',
    'customer_parcels': 'مرسوله‌های یک مشتری با نوع و هزینه.',
    'customer_rentals': 'قراردادهای یک مشتری با پرداخت‌شده و مانده.',
    'office_statistics': 'شاخص‌های یک اداره به‌صورت سطرهای (شاخص، مقدار).',
    'rental_payment_schedule': 'برنامه اقساط مساوی یک قرارداد و سهم پوشش‌داده‌شده هر قسط.',
    'employee_subordinates': 'همه زیردستان مستقیم و غیرمستقیم یک کارمند (`WITH RECURSIVE` با `CYCLE`).',
}
RULES_FA = {
    'audit_row': 'ممیزی عمومی: سطر قبل و بعد را به‌صورت JSONB در `audit.change_log` می‌نویسد؛ `SECURITY DEFINER` است تا برنامه بتواند ثبت کند ولی نتواند ویرایش یا حذف کند.',
    'sync_box_status': 'وضعیت صندوق را با قراردادها هماهنگ می‌کند: با قرارداد فعال «اجاره‌شده»، وگرنه «آزاد» (صندوق «خراب» دست نمی‌خورد).',
    'rental_validate': 'متصدی همان اداره، صندوق سالم، مبلغ نه کمتر از پرداخت‌شده؛ سپس هماهنگ کردن وضعیت صندوق.',
    'rental_key_return': 'وقتی قرارداد از حالت فعال خارج شود، کلیدهای نزد مشتری به اداره برمی‌گردند.',
    'po_box_validate': 'وضعیت «اجاره‌شده» فقط با قرارداد فعال؛ تعداد صندوق‌ها از ظرفیت اداره بیشتر نشود.',
    'post_office_validate': 'مدیر اداره کارمند همان اداره باشد؛ ظرفیت کمتر از صندوق‌های نصب‌شده نشود.',
    'payment_rules': 'پرداخت برای قرارداد لغوشده ممنوع؛ مبلغ، قرارداد و روش پرداخت موفق تغییر نمی‌کند.',
    'payment_total': 'تریگر قیدی (CONSTRAINT TRIGGER): جمع پرداخت‌های موفق از مبلغ قرارداد بیشتر نشود؛ سطر قرارداد قفل می‌شود.',
    'payment_before_delete': 'پرداخت موفق سند مالی است و حذف نمی‌شود.',
    'employee_validate': 'مدیر یک اداره به اداره دیگر منتقل نشود؛ چرخه سرپرستی ممنوع.',
    'parcel_status_flow': 'مرسوله جدید «ثبت‌شده» است؛ فقط تغییر وضعیت‌های مجاز؛ اطلاعات تحویل مرسوله تحویل‌شده ثابت است.',
    'parcel_rules': 'تاریخ‌ها، سقف وزن، کامل بودن اطلاعات تحویل، تحویل فقط در صندوق دارای قرارداد و با نامه‌رسان همان اداره.',
    'parcel_before_delete': 'فقط مرسوله «ثبت‌شده» و بدون شکایت حذف می‌شود.',
    'parcel_tracking': 'رهگیری خودکار: هنگام ثبت و هر تغییر وضعیت، رویداد با شماره بعدی و زمانی پس از رویداد قبلی ثبت می‌شود.',
    'letter_disjoint': 'هر مرسوله یا نامه است یا بسته (تخصص مجزا)؛ وزن نامه حداکثر ۲ کیلوگرم.',
    'package_disjoint': 'هر مرسوله یا نامه است یا بسته (تخصص مجزا).',
    'tracking_append_only': 'تاریخچه رهگیری فقط افزودنی است؛ ویرایش و حذف ممنوع (مگر همراه مرسوله).',
    'vehicle_mileage': 'کارکرد خودرو کاهش نمی‌یابد.',
    'vehicle_retire': 'خودروی از رده خارج، خودکار از نامه‌رسان گرفته می‌شود.',
    'mailman_vehicle': 'فقط خودروی فعال تحویل نامه‌رسان می‌شود؛ کیلومتر شروع از کارکرد خودرو بیشتر نیست.',
    'box_key_rules': 'کلید فقط برای صندوق دارای قرارداد فعال و با تاریخ تحویل به مشتری داده می‌شود؛ حداکثر ۳ کلید برای هر صندوق.',
    'complaint_rules': 'گردش کار شکایت: باز ← در حال بررسی ← بسته؛ بستن بدون پاسخ ممنوع؛ شکایت بسته‌شده نهایی است.',
    'individual_entry_dml': 'تریگر INSTEAD OF روی نمای `report.individual_customer_entry`: درج، ویرایش و حذف مشتری حقیقی را در دو جدول `customer` و `individual_customer` انجام می‌دهد.',
}
FEATURE_FA = {
    'تراکنش و SAVEPOINT': 'بلوک `BEGIN … EXCEPTION` (نقطه ذخیره) که خطای یک مرحله را جدا برمی‌گرداند',
    'refcursor': 'چند خروجی با `SETOF refcursor`',
    'SQL پویا': '`EXECUTE format(...)` با `%I` و `%L` (شناسه و مقدار امن)',
    'CTE': '`WITH ... AS (...)`',
    'CTE بازگشتی': '`WITH RECURSIVE` (سلسله‌مراتب سرپرستی)',
    'تابع پنجره‌ای': '`OVER (PARTITION BY ... ORDER BY ...)`: رتبه، جمع تجمعی، `lag`',
    'GROUPING SETS / ROLLUP / CUBE': 'جمع‌های چندسطحی در یک پرس‌وجو',
    'FILTER': 'تجمیع شرطی `count(*) FILTER (WHERE ...)`',
    'LATERAL': 'زیرپرس‌وجوی وابسته به هر سطر (معادل `OUTER APPLY`)',
    'JSONB': 'خواندن و مقایسه JSONB در ممیزی',
    'جستجوی متن کامل': '`to_tsvector` و `websearch_to_tsquery` با نمایه GIN',
    'قفل سطر (FOR UPDATE)': 'قفل سطرهایی که درستی قاعده به آن‌ها بستگی دارد (هم‌روندی)',
    'RETURNING': 'برگرداندن سطرهای تغییرکرده در همان دستور',
    'جدول موقت': '`CREATE TEMP TABLE ... ON COMMIT DROP`',
    'ON CONFLICT': '`INSERT ... ON CONFLICT` (درج یا به‌روزرسانی)',
    'generate_series': 'ساختن سری ماه‌ها یا اقساط',
}
for k in INV['util']:
    assert short(k['name']) in UTIL_FA, k['name']
for k in INV['rules']:
    assert short(k['name']) in RULES_FA, k['name']


# ------------------------------------------------------------------ database_objects.md
def sig(r):
    ps = []
    for p in r['params']:
        s = p['name']
        if p['mode'] != 'IN':
            s = p['mode'] + ' ' + s
        if p['default'] is not None:
            s += ' = …'
        ps.append(s)
    return ', '.join(ps)


def database_objects():
    o = ['# اشیای برنامه‌پذیر پایگاه داده', '',
         '> این فایل خودکار از اسکریپت‌های پوشه `sql/` ساخته می‌شود (`docs/build/build.sh`)؛ آن را دستی ویرایش نکنید.', '',
         'همه اعداد این بخش از متن اسکریپت‌ها شمرده شده‌اند. روی پایگاه داده مستقرشده همین فهرست را تابع '
         '`api.database_object_inventory()` و صفحه «پایگاه داده» رابط وب نشان می‌دهند.', '']

    o += ['## ۱. نوع‌های شمارشی (ENUM) و دامنه‌ها (DOMAIN)', '',
          'به جای نوع‌های کاربر (alias type) و RULE نسخه SQL Server، PostgreSQL دو ابزار بهتر دارد:', '',
          '- **ENUM:** فهرست ثابت مقادیر، با ترتیب. رابط وب گزینه‌های فهرست کشویی را از `pg_enum` می‌خواند و ترتیب '
          'برچسب‌های `parcel_status` همان ترتیب گردش کار است.',
          '- **DOMAIN:** نوع پایه + قید CHECK نام‌دار. هر ستونی که از دامنه استفاده کند همان قاعده را دارد و پیام فارسی قید '
          'در `COMMENT ON CONSTRAINT` ذخیره است.', '',
          '### نوع‌های ENUM (%s نوع، در %s ستون)' % (fa(C['enums']), fa(C['enum_columns'])), '',
          '| نوع | مقادیر | ستون‌ها |', '|---|---|---|']
    for e in INV['enums']:
        cols = INV['domain_use'].get(e['name'], [])
        o.append('| `%s` | %s | %s |' % (short(e['name']), '، '.join(e['labels']),
                                          '، '.join('`%s`' % c.replace('core.', '') for c in cols) or 'پارامتر رویه‌ها'))
    o += ['', '### دامنه‌ها (%s دامنه، در %s ستون)' % (fa(C['domains']), fa(C['domain_columns'])), '',
          '| دامنه | نوع پایه | قید | پیام فارسی | ستون‌ها |', '|---|---|---|---|---|']
    for d in INV['domains']:
        cols = INV['domain_use'].get(d['name'], [])
        o.append('| `%s` | `%s` | `%s` | %s | %s |' % (short(d['name']), d['base'], cell(d['check']), d['message'],
                                                        '، '.join('`%s`' % c.replace('core.', '') for c in cols)))
    o += ['', '> PostgreSQL هم دستوری به نام `CREATE RULE` دارد، ولی آن بازنویسی پرس‌وجو است، نه قید مقدار ستون، و '
          'استفاده از آن توصیه نمی‌شود. معادل درست RULE نسخه SQL Server در PostgreSQL همین DOMAIN با CHECK است.', '']

    o += ['## ۲. توابع کمکی (شِمای util)', '',
          '%s تابع در سه نوع: %s تابع اسکالر، %s تابع جدولی درون‌خطی (`LANGUAGE sql`، که برنامه‌ریز پرس‌وجو آن را در پرس‌وجوی '
          'فراخوان باز می‌کند؛ معادل inline TVF) و %s تابع جدولی چنددستوری (`LANGUAGE plpgsql` با `RETURN QUERY`؛ معادل '
          'multi-statement TVF). نماها، تریگرها و رویه‌ها از این توابع استفاده می‌کنند.' % (
              fa(C['util_functions']), fa(C['util_scalar']), fa(C['util_inline']), fa(C['util_multi'])), '',
          '| تابع | نوع | خروجی | کار |', '|---|---|---|---|']
    for r in INV['util']:
        o.append('| `%s(%s)` | %s | `%s` | %s |' % (short(r['name']), sig(r), r['shape_fa'], cell(r['returns'] if len(r['returns']) < 40 else 'TABLE (…)'),
                                                 UTIL_FA[short(r['name'])]))
    o.append('')

    o += ['## ۳. تریگرها (%s تریگر)' % fa(C['triggers']), '',
          '- **زمان اجرا:** %s تریگر BEFORE (بررسی و اصلاح سطر پیش از نوشتن)، %s تریگر AFTER (بررسی با سطر نوشته‌شده و '
          'هماهنگ کردن جدول‌های دیگر) و %s تریگر INSTEAD OF روی نما. یکی از تریگرهای AFTER، تریگر قیدی '
          '(`CONSTRAINT TRIGGER`) است.' % (fa(C['triggers_before']), fa(C['triggers_after']), fa(C['triggers_instead'])),
          '- **ترتیب:** تریگرهای یک جدول و یک رویداد به ترتیب نام اجرا می‌شوند؛ پیشوندهای `t10_`، `t20_`، `t80_` و `t90_` '
          'ترتیب را مشخص می‌کنند (اول بررسی، بعد رهگیری، در پایان ممیزی).',
          '- **پیام خطا:** هر قاعده با `util.fail(\'BRxxx\', \'پیام فارسی\')` خطا می‌دهد و همه تغییرات آن دستور برمی‌گردد.',
          '- **تابع‌ها:** %s تابع تریگر در شِمای `rules`؛ برنامه اجازه اجرای مستقیم آن‌ها را ندارد.' % fa(C['rules_functions']), '',
          '| تریگر | جدول یا نما | زمان و رویداد | تابع | کدهای قاعده |', '|---|---|---|---|---|']
    codes = {}
    for b in INV['business_rules']:
        for w in b['where']:
            codes.setdefault(w, []).append(b['code'])
    for t in INV['triggers']:
        o.append('| `%s` | `%s` | %s %s%s | `%s` | %s |' % (
            t['name'], short(t['table']), t['timing'], t['events'], ' (CONSTRAINT)' if t['constraint'] else '',
            short(t['function']), '، '.join(codes.get(t['function'], [])) or '—'))
    o += ['', '### کار هر تابع تریگر', '', '| تابع | کار |', '|---|---|']
    for r in INV['rules']:
        o.append('| `%s` | %s |' % (short(r['name']), RULES_FA[short(r['name'])]))
    o.append('')

    o += ['## ۴. نمایه‌ها (Index)', '',
          'PostgreSQL برای کلید خارجی خودکار نمایه نمی‌سازد؛ نمایه‌های زیر برای اتصال‌ها و فیلترهای پرکاربرد ساخته '
          'شده‌اند. %s نمایه جزئی (`WHERE`) فقط سطرهای لازم را نگه می‌دارند، %s نمایه با `INCLUDE` خواندن فقط از نمایه '
          '(index-only scan) را ممکن می‌کنند و %s نمایه GIN برای JSONB ممیزی و جستجوی متن کامل شکایات است. کلیدهای اصلی '
          'و قیدهای UNIQUE هم نمایه خودشان را دارند.' % (fa(C['partial_indexes']), fa(C['include_indexes']), fa(C['gin_indexes'])), '',
          '| نمایه | جدول | روش | ستون‌ها | INCLUDE / WHERE |', '|---|---|---|---|---|']
    for i in INV['indexes']:
        extra = ' '.join(x for x in (i['include'], i['where']) if x) or '—'
        o.append('| `%s`%s | `%s` | %s | `%s` | %s |' % (i['name'], ' (UNIQUE)' if i['unique'] else '', short(i['table']), i['method'],
                                                      cell(i['cols']), ('`%s`' % cell(extra)) if extra != '—' else '—'))
    o.append('')

    o += ['## ۵. پرس‌وجوهای پیشرفته به‌کاررفته', '',
          'جدول زیر نشان می‌دهد هر امکان پیشرفته SQL در کدام رویه‌ها و توابع شِمای `api` به کار رفته است '
          '(از متن تعریف آن‌ها استخراج شده است). نماهای شِمای `report` هم از `DISTINCT ON`، `FILTER`، `LATERAL`، '
          'تابع پنجره‌ای، `percentile_cont` و `WITH RECURSIVE … SEARCH` استفاده می‌کنند.', '',
          '| امکان | توضیح | تعداد | نمونه‌ها |', '|---|---|---|---|']
    for k, desc in FEATURE_FA.items():
        rs = [short(r['name']) for r in INV['api'] if k in r['features']]
        if rs:
            o.append('| %s | %s | %s | %s |' % (k, desc, fa(len(rs)), '، '.join('`%s`' % x for x in rs[:4]) + ('، …' if len(rs) > 4 else '')))
    o.append('')

    o += ['## ۶. نماها و عملیات', '',
          '- **نماها:** %s نما و %s نمای مادی (`MATERIALIZED VIEW`) در شِمای `report`.' % (fa(C['views']), fa(C['materialized_views'])),
          '- **عملیات:** %s رویه و تابع در شِمای `api` (%s `PROCEDURE` و %s `FUNCTION`)؛ %s عدد آن‌ها در رابط وب با عنوان و '
          'توضیح فارسی دیده می‌شوند و %s تابع داخلی است (نامش با `_` شروع می‌شود).' % (
              fa(C['api']), fa(C['api_procedures']), fa(C['api_functions']), fa(C['api_in_catalog']), fa(C['api_internal'])),
          '- **عنوان و توضیح:** هر دو با `COMMENT ON VIEW` یا `COMMENT ON ROUTINE` به شکل «گروه|عنوان|توضیح» در فایل '
          '`sql/07_api_catalog.sql` ذخیره شده‌اند.', '']
    o += ['### فهرست نماها (به تفکیک گروه)', '']
    groups = {}
    for v in INV['views']:
        groups.setdefault(v['group'] or 'سایر', []).append(v)
    n = 0
    for g, vs in groups.items():
        o += ['**%s** (%s)' % (g, fa(len(vs))), '', '| ردیف | نما | عنوان | توضیح |', '|---|---|---|---|']
        for v in vs:
            n += 1
            o.append('| %s | `%s`%s | %s | %s |' % (fa(n), short(v['name']), ' (مادی)' if v['materialized'] else '', v['title'], cell(v['desc'])))
        o.append('')
    o += ['### فهرست رویه‌ها و توابع api (به تفکیک گروه)', '',
          'ستون «نوع»: `P` یعنی `PROCEDURE` (با `CALL` اجرا می‌شود و نتیجه را در پارامترهای `INOUT` برمی‌گرداند) و `F` یعنی '
          '`FUNCTION` (با `SELECT` اجرا می‌شود). «ت» یعنی تراکنش چندمرحله‌ای (نوشتن در بیش از یک جدول).', '']
    groups = {}
    for r in INV['api']:
        if r['title']:
            groups.setdefault(r['group'], []).append(r)
    n = 0
    for g, rs in groups.items():
        o += ['**%s** (%s)' % (g, fa(len(rs))), '', '| ردیف | نام | نوع | عنوان | توضیح |', '|---|---|---|---|---|']
        for r in rs:
            n += 1
            kind = ('P' if r['kind'] == 'procedure' else 'F') + (' · ت' if r['transactional'] else '')
            o.append('| %s | `%s` | %s | %s | %s |' % (fa(n), short(r['name']), kind, r['title'], cell(r['desc'])))
        o.append('')

    o += ['## ۷. کدهای قواعد کسب‌وکار (%s کد)' % fa(C['business_rules']), '',
          'هر قاعده کسب‌وکار کد یکتایی دارد که به‌عنوان SQLSTATE برمی‌گردد (کلاس `BR`، مثلاً `BR402`). رابط وب پیام‌های این '
          'کلاس را همان‌طور که هست نشان می‌دهد و آزمون‌ها همین کد را بررسی می‌کنند. `%s` در پیام جای مقداری است که هنگام خطا '
          'پر می‌شود.', '',
          '- **BR001 تا BR099:** ویرایش‌های ساده شِمای `api`',
          '- **BR101 تا BR199 و BR401 تا BR499:** تریگرهای شِمای `rules`',
          '- **BR501 به بعد:** ثبت، حذف و تراکنش‌های چندمرحله‌ای شِمای `api`', '',
          '| کد | پیام | محل |', '|---|---|---|']
    for b in INV['business_rules']:
        o.append('| `%s` | %s | %s |' % (b['code'], cell(b['message']), '، '.join('`%s`' % w for w in b['where'])))
    o.append('')
    return '\n'.join(o)


with open(os.path.join(DOCS, 'database_objects.md'), 'w', encoding='utf-8') as f:
    f.write(database_objects())

for name in sorted(os.listdir(os.path.join(HERE, 'src'))):
    src = open(os.path.join(HERE, 'src', name), encoding='utf-8').read()
    target = os.path.join(OUT if name == 'master.md' else DOCS, name)
    with open(target, 'w', encoding='utf-8') as f:
        if name != 'master.md':
            f.write('<!-- generated from docs/build/src/%s by docs/build/build.sh; edit the source -->\n' % name)
        f.write(fill(src, name))
print('docs written:', ', '.join(['database_objects.md'] + sorted(os.listdir(os.path.join(HERE, 'src')))))
