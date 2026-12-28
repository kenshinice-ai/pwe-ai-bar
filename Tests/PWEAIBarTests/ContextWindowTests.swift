import Foundation
import XCTest
@testable import PWEAIBar

/// What the context reading divides by. Checked against Claude Code's documentation on 2026-12-29.
final class ContextWindowTests: XCTestCase {

    private func shipped() throws -> Pricing {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Pricing.self, from: Data(contentsOf:
            root.appendingPathComponent("Sources/PWEAIBar/Resources/pricing.json")))
    }

    private func window(_ model: String, _ tokens: Int = 50_000, settings: String? = nil) throws -> Int? {
        Transcript.contextWindow(model, tokens: tokens, pricing: try shipped(), settings: settings.map { Data($0.utf8) })
    }

    func testEveryClaudeModelInTheTableHasAWindow() throws {
        for (name, rate) in try shipped().models where name.hasPrefix("claude") {
            XCTAssertNotNil(rate.context, name)
        }
    }

    func testAMillionTokenModelIsMeasuredAgainstWhereItCompacts() throws {
        for model in ["claude-opus-5-6", "claude-sonnet-5-6", "claude-fable-5-2", "claude-haiku-5-5",
                      "claude-opus-4-7", "claude-opus-5-5[1m]"] {
            XCTAssertEqual(try window(model), 400_000, model)
        }
        XCTAssertEqual(try window("claude-haiku-4-5-20251001"), 200_000)
        XCTAssertEqual(try window("claude-opus-4-6"), 200_000)
        XCTAssertEqual(try window("claude-sonnet-4-6"), 200_000)
    }

    /// Picked with `[1m]`, which the log does not record, or resumed past the default.
    func testAConversationPastASizeIsMeasuredAgainstTheNext() throws {
        XCTAssertEqual(try window("claude-opus-4-6", 200_001), 1_000_000)
        XCTAssertEqual(try window("claude-opus-5-6", 400_000), 400_000)
        XCTAssertEqual(try window("claude-opus-5-6", 400_001), 1_000_000)
    }

    func testAModelNobodyKnowsShowsNothing() throws {
        XCTAssertNil(try window("claude-something-9"))
        XCTAssertNil(try window("gpt-6.1-sol"))
    }

    func testTheReadersOwnSizeWins() throws {
        XCTAssertEqual(try window("claude-opus-5-6", settings: #"{"autoCompactWindow":1000000}"#), 1_000_000)
        let own = #"{"autoCompactWindow":300000,"modelSettings":{"claude-opus-5-6":{"autoCompactWindow":500000}}}"#
        XCTAssertEqual(try window("claude-opus-5-6", settings: own), 500_000)
        XCTAssertEqual(try window("claude-sonnet-5-6", settings: own), 300_000)
        let env = #"{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"250k"},"autoCompactWindow":300000}"#
        XCTAssertEqual(try window("claude-opus-5-6", settings: env), 250_000)
        XCTAssertEqual(try window("claude-opus-4-6", settings: #"{"autoCompactWindow":1000000}"#), 200_000,
                       "capped at what the model runs at")
        XCTAssertEqual(try window("claude-opus-5-6", settings: #"{"env":{"CLAUDE_CODE_DISABLE_1M_CONTEXT":"1"}}"#), 200_000)
        for odd in ["", "[]", #"{"autoCompactWindow":"auto"}"#, #"{"autoCompactWindow":-1}"#, #"{"env":[]}"#] {
            XCTAssertEqual(try window("claude-opus-5-6", settings: odd), 400_000, odd)
        }
    }

    func testAnOlderPriceListKeepsTheShippedSizes() throws {
        let mine = Pricing(models: ["claude-opus-5-6": .init(input: 1, output: 2), "mine": .init(input: 1, output: 2)],
                           subscriptionMonthlyUSD: 20)
        let filled = mine.fillingContexts(from: try shipped())
        XCTAssertEqual(filled.models["claude-opus-5-6"]?.context, 1_000_000)
        XCTAssertEqual(filled.models["claude-opus-5-6"]?.input, 1)
        XCTAssertEqual(filled.models.count, 2)
        XCTAssertNil(filled.models["mine"]?.context)
    }
}
