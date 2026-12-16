import XCTest
@testable import Bauhaus

@MainActor
final class ArtworkViewModelTests: XCTestCase {

    private var viewModel: ArtworkViewModel!

    override func setUp() {
        super.setUp()
        viewModel = ArtworkViewModel()
    }

    override func tearDown() {
        viewModel = nil
        super.tearDown()
    }

    func testInitialState() {
        XCTAssertNil(viewModel.metadata)
        XCTAssertFalse(viewModel.isLoading)
        XCTAssertNil(viewModel.error)
    }

    func testImageURL() {
        XCTAssertEqual(
            viewModel.imageURL.absoluteString,
            "https://bauhaus.cascadiacollections.workers.dev/api/today?format=jpeg"
        )
    }

    func testSuccessfulLoadUpdatesMetadataAndStopsLoading() async {
        let metadata = ArtworkMetadata(
            title: "Test",
            artist: "Artist",
            date: BauhausAPI.dateString(from: Date()),
            styleTitle: "Style",
            styleArtist: "Style Artist"
        )
        viewModel = ArtworkViewModel(api: MockAPI(result: .success(metadata)))

        await viewModel.load()

        XCTAssertEqual(viewModel.metadata?.title, "Test")
        XCTAssertFalse(viewModel.isLoading)
        XCTAssertNil(viewModel.error)
    }

    func testMissingPastArtworkIsNotReportedAsStillGenerating() async {
        viewModel = ArtworkViewModel(api: MockAPI(result: .failure(BauhausAPI.APIError.notFound)))
        viewModel.currentDate = Calendar.current.date(byAdding: .day, value: -1, to: Date())!

        await viewModel.load()

        XCTAssertFalse(viewModel.isNotYetGenerated)
        XCTAssertEqual(viewModel.error, "Artwork isn't available for this date.")
        XCTAssertFalse(viewModel.isLoading)
    }
}

// MARK: - Days, refresh and prefetch

@MainActor
final class ArtworkViewModelDayTests: XCTestCase {

    private var savedTimeZone: TimeZone!

    override func setUp() {
        super.setUp()
        savedTimeZone = NSTimeZone.default
    }

    override func tearDown() {
        NSTimeZone.default = savedTimeZone
        super.tearDown()
    }

