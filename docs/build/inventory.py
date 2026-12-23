"""Read the SQL scripts of PostOfficeDB (PostgreSQL) and write inventory.json: every table, column,
constraint, index, type, view, function, procedure, trigger and business-rule code, with the Persian
titles stored in the COMMENT statements. The documents are generated from this file, so the counts
in them are the counts of the scripts.

usage: python3 docs/build/inventory.py        (from the project folder or anywhere)
"""
import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SQL = os.path.join(ROOT, 'sql')


def read(name):
    with open(os.path.join(SQL, name), encoding='utf-8') as f:
        return f.read()


FILES = sorted(n for n in os.listdir(SQL) if n.endswith('.sql'))
SRC = {n: read(n) for n in FILES}
ALL = '\n'.join(SRC.values())


def split_top(body):
    """Split a parenthesised list on commas at depth 0 (ignores commas inside quotes)."""
    parts, depth, cur, q = [], 0, '', False
    for ch in body:
        if ch == "'":
            q = not q
        if not q:
            if ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
            elif ch == ',' and depth == 0:
                parts.append(cur)
                cur = ''
                continue
        cur += ch
    parts.append(cur)
    return [' '.join(p.split()) for p in parts if p.strip()]


def strip_comments(s):
    return re.sub(r'--[^\n]*', '', s)


def body_after(src, start):
    """Text from `start` to the end of the statement that ends with the closing dollar quote."""
    m = re.compile(r'AS\s+(\$[A-Za-z_]*\$)').search(src, start)
    tag = m.group(1)
    end = src.index(tag, m.end())
    stop = src.index(';', end)
    return src[start:m.start()], src[m.end():end], src[start:stop + 1]


# ------------------------------------------------------------------ tables (01)
s01 = SRC['01_schema.sql']
table_titles = dict(re.findall(r"COMMENT ON TABLE (\w+\.\w+)\s+IS '([^']*)'", s01))
con_msgs = {}
for name, on, msg in re.findall(r"COMMENT ON CONSTRAINT (\w+)\s+ON (?:DOMAIN )?(\w+\.\w+)\s+IS '([^']*)'", s01):
    con_msgs[name] = msg

tables = {}
for m in re.finditer(r'CREATE TABLE (\w+)\.(\w+) \((.*?)\n\);', s01, re.S):
    schema, name, body = m.groups()
    cols, cons = [], []
    for part in split_top(strip_comments(body)):
        if re.match(r'(CONSTRAINT|PRIMARY|UNIQUE|EXCLUDE)\b', part):
            cname = re.match(r'CONSTRAINT (\w+)', part)
            cons.append(dict(name=cname.group(1) if cname else '', text=re.sub(r'^CONSTRAINT \w+\s+', '', part),
                             message=con_msgs.get(cname.group(1), '') if cname else ''))
            continue
        cm = re.match(r'(\w+)\s+(.*)$', part)
        cname, rest = cm.groups()
        ident = 'GENERATED ALWAYS AS IDENTITY' in rest
        gen = re.search(r'GENERATED ALWAYS AS \((.*)\) STORED', rest)
        typ = re.split(r'\s+(NOT NULL|DEFAULT|GENERATED)\b', rest)[0].strip()
        dflt = re.search(r"DEFAULT\s+(.+?)$", rest)
        cols.append(dict(name=cname, type=typ, null=('NOT NULL' in rest or ident) and 'NOT NULL' or 'NULL',
                         default=('identity' if ident else ('= ' + gen.group(1) if gen else (dflt.group(1) if dflt else '')))))
    tables[schema + '.' + name] = dict(title=table_titles.get(schema + '.' + name, ''), cols=cols, cons=cons)

for t, cname, text in re.findall(r'ALTER TABLE (\w+\.\w+)\s+ADD CONSTRAINT (\w+) (FOREIGN KEY [^;]*);', s01):
    tables[t]['cons'].append(dict(name=cname, text=' '.join(text.split()), message=''))

fks = []
for t, v in tables.items():
    for c in v['cons']:
        m = re.search(r'FOREIGN KEY \(([^)]*)\) REFERENCES (\w+\.\w+) \(([^)]*)\)(.*)$', c['text'])
        if m:
            act = []
            if 'ON DELETE CASCADE' in m.group(4):
                act.append('ON DELETE CASCADE')
            if 'ON UPDATE CASCADE' in m.group(4):
                act.append('ON UPDATE CASCADE')
            fks.append(dict(child=t, cols=m.group(1), parent=m.group(2), pcols=m.group(3), name=c['name'],
                            action=' · '.join(act) or 'NO ACTION'))

enums = [dict(name=n, labels=re.findall(r"'([^']*)'", l))
         for n, l in re.findall(r'CREATE TYPE (\w+\.\w+)\s+AS ENUM \(([^)]*)\)', s01)]
