import XCTest
import IOKit
import CoreGraphics
@testable import DSTesting
@testable import ds_pad

private extension Array where Element == AgentStatus.Event {
    var played: [AgentStatus.Notice] { compactMap { if case .play(let n) = $0 { return n }; return nil } }
    var cancelled: [UUID] { compactMap { if case .cancel(let id) = $0 { return id }; return nil } }
}

/// Uses the same production coordinator binding as main, real files and complete HID reports.
private final class AgentIntegration {
    let connection = MacConnectionRig()
    let files: AgentFiles
    var feedback = Feedback()
    var lightHistory: [Feedback.RGB] = []
    var outputHistory: [(at: Double, bytes: [UInt8])] = []
    var diagnostics: [String] = []
    var extraBusy = false
    var agent: AgentStatusRuntime!
    init(light: Bool = true, haptics: Bool = true) throws {
        files = try AgentFiles()
        connection.connect()
        connection.hardware.onWrite = { [unowned self] in
            if let report = connection.hardware.reports.last { outputHistory.append((connection.clock.now, report.1)) }
        }
        DualSenseHID.haptics.setHapticsEnabled(haptics)
        var speech: UInt64 = 0
        connection.runtime.onVoiceStarted = { speech = DualSenseHID.haptics.beginSpeech() }
        connection.runtime.onVoiceStopped = { DualSenseHID.haptics.endSpeech(session: speech) }
        agent = AgentStatusRuntime(connection: connection.runtime, voice: connection.voice,
            coordinator: Desktop.coordinator, scheduler: connection.clock.scheduler,
            useLight: light, useHaptics: haptics, lightBusy: { [unowned self] in
                feedback.hasHint(at: connection.clock.now)
            }, selfTesting: { [unowned self] in extraBusy }, render: { [unowned self] kind in
                feedback.update(Desktop.session.state, at: connection.clock.now)
                let rgb = feedback.rgb(at: connection.clock.now, breathe: false, agent: kind)
                lightHistory.append(rgb)
                _ = DualSenseHID.setLightbar(r: UInt8(rgb.r * 255), g: UInt8(rgb.g * 255), b: UInt8(rgb.b * 255))
            }, notice: { [unowned self] in diagnostics.append($0) })
        try agent.start(directory: files.directory)
    }
    var clock: ConnectionClock { connection.clock }
    var reports: [[UInt8]] { connection.hardware.reports.map { $0.1 } }
    func send(_ state: String = "done", seq: UInt64 = 1, source: String = "build") throws {
        try files.write(agentJSON(source, seq, state)); clock.advance(0.101)
    }
    func input(_ sample: DesktopInput.Snapshot, cause: DesktopInput.Cause = .input) {
        // Supply the real GC input boundary too, so the runtime's 120Hz physical sampler sees held inputs.
        let pad = connection.controller
        pad.leftShoulder.setValue(sample.buttons.contains(.l1) ? 1 : 0)
        pad.rightShoulder.setValue(sample.buttons.contains(.r1) ? 1 : 0)
        pad.leftThumbstickButton?.setValue(sample.buttons.contains(.l3) ? 1 : 0)
        pad.leftTrigger.setValue(sample.l2); pad.rightTrigger.setValue(sample.r2)
        connection.input(sample, cause: cause)
    }
    func toggleTotalLock(expectEnabled: Bool) {
        let high = DesktopInput.Snapshot(r2: 1)
        input(high, cause: .r3(true))
        input(high, cause: .tick)
        XCTAssertEqual(Desktop.session.state.enabled, expectEnabled)
        input(.init(), cause: .r3(false))
    }
    func stop() { agent.stop(); connection.close() }
}

