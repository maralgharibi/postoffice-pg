# اشیای برنامه‌پذیر پایگاه داده

> این فایل خودکار از اسکریپت‌های پوشه `sql/` ساخته می‌شود (`docs/build/build.sh`)؛ آن را دستی ویرایش نکنید.

همه اعداد این بخش از متن اسکریپت‌ها شمرده شده‌اند. روی پایگاه داده مستقرشده همین فهرست را تابع `api.database_object_inventory()` و صفحه «پایگاه داده» رابط وب نشان می‌دهند.

## ۱. نوع‌های شمارشی (ENUM) و دامنه‌ها (DOMAIN)

به جای نوع‌های کاربر (alias type) و RULE نسخه SQL Server، PostgreSQL دو ابزار بهتر دارد:

- **ENUM:** فهرست ثابت مقادیر، با ترتیب. رابط وب گزینه‌های فهرست کشویی را از `pg_enum` می‌خواند و ترتیب برچسب‌های `parcel_status` همان ترتیب گردش کار است.
- **DOMAIN:** نوع پایه + قید CHECK نام‌دار. هر ستونی که از دامنه استفاده کند همان قاعده را دارد و پیام فارسی قید در `COMMENT ON CONSTRAINT` ذخیره است.

### نوع‌های ENUM (۲۴ نوع، در ۲۵ ستون)

| نوع | مقادیر | ستون‌ها |
|---|---|---|
| `office_type` | مرکزی، شعبه، باجه | `post_office.office_type` |
| `gender` | مرد، زن | `employee.gender`، `individual_customer.gender` |
| `contract_type` | رسمی، پیمانی، قراردادی | `employee.contract_type` |
| `work_shift` | صبح، عصر، شب | `clerk.work_shift` |
| `vehicle_type` | موتورسیکلت، خودرو، وانت، کامیون | `vehicle_model.vehicle_type` |
| `vehicle_status` | فعال، در تعمیر، از رده خارج | `vehicle.status` |
| `customer_type` | حقیقی، حقوقی | `customer.customer_type`، `individual_customer.customer_type`، `organization_customer.customer_type` |
| `box_size` | کوچک، متوسط، بزرگ | `tariff.box_size` |
| `box_status` | آزاد، اجاره‌شده، خراب | `po_box.status` |
| `key_type` | اصلی، یدک | `box_key.key_type` |
| `key_status` | نزد مشتری، نزد اداره، مفقود | `box_key.status` |
| `contract_status` | فعال، پایان‌یافته، لغوشده | `rental.contract_status` |
| `pay_method` | نقدی، کارت، اینترنتی | `payment.method` |
| `pay_status` | موفق، ناموفق، در انتظار | `payment.pay_status` |
| `parcel_priority` | عادی، فوری | `parcel.priority` |
| `parcel_status` | ثبت‌شده، در حال ارسال، تحویل‌شده، برگشتی | `parcel.status` |
| `service_type` | عادی، سفارشی، پیشتاز، ویژه | `parcel.service_type` |
| `delivery_result` | موفق، ناموفق | `parcel.delivery_status` |
| `letter_type` | عادی، سفارشی | `letter.letter_type` |
| `complaint_status` | باز، در حال بررسی، بسته | `complaint.follow_up_status` |
| `complaint_priority` | عادی، مهم، فوری | `complaint.priority` |
| `channel` | حضوری، تلفنی، اینترنتی | `complaint.channel` |
| `parcel_kind` | نامه، بسته | پارامتر رویه‌ها |
| `employee_role` | مدیر، متصدی، نامه‌رسان، سایر | پارامتر رویه‌ها |

### دامنه‌ها (۸ دامنه، در ۲۸ ستون)

| دامنه | نوع پایه | قید | پیام فارسی | ستون‌ها |
|---|---|---|---|---|
| `postal_code` | `char(10)` | `VALUE ~ '^[0-9]{10}$'` | کد پستی باید دقیقاً ۱۰ رقم باشد. | `postal_address.postal_code`، `post_office.postal_code`، `employee.postal_code`، `customer.postal_code`، `parcel.receiver_postal_code` |
| `national_id` | `char(10)` | `VALUE ~ '^[0-9]{10}$'` | کد ملی باید دقیقاً ۱۰ رقم باشد. | `employee.national_id`، `individual_customer.national_id` |
| `phone` | `varchar(15)` | `VALUE ~ '^[0-9+]{8,15}$'` | شماره تلفن باید ۸ تا ۱۵ کاراکتر و فقط رقم یا + باشد. | `post_office_phone.phone`، `employee_phone.phone`، `customer_phone.phone`، `parcel.receiver_phone` |
| `email` | `varchar(100)` | `VALUE ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'` | قالب ایمیل درست نیست (مثال: name@example.com). | `post_office.email`، `employee.email`، `customer.email` |
| `money_rial` | `numeric(15,0)` | `VALUE >= 0` | مبلغ ریالی نمی‌تواند منفی باشد. | `employee.salary`، `manager.management_bonus`، `tariff.annual_fee`، `tariff.deposit`، `rental.contract_amount`، `payment.amount`، `parcel.declared_value` |
| `weight_kg` | `numeric(8,3)` | `VALUE > 0` | وزن باید بیشتر از صفر باشد. | `parcel.weight` |
| `percent` | `numeric(5,2)` | `VALUE BETWEEN 0 AND 100` | درصد باید بین ۰ و ۱۰۰ باشد. | `tariff.discount_percent` |
| `tracking_code` | `varchar(24)` | `VALUE ~ '^[A-Z0-9]{6,24}$'` | کد رهگیری باید ۶ تا ۲۴ حرف بزرگ لاتین یا رقم باشد. | `parcel.parcel_id`، `letter.parcel_id`، `package.parcel_id`، `tracking_event.parcel_id`، `complaint.parcel_id` |

> PostgreSQL هم دستوری به نام `CREATE RULE` دارد، ولی آن بازنویسی پرس‌وجو است، نه قید مقدار ستون، و استفاده از آن توصیه نمی‌شود. معادل درست RULE نسخه SQL Server در PostgreSQL همین DOMAIN با CHECK است.

## ۲. توابع کمکی (شِمای util)

۲۴ تابع در سه نوع: ۱۷ تابع اسکالر، ۴ تابع جدولی درون‌خطی (`LANGUAGE sql`، که برنامه‌ریز پرس‌وجو آن را در پرس‌وجوی فراخوان باز می‌کند؛ معادل inline TVF) و ۳ تابع جدولی چنددستوری (`LANGUAGE plpgsql` با `RETURN QUERY`؛ معادل multi-statement TVF). نماها، تریگرها و رویه‌ها از این توابع استفاده می‌کنند.

| تابع | نوع | خروجی | کار |
|---|---|---|---|
| `fail(p_code, p_message)` | اسکالر | `void` | خطای قاعده کسب‌وکار را با SQLSTATE کلاس `BR` و پیام فارسی برمی‌گرداند؛ همه قواعد از این تابع خطا می‌دهند. |
| `next_code(p_prefix, p_sequence)` | اسکالر | `text` | کد خوانا می‌سازد: پیشوند + تاریخ yymmdd + شماره شش‌رقمی از SEQUENCE (مثلاً `IR261223000017`)؛ کد تکراری را رد می‌کند. |
| `age_years(p_birth, p_as_of = …)` | اسکالر | `integer` | سن به سال در یک تاریخ. |
| `is_valid_postal_code(p_code)` | اسکالر | `boolean` | درستی قالب کد پستی ده‌رقمی. |
| `rental_paid(p_contract_no)` | اسکالر | `numeric` | جمع پرداخت‌های موفق یک قرارداد. |
| `rental_balance(p_contract_no)` | اسکالر | `numeric` | مانده قرارداد: مبلغ قرارداد منهای پرداخت‌های موفق. |
| `box_fee(p_tariff_id)` | اسکالر | `numeric` | هزینه سال اول صندوق: هزینه سالانه با تخفیف + ودیعه. |
| `free_box_count(p_office_id)` | اسکالر | `integer` | تعداد صندوق‌های آزاد یک اداره. |
| `parcel_postage(p_weight, p_service, p_priority, p_declared)` | اسکالر | `numeric` | هزینه پستی: پایه هر سرویس + هزینه هر کیلوگرم بالای ۰٫۵، ۳۰٪ اضافه برای فوری و ۰٫۵٪ ارزش اظهارشده به‌عنوان بیمه. |
| `parcel_sla_days(p_service, p_priority)` | اسکالر | `integer` | مهلت تحویل هر سرویس به روز؛ برای مرسوله فوری نصف می‌شود. |
| `event_time()` | اسکالر | `timestamp` | زمان رویداد رهگیری: اکنون. فقط مالک پایگاه داده می‌تواند برای ورود داده تاریخی زمان دیگری بدهد (`postoffice.event_at`). |
| `delivery_hours(p_register, p_delivery)` | اسکالر | `numeric` | فاصله ثبت تا تحویل به ساعت. |
| `is_parcel_delayed(p_register, p_service, p_priority, p_status, p_delivery)` | اسکالر | `boolean` | آیا مرسوله از مهلت سرویس خود گذشته است (تحویل دیرهنگام یا هنوز باز پس از مهلت). |
| `is_valid_parcel_transition(p_from, p_to)` | اسکالر | `boolean` | گردش کار مرسوله: ثبت‌شده ← در حال ارسال ← تحویل‌شده یا برگشتی. |
| `customer_parcel_count(p_customer_id)` | اسکالر | `integer` | تعداد مرسوله‌های یک مشتری. |
| `office_revenue(p_office_id, p_from = …, p_to = …)` | اسکالر | `numeric` | درآمد یک اداره (پرداخت‌های موفق) در یک بازه. |
| `rental_refund_amount(p_contract_no, p_as_of = …)` | اسکالر | `numeric` | مبلغ بازپرداخت هنگام لغو: پرداخت‌شده منهای سهم استفاده‌شده، گرد به هزار ریال. |
| `parcels_by_status(p_status = …, p_from = …, p_to = …)` | جدولی درون‌خطی (SQL) | `TABLE (…)` | مرسوله‌ها بر اساس وضعیت و بازه تاریخ. |
| `office_boxes(p_office_id)` | جدولی درون‌خطی (SQL) | `TABLE (…)` | صندوق‌های یک اداره با تعرفه، هزینه سال اول و دارنده فعلی (`LATERAL`). |
| `customer_parcels(p_customer_id)` | جدولی درون‌خطی (SQL) | `TABLE (…)` | مرسوله‌های یک مشتری با نوع و هزینه. |
| `customer_rentals(p_customer_id)` | جدولی درون‌خطی (SQL) | `TABLE (…)` | قراردادهای یک مشتری با پرداخت‌شده و مانده. |
| `office_statistics(p_office_id)` | جدولی چنددستوری (PL/pgSQL) | `TABLE (…)` | شاخص‌های یک اداره به‌صورت سطرهای (شاخص، مقدار). |
| `rental_payment_schedule(p_contract_no, p_installments)` | جدولی چنددستوری (PL/pgSQL) | `TABLE (…)` | برنامه اقساط مساوی یک قرارداد و سهم پوشش‌داده‌شده هر قسط. |
| `employee_subordinates(p_emp_id)` | جدولی چنددستوری (PL/pgSQL) | `TABLE (…)` | همه زیردستان مستقیم و غیرمستقیم یک کارمند (`WITH RECURSIVE` با `CYCLE`). |

