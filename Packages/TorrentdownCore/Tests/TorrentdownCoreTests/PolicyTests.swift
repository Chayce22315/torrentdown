import XCTest
@testable import TorrentdownCore

final class PolicyTests: XCTestCase {
    private func record(_ name: String, intent: TransferIntent, order: Int, complete: Bool = false,
                        added: TimeInterval = 0) -> TransferRecord {
        TransferRecord(infoHash: String(repeating: "0", count: 39) + "\(order % 10)", name: name, source: .torrentFile,
                       addedAt: Date(timeIntervalSince1970: added), completedAt: complete ? Date() : nil,
                       intent: intent, savePathRelative: "Downloads", manualOrder: order)
    }

    func testQueuePromotesInManualOrderUpToLimit() {
        var records = [
            record("active", intent: .active, order: 0),
            record("seeding", intent: .active, order: 1, complete: true),
            record("q3", intent: .queued, order: 4),
            record("q1", intent: .queued, order: 2),
            record("paused", intent: .paused, order: 3),
            record("q2", intent: .queued, order: 5)
        ]
        let promoted = QueuePolicy.apply(to: &records, maxActiveDownloads: 2)
        XCTAssertEqual(promoted.count, 1)
        XCTAssertEqual(records.first { $0.name == "q1" }?.intent, .active)
        XCTAssertEqual(records.first { $0.name == "q3" }?.intent, .queued)
        XCTAssertEqual(records.first { $0.name == "paused" }?.intent, .paused)
    }

    func testQueueDoesNothingWhenFull() {
        let records = [record("a", intent: .active, order: 0), record("b", intent: .queued, order: 1)]
        XCTAssertTrue(QueuePolicy.promotions(records: records, maxActiveDownloads: 1).isEmpty)
    }

