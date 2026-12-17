import SwiftUI
import UniformTypeIdentifiers
import TorrentdownCore

struct BackupSettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var backup: BackupManager
    @Environment(\.theme) private var theme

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
                    SettingsLabel("Export Backup…", systemImage: "square.and.arrow.up", colors: Palette.download)
                }
                Button {
                    showingImporter = true
                } label: {
                    SettingsLabel("Restore from Backup…", systemImage: "square.and.arrow.down", colors: Palette.queue)
                }
            } header: {
                Text("Local Backup")
            } footer: {
                Text("A backup contains your settings, transfer list and history, plus .torrent files. Downloaded files aren't included. You can save it anywhere in Files, including iCloud Drive.")
            }
            .themedRow(theme)

            Section {
                switch backup.iCloudStatus {
                case .checking:
                    HStack { Text("Checking iCloud…"); Spacer(); ProgressView().tint(theme.accent) }
                case .unavailable(let reason):
                    SettingsLabel(reason, systemImage: "icloud.slash", colors: Palette.neutral)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case .available:
                    Button {
                        backUpToICloud()
                    } label: {
                        HStack {
                            SettingsLabel("Back Up to iCloud Drive Now", systemImage: "icloud.and.arrow.up",
                                          colors: [.cyan, .blue])
                            if backup.isWorking {
                                Spacer()
                                ProgressView().tint(theme.accent)
                            }
                        }
                    }
                    .disabled(backup.isWorking)
                    if let last = backup.lastICloudBackup {
                        LabeledContent("Last Backup", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            } header: {
                Text("iCloud Drive")
            }
            .themedRow(theme)
        }
        .themedBackground()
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
                        HStack(spacing: 12) {
                            IconTile(systemImage: symbol(entry), colors: colors(entry), size: 34)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.name).lineLimit(2).foregroundStyle(theme.text)
                                HStack(spacing: 8) {
                                    Text(outcome(entry))
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(LinearGradient(colors: colors(entry), startPoint: .leading, endPoint: .trailing),
                                                    in: Capsule())
                                    if let size = entry.totalSize { Text(Format.bytes(size)) }
                                    Text(entry.addedAt.formatted(date: .abbreviated, time: .omitted))
                                }
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                            }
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

    private func colors(_ e: HistoryEntry) -> [Color] {
        switch e.outcome {
        case .completed: return Palette.upload
        case .removed: return Palette.neutral
        case .removedWithData: return Palette.danger
        case .inProgress: return Palette.download
        }
    }

    private func symbol(_ e: HistoryEntry) -> String {
        switch e.outcome {
        case .completed: return "checkmark"
        case .removed: return "minus"
        case .removedWithData: return "trash.fill"
        case .inProgress: return "arrow.down"
        }
    }
}

struct AboutView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    FloatingOrb(systemImage: "arrow.down.to.line", colors: theme.gradientColors, size: 84)
                    Text("torrentdown")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(theme.horizontalGradient)
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section("Engine") {
                switch state.engineAvailability {
                case .available(let version):
                    LabeledContent("Library", value: version)
                    LabeledContent("Status") {
                        HStack(spacing: 6) {
                            LiveDot(color: state.engineRunning ? .green : .orange, isLive: state.engineRunning)
                            Text(state.engineRunning ? "Running" : "Stopped")
                        }
                    }
                case .unavailable(let reason):
                    Label("Not available", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(reason).font(.footnote)
                }
                if let message = state.engineMessage, state.engineRunning {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }
            }
            .themedRow(theme)

            Section("Background Transfers on iOS") {
                Text("iOS doesn't let apps run BitTorrent transfers indefinitely in the background. When you leave torrentdown, it saves its progress and iOS suspends it within seconds to minutes; transfers resume when you come back. iOS may sometimes grant extra background time (for example while charging), but it decides when, and it can't be relied on. Keep the app open for long downloads.")
                    .font(.callout)
            }
            .themedRow(theme)

            Section("Known Limitations") {
                Text("• HTTPS trackers need TLS support, which this build of libtorrent doesn't include; HTTP and UDP trackers, DHT and peer exchange work.\n• Peer connections are not encrypted (protocol encryption is disabled in this build).\n• Incoming connections rarely reach a phone; most peers are reached by outgoing connections.")
                    .font(.callout)
            }
            .themedRow(theme)

            Section("Version") {
                LabeledContent("torrentdown", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
            }
            .themedRow(theme)
        }
        .themedBackground()
        .navigationTitle("Engine & Limitations")
    }
}
