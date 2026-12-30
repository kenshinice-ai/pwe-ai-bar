import SwiftUI

/// The trophy page, one page into the panel.
///
/// On a subscription the interesting figure is not what you spent; you spent the subscription. It
/// is what the same tokens would have cost at list price, against what the plan cost. **The story
/// is the ratio**, so the ratio is the one big number here, and the two amounts under it are drawn
/// as bars at one scale, where the subscription is a sliver you have to look for.
///
/// It is made of the panel's own parts: its ground, its rules, its section headings, its chart.
/// Until 1.9.0 it was a navy window of its own, which read as another app.
struct TrophyView: View {
    let trophy: Trophy
    @ObservedObject var prefs = Prefs.shared
    /// False until the session logs have been read once: figures before that are not zero, they
    /// are not known.
    var ready = true
    /// Changing the range changes what has to be re-aggregated, which only the store can do.
    var onRangeChange: (TrophyRange) -> Void = { _ in }
    /// So does the price: the return is worked out with the rest of the page.
    var onPriceChange: () -> Void = {}
    var onBack: () -> Void = {}
    var onShare: () -> Void = {}
    var usableHeight: () -> CGFloat? = { nil }
    var onHeight: (CGFloat) -> Void = { _ in }
    /// Project names are folder names, and folder names are often clients' names. Anything drawn
    /// to be published — the site's screenshots, the film's stills — passes true and gets
    /// "Project A, B, C"; only the page the user opens shows the real ones.
    var redactProjects = false

    private var t: Trophy { trophy }

    var body: some View {
        PanelPageFrame(title: L("trophy.title", "Trophy"), backTo: L("trophy.back", "Back to the quota"),
                       onBack: onBack, usableHeight: usableHeight, onHeight: onHeight) {
            VStack(spacing: 0) {
                hero
                if ready, t.turns > 0 {
                    rule; section { byDay }
                    rule; section { breakdown(L("trophy.byModel", "By model"), modelRows, note: unpricedNote) }
                    if !projectRows.isEmpty {
                        rule; section { breakdown(L("trophy.byProject", "By project"), projectRows, note: previousLine) }
                    }
                    rule; section { tokens }
                }
            }
        } footer: {
            shareBar
        }
    }

    private var rule: some View { Theme.hairline.frame(height: 1) }

