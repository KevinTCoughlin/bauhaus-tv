import XCTest
@testable import Bauhaus

// MARK: - Archive index (/api/archive)

@MainActor
final class ArchiveHistoryTests: XCTestCase {

    // A failed run leaves a day with no art. Stepping day by day showed "isn't available" for it.
    func testHistoryStepsOverDaysTheArchiveLacks() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-15", missing: ["2026-12-13", "2026-12-14", "2026-12-10"], servesArchive: true)
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()

        viewModel.goToPreviousDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-12")
        viewModel.goToPreviousDay()
        viewModel.goToPreviousDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-09")
        viewModel.goToNextDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-11")
        viewModel.goToNextDay()
        viewModel.goToNextDay()
        XCTAssertTrue(viewModel.isViewingToday)
        XCTAssertEqual(api.outOfRangeRequests, [])
        XCTAssertEqual(api.completedPrefetches, 6, "six published days, none of them missing")
    }

    // bauhaus-android#208: the start comes from the archive's `oldest`, so a backfill shows up
    // without an app update, and deep links into it open.
    func testArchiveOldestMovesTheStart() async {
        let clock = TestClock("2026-11-10T12:00:00Z")
        let api = ClockedMockAPI(latest: "2026-11-10", start: "2026-11-01", servesArchive: true)
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()

        for _ in 0..<20 { viewModel.goToPreviousDay() }
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-11-01")
        XCTAssertFalse(viewModel.canGoBack)

        viewModel.returnToToday()
        viewModel.open(day: day("2026-11-03"))
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-11-03")
        XCTAssertEqual(api.outOfRangeRequests, [])
    }

    // A refresh that finds a new day reads the index again, so the day it was missing is listed.
    func testRefreshRereadsTheArchiveForANewDay() async {
        let clock = TestClock("2026-12-14T23:00:00Z")
        let api = ClockedMockAPI(latest: "2026-12-14", servesArchive: true)
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()
        XCTAssertEqual(api.archiveReads, 1)

        await viewModel.refresh()
        XCTAssertEqual(api.archiveReads, 1, "same day: no new read")

        clock.now = ISO8601DateFormatter().date(from: "2026-12-15T07:00:00Z")!
        api.latest = "2026-12-15"
        await viewModel.refresh()
        XCTAssertEqual(api.archiveReads, 2)

        viewModel.goToPreviousDay()
        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-14")
        viewModel.goToNextDay()
        XCTAssertTrue(viewModel.isViewingToday)
    }

    /// Seeded property: archives with random missing days. Every day on screen is a published
    /// day, the label shows exactly when it isn't the latest, and no request goes to a day
    /// without art. Set PROPERTY_CASES to run more.
    func testNavigationWithGapsStaysOnPublishedDays() async {
        let cases = ProcessInfo.processInfo.environment["PROPERTY_CASES"].flatMap(Int.init) ?? 200
        var rng = SplitMix64(seed: 0x6A9_5EED)
        let cal = BauhausAPI.utcCalendar
        for index in 0..<cases {
            let length = 1 + Int(rng.next() % 60)
            let latest = cal.date(byAdding: .day, value: length - 1, to: BauhausAPI.archiveStart)!
            let now = latest.addingTimeInterval(12 * 3_600)
            let missing = Set((1..<length).compactMap { offset -> String? in
                rng.next() % 3 == 0 ? BauhausAPI.dateString(from: cal.date(byAdding: .day, value: offset, to: BauhausAPI.archiveStart)!) : nil
            }.filter { $0 != BauhausAPI.dateString(from: latest) })
            let api = ClockedMockAPI(latest: BauhausAPI.dateString(from: latest), missing: missing, servesArchive: true)
            let viewModel = ArtworkViewModel(api: api, now: { now })
            await viewModel.load()

            for step in 0..<30 {
                switch rng.next() % 5 {
                case 0, 1: viewModel.goToPreviousDay()
                case 2, 3: viewModel.goToNextDay()
                default: viewModel.returnToToday()
                }
                let shown = viewModel.isViewingToday ? latest : cal.startOfDay(for: viewModel.currentDate)
                let context = "case \(index) step \(step) latest \(latest) missing \(missing.sorted())"
                XCTAssertGreaterThanOrEqual(shown, BauhausAPI.archiveStart, context)
                XCTAssertLessThanOrEqual(shown, latest, context)
                XCTAssertFalse(missing.contains(BauhausAPI.dateString(from: shown)), context)
                XCTAssertEqual(viewModel.isViewingToday, shown == latest, context)
                if step % 8 == 0 { await Task.yield() }
            }
            XCTAssertEqual(api.outOfRangeRequests, [], "case \(index)")
            if !api.outOfRangeRequests.isEmpty { return }
        }
    }

    private func day(_ string: String) -> Date {
        BauhausAPI.day(from: string)!
    }
}

// MARK: - Retry after an error

@MainActor
final class RetryTests: XCTestCase {

    // 03:00 UTC: "Not ready yet, check back after 4 AM UTC". Coming back to the app after the
    // publish left that overlay up until Retry was pressed.
    func testReturningAfterNotYetGeneratedLoadsTodaysArt() async {
        let clock = TestClock("2026-12-15T03:00:00Z")
        let api = SequencedAPI([.failure(BauhausAPI.APIError.notFound)])
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()
        XCTAssertTrue(viewModel.isNotYetGenerated)

        clock.now = ISO8601DateFormatter().date(from: "2026-12-15T05:00:00Z")!
        await viewModel.refresh()

        XCTAssertEqual(viewModel.metadata?.publishedDate, "2026-12-15")
        XCTAssertNil(viewModel.error)
        XCTAssertFalse(viewModel.isNotYetGenerated)
        XCTAssertEqual(viewModel.imageRevision, 1, "the image failed too and must load again")
    }