    // 02:00 UTC: today's run hasn't published, so /api/today is still Dec 14's art.
    // Going back must show Dec 13, not Dec 14 a second time.
    func testPreviousDayBeforePublishDoesNotRepeatTheLatest() async {
        let clock = TestClock("2026-12-15T02:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-14")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })

        await viewModel.load()
        viewModel.goToPreviousDay()

        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-13")
    }

    // 21:00 in California is 05:00 UTC the next day, after the publish: today shows Dec 15,
    // and the local "yesterday" (Dec 13) used to skip Dec 14 entirely.
    func testPreviousDayInTheEveningWestOfUTCDoesNotSkipADay() async throws {
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let clock = TestClock("2026-12-15T05:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-15")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })

        await viewModel.load()
        viewModel.goToPreviousDay()

        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-14")
        XCTAssertTrue(viewModel.currentDayText.contains("14"), viewModel.currentDayText)
    }

    // `date` is the artwork's own date. Read as the latest day, an ISO-looking one
    // ("1888-10-16") anchored history in 1888 and blocked the way forward.
    func testLatestDayComesFromPublishedDateNotArtworkDate() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-15", artworkDate: "1888-10-16")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })

        await viewModel.load()
        viewModel.goToPreviousDay()
        XCTAssertTrue(viewModel.canGoForward)
        viewModel.goToNextDay()

        XCTAssertTrue(viewModel.isViewingToday)
        XCTAssertFalse(viewModel.canGoForward)
    }

    func testHistoryWindowIsSevenPublishedDays() async {
        let clock = TestClock("2026-12-15T02:00:00Z")
        let viewModel = ArtworkViewModel(api: ClockedMockAPI(latest: "2026-12-14"), now: { clock.now })
        await viewModel.load()

        for _ in 0..<6 { viewModel.goToPreviousDay() }

        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-08")
        XCTAssertFalse(viewModel.canGoBack)
    }

    // `async let _ =` children are cancelled when their scope ends, which aborted every
    // history prefetch as soon as it started.
    func testHistoryPrefetchRunsToCompletion() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-15")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })

        await viewModel.load()

        XCTAssertEqual(api.completedPrefetches, 6)
        XCTAssertEqual(api.cancelledPrefetches, 0)
    }

    // A TV left on the app, or resumed the next morning, kept showing the day it loaded first.
    func testRefreshPicksUpTheNextDay() async {
        let clock = TestClock("2026-12-14T23:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-14")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()

        await viewModel.refresh()
        XCTAssertEqual(viewModel.imageRevision, 0, "Same day: the image must not reload")

        clock.now = ISO8601DateFormatter().date(from: "2026-12-15T07:00:00Z")!
        api.latest = "2026-12-15"
        await viewModel.refresh()

        XCTAssertEqual(viewModel.metadata?.publishedDate, "2026-12-15")
        XCTAssertEqual(viewModel.imageRevision, 1)
        XCTAssertTrue(viewModel.isViewingToday)
    }

    func testRefreshLeavesAChosenPastDayAlone() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-15")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()
        viewModel.goToPreviousDay()
        let pastDay = viewModel.currentDate

        api.latest = "2026-12-16"
        await viewModel.refresh()

        XCTAssertEqual(viewModel.currentDate, pastDay)
        XCTAssertEqual(viewModel.imageRevision, 0)
    }

    // MARK: - Publish-day boundary, archive start and deep links

    // 18:00 in California is 02:00 UTC, before the 04:30 publish: the Top Shelf "Today" tile
    // links to Dec 14. It opened as a past day, labelled "December 14" over today's art, and
    // "next" showed the same art again.
    func testTodayTileBeforePublishOpensToday() async {
        let clock = TestClock("2026-12-15T02:00:00Z")
        let viewModel = ArtworkViewModel(api: ClockedMockAPI(latest: "2026-12-14"), now: { clock.now })
        await viewModel.load()
        viewModel.goToPreviousDay()

        viewModel.open(day: day("2026-12-14"))

        XCTAssertTrue(viewModel.isViewingToday)
        XCTAssertFalse(viewModel.canGoForward)
        viewModel.goToPreviousDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-13")
    }

    func testOlderTileOpensThatDay() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let viewModel = ArtworkViewModel(api: ClockedMockAPI(latest: "2026-12-15"), now: { clock.now })
        await viewModel.load()

        viewModel.open(day: day("2026-12-12"))

        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-12")
        XCTAssertFalse(viewModel.isViewingToday)
    }

    func testDeepLinkAfterTheLatestDayOpensToday() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let viewModel = ArtworkViewModel(api: ClockedMockAPI(latest: "2026-12-15"), now: { clock.now })
        await viewModel.load()
        viewModel.goToPreviousDay()

        viewModel.open(day: day("2099-01-01"))

        XCTAssertTrue(viewModel.isViewingToday)
    }

    func testDeepLinkBeforeTheArchiveIsIgnored() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let viewModel = ArtworkViewModel(api: ClockedMockAPI(latest: "2026-12-15"), now: { clock.now })
        await viewModel.load()

        viewModel.open(day: day("2026-11-08"))

        XCTAssertTrue(viewModel.isViewingToday)
        XCTAssertNotNil(viewModel.metadata)
    }

    // The archive starts on 2026-11-09; the day before is a 404.
    func testHistoryStopsAtTheArchiveStart() async {
        let clock = TestClock("2026-11-11T12:00:00Z")
        let api = ClockedMockAPI(latest: "2026-11-11")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()

        viewModel.goToPreviousDay()
        viewModel.goToPreviousDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-11-09")
        XCTAssertFalse(viewModel.canGoBack)
        viewModel.goToPreviousDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-11-09")
        XCTAssertEqual(api.completedPrefetches, 2, "Only Nov 9 and Nov 10 exist before Nov 11")
    }

    // When /api/today.json can't be read, the anchor is the day the publish time says is
    // newest. Before 04:30 UTC that is yesterday's date, which /api/today is still showing.
    func testUnreadableTodayBeforePublishDoesNotRepeatTheLatest() async {
        let clock = TestClock("2026-12-15T02:00:00Z")
        let viewModel = ArtworkViewModel(
            api: MockAPI(result: .failure(URLError(.notConnectedToInternet))), now: { clock.now }
        )
        await viewModel.load()

        viewModel.goToPreviousDay()

        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-13")
    }

    /// Seeded property: random instants from the archive start into 2027, a publish 0-6 h after
    /// 04:00 UTC, and random steps (back, next, today, deep links from before the archive to
    /// after today). The day on screen is always a published day, the past-day label shows
    /// exactly when it isn't the latest, and nothing is asked for before the archive or after
    /// the latest day. Set PROPERTY_CASES to run more.
    func testNavigationStaysOnPublishedDays() async {
        let cases = ProcessInfo.processInfo.environment["PROPERTY_CASES"].flatMap(Int.init) ?? 300
        var rng = SplitMix64(seed: 0xBA0_4A05)
        let cal = BauhausAPI.utcCalendar
        let start = BauhausAPI.archiveStart.timeIntervalSince1970
        for index in 0..<cases {
            let now = Date(timeIntervalSince1970: start + Double(rng.next() % (140 * 86_400)))
            let lag = Double(rng.next() % (6 * 3_600))
            let publishedToday = cal.startOfDay(for: now).addingTimeInterval(4 * 3_600 + lag) <= now
            let latest = publishedToday ? cal.startOfDay(for: now) : cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!
            guard latest >= BauhausAPI.archiveStart else { continue }
            let api = ClockedMockAPI(latest: BauhausAPI.dateString(from: latest))
            let viewModel = ArtworkViewModel(api: api, now: { now })
            await viewModel.load()

            for step in 0..<24 {
                switch rng.next() % 4 {
                case 0: viewModel.goToPreviousDay()
                case 1: viewModel.goToNextDay()
                case 2: viewModel.returnToToday()
                default:
                    let offset = Int(rng.next() % 30) - 22
                    viewModel.open(day: cal.date(byAdding: .day, value: offset, to: latest)!)
                }
                let shown = viewModel.isViewingToday ? latest : cal.startOfDay(for: viewModel.currentDate)
                let context = "case \(index) step \(step) now \(now) latest \(latest)"
                XCTAssertGreaterThanOrEqual(shown, BauhausAPI.archiveStart, context)
                XCTAssertLessThanOrEqual(shown, latest, context)
                XCTAssertEqual(viewModel.isViewingToday, shown == latest, "past-day label on the latest art, \(context)")
                if index % 8 == 0 { await Task.yield() }
            }
            XCTAssertEqual(api.outOfRangeRequests, [], "case \(index)")
            if !api.outOfRangeRequests.isEmpty { return }
        }
    }

    private func day(_ string: String) -> Date {
        BauhausAPI.day(from: string)!
    }
}

