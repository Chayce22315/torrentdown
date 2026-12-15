import SwiftUI
import TorrentdownCore

/// Active downloads and the waiting queue, in the order they will start.
struct QueueView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            let queue = state.queueRecords
            let active = queue.filter { $0.intent == .active }
            let waiting = queue.filter { $0.intent == .queued }
            Group {
                if queue.isEmpty {
                    EmptyStateView(title: "Queue Is Empty", systemImage: "list.number",
                                   message: "Downloads waiting for a free slot appear here. Up to \(state.settings.maxActiveDownloads) download\(state.settings.maxActiveDownloads == 1 ? "" : "s") run at once; finished torrents seed without taking a slot.")
                        .background {
                            if theme.usesCustomBackground { theme.background.ignoresSafeArea() }
                        }
                } else {
                    List {
                        Section {
                            Stepper(value: $state.settings.maxActiveDownloads, in: 1...20) {
                                LabeledContent("Simultaneous Downloads", value: "\(state.settings.maxActiveDownloads)")
                            }
                        } footer: {
                            Text("Queued downloads start automatically, in this order, when a slot frees up.")
                        }
                        .themedRow(theme)

                        if !active.isEmpty {
                            Section("Downloading") {
                                ForEach(active) { record in
                                    NavigationLink(value: record.id) { QueueRow(record: record, position: nil) }
                                        .themedRow(theme)
                                }
                                .onMove { from, to in state.move(visible: active, fromOffsets: from, toOffset: to) }
                            }
                        }
                        if !waiting.isEmpty {
                            Section("Waiting") {
                                ForEach(Array(waiting.enumerated()), id: \.element.id) { offset, record in
                                    NavigationLink(value: record.id) { QueueRow(record: record, position: offset + 1) }
                                        .themedRow(theme)
                                        .swipeActions(edge: .leading) {
                                            Button { state.forceStart(record.id) } label: {
                                                Label("Start Now", systemImage: "bolt.fill")
                                            }
                                            .tint(.green)
                                        }
                                        .swipeActions(edge: .trailing) {
                                            Button { state.pause(record.id) } label: {
                                                Label("Pause", systemImage: "pause.fill")
                                            }
                                            .tint(.orange)
                                        }
                                }
                                .onMove { from, to in state.move(visible: waiting, fromOffsets: from, toOffset: to) }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .themedBackground()
                }
            }
            .navigationTitle("Queue")
            .toolbar {
                if !waiting.isEmpty || active.count > 1 {
                    EditButton()
                }
            }
            .navigationDestination(for: UUID.self) { id in
                TransferDetailView(recordID: id)
            }
        }
    }
}

private struct QueueRow: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme
    let record: TransferRecord
    let position: Int?

    var body: some View {
        let display = state.displayState(for: record)
        let snapshot = state.snapshot(for: record)
        HStack(spacing: 12) {
            if let position {
                Text("\(position)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                    .frame(minWidth: 24)
                    .accessibilityLabel("Position \(position)")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(record.name).lineLimit(1).foregroundStyle(theme.text)
                TransferProgressBar(progress: snapshot?.progress ?? record.lastKnownProgress,
                                    tint: display.tint == .secondary ? theme.accent : display.tint)
                HStack {
                    StatusBadge(state: display)
                    Spacer()
                    if display.isActive, let snapshot {
                        SpeedSummary(down: snapshot.downloadRate, up: snapshot.uploadRate)
                    }
                }
            }
        }
        .padding(.vertical, theme.isCompact ? 0 : 4)
        .accessibilityElement(children: .combine)
    }
}
