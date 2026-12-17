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
                    ScrollView {
                        EmptyStateView(title: "Queue Is Empty", systemImage: "list.number",
                                       message: "Downloads waiting for a free slot appear here. Up to \(state.settings.maxActiveDownloads) download\(state.settings.maxActiveDownloads == 1 ? "" : "s") run at once; finished torrents seed without taking a slot.")
                            .padding(.top, 40)
                    }
                    .themedBackground()
                } else {
                    List {
                        Section {
                            SlotMeter(used: active.count, total: state.settings.maxActiveDownloads)
                            Stepper(value: $state.settings.maxActiveDownloads, in: 1...20) {
                                LabeledContent("Simultaneous Downloads", value: "\(state.settings.maxActiveDownloads)")
                            }
                        } footer: {
                            Text("Queued downloads start automatically, in this order, when a slot frees up.")
                        }
                        .themedRow(theme)

                        if !active.isEmpty {
                            Section {
                                ForEach(active) { record in
                                    NavigationLink(value: record.id) { QueueRow(record: record, position: nil) }
                                        .themedRow(theme)
                                }
                                .onMove { from, to in state.move(visible: active, fromOffsets: from, toOffset: to) }
                            } header: {
                                SectionTitle(title: "Downloading", systemImage: "arrow.down.circle.fill", colors: Palette.download)
                            }
                        }
                        if !waiting.isEmpty {
                            Section {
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
                            } header: {
                                SectionTitle(title: "Waiting", systemImage: "clock.fill", colors: Palette.queue)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .themedBackground()
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: queue.map(\.id))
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

/// Section header with a small gradient icon.
struct SectionTitle: View {
    let title: String
    let systemImage: String
    let colors: [Color]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            Text(title)
        }
    }
}

/// One capsule per download slot; used slots fill with the theme gradient.
private struct SlotMeter: View {
    @Environment(\.theme) private var theme
    let used: Int
    let total: Int

    var body: some View {
        let slots = max(1, total)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Download Slots").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(min(used, slots)) of \(slots) in use")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                    .contentTransition(.numericText())
            }
            HStack(spacing: 4) {
                ForEach(0..<slots, id: \.self) { index in
                    Capsule()
                        .fill(index < used ? AnyShapeStyle(theme.horizontalGradient) : AnyShapeStyle(Color.primary.opacity(0.1)))
                        .frame(height: 8)
                }
            }
        }
        .padding(.vertical, 4)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: used)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: slots)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(min(used, slots)) of \(slots) download slots in use")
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
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(LinearGradient(colors: Palette.queue, startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Circle())
                    .contentTransition(.numericText())
                    .accessibilityLabel("Position \(position)")
            } else {
                ProgressRing(progress: snapshot?.progress ?? record.lastKnownProgress, colors: display.gradientColors,
                             lineWidth: 4, isActive: display.isActive)
                    .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(record.name).lineLimit(1).foregroundStyle(theme.text)
                TransferProgressBar(progress: snapshot?.progress ?? record.lastKnownProgress,
                                    colors: display.gradientColors, isActive: display.isActive)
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
