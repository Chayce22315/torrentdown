import XCTest
@testable import TorrentdownCore

final class TorrentFileTests: XCTestCase {
    private func makeTorrent(info: BencodeValue, extra: [String: BencodeValue] = [:]) -> Data {
        var root = extra
        root["info"] = info
        return BencodeEncoder.encode(.dict(root))
    }

    private let pieces20: BencodeValue = .bytes(Data(repeating: 0xAB, count: 40))

    func testSingleFileTorrent() throws {
        let info: BencodeValue = .dict(["name": .string("movie.mkv"), "length": .integer(1_000),
                                        "piece length": .integer(16_384), "pieces": pieces20])
        let data = makeTorrent(info: info, extra: [
            "announce": .string("udp://tracker.example.org:6969/announce"),
            "announce-list": .list([.list([.string("udp://tracker.example.org:6969/announce"), .string("gopher://x")])]),
            "comment": .string("hello"),
            "creation date": .integer(1_700_000_000)
        ])
        let preview = try TorrentFileParser.parse(data)
        XCTAssertEqual(preview.name, "movie.mkv")
        XCTAssertEqual(preview.files, [TorrentPreview.File(index: 0, path: "movie.mkv", size: 1_000)])
        XCTAssertEqual(preview.totalSize, 1_000)
        XCTAssertEqual(preview.pieceCount, 2)
        XCTAssertEqual(preview.trackers, ["udp://tracker.example.org:6969/announce"])
        XCTAssertEqual(preview.rejectedTrackers, ["gopher://x"])
        XCTAssertEqual(preview.comment, "hello")
        XCTAssertEqual(preview.creationDate, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(preview.infoHashV1, SHA1.hexDigest(BencodeEncoder.encode(info)))
        XCTAssertNil(preview.infoHashV2)
        XCTAssertFalse(preview.isPrivate)
    }

    func testMultiFileTorrentWithPaddingAndPrivateFlag() throws {
        let files: BencodeValue = .list([
            .dict(["length": .integer(10), "path": .list([.string("dir"), .string("a.txt")])]),
            .dict(["length": .integer(6), "path": .list([.string(".pad"), .string("6")]), "attr": .string("p")]),
            .dict(["length": .integer(20), "path": .list([.string("b.txt")])])
        ])
        let info: BencodeValue = .dict(["name": .string("Pack"), "files": files, "private": .integer(1),
                                        "piece length": .integer(16), "pieces": pieces20])
        let preview = try TorrentFileParser.parse(makeTorrent(info: info))
        XCTAssertTrue(preview.isPrivate)
        XCTAssertEqual(preview.files.map(\.path), ["Pack/dir/a.txt", "Pack/.pad/6", "Pack/b.txt"])
        XCTAssertEqual(preview.visibleFiles.map(\.index), [0, 2])
        XCTAssertEqual(preview.totalSize, 30)
        XCTAssertEqual(preview.priorities(selecting: [2]), [0, 0, 4])
        XCTAssertEqual(preview.priorities(selecting: [0, 1, 2]), [4, 0, 4])
    }

    func testRejectsTraversalPaths() {
        let files: BencodeValue = .list([.dict(["length": .integer(1), "path": .list([.string(".."), .string("etc")])])])
        let info: BencodeValue = .dict(["name": .string("x"), "files": files, "piece length": .integer(16), "pieces": pieces20])
        XCTAssertThrowsError(try TorrentFileParser.parse(makeTorrent(info: info))) {
            XCTAssertEqual($0 as? TorrentFileParser.ParseError, .unsafePath)
        }
    }

    func testRejectsBadInput() {
        XCTAssertThrowsError(try TorrentFileParser.parse(Data())) { XCTAssertEqual($0 as? TorrentFileParser.ParseError, .empty) }
        XCTAssertThrowsError(try TorrentFileParser.parse(Data("not a torrent".utf8)))
        XCTAssertThrowsError(try TorrentFileParser.parse(BencodeEncoder.encode(.dict(["a": .integer(1)])))) {
            XCTAssertEqual($0 as? TorrentFileParser.ParseError, .missingInfo)
        }
        let badPieces: BencodeValue = .dict(["name": .string("x"), "length": .integer(1), "piece length": .integer(16),
                                             "pieces": .bytes(Data(count: 7))])
        XCTAssertThrowsError(try TorrentFileParser.parse(makeTorrent(info: badPieces)))
        let noName: BencodeValue = .dict(["name": .string(".."), "length": .integer(1), "piece length": .integer(16),
                                          "pieces": pieces20])
        XCTAssertThrowsError(try TorrentFileParser.parse(makeTorrent(info: noName)))
        let zeroPiece: BencodeValue = .dict(["name": .string("x"), "length": .integer(1), "piece length": .integer(0),
                                             "pieces": pieces20])
        XCTAssertThrowsError(try TorrentFileParser.parse(makeTorrent(info: zeroPiece)))
    }

    func testV2OnlyFileTree() throws {
        let leaf: (Int64) -> BencodeValue = { .dict(["": .dict(["length": .integer($0), "pieces root": .bytes(Data(count: 32))])]) }
        let tree: BencodeValue = .dict(["b.bin": leaf(5), "dir": .dict(["a.bin": leaf(7)])])
        let info: BencodeValue = .dict(["name": .string("V2"), "meta version": .integer(2), "file tree": tree,
                                        "piece length": .integer(16_384)])
        let preview = try TorrentFileParser.parse(makeTorrent(info: info))
        XCTAssertNil(preview.infoHashV1)
        XCTAssertEqual(preview.files.map(\.path), ["V2/b.bin", "V2/dir/a.bin"])
        XCTAssertEqual(preview.totalSize, 12)
        #if canImport(CryptoKit)
        // SHA-256 comes from CryptoKit, which only exists on Apple platforms.
        XCTAssertEqual(preview.infoHashV2?.count, 64)
        XCTAssertEqual(preview.infoHashKey.count, 40)
        #endif
    }
}
