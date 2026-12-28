import Foundation
import Security
import XCTest
@testable import PWEAIBar

final class CredentialTests: XCTestCase {

    /// Pinned: these assert on copy that is localised now, and `.system` would follow whatever
    /// language the machine running the tests uses.
    override func setUp() { super.setUp(); Loc.language = .en }
    func testUpdateFailureNeverDeletesOrAdds() throws {
        let space = try TestSpace()
        var adds = 0; var deletes = 0
        let operations = Credentials.Operations(update: { _, _ in errSecAuthFailed },
            add: { _ in adds += 1; return errSecSuccess }, delete: { _ in deletes += 1; return errSecSuccess })
        XCTAssertEqual(Credentials.storeOwnToken("synthetic", operations: operations, defaults: space.defaults), .failed(errSecAuthFailed))
        XCTAssertEqual(adds, 0); XCTAssertEqual(deletes, 0)
    }

    func testInsertOnlyWhenMissingAndDeleteFailuresSurface() throws {
        let space = try TestSpace()
        var adds = 0
        let operations = Credentials.Operations(update: { _, _ in errSecItemNotFound },
            add: { _ in adds += 1; return errSecNotAvailable }, delete: { _ in errSecAuthFailed })
        XCTAssertEqual(Credentials.storeOwnToken("synthetic", operations: operations, defaults: space.defaults), .failed(errSecNotAvailable))
        XCTAssertEqual(adds, 1)
        XCTAssertEqual(Credentials.storeOwnToken("", operations: operations, defaults: space.defaults), .failed(errSecAuthFailed))
        var absent = operations; absent.delete = { _ in errSecItemNotFound }
        XCTAssertEqual(Credentials.storeOwnToken("", operations: absent, defaults: space.defaults), .cleared)
        var update = operations; update.update = { _, _ in errSecSuccess }
        XCTAssertEqual(Credentials.storeOwnToken("replacement", operations: update, defaults: space.defaults), .saved)
        XCTAssertEqual(adds, 1)
    }

    @MainActor func testEditorWaitsForResultAndPreservesStateOnFailure() async {
        let editor = TokenEditor(hasToken: true)
        let failed = await editor.submit("synthetic") { _ in
            XCTAssertTrue(editor.isSaving)
            XCTAssertFalse(editor.message.contains("已保存"))
            return .failed(errSecAuthFailed)
        }
        XCTAssertFalse(failed); XCTAssertTrue(editor.hasToken); XCTAssertFalse(editor.isSaving)
        XCTAssertTrue(editor.message.contains("failed"), editor.message)
        _ = await editor.submit("") { _ in .cleared }
        XCTAssertFalse(editor.hasToken)
        _ = await editor.submit("synthetic") { _ in .saved(.unauthorized) }
        XCTAssertTrue(editor.hasToken)
        XCTAssertTrue(editor.message.contains("no longer valid"), editor.message)
    }

    func testUnauthorizedDoesNotRetrySameTokenAndReplacementRecovers() async throws {
        for status in [401, 403] {
            let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
            let http = HTTPStub([(status, "{}", [:]), (200, "{\"five_hour\":{\"utilization\":20}}", [:])])
            let p = provider(space, clock: clock, credential: credential, http: http)
            let reading = await p.windows()
            XCTAssertTrue(reading.stale)
            let blocker = await p.blocker
            XCTAssertEqual(blocker, status == 401 ? .unauthorized : .forbidden)
            clock.date.addTimeInterval(status == 401 ? 3600 : 240)
            _ = await p.windows()
            let count = await http.count; XCTAssertEqual(count, 1)
            let result = await p.useOwnToken("  replacement-synthetic  ")
            XCTAssertEqual(result, .saved(.none)); XCTAssertEqual(credential.value, "replacement-synthetic")
            let recovered = await p.windows()
            XCTAssertEqual(recovered.windows.first?.percent, 20); XCTAssertFalse(recovered.stale)
        }
    }

    func testRefreshPutsARejectedTokenToTheServerAgain() async throws {
        for status in [401, 403] {
            let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
            let http = HTTPStub([(status, "{}", [:]), (200, "{\"five_hour\":{\"utilization\":20}}", [:])])
            let p = provider(space, clock: clock, credential: credential, http: http)
            _ = await p.windows()
            clock.date.addTimeInterval(5)
            _ = await p.windows(force: true)
            var count = await http.count; XCTAssertEqual(count, 1, "a turn landing is not a person asking")
            let reading = await p.windows(asked: true)
            count = await http.count; XCTAssertEqual(count, 2)
            XCTAssertEqual(reading.windows.first?.percent, 20)
            let blocker = await p.blocker; XCTAssertEqual(blocker, .none)
        }
    }

