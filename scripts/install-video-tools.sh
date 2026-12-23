#!/bin/zsh
# Installs the tools describe_video needs, inside the Asteral folder only, from the original projects:
#   FFmpeg  — the official source release from ffmpeg.org, compiled here (ffmpeg.org publishes source only).
#   Whisper — OpenAI's own package (openai-whisper on PyPI, github.com/openai/whisper) in a private Python
#             environment; the model weights come from OpenAI's server and Whisper checks their checksum.
# Run by Asteral Code (Settings → Video) or by hand: scripts/install-video-tools.sh [whisper-model]
set -euo pipefail
# The Asteral folder: given by the app (the script may run from inside Asteral Code.app), else the script's parent.
ROOT=${ASTERAL_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
cd "$ROOT"
TOOLS=$ROOT/data/engines/video-tools
WORK=$ROOT/data/tmp/video-tools-build
MODELS=$ROOT/models/whisper
MODEL=${1:-base}

FFMPEG_VERSION=9.0.2
FFMPEG_SHA256=8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e
WHISPER_VERSION=20250625
WHISPER_SHA256=37a91a3921809d9f44748ffc73c0a55c9f366c85a3ef5c2ae0cc09540432eb96

# Nothing may land outside the Asteral folder: home, temp and every cache point inside it.
mkdir -p "$TOOLS/home" "$WORK/tmp" "$WORK/cache" "$MODELS"
export HOME="$TOOLS/home" TMPDIR="$WORK/tmp/" XDG_CACHE_HOME="$WORK/cache" PIP_CACHE_DIR="$WORK/cache/pip" \
       PYTHONPYCACHEPREFIX="$WORK/cache/pycache" PIP_DISABLE_PIP_VERSION_CHECK=1 NUMBA_CACHE_DIR="$WORK/cache/numba"

say() { print -r -- "== $*"; }

# MARK: FFmpeg
if [[ ! -x "$TOOLS/ffmpeg" || ! -x "$TOOLS/ffprobe" ]]; then
  TARBALL="$WORK/ffmpeg-$FFMPEG_VERSION.tar.xz"
  if [[ ! -f "$TARBALL" ]] || [[ "$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)" != "$FFMPEG_SHA256" ]]; then
    say "Downloading FFmpeg $FFMPEG_VERSION source from ffmpeg.org"
    curl -fL --retry 2 -o "$TARBALL" "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
  fi
  [[ "$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)" == "$FFMPEG_SHA256" ]] || { say "FFmpeg source checksum mismatch; stopping"; exit 1; }
  say "Compiling FFmpeg $FFMPEG_VERSION (a few minutes)"
  rm -rf "$WORK/ffmpeg-$FFMPEG_VERSION"
  tar -xf "$TARBALL" -C "$WORK"
  cd "$WORK/ffmpeg-$FFMPEG_VERSION"
  # Only built-in codecs and Apple's frameworks: no third-party libraries are picked up from the system.
  # configure and its prefix can't handle spaces in a path, so both stay relative to this folder.
  mkdir -p conf-tmp
  TMPDIR=conf-tmp ./configure --prefix=out --disable-doc --disable-ffplay --disable-debug --disable-autodetect \
    --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib > "$WORK/configure.log" 2>&1 \
    || { tail -30 "$WORK/configure.log"; exit 1; }
  make -j"$(sysctl -n hw.ncpu)" > "$WORK/make.log" 2>&1 || { tail -40 "$WORK/make.log"; exit 1; }
  cp ffmpeg ffprobe "$TOOLS/"
  cd "$ROOT"
  rm -rf "$WORK/ffmpeg-$FFMPEG_VERSION"
  say "FFmpeg ready: $("$TOOLS/ffmpeg" -hide_banner -version | head -1)"
else
  say "FFmpeg already installed"
fi

# MARK: Whisper (OpenAI)
VENV="$TOOLS/whisper-venv"
if [[ ! -x "$VENV/bin/whisper" ]]; then
  say "Creating a private Python environment for Whisper"
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/python" -m pip install --quiet --upgrade pip setuptools wheel
  say "Downloading openai-whisper $WHISPER_VERSION (OpenAI) from PyPI"
  rm -rf "$WORK/whisper-dl" && mkdir -p "$WORK/whisper-dl"
  "$VENV/bin/python" -m pip download --quiet --no-deps --no-binary :all: "openai-whisper==$WHISPER_VERSION" -d "$WORK/whisper-dl"
  SDIST=$(ls "$WORK"/whisper-dl/openai_whisper-*.tar.gz)
  [[ "$(shasum -a 256 "$SDIST" | cut -d' ' -f1)" == "$WHISPER_SHA256" ]] || { say "openai-whisper checksum mismatch; stopping"; exit 1; }
  say "Installing Whisper and its dependencies (PyTorch, NumPy, Numba, tiktoken)"
  "$VENV/bin/python" -m pip install --quiet "$SDIST"
  say "Whisper ready: $("$VENV/bin/python" -c 'import whisper, importlib.metadata as m; print("openai-whisper", m.version("openai-whisper"))')"
else
  say "Whisper already installed"
fi

# The model: downloaded by Whisper itself from OpenAI's server, which verifies its SHA-256.
# Run even when the file is there: a download that was cut off is found by its checksum and fetched again.
say "Checking the Whisper $MODEL model (downloaded from OpenAI if needed)"
"$VENV/bin/python" -c "import sys, whisper; whisper.load_model(sys.argv[1], device='cpu', download_root=sys.argv[2])" "$MODEL" "$MODELS" > /dev/null
say "Whisper model ready: $MODEL"
rm -rf "$WORK/tmp" "$WORK/whisper-dl"
say "Done"
