import UIKit
import WebKit

final class WebViewController: UIViewController {
    let webView: WKWebView
    let notice = UIButton(configuration: .filled())
    let errorView = UIStackView()
    let blocker: Blocking?
    let blockerButton = UIButton(configuration: .plain())
    private let spinner = UIActivityIndicatorView(style: .large)
    private let errorLabel = UILabel()
    private let refresh = UIRefreshControl()

    private let opensAtLaunch: Bool
    private var loadedHome = Site.home
    private var requestedURL: URL?
    /// True from the moment the app itself opens a page until that page starts to show.
    private var isOpening = false
    /// True while the site's own forwarding address is asked which domain works.
    private var isFinding = false
    private var urlObservation: NSKeyValueObservation?
    private var noticeTimer: Timer?
    private var noticeURL: URL?
    private var isCheckingForUpdate = false
    private var hasCheckedAtLaunch = false
    private var hasBlockerSettled = false
    private var blockerStart: Task<Void, Never>?
    private var blockerProblem: String?
    private var wantedURL: URL?

    /// Every new address, also when the site changes page without a full load.
    var onAddress: ((URL) -> Void)?
    /// Whether a video floats over other apps, and so should go on when the player is closed.
    private(set) var isFloating = false
    var onFloating: (() -> Void)?

    /// The tests pass false, so that nothing is fetched.
    init(opensAtLaunch: Bool = true) {
        self.opensAtLaunch = opensAtLaunch
        blocker = Blockers.make(isPersistent: opensAtLaunch)
        let configuration = Self.configuration()
        blocker?.attach(to: configuration)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        configuration.userContentController.add(FloatingReports(self), contentWorld: .defaultClient, name: "floating")
    }

    required init?(coder: NSCoder) { fatalError("Created in code only") }

