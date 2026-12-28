import XCTest
import Foundation
@testable import DSBase

/// The file calls mean the same on both systems: these run on each, in a folder of their own under the temporary one.
final class FilesTests: XCTestCase {
    private var folder = ""
    private func at(_ name: String) -> String { URL(fileURLWithPath: folder).appendingPathComponent(name).path }

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dsbase-files-\(UUID().uuidString)").path
        try Files.makePrivateFolder(folder)
    }
    /// DSBASE_KEEP_FILES=1 leaves the folder behind and prints where it is, to look at what was made with the
    /// system's own tools (icacls, ls -l).
    override func tearDown() {
        if ProcessInfo.processInfo.environment["DSBASE_KEEP_FILES"] == "1" { print("DSBASE-FILES kept \(name): \(folder)"); return }
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func failure(_ kind: Files.Failure.Kind, _ what: String, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), what, line: line) { XCTAssertEqual(($0 as? Files.Failure)?.kind, kind, what, line: line) }
    }

    /// A link needs a privilege on Windows (or Developer Mode): without it there is nothing to test.
    private func link(_ name: String, to target: String) throws {
        do { try FileManager.default.createSymbolicLink(atPath: at(name), withDestinationPath: target) }
        catch { throw XCTSkip("this account cannot make links: \(error.localizedDescription)") }
    }

    func testFacts() throws {
        XCTAssertNil(try Files.facts(at("nothing")))
        XCTAssertNil(try Files.facts(at("no folder/nothing")))
        XCTAssertNil(try Files.facts(at("nothing"), followLinks: true))

        try Files.writePrivate(Data("twelve bytes".utf8), to: at("a.txt"))
        let file = try XCTUnwrap(Files.facts(at("a.txt")))
        XCTAssertEqual(file.kind, .file); XCTAssertEqual(file.size, 12); XCTAssertTrue(file.ownedByThisUser)
        XCTAssertEqual(try Files.facts(at("a.txt")), file, "two looks at one file")
        XCTAssertEqual(try Files.facts(at("a.txt"), followLinks: true), file)

        let here = try XCTUnwrap(Files.facts(folder))
        XCTAssertEqual(here.kind, .folder); XCTAssertTrue(here.ownedByThisUser)
        XCTAssertNotEqual(here.identity, file.identity)

        try Files.writePrivate(Data("other".utf8), to: at("b.txt"))
        let other = try XCTUnwrap(Files.facts(at("b.txt")))
        XCTAssertNotEqual(other.identity, file.identity)
        XCTAssertEqual(other.identity.volume, file.identity.volume)

        // A file put in place of another is another file, though the name is the same.
        try Files.writePrivate(Data("twelve bytes".utf8), to: at("a.txt"))
        let replaced = try XCTUnwrap(Files.facts(at("a.txt")))
        XCTAssertEqual(replaced.size, 12); XCTAssertNotEqual(replaced.identity, file.identity)

        // What the system put there is not this user's.
        #if os(Windows)
        let systems = (ProcessInfo.processInfo.environment["SystemRoot"] ?? #"C:\Windows"#) + #"\System32\kernel32.dll"#
        #else
        let systems = "/bin/ls"
        #endif
        let foreign = try XCTUnwrap(Files.facts(systems))
        XCTAssertEqual(foreign.kind, .file); XCTAssertFalse(foreign.ownedByThisUser); XCTAssertFalse(Files.isPrivate(systems))
        XCTAssertGreaterThan(foreign.size, 1000)

        // A file that is only written to stays the same file.
        try Files.appendPrivate(Data("!".utf8), to: at("a.txt"))
        let longer = try XCTUnwrap(Files.facts(at("a.txt")))
        XCTAssertEqual(longer.size, 13); XCTAssertEqual(longer.identity, replaced.identity)
    }

    func testLinks() throws {
        try Files.writePrivate(Data("target".utf8), to: at("target.txt"))
        try FileManager.default.createDirectory(atPath: at("inside"), withIntermediateDirectories: false)
        try link("to file", to: at("target.txt"))
        try link("to nothing", to: at("gone.txt"))
        try link("to folder", to: at("inside"))
        let target = try XCTUnwrap(Files.facts(at("target.txt")))

        XCTAssertEqual(try Files.facts(at("to file"))?.kind, .link)
        XCTAssertNotEqual(try Files.facts(at("to file"))?.identity, target.identity, "the link is a thing of its own")
        XCTAssertEqual(try Files.facts(at("to file"), followLinks: true), target)
        XCTAssertEqual(try Files.facts(at("to nothing"))?.kind, .link)
        XCTAssertNil(try Files.facts(at("to nothing"), followLinks: true))
        XCTAssertEqual(try Files.facts(at("to folder"))?.kind, .link)
        XCTAssertEqual(try Files.facts(at("to folder"), followLinks: true)?.kind, .folder)

        // Reading goes through a link, as the configuration reader always has.
        XCTAssertEqual(try Files.contents(of: at("to file"), most: 100), Data("target".utf8))
        failure(.missing, "a link to nothing has nothing to read") { _ = try Files.contents(of: at("to nothing"), most: 100) }
        failure(.notFile, "a link to a folder") { _ = try Files.contents(of: at("to folder"), most: 100) }

        // Appending does not: what the link points at is left alone, and nothing is made where it points.
        failure(.link, "append through a link") { try Files.appendPrivate(Data("x".utf8), to: at("to file")) }
        failure(.link, "append through a link to nothing") { try Files.appendPrivate(Data("x".utf8), to: at("to nothing")) }
        XCTAssertEqual(try Files.contents(of: at("target.txt"), most: 100), Data("target".utf8))
        XCTAssertNil(try Files.facts(at("gone.txt")))

        // Putting a file in place replaces the link, not what it points at.
        try Files.writePrivate(Data("new".utf8), to: at("to file"))
        XCTAssertEqual(try Files.facts(at("to file"))?.kind, .file)
        XCTAssertEqual(try Files.contents(of: at("target.txt"), most: 100), Data("target".utf8))
    }

    func testContents() throws {
        try Files.writePrivate(Data(), to: at("empty"))
        XCTAssertEqual(try Files.contents(of: at("empty"), most: 0), Data())
        let bytes = Data((0..<20_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try Files.writePrivate(bytes, to: at("data.bin"))
        XCTAssertEqual(try Files.contents(of: at("data.bin"), most: 20_000), bytes, "exactly as large as allowed")
        XCTAssertEqual(try Files.contents(of: at("data.bin"), most: .max), bytes)
        failure(.tooLarge, "one byte over") { _ = try Files.contents(of: at("data.bin"), most: 19_999) }
        failure(.missing, "nothing there") { _ = try Files.contents(of: at("nothing"), most: 100) }
        failure(.missing, "no folder there") { _ = try Files.contents(of: at("no folder/nothing"), most: 100) }
        failure(.notFile, "a folder") { _ = try Files.contents(of: folder, most: 100) }
        // A device is not read as if it were a file.
        #if os(Windows)
        XCTAssertThrowsError(try Files.contents(of: "NUL", most: 100))
        #else
        failure(.notFile, "a device") { _ = try Files.contents(of: "/dev/null", most: 100) }
        #endif
    }

    func testAFileBelowAFolderIsReachedByNamesAlone() throws {
        try Files.makePrivateFolder(at("ui/two words"))
        try Files.writePrivate(Data("x".utf8), to: at("ui/two words/a.js")); try Files.writePrivate(Data("secret".utf8), to: at("b.js"))
        for read in [Files.contents(in:at:most:), Files.contentsByPath(in:at:most:)] {
            XCTAssertEqual(try read(at("ui"), ["two words", "a.js"], 1), Data("x".utf8))
            for names in [["two words"], ["none.js"], ["two words", "a.js", "a.js"]] { XCTAssertThrowsError(try read(at("ui"), names, 9), "\(names)") }
            XCTAssertThrowsError(try read(at("nothing"), ["a.js"], 9)); XCTAssertThrowsError(try read(at(""), ["b.js"], 5))
        }
        for names in [["..", "b.js"], ["two words/a.js"], ["two words", "a.js:b"]] { XCTAssertThrowsError(try Files.contentsByPath(in: at("ui"), at: names, most: 9)) }
        try link("ui/out", to: at("ui/two words")); try link("ui/two words/l.js", to: at("b.js"))
        for read in [Files.contents(in:at:most:), Files.contentsByPath(in:at:most:)] {
            for names in [["out", "a.js"], ["two words", "l.js"]] { XCTAssertThrowsError(try read(at("ui"), names, 9), "\(names)") }
        }
    }

    func testAppend() throws {
        try Files.appendPrivate(Data("one\n".utf8), to: at("ledger.jsonl"))
        XCTAssertTrue(Files.isPrivate(at("ledger.jsonl")), "made private")
        try Files.appendPrivate(Data("two\n".utf8), to: at("ledger.jsonl"))
        try Files.appendPrivate(Data(), to: at("ledger.jsonl"))
        XCTAssertEqual(try Files.contents(of: at("ledger.jsonl"), most: 100), Data("one\ntwo\n".utf8))
        XCTAssertThrowsError(try Files.appendPrivate(Data("x".utf8), to: folder), "a folder is not appended to")
        XCTAssertThrowsError(try Files.appendPrivate(Data("x".utf8), to: at("no folder/ledger")), "the folder above is not made")
    }

    func testPrivate() throws {
        XCTAssertTrue(Files.isPrivate(folder))
        try Files.makePrivateFolder(at("one/two/three"))
        for name in ["one", "one/two", "one/two/three"] {
            XCTAssertEqual(try Files.facts(at(name))?.kind, .folder, name); XCTAssertTrue(Files.isPrivate(at(name)), name)
        }
        try Files.makePrivateFolder(at("one/two/three"))   // there already: nothing to do, no error
        try Files.makePrivateFolder(at("one/two/") )

        try Files.writePrivate(Data("secret".utf8), to: at("one/key"))
        XCTAssertTrue(Files.isPrivate(at("one/key")))
        try Files.writePrivate(Data("another".utf8), to: at("one/key"))
        XCTAssertTrue(Files.isPrivate(at("one/key")), "still private after it is replaced")
        XCTAssertEqual(try Files.contents(of: at("one/key"), most: 100), Data("another".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: at("one")).sorted(), ["key", "two"], "nothing is left beside it")

        // What Foundation makes in the usual way is open to whoever the folder above lets in (Windows) or to all to
        // read (macOS), unless the folder it is in already keeps them out.
        try FileManager.default.createDirectory(atPath: at("plain"), withIntermediateDirectories: false)
        XCTAssertFalse(Files.isPrivate(at("plain")))
        XCTAssertFalse(Files.isPrivate(at("nothing")))

        failure(.notFile, "a file where the folder should be") { try Files.makePrivateFolder(at("one/key")) }
        XCTAssertThrowsError(try Files.makePrivateFolder(at("one/key/under")))
        XCTAssertThrowsError(try Files.writePrivate(Data("x".utf8), to: at("one/two")), "a folder is not replaced by a file")
        XCTAssertEqual(try Files.facts(at("one/two"))?.kind, .folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: at("one")).sorted(), ["key", "two"], "the failed write left nothing behind")
    }

    func testNamesAndLongPaths() throws {
        let name = "配置 文件 é ü.json"
        try Files.writePrivate(Data("{}".utf8), to: at(name))
        XCTAssertEqual(try Files.facts(at(name))?.size, 2)
        XCTAssertEqual(try Files.contents(of: at(name), most: 10), Data("{}".utf8))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder).contains(name.precomposedStringWithCanonicalMapping)
                      || FileManager.default.contentsOfDirectory(atPath: folder).contains(name))

        // Past 260 characters, where Windows stops without the long-path prefix.
        var deep = folder
        for index in 0..<8 { deep = URL(fileURLWithPath: deep).appendingPathComponent("level-\(index)-" + String(repeating: "x", count: 30)).path }
        XCTAssertGreaterThan(deep.utf16.count, 300)
        try Files.makePrivateFolder(deep)
        let file = URL(fileURLWithPath: deep).appendingPathComponent("deep.txt").path
        try Files.writePrivate(Data("deep".utf8), to: file)
        try Files.appendPrivate(Data("er".utf8), to: file)
        XCTAssertEqual(try Files.contents(of: file, most: 10), Data("deeper".utf8))
        XCTAssertEqual(try Files.facts(file)?.kind, .file)
        XCTAssertTrue(Files.isPrivate(file)); XCTAssertTrue(Files.isPrivate(deep))
    }

    func testAFileOpenForAddingIsMadePrivateAndKeepsWhatItHas() throws {
        for word in ["one", "two"] {
            let file = try Files.openAppending(at("log"))
            try file.write(contentsOf: Data(word.utf8)); try file.close()
        }
        XCTAssertEqual(try Files.contents(of: at("log"), most: 10), Data("onetwo".utf8))
        XCTAssertTrue(Files.isPrivate(at("log")))
        try Files.makePrivateFolder(at("folder"))
        XCTAssertThrowsError(try Files.openAppending(at("folder")))
        try link("link", to: at("log"))
        failure(.link, "a link") { _ = try Files.openAppending(at("link")) }
    }
}
