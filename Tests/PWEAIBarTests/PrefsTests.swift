import Foundation
import XCTest
@testable import PWEAIBar

final class PrefsTests: XCTestCase {
    /// Where alerts land was one choice of three. It is two switches now, and nobody's answer
    /// changes on the way: "menu bar" meant silence only from 1.7.3, which marked it.
    @MainActor func testEveryOldAnswerAboutAlertsKeepsItsMeaning() throws {
        let cases: [(placement: String?, marked: Bool, notifies: Bool, notch: Bool)] = [
            (nil, false, true, false), ("menubar", false, true, false), ("center", false, true, false),
            ("notch", false, true, true),
            ("center", true, true, false), ("notch", true, true, true), ("menubar", true, false, false),
        ]
        for c in cases {
            let space = try TestSpace()
            if let placement = c.placement { space.defaults.set(placement, forKey: "placement") }
            if c.marked { space.defaults.set(true, forKey: "placementMeansIt") }
            let prefs = Prefs(defaults: space.defaults)
            XCTAssertEqual(prefs.notifies, c.notifies, "\(c)")
            XCTAssertEqual(prefs.notchDrops, c.notch, "\(c)")
        }
    }

    @MainActor func testTheNewSwitchesOutrankTheOldAnswer() throws {
        let space = try TestSpace()
        space.defaults.set("notch", forKey: "placement")
        let prefs = Prefs(defaults: space.defaults)
        prefs.notifies = false
        let again = Prefs(defaults: space.defaults)
        XCTAssertFalse(again.notifies)
        XCTAssertTrue(again.notchDrops, "the switch nobody touched still says what the old answer said")
        prefs.notchDrops = false
        XCTAssertFalse(Prefs(defaults: space.defaults).notchDrops)
    }

    /// The redesign moved controls and renamed them. What a person had set must read back the same.
    @MainActor func testNothingElseAPersonHadSetIsLost() throws {
        let space = try TestSpace(), d = space.defaults
        for (key, value) in ["menuBarMode": "compact", "panelMode": "full", "showRemaining": false, "sound": false,
                             "refreshInterval": "fiveMinutes", "tracked": ["claude", "cursor"], "menuBarProviders": ["claude"],
                             "language": "zh-Hans", "pushURL": "https://ntfy.sh/x", "claudeAutoRenew": true,
                             "updateChecks": true, "subscriptionCurrency": "AUD", "subscriptionMonthly": 150.0,
                             "subscriptionMonthlyUSD": 100.0] as [String: Any] { d.set(value, forKey: key) }
        let p = Prefs(defaults: d)
        XCTAssertEqual(p.menuBarMode, .compact); XCTAssertEqual(p.panelMode, .full)
        XCTAssertFalse(p.showRemaining); XCTAssertFalse(p.sound); XCTAssertEqual(p.refreshInterval, .fiveMinutes)
        XCTAssertEqual(p.tracked, ["claude", "cursor"])
        XCTAssertTrue(p.showsInMenuBar(.claude)); XCTAssertFalse(p.showsInMenuBar(.cursor))
        XCTAssertEqual(p.language, .zhHans); XCTAssertEqual(p.pushURL, "https://ntfy.sh/x")
        XCTAssertTrue(p.autoRenewClaude); XCTAssertEqual(p.updateChecks, true)
        XCTAssertEqual(p.subscriptionCurrency, "AUD")
        XCTAssertEqual(p.subscriptionMonthly, 150); XCTAssertEqual(p.subscriptionMonthlyUSD, 100)
    }
}