    private func section<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        content().frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.s3).padding(.vertical, 11)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(Theme.sans(11, 600)).foregroundStyle(Theme.text2)
    }

    // MARK: The return

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker(L("trophy.range", "Range"), selection: Binding(
                get: { prefs.trophyRange }, set: { prefs.trophyRange = $0; onRangeChange($0) })) {
                ForEach(TrophyRange.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.bottom, Theme.s3)

            if !ready {
                HStack(spacing: Theme.s2) {
                    ProgressView().controlSize(.small)
                    Text(L("panel.readingLogs", "Reading this Mac's session logs…"))
                        .font(Theme.sans(12)).foregroundStyle(Theme.text2)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else if t.turns == 0 {
                Text(L("trophy.empty", "No sessions in this range yet."))
                    .font(Theme.sans(12)).foregroundStyle(Theme.text2)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                if t.subscriptionMonthly != nil { withPlan } else { withoutPlan }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.s3)
    }

    private func headline(_ figure: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(Theme.sans(12)).foregroundStyle(Theme.text2)
            Text(figure).font(Theme.figures(40)).tracking(-0.8).foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .accessibilityElement(children: .combine)
    }

    private var withPlan: some View {
        let top = max(t.planUSD, t.subscriptionUSD, 0.01)
        return VStack(alignment: .leading, spacing: 0) {
            headline(t.multiple >= 1 ? "\(Int(t.multiple.rounded()))×" : L("trophy.underOne", "under 1×"),
                     L("trophy.return", "Return on your plan"))
            VStack(alignment: .leading, spacing: 9) {
                bar(L("trophy.apiCost", "At API list prices"), Self.money(t.planUSD), t.planUSD / top, Theme.accent)
                bar(String(format: L("trophy.planCost", "Subscription, %d active days"), t.planDays),
                    Self.money(t.subscriptionUSD), t.subscriptionUSD / top, Theme.text2)
            }
            .padding(.top, 9)
            SubscriptionPrice(title: planTitle, prefs: prefs, onChange: onPriceChange).padding(.top, 7)
            // The price on file is the Claude plan's, so Codex is not counted against it, and the
            // total is said apart.
            if t.equivalentUSD - t.planUSD >= 0.01 {
                Text(String(format: L("trophy.withCodex", "%@ with Codex, which this return leaves out"),
                            Self.money(t.equivalentUSD)))
                    .font(Theme.sans(11)).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
        }
    }

    /// No invented price, and therefore no multiple. A ratio reads exactly as confidently whether
    /// or not anyone checked the number under it.
    private var withoutPlan: some View {
        VStack(alignment: .leading, spacing: 5) {
            headline(Self.money(t.equivalentUSD), L("trophy.equivalentCost", "Equivalent API cost"))
            SubscriptionPrice(title: L("trophy.needPrice", "Enter what you pay to see the return"),
                              prefs: prefs, onChange: onPriceChange)
        }
    }

    private var planTitle: String {
        guard let sub = t.subscriptionMonthly else { return "" }
        return String(format: L("trophy.planPerMonth", "%@ · %@/mo"), sub.display, amount(sub.monthly, sub.currency))
    }

    private func bar(_ label: String, _ value: String, _ share: Double, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(Theme.sans(11)).foregroundStyle(Theme.text2)
                Spacer(minLength: Theme.s1)
                Text(value).font(Theme.figures(11, 500)).foregroundStyle(Theme.text)
            }
            GeometryReader { g in
                // A floor of two points: at this ratio the honest width rounds to nothing, and a bar
                // that is not drawn reads as missing data rather than as the smallness that is the point.
                Capsule().fill(colour).frame(width: max(2, g.size.width * share))
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }

    /// Amounts in the reader's own currency. `A$` rather than `$` because on this page a bare
    /// dollar sign already means USD — the equivalent cost is a USD list price.
    private func amount(_ v: Double, _ currency: String) -> String {
        let prefix = currency == "AUD" ? "A" : ""
        // No cents on a round figure. "A$150.00/月" reads like a computed result; the price is
        // just a price, and the two decimals are the only noise in the hero.
        if v >= 1, v.rounded() == v {
            return prefix + "$" + (Self.grouped.string(from: NSNumber(value: Int(v))) ?? String(Int(v)))
        }
        return prefix + Self.money(v)
    }

    // MARK: Where it went

    private struct Row {
        var name: String, turns: Int, usd: Double, other = false
    }

    /// Five and the rest in one. Somebody a year in has used a dozen models, most of them for a
    /// handful of turns.
    private var modelRows: [Row] {
        Self.capped(t.byModel.map { Row(name: Self.modelName($0.model), turns: $0.turns, usd: $0.usd) }, at: 5)
    }

    /// By the folder each session ran in. Eight, not five: on the machine this was built on a week
    /// spreads over twenty folders with no single one ahead (measured 2026-10-16), so five left the
    /// remainder larger than any row it summarised.
    private var projectRows: [Row] {
        // Letters count only the rows that are hidden, so Codex — named, since it is a tool and not
        // a folder — does not leave a gap between Project D and Project F.
        var letter = 0
        return Self.capped(t.byProject.map { r in
            var name = r.name
            if redactProjects, r.name != "Codex" { name = Self.redacted(letter); letter += 1 }
            return Row(name: name, turns: r.turns, usd: r.usd)
        }, at: 8)
    }

    /// One row over the limit is shown: "1 others" would take the same line and say less.
    private static func capped(_ all: [Row], at limit: Int) -> [Row] {
        guard all.count > limit + 1 else { return all }
        let rest = all.dropFirst(limit)
        return all.prefix(limit) + [Row(name: String(format: L("trophy.others", "%d others"), rest.count),
                                        turns: rest.reduce(0) { $0 + $1.turns },
                                        usd: rest.reduce(0) { $0 + $1.usd }, other: true)]
    }

    static func redacted(_ i: Int) -> String {
        String(format: L("trophy.project", "Project %@"), String(UnicodeScalar(UInt8(65 + i % 26))))
    }

    private var unpricedNote: String? {
        t.byModel.contains { $0.usd <= 0 && $0.turns > 0 }
            ? L("trophy.unpriced", "— no published price for that model, so it counts as nothing here") : nil
    }

    /// Each row carries its own bar. One stacked bar with a swatch per row needed as many shades of
    /// amber as there were rows, and past the third nobody could match them.
    private func breakdown(_ title: String, _ rows: [Row], note: String?) -> some View {
        let top = max(rows.filter { !$0.other }.map(\.usd).max() ?? 0, 0.000_001)
        return VStack(alignment: .leading, spacing: 7) {
            heading(title)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.s1) {
                        Text(r.name).font(Theme.sans(12)).foregroundStyle(r.other ? Theme.text2 : Theme.text)
                            .lineLimit(1).truncationMode(.middle)
                        Text(String(format: L("trophy.turns", "%@ turns"), Self.count(r.turns)))
                            .font(Theme.figures(10.5, 400)).foregroundStyle(Theme.text2).layoutPriority(1)
                        Spacer(minLength: Theme.s1)
                        // A model with turns but no cost is one the price table does not carry: "$0.00"
                        // would say the work was free.
                        Text(r.usd > 0 ? Self.money(r.usd) : "—").font(Theme.figures(12, 500))
                            .foregroundStyle(r.usd > 0 ? Theme.text : Theme.text2).layoutPriority(1)
                    }
                    GeometryReader { g in
                        Capsule().fill(r.other ? Theme.text2.opacity(0.35) : Theme.accent.opacity(0.85))
                            .frame(width: r.usd > 0 ? max(2, g.size.width * min(1, r.usd / top)) : 0)
                    }
                    .frame(height: 3)
                }
                .accessibilityElement(children: .combine)
            }
            if let note {
                Text(note).font(Theme.sans(10.5)).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "The 7 d before: $812 · +24%". Only for a range with a length, and the change only when
    /// there was something to change from — a percentage of nothing is not a figure.
    private var previousLine: String? {
        guard let previous = t.previousUSD, t.range.days != nil else { return nil }
        guard previous > 0 else {
            return String(format: L("trophy.previousNone", "Nothing in the %@ before"), t.range.label)
        }
        let change = (t.equivalentUSD - previous) / previous * 100
        let signed = (change >= 0 ? "+" : "−") + String(format: "%.0f%%", abs(change))
        return String(format: L("trophy.previous", "The %@ before: %@ · %@"), t.range.label,
                      Self.money(previous), signed)
    }

    /// The space between two days' bars. A fixed three points used up the whole row at about 140
    /// days, so the chart of anyone who had used the app since summer was blank. It gives way
    /// before the bars do: never more than 30 % of a day's share of the width.
    static func dayGap(count: Int, width: CGFloat) -> CGFloat {
        count > 0 ? min(3, width / CGFloat(count) * 0.3) : 3
    }

    private var byDay: some View {
        VStack(alignment: .leading, spacing: Theme.s2) {
            HStack {
                heading(String(format: L("trophy.activeDays", "%d active days"), t.days))
                Spacer(minLength: Theme.s1)
                // Without the tallest bar's value the row is a silhouette, and every silhouette
                // looks the same.
                if let top = t.byDay.max(by: { $0.usd < $1.usd }), top.usd > 0 {
                    Text(String(format: L("trophy.dayPeak", "peak %@ · %@"), Self.money(top.usd), top.day))
                        .font(Theme.figures(10.5, 400)).foregroundStyle(Theme.text2)
                }
            }
            DayBars(days: t.byDay.map(\.usd), colour: Theme.accent).frame(height: 44)
            if let first = t.byDay.first?.day, let last = t.byDay.last?.day {
                HStack {
                    Text(first)
                    Spacer()
                    Text(last)
                }
                .font(Theme.figures(9.5, 400)).foregroundStyle(Theme.text2)
            }
        }
    }

    // MARK: Tokens

    private var tokens: some View {
        let parts: [(String, Int)] = [
            (L("tokens.input", "Input"), t.tokens.input),
            (L("tokens.output", "Output"), t.tokens.output),
            (L("tokens.cacheWrite", "Cache write"), t.tokens.cacheWrite),
            (L("tokens.cacheRead", "Cache read"), t.tokens.cacheRead),
        ]
        let total = parts.reduce(0) { $0 + $1.1 }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                heading(L("trophy.tokens", "Tokens"))
                Spacer()
                Text(Self.big(total)).font(Theme.figures(11, 500)).foregroundStyle(Theme.text)
            }
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                line(part.0, Self.big(part.1), share: Double(part.1) / Double(max(total, 1)))
            }
            line(L("tokens.roundTrips", "Round trips"), Self.count(t.turns))
        }
    }

    private func line(_ name: String, _ value: String, share: Double? = nil) -> some View {
        HStack {
            Text(name).font(Theme.sans(12)).foregroundStyle(Theme.text)
            Spacer()
            if let share, share >= 0.001 {
                Text(share >= 0.1 ? "\(Int((share * 100).rounded()))%" : String(format: "%.1f%%", share * 100))
                    .font(Theme.figures(10.5, 400)).foregroundStyle(Theme.text2)
            }
            Text(value).font(Theme.figures(12, 500)).foregroundStyle(Theme.text)
                .frame(width: 72, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Share

    private var shareBar: some View {
        Button(action: onShare) {
            Label(L("trophy.share", "Share…"), systemImage: "square.and.arrow.up")
                .font(Theme.sans(12, 500)).frame(maxWidth: .infinity, minHeight: 22)
        }
        .controlSize(.large)
        .disabled(!ready || t.turns == 0)
        .help(L("trophy.share.help", "Make a picture of this to post or send"))
        .padding(.horizontal, Theme.s3).padding(.vertical, 9)
    }

    // MARK: Figures

    /// `claude-fable-5-1` → `fable 5.1`.
    ///
    /// Turning every hyphen into a space rendered the point release as a third word — `fable 5 1`
    /// reads as two numbers, and on the row above it `opus 5` is one. Consecutive numeric
    /// segments are a version, so they are rejoined with a dot; everything else stays a word.
    static func modelName(_ m: String) -> String {
        var parts = m.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
        var out: [String] = []
        for part in parts {
            if let last = out.last, last.allSatisfy(\.isNumber), part.allSatisfy(\.isNumber) {
                out[out.count - 1] = last + "." + part
            } else {
                out.append(part)
            }
        }
        parts = out
        return parts.joined(separator: " ")
    }

    static func count(_ v: Int) -> String { grouped.string(from: NSNumber(value: v)) ?? "\(v)" }

    /// `%,.0f` is not a thing in Swift — that is Python's and Java's grouping flag, and here it
    /// printed the literal string `$,.0f` where the largest figure on the page should have been.
    /// Grouping comes from a formatter or not at all.
    private static let grouped: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    static func money(_ v: Double) -> String {
        if v >= 100 {
            return "$" + (Self.grouped.string(from: NSNumber(value: v)) ?? String(Int(v)))
        }
        return String(format: "$%.2f", v)
    }

    /// Rounding can push a figure past the unit it was chosen for: 999,999,999 is under a
    /// billion, so it lands in millions — and `%.1f` then prints it as "1000.0 M".
    static func big(_ v: Int) -> String {
        let units: [(limit: Double, unit: String, places: Int)] =
            [(1e9, "B", 2), (1e6, "M", 1), (1e3, "K", 0)]
        let d = Double(v)
        for (i, u) in units.enumerated() where d >= u.limit {
            let power = pow(10, Double(u.places))
            if (d / u.limit * power).rounded() / power >= 1000, i > 0 {
                let up = units[i - 1]
                return String(format: "%.\(up.places)f %@", d / up.limit, up.unit)
            }
            return String(format: "%.\(u.places)f %@", d / u.limit, u.unit)
        }
        return "\(v)"
    }
}

/// A bar a day, for the page and for the card. Each sits in the middle of its own share of the
/// width and stops at 18 points: seven days drawn edge to edge are bricks, not a chart.
struct DayBars: View {
    let days: [Double]
    let colour: Color

    var body: some View {
        let peak = max(days.max() ?? 0, 0.01)
        GeometryReader { g in
            let gap = TrophyView.dayGap(count: days.count, width: g.size.width)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, usd in
                    RoundedRectangle(cornerRadius: min(1.5, gap))
                        .fill(colour.opacity(0.35 + 0.65 * usd / peak))
                        .frame(maxWidth: 18).frame(height: max(1.5, g.size.height * usd / peak))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}
