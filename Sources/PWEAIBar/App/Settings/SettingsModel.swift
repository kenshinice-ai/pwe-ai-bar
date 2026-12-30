import AppKit
import SwiftUI
import UserNotifications

/// Whether the Claude Code hooks are in place.
enum HookState: Equatable { case absent, installed, stale }

/// What was found on this Mac for one provider.
enum Detected: Equatable { case signedIn, signedOut, present, absent }

/// What the settings window knows that is not a preference: what is installed on this Mac, whether
/// the hooks are in place, what macOS allows. Everything it does to the outside world is a closure,
/// so a test or a demonstration can hold the real window without touching the real Mac.
@MainActor
final class SettingsModel: ObservableObject {
    struct Actions {
        var installHooks: () -> Bool = { false }
        /// Takes our three entries back out of `~/.claude/settings.json`. The cask's zap stanza
        /// cannot touch that file, so this is the only clean way out.
        var removeHooks: () -> Bool = { HookProvider.uninstall() }
        var saveToken: (String) async -> ClaudeProvider.TokenUpdate = { _ in .failed(-1) }
        /// After a tool is switched on or off: its figures come or go now, not at the next sweep.
        var refresh: () -> Void = {}
        var openClaude: () -> Void = { ClaudeLogin.openClaudeCode() }
        var signIn: () -> Void = { ClaudeLogin.begin() }
        var version: () -> String = { SettingsView.version }
        /// Whether this build has an updater, and it is running.
        var canCheckForUpdates: () -> Bool = { MainActor.assumeIsolated { Updater.shared.isRunning } }
        var hookState: () -> HookState = { SettingsModel.readHooks() }
        var detect: @Sendable () -> [Provider: Detected] = { SettingsModel.detect() }
        /// Nil when there is no answer to give: a test host is not an app macOS notifies for.
        var permission: () async -> UNAuthorizationStatus? = { await SettingsModel.readPermission() }
    }

    @Published var tab: SettingsTab {
        didSet { defaults.set(tab.rawValue, forKey: "settingsTab") }
    }
    /// Nil until detection has come back. It runs `sqlite3` and `security`, which take seconds.
    @Published private(set) var detected: [Provider: Detected]?
    @Published private(set) var hooks: HookState
    /// The last change to the hooks did not take. The switch is back where it was, and says why.
    @Published private(set) var hooksRefused = false
    @Published private(set) var permission: UNAuthorizationStatus?
    @Published private(set) var isTestingPush = false
    @Published private(set) var pushTest: Notifier.PushTest?

    let tokenEditor: TokenEditor
    let actions: Actions
    let hasNotch: Bool
    private let defaults: UserDefaults

    init(actions: Actions, tokenEditor: TokenEditor? = nil, hasNotch: Bool? = nil,
         tab: SettingsTab? = nil, defaults: UserDefaults = .standard) {
        self.actions = actions
        self.defaults = defaults
        // The flag, not the keychain. Reading the item itself here is a synchronous trip to
        // securityd, measured at up to 84 s: a settings window that appears to hang on open.
        self.tokenEditor = tokenEditor ?? TokenEditor(hasToken: Credentials.hasStoredOwnToken)
        self.hasNotch = hasNotch ?? Prefs.hasNotch
        self.tab = tab ?? SettingsTab(rawValue: defaults.string(forKey: "settingsTab") ?? "") ?? .general
        hooks = actions.hookState()
    }

    /// Everything that can have changed while the window was closed, or while the reader was in
    /// System Settings answering the question this page sent them there with.
    func reload() {
        hooks = actions.hookState()
        hooksRefused = false
        Task { permission = await actions.permission() }
        let detect = actions.detect
        Task { detected = await Task.detached(priority: .userInitiated) { detect() }.value }
    }

    func reloadPermission() { Task { permission = await actions.permission() } }

    func setHooks(_ on: Bool) {
        hooksRefused = !(on ? actions.installHooks() : actions.removeHooks())
        hooks = hooksRefused ? actions.hookState() : on ? .installed : .absent
    }

    func testPush(_ address: String, stillCurrent: @escaping () -> Bool) {
        isTestingPush = true
        Task {
            let result = await Notifier.testPush(address)
            isTestingPush = false
            // Edited meanwhile: this answer is about another address.
            if stillCurrent() { pushTest = result }
        }
    }

    func forgetPushTest() { if pushTest != nil { pushTest = nil } }

    // MARK: Reading this Mac

    nonisolated static func readHooks() -> HookState {
        guard HookProvider.isInstalled else { return .absent }
        let source = Bundle.resources.url(forResource: "pwe-ai-bar-hook", withExtension: "sh")
        return HookProvider.installedScriptIsCurrent(source: source) ? .installed : .stale
    }

