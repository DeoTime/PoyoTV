import Foundation

/// The site's addresses, and which of its search results is the show that was asked for.
enum Miruro {
    struct Result: Codable, Equatable {
        /// Such as /watch/abc/name-of-the-show
        let path: String
        let title: String
    }

    struct WatchPage: Equatable {
        /// Such as /watch/abc/name-of-the-show
        let path: String
        let episode: Int?

        init?(_ url: URL) {
            let parts = url.path.split(separator: "/")
            guard Site.isHome(url), parts.count >= 2, parts[0] == "watch" else { return nil }
            path = url.path
            episode = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "ep" }?.value.flatMap(Int.init)
        }
    }

    static func searchPage(_ text: String) -> URL { page("/search", ["query": text]) }
    static func watchPage(_ path: String, episode: Int) -> URL { page(path, ["ep": String(episode)]) }
    /// Says which show it is, like the watch page, but plays nothing.
    static func infoPage(_ path: String) -> URL { page(infoPath(path), [:]) }
    static func infoPath(_ path: String) -> String {
        path.hasPrefix("/watch/") ? "/info/" + path.dropFirst("/watch/".count) : path
    }

    private static func page(_ path: String, _ query: [String: String]) -> URL {
        var parts = URLComponents(url: Site.home, resolvingAgainstBaseURL: false)!
        parts.path = path
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // The site would read a plus sign as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    /// The same results with the likeliest first: the exact name, then names that begin alike, then the site's own order.
    static func ranked(_ results: [Result], for show: Show) -> [Result] {
        let names = ([show.title.english, show.title.romaji, show.title.native].compactMap { $0 } + (show.synonyms ?? []))
            .map(plain).filter { !$0.isEmpty }
        func rank(_ result: Result) -> Int {
            let title = plain(result.title)
            if names.contains(title) { return 0 }
            return !title.isEmpty && names.contains { $0.hasPrefix(title) || title.hasPrefix($0) } ? 1 : 2
        }
        return results.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private static func plain(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    // MARK: Reading a page

    /// The results on a search page, as JSON. Empty until they are there.
    static let readResults = """
    const here = new URL(location.href);
    if (here.pathname !== '/search' || here.searchParams.get('query') !== text) return '';
    const found = new Map();
    for (const link of document.querySelectorAll('main a[href*="/watch/"]')) {
      const path = new URL(link.href).pathname;
      found.set(path, found.get(path) || link.innerText.trim());
    }
    const results = [...found].map(([path, title]) => ({ path, title }));
    return results.some(result => result.title) ? JSON.stringify(results) : '';
    """

    /// The AniList number of the show on a page, from its link to AniList. Empty until it is there.
    static let readShow = """
    if (decodeURI(location.pathname) !== path) return '';
    const link = document.querySelector('a[href*="anilist.co/anime/"]');
    return link ? (link.href.match(/anime\\/(\\d+)/) || ['', ''])[1] : '';
    """
}
