#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "hidden tests: due dates, sorting, overdue" required env WORKSPACE="$PWD" node --test "$TASK_DIR"/hidden/*.test.mjs
check "project tests still pass" required node --test
check "added tests for the new behaviour" bonus sh -c '[ "$(cat test/*.js test/*.mjs 2>/dev/null | grep -cE "(^|[^.])test\(")" -gt 1 ]'
finish
