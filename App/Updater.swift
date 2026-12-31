import Foundation

/// Looks for a newer version. An app can't replace itself, so iPadOS does the installing.
enum Updater {
    struct Update: Equatable {
        let version: String
        /// Starts the install, or is the page to get it from when nothing can be started.
        let link: URL
        let page: URL
        /// What the person has to do, in words.
        let steps: String
    }

    /// What the signer hands out (see signer/sign.py).
    struct SignedRelease: Decodable {
        let version: String
        let manifest: URL
        let page: URL
    }

    struct Release: Decodable {
        let tag_name: String
        let html_url: URL
    }

    private static let latestRelease = URL(string: "https://api.github.com/repos/DeoTime/PoyoTV/releases/latest")!
    private static let nextCheckKey = "next_update_check"

    /// The signer writes this into the copy it signs. Only that copy can be updated by iPadOS, with one signed the same way.
    private static let signedFeed = (Bundle.main.object(forInfoDictionaryKey: "SignedFeed") as? String).flatMap { URL(string: $0) }
    private static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    static var isCheckDue: Bool {
        guard let date = UserDefaults.standard.object(forKey: nextCheckKey) as? Date else { return true }
        return date <= Date()
    }

    static func waitBeforeNextCheck(hours: Double) {
        UserDefaults.standard.set(Date(timeIntervalSinceNow: hours * 3600), forKey: nextCheckKey)
    }

    /// The newest release, or nil if this version is already up to date.
    static func findUpdate() async throws -> Update? {
        if let signedFeed { return update(from: try await fetch(signedFeed) as SignedRelease, current: current) }
        return update(from: try await fetch(latestRelease) as Release, current: current)
    }

    static func update(from release: SignedRelease, current: String) -> Update? {
        guard isNewer(release.version, than: current) else { return nil }
        return Update(
            version: release.version, link: systemLink(manifest: release.manifest) ?? release.page, page: release.page,
            steps: "Tap Install when iPadOS asks. PoyoTV closes and the new version takes its place. You stay signed in."
        )
    }

    static func update(from release: Release, current: String) -> Update? {
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard isNewer(version, than: current) else { return nil }
        return Update(version: version, link: release.html_url, page: release.html_url, steps: "Download it from the release page.")
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    /// Has iPadOS ask whether to install the app that a manifest describes.
    static func systemLink(manifest: URL) -> URL? {
        guard manifest.scheme == "https",
              let address = manifest.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "itms-services://?action=download-manifest&url=\(address)")
    }

    private static func fetch<Answer: Decodable>(_ url: URL) async throws -> Answer {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Answer.self, from: data)
    }
}
