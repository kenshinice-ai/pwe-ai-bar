import XCTest
@testable import PWEAIBar

/// Sparkle itself is not in a test build (`Updater` compiles to a stub without PWEBAR_SPARKLE),
/// so what is tested here is what this app decides before Sparkle is told anything: what the
/// old switch becomes, and which feeds a test may point the app at.
final class UpdaterTests: XCTestCase {

    // MARK: What the 1.6.x switch becomes

    /// Nobody asked, or asked and said no: Sparkle stays off and its install setting is left alone.
    func testWithoutAYesNothingChecks() {
        for consent in [nil, false] as [Bool?] {
            for knows in [false, true] {
                let plan = UpdateFeed.plan(consent: consent, sparkleKnows: knows)
                XCTAssertFalse(plan.checks, "consent \(String(describing: consent)) must not check")
                XCTAssertNil(plan.installs)
            }
        }
    }

    /// A yes given to "tell me when there is a new version" is not a yes to installing it. This
    /// fails if the migration ever turns automatic installs on for those readers.
    func testAYesGivenToTheReminderChecksButDoesNotInstall() {
        let plan = UpdateFeed.plan(consent: true, sparkleKnows: false)
        XCTAssertTrue(plan.checks)
        XCTAssertEqual(plan.installs, false)
    }

    /// Once Sparkle has a record, the install setting is the reader's: ticked in Sparkle's
    /// window or switched on in Settings. A later launch must not put it back.
    func testALaterLaunchLeavesTheInstallChoiceAlone() {
        let plan = UpdateFeed.plan(consent: true, sparkleKnows: true)
        XCTAssertTrue(plan.checks)
        XCTAssertNil(plan.installs)
    }

    // MARK: Which feed

    func testTheFeedIsTheToolsSitesAndHttps() {
        XCTAssertEqual(UpdateFeed.url.absoluteString, "https://pwestudio.site/updates/aibar.xml")
    }

    /// Another feed only for a test: https, or plain http on this Mac.
    func testATestFeedIsHttpsOrOnThisMac() {
        XCTAssertNil(UpdateFeed.override(environment: [:]))
        XCTAssertEqual(UpdateFeed.override(environment: ["PWE_UPDATE_FEED": "https://example.com/aibar.xml"]),
                       "https://example.com/aibar.xml")
        XCTAssertEqual(UpdateFeed.override(environment: ["PWE_UPDATE_FEED": " http://127.0.0.1:8123/aibar.xml "]),
                       "http://127.0.0.1:8123/aibar.xml")
        XCTAssertNil(UpdateFeed.override(environment: ["PWE_UPDATE_FEED": "http://example.com/aibar.xml"]))
        XCTAssertNil(UpdateFeed.override(environment: ["PWE_UPDATE_FEED": "file:///tmp/aibar.xml"]))
    }

    // MARK: The stub

    /// A test run, `swift run` and CI have no Sparkle: nothing starts and nothing is asked.
    @MainActor func testWithoutSparkleNothingStarts() throws {
        try XCTSkipIf(Updater.isBuilt, "this build links Sparkle")
        let space = try TestSpace()
        Updater.shared.start(consent: true, defaults: space.defaults)
        XCTAssertFalse(Updater.shared.isRunning)
        XCTAssertNil(Updater.shared.pending)
        XCTAssertNil(space.defaults.object(forKey: UpdateFeed.sparkleChecksKey))
    }

    // MARK: The old endpoint

    /// The reminder is gone from the app: `/app/check` stays on the site for 1.6.x copies only.
    /// The settings note says a check is one request for the feed; a second request anywhere in
    /// the sources would make that untrue.
    func testNothingAsksTheOldEndpoint() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/PWEAIBar")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            XCTAssertFalse(code.contains("app/check"), "\(file.lastPathComponent) still names the old endpoint")
        }
    }
}
