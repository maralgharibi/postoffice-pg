"""Database access (psycopg 3) and translation of PostgreSQL errors into Persian messages.

One connection per request, in a transaction: the view commits explicitly; anything else is
rolled back when the request ends. Values from forms are passed as Python str, which psycopg
sends with type "unknown", so PostgreSQL converts them to the column / parameter type itself
(enum, date, integer ...) and reports a typed error when the text does not fit.
"""
import os
import re

import psycopg
from psycopg import sql

from .labels import label


class DatabaseError(Exception):
    """An error to show to the user: Persian message, technical detail, SQLSTATE."""

    def __init__(self, message, detail='', code=None, kind='database'):
        super().__init__(message)
        self.message = message
        self.detail = detail
        self.code = code
        self.kind = kind


class Result:
    """Rows of one result set, with a title when it came from a named cursor."""

    def __init__(self, columns, rows, title=None):
        self.columns = columns
        self.rows = rows
        self.title = title

    def dicts(self):
        return [dict(zip(self.columns, r)) for r in self.rows]

    def first(self):
        return dict(zip(self.columns, self.rows[0])) if self.rows else None


def connect():
    url = os.getenv('DATABASE_URL')
    if not url:
        raise DatabaseError('تنظیم DATABASE_URL در فایل .env یافت نشد.', kind='config')
    try:
        return psycopg.connect(url, autocommit=False, application_name='postoffice-web', connect_timeout=5)
    except psycopg.OperationalError as exc:
        raise DatabaseError('اتصال به پایگاه داده برقرار نشد. سرویس PostgreSQL و تنظیمات .env را بررسی کنید.',
                            detail=_first_line(str(exc)), code=getattr(exc, 'sqlstate', None), kind='connection') from None


