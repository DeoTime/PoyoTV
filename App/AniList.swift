import Foundation

struct Show: Codable, Hashable, Identifiable {
    struct Title: Codable, Hashable {
        var romaji: String?
        var english: String?
        var native: String?
    }
    struct Cover: Codable, Hashable {
        var extraLarge: String?
        var color: String?
    }
    struct Premiere: Codable, Hashable {
        let year, month, day: Int?

        var label: String? {
            guard let year else { return nil }
            guard let month, (1...12).contains(month) else { return String(year) }
            let calendar = Calendar(identifier: .gregorian)
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day ?? 1)) else {
                return String(year)
            }
            return day == nil ? date.formatted(.dateTime.month(.wide).year()) : date.formatted(date: .abbreviated, time: .omitted)
        }
    }
    struct Studios: Codable, Hashable {
        struct Studio: Codable, Hashable { let name: String }
        let nodes: [Studio]?
    }
    struct Airing: Codable, Hashable {
        var episode: Int
        var airingAt: Int
        var date: Date { Date(timeIntervalSince1970: TimeInterval(airingAt)) }
    }

    var id: Int
    var type: String?
    var title: Title
    var coverImage: Cover?
    var bannerImage: String?
    var description: String?
    var format: String?
    var status: String?
    var episodes: Int?
    var duration: Int?
    var season: String?
    var seasonYear: Int?
    var averageScore: Int?
    var genres: [String]?
    var synonyms: [String]?
    var isAdult: Bool?
    var nextAiringEpisode: Airing?
    var startDate: Premiere?
    var studios: Studios?
    var premiere: String? { startDate?.label ?? seasonYear.map(String.init) }
    var statusName: String? {
        switch status {
        case "FINISHED": "Finished"
        case "RELEASING": "Airing"
        case "NOT_YET_RELEASED": "Upcoming"
        case "HIATUS": "On hiatus"
        case "CANCELLED": "Cancelled"
        default: nil
        }
    }
    var canPlay: Bool {
        status != "NOT_YET_RELEASED" && (airedEpisodes > 0 || (episodes == nil && nextAiringEpisode == nil && status != "CANCELLED"))
    }

    var name: String { title.english ?? title.romaji ?? title.native ?? "Untitled" }
    /// What to look for it as, the likeliest first.
    var searchTitles: [String] {
        [title.english, title.romaji].compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    /// How many episodes are out.
    var airedEpisodes: Int {
        if status == "NOT_YET_RELEASED" { return 0 }
        if let next = nextAiringEpisode { return max(next.episode - 1, 0) }
        return episodes ?? (format == "MOVIE" ? 1 : 0)
    }
    var formatName: String? {
        switch format {
        case "TV", "OVA", "ONA": format
        case "TV_SHORT": "TV Short"
        case "MOVIE": "Movie"
        case "SPECIAL": "Special"
        case "MUSIC": "Music"
        default: nil
        }
    }
    /// The description without the few HTML tags that AniList leaves in it.
    var plainDescription: String? {
        guard let description else { return nil }
        var text = description.replacingOccurrences(of: "\n", with: " ")
        text = text.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (code, sign) in [("&quot;", "\""), ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&mdash;", "—"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: code, with: sign)
        }
        text = text.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

struct ShowDetails: Decodable {
    struct Related: Identifiable {
        let kind: String
        let show: Show
        var id: Int { show.id }
    }

    let show: Show
    let related: [Related]
    let recommended: [Show]

    private enum Keys: CodingKey { case relations, recommendations }
    private struct Relations: Decodable {
        struct Edge: Decodable {
            let relationType: String?
            let node: Show?
        }
        let edges: [Edge]?
    }
    private struct Recommendations: Decodable {
        struct Node: Decodable { let mediaRecommendation: Show? }
        let nodes: [Node]?
    }

    init(from decoder: Decoder) throws {
        show = try Show(from: decoder)
        let values = try decoder.container(keyedBy: Keys.self)
        let edges = try values.decodeIfPresent(Relations.self, forKey: .relations)?.edges ?? []
        // Manga and novels are related too, but there is nothing to watch.
        related = edges.compactMap { edge in
            guard let node = edge.node, node.type == "ANIME", node.isAdult != true else { return nil }
            return Related(kind: (edge.relationType ?? "OTHER").replacingOccurrences(of: "_", with: " ").capitalized, show: node)
        }
        let nodes = try values.decodeIfPresent(Recommendations.self, forKey: .recommendations)?.nodes ?? []
        recommended = nodes.compactMap(\.mediaRecommendation).filter { $0.type == "ANIME" && $0.isAdult != true }
    }
}

struct AiringEpisode: Decodable, Identifiable {
    let id: Int
    let airingAt: Int
    let episode: Int
    let media: Show
    var date: Date { Date(timeIntervalSince1970: TimeInterval(airingAt)) }
}

struct HomeShelves: Decodable {
    struct Shelf: Decodable { let media: [Show] }
    let trending, season, next, top: Shelf
}

struct ListEntry: Decodable, Identifiable {
    let progress: Int?
    let media: Show
    var id: Int { media.id }
}

struct UserList: Decodable, Identifiable {
    let name: String
    let status: String?
    let entries: [ListEntry]
    var id: String { name }
}

/// AniList's public API. It needs no key and no account.
@MainActor
enum AniList {
    enum Failure: LocalizedError {
        case busy, said(String)
        var errorDescription: String? {
            switch self {
            case .busy: "AniList is getting too many requests. Try again in a minute."
            case .said(let message): message
            }
        }
    }

    /// The tests put their own answers here.
    static var send: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    private static var kept: [Data: (until: Date, answer: Data)] = [:]

    static func forgetAnswers() { kept = [:] }

    // MARK: What the screens ask

    nonisolated static let card = """
    fragment card on Media { id type title { romaji english native } coverImage { extraLarge color } bannerImage description(asHtml: false) \
    format status episodes duration season seasonYear averageScore genres synonyms isAdult nextAiringEpisode { episode airingAt } }
    """
    nonisolated static let homeQuery = """
    query ($season: MediaSeason, $year: Int, $nextSeason: MediaSeason, $nextYear: Int) {
      trending: Page(perPage: 24) { media(type: ANIME, isAdult: false, sort: TRENDING_DESC) { ...card } }
      season: Page(perPage: 24) { media(type: ANIME, isAdult: false, season: $season, seasonYear: $year, sort: POPULARITY_DESC) { ...card } }
      next: Page(perPage: 24) { media(type: ANIME, isAdult: false, season: $nextSeason, seasonYear: $nextYear, sort: POPULARITY_DESC) { ...card } }
      top: Page(perPage: 24) { media(type: ANIME, isAdult: false, sort: SCORE_DESC) { ...card } }
    }
    """
    nonisolated static let searchQuery = """
    query ($text: String) { Page(perPage: 40) { media(type: ANIME, isAdult: false, search: $text, sort: SEARCH_MATCH) { ...card } } }
    """
    nonisolated static let showQuery = """
    query ($id: Int) { Media(id: $id, type: ANIME) { ...card startDate { year month day } studios(isMain: true) { nodes { name } }
      relations { edges { relationType(version: 2) node { ...card } } }
      recommendations(perPage: 16, sort: RATING_DESC) { nodes { mediaRecommendation { ...card } } } } }
    """
    /// Other sites count shows by their number on MyAnimeList.
    nonisolated static let numberQuery = "query ($id: Int) { Media(id: $id, type: ANIME) { idMal ...card } }"
    nonisolated static let scheduleQuery = """
    query ($from: Int, $to: Int, $page: Int) { Page(page: $page, perPage: 50) { pageInfo { hasNextPage }
      airingSchedules(airingAt_greater: $from, airingAt_lesser: $to, sort: TIME) { id airingAt episode media { ...card } } } }
    """
    nonisolated static let listQuery = """
    query ($user: String) { MediaListCollection(userName: $user, type: ANIME) { lists { name status entries { progress media { ...card } } } } }
    """

    static func home(on date: Date = Date()) async throws -> HomeShelves {
        let now = Season(date), next = now.next
        return try await ask(homeQuery, ["season": now.name, "year": now.year, "nextSeason": next.name, "nextYear": next.year])
    }

    static func search(_ text: String) async throws -> [Show] {
        struct Answer: Decodable { let Page: HomeShelves.Shelf }
        return try await (ask(searchQuery, ["text": text]) as Answer).Page.media
    }

    static func show(_ id: Int) async throws -> ShowDetails {
        struct Answer: Decodable { let Media: ShowDetails }
        return try await (ask(showQuery, ["id": id]) as Answer).Media
    }

    static func malID(of show: Int) async throws -> Int? {
        struct Answer: Decodable {
            struct Media: Decodable { let idMal: Int? }
            let Media: Media
        }
        return try await (ask(numberQuery, ["id": show]) as Answer).Media.idMal
    }

    static func schedule(on day: Date, calendar: Calendar = .current) async throws -> [AiringEpisode] {
        struct Answer: Decodable {
            struct Info: Decodable { let hasNextPage: Bool? }
            struct Page: Decodable {
                let pageInfo: Info
                let airingSchedules: [AiringEpisode]
            }
            let Page: Page
        }
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        var found: [AiringEpisode] = []
        for page in 1...4 {
            let from = Int(start.timeIntervalSince1970) - 1, to = Int(end.timeIntervalSince1970)
            let answer: Answer = try await ask(scheduleQuery, ["from": from, "to": to, "page": page])
            found += answer.Page.airingSchedules.filter { $0.media.isAdult != true }
            if answer.Page.pageInfo.hasNextPage != true { break }
        }
        return found
    }

    /// Someone's own lists, as long as their profile is public.
    static func lists(of user: String) async throws -> [UserList] {
        struct Answer: Decodable {
            struct Collection: Decodable { let lists: [UserList]? }
            let MediaListCollection: Collection?
        }
        return try await (ask(listQuery, ["user": user]) as Answer).MediaListCollection?.lists ?? []
    }

    // MARK: Asking

    private struct Reply<Answer: Decodable>: Decodable { let data: Answer? }
    private struct Problems: Decodable {
        struct Problem: Decodable { let message: String }
        let errors: [Problem]?
    }

    private static func ask<Answer: Decodable>(_ query: String, _ variables: [String: Any]) async throws -> Answer {
        let body = try JSONSerialization.data(withJSONObject: ["query": query + "\n" + card, "variables": variables], options: .sortedKeys)
        if let old = kept[body], old.until > Date() { return try read(old.answer) }
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await send(request)
        if (response as? HTTPURLResponse)?.statusCode == 429 { throw Failure.busy }
        let answer: Answer = try read(data)
        kept[body] = (Date(timeIntervalSinceNow: 600), data)
        return answer
    }

    private static func read<Answer: Decodable>(_ data: Data) throws -> Answer {
        // The reason comes first, since an answer with one may have nothing else in it.
        if let problem = (try? JSONDecoder().decode(Problems.self, from: data))?.errors?.first { throw Failure.said("AniList: \(problem.message)") }
        guard let answer = try JSONDecoder().decode(Reply<Answer>.self, from: data).data else { throw URLError(.cannotParseResponse) }
        return answer
    }
}

/// A quarter of the year, as anime seasons are named.
struct Season: Equatable {
    var name: String
    var year: Int
    private static let names = ["WINTER", "SPRING", "SUMMER", "FALL"]

    init(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) {
        name = Self.names[(calendar.component(.month, from: date) - 1) / 3]
        year = calendar.component(.year, from: date)
    }

    var next: Season {
        var season = self
        let index = Self.names.firstIndex(of: name) ?? 0
        season.name = Self.names[(index + 1) % 4]
        if index == 3 { season.year += 1 }
        return season
    }
    var title: String { "\(name.capitalized) \(year)" }
}
