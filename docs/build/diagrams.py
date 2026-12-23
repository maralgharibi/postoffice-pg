"""Draw the report's diagrams into docs/images/: arch.png, er.png, schemas.png.
The ER diagram is drawn from the foreign keys in inventory.json, the counts come from it too.
Needs Pillow with libraqm (Persian shaping) and the Vazirmatn and DejaVu fonts."""
import json, math, os
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
IMAGES = os.path.join(os.path.dirname(HERE), 'images')
os.makedirs(IMAGES, exist_ok=True)
INV = json.load(open(os.path.join(HERE, 'inventory.json'), encoding='utf-8'))
C = INV['counts']
FA_DIGITS = str.maketrans('0123456789', '۰۱۲۳۴۵۶۷۸۹')
def fa(n): return str(n).translate(FA_DIGITS)

FA = '/usr/share/fonts/truetype/vazirmatn/Vazirmatn-Regular.ttf'
FAB = '/usr/share/fonts/truetype/vazirmatn/Vazirmatn-SemiBold.ttf'
MONO = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf'
NAVY, RED, CREAM, INK, MUTED = '#1d3557', '#c1121f', '#fbf6ec', '#1f2937', '#475569'
S = 2  # supersampling


def font(path, size):
    return ImageFont.truetype(path, size * S, layout_engine=ImageFont.Layout.RAQM)


class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.im = Image.new('RGB', (w * S, h * S), 'white')
        self.d = ImageDraw.Draw(self.im)

    def text(self, x, y, s, f, fill=INK, rtl=True, anchor='c'):
        kw = dict(direction='rtl', language='fa') if rtl else {}
        w = self.d.textlength(s, font=f, **kw)
        bb = self.d.textbbox((0, 0), s, font=f, **kw)
        h = bb[3] - bb[1]
        x0 = {'c': x * S - w / 2, 'r': x * S - w, 'l': x * S}[anchor]
        self.d.text((x0, y * S - h / 2 - bb[1]), s, font=f, fill=fill, **kw)

    def box(self, x, y, w, h, fill, stroke, lines=(), r=12, width=2, dash=False):
        self.d.rounded_rectangle([x * S, y * S, (x + w) * S, (y + h) * S], r * S, fill=fill, outline=stroke, width=width * S)
        n = len(lines)
        for i, (s, f, rtl, *col) in enumerate(lines):
            self.text(x + w / 2, y + h / 2 + (i - (n - 1) / 2) * (f.size / S * 1.55), s, f, fill=col[0] if col else INK, rtl=rtl)

    def line(self, x1, y1, x2, y2, color=MUTED, width=3, dash=False):
        if not dash:
            self.d.line([(x1 * S, y1 * S), (x2 * S, y2 * S)], fill=color, width=width * S)
            return
        L = math.hypot(x2 - x1, y2 - y1); n = max(int(L / 12), 1)
        for i in range(0, n, 2):
            a, b = i / n, min((i + 1) / n, 1)
            self.d.line([((x1 + (x2 - x1) * a) * S, (y1 + (y2 - y1) * a) * S), ((x1 + (x2 - x1) * b) * S, (y1 + (y2 - y1) * b) * S)],
                        fill=color, width=width * S)

    def arrow(self, x1, y1, x2, y2, color=MUTED, label=None, dash=False, lf=None):
        self.line(x1, y1, x2, y2, color, dash=dash)
        ang = math.atan2(y2 - y1, x2 - x1); L = 15
        self.d.polygon([(x2 * S, y2 * S), ((x2 - L * math.cos(ang - 0.4)) * S, (y2 - L * math.sin(ang - 0.4)) * S),
                        ((x2 - L * math.cos(ang + 0.4)) * S, (y2 - L * math.sin(ang + 0.4)) * S)], fill=color)
        if label:
            self.text((x1 + x2) / 2, (y1 + y2) / 2 - 20, label, lf or font(FA, 16), fill=MUTED)

    def save(self, name):
        self.im.save(os.path.join(IMAGES, name), optimize=True)


