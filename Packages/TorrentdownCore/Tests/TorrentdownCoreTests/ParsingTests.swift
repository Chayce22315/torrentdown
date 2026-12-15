import XCTest
@testable import TorrentdownCore

final class BencodeTests: XCTestCase {
    func testDecodesPrimitives() throws {
        let d = BencodeDecoder()
        XCTAssertEqual(try d.decode(Data("i42e".utf8)), .integer(42))
        XCTAssertEqual(try d.decode(Data("i-7e".utf8)), .integer(-7))
        XCTAssertEqual(try d.decode(Data("4:spam".utf8)), .string("spam"))
        XCTAssertEqual(try d.decode(Data("0:".utf8)), .bytes(Data()))
        XCTAssertEqual(try d.decode(Data("l4:spami1ee".utf8)), .list([.string("spam"), .integer(1)]))
        XCTAssertEqual(try d.decode(Data("d3:cow3:mooe".utf8)), .dict(["cow": .string("moo")]))
    }

    func testRejectsMalformedInput() {
        let d = BencodeDecoder()
        for bad in ["", "i", "ie", "i01e", "i-0e", "i1", "5:abc", "l", "d3:cowe", "di1ei2ee", "x", "i1ei2e", "01:a",
                    "i99999999999999999999e", "d1:a1:b1:a1:ce"] {
            XCTAssertThrowsError(try d.decode(Data(bad.utf8)), "expected failure for \(bad)")
        }
    }

    func testDepthLimit() {
        let deep = String(repeating: "l", count: 100) + String(repeating: "e", count: 100)
        XCTAssertThrowsError(try BencodeDecoder().decode(Data(deep.utf8))) { error in
            XCTAssertEqual(error as? BencodeDecoder.DecodingError, .nestingTooDeep)
        }
    }

    func testStringLengthLimit() {
        let limits = BencodeDecoder.Limits(maxStringLength: 4)
        XCTAssertThrowsError(try BencodeDecoder(limits: limits).decode(Data("5:hello".utf8)))
    }

    func testRoundTripAndInfoRange() throws {
        let info: BencodeValue = .dict(["name": .string("a"), "length": .integer(1)])
        let root: BencodeValue = .dict(["announce": .string("http://t.example/a"), "info": info])
        let data = BencodeEncoder.encode(root)
        let result = try BencodeDecoder().decodeWithInfoRange(data)
        XCTAssertEqual(result.value, root)
        let range = try XCTUnwrap(result.infoRange)
        XCTAssertEqual(Data(data[range]), BencodeEncoder.encode(info))
    }
}

