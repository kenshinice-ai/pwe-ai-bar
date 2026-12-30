import AppKit
import SwiftUI
import XCTest
@testable import PWEAIBar

/// The window and its four pages, measured the way a person would see them: the real window, laid
/// out, on a stated screen.
final class SettingsWindowTests: XCTestCase {
    override func tearDown() { Loc.language = .en; super.tearDown() }
    private func pump(_ n: Int) { for _ in 0..<n { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) } }

    @MainActor private func open(_ space: TestSpace, _ prefs: Prefs, state: String, tab: SettingsTab,
                                 screen: CGFloat, heights: @escaping (CGFloat) -> Void) -> SettingsWindow {
        let store = Store()
        let (snap, blocker) = SettingsDemo.snapshot(state)
        store.injectForTesting(snap, blocker: blocker)
        return SettingsWindow(
            prefs: prefs,
            model: { SettingsDemo.model(state, tab: tab, notch: true, defaults: space.defaults) },
            view: { model, onHeight in
                SettingsView(model: model, store: store, prefs: prefs, updates: .shared, usableHeight: { screen },
                             onHeight: { heights($0); onHeight($0) })
            })
    }

    /// The point of four pages: each is read whole. 800 pt is a 13-inch MacBook Air with its Dock.
    @MainActor func testEveryPageFitsASmallLaptopInBothLanguagesWithoutScrolling() throws {
        _ = NSApplication.shared
        for language in [Language.en, .zhHans] {
            for state in ["", "expired", "signedout"] {
                let space = try TestSpace(), prefs = Prefs(defaults: space.defaults)
                prefs.language = language
                var asked: [CGFloat] = []
                let settings = open(space, prefs, state: state, tab: .general, screen: 800) { asked.append($0) }
                var tall: [String] = []
                for tab in SettingsTab.allCases {
                    settings.show(tab)
                    pump(20)
                    let w = try XCTUnwrap(settings.window)
                    let room = w.contentLayoutRect.height, want = try XCTUnwrap(asked.last)
                    tall.append("\(tab.rawValue) \(Int(want))")
                    XCTAssertEqual(room, want, accuracy: 1, "\(language) \(tab): the window is the height the page asked for")
                    XCTAssertGreaterThan(want, 150, "\(tab) is a page, not a bare title bar")
                    XCTAssertLessThan(want, SettingsView.ceiling(usableHeight: 800), "\(language) \(tab) has to scroll")
                    XCTAssertEqual(w.title, tab.title)
                    XCTAssertEqual(w.toolbar?.selectedItemIdentifier?.rawValue, tab.rawValue)
                }
                print("  settings \(language.rawValue) \(state.isEmpty ? "normal" : state): \(tall.joined(separator: ", "))")
                settings.window?.close()
            }
        }
    }

    /// On a screen too small for a page the rest stays reachable, and the window stays on the screen.
    @MainActor func testAPageTallerThanTheScreenAsksForTheScreen() throws {
        _ = NSApplication.shared
        let space = try TestSpace(), prefs = Prefs(defaults: space.defaults)
        prefs.tracked = Set(Provider.allCases.map(\.rawValue))
        var asked: [CGFloat] = []
        let settings = open(space, prefs, state: "", tab: .tools, screen: 500) { asked.append($0) }
        settings.show(); pump(20)
        XCTAssertEqual(asked.last ?? 0, SettingsView.ceiling(usableHeight: 500), accuracy: 0.5)
        settings.window?.close()
    }

    @MainActor func testItOpensOnTheLastPageAndClosingLetsItGo() throws {
        _ = NSApplication.shared
        let space = try TestSpace(), prefs = Prefs(defaults: space.defaults)
        XCTAssertEqual(SettingsModel(actions: .init(hookState: { .absent }), defaults: space.defaults).tab, .general)
        let settings = open(space, prefs, state: "", tab: .general, screen: 900) { _ in }
        settings.show(.alerts); pump(5)
        XCTAssertEqual(SettingsModel(actions: .init(hookState: { .absent }), defaults: space.defaults).tab, .alerts)
        prefs.language = .zhHans; pump(5)
        XCTAssertEqual(settings.window?.title, "提醒", "the title follows the language without reopening")
        XCTAssertEqual(settings.window?.toolbar?.items.map(\.label), ["通用", "显示", "提醒", "工具"])
        settings.window?.close(); pump(3)
        XCTAssertNil(settings.window, "a closed window must not go on drawing its preview")
    }
}

