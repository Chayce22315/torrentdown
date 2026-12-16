import Foundation

// MARK: - Colors and themes

public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    /// Accepts "#RGB", "#RRGGBB" or "#RRGGBBAA" (hash optional).
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let bytes = Hex.decode(s) else { return nil }
        self.init(red: Double(bytes[0]) / 255, green: Double(bytes[1]) / 255, blue: Double(bytes[2]) / 255,
                  alpha: bytes.count == 4 ? Double(bytes[3]) / 255 : 1)
    }

    public var hexString: String {
        let r = UInt8((red * 255).rounded()), g = UInt8((green * 255).rounded()), b = UInt8((blue * 255).rounded())
        return "#" + Hex.encode([r, g, b]).uppercased()
    }

    /// WCAG relative luminance.
    public var relativeLuminance: Double {
        func channel(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// WCAG contrast ratio between two opaque colors (1...21).
    public static func contrastRatio(_ a: RGBAColor, _ b: RGBAColor) -> Double {
        let la = a.relativeLuminance, lb = b.relativeLuminance
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func clamp(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }
}

public enum ThemePreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case system, light, dark, midnight, oledBlack, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        case .midnight: return "Midnight"
        case .oledBlack: return "OLED Black"
        case .custom: return "Custom"
        }
    }
}

public enum ColorSchemePreference: String, Codable, Sendable {
    case system, light, dark
}

public enum LayoutDensity: String, Codable, CaseIterable, Sendable, Identifiable {
    case compact, comfortable
    public var id: String { rawValue }
    public var title: String { self == .compact ? "Compact" : "Comfortable" }
}

/// Resolved colors. `nil` means "use the platform's semantic color".
public struct ThemePalette: Equatable, Sendable {
    public var scheme: ColorSchemePreference
    public var accent: RGBAColor?
    public var background: RGBAColor?
    public var card: RGBAColor?
    public var text: RGBAColor?
}

public struct ThemeSettings: Codable, Equatable, Sendable {
    public var preset: ThemePreset
    /// Accent override applied on top of any preset.
    public var accent: RGBAColor?
    public var customIsDark: Bool
    public var customBackground: RGBAColor
    public var customCard: RGBAColor
    public var customText: RGBAColor
    public var cornerRadius: Double
    public var density: LayoutDensity

    public static let cornerRadiusRange: ClosedRange<Double> = 0...28

    public init(preset: ThemePreset = .system, accent: RGBAColor? = nil, customIsDark: Bool = true,
                customBackground: RGBAColor = RGBAColor(hex: "#101418")!,
                customCard: RGBAColor = RGBAColor(hex: "#1C232B")!,
                customText: RGBAColor = RGBAColor(hex: "#F2F5F8")!,
                cornerRadius: Double = 14, density: LayoutDensity = .comfortable) {
        self.preset = preset
        self.accent = accent
        self.customIsDark = customIsDark
        self.customBackground = customBackground
        self.customCard = customCard
        self.customText = customText
        self.cornerRadius = min(Self.cornerRadiusRange.upperBound, max(Self.cornerRadiusRange.lowerBound, cornerRadius))
        self.density = density
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ThemeSettings()
        self.init(
            preset: (try? c.decodeIfPresent(ThemePreset.self, forKey: .preset)) ?? d.preset,
            accent: (try? c.decodeIfPresent(RGBAColor.self, forKey: .accent)) ?? nil,
            customIsDark: (try? c.decodeIfPresent(Bool.self, forKey: .customIsDark)) ?? d.customIsDark,
            customBackground: (try? c.decodeIfPresent(RGBAColor.self, forKey: .customBackground)) ?? d.customBackground,
            customCard: (try? c.decodeIfPresent(RGBAColor.self, forKey: .customCard)) ?? d.customCard,
            customText: (try? c.decodeIfPresent(RGBAColor.self, forKey: .customText)) ?? d.customText,
            cornerRadius: (try? c.decodeIfPresent(Double.self, forKey: .cornerRadius)) ?? d.cornerRadius,
            density: (try? c.decodeIfPresent(LayoutDensity.self, forKey: .density)) ?? d.density
        )
    }

