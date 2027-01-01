import AVKit
import SwiftUI

/// The player owns playback. This view only draws the current frame's controls and handles touches.
struct StreamControls: View {
    struct Model {
        let title: String
        let stream: StreamAPI.Playback?
        let time: Double
        let length: Double
        let buffered: ClosedRange<Double>?
        let ready: Bool
        /// The bar also works while a stream reopens, so that a wrong jump can be corrected.
        let canSeek: Bool
        let waiting, playing, filling, floating, canFloat: Bool
        let speed: Float
        /// Whether there are other episodes to choose from.
        var hasEpisodes = false

        static func preparing(_ title: String, hasEpisodes: Bool = false) -> Self {
            Self(title: title, stream: nil, time: 0, length: 1, buffered: nil, ready: false, canSeek: false, waiting: true,
                 playing: false, filling: false, floating: false, canFloat: false, speed: 1, hasEpisodes: hasEpisodes)
        }

        var hasTracks: Bool { stream.map { !$0.subtitles.isEmpty || $0.audio.count > 1 } ?? false }

        var heading: (name: String, episode: String?) {
            guard let split = title.range(of: " · Episode ", options: .backwards),
                  Int(title[split.upperBound...]) != nil else { return (title, nil) }
            return (String(title[..<split.lowerBound]), "Episode " + String(title[split.upperBound...]))
        }
    }

    enum Action {
        case close, toggle, fill, float, episodes
        case skip(Double), seek(Double), audio(Int), captions(Int?), speed(Float)
    }

    let model: Model
    @Binding var held: Double?
    let perform: (Action) -> Void

    var body: some View {
        GeometryReader { space in
            let narrow = space.size.width < 590
            let short = space.size.height < 420
            ZStack {
                if model.ready {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(0.8), .black.opacity(0.47), .clear],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: min(130, space.size.height * 0.28))
                        Spacer(minLength: 0)
                        LinearGradient(colors: [.clear, .black.opacity(0.7), .black.opacity(0.82)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: min(106, space.size.height * 0.24))
                    }
                    .ignoresSafeArea().allowsHitTesting(false)
                    transport(small: narrow || short)
                }
                VStack(spacing: 0) {
                    top(narrow: narrow).clearsWindowButtons()
                    Spacer(minLength: 0)
                    if model.canSeek { bottom(narrow: narrow) }
                }
                .padding(.horizontal, narrow ? 14 : 28)
                .padding(.vertical, short ? 4 : 16)
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func top(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 8 : 16) {
            Button { perform(.close) } label: {
                icon("xmark").background(.black.opacity(0.46), in: Circle())
            }
            .accessibilityLabel("Close player")
            .keyboardShortcut(.cancelAction)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.heading.name).font(narrow ? .subheadline.bold() : .title3.bold())
                    .lineLimit(narrow ? 2 : 1).minimumScaleFactor(0.9).truncationMode(.tail)
                if let episode = model.heading.episode {
                    Text(episode).font(narrow ? .caption : .subheadline).foregroundStyle(.white.opacity(0.8))
                }
            }
            .accessibilityElement(children: .combine)
            .shadow(color: .black.opacity(0.65), radius: 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The tracks stay while it loads or after it failed: another one may be the way out.
            if model.ready || model.hasTracks {
                HStack(spacing: 2) {
                    if narrow {
                        Menu {
                            trackOptions
                            if model.ready {
                                speedOptions
                                if model.canFloat { floatingButton }
                                fitButton
                            }
                        } label: { icon("ellipsis") }
                        .accessibilityLabel("Playback options")
                        if model.ready { AirPlayButton().frame(width: 44, height: 44) }
                    } else {
                        if model.hasTracks {
                            Menu { trackOptions } label: {
                                icon(model.stream?.subtitleID == nil ? "captions.bubble" : "captions.bubble.fill")
                            }.accessibilityLabel("Audio and subtitles")
                        }
                        if model.ready {
                            Menu { speedOptions } label: {
                                Text("\(model.speed.formatted())×").font(.subheadline.bold())
                                    .monospacedDigit().lineLimit(1).fixedSize()
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }.accessibilityLabel("Playback speed").accessibilityValue("\(model.speed.formatted()) times")
                            AirPlayButton().frame(width: 44, height: 44)
                            if model.canFloat { floatingButton.labelStyle(.iconOnly) }
                            fitButton.labelStyle(.iconOnly)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .background(.black.opacity(0.48), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.14)).allowsHitTesting(false))
            }
            if model.hasEpisodes {
                Button { perform(.episodes) } label: {
                    icon("list.bullet").background(.black.opacity(0.48), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.14)).allowsHitTesting(false))
                }
                .accessibilityLabel("Episodes")
            }
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private var floatingButton: some View {
        Button { perform(.float) } label: {
            Label { Text("Picture in Picture") } icon: { icon(model.floating ? "pip.exit" : "pip.enter") }
        }
    }