# ---------------------------------------------------------------- architecture
def arch():
    c = Canvas(1500, 800)
    fb, f, fm, fs = font(FAB, 22), font(FA, 17), font(MONO, 15), font(FA, 15)
    c.text(750, 42, 'معماری سه‌لایه سامانه اداره پست (نسخه PostgreSQL)', font(FAB, 26), fill=NAVY)
    c.text(750, 82, 'قواعد کسب‌وکار در پایگاه داده اجرا می‌شوند؛ برنامه وب فقط آن‌ها را فراخوانی می‌کند و پیام فارسی را نشان می‌دهد',
           font(FA, 16), fill=MUTED)
    # browser (right)
    c.box(1180, 300, 280, 170, '#eef2f7', NAVY, [('مرورگر کاربر', fb, True), ('HTML و CSS راست‌به‌چپ', f, True),
                                                ('نمودار SVG، تاریخ شمسی', f, True), ('بدون کتابخانه خارجی', f, True)])
    # app (middle)
    c.box(600, 200, 450, 370, CREAM, NAVY, [('برنامه وب: Flask 3', fb, True), ('gunicorn  ·  127.0.0.1:5050', fm, False),
                                           ('views.py  db.py  meta.py  ui.py', fm, False),
                                           ('فرم و منو از کاتالوگ PostgreSQL', f, True), ('CSRF و Content-Security-Policy', f, True),
                                           ('ترجمه خطا با COMMENT قیدها', f, True), ('هر درخواست = یک تراکنش', f, True),
                                           ('کاربر کم‌امتیاز postoffice_app', f, True)])
    # database (left)
    c.box(40, 130, 440, 560, '#fff5f5', RED)
    c.text(260, 175, 'PostgreSQL 15+', fb, fill=NAVY, rtl=False)
    c.text(260, 215, 'پایگاه داده postoffice', f)
    rows = [('core', '%s جدول، %s نوع شمارشی، %s دامنه' % (fa(C['core_tables']), fa(C['enums']), fa(C['domains']))),
            ('audit', 'ممیزی تغییرات با JSONB'),
            ('util', '%s تابع کمکی' % fa(C['util_functions'])),
            ('report', '%s نما و %s نمای مادی' % (fa(C['views']), fa(C['materialized_views']))),
            ('rules', '%s تریگر' % fa(C['triggers'])),
            ('api', '%s رویه و %s تابع' % (fa(C['api_procedures']), fa(C['api_functions'])))]
    for i, (schema, what) in enumerate(rows):
        y = 275 + i * 52
        c.box(62, y - 20, 396, 40, 'white', '#e5c3c6', r=8, width=1)
        c.text(78, y, schema, fm, fill=RED, rtl=False, anchor='l')
        c.text(445, y, what, fs, anchor='r')
    c.text(260, 610, 'ICU fa-IR  ·  Asia/Tehran', fm, fill=MUTED, rtl=False)
    c.text(260, 645, 'شِما = فضای نام جدا برای هر نوع شیء', fs, fill=MUTED)
    c.arrow(1180, 365, 1050, 365, NAVY, 'HTTP')
    c.arrow(1050, 410, 1180, 410, NAVY)
    c.arrow(600, 330, 480, 330, NAVY)
    c.text(540, 285, 'psycopg 3', font(MONO, 14), fill=MUTED, rtl=False)
    c.text(540, 305, 'پرس‌وجوی پارامتری', font(FA, 14), fill=MUTED)
    c.arrow(480, 380, 600, 380, NAVY)
    c.arrow(600, 520, 480, 600, MUTED, dash=True)
    c.text(560, 600, 'خواندن کاتالوگ', font(FA, 14), fill=MUTED)
    c.box(600, 630, 450, 110, '#f8fafc', MUTED, [('tools/deploy.sh  ·  sql/00…10', fm, False),
                                                 ('ساخت اشیا با نقش postoffice_owner', f, True)])
    c.arrow(600, 685, 480, 685, MUTED)
    c.save('arch.png')


