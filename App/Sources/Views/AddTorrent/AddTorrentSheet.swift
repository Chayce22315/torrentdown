import SwiftUI
import UIKit
import TorrentdownCore

/// Prompt for pasting or typing a magnet link.
struct MagnetEntrySheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        FloatingOrb(systemImage: "link", colors: theme.gradientColors, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Paste a magnet link").font(.headline)
                            Text("Its metadata and file list come from peers.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("magnet:?xt=urn:btih:…", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                        .focused($focused)
                        .onChange(of: text) { _, _ in error = nil }
                    // PasteButton reads the clipboard only when tapped, without iOS's paste prompt.
                    PasteButton(payloadType: String.self) { strings in
                        guard let first = strings.first else { return }
                        DispatchQueue.main.async {
                            text = first.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .labelStyle(.titleAndIcon)
                } header: {
                    Text("Magnet Link")
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("Only validated trackers from the link are used. Nothing is contacted until you add the torrent.")
                    }
                }
                .themedRow(theme)
            }
            .themedBackground()
            .navigationTitle("Add Magnet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") { submit() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        do {
            let link = try MagnetLink.parse(text)
            dismiss()
            // Present the add flow after this sheet is gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                state.pendingImport = .magnet(link)
            }
        } catch let e as MagnetLink.ParseError {
            error = e.localizedReason
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The add flow: shows metadata, lets the user choose files, then starts/queues the torrent.
struct AddTorrentSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    let item: PendingImport

    @State private var recordID: UUID?
    @State private var preview: TorrentPreview?
    @State private var torrentData: Data?
    @State private var selected: Set<Int> = []
    @State private var mode: StartMode = .now
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var confirmed = false

    var body: some View {
        NavigationStack {
            Group {
                if let preview {
                    selectionForm(preview)
                } else if let errorMessage {
                    EmptyStateView(title: "Can't Add Torrent", systemImage: "exclamationmark.triangle", message: errorMessage)
                } else {
                    metadataWaitingView
                }
            }
            .themedBackground()
            .navigationTitle("Add Torrent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .now ? "Start" : "Add") { confirm() }
                        .disabled(preview == nil || selected.isEmpty || isWorking)
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
        .task { await start() }
        .onReceive(state.$snapshots) { _ in loadMetadataIfReady() }
    }

    // MARK: - Views

    private var metadataWaitingView: some View {
        VStack(spacing: 16) {
            ZStack {
                PulseRings(colors: theme.gradientColors, count: 4)
                    .frame(width: 180, height: 180)
                FloatingOrb(systemImage: "magnifyingglass", colors: theme.gradientColors, size: 76)
            }
            .padding(.bottom, 4)
            Text("Fetching metadata…").font(.title3.weight(.semibold))
            if let id = recordID, let record = state.record(id: id) {
                Text(record.name).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                let display = state.displayState(for: record)
                StatusBadge(state: display)
                if let snap = state.snapshot(for: record) {
                    Text("Connected to \(snap.peers) peer\(snap.peers == 1 ? "" : "s")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text("Magnet links don't include the file list. torrentdown is asking peers for it; this needs at least one reachable peer and can take a while. You can close this sheet and choose files later from Downloads.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("Close and Continue in Background") { dismiss() }
                .buttonStyle(GradientButtonStyle(colors: theme.gradientColors))
                .disabled(recordID == nil)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func selectionForm(_ preview: TorrentPreview) -> some View {
        let files = preview.visibleFiles
        let selectedSize = files.filter { selected.contains($0.index) }.reduce(Int64(0)) { $0 + $1.size }
        return Form {
            Section {
                HStack(spacing: 14) {
                    ProgressRing(progress: files.isEmpty ? 0 : Double(selected.count) / Double(files.count),
                                 colors: theme.gradientColors, lineWidth: 6)
                        .overlay {
                            Text("\(selected.count)")
                                .font(.headline.monospacedDigit())
                                .contentTransition(.numericText())
                        }
                        .frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preview.name).font(.headline).lineLimit(2)
                        Text("\(Format.bytes(selectedSize)) selected of \(Format.bytes(preview.totalSize))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(theme.horizontalGradient)
                            .contentTransition(.numericText())
                    }
                }
                .padding(.vertical, 4)
                .animation(.snappy, value: selected)
            }
            .themedRow(theme)

            Section("Torrent") {
                LabeledContent("Name", value: preview.name)
                LabeledContent("Size", value: Format.bytes(preview.totalSize))
                LabeledContent("Files", value: "\(files.count)")
                if preview.isPrivate {
                    Label("Private torrent: only its own trackers are used; DHT and peer exchange are disabled by the engine.",
                          systemImage: "lock.shield")
                        .font(.footnote)
                }
                if let comment = preview.comment, !comment.isEmpty {
                    LabeledContent("Comment", value: comment)
                }
                if let date = preview.creationDate {
                    LabeledContent("Created", value: date.formatted(date: .abbreviated, time: .omitted))
                }
                LabeledContent("Info Hash") {
                    Text(preview.infoHashKey).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            .themedRow(theme)

            Section {
                Picker("When Added", selection: $mode) {
                    ForEach(StartMode.allCases) { Text($0.title).tag($0) }
                }
                if let free = state.storage.availableCapacity {
                    LabeledContent("Free Space", value: Format.bytes(free))
                    if selectedSize > free {
                        Label("Not enough free space for the selected files.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                }
            } footer: {
                Text("Start Now ignores the active-download limit. Add to Queue starts it when a slot is free.")
            }
            .themedRow(theme)

            Section {
                ForEach(files) { file in
                    Button {
                        toggle(file.index)
                    } label: {
                        HStack(alignment: .top) {
                            Image(systemName: selected.contains(file.index) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected.contains(file.index)
                                                 ? AnyShapeStyle(theme.gradient) : AnyShapeStyle(Color.secondary))
                                .contentTransition(.symbolEffect(.replace))
                                .symbolEffect(.bounce, value: selected.contains(file.index))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).foregroundStyle(.primary).lineLimit(2)
                                Text(directory(of: file.path, root: preview.name))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(Format.bytes(file.size)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityAddTraits(selected.contains(file.index) ? .isSelected : [])
                }
                .themedRow(theme)
            } header: {
                HStack {
                    Text("Files (\(selected.count) of \(files.count), \(Format.bytes(selectedSize)))")
                    Spacer()
                    Button(selected.count == files.count ? "None" : "All") {
                        withAnimation(.snappy) {
                            selected = selected.count == files.count ? [] : Set(files.map(\.index))
                        }
                    }
                    .font(.caption.bold())
                    .textCase(nil)
                }
            }

            if !preview.trackers.isEmpty || !preview.rejectedTrackers.isEmpty {
                Section {
                    ForEach(preview.trackers, id: \.self) { Text($0).font(.caption.monospaced()).lineLimit(1) }
                    ForEach(preview.rejectedTrackers, id: \.self) { t in
                        Label(t, systemImage: "xmark.circle").font(.caption.monospaced()).foregroundStyle(.red).lineLimit(1)
                    }
                } header: {
                    Text("Trackers")
                } footer: {
                    if !preview.rejectedTrackers.isEmpty {
                        Text("Rejected trackers failed validation and will not be contacted.")
                    }
                }
                .themedRow(theme)
            }
        }
    }

    private func directory(of path: String, root: String) -> String {
        var parts = path.split(separator: "/").map(String.init)
        if !parts.isEmpty { parts.removeLast() }
        return parts.isEmpty ? root : parts.joined(separator: " › ")
    }

    private func toggle(_ index: Int) {
        withAnimation(.snappy) {
            if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
        }
    }

    // MARK: - Flow

    private func start() async {
        switch item {
        case .torrentFile(let data, let preview):
            torrentData = data
            apply(preview)
            if !state.engineRunning { errorMessage = state.engineMessage ?? "The torrent engine is not running." }
        case .magnet(let link):
            guard recordID == nil else { return }
            do {
                recordID = try state.addMagnet(link)
                loadMetadataIfReady()
            } catch {
                errorMessage = error.localizedDescription
            }
        case .chooseFiles(let id):
            recordID = id
            loadMetadataIfReady()
        }
    }

    private func apply(_ preview: TorrentPreview) {
        self.preview = preview
        if selected.isEmpty { selected = Set(preview.visibleFiles.map(\.index)) }
    }

    private func loadMetadataIfReady() {
        guard preview == nil, let id = recordID, let metadata = state.metadataPreview(for: id) else { return }
        apply(metadata)
    }

    private func confirm() {
        guard let preview else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            if let recordID {
                try state.confirmSelection(recordID: recordID, preview: preview, selected: selected, mode: mode)
            } else if let torrentData {
                try state.addTorrentFile(data: torrentData, preview: preview, selected: selected, mode: mode)
            }
            confirmed = true
            dismiss()
        } catch {
            state.alert = AppAlert(title: "Couldn't add torrent", message: error.localizedDescription)
        }
    }

    private func cancel() {
        if !confirmed, case .magnet = item, let recordID {
            state.cancelPendingAdd(recordID: recordID)
        }
        dismiss()
    }
}
