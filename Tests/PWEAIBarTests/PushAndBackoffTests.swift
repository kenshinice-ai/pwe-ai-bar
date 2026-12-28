import Foundation
import XCTest
@testable import PWEAIBar

final class PushAndBackoffTests: XCTestCase {

    /// The settings field says "ntfy / Bark URL". ntfy takes a text body; Bark needs JSON, and
    /// a text body reached it as an empty push.
    func testBarkGetsJSONAndNtfyGetsText() throws {
        let bark = try XCTUnwrap(Notifier.pushRequest("https://api.day.app/KEY", title: "T",
                                                      body: "B", urgent: true))
        XCTAssertEqual(bark.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(bark.httpBody)) as? [String: Any])
        XCTAssertEqual(json["title"] as? String, "T")
        XCTAssertEqual(json["body"] as? String, "B")
        XCTAssertEqual(json["level"] as? String, "timeSensitive")

        let selfHosted = try XCTUnwrap(Notifier.pushRequest("https://push.example.com/bark/KEY",
                                                            title: "T", body: "B", urgent: false))
        XCTAssertNotNil(selfHosted.value(forHTTPHeaderField: "Content-Type"))

        let ntfy = try XCTUnwrap(Notifier.pushRequest("https://ntfy.sh/topic", title: "T",
                                                      body: "B", urgent: false))
        XCTAssertEqual(ntfy.value(forHTTPHeaderField: "X-Title"), "PWE AI Bar")
        XCTAssertEqual(ntfy.httpBody, Data("T — B".utf8))
        XCTAssertEqual(ntfy.httpMethod, "POST")
    }

    func testNothingIsSentToSomethingThatIsNotAWebAddress() {
        XCTAssertNil(Notifier.pushRequest("", title: "T", body: "B", urgent: false))
        XCTAssertNil(Notifier.pushRequest("file:///etc/passwd", title: "T", body: "B", urgent: false))
        XCTAssertNil(Notifier.pushRequest("not a url", title: "T", body: "B", urgent: false))
        XCTAssertNil(Notifier.pushRequest("http://ntfy.example.com/t", title: "T", body: "B", urgent: false))
    }

    /// Every way a test can fail says so, and says which it was.
    func testATestPushReportsWhatHappened() async {
        final class Server: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                switch request.url!.path {
                case "/down": client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                case let path:
                    let r = HTTPURLResponse(url: request.url!, statusCode: path == "/ok" ? 200 : 404,
                                            httpVersion: nil, headerFields: nil)!
                    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocolDidFinishLoading(self)
                }
            }
            override func stopLoading() {}
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Server.self]
        let session = URLSession(configuration: config)
        func result(_ raw: String) async -> Notifier.PushTest { await Notifier.testPush(raw, session: session) }

        let sent = await result(" https://ntfy.invalid/ok\n")
        XCTAssertEqual(sent, .sent)
        let refused = await result("https://ntfy.invalid/gone")
        XCTAssertEqual(refused, .refused(404))
        guard case .unreachable = await result("https://ntfy.invalid/down") else { return XCTFail("unreachable") }
        let plain = await result("http://ntfy.invalid/ok")
        XCTAssertEqual(plain, .notSecure)
        let nothing = await result("ntfy topic")
        XCTAssertEqual(nothing, .notAnAddress)
    }

    /// A 429 with no Retry-After used to wait five minutes every time, however many times in a
    /// row it had been refused. The server's own figure still wins whenever it gives one.
    func testRepeatedRefusalsWaitLongerUnlessTheServerSays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ClaudeProvider.retryDate(nil, now: now), now.addingTimeInterval(300))
        XCTAssertEqual(ClaudeProvider.retryDate(nil, now: now, streak: 1), now.addingTimeInterval(600))
        XCTAssertEqual(ClaudeProvider.retryDate(nil, now: now, streak: 3), now.addingTimeInterval(2400))
        XCTAssertEqual(ClaudeProvider.retryDate(nil, now: now, streak: 9), now.addingTimeInterval(2400))
        XCTAssertEqual(ClaudeProvider.retryDate("120", now: now, streak: 5), now.addingTimeInterval(120))
    }
}
