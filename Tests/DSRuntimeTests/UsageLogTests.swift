import Foundation
import DSBase
import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting
#if os(Windows)
import WinSDK
#endif

/// What the tests of the log need: a folder, a writer finished in time, events of given press lengths.
enum UsageFixture {
    static func directory() throws -> URL {
        let url = URL(fileURLWithPath: Paths.currentFolder)
            .appendingPathComponent(".build/usage-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func finish(_ writer: UsageWriter, file: StaticString = #filePath, line: UInt = #line) {
        let done = XCTestExpectation(description: "writer finished")
        writer.finish { _ in done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 10), .completed, file: file, line: line)
    }
    static func events(_ times: [Double], cancelled: Bool = false) -> [UsageEvent] {
        var tracker = UsageTracker()
        var events: [UsageEvent] = []
        var now = 0.0
        for duration in times {
            events += tracker.observe(["cross"], now: now)
            now += duration / 1000
            if cancelled { events += tracker.cancel(reason: "disconnect", now: now) }
            else { events += tracker.observe([], now: now) }
            now += 1
        }
        return events
    }
}

final class OptionsUsageTests:XCTestCase {
    func testLateReleaseActionAndCancellationKeepPhysicalPairing() {
        let f=OptionsCoordinatorFixture()
        f.receive(.init(buttons:[.options]),at:0);f.receive(.init(),at:0.1)
        f.receive(.init(buttons:[.options]),at:1);f.fire(1,at:1.4);f.receive(.init(),at:2)
        f.receive(.init(buttons:[.options]),at:3);f.available=false;f.fire(2,at:3.4)
        f.available=true;f.receive(.init(),at:4)
        let actions=f.log.filter{$0.event == "action" && $0.executed}
        XCTAssertEqual(actions.map(\.action),["tab","escape"])
        XCTAssertTrue(actions.allSatisfy{$0.input == "options"})
        for action in actions {
            XCTAssertTrue(f.log.contains{$0.event == "press" && $0.pair_id == action.pair_id})
            XCTAssertTrue(f.log.contains{$0.event == "release" && $0.pair_id == action.pair_id})
        }
        f.coordinator.end(at:5)
    }
}