domains = [dict(name=n, base=b, check=c, message=con_msgs.get(cn, ''))
           for n, b, cn, c in re.findall(r'CREATE DOMAIN (\w+\.\w+)\s+AS (\S+(?:\(\d+(?:,\d+)?\))?)\s+CONSTRAINT (\w+)\s+CHECK \((.*)\);', s01)]
domain_use = {}
for t, v in tables.items():
    for c in v['cols']:
        if c['type'].startswith('core.'):
            domain_use.setdefault(c['type'], []).append(t + '.' + c['name'])

indexes = []
for f, s in SRC.items():
    for m in re.finditer(r'CREATE (UNIQUE )?INDEX (\w+)\s+ON (\w+\.\w+)\s*(USING \w+ )?\((.*?)\)\s*(INCLUDE \([^)]*\))?\s*(WHERE [^;]*)?;', s):
        indexes.append(dict(name=m.group(2), table=m.group(3), unique=bool(m.group(1)), method=(m.group(4) or 'btree').replace('USING', '').strip(),
                            cols=' '.join(m.group(5).split()), include=m.group(6) or '', where=' '.join((m.group(7) or '').split()), file=f))
sequences = re.findall(r'CREATE SEQUENCE (\w+\.\w+)', ALL)

# ------------------------------------------------------------------ catalog comments (07)
s07 = SRC['07_api_catalog.sql']
def catalog(kind):
    out = {}
    for n, g, t, d in re.findall(r"COMMENT ON %s (\w+\.\w+) IS '([^|']*)\|([^|']*)\|((?:[^']|'')*)'" % kind, s07):
        out[n] = dict(group=g, title=t, desc=d.replace("''", "'"))
    return out
routine_cat, view_cat = catalog('ROUTINE'), catalog('VIEW')
view_cat.update(catalog('MATERIALIZED VIEW'))

# ------------------------------------------------------------------ views (03)
s03 = SRC['03_report.sql']
views = []
for m in re.finditer(r'CREATE (MATERIALIZED )?VIEW (\w+\.\w+)(.*?);\n', s03, re.S):
    name = m.group(2)
    views.append(dict(name=name, materialized=bool(m.group(1)), **view_cat.get(name, dict(group='', title='', desc='')),
                      body=m.group(3)))

# ------------------------------------------------------------------ routines (02, 04, 05, 06)
FEATURES = [
    ('تراکنش و SAVEPOINT', r'\bEXCEPTION\s+WHEN\b'),
    ('refcursor', r'\brefcursor\b'),
    ('SQL پویا', r'\bEXECUTE\s+(format|\'|v_)'),
    ('CTE', r'\bWITH\s+(RECURSIVE\s+)?\w+\s*(\([^)]*\))?\s*AS\s*(MATERIALIZED\s*)?\('),
    ('CTE بازگشتی', r'\bWITH\s+RECURSIVE\b'),
    ('تابع پنجره‌ای', r'\bOVER\s*\('),
    ('GROUPING SETS / ROLLUP / CUBE', r'\b(GROUPING SETS|ROLLUP|CUBE)\s*\('),
    ('FILTER', r'\bFILTER\s*\(\s*WHERE'),
    ('LATERAL', r'\bLATERAL\b'),
    ('JSONB', r'\bjsonb'),
    ('جستجوی متن کامل', r'\bto_tsvector|\bplainto_tsquery|\bwebsearch_to_tsquery'),
    ('قفل سطر (FOR UPDATE)', r'\bFOR UPDATE\b'),
    ('RETURNING', r'\bRETURNING\b'),
    ('جدول موقت', r'\bTEMP(ORARY)? TABLE\b'),
    ('ON CONFLICT', r'\bON CONFLICT\b'),
    ('generate_series', r'\bgenerate_series\b'),
]

def parse_params(sig):
    out = []
    for p in split_top(sig):
        m = re.match(r'(INOUT\s+|OUT\s+|IN\s+)?(\w+)\s+(.+?)(?:\s+DEFAULT\s+(.+))?$', p)
        if not m:
            continue
        out.append(dict(mode=(m.group(1) or 'IN').strip(), name=m.group(2), type=m.group(3).strip(), default=m.group(4)))
    return out

