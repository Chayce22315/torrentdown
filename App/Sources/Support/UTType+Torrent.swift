import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist (UTImportedTypeDeclarations) for .torrent files.
    static let bitTorrent = UTType(importedAs: "org.bittorrent.torrent", conformingTo: .data)
}
