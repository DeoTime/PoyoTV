import SwiftUI

/// Shared by the episode lookup and the player while it loads.
struct StreamWaiting: View {
    let show: Show?
    let message: String
    var note: String?
    var progress: Double?
    var retry: (() -> Void)?

    var body: some View {
        GeometryReader { screen in
            let showPoster = screen.size.height >= 530 && show != nil
            ZStack {
                Color.black.ignoresSafeArea()
                if let show, let art = show.bannerImage ?? show.coverImage?.extraLarge, let url = URL(string: art) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { Color.clear }
                    .frame(width: screen.size.width, height: screen.size.height)
                    .clipped()
                    .blur(radius: 24, opaque: false)
                    .opacity(0.22)
                    .accessibilityHidden(true)
                }
                VStack(spacing: 18) {
                    if showPoster, let show {
                        Poster(show: show).frame(width: min(166, screen.size.height * 0.18))
                            .shadow(color: .black.opacity(0.48), radius: 18, y: 8)
                            .padding(.bottom, 4)
                    }
                    if retry == nil {
                        ProgressView().controlSize(.large).tint(.pink)
                    }
                    Text(message).font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let progress, progress.isFinite, progress >= 0, progress < 1 {
                        VStack(spacing: 8) {
                            ProgressView(value: progress).tint(.pink)
                            Text(progress.formatted(.percent.precision(.fractionLength(1))) + " downloaded")
                                .font(.footnote.monospacedDigit())
                        }.frame(maxWidth: 330)
                    }
                    if let note {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if let retry {
                        Button("Try Again", action: retry).buttonStyle(.borderedProminent)
                            .controlSize(.large).tint(.pink)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 42)
                .frame(maxWidth: 540)
            }
            .frame(width: screen.size.width, height: screen.size.height)
        }
        .background { Color.black.ignoresSafeArea() }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
