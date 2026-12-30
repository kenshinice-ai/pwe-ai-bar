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
                          text: raw.isEmpty ? text + (project.isEmpty ? "" : " · \(project)") : raw,
                          at: Date(timeIntervalSince1970: secs), eventID: eventID,
                          running: kind == .finished ? o["running"] as? [String] : nil,
                          transcript: kind == .waiting ? o["transcript"] as? String : nil,
                          transcriptSize: kind == .waiting ? (o["transcript_size"] as? NSNumber)?.intValue : nil)
    }
}

/// Whether a session that asked something has been answered, read from its own logs.
///
/// Approving a permission prompt is not a prompt, so no hook fires for it: a command approved and
/// left running for ten minutes had the menu bar asking for a reply the whole time. The log does
/// tell. Watched on Claude Code 2.1.358, 2026-12-29: nothing is written while a prompt is on
/// screen; allowing it writes a `call-started` row at once, and refusing it or pressing Esc writes
/// a `declined-call` row and a `tool_result`. Many calls never get a `call-started` row (Read,
/// WebFetch, some Bash, everything inside a subagent), and then the `tool_result` is all there is.
///
/// Nothing says which call is the question: not the notification, not the log. So every call that
/// could be it has to be settled before the wait ends. That is late when another one runs long,
/// and it never takes a question that is still on screen for an answered one.
///
/// Only which call each row is about is read. Nothing in the logs is kept.
enum SessionLog {
    /// `size` is how long the log was when the question came up, and `date` is when that was.
    static func answered(_ url: URL, since size: Int, at date: Date = .distantFuture) -> Bool {
        guard size >= 0, url.pathExtension == "jsonl",
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let start = max(0, size - 1_048_576)
        guard (try? handle.seek(toOffset: UInt64(start))) != nil,
              let before = try? handle.read(upToCount: size - start) ?? Data(),
              let after = try? handle.read(upToCount: 4_194_304) ?? Data() else { return false }
        var waiting: [String: String] = [:]
        var running: [String: String] = [:]
        for row in rows(before) {
            for (id, name) in asked(row) { waiting[id] = name }
            for id in settled(row) { if let name = waiting.removeValue(forKey: id) { running[id] = name } }
            for id in ended(row) { running[id] = nil }
        }
        // A form an MCP server puts up comes from inside a call that has already started.
        let forms = running.filter { $0.value.hasPrefix("mcp__") }
        let later = rows(after)
        let settledLater = Set(later.flatMap(settled)), endedLater = Set(later.flatMap(ended))
        let agents = subagents(of: url, at: date)
        // A subagent is not a question itself. What it asks for is in a log of its own.
        var calls = Set(waiting.keys)
        let own = calls.filter { !["Agent", "Task"].contains(waiting[$0]) }
        if !agents.isEmpty, !own.isEmpty || !forms.isEmpty || agents.contains(where: { !$0.asked.isEmpty }) { calls = own }
        guard !calls.isEmpty || !forms.isEmpty || agents.contains(where: { !$0.asked.isEmpty }) else { return false }
        return calls.isSubset(of: settledLater) && endedLater.isSuperset(of: forms.keys)
            && agents.allSatisfy { $0.open.isEmpty }
    }

    /// Whether one of these subagents still has the call open that it had when the question came up.
    static func asking(_ ids: [String], of url: URL, at date: Date) -> Bool {
        subagents(of: url, at: date).contains { ids.contains($0.id) && !$0.open.isEmpty }
    }

    /// The logs of the session's subagents that were written to in the hour before the question. One
    /// that was stopped with a call open keeps it open for good, and is not what is being asked now.
    static func subagentLogs(of url: URL, at date: Date) -> [(url: URL, size: Int)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let folder = url.deletingPathExtension().appendingPathComponent("subagents")
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
        return files.compactMap { $0 as? URL }.compactMap { file in
            guard file.pathExtension == "jsonl", file.lastPathComponent.hasPrefix("agent-"),
                  let values = try? file.resourceValues(forKeys: Set(keys)),
                  let written = values.contentModificationDate, written > date.addingTimeInterval(-3600) else { return nil }
            return (file, values.fileSize ?? 0)
        }
    }