final class SettingsModelTests: XCTestCase {
    override func setUp() { super.setUp(); Loc.language = .en }

    @MainActor func testAHookChangeThatFailsLeavesTheSwitchWhereItWas() throws {
        let space = try TestSpace()
        var works = false, state = HookState.absent
        let model = SettingsModel(actions: .init(installHooks: { if works { state = .installed }; return works },
                                                 removeHooks: { if works { state = .absent }; return works },
                                                 hookState: { state }), defaults: space.defaults)
        model.setHooks(true)
        XCTAssertEqual(model.hooks, .absent); XCTAssertTrue(model.hooksRefused, "and says so")
        works = true
        model.setHooks(true)
        XCTAssertEqual(model.hooks, .installed); XCTAssertFalse(model.hooksRefused)
        works = false
        model.setHooks(false)
        XCTAssertEqual(model.hooks, .installed); XCTAssertTrue(model.hooksRefused)
    }

    /// A tool that is not here and not switched on has no switch; one that is switched on always
    /// has, or there would be no way to switch it off.
    @MainActor func testOnlyToolsThatAreHereOrOnAreListed() {
        let found: [Provider: Detected] = [.claude: .signedIn, .codex: .absent, .cursor: .signedIn, .grok: .absent,
                                           .devin: .absent, .copilot: .absent, .antigravity: .absent]
        let split = ToolsPage.split(detected: found, tracks: { $0 == .claude || $0 == .grok })
        XCTAssertEqual(split.listed, [.claude, .cursor, .grok])
        XCTAssertEqual(split.missing, [.codex, .antigravity, .copilot, .devin])
        let early = ToolsPage.split(detected: nil, tracks: { $0 == .claude })
        XCTAssertEqual(early.listed, [.claude]); XCTAssertTrue(early.missing.isEmpty, "nothing is missing until somebody has looked")
    }

    @MainActor func testMissingToolsAreListedTheWayEachLanguageWritesThem() {
        XCTAssertEqual(ToolsPage.list(["Devin", "Grok"]), "Devin and Grok")
        Loc.language = .zhHans; defer { Loc.language = .en }
        XCTAssertEqual(ToolsPage.list(["Antigravity", "Devin", "Grok"]), "Antigravity、Devin 和 Grok")
        XCTAssertEqual(ToolsPage.list(["Grok"]), "Grok")
    }

    /// The button beside Claude Code is only there when it would help, and is the one that would.
    func testClaudesLineAndItsButton() {
        let now = Date()
        var details = ClaudeProvider.Details()
        func line(_ b: ClaudeProvider.Blocker, tracked: Bool = true, renews: Bool = false) -> ToolStatus {
            .claude(tracked: tracked, blocker: b, details: details, renews: renews, now: now)
        }
        XCTAssertEqual(line(.none).text, "Reading…", "nothing has come back yet, so nothing is claimed")
        details.lastSuccessAt = now.addingTimeInterval(-9); details.source = .claudeKeychain
        XCTAssertEqual(line(.none), .init(text: "Signed in · read 9s ago"))
        XCTAssertEqual(line(.expired(nil)).fix, .openClaude)
        XCTAssertNotEqual(line(.expired(nil)).text, line(.expired(nil), renews: true).text)
        XCTAssertEqual(line(.keychainRefused).fix, .openClaude)
        XCTAssertEqual(line(.notLoggedIn).fix, .signIn); XCTAssertEqual(line(.unauthorized).fix, .signIn)
        XCTAssertEqual(line(.notInstalled).fix, .installClaude)
        XCTAssertNil(line(.network).fix); XCTAssertNil(line(.rateLimited(now.addingTimeInterval(90))).fix)
        XCTAssertEqual(line(.expired(nil), tracked: false), .init(text: "Off, not read"))
        details.source = .ownToken
        XCTAssertNil(line(.unauthorized).fix, "signing in does not mend a token the reader pasted")
    }
}
