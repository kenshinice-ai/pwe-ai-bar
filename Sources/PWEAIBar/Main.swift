import AppKit

/// Built with `-parse-as-library`, so the entry point is an explicit `@main` on the main actor
/// rather than a top-level `main.swift` — the delegate is main-actor isolated and cannot be
/// constructed from a nonisolated top level.
@main
enum PWEAIBarMain {
    @MainActor
    static func main() {
        // The same read the settings footer uses, so "which build is this" can be answered
        // without opening a window — and so the footer's claim is checkable from outside the
        // app, which a number that exists to settle that question needs to be.
        // Every rendering flag below draws text, so the language has to be settled before any of
        // them runs. The app itself does this in `applicationDidFinishLaunching`, which these
        // paths return before ever reaching — so until 1.3.0 `--panel` and `--endurance` drew in
        // whatever the Mac was set to, and the Chinese images on the website could only be made
        // by hand. Which is why they were still showing a typeface the app had stopped using.
        //
        // `-language zh-Hans` is the same spelling every other app in the family takes.
        if let i = CommandLine.arguments.firstIndex(of: "-language"),
           i + 1 < CommandLine.arguments.count,
           let chosen = Language(rawValue: CommandLine.arguments[i + 1]) {
            Loc.language = chosen
        }
        if CommandLine.arguments.contains("--version") {
            print(SettingsView.version)
            return
        }
        // What switching off Settings ▸ Tools ▸ Know when Claude is waiting does, for somebody who is uninstalling from a
        // script. Exits non-zero when the settings file was left alone, which is what an unreadable
        // or symlinked one gets.
        if CommandLine.arguments.contains("--remove-hooks") {
            let removed = HookProvider.uninstall()
            print(removed ? L("cli.hooks.removed", "PWE AI Bar's hooks are not in Claude Code's settings.")
                          : L("cli.hooks.kept", "Claude Code's settings could not be changed safely, so nothing was. Check ~/.claude/settings.json."))
            exit(removed ? 0 : 1)
        }
        if CommandLine.arguments.contains("--panel-demo") {
            PanelDemo.run(CommandLine.arguments)
            return
        }
        if CommandLine.arguments.contains("--settings-demo") {
            SettingsDemo.run(CommandLine.arguments)
            return
        }
        if CommandLine.arguments.contains("--selfcheck") {
            exit(Probe.selfcheck() ? 0 : 1)
        }
        if CommandLine.arguments.contains("--credprobe") {
            Probe.keychainProbe()
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--icon"),
           i + 1 < CommandLine.arguments.count {
            Probe.icons(into: CommandLine.arguments[i + 1])
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--panel"),
           i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            let sem = DispatchSemaphore(value: 0)
            Task { @MainActor in await Probe.panels(into: dir); sem.signal() }
            while sem.wait(timeout: .now()) == .timedOut {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            return
        }
        // Headless credential setup, so a token can be piped straight in:
        //     claude setup-token | "PWE AI Bar.app/Contents/MacOS/PWEAIBar" --token -
        // `--notify` answers the only question that matters when an alert fires and nothing
        // appears: did the OS take it? Everything else in this app can be inspected from the
        // outside; notification delivery cannot.
        if CommandLine.arguments.contains("--notify") {
            let sem = DispatchSemaphore(value: 0)
            Task { @MainActor in
                await Notifier.shared.diagnose()
                sem.signal()
            }
            while sem.wait(timeout: .now()) == .timedOut {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--token") {
            let arg = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : ""
            var value = arg
            if arg == "-" {
                value = String(data: FileHandle.standardInput.readDataToEndOfFile(),
                               encoding: .utf8) ?? ""
            }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = Credentials.storeOwnToken(value).succeeded
            if ok { UserDefaults.standard.set(!value.isEmpty, forKey: "claudeManualTokenSelected") }
            print(value.isEmpty ? (ok ? "已清除令牌" : "清除失败")
                                : (ok ? "已保存令牌，额度有效性将在应用中验证" : "保存失败"))
            return
        }
        // `--credentials-read-only` stays as a spelling people already type. Every check is
        // read-only now: nothing in the app renews or rewrites the login any more.
        if CommandLine.arguments.contains("--credentials")
            || CommandLine.arguments.contains("--credentials-read-only") {
            let sem = DispatchSemaphore(value: 0)
            Task { await Probe.quotaStatus(); sem.signal() }
            while sem.wait(timeout: .now()) == .timedOut {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--endurance"),
           i + 1 < CommandLine.arguments.count {
            Probe.endurance(into: CommandLine.arguments[i + 1])
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--stress"),
           i + 1 < CommandLine.arguments.count {
            Probe.stress(into: CommandLine.arguments[i + 1])
            return
        }
        if CommandLine.arguments.contains("--cred") {
            Probe.credentialsHelp()
            return
        }
        if CommandLine.arguments.contains("--popover") {
            Probe.popoverGeometry()
            return
        }
        if CommandLine.arguments.contains("--probe") {
            Probe.run()
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // The delegate must outlive this scope; `run()` never returns until quit.
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