final class AgentStatusTests: XCTestCase {
    func testStrictProtocolAndInvalidHighSequenceNeverPollutesWatermark() {
        let malformed = [
            "{}\n", "[]\n", "null\n", "{", agentJSON().trimmingCharacters(in: .newlines),
            agentJSON() + "{}\n", agentJSON().replacingOccurrences(of: "done", with: "unknown"),
            "{\"source\":\"a\",\"seq\":9,\"state\":\"done\",\"extra\":1}\n",
            "{\"source\":1,\"seq\":9,\"state\":\"done\"}\n",
            "{\"source\":\"a\",\"seq\":9,\"state\":false}\n",
            "{\"source\":\"a\",\"source\":\"b\",\"seq\":9,\"state\":\"done\"}\n",
            "{\"source\":\"a\",\"sour\\u0063e\":\"b\",\"seq\":9,\"state\":\"done\"}\n"
        ] + ["0", "-1", "1.0", "1e1", "true", "null", "\"9\"", "9007199254740992"].map {
            "{\"source\":\"a\",\"seq\":\($0),\"state\":\"done\"}\n"
        } + ["", "-start", "a/b", "a b", "非ASCII", String(repeating: "a", count: 65), "a\\n"].map {
            "{\"source\":\"\($0)\",\"seq\":9,\"state\":\"done\"}\n"
        }
        for text in malformed {
            var engine = AgentStatus.Engine()
            XCTAssertNil(AgentStatus.decode(Data(text.utf8)), text)
            XCTAssertTrue(engine.receive(Data(text.utf8), context: .init(), at: 0).isEmpty, text)
            XCTAssertEqual(engine.receive(Data(agentJSON("a", 1).utf8), context: .init(), at: 0).played.map(\.kind), [.done], text)
        }
        for text in [agentJSON(String(repeating: "a", count: 64), 9007199254740991),
                     " { \"state\" : \"approval\", \"seq\" : 1, \"source\" : \"a.b_C-1\" }\r\n",
                     "{\"source\":\"a\",\"seq\":1,\"state\":\"d\\u006fne\"}\n"] {
            XCTAssertNotNil(AgentStatus.decode(Data(text.utf8)), text)
        }
        var engine = AgentStatus.Engine()
        let oversized = agentJSON("a", 999).dropLast() + String(repeating: " ", count: 1024) + "\n"
        XCTAssertTrue(engine.receive(Data(oversized.utf8), context: .init(), at: 0).isEmpty)
        XCTAssertEqual(engine.receive(Data(agentJSON("a", 1).utf8), context: .init(), at: 0).played.count, 1)
    }

    func testSourceOrderingCapacityAndSilentWatermarksArePermanentWithinProcess() {
        var e = AgentStatus.Engine()
        let silent = AgentStatus.Context(connected: false)
        for i in 0..<128 {
            XCTAssertTrue(e.receive(Data(agentJSON("s\(i)", 5).utf8), context: silent, at: 0).played.isEmpty)
        }
        XCTAssertTrue(e.receive(Data(agentJSON("overflow").utf8), context: .init(), at: 1).played.isEmpty)
        for _ in 0..<3 {
            _ = e.update(.init(enabled: false), at: 1)
            _ = e.update(silent, at: 1)
            _ = e.clear()
            XCTAssertTrue(e.receive(Data(agentJSON("s0", 5).utf8), context: .init(), at: 1).played.isEmpty)
            XCTAssertTrue(e.receive(Data(agentJSON("s127", 4).utf8), context: .init(), at: 1).played.isEmpty)
            XCTAssertTrue(e.receive(Data(agentJSON("overflow").utf8), context: .init(), at: 1).played.isEmpty)
        }
        XCTAssertEqual(e.receive(Data(agentJSON("s0", 6, "error").utf8), context: .init(), at: 1).played.map(\.kind), [.error])
        XCTAssertEqual(e.receive(Data(agentJSON("s127", 6).utf8), context: .init(), at: 1).played.map(\.kind), [.done])
        var fresh = AgentStatus.Engine()
        for i in 0..<140 { _ = fresh.receive(Data(agentJSON("s\(i)", 0).utf8), context: silent, at: 0) }
        for i in 0..<128 { _ = fresh.receive(Data(agentJSON("s\(i)").utf8), context: silent, at: 0) }
        XCTAssertEqual(fresh.receive(Data(agentJSON("s127", 2).utf8), context: .init(), at: 0).played.count, 1)
    }

