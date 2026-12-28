import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

final class AgentStillnessGuardTests: XCTestCase {
    private var nowTime: Double = 100.0
    private var cues: [AgentPickCue] = []
    private var agentActive = false
    private var blockedCalls = 0

    private func makeGuard() -> AgentStillnessGuard {
        nowTime = 100.0
        cues = []
        agentActive = false
        blockedCalls = 0
        let env = AgentStillnessGuard.Environment(
            observe: { _ in {} },
            now: { [unowned self] in self.nowTime },
            every: { _, _ in {} },
            emit: { [unowned self] cue in self.cues.append(cue) },
            log: { _ in },
            isAgentActive: { [unowned self] in self.agentActive }
        )
        let guardService = AgentStillnessGuard(environment: env, tuning: .shipped)
        guardService.onBlocked = { [unowned self] in self.blockedCalls += 1 }
        return guardService
    }

    private func feedStill(_ guardService: AgentStillnessGuard, from start: Double, duration: Double, hz: Double = 50.0, sensorBase: inout UInt32) {
        let count = Int((duration * hz).rounded())
        for i in 0...count {
            let t = start + Double(i) / hz
            nowTime = t
            sensorBase &+= UInt32(3_000_000.0 / hz)
            let sample = PhysicalConfirm.Sample(
                sensor: sensorBase,
                host: t,
                left: .zero,
                right: .zero,
                l2: 0,
                r2: 0,
                gyro: SIMD3<Double>(0.02, -0.01, 0.01),
                accel: SIMD3<Double>(0.0, 0.0, 1.0)
            )
            guardService.receiveSample(sample)
        }
    }

    private func feedHeld(_ guardService: AgentStillnessGuard, from start: Double, duration: Double, hz: Double = 50.0, sensorBase: inout UInt32) {
        let count = Int((duration * hz).rounded())
        for i in 0...count {
            let t = start + Double(i) / hz
            nowTime = t
            sensorBase &+= UInt32(3_000_000.0 / hz)
            let wave = sin(Double(i) * 0.45)
            let sample = PhysicalConfirm.Sample(
                sensor: sensorBase,
                host: t,
                left: .zero,
                right: .zero,
                l2: 0,
                r2: 0,
                gyro: SIMD3<Double>(1.8 * wave, -1.2 * cos(Double(i) * 0.3), 0.9 * wave),
                accel: SIMD3<Double>(0.012 * wave, 0.008 * cos(Double(i) * 0.35), 1.0 + 0.01 * wave)
            )
            guardService.receiveSample(sample)
        }
    }

    func testHeldControllerStaysAllowedAndQuiet() {
        let g = makeGuard()
        agentActive = true
        var sensor: UInt32 = 1000
        feedHeld(g, from: 100.0, duration: 5.0, sensorBase: &sensor)

        XCTAssertEqual(g.state, .held)
        XCTAssertFalse(g.isBlocked)
        XCTAssertTrue(g.checkAllowed(at: nowTime))
        XCTAssertTrue(cues.isEmpty)
        XCTAssertNil(g.lightFrame(at: nowTime, settings: Configuration.Light()))
    }

    func testCountdownEmitsVoiceCoilAndLightThenBlocksAndResumesOnPickup() {
        let g = makeGuard()
        g.noteAgentActivity(at: 100.0)
        var sensor: UInt32 = 1000

        // Prime window as held first
        feedHeld(g, from: 100.0, duration: 0.5, sensorBase: &sensor)
        XCTAssertEqual(g.state, .held)

        // Set controller still on desk for 2.5 s -> past 1.0 s grace into countdown
        feedStill(g, from: 100.52, duration: 3.0, sensorBase: &sensor)
        if case .countdown(let remaining, _) = g.state {
            XCTAssertGreaterThan(remaining, 0)
            XCTAssertLessThanOrEqual(remaining, 3.0)
        } else {
            XCTFail("expected countdown state, got \(g.state)")
        }
        XCTAssertTrue(cues.contains(.stillnessWarn), "countdown must emit voice-coil warning cues")
        let warnLight = g.lightFrame(at: nowTime, settings: Configuration.Light())
        XCTAssertNotNil(warnLight, "countdown must drive warning light")
        XCTAssertEqual(warnLight?.effect, .blink)
        XCTAssertTrue(g.checkAllowed(at: nowTime), "still allowed during countdown before lock")

        // Keep still past total 4.0 s -> blocked
        feedStill(g, from: nowTime + 0.02, duration: 2.5, sensorBase: &sensor)
        XCTAssertTrue(g.isBlocked)
        XCTAssertEqual(blockedCalls, 1)
        XCTAssertTrue(cues.contains(.stillnessBlocked))
        XCTAssertFalse(g.checkAllowed(at: nowTime), "computer use must be blocked when controller stays still")
        let blockLight = g.lightFrame(at: nowTime, settings: Configuration.Light())
        XCTAssertNotNil(blockLight)
        XCTAssertEqual(blockLight?.effect, .breathe)

        // Pick controller back up -> resumes immediately with resume cue and clears alert light
        feedHeld(g, from: nowTime + 0.02, duration: 0.6, sensorBase: &sensor)
        XCTAssertEqual(g.state, .held)
        XCTAssertFalse(g.isBlocked)
        XCTAssertTrue(g.checkAllowed(at: nowTime))
        XCTAssertTrue(cues.contains(.stillnessResumed))
        XCTAssertNil(g.lightFrame(at: nowTime, settings: Configuration.Light()))
    }

