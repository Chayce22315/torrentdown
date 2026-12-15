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
                VStack(alignment: .leading, spacing: 10) {
                    Text(record.name).font(.headline).foregroundStyle(theme.text)
                    TransferProgressBar(progress: snap?.progress ?? record.lastKnownProgress,
                                        tint: display.tint == .secondary ? theme.accent : display.tint)
                    HStack {
                        StatusBadge(state: display)
                        Spacer()
                        Text(Format.percent(snap?.progress ?? record.lastKnownProgress))
                            .font(.subheadline.monospacedDigit())
                    }
                    if case .error(let message) = display {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    } else if let error = record.lastError, !display.isActive {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 4)
                .themedRow(theme)
            }

            actionsSection(record, display: display)

            Section("Transfer") {
                if display.isActive, let snap {
                    LabeledContent("Download Speed", value: Format.rate(snap.downloadRate))
                    LabeledContent("Upload Speed", value: Format.rate(snap.uploadRate))
                }
                LabeledContent("Downloaded", value: snap.map { Format.bytes($0.totalDownloaded) } ?? "—")
                LabeledContent("Uploaded", value: snap.map { Format.bytes($0.totalUploaded) } ?? "—")
                if let ratio = snap?.shareRatio {
                    LabeledContent("Share Ratio", value: ratio.formatted(.number.precision(.fractionLength(2))))
                }
                if let snap, snap.hasMetadata {
                    LabeledContent("Selected Size", value: Format.bytes(snap.totalWanted))
                    LabeledContent("Remaining", value: Format.bytes(snap.remainingBytes))
                }
                LabeledContent("Time Remaining", value: etaText(display: display, snapshot: snap))
            }
            .themedRow(theme)

            Section("Swarm") {
                if let snap, state.engineRunning {
                    LabeledContent("Peers", value: "\(snap.peers) connected")
                    LabeledContent("Seeds", value: "\(snap.seeds) connected")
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
                    Label("Files", systemImage: "doc.on.doc")
                }
                NavigationLink {
                    TrackersView(recordID: record.id)
                } label: {
                    Label("Trackers", systemImage: "antenna.radiowaves.left.and.right")
                }
                NavigationLink {
                    TransferLimitsView(recordID: record.id, download: record.downloadLimit, upload: record.uploadLimit)
                } label: {
                    LabeledContent {
                        Text(limitSummary(record))
                    } label: {
                        Label("Bandwidth Limits", systemImage: "speedometer")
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
                        Label("Share .torrent File", systemImage: "square.and.arrow.up")
                    }
                }
                if case .magnet(let uri) = record.source {
                    ShareLink(item: uri) {
                        Label("Share Magnet Link", systemImage: "link")
                    }
                }
                Button(role: .destructive) {
                    pendingRemoval = record
                } label: {
                    Label("Remove Transfer…", systemImage: "trash")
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
                    Label("Choose Files to Download", systemImage: "checklist")
                }
            case .active, .queued:
                if record.isComplete {
                    Button { state.stopSeeding(record.id) } label: {
                        Label("Stop Seeding", systemImage: "stop.circle")
                    }
                    Text("Seeding continues until you stop it. iOS pauses all transfers when torrentdown is in the background for more than a short time.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button { state.pause(record.id) } label: { Label("Pause", systemImage: "pause.circle") }
                    if record.intent == .queued {
                        Button { state.forceStart(record.id) } label: { Label("Start Now", systemImage: "bolt.circle") }
                    }
                }
            case .paused:
                Button { state.resume(record.id) } label: { Label("Resume", systemImage: "play.circle") }
                Button { state.forceStart(record.id) } label: { Label("Start Now (Skip Queue)", systemImage: "bolt.circle") }
            case .seedingStopped:
                Button { state.resume(record.id) } label: { Label("Resume Seeding", systemImage: "arrow.up.circle") }
            }
            Button { state.reannounce(record.id) } label: {
                Label("Ask Trackers for Peers", systemImage: "arrow.clockwise")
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
        }
        .navigationTitle("Bandwidth Limits")
        .onDisappear {
            state.setLimits(recordID, download: download, upload: upload)
        }
    }
}
