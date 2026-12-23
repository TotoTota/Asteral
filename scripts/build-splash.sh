#!/bin/zsh
# Builds the Splash that Asteral runs: Splash 1.9.1 (incoai/splash, Apache-2.0) with scripts/engine-tools/splash-m4.patch.
#
# The patch changes two things:
#   - on M3 and M4 GPUs, the weight formats Splash's own kernels are slowest in (Q3_K, Q2_K, IQ2_S, IQ2_XS, IQ1_M) run
#     Asteral's kernel, runtime/metal/kernels/asteral/chain.metal, in about two thirds of the time;
#   - a memory limit set by the user may be all of macOS's GPU limit; Splash itself keeps 1 GB of it unused.
#
#   data/engines/splash-1.9.1/           the official release (scripts/install-splash.sh), unchanged
#   data/engines/src/splash/             source at 1.9.1 with the patch, and its build tree
#   data/engines/splash-1.9.1-asteral/   what Asteral runs: the release with this build's engine
#
# Needs only Apple's Command Line Tools. Compiling Splash's Metal kernels would need Xcode, so they are the release's
# own, and macOS compiles Asteral's one from its source when the engine starts.
set -euo pipefail
HERE=${0:A:h}
ROOT=${ASTERAL_ROOT:-${HERE:h}}
TAG=1.9.1
COMMIT=4250b8664936b2cfb21d556bea517c9dfe1961a8   # tag 1.9.1
RELEASE="$ROOT/data/engines/splash-$TAG"
OUT="$ROOT/data/engines/splash-$TAG-asteral"
SRC="$ROOT/data/engines/src/splash"
PATCH="$HERE/engine-tools/splash-m4.patch"; [[ -f "$PATCH" ]] || PATCH="$HERE/splash-m4.patch"

ASTERAL_ROOT="$ROOT" /bin/zsh "$HERE/install-splash.sh"

export HOME="$ROOT/.swiftpm-cache/home" TMPDIR="$ROOT/.build/tmp/" GIT_CONFIG_NOSYSTEM=1 PYTHONDONTWRITEBYTECODE=1
mkdir -p "$HOME" "$TMPDIR" "$ROOT/data/engines/src"
if [[ ! -d "$SRC/.git" ]]; then
  echo "Fetching Splash's source…"
  git clone --quiet --filter=blob:none --no-checkout https://github.com/incoai/splash.git "$SRC"
fi
cd "$SRC"
git cat-file -e "$COMMIT^{commit}" 2>/dev/null || git fetch --quiet origin tag "$TAG"
git checkout --quiet --force --detach "$COMMIT"
git clean -fdq runtime
git apply "$PATCH"

echo "Building Splash $TAG for Asteral…"
WORK="$ROOT/data/engines/.splash-$TAG-asteral.partial"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$WORK"
mkdir -p build
cp "$RELEASE/engine/splash.metallib" "$RELEASE/engine/host-step.metallib" build/
if ! make -j "$(sysctl -n hw.ncpu)" -o build/splash.metallib -o build/host-step.metallib \
    build/engine/libsplash.a build/engine/main.o > build/asteral.log 2>&1; then
  tail -20 build/asteral.log; exit 1
fi
FRAMEWORKS=()
for f in Foundation Metal IOKit IOSurface AVFoundation CoreMedia CoreVideo; do FRAMEWORKS+=(-framework $f); done
xcrun clang++ -mmacosx-version-min=26.4 build/engine/main.o build/engine/libsplash.a "${FRAMEWORKS[@]}" -o build/splash

cp -Rc "$RELEASE" "$WORK" 2>/dev/null || { rm -rf "$WORK"; cp -R "$RELEASE" "$WORK"; }
cp build/splash "$WORK/engine/splash"
# The kernel with its headers inlined, as macOS compiles it from a single file.
"$RELEASE/python/bin/python3" -I - runtime metal/kernels/asteral/chain.metal > "$WORK/engine/chain.metal" <<'PY'
import re
import sys

root, seen = sys.argv[1], set()


def inline(path):
    if path in seen:
        return
    seen.add(path)
    with open(f"{root}/{path}") as f:
        for line in f:
            include = re.match(r'\s*#\s*include\s+"([^"]+)"', line)
            if include:
                inline(include[1])
            elif not re.match(r"\s*#pragma once", line):
                sys.stdout.write(line)


inline(sys.argv[2])
PY
cp "$PATCH" "$WORK/engine/ASTERAL_CHANGES.patch"
"$WORK/engine/splash" --help > /dev/null 2>&1 || [[ $? -lt 126 ]]
rm -rf "$OUT"
mv "$WORK" "$OUT"
trap - EXIT
echo "Built Splash $TAG for Asteral: $OUT/splash"