## ۳. تریگرها (۲۷ تریگر)

- **زمان اجرا:** ۸ تریگر BEFORE (بررسی و اصلاح سطر پیش از نوشتن)، ۱۸ تریگر AFTER (بررسی با سطر نوشته‌شده و هماهنگ کردن جدول‌های دیگر) و ۱ تریگر INSTEAD OF روی نما. یکی از تریگرهای AFTER، تریگر قیدی (`CONSTRAINT TRIGGER`) است.
- **ترتیب:** تریگرهای یک جدول و یک رویداد به ترتیب نام اجرا می‌شوند؛ پیشوندهای `t10_`، `t20_`، `t80_` و `t90_` ترتیب را مشخص می‌کنند (اول بررسی، بعد رهگیری، در پایان ممیزی).
- **پیام خطا:** هر قاعده با `util.fail('BRxxx', 'پیام فارسی')` خطا می‌دهد و همه تغییرات آن دستور برمی‌گردد.
- **تابع‌ها:** ۲۳ تابع تریگر در شِمای `rules`؛ برنامه اجازه اجرای مستقیم آن‌ها را ندارد.

| تریگر | جدول یا نما | زمان و رویداد | تابع | کدهای قاعده |
|---|---|---|---|---|
| `t90_rental_audit` | `rental` | AFTER INSERT OR UPDATE OR DELETE | `audit_row` | — |
| `t90_payment_audit` | `payment` | AFTER INSERT OR UPDATE OR DELETE | `audit_row` | — |
| `t90_parcel_audit` | `parcel` | AFTER INSERT OR UPDATE OR DELETE | `audit_row` | — |
| `t90_complaint_audit` | `complaint` | AFTER INSERT OR UPDATE OR DELETE | `audit_row` | — |
| `t90_employee_audit` | `employee` | AFTER UPDATE OF salary, office_id, supervisor_id OR DELETE | `audit_row` | — |
| `t10_rental_validate` | `rental` | AFTER INSERT OR UPDATE OR DELETE | `rental_validate` | BR101، BR102، BR104 |
| `t20_rental_key_return` | `rental` | AFTER UPDATE OF contract_status | `rental_key_return` | — |
| `t10_po_box_validate` | `po_box` | AFTER INSERT OR UPDATE | `po_box_validate` | BR105، BR106 |
| `t10_post_office_validate` | `post_office` | AFTER INSERT OR UPDATE | `post_office_validate` | BR107، BR108 |
| `t10_payment_rules` | `payment` | BEFORE INSERT OR UPDATE | `payment_rules` | BR420، BR421 |
| `t20_payment_total` | `payment` | AFTER INSERT OR UPDATE (CONSTRAINT) | `payment_total` | BR109 |
| `t10_payment_before_delete` | `payment` | BEFORE DELETE | `payment_before_delete` | BR422 |
| `t10_employee_validate` | `employee` | AFTER INSERT OR UPDATE OF office_id, supervisor_id | `employee_validate` | BR113، BR114 |
| `t10_parcel_status_flow` | `parcel` | BEFORE INSERT OR UPDATE | `parcel_status_flow` | BR401، BR402، BR403 |
| `t20_parcel_rules` | `parcel` | BEFORE INSERT OR UPDATE | `parcel_rules` | BR115، BR404، BR405، BR406، BR407، BR408، BR409 |
| `t10_parcel_before_delete` | `parcel` | BEFORE DELETE | `parcel_before_delete` | BR410، BR411 |
| `t80_parcel_tracking_insert` | `parcel` | AFTER INSERT | `parcel_tracking` | — |
| `t80_parcel_tracking_update` | `parcel` | AFTER UPDATE OF status | `parcel_tracking` | — |
| `t10_letter_disjoint` | `letter` | AFTER INSERT OR UPDATE | `letter_disjoint` | BR120، BR122 |
| `t10_package_disjoint` | `package` | AFTER INSERT OR UPDATE | `package_disjoint` | BR121 |
| `t10_tracking_append_only` | `tracking_event` | BEFORE UPDATE OR DELETE | `tracking_append_only` | BR412، BR413 |
| `t10_vehicle_mileage` | `vehicle` | BEFORE UPDATE OF mileage | `vehicle_mileage` | BR430 |
| `t20_vehicle_retire` | `vehicle` | AFTER UPDATE OF status | `vehicle_retire` | — |
| `t10_mailman_vehicle` | `mailman` | AFTER INSERT OR UPDATE OF plate_no, start_km | `mailman_vehicle` | BR431، BR433 |
| `t10_box_key_rules` | `box_key` | AFTER INSERT OR UPDATE | `box_key_rules` | BR440، BR441، BR442 |
| `t10_complaint_rules` | `complaint` | BEFORE INSERT OR UPDATE | `complaint_rules` | BR116، BR450، BR451 |
| `t10_individual_entry_dml` | `individual_customer_entry` | INSTEAD OF INSERT OR UPDATE OR DELETE | `individual_entry_dml` | — |

### کار هر تابع تریگر

| تابع | کار |
|---|---|
| `audit_row` | ممیزی عمومی: سطر قبل و بعد را به‌صورت JSONB در `audit.change_log` می‌نویسد؛ `SECURITY DEFINER` است تا برنامه بتواند ثبت کند ولی نتواند ویرایش یا حذف کند. |
| `sync_box_status` | وضعیت صندوق را با قراردادها هماهنگ می‌کند: با قرارداد فعال «اجاره‌شده»، وگرنه «آزاد» (صندوق «خراب» دست نمی‌خورد). |
| `rental_validate` | متصدی همان اداره، صندوق سالم، مبلغ نه کمتر از پرداخت‌شده؛ سپس هماهنگ کردن وضعیت صندوق. |
| `rental_key_return` | وقتی قرارداد از حالت فعال خارج شود، کلیدهای نزد مشتری به اداره برمی‌گردند. |
| `po_box_validate` | وضعیت «اجاره‌شده» فقط با قرارداد فعال؛ تعداد صندوق‌ها از ظرفیت اداره بیشتر نشود. |
| `post_office_validate` | مدیر اداره کارمند همان اداره باشد؛ ظرفیت کمتر از صندوق‌های نصب‌شده نشود. |
| `payment_rules` | پرداخت برای قرارداد لغوشده ممنوع؛ مبلغ، قرارداد و روش پرداخت موفق تغییر نمی‌کند. |
| `payment_total` | تریگر قیدی (CONSTRAINT TRIGGER): جمع پرداخت‌های موفق از مبلغ قرارداد بیشتر نشود؛ سطر قرارداد قفل می‌شود. |
| `payment_before_delete` | پرداخت موفق سند مالی است و حذف نمی‌شود. |
| `employee_validate` | مدیر یک اداره به اداره دیگر منتقل نشود؛ چرخه سرپرستی ممنوع. |
| `parcel_status_flow` | مرسوله جدید «ثبت‌شده» است؛ فقط تغییر وضعیت‌های مجاز؛ اطلاعات تحویل مرسوله تحویل‌شده ثابت است. |
| `parcel_rules` | تاریخ‌ها، سقف وزن، کامل بودن اطلاعات تحویل، تحویل فقط در صندوق دارای قرارداد و با نامه‌رسان همان اداره. |
| `parcel_before_delete` | فقط مرسوله «ثبت‌شده» و بدون شکایت حذف می‌شود. |
| `parcel_tracking` | رهگیری خودکار: هنگام ثبت و هر تغییر وضعیت، رویداد با شماره بعدی و زمانی پس از رویداد قبلی ثبت می‌شود. |
| `letter_disjoint` | هر مرسوله یا نامه است یا بسته (تخصص مجزا)؛ وزن نامه حداکثر ۲ کیلوگرم. |
| `package_disjoint` | هر مرسوله یا نامه است یا بسته (تخصص مجزا). |
| `tracking_append_only` | تاریخچه رهگیری فقط افزودنی است؛ ویرایش و حذف ممنوع (مگر همراه مرسوله). |
| `vehicle_mileage` | کارکرد خودرو کاهش نمی‌یابد. |
| `vehicle_retire` | خودروی از رده خارج، خودکار از نامه‌رسان گرفته می‌شود. |
| `mailman_vehicle` | فقط خودروی فعال تحویل نامه‌رسان می‌شود؛ کیلومتر شروع از کارکرد خودرو بیشتر نیست. |
| `box_key_rules` | کلید فقط برای صندوق دارای قرارداد فعال و با تاریخ تحویل به مشتری داده می‌شود؛ حداکثر ۳ کلید برای هر صندوق. |
| `complaint_rules` | گردش کار شکایت: باز ← در حال بررسی ← بسته؛ بستن بدون پاسخ ممنوع؛ شکایت بسته‌شده نهایی است. |
| `individual_entry_dml` | تریگر INSTEAD OF روی نمای `report.individual_customer_entry`: درج، ویرایش و حذف مشتری حقیقی را در دو جدول `customer` و `individual_customer` انجام می‌دهد. |

