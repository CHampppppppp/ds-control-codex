import XCTest
@testable import DSConfig

/// AC-CLI (card rule 9): blocks only a person may change, checked by what a change names and by what it would change.
/// The mechanism is tested with a block that exists today (`light`, registered only here); `agent` is refused before
/// it exists.
final class ToolHumanOnlyTests: XCTestCase {
    let light: Set<String> = ["light"]

    func refusal(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) -> ToolProblem? {
        do { try body(); XCTFail("not refused", file: file, line: line); return nil } catch { return error as? ToolProblem }
    }
    func op(_ json: String) throws -> ConfigOp { try ConfigOp(json: try JSONSerialization.jsonObject(with: Data(json.utf8))) }

    func testEveryFormOfWritingIsRefusedByWhatItNames() throws {
        let forms = [
            #"{"op":"set","ref":"setting:light.brightness","value":0.2}"#,
            #"{"op":"set","ref":"block:light","field":"brightness","value":0.2}"#,
            #"{"op":"set","ref":"global","field":"light.brightness","value":0.2}"#,
            #"{"op":"unset","ref":"block:light"}"#,
            #"{"op":"unset","ref":"setting:light.states"}"#,
        ]
        for form in forms {
            let problem = refusal { try ToolHumanOnly.check([try op(form)], blocks: light) }
            XCTAssertEqual(problem?.code, .humanOnly, form)
            XCTAssertEqual(problem?.ref, "block:light")
        }
        XCTAssertEqual(refusal { try ToolHumanOnly.check(resetting: ["haptics", "light"], blocks: light) }?.code, .humanOnly)
        XCTAssertNoThrow(try ToolHumanOnly.check([try op(#"{"op":"set","ref":"setting:haptics.enabled","value":false}"#)], blocks: light))
    }

    func testWhatAChangeTouchesIsCheckedToo() throws {
        // A Profile's own light layer is in the block too.
        XCTAssertEqual(ToolHumanOnly.blocksTouched(by: ["apps", "com.apple.Safari", "light", "brightness"]), ["apps", "light"])
        XCTAssertThrowsError(try ToolHumanOnly.check([ConfigChange(path: ["apps", "com.x", "light", "enabled"], before: true, after: false)], blocks: light))
        // Through dsctl: an app's own setting writes under `apps`.
        let saved = InstalledApps.provider; defer { InstalledApps.provider = saved }
        InstalledApps.provider = { [.init(id: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app")] }
        let lab = CLILab()
        lab.humanOnly = ["apps"]
        XCTAssertEqual(lab.dsctl("bind l1+cross keys cmd+t --app com.apple.Safari").code, "HUMAN_ONLY")
        lab.humanOnly = []
        XCTAssertEqual(lab.dsctl("bind l1+cross keys cmd+t --app com.apple.Safari --check").code, "CHECKED")
        XCTAssertEqual(lab.writes, 0)
    }

    func testAgentBlockIsRefusedInEveryForm() throws {
        XCTAssertNotNil(ConfigDocument(Configuration.shipped).value(at: ["agent"]))
        XCTAssertTrue(ToolHumanOnly.blocks.contains("agent"))
        let lab = CLILab()
        // Every way an Agent might name it is refused as human-only, never as "no such setting", so it does not try another.
        for line in ["set agent open", "set agent-permissions open", "set permissions all", "agent level open", "permissions open"] {
            XCTAssertEqual(lab.dsctl(line).code, "HUMAN_ONLY", line)
        }
        for form in [
            #"{"op":"set","ref":"setting:agent.tier","value":"direct"}"#,
            #"{"op":"set","ref":"block:agent","field":"speech","value":true}"#,
            #"{"op":"set","ref":"global","field":"agent.tier","value":"direct"}"#,
            #"{"op":"unset","ref":"block:agent"}"#,
        ] {
            let problem = refusal { try ToolHumanOnly.check([try op(form)]) }
            XCTAssertEqual(problem?.code, .humanOnly, form)
            XCTAssertEqual(problem?.ref, "block:agent", form)
        }
        XCTAssertEqual(refusal { try ToolHumanOnly.check(resetting: ["agent"]) }?.code, .humanOnly)
        XCTAssertEqual(lab.writes, 0)
    }
}
