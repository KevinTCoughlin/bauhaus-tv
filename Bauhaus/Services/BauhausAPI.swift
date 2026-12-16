import Foundation

protocol BauhausAPIProtocol {
    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata
    func prefetchImage(for date: Date) async
    func fetchArchive() async throws -> ArchiveIndex
}

extension BauhausAPIProtocol {
    /// A client without an archive index browses day by day back to `BauhausAPI.archiveStart`.
    func fetchArchive() async throws -> ArchiveIndex {
        throw BauhausAPI.APIError.notFound
    }
}

final class BauhausAPI: BauhausAPIProtocol {
    static let shared = BauhausAPI()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache.shared
        config.requestCachePolicy = .useProtocolCachePolicy
        session = URLSession(configuration: config)
    }

    /// URLCache only stores a response that fits in about 5% of its disk capacity, and a
    /// day's JPEG is around 5 MB. At the old 50 MB (a 2.5 MB ceiling) no image was ever
    /// cached, so every visit and every prefetch downloaded it again. 200 MB allows 10 MB.
    static let cacheDiskCapacity = 200 * 1024 * 1024

    static func configureSharedCache() {
        URLCache.shared = URLCache(
            memoryCapacity: 10 * 1024 * 1024,
            diskCapacity: cacheDiskCapacity,
            diskPath: "bauhaus"
        )
    }

    // MARK: - URL builders

    private static let baseURL = URL(string: "https://bauhaus.cascadiacollections.workers.dev")!

    static func imageURL(for date: Date = Date(), now: Date = Date()) -> URL {
        if isToday(date, now: now) {
            return jpegURL(path: "api/today")
        }
        return imageURL(forDay: date)
    }

    /// The immutable dated image URL, even for today's date.
    static func imageURL(forDay date: Date) -> URL {
        jpegURL(path: "api/\(dateString(from: date))")
    }

    private static func jpegURL(path: String) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "format", value: "jpeg")]
        return components.url!
    }

    /// One page of `/api/archive` holds up to 1,000 days (the Worker's maximum), which is every
    /// published day for years; a longer archive is stepped through day by day past the page.
    static let archiveURL: URL = {
        var components = URLComponents(url: baseURL.appendingPathComponent("api/archive"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "limit", value: "1000")]
        return components.url!
    }()

    static func metadataURL(for date: Date = Date(), now: Date = Date()) -> URL {
        if isToday(date, now: now) {
            return baseURL.appendingPathComponent("api/today.json")
        }
        return baseURL.appendingPathComponent("api/\(dateString(from: date)).json")
    }

    // MARK: - Days

    /// The backend publishes one artwork per UTC calendar day, and every date in its URLs
    /// and metadata is that UTC day. Using the viewer's local calendar instead skipped or
    /// repeated a day whenever the local date and the UTC date differ.
    static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        return cal
    }()

    static func isToday(_ date: Date, now: Date = Date()) -> Bool {
        utcCalendar.isDate(date, inSameDayAs: now)
    }

    static func dateString(from date: Date) -> String {
        iso8601DateFormatter.string(from: date)
    }

    /// Parses a YYYY-MM-DD day to UTC midnight. Rejects strings that don't round-trip.
    static func day(from string: String) -> Date? {
        guard let date = iso8601DateFormatter.date(from: string),
              dateString(from: date) == string
        else { return nil }
        return date
    }

    /// Cached POSIX date formatter for YYYY-MM-DD strings, in UTC like the backend.
    static let iso8601DateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = utcCalendar
        f.timeZone = .gmt
        return f
    }()

    /// The first published day, for when `/api/archive` can't be read: its `oldest` on 2026-12-16.
    /// `/api/2026-11-08.json` is a 404. The archive's own `oldest` wins once read (bauhaus#229,
    /// the same order as bauhaus-android#208), so a backfill needs no app update.
    static let archiveStart: Date = utcDay(year: 2026, month: 11, day: 9)

    /// No artwork is older than the service (the bauhaus repository dates from 2026-03-14), so an
    /// `oldest` before this is a bad response, not a backfill. bauhaus-android's ARCHIVE_START_FLOOR.
    static let archiveStartFloor: Date = utcDay(year: 2026, month: 3, day: 14)

    private static func utcDay(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents(year: year, month: month, day: day)
        components.timeZone = .gmt
        return utcCalendar.date(from: components) ?? .distantPast
    }

    /// generate.yml publishes at 04:00 UTC and is done by about 04:16.
    static let publishTimeUTC = DateComponents(hour: 4, minute: 30)

    /// The newest day that should be published at `now`, for when /api/today.json can't be read.
    static func expectedLatestDay(now: Date = Date()) -> Date {
        let today = utcCalendar.startOfDay(for: now)
        guard let publish = utcCalendar.date(byAdding: publishTimeUTC, to: today),
              now < publish
        else { return today }
        return utcCalendar.date(byAdding: .day, value: -1, to: today) ?? today
    }

    /// The `count` published days ending at `latest`, newest first, none before `archiveStart`.
    static func recentDays(endingAt latest: Date, count: Int = 7) -> [Date] {
        let day = utcCalendar.startOfDay(for: latest)
        return (0..<max(count, 0))
            .compactMap { utcCalendar.date(byAdding: .day, value: -$0, to: day) }
            .filter { $0 >= archiveStart }
    }

    /// When background refresh should next run: just after the next publish, so it warms
    /// the cache with the new day rather than re-reading the one already shown.
    static func nextRefreshDate(after now: Date) -> Date {
        utcCalendar.nextDate(after: now, matching: publishTimeUTC, matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(6 * 3600)
    }

    /// How often the screen saver revalidates /api/today. The art changes at 04:00 UTC (or a
    /// 10:00 retry), not at local midnight; with the ETag an unchanged image costs a 304.
    static let todayRevalidationInterval: TimeInterval = 30 * 60

    static func shouldRevalidateToday(lastLoadedAt: Date?, now: Date) -> Bool {
        guard let lastLoadedAt else { return true }
        return now < lastLoadedAt || now.timeIntervalSince(lastLoadedAt) >= todayRevalidationInterval
    }

    // MARK: - Errors

    enum APIError: LocalizedError {
        case notFound
        case invalidResponse
        case httpError(Int)

        var errorDescription: String? {
            switch self {
            case .notFound: return "Artwork isn't available for this date."
            case .invalidResponse: return "The server returned an invalid response."
            case .httpError(let code): return "Server error (\(code))."
            }
        }
    }

    // MARK: - Fetch

    func fetchMetadata(for date: Date = Date()) async throws -> ArtworkMetadata {
        let (data, response) = try await session.data(from: Self.metadataURL(for: date))
        try validate(response)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ArtworkMetadata.self, from: data)
    }

    func fetchArchive() async throws -> ArchiveIndex {
        let (data, response) = try await session.data(from: Self.archiveURL)
        try validate(response)
        return try JSONDecoder().decode(ArchiveIndex.self, from: data)
    }

    func fetchImageData(for date: Date) async throws -> Data {
        try await fetchImageData(using: Self.imageRequest(for: date))
    }

    func fetchImageData(from url: URL) async throws -> Data {
        try await fetchImageData(using: Self.imageRequest(for: url))
    }

    static func imageRequest(for date: Date) -> URLRequest {
        imageRequest(for: imageURL(for: date))
    }

    static func imageRequest(for url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: imageCachePolicy(for: url))
    }

    static func imageCachePolicy(for url: URL) -> URLRequest.CachePolicy {
        let components = url.pathComponents.filter { $0 != "/" }
        guard url.scheme == baseURL.scheme,
              url.host == baseURL.host,
              components.count == 2,
              components[0] == "api",
              let date = iso8601DateFormatter.date(from: components[1]),
              dateString(from: date) == components[1]
        else {
            return .useProtocolCachePolicy
        }
        return .returnCacheDataElseLoad
    }

    private func fetchImageData(using request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try validate(response)
        return data
    }

    /// Prefetch the image into the shared URLCache so AsyncImage serves it from cache.
    func prefetchImage(for date: Date) async {
        let request = Self.imageRequest(for: date)

        if request.cachePolicy == .returnCacheDataElseLoad,
           URLCache.shared.cachedResponse(for: request) != nil {
            return
        }

        _ = try? await fetchImageData(using: request)
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        switch http.statusCode {
        case 200...299: return
        case 404: throw APIError.notFound
        default: throw APIError.httpError(http.statusCode)
        }
    }
}

