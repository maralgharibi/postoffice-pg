#!/usr/bin/env bash
# Rebuilds the documentation from the SQL scripts:
#   docs/database_objects.md, docs/architecture.md, docs/transactions.md, docs/compliance.md,
#   docs/demo_scenario.md, docs/images/*.png and the report
#   docs/PostOfficeDB_PostgreSQL_Report.docx and .pdf
#
#   bash docs/build/build.sh
#
# Needs python3 with python-docx and Pillow (with libraqm), the Vazirmatn and DejaVu fonts,
# LibreOffice (soffice) and poppler-utils (pdfinfo, pdftotext). It does not touch the database.
# Two passes: the first PDF tells on which page each heading is, the second writes those page
# numbers into the table of contents.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCS="$(dirname "$HERE")"
OUT="$HERE/out"
NAME=PostOfficeDB_PostgreSQL_Report
mkdir -p "$OUT"

python3 "$HERE/inventory.py" >/dev/null
python3 "$HERE/gen_md.py"
python3 "$HERE/diagrams.py"

pdf() {   # pdf <docx>: convert with a private LibreOffice profile (no clash with a running instance)
    soffice -env:UserInstallation="file://$OUT/lo-profile" --headless --convert-to pdf --outdir "$OUT" "$1" >/dev/null 2>&1
}

python3 "$HERE/build.py" "$OUT/pass1.docx" --markers
pdf "$OUT/pass1.docx"
(cd "$OUT" && python3 "$HERE/pages.py" "$OUT/pass1.pdf")

python3 "$HERE/build.py" "$OUT/$NAME.docx" --pages "$OUT/pages.json"
pdf "$OUT/$NAME.docx"

cp "$OUT/$NAME.docx" "$OUT/$NAME.pdf" "$DOCS/"
echo "Written: docs/$NAME.docx, docs/$NAME.pdf ($(pdfinfo "$DOCS/$NAME.pdf" | sed -n 's/^Pages: *//p') pages)"