# ---------------------------------------------------------------- ER
def er():
    col = lambda k: 40 + 252 * k
    pos = {
        'province': (0, 60), 'region': (1, 60), 'postal_address': (3, 60), 'post_office_phone': (5, 60),
        'post_office': (2, 190), 'employee_phone': (0, 190), 'tariff': (5, 190),
        'employee': (1, 320), 'manager': (2, 320), 'po_box': (4, 320), 'box_key': (5, 320),
        'mailman': (1, 450), 'clerk': (2, 450), 'rental': (4, 450), 'payment': (5, 450), 'vehicle': (0, 450),
        'vehicle_model': (0, 580), 'customer': (3, 580), 'customer_phone': (5, 580),
        'parcel': (2, 700), 'individual_customer': (4, 700), 'organization_customer': (5, 700),
        'letter': (1, 830), 'package': (2, 830), 'tracking_event': (3, 830), 'complaint': (4, 830), 'change_log': (0, 830),
    }
    pos = {k: (col(a), b) for k, (a, b) in pos.items()}
    assert set(pos) == {t.split('.')[1] for t in INV['tables']}, set(t.split('.')[1] for t in INV['tables']) ^ set(pos)
    groups = {'#dbe4f0': ['province', 'region', 'postal_address', 'post_office', 'post_office_phone'],
              '#dcefe3': ['employee', 'employee_phone', 'manager', 'clerk', 'mailman'],
              '#f6edcf': ['vehicle_model', 'vehicle'],
              '#f7dfe3': ['customer', 'customer_phone', 'individual_customer', 'organization_customer'],
              '#fbe6d4': ['tariff', 'po_box', 'box_key', 'rental', 'payment'],
              '#e6e1f2': ['parcel', 'letter', 'package', 'tracking_event', 'complaint'],
              '#eceff3': ['change_log']}
    color = {n: cl for cl, ns in groups.items() for n in ns}
    BW, BH = 212, 46
    c = Canvas(1560, 1000)
    center = lambda n: (pos[n][0] + BW / 2, pos[n][1] + BH / 2)

    def border(n, tx, ty):
        cx, cy = center(n); dx, dy = tx - cx, ty - cy
        if dx == 0 and dy == 0: return cx, cy
        sx = (BW / 2) / abs(dx) if dx else 1e9; sy = (BH / 2) / abs(dy) if dy else 1e9
        k = min(sx, sy); return cx + dx * k, cy + dy * k

    for fk in INV['fks']:
        p, ch = fk['parent'].split('.')[1], fk['child'].split('.')[1]
        casc = 'DELETE CASCADE' in fk['action']
        clr = RED if casc else '#64748b'
        if p == ch:  # supervisor of an employee
            x, y = pos[p]
            c.d.arc([(x + BW - 44) * S, (y - 30) * S, (x + BW + 18) * S, (y + 22) * S], 180, 90, fill=clr, width=2 * S)
            continue
        (px, py), (cx_, cy_) = center(p), center(ch)
        a = border(p, cx_, cy_); b = border(ch, px, py)
        c.line(a[0], a[1], b[0], b[1], clr, width=2)
        ang = math.atan2(a[1] - b[1], a[0] - b[0])                    # crow's foot at the child
        bx, by = b[0] + 18 * math.cos(ang), b[1] + 18 * math.sin(ang)
        nx, ny = math.cos(ang + 1.5708), math.sin(ang + 1.5708)
        for off in (-9, 0, 9):
            c.line(bx, by, b[0] + off * nx, b[1] + off * ny, clr, width=2)
        ang2 = math.atan2(b[1] - a[1], b[0] - a[0])                   # bar at the parent
        mx, my = a[0] + 10 * math.cos(ang2), a[1] + 10 * math.sin(ang2)
        c.line(mx + 7 * math.cos(ang2 + 1.57), my + 7 * math.sin(ang2 + 1.57), mx - 7 * math.cos(ang2 + 1.57), my - 7 * math.sin(ang2 + 1.57), clr, width=2)
    fm = font(MONO, 15)
    for n, (x, y) in pos.items():
        c.box(x, y, BW, BH, color[n], NAVY if n != 'change_log' else MUTED, [(n, fm, False)], r=8)
    lf = font(FA, 16); ly = 950; x = 1520
    items = [('#dbe4f0', 'سازمان و مکان'), ('#dcefe3', 'کارکنان'), ('#f6edcf', 'ناوگان'), ('#f7dfe3', 'مشتریان'),
             ('#fbe6d4', 'صندوق و قرارداد'), ('#e6e1f2', 'مرسولات و شکایات'), ('#eceff3', 'ممیزی')]
    for cl, s in items:
        w = c.d.textlength(s, font=lf, direction='rtl') / S
        c.d.rectangle([(x - 20) * S, (ly - 10) * S, x * S, (ly + 10) * S], fill=cl, outline=NAVY, width=S)
        c.text(x - 30, ly, s, lf, anchor='r')
        x -= 30 + w + 34
    c.line(x - 40, ly, x, ly, RED, width=3)
    c.text(x - 50, ly, 'حذف آبشاری (ON DELETE CASCADE)', lf, anchor='r')
    c.save('er.png')


