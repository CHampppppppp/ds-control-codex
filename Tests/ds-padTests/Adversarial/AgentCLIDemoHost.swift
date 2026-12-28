import XCTest
import DSConfig
@testable import ds_pad

/// AC-RED: the App side of `scripts/agent-cli-demo.sh` — the real store, tool service and file watcher with a fake
/// controller, in the demo's temporary folder. Skipped unless `DS_AGENT_CLI_DEMO_DIR` names that folder; it writes
/// `ready` (the socket path and the config folder) there and runs until the script writes `stop` (at most 10 minutes).
final class AgentCLIDemoHost: XCTestCase {
    func testServeTheDemo() throws {
        guard let folder = ProcessInfo.processInfo.environment["DS_AGENT_CLI_DEMO_DIR"] else {
            throw XCTSkip("run by scripts/agent-cli-demo.sh")
        }
        let demo = URL(fileURLWithPath: folder)
        let rig = try AppRig(); defer { rig.close() }
        try Data(rig.running.encoded()).write(to: rig.config)
        rig.settle(1)
        let ready = ["socket": rig.socket, "config": rig.config.path, "home": rig.dir.appendingPathComponent("home").path]
        try JSONSerialization.data(withJSONObject: ready).write(to: demo.appendingPathComponent("ready.json"))
        let stop = demo.appendingPathComponent("stop")
        rig.spin(until: { FileManager.default.fileExists(atPath: stop.path) }, seconds: 600)
        print("demo host: cues \(rig.fileCues.map(\.rawValue)) \(rig.cues.map(\.rawValue))")
    }
}
