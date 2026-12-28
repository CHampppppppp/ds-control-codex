import XCTest
import Foundation
import DSConfig
@testable import DSRuntime

// XP-312: the usage log, its report and the HID counters are shared (DSRuntime), so these run on every system. The
// writer's faults and what needs a desktop are in UsageLogTests and UsageReportTests.

final class UsageReportSharedTests: XCTestCase {
    func testHistoricalAndNewActionCountsStaySeparateWithoutChangingDenominators() throws {
        let cases:[(String,String)] = [("r2","approve"),("r1","pressure_scroll"),("square","return"),
                                     ("r2","confirm_return"),("square","shift_return"),("up","shift_return")]
        var chain:[UsageEvent]=[]
        for (index,item) in cases.enumerated() {
            var t=UsageTracker();_=t.install([],now:0)
            let (source,name)=item
            var events=t.observe([source],now:1)
            events += t.observe([],now:1.029,outputs:[.configured(source,.return,nil)])
            for i in events.indices where events[i].executed { events[i].action=name }
            chain += events
            XCTAssertEqual(events.filter {$0.event=="action"}.count,1,"sample \(index)")
        }
        let url=try UsageFixture.directory().appendingPathComponent("actions.jsonl")
        let writer=try UsageWriter.open(url:url);XCTAssertTrue(writer.submit(chain));UsageFixture.finish(writer)
        let r=UsageReport.read(url:url);XCTAssertTrue(r.complete,r.text)
        XCTAssertEqual(r.rows.reduce(0){$0+$1.count},6)
        XCTAssertEqual(r.rows.reduce(0){$0+$1.completeSamples},6)
        XCTAssertEqual(r.rows.reduce(0){$0+$1.executed},6)
        XCTAssertEqual(r.rows.reduce(0){$0+$1.shortSamples},6)
        let r2=try XCTUnwrap(r.rows.first {$0.input=="r2"})
        XCTAssertEqual(r2.actionCounts,["approve":1,"confirm_return":1]);XCTAssertEqual(r2.count,2)
        let square=try XCTUnwrap(r.rows.first {$0.input=="square"})
        XCTAssertEqual(square.actionCounts,["return":1,"shift_return":1])
        XCTAssertEqual(r.rows.first {$0.input=="r1"}?.actionCounts,["pressure_scroll":1])
        XCTAssertEqual(r.rows.first {$0.input=="up"}?.actionCounts,["shift_return":1])
        XCTAssertTrue(r.text.contains("confirm_return\tshift_return\tapprove\tpressure_scroll\treturn"))
        let metadata=try XCTUnwrap(FileManager.default.contentsOfDirectory(at:UsageWriter.metadataDirectory(for:url),includingPropertiesForKeys:nil).first {$0.pathExtension=="json"})
        var manifest=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:metadata)) as? [String:Any])
        manifest["status"]="incomplete"
        try JSONSerialization.data(withJSONObject:manifest).write(to:metadata)
        let unsealed=UsageReport.read(url:url);XCTAssertFalse(unsealed.complete)
        XCTAssertFalse(unsealed.rows.isEmpty);XCTAssertTrue(unsealed.rows.allSatisfy {$0.actionCounts.isEmpty})
        XCTAssertTrue(unsealed.text.contains("未核实"))
        try FileHandle(forWritingTo:url).truncate(atOffset:1)
        let broken=UsageReport.read(url:url);XCTAssertFalse(broken.complete)
        XCTAssertTrue(broken.rows.allSatisfy {$0.actionCounts.isEmpty})
    }
    func testPressureActionNamesKeepStrictSourcesAndPairIdentity() throws {
        for name in ["approve","pressure_scroll","confirm_return"] {
            for source in ["r2","r1","square"] {
                for fault in ["none","pair","device","session"] {
                    var t=UsageTracker();_=t.install([],now:0)
                    var events=t.observe([source],now:1)
                    events += t.observe([],now:2,outputs:[.configured(source,.return,nil)])
                    for i in events.indices where events[i].executed {events[i].action=name}
                    let i=try XCTUnwrap(events.firstIndex {$0.event=="action"})
                    switch fault {
                    case "pair":events[i].pair_id="wrong"
                    case "device":events[i].device_id="wrong"
                    case "session":break // Writer owns the session field; corrupt actual sealed bytes below.
                    default:break
                    }
                    let url=try UsageFixture.directory().appendingPathComponent("sources.jsonl")
                    let writer=try UsageWriter.open(url:url);XCTAssertTrue(writer.submit(events));UsageFixture.finish(writer)
                    if fault=="session" {
                        var lines=try String(contentsOf:url,encoding:.utf8).split(separator:"\n").map(String.init)
                        var raw=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(lines[i].utf8)) as? [String:Any])
                        raw["session_id"]="wrong"
                        lines[i]=String(decoding:try JSONSerialization.data(withJSONObject:raw,options:.sortedKeys),as:UTF8.self)
                        try Data((lines.joined(separator:"\n")+"\n").utf8).write(to:url)
                    }
                    let r=UsageReport.read(url:url)
                    let valid=fault=="none" && source==(name=="pressure_scroll" ? "r1":"r2")
                    XCTAssertEqual(r.complete,valid,"\(name) \(source) \(fault): \(r.text)")
                    if !valid {XCTAssertTrue(r.rows.allSatisfy {$0.actionCounts.isEmpty})}
                }
            }
        }
    }
    func testSuccessfulActionAndReleaseCountOncePerPhysicalAndChordPair() throws {
        var t=UsageTracker();_=t.install([],now:0)
        var events=t.observe(["l1"],context:.init(layer:"macro"),now:1)
        events += t.observe(["l1","r2"],context:.init(layer:"macro"),now:1.1,r2:0.6)
        let token=PressureInteraction.Token(connection:UUID(),generation:1,arm:1)
        events += t.observe(["l1","r2"],context:.init(layer:"macro"),now:1.2,outputs:[.confirmReturn(token)],r2:0.95)
        // Historical chord actions are accepted by the reader, independently of
        // the current producer (which associates output only to the physical pair).
        let chord=try XCTUnwrap(events.first {$0.kind=="chord" && $0.phase=="begin"})
        var action=try XCTUnwrap(events.first {$0.event=="action"})
        action.kind="chord";action.input="l1+r2";action.pair_id=chord.pair_id
        events.append(action)
        var releases=t.observe([],now:2)
        for i in releases.indices where releases[i].kind=="chord" {releases[i].executed=true;releases[i].action="confirm_return"}
        events += releases
        let url=try UsageFixture.directory().appendingPathComponent("chords.jsonl")
        let writer=try UsageWriter.open(url:url);XCTAssertTrue(writer.submit(events));UsageFixture.finish(writer)
        let r=UsageReport.read(url:url);XCTAssertTrue(r.complete,r.text)
        for kind in ["physical","chord"] {
            let row=try XCTUnwrap(r.rows.first {$0.kind==kind && $0.input==(kind=="physical" ? "r2":"l1+r2")})
            XCTAssertEqual(row.actionCounts,["confirm_return":1]);XCTAssertEqual(row.count,1);XCTAssertEqual(row.executed,1)
        }
    }
    func testFixedOriginalSchemaOneBytesKeepOldStatistics() throws {
        // Original a83ff38 Writer bytes, captured before D implementation. Not re-encoded.
        let raw = #"""
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"press","executed":false,"hold_ms":null,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-1","phase":"begin","reason":"","schema_version":1,"seq":1,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"release","executed":false,"hold_ms":0,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-1","phase":"end","reason":"","schema_version":1,"seq":2,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"press","executed":false,"hold_ms":null,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-2","phase":"begin","reason":"","schema_version":1,"seq":3,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"release","executed":false,"hold_ms":29,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-2","phase":"end","reason":"","schema_version":1,"seq":4,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"press","executed":false,"hold_ms":null,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-3","phase":"begin","reason":"","schema_version":1,"seq":5,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"release","executed":false,"hold_ms":30,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-3","phase":"end","reason":"","schema_version":1,"seq":6,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"press","executed":false,"hold_ms":null,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-4","phase":"begin","reason":"","schema_version":1,"seq":7,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
{"action":"","app":"","app_source":"notification_cache","cancelled":false,"device_id":"1","enabled":true,"event":"release","executed":false,"hold_ms":31,"input":"cross","kind":"physical","layer":"base","pair_id":"7BA54067-EE7B-44B4-B144-FD55792AFFEB-4","phase":"end","reason":"","schema_version":1,"seq":8,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sticks_enabled":true,"ts":0}
"""# + "\n"
        let metadata = #"{"count":8,"end":3111,"schema_version":1,"session_id":"D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9","sha256":"9c697d82b0d61fdaeefea0a81ac81762681274cf454d5fc3956bdc0c3565e3f8","start":0,"status":"complete"}"#
        let url=try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        try Data(raw.utf8).write(to:url)
        let directory=UsageWriter.metadataDirectory(for:url)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try Data(metadata.utf8).write(to:directory.appendingPathComponent("D34DB889-D4BB-43A4-8FE1-C7BF199E9DB9.json"))
        let r=UsageReport.read(url:url)
        XCTAssertTrue(r.complete,r.text); XCTAssertEqual(r.exitCode,0)
        XCTAssertTrue(r.commandCounts.isEmpty)
        let row=try XCTUnwrap(r.rows.first)
        XCTAssertEqual(r.rows.count,1); XCTAssertEqual(row.count,4); XCTAssertEqual(row.completeSamples,4)
        XCTAssertEqual(row.shortSamples,2); XCTAssertEqual(row.executed,0)
        XCTAssertEqual(row.totalMS / 4,22.5); XCTAssertTrue(r.text.contains("50.00%(4)"))
    }

    func testCommandCountsRequireStrictValidAssociationAndCompleteIntegrity() throws {
        let id=String(repeating:"a",count:64)
        var t=UsageTracker(); _=t.install([],now:0)
        var events=t.observe(["cross"],now:1)
        events += t.commandInserted(id,now:1.1,ts:0)
        events += t.observe([],now:2)
        for scenario in ["valid","missing_id","bad_id","duplicate","wrong_input","wrong_device","wrong_pair","press","release_id","old_action_id","cancelled","not_executed"] {
            var chain=events
            switch scenario {
            case "missing_id":chain[1].command_id=nil
            case "bad_id":chain[1].command_id=String(repeating:"Z",count:64)
            case "duplicate":chain.insert(chain[1],at:2)
            case "wrong_input":chain[1].input="circle"
            case "wrong_device":chain[1].device_id="other"
            case "wrong_pair":chain[1].pair_id="other"
            case "press":chain[0].command_id=id;chain[0].action="command_insert";chain[0].executed=true
            case "release_id":chain[2].command_id=String(repeating:"b",count:64)
            case "old_action_id":chain[1].action="mouse_left"
            case "cancelled":chain[1].cancelled=true
            case "not_executed":chain[1].executed=false
            default:break
            }
            let url=try UsageFixture.directory().appendingPathComponent("usage.jsonl")
            let writer=try UsageWriter.open(url:url); XCTAssertTrue(writer.submit(chain)); UsageFixture.finish(writer)
            let r=UsageReport.read(url:url)
            XCTAssertEqual(r.complete,scenario=="valid",scenario+" "+r.text)
            XCTAssertEqual(r.commandCounts,scenario=="valid" ? [id:1]:[:],scenario)
            if scenario=="valid" { XCTAssertEqual(r.rows.first?.count,1); XCTAssertEqual(r.rows.first?.executed,1) }
        }
    }
    func testStrictProxyBoundaryDenominatorAndObservedLowFrequency() throws {
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        let writer = try UsageWriter.open(url: url)
        XCTAssertTrue(writer.submit(UsageFixture.events([0, 29, 30, 31])))
        UsageFixture.finish(writer)
        let result = UsageReport.read(url: url)
        XCTAssertTrue(result.complete)
        let row = try XCTUnwrap(result.rows.first)
        XCTAssertEqual(row.count, 4)
        XCTAssertEqual(row.completeSamples, 4)
        XCTAssertEqual(row.shortSamples, 2)
        XCTAssertTrue(result.text.contains("疑似误触率"))
        XCTAssertTrue(result.text.contains("不能判断真实意图"))
        XCTAssertTrue(result.text.contains("低频"))
        XCTAssertFalse(result.text.contains("triangle"))
        XCTAssertEqual(UsageReport.read(url: url, shortMS: 0).rows.first?.shortSamples, 0)
        XCTAssertFalse(UsageReport.read(url: url, lowCount: 0).text.contains("[低频]"))
    }

    func testCancellationExcludedAndNoValidSampleIsNA() throws {
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        let writer = try UsageWriter.open(url: url)
        XCTAssertTrue(writer.submit(UsageFixture.events([10], cancelled: true)))
        UsageFixture.finish(writer)
        let result = UsageReport.read(url: url)
        XCTAssertTrue(result.complete)
        XCTAssertEqual(result.rows.first?.count, 1)
        XCTAssertEqual(result.rows.first?.cancelled, 1)
        XCTAssertEqual(result.rows.first?.completeSamples, 0)
        XCTAssertTrue(result.text.contains("N/A"))
    }

    func testIndependentTablesAndBeginContextWithLateAction() throws {
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        var tracker = UsageTracker()
        var events = tracker.observe(["l1"], context: .init(layer: "macro", app: "A"), now: 0)
        events += tracker.observe(["l1", "cross"], context: .init(layer: "macro", app: "A"), now: 1)
        events += tracker.observe([], context: .init(app: "B"), now: 1.125)
        let writer = try UsageWriter.open(url: url)
        XCTAssertTrue(writer.submit(events))
        UsageFixture.finish(writer)
        let result = UsageReport.read(url: url)
        XCTAssertTrue(result.complete)
        XCTAssertEqual(result.rows.filter { $0.kind == "physical" }.reduce(0) { $0 + $1.count }, 2)
        XCTAssertEqual(result.rows.filter { $0.kind == "chord" }.reduce(0) { $0 + $1.count }, 1)
        XCTAssertTrue(result.rows.allSatisfy { $0.app == "A" && $0.layer == "macro" })
        XCTAssertTrue(result.text.contains("未执行"))
    }

    func testMissingMetadataCorruptionAndTruncationNeverPass() throws {
        for scenario in ["metadata", "log", "bytes", "tail"] {
            let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
            let writer = try UsageWriter.open(url: url)
            XCTAssertTrue(writer.submit(UsageFixture.events([50])))
            UsageFixture.finish(writer)
            XCTAssertTrue(UsageReport.read(url: url).complete)
            switch scenario {
            case "metadata": try FileManager.default.removeItem(at: UsageWriter.metadataDirectory(for: url))
            case "log": try FileManager.default.removeItem(at: url)
            case "bytes": try Data("{}\n".utf8).write(to: url)
            default:
                let handle = try FileHandle(forWritingTo: url)
                try handle.truncate(atOffset: 3)
                try handle.close()
            }
            XCTAssertFalse(UsageReport.read(url: url).complete, scenario)
            XCTAssertEqual(UsageReport.read(url: url).exitCode, 2)
        }
    }

    func testOptionsRejectInvalidThresholdsAndKeepReportDefaults() throws {
        let options = try UsageOptions.parse(["--usage-report"])
        XCTAssertTrue(options.report)
        XCTAssertEqual(options.shortMS, 30)
        XCTAssertEqual(options.lowCount, 5)
        for args in [["--usage-short-ms"], ["--usage-low-count", "-1"],
                     ["--usage-short-ms", "x"], ["--usage-log"]] {
            XCTAssertThrowsError(try UsageOptions.parse(args))
        }
        let custom = try UsageOptions.parse(["--usage-short-ms", "0", "--usage-low-count", "0", "--usage-no-app"])
        XCTAssertEqual(custom.shortMS, 0)
        XCTAssertEqual(custom.lowCount, 0)
        XCTAssertTrue(custom.noApp)
    }

    func testFiveUsesAreNotLowFrequencyAndLateActionAppearsOnce() throws {
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        var tracker = UsageTracker()
        var events = UsageFixture.events([1, 2, 3, 4, 5])
        events += tracker.observe(["l1"], now: 0)
        events += tracker.observe([], now: 0.125)
        events += tracker.observe([], now: 0.125, outputs: [.key(.window)])
        let writer = try UsageWriter.open(url: url)
        XCTAssertTrue(writer.submit(events))
        UsageFixture.finish(writer)
        let report = UsageReport.read(url: url)
        XCTAssertTrue(report.complete)
        XCTAssertEqual(report.rows.first { $0.input == "cross" }?.count, 5)
        XCTAssertEqual(report.rows.first { $0.input == "l1" }?.executed, 1)
        let crossLine = report.text.split(separator: "\n").first { $0.contains("cross") }
        XCTAssertFalse(crossLine?.contains("[低频]") ?? true)
    }
}

final class ContendedUsageWriterTests: XCTestCase {
    /// Under load the producer can find the worker holding the lock; that used to stop the log for the session
    /// (ConfiguredUsageTests failed now and then in a full run). The events wait and go on in order.
    func testABusyLockKeepsTheEventsInOrder() throws {
        let dir=try UsageFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("contended.jsonl"),writer=try UsageWriter.open(url:path)
        let first=UsageFixture.events([0,1]),second=UsageFixture.events([2,3]),third=UsageFixture.events([4,5])
        XCTAssertTrue(writer.submit(first))
        writer.whileLocked { XCTAssertTrue(writer.submit(second), "kept, not refused") }
        XCTAssertTrue(writer.submit(third))
        writer.whileLocked { XCTAssertTrue(writer.submit(UsageFixture.events([6]))) }   // still waiting at finish
        UsageFixture.finish(writer)
        let report=UsageReport.read(url:path);XCTAssertTrue(report.complete,report.text)
        let lines=try String(contentsOf:path,encoding:.utf8).split(separator:"\n")
        XCTAssertEqual(lines.count,first.count+second.count+third.count+UsageFixture.events([6]).count)
    }
    func testABusyLockStillHasALimit() throws {
        let dir=try UsageFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let writer=try UsageWriter.open(url:dir.appendingPathComponent("full.jsonl"),capacity:3)
        writer.whileLocked { XCTAssertFalse(writer.submit(UsageFixture.events([0,1,2,3])), "more than the capacity is refused") }
        XCTAssertFalse(writer.submit(UsageFixture.events([5])), "and the log stays stopped")
    }
}
final class ConfiguredUsageTests: XCTestCase {
    func testActualSourceAndZoomNamesRoundTrip() throws {
        let dir=try UsageFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("configured.jsonl"),writer=try UsageWriter.open(url:path)
        var t=UsageTracker();_=t.install([],now:0)
        let cases:[(String,Configuration.Action,String)] = [("create",.copy,"macro_copy"),("options",.zoomIn,"macro_zoom_in"),("square",.zoomOut,"macro_zoom_out"),("cross",.cmd_tab,"cmd_tab"),("up",.shift_return,"shift_return"),("square",.return,"return")]
        for (i,item) in cases.enumerated() {
            let (source,action,name)=item,now=Double(i)*2+1
            XCTAssertTrue(writer.submit(t.observe([source],now:now)))
            let result=t.observe([],now:now+0.1,outputs:[.configured(source,action,nil)])
            XCTAssertEqual(result.filter {$0.event == "action"}.map(\.action),[name])
            XCTAssertEqual(result.filter {$0.event == "action"}.map(\.input),[source])
            XCTAssertTrue(writer.submit(result))
        }
        UsageFixture.finish(writer)
        let report=UsageReport.read(url:path);XCTAssertTrue(report.complete,report.text)
    }
}

final class HIDStatsTests:XCTestCase {
    func testOptionsRejectNonfiniteNonpositiveOrMissingOnceDuration() throws {
        XCTAssertEqual(try HIDStats.Options.parse([]),.off)
        XCTAssertEqual(try HIDStats.Options.parse(["--hid-stats"]),.continuous)
        XCTAssertEqual(try HIDStats.Options.parse(["--hid-stats-once","2"]),.once(2))
        for value in [[],["0"],["-1"],["nan"],["inf"],["bad"]] {
            XCTAssertThrowsError(try HIDStats.Options.parse(["--hid-stats-once"]+value))
        }
    }
    func testDisabledStatsScheduleNothingAndNeverProduceOutput() {
        var scheduled=0,output:[String]=[]
        let scheduler=ConnectionScheduler(now:{0},schedule:{_,_,_ in scheduled += 1;return {}})
        let stats=HIDStats(options:.off,scheduler:scheduler,emit:{output.append($0)})
        stats.start();stats.record(input:1);stats.record(write:1,ok:false);stats.stop()
        XCTAssertEqual(scheduled,0);XCTAssertTrue(output.isEmpty);XCTAssertFalse(stats.collecting)
    }
    func testOneShotSummarizesEntireInputCallbackAndCancelsAllProbes() {
        var time=0.0,jobs:[()->Void]=[],active=Set<Int>(),output:[String]=[]
        let scheduler=ConnectionScheduler(now:{time},schedule:{_,interval,job in
            let i=jobs.count;active.insert(i)
            jobs.append({if interval == nil {active.remove(i)};job()})
            return {active.remove(i)}
        })
        let stats=HIDStats(options:.once(1),scheduler:scheduler,emit:{output.append($0)})
        stats.start();stats.start()
        XCTAssertEqual(jobs.count,2)
        stats.record(input:0.002);stats.record(input:0.020);stats.record(write:0.006,ok:false)
        time=0.050;jobs[0]();time=1;jobs[1]()
        XCTAssertEqual(output.count,1)
        XCTAssertTrue(output[0].contains("输入回调 2次"));XCTAssertTrue(output[0].contains("HID写入 1次 失败1"))
        XCTAssertTrue(output[0].contains("最大20.0ms"));XCTAssertTrue(output[0].contains("最大40.0ms"))
        XCTAssertTrue(active.isEmpty);XCTAssertFalse(stats.collecting)
        stats.record(input:10);jobs[0]();jobs[1]();stats.start()
        XCTAssertEqual(output.count,1);XCTAssertEqual(jobs.count,2)
    }
}
