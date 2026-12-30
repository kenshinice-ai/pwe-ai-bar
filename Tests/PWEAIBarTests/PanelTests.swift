import AppKit
import SwiftUI
import XCTest
@testable import PWEAIBar

final class PanelTests: XCTestCase {
    override func setUp() { super.setUp(); Loc.language = .en }
    override func tearDown() { Loc.language = .en; super.tearDown() }

    @MainActor private func panel(_ state: String, _ space: TestSpace, mode: PanelMode = .standard,
                                  blocker: ClaudeProvider.Blocker? = nil,
                                  change: (inout Snapshot) -> Void = { _ in }) -> PanelView {
        let prefs = Prefs(defaults: space.defaults)
        prefs.panelMode = mode
        let store = Store()
        var (snap, why) = PanelDemo.snapshot(state)
        change(&snap)
        store.injectForTesting(snap, blocker: blocker ?? why)
        return PanelView(store: store, prefs: prefs, onTrophy: {}, onSettings: {}, onOpen: { _ in })
    }

    /// The second row is the same window at nine in the morning and at five.
    @MainActor func testRowsKeepTheirPlaceWhateverTheyRead() throws {
        let space = try TestSpace()
        let morning = panel("", space).rows(for: .claude).map(\.id)
        let evening = panel("", space) { snap in
            snap.windows = snap.windows.map { w in
                var w = w; w.percent = w.id == "session" ? 99 : 1; return w
            }
        }.rows(for: .claude).map(\.id)
        XCTAssertEqual(morning, ["session", "weekly_all", "weekly_scoped_fable", "context"])
        XCTAssertEqual(evening, morning)
    }

    /// What the reader has to do is said at the top with a button, and only there. What mends
    /// itself is one grey line, and never both.
    @MainActor func testEachBlockerIsSaidInExactlyOnePlace() throws {
        let space = try TestSpace()
        let soon = Date().addingTimeInterval(120)
        for (why, action) in [(.expired(nil), .openClaude), (.keychainRefused, .openClaude),
                              (.unauthorized, .signIn), (.forbidden, .signIn), (.credentialsChanged, .settings)]
            as [(ClaudeProvider.Blocker, PanelView.CTAAction)] {
            let p = panel("", space, blocker: why)
            XCTAssertEqual(p.fix?.action, action, "\(why)")
            XCTAssertNil(p.quietLine, "\(why) is said twice")
        }
        for why in [.network, .invalidResponse, .rateLimited(soon)] as [ClaudeProvider.Blocker] {
            let p = panel("", space, blocker: why)
            XCTAssertNil(p.fix, "\(why) needs nothing from the reader"); XCTAssertNotNil(p.quietLine)
            let empty = panel("off", space, blocker: why)
            XCTAssertNil(empty.quietLine, "the empty panel already says \(why)")
        }
        XCTAssertNil(panel("", space).fix); XCTAssertNil(panel("", space).quietLine)
    }

    @MainActor func testATokenTheReaderPastedIsMendedInSettings() throws {
        let space = try TestSpace()
        let p = panel("", space, blocker: .unauthorized) { $0.claudeDetails.source = .ownToken }
        XCTAssertEqual(p.fix?.action, .settings)
    }

    /// Codex alone is a complete setup: no headline about a program its owner never wanted.
    @MainActor func testSomebodyWithOnlyCodexIsNotToldToInstallClaudeFirst() throws {
        let space = try TestSpace()
        let codex = panel("signedout", space, blocker: .notInstalled)
        XCTAssertNil(codex.fix); XCTAssertNotNil(codex.quietLine)
        let nothing = panel("off", space, blocker: .notInstalled)
        XCTAssertEqual(nothing.fix?.action, .installClaude)
        XCTAssertEqual(panel("signedout", space).fix?.action, .signIn)
    }

    /// One time at the foot of the panel; a section speaks up only when that is not true of it.
    @MainActor func testTheAgeIsSaidOnceUnlessASectionIsOlder() throws {
        let space = try TestSpace()
        let now = panel("", space)
        XCTAssertEqual(now.freshness, "Updated 9s ago")
        XCTAssertNil(now.readingAge(.claude)); XCTAssertNil(now.readingAge(.codex))
        // A panel left alone for a quarter of an hour is old all over, and says so once.
        let resting = panel("", space) { snap in
            let back: TimeInterval = -900
            snap.updatedAt = snap.updatedAt.addingTimeInterval(back)
            snap.windows = snap.windows.map { w in var w = w; w.observedAt = w.observedAt.addingTimeInterval(back); return w }
        }
        XCTAssertNil(resting.readingAge(.codex)); XCTAssertEqual(resting.freshness, "Updated 15 min ago")
        let expired = panel("expired", space)
        XCTAssertEqual(expired.readingAge(.claude), "Old reading · 8 h ago")
        XCTAssertEqual(panel("expired", space, mode: .lean).freshness, "Old reading · 8 h ago",
                       "the compact panel has nowhere else to say it")
    }

    /// Claude Code's sentences, as 2.1.358 writes them, and everything else left alone.
    func testOnlyKnownSentencesAreReworded() {
        Loc.language = .zhHans
        for (raw, said) in [
            "Claude needs your permission to use Bash": "要用 Bash，等你批准",
            "Claude needs your permission to use mcp__github__create_issue": "要用 create_issue，等你批准",
            "Claude needs your permission to use AskUserQuestion": "有个问题要问你",
            "Claude needs your permission to use ExitPlanMode": "计划写好了，等你过目",
            "Claude Code needs your approval for the plan": "计划写好了，等你过目",
            "Claude is waiting for your input": "在等你说下一步",
        ] { XCTAssertEqual(HookProvider.readable(raw), said) }
        for raw in ["Claude needs your permission to use ", "Claude needs your permission to use a tool it has not named",
                    "Claude needs your permission to reply to comments on #12", "Deploy to production?", "要不要继续？"] {
            XCTAssertEqual(HookProvider.readable(raw), raw)
        }
    }

    /// Every state, every density, both languages, on a screen 800 points tall.
    @MainActor func testEveryStateFitsA13InchMac() throws {
        _ = NSApplication.shared
        for language in [Language.en, .zhHans] {
            Loc.language = language
            for state in ["", "waiting", "expired", "signedout", "off"] {
                for mode in PanelMode.allCases {
                    let space = try TestSpace()
                    var height: CGFloat = 0
                    var p = panel(state, space, mode: mode)
                    if state == "off" { p.prefs.tracked = [] }
                    p.prefs.updateChecks = false; p.prefs.declineLoginItem()
                    p.usableHeight = { 1334 }; p.onHeight = { height = $0 }
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Theme.panelWidth, height: 300),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
                    w.isReleasedWhenClosed = false
                    w.contentView = NSHostingView(rootView: p)
                    w.orderBack(nil)
                    for _ in 0..<10 { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
                    w.orderOut(nil)
                    XCTAssertGreaterThan(height, 90, "\(language) \(state) \(mode)")
                    XCTAssertLessThan(height, 768, "\(language) \(state) \(mode) has to scroll on an 800-point screen")
                }
            }
        }
    }
}
