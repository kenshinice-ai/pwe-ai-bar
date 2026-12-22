import Foundation

/// API list prices, per million tokens. A data file, not constants baked into a view: prices
/// change, and when they do the fix is editing `pricing.json` and publishing it (`PriceFeed`),
/// not shipping a new build.
///
/// Cache write and cache read are expressed as multiples of the input rate, which is how the
/// price list itself is structured — 1.25× for a five-minute write, 2× for a one-hour write, 0.1×
/// for a read. The exceptions (the 5.x models that read cache for less) are in the file.
///
/// Every write used to be priced as the five-minute one, on the grounds that transcripts do not
/// say which it was. They do: `usage.cache_creation` splits it, on all 182,544 messages checked on
/// 2026-12-22, and 88 % of what they wrote was the one-hour kind — a seventh of the total missing.
struct Pricing: Codable, Equatable {
    struct Rate: Codable, Equatable {
        var input: Double
        var output: Double
        var cacheWriteMultiple: Double = 1.25
        /// The one-hour write. Twice the input rate on every Claude model, so no row spells it out.
        var cacheWriteHourMultiple: Double = 2
        var cacheReadMultiple: Double = 0.10
        /// Where this particular rate came from, when it is not the file's own `_source`.
        ///
        /// The table was Anthropic-only and one source line at the top covered it. It now also
        /// carries OpenAI rates, and a single `_source` would have made the file state something
        /// false about half its rows. Provenance belongs next to the number it describes — the
        /// same rule the interface follows for every figure it shows.
        var source: String?
        /// The largest conversation Claude Code runs this model at when nobody asked for `[1m]`.
        /// Absent where nothing here is certain, and then no percentage is shown.
        var context: Int?

        /// Written out because Swift's synthesised decoder ignores property defaults: a missing
        /// key is an error, not a default. Every row in the shipped file happened to spell both
        /// multiples out, so nothing revealed that until a row was added without them — and the
        /// failure is silent and total. `load()` catches the throw and returns `.fallback`, a
        /// six-model table, so one absent key does not cost one price, it costs **all** of them
        /// and quietly rewrites the figure the whole trophy page is built around.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            input = try c.decode(Double.self, forKey: .input)
            output = try c.decode(Double.self, forKey: .output)
            cacheWriteMultiple = try c.decodeIfPresent(Double.self, forKey: .cacheWriteMultiple) ?? 1.25
            cacheWriteHourMultiple = try c.decodeIfPresent(Double.self, forKey: .cacheWriteHourMultiple) ?? 2
            cacheReadMultiple = try c.decodeIfPresent(Double.self, forKey: .cacheReadMultiple) ?? 0.10
            source = try c.decodeIfPresent(String.self, forKey: .source)
            context = try c.decodeIfPresent(Int.self, forKey: .context)
        }

