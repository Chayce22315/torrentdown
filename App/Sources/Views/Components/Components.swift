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

/// Fixed color pairs for things that aren't tied to the theme.
enum Palette {
    static let download: [Color] = [.blue, .cyan]
    static let upload: [Color] = [.green, .mint]
    static let queue: [Color] = [.purple, .pink]
    static let warning: [Color] = [.orange, .pink]
    static let danger: [Color] = [.red, .pink]
    static let neutral: [Color] = [Color(uiColor: .systemGray), Color(uiColor: .systemGray3)]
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

    /// Two colors that identify the state everywhere (rings, bars, chips).
    var gradientColors: [Color] {
        switch self {
        case .downloading: return Palette.download
        case .fetchingMetadata: return [.indigo, .purple]
        case .checking: return [.teal, .cyan]
        case .starting: return [.cyan, .blue]
        case .searchingForPeers: return [.orange, .yellow]
        case .seeding: return Palette.upload
        case .seedingStopped: return [.mint, .green]
        case .queued: return Palette.queue
        case .paused: return Palette.neutral
        case .awaitingSelection, .waitingForNetwork: return Palette.warning
        case .error, .engineUnavailable: return Palette.danger
        }
    }

    var tint: Color { gradientColors[0] }
}

/// Status chip whose icon pulses while the engine is working on the transfer.
struct StatusBadge: View {
    let state: TransferDisplayState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animate = state.isActive && !reduceMotion
        HStack(spacing: 4) {
            Image(systemName: state.symbol)
                .symbolEffect(.pulse, options: .repeating, isActive: animate && state != .searchingForPeers)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: animate && state == .searchingForPeers)
            Text(state.title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(state.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(state.tint.opacity(0.15), in: Capsule())
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(state.title)")
    }
}

/// Progress bar colored by the transfer's state.
struct TransferProgressBar: View {
    let progress: Double
    let colors: [Color]
    var isActive = false

    var body: some View {
        GradientProgressBar(progress: progress, colors: colors, isActive: isActive)
    }
}

/// Friendly, animated placeholder for empty screens.
struct EmptyStateView: View {
    let title: String
    let systemImage: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            FloatingOrb(systemImage: systemImage, colors: theme.gradientColors, size: 92)
                .padding(.bottom, 6)
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(theme.text)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.callout)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                }
                .buttonStyle(GradientButtonStyle(colors: theme.gradientColors))
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

extension AppState {
    /// Whether `EngineStatusBanner` has something to say.
    var showsStatusBanner: Bool {
        if !engineRunning { return true }
        if case .blocked = networkDecision, hasActiveTransfers { return true }
        return false
    }
}

/// Banner explaining why transfers are not moving (engine missing, network blocked).
struct EngineStatusBanner: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        if !state.engineRunning {
            banner(icon: "exclamationmark.triangle.fill", colors: Palette.danger, title: "Torrent engine not running",
                   message: state.engineMessage ?? "Transfers cannot run.")
        } else if case .blocked(let reason) = state.networkDecision, state.hasActiveTransfers {
            banner(icon: "wifi.slash", colors: Palette.warning, title: "Transfers paused", message: reason.message
                   + (reason == .offline ? "" : ". Change this in Settings › Network."))
        }
    }

    private func banner(icon: String, colors: [Color], title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(systemImage: icon, colors: colors, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold()).foregroundStyle(theme.text)
                Text(message).font(.footnote).foregroundStyle(theme.secondaryText)
            }
        }
        .cardStyle(colors: colors)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

/// Download and upload speed chips that roll their digits as values change.
struct SpeedSummary: View {
    let down: Int64
    let up: Int64

    var body: some View {
        HStack(spacing: 12) {
            SpeedChip(value: Format.rate(down), systemImage: "arrow.down", colors: Palette.download)
            SpeedChip(value: Format.rate(up), systemImage: "arrow.up", colors: Palette.upload)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Download \(Format.rate(down)), upload \(Format.rate(up))")
    }
}

struct SpeedChip: View {
    let value: String
    let systemImage: String
    let colors: [Color]

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            Text(value)
                .contentTransition(.numericText())
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .animation(.snappy, value: value)
    }
}

/// Small colored statistic block (icon, value, caption).
struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String
    let colors: [Color]

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IconTile(systemImage: systemImage, colors: colors, size: 28)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(title)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { GlassCardBackground(colors: colors) }
        .animation(.snappy, value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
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
