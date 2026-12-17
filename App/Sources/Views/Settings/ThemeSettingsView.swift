import SwiftUI
import TorrentdownCore

struct ThemeSettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var currentTheme
    @Namespace private var selection

    private var theme: Binding<ThemeSettings> { $state.settings.theme }

    var body: some View {
        Form {
            Section {
                ThemePreviewCard()
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            }
            .themedRow(currentTheme)

            Section("Theme") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 12) {
                    ForEach(ThemePreset.allCases) { preset in
                        Button {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
                                state.settings.theme.preset = preset
                            }
                        } label: {
                            PresetSwatch(preset: preset, accent: state.settings.theme.accent,
                                         isSelected: state.settings.theme.preset == preset, namespace: selection)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.title)
                        .accessibilityAddTraits(state.settings.theme.preset == preset ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
                .sensoryFeedback(.selection, trigger: state.settings.theme.preset)
            }
            .themedRow(currentTheme)

            Section {
                Toggle(isOn: theme.animatedBackground) {
                    SettingsLabel("Animated Background", systemImage: "sparkles", colors: currentTheme.gradientColors)
                }
            } footer: {
                Text("A soft glow in your theme's colors drifts behind every screen. It stays still when Reduce Motion is on.")
            }
            .themedRow(currentTheme)

            Section {
                Toggle("Custom Accent Color", isOn: Binding(
                    get: { state.settings.theme.accent != nil },
                    set: { state.settings.theme.accent = $0 ? (state.settings.theme.accent ?? RGBAColor(hex: "#0A84FF")) : nil }
                ))
                if state.settings.theme.accent != nil {
                    ColorPicker("Accent", selection: colorBinding(\.accent, fallback: RGBAColor(hex: "#0A84FF")!), supportsOpacity: false)
                }
            } header: {
                Text("Accent")
            } footer: {
                Text("Used for buttons, progress and highlights in every theme. A custom accent also recolors the gradients.")
            }
            .themedRow(currentTheme)

            if state.settings.theme.preset == .custom {
                Section {
                    Toggle("Dark Appearance", isOn: theme.customIsDark)
                    ColorPicker("Background", selection: requiredColor(\.customBackground), supportsOpacity: false)
                    ColorPicker("Cards", selection: requiredColor(\.customCard), supportsOpacity: false)
                    ColorPicker("Text", selection: requiredColor(\.customText), supportsOpacity: false)
                    if state.settings.theme.customContrastIsLow {
                        Label("Text contrast is low and may be hard to read.", systemImage: "eye.trianglebadge.exclamationmark")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                } header: {
                    Text("Custom Colors")
                } footer: {
                    Text("Dark Appearance controls system elements such as keyboards and menus.")
                }
                .themedRow(currentTheme)
            }

            Section("Layout") {
                Picker("Density", selection: theme.density) {
                    ForEach(LayoutDensity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading) {
                    LabeledContent("Corner Radius", value: "\(Int(state.settings.theme.cornerRadius)) pt")
                    Slider(value: theme.cornerRadius, in: ThemeSettings.cornerRadiusRange, step: 1)
                        .accessibilityLabel("Corner radius")
                }
            }
            .themedRow(currentTheme)

            Section {
                Button("Reset Appearance", role: .destructive) {
                    withAnimation(.easeInOut) { state.settings.theme = ThemeSettings() }
                }
            }
            .themedRow(currentTheme)
        }
        .themedBackground()
        .navigationTitle("Appearance")
    }

    private func colorBinding(_ keyPath: WritableKeyPath<ThemeSettings, RGBAColor?>, fallback: RGBAColor) -> Binding<Color> {
        Binding(
            get: { Color(rgba: state.settings.theme[keyPath: keyPath] ?? fallback) },
            set: { state.settings.theme[keyPath: keyPath] = RGBAColor(color: $0) }
        )
    }

    private func requiredColor(_ keyPath: WritableKeyPath<ThemeSettings, RGBAColor>) -> Binding<Color> {
        Binding(
            get: { Color(rgba: state.settings.theme[keyPath: keyPath]) },
            set: { state.settings.theme[keyPath: keyPath] = RGBAColor(color: $0) }
        )
    }
}

/// A tappable miniature of a theme preset.
private struct PresetSwatch: View {
    let preset: ThemePreset
    let accent: RGBAColor?
    let isSelected: Bool
    let namespace: Namespace.ID

    var body: some View {
        let palette = ThemeSettings(preset: preset, accent: accent).palette
        let colors = palette.gradient.map(Color.init(rgba:))
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(background(palette))
                Circle()
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 34, height: 34)
                    .shadow(color: (colors.last ?? .clear).opacity(0.5), radius: 6, y: 3)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(height: 64)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                                      lineWidth: 3)
                        .matchedGeometryEffect(id: "selectedPreset", in: namespace)
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
            }
            .scaleEffect(isSelected ? 1.04 : 1)
            Text(preset.title)
                .font(.caption.weight(isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .contentShape(Rectangle())
    }

    private func background(_ palette: ThemePalette) -> AnyShapeStyle {
        if let background = palette.background {
            return AnyShapeStyle(Color(rgba: background))
        }
        switch preset {
        case .light: return AnyShapeStyle(Color.white)
        case .dark: return AnyShapeStyle(Color.black)
        default:
            // System follows the device, so show both halves.
            return AnyShapeStyle(LinearGradient(colors: [.white, .black], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}

/// Live preview of a transfer card in the current theme.
private struct ThemePreviewCard: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let theme = Theme(settings: state.settings.theme)
        VStack(alignment: .leading, spacing: theme.rowSpacing) {
            Text("Preview").font(.caption.bold()).foregroundStyle(theme.secondaryText)
            HStack(spacing: 14) {
                ZStack {
                    ProgressRing(progress: 0.62, colors: Palette.download, lineWidth: 5, isActive: true)
                    Image(systemName: "arrow.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: Palette.download, startPoint: .top, endPoint: .bottom))
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: theme.rowSpacing) {
                    Text("Example Linux ISO").font(.headline).foregroundStyle(theme.text)
                    GradientProgressBar(progress: 0.62, colors: Palette.download, isActive: true)
                    HStack {
                        StatusBadge(state: .downloading)
                        Spacer()
                        Text("62%").font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryText)
                    }
                }
            }
            .padding(theme.cardPadding)
            .background { GlassCardBackground(colors: Palette.download, highlighted: true) }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: max(4, theme.cornerRadius), style: .continuous)
                .fill(theme.background)
                .overlay {
                    RoundedRectangle(cornerRadius: max(4, theme.cornerRadius), style: .continuous)
                        .fill(LinearGradient(colors: theme.gradientColors.map { $0.opacity(0.3) },
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        }
        .environment(\.theme, theme)
        .environment(\.colorScheme, theme.colorScheme ?? systemScheme)
        .animation(.easeInOut(duration: 0.3), value: theme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Theme preview")
    }
}
