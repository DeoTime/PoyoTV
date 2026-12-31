import Foundation

/// Which site the app shows, and which other addresses may open inside it.
enum Site {
    /// Must match the key in Settings.bundle/Root.plist.
    static let homeKey = "home_address"
    private static let lastPageKey = "last_page"
    static let defaultHome = URL(string: "https://www.miruro.tv")!
    /// The site's own address that forwards to a domain that works.
    static let finder = URL(string: "https://miruro.moe")!

    /// The site's own domains. It moves between them.
    private static let ownHosts = ["miruro.tv", "miruro.cx", "miruro.com", "miruro.moe"]
    /// Watchlist services that sign in and then send you back.
    private static let signInHosts = ["anilist.co", "myanimelist.net"]

    static var home: URL {
        get { parse(UserDefaults.standard.string(forKey: homeKey)) ?? defaultHome }
        set { UserDefaults.standard.set(newValue.absoluteString, forKey: homeKey) }
    }

    /// The page to reopen at launch, if it still belongs to the home address.
    static var lastPage: URL? {
        get {
            guard let url = UserDefaults.standard.url(forKey: lastPageKey), isHome(url) else { return nil }
            return url
        }
        set { UserDefaults.standard.set(newValue, forKey: lastPageKey) }
    }

    static func isHome(_ url: URL) -> Bool { home.host.map { matches(url, host: $0) } ?? false }

    static func isOwn(_ url: URL) -> Bool { isHome(url) || ownHosts.contains { matches(url, host: $0) } }

    /// The new home address, once the forwarding address has led to it. miruro.com only lists the domains.
    static func found(_ url: URL) -> URL? {
        guard isOwn(url), !["miruro.moe", "miruro.com"].contains(where: { matches(url, host: $0) }) else { return nil }
        return parse(url.absoluteString)
    }

    /// Whether the page itself may go there. Everything else is an ad or belongs in Safari.
    static func opensInApp(_ url: URL) -> Bool {
        isOwn(url) || signInHosts.contains { matches(url, host: $0) }
    }

    /// Whether a new window may open in the app. A link to a show on AniList belongs in Safari, but signing in there doesn't.
    static func windowOpensInApp(_ url: URL) -> Bool {
        isOwn(url) || (opensInApp(url) && url.path.lowercased().contains("oauth"))
    }

    /// Accepts "miruro.tv", "https://miruro.tv" or a full page address, and keeps only the site part.
    static func parse(_ text: String?) -> URL? {
        guard var text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        guard let host = URL(string: "https://" + text)?.host, host.contains(".") else { return nil }
        return URL(string: "https://" + host)
    }

    private static func matches(_ url: URL, host: String) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let candidate = url.host?.lowercased() else { return false }
        var base = host.lowercased()
        if base.hasPrefix("www.") { base.removeFirst(4) }
        return candidate == base || candidate.hasSuffix("." + base)
    }
}