## ۴. نمایه‌ها (Index)

PostgreSQL برای کلید خارجی خودکار نمایه نمی‌سازد؛ نمایه‌های زیر برای اتصال‌ها و فیلترهای پرکاربرد ساخته شده‌اند. ۶ نمایه جزئی (`WHERE`) فقط سطرهای لازم را نگه می‌دارند، ۴ نمایه با `INCLUDE` خواندن فقط از نمایه (index-only scan) را ممکن می‌کنند و ۲ نمایه GIN برای JSONB ممیزی و جستجوی متن کامل شکایات است. کلیدهای اصلی و قیدهای UNIQUE هم نمایه خودشان را دارند.

| نمایه | جدول | روش | ستون‌ها | INCLUDE / WHERE |
|---|---|---|---|---|
| `ux_rental_active_box` (UNIQUE) | `rental` | btree | `office_id, box_no` | `WHERE contract_status = 'فعال'` |
| `ix_region_province` | `region` | btree | `province_name` | — |
| `ix_post_office_region` | `post_office` | btree | `region_id` | — |
| `ix_employee_office` | `employee` | btree | `office_id` | — |
| `ix_employee_supervisor` | `employee` | btree | `supervisor_id` | `WHERE supervisor_id IS NOT NULL` |
| `ix_vehicle_model` | `vehicle` | btree | `model` | — |
| `ix_customer_postal_code` | `customer` | btree | `postal_code` | — |
| `ix_po_box_tariff` | `po_box` | btree | `tariff_id` | — |
| `ix_rental_customer` | `rental` | btree | `customer_id` | `INCLUDE (contract_status, start_date, end_date)` |
| `ix_rental_clerk` | `rental` | btree | `clerk_id` | — |
| `ix_rental_active_end` | `rental` | btree | `end_date` | `WHERE contract_status = 'فعال'` |
| `ix_payment_contract` | `payment` | btree | `contract_no` | `INCLUDE (amount, pay_status, pay_date)` |
| `ix_payment_date` | `payment` | btree | `pay_date` | — |
| `ix_parcel_sender` | `parcel` | btree | `sender_id` | `INCLUDE (status, send_date)` |
| `ix_parcel_status` | `parcel` | btree | `status, send_date` | — |
| `ix_parcel_mailman` | `parcel` | btree | `mailman_id` | `INCLUDE (delivery_time, register_date) WHERE mailman_id IS NOT NULL` |
| `ix_parcel_register_date` | `parcel` | btree | `register_date DESC` | — |
| `ix_parcel_receiver_lower` | `parcel` | btree | `lower(receiver_name) text_pattern_ops` | — |
| `ix_complaint_customer` | `complaint` | btree | `customer_id` | — |
| `ix_complaint_parcel` | `complaint` | btree | `parcel_id` | `WHERE parcel_id IS NOT NULL` |
| `ix_complaint_open` | `complaint` | btree | `priority, register_date` | `WHERE follow_up_status <> 'بسته'` |
| `ix_complaint_fulltext` | `complaint` | gin | `to_tsvector('simple', subject \|\| ' ' \|\| body)` | — |
| `ix_change_log_record` | `change_log` | btree | `table_name, record_key, changed_at` | — |
| `ix_change_log_new_data` | `change_log` | gin | `new_data jsonb_path_ops` | — |
| `ux_office_monthly_revenue_cache` (UNIQUE) | `office_monthly_revenue_cache` | btree | `office_id, month_start` | — |

## ۵. پرس‌وجوهای پیشرفته به‌کاررفته

جدول زیر نشان می‌دهد هر امکان پیشرفته SQL در کدام رویه‌ها و توابع شِمای `api` به کار رفته است (از متن تعریف آن‌ها استخراج شده است). نماهای شِمای `report` هم از `DISTINCT ON`، `FILTER`، `LATERAL`، تابع پنجره‌ای، `percentile_cont` و `WITH RECURSIVE … SEARCH` استفاده می‌کنند.

| امکان | توضیح | تعداد | نمونه‌ها |
|---|---|---|---|
| تراکنش و SAVEPOINT | بلوک `BEGIN … EXCEPTION` (نقطه ذخیره) که خطای یک مرحله را جدا برمی‌گرداند | ۱ | `daily_closing` |
| refcursor | چند خروجی با `SETOF refcursor` | ۸ | `track_parcel_full`، `customer_activity_report`، `financial_summary`، `key_inventory`، … |
| SQL پویا | `EXECUTE format(...)` با `%I` و `%L` (شناسه و مقدار امن) | ۱ | `monthly_revenue_pivot` |
| CTE | `WITH ... AS (...)` | ۱۱ | `bulk_dispatch_parcels`، `revenue_report`، `employee_hierarchy`، `search_parcels`، … |
| CTE بازگشتی | `WITH RECURSIVE` (سلسله‌مراتب سرپرستی) | ۱ | `employee_hierarchy` |
| تابع پنجره‌ای | `OVER (PARTITION BY ... ORDER BY ...)`: رتبه، جمع تجمعی، `lag` | ۱۲ | `search_customers`، `unpaid_rentals`، `financial_summary`، `employee_performance`، … |
| GROUPING SETS / ROLLUP / CUBE | جمع‌های چندسطحی در یک پرس‌وجو | ۵ | `revenue_report`، `payment_statistics`، `salary_statistics`، `delivery_success_rate`، … |
| FILTER | تجمیع شرطی `count(*) FILTER (WHERE ...)` | ۵ | `average_delivery_time`، `parcel_volume_report`، `delivery_success_rate`، `monthly_revenue_pivot`، … |
| LATERAL | زیرپرس‌وجوی وابسته به هر سطر (معادل `OUTER APPLY`) | ۱ | `supervisor_span_of_control` |
| جستجوی متن کامل | `to_tsvector` و `websearch_to_tsquery` با نمایه GIN | ۱ | `search_complaints` |
| قفل سطر (FOR UPDATE) | قفل سطرهایی که درستی قاعده به آن‌ها بستگی دارد (هم‌روندی) | ۱۶ | `set_box_maintenance`، `extend_rental`، `_parcel_status`، `add_tracking_event`، … |
| RETURNING | برگرداندن سطرهای تغییرکرده در همان دستور | ۱۲ | `create_individual_customer`، `create_organization_customer`، `create_rental`، `register_complaint`، … |
| جدول موقت | `CREATE TEMP TABLE ... ON COMMIT DROP` | ۲ | `financial_summary`، `data_quality_check` |
| generate_series | ساختن سری ماه‌ها یا اقساط | ۲ | `add_po_boxes`، `financial_summary` |

## ۶. نماها و عملیات

- **نماها:** ۵۷ نما و ۱ نمای مادی (`MATERIALIZED VIEW`) در شِمای `report`.
- **عملیات:** ۱۱۵ رویه و تابع در شِمای `api` (۳۸ `PROCEDURE` و ۷۷ `FUNCTION`)؛ ۱۱۴ عدد آن‌ها در رابط وب با عنوان و توضیح فارسی دیده می‌شوند و ۱ تابع داخلی است (نامش با `_` شروع می‌شود).
- **عنوان و توضیح:** هر دو با `COMMENT ON VIEW` یا `COMMENT ON ROUTINE` به شکل «گروه|عنوان|توضیح» در فایل `sql/07_api_catalog.sql` ذخیره شده‌اند.

### فهرست نماها (به تفکیک گروه)

**کارکنان و ناوگان** (۱۰)