// MARK: - Archive index

/// One page of `GET /api/archive`: the days that have published artwork.
///
/// Publishing is daily but not gap-free: a failed pipeline run leaves a day with no art, so a
/// later day existing says nothing about an earlier one. History steps between the days listed
/// here rather than assuming every day exists, and starts at the archive's reported `oldest`.
struct ArchiveIndex: Equatable, Sendable {
    /// Published days at UTC midnight, oldest first, without duplicates. Entries that are not
    /// exact YYYY-MM-DD days are dropped.
    let days: [Date]
    /// `oldest` as the service sent it: the archive's first day, the same on every page.
    /// Read it through `start(now:)`, which validates it.
    let oldest: String?
    /// False when the service has older days than this page lists (`next` is set).
    let isComplete: Bool

    init(days: [Date], oldest: String? = nil, isComplete: Bool = true) {
        let utc = BauhausAPI.utcCalendar
        self.days = Array(Set(days.map { utc.startOfDay(for: $0) })).sorted()
        self.oldest = oldest
        self.isComplete = isComplete
    }

    /// The first day history may show: `oldest` when it is believable (an exact YYYY-MM-DD day,
    /// not before the service existed and not after today's UTC date), else the oldest listed
    /// day of a complete index, else the built-in `BauhausAPI.archiveStart`.
    func start(now: Date) -> Date {
        let today = BauhausAPI.utcCalendar.startOfDay(for: now)
        let believable = { (day: Date) in day >= BauhausAPI.archiveStartFloor && day <= today }
        if let reported = oldest.flatMap(BauhausAPI.day(from:)), believable(reported) {
            return reported
        }
        if isComplete, let first = days.first, believable(first) {
            return first
        }
        return BauhausAPI.archiveStart
    }

