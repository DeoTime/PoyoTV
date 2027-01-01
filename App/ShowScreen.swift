import SwiftUI

struct ShowScreen: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    let show: Show
    @State private var details: ShowDetails?
    @State private var problem: String?
    @State private var playing: Library.Watched?
    @State private var group = 0
    @State private var expanded = false
    private let pageSize = 50

    private func play(_ number: Int) {
        playing = Library.Watched(show: latest, episode: number)
    }

    /// What the list already knew is shown at once. The rest follows.
    private var latest: Show { details?.show ?? show }
    private var facts: String {
        [latest.formatName, latest.statusName, latest.episodes.map { $0 == 1 ? "1 episode" : "\($0) episodes" },
         latest.duration.map { "\($0) min" }]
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
        .fullScreenCover(item: $playing) { entry in EpisodePlayer(entry: entry) }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard details == nil else { return }
            do { details = try await AniList.show(show.id) } catch { problem = error.localizedDescription }
            if let last = library.episode(of: show), last > 0, last <= latest.airedEpisodes { group = (last - 1) / pageSize }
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
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { highlights }
                        VStack(alignment: .leading, spacing: 6) { highlights }
                    }.font(.subheadline.weight(.semibold))
                    Text(facts).font(.subheadline).foregroundStyle(.secondary)
                    if let studios = latest.studios?.nodes, !studios.isEmpty {
                        Text(studios.map(\.name).joined(separator: " · ")).font(.subheadline)
                    }
                    if let genres = latest.genres, !genres.isEmpty { Text(genres.joined(separator: " · ")).font(.subheadline) }
                    buttons
                    if latest.canPlay {
                        Button("Watch on website", systemImage: "safari") {
                            player.watch(latest, episode: library.episode(of: show) ?? 1)
                        }.font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let next = latest.nextAiringEpisode {
                        Label("Episode \(next.episode) airs \(next.date.formatted(.relative(presentation: .named)))", systemImage: "clock")
                            .font(.subheadline)
                    }
                    if let text = latest.plainDescription {
                        Text(text).lineLimit(expanded ? nil : 4).padding(.top, 4)
                        if text.count > 160 || text.contains("\n") {
                            Button(expanded ? "Show less" : "Read more") { expanded.toggle() }.font(.subheadline.bold())
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, -80)
        }
    }

    @ViewBuilder private var highlights: some View {
        if let score = latest.averageScore {
            Label("\(score)% on AniList", systemImage: "star.fill").foregroundStyle(.yellow)
        }
        if let date = latest.premiere {
            Label(date, systemImage: "calendar").accessibilityLabel("Premiere \(date)")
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
            if !latest.canPlay {
                Text("Not out yet").font(.headline).foregroundStyle(.secondary)
            } else {
                let episode = library.episode(of: show).flatMap { $0 > 0 && $0 <= latest.airedEpisodes ? $0 : nil }
                Button { play(episode ?? 1) } label: {
                    Label(latest.format == "MOVIE" ? "Play" : (episode.map { "Play Episode \($0)" } ?? "Play Episode 1"), systemImage: "play.fill")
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
        if latest.airedEpisodes > 0 && latest.format != "MOVIE" {
            let count = latest.airedEpisodes
            let start = min(group * pageSize + 1, count)
            let end = min(start + pageSize - 1, count)
            let played = library.played(show.id)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Episodes").font(.title2.bold())
                    Text("\(count)").font(.headline).foregroundStyle(.secondary)
                    Spacer()
                    if count > pageSize {
                        Picker("Episode range", selection: $group) {
                            ForEach(0...((count - 1) / pageSize), id: \.self) { page in
                                Text("\(page * pageSize + 1)–\(min((page + 1) * pageSize, count))").tag(page)
                            }
                        }.pickerStyle(.menu)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                    ForEach(start...end, id: \.self) { number in
                        Button { play(number) } label: {
                            Text(String(number)).monospacedDigit().frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.bordered)
                        .tint(library.episode(of: show) == number ? .pink : .white)
                        .overlay(alignment: .topTrailing) {
                            if played.contains(number) {
                                Image(systemName: "checkmark.circle.fill").font(.caption)
                                    .foregroundStyle(.white, .pink).padding(3).allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel("Play episode \(number)")
                        .accessibilityValue(played.contains(number) ? "Played" : "")
                        .contextMenu {
                            PlayedButton(wasPlayed: played.contains(number)) {
                                library.setPlayed(!played.contains(number), number, of: show.id)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
        }
    }
}
