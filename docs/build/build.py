"""Build the Persian (RTL) report of PostOfficeDB on PostgreSQL as .docx (python-docx).
Run docs/build/build.sh, which also makes the PDF and fills in the page numbers of the contents.

usage: python3 build.py OUT.docx [--markers] [--pages pages.json]
  --markers      append an invisible marker to every heading (pass 1, to find page numbers)
  --pages FILE   page number of each heading, for the table of contents (pass 2)
"""
import copy, json, re, runpy, sys, uuid, zipfile, io, os
from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Pt, Cm, RGBColor, Emu

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
OUT_DIR = os.path.join(HERE, 'out')
FA_FONT, MONO_FONT = 'Vazirmatn', 'DejaVu Sans Mono'
TEXT_W_CM = 17.0
ACCENT = '1D3557'      # navy of the web interface (postal-stamp theme)
ACCENT2 = 'C1121F'     # stamp red

args = sys.argv[1:]
OUT = args[0]
MARKERS = '--markers' in args
PAGES = json.load(open(args[args.index('--pages') + 1])) if '--pages' in args else {}

COLS_FA = runpy.run_path(os.path.join(ROOT, 'postoffice', 'labels.py'))['LABELS']
DATA_GROUPS = runpy.run_path(os.path.join(ROOT, 'postoffice', 'ui.py'))['DATA_GROUPS']
INV = json.load(open(os.path.join(HERE, 'inventory.json'), encoding='utf-8'))
TABLES_FA = {k: v['title'] for k, v in INV['tables'].items()}

FA_DIGITS = str.maketrans('0123456789', '۰۱۲۳۴۵۶۷۸۹')
def fa(n): return str(n).translate(FA_DIGITS)

# ================================================================ low-level XML helpers
def el(tag, **attrs):
    e = OxmlElement(tag)
    for k, v in attrs.items():
        e.set(qn('w:' + k) if ':' not in k else qn(k), str(v))
    return e

def set_bidi(p, on=True):
    pPr = p._p.get_or_add_pPr()
    for b in pPr.findall(qn('w:bidi')): pPr.remove(b)
    pPr.insert(0, el('w:bidi') if on else el('w:bidi', val=0))

def shade(pPr_or_tcPr, fill):
    pPr_or_tcPr.append(el('w:shd', val='clear', color='auto', fill=fill))

def run_fonts(r, ascii_font, cs_font=FA_FONT, size=None, rtl=False, bold=False, color=None, italic=False):
    rPr = r._r.get_or_add_rPr()
    rf = el('w:rFonts', ascii=ascii_font, hAnsi=ascii_font, cs=cs_font, eastAsia=ascii_font)
    rPr.insert(0, rf)
    if bold:
        rPr.append(el('w:b')); rPr.append(el('w:bCs'))
    if italic:
        rPr.append(el('w:i')); rPr.append(el('w:iCs'))
    if color:
        rPr.append(el('w:color', val=color))
    if size:
        rPr.append(el('w:sz', val=int(size * 2))); rPr.append(el('w:szCs', val=int(size * 2)))
    if rtl:
        rPr.append(el('w:rtl'))
    return r

def fix_rpr_order(r):
    """Word is strict about the order of rPr children."""
    order = ['rStyle', 'rFonts', 'b', 'bCs', 'i', 'iCs', 'caps', 'strike', 'noProof', 'vanish', 'color', 'spacing',
             'w', 'kern', 'position', 'sz', 'szCs', 'highlight', 'u', 'effect', 'bdr', 'shd', 'fitText', 'vertAlign',
             'rtl', 'cs', 'em', 'lang', 'eastAsianLayout', 'specVanish', 'oMath']
    rPr = r._r.find(qn('w:rPr'))
    if rPr is None: return
    kids = list(rPr)
    kids.sort(key=lambda k: order.index(k.tag.split('}')[1]) if k.tag.split('}')[1] in order else 99)
    for k in kids: rPr.remove(k)
    for k in kids: rPr.append(k)

SYMBOL = re.compile(r'([←-⇿─-╿☀-➿✓✔]+)')

def add_text(p, text, size=None, bold=False, color=None, italic=False, rtl=True):
    """Persian text run(s); symbols Vazirmatn lacks go to the mono font."""
    text = text.replace('✅', '✔').replace('️', '')
    for i, part in enumerate(SYMBOL.split(text)):
        if not part: continue
        r = p.add_run(part)
        if i % 2:
            run_fonts(r, MONO_FONT, MONO_FONT, size=size, bold=bold, color=color or '15803D' if part == '✔' else color)
        else:
            run_fonts(r, FA_FONT, FA_FONT, size=size, rtl=rtl, bold=bold, color=color, italic=italic)
        fix_rpr_order(r)

def add_code(p, text, size=None, color='9F1239'):
    r = p.add_run('\u202a' + text + '\u202c')
    run_fonts(r, MONO_FONT, FA_FONT, size=size or 9, color=color)
    fix_rpr_order(r)

INLINE = re.compile(r'(`[^`]+`|\*\*[^*]+\*\*|\[[^\]]+\]\([^)]+\))')

