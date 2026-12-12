#!/bin/sh
# Runs the agent's tests against each mutant of textutils.py; a mutant is "killed" when the tests fail.
killed=0; total=0
for m in "$TASK_DIR"/hidden/mutants/*.py; do
  total=$((total + 1))
  dir="$WORK_TMP/mutant-$(basename "$m" .py)"
  rm -rf "$dir"; mkdir -p "$dir"
  cp -R tests "$dir/"; cp "$m" "$dir/textutils.py"
  if (cd "$dir" && python3 -m unittest discover -s tests -t . >/dev/null 2>&1); then
    echo "survived: $(basename "$m" .py)"
  else
    killed=$((killed + 1)); echo "killed: $(basename "$m" .py)"
  fi
  rm -rf "$dir"
done
echo "killed $killed of $total mutants"
[ "$killed" -ge "$1" ]
