import SwiftUI

/// The four pages of the settings window, in the order the toolbar shows them.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, display, alerts, tools
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("settings.tab.general", "General")
        case .display: return L("settings.tab.display", "Display")
        case .alerts:  return L("settings.tab.alerts", "Alerts")
        case .tools:   return L("settings.tab.tools", "Tools")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .display: return "menubar.rectangle"
        case .alerts:  return "bell"
        case .tools:   return "terminal"
        }
    }
}

/// One page of the settings window: whichever the toolbar has picked.
///
/// Until 1.8.0 this was one collapsible column of 40 controls, 1,898 pt tall when open. A page is
/// now short enough to be read whole, so nothing has to be hidden to make it fit. The controls are
/// the system's own grouped form: name on the left, control on the right.
struct SettingsView: View {
    static let width: CGFloat = 520

    @ObservedObject var model: SettingsModel
    @ObservedObject var store: Store
    @ObservedObject var prefs: Prefs
    @ObservedObject var updates: Updater
    /// Injectable so a test can assert against a stated screen height rather than whichever
    /// machine happens to run it.
    var usableHeight: () -> CGFloat? = { NSScreen.main?.visibleFrame.height }
    /// The height this page wants, reported to whoever owns the window. Same contract as the
    /// panel's: SwiftUI measures, the owner applies. `NSHostingView.fittingSize` is 0 for a hosted
    /// ScrollView until layout, and a window sized from it opened as a bare title bar.
    var onHeight: (CGFloat) -> Void = { _ in }
    @State private var contentHeight: CGFloat = 0

    /// 120 pt of chrome: the title bar with its toolbar, plus a margin top and bottom.
    static func ceiling(usableHeight: CGFloat? = nil) -> CGFloat {
        Theme.ceiling(usableHeight: usableHeight, inset: 120)
    }

    /// Everything, or the ceiling, whichever is smaller — and nil until SwiftUI has measured.
    private var desiredHeight: CGFloat? {
        guard contentHeight > 0 else { return nil }
        return min(contentHeight, Self.ceiling(usableHeight: usableHeight()))
    }

    var body: some View {
        // Every page fits without scrolling on any Mac this runs on. The scroller is for the day
        // one does not: a control below the fold must be awkward to reach, never unreachable.
        ScrollView {
            page
                .frame(width: Self.width)
                .fixedSize(horizontal: false, vertical: true)
                .measuring(SettingsHeight.self)
        }
        .frame(width: Self.width)
        .frame(maxHeight: Self.ceiling(usableHeight: usableHeight()), alignment: .top)
        .tint(Theme.accent)
        .onPreferenceChange(SettingsHeight.self) { contentHeight = $0 }
        .onChange(of: desiredHeight) { if let h = $0 { onHeight(h) } }
        .onAppear { if let h = desiredHeight { onHeight(h) } }
    }

    @ViewBuilder private var page: some View {
        switch model.tab {
        case .general: GeneralPage(model: model, prefs: prefs, updates: updates)
        case .display: DisplayPage(store: store, prefs: prefs)
        case .alerts:  AlertsPage(model: model, prefs: prefs)
        case .tools:   ToolsPage(model: model, store: store, prefs: prefs)
        }
    }

    /// Falls back to a dash rather than to "1.0.0" or an empty string: a wrong version on screen
    /// is worse than an admitted unknown, because this line is the thing being trusted to settle
    /// the question "is the fix in the copy I am looking at".
    ///
    /// It asks whether `Bundle.main` **is this app**, not merely whether it has a version. A test
    /// host has one of its own, and the screenshots made for the website once said "PWE AI Bar
    /// 16.0", which was the Xcode version.
    nonisolated static var version: String {
        guard Bundle.main.bundleIdentifier == bundleID,
              let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return "—" }
        return v
    }

    /// Kept next to the accessor that needs it rather than derived from `Bundle.main`, which is
    /// the thing being checked.
    nonisolated static let bundleID = "com.paradiseproduction.pweaibar"
}

/// A page: the system's grouped form, at its natural height. The form scrolls by itself, which
/// inside the window's own scroller would be a second one that never moves.
struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollDisabled(true)
    }
}

/// The line under a group: what will happen, or what leaves this Mac. Never what a control is
/// called for; the control says that itself.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
    }
}

/// The settings page's measured content height. Its own key rather than the panel's, so the two
/// windows can never report into each other.
///
/// `max`, not "take the latest": a ScrollView's own internals also contribute this key, at its
/// default of 0, and they can arrive after the measurement — which turned 678 into 0 and left the
/// window at whatever it happened to be.
enum SettingsHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
