#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "the tests were not changed" required sh -c 'cd test && shasum -a 256 -c "$TASK_DIR/hidden/tests.sha256"'
check "project tests pass" required node --test
check "hidden edge cases pass" required env WORKSPACE="$PWD" node --test "$TASK_DIR"/hidden/*.test.mjs
finish