def add_inline(p, text, size=None, bold=False, color=None):
    for tok in INLINE.split(text):
        if not tok: continue
        if tok.startswith('`') and tok.endswith('`') and len(tok) > 1:
            add_code(p, tok[1:-1], size=(size - 1.5) if size else None)
        elif tok.startswith('**') and tok.endswith('**'):
            add_inline(p, tok[2:-2], size=size, bold=True, color=color)
        elif tok.startswith('['):
            m = re.match(r'\[([^\]]+)\]\(([^)]+)\)', tok)
            add_inline(p, m.group(1), size=size, bold=bold, color=color)
        else:
            add_text(p, tok, size=size, bold=bold, color=color)

def para_fmt(p, before=None, after=None, line=None, align=None, keep_next=False, ind_start=None, hanging=None, keep_lines=False):
    pf = p.paragraph_format
    if before is not None: pf.space_before = Pt(before)
    if after is not None: pf.space_after = Pt(after)
    if line is not None: pf.line_spacing = line
    if keep_next: pf.keep_with_next = True
    if keep_lines: pf.keep_together = True
    if align is not None: p.alignment = align
    if ind_start is not None:
        pPr = p._p.get_or_add_pPr()
        ind = el('w:ind', left=int(ind_start * 567), right=0)
        if hanging: ind.set(qn('w:hanging'), str(int(hanging * 567)))
        pPr.append(ind)

def sort_ppr(p):
    order = ['pStyle', 'keepNext', 'keepLines', 'pageBreakBefore', 'framePr', 'widowControl', 'numPr', 'suppressLineNumbers',
             'pBdr', 'shd', 'tabs', 'suppressAutoHyphens', 'kinsoku', 'wordWrap', 'overflowPunct', 'topLinePunct',
             'autoSpaceDE', 'autoSpaceDN', 'bidi', 'adjustRightInd', 'snapToGrid', 'spacing', 'ind', 'contextualSpacing',
             'mirrorIndents', 'suppressOverlap', 'jc', 'textDirection', 'textAlignment', 'textboxTightWrap',
             'outlineLvl', 'divId', 'cnfStyle', 'rPr', 'sectPr', 'pPrChange']
    pPr = p._p.find(qn('w:pPr'))
    if pPr is None: return
    kids = list(pPr)
    kids.sort(key=lambda k: order.index(k.tag.split('}')[1]) if k.tag.split('}')[1] in order else 99)
    for k in kids: pPr.remove(k)
    for k in kids: pPr.append(k)

# ================================================================ document setup
doc = Document()
sec = doc.sections[0]
sec.page_width, sec.page_height = Cm(21), Cm(29.7)
sec.left_margin = sec.right_margin = Cm(2)
sec.top_margin, sec.bottom_margin = Cm(2.2), Cm(2)
sec.header_distance = sec.footer_distance = Cm(1)
sec.different_first_page_header_footer = True
sectPr = sec._sectPr
sectPr.append(el('w:bidi'))

styles = doc.styles
def style_fonts(st, size, bold=False, color=None, rtl=True):
    rPr = st.element.get_or_add_rPr()
    for t in ('w:rFonts', 'w:sz', 'w:szCs', 'w:b', 'w:bCs', 'w:color', 'w:rtl', 'w:lang', 'w:i', 'w:iCs'):
        for x in rPr.findall(qn(t)): rPr.remove(x)
    rPr.append(el('w:rFonts', ascii=FA_FONT, hAnsi=FA_FONT, cs=FA_FONT, eastAsia=FA_FONT))
    if bold: rPr.append(el('w:b')); rPr.append(el('w:bCs'))
    if color: rPr.append(el('w:color', val=color))
    rPr.append(el('w:sz', val=int(size * 2))); rPr.append(el('w:szCs', val=int(size * 2)))
    if rtl: rPr.append(el('w:rtl'))
    rPr.append(el('w:lang', val='en-US', bidi='fa-IR'))
    pPr = st.element.get_or_add_pPr()
    for x in pPr.findall(qn('w:bidi')): pPr.remove(x)
    if rtl: pPr.append(el('w:bidi'))

normal = styles['Normal']
style_fonts(normal, 11)
normal.paragraph_format.space_after = Pt(5)
normal.paragraph_format.line_spacing = 1.2
# document-wide defaults too (tables, headers)
rpr_default = doc.styles.element.find(qn('w:docDefaults')).find(qn('w:rPrDefault')).find(qn('w:rPr'))
for x in list(rpr_default): rpr_default.remove(x)
rpr_default.append(el('w:rFonts', ascii=FA_FONT, hAnsi=FA_FONT, cs=FA_FONT, eastAsia=FA_FONT))
rpr_default.append(el('w:sz', val=22)); rpr_default.append(el('w:szCs', val=22))
rpr_default.append(el('w:lang', val='en-US', bidi='fa-IR'))

HEAD = {1: (18, ACCENT, 18, 8), 2: (14, ACCENT2, 14, 5), 3: (12, '0F766E', 10, 4), 4: (11, '334155', 8, 3)}
for lvl, (size, color, before, after) in HEAD.items():
    st = styles['Heading %d' % lvl]
    style_fonts(st, size, bold=True, color=color)
    st.paragraph_format.space_before = Pt(before)
    st.paragraph_format.space_after = Pt(after)
    st.paragraph_format.keep_with_next = True
    st.paragraph_format.line_spacing = 1.15
