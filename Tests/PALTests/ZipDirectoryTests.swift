import XCTest
import PAL

/// XP-116: the check of a zip file's entries before unpacking, shared by every system. The archives and the cases
/// are those of the App's `SetupPackageTests.testZipWithDotDotOrLinkIsRejectedBeforeUnpacking`, built the same way.
final class ZipDirectoryTests: XCTestCase {
    /// One central-directory record: made on Unix, the mode in the external attributes.
    private func entry(_ name: String, mode: Int, size: Int = 0, madeBy: Int = 3) -> Data {
        var d = Data()
        func u16(_ v: Int) { d.append(UInt8(v & 0xff)); d.append(UInt8(v >> 8 & 0xff)) }
        func u32(_ v: Int) { u16(v & 0xffff); u16(v >> 16 & 0xffff) }
        let name = Data(name.utf8)
        u32(0x0201_4b50); u16(madeBy << 8 | 20); u16(20); u16(0); u16(0); u16(0); u16(0); u32(0); u32(0); u32(size)
        u16(name.count); u16(0); u16(0); u16(0); u16(0); u32(mode << 16); u32(0); d.append(name)
        return d
    }
    /// An archive that is only its directory and end record (no file data: the check never reads any).
    private func zip(_ entries: [Data], count: Int? = nil) -> Data {
        var d = Data(), directory = Data(); entries.forEach { directory.append($0) }
        d.append(directory)
        func u16(_ v: Int) { d.append(UInt8(v & 0xff)); d.append(UInt8(v >> 8 & 0xff)) }
        func u32(_ v: Int) { u16(v & 0xffff); u16(v >> 16 & 0xffff) }
        u32(0x0605_4b50); u16(0); u16(0); u16(count ?? entries.count); u16(count ?? entries.count); u32(directory.count); u32(0); u16(0)
        return d
    }
    private func problem(_ data: Data, maxEntries: Int = 1088, maxTotalBytes: Int = 64 * 1024 * 1024) -> ZipDirectory.Problem? {
        do { try ZipDirectory.check(data, maxEntries: maxEntries, maxTotalBytes: maxTotalBytes); return nil } catch { return error as? ZipDirectory.Problem }
    }

    func testAnOrdinaryArchivePasses() {
        XCTAssertNil(problem(zip([entry("assets/voice/a.wav", mode: 0o100644)])))
        XCTAssertNil(problem(zip([entry("manifest.json", mode: 0o100644, size: 300), entry("assets/", mode: 0o040755),
                                  entry("assets/名字.wav", mode: 0o100644, size: 5000)])))
        XCTAssertNil(problem(zip([])), "an empty archive has nothing wrong in it")
    }

    func testNamesThatLeaveTheFolderAreRefused() {
        for name in ["../evil", "/etc/x", "assets/a\\b", "a/../b", "a/./b", "./a", "a/..", "tab\tname", ".."] {
            XCTAssertEqual(problem(zip([entry(name, mode: 0o100644)])), .path(name), name)
        }
        XCTAssertEqual(problem(zip([entry("ok.txt", mode: 0o100644), entry("../evil", mode: 0o100644)])), .path("../evil"),
                       "one bad entry refuses the whole archive")
    }

    func testASymbolicLinkIsRefused() {
        XCTAssertEqual(problem(zip([entry("assets/voice/l.wav", mode: 0o120777)])), .link("assets/voice/l.wav"))
        XCTAssertNil(problem(zip([entry("assets/voice/l.wav", mode: 0o120777, madeBy: 0)])),
                     "the mode bits mean a file type only in an archive made on Unix")
    }

    func testWhatIsNotAZipIsRefused() {
        XCTAssertEqual(problem(Data("not a zip at all, just text....".utf8)), .notZip)
        XCTAssertEqual(problem(Data()), .notZip)
        XCTAssertEqual(problem(Data(repeating: 0, count: 21)), .notZip, "shorter than an end record")
    }

    func testADamagedDirectoryIsRefused() {
        let good = zip([entry("a.txt", mode: 0o100644)])
        XCTAssertEqual(problem(zip([entry("a.txt", mode: 0o100644)], count: 2)), .directory, "the end record promises an entry that is not there")
        var wrongSignature = good; wrongSignature[0] = 0
        XCTAssertEqual(problem(wrongSignature), .directory)
        var beyond = good
        beyond[beyond.count - 22 + 12] = 0xff; beyond[beyond.count - 22 + 13] = 0xff      // the directory's size: larger than the file
        XCTAssertEqual(problem(beyond), .directoryOrCount)
        var badName = Data(); badName.append(entry("ab", mode: 0o100644))
        badName[badName.count - 2] = 0xff; badName[badName.count - 1] = 0xfe            // not UTF-8
        XCTAssertEqual(problem(zip([badName])), .name)
    }

    func testTheLimitsHold() {
        let three = zip((1...3).map { entry("f\($0).bin", mode: 0o100644, size: 1000) })
        XCTAssertNil(problem(three, maxEntries: 3, maxTotalBytes: 3000))
        XCTAssertEqual(problem(three, maxEntries: 2, maxTotalBytes: 3000), .directoryOrCount)
        XCTAssertEqual(problem(three, maxEntries: 3, maxTotalBytes: 2999), .totalTooBig)
        XCTAssertEqual(problem(zip([entry("huge.bin", mode: 0o100644, size: 0xFFFF_FFFF)])), .entryTooBig,
                       "a size kept in the 64-bit extension is not read, so it is refused")
    }
}
