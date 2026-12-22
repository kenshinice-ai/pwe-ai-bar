import Foundation
import XCTest
@testable import PWEAIBar

/// The whole sweep, on log trees of its own: what is read, what is kept, and what it costs.
final class TranscriptSweepTests: XCTestCase {

    private let opus = Pricing(models: ["claude-opus-5-5": .init(input: 4, output: 20, cacheReadMultiple: 0.05),
                                        "gpt-6.1-sol": .init(input: 2, output: 10, cacheReadMultiple: 0.05)],
                               subscriptionMonthlyUSD: 20)
    private let max = Subscription(plan: "max_5x", display: "Max", currency: "USD", monthly: 100, monthlyUSD: 100)

    private func stamp(_ at: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: at)
    }

    private func claude(_ id: String, model: String = "claude-opus-5-5", at: Date = Date(),
                        input: Int = 1_000_000, write: Int = 0, hour: Int? = nil) -> String {
        let split = hour.map { #","cache_creation":{"ephemeral_1h_input_tokens":\#($0),"ephemeral_5m_input_tokens":\#(write - $0)}"# } ?? ""
        return #"{"type":"assistant","timestamp":"\#(stamp(at))","requestId":"r-\#(id)","message":{"id":"\#(id)","#
            + #""model":"\#(model)","usage":{"input_tokens":\#(input),"output_tokens":0,"#
            + #""cache_creation_input_tokens":\#(write),"cache_read_input_tokens":0\#(split)}}}"# + "\n"
    }

    private func codex(at: Date = Date(), input: Int = 1_000_000) -> String {
        #"{"timestamp":"\#(stamp(at))","type":"turn_context","payload":{"root_turn_id":"t","model":"gpt-6.1-sol"}}"# + "\n"
            + #"{"timestamp":"\#(stamp(at))","type":"token_usage_record","payload":{"root_turn_id":"t","#
            + #""turn_token_usage":{"input_tokens":\#(input),"cached_input_tokens":0,"output_tokens":0}}}"# + "\n"
    }

    private func transcript(_ space: TestSpace) -> Transcript {
        Transcript(claudeRoot: space.root.appendingPathComponent("claude"),
                   codexRoot: space.root.appendingPathComponent("codex"),
                   diskCache: space.root.appendingPathComponent("cache.json"))
    }

    // MARK: What a cache write costs

    /// Every write was billed as a five-minute one. 88 % of what this Mac's logs wrote was not.
    func testAnHourLongCacheWriteCostsTwiceTheInputRate() throws {
        let space = try TestSpace()
        let url = try space.file("s.jsonl", claude("a", input: 0, write: 1_000_000, hour: 600_000)
                                          + claude("b", input: 0, write: 1_000_000))
        let d = Transcript.digest(url, from: 0, pricing: opus).0
        let c = try XCTUnwrap(d.perDayModel.values.first?["claude-opus-5-5"])
        XCTAssertEqual(c.cacheWrite, 2_000_000)
        XCTAssertEqual(c.cacheWriteHour, 600_000)
        // a: 0.6 at $8 and 0.4 at $5. b: no split in the log, so $5.
        XCTAssertEqual(c.usd, 0.6 * 8 + 0.4 * 5 + 5, accuracy: 1e-9)
    }

    func testTheShippedTableHasTheModelsReleasedByLateDecember() throws {
        let table = Pricing.shipped
        // Read off the two official pricing pages on 2026-12-30, not out of the file.
        for (model, input, output, read) in [("claude-opus-5-6", 4.0, 20.0, 0.20),
                                             ("claude-sonnet-5-6", 2.0, 10.0, 0.10),
                                             ("gpt-6.3-astra", 8.0, 40.0, 0.40),
                                             ("gpt-6.1-terra", 1.0, 5.0, 0.05),
                                             ("gpt-6-sol", 2.0, 10.0, 0.20),
                                             ("gpt-6-luna", 0.1, 0.5, 0.01),
                                             ("gpt-5.6-terra", 2.0, 12.0, 0.20),
                                             ("gpt-5.5", 5.0, 30.0, 0.50),
                                             ("gpt-5.4", 2.5, 15.0, 0.25),
                                             ("gpt-5.4-mini", 0.75, 4.5, 0.075),
                                             ("gpt-5.2", 1.75, 14.0, 0.175),
                                             ("gpt-5.1", 1.25, 10.0, 0.125)] {
            let million = 1_000_000
            XCTAssertEqual(table.cost(model: model, input: million, output: 0, cacheWrite: 0, cacheRead: 0),
                           input, accuracy: 1e-9, model)
            XCTAssertEqual(table.cost(model: model, input: 0, output: million, cacheWrite: 0, cacheRead: 0),
                           output, accuracy: 1e-9, model)
            XCTAssertEqual(table.cost(model: model, input: 0, output: 0, cacheWrite: 0, cacheRead: million),
                           read, accuracy: 1e-9, model)
        }
        XCTAssertEqual(table.cost(model: "claude-opus-5-6", input: 0, output: 0, cacheWrite: 1_000_000,
                                  cacheRead: 0, cacheWriteHour: 1_000_000), 8, accuracy: 1e-9)
    }

    // MARK: A new price list

    /// A price change used to throw the cache away and read every log again: 121 seconds of one
    /// core, for one new row. The log here is swapped for junk of the same size and date after the
    /// first sweep, so the figures can only have come from the cache.
    func testANewPriceListIsAppliedToTheCacheWithoutReadingTheLogs() async throws {
        let space = try TestSpace()
        let text = claude("a") + claude("b", model: "claude-opus-5-6-20261220")
        let url = try space.file("claude/p/s.jsonl", text)
        let first = transcript(space)
        let before = await first.refresh(pricing: opus)
        XCTAssertEqual(before.trophy.equivalentUSD, 4, accuracy: 1e-9, "5.6 is not in this table yet")
        await first.flush()

        let modified = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate])
        try Data(repeating: UInt8(ascii: "x"), count: text.utf8.count).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)

        var dearer = opus
        dearer.models["claude-opus-5-5"] = .init(input: 5, output: 25)
        dearer.models["claude-opus-5-6"] = .init(input: 3, output: 20)
        let next = transcript(space)
        let relaunched = await next.refresh(pricing: dearer)
        XCTAssertEqual(relaunched.trophy.equivalentUSD, 8, accuracy: 1e-9)
        XCTAssertEqual(relaunched.trophy.turns, 2)
        XCTAssertEqual(Set(relaunched.trophy.byModel.map(\.model)), ["claude-opus-5-5", "claude-opus-5-6"],
                       "the dated id moves under the name the table now has")
        XCTAssertEqual(relaunched.trophy.byHour.reduce(0) { $0 + $1.usd }, 8, accuracy: 1e-9,
                       "the hourly chart is repriced too")
        // And within one run.
        let same = await next.refresh(pricing: opus)
        XCTAssertEqual(same.trophy.equivalentUSD, 4, accuracy: 1e-9)
    }

    func testTheCacheSurvivesARelaunchIntact() async throws {
        let space = try TestSpace()
        _ = try space.file("claude/p/s.jsonl", claude("a", write: 500_000, hour: 200_000))
        _ = try space.file("codex/2026/r.jsonl", codex())
        let first = transcript(space)
        let before = await first.refresh(pricing: opus, subscription: max)
        await first.flush()
        let after = await transcript(space).refresh(pricing: opus, subscription: max)
        XCTAssertEqual(after.trophy.equivalentUSD, before.trophy.equivalentUSD, accuracy: 1e-9)
        XCTAssertEqual(after.trophy.planUSD, before.trophy.planUSD, accuracy: 1e-9)
        XCTAssertEqual(after.trophy.tokens.cacheWrite, 500_000)
        XCTAssertEqual(after.context, before.context)
        XCTAssertEqual(try XCTUnwrap(after.lastTurnAt).timeIntervalSince1970,
                       try XCTUnwrap(before.lastTurnAt).timeIntervalSince1970, accuracy: 0.01)
    }

    // MARK: Switched off

    /// "Switched off is never queried" was true of the quota and not of the logs.
    func testAToolThatIsSwitchedOffIsNotReadAndNotCounted() async throws {
        let space = try TestSpace()
        _ = try space.file("claude/p/s.jsonl", claude("a"))
        let log = try space.file("codex/2026/r.jsonl", codex())
        let t = transcript(space)

        let off = await t.refresh(pricing: opus, sources: [.claude])
        XCTAssertEqual(off.trophy.byModel.map(\.model), ["claude-opus-5-5"])
        await t.flush()
        let cache = try String(contentsOf: space.root.appendingPathComponent("cache.json"), encoding: .utf8)
        XCTAssertFalse(cache.contains("r.jsonl"), "the log was never opened")

        let on = await t.refresh(pricing: opus)
        XCTAssertEqual(on.trophy.turns, 2)

        // Off again: out of the figures, still in the cache, and not mistaken for a deleted file.
        let again = await t.refresh(pricing: opus, sources: [.claude])
        XCTAssertEqual(again.trophy.turns, 1)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int)
        let modified = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: log.path)[.modificationDate])
        try Data(repeating: UInt8(ascii: "x"), count: size).write(to: log)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: log.path)
        let back = await t.refresh(pricing: opus)
        XCTAssertEqual(back.trophy.turns, 2, "switching it back on is not a cold start")

        let none = await t.refresh(pricing: opus, sources: [])
        XCTAssertEqual(none.trophy.turns, 0)
        XCTAssertNil(none.lastTurnAt)
    }

    // MARK: The return

    /// Codex is paid for separately, so its turns are in the headline and not in the return.
    func testTheReturnCountsOnlyWhatTheClaudePlanPaidFor() async throws {
        let space = try TestSpace()
        let now = Date()
        _ = try space.file("claude/p/s.jsonl", claude("a", at: now))
        _ = try space.file("codex/2026/r.jsonl", codex(at: now))
        _ = try space.file("codex/2026/old.jsonl", codex(at: now.addingTimeInterval(-3 * 86400)))
        let t = transcript(space)
        let both = await t.refresh(pricing: opus, subscription: max).trophy
        XCTAssertEqual(both.equivalentUSD, 8, accuracy: 1e-9)
        XCTAssertEqual(both.days, 2)
        XCTAssertEqual(both.planUSD, 4, accuracy: 1e-9)
        XCTAssertEqual(both.planDays, 1, "a day spent only in Codex is not a day of the Claude plan")
        XCTAssertEqual(both.multiple, 4 / (100 / 30.0), accuracy: 1e-9)

        // With only Codex tracked, a price typed in settings is the price of Codex.
        let alone = await t.refresh(pricing: opus, subscription: max, sources: [.codex]).trophy
        XCTAssertEqual(alone.planUSD, 4, accuracy: 1e-9)
        XCTAssertEqual(alone.planDays, 2)
    }

    // MARK: Working, or away

    /// The fast cadence runs while turns are landing. Only Claude's counted, so an afternoon in
    /// Codex was polled as if nobody were there.
    func testACodexTurnCountsAsActivityButNotAsContext() async throws {
        let space = try TestSpace()
        let now = Date()
        _ = try space.file("codex/2026/r.jsonl", codex(at: now))
        let r = await transcript(space).refresh(pricing: opus)
        XCTAssertEqual(try XCTUnwrap(r.lastTurnAt).timeIntervalSince(now), 0, accuracy: 0.01)
        XCTAssertNil(r.context)
    }
}

