#!/bin/bash
#
# Sign an assembled PWE AI Bar.app, inside out.
#
#   scripts/sign-app.sh <App.app> <identity> [--release]
#
# Sparkle's parts first, in Sparkle's documented order (Autoupdate, Updater.app, then the
# framework), then the app. `codesign --deep` did this job until 1.6.8, when the app was one
# Mach-O; with a framework inside, --deep signs the nested code in whatever order it finds it and
# gives every part the app's options. --release adds the hardened runtime and a secure timestamp,
# which notarisation requires of every Mach-O in the bundle. Identity "-" is ad-hoc.
set -euo pipefail
APP="${1:?usage: sign-app.sh <App.app> <identity> [--release]}"
IDENTITY="${2:?usage: sign-app.sh <App.app> <identity> [--release]}"
OPTIONS=(--timestamp=none)
[[ "${3:-}" == "--release" && "$IDENTITY" != "-" ]] && OPTIONS=(--options runtime --timestamp)

PARTS=()
FW="$APP/Contents/Frameworks/Sparkle.framework"
[[ -d "$FW" ]] && PARTS+=("$FW/Versions/B/Autoupdate" "$FW/Versions/B/Updater.app" "$FW")
PARTS+=("$APP")
for PART in "${PARTS[@]}"; do
  codesign --force "${OPTIONS[@]}" --sign "$IDENTITY" "$PART"
done
codesign --verify --deep --strict "$APP"