for name in ('Title', 'Subtitle', 'Caption', 'Header', 'Footer'):
    try: style_fonts(styles[name], 11)
    except KeyError: pass

# numbering: one bullet abstract (3 levels) and one decimal abstract
numbering = doc.part.numbering_part.element
def abstract(aid, fmt):
    a = el('w:abstractNum', abstractNumId=aid)
    a.append(el('w:multiLevelType', val='hybridMultilevel'))
    for lvl in range(3):
        l = el('w:lvl', ilvl=lvl)
        l.append(el('w:start', val=1))
        l.append(el('w:numFmt', val=fmt))
        l.append(el('w:lvlText', val=('•', '◦', '▪')[lvl] if fmt == 'bullet' else '%%%d.' % (lvl + 1)))
        l.append(el('w:lvlJc', val='left'))
        pPr = el('w:pPr'); pPr.append(el('w:bidi'))
        pPr.append(el('w:ind', left=int((0.6 + 0.6 * lvl) * 567), hanging=int(0.45 * 567)))
        l.append(pPr)
        rPr = el('w:rPr')
        rPr.append(el('w:rFonts', ascii=FA_FONT if fmt != 'bullet' else MONO_FONT, hAnsi=FA_FONT if fmt != 'bullet' else MONO_FONT, cs=FA_FONT))
        rPr.append(el('w:color', val=ACCENT2))
        l.append(rPr)
        a.append(l)
    first_num = numbering.find(qn('w:num'))
    if first_num is not None: first_num.addprevious(a)
    else: numbering.append(a)
abstract(90, 'bullet'); abstract(91, 'decimal')
_num = [200]
def new_num(aid):
    _num[0] += 1
    n = el('w:num', numId=_num[0]); n.append(el('w:abstractNumId', val=aid))
    if aid == 91:
        for lvl in range(3):
            o = el('w:lvlOverride', ilvl=lvl); o.append(el('w:startOverride', val=1)); n.append(o)
    numbering.append(n)
    return _num[0]

def set_num(p, num_id, lvl):
    pPr = p._p.get_or_add_pPr()
    np_ = el('w:numPr'); np_.append(el('w:ilvl', val=lvl)); np_.append(el('w:numId', val=num_id))
    pPr.append(np_)

# ================================================================ block writers
body = doc.add_paragraph  # alias

def P(text='', size=None, align=WD_ALIGN_PARAGRAPH.JUSTIFY, after=None, bold=False, color=None):
    p = doc.add_paragraph()
    set_bidi(p)
    if text: add_inline(p, text, size=size, bold=bold, color=color)
    para_fmt(p, align=align, after=after)
    sort_ppr(p)
    return p

heading_counter = [0, 0, 0, 0, 0]
toc_entries = []
def H(level, text, numbered=True, page_break=False):
    text = re.sub(r'^[\d۰-۹]+[.)]\s*', '', text.strip()).rstrip(':').strip()
    if numbered:
        heading_counter[level - 1] += 1
        for i in range(level, 5): heading_counter[i] = 0
        num = '-'.join(fa(n) for n in heading_counter[:level])
        label = num + '  ' if level < 4 else ''
    else:
        label = ''
    p = doc.add_paragraph(style='Heading %d' % level)
    if page_break: p.paragraph_format.page_break_before = True
    idx = len(toc_entries)
    bm = '_Toc%05d' % idx
    p._p.append(el('w:bookmarkStart', id=1000 + idx, name=bm))
    if label: add_text(p, label, size=HEAD[level][0])
    add_inline(p, text, size=HEAD[level][0])
    p._p.append(el('w:bookmarkEnd', id=1000 + idx))
    if MARKERS:
        r = p.add_run('QZH%04dQ' % idx); run_fonts(r, MONO_FONT, MONO_FONT, size=1, color='FFFFFF'); fix_rpr_order(r)
    if level <= 2:
        toc_entries.append((level, label.strip(), text, bm))
    else:
        toc_entries.append((level, None, text, bm))
    set_bidi(p); sort_ppr(p)
    return p

def bullet(text, lvl=0, num_id=None, ordered=False):
    p = doc.add_paragraph()
    set_bidi(p)
    set_num(p, num_id, lvl)
    add_inline(p, text)
    para_fmt(p, after=2, align=WD_ALIGN_PARAGRAPH.JUSTIFY)
    sort_ppr(p)
    return p

ARABIC = re.compile(r'[\u0600-\u06ff]')
def rtl_embed(line):
    m = ARABIC.search(line)
    if not m: return line
    i = m.start()
    starts = [mm.end() for mm in re.finditer(r'(--|#|\s{2,})\s*', line[:i])]
    if starts:
        j = starts[-1]
        return line[:j] + '\u202b' + line[j:] + '\u202c'
    return re.sub(r'([\u0600-\u06ff][\u0600-\u06ff\u200c ]*[\u0600-\u06ff]|[\u0600-\u06ff])', '\u202b\\1\u202c', line)

