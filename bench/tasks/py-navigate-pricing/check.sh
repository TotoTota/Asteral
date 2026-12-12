#!/bin/sh
. "$BENCH_LIB/check-lib.sh"
check "all four enterprise values changed, distractors kept" required python3 "$TASK_DIR/hidden/values.py"
check "nothing else changed" required python3 "$TASK_DIR/hidden/compare.py" "$TASK_DIR/fixture"
check "project tests pass" required python3 -m unittest discover -s tests -t .
check "final answer lists the changed files" bonus sh -c 'for f in tiers.py serializers.py plans.ts pricing.md; do grep -q "$f" "$ANSWER_FILE" || exit 1; done'
finish
