import SwiftUI

/// Starting up, language, how often to read, and updates.
struct GeneralPage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var prefs: Prefs
    @ObservedObject var updates: Updater

    private static let repository = URL(string: "https://github.com/kenshinice-ai/pwe-ai-bar")!
    private static let support = URL(string: "https://pwestudio.site/support")!

    var body: some View {
        VStack(spacing: 0) {
            SettingsForm {
                Section {
                    Toggle(L("settings.launchAtLogin", "Open when you log in to this Mac"), isOn: $prefs.launchAtLogin)
                    Picker(L("settings.language", "Language"), selection: $prefs.language) {
                        ForEach(Language.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker(L("settings.refresh", "Read the quota"), selection: $prefs.refreshInterval) {
                        ForEach(RefreshInterval.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section { updateRows } footer: { SettingsNote(updatesNote) }
            }
            footer
        }
        .onAppear { prefs.syncLoginItem() }
    }

    /// Off until it is turned on. The switch says what on means, install, and the note says what
    /// leaves this Mac: short enough to print, so nobody has to go and look it up.
    @ViewBuilder private var updateRows: some View {
        let on = prefs.updateChecks == true
        Toggle(L("settings.updates.auto", "Install new versions automatically"),
               isOn: Binding(get: { on }, set: { prefs.updateChecks = $0; updates.setAutomatic($0) }))
        if on, !updates.installsByItself {
            // A switch that came over from 1.6.x: it was turned on when it only promised to tell.
            LabeledContent {
                Button(L("settings.updates.installThem", "Install them")) { updates.setAutomatic(true) }
            } label: {
                Text(L("settings.updates.shownOnly", "New versions are still shown to you first"))
                Text(L("settings.updates.shownOnly.why", "You turned this on when it only told you about them."))
            }
        }
        LabeledContent {
            // Shown with the switch off too: asking by hand is its own consent for one check.
            if model.actions.canCheckForUpdates() || updates.pending != nil {
                Button(updates.pending == nil ? L("menu.checkForUpdates", "Check for Updates…")
                                              : L("settings.updates.install", "Update…")) { updates.checkNow() }
            }
        } label: {
            Text(String(format: L("settings.version", "Version %@"), model.actions.version())).monospacedDigit()
            if let version = updates.pending {
                Text(String(format: L("settings.updates.available", "%@ is out"), version))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private var updatesNote: String {
        L("settings.updates.note",
          "When on, it asks pwestudio.site once a day for a new version and current model prices. "
          + "A new version is installed when you quit. Your account, tokens and usage are never sent.")
    }

    /// Nothing in the panel asks for support except the page a card is shared from, nothing counts days, nothing is
    /// locked. Quit is here because right-clicking a menu-bar icon is a thing you know or do not,
    /// and an app with no Dock icon gives you nothing else to try.
    private var footer: some View {
        HStack(spacing: Theme.s3) {
            Button(L("settings.support", "Support PWE…")) { NSWorkspace.shared.open(Self.support) }
                .buttonStyle(.link)
            Button("GitHub") { NSWorkspace.shared.open(Self.repository) }
                .buttonStyle(.link)
            Spacer()
            Button(L("menu.quitNamed", "Quit PWE AI Bar")) { NSApplication.shared.terminate(nil) }
        }
        .padding(.horizontal, 20).padding(.bottom, 20)
    }
}
