#!/bin/bash
#
# Build, sign and package PWE AI Bar as a distributable .dmg.
#
#   ./scripts/package.sh              build + sign + dmg
#   ./scripts/package.sh --notarize   also submit to Apple and staple the ticket
#
# RUN THIS ON THE RELEASE MACHINE. The Developer ID private key lives there, not on the
# development Mac — a build signed here is ad-hoc and Gatekeeper will refuse it everywhere else.
# The script still runs on a dev machine; it just prints the warning and produces a local dmg.
#
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PWE AI Bar"
TEAM_ID="2SQV3H5MH9"
# PWEBAR_VERSION, PWEBAR_DIST and PWEBAR_WORK are for scripts/update-test.sh, which packages a
# test build under another bundle ID without touching dist/ or a release's folders.
VERSION="${PWEBAR_VERSION:-$(cat VERSION)}"
DIST="${PWEBAR_DIST:-dist}"

# Everything that carries a signature is assembled outside the repository. iCloud Drive's file
# provider keeps re-attaching com.apple.FinderInfo to anything it manages, and codesign refuses
# to sign or verify a bundle carrying it — strip-then-sign is a race you lose intermittently.
# Only the finished disk image comes back into dist/.
WORK="${PWEBAR_WORK:-${TMPDIR:-/tmp}/pweaibar-release}"
BUILT="${PWEBAR_WORK:-${TMPDIR:-/tmp}/pweaibar-build}/$APP_NAME.app"
STAGE="$WORK/stage"
mkdir -p "$WORK"
# The compiler's scratch directory has to be outside the repository for the same reason (2026-09-16,
# Swift 6.4): the build now signs the resource bundle as it produces it, and codesign refuses a
# bundle carrying the com.apple.FinderInfo the file provider keeps re-attaching. With `.build` in
# iCloud the release fails at its first step, before anything is signed.
export PWEBAR_BUILD_ROOT="${PWEBAR_BUILD_ROOT:-${TMPDIR:-/tmp}/pweaibar-spm}"

NOTARIZE=0
[[ "${1:-}" == "--notarize" ]] && NOTARIZE=1

# ---------------------------------------------------------------- pick identity
IDENTITY="$(security find-identity -v -p codesigning \
  | grep "Developer ID Application" | grep -v CSSMERR | head -1 \
  | sed -E 's/.*"(.*)".*/\1/' || true)"
KIND="developer-id"
if [[ -z "$IDENTITY" ]]; then IDENTITY="-"; KIND="ad-hoc"; fi
echo "▸ Signing identity : $IDENTITY  ($KIND)"

if [[ "$KIND" != "developer-id" ]]; then
  cat <<'WARN'

  ⚠  No "Developer ID Application" identity in this keychain.
     The .dmg will build, but Gatekeeper will block it on any other Mac and it
     cannot be notarised. This is expected on the development machine — do the
     release build on the machine that holds the private key.

WARN
fi

PWEBAR_APP_OUTPUT="$BUILT" ./scripts/build-app.sh release
APP="$BUILT"
mkdir -p "$DIST"
# Hyphenated, not "PWE AI Bar 1.0.0.dmg": GitHub mangles spaces in a release asset name and a
# Homebrew cask would then need a percent-encoded url. The volume name keeps the spaces.
DMG="$DIST/${APP_NAME// /-}-$VERSION.dmg"

# An image without the updater would leave every copy installed from it on that version for good.
[[ -d "$APP/Contents/Frameworks/Sparkle.framework" ]] \
  || { echo "✗ the app was built without Sparkle (07 TOOLS/sparkle-deps.sh) — not packaging it"; exit 1; }

echo "▸ Signing…"
./scripts/sign-app.sh "$APP" "$IDENTITY" --release
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/    /'

# Staple, waiting for the ticket if Apple has not published it yet. Right after "Accepted" the
# ticket's record can still be missing: stapler fails with "Record not found", error 65 (AI Bar's
# app, 2026-10-18, stapled fine on a retry seconds later). Five tries, ten seconds apart.
staple() {
  local i
  for i in 1 2 3 4 5; do
    xcrun stapler staple "$1" >/dev/null 2>&1 && { xcrun stapler validate "$1"; return 0; }
    echo "    ticket not published yet — retrying in 10 s ($i/5)"; sleep 10
  done
  echo "✗ could not staple $(basename "$1")"; xcrun stapler staple "$1"; exit 1
}

# The app gets its own ticket before it goes into the image. Stapling only the image left the
# installed app without one (2026-10-16: `stapler validate` on /Applications/PWE AI Bar.app), so
# its first launch had to reach Apple to be recognised. Loan Bar and Lumen Bar already did this.
if [[ "$NOTARIZE" == "1" ]]; then
  [[ "$KIND" == "developer-id" ]] || { echo "✗ Notarisation needs a Developer ID identity."; exit 1; }
  PROFILE="${NOTARY_PROFILE:-PWE_NOTARY}"
  echo "▸ Submitting the app to Apple (profile: $PROFILE)…"
  ditto -c -k --keepParent "$APP" "$WORK/app.zip"
  SUBMIT="$(xcrun notarytool submit "$WORK/app.zip" --keychain-profile "$PROFILE" --wait 2>&1)" || true
  rm -f "$WORK/app.zip"
  echo "$SUBMIT" | sed 's/^/    /'
  if ! grep -q "status: Accepted" <<<"$SUBMIT"; then
    ID="$(grep -m1 "  id: " <<<"$SUBMIT" | awk '{print $2}')"
    echo "✗ Apple did not accept the app."
    [[ -n "$ID" ]] && xcrun notarytool log "$ID" --keychain-profile "$PROFILE" 2>&1 | sed 's/^/    /'
    exit 1
  fi
  staple "$APP"