    /// Whether a login exists, never whether it still works. Off the main thread, and never from
    /// inside a view body: SwiftUI re-evaluates one far more often than anyone installs an IDE.
    nonisolated static func detect() -> [Provider: Detected] {
        var out: [Provider: Detected] = [:]
        for p in Provider.allCases where p.unavailableReason == nil {
            switch p {
            case .claude:
                out[p] = Credentials.sharedItemExists() ? .signedIn
                       : Credentials.claudeCodePresent() ? .signedOut : .absent
            case .codex:  out[p] = CodexAppServer.executable() != nil ? .present : .absent
            default:      out[p] = ExtraProviders.installed(p) ? .signedIn : .absent
            }
        }
        return out
    }

    nonisolated static func readPermission() async -> UNAuthorizationStatus? {
        // `current()` traps in a process that is not an app bundle.
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundlePath.hasSuffix(".app") else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

/// One line about a tool, and the one button that would help, if one would.
struct ToolStatus: Equatable {
    enum Fix: Equatable {
        case signIn, openClaude, installClaude
        var title: String {
            switch self {
            case .signIn:        return L("cta.signIn", "Sign in")
            case .openClaude:    return L("cta.openClaude", "Open Claude Code")
            case .installClaude: return L("cta.installClaude", "Get Claude Code")
            }
        }
        var help: String {
            switch self {
            case .signIn: return L("cta.signIn.help", "Opens Terminal and signs in for you")
            case .openClaude:
                return L("cta.openClaude.help",
                         "Opens Claude Code in Terminal; using it renews the login this app reads")
            case .installClaude: return L("cta.installClaude.help", "Opens the Claude Code download page")
            }
        }
    }
    var text: String
    var needsAttention = false
    var fix: Fix?

    private static var off: ToolStatus { .init(text: L("settings.tool.off", "Off, not read")) }
    private static var reading: ToolStatus { .init(text: L("settings.tool.reading", "Reading…")) }

    /// Claude says more than the others because more can happen to it: the login belongs to Claude
    /// Code, runs out after eight hours, and only Claude Code can renew it.
    static func claude(tracked: Bool, blocker: ClaudeProvider.Blocker, details: ClaudeProvider.Details,
                       renews: Bool, now: Date = Date()) -> ToolStatus {
        guard tracked else { return off }
        let ownToken = details.source == .ownToken
        switch blocker {
        case .none:
            guard let at = details.lastSuccessAt else { return reading }
            let source = ownToken ? L("settings.tool.byToken", "Using your token")
                                  : L("settings.tool.signedIn", "Signed in")
            return .init(text: source + " · " + String(format: L("settings.tool.read", "read %@"), Ago.text(at, now: now)))
        case .expired:
            return .init(text: renews
                         ? L("settings.tool.expired.renews", "Login expired. Claude Code will be asked to renew it")
                         : L("settings.tool.expired", "Login expired"),
                         needsAttention: true, fix: .openClaude)
        case .keychainRefused:
            return .init(text: L("settings.tool.unreadable", "Claude Code's login could not be read"),
                         needsAttention: true, fix: .openClaude)
        case .notLoggedIn:
            return .init(text: L("settings.tool.signedOut", "Not signed in"), needsAttention: true, fix: .signIn)
        case .notInstalled:
            return .init(text: L("cta.notInstalled", "Claude Code is not on this Mac"),
                         needsAttention: true, fix: .installClaude)
        case .unauthorized, .forbidden, .credentialsChanged:
            // A token the reader pasted is replaced in the row below, not by signing in.
            return ownToken
                ? .init(text: L("settings.tool.tokenRefused", "Your token cannot read the quota"), needsAttention: true)
                : .init(text: L("settings.tool.refused", "This login cannot read the quota. Sign in again"),
                        needsAttention: true, fix: .signIn)
        case .network, .invalidResponse:
            return .init(text: L("settings.tool.retrying", "No answer just now, trying again by itself"))
        case .rateLimited(let until):
            return .init(text: String(format: L("cta.rateLimited", "Rate limited — retrying in %d min"),
                                      max(1, Int(ceil(until.timeIntervalSince(now) / 60)))))
        }
    }

    static func other(_ p: Provider, tracked: Bool, snapshot: Snapshot, detected: Detected?,
                      now: Date = Date()) -> ToolStatus {
        guard tracked else { return off }
        if let trouble = snapshot.connections[p] { return .init(text: trouble, needsAttention: true) }
        if let at = snapshot.windows(of: p).map(\.observedAt).max() {
            return .init(text: L("settings.tool.connected", "Connected") + " · "
                         + String(format: L("settings.tool.read", "read %@"), Ago.text(at, now: now)))
        }
        if detected == .absent { return .init(text: L("settings.tool.absent", "Not found on this Mac")) }
        return snapshot.logsRead ? .init(text: L("settings.tool.nothing", "No quota read yet")) : reading
    }
}