    /// The published day before `day`, or nil when there is none at or after `start`. Past the
    /// oldest day of an incomplete page the days are unknown, so it steps back one day.
    func day(before day: Date, start: Date) -> Date? {
        let day = BauhausAPI.utcCalendar.startOfDay(for: day)
        if let found = days.last(where: { $0 < day }) {
            return found >= start ? found : nil
        }
        guard !isComplete,
              let previous = BauhausAPI.utcCalendar.date(byAdding: .day, value: -1, to: day),
              previous >= start
        else { return nil }
        return previous
    }

    /// The published day after `day`, or nil when the index lists none (the newest day is next).
    func day(after day: Date) -> Date? {
        let day = BauhausAPI.utcCalendar.startOfDay(for: day)
        return days.first { $0 > day }
    }

    /// The `count` published days ending at `latest`, newest first. `latest` comes from
    /// /api/today.json and leads even when this index was read before it was published.
    func recentDays(endingAt latest: Date, count: Int = 7) -> [Date] {
        guard count > 0 else { return [] }
        let latest = BauhausAPI.utcCalendar.startOfDay(for: latest)
        return [latest] + days.filter { $0 < latest }.reversed().prefix(count - 1)
    }
}

extension ArchiveIndex: Decodable {
    private enum CodingKeys: String, CodingKey {
        case dates, next, oldest
    }

    /// Lenient like the metadata: a bad entry is dropped, not the whole index.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var days: [Date] = []
        if var dates = try? container.nestedUnkeyedContainer(forKey: .dates) {
            while !dates.isAtEnd {
                if let text = try? dates.decode(String.self) {
                    if let day = BauhausAPI.day(from: text) { days.append(day) }
                } else if (try? dates.decode(Skipped.self)) == nil {
                    break
                }
            }
        }
        let next = (try? container.decodeIfPresent(String.self, forKey: .next)) ?? nil
        let oldest = (try? container.decodeIfPresent(String.self, forKey: .oldest)) ?? nil
        self.init(
            days: days,
            oldest: oldest,
            isComplete: next.map { $0.trimmingCharacters(in: .whitespaces).isEmpty } ?? true
        )
    }

    /// Consumes one array element of any type.
    private struct Skipped: Decodable {
        init(from decoder: Decoder) throws {}
    }
}
