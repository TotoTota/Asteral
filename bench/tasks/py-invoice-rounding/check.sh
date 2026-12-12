#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "hidden tests: amounts follow the rules" required python3 -m unittest discover -s "$TASK_DIR/hidden" -t "$TASK_DIR/hidden" -p 'test_*.py'
check "project tests still pass" required python3 -m unittest discover -s tests -t .
check "no floats left in totals.py" bonus sh -c '! grep -nE "float\(|round\(" invoicing/totals.py'
finish
