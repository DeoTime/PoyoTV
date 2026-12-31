import SwiftUI

struct HomeScreen: View {
    @EnvironmentObject private var library: Library
    @State private var playing: Library.Watched?
    private let season = Season(Date())

    var body: some View {
        Loaded(load: { try await AniList.home() }) { shelves in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    if let show = shelves.trending.media.first(where: { $0.bannerImage != nil }) { Featured(show: show) }
                    continueWatching
                    ShowShelf(title: "Trending Now", shows: shelves.trending.media)
                    ShowShelf(title: season.title, shows: shelves.season.media)
                    ShowShelf(title: "Coming in \(season.next.title)", shows: shelves.next.media)
                    ShowShelf(title: "Top Rated", shows: shelves.top.media)
                }
                .padding(.bottom, 32)
            }
        }
        .fullScreenCover(item: $playing) { entry in EpisodePlayer(entry: entry) }
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var continueWatching: some View {
        if !library.watched.isEmpty {
            Shelf(title: "Continue Watching") {
                ForEach(library.watched) { entry in
                    Button { playing = entry } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Poster(show: entry.show)
                                .overlay { Image(systemName: "play.circle.fill").font(.system(size: 44)).shadow(radius: 6) }
                            Text(entry.show.name).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                                .multilineTextAlignment(.leading)
                            Text("Episode \(entry.episode)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.lift)
                    .frame(width: 150)
                    .contextMenu {
                        NavigationLink("Show Details", value: entry.show)
                        Button("Remove", systemImage: "trash", role: .destructive) { library.removeWatched(entry.show) }
                    }
                }
            }
        }
    }
}

/// The biggest show of the moment, across the top.
private struct Featured: View {
    let show: Show

    var body: some View {
        NavigationLink(value: show) {
            Banner(show: show, height: 320).overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("#1 Trending").font(.subheadline.bold()).foregroundStyle(.pink)
                    Text(show.name).font(.largeTitle.bold()).lineLimit(2).multilineTextAlignment(.leading)
                    if let genres = show.genres { Text(genres.prefix(4).joined(separator: " · ")).foregroundStyle(.secondary) }
                }
                .padding(24)
            }
        }
        .buttonStyle(.plain)
    }
}

struct Banner: View {
    let show: Show
    let height: CGFloat

    var body: some View {
        Color(white: 0.1)
            .frame(height: height)
            .overlay {
                AsyncImage(url: (show.bannerImage ?? show.coverImage?.extraLarge).flatMap(URL.init)) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.5), .black], startPoint: .top, endPoint: .bottom) }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

struct SearchScreen: View {
    @State private var text = ""

    var body: some View {
        Group {
            if text.trimmingCharacters(in: .whitespaces).count < 2 {
                ContentUnavailableView("Search for Anime", systemImage: "magnifyingglass", description: Text("By its English or Japanese name."))
            } else {
                Loaded(load: {
                    // Waits for a pause in the typing. The next letter replaces this view and cancels it.
                    try await Task.sleep(nanoseconds: 400_000_000)
                    return try await AniList.search(text.trimmingCharacters(in: .whitespaces))
                }) { shows in
                    if shows.isEmpty {
                        ContentUnavailableView.search(text: text)
                    } else {
                        ScrollView { ShowGrid(items: shows) { ShowCard(show: $0) }.padding(.vertical, 16) }
                    }
                }
                .id(text)
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name of a show")
        .autocorrectionDisabled()
        .navigationTitle("Search")
    }
}

struct ScheduleScreen: View {
    @State private var day = Calendar.current.startOfDay(for: Date())

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: Date())
        return (-1...6).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    private func name(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).day())
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Day", selection: $day) { ForEach(days, id: \.self) { Text(name($0)).tag($0) } }
                .pickerStyle(.segmented)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            Loaded(load: { try await AniList.schedule(on: day) }) { episodes in
                if episodes.isEmpty {
                    ContentUnavailableView("Nothing Airs", systemImage: "calendar", description: Text("AniList lists no episodes for this day."))
                } else {
                    List(episodes) { AiringRow(airing: $0) }.listStyle(.plain)
                }
            }
            .id(day)
        }
        .navigationTitle("Schedule")
    }
}

private struct AiringRow: View {
    let airing: AiringEpisode

    var body: some View {
        NavigationLink(value: airing.media) {
            HStack(spacing: 16) {
                Text(airing.date.formatted(date: .omitted, time: .shortened)).monospacedDigit().frame(width: 84, alignment: .leading)
                Poster(show: airing.media).frame(width: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(airing.media.name).font(.headline).lineLimit(2)
                    Text("Episode \(airing.episode)" + (airing.date > Date() ? "" : " · aired")).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ListScreen: View {
    @EnvironmentObject private var library: Library
    @AppStorage("anilist_user") private var user = ""
    @State private var isAsking = false
    @State private var typed = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Saved on This iPad").font(.title2.bold()).padding(.horizontal, 24)
                if library.saved.isEmpty {
                    Text("Tap Save on a show to keep it here.").foregroundStyle(.secondary).padding(.horizontal, 24)
                } else {
                    ShowGrid(items: library.saved) { ShowCard(show: $0) }
                }
                if user.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Have an AniList account?").font(.title2.bold())
                        Text("PoyoTV can show its lists too. It needs only your user name, and your profile has to be public.")
                            .foregroundStyle(.secondary)
                        Button("Show My AniList Lists", action: ask).buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal, 24)
                } else {
                    Loaded(load: { try await AniList.lists(of: user) }) { lists in
                        VStack(alignment: .leading, spacing: 24) {
                            ForEach(lists) { list in
                                Text(list.name).font(.title2.bold()).padding(.horizontal, 24)
                                ShowGrid(items: list.entries) { ShowCard(show: $0.media, note: progress($0)) }
                            }
                            if lists.isEmpty { Text("\(user) has no lists on AniList.").foregroundStyle(.secondary).padding(.horizontal, 24) }
                        }
                    }
                    .id(user)
                }
            }
            .padding(.vertical, 16)
        }
        .navigationTitle("My List")
        .toolbar { Button("AniList Name", systemImage: "person.crop.circle", action: ask) }
        .alert("AniList User Name", isPresented: $isAsking) {
            TextField("User name", text: $typed).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Show Lists") { user = typed.trimmingCharacters(in: .whitespaces) }
        } message: {
            Text("Leave it empty to stop showing them.")
        }
    }

    private func ask() {
        typed = user
        isAsking = true
    }

    private func progress(_ entry: ListEntry) -> String {
        "\(entry.progress ?? 0) of \(entry.media.episodes.map(String.init) ?? "?") watched"
    }
}
