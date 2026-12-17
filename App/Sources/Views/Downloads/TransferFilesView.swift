import SwiftUI
import QuickLook
import TorrentdownCore

/// Per-file progress and selection for a transfer.
struct TransferFilesView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let recordID: UUID

    @State private var files: [EngineFile] = []
    @State private var loaded = false
    @State private var previewURL: URL?

    var body: some View {
        List {
            if !loaded {
                HStack { Spacer(); ProgressView().tint(theme.accent); Spacer() }
                    .listRowBackground(Color.clear)
            } else if files.isEmpty {
                EmptyStateView(title: "No File List Yet", systemImage: "doc.questionmark",
                               message: state.engineRunning
                                   ? "The file list appears once the torrent's metadata has been downloaded."
                                   : "The engine is not running, so the file list is unavailable.")
            } else {
                Section {
                    ForEach(files.filter { !$0.isPadding }) { file in
                        row(file)
                    }
                } header: {
                    let visible = files.filter { !$0.isPadding }
                    let total = visible.reduce(Int64(0)) { $0 + $1.size }
                    let done = visible.reduce(Int64(0)) { $0 + $1.downloaded }
                    VStack(alignment: .leading, spacing: 8) {
                        GradientProgressBar(progress: total > 0 ? Double(done) / Double(total) : 0,
                                            colors: theme.gradientColors, height: 6)
                            .animation(.smooth, value: done)
                        Text("\(visible.filter(\.isSelected).count) of \(visible.count) selected")
                    }
                    .textCase(nil)
                } footer: {
                    Text("Turning a file off stops downloading it. Data already downloaded stays on disk.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Files")
        .toolbar {
            if !files.isEmpty {
                Menu {
                    Button("Download All") { setAll(true) }
                    Button("Download None") { setAll(false) }
                } label: {
                    Image(systemName: "checklist")
                }
                .accessibilityLabel("Select files")
            }
        }
        .quickLookPreview($previewURL)
        .task {
            while !Task.isCancelled {
                files = await state.files(for: recordID)
                loaded = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func row(_ file: EngineFile) -> some View {
        let kind = FileKind(url: URL(fileURLWithPath: file.name))
        let complete = file.progress >= 1
        return HStack(alignment: .center, spacing: 12) {
            IconTile(systemImage: complete ? "checkmark" : kind.symbol,
                     colors: complete ? Palette.upload : kind.colors, size: 34)
                .opacity(file.isSelected ? 1 : 0.45)
                .animation(.snappy, value: complete)
            Toggle(isOn: Binding(get: { file.isSelected }, set: { setSelected(file, $0) })) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(file.name).lineLimit(2)
                    GradientProgressBar(progress: file.progress,
                                        colors: complete ? Palette.upload : theme.gradientColors,
                                        height: 5)
                    Text("\(Format.bytes(file.downloaded)) of \(Format.bytes(file.size))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .tint(theme.accent)
        }
        .contextMenu {
            if file.progress >= 1, let url = fileURL(file) {
                Button { previewURL = url } label: { Label("Quick Look", systemImage: "eye") }
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
        .themedRow(theme)
        .accessibilityValue("\(Format.percent(file.progress)) downloaded")
    }

    private func fileURL(_ file: EngineFile) -> URL? {
        guard let record = state.record(id: recordID),
              let base = state.storage.absoluteURL(forRelative: record.savePathRelative),
              let url = PathSanitizer.resolve(relative: file.path, against: base),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func setSelected(_ file: EngineFile, _ on: Bool) {
        var priorities = currentPriorities()
        guard file.index < priorities.count else { return }
        priorities[file.index] = on ? FilePriority.normal : FilePriority.skip
        apply(priorities)
    }

    private func setAll(_ on: Bool) {
        var priorities = currentPriorities()
        for f in files where !f.isPadding && f.index < priorities.count {
            priorities[f.index] = on ? FilePriority.normal : FilePriority.skip
        }
        apply(priorities)
    }

    private func currentPriorities() -> [Int] {
        let count = (files.map(\.index).max() ?? -1) + 1
        var p = [Int](repeating: 0, count: count)
        for f in files where f.index < count { p[f.index] = f.isPadding ? 0 : f.priority }
        return p
    }

    private func apply(_ priorities: [Int]) {
        state.setFilePriorities(recordID, priorities: priorities)
        files = files.map {
            EngineFile(index: $0.index, path: $0.path, size: $0.size, downloaded: $0.downloaded,
                       priority: $0.index < priorities.count ? priorities[$0.index] : $0.priority, isPadding: $0.isPadding)
        }
    }
}

struct TrackersView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let recordID: UUID

    @State private var trackers: [TrackerStatus] = []
    @State private var newTracker = ""
    @State private var rejection: String?

    var body: some View {
        List {
            Section {
                if trackers.isEmpty {
                    Text(state.engineRunning ? "This torrent has no trackers. Peers can still be found through DHT if it is enabled and the torrent is not private."
                                             : "The engine is not running.")
                        .foregroundStyle(.secondary)
                }
                ForEach(trackers) { tracker in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(tracker.state))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .symbolEffect(.pulse, options: .repeating, isActive: tracker.state == .updating)
                            .frame(width: 32, height: 32)
                            .background(LinearGradient(colors: colors(tracker.state),
                                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tracker.url).font(.callout.monospaced()).lineLimit(2).textSelection(.enabled)
                            HStack(spacing: 6) {
                                Text(label(tracker.state))
                                    .font(.caption.bold())
                                    .foregroundStyle(colors(tracker.state)[0])
                                if let seeds = tracker.seeds, let peers = tracker.peers {
                                    Text("· \(seeds) seeds, \(peers) peers").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if let message = tracker.message, !message.isEmpty {
                                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                    }
                    .themedRow(theme)
                }
                .onDelete { offsets in
                    let remaining = trackers.enumerated().filter { !offsets.contains($0.offset) }.map(\.element.url)
                    state.setTrackers(recordID, urls: remaining)
                    trackers.remove(atOffsets: offsets)
                }
            } header: {
                Text("Trackers")
            } footer: {
                if state.record(id: recordID)?.isPrivate == true {
                    Text("This is a private torrent. Adding public trackers can get your account on the private tracker banned.")
                }
            }

            Section {
                HStack {
                    TextField("udp://tracker.example.org:6969/announce", text: $newTracker)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.callout.monospaced())
                    Button("Add") { addTracker() }
                        .disabled(newTracker.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let rejection {
                    Text(rejection).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Add Tracker")
            } footer: {
                Text("Only http, https and udp trackers on public hosts are accepted.")
            }
            .themedRow(theme)

            Section {
                Button {
                    state.reannounce(recordID)
                } label: {
                    Label {
                        Text("Announce Now")
                    } icon: {
                        IconTile(systemImage: "dot.radiowaves.left.and.right", colors: theme.gradientColors, size: 28)
                    }
                }
                .disabled(!state.engineRunning)
            }
            .themedRow(theme)
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Trackers")
        .toolbar { EditButton() }
        .task {
            while !Task.isCancelled {
                trackers = await state.trackers(for: recordID)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func addTracker() {
        switch TrackerValidator.validate(newTracker) {
        case .success(let url):
            let urls = trackers.map(\.url) + [url]
            let rejected = state.setTrackers(recordID, urls: urls)
            rejection = rejected.isEmpty ? nil : "Rejected: \(rejected.joined(separator: ", "))"
            newTracker = ""
            Task { trackers = await state.trackers(for: recordID) }
        case .failure(let reason):
            rejection = reason.localizedReason
        }
    }

    private func icon(_ s: TrackerStatus.State) -> String {
        switch s {
        case .working: return "checkmark.circle.fill"
        case .updating: return "arrow.triangle.2.circlepath"
        case .error: return "xmark.circle.fill"
        case .notContacted: return "circle.dashed"
        }
    }

    private func colors(_ s: TrackerStatus.State) -> [Color] {
        switch s {
        case .working: return Palette.upload
        case .updating: return Palette.download
        case .error: return Palette.danger
        case .notContacted: return Palette.neutral
        }
    }

    private func label(_ s: TrackerStatus.State) -> String {
        switch s {
        case .working: return "Working"
        case .updating: return "Announcing"
        case .error: return "Error"
        case .notContacted: return "Not contacted"
        }
    }
}
