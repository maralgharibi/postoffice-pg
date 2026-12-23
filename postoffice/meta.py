"""What the user interface knows about the database, read from the PostgreSQL catalog.

Tables, columns, keys, enum labels, Persian titles (COMMENT ON …) and the api routines with their
parameters. Nothing is hard-coded per table: a new column or routine shows up after
"refresh metadata". The result is cached in the process.
"""
import threading

INPUT_TYPES = {
    'int2': 'int', 'int4': 'int', 'int8': 'int', 'numeric': 'decimal', 'float4': 'decimal', 'float8': 'decimal',
    'date': 'date', 'timestamp': 'datetime', 'timestamptz': 'datetime', 'time': 'time', 'bool': 'bool',
    'jsonb': 'json', 'json': 'json', 'text': 'text', 'varchar': 'text', 'bpchar': 'text', 'inet': 'text',
}
LONG_TEXT = {'body', 'response', 'description', 'content'}


class Column:
    def __init__(self, row):
        (self.name, self.type_sql, self.base, self.not_null, self.has_default, identity, generated,
         self.enum, self.max_length, self.comment) = row
        self.identity_always = identity == 'a'
        self.generated = bool(generated)
        self.input = 'enum' if self.enum else INPUT_TYPES.get(self.base, 'text')
        if self.input == 'text' and self.name in LONG_TEXT:
            self.input = 'textarea'
        self.pk = False
        self.ref = None          # referenced table name (in core) for a dropdown

    @property
    def editable(self):
        return not (self.identity_always or self.generated or self.input == 'json')

    @property
    def required(self):
        return self.not_null and not self.has_default


class Table:
    def __init__(self, schema, name, kind, title, comment_parts=None):
        self.schema, self.name, self.kind, self.title = schema, name, kind, title
        self.group, self.description = (comment_parts or (None, None))
        self.columns = []

    @property
    def key(self):
        return [c for c in self.columns if c.pk]

    def column(self, name):
        return next((c for c in self.columns if c.name == name), None)


class Param:
    def __init__(self, name, mode, base, enum, default):
        self.name, self.mode, self.base, self.enum, self.default = name, mode, base, enum, default
        self.input = 'enum' if enum else INPUT_TYPES.get(base, 'text')
        if self.input == 'text' and self.name[2:] in LONG_TEXT | {'parcel_ids'}:
            self.input = 'textarea'
        self.ref = None

    @property
    def is_input(self):
        return self.mode in ('IN', 'INOUT') and not self.name.startswith('r_')

    @property
    def required(self):
        return self.default is None


class Routine:
    def __init__(self, name, kind, volatile, returns_cursors, comment):
        self.name, self.kind, self.volatile, self.returns_cursors = name, kind, volatile, returns_cursors
        parts = (comment or '').split('|')
        self.group = parts[0] if len(parts) == 3 else 'سایر'
        self.title = parts[1] if len(parts) == 3 else name
        self.description = parts[2] if len(parts) == 3 else ''
        self.params = []

    @property
    def inputs(self):
        return [p for p in self.params if p.is_input]

    @property
    def is_write(self):
        return self.kind == 'p' or self.volatile == 'v'