    func testLatestSuccessfulReceiveAndStrictExpiryNotSequenceOrRepeatedPolling() {
        for (end, expected): (Double, [AgentStatus.Kind]) in [(9.999, [.error]), (10, []), (11, [])] {
            var e = AgentStatus.Engine()
            let busy = AgentStatus.Context(busy: true)
            _ = e.receive(Data(agentJSON("A", 500).utf8), context: busy, at: 0)
            _ = e.receive(Data(agentJSON("B", 1, "error").utf8), context: busy, at: 0)
            _ = e.receive(Data(agentJSON("B", 1, "approval").utf8), context: busy, at: 5)
            _ = e.receive(Data("{bad}\n".utf8), context: busy, at: 5)
            _ = e.update(busy, at: 9)
            XCTAssertEqual(e.update(.init(), at: end).played.map(\.kind), expected)
        }
        var e = AgentStatus.Engine()
        let a = e.receive(Data(agentJSON().utf8), context: .init(), at: 0).played.first!
        XCTAssertEqual(e.update(.init(busy: true), at: 0).cancelled, [a.id])
        XCTAssertTrue(e.update(.init(), at: 1).played.isEmpty, "interrupted is never requeued")
        _ = e.receive(Data(agentJSON("build", 2).utf8), context: .init(busy: true), at: 1)
        let b = e.update(.init(), at: 10.999).played.first!
        XCTAssertTrue(e.finish(a.id).isEmpty)
        XCTAssertEqual(e.update(.init(enabled: false), at: 11).cancelled, [b.id])
        XCTAssertTrue(e.update(.init(), at: 12).played.isEmpty)
        XCTAssertTrue(e.receive(Data(agentJSON("build", 2).utf8), context: .init(), at: 12).played.isEmpty)
    }

    func testClockFaultsAndSuppressedOutputDoNotResurrectAnything() {
        for invalid in [Double.nan, Double.infinity, -1] {
            var e = AgentStatus.Engine()
            let first = e.receive(Data(agentJSON().utf8), context: .init(), at: 1).played.first!
            XCTAssertEqual(e.receive(Data(agentJSON("build", 2).utf8), context: .init(), at: invalid).cancelled, [first.id])
            XCTAssertEqual(e.receive(Data(agentJSON("build", 2).utf8), context: .init(), at: 2).played.count, 1)
        }
        var e = AgentStatus.Engine()
        _ = e.receive(Data(agentJSON().utf8), context: .init(outputs: false), at: 0)
        XCTAssertTrue(e.update(.init(), at: 1).played.isEmpty)
        XCTAssertTrue(e.receive(Data(agentJSON().utf8), context: .init(), at: 1).played.isEmpty)
        XCTAssertEqual(e.receive(Data(agentJSON("new").utf8), context: .init(), at: 1).played.count, 1)
    }

