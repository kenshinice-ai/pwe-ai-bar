# Homebrew cask for PWE AI Bar, published to kenshinice-ai/homebrew-tap.
#
#   brew install --cask kenshinice-ai/tap/pwe-ai-bar
#
# scripts/release.sh rewrites version and sha256 here and pushes the result to the tap, so
# this file should not be edited by hand for a release.

cask "pwe-ai-bar" do
  version "1.6.8"
  sha256 "a3231957fe1e494369c185509797af46c62d525f2bc14f4eee5fc997253753d1"

  url "https://github.com/kenshinice-ai/pwe-ai-bar/releases/download/v#{version}/PWE-AI-Bar-#{version}.dmg"
  name "PWE AI Bar"
  desc "Menu-bar quota meter and sentinel for AI coding tools"
  homepage "https://github.com/kenshinice-ai/pwe-ai-bar"

  # From 1.7.0 the app updates itself with Sparkle. Without this, `brew upgrade` and the app's
  # own update overwrite each other and brew's record of the version goes stale.
  auto_updates true
  depends_on macos: :ventura
  depends_on arch: :arm64

  app "PWE AI Bar.app"

  # A menu-bar app is almost always running when its upgrade arrives. Without this, brew swaps
  # the bundle underneath the live process: the old code keeps running, the menu bar keeps
  # showing the old version, and the upgrade looks like it did nothing at all.
  uninstall quit: "com.paradiseproduction.pweaibar"

  # Deliberately not listed: the three hooks the app can add to ~/.claude/settings.json. That
  # file is the customer's own Claude Code configuration and it is merged into, not owned —
  # zapping it would take their settings with it. Settings ▸ 会话事件 removes the hooks.
  zap trash: [
    "~/.cache/pwe-ai-bar",
    "~/Library/Application Support/PWE AI Bar",
    "~/Library/Caches/PWE AI Bar",
    "~/Library/HTTPStorages/com.paradiseproduction.pweaibar",
    "~/Library/Preferences/com.paradiseproduction.pweaibar.plist",
  ]
end