fi

echo "▸ Disk image…"
rm -rf "$STAGE" "$DMG"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

# The menu-bar-only design is the most common "I installed it and nothing happened" report,
# and the DMG window is the last place we can say so before the customer is on their own.
cat > "$STAGE/Read Me First.txt" <<'READ'
PWE AI Bar                               （中文在下面）
────────────────────────────────────────────────────────────

INSTALL
  Drag PWE AI Bar onto the Applications folder beside it, then
  open it from your Applications folder.

IT LIVES IN THE MENU BAR
  There is no Dock icon. Look for the wing at the top right of
  your screen, near the clock.

  Click it for the panel. Right-click for settings and quit.

FIRST LAUNCH
  If you use Claude Code on this Mac, there is nothing to set
  up: the app reads the login Claude Code already has. It does
  not ask for a password and never changes that login.

  If something is missing, the panel says what, with a button.

SESSION ALERTS (optional)
  Settings → Sources → Session events → Install adds three
  hooks to Claude Code, so the app can tell you when Claude is
  waiting on you. Remove, in the same place, takes them out
  again. Do that before you delete the app.

────────────────────────────────────────────────────────────

安装
  把 PWE AI Bar 拖进旁边的「应用程序」文件夹，再从那里打开。

它在菜单栏里
  没有程序坞图标。看屏幕右上角、时钟旁边的那只翅膀。
  点一下打开面板，右键是设置和退出。

第一次打开
  这台 Mac 上用着 Claude Code 的话，什么都不用设：app 直接读
  Claude Code 已有的登录。它不问密码，也从不改动那份登录。
  缺什么，面板会说，并给一个按钮。

会话提醒（可选）
  设置 → 数据来源 → 会话事件 → 安装，会给 Claude Code 加三个
  钩子，Claude 停下来等你时 app 才能提醒你。同一处的「移除」
  可以拿掉。删掉 app 之前先移除。

PWE · 天域出品
READ

IMAGE="$WORK/image.dmg"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$IMAGE" > /dev/null
rm -rf "$STAGE"
# The image is signed too, so the download itself carries a valid signature.
[[ "$IDENTITY" == "-" ]] || codesign --force --sign "$IDENTITY" --timestamp "$IMAGE"

if [[ "$NOTARIZE" == "1" ]]; then
  [[ "$KIND" == "developer-id" ]] || { echo "✗ Notarisation needs a Developer ID identity."; exit 1; }
  # Credentials come from a keychain profile you create once on the release machine:
  #   xcrun notarytool store-credentials PWE_NOTARY \
  #     --apple-id <apple-id> --team-id 2SQV3H5MH9 --password <app-specific-password>
  PROFILE="${NOTARY_PROFILE:-PWE_NOTARY}"
  echo "▸ Submitting to Apple (profile: $PROFILE)…"
  # --wait exits 0 on a finished submission whatever Apple decided, so the status has to be
  # read rather than inferred; on a rejection the log is the only thing that says why.
  # `|| true`: a plain assignment inherits the substitution's status, so an upload failure or a
  # bad profile aborted the script one line before the output that says which — on exactly the
  # failures where Apple's message is the only clue the operator has.
  SUBMIT="$(xcrun notarytool submit "$IMAGE" --keychain-profile "$PROFILE" --wait 2>&1)" || true
  echo "$SUBMIT" | sed 's/^/    /'
  if ! grep -q "status: Accepted" <<<"$SUBMIT"; then
    ID="$(grep -m1 "  id: " <<<"$SUBMIT" | awk '{print $2}')"
    echo "✗ Apple did not accept the disk image."
    [[ -n "$ID" ]] && xcrun notarytool log "$ID" --keychain-profile "$PROFILE" 2>&1 | sed 's/^/    /'
    exit 1
  fi
  staple "$IMAGE"
fi

cp "$IMAGE" "$DMG"
rm -f "$IMAGE"
echo "▸ Done: $DMG"
echo "    $(du -h "$DMG" | cut -f1)   sha256 $(shasum -a 256 "$DMG" | cut -c1-16)…"

# Sparkle's signature over the finished image (07 TOOLS/AUTO-UPDATE.md §2 step 7): after the
# staple, because stapling changes the bytes. The private key stays in the login keychain under
# the account pwe-tools; without --account, sign_update would use another key and installed
# copies would refuse the update. The tools site puts these values in updates/aibar.xml.
if [[ "$NOTARIZE" == "1" ]]; then
  echo "▸ Signing the image for Sparkle…"
  TOOLS="$(cd "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../.." 2>/dev/null && pwd || true)"
  [[ -f "$TOOLS/sparkle-deps.sh" ]] || TOOLS=".."
  SIGN_UPDATE="${PWE_SPARKLE_DIR:-$(zsh "$TOOLS/sparkle-deps.sh")}/bin/sign_update"
  SPARKLE_SIG="$("$SIGN_UPDATE" --account pwe-tools "$DMG")" \
    || { echo "✗ sign_update failed — the site cannot offer this image as an update"; exit 1; }
  [[ "$SPARKLE_SIG" == *'sparkle:edSignature="'*'" length="'* ]] \
    || { echo "✗ sign_update printed no signature: $SPARKLE_SIG"; exit 1; }
  BUILD="$(defaults read "$APP/Contents/Info" CFBundleVersion)"
  echo "    $SPARKLE_SIG"
  echo "    CFBundleVersion $BUILD"
  # Kept beside the image for release.sh and for whoever writes the feed.
  printf '%s\nbuild="%s"\n' "$SPARKLE_SIG" "$BUILD" > "$DIST/SPARKLE.txt"
fi