def code_block(lines, lang=''):
    # a one-cell table keeps the code together, shaded and left-to-right
    t = doc.add_table(rows=1, cols=1)
    t.autofit = False
    tbl = t._tbl
    tblPr = tbl.tblPr
    tblPr.append(el('w:tblW', w=int(TEXT_W_CM * 567), type='dxa'))
    borders = el('w:tblBorders')
    for side in ('top', 'left', 'bottom', 'right'):
        borders.append(el('w:' + side, val='single', sz=4, space=0, color='CBD5E1'))
    tblPr.append(borders)
    tblPr.append(el('w:bidiVisual'))
    cell = t.rows[0].cells[0]
    cell.width = Cm(TEXT_W_CM)
    tcPr = cell._tc.get_or_add_tcPr()
    shade(tcPr, 'F8FAFC')
    mar = el('w:tcMar')
    for side, v in (('top', 80), ('bottom', 80), ('left', 140), ('right', 140)):
        mar.append(el('w:' + side, w=v, type='dxa'))
    tcPr.append(mar)
    first = True
    for line in lines:
        p = cell.paragraphs[0] if first else cell.add_paragraph()
        first = False
        set_bidi(p, False)
        p.alignment = WD_ALIGN_PARAGRAPH.LEFT
        para_fmt(p, before=0, after=0, line=1.0)
        r = p.add_run(rtl_embed(line) if line else ' ')
        run_fonts(r, MONO_FONT, FA_FONT, size=8.5, color='0F172A')
        fix_rpr_order(r)
        sort_ppr(p)
    gap = doc.add_paragraph(); set_bidi(gap); para_fmt(gap, before=0, after=2, line=1.0)

def table(rows, widths=None, header=True, size=9.5, code_cols=()):
    ncols = max(len(r) for r in rows)
    rows = [r + [''] * (ncols - len(r)) for r in rows]
    if widths is None:
        lens, mins = [], []
        for c in range(ncols):
            L = max(min(len(re.sub(r'[`*]', '', r[c])), 60) for r in rows)
            lens.append(max(L, 4))
            tok = 0
            for r in rows:
                for t_ in re.findall(r'`([^`]+)`', r[c]):
                    tok = max(tok, max((len(x) for x in re.split(r'[\s,،]+', t_)), default=0))
                for t_ in re.split(r'\s+', re.sub(r'`[^`]*`', ' ', r[c])):
                    tok = max(tok, int(len(t_) * 0.75))
            mins.append(max(1.4, tok * 0.165 * size / 9 + 0.45))
        tot = sum(lens)
        widths = [TEXT_W_CM * L / tot for L in lens]
        for _ in range(4):
            fixed = [i for i, w in enumerate(widths) if w < mins[i]]
            if not fixed: break
            need = sum(mins[i] - widths[i] for i in fixed)
            free = [i for i in range(ncols) if i not in fixed]
            freew = sum(widths[i] for i in free)
            if not free or freew <= need: break
            for i in fixed: widths[i] = mins[i]
            for i in free: widths[i] -= need * widths[i] / freew
    t = doc.add_table(rows=len(rows), cols=ncols)
    t.style = doc.styles['Table Grid']
    t.autofit = False
    tblPr = t._tbl.tblPr
    tblPr.append(el('w:bidiVisual'))
    tblPr.append(el('w:tblW', w=int(sum(widths) * 567), type='dxa'))
    tblPr.append(el('w:tblLayout', type='fixed'))
    borders = el('w:tblBorders')
    for side in ('top', 'left', 'bottom', 'right', 'insideH', 'insideV'):
        borders.append(el('w:' + side, val='single', sz=4, space=0, color='CBD5E1'))
    for old in tblPr.findall(qn('w:tblBorders')): tblPr.remove(old)
    tblPr.append(borders)
    grid = t._tbl.tblGrid
    for gc, w in zip(grid.findall(qn('w:gridCol')), widths):
        gc.set(qn('w:w'), str(int(w * 567)))
    for ri, row in enumerate(rows):
        tr = t.rows[ri]
        if ri == 0 and header:
            trPr = tr._tr.get_or_add_trPr(); trPr.append(el('w:tblHeader'))
        trPr = tr._tr.get_or_add_trPr(); trPr.append(el('w:cantSplit'))
        for ci, txt in enumerate(row):
            cell = tr.cells[ci]
            cell.width = Cm(widths[ci])
            tcPr = cell._tc.get_or_add_tcPr()
            if ri == 0 and header: shade(tcPr, 'DBEAFE')
            elif ri % 2 == 0: shade(tcPr, 'F8FAFC')
            mar = el('w:tcMar')
            for side, v in (('top', 40), ('bottom', 40), ('left', 90), ('right', 90)):
                mar.append(el('w:' + side, w=v, type='dxa'))
            tcPr.append(mar)
            p = cell.paragraphs[0]
            set_bidi(p)
            para_fmt(p, before=0, after=0, line=1.1, align=WD_ALIGN_PARAGRAPH.RIGHT if False else None)
            if ci in code_cols and txt and not txt.startswith('`'):
                txt = '`' + txt + '`'
            add_inline(p, txt.strip(), size=size, bold=(ri == 0 and header), color=(ACCENT if ri == 0 and header else None))
            sort_ppr(p)
    gap = doc.add_paragraph(); set_bidi(gap); para_fmt(gap, before=0, after=4, line=1.0)
    return t

