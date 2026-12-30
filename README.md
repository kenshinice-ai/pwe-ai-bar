<div align="center">

# PWE AI Bar

**Every AI coding quota you have, in the 22 points beside your clock.**
But its real job is to find you at the moment it is your turn.

[![Download](https://img.shields.io/badge/download-latest%20release-0E1729?style=flat-square)](https://github.com/kenshinice-ai/pwe-ai-bar/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-13%2B-A16207?style=flat-square)](#install)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-A16207?style=flat-square)](#install)
[![License](https://img.shields.io/badge/license-MIT-0E1729?style=flat-square)](LICENSE)

*PWE · 天域出品*

**English** · [简体中文](README.zh-Hans.md)

<img src="docs/menubar-en.png" alt="Menu bar readout" width="257">

<img src="docs/panel-en-dark.png" alt="Panel, dark" width="330"> <img src="docs/panel-en-light.png" alt="Panel, light" width="330">

<sub>English and 简体中文, following the Mac or set in the app. The panels are real usage on the author's Mac (1.8.0, 2026-12-30); the menu bar strip uses sample figures, drawn by the app.</sub>

</div>

---

## Install

```bash
brew install --cask kenshinice-ai/tap/pwe-ai-bar
```

Or download the `.dmg` from [pwestudio.site/aibar](https://pwestudio.site/aibar). They are the same
file, signed and notarised by Apple — **it opens with no security warning**, no right-click "Open",
nothing to allow in privacy settings. If your copy warns you, it is not one of ours.

Requires **macOS 13 or later on an Apple Silicon Mac**. There is no Intel build. The automatic tests
run on macOS 15; on 13 and 14 nothing tests it automatically.

**English and 简体中文**, switchable in settings. The default follows the system — but following
the system is not enough on its own: plenty of Chinese speakers run macOS in English on purpose
and would never see the Chinese build, so both are offered explicitly.

If you are already signed in to Claude Code, the app reuses that login — no re-entering an account,
and no keychain authorisation dialog either. Why not, below.

**Uninstalling.** If you turned on "Know when Claude is waiting", turn it off first, in
**Settings → Tools**. Then `brew uninstall --cask pwe-ai-bar`, or drag the app to the Bin. The
hooks live in Claude Code's own settings, so deleting the app does not take them with it.

---

## What it does

### The dashboard

- **Claude Code**'s five-hour and weekly windows as real percentages from `/api/oauth/usage`,
  with model-scoped limits listed separately, and the prepaid balance when there is one
- **Codex**, read from its own app server, with no credentials at all — including the free resets
  OpenAI has granted the account and when they expire, and any credits left
- The current session's context usage
- Five more, read-only (see the table below)
- **A trophy page**: what the same work would have cost at API list prices, the return against your
  actual plan, a breakdown by model, project and day, over a date range you choose. It is a page of the panel
- **A card to share**: that return as one picture, copied, saved as JPEG or PDF, or sent through the macOS
  share menu. It is made on your Mac, names no project, and the dollar amounts can be left off

What needs you is at the top, with its button: Claude waiting for an answer, or a login to renew.
The quotas keep their order whatever they read, and one button at the foot says how old the
figures are and reads them again.

<img src="docs/settings-en.png" alt="Settings, the Display page, with a live preview of the menu bar" width="520">

<sub>Settings has four pages. The strip at the top of Display is the menu bar as it will look; the figures here are samples.</sub>

### The endurance gauge

The top of the panel is a countdown bar. The largest number below it answers exactly one question:
**at this pace, do you reach the reset?**

Codex reports whole percents and Claude tenths of one, and long plateaus are normal. The error is
not Gaussian noise to be smoothed away — it is quantisation. So there is no regression here, no
EWMA and no Kalman filter: all three would be averaging an ε that does not exist. Two bounds
instead, over a span of *S* hours:

```
rate.low  = max(0, Δp − s) / S        s = 1 for Codex, 0.1 for Claude
rate.high = (Δp + s) / S
```

One expression, three properties worth having. A plateau yields only an upper bound, which gives a
*lower* bound on endurance — so it can say "at least this long" and mean it. A single-step jump has
a lower bound of zero, so one step can never announce that you are going to run out. And a burst
decays on its own as *S* grows. The width of the interval is where the uncertainty goes; there is
no confidence knob because there does not need to be one. Seven verdicts, each with its own tone.

Full specification: [docs/FORECAST_ENGINE_SPEC_2026-09-06.md](docs/FORECAST_ENGINE_SPEC_2026-09-06.md)

### The sentinel

The dashboard is the part a dozen other tools already do. This is the part actually worth
installing something for:

- **Your quota reset** — it tells you when you can start again, rather than you checking
- **Claude is waiting on you** — a permission prompt has stalled; the menu bar steps aside and a
  notification arrives
- **You walked away** — more than five minutes from the keyboard and the alert forwards to your
  phone through ntfy or Bark

Session events need hooks: turn on **Settings → Tools → Know when Claude is waiting**. Three hooks are
merged into your existing `~/.claude/settings.json` rather than written over it, after validating
it and keeping a byte-for-byte backup; installation stops on a config that is corrupt, unreadable
or a symlink, and installing twice does not add them twice.

| Hook | What it is for |
|---|---|
| `Notification` | Claude has stopped and is waiting → the menu bar steps aside, a notification arrives |
| `UserPromptSubmit` | You replied → the waiting state clears within seconds, rather than at the end of the turn |
| `Stop` | Task finished → alert only if you have walked away |

`UserPromptSubmit` records no text at all — its payload is the thing you just typed, and this event
only needs to end the waiting state. Approving a permission prompt sends no event, so while a session
is waiting the app checks that session's own logs, its subagents' included, for the call being
started, refused or finished. Claude Code does not say which call is asking, so when several are out
at once the wait ends when all of them are settled.

---

## It does not ask for your password

macOS checks keychain access per record, per program. Claude Code creates its login record with
`/usr/bin/security`, so the record admits that tool — and this app reads the record through the same
tool, with the same command Claude Code uses. **So the read is silent**: no dialog, no "Always
Allow", and nothing to grant again after an update or after Claude Code signs in again. The cost is
one subprocess of about 20 ms, run only when the record has changed or five minutes have passed.

**It only reads.** The app never renews the login and never writes to that record. Up to 1.4.0 it
did both, and it cost a real login: on 8 September 2026 three renewals on one machine could not be
written back, and that machine's CLI had to sign in again. What reading only costs is under "Before
you install".

The token goes to `api.anthropic.com` and nowhere else. **No telemetry, no crash reporting, and no
account of any kind.** The only other requests are for updates, off until you turn on "Install new
versions automatically" or choose "Check for Updates…". They go to `pwestudio.site`, for the list of
versions and, with the switch on, the current model prices once a day. They carry the app's name and
version and, like any web request, your language setting.

The diagnostics print no tokens, account identifiers or server bodies:

| Command | What it does |
|---|---|
| `--cred` | Configuration only |
| `--credentials` | Queries the quota, read-only, and prints when Claude Code last wrote its login and when it expires |
| `--credprobe` | Reads Claude Code's login once through the security tool and prints how long that took |
| `--popover` | Opens the real panel and prints its geometry |

---

## Why the eight are all different

| | How it is read | Authorisation? |
|---|---|---|
| **Claude Code** | `api.anthropic.com/api/oauth/usage`, credential read back exactly the way the CLI writes it | none |
| **Codex** | `account/rateLimits/read` on `codex app-server`; falls back to the rollout log | none |
| **Cursor** | the editor's own `state.vscdb`, then Connect RPC to `api2.cursor.sh` | none |
| **GitHub Copilot** | plugin config → `gh`'s hosts.yml → `gh`'s keychain item, then `copilot_internal/user` | none |
| **Devin** | `~/.local/share/devin/credentials.toml`, then `server.codeium.com` | none |
| **Grok** | `~/.grok/auth.json`, then `cli-chat-proxy.grok.com` | none |
| **Antigravity** | Google's OAuth document in the keychain, then Cloud Code | none |
| **Gemini** | **Not readable.** The desktop app keeps only a settings database with no quota field; the CLI's `gemini_cli.token.usage` is a token count, not a quota | — |

We did not choose eight different methods for eight tools — each of them decided what it writes to
disk, and this is what is there.

Three rules hold for every provider:

- **Read-only.** No token is refreshed, no credential file is written. Someone else's login is
  theirs to manage, and the worst thing this app could do is tear a session in half and log
  somebody out of the tool they are working in.
- **Nothing uninvited.** No credential found means not installed, and no request is made. The
  keychain is stricter still: an item is only ever asked for when that app is installed on this
  Mac — asking about a tool that is not there manufactures a password prompt out of nothing.
- **Bounded.** Every subprocess has a deadline and every request a timeout, and one slow provider
  does not hold up the rest (parallel, not queued).

**Only Claude Code and Codex are on by default.** The other five are listed in settings, showing
whether they were detected, and you switch them on yourself — switching one on means sending a
credential found on your Mac to a vendor you did not ask us to contact. Every other permission this
app has is given rather than taken, and an outbound request carrying a token should not be the
exception.

---

## Before you install

Better said here than discovered later.

- **Claude Code and Codex are the two that are proven.** The other five — Cursor, Copilot, Devin,
  Grok, Antigravity — have never been checked against a real account, because none of them is
  installed on the machine this was built on. They are read-only, gated on the app being present,
  and time out; but "it should work" is not "it works". Three of them report the reading inverted
  (Devin and Antigravity report what is **left**, Cursor and Grok what is **used**), and a test
  watches that specifically.
- **It reads your Claude Code login and never renews it.** The app used to renew an expired token
  itself and write the replacement back; since 1.5.0 renewing is left to Claude Code, which can store
  what it renews. The trade: if you have not used Claude Code for a while and its login has expired,
  the quota stops updating. The panel says so and offers **Open Claude Code** — using it once renews
  the login, and the numbers come back on their own.
- **The subscription price comes from a table.** Pro and Max monthly prices ship in `pricing.json`
  and are picked by the plan the server says the account is on; **the trophy page lets you change it, in
  USD or AUD**. When the tier cannot be determined the page shows the equivalent cost and **no return
  multiple** — a ratio built on a price nobody confirmed reads exactly as confidently as a correct
  one. The return counts Claude's share only: Codex is paid for separately, so its turns are in the
  equivalent cost and not in the multiple.

---

## Building from source

One third-party library: [Sparkle](https://sparkle-project.org) 2.9.6 (MIT), which installs updates.
`scripts/build-app.sh` fetches it through `../sparkle-deps.sh` and links it; `swift test` and CI build
without it, against a stand-in that never checks.

```bash
swift test                      # more than 250 tests
./scripts/build-app.sh          # assembles and signs into build/PWE AI Bar.app
open "build/PWE AI Bar.app"
```

A local build is ad-hoc or Apple Development signed and runs only on the machine that made it;
Developer ID signing and notarisation happen on the release machine.

The string tables are a **build gate**, not a reminder: `Tools/loccheck` runs before anything is
compiled and fails on a key used in the sources but missing from `zh-Hans.lproj`, on a translation
nothing uses any more, and on one key given two different English texts. English lives at each call
site and `en.lproj` is generated from it, so drift is possible in one direction only.

Before changing anything, read **[docs/MECHANISMS.md](docs/MECHANISMS.md)** — it covers the mechanisms
that are not obvious from the code (why no keychain dialog appears, why the Claude Code login
is only read and never renewed, why the rate is an interval, and how the localisation fails *silently* if you move
one directory), and for each of them, what the previous version got wrong. The full design document
is [docs/design.html](docs/design.html).

---

## Licence

The source is [MIT](LICENSE) — this app reads your credentials, so you should be able to see what
it does with them and build a copy yourself to check.

**The brand is not included**: the names, the wing mark and its vector data, the application icon
and the slogan. Fork it, change it, redistribute it — but a redistributed build must not carry the
wing or use the PWE or Paradise Production names in a way that suggests it is the official release.
Replace `Sources/PWEAIBar/Brand/` and the application name with your own.

PWE AI Bar is free and will stay that way: nothing is locked, and the app never asks. If it has
earned a place in your menu bar, [pwestudio.site/support](https://pwestudio.site/support) says how
to give something back — one page for every free PWE tool.

The fourth in PWE Studio's menu-bar family, after Loan Bar, Lumen Bar and Monitor — all at
[pwestudio.site](https://pwestudio.site).

PWE · 天域出品
