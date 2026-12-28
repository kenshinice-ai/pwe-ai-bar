import Foundation
import XCTest
@testable import PWEAIBar

final class RuleTests: XCTestCase {

    /// Pinned: `Readout` is localised now, and `.system` would resolve against whatever language
    /// the machine running the tests uses — these would pass here and fail on a Chinese Mac.
    override func setUp() { super.setUp(); Loc.language = .en }
    @MainActor func testPendingResetSurvivesMissingStaleAndRestartThenAcknowledgesOnce() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let reset = clock.date.addingTimeInterval(10)
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        var snap = Snapshot()
        snap.windows = [QuotaWindow(id: "five_hour", provider: .claude, channel: .session, title: "session",
                                     percent: 90, resetsAt: reset, observedAt: clock.date)]
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        clock.date.addTimeInterval(20)
        snap.windows = [QuotaWindow(id: "codex", provider: .codex, channel: .codex, title: "Codex", percent: 10, observedAt: clock.date)]
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        let restarted = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        snap.windows = [QuotaWindow(id: "five_hour", provider: .claude, channel: .session, title: "session",
                                     percent: 5, resetsAt: clock.date.addingTimeInterval(3600), observedAt: clock.date)]
        snap.stale = true
        XCTAssertTrue(restarted.evaluate(snap).isEmpty)
        snap.stale = false; snap.windows[0].isStale = true
        XCTAssertTrue(restarted.evaluate(snap).isEmpty)
        snap.windows[0].isStale = false; snap.windows[0].observedAt = reset.addingTimeInterval(-1)
        XCTAssertTrue(restarted.evaluate(snap).isEmpty)
        snap.windows[0].observedAt = clock.date
        let alerts = restarted.evaluate(snap)
        XCTAssertEqual(alerts.map(\.kind), [.reset])
        XCTAssertEqual(restarted.evaluate(snap).map(\.id), alerts.map(\.id), "Unaccepted delivery remains queued")
        restarted.acknowledge(alerts[0])
        XCTAssertTrue(restarted.evaluate(snap).isEmpty)
        let again = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        XCTAssertTrue(again.evaluate(snap).isEmpty)
    }

    /// Codex writes a reading only when Codex runs, so a promise that waits for confirmation is
    /// a promise that is never kept — and "you can start again" is the alert people are actually
    /// sitting there waiting for. Say it on the clock, and say that it is the clock talking.
    @MainActor func testResetIsAnnouncedOnTheClockWhenNoFreshReadingArrives() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let reset = clock.date.addingTimeInterval(60)
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        var snap = Snapshot()
        func codex(_ pct: Double?, observed: Date, stale: Bool = false) -> QuotaWindow {
            QuotaWindow(id: "codex_300", provider: .codex, channel: .codex, title: "五小时窗口",
                        percent: pct, resetsAt: reset, note: pct == nil ? "待确认" : nil,
                        observedAt: observed, isStale: stale)
        }
        snap.windows = [codex(95, observed: clock.date)]
        XCTAssertTrue(rules.evaluate(snap).map(\.kind).filter { $0 == .reset }.isEmpty)

        // The window has expired and Codex has not run since: the reading is stale by design.
        clock.date = reset.addingTimeInterval(60)
        snap.windows = [codex(nil, observed: reset.addingTimeInterval(-300), stale: true)]
        XCTAssertTrue(rules.evaluate(snap).contains { $0.kind == .resetExpected } == false,
                      "one minute past the reset is too eager")

        clock.date = reset.addingTimeInterval(180)
        let alerts = rules.evaluate(snap)
        XCTAssertEqual(alerts.map(\.kind), [.resetExpected])
        XCTAssertTrue(alerts[0].body.contains("waiting on a fresh reading"),
                      "the wording must not claim a measurement")
        XCTAssertEqual(rules.evaluate(snap).map(\.id), alerts.map(\.id), "queued until the OS takes it")
        rules.acknowledge(alerts[0])
        XCTAssertTrue(rules.evaluate(snap).isEmpty)

        // A real reading turning up afterwards must not repeat the same news.
        clock.date.addTimeInterval(60)
        snap.windows = [codex(0, observed: clock.date)]
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
    }

    @MainActor func testDeferredResetWaitsForFreshConfirmationBeforeRetry() async throws {
        let space = try TestSpace(); let clock = TestClock()
        space.defaults.set(["five_hour": clock.date.timeIntervalSince1970 - 10], forKey: "pendingResets")
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        var snap = Snapshot()
        snap.windows = [QuotaWindow(id: "five_hour", provider: .claude, channel: .session, title: "quota", percent: 0, observedAt: clock.date)]
        let pending = rules.evaluate(snap)
        XCTAssertEqual(pending.count, 1)
        snap.stale = true
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        snap.stale = false
        XCTAssertEqual(rules.evaluate(snap).map(\.id), pending.map(\.id))
    }

    @MainActor func testMultipleResetsDoNotSuppressEachOther() async throws {
        let space = try TestSpace(); let clock = TestClock()
        space.defaults.set(["five_hour": clock.date.timeIntervalSince1970 - 10,
                            "seven_day": clock.date.timeIntervalSince1970 - 10], forKey: "pendingResets")
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        var snap = Snapshot()
        snap.windows = ["five_hour", "seven_day"].map {
            QuotaWindow(id: $0, provider: .claude, channel: .session, title: $0, percent: 0, observedAt: clock.date)
        }
        let alerts = rules.evaluate(snap)
        XCTAssertEqual(alerts.count, 2)
        alerts.forEach(rules.acknowledge)
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
    }

    @MainActor func testEventDeliveryPersistsAndNewPromptStillNotifies() async throws {
        let space = try TestSpace(); let clock = TestClock()
        var snap = Snapshot(); snap.events = [event(at: clock.date, id: "one")]
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        let first = rules.evaluate(snap)
        XCTAssertEqual(first.count, 1)
        let restart = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        XCTAssertEqual(restart.evaluate(snap).map(\.id), first.map(\.id))
        restart.acknowledge(first[0])
        // Opening the provider does not reset event reception or invent an answered event.
        XCTAssertTrue(restart.evaluate(snap).isEmpty)
        XCTAssertNotNil(snap.attention)
        clock.date.addTimeInterval(1)
        snap.events = [event(kind: .answered, at: clock.date)]
        XCTAssertTrue(restart.evaluate(snap).isEmpty)
        XCTAssertNil(snap.attention)
        snap.events = [event(at: clock.date, id: "two")]
        XCTAssertEqual(restart.evaluate(snap).count, 1)
    }

    @MainActor func testResolvedWaitingIsRemovedFromOutboxButOtherSessionRemains() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        let other = event("other", at: clock.date)
        var snap = Snapshot(); snap.events = [event(at: clock.date), other]
        XCTAssertEqual(rules.evaluate(snap).count, 2)
        clock.date.addTimeInterval(1)
        snap.events = [event(kind: .answered, at: clock.date), other]
        let remaining = rules.evaluate(snap)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].subject, "claude:other")
    }

    @MainActor func testWaitingSurvivesTwoMinuteGapButFinishedDoesNotReplayBacklog() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { true }, remaining: { true })
        var snap = Snapshot()
        snap.events = [event(at: clock.date.addingTimeInterval(-300)),
                       event("old-finished", kind: .finished, at: clock.date.addingTimeInterval(-300))]
        XCTAssertEqual(rules.evaluate(snap).map(\.kind), [.waiting])
    }

    @MainActor func testNinetySixPercentIsNearLimitNotExhausted() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        var snap = Snapshot()
        snap.windows = [QuotaWindow(id: "codex", provider: .codex, channel: .codex, title: "quota", percent: 10, observedAt: clock.date)]
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        snap.windows[0].percent = 96
        let near = rules.evaluate(snap)
        XCTAssertEqual(near.map(\.kind), [.threshold])
        XCTAssertFalse(near[0].title.contains("用尽")); rules.acknowledge(near[0])
        snap.windows[0].percent = 100; snap.windows[0].confirmedExhausted = true
        let full = rules.evaluate(snap)
        XCTAssertEqual(full.map(\.kind), [.exhausted])
    }
    /// The complaint that produced this test: the bar went red at 100 % and nothing said so.
    /// The alert had in fact fired — but only because the app happened to be running when the
    /// window crossed. The baseline lived in memory, so any relaunch re-seeded it from whatever
    /// was true at that moment, and a window that filled up across a restart had no "before"
    /// left to be compared against.
    @MainActor func testExhaustionStillAlertsWhenItHappensAcrossARestart() async throws {
        let space = try TestSpace(); let clock = TestClock()
        func engine() -> RuleEngine {
            RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        }
        func window(_ pct: Double) -> Snapshot {
            var snap = Snapshot()
            snap.windows = [QuotaWindow(id: "five_hour", provider: .claude, channel: .session,
                                        title: "五小时窗口", percent: pct,
                                        resetsAt: clock.date.addingTimeInterval(3600),
                                        observedAt: clock.date,
                                        confirmedExhausted: pct >= 100)]
            return snap
        }
        // A first sighting is a baseline, never an alert: otherwise every launch announces
        // whatever happens to be true at that moment.
        XCTAssertTrue(engine().evaluate(window(60)).isEmpty)

        clock.date.addTimeInterval(300)
        let after = engine()                       // the app restarts here
        let alerts = after.evaluate(window(100))
        XCTAssertEqual(alerts.map(\.kind), [.exhausted])
        XCTAssertTrue(alerts[0].urgent)
        XCTAssertTrue(alerts[0].title.contains("spent"))
        after.acknowledge(alerts[0])

        // Still spent is not news, and neither is another relaunch.
        clock.date.addTimeInterval(60)
        XCTAssertTrue(after.evaluate(window(100)).isEmpty)
        XCTAssertTrue(engine().evaluate(window(100)).isEmpty)
    }

    /// Two ways to get this wrong, and this app has now made both.
    ///
    /// First it compared `== 100` exactly, so a window the server reported at 99.8 drew a red
    /// "100%" while still being treated as having room. The fix — calling anything above 99.5
    /// exhausted — moved the lie rather than removing it: `confirmedExhausted` fires a
    /// notification that says the quota is spent, and at 99.6 % that is a false statement.
    ///
    /// The boundary belongs to the fact. Percentages round normally everywhere else and are
    /// simply not allowed to round *into* 100 % used or 0 % left.
    @MainActor func testTheBoundaryValuesAreReservedForTheFact() {
        func window(_ pct: Double, exhausted: Bool = false) -> QuotaWindow {
            QuotaWindow(id: "w", provider: .claude, channel: .session, title: "t",
                        percent: pct, confirmedExhausted: exhausted || pct >= 100)
        }
        for pct in [99.49, 99.5, 99.6, 99.99] {
            let w = window(pct)
            XCTAssertFalse(w.confirmedExhausted, "\(pct) is not spent")
            XCTAssertEqual(Readout.text(w, remaining: false), "99%", "\(pct) must not read 100%")
            XCTAssertEqual(Readout.text(w, remaining: true), "1%", "\(pct) must not read 0% left")
        }
        XCTAssertTrue(window(100).confirmedExhausted)
        XCTAssertEqual(Readout.text(window(100), remaining: false), "Spent")
        XCTAssertEqual(Readout.text(window(100), remaining: true), "Spent")

        // The server saying so is enough on its own, with or without a percentage.
        var stated = QuotaWindow(id: "w", provider: .claude, channel: .session, title: "t",
                                 percent: nil, severity: .critical, note: "Spent",
                                 confirmedExhausted: true)
        XCTAssertEqual(Readout.text(stated, remaining: false), "Spent")
        stated.percent = 40
        XCTAssertEqual(Readout.text(stated, remaining: false), "Spent",
                       "the server's word outranks a stale-looking ratio")

        // Ordinary values are untouched by the boundary rule.
        XCTAssertEqual(Readout.text(window(50.6), remaining: false), "51%")
        XCTAssertEqual(Readout.text(window(0.4), remaining: false), "0%")
        XCTAssertEqual(Readout.text(window(0.4), remaining: true), "100%")
    }

    /// 99.6 % must not fire the notification that says the quota is spent.
    @MainActor func testNearlyFullDoesNotAnnounceExhaustion() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date },
                               away: { false }, remaining: { true })
        func snapshot(_ pct: Double) -> Snapshot {
            var snap = Snapshot()
            snap.windows = [QuotaWindow(id: "five_hour", provider: .claude, channel: .session,
                                        title: "五小时窗口", percent: pct,
                                        resetsAt: clock.date.addingTimeInterval(3600),
                                        observedAt: clock.date, confirmedExhausted: pct >= 100)]
            return snap
        }
        XCTAssertTrue(rules.evaluate(snapshot(60)).isEmpty)          // baseline
        clock.date.addTimeInterval(300)
        let near = rules.evaluate(snapshot(99.6))
        XCTAssertFalse(near.contains { $0.kind == .exhausted }, "99.6% is not an exhaustion event")
        near.forEach { rules.acknowledge($0) }

        clock.date.addTimeInterval(300)
        let full = rules.evaluate(snapshot(100))
        XCTAssertEqual(full.map(\.kind), [.exhausted])
    }


    /// From the cloud review. Readings gained an account suffix (`claude:five_hour:<account>`)
    /// so two accounts cannot inherit each other's state — but the migration list only knew the
    /// bare id, never the `provider:id` form everything had actually been keyed on. The first
    /// reading that arrived with an account attached therefore abandoned every promise made
    /// under the old key, including the one alert people wait for: 「你可以继续了」.
    @MainActor func testAPromiseSurvivesTheDayReadingsGainAnAccount() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let reset = clock.date.addingTimeInterval(30)
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })

        // Recorded before accounts existed: the key is "claude:five_hour", no suffix.
        var snap = Snapshot()
        snap.windows = [QuotaWindow(id: "five_hour", provider: .claude, channel: .session,
                                    title: "session", percent: 92, resetsAt: reset,
                                    observedAt: clock.date)]
        XCTAssertTrue(rules.evaluate(snap).isEmpty, "the promise is made, not announced")

        // The credential now carries an identity, so every window gains a namespace.
        clock.date.addTimeInterval(40)
        snap.windows[0].observationNamespace = "acct"
        snap.windows[0].percent = 4
        snap.windows[0].resetsAt = clock.date.addingTimeInterval(3600)
        snap.windows[0].observedAt = clock.date
        XCTAssertEqual(rules.evaluate(snap).map(\.kind), [.reset],
                       "the promise was made under the old key and must still be kept")
    }

    /// The same move for what the alerts remember: a promise and a baseline made under the
    /// fingerprint of a login that has since been renewed.
    @MainActor func testPromisesAndBaselinesSurviveTheMoveFromLoginToAccount() async throws {
        let space = try TestSpace(); let clock = TestClock()
        let rules = RuleEngine(defaults: space.defaults, now: { clock.date }, away: { false }, remaining: { true })
        let reset = clock.date.addingTimeInterval(3600)
        func snap(_ id: String, _ pct: Double, _ namespace: String, resets: Date) -> Snapshot {
            var w = QuotaWindow(id: id, provider: .claude, channel: .session, title: id, percent: pct,
                                resetsAt: resets, observedAt: clock.date)
            w.observationNamespace = namespace
            var s = Snapshot(); s.windows = [w]; return s
        }
        let login = String(repeating: "0a", count: 32)
        XCTAssertTrue(rules.evaluate(snap("five_hour", 10, login, resets: reset)).isEmpty)
        clock.date.addTimeInterval(300)
        let crossed = rules.evaluate(snap("five_hour", 96, "account-x", resets: reset))
        XCTAssertEqual(crossed.map(\.kind), [.threshold], "it was calm before the renewal")
        crossed.forEach(rules.acknowledge)

        XCTAssertTrue(rules.evaluate(snap("seven_day", 95, login, resets: clock.date.addingTimeInterval(30))).isEmpty)
        clock.date.addTimeInterval(60)
        XCTAssertEqual(rules.evaluate(snap("seven_day", 1, "account-x", resets: clock.date.addingTimeInterval(9000))).map(\.kind), [.reset])
    }

    /// A rule engine for somebody at a desk: `touched` is when they last used the Mac.
    @MainActor private func desk(_ space: TestSpace, _ clock: TestClock, _ touched: TestClock) -> RuleEngine {
        touched.date = clock.date
        return RuleEngine(defaults: space.defaults, now: { clock.date },
                          idle: { clock.date.timeIntervalSince(touched.date) }, remaining: { true })
    }

    /// You stand up, and two minutes later it asks. At that moment you still count as here, and that
    /// moment used to be the only one anybody looked at.
    @MainActor func testAQuestionReachesThePhoneOnceYouTurnOutToHaveLeft() async throws {
        let space = try TestSpace(); let clock = TestClock(), touched = TestClock()
        let rules = desk(space, clock, touched)
        var snap = Snapshot()
        clock.date.addTimeInterval(120)
        snap.events = [event(at: clock.date, id: "one")]
        rules.evaluate(snap).forEach(rules.acknowledge)
        XCTAssertTrue(rules.duePushes().isEmpty, "two minutes without a key is not away")

        clock.date.addTimeInterval(200)
        // The app restarts in between: what is owed is kept.
        let restarted = RuleEngine(defaults: space.defaults, now: { clock.date },
                                   idle: { clock.date.timeIntervalSince(touched.date) }, remaining: { true })
        XCTAssertTrue(restarted.evaluate(snap).isEmpty, "macOS has already taken it")
        XCTAssertEqual(restarted.duePushes().map(\.kind), [.waiting])
        for _ in 0..<100 {
            clock.date.addTimeInterval(10)
            _ = restarted.evaluate(snap)
            XCTAssertTrue(restarted.duePushes().isEmpty, "once is enough")
        }
    }

    @MainActor func testAnAnsweredQuestionNeverReachesThePhone() async throws {
        let space = try TestSpace(); let clock = TestClock(), touched = TestClock()
        let rules = desk(space, clock, touched)
        var snap = Snapshot()
        snap.events = [event(at: clock.date, id: "one")]
        rules.evaluate(snap).forEach(rules.acknowledge)
        clock.date.addTimeInterval(60); touched.date = clock.date
        snap.events = [event(kind: .answered, at: clock.date, id: "two")]
        _ = rules.evaluate(snap)
        clock.date.addTimeInterval(400)
        _ = rules.evaluate(snap)
        XCTAssertTrue(rules.duePushes().isEmpty)
    }

    /// Walk away while it works, and it finishes a minute later. That is the turn worth hearing about.
    @MainActor func testAFinishedTurnIsNewsOnlyIfYouHadAlreadyLeft() async throws {
        let space = try TestSpace(); let clock = TestClock(), touched = TestClock()
        let rules = desk(space, clock, touched)
        var snap = Snapshot()
        clock.date.addTimeInterval(60)
        snap.events = [event("left", kind: .finished, at: clock.date, id: "one")]
        XCTAssertTrue(rules.evaluate(snap).isEmpty, "nobody is known to be away yet")
        clock.date.addTimeInterval(250)
        let late = rules.evaluate(snap)
        XCTAssertEqual(late.map(\.kind), [.finished])
        XCTAssertEqual(rules.duePushes().map(\.kind), [.finished])
        late.forEach(rules.acknowledge)
        clock.date.addTimeInterval(10)
        XCTAssertTrue(rules.evaluate(snap).isEmpty)

        // Here when it ended, gone afterwards: they have seen it.
        touched.date = clock.date
        snap.events = [event("here", kind: .finished, at: clock.date, id: "two")]
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        clock.date.addTimeInterval(20); touched.date = clock.date
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        clock.date.addTimeInterval(400)
        XCTAssertTrue(rules.evaluate(snap).isEmpty)
        XCTAssertTrue(rules.duePushes().isEmpty)
    }

    /// Everything else goes to the phone only if nobody has touched the Mac since it was said here.
    @MainActor func testAQuotaWarningSomebodySawStaysOffThePhone() async throws {
        for seen in [true, false] {
            let space = try TestSpace(); let clock = TestClock(), touched = TestClock()
            let rules = desk(space, clock, touched)
            var snap = Snapshot()
            func read(_ pct: Double) {
                snap.windows = [QuotaWindow(id: "codex", provider: .codex, channel: .codex, title: "quota",
                                            percent: pct, observedAt: clock.date)]
            }
            read(10); _ = rules.evaluate(snap)
            clock.date.addTimeInterval(60)
            read(96); rules.evaluate(snap).forEach(rules.acknowledge)
            clock.date.addTimeInterval(10)
            if seen { touched.date = clock.date }
            clock.date.addTimeInterval(320)
            XCTAssertEqual(rules.duePushes().map(\.kind), seen ? [] : [.threshold])
        }
    }
}
