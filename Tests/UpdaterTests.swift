import XCTest
@testable import PoyoTV

final class UpdaterTests: XCTestCase {
    func testComparesVersionsAsNumbers() {
        XCTAssertTrue(Updater.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertFalse(Updater.isNewer("1.0.9", than: "1.0.10"))
        XCTAssertFalse(Updater.isNewer("1.0.9", than: "1.0.9"))
    }

    /// The very words that signer/sign.py writes.
    func testReadsWhatTheSignerHandsOut() throws {
        let feed = Data(#"{"version": "1.0.7", "manifest": "https://tv.example/key/1.0.7/app.plist", "page": "https://tv.example/key/"}"#.utf8)
        let release = try JSONDecoder().decode(Updater.SignedRelease.self, from: feed)
        let update = try XCTUnwrap(Updater.update(from: release, current: "1.0.6"))
        XCTAssertEqual(update.version, "1.0.7")
        XCTAssertEqual(update.link.absoluteString,
                       "itms-services://?action=download-manifest&url=https%3A%2F%2Ftv%2Eexample%2Fkey%2F1%2E0%2E7%2Fapp%2Eplist")
        XCTAssertEqual(update.page.absoluteString, "https://tv.example/key/")
        XCTAssertNil(Updater.update(from: release, current: "1.0.7"))
    }

    func testAManifestHasToBeSecure() {
        XCTAssertNil(Updater.systemLink(manifest: URL(string: "http://tv.example/app.plist")!))
    }

    func testAnUnsignedCopyIsSentToTheReleasePage() throws {
        let answer = Data(#"{"tag_name": "v1.0.8", "html_url": "https://github.com/DeoTime/PoyoTV/releases/tag/v1.0.8", "assets": []}"#.utf8)
        let release = try JSONDecoder().decode(Updater.Release.self, from: answer)
        XCTAssertEqual(Updater.update(from: release, current: "1.0.7")?.link, release.html_url)
        XCTAssertNil(Updater.update(from: release, current: "1.0.8"))
    }
}
