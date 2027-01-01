import Foundation
import Security

/// The server and its revocable device key belong to the user. Neither ships with the app.
struct StreamAPI {
    struct Failure: LocalizedError {
        var text: String
        var expired = false
        /// The server no longer has what was asked for.
        var isGone = false
        var errorDescription: String? { text }
    }

    struct Connection: Codable, Equatable {
        let origin: URL
        let token: String
    }

    struct File: Decodable, Identifiable, Hashable {
        let id: Int
        let name: String
        let size: Int64
        let selected: Bool
        let progress: Double
        var label: String?
        var show: Int?
        var episode: Int?
        var displayName: String { label ?? leaf }
        var leaf: String { (name as NSString).lastPathComponent }
        var formattedSize: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .binary) }
    }

    struct Episode: Decodable {
        let id: Int
        let file: File
    }

    func episode(show: Int, number: Int) async throws -> Episode {
        try await call("episodes", method: "POST", body: ["show": show, "episode": number])
    }

    struct Job: Decodable, Identifiable, Hashable {
        let id: Int
        let title, state: String
        var showTitle: String?
        var displayName: String { showTitle ?? "Saved video" }
        let progress: Double
        let speed: Int64
        let seeds: Int
        let files: [File]
        var paused: Bool { state.hasPrefix("stopped") || state.hasPrefix("paused") }
        var activity: String {
            if state == "error" || state == "missingFiles" { return "Check files on the server" }
            if paused { return "Paused" }
            if progress >= 1 { return "Complete" }
            if state.hasPrefix("checking") { return "Checking files" }
            if state.hasPrefix("queued") { return "Queued" }
            if speed == 0 { return "Waiting for peers" }
            return ByteCountFormatter.string(fromByteCount: speed, countStyle: .binary) + "/s"
        }
    }

    struct Shelf: Decodable {
        let jobs: [Job]
        let free: Int64
    }
    struct Track: Decodable, Identifiable, Hashable {
        let id: Int
        let label: String
    }
    struct Playback: Decodable {
        let id, status, message: String
        let playlist: String?
        let original: String?
        let audio, subtitles: [Track]
        let audioID, subtitleID: Int?
        /// Where in the video the stream begins, and how long the video is. A server from before these leaves them out.
        var start: Double?
        var duration: Double?
        /// The parts that the file itself marks as opening, ending or recap.
        var skips: [SkipPart]?
    }
    struct Pairing: Decodable { let token: String }
    struct Reply: Decodable { let ok: Bool }
    private struct Problem: Decodable { let error: String }

    /// A pairing link carries a single-use code in its fragment. Never send it as part of a request URL.
    static func pairing(_ text: String, code: String) throws -> (URL, String) {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil,
              ["", "/"].contains(parts.path), parts.port.map({ (1...65535).contains($0) }) ?? true else {
            throw Failure(text: "Enter the HTTPS address of your streaming server, including its port.")
        }
        let fragment = parts.fragment ?? ""
        let value = fragment.hasPrefix("pair=") ? String(fragment.dropFirst(5)) : code
        let key = value.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard key.range(of: "^[A-Z0-9]{12}$", options: .regularExpression) != nil else {
            throw Failure(text: "Enter a fresh 12-character code or paste a pairing link.")
        }
        parts.fragment = nil
        parts.path = ""
        guard let origin = parts.url else { throw Failure(text: "Check the address and try again.") }
        return (origin, key)
    }

    static func media(_ path: String, at origin: URL) throws -> URL {
        guard path.range(of: #"^/media/[A-Za-z0-9_-]{20,100}/(master\.m3u8|original)$"#,
                         options: .regularExpression) != nil else {
            throw Failure(text: "The server returned an invalid stream address.")
        }
        return origin.appending(path: String(path.dropFirst()))
    }

    let connection: Connection
    private final class SameServer: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 35
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config, delegate: SameServer(), delegateQueue: nil)
    }()

    func call<Answer: Decodable>(_ path: String, method: String = "GET",
                                 query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Answer {
        let base = connection.origin.appending(path: "v1/" + path)
        let url = query.isEmpty ? base : base.appending(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        var request = URLRequest(url: url)
        if path == "episodes" { request.timeoutInterval = 95 }
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !connection.token.isEmpty { request.setValue("Bearer " + connection.token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure(text: "No reply from the streaming server.") }
        guard (200...299).contains(http.statusCode) else {
            let reason = try? JSONDecoder().decode(Problem.self, from: data)
            throw Failure(text: reason?.error ?? "Streaming server returned HTTP \(http.statusCode).",
                          expired: http.statusCode == 401 && !connection.token.isEmpty, isGone: [401, 404, 410].contains(http.statusCode))
        }
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    static func pair(_ text: String, code: String) async throws -> Connection {
        let (origin, key) = try pairing(text, code: code)
        let api = Self(connection: Connection(origin: origin, token: ""))
        let result: Pairing = try await api.call("pair", method: "POST", body: ["code": key, "device": "PoyoTV iPad", "native": true])
        guard result.token.count >= 32 else { throw Failure(text: "Pairing failed. Try a new code.") }
        return Connection(origin: origin, token: result.token)
    }

    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.poyotv.app.stream",
         kSecAttrAccount as String: "pairedDevice"]
    }
    static func saved() -> Connection? {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Connection.self, from: data)
    }
    @discardableResult
    static func save(_ connection: Connection?) -> Bool {
        SecItemDelete(item as CFDictionary)
        guard let connection else { return true }
        var record = item
        record[kSecValueData as String] = try? JSONEncoder().encode(connection)
        record[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(record as CFDictionary, nil) == errSecSuccess
    }
}
