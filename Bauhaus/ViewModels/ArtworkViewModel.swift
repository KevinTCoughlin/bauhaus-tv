import Foundation
import Observation

@MainActor
@Observable
final class ArtworkViewModel {
    var metadata: ArtworkMetadata?
    var isLoading = false
    var error: String?
    var isNotYetGenerated = false
    var currentDate: Date

    /// Bumped when a refresh finds a newer day. Today's image URL (/api/today) never changes,
    /// so views add this to the image's identity to make it load the new day.
    private(set) var imageRevision = 0

    /// The UTC day of the latest published artwork (`published_date` from /api/today.json).
    /// Used as the anchor for history navigation so we only browse dates with actual content.
    private var latestArtworkDate: Date?

    /// True while the screen shows today's artwork rather than a chosen past day.
    private var followsLatest = true

    /// The published days from /api/archive. Until it is read (or when it can't be), history
    /// steps one day at a time back to `BauhausAPI.archiveStart`.
    private var archive: ArchiveIndex?

    private let api: any BauhausAPIProtocol
    private let now: () -> Date
    private var loadTask: Task<Void, Never>?
    private var activeLoadID: UUID?

    init(api: any BauhausAPIProtocol = BauhausAPI.shared, now: @escaping () -> Date = { Date() }) {
        self.api = api
        self.now = now
        currentDate = now()
    }

    var imageURL: URL { BauhausAPI.imageURL(for: currentDate, now: now()) }

    var isViewingToday: Bool { BauhausAPI.isToday(currentDate, now: now()) }

