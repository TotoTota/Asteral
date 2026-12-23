#!/bin/zsh
# Builds the llama.cpp engine Asteral uses for Qwen4-35B-A3B and Looped Qwen 4: llama.cpp commit 4066b9d (2026-12-05;
# it has Qwen4 support, #33626, merged 2026-12-03) with internet-projects/looped-qwen4's qwen4exp-loop.patch (MIT), which
# adds --loop, --loop-file and --loop-cd for Jason Titus's looped (recurrent-depth) adapter. Without --loop-file the
# engine is plain llama.cpp at that commit, so the same build serves both models. Built from source here, never a
# prebuilt binary; the patch is kept in scripts/engine-tools/ and checked by SHA-256.
#
#   data/engines/src/llama.cpp-qwen4/   source at 4066b9d + the patch, and its build tree
#   data/engines/llama-4066b9d-loop/    the finished llama-server (what Asteral runs), and asteral-measure
#
# Same build settings as scripts/build-llama-inkling.sh (CMake inside the folder, HOME and TMPDIR inside the folder).
set -euo pipefail
ROOT=${ASTERAL_ROOT:-${0:A:h:h}}
COMMIT=4066b9d406ec1dd4f82809cd735f515adca607ce   # llama.cpp master, 2026-12-05 (base of looped-qwen4 release llama-4066b9d-loop5)
PATCH_SHA=d325ae4274bb436b5e4901daf6321ee9147fc4073e61c325768dd56664bbf1ef
OUT="$ROOT/data/engines/llama-4066b9d-loop"
CMAKE_DIR="$ROOT/data/tools/cmake-4.5.1-macos-universal"
CMAKE_URL=https://github.com/Kitware/CMake/releases/download/v4.5.1/cmake-4.5.1-macos-universal.tar.gz
CMAKE_SHA=e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d

SYS_TMP=$(getconf DARWIN_USER_TEMP_DIR)
[[ -e "$SYS_TMP/xcrun_db" ]] && XCRUN_DB_EXISTED=1 || XCRUN_DB_EXISTED=0
cleanup() { [[ $XCRUN_DB_EXISTED == 0 ]] && rm -f "$SYS_TMP/xcrun_db"; true; }
trap cleanup EXIT

export HOME="$ROOT/.swiftpm-cache/home" TMPDIR="$ROOT/.build/tmp/" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$TMPDIR" "$ROOT/data/tools" "$ROOT/data/engines/src" "$OUT"

if [[ ! -x "$CMAKE_DIR/CMake.app/Contents/bin/cmake" ]]; then
  echo "Fetching CMake 4.5.1…"
  curl -L --fail -s -S -o "$ROOT/data/tools/cmake.tar.gz" "$CMAKE_URL"
  echo "$CMAKE_SHA  $ROOT/data/tools/cmake.tar.gz" | shasum -a 256 -c - >/dev/null
  # Unpacked aside and moved into place whole, so a stopped install can't leave half of it behind.
  PART="$ROOT/data/tools/.cmake.partial"
  rm -rf "$PART" && mkdir -p "$PART"
  tar -xzf "$ROOT/data/tools/cmake.tar.gz" -C "$PART"
  rm -rf "$CMAKE_DIR" && mv "$PART/${CMAKE_DIR:t}" "$CMAKE_DIR"
  rm -rf "$PART" "$ROOT/data/tools/cmake.tar.gz"
fi
CMAKE="$CMAKE_DIR/CMake.app/Contents/bin/cmake"

PATCH="$ROOT/scripts/engine-tools/qwen4exp-loop.patch"
[[ -f "$PATCH" ]] || PATCH="${0:A:h}/qwen4exp-loop.patch"   # the copy inside Asteral.app
echo "$PATCH_SHA  $PATCH" | shasum -a 256 -c - >/dev/null || { echo "qwen4exp-loop.patch does not match its pinned SHA-256"; exit 1; }

SRC="$ROOT/data/engines/src/llama.cpp-qwen4"
if [[ ! -d "$SRC/.git" ]]; then
  echo "Fetching llama.cpp…"
  # Reuse the objects of the Inkling engine's clone when it is there (no second full download).
  REF=()
  [[ -d "$ROOT/data/engines/src/llama.cpp/.git" ]] && REF=(--reference-if-able "$ROOT/data/engines/src/llama.cpp")
  git clone --quiet --filter=blob:none --no-checkout "${REF[@]}" https://github.com/ggml-org/llama.cpp.git "$SRC"
fi
cd "$SRC"
rm -f .git/index.lock # left by a build that was stopped; git refuses to work while it's there
git cat-file -e "$COMMIT^{commit}" 2>/dev/null || git fetch --quiet origin master
if [[ $(git rev-parse HEAD 2>/dev/null) != "$COMMIT" ]]; then
  git checkout --quiet --force --detach "$COMMIT"
fi
[[ $(git rev-parse HEAD) == "$COMMIT" ]] || { echo "Wrong llama.cpp commit"; exit 1; }
if ! git apply --reverse --check "$PATCH" 2>/dev/null; then
  git checkout --quiet --force "$COMMIT" -- .
  git apply "$PATCH"
fi

echo "Building llama-server (pinned ${COMMIT:0:9} + loop patch)…"
"$CMAKE" -S . -B build-asteral -DCMAKE_BUILD_TYPE=Release -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DBUILD_SHARED_LIBS=OFF -DLLAMA_CURL=OFF \
  -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF > "$OUT/build.log" 2>&1 \
  || { tail -30 "$OUT/build.log"; exit 1; }
"$CMAKE" --build build-asteral --config Release -j "$(sysctl -n hw.ncpu)" --target llama-server >> "$OUT/build.log" 2>&1 \
  || { tail -30 "$OUT/build.log"; exit 1; }
cp build-asteral/bin/llama-server "$OUT/llama-server"

# The memory measurer, linked against the same libraries (it accepts the same --loop/--loop-file arguments).
MEASURE_SRC="$ROOT/scripts/engine-tools/asteral-measure.cpp"
[[ -f "$MEASURE_SRC" ]] || MEASURE_SRC="${0:A:h}/asteral-measure.cpp"
echo "Building asteral-measure…"
B=build-asteral
LIBS=($B/common/libllama-common.a $B/common/libllama-common-base.a $B/tools/mtmd/libmtmd.a $B/src/libllama.a
  $B/ggml/src/libggml.a $B/ggml/src/libggml-cpu.a $B/ggml/src/ggml-blas/libggml-blas.a
  $B/ggml/src/ggml-metal/libggml-metal.a $B/ggml/src/libggml-base.a)
for extra in $B/vendor/hash/libvendor-hash.a $B/vendor/cpp-httplib/libcpp-httplib.a; do [[ -f $extra ]] && LIBS+=($extra); done
c++ -O2 -std=gnu++17 -arch arm64 -DGGML_USE_BLAS -DGGML_USE_CPU -DGGML_USE_METAL \
  -I common -I vendor -I include -I ggml/include -I tools/mtmd -I src \
  "$MEASURE_SRC" -o "$OUT/asteral-measure" "${LIBS[@]}" \
  -framework Accelerate -framework Foundation -framework Metal -framework MetalKit >> "$OUT/build.log" 2>&1
echo "$COMMIT + qwen4exp-loop.patch" > "$OUT/COMMIT"
"$OUT/llama-server" --version 2>&1 | head -1
echo "Built $OUT/llama-server"