    func testRealFilesDriveAllThreeCompleteMotorAndLightTimelinesWithoutKeyboard() throws {
        let r = try AgentIntegration(); defer { r.stop() }
        for (seq, state, color): (UInt64, String, Feedback.RGB) in [
            (1, "done", .init(0,1,0)), (2, "approval", .init(1,1,0)), (3, "error", .init(1,0,0))
        ] {
            let pulses = try HapticPresets.builtIn.preset(named: "agent-" + state).pulses
            let duration = pulses.map { $0.atMS + $0.durationMS }.max()! / 1000
            // Motor value in force at each pulse start/end; gaps between pulses are silent.
            let marks = Array(Set(pulses.flatMap { [$0.atMS, $0.atMS + $0.durationMS] })).sorted().filter { $0 < duration * 1000 }
            func motors(at ms: Double) -> [UInt8] {
                guard let p = pulses.first(where: { $0.atMS <= ms && ms < $0.atMS + $0.durationMS }) else { return [0,0] }
                return [UInt8(p.strong), UInt8(p.weak)]
            }
            let hidColor: [UInt8] = state == "done" ? [0,255,0] : state == "approval" ? [255,255,0] : [255,0,0]
            let before = r.outputHistory.count
            try r.send(state, seq: seq)
            XCTAssertEqual(r.agent.kind?.rawValue, state)
            XCTAssertEqual(r.lightHistory.last, color)
            XCTAssertEqual(Array(r.reports.last![45...47]), hidColor, state)
            let origin = try XCTUnwrap(r.outputHistory.dropFirst(before).first { Array($0.bytes[45...47]) == hidColor }).at
            for mark in marks {
                let t = origin + mark / 1000
                // send() already ran the clock ~100ms; earlier marks are covered by the full history check below.
                guard t - 0.000001 > r.clock.now else { continue }
                do {
                    r.clock.advance(t - 0.000001 - r.clock.now)
                    XCTAssertEqual([r.reports.last![4], r.reports.last![3]], motors(at: mark - 0.001), "\(state) before \(mark)")
                    XCTAssertEqual(r.agent.kind?.rawValue, state)
                    XCTAssertEqual(Array(r.reports.last![45...47]), hidColor, state)
                }
                r.clock.advance(0.000002)
                XCTAssertEqual([r.reports.last![4], r.reports.last![3]], motors(at: mark + 0.001), "\(state) at \(mark)")
            }
            if r.clock.now < origin + duration - 0.000001 {
                r.clock.advance(origin + duration - 0.000001 - r.clock.now)
                XCTAssertEqual(r.agent.kind?.rawValue, state)
                XCTAssertEqual(r.lightHistory.last, color)
                XCTAssertEqual(Array(r.reports.last![45...47]), hidColor, state)
                r.clock.advance(0.000002)
            }
            XCTAssertNil(r.agent.kind)
            XCTAssertEqual(r.lightHistory.last, .init(0,0.3,1))
            XCTAssertEqual(Array(r.reports.last![45...47]), [0,76,255], state)
            var lightChanges: [(Double, [UInt8])] = []
            for output in r.outputHistory where output.at >= origin {
                let rgb = Array(output.bytes[45...47])
                if lightChanges.isEmpty && rgb != hidColor { continue }
                if lightChanges.last?.1 != rgb { lightChanges.append((output.at, rgb)) }
            }
            XCTAssertEqual(lightChanges.map { $0.1 }, [hidColor, [0,76,255]], state)
            let firstLight = try XCTUnwrap(lightChanges.first, state)
            let lastLight = try XCTUnwrap(lightChanges.last, state)
            XCTAssertEqual(firstLight.0 - origin, 0, accuracy: 0.00000001, state)
            XCTAssertEqual(lastLight.0 - origin, duration, accuracy: 0.00000001, state)
            var expected: [[UInt8]] = [], offsets: [Double] = []
            for ms in [0.0] + marks + [duration * 1000] where expected.last != motors(at: ms) {
                expected.append(motors(at: ms)); offsets.append(ms / 1000)
            }
            var timedChanges: [(Double, [UInt8])] = []
            for output in r.outputHistory where output.at >= origin {
                let motors = [output.bytes[4], output.bytes[3]]
                if timedChanges.last?.1 != motors { timedChanges.append((output.at, motors)) }
                XCTAssertEqual(output.bytes.count, 63)
                XCTAssertEqual(Array(output.bytes[11..<33]), Array(repeating: 0, count: 22))
            }
            XCTAssertEqual(timedChanges.map { $0.1 }, expected, state)
            for (change, offset) in zip(timedChanges, offsets) {
                XCTAssertEqual(change.0 - origin, offset, accuracy: 0.00000001, state)
            }
            XCTAssertNil(r.agent.kind); XCTAssertEqual(r.lightHistory.last, .init(0,0.3,1))
        }
        XCTAssertTrue(r.connection.events.isEmpty); XCTAssertTrue(r.connection.fn.isEmpty)
    }

    func testBusyLatestInputMalformedWatermarkAndCapacityThroughRealFiles() throws {
        let r = try AgentIntegration(); defer { r.stop() }; r.extraBusy = true
        try r.send("done", seq: 50, source: "A")
        try r.send("error", seq: 1, source: "B")
        try r.files.write(agentJSON("B", 999, "unknown")); r.clock.advance(0.101)
        XCTAssertNil(r.agent.kind)
        r.extraBusy = false; r.agent.refresh(); XCTAssertEqual(r.agent.kind, .error)
        r.clock.advance(1)
        try r.send("done", seq: 2, source: "B"); XCTAssertEqual(r.agent.kind, .done)
        r.clock.advance(1)
        r.extraBusy = true
        for i in 0..<126 { try r.send(source: "s\(i)") }
        try r.send("error", source: "overflow")
        r.extraBusy = false; r.agent.refresh(); XCTAssertEqual(r.agent.kind, .done)
        r.clock.advance(1)
        try r.send("approval", seq: 51, source: "A"); XCTAssertEqual(r.agent.kind, .approval)
        r.clock.advance(3.1)
        try r.send("error", seq: 50, source: "A"); XCTAssertNil(r.agent.kind)
    }

