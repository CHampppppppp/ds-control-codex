import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// TSK-Z core behaviour: default mapping, idle sleep, lock screen, own-menu mode, crash marker, diagnostics.
final class BlockATests: XCTestCase {
    typealias Sample = DesktopInput.Snapshot

    private func config(_ parameters: String) -> Configuration {
        ConfigFixture.value("\"parameters\":{\(parameters)}")
    }

    private func coordinator(_ configuration: Configuration) -> (InputCoordinator, () -> [SentEvent]) {
        var events: [SentEvent] = []
        let keyboard = Desk.keyboard(create: { code, down in true },
                                      post: { events.append($0) })
        let c = Desk.coordinator(configuration: configuration, keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
                                         sessionAvailable: { true })
        c.begin(.init(), at: 0)
        return (c, { events })
    }

    private func keyDowns(_ events: [SentEvent]) -> [Int64] {
        events.filter { $0.type == .keyDown }.map(KeyboardEventObservation.code)
    }

    private func toggleLock(_ c: InputCoordinator, at t: Double) {
        c.receive(.init(), cause: .r3(true), at: t)
        c.receive(.init(r2: 1), cause: .tick, at: t + 0.01)
        c.receive(.init(), cause: .r3(false), at: t + 0.02)
        c.receive(.init(), cause: .tick, at: t + 0.03)
    }

    // R10: with no user file the mapping is exactly the maintainer's current set.
    func testBuiltInKeepsMaintainerMapping() {
        let c = Configuration.builtIn
        XCTAssertEqual(c.base, ["cross": .mouse_left, "circle": .mouse_right, "square": .shift_return, "triangle": .backspace,
                                "create": .shift_tab, "options": .tab, "optionsHold": .escape, "l1": .cmd_grave, "r1": .cmd_tab,
                                "l3": .mouse_middle, "up": .arrow_up, "down": .arrow_down, "left": .arrow_left, "right": .arrow_right,
                                "l2": .none, "r2": .none, "r3": .none, "home": .none, "touchpad": .space, "touchpadHold": .dictation,
                                "leftStick": .none, "rightStick": .none])
        XCTAssertEqual(c.macro, ["cross": .paste, "circle": .cut, "square": .copy, "triangle": .handoff, "create": .selectAll,
                                 "options": .save, "l3": .none, "up": .interrupt, "down": .none, "left": .undo, "right": .redo,
                                 "r1": .slash, "r2": .at, "r3": .reset, "rightStickUp": .zoomIn, "rightStickDown": .zoomOut])
    }

    // R6/R7: new parameters default to 15 minutes and lock screen on; only listed durations are valid.
    func testIdleAndLockScreenParameters() {
        XCTAssertEqual(Configuration.builtIn.parameters.idleSleepMinutes, 15)
        XCTAssertTrue(Configuration.builtIn.parameters.lockScreenOnLock)
        let edited = config("\"idleSleepMinutes\":0,\"lockScreenOnLock\":false")
        XCTAssertEqual(edited.parameters.idleSleepMinutes, 0)
        XCTAssertFalse(edited.parameters.lockScreenOnLock)
        let bad = ConfigFixture.resolve("{\"schemaVersion\":1,\"parameters\":{\"idleSleepMinutes\":7}}")
        XCTAssertFalse(bad.diagnostics.isEmpty)
        XCTAssertEqual(bad.configuration, .builtIn)
        let catalog = (Configuration.catalog["parameters"] as? [[String: Any]]) ?? []
        let idle = catalog.first { $0["path"] as? String == "idleSleepMinutes" }
        XCTAssertEqual(idle?["options"] as? [Int], [0, 5, 10, 15, 30, 60])
    }

