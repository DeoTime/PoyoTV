import Foundation

/// What was saved and watched, kept on this iPad only.
@MainActor
final class Library: ObservableObject {
    struct Watched: Codable, Hashable, Identifiable {
        var show: Show
        var episode: Int
        var id: Int { show.id }
    }

    private struct Contents: Codable {
        var saved: [Show] = []
        var watched: [Watched] = []
        /// Where a show is on the site, by its AniList number.
        var paths: [Int: String] = [:]
    }

    @Published private var contents: Contents
    private let file: URL

    /// Newest first, both of them.
    var saved: [Show] { contents.saved }
    var watched: [Watched] { contents.watched }

    init(file: URL = .applicationSupportDirectory.appending(path: "library.json")) {
        self.file = file
        contents = Contents()
        guard let data = try? Data(contentsOf: file) else { return }
        if let old = try? JSONDecoder().decode(Contents.self, from: data) {
            contents = old
        } else {
            // Put aside instead of being written over.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable"))
        }
    }

    func isSaved(_ show: Show) -> Bool { contents.saved.contains { $0.id == show.id } }

    func toggleSaved(_ show: Show) {
        if isSaved(show) { contents.saved.removeAll { $0.id == show.id } } else { contents.saved.insert(show, at: 0) }
        store()
    }

    func show(_ id: Int) -> Show? { contents.watched.first { $0.id == id }?.show ?? contents.saved.first { $0.id == id } }

    func episode(of show: Show) -> Int? { contents.watched.first { $0.id == show.id }?.episode }

    /// Without an episode, the one that was already noted stays.
    func note(_ show: Show, episode: Int?) {
        let entry = Watched(show: show, episode: episode ?? self.episode(of: show) ?? 1)
        guard contents.watched.first != entry else { return }
        contents.watched.removeAll { $0.id == show.id }
        contents.watched.insert(entry, at: 0)
        contents.watched = Array(contents.watched.prefix(60))
        store()
    }

    func removeWatched(_ show: Show) {
        contents.watched.removeAll { $0.id == show.id }
        store()
    }

    func path(_ id: Int) -> String? { contents.paths[id] }

    func setPath(_ path: String, for id: Int) {
        guard contents.paths[id] != path else { return }
        contents.paths[id] = path
        store()
    }

    private func store() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(contents).write(to: file, options: .atomic)
    }
}
