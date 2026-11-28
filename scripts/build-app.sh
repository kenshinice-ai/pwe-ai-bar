#!/bin/bash
#
# Assemble PWE AI Bar.app from the SPM build. Local builds are ad-hoc signed, which is enough to
# run on this machine — Developer ID signing and notarisation happen on the release machine via
# package.sh, since the private key lives there.
#
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PWE AI Bar"
BUNDLE_ID="com.paradiseproduction.pweaibar"
VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
# Two overrides, for scripts/update-test.sh only: an update is tested between two builds with
# different versions, under another bundle ID so Sparkle's settings never land in the real
# app's preferences. Under another ID the Settings footer shows a dash for the version.
[[ -n "${PWEBAR_BUNDLE_ID:-}" ]] && BUNDLE_ID="$PWEBAR_BUNDLE_ID"
[[ -n "${PWEBAR_VERSION:-}" ]] && VERSION="$PWEBAR_VERSION"
CONFIG="${1:-release}"

# Sparkle, pinned (version and SHA-256) and shared by the free PWE tools: 07 TOOLS/AUTO-UPDATE.md.
# It is unpacked under ~/Library/Caches, outside iCloud. PWE_SPARKLE_DIR names an unpacked release
# directly; otherwise 07 TOOLS/sparkle-deps.sh fetches it. 07 TOOLS is the folder holding this
# repository, which from a git worktree is not `..`, so git is asked where the main checkout is.
# A lone clone has neither: it builds without the updater, and package.sh refuses to ship that.
SPARKLE_DIR="${PWE_SPARKLE_DIR:-}"
if [[ -z "$SPARKLE_DIR" ]]; then
  TOOLS="$(cd "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../.." 2>/dev/null && pwd || true)"
  [[ -f "$TOOLS/sparkle-deps.sh" ]] || TOOLS=".."
  if [[ -f "$TOOLS/sparkle-deps.sh" ]]; then
    SPARKLE_DIR="$(zsh "$TOOLS/sparkle-deps.sh")" || { echo "✗ could not get Sparkle ($TOOLS/sparkle-deps.sh)"; exit 1; }
  fi
