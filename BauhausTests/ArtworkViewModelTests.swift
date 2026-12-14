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

    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata {
        let requested = BauhausAPI.dateString(from: date)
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