    private var fitButton: some View {
        Button { perform(.fill) } label: {
            Label { Text(model.filling ? "Fit entire picture" : "Fill screen") } icon: {
                icon(model.filling ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
        }
        .accessibilityHint(model.filling ? "Shows the full picture" : "Crops the edges without stretching")
    }

    @ViewBuilder private var trackOptions: some View {
        if let stream = model.stream {
            if stream.audio.count > 1 {
                Picker("Audio", selection: Binding(get: { stream.audioID }, set: {
                    if let id = $0, id != stream.audioID { perform(.audio(id)) }
                })) {
                    ForEach(stream.audio) { Text($0.label).tag(Int?.some($0.id)) }
                }.pickerStyle(.inline)
            }
            if !stream.subtitles.isEmpty {
                Picker("Subtitles", selection: Binding(get: { stream.subtitleID }, set: {
                    if $0 != stream.subtitleID { perform(.captions($0)) }
                })) {
                    Text("Off").tag(Int?.none)
                    ForEach(stream.subtitles) { Text($0.label).tag(Int?.some($0.id)) }
                }.pickerStyle(.inline)
            }
        }
    }

    private var speedOptions: some View {
        Picker("Playback speed", selection: Binding(get: { model.speed }, set: { perform(.speed($0)) })) {
            ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { Text("\($0.formatted())×").tag($0) }
        }
    }

    private func transport(small: Bool) -> some View {
        let side: CGFloat = small ? 50 : 62
        let center: CGFloat = small ? 68 : 84
        return HStack(spacing: small ? 24 : 54) {
            jump(-10, size: side).keyboardShortcut(.leftArrow, modifiers: [])
            Button { perform(.toggle) } label: {
                ZStack {
                    Circle().fill(.white)
                    if model.waiting {
                        ProgressView().controlSize(.large).tint(.black)
                    } else {
                        Image(systemName: model.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: center * 0.41, weight: .bold))
                            .foregroundStyle(.black).offset(x: model.playing ? 0 : 2)
                    }
                }
                .frame(width: center, height: center)
                .contentShape(Circle())
            }
            .accessibilityLabel(model.playing ? "Pause" : "Play")
            .keyboardShortcut(.space, modifiers: [])
            jump(10, size: side).keyboardShortcut(.rightArrow, modifiers: [])
        }
        .shadow(color: .black.opacity(0.3), radius: 12, y: 3)
    }

    private func jump(_ seconds: Double, size: CGFloat) -> some View {
        Button { perform(.skip(seconds)) } label: {
            Image(systemName: seconds < 0 ? "gobackward.10" : "goforward.10")
                .font(.system(size: size * 0.48, weight: .medium))
                .frame(width: size, height: size)
                .background(.black.opacity(0.52), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(seconds < 0 ? "Back 10 Seconds" : "Forward 10 Seconds")
    }

    private func bottom(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 10 : 16) {
            Text(StreamPlayback.clock(model.time))
            StreamTimeline(position: model.time, length: model.length, buffered: model.buffered, held: $held) {
                perform(.seek($0))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position")
            .accessibilityValue(StreamPlayback.clock(model.time))
            .accessibilityAdjustableAction { direction in
                perform(.skip(direction == .increment ? 10 : -10))
            }
            if let duration = model.stream?.duration, duration.isFinite, duration > 0 {
                Text(StreamPlayback.clock(duration))
            }
        }
        .lineLimit(1)
        .environment(\.layoutDirection, .leftToRight)
        .font(narrow ? .caption.monospacedDigit().weight(.medium) : .subheadline.monospacedDigit().weight(.medium))
    }
}

/// Separate the finger's preview from the AVPlayer clock. Only commit a seek on release.
struct StreamTimeline: View {
    let position: Double
    let length: Double
    let buffered: ClosedRange<Double>?
    @Binding var held: Double?
    let seek: (Double) -> Void
    @GestureState private var dragging = false

    static func fraction(_ value: Double, of total: Double) -> Double {
        guard value.isFinite, total.isFinite, total > 0 else { return 0 }
        return min(1, max(0, value / total))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - 16)
            let progress = CGFloat(Self.fraction(held ?? position, of: length)) * width
            let trackHeight: CGFloat = held == nil ? 5 : 8
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.27)).frame(width: width, height: trackHeight)
                if let buffered {
                    let left = CGFloat(Self.fraction(buffered.lowerBound, of: length)) * width
                    let right = CGFloat(Self.fraction(buffered.upperBound, of: length)) * width
                    Capsule().fill(.white.opacity(0.44))
                        .frame(width: max(0, right - left), height: trackHeight)
                        .offset(x: left)
                }
                Capsule().fill(.pink).frame(width: progress, height: trackHeight)
                Circle().fill(.white).frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.28), radius: 3).scaleEffect(held == nil ? 0.85 : 1.2)
                    .offset(x: progress - 8)
                if let held {
                    Text(StreamPlayback.clock(held)).font(.subheadline.monospacedDigit().bold())
                        .frame(width: 86, height: 34).background(.black.opacity(0.8), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.22)))
                        .offset(x: max(0, min(width - 86, progress - 43)), y: -36)
                }
            }
            .frame(width: width, height: 48, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    held = Self.fraction(Double(value.location.x - 8), of: Double(width)) * length
                }
                .onEnded { value in
                    let target = Self.fraction(Double(value.location.x - 8), of: Double(width)) * length
                    held = nil
                    seek(target)
                })
            .onChange(of: dragging) { if !dragging { held = nil } }
        }
        .frame(height: 48)
    }
}

private extension View {
    /// Keep the player’s close button clear of iPad window controls.
    @ViewBuilder func clearsWindowButtons() -> some View {
        if #available(iOS 26.0, *) { containerCornerOffset(.leading, sizeToFit: true) } else { self }
    }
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
