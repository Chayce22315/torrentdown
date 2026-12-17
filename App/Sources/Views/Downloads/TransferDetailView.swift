import SwiftUI
import UniformTypeIdentifiers
import TorrentdownCore

struct TransferDetailView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let recordID: UUID

    @State private var pendingRemoval: TransferRecord?
    @State private var exportURL: URL?

    var body: some View {
        if let record = state.record(id: recordID) {
            content(record)
        } else {
            EmptyStateView(title: "Transfer Removed", systemImage: "tray", message: "This transfer is no longer in your list.")
        }
    }

    private func content(_ record: TransferRecord) -> some View {
        let display = state.displayState(for: record)
        let snap = state.snapshot(for: record)
        return List {
            Section {
                TransferHero(record: record, display: display, snapshot: snap)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
            }

            actionsSection(record, display: display)

            Section("Transfer") {
                LabeledContent("Downloaded", value: snap.map { Format.bytes($0.totalDownloaded) } ?? "—")
                LabeledContent("Uploaded", value: snap.map { Format.bytes($0.totalUploaded) } ?? "—")
                if let snap, snap.hasMetadata {
                    LabeledContent("Selected Size", value: Format.bytes(snap.totalWanted))
                    LabeledContent("Remaining", value: Format.bytes(snap.remainingBytes))
                }
                LabeledContent("Time Remaining", value: etaText(display: display, snapshot: snap))
            }
            .themedRow(theme)

            Section("Swarm") {
                if let snap, state.engineRunning {
                    LabeledContent("Known Peers", value: "\(snap.connectCandidates)")
                    if snap.swarmSeeds >= 0 || snap.swarmPeers >= 0 {
                        LabeledContent("Tracker Reports",
                                       value: "\(max(0, snap.swarmSeeds)) seeds, \(max(0, snap.swarmPeers)) peers")
                    }
                    LabeledContent("Current Tracker", value: snap.currentTracker ?? "None")
                } else {
                    Text(state.engineRunning ? "Not connected." : "The engine is not running, so there is no live swarm information.")
                        .foregroundStyle(.secondary)
                }
            }
            .themedRow(theme)

            Section("Details") {
                NavigationLink {
                    TransferFilesView(recordID: record.id)
                } label: {
                    Label { Text("Files") } icon: { IconTile(systemImage: "doc.on.doc.fill", colors: [.blue, .indigo]) }
                }
                NavigationLink {
                    TrackersView(recordID: record.id)
                } label: {
                    Label { Text("Trackers") } icon: {
                        IconTile(systemImage: "antenna.radiowaves.left.and.right", colors: [.orange, .pink])
                    }
                }
                NavigationLink {
                    TransferLimitsView(recordID: record.id, download: record.downloadLimit, upload: record.uploadLimit)
                } label: {
                    LabeledContent {
                        Text(limitSummary(record))
                    } label: {
                        Label { Text("Bandwidth Limits") } icon: { IconTile(systemImage: "speedometer", colors: [.green, .teal]) }
                    }
                }
                LabeledContent("Added", value: record.addedAt.formatted(date: .abbreviated, time: .shortened))
                if let completed = record.completedAt {
                    LabeledContent("Completed", value: completed.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("Location", value: record.savePathRelative)
                LabeledContent("Info Hash") {
                    Text(record.infoHash).font(.caption.monospaced()).textSelection(.enabled)
                }
                if record.isPrivate {
                    Label("Private torrent", systemImage: "lock.shield")
                }
            }
            .themedRow(theme)

            Section {
                if let data = state.torrentFileForExport(record.id) {
                    ShareLink(item: TorrentExport(data: data, name: record.name),
                              preview: SharePreview("\(record.name).torrent")) {
                        Label { Text("Share .torrent File") } icon: { IconTile(systemImage: "square.and.arrow.up", colors: Palette.download) }
                    }
                }
                if case .magnet(let uri) = record.source {
                    ShareLink(item: uri) {
                        Label { Text("Share Magnet Link") } icon: { IconTile(systemImage: "link", colors: [.indigo, .purple]) }
                    }
                }
                Button(role: .destructive) {
                    pendingRemoval = record
                } label: {
                    Label { Text("Remove Transfer…") } icon: { IconTile(systemImage: "trash.fill", colors: Palette.danger) }
                }
            }
            .themedRow(theme)
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .removeTransferDialog(record: $pendingRemoval) { dismiss() }
    }

    @ViewBuilder
    private func actionsSection(_ record: TransferRecord, display: TransferDisplayState) -> some View {
        Section {
            switch record.intent {
            case .awaitingSelection:
                Button {
                    state.pendingImport = .chooseFiles(recordID: record.id)
                } label: {
                    Label { Text("Choose Files to Download") } icon: { IconTile(systemImage: "checklist", colors: Palette.warning) }
                }
            case .active, .queued:
                if record.isComplete {
                    Button { state.stopSeeding(record.id) } label: {
                        Label { Text("Stop Seeding") } icon: { IconTile(systemImage: "stop.fill", colors: Palette.danger) }
                    }
                    Text("Seeding continues until you stop it. iOS pauses all transfers when torrentdown is in the background for more than a short time.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button { state.pause(record.id) } label: {
                        Label { Text("Pause") } icon: { IconTile(systemImage: "pause.fill", colors: [.orange, .yellow]) }
                    }
                    if record.intent == .queued {
                        Button { state.forceStart(record.id) } label: {
                            Label { Text("Start Now") } icon: { IconTile(systemImage: "bolt.fill", colors: [.yellow, .orange]) }
                        }
                    }
                }
            case .paused:
                Button { state.resume(record.id) } label: {
                    Label { Text("Resume") } icon: { IconTile(systemImage: "play.fill", colors: Palette.upload) }
                }
                Button { state.forceStart(record.id) } label: {
                    Label { Text("Start Now (Skip Queue)") } icon: { IconTile(systemImage: "bolt.fill", colors: [.yellow, .orange]) }
                }
            case .seedingStopped:
                Button { state.resume(record.id) } label: {
                    Label { Text("Resume Seeding") } icon: { IconTile(systemImage: "arrow.up", colors: Palette.upload) }
                }
            }
            Button { state.reannounce(record.id) } label: {
                Label { Text("Ask Trackers for Peers") } icon: { IconTile(systemImage: "arrow.clockwise", colors: [.cyan, .blue]) }
            }
            .disabled(!state.engineRunning || !record.wantsEngineRunning)
        }
        .themedRow(theme)
    }

    private func etaText(display: TransferDisplayState, snapshot: TransferSnapshot?) -> String {
        guard display == .downloading, let eta = snapshot?.estimatedTimeRemaining else {
            if case .seeding = display { return "Complete" }
            if display == .seedingStopped { return "Complete" }
            return "—"
        }
        return Format.duration(eta)
    }

    private func limitSummary(_ record: TransferRecord) -> String {
        if record.downloadLimit == 0 && record.uploadLimit == 0 { return "None" }
        return "↓ \(Format.limit(record.downloadLimit))  ↑ \(Format.limit(record.uploadLimit))"
    }
}

/// Big progress ring, name and live stat tiles at the top of a transfer's details.
private struct TransferHero: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let record: TransferRecord
    let display: TransferDisplayState
    let snapshot: TransferSnapshot?

    var body: some View {
        let progress = snapshot?.progress ?? record.lastKnownProgress
        let colors = display.gradientColors
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [colors[0].opacity(0.28), .clear], center: .center,
                                         startRadius: 10, endRadius: 110))
                ProgressRing(progress: progress, colors: colors, lineWidth: 13, isActive: display.isActive)
                    .padding(18)
                VStack(spacing: 6) {
                    Text(Format.percent(progress))
                        .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                        .contentTransition(.numericText())
                    StatusBadge(state: display)
                }
            }
            .frame(width: 210, height: 210)
            .animation(.snappy, value: progress)

            Text(record.name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            if case .error(let message) = display {
                Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            } else if let error = record.lastError, !display.isActive {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(title: "Download", value: rate(\.downloadRate), systemImage: "arrow.down", colors: Palette.download)
                StatTile(title: "Upload", value: rate(\.uploadRate), systemImage: "arrow.up", colors: Palette.upload)
                StatTile(title: "Time Left", value: eta, systemImage: "timer", colors: [.orange, .yellow])
                StatTile(title: "Share Ratio", value: ratio, systemImage: "arrow.triangle.2.circlepath",
                         colors: [.purple, .pink])
                StatTile(title: "Peers", value: count(\.peers), systemImage: "person.2.fill", colors: [.indigo, .blue])
                StatTile(title: "Seeds", value: count(\.seeds), systemImage: "leaf.fill", colors: [.teal, .mint])
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private var live: TransferSnapshot? {
        display.isActive && state.engineRunning ? snapshot : nil
    }

    private func rate(_ keyPath: KeyPath<TransferSnapshot, Int64>) -> String {
        live.map { Format.rate($0[keyPath: keyPath]) } ?? "—"
    }

    private func count(_ keyPath: KeyPath<TransferSnapshot, Int>) -> String {
        live.map { "\($0[keyPath: keyPath])" } ?? "—"
    }

    private var eta: String {
        if display == .seeding || display == .seedingStopped { return "Done" }
        guard display == .downloading, let seconds = snapshot?.estimatedTimeRemaining else { return "—" }
        return Format.duration(seconds)
    }

    private var ratio: String {
        snapshot?.shareRatio.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "—"
    }
}

/// Transferable wrapper so a .torrent can be shared with a proper filename.
struct TorrentExport: Transferable {
    let data: Data
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .bitTorrent) { export in
            let safe = PathSanitizer.sanitizeComponent(export.name) ?? "torrent"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).torrent")
            try export.data.write(to: url, options: [.atomic])
            return SentTransferredFile(url)
        }
    }
}

struct TransferLimitsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let recordID: UUID
    @State private var download: Int
    @State private var upload: Int

    init(recordID: UUID, download: Int, upload: Int) {
        self.recordID = recordID
        _download = State(initialValue: download)
        _upload = State(initialValue: upload)
    }

    var body: some View {
        Form {
            Section {
                RateLimitField(title: "Download", bytesPerSecond: $download)
                RateLimitField(title: "Upload", bytesPerSecond: $upload)
            } footer: {
                Text("Per-transfer limits apply in addition to the global limits in Settings. Leave empty for unlimited.")
            }
            .themedRow(theme)
        }
        .themedBackground()
        .navigationTitle("Bandwidth Limits")
        .onDisappear {
            state.setLimits(recordID, download: download, upload: upload)
        }
    }
}