def routines_of(fname, schema):
    s = SRC[fname]
    out = []
    for m in re.finditer(r'CREATE (FUNCTION|PROCEDURE) (%s\.\w+)\(' % schema, s):
        head, body, whole = body_after(s, m.start())
        sig_end = head.index('(') + 1
        depth, i = 1, sig_end
        while depth:
            depth += {'(': 1, ')': -1}.get(head[i], 0)
            i += 1
        sig = head[sig_end:i - 1]
        rest = ' '.join(head[i:].split())
        ret = re.search(r'RETURNS (.*?)(?=\s+LANGUAGE|\s+STABLE|\s+IMMUTABLE|\s+VOLATILE|\s+SECURITY|\s+SET|\s+PARALLEL|$)', rest)
        lang = re.search(r'LANGUAGE (\w+)', rest)
        name = m.group(2)
        # comment lines just above the definition
        before = s[:m.start()].rstrip('\n').split('\n')
        note = []
        while before and before[-1].startswith('--'):
            note.insert(0, before.pop()[2:].strip())
        out.append(dict(
            name=name, kind='procedure' if m.group(1) == 'PROCEDURE' else 'function', file=fname,
            params=parse_params(sig), returns=ret.group(1).strip() if ret else '',
            language=lang.group(1) if lang else '', security_definer='SECURITY DEFINER' in rest,
            volatility=(re.search(r'\b(STABLE|IMMUTABLE)\b', rest) or [None, 'VOLATILE'])[1],
            lines=whole.count('\n') + 1, note=' '.join(note),
            features=[k for k, pat in FEATURES if re.search(pat, body, re.I)],
            dml=sorted(set(w.upper() for w in re.findall(r'\b(INSERT\s+INTO|UPDATE\s+core|DELETE\s+FROM)\b', body, re.I))),
            writes=sorted(set(re.findall(r'\b(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+((?:core|report)\.\w+)', body, re.I))),
            calls=sorted(set(re.findall(r'\b((?:api|util|rules)\.\w+)\s*\(', body)) - {name}),
            **routine_cat.get(name, dict(group='', title='', desc=''))))
    return out

util_funcs = routines_of('02_util.sql', 'util')
rules_funcs = routines_of('04_rules.sql', 'rules')
api = routines_of('05_api_operations.sql', 'api') + routines_of('06_api_reports.sql', 'api')
for r in util_funcs:
    r['shape'] = ('table' if r['returns'].startswith(('TABLE', 'SETOF')) else 'scalar')
    r['shape_fa'] = {'scalar': 'اسکالر'}.get(r['shape']) or ('جدولی درون‌خطی (SQL)' if r['language'] == 'sql' else 'جدولی چنددستوری (PL/pgSQL)')

# ------------------------------------------------------------------ triggers (04)
s04 = SRC['04_rules.sql']
triggers = []
for m in re.finditer(r'CREATE (CONSTRAINT )?TRIGGER (\w+)\s+(BEFORE|AFTER|INSTEAD OF)\s+(.*?)\s+ON (\w+\.\w+)(.*?)EXECUTE FUNCTION (\w+\.\w+)\(([^)]*)\);', s04, re.S):
    triggers.append(dict(name=m.group(2), constraint=bool(m.group(1)), timing=m.group(3), events=' '.join(m.group(4).split()),
                         table=m.group(5), function=m.group(7), args=m.group(8), deferrable='DEFERRABLE' in m.group(6),
                         level='STATEMENT' if 'FOR EACH STATEMENT' in m.group(6) else 'ROW'))

# ------------------------------------------------------------------ business-rule codes
rules = {}
for f, s in SRC.items():
    defs = [(m.start(), m.group(2)) for m in re.finditer(r'CREATE (FUNCTION|PROCEDURE) (\w+\.\w+)', s)]
    for m in re.finditer(r"util\.fail\('(BR\d+)',\s*((?:format\(|CASE WHEN [^']*?THEN\s*)?'(?:[^']|'')*')", s):
        where = [n for pos, n in defs if pos < m.start()]
        msg = re.sub(r"^(format\(|CASE WHEN [^']*?THEN\s*)", '', m.group(2)).strip("'").replace("''", "'")
        r = rules.setdefault(m.group(1), dict(code=m.group(1), message=msg, where=[]))
        if where and where[-1] not in r['where']:
            r['where'].append(where[-1])
br = sorted(rules.values(), key=lambda r: int(r['code'][2:]))

# ------------------------------------------------------------------ roles and grants (00, 08)
roles = sorted(set(re.findall(r"\b(postoffice_\w+)\b", SRC['00_create_database.sql'])) & {'postoffice_owner', 'postoffice_app', 'postoffice_report'})
grants = [' '.join(l.split()) for l in re.findall(r'^(GRANT [^;]*;)', SRC['08_security.sql'], re.M)]

# ------------------------------------------------------------------ tests (10)
s10 = SRC['10_tests.sql']
test_labels = re.findall(r"pg_temp\.(check|expect_error)\(\s*(?:format\()?'((?:[^']|'')*)'", s10)
tests = [dict(kind=k, label=l.replace("''", "'")) for k, l in test_labels]

# ------------------------------------------------------------------ files
def lines(path):
    with open(os.path.join(ROOT, path), encoding='utf-8') as f:
        return sum(1 for _ in f)