| ردیف | نما | عنوان | توضیح |
|---|---|---|---|
| ۱ | `employee` | کارکنان با سن و سابقه | نمای اولیه پروژه. |
| ۲ | `mailman` | نامه‌رسان‌ها و خودرو | نمای اولیه پروژه. |
| ۳ | `office_employees` | کارکنان هر اداره | نمای اولیه پروژه. |
| ۴ | `expiring_insurance` | بیمه‌های رو به اتمام | خودروهایی که بیمه‌شان به‌زودی تمام می‌شود. |
| ۵ | `mailman_performance` | عملکرد نامه‌رسان‌ها | تحویل‌ها و میانگین زمان تحویل. |
| ۶ | `employee_directory` | دفترچه کارکنان | نقش، اداره، سرپرست، سابقه و تلفن. |
| ۷ | `clerk_performance` | عملکرد متصدیان | قراردادهای ثبت‌شده و رتبه در اداره. |
| ۸ | `vehicle_fleet_status` | وضعیت ناوگان | خودروها با نامه‌رسان، روز تا انقضای بیمه و کارکرد. |
| ۹ | `employee_salary_stats` | آمار حقوق | حقوق هر اداره و سمت با میانه (percentile_cont) و میانگین اداره. |
| ۱۰ | `supervision_tree` | درخت سرپرستی | زنجیره سرپرستی با CTE بازگشتی و SEARCH DEPTH FIRST. |

**مشتریان** (۹)

| ردیف | نما | عنوان | توضیح |
|---|---|---|---|
| ۱۱ | `individual_customer` | مشتریان حقیقی با سن | نمای اولیه پروژه. |
| ۱۲ | `customer` | مشتریان (نمای پایه) | نمای اولیه پروژه. |
| ۱۳ | `customer_details` | جزئیات مشتریان | مشتری با کد ملی یا شناسه شرکت. |
| ۱۴ | `customer_payment_ranking` | رتبه‌بندی پرداخت مشتریان | مجموع پرداخت، رتبه و چارک (NTILE). |
| ۱۵ | `customer_last_parcel` | آخرین مرسوله هر مشتری | آخرین مرسوله هر مشتری با LEFT JOIN LATERAL. |
| ۱۶ | `customer_parcel_history` | سابقه مرسولات مشتری | تعداد مرسوله، تحویل‌شده و مجموع هزینه پستی هر فرستنده. |
| ۱۷ | `customer_activity` | فعالیت مشتریان | قرارداد، مرسوله، پرداخت و آخرین فعالیت هر مشتری. |
| ۱۸ | `frequent_customers` | مشتریان پرتکرار | رتبه‌بندی مشتریان بر اساس تعداد مرسوله (RANK). |
| ۱۹ | `individual_customer_entry` | ورود مشتری حقیقی (INSTEAD OF) | نمای قابل درج: درج، ویرایش و حذف در آن با تریگر INSTEAD OF در دو جدول انجام می‌شود. |

**صندوق، قرارداد و پرداخت** (۱۶)

| ردیف | نما | عنوان | توضیح |
|---|---|---|---|
| ۲۰ | `rental` | قراردادها با مدت | نمای اولیه پروژه. |
| ۲۱ | `po_box` | صندوق‌ها (نمای پایه) | نمای اولیه پروژه. |
| ۲۲ | `available_boxes` | صندوق‌های آزاد | صندوق‌های قابل اجاره با اندازه و تعرفه. |
| ۲۳ | `active_rentals` | قراردادهای فعال | قراردادهای جاری. |
| ۲۴ | `rental_balance` | مانده بدهی قراردادها | مبلغ، پرداخت‌شده و مانده. |
| ۲۵ | `overdue_rentals` | قراردادهای سررسیدگذشته | قراردادهای فعالی که تاریخشان گذشته است. |
| ۲۶ | `office_box_occupancy` | اشغال صندوق‌ها | تعداد صندوق آزاد، اجاره‌شده و خراب هر اداره (count … FILTER). |
| ۲۷ | `monthly_revenue` | درآمد ماهانه | درآمد هر ماه با جمع تجمعی و رشد (توابع پنجره‌ای). |
| ۲۸ | `payment_summary_by_contract` | خلاصه پرداخت هر قرارداد | تعداد و درصد پرداخت‌شده. |
| ۲۹ | `payment_method_stats` | آمار روش‌های پرداخت | تعداد، مبلغ و نرخ موفقیت هر روش. |
| ۳۰ | `unpaid_rentals` | قراردادهای دارای بدهی | قراردادهای فعال با مانده و روز تا سررسید. |
| ۳۱ | `rentals_expiring_soon` | قراردادهای نزدیک سررسید | قراردادهایی که تا ۳۰ روز آینده تمام می‌شوند. |
| ۳۲ | `box_rental_history` | سابقه اجاره صندوق‌ها | ترتیب قراردادهای هر صندوق و قرارداد بعدی (LEAD). |
| ۳۳ | `tariff_effective_fee` | تعرفه‌ها با مبلغ مؤثر | هزینه پس از تخفیف و مبلغ سال اول با ودیعه. |
| ۳۴ | `key_status_summary` | وضعیت کلیدها | کلیدهای نزد مشتری، نزد اداره و مفقود در هر اداره. |
| ۳۵ | `office_monthly_revenue_cache` (مادی) | درآمد ماهانه ادارات (ذخیره‌شده) | نمای مادی (materialized view)؛ با «به‌روزرسانی گزارش ذخیره‌شده درآمد» تازه می‌شود. |

**ادارات و مناطق** (۶)

| ردیف | نما | عنوان | توضیح |
|---|---|---|---|
| ۳۶ | `post_office_stats` | آمار ادارات | تعداد صندوق و کارکنان. |
| ۳۷ | `region_stats` | آمار مناطق | تعداد ادارات هر منطقه. |
| ۳۸ | `office_revenue` | درآمد ادارات | مجموع پرداخت‌های موفق هر اداره. |
| ۳۹ | `office_performance` | عملکرد ادارات | درآمد، تحویل، کارکنان و رتبه هر اداره. |
| ۴۰ | `province_summary` | خلاصه استان‌ها | منطقه، اداره، مشتری و درآمد هر استان. |
| ۴۱ | `management_dashboard` | داشبورد مدیریتی | شاخص‌های کلیدی کل سامانه در یک سطر. |

**مرسولات و رهگیری** (۱۳)

| ردیف | نما | عنوان | توضیح |
|---|---|---|---|
| ۴۲ | `package` | بسته‌ها با حجم | بسته‌ها همراه با حجم محاسبه‌شده. |
| ۴۳ | `parcel_details` | جزئیات مرسوله‌ها (پایه) | نمای اولیه پروژه. |
| ۴۴ | `latest_tracking` | آخرین وضعیت رهگیری | آخرین رویداد هر مرسوله (DISTINCT ON). |
| ۴۵ | `parcel_status_summary` | خلاصه وضعیت مرسولات | تعداد مرسوله در هر وضعیت. |
| ۴۶ | `parcel_full_details` | جزئیات کامل مرسوله‌ها | هر مرسوله با فرستنده، نوع، هزینه پستی محاسبه‌شده، مهلت تحویل و نامه‌رسان. |
| ۴۷ | `undelivered_parcels` | مرسوله‌های تحویل‌نشده | مرسوله‌های ثبت‌شده یا در حال ارسال با سن و آخرین رویداد. |
| ۴۸ | `delayed_parcels` | مرسوله‌های دارای تأخیر | مرسوله‌هایی که از مهلت تحویل سرویس خود گذشته‌اند. |
| ۴۹ | `delivered_parcels` | مرسوله‌های تحویل‌شده | زمان تحویل و نتیجه مقایسه با مهلت (به‌موقع / با تأخیر). |
| ۵۰ | `parcel_service_usage` | استفاده از سرویس‌ها | سهم هر سرویس و اولویت از مرسولات و درآمد پستی. |
| ۵۱ | `daily_parcel_stats` | آمار روزانه مرسولات | تعداد، تحویل و وزن مرسولات در هر روز. |
| ۵۲ | `monthly_parcel_stats` | آمار ماهانه مرسولات | روند ماهانه با مقایسه ماه قبل (LAG). |
| ۵۳ | `tracking_timeline` | خط زمانی رهگیری | رویدادها با فاصله زمانی از رویداد قبلی (LAG). |
| ۵۴ | `parcel_routes` | مسیرهای پرتردد | شهر مبدأ و مقصد با تعداد و میانگین زمان تحویل. |

**شکایات و ممیزی** (۴)

| ردیف | نما | عنوان | توضیح |
|---|---|---|---|
| ۵۵ | `open_complaints` | شکایات باز | شکایاتی که هنوز بسته نشده‌اند. |
| ۵۶ | `audit_log` | گزارش تغییرات (Audit) | تغییرات ثبت‌شده توسط تریگرهای ممیزی؛ ستون‌های تغییرکرده با مقایسه JSONB. |
| ۵۷ | `complaint_statistics` | آمار شکایات | تعداد و میانگین زمان پاسخ به تفکیک کانال و اولویت. |
| ۵۸ | `complaint_details` | جزئیات شکایات | شکایت با مشتری، مرسوله، سن و زمان پاسخ. |

### فهرست رویه‌ها و توابع api (به تفکیک گروه)

