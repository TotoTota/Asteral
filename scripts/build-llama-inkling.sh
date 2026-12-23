#!/bin/zsh
# Builds the llama.cpp engine Asteral uses for Inkling 2 Mini: release b12720 (the first with Inkling's DSpark draft,
# #32218) with the open pull request #32808 merged in (flash attention with Inkling's relative-position bias on Metal;
# it includes #32740). The merge is made here with a fixed author and date, so it always gives the same commit, which is
# checked. Until llama.cpp ships #32808 in a release, Asteral can't download it, so it is built here, inside this folder:
#
#   data/tools/cmake-4.5.1-macos-universal/   CMake (official release, SHA-256 checked); not installed on the Mac or PATH
#   data/engines/src/llama.cpp/                source at the merged commit, and its build tree
#   data/engines/llama-b12720-pr32808/         the finished llama-server (what Asteral runs), and asteral-measure
#
# asteral-measure (scripts/engine-tools/asteral-measure.cpp) is built from the same libraries: given llama-server's
# arguments, it reports the memory the engine would use, in llama.cpp's no-allocation mode, before Asteral starts it.
#
# HOME and TMPDIR point inside the folder while building. Needs only the Xcode Command Line Tools (Metal shaders are
# compiled when the engine starts). CPU-feature probing is off, so CMake's test programs don't crash and leave crash
# reports. The one file macOS's xcrun writes to the system temp folder (xcrun_db) is removed again if it was not there.
set -euo pipefail
# The Asteral folder: given by the app (the script may run from inside Asteral.app), else the script's parent.
ROOT=${ASTERAL_ROOT:-${0:A:h:h}}
BASE=33aeb17f85869279e3821f746bc645357139bc2c     # b12720: Inkling 2 DSpark support (#32218), 2026-11-25
PR=4bc642e937810ade61e6512d4b6b5aafa15cab5c       # PR #32808 head of 2026-11-27 (includes #32740)
COMMIT=69acba1ac8a2c4f419ddcf2d3be9ae2901a834d8   # BASE + PR, merged with the fixed identity and date below
OUT="$ROOT/data/engines/llama-b12720-pr32808"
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

SRC="$ROOT/data/engines/src/llama.cpp"
if [[ ! -d "$SRC/.git" ]]; then
  echo "Fetching llama.cpp…"
  git clone --quiet --filter=blob:none --no-checkout https://github.com/ggml-org/llama.cpp.git "$SRC"
fi
cd "$SRC"
rm -f .git/index.lock # left by a build that was stopped; git refuses to work while it's there
git cat-file -e "$BASE^{commit}" 2>/dev/null || git fetch --quiet origin master
git cat-file -e "$PR^{commit}" 2>/dev/null || git fetch --quiet origin pull/32808/head
if [[ $(git rev-parse HEAD 2>/dev/null) != "$COMMIT" ]]; then
  git checkout --quiet --force --detach "$BASE"
  GIT_AUTHOR_NAME=Asteral GIT_AUTHOR_EMAIL=build@asteral.local GIT_COMMITTER_NAME=Asteral GIT_COMMITTER_EMAIL=build@asteral.local \
    GIT_AUTHOR_DATE="2026-11-25T00:00:00Z" GIT_COMMITTER_DATE="2026-11-25T00:00:00Z" \
    git merge --quiet --no-edit --no-ff "$PR" >/dev/null
fi
[[ $(git rev-parse HEAD) == "$COMMIT" ]] || { echo "Wrong commit after the merge"; exit 1; }

# Inkling's graph side of the indexed bias (from the #32740/#32808 branch at 167ad27; master merged only the ggml
# operation): Inkling passes its small per-distance bias table to flash attention instead of building the dense
# n_head x n_kv x n_batch bias. Without it the compute buffer is about 13 GB at 132K (1 GB with it).
PATCH="$ROOT/scripts/engine-tools/inkling-indexed-bias.patch"
[[ -f "$PATCH" ]] || PATCH="${0:A:h}/inkling-indexed-bias.patch"   # the copy inside Asteral.app
if ! git apply --reverse --check "$PATCH" 2>/dev/null; then
  git checkout --quiet --force "$COMMIT" -- .
  git apply "$PATCH"
fi

echo "Building llama-server (pinned ${COMMIT:0:9})…"
"$CMAKE" -S . -B build-asteral -DCMAKE_BUILD_TYPE=Release -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DBUILD_SHARED_LIBS=OFF -DLLAMA_CURL=OFF \
  -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF > "$OUT/build.log" 2>&1 \
  || { tail -30 "$OUT/build.log"; exit 1; }
"$CMAKE" --build build-asteral --config Release -j "$(sysctl -n hw.ncpu)" --target llama-server >> "$OUT/build.log" 2>&1 \
  || { tail -30 "$OUT/build.log"; exit 1; }
cp build-asteral/bin/llama-server "$OUT/llama-server"

# The memory measurer, linked against the libraries llama-server was just built from (same flags as llama-server).
MEASURE_SRC="$ROOT/scripts/engine-tools/asteral-measure.cpp"
[[ -f "$MEASURE_SRC" ]] || MEASURE_SRC="${0:A:h}/asteral-measure.cpp"   # the copy inside Asteral.app
echo "Building asteral-measure…"
B=build-asteral
c++ -O2 -std=gnu++17 -arch arm64 -DGGML_USE_BLAS -DGGML_USE_CPU -DGGML_USE_METAL \
  -I common -I vendor -I include -I ggml/include -I tools/mtmd -I src \
  "$MEASURE_SRC" -o "$OUT/asteral-measure" \
  $B/common/libllama-common.a $B/common/libllama-common-base.a $B/tools/mtmd/libmtmd.a $B/src/libllama.a \
  $B/ggml/src/libggml.a $B/ggml/src/libggml-cpu.a $B/ggml/src/ggml-blas/libggml-blas.a \
  $B/ggml/src/ggml-metal/libggml-metal.a $B/ggml/src/libggml-base.a $B/vendor/hash/libvendor-hash.a \
  $B/vendor/cpp-httplib/libcpp-httplib.a \
  -framework Accelerate -framework Foundation -framework Metal -framework MetalKit >> "$OUT/build.log" 2>&1
echo "$COMMIT + inkling-indexed-bias.patch" > "$OUT/COMMIT"
"$OUT/llama-server" --version 2>&1 | head -1
echo "Built $OUT/llama-server"
