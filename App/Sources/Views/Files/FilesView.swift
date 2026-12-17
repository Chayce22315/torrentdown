import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import TorrentdownCore

/// Browses the app's Documents folder (Downloads and Imported). The same folder is
/// visible in the iOS Files app under "On My iPhone › torrentdown".
struct FilesView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        NavigationStack {
            FolderView(url: state.storage.documentsURL, title: "Files", isRoot: true)
        }
    }
}

struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64?
    let modified: Date?
    var id: URL { url }
}

struct FolderView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let url: URL
    let title: String
    var isRoot = false

    @State private var items: [FileItem] = []
    @State private var loaded = false
    @State private var previewURL: URL?
    @State private var pendingDelete: FileItem?
    @State private var showingImporter = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isRoot {
                Section {
                    StorageGauge(free: state.storage.availableCapacity, total: state.storage.totalCapacity)
                } footer: {
                    Text("Downloads are saved here and are also available in the Files app under On My iPhone › torrentdown. They are excluded from iCloud device backups.")
                }
                .themedRow(theme)
            }

            if loaded && items.isEmpty {
                EmptyStateView(title: "Empty Folder", systemImage: "folder",
                               message: isRoot ? "Completed downloads will appear here." : "This folder has no files.")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            Section {
                ForEach(items) { item in
                    if item.isDirectory {
                        NavigationLink {
                            FolderView(url: item.url, title: item.name)
                        } label: {
                            FileRow(item: item)
                        }
                        .themedRow(theme)
                        .swipeActions { deleteButton(item) }
                        .contextMenu {
                            createTorrentButton(item)
                            deleteButton(item)
                        }
                    } else {
                        Button {
                            previewURL = item.url
                        } label: {
                            FileRow(item: item)
                        }
                        .foregroundStyle(theme.text)
                        .themedRow(theme)
                        .swipeActions { deleteButton(item) }
                        .contextMenu {
                            Button { previewURL = item.url } label: { Label("Quick Look", systemImage: "eye") }
                            ShareLink(item: item.url) { Label("Share / Export", systemImage: "square.and.arrow.up") }
                            createTorrentButton(item)
                            deleteButton(item)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingImporter = true
                } label: {
                    Label("Import Files", systemImage: "square.and.arrow.down")
                }
            }
        }
        .refreshable { reload() }
        .onAppear { reload() }
        .quickLookPreview($previewURL, in: items.filter { !$0.isDirectory }.map(\.url))
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            importFiles(result)
        }
        .confirmationDialog("Delete \"\(pendingDelete?.name ?? "")\"?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.isDirectory ? "The folder and everything in it will be permanently deleted. Transfers using these files will report missing data."
                                  : "This file will be permanently deleted.")
        }
        .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func createTorrentButton(_ item: FileItem) -> some View {
        // A .torrent of a .torrent is never what anyone wants.
        if item.isDirectory || item.url.pathExtension.lowercased() != "torrent" {
            Button {
                state.makerSource = item.url
                state.requestedTab = .create
            } label: {
                Label("Create Torrent…", systemImage: "wand.and.stars")
            }
        }
    }

    private func deleteButton(_ item: FileItem) -> some View {
        Button(role: .destructive) { pendingDelete = item } label: { Label("Delete", systemImage: "trash") }
    }

    private func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        items = urls.compactMap { u in
            let values = try? u.resourceValues(forKeys: Set(keys))
            let isDir = values?.isDirectory ?? false
            return FileItem(url: u, name: u.lastPathComponent, isDirectory: isDir,
                            size: isDir ? nil : values?.fileSize.map(Int64.init), modified: values?.contentModificationDate)
        }
        .sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        loaded = true
    }

    private func delete(_ item: FileItem) {
        // Only ever delete inside the app's Documents directory.
        let docs = state.storage.documentsURL.standardizedFileURL.path
        guard item.url.standardizedFileURL.path.hasPrefix(docs + "/") else { return }
        do {
            try FileManager.default.removeItem(at: item.url)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var failures: [String] = []
            for u in urls {
                if u.pathExtension.lowercased() == "torrent" {
                    state.importTorrentFile(at: u)
                    continue
                }
                do { _ = try state.storage.importFile(from: u) } catch { failures.append(u.lastPathComponent) }
            }
            if !failures.isEmpty { errorMessage = "Couldn't import: \(failures.joined(separator: ", "))" }
            reload()
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

/// Free space on the device, shown as a gradient usage bar.
private struct StorageGauge: View {
    @Environment(\.theme) private var theme
    let free: Int64?
    let total: Int64?

    var body: some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "internaldrive.fill", colors: theme.gradientColors, size: 34)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Available Space").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(free.map(Format.bytes) ?? "—")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                }
                if let used = usedFraction {
                    GradientProgressBar(progress: used, colors: theme.gradientColors, height: 7)
                    Text("\(Format.percent(used)) of \(Format.bytes(total ?? 0)) used")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var usedFraction: Double? {
        guard let free, let total, total > 0 else { return nil }
        return min(1, max(0, 1 - Double(free) / Double(total)))
    }
}

private struct FileRow: View {
    @Environment(\.theme) private var theme
    let item: FileItem

    var body: some View {
        let kind = item.isDirectory ? nil : FileKind(url: item.url)
        HStack(spacing: 12) {
            IconTile(systemImage: kind?.symbol ?? "folder.fill", colors: kind?.colors ?? theme.gradientColors, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(2).foregroundStyle(theme.text)
                HStack(spacing: 6) {
                    if let size = item.size { Text(Format.bytes(size)) }
                    if let date = item.modified { Text(date.formatted(date: .abbreviated, time: .omitted)) }
                }
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Broad file category with its own icon and colors.
enum FileKind {
    case torrent, video, audio, image, archive, pdf, text, other

    init(url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ext != "torrent" else { self = .torrent; return }
        guard let type = UTType(filenameExtension: ext) else { self = .other; return }
        if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .archive) { self = .archive }
        else if type.conforms(to: .pdf) { self = .pdf }
        else if type.conforms(to: .text) { self = .text }
        else { self = .other }
    }

    var symbol: String {
        switch self {
        case .torrent: return "arrow.down.doc.fill"
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .image: return "photo.fill"
        case .archive: return "doc.zipper"
        case .pdf: return "doc.richtext.fill"
        case .text: return "doc.text.fill"
        case .other: return "doc.fill"
        }
    }

    var colors: [Color] {
        switch self {
        case .torrent: return Palette.download
        case .video: return [.pink, .purple]
        case .audio: return [.orange, .pink]
        case .image: return [.green, .teal]
        case .archive: return [.brown, .orange]
        case .pdf: return [.red, .orange]
        case .text: return [.indigo, .blue]
        case .other: return Palette.neutral
        }
    }
}
