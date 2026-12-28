import AppKit
import Foundation

/// Persist reception and delivery separately: a failed notification stays in the outbox.
@MainActor
final class RuleEngine {
    struct Alert: Codable, Identifiable {
        enum Kind: String, Codable { case threshold, exhausted, reset, resetExpected, waiting, finished, failed }
        let id: String
        let kind: Kind
        let title: String
        let body: String
        let provider: Provider
        let urgent: Bool
        let subject: String
        let createdAt: Date
    }

    /// What each window looked like last time, so a threshold can be *crossed* rather than
    /// merely observed.
    struct Memory: Codable {
        var band: Int
        var exhausted: Bool
        var at: Date
    }
    private struct State: Codable {
        var pendingResets: [String: Date] = [:]
        var seenEvents: [String: Date] = [:]
        var outbox: [String: Alert] = [:]
        var lastFired: [String: Date] = [:]
        /// Persisted, and that is the point. Held only in memory, every relaunch re-seeded the
        /// baseline from whatever was true at that moment — so a window that filled up while
        /// the app was restarting had no "before" to be compared against, and the one alert
        /// worth sending was the one that could never fire.
        var memory: [String: Memory] = [:]
        /// Alerts that have not gone to the phone, because nobody was away yet. Kept apart from the
        /// outbox: macOS taking a notification says nothing about whether anyone was there to see it.
        /// Optional, like `held`, so a state saved before they existed still decodes.
        var owed: [String: Alert]? = nil
        /// Finished turns that ended while somebody was still there, by when they ended.
        var held: [String: Date]? = nil
    }
    private var state: State
    private let defaults: UserDefaults
    private let now: () -> Date
    private let away: () -> Bool
    /// Seconds since anybody touched the keyboard or the mouse.
    private let idle: () -> TimeInterval
    private let remaining: () -> Bool

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         away: (() -> Bool)? = nil, idle: (() -> TimeInterval)? = nil,
         remaining: (() -> Bool)? = nil) {
        // An injected `away` with no `idle` means: away since forever, or just touched.
        let idle: () -> TimeInterval = idle
            ?? away.map { gone in { gone() ? TimeInterval.infinity : 0 } } ?? RuleEngine.systemIdle
        self.defaults = defaults; self.now = now; self.idle = idle
        self.away = away ?? { idle() > RuleEngine.awayAfter }
        self.remaining = remaining ?? { Prefs.shared.showRemaining }
        if let data = defaults.data(forKey: "alertStateV2"),
           let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
        } else {
            state = State()
            state.pendingResets = (defaults.dictionary(forKey: "pendingResets") as? [String: Double] ?? [:])
                .mapValues { Date(timeIntervalSince1970: $0) }
        }
    }

    /// Five minutes without a key or a pointer.
    nonisolated static let awayAfter: TimeInterval = 300

    nonisolated static func systemIdle() -> TimeInterval {
        let types: [CGEventType] = CGEventType(rawValue: ~0).map { [$0] }
            ?? [.mouseMoved, .keyDown, .scrollWheel]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }
    var isAway: Bool { away() }

    func evaluate(_ snap: Snapshot) -> [Alert] {
        let date = now()
        var changed = false
        func enqueue(_ alert: Alert, quiet: Bool = false) {
            guard state.outbox[alert.id] == nil else { return }
            let topic = "\(alert.kind.rawValue):\(alert.subject)"
            if quiet, let last = state.lastFired[topic], date.timeIntervalSince(last) < 900 { return }
            state.outbox[alert.id] = alert
            state.owed = (state.owed ?? [:]).merging([alert.id: alert]) { old, _ in old }
            state.lastFired[topic] = date
            changed = true
        }
        for w in snap.windows {
            let key = w.observationKey
            // Migrate the old per-window promises, including Claude's two historical aliases.
            // `observationBase` is the key this window had before readings were separated by
            // account. Without it in the list, the first reading that arrives with an account
            // attached silently abandons every promise made under the old key — including the
            // one alert people actually wait for, "你可以继续了".
            let aliases = [w.id, w.observationBase]
                + (w.id == "five_hour" ? ["session"] : w.id == "seven_day" ? ["weekly_all"] : [])
                + state.pendingResets.keys.filter(w.isRetiredKey).sorted()
            for alias in aliases {
                if let old = state.pendingResets.removeValue(forKey: alias) {
                    state.pendingResets[key] = state.pendingResets[key] ?? old; changed = true
                }
            }
            let fresh = w.canNotify(at: date) && !(w.provider == .claude && snap.stale)
            // The baseline moves too, or the first reading after the update has nothing to be
            // compared with and a threshold crossed meanwhile goes unsaid.
            let retired = state.memory.filter { w.isRetiredKey($0.key) }
            if !retired.isEmpty {
                state.memory[key] = state.memory[key] ?? retired.values.max { $0.at < $1.at }
                retired.keys.forEach { state.memory[$0] = nil }
                changed = true
            }
            let seen = state.memory[key]
            if fresh, seen?.band != w.band.rawValue || seen?.exhausted != w.confirmedExhausted {
                state.memory[key] = Memory(band: w.band.rawValue,
                                           exhausted: w.confirmedExhausted, at: date)
                changed = true
            }
            if fresh, w.band >= .warm, let reset = w.resetsAt, reset > date,
               state.pendingResets[key] == nil || state.pendingResets[key]! > date {
                if state.pendingResets[key] != reset { state.pendingResets[key] = reset; changed = true }
            }
            // Reset promises are kept whether or not a fresh reading arrived. Codex only writes a
            // reading when Codex runs, so waiting for confirmation means the one alert you were
            // actually waiting for — "you can start again" — is the one that never comes. Say the
            // time has passed, and say that it is the clock talking rather than a measurement.
            if let at = state.pendingResets[key], at <= date {
                if fresh, w.observedAt >= at, w.band == .calm, w.percent != nil {
                    enqueue(Alert(id: "reset:\(key):\(at.timeIntervalSince1970)", kind: .reset,
                                  title: L("alert.reset.title", "Quota reset"),
                                  body: String(format: L("alert.reset.body", "%@ %@ has reset — you can carry on"),
                                               w.provider.name, w.title),
                                  provider: w.provider, urgent: false, subject: key, createdAt: date))
                } else if date.timeIntervalSince(at) >= 120 {
                    enqueue(Alert(id: "reset-expected:\(key):\(at.timeIntervalSince1970)", kind: .resetExpected,
                                  title: L("alert.shouldReset.title", "The quota should have reset"),
                                  body: String(format: L("alert.shouldReset.body",
                                                         "%@ %@ is past its reset time — waiting on a fresh reading"),
                                               w.provider.name, w.title),
                                  provider: w.provider, urgent: false, subject: key, createdAt: date))
                }
            }
            guard fresh, let seen, let previous = Health(rawValue: seen.band) else { continue }
            let wasExhausted = seen.exhausted
            if w.confirmedExhausted, !wasExhausted {
                enqueue(Alert(id: "exhausted:\(key):\(w.observedAt.timeIntervalSince1970)", kind: .exhausted,
                              title: String(format: L("alert.spent.title", "%@ %@ is spent"), w.provider.name, w.title),
                              body: resetText(w, at: date),
                              provider: w.provider, urgent: true, subject: key, createdAt: date))
            } else if w.band > previous, w.band >= .warm {
                let value = Readout.text(w, remaining: remaining())
                enqueue(Alert(id: "threshold:\(key):\(w.observedAt.timeIntervalSince1970)", kind: .threshold,
                              title: String(format: w.band == .hot ? L("alert.nearLimit", "%@ %@ is near its limit")
                                                                  : L("alert.warning", "%@ %@ quota warning"),
                                            w.provider.name, w.title),
                              body: String(format: L("alert.body", "%@ %@ · %@"),
                                           remaining() ? Readout.label.remaining : Readout.label.used,
                                           value, resetText(w, at: date)),
                              provider: w.provider, urgent: w.band == .hot, subject: key, createdAt: date), quiet: true)
            }
        }
        for e in snap.events {
            // A newer event resolves/supersedes any still-undelivered alert for this session.
            let subject = "\(e.provider.rawValue):\(e.id)"
            for (id, alert) in state.outbox where alert.subject == subject
                && [.waiting, .finished, .failed].contains(alert.kind) && id != "event:\(e.key)" {
                state.outbox.removeValue(forKey: id); changed = true
            }
            // Owed separately: it can outlast the outbox, which empties once macOS has taken it.
            for (id, alert) in state.owed ?? [:] where alert.subject == subject
                && [.waiting, .finished, .failed].contains(alert.kind) && id != "event:\(e.key)" {
                state.owed?.removeValue(forKey: id); changed = true
            }
            // A turn that ended while somebody was still there. Away takes five minutes to show, so
            // the moment it ended is too early to know: it is news once they turn out to have left
            // before it ended, and not news if they have touched anything since.
            if let ended = state.held?[e.key] {
                let untouched = idle() >= date.timeIntervalSince(ended)
                if !untouched || isAway { state.held?.removeValue(forKey: e.key); changed = true }
                if untouched, isAway {
                    enqueue(Alert(id: "event:\(e.key)", kind: .finished, title: L("alert.finished", "Task finished"),
                                  body: e.text, provider: e.provider, urgent: false, subject: subject, createdAt: date))
                }
            }
            guard state.seenEvents[e.key] == nil, e.at <= date else { continue }
            state.seenEvents[e.key] = e.at; changed = true
            // Waiting remains actionable for its full lifetime, including after sleep/restart.
            let maxAge: TimeInterval = e.kind == .waiting ? 1800 : 120
            guard date.timeIntervalSince(e.at) < maxAge else { continue }
            let kind: Alert.Kind
            let title: String
            switch e.kind {
            case .waiting:
                kind = .waiting
                title = String(format: L("panel.waiting.provider", "%@ is waiting on your reply"), e.provider.name)
            case .finished:
                guard isAway else { state.held = (state.held ?? [:]).merging([e.key: e.at]) { $1 }; continue }
                kind = .finished; title = L("alert.finished", "Task finished")
            case .failed: kind = .failed; title = L("alert.failed", "The session hit an error")
            case .answered: continue
            }
            enqueue(Alert(id: "event:\(e.key)", kind: kind, title: title, body: e.text,
                          provider: e.provider, urgent: kind != .finished, subject: subject, createdAt: e.at))
        }
        let seen = state.seenEvents.filter { date.timeIntervalSince($0.value) < 86400 }
        let pending = state.pendingResets.filter { date.timeIntervalSince($0.value) < 86400 }
        let fired = state.lastFired.filter { date.timeIntervalSince($0.value) < 86400 }
        // A week is long enough to survive a holiday and short enough that a window the vendor
        // renamed does not keep a baseline for ever.
        let memory = state.memory.filter { abs(date.timeIntervalSince($0.value.at)) < 7 * 86400 }
        if memory.count != state.memory.count { changed = true }
        state.memory = memory
        let outbox = state.outbox.filter { _, a in
            let life: TimeInterval = a.kind == .reset || a.kind == .resetExpected ? 86400
                : a.kind == .waiting ? 1800 : 120
            return date.timeIntervalSince(a.createdAt) < life
        }
        if seen.count != state.seenEvents.count || pending.count != state.pendingResets.count
            || fired.count != state.lastFired.count || outbox.count != state.outbox.count { changed = true }
        // A session that has moved on, or a log of events that no longer holds this one.
        if let held = state.held {
            let live = Set(snap.events.map(\.key))
            state.held = held.filter { live.contains($0.key) && date.timeIntervalSince($0.value) < 3600 }
            if state.held?.count != held.count { changed = true }
        }
        state.seenEvents = seen; state.pendingResets = pending; state.lastFired = fired; state.outbox = outbox
        if changed { save() }
        return state.outbox.values.filter { alert in
            // An expected reset is a claim about the clock, and the clock has already passed it.
            guard alert.kind == .reset else { return true }
            // A delayed delivery must still be true when retried. Missing data keeps it queued.
            return snap.windows.contains { w -> Bool in
                let key: String = w.observationKey
                guard key == alert.subject, w.percent != nil, w.band == .calm else { return false }
                guard w.canNotify(at: date) else { return false }
                return !(w.provider == .claude && snap.stale)
            }
        }.sorted { $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt }
    }

    /// The alerts to send to the phone now, each handed over once.
    ///
    /// Asked on every tick rather than when an alert is born. Away is five minutes without a key, so
    /// a question put two minutes after you stood up was looked at once, while you still counted as
    /// here, and never went to the phone. A session that is waiting goes as soon as you count as
    /// away. Anything else goes only if nobody has touched the Mac since it was said here.
    func duePushes() -> [Alert] {
        let date = now()
        guard let owed = state.owed, !owed.isEmpty else { return [] }
        var due: [Alert] = [], rest = owed
        for (id, alert) in owed {
            let age = date.timeIntervalSince(alert.createdAt)
            if age > 1800 || (alert.kind != .waiting && idle() < age) { rest.removeValue(forKey: id) }
            else if isAway { rest.removeValue(forKey: id); due.append(alert) }
        }
        if rest.count != owed.count { state.owed = rest; save() }
        return due.sorted { $0.createdAt < $1.createdAt }
    }

    /// Acknowledgment means the OS accepted the notification, not that the human answered.
    func acknowledge(_ alert: Alert) {
        guard state.outbox.removeValue(forKey: alert.id) != nil else { return }
        if alert.kind == .reset || alert.kind == .resetExpected {
            state.pendingResets.removeValue(forKey: alert.subject)
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: "alertStateV2") }
    }

    private func resetText(_ w: QuotaWindow, at date: Date) -> String {
        guard let at = w.resetsAt, at > date else { return L("alert.watchQuota", "Keep an eye on what is left") }
        let mins = max(1, Int(ceil(at.timeIntervalSince(date) / 60)))
        return String(format: L("reset.minThen", "resets in %d min"), mins)
    }
}
