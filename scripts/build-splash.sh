#!/bin/zsh
# Builds Splash 1.9.0 (incoai/splash, Apache-2.0) from source for Qwen4-35B-A3B. Never a prebuilt binary.
#
#   data/engines/src/splash/        source at tag 1.9.0 and its build tree (models and runtime stay in it)
#   data/engines/splash-1.9.0/      a link to the finished `splash` (what Asteral runs) and build.log
#
# Splash's Metal 4 kernels need Xcode 26.3 or later (the Command Line Tools have no Metal compiler; Xcode 26.2's
# default Metal toolchain can't compile them), Python 3.12-3.14 and macOS 26.4+. Its first start installs its Python
# packages with pip; Asteral points pip's cache and user base into data/engine-home/splash.
# HOME and TMPDIR stay inside the Asteral folder, as for the llama.cpp builds.
set -euo pipefail
ROOT=${ASTERAL_ROOT:-${0:A:h:h}}
TAG=1.9.0
COMMIT=5ec5eb710e54bbb0e46b0c96bffb87dfad9258bd   # tag 1.9.0, 2026-12-20
OUT="$ROOT/data/engines/splash-$TAG"
SRC="$ROOT/data/engines/src/splash"

SYS_TMP=$(getconf DARWIN_USER_TEMP_DIR)
[[ -e "$SYS_TMP/xcrun_db" ]] && XCRUN_DB_EXISTED=1 || XCRUN_DB_EXISTED=0
cleanup() { [[ $XCRUN_DB_EXISTED == 0 ]] && rm -f "$SYS_TMP/xcrun_db"; true; }
trap cleanup EXIT

# Requirements first, with what to install when one is missing.
if ! xcrun -f metal >/dev/null 2>&1; then
  echo "Splash needs Xcode 26.3 or later for its Metal kernels (only the Command Line Tools are installed)."
  echo "Install Xcode from the App Store, run: sudo xcode-select -s /Applications/Xcode.app, then build again."
  exit 2
fi
PY=""
for v in 3.14 3.13 3.12; do command -v "python$v" >/dev/null 2>&1 && { PY="python$v"; break; }; done
if [[ -z "$PY" ]]; then
  echo "Splash needs Python 3.12, 3.13 or 3.14 (this Mac has $(python3 --version 2>&1)). Install one, e.g. brew install python@3.13."
  exit 2
fi

export HOME="$ROOT/.swiftpm-cache/home" TMPDIR="$ROOT/.build/tmp/" GIT_CONFIG_NOSYSTEM=1
export PIP_CACHE_DIR="$ROOT/data/engine-home/splash/pip" PYTHONUSERBASE="$ROOT/data/engine-home/splash/python"
export PYTHONDONTWRITEBYTECODE=1 PYTHON="$PY"
mkdir -p "$HOME" "$TMPDIR" "$ROOT/data/engines/src" "$OUT"

if [[ ! -d "$SRC/.git" ]]; then
  echo "Fetching Splash $TAG…"
  git clone --quiet --filter=blob:none --no-checkout https://github.com/incoai/splash.git "$SRC"
fi
cd "$SRC"
git cat-file -e "$COMMIT^{commit}" 2>/dev/null || git fetch --quiet origin "refs/tags/$TAG:refs/tags/$TAG"
[[ $(git rev-parse HEAD 2>/dev/null) == "$COMMIT" ]] || git checkout --quiet --force --detach "$COMMIT"
[[ $(git rev-parse HEAD) == "$COMMIT" ]] || { echo "Wrong Splash commit"; exit 1; }

echo "Building Splash $TAG (this takes a while)…"
make -j "$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo 4)" > "$OUT/build.log" 2>&1 || {
  echo "The build failed; the last lines of $OUT/build.log:"; tail -20 "$OUT/build.log"; exit 1; }
[[ -x "$SRC/splash" ]] || { echo "The build finished without ./splash"; exit 1; }
ln -sf "$SRC/splash" "$OUT/splash"
echo "Built Splash $TAG: $OUT/splash"
