"""Unit tests that need no database: formatting, input normalisation, labels, pages without DB.

Run:  .venv/bin/python -m pytest -q   (or: .venv/bin/python -m unittest discover -s tests)
The database itself is tested by sql/10_tests.sql (bash tools/deploy.sh --test).
"""
import datetime
import decimal
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ.setdefault('SECRET_KEY', 'test')
os.environ['DATABASE_URL'] = 'postgresql://nobody:x@127.0.0.1:1/none'   # unreachable on purpose

from postoffice import create_app, fmt, input_value, to_jalali   # noqa: E402
from postoffice.labels import label                               # noqa: E402
from postoffice.views import normalize, plain_number               # noqa: E402


class Formatting(unittest.TestCase):
    def test_jalali(self):
        self.assertEqual(to_jalali(2026, 3, 21), (1405, 1, 1))
        self.assertEqual(to_jalali(2026, 12, 23), (1405, 10, 2))

    def test_fmt(self):
        self.assertEqual(fmt(None), '—')
        self.assertEqual(fmt(True), 'بله')
        self.assertEqual(fmt(decimal.Decimal('1500000')), '۱,۵۰۰,۰۰۰')
        self.assertEqual(fmt(datetime.date(2026, 3, 21)), '۱۴۰۵/۰۱/۰۱')
        self.assertEqual(fmt('IRSAMPLE000001'), 'IRSAMPLE000001')

    def test_input_value(self):
        self.assertEqual(input_value(datetime.datetime(2026, 1, 2, 3, 4), 'datetime'), '2026-01-02T03:04')
        self.assertEqual(input_value(False, 'bool'), 'false')


class Inputs(unittest.TestCase):
    def test_normalize(self):
        self.assertIsNone(normalize('   '))
        self.assertEqual(normalize(' ۱۲۳ '), '123')
        self.assertEqual(normalize('علي'), 'علی')
        self.assertEqual(normalize('2026-01-02T03:04'), '2026-01-02 03:04')
        self.assertEqual(plain_number('1,500,000'), '1500000')

    def test_labels(self):
        self.assertEqual(label('p_customer_id'), 'مشتری')
        self.assertEqual(label('r_contract_no'), 'شماره قرارداد')
        self.assertEqual(label('unknown_name'), 'unknown name')


class Pages(unittest.TestCase):
    def setUp(self):
        self.client = create_app().test_client()

    def test_database_down_gives_persian_error(self):
        resp = self.client.get('/')
        self.assertEqual(resp.status_code, 503)
        self.assertIn('اتصال به پایگاه داده برقرار نشد', resp.get_data(as_text=True))

    def test_security_headers(self):
        resp = self.client.get('/static/app.css')
        self.assertIn("script-src 'self'", resp.headers['Content-Security-Policy'])
        self.assertEqual(resp.headers['X-Frame-Options'], 'DENY')

    def test_post_without_csrf_is_rejected(self):
        self.assertEqual(self.client.post('/database/refresh').status_code, 400)


if __name__ == '__main__':
    unittest.main()
