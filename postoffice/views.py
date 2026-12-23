"""Pages: dashboard, data (browse / add / edit / delete), reports, operations, tracking, database."""
import csv
import io
import math

from flask import Blueprint, Response, abort, flash, redirect, render_template, request, url_for
from psycopg import sql

from . import catalog, fmt, get_db, ui
from .db import DatabaseError
from .labels import label

bp = Blueprint('main', __name__)
PAGE_SIZE = 25
DIGITS = str.maketrans('۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩يك', '01234567890123456789یک')


# ---------------------------------------------------------------- helpers
def db_and_catalog():
    db = get_db()
    catalog.ensure(db)
    return db


def normalize(value):
    """Form text -> value for PostgreSQL: trims, Persian digits -> ASCII, '' -> None."""
    if value is None:
        return None
    value = value.strip().translate(DIGITS)
    if not value:
        return None
    return value.replace('T', ' ') if len(value) == 16 and value[10:11] == 'T' else value


def plain_number(value):
    """'1,500,000' -> '1500000' for numeric inputs."""
    return value.replace(',', '').replace('٬', '') if value else value


def options_for(db, refs):
    """{table: [(value, text)]} for the dropdowns a form needs."""
    out = {}
    for ref in set(r for r in refs if r):
        query = ui.OPTIONS.get(ref)
        if query:
            out[ref] = [(str(v), t) for v, t in db.query(query).rows]
    return out


def safe_next(target, fallback):
    if target and target.startswith('/') and not target.startswith('//') and '\\' not in target:
        return target
    return fallback


def require_table(name):
    table = catalog.data_tables.get(name)
    if not table:
        abort(404)
    return table


def key_from(table, source):
    keys = table.key
    values = [normalize(source.get('k_' + c.name)) for c in keys]
    if not keys or any(v is None for v in values):
        abort(400)
    return keys, values


def key_where(keys):
    return sql.SQL(' AND ').join(sql.SQL('{} = %s').format(sql.Identifier(c.name)) for c in keys)


def row_key(table, row):
    return {('k_' + c.name): row[c.name] for c in table.key}


def browse(db, schema, table, args):
    """Search, sort and page any table or view."""
    q = normalize(args.get('q'))
    cols = [c.name for c in table.columns]
    sort = args.get('sort') if args.get('sort') in cols else None
    desc = args.get('dir') == 'desc'
    page = max(int(args.get('page', 1)) if str(args.get('page', '1')).isdigit() else 1, 1)
    where, params = sql.SQL(''), []
    if q:
        where = sql.SQL(' WHERE ') + sql.SQL(' OR ').join(
            sql.SQL('{}::text ILIKE %s').format(sql.Identifier(c)) for c in cols)
        params = ['%' + q + '%'] * len(cols)
    ident = sql.Identifier(schema, table.name)
    total = db.scalar(sql.SQL('SELECT count(*) FROM {}').format(ident) + where, params)
    order = sql.SQL('')
    if sort:
        order = sql.SQL(' ORDER BY {} {} NULLS LAST').format(sql.Identifier(sort), sql.SQL('DESC' if desc else 'ASC'))
    elif table.key:
        order = sql.SQL(' ORDER BY ') + sql.SQL(', ').join(sql.Identifier(c.name) for c in table.key)
        if table.name in ('change_log', 'parcel', 'complaint', 'payment', 'rental'):
            order = sql.SQL(' ORDER BY ') + sql.SQL(', ').join(sql.SQL('{} DESC').format(sql.Identifier(c.name)) for c in table.key)
    pages = max(math.ceil(total / PAGE_SIZE), 1)
    page = min(page, pages)
    result = db.query(sql.SQL('SELECT * FROM {}').format(ident) + where + order + sql.SQL(' LIMIT %s OFFSET %s'),
                      params + [PAGE_SIZE, (page - 1) * PAGE_SIZE])
    return dict(result=result, total=total, page=page, pages=pages, q=q or '', sort=sort, desc=desc)


# ---------------------------------------------------------------- dashboard
@bp.route('/')
def home():
    db = db_and_catalog()
    kpi = db.query('SELECT * FROM report.management_dashboard').first() or {}
    revenue = db.query("SELECT month_start, revenue FROM report.monthly_revenue ORDER BY month_start DESC LIMIT 12").rows[::-1]
    statuses = db.query('SELECT status::text, parcel_count FROM api.parcel_status_distribution()').rows
    occupancy = db.query('SELECT office_name, rented_boxes, total_boxes, occupancy_percent FROM report.office_box_occupancy '
                         'ORDER BY office_name').rows
    events = db.query("""SELECT t.parcel_id, t.event_at, t.status, t.location, p.status::text AS parcel_status
                         FROM core.tracking_event t JOIN core.parcel p USING (parcel_id)
                         ORDER BY t.event_at DESC LIMIT 8""").dicts()
    complaints = db.query("SELECT complaint_id, subject, priority::text, customer_name, age_days FROM api.open_complaints() LIMIT 5").dicts()
    expiring = db.query("SELECT contract_no, customer_name, office_name, days_left FROM report.rentals_expiring_soon "
                        "ORDER BY days_left LIMIT 5").dicts()
    max_rev = max([r[1] or 0 for r in revenue] + [1])
    total_parcels = sum(c for _, c in statuses) or 1
    quick = [(t, i, n) for t, i, n in ui.QUICK_ACTIONS if n in catalog.routines]
    return render_template('dashboard.html', kpi=kpi, revenue=revenue, max_rev=max_rev, statuses=statuses,
                           total_parcels=total_parcels, occupancy=occupancy, events=events, complaints=complaints,
                           expiring=expiring, quick=quick)


