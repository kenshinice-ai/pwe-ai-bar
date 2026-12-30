import AppKit
import SwiftUI

/// `--settings-demo [page]`: the real settings window over made-up readings.
///
/// The menu-bar app cannot be asked to show a state it is not in, and trying a switch in the
/// installed copy edits `~/.claude/settings.json`. Here nothing leaves the process: the preferences
/// are a throwaway domain, the hooks are a variable, and no quota is asked for.
///
/// `--state waiting|expired|signedout|token|denied` and `--notch` pick what is being shown.
@MainActor
enum SettingsDemo {
    static let suite = "com.paradiseproduction.pweaibar.demo"

    static func snapshot(_ state: String, now: Date = Date()) -> (Snapshot, ClaudeProvider.Blocker) {
        let hour: TimeInterval = 3600, day = 24 * hour
        let old = state == "expired"
        let read = now.addingTimeInterval(old ? -8 * hour : -9)
        var snap = Snapshot()
        func window(_ id: String, _ p: Provider, _ c: Channel, _ title: String, _ used: Double,
                    _ reset: TimeInterval) -> QuotaWindow {
            QuotaWindow(id: id, provider: p, channel: c, title: title, percent: used, severity: .normal,
                        resetsAt: now.addingTimeInterval(reset), observedAt: p == .claude ? read : now.addingTimeInterval(-12),
                        isStale: old && p == .claude)
        }
        if state != "signedout" {
            snap.windows = [
                window("session", .claude, .session, L("channel.session", "5-hour"), 47, 2.65 * hour),
                window("weekly_all", .claude, .week, L("channel.week", "Weekly"), 71, 2 * day + hour),
            ]
            snap.claudeDetails.lastSuccessAt = read
            snap.claudeDetails.source = state == "token" ? .ownToken : .claudeKeychain
        }
        snap.windows.append(window("codex", .codex, .codex, L("channel.week", "Weekly"), 12, 6 * day + 2 * hour))
        if state == "waiting" {
            snap.events = [AgentEvent(id: "demo", provider: .claude, kind: .waiting, text: "", at: now)]
        }
        return (snap, old ? .expired(read) : state == "signedout" ? .notLoggedIn : .none)
    }

    static func model(_ state: String, tab: SettingsTab, notch: Bool, defaults: UserDefaults) -> SettingsModel {
        var hooks = state == "signedout" ? HookState.absent : .installed
        return SettingsModel(actions: .init(
            installHooks: { hooks = .installed; return true },
            removeHooks: { hooks = .absent; return true },
            saveToken: { $0.isEmpty ? .cleared : .saved(.none) },
            openClaude: {}, signIn: {},
            version: { "1.8.0" }, canCheckForUpdates: { true },
            hookState: { hooks },
            detect: { [.claude: state == "signedout" ? .signedOut : .signedIn, .codex: .present, .cursor: .signedIn,
                       .antigravity: .absent, .copilot: .absent, .devin: .absent, .grok: .absent] },
            permission: { state == "denied" ? .denied : .notDetermined }),
            tokenEditor: TokenEditor(hasToken: state == "token"), hasNotch: notch, tab: tab, defaults: defaults)
    }

    static func run(_ arguments: [String]) {
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let state = value("--state") ?? "", tab = SettingsTab(rawValue: value("--settings-demo") ?? "") ?? .general
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let prefs = Prefs(defaults: defaults, ownsLoginItem: false)
        prefs.language = Loc.language
        let store = Store()
        let (snap, blocker) = snapshot(state)
        store.injectForTesting(snap, blocker: blocker)

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        if let look = value("--look") { app.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        let window = SettingsWindow(
            prefs: prefs,
            model: { model(state, tab: tab, notch: arguments.contains("--notch"), defaults: defaults) },
            view: { SettingsView(model: $0, store: store, prefs: prefs, updates: .shared, onHeight: $1) })
        let end = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil,
                                                         queue: .main) { _ in
            MainActor.assumeIsolated { UserDefaults.standard.removePersistentDomain(forName: suite) }
            exit(0)
        }
        DispatchQueue.main.async { window.show() }
        withExtendedLifetime((window, end)) { app.run() }
    }
}