    static func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        // So that the site's own Autoplay and Auto Next switches work.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        // Players often sit in a frame of another site, so each frame reports for itself.
        configuration.userContentController.addUserScript(WKUserScript(source: """
        (() => {
          const tell = on => webkit.messageHandlers.floating.postMessage(on);
          document.addEventListener('webkitpresentationmodechanged', e => tell(e.target.webkitPresentationMode === 'picture-in-picture'), true);
          document.addEventListener('enterpictureinpicture', () => tell(true), true);
          document.addEventListener('leavepictureinpicture', () => tell(false), true);
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        // A web view leaves this part out, and players then don't know that they are in Safari's engine.
        configuration.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Safari/605.1.15"
        return configuration
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let background = UIColor(red: 8 / 255, green: 8 / 255, blue: 8 / 255, alpha: 1)
        view.backgroundColor = background

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = background
        webView.scrollView.backgroundColor = background
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.refreshControl = refresh
        refresh.tintColor = .white
        refresh.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)

        setUpErrorView()
        setUpNotice()
        setUpBlockerButton()
        layOut()

        urlObservation = webView.observe(\.url) { [weak self] webView, _ in
            guard let self, let url = webView.url, Site.isHome(url) else { return }
            if self.opensAtLaunch { Site.lastPage = url }
            self.onAddress?(url)
        }
        guard opensAtLaunch else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(cameToForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
        // Straight away, so that it is ready by the time there is something to watch.
        blockerStart = Task { await startBlocker() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard opensAtLaunch, !hasCheckedAtLaunch else { return }
        hasCheckedAtLaunch = true
        checkForUpdate()
    }

    // MARK: Blocking

    /// Comes back when uBlock runs, so that the first page is already filtered. Without it, or if it hangs, the site opens anyway.
    func startBlocker() async {
        guard let blocker else { return }
        blocker.onChange = { [weak self] in self?.showBlockerButton() }
        Task {
            do {
                try await blocker.start(in: self, webView: webView)
            } catch {
                blockerProblem = error.localizedDescription
            }
            hasBlockerSettled = true
        }
        for _ in 0..<150 where !hasBlockerSettled { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func setUpBlockerButton() {
        blockerButton.isHidden = true
        blockerButton.alpha = 0.7
        blockerButton.accessibilityLabel = "uBlock Origin Lite"
        blockerButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.blocker?.showPopup(from: self.blockerButton)
        }, for: .touchUpInside)
    }

    private func showBlockerButton() {
        let icon = blocker?.icon
        blockerButton.configuration?.image = icon?.withRenderingMode(.alwaysOriginal)
        blockerButton.isHidden = icon == nil
    }

    // MARK: Loading

    /// Opens a page once uBlock is ready for it. The latest page asked for wins.
    func open(_ url: URL) {
        wantedURL = url
        errorView.isHidden = true
        if webView.url == nil { spinner.startAnimating() }
        Task {
            await blockerStart?.value
            guard wantedURL == url else { return }
            wantedURL = nil
            openPage(url)
            if let problem = blockerProblem {
                blockerProblem = nil
                showNotice("uBlock couldn't start", problem)
            }
        }
    }

    private func openPage(_ url: URL, finding: Bool = false) {
        errorView.isHidden = true
        loadedHome = Site.home
        requestedURL = url
        isOpening = true
        isFinding = finding
        webView.load(URLRequest(url: url))
    }

    private func reload() {
        if webView.url == nil { openPage(requestedURL ?? Site.home) } else { webView.reload() }
    }

    @objc private func cameToForeground() {
        // Picks up a new site address typed into the iPad's Settings app.
        if Site.home != loadedHome {
            if webView.url == nil { loadedHome = Site.home } else { openPage(Site.home) }
        }
        // Launching always checks. Switching back to the app only does so now and then.
        if Updater.isCheckDue { checkForUpdate() }
    }

    private func showError(_ text: String) {
        refresh.endRefreshing()
        spinner.stopAnimating()
        errorLabel.text = text + "\n\nIf the site has moved, Find Working Address asks it where it is now."
        errorView.isHidden = false
    }

    // MARK: Other sites

    private func handleOutsideLink(_ url: URL) {
        showNotice("Blocked \(url.host ?? url.scheme ?? "a link")", "Tap to open it in Safari", opening: url)
    }

    func showNotice(_ title: String, _ subtitle: String, opening url: URL? = nil) {
        noticeURL = url
        notice.configuration?.title = title
        notice.configuration?.subtitle = subtitle
        notice.isHidden = false
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            self?.notice.isHidden = true
        }
    }

    /// The home address forwarded to a different site, so ask before following it.
    private func offerNewHome(_ url: URL) {
        guard let newHome = Site.parse(url.absoluteString), let host = newHome.host else { return }
        showError("The site now points to \(host).")
        // Another message, such as an update offer, is already up. Try Again brings this question back.
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: "The site now points to \(host)",
            message: "Only switch if you trust this address.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Switch", style: .default) { [weak self] _ in
            Site.home = newHome
            self?.openPage(newHome)
        })
        present(alert, animated: true)
    }

    // MARK: Updates

    private func checkForUpdate() {
        guard !isCheckingForUpdate else { return }
        isCheckingForUpdate = true
        Task {
            defer { isCheckingForUpdate = false }
            do {
                guard let update = try await Updater.findUpdate() else { return Updater.waitBeforeNextCheck(hours: 1) }
                // Not over another message, and not in the middle of an episode in full screen.
                while presentedViewController != nil || view.window == nil || webView.fullscreenState != .notInFullscreen {
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
                offer(update)
            } catch {
                // Probably offline. The app checks again the next time it opens.
            }
        }
    }

    private func offer(_ update: Updater.Update) {
        Updater.waitBeforeNextCheck(hours: 1)
        let alert = UIAlertController(title: "PoyoTV \(update.version) is available", message: update.steps, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Later", style: .cancel) { _ in Updater.waitBeforeNextCheck(hours: 24) })
        alert.addAction(UIAlertAction(title: "Install", style: .default) { _ in
            Task {
                if await !UIApplication.shared.open(update.link) { await UIApplication.shared.open(update.page) }
            }
        })
        present(alert, animated: true)
    }

    // MARK: Views

    private func setUpErrorView() {
        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center
        errorLabel.textColor = .white
        errorLabel.font = .preferredFont(forTextStyle: .body)
        let retry = UIButton(configuration: .filled(), primaryAction: UIAction(title: "Try Again") { [weak self] _ in
            self?.openPage(self?.requestedURL ?? Site.home)
        })
        let find = UIButton(configuration: .tinted(), primaryAction: UIAction(title: "Find Working Address") { [weak self] _ in
            self?.openPage(Site.finder, finding: true)
        })
        let home = UIButton(configuration: .plain(), primaryAction: UIAction(title: "Go to Home Page") { [weak self] _ in
            self?.openPage(Site.home)
        })
        [errorLabel, retry, find, home].forEach(errorView.addArrangedSubview)
        errorView.axis = .vertical
        errorView.alignment = .center
        errorView.spacing = 16
        errorView.isHidden = true
        errorView.backgroundColor = view.backgroundColor
        errorView.isLayoutMarginsRelativeArrangement = true
        errorView.directionalLayoutMargins = .init(top: 24, leading: 24, bottom: 24, trailing: 24)
    }

    private func setUpNotice() {
        notice.configuration?.baseBackgroundColor = .darkGray
        notice.configuration?.baseForegroundColor = .white
        notice.configuration?.titleAlignment = .center
        notice.configuration?.cornerStyle = .large
        notice.isHidden = true
        notice.addAction(UIAction { [weak self] _ in
            self?.notice.isHidden = true
            if let url = self?.noticeURL { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
    }

    private func layOut() {
        for subview in [webView, spinner, errorView, blockerButton, notice] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: safe.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            errorView.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            errorView.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            errorView.widthAnchor.constraint(lessThanOrEqualToConstant: 480),
            errorView.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            spinner.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            blockerButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -4),
            blockerButton.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            notice.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            notice.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -24),
            notice.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32)
        ])
    }

    // MARK: Hardware keyboard

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "Reload", action: #selector(keyReload), input: "r", modifierFlags: .command),
            UIKeyCommand(title: "Back", action: #selector(keyBack), input: "[", modifierFlags: .command),
            UIKeyCommand(title: "Forward", action: #selector(keyForward), input: "]", modifierFlags: .command)
        ]
    }

    @objc private func keyReload() { reload() }
    @objc private func keyBack() { webView.goBack() }
    @objc private func keyForward() { webView.goForward() }
}

// MARK: - Picture in picture

extension WebViewController {
    fileprivate func setFloating(_ isOn: Bool) {
        guard isFloating != isOn else { return }
        isFloating = isOn
        onFloating?()
    }

    /// The web view keeps its message handlers alive, and this one doesn't keep the controller alive in turn.
    private final class FloatingReports: NSObject, WKScriptMessageHandler {
        weak var controller: WebViewController?
        init(_ controller: WebViewController) { self.controller = controller }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            controller?.setFloating(message.body as? Bool == true)
        }
    }
}

// MARK: - Page loads

extension WebViewController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.shouldPerformDownload {
            handleOutsideLink(url)
            return .cancel
        }
        // New windows have no target yet. createWebViewWith below decides what happens to them.
        guard let target = navigationAction.targetFrame else { return .allow }

        let scheme = url.scheme?.lowercased() ?? ""
        let isInternal = ["about", "blob", "data"].contains(scheme)
        // uBlock's element picker is a frame of its own in the page.
        guard target.isMainFrame else { return isInternal || ["http", "https", Blockers.scheme].contains(scheme) ? .allow : .cancel }

        if isInternal || Site.opensInApp(url) {
            if isFinding, let found = Site.found(url) {
                isFinding = false
                Site.home = found
                loadedHome = found
            }
            return .allow
        }
        if isOpening {
            isOpening = false
            offerNewHome(url)
        } else {
            handleOutsideLink(url)
        }
        return .cancel
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        // 503 is left alone, as it can be a check that the page gets through by itself.
        if navigationResponse.isForMainFrame, let status = (navigationResponse.response as? HTTPURLResponse)?.statusCode,
           status >= 500, status != 503 {
            showError("The site isn't working right now (error \(status)).")
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        isOpening = false
        isFinding = false
        setFloating(false)
        errorView.isHidden = true
        spinner.stopAnimating()
        blocker?.pageChanged()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refresh.endRefreshing()
        blocker?.pageChanged()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        refresh.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        refresh.endRefreshing()
        let error = error as NSError
        // 102 is WebKit reporting a page load that this app stopped on purpose.
        let wasStopped = (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && error.code == 102)
        if !wasStopped { showError("Couldn't load the page.\n\(error.localizedDescription)") }
    }

    /// iPadOS shuts pages down when memory runs low. Without this the screen would stay blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reload()
    }
}

// MARK: - Pop-ups and page dialogs

extension WebViewController: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url, let scheme = url.scheme, scheme != "about" else { return nil }
        if Site.windowOpensInApp(url) { webView.load(navigationAction.request) } else { handleOutsideLink(url) }
        return nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await ask(message, canCancel: false)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await ask(message, canCancel: true)
    }

    private func ask(_ message: String, canCancel: Bool) async -> Bool {
        guard presentedViewController == nil else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            if canCancel {
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: false) })
            }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in continuation.resume(returning: true) })
            present(alert, animated: true)
        }
    }
}
