import SwiftUI

/// A part of an episode that people often skip, as places in the video.
struct SkipPart: Decodable, Equatable {
    enum Kind: String, Decodable { case opening = "op", ending = "ed", recap }
    let kind: Kind
    let start, end: Double

    var title: String {
        switch kind {
        case .opening: "Skip Opening"
        case .ending: "Skip Ending"
        case .recap: "Skip Recap"
        }
    }

    /// Right before its end there is nothing left to skip.
    func covers(_ time: Double) -> Bool { start <= time && time < end - 2 }

    /// What the file itself says counts first. The rest only fills in what it doesn't say.
    static func merge(_ file: [SkipPart], _ others: [SkipPart]) -> [SkipPart] {
        file + others.filter { new in !file.contains { $0.kind == new.kind || ($0.start < new.end && new.start < $0.end) } }
    }
}

/// Times that viewers have sent to aniskip.com, for files that don't mark their parts.
@MainActor
enum SkipTimes {
    private struct Answer: Decodable {
        struct Found: Decodable {
            struct Interval: Decodable { let startTime, endTime: Double }
            let interval: Interval
            let skipType: String
            let episodeLength: Double
        }
        let results: [Found]
    }

    /// The tests put their own answers here.
    static var send: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    static func find(show: Int, episode: Int, length: Double) async throws -> [SkipPart] {
        guard let number = try await AniList.malID(of: show) else { return [] }
        var address = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(number)/\(episode)")!
        address.queryItems = ["op", "ed", "recap"].map { URLQueryItem(name: "types[]", value: $0) }
            + [URLQueryItem(name: "episodeLength", value: String(format: "%.3f", length))]
        var request = URLRequest(url: address.url!)
        request.timeoutInterval = 20
        let (data, response) = try await send(request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try read(data, length: length)
        case 404: return []
        default: throw URLError(.badServerResponse)
        }
    }

    nonisolated static func read(_ data: Data, length: Double) throws -> [SkipPart] {
        try JSONDecoder().decode(Answer.self, from: data).results.compactMap { found in
            let start = max(0, found.interval.startTime), end = min(length, found.interval.endTime)
            // In another cut of the episode the same part is somewhere else.
            guard let kind = SkipPart.Kind(rawValue: found.skipType), abs(found.episodeLength - length) <= 4,
                  (10...210).contains(end - start) else { return nil }
            return SkipPart(kind: kind, start: start, end: end)
        }
    }
}

struct SkipButton: View {
    let part: SkipPart
    let skip: () -> Void

    var body: some View {
        Button(action: skip) {
            Label(part.title, systemImage: "forward.end.fill")
                .font(.headline)
                .padding(.horizontal, 20)
                .frame(minHeight: 50)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.55)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
