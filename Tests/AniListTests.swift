import XCTest
@testable import PoyoTV

@MainActor
final class AniListTests: XCTestCase {
    override func setUp() async throws { try Samples.answer() }

    func testReadsAShow() async throws {
        let details = try await AniList.show(159042)
        XCTAssertEqual(details.show.name, "Reincarnated as a Sword Season 2")
        XCTAssertEqual(details.show.searchTitles, ["Reincarnated as a Sword Season 2", "Tensei Shitara Ken Deshita 2nd Season"])
        XCTAssertEqual(details.show.airedEpisodes, 12)
        XCTAssertEqual(details.show.plainDescription, "First line.\n\nA second one & the end.")
        XCTAssertEqual(details.related.map(\.kind), ["Prequel", "Sequel"], "Manga is left out")
        XCTAssertFalse(details.recommended.isEmpty)
    }

    func testAsksOnceAndAgainWhenToldTo() async throws {
        _ = try await AniList.home()
        _ = try await AniList.home()
        XCTAssertEqual(Samples.asked, ["home"])
        AniList.forgetAnswers()
        _ = try await AniList.home()
        XCTAssertEqual(Samples.asked, ["home", "home"])
    }

    func testTheScheduleHasNothingForAdults() async throws {
        let episodes = try await AniList.schedule(on: Date())
        XCTAssertFalse(episodes.isEmpty)
        XCTAssertFalse(episodes.contains { $0.media.isAdult == true })
    }

    func testSaysWhatWentWrong() async throws {
        AniList.send = { request in
            (Data(#"{"errors":[{"message":"User not found"}],"data":{"MediaListCollection":null}}"#.utf8),
             HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await AniList.lists(of: "nobody")
            XCTFail("There is no such user")
        } catch { XCTAssertEqual(error.localizedDescription, "AniList: User not found") }
        AniList.send = { (Data(), HTTPURLResponse(url: $0.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!) }
        do {
            _ = try await AniList.search("anything")
            XCTFail("It was too busy")
        } catch { XCTAssertTrue(error.localizedDescription.contains("too many requests")) }
    }

    func testCountsOnlyEpisodesThatAreOut() throws {
        var show = try Samples.show()
        show.nextAiringEpisode = .init(episode: 5, airingAt: 0)
        XCTAssertEqual(show.airedEpisodes, 4)
        show.nextAiringEpisode = nil
        show.status = "NOT_YET_RELEASED"
        XCTAssertEqual(show.airedEpisodes, 0)
    }

    func testSeasonsGoOnIntoTheNextYear() throws {
        let calendar = Calendar(identifier: .gregorian)
        let season = Season(try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))))
        XCTAssertEqual(season.title, "Fall 2026")
        XCTAssertEqual(season.next.title, "Winter 2027")
        XCTAssertEqual(season.next.next.title, "Spring 2027")
    }
}
