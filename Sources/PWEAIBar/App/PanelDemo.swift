import AppKit
import SwiftUI

/// `--panel-demo [lean|standard|full]`: the panel in a window, over the same made-up readings as
/// `--settings-demo` and with the same `--state`. Nothing is read from this Mac and nothing is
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
        let shape: [Double] = [2, 58, 6, 1, 1, 1, 5, 7, 1, 1, 1, 1, 1, 1, 20, 4, 18, 38, 18, 3, 5, 1, 30, 8]
        snap.trophy = Trophy(days: 77, turns: 68_967, equivalentUSD: 16_509, subscriptionUSD: 257, planUSD: 16_448,
                             planDays: 77,
                             byHour: shape.enumerated().map { (now.addingTimeInterval(Double($0.offset - 23) * hour), $0.element * 2) })
        snap.updatedAt = now.addingTimeInterval(-9)
        return (snap, blocker)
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
        window.contentView = NSHostingView(rootView: PanelView(
            store: store, prefs: prefs, onTrophy: would("trophy"), onSettings: would("settings"),
            onTools: would("tools"), onOpen: { print("demo: open \($0.rawValue)") },
            usableHeight: { [weak window] in window?.screen?.visibleFrame.height },
            onHeight: { [weak window] in window?.setContentHeight($0, animate: false) },
            onSignIn: would("sign in"), onOpenClaude: would("open Claude Code"),
            onRefresh: { print("demo: refresh"); inject() }))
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