    public var palette: ThemePalette {
        switch preset {
        case .system:
            return ThemePalette(scheme: .system, accent: accent, background: nil, card: nil, text: nil)
        case .light:
            return ThemePalette(scheme: .light, accent: accent, background: nil, card: nil, text: nil)
        case .dark:
            return ThemePalette(scheme: .dark, accent: accent, background: nil, card: nil, text: nil)
        case .midnight:
            return ThemePalette(scheme: .dark, accent: accent ?? RGBAColor(hex: "#8C9BFF"),
                                background: RGBAColor(hex: "#0B1026"), card: RGBAColor(hex: "#161D3F"),
                                text: RGBAColor(hex: "#E7EAF7"))
        case .oledBlack:
            return ThemePalette(scheme: .dark, accent: accent ?? RGBAColor(hex: "#0A84FF"),
                                background: RGBAColor(red: 0, green: 0, blue: 0), card: RGBAColor(hex: "#111111"),
                                text: RGBAColor(red: 1, green: 1, blue: 1))
        case .custom:
            return ThemePalette(scheme: customIsDark ? .dark : .light, accent: accent,
                                background: customBackground, card: customCard, text: customText)
        }
    }

    /// Custom text-on-card contrast below WCAG AA (4.5:1) is flagged in the editor.
    public var customContrastIsLow: Bool {
        RGBAColor.contrastRatio(customText, customCard) < 4.5 || RGBAColor.contrastRatio(customText, customBackground) < 4.5
    }
}

// MARK: - App settings

public struct NotificationPreferences: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var added: Bool
    public var started: Bool
    public var paused: Bool
    public var resumed: Bool
    public var completed: Bool
    public var seedingStarted: Bool
    public var seedingStopped: Bool
    public var errors: Bool

    public init(enabled: Bool = false, added: Bool = true, started: Bool = true, paused: Bool = true,
                resumed: Bool = true, completed: Bool = true, seedingStarted: Bool = true,
                seedingStopped: Bool = true, errors: Bool = true) {
        self.enabled = enabled
        self.added = added
        self.started = started
        self.paused = paused
        self.resumed = resumed
        self.completed = completed
        self.seedingStarted = seedingStarted
        self.seedingStopped = seedingStopped
        self.errors = errors
    }
}

public enum TransferNotificationKind: String, Codable, CaseIterable, Sendable {
    case added, started, paused, resumed, completed, seedingStarted, seedingStopped, error

    public func isEnabled(in prefs: NotificationPreferences) -> Bool {
        guard prefs.enabled else { return false }
        switch self {
        case .added: return prefs.added
        case .started: return prefs.started
        case .paused: return prefs.paused
        case .resumed: return prefs.resumed
        case .completed: return prefs.completed
        case .seedingStarted: return prefs.seedingStarted
        case .seedingStopped: return prefs.seedingStopped
        case .error: return prefs.errors
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var theme: ThemeSettings
    /// Global limits in bytes per second (0 = unlimited).
    public var globalDownloadLimit: Int
    public var globalUploadLimit: Int
    public var maxActiveDownloads: Int
    public var allowWiFi: Bool
    public var allowCellular: Bool
    public var autoManageTrackers: Bool
    public var addDefaultTrackersToPublicTorrents: Bool
    public var defaultTrackers: [String]
    public var announceToAllTrackers: Bool
    public var enableDHT: Bool
    public var enableLSD: Bool
    public var enableUPnP: Bool
    public var enableNATPMP: Bool
    public var listenPort: Int
    public var notifications: NotificationPreferences
    public var appLockEnabled: Bool
    /// Seconds in background before the lock is required again.
    public var lockGracePeriod: Int
    public var automaticICloudBackup: Bool
    /// Show download progress as a Live Activity (Lock Screen / Dynamic Island).
    public var liveActivitiesEnabled: Bool
    public var sortMode: TransferSortMode
    public var sortAscending: Bool

    public init() {
        theme = ThemeSettings()
        globalDownloadLimit = 0
        globalUploadLimit = 0
        maxActiveDownloads = 3
        allowWiFi = true
        allowCellular = false
        autoManageTrackers = true
        addDefaultTrackersToPublicTorrents = false
        defaultTrackers = []
        announceToAllTrackers = true
        enableDHT = true
        enableLSD = false
        enableUPnP = false
        enableNATPMP = false
        listenPort = 6881
        notifications = NotificationPreferences()
        appLockEnabled = false
        lockGracePeriod = 0
        automaticICloudBackup = false
        liveActivitiesEnabled = true
        sortMode = .manual
        sortAscending = true
    }

    /// Tolerant decoding so settings saved by older versions keep working.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ current: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? current
        }
        theme = value(.theme, theme)
        globalDownloadLimit = max(0, value(.globalDownloadLimit, globalDownloadLimit))
        globalUploadLimit = max(0, value(.globalUploadLimit, globalUploadLimit))
        maxActiveDownloads = min(20, max(1, value(.maxActiveDownloads, maxActiveDownloads)))
        allowWiFi = value(.allowWiFi, allowWiFi)
        allowCellular = value(.allowCellular, allowCellular)
        autoManageTrackers = value(.autoManageTrackers, autoManageTrackers)
        addDefaultTrackersToPublicTorrents = value(.addDefaultTrackersToPublicTorrents, addDefaultTrackersToPublicTorrents)
        defaultTrackers = TrackerValidator.sanitize(value(.defaultTrackers, defaultTrackers)).accepted
        announceToAllTrackers = value(.announceToAllTrackers, announceToAllTrackers)
        enableDHT = value(.enableDHT, enableDHT)
        enableLSD = value(.enableLSD, enableLSD)
        enableUPnP = value(.enableUPnP, enableUPnP)
        enableNATPMP = value(.enableNATPMP, enableNATPMP)
        let port = value(.listenPort, listenPort)
        listenPort = (0...65535).contains(port) ? port : 6881
        notifications = value(.notifications, notifications)
        appLockEnabled = value(.appLockEnabled, appLockEnabled)
        lockGracePeriod = max(0, value(.lockGracePeriod, lockGracePeriod))
        automaticICloudBackup = value(.automaticICloudBackup, automaticICloudBackup)
        liveActivitiesEnabled = value(.liveActivitiesEnabled, liveActivitiesEnabled)
        sortMode = value(.sortMode, sortMode)
        sortAscending = value(.sortAscending, sortAscending)
    }