    func testInteractionsImmediatelyPreemptAndNewPendingWaitsForRealRelease() throws {
        for scenario in ["l1", "macro", "r1", "voice", "toggle", "layer-hint"] {
            let r = try AgentIntegration(); defer { r.stop() }
            try r.send("approval"); XCTAssertEqual(r.agent.kind, .approval)
            switch scenario {
            case "l1": r.input(.init(buttons: [.l1]))
            case "macro": r.input(.init(buttons: [.l1])); r.clock.advance(0.3)
            case "r1": r.input(.init(buttons: [.r1]))
            case "voice":
                XCTAssertTrue(r.connection.runtime.startVoice())
            case "toggle": _ = try DualSenseHID.haptics.play(named: "toggle-on", priority: .toggle)
            case "layer-hint":
                r.feedback.update(Desktop.session.state, transition: .macro, at: r.clock.now); r.agent.refresh()
            default: break
            }
            XCTAssertNil(r.agent.kind, scenario)
            r.clock.advance(0.02)
            XCTAssertNil(r.agent.kind, scenario)
            let speech = r.connection.runtime.accepting && r.connection.voice.held
            try r.send("error", seq: 2); XCTAssertNil(r.agent.kind, scenario)
            if speech { r.connection.runtime.stopVoice() }
            r.input(.init()); r.clock.advance(4)
            XCTAssertNil(r.agent.kind, "finished pending must not become a persistent status: \(scenario)")
            try r.send("done", seq: 3); XCTAssertEqual(r.agent.kind, .done, scenario)
        }
    }

    func testGlobalOffDisconnectAndChannelFaultNeverReplayAndKeepWatermarks() throws {
        for fault in ["lock", "disconnect", "permission"] {
            let r = try AgentIntegration(); defer { r.stop() }
            try r.send("approval"); XCTAssertEqual(r.agent.kind, .approval)
            let old = r.clock.jobs.map(\.action)
            switch fault {
            case "lock": r.toggleTotalLock(expectEnabled: false)
            case "disconnect": r.connection.hardware.remove?(1)
            default: _ = chmod(r.files.file, 0o644); r.clock.advance(0.101)
            }
            XCTAssertNil(r.agent.kind, fault)
            if fault != "permission" { try r.send("error", seq: 2) }
            switch fault {
            case "lock":
                r.toggleTotalLock(expectEnabled: true)
            case "disconnect": r.connection.connect(1)
            default: _ = chmod(r.files.file, 0o600)
            }
            r.clock.advance(1); XCTAssertNil(r.agent.kind, fault)
            let boundary = r.reports.count; old.forEach { $0() }
            XCTAssertNil(r.agent.kind, fault)
            XCTAssertFalse(r.reports.dropFirst(boundary).contains { $0[4] == 82 && $0[3] == 173 }, fault)
            try r.send("done", seq: 3); XCTAssertEqual(r.agent.kind, .done, fault)
            r.clock.advance(3)
            try r.send("error", seq: 1); XCTAssertNil(r.agent.kind, fault)
        }
    }

    func testConfirmationAndSpeechTailBlockAgentButRemainOperational() throws {
        let r = try AgentIntegration(); defer { r.stop() }
        r.input(.init(buttons: [.l1])); r.clock.advance(0.26)
        XCTAssertEqual(Desktop.session.state.layer, .macro)
        r.input(.init(buttons: [.l1,.down]))
        XCTAssertEqual(r.reports.last?[11], 0x25)
        try r.send("approval"); XCTAssertNil(r.agent.kind)
        XCTAssertEqual(r.reports.last?[11], 0x25)
        r.input(.init()); r.clock.advance(0.7)
        XCTAssertEqual(r.agent.kind, .approval)
        XCTAssertTrue(r.connection.runtime.startVoice()); XCTAssertNil(r.agent.kind)
        r.clock.advance(0.03); XCTAssertEqual(r.connection.fn, [true,false,true])
        r.connection.runtime.stopVoice()
        try r.send("error", seq: 2); XCTAssertNil(r.agent.kind, "speech release and estimated feedback own the channel")
        r.clock.advance(0.3); XCTAssertNil(r.agent.kind)
        r.clock.advance(1.1); XCTAssertEqual(r.agent.kind, .error)
        r.clock.advance(1); XCTAssertNil(r.agent.kind)
        XCTAssertEqual(r.connection.fn, [true,false,true,false])
    }

