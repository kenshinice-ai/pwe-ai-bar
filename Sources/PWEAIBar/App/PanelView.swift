import AppKit
import SwiftUI

/// The panel. Three densities, two rules that hold across all of them.
///
/// **One number is big**, and it is whichever window is closest to stopping you — not a fixed
/// one. When the weekly sits at 89 % and the session at 76 %, the weekly is the headline; when
/// it rolls over, the headline changes hands on its own.
///
/// **Nothing is abbreviated.** The menu bar is where space is scarce and a silhouette has to do
/// the work of a word; the panel is where you came to read. A row that says `CDX 15%` makes you
/// decode it first, so it says "Codex · 周窗口" instead, under a heading with that provider's
/// mark beside its full name.
struct PanelView: View {
    @ObservedObject var store: Store
    @ObservedObject var prefs = Prefs.shared
    @Environment(\.colorScheme) private var colorScheme
    var onTrophy: () -> Void
    var onSettings: () -> Void
    var onOpen: (Provider) -> Void
    /// Defaulted so every existing call site and test keeps compiling without knowing this
    /// strip exists. Declared here rather than at the end because a struct's memberwise
    /// initialiser takes its arguments in declaration order, and the shell passes it here.
    @ObservedObject var updates: Updater = .shared
    /// The usable height of the screen the panel will hang from.
    ///
    /// A closure, and supplied by whoever owns the status item, because `NSScreen.main` is the
    /// screen holding the *key window* — for an accessory app that is whatever other app is
    /// frontmost. With a laptop and an external display that is routinely the wrong screen, and
    /// the panel would size against 1408 pt of external while hanging off an 843 pt laptop.
    var usableHeight: () -> CGFloat? = { nil }
    /// Reports the height this panel wants, so whoever owns the popover can set it outright.
    var onHeight: (CGFloat) -> Void = { _ in }
    /// Defaulted so no call site has to know about it; injectable so a test can.
    var onSignIn: () -> Void = { ClaudeLogin.begin() }
    /// The way back for a login that has expired or could not be read. Defaulted and injectable,
    /// like signing in.
    var onOpenClaude: () -> Void = { ClaudeLogin.openClaudeCode() }

    @State private var middleHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0

    private var snap: Snapshot { store.snapshot }

    /// How tall the popover is allowed to get: as tall as the screen actually allows.
    ///
    /// A popover cannot be taller than the screen it hangs from. With every provider switched on
    /// and full mode showing the chart and the score row, the panel measures 913 pt — more than
    /// a 1440 x 900 Mac has room for — and AppKit's answer is to put the overflow off the top of
    /// the screen: the header, the provider picker and the endurance block, which is the whole
    /// reason the app exists, all unreachable. Settings met this first at eight providers and
    /// got a scroller; this is the same fix on the surface that matters more.
    ///
    /// The limit is the screen and nothing else. A first cut capped this at 860 pt as well —
    /// "past a point it stops being a menu-bar panel" — which is an opinion, and on a 1334 pt
    /// display it threw away 474 pt of room the reader had and made them scroll for no reason.
    /// The content tops out around 913 pt on its own, so on any reasonable display everything
    /// simply shows and the scroller never appears.
    ///
    /// `visibleFrame` already excludes the menu bar; 32 pt covers the popover's beak and its
    /// margins. The floor exists only so a pathological screen still leaves something readable.
    static func ceiling(usableHeight: CGFloat? = nil) -> CGFloat {
        Theme.ceiling(usableHeight: usableHeight, inset: 32)
    }

