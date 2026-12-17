import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TorrentdownWidgetBundle: WidgetBundle {
    var body: some Widget {
        TransfersLiveActivity()
    }
}

struct TransfersLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransfersActivityAttributes.self) { context in
            LockScreenTransfersView(state: context.state, accent: accent(context.attributes),
                                    gradient: gradient(context.attributes), isStale: context.isStale)
                .activityBackgroundTint(nil)
                .activitySystemActionForegroundColor(accent(context.attributes))
                .widgetURL(URL(string: "torrentdown://downloads"))
        } dynamicIsland: { context in
            let state = context.state
            let tint = accent(context.attributes)
            let colors = gradient(context.attributes)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(ActivityFormat.percent(state.progress)).monospacedDigit()
                    } icon: {
                        Image(systemName: symbol(state.phase))
                            .foregroundStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if state.showsSpeeds && !context.isStale {
                        Text(ActivityFormat.rate(state.downloadRate))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.headline).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        ActivityGradientBar(progress: state.progress,
                                            colors: context.isStale ? [.gray, .gray] : colors)
                        HStack {
                            Text(context.isStale ? "Not updating — open torrentdown" : state.detail)
                                .lineLimit(1)
                            Spacer()
                            if let eta = state.etaSeconds, state.showsSpeeds, !context.isStale {
                                Text(ActivityFormat.eta(eta)).monospacedDigit()
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: symbol(state.phase))
                    .foregroundStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            } compactTrailing: {
                Text(ActivityFormat.percent(state.progress))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .frame(minWidth: 28)
            } minimal: {
                Gauge(value: state.progress) {
                    Image(systemName: symbol(state.phase))
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(tint)
            }
            .widgetURL(URL(string: "torrentdown://downloads"))
            .keylineTint(tint)
        }
    }

    private func accent(_ attributes: TransfersActivityAttributes) -> Color {
        attributes.accentHex.flatMap(Color.init(hex:)) ?? gradient(attributes)[0]
    }

    private func gradient(_ attributes: TransfersActivityAttributes) -> [Color] {
        let colors = (attributes.gradientHex ?? []).compactMap(Color.init(hex:))
        if colors.count >= 2 { return colors }
        if let accent = attributes.accentHex.flatMap(Color.init(hex:)) { return [accent, accent.opacity(0.7)] }
        return [Color(red: 0.04, green: 0.52, blue: 1), Color(red: 0.48, green: 0.36, blue: 1), Color(red: 1, green: 0.24, blue: 0.6)]
    }
}

func symbol(_ phase: TransfersActivityAttributes.ContentState.Phase) -> String {
    switch phase {
    case .downloading: return "arrow.down.circle.fill"
    case .fetchingMetadata: return "magnifyingglass.circle.fill"
    case .waitingForNetwork: return "wifi.slash"
    case .engineStopped: return "exclamationmark.triangle.fill"
    case .suspended: return "pause.circle.fill"
    case .complete: return "checkmark.circle.fill"
    }
}

struct LockScreenTransfersView: View {
    let state: TransfersActivityAttributes.ContentState
    let accent: Color
    let gradient: [Color]
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol(state.phase))
                    .font(.title3)
                    .foregroundStyle(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.headline)
                        .font(.headline)
                        .lineLimit(1)
                    Text(isStale && state.phase != .suspended ? "Not updating — open torrentdown" : state.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(ActivityFormat.percent(state.progress))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing))
            }
            ActivityGradientBar(progress: state.progress,
                                colors: state.phase == .suspended || isStale ? [.gray, .gray] : gradient)
            HStack(spacing: 12) {
                if state.showsSpeeds && !isStale {
                    Label(ActivityFormat.rate(state.downloadRate), systemImage: "arrow.down")
                    Label(ActivityFormat.rate(state.uploadRate), systemImage: "arrow.up")
                    Spacer()
                    if let eta = state.etaSeconds {
                        Text(ActivityFormat.eta(eta))
                    }
                } else {
                    Text("Updated ") + Text(state.updatedAt, style: .relative) + Text(" ago")
                    Spacer()
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding()
        .accessibilityElement(children: .combine)
    }
}

/// A capsule progress bar filled with the theme gradient.
struct ActivityGradientBar: View {
    let progress: Double
    let colors: [Color]

    var body: some View {
        let value = progress.isFinite ? min(1, max(0, progress)) : 0
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: value > 0 ? max(6, proxy.size.width * value) : 0)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

extension Color {
    /// "#RRGGBB" → Color.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: 1)
    }
}
