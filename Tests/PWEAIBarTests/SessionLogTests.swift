import Foundation
import XCTest
@testable import PWEAIBar

/// Rows as Claude Code 2.1.358 wrote them on 2026-12-29, cut down to the fields that are read.
final class SessionLogTests: XCTestCase {
    private func call(_ id: String, _ name: String = "Bash") -> String {
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{"command":"x"}}]}}"# + "\n"
    }
    private func started(_ id: String) -> String { #"{"type":"call-started","toolUseId":"\#(id)","name":"Bash"}"# + "\n" }
    private func declined(_ id: String) -> String { #"{"type":"declined-call","call":{"id":"\#(id)","name":"Bash"}}"# + "\n" }
    private func result(_ id: String) -> String {
        #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]}}"# + "\n"
    }

    private func answered(_ before: String, _ after: String) throws -> Bool {
        let space = try TestSpace()
        let log = try space.file("s.jsonl", before + after)
        return SessionLog.answered(log, since: before.utf8.count)
    }

    func testAllowingOrRefusingTheCallIsAnAnswer() throws {
        XCTAssertFalse(try answered(call("a"), ""), "nothing written, nobody has answered")
        XCTAssertTrue(try answered(call("a"), started("a")))
        XCTAssertTrue(try answered(call("a"), declined("a")))
        XCTAssertTrue(try answered(call("a"), result("a")), "older Claude Code writes only this")
        XCTAssertFalse(try answered(call("a"), #"{"type":"call-started","toolUseId":"#), "a row still being written")
    }

    /// Two calls at once: one ran without asking, the other is the question.
    func testAnotherCallFinishingIsNotAnAnswer() throws {
        let before = call("quick") + call("asks") + started("quick")
        XCTAssertFalse(try answered(before, result("quick")))
        XCTAssertFalse(try answered(before, #"{"type":"system","subtype":"note"}"# + "\n"))
        XCTAssertTrue(try answered(before, result("quick") + started("asks")))
    }

    /// A question that is not about a call that has yet to start: a form an MCP server put up from
    /// inside one. That call ending means it was filled in or closed.
    func testAFormIsAnsweredWhenTheCallItCameFromEnds() throws {
        let before = call("mcp", "mcp__server__tool") + started("mcp")
        XCTAssertFalse(try answered(before, #"{"type":"system","subtype":"note"}"# + "\n"))
        XCTAssertTrue(try answered(before, result("mcp")))
    }

    func testOnlyALogIsRead() throws {
        let space = try TestSpace()
        let other = try space.file("s.txt", call("a") + started("a"))
        XCTAssertFalse(SessionLog.answered(other, since: 1))
        XCTAssertFalse(SessionLog.answered(space.root.appendingPathComponent("absent.jsonl"), since: 0))
    }

    /// The whole path: the real script, the reader, and a log that grows once the prompt is allowed.
    func testApprovingAPromptEndsTheWaitWithoutANewPrompt() async throws {
        for python in [true, false] {
            let space = try TestSpace()
            let log = try space.file("log/s.jsonl", call("a"))
            try HookTests.runHook("waiting", #"{"session_id":"s","notification_type":"permission_prompt","message":"m","transcript_path":"\#(log.path)"}"#,
                                  in: space.root, python: python)
            let clock = TestClock(); clock.date = Date().addingTimeInterval(5)
            let reader = HookEventReader(directory: space.root, now: { clock.date })
            var events = await reader.events()
            XCTAssertEqual(events.map(\.kind), [.waiting])
            XCTAssertEqual(events.first?.transcriptSize, call("a").utf8.count)

            let handle = try FileHandle(forWritingTo: log)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(started("a").utf8))
            try handle.close()
            events = await reader.events()
            XCTAssertEqual(events.map(\.kind), [.answered], "python: \(python)")

            // The answer is durable, and the next question in the same session still gets through.
            let restarted = HookEventReader(directory: space.root, now: { clock.date })
            events = await restarted.events()
            XCTAssertEqual(events.map(\.kind), [.answered])
            try HookTests.runHook("waiting", #"{"session_id":"s","notification_type":"permission_prompt","message":"m"}"#,
                                  in: space.root, python: true)
            clock.date.addTimeInterval(5)
            events = await restarted.events()
            XCTAssertEqual(events.map(\.kind), [.waiting])
        }
    }
}
