import Foundation
import XCTest
@testable import PWEAIBar

final class PrefsTests: XCTestCase {
    /// "Menu bar" notified like the other two and was the default. Now it means what it says, and
    /// nobody who was getting notifications stops getting them because of that.
    @MainActor func testNobodyLosesNotificationsWhenTheMenuBarStartsToMeanIt() throws {
        for saved in [nil, "menubar", "center"] as [String?] {
            let space = try TestSpace()
            if let saved { space.defaults.set(saved, forKey: "placement") }
            XCTAssertEqual(Prefs(defaults: space.defaults).placement, .center, saved ?? "never chosen")
        }
        let space = try TestSpace()
        let prefs = Prefs(defaults: space.defaults)
        prefs.placement = .menubar
        XCTAssertEqual(Prefs(defaults: space.defaults).placement, .menubar, "chosen after the change, and kept")
        XCTAssertFalse(prefs.placement.notifies)
        XCTAssertTrue(AlertPlacement.notch.notifies)
        XCTAssertTrue(AlertPlacement.center.notifies)
    }
}
