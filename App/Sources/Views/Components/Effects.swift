import SwiftUI

// Colorful, animated building blocks shared by every screen. All motion stops when
// the system asks to reduce motion, and decorative views are hidden from VoiceOver.

// MARK: - Ambient background

/// Soft glowing blobs in the theme's colors that slowly drift behind the content.
struct AmbientBackground: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let colors = theme.gradientColors
        let base = theme.background
        let intensity = colorScheme == .dark ? 0.42 : 0.26
        let animate = theme.animatesBackground && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animate || scenePhase != .active)) { timeline in
            let time = animate ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
                let radius: CGFloat = max(size.width, size.height) * 0.55
                for (index, color) in colors.enumerated() {
                    let i = Double(index)
                    let speed: Double = 0.045 + i * 0.012
                    let angle: Double = time * speed + i * 2.1
                    let fx: Double = 0.5 + 0.42 * cos(angle + i)
                    let fy: Double = 0.28 + i * 0.22 + 0.12 * sin(angle * 1.3)
                    let center = CGPoint(x: size.width * CGFloat(fx), y: size.height * CGFloat(fy))
                    let gradient = Gradient(colors: [color.opacity(intensity), color.opacity(0)])
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect),
                                 with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius))
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Cards

/// Frosted card with a faint wash and border in the given colors.
struct GlassCardBackground: View {
    @Environment(\.theme) private var theme
    var colors: [Color]
    var highlighted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
        let fill: AnyShapeStyle = theme.usesCustomBackground
            ? AnyShapeStyle(theme.card.opacity(0.9))
            : AnyShapeStyle(Material.regular)
        shape
            .fill(fill)
            .overlay {
                shape.fill(LinearGradient(colors: colors.map { $0.opacity(highlighted ? 0.16 : 0.07) },
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: colors.map { $0.opacity(highlighted ? 0.65 : 0.25) },
                                                  startPoint: .topLeading, endPoint: .bottomTrailing),
                                   lineWidth: 1)
            }
            .shadow(color: (colors.first ?? .clear).opacity(highlighted ? 0.28 : 0.1), radius: highlighted ? 14 : 8, y: 5)
    }
}

// MARK: - Progress

/// Capsule progress bar with a gradient fill, a glow, and a moving shine while active.
struct GradientProgressBar: View {
    var progress: Double
    var colors: [Color]
    var isActive = false
    var height: CGFloat = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let value = progress.isFinite ? min(1, max(0, progress)) : 0
        GeometryReader { proxy in
            let width = value > 0 ? max(height, proxy.size.width * value) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .overlay {
                        if isActive && !reduceMotion && width > 0 {
                            ShineOverlay().clipShape(Capsule())
                        }
                    }
                    .shadow(color: (colors.last ?? .clear).opacity(isActive ? 0.5 : 0), radius: 5)
            }
        }
        .frame(height: height)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: value)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(Format.percent(value))
    }
}

/// A bright band sweeping left to right.
private struct ShineOverlay: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let period: Double = 1.8
            let phase = CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
            GeometryReader { proxy in
                let band: CGFloat = max(24, proxy.size.width * 0.4)
                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.55), .white.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: band)
                    .offset(x: phase * (proxy.size.width + band) - band)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Circular progress with an angular gradient and an orbiting spark while active.
struct ProgressRing: View {
    var progress: Double
    var colors: [Color]
    var lineWidth: CGFloat = 6
    var isActive = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let value = progress.isFinite ? min(1, max(0, progress)) : 0
        let ringColors = colors + [colors.first ?? .accentColor]
        ZStack {
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: value)
                .stroke(AngularGradient(colors: ringColors, center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: (colors.last ?? .clear).opacity(isActive ? 0.45 : 0), radius: 4)
            if isActive && !reduceMotion {
                OrbitSpark(lineWidth: lineWidth)
            }
        }
        .animation(.spring(response: 0.7, dampingFraction: 0.85), value: value)
        .accessibilityHidden(true)
    }
}

private struct OrbitSpark: View {
    var lineWidth: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let period = 2.2
            let degrees = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 360
            Circle()
                .trim(from: 0, to: 0.14)
                .stroke(AngularGradient(colors: [.white.opacity(0), .white.opacity(0.85)], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(50)),
                        style: StrokeStyle(lineWidth: max(1.5, lineWidth * 0.55), lineCap: .round))
                .rotationEffect(.degrees(degrees - 90))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Icons and decorations

/// Settings-style rounded square with a gradient fill and a white symbol.
struct IconTile: View {
    let systemImage: String
    let colors: [Color]
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A gradient orb with a symbol that gently floats.
struct FloatingOrb: View {
    let systemImage: String
    let colors: [Color]
    var size: CGFloat = 96

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: (colors.last ?? .clear).opacity(0.45), radius: size * 0.2, y: size * 0.08)
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .center))
                .padding(size * 0.06)
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .phaseAnimator(reduceMotion ? [false] : [false, true]) { content, raised in
            content
                .offset(y: raised ? -7 : 4)
                .rotationEffect(.degrees(raised ? 4 : -4))
        } animation: { _ in
            .easeInOut(duration: 1.9)
        }
        .accessibilityHidden(true)
    }
}

/// Rings expanding outward like a radar, used while searching or waiting.
struct PulseRings: View {
    let colors: [Color]
    var count = 3

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<count, id: \.self) { index in
                    let phase: Double = reduceMotion
                        ? Double(index + 1) / Double(count + 1)
                        : (time / 2.6 + Double(index) / Double(count)).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 2)
                        .scaleEffect(CGFloat(0.3 + phase * 0.7))
                        .opacity(1 - phase)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small dot that breathes while something is live.
struct LiveDot: View {
    let color: Color
    var isLive = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .background {
                if isLive && !reduceMotion {
                    Circle()
                        .fill(color.opacity(0.5))
                        .phaseAnimator([false, true]) { content, expanded in
                            content
                                .scaleEffect(expanded ? 2.4 : 1)
                                .opacity(expanded ? 0 : 0.8)
                        } animation: { expanded in
                            expanded ? Animation.easeOut(duration: 1.3) : Animation.linear(duration: 0.01)
                        }
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// Prominent capsule button filled with a gradient; springs when pressed.
struct GradientButtonStyle: ButtonStyle {
    var colors: [Color]

    func makeBody(configuration: Configuration) -> some View {
        GradientButtonBody(configuration: configuration, colors: colors)
    }
}

private struct GradientButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let colors: [Color]
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 13)
            .background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: (colors.last ?? .clear).opacity(isEnabled ? 0.4 : 0), radius: 12, y: 5)
            .saturation(isEnabled ? 1 : 0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1) : 0.55)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Charts

/// Line chart of recent values with a gradient stroke and soft fill.
struct Sparkline: View {
    let values: [Double]
    let colors: [Color]
    var lineWidth: CGFloat = 2.5

    var body: some View {
        GeometryReader { proxy in
            let points = Self.points(for: values, in: proxy.size)
            ZStack {
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        for point in points { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [(colors.first ?? .accentColor).opacity(0.35), .clear],
                                         startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() { path.addLine(to: point) }
                    }
                    .stroke(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }

    static func points(for values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1, size.width > 0, size.height > 0 else { return [] }
        let peak = max(values.max() ?? 0, 1)
        let step = size.width / CGFloat(values.count - 1)
        let usable = size.height - 4
        return values.enumerated().map { index, value in
            let ratio = CGFloat(max(0, value) / peak)
            return CGPoint(x: CGFloat(index) * step, y: 2 + usable * (1 - ratio))
        }
    }
}