    // R7: only buttons, sticks or triggers past 50% count as use.
    func testIdleLocksAfterTimeoutUnlessStronglyUsed() {
        let five = config("\"idleSleepMinutes\":5")
        var weak = DesktopInput.Engine(configuration: five)
        _ = weak.handle(.init(), cause: .install, at: 0)
        _ = weak.handle(.init(r2: 0.4, leftX: 0.4), cause: .input, at: 100)
        _ = weak.handle(.init(), cause: .tick, at: 299)
        XCTAssertTrue(weak.state.enabled)
        let out = weak.handle(.init(), cause: .tick, at: 300)
        XCTAssertFalse(weak.state.enabled)
        XCTAssertTrue(out.contains(.state(weak.state)))

        for strong: Sample in [.init(rightY: -0.6), .init(l2: 0.6), .init(buttons: [.square])] {
            var e = DesktopInput.Engine(configuration: five)
            _ = e.handle(.init(), cause: .install, at: 0)
            _ = e.handle(strong, cause: .input, at: 200)
            _ = e.handle(.init(), cause: .input, at: 200.1)
            _ = e.handle(.init(), cause: .tick, at: 300)
            XCTAssertTrue(e.state.enabled, "\(strong)")
            _ = e.handle(.init(), cause: .tick, at: 500.1)
            XCTAssertFalse(e.state.enabled, "\(strong)")
        }

        var never = DesktopInput.Engine(configuration: config("\"idleSleepMinutes\":0"))
        _ = never.handle(.init(), cause: .install, at: 0)
        _ = never.handle(.init(), cause: .tick, at: 1_000_000)
        XCTAssertTrue(never.state.enabled)
    }

    // R6/R8: locking (manual or idle) sends Control-Command-Q once when enabled; only R3+R2 unlocks.
    func testLockSendsLockScreenAndOnlyUnlockGestureWakes() {
        for on in [true, false] {
            let (c, events) = coordinator(config("\"lockScreenOnLock\":\(on),\"idleSleepMinutes\":5"))
            toggleLock(c, at: 1)
            XCTAssertFalse(c.session.state.enabled)
            let lockKeys = events().filter { $0.type == .keyDown && KeyboardEventObservation.code($0) == 12
                && $0.flags.contains(.primary) && $0.flags.contains(.control) }
            XCTAssertEqual(lockKeys.count, on ? 1 : 0)

            let before = events().count
            c.receive(.init(buttons: [.cross, .up]), cause: .input, at: 2)
            c.receive(.init(leftX: 1, rightY: 1), cause: .tick, at: 2.1)
            c.receive(.init(), cause: .input, at: 2.2)
            XCTAssertEqual(events().count, before)
            XCTAssertFalse(c.session.state.enabled)

            toggleLock(c, at: 3)
            XCTAssertTrue(c.session.state.enabled)
            XCTAssertEqual(events().count, before)
        }
        let (idle, events) = coordinator(config("\"idleSleepMinutes\":5"))
        idle.receive(.init(), cause: .tick, at: 301)
        XCTAssertFalse(idle.session.state.enabled)
        XCTAssertEqual(keyDowns(events()).filter { $0 == 12 }.count, 1)
    }

    // R3: an unfinished previous run is reported once on the next launch, with its fatal signal when recorded.
    func testUncleanExitIsReportedOnceOnNextLaunch() throws {
        let dir = try ConfigFixture.directory()
        XCTAssertNil(try RunMarker.begin(in: dir))
        XCTAssertNotNil(try RunMarker.begin(in: dir))
        RunMarker.finish(in: dir)
        XCTAssertNil(try RunMarker.begin(in: dir))
        try Data("signal 11\n".utf8).write(to: dir.appendingPathComponent(RunMarker.fileName), options: .atomic)
        XCTAssertTrue(try XCTUnwrap(RunMarker.begin(in: dir)).contains("11"))
    }

    // B10: the link step as the copied report words it (the watch itself is tested in DSRuntimeTests/LinkRhythmWatchTests).
    func testDiagnosticsWordsTheLinkRhythm() {
        XCTAssertEqual(Diagnostics.linkRhythm(0.030), "每 30.0 ms 一份（33 Hz）")
        XCTAssertEqual(Diagnostics.linkRhythm(nil), "没测到（未连蓝牙或在收音）")
    }

    // R3: the copied report carries versions, the unclean exit, and only the log tail.
    func testDiagnosticsReportIsBounded() {
        let text = Diagnostics.report(version: "1.2.3 (45)", system: "macOS 26.2 arm64", uncleanExit: "上次异常退出（信号 11）",
                                      log: (1...500).map { "line \($0)" }, crash: (1...300).map { "crash \($0)" })
        for expected in ["1.2.3 (45)", "macOS 26.2 arm64", "信号 11", "line 500", "line 301", "crash 1", "crash 120"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        XCTAssertFalse(text.contains("line 300\n"))
        XCTAssertFalse(text.contains("crash 121"))
    }
}
