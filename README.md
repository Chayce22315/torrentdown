# torrentdown

A native iOS BitTorrent client written in Swift and SwiftUI, with
[libtorrent](https://libtorrent.org) (RC_2_0) as the engine through an
Objective-C++ bridge.

> **Status:** source-complete. CI builds libtorrent for iOS, builds the app,
> runs the tests and produces an **unsigned** IPA. See
> [What works and what doesn't](#what-works-and-what-doesnt) for the honest
> list of limits.

## Features

- **Importing:** magnet links (typed, pasted, or opened from Safari and other
  apps via the `magnet:` URL scheme) and `.torrent` files (document picker,
  "Open in torrentdown", AirDrop, Files). Metadata preview and per-file
  selection come before anything downloads. Malformed links and files are
  rejected with a clear reason.
- **Five tabs:** Downloads, Queue, Create, Files, Settings.
- **Transfers:** a live dashboard (total speeds, a sparkline of the last
  ~90 seconds, and downloading/queued/seeding counts) above glassy transfer
  cards with an animated progress ring, gradient progress bar, status chip and
  speeds. The detail screen leads with a large progress ring and stat tiles
  (speeds, ETA, ratio, peers, seeds), then totals and tracker status. You can
  pause, resume, force start, remove, inspect files and edit trackers.
- **Torrent Maker (Create tab):** turn a file or folder into a v1 `.torrent`
  and magnet link. Pick content from the app's folder (or long-press it in
  the Files tab) or import it from the Files app. Options: trackers (one tier
  each, validated), HTTP(S) web seeds, comment, source tag, private flag,
  creation date and piece size (automatic: a power of two from 16 KiB to
  16 MiB, aiming for about 1,500 pieces). Hashing streams one piece at a time
  with an animated progress ring and can be cancelled. The result is saved to
  `Documents/Created Torrents`, can be shared as a `.torrent` or magnet link,
  and can be seeded in place. libtorrent re-checks the files before it starts
  seeding.
- **Queue:** a configurable number of simultaneous downloads. Queued
  transfers start automatically in manual order (drag to reorder). Sort by
  manual order, date, name, progress or speed.
- **Bandwidth:** global and per-transfer download/upload limits.
- **Network:** separate Wi-Fi and cellular switches. Transfers pause when the
  current connection isn't allowed. DHT, Local Peer Discovery, UPnP and
  NAT-PMP each have their own toggle.
- **Seeding:** starts automatically when a download completes and never
  stops on its own (no ratio or time limits). You stop it manually.
- **Trackers:** automatic validation and de-duplication, with unsafe trackers
  dropped. The app bundles no tracker list. Your own optional default trackers
  are only added to public torrents. Each transfer has a tracker editor with
  live status.
- **Files:** downloads go to `Documents/Downloads`, which also shows up in the
  Files app. The built-in browser has Quick Look, share/export, import and
  delete.
- **Removing:** the dialog always distinguishes "Remove Transfer Only" from
  "Remove and Delete Files".
- **History:** kept until you clear it.
- **Themes:** System, Light, Dark, Midnight, OLED Black, Aurora, Sunset,
  Candy and Custom. Every theme has a gradient that colors progress rings and
  bars, icons, buttons and an optional animated ambient background (slowly
  drifting color blooms). A custom accent derives its own gradient. Custom
  accent, background, card and text colors use color pickers. Corner radius
  and density (compact/comfortable) are adjustable. A contrast warning appears
  for hard-to-read custom colors.
- **Motion:** springy progress, numeric text transitions, pulsing status
  symbols, a radar animation while magnet metadata is fetched, haptics on tab
  and theme changes. All of it respects **Reduce Motion**, and the animated
  background pauses when the app is inactive or the setting is off.
- **Live Activity** on the Lock Screen and in the Dynamic Island while
  downloads are active: overall progress, download/upload speed, time
  remaining, and downloading/queued/seeding counts. It uses the theme's
  gradient, hides torrent names while App Lock is on, can be turned off in
  Settings, and tapping it opens the app.
- **Notifications** for added, started, paused, resumed, completed, seeding
  started/stopped and errors, each toggleable. Permission is only requested
  when you turn notifications on.
- **App lock:** Face ID / Touch ID / Optic ID with passcode fallback
  (LocalAuthentication), a grace period, and a privacy cover in the app
  switcher.
- **Backup:** export/restore a JSON backup (settings, transfers, history,
  `.torrent` files) with the document picker, which also reaches iCloud Drive.
  There's also direct iCloud Drive backup when the build has an iCloud
  container (see below).
- **Privacy:** no analytics, tracking, ads or accounts.

## Architecture

```
Packages/TorrentdownCore/     Pure Swift, unit-tested (swift test)
  Bencode, Hashing            bencode decoder with limits, SHA-1, base32, hex
  MagnetLink, TorrentPreview  magnet and .torrent parsing + validation
  TorrentCreator              .torrent creation: scanning, streaming piece
                              hashing, validation, round-trip through the parser
  Validation                  tracker URL validation, path sanitizing
  TransferModels              records (user intent), snapshots (engine state)
  TorrentEngine               engine protocol + request/config types
  TransferPolicies            queue, ordering, sorting, network policy,
                              display state ("never claim activity the engine
                              isn't doing")
  Settings                    app settings, themes, backup format

App/Sources/
  Bridge/                     TDSession.h/.mm: Objective-C++ wrapper of
                              lt::session (stub implementation if libtorrent
                              isn't compiled in)
  Engine/                     LibtorrentEngine (real), UnavailableEngine
                              (clearly non-functional fallback)
  State/                      AppState: ObservableObject source of truth
  Storage/                    StorageManager: Documents/App Support layout,
                              resume data, safe paths
  Notifications/              NotificationManager (UserNotifications)
  Theme/                      Theme + environment, themed modifiers
  Security/                   SecurityManager (LocalAuthentication)
  Backup/                     BackupManager (export/import, iCloud Drive)
  LiveActivity/               LiveActivityManager (ActivityKit, throttled updates)
  Network/                    NetworkMonitor (NWPathMonitor)
  App/                        App entry, AppDelegate, BackgroundCoordinator
  Views/                      SwiftUI screens (Components/Effects.swift holds
                              the animated building blocks: ambient background,
                              glass cards, gradient bars and rings)
App/Tests/                    AppState tests with a fake engine
Shared/                       ActivityAttributes shared by the app and widget
Widgets/                      Widget extension: Live Activity UI (Lock Screen,
                              Dynamic Island)
scripts/build-libtorrent.sh   cross-compiles libtorrent + Boost headers for iOS
project.yml                   XcodeGen project spec
```

User intent (`TransferRecord.intent`) and engine reality (`TransferSnapshot`)
are kept separate. `TransferDisplayState.derive` combines them, so the UI shows
"Engine not running" or "Wi-Fi transfers are turned off" instead of a fake
"Downloading".

## Requirements

- macOS with **Xcode 16** or later (iOS 17 SDK or newer)
- **Deployment target: iOS 17.0** (iPhone and iPad, arm64)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) and CMake:
  `brew install xcodegen cmake`

