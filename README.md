# سامانه اداره پست و صندوق پستی — نسخه PostgreSQL

پروژه پایگاه داده: مدیریت ادارات پست، کارکنان، ناوگان، مشتریان (حقیقی/حقوقی)، صندوق‌های پستی و کلیدها،
قراردادهای اجاره و پرداخت‌ها، مرسولات (نامه/بسته) با رهگیری، و شکایات.
این نسخه بازنویسی کامل نسخه SQL Server روی **PostgreSQL 15+** است، با رابط وب جدید **Flask**.

همه قواعد کسب‌وکار در خود پایگاه داده اجرا می‌شوند (قیدها، دامنه‌ها، تریگرها و رویه‌های شِمای `api`)؛
رابط وب فقط داده را نشان می‌دهد و پیام‌های فارسی پایگاه داده را به کاربر می‌گوید.

## ساختار

```
sql/
  00_create_database.sql   نقش‌ها و پایگاه داده (یک بار، با کاربر postgres)
  01_schema.sql            شِماها، ENUMها، DOMAINها، ۲۶ جدول، قیدها، نمایه‌ها (فقط اگر جدول‌ها نباشند)
  02_util.sql              توابع کمکی (اسکالر و جدولی)
  03_report.sql            ۵۷ نمای گزارشی + یک نمای مادی
  04_rules.sql             تریگرهای قواعد کسب‌وکار و ممیزی (JSONB)
  05_api_operations.sql    رویه‌ها: ثبت، تغییر، حذف و تراکنش‌های چندمرحله‌ای
  06_api_reports.sql       توابع گزارش، جستجو و تحلیل (چند خروجی با refcursor)
  07_api_catalog.sql       عنوان و توضیح فارسی هر عملیات و گزارش (COMMENT)
  08_security.sql          دسترسی‌ها با حداقل امتیاز
  09_sample_data.sql       داده نمونه (فقط روی پایگاه خالی)
  10_tests.sql             آزمون‌های پایگاه داده (در پایان ROLLBACK می‌شود)
postoffice/                برنامه وب (Flask): db.py، meta.py، views.py، templates/، static/
deploy/                    setup_database.sh و فایل سرویس systemd
tools/deploy.sh            ساخت/به‌روزرسانی اشیای پایگاه داده
tests/test_app.py          آزمون‌های واحد برنامه (بدون نیاز به پایگاه داده)
```

### نقش‌ها
| نقش | کاربرد |
|---|---|
| `postoffice_owner` | مالک همه اشیا؛ فقط برای اجرای اسکریپت‌ها |
| `postoffice_app` | کاربر برنامه وب: خواندن/نوشتن جدول‌ها، اجرای `api`، بدون DDL و بدون نوشتن در گزارش ممیزی |
| `postoffice_report` | فقط خواندنی (بدون ورود؛ برای تحلیلگران) |

## نصب روی سرور (Ubuntu)

پیش‌نیازها (یک بار):
```bash
sudo apt-get update
sudo apt-get install -y postgresql python3-venv
```

سپس در پوشه پروژه:
```bash
cd /root/pro_database/postoffice_pg
bash deploy/setup_database.sh          # نقش‌ها، پایگاه داده و فایل .env با رمزهای تصادفی
bash tools/deploy.sh --test            # ساخت اشیا، داده نمونه، و اجرای آزمون‌های پایگاه داده
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python -m unittest discover -s tests
```

اجرا به‌صورت سرویس (فقط روی 127.0.0.1:5050):
```bash
sudo cp deploy/postoffice.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now postoffice
```
دسترسی از رایانه خودتان با تونل SSH:
```bash
ssh -L 5050:127.0.0.1:5050 root@SERVER
# سپس در مرورگر: http://127.0.0.1:5050
```

اجرای آزمایشی بدون سرویس: `.venv/bin/flask --app wsgi run --port 5050`

### به‌روزرسانی
بعد از تغییر فایل‌های `sql/`: `bash tools/deploy.sh` (داده‌ها حفظ می‌شوند؛ فقط کد و نماها بازسازی می‌شوند)،
سپس در رابط وب «پایگاه داده ← خواندن دوباره ساختار» یا `sudo systemctl restart postoffice`.
`bash tools/deploy.sh --reset` همه داده‌ها را پاک و از نو می‌سازد (فقط برای نسخه نمایشی).