# ---------------------------------------------------------------- data
@bp.route('/data')
def data_index():
    db = db_and_catalog()
    counts = dict(db.query("""SELECT c.relname, greatest(c.reltuples, 0)::bigint FROM pg_class c
                              JOIN pg_namespace n ON n.oid = c.relnamespace
                              WHERE n.nspname IN ('core', 'audit') AND c.relkind = 'r'""").rows)
    groups = [(title, icon, [catalog.data_tables[n] for n in names if n in catalog.data_tables])
              for title, icon, names in ui.DATA_GROUPS]
    return render_template('data_index.html', groups=groups, counts=counts)


@bp.route('/data/<name>')
def data_table(name):
    db = db_and_catalog()
    table = require_table(name)
    view = browse(db, table.schema, table, request.args)
    return render_template('table.html', table=table, editable=table.schema == 'core', row_key=row_key, **view)


def form_values(table, form, creating):
    values = {}
    for c in table.columns:
        if not c.editable:
            continue
        if c.input == 'bool':
            raw = form.get(c.name)
            values[c.name] = None if raw in (None, '') else raw
        else:
            raw = normalize(form.get(c.name))
            values[c.name] = plain_number(raw) if c.input in ('int', 'decimal') else raw
    return values


@bp.route('/data/<name>/new', methods=['GET', 'POST'])
def data_new(name):
    db = db_and_catalog()
    table = require_table(name)
    if table.schema != 'core':
        abort(404)
    values = {c.name: normalize(request.args.get(c.name)) for c in table.columns}
    if request.method == 'POST':
        values = form_values(table, request.form, True)
        given = {k: v for k, v in values.items() if v is not None or not table.column(k).has_default}
        try:
            if given:
                statement = sql.SQL('INSERT INTO {} ({}) VALUES ({})').format(
                    sql.Identifier('core', name), sql.SQL(', ').join(map(sql.Identifier, given)),
                    sql.SQL(', ').join(sql.Placeholder() * len(given)))
            else:
                statement = sql.SQL('INSERT INTO {} DEFAULT VALUES').format(sql.Identifier('core', name))
            db.execute(statement, list(given.values()))
            db.commit()
            flash('رکورد در «%s» ثبت شد.' % table.title, 'ok')
            return redirect(url_for('main.data_table', name=name))
        except DatabaseError as exc:
            flash(exc.message, 'error')
    return render_template('form.html', table=table, values=values, creating=True,
                           options=options_for(db, [c.ref for c in table.columns]), keys={})


@bp.route('/data/<name>/edit', methods=['GET', 'POST'])
def data_edit(name):
    db = db_and_catalog()
    table = require_table(name)
    if table.schema != 'core':
        abort(404)
    keys, key_values = key_from(table, request.values)
    if request.method == 'POST':
        values = form_values(table, request.form, False)
        try:
            statement = sql.SQL('UPDATE {} SET {} WHERE {}').format(
                sql.Identifier('core', name),
                sql.SQL(', ').join(sql.SQL('{} = %s').format(sql.Identifier(k)) for k in values), key_where(keys))
            if db.execute(statement, list(values.values()) + key_values) == 0:
                abort(404)
            db.commit()
            flash('تغییرات «%s» ذخیره شد.' % table.title, 'ok')
            return redirect(safe_next(request.form.get('next'), url_for('main.data_table', name=name)))
        except DatabaseError as exc:
            flash(exc.message, 'error')
    else:
        row = db.query(sql.SQL('SELECT * FROM {} WHERE {}').format(sql.Identifier('core', name), key_where(keys)), key_values).first()
        if row is None:
            abort(404)
        values = row
    return render_template('form.html', table=table, values=values, creating=False,
                           options=options_for(db, [c.ref for c in table.columns]),
                           keys={('k_' + c.name): v for c, v in zip(keys, key_values)})


@bp.route('/data/<name>/delete', methods=['POST'])
def data_delete(name):
    db = db_and_catalog()
    table = require_table(name)
    if table.schema != 'core':
        abort(404)
    keys, key_values = key_from(table, request.form)
    try:
        if db.execute(sql.SQL('DELETE FROM {} WHERE {}').format(sql.Identifier('core', name), key_where(keys)), key_values):
            db.commit()
            flash('رکورد حذف شد.', 'ok')
    except DatabaseError as exc:
        flash(exc.message, 'error')
    return redirect(safe_next(request.form.get('next'), url_for('main.data_table', name=name)))


