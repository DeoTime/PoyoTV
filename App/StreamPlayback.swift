import AVKit
import MediaPlayer
import UIKit

/// Plays one video from the paired server. Every time here is a place in the video itself:
/// the server can begin its stream anywhere in it, and the player only counts from there.
@MainActor
final class StreamPlayback: NSObject, ObservableObject {
    enum Move: Equatable {
        /// To a place in the stream that is already here.
        case within(Double)
        /// To a place that the server has to begin a new stream for.
        case reopen(Double)
    }

    let selection: StreamSelection
    let player = AVPlayer()
    var didStart: () -> Void = {}

    @Published private(set) var stream: StreamAPI.Playback?
    @Published private(set) var reason: String?
    /// How much of the file the server has, while it isn't playing yet.
    @Published private(set) var progress: Double?
    @Published private(set) var isReady = false { didSet { if !isReady { buffered = nil } } }
    /// Whether it should be playing. It can still be waiting for more video.
    @Published private(set) var isPlaying = true
    @Published private(set) var isWaiting = false
    @Published private(set) var time: Double
    /// What has been loaded around the place it is at, as places in the video.
    @Published private(set) var buffered: ClosedRange<Double>?
    /// The opening, the ending and a recap, as far as they are known.
    @Published private(set) var parts: [SkipPart] = []
    @Published private(set) var isFloating = false
    @Published private(set) var rate: Float = 1

    /// Enough to start with. Asking for more right away could hold up the start.
    private static let firstAhead = 15.0
    /// How much it keeps loaded once it runs, also while it is paused.
    private static let ahead = 180.0

    private var base = 0.0
    private var audio: Int?
    private var captions: Int?
    private var work: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    private var readyAt = Date.distantPast
    /// When something other than the buttons here stopped it.
    private var stoppedAt = Date.distantPast
    private var isClosed = false
    private var background = UIBackgroundTaskIdentifier.invalid
    private var isSeeking = false
    private var hasStarted = false
    private var isLost = false
    private var isOver = false
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var pip: AVPictureInPictureController?
    private var commands: [(MPRemoteCommand, Any)] = []