    /// Per subagent: the calls that were out when the question came up, and those still out now.
    private static func subagents(of url: URL, at date: Date) -> [(id: String, asked: Set<String>, open: Set<String>)] {
        // Every row is stamped in this one format, so the text sorts the way the times do.
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let moment = format.string(from: date)
        return subagentLogs(of: url, at: date).compactMap { log in
            guard let handle = try? FileHandle(forReadingFrom: log.url) else { return nil }
            defer { try? handle.close() }
            guard (try? handle.seek(toOffset: UInt64(max(0, log.size - 4_194_304)))) != nil,
                  let data = try? handle.readToEnd() else { return nil }
            var out = Set<String>(), later = Set<String>()
            for row in rows(data) {
                if (row["timestamp"] as? String ?? "") <= moment {
                    out.formUnion(asked(row).keys)
                    out.subtract(settled(row))
                } else {
                    later.formUnion(settled(row))
                }
            }
            return (String(log.url.deletingPathExtension().lastPathComponent.dropFirst("agent-".count)), out, out.subtracting(later))
        }
    }

    private static func rows(_ data: Data) -> [[String: Any]] {
        // A row cut off at either end does not parse, and is left out.
        data.split(separator: 10).compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }

    private static func content(_ row: [String: Any], _ type: String) -> [[String: Any]] {
        ((row["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == type }
    }

    /// The calls a row asks for, and the tool each one is for.
    private static func asked(_ row: [String: Any]) -> [String: String] {
        content(row, "tool_use").reduce(into: [:]) { calls, call in
            if let id = call["id"] as? String { calls[id] = call["name"] as? String ?? "" }
        }
    }

    private static func settled(_ row: [String: Any]) -> [String] {
        switch row["type"] as? String {
        case "call-started": return [row["toolUseId"] as? String].compactMap { $0 }
        case "declined-call": return [(row["call"] as? [String: Any])?["id"] as? String].compactMap { $0 }
        default: return ended(row)
        }
    }

    private static func ended(_ row: [String: Any]) -> [String] {
        content(row, "tool_result").compactMap { $0["tool_use_id"] as? String }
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
    /// How long each waiting session's logs were, together, when they were last looked through.
    private var looked: [String: Int] = [:]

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
        var arrived: [AgentEvent] = []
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
            arrived.append(event)
            consumed.append(file)
        }
        // The files are named at random. What an event means can depend on the one before it.
        arrived.sorted { $0.at < $1.at }.forEach(merge)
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
                  let main = (attributes[.size] as? NSNumber)?.intValue else { continue }
            let log = URL(fileURLWithPath: path)
            let length = SessionLog.subagentLogs(of: log, at: event.at).reduce(main) { $0 + $1.size }
            guard looked[event.key] != length else { continue }
            looked[event.key] = length
            guard SessionLog.answered(log, since: size, at: event.at) else { continue }
            // Dated by the log and not by the clock: the next question may already be on its way,
            // and an answer dated after it would hide it.
            let written = attributes[.modificationDate] as? Date ?? now()
            latest[id] = AgentEvent(id: id, provider: event.provider, kind: .answered,
                                    text: L("hook.answered", "Answered"),
                                    at: max(event.at.addingTimeInterval(0.001), min(written, now())),
                                    eventID: event.key + ":settled")
        }
        looked = looked.filter { key, _ in latest.values.contains { $0.key == key } }
    }

    private func merge(_ event: AgentEvent) {
        if let previous = latest[event.id], previous.at > event.at
            || (previous.at == event.at && previous.key >= event.key) { return }
        // The session's own turn can end while a subagent in the background is asking for something.
        if event.kind == .finished, let agents = event.running, !agents.isEmpty,
           let question = latest[event.id], question.kind == .waiting, now().timeIntervalSince(question.at) < 1800,
           let log = question.transcript,
           SessionLog.asking(agents, of: URL(fileURLWithPath: log), at: question.at) { return }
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
