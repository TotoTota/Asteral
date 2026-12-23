#!/bin/zsh
# Installs Hugging Face SafeAgents (github.com/huggingface/safeagents) inside the Asteral folder only.
#
# SafeAgents' own install.sh is NOT used: it would put uv in ~/.local/bin and run `uv tool update-shell`, which edits
# your shell startup files. Instead this script:
#   1. downloads a pinned uv release from GitHub and checks its SHA-256,
#   2. installs SafeAgents from a pinned commit with every uv/Python/cache/home folder pointed into data/tools/safeagents.
# uv downloads a standalone CPython (SafeAgents needs Python >= 3.11; macOS ships 3.9) into the same folder.
# Run by hand: scripts/install-safeagents.sh   (Asteral Code's Settings → Safety shows whether it's installed)
set -euo pipefail
ROOT=${ASTERAL_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
cd "$ROOT"

UV_VERSION=0.13.10
UV_SHA256=e419bf07533bdbf48795fc793601c834dd79db57a8c49ce8e25cfe3a8639958d
SAFEAGENTS_COMMIT=f065b80e19df56d6617b59350f8ae95634c5dff4   # main, 2026-11-27 ("OMP and OpenRouter support (#43)")

BASE=$ROOT/data/tools/safeagents
mkdir -p "$BASE/bin" "$BASE/home" "$BASE/tmp" "$BASE/cache" "$BASE/tools" "$BASE/python"
# Nothing may land outside the Asteral folder.
export HOME="$BASE/home" TMPDIR="$BASE/tmp/" XDG_CACHE_HOME="$BASE/cache" XDG_DATA_HOME="$BASE/home/.local/share" \
       XDG_CONFIG_HOME="$BASE/home/.config" UV_CACHE_DIR="$BASE/cache/uv" UV_TOOL_DIR="$BASE/tools" \
       UV_TOOL_BIN_DIR="$BASE/bin" UV_PYTHON_INSTALL_DIR="$BASE/python" UV_NO_MODIFY_PATH=1 UV_PYTHON_PREFERENCE=only-managed \
       PYTHONPYCACHEPREFIX="$BASE/cache/pycache"

say() { print -r -- "== $*"; }

if [[ ! -x "$BASE/bin/uv" ]] || [[ "$("$BASE/bin/uv" --version 2>/dev/null)" != "uv $UV_VERSION"* ]]; then
  TARBALL="$BASE/tmp/uv-$UV_VERSION.tar.gz"
  say "Downloading uv $UV_VERSION from github.com/astral-sh/uv"
  curl -fL --retry 2 -o "$TARBALL" "https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-aarch64-apple-darwin.tar.gz"
  [[ "$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)" == "$UV_SHA256" ]] || { say "uv checksum mismatch; stopping"; rm -f "$TARBALL"; exit 1; }
  tar -xzf "$TARBALL" -C "$BASE/tmp"
  install -m 0755 "$BASE/tmp/uv-aarch64-apple-darwin/uv" "$BASE/bin/uv"
  rm -rf "$TARBALL" "$BASE/tmp/uv-aarch64-apple-darwin"
fi

say "Installing SafeAgents @ ${SAFEAGENTS_COMMIT:0:7} (and a private Python 3.12)"
"$BASE/bin/uv" python install 3.12
"$BASE/bin/uv" tool install --reinstall --python 3.12 "git+https://github.com/huggingface/safeagents@$SAFEAGENTS_COMMIT"
print -r -- "$SAFEAGENTS_COMMIT" > "$BASE/COMMIT"
"$BASE/bin/safeagents" --help >/dev/null && say "SafeAgents installed: $BASE/bin/safeagents"