ستون «نوع»: `P` یعنی `PROCEDURE` (با `CALL` اجرا می‌شود و نتیجه را در پارامترهای `INOUT` برمی‌گرداند) و `F` یعنی `FUNCTION` (با `SELECT` اجرا می‌شود). «ت» یعنی تراکنش چندمرحله‌ای (نوشتن در بیش از یک جدول).

**کارکنان** (۱۳)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۱ | `update_salary` | P | تغییر حقوق | حقوق کارمند را تغییر می‌دهد. |
| ۲ | `assign_manager` | P | انتصاب مدیر اداره | مدیر یک اداره را تعیین می‌کند (مدیر باید کارمند همان اداره باشد). |
| ۳ | `remove_manager` | P | برکناری مدیر اداره | اداره را بدون مدیر می‌کند. |
| ۴ | `set_supervisor` | P | تعیین سرپرست | سرپرست کارمند را تعیین می‌کند؛ چرخه سرپرستی پذیرفته نمی‌شود. |
| ۵ | `change_shift` | P | تغییر شیفت متصدی | شیفت کاری متصدی باجه را تغییر می‌دهد. |
| ۶ | `hire_employee` | P · ت | استخدام کارمند (با نقش) | کارمند، تلفن و جدول نقش (مدیر، متصدی، نامه‌رسان) در یک تراکنش ثبت می‌شود. |
| ۷ | `transfer_employee` | P · ت | انتقال کارمند به اداره دیگر | مدیریت و سرپرستی‌ها واگذار و کارمند منتقل می‌شود (تراکنشی). |
| ۸ | `office_employees` | F | کارکنان یک اداره | فهرست کارکنان یک اداره. |
| ۹ | `employee_hierarchy` | F | درخت سرپرستی | ساختار سرپرستی کارکنان با CTE بازگشتی. |
| ۱۰ | `employee_performance` | F | عملکرد کارکنان | قراردادهای متصدیان و تحویل‌های نامه‌رسان‌ها با رتبه در نقش. |
| ۱۱ | `mailman_workload` | F | بار کاری نامه‌رسان‌ها | تحویل‌های اخیر در مقایسه با میانگین تیم. |
| ۱۲ | `salary_statistics` | F | آمار حقوق (ROLLUP) | میانگین، کمینه، بیشینه و انحراف معیار حقوق هر اداره و سمت. |
| ۱۳ | `supervisor_span_of_control` | F | دامنه نظارت سرپرستان | زیردستان مستقیم و غیرمستقیم هر سرپرست (تابع بازگشتی با CYCLE و LATERAL). |

**ناوگان** (۶)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۱۴ | `assign_vehicle` | P | تحویل خودرو به نامه‌رسان | خودرو و کیلومتر شروع را برای نامه‌رسان ثبت می‌کند. |
| ۱۵ | `update_mileage` | P | ثبت کارکرد خودرو | کیلومتر خودرو را به‌روز می‌کند (کمتر از قبل پذیرفته نمی‌شود). |
| ۱۶ | `set_vehicle_status` | P | تغییر وضعیت خودرو | خودرو را فعال، در تعمیر یا از رده خارج می‌کند. |
| ۱۷ | `register_vehicle` | F | ثبت خودرو | خودروی دارای مدل تعریف‌شده و بیمه معتبر ثبت می‌شود. |
| ۱۸ | `expiring_insurance` | F | بیمه‌های رو به اتمام | خودروهایی که بیمه‌شان تا ۳۰ روز آینده تمام می‌شود. |
| ۱۹ | `fleet_status_report` | F | هشدارهای ناوگان | بیمه، گواهینامه و نیاز به سرویس. |

**صندوق و قرارداد** (۲۰)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۲۰ | `change_tariff` | P | تغییر تعرفه صندوق | تعرفه یک صندوق را از امروز تغییر می‌دهد. |
| ۲۱ | `set_box_maintenance` | P | خرابی / تعمیر صندوق | صندوق بدون قرارداد را «خراب» یا دوباره «آزاد» می‌کند. |
| ۲۲ | `cancel_rental` | P | لغو قرارداد | قرارداد فعال را لغو می‌کند و صندوق آزاد می‌شود. |
| ۲۳ | `extend_rental` | P | تمدید قرارداد | تاریخ پایان و مبلغ قرارداد فعال را افزایش می‌دهد. |
| ۲۴ | `issue_key` | P | تحویل کلید به مشتری | کلیدی که نزد اداره است را به مشتری تحویل می‌دهد. |
| ۲۵ | `return_key` | P | بازگشت کلید | کلید تحویل‌شده را به اداره بازمی‌گرداند. |
| ۲۶ | `expire_rentals` | P | پایان قراردادهای سررسیدشده | همه قراردادهای فعالی که تاریخشان گذشته را «پایان‌یافته» می‌کند. |
| ۲۷ | `create_rental` | P | اجاره صندوق پستی | قرارداد جدید ثبت می‌کند؛ اگر مبلغ خالی بماند از روی تعرفه صندوق محاسبه می‌شود. وضعیت صندوق خودکار «اجاره‌شده» می‌شود. |
| ۲۸ | `add_po_boxes` | F | نصب گروهی صندوق | شبکه‌ای از صندوق‌ها با بررسی ظرفیت اداره نصب می‌شود. |
| ۲۹ | `create_tariff` | F | تعرفه جدید | تعرفه جاری همان اندازه بسته و تعرفه جدید ثبت می‌شود (تراکنشی). |
| ۳۰ | `delete_unused_tariff` | P | حذف تعرفه بلااستفاده | تعرفه‌ای که به صندوقی اختصاص ندارد حذف می‌شود. |
| ۳۱ | `report_lost_key` | F | گزارش مفقودی کلید | کلید مفقود ثبت و کلید یدک یا جدید به مشتری داده می‌شود. |
| ۳۲ | `available_boxes` | F | صندوق‌های آزاد یک اداره | فهرست صندوق‌های قابل اجاره همراه با اندازه و هزینه. |
| ۳۳ | `active_rentals` | F | قراردادهای فعال | قراردادهای فعال همه مشتریان یا یک مشتری. |
| ۳۴ | `overdue_rentals` | F | قراردادهای سررسیدگذشته | قراردادهای فعالی که تاریخ پایانشان گذشته است. |
| ۳۵ | `search_rentals` | F | جستجوی قراردادها | با فیلتر مشتری، اداره، وضعیت، سررسید و بدهی. |
| ۳۶ | `rental_renewal_candidates` | F | قراردادهای قابل تمدید | قراردادهای نزدیک سررسید با پیشنهاد تسویه یا تمدید. |
| ۳۷ | `key_inventory` | F | موجودی کلیدها | وضعیت کلیدها در هر اداره و فهرست کلیدهای مفقود. |
| ۳۸ | `office_capacity_report` | F | ظرفیت ادارات | اشغال صندوق‌ها با پیشنهاد نصب یا تعمیر. |
| ۳۹ | `tariff_comparison` | F | مقایسه تعرفه‌ها | هزینه مؤثر، تعداد صندوق، قرارداد فعال و درآمد هر تعرفه. |

**پرداخت** (۷)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۴۰ | `set_payment_status` | P | تغییر وضعیت پرداخت | وضعیت یک پرداخت را (موفق، ناموفق، در انتظار) تغییر می‌دهد. |
| ۴۱ | `register_payment` | P | ثبت پرداخت | پرداخت قرارداد را ثبت می‌کند. کد پیگیری و شماره قسط خودکار ساخته می‌شود؛ پرداخت بیش از مانده پذیرفته نمی‌شود. |
| ۴۲ | `rental_balance` | F | مانده قرارداد | مبلغ قرارداد، پرداخت‌شده و مانده. |
| ۴۳ | `payment_installment_plan` | F | برنامه اقساط | تقسیم مبلغ قرارداد به اقساط با وضعیت هر قسط (تابع جدولی PL/pgSQL با RETURN NEXT). |
| ۴۴ | `unpaid_rentals` | F | قراردادهای دارای بدهی | مانده‌ها با فوریت و جمع کل مطالبات. |
| ۴۵ | `payment_statistics` | F | آمار پرداخت‌ها (GROUPING SETS) | تعداد و مبلغ به تفکیک روش و وضعیت با جمع جزء و کل. |
| ۴۶ | `financial_summary` | F | خلاصه مالی سال | وصولی ماه‌به‌ماه، قراردادهای جدید و نسبت وصول (جدول موقت). |