    /// The height the panel wants: everything, or the ceiling, whichever is smaller.
    ///
    /// Nil until both measurements are in — the first pass exists to measure, and guessing from
    /// a zero is what produces a panel that is briefly the wrong size and then jumps.
    var desiredHeight: CGFloat? {
        guard chromeHeight > 0, middleHeight > 0 else { return nil }
        // The two rules either side of the middle are a point each.
        return min(chromeHeight + 2 + middleHeight, Self.ceiling(usableHeight: usableHeight()))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header and footer stay put. The gear is the only way into settings and the footer
            // carries the trophy link and how fresh the reading is; neither may scroll away.
            header.measuring(ChromeHeight.self)
            // Above the fold and outside the scroller, because both things it can say are
            // things you would otherwise never find out.
            if showsStrip {
                rule
                topStrip.measuring(ChromeHeight.self)
            }
            rule
            scroller
            rule
            footer.measuring(ChromeHeight.self)
        }
        .frame(width: Theme.panelWidth)
        // An explicit height, not a cap and not an ideal. Two releases went out getting this
        // wrong from both sides: a bare ScrollView asks for no height at all, so the popover
        // stayed at whatever size it happened to have and the panel scrolled inside a 300 pt
        // box; dropping the ScrollView instead let the content take its natural height, and the
        // popover ended up hung off the top of the screen with the header above the menu bar.
        //
        // Neither is a layout problem. It is a communication problem: the panel has to state a
        // height, and whoever owns the popover has to set it. `onHeight` is the other half.
        .frame(height: desiredHeight)
        .background(Theme.surface)
        .onPreferenceChange(MiddleHeight.self) { middleHeight = $0 }
        .onPreferenceChange(ChromeHeight.self) { chromeHeight = $0 }
        // One report, derived. Calling `onHeight` from inside each preference callback published
        // `newMiddle + oldChrome` first and the correct sum a moment later, so a panel that was
        // open resized twice — the re-anchoring this whole mechanism exists to avoid.
        .onChange(of: desiredHeight) { if let h = $0 { onHeight(h) } }
        .onAppear { if let h = desiredHeight { onHeight(h) } }
    }

    private var scroller: some View {
        // The scroller is always here, so the layout never changes shape as readings arrive —
        // only its height changes. When everything fits it has nothing to scroll and shows no
        // bar; when it does not, it is the reason the rows past the fold stay reachable.
        let content = ScrollView { middle.measuring(MiddleHeight.self) }
        if #available(macOS 14.0, *) { return AnyView(content.scrollBounceBehavior(.basedOnSize)) }
        return AnyView(content)
    }

    /// Everything between the header and the footer, in one column. The endurance stage leads,
    /// so when the panel does have to scroll the headline is still what you land on.
    private var middle: some View {
        VStack(spacing: 0) {
            stage

            // Lean means lean. Showing the same provider sections with two rows instead of
            // three made it 440 points against standard's 469 — a mode that promises less and
            // delivers the same thing is just a mode nobody picks. It gets one line instead.
            if prefs.panelMode == .lean {
                rule
                minorRow
                // The way to turn real quota on cannot live only in the modes that show
                // provider sections, or picking the compact one hides the single button the
                // app needs you to press.
                if !stageCarriesTheFix, let cta = claudeCallToAction {
                    rule
                    ctaRow(cta).padding(.horizontal, Theme.s3)
                }
            } else {
                ForEach(activeProviders, id: \.self) { p in
                    rule
                    providerSection(p)
                }
            }

            if prefs.panelMode == .full {
                rule
                chartSection
                rule
                scoreRow
            }
        }
    }

    private var rule: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.s2) {
            WingView(solid: true, tint: Theme.accent)
                .frame(width: 15, height: 15 / BrandMark.aspect)
            Text("PWE AI Bar").font(Theme.wordmark(15)).foregroundStyle(Theme.text)
            Spacer()
            // The dot means "these numbers are older than they look". With no numbers at all
            // it means nothing, and the section's own line already says what is wrong.
            if snap.stale, !snap.windows.isEmpty {
                Circle().fill(Theme.accent).frame(width: 5, height: 5)
                    .help(L("panel.stale.help", "Showing the last figure that was read successfully"))
                    .accessibilityLabel(L("panel.stale.a11y", "The reading may be out of date"))
            }
            Button(action: onSettings) {
                Image(systemName: "gearshape").font(.system(size: 11))
            }
            .buttonStyle(PressStyle()).foregroundStyle(Theme.text2).accessibilityLabel(L("panel.settings.a11y", "Settings"))
        }
        .padding(.horizontal, Theme.s3).padding(.vertical, 11)
    }

    // MARK: The strip

    /// One strip, one thing at a time, and it is nil the rest of the time.
    ///
    /// Before anyone has been asked, it asks: one line, in the place already being looked at,
    /// rather than a dialog on launch. The question says what a yes means, because from 1.7.0 a
    /// yes installs. After that it only reappears when a scheduled check found a version that
    /// did not install by itself, and it says so with a button: Sparkle's window does the rest.
    ///
    /// Launching at login is asked the same way, once, after the first question is answered. It
    /// was only ever a switch in Settings, off: after a restart the app stayed closed, and an app
    /// whose job is to warn you cannot warn you that it is not running.
    private var showsStrip: Bool {
        updates.pending != nil || prefs.updateChecks == nil || prefs.loginItemUnasked
    }

    @ViewBuilder private var topStrip: some View {
        if let version = updates.pending {
            // One key with a placeholder, not two around a number: 「1.2.0 版已发布」 puts the
            // version where English puts the word "Version", so a concatenated sentence can only
            // be right in one language.
            strip(String(format: L("panel.update.ready", "Version %@ is out"), version),
                  primary: (L("panel.update.install", "Update…"), { updates.checkNow() }),
                  secondary: (L("panel.update.later", "Later"), { updates.later() }))
        } else if prefs.updateChecks == nil {
            strip(L("panel.update.ask", "Install new versions automatically?"),
                  primary: (L("panel.update.yes", "Yes"), {
                      prefs.updateChecks = true
                      updates.setAutomatic(true)
                  }),
                  secondary: (L("panel.update.no", "No"), { prefs.updateChecks = false }))
        } else if prefs.loginItemUnasked {
            strip(L("panel.login.ask", "Launch at login, so alerts survive a restart?"),
                  primary: (L("panel.update.yes", "Yes"), { prefs.acceptLoginItem() }),
                  secondary: (L("panel.update.no", "No"), { prefs.declineLoginItem() }))
        }
    }

    private func strip(_ text: String,
                       primary: (String, () -> Void),
                       secondary: (String, () -> Void)) -> some View {
        HStack(spacing: Theme.s2) {
            Text(text).font(Theme.sans(11.5)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.s1)
            Button(secondary.0, action: secondary.1).buttonStyle(.link).font(Theme.sans(11))
            Button(primary.0, action: primary.1).font(Theme.sans(11))
        }
        .padding(.horizontal, Theme.s3).padding(.vertical, 9)
    }

    // MARK: The one big number

    private var stage: some View {
        VStack(alignment: .leading, spacing: 0) {

            if let a = snap.attention {
                waitingStage(a)
                // The quota moves down, not away. Without the row that says which way percentages
                // read, a "62%" further down was either plenty or nearly gone.
                if let p = focused {
                    rule.padding(.vertical, 11)
                    focusBar
                    identityLine(p).padding(.top, 9)
                    EnduranceView(window: p, now: Date()).padding(.top, 5)
                }
            } else if let p = focused {
                // Three lines, in the order they are asked: which tool, how full, how long.
                // The percentage used to be the 36-point headline here and the countdown sat
                // under it at 24 — two figures about one window, both leaning red, and nothing
                // telling the eye which to read. The percentage was also the one of the two
                // already printed verbatim in the section below. So the unique number takes the
                // large type now, and the percentage keeps its health colour on the name line.
                focusBar
                identityLine(p).padding(.top, 9)
                EnduranceView(window: p, now: Date(), prominent: true).padding(.top, 7)
            } else {
                emptyState
            }
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 13)
    }

    /// Someone is waiting on you: that outranks every measurement, so it takes the big slot
    /// instead of sitting in a row under the charts. A percentage tells you how much room is
    /// left; this tells you the room is not the problem right now.
    private func waitingStage(_ e: AgentEvent) -> some View {
        Button { onOpen(e.provider) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
                    Text(snap.waiting > 1
                         ? String(format: L("panel.waiting.many", "%d sessions are waiting on you"), snap.waiting)
                         : L("panel.waiting.one", "Waiting on your reply"))
                        .font(Theme.figures(26)).foregroundStyle(Theme.accent)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: Theme.s1)
                    Text(ago(e.at)).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                }
                HStack(spacing: 5) {
                    ProviderMarkView(provider: e.provider, tint: Theme.text2)
                        .frame(width: 10, height: 10)
                    Text(e.text).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: Theme.s1)
                    Text(L("panel.goLook", "Take a look ›")).font(Theme.sans(11)).foregroundStyle(Theme.accent)
                }
                .padding(.top, Theme.s2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(shape: .row))
        .accessibilityLabel(snap.waiting > 1
            ? String(format: L("panel.waiting.many", "%d sessions are waiting on you"), snap.waiting)
            : String(format: L("panel.waiting.provider", "%@ is waiting on your reply"), e.provider.name))
    }

    private func clock(_ d: Date) -> String { Forecast.clock(d) }

    private func span(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 3600 { return String(format: L("dur.minutes", "%d min"), max(1, s / 60)) }
        let hours = s / 3600, minutes = (s % 3600) / 60
        if s < 86400 {
            return minutes == 0 ? String(format: L("dur.hours", "%d h"), hours)
                                : String(format: L("dur.hoursMinutes", "%d h %d m"), hours, minutes)
        }
        return String(format: L("dur.days", "%d d"), s / 86400)
    }

    /// What to say when there is nothing to show. "读不到额度" is true and useless — each of
    /// these has a different fix, and the panel is the only place the fix can be stated.
    private var emptyState: some View {
        let (headline, fix): (String, String?) = {
            switch store.blocker {
            case .notLoggedIn:
                return (L("empty.notLoggedIn", "Not signed in"),
                        L("empty.notLoggedIn.fix", "Use the Sign in button below"))
            case .notInstalled:
                return (L("empty.notInstalled", "Claude Code is not on this Mac"),
                        L("empty.notInstalled.fix",
                          "Use the button below to get it, then sign in"))
            case .keychainRefused:
                // Nothing to grant this app: the read goes through the same tool Claude Code uses.
                // What stops it is a question macOS put to that tool, and Claude Code, opened, meets
                // the same question — so answering it there is the fix, and it holds for both.
                return (L("empty.unreadable", "Claude Code's login could not be read"),
                        L("empty.unreadable.fix",
                          "Open Claude Code, and if macOS asks about the keychain, choose Always Allow. "
                          + "The quota comes back on its own"))
            case .unauthorized, .forbidden, .network, .invalidResponse, .credentialsChanged:
                return (L("empty.needsAttention", "The quota connection needs attention"), store.blocker.message)
            case .expired(let at):
                // This app reads the login and never renews it, so the fix is whatever does: Claude
                // Code, used. A note here once argued the opposite from one observation — a record
                // left expired for hours "while Claude Code ran" — without establishing which Claude
                // Code was running or whether it had needed the login. The CLI does write its
                // renewals back — seen on 2026-09-16 — and docs/MECHANISMS.md §2 says how to check it again.
                //
                // Its own sentence rather than the blocker's: under a headline that already says the
                // login has expired, the blocker's message said it again word for word.
                // The button underneath already says "Open Claude Code"; this says why it helps.
                let fix = L("empty.expired.fix", "Using Claude Code once renews it, and the quota comes back on its own")
                return (L("empty.expired", "Claude Code's login has expired"),
                        at.map { String(format: L("empty.expired.fixDated", "Expired on %@. %@"),
                                        ClaudeProvider.Blocker.stamp($0), fix) } ?? fix)
            case .rateLimited(let until):
                let m = max(1, Int(until.timeIntervalSinceNow / 60))
                return (L("empty.rateLimited", "Rate limited"),
                        String(format: L("empty.rateLimited.fix", "Retrying automatically in %d min"), m))
            case .none:
                return (L("empty.temporary", "No quota reading just now"), nil)
            }
        }()
        return VStack(alignment: .leading, spacing: 6) {
            Text(headline).font(Theme.sans(13, 600)).foregroundStyle(Theme.text)
            if let fix {
                Text(fix).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let action = stageAction {
                Button(action.title) { perform(action) }
                    .font(Theme.sans(11.5))
                    .help(action.help)
            }
        }
    }

    /// The button the stage's own explanation carries, when it carries one.
    private var stageAction: CTAAction? {
        switch store.blocker {
        case .unauthorized, .forbidden: return .settings
        case .expired, .keychainRefused: return .openClaude
        default: return nil
        }
    }

    /// True while the stage itself explains what is wrong, button and all. The Claude row would
    /// otherwise repeat the same sentence and the same button a few points further down — which is
    /// how the expired state looked the first time 1.5.0 rendered it.
    private var stageCarriesTheFix: Bool {
        snap.attention == nil && focused == nil && stageAction != nil
    }

    private func perform(_ action: CTAAction) {
        switch action {
        case .settings:      onSettings()
        case .openClaude:    onOpenClaude()
        case .installClaude: onOpen(.claude)
        case .signIn:        onSignIn()
        }
    }

    // MARK: One section per provider

    private func providerSection(_ p: Provider) -> some View {
        VStack(alignment: .leading, spacing: Theme.s2 + 1) {
            Button { onOpen(p) } label: {
                HStack(spacing: 7) {
                    ProviderMarkView(provider: p, tint: Theme.health(bandOf(p), dark: isDark))
                        .frame(width: 13, height: 13)
                    Text(p.name).font(Theme.sans(12, 600)).foregroundStyle(Theme.text)
                        .lineLimit(1)
                    // The provider's own word for the plan, printed as given. "team" is what the
                    // account is called; deciding it should read "团队版" is inventing product.
                    if let plan = snap.plans[p], !plan.isEmpty {
                        Text(plan.uppercased()).font(Theme.sans(9, 600))
                            .foregroundStyle(Theme.text2)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.hairline))
                            .lineLimit(1)
                    }
                    Spacer(minLength: Theme.s1)
                    // Claude's numbers come live from an endpoint; Codex's come out of a session
                    // log and are exactly as old as its last run. Saying so is the difference
                    // between a stale number and a lie.
                    if let age = readingAge(p) {
                        Text(age).font(Theme.sans(10)).foregroundStyle(Theme.text2)
                    }
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 8)).foregroundStyle(Theme.text2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(shape: .row))

            ForEach(rows(for: p)) { w in
                windowRow(w)
            }

            if p == .claude {
                HStack {
                    Text(claudeStatus).font(Theme.sans(10)).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(store.claudeRefreshing ? L("panel.refreshing", "Updating…") : L("panel.refresh", "Refresh")) { store.refreshClaudeOnly(asked: true) }
                        .font(Theme.sans(11)).disabled(store.claudeRefreshing)
                        .accessibilityLabel(L("panel.refresh.a11y", "Refresh the Claude quota"))
                }
                if let spend = snap.claudeDetails.spend {
                    Text(String(format: L("panel.extraSpend", "Extra spend $%@"),
                                NSDecimalNumber(decimal: spend.usedUSD).stringValue)
                         + (spend.limitUSD.map {
                             String(format: L("panel.extraSpend.limit", " / $%@ cap this period"),
                                    NSDecimalNumber(decimal: $0).stringValue)
                           } ?? L("panel.extraSpend.noLimit", " (no cap given)")))
                        .font(Theme.sans(10.5)).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(claudeBalanceLines, id: \.text) { line in
                    Text(line.text).font(Theme.sans(10.5))
                        .foregroundStyle(line.soon ? Theme.health(.warm, dark: isDark) : Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if p == .codex {
                ForEach(codexExtraLines, id: \.text) { line in
                    Text(line.text).font(Theme.sans(10.5))
                        .foregroundStyle(line.soon ? Theme.health(.warm, dark: isDark) : Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // A provider that failed keeps its heading and says why. Dropping the section
            // instead is indistinguishable from never having turned it on, and the one thing
            // someone needs at that moment is which of those two it is.
            if rows(for: p).isEmpty, let why = snap.connections[p] {
                Text(why).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // The call to action has to live here, not only in the empty state. As soon as any
            // other provider reports a number the panel is no longer empty, and the one thing
            // the user needs to press disappears with it.
            if p == .claude, !stageCarriesTheFix, let cta = claudeCallToAction {
                ctaRow(cta).padding(.top, 2)
            }
        }
        .padding(.horizontal, Theme.s3).padding(.vertical, 11)
    }

    private var claudeStatus: String {
        let age = snap.claudeDetails.lastSuccessAt
            .map { String(format: L("panel.readOk", "read %@"), ago($0)) }
            ?? L("panel.readNever", "no successful read yet")
        let source = snap.claudeDetails.source == .ownToken
            ? L("panel.source.manual", "Manual token") : L("panel.source.cli", "Claude Code login")
        return source + " · " + age + (snap.stale ? " · " + L("panel.staleTag", "stale") : "")
    }

    /// What the call-to-action button does, as a case rather than as its own label.
    ///
    /// It used to branch on `title == "管理凭据"` — comparing the *displayed* text to decide the
    /// behaviour. That works right up until the text is translated, at which point every button
    /// silently takes the other branch. Localising this file without fixing it first would have
    /// shipped a settings button that reconnects the keychain instead.
    /// Every one of these is a button because the alternative was a sentence telling the reader
    /// to open Terminal — which is not something most people who need a quota meter have done.
    enum CTAAction {
        case settings, openClaude, installClaude, signIn

        var title: String {
            switch self {
            case .settings:      return L("cta.manageCredential", "Manage credential")
            case .openClaude:    return L("cta.openClaude", "Open Claude Code")
            case .installClaude: return L("cta.installClaude", "Get Claude Code")
            case .signIn:        return L("cta.signIn", "Sign in")
            }
        }
        var help: String {
            switch self {
            case .settings:
                return L("cta.manageCredential.help", "Open settings to replace or clear the token")
            case .openClaude:
                return L("cta.openClaude.help",
                         "Opens Claude Code in Terminal; using it renews the login this app reads")
            case .installClaude:
                return L("cta.installClaude.help", "Opens the Claude Code download page")
            case .signIn:
                return L("cta.signIn.help", "Opens Terminal and signs in for you")
            }
        }
    }

    private func ctaRow(_ cta: (text: String, action: CTAAction?)) -> some View {
        HStack(spacing: Theme.s2) {
            // No line limit. This row carries the only sentence that says what to do, and at
            // two lines it read "…cannot be renewed · run cla…" — the command truncated away.
            Text(cta.text).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.s1)
            if let action = cta.action {
                Button(action.title) { perform(action) }
                .font(Theme.sans(11))
                .help(action.help)
            }
        }
    }

    /// Everything that is not the headline, on one line, each with its provider's silhouette
    /// so a glance still says whose number it is.
    private var minorRow: some View {
        // Two named windows rather than three anonymous ones. Three fitted only as bare
        // percentages, and with two of Claude's windows side by side under the same silhouette
        // there was nothing on the line saying which 90% was the weekly and which the session.
        // A number you cannot attribute is not a smaller reading, it is a different one.
        let others = snap.windows
            .filter { $0.id != focused?.id }
            .sorted { $0.strain > $1.strain }
            .prefix(2)
        return HStack(spacing: Theme.s3) {
            ForEach(Array(others.enumerated()), id: \.offset) { _, w in
                HStack(spacing: 4) {
                    ProviderMarkView(provider: w.provider, tint: Theme.text2)
                        .frame(width: 10, height: 10)
                    Text(w.title).font(Theme.sans(10)).foregroundStyle(Theme.text2)
                        .lineLimit(1)
                    Text(Readout.panelText(w, remaining: prefs.showRemaining))
                        .font(Theme.figures(11.5, 500))
                        .foregroundStyle(Theme.health(w.band, dark: isDark))
                }
            }
            if let c = snap.contextPercent {
                HStack(spacing: 4) {
                    Text(L("channel.context", "Context")).font(Theme.sans(10)).foregroundStyle(Theme.text2)
                    Text("\(Int((prefs.showRemaining ? 100 - c : c).rounded()))%")
                        .font(Theme.figures(11.5, 500)).foregroundStyle(Theme.text)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.s3).padding(.vertical, 11)
    }

    /// Nil once real quota is flowing.
    ///
    /// One switch. There used to be two, and the second repeated cases the first had already
    /// returned for, so most of it could never run.
    private var claudeCallToAction: (text: String, action: CTAAction?)? {
        switch store.blocker {
        case .none:
            return nil
        // Shown over a stale reading as well: figures that have stopped moving need their reason
        // beside them.
        case .expired, .keychainRefused:
            return (store.blocker.message, .openClaude)
        case .unauthorized, .forbidden, .credentialsChanged:
            return (store.blocker.message, .settings)
        case .network, .invalidResponse:
            return (store.blocker.message, nil)
        case .rateLimited(let until):
            return (String(format: L("cta.rateLimited", "Rate limited — retrying in %d min"),
                           max(1, Int(ceil(until.timeIntervalSinceNow / 60)))), nil)
        case .notLoggedIn:
            guard snap.windows(of: .claude).isEmpty else { return nil }
            return (L("cta.notLoggedIn", "Not signed in to Claude Code"), .signIn)
        case .notInstalled:
            guard snap.windows(of: .claude).isEmpty else { return nil }
            return (L("cta.notInstalled", "Claude Code is not on this Mac"), .installClaude)
        }
    }

    /// Label, bar, figure, reset — four columns that keep their x positions down the whole
    /// panel, so the eye runs straight down instead of re-finding them on every line.
    private func windowRow(_ w: QuotaWindow) -> some View {
        HStack(spacing: Theme.s2) {
            // Fixed columns keep the four baselines aligned down the whole panel; truncation
            // is what stops an unexpectedly long name from pushing the number off the edge.
            //
            // Two widths, because 66 pt was measured against 「周窗口」. The same meaning in Latin
            // runs two to three times longer — "Weekly · Fable" arrived as "Weekly · F…" — and a
            // column sized for Han truncates almost every English label it is given.
            Text(w.title).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                .lineLimit(1).truncationMode(.tail)
                .frame(width: Loc.isCJK ? 66 : 92, alignment: .leading)
            track(w).frame(maxWidth: .infinity)
            // A row with no figure and no reset to count down to has a word instead — "unconfirmed"
            // — and the figure column was measured against "100%". It arrived as "unconfir…", in
            // the one state where the word is the whole message. That row's reset column is empty
            // by definition, so the word takes both; the right edge does not move. Only a word,
            // though: a bare dash stays in the figure column, under the figures above it.
            let reset = shortReset(w)
            let wordOnly = w.percent == nil && reset == nil && w.note != nil
            Text(Readout.panelText(w, remaining: prefs.showRemaining)).font(Theme.figures(11.5, 600))
                .foregroundStyle(Theme.health(w.band, dark: isDark))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: wordOnly ? 52 + Theme.s2 + 46 : 52, alignment: .trailing)
            if !wordOnly {
                Text(reset ?? "").font(Theme.sans(10))
                    .foregroundStyle(Theme.text2)
                    .frame(width: 46, alignment: .trailing)
            }
        }
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: Theme.s2) {
            HStack {
                Text(L("panel.last24h", "Last 24 hours")).font(Theme.sans(11, 600)).foregroundStyle(Theme.text2)
                Spacer()
                Text(String(format: L("panel.equivalent", "%@ equivalent"),
                            money(snap.trophy.byHour.reduce(0) { $0 + $1.usd })))
                    .font(Theme.figures(11, 500)).foregroundStyle(Theme.text)
            }
            UsageChart(hours: snap.trophy.byHour)
        }
        .padding(.horizontal, Theme.s3).padding(.vertical, 11)
    }

    private var scoreRow: some View {
        Button(action: onTrophy) {
            HStack(spacing: Theme.s3) {
                score(L("score.active", "Active"), snap.logsRead ? String(format: L("dur.days", "%d d"), snap.trophy.days) : "…")
                score(L("score.equivalent", "Equivalent"), snap.logsRead ? money(snap.trophy.equivalentUSD) : "…")
                score(L("score.multiple", "Return"), !snap.logsRead ? "…" : snap.trophy.multiple >= 1
                      ? "\(Int(snap.trophy.multiple.rounded()))×" : "—")
            }
            .padding(.horizontal, Theme.s3).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(shape: .row))
    }

    /// One of the three summary figures along the bottom: days active, equivalent spend, return.
    ///
    /// Ink, not amber. These three were amber whatever they said — 0 days and $0.00 arrived in
    /// the same colour as a quota about to run out, two rows above. Amber in this app means one
    /// thing, and it is the thing at the top of this file: **there is something here you need to
    /// look at.** A figure that is simply true is set in ink like every other figure.
    ///
    /// The label goes through `brandLabel`, which is where the Latin/Han tracking split already
    /// lives. Hand-written `.tracking(1.7)` spaced 「活 跃」 and 「回 本」 apart — a Latin small-caps
    /// value applied to Han, which pulls a word into pieces rather than opening a line.
    private func score(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).brandLabel(9.5).foregroundStyle(Theme.text2)
            Text(v).font(Theme.figures(16)).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack {
            Button(action: onTrophy) {
                Text(snap.logsRead ? String(format: L("panel.footerTrophy", "%d d · %@ equivalent ›"),
                                            snap.trophy.days, money(snap.trophy.equivalentUSD))
                                   : L("panel.readingLogs", "Reading this Mac's session logs…"))
                    .font(Theme.sans(10)).foregroundStyle(Theme.text2)
            }
            .buttonStyle(PressStyle(shape: .row))
            Spacer()
            Text(String(format: L("panel.updated", "updated %@"), ago(snap.updatedAt))).font(Theme.sans(10)).foregroundStyle(Theme.text2)
        }
        .padding(.horizontal, Theme.s3).padding(.vertical, 10)
    }

    // MARK: Pieces

    /// The reading the hero is showing: whichever window is closest to stopping you.
    ///
    /// This used to also honour a feather picked on the wing gauge. That gauge is gone from the
    /// hero — 124pt that could not be asked anything, and the per-feather hover that was meant
    /// to fix it turned out fiddly to operate. The mark stays in the header as identity, where
    /// it is a signature rather than an instrument.
    private var focused: QuotaWindow? { snap.hero(pinnedTo: pinnedProvider) }

    /// Every provider with a reading worth putting on the stage.
    private var focusableProviders: [Provider] {
        Provider.allCases.filter { p in
            snap.windows.contains { $0.provider == p && ($0.percent != nil || $0.severity == .critical) }
        }
    }

    /// The pin, if it still points at something. A provider that was pinned and then untracked,
    /// or one whose first reading has not landed yet, reads as no pin at all rather than as an
    /// empty stage.
    private var pinnedProvider: Provider? {
        guard let p = Provider(rawValue: prefs.focusProvider) else { return nil }
        return focusableProviders.contains(p) ? p : nil
    }

    /// Which tool the stage is about — chosen, rather than assumed.
    ///
    /// The automatic pick answers the question the app assumes you have: what is closest to
    /// stopping you. That is the right default and about half the time it is not why you opened
    /// the panel — you came to look at one particular tool. The marks are the control because
    /// eight full names do not fit across 308 points, and the line directly underneath says the
    /// chosen one's name in full, so nothing here has to be decoded from a silhouette.
    ///
    /// 「自动」 sits on the same row as the rest rather than in a separate switch: "whichever is
    /// worst" is one of the choices, not the absence of one.
    private var focusBar: some View {
        let pinned = pinnedProvider
        return HStack(spacing: 10) {
            focusChip(L("panel.auto", "Auto"), selected: pinned == nil) { prefs.focusProvider = "" }
            ForEach(focusableProviders, id: \.self) { p in
                Button {
                    // Tapping the one already chosen releases the pin: the way back to
                    // automatic is the same gesture that left it.
                    prefs.focusProvider = (pinned == p) ? "" : p.rawValue
                } label: {
                    ProviderMarkView(provider: p, tint: pinned == p ? Theme.accent : Theme.text2)
                        .frame(width: 13, height: 13)
                        .padding(.bottom, 3)
                        .overlay(alignment: .bottom) { underline(pinned == p) }
                }
                .buttonStyle(PressStyle())
                .help(p.name)
                .accessibilityLabel(pinned == p ? String(format: L("panel.selected", "%@, selected"), p.name) : p.name)
            }
            Spacer(minLength: Theme.s1)
            // The one place the panel says which way its percentages read. It used to be a
            // single grey word at the tail of a three-part subtitle, and the lean mode dropped
            // even that — so the same "90%" meant "nearly gone" or "plenty left" depending on a
            // setting the panel never mentioned anywhere the reader was looking. Now it is
            // always on screen, and tapping it is the shortest way to change it.
            Button { prefs.showRemaining.toggle() } label: {
                Text(prefs.showRemaining ? Readout.label.remaining : Readout.label.used)
                    .font(Theme.sans(10)).foregroundStyle(Theme.text2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(PressStyle())
            .help(L("panel.readout.help", "Switch how the percentage is read: remaining / used"))
            .accessibilityLabel(String(format: L("panel.readout.a11y", "Percentage basis, currently %@"),
                                       prefs.showRemaining ? Readout.label.remaining : Readout.label.used))
        }
        .frame(height: 17)
    }

    private func focusChip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(Theme.sans(10, selected ? 600 : 400))
                .foregroundStyle(selected ? Theme.accent : Theme.text2)
                .padding(.bottom, 3)
                .overlay(alignment: .bottom) { underline(selected) }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(selected ? String(format: L("panel.selected", "%@, selected"), L("panel.auto", "Auto"))
                                     : L("panel.auto", "Auto"))
    }

    /// Selection is carried by a rule under the mark rather than by a filled pill: a pill would
    /// be the fifth rounded rectangle in a panel already made of bars, and at 13 points the
    /// marks need the tint more than they need a container.
    private func underline(_ on: Bool) -> some View {
        Rectangle().fill(on ? Theme.accent : Color.clear).frame(height: 1.5)
    }

    /// Who the stage is about, and how full they are.
    private func identityLine(_ p: QuotaWindow) -> some View {
        HStack(spacing: 5) {
            Text("\(p.provider.name) · \(p.title)")
                .font(Theme.sans(11.5)).foregroundStyle(Theme.text)
                .lineLimit(1).truncationMode(.tail)
            // Spent is a state, not a reading: "剩余" over a zero is the wrong caption, and how
            // long you are stopped for is the only thing left worth saying.
            if p.confirmedExhausted {
                Text(waitText(p)).font(Theme.sans(11))
                    .foregroundStyle(Theme.health(.hot, dark: isDark))
            } else {
                Text(prefs.showRemaining ? Readout.label.remaining : Readout.label.used)
                    .font(Theme.sans(11)).foregroundStyle(Theme.text2)
                Text(Readout.panelText(p, remaining: prefs.showRemaining))
                    .font(Theme.figures(15, 600))
                    .foregroundStyle(Theme.health(p.band, dark: isDark))
            }
            Spacer(minLength: Theme.s1)
            if p.resetsAt == nil, let note = resetText(p) {
                Text(note).font(Theme.sans(11)).foregroundStyle(Theme.text2)
            }
        }
    }

    private var contextWindow: QuotaWindow? {
        guard let c = snap.contextPercent else { return nil }
        return QuotaWindow(id: "context", provider: .claude, channel: .context, title: L("channel.context", "Context"),
                           percent: c,
                           severity: Severity(word: Health.grade(
                               c, warm: Channel.context.warm,
                               hot: Channel.context.hot) == .calm ? "normal" : "warning"))
    }

    /// A window with no ratio gets no bar. A credit pool that is simply gone is a state, not a
    /// fraction, and drawing it full-width beside Claude's 89 % claims a measurement we do not
    /// have. It gets a dashed rule: present, clearly not a scale.
    private func track(_ w: QuotaWindow) -> AnyView {
        guard let fraction = Readout.fill(w, remaining: prefs.showRemaining) else {
            // No ratio to draw: a dashed outline says "there is a window here and we cannot
            // measure it", which a flat empty bar would read as zero.
            return AnyView(Capsule()
                .strokeBorder(Theme.health(w.band, dark: isDark).opacity(0.5),
                              style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(height: 6))
        }
        // The pace projection is deliberately not drawn in here, and that was a change of mind
        // worth recording. A mark at the projected position pins to the very end of the track in
        // the one case that matters — a rate that eats everything left — where it reads as the
        // end cap. Shading the doomed stretch instead turns the fill into a ghost, so a window
        // with 30 % genuinely left looks empty. The bar has one job: where you are now. Where
        // you are heading is a sentence, and `paceLine` says it more precisely than any tick.
        return AnyView(GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.sunk)
                // A genuine zero draws nothing. A minimum width keeps small values visible, but
                // painting a sliver on an empty window reads as "a little bit" when the truth
                // is "none".
                if fraction > 0 {
                    Capsule().fill(Theme.health(w.band, dark: isDark))
                        .frame(width: max(3, g.size.width * fraction))
                }
            }
        }
        .frame(height: 6))
    }

    /// The appearance of *this view*, not of the application.
    ///
    /// Reading `NSApp.effectiveAppearance` here painted near-white figures onto a white panel:
    /// the app object and the view can disagree, and only the view knows what ground its text
    /// is actually landing on. Same class of mistake as reading the app's appearance to decide
    /// the menu-bar glyph's colour — twice now, so it is worth naming.
    private var isDark: Bool { colorScheme == .dark }

    /// Claude always gets a section, even with nothing to report — that section is where the
    /// "turn this on" row lives, and hiding it would hide the only way forward.
    private var activeProviders: [Provider] {
        Provider.allCases.filter {
            !rows(for: $0).isEmpty || snap.connections[$0] != nil || ($0 == .claude && (snap.claudeDetails.spend != nil || !claudeBalanceLines.isEmpty))
                || ($0 == .claude && claudeCallToAction != nil)
        }
    }

    private func bandOf(_ p: Provider) -> Health {
        rows(for: p).map(\.band).max() ?? .calm
    }

    /// Only shown once a reading is old enough to matter. A live endpoint never gets a label;
    /// a log-derived one gets one as soon as it stops being "just now".
    private func readingAge(_ p: Provider) -> String? {
        guard let oldest = snap.windows(of: p).map(\.observedAt).min() else { return nil }
        let s = Int(Date().timeIntervalSince(oldest))
        guard s > 300 else { return nil }
        if s < 3600 { return String(format: L("observed.min", "read %d min ago"), s / 60) }
        if s < 86400 { return String(format: L("observed.hour", "read %d h ago"), s / 3600) }
        return String(format: L("observed.day", "read %d d ago"), s / 86400)
    }

    /// Claude's context is one of its readings, not a channel of its own — it belongs under the
    /// heading with the rest of what Claude reports.
    private func rows(for p: Provider) -> [QuotaWindow] {
        var out = snap.windows(of: p).sorted { ($0.percent ?? -1) > ($1.percent ?? -1) }
        if p == .claude, let context = contextWindow { out.append(context) }
        if prefs.panelMode == .lean { out = Array(out.prefix(2)) }
        return out
    }

    /// How long you are stopped for, said as a duration rather than a clock time. "23:10 重置"
    /// makes you do the arithmetic; "还有 1 小时 26 分" is the answer you were going to work out.
    private func waitText(_ w: QuotaWindow) -> String {
        guard let at = w.resetsAt else { return L("reset.waiting", "Waiting for the reset") }
        let s = Int(at.timeIntervalSinceNow)
        guard s > 0 else { return L("reset.shouldHave", "Should have reset by now") }
        if s < 60 { return L("reset.underMinute", "Back in under a minute") }
        if s < 3600 { return String(format: L("reset.inMin", "%d min to go"), s / 60) }
        let hours = s / 3600, minutes = (s % 3600) / 60
        if s < 86400 {
            return minutes == 0 ? String(format: L("reset.inHours", "%d h to go"), hours)
                                : String(format: L("reset.inHoursMin", "%d h %d m to go"), hours, minutes)
        }
        return String(format: L("reset.inDaysToGo", "%d d to go"), s / 86400)
    }

    /// Claude's prepaid balance while there is one, and a promotional credit inside it that lapses
    /// within ten days — when Claude Code itself starts mentioning it. Amber, like Codex's resets:
    /// it is lost by doing nothing.
    private var claudeBalanceLines: [(text: String, soon: Bool)] {
        var lines: [(text: String, soon: Bool)] = []
        // The plan's own dollar credit first: it is spent before anything bought.
        let details = snap.claudeDetails
        for a in details.allowances {
            let label = (details.planName ?? details.plan)?.lowercased() == "max" ? L("panel.allowance.max", "Max included credit")
                                                            : L("panel.allowance", "Included credit")
            var text = String(format: L("panel.allowance.used", "%@ %@ used of %@"), label,
                              Self.money(a.usedUSD, "USD"), Self.money(a.limitUSD, "USD"))
            if let reset = a.resetsAt, reset > Date() {
                text += String(format: L("panel.allowance.resets", " · resets %@"), Self.day(reset))
            }
            lines.append((text, a.limitUSD > 0 && a.usedUSD / a.limitUSD >= 0.9))
        }
        guard let balance = details.balance else { return lines }
        if balance.amount > 0 {
            lines.append((String(format: L("panel.prepaid", "Prepaid balance %@"),
                                 Self.money(balance.amount, balance.currency)), false))
        }
        if let lapse = balance.nextLapse(after: Date()), lapse.expiresAt.timeIntervalSinceNow < 10 * 86400 {
            lines.append((String(format: L("panel.prepaid.lapse", "%@ of promotional credit expires %@"),
                                 Self.money(lapse.amount, lapse.currency), Self.day(lapse.expiresAt)), true))
        }
        return lines
    }

    static func money(_ amount: Decimal, _ currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: Loc.isCJK ? "zh_Hans_CN" : "en")
        f.currencyCode = currency
        // "US$250", not "US$250.00": whole amounts lose their cents, as Claude Code writes them.
        var whole = Decimal(), copy = amount
        NSDecimalRound(&whole, &copy, 0, .plain)
        if whole == amount { f.maximumFractionDigits = 0 }
        return f.string(from: NSDecimalNumber(decimal: amount)) ?? "\(currency) \(amount)"
    }

    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Loc.isCJK ? "zh_Hans_CN" : "en")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: date)
    }

    /// Codex's free resets and bought credits, each only while there is one. A reset that lapses
    /// within a week turns amber: it is the one thing here that is lost by doing nothing.
    private var codexExtraLines: [(text: String, soon: Bool)] {
        let extras = snap.codexExtras
        var lines: [(text: String, soon: Bool)] = []
        let (count, soonest) = extras.resetsLeft(at: Date())
        if count > 0 {
            var text = count == 1 ? L("codex.reset.one", "1 free reset")
                                  : String(format: L("codex.reset.many", "%d free resets"), count)
            if let soonest {
                text += String(format: count == 1 ? L("codex.reset.expires", " · expires %@")
                                                  : L("codex.reset.firstExpires", " · first expires %@"),
                               Self.day(soonest))
            }
            lines.append((text, soonest.map { $0.timeIntervalSinceNow < 7 * 86400 } ?? false))
        }
        if extras.unlimitedCredits {
            lines.append((L("codex.credits.unlimited", "Unlimited credits"), false))
        } else if let credits = extras.credits {
            lines.append((String(format: L("codex.credits", "%@ credits left"),
                                 NSDecimalNumber(decimal: credits).stringValue), false))
        }
        return lines
    }

    private func resetText(_ w: QuotaWindow) -> String? {
        guard let at = w.resetsAt else { return nil }
        let s = Int(at.timeIntervalSinceNow)
        guard s > 0 else { return nil }
        // Integer division turned the last minute before a reset into "0 分钟后重置", which
        // reads as broken rather than imminent.
        if s < 60 { return L("reset.underMinuteShort", "Under a minute") }
        if s < 3600 { return String(format: L("reset.minThen", "resets in %d min"), s / 60) }
        if s < 86400 {
            return String(format: L("reset.at", "%@ reset"), Forecast.clock(at))
        }
        return String(format: L("reset.inDays", "resets in %@d"), "\(s / 86400)")
    }

    private func shortReset(_ w: QuotaWindow) -> String? {
        guard let at = w.resetsAt else { return nil }
        let s = Int(at.timeIntervalSinceNow)
        guard s > 0 else { return nil }
        if s < 60 { return L("compact.underMin", "<1m") }
        if s < 3600 { return String(format: L("compact.min", "%dm"), s / 60) }
        if s < 86400 {
            return Forecast.clock(at)
        }
        return String(format: L("compact.day", "%dd"), s / 86400)
    }

    private func ago(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        if s < 60 { return String(format: L("ago.sec", "%ds ago"), max(s, 1)) }
        if s < 3600 { return String(format: L("ago.min", "%d min ago"), s / 60) }
        return String(format: L("ago.hour", "%d h ago"), s / 3600)
    }

    /// Grouped, like the trophy page. Six figures with no separator — "$987654" — is a string
    /// of digits, not a number you can read at a glance.
    private static let grouped: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    private func money(_ v: Double) -> String {
        if v >= 1000 {
            return "$" + (Self.grouped.string(from: NSNumber(value: v)) ?? String(Int(v)))
        }
        return String(format: "$%.2f", v)
    }
}

/// The natural height of everything between the header and the footer.
enum MiddleHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The header and the footer together — summed, because they are measured separately.
enum ChromeHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

extension View {
    /// Reports this view's laid-out height through `key`, without affecting its layout.
    func measuring<K: PreferenceKey>(_ key: K.Type) -> some View where K.Value == CGFloat {
        background(GeometryReader { g in Color.clear.preference(key: key, value: g.size.height) })
    }
}