    // Retry brought the caption back over the image view that had failed with it.
    func testRetryReloadsTheImage() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let api = SequencedAPI([.failure(URLError(.notConnectedToInternet))])
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()
        XCTAssertNotNil(viewModel.error)

        await viewModel.retry()

        XCTAssertNotNil(viewModel.metadata)
        XCTAssertEqual(viewModel.imageRevision, 1)
        await viewModel.retry()
        XCTAssertEqual(viewModel.imageRevision, 1, "nothing to retry")
    }

    func testRetryThatFailsAgainKeepsTheImage() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let offline = Result<ArtworkMetadata?, Error>.failure(URLError(.notConnectedToInternet))
        let viewModel = ArtworkViewModel(api: SequencedAPI([offline, offline]), now: { clock.now })
        await viewModel.load()

        await viewModel.retry()

        XCTAssertNotNil(viewModel.error)
        XCTAssertEqual(viewModel.imageRevision, 0)
    }

    // A past day the user chose isn't swapped for today by coming back to the app.
    func testRefreshLeavesAFailedPastDayAlone() async {
        let clock = TestClock("2026-12-15T12:00:00Z")
        let offline = Result<ArtworkMetadata?, Error>.failure(URLError(.notConnectedToInternet))
        let api = SequencedAPI([offline, offline], for: "2026-12-01")
        let viewModel = ArtworkViewModel(api: api, now: { clock.now })
        await viewModel.load()
        viewModel.navigateTo(date: day("2026-12-01"))
        // navigateTo loads in its own task.
        for _ in 0..<1_000 where viewModel.error == nil { await Task.yield() }
        XCTAssertNotNil(viewModel.error)

        await viewModel.refresh()

        XCTAssertEqual(BauhausAPI.dateString(from: viewModel.currentDate), "2026-12-01")
        XCTAssertNotNil(viewModel.error)
    }

    private func day(_ string: String) -> Date {
        BauhausAPI.day(from: string)!
    }
}

// MARK: - Test doubles shared with the other suites

/// Deterministic generator for the seeded property tests.
struct SplitMix64 {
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

final class TestClock {
    var now: Date

    init(_ iso8601: String) {
        now = ISO8601DateFormatter().date(from: iso8601)!
    }
}

/// Serves one artwork per UTC day from `start` up to `latest`, except `missing` days, like the
/// backend. With `servesArchive` it answers /api/archive too.
final class ClockedMockAPI: BauhausAPIProtocol, @unchecked Sendable {
    var latest: String
    let artworkDate: String
    let start: Date
    let missing: Set<String>
    let servesArchive: Bool
    private let lock = NSLock()
    private var completed = 0
    private var cancelled = 0
    private var archiveCount = 0

    init(
        latest: String,
        artworkDate: String = "ca. 1834–35",
        start: String? = nil,
        missing: Set<String> = [],
        servesArchive: Bool = false
    ) {
        self.latest = latest
        self.artworkDate = artworkDate
        self.start = start.flatMap(BauhausAPI.day(from:)) ?? BauhausAPI.archiveStart
        self.missing = missing
        self.servesArchive = servesArchive
    }

    var archiveReads: Int { lock.withLock { archiveCount } }

    func fetchArchive() async throws -> ArchiveIndex {
        guard servesArchive else { throw BauhausAPI.APIError.notFound }
        lock.withLock { archiveCount += 1 }
        let cal = BauhausAPI.utcCalendar
        var days: [Date] = []
        var day = start
        while BauhausAPI.dateString(from: day) <= latest {
            if !missing.contains(BauhausAPI.dateString(from: day)) { days.append(day) }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        return ArchiveIndex(days: days, oldest: BauhausAPI.dateString(from: start))
    }

    var completedPrefetches: Int { lock.withLock { completed } }
    var cancelledPrefetches: Int { lock.withLock { cancelled } }
    /// Past days asked for that have no art: before the archive, or after the latest day
    /// without being a request for today.
    var outOfRangeRequests: [String] { lock.withLock { outOfRange } }
    private var outOfRange: [String] = []

    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata {
        let requested = BauhausAPI.dateString(from: date)
        if date < start || missing.contains(requested) {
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

/// Answers requests for `day` from `results` in order (`.success(nil)` serves the day), and
/// serves every other request, and `day` once they run out. The history prefetch asks for
/// other days, so they must not use up the script.
final class SequencedAPI: BauhausAPIProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let scriptedDay: String
    private var results: [Result<ArtworkMetadata?, Error>]

    init(_ results: [Result<ArtworkMetadata?, Error>], for day: String = "2026-12-15") {
        self.results = results
        scriptedDay = day
    }

    func fetchMetadata(for date: Date) async throws -> ArtworkMetadata {
        let scripted = BauhausAPI.dateString(from: date) == scriptedDay
        let next = lock.withLock { !scripted || results.isEmpty ? nil : results.removeFirst() }
        if let stored = try next?.get() { return stored }
        let day = BauhausAPI.dateString(from: date)
        return ArtworkMetadata(title: "Art \(day)", artist: "A", date: "", styleTitle: "", styleArtist: "", publishedDate: day)
    }

    func prefetchImage(for date: Date) async {}
}
