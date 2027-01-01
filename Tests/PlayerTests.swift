import WebKit
import XCTest
@testable import PoyoTV

/// Finding and noting shows, on made-up pages with the site's addresses and links. Nothing is fetched.
@MainActor
final class PlayerTests: XCTestCase {
    private var library: Library!
    private var player: Player!
    private var window: UIWindow!
    private var opened: [String] = []
    /// What the made-up site has, by path.
    private var pages: [String: String] = [:]

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: Site.homeKey)
        try Samples.answer()
        library = Samples.library()
        let controller = WebViewController(opensAtLaunch: false)
        player = Player(controller: controller, library: library)
        player.openPage = { [unowned self] url in
            opened.append(url.path + (url.query().map { "?" + $0 } ?? ""))
            controller.webView.loadHTMLString("<!doctype html><title>page</title><main>\(pages[url.path] ?? "")</main>", baseURL: url)
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        pages = [
            "/search": """
            <a href="/watch/one/reincarnated-as-a-sword"></a><a href="/watch/one/reincarnated-as-a-sword">Reincarnated as a Sword</a>
            <a href="/watch/fake/same-name">Reincarnated as a Sword Season 2</a>
            <a href="/watch/two/reincarnated-as-a-sword-season-2">Reincarnated as a Sword Season 2</a>
            """,
            "/info/one/reincarnated-as-a-sword": Self.link(139587),
            "/info/fake/same-name": Self.link(5),
            "/info/two/reincarnated-as-a-sword-season-2": Self.link(159042),
            "/watch/one/reincarnated-as-a-sword": Self.link(139587),
            "/watch/two/reincarnated-as-a-sword-season-2": Self.link(159042)
        ]
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        player = nil
        library = nil
    }

    private static func link(_ id: Int) -> String { "<a href=\"https://anilist.co/anime/\(id)\">AniList</a>" }

    private func until(_ what: String, _ isTrue: () -> Bool) async throws {
        for _ in 0..<800 where !isTrue() { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(isTrue(), "\(what). Opened: \(opened)")
    }

    func testFindsTheShowOnceAndRemembersIt() async throws {
        let show = try Samples.show(), path = "/watch/two/reincarnated-as-a-sword-season-2"
        player.watch(show, episode: 3)
        XCTAssertTrue(player.isOpen)
        XCTAssertEqual(player.finding, show)
        try await until("the episode is noted") { self.library.episode(of: show) == 3 }
        try await until("it shows") { self.player.finding == nil }
        XCTAssertEqual(opened, ["/search?query=Reincarnated%20as%20a%20Sword%20Season%202", "/info/fake/same-name",
                                "/info/two/reincarnated-as-a-sword-season-2", path + "?ep=3"], "Names that match come first, and are checked")
        XCTAssertEqual(player.current?.show.id, show.id)
        XCTAssertEqual(library.path(show.id), path)

        opened = []
        player.close()
        XCTAssertFalse(player.isOpen)
        library.setPlayed(false, 3, of: show.id)
        player.watch(show, episode: 3)
        XCTAssertEqual(library.played(show.id), [3])
        XCTAssertTrue(player.isOpen)
        XCTAssertEqual(opened, [], "It is still there")
        player.watch(show, episode: 4)
        XCTAssertEqual(opened, [path + "?ep=4"], "It isn't looked for again")
        try await until("the next episode is noted") { self.library.episode(of: show) == 4 }
    }

    func testNotesWhatIsPickedOnTheSiteItself() async throws {
        let first = "/watch/one/reincarnated-as-a-sword"
        player.openPage(Miruro.watchPage(first, episode: 7))
        // Its name isn't known here, so it is asked for. The sample has one show for every number.
        try await until("it is noted") { self.library.watched.first?.episode == 7 }
        XCTAssertEqual(library.path(139587), first)
    }

    func testTheLinkOfTheShowBeforeDoesntCount() async throws {
        let show = try Samples.show()
        library.setPath("/watch/two/reincarnated-as-a-sword-season-2", for: show.id)
        pages["/watch/one/reincarnated-as-a-sword"] = Self.link(159042)
            + "<script>setTimeout(() => document.querySelector('a').href = 'https://anilist.co/anime/139587', 1500)</script>"
        player.openPage(Miruro.watchPage("/watch/one/reincarnated-as-a-sword", episode: 1))
        try await until("the new show is known") { self.library.path(139587) != nil }
        XCTAssertEqual(library.path(show.id), "/watch/two/reincarnated-as-a-sword-season-2")
    }

    func testClosingStopsTheSearch() async throws {
        pages["/search"] = ""
        player.watch(try Samples.show(), episode: 1)
        player.close()
        XCTAssertNil(player.finding)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(opened, [])
        XCTAssertFalse(player.isOpen)
    }

    func testItCanBeChosenByHand() async throws {
        pages["/search"] = ""
        player.watch(try Samples.show(), episode: 1)
        player.chooseOnSite()
        XCTAssertNil(player.finding)
        XCTAssertTrue(player.isOpen)
        XCTAssertEqual(opened.last, "/search?query=Reincarnated%20as%20a%20Sword%20Season%202")
        XCTAssertEqual(player.controller.notice.configuration?.title, "Choose the show")
    }

    func testAddressesKeepTheirSigns() throws {
        XCTAssertEqual(Miruro.searchPage("A+B & C?").absoluteString, "https://www.miruro.tv/search?query=A%2BB%20%26%20C?")
        XCTAssertEqual(Miruro.WatchPage(URL(string: "https://www.miruro.tv/watch/a/b?ep=11&audio=dub")!)?.episode, 11)
        XCTAssertNil(Miruro.WatchPage(URL(string: "https://www.miruro.tv/watch/a/b")!)?.episode)
        XCTAssertNil(Miruro.WatchPage(URL(string: "https://www.miruro.tv/info/a/b")!))
        XCTAssertNil(Miruro.WatchPage(URL(string: "https://ads.example/watch/a/b?ep=1")!))
    }
}