**مرسولات و رهگیری** (۱۴)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۴۷ | `dispatch_parcel` | P | ارسال مرسوله | مرسوله ثبت‌شده را «در حال ارسال» می‌کند. |
| ۴۸ | `deliver_parcel` | P | تحویل مرسوله | مرسوله در حال ارسال را با نامه‌رسان و صندوق مقصد تحویل‌شده ثبت می‌کند. |
| ۴۹ | `return_parcel` | P | برگشت مرسوله | مرسوله در حال ارسال را «برگشتی» می‌کند. |
| ۵۰ | `add_tracking_event` | P | ثبت رویداد رهگیری | یک رویداد دستی (مثلاً رسیدن به مرکز مبادلات) ثبت می‌کند. |
| ۵۱ | `register_parcel` | P · ت | ثبت مرسوله | نامه یا بسته را در یک تراکنش ثبت می‌کند و کد رهگیری می‌سازد. اولین رویداد رهگیری خودکار ثبت می‌شود. |
| ۵۲ | `delete_parcel` | P | حذف مرسوله ارسال‌نشده | فقط مرسوله «ثبت‌شده» بدون شکایت (تریگر INSTEAD OF). |
| ۵۳ | `parcel_details` | F | جزئیات مرسوله | اطلاعات کامل مرسوله و نام فرستنده. |
| ۵۴ | `latest_tracking` | F | آخرین وضعیت مرسوله | آخرین رویداد رهگیری یک مرسوله. |
| ۵۵ | `track_parcel` | F | تاریخچه رهگیری | همه رویدادهای یک مرسوله به ترتیب. |
| ۵۶ | `search_parcels` | F | جستجوی پیشرفته مرسوله | جستجو با فیلترهای اختیاری (کد، نام، وضعیت، بازه تاریخ). |
| ۵۷ | `validate_parcel_transition` | F | بررسی مجاز بودن تغییر وضعیت | پیش از تغییر، مجاز بودن انتقال وضعیت با دلیل آن را نشان می‌دهد. |
| ۵۸ | `get_parcel_next_actions` | F | اقدام‌های بعدی مرسوله | وضعیت‌های مجاز بعدی و رویه مربوط به هر کدام. |
| ۵۹ | `track_parcel_full` | F | رهگیری کامل | خلاصه مرسوله و خط زمانی رویدادها. |
| ۶۰ | `delayed_parcels` | F | مرسوله‌های دارای تأخیر | مرسوله‌هایی که از مهلت سرویس خود گذشته‌اند. |

**شکایات** (۷)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۶۱ | `review_complaint` | P | شروع بررسی شکایت | شکایت باز را «در حال بررسی» می‌کند. |
| ۶۲ | `close_complaint` | P | پاسخ و بستن شکایت | پاسخ را ثبت و شکایت را می‌بندد. |
| ۶۳ | `register_complaint` | P | ثبت شکایت | اولویت خالی برای مرسوله فوری یا ویژه خودکار «مهم» می‌شود. |
| ۶۴ | `escalate_complaints` | F | افزایش اولویت شکایات معطل | شکایات باز قدیمی یک سطح فوری‌تر می‌شوند؛ اولویت قبلی و جدید با UPDATE … RETURNING برمی‌گردد. |
| ۶۵ | `open_complaints` | F | شکایات باز | شکایاتی که هنوز بسته نشده‌اند. |
| ۶۶ | `search_complaints` | F | جستجوی متنی شکایات | جستجوی تمام‌متن (Full-text) در موضوع و متن شکایات با نمایه GIN؛ بهترین نتیجه‌ها اول. |
| ۶۷ | `complaint_statistics` | F | آمار شکایات | آمار کانال و اولویت و فهرست شکایات باز به ترتیب سن. |

**مشتریان** (۱۱)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۶۸ | `create_individual_customer` | P · ت | ثبت مشتری حقیقی | مشتری و اطلاعات هویتی او را در یک تراکنش ثبت می‌کند (همه یا هیچ). |
| ۶۹ | `create_organization_customer` | P · ت | ثبت مشتری حقوقی | شرکت یا سازمان را همراه با اطلاعات ثبتی در یک تراکنش ثبت می‌کند. |
| ۷۰ | `add_customer_phone` | F | افزودن تلفن مشتری | شماره جدید (با قاعده rule_PhoneNumber) برای مشتری ثبت می‌شود. |
| ۷۱ | `delete_customer` | P | حذف مشتری بدون سابقه | فقط مشتری بدون قرارداد، مرسوله و شکایت حذف می‌شود (با تلفن‌ها و زیرنوع). |
| ۷۲ | `remove_customer_phone` | F | حذف تلفن مشتری | مشتری دارای قرارداد فعال باید حداقل یک تلفن داشته باشد. |
| ۷۳ | `update_customer_contact` | F | ویرایش ایمیل و کد پستی | ایمیل با قاعده rule_Email بررسی می‌شود. |
| ۷۴ | `customer_details` | F | جزئیات مشتری | اطلاعات کامل مشتری همراه با کد ملی یا شناسه شرکت. |
| ۷۵ | `customer_rentals` | F | قراردادهای مشتری | همه قراردادهای یک مشتری با مبلغ پرداخت‌شده و مانده (تابع جدولی SQL). |
| ۷۶ | `search_customers` | F | جستجوی مشتری (صفحه‌بندی) | جستجو با نام، نوع، تلفن یا کد ملی و صفحه‌بندی OFFSET/FETCH. |
| ۷۷ | `customer_balance_statement` | F | صورت‌حساب مشتری | پرداخت‌ها با مانده پس از هر پرداخت (SUM OVER). |
| ۷۸ | `customer_activity_report` | F | پرونده کامل مشتری | فعالیت، قراردادها، مرسولات و شکایات یک مشتری (چهار جدول نتیجه). |

**نگهداری پایگاه داده** (۶)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۷۹ | `purge_audit_log` | P | پاک‌سازی گزارش تغییرات قدیمی | سطرهای قدیمی‌تر از N روز (حداقل ۹۰ روز نگه داشته می‌شود). |
| ۸۰ | `recalculate_box_statuses` | F | اصلاح وضعیت صندوق‌ها | وضعیت صندوق‌ها را با قراردادهای فعال هماهنگ می‌کند. |
| ۸۱ | `refresh_report_cache` | F | به‌روزرسانی گزارش ذخیره‌شده درآمد | نمای مادی درآمد ماهانه ادارات را دوباره محاسبه می‌کند (REFRESH MATERIALIZED VIEW). |
| ۸۲ | `audit_trail` | F | تاریخچه تغییرات یک رکورد | تغییرات ثبت‌شده یک رکورد؛ وضعیت قبلی و جدید با عملگر ->> از JSONB استخراج می‌شود. |
| ۸۳ | `data_quality_check` | F | بررسی کیفیت داده | ناسازگاری‌ها (زیرنوع، رهگیری، کلید، قرارداد، بیمه). |
| ۸۴ | `database_object_inventory` | F | فهرست اشیای پایگاه داده | شمارش جدول، نما، رویه، تابع، تریگر، نوع و قاعده از کاتالوگ سیستم. |

**فرایندهای تراکنشی** (۷)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۸۵ | `open_box_rental` | P · ت | افتتاح اجاره صندوق (قرارداد + کلید + پرداخت) | قرارداد، تحویل کلید و پرداخت اول در یک تراکنش؛ اگر هر مرحله خطا دهد همه برمی‌گردد. |
| ۸۶ | `renew_rental` | P · ت | تمدید قرارداد با قرارداد جدید | قرارداد تسویه‌شده پایان می‌یابد و قرارداد جدید با تعرفه روز ثبت می‌شود؛ کلیدها نزد مشتری می‌مانند. |
| ۸۷ | `move_rental_to_box` | P · ت | انتقال مشتری به صندوق دیگر | قرارداد فعلی لغو، قرارداد جدید روی صندوق دیگر ثبت و پرداخت‌ها منتقل می‌شود. |
| ۸۸ | `cancel_rental_with_settlement` | P · ت | لغو قرارداد با تسویه | مبلغ بازپرداخت محاسبه، پرداخت‌های معلق ناموفق و کلیدها به اداره بازگردانده می‌شوند. |
| ۸۹ | `process_delivery` | F · ت | تحویل مرسوله با بررسی قواعد | قواعد تحویل با پیام روشن بررسی و تحویل همراه با یادداشت رهگیری ثبت می‌شود. |
| ۹۰ | `daily_closing` | F · ت | بستن روزانه (SAVEPOINT) | پایان قراردادهای سررسیده، برگشت مرسوله‌های معطل، فوری‌کردن شکایات قدیمی و به‌روزرسانی گزارش ذخیره‌شده؛ هر مرحله در بلوک BEGIN…EXCEPTION (نقطه ذخیره) جدا اجرا می‌شود. |
| ۹۱ | `bulk_dispatch_parcels` | F | ارسال گروهی مرسولات | فهرست کدها (با ویرگول) به آرایه تبدیل و بررسی می‌شود؛ مرسوله‌های مجاز با یک UPDATE ارسال می‌شوند و برای هر کد نتیجه برمی‌گردد. |

