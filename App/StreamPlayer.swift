import AVKit
import SwiftUI

struct StreamSelection: Identifiable {
    let api: StreamAPI
    let release: Int
    let file: StreamAPI.File
    let fromShow: Bool
    var id: String { "\(release)/\(file.id)" }
}

struct StreamPlayer: View {
    @Environment(\.dismiss) private var dismiss
    let selection: StreamSelection
    let didStart: () -> Void
    @State private var stream: StreamAPI.Playback?
    @State private var reason: String?
    @State private var player: AVPlayer?
    @State private var attempt = 0
    @State private var language: Int?
    @State private var captions: Int?
    @State private var resumeTime: Double = 0
    @State private var playingNow = false
    @State private var progress: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Done") { dismiss() }
                Spacer()
                Text(selection.file.leaf).lineLimit(1).truncationMode(.middle).font(.headline)
                Spacer()
                if let stream, !stream.audio.isEmpty || !stream.subtitles.isEmpty {
                    Menu {
                        if !stream.audio.isEmpty {
                            Section("Audio") {
                                ForEach(stream.audio) { track in
                                    Button { language = track.id; restart() } label: {
                                        option(track.label, current: stream.audioID == track.id)
                                    }
                                }
                            }
                        }
                        if !stream.subtitles.isEmpty {
                            Section("Subtitles") {
                                Button { captions = -1; restart() } label: {
                                    option("Off", current: stream.subtitleID == nil)
                                }
                                ForEach(stream.subtitles) { track in
                                    Button { captions = track.id; restart() } label: {
                                        option(track.label, current: stream.subtitleID == track.id)
                                    }
                                }
                            }
                        }
                    } label: { Label("Tracks", systemImage: "captions.bubble") }
                }
            }.padding().background(.ultraThinMaterial)
            if let reason {
                ContentUnavailableView {
                    Label("Couldn't Play This File", systemImage: "exclamationmark.triangle")
                } description: { Text(reason) } actions: {
                    Button("Try Again") { restart() }.buttonStyle(.borderedProminent)
                }
            } else if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea(edges: .bottom)
                    .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: player.currentItem)) { _ in
                        reason = "Playback stopped. Check the download and try again."
                    }
            } else {
                VStack(spacing: 20) {
                    ProgressView().controlSize(.large)
                    Text(stream?.message ?? "Connecting to your server…").font(.title3).multilineTextAlignment(.center)
                    if let progress {
                        ProgressView(value: progress).frame(maxWidth: 340)
                        Text(progress.formatted(.percent.precision(.fractionLength(1))) + " downloaded")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("You can close this player and return from Downloads.").foregroundStyle(.secondary)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.black).preferredColorScheme(.dark).tint(.pink)
        .task(id: attempt) { await prepare() }
        .onDisappear { player?.pause(); player = nil }
    }

    @ViewBuilder private func option(_ title: String, current: Bool) -> some View {
        if current { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func restart() {
        if let t = player?.currentTime().seconds, t.isFinite, t > 0 { resumeTime = t }
        player?.pause()
        player = nil; stream = nil; reason = nil; attempt += 1
    }

    private func prepare() async {
        let api = selection.api
        var request = ["id": selection.release, "file": selection.file.id]
        if let language { request["audio"] = language }
        if let captions { request["subtitle"] = captions }
        do {
            var state: StreamAPI.Playback = try await api.call("play", method: "POST", body: request)
            var ticks = 0
            while !Task.isCancelled {
                stream = state
                if state.status == "failed" { reason = state.message; return }
                if state.status == "ready", let path = state.playlist {
                    let url = try StreamAPI.media(path, at: api.connection.origin)
                    let item = AVPlayerItem(url: url)
                    item.preferredForwardBufferDuration = 15
                    let next = AVPlayer(playerItem: item)
                    player = next
                    // Event playlists normally start at the live edge. An episode starts at the beginning.
                    await next.seek(to: CMTime(seconds: resumeTime, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    try Task.checkCancellation()
                    next.play()
                    while !Task.isCancelled {
                        if item.status == .failed {
                            reason = item.error?.localizedDescription ?? "Could not open this video stream."
                            return
                        }
                        if !playingNow, next.timeControlStatus == .playing { playingNow = true; didStart() }
                        try await Task.sleep(for: .seconds(1))
                    }
                    return
                }
                if ticks % 3 == 0, let shelf: StreamAPI.Shelf = try? await api.call("jobs") {
                    progress = shelf.jobs.first { $0.id == selection.release }?.files.first { $0.id == selection.file.id }?.progress
                }
                ticks += 1
                try await Task.sleep(for: .seconds(2))
                state = try await api.call("play/" + state.id)
            }
        } catch {
            if !Task.isCancelled { reason = error.localizedDescription }
        }
    }
}
