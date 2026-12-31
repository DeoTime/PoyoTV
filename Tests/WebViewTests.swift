import AVFoundation
import WebKit
import XCTest
@testable import PoyoTV

/// The app's own web view, with a made-up page in it that says it is the site. Nothing is fetched.
@MainActor
final class WebViewTests: XCTestCase {
    private var controller: WebViewController!
    private var window: UIWindow!

    override func setUp() async throws {
        controller = WebViewController(opensAtLaunch: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        controller.webView.loadHTMLString("""
        <!doctype html><title>ready</title>
        <a id="ad" href="https://ads.example/win" target="_blank">ad</a><a id="away" href="https://ads.example/away">away</a>
        <video id="video" playsinline></video>
        """, baseURL: URL(string: "https://www.miruro.tv/watch/1")!)
        try await until("the page is there") { self.controller.webView.title == "ready" && !self.controller.webView.isLoading }
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        controller = nil
    }

    private func until(_ what: String, _ isTrue: () -> Bool) async throws {
        for _ in 0..<600 where !isTrue() { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(isTrue(), what)
    }

    private func run(_ script: String) async throws -> Any? {
        try await controller.webView.callAsyncJavaScript(script, contentWorld: .page)
    }

    private func isStillThere() -> Bool { controller.webView.url?.absoluteString == "https://www.miruro.tv/watch/1" }

    func testAPopUpIsBlockedAndNamed() async throws {
        _ = try await run("document.getElementById('ad').click(); return true")
        try await until("the notice shows") { !self.controller.notice.isHidden }
        XCTAssertEqual(controller.notice.configuration?.title, "Blocked ads.example")
        XCTAssertTrue(isStillThere())
    }

    func testThePageCantBeSentAway() async throws {
        _ = try await run("document.getElementById('away').click(); return true")
        try await until("the notice shows") { !self.controller.notice.isHidden }
        XCTAssertTrue(isStillThere())
        XCTAssertTrue(controller.errorView.isHidden)
        let title = try await run("return document.title") as? String
        XCTAssertEqual(title, "ready")
    }

    func testVideoCanGoFullScreenAndFloat() async throws {
        let fullscreen = try await run("return document.fullscreenEnabled || document.webkitFullscreenEnabled") as? Bool
        XCTAssertEqual(fullscreen, true)
        let configuration = controller.webView.configuration
        XCTAssertTrue(configuration.allowsInlineMediaPlayback)
        XCTAssertTrue(configuration.allowsPictureInPictureMediaPlayback)
        XCTAssertTrue(configuration.mediaTypesRequiringUserActionForPlayback.isEmpty)
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .playback)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String], ["audio"])
    }

    func testNoticesAVideoThatFloats() async throws {
        XCTAssertFalse(controller.isFloating)
        _ = try await run("document.getElementById('video').dispatchEvent(new Event('enterpictureinpicture')); return true")
        try await until("it floats") { self.controller.isFloating }
        _ = try await run("document.getElementById('video').dispatchEvent(new Event('leavepictureinpicture')); return true")
        try await until("it is back") { !self.controller.isFloating }
    }

    func testPlayersCanTellThatItIsSafari() async throws {
        let agent = try await run("return navigator.userAgent") as? String
        XCTAssertTrue(try XCTUnwrap(agent).hasSuffix("Safari/605.1.15"), agent ?? "")
    }
}