**گزارش‌ها** (۱۶)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۹۲ | `office_stats` | F | آمار ادارات | تعداد صندوق و کارکنان هر اداره. |
| ۹۳ | `region_stats` | F | آمار مناطق | تعداد ادارات هر منطقه. |
| ۹۴ | `office_revenue` | F | درآمد یک اداره | مجموع پرداخت‌های موفق یک اداره. |
| ۹۵ | `revenue_report` | F | گزارش درآمد با جمع جزء (ROLLUP) | درآمد هر اداره در هر ماه، جمع هر اداره و جمع کل. |
| ۹۶ | `office_revenue_by_date_range` | F | درآمد ادارات در بازه | درآمد، سهم و رتبه هر اداره در بازه دلخواه. |
| ۹۷ | `average_delivery_time` | F | میانگین زمان تحویل | به تفکیک سرویس، نامه‌رسان، اداره یا اولویت. |
| ۹۸ | `parcel_volume_report` | F | حجم مرسولات | تعداد، تحویل، برگشت، وزن و هزینه در هر روز، ماه یا سال. |
| ۹۹ | `frequent_customers` | F | مشتریان پرتکرار | مشتریان با بیشترین مرسوله (DENSE_RANK). |
| ۱۰۰ | `parcel_status_distribution` | F | توزیع وضعیت مرسولات | تعداد و سهم هر وضعیت. |
| ۱۰۱ | `delivery_success_rate` | F | نرخ موفقیت تحویل (ROLLUP) | نسبت تحویل به برگشت هر سرویس و کل. |
| ۱۰۲ | `dashboard_stats` | F | شاخص‌های داشبورد | شاخص‌های کلیدی مدیریتی در یک ردیف. |
| ۱۰۳ | `office_daily_report` | F | گزارش روزانه اداره | قرارداد، وصولی، تحویل و کلیدهای یک روز. |
| ۱۰۴ | `region_performance` | F | عملکرد استان و منطقه (ROLLUP) | ادارات، درآمد و تحویل با جمع استان و کل کشور. |
| ۱۰۵ | `monthly_revenue_pivot` | F | درآمد ماهانه ادارات (Pivot پویا) | ستون هر ماه در زمان اجرا با format(%I) ساخته و با OPEN … FOR EXECUTE اجرا می‌شود. |
| ۱۰۶ | `parcel_weight_distribution` | F | توزیع وزن مرسولات | تعداد مرسوله در هر بازه وزنی. |
| ۱۰۷ | `top_routes` | F | مسیرهای پرتردد | شهرهای مبدأ و مقصد با بیشترین مرسوله. |

**محاسبات** (۲)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۱۰۸ | `calculate_parcel_cost` | F | محاسبه هزینه پستی | هزینه و مهلت تحویل بر اساس وزن، سرویس، اولویت و ارزش (تابع اسکالر). |
| ۱۰۹ | `parcel_cost_breakdown` | F | ریز هزینه مرسوله | هزینه پایه، اضافه وزن، فوری و بیمه یک مرسوله. |

**تحلیل‌ها** (۵)

| ردیف | نام | نوع | عنوان | توضیح |
|---|---|---|---|---|
| ۱۱۰ | `rank_offices` | F | رتبه‌بندی ترکیبی ادارات | امتیاز وزنی درآمد، اشغال و تحویل. |
| ۱۱۱ | `compare_offices` | F | مقایسه دو اداره | شاخص‌های دو اداره کنار هم. |
| ۱۱۲ | `parcel_trend` | F | روند مرسولات | رشد ماهانه و میانگین متحرک سه‌ماهه. |
| ۱۱۳ | `customer_segmentation` | F | بخش‌بندی مشتریان (RFM) | امتیاز تازگی، تکرار و مالی با NTILE. |
| ۱۱۴ | `parcel_sla_compliance` | F | رعایت مهلت تحویل | درصد تحویل به‌موقع هر سرویس و اولویت. |

## ۷. کدهای قواعد کسب‌وکار (۱۱۸ کد)

هر قاعده کسب‌وکار کد یکتایی دارد که به‌عنوان SQLSTATE برمی‌گردد (کلاس `BR`، مثلاً `BR402`). رابط وب پیام‌های این کلاس را همان‌طور که هست نشان می‌دهد و آزمون‌ها همین کد را بررسی می‌کنند. `%s` در پیام جای مقداری است که هنگام خطا پر می‌شود.

- **BR001 تا BR099:** ویرایش‌های ساده شِمای `api`
- **BR101 تا BR199 و BR401 تا BR499:** تریگرهای شِمای `rules`
- **BR501 به بعد:** ثبت، حذف و تراکنش‌های چندمرحله‌ای شِمای `api`

