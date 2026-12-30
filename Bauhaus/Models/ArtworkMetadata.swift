import Foundation

struct ArtworkMetadata: Decodable {
    let title: String
    let artist: String
    /// The artwork's own date as its source records it ("ca. 1834–35", "1888", or empty).
    /// It is not the day the artwork was published: that is `publishedDate`.
    let date: String
    let styleTitle: String
    let styleArtist: String
    /// The UTC day (YYYY-MM-DD) the backend published this artwork: `published_date`, else the
    /// UTC day of `generated_at` (the same run's clock). Nil when neither says.
    let publishedDate: String?
    /// The collection's key ("met", "artic", "unsplash"). Shown through `sourceName`.
    let source: String
    /// The license's SPDX id ("CC0-1.0"). Shown through `licenseLabel`.
    let license: String
    /// Credited instead of `artist` on Unsplash days.
    let photographer: String

    private enum CodingKeys: String, CodingKey {
        case title, artist, date, styleTitle, styleArtist, publishedDate
        case source, license, photographer, generatedAt, licenseDetails
    }

    /// `license_details` repeats the flat keys; older metadata may only carry it.
    private enum LicenseDetailsKeys: String, CodingKey {
        case type, source
    }

    init(
        title: String,
        artist: String,
        date: String,
        styleTitle: String,
        styleArtist: String,
        publishedDate: String? = nil,
        source: String = "",
        license: String = "",
        photographer: String = ""
    ) {
        self.title = title
        self.artist = artist
        self.date = date
        self.styleTitle = styleTitle
        self.styleArtist = styleArtist
        self.publishedDate = publishedDate
        self.source = source
        self.license = license
        self.photographer = photographer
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
        publishedDate = Self.text(container, .publishedDate).flatMap(Self.validDay)
            ?? Self.text(container, .generatedAt).flatMap(Self.utcDay(ofTimestamp:))
        photographer = Self.text(container, .photographer) ?? ""
        let details = try? container.nestedContainer(keyedBy: LicenseDetailsKeys.self, forKey: .licenseDetails)
        source = Self.text(container, .source) ?? details.flatMap { Self.text($0, .source) } ?? ""
        license = Self.text(container, .license) ?? details.flatMap { Self.text($0, .type) } ?? ""
    }

    /// `text` itself when it is an exact YYYY-MM-DD day.
    private static func validDay(_ text: String) -> String? {
        BauhausAPI.day(from: text) == nil ? nil : text
    }

