import XCTest
@testable import PoyoTV

final class SiteTests: XCTestCase {
    private func url(_ text: String) -> URL { URL(string: text)! }

    override func setUp() { clear() }
    override func tearDown() { clear() }

    private func clear() {
        for key in [Site.homeKey, "last_page"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    func testStartsAtMiruroTV() {
        XCTAssertEqual(Site.home, url("https://www.miruro.tv"))
        UserDefaults.standard.set("  ", forKey: Site.homeKey)
        XCTAssertEqual(Site.home, url("https://www.miruro.tv"))
    }

    func testReadsAnAddressHoweverItIsTyped() {
        for text in ["miruro.cx", " https://miruro.cx ", "http://miruro.cx/watch/1?ep=2"] {
            XCTAssertEqual(Site.parse(text), url("https://miruro.cx"), text)
        }
        for text in [nil, "", "miruro", "not an address"] { XCTAssertNil(Site.parse(text), text ?? "nil") }
    }

    func testKeepsTheSiteAndSignInInTheApp() {
        for text in ["https://www.miruro.tv/watch/a/b?ep=1", "https://miruro.cx/", "https://status.miruro.com/",
                     "https://anilist.co/api/v2/oauth/authorize", "https://myanimelist.net/v1/oauth2/authorize"] {
            XCTAssertTrue(Site.opensInApp(url(text)), text)
        }
    }

    func testKeepsEverythingElseOut() {
        for text in ["https://ads.example/", "https://miruro.tv.ads.example/", "https://notmiruro.tv/", "https://ads.example/miruro.tv",
                     "https://miruro.tv@ads.example/", "itms-apps://apps.apple.com/app/1", "javascript:alert(1)"] {
            XCTAssertFalse(Site.opensInApp(url(text)), text)
        }
    }

    func testOnlySigningInOpensAWindowOnAniList() {
        XCTAssertTrue(Site.windowOpensInApp(url("https://anilist.co/api/v2/oauth/authorize?client_id=1")))
        XCTAssertFalse(Site.windowOpensInApp(url("https://anilist.co/anime/1")))
        XCTAssertFalse(Site.windowOpensInApp(url("https://ads.example/oauth")))
        XCTAssertTrue(Site.windowOpensInApp(url("https://www.miruro.tv/info/1")))
    }

    func testFindsTheNewDomainButNotTheListOfThem() {
        XCTAssertEqual(Site.found(url("https://www.miruro.cx/")), url("https://www.miruro.cx"))
        XCTAssertNil(Site.found(Site.finder))
        XCTAssertNil(Site.found(url("https://www.miruro.com/")))
        XCTAssertNil(Site.found(url("https://ads.example/")))
    }

    func testReopensThePageOnlyOnTheSameSite() {
        Site.lastPage = url("https://www.miruro.tv/watch/a?ep=3")
        XCTAssertEqual(Site.lastPage, url("https://www.miruro.tv/watch/a?ep=3"))
        Site.home = url("https://miruro.cx")
        XCTAssertNil(Site.lastPage)
    }

    func testAnAddressFromSettingsCounts() {
        UserDefaults.standard.set("anime.example", forKey: Site.homeKey)
        XCTAssertTrue(Site.opensInApp(url("https://www.anime.example/watch")))
        XCTAssertFalse(Site.isHome(url("https://www.miruro.tv/")))
    }
}
