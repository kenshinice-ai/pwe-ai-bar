import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The card as a file. Made on this Mac, from figures already on it: nothing is uploaded and
/// nothing is fetched.
@MainActor
enum ShareExport {
    enum Kind: CaseIterable {
        case jpeg, pdf
        var type: UTType { self == .jpeg ? .jpeg : .pdf }
        var name: String { self == .jpeg ? "JPEG" : "PDF" }
    }

    static func data(_ kind: Kind, _ card: ShareCard) -> Data? { kind == .jpeg ? jpeg(card) : pdf(card) }

    /// 2160 × 2700: sharp where a feed shows it at full size, and what they shrink it from.
    static func jpeg(_ card: ShareCard) -> Data? {
        let r = ImageRenderer(content: card)
        r.scale = 6
        r.isOpaque = true
        guard let image = r.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    /// Text and shapes, not a picture of them, and the address at the bottom can be clicked.
    static func pdf(_ card: ShareCard) -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: ShareCard.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ImageRenderer(content: card).render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            let l = ShareCard.linkRect
            context.setURL(ShareCard.link as CFURL,
                           for: CGRect(x: l.minX, y: box.height - l.maxY, width: l.width, height: l.height))
            context.endPDFPage()
        }
        context.closePDF()
        return data.length > 0 ? data as Data : nil
    }

    static func fileName(_ kind: Kind, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return "PWE AI Bar \(f.string(from: now)).\(kind == .jpeg ? "jpg" : "pdf")"
    }

    /// The picture alone. With an address beside it, some apps paste the address and drop the picture.
    static func copy(_ card: ShareCard, to board: NSPasteboard = .general) -> Bool {
        guard let data = jpeg(card), let image = NSImage(data: data) else { return false }
        board.clearContents()
        return board.writeObjects([image])
    }

    /// For the system's share menu, which wants a file. One, replaced each time.
    static func temporaryFile(_ card: ShareCard) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PWE AI Bar", isDirectory: true)
        let url = dir.appendingPathComponent(fileName(.jpeg))
        guard let data = jpeg(card),
              (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    /// Asks where, with the name filled in. A menu-bar app writing into Downloads by itself would
    /// have macOS ask for the folder first; choosing the place is the permission.
    static func save(_ data: Data, as kind: Kind) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName(kind)
        panel.allowedContentTypes = [kind.type]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { answer in
            guard answer == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
    }
}
