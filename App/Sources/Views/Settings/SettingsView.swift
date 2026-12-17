import SwiftUI
import TorrentdownCore

/// One global configuration for the whole app.
struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SettingsHero()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    NavigationLink { ThemeSettingsView() } label: {
                        LabeledContent { Text(state.settings.theme.preset.title) } label: {
                            SettingsLabel("Appearance", systemImage: "paintpalette.fill", colors: theme.gradientColors)
                        }
                    }
                }
                .themedRow(theme)

                Section("Transfers") {
                    NavigationLink { BandwidthSettingsView() } label: {
                        LabeledContent { Text(bandwidthSummary) } label: {
                            SettingsLabel("Bandwidth", systemImage: "speedometer", colors: [.green, .teal])
                        }
                    }
                    NavigationLink { NetworkSettingsView() } label: {
                        LabeledContent { Text(networkSummary) } label: {
                            SettingsLabel("Network", systemImage: "network", colors: [.blue, .cyan])
                        }
                    }
                    NavigationLink { TrackerSettingsView() } label: {
                        LabeledContent { Text(state.settings.autoManageTrackers ? "Automatic" : "Manual") } label: {
                            SettingsLabel("Trackers", systemImage: "antenna.radiowaves.left.and.right", colors: [.orange, .yellow])
                        }
                    }
                    NavigationLink { SeedingInfoView() } label: {
                        LabeledContent { Text("Until stopped") } label: {
                            SettingsLabel("Seeding", systemImage: "arrow.up", colors: [.mint, .green])
                        }
                    }
                }
                .themedRow(theme)

                Section("Privacy & Security") {
                    NavigationLink { NotificationSettingsView() } label: {
                        LabeledContent { Text(state.settings.notifications.enabled ? "On" : "Off") } label: {
                            SettingsLabel("Notifications & Live Activity", systemImage: "bell.badge.fill", colors: [.red, .pink])
                        }
                    }
                    NavigationLink { SecuritySettingsView() } label: {
                        LabeledContent { Text(state.settings.appLockEnabled ? "On" : "Off") } label: {
                            SettingsLabel("App Lock", systemImage: "lock.fill", colors: [.indigo, .purple])
                        }
                    }
                }
                .themedRow(theme)

                Section("Data") {
                    NavigationLink { BackupSettingsView() } label: {
                        SettingsLabel("Backup & Restore", systemImage: "externaldrive.fill.badge.icloud", colors: [.cyan, .blue])
                    }
                    NavigationLink { HistoryView() } label: {
                        LabeledContent { Text("\(state.history.count)") } label: {
                            SettingsLabel("History", systemImage: "clock.arrow.circlepath", colors: [.brown, .orange])
                        }
                    }
                }
                .themedRow(theme)

                Section("About") {
                    NavigationLink { AboutView() } label: {
                        LabeledContent { Text(state.engineRunning ? "Running" : "Not running") } label: {
                            SettingsLabel("Engine & Limitations", systemImage: "info", colors: Palette.neutral)
                        }
                    }
                }
                .themedRow(theme)
            }
            .listStyle(.insetGrouped)
            .themedBackground()
            .navigationTitle("Settings")
        }
    }

    private var bandwidthSummary: String {
        let s = state.settings
        if s.globalDownloadLimit == 0 && s.globalUploadLimit == 0 { return "Unlimited" }
        return "Limited"
    }

    private var networkSummary: String {
        switch (state.settings.allowWiFi, state.settings.allowCellular) {
        case (true, true): return "Wi-Fi & Cellular"
        case (true, false): return "Wi-Fi only"
        case (false, true): return "Cellular only"
        case (false, false): return "Off"
        }
    }
}

/// Settings row label with a colored icon tile.
struct SettingsLabel: View {
    let title: String
    let systemImage: String
    let colors: [Color]

    init(_ title: String, systemImage: String, colors: [Color]) {
        self.title = title
        self.systemImage = systemImage
        self.colors = colors
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            IconTile(systemImage: systemImage, colors: colors)
        }
    }
}

