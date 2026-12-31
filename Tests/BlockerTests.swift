import WebKit
import XCTest
@testable import PoyoTV

/// uBlock Origin Lite itself, in the app's own web view, on a made-up page that says it is the site.
@available(iOS 18.6, *)
@MainActor
final class BlockerTests: XCTestCase {
    private var controller: WebViewController!
    private var window: UIWindow!

    override func setUp() async throws {
        controller = WebViewController(opensAtLaunch: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        controller = nil
    }

    private func until(_ what: String, seconds: Double = 30, _ isTrue: () async -> Bool) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if await isTrue() { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        XCTFail("Waited \(Int(seconds)) s for: \(what)")
    }

    private func openPage() async throws {
        let view = controller.webView
        view.loadHTMLString("""
        <!doctype html><title>page</title><p id="text">Episode 1</p><div class="monkey">An ad</div>
        """, baseURL: URL(string: "https://www.miruro.tv/watch/1")!)
        try await Task.sleep(nanoseconds: 300_000_000)
        try await until("the page is there") { view.title == "page" && !view.isLoading }
    }

    /// uBlock has a rule against pictures with /promo/ in their address on this site. The picture is this app's own icon.
    private func picture(_ word: String) async throws -> String? {
        try await controller.webView.callAsyncJavaScript("""
        return await new Promise(done => {
          const picture = new Image();
          picture.onload = () => done('loaded');
          picture.onerror = () => done('blocked');
          picture.src = 'https://raw.githubusercontent.com/DeoTime/PoyoTV/master/App/Assets.xcassets/AppIcon.appiconset/icon.png?a=/' + word + '/&b=' + Math.random();
        });
        """, arguments: ["word": word], contentWorld: .page) as? String
    }

    private func isShown(_ selector: String) async throws -> Bool? {
        try await controller.webView.callAsyncJavaScript(
            "return getComputedStyle(document.querySelector(selector)).display !== 'none'",
            arguments: ["selector": selector], contentWorld: .page) as? Bool
    }

    func testBlocksHidesAndHasItsControls() async throws {
        executionTimeAllowance = 420
        try await openPage()
        let before = try await picture("promo")
        XCTAssertEqual(before, "loaded", "Nothing is blocked before uBlock runs")
        let shownBefore = try await isShown(".monkey")
        XCTAssertEqual(shownBefore, true)

        let start = Date()
        await controller.startBlocker()
        print("MEASURED uBlock started after \(Date().timeIntervalSince(start)) s")
        let blocker = try XCTUnwrap(controller.blocker as? Blocker)
        let context = try XCTUnwrap(blocker.context, controller.notice.configuration?.subtitle ?? "No reason given")
        defer { print("MEASURED errors: \(context.errors.map(\.localizedDescription))") }

        try await until("an ad is blocked", seconds: 150) { (try? await self.picture("promo")) == "blocked" }
        print("MEASURED the first ad was blocked after \(Date().timeIntervalSince(start)) s")
        let other = try await picture("other")
        XCTAssertEqual(other, "loaded", "Other pictures still load")

        try await until("an ad's place is hidden", seconds: 60) {
            try? await self.openPage()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            return (try? await self.isShown(".monkey")) == false
        }
        print("MEASURED the first ad was hidden after \(Date().timeIntervalSince(start)) s")
        let text = try await isShown("#text")
        XCTAssertEqual(text, true)

        XCTAssertFalse(controller.blockerButton.isHidden)
        blocker.showPopup(from: controller.blockerButton)
        try await until("the popup opens") { self.controller.presentedViewController != nil }
        let popup = try XCTUnwrap(context.action(for: nil)?.popupWebView ?? popupView())
        try await until("the popup knows the site") {
            let words = try? await popup.callAsyncJavaScript("return document.body.innerText", contentWorld: .page) as? String
            return words?.contains("miruro.tv") == true
        }

        blocker.showSettings()
        try await until("the settings open") {
            (self.controller.presentedViewController as? UINavigationController)?.topViewController is ExtensionPage
        }
        let page = try XCTUnwrap((controller.presentedViewController as? UINavigationController)?.topViewController as? ExtensionPage)
        try await until("the settings know where they are") {
            (try? await page.webView.callAsyncJavaScript("return document.body.dataset.platform", contentWorld: .page) as? String) == "safari"
        }
    }

    private func popupView() -> WKWebView? {
        func find(_ view: UIView) -> WKWebView? { view as? WKWebView ?? view.subviews.lazy.compactMap(find).first }
        return (controller.presentedViewController?.view).flatMap(find)
    }
}
