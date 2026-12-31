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

    func testEpisodeSelection() throws {
        let response = Data(#"{"id":42,"file":{"id":3,"name":"Pack/Video.mkv","size":12345,"selected":true,"progress":0.2,"label":"Example · Episode 4","show":12,"episode":4}}"#.utf8)
        let answer = try JSONDecoder().decode(StreamAPI.Episode.self, from: response)
        XCTAssertEqual(answer.id, 42)
        XCTAssertEqual(answer.file.id, 3)
        XCTAssertEqual(answer.file.displayName, "Example · Episode 4")
        XCTAssertEqual(answer.file.show, 12)
        XCTAssertEqual(answer.file.episode, 4)
        XCTAssertTrue(answer.file.selected)
    }

    func testShowPageFactsAndAvailability() throws {
        let response = Data(#"{"id":12,"title":{"english":"Demo"},"format":"TV","startDate":{"year":2025,"month":4,"day":1},"studios":{"nodes":[{"name":"Test Studio"}]},"status":"RELEASING","episodes":12,"nextAiringEpisode":{"episode":1,"airingAt":100}}"#.utf8)
        var show = try JSONDecoder().decode(Show.self, from: response)
        XCTAssertTrue(show.premiere?.contains("2025") == true)
        XCTAssertEqual(show.studios?.nodes?.first?.name, "Test Studio")
        XCTAssertFalse(show.canPlay)
        show.nextAiringEpisode?.episode = 3
        XCTAssertEqual(show.airedEpisodes, 2)
        XCTAssertTrue(show.canPlay)
        show.status = "NOT_YET_RELEASED"
        XCTAssertFalse(show.canPlay)
        show.nextAiringEpisode = nil
        show.status = "FINISHED"
        show.format = "MOVIE"
        show.episodes = nil
        XCTAssertTrue(show.canPlay)
        XCTAssertEqual(show.airedEpisodes, 1)
    }

    func testDownloadAndPlaybackContract() throws {
        let shelf = try JSONDecoder().decode(StreamAPI.Shelf.self, from: Data(#"{"free":8589934592,"jobs":[{"id":42,"title":"Demo","state":"stoppedDL","speed":0,"seeds":0,"progress":0.45,"files":[{"id":3,"name":"Release/Example.mkv","size":4294967296,"selected":true,"progress":0.45}]}]}"#.utf8))
        let job = try XCTUnwrap(shelf.jobs.first)
        XCTAssertTrue(job.paused)
        XCTAssertEqual(job.files.first?.leaf, "Example.mkv")
        XCTAssertEqual(job.files.first?.size, 4294967296)
        let play = try JSONDecoder().decode(StreamAPI.Playback.self, from: Data(#"{"id":"test","status":"buffering","message":"Waiting for pieces","audio":[],"subtitles":[]}"#.utf8))
        XCTAssertNil(play.playlist)
    }
}