    public var engineConfiguration: EngineConfiguration {
        EngineConfiguration(downloadRateLimit: globalDownloadLimit, uploadRateLimit: globalUploadLimit,
                            enableDHT: enableDHT, enableLSD: enableLSD, enableUPnP: enableUPnP,
                            enableNATPMP: enableNATPMP, listenPort: listenPort,
                            announceToAllTrackers: announceToAllTrackers)
    }

    /// Trackers to use for a new torrent under automatic tracker management.
    /// Private torrents never get extra trackers (that would leak them).
    public func trackers(forNewTorrent original: [String], isPrivate: Bool) -> [String] {
        guard autoManageTrackers else { return original }
        var list = TrackerValidator.sanitize(original).accepted
        if addDefaultTrackersToPublicTorrents && !isPrivate {
            list = TrackerValidator.sanitize(list + defaultTrackers).accepted
        }
        return list
    }
}

// MARK: - Backup

public struct BackupDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public struct TorrentFile: Codable, Equatable, Sendable {
        public var recordID: UUID
        public var data: Data
        public init(recordID: UUID, data: Data) {
            self.recordID = recordID
            self.data = data
        }
    }

    public var version: Int
    public var createdAt: Date
    public var settings: AppSettings
    public var transfers: [TransferRecord]
    public var history: [HistoryEntry]
    public var torrentFiles: [TorrentFile]

    public init(createdAt: Date = Date(), settings: AppSettings, transfers: [TransferRecord], history: [HistoryEntry],
                torrentFiles: [TorrentFile]) {
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.settings = settings
        self.transfers = transfers
        self.history = history
        self.torrentFiles = torrentFiles
    }

    public enum ValidationError: Error, Equatable {
        case unsupportedVersion(Int)
        case tooLarge
        case invalid(String)
    }

    public static let maxSize = 200 * 1024 * 1024

    public static func decode(_ data: Data) throws -> BackupDocument {
        guard data.count <= maxSize else { throw ValidationError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let doc: BackupDocument
        do {
            doc = try decoder.decode(BackupDocument.self, from: data)
        } catch {
            throw ValidationError.invalid("The file is not a torrentdown backup.")
        }
        guard doc.version <= currentVersion else { throw ValidationError.unsupportedVersion(doc.version) }
        for record in doc.transfers {
            guard Hex.isHex(record.infoHash, length: 40) else {
                throw ValidationError.invalid("A transfer in the backup has an invalid info hash.")
            }
            guard PathSanitizer.resolve(relative: record.savePathRelative, against: URL(fileURLWithPath: "/base")) != nil else {
                throw ValidationError.invalid("A transfer in the backup has an unsafe save path.")
            }
        }
        return doc
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
