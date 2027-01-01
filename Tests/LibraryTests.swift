import XCTest
@testable import PoyoTV

@MainActor
final class LibraryTests: XCTestCase {
    func testKeepsWhatWasSavedAndWatched() throws {
        let file = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        let show = try Samples.show()
        let library = Library(file: file)
        library.toggleSaved(show)
        library.note(show, episode: 3)
        library.note(show, episode: nil)
        library.setPath("/watch/a/b", for: show.id)

        let again = Library(file: file)
        XCTAssertEqual(again.saved, [show])
        XCTAssertEqual(again.watched, [.init(show: show, episode: 3)])
        XCTAssertEqual(again.path(show.id), "/watch/a/b")
        again.toggleSaved(show)
        again.removeWatched(show)
        XCTAssertTrue(Library(file: file).saved.isEmpty)
        XCTAssertTrue(Library(file: file).watched.isEmpty)
    }

    func testTheLastOneWatchedComesFirst() throws {
        let library = Samples.library()
        var other = try Samples.show()
        other.id = 1
        library.note(try Samples.show(), episode: 1)
        library.note(other, episode: 2)
        XCTAssertEqual(library.watched.map(\.id), [1, 159042])
        library.note(try Samples.show(), episode: 2)
        XCTAssertEqual(library.watched.map(\.id), [159042, 1])
    }

    func testRemembersEveryEpisodeThatWasPlayed() throws {
        let file = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        let show = try Samples.show()
        let library = Library(file: file)
        library.note(show, episode: nil)
        XCTAssertEqual(library.played(show.id), [])
        for episode in [1, 2, 5] { library.note(show, episode: episode) }
        library.setPlayed(true, 9, of: 7)
        library.setPlayed(false, 2, of: show.id)
        library.removeWatched(show)
        XCTAssertEqual(Library(file: file).played(show.id), [1, 5])
        XCTAssertEqual(Library(file: file).played(7), [9])
        // Playing one again that was marked as not played, while it is still the newest.
        library.note(show, episode: 5)
        library.setPlayed(false, 5, of: show.id)
        library.note(show, episode: 5)
        XCTAssertEqual(Library(file: file).played(show.id), [1, 5])
    }

    func testALibraryFromBeforeStaysReadable() throws {
        let file = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        let show = try JSONSerialization.jsonObject(with: JSONEncoder().encode(try Samples.show()))
        let old: [String: Any] = ["saved": [show], "watched": [["show": show, "episode": 4]], "paths": ["159042": "/watch/a/b"]]
        try JSONSerialization.data(withJSONObject: old).write(to: file)
        let library = Library(file: file)
        XCTAssertEqual(library.saved.map(\.id), [159042])
        XCTAssertEqual(library.watched.first?.episode, 4)
        XCTAssertEqual(library.path(159042), "/watch/a/b")
        XCTAssertEqual(library.played(159042), [4])
    }

    func testEpisodesToList() throws {
        var show = try Samples.show()
        show.status = "RELEASING"
        show.nextAiringEpisode = .init(episode: 6, airingAt: 0)
        XCTAssertEqual(EpisodeSidebar.count(of: show, playing: 3), 5)
        XCTAssertEqual(EpisodeSidebar.count(of: show, playing: 6), 6)
        XCTAssertEqual(EpisodeSidebar.count(of: nil, playing: 6), 0)
        show.format = "MOVIE"
        XCTAssertEqual(EpisodeSidebar.count(of: show, playing: 1), 0)
    }

    func testAFileItCantReadIsKept() throws {
        let file = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        try Data("not a library".utf8).write(to: file)
        XCTAssertTrue(Library(file: file).saved.isEmpty)
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("unreadable"), encoding: .utf8), "not a library")
    }
}
