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
        XCTAssertEqual(full.caption, "Hokusai · Dec 14")
        XCTAssertEqual(full.accessibilityDescription, "Artwork: T styled after Hokusai, Dec 14")

        let noArtist = ArtworkMetadata(
            title: "T", artist: "A", date: "", styleTitle: "S", styleArtist: "", publishedDate: "2026-12-14"
        )
        XCTAssertEqual(noArtist.caption, "Dec 14")
        XCTAssertEqual(noArtist.accessibilityDescription, "Artwork: T, Dec 14")

        let nothing = ArtworkMetadata(title: "T", artist: "", date: "", styleTitle: "", styleArtist: "")
        XCTAssertEqual(nothing.caption, "")
        XCTAssertEqual(nothing.accessibilityDescription, "Artwork: T")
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
