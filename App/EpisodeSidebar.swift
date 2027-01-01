import SwiftUI

/// The episodes of the show that is playing, beside the picture.
struct EpisodeSidebar: View {
    let show: Show
    let count: Int
    let current: Int?
    let played: Set<Int>
    /// Whether it is over the picture, and not beside it.
    let covers: Bool
    let choose: (Int) -> Void
    let mark: (Int, Bool) -> Void
    let close: () -> Void

    /// How many there are to list. The one that plays is out, even if AniList doesn't say so yet.
    static func count(of show: Show?, playing episode: Int?) -> Int {
        guard let show, show.format != "MOVIE" else { return 0 }
        return max(show.airedEpisodes, episode ?? 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Episodes").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Text("\(played.filter { (1...max(count, 1)).contains($0) }.count) of \(count) played")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Hide episodes")
                .keyboardShortcut(covers ? .cancelAction : nil)
            }
            .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 12)
            Divider()
            ScrollViewReader { list in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(1...max(count, 1), id: \.self) { row($0).id($0) }
                        if let next = show.nextAiringEpisode, next.episode > count {
                            Label("Episode \(next.episode) airs \(next.date.formatted(.relative(presentation: .named)))", systemImage: "clock")
                                .font(.footnote).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        }
                    }
                    .padding(8)
                }
                .task { if let current { list.scrollTo(current, anchor: .center) } }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background { Color(white: 0.09).ignoresSafeArea() }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityAction(.escape, close)
    }

    private func row(_ number: Int) -> some View {
        let isCurrent = number == current, wasPlayed = played.contains(number)
        return Button { choose(number) } label: {
            HStack(spacing: 12) {
                Text("Episode \(number)").font(.body.weight(isCurrent ? .bold : .medium)).monospacedDigit()
                    .foregroundStyle(wasPlayed && !isCurrent ? .secondary : .primary)
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "play.fill").foregroundStyle(.pink) }
                if wasPlayed { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 50)
            .background(.white.opacity(isCurrent ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .hoverEffect(.highlight)
        .accessibilityLabel("Episode \(number)")
        .accessibilityValue([isCurrent ? "Selected" : nil, wasPlayed ? "Played" : nil].compactMap { $0 }.joined(separator: ", "))
        .contextMenu { PlayedButton(wasPlayed: wasPlayed) { mark(number, !wasPlayed) } }
    }
}

/// For one that was opened by mistake, or seen somewhere else.
struct PlayedButton: View {
    let wasPlayed: Bool
    let action: () -> Void

    var body: some View {
        Button(wasPlayed ? "Mark as Not Played" : "Mark as Played", systemImage: wasPlayed ? "circle" : "checkmark.circle", action: action)
    }
}
