#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "reports.py is gone and the package has the four modules" required sh -c '[ ! -e reports.py ] && [ -f reports/__init__.py ] && [ -f reports/parsing.py ] && [ -f reports/aggregate.py ] && [ -f reports/render.py ]'
check "public API imports" required python3 -c 'from reports import build_report, parse_csv, summarize, render_text, render_markdown, render_html'
check "every output and error identical to the original" required python3 "$TASK_DIR/hidden/golden.py"
check "number formatting exists once" required sh -c '[ "$(cat reports/*.py | grep -c ",\.2f")" -le 1 ]'
check "totals row computed once" required sh -c '[ "$(cat reports/*.py | grep -cE "sum\((revenue|units)")" -le 2 ]'
check "project tests still pass" required python3 -m unittest discover -s tests -t .
finish
