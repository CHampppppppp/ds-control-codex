import DSBase
import DSConfig
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class ConfigurationStoreTests:XCTestCase {
    private let old=Data(#"{"schemaVersion":1,"parameters":{"cursorSpeed":2100},"slashText":"old"}"#.utf8)
    private var candidate:Configuration {ConfigFixture.value(#""parameters":{"scrollSpeed":2300},"atText":"new""#)}
    private func directory() throws -> URL {
        let url=try ConfigFixture.directory()
        return url
    }
    private func store(_ directory:URL,files:ConfigurationFileSystem = .init(trusting:Paths.currentFolder)) -> ConfigurationStore {
        ConfigurationStore(current:try! Configuration.validated(old),path:directory.appendingPathComponent("config.json").path,source:"file",files:files)
    }
    func testPreparationDoesNotPublishAndCommitPreservesExactBackup() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json")
        try old.write(to:path)
        let subject=store(dir),revision=subject.revision
        let prepared=try subject.prepare(candidate,over:.builtIn,actor:.ui).prepared
        XCTAssertEqual(try Data(contentsOf:path),old)
        XCTAssertEqual(subject.current,try Configuration.validated(old));XCTAssertEqual(subject.revision,revision)
        try prepared.verify();try prepared.commit()
        XCTAssertEqual(try Configuration.validated(Data(contentsOf:path)),candidate)
        XCTAssertEqual(try Data(contentsOf:dir.appendingPathComponent("config.json.bak")),old)
        // File preparation is deliberately not a running-control publication API.
        XCTAssertEqual(subject.current,try Configuration.validated(old));XCTAssertEqual(subject.revision,revision)
        XCTAssertThrowsError(try prepared.commit())
    }
    func testResetRemovesTargetAndAbsentTargetKeepsExistingBackup() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json"),backup=dir.appendingPathComponent("config.json.bak")
        try old.write(to:path)
        let subject=store(dir)
        try subject.prepare(.builtIn,over:.builtIn,reset:true,actor:.ui).prepared.commit()
        XCTAssertFalse(FileManager.default.fileExists(atPath:path.path))
        XCTAssertEqual(try Data(contentsOf:backup),old)
        try subject.prepare(.builtIn,over:.builtIn,reset:true,actor:.ui).prepared.commit()
        XCTAssertEqual(try Data(contentsOf:backup),old)
        try subject.prepare(.builtIn,over:.builtIn,actor:.ui).prepared.commit()
        let root=try JSONSerialization.jsonObject(with:Data(contentsOf:path)) as! [String:Any]
        XCTAssertEqual(Set(root.keys),["schemaVersion","writtenBy"],"nothing but the version and who saved it (AC-COVER B1)")
        XCTAssertEqual(try Data(contentsOf:backup),old)
    }
    func testAbandonedPreparationCleansOnlyItsTemporaryFiles() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json")
        try old.write(to:path)
        var prepared:ConfigurationStore.Prepared?=try store(dir).prepare(candidate,over:.builtIn,actor:.ui).prepared
        XCTAssertNotNil(prepared)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path).count,3)
        prepared=nil
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path),["config.json"])
        XCTAssertEqual(try Data(contentsOf:path),old)
    }
    private func apply(_ subject:ConfigurationStore,_ rig:ConnectionRig,data:Data?=nil,reset:Bool=false,
                       revision:ConfigurationStore.Revision?=nil) -> Result<Configuration,Error> {
        let done=expectation(description:"configuration operation completes")
        var result:Result<Configuration,Error>!
        let complete:(Result<Configuration,Error>)->Void = {result=$0;done.fulfill()}
        if reset {subject.reset(blocks:Set(ResetBlock.allCases),expectedRevision:revision ?? subject.revision,runtime:rig.runtime,completion:complete)}
        else {subject.apply(data ?? (try! candidate.encoded()),expectedRevision:revision ?? subject.revision,runtime:rig.runtime,completion:complete)}
        wait(for:[done],timeout:5)
        return result
    }
    func testApplyResetPublishDiskAndSharedProviderInSameOperation() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json")
        try old.write(to:path)
        let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
        Desk.control.coordinator.useConfiguration {subject.current};rig.connect()
        let coordinator=Desk.control.coordinator,keyboard=coordinator.keyboard,revision=subject.revision
        let changed=ConfigFixture.value(#""macros":{"copy":{"keyCodes":[59,12]}},"parameters":{"cursorSpeed":3100},"atText":"new""#)
        XCTAssertEqual(try apply(subject,rig,data:changed.encoded()).get(),changed)
        XCTAssertTrue(Desk.control.coordinator === coordinator);XCTAssertTrue(coordinator.keyboard === keyboard)
        XCTAssertEqual(subject.current,changed);XCTAssertEqual(coordinator.configuration,changed)
        XCTAssertEqual(Desk.session.configuration,changed);XCTAssertEqual(Desk.session.configuration.parameters.cursorSpeed,3100)
        XCTAssertEqual(subject.revision.counter,revision.counter+1);XCTAssertEqual(subject.revision.sessionID,revision.sessionID)
        XCTAssertEqual(try Configuration.validated(Data(contentsOf:path)),changed)
        // AC-COVER B1: the save records the build that wrote it.
        let written=try JSONSerialization.jsonObject(with:Data(contentsOf:path)) as? [String:Any]
        XCTAssertEqual(written?["writtenBy"] as? String,ConfigurationStore.writer)
        rig.events.removeAll();_ = keyboard.send(.copy)
        XCTAssertTrue(rig.events.contains {$0.type == .keyDown && $0.code==12 && $0.flags.contains(.control)})
        XCTAssertEqual(try apply(subject,rig,reset:true).get(),.shipped)
        XCTAssertEqual(subject.current,.shipped);XCTAssertEqual(Desk.session.configuration,.shipped)
        XCTAssertFalse(FileManager.default.fileExists(atPath:path.path));XCTAssertEqual(subject.revision.counter,revision.counter+2)
        XCTAssertEqual(try Configuration.validated(Data(contentsOf:dir.appendingPathComponent("config.json.bak"))),changed)
        XCTAssertTrue(rig.runtime.accepting)
    }
    func testReleaseFailuresKeepOldFileAndRetryOnlyCleanupUntilConfirmed() throws {
        for owner in ["mouse","command","key","fn","all"] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            let path=dir.appendingPathComponent("config.json")
            try old.write(to:path)
            let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
            Desk.control.coordinator.useConfiguration {subject.current};rig.connect()
            if owner=="fn" || owner=="all" {XCTAssertTrue(rig.runtime.startVoice());rig.clock.advance(0.03);rig.failFn=true}
            if owner=="command" || owner=="all" {_ = Desk.control.coordinator.keyboard.beginSwitch();rig.failKey=true}
            if owner=="key" {rig.failKey=true;_ = Desk.control.coordinator.keyboard.send(.copy)}
            if owner=="mouse" || owner=="all" {
                for button:MouseButton in [.left,.right,.middle] {XCTAssertTrue(Desk.control.pointer.button(button,down:true))}
                rig.failMouse=true
            }
            let boundary=rig.events.count,fnBoundary=rig.fn.count,revision=subject.revision
            XCTAssertThrowsError(try apply(subject,rig).get()) {XCTAssertEqual($0 as? ConfigurationStore.Failure,.releasePending,owner)}
            XCTAssertEqual(subject.phase,.cleanupPending);XCTAssertFalse(rig.runtime.accepting)
            XCTAssertEqual(subject.current,try Configuration.validated(old));XCTAssertEqual(subject.revision,revision)
            XCTAssertEqual(try Data(contentsOf:path),old)
            rig.clock.advance(3.1)
            XCTAssertFalse(rig.runtime.accepting);XCTAssertEqual(subject.phase,.cleanupPending)
            XCTAssertTrue(rig.events.dropFirst(boundary).allSatisfy {!KeyboardEventObservation.isDown($0)})
            XCTAssertTrue(rig.fn.dropFirst(fnBoundary).allSatisfy {!$0})
            if owner=="all" {XCTAssertGreaterThan(rig.mouseFaults,0);XCTAssertGreaterThan(rig.keyFaults,0);XCTAssertGreaterThan(rig.fnFaults,0)}
            rig.failKey=false;rig.failMouse=false;rig.failFn=false;rig.clock.advance(1)
            XCTAssertTrue(rig.runtime.accepting);XCTAssertEqual(subject.phase,.idle)
            XCTAssertTrue(Desk.control.mouseReady);XCTAssertTrue(Desk.control.coordinator.keyboard.ready);XCTAssertFalse(rig.voice.busy)
            XCTAssertEqual(subject.current,try Configuration.validated(old));XCTAssertEqual(subject.revision,revision)
            XCTAssertEqual(try Data(contentsOf:path),old) // Cleanup never silently retries the rejected candidate.
            XCTAssertEqual(try apply(subject,rig).get(),candidate)
        }
    }
    func testStaleInvalidAndBusyRequestsDoNotSuspendOrOverwrite() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        let path=dir.appendingPathComponent("config.json")
        try old.write(to:path)
        let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
        Desk.control.coordinator.useConfiguration {subject.current};rig.connect()
        let stale=ConfigurationStore.Revision(sessionID:"previous-process",counter:subject.revision.counter)
        for reset in [false,true] {
            XCTAssertThrowsError(try apply(subject,rig,reset:reset,revision:stale).get()) {XCTAssertEqual($0 as? ConfigurationStore.Failure,.stale)}
        }
        XCTAssertThrowsError(try apply(subject,rig,data:Data(#"{"schemaVersion":1,"atText":"invalid text"}"#.utf8)).get())
        XCTAssertEqual(rig.suspended,0);XCTAssertEqual(try Data(contentsOf:path),old)
        let done=expectation(description:"first apply")
        subject.apply(try candidate.encoded(),expectedRevision:subject.revision,runtime:rig.runtime) {_ in done.fulfill()}
        var second:Result<Configuration,Error>?
        subject.reset(blocks:Set(ResetBlock.allCases),expectedRevision:subject.revision,runtime:rig.runtime) {second=$0}
        XCTAssertThrowsError(try second!.get()) {XCTAssertEqual($0 as? ConfigurationStore.Failure,.busy)}
        wait(for:[done],timeout:5);XCTAssertEqual(subject.current,candidate)
    }
    func testReloadPreservesSwitchesAndRejectsOldCallbacks() throws {
        for enabled in [false,true] {for sticks in [false,true] {
            let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
            try old.write(to:dir.appendingPathComponent("config.json"))
            let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
            Desk.control.coordinator.useConfiguration {subject.current}
            Desk.session=DesktopSession(configuration:subject.current,enabled:enabled,sticksEnabled:sticks)
            rig.connect();let pad=rig.controller
            let oldInput=rig.hardware.inputHandlers[1]!.last!
            let oldTasks=rig.clock.jobs.map(\.action),oldGeneration=Desk.session.generation
            XCTAssertNoThrow(try apply(subject,rig).get())
            XCTAssertEqual(Desk.session.state.enabled,enabled);XCTAssertEqual(Desk.session.state.sticksEnabled,sticks)
            XCTAssertGreaterThan(Desk.session.generation,oldGeneration)
            let count=rig.events.count,fnCount=rig.fn.count
            pad.quietly {pad.buttonX.setValue(1)};oldInput(pad.report);pad.quietly {pad.buttonX.setValue(0)};oldTasks.forEach {$0()}
            XCTAssertEqual(rig.events.count,count);XCTAssertEqual(rig.fn.count,fnCount)
            rig.input(.init());rig.input(.init(buttons:[.square]))
            XCTAssertEqual(rig.events.dropFirst(count).contains {$0.type == .keyDown},enabled)
        }}
    }
    func testReloadRecoveryRequiresHeldInputsToReleaseAndSticksToCenter() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        try old.write(to:dir.appendingPathComponent("config.json"))
        let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
        Desk.control.coordinator.useConfiguration {subject.current};rig.connect()
        let pad=rig.controller
        pad.buttonA.setValue(1);pad.buttonX.setValue(1)
        pad.leftThumbstick.setValueForXAxis(1,yAxis:0);pad.rightThumbstick.setValueForXAxis(0,yAxis:1)
        XCTAssertNoThrow(try apply(subject,rig).get())
        let count=rig.events.count
        rig.input(.init(buttons:[.cross,.square],leftX:1,rightY:1),cause:.tick)
        rig.clock.now += 0.05;rig.input(.init(buttons:[.cross,.square],leftX:1,rightY:1),cause:.tick)
        XCTAssertFalse(rig.events.dropFirst(count).contains {$0.type == .leftMouseDown || $0.type == .keyDown || $0.type == .mouseMoved || $0.type == .scrollWheel})
        rig.input(.init());rig.clock.now += 0.05
        rig.input(.init(buttons:[.cross,.square],leftX:1,rightY:1),cause:.tick)
        XCTAssertTrue(rig.events.dropFirst(count).contains {$0.type == .leftMouseDown})
        XCTAssertTrue(rig.events.dropFirst(count).contains {$0.type == .keyDown})
        XCTAssertTrue(rig.events.dropFirst(count).contains {$0.type == .mouseMoved || $0.type == .leftMouseDragged})
    }
    func testLateDictationAutoReturnAndTouchCannotSurviveReload() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        try old.write(to:dir.appendingPathComponent("config.json"))
        let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
        Desk.control.coordinator.useConfiguration {subject.current};rig.connect()
        XCTAssertTrue(rig.runtime.startVoice());rig.clock.advance(0.03);rig.runtime.stopVoice();rig.clock.advance(0.031)
        let delayed=rig.clock.jobs.map(\.action),oldInput=rig.hardware.inputHandlers[1]!.last!
        XCTAssertNoThrow(try apply(subject,rig).get())
        let boundary=rig.events.count,fnBoundary=rig.fn.count
        delayed.forEach {$0()};oldInput(TouchSamples.report([(7,100,100)]));oldInput(TouchSamples.report([(7,200,100)]))
        XCTAssertEqual(rig.events.count,boundary);XCTAssertEqual(rig.fn.count,fnBoundary)
        let input=rig.hardware.inputHandlers[1]!.last!
        input(TouchSamples.report([(7,100,100)]));rig.clock.now += 0.01;input(TouchSamples.report([(7,200,100)]))
        XCTAssertEqual(rig.events.count,boundary)
        input(TouchSamples.report([]));rig.clock.now += 0.01
        input(TouchSamples.report([(8,100,100)]));rig.clock.now += 0.01;input(TouchSamples.report([(8,200,100)]))
        XCTAssertTrue(rig.events.dropFirst(boundary).contains {$0.type == .mouseMoved})
        XCTAssertTrue(rig.runtime.startVoice());rig.clock.advance(0.03);XCTAssertTrue(rig.voice.held)
    }
    func testReloadCancelsArmedReturnAndRequiresFreshArming() throws {
        let dir=try directory();defer {try? FileManager.default.removeItem(at:dir)}
        try old.write(to:dir.appendingPathComponent("config.json"))
        let subject=store(dir),rig=ConnectionRig(configuration:subject.current);defer {rig.close()}
        Desk.control.coordinator.useConfiguration {subject.current};rig.connect()
        var armed=0
        Desk.control.coordinator.observe={_,events,_ in armed += events.filter {if case .confirmationArmed=$0 {return true};return false}.count}
        rig.input(.init(buttons:[.l1]));rig.input(.init(buttons:[.l1,.down]))
        XCTAssertEqual(armed,1)
        let pad=rig.controller
        pad.leftShoulder.setValue(1);pad.dpad.down.setValue(1)
        XCTAssertNoThrow(try apply(subject,rig).get());pad.send()   // the controller keeps reporting what is held
        Desk.control.coordinator.observe={_,events,_ in armed += events.filter {if case .confirmationArmed=$0 {return true};return false}.count}
        let boundary=rig.events.count
        rig.input(.init(buttons:[.l1,.down],r2:0.5));rig.input(.init(buttons:[.l1,.down],r2:0.95))
        XCTAssertFalse(rig.events.dropFirst(boundary).contains {$0.type == .keyDown && $0.code==36})
        rig.input(.init());rig.input(.init(buttons:[.l1]));rig.input(.init(buttons:[.l1,.down]))
        XCTAssertEqual(armed,2)
        rig.input(.init(buttons:[.l1,.down],r2:0.5));rig.input(.init(buttons:[.l1,.down],r2:0.95))
        XCTAssertEqual(rig.events.dropFirst(boundary).filter {$0.type == .keyDown && $0.code==36}.count,1)
    }
}
