#!/bin/bash
#
# The update, end to end, on this Mac (07 TOOLS/AUTO-UPDATE.md §2 step 10): an older build
# updates itself to a notarised newer one from a signed feed served on 127.0.0.1.
#
#   scripts/update-test.sh build <new-version>   build both apps, notarise the new one, write the feed
#   scripts/update-test.sh run <scenario>        launch the older build against the feed
#   scripts/update-test.sh status                versions, Sparkle's settings, the requests it made
#   scripts/update-test.sh stop                  quit the app the way a person does, stop the server
#   scripts/update-test.sh clean                 remove the builds and the test preferences
#
# Scenarios: on        the switch is on: download by itself, install on quit
#            migrated  the 1.6.x switch was on: checks on, shown first, not installed
#            off       never asked: no request at all
#            tampered  the feed was changed after signing: refused, nothing downloaded
#
# Both builds carry the bundle ID com.paradiseproduction.pweaibar.updatetest. Sparkle keeps its
# settings in the app's preferences, and under the real ID a test would leave the installed app
# with checks already on (Lumen Bar's test had to delete them afterwards). The feed and the image
# are signed with the real update key (login keychain, account pwe-tools), so RUN THIS ON THE
# RELEASE MACHINE. `build` submits one image to Apple's notary service.
#
# Watch what the updater does:
#   /usr/bin/log stream --info --predicate 'subsystem == "com.paradiseproduction.pweaibar"'
set -euo pipefail
cd "$(dirname "$0")/.."

TEST_ID="com.paradiseproduction.pweaibar.updatetest"
ROOT="$HOME/Library/Caches/pwe-aibar-update-test"     # outside iCloud and outside $TMPDIR's sweep
APP="$ROOT/install/PWE AI Bar.app"
SERVE="$ROOT/serve"
PORT="${PWEBAR_TEST_PORT:-8791}"
FEED="http://127.0.0.1:$PORT/aibar.xml"
TOOLS="$(cd "$(git rev-parse --path-format=absolute --git-common-dir)/../.." && pwd)"
[[ -f "$TOOLS/sparkle-deps.sh" ]] || TOOLS=".."

sparkle() { PWE_SPARKLE_DIR="${PWE_SPARKLE_DIR:-$(zsh "$TOOLS/sparkle-deps.sh")}"; export PWE_SPARKLE_DIR; }
version_of() { defaults read "$1/Contents/Info" CFBundleShortVersionString; }
stop_pid() {  # stop_pid <pidfile>: by PID, never by job number or name
  [[ -f "$1" ]] || return 0
  local pid; pid="$(cat "$1")"
  kill "$pid" 2>/dev/null || true
  rm -f "$1"
}

case "${1:-}" in
build)
  NEW="${2:?usage: update-test.sh build <new-version>}"
  OLD="$(cat VERSION)"
  sparkle
  mkdir -p "$ROOT/install" "$SERVE" "$ROOT/dist"
  export PWEBAR_BUNDLE_ID="$TEST_ID" PWEBAR_WORK="$ROOT/work" PWEBAR_DIST="$ROOT/dist"
  export PWEBAR_BUILD_ROOT="$ROOT/spm"

  echo "══ new: $NEW, notarised ══"
  PWEBAR_VERSION="$NEW" ./scripts/package.sh --notarize
  cp "$ROOT/dist/PWE-AI-Bar-$NEW.dmg" "$SERVE/"
  # shellcheck disable=SC1090
  SIG="$(head -1 "$ROOT/dist/SPARKLE.txt")"

  echo "══ old: $OLD, signed, not notarised (it never leaves this Mac) ══"
  IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
  PWEBAR_VERSION="$OLD" PWEBAR_SIGN_IDENTITY="$IDENTITY" PWEBAR_APP_OUTPUT="$ROOT/work/old/PWE AI Bar.app" \
    ./scripts/build-app.sh release
  ./scripts/sign-app.sh "$ROOT/work/old/PWE AI Bar.app" "$IDENTITY" --release
  rm -rf "$ROOT/old.app"; ditto "$ROOT/work/old/PWE AI Bar.app" "$ROOT/old.app"

  echo "══ feed ══"
  cat > "$SERVE/aibar.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>PWE AI Bar</title>
    <item>
      <title>$NEW</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$NEW</sparkle:version>
      <sparkle:shortVersionString>$NEW</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <enclosure url="http://127.0.0.1:$PORT/PWE-AI-Bar-$NEW.dmg" $SIG type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
  "$PWE_SPARKLE_DIR/bin/sign_update" --account pwe-tools "$SERVE/aibar.xml"
  "$PWE_SPARKLE_DIR/bin/sign_update" --account pwe-tools --verify "$SERVE/aibar.xml" && echo "✓ feed signed and verified"
  # The same feed with one character of the version changed after signing.
  sed "s|<title>$NEW</title>|<title>$NEW </title>|" "$SERVE/aibar.xml" > "$SERVE/tampered.xml"
  echo "✓ built: old $OLD, new $NEW, feed $FEED"
  ;;