## تفاوت‌ها با نسخه SQL Server

- **ENUM** به‌جای CHECK با فهرست مقادیر؛ رابط وب گزینه‌ها را از `pg_enum` می‌خواند.
- **DOMAIN** با CHECK نام‌دار (کد پستی، کد ملی، تلفن، ایمیل، مبلغ، وزن، درصد، کد رهگیری) به‌جای alias type و RULE.
- جدا بودن زیرنوع‌های مشتری با **کلید خارجی ترکیبی** `(customer_id, customer_type)` به‌جای تریگر.
- همپوشانی قراردادهای یک صندوق با **EXCLUDE USING gist** و یک قرارداد فعال با **نمایه یکتای جزئی** ناممکن است.
- حجم بسته **ستون محاسبه‌شده ذخیره‌شده** (`GENERATED ALWAYS AS … STORED`) است.
- پیام هر قید در **COMMENT ON CONSTRAINT** ذخیره است و رابط وب همان را نشان می‌دهد؛ خطاهای قواعد کسب‌وکار
  با SQLSTATE کلاس `BR` (مثلاً `BR402`) برمی‌گردند.
- گزارش ممیزی **JSONB** با نمایه GIN؛ ستون‌های تغییرکرده با مقایسه JSONB.
- **CONSTRAINT TRIGGER** برای جمع پرداخت‌ها، تریگر **INSTEAD OF** روی نمای ورود مشتری حقیقی، تریگرهای `SECURITY DEFINER`.
- رویه‌ها (`PROCEDURE`) خروجی را در پارامترهای `INOUT` برمی‌گردانند؛ گزارش‌های چندبخشی **SETOF refcursor** هستند؛
  Pivot پویا با `OPEN … FOR EXECUTE format(%I)`؛ بستن روزانه با بلوک‌های `BEGIN … EXCEPTION` (نقطه ذخیره).
- `FILTER`، `DISTINCT ON`، `LATERAL`، `GROUPING SETS/ROLLUP`، `WITH RECURSIVE … SEARCH/CYCLE`، `percentile_cont`،
  جستجوی تمام‌متن (`tsvector` + GIN)، نمای مادی، collation فارسی ICU (`fa-IR`) و منطقه زمانی تهران.

## رابط کاربری

منوی افقی بالای صفحه با طرح «تمبر پستی» (کرم، سرمه‌ای، قرمز)، راست‌به‌چپ و تاریخ شمسی:
داشبورد با نمودارهای SVG، رهگیری با خط زمانی و مراحل گردش کار، کارت‌های عملیات با جستجو و فیلتر گروه،
داده‌ها (افزودن/ویرایش/حذف همه جدول‌ها)، گزارش‌ها با خروجی CSV، و صفحه پایگاه داده (فهرست اشیا).
فرم‌ها کاملاً از کاتالوگ PostgreSQL ساخته می‌شوند (نوع ستون، کلید خارجی، ENUM، پیش‌فرض‌ها).
Content-Security-Policy سخت‌گیرانه (بدون اسکریپت یا استایل درون‌خطی) و توکن CSRF در همه فرم‌ها.

## مستندات

- **گزارش کامل پروژه:** `docs/PostOfficeDB_PostgreSQL_Report.pdf` (و نسخه Word آن `.docx`)
- **مستندات Markdown:**
  - `docs/architecture.md`: معماری، جدول‌ها و نمودار ER
  - `docs/database_objects.md`: همه نوع‌ها، توابع، تریگرها، نمایه‌ها، نماها، رویه‌ها و کدهای قواعد
  - `docs/transactions.md`: تراکنش‌ها و ACID
  - `docs/compliance.md`: انطباق با معیارهای درس
  - `docs/demo_scenario.md`: سناریوی نمایش
- **ساخت دوباره:** همه از روی اسکریپت‌های `sql/` ساخته می‌شوند: `bash docs/build/build.sh`. این کار به python-docx، Pillow و LibreOffice نیاز دارد و به پایگاه داده کاری ندارد.

## امنیت
- فایل `.env` (رمزها) در git نیست؛ نمونه آن `.env.example` است.
- برنامه با کاربر کم‌امتیاز `postoffice_app` وصل می‌شود؛ رمزها روی خط فرمان دیده نمی‌شوند.
- سرویس وب فقط روی 127.0.0.1 گوش می‌دهد.