TABLES_SQL = """
SELECT n.nspname, c.relname, c.relkind, obj_description(c.oid, 'pg_class')
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE (n.nspname IN ('core', 'audit') AND c.relkind = 'r') OR (n.nspname = 'report' AND c.relkind IN ('v', 'm'))
ORDER BY n.nspname, c.relname
"""
COLUMNS_SQL = """
SELECT n.nspname, c.relname, a.attname, format_type(a.atttypid, a.atttypmod),
       coalesce(bt.typname, t.typname), a.attnotnull, a.atthasdef, a.attidentity, a.attgenerated <> '',
       (SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder) FROM pg_enum e WHERE e.enumtypid = t.oid),
       CASE WHEN coalesce(bt.typname, t.typname) IN ('varchar', 'bpchar')
            THEN nullif(coalesce(nullif(a.atttypmod, -1), t.typtypmod), -1) - 4 END,
       col_description(c.oid, a.attnum)
FROM pg_attribute a
JOIN pg_class c     ON c.oid = a.attrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
JOIN pg_type t      ON t.oid = a.atttypid
LEFT JOIN pg_type bt ON t.typtype = 'd' AND bt.oid = t.typbasetype
WHERE n.nspname IN ('core', 'audit', 'report') AND c.relkind IN ('r', 'v', 'm') AND a.attnum > 0 AND NOT a.attisdropped
ORDER BY n.nspname, c.relname, a.attnum
"""
KEYS_SQL = """
SELECT c.relname, x.contype, array_agg(a.attname ORDER BY k.ord), fc.relname, array_agg(fa.attname ORDER BY k.ord)
FROM pg_constraint x
JOIN pg_class c ON c.oid = x.conrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL unnest(x.conkey) WITH ORDINALITY AS k(attnum, ord)
JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = k.attnum
LEFT JOIN pg_class fc ON fc.oid = x.confrelid
LEFT JOIN pg_attribute fa ON fa.attrelid = x.confrelid AND fa.attnum = x.confkey[k.ord]
WHERE n.nspname IN ('core', 'audit') AND x.contype IN ('p', 'f')
GROUP BY c.relname, x.oid, x.contype, fc.relname
"""
ROUTINES_SQL = """
SELECT p.oid, p.proname, p.prokind, p.provolatile, p.prorettype = 'refcursor'::regtype, obj_description(p.oid, 'pg_proc')
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'api' AND p.proname NOT LIKE '\\_%' AND has_function_privilege(p.oid, 'EXECUTE')
ORDER BY p.proname
"""
PARAMS_SQL = """
SELECT r.specific_name, p.parameter_name, p.parameter_mode, coalesce(bt.typname, t.typname),
       (SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder) FROM pg_enum e WHERE e.enumtypid = t.oid),
       p.parameter_default
FROM information_schema.routines r
JOIN information_schema.parameters p ON p.specific_schema = r.specific_schema AND p.specific_name = r.specific_name
JOIN pg_namespace tn ON tn.nspname = p.udt_schema
JOIN pg_type t ON t.typname = p.udt_name AND t.typnamespace = tn.oid
LEFT JOIN pg_type bt ON t.typtype = 'd' AND bt.oid = t.typbasetype
WHERE r.routine_schema = 'api'
ORDER BY r.specific_name, p.ordinal_position
"""


class Catalog:
    def __init__(self):
        self._lock = threading.Lock()
        self._loaded = False

    def ensure(self, db):
        if not self._loaded:
            with self._lock:
                if not self._loaded:
                    self.load(db)

    def refresh(self, db):
        with self._lock:
            self.load(db)

    def load(self, db):
        from .ui import PARAM_REF, ROUTINE_PARAM_REF   # presentation rules
        tables = {}
        for schema, name, kind, comment in db.query(TABLES_SQL).rows:
            parts = comment.split('|') if comment and comment.count('|') == 2 else None
            title = parts[1] if parts else (comment or name)
            tables[(schema, name)] = Table(schema, name, kind, title, (parts[0], parts[2]) if parts else None)
        for row in db.query(COLUMNS_SQL).rows:
            t = tables.get((row[0], row[1]))
            if t:
                t.columns.append(Column(row[2:]))
        core = {name: t for (schema, name), t in tables.items() if schema in ('core', 'audit')}
        fks = []
        for table, kind, cols, ref_table, ref_cols in db.query(KEYS_SQL).rows:
            t = core.get(table)
            if not t:
                continue
            if kind == 'p':
                for c in cols:
                    t.column(c).pk = True
            else:
                fks.append((t, cols, ref_table, ref_cols))
        single = {(t.name, cols[0]): ref for t, cols, ref, _ in fks if len(cols) == 1}
        for t, cols, ref_table, ref_cols in fks:
            for col, ref_col in zip(cols, ref_cols):
                column = t.column(col)
                if len(cols) == 1:
                    column.ref = ref_table
                elif (ref_table, ref_col) in single:          # rental.office_id -> po_box.office_id -> post_office
                    column.ref = column.ref or single[(ref_table, ref_col)]
                elif [c.name for c in core[ref_table].key] == [ref_col]:
                    column.ref = column.ref or ref_table
        routines = {}
        for oid, name, kind, volatile, cursors, comment in db.query(ROUTINES_SQL).rows:
            routines['%s_%s' % (name, oid)] = Routine(name, kind, volatile, cursors, comment)
        for specific, pname, mode, base, enum, default in db.query(PARAMS_SQL).rows:
            r = routines.get(specific)
            if r and pname:
                p = Param(pname, mode, base, enum, default)
                short = pname[2:]
                p.ref = ROUTINE_PARAM_REF.get((r.name, short), PARAM_REF.get(short))
                r.params.append(p)
        self.tables = tables
        self.data_tables = {n: t for (s, n), t in tables.items() if s in ('core', 'audit')}
        self.views = {n: t for (s, n), t in tables.items() if s == 'report'}
        self.routines = {r.name: r for r in routines.values()}
        self._loaded = True

    def routine_groups(self):
        groups = {}
        for r in sorted(self.routines.values(), key=lambda r: r.title):
            groups.setdefault(r.group, []).append(r)
        return groups

    def view_groups(self):
        groups = {}
        for v in sorted(self.views.values(), key=lambda v: v.title):
            groups.setdefault(v.group or 'سایر', []).append(v)
        return groups
