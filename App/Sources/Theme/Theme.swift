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

/// Applies the theme's background behind lists and scroll views.
struct ThemedBackground: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if theme.usesCustomBackground {
            content
                .scrollContentBackground(.hidden)
                .background(theme.background.ignoresSafeArea())
        } else {
            content
        }
    }
}

/// Card container used throughout the app.
struct CardStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(theme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
    }
}

extension View {
    func themedBackground() -> some View { modifier(ThemedBackground()) }
    func cardStyle() -> some View { modifier(CardStyle()) }

    /// Applies list row colors for custom themes.
    func themedRow(_ theme: Theme) -> some View {
        listRowBackground(theme.usesCustomBackground ? theme.card : nil)
    }
}