    func testManualMove() {
        let records = (0..<4).map { record("r\($0)", intent: .queued, order: $0) }
        let moved = ManualOrdering.move(records, fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(moved.map(\.name), ["r1", "r2", "r0", "r3"])
        XCTAssertEqual(moved.map(\.manualOrder), [0, 1, 2, 3])
        let movedUp = ManualOrdering.move(records, fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(movedUp.map(\.name), ["r3", "r0", "r1", "r2"])
    }

    func testSorting() {
        let a = record("beta", intent: .active, order: 1, added: 10)
        let b = record("Alpha", intent: .active, order: 0, added: 20)
        let c = record("gamma", intent: .active, order: 2, added: 5)
        let snaps = [
            a.infoHash: TransferSnapshot(infoHash: a.infoHash, progress: 0.5, downloadRate: 100),
            b.infoHash: TransferSnapshot(infoHash: b.infoHash, progress: 0.9, downloadRate: 10),
            c.infoHash: TransferSnapshot(infoHash: c.infoHash, progress: 0.1, downloadRate: 1_000)
        ]
        let all = [a, b, c]
        XCTAssertEqual(TransferSorter.sort(all, mode: .manual, ascending: true, snapshots: snaps).map(\.name), ["Alpha", "beta", "gamma"])
        XCTAssertEqual(TransferSorter.sort(all, mode: .name, ascending: true, snapshots: snaps).map(\.name), ["Alpha", "beta", "gamma"])
        XCTAssertEqual(TransferSorter.sort(all, mode: .dateAdded, ascending: false, snapshots: snaps).map(\.name), ["Alpha", "beta", "gamma"])
        XCTAssertEqual(TransferSorter.sort(all, mode: .progress, ascending: false, snapshots: snaps).map(\.name), ["Alpha", "beta", "gamma"])
        XCTAssertEqual(TransferSorter.sort(all, mode: .speed, ascending: true, snapshots: snaps).map(\.name), ["Alpha", "beta", "gamma"])
    }

    func testNetworkPolicy() {
        let wifi = NetworkPathInfo(isSatisfied: true, usesWiFi: true)
        let cell = NetworkPathInfo(isSatisfied: true, usesCellular: true)
        let both = NetworkPathInfo(isSatisfied: true, usesWiFi: true, usesCellular: true)
        let offline = NetworkPathInfo(isSatisfied: false)
        XCTAssertEqual(NetworkPolicy.evaluate(wifi, allowWiFi: true, allowCellular: false), .allowed)
        XCTAssertEqual(NetworkPolicy.evaluate(cell, allowWiFi: true, allowCellular: false), .blocked(.cellularDisabled))
        XCTAssertEqual(NetworkPolicy.evaluate(cell, allowWiFi: false, allowCellular: true), .allowed)
        XCTAssertEqual(NetworkPolicy.evaluate(wifi, allowWiFi: false, allowCellular: true), .blocked(.wifiDisabled))
        XCTAssertEqual(NetworkPolicy.evaluate(both, allowWiFi: true, allowCellular: false), .allowed)
        XCTAssertEqual(NetworkPolicy.evaluate(offline, allowWiFi: true, allowCellular: true), .blocked(.offline))
    }

    func testDisplayStateNeverClaimsActivityWithoutEngine() {
        let active = record("a", intent: .active, order: 0)
        let downloading = TransferSnapshot(infoHash: active.infoHash, state: .downloading, hasMetadata: true,
                                           downloadRate: 500, peers: 3)
        XCTAssertEqual(TransferDisplayState.derive(record: active, snapshot: downloading, engineRunning: false, network: .allowed),
                       .engineUnavailable)
        XCTAssertFalse(TransferDisplayState.engineUnavailable.isActive)
        XCTAssertEqual(TransferDisplayState.derive(record: active, snapshot: downloading, engineRunning: true, network: .allowed),
                       .downloading)
        XCTAssertEqual(TransferDisplayState.derive(record: active, snapshot: downloading, engineRunning: true,
                                                   network: .blocked(.cellularDisabled)), .waitingForNetwork(.cellularDisabled))
        let idle = TransferSnapshot(infoHash: active.infoHash, state: .downloading, hasMetadata: true)
        XCTAssertEqual(TransferDisplayState.derive(record: active, snapshot: idle, engineRunning: true, network: .allowed),
                       .searchingForPeers)
        let seeding = TransferSnapshot(infoHash: active.infoHash, state: .seeding, hasMetadata: true, isFinished: true, isSeeding: true)
        XCTAssertEqual(TransferDisplayState.derive(record: active, snapshot: seeding, engineRunning: true, network: .allowed), .seeding)
        let paused = record("p", intent: .paused, order: 1)
        XCTAssertEqual(TransferDisplayState.derive(record: paused, snapshot: nil, engineRunning: false, network: .allowed), .paused)
        let errored = TransferSnapshot(infoHash: active.infoHash, hasMetadata: true, errorMessage: "disk full")
        XCTAssertEqual(TransferDisplayState.derive(record: active, snapshot: errored, engineRunning: true, network: .allowed),
                       .error("disk full"))
        let selecting = record("s", intent: .awaitingSelection, order: 2)
        let meta = TransferSnapshot(infoHash: selecting.infoHash, state: .downloading, hasMetadata: true)
        XCTAssertEqual(TransferDisplayState.derive(record: selecting, snapshot: meta, engineRunning: true, network: .allowed),
                       .awaitingSelection)
    }

    func testETA() {
        XCTAssertNil(TransferMath.eta(remainingBytes: 100, bytesPerSecond: 0))
        XCTAssertNil(TransferMath.eta(remainingBytes: 0, bytesPerSecond: 10))
        XCTAssertEqual(TransferMath.eta(remainingBytes: 1_000, bytesPerSecond: 300), 4)
        XCTAssertNil(TransferMath.eta(remainingBytes: Int64.max, bytesPerSecond: 1))
        let snap = TransferSnapshot(infoHash: "x", downloadRate: 50, totalWanted: 200, totalWantedDone: 100)
        XCTAssertEqual(snap.estimatedTimeRemaining, 2)
    }
}

final class SettingsTests: XCTestCase {
    func testColorHexAndContrast() {
        XCTAssertEqual(RGBAColor(hex: "#fff")?.hexString, "#FFFFFF")
        XCTAssertEqual(RGBAColor(hex: "0A84FF")?.hexString, "#0A84FF")
        XCTAssertNil(RGBAColor(hex: "#12"))
        XCTAssertNil(RGBAColor(hex: "zzzzzz"))
        let black = RGBAColor(red: 0, green: 0, blue: 0), white = RGBAColor(red: 1, green: 1, blue: 1)
        XCTAssertEqual(RGBAColor.contrastRatio(black, white), 21, accuracy: 0.01)
        XCTAssertEqual(RGBAColor(red: 2, green: -1, blue: .nan).red, 1)
    }

    func testThemePalettes() {
        var theme = ThemeSettings(preset: .oledBlack)
        XCTAssertEqual(theme.palette.background, RGBAColor(red: 0, green: 0, blue: 0))
        XCTAssertEqual(theme.palette.scheme, .dark)
        theme.preset = .system
        XCTAssertNil(theme.palette.background)
        theme.accent = RGBAColor(hex: "#FF0000")
        XCTAssertEqual(theme.palette.accent, RGBAColor(hex: "#FF0000"))
        theme.preset = .custom
        theme.customText = RGBAColor(hex: "#222222")!
        theme.customCard = RGBAColor(hex: "#333333")!
        XCTAssertTrue(theme.customContrastIsLow)
        XCTAssertEqual(ThemeSettings(cornerRadius: 999).cornerRadius, ThemeSettings.cornerRadiusRange.upperBound)
    }

    func testHueShift() {
        let red = RGBAColor(hex: "#FF0000")!
        XCTAssertEqual(red.shiftingHue(by: 120).hexString, "#00FF00")
        XCTAssertEqual(red.shiftingHue(by: 240).hexString, "#0000FF")
        XCTAssertEqual(red.shiftingHue(by: -120).hexString, "#0000FF")
        XCTAssertEqual(red.shiftingHue(by: 360).hexString, "#FF0000")
        let gray = RGBAColor(hex: "#808080")!
        XCTAssertEqual(gray.shiftingHue(by: 90).hexString, gray.hexString, "gray has no hue to rotate")
        let translucent = RGBAColor(red: 0, green: 0, blue: 1, alpha: 0.5)
        XCTAssertEqual(translucent.shiftingHue(by: 30).alpha, 0.5)
    }

    func testEveryPresetHasAGradientAndVividPresetsHaveColors() {
        for preset in ThemePreset.allCases {
            let palette = ThemeSettings(preset: preset).palette
            XCTAssertGreaterThanOrEqual(palette.gradient.count, 2, "\(preset) needs a gradient")
        }
        for preset in [ThemePreset.aurora, .sunset, .candy] {
            let palette = ThemeSettings(preset: preset).palette
            XCTAssertNotNil(palette.background)
            XCTAssertNotNil(palette.accent)
            let text = palette.text!, card = palette.card!
            XCTAssertGreaterThanOrEqual(RGBAColor.contrastRatio(text, card), 4.5, "\(preset) text must stay readable")
        }
        XCTAssertEqual(ThemeSettings(preset: .aurora).palette.scheme, .dark)
        XCTAssertEqual(ThemeSettings(preset: .candy).palette.scheme, .light)
        XCTAssertEqual(ThemeSettings().palette.gradient, ThemeSettings.spectrum)

        let accent = RGBAColor(hex: "#FF0000")!
        let tinted = ThemeSettings(preset: .sunset, accent: accent).palette
        XCTAssertEqual(tinted.accent, accent)
        XCTAssertEqual(tinted.gradient.first, accent, "an accent override drives the gradient")
        XCTAssertEqual(tinted.gradient.count, 3)
    }

    func testAnimatedBackgroundDefaultsOnAndDecodesFromOlderSettings() throws {
        XCTAssertTrue(ThemeSettings().animatedBackground)
        let old = try JSONDecoder().decode(ThemeSettings.self, from: Data(#"{"preset": "midnight", "cornerRadius": 9}"#.utf8))
        XCTAssertEqual(old.preset, .midnight)
        XCTAssertEqual(old.cornerRadius, 9)
        XCTAssertTrue(old.animatedBackground)
        var off = ThemeSettings()
        off.animatedBackground = false
        let roundTrip = try JSONDecoder().decode(ThemeSettings.self, from: JSONEncoder().encode(off))
        XCTAssertFalse(roundTrip.animatedBackground)
        let unknownPreset = try JSONDecoder().decode(ThemeSettings.self, from: Data(#"{"preset": "vaporwave"}"#.utf8))
        XCTAssertEqual(unknownPreset.preset, .system)
    }

    func testSettingsDecodeToleratesMissingAndInvalidValues() throws {
        let json = #"{"maxActiveDownloads": 0, "listenPort": 99999, "allowCellular": true, "defaultTrackers": ["udp://ok.org:1", "bad"]}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.maxActiveDownloads, 1)
        XCTAssertEqual(settings.listenPort, 6881)
        XCTAssertTrue(settings.allowCellular)
        XCTAssertEqual(settings.defaultTrackers, ["udp://ok.org:1"])
        XCTAssertEqual(settings.theme, ThemeSettings())
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(roundTrip.maxActiveDownloads, settings.maxActiveDownloads)
        XCTAssertEqual(roundTrip.defaultTrackers, settings.defaultTrackers)
        XCTAssertEqual(roundTrip.theme.preset, settings.theme.preset)
        XCTAssertEqual(roundTrip.theme.customCard.hexString, settings.theme.customCard.hexString)
    }

    func testTrackerManagementNeverAddsToPrivateTorrents() {
        var settings = AppSettings()
        settings.addDefaultTrackersToPublicTorrents = true
        settings.defaultTrackers = ["udp://extra.org:1"]
        XCTAssertEqual(settings.trackers(forNewTorrent: ["http://a.org/x"], isPrivate: false), ["http://a.org/x", "udp://extra.org:1"])
        XCTAssertEqual(settings.trackers(forNewTorrent: ["http://a.org/x"], isPrivate: true), ["http://a.org/x"])
        settings.autoManageTrackers = false
        XCTAssertEqual(settings.trackers(forNewTorrent: ["bad"], isPrivate: false), ["bad"])
    }

    func testNotificationPreferences() {
        var prefs = NotificationPreferences()
        XCTAssertFalse(TransferNotificationKind.completed.isEnabled(in: prefs))
        prefs.enabled = true
        XCTAssertTrue(TransferNotificationKind.completed.isEnabled(in: prefs))
        prefs.paused = false
        XCTAssertFalse(TransferNotificationKind.paused.isEnabled(in: prefs))
    }

    func testBackupRoundTripAndValidation() throws {
        let record = TransferRecord(infoHash: String(repeating: "a", count: 40), name: "x", source: .magnet("magnet:?xt=urn:btih:" + String(repeating: "a", count: 40)),
                                    addedAt: Date(timeIntervalSince1970: 1_000), intent: .paused, savePathRelative: "Downloads")
        let doc = BackupDocument(createdAt: Date(timeIntervalSince1970: 2_000), settings: AppSettings(), transfers: [record],
                                 history: [], torrentFiles: [])
        let decoded = try BackupDocument.decode(doc.encoded())
        XCTAssertEqual(decoded, doc)

        var bad = record
        bad.savePathRelative = "../../etc"
        let badDoc = BackupDocument(settings: AppSettings(), transfers: [bad], history: [], torrentFiles: [])
        XCTAssertThrowsError(try BackupDocument.decode(badDoc.encoded()))
        XCTAssertThrowsError(try BackupDocument.decode(Data("{}".utf8)))
    }
}
