import SwiftUI
import UIKit
import TorrentdownCore

/// Resolved theme for views. Colors fall back to iOS semantic colors so the
/// System/Light/Dark presets follow platform conventions and accessibility settings.
struct Theme: Equatable {
    var settings: ThemeSettings

    init(settings: ThemeSettings = ThemeSettings()) {
        self.settings = settings
    }

    private var palette: ThemePalette { settings.palette }

    var accent: Color { palette.accent.map(Color.init(rgba:)) ?? Color.accentColor }
    var background: Color { palette.background.map(Color.init(rgba:)) ?? Color(uiColor: .systemGroupedBackground) }
    var card: Color { palette.card.map(Color.init(rgba:)) ?? Color(uiColor: .secondarySystemGroupedBackground) }
    var text: Color { palette.text.map(Color.init(rgba:)) ?? Color.primary }
    var secondaryText: Color { palette.text.map { Color(rgba: $0).opacity(0.68) } ?? Color.secondary }
    var usesCustomBackground: Bool { palette.background != nil }

    /// Two or three theme colors used for gradients, progress and the ambient background.
    var gradientColors: [Color] {
        let colors = palette.gradient.map(Color.init(rgba:))
        return colors.count >= 2 ? colors : [accent, accent.opacity(0.7)]
    }

    /// Diagonal theme gradient for fills.
    var gradient: LinearGradient {
        LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Left-to-right theme gradient for bars and text.
    var horizontalGradient: LinearGradient {
        LinearGradient(colors: gradientColors, startPoint: .leading, endPoint: .trailing)
    }

    var animatesBackground: Bool { settings.animatedBackground }

    var colorScheme: ColorScheme? {
        switch palette.scheme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var cornerRadius: CGFloat { CGFloat(settings.cornerRadius) }
    var isCompact: Bool { settings.density == .compact }
    var cardPadding: CGFloat { isCompact ? 10 : 16 }
    var rowSpacing: CGFloat { isCompact ? 6 : 10 }
    var listSpacing: CGFloat { isCompact ? 8 : 12 }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme()
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension Color {
    init(rgba: RGBAColor) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension RGBAColor {
    init(color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}

/// Puts the theme's animated color glow behind lists, forms and scroll views.
struct ThemedBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background { AmbientBackground() }
    }
}

/// Glass card container used throughout the app.
struct CardStyle: ViewModifier {
    @Environment(\.theme) private var theme
    var colors: [Color]?

    func body(content: Content) -> some View {
        content
            .padding(theme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { GlassCardBackground(colors: colors ?? theme.gradientColors, highlighted: colors != nil) }
    }
}

/// Translucent list row background so the ambient glow shows through.
struct ThemedRowBackground: View {
    let theme: Theme

    var body: some View {
        if theme.usesCustomBackground {
            theme.card.opacity(0.88)
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }
}

extension View {
    func themedBackground() -> some View { modifier(ThemedBackground()) }
    func cardStyle(colors: [Color]? = nil) -> some View { modifier(CardStyle(colors: colors)) }

    /// Applies the translucent row background used by every themed list.
    func themedRow(_ theme: Theme) -> some View {
        listRowBackground(ThemedRowBackground(theme: theme))
    }
}
