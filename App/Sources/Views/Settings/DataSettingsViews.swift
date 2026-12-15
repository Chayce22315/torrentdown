import SwiftUI
import UniformTypeIdentifiers
import TorrentdownCore

struct BackupSettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var backup: BackupManager

    @State private var exportFile: BackupFile?
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var pendingRestore: BackupDocument?
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Button {
                    prepareExport()
                } label: {
                    Label("Export Backup…", systemImage: "square.and.arrow.up")
                }
                Button {
                    showingImporter = true
                } label: {
                    Label("Restore from Backup…", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Local Backup")
            } footer: {
                Text("A backup contains your settings, transfer list and history, plus .torrent files. Downloaded files aren't included. You can save it anywhere in Files, including iCloud Drive.")
            }

            Section {
                switch backup.iCloudStatus {
                case .checking:
                    HStack { Text("Checking iCloud…"); Spacer(); ProgressView() }
                case .unavailable(let reason):
                    Label(reason, systemImage: "icloud.slash").font(.callout).foregroundStyle(.secondary)
                case .available:
                    Button {
                        backUpToICloud()
                    } label: {
                        Label("Back Up to iCloud Drive Now", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(backup.isWorking)
                    if let last = backup.lastICloudBackup {
                        LabeledContent("Last Backup", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            } header: {
                Text("iCloud Drive")
            }
        }
        .navigationTitle("Backup & Restore")
        .task { await backup.refreshICloudStatus() }
        .fileExporter(isPresented: $showingExporter, document: exportFile, contentType: .json,
                      defaultFilename: BackupManager.defaultFileName()) { result in
            if case .failure(let error) = result { message = error.localizedDescription }
            else { message = "Backup saved." }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            loadBackup(result)
        }
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { pendingRestore != nil },
                                                                          set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible, presenting: pendingRestore) { doc in
            Button("Restore") { restore(doc) }
            Button("Cancel", role: .cancel) {}
        } message: { doc in
            Text("Backup from \(doc.createdAt.formatted(date: .abbreviated, time: .shortened)) with \(doc.transfers.count) transfers. Your settings will be replaced; transfers already in your list are kept. Restored transfers start paused.")
        }
        .alert("Backup", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func makeDocument() -> BackupDocument {
        backup.makeDocument(settings: state.settings, transfers: state.records, history: state.history, storage: state.storage)
    }

    private func prepareExport() {
        do {
            exportFile = BackupFile(data: try makeDocument().encoded())
            showingExporter = true
        } catch {
            message = error.localizedDescription
        }
    }

    private func backUpToICloud() {
        Task {
            do {
                try await backup.backupToICloud(makeDocument())
                message = "Backed up to iCloud Drive."
            } catch {
                message = "iCloud backup failed: \(error.localizedDescription)"
            }
        }
    }

    private func loadBackup(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let data = try state.storage.readExternalFile(url, maxBytes: BackupDocument.maxSize)
                pendingRestore = try BackupDocument.decode(data)
            } catch let error as BackupDocument.ValidationError {
                switch error {
                case .unsupportedVersion: message = "This backup was made by a newer version of torrentdown."
                case .tooLarge: message = "The backup file is too large."
                case .invalid(let reason): message = reason
                }
            } catch {
                message = error.localizedDescription
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    private func restore(_ doc: BackupDocument) {
        let result = state.restore(from: doc)
        message = "Restored \(result.added) transfer\(result.added == 1 ? "" : "s")"
            + (result.skipped > 0 ? " (\(result.skipped) skipped)." : ".")
    }
}

struct HistoryView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    @State private var confirmClear = false

    var body: some View {
        List {
            if state.history.isEmpty {
                EmptyStateView(title: "No History", systemImage: "clock", message: "Torrents you add are recorded here until you clear the history.")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(state.history) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).lineLimit(2).foregroundStyle(theme.text)
                            HStack(spacing: 8) {
                                Text(outcome(entry)).font(.caption.bold()).foregroundStyle(color(entry))
                                if let size = entry.totalSize { Text(Format.bytes(size)) }
                                Text(entry.addedAt.formatted(date: .abbreviated, time: .omitted))
                            }
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                        }
                        .themedRow(theme)
                        .accessibilityElement(children: .combine)
                    }
                    .onDelete { offsets in
                        state.removeHistoryEntries(Set(offsets.map { state.history[$0].id }))
                    }
                } footer: {
                    Text("History is kept until you clear it. Clearing history doesn't affect transfers or downloaded files.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("History")
        .toolbar {
            if !state.history.isEmpty {
                Button("Clear", role: .destructive) { confirmClear = true }
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { state.clearHistory() }
        } message: {
            Text("This only removes the history list. Transfers and downloaded files are not affected.")
        }
    }

    private func outcome(_ e: HistoryEntry) -> String {
        switch e.outcome {
        case .inProgress: return state.records.contains { $0.id == e.id } ? "In list" : "Added"
        case .completed: return "Completed"
        case .removed: return "Removed"
        case .removedWithData: return "Removed + deleted"
        }
    }

    private func color(_ e: HistoryEntry) -> Color {
        switch e.outcome {
        case .completed: return .green
        case .removed, .removedWithData: return .secondary
        case .inProgress: return .blue
        }
    }
}

struct AboutView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Form {
            Section("Engine") {
                switch state.engineAvailability {
                case .available(let version):
                    LabeledContent("Library", value: version)
                    LabeledContent("Status", value: state.engineRunning ? "Running" : "Stopped")
                case .unavailable(let reason):
                    Label("Not available", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(reason).font(.footnote)
                }
                if let message = state.engineMessage, state.engineRunning {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }
            }

            Section("Background Transfers on iOS") {
                Text("iOS doesn't let apps run BitTorrent transfers indefinitely in the background. When you leave torrentdown, it saves its progress and iOS suspends it within seconds to minutes; transfers resume when you come back. iOS may sometimes grant extra background time (for example while charging), but it decides when, and it can't be relied on. Keep the app open for long downloads.")
                    .font(.callout)
            }

            Section("Known Limitations") {
                Text("• HTTPS trackers need TLS support, which this build of libtorrent doesn't include; HTTP and UDP trackers, DHT and peer exchange work.\n• Peer connections are not encrypted (protocol encryption is disabled in this build).\n• Incoming connections rarely reach a phone; most peers are reached by outgoing connections.")
                    .font(.callout)
            }

            Section("Version") {
                LabeledContent("torrentdown", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
            }
        }
        .navigationTitle("Engine & Limitations")
    }
}
