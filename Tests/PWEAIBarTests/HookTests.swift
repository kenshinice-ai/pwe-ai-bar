import Foundation
import XCTest
@testable import PWEAIBar

final class HookTests: XCTestCase {
    func testInvalidConfigurationIsNeverReplaced() throws {
        for contents in ["{\"keep\":true,", "[]", "{\"hooks\":false}", "{\"hooks\":{\"Stop\":42}}",
                         "{\"hooks\":{\"Stop\":[{\"hooks\":false}]}}"] {
            let space = try TestSpace()
            let settings = try space.file("settings.json", contents)
            let source = try space.file("source.sh", "#!/bin/bash\nexit 0\n")
            let script = space.root.appendingPathComponent("hook.sh")
            XCTAssertFalse(HookProvider.install(scriptPath: script.path, settings: settings, source: source))
            XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), contents)
            XCTAssertFalse(FileManager.default.fileExists(atPath: script.path))
        }
    }

    func testMissingConfigCreationAndCopyFailure() throws {
        let space = try TestSpace()
        let settings = space.root.appendingPathComponent("nested/settings.json")
        let script = space.root.appendingPathComponent("installed/hook.sh")
        XCTAssertFalse(HookProvider.install(scriptPath: script.path, settings: settings,
                                           source: space.root.appendingPathComponent("missing")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: settings.path))
        let source = try space.file("source.sh", "#!/bin/bash\nexit 0\n")
        XCTAssertTrue(HookProvider.install(scriptPath: script.path, settings: settings, source: source))
        XCTAssertTrue(HookProvider.isInstalled(settings: settings, script: script))
    }

    func testPreservesOtherHooksBacksUpAndQuotesPaths() throws {
        let space = try TestSpace()
        let original = "{\"keep\":{\"flag\":true},\"hooks\":{\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"echo existing\"}]}]}}"
        let settings = try space.file("settings.json", original)
        let source = try space.file("source.sh", "#!/bin/bash\nprintf '%s' \"$1\"\n")
        let script = space.root.appendingPathComponent("space ' dollar$ `backtick`; /pwe-ai-bar-hook.sh")
        XCTAssertTrue(HookProvider.install(scriptPath: script.path, settings: settings, source: source))
        let data = try Data(contentsOf: settings)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(root["keep"])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: [[String: Any]]])
        XCTAssertEqual(hooks["Stop"]?.count, 2)
        let backups = try FileManager.default.contentsOfDirectory(at: space.root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("pwe-backup") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), Data(original.utf8))
        XCTAssertTrue(HookProvider.install(scriptPath: script.path, settings: settings, source: source))
        XCTAssertEqual(try Data(contentsOf: settings), data)
        let process = Process(); let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", HookProvider.shellQuote(script.path) + " answered"]
        process.standardOutput = output
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8), "answered")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: script.path)
        XCTAssertFalse(HookProvider.isInstalled(settings: settings, script: script))
    }

    func testSymbolicLinkConfigurationIsPreserved() throws {
        let space = try TestSpace()
        let target = try space.file("original.json", "{\"keep\":true}")
        let settings = space.root.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: target)
        let script = try space.file("hook.sh", "#!/bin/bash\nexit 0\n")
        XCTAssertFalse(HookProvider.install(scriptPath: script.path, settings: settings))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: settings.path), target.path)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "{\"keep\":true}")
    }

    func testCorruptBatchIsQuarantinedWithoutBlockingValidEvents() async throws {
        let space = try TestSpace()
        for i in 0..<256 { _ = try space.file("events/\(i).json", "invalid") }
        _ = try space.file("events/zz-valid.json", "{\"kind\":\"waiting\",\"session\":\"s\",\"at\":\(Date().timeIntervalSince1970)}")
        let reader = HookEventReader(directory: space.root)
        _ = await reader.events()
        let events = await reader.events()
        XCTAssertEqual(events.count, 1)
        let retained = try FileManager.default.contentsOfDirectory(at: space.root.appendingPathComponent("events"), includingPropertiesForKeys: nil)
        XCTAssertEqual(retained.filter { $0.pathExtension == "invalid" }.count, 256)
    }

    func testUnreadableConfigDoesNotBecomeEmptyConfig() throws {
        let space = try TestSpace()
        let settings = space.root.appendingPathComponent("directory-not-a-file")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        let script = try space.file("hook.sh", "#!/bin/bash\nexit 0\n")
        XCTAssertFalse(HookProvider.install(scriptPath: script.path, settings: settings))
        var directory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: settings.path, isDirectory: &directory))
        XCTAssertTrue(directory.boolValue)
    }

    func testConcurrentRealHookWritersAndDurableConsumption() async throws {
        let space = try TestSpace()
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = project.appendingPathComponent("hooks/pwe-ai-bar-hook.sh")
        XCTAssertEqual(try Data(contentsOf: script), try Data(contentsOf: project.appendingPathComponent("Sources/PWEAIBar/Resources/pwe-ai-bar-hook.sh")))
        var processes: [Process] = []
        for i in 0..<60 {
            let process = Process(); let input = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path, i == 0 ? "answered" : "waiting"]
            process.environment = ProcessInfo.processInfo.environment.merging(["PWEBAR_EVENT_DIR": space.root.path]) { _, new in new }
            process.standardInput = input
            try process.run()
            input.fileHandleForWriting.write(Data("{\"session_id\":\"synthetic-\(i)\",\"message\":\"private synthetic input\"}".utf8))
            try input.fileHandleForWriting.close()
            processes.append(process)
        }
        for process in processes { process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0) }
        let spool = space.root.appendingPathComponent("events")
        let files = try FileManager.default.contentsOfDirectory(at: spool, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 60, "No eviction of unread events, even above the old 40-event ring")
        for file in files { XCTAssertNotNil(HookProvider.decode(try Data(contentsOf: file))) }
        let reader = HookEventReader(directory: space.root)
        let events = await reader.events()
        XCTAssertEqual(events.count, 60)
        XCTAssertFalse(try XCTUnwrap(events.first { $0.kind == .answered }).text.contains("private"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: spool, includingPropertiesForKeys: nil).isEmpty)
        let restarted = HookEventReader(directory: space.root)
        let restored = await restarted.events()
        XCTAssertEqual(Set(restored.map(\.key)), Set(events.map(\.key)))
    }

    func testNewestEventResolvesWaitingAndLegacyKeysStayStable() async throws {
        let space = try TestSpace(); let clock = TestClock()
        _ = try space.file("events.jsonl", "{\"kind\":\"waiting\",\"session\":\"s\",\"at\":\(clock.date.timeIntervalSince1970)}\n{\"kind\":\"answered\",\"session\":\"s\",\"at\":\(clock.date.timeIntervalSince1970 + 1)}\n")
        clock.date.addTimeInterval(2)
        let reader = HookEventReader(directory: space.root, now: { clock.date })
        let events = await reader.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.kind, .answered)
        let again = await reader.events()
        XCTAssertEqual(events.map(\.key), again.map(\.key))
    }

    func testFailedStateSavePreservesUnreadSpool() async throws {
        let space = try TestSpace()
        _ = try space.file("events/e.json", "{\"kind\":\"waiting\",\"session\":\"s\",\"at\":\(Date().timeIntervalSince1970)}")
        try FileManager.default.createDirectory(at: space.root.appendingPathComponent("event-state.json"), withIntermediateDirectories: true)
        let reader = HookEventReader(directory: space.root)
        _ = await reader.events()
        XCTAssertTrue(FileManager.default.fileExists(atPath: space.root.appendingPathComponent("events/e.json").path))
    }
    /// The installed script is a copy. Shipping a fix inside it changes nothing on a machine
    /// that already installed the old one, and the settings file looks identical either way —
    /// so "已安装" would keep saying yes to a script from weeks ago.
    ///
    /// Everything here is a temporary path. The first version of this test reached for
    /// `HookProvider.script` — the real `~/.cache` copy on the developer's own machine — backed
    /// it up and restored it. It passed, which is exactly why it was worth changing: a test that
    /// touches real user state is one interrupted run away from leaving it broken.
    func testStaleInstalledScriptIsDetectedAndRefreshedInPlace() throws {
        let space = try TestSpace()
        let source = try space.file("bundled/pwe-ai-bar-hook.sh", "#!/bin/bash\nexit 0\n")
        let installed = space.root.appendingPathComponent("cache/pwe-ai-bar-hook.sh")
        let settings = space.root.appendingPathComponent("settings.json")

        // Nothing to compare against is not evidence of staleness.
        XCTAssertTrue(HookProvider.installedScriptIsCurrent(source: nil, script: installed))

        try FileManager.default.createDirectory(at: installed.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("#!/bin/bash\n# an older build\nexit 0\n".utf8).write(to: installed)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: installed.path)
        XCTAssertFalse(HookProvider.installedScriptIsCurrent(source: source, script: installed))

        // Refresh only ever touches a script the settings file already points at.
        XCTAssertFalse(HookProvider.refreshScript(source: source, settings: settings, script: installed),
                       "nothing installed, nothing to refresh")
        XCTAssertTrue(HookProvider.install(scriptPath: installed.path, settings: settings, source: source))

        // Installing already copied it; make it stale again and check the refresh path itself.
        try Data("#!/bin/bash\n# an older build\nexit 0\n".utf8).write(to: installed)
        XCTAssertTrue(HookProvider.refreshScript(source: source, settings: settings, script: installed))
        XCTAssertTrue(HookProvider.installedScriptIsCurrent(source: source, script: installed))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installed.path))
        XCTAssertFalse(HookProvider.refreshScript(source: source, settings: settings, script: installed),
                       "already current")
    }

    /// Until 1.6.0 there was no way back out: the cask pointed at a Remove button that did not
    /// exist. Removing takes out exactly our three entries and leaves everything else alone.
    func testUninstallRemovesOnlyOurEntriesAndBacksUp() throws {
        let space = try TestSpace()
        let original = "{\"keep\":1,\"hooks\":{\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"echo existing\"}]}],"
            + "\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"echo other\"}]}]}}"
        let settings = try space.file("settings.json", original)
        let source = try space.file("source.sh", "#!/bin/bash\nexit 0\n")
        let script = space.root.appendingPathComponent("hook dir/pwe-ai-bar-hook.sh")
        XCTAssertTrue(HookProvider.install(scriptPath: script.path, settings: settings, source: source))
        XCTAssertTrue(HookProvider.isInstalled(settings: settings, script: script))

        XCTAssertTrue(HookProvider.uninstall(scriptPath: script.path, settings: settings))
        XCTAssertFalse(HookProvider.isInstalled(settings: settings, script: script))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        XCTAssertEqual(root["keep"] as? Int, 1)
        let hooks = try XCTUnwrap(root["hooks"] as? [String: [[String: Any]]])
        XCTAssertEqual(Set(hooks.keys), ["Stop", "PreToolUse"], "events we emptied are gone, others stay")
        XCTAssertEqual(hooks["Stop"]?.count, 1, "the user's own Stop hook survives")
        XCTAssertEqual((hooks["Stop"]?.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String,
                       "echo existing")

        // A second removal finds nothing to do and writes nothing.
        let after = try Data(contentsOf: settings)
        XCTAssertTrue(HookProvider.uninstall(scriptPath: script.path, settings: settings))
        XCTAssertEqual(try Data(contentsOf: settings), after)
        XCTAssertTrue(HookProvider.uninstall(scriptPath: script.path,
                                             settings: space.root.appendingPathComponent("absent.json")))
    }

    func testUninstallRefusesWhatInstallRefuses() throws {
        let space = try TestSpace()
        let corrupt = try space.file("settings.json", "{\"hooks\":{\"Stop\":42}}")
        XCTAssertFalse(HookProvider.uninstall(scriptPath: "/x/hook.sh", settings: corrupt))
        XCTAssertEqual(try String(contentsOf: corrupt, encoding: .utf8), "{\"hooks\":{\"Stop\":42}}")
    }

    /// Without the Command Line Tools, /usr/bin/python3 is an installer prompt, not Python. The
    /// script's own fallback has to produce records the reader accepts, escapes and all.
    func testTheShellFallbackWritesRecordsTheReaderAccepts() async throws {
        let space = try TestSpace()
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = project.appendingPathComponent("hooks/pwe-ai-bar-hook.sh")
        let payloads: [(String, String)] = [
            ("waiting", #"{"session_id":"s-1","cwd":"/Users/x/my \"proj\"","message":"Needs \"permission\" — ü"}"#),
            ("answered", #"{"session_id":"s-2","prompt":"private synthetic input"}"#),
            ("finished", "not json"),
        ]
        for (kind, payload) in payloads {
            let process = Process(); let input = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path, kind]
            process.environment = ProcessInfo.processInfo.environment.merging(
                ["PWEBAR_EVENT_DIR": space.root.path, "PWEBAR_NO_PYTHON": "1"]) { _, new in new }
            process.standardInput = input
            try process.run()
            input.fileHandleForWriting.write(Data(payload.utf8))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        let files = try FileManager.default.contentsOfDirectory(at: space.root.appendingPathComponent("events"),
                                                                includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2, "a payload that is not JSON is not an event")
        let events = await HookEventReader(directory: space.root).events()
        let waiting = try XCTUnwrap(events.first { $0.id == "s-1" })
        XCTAssertEqual(waiting.kind, .waiting)
        XCTAssertEqual(waiting.text, "Needs \"permission\" — ü")
        let answered = try XCTUnwrap(events.first { $0.id == "s-2" })
        XCTAssertFalse(answered.text.contains("private"))
    }

    /// Runs the real script once, the way Claude Code does.
    static func runHook(_ kind: String, _ payload: String, in root: URL, python: Bool = true, app: String = "") throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process(); let input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [project.appendingPathComponent("hooks/pwe-ai-bar-hook.sh").path, kind]
        var environment = ["PWEBAR_EVENT_DIR": root.path, "__CFBundleIdentifier": app]
        if !python { environment["PWEBAR_NO_PYTHON"] = "1" }
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(Data(payload.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func recorded(_ root: URL) throws -> [AgentEvent] {
        try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("events"),
                                                    includingPropertiesForKeys: nil)
            .compactMap { HookProvider.decode(try Data(contentsOf: $0)) }
    }

    /// Claude Code sends one Notification event for many things. Signing in, a background agent
    /// finishing and a quota coming back were all recorded as "waiting on you", with a sound.
    func testOnlyAQuestionCountsAsWaiting() throws {
        let asks = ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
                    "something_new"]
        // idle_prompt is a finished turn nobody has typed after, not a session that has stopped.
        let news = ["idle_prompt", "auth_success", "auth_storage_failure", "elicitation_complete", "elicitation_response",
                    "agent_completed", "quota_auto_resume_fired", "quota_auto_resume_stale",
                    "quota_auto_resume_disabled", "plugin_notification"]
        for python in [true, false] {
            for type in asks + news {
                let space = try TestSpace()
                try Self.runHook("waiting", #"{"session_id":"s","message":"m","notification_type":"\#(type)"}"#,
                            in: space.root, python: python)
                XCTAssertEqual(try recorded(space.root).map(\.kind), asks.contains(type) ? [.waiting] : [],
                               "\(type), python: \(python)")
            }
            // Older Claude Code sends no type. That still counts, as it always has.
            let space = try TestSpace()
            try Self.runHook("waiting", #"{"session_id":"s","message":"m"}"#, in: space.root, python: python)
            XCTAssertEqual(try recorded(space.root).map(\.kind), [.waiting])
        }
    }

    /// Hooks left in Claude Code's settings go on calling the script. Uninstalling may take
    /// everything else, but not that file, or every event in every session reports an error.
    func testTheCaskLeavesTheScriptThatHooksStillCall() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cask = try String(contentsOf: project.appendingPathComponent("Casks/pwe-ai-bar.rb"), encoding: .utf8)
        let zapped = cask.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("\"~/.cache") }
        XCTAssertFalse(zapped.isEmpty)
        XCTAssertFalse(zapped.contains { $0.contains("hook.sh") || $0.hasPrefix("\"~/.cache/pwe-ai-bar\"") }, "\(zapped)")
    }

    /// "Take a look" goes to the app the session is in, not to whichever app the vendor makes.
    func testTheEventSaysWhichAppTheSessionIsIn() throws {
        for python in [true, false] {
            let space = try TestSpace()
            try Self.runHook("waiting", #"{"session_id":"s"}"#, in: space.root, python: python, app: "com.googlecode.iterm2")
            XCTAssertEqual(try recorded(space.root).map(\.app), ["com.googlecode.iterm2"])
            let odd = try TestSpace()
            try Self.runHook("waiting", #"{"session_id":"s"}"#, in: odd.root, python: python, app: "x\" y")
            XCTAssertEqual(try recorded(odd.root).map(\.app), [nil], "not a bundle id")
        }
        let at = Date()
        var snap = Snapshot()
        snap.events = [event("a", kind: .finished, at: at), event("b", at: at)]
        XCTAssertNil(snap.app(of: .claude))
        snap.events[0].app = "newest"; snap.events[1].app = "waiting"
        XCTAssertEqual(snap.app(of: .claude), "waiting")
        snap.events[1].app = nil
        XCTAssertEqual(snap.app(of: .claude), "newest")
        XCTAssertNil(snap.app(of: .codex))
    }
}