fi
SPARKLE_FLAGS=()
if [[ -n "$SPARKLE_DIR" ]]; then
  [[ -d "$SPARKLE_DIR/Sparkle.framework" ]] || { echo "✗ no Sparkle.framework in $SPARKLE_DIR"; exit 1; }
  SPARKLE_FLAGS=(-Xswiftc -F -Xswiftc "$SPARKLE_DIR" -Xswiftc -DPWEBAR_SPARKLE
                 -Xlinker -F -Xlinker "$SPARKLE_DIR"
                 -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
else
  echo "! No Sparkle (no ../sparkle-deps.sh, no PWE_SPARKLE_DIR): building without the updater."
fi
# The update key and feed: AUTO-UPDATE.md §1 and §2 step 3. The public half only.
SPARKLE_KEY="eXfjaNb5CmUc4xm2dY1JbMf+QEUjmB05fTEjjdPgqdw="
SPARKLE_FEED="https://pwestudio.site/updates/aibar.xml"

# Gate, not a reminder. A key used in Sources but absent from zh-Hans ships as one English row
# inside an otherwise Chinese panel — the kind of defect that survives a demo. Building the
# checker costs about a second; discovering the gap from a screenshot costs a release.
echo "▸ Checking the string tables…"
LOCCHECK="${PWEBAR_BUILD_ROOT:-.build}/loccheck"
mkdir -p "$(dirname "$LOCCHECK")"
if [[ ! -x "$LOCCHECK" || Tools/loccheck/main.swift -nt "$LOCCHECK" ]]; then
  swiftc -O Tools/loccheck/main.swift -o "$LOCCHECK"
fi
"$LOCCHECK" .

echo "▸ Building ($CONFIG)…"
BUILD_ARGS=(-c "$CONFIG")
[[ -n "${PWEBAR_BUILD_ROOT:-}" ]] && BUILD_ARGS+=(--scratch-path "$PWEBAR_BUILD_ROOT")
[[ -n "${PWEBAR_CACHE_PATH:-}" ]] && BUILD_ARGS+=(--cache-path "$PWEBAR_CACHE_PATH")
[[ "${PWEBAR_DISABLE_SANDBOX:-0}" == 1 ]] && BUILD_ARGS+=(--disable-sandbox)
# One pass, not two. Asking for --show-bin-path is itself a build invocation: it re-resolves
# and re-parses the package graph every time the app is assembled, for a path that the same
# arguments already determine.
# The same flags on both calls: a different set rebuilds everything. Only the app target is
# built, so the test target never meets `import Sparkle` (swift test builds the stub instead).
BUILD_ARGS+=(${SPARKLE_FLAGS[@]+"${SPARKLE_FLAGS[@]}"})
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
swift build "${BUILD_ARGS[@]}" --product PWEAIBar > /dev/null
BIN="$BIN_DIR/PWEAIBar"
[[ -f "$BIN" ]] || { echo "✗ $BIN not found"; exit 1; }

APP="${PWEBAR_APP_OUTPUT:-build/$APP_NAME.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/PWEAIBar"

# Drop the debug map, keep the symbol table. A release build is compiled with -g, and the linker
# leaves stabs naming each source folder on the build Mac, /Users/… included. `strings` cannot
# see them (they sit in __LINKEDIT), so ship-check passed 1.6.8 carrying 46 (2026-11-27), and the
# objects they point at are deleted with the scratch folder anyway. Function names stay, so crash
# reports still read; a debug build keeps the map for lldb. Before signing: strip breaks a signature.
[[ "$CONFIG" == release ]] && strip -S "$APP/Contents/MacOS/PWEAIBar"

# Sparkle's framework, as Xcode would embed it: nothing is built against the shipped copy, so no
# headers or module maps; and no XPC services, which are for sandboxed apps (this one is not).
# Its licence (MIT) travels with it.
SPARKLE_PLIST=""
if [[ -n "$SPARKLE_DIR" ]]; then
  FW="$APP/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$APP/Contents/Frameworks"
  ditto --norsrc --noextattr --noacl "$SPARKLE_DIR/Sparkle.framework" "$FW"
  for PART in Headers Modules PrivateHeaders XPCServices; do
    rm -rf "$FW/$PART" "$FW/Versions/B/$PART"
  done
  cp "$SPARKLE_DIR/LICENSE" "$APP/Contents/Resources/Sparkle LICENSE.txt"
  # Checks stay off until the reader turns them on; SUEnableAutomaticChecks=false also stops
  # Sparkle asking by itself. Once on, a new version downloads and installs on quit.
  SPARKLE_PLIST="
  <key>SUFeedURL</key><string>$SPARKLE_FEED</string>
  <key>SUPublicEDKey</key><string>$SPARKLE_KEY</string>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUEnableSystemProfiling</key><false/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUAutomaticallyUpdate</key><true/>"
fi

# SPM emits resources as a bundle beside the binary; carry it along or the fonts, the price
# list and the hook script all go missing at runtime.
for b in "$BIN_DIR"/*.bundle; do
  [[ -e "$b" ]] && cp -R "$b" "$APP/Contents/Resources/"
done

# Icon: the plain mark on navy, straight from the brand assets.
ICONSET="build/icon.iconset"
SRC="$(find Sources/PWEAIBar/Resources -name 'AppIcon512.png' | head -1)"
if [[ -n "$SRC" ]]; then
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 64 128 256 512; do
    sips -z $s $s "$SRC" --out "$ICONSET/icon_${s}x${s}.png" > /dev/null 2>&1
    sips -z $((s*2)) $((s*2)) "$SRC" --out "$ICONSET/icon_${s}x${s}@2x.png" > /dev/null 2>&1
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null || true
  rm -rf "$ICONSET"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>PWEAIBar</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <!-- Menu bar only: no Dock icon, no app switcher entry. -->
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 PWE Group Pty Ltd</string>$SPARKLE_PLIST
</dict>
</plist>
PLIST

# Sign with a real identity when the keychain has one, ad-hoc only as a fallback.
#
# This is not about distribution — Developer ID signing happens on the release machine. It is
# about the keychain: macOS grants access to a *signature*, so an ad-hoc build gets a fresh
# identity on every compile and re-asks for permission to read the Claude Code credential every
# single time. A stable Apple Development identity makes that grant stick across rebuilds.
IDENTITY="${PWEBAR_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
IDENTITY="$(security find-identity -v -p codesigning \
  | grep -E "Developer ID Application|Apple Development" | grep -v CSSMERR | head -1 \
  | sed -E 's/.*"(.*)".*/\1/' || true)"
fi
[[ -z "$IDENTITY" ]] && IDENTITY="-"
# The file provider's attributes, when the app is assembled inside iCloud (the default build/):
# codesign refuses a bundle carrying them.
xattr -cr "$APP" 2>/dev/null || true
if ! ./scripts/sign-app.sh "$APP" "$IDENTITY" 2>/dev/null; then
  IDENTITY="-"
  ./scripts/sign-app.sh "$APP" - 2>/dev/null || true
fi
echo "▸ Signed with: $IDENTITY"

# The app must link the framework it carries, through @rpath and nothing absolute: a build that
# lost PWEBAR_SPARKLE compiles the updater to a stub and would ship an app that never updates.
if [[ -n "$SPARKLE_DIR" ]]; then
  otool -L "$APP/Contents/MacOS/PWEAIBar" | grep -q "@rpath/Sparkle.framework/Versions/B/Sparkle" \
    || { echo "✗ PWEAIBar does not link Sparkle through @rpath"; exit 1; }
fi

# The gate this app went twelve releases without. SwiftPM's Bundle.module looks for resources at
# the .app root, then at an absolute build path; neither is where an .app keeps them, so every
# machine except this one crashed before the status item existed. The assembled app now has to
# prove, from inside itself, that every resource came from inside itself.
echo "▸ Self-check…"
if ! "$APP/Contents/MacOS/PWEAIBar" --selfcheck; then
  echo "✗ the assembled app cannot find its own resources — refusing to ship it"; exit 1
fi
echo "▸ Done: $APP"
