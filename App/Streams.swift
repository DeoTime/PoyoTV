import SwiftUI

/// The same one-time setup is available in Streams and at first play.
struct StreamPairing: View {
    @Binding var connection: StreamAPI.Connection?
    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "play.rectangle.on.rectangle.fill").font(.system(size: 50)).foregroundStyle(.pink)
                Text("Pair your server").font(.largeTitle.bold())
                Text("Paste a pairing link, or enter the HTTPS address and one-time code from your server.").foregroundStyle(.secondary)
                TextField("https://server.example:8443", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !address.contains("#pair=") {
                    SecureField("One-time code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                }
                if let problem { Text(problem).foregroundStyle(.orange) }
                Button(busy ? "Connecting…" : "Connect") {
                    busy = true
                    problem = nil
                    Task {
                        defer { busy = false }
                        do {
                            let paired = try await StreamAPI.pair(address, code: code)
                            guard StreamAPI.save(paired) else {
                                let _: StreamAPI.Reply? = try? await StreamAPI(connection: paired).call("logout", method: "POST", body: [:])
                                problem = "This iPad could not save the device key. Try a fresh code."
                                return
                            }
                            address = ""
                            code = ""
                            connection = paired
                        } catch { problem = error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent).disabled(busy || address.isEmpty)
                Text("Play starts a download on your server. qBittorrent also uploads to peers. Only play material you have permission to share.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 520, alignment: .leading).padding(36).textFieldStyle(.roundedBorder).controlSize(.large)
        }
    }
}

/// Finds an episode on the server and plays it, with the others of its show in a sidebar.
struct EpisodePlayer: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var show: Show?
    @State private var episode: Int?
    @State private var connection: StreamAPI.Connection?
    @State private var selection: StreamSelection?
    @State private var problem: String?
    @State private var attempt = 0
    /// Beside the picture it stays the way it was left. Over it, it is only there to choose from.
    @AppStorage("shows_episodes") private var showsBeside = false
    @State private var showsOver = false
    private let showID: Int?

    init(entry: Library.Watched, connection: StreamAPI.Connection? = StreamAPI.saved()) {
        _show = State(initialValue: entry.show)
        _episode = State(initialValue: entry.episode)
        _connection = State(initialValue: connection)
        showID = entry.show.id
    }

    /// A file that is already on the server. The show may not be known yet.
    init(selection: StreamSelection) {
        _show = State(initialValue: selection.show)
        _episode = State(initialValue: selection.file.episode)
        _connection = State(initialValue: selection.api.connection)
        _selection = State(initialValue: selection)
        showID = selection.file.show ?? selection.show?.id
    }

    private var isMovie: Bool { show?.format == "MOVIE" }
    private var title: String {
        guard let show else { return selection?.title ?? "" }
        return isMovie ? show.name : "\(show.name) · Episode \(episode ?? 1)"
    }
    private var count: Int { EpisodeSidebar.count(of: show, playing: episode) }
    private var hasEpisodes: Bool { count > 1 && connection != nil }

    var body: some View {
        GeometryReader { space in
            // Beside the picture if that leaves enough of it, and over it otherwise.
            let beside = space.size.width >= 900
            let isOpen = hasEpisodes && (beside ? showsBeside : showsOver)
            HStack(spacing: 0) {
                stage(beside: beside).frame(maxWidth: .infinity, maxHeight: .infinity)
                    // With that, Escape is for the list while it covers the picture.
                    .disabled(isOpen && !beside)
                    .accessibilityHidden(isOpen && !beside)
                if isOpen, beside {
                    sidebar(beside: true).frame(width: 310).transition(.move(edge: .trailing))
                }
            }
            .overlay(alignment: .trailing) {
                if isOpen, !beside {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle())
                            .onTapGesture { showsOver = false }.accessibilityHidden(true)
                        sidebar(beside: false).frame(width: min(310, space.size.width * 0.84))
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.22), value: isOpen)
            .onChange(of: beside) { showsOver = false }
        }
        .background { Color.black.ignoresSafeArea() }
        .preferredColorScheme(.dark).tint(.pink)
        .task {
            // What was saved with the show can be from weeks ago, and more is out since.
            guard let showID, !isMovie, let latest = try? await AniList.show(showID).show else { return }
            show = latest
        }
    }

    @ViewBuilder private func sidebar(beside: Bool) -> some View {
        if let show {
            EpisodeSidebar(show: show, count: count, current: episode, played: library.played(show.id),
                           covers: !beside, choose: { number in
                showsOver = false
                play(number)
            }, mark: { number, played in
                library.setPlayed(played, number, of: show.id)
            }, close: { toggleEpisodes(beside) })
        }
    }

    private func toggleEpisodes(_ beside: Bool) {
        if beside { showsBeside.toggle() } else { showsOver.toggle() }
    }

    private func play(_ number: Int) {
        guard number != episode else { return }
        episode = number
        problem = nil
        selection = nil
        attempt += 1
    }

    @ViewBuilder private func stage(beside: Bool) -> some View {
        if let selection {
            StreamPlayer(selection: selection, listEpisodes: hasEpisodes ? { toggleEpisodes(beside) } : nil) { [episode = self.episode] in
                started(episode)
            }
            .id(selection.id)
        } else if let connection {
            ZStack {
                if let problem {
                    StreamWaiting(show: show, message: "Couldn’t open this title", note: problem,
                                  retry: { attempt += 1 })
                } else {
                    StreamWaiting(show: show,
                                  message: isMovie ? "Finding your movie…" : "Finding episode \(episode ?? 1)…",
                                  note: "Checking original audio and subtitles")
                }
                StreamControls(model: .preparing(title, hasEpisodes: hasEpisodes), held: .constant(nil)) { action in
                    switch action {
                    case .close: dismiss()
                    case .episodes: toggleEpisodes(beside)
                    default: break
                    }
                }
            }
            .statusBarHidden(true)
            .task(id: attempt) { await open(connection) }
        } else {
            VStack {
                HStack {
                    Button("Close") { dismiss() }
                    Spacer()
                }.padding()
                StreamPairing(connection: $connection)
            }
        }
    }

    private func started(_ episode: Int?) {
        guard let episode else { return }
        if let show { library.note(show, episode: episode) } else if let showID { library.setPlayed(true, episode, of: showID) }
    }

    private func open(_ connection: StreamAPI.Connection) async {
        guard let showID else { return }
        problem = nil
        let api = StreamAPI(connection: connection)
        do {
            let result = try await api.episode(show: showID, number: episode ?? 1)
            try Task.checkCancellation()
            selection = StreamSelection(api: api, release: result.id, file: result.file, title: title, show: show)
        } catch {
            guard !Task.isCancelled else { return }
            if (error as? StreamAPI.Failure)?.expired == true {
                StreamAPI.save(nil)
                self.connection = nil
            } else { problem = error.localizedDescription }
        }
    }
}

struct Streams: View {
    @EnvironmentObject private var library: Library
    @State private var connection = StreamAPI.saved()
    @State private var shelf: StreamAPI.Shelf?
    @State private var downloads = false
    @State private var busy = false
    @State private var problem: String?
    @State private var removing: StreamAPI.Job?
    @State private var playing: StreamSelection?
    @State private var confirmDisconnect = false

    var body: some View {
        VStack(spacing: 0) {
            if let problem {
                HStack {
                    Label(problem, systemImage: "exclamationmark.circle")
                    Spacer()
                    Button("Dismiss") { self.problem = nil }
                }.padding().background(.orange.opacity(0.15))
            }
            if busy { ProgressView().progressViewStyle(.linear) }
            if let connection {
                Picker("Streams", selection: $downloads) {
                    Text("Find anime").tag(false)
                    Text("Downloads").tag(true)
                }.pickerStyle(.segmented).padding()
                if downloads {
                    downloadList(StreamAPI(connection: connection))
                } else {
                    SearchScreen()
                }
            } else { StreamPairing(connection: $connection) }
        }
        .navigationTitle("Streams")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { connection = StreamAPI.saved() }
        .toolbar {
            if connection != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let server = connection?.origin.host() { Text(server) }
                        Button("Disconnect This iPad", systemImage: "link.badge.plus", role: .destructive) { confirmDisconnect = true }
                    } label: { Image(systemName: "server.rack") }
                    .accessibilityLabel("Streaming server")
                }
            }
        }
        .confirmationDialog("Disconnect this iPad?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                guard let connection else { return }
                disconnect()
                Task { let _: StreamAPI.Reply? = try? await StreamAPI(connection: connection).call("logout", method: "POST", body: [:]) }
            }
        } message: { Text("Your downloads will continue. To reconnect, use a new pairing code.") }
        .alert("Remove this download?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { job in
            Button("Remove Files", role: .destructive) {
                if let connection { update(StreamAPI(connection: connection), job: job, action: "remove") }
            }
            Button("Cancel", role: .cancel) {}
        } message: { job in Text("This deletes all downloaded files for \(job.displayName) from your server.") }
        .fullScreenCover(item: $playing, onDismiss: { connection = StreamAPI.saved() }) { item in
            EpisodePlayer(selection: item)
        }
        .task(id: downloads ? connection?.token : nil) {
            guard downloads, let connection else { return }
            let api = StreamAPI(connection: connection)
            while !Task.isCancelled {
                if !busy, playing == nil { await refresh(api) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func fileRow(_ file: StreamAPI.File, action: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(.pink)
            VStack(alignment: .leading, spacing: 6) {
                Text(file.displayName).multilineTextAlignment(.leading)
                Text("\(file.formattedSize) · \(action)").font(.caption).foregroundStyle(.secondary)
                if file.selected { ProgressView(value: file.progress) }
            }
            Spacer()
        }.contentShape(Rectangle()).padding(.vertical, 6)
    }

    @ViewBuilder private func downloadList(_ api: StreamAPI) -> some View {
        if let shelf {
            List {
                Section {
                    if shelf.jobs.isEmpty {
                        Button("Find anime", systemImage: "magnifyingglass") { downloads = false }
                    }
                    ForEach(shelf.jobs) { job in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(job.displayName).font(.headline)
                                Spacer()
                                Menu {
                                    Button(job.paused ? "Resume" : "Pause") { update(api, job: job, action: job.paused ? "resume" : "pause") }
                                    Button("Remove Download", role: .destructive) { removing = job }
                                } label: { Image(systemName: "ellipsis.circle").font(.title2).padding(6) }
                                .accessibilityLabel("Download options")
                            }
                            Text("\(job.progress.formatted(.percent.precision(.fractionLength(1)))) · \(job.activity)")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ForEach(job.files.filter(\.selected)) { file in
                                Button { start(api, id: job.id, file: file) } label: {
                                    fileRow(file, action: job.paused ? "Resume & play" : "Play")
                                }.buttonStyle(.plain).disabled(busy)
                            }
                        }.padding(.vertical, 8)
                    }
                } header: {
                    Text(ByteCountFormatter.string(fromByteCount: shelf.free, countStyle: .binary) + " available")
                }
            }.refreshable { await refresh(api) }
        } else if problem == nil { ProgressView().frame(maxHeight: .infinity) }
        else { Button("Retry") { Task { await refresh(api) } }.frame(maxHeight: .infinity) }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; problem = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await work() } catch { failed(error) }
        }
    }

    private func failed(_ error: Error) {
        if Task.isCancelled { return }
        if (error as? StreamAPI.Failure)?.expired == true {
            // The player can have paired again since. Only the key that was refused may go.
            if let newer = StreamAPI.saved(), newer != connection { connection = newer; return }
            disconnect()
        }
        problem = error.localizedDescription
    }

    private func disconnect() {
        StreamAPI.save(nil)
        connection = nil
        shelf = nil
        downloads = false
    }

    private func refresh(_ api: StreamAPI) async {
        do {
            let next: StreamAPI.Shelf = try await api.call("jobs")
            if !Task.isCancelled, connection == api.connection { shelf = next }
        } catch { if connection == api.connection { failed(error) } }
    }

    private func start(_ api: StreamAPI, id: Int, file: StreamAPI.File) {
        perform {
            let _: StreamAPI.Job = try await api.call("jobs", method: "POST", body: ["id": id, "file": file.id])
            playing = StreamSelection(api: api, release: id, file: file, title: file.displayName, show: file.show.flatMap(library.show))
            await refresh(api)
        }
    }

    private func update(_ api: StreamAPI, job: StreamAPI.Job, action: String) {
        perform {
            let _: StreamAPI.Reply = try await api.call("jobs/\(job.id)/\(action)", method: "POST", body: [:])
            await refresh(api)
        }
    }
}
