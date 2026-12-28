import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

/// GO-5: the controller during a `dsctl go` run: the speed curve and its numbers,
/// one feel per verb, the slide, the same feel in a loop as written out, go-start / go-done / go-break, and the light.
final class GoFeelTests: XCTestCase {
    typealias Harness = AgentPickHarness

    let rects = [
        CGRect(x: 80, y: 120, width: 140, height: 32),
        CGRect(x: 320, y: 120, width: 140, height: 32),
        CGRect(x: 680, y: 540, width: 140, height: 32),
    ]

    /// Three buttons; the third's label changes with every press, so every loop round changes the screen.
    private func harness(_ tier: AgentTier = .direct) throws -> (Harness, Box) {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: tier))
        h.service.pickList(refresh: false) { _ in }   // the Agent's read: generation 1
        h.ax.onRefreshCall = { [unowned h, rects] in
            h.ax.refreshAnswer = pickSnapshot(rects, labels: ["Session A", "Session B", "Settings \(h.ax.activated.count)"])
        }
        let box = Box()
        h.service.goLight = { box.lights.append($0) }
        return (h, box)
    }

    final class Box { var lights: [GoLightEvent] = [] }

    private func request(_ text: String) -> CLIPickRunRequest {
        let (_, steps, plan) = CLIGo.prepare(lines: text.components(separatedBy: "\n"))
        return CLIPickRunRequest(steps: steps, go: plan)
    }

    @discardableResult
    private func run(_ h: Harness, _ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> CLIPickRunReport {
        var out: CLIPickOutcome?
        h.service.pickRun(request(text)) { out = $0 }
        for _ in 0..<2000 where !h.timers.isEmpty { h.runTimers() }
        guard case let .ran(report) = out else {
            XCTFail("expected a run report, got \(String(describing: out))", file: file, line: line)
            throw XCTSkip()
        }
        return report
    }

    private func kinds(_ text: String) -> [CLIPickRunStepKind] {
        CLIGo.prepare(lines: text.components(separatedBy: "\n")).1.map(\.kind)
    }

    // MARK: The speed curve (§四 整串的速度曲线)

    func testTheTopSpeedIsTheReactionTimeFloor() {
        XCTAssertEqual(GoPace.floor, 0.25)
        XCTAssertEqual(GoPace.floor, Configuration.Parameters.agentStepDelayRange.lowerBound, "safety rule 6 is not loosened")
        for n in 1...200 {
            for i in 0..<n {
                let gap = GoPace.interval(index: i, count: n)
                XCTAssertGreaterThanOrEqual(gap, GoPace.floor - 1e-12, "n \(n) i \(i)")
                XCTAssertLessThanOrEqual(gap, 1 / GoPace.startSpeed + 1e-12, "n \(n) i \(i)")
            }
        }
    }

    func testShortRunsDoNotBend() {
        for n in 1..<6 {
            XCTAssertEqual((0..<n).map { GoPace.interval(index: $0, count: n) }, Array(repeating: 0.25, count: n), "n \(n)")
        }
    }

    private func intervals(_ n: Int) -> [Double] { (0..<n).map { GoPace.interval(index: $0, count: n) } }

    func testSixLines() {
        let gaps = intervals(6)
        XCTAssertEqual(gaps[0], 1 / 1.4, accuracy: 1e-9)
        XCTAssertEqual(gaps[1], 0.37, accuracy: 0.005)
        XCTAssertEqual(Array(gaps[2...3]), [0.25, 0.25])
        XCTAssertEqual(gaps, gaps.reversed(), "eases out as it eased in")
        XCTAssertEqual(gaps.reduce(0, +), 2.6, accuracy: 0.1)
    }

    func testTwelveLines() {
        let gaps = intervals(12)
        for (got, want) in zip(gaps.prefix(4), [0.70, 0.55, 0.37, 0.28]) { XCTAssertEqual(got, want, accuracy: 0.015) }
        XCTAssertEqual(Array(gaps[4...7]), Array(repeating: 0.25, count: 4))
        XCTAssertEqual(gaps, gaps.reversed())
        XCTAssertEqual(gaps.reduce(0, +), 4.8, accuracy: 0.05)
    }

    func testFortyEightLines() {
        let gaps = intervals(48)
        for (got, want) in zip(gaps.prefix(8), [0.70, 0.65, 0.55, 0.45, 0.37, 0.31, 0.28, 0.26]) {
            XCTAssertEqual(got, want, accuracy: 0.015)
        }
        XCTAssertEqual(Array(gaps[8...39]), Array(repeating: 0.25, count: 32), "cruises at the top speed")
        XCTAssertEqual(gaps, gaps.reversed())
        XCTAssertEqual(gaps.reduce(0, +), 15, accuracy: 0.3)
        XCTAssertTrue(zip(gaps.prefix(9), gaps.prefix(9).dropFirst()).allSatisfy { $0 >= $1 }, "speeds up smoothly, never back")
    }

    func testTheRampIsAThirdOfTheRunAtMostEight() {
        XCTAssertEqual(GoPace.ramp(count: 6), 2)
        XCTAssertEqual(GoPace.ramp(count: 12), 4)
        XCTAssertEqual(GoPace.ramp(count: 24), 8)
        XCTAssertEqual(GoPace.ramp(count: 1000), 8)
        XCTAssertEqual(GoPace.ramp(count: nil), 8)
        // Past the ramp t is cut to 1: the top speed, however far in.
        XCTAssertEqual(GoPace.interval(index: 30, count: 1000), 0.25)
        XCTAssertEqual(GoPace.interval(index: 500, count: 1000), 0.25)
    }

    /// A loop: the length is not known, so the run eases in, cruises, and eases out only once the rest is known.
    func testUnknownLengthCruisesThenEasesOutWhenTheRestIsKnown() {
        XCTAssertEqual(GoPace.interval(index: 0, remaining: nil, count: nil), 1 / 1.4, accuracy: 1e-9)
        XCTAssertEqual(GoPace.interval(index: 8, remaining: nil, count: nil), 0.25)
        XCTAssertEqual(GoPace.interval(index: 90, remaining: nil, count: nil), 0.25, "no end in sight: keeps cruising")
        XCTAssertEqual(GoPace.interval(index: 90, remaining: 2, count: nil), GoPace.interval(index: 2, count: 48), accuracy: 1e-12)
        XCTAssertEqual(GoPace.interval(index: 90, remaining: 0, count: nil), 1 / 1.4, accuracy: 1e-9, "the last one slowest")
    }

    /// In a run: a loop's lines cruise (the rest is not known until the loop is left); after it, the run eases out.
    func testALoopCruisesAndTheRunEasesOutAfterIt() throws {
        let (h, _) = try harness()
        let req = request("repeat 20\n  p 2\nend\np 0\np 1")
        let run = PickScriptRun(service: h.service, request: req, baseSnapshot: try XCTUnwrap(h.service.cached),
                                onProgress: nil, done: { _ in })
        run.service.goFeel = PickGoFeel()
        let body = try XCTUnwrap(req.steps.firstIndex { !$0.kind.readOnly })
        var gaps: [Double] = []
        for _ in 0..<20 { run.paceAndFeel(req.steps[body], at: body); gaps.append(run.goLead) }
        XCTAssertNil(run.remainingActions(after: body), "inside the loop the rest is not known")
        XCTAssertEqual(gaps.first ?? 0, 1 / 1.4, accuracy: 1e-9, "eases in")
        XCTAssertEqual(Array(gaps[8...]), Array(repeating: 0.25, count: 12), "then cruises")
        let after = req.steps.indices.filter { $0 > body && !req.steps[$0].kind.readOnly }
        XCTAssertEqual(after.count, 2)
        run.paceAndFeel(req.steps[after[0]], at: after[0])
        XCTAssertEqual(run.remainingActions(after: after[0]), 1)
        XCTAssertGreaterThan(run.goLead, 0.25, "eases out once the end is in sight")
        run.paceAndFeel(req.steps[after[1]], at: after[1])
        XCTAssertEqual(run.goLead, 1 / 1.4, accuracy: 1e-9)
    }

    /// The curve is the reaction time of a `direct` line: the first of six waits 0.71 s, a short run 0.25 s.
    func testTheRunWaitsTheCurvesReactionTime() throws {
        let (h, _) = try harness()
        h.service.pickRun(request("p 0\np 1\np 0\np 1\np 0\np 1")) { _ in }
        h.runTimers(maxDelay: 0)
        XCTAssertTrue(h.timers.contains { abs($0.0 - 1 / 1.4) < 1e-9 }, "the first of six lines: the start speed")

        let (short, _) = try harness()
        short.service.pickRun(request("p 0\np 1")) { _ in }
        short.runTimers(maxDelay: 0)
        XCTAssertTrue(short.timers.contains { abs($0.0 - 0.25) < 1e-9 })
        XCTAssertFalse(short.timers.contains { $0.0 > 0.26 && $0.0 < 0.3 }, "no other reaction time (the settle wait is 0.3 s)")
    }

    // MARK: One feel per verb (§四 table)

    func testEachVerbHasItsFeel() {
        func beats(_ line: String) -> [GoBeat] { GoVerbFeel.beats(for: kinds(line)[0]) }
        XCTAssertEqual(beats("p 0"), [.pick(.goPress)])
        XCTAssertEqual(beats("m 0"), [GoBeat(delay: 0, sound: .web(.menu))], "the menu keeps web-menu")
        XCTAssertEqual(beats("o 0"), [.pick(.goOpen)])
        XCTAssertEqual(beats("+ 0"), [.pick(.goStepUp)])
        XCTAssertEqual(beats("- 0"), [.pick(.goStepDown)])
        XCTAssertEqual(beats("f 0 abc"), [.pick(.goWipe), .pick(.goGrain, at: 0.07), .pick(.goGrain, at: 0.10), .pick(.goGrain, at: 0.13)])
        XCTAssertEqual(beats("i 0 ab").map(\.sound), [.pick(.goGrain), .pick(.goGrain)])
        XCTAssertEqual(beats("t hello").count, 5, "one grain per character")
        XCTAssertEqual(beats("t " + String(repeating: "x", count: 200)).count, GoVerbFeel.maxGrains)
        XCTAssertEqual(beats("k return"), [.pick(.goKey)])
        XCTAssertEqual(beats("k cmd+a return").map(\.sound), [.pick(.goKeyMod), .pick(.goKey)], "a modifier adds the low layer")
        XCTAssertEqual(beats("k cmd+a return").map(\.delay), [0, AgentPickService.keyComboGap], "one keycap per combination, as sent")
        XCTAssertEqual(beats("c some text"), [.pick(.goClip)])
        XCTAssertEqual(beats("d 0 1"), [], "the drag has its own four (GO-6)")
        XCTAssertEqual(beats("s d"), [], "the scroll keeps its ratchet")
        for line in ["w 0", "z 100", "?"] { XCTAssertEqual(beats(line), [], line) }
    }

    func testTheFeelDependsOnTheKindOnly() {
        let written = kinds("p 0\nk cmd+a\nt hi")
        let looped = kinds("repeat 3\n  p 0\n  k cmd+a\n  t hi\nend").filter { !$0.isControl }
        XCTAssertEqual(looped.map(GoVerbFeel.beats(for:)), written.map(GoVerbFeel.beats(for:)))
    }

    func testEveryGoCueIsRegisteredAndShort() {
        let go = AgentPickCue.allCases.filter { $0.rawValue.hasPrefix("agent-pick-go-") }
        XCTAssertEqual(go.count, 17)
        for cue in go {
            XCTAssertEqual(Names.table.events[cue.event]?.cue, cue.event, cue.event)
            XCTAssertGreaterThan(cue.length, 0, cue.event)
            XCTAssertLessThan(cue.length, 0.2, "\(cue.event): a run's cue never outlasts the top speed's step")
        }
        // The grains that play in a row are shorter than the gap between them (one coil voice at a time).
        XCTAssertLessThan(AgentPickCue.goSlide.length, GoSlide.fastGap)
        XCTAssertLessThan(AgentPickCue.goGrain.length, GoVerbFeel.charGap)
        XCTAssertLessThan(AgentPickCue.goKeyMod.length, AgentPickService.keyComboGap)
    }

    // MARK: The slide

    func testTheSlideWalksFromTheLastTargetFartherIsLonger() {
        XCTAssertEqual(GoSlide.grains(from: nil, to: 0.4, interval: 0.25), [GoSlide.Grain(delay: 0, cue: .goSlide, pan: 0.4)], "the first: arrives")
        XCTAssertEqual(GoSlide.grains(from: 0.4, to: 0.4, interval: 0.25).count, 1, "the same place: arrives")
        let near = GoSlide.grains(from: -0.2, to: 0.2, interval: 0.25), far = GoSlide.grains(from: -1, to: 1, interval: 0.25)
        XCTAssertLessThan(near.count, far.count)
        XCTAssertEqual(far.count, 7)
        XCTAssertEqual(far.first?.pan, -1)
        XCTAssertEqual(far.last?.pan, 1)
        XCTAssertTrue(zip(far, far.dropFirst()).allSatisfy { $0.pan < $1.pan }, "walks across")
    }

    func testFasterSlidesAreQuickerButFeelTheSame() {
        let fast = GoSlide.grains(from: -1, to: 1, interval: 0.25), slow = GoSlide.grains(from: -1, to: 1, interval: 1 / 1.4)
        XCTAssertEqual(fast.map(\.cue), slow.map(\.cue))
        XCTAssertEqual(fast.map(\.pan), slow.map(\.pan))
        XCTAssertLessThan(fast.last?.delay ?? 1, slow.last?.delay ?? 0)
    }

    // MARK: In a run

    func testAPressIsSlideThenPressOnTheTargetsSide() throws {
        let (h, _) = try harness()
        let r = try run(h, "p 0")
        XCTAssertNil(r.failure)
        XCTAssertEqual(h.cues.map(\.0), [.goSlide, .goPress], "one line: no go-start or go-done")
        XCTAssertEqual(h.cues[0].1, h.cues[1].1, "the press is where the slide arrived")
        XCTAssertFalse(h.cues.contains { $0.0 == .act }, "the slide replaces the plain tap")
    }

    func testTheSlideBetweenTwoTargetsCrossesOver() throws {
        let (h, _) = try harness()
        try run(h, "p 0\np 2")
        let slides = h.cues.filter { $0.0 == .goSlide }.map(\.1)
        XCTAssertGreaterThan(slides.count, 2, "the second line slides over from the first")
        XCTAssertEqual(slides.last, h.cues.last { $0.0 == .goPress }?.1)
    }

    func testKeysTypingAndClipboardFeelTheirOwnWay() throws {
        let (h, _) = try harness()
        try run(h, "k cmd+a\nt hey\nc x")
        let cues = h.cues.map(\.0)
        XCTAssertTrue(cues.contains(.goKeyMod))
        XCTAssertEqual(cues.filter { $0 == .goGrain }.count, 3)
        XCTAssertTrue(cues.contains(.goClip))
    }

    /// The maintainer: a step the machine runs feels exactly like the same line written by the Agent.
    func testTheSameActionFeelsTheSameInALoopAndWrittenOut() throws {
        let (written, _) = try harness()
        try run(written, "p 2\nk cmd+a\np 2\nk cmd+a")
        let (looped, _) = try harness()
        let r = try run(looped, "repeat 2\n  p 2\n  k cmd+a\nend")
        XCTAssertNil(r.failure)
        XCTAssertEqual(looped.cues.map(\.0), written.cues.map(\.0))
        XCTAssertEqual(looped.cues.map(\.1), written.cues.map(\.1))
        XCTAssertEqual(looped.webCues.map(\.0), written.webCues.map(\.0))
    }

    func testConfirmStillAsksEachStepThenTheVerbFeelPlays() throws {
        let (h, _) = try harness(.confirm)
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\np 1")) { out = $0 }
        for _ in 0..<2 {
            h.runTimers(maxDelay: 0)
            XCTAssertEqual(h.cues.last?.0, .ask, "asks this step on its own")
            _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
            _ = h.feed(DesktopInput.Snapshot())
            for _ in 0..<20 where !h.timers.isEmpty { h.runTimers(maxDelay: 0.3) }
        }
        for _ in 0..<200 where !h.timers.isEmpty { h.runTimers() }
        let r = try XCTUnwrap({ if case let .ran(r) = out { return r }; return nil }())
        XCTAssertNil(r.failure)
        let cues = h.cues.map(\.0)
        XCTAssertEqual(cues.filter { $0 == .goPress }.count, 2)
        for press in cues.indices.filter({ cues[$0] == .goPress }) {
            XCTAssertEqual(cues[..<press].last { $0 != .goPress }, .approve, "the press is felt after ✕")
        }
    }

    // MARK: The whole run

    func testStartAndDoneFrameARun() throws {
        let (h, _) = try harness()
        try run(h, "p 0\np 1")
        XCTAssertEqual(h.cues.first?.0, .goStart)
        XCTAssertEqual(h.cues.last?.0, .goDone)
        XCTAssertEqual(h.cues.filter { $0.0 == .goStart }.count, 1)
        XCTAssertFalse(h.cues.contains { $0.0 == .goBreak })
    }

    func testAProgramThatStopsItselfIsDone() throws {
        let (h, _) = try harness()
        try run(h, "p 0\nstop ok\np 1")
        XCTAssertEqual(h.cues.last?.0, .goDone)
    }

    func testABreakIsFeltOnTheSideOfTheLastTarget() throws {
        let (h, _) = try harness()
        let r = try run(h, "p 2\np \"Nope\"\np 1")
        XCTAssertEqual(r.failure?.code, "NOT_FOUND")
        XCTAssertEqual(h.cues.last?.0, .goBreak)
        XCTAssertEqual(h.cues.last?.1, h.cues.last { $0.0 == .goPress }?.1)
        XCTAssertFalse(h.cues.contains { $0.0 == .goDone })
    }

    /// ○: the line in hand finishes and the run stops; the person's own deny says it, no go-break on top.
    func testCircleStopsAfterTheLineWithoutABreak() throws {
        let (h, box) = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("p 0\np 1\np 2")) { out = $0 }
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        for _ in 0..<200 where !h.timers.isEmpty { h.runTimers() }
        guard case let .ran(r) = out else { return XCTFail("no report") }
        XCTAssertEqual(r.failure?.code, "STOPPED_BY_PERSON")
        XCTAssertEqual(h.ax.activated, [1], "the line in hand was done")
        XCTAssertTrue(h.cues.contains { $0.0 == .deny })
        XCTAssertFalse(h.cues.contains { $0.0 == .goBreak })
        XCTAssertEqual(box.lights.last, .broke)
    }

    func testAPassedOverLineLooksAndWaitsHaveTheirFeel() throws {
        let (h, box) = try harness()
        try run(h, "~ p \"Nope\"\n?\nw \"Session B\"\nz 100")
        let cues = h.cues.map(\.0)
        XCTAssertTrue(cues.contains(.goSkip))
        XCTAssertTrue(cues.contains(.goLook))
        let beat = try XCTUnwrap(cues.firstIndex(of: .goBeat)), ding = try XCTUnwrap(cues.firstIndex(of: .goDing))
        XCTAssertLessThan(beat, ding, "a heartbeat while waiting, a ding when it showed")
        XCTAssertEqual(box.lights.filter { $0 == .waiting(true) }.count, 2, "the wait and the pause breathe")
        XCTAssertEqual(box.lights.filter { $0 == .waiting(false) }.count, 2)
    }

    func testAWaitBeatsLikeAHeart() throws {
        let (h, _) = try harness()
        h.service.timing.waitPollInterval = 0.2
        let r = try run(h, "w \"Never\" 2")
        XCTAssertEqual(r.failure?.code, "TIMEOUT")
        let beats = h.cues.filter { $0.0 == .goBeat }.count
        XCTAssertEqual(beats, 3, "at 0, 0.8 and 1.6 s of 2 s")
        XCTAssertFalse(h.cues.contains { $0.0 == .goDing })
    }

    // MARK: The light (§四 灯)

    func testTheLightFollowsTheRun() throws {
        let (h, box) = try harness()
        try run(h, "p 0\np 1\np 2\np 0")
        XCTAssertEqual(box.lights.first, .start(.direct))
        XCTAssertEqual(box.lights.compactMap { if case .progress(let p) = $0 { return p }; return nil }, [0, 0.25, 0.5, 0.75])
        XCTAssertEqual(box.lights.last, .done)

        let (broken, brokenBox) = try harness()
        _ = try run(broken, "p 0\np \"Nope\"")
        XCTAssertEqual(brokenBox.lights.last, .broke)

        let (single, singleBox) = try harness()
        try run(single, "p 0")
        XCTAssertEqual(singleBox.lights, [], "one line is not a run")
    }

    func testProgressLightsFillFromTheLeft() {
        XCTAssertEqual(GoLightState.lit(0), 0)
        XCTAssertEqual(GoLightState.lit(0.1), 0b00001)
        XCTAssertEqual(GoLightState.lit(0.5), 0b00111)
        XCTAssertEqual(GoLightState.lit(0.8), 0b01111)
        XCTAssertEqual(GoLightState.lit(1), 0b11111)
        XCTAssertEqual(GoLightState.lit(7), 0b11111)
    }

    func testTheLightsFrames() {
        var s = GoLightState()
        XCTAssertNil(s.frame(at: 0, brightness: 1), "no run, no light of its own")
        s.apply(.start(.confirm), at: 0)
        s.apply(.progress(0.5), at: 0)
        let running = s.frame(at: 0.1, brightness: 1)
        XCTAssertEqual(running?.rgb, GoLightState.color(.confirm), "the bar in the tier's colour")
        XCTAssertEqual(running?.player, 0b00111)
        XCTAssertEqual(s.frame(at: 0.1, brightness: 0.5)?.rgb.r ?? 0, GoLightState.color(.confirm).r * 0.5, accuracy: 1e-6)

        s.apply(.waiting(true), at: 0)
        XCTAssertEqual(s.frame(at: 0.2, brightness: 1)?.player, 0b00111)
        XCTAssertEqual(s.frame(at: 0.7, brightness: 1)?.player, 0b00011, "the front light breathes")
        s.apply(.waiting(false), at: 0)

        s.apply(.done, at: 5)
        XCTAssertEqual(s.frame(at: 5.5, brightness: 1)?.player, 0b11111, "all lit at the end")
        XCTAssertNil(s.frame(at: 6.1, brightness: 1), "then out")

        var b = GoLightState()
        b.apply(.start(.direct), at: 0)
        b.apply(.progress(0.4), at: 0)
        b.apply(.broke, at: 10)
        XCTAssertEqual(b.frame(at: 10.05, brightness: 1)?.rgb, GoLightState.color(.direct))
        XCTAssertEqual(b.frame(at: 10.15, brightness: 1)?.rgb, LightRGB(0, 0, 0), "the bar blinks")
        XCTAssertEqual(b.frame(at: 11, brightness: 1)?.player, 0b00011, "the progress lights stay where it broke")
        XCTAssertNil(b.frame(at: 12.1, brightness: 1))
        XCTAssertNotEqual(GoLightState.color(.direct), GoLightState.color(.guide))
    }

    func testFeedbackShowsTheRunUnderTheStillnessAlarm() {
        let saved = LightFeedback.environment
        defer { LightFeedback.environment = saved }
        var settings = Configuration.Light(); settings.playerLEDs = true
        LightFeedback.environment.settings = { settings }
        LightFeedback.environment.battery = { nil }
        LightFeedback.environment.forwarding = { false }
        LightFeedback.environment.reminderLight = { nil }
        LightFeedback.environment.stillnessLight = { _, _ in nil }
        LightFeedback.environment.goRunLight = { _, _ in LightFrame(rgb: LightRGB(0.5, 0, 0), player: 0b00111, effect: .solid) }
        var feedback = LightFeedback()
        var state = DesktopInput.State(); state.enabled = true
        feedback.update(state, at: 0)
        XCTAssertEqual(feedback.rgb(at: 1), LightRGB(0.5, 0, 0))
        LightFeedback.environment.stillnessLight = { _, _ in LightFrame(rgb: LightRGB(1, 0.08, 0), player: 0b10001, effect: .breathe) }
        XCTAssertEqual(feedback.rgb(at: 1), LightRGB(1, 0.08, 0), "the stillness alarm goes over it")
    }
}