| کد | پیام | محل |
|---|---|---|
| `BR001` | کارمند یافت نشد. | `api.update_salary`، `api.set_supervisor` |
| `BR002` | این کارمند در جدول مدیران ثبت نشده است؛ ابتدا او را به‌عنوان مدیر ثبت کنید. | `api.assign_manager` |
| `BR003` | اداره یافت نشد. | `api.assign_manager`، `api.remove_manager` |
| `BR004` | متصدی باجه‌ای با این شماره کارمندی یافت نشد. | `api.change_shift` |
| `BR005` | نامه‌رسانی با این شماره کارمندی یافت نشد. | `api.assign_vehicle` |
| `BR006` | خودرو یافت نشد. | `api.update_mileage`، `api.set_vehicle_status` |
| `BR007` | صندوقی با این شماره در این اداره وجود ندارد. | `api.change_tariff`، `api.set_box_maintenance` |
| `BR008` | وضعیت جدید فقط «آزاد» یا «خراب» می‌تواند باشد؛ «اجاره‌شده» با ثبت قرارداد تعیین می‌شود. | `api.set_box_maintenance` |
| `BR009` | این صندوق قرارداد فعال دارد؛ ابتدا مشتری را به صندوق دیگری منتقل کنید. | `api.set_box_maintenance` |
| `BR010` | قرارداد فعالی با این شماره یافت نشد. | `api.cancel_rental`، `api.extend_rental` |
| `BR011` | تاریخ پایان جدید باید بعد از تاریخ پایان فعلی (%s) باشد. | `api.extend_rental` |
| `BR012` | پرداختی با این کد پیگیری یافت نشد. | `api.set_payment_status` |
| `BR013` | مرسوله‌ای با این کد رهگیری یافت نشد. | `api._parcel_status` |
| `BR014` | مرسوله در وضعیت «%s» است و قابل ارسال نیست. | `api.dispatch_parcel` |
| `BR015` | مرسوله در وضعیت «%s» است و قابل تحویل نیست. | `api.deliver_parcel` |
| `BR016` | فقط مرسوله در حال ارسال برگشت می‌خورد؛ این مرسوله «%s» است. | `api.return_parcel` |
| `BR017` | شکایت بازی با این شماره یافت نشد. | `api.review_complaint` |
| `BR018` | شکایت بازی با این شماره یافت نشد (شاید قبلاً بسته شده است). | `api.close_complaint` |
| `BR019` | کلیدی با این مشخصات نزد اداره نیست. | `api.issue_key` |
| `BR020` | کلیدی با این مشخصات نزد مشتری نیست. | `api.return_key` |
| `BR101` | متصدی ثبت‌کننده قرارداد باید کارمند همان اداره‌ای باشد که صندوق در آن است. | `rules.rental_validate` |
| `BR102` | صندوق خراب قابل اجاره نیست. | `rules.rental_validate` |
| `BR104` | مبلغ قرارداد (%s ریال) نمی‌تواند کمتر از مبلغ پرداخت‌شده (%s ریال) باشد. | `rules.rental_validate` |
| `BR105` | این صندوق قرارداد فعال دارد؛ وضعیت آن باید «اجاره‌شده» بماند. | `rules.po_box_validate` |
| `BR106` | ظرفیت صندوق این اداره (%s) تکمیل است. | `rules.po_box_validate` |
| `BR107` | مدیر اداره باید کارمند همان اداره باشد. | `rules.post_office_validate` |
| `BR108` | ظرفیت اداره نمی‌تواند کمتر از تعداد صندوق‌های نصب‌شده باشد. | `rules.post_office_validate` |
| `BR109` | جمع پرداخت‌های موفق (%s ریال) از مبلغ قرارداد (%s ریال) بیشتر می‌شود. | `rules.payment_total` |
| `BR113` | این کارمند مدیر اداره دیگری است؛ ابتدا مدیریت آن اداره را واگذار کنید. | `rules.employee_validate` |
| `BR114` | چرخه سرپرستی مجاز نیست (کارمند نمی‌تواند زیردست زیردستان خود باشد). | `rules.employee_validate` |
| `BR115` | اطلاعات تحویل ناقص است (زمان تحویل، نتیجه «موفق» و نام تحویل‌گیرنده الزامی است). | `rules.parcel_rules` |
| `BR116` | برای بستن شکایت، متن پاسخ و تاریخ پاسخ الزامی است. | `rules.complaint_rules` |
| `BR120` | این مرسوله قبلاً به‌عنوان «بسته» ثبت شده است؛ یک مرسوله نمی‌تواند هم نامه و هم بسته باشد. | `rules.letter_disjoint` |
| `BR121` | این مرسوله قبلاً به‌عنوان «نامه» ثبت شده است؛ یک مرسوله نمی‌تواند هم نامه و هم بسته باشد. | `rules.package_disjoint` |
| `BR122` | وزن نامه نمی‌تواند بیشتر از ۲ کیلوگرم باشد؛ آن را به‌عنوان «بسته» ثبت کنید. | `rules.letter_disjoint` |
| `BR130` | متن وضعیت رویداد الزامی است. | `api.add_tracking_event` |
| `BR131` | مرسوله‌ای با این کد رهگیری یافت نشد. | `api.add_tracking_event` |
| `BR140` | نوع مرسوله باید «نامه» یا «بسته» باشد. | `api.register_parcel` |
| `BR141` | برای بسته، طول، عرض و ارتفاع الزامی است. | `api.register_parcel` |
| `BR150` | صندوقی با این شماره در این اداره وجود ندارد. | `api.create_rental` |
| `BR151` | این صندوق خراب است و قابل اجاره نیست. | `api.create_rental` |
| `BR152` | این صندوق در حال حاضر قرارداد فعال دارد. | `api.create_rental` |
| `BR153` | تاریخ پایان باید بعد از تاریخ شروع باشد. | `api.create_rental` |
| `BR160` | قراردادی با این شماره یافت نشد. | `api.register_payment` |
| `BR161` | برای قرارداد لغوشده نمی‌توان پرداخت ثبت کرد. | `api.register_payment` |
| `BR162` | مبلغ پرداخت بیشتر از مانده قرارداد است. مانده فعلی: %s ریال | `api.register_payment` |
| `BR401` | مرسوله %s: مرسوله جدید باید با وضعیت «ثبت‌شده» ثبت شود. | `rules.parcel_status_flow` |
| `BR402` | مرسوله %s: تغییر وضعیت از «%s» به «%s» مجاز نیست. | `rules.parcel_status_flow` |
| `BR403` | مرسوله %s تحویل شده است؛ اطلاعات تحویل آن قابل تغییر نیست. | `rules.parcel_status_flow` |
| `BR404` | تاریخ ارسال نمی‌تواند در آینده باشد. | `rules.parcel_rules` |
| `BR405` | زمان تحویل باید بعد از زمان ثبت و قبل از اکنون باشد. | `rules.parcel_rules` |
| `BR406` | مرسوله سنگین‌تر از ۳۰ کیلوگرم فقط با سرویس «ویژه» پذیرفته می‌شود. | `rules.parcel_rules` |
| `BR407` | وزن نامه نمی‌تواند بیشتر از ۲ کیلوگرم باشد. | `rules.parcel_rules` |
| `BR408` | صندوق مقصد قرارداد اجاره فعال ندارد؛ مرسوله را نمی‌توان در آن تحویل داد. | `rules.parcel_rules` |
| `BR409` | نامه‌رسان باید کارمند همان اداره‌ای باشد که مرسوله در آن تحویل می‌شود. | `rules.parcel_rules` |
| `BR410` | فقط مرسوله‌ای که هنوز ارسال نشده (ثبت‌شده) قابل حذف است. | `rules.parcel_before_delete` |
| `BR411` | برای این مرسوله شکایت ثبت شده است و قابل حذف نیست. | `rules.parcel_before_delete` |
| `BR412` | رویدادهای رهگیری قابل ویرایش نیستند؛ برای اصلاح، رویداد جدید ثبت کنید. | `rules.tracking_append_only` |
| `BR413` | رویدادهای رهگیری قابل حذف نیستند (مگر همراه با حذف مرسوله). | `rules.tracking_append_only` |
| `BR420` | برای قرارداد لغوشده نمی‌توان پرداخت ثبت کرد. | `rules.payment_rules` |
| `BR421` | مبلغ، قرارداد و روش یک پرداخت موفق قابل تغییر نیست. | `rules.payment_rules` |
| `BR422` | پرداخت موفق قابل حذف نیست؛ در صورت برگشت وجه، وضعیت آن را «ناموفق» کنید. | `rules.payment_before_delete` |
| `BR430` | کارکرد خودرو نمی‌تواند کمتر از مقدار قبلی (%s کیلومتر) شود. | `rules.vehicle_mileage` |
| `BR431` | فقط خودروی «فعال» را می‌توان به نامه‌رسان تحویل داد. | `rules.mailman_vehicle` |
| `BR433` | کیلومتر شروع نمی‌تواند بیشتر از کارکرد فعلی خودرو (%s) باشد. | `rules.mailman_vehicle` |
| `BR440` | کلید فقط برای صندوقی که قرارداد فعال دارد به مشتری تحویل می‌شود. | `rules.box_key_rules` |
| `BR441` | برای کلید تحویل‌شده به مشتری، تاریخ تحویل الزامی است. | `rules.box_key_rules` |
| `BR442` | برای هر صندوق حداکثر ۳ کلید مجاز است. | `rules.box_key_rules` |
| `BR450` | شکایت بسته‌شده قابل تغییر نیست. | `rules.complaint_rules` |
| `BR451` | شکایت در حال بررسی را نمی‌توان دوباره «باز» کرد. | `rules.complaint_rules` |
| `BR500` | مشتری یافت نشد. | `api.add_customer_phone` |
| `BR501` | این شماره قبلاً برای مشتری ثبت شده است. | `api.add_customer_phone` |
| `BR503` | برای متصدی، شماره باجه الزامی است. | `api.hire_employee` |
| `BR504` | برای نامه‌رسان، شماره گواهینامه الزامی است. | `api.hire_employee` |
| `BR505` | تعداد ردیف و ستون باید بین ۱ و ۲۰ باشد. | `api.add_po_boxes` |
| `BR506` | اداره یافت نشد. | `api.add_po_boxes` |
| `BR507` | ظرفیت کافی نیست: %s صندوق لازم است و %s جای خالی وجود دارد. | `api.add_po_boxes` |
| `BR508` | مدل خودرو تعریف نشده است؛ ابتدا آن را در «مدل‌های خودرو» ثبت کنید. | `api.register_vehicle` |
| `BR509` | خودروی بدون بیمه معتبر قابل ثبت نیست. | `api.register_vehicle` |
| `BR510` | مشتری یافت نشد. | `api.delete_customer` |
| `BR511` | این مشتری سابقه دارد و حذف نمی‌شود (قرارداد: %s، مرسوله: %s، شکایت: %s). | `api.delete_customer` |
| `BR512` | مرسوله یافت نشد. | `api.delete_parcel` |
| `BR513` | مشتری با قرارداد فعال باید حداقل یک شماره تماس داشته باشد. | `api.remove_customer_phone` |
| `BR514` | این شماره برای مشتری ثبت نشده است. | `api.remove_customer_phone` |
| `BR515` | این تعرفه به صندوق‌ها اختصاص دارد و قابل حذف نیست. | `api.delete_unused_tariff` |
| `BR516` | تعرفه یافت نشد. | `api.delete_unused_tariff` |
| `BR517` | برای حفظ سابقه، حداقل ۹۰ روز اخیر نگه داشته می‌شود. | `api.purge_audit_log` |
| `BR520` | مشتری یافت نشد. | `api.update_customer_contact` |
| `BR521` | کلیدی با این مشخصات نزد مشتری نیست. | `api.report_lost_key` |
| `BR522` | کلید یدک موجود نیست؛ شماره سریال کلید جدید را وارد کنید. | `api.report_lost_key` |
| `BR523` | کارمند یافت نشد. | `api.transfer_employee` |
| `BR524` | اداره مقصد یافت نشد. | `api.transfer_employee` |
| `BR525` | سرپرست جدید باید کارمند اداره مقصد باشد. | `api.transfer_employee` |
| `BR526` | این متصدی قراردادهای فعال ثبت کرده است؛ انتقال او قواعد قرارداد را نقض می‌کند. | `api.transfer_employee` |
| `BR530` | مدت قرارداد باید بین ۱ تا ۶۰ ماه باشد. | `api.open_box_rental`، `api.renew_rental` |
| `BR531` | صندوق یافت نشد. | `api.open_box_rental` |
| `BR532` | قرارداد یافت نشد. | `api.renew_rental` |
| `BR533` | فقط قرارداد فعال قابل تمدید است. | `api.renew_rental` |
| `BR534` | ابتدا مانده قرارداد فعلی را تسویه کنید. | `api.renew_rental` |
| `BR535` | قرارداد فعالی با این شماره یافت نشد. | `api.move_rental_to_box` |
| `BR536` | صندوق جدید با صندوق فعلی یکی است. | `api.move_rental_to_box` |
| `BR537` | قرارداد فعالی با این شماره یافت نشد. | `api.cancel_rental_with_settlement` |
| `BR538` | این صندوق آزاد نیست (اجاره‌شده یا خراب). | `api.open_box_rental` |
| `BR541` | مرسوله در وضعیت «%s» است و قابل تحویل نیست. | `api.process_delivery` |
| `BR542` | نامه‌رسان یافت نشد. | `api.process_delivery` |
| `BR543` | این صندوق در اداره نامه‌رسان قرارداد فعال ندارد. | `api.process_delivery` |
| `BR545` | هیچ کد رهگیری وارد نشده است. | `api.bulk_dispatch_parcels` |
| `BR550` | وزن باید بیشتر از صفر باشد. | `api.calculate_parcel_cost` |
| `BR552` | مرسوله یافت نشد. | `api.parcel_cost_breakdown` |
| `BR553` | قرارداد یافت نشد. | `api.payment_installment_plan` |
| `BR554` | مرسوله یافت نشد. | `api.get_parcel_next_actions` |
| `BR555` | تعداد اقساط باید بین ۱ تا ۲۴ باشد. | `api.payment_installment_plan` |
| `BR560` | مرسوله‌ای با این کد رهگیری یافت نشد. | `api.track_parcel_full` |
| `BR570` | تاریخ پایان باید بعد از تاریخ شروع باشد. | `api.office_revenue_by_date_range` |
| `BR571` | گروه‌بندی باید service، mailman، office یا priority باشد. | `api.average_delivery_time` |
| `BR572` | دوره باید day، month یا year باشد. | `api.parcel_volume_report` |
| `BR573` | مشتری یافت نشد. | `api.customer_activity_report` |
| `BR574` | اداره یافت نشد. | `api.office_daily_report` |