files = {}
for d, _, fs in os.walk(ROOT):
    if any(x in d for x in ('.git', '__pycache__', '.venv', os.path.join('docs', 'build', 'out'))):
        continue
    for f in fs:
        p = os.path.relpath(os.path.join(d, f), ROOT)
        if p.endswith(('.sql', '.py', '.html', '.css', '.js', '.sh', '.md', '.service', '.txt', '.svg')) and not p.startswith('docs/'):
            files[p] = lines(p)

counts = dict(
    tables=len(tables), core_tables=sum(1 for t in tables if t.startswith('core.')), columns=sum(len(v['cols']) for v in tables.values()),
    enums=len(enums), domains=len(domains), domain_columns=sum(len(v) for k, v in domain_use.items() if k in {d['name'] for d in domains}),
    enum_columns=sum(len(v) for k, v in domain_use.items() if k in {e['name'] for e in enums}),
    foreign_keys=len(fks), cascade_fks=sum(1 for f in fks if 'DELETE CASCADE' in f['action']),
    checks=sum(1 for v in tables.values() for c in v['cons'] if c['text'].startswith('CHECK')),
    uniques=sum(1 for v in tables.values() for c in v['cons'] if c['text'].startswith('UNIQUE')),
    excludes=sum(1 for v in tables.values() for c in v['cons'] if c['text'].startswith('EXCLUDE')),
    constraint_messages=len(con_msgs),
    indexes=len(indexes), partial_indexes=sum(1 for i in indexes if i['where']), include_indexes=sum(1 for i in indexes if i['include']),
    gin_indexes=sum(1 for i in indexes if i['method'] == 'gin'), sequences=len(sequences),
    views=sum(1 for v in views if not v['materialized']), materialized_views=sum(1 for v in views if v['materialized']),
    util_functions=len(util_funcs), util_scalar=sum(1 for r in util_funcs if r['shape'] == 'scalar'),
    util_inline=sum(1 for r in util_funcs if r['shape'] == 'table' and r['language'] == 'sql'),
    util_multi=sum(1 for r in util_funcs if r['shape'] == 'table' and r['language'] == 'plpgsql'),
    rules_functions=len(rules_funcs), triggers=len(triggers),
    triggers_before=sum(1 for t in triggers if t['timing'] == 'BEFORE'), triggers_after=sum(1 for t in triggers if t['timing'] == 'AFTER'),
    triggers_instead=sum(1 for t in triggers if t['timing'] == 'INSTEAD OF'), constraint_triggers=sum(1 for t in triggers if t['constraint']),
    api=len(api), api_procedures=sum(1 for r in api if r['kind'] == 'procedure'), api_functions=sum(1 for r in api if r['kind'] == 'function'),
    api_in_catalog=sum(1 for r in api if r['title']), api_internal=sum(1 for r in api if r['name'].split('.')[1].startswith('_')),
    api_insert=sum(1 for r in api if 'INSERT INTO' in r['dml']), api_update=sum(1 for r in api if 'UPDATE CORE' in r['dml']),
    api_delete=sum(1 for r in api if 'DELETE FROM' in r['dml']),
    api_savepoint=sum(1 for r in api if 'تراکنش و SAVEPOINT' in r['features']),
    api_locking=sum(1 for r in api if 'قفل سطر (FOR UPDATE)' in r['features']),
    api_refcursor=sum(1 for r in api if 'refcursor' in r['features']),
    api_dynamic=sum(1 for r in api if 'SQL پویا' in r['features']),
    api_security_definer=sum(1 for r in api if r['security_definer']),
    api_advanced=sum(1 for r in api if set(r['features']) - {'RETURNING'} or r['calls']),
    business_rules=len(br), roles=len(roles), schemas=6,
    static_tests=len(tests), sql_lines=sum(v for k, v in files.items() if k.startswith('sql/')),
)
for r in api:
    writers = [c for c in r['calls'] if any(x['name'] == c and x['writes'] for x in api)]
    r['transactional'] = len(r['writes']) + len(writers) >= 2 or 'تراکنش و SAVEPOINT' in r['features']
counts['api_transactional'] = sum(1 for r in api if r['transactional'])
counts['routines_total'] = counts['util_functions'] + counts['rules_functions'] + counts['api']

data = dict(counts=counts, tables=tables, fks=fks, enums=enums, domains=domains, domain_use=domain_use, indexes=indexes,
            sequences=sequences, views=[{k: v for k, v in x.items() if k != 'body'} for x in views], util=util_funcs,
            rules=rules_funcs, api=api, triggers=triggers, business_rules=br, roles=roles, grants=grants, tests=tests, files=files)
with open(os.path.join(HERE, 'inventory.json'), 'w', encoding='utf-8') as f:
    json.dump(data, f, ensure_ascii=False, indent=1)
if __name__ == '__main__':
    for k, v in counts.items():
        print('%-22s %s' % (k, v))
