import Foundation

/// The price table, kept current between releases (from 1.8.1).
///
/// A new model costs nothing on the trophy page until the table has a row for it, and the table
/// used to travel only inside the app: Opus 5.6 sat at $0 until 1.7.1. So the same file is also
/// published at `address`, and a copy that has updates switched on asks for it once a day.
///
/// **It asks only with that switch on.** Same host, same day, same consent as the version list,
/// and nothing more in the request: one GET, no query, no cookies, and a User-Agent that is the
/// app's name and version. Spelled out because the default one adds the Darwin version, and
/// Settings says what a request carries.
///
/// The file is not signed. HTTPS says who sent it, and all it can change is the money on the trophy
/// page and what the context percentage is measured against; `accept` bounds both. Anything that fails there is dropped and the
/// table already in use stays.
@MainActor
final class PriceFeed {
    static let shared = PriceFeed()

    nonisolated static let address = URL(string: "https://pwestudio.site/aibar/prices.json")!
    nonisolated static let day: TimeInterval = 86_400
    /// When nothing answered at all: a Mac that was offline should not wait for tomorrow.
    nonisolated static let retry: TimeInterval = 3_600
    nonisolated static let sizeLimit = 262_144
    private static let askedKey = "pricesAskedAt"

    /// What everything is priced with.
    private(set) var table: Pricing

    private let file: URL
    private let defaults: UserDefaults
    private let fetch: (URLRequest) async throws -> (Data, URLResponse)
    private var asking = false
    private var notBefore = Date.distantPast

    init(file: URL? = nil, defaults: UserDefaults = .standard,
         fetch: ((URLRequest) async throws -> (Data, URLResponse))? = nil) {
        self.file = file ?? Self.defaultFile
        self.defaults = defaults
        self.fetch = fetch ?? { try await Self.session.data(for: $0) }
        table = Pricing.load(downloaded: self.file)
    }

    nonisolated static var defaultFile: URL {
        (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("PWE AI Bar/prices.json")
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c)
    }()

    nonisolated static func request(version: String) -> URLRequest {
        var r = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData)
        r.setValue("PWE AI Bar/\(version)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// Asks when a day has passed and the switch is on. True when the table in use changed.
    func refreshIfDue(consent: Bool, now: Date = Date()) async -> Bool {
        guard consent, !asking, now >= notBefore else { return false }
        // A date in the future is a clock that was wrong when it was written, not an answer.
        if let asked = defaults.object(forKey: Self.askedKey) as? Date,
           asked <= now, now.timeIntervalSince(asked) < Self.day { return false }
        asking = true
        defer { asking = false }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard let (data, response) = try? await fetch(Self.request(version: version)) else {
            notBefore = now.addingTimeInterval(Self.retry)
            return false
        }
        // Any answer uses up the day, a refusal included: asking again sooner is not what the
        // switch says, and a bad file is mended on the site, not by asking for it more often.
        defaults.set(now, forKey: Self.askedKey)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              Self.accept(data, over: Pricing.shipped, now: now) != nil else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return false }
        let new = Pricing.load(downloaded: file, now: now)
        guard new != table else { return false }
        table = new
        return true
    }

    /// The downloaded table, when it may stand in for the one the app came with.
    ///
    /// Not older than that one, or a file left in Caches would undo an app update. Every model the
    /// app knows is still in it, or a cut-down file would set months of history to $0. And every
    /// number is one a price list could hold: a slipped decimal is not caught here, a negative, an
    /// infinity or a price per token is.
    nonisolated static func accept(_ data: Data, over shipped: Pricing, now: Date = Date()) -> Pricing? {
        guard data.count <= sizeLimit,
              let p = try? JSONDecoder().decode(Pricing.self, from: data),
              let checked = p._checked, let date = day(checked),
              date <= now.addingTimeInterval(2 * day),
              checked >= (shipped._checked ?? ""),
              Set(shipped.models.keys).isSubset(of: p.models.keys) else { return nil }
        let sane = p.models.values.allSatisfy { r in
            (0.001...1_000).contains(r.input) && (0.001...5_000).contains(r.output)
                && [r.cacheWriteMultiple, r.cacheWriteHourMultiple, r.cacheReadMultiple]
                    .allSatisfy { (0...10).contains($0) }
                && r.context.map { (10_000...10_000_000).contains($0) } ?? true
        }
        let plans = p.subscriptions?.plans ?? [:]
        guard sane, Set((shipped.subscriptions?.plans ?? [:]).keys).isSubset(of: plans.keys),
              plans.values.allSatisfy({ [$0.USD, $0.AUD].allSatisfy { $0.map { (1...10_000).contains($0) } ?? true } })
        else { return nil }
        return p
    }

    /// `2026-12-22`, and only that: the two tables' dates are compared as text.
    private nonisolated static func day(_ text: String) -> Date? {
        guard text.utf8.count == 10 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        guard let date = f.date(from: text), f.string(from: date) == text else { return nil }
        return date
    }
}
