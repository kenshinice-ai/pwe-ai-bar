import Foundation

/// Configuration installation is deliberately separate from event consumption.
enum HookProvider {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/pwe-ai-bar")
    static let log = directory.appendingPathComponent("events.jsonl")
    /// Where the hook script drops one file per event.
    static let spool = directory.appendingPathComponent("events")
    static let settingsURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/settings.json")
    static let required = [("Notification", "waiting"), ("UserPromptSubmit", "answered"), ("Stop", "finished")]

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func command(_ path: String, _ kind: String) -> String {
        "\(shellQuote(path)) \(kind)"
    }

    private static func isOurCommand(_ value: String?, path: String, kind: String) -> Bool {
        // Exact legacy command compatibility; never claim ownership by substring alone.
        value == command(path, kind)
            || value == "\(path.replacingOccurrences(of: " ", with: "\\ ")) \(kind)"
    }

    private static func configuration(_ data: Data) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        if let raw = root["hooks"] {
            guard let hooks = raw as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
            for (event, _) in required where hooks[event] != nil {
                guard let matchers = hooks[event] as? [[String: Any]],
                      matchers.allSatisfy({ $0["hooks"] is [[String: Any]] }) else {
                    throw CocoaError(.propertyListReadCorrupt)
                }
            }
        }
        return root
    }

    static var script: URL { directory.appendingPathComponent("pwe-ai-bar-hook.sh") }

    static var isInstalled: Bool { isInstalled(settings: settingsURL, script: script) }

    /// The installed script is a copy, so an app update leaves the old one running. Nothing in
    /// the settings file changes when we fix a bug inside it, so "已安装" would keep saying yes
    /// to a script written weeks ago — which is exactly how a concurrency fix ships to nobody.
    static func installedScriptIsCurrent(source: URL?, script: URL? = nil) -> Bool {
        guard let source, let want = try? Data(contentsOf: source) else { return true }
        return (try? Data(contentsOf: script ?? Self.script)) == want
    }

    /// Replace our own copy in place when it has fallen behind. Only ever touches a file this
    /// app wrote, in this app's cache directory, and only when the settings file already points
    /// at it — installing the hooks is still a decision the user makes once, by hand.
    @discardableResult
    static func refreshScript(source: URL?, settings: URL? = nil, script: URL? = nil) -> Bool {
        let target = script ?? Self.script
        guard let source, isInstalled(settings: settings ?? settingsURL, script: target),
              !installedScriptIsCurrent(source: source, script: target),
              let bytes = try? Data(contentsOf: source) else { return false }
        guard (try? bytes.write(to: target, options: .atomic)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
        return true
    }

    static func isInstalled(settings: URL, script: URL) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: script.path),
              let data = try? Data(contentsOf: settings), let root = try? configuration(data),
              let hooks = root["hooks"] as? [String: Any] else { return false }
        return required.allSatisfy { event, kind in
            (hooks[event] as? [[String: Any]] ?? []).contains { matcher in
                // A restricted matcher does not cover all sessions.
                let match = matcher["matcher"] as? String ?? ""
                return (match.isEmpty || match == "*") &&
                    (matcher["hooks"] as? [[String: Any]] ?? []).contains {
                        $0["type"] as? String == "command"
                            && isOurCommand($0["command"] as? String, path: script.path, kind: kind)
                    }
            }
        }
    }

    /// Fail closed on unreadable/invalid existing configuration. Backup bytes before mutation.
    @discardableResult
    static func install(scriptPath: String, settings: URL = settingsURL, source: URL? = nil) -> Bool {
        let fm = FileManager.default
        do {
            // Atomic replacement would replace the link itself, losing the user's indirection.
            if (try? settings.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return false }
            let original: Data?
            do { original = try Data(contentsOf: settings) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { original = nil }
            var root = try original.map(configuration) ?? [:]
            var hooks = root["hooks"] as? [String: Any] ?? [:]
            for (event, kind) in required {
                var matchers = hooks[event] as? [[String: Any]] ?? []
                let exists = matchers.contains { matcher in
                    let match = matcher["matcher"] as? String ?? ""
                    return (match.isEmpty || match == "*") &&
                        (matcher["hooks"] as? [[String: Any]] ?? []).contains {
                            $0["type"] as? String == "command"
                                && isOurCommand($0["command"] as? String, path: scriptPath, kind: kind)
                        }
                }
                if !exists { matchers.append(["hooks": [["type": "command", "command": command(scriptPath, kind)]]]) }
                hooks[event] = matchers
            }
            root["hooks"] = hooks
            let output = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            let script = URL(fileURLWithPath: scriptPath)
            if let source {
                let bytes = try Data(contentsOf: source)
                try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: script, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            }
            guard fm.isExecutableFile(atPath: scriptPath) else { return false }
            // Repeated installs should not rewrite valid settings or create redundant backups.
            if isInstalled(settings: settings, script: script) { return true }
            try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let original {
                guard try Data(contentsOf: settings) == original else { return false }
                let backup = settings.appendingPathExtension("pwe-backup-\(UUID().uuidString)")
                try original.write(to: backup, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            } else if fm.fileExists(atPath: settings.path) { return false }
            try output.write(to: settings, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path)
            return isInstalled(settings: settings, script: script)
        } catch { return false }
    }

    /// Takes out exactly the entries `install` put in, and nothing else.
    ///
    /// The settings file is the user's own Claude Code configuration, merged into rather than
    /// owned — which is why the cask cannot zap it, and why this has to exist: until 1.6.0 the
    /// cask pointed people at a Remove button there was no code behind. Same guards as install:
    /// a symlinked or unreadable file is refused, the original bytes are backed up first, and a
    /// file that changed under us is left alone. A matcher left with no hooks, and an event
    /// left with no matchers, go too; anything else in them stays exactly where it was.
    @discardableResult
    static func uninstall(scriptPath: String? = nil, settings: URL = settingsURL) -> Bool {
        let fm = FileManager.default
        let path = scriptPath ?? script.path
        do {
            if (try? settings.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return false }
            let original: Data
            do { original = try Data(contentsOf: settings) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return true }
            var root = try configuration(original)
            guard var hooks = root["hooks"] as? [String: Any] else { return true }
            var removed = false
            for (event, kind) in required {
                guard let matchers = hooks[event] as? [[String: Any]] else { continue }
                var kept: [[String: Any]] = []
                for var matcher in matchers {
                    let entries = matcher["hooks"] as? [[String: Any]] ?? []
                    let others = entries.filter {
                        !($0["type"] as? String == "command"
                          && isOurCommand($0["command"] as? String, path: path, kind: kind))
                    }
                    if others.count == entries.count { kept.append(matcher); continue }
                    removed = true
                    if others.isEmpty { continue }
                    matcher["hooks"] = others
                    kept.append(matcher)
                }
                if kept.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = kept }
            }
            guard removed else { return true }
            if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
            let output = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            guard try Data(contentsOf: settings) == original else { return false }
            let backup = settings.appendingPathExtension("pwe-backup-\(UUID().uuidString)")
            try original.write(to: backup, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            try output.write(to: settings, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path)
            return true
        } catch { return false }
    }

    static func decode(_ data: Data) -> AgentEvent? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = (o["kind"] as? String).flatMap(AgentEvent.Kind.init),
              let secs = (o["at"] as? NSNumber)?.doubleValue, secs.isFinite else { return nil }
        let eventID = o["event_id"] as? String
        let session = o["session"] as? String ?? ""
        let project = (o["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let raw = kind == .answered ? "" : String((o["text"] as? String ?? "").prefix(200))
        let text: String
        switch kind {
        case .waiting: text = String(format: L("panel.waiting.provider", "%@ is waiting on your reply"), "Claude")
        case .finished: text = L("alert.finished", "Task finished")
        case .failed: text = L("alert.failed", "The session hit an error")
        case .answered: text = L("hook.answered", "Answered")
        }
        return AgentEvent(id: session.isEmpty ? (eventID ?? "legacy-\(secs)") : session,
                          provider: .claude, kind: kind,
                          text: raw.isEmpty ? text + (project.isEmpty ? "" : " · \(project)") : readable(raw),
                          at: Date(timeIntervalSince1970: secs), eventID: eventID,
                          transcript: kind == .waiting ? o["transcript"] as? String : nil,
                          transcriptSize: kind == .waiting ? (o["transcript_size"] as? NSNumber)?.intValue : nil,
                          app: o["app"] as? String)
    }
}

extension HookProvider {
    /// Claude Code's own sentence, said in the reader's words. Only the sentences it is known to
    /// send, matched whole (read out of 2.1.358, 2026-12-30); any other is passed on as it came,
    /// because a guess at what somebody is being asked is worse than English.
    static func readable(_ raw: String) -> String {
        let sentence = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch sentence {
        case "Claude is waiting for your input", "Claude needs your input", "Claude Code needs your input":
            return L("waiting.input", "Waiting for you to say what is next")
        case "Claude Code needs your approval for the plan":
            return L("waiting.plan", "The plan is ready for you to look over")
        case "An MCP server needs your input":
            return L("waiting.mcp", "A connected tool needs something from you")
        default: break
        }
        let asks = "Claude needs your permission to use "
        guard sentence.hasPrefix(asks) else { return raw }
        let tool = String(sentence.dropFirst(asks.count))
        // One word is a tool's name. Anything longer is a sentence this does not know.
        guard !tool.isEmpty, !tool.contains(where: \.isWhitespace) else { return raw }
        switch tool {
        case "AskUserQuestion": return L("waiting.question", "It has a question for you")
        case "ExitPlanMode": return L("waiting.plan", "The plan is ready for you to look over")
        default:
            // "mcp__server__tool": the last part is the one with a meaning.
            let name = tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").last ?? tool : tool
            return String(format: L("waiting.tool", "Wants to use %@ and needs your OK"), name)
        }
    }
}

/// Whether a session that asked something has been answered, read from its own log.
///
/// Approving a permission prompt is not a prompt, so no hook fires for it: a command approved and
/// left running for ten minutes had the menu bar asking for a reply the whole time. The log does
/// tell. Watched on Claude Code 2.1.358, 2026-12-29: nothing is written while a prompt is on
/// screen; allowing it writes a `call-started` row at once, and refusing it or pressing Esc writes
/// a `declined-call` row and a `tool_result`. Claude Code before those rows existed writes the
/// `tool_result` when the command ends, which is late and still better than never.
///
/// Only which call each row is about is read. Nothing in the log is kept.
enum SessionLog {
    /// `size` is how long the log was when the question came up.
    static func answered(_ url: URL, since size: Int) -> Bool {
        guard size >= 0, url.pathExtension == "jsonl",
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let start = max(0, size - 1_048_576)
        guard (try? handle.seek(toOffset: UInt64(start))) != nil,
              let before = try? handle.read(upToCount: size - start) ?? Data(),
              let after = try? handle.read(upToCount: 4_194_304), !after.isEmpty else { return false }
        // The calls that had been asked for and not started: one of them is the question. Several
        // calls can be out at once, and one that needed no permission finishing is not an answer.
        var pending = Set<String>()
        for row in rows(before) {
            pending.formUnion(asked(row))
            pending.subtract(settled(row))
        }
        return rows(after).contains { row in
            pending.isEmpty ? ["user", "assistant", "call-started", "declined-call"].contains(row["type"] as? String ?? "")
                            : !pending.isDisjoint(with: settled(row))
        }
    }

    private static func rows(_ data: Data) -> [[String: Any]] {
        // A row cut off at either end does not parse, and is left out.
        data.split(separator: 10).compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }

    private static func content(_ row: [String: Any], _ type: String) -> [[String: Any]] {
        ((row["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == type }
    }

    private static func asked(_ row: [String: Any]) -> [String] {
        content(row, "tool_use").compactMap { $0["id"] as? String }
    }

    private static func settled(_ row: [String: Any]) -> [String] {
        switch row["type"] as? String {
        case "call-started": return [row["toolUseId"] as? String].compactMap { $0 }
        case "declined-call": return [(row["call"] as? [String: Any])?["id"] as? String].compactMap { $0 }
        default: return content(row, "tool_result").compactMap { $0["tool_use_id"] as? String }
        }
    }
}

/// Consume immutable per-event files. Only delete a file after its state is durably saved.
/// Unread files have no count-based eviction, including when the application is not running.
actor HookEventReader {
    static let shared = HookEventReader()
    private let directory: URL
    private let now: () -> Date
    private var latest: [String: AgentEvent] = [:]
    private var loaded = false
    private var legacyModified: Date?
    private var dirty = false
    /// How long each waiting session's log was when it was last looked through.
    private var looked: [String: UInt64] = [:]

    init(directory: URL = HookProvider.directory, now: @escaping () -> Date = Date.init) {
        self.directory = directory; self.now = now
    }

    func events() -> [AgentEvent] {
        let fm = FileManager.default
        let state = directory.appendingPathComponent("event-state.json")
        if !loaded {
            loaded = true
            if let data = try? Data(contentsOf: state),
               let saved = try? JSONDecoder().decode([String: AgentEvent].self, from: data) { latest = saved }
        }
        let before = latest.mapValues(\.key)
        let spool = directory.appendingPathComponent("events")
        let files = ((try? fm.contentsOfDirectory(at: spool, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var consumed: [URL] = []
        for file in files.prefix(256) {
            guard let data = try? Data(contentsOf: file) else { continue }
            // A timestamp in the future is either a corrupt record or a clock that moved; either
            // way, skipping it would re-read the same file every second until the date caught up.
            guard let event = HookProvider.decode(data), event.at <= now().addingTimeInterval(300) else {
                // Retain corrupt bytes for inspection without letting them block the next batch.
                try? fm.moveItem(at: file, to: file.appendingPathExtension("invalid"))
                continue
            }
            guard event.at <= now() else { continue }
            merge(event)
            consumed.append(file)
        }
        // Quarantined bytes are for a person to look at, not an archive to keep forever.
        for stray in ((try? fm.contentsOfDirectory(at: spool, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? []).filter({ $0.pathExtension == "invalid" }) {
            let at = (try? stray.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if now().timeIntervalSince(at ?? now()) > 7 * 86400 { try? fm.removeItem(at: stray) }
        }
        // Read legacy ring files until the user updates their installed hook script.
        let legacy = directory.appendingPathComponent("events.jsonl")
        let modified = (try? legacy.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let modified, modified != legacyModified, let data = try? Data(contentsOf: legacy) {
            for line in data.split(separator: 10) {
                if let event = HookProvider.decode(Data(line)), event.at <= now() { merge(event) }
            }
            legacyModified = modified
        }
        settle()
        latest = latest.filter { now().timeIntervalSince($0.value.at) < 86400 }
        dirty = dirty || !consumed.isEmpty || before != latest.mapValues(\.key)
        if dirty {
            do {
                let data = try JSONEncoder().encode(latest)
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: state, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: state.path)
                for file in consumed { try? fm.removeItem(at: file) }
                dirty = false
            } catch { /* Leave the spool intact for the next read. */ }
        }
        return latest.values.filter { $0.kind != .waiting || now().timeIntervalSince($0.at) < 1800 }
            .sorted { $0.at == $1.at ? $0.key > $1.key : $0.at > $1.at }
    }

    /// Turns a waiting session whose log says it was answered into an answered one.
    private func settle() {
        for (id, event) in latest where event.kind == .waiting && now().timeIntervalSince(event.at) < 1800 {
            guard let path = event.transcript, let size = event.transcriptSize,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let length = (attributes[.size] as? NSNumber)?.uint64Value,
                  length > UInt64(max(0, size)), looked[event.key] != length else { continue }
            looked[event.key] = length
            guard SessionLog.answered(URL(fileURLWithPath: path), since: size) else { continue }
            // Dated by the log and not by the clock: the next question may already be on its way,
            // and an answer dated after it would hide it.
            let written = attributes[.modificationDate] as? Date ?? now()
            latest[id] = AgentEvent(id: id, provider: event.provider, kind: .answered,
                                    text: L("hook.answered", "Answered"),
                                    at: max(event.at.addingTimeInterval(0.001), min(written, now())),
                                    eventID: event.key + ":settled", app: event.app)
        }
        looked = looked.filter { key, _ in latest.values.contains { $0.key == key } }
    }

    private func merge(_ event: AgentEvent) {
        if let previous = latest[event.id], previous.at > event.at
            || (previous.at == event.at && previous.key >= event.key) { return }
        latest[event.id] = event
    }
}

/// Calls back when a directory's entries change — a file added, renamed into it, or removed.
///
/// The hook spool used to be listed once a second, all day, to catch an event that arrives a
/// few times an hour. A kqueue on the directory costs nothing until something lands, and it
/// lands the moment the hook script renames its file into place. Nil where it cannot be set up
/// (the directory does not exist yet, or not on macOS); the caller keeps a slow poll either way.
final class DirectoryWatch {
    #if os(macOS)
    private let source: DispatchSourceFileSystemObject
    #endif
    /// Set once the directory itself was removed or renamed; the watch is dead and the caller
    /// should make a new one.
    private(set) var gone = false

    init?(_ url: URL, queue: DispatchQueue = .main, onChange: @escaping () -> Void) {
        #if os(macOS)
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                               eventMask: [.write, .delete, .rename],
                                                               queue: queue)
        self.source = source
        source.setEventHandler { [weak self] in
            if !source.data.isDisjoint(with: [.delete, .rename]) { self?.gone = true }
            onChange()
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        #else
        return nil
        #endif
    }

    deinit {
        #if os(macOS)
        source.cancel()
        #endif
    }
}
