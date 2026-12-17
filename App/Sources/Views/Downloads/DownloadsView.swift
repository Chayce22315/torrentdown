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
            ScrollView {
                VStack(spacing: 8) {
                    EngineStatusBanner().padding(.horizontal)
                    EmptyStateView(title: "No Transfers", systemImage: "arrow.down.circle",
                                   message: "Add a magnet link or open a .torrent file to start downloading.",
                                   actionTitle: "Add Torrent") { showingMagnetPrompt = true }
                }
                .padding(.top, 24)
            }
            .themedBackground()
        } else {
            List {
                Section {
                    TransfersDashboard()
                        .cardRow()
                    if state.showsStatusBanner {
                        EngineStatusBanner()
                            .cardRow()
                    }
                }
                .listSectionSeparator(.hidden)

                Section {
                    ForEach(records) { record in
                        TransferCardView(record: record)
                            .background {
                                // Invisible link: the card itself is the tap target, without a disclosure chevron.
                                NavigationLink(value: record.id) { EmptyView() }
                                    .opacity(0)
                            }
                            .cardRow()
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { pendingRemoval = record } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading) { pauseResumeButton(record) }
                            .contextMenu { rowMenu(record) }
                    }
                    .onMove(perform: moveHandler(records))
                }
                .listSectionSeparator(.hidden)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, theme.isCompact ? 36 : 44)
            .themedBackground()
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: records.map(\.id))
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
                Label("Add", systemImage: "plus.circle.fill")
                    .symbolRenderingMode(.hierarchical)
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
    private func rowMenu(_ record: TransferRecord) -> some View {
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

extension View {
    /// A list row that floats as its own card on the ambient background.
    func cardRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Live overview at the top of Downloads: total speeds, a speed graph and counts.
struct TransfersDashboard: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                speed(title: "Download", value: state.totalDownloadRate, symbol: "arrow.down")
                Spacer(minLength: 12)
                speed(title: "Upload", value: state.totalUploadRate, symbol: "arrow.up")
            }
            Sparkline(values: state.rateHistory.map { Double($0.download + $0.upload) },
                      colors: [.white, .white.opacity(0.7)])
                .frame(height: theme.isCompact ? 30 : 44)
            HStack(spacing: 8) {
                CountPill(count: state.downloadingCount, title: "downloading", systemImage: "arrow.down.circle.fill")
                CountPill(count: state.seedingCount, title: "seeding", systemImage: "arrow.up.circle.fill")
                CountPill(count: state.queuedCount, title: "queued", systemImage: "clock.fill")
            }
        }
        .foregroundStyle(.white)
        .padding(theme.isCompact ? 14 : 18)
        .background {
            let shape = RoundedRectangle(cornerRadius: theme.cornerRadius + 4, style: .continuous)
            shape
                .fill(theme.gradient)
                .overlay {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                }
                .shadow(color: (theme.gradientColors.last ?? .clear).opacity(0.4), radius: 16, y: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    private var accessibilitySummary: String {
        let speeds = "Download \(Format.rate(state.totalDownloadRate)), upload \(Format.rate(state.totalUploadRate))."
        let counts = "\(state.downloadingCount) downloading, \(state.seedingCount) seeding, \(state.queuedCount) queued."
        return speeds + " " + counts
    }

    private func speed(title: String, value: Int64, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .opacity(0.85)
            Text(Format.rate(value))
                .font(.system(theme.isCompact ? .title3 : .title2, design: .rounded).weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
        }
    }
}

private struct CountPill: View {
    let count: Int
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text("\(count)")
                .contentTransition(.numericText())
                .animation(.snappy, value: count)
            Text(title).opacity(0.85)
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.white.opacity(0.2), in: Capsule())
    }
}

struct TransferCardView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let record: TransferRecord

    var body: some View {
        let display = state.displayState(for: record)
        let snapshot = state.snapshot(for: record)
        let progress = snapshot?.progress ?? record.lastKnownProgress
        let colors = display.gradientColors
        let ringSize: CGFloat = theme.isCompact ? 40 : 50

        HStack(alignment: .center, spacing: 14) {
            ZStack {
                ProgressRing(progress: progress, colors: colors, lineWidth: theme.isCompact ? 4 : 5, isActive: display.isActive)
                Image(systemName: display.symbol)
                    .font(.system(size: ringSize * 0.32, weight: .bold))
                    .foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                    .symbolEffect(.pulse, options: .repeating, isActive: display.isActive && !reduceMotion)
            }
            .frame(width: ringSize, height: ringSize)

            VStack(alignment: .leading, spacing: theme.rowSpacing) {
                Text(record.name)
                    .font(theme.isCompact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(theme.text)
                    .lineLimit(theme.isCompact ? 1 : 2)
                TransferProgressBar(progress: progress, colors: colors, isActive: display.isActive)
                HStack(spacing: 8) {
                    StatusBadge(state: display)
                    Spacer(minLength: 4)
                    Text(Format.percent(progress))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(theme.secondaryText)
                        .contentTransition(.numericText())
                }
                if display.isActive, let snapshot {
                    HStack {
                        SpeedSummary(down: snapshot.downloadRate, up: snapshot.uploadRate)
                        Spacer()
                        if !theme.isCompact, let eta = snapshot.estimatedTimeRemaining, display == .downloading {
                            Label(Format.duration(eta), systemImage: "timer")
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
        }
        .padding(theme.cardPadding)
        .background { GlassCardBackground(colors: colors, highlighted: display.isActive) }
        .animation(.snappy, value: progress)
        .animation(.easeInOut(duration: 0.35), value: display)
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
