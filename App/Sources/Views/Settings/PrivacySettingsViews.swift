import SwiftUI
import UIKit
import TorrentdownCore

struct NotificationSettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var liveActivities: LiveActivityManager
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                Toggle("Transfer Notifications", isOn: Binding(
                    get: { state.settings.notifications.enabled },
                    set: { enable($0) }
                ))
                LabeledContent("iOS Permission", value: notifications.statusDescription)
                if notifications.authorizationStatus == .denied {
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            } footer: {
                Text("Notifications are sent while torrentdown is running. iOS suspends the app in the background, so events that happen while it's suspended are reported when you return, and delivery always depends on your iOS notification settings and Focus modes.")
            }

            Section {
                Toggle("Show Download Progress", isOn: $state.settings.liveActivitiesEnabled)
                if !liveActivities.systemEnabled {
                    Label("Live Activities are turned off for torrentdown in iOS Settings.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                if let error = liveActivities.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Live Activity")
            } footer: {
                Text("Shows overall download progress, speed and time remaining on the Lock Screen and in the Dynamic Island while downloads are active. It can only update while torrentdown is running: when the app is in the background it shows that transfers are paused. Torrent names are hidden while App Lock is on.")
            }

            if state.settings.notifications.enabled {
                Section("Notify Me When a Transfer…") {
                    Toggle("Is Added", isOn: $state.settings.notifications.added)
                    Toggle("Starts Downloading", isOn: $state.settings.notifications.started)
                    Toggle("Is Paused", isOn: $state.settings.notifications.paused)
                    Toggle("Is Resumed", isOn: $state.settings.notifications.resumed)
                    Toggle("Completes", isOn: $state.settings.notifications.completed)
                    Toggle("Starts Seeding", isOn: $state.settings.notifications.seedingStarted)
                    Toggle("Stops Seeding", isOn: $state.settings.notifications.seedingStopped)
                    Toggle("Has an Error", isOn: $state.settings.notifications.errors)
                }
            }
        }
        .navigationTitle("Notifications")
        .task {
            await notifications.refreshStatus()
            liveActivities.refreshAuthorization()
        }
    }

    private func enable(_ on: Bool) {
        guard on else {
            state.settings.notifications.enabled = false
            return
        }
        Task {
            // Permission is requested only when the user turns notifications on.
            if notifications.authorizationStatus == .notDetermined {
                await notifications.requestAuthorization()
            }
            state.settings.notifications.enabled = notifications.canDeliver
            if !notifications.canDeliver {
                state.alert = AppAlert(title: "Notifications Are Off",
                                       message: "Allow notifications for torrentdown in iOS Settings to receive transfer alerts.")
            }
        }
    }
}

struct SecuritySettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var security: SecurityManager

    private let graceOptions: [(String, Int)] = [("Immediately", 0), ("After 1 minute", 60), ("After 5 minutes", 300), ("After 15 minutes", 900)]

    var body: some View {
        let capability = security.capability()
        Form {
            Section {
                Toggle(isOn: Binding(get: { state.settings.appLockEnabled }, set: { toggleLock($0) })) {
                    Label("Require \(capability.label)", systemImage: "lock")
                }
                .disabled(!capability.canLock && !state.settings.appLockEnabled)
                if case .unavailable(let reason) = capability {
                    Text(reason).font(.footnote).foregroundStyle(.orange)
                }
                if state.settings.appLockEnabled {
                    Picker("Require Unlock", selection: $state.settings.lockGracePeriod) {
                        ForEach(graceOptions, id: \.1) { option in
                            Text(option.0).tag(option.1)
                        }
                    }
                }
                if let error = security.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                Text("When on, torrentdown asks for Face ID, Touch ID or your device passcode when opening the app, and hides its content in the app switcher. Transfers keep running while the app is locked.")
            }

            Section("Privacy") {
                Label("No analytics, tracking or advertising.", systemImage: "hand.raised")
                Label("No accounts. Settings and history stay on this device unless you export a backup.", systemImage: "iphone")
                Label("Network traffic is limited to the trackers, peers and DHT nodes of torrents you add.", systemImage: "network")
                Label("BitTorrent is a public protocol: peers in a swarm can see your IP address.", systemImage: "eye")
            }
            .font(.callout)
        }
        .navigationTitle("App Lock")
    }

    private func toggleLock(_ on: Bool) {
        Task {
            let reason = on ? "Turn on the app lock" : "Turn off the app lock"
            if await security.authenticate(reason: reason) {
                state.settings.appLockEnabled = on
            }
        }
    }
}

struct TrackerSettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var newTracker = ""
    @State private var rejection: String?

    var body: some View {
        Form {
            Section {
                Toggle("Automatic Tracker Management", isOn: $state.settings.autoManageTrackers)
                Toggle("Announce to All Trackers", isOn: $state.settings.announceToAllTrackers)
            } footer: {
                Text("Automatic management validates and de-duplicates every torrent's trackers and drops unsafe ones (non-http/udp schemes, local addresses, embedded passwords). Announcing to all trackers finds peers faster at the cost of a little more traffic.")
            }

            Section {
                Toggle("Add My Trackers to New Public Torrents", isOn: $state.settings.addDefaultTrackersToPublicTorrents)
                    .disabled(!state.settings.autoManageTrackers)
                ForEach(state.settings.defaultTrackers, id: \.self) { tracker in
                    Text(tracker).font(.callout.monospaced()).lineLimit(1)
                }
                .onDelete { state.settings.defaultTrackers.remove(atOffsets: $0) }
                HStack {
                    TextField("udp://tracker.example.org:6969/announce", text: $newTracker)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.callout.monospaced())
                    Button("Add", action: add)
                        .disabled(newTracker.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let rejection {
                    Text(rejection).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("My Trackers")
            } footer: {
                Text("torrentdown ships with no tracker list. Trackers you add here are only used if you turn on the option above, and never for private torrents.")
            }
        }
        .navigationTitle("Trackers")
    }

    private func add() {
        switch TrackerValidator.validate(newTracker) {
        case .success(let url):
            if !state.settings.defaultTrackers.contains(url) { state.settings.defaultTrackers.append(url) }
            newTracker = ""
            rejection = nil
        case .failure(let reason):
            rejection = reason.localizedReason
        }
    }
}
