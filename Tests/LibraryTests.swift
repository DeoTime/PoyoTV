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

    func testAFileItCantReadIsKept() throws {
        let file = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        try Data("not a library".utf8).write(to: file)
        XCTAssertTrue(Library(file: file).saved.isEmpty)
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("unreadable"), encoding: .utf8), "not a library")
    }
}
