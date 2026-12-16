import XCTest
@testable import Bauhaus

final class BauhausAPITests: XCTestCase {

    func testTodayImageURL() {
        let url = BauhausAPI.imageURL(for: Date())
        XCTAssertEqual(
            url.absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/today?format=jpeg"
        )
    }

    func testTodayMetadataURL() {
        let url = BauhausAPI.metadataURL(for: Date())
        XCTAssertEqual(
            url.absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/today.json"
        )
    }

    func testPastDateImageURL() {
        let date = date(year: 2026, month: 3, day: 20)
        let url = BauhausAPI.imageURL(for: date)
        XCTAssertEqual(
            url.absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/2026-03-20?format=jpeg"
        )
    }

    func testPastDateMetadataURL() {
        let date = date(year: 2026, month: 3, day: 1)
        let url = BauhausAPI.metadataURL(for: date)
        XCTAssertEqual(
            url.absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/2026-03-01.json"
        )
    }

    func testDateStringFormat() {
        let date = date(year: 2026, month: 1, day: 5)
        XCTAssertEqual(BauhausAPI.dateString(from: date), "2026-01-05")
    }

    func testTodayImageUsesProtocolCachePolicy() {
        let request = BauhausAPI.imageRequest(for: Date())
        XCTAssertEqual(request.cachePolicy, .useProtocolCachePolicy)
    }

    func testPastImageUsesCachedDataElseLoad() {
        let request = BauhausAPI.imageRequest(for: date(year: 2026, month: 3, day: 20))
        XCTAssertEqual(request.cachePolicy, .returnCacheDataElseLoad)
    }

    func testUnknownImageURLUsesProtocolCachePolicy() {
        let url = URL(string: "https://example.com/api/2026-03-20?format=jpeg")!
        XCTAssertEqual(BauhausAPI.imageCachePolicy(for: url), .useProtocolCachePolicy)
    }

    // MARK: - UTC days

