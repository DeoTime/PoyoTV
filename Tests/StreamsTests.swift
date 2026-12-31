import XCTest
@testable import PoyoTV

final class StreamsTests: XCTestCase {
    func testPairingLinkNeverPutsCodeInTheOrigin() throws {
        let (origin, code) = try StreamAPI.pairing(" https://media.example:8443/#pair=ABCD-2345-WXYZ ", code: "")
        XCTAssertEqual(origin.absoluteString, "https://media.example:8443")
        XCTAssertEqual(code, "ABCD2345WXYZ")
        XCTAssertEqual(try StreamAPI.pairing("https://media.example/", code: "abcd 2345 wxyz").1, code)
        for text in ["http://media.example", "https://user@media.example", "https://media.example/?token=abc",
                     "https://media.example/not-the-server", "media.example"] {
            XCTAssertThrowsError(try StreamAPI.pairing(text, code: code))
        }
        XCTAssertThrowsError(try StreamAPI.pairing("https://media.example", code: "123"))
    }

    func testMediaPathsStayAtThePairedOrigin() throws {
        let origin = try XCTUnwrap(URL(string: "https://media.example:8443"))
        let path = "/media/1234567890abcdef_UPPER-lower/master.m3u8"
        XCTAssertEqual(try StreamAPI.media(path, at: origin).absoluteString, origin.absoluteString + path)
        for bad in ["//other.example/media/x", "/media/../../master.m3u8", path + "?redirect=1", "/v1/jobs"] {
            XCTAssertThrowsError(try StreamAPI.media(bad, at: origin))
        }
    }

    @MainActor func testEpisodeQuery() {
        XCTAssertEqual(Streams.phrase("Example", episode: 2), "Example 02")
        XCTAssertEqual(Streams.phrase("Example", episode: 113), "Example 113")
        XCTAssertEqual(Streams.phrase("Example", episode: nil), "Example")
    }

    func testReleaseAndPlaybackContract() throws {
        let releases = try JSONDecoder().decode(StreamAPI.Results.self, from: Data(#"{"results":[{"id":42,"title":"Demo","size":"4 GiB","seeders":23,"leechers":1,"trusted":true,"category":"Anime","published":"2026-01-01"}]}"#.utf8))
        XCTAssertEqual(releases.results.first?.seeders, 23)
        let shelf = try JSONDecoder().decode(StreamAPI.Shelf.self, from: Data(#"{"free":8589934592,"jobs":[{"id":42,"title":"Demo","state":"stoppedDL","speed":0,"seeds":0,"progress":0.45,"files":[{"id":3,"name":"Release/Example.mkv","size":4294967296,"selected":true,"progress":0.45}]}]}"#.utf8))
        let job = try XCTUnwrap(shelf.jobs.first)
        XCTAssertTrue(job.paused)
        XCTAssertEqual(job.files.first?.leaf, "Example.mkv")
        XCTAssertEqual(job.files.first?.size, 4294967296)
        let play = try JSONDecoder().decode(StreamAPI.Playback.self, from: Data(#"{"id":"test","status":"buffering","message":"Waiting for pieces","audio":[],"subtitles":[]}"#.utf8))
        XCTAssertNil(play.playlist)
    }
}
