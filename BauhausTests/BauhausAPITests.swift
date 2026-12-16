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

    // MARK: - Helpers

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
