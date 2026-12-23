"""Post office / PO box system — web interface on PostgreSQL (Flask).

Every rule lives in the database (constraints, triggers, api routines); this package only
shows data, collects input and reports the database's Persian messages.
"""
import datetime
import decimal
import os
import secrets

from dotenv import load_dotenv
from flask import Flask, abort, g, render_template, request, session

from .db import Database, DatabaseError
from .labels import label
from .meta import Catalog
from . import ui

FA_DIGITS = str.maketrans('0123456789', '۰۱۲۳۴۵۶۷۸۹')
catalog = Catalog()


def get_db():
    if 'db' not in g:
        g.db = Database()
    return g.db


def to_jalali(gy, gm, gd):
    """Gregorian -> Jalali (Persian) calendar date."""
    days_before = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
    gy2 = gy + 1 if gm > 2 else gy
    days = 355666 + 365 * gy + (gy2 + 3) // 4 - (gy2 + 99) // 100 + (gy2 + 399) // 400 + gd + days_before[gm - 1]
    jy = -1595 + 33 * (days // 12053)
    days %= 12053
    jy += 4 * (days // 1461)
    days %= 1461
    if days > 365:
        jy += (days - 1) // 365
        days = (days - 1) % 365
    if days < 186:
        jm, jd = 1 + days // 31, 1 + days % 31
    else:
        jm, jd = 7 + (days - 186) // 30, 1 + (days - 186) % 30
    return jy, jm, jd


def fa(text):
    return str(text).translate(FA_DIGITS)


def fmt(value):
    """Database value -> Persian display text."""
    if value is None:
        return '—'
    if isinstance(value, bool):
        return 'بله' if value else 'خیر'
    if isinstance(value, datetime.datetime):
        return fa('%04d/%02d/%02d %02d:%02d' % (to_jalali(value.year, value.month, value.day) + (value.hour, value.minute)))
    if isinstance(value, datetime.date):
        return fa('%04d/%02d/%02d' % to_jalali(value.year, value.month, value.day))
    if isinstance(value, datetime.time):
        return fa(value.strftime('%H:%M'))
    if isinstance(value, decimal.Decimal):
        if value == value.to_integral_value():
            return fa('{:,}'.format(int(value)))
        return fa('{:,}'.format(value.normalize()))
    if isinstance(value, int):
        return fa('{:,}'.format(value)) if abs(value) >= 10000 else fa(value)
    if isinstance(value, float):
        return fa('{:,.1f}'.format(value))
    if isinstance(value, (dict, list)):
        import json
        return json.dumps(value, ensure_ascii=False)
    return str(value)


def input_value(value, kind):
    """Database value -> value attribute of an <input>."""
    if value is None:
        return ''
    if kind == 'datetime' and isinstance(value, datetime.datetime):
        return value.strftime('%Y-%m-%dT%H:%M')
    if kind == 'time' and isinstance(value, datetime.time):
        return value.strftime('%H:%M')
    if isinstance(value, bool):
        return 'true' if value else 'false'
    if isinstance(value, decimal.Decimal):
        return format(value, 'f')
    return str(value)


def create_app():
    load_dotenv(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), '.env'))
    app = Flask(__name__)
    app.secret_key = os.getenv('SECRET_KEY') or secrets.token_hex(32)
    app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE='Lax',
                      APP_TITLE=os.getenv('APP_TITLE', 'سامانه صندوق پستی'))
    if os.getenv('SESSION_COOKIE_SECURE') == '1':
        app.config['SESSION_COOKIE_SECURE'] = True

    @app.teardown_appcontext
    def close_db(_exc):
        db = g.pop('db', None)
        if db is not None:
            db.rollback()       # whatever was not committed explicitly is discarded
            db.close()

    @app.before_request
    def csrf_protect():
        if 'csrf' not in session:
            session['csrf'] = secrets.token_hex(24)
        if request.method == 'POST' and not secrets.compare_digest(request.form.get('csrf', ''), session['csrf']):
            abort(400, 'توکن امنیتی فرم نامعتبر است؛ صفحه را دوباره بارگذاری کنید.')

    @app.after_request
    def security_headers(resp):
        resp.headers.setdefault('X-Content-Type-Options', 'nosniff')
        resp.headers.setdefault('X-Frame-Options', 'DENY')
        resp.headers.setdefault('Referrer-Policy', 'same-origin')
        resp.headers.setdefault('Content-Security-Policy',
                                "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; "
                                "form-action 'self'; frame-ancestors 'none'; base-uri 'self'")
        return resp

    @app.context_processor
    def template_globals():
        return dict(label=label, tone=ui.TONE, app_title=app.config['APP_TITLE'])

    app.add_template_filter(fmt, 'fmt')
    app.add_template_filter(fa, 'fa')
    app.add_template_filter(input_value, 'input_value')

    @app.errorhandler(DatabaseError)
    def database_error(exc):
        return render_template('error.html', title='خطای پایگاه داده', message=exc.message, detail=exc.detail), 503

    @app.errorhandler(400)
    @app.errorhandler(404)
    @app.errorhandler(405)
    def http_error(exc):
        messages = {404: 'صفحه یا رکورد خواسته‌شده پیدا نشد.', 405: 'این روش درخواست پذیرفته نیست.'}
        message = messages.get(exc.code) or getattr(exc, 'description', '') or 'درخواست نامعتبر است.'
        return render_template('error.html', title='خطا %s' % fa(exc.code), message=message, detail=''), exc.code

    from .views import bp
    app.register_blueprint(bp)
    return app
