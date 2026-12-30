# Homebrew cask for PWE AI Bar, published to kenshinice-ai/homebrew-tap.
#
#   brew install --cask kenshinice-ai/tap/pwe-ai-bar
#
# scripts/release.sh rewrites version and sha256 here and pushes the result to the tap, so
# this file should not be edited by hand for a release.

cask "pwe-ai-bar" do
  version "1.8.0"
  sha256 "b1d33b077e52a24fb4a16d4424368200acb49e4ed3f7684db79d6bfdf70b3fc8"

  url "https://github.com/kenshinice-ai/pwe-ai-bar/releases/download/v#{version}/PWE-AI-Bar-#{version}.dmg"
  name "PWE AI Bar"
  desc "Menu-bar quota meter and sentinel for AI coding tools"
  homepage "https://github.com/kenshinice-ai/pwe-ai-bar"

  # From 1.7.0 the app updates itself with Sparkle. With this, `brew upgrade` compares the app's
  # own version and replaces only a copy older than this cask (Homebrew 6.0.0).
  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :ventura

  app "PWE AI Bar.app"

  # A menu-bar app is almost always running when its upgrade arrives. Without this, brew swaps
  # the bundle underneath the live process: the old code keeps running, the menu bar keeps
  # showing the old version, and the upgrade looks like it did nothing at all.
  uninstall quit: "com.paradiseproduction.pweaibar"

  # Deliberately not listed: the three hooks the app can add to ~/.claude/settings.json. That
  # file is the customer's own Claude Code configuration and it is merged into, not owned —
  # zapping it would take their settings with it. Turning off Settings ▸ Tools ▸ "Know when
  # Claude is waiting" removes the hooks, and so does `PWEAIBar --remove-hooks` (from 1.7.2).
  #
  # So the hook script, ~/.cache/pwe-ai-bar/pwe-ai-bar-hook.sh, stays too. Hooks left behind still
  # call it, and without the file every one of those calls fails.
  zap trash: [
    "~/.cache/pwe-ai-bar/event-state.json",
    "~/.cache/pwe-ai-bar/events",
    "~/.cache/pwe-ai-bar/events.jsonl",
    "~/Library/Application Support/PWE AI Bar",
    "~/Library/Caches/com.paradiseproduction.pweaibar",
    "~/Library/Caches/PWE AI Bar",
    "~/Library/HTTPStorages/com.paradiseproduction.pweaibar",
    "~/Library/Preferences/com.paradiseproduction.pweaibar.plist",
  ]

  caveats <<~EOS
    If you turned on "Know when Claude is waiting", turn it off before you uninstall:
    PWE AI Bar > Settings > Tools
  EOS
end
