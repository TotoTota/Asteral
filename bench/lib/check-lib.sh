# Helpers for check.sh scripts. Each check prints PASS/FAIL; required failures make the task fail.
# check "<name>" required|bonus <command…>
FAILED_REQUIRED=0
# Hidden Python checks import the workspace's modules.
export PYTHONPATH="$PWD${PYTHONPATH:+:$PYTHONPATH}"
export PYTHONDONTWRITEBYTECODE=1
check() {
  name=$1; kind=$2; shift 2
  if out=$("$@" 2>&1); then
    echo "PASS [$kind] $name"
  else
    echo "FAIL [$kind] $name"
    printf '%s\n' "$out" | tail -n 20 | sed 's/^/    /'
    [ "$kind" = required ] && FAILED_REQUIRED=1
  fi
  return 0
}
finish() { exit $FAILED_REQUIRED; }
