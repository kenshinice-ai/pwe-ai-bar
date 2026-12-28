import Foundation

/// Claude Code's own session logs — the source that needs no credentials at all.
///
/// Two jobs: the trophy figures (every turn ever, priced at list) and the live context reading.
///
/// **Nothing keeps individual turns.** An earlier version parsed all eleven thousand of them
/// into an array, held it, and wrote every one into the cache file; a warm refresh peaked at
/// 120 MB and a cold one at 256 MB, for a menu-bar app whose baseline is 11 MB. None of that
/// detail is ever displayed — the interface asks for totals per model, per day, and per hour.
/// So each file is reduced to those buckets as it is read, and only the buckets are kept or
/// stored. Merging two files is adding dictionaries together.
///
/// **This must never touch the main thread.** The tree here is 159 MB and its newest file
/// changes every few seconds while you work. A full re-read on the main actor every refresh is
/// what made the menu bar stop responding to clicks.
actor Transcript {

    static let shared = Transcript()

    /// Where the logs are and where the reduced copy is kept. Injectable so a test can run the
    /// whole sweep on a tree of its own.
    private let roots: [Source: URL]
    private let diskCache: URL

    init(claudeRoot: URL = Transcript.root, codexRoot: URL = Transcript.codexRoot,
         diskCache: URL = Transcript.defaultDiskCache) {
        // Spelled as the kernel spells them. A listing returns `/private/var/…` for a root given as
        // `/var/…`, and which tree a log belongs to is decided by comparing the two.
        roots = [.claude: claudeRoot, .codex: codexRoot].mapValues {
            URL(fileURLWithPath: TreeWatcher.realPath($0.path), isDirectory: true)
        }
        self.diskCache = diskCache
    }

    /// Symlinks resolved, because FSEvents reports real paths: a `~/.claude` linked in from a
    /// dotfiles repository would otherwise put the same file in the cache under two names, and
    /// count it twice.
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects").resolvingSymlinksInPath()

    /// Codex writes its own rollout logs, and until 1.4.0 nothing read them for usage: the Codex
    /// provider opens the same files but only ever looks at `rate_limits`, which is the quota bar
    /// and nothing else. So every turn spent in gpt-6-astra, gpt-5.6-sol or gpt-5.6-luna was
    /// invisible — not merely unpriced, absent: no model row, no turns, no tokens.
    static let codexRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/sessions").resolvingSymlinksInPath()

    /// The two logs are different formats, so each needs its own reducer; everything downstream
    /// works on the buckets they both produce.
    enum Source: CaseIterable, Sendable { case claude, codex }

    /// Which tree a path belongs to, if it is a log the listing would also find.
    /// Hidden components are refused for the same reason the listing skips them: a path
    /// one side counts and the other drops would flip in and out of the totals.
    private func source(of path: String) -> Source? {
        guard path.hasSuffix(".jsonl") else { return nil }
        for (source, root) in roots {
            let prefix = root.path + "/"
            guard path.hasPrefix(prefix) else { continue }
            let relative = path.dropFirst(prefix.count)
            if relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return nil }
            return source
        }
        return nil
    }

    /// One file's contribution, already reduced. Keys are absolute — a day number and an hour
    /// number since the epoch in local time — so a cached bucket stays valid as time passes and
    /// merging never needs to re-bucket anything.
    /// One model's contribution to one day.
    struct Counts: Equatable {
        var turns = 0, input = 0, output = 0, cacheWrite = 0, cacheRead = 0
        /// What the tokens here cost at the current price list. Worked out from them, never stored.
        var usd = 0.0
        /// The part of `cacheWrite` written for an hour, which costs more than a five-minute write.
        var cacheWriteHour = 0
        static func += (l: inout Counts, r: Counts) {
            l.turns += r.turns; l.input += r.input; l.output += r.output
            l.cacheWrite += r.cacheWrite; l.cacheRead += r.cacheRead; l.usd += r.usd
            l.cacheWriteHour += r.cacheWriteHour
        }
    }

    struct Digest {
        /// Day number → model → counts. Kept two-dimensional so the trophy page can be asked
        /// for a date range: totals per model and per token kind used to be a single all-time
        /// sum, which meant a range could only ever have moved the headline figures while
        /// "by model" and "Token" silently stayed all-time — more confusing than not offering
        /// a range at all. Bounded by days × models, which is a few thousand rows at worst.
        var perDayModel: [Int: [String: Counts]] = [:]
        /// Hour number → model → counts, for the last two days only: the page draws 24 hours.
        /// Tokens rather than a sum of money, so a price change can be applied to them.
        var perHour: [Int: [String: Counts]] = [:]
        var latest: (at: Date, model: String, contextTokens: Int)?
        /// When the newest turn of any kind landed — a subagent's and Codex's too, which `latest`
        /// leaves out because it is about the context window.
        var lastTurn: Date?

        mutating func add(day: Int, model: String, _ c: Counts) {
            perDayModel[day, default: [:]][model, default: Counts()] += c
        }

        /// One turn, into its day and, if it is recent, its hour. `local` is seconds since the
        /// epoch in local time.
        mutating func add(at: Date, local: Double, model: String, oldestHour: Int, _ c: Counts) {
            add(day: Int(floor(local / 86400)), model: model, c)
            let hour = Int(floor(local / 3600))
            if hour >= oldestHour { perHour[hour, default: [:]][model, default: Counts()] += c }
            if lastTurn == nil || at > lastTurn! { lastTurn = at }
        }

        mutating func merge(_ other: Digest) {
            for (day, models) in other.perDayModel {
                for (m, v) in models { perDayModel[day, default: [:]][m, default: Counts()] += v }
            }
            for (h, models) in other.perHour {
                for (m, v) in models { perHour[h, default: [:]][m, default: Counts()] += v }
            }
            if let o = other.lastTurn, lastTurn == nil || o > lastTurn! { lastTurn = o }
            if let o = other.latest, latest == nil || o.at > latest!.at { latest = o }
        }

        /// Costs everything here at this price list. A cost is linear in its tokens, so pricing the
        /// sums gives what pricing each turn gave. The names are looked up again as well: a dated
        /// id of a model the table did not know yet belongs under the table's name once it does.
        mutating func price(with pricing: Pricing) {
            func priced(_ models: [String: Counts]) -> [String: Counts] {
                var out: [String: Counts] = [:]
                for (model, counts) in models {
                    let name = pricing.canonical(model)
                    var c = counts
                    c.usd = pricing.cost(model: name, input: c.input, output: c.output,
                                         cacheWrite: c.cacheWrite, cacheRead: c.cacheRead,
                                         cacheWriteHour: c.cacheWriteHour)
                    out[name, default: Counts()] += c
                }
                return out
            }
            perDayModel = perDayModel.mapValues(priced)
            perHour = perHour.mapValues(priced)
        }
    }

    /// Hours older than this are dropped. Two days, where the page shows one: a margin for clocks
    /// going back and for a turn logged just before the hour changed.
    private static func oldestHour() -> Int {
        let now = Date()
        let local = now.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: now))
        return Int(floor(local / 3600)) - 48
    }

    private struct FileCache {
        let modified: Date
        let size: Int
        /// Byte offset just past the last complete line parsed. Session logs are appended to
        /// while you work, so the live file changes on every sweep; without this its twenty-odd
        /// megabytes are re-read each time.
        let parsedUpTo: Int
        var digest: Digest
        /// Codex only: root turn id → model.
        ///
        /// The model is named once in a `turn_context` line and the turns that follow carry only
        /// the id, so a tail parse starting past that line has nothing to attribute to. Sessions
        /// here run to hundreds of megabytes with a handful of context lines in them, so carrying
        /// the map is a few entries per file and re-reading to find it is not an option.
        var models: [String: String] = [:]
        /// Claude only: the messages this file was the one to count, as `messageKey` hashes.
        /// Kept so they can be handed back when the file is re-read or goes away.
        var keys: [Int] = []
    }

    private var cache: [String: FileCache] = [:]
    /// Message key → the file that counted it. See `digest` for why a message can turn up more
    /// than once, and in more than one file.
    private var claims: [Int: String] = [:]
    /// The last sweep's merged buckets, reused when nothing has changed since.
    private var total: Digest?
    /// The same buckets split by project: day → project key → counts. Built in the same pass as
    /// `total`, from the same per-file digests, so nothing extra is parsed or cached — a log file
    /// belongs to exactly one project, and its path says which.
    private var totalProjects: [Int: [String: Counts]] = [:]
    /// Project key → the name shown. Resolving a key asks the filesystem, so once per launch.
    private var projectNames: [String: String] = [:]
    private var lastFullScan = Date.distantPast
    private var watcher: TreeWatcher?
    private var loadedFromDisk = false
    private var lastSaved = Date.distantPast
    /// The price list the costs in `cache` were worked out with. When it changes they are worked
    /// out again from the tokens. They used to be thrown away with everything else, and the logs —
    /// 19 GB of them on 2026-12-22 — read from the start for the sake of one new model's price.
    private var pricedWith = ""
    /// Buckets are local days and hours, so a new time zone does mean reading everything again.
    private var zone = ""
    /// Which logs the last sweep counted.
    private var counted: Set<Source> = []

    struct Result: Sendable {
        var trophy: Trophy
        var context: Double?
        /// When the newest turn landed. The refresh loop uses it to tell "you are working" from
        /// "you walked away", which the context reading cannot: that one stays valid for six
        /// hours, so keying the fast cadence off it kept a laptop polling every twenty seconds
        /// for most of an afternoon after the last thing you typed.
        var lastTurnAt: Date?
    }

    // MARK: Sweep

    /// `sources` is what the reader has switched on. A tool that is switched off has its logs
    /// neither watched, listed nor opened, and its turns are left out of the figures. What was
    /// already reduced from them stays in the cache, so switching it back on is not a cold start.
    func refresh(pricing: Pricing, range: TrophyRange = .all,
                 subscription: Subscription? = nil,
                 sources: Set<Source> = Set(Source.allCases)) -> Result {
        // Set the zone before loading: `loadDisk` validates the file against it, and the
        // first call of a fresh process starts with an empty one. Comparing before assigning
        // meant that branch always won and the disk cache was never read at all — a cache that
        // was written every launch and loaded on none of them.
        let zoneNow = TimeZone.current.identifier
        if !zone.isEmpty, zoneNow != zone {
            cache.removeAll(); claims.removeAll(); total = nil
            loadedFromDisk = true
        }
        zone = zoneNow
        loadDisk()

        let stamp = Self.stamp(pricing)
        if stamp != pricedWith {
            for key in cache.keys { cache[key]?.digest.price(with: pricing) }
            pricedWith = stamp
            total = nil
        }

        if counted != sources {
            counted = sources
            watcher = nil; total = nil
        }
        if watcher == nil {
            watcher = TreeWatcher(paths: sources.compactMap { roots[$0]?.path })
        }
        let change = watcher?.drain() ?? .unknown
        // A full listing now and then whatever the watcher says: it is the one thing that
        // notices a tree created after launch, and it bounds the cost of anything missed.
        let due = Date().timeIntervalSince(lastFullScan) > 900
        var changed = false

        switch change {
        case .quiet where total != nil && !due:
            break
        case .files(let paths) where total != nil && !due:
            for path in paths {
                guard let source = source(of: path), sources.contains(source) else { continue }
                if update(URL(fileURLWithPath: path), source: source, pricing: pricing) { changed = true }
            }
        default:
            let fm = FileManager.default
            var seen = Set<String>()
            for source in sources {
                guard let root = roots[source],
                      let e = fm.enumerator(at: root,
                                            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                                            options: [.skipsHiddenFiles]) else { continue }
                for case let url as URL in e where url.pathExtension == "jsonl" {
                    autoreleasepool {
                        seen.insert(url.path)
                        if update(url, source: source, pricing: pricing) { changed = true }
                    }
                }
            }
            for key in cache.keys where !seen.contains(key) {
                // Not listed because it was not looked for, which is not the same as gone.
                if let source = source(of: key), !sources.contains(source) { continue }
                forget(key)
                changed = true
            }
            lastFullScan = Date()
        }

        if changed || total == nil {
            var merged = Digest()
            var projects: [Int: [String: Counts]] = [:]
            for (path, entry) in cache {
                guard let source = source(of: path), sources.contains(source) else { continue }
                merged.merge(entry.digest)
                let project = Self.projectKey(path, claudeRoot: roots[.claude]?.path ?? "")
                for (day, models) in entry.digest.perDayModel {
                    for (_, counts) in models { projects[day, default: [:]][project, default: Counts()] += counts }
                }
            }
            total = merged
            totalProjects = projects
        }
        if changed { saveDiskThrottled() }

        var result = Self.assemble(total ?? Digest(), pricing: pricing, range: range,
                                   subscription: subscription, projects: totalProjects,
                                   planIsCodex: !sources.contains(.claude),
                                   claudeSettings: try? Data(contentsOf: HookProvider.settingsURL))
        result.trophy.byProject = result.trophy.byProject.map { row in
            (name(ofProject: row.name), row.turns, row.usd)
        }
        return result
    }

    private func name(ofProject key: String) -> String {
        if let known = projectNames[key] { return known }
        let name = Self.projectName(key)
        projectNames[key] = name
        return name
    }

    // MARK: Projects

    /// The project a log file belongs to. A Claude Code log sits in a folder named after the
    /// working directory; a worktree's folder is that name plus `--claude-worktrees-<branch>`, and
    /// is folded into its project, or one project would fill the list with its own branches.
    static func projectKey(_ path: String, claudeRoot: String = Transcript.root.path) -> String {
        let prefix = claudeRoot + "/"
        guard path.hasPrefix(prefix) else { return codexProject }
        let folder = String(path.dropFirst(prefix.count).split(separator: "/").first ?? "")
        if let cut = folder.range(of: "--claude-worktrees-") { return String(folder[..<cut.lowerBound]) }
        return folder
    }

    /// Codex keeps its logs by date, not by folder, so its turns are one row of their own.
    static let codexProject = "codex"

    /// What a project key is called on screen: the last component of the directory it stands for.
    ///
    /// Claude Code names a project's folder by replacing every character of the working directory
    /// that is not an ASCII letter or digit with "-", and that cannot be undone by editing the
    /// string — "PARADISE PRODUCTION" and "PARADISE/PRODUCTION" come out the same. So the filesystem
    /// is asked: walk down from the root, following the entries whose own spelling, mangled the
    /// same way, the key continues. A directory that no longer exists falls back to the key with
    /// the home folder and the iCloud prefix taken off.
    static func projectName(_ key: String, root: String = "/",
                            home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        if key == codexProject { return "Codex" }
        // A session started in the home folder would otherwise be labelled with the user's name.
        if key == mangle(home) { return L("trophy.homeFolder", "Home folder") }
        if let path = resolve(key, from: root) { return (path as NSString).lastPathComponent }
        var rest = key
        for prefix in [mangle(home) + "-", "Library-Mobile-Documents-com-apple-CloudDocs-", "Documents-"]
        where rest.hasPrefix(prefix) && rest.count > prefix.count {
            rest = String(rest.dropFirst(prefix.count))
        }
        let name = rest.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        // A folder named in Chinese mangles to dashes and nothing else, which leaves nothing to show.
        return name.isEmpty ? L("trophy.unnamedFolder", "Folder with a non-Latin name") : name
    }

    static func mangle(_ path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    private static func resolve(_ key: String, from root: String) -> String? {
        let fm = FileManager.default
        func walk(_ dir: String, depth: Int) -> String? {
            if mangle(dir) == key { return dir }
            guard depth < 16, let children = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
            for child in children.sorted() {
                let path = dir == "/" ? "/" + child : dir + "/" + child
                let spelled = mangle(path)
                guard key == spelled || key.hasPrefix(spelled + "-") else { continue }
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                if let found = walk(path, depth: depth + 1) { return found }
            }
            return nil
        }
        return walk(root, depth: 0)
    }

    /// Brings one file's cached buckets up to date. Returns whether anything changed.
    private func update(_ url: URL, source: Source, pricing: Pricing) -> Bool {
        let key = url.path
        guard let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey,
                                                         .isRegularFileKey]),
              rv.isRegularFile == true else {
            // Gone, or never a file. Only news if we were holding something for it.
            guard cache[key] != nil else { return false }
            forget(key)
            return true
        }
        let modified = rv.contentModificationDate ?? .distantPast
        let size = rv.fileSize ?? 0

        if let hit = cache[key], hit.modified == modified, hit.size == size { return false }

        /// One file, from an offset, with whatever the last pass learned about it.
        func read(from offset: Int, carrying models: [String: String])
            -> (Digest, Int, [String: String], [Int]) {
            switch source {
            case .claude:
                let (d, end, keys) = Self.digest(url, from: offset, pricing: pricing,
                                                 counted: { claims[$0] != nil })
                return (d, end, [:], keys)
            case .codex:
                var known = models
                let (d, end) = Self.codexDigest(url, from: offset, pricing: pricing, models: &known)
                return (d, end, known, [])
            }
        }

        // Appended to, and the part already read has not moved: parse only the tail.
        // A rewrite or truncation falls through to a full re-read, because the offset
        // we hold no longer means anything.
        if let hit = cache[key], size >= hit.parsedUpTo, hit.parsedUpTo > 0 {
            var digest = hit.digest
            let (fresh, end, models, keys) = read(from: hit.parsedUpTo, carrying: hit.models)
            digest.merge(fresh)
            for k in keys { claims[k] = key }
            cache[key] = FileCache(modified: modified, size: size, parsedUpTo: end,
                                   digest: digest, models: models, keys: hit.keys + keys)
            return true
        }

        forget(key)
        let (digest, end, models, keys) = read(from: 0, carrying: [:])
        for k in keys { claims[k] = key }
        cache[key] = FileCache(modified: modified, size: size, parsedUpTo: end,
                               digest: digest, models: models, keys: keys)
        return true
    }

    /// Drops a file and hands back the messages it had counted.
    private func forget(_ key: String) {
        for k in cache[key]?.keys ?? [] where claims[k] == key { claims.removeValue(forKey: k) }
        cache.removeValue(forKey: key)
    }

    // MARK: Parsing

    /// Reduces one file (or the tail of one) straight into buckets. Returns the offset just past
    /// the last complete line, and the keys of the messages this pass counted.
    ///
    /// **One message, many lines.** Claude Code writes an assistant reply as one line per content
    /// block — thinking, text, each tool call — and every one of them repeats the message's id and
    /// its `usage`. Counting lines counted a three-block reply three times: its turns, its tokens
    /// and, through them, the trophy's headline figure. A resumed or forked session also carries
    /// earlier messages into a new file. So a message is identified by `message.id` plus the
    /// line's `requestId` (the pair ccusage uses for the same reason), counted once, and
    /// `counted` says which keys some file has already been credited with.
    ///
    /// Within a pass the lines of one message are folded into the largest figure each field
    /// reached rather than the first: a line written while the reply was still streaming can
    /// carry a partial `output_tokens`. A message split across two passes keeps the first pass's
    /// figures — the rarer error, and never an overcount.
    static func digest(_ url: URL, from offset: Int, pricing: Pricing,
                       counted: (Int) -> Bool = { _ in false }) -> (Digest, Int, [Int]) {
        struct Turn {
            var at: Date, model: String, sidechain: Bool
            var input: Int, output: Int, cacheWrite: Int, cacheRead: Int, cacheWriteHour: Int
            mutating func fold(_ o: Turn) {
                input = max(input, o.input); output = max(output, o.output)
                cacheWrite = max(cacheWrite, o.cacheWrite); cacheRead = max(cacheRead, o.cacheRead)
                cacheWriteHour = max(cacheWriteHour, o.cacheWriteHour)
                if o.at > at { at = o.at }
            }
        }
        var keyed: [Int: Turn] = [:]
        var order: [Int] = []
        var anonymous: [Turn] = []

        let end = LineScanner.scan(url, marker: "\"usage\"", from: offset) { line in
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  o["type"] as? String == "assistant",
                  let msg = o["message"] as? [String: Any],
                  let model = msg["model"] as? String, model != "<synthetic>",
                  let u = msg["usage"] as? [String: Any],
                  let ts = o["timestamp"] as? String,
                  let at = ISO8601DateFormatter.parse(ts)
            else { return }

            let written = u["cache_creation_input_tokens"] as? Int ?? 0
            // How long each write was kept for. A log without the split counts as five minutes.
            let split = u["cache_creation"] as? [String: Any]
            let turn = Turn(at: at, model: model, sidechain: o["isSidechain"] as? Bool ?? false,
                            input: u["input_tokens"] as? Int ?? 0,
                            output: u["output_tokens"] as? Int ?? 0,
                            cacheWrite: written,
                            cacheRead: u["cache_read_input_tokens"] as? Int ?? 0,
                            cacheWriteHour: min(split?["ephemeral_1h_input_tokens"] as? Int ?? 0, written))
            // A line with no message id cannot be matched to anything, so it is counted as the
            // turn it says it is — the behaviour every line had before.
            guard let id = msg["id"] as? String, !id.isEmpty else { anonymous.append(turn); return }
            let key = messageKey(id: id, request: o["requestId"] as? String)
            if keyed[key] != nil { keyed[key]!.fold(turn); return }
            guard !counted(key) else { return }
            keyed[key] = turn
            order.append(key)
        }

        var d = Digest()
        let zone = TimeZone.current
        let oldestHour = Self.oldestHour()
        for turn in anonymous + order.compactMap({ keyed[$0] }) {
            let model = pricing.canonical(turn.model)
            let cost = pricing.cost(model: model, input: turn.input, output: turn.output,
                                    cacheWrite: turn.cacheWrite, cacheRead: turn.cacheRead,
                                    cacheWriteHour: turn.cacheWriteHour)
            // Integer arithmetic, not Calendar and DateFormatter: calling either once per turn
            // cost most of a five-second sweep, and neither does anything here that an offset
            // and a division cannot. The offset is the one in force *on that date*, not today's,
            // so a summer turn stays on its own day after the clocks go back.
            let local = turn.at.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: turn.at))
            d.add(at: turn.at, local: local, model: model, oldestHour: oldestHour,
                  Counts(turns: 1, input: turn.input, output: turn.output,
                         cacheWrite: turn.cacheWrite, cacheRead: turn.cacheRead, usd: cost,
                         cacheWriteHour: turn.cacheWriteHour))

            // A subagent's turn is not the conversation in front of you: its context is its own,
            // and letting it win "newest turn" measured the wrong window.
            if !turn.sidechain, d.latest == nil || turn.at > d.latest!.at {
                d.latest = (turn.at, model, turn.input + turn.cacheWrite + turn.cacheRead)
            }
        }
        return (d, end, order)
    }

    /// A stable 52-bit FNV-1a of the message's identity. Stable because it is stored in the disk
    /// cache (`hashValue` is re-seeded every launch); 52 bits because the cache is JSON, whose
    /// numbers are doubles, and a collision among a few hundred thousand messages is still a
    /// one-in-many-billions event.
    static func messageKey(id: String, request: String?) -> Int {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in id.utf8 { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01b3 }
        h ^= 0x7c; h = h &* 0x0000_0100_0000_01b3
        for b in (request ?? "").utf8 { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01b3 }
        return Int(h & 0x000f_ffff_ffff_ffff)
    }

    /// Reduces one Codex rollout into the same buckets.
    ///
    /// Two line kinds matter and they are written apart from each other: `turn_context` names the
    /// model and a `root_turn_id`, and every `token_usage_record` that follows carries that id and
    /// the tokens. `models` is the correlation, carried in and out so a tail parse can still
    /// attribute turns whose context line is behind the offset.
    ///
    /// The marker pre-filters on the two leading characters the type shares — `token_count` and
    /// `text_result` come through it too and are dropped here. It is worth being narrow: this tree
    /// is 5.5 GB on the machine this was written on, with single sessions near a gigabyte.
    ///
    /// **`latest` is deliberately not set.** It feeds the context reading, and the size of a
    /// context window is a Claude question — letting a Codex turn win the "newest turn" race
    /// would measure a gpt model against Claude's window and print a percentage of nothing.
    ///
    /// Older sessions carry no `token_usage_record` at all; they contribute nothing rather than
    /// guessing, which is why the totals begin partway through the history.
    static func codexDigest(_ url: URL, from offset: Int, pricing: Pricing,
                                    models: inout [String: String]) -> (Digest, Int) {
        var d = Digest()
        let zone = TimeZone.current
        let oldestHour = Self.oldestHour()
        var known = models

        let end = LineScanner.scan(url, marker: "\"type\":\"t", from: offset) { line in
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let kind = o["type"] as? String,
                  let payload = o["payload"] as? [String: Any] else { return }

            if kind == "turn_context" {
                if let model = payload["model"] as? String,
                   let id = payload["root_turn_id"] as? String {
                    known[id] = model
                }
                return
            }
            guard kind == "token_usage_record",
                  let id = payload["root_turn_id"] as? String,
                  let named = known[id],
                  let usage = (payload["turn_token_usage"] ?? payload["usage"]) as? [String: Any],
                  let ts = o["timestamp"] as? String,
                  let at = ISO8601DateFormatter.parse(ts)
            else { return }

            // `input_tokens` here is the whole prompt, cached part included — unlike Claude's,
            // where the cached read is reported beside the input rather than inside it. Counting
            // both would bill the cache twice.
            let cachedIn = usage["cached_input_tokens"] as? Int ?? 0
            let input = max((usage["input_tokens"] as? Int ?? 0) - cachedIn, 0)
            let cacheWrite = usage["cache_write_input_tokens"] as? Int ?? 0
            let output = usage["output_tokens"] as? Int ?? 0

            let model = pricing.canonical(named)
            let cost = pricing.cost(model: model, input: input, output: output,
                                    cacheWrite: cacheWrite, cacheRead: cachedIn)
            let local = at.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: at))
            d.add(at: at, local: local, model: model, oldestHour: oldestHour,
                  Counts(turns: 1, input: input, output: output,
                         cacheWrite: cacheWrite, cacheRead: cachedIn, usd: cost))
        }
        models = known
        return (d, end)
    }

    /// `planIsCodex` is for a reader who tracks Codex and not Claude: a price typed in settings
    /// is then what they pay for Codex, and its turns are the ones to hold against it.
    static func assemble(_ d: Digest, pricing: Pricing, range: TrophyRange,
                         subscription: Subscription?,
                         projects: [Int: [String: Counts]] = [:],
                         planIsCodex: Bool = false,
                         claudeSettings: Data? = nil) -> Result {
        var t = Trophy()
        let zone = Double(TimeZone.current.secondsFromGMT())
        let today = Int(floor((Date().timeIntervalSince1970 + zone) / 86400))
        // The range is counted in calendar days back from today, not in active days: "last 7
        // days" has to mean the same span whether you worked all seven of them or two.
        let days: [Int]
        if let back = range.days {
            let cutoff = today - back
            days = d.perDayModel.keys.filter { $0 > cutoff }
        } else {
            days = Array(d.perDayModel.keys)
        }

        var perModel: [String: Counts] = [:]
        var perDay: [Int: Double] = [:]
        for day in days {
            for (model, v) in d.perDayModel[day] ?? [:] {
                perModel[model, default: Counts()] += v
                perDay[day, default: 0] += v.usd
            }
        }

        var byModel: [(String, Int, Double)] = []
        for (model, v) in perModel {
            t.turns += v.turns
            t.tokens.input += v.input; t.tokens.output += v.output
            t.tokens.cacheWrite += v.cacheWrite; t.tokens.cacheRead += v.cacheRead
            t.equivalentUSD += v.usd
            byModel.append((model, v.turns, v.usd))
        }
        t.byModel = byModel.sorted { $0.2 > $1.2 }.map { ($0.0, $0.1, $0.2) }
        // Active days within the range, which is what the amortised subscription is charged
        // against — a range with two working days in it did not cost you seven days of plan.
        t.days = perDay.count
        t.range = range

        // Same days, same counts, split by where they were spent — so the rows add up to the
        // headline. Keys come back raw; the actor names them, since naming asks the filesystem.
        var perProject: [String: Counts] = [:]
        for day in days {
            for (project, v) in projects[day] ?? [:] { perProject[project, default: Counts()] += v }
        }
        t.byProject = perProject.map { ($0.key, $0.value.turns, $0.value.usd) }
            .sorted { $0.usd != $1.usd ? $0.usd > $1.usd : $0.name < $1.name }
        // The span just before, as long as this one: "last 7 days" against the 7 before them.
        if let back = range.days {
            let end = today - back, start = end - back
            t.previousUSD = d.perDayModel.filter { $0.key > start && $0.key <= end }
                .values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.usd } }
        }

        // A day number is already a local calendar date counted from 1970-01-01, so it is
        // labelled in UTC: no offset to apply, and none to get wrong across a DST change.
        t.byDay = perDay.keys.sorted().map { day in
            (Self.dayLabel.string(from: Date(timeIntervalSince1970: Double(day) * 86400)),
             perDay[day] ?? 0)
        }
        // Empty hours keep their slot: a gap is information, and closing it up would make a
        // quiet night look busy.
        let thisHour = Int(floor((Date().timeIntervalSince1970 + zone) / 3600))
        t.byHour = (0..<24).reversed().map { back in
            let h = thisHour - back
            return (Date(timeIntervalSince1970: Double(h) * 3600 - zone),
                    (d.perHour[h] ?? [:]).values.reduce(0) { $0 + $1.usd })
        }
        // What the plan paid for: everything, less the Codex row.
        for day in days {
            let turns = (d.perDayModel[day] ?? [:]).values.reduce(0) { $0 + $1.turns }
            let codex = planIsCodex ? nil : projects[day]?[codexProject]
            guard turns > codex?.turns ?? 0 else { continue }
            t.planDays += 1
            t.planUSD += max(0, (perDay[day] ?? 0) - (codex?.usd ?? 0))
        }
        if let subscription {
            t.subscriptionUSD = subscription.monthlyUSD * Double(max(t.planDays, 1)) / 30.0
            t.subscriptionMonthly = subscription
        }

        var ctx: Double?
        if let l = d.latest, Date().timeIntervalSince(l.at) < 6 * 3600,
           let window = contextWindow(l.model, tokens: l.contextTokens, pricing: pricing, settings: claudeSettings) {
            ctx = min(100, Double(l.contextTokens) / Double(window) * 100)
        }
        return Result(trophy: t, context: ctx, lastTurnAt: d.lastTurn)
    }

    private static let dayLabel: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// How full a conversation can get before Claude Code compacts it: the figure its own status line
    /// divides by. Nil for a model the table does not know, which shows no percentage at all.
    ///
    /// A model that runs at a million compacts near 400,000 unless the reader set another size, in
    /// `settings.json` or with `/autocompact`, which writes it there. Opus 4.6 and Sonnet 4.6 run at
    /// 200,000 unless picked with `[1m]`, and the log leaves that suffix out. So a conversation that is
    /// already past a size is measured against the next one up: it plainly did not stop there.
    static func contextWindow(_ model: String, tokens: Int, pricing: Pricing, settings: Data? = nil) -> Int? {
        if let s = ProcessInfo.processInfo.environment["CLAUDE_CONTEXT_WINDOW"], let v = Int(s), v > 0 { return v }
        let name = pricing.canonical(model)
        guard let limit = pricing.models[name]?.context else { return nil }
        let set = settings.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let env = set["env"] as? [String: Any] ?? [:]
        func size(_ value: Any?) -> Int? {
            guard var text = (value as? String ?? (value as? NSNumber)?.stringValue)?.lowercased() else { return nil }
            let unit = text.hasSuffix("m") ? 1_000_000 : text.hasSuffix("k") ? 1000 : 1
            if unit > 1 { text.removeLast() }
            guard let n = Double(text), n > 0, n < 10_000_000 else { return nil }
            // Claude Code's own floor for this setting.
            return max(100_000, Int(n * Double(unit)))
        }
        let own = (set["modelSettings"] as? [String: Any])?[name] as? [String: Any]
        let chosen = size(env["CLAUDE_CODE_AUTO_COMPACT_WINDOW"])
            ?? size(own?["autoCompactWindow"]) ?? size(set["autoCompactWindow"])
        let held = ["1", "true"].contains(String(describing: env["CLAUDE_CODE_DISABLE_1M_CONTEXT"] ?? ""))
        let runsAt = held ? min(limit, 200_000) : limit
        return [min(chosen ?? 400_000, runsAt), runsAt, 1_000_000].first { tokens <= $0 } ?? 1_000_000
    }

    // MARK: Disk cache

    /// 6: tokens only, with the one-hour cache writes apart; costs are worked out on load. A v5
    /// file cannot say which writes those were, so it is thrown away rather than migrated.
    private static let cacheVersion = 6

    static var defaultDiskCache: URL {
        // `.first` rather than `[0]`: the array is never empty in practice, but a cache path is
        // not worth a trap if it ever is.
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("PWE AI Bar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("transcript-cache.json")
    }

    /// Everything in a price list that a cost depends on.
    private static func stamp(_ p: Pricing) -> String {
        p.models.keys.sorted().map { k in
            let r = p.models[k]!
            return "\(k):\(r.input)/\(r.output)/\(r.cacheWriteMultiple)/\(r.cacheWriteHourMultiple)/\(r.cacheReadMultiple)"
        }.joined(separator: "|")
    }

    /// The order the counts are stored in. `usd` is not one of them.
    private static func row(_ c: Counts) -> [Int] {
        [c.turns, c.input, c.output, c.cacheWrite, c.cacheRead, c.cacheWriteHour]
    }

    private static func rows(_ buckets: [Int: [String: Counts]]) -> [String: [String: [Int]]] {
        Dictionary(uniqueKeysWithValues: buckets.map { (String($0.key), $0.value.mapValues(row)) })
    }

    private static func buckets(_ stored: Any?) -> [Int: [String: Counts]] {
        var out: [Int: [String: Counts]] = [:]
        for (key, models) in stored as? [String: [String: [Int]]] ?? [:] {
            guard let bucket = Int(key) else { continue }
            for (model, v) in models where v.count == 6 {
                out[bucket, default: [:]][model] = Counts(turns: v[0], input: v[1], output: v[2],
                                                          cacheWrite: v[3], cacheRead: v[4],
                                                          cacheWriteHour: v[5])
            }
        }
        return out
    }

    private func loadDisk() {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        guard let data = try? Data(contentsOf: diskCache),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["version"] as? Int == Self.cacheVersion,
              root["zone"] as? String == zone,
              let files = root["files"] as? [String: [String: Any]] else { return }

        for (path, entry) in files {
            guard let modified = entry["m"] as? Double,
                  let size = entry["s"] as? Int else { continue }
            var d = Digest()
            d.perDayModel = Self.buckets(entry["days"])
            d.perHour = Self.buckets(entry["hours"])
            d.lastTurn = (entry["t"] as? Double).map(Date.init(timeIntervalSince1970:))
            if let l = entry["latest"] as? [String: Any],
               let at = l["at"] as? Double, let model = l["model"] as? String,
               let ctx = l["ctx"] as? Int {
                d.latest = (Date(timeIntervalSince1970: at), model, ctx)
            }
            let keys = (entry["k"] as? [NSNumber] ?? []).map(\.intValue)
            for k in keys { claims[k] = path }
            cache[path] = FileCache(modified: Date(timeIntervalSince1970: modified),
                                    size: size, parsedUpTo: entry["p"] as? Int ?? 0, digest: d,
                                    models: entry["models"] as? [String: String] ?? [:], keys: keys)
        }
    }

    /// Throttled hard. The live session file changes on every sweep, so an unconditional save
    /// rewrites the cache every twenty seconds for something whose only job is to make the
    /// *next launch* fast. Five minutes is far more often than launches happen.
    private func saveDiskThrottled(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastSaved) > 300 else { return }
        lastSaved = Date()
        var files: [String: Any] = [:]
        let oldestHour = Self.oldestHour()
        for (path, entry) in cache {
            var e: [String: Any] = ["m": entry.modified.timeIntervalSince1970,
                                    "s": entry.size, "p": entry.parsedUpTo]
            if !entry.models.isEmpty { e["models"] = entry.models }
            if !entry.keys.isEmpty { e["k"] = entry.keys }
            e["days"] = Self.rows(entry.digest.perDayModel)
            let hours = entry.digest.perHour.filter { $0.key >= oldestHour }
            if !hours.isEmpty { e["hours"] = Self.rows(hours) }
            if let t = entry.digest.lastTurn { e["t"] = t.timeIntervalSince1970 }
            if let l = entry.digest.latest {
                e["latest"] = ["at": l.at.timeIntervalSince1970, "model": l.model, "ctx": l.contextTokens]
            }
            files[path] = e
        }
        let root: [String: Any] = ["version": Self.cacheVersion, "zone": zone, "files": files]
        guard let data = try? JSONSerialization.data(withJSONObject: root) else { return }
        try? data.write(to: diskCache, options: .atomic)
    }

    /// Write the cache out now, throttle or no throttle. Called on quit.
    func flush() { saveDiskThrottled(force: true) }

    // MARK: Rate limit fallback

    /// The most recent 429 — the only place a real reset time is recorded locally, and the
    /// offline fallback when the usage endpoint is unreachable. Cached: these files run to nine
    /// megabytes each, and the answer changes a few times a week.
    private static var rateLimitCache: (at: Date, value: (resetsAt: Date, kind: String)?)?

    static func lastRateLimit() -> (resetsAt: Date, kind: String)? {
        if let c = rateLimitCache, Date().timeIntervalSince(c.at) < 300 { return c.value }

        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return nil }
        var recent: [(URL, Date)] = []
        for case let url as URL in e where url.pathExtension == "jsonl" {
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            recent.append((url, d))
        }

        var best: (Date, String)?
        // Only the tail of each file. A rate limit you hit days ago is not the one you are
        // waiting out, and reading these logs end to end for it cost 88 MB.
        for (url, _) in recent.sorted(by: { $0.1 > $1.1 }).prefix(6) {
            LineScanner.scanTail(url, marker: "quotaLimits", tailBytes: 4 << 20) { line in
                guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let q = o["quotaLimits"] as? [String: Any],
                      let secs = q["resetsAt"] as? Double else { return }
                let at = Date(timeIntervalSince1970: secs)
                if best == nil || at > best!.0 {
                    best = (at, q["rateLimitType"] as? String ?? "five_hour")
                }
            }
        }
        rateLimitCache = (Date(), best)
        return best
    }
}

extension ISO8601DateFormatter {
    /// Created once. This runs for every logged turn on a cold scan, and building two formatters
    /// per call — what it used to do — cost more than the parse. ISO8601DateFormatter is
    /// documented as thread-safe, so sharing them across the actors that call this is fine.
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let whole: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String) -> Date? {
        fractional.date(from: s) ?? whole.date(from: s)
    }
}
