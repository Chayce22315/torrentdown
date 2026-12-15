import SwiftUI
import UniformTypeIdentifiers
import TorrentdownCore

struct DownloadsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    @State private var showingMagnetPrompt = false
    @State private var showingFileImporter = false
    @State private var pendingRemoval: TransferRecord?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Downloads")
                .toolbar { toolbar }
                .navigationDestination(for: UUID.self) { id in
                    TransferDetailView(recordID: id)
                }
                .sheet(isPresented: $showingMagnetPrompt) {
                    MagnetEntrySheet()
                }
                .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.bitTorrent],
                              allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        state.importTorrentFile(at: url)
                    } else if case .failure(let error) = result {
                        state.alert = AppAlert(title: "Couldn't open file", message: error.localizedDescription)
                    }
                }
                .removeTransferDialog(record: $pendingRemoval)
        }
    }

    @ViewBuilder
    private var content: some View {
        let records = state.sortedRecords
        if records.isEmpty {
            VStack {
                EngineStatusBanner().padding()
                EmptyStateView(title: "No Transfers", systemImage: "arrow.down.circle",
                               message: "Add a magnet link or open a .torrent file to start downloading.",
                               actionTitle: "Add Torrent") { showingMagnetPrompt = true }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if theme.usesCustomBackground { theme.background.ignoresSafeArea() }
            }
        } else {
            List {
                Section {
                    EngineStatusBanner()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                .listSectionSpacing(.compact)

                Section {
                    ForEach(records) { record in
                        NavigationLink(value: record.id) {
                            TransferCardView(record: record)
                        }
                        .themedRow(theme)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { pendingRemoval = record } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) { pauseResumeButton(record) }
                        .contextMenu { contextMenu(record) }
                    }
                    .onMove(perform: moveHandler(records))
                } header: {
                    HStack {
                        Text("\(records.count) transfer\(records.count == 1 ? "" : "s")")
                        Spacer()
                        SpeedSummary(down: state.totalDownloadRate, up: state.totalUploadRate)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.defaultMinListRowHeight, theme.isCompact ? 36 : 44)
            .themedBackground()
        }
    }

    private func moveHandler(_ records: [TransferRecord]) -> ((IndexSet, Int) -> Void)? {
        guard state.settings.sortMode == .manual else { return nil }
        return { source, destination in
            state.move(visible: records, fromOffsets: source, toOffset: destination)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker("Sort By", selection: $state.settings.sortMode) {
                    ForEach(TransferSortMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                if state.settings.sortMode != .manual {
                    Picker("Order", selection: $state.settings.sortAscending) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
        }
        if state.settings.sortMode == .manual && !state.records.isEmpty {
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { showingMagnetPrompt = true } label: {
                    Label("Magnet Link", systemImage: "link")
                }
                Button { showingFileImporter = true } label: {
                    Label("Torrent File", systemImage: "doc")
                }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .accessibilityLabel("Add torrent")
        }
    }

    @ViewBuilder
    private func pauseResumeButton(_ record: TransferRecord) -> some View {
        switch record.intent {
        case .active, .queued:
            Button { state.pause(record.id) } label: {
                Label(record.isComplete ? "Stop Seeding" : "Pause", systemImage: "pause.fill")
            }
            .tint(.orange)
        case .paused, .seedingStopped:
            Button { state.resume(record.id) } label: {
                Label(record.isComplete ? "Seed" : "Resume", systemImage: "play.fill")
            }
            .tint(.green)
        case .awaitingSelection:
            Button { state.pendingImport = .chooseFiles(recordID: record.id) } label: {
                Label("Choose Files", systemImage: "checklist")
            }
            .tint(.blue)
        }
    }

    @ViewBuilder
    private func contextMenu(_ record: TransferRecord) -> some View {
        pauseResumeButton(record)
        if record.intent == .queued || record.intent == .paused, !record.isComplete {
            Button { state.forceStart(record.id) } label: {
                Label("Start Now", systemImage: "bolt.fill")
            }
        }
        Button(role: .destructive) { pendingRemoval = record } label: {
            Label("Remove…", systemImage: "trash")
        }
    }
}

struct TransferCardView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let record: TransferRecord

    var body: some View {
        let display = state.displayState(for: record)
        let snapshot = state.snapshot(for: record)
        let progress = snapshot?.progress ?? record.lastKnownProgress

        VStack(alignment: .leading, spacing: theme.rowSpacing) {
            Text(record.name)
                .font(theme.isCompact ? .subheadline.weight(.semibold) : .headline)
                .foregroundStyle(theme.text)
                .lineLimit(theme.isCompact ? 1 : 2)
            TransferProgressBar(progress: progress, tint: display.tint == .secondary ? theme.accent : display.tint)
            HStack(spacing: 8) {
                StatusBadge(state: display)
                Spacer(minLength: 4)
                Text(Format.percent(progress))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
            if display.isActive, let snapshot {
                HStack {
                    SpeedSummary(down: snapshot.downloadRate, up: snapshot.uploadRate)
                    Spacer()
                    if !theme.isCompact, let eta = snapshot.estimatedTimeRemaining, display == .downloading {
                        Text("\(Format.duration(eta)) left")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.secondaryText)
                    }
                }
            }
            if case .error(let message) = display {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, theme.isCompact ? 2 : 6)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Confirmation that distinguishes removing the record from deleting downloaded files.
    func removeTransferDialog(record: Binding<TransferRecord?>, onRemoved: (() -> Void)? = nil) -> some View {
        modifier(RemoveTransferDialog(record: record, onRemoved: onRemoved))
    }
}

private struct RemoveTransferDialog: ViewModifier {
    @EnvironmentObject private var state: AppState
    @Binding var record: TransferRecord?
    let onRemoved: (() -> Void)?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Remove \"\(record?.name ?? "transfer")\"?",
            isPresented: Binding(get: { record != nil }, set: { if !$0 { record = nil } }),
            titleVisibility: .visible,
            presenting: record
        ) { r in
            Button("Remove Transfer Only") {
                state.remove(r.id, deleteData: false)
                onRemoved?()
            }
            Button("Remove and Delete Files", role: .destructive) {
                state.remove(r.id, deleteData: true)
                onRemoved?()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("\"Remove Transfer Only\" keeps downloaded files in Files › Downloads. \"Remove and Delete Files\" permanently deletes them.")
        }
    }
}
