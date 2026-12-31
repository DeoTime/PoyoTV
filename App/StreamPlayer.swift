import AVKit
import SwiftUI

struct StreamSelection: Identifiable {
    let api: StreamAPI
    let release: Int
    let file: StreamAPI.File
    let title: String
    var id: String { "\(release)/\(file.id)" }
}

struct StreamPlayer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl
    @StateObject private var playback: StreamPlayback
    private let didStart: () -> Void
    @State private var showsControls = true
    @State private var hiding: Task<Void, Never>?
    /// Where the bar is held while it is dragged.
    @State private var held: Double?

    init(selection: StreamSelection, didStart: @escaping () -> Void) {
        self.init(playback: StreamPlayback(selection), didStart: didStart)
    }

    init(playback: @autoclosure @escaping @MainActor () -> StreamPlayback, didStart: @escaping () -> Void = {}) {
        _playback = StateObject(wrappedValue: playback())
        self.didStart = didStart
    }

    /// VoiceOver and Switch Control couldn't bring hidden controls back.
    private var staysShown: Bool { hasVoiceOver || hasSwitchControl }
    private var isShown: Bool { showsControls || staysShown || !playback.isReady || playback.reason != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface(playback: playback).ignoresSafeArea()
            taps
            if let reason = playback.reason {
                ContentUnavailableView {
                    Label("Couldn't Play This Episode", systemImage: "exclamationmark.triangle")
                } description: { Text(reason) } actions: {
                    Button("Try Again") { playback.play() }.buttonStyle(.borderedProminent)
                }
                .background(.black)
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
        }
        .animation(.easeOut(duration: 0.2), value: isShown)
        .statusBarHidden(!isShown)
        .persistentSystemOverlays(isShown ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .tint(.pink)
        .onAppear {
            playback.didStart = didStart
            playback.open()
        }
        .onDisappear {
            hiding?.cancel()
            playback.close()
        }
        .onChange(of: playback.isReady) { touch() }
        .onChange(of: playback.isPlaying) { touch() }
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

    // MARK: Parts

    private var loading: some View {
        VStack(spacing: 20) {
            ProgressView().controlSize(.large)
            Text(playback.stream.map { $0.status == "ready" ? "Starting…" : $0.message } ?? "Connecting to your server…").font(.title3).multilineTextAlignment(.center)
            if let progress = playback.progress, progress < 1 {
                ProgressView(value: progress).frame(maxWidth: 340)
                Text(progress.formatted(.percent.precision(.fractionLength(1))) + " downloaded")
                    .font(.caption).foregroundStyle(.secondary)
                Text("You can close this player and return from Downloads.").foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .allowsHitTesting(false)
    }

    private var controls: some View {
        VStack {
            top.clearsWindowButtons()
            Spacer()
            if playback.isReady { middle }
            Spacer()
            if playback.reason == nil { bottom }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background {
            if playback.isReady {
                LinearGradient(colors: [.black.opacity(0.7), .black.opacity(0.2), .black.opacity(0.2), .black.opacity(0.8)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(.white)
    }

    private var top: some View {
        HStack(spacing: 20) {
            Button("Done") { dismiss() }.font(.headline).keyboardShortcut(.cancelAction)
            Text(playback.selection.title).font(.headline).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
            if let stream = playback.stream, stream.audio.count > 1 || !stream.subtitles.isEmpty { tracks(stream) }
            speed
            AirPlayButton().frame(width: 32, height: 32)
            if playback.canFloat {
                Button("Picture in Picture", systemImage: playback.isFloating ? "pip.exit" : "pip.enter") { act(playback.toggleFloating) }
                    .labelStyle(.iconOnly)
            }
        }
        .font(.title3)
    }

    private func tracks(_ stream: StreamAPI.Playback) -> some View {
        Menu {
            Picker("Audio", selection: Binding(get: { stream.audioID }, set: { if let id = $0 { playback.chooseAudio(id) } })) {
                ForEach(stream.audio) { Text($0.label).tag(Int?.some($0.id)) }
            }.pickerStyle(.inline)
            if !stream.subtitles.isEmpty {
                Picker("Subtitles", selection: Binding(get: { stream.subtitleID }, set: { playback.chooseCaptions($0) })) {
                    Text("Off").tag(Int?.none)
                    ForEach(stream.subtitles) { Text($0.label).tag(Int?.some($0.id)) }
                }.pickerStyle(.inline)
            }
        } label: { Label("Audio and Subtitles", systemImage: "captions.bubble").labelStyle(.iconOnly) }
    }

    private var speed: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { playback.rate }, set: { playback.setRate($0) })) {
                ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { Text("\($0.formatted())×").tag($0) }
            }
        } label: { Label("Speed", systemImage: "gauge.with.dots.needle.50percent").labelStyle(.iconOnly) }
    }

    private var middle: some View {
        HStack(spacing: 64) {
            Button("Back 10 Seconds", systemImage: "gobackward.10") { act { playback.skip(-10) } }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button { act(playback.toggle) } label: {
                // Only the symbol goes while it waits: a button that can't be seen can't be tapped either.
                ZStack {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 60))
                        .opacity(playback.isWaiting ? 0 : 1)
                    if playback.isWaiting { ProgressView().controlSize(.large) }
                }
                .frame(width: 72, height: 72)
                .contentShape(Rectangle())
            }
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                .keyboardShortcut(.space, modifiers: [])
            Button("Forward 10 Seconds", systemImage: "goforward.10") { act { playback.skip(10) } }
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .labelStyle(.iconOnly)
        .font(.system(size: 40))
    }

    private var bottom: some View {
        HStack(spacing: 16) {
            Text(StreamPlayback.clock(held ?? playback.time))
            Slider(value: Binding(get: { min(held ?? playback.time, playback.length) }, set: { held = $0 }), in: 0...playback.length) {
                Text("Position")
            } onEditingChanged: { isHeld in
                if isHeld {
                    held = held ?? playback.time
                    hiding?.cancel()
                } else {
                    if let held { playback.seek(to: held) }
                    held = nil
                    touch()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position")
            .accessibilityValue(StreamPlayback.clock(playback.time))
            .accessibilityAdjustableAction { direction in act { playback.skip(direction == .increment ? 10 : -10) } }
            if let duration = playback.duration { Text(StreamPlayback.clock(duration)) }
        }
        .font(.subheadline.monospacedDigit())
        // Without the length, the bar would lead to the wrong place.
        .disabled(!playback.isReady && (!playback.canSeek || playback.duration == nil))
    }
}

private extension View {
    /// Done sits where a window that isn't full screen has its close button.
    @ViewBuilder func clearsWindowButtons() -> some View {
        if #available(iOS 26.0, *) { containerCornerOffset(.leading, sizeToFit: true) } else { self }
    }
}

/// The picture itself.
private struct PlayerSurface: UIViewRepresentable {
    let playback: StreamPlayback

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

    func updateUIView(_ view: Surface, context: Context) {}
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = .systemPink
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
