import SwiftUI

/// The tools on this Mac, one switch each, and everything about Claude Code under Claude Code.
///
/// Only what was found, or is switched on: a switch for a tool that is not here reads nothing.
struct ToolsPage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var store: Store
    @ObservedObject var prefs: Prefs
    @ObservedObject private var tokenEditor: TokenEditor
    @State private var editingToken = false
    @State private var token = ""

    init(model: SettingsModel, store: Store, prefs: Prefs) {
        self.model = model; self.store = store; self.prefs = prefs
        tokenEditor = model.tokenEditor
    }

    /// Everything that could ever report a quota from this Mac, split by whether it is here.
    static func split(detected: [Provider: Detected]?, tracks: (Provider) -> Bool)
        -> (listed: [Provider], missing: [Provider]) {
        let all = Provider.allCases.filter { $0.unavailableReason == nil }
        let listed = all.filter { tracks($0) || (detected?[$0] ?? .absent) != .absent }
        return (listed, detected == nil ? [] : all.filter { !listed.contains($0) })
    }

    var body: some View {
        let tools = Self.split(detected: model.detected, tracks: prefs.tracks)
        SettingsForm {
            ForEach(tools.listed, id: \.rawValue) { p in
                Section {
                    toolRow(p)
                    if p == .claude { claudeRows }
                } footer: {
                    if p == tools.listed.last { missing(tools.missing) }
                }
            }
            if tools.listed.isEmpty { Section { } footer: { missing(tools.missing) } }
        }
    }

    private func toolRow(_ p: Provider) -> some View {
        let status = p == .claude
            ? ToolStatus.claude(tracked: prefs.tracks(p), blocker: store.blocker,
                                details: store.snapshot.claudeDetails, renews: prefs.autoRenewClaude)
            : ToolStatus.other(p, tracked: prefs.tracks(p), snapshot: store.snapshot, detected: model.detected?[p])
        return HStack(spacing: 10) {
            ProviderMarkView(provider: p).frame(width: 18, height: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name)
                Text(status.text).font(.callout)
                    .foregroundStyle(status.needsAttention ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.s2)
            if let fix = status.fix {
                Button(fix.title) { perform(fix) }.help(fix.help)
            }
            Toggle(String(format: L("settings.a11y.track", "Read %@"), p.name),
                   isOn: Binding(get: { prefs.tracks(p) }, set: { on in
                       prefs.setTracking(p, on)
                       model.actions.refresh()
                   }))
                .labelsHidden()
        }
    }

    private func perform(_ fix: ToolStatus.Fix) {
        switch fix {
        case .signIn:        model.actions.signIn()
        case .openClaude:    model.actions.openClaude()
        case .installClaude: if let url = Provider.claude.fallbackURL { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: Claude Code

    @ViewBuilder private var claudeRows: some View {
        if prefs.tracks(.claude) {
            Toggle(isOn: $prefs.autoRenewClaude) {
                Text(L("settings.renew", "Renew an expired login"))
                Text(L("settings.renew.note", "Claude Code does it itself. No quota is used."))
            }
        }
        // Hooks go on reporting with Claude switched off, so the way to take them out stays.
        if prefs.tracks(.claude) || model.hooks != .absent {
            Toggle(isOn: Binding(get: { model.hooks != .absent }, set: model.setHooks)) {
                Text(L("settings.hooks", "Know when Claude is waiting"))
                Text(hooksNote).foregroundStyle(model.hooksRefused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
            }
            if model.hooks == .stale {
                LabeledContent(L("settings.hooks.stale", "The hook script is from an older version")) {
                    Button(L("settings.hooks.update", "Update it")) { model.setHooks(true) }
                }
            }
        }
        if prefs.tracks(.claude) { tokenRow }
    }

    private var hooksNote: String {
        model.hooksRefused
            ? L("settings.hooks.refused", "Nothing was changed: ~/.claude/settings.json could not be edited safely.")
            : L("settings.hooks.note", "Adds three hooks to Claude Code's settings. Turning it off removes them.")
    }

    /// The token is a fallback: the login is tried first, and this only when there is none that
    /// works. Its field appears when asked for, because almost nobody needs it.
    @ViewBuilder private var tokenRow: some View {
        if editingToken {
            VStack(alignment: .leading, spacing: Theme.s2) {
                HStack(spacing: Theme.s2) {
                    SecureField(L("settings.token.a11y", "Token"), text: $token,
                                prompt: Text(L("settings.token.field", "Paste a token that may read the quota")))
                        .labelsHidden().textFieldStyle(.roundedBorder)
                        .onSubmit(save)
                    Button(L("settings.token.cancel", "Cancel")) { editingToken = false; token = "" }
                    Button(L("settings.token.save", "Save"), action: save)
                        .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                tokenMessage
            }
            .disabled(tokenEditor.isSaving)
        } else {
            LabeledContent {
                HStack(spacing: Theme.s2) {
                    if tokenEditor.hasToken {
                        Button(L("settings.token.clear", "Clear")) {
                            Task { await tokenEditor.submit("", save: model.actions.saveToken) }
                        }
                    }
                    Button(tokenEditor.hasToken ? L("settings.token.replace", "Replace…")
                                                : L("settings.token.enter", "Enter a token…")) { editingToken = true }
                }
                .disabled(tokenEditor.isSaving)
            } label: {
                Text(L("settings.token", "Backup token"))
                if tokenEditor.message.isEmpty {
                    Text(L("settings.token.note", "Used when the login does not work. Usually not needed."))
                } else { tokenMessage }
            }
        }
    }

    @ViewBuilder private var tokenMessage: some View {
        if !tokenEditor.message.isEmpty {
            Text(tokenEditor.message).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            if await tokenEditor.submit(token, save: model.actions.saveToken) { token = ""; editingToken = false }
        }
    }

    // MARK: What is not here

    @ViewBuilder private func missing(_ tools: [Provider]) -> some View {
        if model.detected == nil {
            SettingsNote(L("settings.detecting", "Looking for other tools on this Mac…"))
        } else if !tools.isEmpty {
            SettingsNote(String(format: L("settings.missing", "Not found on this Mac: %@. Once one is installed and "
                                          + "signed in, it appears here for you to turn on."),
                                Self.list(tools.map(\.name))))
        }
    }

    static func list(_ names: [String]) -> String {
        // The formatter writes "Devin和Grok"; Latin names in a Chinese line want air around them.
        if Loc.isCJK, names.count > 1 { return names.dropLast().joined(separator: "、") + " 和 " + names[names.count - 1] }
        let f = ListFormatter()
        f.locale = Locale(identifier: "en")
        return f.string(from: names) ?? names.joined(separator: ", ")
    }
}