    init(_ selection: StreamSelection, at time: Double = 0) {
        self.selection = selection
        self.time = time
        super.init()
        // The server already chose the subtitles, so the iPad's own caption setting mustn't hide them.
        player.appliesMediaSelectionCriteriaAutomatically = false
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.advanced(to: now.seconds) }
        }
        observations = [player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.statusChanged() }
        }]
        NotificationCenter.default.addObserver(self, selector: #selector(ended), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(broke), name: .AVPlayerItemFailedToPlayToEndTime, object: nil)
        addCommands()
    }

    /// The whole video, once the server has said how long it is.
    var duration: Double? { stream?.duration.flatMap { $0 > 0 ? $0 : nil } }
    /// The part it is in, if that can be skipped.
    var part: SkipPart? { isReady ? Self.part(of: parts, at: time, duration: duration) : nil }
    /// Skipping can't go past the last seconds of the video, and from there it has nothing to offer.
    nonisolated static func part(of parts: [SkipPart], at time: Double, duration: Double?) -> SkipPart? {
        parts.first { $0.covers(time) && time < clamp($0.end, duration) - 0.5 }
    }
    /// How far the stream reaches so far.
    var reach: Double {
        let end = player.currentItem?.seekableTimeRanges.last?.timeRangeValue.end.seconds ?? 0
        return base + (end.isFinite ? end : 0)
    }
    /// The item counts from where its stream begins. The bar runs over the whole video.
    private func loaded(_ item: AVPlayerItem) -> ClosedRange<Double>? {
        guard isReady else { return nil }
        return Self.loaded(item.loadedTimeRanges.map { ($0.timeRangeValue.start.seconds, $0.timeRangeValue.end.seconds) }, base: base, around: time)
    }

    nonisolated static func loaded(_ ranges: [(start: Double, end: Double)], base: Double, around time: Double) -> ClosedRange<Double>? {
        for range in ranges {
            let start = base + range.start, end = base + range.end
            if start.isFinite, end.isFinite, start <= time + 0.5, time <= end, start <= end { return start...end }
        }
        return nil
    }

    /// Loads far ahead while there is enough to go on with, and only what is needed when there isn't.
    private func loadAhead(_ item: AVPlayerItem) {
        let ahead = item.isPlaybackLikelyToKeepUp ? Self.ahead : Self.firstAhead
        if item.preferredForwardBufferDuration != ahead { item.preferredForwardBufferDuration = ahead }
        let now = loaded(item)
        if buffered != now { buffered = now }
    }
    /// What the bar runs to.
    var length: Double { max(duration ?? reach, time, 1) }

    // MARK: Opening

    func open(at target: Double? = nil) {
        work?.cancel()
        stayAwake()
        isReady = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        time = max(0, target ?? time)
        reason = nil
        isLost = false
        isOver = false
        isSeeking = false
        showNowPlaying()
        work = Task { await prepare() }
    }

    func close() {
        isClosed = true
        isReady = false
        work?.cancel()
        asking?.cancel()
        letSleep()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations = []
        NotificationCenter.default.removeObserver(self)
        for (command, target) in commands { command.removeTarget(target) }
        commands = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func prepare() async {
        let api = selection.api
        var request: [String: Any] = ["id": selection.release, "file": selection.file.id]
        if let audio { request["audio"] = audio }
        if let captions { request["subtitle"] = captions }
        if time > 0 { request["start"] = time }
        do {
            var state: StreamAPI.Playback = try await api.call("play", method: "POST", body: request)
            var ticks = 0
            while state.status != "ready" || state.playlist == nil {
                try Task.checkCancellation()
                show(state)
                if state.status == "failed" { return fail(state.message) }
                if ticks % 3 == 0, let shelf: StreamAPI.Shelf = try? await api.call("jobs") {
                    progress = shelf.jobs.first { $0.id == selection.release }?.files.first { $0.id == selection.file.id }?.progress
                }
                ticks += 1
                try await Task.sleep(for: .seconds(1.5))
                state = try await api.call("play/" + state.id)
            }
            try Task.checkCancellation()
            show(state)
            base = state.start ?? 0
            let address = try StreamAPI.media(state.playlist ?? "", at: api.connection.origin)
            var item = try await load(address, captions: state.subtitleID != nil)
            if item.status == .failed {
                // One hiccup of the network right here is no reason to give up.
                try await Task.sleep(for: .seconds(1))
                item = try await load(address, captions: state.subtitleID != nil)
            }
            if item.status == .failed { throw item.error ?? URLError(.cannotDecodeContentData) }
            // A stream that is still growing would start at its end.
            let place = min(time, max(base, reach - 2))
            await player.seek(to: local(place), toleranceBefore: .zero, toleranceAfter: .zero)
            try Task.checkCancellation()
            time = place
            isReady = true
            readyAt = Date()
            if isPlaying { start() }
            showNowPlaying()
            letSleep()
            findParts()
            try await watch(item, state.id)
        } catch {
            if !Task.isCancelled { fail(error.localizedDescription) }
        }
    }

    private func load(_ address: URL, captions: Bool) async throws -> AVPlayerItem {
        let item = AVPlayerItem(url: address)
        item.preferredForwardBufferDuration = Self.firstAhead
        // To the player a stream that still grows is a live one, and it would stop loading those during a pause.
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        if captions, let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
            item.select(group.options.first, in: group)
        }
        try Task.checkCancellation()
        player.replaceCurrentItem(with: item)
        while item.status == .unknown { try await Task.sleep(for: .milliseconds(100)) }
        return item
    }

    /// A new stream of the same file doesn't know its length at first.
    private func show(_ state: StreamAPI.Playback) {
        var state = state
        if state.duration == nil { state.duration = stream?.duration }
        if state.skips == nil { state.skips = stream?.skips }
        stream = state
    }

    /// Asks once. A new stream of the same file has the same parts.
    private func findParts() {
        let marked = stream?.skips ?? []
        if parts.isEmpty { parts = marked }
        guard asking == nil, let show = selection.file.show ?? selection.show?.id, let episode = selection.file.episode,
              let duration, !Set(marked.map(\.kind)).isSuperset(of: [.opening, .ending]) else { return }
        asking = Task { [weak self] in
            // The ending is still far away, so a service that is busy now gets another chance.
            for pause in [0, 30, 120, 300] {
                try? await Task.sleep(for: .seconds(pause))
                if Task.isCancelled { return }
                guard let found = try? await SkipTimes.find(show: show, episode: episode, length: duration) else { continue }
                if !Task.isCancelled { self?.parts = SkipPart.merge(marked, found) }
                return
            }
        }
    }

    /// Notices when the stream breaks, and keeps the server from tidying it away during a long pause.
    private func watch(_ item: AVPlayerItem, _ id: String) async throws {
        var ticks = 0
        while true {
            try await Task.sleep(for: .seconds(1))
            if !isLost { loadAhead(item) }
            ticks += 1
            if ticks % 45 == 0 {
                do {
                    let state: StreamAPI.Playback = try await selection.api.call("play/" + id)
                    if state.status == "failed" { isLost = true }
                } catch let error as StreamAPI.Failure where error.isGone { isLost = true } catch {}
                try Task.checkCancellation()
            }
            guard item.status == .failed || isLost else { continue }
            lost()
            // While it is paused, there is time until Play is tapped.
            if isPlaying {
                // Not over and over, if the new stream breaks at once too.
                if Date().timeIntervalSince(readyAt) > 20 { return open() }
                return fail(item.error?.localizedDescription ?? "Playback stopped. Check the download and try again.")
            }
        }
    }

    private func lost() {
        // Breaking stops the player too, and that is no reason to leave it stopped.
        if !isLost, Date().timeIntervalSince(stoppedAt) < 2 { isPlaying = true }
        isLost = true
    }

    private func fail(_ text: String) {
        reason = text
        isReady = false
        player.pause()
        showNowPlaying()
        letSleep()
    }

    /// Without sound, iPadOS would stop the app in the background before the new stream is there.
    private func stayAwake() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.letSleep() }
        }
    }

    private func letSleep() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    // MARK: Controls

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        isPlaying = true
        stoppedAt = .distantPast
        if reason != nil || isLost { return open() }
        guard isReady else { return }
        if isOver { return seek(to: 0) }
        start()
        showNowPlaying()
    }

    private func start() {
        player.defaultRate = rate
        player.play()
    }

    func pause() {
        isPlaying = false
        stoppedAt = .distantPast
        player.pause()
        showNowPlaying()
    }

    func setRate(_ rate: Float) {
        self.rate = rate
        if isReady, isPlaying { player.rate = rate }
        showNowPlaying()
    }

    /// Whether there is anything to jump in yet.
    var canSeek: Bool { isReady || stream?.start != nil }

    func skip(_ seconds: Double) { seek(to: time + seconds) }

    func seek(to target: Double) {
        // While nothing is here, it can only begin somewhere else.
        guard canSeek else { return }
        let canReopen = stream?.start != nil
        isOver = false
        switch isReady ? Self.move(to: target, base: base, reach: reach, duration: duration, canReopen: canReopen)
            : .reopen(Self.clamp(target, duration)) {
        case .within(let target):
            time = target
            isSeeking = true
            let item = player.currentItem
            player.seek(to: local(target), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                Task { @MainActor in
                    guard let self, finished, self.isReady, self.player.currentItem === item else { return }
                    self.isSeeking = false
                    if self.isPlaying { self.start() }
                    self.showNowPlaying()
                }
            }
        case .reopen(let target):
            work?.cancel()
            stayAwake()
            isReady = false
            player.pause()
            player.currentItem?.cancelPendingSeeks()
            reason = nil
            time = target
            showNowPlaying()
            // Taps in a row ask the server only once.
            work = Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { open(at: target) }
            }
        }
    }

    nonisolated static func clamp(_ target: Double, _ duration: Double?) -> Double {
        min(max(0, target), max(0, (duration ?? .infinity) - 3))
    }

    /// Where a jump goes. A little past what is here isn't worth a new stream, since more arrives all the time.
    nonisolated static func move(to target: Double, base: Double, reach: Double, duration: Double?, canReopen: Bool) -> Move {
        let target = clamp(target, duration)
        if target >= base, target <= reach { return .within(target) }
        if canReopen, target < base || target > reach + 5 { return .reopen(target) }
        return .within(min(max(target, base), max(base, reach)))
    }

    /// Both begin a new stream, at the place where it was.
    func chooseAudio(_ id: Int) { audio = id; open() }
    func chooseCaptions(_ id: Int?) { captions = id ?? -1; open() }

    private func local(_ time: Double) -> CMTime { CMTime(seconds: max(0, time - base), preferredTimescale: 600) }

    // MARK: What the player says

    private func advanced(to seconds: Double) {
        guard isReady, !isSeeking, seconds.isFinite else { return }
        time = min(base + seconds, duration ?? .infinity)
        // After a jump the old part mustn't stay on the bar until the next look.
        if let loaded = buffered, !loaded.contains(time) { buffered = player.currentItem.flatMap(self.loaded) }
    }

    private func statusChanged() {
        isWaiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        guard isReady else { return }
        // It can also be paused from outside: in the floating window, by unplugging headphones, by a call.
        if player.timeControlStatus != .paused {
            isPlaying = true
            isOver = false
        } else if isPlaying, !isLost, player.currentItem?.status == .readyToPlay {
            isPlaying = false
            stoppedAt = Date()
        }
        showNowPlaying()
        guard player.timeControlStatus == .playing, !hasStarted else { return }
        hasStarted = true
        didStart()
    }

    @objc private func ended(_ notification: Notification) {
        guard notification.object as? AVPlayerItem === player.currentItem, player.currentItem != nil else { return }
        isPlaying = false
        isOver = true
        showNowPlaying()
    }

    @objc private func broke(_ notification: Notification) {
        guard notification.object as? AVPlayerItem === player.currentItem, player.currentItem != nil else { return }
        lost()
    }

    // MARK: Picture in picture

    var canFloat: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func attach(_ layer: AVPlayerLayer) {
        layer.player = player
        guard pip?.playerLayer !== layer else { return }
        pip = AVPictureInPictureController(playerLayer: layer)
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = true
    }

    func toggleFloating() { isFloating ? pip?.stopPictureInPicture() : pip?.startPictureInPicture() }

    // MARK: Lock screen, headphones and Control Centre

    private func addCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (StreamPlayback, MPRemoteCommandEvent) -> Void) {
            commands.append((command, command.addTarget { [weak self] event in
                Task { @MainActor in if let self { action(self, event) } }
                return .success
            }))
        }
        add(center.playCommand) { playback, _ in playback.play() }
        add(center.pauseCommand) { playback, _ in playback.pause() }
        add(center.togglePlayPauseCommand) { playback, _ in playback.toggle() }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        add(center.skipForwardCommand) { playback, _ in playback.skip(10) }
        add(center.skipBackwardCommand) { playback, _ in playback.skip(-10) }
        add(center.changePlaybackPositionCommand) { playback, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { playback.seek(to: event.positionTime) }
        }
    }

    /// The lock screen counts on by itself from what it is told here, so it has to hear whenever the picture stands still.
    private func showNowPlaying() {
        guard !isClosed else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: selection.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
            MPNowPlayingInfoPropertyPlaybackRate: isReady && player.timeControlStatus == .playing ? rate : 0
        ]
        if let duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 754 seconds as 12:34, with hours only where there are some.
    nonisolated static func clock(_ seconds: Double) -> String {
        let seconds = seconds.isFinite ? Int(max(0, seconds)) : 0
        let rest = String(format: "%02d", seconds % 60)
        return seconds < 3600 ? "\(seconds / 60):\(rest)" : "\(seconds / 3600):\(String(format: "%02d", seconds / 60 % 60)):\(rest)"
    }
}

extension StreamPlayback: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in isFloating = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in isFloating = false }
    }
}
