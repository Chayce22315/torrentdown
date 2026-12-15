import SwiftUI
import TorrentdownCore

enum Format {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    static func rate(_ value: Int64) -> String {
        "\(bytes(value))/s"
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(value > 0 && value < 0.1 ? 1 : 0)))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = seconds >= 86_400 ? [.day, .hour] : seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return f.string(from: seconds) ?? "—"
    }

    /// Rate limit text in KB/s; 0 means unlimited.
    static func limit(_ bytesPerSecond: Int) -> String {
        bytesPerSecond <= 0 ? "Unlimited" : rate(Int64(bytesPerSecond))
    }
}

extension TransferDisplayState {
    var symbol: String {
        switch self {
        case .engineUnavailable: return "exclamationmark.triangle"
        case .waitingForNetwork: return "wifi.slash"
        case .starting: return "hourglass"
        case .fetchingMetadata: return "magnifyingglass"
        case .awaitingSelection: return "checklist"
        case .queued: return "clock"
        case .checking: return "checkmark.shield"
        case .downloading: return "arrow.down"
        case .searchingForPeers: return "antenna.radiowaves.left.and.right"
        case .seeding: return "arrow.up"
        case .paused: return "pause.fill"
        case .seedingStopped: return "checkmark.circle.fill"
        case .error: return "xmark.octagon"
        }
    }

    var tint: Color {
        switch self {
        case .downloading, .fetchingMetadata, .checking: return .blue
        case .seeding, .seedingStopped: return .green
        case .error, .engineUnavailable: return .red
        case .waitingForNetwork, .awaitingSelection: return .orange
        case .paused, .queued, .starting, .searchingForPeers: return .secondary
        }
    }
}

struct StatusBadge: View {
    let state: TransferDisplayState

    var body: some View {
        Label(state.title, systemImage: state.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(state.tint)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .accessibilityLabel("Status: \(state.title)")
    }
}

struct TransferProgressBar: View {
    let progress: Double
    let tint: Color

    var body: some View {
        ProgressView(value: min(1, max(0, progress)))
            .tint(tint)
            .accessibilityLabel("Progress")
            .accessibilityValue(Format.percent(progress))
    }
}

struct EmptyStateView: View {
    let title: String
    let systemImage: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// Banner explaining why transfers are not moving (engine missing, network blocked).
struct EngineStatusBanner: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        if !state.engineRunning {
            banner(icon: "exclamationmark.triangle.fill", color: .red, title: "Torrent engine not running",
                   message: state.engineMessage ?? "Transfers cannot run.")
        } else if case .blocked(let reason) = state.networkDecision, state.hasActiveTransfers {
            banner(icon: "wifi.slash", color: .orange, title: "Transfers paused", message: reason.message
                   + (reason == .offline ? "" : ". Change this in Settings › Network."))
        }
    }

    private func banner(icon: String, color: Color, title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                Text(message).font(.footnote).foregroundStyle(theme.secondaryText)
            }
        }
        .cardStyle()
        .accessibilityElement(children: .combine)
    }
}

struct SpeedSummary: View {
    let down: Int64
    let up: Int64

    var body: some View {
        HStack(spacing: 12) {
            Label(Format.rate(down), systemImage: "arrow.down")
            Label(Format.rate(up), systemImage: "arrow.up")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Download \(Format.rate(down)), upload \(Format.rate(up))")
    }
}

/// Text field for rate limits in KB/s, where empty or 0 means unlimited.
struct RateLimitField: View {
    let title: String
    @Binding var bytesPerSecond: Int

    @State private var text = ""

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("Unlimited", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
                .onSubmit(commit)
                .onChange(of: text) { _, _ in commit() }
            Text("KB/s").foregroundStyle(.secondary)
        }
        .onAppear { text = bytesPerSecond > 0 ? String(bytesPerSecond / 1024) : "" }
        .onChange(of: bytesPerSecond) { _, newValue in
            if (Int(text) ?? 0) * 1024 != newValue {
                text = newValue > 0 ? String(newValue / 1024) : ""
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Leave empty for unlimited")
    }

    private func commit() {
        let digits = text.filter(\.isNumber)
        if digits != text { text = digits }
        let kb = Int(digits.prefix(7)) ?? 0
        let newValue = kb * 1024
        if newValue != bytesPerSecond { bytesPerSecond = newValue }
    }
}