final class HashingTests: XCTestCase {
    func testSHA1KnownVectors() {
        XCTAssertEqual(SHA1.hexDigest(Data()), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        XCTAssertEqual(SHA1.hexDigest(Data("abc".utf8)), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(SHA1.hexDigest(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
        XCTAssertEqual(SHA1.hexDigest(Data(repeating: UInt8(ascii: "a"), count: 1_000)),
                       "291e9a6c66994949b57ba5e650361e98fc36b1ba")
    }

    func testHexAndBase32() {
        XCTAssertEqual(Hex.decode("00ff10"), [0x00, 0xff, 0x10])
        XCTAssertNil(Hex.decode("0g"))
        XCTAssertNil(Hex.decode("abc"))
        XCTAssertEqual(Base32.decode("MZXW6YTBOI======"), Array("foobar".utf8))
        XCTAssertNil(Base32.decode("1"))
    }

    func testInfoHashKeyPrefersV2Prefix() {
        let v1 = String(repeating: "a", count: 40)
        let v2 = String(repeating: "b", count: 64)
        XCTAssertEqual(InfoHashKey.make(v1: v1, v2: nil), v1)
        XCTAssertEqual(InfoHashKey.make(v1: v1, v2: v2), String(repeating: "b", count: 40))
        XCTAssertNil(InfoHashKey.make(v1: "zz", v2: nil))
    }
}

final class MagnetLinkTests: XCTestCase {
    // Not named "hash": on Apple platforms XCTestCase inherits NSObject.hash.
    let sampleHash = "c9e15763f722f23e98a29decdfae341b98d53056"

    func testParsesHexMagnet() throws {
        let link = try MagnetLink.parse(
            "magnet:?xt=urn:btih:\(sampleHash.uppercased())&dn=Big+Buck%20Bunny&tr=udp%3A%2F%2Ftracker.example.org%3A1337&tr=javascript:alert(1)&tr=http://127.0.0.1/announce&xl=1024")
        XCTAssertEqual(link.infoHashV1, sampleHash)
        XCTAssertEqual(link.infoHashKey, sampleHash)
        XCTAssertEqual(link.displayName, "Big Buck Bunny")
        XCTAssertEqual(link.trackers, ["udp://tracker.example.org:1337"])
        XCTAssertEqual(link.rejectedTrackers.count, 2)
        XCTAssertEqual(link.exactLength, 1024)
    }

    func testParsesBase32AndV2() throws {
        let b32 = try MagnetLink.parse("magnet:?xt=urn:btih:ZHQVOY7XELZD5GFCTXWN7LRUDOMNKMCW")
        XCTAssertEqual(b32.infoHashV1, sampleHash)
        let v2Hash = String(repeating: "ab", count: 32)
        let v2 = try MagnetLink.parse("magnet:?xt=urn:btmh:1220\(v2Hash)")
        XCTAssertNil(v2.infoHashV1)
        XCTAssertEqual(v2.infoHashV2, v2Hash)
        XCTAssertEqual(v2.infoHashKey, String(v2Hash.prefix(40)))
    }

    func testRejectsMalformed() {
        XCTAssertThrowsError(try MagnetLink.parse("")) { XCTAssertEqual($0 as? MagnetLink.ParseError, .empty) }
        XCTAssertThrowsError(try MagnetLink.parse("https://example.com")) {
            XCTAssertEqual($0 as? MagnetLink.ParseError, .notAMagnetLink)
        }
        XCTAssertThrowsError(try MagnetLink.parse("magnet:?dn=x")) {
            XCTAssertEqual($0 as? MagnetLink.ParseError, .missingInfoHash)
        }
        XCTAssertThrowsError(try MagnetLink.parse("magnet:?xt=urn:btih:1234"))
        XCTAssertThrowsError(try MagnetLink.parse("magnet:?xt=urn:btmh:1220abcd"))
        XCTAssertThrowsError(try MagnetLink.parse("magnet:?xt=urn:btih:\(sampleHash)&xt=urn:btih:\(String(repeating: "0", count: 40))"))
        XCTAssertThrowsError(try MagnetLink.parse("magnet:?xt=urn:btih:\(sampleHash)&dn=" + String(repeating: "a", count: 20_000)))
    }

    func testCanonicalURIDropsRejectedTrackersAndRoundTrips() throws {
        let link = try MagnetLink.parse("magnet:?xt=urn:btih:\(sampleHash)&dn=A%26B&tr=ftp://bad&tr=https://good.example/announce")
        let canonical = link.canonicalURI
        XCTAssertFalse(canonical.contains("ftp"))
        let reparsed = try MagnetLink.parse(canonical)
        XCTAssertEqual(reparsed.infoHashV1, sampleHash)
        XCTAssertEqual(reparsed.displayName, "A&B")
        XCTAssertEqual(reparsed.trackers, ["https://good.example/announce"])
    }

    func testStripsControlCharactersFromName() throws {
        let link = try MagnetLink.parse("magnet:?xt=urn:btih:\(sampleHash)&dn=evil%0Aname%07")
        XCTAssertEqual(link.displayName, "evilname")
    }
}

final class ValidationTests: XCTestCase {
    func testTrackerValidation() {
        XCTAssertEqual(try TrackerValidator.validate("UDP://Tracker.Example.org:80/announce").get(),
                       "udp://tracker.example.org:80/announce")
        XCTAssertEqual(TrackerValidator.validate("ftp://x.org"), .failure(.unsupportedScheme("ftp")))
        XCTAssertEqual(TrackerValidator.validate("http://user:pw@x.org/a"), .failure(.embeddedCredentials))
        XCTAssertEqual(TrackerValidator.validate("http://localhost:8080/a"), .failure(.localHost))
        XCTAssertEqual(TrackerValidator.validate("http://[::1]/a"), .failure(.localHost))
        XCTAssertFalse(TrackerValidator.isValid("http:///a"))
        XCTAssertEqual(TrackerValidator.validate("http://x.org/a b"), .failure(.invalidURL))
        let sanitized = TrackerValidator.sanitize(["http://a.org/x", "HTTP://A.org/x", "bad", "udp://b.org:1"])
        XCTAssertEqual(sanitized.accepted, ["http://a.org/x", "udp://b.org:1"])
        XCTAssertEqual(sanitized.rejected, ["bad"])
    }

    func testPathSanitizer() {
        XCTAssertNil(PathSanitizer.sanitizeComponent(".."))
        XCTAssertNil(PathSanitizer.sanitizeComponent("."))
        XCTAssertNil(PathSanitizer.sanitizeComponent("  "))
        XCTAssertEqual(PathSanitizer.sanitizeComponent("a/b\\c:d"), "a_b_c_d")
        XCTAssertEqual(PathSanitizer.sanitizeComponent("x\u{0}y\u{1F}z"), "xyz")
        XCTAssertEqual(PathSanitizer.sanitizeComponent(String(repeating: "é", count: 300))?.utf8.count, 254)
        XCTAssertNil(PathSanitizer.sanitizeComponents(["ok", ".."]))
    }

    func testResolveStaysInsideBase() {
        let base = URL(fileURLWithPath: "/tmp/docs")
        XCTAssertEqual(PathSanitizer.resolve(relative: "Downloads/a", against: base)?.path, "/tmp/docs/Downloads/a")
        XCTAssertNil(PathSanitizer.resolve(relative: "../etc", against: base))
        XCTAssertNil(PathSanitizer.resolve(relative: "Downloads/../../x", against: base))
        XCTAssertEqual(PathSanitizer.displayPath(of: URL(fileURLWithPath: "/tmp/docs/Downloads/f.txt"), relativeTo: base),
                       "Downloads/f.txt")
        XCTAssertEqual(PathSanitizer.displayPath(of: URL(fileURLWithPath: "/elsewhere/secret.txt"), relativeTo: base),
                       "secret.txt")
    }
}
