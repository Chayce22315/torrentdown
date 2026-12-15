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
                    if let free = state.storage.availableCapacity {
                        LabeledContent("Available Space", value: Format.bytes(free))
                    }
                } footer: {
                    Text("Downloads are saved here and are also available in the Files app under On My iPhone › torrentdown. They are excluded from iCloud device backups.")
                }
                .themedRow(theme)
            }

            if loaded && items.isEmpty {
                EmptyStateView(title: "Empty Folder", systemImage: "folder",
                               message: isRoot ? "Completed downloads will appear here." : "This folder has no files.")
                    .listRowBackground(Color.clear)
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

private struct FileRow: View {
    @Environment(\.theme) private var theme
    let item: FileItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.isDirectory ? "folder.fill" : symbol(for: item.url))
                .font(.title3)
                .foregroundStyle(item.isDirectory ? theme.accent : theme.secondaryText)
                .frame(width: 28)
                .accessibilityHidden(true)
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

    private func symbol(for url: URL) -> String {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return "doc" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "film" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}