    /// Two hours behind something that answers 403: asked at the start, then after 5, 15 and 60
    /// minutes, whatever the sweep's own pace.
    func testAForbiddenAnswerIsTriedAgainAndLessAndLess() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let http = HTTPStub(Array(repeating: (403, "{}", [:]), count: 20))
        let p = provider(space, clock: clock, credential: credential, http: http)
        for _ in 0..<360 { _ = await p.windows(); clock.date.addTimeInterval(20) }
        let count = await http.count; XCTAssertEqual(count, 4)
    }

    func testStorageFailureDoesNotInvalidateExistingObservation() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let http = HTTPStub([(200, "{\"five_hour\":{\"utilization\":20}}", [:])])
        let p = provider(space, clock: clock, credential: credential, http: http)
        _ = await p.windows()
        credential.result = .failed(errSecAuthFailed)
        let result = await p.useOwnToken("replacement")
        XCTAssertEqual(result, .failed(errSecAuthFailed)); XCTAssertEqual(credential.value, "synthetic-test-token")
        let rows = await p.windows()
        XCTAssertEqual(rows.windows.first?.percent, 20)
        let count = await http.count; XCTAssertEqual(count, 1)
    }

    /// Claude Code's credential is the one the CLI keeps renewed. A token the user pasted in months
    /// ago is the fallback for machines without the CLI, not the preferred source.
    func testClaudeCodeCredentialWinsAndOwnTokenIsTheFallback() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        credential.claudeCode = "from-claude-code"
        let http = HTTPStub([(200, "{\"five_hour\":{\"utilization\":11}}", [:]),
                             (200, "{\"five_hour\":{\"utilization\":12}}", [:])])
        let p = provider(space, clock: clock, credential: credential, http: http)
        let live = await p.windows(); XCTAssertFalse(live.stale)
        let source = await p.source; XCTAssertEqual(source, .claudeKeychain)
        XCTAssertGreaterThan(credential.claudeCodeReads, 0)

        credential.claudeCode = nil
        clock.date.addTimeInterval(3600)
        let fallback = provider(space, clock: clock, credential: credential, http: http)
        let second = await fallback.windows(); XCTAssertFalse(second.stale)
        let fallbackSource = await fallback.source; XCTAssertEqual(fallbackSource, .ownToken)
    }

    /// `security -w` hands back hex when the stored bytes are not printable text, and a token
    /// whose recorded scopes exclude profile access cannot read usage however valid it looks.
    func testCredentialParsingCoversHexScopesAndExpiry() {
        let json = #"{"claudeAiOauth":{"accessToken":"abc","expiresAt":1800000000000,"scopes":["user:profile"]}}"#
        let plain = Credentials.parse(json, source: .claudeKeychain)
        XCTAssertEqual(plain?.value, "abc")
        XCTAssertEqual(plain?.expiresAt, Date(timeIntervalSince1970: 1_800_000_000))

        let hex = json.utf8.map { String(format: "%02X", $0) }.joined()
        XCTAssertEqual(Credentials.parse(hex, source: .claudeKeychain)?.value, "abc")

        XCTAssertNil(Credentials.parse(#"{"claudeAiOauth":{"accessToken":"abc","scopes":["user:inference"]}}"#,
                                       source: .claudeKeychain))
        // No recorded scopes means the CLI never wrote any, which is not evidence against it.
        XCTAssertNotNil(Credentials.parse(#"{"claudeAiOauth":{"accessToken":"abc","scopes":[]}}"#,
                                          source: .claudeKeychain))
        for junk in ["", "   ", "not json", "{}", #"{"claudeAiOauth":{"accessToken":"  "}}"#] {
            XCTAssertNil(Credentials.parse(junk, source: .claudeKeychain), junk)
        }
    }

    func testRetryAfterSecondsHTTPDatesAndInvalidValues() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ClaudeProvider.retryDate("3600", now: now), now.addingTimeInterval(3600))
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            f.dateFormat = format
            XCTAssertEqual(ClaudeProvider.retryDate(f.string(from: now.addingTimeInterval(120)), now: now), now.addingTimeInterval(120))
        }
        // No usable header is not permission to come back in a minute. This endpoint's windows
        // run for the best part of an hour, and a minute of retries is how a day gets lost.
        for value in [nil, "invalid", "-10", "nan"] as [String?] {
            XCTAssertEqual(ClaudeProvider.retryDate(value, now: now), now.addingTimeInterval(300))
        }
    }

    func testRateLimitPersistsAcrossRestartAndCredentialReplacement() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let http = HTTPStub([(429, "{}", ["Retry-After": "3600"]), (200, "{\"five_hour\":{\"utilization\":20}}", [:])])
        let p = provider(space, clock: clock, credential: credential, http: http)
        _ = await p.windows()
        let restart = provider(space, clock: clock, credential: credential, http: http)
        _ = await restart.useOwnToken("replacement")
        let count = await http.count; XCTAssertEqual(count, 1)
        clock.date.addTimeInterval(3601)
        let reading = await restart.windows()
        XCTAssertFalse(reading.stale)
        let resumed = await http.count; XCTAssertEqual(resumed, 2)
    }

    func testNetworkFailureBacksOffAndRecovers() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let http = HTTPStub([])
        let p = provider(space, clock: clock, credential: credential, http: http)
        _ = await p.windows(); _ = await p.windows()
        let count = await http.count; XCTAssertEqual(count, 1)
        let blocker = await p.blocker; XCTAssertEqual(blocker, .network)
    }

    func testGraderSurvivesMemoryCacheButRestartRequiresNewObservation() async throws {
        for server in [true, false] {
            let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
            let body = server
                ? "{\"limits\":[{\"kind\":\"session\",\"percent\":96,\"severity\":\"normal\"}]}"
                : "{\"limits\":[{\"kind\":\"session\",\"percent\":96}]}"
            let http = HTTPStub([(200, body, [:])])
            let p = provider(space, clock: clock, credential: credential, http: http)
            let first = await p.windows()
            XCTAssertEqual(first.windows.first?.band, .hot)   // 96% either way; see QuotaTests
            let cached = await p.windows()
            XCTAssertEqual(cached.windows.first?.gradedBy, server ? .server : .local)
            XCTAssertEqual(cached.windows.first?.band, first.windows.first?.band)
            let restart = provider(space, clock: clock, credential: credential, http: http)
            let cold = await restart.windows()
            XCTAssertTrue(cold.windows.isEmpty, "an unbound disk cache is never a new account observation")
            let count = await http.count; XCTAssertEqual(count, 2)
        }
    }

    func testExpiredCachedWindowDoesNotConfirmRecoveryOffline() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        let reset = ISO8601DateFormatter().string(from: clock.date.addingTimeInterval(10))
        let http = HTTPStub([(200, "{\"five_hour\":{\"utilization\":98,\"resets_at\":\"\(reset)\"}}", [:])])
        let p = provider(space, clock: clock, credential: credential, http: http)
        _ = await p.windows()
        clock.date.addTimeInterval(20)
        let reading = await p.windows()
        XCTAssertTrue(reading.stale); XCTAssertNil(reading.windows.first?.percent)
        XCTAssertEqual(reading.windows.first?.note, "unconfirmed")
    }
    /// This app does not renew Claude Code's login, so an expired one stays expired until Claude
    /// Code runs. Taking the first credential found meant reporting 登录过期 in the meantime while a
    /// perfectly good long-lived token sat in the app's own item, never tried.
    func testAnExpiredCLICredentialFallsThroughToTheStoredToken() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        credential.claudeCode = "expired-cli-token"
        credential.claudeCodeExpiry = clock.date.addingTimeInterval(-7 * 3600)
        credential.value = "long-lived-token"

        var seen: [String] = []
        let http = HTTPStub([(200, "{\"five_hour\":{\"utilization\":12}}", [:])])
        let p = ClaudeProvider(defaults: space.defaults,
                               cacheURL: space.root.appendingPathComponent("q.json"),
                               access: credential.access, now: { clock.date },
                               request: { request in
                                   seen.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
                                   return try await http.send(request)
                               }, fallback: { nil })

        let reading = await p.windows()
        XCTAssertFalse(reading.stale)
        let source = await p.source
        XCTAssertEqual(source, .ownToken, "the expired one is skipped, not surrendered to")
        XCTAssertEqual(seen, ["Bearer long-lived-token"])
        let blocker = await p.blocker
        XCTAssertEqual(blocker, .none)

        // Read once and remembered. It does not expire and it does not change behind us, and
        // the read is a synchronous trip to securityd measured on this machine from 4 ms to
        // 84 s — paying that on every refresh buys nothing at all.
        let before = credential.ownReads
        clock.date.addTimeInterval(3600)
        _ = await p.windows()
        XCTAssertGreaterThan(credential.ownReads, before, "recheck source changes instead of trusting a token forever")
    }

    /// With nothing to fall through to, an expired credential is still an expired credential —
    /// and the wording has to say who is going to fix it, since this app does not renew tokens.
    func testWithNoFallbackAnExpiredCredentialSaysSoAndSaysWhatToDo() async throws {
        let space = try TestSpace(); let clock = TestClock(); let credential = FakeCredential()
        credential.claudeCode = "expired-cli-token"
        credential.claudeCodeExpiry = clock.date.addingTimeInterval(-7 * 3600)
        credential.value = nil

        let http = HTTPStub([])
        let p = provider(space, clock: clock, credential: credential, http: http)
        let reading = await p.windows()
        XCTAssertTrue(reading.stale)
        let blocker = await p.blocker
        XCTAssertTrue(blocker.isExpired, "an expired credential blocks, whatever the record said")
        XCTAssertTrue(blocker.message.contains("open Claude Code"),
                      "the remedy has to be one the reader can actually reach: \(blocker.message)")
        let count = await http.count
        XCTAssertEqual(count, 0, "an expired credential is not worth a request")
    }

}
