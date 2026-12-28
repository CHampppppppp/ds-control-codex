import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

/// PICK-EGO F3: `Create + Options` stops the Agent through `InputCoordinator.receive` itself, whatever early return
/// the coordinator would otherwise take (key recorder open, voice input, waiting for release, inactive, stale deadline).
final class CoordinatorTakeoverTests: XCTestCase {
    private struct Rig {
        let coordinator: InputCoordinator
        let service: AgentPickService
        var aborts: () -> [String]
    }

    private func rig() -> Rig {
        let c = Desk.coordinator(configuration: ConfigFixture.value(#""base":{}"#),
                                         keyboard: Desk.keyboard(create: { _, _ in false }, post: { _ in }),
                                         target: { .init(pid: 1, launch: 1) }, sessionAvailable: { true })
        let service = AgentPickService()
        service.onMain = { $0() }
        service.log = { _ in }
        service.emitCue = { _, _ in true }
        service.emitWebCue = { _, _ in }
        var aborted: [String] = []
        // A `pick run` between steps: the takeover path that needs no AX or page.
        service.scriptAbort = { code, _ in aborted.append(code); service.scriptAbort = nil }
        c.onAgentPick = { input, time, enabled in service.receive(&input, at: time, enabled: enabled) }
        return Rig(coordinator: c, service: service, aborts: { aborted })
    }

    private let chord = DesktopInput.Snapshot(buttons: [.create, .options])

    func testTakeoverReachesTheAgentInEveryEarlyReturnState() {
        let states: [(String, (InputCoordinator) -> DesktopInput.Cause)] = [
            ("key recorder open", { c in c.begin(.init(), at: 0); XCTAssertTrue(c.startRecording(at: 0.01)); return .input }),
            ("voice input", { c in c.begin(.init(), at: 0); c.session.voiceBlocked = true; return .input }),
            ("waiting for release", { c in c.begin(.init(), at: 0); c.physicalNeedsRelease = true; return .input }),
            ("inactive", { _ in .input }),
            ("stale Options deadline", { c in c.begin(.init(), at: 0); return .optionsDeadline(UUID()) }),
        ]
        for (name, enter) in states {
            let r = rig()
            let cause = enter(r.coordinator)
            r.coordinator.receive(chord, cause: cause, at: 1)
            XCTAssertEqual(r.aborts(), ["TAKEOVER"], "takeover must reach the Agent: \(name)")
        }
    }

    /// The wait for release is the person's: a swallowed chord still held does not end it.
    func testASwallowedChordStillHeldKeepsTheWaitForRelease() {
        let r = rig()
        r.coordinator.begin(.init(), at: 0)
        r.coordinator.physicalNeedsRelease = true
        r.coordinator.receive(chord, cause: .input, at: 1)
        XCTAssertEqual(r.aborts(), ["TAKEOVER"])
        XCTAssertTrue(r.coordinator.physicalNeedsRelease, "the chord is still physically held")
        r.coordinator.receive(.init(), cause: .input, at: 1.1)
        XCTAssertFalse(r.coordinator.physicalNeedsRelease)
    }

    /// Without the chord, a frame reaches the Agent once, at its usual place, with the layer's enabled flag.
    func testOtherFramesReachTheAgentOnceAsBefore() {
        let c = Desk.coordinator(configuration: ConfigFixture.value(#""base":{}"#),
                                         keyboard: Desk.keyboard(create: { _, _ in false }, post: { _ in }),
                                         target: { .init(pid: 1, launch: 1) }, sessionAvailable: { true })
        var calls: [Bool] = []
        c.onAgentPick = { _, _, enabled in calls.append(enabled) }
        c.begin(.init(), at: 0)
        c.receive(.init(buttons: [.cross]), cause: .input, at: 1)
        XCTAssertEqual(calls, [true])
        c.receive(chord, cause: .input, at: 2)
        XCTAssertEqual(calls, [true, false], "the chord frame is fed once, first")
        calls = []
        XCTAssertTrue(c.startRecording(at: 3))
        c.receive(.init(buttons: [.cross]), cause: .input, at: 3.1)
        XCTAssertEqual(calls, [], "the recorder still keeps ordinary frames to itself")
    }
}
