// GO-6: `dsctl go` drag: the time a drag takes and
// its clamp, the smoothstep path at 120 steps a second, the press hold and the arrival hold, the pointer back where the
// person left it, the cancel order (Esc, back to the source, let go there) for every kind of stop, the events signed
// `.agent` through `Desktop`, and `confirm` showing the source, the target and an arrow.
import DSConfig
import DSRuntime
import XCTest
@testable import PickCore
@testable import DSTesting

final class GoDragTests: XCTestCase {
    typealias Harness = AgentPickHarness

    /// What the drag did with the pointer, in order.
    enum Op: Equatable {
        case move(CGPoint), down(CGPoint), up(CGPoint), escape, warp(CGPoint)
    }

    final class Pointer {
        var ops: [Op] = []
        var cursor = CGPoint(x: 1000, y: 700)
        var moves: Int { ops.filter { if case .move = $0 { return true }; return false }.count }
    }

    /// Source "1:0" (80,120 140×32) has its centre at (150,136); target "1:1" at (390,136).
    let source = CGPoint(x: 150, y: 136), target = CGPoint(x: 390, y: 136)

    private func harness(_ tier: AgentTier = .direct) throws -> (Harness, Pointer) {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: tier))
        h.service.timing.directLead = 0
        let pointer = Pointer()
        h.service.dragPointer = PickDragPointer(
            cursor: { pointer.cursor },
            move: { pointer.ops.append(.move($0)) },
            button: { pointer.ops.append($0 ? .down($1) : .up($1)) },
            escape: { pointer.ops.append(.escape) },
            warp: { pointer.ops.append(.warp($0)) })
        h.service.pickList(refresh: false) { _ in }   // the Agent's read: generation 1
        return (h, pointer)
    }

    private func request(_ text: String) -> CLIPickRunRequest {
        let (_, steps, plan) = CLIGo.prepare(lines: text.components(separatedBy: "\n"))
        return CLIPickRunRequest(steps: steps, go: plan)
    }

    private func drain(_ h: Harness) {
        for _ in 0..<2000 where !h.timers.isEmpty { h.runTimers() }
    }

    /// Runs timers one batch at a time until `condition` holds.
    private func pump(_ h: Harness, until condition: () -> Bool) {
        for _ in 0..<2000 where !condition() && !h.timers.isEmpty { h.runTimers() }
    }

    private func report(_ outcome: CLIPickOutcome?, file: StaticString = #filePath, line: UInt = #line) -> CLIPickRunReport? {
        guard case let .ran(report) = outcome else { XCTFail("expected a run report, got \(String(describing: outcome))", file: file, line: line); return nil }
        return report
    }

    // MARK: Time and path

    func testTimeIsDistanceOverSpeedClampedNeverInstant() {
        XCTAssertEqual(GoDragSpeed.deliberate.seconds(distance: 1000), 2.0, accuracy: 1e-9)
        XCTAssertEqual(GoDragSpeed.balanced.seconds(distance: 1000), 1.0, accuracy: 1e-9)
        XCTAssertEqual(GoDragSpeed.fast.seconds(distance: 1000), 0.5, accuracy: 1e-9)
        // Short: the shortest of each speed, never instant.
        XCTAssertEqual(GoDragSpeed.deliberate.seconds(distance: 10), 0.8)
        XCTAssertEqual(GoDragSpeed.balanced.seconds(distance: 10), 0.5)
        XCTAssertEqual(GoDragSpeed.fast.seconds(distance: 0), 0.3)
        // Long: at most 3 s.
        for speed in GoDragSpeed.allCases { XCTAssertEqual(speed.seconds(distance: 100_000), 3.0, "\(speed)") }
        XCTAssertEqual(PickDragMotion.seconds(from: .zero, to: CGPoint(x: 300, y: 400), speed: .deliberate), 1.0, accuracy: 1e-9)
    }

    func testPathIsSmoothstepAt120StepsASecond() {
        XCTAssertEqual(PickDragMotion.smoothstep(0), 0)
        XCTAssertEqual(PickDragMotion.smoothstep(0.5), 0.5)
        XCTAssertEqual(PickDragMotion.smoothstep(1), 1)
        XCTAssertEqual(PickDragMotion.smoothstep(-1), 0)
        XCTAssertEqual(PickDragMotion.smoothstep(2), 1)

        let path = PickDragMotion.path(from: .zero, to: CGPoint(x: 600, y: 0), seconds: 0.5)
        XCTAssertEqual(path.count, 60, "120 a second")
        XCTAssertEqual(path.last, CGPoint(x: 600, y: 0), "ends on the target")
        let steps = zip([CGPoint.zero] + path, path).map { $1.x - $0.x }
        XCTAssertTrue(steps.allSatisfy { $0 >= 0 }, "never goes back")
        XCTAssertLessThan(steps.first!, steps[30] / 10, "starts slow")
        XCTAssertLessThan(steps.last!, steps[30] / 10, "slows before arriving")
        XCTAssertEqual(path[29].x, 300, accuracy: 1, "half way at half time")
        XCTAssertEqual(PickDragMotion.path(from: .zero, to: CGPoint(x: 1, y: 0), seconds: 0).count, 1)
    }

    func testFrictionGrainsAreCloserTheFasterItGoes() {
        let to = CGPoint(x: 800, y: 0)
        func perSecond(_ speed: GoDragSpeed) -> Double {
            let seconds = PickDragMotion.seconds(from: .zero, to: to, speed: speed)
            let path = PickDragMotion.path(from: .zero, to: to, seconds: seconds)
            let grains = PickDragMotion.grainSteps(path, from: .zero)
            XCTAssertTrue(zip(grains, grains.dropFirst()).allSatisfy { $1 - $0 >= PickDragMotion.grainMinSteps }, "one voice at a time")
            XCTAssertTrue(zip(grains, grains.dropFirst()).allSatisfy { $1 - $0 <= PickDragMotion.grainMaxSteps }, "never quiet")
            return Double(grains.count) / seconds
        }
        let slow = perSecond(.deliberate), middle = perSecond(.balanced), quick = perSecond(.fast)
        XCTAssertLessThan(slow, middle)
        XCTAssertLessThan(middle, quick)
    }

    // MARK: One drag

    func testDragPressesHoldsWalksHoldsLetsGoAndPutsThePointerBack() throws {
        let (h, pointer) = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("d 0 1")) { out = $0 }
        pump(h) { pointer.ops.contains(.down(source)) }
        XCTAssertEqual(Array(pointer.ops.prefix(2)), [.move(source), .down(source)], "to the source, then press")
        XCTAssertEqual(h.timers.map(\.0), [PickDragMotion.pressHold], "held 0.1 s before moving")
        drain(h)

        let r = try XCTUnwrap(report(out))
        XCTAssertNil(r.failure)
        XCTAssertEqual(r.go?.done, [1])
        XCTAssertEqual(r.completed.first?.action, "drag")
        // balanced, 240 points: 0.5 s at 120 a second.
        XCTAssertEqual(pointer.moves, 1 + 60)
        XCTAssertEqual(pointer.ops.suffix(3), [.move(target), .up(target), .warp(CGPoint(x: 1000, y: 700))],
                       "lets go on the target, then the pointer goes back where the person left it")
        XCTAssertFalse(pointer.ops.contains(.escape))
        let cues = h.cues.map(\.0)
        XCTAssertEqual(cues.first, .goSlide, "announced and felt before it went (GO-5: a `go` line's announcement is the slide)")
        XCTAssertEqual(cues.filter { $0 == .dragGrab }.count, 1)
        XCTAssertGreaterThan(cues.filter { $0 == .dragGrain }.count, 3)
        XCTAssertEqual(cues.filter { $0 == .dragDrop }.count, 1)
        XCTAssertFalse(cues.contains(.dragBreak))
        let grainPans = h.cues.filter { $0.0 == .dragGrain }.map(\.1)
        XCTAssertEqual(grainPans, grainPans.sorted(), "the grains walk from the source's side to the target's")
        XCTAssertEqual(h.announcements.last?.step, .drag(from: "Session A", to: "Session B"))
        XCTAssertNil(h.service.runningDrag)
        XCTAssertNil(h.service.active)
    }

    /// A `d` inside a loop of the small state machine (GO-4) goes the same way each round: the tier, the feel, the drag.
    func testADragInsideALoopDragsEachRound() throws {
        let (h, pointer) = try harness()
        // Each drop changes the screen (the third button counts them), so each round makes progress.
        h.ax.onRefreshCall = { [unowned h] in
            let drops = pointer.ops.filter { if case .up = $0 { return true }; return false }.count
            h.ax.refreshAnswer = pickSnapshot([CGRect(x: 80, y: 120, width: 140, height: 32), CGRect(x: 320, y: 120, width: 140, height: 32),
                                               CGRect(x: 680, y: 540, width: 140, height: 32)],
                                              labels: ["Session A", "Session B", "Dropped \(drops)"])
        }
        var out: CLIPickOutcome?
        h.service.pickRun(request("repeat 2\n  d 0 1\nend")) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertNil(r.failure)
        XCTAssertEqual(pointer.ops.filter { $0 == .down(source) }.count, 2)
        XCTAssertEqual(pointer.ops.filter { $0 == .up(target) }.count, 2)
        XCTAssertEqual(r.completed.filter { $0.action == "drag" }.count, 2)
        let cues = h.cues.map(\.0)
        XCTAssertEqual(cues.filter { $0 == .goSlide }.count, 2, "announced each round (the second slide stays on the source: one grain)")
        XCTAssertEqual(cues.filter { $0 == .dragGrab }.count, 2)
        XCTAssertEqual(cues.filter { $0 == .dragDrop }.count, 2)
    }

    func testTheArrivalIsHeldBeforeLettingGo() throws {
        let (h, pointer) = try harness()
        h.service.pickRun(request("d 0 1")) { _ in }
        pump(h) { pointer.ops.last == .move(target) }
        XCTAssertFalse(pointer.ops.contains(.up(target)))
        XCTAssertEqual(h.timers.map(\.0), [1 / PickDragMotion.stepsPerSecond])
        h.runTimers()
        XCTAssertEqual(h.timers.map(\.0), [PickDragMotion.arriveHold], "held 0.15 s on the target")
        h.runTimers()
        XCTAssertTrue(pointer.ops.contains(.up(target)))
    }

    func testAnOffsetMovesFromTheSourcesCentre() throws {
        let (h, pointer) = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("d 0 +240,10 fast")) { out = $0 }
        drain(h)
        XCTAssertNil(try XCTUnwrap(report(out)).failure)
        XCTAssertTrue(pointer.ops.contains(.up(CGPoint(x: 390, y: 146))))
        // fast, about 240 points: the shortest, 0.3 s.
        XCTAssertEqual(pointer.moves, 1 + 36)
    }

    func testADropPointOffEveryScreenPressesNothing() throws {
        let (h, pointer) = try harness()
        var out: CLIPickOutcome?
        h.service.pickRun(request("d 0 +5000,0")) { out = $0 }
        drain(h)
        let r = try XCTUnwrap(report(out))
        XCTAssertEqual(r.failure?.code, "BAD_VALUE")
        XCTAssertTrue(pointer.ops.isEmpty)
    }

    // MARK: Cancelled: Esc, back to the source, let go there

    private func assertCancelled(_ pointer: Pointer, _ h: Harness, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(pointer.ops.suffix(4), [.escape, .move(source), .up(source), .warp(CGPoint(x: 1000, y: 700))],
                       "Esc while held, back to the source, let go there, pointer back", file: file, line: line)
        XCTAssertEqual(pointer.ops.filter { if case .up = $0 { return true }; return false }.count, 1,
                       "never let go part way", file: file, line: line)
        XCTAssertFalse(h.cues.contains { $0.0 == .dragDrop }, "no drop", file: file, line: line)
        XCTAssertTrue(h.cues.contains { $0.0 == .dragBreak }, "the break instead", file: file, line: line)
        XCTAssertNil(h.service.runningDrag, file: file, line: line)
    }

    private func halfWay(_ h: Harness, _ pointer: Pointer, _ program: String = "d 0 1\np 2") -> () -> CLIPickOutcome? {
        var out: CLIPickOutcome?
        h.service.pickRun(request(program)) { out = $0 }
        pump(h) { pointer.moves >= 20 }
        XCTAssertNil(out)
        return { out }
    }

    func testThePersonsMouseOrKeyboardCancelsIt() throws {
        let (h, pointer) = try harness()
        let out = halfWay(h, pointer)
        h.clock += 0.2
        h.service.personInput()
        drain(h)
        let r = try XCTUnwrap(report(out()))
        XCTAssertEqual(r.failure?.code, "CHANGED_BY_PERSON")
        XCTAssertEqual(r.failure?.step, 1)
        XCTAssertEqual(r.failure?.reason, AgentPickService.cliMsg("cli.go.err.dragCancelled.error",
                                                                  ["reason": AgentPickService.cliMsg("cli.go.drag.personInput.label")]),
                       "says the drag was cancelled and nothing dropped")
        XCTAssertTrue(h.ax.activated.isEmpty, "the run stops on the drag")
        assertCancelled(pointer, h)
    }

    func testAnotherAppInFrontCancelsIt() throws {
        let (h, pointer) = try harness()
        let out = halfWay(h, pointer)
        h.front = (77, "com.apple.finder", "Finder")
        drain(h)
        XCTAssertEqual(try XCTUnwrap(report(out())).failure?.code, "CHANGED_BY_PERSON")
        assertCancelled(pointer, h)
    }

    func testCircleCancelsItAtOnce() throws {
        let (h, pointer) = try harness()
        let out = halfWay(h, pointer)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        let moves = pointer.moves
        h.runTimers()
        XCTAssertEqual(pointer.moves, moves + 1, "the next step goes back to the source, not on")
        drain(h)
        let r = try XCTUnwrap(report(out()))
        XCTAssertEqual(r.failure?.code, "STOPPED_BY_PERSON")
        XCTAssertEqual(r.failure?.step, 1, "the drag is the line that failed")
        assertCancelled(pointer, h)
    }

    func testALockedScreenCancelsItBeforeHeldInputIsLetGo() throws {
        let (h, pointer) = try harness()
        var locked = false, releasedAfterCancel: Bool?
        h.service.screenLocked = { locked }
        h.service.releaseHeldInput = { releasedAfterCancel = pointer.ops.contains(.up(self.source)) }
        let out = halfWay(h, pointer)
        locked = true
        h.service.sessionMayHaveLocked()
        let r = try XCTUnwrap(report(out()))
        XCTAssertEqual(r.failure?.code, "SCREEN_LOCKED")
        XCTAssertEqual(releasedAfterCancel, true, "let go at the source before held input is let go")
        assertCancelled(pointer, h)
        drain(h)
        XCTAssertEqual(pointer.ops.filter { if case .up = $0 { return true }; return false }.count, 1)
    }

    func testTakeoverCancelsIt() throws {
        let (h, pointer) = try harness()
        let out = halfWay(h, pointer)
        h.service.endControl(code: "TAKEOVER", reason: AgentPickService.cliMsg("cli.pick.err.takeover.error"))
        drain(h)
        XCTAssertEqual(try XCTUnwrap(report(out())).failure?.code, "TAKEOVER")
        assertCancelled(pointer, h)
    }

    // MARK: confirm

    func testConfirmShowsSourceTargetAndArrowAndDragsOnlyAfterCross() throws {
        let (h, pointer) = try harness(.confirm)
        var out: CLIPickOutcome?
        h.service.pickRun(request("d 0 1")) { out = $0 }
        h.runTimers(maxDelay: 0)
        XCTAssertTrue(pointer.ops.isEmpty, "asked first")
        XCTAssertNil(out)
        guard case .confirmDrag = h.service.active?.kind else { return XCTFail("expected a confirm drag, got \(String(describing: h.service.active?.kind))") }
        XCTAssertEqual(h.announcements.last?.asks, true)
        XCTAssertEqual(h.cues.first?.0, .ask)
        XCTAssertEqual(h.canvas.rings.last, CGRect(x: 80, y: 120, width: 140, height: 32), "the source")
        XCTAssertEqual(h.canvas.candidates.last, [CGRect(x: 320, y: 120, width: 140, height: 32)], "the target")
        XCTAssertEqual(h.canvas.arrows.last, PickArrow(from: source, to: target), "an arrow between them")
        XCTAssertNotNil(h.canvas.bars.last ?? nil, "the bar asks")

        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())
        drain(h)
        XCTAssertTrue(h.cues.contains { $0.0 == .approve })
        XCTAssertNil(try XCTUnwrap(report(out)).failure)
        XCTAssertTrue(pointer.ops.contains(.up(target)))
        XCTAssertEqual(h.canvas.arrows.last, .some(nil), "the arrow goes with the highlight")
    }

    func testConfirmDeniedDragsNothing() throws {
        let (h, pointer) = try harness(.confirm)
        var out: CLIPickOutcome?
        h.service.pickRun(request("d 0 1")) { out = $0 }
        h.runTimers(maxDelay: 0)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        drain(h)
        XCTAssertNotNil(try XCTUnwrap(report(out)).failure)
        XCTAssertTrue(pointer.ops.isEmpty)
    }

    func testDirectLeavesTheReactionTime() throws {
        let (h, pointer) = try harness()
        h.service.pickRun(request("d 0 1")) { _ in }
        h.runTimers(maxDelay: 0)
        let lead = GoPace.interval(index: 0, count: 1)   // GO-5: a `go` line's reaction time is on the speed curve
        XCTAssertGreaterThan(lead, 0)
        XCTAssertTrue(pointer.ops.isEmpty, "shown first")
        XCTAssertTrue(h.timers.contains { abs($0.0 - lead) < 1e-9 }, "the reaction time, as for any changing line")
    }
}
