import Foundation
import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class UsageReportTests: XCTestCase {
    func testTouchpadRuntimeSuccessNotificationsRoundTripSpaceAndDictation() throws {
        let r=ConnectionRig(autoSend:false)
        defer {r.close()};r.connect()
        var tracker=UsageTracker(),records:[UsageEvent]=[]
        _=tracker.install([],now:0)
        r.runtime.onTouchpadSpace={_ in records += tracker.associate("touchpad",action:"space",context:.init(),now:r.clock.now,ts:0)}
        r.runtime.onVoicePhysical={_,began in
            if began {records += tracker.associate("touchpad",action:"dictation",context:.init(),now:r.clock.now,ts:0)}
        }
        let button=r.controller.touchpadButton
        records += tracker.observe(["touchpad"],now:0);deliverPress(button,1)
        r.clock.now=0.1;records += tracker.observe([],now:0.1);deliverPress(button,0);r.clock.advance(TriggerStage.doubleWindow)
        r.clock.now=1;records += tracker.observe(["touchpad"],now:1);deliverPress(button,1)
        r.clock.advance(0.31);records += tracker.observe([],now:1.31);deliverPress(button,0)
        r.clock.advance(0.1)
        r.clock.now=2;records += tracker.observe(["touchpad"],now:2);deliverPress(button,1)
        r.sessionUsable=false;r.clock.advance(0.3);records += tracker.observe([],now:2.3);deliverPress(button,0)
        XCTAssertEqual(records.filter{$0.event=="action"}.map(\.action),["space","dictation"])
        let dir=try UsageFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("touchpad.jsonl"),writer=try UsageWriter.open(url:url)
        XCTAssertTrue(writer.submit(records));UsageFixture.finish(writer)
        let report=UsageReport.read(url:url);XCTAssertTrue(report.complete,report.text)
        let row=try XCTUnwrap(report.rows.first{$0.input=="touchpad"})
        XCTAssertEqual(row.count,3);XCTAssertEqual(row.executed,2)
        XCTAssertEqual(row.actionCounts,["space":1,"dictation":1])
    }
    func testCoordinatorTabEscapeAndHistoricalTabRoundTripThroughSealedReport() throws {
        let f=OptionsCoordinatorFixture()
        f.receive(.init(buttons:[.options]),at:0)
        f.receive(.init(),at:0.1)
        f.receive(.init(buttons:[.options]),at:1)
        f.fire(1,at:1.4)
        f.receive(.init(),at:2)
        var old=UsageTracker();_=old.install([],now:3)
        var events=f.log
        events += old.observe(["options"],now:3,outputs:[.key(.tab)])
        events += old.observe([],now:3.1)
        let dir=try UsageFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("options.jsonl")
        let writer=try UsageWriter.open(url:url);XCTAssertTrue(writer.submit(events));UsageFixture.finish(writer)
        let report=UsageReport.read(url:url)
        XCTAssertTrue(report.complete,report.text)
        let row=try XCTUnwrap(report.rows.first{$0.input == "options"})
        XCTAssertEqual(row.count,3);XCTAssertEqual(row.completeSamples,3);XCTAssertEqual(row.executed,3)
        XCTAssertEqual(row.actionCounts,["tab":2,"escape":1])
        XCTAssertTrue(report.text.contains("escape"));XCTAssertTrue(report.text.contains("tab"))
        f.coordinator.end(at:4)
    }

}
