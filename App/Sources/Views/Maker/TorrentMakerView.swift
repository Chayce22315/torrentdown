import SwiftUI
import UIKit
import UniformTypeIdentifiers
import TorrentdownCore

/// The Torrent Maker: pick a file or folder, set trackers and options, hash it, then
/// share the .torrent or magnet link and seed it.
struct TorrentMakerView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    @StateObject private var model = TorrentMakerModel()
    @State private var showingPicker = false
    @State private var showingImporter = false
    @State private var copiedMagnet = false

    var body: some View {
        NavigationStack {
            List {
                switch model.phase {
                case .choosing:
                    choosingSections
                case .preparing(let message):
                    Section {
                        HStack(spacing: 12) {
                            ProgressView().tint(theme.accent)
                            Text(message).foregroundStyle(theme.secondaryText)
                        }
                        .padding(.vertical, 6)
                    }
                    .themedRow(theme)
                case .ready:
                    optionSections
                case .hashing(let progress):
                    Section {
                        HashingCard(progress: progress, name: model.content?.name ?? "", startedAt: model.hashingStartedAt) {
                            model.cancelHashing()
                        }
                        .listRowBackground(Color.clear)
                    }
                case .finished:
                    resultSections
                case .failed(let message):
                    failureSection(message)
                }
            }
            .listStyle(.insetGrouped)
            .themedBackground()
            .navigationTitle("Create")
            .toolbar {
                if model.content != nil && !model.isBusy {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Start Over") { withAnimation(.smooth) { model.reset() } }
                    }
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.86), value: model.phase)
            .sheet(isPresented: $showingPicker) {
                MakerSourcePicker(root: state.storage.documentsURL) { url in
                    showingPicker = false
                    model.choose(url)
                }
                .environment(\.theme, theme)
                .tint(theme.accent)
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.folder, .item]) { result in
                switch result {
                case .success(let url): model.importAndChoose(url, storage: state.storage)
                case .failure(let error): state.alert = AppAlert(title: "Couldn't open", message: error.localizedDescription)
                }
            }
            .onAppear {
                if model.trackersText.isEmpty && !state.settings.defaultTrackers.isEmpty {
                    model.trackersText = state.settings.defaultTrackers.joined(separator: "\n")
                }
                takeRequestedSource()
            }
            .onChange(of: state.makerSource) { _, _ in takeRequestedSource() }
        }
    }

    private func takeRequestedSource() {
        guard let url = state.makerSource else { return }
        state.makerSource = nil
        model.choose(url)
    }

    private var createdBy: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version.map { "torrentdown \($0)" } ?? "torrentdown"
    }

    // MARK: - Choosing

    @ViewBuilder
    private var choosingSections: some View {
        Section {
            MakerHero()
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
        }

        Section {
            sourceButton(title: "From torrentdown", subtitle: "Downloads, imports and anything else in the app's folder",
                         systemImage: "folder.fill", colors: Palette.download) { showingPicker = true }
            sourceButton(title: "From the Files App", subtitle: "Copies the file or folder into torrentdown first",
                         systemImage: "square.and.arrow.down.fill", colors: Palette.queue) { showingImporter = true }
        } header: {
            Text("Choose What to Share")
        } footer: {
            Text("Hashing happens on this iPhone; nothing is uploaded. Tip: long-press a file or folder in the Files tab and choose Create Torrent.")
        }
        .themedRow(theme)
    }

    private func sourceButton(title: String, subtitle: String, systemImage: String, colors: [Color],
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconTile(systemImage: systemImage, colors: colors, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(theme.text)
                    Text(subtitle).font(.footnote).foregroundStyle(theme.secondaryText)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Options

    @ViewBuilder
    private var optionSections: some View {
        if let content = model.content {
            Section {
                SourceSummary(content: content)
                Menu {
                    Button { showingPicker = true } label: { Label("From torrentdown", systemImage: "folder") }
                    Button { showingImporter = true } label: { Label("From the Files App", systemImage: "square.and.arrow.down") }
                } label: {
                    Label("Choose Something Else", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .themedRow(theme)

            Section {
                TextField("udp://tracker.example.org:6969/announce", text: $model.trackersText, axis: .vertical)
                    .lineLimit(2...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.callout.monospaced())
            } header: {
                SectionTitle(title: "Trackers", systemImage: "antenna.radiowaves.left.and.right", colors: [.orange, .pink])
            } footer: {
                Text(model.isPrivate && TorrentMakerModel.lines(model.trackersText).isEmpty
                     ? "A private torrent without trackers can't be found by anyone."
                     : "One per line; each gets its own tier. Leave empty for a trackerless torrent that peers find through DHT.")
            }
            .themedRow(theme)

            Section {
                TextField("https://example.com/files/", text: $model.webSeedsText, axis: .vertical)
                    .lineLimit(1...4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.callout.monospaced())
            } header: {
                SectionTitle(title: "Web Seeds", systemImage: "globe", colors: Palette.download)
            } footer: {
                Text("Optional HTTP or HTTPS mirrors that serve the same files.")
            }
            .themedRow(theme)

            Section {
                TextField("Comment", text: $model.comment, axis: .vertical)
                    .lineLimit(1...4)
                TextField("Source Tag", text: $model.sourceTag)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle(isOn: $model.isPrivate) {
                    SettingsLabel("Private Torrent", systemImage: "lock.fill", colors: [.indigo, .purple])
                }
                Toggle(isOn: $model.includeCreationDate) {
                    SettingsLabel("Include Creation Date", systemImage: "calendar", colors: [.red, .orange])
                }
                Picker(selection: $model.pieceLength) {
                    Text("Automatic (\(Format.bytes(Int64(model.automaticPieceLength))))").tag(0)
                    ForEach(TorrentCreator.pieceLengths, id: \.self) { length in
                        Text(Format.bytes(Int64(length))).tag(length)
                    }
                } label: {
                    SettingsLabel("Piece Size", systemImage: "square.grid.3x3.fill", colors: [.teal, .mint])
                }
            } header: {
                SectionTitle(title: "Details", systemImage: "slider.horizontal.3", colors: Palette.queue)
            } footer: {
                Text("\(model.estimatedPieceCount) piece\(model.estimatedPieceCount == 1 ? "" : "s"). Private torrents only use their own trackers (no DHT or peer exchange). A source tag changes the info hash; some private trackers require one.")
            }
            .themedRow(theme)

            Section {
                if let error = model.optionsError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .transition(.opacity)
                }
                Button {
                    model.create(createdBy: createdBy, storage: state.storage)
                } label: {
                    Label("Create Torrent", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GradientButtonStyle(colors: theme.gradientColors))
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - Result

    @ViewBuilder
    private var resultSections: some View {
        if let created = model.result {
            let preview = created.output.preview
            Section {
                ResultHero(name: created.name)
                    .listRowBackground(Color.clear)
            }

            Section {
                ShareLink(item: TorrentExport(data: created.output.data, name: created.name),
                          preview: SharePreview("\(created.name).torrent")) {
                    SettingsLabel("Share .torrent File", systemImage: "square.and.arrow.up", colors: theme.gradientColors)
                }
                Button {
                    UIPasteboard.general.string = created.output.magnetURI
                    copiedMagnet = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        copiedMagnet = false
                    }
                } label: {
                    HStack {
                        SettingsLabel(copiedMagnet ? "Magnet Link Copied" : "Copy Magnet Link",
                                      systemImage: copiedMagnet ? "checkmark" : "link", colors: [.indigo, .purple])
                        Spacer()
                    }
                    .contentTransition(.symbolEffect(.replace))
                }
                .sensoryFeedback(.success, trigger: copiedMagnet) { _, new in new }
                ShareLink(item: created.output.magnetURI) {
                    SettingsLabel("Share Magnet Link", systemImage: "paperplane.fill", colors: [.cyan, .blue])
                }
                seedRow(created)
            } footer: {
                if created.savedURL != nil {
                    Text("Saved in Files › torrentdown › \(StorageManager.createdTorrentsFolderName).")
                }
            }
            .themedRow(theme)

            Section("Torrent") {
                LabeledContent("Size", value: Format.bytes(preview.totalSize))
                LabeledContent("Files", value: "\(preview.visibleFiles.count)")
                LabeledContent("Pieces", value: "\(preview.pieceCount) × \(Format.bytes(preview.pieceLength))")
                LabeledContent("Trackers", value: preview.trackers.isEmpty ? "None (DHT)" : "\(preview.trackers.count)")
                if preview.isPrivate {
                    Label("Private torrent", systemImage: "lock.shield")
                }
                LabeledContent("Info Hash") {
                    Text(preview.infoHashKey).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            .themedRow(theme)

            Section {
                Button {
                    withAnimation(.smooth) { model.reset() }
                } label: {
                    Label("Create Another", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GradientButtonStyle(colors: theme.gradientColors))
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func seedRow(_ created: TorrentMakerModel.CreatedTorrent) -> some View {
        if created.seededID != nil {
            Button {
                state.requestedTab = .downloads
            } label: {
                SettingsLabel("Seeding — Show in Downloads", systemImage: "arrow.up", colors: Palette.upload)
            }
        } else {
            Button {
                model.seed(in: state)
            } label: {
                SettingsLabel("Start Seeding", systemImage: "arrow.up.circle.fill", colors: Palette.upload)
            }
            .disabled(!state.engineRunning)
            if let error = model.seedError {
                Text(error).font(.footnote).foregroundStyle(.red)
            } else if !state.engineRunning {
                Text("The engine isn't running, so seeding is unavailable. The .torrent is still saved.")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }

    // MARK: - Failure

    private func failureSection(_ message: String) -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                IconTile(systemImage: "exclamationmark.triangle.fill", colors: Palette.danger, size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Couldn't Create the Torrent").font(.headline).foregroundStyle(theme.text)
                    Text(message).font(.footnote).foregroundStyle(theme.secondaryText)
                }
            }
            .padding(.vertical, 4)
            Button {
                withAnimation(.smooth) { model.editAgain() }
            } label: {
                Label(model.content == nil ? "Choose Again" : "Back to Options", systemImage: "arrow.uturn.backward")
            }
        }
        .themedRow(theme)
    }
}

// MARK: - Pieces

/// Gradient header card for the Torrent Maker.
private struct MakerHero: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            FloatingOrb(systemImage: "wand.and.stars", colors: theme.gradientColors, size: 88)
            Text("Torrent Maker")
                .font(.title.weight(.heavy))
                .foregroundStyle(theme.horizontalGradient)
            Text("Turn any file or folder into a .torrent and magnet link, then seed it straight from your iPhone.")
                .font(.callout)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

/// The chosen content: kind, name, file count and size.
private struct SourceSummary: View {
    @Environment(\.theme) private var theme
    let content: TorrentCreator.Content

    var body: some View {
        let kind = content.isDirectory ? nil : FileKind(url: content.root)
        HStack(spacing: 14) {
            IconTile(systemImage: kind?.symbol ?? "folder.fill", colors: kind?.colors ?? theme.gradientColors, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(content.name).font(.headline).foregroundStyle(theme.text).lineLimit(2)
                Text(content.isDirectory
                     ? "Folder · \(content.files.count) file\(content.files.count == 1 ? "" : "s") · \(Format.bytes(content.totalSize))"
                     : Format.bytes(content.totalSize))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Big animated progress while pieces are hashed.
private struct HashingCard: View {
    @Environment(\.theme) private var theme
    let progress: TorrentCreator.HashingProgress
    let name: String
    let startedAt: Date?
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                PulseRings(colors: theme.gradientColors, count: 3)
                    .frame(width: 250, height: 250)
                ProgressRing(progress: progress.fraction, colors: theme.gradientColors, lineWidth: 14, isActive: true)
                    .frame(width: 184, height: 184)
                VStack(spacing: 2) {
                    Text(Format.percent(progress.fraction))
                        .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(theme.horizontalGradient)
                        .contentTransition(.numericText())
                    Text("Hashing")
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .frame(height: 250)

            Text(name)
                .font(.headline)
                .foregroundStyle(theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            VStack(spacing: 4) {
                Text("\(Format.bytes(progress.bytesHashed)) of \(Format.bytes(progress.totalBytes))")
                if progress.pieceCount > 0 {
                    Text("Piece \(min(progress.piecesHashed + 1, progress.pieceCount)) of \(progress.pieceCount)")
                }
                if let rate {
                    Text(Format.rate(rate))
                }
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(theme.secondaryText)
            .contentTransition(.numericText())

            Button(role: .cancel, action: onCancel) {
                Label("Cancel", systemImage: "xmark")
            }
            .buttonStyle(.bordered)
            .tint(theme.accent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .animation(.snappy, value: progress)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hashing \(name), \(Format.percent(progress.fraction))")
    }

    private var rate: Int64? {
        guard let startedAt else { return nil }
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 0.5, progress.bytesHashed > 0 else { return nil }
        return Int64(Double(progress.bytesHashed) / elapsed)
    }
}

/// Celebration at the top of the result.
private struct ResultHero: View {
    @Environment(\.theme) private var theme
    let name: String
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                PulseRings(colors: Palette.upload, count: 3)
                    .frame(width: 180, height: 180)
                FloatingOrb(systemImage: "checkmark", colors: Palette.upload, size: 92)
                    .scaleEffect(appeared ? 1 : 0.3)
                    .opacity(appeared ? 1 : 0)
            }
            .frame(height: 180)
            Text("Torrent Created")
                .font(.title2.weight(.bold))
                .foregroundStyle(theme.text)
            Text(name)
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.6)) { appeared = true }
        }
        .sensoryFeedback(.success, trigger: appeared)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Source picker

/// Browses the app's Documents folder to choose a file, or a folder to share whole.
struct MakerSourcePicker: View {
    @Environment(\.dismiss) private var dismiss
    let root: URL
    let onPick: (URL) -> Void

    var body: some View {
        NavigationStack {
            MakerFolderList(url: root, title: "torrentdown", isRoot: true, onPick: onPick)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}

private struct MakerFolderList: View {
    @Environment(\.theme) private var theme
    let url: URL
    let title: String
    var isRoot = false
    let onPick: (URL) -> Void

    @State private var items: [FileItem] = []
    @State private var loaded = false

    var body: some View {
        List {
            if !isRoot {
                Section {
                    Button { onPick(url) } label: {
                        SettingsLabel("Use This Folder", systemImage: "checkmark", colors: theme.gradientColors)
                    }
                } footer: {
                    Text("Everything inside \"\(title)\" goes into one torrent, keeping its folder structure.")
                }
                .themedRow(theme)
            }

            Section {
                if loaded && items.isEmpty {
                    Text("This folder is empty.").foregroundStyle(theme.secondaryText)
                }
                ForEach(items) { item in
                    if item.isDirectory {
                        NavigationLink {
                            MakerFolderList(url: item.url, title: item.name, onPick: onPick)
                        } label: {
                            MakerItemRow(item: item)
                        }
                    } else {
                        Button { onPick(item.url) } label: { MakerItemRow(item: item) }
                            .foregroundStyle(theme.text)
                    }
                }
            } header: {
                if isRoot { Text("Pick a file, or open a folder to share it whole") }
            }
            .themedRow(theme)
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    private func reload() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        items = urls.compactMap { (u: URL) -> FileItem? in
            let values = try? u.resourceValues(forKeys: Set(keys))
            let isDir = values?.isDirectory ?? false
            // The Inbox is iOS's hand-off folder for files opened from other apps.
            if isRoot && u.lastPathComponent == "Inbox" { return nil }
            return FileItem(url: u, name: u.lastPathComponent, isDirectory: isDir,
                            size: isDir ? nil : values?.fileSize.map(Int64.init), modified: values?.contentModificationDate)
        }
        .sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        loaded = true
    }
}

private struct MakerItemRow: View {
    @Environment(\.theme) private var theme
    let item: FileItem

    var body: some View {
        let kind = item.isDirectory ? nil : FileKind(url: item.url)
        HStack(spacing: 12) {
            IconTile(systemImage: kind?.symbol ?? "folder.fill", colors: kind?.colors ?? theme.gradientColors, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(2).foregroundStyle(theme.text)
                if let size = item.size {
                    Text(Format.bytes(size)).font(.caption).foregroundStyle(theme.secondaryText)
                }
            }
        }
    }
}
