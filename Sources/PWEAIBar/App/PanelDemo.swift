import AppKit
import SwiftUI

/// `--panel-demo [lean|standard|full]`: the panel in a window, over the same made-up readings as
/// `--settings-demo` and with the same `--state`; `--page trophy|share` opens it on that page. Nothing is read from this Mac and nothing is
/// asked of anyone; the buttons say what they would have done.
@MainActor
enum PanelDemo {
    static func snapshot(_ state: String, now: Date = Date()) -> (Snapshot, ClaudeProvider.Blocker) {
        var (snap, blocker) = SettingsDemo.snapshot(state, now: now)
        let hour: TimeInterval = 3600, day = 24 * hour
        if state != "signedout" {
            let old = state == "expired"
            snap.windows.insert(QuotaWindow(
                id: "weekly_scoped_fable", provider: .claude, channel: .week,
                title: String(format: L("channel.weekScoped", "Weekly · %@"), "Fable"), percent: 88, severity: .warning,
                resetsAt: now.addingTimeInterval(2 * day + hour), isActive: true,
                observedAt: now.addingTimeInterval(old ? -8 * hour : -9), isStale: old, windowLength: 7 * day), at: 2)
            snap.stale = old
            snap.contextPercent = 47
            snap.plans[.claude] = "max"
            snap.claudeDetails.plan = "max"
            snap.claudeDetails.allowances = [ClaudeAllowance(usedUSD: 94, limitUSD: 250,
                                                             resetsAt: now.addingTimeInterval(6 * day))]
        }
        snap.plans[.codex] = "team"
        if state == "waiting" {
            snap.events = [AgentEvent(id: "demo", provider: .claude, kind: .waiting,
                                      text: HookProvider.readable("Claude needs your permission to use AskUserQuestion"),
                                      at: now.addingTimeInterval(-70))]
        }
        if state == "off" {
            snap.windows = []; snap.plans = [:]; snap.contextPercent = nil; snap.claudeDetails = .init()
        }
        let models: [(model: String, turns: Int, usd: Double)] = [
            ("claude-opus-5-6", 41_264, 9_461), ("claude-fable-5-2", 11_973, 4_521), ("claude-opus-5-5", 9_151, 1_902),
            ("claude-sonnet-5-6", 4_881, 529), ("gpt-6.3-astra", 1_212, 61), ("claude-haiku-5-5", 486, 35),
        ]
        let shape: [Double] = [2, 58, 6, 1, 1, 1, 5, 7, 1, 1, 1, 1, 1, 1, 20, 4, 18, 38, 18, 3, 5, 1, 30, 8]
        snap.trophy = Trophy(days: 77, turns: 68_967, equivalentUSD: 16_509, subscriptionUSD: 257, planUSD: 16_448,
                             planDays: 77,
                             byModel: models, byDay: days(77, before: now),
                             byHour: shape.enumerated().map { (now.addingTimeInterval(Double($0.offset - 23) * hour), $0.element * 2) },
                             tokens: (18_402_113, 52_940_881, 941_002_774, 12_184_339_002),
                             byProject: [("Codex", 1_212, 61), ("Website", 21_300, 6_120), ("Mobile app", 17_944, 4_480),
                                         ("Notes", 9_120, 2_310), ("Scripts", 19_391, 3_538)].sorted { $0.usd > $1.usd })
        if state != "off", state != "signedout" {
            snap.trophy.subscriptionMonthly = Subscription(plan: "max_5x", display: "Max", currency: "USD",
                                                           monthly: 100, monthlyUSD: 100)
        }
        snap.logsRead = true
        snap.updatedAt = now.addingTimeInterval(-9)
        return (snap, blocker)
    }

    /// Working weeks: busy in the middle, quiet at the ends, adding up to the total shown.
    private static func days(_ count: Int, before now: Date) -> [(day: String, usd: Double)] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let week: [Double] = [6, 9, 12, 8, 10, 3, 2]
        let shape = (0..<count).map { week[$0 % 7] * (1 + 0.6 * sin(Double($0) / 9)) * (1 + Double($0) / 90) }
        let sum = shape.reduce(0, +)
        return shape.enumerated().map {
            (f.string(from: now.addingTimeInterval(Double($0.offset - count + 1) * 86_400)), $0.element / sum * 16_509)
        }
    }

    static func run(_ arguments: [String]) {
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let state = value("--state") ?? ""
        let defaults = UserDefaults(suiteName: SettingsDemo.suite)!
        defaults.removePersistentDomain(forName: SettingsDemo.suite)
        let prefs = Prefs(defaults: defaults, ownsLoginItem: false)
        prefs.language = Loc.language
        prefs.updateChecks = false
        prefs.declineLoginItem()
        prefs.panelMode = PanelMode(rawValue: value("--panel-demo") ?? "") ?? .full
        if state == "off" { prefs.tracked = [] }
        let store = Store()
        func inject() { let (snap, blocker) = snapshot(state); store.injectForTesting(snap, blocker: blocker) }
        inject()

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        if let look = value("--look") { app.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Theme.panelWidth, height: 480),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "PWE AI Bar"
        func would(_ what: String) -> () -> Void { { print("demo: \(what)") } }
        let route = PanelRoute(["trophy": .trophy, "share": .share][value("--page") ?? ""] ?? .quota)
        let usable = { [weak window] in window?.screen?.visibleFrame.height }
        let resize = { [weak window] (h: CGFloat) -> Void in window?.setContentHeight(h, animate: false) }
        let quota = PanelView(
            store: store, prefs: prefs, onTrophy: { route.page = .trophy }, onSettings: would("settings"),
            onTools: would("tools"), onOpen: { print("demo: open \($0.rawValue)") },
            usableHeight: usable, onHeight: resize,
            onSignIn: would("sign in"), onOpenClaude: would("open Claude Code"),
            onRefresh: { print("demo: refresh"); inject() })
        window.contentView = NSHostingView(rootView: PanelRoot(
            quota: quota, store: store, route: route, prefs: prefs, usableHeight: usable, onHeight: { resize($1) },
            onChange: would("work the figures out again"), onSave: { kind, data in ShareExport.save(data, as: kind) }))
        let end = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                         queue: .main) { _ in
            MainActor.assumeIsolated { UserDefaults.standard.removePersistentDomain(forName: SettingsDemo.suite) }
            exit(0)
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.async {
            window.center(); window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
            window.makeFirstResponder(nil)
        }
        withExtendedLifetime((window, end)) { app.run() }
    }
}
