import AppKit
import CoreImage
import SwiftUI

/// The card somebody can post: one figure, what it is made of, and where the app is.
///
/// Always navy, whatever the Mac is set to: it leaves the Mac, and it has to look the same in every
/// feed. 4:5, the tallest a picture is shown at without being cropped in most of them.
///
/// No project names, no account, nothing that says whose it is. The amounts can be left off.
struct ShareCard: View {
    static let size = CGSize(width: 360, height: 450)
    static let link = URL(string: "https://pwestudio.site/aibar/")!
    /// The footer, where the PDF is clickable. Top-left origin.
    static let linkRect = CGRect(x: 24, y: 376, width: 312, height: 54)

    let trophy: Trophy
    let showAmounts: Bool

    private static let quiet = Theme.hex(Theme.textDark2)
    private static let ink = Theme.hex(Theme.textDark)
    private static let gold = Theme.hex(Theme.amber)

    /// The figure and the sentence it is the subject of.
    ///
    /// The return when there is one to state; otherwise what the work was worth; and with the
    /// amounts off and no return, how much of it there was. Never a figure the page does not show.
    var headline: (figure: String, line: String) {
        if trophy.subscriptionMonthly != nil, trophy.multiple >= 1 {
            return ("\(Int(trophy.multiple.rounded()))×", L("share.hero.multiple", "what my plan costs, in API usage"))
        }
        if showAmounts {
            return (TrophyView.money(trophy.equivalentUSD), L("share.hero.cost", "of AI work, at API list prices"))
        }
        return (TrophyView.big(tokens), L("share.hero.tokens", "tokens of AI work"))
    }

    private var tokens: Int {
        trophy.tokens.input + trophy.tokens.output + trophy.tokens.cacheWrite + trophy.tokens.cacheRead
    }

    private var comparesPlan: Bool { trophy.subscriptionMonthly != nil && trophy.multiple >= 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Theme.sans(14, 600)).foregroundStyle(Self.ink)
            Text(subtitle).font(Theme.sans(11)).foregroundStyle(Self.quiet).padding(.top, 3)

            Text(headline.figure)
                .font(Theme.figures(78, 700)).tracking(-2.5).foregroundStyle(Self.gold)
                .lineLimit(1).minimumScaleFactor(0.4)
                .frame(height: 80, alignment: .leading).padding(.top, 10)
            Text(headline.line).font(Theme.sans(15, 500)).foregroundStyle(Self.ink)

