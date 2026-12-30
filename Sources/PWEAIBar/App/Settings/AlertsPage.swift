import SwiftUI

/// Whether to say anything, where, and with what sound.
struct AlertsPage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var prefs: Prefs

    private var hearsClaude: Bool { model.hooks != .absent }
    private var pushAddress: String { prefs.pushURL.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: $prefs.notifies) {
                    Text(L("settings.notifies", "System notifications"))
                    Text(hearsClaude
                         ? L("settings.notifies.all", "Quota running low, used up or reset; Claude waiting, finished or failed")
                         : L("settings.notifies.quota", "Quota running low, used up or reset"))
                }
                // Only on a Mac that has a notch: an option that can never work is not a choice.
                if model.hasNotch {
                    Toggle(isOn: $prefs.notchDrops) {
                        Text(L("settings.notch", "Drop down from the notch"))
                        Text(hearsClaude
                             ? L("settings.notch.note", "When Claude is waiting for you")
                             : L("settings.notch.needsHooks", "Needs “Know when Claude is waiting” on the Tools page"))
                    }
                    .disabled(!hearsClaude)
                }
                Toggle(L("settings.sound", "Sound"), isOn: $prefs.sound).disabled(!prefs.notifies)
            } footer: { permission }

            Section {
                HStack(spacing: Theme.s2) {
                    TextField(L("settings.push.a11y", "Push address"), text: $prefs.pushURL,
                              prompt: Text(L("settings.push.field", "Paste an https:// address from ntfy or Bark")))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: prefs.pushURL) { _ in model.forgetPushTest() }
                    Button(L("settings.push.test", "Send a test")) {
                        let sent = prefs.pushURL
                        model.testPush(sent) { [prefs] in prefs.pushURL == sent }
                    }
                    .disabled(pushAddress.isEmpty || model.isTestingPush)
                }
            } header: {
                Text(L("settings.push", "Push to your phone"))
            } footer: {
                SettingsNote(model.pushTest?.text
                             ?? L("settings.push.note", "Alerts also go to your phone once you have been away "
                                  + "from the keyboard for 5 minutes. Leave it empty for no push."))
            }
        }
    }

    /// What macOS has to say about it, when it has anything to say. Granted needs no sentence.
    @ViewBuilder private var permission: some View {
        if !prefs.notifies {
            SettingsNote(L("settings.notifies.off", "Off, only the menu bar changes colour."))
        } else if model.permission == .denied {
            HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
                SettingsNote(L("settings.notifies.denied", "macOS does not allow this app to notify you."))
                Button(L("settings.notifies.allow", "Open System Settings…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } else if model.permission == .notDetermined {
            SettingsNote(L("settings.notifies.ask", "macOS asks for permission the first time there is something to tell you."))
        }
    }
}
