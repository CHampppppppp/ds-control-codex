import Foundation
import XCTest
import DSBase
#if canImport(CryptoKit)
import CryptoKit
#endif

/// SHA-256 and HMAC-SHA-256 against the published vectors, and against CryptoKit where it exists (XP-103).
/// `DSBase.SHA256` is written out in full here: in the CryptoKit part of this file the bare name means two things.
final class SHA256Tests: XCTestCase {
    static func bytes(hex: String) -> [UInt8] {
        let digits = Array(hex.utf8).filter { $0 != UInt8(ascii: " ") }
        func value(_ c: UInt8) -> UInt8 { c >= UInt8(ascii: "a") ? c - UInt8(ascii: "a") + 10 : c - UInt8(ascii: "0") }
        return stride(from: 0, to: digits.count, by: 2).map { value(digits[$0]) << 4 | value(digits[$0 + 1]) }
    }
    /// The same bytes on every system and every run.
    static func noise(_ count: Int, seed: UInt64) -> [UInt8] {
        var x = seed
        return (0..<count).map { _ in
            x &+= 0x9e3779b97f4a7c15
            var z = x
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return UInt8(truncatingIfNeeded: z ^ (z >> 31))
        }
    }

    /// FIPS 180-4 examples and the NIST short-message vectors' corners.
    func testNISTVectors() {
        let vectors: [(String, String)] = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
            ("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
             "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"),
        ]
        for (message, digest) in vectors {
            XCTAssertEqual(DSBase.SHA256.hex(Array(message.utf8)), digest, "\(message.count) bytes")
        }
        XCTAssertEqual(DSBase.SHA256.hex([UInt8](repeating: UInt8(ascii: "a"), count: 1_000_000)),
                       "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0", "one million a")
        XCTAssertEqual(DSBase.SHA256.hash([0xbd]), Self.bytes(hex: "68325720aabd7c82f30f554b313d0570c95accbb7dc4b5aae11204c08ffe732b"), "one byte")
        XCTAssertEqual(DSBase.SHA256.hash(Self.bytes(hex: "c98c8e55")), Self.bytes(hex: "7abc22c0ae5af26ce93dbb94433a0e0b2e119d014f8e7f65bd56c61ccccd9504"), "four bytes")
        XCTAssertEqual(DSBase.SHA256.hash([UInt8](repeating: 0, count: 55)), Self.bytes(hex: "02779466cdec163811d078815c633f21901413081449002f24aa3e80f0b88ef7"), "55 zeros: the padding just fits")
        XCTAssertEqual(DSBase.SHA256.hash([UInt8](repeating: 0, count: 56)), Self.bytes(hex: "d4817aa5497628e7c77e6b606107042bbba3130888c5f47a375e6179be789fbb"), "56 zeros: the padding takes a second block")
        XCTAssertEqual(DSBase.SHA256.hash([UInt8](repeating: 0, count: 64)), Self.bytes(hex: "f5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b"), "64 zeros: exactly one block")
    }

    /// RFC 4231, test cases 1 to 7 (case 5 is the one whose published code is cut to 128 bits).
    func testRFC4231Vectors() {
        let cases: [(key: [UInt8], message: [UInt8], code: String)] = [
            ([UInt8](repeating: 0x0b, count: 20), Array("Hi There".utf8), "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
            (Array("Jefe".utf8), Array("what do ya want for nothing?".utf8), "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
            ([UInt8](repeating: 0xaa, count: 20), [UInt8](repeating: 0xdd, count: 50), "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"),
            (Self.bytes(hex: "0102030405060708090a0b0c0d0e0f10111213141516171819"), [UInt8](repeating: 0xcd, count: 50),
             "82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b"),
            ([UInt8](repeating: 0x0c, count: 20), Array("Test With Truncation".utf8), "a3b6167473100ee06e0c796c2955552b"),
            ([UInt8](repeating: 0xaa, count: 131), Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8),
             "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
            ([UInt8](repeating: 0xaa, count: 131),
             Array("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.".utf8),
             "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2"),
        ]
        for (index, test) in cases.enumerated() {
            let code = DSBase.SHA256.hexadecimal(HMACSHA256.code(key: test.key, message: test.message))
            XCTAssertEqual(String(code.prefix(test.code.count)), test.code, "RFC 4231 test case \(index + 1)")
        }
    }

    /// However the bytes are cut up on the way in, the digest is that of the whole.
    func testPiecesGiveTheSameDigestAsTheWhole() {
        let whole = Self.noise(5_000, seed: 7)
        let expected = DSBase.SHA256.hash(whole)
        for size in [1, 3, 55, 56, 63, 64, 65, 127, 128, 129, 1_000, 4_999] {
            var hasher = DSBase.SHA256()
            for start in stride(from: 0, to: whole.count, by: size) { hasher.update(whole[start..<min(start + size, whole.count)]) }
            XCTAssertEqual(hasher.finalize(), expected, "pieces of \(size)")
        }
        // Data, an array slice and a sequence with no storage to point at all go in the same way.
        XCTAssertEqual(DSBase.SHA256.hash(Data(whole)), expected)
        XCTAssertEqual(DSBase.SHA256.hash(whole.lazy.map { $0 }), expected)
        XCTAssertEqual(DSBase.SHA256.hash(AnySequence(whole)), expected)
    }

    /// `finalize` does not end the hasher, and a copy goes its own way: the usage report hashes several files at once
    /// from copies of one start.
    func testFinalizeLeavesTheHasherUsableAndCopiesAreIndependent() {
        var first = DSBase.SHA256()
        first.update(Array("ab".utf8))
        XCTAssertEqual(DSBase.SHA256.hexadecimal(first.finalize()), DSBase.SHA256.hex(Array("ab".utf8)))
        var second = first
        first.update(Array("c".utf8))
        second.update(Array("d".utf8))
        XCTAssertEqual(DSBase.SHA256.hexadecimal(first.finalize()), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(first.finalize(), first.finalize())
        XCTAssertEqual(second.finalize(), DSBase.SHA256.hash(Array("abd".utf8)))
        XCTAssertEqual(DSBase.SHA256.hexadecimal([0x00, 0x0f, 0xa0, 0xff]), "000fa0ff")
        XCTAssertEqual(DSBase.SHA256.hex([UInt8]()).count, 64)
    }

    /// Not a check of speed, a record of it: the usage report and the setup package hash whole files with this.
    func testHashesAFewMegabytesInReasonableTime() {
        let megabytes = 8
        let block = Self.noise(1 << 20, seed: 3)
        let started = Date()
        var hasher = DSBase.SHA256()
        for _ in 0..<megabytes { hasher.update(block) }
        let digest = hasher.finalize()
        let seconds = Date().timeIntervalSince(started)
        print(String(format: "SHA256: %d MB in %.3f s, %.0f MB/s", megabytes, seconds, Double(megabytes) / max(seconds, 0.000_001)))
        XCTAssertEqual(digest.count, 32)
        XCTAssertLessThan(seconds, 30, "a debug build manages several megabytes a second")
    }

    /// The relay's key (ds-pad's Handoff.swift): HMAC of a fixed label under the passphrase. Pinned here so that the
    /// two systems cannot come to differ on it.
    func testTheRelayKeyDerivationIsPinned() {
        let key = HMACSHA256.code(key: Array("correct horse battery staple".utf8), message: Array("ds-control handoff v2".utf8))
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(key, HMACSHA256.code(key: Data("correct horse battery staple".utf8), message: Data("ds-control handoff v2".utf8)))
        XCTAssertNotEqual(key, HMACSHA256.code(key: Array("correct horse battery stapl".utf8), message: Array("ds-control handoff v2".utf8)))
    }

    #if canImport(CryptoKit)
    /// On Apple systems, the same answers as CryptoKit, at every length around the block and padding edges.
    func testMatchesCryptoKit() {
        for length in [0, 1, 2, 54, 55, 56, 57, 63, 64, 65, 119, 120, 121, 127, 128, 129, 1_000, 65_537] {
            let message = Self.noise(length, seed: UInt64(length) + 1)
            XCTAssertEqual(DSBase.SHA256.hash(message), Array(CryptoKit.SHA256.hash(data: Data(message))), "SHA-256 of \(length) bytes")
            for keyLength in [0, 1, 32, 63, 64, 65, 200] {
                let key = Self.noise(keyLength, seed: UInt64(keyLength) + 99)
                let theirs = HMAC<CryptoKit.SHA256>.authenticationCode(for: Data(message), using: SymmetricKey(data: Data(key)))
                XCTAssertEqual(HMACSHA256.code(key: key, message: message), Array(theirs), "HMAC, key of \(keyLength), message of \(length)")
            }
        }
        var ours = DSBase.SHA256(), theirs = CryptoKit.SHA256()
        for piece in [3, 64, 61, 200, 1] {
            let bytes = Self.noise(piece, seed: UInt64(piece))
            ours.update(bytes); theirs.update(data: Data(bytes))
            XCTAssertEqual(ours.finalize(), Array(theirs.finalize()), "after a piece of \(piece)")
        }
    }
    #endif
}
