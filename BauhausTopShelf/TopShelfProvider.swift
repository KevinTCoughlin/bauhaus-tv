import TVServices

class TopShelfProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        Task {
            let archive = try? await BauhausAPI.shared.fetchArchive()
            let latest = await TopShelfProvider.latestPublishedDay(archive: archive)
            // Dated URLs only: /api/today never changes its URL, so the system's image cache
            // kept showing an old day as "Today". Days are UTC publish days; counting local
            // days skipped one in the evening west of Greenwich and repeated one east of it.
            // The archive's days step over a day a failed run left without art (a blank tile).
            let days = archive?.recentDays(endingAt: latest) ?? BauhausAPI.recentDays(endingAt: latest)
            let items = days.enumerated().map { index, date in
                let dateStr = BauhausAPI.dateString(from: date)
                let item = TVTopShelfSectionedItem(identifier: dateStr)
                item.title = index == 0 ? "Today" : TopShelfProvider.shortLabelFormatter.string(from: date)
                item.imageShape = .hdtv
                item.setImageURL(BauhausAPI.imageURL(forDay: date), for: .screenScale1x)
                if let launchURL = URL(string: "bauhaus://open?date=\(dateStr)") {
                    item.displayAction = TVTopShelfAction(url: launchURL)
                }
                return item
            }

            let collection = TVTopShelfItemCollection(items: items)
            completionHandler(TVTopShelfSectionedContent(sections: [collection]))
        }
    }

    // MARK: - Helpers

    /// The newest published day, from /api/today.json, else the archive's newest day. Before the
    /// 04:00 UTC run that is yesterday's UTC date, and a tile for the unpublished day would be blank.
    private static func latestPublishedDay(archive: ArchiveIndex?) async -> Date {
        if let metadata = try? await BauhausAPI.shared.fetchMetadata(),
           let day = metadata.publishedDate.flatMap(BauhausAPI.day(from:)) {
            return day
        }
        return archive?.days.last ?? BauhausAPI.expectedLatestDay()
    }

    private static let shortLabelFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        f.timeZone = BauhausAPI.utcCalendar.timeZone
        return f
    }()
}
