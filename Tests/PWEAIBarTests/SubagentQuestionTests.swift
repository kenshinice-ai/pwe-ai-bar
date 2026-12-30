import Foundation
import XCTest
@testable import PWEAIBar

/// A question that is still on screen while other work in the same session goes on and ends.
///
/// The rows, their order and the hook payloads are what Claude Code 2.1.358 produced on a Mac on
/// 2026-12-30 (isolated home, loopback API), cut down to the fields that are read. What it showed:
/// the notification does not say which call or which subagent is asking; a subagent's calls are in
/// a log of its own, with no `call-started` rows; and a subagent that ends in the background writes
/// to the main log, submits a prompt and ends a turn, all with the question still up.
final class SubagentQuestionTests: XCTestCase {
    /// Seconds are counted from a minute before the question, so 90 is well after it.
    /// Taken as each test begins. XCTest makes every test object before it runs the first one, so a
    /// constant here is as old as the whole run, and on a slow Mac 90 was no longer after the question.
    private var start = Date()

    override func setUp() { super.setUp(); start = Date().addingTimeInterval(-60) }

    private func stamp(_ seconds: Double) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: start.addingTimeInterval(seconds))
    }
    private func call(_ id: String, _ name: String = "Bash", at: Double = 0) -> String {
        #"{"type":"assistant","timestamp":"\#(stamp(at))","message":{"role":"assistant","content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{}}]}}"# + "\n"
    }
    private func result(_ id: String, at: Double = 90) -> String {
        #"{"type":"user","timestamp":"\#(stamp(at))","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]}}"# + "\n"
    }
    private func said(_ type: String, at: Double = 90) -> String {
        #"{"type":"\#(type)","timestamp":"\#(stamp(at))","message":{"role":"\#(type)","content":"text"}}"# + "\n"
    }
    private func started(_ id: String) -> String { #"{"type":"call-started","toolUseId":"\#(id)","name":"Bash"}"# + "\n" }

    /// One session: its log, its subagents' logs, the real hook script and the reader.
    private final class Session {
        let space: TestSpace, reader: HookEventReader, clock = TestClock(), log: URL
        init(_ main: String) throws {
            space = try TestSpace()
            log = try space.file("log/s.jsonl", main)
            clock.date = Date().addingTimeInterval(5)
            reader = HookEventReader(directory: space.root, now: { [clock] in clock.date })
        }
        func agent(_ name: String) -> URL { log.deletingPathExtension().appendingPathComponent("subagents/\(name).jsonl") }
        func write(_ rows: String, to url: URL) throws {
            let old = (try? Data(contentsOf: url)) ?? Data()
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (old + Data(rows.utf8)).write(to: url)
        }
        func hook(_ kind: String, _ fields: String = "", python: Bool = true) throws {
            // Without Python the script dates an event to the second, and two in one second are a tie.
            if !python { Thread.sleep(until: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.up) + 0.01)) }
            try HookTests.runHook(kind, #"{"session_id":"s","transcript_path":"\#(log.path)"\#(fields)}"#, in: space.root, python: python)
            clock.date = Date().addingTimeInterval(5)
        }
        func ask(python: Bool = true) throws {
            try hook("waiting", #","notification_type":"permission_prompt","message":"Claude needs your permission""#, python: python)
        }
        /// The end of the main turn, with these subagents still at work in the background.
        func stop(running: [String] = [], python: Bool = true) throws {
            let tasks = running.map { #"{"id":"\#($0)","type":"subagent","status":"running","description":"d \"quoted\"","agent_type":"general-purpose"}"# }
            try hook("finished", #","last_assistant_message":"m","background_tasks":[\#(tasks.joined(separator: ","))]"#, python: python)
        }
        /// The question as the reader saved it.
        func saved() throws -> AgentEvent? {
            try JSONDecoder().decode([String: AgentEvent].self, from: Data(contentsOf: space.root.appendingPathComponent("event-state.json")))["s"]
        }
        func state() async -> [AgentEvent.Kind] { await reader.events().map(\.kind) }
    }

    /// The default: both subagents are in the background, and the main log has nothing open.
    func testAnotherBackgroundSubagentEndingIsNotAnAnswer() async throws {
        let s = try Session(call("t1", "Agent") + result("t1", at: 0) + call("t2", "Agent") + result("t2", at: 0) + said("assistant", at: 0))
        try s.write(call("asks", at: 1), to: s.agent("agent-a"))
        try s.write(said("user", at: 1), to: s.agent("agent-b"))
        try s.ask()
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(said("assistant"), to: s.agent("agent-b"))
        try s.write(said("user") + said("assistant"), to: s.log)
        state = await s.state()
        XCTAssertEqual(state, [.waiting], "the other one ended; the question is still on screen")
        try s.write(result("asks"), to: s.agent("agent-a"))
        state = await s.state()
        XCTAssertEqual(state, [.answered])
    }

    /// What Claude Code sends when a background subagent ends: a prompt nobody typed, then a Stop.
    func testTheHooksABackgroundSubagentFiresAreNotAnAnswer() async throws {
        for python in [true, false] {
            let s = try Session(call("t1", "Agent") + result("t1", at: 0) + said("assistant", at: 0))
            try s.write(call("asks", at: 1), to: s.agent("agent-a"))
            try s.ask(python: python)
            _ = await s.state()
            try s.hook("answered", #","prompt":"<task-notification>\n<task-id>b</task-id>""#, python: python)
            var state = await s.state()
            XCTAssertEqual(state, [.waiting], "nobody typed that, python: \(python)")
            try s.stop(running: ["b", "a"], python: python)
            state = await s.state()
            XCTAssertEqual(state, [.waiting], "the main turn ended, the question did not, python: \(python)")
            try s.hook("answered", #","prompt":"why \"prompt\":\"<task-notification> is in my log""#, python: python)
            state = await s.state()
            XCTAssertEqual(state, [.answered], "a person typing still counts, python: \(python)")
        }
    }

    /// All of it read in one go, as when the app was not running: files are named at random.
    func testTheOrderIsTheOrderThingsHappenedIn() async throws {
        for _ in 0..<6 {
            let s = try Session(call("t1", "Agent") + result("t1", at: 0))
            try s.write(call("asks", at: 1), to: s.agent("agent-a"))
            try s.ask(); try s.stop(running: ["a"])
            let state = await s.state()
            XCTAssertEqual(state, [.waiting])
        }
    }

    func testAStopStillEndsAWaitThatIsNotASubagents() async throws {
        let s = try Session(call("asks"))
        try s.ask()
        _ = await s.state()
        try s.write(started("asks") + result("asks") + said("assistant"), to: s.log)
        try s.stop()
        let state = await s.state()
        XCTAssertEqual(state, [.finished])
    }

    /// The subagent had a call open and is gone, or is at work and had nothing open: neither asks.
    func testOnlyASubagentStillAtWorkOutlastsTheTurn() async throws {
        for (python, running) in [(true, []), (false, []), (true, ["busy"]), (false, ["busy"])] {
            let s = try Session(call("asks"))
            try s.write(call("dead", at: 1), to: s.agent("agent-a"))
            try s.write(call("reads", at: 1) + result("reads", at: 2), to: s.agent("agent-busy"))
            try s.ask(python: python)
            _ = await s.state()
            try s.write(started("asks") + result("asks") + said("assistant"), to: s.log)
            try s.stop(running: running, python: python)
            let state = await s.state()
            XCTAssertEqual(state, [.finished], "python: \(python), running: \(running)")
        }
    }

    /// Bash asks while a subagent the session waits for is at work: allowing it shows at once.
    func testAForegroundSubagentDoesNotHoldUpAnApproval() async throws {
        let s = try Session(call("asks") + call("t1", "Agent"))
        try s.write(said("user", at: 1), to: s.agent("agent-a"))
        try s.ask()
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(started("asks"), to: s.log)
        state = await s.state()
        XCTAssertEqual(state, [.answered])
    }

    /// A form comes from inside a call that has started, so its end is the sign, not another's.
    func testAFormIsNotAnsweredByAnotherCall() async throws {
        let s = try Session(call("form", "mcp__x__y") + started("form") + call("other", "Read"))
        try s.ask()
        try s.write(result("other"), to: s.log)
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(result("form"), to: s.log)
        state = await s.state()
        XCTAssertEqual(state, [.answered])
    }

    /// Subagents the session waits for: their calls are open in the main log until they end.
    func testOneOfTwoForegroundSubagentsEndingIsNotAnAnswer() async throws {
        let s = try Session(call("t1", "Agent") + call("t2", "Agent"))
        try s.write(call("asks", at: 1), to: s.agent("agent-a"))
        try s.ask()
        try s.write(result("t2"), to: s.log)
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(result("asks"), to: s.agent("agent-a"))
        state = await s.state()
        XCTAssertEqual(state, [.answered], "approved, and long before the subagent itself ends")
    }

    /// The same where the subagents' logs cannot be found: late, and never early.
    func testForegroundSubagentsWithoutTheirLogs() async throws {
        let s = try Session(call("t1", "Agent") + call("t2", "Agent"))
        try s.ask()
        try s.write(result("t2"), to: s.log)
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(result("t1"), to: s.log)
        state = await s.state()
        XCTAssertEqual(state, [.answered])
    }

    /// Read, WebFetch and most others never write a `call-started` row, so one that ends looks
    /// exactly like one that was approved and ended.
    func testAParallelCallWithoutAStartRowEndingIsNotAnAnswer() async throws {
        for other in ["Read", "WebFetch", "mcp__x__y"] {
            let s = try Session(call("asks") + call("other", other))
            try s.ask()
            try s.write(result("other"), to: s.log)
            var state = await s.state()
            XCTAssertEqual(state, [.waiting], other)
            try s.write(started("asks"), to: s.log)
            state = await s.state()
            XCTAssertEqual(state, [.answered], other)
        }
        // The question is the one that never writes a start row: nothing to go on until both end.
        let s = try Session(call("asks", "WebFetch") + call("other", "Read"))
        try s.ask()
        try s.write(result("other"), to: s.log)
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(result("asks"), to: s.log)
        state = await s.state()
        XCTAssertEqual(state, [.answered])
    }

    /// Two calls at once inside one subagent, and one inside another.
    func testParallelCallsInsideSubagents() async throws {
        let s = try Session(call("t1", "Agent") + result("t1", at: 0))
        try s.write(call("asks", at: 1) + call("reads", "Read", at: 1), to: s.agent("agent-a"))
        try s.write(call("far", "WebFetch", at: 1), to: s.agent("workflows/w/agent-c"))
        try s.ask()
        try s.write(result("reads"), to: s.agent("agent-a"))
        try s.write(result("far"), to: s.agent("workflows/w/agent-c"))
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        try s.write(result("asks"), to: s.agent("agent-a"))
        state = await s.state()
        XCTAssertEqual(state, [.answered])
    }

    /// The logs grow a little at a time while the app looks: rows arrive one by one and cut in half,
    /// and a subagent's log can turn up late. Every look has to agree with reading it all afresh.
    func testLogsThatGrowInStagesReadTheSameAsWholeOnes() async throws {
        let main = call("asks") + call("t1", "Agent")
        let s = try Session(main)
        try s.write(call("sub", at: 1), to: s.agent("agent-a"))
        try s.ask()
        var state = await s.state()
        XCTAssertEqual(state, [.waiting])
        let asked = try XCTUnwrap(try s.saved()).at
        let last = result("sub")
        let steps: [(String, URL)] = [
            (call("next", at: 80), s.agent("agent-b")), (said("assistant"), s.log),
            (String(started("asks").prefix(20)), s.log), (String(started("asks").dropFirst(20)), s.log),
            (result("next"), s.agent("agent-b")), (call("late", at: 2), s.agent("workflows/w/agent-c")),
            (String(last.prefix(60)), s.agent("agent-a")), (String(last.dropFirst(60)), s.agent("agent-a")),
            (said("assistant"), s.agent("agent-a")), (result("late"), s.agent("workflows/w/agent-c")),
        ]
        for (index, step) in steps.enumerated() {
            try s.write(step.0, to: step.1)
            state = await s.state()
            let whole = SessionLog.answered(s.log, since: main.utf8.count, at: asked)
            XCTAssertEqual(whole, index == steps.count - 1, "step \(index)")
            XCTAssertEqual(state, [whole ? .answered : .waiting], "step \(index)")
        }
    }

    /// A subagent killed long ago left its last call open. It is not what is being asked now.
    func testASubagentThatDiedEarlierHoldsNothingUp() async throws {
        let s = try Session(call("asks"))
        try s.write(call("dead", at: -90_000), to: s.agent("agent-old"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90_000)],
                                              ofItemAtPath: s.agent("agent-old").path)
        try s.ask()
        try s.write(result("asks"), to: s.log)
        let state = await s.state()
        XCTAssertEqual(state, [.answered])
    }
}