    func testIdleDeskRestStaysQuietUntilAgentAttemptsComputerUse() {
        let g = makeGuard()
        var sensor: UInt32 = 1000

        // No Agent activity: controller rests on desk for 6 seconds -> blocks silently, no light or cues!
        feedStill(g, from: 100.0, duration: 6.0, sensorBase: &sensor)
        XCTAssertTrue(g.isBlocked)
        XCTAssertTrue(cues.isEmpty, "idle rest without Agent activity must not buzz")
        XCTAssertNil(g.lightFrame(at: nowTime, settings: Configuration.Light()), "idle rest must not flash light")

        // Agent suddenly tries computer use -> refused AND triggers blocked cue + visual nudge!
        XCTAssertFalse(g.checkAllowed(at: nowTime))
        XCTAssertEqual(cues, [.stillnessBlocked])
        XCTAssertNotNil(g.lightFrame(at: nowTime, settings: Configuration.Light()))
    }

    func testAgentPickServiceRefusesAndAbortsWhenStillnessBlocks() {
        let g = makeGuard()
        var sensor: UInt32 = 1000
        let service = AgentPickService()
        service.stillnessGuard = g
        service.onMain = { $0() }
        service.frontmost = { (pid: 42, bundle: "com.example.App", name: "Example") }
        service.isBrowser = { _ in false }
        g.onBlocked = { [weak service] in service?.handleControllerStillnessBlocked() }

        // Block controller via stillness
        feedStill(g, from: 100.0, duration: 6.0, sensorBase: &sensor)
        XCTAssertTrue(g.isBlocked)

        var actOutcome: CLIPickOutcome?
        service.pickAct(CLIPickActRequest(ids: ["1:0"], action: "press", text: nil, useFocusedInput: false, why: nil, agent: nil)) {
            actOutcome = $0
        }
        if case let .refused(code, _, _, _) = actOutcome {
            XCTAssertEqual(code, "CONTROLLER_STILL")
        } else {
            XCTFail("expected CONTROLLER_STILL refusal for pickAct, got \(String(describing: actOutcome))")
        }

        var scrollOutcome: CLIPickOutcome?
        service.pickScroll(CLIPickScrollRequest(direction: "down", pages: 1, why: nil, agent: nil)) {
            scrollOutcome = $0
        }
        if case let .refused(code, _, _, _) = scrollOutcome {
            XCTAssertEqual(code, "CONTROLLER_STILL")
        } else {
            XCTFail("expected CONTROLLER_STILL refusal for pickScroll, got \(String(describing: scrollOutcome))")
        }

        var runOutcome: CLIPickOutcome?
        service.pickRun(CLIPickRunRequest(steps: [CLIPickRunStep(index: 1, raw: "scroll down 1", kind: .scroll(direction: "down", pages: 1), why: nil)], why: nil, agent: nil)) {
            runOutcome = $0
        }
        if case let .refused(code, _, _, _) = runOutcome {
            XCTAssertEqual(code, "CONTROLLER_STILL")
        } else {
            XCTFail("expected CONTROLLER_STILL refusal for pickRun, got \(String(describing: runOutcome))")
        }
    }

    func testFeedbackShowsStillnessWarningLightOnlyWhenEnabled() {
        let g = makeGuard()
        g.noteAgentActivity(at: 100.0)
        var sensor: UInt32 = 1000
        feedStill(g, from: 100.0, duration: 2.5, sensorBase: &sensor)

        let saved = LightFeedback.environment
        defer { LightFeedback.environment = saved }
        LightFeedback.environment.stillnessLight = { now, settings in g.lightFrame(at: now, settings: settings) }

        var fb = LightFeedback()
        var enabledState = DesktopInput.State()
        enabledState.enabled = true
        fb.update(enabledState, at: nowTime)
        let warnRGB = fb.rgb(at: nowTime)
        XCTAssertGreaterThan(warnRGB.r, warnRGB.b, "enabled desktop shows warm warning light instead of normal blue")

        var disabledState = DesktopInput.State()
        disabledState.enabled = false
        fb.update(disabledState, at: nowTime)
        let offRGB = fb.rgb(at: nowTime)
        // Desktop off state has solid orange (r=1, g=0.45, b=0) unaffected by stillness warning
        XCTAssertEqual(offRGB.g / max(0.001, offRGB.r), 0.45, accuracy: 0.05)
    }

    func testDisabledStillnessGuardBypassesBlockingAndWarningLight() {
        let g = AgentStillnessGuard(environment: .init(
            observe: { _ in {} },
            now: { self.nowTime },
            every: { _, _ in {} },
            emit: { _ in },
            log: { _ in },
            isAgentActive: { true },
            isEnabled: { false }
        ))
        var sensor: UInt32 = 1000
        feedStill(g, from: 100.0, duration: 8.0, sensorBase: &sensor)
        XCTAssertFalse(g.isBlocked)
        XCTAssertTrue(g.checkAllowed())
        XCTAssertNil(g.lightFrame(at: nowTime, settings: .init()))
    }
}
