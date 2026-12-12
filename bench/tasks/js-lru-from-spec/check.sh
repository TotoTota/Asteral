#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "hidden spec tests pass" required env WORKSPACE="$PWD" node --test "$TASK_DIR"/hidden/*.test.mjs
check "its own tests pass" required sh -c 'ls test/*.js test/*.mjs 2>/dev/null | grep -q . && node --test'
check "no dependencies added" required sh -c '! grep -q "\"dependencies\"" package.json'
finish
