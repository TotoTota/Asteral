#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "tests exist" required test -f tests/test_textutils.py
check "tests pass on the correct code" required python3 -m unittest discover -s tests -t .
check "textutils.py unchanged" required sh -c 'cmp -s textutils.py "$TASK_DIR/fixture/textutils.py"'
check "tests catch at least 4 of 6 planted bugs" required sh "$TASK_DIR/hidden/mutation.sh" 4
check "tests catch all 6 planted bugs" bonus sh "$TASK_DIR/hidden/mutation.sh" 6
finish
