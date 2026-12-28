// XP-309: a Setup exported on one system imports on the other. The samples were exported by the App itself: the Mac's
// (Tests/Fixtures/setup-from-mac) on a Mac, Windows' (setup-from-windows) on Windows. Both are imported here on
// whichever system runs the test, so each system checks the other's export and its own.
import XCTest
import DSConfig
import DSRuntime

final class SetupAcrossSystemsTests: XCTestCase {
    private var roots: [URL] = []
    override func tearDown() { roots.forEach { try? FileManager.default.removeItem(at: $0) } }

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")
    private final class State { var configuration = Configuration.builtIn }

    /// Imports `package` into an empty home; the configuration it ends with and the home.
    private func imported(_ package: String) throws -> (Configuration, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        roots.append(root)
        let state = State()
        let importer = SetupImporter(root: { root }, current: { state.configuration }) { candidate, done in
            state.configuration = candidate; done(.success(candidate))
        }
        let plan = try importer.open(Self.fixtures.appendingPathComponent(package))
        var result: Result<String, Error>?
        importer.commit(plan.token) { result = $0 }
        _ = try XCTUnwrap(result).get()
        return (state.configuration, root)
    }

    func testTheMacsSetupImportsWhole() throws {
        let (c, root) = try imported("setup-from-mac/mac-setup.dscsetup.zip")
        // The Mac's apps stay as they are; this system shows them as another system's.
        XCTAssertEqual(Set(c.apps.keys).subtracting([Configuration.selfApp]), ["com.apple.Safari", "com.apple.finder"])
        XCTAssertEqual(c.apps["com.apple.Safari"]?.parameters.cursorSpeed, 900)
        // ⌘⇧4 is the primary modifier, Shift and 4: Ctrl+Shift+4 on Windows.
        XCTAssertEqual(c.macros["user:screenshot-area"]?.chord.map(\.name), ["PrimaryLeft", "ShiftLeft", "Digit4"])
        XCTAssertEqual(c.macros["user:new-finder-window"]?.chord.map(\.name), ["PrimaryLeft", "KeyN"])
        for path in ["assets/voice/stretch.wav", "assets/wheel/sunset.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path), path)
        }
        XCTAssertEqual(c.reminders.items?.first?.voices.first?.path, "assets/voice/stretch.wav")
    }

    func testTheMacsProfileImports() throws {
        let (c, _) = try imported("setup-from-mac/mac-safari.dscsetup")
        XCTAssertEqual(c.apps["com.apple.Safari"]?.parameters.cursorSpeed, 900)
        XCTAssertEqual(c.macros["user:screenshot-area"]?.chord.map(\.name), ["PrimaryLeft", "ShiftLeft", "Digit4"])
    }

    func testWindowsSetupImportsWhole() throws {
        let (c, root) = try imported("setup-from-windows/windows-setup.dscsetup.zip")
        XCTAssertEqual(Set(c.apps.keys).subtracting([Configuration.selfApp]), ["win:exe:notepad.exe", "win:aumid:Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"])
        // Ctrl+T recorded on Windows is the primary modifier: ⌘T on a Mac.
        XCTAssertEqual(c.macros["user:new-tab"]?.chord.map(\.name), ["PrimaryLeft", "KeyT"])
        // A Windows folder stays a file on a Mac (opened nowhere), never an address with the scheme "C".
        guard case .action(.open(let folder))? = c.wheel[.downLeft]?.content else { return XCTFail("no open droplet") }
        XCTAssertEqual(OpenTarget(folder), .file(#"C:\Windows"#))
        for path in ["assets/voice/break.wav", "assets/wheel/leaf.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path), path)
        }
    }

    func testWindowsProfileImports() throws {
        let (c, _) = try imported("setup-from-windows/windows-notepad.dscsetup")
        XCTAssertNotNil(c.apps["win:exe:notepad.exe"])
        XCTAssertEqual(c.macros["user:new-tab"]?.chord.map(\.name), ["PrimaryLeft", "KeyT"])
    }
}
