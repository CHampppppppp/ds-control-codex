import XCTest
@testable import ds_pad

/// UNIFY: the guided install of the browser extension — which folder it points at and which browser it opens
/// on this Mac (the rest: `AgentPickingTests`).
final class WebExtensionInstallTests: XCTestCase {
    private let installed = URL(fileURLWithPath: "/Applications/DS Control 浏览器扩展")
    private let bundled = URL(fileURLWithPath: "/Applications/DS Control.app/Contents/Resources/browser-extension")

    func testPrefersTheInstallersCopyThenTheBundledOneThenNothing() {
        let manifest = { (folder: URL) in folder.appendingPathComponent("manifest.json").path }
        let cases: [(present: Set<String>, expected: URL?)] = [
            ([manifest(installed), manifest(bundled)], installed), ([manifest(bundled)], bundled), ([manifest(installed)], installed), ([], nil),
        ]
        for (present, expected) in cases {
            XCTAssertEqual(WebExtensionInstall.folder(installed: installed, bundled: bundled, exists: { present.contains($0) }), expected, "\(present)")
        }
        XCTAssertNil(WebExtensionInstall.folder(installed: installed, bundled: nil, exists: { _ in false }))
    }

    func testPutsTheExtensionBesideTheAppAndKeepsItCurrent() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appendingPathComponent("ds-extension-" + UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let mine = root.appendingPathComponent("bundled"), there = root.appendingPathComponent("there")
        func write(_ text: String, in folder: URL) throws {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appendingPathComponent("manifest.json"))
        }
        func read() throws -> String { try String(contentsOf: there.appendingPathComponent("manifest.json"), encoding: .utf8) }
        try WebExtensionInstall.place(mine, at: there); XCTAssertFalse(files.fileExists(atPath: there.path), "a build without the extension")
        try write("DS Control 1", in: mine); try WebExtensionInstall.place(mine, at: there); XCTAssertEqual(try read(), "DS Control 1")
        try write("DS Control 2", in: mine); try WebExtensionInstall.place(mine, at: there); XCTAssertEqual(try read(), "DS Control 2")
        try write("another program", in: there); try WebExtensionInstall.place(mine, at: there); XCTAssertEqual(try read(), "another program")
    }

    func testOpensTheFirstChromeFamilyBrowserThatIsInstalled() {
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app"), chromium = URL(fileURLWithPath: "/Applications/Chromium.app")
        XCTAssertEqual(WebExtensionInstall.browser(locate: { $0 == "com.google.Chrome" ? chrome : $0 == "org.chromium.Chromium" ? chromium : nil }), chrome)
        XCTAssertEqual(WebExtensionInstall.browser(locate: { $0 == "org.chromium.Chromium" ? chromium : nil }), chromium)
        XCTAssertNil(WebExtensionInstall.browser(locate: { _ in nil }))
    }
}