    /// The UTC day of an ISO 8601 timestamp with an offset ("2026-12-16T04:10:39.987101+00:00").
    /// Python writes microseconds, which ISO8601DateFormatter does not read, so the fraction is
    /// dropped first: it can't change the day.
    /// ISO8601DateFormatter reads more than ISO 8601 ("20E6-12-16T24:00:00Z" parsed, fuzzing
    /// found), so the day must be exact digits first and the result an exact day too.
    static func utcDay(ofTimestamp text: String) -> String? {
        let shape = Array(text.utf8.prefix(11))
        guard shape.count == 11, shape[10] == UInt8(ascii: "T"),
              shape[0..<10].enumerated().allSatisfy({ index, byte in
                  index == 4 || index == 7 ? byte == UInt8(ascii: "-") : (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
              })
        else { return nil }
        var stamp = Substring(text)
        if let dot = stamp.firstIndex(of: ".") {
            // Only seconds can carry a fraction (YYYY-MM-DDTHH:mm:ss).
            guard stamp[..<dot].utf8.count == 19 else { return nil }
            let fractionEnd = stamp[stamp.index(after: dot)...].firstIndex { !$0.isASCII || !$0.isNumber }
                ?? stamp.endIndex
            guard fractionEnd > stamp.index(after: dot), !stamp[fractionEnd...].contains(".") else { return nil }
            stamp = stamp[..<dot] + stamp[fractionEnd...]
        }
        // The formatter can ignore trailing text after either Z or a numeric offset.
        let time = stamp.dropFirst(11)
        guard let zone = time.firstIndex(where: { "Zz+-".contains($0) }) else { return nil }
        let suffix = time[time.index(after: zone)...]
        if "Zz".contains(time[zone]) {
            guard suffix.isEmpty else { return nil }
        } else {
            // Match the entire offset after the sign: HH, HHMM or HH:MM.
            guard suffix.wholeMatch(of: #/(?:[01][0-9]|2[0-3])(?::?[0-5][0-9])?/#) != nil else { return nil }
        }
        guard let date = timestampFormatter.date(from: String(stamp)) else { return nil }
        return validDay(BauhausAPI.dateString(from: date))
    }

    private static let timestampFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// A text field, or a number written where text belongs (a year sent as `1889`), as text:
    /// the same rule as bauhaus-android's lenient decode. Anything else falls back.
    private static func text<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) -> String? {
        let value: String
        if let string = try? container.decodeIfPresent(String.self, forKey: key) {
            value = string
        } else if let number = try? container.decodeIfPresent(Int.self, forKey: key) {
            value = String(number)
        } else if let number = try? container.decodeIfPresent(Double.self, forKey: key) {
            value = String(number)
        } else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "Styled after Water Lilies by Claude Monet · Dec 15". A field that fell back to empty is
    /// left out rather than leaving a stray separator (" · Dec 15").
    var caption: String {
        let style = styleCredit.isEmpty ? "" : "Styled after \(styleCredit)"
        return [style, formattedDate].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Who made the source artwork: the artist, or the photographer on Unsplash days.
    var creator: String {
        artist.isEmpty ? photographer : artist
    }

    /// "Wilhelm von Kobell, late 18th–19th century": the source artwork's credit, as the web day
    /// page gives it. Its own date is left out when it is the publish day (the pipeline writes
    /// that when the source has none) or when the caption already shows it in that day's place.
    var creditLine: String {
        let ownDate = publishedDate == nil || date == publishedDate ? "" : date
        return [creator, ownDate].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "Water Lilies by Claude Monet", or whichever half is known.
    var styleCredit: String {
        switch (styleTitle.isEmpty, styleArtist.isEmpty) {
        case (false, false): return "\(styleTitle) by \(styleArtist)"
        case (false, true): return styleTitle
        case (true, false): return styleArtist
        case (true, true): return ""
        }
    }

    /// The collection by name ("The Metropolitan Museum of Art", not `met`). A key this build
    /// doesn't know is shown as it is.
    var sourceName: String {
        Self.sourceNames[source.lowercased()] ?? source
    }

    /// The license in words: "Public domain (CC0 1.0)" for CC0-1.0, others as the service writes them.
    var licenseLabel: String {
        Self.licenseNames[license] ?? license
    }

    /// "The Metropolitan Museum of Art · Public domain (CC0 1.0)".
    var sourceLine: String {
        [sourceName, licenseLabel].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The names the web day page uses (bauhaus `SOURCE_NAMES` in worker/src/feed.ts).
    private static let sourceNames = [
        "met": "The Metropolitan Museum of Art",
        "artic": "Art Institute of Chicago",
        "unsplash": "Unsplash"
    ]

    /// bauhaus `LICENSE_NAMES` in worker/src/page.ts.
    private static let licenseNames = ["CC0-1.0": "Public domain (CC0 1.0)"]

    /// The spoken description of the artwork, without empty clauses ("styled after , ").
    var accessibilityDescription: String {
        var text = "Artwork: \(title)"
        if !creator.isEmpty { text += " by \(creator)" }
        if !styleCredit.isEmpty { text += ", styled after \(styleCredit)" }
        let day = formattedDate
        if !day.isEmpty { text += ", \(day)" }
        if !sourceName.isEmpty { text += ". From \(sourceName)" }
        return text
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
