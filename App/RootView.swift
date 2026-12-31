import SwiftUI

struct RootView: View {
    enum Section: String, CaseIterable, Identifiable {
        case home = "Home", search = "Search", streams = "Streams", schedule = "Schedule", list = "My List"
        var id: Self { self }
        var icon: String {
            switch self {
            case .home: "house"
            case .search: "magnifyingglass"
            case .streams: "play.rectangle.on.rectangle"
            case .schedule: "calendar"
            case .list: "bookmark"
            }
        }
    }

    @EnvironmentObject private var player: Player
    @State var section: Section? = .home
    @State var path: [Show] = []

    var body: some View {
        ZStack {
            NavigationSplitView {
                List(selection: $section) {
                    ForEach(Section.allCases) { Label($0.rawValue, systemImage: $0.icon) }
                    // Not a screen of its own, so it can't be the selected one.
                    Button { player.openSite() } label: { Label("miruro Website", systemImage: "safari") }
                }
                .navigationTitle("PoyoTV")
            } detail: {
                NavigationStack(path: $path) {
                    screen.navigationDestination(for: Show.self) { ShowScreen(show: $0).id($0.id) }
                }
            }
            .onChange(of: section) { path = [] }
            .accessibilityHidden(player.isOpen)

            // Always there, only out of sight: a video can go on floating, and uBlock and the update check live in it.
            PlayerScreen()
                .opacity(player.isOpen ? 1 : 0)
                .allowsHitTesting(player.isOpen)
                .accessibilityHidden(!player.isOpen)
        }
        .animation(.easeOut(duration: 0.2), value: player.isOpen)
        .tint(.pink)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var screen: some View {
        switch section ?? .home {
        case .home: HomeScreen()
        case .search: SearchScreen()
        case .streams: Streams()
        case .schedule: ScheduleScreen()
        case .list: ListScreen()
        }
    }
}

extension Color {
    static let screen = Color(red: 8 / 255, green: 8 / 255, blue: 8 / 255)
}

// MARK: - Pieces

/// Loads something, and offers to try again if that fails. Pulling down loads it anew.
struct Loaded<Value, Content: View>: View {
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let value {
                content(value)
            } else if let problem {
                ContentUnavailableView {
                    Label("Couldn't Load This", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try Again") { attempt += 1 }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: attempt) { if value == nil { await start() } }
        .refreshable {
            AniList.forgetAnswers()
            await start()
        }
    }

    private func start() async {
        problem = nil
        do {
            value = try await load()
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

struct Poster: View {
    let show: Show

    var body: some View {
        Color(white: 0.15)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                AsyncImage(url: show.coverImage?.extraLarge.flatMap(URL.init), transaction: Transaction(animation: .easeOut)) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

/// A cover with its name, which opens the show.
struct ShowCard: View {
    let show: Show
    var note: String?

    var body: some View {
        NavigationLink(value: show) {
            VStack(alignment: .leading, spacing: 6) {
                Poster(show: show)
                Text(show.name).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                Text(note ?? [show.formatName, show.seasonYear.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).padding(.horizontal, 24)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) { content }.padding(.horizontal, 24)
            }
        }
    }
}

struct ShowShelf: View {
    let title: String
    let shows: [Show]

    var body: some View {
        if !shows.isEmpty {
            Shelf(title: title) { ForEach(shows) { ShowCard(show: $0).frame(width: 150) } }
        }
    }
}

struct ShowGrid<Item: Identifiable>: View {
    let items: [Item]
    let card: (Item) -> ShowCard

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 16, alignment: .top)], spacing: 24) {
            ForEach(items) { card($0) }
        }
        .padding(.horizontal, 24)
    }
}