class Database:
    def __init__(self):
        self.conn = connect()

    # ------------------------------------------------------------ queries
    def query(self, statement, params=None, title=None):
        try:
            with self.conn.cursor() as cur:
                cur.execute(statement, params)
                if cur.description is None:
                    return Result([], [], title)
                return Result([d.name for d in cur.description], cur.fetchall(), title)
        except psycopg.Error as exc:
            raise self.translate(exc) from None

    def scalar(self, statement, params=None):
        result = self.query(statement, params)
        return result.rows[0][0] if result.rows else None

    def execute(self, statement, params=None):
        try:
            with self.conn.cursor() as cur:
                cur.execute(statement, params)
                return cur.rowcount
        except psycopg.Error as exc:
            raise self.translate(exc) from None

    def call_routine(self, routine, values):
        """Runs an api routine with named arguments; returns a list of Result.

        values: {parameter name: str or None}; parameters that are not given take their default.
        A procedure is CALLed (its INOUT results come back as one row); a function returning
        refcursor yields one Result per cursor, read with FETCH ALL before the commit.
        """
        args = sql.SQL(', ').join(sql.SQL('{} => {}').format(sql.Identifier(k), sql.Placeholder()) for k in values)
        name = sql.Identifier('api', routine.name)
        params = list(values.values())
        if routine.kind == 'p':
            result = self.query(sql.SQL('CALL {}({})').format(name, args), params)
            return [result] if result.columns else []
        result = self.query(sql.SQL('SELECT * FROM {}({})').format(name, args), params)
        if not routine.returns_cursors:
            return [result]
        results = []
        for (cursor_name,) in result.rows:
            fetched = self.query(sql.SQL('FETCH ALL FROM {}').format(sql.Identifier(cursor_name)), title=cursor_name)
            self.execute(sql.SQL('CLOSE {}').format(sql.Identifier(cursor_name)))
            results.append(fetched)
        return results

    # ------------------------------------------------------------ transaction
    def commit(self):
        try:
            self.conn.commit()
        except psycopg.Error as exc:   # a deferred constraint trigger fails at COMMIT
            raise self.translate(exc) from None

    def rollback(self):
        try:
            self.conn.rollback()
        except psycopg.Error:
            pass

    def close(self):
        try:
            self.conn.close()
        except psycopg.Error:
            pass

    # ------------------------------------------------------------ errors
    def translate(self, exc):
        """psycopg error -> DatabaseError with a Persian message (rolls the transaction back)."""
        self.rollback()
        state = getattr(exc, 'sqlstate', None) or ''
        diag = getattr(exc, 'diag', None)
        primary = (diag.message_primary if diag else None) or _first_line(str(exc))
        detail = (diag.message_detail if diag else None) or ''
        constraint = diag.constraint_name if diag else None
        column = diag.column_name if diag else None
        technical = '%s %s' % (primary, detail) if detail else primary

        if state.startswith('BR'):   # business rule raised by util.fail(): already Persian
            return DatabaseError(primary, detail=state, code=state, kind='rule')
        if state in ('23514', '23505', '23P01') and constraint:
            comment = self._constraint_comment(constraint)
            if comment:
                return DatabaseError(comment, technical, state, 'constraint')
        if state == '23505':
            m = re.search(r'Key \((.+?)\)=\((.*?)\)', detail)
            what = '، '.join(label(c.strip()) for c in m.group(1).split(',')) if m else 'این مقدار'
            value = m.group(2) if m else ''
            return DatabaseError('مقدار «%s» برای %s تکراری است.' % (value, what), technical, state, 'constraint')
        if state == '23503':
            m = re.search(r'Key \((.+?)\)=\((.*?)\) is (still referenced from|not present in) table "(.+?)"', detail)
            if m and m.group(3).startswith('still'):
                return DatabaseError('این رکورد در «%s» استفاده شده است و حذف یا تغییر کلید آن ممکن نیست.'
                                     % self._table_title(m.group(4)), technical, state, 'constraint')
            if m:
                return DatabaseError('مقدار «%s» برای %s در «%s» وجود ندارد.'
                                     % (m.group(2), '، '.join(label(c.strip()) for c in m.group(1).split(',')),
                                        self._table_title(m.group(4))), technical, state, 'constraint')
            return DatabaseError('ارجاع نامعتبر به رکورد دیگر.', technical, state, 'constraint')
        if state == '23502':
            return DatabaseError('پر کردن «%s» الزامی است.' % label(column or ''), technical, state, 'constraint')
        if state in ('23514', '23P01'):
            return DatabaseError('مقدار واردشده با قواعد پایگاه داده سازگار نیست.', technical, state, 'constraint')
        messages = {
            '22001': 'متن واردشده از طول مجاز بیشتر است.',
            '22003': 'عدد واردشده خارج از محدوده مجاز است.',
            '22007': 'قالب تاریخ یا زمان نادرست است.',
            '22008': 'تاریخ یا زمان واردشده معتبر نیست.',
            '22P02': 'مقدار واردشده با نوع داده سازگار نیست (مثلاً عدد، تاریخ یا گزینه‌ای از فهرست).',
            '22012': 'تقسیم بر صفر.',
            '42883': 'عملیات با این پارامترها در پایگاه داده تعریف نشده است.',
            '42501': 'کاربر برنامه اجازه این کار را ندارد.',
            '42P01': 'جدول یا نمای خواسته‌شده در پایگاه داده نیست؛ اسکریپت‌های sql/ را اجرا کنید.',
            '3F000': 'شِمای پایگاه داده ساخته نشده است؛ tools/deploy.sh را اجرا کنید.',
            '40001': 'تداخل هم‌زمانی با کاربر دیگر؛ دوباره تلاش کنید.',
            '40P01': 'بن‌بست (deadlock) با تراکنش دیگر؛ دوباره تلاش کنید.',
            '55P03': 'رکورد در حال ویرایش توسط کاربر دیگری است؛ کمی بعد دوباره تلاش کنید.',
            '57014': 'اجرای درخواست بیش از حد طول کشید و متوقف شد.',
            '24000': 'خواندن نتیجه چندبخشی ممکن نشد.',
        }
        if state in messages:
            return DatabaseError(messages[state], technical, state)
        if state.startswith('08') or isinstance(exc, psycopg.OperationalError):
            return DatabaseError('ارتباط با پایگاه داده قطع شد.', technical, state, 'connection')
        return DatabaseError('خطای پایگاه داده: ' + primary, technical, state)

    def _constraint_comment(self, constraint):
        try:
            with self.conn.cursor() as cur:
                cur.execute("SELECT obj_description(oid, 'pg_constraint') FROM pg_constraint "
                            "WHERE conname = %s AND obj_description(oid, 'pg_constraint') IS NOT NULL LIMIT 1", (constraint,))
                row = cur.fetchone()
            self.conn.rollback()
            return row[0] if row else None
        except psycopg.Error:
            self.rollback()
            return None

    def _table_title(self, table):
        try:
            with self.conn.cursor() as cur:
                cur.execute("SELECT obj_description(c.oid, 'pg_class') FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                            "WHERE c.relname = %s AND n.nspname IN ('core', 'audit') LIMIT 1", (table,))
                row = cur.fetchone()
            self.conn.rollback()
            return row[0] if row and row[0] else table
        except psycopg.Error:
            self.rollback()
            return table


def _first_line(text):
    return (text or '').strip().splitlines()[0] if text else ''