## Build

```bash
git clone https://github.com/Chayce22315/torrentdown.git
cd torrentdown

# 1. Build libtorrent 2.0.11 (+ Boost 1.86 headers) for iOS device and simulator.
#    Takes 10-25 minutes the first time and writes Config/Libtorrent.generated.xcconfig.
scripts/build-libtorrent.sh

# 2. Generate the Xcode project.
xcodegen generate

# 3. Open and run, or build from the command line:
open torrentdown.xcodeproj
xcodebuild -project torrentdown.xcodeproj -scheme torrentdown \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```

To run on a device, select your team under *Signing & Capabilities* (and
change the bundle identifier `app.torrentdown.ios` if needed).

If you skip step 1, the app still builds but uses the non-functional engine
stub. The UI then says the engine is not running, and nothing claims to
download.

### Tests

```bash
# Core logic (parsing, torrent creation, validation, queue, sorting, network policy, settings, backup)
cd Packages/TorrentdownCore && swift test

# App state with a fake engine (simulator)
xcodebuild test -project torrentdown.xcodeproj -scheme torrentdown \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

### Continuous integration

`.github/workflows/ci.yml` runs on every push:

1. `swift test` for `TorrentdownCore` (Linux and macOS)
2. builds libtorrent for iOS (cached)
3. generates the project, builds for the simulator, checks that the real
   libtorrent engine (not the stub) is compiled in, and runs the app tests
4. archives a Release build **without code signing**, checks the engine again,
   and uploads `torrentdown-unsigned.ipa` as an artifact
   (`torrentdown-unsigned-ipa-<runner>`)

Pushes build on the `macos-15-intel` runner, because GitHub's Apple-silicon
pool is often capacity-limited and drops queued jobs. Use **Actions → CI → Run
workflow** with *apple_silicon* checked to also build on `macos-15`.

The unsigned IPA has to be signed (for example with your own Apple
Development certificate and provisioning profile) before it can be installed.
This project makes no claim about App Store approval.

### Optional: iCloud Drive automatic backup

"Export Backup…" works everywhere, and you can pick iCloud Drive in the
document picker. The direct "Back Up to iCloud Drive Now" button needs an
iCloud container. Add the iCloud capability (iCloud Documents) with a
container in Xcode, then publish the container as a ubiquitous container. The
app detects whether iCloud is available and never assumes it.

## What works and what doesn't

**Works (via libtorrent):** magnet links (with metadata fetched from peers),
`.torrent` files (v1, v2 and hybrid), piece download and verification, upload
and seeding, DHT, peer exchange, HTTP/UDP trackers, per-file priorities,
global and per-torrent rate limits, resume data (progress survives restarts),
and real statistics.

**Limitations:**

- **Background execution.** iOS doesn't allow indefinite background
  networking for this kind of app. When you leave the app it saves resume
  data (a few seconds of background time from `beginBackgroundTask`) and is
  then suspended, which pauses transfers until you return. A
  `BGProcessingTask` is scheduled, but iOS decides if and when it runs
  (typically while charging and idle) and can stop it at any time. Long
  downloads need the app in the foreground. No private APIs or audio/location
  tricks are used.
- **No TLS in the engine.** libtorrent is built with `-Dencryption=OFF` (no
  OpenSSL), so **HTTPS trackers and BitTorrent protocol encryption are not
  supported**. HTTP and UDP trackers, DHT and PEX work. Adding OpenSSL for
  iOS to `build-libtorrent.sh` would remove this limit.
- **DHT bootstrap.** When DHT is on (the default), libtorrent contacts its
  default bootstrap node `dht.libtorrent.org` to join the network. This is
  disclosed in Settings › Network, and you can turn DHT off.
- **Incoming connections.** These rarely reach a phone (carrier NAT), so most
  peers are found through outgoing connections.
- **Local network.** LSD, UPnP and NAT-PMP are off by default. Turning them on
  triggers iOS's Local Network permission prompt.
- **Simulator.** The simulator build is arm64 only (Apple-silicon Macs).
- **Live Activity updates** come from the app itself (there's no push
  server), so they only happen while torrentdown is running. When the app goes
  to the background, the activity changes to "Transfers paused — open
  torrentdown to resume", because iOS suspends the app and its transfers. If
  no update arrives for 90 seconds, iOS marks the activity as out of date.
- **Notifications** are only generated while the app is running and are
  subject to the user's notification settings and Focus.
- **Sharing.** Magnet links are accepted through the `magnet:` URL scheme
  (tapping a link) and paste. There's no Share Extension for sharing plain
  text from other apps yet.

## Legal

Use torrentdown only for content you have the right to download and share.

## License

MIT, see [LICENSE](LICENSE). libtorrent is BSD-licensed; Boost is under the
Boost Software License.
