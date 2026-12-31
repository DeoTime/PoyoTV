import UIKit
import WebKit

/// What the browser needs of the blocker. It is behind this because web extensions need a newer iPadOS than the app does.
@MainActor
protocol Blocking: AnyObject {
    /// uBlock's button, as it looks for the page on show. Nil until it runs.
    var icon: UIImage? { get }
    var onChange: (() -> Void)? { get set }
    func attach(to configuration: WKWebViewConfiguration)
    func start(in browser: UIViewController, webView: WKWebView) async throws
    func pageChanged()
    func showPopup(from button: UIView)
    func showSettings()
}

enum Blockers {
    /// Pages of the extension have addresses of this kind. uBlock looks for it to know that it is in Safari's engine.
    static let scheme = "safari-web-extension"

    @MainActor
    static func make(isPersistent: Bool) -> Blocking? {
        // The version uBlock Origin Lite itself asks for.
        if #available(iOS 18.6, *) { return Blocker(isPersistent: isPersistent) }
        return nil
    }
}

/// Runs uBlock Origin Lite, the web extension in uBlock/, for the app's web view.
@available(iOS 18.6, *)
@MainActor
final class Blocker: NSObject, Blocking {
    var onChange: (() -> Void)?
    let controller: WKWebExtensionController
    private(set) var context: WKWebExtensionContext?
    private let window = BrowserWindow()
    private weak var browser: UIViewController?
    private weak var popupSource: UIView?

    private static let registerScheme: Void = WKWebExtension.MatchPattern.registerCustomURLScheme(Blockers.scheme)

    init(isPersistent: Bool) {
        _ = Self.registerScheme
        controller = WKWebExtensionController(configuration: isPersistent ? .default() : .nonPersistent())
        super.init()
        controller.delegate = self
    }

    func attach(to configuration: WKWebViewConfiguration) { configuration.webExtensionController = controller }

    func start(in browser: UIViewController, webView: WKWebView) async throws {
        self.browser = browser
        window.tab.webView = webView
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let ublock = try await WKWebExtension(resourceBaseURL: resources.appending(path: "uBlock", directoryHint: .isDirectory))
        let context = WKWebExtensionContext(for: ublock)
        // Both stay the same for good: the settings and custom filters are kept under them.
        context.uniqueIdentifier = "ublock-origin-lite"
        if let base = URL(string: "\(Blockers.scheme)://6b1f2a54-3c0e-4c55-9d57-0b6c1f4e7a21/") { context.baseURL = base }
        for permission in ublock.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in ublock.requestedPermissionMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        try controller.load(context)
        self.context = context
        try await context.loadBackgroundContent()
        // uBlock waits for this before it switches its lists on in Safari.
        controller.didFocusWindow(window)
        onChange?()
    }

    // MARK: Its button

    var icon: UIImage? { context?.action(for: window.tab)?.icon(for: CGSize(width: 32, height: 32)) }

    func pageChanged() {
        guard context != nil else { return }
        controller.didChangeTabProperties([.URL, .title, .loading], for: window.tab)
        onChange?()
    }

    func showPopup(from button: UIView) {
        popupSource = button
        context?.performAction(for: window.tab)
    }

    func showSettings() {
        if let page = context?.optionsPageURL { show(page) }
    }

    /// One of the extension's own pages, over the site.
    private func show(_ page: URL) {
        guard let configuration = context?.webViewConfiguration else { return }
        let sheet = UINavigationController(rootViewController: ExtensionPage(page, configuration: configuration))
        sheet.modalPresentationStyle = .formSheet
        sheet.preferredContentSize = CGSize(width: 760, height: 900)
        present(sheet)
    }

    /// The popup is still up when it asks for the settings, so it goes first.
    private func present(_ controller: UIViewController) {
        guard let browser else { return }
        if browser.presentedViewController != nil {
            browser.dismiss(animated: true) { browser.present(controller, animated: true) }
        } else {
            browser.present(controller, animated: true)
        }
    }
}

@available(iOS 18.6, *)
extension Blocker: WKWebExtensionControllerDelegate {
    func webExtensionController(
        _ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext
    ) -> [any WKWebExtensionWindow] { [window] }

    func webExtensionController(
        _ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext
    ) -> (any WKWebExtensionWindow)? { window }

    func webExtensionController(
        _ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action,
        forExtensionContext context: WKWebExtensionContext
    ) { onChange?() }

    func webExtensionController(
        _ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
        for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void
    ) {
        guard let popup = action.popupViewController else { return completionHandler(CocoaError(.featureUnsupported)) }
        popup.modalPresentationStyle = .popover
        popup.popoverPresentationController?.sourceView = popupSource
        popup.popoverPresentationController?.sourceRect = popupSource?.bounds ?? .zero
        present(popup)
        completionHandler(nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        showSettings()
        completionHandler(nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
        for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void
    ) {
        open(configuration.url)
        completionHandler(nil, nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
        for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void
    ) {
        open(configuration.tabURLs.first)
        completionHandler(nil, nil)
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        if url.scheme == Blockers.scheme { show(url) } else { UIApplication.shared.open(url) }
    }
}

/// The app has one window with one tab, which is all an extension has to know.
@available(iOS 18.6, *)
@MainActor
final class BrowserWindow: NSObject, WKWebExtensionWindow {
    let tab = BrowserTab()

    override init() {
        super.init()
        tab.window = self
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { [tab] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { tab }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
}

@available(iOS 18.6, *)
@MainActor
final class BrowserTab: NSObject, WKWebExtensionTab {
    weak var webView: WKWebView?
    weak var window: BrowserWindow?

    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    func url(for context: WKWebExtensionContext) -> URL? { webView?.url }
    func title(for context: WKWebExtensionContext) -> String? { webView?.title }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { 0 }
    func isSelected(for context: WKWebExtensionContext) -> Bool { true }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { webView?.isLoading == false }
}

/// Shows one page of the extension, such as its settings.
@MainActor
final class ExtensionPage: UIViewController, WKUIDelegate {
    let webView: WKWebView
    private let page: URL

    init(_ page: URL, configuration: WKWebViewConfiguration) {
        self.page = page
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        title = "uBlock Origin Lite"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    required init?(coder: NSCoder) { fatalError("Created in code only") }

    override func loadView() { view = webView }

    override func viewDidLoad() {
        super.viewDidLoad()
        webView.uiDelegate = self
        webView.load(URLRequest(url: page))
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
        return nil
    }
}