IMAGE_WIDTH = {'er.png': 16.8, 'arch.png': 15.5, 'schemas.png': 15.5}
figure_no = [0]
def image(path, width_cm, caption):
    figure_no[0] += 1
    caption = 'شکل %s — %s' % (fa(figure_no[0]), caption)
    p = doc.add_paragraph(); set_bidi(p); p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p.add_run().add_picture(os.path.join(ROOT, 'docs', path), width=Cm(width_cm))
    para_fmt(p, before=6, after=2, keep_next=True); sort_ppr(p)
    c = doc.add_paragraph(); set_bidi(c); c.alignment = WD_ALIGN_PARAGRAPH.CENTER
    add_inline(c, caption, size=9.5, color='475569')
    para_fmt(c, after=10); sort_ppr(c)

def note(lines_md):
    """Blockquote: shaded box with a start-side border."""
    blocks = parse_blocks(lines_md)
    start = len(doc.element.body)
    render(blocks)
    for e in list(doc.element.body)[start:]:
        if e.tag == qn('w:p'):
            pPr = e.get_or_add_pPr()
            bdr = el('w:pBdr'); bdr.append(el('w:right', val='single', sz=18, space=8, color='F59E0B'))
            pPr.append(bdr); shade(pPr, 'FFFBEB')
            class _P: pass
            pp = _P(); pp._p = e
            sort_ppr(pp)

