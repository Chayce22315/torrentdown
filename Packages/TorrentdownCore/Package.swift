// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TorrentdownCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TorrentdownCore", targets: ["TorrentdownCore"])
    ],
    targets: [
        .target(name: "TorrentdownCore"),
        .testTarget(name: "TorrentdownCoreTests", dependencies: ["TorrentdownCore"])
    ]
)
