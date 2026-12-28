import Foundation
import XCTest
@testable import PWEAIBar

private actor SuspendedHTTP {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var entered = false
    func send(_ request: URLRequest) async -> (Data, URLResponse) {
        entered = true
        await withCheckedContinuation { continuation = $0 }
        return (Data("{\"five_hour\":{\"utilization\":20}}".utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    func finish() { continuation?.resume(); continuation = nil }
}

final class StoreTests: XCTestCase {
    @MainActor func testClaudePublishesBeforeSlowCodexAndStatistics() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let p = provider(space, clock: clock, credential: credential,
                         http: HTTPStub([(200, #"{"five_hour":{"utilization":7.4}}"#, [:])]))
        var localCalled = false
        let store = Store(claude: p,
                          rules: RuleEngine(defaults: space.defaults, away: { false }, remaining: { true }),
                          readEvents: { [] },
                          readLocal: { _, _ in localCalled = true; return .init(trophy: Trophy(), context: nil, lastTurnAt: nil) },
                          readCodex: { try? await Task.sleep(nanoseconds: 600_000_000); return ([], nil, .init()) },
                          deliver: { _ in false }, tracks: { (true, true) }, tracksExtra: { _ in false },
                          observe: { $0 })
        store.refresh()
        for _ in 0..<20 {
            if !store.snapshot.windows(of: .claude).isEmpty { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(store.snapshot.windows(of: .claude).first?.percent, 7.4)
        XCTAssertFalse(localCalled, "Claude must publish before unrelated work finishes")
        store.stop()
        try await Task.sleep(nanoseconds: 650_000_000)
    }

    /// Twenty finished turns in an hour, three minutes apart.
    func testAFixedIntervalIsNotHurriedByTurns() {
        for fixed in [300.0, 900] { XCTAssertFalse(Store.settles(fixed: fixed, sinceLast: 180)) }
        for fixed in [nil, 60.0] {
            XCTAssertTrue(Store.settles(fixed: fixed, sinceLast: 180))
            XCTAssertFalse(Store.settles(fixed: fixed, sinceLast: 60))
        }
    }

    /// The first pass over the logs can take most of a minute. Codex is known long before that.
    @MainActor func testEveryQuotaShowsBeforeTheLogsAreRead() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let gate = AsyncStream<Void>.makeStream()
        let p = provider(space, clock: clock, credential: credential,
                         http: HTTPStub([(200, #"{"five_hour":{"utilization":7}}"#, [:])]))
        var trophy = Trophy(); trophy.days = 3
        let store = Store(claude: p, rules: RuleEngine(defaults: space.defaults, away: { false }, remaining: { true }),
                          readEvents: { [] },
                          readLocal: { _, _ in
                              for await _ in gate.stream { break }
                              return .init(trophy: trophy, context: 12, lastTurnAt: nil)
                          },
                          readCodex: { ([QuotaWindow(id: "codex_300", provider: .codex, channel: .codex, title: "t", percent: 40)], "plus", .init()) },
                          deliver: { _ in false }, tracks: { (true, true) }, tracksExtra: { _ in false }, observe: { $0 })
        store.refresh()
        for _ in 0..<100 where store.snapshot.windows(of: .codex).isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(store.snapshot.windows(of: .codex).first?.percent, 40)
        XCTAssertEqual(store.snapshot.windows(of: .claude).first?.percent, 7)
        XCTAssertFalse(store.snapshot.logsRead, "and the figures from the logs are still unknown, not nought")
        gate.continuation.yield()
        for _ in 0..<100 where !store.snapshot.logsRead { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(store.snapshot.logsRead)
        XCTAssertEqual(store.snapshot.trophy.days, 3)
        XCTAssertEqual(store.snapshot.windows.count, 2, "published twice, not added twice")
        store.stop()
    }

    @MainActor func testHookEventReachesDeliveryWhileQuotaRequestIsSuspended() async throws {
        let space = try TestSpace(); let credential = FakeCredential(); let suspended = SuspendedHTTP()
        let p = ClaudeProvider(defaults: space.defaults, cacheURL: space.root.appendingPathComponent("quota.json"),
                               access: credential.access, request: { await suspended.send($0) }, fallback: { nil })
        let reader = HookEventReader(directory: space.root)
        let rules = RuleEngine(defaults: space.defaults, away: { false }, remaining: { true })
        var delivered: [RuleEngine.Alert] = []
        let store = Store(claude: p, rules: rules, readEvents: { await reader.events() },
                          readLocal: { _, _ in .init(trophy: Trophy(), context: nil, lastTurnAt: nil) }, readCodex: { ([], nil, .init()) },
                          deliver: { alert in delivered.append(alert); return true }, tracks: { (true, false) },
                          // An injected reader has no spool to watch, so it is polled; at the
                          // production backstop of 10 s this would outlast the 5 s it asserts.
                          eventInterval: 1,
                          lastActivity: Date().addingTimeInterval(-7200))
        store.start(observeSystem: false)
        defer { store.stop() }
        for _ in 0..<40 {
            if await suspended.entered { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let started = await suspended.entered; XCTAssertTrue(started)
        let began = Date()
        _ = try space.file("events/synthetic.json", "{\"event_id\":\"one\",\"kind\":\"waiting\",\"session\":\"s\",\"at\":\(began.timeIntervalSince1970)}")
        for _ in 0..<100 {
            if !delivered.isEmpty { break }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        XCTAssertEqual(delivered.map(\.kind), [.waiting])
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
        XCTAssertEqual(store.snapshot.events.first?.kind, .waiting)
        await suspended.finish()
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(store.snapshot.events.first?.kind, .waiting, "Completing quota refresh must not overwrite newer events")
        XCTAssertEqual(delivered.count, 1)
    }

    func testChangingCredentialDiscardsOldInFlightResponse() async throws {
        let space = try TestSpace(); let credential = FakeCredential(); let suspended = SuspendedHTTP()
        let replacement = HTTPStub([(200, "{\"five_hour\":{\"utilization\":7}}", [:])])
        let p = ClaudeProvider(defaults: space.defaults, cacheURL: space.root.appendingPathComponent("quota.json"),
                               access: credential.access, request: { request in
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-test-token" {
                return await suspended.send(request)
            }
            return try await replacement.send(request)
        }, fallback: { nil })
        let original = Task { await p.windows() }
        for _ in 0..<40 {
            if await suspended.entered { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let updated = await p.useOwnToken("replacement")
        XCTAssertEqual(updated, .saved(.none))
        await suspended.finish()
        _ = await original.value
        let rows = await p.windows()
        XCTAssertEqual(rows.windows.first?.percent, 7)
    }

    /// The panel opens by itself once, for somebody new. Not for somebody who updated.
    @MainActor func testOnlyANewInstallIsIntroduced() throws {
        let fresh = try TestSpace()
        XCTAssertTrue(AppDelegate.isFirstLaunch(fresh.defaults))
        XCTAssertFalse(AppDelegate.isFirstLaunch(fresh.defaults), "once")
        let updated = try TestSpace()
        updated.defaults.set(612.0, forKey: "panelHeight")
        XCTAssertFalse(AppDelegate.isFirstLaunch(updated.defaults))
    }
}
