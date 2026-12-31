import XCTest
@testable import PoyoTV

/// Answers in AniList's own shape, built from one it gave for show 159042.
@MainActor
enum Samples {
    private final class Here {}
    static var asked: [String] = []

    static func media() throws -> [String: Any] {
        let file = try XCTUnwrap(Bundle(for: Here.self).url(forResource: "show", withExtension: "json"))
        let answer = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]]
        return try XCTUnwrap(answer?["data"]?["Media"] as? [String: Any])
    }

    static func shows() throws -> [[String: Any]] {
        let media = try media()
        let nodes = try XCTUnwrap((media["recommendations"] as? [String: Any])?["nodes"] as? [[String: Any]])
        return [media] + nodes.compactMap { $0["mediaRecommendation"] as? [String: Any] }
    }

    static func show() throws -> Show {
        try JSONDecoder().decode(Show.self, from: JSONSerialization.data(withJSONObject: media()))
    }

    /// Lets AniList's answers come from here. Nothing is sent.
    static func answer() throws {
        asked = []
        AniList.forgetAnswers()
        let media = try media(), shows = try shows(), now = Int(Date().timeIntervalSince1970)
        AniList.send = { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            let name: String, data: [String: Any]
            if body.contains("trending:") {
                name = "home"
                data = ["trending": ["media": shows], "season": ["media": shows], "next": ["media": shows], "top": ["media": shows]]
            } else if body.contains("airingSchedules") {
                name = "schedule"
                var adult = shows[1]
                adult["isAdult"] = true
                let episodes: [[String: Any]] = shows.enumerated().map {
                    ["id": $0.offset, "airingAt": now + $0.offset * 1800 - 3600, "episode": $0.offset + 1, "media": $0.element]
                } + [["id": 99, "airingAt": now, "episode": 1, "media": adult]]
                data = ["Page": ["pageInfo": ["hasNextPage": false], "airingSchedules": episodes]]
            } else if body.contains("MediaListCollection") {
                name = "lists"
                data = ["MediaListCollection": ["lists": [
                    ["name": "Watching", "status": "CURRENT", "entries": shows.map { ["progress": 4, "media": $0] }]
                ]]]
            } else if body.contains("search:") {
                name = "search"
                data = ["Page": ["media": shows]]
            } else {
                name = "show"
                data = ["Media": media]
            }
            asked.append(name)
            let answer = try JSONSerialization.data(withJSONObject: ["data": data])
            return (answer, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    static func library() -> Library {
        Library(file: URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json"))
    }
}