    /// The shown day for labels. Days are UTC, so format in UTC or the label shows the
    /// previous day west of Greenwich.
    var currentDayText: String {
        currentDate.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt))
    }

    var canGoForward: Bool { !isViewingToday }

    /// History reaches back to the archive's first day, like bauhaus-android's pager and the
    /// web day viewer. It used to stop after 7 days, the Top Shelf's span.
    var canGoBack: Bool { previousDay(before: displayedDay) != nil }

    /// The first day there is art for: the archive's `oldest` once read.
    private var archiveStartDay: Date {
        archive?.start(now: now()) ?? BauhausAPI.archiveStart
    }

    /// The published day before `day`: the archive's previous entry, stepping over days a failed
    /// run left without art, or the day before when the archive hasn't been read.
    private func previousDay(before day: Date) -> Date? {
        let start = archiveStartDay
        if let archive {
            return archive.day(before: day, start: start)
        }
        guard let previous = BauhausAPI.utcCalendar.date(byAdding: .day, value: -1, to: day),
              previous >= start
        else { return nil }
        return previous
    }

    /// The newest day there is art for: the published day of /api/today.json once known.
    /// Until then (or when it can't be read), the day the 04:30 UTC publish says is newest:
    /// the UTC date before the clock's until the publish, or one step back repeats today's art.
    private var anchorDay: Date {
        latestArtworkDate ?? BauhausAPI.expectedLatestDay(now: now())
    }

    /// The day on screen. Today shows the latest published day, which is the previous UTC
    /// day until the 04:00 UTC run publishes, so stepping back from it must not repeat it.
    private var displayedDay: Date {
        isViewingToday ? anchorDay : BauhausAPI.utcCalendar.startOfDay(for: currentDate)
    }

    // MARK: - Navigation

    func goToPreviousDay() {
        guard let prev = previousDay(before: displayedDay) else { return }
        navigateTo(date: prev)
    }

    func goToNextDay() {
        guard canGoForward else { return }
        // With the archive read, nothing listed after this day means the latest day is next.
        let next: Date?
        if let archive {
            next = archive.day(after: displayedDay)
        } else {
            next = BauhausAPI.utcCalendar.date(byAdding: .day, value: 1, to: displayedDay)
        }
        if let next, next < anchorDay {
            navigateTo(date: next)
        } else {
            returnToToday()
        }
    }

    func returnToToday() {
        navigateTo(date: now())
    }

    /// Opens a day from a deep link (the Top Shelf tiles). The latest published day, or any day
    /// after it, is today's art. Before the 04:30 UTC publish the "Today" tile is the previous
    /// UTC date, and opening it as a past day labelled today's art as history, with "next"
    /// showing it again. Days before the archive starts have no art, so those links are ignored.
    func open(day: Date) {
        let day = BauhausAPI.utcCalendar.startOfDay(for: day)
        guard day >= archiveStartDay else { return }
        if day >= anchorDay {
            // Already showing today's art: reloading it would only blank the screen.
            if isViewingToday, metadata != nil { return }
            returnToToday()
        } else {
            navigateTo(date: day)
        }
    }

    func navigateTo(date: Date) {
        loadTask?.cancel()
        currentDate = date
        followsLatest = BauhausAPI.isToday(date, now: now())
        metadata = nil
        error = nil
        isNotYetGenerated = false
        loadTask = Task { await load() }
    }

    // MARK: - Load

    func load() async {
        let requestedDate = currentDate

        guard shouldFetch(for: requestedDate) else { return }

        let loadID = UUID()
        activeLoadID = loadID
        isLoading = true
        error = nil
        isNotYetGenerated = false
        defer {
            if activeLoadID == loadID {
                isLoading = false
            }
        }

        // The displayed image itself is loaded by AsyncImage; prefetching it here as well
        // downloaded the same ~5 MB twice.
        do {
            let result = try await api.fetchMetadata(for: requestedDate)
            guard isActive(loadID, for: requestedDate) else { return }
            metadata = result
            recordLatest(from: result, requestedDate: requestedDate)
        } catch BauhausAPI.APIError.notFound {
            guard isActive(loadID, for: requestedDate) else { return }
            isNotYetGenerated = BauhausAPI.isToday(requestedDate, now: now())
            error = BauhausAPI.APIError.notFound.errorDescription
        } catch {
            guard isActive(loadID, for: requestedDate) else { return }
            self.error = error.localizedDescription
        }

        guard isActive(loadID, for: requestedDate) else { return }
        isLoading = false
        if isInitialLoad(requestedDate: requestedDate) {
            // Read once per launch; a refresh that finds a new day reads it again.
            if archive == nil { await loadArchive() }
            await prefetchHistory()
        }
    }

    /// Re-reads today's metadata when the app becomes active again. A TV left on the app, or
    /// resumed the next morning, otherwise kept showing the day it first loaded.
    func refresh() async {
        guard followsLatest, !isLoading else { return }
        // "Not ready yet, check back after 4 AM UTC", or offline at launch: checking back by
        // returning to the app left the error up until Retry was pressed.
        guard metadata != nil else {
            await retry()
            return
        }
        let requestedDate = now()
        guard let result = try? await api.fetchMetadata(for: requestedDate),
              followsLatest, !isLoading, !Task.isCancelled
        else { return }
        let changed = result.publishedDate != metadata?.publishedDate
        currentDate = requestedDate
        metadata = result
        error = nil
        isNotYetGenerated = false
        recordLatest(from: result, requestedDate: requestedDate)
        if changed {
            imageRevision += 1
            // The index was read before this day was published.
            await loadArchive()
        }
    }

    /// Loads the shown day again after an error (the Retry button, or a return to the app).
    /// The image failed along with the metadata and its URL hasn't changed, so the image view
    /// gets a new identity too: Retry used to bring back the caption over a broken image.
    func retry() async {
        guard error != nil, !isLoading else { return }
        if followsLatest { currentDate = now() }
        await load()
        if metadata != nil { imageRevision += 1 }
    }

    /// Reads /api/archive. A failure keeps what was read before, or day-by-day stepping.
    private func loadArchive() async {
        guard let index = try? await api.fetchArchive(), !Task.isCancelled else { return }
        archive = index
    }

    private func shouldFetch(for requestedDate: Date) -> Bool {
        let isLatest = latestArtworkDate.map { BauhausAPI.utcCalendar.isDate(requestedDate, inSameDayAs: $0) } ?? false
        let isCurrentOrLatest = BauhausAPI.isToday(requestedDate, now: now()) || isLatest
        return !isCurrentOrLatest || metadata == nil
    }

    private func isActive(_ loadID: UUID, for requestedDate: Date) -> Bool {
        !Task.isCancelled && activeLoadID == loadID && currentDate == requestedDate
    }

    /// Only today's response says which day is the latest. `date` is the artwork's own date
    /// ("ca. 1834–35"), so the publish day comes from `published_date`.
    private func recordLatest(from result: ArtworkMetadata, requestedDate: Date) {
        guard BauhausAPI.isToday(requestedDate, now: now()),
              let published = result.publishedDate.flatMap(BauhausAPI.day(from:))
        else { return }
        latestArtworkDate = published
    }

    private func isInitialLoad(requestedDate: Date) -> Bool {
        let isLatest = latestArtworkDate.map { BauhausAPI.utcCalendar.isDate(requestedDate, inSameDayAs: $0) } ?? false
        return isLatest || BauhausAPI.isToday(requestedDate, now: now())
    }

    /// Prefetch metadata + images for the 6 published days before the latest so navigation is
    /// instant. Deeper history loads on demand.
    ///
    /// Each fetch is its own group task. `async let _ =` children are cancelled as soon as
    /// their scope ends, which used to abort every prefetch the moment it started.
    private func prefetchHistory() async {
        var days: [Date] = []
        var day = anchorDay
        while days.count < 6, let previous = previousDay(before: day) {
            days.append(previous)
            day = previous
        }
        await withTaskGroup(of: Void.self) { group in
            for date in days {
                group.addTask { [api] in _ = try? await api.fetchMetadata(for: date) }
                group.addTask { [api] in await api.prefetchImage(for: date) }
            }
        }
    }
}