final class UsageLogTests: XCTestCase {
    func testOptionalBudgetRejectsWholeRecordAndKeepsIncompleteGuard() throws {
        for limit:UInt64 in [0,1,512] {
            let directory=try UsageFixture.directory().resolvingSymlinksInPath()
            defer {try? FileManager.default.removeItem(at:directory)}
            let url=directory.appendingPathComponent("budget.jsonl")
            let writer=try UsageWriter.open(url:url,budget:.init(dataBytes:limit))
            var event=try XCTUnwrap(UsageFixture.events([100]).first)
            event.reason=String(repeating:"x",count:4096)
            XCTAssertTrue(writer.submit([event]))
            let done=expectation(description:"budget finish")
            writer.finish {complete in XCTAssertFalse(complete);done.fulfill()}
            wait(for:[done],timeout:10)
            XCTAssertEqual(try Data(contentsOf:url),Data(),"oversized record must not be partially written")
            XCTAssertTrue(FileManager.default.fileExists(atPath:UsageWriter.metadataDirectory(for:url)
                .appendingPathComponent(writer.sessionID+".open").path))
            let report=UsageReport.read(url:url)
            XCTAssertFalse(report.complete);XCTAssertEqual(report.exitCode,2)
        }
    }
    func testBudgetExactRecordBoundaryAndExistingHistoryArePreserved() throws {
        let directory=try UsageFixture.directory().resolvingSymlinksInPath()
        defer {try? FileManager.default.removeItem(at:directory)}
        let url=directory.appendingPathComponent("budget.jsonl")
        var events=UsageFixture.events([100])
        for i in events.indices {events[i].session_id=String(repeating:"a",count:36);events[i].seq=i+1}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let size=try events.reduce(UInt64(0)) {$0+UInt64(try encoder.encode($1).count+1)}
        let writer=try UsageWriter.open(url:url,budget:.init(dataBytes:size))
        XCTAssertTrue(writer.submit(events));UsageFixture.finish(writer)
        let history=try Data(contentsOf:url)
        XCTAssertEqual(history.count,Int(size));XCTAssertTrue(UsageReport.read(url:url).complete)
        let metadata=UsageWriter.metadataDirectory(for:url)
        let before=try FileManager.default.contentsOfDirectory(at:metadata,includingPropertiesForKeys:nil)
            .reduce(into:[String:Data]()) {$0[$1.lastPathComponent]=try Data(contentsOf:$1)}
        XCTAssertThrowsError(try UsageWriter.open(url:url,budget:.init(dataBytes:size-1)))
        XCTAssertEqual(try Data(contentsOf:url),history)
        let after=try FileManager.default.contentsOfDirectory(at:metadata,includingPropertiesForKeys:nil)
            .reduce(into:[String:Data]()) {$0[$1.lastPathComponent]=try Data(contentsOf:$1)}
        XCTAssertEqual(before,after,"failed opening must not create session markers")
        let exhausted=try UsageWriter.open(url:url,budget:.init(dataBytes:size))
        XCTAssertTrue(exhausted.submit(events));UsageFixture.finish(exhausted)
        XCTAssertEqual(try Data(contentsOf:url),history)
        XCTAssertFalse(UsageReport.read(url:url).complete)
        let decoded=try JSONDecoder().decode(UsageEvent.self,from:try XCTUnwrap(history.split(separator:10).first).withUnsafeBytes {Data($0)})
        XCTAssertEqual(decoded.session_id,writer.sessionID)
    }
    func testMetadataBudgetReservesCommitSpaceWithoutChangingHistory() throws {
        for budget in [UsageWriter.Budget(dataBytes:100000,metadataBytes:8191),
                       .init(dataBytes:100000,metadataFiles:2)] {
            let directory=try UsageFixture.directory().resolvingSymlinksInPath()
            defer {try? FileManager.default.removeItem(at:directory)}
            let url=directory.appendingPathComponent("budget.jsonl")
            let writer=try UsageWriter.open(url:url)
            XCTAssertTrue(writer.submit(UsageFixture.events([100])));UsageFixture.finish(writer)
            let history=try Data(contentsOf:url),metadata=UsageWriter.metadataDirectory(for:url)
            let names=try FileManager.default.contentsOfDirectory(atPath:metadata.path)
            XCTAssertThrowsError(try UsageWriter.open(url:url,budget:budget))
            XCTAssertEqual(try Data(contentsOf:url),history)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:metadata.path),names)
            XCTAssertTrue(UsageReport.read(url:url).complete)
        }
        let directory=try UsageFixture.directory().resolvingSymlinksInPath()
        defer {try? FileManager.default.removeItem(at:directory)}
        let url=directory.appendingPathComponent("budget.jsonl")
        let writer=try UsageWriter.open(url:url,budget:.init(dataBytes:100000,metadataBytes:8192,metadataFiles:3))
        XCTAssertTrue(writer.submit(UsageFixture.events([100])));UsageFixture.finish(writer)
        XCTAssertTrue(UsageReport.read(url:url).complete,"reserved space must permit final sealing")
    }
    func testNewActionsUsePhysicalNamesAndSurviveWriterReportRoundTrip() throws {
        let cases:[(String,DesktopInput.Output,String)] = [
            ("r1",.symbol(.slash),"symbol_slash"),("r2",.symbol(.at),"symbol_at"),
            ("circle",.shortcut(.cut),"macro_cut"),("triangle",.shortcut(.undo),"macro_undo"),
            ("create",.shortcut(.selectAll),"macro_select_all"),("options",.shortcut(.save),"macro_save"),
            ("l3",.shortcut(.redo),"macro_redo"),("r1",.switcher(.begin),"app_switch_begin"),
            ("left",.switcher(.left),"app_switch_left"),("right",.switcher(.right),"app_switch_right"),
            ("circle",.switcher(.cancel),"app_switch_cancel"),("r1",.key(.app),"cmd_tab"),("square",.key(.lineBreak),"shift_return")]
        let dir=try UsageFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("usage.jsonl"),writer=try UsageWriter.open(url:path)
        var t=UsageTracker();_=t.install([],now:0)
        var records:[UsageEvent]=[]
        for (i,item) in cases.enumerated() {
            let (button,output,action)=item,now=Double(i)*2
            records += t.observe([button],now:now)
            let success=t.observe([],now:now+0.1,outputs:[output])
            XCTAssertEqual(success.filter{$0.event=="action"}.map(\.action),[action])
            XCTAssertEqual(success.filter{$0.event=="action"}.map(\.input),[button])
            records += success
        }
        // One workload batch tests byte round-tripping without racing the writer's
        // deliberate nonblocking producer/worker contention policy.
        XCTAssertTrue(writer.submit(records))
        UsageFixture.finish(writer)
        let report=UsageReport.read(url:path);XCTAssertTrue(report.complete,report.text)
    }
    func testCommandAssociationRequiresCurrentCrossAndExactTicketAndValidID() {
        let id=String(repeating:"a",count:64)
        var t=UsageTracker(); _=t.install([],now:0)
        XCTAssertTrue(t.commandInserted(id,now:0,ts:0).isEmpty)
        _=t.observe(["cross"],now:1)
        let ticket=t.commandTicket()
        XCTAssertNotNil(ticket)
        for bad in ["",String(repeating:"A",count:64),String(repeating:"g",count:64),String(repeating:"a",count:63)] {
            XCTAssertTrue(t.commandInserted(bad,now:1,ts:0).isEmpty)
        }
        XCTAssertTrue(t.commandInserted(id,pairID:"wrong",now:1,ts:0).isEmpty)
        let success=t.commandInserted(id,pairID:ticket,now:1,ts:0)
        XCTAssertEqual(success.count,1); XCTAssertEqual(success.first?.command_id,id)
        XCTAssertEqual(success.first?.action,"command_insert")
        XCTAssertTrue(t.commandInserted(id,now:1,ts:0).isEmpty)
        let release=t.observe([],now:2)
        XCTAssertEqual(release.first?.command_id,id)
        XCTAssertTrue(t.commandInserted(id,now:3,ts:0).isEmpty)
        _=t.observe(["cross"],now:4); _=t.cancel(reason:"replacement",now:5)
        _=t.install([],now:6); _=t.observe(["cross"],now:7)
        XCTAssertTrue(t.commandInserted(id,pairID:ticket,now:7,ts:0).isEmpty)
    }
    func testScheduledSoftwareWorkload() throws {
        guard ProcessInfo.processInfo.environment["USAGE_PERFORMANCE"] == "1" else { throw XCTSkip("opt-in supporting observation") }
        for mode in ["base", "idle", "logging", "blocked-write"] {
            let path = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
            let release = DispatchSemaphore(value: 0)
            var io = UsageFileIO.live
            var first = true
            if mode == "blocked-write" {
                io.write = { fd, data, count in
                    if first { first = false; _ = release.wait(timeout: .now() + 10) }
                    return Files.systemWrite(fd, data, count)
                }
            }
            let writer: UsageWriter? = mode == "base" ? nil : try UsageWriter.open(url: path, capacity: mode == "blocked-write" ? 16 : 4096, io: io)
            let done = expectation(description: mode)
            var session = DesktopSession()
            var tracker = UsageTracker()
            var count = 0
            var durations: [Double] = []
            var stopped = false
            var stopTick: Int? = nil
            let start = ProcessInfo.processInfo.systemUptime
            _ = session.begin(.init(), at: start)
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now(), repeating: 1.0 / 120.0)
            timer.setEventHandler {
                let time = ProcessInfo.processInfo.systemUptime
                let pressed = (count / 6) % 2 == 0
                let input = DesktopInput.Snapshot(buttons: pressed ? [.cross] : [], leftX: 1, rightY: 1)
                let outputs = session.receive(input, cause: .tick, at: time, generation: session.generation)
                if let writer, !stopped {
                    let events = tracker.observe(mode == "idle" ? [] : pressed ? ["cross"] : [], now: time, outputs: mode == "idle" ? [] : outputs)
                    if !writer.submit(events) { stopped = true; stopTick = count }
                }
                durations.append((ProcessInfo.processInfo.systemUptime - time) * 1_000_000)
                count += 1
                if count == 240 { timer.cancel(); done.fulfill() }
            }
            timer.resume()
            wait(for: [done], timeout: 8)
            release.signal()
            if let writer { UsageFixture.finish(writer) }
            let sorted = durations.sorted()
            let report = writer == nil ? nil : UsageReport.read(url: path)
            let result: [String: Any] = ["mode":mode,"samples":count,"elapsed_seconds":ProcessInfo.processInfo.systemUptime-start,
                "median_us":sorted[sorted.count/2],"p95_us":sorted[sorted.count*95/100],"max_us":sorted.last ?? 0,
                "stopped_at_tick":stopTick as Any? ?? NSNull(),"report_complete":report?.complete as Any? ?? NSNull(),"raw_log":path.path]
            let data = try JSONSerialization.data(withJSONObject: result,options:[.sortedKeys])
            print("USAGE_OBSERVATION " + String(decoding:data,as:UTF8.self))
        }
    }

    /// Where the open file or folder stands; empty when the system does not say.
    private static func openedPath(_ fd: Int32) -> String {
        #if os(Windows)
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        guard GetFinalPathNameByHandleW(HANDLE(bitPattern: _get_osfhandle(fd)), &buffer, DWORD(buffer.count), 0) > 0 else { return "" }
        return String(decodingCString: buffer, as: UTF16.self).replacingOccurrences(of: #"\\?\"#, with: "").replacingOccurrences(of: #"\"#, with: "/")
        #else
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(fd, F_GETPATH, &buffer) == 0 ? String(cString: buffer) : ""
        #endif
    }

    func testSealingFailuresReachIndependentMetadataAndDirectoryBoundaries() throws {
        for target in ["replace", "manifest-sync", "directory-sync", "parent-sync"] {
            let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
            let directory = UsageWriter.metadataDirectory(for: url)
            var armed = false
            var reached = false
            var io = UsageFileIO.live
            io.replace = { data, path in
                if armed, target == "replace" {
                    reached = true
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
                }
                try data.write(to: path, options: .atomic)
            }
            io.sync = { fd in
                let path = Self.openedPath(fd)
                let matches = target == "manifest-sync" && path.hasSuffix(".json")
                    || target == "directory-sync" && path == directory.path
                    || target == "parent-sync" && path == url.deletingLastPathComponent().path
                if armed, matches { reached = true; errno = EIO; return -1 }
                return Files.systemSync(fd)
            }
            let writer = try UsageWriter.open(url: url, io: io)
            XCTAssertTrue(writer.submit(UsageFixture.events([125])))
            armed = true
            UsageFixture.finish(writer)
            XCTAssertTrue(reached, "fault boundary not reached: \(target)")
            XCTAssertFalse(UsageReport.read(url: url).complete, target)
            XCTAssertEqual(UsageReport.read(url: url).exitCode, 2, target)
            let guardURL = directory.appendingPathComponent(writer.sessionID + ".open")
            XCTAssertTrue(FileManager.default.fileExists(atPath: guardURL.path), target)
        }
    }

    func testDiscreteEdgesAreIdempotentForEveryInputAndCallbackOrder() {
        for input in UsageTracker.inputs {
            for order in [0, 1, 2] {
                var tracker = UsageTracker()
                var events: [UsageEvent] = []
                for _ in 0...order { events += tracker.observe([input], now: 0) }
                events += tracker.observe([input], now: 0.1)
                for _ in 0...order { events += tracker.observe([], now: 0.125) }
                XCTAssertEqual(events.filter { $0.event == "press" }.count, 1, input)
                let end = events.filter { $0.event == "release" }
                XCTAssertEqual(end.count, 1, input)
                XCTAssertEqual(end.first?.hold_ms, 125, input)
                XCTAssertEqual(end.first?.pair_id, events.first?.pair_id)
            }
        }
    }

    func testActionsAfterReleaseAndRepeatedOutputsKeepOriginalPair() {
        for (input, output): (String, DesktopInput.Output) in [
            ("l1", .key(.window)), ("l3", .mouse(.center, true))
        ] {
            for releaseFirst in [true, false] {
                var tracker = UsageTracker()
                let begin = tracker.observe([input], now: 0)
                var events = begin
                if releaseFirst { events += tracker.observe([], now: 0.1) }
                events += tracker.observe([], now: 0.1, outputs: [output])
                events += tracker.observe([], now: 0.1, outputs: [output])
                XCTAssertEqual(events.filter { $0.event == "press" }.count, 1)
                XCTAssertEqual(events.filter { $0.event == "release" }.count, 1)
                let actions = events.filter { $0.event == "action" }
                XCTAssertEqual(actions.count, 1)
                XCTAssertEqual(actions.first?.pair_id, begin.first?.pair_id)
                XCTAssertEqual(actions.first?.executed, true)
            }
        }
    }

    func testReservedChordsEndNaturallyBeforeSameStepLayerExit() {
        do {
            let layer = "macro", modifier = "l1"
            var tracker = UsageTracker()
            _ = tracker.observe([modifier], context: .init(layer: layer), now: 0)
            let begin = tracker.observe([modifier, "cross"], context: .init(layer: layer), now: 1)
            let end = tracker.observe([], context: .init(), now: 1.125,
                                      outputs: [.layer(.macro, .base)])
            let chord = begin.first { $0.kind == "chord" && $0.phase == "begin" }
            XCTAssertNotNil(chord)
            let release = end.first { $0.pair_id == chord?.pair_id }
            XCTAssertEqual(release?.cancelled, false)
            XCTAssertEqual(release?.hold_ms, 125)
            XCTAssertEqual(chord?.executed, false)
            XCTAssertEqual(chord?.action, "none")
        }
    }

    func testLayerCancellationDoesNotTruncatePhysicalHoldAndContextIsImmutable() {
        var tracker = UsageTracker()
        _ = tracker.observe(["l1"], context: .init(layer: "macro", app: "A"), now: 0)
        let start = tracker.observe(["l1", "cross"], context: .init(layer: "macro", app: "A"), now: 1)
        let changed = tracker.observe(["l1", "cross"], context: .init(layer: "base", app: "B"), now: 2)
        XCTAssertEqual(changed.filter { $0.kind == "chord" && $0.cancelled }.count, 1)
        XCTAssertFalse(changed.contains { $0.event == "release" && $0.input == "cross" })
        let end = tracker.observe([], context: .init(app: "C"), now: 3)
        XCTAssertEqual(end.first { $0.event == "release" && $0.input == "cross" }?.hold_ms, 2000)
        XCTAssertEqual(start.first { $0.input == "cross" }?.app, "A")
        XCTAssertEqual(end.first { $0.input == "cross" }?.app, "C")
        XCTAssertTrue(tracker.cancel(reason: "disconnect", now: 4).isEmpty)
    }

    func testHeldBeforeLayerAndIllegalSameFingerDoNotInventChords() {
        var tracker = UsageTracker()
        _ = tracker.observe(["cross", "l1"], now: 0)
        let entered = tracker.observe(["cross", "l1"], context: .init(layer: "macro"), now: 1)
        XCTAssertFalse(entered.contains { $0.kind == "chord" })
        let illegal = tracker.observe(["cross", "l1", "l2"], context: .init(layer: "macro"), now: 2)
        XCTAssertFalse(illegal.contains { $0.kind == "chord" })
    }

    func testInitialHeldAndMultipleDevicesCancelWithoutFabricatingDuration() {
        var tracker = UsageTracker()
        let initial = tracker.install(["cross"], device: "a", now: 0)
        XCTAssertFalse(initial.contains { $0.event == "press" })
        let released = tracker.observe([], device: "a", now: 1)
        XCTAssertTrue(released.allSatisfy { $0.hold_ms == nil })
        let a = tracker.observe(["cross"], device: "a", now: 2)
        let b = tracker.observe(["cross"], device: "b", now: 2)
        XCTAssertNotEqual(a.first?.pair_id, b.first?.pair_id)
        let cancel = tracker.cancel(device: "a", reason: "disconnect", now: 3)
        XCTAssertTrue(cancel.allSatisfy { $0.cancelled && $0.hold_ms == nil })
        XCTAssertTrue(tracker.cancel(device: "a", reason: "disconnect", now: 4).isEmpty)
        XCTAssertEqual(tracker.observe([], device: "b", now: 5).first?.hold_ms, 3000)
    }

    func testSafetyChordsOnlyFollowActualTransitionsAndRearm() {
        var tracker = UsageTracker()
        _ = tracker.observe(["r3", "r2"], now: 0, r2: 1)
        let off = tracker.observe(["r3", "r2"], context: .init(layer: "disabled", enabled: false),
                                  now: 1, outputs: [.state(.init(enabled: false, layer: .disabled))], r2: 1)
        XCTAssertEqual(off.filter { $0.kind == "chord" && $0.phase == "begin" }.count, 1)
        XCTAssertFalse(tracker.observe(["r3", "r2"], context: .init(layer: "disabled", enabled: false),
                                      now: 2, r2: 1).contains { $0.kind == "chord" })
        let end = tracker.observe(["r3"], context: .init(layer: "disabled", enabled: false), now: 3, r2: 0)
        XCTAssertTrue(end.contains { $0.kind == "chord" && $0.phase == "end" && !$0.cancelled })
        let on = tracker.observe(["r3", "r2"], now: 4, outputs: [.state(.init())], r2: 1)
        XCTAssertEqual(on.filter { $0.kind == "chord" && $0.phase == "begin" }.count, 1)
    }

    func testRealWriterSealsAndIndependentMarkerSurvivesWriteFailure() throws {
        for fail in [false, true] {
            let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
            var io = UsageFileIO.live
            if fail { io.write = { _, _, _ in errno = ENOSPC; return -1 } }
            let writer = try UsageWriter.open(url: url, io: io)
            XCTAssertTrue(writer.submit(UsageFixture.events([29, 30])))
            UsageFixture.finish(writer)
            let report = UsageReport.read(url: url)
            XCTAssertEqual(report.complete, !fail)
            XCTAssertEqual(report.exitCode, fail ? 2 : 0)
            if !fail { XCTAssertEqual(report.rows.first?.count, 2) }
        }
    }

    func testShortWritesAreCompletedAndSyncFailureCannotSeal() throws {
        for failSync in [false, true] {
            let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
            var io = UsageFileIO.live
            io.write = { fd, bytes, size in Files.systemWrite(fd, bytes, min(size, 7)) }
            var syncShouldFail = false
            io.sync = { fd in
                if syncShouldFail { errno = EIO; return -1 }
                return Files.systemSync(fd)
            }
            let writer = try UsageWriter.open(url: url, io: io)
            syncShouldFail = failSync
            XCTAssertTrue(writer.submit(UsageFixture.events([125])))
            UsageFixture.finish(writer)
            XCTAssertEqual(UsageReport.read(url: url).complete, !failSync)
        }
    }

    func testQueueOverflowStopsAndSecondWriterCannotInterleave() throws {
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        let writer = try UsageWriter.open(url: url, capacity: 1)
        XCTAssertThrowsError(try UsageWriter.open(url: url))
        XCTAssertFalse(writer.submit(UsageFixture.events([10])))
        XCTAssertFalse(writer.submit([]))
        UsageFixture.finish(writer)
        XCTAssertFalse(UsageReport.read(url: url).complete)
    }

    func testActiveSessionIsIncompleteEvenWhenAllJSONLinesAreValid() throws {
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        let writer = try UsageWriter.open(url: url)
        XCTAssertFalse(UsageReport.read(url: url).complete)
        XCTAssertTrue(writer.submit(UsageFixture.events([100])))
        UsageFixture.finish(writer)
        XCTAssertTrue(UsageReport.read(url: url).complete)
    }

    /// The log names controls from the decoded frame: "options" is the Options button, "create" the Create one.
    func testUsageSnapshotNamesControlsFromTheDecodedFrame() throws {
        let pad = FakePad()
        pad.quietly { pad.buttonA.setValue(1); pad.buttonMenu.setValue(1); pad.buttonOptions.setValue(1); pad.rightTrigger.setValue(0.5) }
        let frame = try XCTUnwrap(PadFrame.decode(pad.report, voiceButton: "touchpad"))
        let sample = UsageSnapshot(frame)
        XCTAssertEqual(sample.buttons, ["cross", "options", "create"])
        XCTAssertEqual(sample.r2, 0.5, accuracy: 0.01)
        XCTAssertEqual(UsageSnapshot(nil), UsageSnapshot(nil))
    }

    func testAppNotificationSnapshotDoesNotChangeAfterCaptureOrWhenDisabled() {
        let watch: (@escaping (String?) -> Void) -> () -> Void = { _ in {} }
        let cache = UsageAppCache(enabled: true, initial: "A", watch: watch)
        let before = cache.context()
        cache.observe(bundleID: "B")
        XCTAssertEqual(before.app, "A")
        XCTAssertEqual(cache.context().app, "B")
        XCTAssertEqual(cache.context().appSource, "notification_cache")
        let disabled = UsageAppCache(enabled: false, initial: "PRIVATE", watch: watch)
        disabled.observe(bundleID: "SECRET")
        XCTAssertEqual(disabled.context().app, "")
        XCTAssertEqual(disabled.context().appSource, "disabled")
    }

    func testBlockedExternalWriteDoesNotBlockProducerAndOverflowStaysIncomplete() throws {
        let started = expectation(description: "write entered")
        let release = DispatchSemaphore(value: 0)
        let url = try UsageFixture.directory().appendingPathComponent("usage.jsonl")
        var io = UsageFileIO.live
        var first = true
        io.write = { fd, bytes, size in
            if first {
                first = false
                started.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
            return Files.systemWrite(fd, bytes, size)
        }
        let writer = try UsageWriter.open(url: url, capacity: 4, io: io)
        XCTAssertTrue(writer.submit(UsageFixture.events([10])))
        wait(for: [started], timeout: 3)
        // Writer is still blocked in an actual external boundary when these return.
        XCTAssertTrue(writer.submit(UsageFixture.events([10])))
        XCTAssertFalse(writer.submit(UsageFixture.events([10, 20, 30])))
        release.signal()
        UsageFixture.finish(writer)
        XCTAssertEqual(UsageReport.read(url: url).exitCode, 2)
    }


}
