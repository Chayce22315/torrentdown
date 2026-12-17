import SwiftUI
import TorrentdownCore

enum AppTab: Hashable {
    case downloads, queue, create, files, settings
}

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var security: SecurityManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .downloads

    private var theme: Theme { Theme(settings: state.settings.theme) }

    var body: some View {
        TabView(selection: $tab) {
            DownloadsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
                .tag(AppTab.downloads)
            QueueView()
                .tabItem { Label("Queue", systemImage: "list.number") }
                .tag(AppTab.queue)
                .badge(state.queueRecords.filter { $0.intent == .queued }.count)
            TorrentMakerView()
                .tabItem { Label("Create", systemImage: "wand.and.stars") }
                .tag(AppTab.create)
            FilesView()
                .tabItem { Label("Files", systemImage: "folder") }
                .tag(AppTab.files)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(theme.accent)
        .environment(\.theme, theme)
        .preferredColorScheme(theme.colorScheme)
        .sheet(item: $state.pendingImport) { item in
            AddTorrentSheet(item: item)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.colorScheme)
                .tint(theme.accent)
        }
        .alert(item: $state.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .overlay {
            if security.isLocked {
                LockView()
                    .environment(\.theme, theme)
                    .transition(.opacity)
            } else if state.settings.appLockEnabled && scenePhase != .active {
                // Hide content in the app switcher when the lock is on.
                PrivacyCoverView()
                    .environment(\.theme, theme)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: security.isLocked)
        .sensoryFeedback(.selection, trigger: tab)
        .onChange(of: state.requestedTab) { _, requested in
            guard let requested else { return }
            tab = requested
            state.requestedTab = nil
        }
    }
}

struct LockView: View {
    @EnvironmentObject private var security: SecurityManager
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            AmbientBackground()
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 22) {
                ZStack {
                    PulseRings(colors: theme.gradientColors)
                        .frame(width: 190, height: 190)
                    Circle()
                        .fill(theme.gradient)
                        .frame(width: 104, height: 104)
                        .shadow(color: (theme.gradientColors.last ?? .clear).opacity(0.5), radius: 18, y: 8)
                    Image(systemName: security.isAuthenticating ? "faceid" : "lock.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.pulse, options: .repeating, isActive: security.isAuthenticating && !reduceMotion)
                }
                .accessibilityHidden(true)
                Text("torrentdown is locked")
                    .font(.title2.bold())
                if let error = security.lastError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                Button {
                    Task { await security.unlock() }
                } label: {
                    Label("Unlock", systemImage: "faceid")
                        .frame(minWidth: 150)
                }
                .buttonStyle(GradientButtonStyle(colors: theme.gradientColors))
                .disabled(security.isAuthenticating)
            }
            .padding()
        }
        .task { await security.unlock() }
        .accessibilityElement(children: .contain)
    }
}

struct PrivacyCoverView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Rectangle().fill(theme.gradient).ignoresSafeArea()
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
        }
    }
}
