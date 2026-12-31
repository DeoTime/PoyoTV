import SwiftUI

/// A paired server is optional and independent of the website player.
struct Streams: View {
    @EnvironmentObject private var library: Library
    let show: Show?
    let episode: Int?
    @State private var connection = StreamAPI.saved()
    @State private var address = ""
    @State private var code = ""
    @State private var query: String
    @State private var category = "eng"
    @State private var sort = "seeds"
    @State private var trusted = false
    @State private var results: [StreamAPI.Release]?
    @State private var detail: StreamAPI.Detail?
    @State private var shelf: StreamAPI.Shelf?
    @State private var downloads = true
    @State private var busy = false
    @State private var problem: String?
    @State private var removing: StreamAPI.Job?
    @State private var playing: StreamSelection?
    @State private var confirmDisconnect = false

    init(show: Show? = nil, episode: Int? = nil) {
        self.show = show
        self.episode = episode
        _query = State(initialValue: Self.phrase(show?.name ?? "", episode: episode))
        _downloads = State(initialValue: show == nil)
    }

    static func phrase(_ name: String, episode: Int?) -> String {
        guard let episode else { return name }
        return name + String(format: " %02d", episode)
    }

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
                let api = StreamAPI(connection: connection)
                if let detail { fileList(detail, api: api) }
                else { connected(api) }
            } else { pairing }
        }
        .navigationTitle(detail == nil ? "Streams" : "Choose a video")
        .navigationBarTitleDisplayMode(.inline)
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
        } message: { job in Text("This deletes all downloaded files for \(job.title) from your server.") }
        .fullScreenCover(item: $playing) { item in
            StreamPlayer(selection: item) {
                if let show, let episode, item.fromShow { library.note(show, episode: episode) }
            }
        }
        .task(id: connection) {
            guard let connection else { return }
            let api = StreamAPI(connection: connection)
            if show != nil, results == nil, detail == nil { await search(api) }
            while !Task.isCancelled {
                if !busy, playing == nil, detail == nil, downloads { await refresh(api) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var pairing: some View {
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
                Button("Connect") {
                    perform {
                        let paired = try await StreamAPI.pair(address, code: code)
                        address = ""; code = ""
                        if !StreamAPI.save(paired) { problem = "This iPad could not save the key. Pair again after closing the app." }
                        connection = paired
                    }
                }.buttonStyle(.borderedProminent).disabled(busy || address.isEmpty)
            }
            .frame(maxWidth: 520, alignment: .leading).padding(36).textFieldStyle(.roundedBorder).controlSize(.large)
        }
    }

    private func connected(_ api: StreamAPI) -> some View {
        VStack(spacing: 14) {
            Picker("Streams", selection: $downloads) {
                Text("Search releases").tag(false)
                Text("Downloads").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal).padding(.top)
            if downloads { downloadList(api) } else { releaseSearch(api) }
        }
    }

    private func releaseSearch(_ api: StreamAPI) -> some View {
        VStack(spacing: 12) {
            HStack {
                TextField("Anime title or episode", text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .onSubmit { Task { await search(api) } }
                Button("Search") { Task { await search(api) } }.buttonStyle(.borderedProminent).disabled(busy)
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Picker("Translations", selection: $category) {
                        Text("English").tag("eng"); Text("All anime").tag("all")
                        Text("Raw").tag("raw"); Text("Other languages").tag("non-eng")
                    }
                    Picker("Sort", selection: $sort) {
                        Text("Most seeds").tag("seeds"); Text("Newest").tag("date")
                    }
                    Toggle("Trusted only", isOn: $trusted).toggleStyle(.button)
                }.padding(.horizontal)
            }
            if let show {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(show.searchTitles, id: \.self) { title in
                            Button(title) {
                                query = Self.phrase(title, episode: episode)
                                Task { await search(api) }
                            }
                        }
                        if episode != nil {
                            Button("All episodes") { query = show.name; Task { await search(api) } }
                        }
                    }.buttonStyle(.bordered).padding(.horizontal)
                }
            }
            if let results, !results.isEmpty {
                List(results) { release in
                    Button {
                        perform {
                            let answer: StreamAPI.Detail = try await api.call("releases/\(release.id)")
                            detail = answer
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(release.title).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            HStack {
                                if release.trusted { Image(systemName: "checkmark.seal.fill").foregroundStyle(.mint) }
                                Text(release.size)
                                Label("\(release.seeders) seeds", systemImage: "arrow.up").foregroundStyle(.mint)
                                Text("\(release.leechers) peers")
                                Text(String(release.published.prefix(10)))
                            }.font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    }.buttonStyle(.plain).disabled(busy)
                }.listStyle(.plain)
            } else if busy { Spacer() }
            else if results != nil {
                ContentUnavailableView("No releases found", systemImage: "magnifyingglass", description: Text("Try another title, remove the episode number or broaden the filters."))
            } else {
                ContentUnavailableView("Search Nyaa", systemImage: "magnifyingglass", description: Text("Compare releases, then choose a file to download."))
            }
        }
    }

    private func fileList(_ detail: StreamAPI.Detail, api: StreamAPI) -> some View {
        List {
            Button("Back to releases", systemImage: "chevron.left") { self.detail = nil }
            Section {
                ForEach(detail.files) { file in
                    Button {
                        start(api, id: detail.id, file: file, fromShow: !downloads)
                    } label: {
                        fileRow(file, action: file.selected ? "Play" : "Download & play")
                    }.buttonStyle(.plain).disabled(busy)
                }
            } header: { Text(detail.title).textCase(nil) }
            footer: { Text("Only choose files you have permission to share. qBittorrent uploads to peers while downloading.") }
        }
    }

    private func fileRow(_ file: StreamAPI.File, action: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(.pink)
            VStack(alignment: .leading, spacing: 6) {
                Text(file.leaf).multilineTextAlignment(.leading)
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
                        Button("Find a release", systemImage: "magnifyingglass") { downloads = false }
                    }
                    ForEach(shelf.jobs) { job in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(job.title).font(.headline)
                                Spacer()
                                Menu {
                                    Button(job.paused ? "Resume" : "Pause") { update(api, job: job, action: job.paused ? "resume" : "pause") }
                                    Button("All files") {
                                        perform { detail = try await api.call("releases/\(job.id)") as StreamAPI.Detail }
                                    }
                                    Button("Remove Download", role: .destructive) { removing = job }
                                } label: { Image(systemName: "ellipsis.circle").font(.title2).padding(6) }
                                .accessibilityLabel("Download options")
                            }
                            Text("\(job.progress.formatted(.percent.precision(.fractionLength(1)))) · \(job.activity) · \(job.seeds) seeds")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ForEach(job.files.filter(\.selected)) { file in
                                Button { start(api, id: job.id, file: file, fromShow: false) } label: {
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
        connection = nil; detail = nil; shelf = nil; results = nil
    }

    private func search(_ api: StreamAPI) async {
        let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !title.isEmpty else { return }
        busy = true; results = nil; problem = nil
        defer { busy = false }
        do {
            let found: StreamAPI.Results = try await api.call("search", query: [
                "q": title, "category": category, "sort": sort, "trusted": trusted ? "1" : "0"
            ])
            if !Task.isCancelled { results = found.results }
        } catch { failed(error) }
    }

    private func refresh(_ api: StreamAPI) async {
        do {
            let next: StreamAPI.Shelf = try await api.call("jobs")
            if !Task.isCancelled, connection == api.connection { shelf = next }
        } catch { failed(error) }
    }

    private func start(_ api: StreamAPI, id: Int, file: StreamAPI.File, fromShow: Bool) {
        perform {
            let _: StreamAPI.Job = try await api.call("jobs", method: "POST", body: ["id": id, "file": file.id])
            playing = StreamSelection(api: api, release: id, file: file, fromShow: fromShow)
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
