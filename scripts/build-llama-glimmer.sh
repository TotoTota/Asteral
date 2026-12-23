#!/bin/zsh
# Builds the llama.cpp engine Asteral uses for Muse Glimmer 1.5: llama.cpp commit b4db4eb (2026-12-18), the merge of
# ggml-org/llama.cpp#35153 (Glimmer 1.5 vision and video in mtmd; the text model has been supported since Glimmer 1.0).
# Plain llama.cpp, no patches. Built from source here, never a prebuilt binary.
#
#   data/engines/src/llama.cpp-glimmer/   source at b4db4eb and its build tree
#   data/engines/llama-b4db4eb/           the finished llama-server (what Asteral runs), and asteral-measure
#
# Same build settings as scripts/build-llama-qwen4.sh (CMake inside the folder, HOME and TMPDIR inside the folder).
set -euo pipefail
ROOT=${ASTERAL_ROOT:-${0:A:h:h}}
COMMIT=b4db4ebf88c515e9d525c4065748741e0912e829   # llama.cpp master, 2026-12-18 (merge of #35153)
OUT="$ROOT/data/engines/llama-b4db4eb"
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

SRC="$ROOT/data/engines/src/llama.cpp-glimmer"
if [[ ! -d "$SRC/.git" ]]; then
  echo "Fetching llama.cpp…"
  # Reuse the objects of the other engines' clones when they are there (no second full download).
  REF=()
  for other in llama.cpp-qwen4 llama.cpp; do
    [[ -d "$ROOT/data/engines/src/$other/.git" ]] && { REF=(--reference-if-able "$ROOT/data/engines/src/$other"); break; }
  done
  git clone --quiet --filter=blob:none --no-checkout "${REF[@]}" https://github.com/ggml-org/llama.cpp.git "$SRC"
fi
cd "$SRC"
rm -f .git/index.lock # left by a build that was stopped; git refuses to work while it's there
git cat-file -e "$COMMIT^{commit}" 2>/dev/null || git fetch --quiet origin master
if [[ $(git rev-parse HEAD 2>/dev/null) != "$COMMIT" ]]; then
  git checkout --quiet --force --detach "$COMMIT"
fi
[[ $(git rev-parse HEAD) == "$COMMIT" ]] || { echo "Wrong llama.cpp commit"; exit 1; }
git checkout --quiet --force "$COMMIT" -- .

echo "Building llama-server (pinned ${COMMIT:0:9})…"
"$CMAKE" -S . -B build-asteral -DCMAKE_BUILD_TYPE=Release -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DBUILD_SHARED_LIBS=OFF -DLLAMA_CURL=OFF \
  -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF > "$OUT/build.log" 2>&1 \
  || { tail -30 "$OUT/build.log"; exit 1; }
"$CMAKE" --build build-asteral --config Release -j "$(sysctl -n hw.ncpu)" --target llama-server >> "$OUT/build.log" 2>&1 \
  || { tail -30 "$OUT/build.log"; exit 1; }
cp build-asteral/bin/llama-server "$OUT/llama-server"

# The memory measurer, linked against the same libraries.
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
echo "$COMMIT" > "$OUT/COMMIT"
"$OUT/llama-server" --version 2>&1 | head -1
echo "Built $OUT/llama-server"
