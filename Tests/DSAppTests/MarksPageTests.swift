// ONE-APP 3.4: which windows the Agent's marks take, where they stand, when they count as seen and when they go.
import DSConfig
import DSRuntime
import Foundation
import PAL
import PALTesting
@testable import PickCore
import XCTest
@testable import DSApp

final class MarksPageTests: XCTestCase {
    private var clock: VirtualLoop!, back: () -> Void = {}
    private let windows = FakePageWindows(), blue = PickColor("#4b6bfb")
    private var page: MarksPage!
    private var group: FakePageGroup { windows.groups[0] }
    private let wide = Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), visibleFrame: CGRect(x: 0, y: 0, width: 3840, height: 2080), unitsPerPoint: 2, isPrimary: true)
    private let left = Screen(id: 2, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))

    override func setUp() {
        clock = VirtualLoop()
        let was = (AppEngine.clock, AppEngine.loop)
        back = { (AppEngine.clock, AppEngine.loop) = was }
        AppEngine.clock = clock; AppEngine.loop = clock
        windows.screens = FakeScreens([wide, left])
        page = MarksPage(in: windows)
        group.answers = { $0.contains("update") ? Data(#"{"strip-0":[340,100],"strip-1":[340,100],"bar":[300,40],"bubble":[400,200],"banner":[200,32]}"#.utf8) : nil }
    }
    override func tearDown() { page = nil; back() }

    private func loaded() { clock.advance(by: 0); group.events.loaded() }
    private var seen: [String] { group.windows.filter(\.value.visible).keys.sorted() }
    private func frame(_ name: String) -> CGRect? { group.windows[name]?.frame }
    /// What the page was told last, by part.
    private func told(_ name: String) -> [String: Any]? {
        guard let script = group.runs.last(where: { $0.contains("update") }), let from = script.range(of: "(...") else { return nil }
        let arguments = try? JSONSerialization.jsonObject(with: Data(script[from.upperBound...].dropLast().utf8)) as? [Any]
        return (arguments?.first as? [String: Any])?[name] as? [String: Any]
    }

    func testEachPartStandsOnItsScreenInItsOwnWindow() throws {
        page.setDots([CGRect(x: 100, y: 100, width: 80, height: 40), CGRect(x: 1000, y: 500, width: 80, height: 40)], hidden: 1, color: blue)
        page.placeRing(CGRect(x: 1000, y: 500, width: 80, height: 40), color: blue)
        page.setBar(PickBar(title: "t", hints: [], label: "", anchor: CGRect(x: 0, y: 0, width: 2000, height: 1000)))
        page.setBanner(PickBanner(text: "b", anchor: CGRect(x: -1920, y: 0, width: 1920, height: 1080)))
        page.setVisible(true)
        loaded()
        XCTAssertEqual(group.loads.count, 1); XCTAssertEqual(seen, ["banner", "bar", "marks-0", "ring"])
        XCTAssertEqual(group.stack, ["marks-0", "ring", "bar", "banner"], "what is written lies on the marks")
        // 60 points round it, two units to a point.
        XCTAssertEqual(frame("ring"), CGRect(x: 880, y: 380, width: 320, height: 280))
        XCTAssertEqual(told("ring")?["box"] as? [Double], [60, 60, 40, 20]); XCTAssertEqual(group.windows["ring"]?.scale, 2)
        XCTAssertEqual(frame("bar"), CGRect(x: 1000 - 300 - 120, y: 1000 - 112 - 120, width: 840, height: 320))
        XCTAssertEqual(frame("banner"), CGRect(x: -960 - 100 - 60, y: 36 - 60, width: 320, height: 152))
        // As large as the dots reach, the one left out too, which is not drawn.
        let marks = try XCTUnwrap(told("marks-0")), dots = try XCTUnwrap(frame("marks-0"))
        XCTAssertEqual((marks["dots"] as? [[Double]])?.count, 1)
        XCTAssertLessThan(dots.width, 1000); XCTAssertTrue(dots.contains(CGPoint(x: 1016, y: 516)))
        page.setDot(1, hidden: false); page.setDot(0, hidden: true); clock.advance(by: 0)
        XCTAssertEqual(frame("marks-0"), dots)
    }

    func testADragsArrowIsDrawnOnEveryScreenItCrosses() {
        page.setArrow(PickArrow(from: CGPoint(x: -500, y: 300), to: CGPoint(x: 500, y: 300)), color: blue); page.setVisible(true)
        loaded()
        XCTAssertEqual(seen, ["marks-0", "marks-1"])
        for name in seen { XCTAssertNotNil(told(name)?["arrow"], name) }
        page.setArrow(nil, color: blue); clock.advance(by: 0)
        XCTAssertEqual(seen, [])
    }

    func testTheStripKeepsItsBottomAndChangesCornerOnlyWithANewAnnouncement() {
        var header = PickPresenceHeader.current()
        page.showEdge(header, level: .working, color: "#4b6bfb"); loaded()
        XCTAssertEqual(seen, ["edge-0", "edge-1", "strip-0", "strip-1"]); XCTAssertEqual(frame("edge-1"), left.frame)
        let first = frame("strip-0")!
        XCTAssertEqual(first.maxY, 2080 - 48 + 64); XCTAssertEqual(first.minX, 48 - 64)
        header.clear.boxes = [CGRect(x: 100, y: 1900, width: 100, height: 100)]
        page.showEdge(header, level: .working, color: "#4b6bfb"); clock.advance(by: 0)
        XCTAssertEqual(frame("strip-0"), first)
        header.clear.serial += 1
        page.showEdge(header, level: .working, color: "#4b6bfb"); clock.advance(by: 0)
        XCTAssertEqual(frame("strip-0")?.maxX, 3840 - 48 + 64); XCTAssertEqual(frame("strip-0")?.maxY, first.maxY)
    }

    func testItCountsAsSeenOnlyWhenThePageSaysSo() {
        var answers: [Bool] = []
        page.placeRing(CGRect(x: 100, y: 100, width: 80, height: 40), color: blue); page.setVisible(true)
        page.settled { answers.append($0) }
        loaded()
        XCTAssertEqual(answers, []); XCTAssertTrue(group.runs.last!.contains("drawn"))
        let serial = Int(group.runs.last!.components(separatedBy: "[")[1].prefix { $0.isNumber })!
        group.events.message(["type": "drawn", "serial": serial + 1]); XCTAssertEqual(answers, [])
        group.events.message(["type": "drawn", "serial": serial]); XCTAssertEqual(answers, [true])
        // No answer, and taken away before one.
        page.settled { answers.append($0) }; clock.advance(by: MarksPage.patience + 0.1); XCTAssertEqual(answers, [true, false])
        page.settled { answers.append($0) }; page.setVisible(false); clock.advance(by: 0); XCTAssertEqual(answers, [true, false, false])
    }

    func testNewPagesAnswerForThoseThatWentAndAFailedDrawingIsNotSeen() {
        var answers: [Bool] = []
        page.placeRing(CGRect(x: 100, y: 100, width: 80, height: 40), color: blue); page.setVisible(true)
        page.settled { answers.append($0) }
        loaded(); group.events.ended(); loaded()
        let serial = Int(group.runs.last!.components(separatedBy: "[")[1].prefix { $0.isNumber })!
        group.events.message(["type": "drawn", "serial": serial]); XCTAssertEqual(answers, [true], "their process went after they were asked")
        // The page does not answer: its process ended before anyone was told. New pages do; or none come, and the time runs out.
        let whole = group.answers
        group.answers = { _ in nil }
        page.settled { answers.append($0) }; clock.advance(by: 0); XCTAssertEqual(answers, [true])
        group.events.ended(); group.answers = whole; loaded()
        let next = Int(group.runs.last!.components(separatedBy: "[")[1].prefix { $0.isNumber })!
        group.events.message(["type": "drawn", "serial": next]); XCTAssertEqual(answers, [true, true], "their process went before they were asked")
        group.answers = { _ in nil }
        page.settled { answers.append($0) }; clock.advance(by: MarksPage.patience + 0.1); XCTAssertEqual(answers, [true, true, false])
        // It drew all but one part, whose size it does not say.
        group.answers = { $0.contains("update") ? Data("{}".utf8) : nil }
        page.setBanner(PickBanner(text: "b", anchor: CGRect(x: 0, y: 0, width: 1000, height: 1000)))
        page.settled { answers.append($0) }; clock.advance(by: 0); XCTAssertEqual(answers, [true, true, false, false])
    }

    /// The Agent acts only after the person can see where: `announce` answers when the marks are drawn, and refuses when they are not.
    func testAnAnnouncementWaitsForTheMarksAndFailsWithoutThem() {
        let service = AgentPickService(), blue = blue
        service.overlay = PickOverlay(canvas: page); service.log = { _ in }
        let snapshot = AgentPickService.LoadedSnapshot(pid: 5, bundle: "editor", appName: "Editor", source: "app", generation: 1, window: .zero, entries: [], capturedAt: Date())
        var results: [String] = []
        func announce() {
            service.announce(PickAnnouncement(token: 1, kind: .act, pid: 5, source: "app"), snapshot: snapshot, cue: nil, web: [:], native: {
                $0.canvas.placeRing(CGRect(x: 100, y: 100, width: 80, height: 40), color: blue); $0.canvas.setVisible(true)
            }, { result in
                switch result { case .success: results.append("ok"); case .failure(let error): results.append(error.code) }
            })
        }
        announce(); loaded(); XCTAssertEqual(results, [])
        let serial = Int(group.runs.last!.components(separatedBy: "[")[1].prefix { $0.isNumber })!
        group.events.message(["type": "drawn", "serial": serial]); XCTAssertEqual(results, ["ok"])
        announce(); clock.advance(by: MarksPage.patience + 0.1); XCTAssertEqual(results, ["ok", "NOT_PICKABLE"])
    }

    func testThePagesGoAfterARestAndComeBackWithWhatThereIs() {
        page.placeRing(CGRect(x: 100, y: 100, width: 80, height: 40), color: blue)
        clock.advance(by: 0); XCTAssertEqual(group.loads.count, 0, "nothing to show, nothing loaded")
        page.setVisible(true); loaded()
        page.setVisible(false); clock.advance(by: MarksPage.rest - 1); XCTAssertFalse(group.empty); XCTAssertEqual(seen, [])
        page.setVisible(true); clock.advance(by: 2); XCTAssertFalse(group.empty, "used again before that")
        page.setVisible(false); clock.advance(by: MarksPage.rest + 1); XCTAssertTrue(group.empty)
        page.setVisible(true); loaded(); XCTAssertEqual(group.loads.count, 2); XCTAssertEqual(seen, ["ring"])
        // Their process went.
        group.events.ended(); loaded(); XCTAssertEqual(group.loads.count, 3); XCTAssertEqual(seen, ["ring"])
        // Another screen: other windows.
        (windows.screens as! FakeScreens).set([wide]); loaded()
        XCTAssertEqual(group.loads.last?.contains("edge-1"), false); XCTAssertEqual(seen, ["ring"])
    }
}
