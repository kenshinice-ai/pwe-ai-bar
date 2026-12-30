import SwiftUI

/// What the menu bar and the panel show. The menu bar is drawn at the top, from this Mac's own
/// readings, by the same code that draws the real one: the choice is seen before it is made.
struct DisplayPage: View {
    @ObservedObject var store: Store
    @ObservedObject var prefs: Prefs

    var body: some View {
        SettingsForm {
            Section(L("settings.menuBar", "Menu bar")) {
                MenuBarPreview(store: store, prefs: prefs)
                Picker(L("settings.shows", "Shows"), selection: $prefs.menuBarMode) {
                    ForEach(MenuBarMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                ForEach(Provider.allCases.filter(prefs.tracks), id: \.rawValue) { p in
                    Toggle(isOn: Binding(get: { prefs.showsInMenuBar(p) }, set: { prefs.setMenuBar(p, $0) })) {
                        ToolName(provider: p, text: String(format: L("settings.inMenuBar", "Show %@"), p.name))
                    }
                    // The icon alone carries no tool's figures, so there is nothing to choose.
                    .disabled(prefs.menuBarMode == .icon)
                }
            }
            Section(L("settings.panel", "Panel")) {
                Picker(L("settings.shows", "Shows"), selection: $prefs.panelMode) {
                    ForEach(PanelMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section(L("settings.percentages", "Percentages")) {
                Picker(L("settings.readout", "The number is"), selection: $prefs.showRemaining) {
                    Text(L("settings.readout.left", "How much is left")).tag(true)
                    Text(L("settings.readout.used", "How much is used")).tag(false)
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

/// The status item as it will look. Someone waiting takes over the real menu bar whatever is
/// picked here, so the preview leaves that out: every choice would look the same.
struct MenuBarPreview: View {
    @ObservedObject var store: Store
    @ObservedObject var prefs: Prefs
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var snap = store.snapshot
        snap.events = []
        return Image(nsImage: StatusIcon.render(snap, mode: prefs.menuBarMode, dark: scheme == .dark, prefs: prefs))
            .frame(maxWidth: .infinity, minHeight: 30)
            .accessibilityElement()
            .accessibilityLabel(L("settings.preview.a11y", "Menu bar preview"))
            .accessibilityValue(snap.spoken(remaining: prefs.showRemaining))
    }
}

/// A tool's silhouette and its name, the way the menu bar and the panel draw them.
struct ToolName: View {
    let provider: Provider
    let text: String
    var size: CGFloat = 13
    var body: some View {
        HStack(spacing: Theme.s2) {
            ProviderMarkView(provider: provider).frame(width: size, height: size).accessibilityHidden(true)
            Text(text)
        }
    }
}