# ---------------------------------------------------------------- reports
@bp.route('/reports')
def reports_index():
    db_and_catalog()
    return render_template('reports.html', groups=catalog.view_groups())


@bp.route('/reports/<name>')
def report(name):
    db = db_and_catalog()
    view = catalog.views.get(name)
    if not view:
        abort(404)
    if request.args.get('format') == 'csv':
        result = db.query(sql.SQL('SELECT * FROM {}').format(sql.Identifier('report', name)))
        out = io.StringIO()
        out.write('﻿')                       # BOM: Excel opens UTF-8 Persian correctly
        writer = csv.writer(out)
        writer.writerow([label(c) for c in result.columns])
        writer.writerows([['' if v is None else v for v in r] for r in result.rows])
        return Response(out.getvalue(), mimetype='text/csv; charset=utf-8',
                        headers={'Content-Disposition': 'attachment; filename="%s.csv"' % name})
    page = browse(db, 'report', view, request.args)
    return render_template('table.html', table=view, editable=False, row_key=row_key, report=True, **page)


# ---------------------------------------------------------------- operations
@bp.route('/ops')
def ops_index():
    db_and_catalog()
    groups = catalog.routine_groups()
    return render_template('ops.html', groups=groups, active=request.args.get('group'))


def param_input(routine, p, raw):
    value = normalize(raw)
    if value is None:
        return None
    if p.input in ('int', 'decimal'):
        return plain_number(value)
    return value


@bp.route('/ops/<name>', methods=['GET', 'POST'])
def op(name):
    db = db_and_catalog()
    routine = catalog.routines.get(name)
    if not routine:
        abort(404)
    source = request.form if request.method == 'POST' else request.args
    values = {p.name: param_input(routine, p, source.get(p.name)) for p in routine.inputs}
    results, ran = [], False
    run_now = request.method == 'POST' or (request.args.get('run') == '1' and
                                           (not routine.is_write or routine.name in ui.SAFE_GET))
    if run_now:
        given = {k: v for k, v in values.items() if v is not None}
        missing = [label(p.name) for p in routine.inputs if p.required and values.get(p.name) is None]
        if missing:
            flash('این موارد را وارد کنید: ' + '، '.join(missing), 'error')
        else:
            try:
                results = db.call_routine(routine, given)
                db.commit()
                ran = True
                if routine.is_write:
                    summary = ''
                    if routine.kind == 'p' and results and len(results[0].rows) == 1:
                        summary = '، '.join('%s: %s' % (label(c), fmt(v)) for c, v in results[0].first().items() if v is not None)
                    flash('«%s» انجام شد.%s' % (routine.title, (' ' + summary) if summary else ''), 'ok')
            except DatabaseError as exc:
                flash(exc.message, 'error')
    choices = {p.name: ui.PARAM_CHOICES.get((routine.name, p.name[2:])) for p in routine.inputs}
    return render_template('op.html', routine=routine, values=values, results=results, ran=ran, choices=choices,
                           options=options_for(db, [p.ref for p in routine.inputs]))


# ---------------------------------------------------------------- tracking
@bp.route('/track')
def track():
    db = db_and_catalog()
    code = (normalize(request.args.get('code')) or '').upper()
    parcel = events = actions = complaints = None
    if code:
        parcel = db.query('SELECT * FROM report.parcel_full_details WHERE parcel_id = %s', [code]).first()
        if parcel:
            events = db.query('SELECT t.*, e.description FROM report.tracking_timeline t JOIN core.tracking_event e '
                              'USING (parcel_id, event_no) WHERE parcel_id = %s ORDER BY event_no DESC', [code]).dicts()
            actions = db.query('SELECT next_status::text, routine_name, action_title FROM api.get_parcel_next_actions(%s)', [code]).dicts()
            complaints = db.query('SELECT complaint_id, subject, follow_up_status::text, register_date FROM core.complaint '
                                  'WHERE parcel_id = %s ORDER BY register_date DESC', [code]).dicts()
        else:
            flash('مرسوله‌ای با کد «%s» پیدا نشد.' % code, 'error')
    recent = db.query('SELECT parcel_id, receiver_name, status::text FROM core.parcel ORDER BY register_date DESC LIMIT 6').dicts()
    return render_template('track.html', code=code, parcel=parcel, events=events, actions=actions,
                           complaints=complaints, recent=recent, workflow=ui.WORKFLOW)


# ---------------------------------------------------------------- database
@bp.route('/database')
def database():
    db = db_and_catalog()
    inventory = db.query('SELECT * FROM api.database_object_inventory()').rows
    info = db.query("SELECT current_database(), current_user, version(), "
                    "(SELECT max(changed_at) FROM audit.change_log)").rows[0]
    return render_template('database.html', inventory=inventory, info=info,
                           routines=len(catalog.routines), views=len(catalog.views), tables=len(catalog.data_tables))


@bp.route('/database/refresh', methods=['POST'])
def refresh_metadata():
    catalog.refresh(get_db())
    flash('اطلاعات ساختار پایگاه داده دوباره خوانده شد.', 'ok')
    return redirect(url_for('main.database'))
