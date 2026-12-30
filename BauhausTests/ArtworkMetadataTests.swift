import XCTest
@testable import Bauhaus

final class ArtworkMetadataTests: XCTestCase {

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private func makeJSON(date: String = "2026-03-25") -> Data {
        Data("""
        {
            "title": "Wheat Field with Crows",
            "artist": "Vincent van Gogh",
            "date": "\(date)",
            "style_title": "The Great Wave",
            "style_artist": "Katsushika Hokusai"
        }
        """.utf8)
    }

    func testDecoding() throws {
        let metadata = try decoder.decode(ArtworkMetadata.self, from: makeJSON())

        XCTAssertEqual(metadata.title, "Wheat Field with Crows")
        XCTAssertEqual(metadata.artist, "Vincent van Gogh")
        XCTAssertEqual(metadata.date, "2026-03-25")
        XCTAssertEqual(metadata.styleTitle, "The Great Wave")
        XCTAssertEqual(metadata.styleArtist, "Katsushika Hokusai")
    }

    func testFormattedDate() throws {
        let metadata = try decoder.decode(ArtworkMetadata.self, from: makeJSON(date: "2026-03-25"))
        XCTAssertEqual(metadata.formattedDate, "Mar 25")
    }

    func testFormattedDateJanuary() throws {
        let metadata = try decoder.decode(ArtworkMetadata.self, from: makeJSON(date: "2026-01-01"))
        XCTAssertEqual(metadata.formattedDate, "Jan 1")
    }

    func testFormattedDateInvalidFallsBack() throws {
        let metadata = try decoder.decode(ArtworkMetadata.self, from: makeJSON(date: "not-a-date"))
        XCTAssertEqual(metadata.formattedDate, "not-a-date")
    }