            if comparesPlan {
                VStack(alignment: .leading, spacing: 9) {
                    amount(L("share.bar.api", "At API list prices"), trophy.planUSD, Self.gold)
                    amount(L("share.bar.plan", "What the plan cost"), trophy.subscriptionUSD, Self.ink)
                }
                .padding(.top, 16)
            }
            Spacer(minLength: 12)
            days.frame(height: comparesPlan ? 40 : 96)
            stats.padding(.top, 12)
            Spacer(minLength: 12)
            Self.quiet.opacity(0.3).frame(height: 1)
            footer.padding(.top, 13)
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.hex(Theme.navy))
        .environment(\.colorScheme, .dark)
    }

    private var title: String {
        guard let days = trophy.range.days else { return L("share.title.all", "My AI coding so far") }
        return String(format: L("share.title.days", "My AI coding, last %d days"), days)
    }

    private var subtitle: String {
        guard let first = trophy.byDay.first?.day, let last = trophy.byDay.last?.day,
              let dates = Self.span(first, last) else { return "" }
        return dates
    }

    private func amount(_ label: String, _ usd: Double, _ colour: Color) -> some View {
        let top = max(trophy.planUSD, trophy.subscriptionUSD, 0.01)
        let width = Self.size.width - 48
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(Theme.sans(11)).foregroundStyle(Self.quiet)
                Spacer()
                if showAmounts {
                    Text(TrophyView.money(usd)).font(Theme.figures(11, 600)).foregroundStyle(Self.ink)
                }
            }
            // The floor is there so the sliver is seen at all; the figure beside it is the truth.
            Capsule().fill(colour).frame(width: max(2, width * usd / top), height: 7)
        }
    }

    private var days: some View {
        let peak = max(trophy.byDay.map(\.usd).max() ?? 0, 0.01)
        return GeometryReader { g in
            let gap = TrophyView.dayGap(count: trophy.byDay.count, width: g.size.width)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(trophy.byDay.enumerated()), id: \.offset) { _, d in
                    RoundedRectangle(cornerRadius: min(1.5, gap))
                        .fill(Self.gold.opacity(0.35 + 0.5 * d.usd / peak))
                        // Three days across the whole card are three slabs.
                        .frame(maxWidth: 44).frame(height: max(1.5, g.size.height * d.usd / peak))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: 12) {
            stat("\(trophy.days)", L("share.stat.days", "active days"))
            stat(TrophyView.big(tokens), L("share.stat.tokens", "tokens"))
            if let model = trophy.byModel.first(where: { $0.usd > 0 })?.model {
                stat(TrophyView.modelName(model).capitalized, L("share.stat.model", "top model"))
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(Theme.figures(15, 600)).foregroundStyle(Self.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(Theme.sans(10.5)).foregroundStyle(Self.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            WingShape().fill(Self.gold).frame(width: 34, height: 34 / BrandMark.aspect)
            VStack(alignment: .leading, spacing: 2) {
                Text("PWE AI Bar").font(Theme.wordmark(14)).foregroundStyle(Self.ink)
                Text(L("share.free", "Free for Mac") + " · pwestudio.site/aibar")
                    .font(Theme.sans(10.5)).foregroundStyle(Self.quiet)
            }
            Spacer(minLength: 0)
            // Dark on light: many scanners cannot read the inverse.
            QRShape(text: Self.link.absoluteString)
                .fill(Theme.hex(Theme.navy), style: FillStyle(antialiased: false))
                .frame(width: 46, height: 46).padding(5)
                .background(Theme.hex(Theme.paper), in: RoundedRectangle(cornerRadius: 5))
        }
        .frame(height: 54)
    }

    /// "Oct 14 – Dec 30, 2026". The days are dates already, labelled in UTC, and read back the same.
    static func span(_ first: String, _ last: String) -> String? {
        let zone = TimeZone(identifier: "UTC")!
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX"); parse.timeZone = zone; parse.dateFormat = "yyyy-MM-dd"
        guard let a = parse.date(from: first), let b = parse.date(from: last) else { return nil }
        let out = DateIntervalFormatter()
        out.locale = Locale(identifier: Loc.isCJK ? "zh_Hans_CN" : "en_US"); out.timeZone = zone
        out.dateStyle = .medium; out.timeStyle = .none
        return out.string(from: a, to: b)
    }
}

/// The identity mark as a shape. `WingView` wraps an AppKit view, and those do not draw into an
/// image or a PDF.
struct WingShape: Shape {
    func path(in rect: CGRect) -> Path {
        var out = Path()
        let mark = BrandMark.path(in: rect)
        var p = [NSPoint](repeating: .zero, count: 3)
        // AppKit's y grows upward, SwiftUI's down.
        func flip(_ q: NSPoint) -> CGPoint { CGPoint(x: q.x, y: rect.minY + rect.maxY - q.y) }
        for i in 0..<mark.elementCount {
            switch mark.element(at: i, associatedPoints: &p) {
            case .moveTo: out.move(to: flip(p[0]))
            case .lineTo: out.addLine(to: flip(p[0]))
            case .closePath: out.closeSubpath()
            default: break   // the mark is polygons
            }
        }
        return out
    }
}

/// A QR code drawn module by module, so it is exact at any size and stays a shape in a PDF.
struct QRShape: Shape {
    let modules: [[Bool]]

    init(text: String) { modules = Self.read(text) }

    func path(in rect: CGRect) -> Path {
        guard !modules.isEmpty else { return Path() }
        let side = min(rect.width, rect.height) / CGFloat(modules.count)
        var out = Path()
        for (y, row) in modules.enumerated() {
            // Runs, not squares: two squares side by side can leave a hairline between them.
            var x = 0
            while x < row.count {
                guard row[x] else { x += 1; continue }
                let start = x
                while x < row.count, row[x] { x += 1 }
                out.addRect(CGRect(x: rect.minX + CGFloat(start) * side, y: rect.minY + CGFloat(y) * side,
                                   width: CGFloat(x - start) * side, height: side))
            }
        }
        return out
    }

    private static func read(_ text: String) -> [[Bool]] {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return [] }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage else { return [] }
        let n = Int(image.extent.width)
        var pixels = [UInt8](repeating: 255, count: n * n * 4)
        CIContext().render(image, toBitmap: &pixels, rowBytes: n * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let all = (0..<n).map { y in (0..<n).map { x in pixels[(y * n + x) * 4] < 128 } }
        // The generator leaves a quiet border of its own; the card draws one it can see.
        guard let top = all.firstIndex(where: { $0.contains(true) }),
              let bottom = all.lastIndex(where: { $0.contains(true) }),
              let left = all[top].firstIndex(of: true) else { return [] }
        return all[top...bottom].map { Array($0[left..<(left + bottom - top + 1)]) }
    }
}