/// Deterministic generator for the seeded property tests.
private struct SplitMix64 {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private final class TestClock {
    var now: Date

    init(_ iso8601: String) {
        now = ISO8601DateFormatter().date(from: iso8601)!
    }
}

/// Serves one artwork per UTC day up to `latest`, like the backend.
private final class ClockedMockAPI: BauhausAPIProtocol, @unchecked Sendable {
    var latest: String
    let artworkDate: String
    private let lock = NSLock()
    private var completed = 0
    private var cancelled = 0

    init(latest: String, artworkDate: String = "ca. 1834–35") {
        self.latest = latest
        self.artworkDate = artworkDate
    }

    var completedPrefetches: Int { lock.withLock { completed } }
    var cancelledPrefetches: Int { lock.withLock { cancelled } }
    /// Past days asked for that have no art: before the archive, or after the latest day
    /// without being a request for today.
    var outOfRangeRequests: [String] { lock.withLock { outOfRange } }
    private var outOfRange: [String] = []

    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata {
        let requested = BauhausAPI.dateString(from: date)
        if date < BauhausAPI.archiveStart {
            lock.withLock { outOfRange.append(requested) }
            throw BauhausAPI.APIError.notFound
        }
        // The view model asks for "today" with the current date; serve the latest day.
        let day = requested > latest ? latest : requested
        return ArtworkMetadata(
            title: "Art \(day)", artist: "Artist", date: artworkDate,
            styleTitle: "Style", styleArtist: "Style Artist", publishedDate: day
        )
    }

    func prefetchImage(for date: Date) async {
        try? await Task.sleep(nanoseconds: 1_000_000)
        let wasCancelled = Task.isCancelled
        lock.withLock {
            if wasCancelled { cancelled += 1 } else { completed += 1 }
        }
    }
}

private struct MockAPI: BauhausAPIProtocol {
    let result: Result<ArtworkMetadata, Error>

    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata {
        try result.get()
    }

    func prefetchImage(for date: Date) async {}
}