    func testInFlightSegmentFailureAndStopDiscardPendingAndLateWork() throws {
        for stop in [false, true] {
            let r = try AgentIntegration(); defer { r.stop() }
            try r.send("approval"); XCTAssertEqual(r.agent.kind, .approval)
            let callbacks = r.clock.jobs.map(\.action)
            if stop { r.agent.stop() }
            else { r.connection.hardware.failure = kIOReturnError; r.clock.advance(0.5) }
            XCTAssertNil(r.agent.kind)
            let boundary = r.reports.count
            try r.files.write(agentJSON("build", 2, "error"))
            callbacks.forEach { $0() }; r.clock.advance(0.7)
            XCTAssertNil(r.agent.kind)
            XCTAssertFalse(r.reports.dropFirst(boundary).contains { $0[4] == 25 || $0[4] == 200 })
            if !stop {
                r.connection.hardware.failure = kIOReturnSuccess
                r.connection.hardware.remove?(1); r.connection.connect(2)
                try r.send(seq: 3); XCTAssertEqual(r.agent.kind, .done)
            }
        }
    }

    func testSynchronousOutputFailureOrReconnectionCannotResumeOldStack() throws {
        for fault in ["write-failure", "reconnect", "lock", "speech"] {
            let r = try AgentIntegration(); defer { r.stop() }
            var triggered = false
            r.connection.hardware.onWrite = {
                guard !triggered else { return }; triggered = true
                switch fault {
                case "write-failure": r.connection.hardware.failure = kIOReturnError
                case "reconnect":
                    r.connection.hardware.remove?(1)
                    r.connection.connect(1)
                case "lock": r.toggleTotalLock(expectEnabled: false)
                default: _ = r.connection.runtime.startVoice()
                }
            }
            try r.send("approval"); XCTAssertTrue(triggered, fault); XCTAssertNil(r.agent.kind, fault)
            r.connection.hardware.onWrite = {}; r.connection.hardware.failure = kIOReturnSuccess
            if fault == "write-failure" {
                XCTAssertFalse(r.connection.runtime.accepting)
                r.connection.hardware.remove?(1); r.connection.connect(2)
            }
            if fault == "lock" {
                r.toggleTotalLock(expectEnabled: true)
            }
            if fault == "speech" { r.connection.runtime.stopVoice() }
            r.clock.advance(4)
            try r.send("done", seq: 2); XCTAssertEqual(r.agent.kind, .done, fault)
        }
    }

