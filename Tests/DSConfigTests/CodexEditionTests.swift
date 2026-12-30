import Foundation
import XCTest
@testable import DSConfig

final class CodexEditionTests: XCTestCase {
    func testCodexPreset() throws {
        let app = "win:aumid:OpenAI.Codex_2p2nqsd0c76g0!App"
        var template = Configuration.shipped
        template.apps[app] = template.appStart(app)
        let lab = CLILab(template)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let rows = try String(contentsOf: root.appendingPathComponent("config/codex-windows.txt"), encoding: .utf8)
        let result = lab.dsctl("apply preset.txt", lines: rows.components(separatedBy: .newlines))
        XCTAssertTrue(result.ok, result.text)
        guard result.ok else { return }
        let data = try Data(contentsOf: root.appendingPathComponent("config/codex-windows.json"))
        let preset = try Configuration.validated(data)
        XCTAssertEqual(try preset.encoded(differencesOnly: true, local: false), try lab.current.encoded(differencesOnly: true, local: false))
        XCTAssertEqual(preset.apps[app]?.base["square"], .backspace)
        XCTAssertEqual(preset.apps[app]?.base["r2"], .return)
        XCTAssertEqual(preset.apps[app]?.base["l2"], .escape)
        XCTAssertFalse(preset.parameters.lockScreenOnLock)
        XCTAssertFalse(preset.dictation.micLock)
    }
}
