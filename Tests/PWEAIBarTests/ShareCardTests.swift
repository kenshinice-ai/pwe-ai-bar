import AppKit
import CoreImage
import PDFKit
import XCTest
@testable import PWEAIBar

/// The card leaves the Mac, so it is checked as the files that leave: the JPEG is scanned and the
/// PDF is read back. A look at the view would pass a code no phone can read.
@MainActor
final class ShareCardTests: XCTestCase {
    override func setUp() async throws { try await super.setUp(); Loc.language = .en }
    override func tearDown() async throws { Loc.language = .en; try await super.tearDown() }

    private func trophy(plan: Bool = true) -> Trophy {
        var t = Trophy(days: 3, turns: 900, equivalentUSD: 4_000, subscriptionUSD: 50, planUSD: 3_200, planDays: 3)
        t.byModel = [("claude-opus-5-6", 900, 4_000)]
        t.byDay = [("2026-12-28", 1_000), ("2026-12-29", 2_000), ("2026-12-30", 1_000)]
        t.byProject = [("Secret client", 900, 4_000)]
        t.tokens = (1_000_000, 2_000_000, 3_000_000, 1_994_000_000)
        if plan { t.subscriptionMonthly = Subscription(plan: "max_5x", display: "Max", currency: "USD", monthly: 100, monthlyUSD: 100) }
        return t
    }

    private func text(_ card: ShareCard) throws -> (PDFDocument, String) {
        let doc = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(ShareExport.pdf(card))))
        return (doc, doc.string ?? "")
    }

    func testTheCodeInTheJPEGStillScansAfterAFeedHasShrunkIt() throws {
        for language in [Language.en, .zhHans] {
            Loc.language = language
            let data = try XCTUnwrap(ShareExport.jpeg(ShareCard(trophy: trophy(), showAmounts: true)))
            let full = try XCTUnwrap(CIImage(data: data))
            XCTAssertEqual(full.extent.size, CGSize(width: 2160, height: 2700))
            if let dir = ProcessInfo.processInfo.environment["PWEBAR_TEST_ARTIFACTS"] {
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("card-\(language.rawValue).jpg"))
            }
            let context = CIContext()
            let reader = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
            for width in [2160.0, 1080, 720] {
                let small = full.transformed(by: .init(scaleX: width / 2160, y: width / 2160))
                let again = try XCTUnwrap(context.jpegRepresentation(of: small, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.6]))
                let found = reader.features(in: try XCTUnwrap(CIImage(data: again))).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
                XCTAssertEqual(found, ["https://pwestudio.site/aibar/"], "\(language) at \(width)")
            }
        }
    }

    func testThePDFIsOnePageOfTextWithTheAddressClickable() throws {
        let (doc, text) = try text(ShareCard(trophy: trophy(), showAmounts: true))
        XCTAssertEqual(doc.pageCount, 1)
        XCTAssertTrue(text.contains("64×"), text)
        XCTAssertTrue(text.contains("$3,200"), text)
        XCTAssertTrue(text.contains("pwestudio.site/aibar"), text)
        let page = try XCTUnwrap(doc.page(at: 0))
        let link = try XCTUnwrap(page.annotations.first { $0.url != nil || ($0.action as? PDFActionURL)?.url != nil })
        XCTAssertEqual(link.url ?? (link.action as? PDFActionURL)?.url, ShareCard.link)
        XCTAssertLessThan(link.bounds.maxY, 90, "over the footer, not the top of the card")
    }

    /// Folder names are often clients' names.
    func testNoProjectNameIsOnIt() throws {
        XCTAssertFalse(try text(ShareCard(trophy: trophy(), showAmounts: true)).1.contains("Secret"))
    }

    func testWithTheAmountsOffThereIsNoDollarOnIt() throws {
        for plan in [true, false] {
            let text = try text(ShareCard(trophy: trophy(plan: plan), showAmounts: false)).1
            XCTAssertFalse(text.contains("$"), text)
        }
    }

    func testTheHeadlineNeverStatesAReturnWithoutAPrice() {
        XCTAssertEqual(ShareCard(trophy: trophy(), showAmounts: true).headline.figure, "64×")
        XCTAssertEqual(ShareCard(trophy: trophy(plan: false), showAmounts: true).headline.figure, "$4,000")
        XCTAssertEqual(ShareCard(trophy: trophy(plan: false), showAmounts: false).headline.figure, "2.00 B")
        var little = trophy(); little.planUSD = 20
        XCTAssertEqual(ShareCard(trophy: little, showAmounts: true).headline.figure, "$4,000", "under 1× is not a boast")
    }

    func testTheDatesReadInTheReadersLanguage() {
        XCTAssertEqual(ShareCard.span("2026-10-15", "2026-12-30")?.filter { !$0.isWhitespace }, "Oct15–Dec30,2026")
        XCTAssertNil(ShareCard.span("", ""))
    }

    /// Clicking in the price editor is not clicking away from the panel it hangs off.
    func testAPopoverOnThePanelIsPartOfThePanel() {
        _ = NSApplication.shared
        func window() -> NSWindow { NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [], backing: .buffered, defer: true) }
        let panel = window(), editor = window(), menu = window(), other = window()
        panel.addChildWindow(editor, ordered: .above); editor.addChildWindow(menu, ordered: .above)
        XCTAssertTrue(panel.belongs(to: panel)); XCTAssertTrue(editor.belongs(to: panel)); XCTAssertTrue(menu.belongs(to: panel))
        XCTAssertFalse(other.belongs(to: panel)); XCTAssertFalse(other.belongs(to: nil))
    }

    func testCopyingPutsAPictureOnThePasteboardAndNoText() {
        let board = NSPasteboard(name: .init("pwe-share-test"))
        defer { board.releaseGlobally() }
        XCTAssertTrue(ShareExport.copy(ShareCard(trophy: trophy(), showAmounts: true), to: board))
        XCTAssertNotNil(NSImage(pasteboard: board))
        XCTAssertNil(board.string(forType: .string))
    }
}