/// The two answers the settings and the panel take down.
final class PreferenceAnswerTests: XCTestCase {

    /// In USD there is one amount. Typing it changed the figure shown and not the multiple.
    func testAPriceTypedInUSDIsWhatTheMultipleIsComputedOn() throws {
        let table = Pricing.shipped
        let s = try XCTUnwrap(table.subscription(planKey: "max_5x", currency: "USD", override: 80, overrideUSD: nil))
        XCTAssertEqual(s.monthly, 80)
        XCTAssertEqual(s.monthlyUSD, 80)
        // Left over from a spell on AUD, with no field on screen to clear it in.
        let left = try XCTUnwrap(table.subscription(planKey: "max_5x", currency: "USD", override: nil, overrideUSD: 60))
        XCTAssertEqual(left.monthlyUSD, 100)
        let aud = try XCTUnwrap(table.subscription(planKey: "max_5x", currency: "AUD", override: 120, overrideUSD: nil))
        XCTAssertEqual(aud.monthlyUSD, 100, "an AUD figure is not a USD one")
    }

    @MainActor func testLaunchAtLoginIsAskedOnceAndASwitchCountsAsAnAnswer() throws {
        let space = try TestSpace()
        let fresh = Prefs(defaults: space.defaults)
        XCTAssertTrue(fresh.loginItemUnasked)
        fresh.declineLoginItem()
        XCTAssertFalse(fresh.loginItemUnasked)
        XCTAssertFalse(fresh.launchAtLogin)
        XCTAssertFalse(Prefs(defaults: space.defaults).loginItemUnasked, "remembered across launches")

        let other = try TestSpace()
        other.defaults.set(false, forKey: "launchAtLogin")
        XCTAssertFalse(Prefs(defaults: other.defaults).loginItemUnasked, "turned off in Settings is a no")
    }
}
