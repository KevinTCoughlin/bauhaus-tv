import XCTest
@testable import Bauhaus

@MainActor
final class HistoryNavigationTests: XCTestCase {

    private var viewModel: ArtworkViewModel!

    /// Midday UTC on a fixed day, and an offline API. With the real clock these tests changed
    /// meaning between 00:00 and 04:30 UTC, and every navigation hit the live Worker.
    private static let now = ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z")!

    override func setUp() {
        super.setUp()
        viewModel = ArtworkViewModel(api: OfflineAPI(), now: { Self.now })
    }

    override func tearDown() {
        viewModel = nil
        super.tearDown()
    }

    // MARK: - Initial state

    func testStartsOnToday() {
        XCTAssertTrue(BauhausAPI.isToday(viewModel.currentDate, now: Self.now))
    }

    func testCannotGoForwardFromToday() {
        XCTAssertFalse(viewModel.canGoForward)
    }

    func testCanGoBackFromToday() {
        XCTAssertTrue(viewModel.canGoBack)
    }

    // MARK: - goToPreviousDay

    func testGoToPreviousDayMovesBackOne() {
        let before = viewModel.currentDate
        viewModel.goToPreviousDay()
        let diff = Calendar.current.dateComponents([.day], from: viewModel.currentDate, to: before).day
        XCTAssertEqual(diff, 1)
    }

    func testCanGoForwardAfterGoingBack() {
        viewModel.goToPreviousDay()
        XCTAssertTrue(viewModel.canGoForward)
    }

    func testNavigatingClearsMetadataAndError() {
        viewModel.goToPreviousDay()
        XCTAssertNil(viewModel.metadata)
        XCTAssertNil(viewModel.error)
    }

    func testImageURLChangesWithDate() {
        let todayURL = viewModel.imageURL
        viewModel.goToPreviousDay()
        XCTAssertNotEqual(viewModel.imageURL, todayURL)
    }

    // MARK: - canGoBack boundary (archive start)

    // Dec 15 back to the archive's first day, Nov 9, is 36 steps. History used to stop at 6.
    func testCanGoBackPastAWeekToTheArchiveStart() {
        for _ in 0..<6 {
            viewModel.goToPreviousDay()
        }
        XCTAssertTrue(viewModel.canGoBack)
        for _ in 0..<30 {
            viewModel.goToPreviousDay()
        }
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-11-09")
        XCTAssertFalse(viewModel.canGoBack, "Nothing is published before the archive start")
    }

    func testGoToPreviousDayStopsAtBoundary() {
        // Navigate to boundary
        for _ in 0..<36 {
            viewModel.goToPreviousDay()
        }
        let dateAtBoundary = viewModel.currentDate
        viewModel.goToPreviousDay() // Should be a no-op
        XCTAssertEqual(
            Calendar.current.startOfDay(for: viewModel.currentDate),
            Calendar.current.startOfDay(for: dateAtBoundary)
        )
    }

    // MARK: - goToNextDay

    func testGoNextDayFromYesterdayReturnsToToday() {
        viewModel.goToPreviousDay()
        viewModel.goToNextDay()
        XCTAssertTrue(BauhausAPI.isToday(viewModel.currentDate, now: Self.now))
    }

    func testGoNextDayFromTodayIsNoop() {
        let before = viewModel.currentDate
        viewModel.goToNextDay()
        XCTAssertEqual(
            Calendar.current.startOfDay(for: viewModel.currentDate),
            Calendar.current.startOfDay(for: before)
        )
    }

    // MARK: - navigateTo

    func testNavigateToSpecificDate() {
        let target = date(year: 2026, month: 1, day: 15)
        viewModel.navigateTo(date: target)
        XCTAssertEqual(
            Calendar.current.startOfDay(for: viewModel.currentDate),
            Calendar.current.startOfDay(for: target)
        )
    }

    func testNavigateClearsMetadataAndError() {
        viewModel.navigateTo(date: date(year: 2026, month: 1, day: 1))
        XCTAssertNil(viewModel.metadata)
        XCTAssertNil(viewModel.error)
    }

    func testNavigateToFutureDateSetsCurrent() {
        let future = Calendar.current.date(byAdding: .day, value: 5, to: Self.now)!
        viewModel.navigateTo(date: future)
        XCTAssertFalse(BauhausAPI.isToday(viewModel.currentDate, now: Self.now))
    }

    // MARK: - returnToToday

    func testReturnToTodayFromPastDate() {
        viewModel.goToPreviousDay()
        viewModel.returnToToday()
        XCTAssertTrue(BauhausAPI.isToday(viewModel.currentDate, now: Self.now))
    }

    func testReturnToTodayWhenAlreadyToday() {
        viewModel.returnToToday()
        XCTAssertTrue(BauhausAPI.isToday(viewModel.currentDate, now: Self.now))
    }

    func testReturnToTodayResetsCanGoForward() {
        viewModel.goToPreviousDay()
        XCTAssertTrue(viewModel.canGoForward)
        viewModel.returnToToday()
        XCTAssertFalse(viewModel.canGoForward)
    }

    // MARK: - Helpers

    private func date(year: Int, month: Int, day: Int) -> Date {
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day; comps.hour = 12
        return Calendar.current.date(from: comps)!
    }
}

/// Answers every metadata request with a 404 and prefetches nothing, without the network.
private struct OfflineAPI: BauhausAPIProtocol {
    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata {
        throw BauhausAPI.APIError.notFound
    }

    func prefetchImage(for date: Date) async {}
}