# ---------------------------------------------------------------- schemas and build order
def schemas():
    c = Canvas(1500, 980)
    fb, f, fm = font(FAB, 19), font(FA, 16), font(MONO, 15)
    c.text(750, 40, 'شِماها و ترتیب ساخت اسکریپت‌ها', font(FAB, 26), fill=NAVY)
    c.text(750, 78, 'شِماهای داده یک بار ساخته می‌شوند؛ شِماهای کد در هر استقرار حذف و دوباره ساخته می‌شوند', font(FA, 16), fill=MUTED)
    steps = [
        ('00_create_database.sql', 'نقش‌ها، پایگاه داده و افزونه‌ها', 'postgres (یک بار)', False),
        ('01_schema.sql', 'جدول‌های پایه و ممیزی: %s جدول، %s نمایه و قیدها' % (fa(C['tables']), fa(C['indexes'])), 'داده: فقط اگر نباشد', True),
        ('02_util.sql', '%s تابع کمکی، اسکالر و جدولی' % fa(C['util_functions']), 'کد: بازسازی', False),
        ('03_report.sql', '%s نمای گزارشی و یک نمای مادی' % fa(C['views']), 'کد: بازسازی', False),
        ('04_rules.sql', '%s تریگر قواعد کسب‌وکار و ممیزی' % fa(C['triggers']), 'کد: بازسازی', False),
        ('05_api_operations.sql', 'رویه‌های ثبت، تغییر، حذف و تراکنش‌ها', 'کد: بازسازی', False),
        ('06_api_reports.sql', 'توابع گزارش و جستجو، خروجی چندبخشی', 'کد: بازسازی', False),
        ('07_api_catalog.sql', 'عنوان و توضیح فارسی عملیات و گزارش‌ها', 'کد: بازسازی', False),
        ('08_security.sql', 'دسترسی‌ها (حداقل امتیاز)', 'هر بار', False),
        ('09_sample_data.sql', 'داده نمونه', 'فقط روی پایگاه خالی', True),
        ('10_tests.sql', 'آزمون‌ها با کاربر برنامه؛ در پایان برگشت', 'فقط هنگام آزمون', False),
    ]
    y = 115; H = 58
    for i, (fname, what, when, data) in enumerate(steps):
        fill = CREAM if data else 'white'
        stroke = NAVY if data else RED
        c.box(560, y, 380, H, fill, stroke, [(fname, fm, False)], r=10)
        c.text(1470, y + H / 2, what, f, anchor='r')
        c.text(540, y + H / 2, when, font(FA, 15), fill=MUTED, anchor='r')
        if i < len(steps) - 1:
            c.arrow(750, y + H, 750, y + H + 10, MUTED)
        y += H + 10
    # legend
    c.box(1430, 900, 30, 22, CREAM, NAVY, r=4); c.text(1415, 911, 'داده دارد', f, anchor='r')
    c.box(1250, 900, 30, 22, 'white', RED, r=4); c.text(1235, 911, 'فقط کد', f, anchor='r')
    c.text(1000, 911, 'اسکریپت ۰۰ را deploy/setup_database.sh اجرا می‌کند و بقیه را tools/deploy.sh', font(FA, 15), fill=MUTED, anchor='r')
    c.save('schemas.png')


arch(); er(); schemas()
print('diagrams written to', IMAGES)