    func testCancellationAndAgentLightWriteFailuresQuarantineAndNeverResumeOldWork() throws {
        for point in ["cancel", "light-start", "light-restore"] {
            let r = try AgentIntegration(); defer { r.stop() }
            if point != "light-start" { try r.send("approval"); XCTAssertEqual(r.agent.kind, .approval) }
            var hit: [UInt8]?, late: [() -> Void] = []
            r.connection.hardware.onWrite = {
                guard hit == nil, let report = r.reports.last else { return }
                let rgb = Array(report[45...47]), motors = [report[4],report[3]]
                let matches = point == "light-start" ? rgb == [255,255,0] && motors == [0,0]
                    : point == "cancel" ? rgb == [255,255,0] && motors == [0,0]
                    : rgb == [0,76,255] && motors == [0,0]
                guard matches else { return }
                hit = report; late = r.clock.jobs.map(\.action)
                r.connection.hardware.failure = kIOReturnError
            }
            if point == "light-start" { try r.send("approval") }
            else { r.input(.init(buttons: [.l1])) }
            XCTAssertNotNil(hit, point)
            XCTAssertEqual(hit?.count, 63, point)
            XCTAssertFalse(r.connection.runtime.accepting, point)
            XCTAssertTrue(r.connection.hid.quarantined(1), point)
            XCTAssertNil(r.agent.kind, point)
            r.connection.hardware.onWrite = {}; r.connection.hardware.failure = kIOReturnSuccess
            try r.send("error", seq: 2) // Received while disconnected: watermark only.
            let boundary = r.reports.count
            late.forEach { $0() }; r.clock.advance(0.7)
            XCTAssertNil(r.agent.kind, point)
            XCTAssertEqual(r.reports.count, boundary, point)
            r.input(.init())
            let reconnectStart = r.reports.count
            r.connection.hardware.remove?(1); r.connection.connect(2)
            XCTAssertTrue(r.connection.runtime.accepting, point)
            XCTAssertGreaterThan(r.reports.count, reconnectStart, point)
            for report in r.reports.dropFirst(reconnectStart) {
                XCTAssertEqual(report.count, 63, point)
                XCTAssertEqual([report[4],report[3]], [0,0], point)
                XCTAssertEqual(Array(report[11..<33]), Array(repeating: 0, count: 22), point)
                XCTAssertNotEqual(Array(report[45...47]), [255,255,0], point)
            }
            XCTAssertEqual([r.reports.last![4],r.reports.last![3]], [0,0], point)
            XCTAssertEqual(Array(r.reports.last![11..<33]), Array(repeating: 0, count: 22), point)
            XCTAssertNotEqual(Array(r.reports.last![45...47]), [255,255,0], point)
            let resumed = r.reports.count
            late.forEach { $0() }; r.clock.advance(0.05)
            XCTAssertNil(r.agent.kind, point)
            XCTAssertFalse(r.reports.dropFirst(resumed).contains { $0[4] != 0 || $0[3] != 0 }, point)
            try r.send("done", seq: 2); XCTAssertNil(r.agent.kind, point)
            try r.send("done", seq: 3); XCTAssertEqual(r.agent.kind, .done, point)
        }
    }

    func testFilePermissionFaultClearsReceivedPendingWithoutResettingItsWatermark() throws {
        let r = try AgentIntegration(); defer { r.stop() }
        r.extraBusy = true
        try r.send("approval")
        XCTAssertNil(r.agent.kind)
        XCTAssertTrue(r.diagnostics.contains { $0.contains("build #1: approval（接收）") })
        let old = r.clock.jobs.map(\.action)
        XCTAssertEqual(chmod(r.files.file, 0o644), 0)
        r.clock.advance(0.101)
        XCTAssertTrue(r.diagnostics.contains { $0.contains("0600") })
        XCTAssertEqual(chmod(r.files.file, 0o600), 0)
        r.extraBusy = false
        let boundary = r.reports.count
        old.forEach { $0() }; r.clock.advance(0.3)
        XCTAssertNil(r.agent.kind)
        XCTAssertFalse(r.reports.dropFirst(boundary).contains { $0[4] != 0 || $0[3] != 0 })
        try r.send("error", seq: 1); XCTAssertNil(r.agent.kind)
        try r.send("done", seq: 2); XCTAssertEqual(r.agent.kind, .done)
    }

    func testTriggerOnlyNamedRequestsSynchronouslyPreemptAgentAndKeepTheirEffect() throws {
        for side in [TriggerSide.left, .right] {
            let r = try AgentIntegration(); defer { r.stop() }
            try r.send("approval"); XCTAssertEqual(r.agent.kind, .approval)
            let old = r.clock.jobs.map(\.action), before = r.clock.now
            XCTAssertTrue(try DualSenseHID.haptics.play(named: "confirm-wall", side: side, durationMS: 500))
            XCTAssertEqual(r.clock.now, before, "preemption must finish before the request returns")
            XCTAssertNil(r.agent.kind)
            XCTAssertEqual([r.reports.last![4],r.reports.last![3]], [0,0])
            XCTAssertEqual(r.lightHistory.last, .init(0,0.3,1))
            let start = side == .left ? 22 : 11
            let wall: [UInt8] = [0x25,72,0,7,0,0,0,0,0,0,0]
            XCTAssertEqual(Array(r.reports.last![start..<start+11]), wall)
            old.forEach { $0() }
            XCTAssertEqual(Array(r.reports.last![start..<start+11]), wall)
            XCTAssertEqual([r.reports.last![4],r.reports.last![3]], [0,0])
            try r.send("error", seq: 2); XCTAssertNil(r.agent.kind)
            r.clock.advance(0.6)
            XCTAssertEqual(r.agent.kind, .error)
            XCTAssertEqual(Array(r.reports.last![start..<start+11]), Array(repeating: 0, count: 11))
            r.clock.advance(1); XCTAssertNil(r.agent.kind)
            try r.send(seq: 3); XCTAssertEqual(r.agent.kind, .done)
        }
    }

