import AVKit
import SwiftUI

struct StreamSelection: Identifiable {
    let api: StreamAPI
    let release: Int
    let file: StreamAPI.File
    let title: String
    var show: Show?
    var id: String { "\(release)/\(file.id)" }
}

struct StreamPlayer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl
    @StateObject private var playback: StreamPlayback
    private let didStart: () -> Void
    /// Shows or hides the list of episodes, if there is one.
    private let listEpisodes: (() -> Void)?
    @State private var showsControls = true
    @State private var filling = false
    @State private var hiding: Task<Void, Never>?
    /// Whether skipping is offered even while the controls are hidden.
    @State private var offers = false
    @State private var offering: Task<Void, Never>?
    /// Where the bar is held while it is dragged.
    @State private var held: Double?

    init(selection: StreamSelection, listEpisodes: (() -> Void)? = nil, didStart: @escaping () -> Void) {
        self.init(playback: StreamPlayback(selection), listEpisodes: listEpisodes, didStart: didStart)
    }

    init(playback: @autoclosure @escaping @MainActor () -> StreamPlayback, listEpisodes: (() -> Void)? = nil, didStart: @escaping () -> Void = {}) {
        _playback = StateObject(wrappedValue: playback())
        self.listEpisodes = listEpisodes
        self.didStart = didStart
    }

    /// VoiceOver and Switch Control couldn't bring hidden controls back.
    private var staysShown: Bool { hasVoiceOver || hasSwitchControl }
    private var isShown: Bool { showsControls || staysShown || !playback.isReady || playback.reason != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(playback: playback, filling: filling).ignoresSafeArea()
            taps
            if let reason = playback.reason {
                StreamWaiting(show: playback.selection.show, message: "Couldn’t play this episode", note: reason,
                              retry: { playback.play() })
            } else if !playback.isReady {
                loading
            } else if playback.isWaiting, !isShown {
                ProgressView().controlSize(.large)
            }
            // Only faded out: a menu that is open belongs to a button in here.
            controls
                .opacity(isShown ? 1 : 0)
                .allowsHitTesting(isShown)
                .accessibilityHidden(!isShown)
            if let part = playback.part, offers || isShown, held == nil {
                SkipButton(part: part) { playback.seek(to: part.end) }
                    .padding(.trailing, 28)
                    .padding(.bottom, isShown ? 84 : 44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isShown)
        .animation(.easeOut(duration: 0.2), value: playback.part)
        .animation(.easeOut(duration: 0.2), value: offers)
        .statusBarHidden(true)
        .persistentSystemOverlays(isShown ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .tint(.pink)
        .onAppear {
            playback.didStart = didStart
            playback.open()
        }
        .onDisappear {
            hiding?.cancel()
            offering?.cancel()
            playback.close()
        }
        .onChange(of: playback.isReady) {
            if !playback.isReady { held = nil }
            touch()
        }
        .onChange(of: held != nil) {
            if held != nil { hiding?.cancel() } else { touch() }
        }
        .onChange(of: playback.isPlaying) { touch() }
        .onChange(of: playback.part) { offer() }
        .onChange(of: playback.reason) { held = nil }
        .accessibilityAction(.escape) { dismiss() }
    }

    // MARK: Tapping

    private var taps: some View {
        HStack(spacing: 0) {
            half(-10)
            half(10)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func half(_ seconds: Double) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { act { playback.skip(seconds) } }
            .onTapGesture {
                if showsControls, playback.isReady { showsControls = false } else { touch() }
            }
    }

    private func act(_ action: () -> Void) {
        action()
        touch()
    }

    /// Shows the controls, and hides them again after a while if it plays.
    private func touch() {
        showsControls = true
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, playback.isPlaying, playback.isReady, held == nil { showsControls = false }
        }
    }

    /// For a while it is there by itself. After that it comes and goes with the controls.
    private func offer() {
        offering?.cancel()
        offers = playback.part != nil
        guard offers else { return }
        offering = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { offers = false }
        }
    }

    // MARK: Parts

    private var loading: some View {
        let moving = playback.time.isFinite && playback.time > 0
        let message = moving ? "Resuming at \(StreamPlayback.clock(playback.time))…"
            : playback.stream.map { $0.status == "ready" ? "Starting playback…" : $0.message } ?? "Connecting to your server…"
        // After a jump the server says what it is doing below that.
        let note = moving ? playback.stream.flatMap { $0.status == "ready" ? nil : $0.message } : nil
        return StreamWaiting(show: moving ? nil : playback.selection.show, message: message, note: note,
                             progress: playback.progress ?? (moving ? nil : playback.selection.file.progress))
            .allowsHitTesting(false)
    }

    private var controls: some View {
        let model = StreamControls.Model(title: playback.selection.title, stream: playback.stream,
                                         time: playback.time, length: playback.length, buffered: playback.buffered,
                                         ready: playback.isReady,
                                         canSeek: playback.isReady || (playback.reason == nil && playback.canSeek && playback.duration != nil),
                                         waiting: playback.isWaiting,
                                         playing: playback.isPlaying, filling: filling,
                                         floating: playback.isFloating, canFloat: playback.canFloat, speed: playback.rate,
                                         hasEpisodes: listEpisodes != nil)
        return StreamControls(model: model, held: $held) { action in
            switch action {
            case .close: dismiss()
            case .episodes: act { listEpisodes?() }
            case .toggle: act(playback.toggle)
            case .fill: act { filling.toggle() }
            case .float: act(playback.toggleFloating)
            case .skip(let seconds): act { playback.skip(seconds) }
            case .seek(let seconds): act { playback.seek(to: seconds) }
            case .audio(let id): act { playback.chooseAudio(id) }
            case .captions(let id): act { playback.chooseCaptions(id) }
            case .speed(let value): act { playback.setRate(value) }
            }
        }
    }
}

/// The picture itself.
private struct PlayerSurface: UIViewRepresentable {
    let playback: StreamPlayback
    let filling: Bool

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        playback.attach(view.playerLayer)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        let gravity: AVLayerVideoGravity = filling ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
    }
}