run)
  SCENARIO="${2:?usage: update-test.sh run on|migrated|off|tampered}"
  [[ -d "$ROOT/old.app" ]] || { echo "✗ run 'update-test.sh build <new-version>' first"; exit 1; }
  "$0" stop >/dev/null 2>&1 || true
  rm -rf "$APP"; ditto "$ROOT/old.app" "$APP"
  defaults delete "$TEST_ID" >/dev/null 2>&1 || true
  URL="$FEED"
  case "$SCENARIO" in
    on)       defaults write "$TEST_ID" updateChecks -bool true
              defaults write "$TEST_ID" SUEnableAutomaticChecks -bool true ;;
    migrated) defaults write "$TEST_ID" updateChecks -bool true ;;
    off)      ;;
    tampered) defaults write "$TEST_ID" updateChecks -bool true
              defaults write "$TEST_ID" SUEnableAutomaticChecks -bool true
              URL="http://127.0.0.1:$PORT/tampered.xml" ;;
    *) echo "✗ unknown scenario $SCENARIO"; exit 1 ;;
  esac

  # A server that writes down every header it is sent: the settings note says what a check
  # carries, and this log is where that sentence is checked.
  cat > "$ROOT/server.py" <<'PY'
import http.server, sys, functools
class H(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        with open(sys.argv[3], "a") as log:
            log.write(f"{self.command} {self.path}\n")
            for k, v in self.headers.items(): log.write(f"    {k}: {v}\n")
        super().do_GET()
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])),
                                functools.partial(H, directory=sys.argv[2])).serve_forever()
PY
  : > "$ROOT/requests.log"
  python3 -I "$ROOT/server.py" "$PORT" "$SERVE" "$ROOT/requests.log" &
  echo $! > "$ROOT/server.pid"
  PWE_UPDATE_FEED="$URL" "$APP/Contents/MacOS/PWEAIBar" >/dev/null 2>&1 &
  echo $! > "$ROOT/app.pid"
  echo "✓ $SCENARIO: $(version_of "$APP") running (pid $(cat "$ROOT/app.pid")), feed $URL, server pid $(cat "$ROOT/server.pid")"
  echo "  when done: scripts/update-test.sh stop"
  ;;

status)
  echo "installed : $(version_of "$APP" 2>/dev/null || echo none)"
  echo "running   : $(pgrep -F "$ROOT/app.pid" 2>/dev/null || echo no)"
  echo "settings  :"; defaults read "$TEST_ID" 2>/dev/null | grep -E "updateChecks|SU" | sed 's/^/  /' || true
  echo "requests  :"; sed 's/^/  /' "$ROOT/requests.log" 2>/dev/null || true
  ;;

stop)
  # Quit the way the Quit button does (terminate, not a signal): install-on-quit is the path a
  # reader takes. Then wait for Sparkle's installer, which outlives the app, to finish.
  # After "Install Update" Sparkle relaunches the app under a new pid, so app.pid can name a
  # process that is gone while the updated copy runs on (2026-12-04). Find it by its path then.
  if ! { [[ -f "$ROOT/app.pid" ]] && pgrep -F "$ROOT/app.pid" >/dev/null 2>&1; }; then
    pgrep -f "$APP/Contents/MacOS/PWEAIBar" | head -1 > "$ROOT/app.pid.new" || true
    if [[ -s "$ROOT/app.pid.new" ]]; then mv "$ROOT/app.pid.new" "$ROOT/app.pid"; else rm -f "$ROOT/app.pid.new"; fi
  fi
  if [[ -f "$ROOT/app.pid" ]] && pgrep -F "$ROOT/app.pid" >/dev/null 2>&1; then
    swift -e 'import AppKit
if let app = NSRunningApplication(processIdentifier: pid_t(CommandLine.arguments[1])!) { app.terminate() }' "$(cat "$ROOT/app.pid")" 2>/dev/null \
      || kill "$(cat "$ROOT/app.pid")" 2>/dev/null || true
    for _ in $(seq 1 30); do pgrep -F "$ROOT/app.pid" >/dev/null 2>&1 || break; sleep 0.5; done
  fi
  rm -f "$ROOT/app.pid"
  for _ in $(seq 1 60); do pgrep -f "$ROOT/install/.*Autoupdate|Autoupdate.*$TEST_ID" >/dev/null 2>&1 || break; sleep 0.5; done
  stop_pid "$ROOT/server.pid"
  echo "✓ stopped. installed: $(version_of "$APP" 2>/dev/null || echo none)"
  ;;

clean)
  "$0" stop >/dev/null 2>&1 || true
  defaults delete "$TEST_ID" >/dev/null 2>&1 || true
  rm -rf "$ROOT"
  echo "✓ removed $ROOT and the preferences of $TEST_ID"
  ;;

*) sed -n '3,22p' "$0"; exit 1 ;;
esac