/// App identity and live engine status at the top of Settings.
private struct SettingsHero: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.gradient)
                    .shadow(color: (theme.gradientColors.last ?? .clear).opacity(0.45), radius: 12, y: 6)
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text("torrentdown")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(theme.horizontalGradient)
                HStack(spacing: 6) {
                    LiveDot(color: state.engineRunning ? .green : .red, isLive: state.engineRunning)
                    Text(engineText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background { GlassCardBackground(colors: theme.gradientColors, highlighted: true) }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var engineText: String {
        guard state.engineRunning else { return "Engine not running" }
        if case .available(let version) = state.engineAvailability { return "Running · \(version)" }
        return "Running"
    }
}

struct BandwidthSettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                RateLimitField(title: "Download", bytesPerSecond: $state.settings.globalDownloadLimit)
                RateLimitField(title: "Upload", bytesPerSecond: $state.settings.globalUploadLimit)
            } header: {
                Text("Global Limits")
            } footer: {
                Text("Applies to all transfers together. Leave empty for unlimited. Per-transfer limits can be set from a transfer's details.")
            }
            .themedRow(theme)
            Section {
                Stepper(value: $state.settings.maxActiveDownloads, in: 1...20) {
                    LabeledContent("Simultaneous Downloads", value: "\(state.settings.maxActiveDownloads)")
                }
            } footer: {
                Text("Additional downloads wait in the queue and start automatically. Seeding torrents don't count toward this limit.")
            }
            .themedRow(theme)
        }
        .themedBackground()
        .navigationTitle("Bandwidth")
    }
}

struct NetworkSettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var network: NetworkMonitor
    @Environment(\.theme) private var theme
    @State private var portText = ""

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $state.settings.allowWiFi) { SettingsLabel("Use Wi-Fi", systemImage: "wifi", colors: [.blue, .cyan]) }
                Toggle(isOn: $state.settings.allowCellular) {
                    SettingsLabel("Use Cellular Data", systemImage: "antenna.radiowaves.left.and.right", colors: [.green, .mint])
                }
                LabeledContent("Current Connection", value: network.interfaceDescription)
                LabeledContent("Transfers", value: state.networkDecision.isAllowed ? "Allowed" : blockedText)
            } footer: {
                Text("When the current connection isn't allowed, all transfers pause and resume automatically when an allowed connection is available. BitTorrent can use a lot of cellular data.")
            }
            .themedRow(theme)

            Section {
                Toggle("DHT", isOn: $state.settings.enableDHT)
                Toggle("Local Peer Discovery", isOn: $state.settings.enableLSD)
                Toggle("UPnP Port Mapping", isOn: $state.settings.enableUPnP)
                Toggle("NAT-PMP Port Mapping", isOn: $state.settings.enableNATPMP)
            } header: {
                Text("Peer Discovery")
            } footer: {
                Text("DHT finds peers without trackers (needed for most magnet links). To join it, libtorrent contacts its default bootstrap node, dht.libtorrent.org. Local Peer Discovery, UPnP and NAT-PMP talk to devices on your local network and will trigger iOS's Local Network permission prompt. Private torrents never use DHT or local discovery.")
            }
            .themedRow(theme)

            Section {
                HStack {
                    Text("Listening Port")
                    Spacer()
                    TextField("6881", text: $portText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                        .onChange(of: portText) { _, value in
                            let digits = value.filter(\.isNumber)
                            if let port = Int(digits.prefix(5)), (1...65535).contains(port) {
                                state.settings.listenPort = port
                            }
                        }
                }
            } footer: {
                Text("Incoming connections rarely reach a phone, so this mostly affects Wi-Fi networks with port forwarding.")
            }
            .themedRow(theme)
        }
        .themedBackground()
        .navigationTitle("Network")
        .onAppear { portText = String(state.settings.listenPort) }
    }

    private var blockedText: String {
        if case .blocked(let reason) = state.networkDecision { return reason.message }
        return "Allowed"
    }
}

struct SeedingInfoView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            Section {
                SettingsLabel("Seeding starts automatically when a download completes.", systemImage: "arrow.up", colors: Palette.upload)
                SettingsLabel("Seeding never stops automatically, regardless of ratio or time.", systemImage: "infinity", colors: [.purple, .pink])
                SettingsLabel("Stop seeding at any time from a transfer's details or by swiping it.", systemImage: "stop.fill", colors: Palette.danger)
            }
            .themedRow(theme)
            Section("iOS Background Limits") {
                Text("iOS suspends apps shortly after they leave the screen. While torrentdown is suspended, seeding and downloading pause; they continue when you return. iOS may occasionally give the app extra background time (for example while charging), but this can't be relied on.")
                    .font(.callout)
            }
            .themedRow(theme)
        }
        .themedBackground()
        .navigationTitle("Seeding")
    }
}
