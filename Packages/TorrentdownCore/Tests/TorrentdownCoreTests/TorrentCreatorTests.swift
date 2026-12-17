import XCTest
@testable import TorrentdownCore

final class TorrentCreatorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("creator-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Deterministic, non-repeating test bytes.
    private func bytes(_ count: Int, seed: UInt8 = 7) -> Data {
        var out = Data(capacity: count)
        var x = UInt32(seed) &* 2_654_435_761
        for _ in 0..<count {
            x = x &* 1_103_515_245 &+ 12_345
            out.append(UInt8(truncatingIfNeeded: x >> 16))
        }
        return out
    }

    @discardableResult
    private func write(_ data: Data, to relative: String) throws -> URL {
        let url = tempDir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func expectedPieces(_ data: Data, pieceLength: Int) -> Data {
        var out = Data()
        var offset = 0
        while offset < data.count {
            let end = min(offset + pieceLength, data.count)
            out.append(contentsOf: SHA1.digest(data.subdata(in: offset..<end)))
            offset = end
        }
        return out
    }

    private func decode(_ data: Data) throws -> BencodeValue {
        try BencodeDecoder().decode(data)
    }

    // MARK: - Piece size

    func testAutomaticPieceLength() {
        XCTAssertEqual(TorrentCreator.automaticPieceLength(for: 0), 16 * 1024)
        XCTAssertEqual(TorrentCreator.automaticPieceLength(for: 1 << 20), 16 * 1024)
        XCTAssertEqual(TorrentCreator.automaticPieceLength(for: 100 << 20), 128 * 1024)
        XCTAssertEqual(TorrentCreator.automaticPieceLength(for: 1 << 50), TorrentCreator.maxPieceLength)
        for size: Int64 in [1, 5 << 20, 700 << 20, 4 << 30, 60 << 30] {
            let length = TorrentCreator.automaticPieceLength(for: size)
            XCTAssertTrue(TorrentCreator.pieceLengths.contains(length))
            if length < TorrentCreator.maxPieceLength {
                XCTAssertLessThanOrEqual((size + Int64(length) - 1) / Int64(length), TorrentCreator.targetPieceCount)
            }
        }
        XCTAssertEqual(TorrentCreator.pieceLengths.first, 16 * 1024)
        XCTAssertEqual(TorrentCreator.pieceLengths.last, 16 * 1024 * 1024)
    }

    // MARK: - Single file

    func testSingleFileTorrentRoundTrips() throws {
        let content = bytes(40_000)
        let url = try write(content, to: "movie.mkv")
        let scanned = try TorrentCreator.scan(url)
        XCTAssertFalse(scanned.isDirectory)
        XCTAssertEqual(scanned.name, "movie.mkv")
        XCTAssertEqual(scanned.totalSize, 40_000)
        XCTAssertEqual(scanned.files.map(\.path), [[]])

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let options = TorrentCreator.Options(
            trackers: ["udp://tracker.example.org:6969/announce", "  ", "http://tracker.example.com/announce",
                       "udp://tracker.example.org:6969/announce"],
            webSeeds: ["https://mirror.example.com/files/movie.mkv"],
            comment: "  Home video  ", source: "TEST", isPrivate: true, pieceLength: 16_384,
            createdBy: "torrentdown tests", creationDate: date)
        let output = try TorrentCreator.create(scanned, options: options)

        let preview = output.preview
        XCTAssertEqual(preview.name, "movie.mkv")
        XCTAssertEqual(preview.visibleFiles.map(\.path), ["movie.mkv"])
        XCTAssertEqual(preview.totalSize, 40_000)
        XCTAssertEqual(preview.pieceLength, 16_384)
        XCTAssertEqual(preview.pieceCount, 3)
        XCTAssertTrue(preview.isPrivate)
        XCTAssertEqual(preview.trackers, ["udp://tracker.example.org:6969/announce", "http://tracker.example.com/announce"])
        XCTAssertEqual(preview.webSeeds, ["https://mirror.example.com/files/movie.mkv"])
        XCTAssertEqual(preview.comment, "Home video")
        XCTAssertEqual(preview.createdBy, "torrentdown tests")
        XCTAssertEqual(preview.creationDate, date)
        XCTAssertEqual(output.pieceLength, 16_384)

        let root = try decode(output.data)
        let info = try XCTUnwrap(root["info"])
        XCTAssertEqual(info["pieces"]?.dataValue, expectedPieces(content, pieceLength: 16_384))
        XCTAssertEqual(info["length"]?.integerValue, 40_000)
        XCTAssertEqual(info["source"]?.stringValue, "TEST")
        XCTAssertEqual(info["private"]?.integerValue, 1)
        XCTAssertEqual(root["announce"]?.stringValue, "udp://tracker.example.org:6969/announce")
        XCTAssertEqual(root["announce-list"]?.listValue?.count, 2, "one tier per tracker")
        XCTAssertEqual(preview.infoHashV1, SHA1.hexDigest(BencodeEncoder.encode(info)))
        XCTAssertNil(preview.infoHashV2)

        let magnet = try MagnetLink.parse(output.magnetURI)
        XCTAssertEqual(magnet.infoHashV1, preview.infoHashV1)
        XCTAssertEqual(magnet.displayName, "movie.mkv")
        XCTAssertEqual(magnet.trackers, preview.trackers)
        XCTAssertEqual(magnet.exactLength, 40_000)
    }

    func testPieceBoundaryExactMultiple() throws {
        let content = bytes(32_768, seed: 3)
        let url = try write(content, to: "exact.bin")
        let output = try TorrentCreator.create(try TorrentCreator.scan(url),
                                               options: .init(pieceLength: 16_384))
        XCTAssertEqual(output.preview.pieceCount, 2)
        XCTAssertEqual(try decode(output.data)["info"]?["pieces"]?.dataValue, expectedPieces(content, pieceLength: 16_384))
    }

    func testOutputIsDeterministicWithoutCreationDate() throws {
        let url = try write(bytes(10_000), to: "same.bin")
        let content = try TorrentCreator.scan(url)
        let a = try TorrentCreator.create(content, options: .init(trackers: ["udp://tracker.example.org:1337"]))
        let b = try TorrentCreator.create(content, options: .init(trackers: ["udp://tracker.example.org:1337"]))
        XCTAssertEqual(a.data, b.data)
        XCTAssertNil(a.preview.creationDate)
        XCTAssertNil(try decode(a.data)["comment"])
    }

    // MARK: - Folders

    func testFolderTorrentKeepsStructureAndSkipsHiddenFiles() throws {
        let a = Data()
        let b = bytes(5, seed: 1)
        let c = bytes(20_000, seed: 2)
        try write(b, to: "Album/b.txt")
        try write(a, to: "Album/a.txt")
        try write(c, to: "Album/sub/c.bin")
        try write(bytes(99), to: "Album/.DS_Store")
        try write(bytes(99), to: "Album/.cache/hidden.bin")

        let scanned = try TorrentCreator.scan(tempDir.appendingPathComponent("Album"))
        XCTAssertTrue(scanned.isDirectory)
        XCTAssertEqual(scanned.name, "Album")
        XCTAssertEqual(scanned.files.map(\.path), [["a.txt"], ["b.txt"], ["sub", "c.bin"]])
        XCTAssertEqual(scanned.totalSize, 20_005)

        var updates: [TorrentCreator.HashingProgress] = []
        let output = try TorrentCreator.create(scanned, options: .init(pieceLength: 16_384)) { progress in
            updates.append(progress)
            return true
        }

        let preview = output.preview
        XCTAssertEqual(preview.name, "Album")
        XCTAssertEqual(preview.visibleFiles.map(\.path), ["Album/a.txt", "Album/b.txt", "Album/sub/c.bin"])
        XCTAssertEqual(preview.visibleFiles.map(\.size), [0, 5, 20_000])
        XCTAssertEqual(preview.pieceCount, 2)
        XCTAssertFalse(preview.isPrivate)
        XCTAssertTrue(preview.trackers.isEmpty)

        let info = try XCTUnwrap(try decode(output.data)["info"])
        XCTAssertNil(info["length"])
        XCTAssertEqual(info["pieces"]?.dataValue, expectedPieces(a + b + c, pieceLength: 16_384),
                       "pieces span file boundaries in file order")

        XCTAssertEqual(updates.first?.bytesHashed, 0)
        XCTAssertEqual(updates.last?.bytesHashed, 20_005)
        XCTAssertEqual(updates.last?.piecesHashed, 1, "the final short piece is hashed after the last read")
        XCTAssertEqual(updates.last?.pieceCount, 2)
        XCTAssertEqual(updates.map(\.bytesHashed), updates.map(\.bytesHashed).sorted(), "progress never goes backwards")
    }

    func testIncludeHiddenFiles() throws {
        try write(bytes(10), to: "Dots/.env.example")
        try write(bytes(10), to: "Dots/readme")
        let scanned = try TorrentCreator.scan(tempDir.appendingPathComponent("Dots"), includeHidden: true)
        XCTAssertEqual(scanned.files.map(\.path), [[".env.example"], ["readme"]])
    }

    // MARK: - Errors

    func testRejectsEmptyAndMissingContent() throws {
        let emptyDir = tempDir.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        XCTAssertThrowsError(try TorrentCreator.scan(emptyDir)) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .emptyContent)
        }
        try write(Data(), to: "Zeros/a")
        try write(Data(), to: "Zeros/b")
        XCTAssertThrowsError(try TorrentCreator.scan(tempDir.appendingPathComponent("Zeros"))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .emptyContent)
        }
        let zero = try write(Data(), to: "zero.bin")
        XCTAssertThrowsError(try TorrentCreator.scan(zero)) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .emptyContent)
        }
        XCTAssertThrowsError(try TorrentCreator.scan(tempDir.appendingPathComponent("missing"))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .notFound)
        }
    }

    func testRejectsInvalidOptions() throws {
        let content = try TorrentCreator.scan(try write(bytes(100), to: "file.bin"))
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(trackers: ["ftp://tracker.example.org/announce"]))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .invalidTracker("ftp://tracker.example.org/announce"))
        }
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(trackers: ["http://127.0.0.1:8080/announce"]))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .invalidTracker("http://127.0.0.1:8080/announce"))
        }
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(webSeeds: ["ftp://mirror.example.com/file.bin"]))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .invalidWebSeed("ftp://mirror.example.com/file.bin"))
        }
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(webSeeds: ["https://user:pw@mirror.example.com/"]))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .invalidWebSeed("https://user:pw@mirror.example.com/"))
        }
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(pieceLength: 1000))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .invalidPieceLength)
        }
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(pieceLength: 32 * 1024 * 1024))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .invalidPieceLength)
        }
        let longComment = String(repeating: "x", count: TorrentCreator.maxCommentLength + 1)
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(comment: longComment))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .fieldTooLong("comment"))
        }
        let unsafe = TorrentCreator.Content(name: "..", root: content.root, isDirectory: false, files: content.files)
        XCTAssertThrowsError(try TorrentCreator.create(unsafe, options: .init())) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .unsafeName(".."))
        }
    }

    func testCancellationStopsHashing() throws {
        let content = try TorrentCreator.scan(try write(bytes(100_000), to: "big.bin"))
        var calls = 0
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(pieceLength: 16_384)) { _ in
            calls += 1
            return calls < 3
        }) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .cancelled)
        }
        XCTAssertEqual(calls, 3)
    }

    func testDetectsFileThatShrankAfterScanning() throws {
        let url = try write(bytes(50_000), to: "growing.log")
        let content = try TorrentCreator.scan(url)
        try bytes(10_000).write(to: url)
        XCTAssertThrowsError(try TorrentCreator.create(content, options: .init(pieceLength: 16_384))) {
            XCTAssertEqual($0 as? TorrentCreator.CreationError, .changedWhileHashing("growing.log"))
        }
    }

    // MARK: - Piece hasher

    func testPieceHasherMatchesWholeBufferHashing() {
        let data = bytes(70_000, seed: 9)
        var hasher = PieceHasher(pieceLength: 16_384, expectedPieces: 5)
        var offset = 0
        // Feed uneven chunks, never more than the room left in the current piece.
        var step = 1
        while offset < data.count {
            let take = min(step, hasher.room, data.count - offset)
            hasher.consume(data.subdata(in: offset..<(offset + take)))
            offset += take
            step = step * 3 + 1
        }
        hasher.finish()
        XCTAssertEqual(hasher.count, 5)
        XCTAssertEqual(hasher.pieces, expectedPieces(data, pieceLength: 16_384))
    }

    func testCryptoAndPortableSHA1Agree() {
        let data = bytes(3_000, seed: 5)
        XCTAssertEqual(TorrentCreator.sha1(data), Data(SHA1.digest(data)))
        XCTAssertEqual(TorrentCreator.sha1(Data()).count, 20)
    }
}
