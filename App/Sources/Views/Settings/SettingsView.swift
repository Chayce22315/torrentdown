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
                    NavigationLink { ThemeSettingsView() } label: {
                        LabeledContent { Text(state.settings.theme.preset.title) } label: {
                            Label("Appearance", systemImage: "paintpalette")
                        }
                    }
                }
                .themedRow(theme)

                Section("Transfers") {
                    NavigationLink { BandwidthSettingsView() } label: {
                        LabeledContent { Text(bandwidthSummary) } label: {
                            Label("Bandwidth", systemImage: "speedometer")
                        }
                    }
                    NavigationLink { NetworkSettingsView() } label: {
                        LabeledContent { Text(networkSummary) } label: {
                            Label("Network", systemImage: "network")
                        }
                    }
                    NavigationLink { TrackerSettingsView() } label: {
                        LabeledContent { Text(state.settings.autoManageTrackers ? "Automatic" : "Manual") } label: {
                            Label("Trackers", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    }
                    NavigationLink { SeedingInfoView() } label: {
                        LabeledContent { Text("Until stopped") } label: {
                            Label("Seeding", systemImage: "arrow.up.circle")
                        }
                    }
                }
                .themedRow(theme)

                Section("Privacy & Security") {
                    NavigationLink { NotificationSettingsView() } label: {
                        LabeledContent { Text(state.settings.notifications.enabled ? "On" : "Off") } label: {
                            Label("Notifications & Live Activity", systemImage: "bell.badge")
                        }
                    }
                    NavigationLink { SecuritySettingsView() } label: {
                        LabeledContent { Text(state.settings.appLockEnabled ? "On" : "Off") } label: {
                            Label("App Lock", systemImage: "lock")
                        }
                    }
                }
                .themedRow(theme)

                Section("Data") {
                    NavigationLink { BackupSettingsView() } label: {
                        Label("Backup & Restore", systemImage: "externaldrive.badge.icloud")
                    }
                    NavigationLink { HistoryView() } label: {
                        LabeledContent { Text("\(state.history.count)") } label: {
                            Label("History", systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
                .themedRow(theme)

                Section("About") {
                    NavigationLink { AboutView() } label: {
                        LabeledContent { Text(state.engineRunning ? "Running" : "Not running") } label: {
                            Label("Engine & Limitations", systemImage: "info.circle")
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

struct BandwidthSettingsView: View {
    @EnvironmentObject private var state: AppState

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
            Section {
                Stepper(value: $state.settings.maxActiveDownloads, in: 1...20) {
                    LabeledContent("Simultaneous Downloads", value: "\(state.settings.maxActiveDownloads)")
                }
            } footer: {
                Text("Additional downloads wait in the queue and start automatically. Seeding torrents don't count toward this limit.")
            }
        }
        .navigationTitle("Bandwidth")
    }
}

struct NetworkSettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var network: NetworkMonitor
    @State private var portText = ""

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $state.settings.allowWiFi) { Label("Use Wi-Fi", systemImage: "wifi") }
                Toggle(isOn: $state.settings.allowCellular) { Label("Use Cellular Data", systemImage: "antenna.radiowaves.left.and.right") }
                LabeledContent("Current Connection", value: network.interfaceDescription)
                LabeledContent("Transfers", value: state.networkDecision.isAllowed ? "Allowed" : blockedText)
            } footer: {
                Text("When the current connection isn't allowed, all transfers pause and resume automatically when an allowed connection is available. BitTorrent can use a lot of cellular data.")
            }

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
        }
        .navigationTitle("Network")
        .onAppear { portText = String(state.settings.listenPort) }
    }

    private var blockedText: String {
        if case .blocked(let reason) = state.networkDecision { return reason.message }
        return "Allowed"
    }
}

struct SeedingInfoView: View {
    var body: some View {
        Form {
            Section {
                Label("Seeding starts automatically when a download completes.", systemImage: "arrow.up.circle")
                Label("Seeding never stops automatically, regardless of ratio or time.", systemImage: "infinity")
                Label("Stop seeding at any time from a transfer's details or by swiping it.", systemImage: "stop.circle")
            }
            Section("iOS Background Limits") {
                Text("iOS suspends apps shortly after they leave the screen. While torrentdown is suspended, seeding and downloading pause; they continue when you return. iOS may occasionally give the app extra background time (for example while charging), but this can't be relied on.")
                    .font(.callout)
            }
        }
        .navigationTitle("Seeding")
    }
}
