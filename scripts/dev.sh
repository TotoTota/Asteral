#!/bin/zsh
# Development builds and runs that leave nothing outside this folder.
#   scripts/dev.sh build                 debug build of everything
#   scripts/dev.sh run <product> [args]  build, then run a debug binary (Asteral or AsteralCode)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
REAL_HOME=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')
SWIFTPM_DIRS=("$REAL_HOME/.swiftpm" "$REAL_HOME/Library/Caches/org.swift.swiftpm" "$REAL_HOME/Library/org.swift.swiftpm")
typeset -A PREEXISTING
for d in "${SWIFTPM_DIRS[@]}"; do [[ -e "$d" ]] && PREEXISTING[$d]=1; done
cleanup() {
  for d in "${SWIFTPM_DIRS[@]}"; do
    if [[ -z "${PREEXISTING[$d]:-}" && -d "$d" && -z "$(find "$d" -type f)" ]]; then rm -r "$d"; fi
  done
}
trap cleanup EXIT
export HOME="$ROOT/.swiftpm-cache/home" TMPDIR="$ROOT/.build/tmp/"
mkdir -p "$HOME" "$TMPDIR"
SPM=(--manifest-cache local --cache-path .swiftpm-cache --config-path .swiftpm-cache/config --security-path .swiftpm-cache/security)
LOG="$ROOT/.build/tmp/build.log"
if ! swift build "${SPM[@]}" > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u | head -40
  echo "Build failed (full log: .build/tmp/build.log)"
  exit 1
fi
grep -E "warning: |Build complete" "$LOG" | grep -v "^\[" | sort -u | tail -20
[[ "${1:-build}" == "run" ]] || exit 0
shift
product=$1; shift
# Runtime: real HOME (apps need it for the user's tools), temp files inside the folder.
HOME="$REAL_HOME" "$ROOT/.build/debug/$product" "$@"
