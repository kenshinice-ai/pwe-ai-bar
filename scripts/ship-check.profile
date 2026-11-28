# PWE AI Bar — what ../ship-check.sh allows in this app (pwe-release, references/apps.md).
#   ../ship-check.sh "<PWE AI Bar.app>" --profile scripts/ship-check.profile --source Sources
# Four Mach-O from 1.7.0: PWEAIBar, and Sparkle's Sparkle, Autoupdate and Updater, which link
# through @rpath inside the bundle. None of them has entitlements.

# Where it looks for the Claude and Codex CLIs and for Devin's credentials
# (Providers/ClaudeRenewer.swift, CodexAppServer.swift, ExtraProviders.swift).
allow \.local/bin/(claude|codex)
allow \.local/share/devin/credentials\.toml

# Loopback: a test update feed may be plain http on 127.0.0.1 only (Core/Updater.swift).
# The shipped feed is https and sits in the signed Info.plist.
allow ^127\.0\.0\.1$
