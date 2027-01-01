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
        // A server from before skipping says neither.
        XCTAssertNil(play.start)
        XCTAssertNil(play.duration)
        let later = try JSONDecoder().decode(StreamAPI.Playback.self, from: Data(#"{"id":"test","status":"ready","message":"Ready","playlist":"/x","audio":[],"subtitles":[],"start":100.0,"duration":null}"#.utf8))
        XCTAssertEqual(later.start, 100)
        XCTAssertNil(later.duration)
    }

    func testJumpsUseWhatIsHereAndReopenForTheRest() {
        func move(_ target: Double, base: Double = 100, reach: Double = 200, duration: Double? = 1400, canReopen: Bool = true) -> StreamPlayback.Move {
            StreamPlayback.move(to: target, base: base, reach: reach, duration: duration, canReopen: canReopen)
        }
        XCTAssertEqual(move(150), .within(150))
        XCTAssertEqual(move(900), .reopen(900))
        XCTAssertEqual(move(40), .reopen(40))
        XCTAssertEqual(move(-20), .reopen(0))
        XCTAssertEqual(move(-20, base: 0), .within(0))
        // More arrives all the time, so a little past the end waits there.
        XCTAssertEqual(move(203), .within(200))
        XCTAssertEqual(move(5000), .reopen(1397))
        // A server that can't begin elsewhere.
        XCTAssertEqual(move(900, base: 0, duration: nil, canReopen: false), .within(200))
    }

    func testTheLoadedPartIsTheOneAroundThePlace() {
        let ranges = [(start: 0.0, end: 40.0), (start: 60.0, end: 200.0)]
        XCTAssertEqual(StreamPlayback.loaded(ranges, base: 600, around: 610), 600...640)
        XCTAssertEqual(StreamPlayback.loaded(ranges, base: 600, around: 700), 660...800)
        XCTAssertNil(StreamPlayback.loaded(ranges, base: 600, around: 650))
        XCTAssertNil(StreamPlayback.loaded([(start: .nan, end: .nan)], base: 0, around: 0))
        XCTAssertNil(StreamPlayback.loaded([], base: 0, around: 0))
    }

    func testThePartsOfAFile() throws {
        let play = try JSONDecoder().decode(StreamAPI.Playback.self, from: Data(#"{"id":"test","status":"ready","message":"Ready","audio":[],"subtitles":[],"skips":[{"kind":"op","start":91,"end":108.5},{"kind":"ed","start":1324,"end":1420}]}"#.utf8))
        let parts = try XCTUnwrap(play.skips)
        XCTAssertEqual(parts.map(\.title), ["Skip Opening", "Skip Ending"])
        XCTAssertEqual([90.9, 91, 106, 107, 108.5].map(parts[0].covers), [false, true, true, false, false])
    }

    func testNothingIsLeftToSkipWhereASkipLands() {
        let ending = SkipPart(kind: .ending, start: 1324, end: 1420)
        XCTAssertEqual(StreamPlayback.part(of: [ending], at: 1400, duration: 1420), ending)
        guard case .within(let landing) = StreamPlayback.move(to: ending.end, base: 0, reach: 1420, duration: 1420, canReopen: true) else {
            return XCTFail("It is all there")
        }
        XCTAssertNil(StreamPlayback.part(of: [ending], at: landing, duration: 1420))
        XCTAssertNil(StreamPlayback.part(of: [ending], at: landing - 0.1, duration: 1420))
        XCTAssertEqual(StreamPlayback.part(of: [ending], at: 1416, duration: nil), ending)
    }

    func testTheFilesOwnMarksCountFirst() {
        let opening = SkipPart(kind: .opening, start: 91, end: 108), other = SkipPart(kind: .opening, start: 0, end: 90)
        let ending = SkipPart(kind: .ending, start: 1324, end: 1415), recap = SkipPart(kind: .recap, start: 80, end: 120)
        XCTAssertEqual(SkipPart.merge([opening], [other, ending, recap]), [opening, ending])
        XCTAssertEqual(SkipPart.merge([], [other, ending]), [other, ending])
    }

    private func found(_ kind: String, _ start: Double, _ end: Double, _ length: Double) -> String {
        #"{"interval":{"startTime":\#(start),"endTime":\#(end)},"skipType":"\#(kind)","skipId":"x","episodeLength":\#(length)}"#
    }

    func testOnlyTimesOfTheSameCutCount() throws {
        let answer = [found("op", -0.5, 90, 1420), found("ed", 1324.8, 1425, 1422.5), found("recap", 100, 130, 1446), found("mixed-op", 1, 90, 1420),
                      found("op", 50, 52, 1420), found("op", 0, 900, 1420)].joined(separator: ",")
        let parts = try SkipTimes.read(Data(#"{"found":true,"results":[\#(answer)]}"#.utf8), length: 1420)
        XCTAssertEqual(parts, [SkipPart(kind: .opening, start: 0, end: 90), SkipPart(kind: .ending, start: 1324.8, end: 1420)])
    }

    @MainActor
    func testAsksForTheEpisodeByItsOtherNumber() async throws {
        let (old, before) = (AniList.send, SkipTimes.send)
        defer { AniList.send = old; SkipTimes.send = before; AniList.forgetAnswers() }
        AniList.forgetAnswers()
        func answer(_ text: String, _ code: Int, _ request: URLRequest) -> (Data, URLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        AniList.send = { answer(#"{"data":{"Media":{"idMal":47790}}}"#, 200, $0) }
        var asked: URL?
        let one = #"{"found":true,"results":[\#(found("op", 0, 90, 1420))]}"#
        SkipTimes.send = { asked = $0.url; return answer(one, 200, $0) }
        let parts = try await SkipTimes.find(show: 129898, episode: 1, length: 1420.04)
        XCTAssertEqual(parts, [SkipPart(kind: .opening, start: 0, end: 90)])
        XCTAssertEqual(asked?.path, "/v2/skip-times/47790/1")
        XCTAssertEqual(asked?.query(percentEncoded: false), "types[]=op&types[]=ed&types[]=recap&episodeLength=1420.040")
        SkipTimes.send = { answer(#"{"found":false,"results":[]}"#, 404, $0) }
        let none = try await SkipTimes.find(show: 129898, episode: 2, length: 1420)
        XCTAssertEqual(none, [])
        SkipTimes.send = { answer("", 500, $0) }
        do {
            _ = try await SkipTimes.find(show: 129898, episode: 2, length: 1420)
            XCTFail("It may work the next time")
        } catch {}
    }

    func testTimesAreTheVideosOwn() {
        XCTAssertEqual(StreamPlayback.clock(0), "0:00")
        XCTAssertEqual(StreamPlayback.clock(754.9), "12:34")
        XCTAssertEqual(StreamPlayback.clock(5025), "1:23:45")
        XCTAssertEqual(StreamPlayback.clock(.nan), "0:00")
    }
}
