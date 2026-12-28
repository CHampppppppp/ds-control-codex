@testable import DSBase
import Foundation
import XCTest

/// Paths and Runtime (XP-103 step f). On macOS each Paths call is the Foundation call the code made before; the
/// expectations that hold on both systems are checked on both, the Windows spellings on Windows.
final class PathsTests: XCTestCase {
    func testWhatHoldsOnBothSystems() {
        XCTAssertTrue(Paths.isAbsolute("/tmp/a"))
        XCTAssertFalse(Paths.isAbsolute("a/b"))
        XCTAssertFalse(Paths.isAbsolute("~/a"))
        XCTAssertFalse(Paths.isAbsolute(""))
        XCTAssertEqual(Paths.standardized("/a/./b/../c"), "/a/c")
        XCTAssertEqual(Paths.standardized("/a//b/"), "/a/b")
        XCTAssertEqual(Paths.parent("/a/b"), "/a")
        XCTAssertEqual(Paths.parent("/a/b/"), "/a")
        XCTAssertEqual(Paths.parent("/a"), "/")
        XCTAssertEqual(Paths.parent("/"), "/", "a root is its own parent: a walk up stops")
        XCTAssertEqual(Paths.expandingTilde("~"), Paths.home)
        XCTAssertEqual(Paths.expandingTilde("~/x/y.json"), Paths.home + "/x/y.json")
        XCTAssertEqual(Paths.expandingTilde("/x/~/y"), "/x/~/y")
        XCTAssertTrue(Paths.isAbsolute(Paths.home), Paths.home)
        XCTAssertTrue(Paths.isAbsolute(Paths.currentFolder), Paths.currentFolder)
        XCTAssertFalse(Paths.home.contains("\\"), "one separator: \(Paths.home)")
        var walked = Paths.currentFolder, steps = 0
        while Paths.parent(walked) != walked && steps < 100 { walked = Paths.parent(walked); steps += 1 }
        XCTAssertLessThan(steps, 100, "a walk up from the current folder reaches a root")
        XCTAssertTrue(Paths.isAbsolute(walked), walked)
    }

    #if os(Windows)
    func testWindowsSpellings() {
        for path in ["C:/a", #"c:\a"#, "C:/", #"\\server\share\a"#, "//server/share/a", #"\a"#] { XCTAssertTrue(Paths.isAbsolute(path), path) }
        for path in ["C:a", "a:", "1:/a", #"a\b"#, #".\a"#] { XCTAssertFalse(Paths.isAbsolute(path), path) }
        XCTAssertEqual(Paths.standardized(#"C:\a\.\b\..\c\"#), "C:/a/c")
        XCTAssertEqual(Paths.standardized("C:/.."), "C:/")
        XCTAssertEqual(Paths.standardized("//server/share/a/../b"), "//server/share/b")
        XCTAssertEqual(Paths.parent(#"C:\a\b"#), "C:/a")
        XCTAssertEqual(Paths.parent("C:/a"), "C:/")
        XCTAssertEqual(Paths.parent("C:/"), "C:/", "XP-003 row 8: Foundation gives an empty string here")
        XCTAssertEqual(Paths.parent("//server/share/a"), "//server/share/")
        XCTAssertEqual(Paths.parent("//server/share/"), "//server/share/")
        XCTAssertEqual(Paths.expandingTilde(#"~\x\y"#), Paths.home + "/x/y")
        XCTAssertTrue(Paths.home.dropFirst().hasPrefix(":/"), Paths.home)
    }
    #endif

    func testTheTestRunKnowsItIsOne() {
        XCTAssertTrue(Runtime.underTest, "XCTest is loaded: on Windows only its module-qualified class name is found")
    }
}