    // The backend's days are UTC. 21:00 in California on Dec 14 is already Dec 15 there.
    func testDateStringIsTheUTCDayInAnyTimeZone() throws {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))

        let evening = utc("2026-12-15T05:00:00Z")
        XCTAssertEqual(BauhausAPI.dateString(from: evening), "2026-12-15")
        XCTAssertTrue(BauhausAPI.isToday(evening, now: utc("2026-12-15T23:59:00Z")))
        XCTAssertFalse(BauhausAPI.isToday(evening, now: utc("2026-12-16T00:00:00Z")))
        XCTAssertEqual(
            BauhausAPI.metadataURL(for: utc("2026-12-14T12:00:00Z"), now: evening).lastPathComponent,
            "2026-12-14.json"
        )
    }

    func testDayParsesOnlyCanonicalDays() {
        XCTAssertEqual(BauhausAPI.day(from: "2026-02-03"), utc("2026-02-03T00:00:00Z"))
        XCTAssertNil(BauhausAPI.day(from: "2026-2-3"))
        XCTAssertNil(BauhausAPI.day(from: "2026-02-30"))
        XCTAssertNil(BauhausAPI.day(from: "ca. 1834–35"))
        XCTAssertNil(BauhausAPI.day(from: ""))
    }

    func testDatedImageURLForToday() {
        XCTAssertEqual(
            BauhausAPI.imageURL(forDay: utc("2026-12-14T00:00:00Z")).absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/2026-12-14?format=jpeg"
        )
    }

    // Before the 04:00 UTC run, the newest published day is yesterday's.
    func testExpectedLatestDayAroundThePublish() {
        XCTAssertEqual(BauhausAPI.expectedLatestDay(now: utc("2026-12-15T02:00:00Z")), utc("2026-12-14T00:00:00Z"))
        XCTAssertEqual(BauhausAPI.expectedLatestDay(now: utc("2026-12-15T05:00:00Z")), utc("2026-12-15T00:00:00Z"))
    }

    func testRecentDaysEndAtLatestWithoutGaps() {
        let days = BauhausAPI.recentDays(endingAt: utc("2027-03-02T00:00:00Z")).map(BauhausAPI.dateString(from:))
        XCTAssertEqual(days, ["2027-03-02", "2027-03-01", "2027-02-28", "2027-02-27", "2027-02-26", "2027-02-25", "2027-02-24"])
    }

    // Top Shelf asked for (and showed blank tiles for) days before the archive's first day.
    func testRecentDaysStopAtTheArchiveStart() {
        XCTAssertEqual(BauhausAPI.dateString(from: BauhausAPI.archiveStart), "2026-11-09")
        let days = BauhausAPI.recentDays(endingAt: utc("2026-11-11T00:00:00Z")).map(BauhausAPI.dateString(from:))
        XCTAssertEqual(days, ["2026-11-11", "2026-11-10", "2026-11-09"])
    }

    // Background refresh used to run 6 h after backgrounding, often before the day's publish.
    func testNextRefreshDateFollowsThePublish() {
        XCTAssertEqual(BauhausAPI.nextRefreshDate(after: utc("2026-12-15T02:00:00Z")), utc("2026-12-15T04:30:00Z"))
        XCTAssertEqual(BauhausAPI.nextRefreshDate(after: utc("2026-12-15T05:00:00Z")), utc("2026-12-16T04:30:00Z"))
    }

    // The screen saver used to wait for a new local date, which comes before the publish in
    // most time zones, and then showed the previous day's art until the next midnight.
    func testScreenSaverRevalidatesOnAnInterval() {
        let loaded = utc("2026-12-15T00:00:00Z")
        XCTAssertTrue(BauhausAPI.shouldRevalidateToday(lastLoadedAt: nil, now: loaded))
        XCTAssertFalse(BauhausAPI.shouldRevalidateToday(lastLoadedAt: loaded, now: loaded.addingTimeInterval(60)))
        XCTAssertTrue(BauhausAPI.shouldRevalidateToday(lastLoadedAt: loaded, now: utc("2026-12-15T04:30:00Z")))
        XCTAssertTrue(BauhausAPI.shouldRevalidateToday(lastLoadedAt: loaded, now: loaded.addingTimeInterval(-60)))
    }

    // URLCache only stores responses up to about 5% of its disk size; a day's JPEG is ~5 MB.
    func testDiskCacheCanHoldADayImage() {
        XCTAssertGreaterThanOrEqual(BauhausAPI.cacheDiskCapacity / 20, 8 * 1024 * 1024)
    }

    // MARK: - Archive index

    func testArchiveURLAsksForOnePageOfEveryDay() {
        XCTAssertEqual(
            BauhausAPI.archiveURL.absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/archive?limit=1000"
        )
    }

    // The live response on 2026-12-16 (shortened): newest first, `oldest` since bauhaus#229.
    func testArchiveDecodesTheLiveShape() throws {
        let index = try archive("""
        {"dates":["2026-12-16","2026-12-15","2026-11-10","2026-11-09"],"count":4,"total":4,"oldest":"2026-11-09"}
        """)
        XCTAssertEqual(index.days.map(BauhausAPI.dateString(from:)), ["2026-11-09", "2026-11-10", "2026-12-15", "2026-12-16"])
        XCTAssertTrue(index.isComplete)
        XCTAssertEqual(BauhausAPI.dateString(from: index.start(now: utc("2026-12-16T12:00:00Z"))), "2026-11-09")
    }

    // One bad entry dropped the whole index, and with it every gap the app knew about.
    func testArchiveDropsBadEntriesNotTheIndex() throws {
        let index = try archive("""
        {"dates":["2026-12-02", 20261201, null, "2026-12-1", " 2026-11-30", "2026-02-30", {"d":1}, ["x"],
                  "2026-11-29", "2026-12-02", "2026-11-28T00:00:00Z"]}
        """)
        XCTAssertEqual(index.days.map(BauhausAPI.dateString(from:)), ["2026-11-29", "2026-12-02"])
    }

    func testArchiveWithoutDatesIsEmptyNotAnError() throws {
        XCTAssertEqual(try archive("{}").days, [])
        XCTAssertEqual(try archive(#"{"dates": "2026-12-01"}"#).days, [])
        XCTAssertThrowsError(try archive("[]"))
    }

    func testArchiveWithANextPageIsIncomplete() throws {
        XCTAssertFalse(try archive(#"{"dates":["2026-12-01"],"next":"/api/archive?limit=1000&before=2026-12-01"}"#).isComplete)
        XCTAssertTrue(try archive(#"{"dates":["2026-12-01"],"next":""}"#).isComplete)
        XCTAssertTrue(try archive(#"{"dates":["2026-12-01"],"next":null}"#).isComplete)
    }

    // bauhaus-android#208: the archive's start comes from `oldest`, believed only when it is an
    // exact day between the service's creation and today.
    func testArchiveStartIsValidated() throws {
        let now = utc("2026-12-16T12:00:00Z")
        func start(_ oldest: String) throws -> String {
            BauhausAPI.dateString(from: try archive(#"{"dates":["2026-12-16"],"next":"/x","oldest":\#(oldest)}"#).start(now: now))
        }
        XCTAssertEqual(try start(#""2026-10-01""#), "2026-10-01", "a backfill moves the start back")
        XCTAssertEqual(try start(#""2026-03-14""#), "2026-03-14")
        XCTAssertEqual(try start(#""2026-03-13""#), "2026-11-09", "before the service existed")
        XCTAssertEqual(try start(#""2026-12-17""#), "2026-11-09", "in the future")
        XCTAssertEqual(try start(#""2026-12-16""#), "2026-12-16")
        XCTAssertEqual(try start(#""2026-10-1""#), "2026-11-09")
        XCTAssertEqual(try start(#""2026-02-30""#), "2026-11-09")
        XCTAssertEqual(try start(#"" 2026-10-01""#), "2026-11-09")
        XCTAssertEqual(try start("20261001"), "2026-11-09")
        XCTAssertEqual(try start("null"), "2026-11-09")
    }

    func testCompleteArchiveWithoutOldestStartsAtItsFirstDay() throws {
        let now = utc("2026-12-16T12:00:00Z")
        XCTAssertEqual(BauhausAPI.dateString(from: try archive(#"{"dates":["2026-12-16","2026-11-20"]}"#).start(now: now)), "2026-11-20")
        XCTAssertEqual(BauhausAPI.dateString(from: try archive(#"{"dates":[]}"#).start(now: now)), "2026-11-09")
    }

    // A failed pipeline run leaves a day with no art; stepping lands on the days either side.
    func testArchiveStepsOverMissingDays() {
        let index = ArchiveIndex(days: ["2026-11-09", "2026-11-10", "2026-11-14", "2026-11-15"].map(day))
        let start = day("2026-11-09")
        XCTAssertEqual(index.day(before: day("2026-11-14"), start: start), day("2026-11-10"))
        XCTAssertEqual(index.day(before: day("2026-11-12"), start: start), day("2026-11-10"), "from a missing day")
        XCTAssertNil(index.day(before: day("2026-11-09"), start: start))
        XCTAssertNil(index.day(before: day("2026-11-10"), start: day("2026-11-10")))
        XCTAssertEqual(index.day(after: day("2026-11-10")), day("2026-11-14"))
        XCTAssertEqual(index.day(after: utc("2026-11-10T23:59:59Z")), day("2026-11-14"), "any time on the day")
        XCTAssertNil(index.day(after: day("2026-11-15")))
    }

    // Older than an incomplete page's oldest day, the days aren't known: step one at a time.
    func testIncompleteArchiveStepsDailyPastItsPage() {
        let index = ArchiveIndex(days: ["2026-11-20", "2026-11-22"].map(day), isComplete: false)
        let start = day("2026-11-09")
        XCTAssertEqual(index.day(before: day("2026-11-22"), start: start), day("2026-11-20"))
        XCTAssertEqual(index.day(before: day("2026-11-20"), start: start), day("2026-11-19"))
        XCTAssertEqual(index.day(before: day("2026-11-10"), start: start), day("2026-11-09"))
        XCTAssertNil(index.day(before: day("2026-11-09"), start: start))
    }

    // Top Shelf showed a blank tile for a day a failed run skipped.
    func testRecentDaysFromTheArchiveSkipMissingDays() {
        let index = ArchiveIndex(days: ["2026-12-01", "2026-12-03", "2026-12-04", "2026-12-06"].map(day))
        XCTAssertEqual(
            index.recentDays(endingAt: day("2026-12-06"), count: 3).map(BauhausAPI.dateString(from:)),
            ["2026-12-06", "2026-12-04", "2026-12-03"]
        )
        // Read before today's publish: today's day still leads.
        XCTAssertEqual(
            index.recentDays(endingAt: day("2026-12-07"), count: 3).map(BauhausAPI.dateString(from:)),
            ["2026-12-07", "2026-12-06", "2026-12-04"]
        )
        XCTAssertEqual(index.recentDays(endingAt: day("2026-12-06"), count: 0), [])
        XCTAssertEqual(index.recentDays(endingAt: day("2026-12-06"), count: -1), [])
        XCTAssertEqual(index.recentDays(endingAt: day("2026-12-01")).map(BauhausAPI.dateString(from:)), ["2026-12-01"])
    }

    /// Seeded fuzz: random JSON values where the archive fields belong never crash the decode,
    /// and whatever decodes is sorted, unique, UTC midnight, and starts at a believable day.
    func testArchiveDecodeFuzz() {
        var rng = SplitMix64(seed: 0xA2C_41E)
        let now = utc("2026-12-16T12:00:00Z")
        let cases = ProcessInfo.processInfo.environment["PROPERTY_CASES"].flatMap(Int.init) ?? 2_000
        for index in 0..<cases {
            var fields: [String] = []
            if rng.next() % 4 != 0 {
                let entries = (0..<Int(rng.next() % 12)).map { _ in Self.fuzzValue(&rng, depth: 1) }
                fields.append(#""dates":"# + (rng.next() % 8 == 0 ? Self.fuzzValue(&rng, depth: 0) : "[\(entries.joined(separator: ","))]"))
            }
            if rng.next() % 2 == 0 { fields.append(#""next":"# + Self.fuzzValue(&rng, depth: 0)) }
            if rng.next() % 2 == 0 { fields.append(#""oldest":"# + Self.fuzzValue(&rng, depth: 0)) }
            let json = "{\(fields.joined(separator: ","))}"
            guard let decoded = try? archive(json) else { continue }
            XCTAssertEqual(decoded.days, decoded.days.sorted(), json)
            XCTAssertEqual(Set(decoded.days).count, decoded.days.count, json)
            XCTAssertTrue(decoded.days.allSatisfy { BauhausAPI.utcCalendar.startOfDay(for: $0) == $0 }, json)
            let start = decoded.start(now: now)
            XCTAssertTrue(start == BauhausAPI.archiveStart
                || (start >= BauhausAPI.archiveStartFloor && start <= now), "case \(index): \(json)")
        }
    }

    static func fuzzValue(_ rng: inout SplitMix64, depth: Int) -> String {
        let days = ["2026-11-09", "2026-12-16", "2026-03-14", "2026-03-13", "2027-01-01", "2026-02-29",
                    "2026-1-09", "0000-00-00", "9999-12-31", "2026-11-09T00:00:00Z", "", " 2026-11-10", "2026-11-10 "]
        switch rng.next() % 9 {
        case 0, 1, 2: return "\"\(days[Int(rng.next() % UInt64(days.count))])\""
        case 3: return String(Int64(bitPattern: rng.next()) % 100_000_000)
        case 4: return "null"
        case 5: return rng.next() % 2 == 0 ? "true" : "1e400"
        case 6: return depth > 0 ? "[\(fuzzValue(&rng, depth: depth - 1))]" : "[]"
        case 7: return depth > 0 ? "{\"dates\":\(fuzzValue(&rng, depth: depth - 1))}" : "{}"
        default:
            let scalars = (0..<Int(rng.next() % 12)).compactMap { _ in UnicodeScalar(UInt32(rng.next() % 0x2FF)) }
                .filter { $0 != "\"" && $0 != "\\" && $0.value >= 0x20 }
            return "\"\(String(String.UnicodeScalarView(scalars)))\""
        }
    }

    // MARK: - Helpers

    private func archive(_ json: String) throws -> ArchiveIndex {
        try JSONDecoder().decode(ArchiveIndex.self, from: Data(json.utf8))
    }

    private func day(_ string: String) -> Date {
        BauhausAPI.day(from: string)!
    }

    private func utc(_ string: String) -> Date {
        ISO8601DateFormatter().date(from: string)!
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        // Midday UTC: local midday is the previous UTC day east of UTC+12 (Kiritimati is +14).
        return BauhausAPI.utcCalendar.date(from: components)!
    }
}