    // A day's image exists whatever its metadata says, so odd metadata must not fail the day.
    func testMissingFieldFallsBackInsteadOfFailing() throws {
        let json = Data("""
        {
            "title": "Test",
            "artist": "Artist",
            "date": "2026-03-25",
            "style_title": "Style"
        }
        """.utf8)

        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)
        XCTAssertEqual(metadata.title, "Test")
        XCTAssertEqual(metadata.styleArtist, "")
    }

    func testNullAndNonStringFieldsFallBack() throws {
        let json = Data("""
        {"title": null, "artist": 42, "date": null, "style_title": "", "style_artist": "Hokusai"}
        """.utf8)

        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)
        XCTAssertEqual(metadata.title, "Untitled")
        XCTAssertEqual(metadata.artist, "42")
        XCTAssertEqual(metadata.date, "")
        XCTAssertEqual(metadata.styleArtist, "Hokusai")
        XCTAssertNil(metadata.publishedDate)
    }

    // A museum record with the year as a number (`"date": 1889`) kept the day but lost the
    // value. Numbers read as text, like bauhaus-android's lenient decode; other types fall back.
    func testNumbersWhereTextBelongsReadAsText() throws {
        let json = Data("""
        {"title": 1.5, "artist": true, "date": 1889, "style_title": ["x"], "style_artist": {"a": 1},
         "published_date": "2026-12-14"}
        """.utf8)

        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)
        XCTAssertEqual(metadata.title, "1.5")
        XCTAssertEqual(metadata.artist, "")
        XCTAssertEqual(metadata.date, "1889")
        XCTAssertEqual(metadata.styleTitle, "")
        XCTAssertEqual(metadata.styleArtist, "")
        XCTAssertEqual(metadata.publishedDate, "2026-12-14")
    }

    // A style artist that fell back to empty showed " · Dec 14" and read "styled after , Dec 14".
    func testCaptionLeavesOutEmptyFields() {
        let full = ArtworkMetadata(
            title: "T", artist: "A", date: "", styleTitle: "S", styleArtist: "Hokusai", publishedDate: "2026-12-14"
        )
        XCTAssertEqual(full.caption, "Styled after S by Hokusai · Dec 14")
        XCTAssertEqual(full.accessibilityDescription, "Artwork: T by A, styled after S by Hokusai, Dec 14")

        let noStyle = ArtworkMetadata(
            title: "T", artist: "A", date: "", styleTitle: "", styleArtist: "", publishedDate: "2026-12-14"
        )
        XCTAssertEqual(noStyle.caption, "Dec 14")
        XCTAssertEqual(noStyle.accessibilityDescription, "Artwork: T by A, Dec 14")

        let styleTitleOnly = ArtworkMetadata(
            title: "T", artist: "", date: "", styleTitle: "S", styleArtist: "", publishedDate: "2026-12-14"
        )
        XCTAssertEqual(styleTitleOnly.caption, "Styled after S · Dec 14")
        XCTAssertEqual(styleTitleOnly.accessibilityDescription, "Artwork: T, styled after S, Dec 14")

        let nothing = ArtworkMetadata(title: "T", artist: "", date: "", styleTitle: "", styleArtist: "")
        XCTAssertEqual(nothing.caption, "")
        XCTAssertEqual(nothing.accessibilityDescription, "Artwork: T")
    }

    // MARK: - Credits (web day page and bauhaus-android parity)

    // The live /api/today.json on 2026-12-16, trimmed. The overlay named only the style's
    // artist, which read as the painter; the source artist, collection and license were unseen.
    func testLiveMetadataCredits() throws {
        let json = Data("""
        {"artist": "Wilhelm von Kobell", "date": "late 18th–19th century",
         "generated_at": "2026-12-16T04:10:39.987101+00:00", "license": "CC0-1.0",
         "license_details": {"source": "met", "type": "CC0-1.0"}, "photographer": "",
         "published_date": "2026-12-16", "source": "met", "style_artist": "Claude Monet",
         "style_title": "Water Lilies", "title": "Austrian Soldiers"}
        """.utf8)
        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)

        XCTAssertEqual(metadata.creditLine, "Wilhelm von Kobell, late 18th–19th century")
        XCTAssertEqual(metadata.caption, "Styled after Water Lilies by Claude Monet · Dec 16")
        XCTAssertEqual(metadata.sourceLine, "The Metropolitan Museum of Art · Public domain (CC0 1.0)")
        XCTAssertEqual(
            metadata.accessibilityDescription,
            "Artwork: Austrian Soldiers by Wilhelm von Kobell, styled after Water Lilies by Claude Monet, Dec 16. "
                + "From The Metropolitan Museum of Art"
        )
    }

    func testUnsplashCreditsThePhotographer() throws {
        let json = Data("""
        {"title": "Fog", "artist": "", "photographer": "Jane Doe", "source": "unsplash",
         "license": "Unsplash License", "published_date": "2026-12-10", "date": "2026-12-10"}
        """.utf8)
        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)

        XCTAssertEqual(metadata.creator, "Jane Doe")
        XCTAssertEqual(metadata.creditLine, "Jane Doe", "the publish day written as `date` isn't the art's own date")
        XCTAssertEqual(metadata.sourceLine, "Unsplash · Unsplash License")
    }

    func testSourceAndLicenseFallBackToLicenseDetails() throws {
        let json = Data("""
        {"title": "T", "license_details": {"source": "artic", "type": "CC0-1.0"}}
        """.utf8)
        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)
        XCTAssertEqual(metadata.sourceLine, "Art Institute of Chicago · Public domain (CC0 1.0)")
    }

    func testUnknownSourceAndLicenseShowAsWritten() throws {
        let json = Data("""
        {"title": "T", "source": "rijks", "license": "CC-BY-4.0", "license_details": "oops"}
        """.utf8)
        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)
        XCTAssertEqual(metadata.sourceLine, "rijks · CC-BY-4.0")
        XCTAssertEqual(metadata.creditLine, "")
    }

    // Without published_date the artwork's own date is the caption's date, so it isn't repeated.
    func testCreditLineLeavesTheOwnDateToTheCaptionWithoutAPublishDay() {
        let metadata = ArtworkMetadata(title: "T", artist: "A", date: "ca. 1750", styleTitle: "", styleArtist: "")
        XCTAssertEqual(metadata.creditLine, "A")
        XCTAssertEqual(metadata.caption, "ca. 1750")
    }

    // MARK: - Publish day fallbacks (bauhaus-android parity)

    // Metadata published before `published_date` existed still has `generated_at`, from the same
    // run's UTC clock. Python writes microseconds, which ISO8601DateFormatter rejects.
    func testPublishedDateFallsBackToGeneratedAt() throws {
        func published(_ fields: String) throws -> String? {
            try decoder.decode(ArtworkMetadata.self, from: Data("{\"title\": \"T\", \(fields)}".utf8)).publishedDate
        }
        XCTAssertEqual(try published(#""generated_at": "2026-12-16T04:10:39.987101+00:00""#), "2026-12-16")
        XCTAssertEqual(try published(#""generated_at": "2026-12-16T04:10:39+00:00""#), "2026-12-16")
        XCTAssertEqual(try published(#""generated_at": "2026-12-16T04:10:39.5Z""#), "2026-12-16")
        XCTAssertEqual(try published(#""generated_at": "2026-12-15T23:30:00.1-05:00""#), "2026-12-16", "a UTC day")
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39.+00:00""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39Z.5""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39.5Z.6""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39.5Z+01:00""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39+00:00Z""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39+00:00junk""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39+12:99""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16T04:10:39+25:00""#))
        XCTAssertNil(try published(#""generated_at": "2026-12-16""#))
        XCTAssertNil(try published(#""generated_at": "yesterday""#))
        // Found by testTimestampFuzz: ISO8601DateFormatter read these as some far-off year.
        XCTAssertNil(try published(#""generated_at": "20E6-12-16T24:00:00Z""#))
        XCTAssertNil(try published(#""generated_at": "2e26-02-29T00:00:00+14:00""#))
        XCTAssertEqual(
            try published(#""published_date": "2026-12-14", "generated_at": "2026-12-16T04:10:39Z""#), "2026-12-14"
        )
        XCTAssertEqual(
            try published(#""published_date": "Dec 14", "generated_at": "2026-12-16T04:10:39Z""#), "2026-12-16",
            "a published_date that isn't a day"
        )
        XCTAssertNil(try published(#""published_date": "Dec 14""#))
    }

    /// Seeded fuzz: timestamps built from date, time, fraction and offset pieces (valid and not)
    /// never crash, and any day read back is the UTC day the pieces describe when they are valid.
    func testTimestampFuzz() {
        var rng = SplitMix64(seed: 0x7135_7A39)
        let days = ["2026-12-16", "2026-02-29", "2024-02-29", "2026-1-5", "", "2026-12-16T"]
        let times = ["T04:10:39", "T23:59:59", "T00:00:00", "T24:00:00", "T4:1:3", " 04:10:39", ""]
        let fractions = ["", ".", ".5", ".987101", ".123456789012", ".x", "..1", ".\u{0661}"]
        let offsets = ["Z", "+00:00", "-05:00", "+14:00", "+0000", "", "z", "+25:00", "+00:00Z"]
        let cases = ProcessInfo.processInfo.environment["PROPERTY_CASES"].flatMap(Int.init) ?? 5_000
        for _ in 0..<cases {
            let pick = { (list: [String]) in list[Int(rng.next() % UInt64(list.count))] }
            let parts = [pick(days), pick(times), pick(fractions), pick(offsets)]
            var text = parts.joined()
            if rng.next() % 6 == 0, !text.isEmpty {
                var scalars = Array(text.unicodeScalars)
                scalars[Int(rng.next() % UInt64(scalars.count))] = UnicodeScalar(UInt8(rng.next() % 128))
                text = String(String.UnicodeScalarView(scalars))
            }
            guard let day = ArtworkMetadata.utcDay(ofTimestamp: text) else { continue }
            XCTAssertNotNil(BauhausAPI.day(from: day), text)
            if parts[2].isEmpty || parts[2].dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) && parts[2].count > 1,
               let reference = ISO8601DateFormatter().date(from: parts[0] + parts[1] + parts[3]),
               text == parts.joined() {
                XCTAssertEqual(day, BauhausAPI.dateString(from: reference), text)
            }
        }
    }

    func testNonObjectStillFails() {
        XCTAssertThrowsError(try decoder.decode(ArtworkMetadata.self, from: Data("[]".utf8)))
    }

    // `date` is the artwork's own date; the day shown is the UTC publish day.
    func testFormattedDateUsesPublishedDate() throws {
        let json = Data("""
        {"title": "Evening Rain", "artist": "Hiroshige", "date": "ca. 1834–35",
         "style_title": "Wheat Field", "style_artist": "Van Gogh", "published_date": "2026-12-14"}
        """.utf8)

        let metadata = try decoder.decode(ArtworkMetadata.self, from: json)
        XCTAssertEqual(metadata.date, "ca. 1834–35")
        XCTAssertEqual(metadata.publishedDate, "2026-12-14")
        XCTAssertEqual(metadata.formattedDate, "Dec 14")
    }

    func testFormattedPublishedDateIgnoresLocalTimeZone() throws {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))

        let metadata = ArtworkMetadata(
            title: "T", artist: "A", date: "", styleTitle: "S", styleArtist: "SA", publishedDate: "2026-12-14"
        )
        XCTAssertEqual(metadata.formattedDate, "Dec 14")
    }
}
