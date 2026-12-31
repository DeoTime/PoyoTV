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

struct EpisodePlayer: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    let entry: Library.Watched
    @State private var connection = StreamAPI.saved()
    @State private var selection: StreamSelection?
    @State private var problem: String?
    @State private var attempt = 0

    private var title: String {
        entry.show.format == "MOVIE" ? entry.show.name : "\(entry.show.name) · Episode \(entry.episode)"
    }

    var body: some View {
        Group {
            if let selection {
                StreamPlayer(selection: selection) {
                    library.note(entry.show, episode: entry.episode)
                }
            } else {
                VStack(spacing: 16) {
                    HStack {
                        Button("Close") { dismiss() }
                        Spacer()
                        Text(title).font(.headline).lineLimit(1)
                        Spacer()
                    }.padding()
                    if let connection {
                        VStack(spacing: 18) {
                            Poster(show: entry.show).frame(width: 168)
                            if let problem {
                                Text(problem).multilineTextAlignment(.center).frame(maxWidth: 500)
                                Button("Try Again") { attempt += 1 }.buttonStyle(.borderedProminent)
                            } else {
                                ProgressView().controlSize(.large)
                                Text(entry.show.format == "MOVIE" ? "Finding your movie…" : "Finding episode \(entry.episode)…")
                                    .font(.title2.bold())
                                Text("Playback will start as soon as there's enough video.").foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .task(id: attempt) { await open(connection) }
                    } else {
                        StreamPairing(connection: $connection)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.preferredColorScheme(.dark).tint(.pink)
    }

    private func open(_ connection: StreamAPI.Connection) async {
        problem = nil
        let api = StreamAPI(connection: connection)
        do {
            let result = try await api.episode(show: entry.show.id, number: entry.episode)
            try Task.checkCancellation()
            selection = StreamSelection(api: api, release: result.id, file: result.file, title: title)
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
        .fullScreenCover(item: $playing) { item in
            StreamPlayer(selection: item) {
                if let id = item.file.show, let episode = item.file.episode, let show = library.show(id) {
                    library.note(show, episode: episode)
                }
            }
        }
        .task(id: downloads && connection != nil) {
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
        if (error as? StreamAPI.Failure)?.expired == true { disconnect() }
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
        } catch { failed(error) }
    }

    private func start(_ api: StreamAPI, id: Int, file: StreamAPI.File) {
        perform {
            let _: StreamAPI.Job = try await api.call("jobs", method: "POST", body: ["id": id, "file": file.id])
            playing = StreamSelection(api: api, release: id, file: file, title: file.displayName)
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
