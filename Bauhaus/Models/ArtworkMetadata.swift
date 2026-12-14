import Foundation

struct ArtworkMetadata: Codable {
    let title: String
    let artist: String
    /// The artwork's own date as its source records it ("ca. 1834–35", "1888", or empty).
    /// It is not the day the artwork was published: that is `publishedDate`.
    let date: String
    let styleTitle: String
    let styleArtist: String
    /// The UTC day (YYYY-MM-DD) the backend published this artwork. Missing on very old metadata.
    let publishedDate: String?

    private enum CodingKeys: String, CodingKey {
        case title, artist, date, styleTitle, styleArtist, publishedDate
    }

    init(
        title: String,
        artist: String,
        date: String,
        styleTitle: String,
        styleArtist: String,
        publishedDate: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.date = date
        self.styleTitle = styleTitle
        self.styleArtist = styleArtist
        self.publishedDate = publishedDate
    }

    /// Every field is optional in the backend's schema, so a missing, `null` or non-string
    /// field falls back instead of failing the whole day: the image exists either way.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = Self.text(container, .title) ?? "Untitled"
        artist = Self.text(container, .artist) ?? ""
        date = Self.text(container, .date) ?? ""
        styleTitle = Self.text(container, .styleTitle) ?? ""
        styleArtist = Self.text(container, .styleArtist) ?? ""
        publishedDate = Self.text(container, .publishedDate)
    }

    private static func text(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        guard let value = try? container.decodeIfPresent(String.self, forKey: key) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The day this artwork was published, as "MMM d". Metadata without `published_date`
    /// falls back to `date`, formatted only when it is a YYYY-MM-DD day.
    var formattedDate: String {
        let day = publishedDate ?? date
        guard let parsed = BauhausAPI.day(from: day) else { return day }
        return Self.outputFormatter.string(from: parsed)
    }

    private static let outputFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        // Days are parsed as UTC midnight, so format them in UTC too.
        f.timeZone = BauhausAPI.utcCalendar.timeZone
        return f
    }()
}
