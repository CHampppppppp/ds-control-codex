import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// `InputCoordinator.InputOwner`: one mode holds the controller at a time, and a new one ends the others.
final class InputOwnerTests: XCTestCase {
    private typealias Owner = InputCoordinator.InputOwner
    private let wheelConfig = ConfigFixture.value(#""wheel":{"up":{"emoji":"🚀","name":"复制","action":"copy"}}"#)
    private var surface: PadSurface?
    private var web: [[WebLayer.Command]] = [], wheel: [SkillWheel.Event] = []

    private func fixture() -> OptionsCoordinatorFixture {
        let f = OptionsCoordinatorFixture(), config = wheelConfig
        f.coordinator.useConfiguration { config }
        f.coordinator.webRefusal = { nil }
        f.coordinator.padSurface = { [unowned self] in surface }
        f.coordinator.onWeb = { [unowned self] commands, _ in web.append(commands) }
        f.coordinator.onWheel = { [unowned self] event, _, _ in wheel.append(event) }
        return f
    }
    private func openWeb(_ f: OptionsCoordinatorFixture, at t: Double) {
        f.receive(.init(buttons: [.l1]), at: t); f.receive(.init(), at: t + 0.05); f.receive(.init(buttons: [.l1]), at: t + 0.1)
        f.receive(.init(), at: t + 0.15)
    }
    private func openWheel(_ f: OptionsCoordinatorFixture, at t: Double) {
        f.receive(.init(l2: 1, r2: 1), at: t)
    }

    func testOnlyTheOrdinaryMappingsAtRest() {
        let f = fixture()
        XCTAssertEqual(f.coordinator.owner, .desktop); XCTAssertTrue(f.coordinator.holds(.desktop))
        XCTAssertEqual(f.coordinator.owners, [])
    }

    func testVoiceEndsTheWebLayerAndTellsThePage() {
        let f = fixture()
        openWeb(f, at: 1)
        XCTAssertEqual(f.coordinator.owner, .web)
        XCTAssertTrue(f.coordinator.prepareVoice(at: 2))
        XCTAssertEqual(f.coordinator.owners, [.voice]); XCTAssertFalse(f.coordinator.webOpen)
        XCTAssertEqual(web.last, [.close], "the page drops its hints when voice starts")
        f.coordinator.voiceReleased()
        XCTAssertEqual(f.coordinator.owner, .desktop)
    }

    /// Every kind of droplet that sends keys does so on this system, and what it pressed comes up again.
    func testEveryKindOfDropletSendsItsKeys() {
        for action in ["cmd_tab", "cmd_grave", "screenshot_area", "screenshot_full", "copy", "return", "escape", "at", "text:aGVsbG8"] {
            let config = ConfigFixture.value(#""wheel":{"up":{"symbol":"star","name":"x","action":"\#(action)"}}"#), f = OptionsCoordinatorFixture()
            f.coordinator.useConfiguration { config }
            f.receive(.init(l2: 1, r2: 1), at: 1); f.receive(.init(l2: 1, r2: 1, leftY: 1), at: 1.1); f.receive(.init(l2: 1, r2: 1, leftY: 1), at: 1.3)
            f.receive(.init(leftY: 1), at: 1.4); f.receive(.init(), at: 1.6)
            XCTAssertFalse(f.events.isEmpty, action)
            XCTAssertEqual(f.events.last?.flags, [], action)
        }
    }

    func testVoiceEndsTheWheel() {
        let f = fixture()
        openWheel(f, at: 1)
        XCTAssertEqual(f.coordinator.owner, .wheel)
        XCTAssertTrue(f.coordinator.prepareVoice(at: 2))
        XCTAssertEqual(f.coordinator.owners, [.voice]); XCTAssertEqual(wheel.last, .closed)
    }

    func testTheInterfaceModeEndsTheWheel() {
        let f = fixture()
        openWheel(f, at: 1)
        surface = .window
        f.coordinator.padChanged(at: 2)
        XCTAssertEqual(f.coordinator.owners, [.interface]); XCTAssertEqual(wheel.last, .closed)
    }

    func testVoicePausesTheInterfaceModeWithoutEndingIt() {
        let f = fixture()
        surface = .window
        f.receive(.init(), at: 1)
        XCTAssertEqual(f.coordinator.owner, .interface)
        XCTAssertTrue(f.coordinator.prepareVoice(at: 2))
        XCTAssertEqual(f.coordinator.owners, [.voice]); XCTAssertEqual(f.coordinator.pad, .window, "no Profile flicker")
        f.coordinator.voiceReleased()
        XCTAssertEqual(f.coordinator.owners, [.interface])
    }

    func testRecordingEndsTheWebLayerAndWaitsForVoice() {
        let f = fixture()
        openWeb(f, at: 1)
        XCTAssertTrue(f.coordinator.startRecording(at: 2))
        XCTAssertEqual(f.coordinator.owners, [.recording]); XCTAssertEqual(web.last, [.close])
        f.coordinator.cancelRecording(at: 3)
        XCTAssertTrue(f.coordinator.prepareVoice(at: 4))
        XCTAssertFalse(f.coordinator.startRecording(at: 5), "recording does not start under voice")
        XCTAssertEqual(f.coordinator.owners, [.voice])
    }

    /// Random samples, surfaces, voice and recordings: after every step at most one mode holds, and every mode was reached.
    func testNeverTwoOwnersUnderRandomInput() {
        var seed: UInt64 = 0x5eed
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        let f = fixture()
        var t = 1.0, seen: Set<String> = []
        let buttons: [DesktopInput.Button] = [.l1, .cross, .circle, .down]
        for step in 0..<4000 {
            t += 0.04
            switch next(20) {
            case 0: surface = surface == nil ? .window : nil; f.coordinator.padChanged(at: t)
            case 1: _ = f.coordinator.prepareVoice(at: t)
            case 2: f.coordinator.voiceReleased()
            case 3: _ = f.coordinator.startRecording(at: t)
            case 4: f.coordinator.cancelRecording(at: t)
            case 5...7: openWeb(f, at: t); t += 0.2
            case 8: f.coordinator.toggleKeyboard(at: t)   // X2: the floating keyboard
            default:
                var sample = DesktopInput.Snapshot()
                if next(3) == 0 { sample.buttons = [buttons[next(buttons.count)]] }
                if next(3) == 0 { sample.l2 = 1; sample.r2 = 1 }
                if next(4) == 0 { sample.rightX = 0.9 }
                f.receive(sample, at: t)
            }
            let owners = f.coordinator.owners
            XCTAssertLessThanOrEqual(owners.count, 1, "step \(step): \(owners)")
            seen.insert("\(f.coordinator.owner)")
        }
        XCTAssertEqual(seen, Set(Owner.allCases.map { "\($0)" }), "the run reached every mode")
    }
}
