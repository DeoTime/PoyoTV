import SwiftUI
import WebKit

/// The site's own player. It finds the show on the site, and notes what is watched there.
@MainActor
final class Player: ObservableObject {
    @Published private(set) var isOpen = false
    /// The show that is being looked for on the site.
    @Published private(set) var finding: Show?
    /// The show that was asked for last, and what is on, once the page has said so.
    @Published private(set) var asked: Show?
    @Published private(set) var current: Library.Watched?

    let controller: WebViewController
    private let library: Library
    /// The tests answer with pages of their own.
    var openPage: (URL) -> Void
    private var known: [Int: Show] = [:]
    private var search: Task<Void, Never>?
    private var noting: Task<Void, Never>?

    init(controller: WebViewController, library: Library) {
        self.controller = controller
        self.library = library
        openPage = { [weak controller] in controller?.open($0) }
        controller.onAddress = { [weak self] in self?.pageChanged($0) }
        controller.onFloating = { [weak self] in self?.silenceIfClosed() }
    }

    // MARK: Opening and closing

    func watch(_ show: Show, episode: Int) {
        known[show.id] = show
        asked = show
        begin()
        // Still there from before, so it goes on where it was.
        if let current, current.show.id == show.id, current.episode == episode { return library.note(show, episode: episode) }
        current = nil
        if let path = library.path(show.id) { return openPage(Miruro.watchPage(path, episode: episode)) }
        finding = show
        search = Task {
            let path = await find(show)
            guard !Task.isCancelled else { return }
            guard let path else { return chooseOnSite() }
            library.setPath(path, for: show.id)
            openPage(Miruro.watchPage(path, episode: episode))
            // Keeps the pages it went through out of sight.
            _ = await answer(within: 10) { self.controller.webView.url?.path == path ? true : nil }
            if !Task.isCancelled { finding = nil }
        }
    }

    /// The site itself, where it was left.
    func openSite() {
        begin()
        asked = nil
        if controller.webView.url == nil { openPage(Site.lastPage ?? Site.home) }
    }

    /// The site's search for the show, to pick it by hand. The page that is picked says which show it is, so that is remembered.
    func chooseOnSite() {
        guard let show = finding ?? current?.show ?? asked else { return }
        begin()
        openPage(Miruro.searchPage(show.name))
        controller.showNotice("Choose the show", "PoyoTV remembers it from then on")
    }

    func close() {
        search?.cancel()
        finding = nil
        isOpen = false
        silenceIfClosed()
    }

    private func begin() {
        search?.cancel()
        finding = nil
        isOpen = true
        controller.webView.setAllMediaPlaybackSuspended(false)
    }

    private func silenceIfClosed() {
        if !isOpen, !controller.isFloating { controller.webView.setAllMediaPlaybackSuspended(true) }
    }

    // MARK: Finding a show on the site

    /// Names can mislead, so a result only counts once its page links to the same show on AniList.
    func find(_ show: Show) async -> String? {
        var checked: Set<String> = []
        for title in show.searchTitles where !Task.isCancelled {
            openPage(Miruro.searchPage(title))
            let found: [Miruro.Result]? = await answer(within: 12) {
                guard let text = await self.read(Miruro.readResults, ["text": title]) else { return nil }
                return try? JSONDecoder().decode([Miruro.Result].self, from: Data(text.utf8))
            }
            if Task.isCancelled { return nil }
            for result in Miruro.ranked(found ?? [], for: show).prefix(5) where checked.insert(result.path).inserted {
                openPage(Miruro.infoPage(result.path))
                let id = await answer(within: 8) { await self.showID(on: Miruro.infoPath(result.path)) }
                if id == show.id { return result.path }
                if Task.isCancelled { return nil }
            }
        }
        return nil
    }

    private func pageChanged(_ url: URL) {
        noting?.cancel()
        guard let page = Miruro.WatchPage(url) else { return current = nil }
        noting = Task {
            guard let id = await settledShowID(on: page.path), !Task.isCancelled else { return }
            var show = known[id] ?? library.show(id)
            if show == nil { show = try? await AniList.show(id).show }
            guard let show, !Task.isCancelled else { return }
            known[id] = show
            library.setPath(page.path, for: id)
            library.note(show, episode: page.episode)
            current = library.watched.first
        }
    }

    /// Right after moving to another show, the page can still have the link of the one before.
    /// Such a link only counts once the page has kept it for 60 answers. With a clock instead, a slow page would run out of time.
    private func settledShowID(on path: String) async -> Int? {
        let end = Date(timeIntervalSinceNow: 15)
        var doubts = 0
        while !Task.isCancelled {
            if let id = await showID(on: path) {
                doubts += 1
                if [nil, path].contains(library.path(id)) || doubts >= 60 { return id }
            } else if Date() >= end { return nil }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }

    private func showID(on path: String) async -> Int? { await read(Miruro.readShow, ["path": path]).flatMap(Int.init) }

    private func read(_ script: String, _ arguments: [String: Any]) async -> String? {
        let text = try? await controller.webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .defaultClient) as? String
        return text?.isEmpty == false ? text : nil
    }

    /// Asks again until there is an answer.
    private func answer<Answer>(within seconds: Double, _ ask: () async -> Answer?) async -> Answer? {
        let end = Date(timeIntervalSinceNow: seconds)
        while !Task.isCancelled, Date() < end {
            if let answer = await ask() { return answer }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }
}

struct PlayerScreen: View {
    @EnvironmentObject private var player: Player

    private var title: String {
        guard let current = player.current else { return player.asked?.name ?? "miruro" }
        return "\(current.show.name) · Episode \(current.episode)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button("Close", systemImage: "chevron.down") { player.close() }
                    .keyboardShortcut("w")
                Text(title).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                let hasShow = player.current != nil || player.asked != nil
                Button("Find Again") { player.chooseOnSite() }
                    .opacity(hasShow ? 1 : 0)
                    .disabled(!hasShow)
            }
            .padding(.horizontal)
            .frame(height: 44)
            WebScreen(controller: player.controller)
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                .overlay { if let show = player.finding { FindingView(show: show) } }
        }
        .background(Color.screen)
    }
}

private struct FindingView: View {
    @EnvironmentObject private var player: Player
    let show: Show

    var body: some View {
        VStack(spacing: 20) {
            Poster(show: show).frame(width: 180)
            ProgressView()
            Text("Finding \(show.name) on miruro…").font(.headline).multilineTextAlignment(.center)
            Text("Only the first time for each show.").foregroundStyle(.secondary)
            Button("Choose It Myself") { player.chooseOnSite() }.buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.screen)
    }
}

private struct WebScreen: UIViewControllerRepresentable {
    let controller: WebViewController
    func makeUIViewController(context: Context) -> WebViewController { controller }
    func updateUIViewController(_ controller: WebViewController, context: Context) {}
}
