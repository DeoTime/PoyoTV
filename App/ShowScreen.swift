import SwiftUI

struct ShowScreen: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    let show: Show
    @State private var details: ShowDetails?
    @State private var problem: String?
    @State private var releaseSearch = false
    @State private var releaseEpisode: Int?

    /// What the list already knew is shown at once. The rest follows.
    private var latest: Show { details?.show ?? show }
    private var facts: String {
        [latest.formatName, latest.seasonYear.map(String.init), latest.episodes.map { $0 == 1 ? "1 episode" : "\($0) episodes" },
         latest.duration.map { "\($0) min" }, latest.averageScore.map { "\($0)% on AniList" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                header
                episodes
                if let details {
                    if !details.related.isEmpty {
                        Shelf(title: "Related") {
                            ForEach(details.related) { ShowCard(show: $0.show, note: $0.kind).frame(width: 150) }
                        }
                    }
                    ShowShelf(title: "You May Also Like", shows: details.recommended)
                } else if let problem {
                    Text("Couldn't load the rest. \(problem)").foregroundStyle(.secondary).padding(.horizontal, 24)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 32)
        }
        .navigationTitle(latest.name)
        .sheet(isPresented: $releaseSearch) {
            NavigationStack {
                Streams(show: latest, episode: releaseEpisode)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { releaseSearch = false } }
                    }
            }
            .presentationDetents([.large])
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard details == nil else { return }
            do { details = try await AniList.show(show.id) } catch { problem = error.localizedDescription }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Banner(show: latest, height: 240)
            HStack(alignment: .top, spacing: 24) {
                Poster(show: latest).frame(width: 190)
                VStack(alignment: .leading, spacing: 12) {
                    Text(latest.name).font(.largeTitle.bold())
                    if let romaji = latest.title.romaji, romaji != latest.name { Text(romaji).foregroundStyle(.secondary) }
                    Text(facts).font(.subheadline).foregroundStyle(.secondary)
                    if let genres = latest.genres, !genres.isEmpty { Text(genres.joined(separator: " · ")).font(.subheadline) }
                    buttons
                    if latest.status != "NOT_YET_RELEASED" {
                        Button {
                            releaseEpisode = nil
                            releaseSearch = true
                        } label: {
                            Label("Find releases", systemImage: "play.rectangle.on.rectangle")
                        }
                    }
                    if let next = latest.nextAiringEpisode {
                        Label("Episode \(next.episode) airs \(next.date.formatted(.relative(presentation: .named)))", systemImage: "clock")
                            .font(.subheadline)
                    }
                    if let text = latest.plainDescription { Text(text).padding(.top, 4) }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, -80)
        }
    }

    private var buttons: some View {
        // Side by side if there is room for the words.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { actions }
            VStack(alignment: .leading, spacing: 12) { actions }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var actions: some View {
        Group {
            if latest.status == "NOT_YET_RELEASED" {
                Text("Not out yet").font(.headline).foregroundStyle(.secondary)
            } else {
                let episode = library.episode(of: show)
                Button { player.watch(latest, episode: episode ?? 1) } label: {
                    Label(episode.map { "Continue Episode \($0)" } ?? "Watch", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }
            let isSaved = library.isSaved(show)
            Button { library.toggleSaved(latest) } label: {
                Label(isSaved ? "Saved" : "Save", systemImage: isSaved ? "bookmark.fill" : "bookmark")
            }
            .buttonStyle(.bordered)
        }
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder private var episodes: some View {
        if latest.airedEpisodes > 1 {
            VStack(alignment: .leading, spacing: 12) {
                Text("Episodes").font(.title2.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 10) {
                    ForEach(1...latest.airedEpisodes, id: \.self) { number in
                        Button { player.watch(latest, episode: number) } label: {
                            Text(String(number)).monospacedDigit().frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                        .tint(library.episode(of: show) == number ? .pink : .white)
                        .accessibilityLabel("Episode \(number)")
                        .contextMenu {
                            Button("Find episode releases", systemImage: "magnifyingglass") {
                                releaseEpisode = number
                                releaseSearch = true
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
        }
    }
}