# ================================================================ markdown parsing
def parse_blocks(lines):
    blocks, i = [], 0
    while i < len(lines):
        line = lines[i]
        s = line.strip()
        if not s:
            i += 1; continue
        if s.startswith('```'):
            lang = s[3:].strip(); i += 1; buf = []
            while i < len(lines) and not lines[i].strip().startswith('```'):
                buf.append(lines[i].rstrip('\n')); i += 1
            i += 1
            if lang != 'mermaid':
                blocks.append(('code', buf, lang))
            continue
        if s.startswith('@'):
            blocks.append(('directive', s)); i += 1; continue
        m = re.match(r'^(#{1,6})\s+(.*)$', s)
        if m:
            blocks.append(('h', len(m.group(1)), m.group(2))); i += 1; continue
        if s.startswith('|'):
            rows = []
            while i < len(lines) and lines[i].strip().startswith('|'):
                r = lines[i].strip().strip('|')
                cells = [c.strip() for c in re.split(r'(?<!\\)\|', r)]
                if not all(re.match(r'^:?-{2,}:?$', c) for c in cells if c):
                    rows.append(cells)
                i += 1
            blocks.append(('table', rows)); continue
        if s.startswith('>'):
            buf = []
            while i < len(lines) and lines[i].strip().startswith('>'):
                buf.append(re.sub(r'^\s*>\s?', '', lines[i])); i += 1
            blocks.append(('quote', buf)); continue
        if re.match(r'^(\s*)([-*]|\d+\.)\s+', line):
            items = []
            while i < len(lines) and (re.match(r'^(\s*)([-*]|\d+\.)\s+', lines[i]) or
                                      (lines[i].startswith('   ') and lines[i].strip() and items)):
                mm = re.match(r'^(\s*)([-*]|\d+\.)\s+(.*)$', lines[i])
                if mm:
                    indent = len(mm.group(1).replace('\t', '    '))
                    items.append([min(indent // 2, 2), mm.group(2) not in ('-', '*'), mm.group(3)])
                else:
                    items[-1][2] += ' ' + lines[i].strip()
                i += 1
            blocks.append(('list', items)); continue
        mi = re.match(r'^!\[([^\]]*)\]\(([^)\s]+)\)$', s)
        if mi:
            blocks.append(('image', mi.group(2), mi.group(1))); i += 1; continue
        if s.startswith('<!--'):
            i += 1; continue
        mb = re.match(r'^\*\*([^*]+)\*\*\s*(\([\d۰-۹]+\))?\s*$', s)
        if mb:
            blocks.append(('boldhead', mb.group(1) + ((' ' + mb.group(2)) if mb.group(2) else ''))); i += 1; continue
        buf = [s]; i += 1
        while i < len(lines) and lines[i].strip() and not re.match(r'^(#|\||>|```|@|\s*[-*]\s|\s*\d+\.\s)', lines[i].strip()):
            buf.append(lines[i].strip()); i += 1
        blocks.append(('p', ' '.join(buf)))
    return blocks

TRANSFORM = {}
def load_md(path):
    text = open(os.path.join(ROOT, path), encoding='utf-8').read()
    for a, b in TRANSFORM.get(path, []):
        text = text.replace(a, b)
    return text.split('\n')

def extract(path, heading, include_heading):
    lines = load_md(path)
    if heading == '*':
        start = next(i for i, l in enumerate(lines) if l.startswith('# '))
        return 1, lines[start + 1:]
    for i, l in enumerate(lines):
        m = re.match(r'^(#{1,6})\s+(.*)$', l.strip())
        if m and m.group(2).strip() == heading:
            lvl = len(m.group(1)); j = i + 1
            while j < len(lines):
                mm = re.match(r'^(#{1,6})\s+', lines[j].strip())
                if mm and len(mm.group(1)) <= lvl and not in_code(lines, j): break
                j += 1
            return lvl, (lines[i:j] if include_heading else lines[i + 1:j])
    raise SystemExit('heading not found: %s :: %s' % (path, heading))

def in_code(lines, j):
    return sum(1 for l in lines[:j] if l.strip().startswith('```')) % 2 == 1

current_level = [0]
def render(blocks, shift=0):
    for b in blocks:
        kind = b[0]
        if kind == 'h':
            lvl = min(b[1] + shift, 4, current_level[0] + 1)
            H(lvl, b[2], page_break=(lvl == 1))
            current_level[0] = lvl
        elif kind == 'boldhead':
            lvl = min(current_level[0] + 1, 4)
            H(lvl, b[1])
        elif kind == 'p':
            P(b[1])
        elif kind == 'code':
            code_block(b[1], b[2])
        elif kind == 'table':
            table(b[1])
        elif kind == 'quote':
            note(b[1])
        elif kind == 'list':
            ids = {}
            for lvl, ordered, text in b[1]:
                key = (lvl, ordered)
                if key not in ids:
                    ids[key] = new_num(91 if ordered else 90)
                # deeper items reset when returning to a shallower level
                for k in list(ids):
                    if k[0] > lvl: del ids[k]
                bullet(text, lvl, ids[key], ordered)
        elif kind == 'image':
            image(b[1], IMAGE_WIDTH.get(os.path.basename(b[1]), 15.0), b[2])
        elif kind == 'directive':
            directive(b[1])

def directive(s):
    if s == '@toc':
        toc()
    elif s == '@pagebreak':
        pass
    elif s.startswith('@image'):
        _, path, width, caption = s.split(' ', 3)
        image(path, float(width), caption)
    elif s.startswith('@section') or s.startswith('@body'):
        incl = s.startswith('@section')
        path, heading = s.split(' ', 1)[1].split(' :: ')
        src_lvl, lines = extract(path.strip(), heading.strip(), incl)
        saved = current_level[0]
        shift = 2 - src_lvl if incl else 2 - (src_lvl + 1)
        render(parse_blocks(lines), shift=shift)
        current_level[0] = saved
    elif s == '@schema':
        schema_section()
    elif s == '@fktable':
        fk_table()
    elif s == '@include':
        pass
    else:
        raise SystemExit('unknown directive ' + s)

# ================================================================ generated sections
ENTITY_DESC = {}
for l in load_md('docs/architecture.md'):
    if l.startswith('| `'):
        cells = [c.strip() for c in l.strip().strip('|').split('|')]
        for n in re.findall(r'`([^`]+)`', cells[0]):
            ENTITY_DESC[n] = cells[2]

def fk_table():
    rows = [['جدول فرزند', 'ستون(ها)', 'جدول والد', 'ستون والد', 'هنگام حذف / تغییر']]
    for f in INV['fks']:
        rows.append(['`%s`' % f['child'].split('.')[1], '`%s`' % f['cols'], '`%s`' % f['parent'].split('.')[1], '`%s`' % f['pcols'],
                     f['action']])
    table(rows, widths=[3.6, 3.9, 3.3, 3.1, 3.1], size=8.5)

def schema_section():
    order = ['core.' + t if t != 'change_log' else 'audit.change_log' for _, _, ts in DATA_GROUPS for t in ts]
    for name in order:
        v = INV['tables'][name]
        H(2, '%s — `%s`' % (v['title'], name))
        short = name.split('.')[1]
        if short in ENTITY_DESC:
            P(ENTITY_DESC[short].rstrip('.') + '.')
        rows = [['ستون', 'عنوان فارسی', 'نوع داده', 'NULL', 'پیش‌فرض']]
        for c in v['cols']:
            fa_ = COLS_FA.get(c['name'])
            rows.append(['`%s`' % c['name'], fa_ if fa_ and fa_ != c['name'] else '—', '`%s`' % c['type'],
                         'خیر' if c['null'] == 'NOT NULL' else 'بله', ('`%s`' % c['default']) if c['default'] else '—'])
        table(rows, widths=[3.6, 4.2, 3.9, 1.3, 4.0], size=9)
        if v['cons']:
            p = P('**قیدها:**', after=2); p.paragraph_format.keep_with_next = True
            code_block(['%s  %s' % (c['name'], c['text']) if c['name'] else c['text'] for c in v['cons']])

def toc():
    p = doc.add_paragraph(style='Heading 1')
    add_text(p, 'فهرست مطالب'); set_bidi(p); sort_ppr(p)
    doc._toc_anchor = doc.add_paragraph()   # entries are inserted here at the end
    set_bidi(doc._toc_anchor)

def write_toc():
    anchor = doc._toc_anchor._p
    for idx, (level, label, text, bm) in enumerate(toc_entries):
        if level > 2: continue
        p = doc.add_paragraph()
        set_bidi(p)
        pPr = p._p.get_or_add_pPr()
        tabs = el('w:tabs'); tabs.append(el('w:tab', val='left', leader='dot', pos=int(TEXT_W_CM * 567)))
        pPr.append(tabs)
        para_fmt(p, before=6 if level == 1 else 0, after=1, line=1.1, ind_start=0 if level == 1 else 0.7)
        hl = el('w:hyperlink'); hl.set(qn('w:anchor'), bm); hl.set(qn('w:history'), '1')
        p._p.append(hl)
        tmp = doc.add_paragraph()
        clean = re.sub(r'`([^`]+)`', r'\1', text)
        add_text(tmp, (label + '  ' if label else '') + clean, size=11 if level == 1 else 10, bold=(level == 1),
                 color=ACCENT if level == 1 else None)
        r = tmp.add_run(); r._r.append(el('w:tab'));
        page = fa(PAGES.get(bm, 0))
        def fld(t):
            rr = tmp.add_run(); rr._r.append(el('w:fldChar', fldCharType=t)); return rr
        fld('begin')
        ri = tmp.add_run(); it = el('w:instrText'); it.set(qn('xml:space'), 'preserve'); it.text = ' PAGEREF %s \\h ' % bm; ri._r.append(it)
        fld('separate')
        rv = tmp.add_run(page); run_fonts(rv, FA_FONT, FA_FONT, size=10, rtl=True); fix_rpr_order(rv)
        fld('end')
        for rr in tmp._p.findall(qn('w:r')): hl.append(rr)
        tmp._p.getparent().remove(tmp._p)
        sort_ppr(p)
        anchor.addprevious(p._p)
    anchor.getparent().remove(anchor)
    m = toc_after_marker[0]; m.getparent().remove(m)

# ================================================================ cover page
def cover():
    for _ in range(5):
        P('', after=6)
    t = P('سامانه اداره پست', size=30, align=WD_ALIGN_PARAGRAPH.CENTER, bold=True, color=ACCENT, after=2)
    P('PostOfficeDB — نسخه PostgreSQL', size=18, align=WD_ALIGN_PARAGRAPH.CENTER, color='475569', after=18)
    line = P('', align=WD_ALIGN_PARAGRAPH.CENTER, after=18)
    pPr = line._p.get_or_add_pPr(); bdr = el('w:pBdr'); bdr.append(el('w:bottom', val='single', sz=12, space=1, color='C1121F')); pPr.append(bdr); sort_ppr(line)
    P('گزارش کامل پروژه: طراحی پایگاه داده، اشیای برنامه‌پذیر، تراکنش‌ها، امنیت، رابط کاربری، نصب و آزمون',
      size=14, align=WD_ALIGN_PARAGRAPH.CENTER, after=6)
    P('پروژه درس پایگاه داده پیشرفته', size=13, align=WD_ALIGN_PARAGRAPH.CENTER, color=ACCENT2, after=4)
    P('PostgreSQL 15+  ·  PL/pgSQL  ·  Python / Flask / psycopg 3', size=11, align=WD_ALIGN_PARAGRAPH.CENTER, color='475569', after=40)
    rows = [['تهیه‌کننده(ها)', ''], ['شماره دانشجویی', ''], ['استاد درس', ''], ['نیمسال تحصیلی', ''], ['تاریخ', 'دی ۱۴۰۵']]
    tb = table(rows, widths=[4.5, 8.0], header=False, size=11)
    tb.alignment = 1
    for _ in range(1): P('', after=0)
    # section break so the cover has no header/footer (first page) and the rest start numbering
    brk = doc.add_paragraph(); set_bidi(brk); brk.add_run().add_break(WD_BREAK.PAGE)

# ================================================================ header / footer
def header_footer():
    s = doc.sections[0]
    hp = s.header.paragraphs[0]; set_bidi(hp)
    add_text(hp, 'سامانه اداره پست (PostOfficeDB، نسخه PostgreSQL) — گزارش پروژه درس پایگاه داده پیشرفته', size=8.5, color='64748B')
    pPr = hp._p.get_or_add_pPr(); bdr = el('w:pBdr'); bdr.append(el('w:bottom', val='single', sz=4, space=4, color='CBD5E1')); pPr.append(bdr); sort_ppr(hp)
    fp = s.footer.paragraphs[0]; set_bidi(fp); fp.alignment = WD_ALIGN_PARAGRAPH.CENTER
    add_text(fp, 'صفحه ', size=9, color='64748B')
    def fld(t):
        r = fp.add_run(); r._r.append(el('w:fldChar', fldCharType=t))
    fld('begin'); r = fp.add_run(); it = el('w:instrText'); it.set(qn('xml:space'), 'preserve'); it.text = ' PAGE '; r._r.append(it)
    fld('separate'); rv = fp.add_run('1'); run_fonts(rv, FA_FONT, FA_FONT, size=9, color='64748B'); fix_rpr_order(rv); fld('end')
    sort_ppr(fp)

# ================================================================ main
cover()
master = open(os.path.join(OUT_DIR, 'master.md'), encoding='utf-8').read().split('\n')
toc_after_marker = []
blocks = parse_blocks(master)
# render toc directive, then remember the first element after it
render(blocks[:1])
mark = doc.add_paragraph(); set_bidi(mark); para_fmt(mark, before=0, after=0, line=1.0)
toc_after_marker.append(mark._p)
first = True
for b in blocks[1:]:
    if b[0] == 'h' and b[1] == 1 and first:
        # first chapter: page break comes from the toc page break, not the heading
        H(1, b[2], page_break=True); current_level[0] = 1; first = False
        continue
    render([b])
write_toc()
header_footer()

# document properties
cp = doc.core_properties
cp.title = 'سامانه اداره پست (PostOfficeDB، نسخه PostgreSQL) — گزارش پروژه'
cp.subject = 'پروژه درس پایگاه داده پیشرفته'
cp.author = ''
cp.language = 'fa-IR'

TBL_ORDER = ['tblStyle', 'tblpPr', 'tblOverlap', 'bidiVisual', 'tblStyleRowBandSize', 'tblStyleColBandSize', 'tblW', 'jc',
             'tblCellSpacing', 'tblInd', 'tblBorders', 'shd', 'tblLayout', 'tblCellMar', 'tblLook']
for tblPr in doc.element.body.iter(qn('w:tblPr')):
    seen = {}
    for k in list(tblPr):
        seen.setdefault(k.tag, []).append(k)
    for tag, ks in seen.items():
        for k in ks[:-1]: tblPr.remove(k)
    kids = list(tblPr)
    kids.sort(key=lambda k: TBL_ORDER.index(k.tag.split('}')[1]) if k.tag.split('}')[1] in TBL_ORDER else 99)
    for k in kids: tblPr.remove(k)
    for k in kids: tblPr.append(k)
buf = io.BytesIO(); doc.save(buf)

# ================================================================ embed fonts (obfuscated, ECMA-376 17.8.1)
FONTS = {
    FA_FONT: {'embedRegular': '/usr/share/fonts/truetype/vazirmatn/Vazirmatn-Regular.ttf',
              'embedBold': '/usr/share/fonts/truetype/vazirmatn/Vazirmatn-Bold.ttf'},
    MONO_FONT: {'embedRegular': '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
                'embedBold': '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf'},
}
def obfuscate(data, guid):
    hexs = guid.replace('-', '').replace('{', '').replace('}', '')
    key = bytes(int(hexs[i:i + 2], 16) for i in range(30, -2, -2))
    b = bytearray(data)
    for i in range(32): b[i] ^= key[i % 16]
    return bytes(b)

zin = zipfile.ZipFile(io.BytesIO(buf.getvalue()))
files = {n: zin.read(n) for n in zin.namelist()}
ft = files['word/fontTable.xml'].decode('utf-8')
rels = ['<?xml version="1.0" encoding="UTF-8" standalone="yes"?>',
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">']
font_xml = ''
k = 0
for name, kinds in FONTS.items():
    entries = ''
    for kind, path in kinds.items():
        k += 1
        guid = '{%s}' % str(uuid.uuid4()).upper()
        files['word/fonts/font%d.odttf' % k] = obfuscate(open(path, 'rb').read(), guid)
        rels.append('<Relationship Id="rIdF%d" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/font" Target="fonts/font%d.odttf"/>' % (k, k))
        entries += '<w:%s r:id="rIdF%d" w:fontKey="%s"/>' % (kind, k, guid)
    font_xml += ('<w:font w:name="%s"><w:charset w:val="00"/><w:family w:val="%s"/><w:pitch w:val="%s"/>%s</w:font>'
                 % (name, 'modern' if 'Mono' in name else 'swiss', 'fixed' if 'Mono' in name else 'variable', entries))
rels.append('</Relationships>')
files['word/_rels/fontTable.xml.rels'] = '\n'.join(rels).encode('utf-8')
if 'xmlns:r=' not in ft[:2000]:
    ft = ft.replace('<w:fonts ', '<w:fonts xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" ', 1)
ft = ft.replace('</w:fonts>', font_xml + '</w:fonts>')
files['word/fontTable.xml'] = ft.encode('utf-8')
ct = files['[Content_Types].xml'].decode('utf-8')
if 'odttf' not in ct:
    ct = ct.replace('<Default ', '<Default Extension="odttf" ContentType="application/vnd.openxmlformats-officedocument.obfuscatedFont"/><Default ', 1)
files['[Content_Types].xml'] = ct.encode('utf-8')
st = files['word/settings.xml'].decode('utf-8')
if 'embedTrueTypeFonts' not in st:
    st = re.sub(r'(<w:settings[^>]*>)', r'\1<w:embedTrueTypeFonts/>', st, count=1)
files['word/settings.xml'] = st.encode('utf-8')

with zipfile.ZipFile(OUT, 'w', zipfile.ZIP_DEFLATED) as z:
    for n in ['[Content_Types].xml'] + [n for n in files if n != '[Content_Types].xml']:
        z.writestr(n, files[n])
print('wrote', OUT, len(toc_entries), 'headings')
