#!/bin/zsh
# Builds Asteral.app and Asteral Code.app into ./dist (release build, icons, signatures).
# For your own Mac the signatures are ad-hoc. To give the apps to other people, sign them with an Apple Developer ID
# and have Apple notarize them, or macOS refuses to open them:
#   ASTERAL_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"   the certificate in your keychain
#   ASTERAL_NOTARY_PROFILE=name     saved once with: xcrun notarytool store-credentials name
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep every build byproduct inside this folder: SwiftPM writes to ~/.swiftpm and ~/Library otherwise,
# and the compiler and icon renderer use the system temp folder.
export HOME="$PWD/.swiftpm-cache/home" TMPDIR="$PWD/.build/tmp/"
# The compilers keep their module cache in macOS's per-user cache folder unless told otherwise.
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
mkdir -p "$HOME" "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"
MODULE_FLAGS=(-Xswiftc -module-cache-path -Xswiftc "$CLANG_MODULE_CACHE_PATH")
# SwiftPM and xcrun still drop a few things in macOS's own temp folder and the real home (an empty
# TemporaryDirectory.*, xcrun_db, a ~/.swiftpm/security link): note what is there now and remove what this build adds.
SYS_TMP=$(getconf DARWIN_USER_TEMP_DIR)
typeset -A TMP_BEFORE
for t in "$SYS_TMP"/TemporaryDirectory.*(N) "$SYS_TMP"/xcrun_db(N); do TMP_BEFORE[$t]=1; done
SPM=(--manifest-cache local --cache-path .swiftpm-cache --config-path .swiftpm-cache/config --security-path .swiftpm-cache/security)
# SwiftPM always creates these (empty) folders in the real home. Remove the ones this build created.
REAL_HOME=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')
SWIFTPM_DIRS=("$REAL_HOME/.swiftpm" "$REAL_HOME/Library/Caches/org.swift.swiftpm" "$REAL_HOME/Library/org.swift.swiftpm")
typeset -A PREEXISTING
for d in "${SWIFTPM_DIRS[@]}" "$REAL_HOME/.swiftpm/security"; do [[ -e "$d" || -L "$d" ]] && PREEXISTING[$d]=1; done
cleanup_outside() {
  [[ -z "${PREEXISTING[$REAL_HOME/.swiftpm/security]:-}" && -L "$REAL_HOME/.swiftpm/security" ]] && rm "$REAL_HOME/.swiftpm/security"
  for t in "$SYS_TMP"/TemporaryDirectory.*(N) "$SYS_TMP"/xcrun_db(N); do
    [[ -n "${TMP_BEFORE[$t]:-}" ]] && continue
    if [[ -d "$t" ]]; then [[ -z "$(find "$t" -mindepth 1 ! -name .keep-directory)" ]] && rm -r "$t"; else rm -f "$t"; fi
  done
  true
}
trap cleanup_outside EXIT
# The Command Line Tools 27.2 ship SwiftUI's 27.2 SDK, whose @State is a macro, without the SwiftUI macro plugin
# (only Xcode has it), so nothing using SwiftUI compiles against it. Then build against the macOS 26 SDK that the
# tools still include (the apps target macOS 15 either way); SwiftTerm then takes its pre-6.4 code paths.
SDK_FLAGS=()
CLT=$(xcode-select -p 2>/dev/null || true)
if [[ -z "${SDKROOT:-}" && "$CLT" == */CommandLineTools && ! -e "$CLT/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]] \
   && [[ "$(readlink "$CLT/SDKs/MacOSX.sdk")" == MacOSX27* && -d "$CLT/SDKs/MacOSX26.sdk" ]]; then
  export SDKROOT="$CLT/SDKs/MacOSX26.sdk"
  SDK_FLAGS=(-Xswiftc -DASTERAL_SDK26)
  echo "Building against $(readlink "$SDKROOT" || echo MacOSX26.sdk): these Command Line Tools have no SwiftUI macro plugin for the 27 SDK."
elif [[ "${SDKROOT:-}" == *MacOSX26* ]]; then
  SDK_FLAGS=(-Xswiftc -DASTERAL_SDK26)
fi
swift build -c release "${SPM[@]}" "${SDK_FLAGS[@]}" "${MODULE_FLAGS[@]}"
for d in "${SWIFTPM_DIRS[@]}"; do
  if [[ -z "${PREEXISTING[$d]:-}" && -d "$d" && -z "$(find "$d" -type f)" ]]; then rm -r "$d"; fi
done

SIGN_ID=${ASTERAL_SIGN_IDENTITY:-}
[[ -n "${ASTERAL_NOTARY_PROFILE:-}" && -z "$SIGN_ID" ]] && { echo "ASTERAL_NOTARY_PROFILE needs ASTERAL_SIGN_IDENTITY: Apple only notarizes apps signed with a Developer ID."; exit 1; }
# Each commit gets its own build number, so macOS and the user can tell two builds of a version apart.
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
sign() { # app [entitlements]
  if [[ -z "$SIGN_ID" ]]; then codesign --force --sign - "$1"; return; fi
  local EXTRA=()
  [[ -n "${2:-}" ]] && EXTRA=(--entitlements "$2")
  # The keychain is in the real home.
  HOME="$REAL_HOME" codesign --force --options runtime --timestamp "${EXTRA[@]}" --sign "$SIGN_ID" "$1"
}
notarize() { # app
  [[ -n "${ASTERAL_NOTARY_PROFILE:-}" ]] || return 0
  local ZIP=".build/notarize-${1:t:r}.zip"
  ditto -c -k --keepParent "$1" "$ZIP"
  HOME="$REAL_HOME" xcrun notarytool submit "$ZIP" --keychain-profile "$ASTERAL_NOTARY_PROFILE" --wait
  xcrun stapler staple "$1"
  rm -f "$ZIP"
}

bundle() { # name executable plist icon-variant
  local APP="dist/$1.app"
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp ".build/release/$2" "$APP/Contents/MacOS/$2"
  cp "$3" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
  local ICONSET=".build/icons/$4/AppIcon.iconset"
  rm -rf "$ICONSET"
  swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/make-icon.swift "$ICONSET" "$4"
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  echo "Built $APP"
}
bundle "Asteral" Asteral Resources/Info.plist app
bundle "Asteral Code" AsteralCode Resources/AsteralCode-Info.plist code
# The apps carry the scripts they run, so a copy of just the two apps can still set everything up
# (each script works on the Asteral folder the app passes in ASTERAL_ROOT). Signed last, with them inside.
cp scripts/build-llama-inkling.sh "dist/Asteral.app/Contents/Resources/build-llama-inkling.sh"
cp scripts/engine-tools/asteral-measure.cpp "dist/Asteral.app/Contents/Resources/asteral-measure.cpp"
cp scripts/engine-tools/inkling-indexed-bias.patch "dist/Asteral.app/Contents/Resources/inkling-indexed-bias.patch"
cp scripts/build-llama-qwen4.sh "dist/Asteral.app/Contents/Resources/build-llama-qwen4.sh"
cp scripts/engine-tools/qwen4exp-loop.patch "dist/Asteral.app/Contents/Resources/qwen4exp-loop.patch"
cp scripts/build-llama-glimmer.sh "dist/Asteral.app/Contents/Resources/build-llama-glimmer.sh"
cp scripts/install-splash.sh "dist/Asteral.app/Contents/Resources/install-splash.sh"
cp scripts/build-splash.sh "dist/Asteral.app/Contents/Resources/build-splash.sh"
cp scripts/engine-tools/splash-m4.patch "dist/Asteral.app/Contents/Resources/splash-m4.patch"
cp scripts/engine-tools/gguf-embedding-q8.py "dist/Asteral.app/Contents/Resources/gguf-embedding-q8.py"
sign "dist/Asteral.app"
cp scripts/install-video-tools.sh "dist/Asteral Code.app/Contents/Resources/install-video-tools.sh"
cp scripts/install-safeagents.sh "dist/Asteral Code.app/Contents/Resources/install-safeagents.sh"
cp scripts/safeagents/asteral_rules.py "dist/Asteral Code.app/Contents/Resources/asteral_rules.py"
sign "dist/Asteral Code.app" Resources/AsteralCode.entitlements
for APP in "dist/Asteral.app" "dist/Asteral Code.app"; do
  codesign --verify --strict "$APP"
  notarize "$APP"
done
