import Foundation
import XCTest
@testable import PWEAIBar

@MainActor
final class PriceFeedTests: XCTestCase {
    /// The day the shipped table was checked, whichever that is: these must not go stale with it.
    private let shippedDay = Pricing.shipped._checked ?? ""
    private var now: Date { day(0).addingTimeInterval(43_200) }
    private func day(_ offset: Int) -> Date {
        ISO8601DateFormatter().date(from: shippedDay + "T00:00:00Z")!.addingTimeInterval(Double(offset) * 86_400)
    }
    private func named(_ offset: Int) -> String { String(ISO8601DateFormatter().string(from: day(offset)).prefix(10)) }
    private let ok = HTTPURLResponse(url: PriceFeed.address, statusCode: 200, httpVersion: nil, headerFields: nil)!

    /// The shipped table as the site would publish it, after `change`.
    private func table(checked: String? = nil, _ change: (inout Pricing) -> Void = { _ in }) throws -> Data {
        var p = Pricing.shipped
        p._checked = checked ?? shippedDay
        change(&p)
        return try JSONEncoder().encode(p)
    }

    private final class Site {
        var asked: [URLRequest] = []
        var answer: () throws -> (Data, URLResponse)
        init(_ answer: @escaping () throws -> (Data, URLResponse)) { self.answer = answer }
    }

    private func feed(_ space: TestSpace, _ site: Site) -> PriceFeed {
        PriceFeed(file: space.root.appendingPathComponent("prices.json"), defaults: space.defaults,
                  fetch: { r in site.asked.append(r); return try site.answer() })
    }

    func testANewModelIsPricedWithoutANewApp() async throws {
        let space = try TestSpace()
        let data = try table { $0.models["claude-opus-9"] = .init(input: 3, output: 15) }
        let site = Site { (data, self.ok) }
        let feed = feed(space, site)
        XCTAssertNil(feed.table.models["claude-opus-9"])
        let changed = await feed.refreshIfDue(consent: true, now: now)
        XCTAssertTrue(changed)
        XCTAssertEqual(feed.table.models["claude-opus-9"]?.input, 3)
        // And it is still there after a restart, with nothing asked.
        let again = self.feed(space, site)
        XCTAssertEqual(again.table.models["claude-opus-9"]?.output, 15)
        XCTAssertEqual(site.asked.count, 1)
    }

    /// The context percentage is measured with the same table. A file that leaves the sizes out
    /// changes prices and must not take the percentage off the panel.
    func testATableWithoutContextSizesKeepsTheOnesInTheApp() async throws {
        let space = try TestSpace()
        let data = try table { p in
            for name in p.models.keys { p.models[name]?.context = nil }
            p.models["claude-opus-5-6"]?.input = 3
        }
        let feed = feed(space, Site { (data, self.ok) })
        let changed = await feed.refreshIfDue(consent: true, now: now)
        XCTAssertTrue(changed)
        XCTAssertEqual(feed.table.models["claude-opus-5-6"]?.input, 3)
        XCTAssertEqual(feed.table.models["claude-opus-5-6"]?.context, 1_000_000)
    }

    func testNothingIsAskedWithTheSwitchOff() async throws {
        let space = try TestSpace()
        let site = Site { throw URLError(.badURL) }
        let changed = await feed(space, site).refreshIfDue(consent: false, now: now)
        XCTAssertFalse(changed)
        XCTAssertTrue(site.asked.isEmpty)
    }

    func testItAsksOnceADayAndSoonerOnlyWhenNothingAnswered() async throws {
        let space = try TestSpace()
        let data = try table()
        let site = Site { throw URLError(.notConnectedToInternet) }
        let feed = feed(space, site)
        _ = await feed.refreshIfDue(consent: true, now: now)
        _ = await feed.refreshIfDue(consent: true, now: now.addingTimeInterval(60))
        XCTAssertEqual(site.asked.count, 1, "offline: not again on the next sweep")
        site.answer = { (data, self.ok) }
        let back = now.addingTimeInterval(PriceFeed.retry)
        _ = await feed.refreshIfDue(consent: true, now: back)
        XCTAssertEqual(site.asked.count, 2)
        _ = await self.feed(space, site).refreshIfDue(consent: true, now: back.addingTimeInterval(PriceFeed.day - 1))
        XCTAssertEqual(site.asked.count, 2, "a restart does not ask again")
        _ = await feed.refreshIfDue(consent: true, now: back.addingTimeInterval(PriceFeed.day))
        XCTAssertEqual(site.asked.count, 3)
    }

    func testARefusalUsesUpTheDayAndChangesNothing() async throws {
        let space = try TestSpace()
        let data = try table { $0.models["claude-opus-9"] = .init(input: 3, output: 15) }
        let missing = HTTPURLResponse(url: PriceFeed.address, statusCode: 404, httpVersion: nil, headerFields: nil)!
        let site = Site { (data, missing) }
        let feed = feed(space, site)
        let changed = await feed.refreshIfDue(consent: true, now: now)
        XCTAssertFalse(changed)
        XCTAssertEqual(feed.table, Pricing.shipped)
        _ = await feed.refreshIfDue(consent: true, now: now.addingTimeInterval(7_200))
        XCTAssertEqual(site.asked.count, 1)
    }

    /// Settings lists what a request carries. The default User-Agent would add the system version.
    func testTheRequestCarriesTheNameAndVersionAndNothingElse() {
        let r = PriceFeed.request(version: "1.8.1")
        XCTAssertEqual(r.url?.absoluteString, "https://pwestudio.site/aibar/prices.json")
        XCTAssertEqual(r.allHTTPHeaderFields, ["User-Agent": "PWE AI Bar/1.8.1", "Accept": "application/json"])
        XCTAssertNil(r.httpBody)
    }

    func testATableThatCannotBeRightIsNotUsed() throws {
        func accepted(_ data: Data) -> Bool { PriceFeed.accept(data, over: .shipped, now: now) != nil }
        XCTAssertTrue(accepted(try table()))
        XCTAssertFalse(accepted(Data("<!doctype html>".utf8)), "a page instead of the file")
        XCTAssertFalse(accepted(try table(checked: named(-1))), "older than the one in the app")
        XCTAssertFalse(accepted(try table(checked: named(150))), "would outrank every later app")
        XCTAssertFalse(accepted(try table(checked: "tomorrow")))
        XCTAssertFalse(accepted(try table { $0.models["claude-opus-5-5"] = nil }), "history would drop to $0")
        XCTAssertFalse(accepted(try table { $0.models["claude-opus-5-5"]?.input = -4 }))
        XCTAssertFalse(accepted(try table { $0.models["claude-opus-5-5"]?.input = 0.000004 }), "per token")
        XCTAssertFalse(accepted(try table { $0.models["claude-opus-5-5"]?.cacheReadMultiple = 50 }))
        XCTAssertFalse(accepted(try table { $0.models["claude-opus-5-5"]?.context = 1 }), "every chat would read as full")
        XCTAssertFalse(accepted(try table { $0.subscriptions?.plans["max_20x"] = nil }))
        XCTAssertFalse(accepted(try table { $0.subscriptions?.plans["max_20x"]?.USD = 0 }))
    }
}