    func testOldCallbacksCannotCancelNewAgentOrExistingHigherPriorityEffect() throws {
        let r = try AgentIntegration(); defer { r.stop() }
        try r.send("approval")
        let old = r.clock.jobs.map(\.action)
        try r.send("error", seq: 2); XCTAssertEqual(r.agent.kind, .error)
        old.forEach { $0() }; XCTAssertEqual(r.agent.kind, .error)
        XCTAssertTrue(try DualSenseHID.haptics.play(named: "toggle-on", priority: .toggle))
        XCTAssertNil(r.agent.kind)
        let boundary = r.reports.count; old.forEach { $0() }
        XCTAssertFalse(r.reports.dropFirst(boundary).contains { $0[4] == 0 && $0[3] == 0 })
        r.clock.advance(1); XCTAssertNil(r.agent.kind)
        try r.send(seq: 3); XCTAssertEqual(r.agent.kind, .done)
    }

    func testCancellationRecomposesCurrentLightAndBothTriggerSides() throws {
        let r = try AgentIntegration(); defer { r.stop() }
        try DualSenseHID.haptics.setWall(named: "confirm-wall", side: .left, on: true)
        try r.send("approval")
        XCTAssertEqual(r.reports.last?[22], 0x25)
        XCTAssertTrue(Desktop.session.state.sticksEnabled)
        // Change current state at the real cancellation write boundary, before light restoration.
        var changed = false
        r.connection.hardware.onWrite = {
            guard !changed else { return }; changed = true
            r.input(.init(buttons: [.l3]))
            r.input(.init(buttons: [.l3], l2: 0.92))
            XCTAssertFalse(Desktop.session.state.sticksEnabled)
        }
        r.input(.init(buttons: [.l3]))
        r.connection.hardware.onWrite = {}
        XCTAssertTrue(changed)
        XCTAssertNil(r.agent.kind)
        XCTAssertFalse(Desktop.session.state.sticksEnabled)
        XCTAssertEqual(r.lightHistory.last, .init(0.55,0,1))
        XCTAssertEqual(r.reports.last?[22], 0x25)
        XCTAssertEqual(r.reports.last?[11], 0)
        r.input(.init()); r.clock.advance(0.4)
        XCTAssertEqual(r.reports.last?[22], 0)
        XCTAssertEqual(r.reports.last?[11], 0)
        XCTAssertNil(r.agent.kind)
        XCTAssertTrue(r.connection.events.allSatisfy { $0.type != .keyDown })
    }

    func testOutputOptionsAndRealSpeechReleaseRemainIndependent() throws {
        for (light, haptics) in [(false,true),(true,false),(false,false)] {
            let r = try AgentIntegration(light: light, haptics: haptics); defer { r.stop() }
            let boundary = r.reports.count
            try r.send("approval")
            if light || haptics { XCTAssertEqual(r.agent.kind, .approval) } else { XCTAssertNil(r.agent.kind) }
            r.clock.advance(0.05) // First approval pulse starts 35ms after playback begins.
            XCTAssertEqual(r.reports.dropFirst(boundary).contains { $0[4] == 82 && $0[3] == 173 }, haptics)
            XCTAssertEqual(r.lightHistory.contains(.init(1,1,0)), light)
            XCTAssertTrue(r.connection.runtime.startVoice()); XCTAssertNil(r.agent.kind)
            try r.send("error", seq: 2); XCTAssertNil(r.agent.kind)
            r.connection.runtime.stopVoice(); r.clock.advance(0.031)
            XCTAssertEqual(r.connection.fn, [true,false,true,false])
            r.clock.advance(4); XCTAssertNil(r.agent.kind)
        }
    }
}
