import SwiftUI
import TorrentdownCore

struct ThemeSettingsView: View {
    @EnvironmentObject private var state: AppState

    private var theme: Binding<ThemeSettings> { $state.settings.theme }

    var body: some View {
        Form {
            Section {
                ThemePreviewCard()
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            }

            Section("Theme") {
                Picker("Theme", selection: theme.preset) {
                    ForEach(ThemePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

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
                Text("Used for buttons, progress and highlights in every theme.")
            }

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

            Section {
                Button("Reset Appearance", role: .destructive) {
                    state.settings.theme = ThemeSettings()
                }
            }
        }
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

/// Live preview of a transfer card in the current theme.
private struct ThemePreviewCard: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let theme = Theme(settings: state.settings.theme)
        VStack(alignment: .leading, spacing: theme.rowSpacing) {
            Text("Preview").font(.caption.bold()).foregroundStyle(theme.secondaryText)
            VStack(alignment: .leading, spacing: theme.rowSpacing) {
                Text("Example Linux ISO").font(.headline).foregroundStyle(theme.text)
                ProgressView(value: 0.62).tint(theme.accent)
                HStack {
                    Label("Downloading", systemImage: "arrow.down").font(.caption.bold()).foregroundStyle(theme.accent)
                    Spacer()
                    Text("62%").font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryText)
                }
            }
            .padding(theme.cardPadding)
            .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous))
        }
        .padding(12)
        .background(theme.background, in: RoundedRectangle(cornerRadius: max(4, theme.cornerRadius), style: .continuous))
        .environment(\.colorScheme, theme.colorScheme ?? systemScheme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Theme preview")
    }
}