        init(input: Double, output: Double, cacheWriteMultiple: Double = 1.25,
             cacheReadMultiple: Double = 0.10, source: String? = nil, context: Int? = nil) {
            self.input = input; self.output = output
            self.cacheWriteMultiple = cacheWriteMultiple
            self.cacheReadMultiple = cacheReadMultiple
            self.source = source
            self.context = context
        }
    }

    struct Plan: Codable, Equatable {
        var display: String
        var USD: Double?
        var AUD: Double?
        func amount(_ currency: String) -> Double? { currency == "AUD" ? AUD : USD }
    }

    struct Subscriptions: Codable, Equatable {
        var plans: [String: Plan] = [:]
        var _source: String?
        var _checked: String?
        var _note: String?
    }

    var models: [String: Rate]
    var subscriptionMonthlyUSD: Double
    var subscriptions: Subscriptions?
    /// Where the table came from and when it was last checked against the source. Carried in the
    /// file so a stale price list can be recognised as one.
    var _source: String?
    var _checked: String?
    var _note: String?

    /// Only reached when the bundled file is missing or unreadable. Kept to the models most
    /// likely to be in a transcript rather than mirroring the whole table twice.
    static let fallback = Pricing(
        models: [
            "claude-opus-5-6":   .init(input: 4,  output: 20, cacheReadMultiple: 0.05, context: 1_000_000),
            "claude-opus-5-5":   .init(input: 4,  output: 20, cacheReadMultiple: 0.05, context: 1_000_000),
            "claude-opus-5":     .init(input: 5,  output: 25, context: 1_000_000),
            "claude-opus-4-8":   .init(input: 5,  output: 25, context: 1_000_000),
            "claude-fable-5-2":  .init(input: 8,  output: 40, cacheReadMultiple: 0.025, context: 1_000_000),
            "claude-fable-5":    .init(input: 10, output: 50, context: 1_000_000),
            "claude-fable-5-1":  .init(input: 10, output: 50, cacheReadMultiple: 0.025, context: 1_000_000),
            "claude-sonnet-5-6": .init(input: 2,  output: 10, cacheReadMultiple: 0.05, context: 1_000_000),
            "claude-sonnet-5":   .init(input: 2,  output: 10, context: 1_000_000),
            "claude-haiku-4-5":  .init(input: 1,  output: 5, context: 200_000),
        ],
        subscriptionMonthlyUSD: 20,
        subscriptions: Subscriptions(plans: [
            "pro": .init(display: "Pro", USD: 20),
            "max_5x": .init(display: "Max", USD: 100, AUD: 150),
            "max_20x": .init(display: "Ultra", USD: 200),
        ])
    )

    /// Which plan key the account's own words map to.
    ///
    /// `rateLimitTier` is the precise one — it distinguishes `max_5x` from `max_20x`, which
    /// `subscriptionType` ("max") does not, and getting that wrong is a factor of two in the
    /// figure the whole page is built around. `subscriptionType` is the fallback for records
    /// that predate the tier field.
    static func planKey(tier: String?, type: String?) -> String? {
        if let tier = tier?.lowercased() {
            if tier.contains("max_20x") || tier.contains("max20") { return "max_20x" }
            if tier.contains("max_5x") || tier.contains("max5") { return "max_5x" }
            if tier.contains("pro") { return "pro" }
        }
        switch type?.lowercased() {
        case "pro": return "pro"
        // Deliberately not guessed as a tier: "max" alone cannot say 5× from 20×, and choosing
        // one would silently halve or double the multiple.
        case "max": return nil
        default: return nil
        }
    }

    /// What to charge the reader for, or nil when nothing here can say.
    ///
    /// Nil is a real answer and the page renders it as one: no multiple at all, and a prompt to
    /// set the price. A ratio against a price nobody confirmed reads exactly as confidently as
    /// a correct one, which is what makes it worse than showing nothing.
    func subscription(planKey: String?, currency: String,
                      override: Double?, overrideUSD: Double?) -> Subscription? {
        let plan = planKey.flatMap { subscriptions?.plans[$0] }
        let display = plan?.display ?? planKey ?? L("pricing.subscription", "Subscription")
        let shown = override ?? plan?.amount(currency)
        // In USD the two are one amount. The reader's own USD figure used to change what the page
        // showed and leave the multiple on the table's price; and a USD figure typed earlier, while
        // the setting was on AUD, has no field on screen to be corrected in, so it is not used.
        let usd = currency == "USD" ? shown : (overrideUSD ?? plan?.USD)
        guard let shown, let usd, shown > 0, usd > 0 else { return nil }
        return Subscription(plan: planKey ?? "", display: display,
                            currency: currency, monthly: shown, monthlyUSD: usd)
    }

    /// The table this build came with.
    static let shipped: Pricing = read(Bundle.resources.url(forResource: "pricing", withExtension: "json"))
        ?? .fallback

    /// A file the reader put in Application Support wins over everything: it is theirs. Then the
    /// table `PriceFeed` downloaded, if there is one that may replace the shipped one; then that.
    static func load(downloaded: URL? = nil, now: Date = Date()) -> Pricing {
        let own = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PWE AI Bar/pricing.json")
        if let own = read(own) { return own.fillingContexts(from: shipped) }
        if let downloaded, let data = try? Data(contentsOf: downloaded),
           let p = PriceFeed.accept(data, over: shipped, now: now) { return p.fillingContexts(from: shipped) }
        return shipped
    }

    private static func read(_ url: URL?) -> Pricing? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Pricing.self, from: data)
    }

    /// A price list without context sizes, dropped in or downloaded, still changes only prices.
    func fillingContexts(from shipped: Pricing) -> Pricing {
        var out = self
        for (name, rate) in models where rate.context == nil {
            out.models[name]?.context = shipped.models[name]?.context
        }
        return out
    }

    /// The table's own name for a model id as a log spells it, or the id unchanged when nothing
    /// in the table is the same model.
    ///
    /// Logs do not always use the bare alias the table is keyed on. Snapshot ids carry a date
    /// (`claude-haiku-4-5-20251001`), Vertex writes it after an `@`, a context variant can
    /// trail as `[1m]`, and the 3.x generation put the family after the version
    /// (`claude-3-5-haiku-20241022`). An exact lookup priced every one of those at nothing.
    ///
    /// Deliberately **not** a prefix match. Versions here are dash-appended, so the longest key
    /// a name starts with is routinely a different model: `claude-opus-5` is a prefix of
    /// `claude-opus-5-5`, which costs less, and `claude-opus-4` of every later Opus 4, which cost
    /// a third as much. Only decorations that cannot change the model are removed.
    func canonical(_ model: String) -> String {
        if models[model] != nil { return model }
        var base = model
        if base.hasSuffix("]"), let open = base.lastIndex(of: "[") { base = String(base[..<open]) }
        // A trailing -YYYYMMDD or @YYYYMMDD. Checked by hand rather than by regular expression:
        // this runs once per logged turn on a cold scan.
        let utf8 = Array(base.utf8)
        if utf8.count > 9 {
            let sep = utf8[utf8.count - 9]
            if (sep == UInt8(ascii: "-") || sep == UInt8(ascii: "@")),
               utf8[(utf8.count - 8)...].allSatisfy({ $0 >= 48 && $0 <= 57 }) {
                base = String(decoding: utf8[..<(utf8.count - 9)], as: UTF8.self)
            }
        }
        if models[base] != nil { return base }
        // claude-3-5-haiku → claude-haiku-3-5
        let parts = base.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 4, parts[0] == "claude", parts[1].allSatisfy(\.isNumber),
           parts[2].allSatisfy(\.isNumber), ["haiku", "sonnet", "opus"].contains(parts[3]) {
            let swapped = "claude-\(parts[3])-\(parts[1])-\(parts[2])"
            if models[swapped] != nil { return swapped }
        }
        return model
    }

    /// What one turn would have cost at list price. Unknown models cost nothing rather than
    /// guessing — a wrong number in the trophy is worse than a missing one.
    ///
    /// `cacheWriteHour` is the part of `cacheWrite` that was written for an hour.
    func cost(model: String, input: Int, output: Int, cacheWrite: Int, cacheRead: Int,
              cacheWriteHour: Int = 0) -> Double {
        guard let r = models[model] ?? models[canonical(model)] else { return 0 }
        return (Double(input) * r.input
              + Double(output) * r.output
              + Double(cacheWrite - cacheWriteHour) * r.input * r.cacheWriteMultiple
              + Double(cacheWriteHour) * r.input * r.cacheWriteHourMultiple
              + Double(cacheRead) * r.input * r.cacheReadMultiple) / 1_000_000
    }
}
