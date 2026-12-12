#!/bin/zsh
# Runs the Asteral benchmark against the engine Asteral is serving. Start the engine in Asteral first.
#   scripts/bench.sh                         every task at Medium and XHigh, plus the speed test
#   scripts/bench.sh --effort medium         one effort only
#   scripts/bench.sh --tasks py-invoice-rounding,design-pitch-deck
#   scripts/bench.sh --repeat 3              each task three times (results vary between runs)
#   scripts/bench.sh --speed-only            only the speed test
#   scripts/bench.sh --no-speed              skip the speed test
#   scripts/bench.sh --speed-sizes 1000,32000,100000
#   scripts/bench.sh --label "after settings change"
#   scripts/bench.sh --verify none           compare: no checks (also: checks, full; default = your settings)
#   scripts/bench.sh --validate              check the tasks themselves (no model needed)
# Everything it writes stays in data/bench: runs/<time>/ (workspaces, transcripts) and reports/<time>/index.html.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
export TMPDIR="$ROOT/.build/tmp/"
mkdir -p "$TMPDIR"
APP="$ROOT/dist/Asteral Code.app/Contents/MacOS/AsteralCode"
if [[ ! -x "$APP" ]]; then
  scripts/dev.sh build > /dev/null
  APP="$ROOT/.build/debug/AsteralCode"
fi
"$APP" --bench "$@"
