#!/bin/zsh
# Installs Splash 1.9.1 (incoai/splash, Apache-2.0) into the Asteral folder, for Muse Glimmer 1.5 and Qwen4-35B-A3B.
#
#   data/engines/splash-1.9.1/      the official release (engine, Metal kernels and its own Python) and `splash`,
#                                   a small launcher that Asteral runs
#
# This is the project's own GitHub release, checked against its SHA-256: the one engine Asteral doesn't build from
# source (decided 2026-12-22), because building it needs Xcode 26.3+ and Python 3.12+. Nothing goes outside the folder.
set -euo pipefail
ROOT=${ASTERAL_ROOT:-${0:A:h:h}}
TAG=1.9.1
NAME=splash-$TAG-arm64-macos26
URL=https://github.com/incoai/splash/releases/download/$TAG/$NAME.tar.gz
SHA=67166819ab453bf2ffa222d77ff50bfbe1e08e7b7c54a100a3606fe1c158df94
OUT="$ROOT/data/engines/splash-$TAG"

if [[ ! -x "$OUT/engine/splash" || ! -x "$OUT/python/bin/python3" ]]; then
  if [[ -e "$OUT" ]]; then echo "$OUT exists but is incomplete; move it away and try again."; exit 1; fi
  WORK="$ROOT/data/engines/.splash-$TAG.partial"
  rm -rf "$WORK"; mkdir -p "$WORK"
  trap 'rm -rf "$WORK"' EXIT
  echo "Fetching Splash $TAG (126 MB)…"
  curl -L --fail -s -S --retry 5 -o "$WORK/splash.tar.gz" "$URL"
  echo "$SHA  $WORK/splash.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "Splash's checksum doesn't match."; exit 1; }
  tar -xzf "$WORK/splash.tar.gz" -C "$WORK"
  mv "$WORK/$NAME" "$OUT"
fi
cat > "$OUT/splash" <<'EOF'
#!/bin/zsh
# Runs Splash with the Python it ships (written by scripts/install-splash.sh).
D=${0:A:h}
export PYTHONPATH="$D" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
exec "$D/python/bin/python3" -m install.launcher "$@"
EOF
chmod +x "$OUT/splash"
echo "Installed Splash $TAG: $OUT/splash"
